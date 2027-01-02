import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart' show Same;
import '../app/formatting.dart' show formatDuration;
import '../console/console_font.dart';
import '../console/drawer_colour.dart' show historyPaint;
import '../console/drawer_line.dart' show drawerLineColours;
import '../console/session_words.dart' show recommendedSign;
import '../core/model/helper_numbers.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_glyphs.dart' show timeColour;
import '../markdown/md_text.dart' show mdColumns;
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agents_block.dart' show markCalling;
import '../shared/window_measure.dart';
import 'tracker_feed.dart' show TrackerActionWord;
import 'tracker_grid.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerOfferPressGap, trackerOfferTipped;
import 'tracker_pill.dart' show trackerStatusClosed;

// The owner's word on a stage: which of «Accept», «Accept stage» and
// «Return ▾» an item offers, one rule for its card on the panel and its
// tab, and the buttons that say them. See «Окно» of
// `docs/records/2026-11-30-tracker-stages-design.md`.

/// What the owner can press on [TrackerStageActions.number] now: [accept]
/// at the last stage of a task, [acceptStage] at any other, and a return
/// to each stage of [returnTo]. A press carries [stage] and [since], read
/// off the very row the buttons are drawn from: the helper refuses one
/// the item has moved on from (`tracker_stage_stale`). A task the owner
/// accepted on its last stage already ([acceptedLast]) offers no
/// «Accept» again while its holder lives: it waits for it to close it.
///
/// A release at its gate before publishing ([publishes]) is accepted with
/// its [composition], the tasks the owner sees; while the window does not
/// know them, or a task of it is not done ([unfinished]), «Accept stage»
/// is held back ([heldBack]), and the unfinished are offered to be moved
/// to the next release instead ([moves]).
///
/// While the owner has a question to answer on the item ([asked], task 267)
/// what accepts is [held]: the buttons stand quiet, and nothing is pressed
/// by them, as the helper refuses it (`tracker_question_open`).
final class TrackerStageActions {
  const TrackerStageActions({
    required this.number,
    this.accept = false,
    this.acceptStage = false,
    this.byWord = false,
    this.byNumber = false,
    this.phrase,
    this.acceptedLast = false,
    this.returnTo = const [],
    this.stage,
    this.since,
    this.names = const {},
    this.publishes = false,
    this.heldBack = false,
    this.composition,
    this.unfinished = const [],
    this.over,
    this.stop = false,
    this.moreTimeOnly = false,
    this.round = 0,
    this.rounds,
    this.worked = Duration.zero,
    this.limit,
    this.asked = const [],
    this.skip,
    this.advice,
    this.adviceReason,
    this.openComments = 0,
  });

  /// Nothing to press.
  static const none = TrackerStageActions(number: 0);

  final int number;
  final bool accept;
  final bool acceptStage;

  /// Whether the owner's words accept the stage too: a task at a gate
  /// goes on, or on its last stage closes, once their last words end in
  /// the phrase that names the gate ([phrase]), which the helper reads
  /// itself (tasks 170 and 256), and so does an epic at a gate on their
  /// words in its feed (task 213), on its last stage too, where they are
  /// the owner's verdict and its lead closes it (task 233). The buttons say
  /// so under «Accept stage».
  final bool byWord;

  /// The phrase that accepts the gate, without the item's number, as the
  /// helper says it (`TrackerStageMark.accept`, task 256).
  final String? phrase;

  /// Whether the owner's words naming no item, where [byWord] reads them,
  /// may be another's as well: an epic at such a gate with a task of it on
  /// review, or such a task while its epic waits at such a gate. The helper
  /// then says them to the one whose gate they accept by their form, and
  /// to neither when they fit both or none (the first review of task 233);
  /// the line under «Accept stage» asks for the word with the item's
  /// number, which goes to it whatever the other's gate takes (the review
  /// of task 213, Minor-3).
  final bool byNumber;

  /// The owner accepted the task on its last stage in this wait, and the
  /// session that heard it lives: it closes the task now.
  final bool acceptedLast;

  /// The keys of the stages the owner can return the item to, in the
  /// order of its cycle.
  final List<String> returnTo;

  /// The key of the stage the item waits at: a task's stage, an epic's
  /// gate.
  final String? stage;

  /// The wait the item is in ([TrackerItem.waitSince]).
  final int? since;

  /// The names of the stages of the item's cycle, by their keys.
  final Map<String, String> names;

  /// Whether the item is a release at its gate before its last stage, where
  /// the owner accepts its composition and lets it be published.
  final bool publishes;

  /// Whether «Accept stage» of a release that [publishes] is held back: its
  /// composition is not known yet, or a task of it is not done.
  final bool heldBack;

  /// The numbers of the tasks of a release that [publishes], as the owner
  /// sees them: «Accept stage» sends them. None while the window does not
  /// know them, and for any other item.
  final List<int>? composition;

