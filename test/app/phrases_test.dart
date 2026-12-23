import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/app/phrases.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/incident.dart';
import 'package:saqlume/core/model/rule_catalogue.dart';
import 'package:saqlume/core/model/rule_reason.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/l10n/app_localizations.dart';

/// The panel builds an incident's sentence out of the reason and the facts, the
/// way the helper builds one for Telegram. The compiler guarantees the catalogue
/// is complete — a reason nobody taught the panel to say does not build. These
/// guarantee the rest: that nobody was left speaking English, and that no two
/// reasons were left saying the same thing.
void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ru = lookupAppLocalizations(const Locale('ru'));

  ({RuleReason reason, List<RuleMeasurement> facts}) sample(RuleReasonCode code) {
    RuleMeasurement measured(
      RuleMeasurementSubject subject,
      RuleThresholdUnit unit,
      double number,
    ) => RuleMeasurement(subject: subject, unit: unit, number: number);

    return switch (code) {
      RuleReasonCode.hostCPUBusy => (
        reason: RuleReason(code: code),
        facts: [
          measured(
            RuleMeasurementSubject.machineCPU,
            RuleThresholdUnit.percentOfMachine,
            91.2,
          ),
        ],
      ),
      RuleReasonCode.memoryPressure => (
        reason: RuleReason(code: code),
        facts: [
          const RuleMeasurement(
            subject: RuleMeasurementSubject.memoryPressure,
            unit: RuleThresholdUnit.state,
            state: 'warning',
          ),
        ],
      ),
      RuleReasonCode.thermalState => (
        reason: RuleReason(code: code),
        facts: [
          const RuleMeasurement(
            subject: RuleMeasurementSubject.thermalState,
            unit: RuleThresholdUnit.state,
            state: 'serious',
          ),
        ],
      ),
      RuleReasonCode.swapGrew ||
      RuleReasonCode.swapGrowthSlowed => (
        reason: RuleReason(code: code),
        facts: [
          measured(
            RuleMeasurementSubject.swapGrowth,
            RuleThresholdUnit.bytes,
            313851904,
          ),
        ],
      ),
      RuleReasonCode.processBurst => (
        reason: RuleReason(code: code),
        facts: [
          measured(RuleMeasurementSubject.newProcesses, RuleThresholdUnit.count, 25),
        ],
      ),
      RuleReasonCode.identicalDescendants => (
        reason: RuleReason(code: code),
        facts: [
          measured(
            RuleMeasurementSubject.identicalDescendants,
            RuleThresholdUnit.count,
            21,
          ),
        ],
      ),
      RuleReasonCode.agentLoopSuspected => (
        reason: RuleReason(code: code),
        facts: [
          measured(RuleMeasurementSubject.agentCPU, RuleThresholdUnit.cores, 1.03),
          measured(
            RuleMeasurementSubject.hookSilence,
            RuleThresholdUnit.seconds,
            612,
          ),
        ],
      ),
      RuleReasonCode.forgottenDescendant => (
        reason: RuleReason(
          code: code,
          program: 'node',
          directory: 'saqlume',
          watch: DescendantWatch.working,
        ),
        facts: [
          measured(
            RuleMeasurementSubject.descendantCPU,
            RuleThresholdUnit.cores,
            1.5,
          ),
        ],
      ),
      RuleReasonCode.processGone => (
        reason: RuleReason(code: code, program: 'yes'),
        facts: const [],
      ),
      RuleReasonCode.stuckProcessHolding => (
        reason: RuleReason(code: code, program: 'WindowServer', minutes: 30),
        facts: [
          measured(RuleMeasurementSubject.processCPU, RuleThresholdUnit.cores, 0.47),
        ],
      ),
      RuleReasonCode.stuckProcessReleased => (
        reason: RuleReason(code: code, program: 'WindowServer'),
        facts: [
          measured(RuleMeasurementSubject.processCPU, RuleThresholdUnit.cores, 0.24),
        ],
      ),
      RuleReasonCode.diskFree => (
        reason: RuleReason(code: code),
        facts: [
          measured(
            RuleMeasurementSubject.diskFree,
            RuleThresholdUnit.bytes,
            628318530048,
          ),
          measured(
            RuleMeasurementSubject.diskFree,
            RuleThresholdUnit.percentOfDisk,
            62.4,
          ),
        ],
      ),
      RuleReasonCode.ptysInUse => (
        reason: RuleReason(code: code, program: 'cmux'),
        facts: _pool(480, holders: (450, 450)),
      ),
      RuleReasonCode.helperStalled => (
        reason: RuleReason(code: code),
        facts: _stall(698, charge: 4),
      ),
      _ => (reason: RuleReason(code: code), facts: const []),
    };
  }

  String said(RuleReasonCode code, AppLocalizations words) {
    final one = sample(code);
    return incidentSentence(words, one.reason, one.facts, 'stored prose');
  }

  test('every reason says something in both languages', () {
    for (final code in RuleReasonCode.values) {
      expect(said(code, en), isNotEmpty, reason: '$code says nothing in English');
      expect(said(code, ru), isNotEmpty, reason: '$code says nothing in Russian');
    }
  });

  test('no reason was left in English', () {
    for (final code in RuleReasonCode.values) {
      expect(
        said(code, ru),
        isNot(said(code, en)),
        reason: '$code was left in English',
      );
    }
  });

  test('no two reasons say the same thing', () {
    for (final words in [en, ru]) {
      final all = RuleReasonCode.values.map((code) => said(code, words)).toList();
      expect(all.toSet().length, all.length, reason: 'two reasons say one thing');
    }
  });

  test('the sentences read the way the helper writes them', () {
    expect(
      said(RuleReasonCode.stuckProcessHolding, ru),
      'WindowServer держит 47% ядра без перерыва уже 30 мин',
    );
    expect(
      said(RuleReasonCode.processGone, ru),
      'yes больше не работает',
    );
    // One subject measured twice, in two units, and the sentence names both.
    expect(said(RuleReasonCode.diskFree, en), 'Disk has 585 GB (62%) free');
    expect(
      said(RuleReasonCode.ptysInUse, en),
      '480 of 511 pseudo-terminals in use (94%); '
      'cmux holds the most: 450 in 450 processes',
    );
    expect(
      said(RuleReasonCode.ptysInUse, ru),
      'Псевдотерминалов занято 480 из 511 (94%); '
      'больше всех держит cmux: 450 в 450 процессах',
    );
  });

  /// The helper's own words for the stall of 2026-11-04, and the charge only
  /// when the Mac ran on battery: the helper leaves it out on the charger.
  test('a stall says how long and, on battery, the charge', () {
    const stalled = RuleReason(code: RuleReasonCode.helperStalled);
    expect(
      incidentSentence(en, stalled, _stall(698, charge: 4), 'stored'),
      'The helper did not answer for 12 min; the battery was at 4%',
    );
    expect(
      incidentSentence(ru, stalled, _stall(698, charge: 4), 'stored'),
      'Helper не отвечал 12 мин; заряд был 4%',
    );
    expect(
      incidentSentence(ru, stalled, _stall(698), 'stored', past: true),
      'Helper не отвечал 12 мин',
    );
  });

  /// The helper's words for a low charge, in the tense the card is read in,
  /// and its all-clear when the charger goes in.
  test('a low charge says the charge, and the charger closes it', () {
    const low = RuleReason(code: RuleReasonCode.batteryLow);
    const charger = RuleReason(code: RuleReasonCode.batteryOnCharger);
    final charge = [
      RuleMeasurement(
        subject: RuleMeasurementSubject.batteryCharge,
        unit: RuleThresholdUnit.percentOfCharge,
        number: 9,
      ),
    ];
    expect(
      incidentSentence(en, low, charge, 'stored'),
      'On battery with 9% left',
    );
    expect(
      incidentSentence(ru, low, charge, 'stored'),
      'Mac на батарее, заряд 9%',
    );
    expect(
      incidentSentence(ru, low, charge, 'stored', past: true),
      'Mac был на батарее, заряд 9%',
    );
    expect(
      incidentSentence(ru, charger, charge, 'stored'),
      'Mac снова на зарядке, заряд 9%',
    );
  });

  /// Task 113: on Linux the lid is the laptop's, and a release says
  /// whether the laptop will sleep, as the helper said it.
  test('on Linux a release says whether the laptop sleeps', () {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    final charge = [
      RuleMeasurement(
        subject: RuleMeasurementSubject.batteryCharge,
        unit: RuleThresholdUnit.percentOfCharge,
        number: 19,
      ),
    ];
    String said(RuleReasonCode code, bool? sleeps, [AppLocalizations? words]) =>
        incidentSentence(
          words ?? ru,
          RuleReason(code: code, sleeps: sleeps),
          charge,
          'stored',
        );
    expect(
      said(RuleReasonCode.lidHoldReleasedOnBattery, true),
      'Отпустил крышку: заряд 19%. Ноутбук уснёт',
    );
    expect(
      said(RuleReasonCode.lidHoldReleasedOnBattery, false),
      'Отпустил крышку: заряд 19%. Сам ноутбук не уснёт, '
      'так велят настройки питания Plasma',
    );
    expect(
      said(RuleReasonCode.lidHoldReleasedOnHeat, false, en),
      'Let the lid go: the laptop got too hot. '
      'It will not sleep by itself, as Plasma\'s power settings say',
    );
    expect(
      said(RuleReasonCode.lidHoldReleasedOnTime, null),
      'Отпустил крышку: время под закрытой крышкой вышло. Ноутбук уснёт',
    );
    debugKeysSystem = PlacesSystem.macos;
    expect(
      said(RuleReasonCode.lidHoldReleasedOnTime, null),
      'Отпустил крышку: время под закрытой крышкой вышло. Mac уснёт',
    );
  });

  /// The limits of Claude and codex (task 446): whose, which, how much is
  /// used and when it resets, by the day the card is read on; a finished card
  /// leaves the reset out.
  test('a limit is said by its login, its window and its reset', () {
    final now = DateTime(2026, 12, 23, 20);
    RuleReason low(String? limit, {String? login = 'c1', DateTime? until}) =>
        RuleReason(
          code: RuleReasonCode.limitLow,
          program: login,
          limit: limit,
          until: until,
        );
    String card(
      AppLocalizations words,
      RuleReason reason,
      double percent, {
      bool past = false,
    }) => incidentSentence(
      words,
      reason,
      _limitUsed(percent),
      'stored',
      past: past,
      now: now,
    );
    final tomorrow = DateTime(2026, 12, 24, 14);
    final tonight = DateTime(2026, 12, 23, 22, 20);

    expect(
      card(ru, low('seven_day', until: tomorrow), 90),
      'c1: неделя занята на 90%, сброс завтра в 14:00',
    );
    expect(
      card(ru, low('five_hour', until: tonight), 100),
      'c1: пять часов заняты на 100%, сброс сегодня в 22:20',
    );
    expect(
      card(ru, low('model:Fable', login: null), 82),
      'Claude (общий вход): недельный лимит Fable занят на 82%',
    );
    expect(
      card(en, low('model:Fable', login: 'Codex', until: tomorrow), 82),
      'Codex: the weekly limit of Fable is 82% used, resets tomorrow at 14:00',
    );
    expect(
      card(ru, low('seven_day', until: tomorrow), 100, past: true),
      'c1: неделя была занята на 100%',
    );
    expect(
      card(ru, low('five_hour'), 91, past: true),
      'c1: пять часов были заняты на 91%',
    );
    expect(card(ru, low('month'), 91), 'c1: лимит занят на 91%');
    expect(
      card(
        ru,
        const RuleReason(
          code: RuleReasonCode.limitReset,
          program: 'c1',
          limit: 'seven_day',
        ),
        97,
      ),
      'c1: неделя сброшена, было занято 97%',
    );
    expect(
      card(
        ru,
        const RuleReason(
          code: RuleReasonCode.limitEased,
          program: 'c2',
          limit: 'model:Fable',
        ),
        0,
      ),
      'c2: недельный лимит Fable больше не на исходе',
    );
  });

  test('Low Power Mode is said in the tense the card is read in', () {
    const on = RuleReason(code: RuleReasonCode.lowPowerModeOn);
    expect(
      incidentSentence(ru, on, const [], 'stored'),
      'Включён режим энергосбережения: процессор работает медленнее, '
      'а с ним и агенты',
    );
    expect(
      incidentSentence(en, on, const [], 'stored', past: true),
      'Low Power Mode was on: the processor ran slower, and the agents with it',
    );
  });

  /// The all-clear is handed the name its incident opened with, and its own
  /// reading carries no holder: below the mark nobody counted them. The
  /// clause goes with the numbers, as it does in the helper's sentence.
  test('the pool names its holder only when the reading counted them', () {
    const named = RuleReason(code: RuleReasonCode.ptysInUse, program: 'cmux');
    expect(
      incidentSentence(en, named, _pool(200), 'stored'),
      '200 of 511 pseudo-terminals in use (39%)',
    );
    expect(
      incidentSentence(ru, named, _pool(200), 'stored', past: true),
      'Псевдотерминалов было занято 200 из 511 (39%)',
    );
  });

  test('the pool counts its processes in the form the number takes', () {
    String held(AppLocalizations words, int processes, {bool past = false}) =>
        incidentSentence(
          words,
          const RuleReason(code: RuleReasonCode.ptysInUse, program: 'tmux'),
          _pool(500, holders: (processes, processes)),
          'stored',
          past: past,
        );
    expect(
      held(en, 1),
      '500 of 511 pseudo-terminals in use (98%); tmux holds the most: 1 in 1 process',
    );
    expect(held(ru, 1), endsWith('tmux: 1 в 1 процессе'));
    expect(held(ru, 21), endsWith('tmux: 21 в 21 процессе'));
    expect(held(ru, 11), endsWith('tmux: 11 в 11 процессах'));
    expect(held(ru, 3), endsWith('tmux: 3 в 3 процессах'));
    expect(
      held(ru, 3, past: true),
      'Псевдотерминалов было занято 500 из 511 (98%); '
      'больше всех держал tmux: 3 в 3 процессах',
    );
  });

  /// Whose it is, by the word the session's own row goes by. On 2026-09-25
  /// three incidents about one session read «flutter_tester в app» and «Агент»,
  /// and nothing on the cards said which of eight sessions to go to.
  test('an incident about a session names it, now and after it is over', () {
    final loop = [
      const RuleMeasurement(
        subject: RuleMeasurementSubject.agentCPU,
        unit: RuleThresholdUnit.cores,
        number: 2.02,
      ),
      const RuleMeasurement(
        subject: RuleMeasurementSubject.hookSilence,
        unit: RuleThresholdUnit.seconds,
        number: 612,
      ),
    ];
    final identical = [
      const RuleMeasurement(
        subject: RuleMeasurementSubject.identicalDescendants,
        unit: RuleThresholdUnit.count,
        number: 21,
      ),
    ];
    final forgotten = [
      const RuleMeasurement(
        subject: RuleMeasurementSubject.descendantCPU,
        unit: RuleThresholdUnit.cores,
        number: 1,
      ),
    ];
    const loopReason = RuleReason(
      code: RuleReasonCode.agentLoopSuspected,
      session: 'kj',
    );
    const identicalReason = RuleReason(
      code: RuleReasonCode.identicalDescendants,
      session: 'kj',
    );
    const forgottenReason = RuleReason(
      code: RuleReasonCode.forgottenDescendant,
      program: 'flutter_tester',
      directory: 'app',
      session: 'kj',
      watch: DescendantWatch.quiet,
    );
    String say(
      AppLocalizations words,
      RuleReason reason,
      List<RuleMeasurement> facts, {
      bool past = false,
    }) => incidentSentence(words, reason, facts, 'x', past: past);

    expect(
      say(ru, loopReason, loop),
      'Агент «kj» занимает 202% ядра; последний признак работы хука — 10 мин назад',
    );
    expect(
      say(ru, loopReason, loop, past: true),
      'Агент «kj» занимал 202% ядра; последний признак работы хука был за 10 мин до того',
    );
    expect(
      say(en, loopReason, loop),
      'Agent «kj» is using 202% of a core; last hook progress was 10 min ago',
    );
    // The silence is a spoken span, so nothing is added after it: this card
    // read «10 мин секунд назад» until 2026-09-25.
    expect(
      say(ru, const RuleReason(code: RuleReasonCode.agentLoopSuspected), loop),
      'Агент занимает 202% ядра; последний признак работы хука — 10 мин назад',
    );
    expect(
      say(ru, identicalReason, identical),
      'В дереве агента «kj» 21 одинаковых потомков',
    );
    expect(
      say(ru, identicalReason, identical, past: true),
      'В дереве агента «kj» было 21 одинаковых потомков',
    );
    expect(
      say(en, identicalReason, identical),
      'Agent tree of «kj» has 21 identical descendants',
    );
    expect(
      say(ru, forgottenReason, forgotten),
      'flutter_tester у «kj» в app держит 100% ядра; сессия молчит',
    );
    expect(
      say(ru, forgottenReason, forgotten, past: true),
      'flutter_tester у «kj» в app держал 100% ядра; сессия молчала',
    );
    expect(
      say(en, forgottenReason, forgotten),
      'flutter_tester from «kj» in app is holding 100% of a core; the session has gone quiet',
    );
  });

  /// Two copies of one program left by one session are one incident by the
  /// owner's word of 2026-09-25, and the card says there are two and what they
  /// hold together. A card without the count reads as it always did.
  test('several forgotten copies are counted, now and after it is over', () {
    final together = [
      const RuleMeasurement(
        subject: RuleMeasurementSubject.forgottenProcesses,
        unit: RuleThresholdUnit.count,
        number: 2,
      ),
      const RuleMeasurement(
        subject: RuleMeasurementSubject.forgottenProcessesCPU,
        unit: RuleThresholdUnit.cores,
        number: 2,
      ),
    ];
    const named = RuleReason(
      code: RuleReasonCode.forgottenDescendant,
      program: 'flutter_tester',
      directory: 'app',
      session: 'kj',
      watch: DescendantWatch.quiet,
    );
    const unnamed = RuleReason(
      code: RuleReasonCode.forgottenDescendant,
      program: 'flutter_tester',
      directory: 'app',
      watch: DescendantWatch.ended,
    );
    String say(
      AppLocalizations words,
      RuleReason reason, {
      bool past = false,
    }) => incidentSentence(words, reason, together, 'x', past: past);

    expect(
      say(ru, named),
      'flutter_tester ×2 у «kj» в app держат 200% ядра; сессия молчит',
    );
    expect(
      say(ru, named, past: true),
      'flutter_tester ×2 у «kj» в app держали 200% ядра; сессия молчала',
    );
    expect(
      say(en, named),
      'flutter_tester ×2 from «kj» in app are holding 200% of a core; '
      'the session has gone quiet',
    );
    expect(
      say(en, unnamed, past: true),
      'flutter_tester ×2 in app were holding 200% of a core; '
      'the session had ended',
    );
    expect(
      say(ru, unnamed),
      'flutter_tester ×2 в app держат 200% ядра; сессия закончилась',
    );
  });

  /// An incident written before reasons existed has only what the helper stored,
  /// and it is shown as it stands.
  /// A level is a word in the middle of a sentence, and a capital there reads as
  /// a slip rather than as a value. The owner found «Давление на память —
  /// Повышенное» on a live card. Said against the level's own word rather than
  /// against a pattern over capitals: units are capitals too, and a pattern would
  /// pass or fail on «ГБ» instead of on the thing under test.
  test('a level said inside a sentence carries no capital', () {
    final levels = {
      RuleReasonCode.memoryPressure: (AppLocalizations words) =>
          memoryPressureLabel(words, MemoryPressureLevel.warning),
      RuleReasonCode.thermalState: (AppLocalizations words) =>
          thermalLabel(words, ThermalLevel.serious),
    };
    for (final entry in levels.entries) {
      final said = sample(entry.key);
      for (final words in [en, ru]) {
        final sentence = incidentSentence(words, said.reason, said.facts, 'x');
        final level = entry.value(words);
        expect(sentence, contains(level));
        expect(
          sentence,
          isNot(contains(capitalized(level))),
          reason: 'the level carries a capital into the sentence: $sentence',
        );
      }
    }
  });

  test('an incident without a reason keeps its stored sentence', () {
    expect(
      incidentSentence(ru, null, const [], 'Swap grew by 299 MB in five minutes'),
      'Swap grew by 299 MB in five minutes',
    );
  });

  // The clock is written the way the locale writes one, and that table is loaded
  // rather than compiled in.
  setUpAll(initializeDateFormatting);

  /// The swap pair of 2026-09-11: growth began at 21:52, the rule could only
  /// speak at 21:54 when memory pressure turned, and the all-clear came at 21:57.
  /// Telegram says the trouble ran five minutes; a card built from the opening
  /// said «с 21:54 по 21:57» about the same incident.
  test('a finished card shows the stretch the trouble covered', () {
    final period = incidentPeriod(
      ru,
      Incident(
        id: '11:swap_growthhost',
        ruleId: 'swap_growth',
        severityName: 'warning',
        status: IncidentStatus.recovered,
        message: 'Swap growth slowed',
        openedAt: DateTime.utc(2026, 9, 11, 16, 54, 37),
        openedMessage: 'Swap grew',
        heldSince: DateTime.utc(2026, 9, 11, 16, 52, 27),
        closedAt: DateTime.utc(2026, 9, 11, 16, 57, 36),
      ),
      DateTime.utc(2026, 9, 11, 17),
    );

    expect(period, contains(formatClockTime(ru, DateTime.utc(2026, 9, 11, 16, 52, 27))));
    expect(period, isNot(contains(formatClockTime(ru, DateTime.utc(2026, 9, 11, 16, 54, 37)))));
  });

  /// An incident written before the helper carried the beginning has only its
  /// opening, and the card says that rather than nothing.
  test('a card without a recorded beginning falls back to the opening', () {
    final openedAt = DateTime.utc(2026, 9, 11, 16, 54, 37);
    final period = incidentPeriod(
      ru,
      Incident(
        id: '11:swap_growthhost',
        ruleId: 'swap_growth',
        severityName: 'warning',
        status: IncidentStatus.recovered,
        message: 'Swap growth slowed',
        openedAt: openedAt,
        openedMessage: 'Swap grew',
        closedAt: DateTime.utc(2026, 9, 11, 16, 57, 36),
      ),
      DateTime.utc(2026, 9, 11, 17),
    );

    expect(period, contains(formatClockTime(ru, openedAt)));
  });

  /// What the helper recorded beats what the panel could reconstruct: the wait a
  /// rule was configured with is not the stretch that actually ran.
  test('the condition is dated by what the helper recorded', () {
    final began = DateTime.utc(2026, 9, 11, 16, 52, 27);
    final incident = Incident(
      id: '13:stuck_processsystem-400',
      ruleId: 'stuck_process',
      severityName: 'warning',
      status: IncidentStatus.recovered,
      message: 'WindowServer is no longer running',
      openedAt: DateTime.utc(2026, 9, 11, 16, 54, 37),
      openedMessage: 'WindowServer has held a core for 30 min',
      heldSince: began,
      openedReason: const RuleReason(
        code: RuleReasonCode.stuckProcessHolding,
        minutes: 30,
      ),
      closedAt: DateTime.utc(2026, 9, 11, 16, 57, 36),
    );

    expect(conditionTrueSince(incident, null), began);
  });
}

