/// The end of a session whose work is over (tasks 530 and 583). The helper
/// says which sessions are ending and that they have wrapped up
/// (`SessionEnding`); the window asks the owner in the session's Conversation
/// whether to end it, and never ends one by itself. See `design.md` of task
/// 583 and `docs/architecture.md`.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../console/conversation_prompt.dart'
    show conversationPromptDrafts, promptDraftKey;
import '../console/held_sends.dart';
import '../console/owner_sends.dart';
import '../console/sent_prompts.dart' show sentKeyOf, sentKeyOfRow;
import '../core/ipc/helper_client.dart' show HelperProtocolException;
import '../core/model/agent_session.dart';
import '../core/model/own_rules.dart' show isCodexWindow;
import '../tracker/tracker_sessions.dart';

/// Whether [row] has finished, and the owner is asked whether to end it:
/// [input] is the way the window has into it, null for none, [holds] whether
/// an open item of the trackers the window has read is its.
///
/// A draft of the owner's in its prompt does not hide the question
/// ([SessionEnder.drafted]); a message already on its way does.
bool sessionFinished(
  AgentSession row, {
  required TrackerSessionInput? input,
  required bool holds,
}) {
  final ending = row.ending;
  final ready = row.readyToEndAt;
  if (ending == null || ready == null || ready.isBefore(ending.at)) {
    return false;
  }
  if (!_turnOver(row, ready)) return false;
  // It said in that turn that it waits, for the owner or its own work, or
  // it goes on by itself after an error.
  if (row.waiting != null || row.reviewing || row.resuming != null) {
    return false;
  }
  if (holds && !ending.asked) return false;
  if (!_removable(row) || heldSends.of(row.id).isNotEmpty) return false;
  // Words of the window's still on their way into its console.
  return row.unloaded != null || !(input?.atWork ?? false);
}

/// Whether the window can delete the session of [row], as the bin of its row
/// does: Claude Code's by its job, codex's by its thread. Not Claude Code in
/// a terminal outside its daemon.
bool _removable(AgentSession row) =>
    row.jobId != null ||
    row.threadId != null && (row.isThreadRow || isCodexWindow(row));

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

/// Which sessions the owner is asked about ([sessionFinished]), and those
/// they keep, by the answer or by a message.
///
/// Asked anew ([follow]) at every snapshot, change of the window's consoles
/// and of its trackers' lists. Tells its listeners when the owner kept one,
/// or the helper refused it.
final class SessionEnder extends ChangeNotifier {
  SessionEnder({
    required this.rows,
    required this.inputOf,
    required this.holds,
    required this.tellKept,
  }) {
    ownerSends.addListener(_sent);
  }

  /// The panel's rows, unloaded conversations among them.
  final List<AgentSession> Function() rows;

  /// The way the window has into the session of a row, or null.
  final TrackerSessionInput? Function(AgentSession row) inputOf;

  /// Whether a row holds an open item in the trackers the window has read.
  final bool Function(AgentSession row) holds;

  /// Tells the helper the owner keeps a session (`AppController.keepSession`).
  final Future<void> Function(AgentSession row) tellKept;

  /// The ends the owner refused, till the helper's snapshot shows them so: a
  /// word of the owner's counts before the helper has heard of it. Whether
  /// they pressed «Keep», or wrote to the session.
  final _kept = <(String, DateTime), bool>{};

  /// Those of [_kept] the helper was told of: one it did not hear is told
  /// again.
  final _told = <(String, DateTime)>{};

  /// What the helper answered to a «Keep» it refused.
  final _refusals = <(String, DateTime), HelperProtocolException>{};

  var _closed = false;

  static (String, DateTime) _mark(AgentSession row) => (row.id, row.ending!.at);

  /// Whether the owner is asked about [row]: its row and its card say it has
  /// finished, its Conversation asks.
  bool of(AgentSession row) =>
      row.ending != null &&
      !_kept.containsKey(_mark(row)) &&
      sessionFinished(row, input: inputOf(row), holds: holds(row));

  /// Whether words of the owner's not sent yet stand in [row]'s prompt, in
  /// its Conversation, its console or codex's line: it cannot be ended with
  /// them.
  bool drafted(AgentSession row) =>
      (inputOf(row)?.unsentMessage ?? false) ||
      !(conversationPromptDrafts[promptDraftKey(row)]?.isEmpty ?? true);

  /// Whether codex shows in [row]'s console what may be such words or a list
  /// of its own ([TrackerSessionInput.listOrMessage]): it cannot be ended
  /// with that either, and the owner is told of both.
  bool listed(AgentSession row) => inputOf(row)?.listOrMessage ?? false;

  /// Why the helper did not keep [row] when the owner last asked; null when
  /// it did, or was not asked.
  HelperProtocolException? refusal(AgentSession row) =>
      row.ending == null ? null : _refusals[_mark(row)];

  /// Tells the helper again of what it did not hear, and forgets the ends
  /// that are over.
  void follow() {
    if (_closed) return;
    final ending = [
      for (final row in rows())
        if (row.ending != null) row,
    ];
    final marks = {for (final row in ending) _mark(row)};
    _kept.removeWhere((mark, _) => !marks.contains(mark));
    _told.removeWhere((mark) => !marks.contains(mark));
    _refusals.removeWhere((mark, _) => !marks.contains(mark));
    for (final row in ending) {
      if (_kept.containsKey(_mark(row))) unawaited(_tell(row));
    }
  }

  /// The owner keeps [row]: the question goes at once. A helper that refuses
  /// brings it back with the reason ([refusal]).
  void keep(AgentSession row) => _keep(row, pressed: true);

  void _keep(AgentSession row, {required bool pressed}) {
    if (row.ending == null || _kept.containsKey(_mark(row))) return;
    _kept[_mark(row)] = pressed;
    _refusals.remove(_mark(row));
    unawaited(_tell(row));
    notifyListeners();
  }

  Future<void> _tell(AgentSession row) async {
    final mark = _mark(row);
    if (!_told.add(mark)) return;
    try {
      await tellKept(row);
    } on HelperProtocolException catch (refused) {
      // A message to the session ends the question at the helper by itself,
      // by the session's hook: only a press is told of.
      if (_closed || !(_kept[mark] ?? false)) return;
      _kept.remove(mark);
      _told.remove(mark);
      _refusals[mark] = refused;
      notifyListeners();
    } on Object {
      _told.remove(mark);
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
      if (keys.contains(key)) _keep(row, pressed: false);
    }
  }

  @override
  void dispose() {
    _closed = true;
    ownerSends.removeListener(_sent);
    super.dispose();
  }
}
