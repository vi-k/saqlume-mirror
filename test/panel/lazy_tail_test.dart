import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/lazy_tail.dart';

/// The owner's word of 2026-11-09: «выводи их без ограничений, но с ленивой
/// подгрузкой».
void main() {
  late int told;
  final scroll = ScrollController();

  setUp(() => told = 0);

  Widget list({int length = 1, double above = 2000, bool? folded}) {
    Widget tail = LazyTail(length: length, onNear: () => told++);
    if (folded != null) {
      tail = BlockFold(
        folded: folded,
        onFold: ({required folded}) {},
        child: tail,
      );
    }
    return MaterialApp(
      home: ListView(
        controller: scroll,
        // In one child with the rows above it, as a block stands in the
        // side's list: laid out with them, far below the view as it may be.
        children: [
          Column(
            children: [
              SizedBox(height: above),
              tail,
            ],
          ),
          const SizedBox(height: 50),
        ],
      ),
    );
  }

  testWidgets('says nothing while its place is far below the view, and '
      'once as it comes near', (tester) async {
    await tester.pumpWidget(list());
    await tester.pump();
    expect(told, 0);

    // The view is 600 high: the place 2000 down is 400 under its bottom at
    // a scroll of 1000.
    scroll.jumpTo(900);
    await tester.pump();
    expect(told, 0);
    scroll.jumpTo(1000 + LazyTail.reach - 400);
    await tester.pump();
    expect(told, 1);
    scroll.jumpTo(1300);
    await tester.pump();
    expect(told, 1);
  });

  testWidgets('a list grown under its place asks again while it is still '
      'near', (tester) async {
    await tester.pumpWidget(list(above: 100));
    await tester.pump();
    expect(told, 1);
    await tester.pumpWidget(list(above: 200, length: 2));
    await tester.pump();
    expect(told, 2);
    await tester.pumpWidget(list(above: 200, length: 2));
    await tester.pump();
    expect(told, 2);
  });

  testWidgets('under a folded block it asks nothing, and asks once the '
      'block opens', (tester) async {
    await tester.pumpWidget(list(above: 100, folded: true));
    await tester.pump();
    expect(told, 0);
    await tester.pumpWidget(list(above: 100, folded: false));
    await tester.pump();
    expect(told, 1);
  });

  testWidgets('with no scrolled view around it, it asks at once', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [LazyTail(length: 1, onNear: () => told++)]),
      ),
    );
    await tester.pump();
    expect(told, 1);
  });
}
