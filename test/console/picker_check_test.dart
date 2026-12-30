import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/console_tabs.dart';
import 'package:saqlume/console/picker_card.dart';
import 'package:saqlume/console/picker_check.dart';
import 'package:saqlume/console/prompt_rule.dart';
import 'package:saqlume/tracker/tracker_grid.dart';

// The picker's drawn check (task 628): seen at a glance, in the room the
// character took.

void main() {
  const fill = Color(0xFF008877);
  const tick = Color(0xFFFFFFFF);
  const edge = Color(0xFF777777);
  final grid = TrackerGrid.of(consoleTextStyle);

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      home: Material(
        child: Align(alignment: Alignment.topLeft, child: child),
      ),
    ),
  );

  Finder drawing(Finder check) =>
      find.descendant(of: check, matching: find.byType(CustomPaint));

  testWidgets('on, a square filled with a tick over it; off, a thin frame '
      'alone; two cells of one line either way', (tester) async {
    for (final on in [true, false]) {
      await show(
        tester,
        PickerCheck(grid: grid, on: on, fill: fill, tick: tick, edge: edge),
      );
      final check = find.byType(PickerCheck);
      expect(
        tester.getSize(check),
        Size(grid.across(PromptFrame.lead), grid.cell.height),
      );
      expect(
        drawing(check),
        on
            ? (paints
                ..rrect(color: fill, style: PaintingStyle.fill)
                ..path(color: tick, style: PaintingStyle.stroke))
            : (paints..rrect(
                color: edge,
                style: PaintingStyle.stroke,
                strokeWidth: 1,
              )),
      );
      if (!on) expect(drawing(check), isNot(paints..path()));
      final drawn = tester.getSize(drawing(check));
      expect(drawn.width, drawn.height);
      expect(drawn.width, lessThan(grid.across(PromptFrame.lead)));
    }
  });

  testWidgets('a row\'s words stand in one column after a check and after '
      'a character', (tester) async {
    await show(
      tester,
      Column(
        children: [
          PickerRow(grid: grid, pointer: false, mark: '○', label: 'one'),
          PickerRow(grid: grid, pointer: false, mark: null, label: 'off'),
          PickerRow(
            grid: grid,
            pointer: false,
            mark: null,
            on: true,
            label: 'on',
          ),
        ],
      ),
    );
    final column = grid.across(PromptFrame.lead * 2);
    for (final word in ['one', 'off', 'on']) {
      expect(tester.getTopLeft(find.text(word)).dx, column, reason: word);
    }
  });

  // The text of the Conversation follows the system's text size, which
  // Linux sets; the grid's cell does not (codex review of task 628).
  testWidgets('at the system\'s larger text the check grows with the words '
      'beside it and stands at their middle, in a row and on a tab', (
    tester,
  ) async {
    Widget at(double scale) => MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PickerRow(grid: grid, pointer: false, mark: null, label: 'row'),
          ConsoleTabs(
            grid: grid,
            name: 'tab',
            labels: const ['tab'],
            keys: const ['0'],
            checks: const [true],
            shown: 0,
            fill: fill,
            onTap: (_) {},
          ),
        ],
      ),
    );
    final checks = find.byType(PickerCheck);
    double side(int index) => tester.getSize(drawing(checks.at(index))).width;
    double middle(Finder it) => tester.getCenter(it).dy;

    await show(tester, at(1));
    final plain = [side(0), side(1)];
    await show(tester, at(1.5));
    for (final (index, word) in ['row', 'tab'].indexed) {
      expect(side(index), moreOrLessEquals(plain[index] * 1.5), reason: word);
      expect(
        middle(drawing(checks.at(index))),
        moreOrLessEquals(middle(find.text(word)), epsilon: 1),
        reason: word,
      );
      expect(
        tester.getTopLeft(find.text(word)).dx -
            tester.getTopLeft(checks.at(index)).dx,
        moreOrLessEquals(grid.across(PromptFrame.lead) * 1.5),
        reason: word,
      );
    }
  });

  testWidgets('on the tab shown the check wears the page\'s ground, on the '
      'others the fill; a tab with none has its word alone', (tester) async {
    await show(
      tester,
      ConsoleTabs(
        grid: grid,
        name: 'tab',
        labels: const ['A', 'B', 'C', 'D', 'Send'],
        keys: const ['0', '1', '2', '3', 'send'],
        checks: const [true, true, false, false, null],
        shown: 0,
        fill: fill,
        onTap: (_) {},
      ),
    );
    final ground = consoleTheme(Brightness.light).background;
    Finder check(String key) => find.descendant(
      of: find.byKey(ValueKey('tab-$key')),
      matching: find.byType(PickerCheck),
    );
    PickerCheck at(String key) => tester.widget<PickerCheck>(check(key));
    expect((at('0').on, at('0').fill, at('0').tick), (true, ground, fill));
    expect((at('1').on, at('1').fill, at('1').tick), (true, fill, ground));
    expect(at('2').on, isFalse);
    expect(at('2').edge, isNot(ground));
    expect(check('send'), findsNothing);

    // The tab shown with no answer: its frame would be lost in grey on teal.
    await show(
      tester,
      ConsoleTabs(
        grid: grid,
        name: 'tab',
        labels: const ['A'],
        keys: const ['0'],
        checks: const [false],
        shown: 0,
        fill: fill,
        onTap: (_) {},
      ),
    );
    expect((at('0').on, at('0').edge), (false, ground));
  });
}
