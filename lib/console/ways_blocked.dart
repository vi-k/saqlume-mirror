import 'chosen_ways.dart';
import 'held_sends.dart';
import 'sent_prompts.dart' show isCommand;

/// Which of a session's ways to go on the Conversation takes no press on:
/// «при нажатии на команду, блокировать все остальные подсказки. если
/// промпт не пустой, блокировать команды» (the owner's task 495,
/// 2026-12-26). Gathered with a command into one message, the other ways
/// became a part of it, or it went to the agent as plain words.
enum WaysBlocked {
  none,

  /// Something is written, and no command: the commands.
  commands,

  /// A command is written: every way, another command too.
  all;

  bool blocks(String way) => switch (this) {
    none => false,
    commands => isCommand(way),
    all => true,
  };

  /// What [prompts] block, each written or on its way to the agent.
  static WaysBlocked by(Iterable<String> prompts) {
    var blocked = none;
    for (final prompt in prompts) {
      if (isCommand(prompt)) return all;
      blocked = commands;
    }
    return blocked;
  }
}

/// What blocks the ways of [session] now: what its Conversation's field
/// holds ([ChosenWays.writtenIn]), pressed there or typed, and what was
/// sent from it and not typed to the agent yet ([HeldSends.onTheWay]),
/// which may still come back into the field beside what is put there.
/// [chosenWays] and [heldSends] tell when it may have changed.
WaysBlocked waysBlocked(String session) => WaysBlocked.by([
  ?chosenWays.writtenIn(session),
  for (final send in heldSends.onTheWay(session)) send.text,
]);
