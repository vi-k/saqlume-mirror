import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../core/model/agent_session.dart';
import '../core/model/device_lease.dart';
import '../core/model/snapshot.dart' show TrackerNote;
import '../tracker/tracker_model.dart';
import '../tracker/tracker_sessions.dart';
import 'session_typing.dart';
import 'sleeper_waker.dart' show SleeperWake;

/// The helper's answer about the note of a grant: the [note], lent to the
/// window; [lent] when it is lent already and not told of; neither when
/// there is none.
typedef GrantNotice = ({TrackerNote? note, bool lent});

/// Borrows the helper's note that the phone [device] was given to the
/// session [sessionId] of [vendor], running in [process] when known. See
/// `AppController.grantNoticeTake`. With [again], a note gone is written
/// anew: the session was unloaded since it had it.
typedef GrantNoticeTaker = Future<GrantNotice> Function(
  String device, {
  required String vendor,
  required String sessionId,
  TrackerProcess? process,
  bool again,
});

/// Types into a session's console that a phone it queued for is its now.
///
/// The helper hands a phone to the first in its line for ten minutes and
/// leaves a note in the session's box, which only the session's next tool
/// call takes. A session that ended its turn hears nothing, and the phone
/// goes on down the line. So on every snapshot the window looks for the
/// phones given and not taken yet ([DeviceLease.claim]) and tells each
/// one's session, till it is told: a turn, a question to the owner, a draft
/// or a console that did not come only put it off to a later snapshot. A
/// job or subagents under a turn that is over do not
/// ([TrackerSessionInput.resting]). A session of Claude Code with no console
/// in the window gets one unseen ([wake]).
///
/// A session of Saqlume's unloaded since it queued stands in the line still
/// and is given the phone too: it is brought back unseen ([rouse]), tried
/// again every [wakeAgain] while the phone is its, and told once its prompt
/// takes words (task 480). So is one unloaded after it was told and before
/// it took the phone: it is told anew.
///
/// The note is borrowed last, when the prompt takes words ([take]): until
/// then the session's own call may take it. The helper hears that it went
/// with Enter ([done]) or did not ([giveBack]), and takes it back itself
/// when it hears nothing. Tasks 45 and 468 of the tracker; see
/// `docs/records/2026-12-24-lease-grant-retry-design.md`.
final class LeaseGrantTeller {
  LeaseGrantTeller({
    required this.sessions,
    required this.wake,
    required this.rouse,
    required this.take,
    required this.done,
    required this.giveBack,
    this.patience = const Duration(seconds: 15),
    this.sleeperPatience = const Duration(seconds: 60),
    this.pause = const Duration(milliseconds: 250),
    this.wakeAgain = const Duration(minutes: 1),
  });

  /// The window's consoles, or null before the window has them.
  final TrackerSessions? Function() sessions;

  /// Brings up unseen a console on a job of Claude Code, or takes the one
  /// there, and holds it.
  final SleeperWake? Function(String holder, String job) wake;

  /// Brings back unseen the session [holder] names, whose conversation the
  /// grey [row] stands for, and holds it; null while it may not be, as when
  /// its login is being changed.
  final SleeperWake? Function(String holder, AgentSession row) rouse;

  final GrantNoticeTaker take;

  /// `AppController.grantNoticeDone`, by the note's id.
  final Future<void> Function(String id) done;

  /// `AppController.grantNoticeReturn`, by the note's id.
  final Future<void> Function(String id) giveBack;

  /// How long a prompt is waited for once a console is brought up, asked
  /// again every [pause].
  final Duration patience;
  final Duration pause;

  /// How long a session brought back is waited for to take words, as
  /// `SleeperWaker.patience`: its process starts first.
  final Duration sleeperPatience;

  /// How long after a console was brought up for a grant another is not: a
  /// `claude attach` that fails is not started on every snapshot.
  final Duration wakeAgain;

  /// The grants told of.
  final _told = <_Grant>{};

  /// The grants with no note left, the session having taken it itself, by
  /// the holders it was asked for under. A codex window's `/new` or
  /// `/resume` may move the note to another thread as it is asked for: then
  /// the row names other holders, and the note is asked for again.
  final _taken = <_Grant, List<String>>{};

  /// The grants whose session was seen running last.
  final _running = <_Grant>{};

  /// The grants whose session was seen asleep: what it was told, it may have
  /// lost.
  final _slept = <_Grant>{};

  /// When a console was last brought up for each grant.
  final _woken = <_Grant, DateTime>{};

  /// The phones being told of now.
  final _telling = <String>{};

  var _closed = false;

  /// Tells the session of one of [rows] of each phone of [leases] given to
  /// it and not taken yet, unless it was told or is being told. Done when
  /// every attempt it started is over.
  Future<void> follow(
    Map<String, DeviceLease> leases,
    List<AgentSession> rows,
  ) async {
    final grants = <_Grant, String?>{
      for (final lease in leases.values)
        if (lease case DeviceLease(
          claim: true,
          :final device,
          :final until,
          holder: SessionHolder(:final rowId),
        ))
          (device: device, until: until): rowId,
    };
    // A grant gone from the snapshot is over: the next one is new.
    _told.removeWhere((grant) => !grants.containsKey(grant));
    _taken.removeWhere((grant, _) => !grants.containsKey(grant));
    _woken.removeWhere((grant, _) => !grants.containsKey(grant));
    _running.removeWhere((grant) => !grants.containsKey(grant));
    _slept.removeWhere((grant) => !grants.containsKey(grant));
    for (final MapEntry(key: grant, value: rowId) in grants.entries) {
      final row = rows.where((row) => row.id == rowId).firstOrNull;
      if (row == null) continue;
      if (row.unloaded == null) {
        _running.add(grant);
        continue;
      }
      _slept.add(grant);
      // Not on every grey row: the one it was just brought back from stands
      // a snapshot longer.
      if (_running.remove(grant)) {
        _told.remove(grant);
        _taken.remove(grant);
      }
    }
    // No attempt throws.
    await Future.wait([
      for (final MapEntry(key: grant, value: rowId) in grants.entries)
        if (!_told.contains(grant))
          if (rows.where((row) => row.id == rowId).firstOrNull case final row?)
            if (_telling.add(grant.device))
              _tell(
                grant,
                row,
              ).whenComplete(() => _telling.remove(grant.device)),
    ]);
  }

