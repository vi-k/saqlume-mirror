import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/markdown/md_ansi.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_glyphs.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/markdown/md_layout.dart';

void main() {
  const esc = '\x1B';

  /// The look of each unit of [raw] read, as runs of `(text, look)`.
  List<(String, MdAnsiLook)> runsOf(String raw) {
    final read = mdAnsiRead(raw)!;
    final runs = <(String, MdAnsiLook)>[];
    var start = 0;
    for (var at = 1; at <= read.text.length; at++) {
      if (at == read.text.length || read.looks[at] != read.looks[start]) {
        runs.add((
          read.text.substring(start, at),
          mdAnsiLook(read.looks[start]),
        ));
        start = at;
      }
    }
    return runs;
  }

  MdAnsiLook look({
    int foreground = MdAnsiColour.none,
    int background = MdAnsiColour.none,
    int flags = 0,
  }) => (foreground: foreground, background: background, flags: flags);

  test('a text with no escape code is not read', () {
    expect(mdAnsiRead('plain\nlines\n'), isNull);
  });

  test('a log keeps its words and lines, its codes become looks', () {
    final raw =
        '00:01 +1: $esc[32mpassed$esc[0m\n'
        '$esc[1;31mfailed$esc[22m red$esc[39m\tdone\r\n';
    expect(mdAnsiRead(raw)!.text, '00:01 +1: passed\nfailed red\tdone\r\n');
    expect(runsOf(raw), [
      ('00:01 +1: ', look()),
      ('passed', look(foreground: 2)),
      ('\n', look()),
      ('failed', look(foreground: 1, flags: MdAnsiFlag.bold)),
      (' red', look(foreground: 1)),
      ('\tdone\r\n', look()),
    ]);
  });

  test('every colour of a terminal is read, and its other looks', () {
    final raw =
        '$esc[38;5;208ma$esc[48;2;1;2;3mb$esc[0m'
        '$esc[2;3;4;9;7;8mc$esc[0m$esc[93md';
    expect(runsOf(raw), [
      ('a', look(foreground: 208)),
      ('b', look(foreground: 208, background: MdAnsiColour.rgb | 0x010203)),
      (
        'c',
        look(
          flags:
              MdAnsiFlag.dim |
              MdAnsiFlag.italic |
              MdAnsiFlag.underline |
              MdAnsiFlag.strike |
              MdAnsiFlag.inverse |
              MdAnsiFlag.invisible,
        ),
      ),
      ('d', look(foreground: 11)),
    ]);
  });

  test('a code of no colour is taken out and does nothing', () {
    final raw =
        'a$esc[2K$esc[1Ab$esc]8;;https://x.dev$esc\\link$esc]8;;$esc\\c';
    expect(mdAnsiRead(raw)!.text, 'ablinkc');
    expect(runsOf(raw), [('ablinkc', look())]);
  });

  test('the same look has the same number in every file', () {
    final one = mdAnsiRead('$esc[35mx')!;
    final two = mdAnsiRead('y $esc[35mz')!;
    expect(one.looks[0], two.looks[2]);
    expect(one.looks[0], isNot(0));
    expect(two.looks[0], 0);
  });

  // A long log is read in an isolate, which numbers looks of its own: the
  // window takes them in, as its, though it numbered others meanwhile.
  test(
    'a log read away has its looks numbered as the window has them',
    () async {
      final known = mdAnsiKnown();
      final raw = 'a$esc[38;5;201mb$esc[38;5;202mc';
      final away = await Isolate.run(() {
        mdAnsiLearn(known);
        final read = mdAnsiRead(raw)!;
        return (looks: read.looks, found: mdAnsiKnown().sublist(known.length));
      });
      expect(away.found.map((look) => look.foreground), [201, 202]);
      // The window numbered another while the log was read.
      final other = mdAnsiRead('$esc[38;5;203mx')!.looks.first;
      expect(other, known.length, reason: 'the number the isolate gave 201');
      mdAnsiAdopt(known.length, away.found, away.looks);
      expect(
        [for (final number in away.looks) mdAnsiLook(number).foreground],
        [MdAnsiColour.none, 201, 202],
      );

      // Read away again, the window numbering none: its numbers stand.
      final again = mdAnsiKnown();
      final second = await Isolate.run(() {
        mdAnsiLearn(again);
        final read = mdAnsiRead('$esc[38;5;204md$esc[38;5;201me')!;
        return (looks: read.looks, found: mdAnsiKnown().sublist(again.length));
      });
      final numbers = List.of(second.looks);
      mdAnsiAdopt(again.length, second.found, second.looks);
      expect(second.looks, numbers);
      expect(
        [for (final number in second.looks) mdAnsiLook(number).foreground],
        [204, 201],
      );
    },
  );

  test('a plain doc lays a log line out in its looks', () {
    final read = mdAnsiRead('ok $esc[32mgreen$esc[0m\n')!;
    final doc = MdDoc.plain(read.text, looks: read.looks);
    final line = MdLayout(doc, look: MdLook.source, columns: 80).line(0);
    expect(line.text, 'ok green');
    final green = read.looks[3];
    expect(
      [for (final ink in line.inks) MdInk.ansiOf(ink)],
      [...List.filled(3, 0), ...List.filled(5, green)],
    );
    expect(line.sources, [for (var i = 0; i < 8; i++) i]);
  });

  test('a look is drawn in the console colours, as the console draws it', () {
    final glyphs = MdGlyphs(MdPaint(Brightness.dark), TextScaler.noScaling);
    addTearDown(glyphs.dispose);
    final theme = consoleTheme(Brightness.dark);
    int ink(String raw) => mdAnsiRead(raw)!.looks.first << MdInk.ansiShift;
    TextStyle style(String raw) => glyphs.styleOf(ink(raw));
    Color? ground(String raw) =>
        glyphs.paint.ansiColours(MdInk.ansiOf(ink(raw))).ground;

    expect(style('$esc[32mx').color, theme.green);
    expect(ground('$esc[32mx'), isNull);
    // Bold's first eight colours bright, as the console's are.
    final bold = style('$esc[1;32mx');
    expect(bold.color, theme.brightGreen);
    expect(bold.fontWeight, FontWeight.bold);
    expect(style('$esc[38;5;196mx').color, const Color(0xFFFF0000));
    expect(style('$esc[38;2;1;2;3mx').color, const Color(0xFF010203));
    expect(ground('$esc[44mx'), theme.blue);
    // Inverse swaps the words and the ground, the console's own too.
    expect(style('$esc[7mx').color, theme.background);
    expect(ground('$esc[7mx'), theme.foreground);
    final dim = style('$esc[2;31mx').color!;
    expect(dim.r, closeTo(theme.red.r * 0.66, 0.01));
    expect(style('$esc[3mx').fontStyle, FontStyle.italic);
    expect(style('$esc[4mx').decoration, TextDecoration.underline);
    expect(style('$esc[9mx').decoration, TextDecoration.lineThrough);
    expect(glyphs.paint.underlines(ink('$esc[4mx')), isTrue);
    expect(glyphs.paint.strikes(ink('$esc[9mx')), isTrue);
    expect(style('$esc[8mx').color!.a, 0);
  });
}
