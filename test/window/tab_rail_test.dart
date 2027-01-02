import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/block_carry.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_rail.dart';

/// How long a carried block is held over a tab's button to open it.
const _tabWait = Duration(milliseconds: 600);

void main() {
  const panel = Color(0xFF1E1E1E);

  Future<void> drawRail(
    WidgetTester tester, {
    List<PanelTab> tabs = const [
      PanelTab.health,
      PanelTab.source,
      PanelTab.tracker,
    ],
    PanelTab? open = PanelTab.health,
    ValueChanged<SidePanel>? onPress,
    Map<PanelTab, int> counts = const {},
  }) => tester.pumpWidget(
    MaterialApp(
      theme: saqlumeDarkTheme,
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            height: 400,
            child: TabRail(
              tabs: tabs,
              open: open,
              onPress: onPress ?? (_) {},
              counts: counts,
              panelColour: panel,
            ),
          ),
        ),
      ),
    ),
  );

  /// The colour [tab]'s button is filled with; null for none.
  Color? fillOf(WidgetTester tester, PanelTab tab) {
    for (final box in tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byKey(Key('tab-${tab.name}')),
        matching: find.byType(DecoratedBox),
      ),
    )) {
      if (box.decoration case BoxDecoration(:final color?)) return color;
    }
    return null;
  }

  testWidgets('a count shows on a button, zero shows nothing', (tester) async {
    await drawRail(
      tester,
      counts: {PanelTab.source: 12, PanelTab.tracker: 0, PanelTab.health: 0},
    );

    Finder badge(PanelTab tab) => find.descendant(
      of: find.byKey(Key('tab-${tab.name}')),
      matching: find.byKey(Key('tab-${tab.name}-count')),
    );
    expect(badge(PanelTab.source), findsOneWidget);
    expect(
      find.descendant(of: badge(PanelTab.source), matching: find.text('12')),
      findsOneWidget,
    );
    expect(badge(PanelTab.tracker), findsNothing);
    expect(badge(PanelTab.health), findsNothing);
    // The badge stays inside the button, which keeps its size.
    final button = tester.getRect(find.byKey(const Key('tab-source')));
    final plate = tester.getRect(badge(PanelTab.source));
    expect(button.contains(plate.center), isTrue);
    expect(button.height, 32);
    // In the lower right corner, a small plate: the owner's word of
    // 2026-11-07 «меньше размером. и перемести сверху вниз».
    expect(plate.center.dy, greaterThan(button.center.dy));
    expect(plate.center.dx, greaterThan(button.center.dx));
    expect(plate.height, 11);
  });

  testWidgets('the open tab is filled with the panel\'s colour and the '
      'others are not', (tester) async {
    await drawRail(tester, open: PanelTab.source);

    expect(fillOf(tester, PanelTab.source), panel);
    expect(fillOf(tester, PanelTab.health), isNull);
    expect(fillOf(tester, PanelTab.tracker), isNull);
    // Up to the column's left line, grown into the panel.
    expect(
      tester.getSize(find.byKey(const Key('tab-source'))).width,
      TabRail.width,
    );

    // A folded panel has no tab open.
    await drawRail(tester, open: null);
    for (final tab in [PanelTab.health, PanelTab.source, PanelTab.tracker]) {
      expect(fillOf(tester, tab), isNull, reason: tab.name);
    }
  });

  /// The design's open tab: no line on the panel's side, so it grows out of
  /// the panel, its outer corners round and the inner ones square.
  testWidgets('the open tab has no left line and rounds its right corners '
      'only', (tester) async {
    await drawRail(tester, open: PanelTab.source);

    final open = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byKey(const Key('tab-source')),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .singleWhere((decoration) => decoration.color == panel);
    final border = open.border! as Border;
    expect(border.left, BorderSide.none);
    expect(border.top, isNot(BorderSide.none));
    expect(border.right, isNot(BorderSide.none));
    expect(border.bottom, isNot(BorderSide.none));
    expect(
      open.borderRadius,
      const BorderRadius.horizontal(right: Radius.circular(6)),
    );
  });

  testWidgets('a press on a tab says which', (tester) async {
    final pressed = <SidePanel>[];
    await drawRail(tester, onPress: pressed.add);

    await tester.tap(find.byKey(const Key('tab-tracker')));
    await tester.tap(find.byKey(const Key('tab-health')));
    await tester.pump();

    expect(pressed, [PanelTab.tracker, PanelTab.health]);
  });

  /// The design of 2026-11-06, «Колонка кнопок»: the tooltip is the tab's
  /// name and its key of the View menu.
  testWidgets('a button\'s tooltip says its tab\'s name and its key', (
    tester,
  ) async {
    await drawRail(tester, tabs: PanelTab.values);

    String tip(PanelTab tab) => tester
        .widget<Tooltip>(
          find.descendant(
            of: find.byKey(Key('tab-${tab.name}')),
            matching: find.byType(Tooltip),
          ),
        )
        .message!;
    expect(tip(PanelTab.tracker), 'Tracker (⌃⌘T)');
    expect(tip(PanelTab.health), 'Health (⌃⌘H)');
    expect(tip(PanelTab.source), 'Source Control (⌃⌘G)');
    expect(tip(PanelTab.changes), 'Changes (⌃⌘C)');
  });

  group('a block carried over a button', () {
    const carried = CompactBlockKind.devices;

    /// The rail with a block to carry beside it, and what the rail told.
    Future<
      ({List<(CompactBlockKind, SidePanel)> dropped, List<SidePanel> sprung})
    >
    drawWithBlock(
      WidgetTester tester, {
      bool Function(CarriedBlock carried, SidePanel tab)? takesBlock,
      Set<PanelTab> shut = const {},
      ValueListenable<bool>? railShown,
      WindowValues values = const WindowValues(),
    }) async {
      final dropped = <(CompactBlockKind, SidePanel)>[];
      final sprung = <SidePanel>[];
      await tester.pumpWidget(
        WindowValuesScope(
          values: values,
          child: MaterialApp(
            theme: saqlumeDarkTheme,
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Draggable<CarriedBlock>(
                    data: CarriedBlock(
                      carried,
                      from: null,
                      placed: const SizedBox(),
                    ),
                    feedback: const SizedBox(width: 20, height: 20),
                    // Coloured, or nothing under the pointer takes the press.
                    child: const ColoredBox(
                      key: Key('block'),
                      color: Colors.blueGrey,
                      child: SizedBox(width: 100, height: 40),
                    ),
                  ),
                  const Spacer(),
                  ValueListenableBuilder(
                    valueListenable: railShown ?? ValueNotifier(true),
                    builder: (context, shown, _) => SizedBox(
                      height: 400,
                      child: shown
                          ? TabRail(
                              tabs: PanelTab.values,
                              open: PanelTab.health,
                              onPress: (_) {},
                              panelColour: panel,
                              onDropBlock: (carried, tab) =>
                                  dropped.add((carried.kind, tab)),
                              takesBlock: takesBlock,
                              shut: shut,
                              onSpring: sprung.add,
                            )
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      return (dropped: dropped, sprung: sprung);
    }

    Future<TestGesture> carryTo(WidgetTester tester, PanelTab tab) async {
      final mouse = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('block'))),
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await tester.pump();
      await mouse.moveBy(const Offset(20, 0));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(find.byKey(Key('tab-${tab.name}'))));
      await tester.pump();
      return mouse;
    }

    Finder aimed(PanelTab tab) => find.byKey(Key('tab-${tab.name}-aimed'));

    testWidgets('lights the button, and let go there goes to its tab', (
      tester,
    ) async {
      final told = await drawWithBlock(tester);

      final mouse = await carryTo(tester, PanelTab.tracker);
      expect(aimed(PanelTab.tracker), findsOneWidget);
      expect(aimed(PanelTab.source), findsNothing);
      await mouse.up();
      await tester.pump();

      expect(told.dropped, [(carried, PanelTab.tracker)]);
      expect(told.sprung, isEmpty);
      expect(aimed(PanelTab.tracker), findsNothing);
    });

    testWidgets('lights no button whose tab it would not change, and let go '
        'there tells nothing', (tester) async {
      final told = await drawWithBlock(
        tester,
        takesBlock: (kind, tab) => tab != PanelTab.health,
      );

      final mouse = await carryTo(tester, PanelTab.health);
      expect(aimed(PanelTab.health), findsNothing);
      await mouse.up();
      await tester.pump();

      expect(told.dropped, isEmpty);
    });

    testWidgets('pointer.tab_wait: held for as long as it says', (
      tester,
    ) async {
      final told = await drawWithBlock(
        tester,
        values: WindowValues.fromJson({'pointer.tab_wait': 1500})!,
      );
      final mouse = await carryTo(tester, PanelTab.source);
      await tester.pump(const Duration(milliseconds: 1400));
      expect(told.sprung, isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      expect(told.sprung, [PanelTab.source]);
      await mouse.up();
      await tester.pump();
    });

    testWidgets('held for ${_tabWait.inMilliseconds} ms, opens '
        'its tab, once', (tester) async {
      final told = await drawWithBlock(tester);

      final mouse = await carryTo(tester, PanelTab.source);
      await tester.pump(_tabWait);
      expect(told.sprung, [PanelTab.source]);
      await tester.pump(_tabWait * 2);
      expect(told.sprung, [PanelTab.source]);

      await mouse.moveTo(tester.getCenter(find.byKey(const Key('block'))));
      await mouse.up();
      await tester.pump();
      expect(told.dropped, isEmpty);
    });

    // «на вкладку трекера, если трекера нет, переносить блоки нельзя» (the
    // owner, 2026-12-27, task 588).
    testWidgets('neither lights nor opens a tab shut to blocks, held there '
        'and let go', (tester) async {
      final told = await drawWithBlock(tester, shut: {PanelTab.tracker});

      final mouse = await carryTo(tester, PanelTab.tracker);
      expect(aimed(PanelTab.tracker), findsNothing);
      await tester.pump(_tabWait * 2);
      expect(told.sprung, isEmpty);
      await mouse.up();
      await tester.pump();
      expect(told.dropped, isEmpty);
    });

    testWidgets('passing quicker, opens nothing', (tester) async {
      final told = await drawWithBlock(tester);

      final mouse = await carryTo(tester, PanelTab.source);
      await tester.pump(_tabWait - const Duration(milliseconds: 1));
      await mouse.moveTo(tester.getCenter(find.byKey(const Key('block'))));
      await tester.pump(_tabWait);
      expect(told.sprung, isEmpty);

      // Let go before the time is up, it opens nothing either.
      await mouse.moveTo(
        tester.getCenter(find.byKey(const Key('tab-tracker'))),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await mouse.up();
      await tester.pump(_tabWait);
      expect(told.sprung, isEmpty);
      expect(told.dropped, [(carried, PanelTab.tracker)]);
    });

    /// The rail goes — the window narrowed past it, say — while a block
    /// waits on a button: the time it waited opens nothing.
    testWidgets('the rail gone while a block waits on a button, opens '
        'nothing', (tester) async {
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      final told = await drawWithBlock(tester, railShown: shown);

      final mouse = await carryTo(tester, PanelTab.source);
      await tester.pump(_tabWait ~/ 2);
      shown.value = false;
      await tester.pump();
      expect(find.byType(TabRail), findsNothing);
      await tester.pump(_tabWait * 2);
      expect(told.sprung, isEmpty);

      await mouse.up();
      await tester.pump();
      expect(told.dropped, isEmpty);
    });

    /// The changes hold no blocks: their button is no place to carry one to.
    testWidgets('the changes\' button takes none and opens for none', (
      tester,
    ) async {
      final told = await drawWithBlock(tester);

      final mouse = await carryTo(tester, PanelTab.changes);
      expect(aimed(PanelTab.changes), findsNothing);
      await tester.pump(_tabWait * 2);
      await mouse.up();
      await tester.pump();

      expect(told.sprung, isEmpty);
      expect(told.dropped, isEmpty);
    });
  });
}