  /// Stops telling: the window goes. A note borrowed and not typed yet goes
  /// back.
  void close() => _closed = true;

  Future<void> _tell(_Grant grant, AgentSession row) async {
    final holders = holdersOfRow(row.id, [row]);
    if (holders.isEmpty || listEquals(_taken[grant], holders)) return;
    if (row.unloaded case final unloaded?) {
      if (unloaded.own ?? false) await _bringBack(grant, row, holders);
      return;
    }
    final process = TrackerProcess.ofRow(row.pid, row.startedAt);
    // The console of the row's process: another row of the same
    // conversation is another process, with notes of its own (task 179).
    TrackerSessionInput? free() => _free(holders.first, process);

    final input = free();
    if (input == null) return;
    SleeperWake? held;
    try {
      if (!input.ready) {
        final job = row.jobId;
        // Codex with no composer on its screen waits for a later snapshot.
        if (job == null || !_mayWake(grant)) return;
        held = wake(holders.first, job);
        final came = await sessionPrompt(
          free,
          held: held,
          patience: patience,
          pause: pause,
        );
        if (came == null) return;
      }
      await _say(grant, holders, process, free);
    } finally {
      held?.done();
    }
  }

  /// Brings back the session of the grey [row] and tells it of [grant] once
  /// its prompt takes words.
  Future<void> _bringBack(
    _Grant grant,
    AgentSession row,
    List<String> holders,
  ) async {
    if (_closed || !_mayWake(grant)) return;
    final held = rouse(holders.first, row);
    if (held == null) {
      _woken.remove(grant);
      return;
    }
    // By the id: its process is new, and its row says little of it yet.
    TrackerSessionInput? free() {
      if (_closed) return null;
      final input = sessions()?.consoleOf(holders.first, null);
      return input != null && input.ready && !input.askingOwner ? input : null;
    }

    try {
      var waited = Duration.zero;
      while (free() == null) {
        if (_closed || held.failure != null || waited >= sleeperPatience) {
          return;
        }
        await Future<void>.delayed(pause);
        waited += pause;
      }
      await _say(grant, holders, null, free);
    } finally {
      held.done();
    }
  }

  bool _mayWake(_Grant grant) {
    final now = clock.now();
    if (_woken[grant] case final last? when now.difference(last) < wakeAgain) {
      return false;
    }
    _woken[grant] = now;
    return true;
  }

  /// Borrows the note of [grant] and types it into the console [free]
  /// gives. The note is asked for under each of [holders] in turn, the
  /// row's ids, until one has it: the helper gives a note only to the holder
  /// of its phone, and a codex window holds under the thread it left until
  /// its holdings follow it (task 308).
  Future<void> _say(
    _Grant grant,
    List<String> holders,
    TrackerProcess? process,
    TrackerSessionInput? Function() free,
  ) async {
    for (final holder in holders) {
      final named = trackerHolderOf(holder);
      if (named == null) continue;
      final GrantNotice answer;
      try {
        answer = await take(
          grant.device,
          vendor: named.vendor,
          sessionId: named.id,
          process: process,
          again: _slept.contains(grant),
        );
      } on Object {
        // A refusal or a silence says nothing of the note: a later snapshot
        // asks again.
        return;
      }
      if (answer.lent) return;
      final note = answer.note;
      if (note == null) continue;
      // The answer took a while: the session may have started a turn, or
      // asked the owner, meanwhile.
      final input = free();
      final went =
          input != null && input.ready && await typedInto(input, note.text);
      if (went) _told.add(grant);
      try {
        await (went ? done(note.id) : giveBack(note.id));
      } on Object {
        // The helper puts a note it did not hear of back into the box
        // itself, after two minutes.
      }
      return;
    }
    // No note under any of its ids: the session took it itself.
    _taken[grant] = holders;
  }

  /// [holder]'s session of [process] when the window types into it and a
  /// new turn may be started there.
  TrackerSessionInput? _free(String holder, TrackerProcess? process) {
    if (_closed) return null;
    final input = sessions()?.consoleOf(holder, process);
    return input != null && input.types && input.resting ? input : null;
  }
}

/// One phone given to one session till one moment. Not by its row: that
/// turns grey as the session is unloaded and is another once it is back.
typedef _Grant = ({String device, DateTime until});

/// The holders (`claude <id>` | `codex <thread>`) the row [rowId] among
/// [rows] may hold a phone under, as the tracker names sessions, the one it
/// shows first: a codex window's thread, then the thread it left and still
/// holds under until its holdings follow it ([AgentSession.previousThreadId],
/// task 308). A grey row names the conversation it stands for. Empty when the row is not there or has no id to name it by.
List<String> holdersOfRow(String rowId, List<AgentSession> rows) {
  for (final row in rows) {
    if (row.id != rowId) continue;
    return switch (row.vendor) {
      AgentVendor.claude => [
        if (row.knownConversationId case final id?) 'claude $id',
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
