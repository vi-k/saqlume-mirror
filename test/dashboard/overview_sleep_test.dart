import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/core/platform/system_parts.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

/// The sleep tile says what is being held, not what was asked for.
///
/// It used to read the mode out of the settings, so a lid hold that had been let
/// go for heat or a low battery looked exactly like one that was standing — and
/// a hold nobody can see is the case where the Mac quietly warms up in a bag.
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<void> open(WidgetTester tester, Map<String, Object?> snapshot) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(transport: helper, delay: helper.waitBeforeReconnect),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshot);
    await tester.pumpAndSettle();
  }

  /// The four state charts stand on the Mac, the lid's and the network's
  /// among them.
  testWidgets('on the Mac the overview draws the lid and the network charts', (
    tester,
  ) async {
    await open(tester, snapshotJson());

    for (final chart in ['network', 'swap', 'lid', 'thermal']) {
      expect(find.byKey(Key('$chart-chart')), findsOneWidget, reason: chart);
    }
  });

  /// Task 421: on Linux without a lid the helper found (task 113) a chart of
  /// it would stay a gap; the others stand. Task 433: it reads the name
  /// servers there, so the network chart stands too.
  testWidgets('on Linux the overview draws the network chart but no lid', (
    tester,
  ) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    await open(tester, snapshotJson());

    expect(find.byKey(const Key('lid-chart')), findsNothing);
    expect(find.byKey(const Key('network-chart')), findsOneWidget);
    expect(find.byKey(const Key('swap-chart')), findsOneWidget);
    expect(find.byKey(const Key('thermal-chart')), findsOneWidget);
  });

  /// Task 433: the network chart's explanation names what the helper reads on
  /// the system it answers — macOS's configuration on the Mac, systemd-resolved
  /// or /etc/resolv.conf on Linux.
  for (final linux in [false, true]) {
    testWidgets('the network chart explains what it reads on '
        '${linux ? 'Linux' : 'the Mac'}', (tester) async {
      if (linux) {
        debugKeysSystem = PlacesSystem.linux;
        addTearDown(() => debugKeysSystem = null);
      }
      await open(tester, snapshotJson());

      final explain = find.descendant(
        of: find
            .ancestor(
              of: find.byKey(const Key('network-chart')),
              matching: find.byType(Card),
            )
            .first,
        matching: find.byTooltip('What the chart shows'),
      );
      await tester.ensureVisible(explain);
      await tester.pumpAndSettle();
      await tester.tap(explain);
      await tester.pumpAndSettle();

      final said = find.textContaining('DNS translates names');
      expect(said, findsOneWidget);
      final text = tester.widget<Text>(said).data!;
      if (linux) {
        expect(text, contains('systemd-resolved'));
        expect(text, contains('/etc/resolv.conf'));
        expect(text, isNot(contains('macOS')));
      } else {
        expect(text, contains('macOS'));
        expect(text, isNot(contains('systemd-resolved')));
      }
    });
  }

  /// Task 113: a laptop under Plasma, where the helper found a lid, has the
  /// lid's chart, its tile line and its refusals in the laptop's words; the
  /// Mac's fragile holds and their grant are not Linux's to speak of.
  testWidgets('on Linux with a lid the overview draws the lid and says its '
      'hold', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    addTearDown(() => lidPresentOnLinux = null);
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          isHoldingLid: true,
          lidRefusal: null,
          lidHoldFirmness: 'fragile_no_grant',
          lidPresent: true,
        ),
      ),
    );

    expect(find.byKey(const Key('lid-chart')), findsOneWidget);
    expect(find.text('Held awake, lid included'), findsOneWidget);
    expect(find.text('Fragile: no grant'), findsNothing);
  });

  testWidgets('on Linux a lid the computer refuses is the computer\'s', (
    tester,
  ) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    addTearDown(() => lidPresentOnLinux = null);
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          lidRefusal: 'unsupported',
          lidPresent: true,
        ),
      ),
    );

    expect(find.text('This computer refuses a lid hold'), findsOneWidget);
    expect(find.text('This Mac refuses a lid hold'), findsNothing);
  });

  /// A desktop has no lid, and the helper says so: nothing of the lid.
  testWidgets('on Linux without a lid the overview draws none', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    addTearDown(() => lidPresentOnLinux = null);
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(isPreventingSystemSleep: true, lidPresent: false),
      ),
    );

    expect(find.byKey(const Key('lid-chart')), findsNothing);
  });

  testWidgets('a Mac nothing is being done to is free to sleep', (tester) async {
    await open(tester, snapshotJson());

    expect(find.text('Free to sleep'), findsOneWidget);
  });

  testWidgets('the assertion alone reads as held awake', (tester) async {
    await open(
      tester,
      snapshotJson(sleep: sleepStateJson(isPreventingSystemSleep: true)),
    );

    expect(find.text('Held awake'), findsOneWidget);
    expect(find.text('Monitoring on'), findsOneWidget);
  });

  testWidgets('a lid that is held says so', (tester) async {
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          isHoldingLid: true,
          lidRefusal: null,
        ),
      ),
    );

    expect(find.text('Held awake, lid included'), findsOneWidget);
  });

  /// Task 421: no lid on Linux yet. A hold a setting brought from the Mac
  /// asks for, and a snapshot that says the lid is held, say nothing of a
  /// lid: the tile says what the system's hold is, and the footnote what it
  /// says when nothing of the lid stands.
  testWidgets('on Linux a lid hold brought from the Mac is not said', (
    tester,
  ) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          isHoldingLid: true,
          lidRefusal: null,
          lidHoldFirmness: 'fragile_no_grant',
        ),
      ),
    );

    expect(find.text('Held awake'), findsOneWidget);
    expect(find.text('Held awake, lid included'), findsNothing);
    expect(find.text('Fragile: no grant'), findsNothing);
    expect(find.text('Monitoring on'), findsOneWidget);
  });

  testWidgets('on Linux a lid let go is not said', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          lidRefusal: 'thermal',
        ),
      ),
    );

    expect(find.text('Lid let go: too hot'), findsNothing);
    expect(find.text('Held awake'), findsOneWidget);
    expect(find.text('Monitoring on'), findsOneWidget);
  });

  /// The three refusals worth a line of their own: the owner asked for the lid
  /// and is not getting it, and he would not have guessed why.
  for (final (refusal, line) in const [
    ('thermal', 'Lid let go: too hot'),
    ('battery', 'Lid let go: battery low'),
    ('unsupported', 'This Mac refuses a lid hold'),
    ('time_limit', 'Lid let go: time is up'),
  ]) {
    testWidgets('a lid let go for $refusal says so', (tester) async {
      await open(
        tester,
        snapshotJson(
          settings: settingsJson(lidHoldEnabled: true),
          sleep: sleepStateJson(
            isPreventingSystemSleep: true,
            lidRefusal: refusal,
          ),
        ),
      );

      expect(find.text(line), findsOneWidget);
    });
  }

  /// The two firmnesses worth a line: the owner is getting a hold weaker than
  /// the one he asked for, and unlike heat or a low battery there is something
  /// he can do about it.
  for (final (firmness, line) in const [
    ('fragile_no_grant', 'Fragile: no grant'),
    ('fragile_failed', 'Fragile: command failed'),
  ]) {
    testWidgets('a hold that is $firmness says so', (tester) async {
      await open(
        tester,
        snapshotJson(
          settings: settingsJson(lidHoldEnabled: true),
          sleep: sleepStateJson(
            isPreventingSystemSleep: true,
            isHoldingLid: true,
            lidRefusal: null,
            lidHoldFirmness: firmness,
          ),
        ),
      );

      expect(find.text(line), findsOneWidget);
    });
  }

  testWidgets('a firm hold draws the ordinary line', (tester) async {
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          isHoldingLid: true,
          lidRefusal: null,
          lidHoldFirmness: 'firm',
        ),
      ),
    );

    expect(find.text('Held awake, lid included'), findsOneWidget);
    expect(find.text('Monitoring on'), findsOneWidget);
  });

  /// Forward compatibility, mirroring the refusal this build cannot name: a
  /// helper newer than the panel must not stop the tile from drawing.
  testWidgets('a firmness this build cannot name draws the ordinary line', (
    tester,
  ) async {
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          isHoldingLid: true,
          lidRefusal: null,
          lidHoldFirmness: 'held_by_a_word_from_the_future',
        ),
      ),
    );

    expect(find.text('Monitoring on'), findsOneWidget);
  });

  /// Agents finishing is the whole of what the value above already says, so the
  /// line goes back to what it always carried.
  testWidgets('agents finishing is not worth a line of its own', (tester) async {
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(lidRefusal: 'no_agents'),
      ),
    );

    expect(find.text('Free to sleep'), findsOneWidget);
    expect(find.text('Monitoring on'), findsOneWidget);
  });

  /// A later helper may name a reason this build has never heard of. An unknown
  /// word is not a reason to fail to draw, and not a reason to invent a cause.
  testWidgets('a refusal this build cannot name draws the ordinary line', (
    tester,
  ) async {
    await open(
      tester,
      snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          lidRefusal: 'a_later_build',
        ),
      ),
    );

    expect(find.text('Held awake'), findsOneWidget);
    expect(find.text('Monitoring on'), findsOneWidget);
  });
}
