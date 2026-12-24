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
      ['Opens once the state is warning.', 'Opens as critical once the state is critical.'],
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

  test('copies said as one incident are counted and summed, not one process', () {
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
  });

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

  test('a measured process is said as a process, not as the tree it was in', () {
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
  });

  test('settings carry a level this build cannot name back unchanged', () {
    final settings = Settings.fromJson({
      'sleep_mode': 'off',
      'rule_sensitivities': {
        'identical_descendants': 'off',
        'a_rule_from_a_later_build': 'paranoid',
      },
    });

    // Round-tripped whole. A reader that kept only what it understood would
    // silently undo a setting the owner made from a newer panel.
    expect(
      Settings.fromJson(settings.toJson()).ruleSensitivities,
      settings.ruleSensitivities,
    );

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
    helper.reply('update_settings', settingsJson());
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

    final update = helper.requests.lastWhere((r) => r.type == 'update_settings');
    expect(
      (update.payload['rule_sensitivities'] as Map)['identical_descendants'],
      'off',
    );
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
    helper.reply('update_settings', settingsJson());
    helper.hold('update_settings');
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
          .widget<DropdownButton<RuleSensitivity>>(
            find.byType(DropdownButton<RuleSensitivity>),
          )
          .value,
      RuleSensitivity.off,
    );
    helper.letGo('update_settings');
    await tester.pumpAndSettle();
  });
}
