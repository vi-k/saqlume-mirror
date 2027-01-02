import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app/action_log.dart';
import '../core/model/agent_session.dart';
import '../markdown/md_grid_view.dart' show QuotePlace;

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
/// or with `send` false put into it. The way is of the list `list` says, as
/// [ChosenWays.of] keys them; of the session's latest with none.
typedef TakeWay = void Function(
  String text, {
  required bool send,
  Object? list,
});

/// What became of words given to History's prompt to put in
/// ([ChosenWays.putWords]).
enum WordsPut {
  taken,

  /// They would become a part of a command, or the prompt is hidden under
  /// the picker's card. Not for the console under the page either.
  refused,

  /// History shows no prompt: the console's own line takes them.
  noPrompt,
}

/// How a console takes a prompt written in History's own field: sent as
/// the owner's, `images` before its words (task 282), true once it is on
/// its way; `onDropped` is called once if it never gets there after all,
/// and `onTakenBack` in its place where the owner took it back
/// ([ChosenWays.takeBackPrompts]). `turn` is the place of its press among
/// the owner's (`pressTurn`), now with none.
typedef TakePrompt = bool Function(
  String text, {
  required List<String> images,
  required void Function() onDropped,
  void Function()? onTakenBack,
  int? turn,
});

/// How a console gives back what it keeps while its session comes up: all
/// of it, or what was pressed `after` that place among the owner's presses
/// (`pressTurn`). False with none.
typedef TakeBack = bool Function({int? after});

/// How a console gives History's own field a way to send it a prompt
/// later: a [TakePrompt] bound to the console itself, not to its view, as
/// it is when asked. A prompt held a few seconds (task 258) goes to the
/// console of its session after the view went with a change of session:
/// the console lives on in the conductor.
typedef BindPrompt = TakePrompt Function();

/// Whether the console bound as it is asked still types a prompt, another
/// given now refused or joined to it ([HeldSend.busy]); or whether it has
/// not typed one given it yet, kept for a question too ([HeldSend.untyped]).
typedef BindBusy = bool Function() Function();

/// Whether the console bound as it is asked shows a question of its agent's
/// where the input line was (`ConsoleSession.asksInstead`): what a prompt
/// it gave back was given back for.
typedef BindAsks = bool Function() Function();

/// The key [ChosenWays] keeps the ways chosen of [list] by when it is
/// spent, its ways chosen no longer shown: a list of a turn before, or the
/// window's under an error before. Kept apart from the lists shown, a few
/// ways chosen of spent lists with Command never push out those chosen of
/// the list the owner answers now (the review of task 208, round 2).
SpentWaysList spentWaysList(Object? list) => (spentWays: list);

/// See [spentWaysList].
typedef SpentWaysList = ({Object? spentWays});

/// The key of a list of the window's own ways under an error
/// (`windowWaysList`).
typedef WindowWaysList = ({DateTime windowWaysAfter});

/// A way in History's prompt, chosen of [list] by being put there
/// ([ChosenWays.put]).
typedef PutWay = ({Object? list, String way});

/// Where the owner pressed a way to go on: on the strip over the bottom
/// terminal, under the console, or in the Conversation.
enum WayPlace { strip, conversation }

/// What a press on a way was for, as the journal says it.
enum WayHow { sent, inserted }

/// Whose the way was: the session's, or the window's own after an error.
enum WayOffer { session, error }

/// The owner pressed [way] of [session]'s at [place]: sent at once, or with
/// [send] false put into the prompt. Every place a way is pressed in calls
/// this: the way is chosen of its [list], the session's latest with none
/// ([ChosenWays.choose]), and the press goes into the journal
/// ([actionLog]), where a session and the owner look whether a message was
/// typed or pressed (task 355).
void wayPressed(
  AgentSession session,
  String way, {
  required bool send,
  required WayPlace place,
  Object? list,
}) {
  chosenWays.choose(
    session.id,
    way,
    list: list ?? session.summary?.suggestionsAt,
  );
  final own = list is SpentWaysList ? list.spentWays : list;
  actionLog.suggestionPressed(
    session,
    // A way put into the prompt comes with the new line after it.
    way.trim(),
    place: place,
    // What the press was for. Codex with a list over its prompt takes
    // neither: what came of it the session's transcript says.
    how: send ? WayHow.sent : WayHow.inserted,
    // The window's own «continue» and «try again» under an error, or the
    // session's.
    offeredBy: own is WindowWaysList ? WayOffer.error : WayOffer.session,
  );
}

/// See [chosenWays].
final class ChosenWays extends ChangeNotifier {
  /// The ways chosen of each session's lists ([of]), by the lists' keys,
  /// the one chosen of last last; of its spent ones ([spentWaysList]) in
  /// [_ofSpent], apart.
  final _of = <String, Map<Object?, Set<String>>>{};
  final _ofSpent = <String, Map<Object?, Set<String>>>{};
  final _takes = <String, TakeWay>{};
  final _written = <String, String? Function()>{};
  final _prompts = <String, BindPrompt>{};

