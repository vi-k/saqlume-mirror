import 'dart:typed_data';

import 'package:ansi_escape_codes/style.dart' as ansi;
import 'package:meta/meta.dart' show visibleForTesting;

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
///
/// Read in one pass, a code at a time ([_codeEnd] cuts it as the parser of
/// `ansi_escape_codes` does): what a code does to the style the parser
/// says, once for each style and code met ([_AnsiStyles.after]). Its own
/// walk, an object a piece and the style of each, read a log of 21 MB in
/// 1.4 s in the tests' VM, this pass in under 0.1 s (task 35).
({String text, Uint16List looks})? mdAnsiRead(String raw) {
  if (!raw.contains('\x1B') && !raw.contains('\x9B')) return null;
  final styles = _AnsiStyles();
  final units = Uint16List(raw.length);
  final looks = Uint16List(raw.length);
  var at = 0, pos = 0, style = 0;
  int? saved;
  while (pos < raw.length) {
    final esc = raw.indexOf('\x1B', pos);
    final end = esc < 0 ? raw.length : esc;
    if (end > pos) {
      for (var from = pos, to = at; from < end; from++, to++) {
        units[to] = raw.codeUnitAt(from);
      }
      looks.fillRange(at, at + end - pos, styles.numberOf(style));
      at += end - pos;
    }
    if (esc < 0) break;
    pos = _codeEnd(raw, esc);
    switch (styles.after(style, raw, esc, pos)) {
      case _save:
        saved = style;
      case _restore:
        style = saved ?? 0;
      case final next:
        style = next;
    }
  }
  return (
    text: String.fromCharCodes(units, 0, at),
    looks: looks.sublist(0, at),
  );
}

/// Where the escape code starting at [esc] of [raw] ends, as the parser's
/// `escapeCodesRe` matches it there: a CSI, `ESC [`, its parameter bytes,
/// intermediate bytes and final byte; an OSC, `ESC ]`, up to a BEL or an
/// ST, else the next ESC; another control string, `ESC P`, `X`, `^` or
/// `_`, up to an ST, else the next ESC; any other ESC with its
/// intermediate bytes and a final byte, if one follows.
int _codeEnd(String raw, int esc) {
  final length = raw.length;
  var at = esc + 1;
  final kind = at < length ? raw.codeUnitAt(at) : -1;
  if (kind == 0x5B) {
    var csi = at + 1;
    while (csi < length && _within(raw.codeUnitAt(csi), 0x30, 0x3F)) {
      csi++;
    }
    while (csi < length && _within(raw.codeUnitAt(csi), 0x20, 0x2F)) {
      csi++;
    }
    if (csi < length && _within(raw.codeUnitAt(csi), 0x40, 0x7E)) {
      return csi + 1;
    }
  } else if (kind == 0x5D) {
    at++;
    while (at < length) {
      final unit = raw.codeUnitAt(at);
      if (unit == 0x07) return at + 1;
      if (unit == 0x1B) break;
      at++;
    }
    return _st(raw, at);
  } else if (kind == 0x50 || kind == 0x58 || kind == 0x5E || kind == 0x5F) {
    at++;
    while (at < length && raw.codeUnitAt(at) != 0x1B) {
      at++;
    }
    return _st(raw, at);
  }
  at = esc + 1;
  while (at < length && _within(raw.codeUnitAt(at), 0x20, 0x2F)) {
    at++;
  }
  if (at < length && _within(raw.codeUnitAt(at), 0x30, 0x7E)) at++;
  return at;
}

/// Past the ST, `ESC \\`, at [at] of [raw]; [at] when none stands there.
int _st(String raw, int at) =>
    at + 1 < raw.length &&
        raw.codeUnitAt(at) == 0x1B &&
        raw.codeUnitAt(at + 1) == 0x5C
    ? at + 2
    : at;

bool _within(int unit, int low, int high) => unit >= low && unit <= high;

