import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/console_tabs.dart';
import 'package:saqlume/tracker/tracker_grid.dart';

// The tabs the picker's questions and the offers under History's prompt
// stand on alike (task 219, requirement 20).

void main() {
  testWidgets('the tab shown is filled with the colour asked, its word '
      'bold in the ground; a press opens another', (tester) async {
    const fill = Color(0xFFFF8800);
    final pressed = <int>[];
    final grid = TrackerGrid.of(consoleTextStyle);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: ConsoleTabs(
            grid: grid,
            name: 'offers-tab',
            labels: const ['#209/1', '#213/2', '#237/1'],
            keys: const ['a', 'b', 'c'],
            shown: 1,
            fill: fill,
            onTap: pressed.add,
          ),
        ),
      ),
    );
    Color? ground(String key) => tester
        .widget<ColoredBox>(
          find.descendant(
            of: find.byKey(ValueKey('offers-tab-$key')),
            matching: find.byType(ColoredBox),
          ),
        )
        .color;
    expect(ground('b'), fill);
    expect(ground('a'), const Color(0x00000000));
    expect(ground('c'), const Color(0x00000000));
    final open = tester.widget<Text>(find.text('#213/2')).style!;
    expect(open.fontWeight, FontWeight.bold);
    expect(open.color, consoleTheme(Brightness.light).background);
    await tester.tap(find.byKey(const ValueKey('offers-tab-c')));
    expect(pressed, [2]);
  });
}
