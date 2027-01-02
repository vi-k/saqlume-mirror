import 'package:clock/clock.dart';

import '../app/formatting.dart';
import '../core/model/load_pause.dart';
import '../core/model/routine_event.dart';
import '../core/model/routine_task.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../shared/rules/rule_copy.dart';
import 'routine_rule_choice.dart'
    show RoutineRuleChoice, RoutineRuleKind, routineMonthDay, routineWeekdays;

// How the window says a periodic task's parts (task 84): its rule, its
// next time and its last run, as its row and its tab show them.

/// [rule] as its header writes it (`every 30m`, `at 09:00 daily`,
/// `at 10:00 mon,wed`, `at 10:00 monthly 15`, `manual`,
/// `on low_power_mode:began`) in the owner's words; a rule this build cannot
/// read as it is written, and none as «on request». A rule
/// of one run is its moment alone, as near [now] says it, with its year when
/// another (task 393): the sign beside it says it runs once.
String routineRuleWords(AppLocalizations words, String? rule, {DateTime? now}) {
  if (rule == null || rule.isEmpty) return words.trackerRoutineOnRequest;
  final parts = rule.trim().split(RegExp(r'\s+'));
  switch (parts) {
    case [routineManualRule]:
      return words.trackerRoutineManual;
    case ['every', final interval]:
      final match = RegExp(r'^(\d+)([mhd])$').firstMatch(interval);
      final count = int.tryParse(match?.group(1) ?? '');
      if (match == null || count == null) return rule;
      // «каждый 1 час» is not how anyone says it (the trial of task 84).
      if (count == 1) return words.trackerRoutineEveryOne(match.group(2)!);
      return switch (match.group(2)) {
        'm' => words.trackerRoutineEveryMinutes(count),
        'h' => words.trackerRoutineEveryHours(count),
        _ => words.trackerRoutineEveryDays(count),
      };
    case ['at', final time, ...final on]:
      if (!RegExp(r'^\d{1,2}:\d{2}$').hasMatch(time)) return rule;
      switch (on) {
        case ['monthly', final day]:
          final monthDay = routineMonthDay(day);
          if (monthDay == null) return rule;
          return words.trackerRoutineAtMonthDay('$monthDay', time);
        case ['daily']:
          return words.trackerRoutineAtDaily(time);
        case [final days]:
          final named = days.split(',');
          if (!named.every(routineWeekdays.contains)) return rule;
          return words.trackerRoutineAtDays(
            named.map(words.trackerRoutineWeekday).join(', '),
            time,
          );
        default:
          return rule;
      }
    case ['once', _, _]:
      final choice = RoutineRuleChoice.parse(rule);
      if (choice == null || choice.kind != RoutineRuleKind.once) return rule;
      return formatTimeNearWithYear(
        words,
        choice.moment,
        now: now ?? clock.now(),
      );
    case ['on', ...]:
      final choice = RoutineRuleChoice.parse(rule);
      if (choice == null) return rule;
      final events = choice.events
          .map((event) => routineEventWords(words, event))
          .join('; ');
      return switch (choice.apart) {
        null => events,
        final apart => words.trackerRoutineEventsApart(
          events,
          routineApartWords(words, apart),
        ),
      };
    default:
      return rule;
  }
}

/// [event] as a line says it: «Low power mode: began, ended» (task 383).
String routineEventWords(AppLocalizations words, RoutineEventChoice event) =>
    words.trackerRoutineEventSaid(
      routineEventName(words, event.kind),
      [
        for (final moment in RoutineMoment.values)
          if (event.moments.contains(moment))
            words.trackerRoutineMoment(moment.name),
      ].join(', '),
    );

/// [apart] of a rule on events as it is read: «1h» as «1 h» (task 383).
String routineApartWords(AppLocalizations words, String apart) =>
    words.trackerRoutineApartOf(
      apart.substring(apart.length - 1),
      int.parse(apart.substring(0, apart.length - 1)),
    );

