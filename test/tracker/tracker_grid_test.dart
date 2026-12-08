import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart' show AgentMark;
import 'package:saqlume/tracker/tracker_grid.dart';
import 'package:xterm2/xterm.dart';

void main() {
  const cell = Size(8, 16);

  test('a screenshot shrinks into whole cells, its proportion kept', () {
    const points = Size(1512, 982);
    final cells = trackerPictureCells(
      points,
      columns: 80,
      rows: 20,
      cell: cell,
    );
    // Held by its height: 20 rows, and as many columns as its proportion
    // gives them, to a cell.
    expect(cells.rows, 20);
    expect(cells.columns, lessThanOrEqualTo(80));
    final across = 20 * cell.height * points.width / points.height;
    expect(cells.columns * cell.width, closeTo(across, cell.width / 2));
  });

  test('a wide picture is held by the columns', () {
    final cells = trackerPictureCells(
      const Size(3000, 300),
      columns: 50,
      rows: 20,
      cell: cell,
    );
    expect(cells.columns, 50);
    expect(cells.rows * cell.height, closeTo(400 * 300 / 3000, 8));
  });

  test('a picture smaller than the box keeps its size, to a cell', () {
    final cells = trackerPictureCells(
      const Size(100, 50),
      columns: 80,
      rows: 20,
      cell: cell,
    );
    expect(cells, (columns: 13, rows: 3));
  });

  test('a picture smaller than a cell takes one', () {
    for (final points in const [Size(3, 5), Size(0, 0), Size(1, 400)]) {
      final cells = trackerPictureCells(
        points,
        columns: 80,
        rows: 20,
        cell: cell,
      );
      expect(cells.columns, 1, reason: '$points');
      expect(cells.rows, greaterThanOrEqualTo(1), reason: '$points');
    }
    expect(
      trackerPictureCells(const Size(3, 5), columns: 80, rows: 20, cell: cell),
      (columns: 1, rows: 1),
    );
  });

  testWidgets('the grid counts whole cells of the console', (tester) async {
    // The test's font draws a letter one em wide: 8 points across, and
    // two ems a line.
    const style = TerminalStyle(fontSize: 8, height: 2);
    final grid = TrackerGrid.of(style);
    expect(grid.cell, cell);
    expect(grid.columns(805), 100);
    expect(grid.columns(800), 100);
    expect(grid.columns(799.9), 99);
    expect(grid.rows(47), 2);
    expect(grid.rows(48), 3);
    expect(grid.across(3), 24);
    expect(grid.down(3), 48);
    expect(identical(TrackerGrid.of(style), grid), isTrue);
  });

  // «надо разместить значок в границах символа» (the owner's task 115,
  // 2026-12-05): a sign wider than its cell was painted squeezed; «можем
  // ли мы сделать значки задач больше? ... сравни с ромбиком» (the same
  // day): its ink as wide as the cell, as `◆` is its character's.
  testWidgets("a heading's kind sign's ink fills a character's cell", (
    tester,
  ) async {
    // A cell twice as high as it is wide: the ink the cell's width, the box
    // past it by the sign's margin either side.
    final tall = TrackerGrid.of(const TerminalStyle(fontSize: 8, height: 2));
    expect(tall.headingSign - 2 * AgentMark.margin, tall.cell.width);
    // A cell near square: seven tenths of its height, as before.
    final square = TrackerGrid.of(
      const TerminalStyle(fontSize: 10, height: 1.2),
    );
    expect(square.headingSign, closeTo(square.cell.height * 0.7, 0.001));
    expect(
      square.headingSign - 2 * AgentMark.margin,
      lessThanOrEqualTo(square.cell.width),
    );
  });

  testWidgets('a text on the grid has no spacing and lines a cell high', (
    tester,
  ) async {
    final grid = TrackerGrid.of(consoleTextStyle);
    expect(grid.cell, consoleCell());
    expect(grid.text.letterSpacing, 0);
    expect(grid.bold.letterSpacing, 0);
    expect(grid.bold.fontWeight, consoleTextStyle.boldWeight);
    expect(grid.bold.fontVariations, [
      FontVariation.weight(consoleTextStyle.boldWeight.value.toDouble()),
    ]);
    final painter = TextPainter(
      text: TextSpan(text: 'one\ntwo\nthree', style: grid.text),
      strutStyle: grid.strut,
      textDirection: TextDirection.ltr,
    )..layout();
    expect(painter.height, closeTo(3 * grid.cell.height, 0.01));
    painter.dispose();
    expect(
      grid.sign(grid.text).fontFamilyFallback,
      consoleTextStyle.textPresentationFallback,
    );
  });
}