/// The units of codes [mdAnsiRead] has handed the parser of
/// `ansi_escape_codes` so far: for a test to see that the work grows with
/// the log and no faster.
@visibleForTesting
int debugMdAnsiParsed = 0;

/// What [_AnsiStyles.after] answers for `ESC 7`, which puts the style
/// away, and for `ESC 8`, which brings it back.
const _save = -1, _restore = -2;

/// The styles one [mdAnsiRead] has met, by number, the terminal's own
/// first, and what each code met does to each: the parser of
/// `ansi_escape_codes` says it once, reading the codes that led to the
/// style ([_recipes]) and the code after them. A log has a few styles and
/// a few codes, written over and over: the answers last given stand in
/// [_slots], found by the style and the code's units without cutting the
/// code out of the log.
final class _AnsiStyles {
  final _styles = <ansi.Style>[ansi.Style.terminalColors];
  final _numbers = <ansi.Style, int>{ansi.Style.terminalColors: 0};

  /// The codes that bring the terminal's own style to each ([_recipeOf]).
  final _recipes = <String>[''];
  final _after = <Map<String, int>>[{}];
  final _looks = <int?>[null];

  static const _slots = 1024;
  final _slotCodes = List<String?>.filled(_slots, null);
  final _slotStyles = Int32List(_slots);
  final _slotAnswers = Int32List(_slots);

  /// The number of style [style]'s look ([mdAnsiLook]), numbered when a
  /// unit is first drawn in it.
  int numberOf(int style) =>
      _looks[style] ??= _numberOf(_lookOf(_styles[style]));

  /// The style the code from [start] to [end] of [raw] leaves after style
  /// [style]; [_save] or [_restore] for the cursor's pair.
  int after(int style, String raw, int start, int end) {
    var hash = style;
    for (var at = start + 1; at < end; at++) {
      hash = (hash * 31 + raw.codeUnitAt(at)) & 0x3FFFFFFF;
    }
    final slot = hash & (_slots - 1);
    final kept = _slotCodes[slot];
    if (kept != null &&
        _slotStyles[slot] == style &&
        kept.length == end - start &&
        raw.startsWith(kept, start)) {
      return _slotAnswers[slot];
    }
    final code = raw.substring(start, end);
    final answer = _answer(style, code);
    _slotCodes[slot] = code;
    _slotStyles[slot] = style;
    _slotAnswers[slot] = answer;
    return answer;
  }

  int _answer(int style, String code) {
    if (code.length < 2 || code.codeUnitAt(1) != 0x5B) {
      final entity = ansi.Parser(code).pieces.first.entity;
      if (entity is ansi.SaveCursor) return _save;
      if (entity is ansi.RestoreCursor) return _restore;
    }
    return _after[style][code] ??= () {
      final recipe = _recipes[style];
      debugMdAnsiParsed += recipe.length + code.length;
      final next = ansi.Parser('$recipe$code').finalState;
      return _numbers[next] ??= () {
        _styles.add(next);
        _recipes.add(_recipeOf(next, '$recipe$code'));
        _after.add({});
        _looks.add(null);
        return _styles.length - 1;
      }();
    }();
  }

  /// The codes that bring the terminal's own style to [style], which
  /// [chain] brought it to: the style's own opening ([ansi.Style.open]),
  /// a few codes however long the chain, where the parser reads it back
  /// as [style]. What a code does to the style hangs on the style alone,
  /// so the opening stands for the chain; were each style's recipe its
  /// parent's and one code more, a log of colours never reset would hand
  /// the parser ever longer recipes, the work growing as the square of
  /// the log (task 35).
  static String _recipeOf(ansi.Style style, String chain) {
    final open = style.open;
    if (open.length >= chain.length) return chain;
    debugMdAnsiParsed += open.length;
    return ansi.Parser(open).finalState == style ? open : chain;
  }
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
