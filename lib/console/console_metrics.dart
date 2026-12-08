import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:xterm2/xterm.dart';

import 'console_palette.dart';

/// The grid a console of [size] holds, measured the way TerminalView measures
/// its cells.
///
/// A console can start while nothing shows it — the centre on a page, the
/// window closed — and a pty started then would be 80×24 until its first
/// frame, with Claude Code drawing for a screen it does not have. The view
/// has no padding of its own and a Mac window none from MediaQuery, so the
/// whole size is cells; at least one of each, as the view never sizes below.
({int columns, int rows}) consoleGrid(
  Size size, {
  TerminalStyle style = consoleTextStyle,
}) {
  final cell = consoleCell(style: style);
  return (
    columns: math.max(1, size.width ~/ cell.width),
    rows: math.max(1, size.height ~/ cell.height),
  );
}

/// One cell of [style], as xterm2's `TerminalPainter._measureCharSize` takes
/// it: the widest and the tallest of the printable ASCII letters, each laid
/// out alone, unscaled. The painter is not exported, so its measurement is
/// repeated here; `console_metrics_test.dart` holds the two together.
Size consoleCell({TerminalStyle style = consoleTextStyle}) {
  final textStyle = style.toTextStyle();
  final paragraphStyle = textStyle.getParagraphStyle();
  final run = textStyle.getTextStyle(textScaler: TextScaler.noScaling);
  var width = 0.0;
  var height = 0.0;
  for (var codePoint = 0x21; codePoint <= 0x7e; codePoint++) {
    final builder = ui.ParagraphBuilder(paragraphStyle)
      ..pushStyle(run)
      ..addText(String.fromCharCode(codePoint));
    final paragraph = builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
    width = math.max(width, paragraph.maxIntrinsicWidth);
    height = math.max(height, paragraph.height);
    paragraph.dispose();
  }
  return Size(width, height);
}