/// An event's kind by the incident's own name.
String routineEventName(AppLocalizations words, String kind) =>
    ruleCopy(words)[kind]?.title ?? kind;

/// What started [run], of a routine on events: «Low power mode: began and 2
/// more» (task 383). None for a run told of no event.
String? routineRunEventsWords(AppLocalizations words, RoutineRunLine run) {
  final first = run.events.firstOrNull;
  if (first == null) return null;
  return words.trackerRoutineRunEvents(
    routineEventWords(words, RoutineEventChoice(first.kind, {first.moment})),
    run.events.length - 1 + run.eventsMore,
  );
}

/// What keeps [task], which runs on events, from its runs (task 383), a line
/// each: its run's beginning was not written, or some of its events never
/// come as things stand. One is [bad] when nothing of it will run.
List<({String text, bool bad})> routineTroubles(
  AppLocalizations words,
  RoutineTaskSummary task,
) {
  final deaf = task.deaf;
  final all =
      deaf.isNotEmpty &&
      (RoutineRuleChoice.parse(task.rule)?.events
              .every((event) => deaf.containsKey(event.kind)) ??
          false);
  return [
    if (task.notWritten case final why?)
      (text: words.trackerRoutineNotWritten(why), bad: true),
    for (final why in RoutineDeafness.values)
      if (deaf.containsValue(why))
        (
          text: words.trackerRoutineDeaf(
            why.name,
            [
              for (final MapEntry(key: kind, value: its) in deaf.entries)
                if (its == why) routineEventName(words, kind),
            ].join(', '),
          ),
          bad: all,
        ),
  ];
}

/// The quiet line under a periodic task's title: its rule and, while it is
/// open, has one and no run goes, its next time.
///
/// A task that runs only while the owner is away says so after its rule
/// (task 152); while its time has come and it waits for that, it says when
/// that was — or, when [awayHold] says the Mac is on battery or hot, that
/// instead: then the owner's absence alone would not start it. What a run
/// going does besides ([routineRunNote]) stands in its place: the condition
/// is of its start, and beside it the line does not hold the note.
String routineRuleLine(
  AppLocalizations words,
  RoutineTaskSummary task, {
  required DateTime now,
  String? awayHold,
}) {
  final (:rule, :tail) = routineRuleParts(
    words,
    task,
    now: now,
    awayHold: awayHold,
  );
  return tail == null ? rule : '$rule · $tail';
}

/// [routineRuleLine] in two: the rule's own words, and what stands after
/// them — when its run is due, what holds it, what a run going does — or
/// null for none. The block cuts the rule's words to keep the rest whole
/// (task 426: the key before the rule leaves less room).
({String rule, String? tail}) routineRuleParts(
  AppLocalizations words,
  RoutineTaskSummary task, {
  required DateTime now,
  String? awayHold,
}) {
  final (:rule, :rest) = _ruleLine(words, task, now: now, awayHold: awayHold);
  return (rule: rule, tail: rest.isEmpty ? null : rest.join(' · '));
}

