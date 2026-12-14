import 'dart:math';
import 'dart:typed_data';

import 'package:ansi_escape_codes/style.dart' as ansi;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/markdown/md_ansi.dart';
import 'package:saqlume/markdown/md_inline.dart';

/// [mdAnsiRead] reads a log in one pass of its own (task 35); the parser's
/// walk it took the place of reads every text as it does.
void main() {
  const esc = '\x1B';

  /// [raw] read as [mdAnsiRead] read it before task 35: the parser's walk,
  /// an object a piece.
  ({String text, Uint16List looks})? walked(String raw) {
    if (!raw.contains(esc) && !raw.contains('\x9B')) return null;
    final text = StringBuffer();
    final looks = Uint16List(raw.length);
    var at = 0;
    for (final piece in ansi.Parser(raw).pieces) {
      if (piece.entity case ansi.Text(:final string)) {
        text.write(string);
        final number = mdAnsiInk(_lookOf(piece.state)) >> MdInk.ansiShift;
        looks.fillRange(at, at + string.length, number);
        at += string.length;
      }
    }
    return (text: '$text', looks: looks.sublist(0, at));
  }

  /// Whether [raw] is read as the walk reads it: its text, the number of
  /// each unit's look, and the looks numbered on the way, in order.
  void readsAsWalked(String raw) {
    final known = mdAnsiKnown();
    final expected = walked(raw);
    final numbered = mdAnsiKnown();
    mdAnsiLearn(known);
    final read = mdAnsiRead(raw);
    final reason = 'raw: ${raw.codeUnits}';
    expect(read?.text, expected?.text, reason: reason);
    expect(read?.looks, expected?.looks, reason: reason);
    expect(mdAnsiKnown(), numbered, reason: reason);
  }

  test('a log reads as the parser walks it', () {
    final random = Random(35);
    final log = StringBuffer();
    const levels = ['32mINFO', '33mWARN', '31mERROR', '1;31mFATAL'];
    for (var i = 0; i < 3000; i++) {
      log.write(
        '$esc[2m2026-12-14 00:00:${i % 60}$esc[0m '
        '$esc[${levels[random.nextInt(levels.length)]}$esc[0m '
        '$esc[35m[scroll]$esc[0m frame $i '
        '$esc[38;5;${random.nextInt(256)}mid=$i$esc[0m\n',
      );
    }
    readsAsWalked('$log');
  });

  test('every code of a terminal reads as the parser walks it', () {
    for (final raw in [
      'plain\nlines\n',
      'only a C1 \x9B CSI',
      '00:01 +1: $esc[32mpassed$esc[0m\n'
          '$esc[1;31mfailed$esc[22m red$esc[39m\tdone\r\n',
      '$esc[38;5;208ma$esc[48;2;1;2;3mb$esc[0m'
          '$esc[2;3;4;9;7;8mc$esc[0m$esc[93md',
      'a$esc[2K$esc[1Ab$esc]8;;https://x.dev$esc\\link$esc]8;;$esc\\c',
      // Colons, a private CSI, intermediates, an unknown code.
      '$esc[4:3mx$esc[38:2::1:2:3my$esc[58;5;9mz$esc[?25l$esc[1 mw'
          '$esc[1<mv$esc[60mu$esc[38;5mt$esc[38;2;1;2ms',
      // The cursor saved with its style and brought back.
      '$esc[31ma${esc}7$esc[1;32mb${esc}8c${esc}8$esc[0md',
      '${esc}8 restored with nothing saved $esc[33mx${esc}8y',
      // Control strings cut short or closed, and a lone ESC.
      'a$esc]0;title\x07b$esc]0;cut$esc[31mc${esc}Pq$esc\\d${esc}Xs',
      '$esc^pm$esc[32me$esc'
          '_apc',
      '$esc(Bf$esc#8g${esc}ch$esc',
      '$esc[12\nx$esc[\ny$esc[@z$esc[1;2~w$esc[31',
      '$esc$esc[31mz$esc é$esc\x01',
    ]) {
      readsAsWalked(raw);
    }
  });

  test('random codes read as the parser walks them', () {
    final random = Random(316);
    const parts = [
      'a', 'é', '\n', '\t', '\r', '\x07', '\x9B', esc, '[', ']', 'P', 'X',
      '^', '_', '\\', '0', '1', '2', '3', '5', '8', '9', ';', ':', '<',
      '?', ' ', '!', 'm', 'K', 'A', '7', 'c', '(', '~', '@', '/', '>', //
      '$esc[31m', '$esc[1;32m', '$esc[38;5;208m', '$esc[48;2;1;2;3m',
      '$esc[0m', '$esc[m', '$esc[4:3m', '$esc[22m', '$esc[39;49m',
      '$esc[7m', '$esc[27m', '$esc[2;3m', '${esc}7', '${esc}8',
      '$esc]8;;u$esc\\', '$esc]0;t\x07', '${esc}Pq$esc\\', '$esc(B',
      '$esc[?25l', '$esc[2K', '$esc[1 m', '$esc[93m', '$esc[103m',
    ];
    for (var i = 0; i < 4000; i++) {
      final raw = StringBuffer();
      for (var n = random.nextInt(30); n > 0; n--) {
        raw.write(parts[random.nextInt(parts.length)]);
      }
      readsAsWalked('$raw');
    }
  });
}

MdAnsiLook _lookOf(ansi.Style style) => (
  foreground: _colourOf(style.foregroundColor),
  background: _colourOf(style.backgroundColor),
  flags:
      (style.isBold ? MdAnsiFlag.bold : 0) |
      (style.isDim ? MdAnsiFlag.dim : 0) |
      (style.isItalic ? MdAnsiFlag.italic : 0) |
      (style.isUnderline ? MdAnsiFlag.underline : 0) |
      (style.isStrikethrough ? MdAnsiFlag.strike : 0) |
      (style.isInverse ? MdAnsiFlag.inverse : 0) |
      (style.isInvisible ? MdAnsiFlag.invisible : 0),
);

int _colourOf(ansi.Color? colour) => switch (colour) {
  null => MdAnsiColour.none,
  ansi.Color16(:final color) || ansi.Color256(:final color) => color.index,
  final ansi.ColorRgb c => MdAnsiColour.rgb | c.r << 16 | c.g << 8 | c.b,
};