  /// The live tasks of a release that [publishes] that are not done, by
  /// number: they hold it, and the owner may move them to the next.
  final List<int> unfinished;

  /// Why the task stopped at a limit of [stage] (task 72); none when it
  /// did not. Then «Continue» is offered instead of «Accept stage»: «One
  /// more round» and «Anew», or for a call of the session one «Continue».
  final TrackerOverReason? over;

  /// Whether «Stop» is offered: the time ran out and the session works on.
  final bool stop;

  /// Whether «One more round» only adds time: the stage has no limit of
  /// rounds, or it stopped for time.
  final bool moreTimeOnly;

  /// The round of [stage] the task is in, the rounds allowed with what the
  /// owner added, its work and its time allowed: what the line over the
  /// buttons says.
  final int round;
  final int? rounds;
  final Duration worked;
  final Duration? limit;

  /// The questions the owner has to answer before anything is accepted, by
  /// number.
  final List<int> asked;

  /// The key of the next stage, when the owner may let the session pass it
  /// over as they accept this one: an optional one, not the last (task
  /// 267).
  final String? skip;

  /// The press the session advises on the acceptance, and why
  /// ([adviceReason], task 267): starred as a question's advised answer is.
  /// None while nothing is accepted. «Accept and skip» has none: a skip
  /// the session advises with a question, a judge's verdict with it.
  final TrackerStageAdvice? advice;
  final String? adviceReason;

  /// The owner's open comments on what the task changed
  /// ([TrackerItem.openComments]): said beside its acceptance, which they do
  /// not hold.
  final int openComments;

  /// All of it, compared by `==`: what a list of offers built with these
  /// draws of them.
  Object get drawn => (
    number: number,
    accept: accept,
    acceptStage: acceptStage,
    byWord: byWord,
    byNumber: byNumber,
    phrase: phrase,
    acceptedLast: acceptedLast,
    returnTo: Same(returnTo),
    stage: stage,
    since: since,
    names: Same(names),
    publishes: publishes,
    heldBack: heldBack,
    composition: Same(composition),
    unfinished: Same(unfinished),
    over: over,
    stop: stop,
    moreTimeOnly: moreTimeOnly,
    round: round,
    rounds: rounds,
    worked: worked,
    limit: limit,
    asked: Same(asked),
    skip: skip,
    advice: advice,
    adviceReason: adviceReason,
    openComments: openComments,
  );

  /// [openComments] in words; null when nothing is accepted, or none is open.
  String? openCommentsSaid(AppLocalizations words) =>
      openComments > 0 && (accept || acceptStage)
      ? words.lineCommentsOpenNear(openComments)
      : null;

  /// The label of «Accept», or of «Accept and skip» the next stage with
  /// [skipping], after [recommendedSign] when the session advises it.
  String acceptLabel(AppLocalizations words, {bool skipping = false}) {
    final label = switch ((skipping, skip)) {
      (true, final skip?) => words.trackerStageAcceptSkip(nameOf(skip)),
      _ => words.trackerStageAccept,
    };
    return _advised(skipping) ? '$recommendedSign $label' : label;
  }

  /// The tip over the press the session advises: its reason, as over a
  /// question's advised answer; none over any other.
  String? adviceTip(AppLocalizations words, {bool skipping = false}) {
    if (!_advised(skipping)) return null;
    return switch (adviceReason) {
      final reason? => words.trackerOfferRecommendedTip(reason),
      null => words.trackerOfferRecommendedTipBare,
    };
  }

  bool _advised(bool skipping) =>
      !skipping && advice == TrackerStageAdvice.accept;

  /// Whether the item waits for the owner's acceptance, [held] or not.
  bool get accepts => (accept || acceptStage) && stage != null && since != null;

  /// Whether the acceptance waits for the owner's answers ([asked]).
  bool get held => accepts && asked.isNotEmpty;

  bool get isEmpty =>
      !accept &&
      !acceptStage &&
      returnTo.isEmpty &&
      unfinished.isEmpty &&
      over == null;

  /// The owner's answer [action] to the stop; none when the task did not
  /// stop.
  TrackerChange? limitPress(TrackerLimitAction action) =>
      switch ((over, stage, since)) {
        (_?, final stage?, final since?) => TrackerStageLimitPress(
          number: number,
          stage: stage,
          since: since,
          action: action,
        ),
        _ => null,
      };

  /// The name of the stage [key] in the cycle, or the key itself.
  String nameOf(String key) => names[key] ?? key;

  /// The press of «Accept»; none when it is not offered, or is [held].
  TrackerChange? get accepted => _accepted(null);

  /// The press of «Accept and skip» of the next stage ([skip]); none when
  /// it is not offered, or is [held].
  TrackerChange? get acceptedSkipping => switch (skip) {
    final skip? => _accepted(skip),
    null => null,
  };

