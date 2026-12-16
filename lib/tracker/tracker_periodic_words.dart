import '../app/formatting.dart';
import '../core/model/load_pause.dart';
import '../core/model/periodic_task.dart';
import '../l10n/app_localizations.dart';
import 'periodic_rule_choice.dart' show periodicMonthDay, periodicWeekdays;

// How the window says a periodic task's parts (task 84): its rule, its
// next time and its last run, as its row and its tab show them.

/// [rule] as its header writes it (`every 30m`, `at 09:00 daily`,
/// `at 10:00 mon,wed`, `at 10:00 monthly 15`) in the owner's words; a rule
/// this build cannot read as it is written, and none as «on request».
String periodicRuleWords(AppLocalizations words, String? rule) {
  if (rule == null || rule.isEmpty) return words.trackerPeriodicOnRequest;
  final parts = rule.trim().split(RegExp(r'\s+'));
  switch (parts) {
    case ['every', final interval]:
      final match = RegExp(r'^(\d+)([mhd])$').firstMatch(interval);
      final count = int.tryParse(match?.group(1) ?? '');
      if (match == null || count == null) return rule;
      // «каждый 1 час» is not how anyone says it (the trial of task 84).
      if (count == 1) return words.trackerPeriodicEveryOne(match.group(2)!);
      return switch (match.group(2)) {
        'm' => words.trackerPeriodicEveryMinutes(count),
        'h' => words.trackerPeriodicEveryHours(count),
        _ => words.trackerPeriodicEveryDays(count),
      };
    case ['at', final time, ...final on]:
      if (!RegExp(r'^\d{1,2}:\d{2}$').hasMatch(time)) return rule;
      switch (on) {
        case ['monthly', final day]:
          final monthDay = periodicMonthDay(day);
          if (monthDay == null) return rule;
          return words.trackerPeriodicAtMonthDay('$monthDay', time);
        case ['daily']:
          return words.trackerPeriodicAtDaily(time);
        case [final days]:
          final named = days.split(',');
          if (!named.every(periodicWeekdays.contains)) return rule;
          return words.trackerPeriodicAtDays(
            named.map(words.trackerPeriodicWeekday).join(', '),
            time,
          );
        default:
          return rule;
      }
    default:
      return rule;
  }
}

/// The quiet line under a periodic task's title: its rule and, while it is
/// open, has one and no run goes, its next time.
///
/// A task that runs only while the owner is away says so after its rule
/// (task 152); while its time has come and it waits for that, it says when
/// that was — or, when [awayHold] says the Mac is on battery or hot, that
/// instead: then the owner's absence alone would not start it. What a run
/// going does besides ([periodicRunNote]) stands in its place: the condition
/// is of its start, and beside it the line does not hold the note.
String periodicRuleLine(
  AppLocalizations words,
  PeriodicTaskSummary task, {
  required DateTime now,
  String? awayHold,
}) {
  var rule = periodicRuleWords(words, task.rule);
  if (periodicRunNote(words, task) case final note?) return '$rule · $note';
  if (task.whenAway) rule = '$rule · ${words.trackerPeriodicWhenAway}';
  if (task.awaitingAway) {
    final hold = switch (awayHold) {
      'on battery' => words.trackerPeriodicHold('onBattery'),
      'hot' => words.trackerPeriodicHold('hot'),
      _ => null,
    };
    if (hold != null) return '$rule · $hold';
    final due = task.due;
    return due == null
        ? rule
        : '$rule · ${periodicNextWords(words, due, now: now)}';
  }
  final next = task.next;
  if (next == null || task.status != PeriodicStatus.open) return rule;
  // A run going: its time has passed and its pill says it goes.
  if (task.phase != null) return rule;
  return '$rule · ${periodicNextWords(words, next, now: now)}';
}

/// What the run of [task] does besides going (task 152): why it stands, or
/// that it goes lowered while the owner is at the Mac. None for a run going as
/// ever, and for one the owner paused: its pill says it all.
String? periodicRunNote(AppLocalizations words, PeriodicTaskSummary task) {
  if (!task.running) return null;
  final paused = task.paused;
  if (paused == null) {
    return task.lowered ? words.trackerPeriodicLowered : null;
  }
  final why = paused.by.firstOrNull;
  return why == LoadPauseBy.owner
      ? null
      : words.trackerPeriodicStands(why?.name ?? 'place');
}

