import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/side_fit.dart';

/// How a side that does not scroll shares its height among its blocks: the
/// owner's word of 2026-11-09, `docs/records/2026-11-09-panel-fit-design.md`.
void main() {
  FitAsk rigid(double natural) =>
      (role: FitRole.rigid, natural: natural, head: natural);
  FitAsk greedy(double natural, {double head = 20}) =>
      (role: FitRole.greedy, natural: natural, head: head);
  FitAsk shared(double natural, {double head = 20}) =>
      (role: FitRole.shared, natural: natural, head: head);

  group('fitHeights', () {
    test('blocks that fit stand as tall as they are', () {
      expect(
        fitHeights([rigid(50), shared(100), shared(80)], 400, floorRows: 40),
        [50, 100, 80],
      );
    });

    test('a short list is drawn whole and the long ones share the rest '
        'evenly', () {
      // 1000 - 100 = 900 for three lists: 80 whole, 410 each to the long ones.
      expect(
        fitHeights(
          [rigid(100), shared(600), shared(80), shared(1000)],
          1000,
          floorRows: 40,
        ),
        [100, closeTo(410, 0.01), 80, closeTo(410, 0.01)],
      );
    });

    test('the agents take all they need and the lists share what is left', () {
      expect(
        fitHeights([greedy(500), shared(600), shared(600)], 900, floorRows: 40),
        [500, closeTo(200, 0.01), closeTo(200, 0.01)],
      );
    });

    test('agents taller than the side leave the lists their heads', () {
      expect(
        fitHeights(
          [rigid(30), greedy(2000), shared(600, head: 25), shared(300)],
          500,
          floorRows: 40,
        ),
        [30, 425, 25, 20],
      );
    });

    test('a list keeps its head and two rows under the even level', () {
      // A tall head: its floor, 140, stands over the level of 70 the other
      // one gets.
      expect(
        fitHeights([shared(600), shared(600, head: 100)], 210, floorRows: 40),
        [closeTo(70, 0.01), 140],
      );
    });

    test('floors that do not fit fold the lists to their heads from the '
        'bottom up', () {
      expect(
        fitHeights([shared(600), shared(600), shared(600)], 140, floorRows: 40),
        [60, 60, 20],
      );
    });
  });

  /// The scrollbars under [of]. On the Mac a [Scrollbar] builds a subclass
  /// of [RawScrollbar], which `find.byType(RawScrollbar)` does not see.
  Finder barsIn(Finder of) => find.descendant(
    of: of,
    matching: find.byWidgetPredicate((widget) => widget is RawScrollbar),
  );

  /// A list sixty points tall over twenty rows, with a scrollbar of its own
  /// on the Mac: a view standing inside a block's rows.
  Widget innerList() => SizedBox(
    key: const ValueKey('inner'),
    height: 60,
    child: ListView(
      children: [
        for (var i = 0; i < 20; i++)
          SizedBox(height: 20, child: Text('inner $i')),
      ],
    ),
  );

  /// A turn of the mouse wheel over [at].
  Future<void> wheel(WidgetTester tester, Offset at) async {
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 60)));
    await tester.pumpAndSettle();
  }

  group('SideFit', () {
    Widget block(String title, int rows, FitSlot slot) => BlockFit(
      key: ValueKey(title),
      slot: slot,
      child: CompactBlock(
        title: title,
        empty: '',
        rows: [
          for (var i = 0; i < rows; i++)
            CompactRow(key: ValueKey('$title-$i'), label: '$title $i'),
        ],
      ),
    );

    Future<void> side(
      WidgetTester tester,
      List<(String, int, FitSlot)> blocks, {
      double height = 400,
      bool frozen = false,
      FitSlot? holding,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 280,
              height: height,
              child: SideFit(
                slots: [for (final (_, _, slot) in blocks) slot],
                frozen: frozen,
                holding: holding,
                floorRows: 2 * oneRowHeight,
                children: [
                  for (final (title, rows, slot) in blocks)
                    block(title, rows, slot),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('every block of a side too short for them stands in it, the '
        'long ones alike', (tester) async {
      final slots = [for (var i = 0; i < 3; i++) FitSlot(FitRole.shared)];
      await side(tester, [
        ('First', 40, slots[0]),
        ('Second', 3, slots[1]),
        ('Third', 40, slots[2]),
      ]);
      await tester.pumpAndSettle();

      for (final title in ['First', 'Second', 'Third']) {
        expect(
          tester.getBottomLeft(find.byKey(ValueKey(title))).dy,
          lessThanOrEqualTo(400),
          reason: '$title in the side',
        );
      }
      // The short one whole, the long ones even and scrolling.
      expect(find.text('Second 2').hitTestable(), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('First'))).height,
        tester.getSize(find.byKey(const ValueKey('Third'))).height,
      );
      final rows = find.descendant(
        of: find.byKey(const ValueKey('First')),
        matching: find.byKey(const ValueKey('block-rows')),
      );
      // No air under the blocks: the side is theirs to its bottom, a row
      // at an edge cut there. The owner, 2026-11-29: «да, убери во всех
      // панелях».
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('Third'))).dy,
        closeTo(400, 0.5),
      );
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: rows, matching: find.byType(Scrollable)),
      );
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      // Nor a fade over the row cut there, its ground read as air: «кажется,
      // у блоков есть fading внизу. убери» (the owner, 2026-11-29).
      expect(
        find.descendant(
          of: rows,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).gradient != null,
          ),
        ),
        findsNothing,
      );
    });

    // The owner on 2026-11-29: «файлы, когда их много, выходят за рамки
    // панели - если добавить другой блок, его не видно. правило на все
    // панели такое: все блоки должно быть видно».
    testWidgets('the block under the pointer grows into the air and no '
        'further: rows past it scroll, the blocks under it in sight', (
      tester,
    ) async {
      final slots = [FitSlot(FitRole.shared), FitSlot(FitRole.shared)];
      await side(tester, [('First', 3, slots[0]), ('Second', 3, slots[1])]);
      await tester.pumpAndSettle();
      final second = tester.getTopLeft(find.byKey(const ValueKey('Second')));

      for (final rows in [3, 40, 60]) {
        await side(
          tester,
          [('First', rows, slots[0]), ('Second', 3, slots[1])],
          frozen: true,
          holding: slots[0],
        );
        await tester.pumpAndSettle();
      }
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('Second'))).dy,
        lessThanOrEqualTo(400),
      );
      // Down into the air under it, the rest of First's rows scrolling.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('Second'))).dy,
        greaterThan(second.dy),
      );
      final rows = find.descendant(
        of: find.byKey(const ValueKey('First')),
        matching: find.byKey(const ValueKey('block-rows')),
      );
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: rows, matching: find.byType(Scrollable)),
      );
      expect(scroll.position.maxScrollExtent, greaterThan(0));
    });

    testWidgets('a held side keeps every block where it stands, rows coming '
        'or going', (tester) async {
      final slots = [FitSlot(FitRole.shared), FitSlot(FitRole.shared)];
      await side(tester, [('First', 3, slots[0]), ('Second', 3, slots[1])]);
      await tester.pumpAndSettle();
      final second = tester.getTopLeft(find.byKey(const ValueKey('Second')));

      await side(tester, [
        ('First', 3, slots[0]),
        ('Second', 3, slots[1]),
      ], frozen: true);
      await side(tester, [
        ('First', 9, slots[0]),
        ('Second', 3, slots[1]),
      ], frozen: true);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const ValueKey('Second'))), second);
      await side(tester, [
        ('First', 1, slots[0]),
        ('Second', 3, slots[1]),
      ], frozen: true);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const ValueKey('Second'))), second);

      // Let go, the first stands as tall as it is again.
      await side(tester, [('First', 9, slots[0]), ('Second', 3, slots[1])]);
      await tester.pumpAndSettle();
      expect(find.text('First 8').hitTestable(), findsOneWidget);
    });

    // The owner, 2026-12-01: «при скролле в трекере на самый верх
    // происходит отскок от верхнего края. чем больше скорость скролли, тем
    // на большее расстояние отскакивает» — the list stopped under the edge,
    // its top row half hidden. A block's rows are laid out again while they
    // spring back, as a row under the pointer lights up; that layout put the
    // overscroll on the edge at once, and the spring's speed flung the list
    // on from there.
    for (final speed in [3000.0, 6000.0]) {
      testWidgets('rows flung past the top come back to it though laid out '
          'again on the way (at $speed px/s)', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final slots = [FitSlot(FitRole.shared), FitSlot(FitRole.shared)];
        var rows = 40;
        Future<void> pumpSide() =>
            side(tester, [('First', rows, slots[0]), ('Second', 40, slots[1])]);
        await pumpSide();
        await tester.pumpAndSettle();
        final block = find.descendant(
          of: find.byKey(const ValueKey('First')),
          matching: find.byKey(const ValueKey('block-rows')),
        );
        final scroll = tester.state<ScrollableState>(
          find.descendant(of: block, matching: find.byType(Scrollable)),
        );
        scroll.position.jumpTo(60);
        await tester.pump();

        final at = tester.getCenter(block);
        final pad = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await pad.panZoomStart(at);
        var pan = Offset.zero;
        for (var i = 0; i < 6; i++) {
          pan += Offset(0, speed * 0.008);
          await tester.pump(const Duration(milliseconds: 8));
          await pad.panZoomUpdate(at, pan: pan);
        }
        await pad.panZoomEnd();
        var least = double.infinity;
        var last = scroll.position.pixels;
        var laidOut = false;
        for (var i = 0; i < 120; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final now = scroll.position.pixels;
          least = math.min(least, now);
          if (!laidOut && now < -1 && now > last) {
            // On the way back to the edge: a row more, the rows laid out
            // again.
            laidOut = true;
            rows = 41;
            await pumpSide();
          }
          last = now;
        }
        await tester.pumpAndSettle();

        expect(laidOut, isTrue, reason: 'laid out again on the way back');
        expect(least, lessThan(0), reason: 'flung past the top');
        expect(scroll.position.pixels, 0);
      });
    }

    // Task 286, the owner on 2026-12-13: «убрать полосы прокрутки в блоках
    // панели», asked where to keep one: «убрать во всех блоках».
    testWidgets('a block scrolls its rows with no scrollbar of its own, a '
        'view inside them keeping its own', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final slots = [FitSlot(FitRole.shared), FitSlot(FitRole.shared)];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 280,
                height: 400,
                child: SideFit(
                  slots: slots,
                  frozen: false,
                  floorRows: 2 * oneRowHeight,
                  children: [
                    BlockFit(
                      key: const ValueKey('First'),
                      slot: slots[0],
                      child: CompactBlock.body(
                        title: 'First',
                        body: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            innerList(),
                            for (var i = 0; i < 40; i++)
                              SizedBox(height: 20, child: Text('First $i')),
                          ],
                        ),
                      ),
                    ),
                    block('Second', 40, slots[1]),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rows = find.descendant(
        of: find.byKey(const ValueKey('First')),
        matching: find.byKey(const ValueKey('block-rows')),
      );
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: rows, matching: find.byType(Scrollable)).first,
      );

      await wheel(tester, tester.getCenter(find.text('First 3')));

      expect(scroll.position.pixels, greaterThan(0), reason: 'scrolled');
      expect(
        barsIn(rows),
        findsOneWidget,
        reason: "the inner list's alone, none of the block's",
      );
      expect(barsIn(find.byKey(const ValueKey('inner'))), findsOneWidget);
      expect(
        barsIn(
          find.descendant(
            of: find.byKey(const ValueKey('Second')),
            matching: find.byKey(const ValueKey('block-rows')),
          ),
        ),
        findsNothing,
      );
    });

    // A thousand archived tasks in the tracker block build the few in view
    // (task 82, `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`).
    group('FitRows.slivers', () {
      /// A block titled [title] twenty points tall over [rows] rows twenty
      /// points tall, built as they show; each built goes to [built].
      Widget lazy(String title, int rows, FitSlot slot, Set<int> built) =>
          BlockFit(
            key: ValueKey(title),
            slot: slot,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(height: 20, child: Text(title)),
                FitRows.slivers(
                  slot: slot,
                  slivers: [
                    SliverList.builder(
                      itemCount: rows,
                      itemBuilder: (context, at) {
                        built.add(at);
                        return SizedBox(
                          key: ValueKey('$title-$at'),
                          height: 20,
                          child: Text('$title $at'),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          );

      Future<void> pumpSide(
        WidgetTester tester,
        List<FitSlot> slots,
        List<Widget> blocks,
      ) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 280,
                height: 400,
                child: SideFit(
                  slots: slots,
                  frozen: false,
                  floorRows: 2 * oneRowHeight,
                  children: blocks,
                ),
              ),
            ),
          ),
        ),
      );

      /// The rows of [title] standing in the tree now.
      int standing(String title) => find
          .byWidgetPredicate(
            (widget) =>
                widget is SizedBox &&
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith('$title-'),
          )
          .evaluate()
          .length;

      testWidgets('lazy rows shorter than the room are drawn whole and tell '
          'their height', (tester) async {
        final slots = [FitSlot(FitRole.shared), FitSlot(FitRole.shared)];
        final built = <int>{};
        await pumpSide(tester, slots, [
          lazy('Lazy', 5, slots[0], built),
          block('Other', 40, slots[1]),
        ]);
        await tester.pumpAndSettle();

        expect(
          tester.getSize(find.byKey(const ValueKey('Lazy'))).height,
          20 + 5 * 20,
          reason: 'whole, the heading and its five rows',
        );
        expect(find.text('Lazy 4').hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(find.byKey(const ValueKey('Other'))).dy,
          closeTo(400, 0.5),
          reason: 'the rest is the long one',
        );
      });

      testWidgets('lazy rows longer than the room build only what shows', (
        tester,
      ) async {
        final slots = [FitSlot(FitRole.shared), FitSlot(FitRole.shared)];
        final built = <int>{};
        await pumpSide(tester, slots, [
          lazy('Lazy', 1000, slots[0], built),
          block('Other', 3, slots[1]),
        ]);
        await tester.pumpAndSettle();

        expect(built.length, lessThan(60), reason: 'not the thousand');
        expect(find.text('Other 2').hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(find.byKey(const ValueKey('Other'))).dy,
          closeTo(400, 0.5),
          reason: 'the lazy one takes the rest, as tall as it would be',
        );
        final scroll = tester.state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('Lazy')),
            matching: find.byType(Scrollable),
          ),
        );
        expect(
          scroll.position.maxScrollExtent,
          greaterThan(10000),
          reason: 'the rows not built estimated',
        );

        for (var i = 0; i < 5; i++) {
          scroll.position.jumpTo(scroll.position.maxScrollExtent);
          await tester.pump();
        }
        expect(find.text('Lazy 999').hitTestable(), findsOneWidget);
        expect(standing('Lazy'), lessThan(60), reason: 'at the end too');
      });

      // Task 286: the Backlog, the Deferred and the Archive scroll here.
      testWidgets('lazy rows scroll with no scrollbar of their own, a view '
          'inside them keeping its own', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final slots = [FitSlot(FitRole.shared), FitSlot(FitRole.shared)];
        await pumpSide(tester, slots, [
          BlockFit(
            key: const ValueKey('Lazy'),
            slot: slots[0],
            child: FitRows.slivers(
              slot: slots[0],
              slivers: [
                SliverList.builder(
                  itemCount: 1000,
                  itemBuilder: (context, at) => at == 5
                      ? innerList()
                      : SizedBox(height: 20, child: Text('Lazy $at')),
                ),
              ],
            ),
          ),
          block('Other', 40, slots[1]),
        ]);
        await tester.pumpAndSettle();
        final lazyBlock = find.byKey(const ValueKey('Lazy'));
        final scroll = tester.state<ScrollableState>(
          find
              .descendant(of: lazyBlock, matching: find.byType(Scrollable))
              .first,
        );

        await wheel(tester, tester.getCenter(find.text('Lazy 2')));

        expect(scroll.position.pixels, greaterThan(0), reason: 'scrolled');
        expect(
          barsIn(lazyBlock),
          findsOneWidget,
          reason: "the inner list's alone, none of the window's",
        );
        expect(barsIn(find.byKey(const ValueKey('inner'))), findsOneWidget);
      });
    });
  });
}
