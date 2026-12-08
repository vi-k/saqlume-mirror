import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:xterm2/xterm.dart';

import '../console/console_metrics.dart';
import '../panel/blocks/agent_marks.dart' show AgentMark;

/// The console's grid, which every word of a tracker task's tab stands on:
/// its font, the one chosen in Settings, with no spacing between the
/// letters but the type's own, each line exactly one cell high, and its
/// paddings, gaps and columns in whole cells. «при показе картинок
/// подгоняй их размер под матрицу ячеек. все тексты должны соответствовать
/// этой матрице» (the owner, 2026-11-28).
///
/// A text in the console's font takes the theme's letter spacing, 0.25
/// points, and its own line height, unless it is told otherwise: [text]
/// and [bold] say none, and [strut] holds each line to a cell.
final class TrackerGrid {
  /// The grid of [style], measured once for as long as it is kept: a cell
  /// is measured by laying out every printable ASCII letter.
  factory TrackerGrid.of(TerminalStyle style) {
    if (_kept[style] case final grid?) return grid;
    if (_kept.length > 8) _kept.clear();
    return _kept[style] = TrackerGrid._(style, consoleCell(style: style));
  }

  TrackerGrid._(this.style, this.cell);

  static final _kept = <TerminalStyle, TrackerGrid>{};

  /// The console's style the grid is of.
  final TerminalStyle style;

  /// One cell, as xterm2 lays it out ([consoleCell]).
  final Size cell;

  /// The side of a task's kind sign in a heading on the grid: its page's
  /// and its line in History's summary alike, «размер значков в шапке
  /// Беседы сделать как в шапке задачи» (the owner's task 115, 2026-12-05).
  /// Its ink within a character's cell, as a letter's is, «надо разместить
  /// значок в границах символа» (the same day): the sign's box, wider by
  /// its margin ([AgentMark.margin]) either side, stands past the cell by
  /// that, and its ink fills the cell's width, as `◆` fills its
  /// character's, «можем ли мы сделать значки задач больше? ... сравни
  /// с ромбиком» (the same day). Seven tenths of a line at most.
  late final double headingSign = math.min(
    cell.height * 0.7,
    cell.width + 2 * AgentMark.margin,
  );

  /// The console's text: no letter spacing but the type's own.
  late final TextStyle text = style.toTextStyle().copyWith(letterSpacing: 0);

  /// The console's bold, as the Conversation draws it: its weight on the
  /// font's `wght` axis too, which a variable font takes it from.
  late final TextStyle bold = style
      .toTextStyle(bold: true)
      .copyWith(letterSpacing: 0);

  /// A line exactly one cell high, whatever the fonts a line falls back to,
  /// its words on the baseline the console and the summary over the
  /// Conversation set them on: of the console's own line height, which the
  /// cell was measured at, not of the cell's. The cell is that line rounded
  /// up to a whole point, and a strut of the cell's height spread the
  /// rounding over the line, the words a third of a point lower than the
  /// summary's on SF Mono: «когда я переключаюсь с вкладки Беседы
  /// на вкладку Задачи, я вижу как текст в Задаче уходит на 1pt вниз.
  /// исправь. тексты должны быть на своих местах ровно по ячейкам» (the
  /// owner's task 115, 2026-12-05).
  late final StrutStyle strut = StrutStyle(
    fontFamily: style.fontFamily,
    fontFamilyFallback: style.fontFamilyFallback,
    fontSize: style.fontSize,
    height: style.height,
    forceStrutHeight: true,
  );

  /// [ink] for a sign Unicode gives both a text and an emoji form, ⏺ ◆ ◇ ❯
  /// among them: in its text form, as the console and the Conversation draw
  /// it (`styleOfGlyph`), not Apple Color Emoji's colour square.
  TextStyle sign(TextStyle ink) =>
      ink.copyWith(fontFamilyFallback: style.textPresentationFallback);

  /// How many whole columns [width] points hold.
  int columns(double width) =>
      math.max(0, (width / cell.width + _slack).floor());

  /// How many whole rows [height] points hold.
  int rows(double height) =>
      math.max(0, (height / cell.height + _slack).floor());

  /// [count] columns, in points.
  double across(int count) => count * cell.width;

  /// [count] rows, in points.
  double down(int count) => count * cell.height;

  /// What a width or a height a whole number of cells is may miss it by,
  /// summed in floating point.
  static const _slack = 1e-6;
}

/// The cells a picture of [points] stands in: shrunk to [columns] by
/// [rows] cells of [cell] at the most, its proportion kept, then rounded
/// to whole cells, a cell at the least. A picture smaller than the box
/// stays at its own size, to the nearest cell.
({int columns, int rows}) trackerPictureCells(
  Size points, {
  required int columns,
  required int rows,
  required Size cell,
}) {
  final most = (columns: math.max(1, columns), rows: math.max(1, rows));
  if (points.isEmpty || cell.isEmpty) return (columns: 1, rows: 1);
  final scale = math.min(
    1.0,
    math.min(
      most.columns * cell.width / points.width,
      most.rows * cell.height / points.height,
    ),
  );
  int round(double cells, int most) =>
      (cells + TrackerGrid._slack).round().clamp(1, most);
  return (
    columns: round(points.width * scale / cell.width, most.columns),
    rows: round(points.height * scale / cell.height, most.rows),
  );
}

/// The side of a task's kind sign in a heading in the console's [style]
/// ([TrackerGrid.headingSign]).
double trackerHeadingSignSize(TerminalStyle style) =>
    TrackerGrid.of(style).headingSign;

/// How many of the grid's cells [text] takes on a line: two for a wide
/// letter, as the console sets it.
int trackerCellsOf(String text) {
  var cells = 0;
  for (final rune in text.runes) {
    cells += math.max(0, unicodeV11.wcwidth(rune));
  }
  return cells;
}