/// [next] beside a periodic task's rule: «след.» while it is ahead, «срок
/// был» once it has passed and no run went (the trial of task 84).
String periodicNextWords(
  AppLocalizations words,
  DateTime next, {
  required DateTime now,
}) {
  final when = formatTimeNear(words, next, now: now);
  return next.isBefore(now)
      ? words.trackerPeriodicDue(when)
      : words.trackerPeriodicNext(when);
}

/// [why] of a run's line in the owner's words: the helper's codes
/// (`PeriodicWhy`) by their words, an exit or a signal as it is, and a code
/// this build does not know as it came.
String periodicWhyWords(AppLocalizations words, String why) {
  final code = switch (why) {
    'timeout' => 'timeout',
    'session gone' => 'sessionGone',
    'session not started' => 'sessionNotStarted',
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
    _ => null,
  };
  return code == null ? why : words.trackerPeriodicWhy(code);
}

/// The line of [run]: when it ended and what it found, or why it failed.
String periodicRunWords(
  AppLocalizations words,
  PeriodicRunLine run, {
  required DateTime now,
}) {
  final when = formatTimeNear(words, run.ended, now: now);
  return '$when · ${periodicOutcomeWords(words, run)}';
}

/// What came of [run]: its report, or why it failed, or its outcome's
/// word when it said nothing.
String periodicOutcomeWords(AppLocalizations words, PeriodicRunLine run) =>
    switch (run.outcome) {
      // `folder not trusted`: what to do about it (task 84).
      PeriodicOutcome.failed when run.why == 'folder not trusted' =>
        run.report.isEmpty
            ? words.trackerPeriodicNotTrusted
            : '${run.report} · ${words.trackerPeriodicNotTrusted}',
      // A session failing after its command found something keeps what
      // the command found beside why (review round 3).
      PeriodicOutcome.failed => words.trackerPeriodicFailed(switch (run.why) {
        final String why when run.report.isNotEmpty =>
          '${run.report} (${periodicWhyWords(words, why)})',
        final String why => periodicWhyWords(words, why),
        null => run.report.isEmpty ? '?' : run.report,
      }),
      PeriodicOutcome.missed when run.why != null =>
        words.trackerPeriodicMissed(periodicWhyWords(words, run.why!)),
      // The owner pressed Stop on it (task 152).
      PeriodicOutcome.nothing when run.why == 'stopped by owner' =>
        words.trackerPeriodicStoppedByOwner,
      // Interrupted while the owner was away (task 152): why, and how many
      // runs in a row were.
      PeriodicOutcome.nothing when run.interrupted != null && run.why != null =>
        run.interrupted! > 1
            ? words.trackerPeriodicInterruptedTimes(
                periodicWhyWords(words, run.why!),
                run.interrupted!,
              )
            : words.trackerPeriodicInterrupted(
                periodicWhyWords(words, run.why!),
              ),
      _ when run.report.isNotEmpty => run.report,
      final outcome => words.trackerPeriodicOutcome(outcome.name),
    };

/// What came of [run] on its line of the runs: how it ended and its report,
/// so that a run that found something stands apart from one that found
/// nothing (the trial of task 84).
String periodicRunOutcomeWords(AppLocalizations words, PeriodicRunLine run) =>
    switch (run.outcome) {
      PeriodicOutcome.failed ||
      PeriodicOutcome.missed => periodicOutcomeWords(words, run),
      PeriodicOutcome.nothing when run.why == 'stopped by owner' =>
        periodicOutcomeWords(words, run),
      PeriodicOutcome.nothing when run.interrupted != null && run.why != null =>
        periodicOutcomeWords(words, run),
      final outcome when run.report.isNotEmpty => words.trackerPeriodicSaid(
        words.trackerPeriodicOutcome(outcome.name),
        run.report,
      ),
      final outcome => words.trackerPeriodicOutcome(outcome.name),
    };
