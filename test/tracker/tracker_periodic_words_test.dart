import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/periodic_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_offers.dart'
    show trackerPeriodicRefusals;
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

  test('a run whose session could not sign in says where to look, beside '
      'what its command found (task 366)', () {
    expect(
      periodicOutcomeWords(words, failed('login failed')),
      'failed: its session could not sign in; check the login in the '
      "task's settings",
    );
    final found = PeriodicRunLine(
      id: '7-3',
      started: at,
      ended: at,
      outcome: PeriodicOutcome.failed,
      report: '2 letters',
      why: 'login failed',
    );
    expect(
      periodicRunOutcomeWords(
        lookupAppLocalizations(const Locale('ru')),
        found,
      ),
      'сбой: 2 letters (сессия не вошла в аккаунт; проверь вход '
      'в настройках задачи)',
    );
  });

  test('a run that stands says why after its rule, and a lowered one that '
      'it goes quietly (task 152)', () {
    String line({
      List<LoadPauseBy>? by,
      bool lowered = false,
      PeriodicPhase? phase = PeriodicPhase.command,
    }) => periodicRuleLine(
      words,
      PeriodicTaskSummary(
        project: '/p',
        number: 349,
        title: 'Models',
        status: PeriodicStatus.open,
        runner: PeriodicRunner.command,
        rule: 'every 10m',
        when: 'away',
        next: at,
        phase: phase,
        paused: by == null ? null : PeriodicPause(by: by, since: at),
        lowered: lowered,
      ),
      now: at,
    );
    const rule = 'every 10 min';
    const whole = '$rule · when you\'re away';
    expect(line(), whole);
    // In the place of the condition: beside it a narrow panel cut the reason.
    expect(line(lowered: true), '$rule · running quietly');
    expect(line(by: [LoadPauseBy.hot]), '$rule · the Mac is hot');
    expect(line(by: [LoadPauseBy.onBattery]), '$rule · on battery');
    expect(line(by: [LoadPauseBy.ownerBack]), '$rule · you\'re back');
    expect(line(by: const []), '$rule · waits for a place');
    // The pill says it all of one the owner paused.
    expect(line(by: [LoadPauseBy.owner, LoadPauseBy.hot]), whole);
    // What a summary says of a run over is no news.
    expect(line(phase: null, lowered: true), isNot(contains('quietly')));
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
      'mac restarted',
      'command gone',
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

  test('a day of the month is said with its time, and a rule with no such day '
      'as it is written (task 335)', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    const said = [
      '1st 2nd 3rd 4th 5th 6th 7th 8th 9th 10th',
      '11th 12th 13th 14th 15th 16th 17th 18th 19th 20th',
      '21st 22nd 23rd 24th 25th 26th 27th 28th 29th 30th 31st',
    ];
    for (final (index, en) in said.join(' ').split(' ').indexed) {
      final day = index + 1;
      final rule = 'at 09:00 monthly $day';
      expect(periodicRuleWords(words, rule), 'every $en at 09:00');
      expect(periodicRuleWords(ru, rule), 'каждое $day-е в 09:00');
    }
    for (final rule in [
      'at 09:00 monthly 32',
      'at 09:00 monthly 0',
      'at 09:00 monthly last',
      'at 09:00 monthly 1 15',
    ]) {
      expect(periodicRuleWords(words, rule), rule);
    }
    const code = 'periodic_rule_bad_month_day';
    expect(trackerPeriodicRefusals, contains(code));
    expect(
      words.trackerPeriodicRefused(code),
      'The day of the month is one number from 1 to 31.',
    );
    expect(ru.trackerPeriodicRefused(code), 'Число месяца — одно, от 1 до 31.');
    const far = 'periodic_shift_out_of_range';
    expect(words.trackerPeriodicRefused(far), contains('at most 90 days'));
    expect(ru.trackerPeriodicRefused(far), contains('чем на 90 дней'));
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

  test('a run the owner stopped says so on both lists, not a failure '
      '(task 152)', () {
    final stopped = PeriodicRunLine(
      id: '7-5',
      started: at,
      ended: at,
      outcome: PeriodicOutcome.nothing,
      why: 'stopped by owner',
    );
    expect(periodicOutcomeWords(words, stopped), 'you stopped it');
    expect(periodicRunOutcomeWords(words, stopped), 'you stopped it');
    expect(
      periodicWhyWords(words, 'stopped by owner'),
      words.trackerPeriodicWhy('stoppedByOwner'),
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
