import 'dart:math' as math;

/// [text] without its escape sequences: CSI, OSC to BEL or ST, and the
/// two-byte ones.
///
/// DCS, SOS, PM and APC end the way OSC does. An escape [text] ends inside
/// of is dropped; a malformed one loses what was read of it, and the text
/// after it stays.
String withoutEscapes(String text) => _clean(text).$1;

/// The job `claude --bg` said it started: `backgrounded · <job>`.
///
/// The job is in colour, may be a link, and the spaces around `·` may be
/// cursor moves: the text is read without its escapes, and the spaces are
/// not needed. Eight lowercase hexadecimal digits and no ninth, the shape
/// `claude attach` takes.
String? backgroundedJob(String text) =>
    _backgrounded.firstMatch(withoutEscapes(text))?[1];

/// Reads a launch's output as it comes, for its job and nothing else:
/// keeps at most [limit] characters, and stops once the job is found.
///
/// All of the output is read, however long a trust screen redrawn on every
/// resize makes it, and none of it is kept beyond what a job cut between two
/// pieces needs. An escape still open after [limit] characters is dropped,
/// and the text after it is read. [job] is asked once the output is over: a
/// job at the very end of what was read is the job, though a ninth digit in
/// the next piece would undo it.
final class LaunchReader {
  LaunchReader({this._limit = 65536});

  final int _limit;

  /// The raw tail of the output that an escape not yet ended starts.
  var _pending = '';

  /// The text without escapes from the place a job may still begin.
  var _text = '';

  String? _job;
  String? _atEnd;

  String? get job => _job ?? _atEnd;

  void add(String chunk) {
    if (_job != null) return;
    final raw = _pending + chunk;
    final (text, rest) = _clean(raw);
    _pending = raw.substring(rest);
    if (_pending.length > _limit) _pending = '';
    _text += text;
    _look();
  }

  void _look() {
    final found = _backgrounded.firstMatch(_text);
    if (found != null && found.end < _text.length) {
      _job = found[1];
      _text = _pending = '';
      return;
    }
    final unfinished = _unfinished.firstMatch(_text);
    if (unfinished != null) {
      _text = _text.substring(unfinished.start);
      _atEnd = _backgrounded.matchAsPrefix(_text)?[1];
    } else {
      // A word cut at the end: `backgrounded` less one letter at most.
      _text = _text.substring(math.max(0, _text.length - 11));
      _atEnd = null;
    }
  }
}

final _backgrounded = RegExp(r'backgrounded\s*·\s*([0-9a-f]{8})(?![0-9a-f])');

/// A job the text ends in the middle of, or at the end of: the next piece
/// decides it.
final _unfinished = RegExp(r'backgrounded\s*(?:·\s*[0-9a-f]{0,8})?$');

/// [text] without its escapes, up to the escape it ends inside of, and
/// where that escape starts: the length of [text] when there is none.
(String, int) _clean(String text) {
  final clean = StringBuffer();
  var start = 0;
  while (true) {
    final escape = text.indexOf('\x1b', start);
    if (escape < 0) {
      clean.write(text.substring(start));
      return (clean.toString(), text.length);
    }
    clean.write(text.substring(start, escape));
    final end = _escapeEnd(text, escape);
    if (end == null) return (clean.toString(), escape);
    start = end;
  }
}

/// Where the escape at [at] ends, or null when [text] ends inside it.
int? _escapeEnd(String text, int at) {
  if (at + 1 == text.length) return null;
  final kind = text.codeUnitAt(at + 1);
  if (kind == 0x5b) {
    // CSI: parameters and intermediates, then a final byte. Anything else
    // ends it before itself.
    for (var index = at + 2; index < text.length; index++) {
      final unit = text.codeUnitAt(index);
      if (unit >= 0x40 && unit <= 0x7e) return index + 1;
      if (unit < 0x20 || unit > 0x3f) return index;
    }
    return null;
  }
  if (_strings.contains(kind)) {
    // OSC, DCS, SOS, PM, APC: to BEL or ST. Another escape inside ends the
    // string before itself.
    for (var index = at + 2; index < text.length; index++) {
      final unit = text.codeUnitAt(index);
      if (unit == 0x07) return index + 1;
      if (unit == 0x1b) {
        if (index + 1 == text.length) return null;
        return text.codeUnitAt(index + 1) == 0x5c ? index + 2 : index;
      }
    }
    return null;
  }
  // Intermediates, then a final byte; without one, the escape alone goes.
  for (var index = at + 1; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    if (unit >= 0x20 && unit <= 0x2f) continue;
    return unit >= 0x30 && unit <= 0x7e ? index + 1 : at + 1;
  }
  return null;
}

/// `]`, `P`, `X`, `^`, `_`.
const _strings = {0x5d, 0x50, 0x58, 0x5e, 0x5f};
