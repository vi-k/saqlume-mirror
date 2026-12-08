import 'package:xterm2/core.dart';
import 'package:xterm2/xterm.dart';

/// The main screen of [terminal] with its scrollback, its last [limit] lines,
/// as text a terminal draws back the same: characters with their colours and
/// weight in SGR, a tab as the spaces it went over, a wrapped line joined to
/// the one it continues so that a terminal of another width wraps it anew.
/// Lines from [end] on stay out, as do the empty ones at the bottom; what a
/// full-screen program draws on the other screen is never in it, nor a line
/// [leaves] names by its text, [last] when nothing is kept after it.
///
/// With a [cache], the text of each line above the screen, with its SGR and
/// without, is worked out once and kept there for the next call: a terminal
/// keeping its screen every two seconds while it prints went over 5000 lines
/// of scrollback cell by cell each time, 40 ms of the main isolate's on
/// 2026-10-31.
String terminalScreen(
  Terminal terminal, {
  int limit = 5000,
  int? end,
  bool Function(String line, {required bool last})? leaves,
  ScreenCache? cache,
}) {
  final lines = terminal.mainBuffer.lines;
  var last = (end ?? lines.length).clamp(0, lines.length);
  while (last > 0 && lines[last - 1].getTrimmedLength() == 0) {
    last--;
  }
  var first = (last - limit).clamp(0, last);
  // Not from the middle of a line that wrapped.
  while (first > 0 && lines[first].isWrapped) {
    first--;
  }
  // Above the screen a line no longer changes: the cursor never reaches it.
  final settled = lines.length - terminal.viewHeight;
  String plain(int y) {
    final line = lines[y];
    if (y >= settled || cache == null) return line.getText();
    return cache._plain[line] ??= line.getText();
  }

  // The lines [leaves] names, decided from the bottom up: whether anything
  // is kept after a line is known only below it.
  final left = <int>{};
  if (leaves != null) {
    var keptAfter = false;
    var next = last;
    for (var y = last - 1; y >= first; y--) {
      if (y > first && lines[y].isWrapped) continue;
      final text = StringBuffer();
      for (var x = y; x < next; x++) {
        text.write(plain(x));
      }
      if (leaves(text.toString().trimRight(), last: !keptAfter)) {
        for (var x = y; x < next; x++) {
          left.add(x);
        }
      } else {
        keptAfter = true;
      }
      next = y;
    }
  }
  final out = StringBuffer();
  final kept = cache?._lines;
  for (var y = first; y < last; y++) {
    if (left.contains(y)) continue;
    final line = lines[y];
    if (y < settled && kept != null) {
      out.write(kept[line] ??= _lineText(line));
    } else {
      out.write(_lineText(line));
    }
    final wraps = y + 1 < last && lines[y + 1].isWrapped;
    if (!wraps) out.write('\r\n');
  }
  return out.toString();
}

/// What [terminalScreen] writes of the lines above a terminal's screen,
/// each line's text by the line itself: one per terminal, for as long as it
/// keeps its screen. A line that leaves the buffer takes its text with it.
///
/// [clear] it whenever the terminal resizes, before the next call: a new
/// width reflows the lines in place, and a taller screen takes lines of the
/// scrollback back into it, where the cursor reaches them.
final class ScreenCache {
  var _lines = Expando<String>();
  var _plain = Expando<String>();

  void clear() {
    _lines = Expando<String>();
    _plain = Expando<String>();
  }
}

/// One line as text with its colours and weight in SGR, from the style a
/// line starts at back to it.
String _lineText(BufferLine line) {
  final out = StringBuffer();
  final style = _Style();
  final length = line.getTrimmedLength();
  for (var x = 0; x < length; x++) {
    final width = line.getWidth(x);
    // The second cell of a wide character.
    if (width == 0 && x > 0 && line.getWidth(x - 1) == 2) continue;
    style.to(
      out,
      foreground: line.getForeground(x),
      background: line.getBackground(x),
      attributes: line.getAttributes(x) & _drawn,
    );
    final codePoint = line.getCodePoint(x);
    // A tab keeps its mark in the cell it was written at, the cells it went
    // over empty: written back, it would go over them once more.
    out.writeCharCode(codePoint == 0 || codePoint == 0x09 ? 0x20 : codePoint);
    if (line.getCombiningCharacters(x) case final combining?) {
      out.write(combining);
    }
  }
  style.to(out, foreground: 0, background: 0, attributes: 0);
  return out.toString();
}

/// Whether [terminal]'s shell waits at a prompt it marked, and the line that
/// prompt starts on: what [terminalScreen] leaves out, as the next shell
/// draws its own.
int? lastPromptLine(Terminal terminal) {
  if (terminal.isUsingAltBuffer) return null;
  final height = terminal.mainBuffer.height;
  if (terminal.isSemanticPromptLine(height - 1)) return height - 1;
  return terminal.semanticPromptLineBefore(height);
}

const _drawn =
    CellAttr.bold |
    CellAttr.faint |
    CellAttr.italic |
    CellAttr.underline |
    CellAttr.inverse |
    CellAttr.invisible |
    CellAttr.strikethrough;

/// What the text written so far is drawn with; SGR is written only where it
/// changes.
final class _Style {
  var _foreground = 0;
  var _background = 0;
  var _attributes = 0;

  void to(
    StringBuffer out, {
    required int foreground,
    required int background,
    required int attributes,
  }) {
    if (foreground == _foreground &&
        background == _background &&
        attributes == _attributes) {
      return;
    }
    final codes = <String>['0'];
    if (attributes & CellAttr.bold != 0) codes.add('1');
    if (attributes & CellAttr.faint != 0) codes.add('2');
    if (attributes & CellAttr.italic != 0) codes.add('3');
    if (attributes & CellAttr.underline != 0) codes.add('4');
    if (attributes & CellAttr.inverse != 0) codes.add('7');
    if (attributes & CellAttr.invisible != 0) codes.add('8');
    if (attributes & CellAttr.strikethrough != 0) codes.add('9');
    if (_colour(foreground, background: false) case final code?) {
      codes.add(code);
    }
    if (_colour(background, background: true) case final code?) {
      codes.add(code);
    }
    out.write('\x1b[${codes.join(';')}m');
    _foreground = foreground;
    _background = background;
    _attributes = attributes;
  }

  static String? _colour(int colour, {required bool background}) {
    final value = colour & CellColor.valueMask;
    return switch (colour & CellColor.typeMask) {
      CellColor.named when value < 8 => '${(background ? 40 : 30) + value}',
      CellColor.named => '${(background ? 100 : 90) + value - 8}',
      CellColor.palette => '${background ? 48 : 38};5;$value',
      CellColor.rgb =>
        '${background ? 48 : 38};2;${value >> 16 & 0xff};'
            '${value >> 8 & 0xff};${value & 0xff}',
      _ => null,
    };
  }
}
