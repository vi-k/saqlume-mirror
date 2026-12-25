import 'dart:async';

import '../core/ipc/routine_calls.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_sessions.dart';
import 'session_typing.dart';
import 'sleeper_waker.dart' show SleeperWake;

/// Types the helper's words into the session of a periodic run whose turn
/// the Mac's sleep cut, or ended without taking the run (task 399).
///
/// Only into a session at rest: its turn over, the owner not asked and none
/// of their words in its prompt. The console of a run was never shown and is
/// the first the limit lets go, so one is brought up unseen ([wake]) and held
/// until the words went.
final class RunSessionTeller {
  RunSessionTeller({
    required this.sessions,
    required this.wake,
    this.patience = const Duration(seconds: 15),
    this.pause = const Duration(milliseconds: 250),
  });

  /// The window's sessions, or null before the window has them.
  final TrackerSessions? Function() sessions;

  /// Brings up a console on the session of a holder, or takes the one there,
  /// and holds it; null for a session the window cannot bring one up on.
  final SleeperWake? Function(String holder) wake;

  /// How long a session's prompt is waited for, asked again every [pause]:
  /// with the console's own wait it stays within the helper's 30 s.
  final Duration patience;
  final Duration pause;

  /// Types [order]'s words and sends them; false when they did not go.
  Future<bool> say(RoutineSayOrder order) async {
    final process = switch (order.process) {
      (:final pid, :final startTime) => TrackerProcess(
        pid: pid,
        startTime: startTime,
      ),
      null => null,
    };
    if (_atRest(order.holder, process) == null) return false;
    final held = wake(order.holder);
    try {
      final input = await sessionPrompt(
        () => _atRest(order.holder, process),
        held: held,
        patience: patience,
        pause: pause,
      );
      return input != null && await typedInto(input, order.text);
    } finally {
      held?.done();
    }
  }

  TrackerSessionInput? _atRest(String holder, TrackerProcess? process) {
    final input = sessions()?.consoleOf(holder, process);
    if (input == null || input.atWork || input.askingOwner || input.drafting) {
      return null;
    }
    return input;
  }
}
