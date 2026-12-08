import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_copy.dart';
import 'package:saqlume/markdown/md_text.dart';

/// The design's example: Файл, Строк, Автор.
final _table =
    readMarkdown(
          '| Файл | Строк | Автор |\n'
          '|---|---|---|\n'
          '| main.dart | 120 | я |\n'
          '| app.dart | 45 | агент |',
        ).single
        as MdTable;

void main() {
  test("Cmd-C of columns 1 and 3 is the design's example", () {
    final cells = {...mdColumnCells(_table, 0), ...mdColumnCells(_table, 2)};
    expect(
      mdCopyTable(_table, cells),
      '| Файл      | Автор |\n'
      '|-----------|-------|\n'
      '| main.dart | я     |\n'
      '| app.dart  | агент |',
    );
  });

  test('framed copy of columns 1 and 3', () {
    final cells = {...mdColumnCells(_table, 0), ...mdColumnCells(_table, 2)};
    expect(
      mdCopyFramed(_table, cells),
      '┌───────────┬───────┐\n'
      '│ Файл      │ Автор │\n'
      '├───────────┼───────┤\n'
      '│ main.dart │ я     │\n'
      '│ app.dart  │ агент │\n'
      '└───────────┴───────┘',
    );
  });

  test('framed copy shows cells without marks', () {
    final table =
        readMarkdown('| **a** | `b` |\n|---|--:|\n| [c](d) | e\\|f |').single
            as MdTable;
    expect(
      mdCopyFramed(table, mdAllCells(table)),
      '┌─────┬─────┐\n'
      '│ a   │   b │\n'
      '├─────┼─────┤\n'
      '│ c   │ e|f │\n'
      '└─────┴─────┘',
    );
  });

  test('Cmd-C always carries the header of the chosen columns', () {
    expect(
      mdCopyTable(_table, {(row: 2, column: 1)}),
      '| Строк |\n|-------|\n| 45    |',
    );
  });

  test('Cmd-C of the header alone is the header and its rule', () {
    expect(mdCopyTable(_table, {(row: 0, column: 0)}), '| Файл |\n|------|');
  });

  test('uneven rows are padded with empty cells', () {
    expect(
      mdCopyTable(_table, {(row: 1, column: 0), (row: 2, column: 1)}),
      '| Файл      | Строк |\n'
      '|-----------|-------|\n'
      '| main.dart |       |\n'
      '|           | 45    |',
    );
  });

  test('the rule keeps the alignment of the columns chosen', () {
    final table =
        readMarkdown('| a | b |\n|:--|--:|\n| x | y |').single as MdTable;
    expect(
      mdCopyTable(table, mdColumnCells(table, 1)),
      '|   b |\n|----:|\n|   y |',
    );
  });

  test('content only: one column, one value a line', () {
    expect(
      mdCopyContent(_table, {(row: 1, column: 0), (row: 2, column: 0)}),
      'main.dart\napp.dart',
    );
  });

  test('content only: one row, cells by a space', () {
    expect(mdCopyContent(_table, mdRowCells(_table, 1)), 'main.dart 120 я');
  });

  test('content only: a block, cells by two spaces, header only if chosen', () {
    expect(
      mdCopyContent(_table, mdAllCells(_table)),
      'Файл  Строк  Автор\nmain.dart  120  я\napp.dart  45  агент',
    );
    expect(
      mdCopyContent(_table, {
        ...mdRowCells(_table, 1),
        ...mdRowCells(_table, 2),
      }),
      'main.dart  120  я\napp.dart  45  агент',
    );
  });

  test('content only: an empty cell leaves no trailing spaces', () {
    expect(
      mdCopyContent(_table, {(row: 1, column: 0), (row: 2, column: 1)}),
      'main.dart\n  45',
    );
  });

  test('cells keep their markup', () {
    final table = readMarkdown('| a |\n|---|\n| **`x`** |').single as MdTable;
    expect(mdCopyContent(table, {(row: 1, column: 0)}), '**`x`**');
    expect(
      mdCopyTable(table, {(row: 1, column: 0)}),
      '| a       |\n|---------|\n| **`x`** |',
    );
  });

  test('a rectangle runs between two cells either way round', () {
    expect(mdRectangle((row: 2, column: 2), (row: 1, column: 1)), {
      (row: 1, column: 1),
      (row: 1, column: 2),
      (row: 2, column: 1),
      (row: 2, column: 2),
    });
  });

  test('a column takes its header, a row does not', () {
    expect(mdColumnCells(_table, 1), {
      (row: 0, column: 1),
      (row: 1, column: 1),
      (row: 2, column: 1),
    });
    expect(mdRowCells(_table, 2), {
      (row: 2, column: 0),
      (row: 2, column: 1),
      (row: 2, column: 2),
    });
    expect(mdAllCells(_table), hasLength(9));
  });
}
