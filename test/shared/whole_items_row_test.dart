import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/shared/whole_items_row.dart';

/// Paints nothing, and counts its paints into [painted] under [name].
final class _Counting extends CustomPainter {
  _Counting(this.name, this.painted);

  final String name;
  final Map<String, int> painted;

  @override
  void paint(Canvas canvas, Size size) =>
      painted[name] = (painted[name] ?? 0) + 1;

  @override
  bool shouldRepaint(_Counting oldDelegate) => true;
}

/// A child [width] wide and [height] high, named [name] to VoiceOver, that
/// counts its presses into [pressed] and its paints into [painted].
Widget box(
  String name,
  double width, {
  double height = 10,
  List<String>? pressed,
  Map<String, int>? painted,
}) => GestureDetector(
  key: ValueKey(name),
  behavior: HitTestBehavior.opaque,
  onTap: () => pressed?.add(name),
  child: Semantics(
    label: name,
    child: CustomPaint(
      painter: _Counting(name, painted ?? {}),
      child: SizedBox(width: width, height: height),
    ),
  ),
);

void main() {
  /// The row given [width]: a lead of 3, its children of 40, 30 and 20,
  /// a tail of 5, and an empty one of 7, at the top left of the view.
  Future<void> draw(
    WidgetTester tester,
    double width, {
    List<String>? pressed,
    Map<String, int>? painted,
    List<String> children = const ['a', 'b', 'c'],
  }) {
    const widths = {'a': 40.0, 'b': 30.0, 'c': 20.0};
    return tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: WholeItemsRow(
              lead: box('lead', 3, pressed: pressed, painted: painted),
              tail: box(
                'tail',
                5,
                height: 4,
                pressed: pressed,
                painted: painted,
              ),
              empty: box('empty', 7, pressed: pressed, painted: painted),
              children: [
                for (final name in children)
                  box(
                    name,
                    widths[name]!,
                    height: name == 'b' ? 20 : 10,
                    pressed: pressed,
                    painted: painted,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  RenderWholeItemsRow row(WidgetTester tester) =>
      tester.renderObject(find.byType(WholeItemsRow));

  Rect at(WidgetTester tester, String name) =>
      tester.getRect(find.byKey(ValueKey(name)));

  testWidgets('lays every child out in a row between the lead and the tail, '
      'centred across, when all fit', (tester) async {
    await draw(tester, 200);
    expect(row(tester).shownCount, 3);
    expect(row(tester).size, const Size(98, 20));
    expect(at(tester, 'lead'), const Rect.fromLTWH(0, 5, 3, 10));
    expect(at(tester, 'a'), const Rect.fromLTWH(3, 5, 40, 10));
    expect(at(tester, 'b'), const Rect.fromLTWH(43, 0, 30, 20));
    expect(at(tester, 'c'), const Rect.fromLTWH(73, 5, 20, 10));
    expect(at(tester, 'tail'), const Rect.fromLTWH(93, 8, 5, 4));
  });

  testWidgets('leaves out the children from the first that does not fit '
      'whole with the lead and the tail', (tester) async {
    // 3 + 40 + 30 + 20 + 5 is 98: one short of it, c goes, and a and b
    // with the lead and the tail need 78.
    await draw(tester, 97);
    expect(row(tester).shownCount, 2);
    expect(row(tester).size, const Size(78, 20));
    expect(at(tester, 'tail').left, 73);

    await draw(tester, 77);
    expect(row(tester).shownCount, 1);
    expect(row(tester).size, const Size(48, 10), reason: 'b was the tallest');
    expect(at(tester, 'tail'), const Rect.fromLTWH(43, 3, 5, 4));
  });

  testWidgets('shows the empty one alone when not even the first child '
      'fits, and with no children', (tester) async {
    await draw(tester, 47);
    expect(row(tester).shownCount, 0);
    expect(row(tester).size, const Size(7, 10));
    expect(at(tester, 'empty'), const Rect.fromLTWH(0, 0, 7, 10));

    await draw(tester, 200, children: const []);
    expect(row(tester).shownCount, 0);
    expect(row(tester).size, const Size(7, 10));
  });

  testWidgets('paints only what it shows, and says so', (tester) async {
    final painted = <String, int>{};
    await draw(tester, 77, painted: painted);
    expect(painted.keys.toSet(), {'lead', 'a', 'tail'});
    final render = row(tester);
    bool paints(String name) => render.paintsChild(
      tester.renderObject<RenderBox>(find.byKey(ValueKey(name))),
    );
    expect(paints('a'), isTrue);
    expect(paints('tail'), isTrue);
    expect(paints('b'), isFalse);
    expect(paints('empty'), isFalse);

    painted.clear();
    await draw(tester, 47, painted: painted);
    expect(painted.keys.toSet(), {'empty'});
  });

  testWidgets('neither hits nor reads out a child left out', (tester) async {
    final pressed = <String>[];
    final semantics = tester.ensureSemantics();
    await draw(tester, 97, pressed: pressed);
    expect(find.bySemanticsLabel('a'), findsOneWidget);
    expect(find.bySemanticsLabel('b'), findsOneWidget);
    expect(find.bySemanticsLabel('tail'), findsOneWidget);
    expect(find.bySemanticsLabel('c'), findsNothing);
    expect(find.bySemanticsLabel('empty'), findsNothing);

    // Every child shown takes its own press, though c and the empty one,
    // never placed, stand at the row's start where the lead and a are.
    await tester.tapAt(const Offset(1, 7));
    await tester.tapAt(const Offset(10, 7));
    await tester.tapAt(const Offset(50, 10));
    await tester.tapAt(const Offset(75, 10));
    expect(pressed, ['lead', 'a', 'b', 'tail']);
    semantics.dispose();
  });

  testWidgets('measures by dry layout and intrinsics what it lays out', (
    tester,
  ) async {
    await draw(tester, 97);
    final render = row(tester);
    expect(
      render.getDryLayout(const BoxConstraints(maxWidth: 97, maxHeight: 50)),
      const Size(78, 20),
    );
    expect(
      render.getDryLayout(const BoxConstraints(maxWidth: 47, maxHeight: 50)),
      const Size(7, 10),
    );
    expect(render.getMaxIntrinsicWidth(50), 98);
    expect(render.getMinIntrinsicWidth(50), 7, reason: 'the empty one');
    expect(render.getMaxIntrinsicHeight(200), 20);
    expect(
      render.getMaxIntrinsicHeight(48),
      10,
      reason: 'b, the tallest, does not fit in 48',
    );
    expect(render.getMinIntrinsicHeight(48), 10);

    await draw(tester, 200, children: const []);
    expect(row(tester).getMaxIntrinsicWidth(50), 7);
  });
}
