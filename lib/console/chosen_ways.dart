import 'package:flutter/foundation.dart';

import '../core/model/agent_session.dart';

/// Whether [session]'s agent is at work: the ways to go on it gave are all
/// spent then, «когда агент уйдёт работать, все помечай тусклым» (the
/// owner, 2026-11-26).
bool agentAtWork(AgentSession session) => switch (session.state) {
  AgentSessionState.working ||
  AgentSessionState.runningSubagents ||
  AgentSessionState.activeInferred => true,
  _ => false,
};

/// The ways to go on the owner chose of each session's, by the session's
/// id (`AgentSession.id`): History draws them quiet. Told by the console
/// a way is pressed in, sent or only put into its prompt.
///
/// And where a way pressed in History goes: into History's own prompt
/// under its page ([offer]). «какой смысл в подсказках, если они
/// не нажимаются?» (the owner, 2026-11-26); «подсказки вносят текст в это
/// поле» (the owner's task 74, 2026-12-03). With no prompt to take them —
/// hidden under the picker's card — they are not pressed.
///
/// And where that prompt sends what the owner wrote: the console of the
/// session offers it a way ([offerPrompt]).
final chosenWays = ChosenWays();

/// How History's prompt takes a way to go on: sent with what is written,
/// or with `send` false put into it.
typedef TakeWay = void Function(String text, {required bool send});

/// How a console takes a prompt written in History's own field: sent as
/// the owner's, true once it is on its way; `onDropped` is called once if
/// it never gets there after all.
typedef TakePrompt = bool Function(
  String text, {
  required void Function() onDropped,
});

/// See [chosenWays].
final class ChosenWays extends ChangeNotifier {
  final _of = <String, ({DateTime? list, Set<String> ways})>{};
  final _takes = <String, TakeWay>{};
  final _prompts = <String, TakePrompt>{};

  /// Says History's prompt of [session] takes its ways by [take].
  void offer(String session, TakeWay take) => _takes[session] = take;

  /// Lets go of [take] for [session], unless another offered since.
  void withdraw(String session, TakeWay take) {
    if (_takes[session] == take) _takes.remove(session);
  }

  /// Whether History's prompt takes [session]'s ways.
  bool takes(String session) => _takes.containsKey(session);

  /// Hands [way] to History's prompt of [session]; false with none to take
  /// it.
  bool press(String session, String way, {required bool send}) {
    final take = _takes[session];
    if (take == null) return false;
    take(way, send: send);
    return true;
  }

  /// Says the console of [session] sends the prompts written in History's
  /// own field by [take].
  void offerPrompt(String session, TakePrompt take) => _prompts[session] = take;

  /// Lets go of [take] for [session], unless another console offered since.
  void withdrawPrompt(String session, TakePrompt take) {
    if (_prompts[session] == take) _prompts.remove(session);
  }

  /// Whether a console sends [session]'s prompts.
  bool takesPrompt(String session) => _prompts.containsKey(session);

  /// Sends [text] to [session]'s console as the owner's prompt; false with
  /// none to take it, or when it would not. [onDropped] is called once if
  /// the console took it and never typed it.
  bool sendPrompt(
    String session,
    String text, {
    required void Function() onDropped,
  }) => _prompts[session]?.call(text, onDropped: onDropped) ?? false;

  /// The ways chosen of [session]'s list given at [list]
  /// (`SessionSummary.suggestionsAt`), a new set each time one is chosen.
  /// A later list starts with none chosen, the same way in it too: «не надо
  /// в новом списке отмечать серым то, что нажималось ранее, а не сейчас.
  /// если вернула мне ту же подсказку, значит так надо» (the owner,
  /// 2026-11-29).
  Set<String> of(String session, {DateTime? list}) => switch (_of[session]) {
    (list: final at, :final ways) when at == list => ways,
    _ => const {},
  };

  /// Says [way] of [session]'s list given at [list] was pressed, in
  /// History, in the summary or on a strip.
  void choose(String session, String way, {DateTime? list}) {
    final chosen = of(session, list: list);
    if (!chosen.contains(way.trim()) || _of[session]?.list != list) {
      _of[session] = (list: list, ways: {...chosen, way.trim()});
    }
    notifyListeners();
  }
}
