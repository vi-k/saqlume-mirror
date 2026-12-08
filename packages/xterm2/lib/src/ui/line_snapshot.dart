import 'dart:math' show min;
import 'dart:typed_data';

import 'package:xterm2_core/xterm2_core.dart';

// Saqlume: the render keeps what it drew of a line and draws it again while
// the line still holds what it held then, rather than every cell anew at
// every paint (a CPU profile of 2026-11-21: a busy console spent 2.3 ms a
// paint on lines that had not changed).

/// A copy of what is drawn of a [BufferLine]: its cells, their combining
/// characters and their underline colours.
final class LineSnapshot {
  LineSnapshot._(this._length, this._data, this._marks, this._underlines);

  /// Copies what [line] holds now.
  factory LineSnapshot.of(BufferLine line) {
    final length = line.length;
    final data = line.data;
    final words = min(length * _cellSize, data.length);
    return LineSnapshot._(
      length,
      Uint32List.fromList(Uint32List.sublistView(data, 0, words)),
      line.hasCombiningCharacters ? _marksOf(line) : null,
      _underlinesOf(line),
    );
  }

  /// The words a cell takes in [BufferLine.data].
  static const _cellSize = 4;

  final int _length;
  final Uint32List _data;
  final Map<int, String>? _marks;
  final Map<int, int>? _underlines;

  /// Whether [line] still holds what this copy took of it.
  bool heldBy(BufferLine line) {
    if (line.length != _length) return false;
    final data = line.data;
    final words = _data;
    if (words.length != min(_length * _cellSize, data.length)) return false;
    for (var i = 0; i < words.length; i++) {
      if (words[i] != data[i]) return false;
    }
    final marks = line.hasCombiningCharacters ? _marksOf(line) : null;
    return _same(_marks, marks) && _same(_underlines, _underlinesOf(line));
  }

  static Map<int, String>? _marksOf(BufferLine line) {
    Map<int, String>? marks;
    for (var i = 0; i < line.length; i++) {
      final mark = line.getCombiningCharacters(i);
      if (mark != null) (marks ??= {})[i] = mark;
    }
    return marks;
  }

  static Map<int, int>? _underlinesOf(BufferLine line) {
    Map<int, int>? colors;
    for (var i = 0; i < line.length; i++) {
      final color = line.getUnderlineColor(i);
      if (color != 0) (colors ??= {})[i] = color;
    }
    return colors;
  }

  static bool _same<V>(Map<int, V>? kept, Map<int, V>? now) {
    if (kept == null || now == null) return kept == null && now == null;
    if (kept.length != now.length) return false;
    for (final entry in kept.entries) {
      if (now[entry.key] != entry.value) return false;
    }
    return true;
  }
}