  TrackerChange? _accepted(String? skip) => switch ((stage, since)) {
    (final stage?, final since?) when accepts && !held => TrackerAcceptStage(
      number: number,
      stage: stage,
      since: since,
      composition: composition,
      skip: skip,
    ),
    _ => null,
  };

  /// The press of «Move the unfinished to the next»: each of [unfinished]
  /// out of this release to the next one, in number order, made one after
  /// another; the other releases a task is in keep it (task 420).
  List<TrackerChange> get moves => [
    for (final task in unfinished)
      TrackerMoveToRelease(number: task, release: 'next', from: number),
  ];

  /// The press of «Return ▾» to [key], with [text], the owner's words,
  /// first in the feed when there are any, their pictures [images] and their
  /// [files] with them.
  TrackerChange returned(
    String key, {
    String? text,
    List<String> images = const [],
    List<String> files = const [],
  }) => TrackerReturnToStage(
    number: number,
    images: images,
    files: files,
    stage: key,
    text: switch (text?.trim()) {
      final said? when said.isNotEmpty => said,
      _ => null,
    },
  );
}

/// The key of the stage [item] stands at, as [trackerStageKey] reads it.
String? trackerStageOf(TrackerItem item) => trackerStageKey(item.stage);

/// What the owner can press on [item] as [ref] says its workflow. Nothing
/// while it does not wait for the owner — a task not on review, an epic at
/// no gate or closed — nor for an item the helper cannot write, one from
/// before the stages, or a helper from before them ([ref] null). An item
/// at a stage its cycle no longer has offers a return to any stage of the
/// cycle; a task there is also accepted as at a gate before its last stage,
/// as the helper takes it (its type may have left the stage out since it
/// handed it over, task 104), an epic or a release is not. One with no wait
/// number cannot be accepted, nor can a task
/// accepted on its last stage already ([TrackerItem.accepted]) while the
/// session that heard it lives ([heardLive], [trackerHeardLive]). With it
/// gone, «Accept» is offered again: the helper tells the live holder or
/// the epic's live lead, who then heard it, or closes the task.
///
/// A release waits at a gate as an epic does. At its gate before the last
/// stage its «Accept stage» carries [composition], the tasks the owner sees
/// ([trackerReleaseComposition]); with none known, or with [unfinished]
/// tasks ([trackerReleaseUnfinished]), it is held back, and the unfinished
/// are offered to be moved instead. With releases off a release offers
/// nothing: the helper refuses every change of it.
///
/// [around] are the items the owner's words naming none might go to
/// besides [item] — an epic's tasks, a task's epic — for
/// [TrackerStageActions.byNumber]; none, and the bare word is offered.
TrackerStageActions trackerStageActions(
  TrackerItem item,
  TrackerWorkflowRef? ref, {
  bool heardLive = true,
  List<int>? composition,
  List<int> unfinished = const [],
  Iterable<TrackerItem> around = const [],
}) {
  if (ref == null || item.duplicate || item.headerBroken) {
    return TrackerStageActions.none;
  }
  if (item.isRelease && !ref.releasesOn) return TrackerStageActions.none;
  final cycle = ref.cycleOf(item);
  if (cycle == null || cycle.isEmpty) return TrackerStageActions.none;
  if (!item.isEpic && !item.isRelease && item.stoppedAtLimit) {
    return _limitActions(item, cycle);
  }
  final String? key;
  if (item.isEpic || item.isRelease) {
    key = item.closed == null ? trackerStageKey(item.atGate) : null;
  } else {
    // At work on a gate the owner let it go on at with «Continue», the
    // gate's acceptance is still open (task 231, Б1).
    key = item.status == TrackerStatus.review || item.resumedWait != null
        ? trackerStageOf(item)
        : null;
  }
  if (key == null) return TrackerStageActions.none;
  final at = cycle.indexWhere((stage) => stage.id == key);
  final inCycle = at >= 0;
  final isTask = !item.isEpic && !item.isRelease;
  final last = isTask && inCycle && at == cycle.length - 1;
  // Let go on at a gate before its last stage only, as the helper takes
  // the press (`TrackerDesk.acceptStage`).
  final resumed = isTask && item.status != TrackerStatus.review;
  if (resumed && !(inCycle && cycle[at].gate && !last)) {
    return TrackerStageActions.none;
  }
  final since = resumed ? item.resumedWait : item.waitSince;
  // A release's gate before its last stage, as the helper's
  // `TrackerStageRules.publishes` tells it.
  final publishes =
      item.isRelease && inCycle && at == cycle.length - 2 && cycle[at].gate;
  final moving = publishes ? (List.of(unfinished)..sort()) : const <int>[];
  // The owner's word on the last stage is said: the helper takes a second
  // «Accept» for a stale one while the session that heard it lives.
  final acceptedLast =
      last && heardLive && trackerStageKey(item.accepted) == key;
  final accepts = (inCycle || isTask) && since != null && !acceptedLast;
  final heldBack =
      publishes && accepts && (composition == null || moving.isNotEmpty);
  // The helper reads the owner's words at a gate of the task's cycle
  // only: on a stage the cycle lost, only the press accepts. A task's last
  // stage too, «задачу принимаю» (task 256); an epic's gates (task 213),
  // its last, «эпик принимаю», the owner's verdict its lead closes it on
  // (task 233); a release's gate before publishing (task 290), its other
  // gates only the press passes.
  final phrase = inCycle ? cycle[at].accept : null;
  final skip = accepts && !last && !item.isRelease && inCycle
      ? _skippable(cycle, at)
      : null;
  final byWord =
      inCycle &&
      cycle[at].gate &&
      accepts &&
      phrase != null &&
      (!item.isRelease || publishes);
  return TrackerStageActions(
    number: item.number,
    accept: accepts && last,
    acceptStage: accepts && !last && !heldBack,
    byWord: byWord,
    // Let go on, the task is at work: the console gives bare words only
    // to one on review, so they carry its number (the second review of
    // task 231, finding 3). A release's always: its lead's console may hold
    // a task on review or another release besides, which the window does
    // not see whole (task 290).
    byNumber:
        byWord &&
        (item.isRelease ||
            resumed ||
            around.any((other) => _sharesTheWords(item, other, ref))),
    phrase: byWord ? phrase : null,
    acceptedLast: acceptedLast,
    // Let go on, the task is at work: «Return ▾» is no answer here.
    returnTo: [
      if (!resumed)
        for (final stage in inCycle ? cycle.take(at + 1) : cycle) stage.id,
    ],
    stage: key,
    since: since,
    names: {for (final stage in cycle) stage.id: stage.name},
    publishes: publishes,
    heldBack: heldBack,
    composition: publishes ? composition : null,
    unfinished: moving,
    asked: item.openQuestions,
    skip: skip,
    // An advice the owner answered already, from a helper that kept it,
    // stars nothing (codex review of task 267, round 2).
    advice: accepts && trackerStageKey(item.accepted) != key
        ? item.advice
        : null,
    adviceReason: item.adviceReason,
    openComments: item.openComments,
  );
}

