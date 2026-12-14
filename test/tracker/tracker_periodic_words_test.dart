import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:saqlume/core/model/periodic_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_periodic_words.dart';

void main() {
  setUpAll(initializeDateFormatting);
  final words = lookupAppLocalizations(const Locale('en'));
  final at = DateTime.utc(2026, 12, 14, 9);

  PeriodicRunLine failed(String why) => PeriodicRunLine(
    id: '7-3',
    started: at,
    ended: at,
    outcome: PeriodicOutcome.failed,
    why: why,
  );

  test('a run failed says why, and a folder Claude Code does not trust what '
      'to do about it (task 84)', () {
    expect(
      periodicOutcomeWords(words, failed('exit 3')),
      words.trackerPeriodicFailed('exit 3'),
    );
    expect(
      periodicOutcomeWords(words, failed('folder not trusted')),
      words.trackerPeriodicNotTrusted,
    );
  });

  PeriodicRunLine ended(
    PeriodicOutcome outcome, {
    String report = '',
    String? why,
  }) => PeriodicRunLine(
    id: '7-4',
    started: at,
    ended: at,
    outcome: outcome,
    report: report,
    why: why,
  );

  test('a session failing after its command found something keeps what '
      'the command found beside why (review round 3)', () {
    final run = ended(
      PeriodicOutcome.failed,
      report: '2 letters',
      why: 'session not started',
    );
    final said = periodicOutcomeWords(words, run);
    expect(said, contains('2 letters'));
    expect(said, contains(periodicWhyWords(words, 'session not started')));
    expect(periodicRunOutcomeWords(words, run), said);
    final untrusted = periodicOutcomeWords(
      words,
      ended(
        PeriodicOutcome.failed,
        report: '2 letters',
        why: 'folder not trusted',
      ),
    );
    expect(untrusted, contains('2 letters'));
    expect(untrusted, contains(words.trackerPeriodicNotTrusted));
  });

  test('the helper\'s codes of why are said in words, an exit as it is, '
      'and a missed run says why too (the trial of task 84)', () {
    expect(
      periodicOutcomeWords(words, failed('command changed')),
      words.trackerPeriodicFailed(words.trackerPeriodicWhy('commandChanged')),
    );
    expect(
      periodicOutcomeWords(words, failed('timeout')),
      'failed: the time limit ran out',
    );
    expect(periodicOutcomeWords(words, failed('signal 9')), 'failed: signal 9');
    expect(
      periodicOutcomeWords(words, failed('something new')),
      'failed: something new',
    );
    expect(
      periodicOutcomeWords(words, ended(PeriodicOutcome.missed, why: 'asleep')),
      'missed: the Mac was asleep',
    );
    expect(
      periodicOutcomeWords(words, ended(PeriodicOutcome.missed)),
      'missed',
    );
    final ru = lookupAppLocalizations(const Locale('ru'));
    for (final why in [
      'timeout',
      'session gone',
      'session not started',
      'asleep',
      'window closed',
      'helper down',
      'helper restarted',
      'command changed',
      'closed by owner',
      'agent limit',
      'turn failed',
      'bad result',
    ]) {
      for (final language in [words, ru]) {
        final said = periodicWhyWords(language, why);
        expect(said, isNot(why), reason: why);
        expect(said, isNot('?'), reason: why);
      }
    }
  });

  test('a run on the list of runs says how it ended beside its report '
      '(the trial of task 84)', () {
    expect(
      periodicRunOutcomeWords(
        words,
        ended(PeriodicOutcome.found, report: 'one letter'),
      ),
      'found: one letter',
    );
    expect(
      periodicRunOutcomeWords(
        words,
        ended(PeriodicOutcome.nothing, report: 'no letters'),
      ),
      'nothing new: no letters',
    );
    expect(
      periodicRunOutcomeWords(words, ended(PeriodicOutcome.stopped)),
      'condition met',
    );
    expect(
      periodicRunOutcomeWords(words, failed('timeout')),
      'failed: the time limit ran out',
    );
  });

  test('a rule of one unit says it without the one (the trial of task 84)', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(periodicRuleWords(ru, 'every 1h'), 'каждый час');
    expect(periodicRuleWords(ru, 'every 1d'), 'каждый день');
    expect(periodicRuleWords(ru, 'every 1m'), 'каждую минуту');
    expect(periodicRuleWords(ru, 'every 21h'), 'каждый 21 час');
    expect(periodicRuleWords(ru, 'every 2h'), 'каждые 2 часа');
    expect(periodicRuleWords(words, 'every 1h'), 'every hour');
  });

  test('a time passed is said as due, and a run going hides it '
      '(the trial of task 84)', () {
    PeriodicTaskSummary task(DateTime next, {PeriodicPhase? phase}) =>
        PeriodicTaskSummary(
          project: '/p',
          number: 7,
          title: 'Mail',
          status: PeriodicStatus.open,
          runner: PeriodicRunner.command,
          rule: 'every 2h',
          next: next,
          phase: phase,
        );
    final ahead = at.add(const Duration(minutes: 30));
    final passed = at.subtract(const Duration(minutes: 30));
    expect(
      periodicRuleLine(words, task(ahead), now: at),
      'every 2 h · next 09:30',
    );
    expect(
      periodicRuleLine(words, task(passed), now: at),
      'every 2 h · due 08:30',
    );
    expect(
      periodicRuleLine(
        words,
        task(passed, phase: PeriodicPhase.command),
        now: at,
      ),
      'every 2 h',
    );
  });

  test('a run interrupted says why and how many in a row; a task for while '
      'the owner is away says so, its due time or why it does not go '
      '(task 152)', () {
    PeriodicRunLine interrupted(String why, int count) => PeriodicRunLine(
      id: '7-5',
      started: at,
      ended: at,
      outcome: PeriodicOutcome.nothing,
      why: why,
      interrupted: count,
    );
    expect(
      periodicOutcomeWords(words, interrupted('owner back', 1)),
      words.trackerPeriodicInterrupted(words.trackerPeriodicWhy('ownerBack')),
    );
    expect(
      periodicOutcomeWords(words, interrupted('yielded', 3)),
      words.trackerPeriodicInterruptedTimes(
        words.trackerPeriodicWhy('yielded'),
        3,
      ),
    );
    expect(
      periodicRunOutcomeWords(words, interrupted('hot', 1)),
      periodicOutcomeWords(words, interrupted('hot', 1)),
    );

    final now = at.add(const Duration(hours: 1));
    final waiting = PeriodicTaskSummary(
      project: '/p',
      number: 152,
      title: 'Models',
      status: PeriodicStatus.open,
      runner: PeriodicRunner.command,
      rule: 'every 2h',
      when: 'away',
      phase: PeriodicPhase.away,
      due: at,
    );
    final rule =
        '${periodicRuleWords(words, 'every 2h')} · '
        '${words.trackerPeriodicWhenAway}';
    expect(
      periodicRuleLine(words, waiting, now: now),
      '$rule · ${periodicNextWords(words, at, now: now)}',
    );
    expect(
      periodicRuleLine(words, waiting, now: now, awayHold: 'on battery'),
      '$rule · ${words.trackerPeriodicHold('onBattery')}',
    );
    expect(
      periodicRuleLine(words, waiting, now: now, awayHold: 'owner here'),
      '$rule · ${periodicNextWords(words, at, now: now)}',
    );
  });
}
