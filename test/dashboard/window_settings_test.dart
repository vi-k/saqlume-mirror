import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/dashboard/desktop_controls.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';

void main() {
  late FakeHelper helper;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<({AppController controller, WindowController window})> openSettings(
    WidgetTester tester, {
    Size size = const Size(1400, 1400),
    WindowLayout? layout,
    Map<String, Object?>? settings,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final window = WindowController(memory: ListMemory(), layout: layout);
    addTearDown(window.dispose);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
      section: DashboardSection.settings,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller, window: window));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(settings: settings));
    await tester.pumpAndSettle();
    return (controller: controller, window: window);
  }

  /// The page is longer than the window: a control has to be scrolled to
  /// before it is pressed. The page's own column, by position: text fields
  /// carry scrollables of their own.
  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      240,
      scrollable: find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Finder press(String key) => find.byKey(Key(key));
  // The key is on the press, and the button is inside it.
  IconButton button(WidgetTester tester, String key) =>
      tester.widget<IconButton>(
        find.descendant(of: press(key), matching: find.byType(IconButton)),
      );

  /// The design of 2026-11-06: the order of the blocks is the mouse's alone,
  /// and the card that arranged them with arrows goes (the owner's word of
  /// 22:47); the Chart rows stay until the charts are carried within their
  /// block.
  testWidgets('Settings have no Window card and keep Chart rows', (
    tester,
  ) async {
    await openSettings(tester);

    expect(find.text('Window'), findsNothing);
    expect(find.byKey(const Key('window-block-charts')), findsNothing);
    expect(find.text(words.settingsPanelChartsTitle), findsOneWidget);
    await reveal(tester, find.byKey(const Key('chart-row-charts1')));
    expect(find.byKey(const Key('chart-row-charts1')), findsOneWidget);
  });

  testWidgets('Conversation turns the going on after errors off, on until '
      'then', (tester) async {
    final opened = await openSettings(tester);
    final tile = find.byKey(const Key('setting-go-on-after-errors'));
    await reveal(tester, tile);
    expect(tester.widget<DesktopSwitchTile>(tile).value, isTrue);
    await tester.tap(find.descendant(of: tile, matching: find.byType(Switch)));
    await tester.pump();
    expect(opened.controller.settings.goesOnAfterErrors, isFalse);
    expect(tester.widget<DesktopSwitchTile>(tile).value, isFalse);
  });

  /// «сразу, через 1, 2, 3 сек» (the owner's task 317): the choice is the
  /// window's, three seconds until he makes it.
  testWidgets('Conversation offers at once and one to three seconds, and a '
      'press keeps the choice in the layout', (tester) async {
    final opened = await openSettings(tester);
    final choice = find.byKey(const Key('setting-send-delay'));
    await reveal(tester, choice);
    expect(find.text(words.settingsConversationTitle), findsOneWidget);
    for (final label in [
      words.settingsSendDelayNow,
      words.settingsSendDelaySeconds(1),
      words.settingsSendDelaySeconds(2),
      words.settingsSendDelaySeconds(3),
    ]) {
      expect(
        find.descendant(of: choice, matching: find.text(label)),
        findsOneWidget,
        reason: label,
      );
    }
    expect(opened.window.layout.sendDelay, const Duration(seconds: 3));

    await tester.tap(
      find.descendant(
        of: choice,
        matching: find.text(words.settingsSendDelayNow),
      ),
    );
    await tester.pumpAndSettle();
    expect(opened.window.layout.sendDelay, Duration.zero);

    await tester.tap(
      find.descendant(
        of: choice,
        matching: find.text(words.settingsSendDelaySeconds(2)),
      ),
    );
    await tester.pumpAndSettle();
    expect(opened.window.layout.sendDelay, const Duration(seconds: 2));
  });

  /// Task 355: on from the start, the switch turns it off and on again in
  /// the window's layout.
  testWidgets('the Action log is on, and its switch turns it off', (
    tester,
  ) async {
    final opened = await openSettings(tester);
    final choice = find.byKey(const Key('setting-action-log'));
    await reveal(tester, choice);
    expect(find.text(words.settingsActionLogTitle), findsOneWidget);
    expect(tester.widget<DesktopSwitch>(choice).value, isTrue);
    for (final on in [false, true]) {
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(opened.window.layout.actionLog, on);
      expect(tester.widget<DesktopSwitch>(choice).value, on);
    }
  });

  CompactBlockChoice chartRow(WindowController window, String id) =>
      window.layout.chartRows.singleWhere((row) => row.id == id);

  testWidgets('switching a configured chart row keeps both its charts', (
    tester,
  ) async {
    final opened = await openSettings(
      tester,
      layout: WindowLayout.initial.withChartRows([
        const CompactBlockChoice(
          id: 'charts4',
          shown: false,
          charts: CompactChartChoice(left: 'memory', right: 'memory'),
        ),
      ]),
    );
    final line = find.byKey(const Key('chart-row-charts4'));
    await reveal(tester, line);

    await tester.tap(find.descendant(of: line, matching: find.byType(Switch)));
    await tester.pumpAndSettle();

    final changed = chartRow(opened.window, 'charts4');
    expect(changed.shown, isTrue);
    expect(
      changed.charts,
      const CompactChartChoice(left: 'memory', right: 'memory'),
    );
  });

  testWidgets('each chart row has two choices and none changes only its '
      'slot', (tester) async {
    final opened = await openSettings(tester);
    final dropdown = find.byKey(const Key('chart-choice-charts1-left'));
    await reveal(tester, dropdown);

    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(words.compactChartNone).last);
    await tester.pumpAndSettle();

    expect(
      chartRow(opened.window, 'charts1').charts,
      const CompactChartChoice(right: 'memory'),
    );
    expect(
      chartRow(opened.window, 'charts2').charts,
      const CompactChartChoice(left: 'network', right: 'swap'),
    );
  });

  testWidgets('a chart row switched off can be configured without switching '
      'it on', (tester) async {
    final opened = await openSettings(tester);
    final dropdown = find.byKey(const Key('chart-choice-charts4-left'));
    await reveal(tester, dropdown);

    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Processor').last);
    await tester.pumpAndSettle();

    final changed = chartRow(opened.window, 'charts4');
    expect(changed.shown, isFalse);
    expect(changed.charts, const CompactChartChoice(left: 'processor'));
  });

  testWidgets('the arrows move a chart row with both its charts', (
    tester,
  ) async {
    final opened = await openSettings(tester);
    await reveal(tester, find.byKey(const Key('chart-row-charts1')));
    expect(button(tester, 'chart-row-charts1-up').onPressed, isNull);

    await tester.tap(press('chart-row-charts1-down'));
    await tester.pumpAndSettle();

    final rows = opened.window.layout.chartRows;
    expect(rows[1].id, 'charts1');
    expect(
      rows[1].charts,
      const CompactChartChoice(left: 'processor', right: 'memory'),
    );
  });

  /// The default layout puts the lid's chart left of the third row and the
  /// network's left of the second: on the Mac both are offered and named.
  testWidgets('on the Mac the chart choices offer the lid and the network', (
    tester,
  ) async {
    await openSettings(tester);
    final dropdown = find.byKey(const Key('chart-choice-charts3-left'));
    await reveal(tester, dropdown);

    expect(
      find.descendant(of: dropdown, matching: find.text('Lid and screen')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('chart-choice-charts2-left')),
        matching: find.text('Network'),
      ),
      findsOneWidget,
    );
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    expect(find.text('Lid and screen'), findsWidgets);
    expect(find.text('Network'), findsWidgets);
  });

  /// Task 421: on Linux the window draws no lid's chart, so the choices
  /// offer none; the layout keeps it, and a row that names it reads as none,
  /// without the error of a value no item carries. Task 433: the network's
  /// chart is drawn there, so it is offered and named.
  testWidgets('on Linux the chart choices offer the network but no lid, and '
      'the lid of the default layout reads as none there', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    final opened = await openSettings(tester);
    final dropdown = find.byKey(const Key('chart-choice-charts3-left'));
    await reveal(tester, dropdown);

    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: dropdown,
        matching: find.text(words.compactChartNone),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('chart-choice-charts2-left')),
        matching: find.text('Network'),
      ),
      findsOneWidget,
    );
    expect(find.text('Lid and screen'), findsNothing);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    expect(find.text('Lid and screen'), findsNothing);
    expect(find.text('Network'), findsWidgets);
    expect(find.text('Heat'), findsWidgets);
    expect(
      chartRow(opened.window, 'charts3').charts,
      const CompactChartChoice(left: 'lid', right: 'thermal'),
    );
  });

  testWidgets('the chart choices fit a narrow window in Russian', (
    tester,
  ) async {
    await openSettings(
      tester,
      size: const Size(620, 900),
      settings: settingsJson(language: 'ru'),
    );
    final left = find.byKey(const Key('chart-choice-charts3-left'));
    final right = find.byKey(const Key('chart-choice-charts3-right'));
    await reveal(tester, left);

    expect(tester.takeException(), isNull);
    expect(tester.getRect(left).right, lessThan(tester.getRect(right).left));
    expect(tester.getRect(left).width, greaterThan(50));
    expect(tester.getRect(right).right, lessThan(620));
  });
}
