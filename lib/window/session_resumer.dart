import 'dart:async';

import '../core/ipc/routine_calls.dart';
import '../core/model/agent_session.dart';
import '../tracker/tracker_sessions.dart';
import 'session_typing.dart';
import 'sleeper_waker.dart' show SleeperWake;
import 'window_tracker_sessions.dart';

/// Types the helper's words into a session whose turn an error ended, now
/// that the error is over (task 642), its console brought up unseen if it has
/// none.
///
/// The helper decided a moment ago, so the row is asked again at every look,
/// the last just before the words go: it has to wait for the same error
/// still. The switch turned off, another turn, another thread in codex's
/// window — and nothing is typed.
final class SessionResumer {
  SessionResumer({
    required this.rows,
    required this.inputOf,
    required this.wake,
    required this.draftComes,
    this.patience = const Duration(seconds: 40),
    this.pause = const Duration(milliseconds: 250),
  });

  /// The rows of the sessions, those unloaded too.
  final List<AgentSession> Function() rows;

  /// The window's way into the session of a row; null while there is none.
  final TrackerSessionInput? Function(AgentSession row) inputOf;

  /// Brings up a console on the session of a row, or takes the one there,
  /// and holds it; null where the window cannot.
  final SleeperWake? Function(String holder, AgentSession row) wake;

  /// Whether the draft kept for the session of a row is on its way back into
  /// its prompt: empty yet, it is about to hold the owner's words.
  final bool Function(AgentSession row) draftComes;

  /// How long the prompt is waited for, asked again every [pause]: within
  /// the helper's minute.
  final Duration patience;
  final Duration pause;

  /// Types [order]'s words and sends them; false when they did not go.
  Future<bool> goOn(SessionGoOnOrder order) async {
    final row = _row(order);
    if (row == null) return false;
    final there = inputOf(row);
    if (there != null && !_free(row, there)) return false;
    final typed = there != null && there.types;
    // Codex in a terminal of the window's has its composer there.
    final held = typed && row.vendor == AgentVendor.codex
        ? null
        : wake(order.holder, row);
    if (held == null && !typed) return false;
    try {
      final input = await _prompt(order, held);
      return input != null && await typedInto(input, order.text);
    } finally {
      held?.done();
    }
  }

  Future<TrackerSessionInput?> _prompt(
    SessionGoOnOrder order,
    SleeperWake? held,
  ) async {
    var waited = Duration.zero;
    while (true) {
      final row = _row(order);
      if (row == null) return null;
      final input = inputOf(row);
      if (input != null) {
        if (!_free(row, input)) return null;
        if (input.ready && !draftComes(row)) return input;
      }
      if (held?.failure != null || waited >= patience) return null;
      await Future<void>.delayed(pause);
      waited += pause;
    }
  }

  /// The row of the session, while it waits for [order]'s error.
  AgentSession? _row(SessionGoOnOrder order) => trackerHolderRows(
    order.holder,
    rows(),
  ).where((row) => row.resuming?.episode == order.episode).firstOrNull;

  /// Whether nothing of the owner's stands in the way: no question, no words
  /// of theirs, and no turn. A session coming up is not at rest yet.
  bool _free(AgentSession row, TrackerSessionInput input) =>
      !input.askingOwner &&
      !input.ownerWords &&
      (input.resting || input.asksInstead || row.unloaded != null);
}
