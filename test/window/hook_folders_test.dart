import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/ipc/helper_client.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/panel_app.dart';
import '../support/snapshot_fixtures.dart';

/// A folder of settings of its own, `CLAUDE_CONFIG_DIR` or `CODEX_HOME`, on
/// the screen: the row among the alerts and the line in Settings (task 590).
void main() {
  const work = '/opt/work/claude-home';
  const mac = TargetPlatformVariant({TargetPlatform.macOS});

  Map<String, Object?> hook(String state, {String? folder}) => {
    'vendor': 'claude',
    'state': state,
    'config_path': '${folder ?? '/Users/owner/.claude'}/settings.json',
    'mcp': 'installed',
    'folder': ?folder,
    'told': true,
  };

  Future<(AppController, FakeHelper)> open(
    WidgetTester tester,
    Widget Function(AppController controller) app, {
    String state = 'absent',
    String? linkedTo,
  }) async {
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null)
      ..reply('postNotification', null);
    final helper = FakeHelper()
      ..reply('settle_hook_folder', const <String, Object?>{})
      ..reply('install_hook', const <String, Object?>{})
      ..reply('remove_hook', const <String, Object?>{})
      ..reply('describe_hooks', {
        'hooks': [hook('ready')],
        'folders': [
          {
            ...hook(state, folder: work),
            'linked_to': ?linkedTo,
            if (state == 'needsRepair') 'reasons': ['hooksNotTrusted'],
          },
        ],
      });
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    return (controller, helper);
  }

  Widget panel(AppController controller) =>
      PanelApp(controller: controller, withCentre: true);

  Future<Finder> settingsLine(
    WidgetTester tester,
    AppController controller,
  ) async {
    controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();
    final line = find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey(value: ('hook-folder', _, work)) => true,
        _ => false,
      },
    );
    await Scrollable.ensureVisible(
      tester.element(find.byWidget(tester.widget(line))),
    );
    await tester.pumpAndSettle();
    return line;
  }

  testWidgets('the row says the folder, and its card what is missed', (
    tester,
  ) async {
    await open(tester, panel);
    final row = find.text('No hooks: $work');
    expect(row, findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(row));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(
      find.textContaining('runs with settings of its own in $work'),
      findsOneWidget,
    );
  }, variant: mac);

  testWidgets('its × takes the row away and says so to the helper', (
    tester,
  ) async {
    final (_, helper) = await open(tester, panel);
    helper.reply('describe_hooks', {
      'hooks': [hook('ready')],
      'folders': [
        {...hook('absent', folder: work), 'declined': true},
      ],
    });
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('No hooks: $work')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hook-folder-decline-$work')));
    await tester.pumpAndSettle();

    expect(find.text('No hooks: $work'), findsNothing);
    expect(
      helper.requests.lastWhere((r) => r.type == 'settle_hook_folder').payload,
      {'vendor': 'claude', 'folder': work, 'as': 'declined'},
    );
  }, variant: mac);

  testWidgets('hooks in place leave no row', (tester) async {
    await open(tester, panel, state: 'ready');
    expect(find.text('No hooks: $work'), findsNothing);
  }, variant: mac);

  // Codex's hooks.json there may be a link to another folder's file, which
  // the helper reads and does not write (review of task 590).
  for (final (state, said) in [
    ('absent', 'Not installed'),
    ('ready', 'Installed'),
    ('needsRepair', 'Installed, but'),
  ]) {
    testWidgets('hooks behind a link have no press, $state', (tester) async {
      final (controller, _) = await open(
        tester,
        (controller) => CentreApp(controller: controller),
        state: state,
        linkedTo: '/opt/other/hooks.json',
      );
      expect(controller.hookFoldersOffered, isEmpty);
      expect(controller.hooksAwaitingRepair, isEmpty);
      final line = await settingsLine(tester, controller);
      Finder within(Finder what) => find.descendant(of: line, matching: what);
      expect(within(find.textContaining(said)), findsOneWidget);
      expect(
        within(find.textContaining('a link to /opt/other/hooks.json')),
        findsOneWidget,
      );
      expect(
        within(find.byWidgetPredicate((widget) => widget is ButtonStyleButton)),
        findsNothing,
      );
    }, variant: mac);
  }

  for (final (state, button, route) in [
    ('absent', 'Install', 'install_hook'),
    ('ready', 'Remove', 'remove_hook'),
  ]) {
    testWidgets('its line in Settings has $button, for it alone', (
      tester,
    ) async {
      final (controller, helper) = await open(
        tester,
        (controller) => CentreApp(controller: controller),
        state: state,
      );
      final line = await settingsLine(tester, controller);
      await tester.tap(find.descendant(of: line, matching: find.text(button)));
      await tester.pumpAndSettle();

      expect(helper.requests.lastWhere((r) => r.type == route).payload, {
        'vendor': 'claude',
        'folder': work,
      });
    }, variant: mac);
  }
}
