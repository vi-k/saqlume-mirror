import 'dart:async';

import '../core/model/agent_session.dart';
import '../core/model/device_lease.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_sessions.dart';

/// Asks the helper for its note to the session [sessionId] of [vendor],
/// running in [process] when known, about the phone [device], taking it
/// out of the session's box; with [back], puts that note back. See
/// `AppController.takeLeaseNotice`.
typedef LeaseNoticeTaker = Future<String?> Function(
  String device, {
  required String vendor,
  required String sessionId,
  TrackerProcess? process,
  String? back,
});

/// Types into a session's console that a phone it queued for is its now.
///
/// The helper hands a phone to the first in its line for ten minutes and
/// leaves a note in the session's box, which only the session's next tool
/// call takes. A session that ended its turn and waits for the owner hears
/// nothing, and the phone goes on down the line. So the window, which sees
/// every snapshot, looks for a phone whose new holder stood in its line in
/// the snapshot before, and when that session's console takes words and the
/// session is at rest — no turn going, no question to the owner — takes the
/// note out of the box ([take]) and types it in. The note comes once: a
/// console that did not take the words after all gives it back to the box.
/// A session at work, or with no console in the window, gets the note with
/// its next call, as before. Task 45 of the tracker, 2026-12-01.
final class LeaseGrantTeller {
  LeaseGrantTeller({required this.sessions, required this.take});

  /// The window's consoles, or null before the window has them.
  final TrackerSessions? Function() sessions;

  final LeaseNoticeTaker take;

  Map<String, DeviceLease>? _before;

  /// Compares a new snapshot's [leases] with the last snapshot's and types
  /// the note for each phone handed from its line to the session of one of
  /// [rows]. The first snapshot only sets the leases to compare with: what it
  /// shows was handed before the window looked. Done when every note is
  /// typed or left in its box.
  Future<void> follow(
    Map<String, DeviceLease> leases,
    List<AgentSession> rows,
  ) async {
    final before = _before;
    _before = leases;
    if (before == null) return;
    await Future.wait([
      for (final lease in grantsFromTheLine(before, leases))
        if (lease.holder case SessionHolder(:final rowId?))
          if (holdersOfRow(rowId, rows) case final holders
              when holders.isNotEmpty)
            _tell(lease.device, holders, _processOfRow(rowId, rows)),
    ]);
  }

  /// The process of the row [rowId] among [rows], when it says it.
  static TrackerProcess? _processOfRow(String rowId, List<AgentSession> rows) {
    for (final row in rows) {
      if (row.id == rowId) return TrackerProcess.ofRow(row.pid, row.startedAt);
    }
    return null;
  }

  /// Types the note of [device] into the console of [process], the row's
  /// the lease names, if it is at rest before the note is taken and still
  /// after: another row of the same conversation is another process, with
  /// notes of its own (task 179). The note is asked for under each of
  /// [holders] in turn, the row's ids, until one has it: the helper gives
  /// a note only to the holder of its phone, and a codex window holds under
  /// the thread it left until its holdings follow it (task 308).
  Future<void> _tell(
    String device,
    List<String> holders,
    TrackerProcess? process,
  ) async {
    final console = holders.first;
    if (_atRest(console, process) == null) return;
    for (final holder in holders) {
      final named = trackerHolderOf(holder);
      if (named == null) continue;
      final notice = await take(
        device,
        vendor: named.vendor,
        sessionId: named.id,
        process: process,
      );
      if (notice == null) continue;
      Future<String?> back(String notice) => take(
        device,
        vendor: named.vendor,
        sessionId: named.id,
        process: process,
        back: notice,
      );
      await _send(notice, console, process, back);
      return;
    }
  }

  /// Types [notice] into [holder]'s console of [process] if it is still at
  /// rest, and gives it [back] to the box when it is not, or the console
  /// drops it.
  Future<void> _send(
    String notice,
    String holder,
    TrackerProcess? process,
    Future<String?> Function(String notice) back,
  ) async {
    // The answer took a while: the session may have started a turn, or
    // asked the owner, meanwhile.
    final input = _atRest(holder, process);
    if (input == null ||
        !input.send(notice, onDropped: () => unawaited(back(notice)))) {
      await back(notice);
    }
  }

  /// [holder]'s console of [process] when it takes words and its session
  /// is at rest.
  TrackerSessionInput? _atRest(String holder, TrackerProcess? process) {
    final input = sessions()?.consoleOf(holder, process);
    if (input == null || !input.ready || input.askingOwner || input.atWork) {
      return null;
    }
    return input;
  }
}

/// The leases of [after] whose holder, a session, stood in the line of the
/// same phone in [before] and did not hold it there: phones handed from the
/// line, by the claim or by the owner's hand-over.
List<DeviceLease> grantsFromTheLine(
  Map<String, DeviceLease> before,
  Map<String, DeviceLease> after,
) => [
  for (final MapEntry(key: device, value: lease) in after.entries)
    if (before[device] case final earlier?
        when !_sameSession(earlier.holder, lease.holder) &&
            earlier.waiting.any(
              (waiter) => _sameSession(waiter.holder, lease.holder),
            ))
      lease,
];

/// Whether [a] and [b] are one session, by its row: the rest of what the
/// helper says of a session — its name, whether live — may change between
/// two snapshots.
bool _sameSession(LeaseHolderView a, LeaseHolderView b) => switch ((a, b)) {
  (
    SessionHolder(vendor: final av, rowId: final ar?),
    SessionHolder(vendor: final bv, rowId: final br?),
  ) =>
    av == bv && ar == br,
  _ => false,
};

/// The holders (`claude <id>` | `codex <thread>`) the row [rowId] among
/// [rows] may hold a phone under, as the tracker names sessions, the one it
/// shows first: a codex window's thread, then the thread it left and still
/// holds under until its holdings follow it ([AgentSession.previousThreadId],
/// task 308). Empty when the row is not there or has no id to name it by.
List<String> holdersOfRow(String rowId, List<AgentSession> rows) {
  for (final row in rows) {
    if (row.id != rowId) continue;
    return switch (row.vendor) {
      AgentVendor.claude => [
        if (row.conversationId case final id?) 'claude $id',
      ],
      AgentVendor.codex => {
        if (row.threadId ?? row.conversationId case final id?) 'codex $id',
        if (row.previousThreadId case final id?) 'codex $id',
      }.toList(),
      // agy has no console of the window's to type into.
      AgentVendor.agy => const [],
    };
  }
  return const [];
}
