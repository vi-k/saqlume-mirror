import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/block_colour.dart';
import 'package:saqlume/panel/block_menu.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agent_sections.dart'
    show agentsApartFold, agentsFolderFold;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/palette_strip.dart';
import 'package:saqlume/shared/charts/metric_chart.dart';
import 'package:saqlume/window/own_panel.dart' show panelName;
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/status_bar.dart' show statusBarQuiet;
import 'package:saqlume/window/tab_rail.dart' show TabRail;
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/where_it_stands.dart';
import '../support/window_app.dart';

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

  // Tall enough for every block of a side to be built: a side is a list, and
  // a list builds what is near the screen.
  const tall = Size(1400, 2400);

  Finder menuOf(CompactBlockKind kind) =>
      find.byKey(Key('block-menu-${kind.name}'));

  /// The heading of a block that folds, which opens its card in place of
  /// the ⋯: the owner's word of 2026-11-09, «меню появляется при наведении
  /// как карточка в других местах».
  Finder headingOf(CompactBlockKind kind) => find.descendant(
    of: find.byKey(ValueKey(kind)),
    matching: find.byKey(const ValueKey('block-heading')),
  );

  /// Opens what [kind] offers — its ⋯ where it has one, its card where its
  /// heading opens one — and gives the mouse that rests on the heading for
  /// the card, to be taken away once done with.
  Future<TestGesture?> offers(
    WidgetTester tester,
    CompactBlockKind kind,
  ) async {
    if (menuOf(kind).evaluate().isNotEmpty) {
      await tester.tap(menuOf(kind));
      await tester.pumpAndSettle();
      return null;
    }
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(headingOf(kind).first));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    return mouse;
  }

  Future<void> choose(
    WidgetTester tester,
    CompactBlockKind kind,
    String item,
  ) async {
    final mouse = await offers(tester, kind);
    await tester.tap(find.text(item));
    await tester.pumpAndSettle();
    await mouse?.removePointer();
    await tester.pumpAndSettle();
  }

  /// A block can hold blocks of its own — the charts block draws each row
  /// without history as one — and only the outer heading is the block's.
  testWidgets('the ⋯ goes to the first heading under it and no deeper', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: BlockMenuSlot(
            button: const Text('the menu'),
            child: CompactBlock.body(
              title: 'outer',
              body: const CompactBlock(title: 'inner', empty: '', rows: []),
            ),
          ),
        ),
      ),
    );

    expect(find.text('the menu'), findsOneWidget);
  });

  /// On the left as on the right, by the owner's word of 2026-11-09, «да,
  /// и слева сделай так же».
  testWidgets('every block of a tab and every block on the left has a '
      'heading that opens its card and no ⋯, the agents neither', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      layout: WindowLayout.initial.carriedToLeft(CompactBlockKind.devices),
      snapshot: snapshotJson(),
    );

    for (final kind in opened.window.layout.blocksOf(PanelTab.health)) {
      expect(menuOf(kind), findsNothing, reason: kind.name);
      expect(headingOf(kind), findsOneWidget, reason: kind.name);
    }
    expect(menuOf(CompactBlockKind.devices), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('window-left')),
        matching: headingOf(CompactBlockKind.devices),
      ),
      findsOneWidget,
    );
    expect(menuOf(CompactBlockKind.agents), findsNothing);
    expect(headingOf(CompactBlockKind.agents), findsNothing);
  });

  /// The ⋯ moves a block to another panel, but not up or down: the owner's
  /// word of 2026-11-02, «убери в панели у блоков „Выше“ и „Ниже“». The
  /// mouse carries a block up and down.
  testWidgets('the ⋯ offers no up and no down', (tester) async {
    await openWindow(tester, helper, size: tall, snapshot: snapshotJson());

    final mouse = await offers(tester, CompactBlockKind.processes);
    expect(find.byType(BlockHoverCard), findsOneWidget);
    expect(find.text(words.blockMenuUp), findsNothing);
    expect(find.text(words.blockMenuDown), findsNothing);
    await mouse?.removePointer();
  });

  /// The design of 2026-11-06: the ⋯ names the agents' panel and the tabs
  /// by name, «Во вкладку …». «Скрыть» went by the owner's word of
  /// 23:29, and the changes hold no blocks.
  testWidgets('⋯ names the agents\' panel and the other tabs that take '
      'blocks, and no Hide', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      snapshot: snapshotJson(),
    );
    expect(
      opened.window.layout.tabOf(CompactBlockKind.processes),
      PanelTab.health,
    );

    final mouse = await offers(tester, CompactBlockKind.processes);
    final items = [
      for (final item in tester.widgetList<MenuItemButton>(
        find.byType(MenuItemButton),
      ))
        (item.child! as Text).data,
    ];
    // First the block's own: the lengths of its list, by the owner's word
    // of 2026-11-09, «в Процессах изменение размера вынеси в меню блока»,
    // a line and a switch under it by his word of 2026-11-11; over the
    // places it goes to by his word of 2026-11-09, «в меню блоков пункты
    // перемещения вниз, а контекстные пункты наверх».
    expect(find.text(words.compactProcessRowsLabel), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const Key('process-rows-switch'))).dy,
      lessThan(tester.getTopLeft(find.text(words.blockMenuToAgents)).dy),
    );
    expect(items, [
      // Under a rule, the places.
      words.blockMenuToAgents,
      words.blockMenuToTab(words.tabExplorer),
      words.blockMenuToTab(words.tabSourceControl),
      words.blockMenuToTab(words.tabQueues),
      words.blockMenuOff,
    ]);
    expect(find.text('Hide'), findsNothing);
    expect(find.text(words.blockMenuToTab(words.tabChanges)), findsNothing);
    // With no project in the centre there is no tracker (tasks 588 and 591).
    expect(find.text(words.blockMenuToTab(words.tabTracker)), findsNothing);
    expect(find.text(words.blockMenuToTab(words.tabRoutines)), findsNothing);
    await mouse?.removePointer();
  });

  testWidgets('the card of a block on the left names every tab that takes '
      'blocks', (tester) async {
    await openWindow(
      tester,
      helper,
      size: tall,
      layout: WindowLayout.initial.carriedToLeft(CompactBlockKind.processes),
      snapshot: snapshotJson(),
    );

    final mouse = await offers(tester, CompactBlockKind.processes);
    expect(find.byType(BlockHoverCard), findsOneWidget);
    expect(find.text(words.blockMenuToAgents), findsNothing);
    for (final tab in [
      PanelTab.health,
      PanelTab.explorer,
      PanelTab.source,
      PanelTab.queues,
    ]) {
      expect(
        find.byKey(Key('block-menu-processes-to-${tab.name}')),
        findsOneWidget,
        reason: tab.name,
      );
    }
    for (final tab in [PanelTab.tracker, PanelTab.routines, PanelTab.changes]) {
      expect(
        find.byKey(Key('block-menu-processes-to-${tab.name}')),
        findsNothing,
        reason: tab.name,
      );
    }
    await mouse?.removePointer();
  });

  /// Whatever tab is open: the list is the tabs that hold blocks.
  test('the places a block goes to are the agents\' panel and the tabs '
      'that take blocks, never its own and never the changes\'', () {
    List<SidePanel?> places(PanelTab? from, [WindowLayout? layout]) => [
      for (final (tab, _) in otherPanels(
        words,
        panels: WindowLayout.initial.panelsHere,
        nameOf: (tab) => panelName(words, tab, const {}),
        stands: (tab) => tab == from,
        takes: (layout ?? WindowLayout.initial).takesBlocks,
      ))
        tab,
    ];

    expect(places(null), [
      PanelTab.health,
      PanelTab.explorer,
      PanelTab.source,
      PanelTab.tracker,
      PanelTab.routines,
      PanelTab.queues,
    ]);
    expect(places(PanelTab.health), [
      null,
      PanelTab.explorer,
      PanelTab.source,
      PanelTab.tracker,
      PanelTab.routines,
      PanelTab.queues,
    ]);
    expect(places(PanelTab.tracker), [
      null,
      PanelTab.health,
      PanelTab.explorer,
      PanelTab.source,
      PanelTab.routines,
      PanelTab.queues,
    ]);
    expect(
      places(
        PanelTab.health,
        WindowLayout.initial.atPlace(
          '/a',
          missing: {TabNeed.tracker, TabNeed.routines},
        ),
      ),
      [null, PanelTab.explorer, PanelTab.source, PanelTab.queues],
      reason: 'nor the Tracker and the Routines with no tracker',
    );
  });

  testWidgets('to the tab it names and back, written down', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      snapshot: snapshotJson(),
    );

    await choose(tester, CompactBlockKind.processes, words.blockMenuToAgents);
    expect(opened.window.layout.left, [CompactBlockKind.processes]);
    expect(opened.window.layout.tabOf(CompactBlockKind.processes), isNull);
    expect(
      find.descendant(
        of: find.byKey(const Key('window-left')),
        matching: headingOf(CompactBlockKind.processes),
      ),
      findsOneWidget,
    );

    await choose(
      tester,
      CompactBlockKind.processes,
      words.blockMenuToTab(words.tabSourceControl),
    );
    expect(opened.window.layout.left, isEmpty);
    expect(opened.window.layout.blocksOf(PanelTab.source), [
      CompactBlockKind.worktrees,
      CompactBlockKind.changes,
      CompactBlockKind.git,
      CompactBlockKind.processes,
    ]);
    // The tab it went to opened with it, so its card is there to take it
    // back.
    expect(tester.widget<TabRail>(find.byType(TabRail)).open, PanelTab.source);
    expect(
      find.descendant(
        of: find.byKey(const Key('window-right')),
        matching: headingOf(CompactBlockKind.processes),
      ),
      findsOneWidget,
    );
    expect(
      WindowLayout.decode(opened.memory.writes.last)!.blocksOf(PanelTab.source),
      [
        CompactBlockKind.worktrees,
        CompactBlockKind.changes,
        CompactBlockKind.git,
        CompactBlockKind.processes,
      ],
    );

    await choose(
      tester,
      CompactBlockKind.processes,
      words.blockMenuToTab(words.tabHealth),
    );
    expect(
      opened.window.layout.blocksOf(PanelTab.health).last,
      CompactBlockKind.processes,
    );
    expect(opened.window.layout.blocksOf(PanelTab.source), [
      CompactBlockKind.worktrees,
      CompactBlockKind.changes,
      CompactBlockKind.git,
    ]);
  });

  /// The coordinator's ruling of 2026-11-07: a block sent into a tab not
  /// shown must not vanish without trace, as one sent into a folded side
  /// once did. The ⋯ opens the tab, and unfolds the panel, at the place the
  /// centre is.
  testWidgets('the ⋯ opens a folded panel on the tab it sends a block to', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      layout: WindowLayout.initial
          .carriedToLeft(CompactBlockKind.processes)
          .copyWith(
            tabMemory: {noProjectPlace: (tab: PanelTab.health, folded: true)},
          ),
      snapshot: snapshotJson(),
    );
    expect(find.byKey(const Key('window-right')), findsNothing);
    final writes = opened.memory.writes.length;

    await choose(
      tester,
      CompactBlockKind.processes,
      words.blockMenuToTab(words.tabSourceControl),
    );

    expect(find.byKey(const Key('window-right')), findsOneWidget);
    expect(tester.widget<TabRail>(find.byType(TabRail)).open, PanelTab.source);
    expect(
      find.descendant(
        of: find.byKey(const Key('window-right')),
        matching: headingOf(CompactBlockKind.processes),
      ),
      findsOneWidget,
    );
    final layout = opened.window.layout;
    expect(layout.left, isEmpty);
    expect(layout.tabMemory[layout.place], (
      tab: PanelTab.source,
      folded: false,
    ));
    // The move and the tab opened are one write.
    expect(opened.memory.writes.length, writes + 1);
    final written = WindowLayout.decode(opened.memory.writes.last)!;
    expect(written.tabMemory[noProjectPlace], (
      tab: PanelTab.source,
      folded: false,
    ));
    expect(written.blocksOf(PanelTab.source).last, CompactBlockKind.processes);
  });

  /// The side's narrowest, where a heading has no room to spare: the ⋯ is one
  /// more fixed child in a row that already holds the block's own control.
  final narrowest = WindowLayout.initial.copyWith(
    leftWidth: 220.0,
    rightWidth: 260.0,
  );

  /// The agents' side at its narrowest. The Sleep line under them is gone:
  /// «убери строку сна из панели агентов - достачно в строке статуса и в
  /// настройках» (the owner, 2026-11-11).
  testWidgets('the agents\' side draws without overflow at its minimum, with '
      'no Sleep line', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      layout: narrowest,
      snapshot: snapshotJson(),
    );

    expect(opened.window.layout.left, isEmpty);
    expect(find.byKey(const Key('sleep-choice')), findsNothing);
    expect(tester.getSize(find.byKey(const Key('window-left'))).width, 220.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every block of the right side at its minimum draws without '
      'overflow', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      layout: narrowest,
      snapshot: snapshotJson(),
    );

    for (final kind in opened.window.layout.blocksOf(PanelTab.health)) {
      expect(headingOf(kind), findsOneWidget, reason: kind.name);
    }
    expect(tester.getSize(find.byKey(const Key('window-right'))).width, 260.0);
    expect(tester.takeException(), isNull);
  });

  /// A block on the left folds by its heading, as one on the right does:
  /// the press opens none of the block's pages.
  testWidgets('a press on the heading of a block on the left folds it and '
      'opens no page', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      layout: WindowLayout.initial.carriedToLeft(CompactBlockKind.charts),
      snapshot: snapshotJson(),
    );

    opened.controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();

    await tester.tap(headingOf(CompactBlockKind.charts));
    await tester.pumpAndSettle();

    expect(opened.controller.section, DashboardSection.settings);
    expect(
      opened.window.layout.blockShut(CompactBlockKind.charts, null, const []),
      isTrue,
    );
    expect(opened.controller.settings.compactFolded, isEmpty);
  });

  // «дать выбор цвета всем блокам в панелях, по умолчанию серый, и, как
  // в беседе, возможность выбрать цвет сессии» (task 54, the owner,
  // 2026-12-01).
  testWidgets('a block\'s card offers the palette under the places, grey '
      'ringed; a colour taken paints the block, and the card stays open '
      'with the ring on it', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      snapshot: snapshotJson(),
    );
    const kind = CompactBlockKind.processes;
    Finder cell(String name) =>
        find.byKey(Key('block-colour-${kind.name}-$name'));
    AgentSign sign(String name) => tester
        .widget<AgentMark>(
          find.descendant(of: cell(name), matching: find.byType(AgentMark)),
        )
        .sign;
    final band = find.descendant(
      of: find.byKey(const ValueKey(kind)),
      matching: find.byKey(const ValueKey('block-band')),
    );
    final theme = Theme.of(tester.element(band));
    final brightness = theme.brightness;
    Color? bandColour() =>
        (tester.widget<DecoratedBox>(band).decoration as BoxDecoration).color;
    Color banded(SectionHue hue) =>
        headingBand(theme, sectionHueColour(hue, brightness));
    expect(bandColour(), banded(SectionHue.grey));

    final mouse = await offers(tester, kind);
    final card = find.byType(BlockHoverCard);
    expect(
      tester.getRect(cell('grey')).top,
      greaterThan(
        tester
            .getRect(
              find.descendant(
                of: card,
                matching: find.text(words.blockMenuToAgents),
              ),
            )
            .bottom,
      ),
      reason: 'under the places it can go to',
    );
    for (final hue in SectionHue.values) {
      expect(
        sign(hue.name),
        hue == SectionHue.grey ? AgentSign.swatchRing : AgentSign.swatch,
        reason: hue.name,
      );
    }
    expect(tester.getSize(cell('blue')), const Size(18, 14));
    expect(cell('session'), findsOneWidget);
    expect(cell('default'), findsNothing);
    // The review of 2026-12-02: the card is as wide as its widest line, the
    // strip as a rule, and «↺» coming and going widened and narrowed it
    // under the pointer. Here the places' words already widen the card to
    // its most: what the strip asks of it is what is measured.
    double asked() => tester
        .renderObject<RenderBox>(
          find.descendant(of: card, matching: find.byType(PaletteStrip)),
        )
        .getMaxIntrinsicWidth(double.infinity);
    final width = asked();

    await tester.tap(cell('blue'));
    await tester.pumpAndSettle();
    expect(opened.window.layout.blockColours, {
      kind: const DrawerColour.hue(SectionHue.blue),
    });
    expect(bandColour(), banded(SectionHue.blue));
    expect(card, findsOneWidget, reason: 'the card stays open');
    expect(sign('blue'), AgentSign.swatchRing);
    expect(sign('grey'), AgentSign.swatch);
    expect(cell('default'), findsOneWidget);
    expect(asked(), width, reason: '«↺» came');

    await tester.tap(cell('default'));
    await tester.pumpAndSettle();
    expect(opened.window.layout.blockColours, isEmpty);
    expect(bandColour(), banded(SectionHue.grey));
    expect(cell('default'), findsNothing);
    expect(asked(), width, reason: '«↺» went');
    await mouse?.removePointer();
  });

  testWidgets('a block that wears the session\'s colour wears that of the '
      'session the centre shows, and follows the centre', (tester) async {
    const my = '~/d/my';
    const tez = '~/d/tez';
    const kind = CompactBlockKind.processes;
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      layout: WindowLayout.initial
          .showing(DashboardSection.alerts, job: '975e0f1b')
          .withBlockColour(kind, const DrawerColour.session()),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'k1',
            name: 'kj',
            vendor: 'claude',
            jobId: '975e0f1b',
            cwd: my,
            cwdBasename: 'my',
          ),
          agentSessionJson(
            id: 't1',
            name: 'QR',
            vendor: 'claude',
            jobId: 'a1b2c3d4',
            cwd: tez,
            cwdBasename: 'tez',
          ),
          // A folder is a section of its own with two sessions in it.
          agentSessionJson(id: 'k2', name: 'solo', cwd: my, cwdBasename: 'my'),
          agentSessionJson(
            id: 't2',
            name: 'hotfix',
            cwd: tez,
            cwdBasename: 'tez',
          ),
        ],
        settings: settingsJson(
          sectionColours: [
            sectionColourJson(agentsFolderFold(my), 'violet'),
            sectionColourJson(agentsFolderFold(tez), 'red'),
          ],
          // Set apart, so that each folder is a section of its own.
          compactFolded: [agentsApartFold('~/d')],
        ),
      ),
    );
    final band = find.descendant(
      of: find.byKey(const ValueKey(kind)),
      matching: find.byKey(const ValueKey('block-band')),
    );
    final theme = Theme.of(tester.element(band));
    final brightness = theme.brightness;
    Color? bandColour() =>
        (tester.widget<DecoratedBox>(band).decoration as BoxDecoration).color;
    Color banded(SectionHue hue) => headingBand(
      theme,
      SectionPaint(hue: hue, step: 0, byOwner: true).colour(brightness),
    );
    String? scoped() => tester
        .widgetList<BlockColoursScope>(find.byType(BlockColoursScope))
        .map((scope) => scope.session)
        .toSet()
        .single;

    expect(scoped(), 'k1');
    expect(bandColour(), banded(SectionHue.violet));

    opened.controller.showConsole('a1b2c3d4');
    opened.consoles.conductor.open('a1b2c3d4');
    await tester.pumpAndSettle();
    expect(scoped(), 't1');
    expect(bandColour(), banded(SectionHue.red), reason: 'the centre moved');

    opened.controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    expect(scoped(), isNull);
    expect(
      bandColour(),
      headingBand(theme, defaultSectionPaint.colour(brightness)),
      reason: 'a page shows no session',
    );
  });

  // «добавь графикам, происшествиям и процессам возможность автоматически
  // менять цвет в зависимости от состояния машины: красный, оранжевый,
  // серый» (task 54, the owner, 2026-12-03); green a day, then «цвет блоков
  // в спокойном состоянии машины: вернуть серый. привести в соответствие
  // цвета блоков и значка в статусе» (task 85, the owner, 2026-12-04).
  testWidgets('the machine\'s triangle taken, the block goes orange, red and '
      'grey as the incidents open and close, grey while monitoring is off, '
      'the triangle and the status bar\'s incidents with it', (tester) async {
    // A hook waiting for the owner leaves the machine's colour alone: the
    // block is wired to the machine's state, the incidents' (the review of
    // task 54 by codex, 2026-12-03).
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'needsRepair',
          'reasons': ['hooksNotTrusted'],
          'config_path': '/Users/owner/.codex/hooks.json',
        },
      ],
    });
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      snapshot: snapshotJson(),
    );
    const kind = CompactBlockKind.processes;
    Finder cell(String name) =>
        find.byKey(Key('block-colour-${kind.name}-$name'));
    AgentMark mark(String name) => tester.widget<AgentMark>(
      find.descendant(of: cell(name), matching: find.byType(AgentMark)),
    );
    final band = find.descendant(
      of: find.byKey(const ValueKey(kind)),
      matching: find.byKey(const ValueKey('block-band')),
    );
    final theme = Theme.of(tester.element(band));
    final brightness = theme.brightness;
    Color? bandColour() =>
        (tester.widget<DecoratedBox>(band).decoration as BoxDecoration).color;
    Color banded(SectionHue hue) =>
        headingBand(theme, sectionHueColour(hue, brightness));
    TestGesture? hand;
    Future<void> incidents(List<Map<String, Object?>> open) async {
      helper.publish(snapshotJson(incidents: open));
      await tester.pumpAndSettle();
      // The incidents' block grew or shrank over the processes, and the
      // side laid itself out anew (task 427): their heading went from under
      // the still pointer, and its card with it. The pointer goes after it.
      final heading = tester.getCenter(headingOf(kind).first);
      if (hand case final hand? when cell('machine').evaluate().isEmpty) {
        await hand.moveTo(heading);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
      }
    }

    final status = find.byKey(const ValueKey('status-bar-incidents'));
    final statusTheme = Theme.of(tester.element(status));
    final quiet = statusBarQuiet(statusTheme);
    // The status bar's sign of the incidents in the colour the block wears:
    // the palette's red and orange, the bar's quiet grey for its grey. On
    // the light bar the red and orange of its neighbours' words (task 506).
    Color? statusColour() => tester
        .widget<AgentMark>(
          find.descendant(of: status, matching: find.byType(AgentMark)),
        )
        .color;
    final light = statusTheme.brightness == Brightness.light;
    Color statusOf(SectionHue hue) => switch (hue) {
      SectionHue.grey => quiet,
      SectionHue.red when light => MetricChart.hotWords(Brightness.light),
      SectionHue.orange when light => MetricChart.warmWords(Brightness.light),
      _ => sectionHueColour(hue, statusTheme.brightness),
    };

    Iterable<Color?> grounds() => tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: cell('machine'),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.color);
    final ground = sectionHueColour(
      SectionHue.grey,
      brightness,
    ).withValues(alpha: 0.25);

    expect(opened.controller.unshownHooks, isNotEmpty);
    final mouse = hand = await offers(tester, kind);
    expect(grounds(), isNot(contains(ground)));
    expect(mark('machine').sign, AgentSign.warning);
    expect(
      mark('machine').color,
      sectionHueColour(SectionHue.grey, brightness),
    );
    expect(statusColour(), quiet, reason: 'nothing open');
    // The review of 2026-12-03: a sixteenth cell in the first row wrapped
    // the strip in a card of its full width, a row of its own between the
    // two rows of colours.
    void inTwoRows() {
      final red = tester.getRect(cell('red'));
      expect(tester.getRect(cell('mutedRed')).top, red.bottom);
      expect(tester.getRect(cell('session')).top, red.top);
      expect(
        tester.getRect(cell('machine')).topLeft,
        tester.getRect(cell('session')).bottomLeft,
        reason: 'under the robot',
      );
      if (cell('default').evaluate().isNotEmpty) {
        expect(tester.getRect(cell('default')).top, red.top);
      }
    }

    inTwoRows();

    await tester.tap(cell('machine'));
    await tester.pumpAndSettle();
    expect(opened.window.layout.blockColours, {
      kind: const DrawerColour.machine(),
    });
    expect(bandColour(), banded(SectionHue.grey), reason: 'nothing open');
    expect(grounds(), contains(ground), reason: 'the triangle chosen');
    expect(cell('default'), findsOneWidget);
    inTwoRows();
    for (final hue in SectionHue.values) {
      expect(mark(hue.name).sign, AgentSign.swatch, reason: hue.name);
    }

    await incidents([incidentJson()]);
    expect(bandColour(), banded(SectionHue.orange));
    expect(
      mark('machine').color,
      sectionHueColour(SectionHue.orange, brightness),
    );
    expect(statusColour(), statusOf(SectionHue.orange));
    // Not the theme's amber or grey-blue it stood in before task 85.
    expect(statusColour(), isNot(statusTheme.colorScheme.tertiary));

    await incidents([incidentJson(severity: 'critical')]);
    expect(bandColour(), banded(SectionHue.red));
    expect(mark('machine').color, sectionHueColour(SectionHue.red, brightness));
    expect(statusColour(), statusOf(SectionHue.red));

    await incidents(const []);
    expect(bandColour(), banded(SectionHue.grey), reason: 'all closed');
    expect(
      mark('machine').color,
      sectionHueColour(SectionHue.grey, brightness),
    );
    expect(statusColour(), quiet, reason: 'all closed');

    // An incident left over in the snapshot of a machine not watched: the
    // block grey, and the status bar's sign with it.
    helper.publish(
      snapshotJson(
        settings: settingsJson(monitoringEnabled: false),
        incidents: [incidentJson(severity: 'critical')],
      ),
    );
    await tester.pumpAndSettle();
    expect(bandColour(), banded(SectionHue.grey), reason: 'not watched');
    expect(
      mark('machine').color,
      sectionHueColour(SectionHue.grey, brightness),
    );
    expect(statusColour(), quiet, reason: 'not watched');
    await mouse?.removePointer();
  });

  testWidgets('a block that does not tell of the machine has no triangle in '
      'its card', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: tall,
      snapshot: snapshotJson(),
    );
    final kind = opened.window.layout
        .blocksOf(PanelTab.health)
        .firstWhere(
          (kind) => blockTakesColour(kind) && !blockTakesMachine(kind),
        );

    final mouse = await offers(tester, kind);
    expect(
      find.byKey(Key('block-colour-${kind.name}-session')),
      findsOneWidget,
      reason: kind.name,
    );
    expect(
      find.byKey(Key('block-colour-${kind.name}-machine')),
      findsNothing,
      reason: kind.name,
    );
    await mouse?.removePointer();
  });
}
