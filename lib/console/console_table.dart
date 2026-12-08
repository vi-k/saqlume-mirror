import '../markdown/md_copy.dart';
import '../markdown/md_text.dart';

/// The cells of a console's lines, as a table is read from them.
abstract interface class ConsoleLines {
  /// How many lines there are.
  int get count;

  /// How many cells line [y] has.
  int width(int y);

  /// The character in cell [x] of line [y]: a space for an empty cell, and
  /// '' for the right half of a wide character.
  String at(int x, int y);
}

/// A table drawn in frames in a console, as Claude Code draws one: `┌─┬─┐`
/// over it, `├─┼─┤` under the header and between every two rows, `└─┴─┘`
/// under it, and a row's lines `│ cell │ cell │`, a long cell wrapped over
/// several of them.
final class ConsoleTable {
  const ConsoleTable._({
    required this.top,
    required this.bottom,
    required this.edges,
    required this.rowLines,
    required this.table,
  });

  /// The line of `┌`.
  final int top;

  /// The line of `└`.
  final int bottom;

  /// The cell of each upright of the frame, the left one first: one more
  /// than there are columns.
  final List<int> edges;

  /// The first and the last line of each row, the header's first.
  final List<(int, int)> rowLines;

  /// The table as text: each cell's lines joined by a space, no aligns.
  final MdTable table;

  int get left => edges.first;

  int get right => edges.last;

  /// The row whose lines [y] is in; null on a frame line.
  int? rowAt(int y) {
    for (final (row, (first, last)) in rowLines.indexed) {
      if (y >= first && y <= last) return row;
    }
    return null;
  }

  /// The column whose inside [x] is in, between two uprights; null on one.
  int? columnAt(int x) {
    for (var column = 0; column + 1 < edges.length; column++) {
      if (x > edges[column] && x < edges[column + 1]) return column;
    }
    return null;
  }

  /// The cell [x] and [y] are inside of; null on the frame or outside.
  MdCell? cellAt(int x, int y) {
    final row = rowAt(y);
    final column = columnAt(x);
    if (row == null || column == null) return null;
    return (row: row, column: column);
  }

  /// The stretches painted for [cells] chosen, from and to (not taken), a
  /// line's one where they meet, as the Markdown view lights a table: a
  /// cell to the uprights beside it, a rule only over a column whose rows
  /// over and under it are both chosen, and the top and the bottom over a
  /// column chosen whole. The owner's TODO.md, 2026-11-12: «в консоли
  /// таблица выделяется не так, как в файле - не выделяются границы».
  List<({int y, int from, int to})> paintedOf(Set<MdCell> cells) {
    final stretches = <({int y, int from, int to})>[];
    for (var y = top; y <= bottom; y++) {
      final row = rowAt(y);
      final above = rowLines.indexWhere((lines) => lines.$2 == y - 1);
      bool lit(int column) {
        bool chosen(int row) => cells.contains((row: row, column: column));
        if (row != null) return chosen(row);
        if (y == top || y == bottom) {
          return [for (var i = 0; i < rowLines.length; i++) i].every(chosen);
        }
        return above >= 0 && chosen(above) && chosen(above + 1);
      }

      int? from;
      var to = 0;
      for (var column = 0; column + 1 < edges.length; column++) {
        if (!lit(column)) continue;
        if (from == null || edges[column] >= to) {
          if (from != null) stretches.add((y: y, from: from, to: to));
          from = edges[column];
        }
        to = edges[column + 1] + 1;
      }
      if (from != null) stretches.add((y: y, from: from, to: to));
    }
    return stretches;
  }
}

const _upright = '│';
const _across = '─';

