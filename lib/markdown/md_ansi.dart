import 'dart:typed_data';

import 'package:ansi_escape_codes/style.dart' as ansi;

import 'md_inline.dart';

/// How an ANSI escape code's style drew a unit of a text file: [foreground]
/// and [background] as [mdAnsiColour] keeps them, none for the console's
/// own; [flags] of [MdAnsiFlag]. A log's colours, as the program that wrote
/// it set them for a terminal (the owner, 2026-11-30: «да, делай коды ANSI
/// в журналах»).
typedef MdAnsiLook = ({int foreground, int background, int flags});

/// [MdAnsiLook.flags]: what besides its colours a unit is drawn with.
abstract final class MdAnsiFlag {
  static const bold = 1,
      dim = 2,
      italic = 4,
      underline = 8,
      strike = 16,
      inverse = 32,
      invisible = 64;
}

/// A colour of [MdAnsiLook]: none, an index of xterm's 256 colours, or
/// [rgb] over 24 bits of red, green and blue.
abstract final class MdAnsiColour {
  static const none = -1, rgb = 0x1000000;
}

/// The looks numbered so far, the first the console's own: the number of
/// one goes in a unit's ink ([MdInk.ansi]), so that a glyph laid out once
/// in it is kept for every file. A log has a few; past [_most] a look is
/// drawn as the console's own.
final _looks = <MdAnsiLook>[
  (foreground: MdAnsiColour.none, background: MdAnsiColour.none, flags: 0),
];
final _numbers = <MdAnsiLook, int>{_looks.first: 0};
const _most = MdInk.ansi >> MdInk.ansiShift;

/// The look numbered [number] ([MdInk.ansiOf]).
MdAnsiLook mdAnsiLook(int number) =>
    number < _looks.length ? _looks[number] : _looks.first;

int _numberOf(MdAnsiLook look) => _numbers[look] ??= _looks.length > _most
    ? 0
    : (_looks..add(look)).length - 1;

/// The ink a unit drawn in [look] wears ([MdInk.ansi]): a page of the
/// window's own that wants a console's colour, as a log's has them.
int mdAnsiInk(MdAnsiLook look) => _numberOf(look) << MdInk.ansiShift;

/// The looks numbered so far: for an isolate that reads a log away from
/// the window to number them as the window does ([mdAnsiLearn]).
List<MdAnsiLook> mdAnsiKnown() => List.of(_looks);

/// Numbers [known] as the window numbered them, in an isolate that reads
/// a log away from it; the looks it finds after them are numbered on.
void mdAnsiLearn(List<MdAnsiLook> known) {
  _looks
    ..clear()
    ..addAll(known);
  _numbers
    ..clear()
    ..addAll({for (final (number, look) in known.indexed) look: number});
}

/// Takes in [found], the looks an isolate numbered after the first [known]
/// it learned, for [looks] it read: renumbered when the window numbered
/// others meanwhile.
void mdAnsiAdopt(int known, List<MdAnsiLook> found, Uint16List looks) {
  final numbers = [for (final look in found) _numberOf(look)];
  var same = true;
  for (final (i, number) in numbers.indexed) {
    if (number != known + i) same = false;
  }
  if (same) return;
  for (var at = 0; at < looks.length; at++) {
    final number = looks[at];
    if (number >= known && number - known < numbers.length) {
      looks[at] = numbers[number - known];
    }
  }
}

/// [raw] with its escape codes taken out, and the number of the look each
/// unit of what is left is drawn in ([mdAnsiLook]); none when [raw] has no
/// escape code. A code but colour's, a cursor's move or a link's, is taken
/// out and does nothing.
({String text, Uint16List looks})? mdAnsiRead(String raw) {
  if (!raw.contains('\x1B') && !raw.contains('\x9B')) return null;
  final text = StringBuffer();
  final looks = Uint16List(raw.length);
  var at = 0;
  for (final piece in ansi.Parser(raw).pieces) {
    if (piece.entity case ansi.Text(:final string)) {
      text.write(string);
      looks.fillRange(at, at + string.length, _numberOf(_lookOf(piece.state)));
      at += string.length;
    }
  }
  return (text: '$text', looks: looks.sublist(0, at));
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

/// [text] from [from] to [to] as runs split where [looks] change, each in
/// its look's ink ([MdInk.ansi]) over [ink]: `looks[lookAt + i - from]`
/// is unit `i`'s. [sourceOf] gives each unit's source offset.
void mdAnsiRuns(
  List<MdRun> runs,
  String text,
  int from,
  int to,
  int ink,
  Uint16List looks,
  int lookAt,
  int Function(int at) sourceOf,
) {
  var start = from;
  while (start < to) {
    final own = looks[lookAt + start - from];
    var end = start + 1;
    while (end < to && looks[lookAt + end - from] == own) {
      end++;
    }
    runs.add(
      MdRun(text.substring(start, end), [
        for (var at = start; at < end; at++) sourceOf(at),
      ], ink: ink | own << MdInk.ansiShift),
    );
    start = end;
  }
}
