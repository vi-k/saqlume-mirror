import 'md_inline.dart';
import 'md_text.dart';

/// A cell of a table: row 0 is the header, the rows of the table from 1.
typedef MdCell = ({int row, int column});

/// Every cell of [column], its header among them.
Set<MdCell> mdColumnCells(MdTable table, int column) => {
  for (var row = 0; row <= table.rows.length; row++) (row: row, column: column),
};

/// Every cell of [row].
Set<MdCell> mdRowCells(MdTable table, int row) => {
  for (var column = 0; column < table.header.length; column++)
    (row: row, column: column),
};

/// Every cell of [table], the header's among them.
Set<MdCell> mdAllCells(MdTable table) => {
  for (var row = 0; row <= table.rows.length; row++) ...mdRowCells(table, row),
};

/// The cells of the rectangle with [from] and [to] at its corners.
Set<MdCell> mdRectangle(MdCell from, MdCell to) {
  final (top, bottom) = from.row <= to.row
      ? (from.row, to.row)
      : (to.row, from.row);
  final (left, right) = from.column <= to.column
      ? (from.column, to.column)
      : (to.column, from.column);
  return {
    for (var row = top; row <= bottom; row++)
      for (var column = left; column <= right; column++)
        (row: row, column: column),
  };
}

/// The columns and the rows [cells] take, each in order.
({List<int> columns, List<int> rows}) _span(Set<MdCell> cells) => (
  columns: ({for (final cell in cells) cell.column}.toList()..sort()),
  rows: ({for (final cell in cells) cell.row}.toList()..sort()),
);

String _text(MdTable table, MdCell cell) => cell.row == 0
    ? table.header[cell.column]
    : table.rows[cell.row - 1][cell.column];

/// The table [cells] make of their own: the header of the columns chosen
/// whether it was chosen or not, the rows chosen, a cell not chosen inside
/// them empty; each cell's text through [text].
({List<String> header, List<List<String>> rows, List<MdAlign> aligns}) _taken(
  MdTable table,
  Set<MdCell> cells,
  String Function(String) text,
) {
  final (:columns, :rows) = _span(cells);
  return (
    header: [for (final column in columns) text(table.header[column])],
    rows: [
      for (final row in rows)
        if (row > 0)
          [
            for (final column in columns)
              cells.contains((row: row, column: column))
                  ? text(_text(table, (row: row, column: column)))
                  : '',
          ],
    ],
    aligns: [for (final column in columns) table.aligns[column]],
  );
}

String _same(String text) => text;

/// Cmd-C on chosen cells: a table of its own, aligned anew, with the header
/// of the columns chosen whether it was chosen or not, and the rule under
/// it. A cell not chosen inside the rows and columns taken is empty. The
/// owner's words of 2026-11-10: «Cmd-C - копирует с шапкой», «если ячейки
/// выделены в строках не одинаково, то дополняем пустыми ячейками».
String mdCopyTable(MdTable table, Set<MdCell> cells) {
  final (:header, :rows, :aligns) = _taken(table, cells, _same);
  return mdTableText(header, rows, aligns);
}

/// Cmd-C on chosen cells in the text view: their table in frames, by
/// [mdCopyTable]'s rules, cells as shown ([mdPlain]; a console's table is
/// shown already, and gives its cells through [text] as they are), widths
/// natural.
String mdCopyFramed(
  MdTable table,
  Set<MdCell> cells, {
  String Function(String) text = mdPlain,
}) {
  final (:header, :rows, :aligns) = _taken(table, cells, text);
  final widths = mdWidths(header, rows);
  String frame(String left, String middle, String right) =>
      '$left${[for (final width in widths) '─' * (width + 2)].join(middle)}'
      '$right';
  return [
    frame('┌', '┬', '┐'),
    mdRow(header, widths, aligns, bar: '│'),
    frame('├', '┼', '┤'),
    for (final row in rows) mdRow(row, widths, aligns, bar: '│'),
    frame('└', '┴', '┘'),
  ].join('\n');
}

/// Cmd-Shift-C on chosen cells: their words alone, without `|` or `-`, and
/// the header only when a cell of it was chosen. One column gives a value a
/// line, one row its cells by a space, more of both a line a row with its
/// cells by two spaces; no line ends in spaces.
String mdCopyContent(MdTable table, Set<MdCell> cells) {
  final (:columns, :rows) = _span(cells);
  final grid = [
    for (final row in rows)
      [
        for (final column in columns)
          cells.contains((row: row, column: column))
              ? _text(table, (row: row, column: column))
              : '',
      ],
  ];
  if (columns.length == 1) {
    return [for (final line in grid) line.single].join('\n');
  }
  final gap = rows.length == 1 ? ' ' : '  ';
  return [for (final line in grid) line.join(gap).trimRight()].join('\n');
}