/// The key of the stage after the one at [at] in [cycle], when the owner
/// may let a session pass it over, as the helper reads it
/// (`TrackerCycle.skippable`): an optional one, not the last.
String? _skippable(List<TrackerStageMark> cycle, int at) {
  final next = at + 1;
  return next < cycle.length - 1 && cycle[next].optional
      ? cycle[next].id
      : null;
}

/// How many decisions of the owner [item] waits for (task 267): its open
/// findings and questions, a periodic task's edit (task 334), and the
/// acceptance of the stage it was handed over at beside them. None when the
/// acceptance alone waits: the pill that says «waits for you» says it
/// already (the owner's choice of 2026-12-12).
int trackerToDecide(
  TrackerItem item,
  TrackerWorkflowRef? ref, {
  bool heardLive = true,
}) {
  final open = item.waitingOffers.length;
  if (open == 0) return 0;
  final accepts =
      !item.isRelease &&
      !trackerIsClosedItem(item) &&
      trackerStageActions(item, ref, heardLive: heardLive).accepts;
  return open + (accepts ? 1 : 0);
}

/// Whether [item] is closed: a task done or dropped, an epic or a release
/// closed.
bool trackerIsClosedItem(TrackerItem item) => item.isEpic || item.isRelease
    ? item.closed != null
    : trackerStatusClosed(item.status);

/// Whether the owner's words naming no item, said where [item]'s are read,
/// may go to [other] as well, as the helper chooses whom they are said to
/// (`TrackerDesk.epicAddressee`, task 213): for an epic, an open task of it
/// on review; for a task, its epic waiting at a gate before its last stage
/// ([trackerEpicWaitsOnWords]).
bool _sharesTheWords(
  TrackerItem item,
  TrackerItem other,
  TrackerWorkflowRef ref,
) {
  if (other.number == item.number || other.closed != null) return false;
  if (item.isEpic) {
    return !other.isEpic &&
        !other.isRelease &&
        other.epic == item.number &&
        other.status == TrackerStatus.review;
  }
  return other.isEpic &&
      other.number == item.epic &&
      trackerEpicWaitsOnWords(other, ref);
}

/// Whether epic [epic] waits where the owner's words pass it, as the helper
/// reads them (`TrackerDesk.waitsOnWords`, task 213): open, standing at the
/// gate it waits at, a gate of its cycle in [ref], its last stage too
/// (task 233).
bool trackerEpicWaitsOnWords(TrackerItem epic, TrackerWorkflowRef ref) {
  final key = trackerStageKey(epic.atGate);
  final cycle = ref.cycleOf(epic);
  if (!epic.isEpic || epic.closed != null || key == null || cycle == null) {
    return false;
  }
  if (trackerStageOf(epic) != key) return false;
  final at = cycle.indexWhere((stage) => stage.id == key);
  return at >= 0 && cycle[at].gate;
}

