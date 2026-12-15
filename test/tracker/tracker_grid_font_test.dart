// The SF font is read from macOS's own fonts: a Linux runner has none.
@Tags(['macos'])
library;

import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/tracker/tracker_grid.dart';

/// The console's first family, `monospace`, drawn by a Mac's own SF Mono:
/// the test font's ascent and descent spread no rounding, the words stand
/// on one baseline whatever the strut, and the case would see nothing.
final _sfMono = File('/System/Library/Fonts/SFNSMono.ttf');

void main() {
  setUpAll(() async {
    if (!_sfMono.existsSync()) return;
    final bytes = _sfMono.readAsBytesSync();
    await (FontLoader(
      consoleTextStyle.fontFamily,
    )..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
  });

  // «когда я переключаюсь с вкладки Беседы на вкладку Задачи, я вижу как
  // текст в Задаче уходит на 1pt вниз. исправь. тексты должны быть на своих
  // местах ровно по ячейкам» (the owner's task 115, 2026-12-05).
  test("a line on the grid is a cell high, its words on the console's "
      'baseline', () {
    final grid = TrackerGrid.of(consoleTextStyle);
    TextPainter lay(TextStyle style, [StrutStyle? strut]) => TextPainter(
      text: TextSpan(text: '#13 Feed', style: style),
      strutStyle: strut,
      textDirection: TextDirection.ltr,
    )..layout();
    // As the console and the summary over the Conversation set a line: the
    // console's style, no strut.
    final console = lay(
      consoleTextStyle.toTextStyle().copyWith(letterSpacing: 0),
    );
    final page = lay(grid.text, grid.strut);
    expect(page.height, consoleCell().height);
    expect(console.height, consoleCell().height);
    expect(
      page.computeDistanceToActualBaseline(TextBaseline.alphabetic),
      console.computeDistanceToActualBaseline(TextBaseline.alphabetic),
    );
    console.dispose();
    page.dispose();
  }, skip: _sfMono.existsSync() ? false : 'no SF Mono on this machine');
}
