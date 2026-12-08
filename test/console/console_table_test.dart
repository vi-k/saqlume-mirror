import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_table.dart';

/// Lines of text a character a cell; a character after `\u0000` takes two.
final class _Lines implements ConsoleLines {
  _Lines(List<String> text)
    : _cells = [
        for (final line in text)
          [
            for (final char in line.split(''))
              ...(char == '界' ? [char, ''] : [char]),
          ],
      ];

  final List<List<String>> _cells;

  @override
  int get count => _cells.length;

  @override
  int width(int y) => _cells[y].length;

  @override
  String at(int x, int y) => _cells[y][x];
}

// As Claude Code 2.1.322 drew one, two spaces in from the edge.
final _drawn = _Lines([
  '  Some words before it',
  '  ┌──────┬────────────┐',
  '  │ Name │   Notes    │',
  '  ├──────┼────────────┤',
  '  │ one  │ short      │',
  '  ├──────┼────────────┤',
  '  │ two  │ a longer   │',
  '  │      │ note       │',
  '  └──────┴────────────┘',
  '  and after it',
]);

void main() {
  test('a table is read from any cell of it, frames as well', () {
    for (final (x, y) in [(5, 4), (2, 1), (2, 8), (22, 6), (9, 3), (15, 7)]) {
      final table = consoleTableAt(_drawn, x, y);
      expect(table, isNotNull, reason: '($x, $y)');
      expect(table!.top, 1);
      expect(table.bottom, 8);
      expect(table.edges, [2, 9, 22]);
      expect(table.rowLines, [(2, 2), (4, 4), (6, 7)]);
    }
  });

  test("a cell's lines are its text, joined by a space", () {
    final table = consoleTableAt(_drawn, 5, 4)!.table;
    expect(table.header, ['Name', 'Notes']);
    expect(table.rows, [
      ['one', 'short'],
      ['two', 'a longer note'],
    ]);
    expect(table.firstLine, 1);
    expect(table.lineCount, 8);
  });

  test('a cell is found inside its uprights, not on them', () {
    final table = consoleTableAt(_drawn, 5, 4)!;
    expect(table.cellAt(3, 2), (row: 0, column: 0));
    expect(table.cellAt(8, 2), (row: 0, column: 0));
    expect(table.cellAt(10, 7), (row: 2, column: 1));
    expect(table.cellAt(21, 6), (row: 2, column: 1));
    expect(table.cellAt(9, 4), isNull, reason: 'an upright');
    expect(table.cellAt(2, 4), isNull, reason: 'the left frame');
    expect(table.cellAt(5, 3), isNull, reason: 'a rule');
    expect(table.rowAt(3), isNull);
    expect(table.rowAt(7), 2);
  });

  // The owner's TODO.md, 2026-11-12: «в консоли таблица выделяется не так,
  // как в файле - не выделяются границы». As the Markdown view lights them
  // (`a chosen cell's frame is lit with it`): a cell to the uprights beside
  // it; a line across only where cells are chosen over and under it; a
  // whole column its top and bottom too. A line's stretches are one where
  // they meet, so that an upright between two is not painted twice.
  test('chosen cells are painted with their frames, as a file lights them', () {
    final table = consoleTableAt(_drawn, 5, 4)!;
    List<String> painted(Set<({int row, int column})> cells) => [
      for (final (:y, :from, :to) in table.paintedOf(cells)) '$y:$from-$to',
    ];

    expect(painted({(row: 2, column: 1)}), [
      '6:9-23',
      '7:9-23',
    ], reason: 'a cell: its uprights');
    expect(painted({(row: 1, column: 0), (row: 1, column: 1)}), [
      '4:2-23',
    ], reason: 'a row: one stretch');
    expect(painted({(row: 1, column: 1), (row: 2, column: 1)}), [
      '4:9-23',
      '5:9-23',
      '6:9-23',
      '7:9-23',
    ], reason: 'the rule between');
    expect(painted({for (var row = 0; row < 3; row++) (row: row, column: 1)}), [
      for (var y = 1; y <= 8; y++) '$y:9-23',
    ], reason: 'a column whole');
    expect(painted({(row: 0, column: 0), (row: 2, column: 0)}), [
      '2:2-10',
      '6:2-10',
      '7:2-10',
    ], reason: 'no rule with a row between');
    expect(painted({}), isEmpty);
  });

  test('text around a table is no table', () {
    expect(consoleTableAt(_drawn, 4, 0), isNull);
    expect(consoleTableAt(_drawn, 4, 9), isNull);
    expect(consoleTableAt(_drawn, 24, 4), isNull, reason: 'past its right');
  });

  test('a frame left open is no table', () {
    final open = _Lines(['┌───┬───┐', '│ a │ b │', '├───┼───┤', '│ c │ d │']);
    expect(consoleTableAt(open, 2, 3), isNull, reason: 'no bottom');
    final broken = _Lines(['┌───┬───┐', '│ a │ b │', '│ c   d │', '└───┴───┘']);
    expect(consoleTableAt(broken, 2, 1), isNull, reason: 'an upright gone');
    final lone = _Lines(['│ a │ b │']);
    expect(consoleTableAt(lone, 2, 0), isNull, reason: 'no top');
  });

  test('a wide character takes two cells and is read once', () {
    final wide = _Lines([
      '┌────┬───┐',
      '│ 世 │ b │',
      '├────┼───┤',
      '│ 界 │ d │',
      '└────┴───┘',
    ]);
    // 世 is one cell here, 界 two: the frame lines up for 界's line.
    final table = consoleTableAt(wide, 2, 3);
    expect(table, isNull, reason: "世's line is a cell short");
    final even = _Lines([
      '┌────┬───┐',
      '│ 界 │ b │',
      '├────┼───┤',
      '│ 界 │ d │',
      '└────┴───┘',
    ]);
    final read = consoleTableAt(even, 2, 3)!;
    expect(read.edges, [0, 5, 9]);
    expect(read.table.header, ['界', 'b']);
    expect(read.table.rows, [
      ['界', 'd'],
    ]);
  });

  test('of two tables side by side, the one pressed is read', () {
    final two = _Lines([
      '┌───┐ ┌───┐',
      '│ a │ │ x │',
      '├───┤ ├───┤',
      '│ b │ │ y │',
      '└───┘ └───┘',
    ]);
    expect(consoleTableAt(two, 2, 3)!.table.rows, [
      ['b'],
    ]);
    expect(consoleTableAt(two, 8, 3)!.table.rows, [
      ['y'],
    ]);
    expect(consoleTableAt(two, 5, 3), isNull, reason: 'between them');
  });
}
