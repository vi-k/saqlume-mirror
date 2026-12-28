import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/rule_catalogue.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/core/platform/system_parts.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/shared/rules/rule_copy.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

Map<String, Object?> _catalogue({String sensitivity = 'medium'}) => {
  'rules': [
    {
      'id': 'identical_descendants',
      'sensitivities': ['off', 'low', 'medium', 'high'],
      'sensitivity': sensitivity,
      'hold_seconds': 0,
      'cooldown_seconds': 900,
    },
  ],
};

/// A catalogue of [ids], each rule as the helper describes it.
Map<String, Object?> _catalogueOf(List<String> ids) => {
  'rules': [
    for (final id in ids)
      {
        'id': id,
        'sensitivities': ['off', 'low', 'medium', 'high'],
        'sensitivity': 'medium',
        'hold_seconds': 0,
        'cooldown_seconds': 900,
      },
  ],
};

/// The rules of what the helper does not watch on Linux yet (task 421): the
/// lid's and low power mode's. The network's stands on both systems
/// (task 433).
const _notOnLinux = [
  'lid_hold_ending',
  'lid_hold_broken',
  'lid_hold_at_risk',
  'low_power_mode',
];

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  test('every rule the helper runs has words on this side', () {
    // The same file the Swift side holds DefaultRules to. A rule added there and
    // forgotten here would reach the owner as an alert nothing explains.
    final listed =
        (jsonDecode(File('protocol/fixtures/rules.json').readAsStringSync())
                as Map<String, Object?>)['rules']
            as List<Object?>;

    expect(listed, isNotEmpty);
    for (final id in listed) {
      final copy = ruleCopy(en)[id];
      expect(copy, isNotNull, reason: 'no words for $id');
      expect(copy!.title, isNotEmpty, reason: id.toString());
      expect(copy.watches, isNotEmpty, reason: id.toString());
    }
    // And nothing here describes a rule that does not run.
    expect(ruleCopy(en).keys.toSet(), listed.toSet());

    // The same in Russian, or a rule would be named on one side and blank on the
    // other — which is the failure the owner would meet, not the writer.
    final ru = lookupAppLocalizations(const Locale('ru'));
    for (final id in listed) {
      final copy = ruleCopy(ru)[id];
      expect(copy!.title, isNotEmpty, reason: id.toString());
      expect(copy.watches, isNotEmpty, reason: id.toString());
      expect(
        copy.title,
        isNot(ruleCopy(en)[id]!.title),
        reason: '$id was left in English',
      );
    }
  });

  test('a threshold that is a state does not read like a number', () {
    expect(
      thresholdSentences(en, [
        const RuleThreshold(
          role: RuleThresholdRole.opens,
          unit: RuleThresholdUnit.state,
          state: 'warning',
        ),
        const RuleThreshold(
          role: RuleThresholdRole.opensCritical,
          unit: RuleThresholdUnit.state,
          state: 'critical',
        ),
      ]),
      [
        'Opens once the state is warning.',
        'Opens as critical once the state is critical.',
      ],
    );
  });

  test('two facts under one role are joined rather than listed twice', () {
    // Free space runs out as bytes and as a share of the disk at once, and
    // either one opens the incident.
    expect(
      thresholdSentences(en, [
        const RuleThreshold(
          role: RuleThresholdRole.opens,
          unit: RuleThresholdUnit.bytes,
          number: 10 * 1024 * 1024 * 1024,
        ),
        const RuleThreshold(
          role: RuleThresholdRole.opens,
          unit: RuleThresholdUnit.percentOfDisk,
          number: 10,
        ),
      ]),
      ['Opens at 10.0 GB or 10% of the disk.'],
    );
  });

  test('a mark after the critical one is said, in either language', () {
    const thresholds = [
      RuleThreshold(
        role: RuleThresholdRole.opensCritical,
        unit: RuleThresholdUnit.percentOfLimit,
        number: 95,
      ),
      RuleThreshold(
        role: RuleThresholdRole.opens,
        unit: RuleThresholdUnit.percentOfLimit,
        number: 80,
      ),
      RuleThreshold(
        role: RuleThresholdRole.callsAgain,
        unit: RuleThresholdUnit.percentOfLimit,
        number: 100,
      ),
    ];
    expect(
      thresholdSentences(en, thresholds).last,
      'Calls once more at 100% of the limit.',
    );
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(thresholdSentences(ru, thresholds), [
      'Открывается как критическая при 95% лимита.',
      'Открывается при 80% лимита.',
      'Зовёт ещё раз при 100% лимита.',
    ]);
    expect(
      thresholdSentences(ru, const [
        RuleThreshold(
          role: RuleThresholdRole.opens,
          unit: RuleThresholdUnit.count,
          number: 3,
        ),
        RuleThreshold(
          role: RuleThresholdRole.opens,
          unit: RuleThresholdUnit.percentOfDisk,
          number: 10,
        ),
      ]),
      ['Открывается при 3 или 10% диска.'],
    );
  });

  test('a share of the pseudo-terminals says what it is a share of', () {
    // Said as a share of the machine it would read as the processor.
    expect(
      thresholdSentences(en, [
        const RuleThreshold(
          role: RuleThresholdRole.opens,
          unit: RuleThresholdUnit.percentOfPtyPool,
          number: 80,
        ),
      ]),
      ['Opens at 80% of pseudo-terminals.'],
    );
    expect(
      measurementSentence(en, const [
        RuleMeasurement(
          subject: RuleMeasurementSubject.ptysInUse,
          unit: RuleThresholdUnit.count,
          number: 480,
        ),
        RuleMeasurement(
          subject: RuleMeasurementSubject.ptysInUse,
          unit: RuleThresholdUnit.percentOfPtyPool,
          number: 93.9,
        ),
        RuleMeasurement(
          subject: RuleMeasurementSubject.ptyLimit,
          unit: RuleThresholdUnit.count,
          number: 511,
        ),
        RuleMeasurement(
          subject: RuleMeasurementSubject.ptysHeld,
          unit: RuleThresholdUnit.count,
          number: 450,
        ),
        RuleMeasurement(
          subject: RuleMeasurementSubject.ptyHolderProcesses,
          unit: RuleThresholdUnit.count,
          number: 450,
        ),
      ]),
      '480 / 94% in use; of 511 pseudo-terminals; 450 held by one program; '
      'in 450 of its processes',
    );
  });

  test('a rule with two waits spells out both of them', () {
    // One rule, two bands: the wait depends on whether anyone is still watching
    // the process, and the reader has to be told which wait is which.
    expect(
      thresholdSentences(en, [
        const RuleThreshold(
          role: RuleThresholdRole.opens,
          unit: RuleThresholdUnit.cores,
          number: 0.7,
        ),
        const RuleThreshold(
          role: RuleThresholdRole.waitsWhileWorking,
          unit: RuleThresholdUnit.seconds,
          number: 3600,
        ),
        const RuleThreshold(
          role: RuleThresholdRole.waitsWhileIdle,
          unit: RuleThresholdUnit.seconds,
          number: 600,
        ),
      ]),
      [
        'Opens at 70% of a core.',
        'Waits 1 h while the session is working.',
        'Waits 10 min while the session is silent or gone.',
      ],
    );
  });

  test('the two waits are read from the words they travel as', () {
    // The helper sends a role as a word and this side turns it into a sentence.
    // A word read as unknown here leaves the line out, so the rule would explain
    // itself without saying how long it waits.
    expect(
      RuleThreshold.fromJson(const {
        'role': 'waitsWhileWorking',
        'unit': 'seconds',
        'number': 3600,
      }).role,
      RuleThresholdRole.waitsWhileWorking,
    );
    expect(
      RuleThreshold.fromJson(const {
        'role': 'waitsWhileIdle',
        'unit': 'seconds',
        'number': 600,
      }).role,
      RuleThresholdRole.waitsWhileIdle,
    );
  });

  test('a rule with one unbroken wait says what the wait means', () {
    // Not the two waits of the descendant rule: nobody's session is involved, and
    // what matters is that the load never let go.
    expect(
      thresholdSentences(en, [
        const RuleThreshold(
          role: RuleThresholdRole.opens,
          unit: RuleThresholdUnit.cores,
          number: 0.4,
        ),
        const RuleThreshold(
          role: RuleThresholdRole.holdsFor,
          unit: RuleThresholdUnit.seconds,
          number: 1800,
        ),
      ]),
      ['Opens at 40% of a core.', 'Holds for 30 min without a break.'],
    );
    expect(
      RuleThreshold.fromJson(const {
        'role': 'holdsFor',
        'unit': 'seconds',
        'number': 1800,
      }).role,
      RuleThresholdRole.holdsFor,
    );
  });

  test('a process measured outside any agent tree is still a process', () {
    expect(
      measurementSentence(en, [
        const RuleMeasurement(
          subject: RuleMeasurementSubject.processCPU,
          unit: RuleThresholdUnit.cores,
          number: 0.45,
        ),
      ]),
      'the process was using 45% of a core',
    );
  });

  test(
    'copies said as one incident are counted and summed, not one process',
    () {
      // Their sum is no one process's load: «the process was using 200%» would
      // be read as one process burning two cores.
      expect(
        measurementSentence(en, [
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
        ]),
        '2 copies of the program; together they were using 200% of a core',
      );
    },
  );

  test('a measured tree says its unit once', () {
    // The value already carries its unit — the sentence that adds another one
    // reads "320% of a core of a core" in the dialog explaining an alert.
    expect(
      measurementSentence(en, [
        const RuleMeasurement(
          subject: RuleMeasurementSubject.agentCPU,
          unit: RuleThresholdUnit.cores,
          number: 3.2,
        ),
      ]),
      'the agent was using 320% of a core',
    );
  });

  test(
    'a measured process is said as a process, not as the tree it was in',
    () {
      // The tree has its own subject and its own sentence. Reading both as "the
      // agent" would tell the owner his agent is at one and a half cores when
      // what is there is one script the agent forgot.
      expect(
        measurementSentence(en, [
          const RuleMeasurement(
            subject: RuleMeasurementSubject.descendantCPU,
            unit: RuleThresholdUnit.cores,
            number: 1.5,
          ),
        ]),
        'the process was using 150% of a core',
      );
    },
  );

  test('settings keep a level this build cannot name', () {
    final settings = Settings.fromJson({
      'sleep_mode': 'off',
      'rule_sensitivities': {
        'identical_descendants': 'off',
        'a_rule_from_a_later_build': 'paranoid',
      },
    });

    final moved = settings.withRuleSensitivity(
      'process_burst',
      RuleSensitivity.low,
    );
    expect(moved.ruleSensitivities['process_burst'], 'low');
    expect(moved.ruleSensitivities['a_rule_from_a_later_build'], 'paranoid');
    expect(moved.ruleSensitivities['identical_descendants'], 'off');
  });

  test('a rule described with a level this build cannot name still shows', () {
    final description = RuleDescription.fromJson({
      'id': 'identical_descendants',
      'sensitivities': ['off', 'low', 'medium', 'paranoid'],
      'sensitivity': 'paranoid',
      'hold_seconds': 0,
      'cooldown_seconds': 900,
    });

    // Offered settings this build cannot render are simply not offered.
    expect(description.sensitivities, [
      RuleSensitivity.off,
      RuleSensitivity.low,
      RuleSensitivity.medium,
    ]);
    // But the one in force is kept as written rather than read as something else.
    expect(description.sensitivity, isNull);
    expect(description.sensitivityName, 'paranoid');
  });

  testWidgets('the alerts section shows each rule and moves one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    helper.reply('describe_rules', _catalogue());
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();

    // The words come from this side; the rule and its current setting from the
    // helper.
    expect(find.text('Repeated processes'), findsOneWidget);
    expect(find.text('Medium'), findsWidgets);

    await tester.tap(find.text('Medium').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Off').last);
    await tester.pumpAndSettle();

    final update = helper.requests.lastWhere((r) => r.type == 'change_setting');
    expect(update.payload, {
      'key': 'incidents.identical_descendants',
      'value': 'off',
    });
  });

  /// Opens Settings over a helper that describes [ids].
  Future<void> openRules(
    WidgetTester tester,
    List<String> ids, {
    Map<String, Object?>? sleep,
  }) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    helper.reply('describe_rules', _catalogueOf(ids));
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(sleep: sleep));
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();
  }

  /// Task 113: where the helper found a lid to hold, its rules stand on
  /// Linux, in the laptop's words; the charger's break is the Mac's alone.
  testWidgets('on Linux with a lid the alerts section shows the lid\'s rules '
      'but the charger\'s', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    addTearDown(() => lidPresentOnLinux = null);
    await openRules(
      tester,
      _notOnLinux,
      sleep: sleepStateJson(lidPresent: true),
    );

    expect(find.text(ruleCopy(en)['lid_hold_ending']!.title), findsOneWidget);
    expect(find.text(ruleCopy(en)['lid_hold_broken']!.title), findsOneWidget);
    expect(find.text(ruleCopy(en)['lid_hold_at_risk']!.title), findsNothing);
    expect(ruleCopy(en)['lid_hold_broken']!.watches, contains('logind'));
  });

  testWidgets('on the Mac the alerts section shows the rules of the lid, the '
      'network and low power mode', (tester) async {
    await openRules(tester, [
      ..._notOnLinux,
      'network_gone',
      'identical_descendants',
    ]);

    for (final id in [
      ..._notOnLinux,
      'network_gone',
      'identical_descendants',
    ]) {
      expect(find.text(ruleCopy(en)[id]!.title), findsOneWidget, reason: id);
    }
  });

  /// Task 421: on Linux the helper holds no lid and reads no low power mode
  /// yet, so their rules would never speak; the rest stand. Task 433: it reads
  /// the name servers there, so «network gone» stands too.
  testWidgets('on Linux the alerts section shows the network rule but no rule '
      'of the lid or low power mode', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    await openRules(tester, [
      ..._notOnLinux,
      'network_gone',
      'identical_descendants',
    ]);

    for (final id in _notOnLinux) {
      expect(find.text(ruleCopy(en)[id]!.title), findsNothing, reason: id);
    }
    expect(find.text(ruleCopy(en)['network_gone']!.title), findsOneWidget);
    expect(find.text('Repeated processes'), findsOneWidget);
  });

  /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и только
  /// потом подтверждать (или отвергать)».
  testWidgets('the choice stands before the helper answers', (tester) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    helper.reply('describe_rules', _catalogue());
    helper.hold('change_setting');
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Medium').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Off').last);
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<DropdownButton<RuleSensitivity?>>(
            find.byType(DropdownButton<RuleSensitivity?>),
          )
          .value,
      RuleSensitivity.off,
    );
    helper.letGo('change_setting');
    await tester.pumpAndSettle();
  });

  group('the owner\'s own numbers of a rule (task 563)', () {
    const rule = 'host_cpu_sustained';
    const values = {'incidents.$rule.opens_at': 60};
    Map<String, Object?> described({
      String sensitivity = 'medium',
      bool own = true,
      String? ownGrade = 'medium',
      List<double> marks = const [60, 50],
      int hold = 90,
    }) => {
      'rules': [
        {
          'id': rule,
          'sensitivities': ['off', 'low', 'medium', 'high'],
          'sensitivity': sensitivity,
          'hold_seconds': hold,
          'cooldown_seconds': 900,
          if (sensitivity != 'off')
            'thresholds': [
              for (final (index, mark) in marks.indexed)
                {
                  'role': index == 0 ? 'opens' : 'staysOpen',
                  'unit': 'percentOfMachine',
                  'number': mark,
                },
            ],
          if (own) 'own_numbers': true,
          'own_grade': ?(own ? ownGrade : null),
        },
      ],
    };
    const said =
        'Opens at 60% of the machine. '
        'Stays open until 50% of the machine. '
        'The condition has to hold for 1 min 30 s first.';

    late FakeHelper helper;
    late AppController controller;

    Future<void> open(
      WidgetTester tester,
      Map<String, Object?> rules, {
      Map<String, int>? numbers = values,
      Map<String, Object?>? settings,
    }) async {
      tester.view.physicalSize = const Size(1400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      helper = FakeHelper();
      FakeNativeHost()
        ..reply('helperStatus', 'enabled')
        ..reply('mainAppLoginStatus', 'not_registered')
        ..reply('setMenuWords', null);
      helper.reply('describe_rules', rules);
      controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(CentreApp(controller: controller));
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(helperValues: numbers, settings: settings));
      await tester.pumpAndSettle();
      controller.openSection(DashboardSection.settings);
      await tester.pumpAndSettle();
    }

    DropdownButton<RuleSensitivity?> list(WidgetTester tester) =>
        tester.widget(find.byType(DropdownButton<RuleSensitivity?>));
    Finder numbers() => find.textContaining('Opens at');

    testWidgets('are named in the list and said under the rule', (
      tester,
    ) async {
      await open(tester, described());
      expect(list(tester).value, isNull);
      expect(list(tester).items, hasLength(5));
      expect(find.text('Own numbers').hitTestable(), findsOneWidget);
      expect(find.text(said), findsOneWidget);
    });

    testWidgets('are neither offered nor said where there are none, nor by '
        'an earlier helper', (tester) async {
      await open(tester, described(own: false), numbers: null);
      expect(list(tester).value, RuleSensitivity.medium);
      expect(list(tester).items, hasLength(4));
      expect(numbers(), findsNothing);
    });

    testWidgets('go with a grade chosen, before the helper answers', (
      tester,
    ) async {
      await open(tester, described());
      helper.hold('change_setting');
      await tester.tap(find.text('Own numbers').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Medium').last);
      await tester.pumpAndSettle();
      expect(
        helper.requests.lastWhere((r) => r.type == 'change_setting').payload,
        {'key': 'incidents.$rule', 'value': 'medium'},
      );
      expect(list(tester).value, RuleSensitivity.medium);
      expect(numbers(), findsNothing);
      // A snapshot from before the change says nothing of it, though the
      // grade is the same there.
      helper.publish(snapshotJson(helperValues: values));
      await tester.pumpAndSettle();
      expect(list(tester).value, RuleSensitivity.medium);

      helper.reply('describe_rules', described(own: false, marks: [85, 75]));
      helper.letGo('change_setting');
      helper.publish(snapshotJson(helperValues: {}));
      await tester.pumpAndSettle();
      expect(list(tester).value, RuleSensitivity.medium);
      expect(list(tester).items, hasLength(4));
      expect(controller.loadBands, const LoadBands(retain: 75, trigger: 85));
    });

    testWidgets('come back when the helper refuses the grade', (tester) async {
      await open(tester, described());
      helper.refuse('change_setting', code: 'invalid_request', message: 'No.');
      await tester.tap(find.text('Own numbers').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('High').last);
      await tester.pumpAndSettle();
      expect(list(tester).value, isNull);
      expect(find.text(said), findsOneWidget);
    });

    testWidgets('wait while the rule is off, and turn it on', (tester) async {
      final off = {
        ...settingsJson(),
        'rule_sensitivities': {rule: 'off'},
      };
      await open(
        tester,
        described(sensitivity: 'off', ownGrade: 'high'),
        settings: off,
      );
      expect(list(tester).value, RuleSensitivity.off);
      expect(list(tester).items, hasLength(5));
      expect(numbers(), findsNothing);

      helper.hold('change_setting');
      await tester.tap(find.text('Off').hitTestable().last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Own numbers').last);
      await tester.pumpAndSettle();
      expect(
        helper.requests.lastWhere((r) => r.type == 'change_setting').payload,
        {'key': 'incidents.$rule', 'value': 'high', 'keep_numbers': true},
      );
      // By the names the helper's own tests read it by.
      final fixture = File('protocol/fixtures/requests/change_setting.jsonl')
          .readAsLinesSync()
          .map((line) => (jsonDecode(line) as Map)['payload'] as Map)
          .singleWhere((payload) => payload.length == 3);
      expect(fixture, {
        'key': 'incidents.battery_low',
        'value': 'medium',
        'keep_numbers': true,
      });
      expect(list(tester).value, isNull, reason: 'at once');
      helper.letGo('change_setting');
      await tester.pumpAndSettle();
    });

    testWidgets('are read anew when a session names them', (tester) async {
      await open(
        tester,
        described(own: false, marks: [85, 75], hold: 300),
        numbers: {},
      );
      expect(controller.loadBands, const LoadBands(retain: 75, trigger: 85));
      helper.reply('describe_rules', described());
      helper.publish(snapshotJson(helperValues: values));
      await tester.pumpAndSettle();
      expect(list(tester).value, isNull);
      expect(find.text(said), findsOneWidget);
      // The chart turns by the same marks.
      expect(controller.loadBands, const LoadBands(retain: 50, trigger: 60));
    });
  });

  test('a wait is said once', () {
    List<String> said(List<RuleThreshold> thresholds, int hold) => ruleNumbers(
      en,
      RuleDescription(
        id: 'stuck_process',
        sensitivities: const [],
        sensitivityName: 'medium',
        hold: Duration(seconds: hold),
        cooldown: Duration.zero,
        thresholds: thresholds,
      ),
    );
    RuleThreshold wait(RuleThresholdRole role, double number) => RuleThreshold(
      role: role,
      unit: RuleThresholdUnit.seconds,
      number: number,
    );
    expect(said([wait(RuleThresholdRole.holdsFor, 1800)], 1800), [
      'Holds for 30 min without a break.',
    ]);
    expect(
      said([
        wait(RuleThresholdRole.waitsWhileWorking, 3600),
        wait(RuleThresholdRole.waitsWhileIdle, 600),
      ], 3600),
      [
        'Waits 1 h while the session is working.',
        'Waits 10 min while the session is silent or gone.',
      ],
    );
    expect(said([wait(RuleThresholdRole.opens, 60)], 60), ['Opens at 1 min.']);
    expect(said([], 300), ['The condition has to hold for 5 min first.']);
  });

  test('a critical mark by a measure the usual alert lacks waits for it', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    RuleThreshold of(
      RuleThresholdRole role,
      RuleThresholdUnit unit,
      double n,
    ) => RuleThreshold(role: role, unit: unit, number: n);
    const gib = 1024.0 * 1024 * 1024;
    final critical = [
      of(RuleThresholdRole.opensCritical, RuleThresholdUnit.bytes, 3 * gib),
      of(RuleThresholdRole.opensCritical, RuleThresholdUnit.percentOfDisk, 3),
    ];
    final bytes = of(
      RuleThresholdRole.opens,
      RuleThresholdUnit.bytes,
      50 * gib,
    );
    final share = of(
      RuleThresholdRole.opens,
      RuleThresholdUnit.percentOfDisk,
      10,
    );
    // 3% of a disk of 4 TB are more than the 50 GB the alert comes at.
    expect(
      thresholdSentences(en, [...critical, bytes]).first,
      'Opens as critical at 3.0 GB or 3% of the disk, but not before the '
      'usual alert.',
    );
    expect(
      thresholdSentences(ru, [...critical, share]).first,
      'Открывается как критическая при 3.0 ГБ или 3% диска, но не раньше '
      'обычной.',
    );
    for (final thresholds in [
      [...critical, bytes, share],
      critical,
    ]) {
      expect(
        thresholdSentences(en, thresholds).first,
        'Opens as critical at 3.0 GB or 3% of the disk.',
      );
    }
  });

  test('a threshold is said to the last digit that was set', () {
    RuleThreshold set(RuleThresholdUnit unit, double number) => RuleThreshold(
      role: RuleThresholdRole.opens,
      unit: unit,
      number: number,
    );
    for (final (unit, number, said) in [
      (RuleThresholdUnit.seconds, 10.0, '10 s'),
      (RuleThresholdUnit.seconds, 90.0, '1 min 30 s'),
      (RuleThresholdUnit.seconds, 120.0, '2 min'),
      (RuleThresholdUnit.seconds, 3600.0, '1 h'),
      (RuleThresholdUnit.seconds, 86400.0, '1 d'),
      (RuleThresholdUnit.bytes, 1500.0 * 1024 * 1024, '1.46 GB'),
      (RuleThresholdUnit.bytes, 1536.0 * 1024 * 1024, '1.5 GB'),
      (RuleThresholdUnit.bytes, 750.0 * 1024 * 1024, '750 MB'),
      (RuleThresholdUnit.bytes, 101.2 * 1024 * 1024 * 1024, '101.2 GB'),
      (RuleThresholdUnit.percentOfDisk, 1.2, '1.2% of the disk'),
      (RuleThresholdUnit.percentOfDisk, 7 * 6 / 5, '8.4% of the disk'),
      (RuleThresholdUnit.percentOfDisk, 12.0, '12% of the disk'),
    ]) {
      expect(thresholdSentences(en, [set(unit, number)]), ['Opens at $said.']);
    }
    // The lid held without an end has no time to warn of.
    expect(
      thresholdSentences(en, [
        set(RuleThresholdUnit.percentOfCharge, 30),
        set(RuleThresholdUnit.seconds, 0),
      ]),
      ['Opens at 30% of the charge.'],
    );
  });
}
