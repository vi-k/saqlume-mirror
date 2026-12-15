import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/window/centre.dart' show pageFilesKey;
import 'package:saqlume/window/window_layout.dart';

import '../support/action_log_heard.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// What the window writes into the journal of the owner's actions (task
/// 356), as they are made in the whole window. [actionsHeard] looks at every
/// line for words that are none of the app's.
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  /// [said] without the moments and, but for [scene], what the centre showed.
  List<Map<String, Object?>> plain(
    List<Map<String, Object?>> said, {
    bool scene = false,
  }) => [
    for (final line in said)
      {
        for (final MapEntry(:key, :value) in line.entries)
          if (key != 'timestamp' && (scene || !key.startsWith('centre')))
            key: value,
      },
  ];

  Future<void> settle(WidgetTester tester) async {
    for (var turn = 0; turn < 5; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('what the app does by itself is none of it: the window coming '
      'up on what it showed last, the snapshots, its end', (tester) async {
    final said = actionsHeard();
    final tab = pageFilesKey(DashboardSection.settings);
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial
          .showing(DashboardSection.settings)
          .withFileOpened(tab, '/nowhere/secret plan.md'),
      snapshot: snapshotJson(),
    );
    helper.publish(snapshotJson(agents: [agentSessionJson(id: 'p1')]));
    await tester.pumpAndSettle();
    expect(opened.controller.section, DashboardSection.settings);
    await tester.pumpWidget(const SizedBox());
    expect(said, isEmpty);
  });

  testWidgets('a new terminal, a page and a round of ⌃Tab: a line each, the '
      'round one however many presses it took', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final said = actionsHeard();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    for (var opening = 0; opening < 3; opening++) {
      await hostSays(tester, 'newTerminal', {});
    }
    await settle(tester);
    final [first, _, third] = terminals.shellTerminals;
    expect(opened.controller.centreTerminal, third.id);
    expect(plain(said), [
      for (var opening = 0; opening < 3; opening++)
        {'event': 'terminal_new', 'by': 'menu'},
    ]);

    said.clear();
    await _controlTab(tester, presses: 2);
    expect(opened.controller.centreTerminal, first.id);
    expect(plain(said, scene: true), [
      {
        'event': 'centre_switch',
        'by': 'key',
        'what': 'terminal',
        'row_id': first.id,
        'centre': 'terminal',
        'centre_row': third.id,
      },
    ]);

    said.clear();
    // All the way round, Overview among the stops: where it began, and so
    // none.
    await _controlTab(tester, presses: 4);
    expect(opened.controller.centreTerminal, first.id);
    expect(said, isEmpty);
    await terminals.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a button of the edge is one press, with what the centre shows '
      'under it; the same from the menu says so', (tester) async {
    final said = actionsHeard();
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(DashboardSection.overview),
      snapshot: snapshotJson(),
    );
    await tester.tap(find.byKey(const Key('tab-health')));
    await tester.pumpAndSettle();
    await hostSays(tester, 'toggleTab', {'tab': 'health'});
    await hostSays(tester, 'toggleTab', {'tab': 'a tab of another build'});
    expect(plain(said, scene: true), [
      {
        'event': 'panel_tab_press',
        'what': 'health',
        'on': false,
        'centre': 'overview',
      },
      {
        'event': 'panel_tab_press',
        'by': 'menu',
        'what': 'health',
        'on': true,
        'centre': 'overview',
      },
    ]);
  });

  testWidgets('what the owner does to the window itself, and the items of '
      'the menu the host answers', (tester) async {
    final said = actionsHeard();
    await openWindow(tester, helper, snapshot: snapshotJson());
    for (final state in ['minimized', 'restored', 'fullScreen', 'secret']) {
      await hostSays(tester, 'windowState', {'state': state});
    }
    await hostSays(tester, 'menuPress', {'item': 'saveLog'});
    await hostSays(tester, 'menuPress', {'item': 'secret'});
    expect(plain(said), [
      {'event': 'window_state', 'what': 'minimized'},
      {'event': 'window_state', 'what': 'restored'},
      {'event': 'window_state', 'what': 'full_screen'},
      {'event': 'menu_press', 'by': 'menu', 'what': 'save_log'},
    ]);
  });

  testWidgets('what is typed into a terminal is none of it, not even that it '
      'was', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final said = actionsHeard();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    await hostSays(tester, 'newTerminal', {});
    await settle(tester);
    said.clear();
    for (final key in [
      LogicalKeyboardKey.keyA,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.escape,
      LogicalKeyboardKey.tab,
    ]) {
      await tester.sendKeyEvent(key, platform: 'macos');
    }
    await settle(tester);
    expect(said, isEmpty);
    await opened.consoles.conductor.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a session pressed is told by its ids, with no name of it', (
    tester,
  ) async {
    const row = 'process-claude-501-60-100';
    const conversation = '7bf3895b-e015-4724-af20-a6c2b541054f';
    final said = actionsHeard();
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        agents: [
          {
            ...agentSessionJson(id: row, vendor: 'claude', tty: '/dev/ttys009'),
            'name': 'secret name',
            'conversation_id': conversation,
          },
        ],
      ),
    );
    await tester.tap(find.text('secret name').first);
    await tester.pump(const Duration(seconds: 1));
    expect(plain(said), [
      {
        'event': 'session_open',
        'agent': 'claude',
        'session_id': conversation,
        'row_id': row,
      },
    ]);
  });
}

/// Control held, Tab pressed [presses] times, Control let go.
Future<void> _controlTab(WidgetTester tester, {required int presses}) async {
  await tester.sendKeyDownEvent(
    LogicalKeyboardKey.controlLeft,
    platform: 'macos',
  );
  for (var press = 0; press < presses; press++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab, platform: 'macos');
  }
  await tester.sendKeyUpEvent(
    LogicalKeyboardKey.controlLeft,
    platform: 'macos',
  );
  await tester.pump(const Duration(milliseconds: 500));
}