/// A reading of the pool as the helper sends one: the count and the share
/// under one subject, the limit, and the holder's two numbers when the census
/// was asked.
List<RuleMeasurement> _pool(
  int used, {
  int limit = 511,
  (int terminals, int processes)? holders,
}) => [
  RuleMeasurement(
    subject: RuleMeasurementSubject.ptysInUse,
    unit: RuleThresholdUnit.count,
    number: used.toDouble(),
  ),
  RuleMeasurement(
    subject: RuleMeasurementSubject.ptysInUse,
    unit: RuleThresholdUnit.percentOfPtyPool,
    number: used / limit * 100,
  ),
  RuleMeasurement(
    subject: RuleMeasurementSubject.ptyLimit,
    unit: RuleThresholdUnit.count,
    number: limit.toDouble(),
  ),
  if (holders != null) ...[
    RuleMeasurement(
      subject: RuleMeasurementSubject.ptysHeld,
      unit: RuleThresholdUnit.count,
      number: holders.$1.toDouble(),
    ),
    RuleMeasurement(
      subject: RuleMeasurementSubject.ptyHolderProcesses,
      unit: RuleThresholdUnit.count,
      number: holders.$2.toDouble(),
    ),
  ],
];

List<RuleMeasurement> _stall(double seconds, {double? charge}) => [
  RuleMeasurement(
    subject: RuleMeasurementSubject.helperStall,
    unit: RuleThresholdUnit.seconds,
    number: seconds,
  ),
  if (charge != null)
    RuleMeasurement(
      subject: RuleMeasurementSubject.batteryCharge,
      unit: RuleThresholdUnit.percentOfCharge,
      number: charge,
    ),
];

List<RuleMeasurement> _limitUsed(double percent) => [
  RuleMeasurement(
    subject: RuleMeasurementSubject.limitUsed,
    unit: RuleThresholdUnit.percentOfLimit,
    number: percent,
  ),
];