({String rule, List<String> rest}) _ruleLine(
  AppLocalizations words,
  RoutineTaskSummary task, {
  required DateTime now,
  String? awayHold,
}) {
  var rule = routineRuleWords(words, task.rule, now: now);
  // A routine of one run whose moment passed with no run says so in its
  // moment's place (task 393): «след.» it has none.
  final next = task.next;
  if (task.once &&
      task.status == RoutineStatus.open &&
      task.phase == null &&
      next != null &&
      next.isBefore(now)) {
    rule = words.trackerRoutineDue(rule);
  }
  if (routineRunNote(words, task) case final note?) {
    return (rule: rule, rest: [note]);
  }
  if (task.manual) {
    return (
      rule: rule,
      rest: [if (task.inTerminal) words.trackerRoutineInTerminal],
    );
  }
  final rest = [if (task.whenAway) words.trackerRoutineWhenAway];
  if (task.awaitingAway) {
    final said = keysAreLinux
        ? words.trackerRoutineHoldLinux
        : words.trackerRoutineHold;
    final hold = switch (awayHold) {
      'on battery' => said('onBattery'),
      'hot' => said('hot'),
      _ => null,
    };
    if (hold != null) return (rule: rule, rest: [...rest, hold]);
    final due = task.due;
    // A routine of one run's due is its moment, said already.
    return due == null || task.once
        ? (rule: rule, rest: rest)
        : (
            rule: rule,
            rest: [
              ...rest,
              routineNextWords(words, due, now: now),
            ],
          );
  }
  if (task.once) return (rule: rule, rest: rest);
  if (next == null || task.status != RoutineStatus.open) {
    return (rule: rule, rest: rest);
  }
  // A run going: its time has passed and its pill says it goes.
  if (task.phase != null) return (rule: rule, rest: rest);
  return (
    rule: rule,
    rest: [
      ...rest,
      routineNextWords(words, next, now: now),
    ],
  );
}

/// What the run of [task] does besides going (task 152): why it stands, or
/// that it goes lowered while the owner is at the Mac. None for a run going as
/// ever, and for one the owner paused: its pill says it all.
String? routineRunNote(AppLocalizations words, RoutineTaskSummary task) {
  if (!task.running) return null;
  final paused = task.paused;
  if (paused == null) {
    return task.lowered ? words.trackerRoutineLowered : null;
  }
  final why = paused.by.firstOrNull;
  return why == LoadPauseBy.owner
      ? null
      : (keysAreLinux
            ? words.trackerRoutineStandsLinux
            : words.trackerRoutineStands)(why?.name ?? 'place');
}

/// A routine's condition «only while the owner is away», by the computer's
/// name on Linux (task 421).
String routineOnlyAwayWords(AppLocalizations words) => keysAreLinux
    ? words.trackerRoutineOnlyAwayLinux
    : words.trackerRoutineOnlyAway;

/// [next] beside a periodic task's rule: «след.» while it is ahead, «срок
/// был» once it has passed and no run went (the trial of task 84).
String routineNextWords(
  AppLocalizations words,
  DateTime next, {
  required DateTime now,
}) {
  final when = formatTimeNear(words, next, now: now);
  return next.isBefore(now)
      ? words.trackerRoutineDue(when)
      : words.trackerRoutineNext(when);
}

/// [why] of a run's line in the owner's words: the helper's codes
/// (`RoutineWhy`) by their words, an exit or a signal as it is, and a code
/// this build does not know as it came.
String routineWhyWords(AppLocalizations words, String why) {
  final code = switch (why) {
    'timeout' => 'timeout',
    'session gone' => 'sessionGone',
    'session not started' => 'sessionNotStarted',
    'run not taken' => 'runNotTaken',
    'asleep' => 'asleep',
    'window closed' => 'windowClosed',
    'helper down' => 'helperDown',
    'helper restarted' => 'helperRestarted',
    'mac restarted' => 'macRestarted',
    'command gone' => 'commandGone',
    'command changed' => 'commandChanged',
    'closed by owner' => 'closedByOwner',
    'stopped by owner' => 'stoppedByOwner',
    'agent limit' => 'agentLimit',
    'login failed' => 'loginFailed',
    'turn failed' => 'turnFailed',
    'bad result' => 'badResult',
    'owner back' => 'ownerBack',
    'yielded' => 'yielded',
    'on battery' => 'onBattery',
    'hot' => 'hot',
    'terminal closed' => 'terminalClosed',
    'terminal not started' => 'terminalNotStarted',
    routineEventLoop => 'eventLoop',
    _ => null,
  };
  if (code == null) return why;
  return keysAreLinux
      ? words.trackerRoutineWhyLinux(code)
      : words.trackerRoutineWhy(code);
}

