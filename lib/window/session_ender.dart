/// The end of a session whose work is over (task 530). The helper says which
/// sessions are ending, that they have wrapped up, and whether the owner has
/// seen the last answer (`SessionEnding`); the window removes one the owner
/// has read and left, unless it holds words of theirs. See `design.md` of
/// the task and `docs/architecture.md`.
library;

import 'dart:async';

import '../console/owner_sends.dart';
import '../console/sent_prompts.dart' show sentKeyOf, sentKeyOfRow;
import '../core/model/agent_session.dart';
import '../panel/blocks/agents_block.dart' show showsInCentre;
import '../tracker/tracker_sessions.dart';

/// Whether a session goes by itself.
enum SessionLeaving {
  /// It stays.
  no,

  /// It has finished, and goes once the owner has read its answer and left
  /// it: its row and its card say so.
  finished,

  /// The owner has read the answer and is elsewhere: it goes now.
  now,
}

/// Whether [row] goes by itself: [input] is the way the window has into it,
/// [holds] whether an open item of the trackers the window has read is its,
/// [shown] whether the centre shows it.
SessionLeaving sessionLeaving(
  AgentSession row, {
  required TrackerSessionInput? input,
  required bool holds,
  required bool shown,
}) {
  final ending = row.ending;
  final ready = row.readyToEndAt;
  if (ending == null || ready == null || ready.isBefore(ending.at)) {
    return SessionLeaving.no;
  }
  if (!_turnOver(row, ready)) return SessionLeaving.no;
  // It said in that turn that it waits, for the owner or its own work.
  if (row.waiting != null || row.reviewing) return SessionLeaving.no;
  if (holds && !ending.asked) return SessionLeaving.no;
  if (input == null || !input.canEnd || input.ownerWords) {
    return SessionLeaving.no;
  }
  // Words of the window's still on their way into its console.
  if (row.unloaded == null && input.atWork) return SessionLeaving.no;
  return ending.seen && !shown ? SessionLeaving.now : SessionLeaving.finished;
}

/// Whether [row]'s turn is over since it said [ready], with nothing going
/// under it and nothing asked of the owner. An unloaded conversation's is.
/// A row heard before the word is of the turn it was said in: the snapshot
/// the word goes out in carries the row the helper last looked at.
bool _turnOver(AgentSession row, DateTime ready) =>
    row.unloaded != null ||
    const {
          AgentSessionState.waitingInput,
          AgentSessionState.idleInferred,
          AgentSessionState.ended,
        }.contains(row.state) &&
        row.askedMidTurnSince == null &&
        row.compactingSince == null &&
        !(row.lastHookEventAt?.isBefore(ready) ?? false);

/// Removes the sessions that are to go ([sessionLeaving]), and keeps those
/// the owner wrote to or left words in.
///
/// Asked anew ([follow]) at every snapshot, change of the centre, of the
/// window's consoles and of its trackers' lists.
final class SessionEnder {
  SessionEnder({
    required this.rows,
    required this.inputOf,
    required this.holds,
    required this.centre,
    required this.cancel,
    required this.finished,
  }) {
    ownerSends.addListener(_sent);
  }

  /// The panel's rows, unloaded conversations among them.
  final List<AgentSession> Function() rows;

  /// The way the window has into the session of a row, or null.
  final TrackerSessionInput? Function(AgentSession row) inputOf;

  /// Whether a row holds an open item in the trackers the window has read.
  final bool Function(AgentSession row) holds;

  /// What the centre shows (`AppController.centreShows`).
  final ({String? job, String? tty, String? row}) Function() centre;

  /// Calls an end off at the helper (`AppController.trackerEndSession`).
  final Future<void> Function(String project, int number) cancel;

  /// What the window lets go of with a session removed for good
  /// (`TrackerSessions.finished`).
  final void Function(AgentSession row) finished;

  /// The ends called off here, till the helper's snapshot shows them so: a
  /// word of the owner's counts before the helper has heard of it.
  final _kept = <(String, DateTime)>{};

