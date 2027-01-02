import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/routine_event.dart';
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_offers.dart'
    show trackerRoutineRefusals;
import 'package:saqlume/tracker/tracker_routine_words.dart';

void main() {
  setUpAll(initializeDateFormatting);
  final words = lookupAppLocalizations(const Locale('en'));
  final at = DateTime.utc(2026, 12, 14, 9);

  RoutineRunLine failed(String why) => RoutineRunLine(
    id: '7-3',
    started: at,
    ended: at,
    outcome: RoutineOutcome.failed,
    why: why,
  );

  test('the Russian words of a routine\'s state and its closing agree with '
      '«сценарий», a masculine noun (the review of task 393)', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(ru.trackerRoutinePill('overdue'), 'ПРОСРОЧЕН');
    expect(
      ru.trackerRoutineOverdueSince('14 дек.'),
      'Просрочен: срок был 14 дек.',
    );
    expect(ru.trackerRoutineCloseAs('done'), 'Выполнен');
  });

  test('a run failed says why, and a folder Claude Code does not trust what '
      'to do about it (task 84)', () {
    expect(
      routineOutcomeWords(words, failed('exit 3')),
      words.trackerRoutineFailed('exit 3'),
    );
    expect(
      routineOutcomeWords(words, failed('folder not trusted')),
      words.trackerRoutineNotTrusted,
    );
  });

  test('a run whose session could not sign in says where to look, beside '
      'what its command found (task 366)', () {
    expect(
      routineOutcomeWords(words, failed('login failed')),
      'failed: its session could not sign in; check the login in the '
      "routine's settings",
    );
    final found = RoutineRunLine(
      id: '7-3',
      started: at,
      ended: at,
      outcome: RoutineOutcome.failed,
      report: '2 letters',
      why: 'login failed',
    );
    expect(
      routineRunOutcomeWords(lookupAppLocalizations(const Locale('ru')), found),
      'сбой: 2 letters (сессия не вошла в аккаунт; проверь вход '
      'в настройках сценария)',
    );
  });

  test('a run that stands says why after its rule, and a lowered one that '
      'it goes quietly (task 152)', () {
    String line({
      List<LoadPauseBy>? by,
      bool lowered = false,
      RoutinePhase? phase = RoutinePhase.command,
    }) => routineRuleLine(
      words,
      RoutineTaskSummary(
        project: '/p',
        key: 'models-full',
        title: 'Models',
        status: RoutineStatus.open,
        runner: RoutineRunner.command,
        rule: 'every 10m',
        when: 'away',
        next: at,
        phase: phase,
        paused: by == null ? null : RoutinePause(by: by, since: at),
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

  RoutineRunLine ended(
    RoutineOutcome outcome, {
    String report = '',
    String? why,
  }) => RoutineRunLine(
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
      RoutineOutcome.failed,
      report: '2 letters',
      why: 'session not started',
    );
    final said = routineOutcomeWords(words, run);
    expect(said, contains('2 letters'));
    expect(said, contains(routineWhyWords(words, 'session not started')));
    expect(routineRunOutcomeWords(words, run), said);
    final untrusted = routineOutcomeWords(
      words,
      ended(
        RoutineOutcome.failed,
        report: '2 letters',
        why: 'folder not trusted',
      ),
    );
    expect(untrusted, contains('2 letters'));
    expect(untrusted, contains(words.trackerRoutineNotTrusted));
  });

  test('the helper\'s codes of why are said in words, an exit as it is, '
      'and a missed run says why too (the trial of task 84)', () {
    expect(
      routineOutcomeWords(words, failed('command changed')),
      words.trackerRoutineFailed(words.trackerRoutineWhy('commandChanged')),
    );
    expect(
      routineOutcomeWords(words, failed('timeout')),
      'failed: the time limit ran out',
    );
    expect(routineOutcomeWords(words, failed('signal 9')), 'failed: signal 9');
    expect(
      routineOutcomeWords(words, failed('something new')),
      'failed: something new',
    );
    expect(
      routineOutcomeWords(words, ended(RoutineOutcome.missed, why: 'asleep')),
      'missed: the Mac was asleep',
    );
    expect(routineOutcomeWords(words, ended(RoutineOutcome.missed)), 'missed');
    final ru = lookupAppLocalizations(const Locale('ru'));
    for (final why in [
      'timeout',
      'session gone',
      'session not started',
      'run not taken',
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
      'event loop',
    ]) {
      for (final language in [words, ru]) {
        final said = routineWhyWords(language, why);
        expect(said, isNot(why), reason: why);
        expect(said, isNot('?'), reason: why);
      }
    }
  });

  test('a run on the list of runs says how it ended beside its report '
      '(the trial of task 84)', () {
    expect(
      routineRunOutcomeWords(
        words,
        ended(RoutineOutcome.found, report: 'one letter'),
      ),
      'found: one letter',
    );
    expect(
      routineRunOutcomeWords(
        words,
        ended(RoutineOutcome.nothing, report: 'no letters'),
      ),
      'nothing new: no letters',
    );
    expect(
      routineRunOutcomeWords(words, ended(RoutineOutcome.stopped)),
      'condition met',
    );
    expect(
      routineRunOutcomeWords(words, failed('timeout')),
      'failed: the time limit ran out',
    );
  });

  group('a routine on events (task 383)', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    RoutineTaskSummary task({
      String rule = 'on low_disk_space:began low_power_mode:began,ended',
      DateTime? next,
      Map<String, RoutineDeafness> deaf = const {},
      String? notWritten,
    }) => RoutineTaskSummary(
      project: '/p',
      key: 'saving',
      title: 'Saving',
      status: RoutineStatus.open,
      runner: RoutineRunner.command,
      rule: rule,
      next: next,
      deaf: deaf,
      notWritten: notWritten,
    );

    test('its rule is its events with their moments, and its next time the '
        'end of the least between its runs', () {
      expect(
        routineRuleWords(ru, 'on low_power_mode:began,ended'),
        'Режим энергосбережения: началось, кончилось',
      );
      // An edit of it alone would read the same before and after.
      expect(
        routineRuleWords(ru, 'on low_power_mode:began,ended apart 1h'),
        'Режим энергосбережения: началось, кончилось; промежуток 1 ч',
      );
      expect(
        routineRuleWords(words, 'on low_power_mode:began apart 10m'),
        endsWith(': began; 10 min between runs'),
      );
      expect(
        routineRuleLine(ru, task(), now: at),
        'Диск заполняется: началось; '
        'Режим энергосбережения: началось, кончилось',
      );
      final till = at.add(const Duration(minutes: 5));
      expect(
        routineRuleLine(ru, task(next: till), now: at),
        endsWith(' · ${routineNextWords(ru, till, now: at)}'),
      );
      // A build to come may know more events.
      expect(routineRuleWords(ru, 'on rain:began'), 'on rain:began');
    });

    test('its run names what happened, and how many more did', () {
      RoutineRunLine run(List<RoutineMoment> moments, {int more = 0}) =>
          RoutineRunLine(
            id: 'saving-2',
            started: at,
            ended: at,
            outcome: RoutineOutcome.nothing,
            by: RoutineTrigger.event,
            events: [
              for (final moment in moments)
                RoutineRunEvent('low_power_mode', moment, at),
            ],
            eventsMore: more,
          );
      const began = RoutineMoment.began;
      const ended = RoutineMoment.ended;
      expect(routineRunEventsWords(ru, run(const [])), isNull);
      expect(
        routineRunEventsWords(ru, run(const [began])),
        'Режим энергосбережения: началось',
      );
      expect(
        routineRunEventsWords(ru, run(const [began, ended], more: 1)),
        'Режим энергосбережения: началось и ещё 2',
      );
      expect(
        routineRunEventsWords(words, run(const [began, ended])),
        'Low Power Mode: began and 1 more',
      );
    });

    test('one paused since its runs went round says so, no condition met', () {
      final line = ended(RoutineOutcome.stopped, why: routineEventLoop);
      expect(
        routineOutcomeWords(words, line),
        'paused: its runs kept setting each other off',
      );
      expect(
        routineRunOutcomeWords(ru, line),
        'на паузе: запуски вызывали друг друга по кругу',
      );
    });

    test('what keeps it from running is said, bad when nothing will run', () {
      expect(routineTroubles(ru, task()), isEmpty);
      expect(
        routineTroubles(
          ru,
          task(deaf: const {'low_disk_space': RoutineDeafness.off}),
        ),
        [
          (
            text: 'Не придёт, выключено в настройках: Диск заполняется',
            bad: false,
          ),
        ],
      );
      expect(
        routineTroubles(
          ru,
          task(
            deaf: const {
              'low_disk_space': RoutineDeafness.off,
              'low_power_mode': RoutineDeafness.notHere,
            },
          ),
        ),
        [
          (
            text: 'Не придёт, выключено в настройках: Диск заполняется',
            bad: true,
          ),
          (
            text: 'На этом компьютере не бывает: Режим энергосбережения',
            bad: true,
          ),
        ],
      );
      expect(
        routineTroubles(
          words,
          task(
            deaf: const {
              'low_disk_space': RoutineDeafness.monitoring,
              'low_power_mode': RoutineDeafness.monitoring,
            },
          ),
        ),
        [(text: 'No event will come: monitoring is off', bad: true)],
      );
      expect(
        routineTroubles(words, task(notWritten: 'No space left on device')),
        [
          (
            text:
                'Not started, its file could not be written: '
                'No space left on device',
            bad: true,
          ),
        ],
      );
    });

    test('every event of the helper\'s has a name, and every refusal of a '
        'rule on them its words', () {
      for (final language in [words, ru]) {
        for (final MapEntry(key: kind, value: moments)
            in routineEventKinds.entries) {
          expect(routineEventName(language, kind), isNot(kind), reason: kind);
          for (final moment in moments) {
            expect(
              language.trackerRoutineMoment(moment.name),
              isNot('?'),
              reason: moment.name,
            );
          }
        }
        final other = language.trackerRoutineRefused('no such code', 5);
        for (final code in [
          'routine_rule_no_event',
          'routine_rule_unknown_event',
          'routine_rule_bad_moment',
        ]) {
          expect(trackerRoutineRefusals, contains(code));
          expect(
            language.trackerRoutineRefused(code, 5),
            isNot(other),
            reason: code,
          );
        }
      }
    });
  });

  test('a rule of one unit says it without the one (the trial of task 84)', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(routineRuleWords(ru, 'every 1h'), 'каждый час');
    expect(routineRuleWords(ru, 'every 1d'), 'каждый день');
    expect(routineRuleWords(ru, 'every 1m'), 'каждую минуту');
    expect(routineRuleWords(ru, 'every 21h'), 'каждый 21 час');
    expect(routineRuleWords(ru, 'every 2h'), 'каждые 2 часа');
    expect(routineRuleWords(words, 'every 1h'), 'every hour');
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
      expect(routineRuleWords(words, rule), 'every $en at 09:00');
      expect(routineRuleWords(ru, rule), 'каждое $day-е в 09:00');
    }
    for (final rule in [
      'at 09:00 monthly 32',
      'at 09:00 monthly 0',
      'at 09:00 monthly last',
      'at 09:00 monthly 1 15',
    ]) {
      expect(routineRuleWords(words, rule), rule);
    }
    const code = 'routine_rule_bad_month_day';
    expect(trackerRoutineRefusals, contains(code));
    expect(
      words.trackerRoutineRefused(code, 5),
      'The day of the month is one number from 1 to 31.',
    );
    expect(
      ru.trackerRoutineRefused(code, 5),
      'Число месяца — одно, от 1 до 31.',
    );
    const far = 'routine_shift_out_of_range';
    expect(words.trackerRoutineRefused(far, 5), contains('at most 90 days'));
    expect(ru.trackerRoutineRefused(far, 5), contains('чем на 90 дней'));
  });

  test('a time passed is said as due, and a run going hides it '
      '(the trial of task 84)', () {
    RoutineTaskSummary task(DateTime next, {RoutinePhase? phase}) =>
        RoutineTaskSummary(
          project: '/p',
          key: 'tools',
          title: 'Mail',
          status: RoutineStatus.open,
          runner: RoutineRunner.command,
          rule: 'every 2h',
          next: next,
          phase: phase,
        );
    final ahead = at.add(const Duration(minutes: 30));
    final passed = at.subtract(const Duration(minutes: 30));
    expect(
      routineRuleLine(words, task(ahead), now: at),
      'every 2 h · next 09:30',
    );
    expect(
      routineRuleLine(words, task(passed), now: at),
      'every 2 h · due 08:30',
    );
    expect(
      routineRuleLine(
        words,
        task(passed, phase: RoutinePhase.command),
        now: at,
      ),
      'every 2 h',
    );
  });

  // Task 393: a routine of one run.
  test('a rule of one run is its moment, with its year when another; passed '
      'with no run it is due, with no next beside it', () {
    final now = DateTime(2026, 12, 14, 9);
    expect(routineRuleWords(words, 'once 2026-12-14 21:00', now: now), '21:00');
    expect(
      routineRuleWords(words, 'once 2026-12-20 09:00', now: now),
      isNot(contains('2026')),
    );
    expect(
      routineRuleWords(words, 'once 2027-01-05 09:00', now: now),
      contains('2027'),
    );
    expect(
      routineRuleWords(words, 'once 2026-02-30 09:00', now: now),
      'once 2026-02-30 09:00',
      reason: 'a date the calendar lacks is said as it is written',
    );
    RoutineTaskSummary once(
      DateTime next, {
      RoutineStatus status = RoutineStatus.open,
      RoutinePhase? phase,
    }) => RoutineTaskSummary(
      project: '/p',
      key: 'tools',
      title: 'Release',
      status: status,
      runner: RoutineRunner.agent,
      rule:
          'once ${next.year}-12-14 ${next.hour.toString().padLeft(2, '0')}:00',
      next: next,
      phase: phase,
      once: true,
    );
    expect(
      routineRuleLine(words, once(DateTime(2026, 12, 14, 21)), now: now),
      '21:00',
    );
    expect(
      routineRuleLine(words, once(DateTime(2026, 12, 14, 8)), now: now),
      'due 08:00',
    );
    expect(
      routineRuleLine(
        words,
        once(DateTime(2026, 12, 14, 8), phase: RoutinePhase.command),
        now: now,
      ),
      '08:00',
    );
  });

  test('a routine of one run that stopped waits for the owner; a repeating '
      'one\'s condition came', () {
    RoutineTaskSummary stopped({required bool once}) => RoutineTaskSummary(
      project: '/p',
      key: 'tools',
      title: 'Release',
      status: RoutineStatus.stopped,
      runner: RoutineRunner.agent,
      once: once,
    );
    expect(
      RoutineRowState.of(stopped(once: true), at),
      RoutineRowState.waitingForYou,
    );
    expect(
      RoutineRowState.of(stopped(once: false), at),
      RoutineRowState.conditionMet,
    );
  });

  test('a routine run by hand says so in its rule\'s place, and where its '
      'command goes; its next time and condition are not said (task 522)', () {
    RoutineTaskSummary manual({String? place}) =>
        RoutineTaskSummary.tryFromJson({
          'project': '/p',
          'key': 'apk',
          'title': 'Build',
          'status': 'open',
          'runner': 'command',
          'rule': 'manual',
          'manual': true,
          'place': ?place,
        })!;
    expect(manual().kind, RoutineKind.manual);
    expect(routineRuleLine(words, manual(), now: at), 'by hand');
    for (final place in ['bottom', 'terminal']) {
      expect(
        routineRuleLine(words, manual(place: place), now: at),
        'by hand · in a terminal',
      );
    }
    expect(manual(place: 'elsewhere').inTerminal, isFalse);
  });

  test('a quiet run of a routine run by hand is done, not nothing new; a '
      'closed terminal is no failure (task 522)', () {
    RoutineRunLine run({String? why, String report = '', String? place}) =>
        RoutineRunLine.tryFromJson({
          'id': 'apk-1',
          'started': '2026-12-14T09:00:00Z',
          'ended': '2026-12-14T09:01:00Z',
          'outcome': 'nothing',
          'report': report,
          'why': ?why,
          'place': ?place,
        })!;
    for (final said in [routineOutcomeWords, routineRunOutcomeWords]) {
      expect(said(words, run(), manual: true), 'done');
      expect(said(words, run()), 'nothing new');
      expect(
        said(words, run(why: 'terminal closed'), manual: true),
        'the terminal was closed',
      );
      expect(
        said(words, run(why: 'stopped by owner'), manual: true),
        'you stopped it',
      );
    }
    expect(routineOutcomeWords(words, run(report: 'x'), manual: true), 'x');
    expect(run(place: 'terminal').inTerminal, isTrue);
    expect(run().inTerminal, isFalse);
    expect(
      routineWhyWords(words, 'terminal not started'),
      'the command did not start in the terminal',
    );
  });

  test('a run the owner stopped says so on both lists, not a failure '
      '(task 152)', () {
    final stopped = RoutineRunLine(
      id: '7-5',
      started: at,
      ended: at,
      outcome: RoutineOutcome.nothing,
      why: 'stopped by owner',
    );
    expect(routineOutcomeWords(words, stopped), 'you stopped it');
    expect(routineRunOutcomeWords(words, stopped), 'you stopped it');
    expect(
      routineWhyWords(words, 'stopped by owner'),
      words.trackerRoutineWhy('stoppedByOwner'),
    );
  });

  test('a run interrupted says why and how many in a row; a task for while '
      'the owner is away says so, its due time or why it does not go '
      '(task 152)', () {
    RoutineRunLine interrupted(String why, int count) => RoutineRunLine(
      id: '7-5',
      started: at,
      ended: at,
      outcome: RoutineOutcome.nothing,
      why: why,
      interrupted: count,
    );
    expect(
      routineOutcomeWords(words, interrupted('owner back', 1)),
      words.trackerRoutineInterrupted(words.trackerRoutineWhy('ownerBack')),
    );
    expect(
      routineOutcomeWords(words, interrupted('yielded', 3)),
      words.trackerRoutineInterruptedTimes(
        words.trackerRoutineWhy('yielded'),
        3,
      ),
    );
    expect(
      routineRunOutcomeWords(words, interrupted('hot', 1)),
      routineOutcomeWords(words, interrupted('hot', 1)),
    );

    final now = at.add(const Duration(hours: 1));
    final waiting = RoutineTaskSummary(
      project: '/p',
      key: 'models',
      title: 'Models',
      status: RoutineStatus.open,
      runner: RoutineRunner.command,
      rule: 'every 2h',
      when: 'away',
      phase: RoutinePhase.away,
      due: at,
    );
    final rule =
        '${routineRuleWords(words, 'every 2h')} · '
        '${words.trackerRoutineWhenAway}';
    expect(
      routineRuleLine(words, waiting, now: now),
      '$rule · ${routineNextWords(words, at, now: now)}',
    );
    expect(
      routineRuleLine(words, waiting, now: now, awayHold: 'on battery'),
      '$rule · ${words.trackerRoutineHold('onBattery')}',
    );
    expect(
      routineRuleLine(words, waiting, now: now, awayHold: 'owner here'),
      '$rule · ${routineNextWords(words, at, now: now)}',
    );
  });
}
