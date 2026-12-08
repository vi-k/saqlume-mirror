import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// The blocks of the panel carried by the mouse, by their headings: the
/// owner's word of 2026-11-01, «перенос блоков панели мышкой».
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Finder heading(CompactBlockKind kind) =>
      find.byKey(ValueKey('block-carry-${kind.name}'));
  Finder block(CompactBlockKind kind) => find.byKey(ValueKey(kind));
  Finder side(WindowSide side) => find.byKey(ValueKey(side));

  /// Takes [kind] by its heading and carries it to [to], the button still
  /// down.
  Future<TestGesture> carry(
    WidgetTester tester,
    CompactBlockKind kind,
    Offset to,
  ) async {
    final from = tester.getCenter(heading(kind));
    final mouse = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await tester.pump();
    // Past the slop first, which tells a carry from a press.
    await mouse.moveBy(const Offset(0, 20));
    await tester.pump();
    await mouse.moveTo(to);
    await tester.pump();
    return mouse;
  }

  Future<WindowCase> open(WidgetTester tester) => openWindow(
    tester,
    helper,
    size: const Size(1400, 1600),
    snapshot: snapshotJson(),
  );

  testWidgets('carried over the upper half of a block, a block goes over '
      'it, and its copy shows there first', (tester) async {
    final opened = await open(tester);
    final over =
        tester.getRect(block(CompactBlockKind.charts)).topCenter +
        const Offset(0, 6);

    final mouse = await carry(tester, CompactBlockKind.devices, over);
    expect(find.byKey(const ValueKey('block-copy-charts')), findsOneWidget);
    await mouse.up();
    await tester.pumpAndSettle();

    expect(opened.window.layout.blocksOf(PanelTab.health).take(3), [
      CompactBlockKind.alerts,
      CompactBlockKind.devices,
      CompactBlockKind.charts,
    ]);
  });

  testWidgets('carried under the agents, a block goes to the left side, '
      'first under them', (tester) async {
    final opened = await open(tester);
    expect(opened.window.layout.left, isEmpty);

    final mouse = await carry(
      tester,
      CompactBlockKind.processes,
      tester.getCenter(block(CompactBlockKind.agents)),
    );
    expect(find.byKey(const ValueKey('block-copy-agents')), findsOneWidget);
    await mouse.up();
    await tester.pumpAndSettle();

    expect(opened.window.layout.left, [CompactBlockKind.processes]);
    expect(opened.window.layout.tabOf(CompactBlockKind.processes), isNull);
    expect(
      find.descendant(
        of: side(WindowSide.left),
        matching: block(CompactBlockKind.processes),
      ),
      findsOneWidget,
    );
  });

  testWidgets('let go below the last block, a block goes last on the side', (
    tester,
  ) async {
    final opened = await open(tester);
    final below =
        tester.getRect(side(WindowSide.right)).bottomCenter -
        const Offset(0, 20);

    final mouse = await carry(tester, CompactBlockKind.charts, below);
    expect(find.byKey(const ValueKey('block-copy-end')), findsOneWidget);
    await mouse.up();
    await tester.pumpAndSettle();

    expect(
      opened.window.layout.blocksOf(PanelTab.health).last,
      CompactBlockKind.charts,
    );
  });

  testWidgets('over itself, a block shows no copy and stays', (tester) async {
    final opened = await open(tester);
    final before = opened.window.layout.encode();

    final mouse = await carry(
      tester,
      CompactBlockKind.processes,
      tester.getCenter(block(CompactBlockKind.processes)),
    );
    expect(
      find.byWidgetPredicate(
        (widget) => '${widget.key}'.contains('block-copy-'),
      ),
      findsNothing,
    );
    await mouse.up();
    await tester.pumpAndSettle();

    expect(opened.window.layout.encode(), before);
  });

  /// A press, not a carry. On the right side the heading folds its block,
  /// the charts' as well — the owner's word of 2026-11-09, «по нажатию на
  /// заголовок графиков не перемещай в Обзор».
  testWidgets('a press on the heading that does not move still folds its '
      'block', (tester) async {
    helper.reply('set_panel_fold', {});
    final opened = await open(tester);
    opened.controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();

    await tester.tap(heading(CompactBlockKind.charts));
    await tester.pumpAndSettle();

    expect(
      helper.requests
          .lastWhere((request) => request.type == 'set_panel_fold')
          .payload,
      {'name': blockFold(CompactBlockKind.charts), 'folded': true},
    );
    expect(opened.controller.section, DashboardSection.settings);
  });
}