/// The table drawn around cell [x] of line [y] of [lines], its frames
/// among it; null when there is none.
ConsoleTable? consoleTableAt(ConsoleLines lines, int x, int y) {
  if (y < 0 || y >= lines.count) return null;
  final width = lines.width(y);
  for (var left = 0; left <= x && left < width; left++) {
    if (!_lefts.contains(lines.at(left, y))) continue;
    final table = _tableFrom(lines, left, y);
    if (table != null && x <= table.right) return table;
  }
  return null;
}

const _lefts = {'│', '├', '┌', '└'};

/// The table whose left upright is cell [left], read up from line [y] to
/// its top and down to its bottom.
ConsoleTable? _tableFrom(ConsoleLines lines, int left, int y) {
  var top = y;
  if (lines.at(left, y) == '└') top--;
  while (top >= 0 && left < lines.width(top)) {
    final char = lines.at(left, top);
    if (char == '┌') break;
    if (char != _upright && char != '├') return null;
    top--;
  }
  if (top < 0 || left >= lines.width(top)) return null;
  final edges = _edges(lines, left, top);
  if (edges == null) return null;
  final rowLines = <(int, int)>[];
  int? first;
  for (var line = top + 1; line < lines.count; line++) {
    switch (_kind(lines, edges, line)) {
      case _Line.row:
        first ??= line;
      case _Line.rule:
        if (first == null) return null;
        rowLines.add((first, line - 1));
        first = null;
      case _Line.bottom:
        if (first == null) return null;
        rowLines.add((first, line - 1));
        if (y > line) return null;
        return ConsoleTable._(
          top: top,
          bottom: line,
          edges: edges,
          rowLines: rowLines,
          table: _text(lines, edges, rowLines, top, line),
        );
      case null:
        return null;
    }
  }
  return null;
}

/// The uprights of the top frame that starts in cell [left] of line [top].
List<int>? _edges(ConsoleLines lines, int left, int top) {
  final width = lines.width(top);
  final edges = [left];
  for (var x = left + 1; x < width; x++) {
    switch (lines.at(x, top)) {
      case _across:
        continue;
      case '┬' when x > edges.last + 1:
        edges.add(x);
      case '┐' when x > edges.last + 1:
        return edges..add(x);
      default:
        return null;
    }
  }
  return null;
}

enum _Line { row, rule, bottom }

/// What line [y] is of a table with uprights at [edges]; null when it is
/// none of its lines.
_Line? _kind(ConsoleLines lines, List<int> edges, int y) {
  if (edges.last >= lines.width(y)) return null;
  final first = lines.at(edges.first, y);
  final (_Line kind, String inner, String last, bool across) = switch (first) {
    _upright => (_Line.row, _upright, _upright, false),
    '├' => (_Line.rule, '┼', '┤', true),
    '└' => (_Line.bottom, '┴', '┘', true),
    _ => (_Line.row, '', '', false),
  };
  if (inner.isEmpty) return null;
  for (var i = 1; i < edges.length; i++) {
    final want = i == edges.length - 1 ? last : inner;
    if (lines.at(edges[i], y) != want) return null;
    if (!across) continue;
    for (var x = edges[i - 1] + 1; x < edges[i]; x++) {
      if (lines.at(x, y) != _across) return null;
    }
  }
  return kind;
}

/// The table's text: a cell is its lines, each trimmed, joined by a space.
MdTable _text(
  ConsoleLines lines,
  List<int> edges,
  List<(int, int)> rowLines,
  int top,
  int bottom,
) {
  final rows = [
    for (final (first, last) in rowLines)
      [
        for (var column = 0; column + 1 < edges.length; column++)
          [
            for (var y = first; y <= last; y++)
              [
                for (var x = edges[column] + 1; x < edges[column + 1]; x++)
                  lines.at(x, y),
              ].join().trim(),
          ].where((part) => part.isNotEmpty).join(' '),
      ],
  ];
  return MdTable(
    firstLine: top,
    lineCount: bottom - top + 1,
    header: rows.first,
    aligns: List.filled(edges.length - 1, MdAlign.none),
    rows: rows.sublist(1),
  );
}