/// The quiet line under «Accept stage» that says the owner's words accept
/// the stage too ([TrackerStageActions.byWord]): the phrase that names the
/// gate (task 256), after the item's number when words naming none may be
/// another's as well ([TrackerStageActions.byNumber]). None where words
/// accept nothing.
String? trackerStageByWordLine(
  AppLocalizations words,
  TrackerStageActions actions,
) {
  final phrase = actions.phrase;
  // Held by a question, the words alone accept nothing either.
  if (!actions.byWord || phrase == null || actions.accepted == null) {
    return null;
  }
  return words.trackerStageAcceptByPhrase(
    actions.byNumber ? '#${actions.number} $phrase' : phrase,
  );
}

/// What the owner can press on task [item] stopped at a stage's limit
/// (task 72): «Stop» while its time ran out and it works on, «Continue»
/// with «One more round» and «Anew», or one «Continue» for a call of its
/// session; «Return ▾» to the stage it stands on or one before it. Handed
/// over at a gate with its session's call, or with the gate's time run out,
/// it offers «Accept stage» beside «Continue» as well, and the line under
/// them names both phrases: the acceptance answers the stop too (task 231).
TrackerStageActions _limitActions(
  TrackerItem item,
  List<TrackerStageMark> cycle,
) {
  final limits = item.limits!;
  final over = limits.over!;
  final mark = cycle.where((stage) => stage.id == limits.stage).firstOrNull;
  final current = trackerStageOf(item);
  final at = current == null
      ? -1
      : cycle.indexWhere((stage) => stage.id == current);
  final limit = mark?.limit;
  // The session's call at a gate, or the gate's time run out, handed over:
  // the owner's acceptance answers it too, by «Accept stage» or by their
  // words (task 231, А1).
  final acceptable =
      item.status == TrackerStatus.review &&
      over != TrackerOverReason.rounds &&
      at >= 0 &&
      at != cycle.length - 1 &&
      cycle[at].gate &&
      cycle[at].id == limits.stage;
  final phrase = acceptable ? cycle[at].accept : null;
  return TrackerStageActions(
    number: item.number,
    acceptStage: acceptable,
    byWord: phrase != null,
    phrase: phrase,
    // A question open holds the acceptance as at any gate (task 267).
    asked: acceptable ? item.openQuestions : const [],
    // So does the session's advice show by «Accept» (codex review of task
    // 267, round 2).
    // An advice on a gate the owner accepted already stars nothing (codex
    // review of task 267, round 3).
    advice: acceptable && trackerStageKey(item.accepted) != limits.stage
        ? item.advice
        : null,
    adviceReason: item.adviceReason,
    returnTo: [
      for (final stage in at >= 0 ? cycle.take(at + 1) : cycle) stage.id,
    ],
    stage: limits.stage,
    since: item.waitSince,
    names: {for (final stage in cycle) stage.id: stage.name},
    over: over,
    stop:
        over == TrackerOverReason.time && item.status == TrackerStatus.working,
    moreTimeOnly: over == TrackerOverReason.time || mark?.rounds == null,
    round: limits.round,
    rounds: switch (mark?.rounds) {
      final rounds? => rounds + limits.extraRounds,
      null => null,
    },
    worked: limits.worked,
    limit: limit == null ? null : limit + limits.extraTime,
  );
}

/// What the owner's «continue» gives at a stop of [actions] (task 288),
/// the selector of `trackerLimitByWordGives`: `round` where the first item
/// of «Continue ▾» is «One more round», `minutes` where it is «30 more
/// minutes», `other` at the session's call, whose «Continue» only goes on.
String trackerLimitWordGives(TrackerStageActions actions) =>
    switch (actions.over) {
      TrackerOverReason.stuck || null => 'other',
      _ when actions.moreTimeOnly => 'minutes',
      _ => 'round',
    };

/// The line over the buttons of a task stopped at a stage's limit (task
/// 72): its rounds used, its time run out, or its session calling; none
/// when it did not stop.
String? trackerLimitLine(AppLocalizations words, TrackerStageActions actions) {
  final stage = actions.stage;
  if (stage == null) return null;
  final name = actions.nameOf(stage);
  return switch (actions.over) {
    TrackerOverReason.rounds => words.trackerLimitRoundsLine(
      name,
      actions.round,
      actions.rounds ?? actions.round,
    ),
    TrackerOverReason.time => words.trackerLimitTimeLine(
      name,
      formatDuration(words, actions.worked),
      formatDuration(words, actions.limit ?? actions.worked),
    ),
    TrackerOverReason.stuck => words.trackerLimitStuckLine(name),
    null => null,
  };
}