  /// Those of [_kept] the helper was told of: one it did not hear is told
  /// again.
  final _calledOff = <(String, DateTime)>{};

  /// The ends being carried out, each once.
  final _going = <(String, DateTime)>{};

  /// The ending session the centre shows, and whether words of the owner's
  /// stood in it when last looked at: once the centre left it, its console
  /// may be gone and the words with it.
  ({String id, SessionEnding ending, bool words})? _shown;

  var _closed = false;

  static (String, DateTime) _mark(AgentSession row) => (row.id, row.ending!.at);

  /// What [row] says of itself in the panel and on its card.
  SessionLeaving of(AgentSession row) {
    if (row.ending == null || _kept.contains(_mark(row))) {
      return SessionLeaving.no;
    }
    return sessionLeaving(
      row,
      input: inputOf(row),
      holds: holds(row),
      shown: _inCentre(row),
    );
  }

  bool _inCentre(AgentSession row) {
    final centre = this.centre();
    return showsInCentre(
      row,
      job: centre.job,
      row: centre.row,
      tty: centre.tty,
    );
  }

  void follow() {
    if (_closed) return;
    final ending = [
      for (final row in rows())
        if (row.ending != null) row,
    ];
    final marks = {for (final row in ending) _mark(row)};
    _kept.removeWhere((mark) => !marks.contains(mark));
    _calledOff.removeWhere((mark) => !marks.contains(mark));
    _going.removeWhere((mark) => !marks.contains(mark));
    _followCentre(ending);
    for (final row in ending) {
      if (_kept.contains(_mark(row))) unawaited(_callOff(row));
      if (of(row) != SessionLeaving.now || !_going.add(_mark(row))) continue;
      final input = inputOf(row);
      if (input == null) continue;
      finished(row);
      unawaited(_remove(row, input));
    }
  }

  /// The centre left a session that is ending with a message of the owner's
  /// in it: it stays. The answer to its question, held a few seconds as the
  /// owner already leaves, is none: sessions wrapping up ask what to clean
  /// up, and the end of #522 was called off so.
  void _followCentre(List<AgentSession> ending) {
    final left = _shown;
    _shown = null;
    for (final row in ending) {
      final words = inputOf(row)?.unsentMessage ?? false;
      if (_inCentre(row)) {
        _shown = (id: row.id, ending: row.ending!, words: words);
      } else if (left != null &&
          left.id == row.id &&
          left.ending.at == row.ending!.at &&
          (words || left.words)) {
        keep(row);
      }
    }
  }

  /// A session Claude Code did not let go of — a worktree with work on no
  /// remote — is unloaded and stays: asked again, it would be refused again
  /// at every start of the window. The end of one that went is over too: a
  /// codex conversation resumed later is an ordinary one.
  Future<void> _remove(AgentSession row, TrackerSessionInput input) async {
    if (await input.remove()) {
      await _callOff(row);
    } else {
      keep(row);
    }
  }

  /// [row]'s end called off: the session is the owner's again.
  void keep(AgentSession row) {
    if (row.ending == null || !_kept.add(_mark(row))) return;
    unawaited(_callOff(row));
  }

  Future<void> _callOff(AgentSession row) async {
    final mark = _mark(row);
    if (!_calledOff.add(mark)) return;
    final SessionEnding(:project, :number) = row.ending!;
    try {
      await cancel(project, number);
    } on Object {
      _calledOff.remove(mark);
    }
  }

  void _sent(String key) {
    if (_closed) return;
    for (final row in rows()) {
      if (row.ending == null) continue;
      final keys = {
        sentKeyOf(row),
        sentKeyOfRow(row),
        if (row.tty case final tty?) sentKeyOfTerminal(tty),
      };
      if (keys.contains(key)) keep(row);
    }
  }

  /// The window goes.
  void close() {
    _closed = true;
    ownerSends.removeListener(_sent);
  }
}