  /// Says History's prompt of [session] takes its ways by [take], and by
  /// [written] what it holds now ([writtenIn]).
  void offer(String session, TakeWay take, {String? Function()? written}) {
    _takes[session] = take;
    if (written == null) {
      _written.remove(session);
    } else {
      _written[session] = written;
    }
  }

  /// Lets go of [take] for [session], unless another offered since.
  void withdraw(String session, TakeWay take) {
    if (_takes[session] != take) return;
    _takes.remove(session);
    _written.remove(session);
  }

  final _puts = <String, WordsPut Function(String)>{};

  /// Says History's prompt of [session] is over its console, and takes
  /// words of the window's own by [put] ([putWords]).
  void offerPut(String session, WordsPut Function(String text) put) =>
      _puts[session] = put;

  /// Lets go of [put] for [session], unless another offered since.
  void withdrawPut(String session, WordsPut Function(String text) put) {
    if (_puts[session] == put) _puts.remove(session);
  }

  /// Puts [text] into History's prompt of [session] after what is written
  /// there, for the owner to finish: a task of the tracker, the request for a
  /// queue of another program. No way of the session's, it is chosen of
  /// none. The console under the page would take it where the owner does not
  /// see it (task 610).
  WordsPut putWords(String session, String text) =>
      _puts[session]?.call(text) ?? WordsPut.noPrompt;

  final _quotes = <String, QuotePlace Function()>{};

  /// Says History's prompt of [session] takes quotes of its page as [place]
  /// says when asked ([quoteFor]): hidden under the picker's card too, into
  /// its draft (the owner's task 646).
  void offerQuotes(String session, QuotePlace Function() place) =>
      _quotes[session] = place;

  /// Lets go of [place] for [session], unless another offered since.
  void withdrawQuotes(String session, QuotePlace Function() place) {
    if (_quotes[session] == place) _quotes.remove(session);
  }

  /// Where a quote of [session]'s page goes; null with no prompt there.
  QuotePlace? quoteFor(String session) => _quotes[session]?.call();

  /// The words History's prompt of [session] holds: empty with pictures
  /// alone, null with neither, or with no prompt to take the ways.
  String? writtenIn(String session) => _written[session]?.call();

  /// Says what [writtenIn] gives changed so that other ways are blocked
  /// (`waysBlocked`).
  void writtenChanged() => notifyListeners();

  /// Whether History's prompt takes [session]'s ways.
  bool takes(String session) => _takes.containsKey(session);

  /// Hands [way] of the list [list] says ([of]) to History's prompt of
  /// [session], of the session's latest list with none; false with none to
  /// take it.
  bool press(String session, String way, {required bool send, Object? list}) {
    final take = _takes[session];
    if (take == null) return false;
    take(way, send: send, list: list);
    return true;
  }

  /// Says the console of [session] sends the prompts written in History's
  /// own field by what [bind] gives.
  /// [busy] says whether it still types one ([bindBusy]), [asks] whether a
  /// question stands where its input line was ([bindAsks]), [untyped]
  /// whether it keeps a prompt given it, typing it or not ([bindUntyped]);
  /// [busy] with none. [takeBack] gives back what it keeps while its
  /// session comes up ([takeBackPrompts]).
  void offerPrompt(
    String session,
    BindPrompt bind, {
    BindBusy? busy,
    BindAsks? asks,
    BindBusy? untyped,
    TakeBack? takeBack,
  }) {
    _prompts[session] = bind;
    if (takeBack == null) {
      _takeBacks.remove(session);
    } else {
      _takeBacks[session] = takeBack;
    }
    if (untyped ?? busy case final untyped?) {
      _untyped[session] = untyped;
    } else {
      _untyped.remove(session);
    }
    if (asks == null) {
      _asks.remove(session);
    } else {
      _asks[session] = asks;
    }
    if (busy == null) {
      _busy.remove(session);
    } else {
      _busy[session] = busy;
    }
  }

  /// Lets go of [bind] for [session], unless another console offered since.
  void withdrawPrompt(String session, BindPrompt bind) {
    if (_prompts[session] != bind) return;
    _prompts.remove(session);
    _busy.remove(session);
    _asks.remove(session);
    _untyped.remove(session);
    _takeBacks.remove(session);
  }

  /// Takes back what the console of [session] shown now keeps while its
  /// session comes up, each put where it was sent from; with [after], only
  /// what was pressed after that place among the owner's presses. False
  /// with none (task 572).
  bool takeBackPrompts(String session, {int? after}) =>
      _takeBacks[session]?.call(after: after) ?? false;

  final _takeBacks = <String, TakeBack>{};

  /// What [offerPrompt] was told, by session.
  final _busy = <String, BindBusy>{};
  final _asks = <String, BindAsks>{};
  final _untyped = <String, BindBusy>{};

  /// Whether the console of [session] shown now asks something where its
  /// input line was, bound to that console as [bindPrompt] is. None where
  /// it did not say.
  bool Function()? bindAsks(String session) => _asks[session]?.call();