/// Whether [item] is a task the owner accepted on its last stage while the
/// session that heard it lives ([TrackerStageActions.acceptedLast]): it
/// waits for that session to close it, not for the owner, and its pill
/// says «accepted».
bool trackerAcceptedLast(
  TrackerItem item,
  TrackerWorkflowRef? ref, {
  bool heardLive = true,
}) =>
    item.status == TrackerStatus.review &&
    item.accepted != null &&
    trackerStageActions(item, ref, heardLive: heardLive).acceptedLast;

/// One task of a release's composition as the owner sees it on its card.
typedef TrackerReleaseTask = ({int number, String title});

/// The composition of release [release] of [list], by number: its live
/// tasks and those the archive's rows ([archive]) put in it, a live one
/// winning over its archived row, as the helper's desk counts them
/// (`releaseTasks`). None while the archive is not read whole at the
/// version [list] names: the window does not know every task of it then.
/// A list that names no archive has none, and its live tasks are all.
List<TrackerReleaseTask>? trackerReleaseComposition(
  TrackerList list,
  int release,
  TrackerArchiveRows? archive,
) {
  final version = list.archiveVersion;
  final List<TrackerArchiveRow> archived;
  if (version == null) {
    if ((list.archivedReleaseCounts[release] ?? 0) > 0) return null;
    archived = const [];
  } else {
    if (archive == null || archive.version != version || !archive.complete) {
      return null;
    }
    archived = archive.rows;
  }
  final tasks = <int, String>{
    for (final row in archived)
      if (!row.isEpic && !row.isRelease && row.releases.contains(release))
        row.number: row.title,
    for (final task in list.tasksOfRelease(release)) task.number: task.title,
  };
  return [
    for (final number in tasks.keys.toList()..sort())
      (number: number, title: tasks[number]!),
  ];
}

/// The live tasks of release [release] of [list] that are not done, by
/// number: the archived ones are all done.
List<int> trackerReleaseUnfinished(TrackerList list, int release) => [
  for (final task in list.tasksOfRelease(release))
    if (task.status != TrackerStatus.done) task.number,
]..sort();

/// The name of the stage [item] stands at, as [ref] names it; its key when
/// the cycle has no such stage or the helper says no workflow; none before
/// the first.
String? trackerStageName(TrackerItem item, TrackerWorkflowRef? ref) {
  final key = trackerStageOf(item);
  if (key == null) return null;
  return trackerStageNameOf(key, ref?.cycleOf(item));
}

/// The name of the stage [key] in [cycle], or the key itself.
String trackerStageNameOf(String key, List<TrackerStageMark>? cycle) =>
    cycle?.where((stage) => stage.id == key).firstOrNull?.name ?? key;

/// Whether [item] stands at a stage its cycle no longer has.
bool trackerStageGone(TrackerItem item, TrackerWorkflowRef? ref) {
  final key = trackerStageOf(item);
  final cycle = ref?.cycleOf(item);
  return key != null && cycle != null && !cycle.any((stage) => stage.id == key);
}

/// Whether closing [item] closes a task of the stages off its last stage,
/// which the owner is asked about first: at any other, or at one the cycle
/// no longer has. Not an epic or a release, not a task from before the
/// stages, not one with no stage yet.
bool trackerClosesOffLast(TrackerItem item, TrackerWorkflowRef? ref) {
  if (item.isEpic || item.isRelease) return false;
  final key = trackerStageOf(item);
  final cycle = ref?.cycleOf(item);
  if (key == null || cycle == null || cycle.isEmpty) return false;
  return cycle.last.id != key;
}

/// The buttons of [actions]: «Accept» or «Accept stage», and «Return ▾»
/// with a menu of the stages. [keyPrefix] starts their keys,
/// `<keyPrefix>-stage-accept`, `-accept-stage`, `-return`. On a card they
/// are the panel's small buttons; [onGrid], in a task's tab, the
/// console's words ([TrackerActionWord]). [menu] is the return menu's
/// controller, for one who must know whether it is open; none, its own.
/// [onReturn] makes the return to a stage itself, with what it adds;
/// none, [onChange] is given the bare return. A release with unfinished
/// tasks ([TrackerStageActions.unfinished]) offers «Move the unfinished to
/// the next» (`<keyPrefix>-release-move`), which hands [onMoves] every move
/// at once, to be made one after another; without [onMoves], no such
/// button.
///
/// A task stopped at a stage's limit (task 72) offers «Stop»
/// (`<keyPrefix>-stage-stop`) and «Continue ▾» (`-stage-continue`, its
/// items `-stage-continue-more` and `-stage-continue-anew`) instead of
/// «Accept stage», or one «Continue» for a call of its session, under the
/// line that says why it stopped (`-stage-limit-line`).
class TrackerStageButtons extends StatefulWidget {
  const TrackerStageButtons({
    super.key,
    required this.actions,
    required this.onChange,
    required this.keyPrefix,
    this.menu,
    this.onGrid = false,
    this.onReturn,
    this.onMoves,
    this.onAsked,
  });

  final TrackerStageActions actions;