/// The line of [run]: when it ended and what it found, or why it failed. A
/// quiet end of a routine run by hand ([manual]) is `done`.
String routineRunWords(
  AppLocalizations words,
  RoutineRunLine run, {
  required DateTime now,
  bool manual = false,
}) {
  final when = formatTimeNear(words, run.ended, now: now);
  return '$when · ${routineOutcomeWords(words, run, manual: manual)}';
}

/// What came of [run]: its report, or why it failed, or its outcome's
/// word when it said nothing: of a routine run by hand ([manual]), that it is
/// done, for its owner looked for nothing new (task 522).
String routineOutcomeWords(
  AppLocalizations words,
  RoutineRunLine run, {
  bool manual = false,
}) => switch (run.outcome) {
  // `folder not trusted`: what to do about it (task 84).
  RoutineOutcome.failed when run.why == 'folder not trusted' =>
    run.report.isEmpty
        ? words.trackerRoutineNotTrusted
        : '${run.report} · ${words.trackerRoutineNotTrusted}',
  // A session failing after its command found something keeps what
  // the command found beside why (review round 3).
  RoutineOutcome.failed => words.trackerRoutineFailed(switch (run.why) {
    final String why when run.report.isNotEmpty =>
      '${run.report} (${routineWhyWords(words, why)})',
    final String why => routineWhyWords(words, why),
    null => run.report.isEmpty ? '?' : run.report,
  }),
  RoutineOutcome.missed when run.why != null => words.trackerRoutineMissed(
    routineWhyWords(words, run.why!),
  ),
  // saqlume paused it, no run asked to stop (task 383).
  RoutineOutcome.stopped when run.why == routineEventLoop =>
    words.trackerRoutineHalted(routineWhyWords(words, routineEventLoop)),
  // The owner pressed Stop on it (task 152).
  RoutineOutcome.nothing when run.why == 'stopped by owner' =>
    words.trackerRoutineStoppedByOwner,
  // The owner closed the terminal its command ran in (task 522).
  RoutineOutcome.nothing when run.why == 'terminal closed' =>
    words.trackerRoutineTerminalClosed,
  // Interrupted while the owner was away (task 152): why, and how many
  // runs in a row were.
  RoutineOutcome.nothing when run.interrupted != null && run.why != null =>
    run.interrupted! > 1
        ? words.trackerRoutineInterruptedTimes(
            routineWhyWords(words, run.why!),
            run.interrupted!,
          )
        : words.trackerRoutineInterrupted(routineWhyWords(words, run.why!)),
  _ when run.report.isNotEmpty => run.report,
  final outcome => _outcomeWord(words, outcome, manual: manual),
};

String _outcomeWord(
  AppLocalizations words,
  RoutineOutcome outcome, {
  required bool manual,
}) => words.trackerRoutineOutcome(
  manual && outcome == RoutineOutcome.nothing ? 'done' : outcome.name,
);

/// What came of [run] on its line of the runs: how it ended and its report,
/// so that a run that found something stands apart from one that found
/// nothing (the trial of task 84).
String routineRunOutcomeWords(
  AppLocalizations words,
  RoutineRunLine run, {
  bool manual = false,
}) => switch (run.outcome) {
  RoutineOutcome.failed ||
  RoutineOutcome.missed => routineOutcomeWords(words, run),
  RoutineOutcome.nothing
      when run.why == 'stopped by owner' || run.why == 'terminal closed' =>
    routineOutcomeWords(words, run),
  RoutineOutcome.nothing when run.interrupted != null && run.why != null =>
    routineOutcomeWords(words, run),
  RoutineOutcome.stopped when run.why == routineEventLoop =>
    routineOutcomeWords(words, run),
  final outcome when run.report.isNotEmpty => words.trackerRoutineSaid(
    _outcomeWord(words, outcome, manual: manual),
    run.report,
  ),
  final outcome => _outcomeWord(words, outcome, manual: manual),
};
