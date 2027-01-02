import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/agents/desk/consent.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/shortcut.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/linux_banners.dart';
import 'package:saqlume/core/platform/linux_host.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/core/platform/window_memory_file.dart';
import 'package:saqlume/window/linux_menu_bar.dart';
import 'package:saqlume/window/menu_model.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/action_log_heard.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// Plasma's notification server, numbering the banners from 41.
class _Server implements BannerServer {
  int _next = 40;

  /// The banners on the screen now, by number: their titles.
  final up = <int, String>{};

  @override
  Future<int> notify({
    required int replaces,
    required String title,
    required String body,
    required List<String> actions,
    required bool quiet,
    required bool stays,
  }) async {
    final number = replaces > 0 ? replaces : ++_next;
    up[number] = title;
    return number;
  }

  @override
  Future<void> close(int number) async => up.remove(number);

  @override
  Future<String?> owner() async => ':1.20';
}

/// The window on Linux (task 111): its own menu bar and its keys (design
/// §4), and the console it names as the owner's (§5).
void main() {
  const view = ViewMenuLabels(
    overview: 'Overview',
    alerts: 'Alerts',
    health: 'Health',
    preferences: 'Settings…',
    file: 'File',
    newSession: 'New Session…',
    newSessionInFolder: 'New Session in Folder',
    terminal: 'Terminal',
    history: 'Conversation',
    newTerminal: 'New Terminal',
    animation: 'Animation',
    signs: 'Signs',
    robots: 'Robots',
    cups: 'Cups',
    openInEditor: 'Open in Code Editor',
    revealInFinder: 'Show in File Manager',
    explorer: 'Explorer',
    source: 'Source Control',
    tracker: 'Tracker',
    routines: 'Routines',
    queues: 'Queues',
    changesTab: 'Changes',
    panels: 'Panels',
    tools: 'Tools',
    agentVersions: 'Versions…',
    removeTracker: 'Delete the Tracker',
    saveLog: 'Save Log…',
    revealLog: 'Show Log in File Manager',
    logNotSaved: 'The log was not saved',
  );
  const bar = MenuBarWords(
    about: 'About saqlume',
    services: 'Services',
    hide: 'Hide',
    hideOthers: 'Hide Others',
    showAll: 'Show All',
    edit: 'Edit',
    undo: 'Undo',
    redo: 'Redo',
    cut: 'Cut',
    copy: 'Copy',
    paste: 'Paste',
    selectAll: 'Select All',
    findMenu: 'Find',
    find: 'Find…',
    findNext: 'Find Next',
    findPrevious: 'Find Previous',
    view: 'View',
    window: 'Window',
    close: 'Close',
    minimize: 'Minimize',
    zoom: 'Zoom',
    bringAllToFront: 'Bring All to Front',
    help: 'Help',
  );

  HostMenuState told() =>
      HostMenuState()..setWords(quit: 'Quit saqlume', view: view, bar: bar);

  MenuNode item(List<MenuNode> nodes, String label) {
    for (final node in nodes) {
      if (node.label == label) return node;
      final found = node.children.where((child) => child.label == label);
      if (found.isNotEmpty) return found.first;
      for (final child in node.children) {
        final deeper = child.children.where((c) => c.label == label);
        if (deeper.isNotEmpty) return deeper.first;
      }
    }
    throw StateError('no $label');
  }

  group('the model', () {
    setUp(() => debugKeysSystem = PlacesSystem.linux);
    tearDown(() => debugKeysSystem = null);

    test('nothing until the words are told; the bar in the Mac\'s order', () {
      expect(linuxMenus(HostMenuState(), const WindowValues()), isEmpty);
      expect(
        linuxMenus(told(), const WindowValues()).map((menu) => menu.label),
        ['File', 'Edit', 'View', 'Tools', 'Help'],
      );
    });

    test('items follow what the window told', () {
      final state = told();
      var menus = linuxMenus(state, const WindowValues());
      expect(item(menus, 'Open in Code Editor').enabled, isFalse);
      expect(item(menus, 'Terminal').enabled, isFalse);
      expect(item(menus, 'New Session in Folder').enabled, isFalse);
      expect(item(menus, 'Delete the Tracker').enabled, isFalse);
      expect(item(menus, 'Versions…').enabled, isFalse);
      expect(item(menus, 'Robots').checked, isTrue);
      expect(
        linuxMenus(state, const WindowValues())
            .firstWhere((menu) => menu.label == 'View')
            .children
            .map((node) => node.label),
        isNot(contains('Animation')),
        reason:
            'the signs stand still on Linux too, and the Mac hides the '
            'item: the owner\'s word of 2026-11-21 «убери из меню»',
      );
      expect(item(menus, 'Changes').enabled, isFalse);

      state
        ..setChanges(true)
        ..setFolder(editor: true, finder: false)
        ..setTerminal(true)
        ..setRecent([(path: '/home/a/p', title: 'p')])
        ..setTracker('Delete the Tracker of p')
        ..setSignStyle(SignStyle.cups);
      menus = linuxMenus(
        state,
        const WindowValues(),
        versionsScript: '/opt/s/data/v.sh',
      );
      expect(item(menus, 'Open in Code Editor').enabled, isTrue);
      expect(item(menus, 'Show in File Manager').enabled, isFalse);
      expect(item(menus, 'Terminal').enabled, isTrue);
      expect(item(menus, 'Changes').enabled, isTrue);
      expect(
        item(menus, 'Changes').command,
        const MenuCommand('toggleTab', {'tab': 'changes'}),
      );
      expect(
        item(menus, 'p').command,
        const MenuCommand('newSession', {'folder': '/home/a/p'}),
      );
      expect(
        item(menus, 'Delete the Tracker of p').command,
        const MenuCommand('removeTracker'),
      );
      expect(
        item(menus, 'Versions…').command,
        const MenuCommand('agentVersions', {'script': '/opt/s/data/v.sh'}),
      );
      expect(item(menus, 'Cups').checked, isTrue);
      expect(item(menus, 'Robots').checked, isFalse);
      expect(item(menus, 'Panels').children.map((tab) => tab.command), [
        for (final tab in PanelTab.values)
          MenuCommand('toggleTab', {'tab': tab.name}),
      ]);
    });

    test('«Panels» are those of the column, in its order (task 663)', () {
      final state = told()
        ..setPanels(const [
          (id: 'tracker', title: null, symbol: null),
          (id: 'own:00000001', title: 'Mine', symbol: 'flag'),
          (id: 'health', title: null, symbol: null),
          (id: 'changes', title: null, symbol: null),
        ]);
      final panels = item(
        linuxMenus(state, const WindowValues()),
        'Panels',
      ).children;
      expect(panels.map((each) => each.label), [
        'Tracker',
        'Mine',
        'Health',
        'Changes',
      ]);
      expect(panels[1].key, isNull);
      expect(panels[0].key, isNotNull);
      expect(
        panels[1].command,
        const MenuCommand('toggleTab', {'tab': 'own:00000001'}),
      );
      expect(panels.last.enabled, isFalse);
    });

    /// A key event as the keyboard says it, the modifiers held around it.
    Future<MenuCommand?> pressed(
      WidgetTester tester,
      List<MenuNode> menus,
      PhysicalKeyboardKey physical,
      LogicalKeyboardKey logical, {
      bool control = true,
      bool shift = true,
      bool alt = false,
    }) async {
      final held = [
        if (control) LogicalKeyboardKey.controlLeft,
        if (shift) LogicalKeyboardKey.shiftLeft,
        if (alt) LogicalKeyboardKey.altLeft,
      ];
      for (final key in held) {
        await tester.sendKeyDownEvent(key, platform: 'linux');
      }
      final found = menuCommandFor(
        menus,
        KeyDownEvent(
          physicalKey: physical,
          logicalKey: logical,
          timeStamp: Duration.zero,
        ),
        HardwareKeyboard.instance,
      );
      for (final key in held.reversed) {
        await tester.sendKeyUpEvent(key, platform: 'linux');
      }
      return found;
    }

    testWidgets('the shortcuts are those of the settings file, and none it '
        'refuses is left off its list (task 564)', (tester) async {
      final state = told()..setTerminal(true);
      final values = WindowValues.fromJson({
        'keys.new_session': 'ctrl+shift+t',
        'keys.new_terminal': 'ctrl+shift+n',
        'keys.terminal': '',
        'keys.tab_queues': 'ctrl+alt+shift+0',
      })!;
      final menus = linuxMenus(state, values);
      Future<MenuCommand?> key(
        PhysicalKeyboardKey physical, {
        bool alt = false,
      }) =>
          pressed(tester, menus, physical, LogicalKeyboardKey.abort, alt: alt);
      expect(
        await key(PhysicalKeyboardKey.keyT),
        const MenuCommand('newSession'),
      );
      expect(
        await key(PhysicalKeyboardKey.keyN),
        const MenuCommand('newTerminal'),
      );
      expect(await key(PhysicalKeyboardKey.keyJ), isNull);
      expect(await key(PhysicalKeyboardKey.f6), isNull);
      expect(
        await key(PhysicalKeyboardKey.digit0, alt: true),
        const MenuCommand('toggleTab', {'tab': 'queues'}),
      );

      // What else the bar is on, the owner cannot give away.
      final taken = [
        for (final text
            in ((jsonDecode(
                      File('protocol/fixtures/shortcuts.json')
                          .readAsStringSync(),
                    ) as Map)['linux']
                    as Map)['taken']
                as List)
          Shortcut.parse(text as String)!.activator,
      ];
      bool holds(SingleActivator one, SingleActivator other) =>
          one.trigger == other.trigger &&
          one.control == other.control &&
          one.shift == other.shift &&
          one.alt == other.alt;
      final own = [
        for (final action in WindowAction.values)
          const WindowValues().keys(action)!.activator,
      ];
      void walk(List<MenuNode> nodes) {
        for (final node in nodes) {
          walk(node.children);
          final keys = node.key?.activator;
          if (keys == null || !keys.control || !keys.shift) continue;
          if (keys.trigger == LogicalKeyboardKey.comma) continue;
          if (own.any((one) => holds(one, keys))) continue;
          expect(
            taken.any((one) => holds(one, keys)),
            isTrue,
            reason: '${node.label} is not on the list',
          );
        }
      }

      walk(linuxMenus(state, const WindowValues()));
    });

    testWidgets('a key is the item\'s by its place on the keyboard, with '
        'exactly its modifiers', (tester) async {
      final state = told()..setTerminal(true);
      final menus = linuxMenus(state, const WindowValues());
      expect(
        await pressed(
          tester,
          menus,
          PhysicalKeyboardKey.digit1,
          LogicalKeyboardKey.exclamation,
        ),
        const MenuCommand('openSection', {
          'section': 'overview',
          'by': 'viewMenu',
        }),
        reason: 'Control-Shift-1 types «!»',
      );
      expect(
        await pressed(
          tester,
          menus,
          PhysicalKeyboardKey.keyT,
          LogicalKeyboardKey.keyT,
        ),
        const MenuCommand('newTerminal'),
      );
      expect(
        await pressed(
          tester,
          menus,
          PhysicalKeyboardKey.f4,
          LogicalKeyboardKey.f4,
        ),
        const MenuCommand('toggleTab', {'tab': 'tracker'}),
        reason: 'the panel\'s tabs are Control-Shift with an F key',
      );
      expect(
        await pressed(
          tester,
          menus,
          PhysicalKeyboardKey.keyT,
          LogicalKeyboardKey.keyT,
          alt: true,
        ),
        isNull,
        reason:
            'Control-Alt-Shift-T is no tab\'s: Plasma took it for '
            'Control-Alt-T under a layout switched by Alt+Shift',
      );
      // The tabs go in the buttons' order, and the Changes keep the key they
      // had before the Queues came above them (task 544). The guides said F1
      // to F6 when F6 was no tab's (task 557, review).
      expect(
        [
          for (final tab in PanelTab.values)
            const WindowValues().keys(tab.action)?.said,
        ],
        [for (var key = 1; key <= 7; key++) 'Ctrl+Shift+F$key'],
        reason: 'change the guides below with the keys',
      );
      for (final (guide, keys) in [
        ('README.linux.md', 'Ctrl+Shift+F1 to F7'),
        ('README.linux.ru.md', 'Ctrl+Shift+F1…F7'),
        ('docs/architecture.md', 'Ctrl+Shift+F1…F7'),
      ]) {
        final words = File(guide)
            .readAsStringSync()
            .replaceAll(RegExp(r'\s+'), ' ');
        expect(words, contains(keys), reason: guide);
      }
      expect(
        await pressed(
          tester,
          menus,
          PhysicalKeyboardKey.keyJ,
          LogicalKeyboardKey.keyJ,
        ),
        const MenuCommand('toggleBottomTerminal'),
      );
      expect(
        await pressed(
          tester,
          menus,
          PhysicalKeyboardKey.f3,
          LogicalKeyboardKey.f3,
          control: false,
          shift: false,
        ),
        const MenuCommand('edit', {'action': 'findNext'}),
      );
      expect(
        await pressed(
          tester,
          menus,
          PhysicalKeyboardKey.f3,
          LogicalKeyboardKey.f3,
          control: false,
        ),
        const MenuCommand('edit', {'action': 'findPrevious'}),
      );
      // The terminal's and the fields' own.
      for (final (physical, logical, shift) in [
        (PhysicalKeyboardKey.keyT, LogicalKeyboardKey.keyT, false),
        (PhysicalKeyboardKey.keyC, LogicalKeyboardKey.keyC, true),
        (PhysicalKeyboardKey.keyV, LogicalKeyboardKey.keyV, true),
        (PhysicalKeyboardKey.keyC, LogicalKeyboardKey.keyC, false),
        (PhysicalKeyboardKey.keyZ, LogicalKeyboardKey.keyZ, false),
        (PhysicalKeyboardKey.keyO, LogicalKeyboardKey.keyO, true),
      ]) {
        expect(
          await pressed(tester, menus, physical, logical, shift: shift),
          isNull,
          reason: '$logical, shift $shift',
        );
      }
    });
  });

  group('a layout switched by two modifiers', () {
    // xkb's grp:alt_shift_toggle (Fedora's for Russian) and
    // grp:ctrl_shift_toggle: the second of the two types ISO_Next_Group,
    // which Flutter counts as no modifier. The test's simulator knows no
    // Group Next on Linux, so the keyboard holds it straight.
    void groupNext(PhysicalKeyboardKey place, {required bool down}) =>
        HardwareKeyboard.instance.handleKeyEvent(
          down
              ? KeyDownEvent(
                  physicalKey: place,
                  logicalKey: LogicalKeyboardKey.groupNext,
                  timeStamp: Duration.zero,
                )
              : KeyUpEvent(
                  physicalKey: place,
                  logicalKey: LogicalKeyboardKey.groupNext,
                  timeStamp: Duration.zero,
                ),
        );

    Future<MenuCommand?> pressed(
      WidgetTester tester,
      LogicalKeyboardKey first,
      PhysicalKeyboardKey second,
      PhysicalKeyboardKey physical,
      LogicalKeyboardKey logical, {
      LogicalKeyboardKey? before,
    }) async {
      final menus = linuxMenus(
        told()
          ..setTerminal(true)
          ..setFolder(editor: true, finder: true),
        const WindowValues(),
      );
      if (before != null) {
        await tester.sendKeyDownEvent(before, platform: 'linux');
      }
      await tester.sendKeyDownEvent(first, platform: 'linux');
      groupNext(second, down: true);
      final found = menuCommandFor(
        menus,
        KeyDownEvent(
          physicalKey: physical,
          logicalKey: logical,
          timeStamp: Duration.zero,
        ),
        HardwareKeyboard.instance,
      );
      groupNext(second, down: false);
      await tester.sendKeyUpEvent(first, platform: 'linux');
      if (before != null) {
        await tester.sendKeyUpEvent(before, platform: 'linux');
      }
      return found;
    }

    setUp(() => debugKeysSystem = PlacesSystem.linux);
    tearDown(() => debugKeysSystem = null);

    testWidgets('still reaches the item by the keys\' places (task 111)', (
      tester,
    ) async {
      expect(
        await pressed(
          tester,
          LogicalKeyboardKey.altLeft,
          PhysicalKeyboardKey.shiftLeft,
          PhysicalKeyboardKey.keyR,
          LogicalKeyboardKey.keyR,
          before: LogicalKeyboardKey.controlLeft,
        ),
        const MenuCommand('revealFolder'),
        reason: 'Control, Alt, then Shift as Group Next',
      );
      expect(
        await pressed(
          tester,
          LogicalKeyboardKey.shiftLeft,
          PhysicalKeyboardKey.controlLeft,
          PhysicalKeyboardKey.keyN,
          LogicalKeyboardKey.keyN,
        ),
        const MenuCommand('newSession'),
        reason: 'Shift, then Control as Group Next',
      );
    });
  });

  group('the window', () {
    late FakeHelper helper;
    late Directory home;
    late _Server server;

    setUp(() {
      helper = FakeHelper();
      FakeNativeHost()
        ..reply('helperStatus', 'enabled')
        ..reply('mainAppLoginStatus', 'not_registered')
        ..reply('setMenuWords', null);
      home = Directory.systemTemp.createTempSync('linux-menu');
      final environment = {'HOME': home.path};
      NativeControl.linux = LinuxHost(
        places: Places.of(
          environment: environment,
          system: PlacesSystem.linux,
          placesJson: '',
          uid: 1000,
        ),
        environment: environment,
        memory: WindowMemoryFile('${home.path}/window.json'),
        windowProgram: '${home.path}/bundle/saqlume',
        run: (_, _) async => ProcessResult(1, 1, '', ''),
        bannerServer: server = _Server(),
      );
      debugKeysSystem = PlacesSystem.linux;
    });

    tearDown(() {
      NativeControl.linux = null;
      debugKeysSystem = null;
      home.deleteSync(recursive: true);
    });

    Future<void> chord(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool alt = false,
    }) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(key);
      if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('draws the bar the window told, and its items do what the '
        'Mac\'s do', (tester) async {
      final said = actionsHeard();
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.showing(DashboardSection.overview),
        snapshot: snapshotJson(),
      );
      expect(find.byType(LinuxMenuBar), findsOneWidget);
      await tester.tap(find.widgetWithText(SubmenuButton, 'View'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Alerts'));
      await tester.pumpAndSettle();
      expect(opened.controller.section, DashboardSection.alerts);
      expect(said.where((line) => line['event'] == 'page_open'), [
        containsPair('by', 'menu'),
      ]);
    });

    testWidgets('a key reaches its item once, from a page and from a '
        'terminal, and the terminal hears none of it', (tester) async {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      final said = actionsHeard();
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.showing(DashboardSection.settings),
        snapshot: snapshotJson(),
        world: world,
      );
      final terminals = opened.consoles.conductor;

      // From the settings page, a field or nothing holding the keys.
      await chord(tester, LogicalKeyboardKey.keyT);
      expect(terminals.shellTerminals, hasLength(1));
      expect(
        said.where((line) => line['event'] == 'terminal_new'),
        hasLength(1),
      );

      // From the terminal, which now has the keys.
      final pty = world.ptys.last;
      pty.written.clear();
      await chord(tester, LogicalKeyboardKey.keyT);
      expect(terminals.shellTerminals, hasLength(2));
      expect(
        said.where((line) => line['event'] == 'terminal_new'),
        hasLength(2),
      );
      expect(pty.written, isEmpty);

      await chord(tester, LogicalKeyboardKey.digit2);
      expect(opened.controller.section, DashboardSection.alerts);
      await terminals.releaseAll();
    });

    testWidgets('F3 and Shift-F3 are the program\'s while a terminal has the '
        'keys: mc and htop live on them (task 111)', (tester) async {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.showing(DashboardSection.settings),
        snapshot: snapshotJson(),
        world: world,
      );
      await chord(tester, LogicalKeyboardKey.keyT);
      final pty = world.ptys.last;
      pty.written.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.f3, platform: 'linux');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f3, platform: 'linux');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        pty.written.join(),
        allOf(contains('\x1bOR'), contains('\x1b[1;2R')),
      );
      await opened.consoles.conductor.releaseAll();
    });

    // Task 595: the item works over codex now, whose conversation may be in
    // another folder than the shell; the terminal's hint promises its own.
    testWidgets('Control-Alt-Shift-R is the terminal\'s while it has the '
        'keys, the menu\'s item over codex or not', (tester) async {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      final said = actionsHeard();
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.showing(DashboardSection.settings),
        snapshot: snapshotJson(),
        world: world,
      );
      await chord(tester, LogicalKeyboardKey.keyT);
      final terminal = opened.consoles.conductor.shellTerminals.single;
      for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
        await tester.pump(const Duration(seconds: 1));
      }
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'codex-row',
              vendor: 'codex',
              tty: terminal.shell.tty,
              cwd: '~/work/panel',
              own: true,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(NativeControl.linux!.menu.finder, isTrue);
      final pty = world.ptys.last;
      pty.written.clear();

      await chord(tester, LogicalKeyboardKey.keyR, alt: true);

      expect(
        [
          for (final line in said)
            if (line['event'] == 'folder_reveal') line['by'],
        ],
        ['key'],
        reason: 'the terminal showed its folder, not the menu',
      );
      expect(pty.written, isEmpty, reason: 'the terminal\'s own, not codex\'s');
      await opened.consoles.conductor.releaseAll();
    });

    // Task 112: a banner of a session in a terminal of the window names only
    // its terminal; a press brings that terminal into the centre, and the
    // runner raises the window. A number not the window's raises nothing.
    testWidgets('a press on a banner of a terminal of the window brings it '
        'into the centre', (tester) async {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.showing(DashboardSection.overview),
        snapshot: snapshotJson(),
        world: world,
      );
      final terminals = opened.consoles.conductor;
      await hostSays(tester, 'newTerminal', {});
      final terminal = terminals.shellTerminals.single;
      for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
        await tester.pump(const Duration(seconds: 1));
      }
      final tty = terminal.shell.tty!;
      await hostSays(tester, 'openSection', {'section': 'settings'});
      expect(find.byKey(DashboardSection.settings.key), findsOneWidget);
      unawaited(
        const NativeControl().postNotification(
          id: 'session-1@t',
          title: 'kj',
          body: 'waits for you',
          tty: tty,
        ),
      );
      await tester.pump();

      expect(
        await hostAsks(tester, 'bannerPressed', {'id': 7, 'action': 'default'}),
        isFalse,
      );
      expect(find.byKey(DashboardSection.settings.key), findsOneWidget);
      expect(
        await hostAsks(tester, 'bannerPressed', {
          'id': 41,
          'action': 'default',
        }),
        isTrue,
      );
      expect(find.byKey(DashboardSection.settings.key), findsNothing);
      await terminals.releaseAll();
    });

    // Task 573: «Уведомление, ответ в окне» (the owner, 2026-12-28).
    testWidgets('a request of a session has a banner while the window is out '
        'of sight, and the quit takes it away', (tester) async {
      final runs = (await tester.runAsync(
        () async => RunBook(
          journal: await RunJournal.open(Directory('${home.path}/runs')),
          consent: Consent(() => AgentRunPolicy.ask),
          spawn: (
            executable,
            _, {
            required workingDirectory,
            required environment,
          }) => throw ProcessException(executable, const []),
          environment: SynchronousFuture(const {}),
        ),
      ))!;
      addTearDown(runs.dispose);
      await openWindow(
        tester,
        helper,
        runs: runs,
        snapshot: snapshotJson(settingAsks: [settingAskJson()]),
      );
      // The file of the banners is written by the real file system.
      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }

      await settle();
      expect(server.up, isEmpty);

      await hostSays(tester, 'windowInSight', {'shown': false});
      await settle();
      expect(server.up, hasLength(1));

      await hostSays(tester, 'windowInSight', {'shown': true});
      await settle();
      expect(server.up, isEmpty);

      await hostSays(tester, 'windowInSight', {'shown': false});
      await settle();
      expect(server.up, hasLength(1));
      expect(
        await hostAsks(tester, 'bannerPressed', {
          'id': server.up.keys.single,
          'action': 'default',
        }),
        isTrue,
        reason: 'the runner raises the window',
      );
      unawaited(hostAsks(tester, 'beforeQuit', {}));
      await settle();
      expect(server.up, isEmpty);
    });

    testWidgets('names the terminal in the centre while the window has the '
        'keys, and none when it loses them or the centre leaves it', (
      tester,
    ) async {
      helper.reply('set_owner_terminal', {});
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.showing(DashboardSection.overview),
        snapshot: snapshotJson(),
        world: world,
      );
      final terminals = opened.consoles.conductor;
      List<Object?> told() => [
        for (final request in helper.requests)
          if (request.type == 'set_owner_terminal') request.payload['tty'],
      ];

      await hostSays(tester, 'newTerminal', {});
      final terminal = terminals.shellTerminals.single;
      for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
        await tester.pump(const Duration(seconds: 1));
      }
      final tty = terminal.shell.tty;
      expect(tty, isNotNull);
      expect(told(), isEmpty, reason: 'the window has not the keys yet');

      await hostSays(tester, 'windowFocus', {'focused': true});
      expect(told(), [tty]);
      expect(await const NativeControl().ownerTerminal(), tty);

      await hostSays(tester, 'windowFocus', {'focused': false});
      expect(told(), [tty, null]);
      await hostSays(tester, 'windowFocus', {'focused': true});
      expect(told(), [tty, null, tty]);

      // The centre goes to a page: no console is looked at.
      await hostSays(tester, 'openSection', {'section': 'alerts'});
      expect(told(), [tty, null, tty, null]);
      expect(await const NativeControl().ownerTerminal(), isNull);
      await terminals.releaseAll();
    });
  });
}