  /// Takes the owner to the first question that holds the acceptance
  /// ([TrackerStageActions.held], task 267): a press on the line that says
  /// it. With none the line is words alone.
  final VoidCallback? onAsked;

  final void Function(TrackerChange change) onChange;
  final void Function(String key)? onReturn;
  final void Function(List<TrackerChange> changes)? onMoves;
  final String keyPrefix;
  final MenuController? menu;
  final bool onGrid;

  @override
  State<TrackerStageButtons> createState() => _TrackerStageButtonsState();
}

class _TrackerStageButtonsState extends State<TrackerStageButtons> {
  MenuController? _ownMenu;
  final _continueMenu = MenuController();

  MenuController get _menu => widget.menu ?? (_ownMenu ??= MenuController());

  void _answer(TrackerLimitAction action) {
    final press = widget.actions.limitPress(action);
    if (press != null) widget.onChange(press);
  }

  Widget _button(
    String key,
    String label,
    VoidCallback? onPressed, {
    String? tip,
  }) => trackerOfferTipped(tip, _press(key, label, onPressed));

  Widget _press(String key, String label, VoidCallback? onPressed) {
    if (widget.onGrid) {
      return TrackerActionWord(
        key: ValueKey(key),
        word: label,
        enabled: onPressed != null,
        onPressed: onPressed,
      );
    }
    final theme = Theme.of(context);
    return TextButton(
      key: ValueKey(key),
      style: TextButton.styleFrom(
        minimumSize: Size.zero,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      onPressed: onPressed,
      child: Text(label, style: theme.textTheme.bodySmall),
    );
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.actions;
    if (actions.isEmpty) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final prefix = widget.keyPrefix;
    final accepted = actions.accepted;
    final skipping = actions.acceptedSkipping;
    final moreMinutes = HelperNumbers.of(context, HelperNumber.moreTimeMinutes);
    final onMoves = widget.onMoves;
    final buttons = <Widget>[
      if (actions.unfinished.isNotEmpty && onMoves != null)
        _button(
          '$prefix-release-move',
          words.trackerReleaseMoveUnfinished,
          () => onMoves(actions.moves),
        ),
      if (actions.accepts)
        _button(
          actions.accept
              ? '$prefix-stage-accept'
              : '$prefix-stage-accept-stage',
          actions.acceptLabel(words),
          accepted == null ? null : () => widget.onChange(accepted),
          tip: actions.adviceTip(words),
        ),
      if (actions.skip != null)
        _button(
          '$prefix-stage-accept-skip',
          actions.acceptLabel(words, skipping: true),
          skipping == null ? null : () => widget.onChange(skipping),
          tip: actions.adviceTip(words, skipping: true),
        ),
      if (actions.stop)
        _button(
          '$prefix-stage-stop',
          words.trackerLimitStop,
          () => _answer(TrackerLimitAction.stop),
        ),
      if (actions.over == TrackerOverReason.stuck)
        _button(
          '$prefix-stage-continue',
          words.trackerLimitGoOn,
          () => _answer(TrackerLimitAction.oneMore),
        )
      else if (actions.over != null)
        MenuAnchor(
          controller: _continueMenu,
          style: panelMenuStyle(theme),
          menuChildren: WindowSized.all([
            MenuItemButton(
              key: ValueKey('$prefix-stage-continue-more'),
              style: panelMenuItemStyle(theme),
              onPressed: () => _answer(TrackerLimitAction.oneMore),
              child: Text(
                actions.moreTimeOnly
                    ? words.trackerLimitMoreTime(moreMinutes)
                    : words.trackerLimitOneMore,
              ),
            ),
            MenuItemButton(
              key: ValueKey('$prefix-stage-continue-anew'),
              style: panelMenuItemStyle(theme),
              onPressed: () => _answer(TrackerLimitAction.anew),
              child: Text(words.trackerLimitAnew),
            ),
          ]),
          builder: (context, menu, _) => _button(
            '$prefix-stage-continue',
            words.trackerLimitContinue,
            () => menu.isOpen ? menu.close() : menu.open(),
          ),
        ),
      if (actions.returnTo.isNotEmpty)
        MenuAnchor(
          controller: _menu,
          style: panelMenuStyle(theme),
          menuChildren: WindowSized.all([
            for (final key in actions.returnTo)
              MenuItemButton(
                key: ValueKey('$prefix-stage-return-$key'),
                style: panelMenuItemStyle(theme),
                onPressed: () => switch (widget.onReturn) {
                  final onReturn? => onReturn(key),
                  null => widget.onChange(actions.returned(key)),
                },
                child: Text(actions.nameOf(key)),
              ),
          ]),
          builder: (context, menu, _) => _button(
            '$prefix-stage-return',
            words.trackerStageReturn,
            () => menu.isOpen ? menu.close() : menu.open(),
          ),
        ),
    ];
    final line = trackerLimitLine(words, actions);
    final Widget row;
    final TextStyle? lineStyle;
    if (widget.onGrid) {
      // Words on the console's grid, two blank cells between them, those
      // that do not fit on the next line.
      final grid = TrackerGrid.of(ConsoleFont.of(context));
      lineStyle = grid.text;
      row = Wrap(spacing: grid.across(2), children: buttons);
    } else {
      lineStyle = theme.textTheme.bodySmall;
      row = Wrap(spacing: 4, runSpacing: 4, children: buttons);
    }
    // A quiet line under «Accept stage» or «Continue»: the owner's word
    // does it too (tasks 72 and 170).
    // At a stop, «continue» does; at a gate's own stop the acceptance too
    // (task 231), unless a question holds it (task 267), named with the
    // task's number: the session may wait at another gate as well (the
    // first review of task 231, finding 10).
    // The word gives what the first item of «Continue ▾» does, and the
    // line says which (task 288): one more round, half an hour more, or,
    // at the session's call, just going on.
    final byWord = actions.over != null
        ? (actions.byWord && actions.phrase != null && !actions.held
                  ? words.trackerLimitAcceptOrContinueByWord(
                      '#${actions.number} ${actions.phrase}',
                    )
                  : words.trackerLimitContinueByWord) +
              words.trackerLimitByWordGives(
                trackerLimitWordGives(actions),
                moreMinutes,
              )
        : trackerStageByWordLine(words, actions);
    final asked = actions.held
        ? words.trackerStageAnswerFirst(actions.asked.first)
        : null;
    if (line == null && byWord == null && asked == null) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (line != null) ...[
          Text(
            line,
            key: ValueKey('$prefix-stage-limit-line'),
            style: lineStyle?.copyWith(color: markCalling(theme.brightness)),
          ),
          SizedBox(height: widget.onGrid ? 0 : 4),
        ],
        if (asked != null) ...[
          _button('$prefix-stage-answer-first', asked, widget.onAsked),
          SizedBox(height: widget.onGrid ? 0 : 4),
        ],
        row,
        if (byWord != null) ...[
          if (!widget.onGrid) const SizedBox(height: 2),
          _ByWord(
            key: ValueKey(
              actions.over != null
                  ? '$prefix-stage-continue-by-word'
                  : '$prefix-stage-accept-by-word',
            ),
            byWord,
            onGrid: widget.onGrid,
          ),
        ],
      ],
    );
  }
}

