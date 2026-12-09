import 'package:flutter/foundation.dart';

import '../core/model/agent_session.dart';

/// What became of the owner's press on an answer to a question of
/// permission ([PermissionPress.outcome]).
enum PermissionPressOutcome {
  /// On its way to the helper: shown chosen at once, as the window's
  /// presses are («сразу делать то, что ожидаем», `docs/conventions.md`,
  /// «Отклик на нажатие»).
  sent,

  /// The guard took it, and Claude Code with it.
  taken,

  /// Too late: the question was gone — answered in the terminal.
  late,

  /// It did not reach the helper, or the helper refused it: the answers
  /// are pressed again.
  failed,
}

/// The owner's press on [chosen] of [options], the answers to the question
/// [ask] (its answers aside, [PermissionAsk.bare]), and what became of it.
@immutable
final class PermissionPress {
  const PermissionPress({
    required this.ask,
    required this.options,
    required this.chosen,
    required this.outcome,
  });

  final PermissionAsk ask;
  final List<PermissionOption> options;
  final int chosen;
  final PermissionPressOutcome outcome;

  /// Whether the answers take no other press: one is chosen, or the
  /// question is gone.
  bool get settled => outcome != PermissionPressOutcome.failed;

  PermissionPress _with(PermissionPressOutcome outcome) => PermissionPress(
    ask: ask,
    options: options,
    chosen: chosen,
    outcome: outcome,
  );
}

/// The owner's presses on the answers to each session's question of
/// permission, by the session's id (`AgentSession.id`): the Conversation
/// draws the answer chosen with ✓ and the rest quiet. Kept apart from the
/// page, which is made again on a switch of tabs, and from the row: the
/// helper lets a question's answers go as soon as one is taken, and the
/// question stays on the row while the session waits.
final permissionPresses = PermissionPresses();

/// See [permissionPresses].
final class PermissionPresses extends ChangeNotifier {
  final _of = <String, PermissionPress>{};

  /// The press on [session]'s question [ask], none for another question:
  /// a press on the question before says nothing of the next.
  PermissionPress? of(String session, PermissionAsk? ask) {
    final press = _of[session];
    if (press == null || ask == null || press.ask != ask.bare) return null;
    return press;
  }

  /// Presses the answer [chosen] of [ask], which [session] waits on, and
  /// hands it to [answer]: true when taken, false when the question was
  /// gone, null when it did not get there. Nothing for a question with no
  /// answers, a number it has not, or one already chosen.
  Future<void> press(
    String session,
    PermissionAsk ask,
    int chosen,
    Future<bool?> Function(PermissionAsk ask, int option) answer,
  ) async {
    final options = ask.options;
    if (ask.id == null || options == null || chosen < 0) return;
    if (chosen >= options.length || (of(session, ask)?.settled ?? false)) {
      return;
    }
    final sent = PermissionPress(
      ask: ask.bare,
      options: options,
      chosen: chosen,
      outcome: PermissionPressOutcome.sent,
    );
    _of[session] = sent;
    notifyListeners();
    final taken = await answer(ask, chosen);
    // A press on the next question since is that one's.
    if (!identical(_of[session], sent)) return;
    _of[session] = sent._with(switch (taken) {
      true => PermissionPressOutcome.taken,
      false => PermissionPressOutcome.late,
      null => PermissionPressOutcome.failed,
    });
    notifyListeners();
  }

  /// Forgets every press, for the tests.
  @visibleForTesting
  void clear() {
    _of.clear();
    notifyListeners();
  }
}
