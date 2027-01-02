import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/shared/shorter_beside.dart';
import 'package:saqlume/window/status_bar_row.dart';

/// Paints nothing, and counts its paints into [painted] under [name].
final class _Counting extends CustomPainter {
  _Counting(this.name, this.painted);

  final String name;
  final Set<String> painted;

  @override
  void paint(Canvas canvas, Size size) => painted.add(name);

  @override
  bool shouldRepaint(_Counting oldDelegate) => true;
}

void main() {
  final pressed = <String>[];
  final painted = <String>{};
  setUp(() {
    pressed.clear();
    painted.clear();
  });

  Widget box(String name, double? width, {double height = 10}) =>
      GestureDetector(
        key: ValueKey(name),
        behavior: HitTestBehavior.opaque,
        onTap: () => pressed.add(name),
        child: Semantics(
          label: name,
          child: CustomPaint(
            painter: _Counting(name, painted),
            child: SizedBox(width: width, height: height),
          ),
        ),
      );

  const kinds = {
    'chip': (20.0, StatusBarLeave.never),
    'heat': (10.0, StatusBarLeave.never),
    'saving': (30.0, StatusBarLeave.last),
    'c1': (40.0, StatusBarLeave.first),
    'c2': (50.0, StatusBarLeave.first),
    'c3': (15.0, StatusBarLeave.first),
  };

  /// The row given [width], its dots of 4, at the top left of the view.
  Future<void> draw(
    WidgetTester tester,
    double width,
    List<String> items, {
    bool line = true,
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          height: 20,
          child: StatusBarRow(
            line: line ? box('line', null) : null,
            items: [
              for (final name in items)
                (child: box(name, kinds[name]!.$1), leave: kinds[name]!.$2),
            ],
            dot: () => const SizedBox(width: 4, height: 2),
          ),
        ),
      ),
    ),
  );

  Rect at(WidgetTester tester, String name) =>
      tester.getRect(find.byKey(ValueKey(name)));
  List<String> standing(WidgetTester tester) {
    final row = tester.renderObject<RenderStatusBarRow>(
      find.byType(StatusBarRow),
    );
    return [
      for (final name in kinds.keys)
        if (find.byKey(ValueKey(name)).evaluate().firstOrNull case final item?)
          if (row.paintsChild(item.renderObject! as RenderBox)) name,
    ];
  }

  testWidgets('the items stand in their order against the right end, a dot '
      'between each two, and the line takes the rest', (tester) async {
    await draw(tester, 600, ['heat', 'c1', 'saving', 'chip']);
    expect(at(tester, 'chip'), const Rect.fromLTWH(580, 5, 20, 10));
    expect(at(tester, 'saving').right, 576);
    expect(at(tester, 'c1').right, 542);
    expect(at(tester, 'heat').right, 498);
    expect(at(tester, 'line').left, 0);
    expect(at(tester, 'line').right, 488 - StatusBarRow.gap);
  });

  testWidgets('what leaves first goes by the item and not by its place', (
    tester,
  ) async {
    // Chip and heat with their dot take 34 at any width; the rest have two
    // thirds of what is left, the gap among it.
    // The saving needs 12 + 34, c1 with it 12 + 34 + 44, c2 54 more.
    double width(double needed) => 34 + needed * 3 / 2;
    for (final order in [
      ['c1', 'c2', 'saving', 'chip', 'heat'],
      ['chip', 'c1', 'heat', 'c2', 'saving'],
      ['saving', 'chip', 'heat', 'c1', 'c2'],
    ]) {
      await draw(tester, width(144) + 1, order);
      expect(standing(tester), hasLength(5), reason: '$order');
      await draw(tester, width(144) - 1, order);
      expect(standing(tester), ['chip', 'heat', 'saving', 'c1']);
      await draw(tester, width(90) - 1, order);
      expect(standing(tester), ['chip', 'heat', 'saving']);
      await draw(tester, width(46) - 1, order);
      expect(standing(tester), ['chip', 'heat']);
      expect(tester.takeException(), isNull);
    }
  });

  /// Task 648: a limit's forecast takes no other limit's place.
  testWidgets('before a login leaves, each gives up what it can do without', (
    tester,
  ) async {
    Future<void> give(double spare) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            // Two thirds of it are the items', the gap among it.
            width: (StatusBarRow.gap + spare) * 3 / 2,
            height: 20,
            child: StatusBarRow(
              line: box('line', null),
              items: [
                for (final name in ['c1', 'c2'])
                  (
                    child: ShorterBeside(
                      shorter: box('$name short', 40),
                      child: box('$name whole', 60),
                    ),
                    leave: StatusBarLeave.first,
                  ),
                (child: box('c3', 30), leave: StatusBarLeave.first),
              ],
              dot: () => const SizedBox(width: 4, height: 2),
            ),
          ),
        ),
      ),
    );
    painted.clear();
    await give(60 + 4 + 60 + 4 + 30);
    expect(painted, {'line', 'c1 whole', 'c2 whole', 'c3'});
    painted.clear();
    await give(60 + 4 + 60 + 4 + 30 - 1);
    expect(painted, {'line', 'c1 short', 'c2 short', 'c3'});
    expect(at(tester, 'c3').left - at(tester, 'c2 short').right, 4);
    painted.clear();
    await give(40 + 4 + 40 + 4 + 30 - 1);
    expect(painted, {'line', 'c1 short', 'c2 short'});
    // Wide again, the whole words are back.
    painted.clear();
    await give(60 + 4 + 60 + 4 + 30);
    expect(painted, {'line', 'c1 whole', 'c2 whole', 'c3'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('a login that fits does not stand past one that does not', (
    tester,
  ) async {
    // c3 alone would fit where c2 does not.
    await draw(tester, 34 + (12 + 44 + 30) * 3 / 2, [
      'c1',
      'c2',
      'c3',
      'chip',
      'heat',
    ]);
    expect(standing(tester), ['chip', 'heat', 'c1']);
  });

  testWidgets('with no line the items take all the room, and with no items '
      'the line does', (tester) async {
    await draw(tester, 34 + 144, [
      'saving',
      'c1',
      'c2',
      'chip',
      'heat',
    ], line: false);
    expect(standing(tester), hasLength(5));

    await draw(tester, 60, ['c1']);
    expect(standing(tester), isEmpty);
    expect(at(tester, 'line').width, 60, reason: 'no gap before nothing');
    await draw(tester, 60, const []);
    expect(at(tester, 'line').width, 60);
  });

  testWidgets('one left out is not painted, not hit and not read out', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await draw(tester, 100, ['c1', 'chip', 'heat']);
    expect(painted, {'line', 'chip', 'heat'});
    expect(find.bySemanticsLabel('chip'), findsOneWidget);
    expect(find.bySemanticsLabel('c1'), findsNothing);
    // c1, never placed, stands at the row's start, where the line is.
    await tester.tapAt(const Offset(5, 10));
    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('chip'))));
    expect(pressed, ['line', 'chip']);
    semantics.dispose();
  });
}
