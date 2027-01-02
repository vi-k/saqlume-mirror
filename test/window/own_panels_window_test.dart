import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/block_menu.dart';
import 'package:saqlume/window/own_panel.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/action_log_heard.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

const _processes = CompactBlockKind.processes;
const _charts = CompactBlockKind.charts;

/// The panels of the owner's own in the window (task 663): the column, its menu,
/// the dialogs and «View → Panels».
void main() {
  final words = lookupAppLocalizations(const Locale('en'));
  late FakeHelper helper;
  late FakeNativeHost host;

  setUp(() {
    helper = FakeHelper()..reply('set_panel_fold', {});
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Finder button(SidePanel panel) => find.byKey(Key('tab-${panel.id}'));
  Finder here(SidePanel panel) => find.byKey(Key('rail-menu-here-${panel.id}'));
  Finder everywhere(SidePanel panel) =>
      find.byKey(Key('rail-menu-everywhere-${panel.id}'));
  final title = find.byKey(const Key('panel-title'));
  final more = find.descendant(
    of: find.byKey(const Key('window-right')),
    matching: find.byKey(const Key('panel-menu')),
  );

  Future<void> settle(WidgetTester tester) => tester.pumpAndSettle();

  Future<void> press(WidgetTester tester, Finder what) async {
    await tester.tap(what, kind: PointerDeviceKind.mouse);
    await settle(tester);
  }

  Future<void> rightClick(WidgetTester tester, Finder what) async {
    await tester.tap(
      what,
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
  }

  bool enabled(WidgetTester tester, Finder item) =>
      tester.widget<MenuItemButton>(item).enabled;

  /// A panel called [name] made by the window's controller, and its key.
  OwnPanel make(WindowController window, String name) {
    window.makePanel(PanelLook(name: name, sign: PanelSign.flag));
    return window.layout.own.keys.last;
  }

  testWidgets('a panel is made from the menu of the column, opened empty, and '
      'takes a block', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    final heard = actionsHeard();
    await rightClick(tester, button(PanelTab.source));
    expect(here(PanelTab.health), findsOneWidget);
    expect(find.byKey(const Key('rail-menu-change')), findsNothing);
    final column = tester.getRect(button(PanelTab.health)).left;
    expect(
      tester.getRect(here(PanelTab.health)).right,
      lessThanOrEqualTo(column),
    );

    await press(tester, find.byKey(const Key('rail-menu-new')));
    final done = find.byKey(const Key('panel-dialog-done'));
    final name = find.byKey(const Key('panel-dialog-name'));
    bool ready() => tester.widget<FilledButton>(done).enabled;
    expect(ready(), isFalse);
    await tester.enterText(name, ' source control ');
    await tester.pump();
    expect(ready(), isFalse);
    expect(
      find.text(words.panelNameTaken(words.tabSourceControl)),
      findsOneWidget,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(done, findsOneWidget, reason: 'Enter on a name that is taken');
    await tester.enterText(name, '  Monitoring ');
    await press(tester, find.byKey(const Key('panel-sign-rocket')));
    // With no project in the centre there is nothing to choose.
    expect(find.byKey(const Key('panel-dialog-seen')), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);

    final panel = opened.window.layout.own.keys.single;
    expect(
      opened.window.layout.own[panel],
      PanelLook(name: 'Monitoring', sign: PanelSign.rocket),
    );
    expect(opened.window.layout.memoryHere.tab, panel);
    expect(button(panel), findsOneWidget);
    expect(
      find.descendant(of: title, matching: find.text('Monitoring')),
      findsOneWidget,
    );
    expect(find.text(words.panelNoBlocks), findsOneWidget);
    expect(heard.where((each) => '$each'.contains('Monitoring')), isEmpty);

    await press(tester, more);
    await press(tester, find.byKey(const Key('panel-menu-health')));
    await press(tester, find.byKey(const Key('panel-menu-block-processes')));
    expect(opened.window.layout.blocksOf(panel), [_processes]);
    expect(find.text(words.panelNoBlocks), findsNothing);
  });

  testWidgets('a panel is changed and deleted from its menu and its button', (
    tester,
  ) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    final window = opened.window;
    final panel = make(window, 'One');
    await settle(tester);

    await rightClick(tester, button(panel));
    await press(tester, find.byKey(const Key('rail-menu-change')));
    await tester.enterText(find.byKey(const Key('panel-dialog-name')), 'Two');
    await press(tester, find.byKey(const Key('panel-dialog-done')));
    expect(window.layout.own[panel]!.name, 'Two');
    expect(window.layout.own[panel]!.sign, PanelSign.flag);

    window
      ..carryBlock(_processes, from: PanelTab.health, to: panel)
      ..setBlockOn(panel, _charts, on: true);
    await settle(tester);
    await press(tester, more);
    await press(tester, find.byKey(const Key('panel-menu-delete')));
    expect(find.text(words.panelDeleteTitle('Two')), findsOneWidget);
    // The charts stand on Health too, and nothing is said of them.
    expect(
      find.text(
        words.panelDeleteBack(
          words.panelDeleteBlock('Processes', words.tabHealth),
        ),
      ),
      findsOneWidget,
    );
    await press(tester, find.text(words.stopCancel));
    expect(window.layout.own, hasLength(1));

    await rightClick(tester, button(panel));
    await press(tester, find.byKey(const Key('rail-menu-delete')));
    await press(tester, find.byKey(const Key('panel-delete')));
    expect(window.layout.own, isEmpty);
    expect(button(panel), findsNothing);
    expect(window.layout.standsOn(_processes, PanelTab.health), isTrue);

    // An empty one goes at once.
    final empty = make(window, 'Three');
    await settle(tester);
    await press(tester, more);
    await press(tester, find.byKey(const Key('panel-menu-delete')));
    expect(find.byKey(const Key('panel-delete')), findsNothing);
    expect(button(empty), findsNothing);
  });

  testWidgets('a tick hides a button and brings it back, here and everywhere, '
      'the last one never', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    WindowLayout layout() => opened.window.layout;
    await rightClick(tester, button(PanelTab.health));
    await press(tester, here(PanelTab.queues));
    expect(button(PanelTab.queues), findsNothing);
    expect(here(PanelTab.queues), findsOneWidget, reason: 'the menu stays');
    await press(tester, here(PanelTab.queues));
    expect(button(PanelTab.queues), findsOneWidget);

    for (final tab in PanelTab.values) {
      if (tab == PanelTab.health || !tab.holdsBlocks) continue;
      await press(tester, here(tab));
    }
    expect(layout().panelsHere, [PanelTab.health]);
    expect(enabled(tester, here(PanelTab.health)), isFalse);
    await press(tester, find.byKey(const Key('rail-menu-everywhere')));
    expect(enabled(tester, everywhere(PanelTab.health)), isFalse);
    await press(tester, everywhere(PanelTab.source));
    expect(layout().scopeOf(PanelTab.source), PanelScope.all);
    expect(button(PanelTab.source), findsOneWidget);
    // Health is no longer the last one, and the menus of Flutter close a submenu
    // as an item beside it wakes.
    expect(everywhere(PanelTab.source), findsNothing);
    await press(tester, find.byKey(const Key('rail-menu-everywhere')));
    await press(tester, everywhere(PanelTab.source));
    expect(layout().scopeOf(PanelTab.source).isNowhere, isTrue);
    expect(button(PanelTab.source), findsNothing);
  });

  testWidgets('a button is carried over and under others, and a press still '
      'opens its panel', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    List<SidePanel> order() => opened.window.layout.panelsHere;
    final mark = find.byKey(const Key('tab-move-mark'));
    Future<void> carry(SidePanel panel, double by) async {
      final mouse = await tester.startGesture(
        tester.getCenter(button(panel)),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 4; i++) {
        await mouse.moveBy(Offset(0, by / 4));
        await tester.pump();
      }
      expect(mark, findsOneWidget);
      await mouse.up();
      await settle(tester);
      expect(mark, findsNothing);
    }

    final step =
        tester.getCenter(button(PanelTab.explorer)).dy -
        tester.getCenter(button(PanelTab.health)).dy;
    final was = order();
    await carry(was[0], 2.25 * step);
    expect(order(), [was[1], was[2], was[0], ...was.skip(3)]);
    await carry(was[0], -2.25 * step);
    expect(order(), was);

    final shown = opened.window.layout.memoryHere.tab;
    final mouse = await tester.startGesture(
      tester.getCenter(button(was[3])),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(1, 2));
    await tester.pump();
    await mouse.up();
    await settle(tester);
    expect(shown, isNot(was[3]));
    expect(opened.window.layout.memoryHere.tab, was[3]);
    expect(order(), was);

    // Let go far from the column, or brought back, it stays.
    for (final away in [const Offset(-400, 90), const Offset(0, 90)]) {
      final held = await tester.startGesture(
        tester.getCenter(button(was[0])),
        kind: PointerDeviceKind.mouse,
      );
      await held.moveBy(const Offset(0, 90));
      await tester.pump();
      await held.moveBy(away - const Offset(0, 90));
      if (away.dx == 0) await held.moveBy(const Offset(0, -90));
      await tester.pump();
      expect(mark, findsNothing);
      await held.up();
      await settle(tester);
      expect(order(), was);
    }
  });

  testWidgets('a low window scrolls the column to the panel that opens, and a '
      'block\'s card keeps what is under the panels', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: const Size(1200, 320),
      snapshot: snapshotJson(),
    );
    final panels = [
      for (var at = 0; at < 20; at++) make(opened.window, 'Panel $at'),
    ];
    await settle(tester);
    expect(tester.takeException(), isNull);
    final window = Offset.zero & const Size(1200, 320);
    bool seen(SidePanel panel) =>
        window.contains(tester.getCenter(button(panel)));
    expect(seen(panels.last), isTrue);
    expect(seen(PanelTab.health), isFalse);
    opened.window.openTab(PanelTab.health);
    await settle(tester);
    expect(seen(PanelTab.health), isTrue);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('block-carry-processes'))),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(BlockHoverCard));
    final off = tester.getRect(
      find.byKey(const Key('block-menu-processes-off')),
    );
    expect(card.bottom, lessThanOrEqualTo(320));
    expect(off.bottom, lessThanOrEqualTo(card.bottom));
    final last = find.byKey(Key('block-menu-processes-to-${panels.last.id}'));
    await tester.ensureVisible(last);
    await settle(tester);
    await press(tester, last);
    expect(opened.window.layout.blocksOf(panels.last), contains(_processes));
  });

  testWidgets('«View → Panels» is told the column, and opens one of them', (
    tester,
  ) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    List<List<Object?>> told() => [
      for (final call in host.calls)
        if (call.method == 'setMenuPanels')
          [
            for (final panel in (call.arguments as Map)['panels'] as List)
              (panel as Map)['title'] ?? panel['id'],
          ],
    ];
    final tabs = [for (final tab in PanelTab.values) tab.name];
    expect(told(), [tabs]);
    final window = opened.window;
    final panel = make(window, 'Mine');
    await settle(tester);
    expect(told().last, [...tabs.take(6), 'Mine', 'changes']);
    window.openTab(PanelTab.health);
    await settle(tester);
    expect(told(), hasLength(2), reason: 'an open panel is none of its words');

    await hostSays(tester, 'toggleTab', {'tab': panel.id});
    await settle(tester);
    expect(window.layout.memoryHere, (tab: panel, folded: false));

    // A tab of the app hidden here stays in the menu, which brings it back.
    window
      ..setPanelShown(panel, shown: false)
      ..setPanelShown(PanelTab.tracker, shown: false);
    await settle(tester);
    expect(told().last, tabs);
    final before = window.layout;
    await hostSays(tester, 'toggleTab', {'tab': panel.id});
    await hostSays(tester, 'toggleTab', {'tab': 'own:ffffffff'});
    await hostSays(tester, 'toggleTab', {'tab': 'nobody'});
    expect(window.layout, same(before));
    await hostSays(tester, 'toggleTab', {'tab': 'tracker'});
    await settle(tester);
    expect(window.layout.memoryHere, (tab: PanelTab.tracker, folded: false));
    expect(button(PanelTab.tracker), findsOneWidget);
  });
}