/// The quiet line that says the owner's word accepts the stage, or lets a
/// stopped task go on, too: in the card's small type, or on the console's grid in the colour of its words
/// at rest.
class _ByWord extends StatelessWidget {
  const _ByWord(this.text, {super.key, required this.onGrid});

  final String text;
  final bool onGrid;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (onGrid) {
      final brightness = theme.brightness;
      final grid = TrackerGrid.of(ConsoleFont.of(context));
      final line = drawerLineColours(brightness, historyPaint).line;
      return Text(
        text,
        style: grid.text.copyWith(color: timeColour(brightness, line)),
        strutStyle: grid.strut,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
      );
    }
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// What a press on the acceptance of a stage in a Conversation's list does
/// (task 267).
enum TrackerAcceptance {
  /// Shows the question that holds it ([TrackerStageActions.held]).
  answerFirst,
  accept,

  /// Accepts, and lets the session pass over the next stage.
  acceptSkip,
}

/// The presses of the acceptance [actions] offers, [columns] cells wide,
/// each where it stands on the console's grid, [trackerOfferPressGap] cells
/// apart, one that would pass the edge on the next line; and how many
/// [lines] they take. Held by a question, the line that says so stands over
/// them, and they are not [enabled].
({
  List<
    ({TrackerAcceptance kind, String label, int column, int line, bool enabled})
  >
  presses,
  int lines,
})
trackerAcceptancePresses(
  AppLocalizations words,
  TrackerStageActions actions,
  int columns,
) {
  final presses =
      <
        ({
          TrackerAcceptance kind,
          String label,
          int column,
          int line,
          bool enabled,
        })
      >[];
  var line = 0;
  if (actions.held) {
    presses.add((
      kind: TrackerAcceptance.answerFirst,
      label: words.trackerStageAnswerFirst(actions.asked.first),
      column: 0,
      line: line++,
      enabled: true,
    ));
  }
  var column = 0;
  for (final (kind, label) in [
    (TrackerAcceptance.accept, actions.acceptLabel(words)),
    if (actions.skip != null)
      (
        TrackerAcceptance.acceptSkip,
        actions.acceptLabel(words, skipping: true),
      ),
  ]) {
    final width = mdColumns(label);
    if (column > 0 && column + width > columns) {
      line++;
      column = 0;
    }
    presses.add((
      kind: kind,
      label: label,
      column: column,
      line: line,
      enabled: !actions.held,
    ));
    column += width + trackerOfferPressGap;
  }
  return (presses: presses, lines: line + 1);
}