  /// Whether the console of [session] shown now still types a prompt,
  /// bound to that console as [bindPrompt] is. None where it did not say.
  bool Function()? bindBusy(String session) => _busy[session]?.call();

  /// Whether the console of [session] shown now keeps a prompt it was
  /// given and has not typed, bound to that console as [bindPrompt] is.
  /// None where it did not say.
  bool Function()? bindUntyped(String session) => _untyped[session]?.call();

  /// How the console of [session] shown now takes a prompt, bound to that
  /// console: it takes it there later too, its view gone. None with no
  /// console to take it.
  TakePrompt? bindPrompt(String session) => _prompts[session]?.call();

  /// Whether a console sends [session]'s prompts.
  bool takesPrompt(String session) => _prompts.containsKey(session);

  /// Sends [text] to [session]'s console as the owner's prompt, the
  /// pictures [images] before its words; false with none to take it, or
  /// when it would not. [onDropped] is called once if the console took it
  /// and never typed it.
  bool sendPrompt(
    String session,
    String text, {
    List<String> images = const [],
    required void Function() onDropped,
  }) =>
      bindPrompt(session)?.call(text, images: images, onDropped: onDropped) ??
      false;

  /// The ways chosen of [session]'s list given at [list]
  /// (`SessionSummary.suggestionsAt`), or of the window's own under an
  /// error, keyed by that error (`windowWaysList`), a new set each time one
  /// is chosen. A later list starts with none chosen, the same way in it
  /// too: «не надо в новом списке отмечать серым то, что нажималось ранее,
  /// а не сейчас. если вернула мне ту же подсказку, значит так надо» (the
  /// owner, 2026-11-29).
  ///
  /// The lists chosen of last are kept, [_listsKept] of them, and as many
  /// spent ones ([spentWaysList]) apart: a way chosen of the session's list
  /// leaves those chosen under an error chosen, and the other way round.
  Set<String> of(String session, {Object? list}) =>
      _keptOf(list)[session]?[list] ?? const {};

  /// Where the ways chosen of [list] are kept: a spent list's apart.
  Map<String, Map<Object?, Set<String>>> _keptOf(Object? list) =>
      list is SpentWaysList ? _ofSpent : _of;

  /// How many lists of a session's [of] keeps the chosen ways of.
  static const _listsKept = 4;

  /// Says [way] of [session]'s list given at [list] was pressed, in
  /// History, in the summary or on a strip.
  void choose(String session, String way, {Object? list}) {
    final lists = _keptOf(list).putIfAbsent(session, () => {});
    final chosen = of(session, list: list);
    // Chosen last, kept last.
    lists.remove(list);
    lists[list] = chosen.contains(way.trim())
        ? chosen
        : {...chosen, way.trim()};
    while (lists.length > _listsKept) {
      lists.remove(lists.keys.first);
    }
    notifyListeners();
  }

  /// What the terminal's strip sent into a session's console, by session:
  /// whether it still waits to be typed, and the wake that asks again.
  final _stripSends = <String, ({bool Function() waits, Timer wake})>{};

  static const _stripAsks = Duration(milliseconds: 200);

  /// Says a way pressed on the strip of [session] is sent, and [waits] while
  /// its console has not typed it with its Enter: the strip takes no press
  /// till then. A phrase pressed right after a command took its place or
  /// went under one Enter with it (the review of task 495, finding 1).
  void stripSent(String session, bool Function() waits) {
    _stripSends.remove(session)?.wake.cancel();
    if (!waits()) return;
    _stripSends[session] = (
      waits: waits,
      wake: Timer.periodic(_stripAsks, (_) {
        if (!stripSending(session)) {
          _stripSends.remove(session)?.wake.cancel();
          notifyListeners();
        }
      }),
    );
    notifyListeners();
  }

  /// Whether what the strip of [session] sent still waits ([stripSent]).
  bool stripSending(String session) => _stripSends[session]?.waits() ?? false;

  /// The ways chosen by being put into History's prompt of a session and
  /// not sent since, by session, each with the key of its list ([of]).
  final _put = <String, List<PutWay>>{};

  /// Says [ways] of [session]'s stand in History's prompt, chosen by that,
  /// or are back in it unsent.
  void put(String session, List<PutWay> ways) {
    if (ways.isNotEmpty) (_put[session] ??= []).addAll(ways);
  }

  /// The ways [put] into History's prompt of [session], which is sent with
  /// them: they stay chosen.
  List<PutWay> sent(String session) => _put.remove(session) ?? const [];

  /// Says History's prompt of [session] was wiped with the ways [put] into
  /// it: they are chosen no more, «можно возвращать цвет ранее нажатым, если
  /// промпт очищается» (the owner's task 495, 2026-12-26).
  void wiped(String session) {
    final ways = _put.remove(session);
    if (ways == null) return;
    for (final (:list, :way) in ways) {
      final lists = _keptOf(list)[session];
      final chosen = lists?[list];
      if (chosen == null) continue;
      lists![list] = {
        for (final each in chosen)
          if (each != way) each,
      };
    }
    notifyListeners();
  }
}
