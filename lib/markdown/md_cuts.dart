import 'dart:typed_data';
import 'dart:ui' as ui;

/// Where a line of a table's cell may be cut besides its spaces, by the
/// writing and not by a count of letters: a word of any length stays whole
/// in every language (the owner, 2026-12-23, of a limit of 24 letters: «24
/// знака это для русского языка. на других языках будет другое значение»).
abstract final class MdCut {
  /// Within a word: never, unless it alone is wider than the whole view.
  static const none = 0;

  /// Between two words written with no space between them: Chinese and
  /// Japanese between characters, Thai, Lao, Khmer and Burmese between the
  /// words of the engine's dictionary.
  static const word = 1;

  /// After a sign of a word made of parts, a path's `/` or a name's `-`,
  /// `_` or `.`: only in a table that does not fit with its words whole.
  static const part = 2;
}

/// The [MdCut] before each character of [text], which begins at [starts]
/// (the text's length last); [widths] its columns.
Uint8List mdCuts(String text, List<int> starts, List<int> widths) {
  final count = widths.length;
  final cuts = Uint8List(count);
  int at(int c) {
    final unit = text.codeUnitAt(starts[c]);
    if (unit < 0xD800 || unit > 0xDBFF || starts[c] + 1 >= text.length) {
      return unit;
    }
    final low = text.codeUnitAt(starts[c] + 1);
    return low < 0xDC00 || low > 0xDFFF
        ? unit
        : 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00);
  }

  // Since the word began: whether a letter or a digit came, and whether
  // the last one was a digit.
  var some = false, digit = false;
  var spaceless = false;
  for (var c = 0; c < count; c++) {
    final rune = at(c);
    if (rune == 0x20) {
      some = digit = false;
      continue;
    }
    if (_dictionary(rune)) spaceless = true;
    if (c > 0 && widths[c] > 0) {
      final before = at(c - 1);
      if (before != 0x20) {
        if ((_ideographic(before) || _ideographic(rune)) &&
            !_opens(before) &&
            !_closes(rune)) {
          cuts[c] = MdCut.word;
        } else if (some &&
            _signs.contains(before) &&
            _isLetterOrDigit(rune) &&
            // A number, a date, a version and a time stay whole.
            !(digit && _isDigit(rune))) {
          cuts[c] = MdCut.part;
        }
      }
    }
    if (_isLetterOrDigit(rune)) {
      some = true;
      digit = _isDigit(rune);
    }
  }
  if (spaceless) _cutByDictionary(text, starts, widths, cuts, at);
  return cuts;
}

/// The words of Thai and its neighbours, which only a dictionary tells
/// apart: the engine's, as it wraps any text of the window.
void _cutByDictionary(
  String text,
  List<int> starts,
  List<int> widths,
  Uint8List cuts,
  int Function(int c) at,
) {
  final paragraph =
      (ui.ParagraphBuilder(ui.ParagraphStyle())..addText(text)).build()
        ..layout(const ui.ParagraphConstraints(width: double.infinity));
  for (var c = 1; c < widths.length; c++) {
    if (widths[c] == 0 || !_dictionary(at(c)) || !_dictionary(at(c - 1))) {
      continue;
    }
    final word = paragraph.getWordBoundary(ui.TextPosition(offset: starts[c]));
    if (word.start == starts[c]) cuts[c] = MdCut.word;
  }
  paragraph.dispose();
}

final _signs = {...r'/\-_.,:;=&?|@#+~–—'.runes};

/// A digit of any writing: a date in Arabic digits stays whole as one in
/// ours does. None but ours stands before the Arabic ones.
bool _isDigit(int rune) => rune < 0x0660
    ? rune >= 0x30 && rune <= 0x39
    : _digit.hasMatch(String.fromCharCode(rune));
final _digit = RegExp(r'\p{Nd}', unicode: true);

/// Every character past ASCII but the marks of punctuation is taken for a
/// letter: only [_signs] are cut after.
bool _isLetterOrDigit(int rune) => rune < 0x80
    ? _isDigit(rune) ||
          rune >= 0x41 && rune <= 0x5A ||
          rune >= 0x61 && rune <= 0x7A
    : rune >= 0xC0 && (rune < 0x2000 || rune > 0x206F);

/// Chinese and Japanese, their punctuation and their wide forms. Korean is
/// not: it writes spaces.
bool _ideographic(int rune) =>
    rune >= 0x2E80 && rune <= 0x312F ||
    rune >= 0x3190 && rune <= 0x9FFF ||
    rune >= 0xF900 && rune <= 0xFAFF ||
    rune >= 0xFF00 && rune <= 0xFF9F ||
    rune >= 0x20000 && rune <= 0x3FFFF;

/// Thai, Lao, Burmese and Khmer.
bool _dictionary(int rune) =>
    rune >= 0x0E00 && rune <= 0x0EFF ||
    rune >= 0x1000 && rune <= 0x109F ||
    rune >= 0x1780 && rune <= 0x17FF;

/// What does not begin a line beside an ideograph, as Chinese and Japanese
/// books set it.
bool _closes(int rune) => _closing.contains(rune);
final _closing = {
  ...'、。，．・：；？！）］｝〕〉》」』】〙〗〟’”»›ー々ゝゞヽヾ〜～…‥％'.runes,
  ...'ぁぃぅぇぉっゃゅょゎァィゥェォッャュョヮヵヶ'.runes,
  ...')]}.,:;?!%"\''.runes,
};

/// What does not end one.
bool _opens(int rune) => _opening.contains(rune);
final _opening = {...'（［｛〔〈《「『【〘〖〝‘“«‹'.runes, ...'([{"\''.runes};
