import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/block_menu.dart';
import 'package:saqlume/window/panel_blocks_menu.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_blocks.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/action_log_heard.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/list_memory.dart';
import '../support/rebuilds.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

const _alerts = CompactBlockKind.alerts;
const _charts = CompactBlockKind.charts;
const _processes = CompactBlockKind.processes;
const _devices = CompactBlockKind.devices;
const _deviceQueues = CompactBlockKind.deviceQueues;
const _queues = CompactBlockKind.queues;

/// The title of a panel and the menu of its blocks (task 662).
void main() {
  final words = lookupAppLocalizations(const Locale('en'));
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper()..reply('set_panel_fold', {});
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Finder side(WindowSide side) => find.byKey(Key('window-${side.name}'));
  Finder on(WindowSide of, Finder finder) =>
      find.descendant(of: side(of), matching: finder);
  Finder block(WindowSide of, CompactBlockKind kind) =>
      on(of, find.byKey(ValueKey(kind)));
  Finder section(PanelTab tab) => find.byKey(Key('panel-menu-${tab.name}'));
  Finder line(CompactBlockKind kind) =>
      find.byKey(Key('panel-menu-block-${kind.name}'));
  Finder more(WindowSide of) => on(of, find.byKey(const Key('panel-menu')));
  final menu = section(PanelTab.health);

  /// The words of [item] that are seen, without those of the menu it opens: the
  /// room of the others stands.
  List<String?> shownIn(WidgetTester tester, Finder item) {
    final its = tester.element(item);
    return [
      for (final text
          in find.descendant(of: item, matching: find.byType(Text)).evaluate())
        if (text.seenIn(its)) (text.widget as Text).data,
    ];
  }

  Future<void> rightClick(WidgetTester tester, Offset at) async {
    await tester.tapAt(
      at,
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Finder what) async {
    await tester.tap(what, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
  }

  testWidgets('every tab has its name over the panel, and the changes and a '
      'tab with no blocks no ⋯', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    Finder title(String name) => find.descendant(
      of: find.byKey(const Key('panel-title')),
      matching: find.text(name),
    );
    expect(title(words.tabHealth), findsOneWidget);
    expect(more(WindowSide.right), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const Key('panel-title'))).dy,
      tester.getTopLeft(side(WindowSide.right)).dy,
    );
    // No project in the centre, and so no tracker.
    opened.window.openTab(PanelTab.tracker);
    await tester.pumpAndSettle();
    expect(title(words.tabTracker), findsOneWidget);
    expect(more(WindowSide.right), findsNothing);
    await rightClick(tester, tester.getCenter(side(WindowSide.right)));
    expect(menu, findsNothing);
    expect(more(WindowSide.left), findsOneWidget);
  });

  testWidgets('the right press opens the sections, and a section its blocks, '
      'ticked where they stand here', (tester) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    final at =
        tester.getBottomLeft(side(WindowSide.right)) + const Offset(30, -30);
    await rightClick(tester, at);
    expect(tester.getTopLeft(menu).dx, closeTo(at.dx, 12));
    for (final tab in initialTabBlocks.keys) {
      expect(section(tab), findsOneWidget, reason: tab.name);
    }
    expect(shownIn(tester, section(PanelTab.health)), ['Health', '4 of 4']);
    expect(shownIn(tester, section(PanelTab.source)), [words.tabSourceControl]);

    await press(tester, section(PanelTab.queues));
    for (final kind in initialTabBlocks[PanelTab.queues]!) {
      expect(line(kind), findsOneWidget, reason: kind.name);
    }
    expect(shownIn(tester, line(_queues)), ['Project queues']);
  });

  testWidgets('a press puts a block on the panel or takes it off, and the '
      'menu stays', (tester) async {
    final heard = actionsHeard();
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    await press(tester, more(WindowSide.left));
    await press(tester, section(PanelTab.health));
    final wide = tester.getSize(line(_charts)).width;

    await press(tester, line(_charts));
    expect(line(_charts), findsOneWidget);
    expect(block(WindowSide.left, _charts), findsOneWidget);
    expect(block(WindowSide.right, _charts), findsOneWidget);
    expect(shownIn(tester, menu), ['Health', '1 of 4']);

    await press(tester, line(_processes));
    await press(tester, line(_charts));
    expect(opened.window.layout.left, [_processes]);
    expect(block(WindowSide.left, _charts), findsNothing);
    expect(tester.getSize(line(_charts)).width, wide);
    expect(
      [
        for (final said in heard)
          if (said['event'] == 'block_toggle')
            (said['what'], said['place'], said['on']),
      ],
      [
        ('charts', 'left', true),
        ('processes', 'left', true),
        ('charts', 'left', false),
      ],
    );
  });

  testWidgets('a block on the panel with nothing to show says so', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.withBlockOn(null, _deviceQueues),
      snapshot: snapshotJson(),
    );
    await press(tester, more(WindowSide.left));
    await press(tester, section(PanelTab.queues));
    final names = [words.blockDeviceQueues, 'empty now'];
    expect(shownIn(tester, line(_deviceQueues)), names);
    expect(shownIn(tester, line(CompactBlockKind.outsideQueues)), [
      words.blockOutsideQueues,
    ], reason: 'it is not on this panel');
  });

  testWidgets('goes with a press outside, Esc, the ⋯ again and another tab', (
    tester,
  ) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    Future<void> opens() async {
      await press(tester, more(WindowSide.right));
      expect(menu, findsOneWidget);
    }

    await opens();
    await press(tester, more(WindowSide.right));
    expect(menu, findsNothing, reason: 'the ⋯ again');

    await opens();
    await tester.tapAt(
      tester.getCenter(find.byKey(const Key('window-centre'))),
    );
    await tester.pumpAndSettle();
    expect(menu, findsNothing, reason: 'a press outside');

    await opens();
    await press(tester, find.byKey(const ValueKey('block-carry-processes')));
    expect(menu, findsNothing, reason: 'a press on a block of the panel');

    await opens();
    await tester.tapAt(
      tester.getBottomLeft(side(WindowSide.right)) + const Offset(30, -30),
    );
    await tester.pumpAndSettle();
    expect(menu, findsNothing, reason: 'a press on the empty panel');

    await opens();
    await press(tester, section(PanelTab.health));
    await tester.tapAt(
      tester.getBottomLeft(side(WindowSide.right)) + const Offset(30, -30),
    );
    await tester.pumpAndSettle();
    expect(menu, findsNothing, reason: 'the same with a section open');

    await opens();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu, findsNothing, reason: 'Esc');

    await opens();
    await press(tester, section(PanelTab.health));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu, findsNothing, reason: 'Esc out of a section');

    await opens();
    opened.window.openTab(PanelTab.queues);
    await tester.pumpAndSettle();
    expect(menu, findsNothing, reason: 'another tab');
  });

  testWidgets('the right press on a heading opens nothing, and closes the '
      'menu that is open', (tester) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        agents: [
          for (final (id, folder) in [('1', '~/d/tez'), ('2', '~/d/my')])
            agentSessionJson(
              id: id,
              cwd: folder,
              cwdBasename: folder.split('/').last,
            ),
        ],
      ),
    );
    final heading = find.byKey(const ValueKey('block-carry-processes'));
    await rightClick(tester, tester.getCenter(heading));
    expect(menu, findsNothing);

    await press(tester, more(WindowSide.right));
    expect(menu, findsOneWidget);
    await rightClick(tester, tester.getCenter(heading));
    expect(menu, findsNothing);

    // The heading of a section, which looks the same, no more than a block's.
    final folder = find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) => value.startsWith('section-heading-'),
        _ => false,
      },
    );
    expect(folder, findsWidgets);
    await rightClick(tester, tester.getCenter(folder.first));
    expect(menu, findsNothing);
  });

  testWidgets(
    'nor anywhere on a block, but on the title of the panel and its empty '
    'room',
    (tester) async {
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(
          agents: [
            for (final id in ['1', '2', '3']) agentSessionJson(id: id),
          ],
        ),
      );
      final blocks = [
        for (final kind in opened.window.layout.blocksOf(PanelTab.health))
          (WindowSide.right, kind),
        (WindowSide.left, CompactBlockKind.agents),
      ];
      for (final (at, kind) in blocks) {
        final rect = tester.getRect(block(at, kind));
        for (final spot in [
          rect.center,
          rect.bottomCenter - const Offset(0, 4),
        ]) {
          await rightClick(tester, spot);
          expect(menu, findsNothing, reason: '$kind at $spot');
        }
      }

      final last = tester.getRect(
        block(blocks[blocks.length - 2].$1, blocks[blocks.length - 2].$2),
      );
      final room = tester.getRect(side(WindowSide.right));
      expect(room.bottom - last.bottom, greaterThan(20));
      for (final spot in [
        tester.getCenter(
          on(WindowSide.right, find.byKey(const Key('panel-title'))),
        ),
        Offset(last.center.dx, room.bottom - 8),
        tester.getRect(side(WindowSide.left)).bottomCenter - const Offset(0, 8),
      ]) {
        await rightClick(tester, spot);
        expect(menu, findsOneWidget, reason: '$spot');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
      }
    },
  );

  testWidgets('nor on the one over the project\'s queues, but on the agents\', '
      'the title of their panel', (tester) async {
    final opened = await openWindow(tester, helper);
    opened.window.openTab(PanelTab.queues);
    await tester.pumpAndSettle();
    final title = find.descendant(
      of: block(WindowSide.right, _queues),
      matching: find.textContaining('Queues'),
    );
    expect(title, findsOneWidget);
    for (final at in [
      tester.getCenter(title),
      tester.getTopLeft(title) + const Offset(-3, 4),
    ]) {
      await rightClick(tester, at);
      expect(menu, findsNothing);
    }
    await rightClick(
      tester,
      tester.getCenter(on(WindowSide.left, find.text(words.sectionAgents))),
    );
    expect(menu, findsOneWidget);
  });

  testWidgets('the card of a heading stays away while it is open', (
    tester,
  ) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    final heading = tester.getCenter(
      find.byKey(const ValueKey('block-carry-processes')),
    );
    await mouse.moveTo(heading);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byType(BlockHoverCard), findsOneWidget);

    tester
        .state<PanelBlocksMenuState>(
          on(WindowSide.right, find.byType(PanelBlocksMenu)),
        )
        .openAt(heading + const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    expect(find.byType(BlockHoverCard), findsNothing);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('block-carry-alerts'))),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byType(BlockHoverCard), findsNothing);
  });

  testWidgets('a row with a right press of its own keeps it, and a field its '
      'arrows', (tester) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    final told = ValueNotifier(0);
    addTearDown(told.dispose);
    final field = TextEditingController(text: 'words');
    addTearDown(field.dispose);
    var pressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PanelBlocksMenu(
            panel: PanelTab.health,
            window: window,
            idle: (_) => false,
            idleTold: told,
            child: Column(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onSecondaryTapUp: (_) => pressed++,
                  child: const SizedBox(
                    height: 40,
                    width: 300,
                    key: Key('row'),
                  ),
                ),
                TextField(key: const Key('field'), controller: field),
                const Expanded(child: SizedBox.expand()),
              ],
            ),
          ),
        ),
      ),
    );
    await rightClick(tester, tester.getCenter(find.byKey(const Key('row'))));
    expect(pressed, 1);
    expect(menu, findsNothing);
    await rightClick(tester, tester.getCenter(find.byKey(const Key('field'))));
    expect(menu, findsNothing);

    await tester.showKeyboard(find.byKey(const Key('field')));
    field.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(field.selection.baseOffset, 0);
    expect(menu, findsNothing);

    await rightClick(tester, const Offset(300, 400));
    expect(menu, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a low and narrow window keeps the menu inside itself', (
    tester,
  ) async {
    const size = Size(1000, 260);
    await openWindow(tester, helper, size: size, snapshot: snapshotJson());
    // The blocks fill it, and the title is all there is to press; the corner
    // is where the menu has the least room.
    tester
        .state<PanelBlocksMenuState>(
          on(WindowSide.right, find.byType(PanelBlocksMenu)),
        )
        .openAt(
          tester.getBottomRight(side(WindowSide.right)) - const Offset(20, 6),
        );
    await tester.pumpAndSettle();
    await press(tester, section(PanelTab.health));
    for (final item in [menu, line(_alerts)]) {
      final rect = tester.getRect(item);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(size.width));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the card takes the block off this panel and offers no panel '
      'that has it', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: const Size(1400, 1200),
      layout: WindowLayout.initial.withBlockOn(null, _processes),
      snapshot: snapshotJson(),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(
        on(
          WindowSide.right,
          find.byKey(const ValueKey('block-carry-processes')),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('block-menu-processes-to-left')), findsNothing);
    expect(
      find.byKey(const Key('block-menu-processes-to-source')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('block-menu-processes-off')));
    await tester.pumpAndSettle();
    expect(block(WindowSide.right, _processes), findsNothing);
    expect(block(WindowSide.left, _processes), findsOneWidget);
    expect(opened.window.layout.off, isEmpty);
  });

  testWidgets('a panel with nothing in sight says why', (tester) async {
    var layout = WindowLayout.initial;
    for (final kind in layout.blocksOf(PanelTab.health)) {
      layout = layout.withBlockOff(PanelTab.health, kind);
    }
    final opened = await openWindow(
      tester,
      helper,
      layout: layout,
      snapshot: snapshotJson(),
    );
    expect(
      on(
        WindowSide.right,
        find.text(
          'No blocks here. Choose them with a right click or the ⋯ '
          'button',
        ),
      ),
      findsOneWidget,
    );
    opened.window
      ..setBlockOn(PanelTab.health, CompactBlockKind.outsideQueues, on: true)
      ..setBlockOn(PanelTab.health, _deviceQueues, on: true);
    await tester.pumpAndSettle();
    expect(
      on(
        WindowSide.right,
        find.text('Nothing to show yet: Queues elsewhere, Device queues'),
      ),
      findsOneWidget,
    );
  });

  group('the status bar', () {
    final incidents = find.byKey(const ValueKey('status-bar-incidents-press'));

    testWidgets('opens the block where it is, the left side before its tab', (
      tester,
    ) async {
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial
            .withBlockOn(null, _alerts)
            .withBlockShut(_alerts, null, shut: true)
            .shownTab(PanelTab.queues),
        snapshot: snapshotJson(incidents: [incidentJson()]),
      );
      await press(tester, incidents);
      final layout = opened.window.layout;
      expect(layout.memoryHere.tab, PanelTab.queues);
      expect(layout.blockShut(_alerts, null, const []), isFalse);
    });

    testWidgets('opens the page of a block that stands nowhere', (
      tester,
    ) async {
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial
            .withBlockOff(PanelTab.health, _alerts)
            .withBlockOff(PanelTab.health, _charts),
        snapshot: snapshotJson(incidents: [incidentJson()]),
      );
      opened.controller.openSection(DashboardSection.settings);
      await tester.pumpAndSettle();
      await press(tester, incidents);
      expect(opened.controller.section, DashboardSection.alerts);
      await press(
        tester,
        find.byKey(const ValueKey('status-bar-memory-press')),
      );
      expect(opened.controller.section, DashboardSection.overview);
    });
  });

  testWidgets('a block on both sides folds on each by itself', (tester) async {
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.withBlockOn(null, _processes),
      snapshot: snapshotJson(topConsumers: [topConsumerJson()]),
    );
    bool folded(WindowSide of) => tester
        .widget<BlockFold>(
          find
              .descendant(
                of: block(of, _processes),
                matching: find.byType(BlockFold),
              )
              .first,
        )
        .folded;
    await press(
      tester,
      on(WindowSide.left, find.byKey(const ValueKey('block-carry-processes'))),
    );
    expect(folded(WindowSide.left), isTrue);
    expect(folded(WindowSide.right), isFalse);
  });

  testWidgets('the phones on both sides are asked about once', (tester) async {
    helper
      ..reply('describe_adb', {})
      ..reply('describe_ios', {});
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.withBlockOn(null, _devices),
      snapshot: snapshotJson(),
    );
    expect(block(WindowSide.left, _devices), findsOneWidget);
    expect(block(WindowSide.right, _devices), findsOneWidget);
    expect(
      helper.requests.where((request) => request.type == 'describe_adb'),
      hasLength(1),
    );
  });

  testWidgets('a word of the helper builds neither the title nor the menu', (
    tester,
  ) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    final rebuilds = Rebuilds.watch();
    helper.publish(snapshotJson(host: hostSampleJson(cpuPercent: 71)));
    await tester.pumpAndSettle();
    expect(rebuilds.byType, isNotEmpty);
    expect(rebuilds[PanelTitle], 0);
    expect(rebuilds[PanelBlocksMenu], 0);
    expect(rebuilds[PanelMenuButton], 0);
  });
}

extension on Element {
  /// Whether this is of the item [of], the nearest one over it, and not hidden
  /// there.
  bool seenIn(Element of) {
    var seen = true;
    Element? nearest;
    visitAncestorElements((element) {
      if (element.widget case Visibility(visible: false)) seen = false;
      if (element.widget is! MenuItemButton &&
          element.widget is! SubmenuButton) {
        return true;
      }
      nearest = element;
      return false;
    });
    return seen && nearest == of;
  }
}
