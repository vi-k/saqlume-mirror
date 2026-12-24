import 'dart:isolate';
import 'dart:typed_data';

/// What a line of a file's changes is, against the file's last commit.
enum MdChange { kept, added, removed }

/// The most edits [MdDiff.of] looks for between two texts: past it, what
/// is left between their common start and end is one edit, every line of
/// the base removed and every line of the file added. Rougher, but right,
/// and quick: the search costs as the edits grow.
const mdDiffLimit = 10000;

/// A file's text against its [base], line by line: the [text] of the two
/// together, the file's lines with the base's removed ones among them, as
/// `git diff` shows them, the removed lines of a change before its added
/// ones.
///
/// A line is what ends with `\n`, or the text's last, when it ends with
/// none: a text that ends with `\n` has no empty line after it. Its end is
/// kept apart: a text that ends with `\n` and one that does not differ in
/// their last line, as git's `\ No newline at end of file` says, so an
/// empty line added or removed at the end is shown (the review of task
/// 27's design, finding 9).
///
/// The texts are compared with Myers' algorithm after their common start
/// and end are cut, in linear room: `mergeTodo`'s table of the longest
/// common lines takes N·M cells. See [mdDiffLimit].
final class MdDiff {
  MdDiff._({
    required this.text,
    required this.kinds,
    required this.numbers,
    required this.origins,
    required this.changed,
    required this._fileLength,
    required this._fileStarts,
    required this._jointStarts,
    required this._jointOfFile,
  });

  /// The [file] against its [base].
  factory MdDiff.of(String base, String file, {int limit = mdDiffLimit}) {
    final baseLines = _lines(base), fileLines = _lines(file);
    final ids = <String, int>{};
    final a = Int32List(baseLines.length), b = Int32List(fileLines.length);
    for (var i = 0; i < a.length; i++) {
      a[i] = ids.putIfAbsent(baseLines[i], () => ids.length);
    }
    for (var j = 0; j < b.length; j++) {
      b[j] = ids.putIfAbsent(fileLines[j], () => ids.length);
    }
    final removed = Uint8List(a.length), added = Uint8List(b.length);
    _Myers(
      a,
      b,
      removed,
      added,
      limit,
      ids.length,
    ).compare(0, a.length, 0, b.length);
    _slide(baseLines, fileLines, removed, added);

    final kinds = <MdChange>[];
    final numbers = <int>[];
    final origins = <int>[];
    var baseAt = 0, fileAt = 0;
    final shown = StringBuffer();
    final jointOfFile = Int32List(b.length);
    final jointStarts = <int>[];
    void line(String of, MdChange kind, int number) {
      jointStarts.add(shown.length);
      if (kind == MdChange.removed) {
        origins.add(baseAt);
        baseAt += of.length;
      } else {
        origins.add(fileAt);
        fileAt += of.length;
        if (kind == MdChange.kept) baseAt += of.length;
      }
      shown
        ..write(of.endsWith('\n') ? of.substring(0, of.length - 1) : of)
        ..write('\n');
      kinds.add(kind);
      numbers.add(number);
    }

    var i = 0, j = 0;
    while (i < a.length || j < b.length) {
      while (i < a.length && removed[i] == 1) {
        line(baseLines[i++], MdChange.removed, 0);
      }
      while (j < b.length && added[j] == 1) {
        jointOfFile[j] = kinds.length;
        line(fileLines[j], MdChange.added, ++j);
      }
      if (i < a.length && j < b.length) {
        jointOfFile[j] = kinds.length;
        line(fileLines[j], MdChange.kept, ++j);
        i++;
      }
    }
    final text = shown.toString();
    jointStarts.add(text.length);
    final fileStarts = Int32List(b.length + 1);
    var start = 0;
    for (var k = 0; k < fileLines.length; k++) {
      fileStarts[k] = start;
      start += fileLines[k].length;
    }
    fileStarts[b.length] = start;
    return MdDiff._(
      text: text,
      kinds: List.unmodifiable(kinds),
      numbers: List.unmodifiable(numbers),
      origins: Int32List.fromList(origins),
      changed: base != file,
      fileLength: file.length,
      fileStarts: fileStarts,
      jointStarts: Int32List.fromList(jointStarts),
      jointOfFile: jointOfFile,
    );
  }

  /// Slides each run of lines only added or only removed along the lines
  /// equal at its two ends, as `git diff` does: to the lowest place where an
  /// empty line, or the end, follows it, else as low as it goes. The edits
  /// are as few; a paragraph added after another reads with its empty line
  /// first, and a function added between two with its braces whole (the
  /// mock of task 27).
  static void _slide(
    List<String> baseLines,
    List<String> fileLines,
    Uint8List removed,
    Uint8List added,
  ) {
    // The lines kept, paired in order: the runs are between them.
    final keptA = <int>[], keptB = <int>[];
    var i = 0, j = 0;
    while (i < removed.length || j < added.length) {
      while (i < removed.length && removed[i] == 1) {
        i++;
      }
      while (j < added.length && added[j] == 1) {
        j++;
      }
      if (i < removed.length && j < added.length) {
        keptA.add(i++);
        keptB.add(j++);
      }
    }
    _slideSide(keptA, keptB, baseLines, removed.length, added.length);
    _slideSide(keptB, keptA, fileLines, added.length, removed.length);
    removed.fillRange(0, removed.length, 1);
    added.fillRange(0, added.length, 1);
    for (final at in keptA) {
      removed[at] = 0;
    }
    for (final at in keptB) {
      added[at] = 0;
    }
  }

  /// [_slide] of the runs of one side, whose kept lines are [own], of
  /// [lines], [length] of them; [other], of [otherLength], the other's.
  static void _slideSide(
    List<int> own,
    List<int> other,
    List<String> lines,
    int length,
    int otherLength,
  ) {
    final pairs = own.length;
    // Gap g is the lines before the kept pair g, after the pair g - 1.
    int start(List<int> kept, int g) => g == 0 ? 0 : kept[g - 1] + 1;
    int end(List<int> kept, int g, int all) => g == pairs ? all : kept[g];
    bool none(List<int> kept, int g, int all) =>
        start(kept, g) == end(kept, g, all);
    bool empty(int g) => none(own, g, length) && none(other, g, otherLength);
    bool up(int g) =>
        g > 0 &&
        empty(g - 1) &&
        lines[own[g - 1]] == lines[end(own, g, length) - 1];
    bool down(int g) =>
        g < pairs && empty(g + 1) && lines[own[g]] == lines[start(own, g)];
    bool beforeEmpty(int g) {
      final after = end(own, g, length);
      return after == length || lines[after].trim().isEmpty;
    }

    for (var g = 0; g <= pairs; g++) {
      if (none(own, g, length) || !none(other, g, otherLength)) continue;
      // Up as far as it goes, then down to the place chosen.
      while (up(g)) {
        own[g - 1] = end(own, g, length) - 1;
        g--;
      }
      var lowest = g, chosen = beforeEmpty(g) ? g : -1;
      while (down(lowest)) {
        own[lowest] = start(own, lowest);
        lowest++;
        if (beforeEmpty(lowest)) chosen = lowest;
      }
      if (chosen < 0) chosen = lowest;
      while (lowest > chosen) {
        own[lowest - 1] = end(own, lowest, length) - 1;
        lowest--;
      }
      g = chosen;
    }
  }

  /// The two texts together: the file's lines and the base's removed ones,
  /// each ended by `\n`, the last too: an empty last line is a line of
  /// [MdDoc.plain]'s then.
  final String text;

  /// What each line of [text] is.
  final List<MdChange> kinds;

  /// The number of the file's line each line of [text] is, 1 for the
  /// first; 0 for a removed one, which is the base's.
  final List<int> numbers;

  /// Where each line of [text] starts in its own text: the base's for a
  /// removed one, the file's for the rest.
  final Int32List origins;

  /// Of [ofFile], one for each unit of the file, and [ofBase] of the base,
  /// as a code file's tones or a log's looks: the same for each unit of
  /// [text], 0 for its line ends and where either is null.
  T joined<T extends List<int>>(
    T? ofFile,
    T? ofBase,
    T Function(int length) make,
  ) {
    final joint = make(text.length);
    for (var k = 0; k < kinds.length; k++) {
      final from = kinds[k] == MdChange.removed ? ofBase : ofFile;
      if (from == null) continue;
      final start = _jointStarts[k];
      final length = _jointStarts[k + 1] - 1 - start;
      final origin = origins[k];
      final end = origin + length < from.length ? origin + length : from.length;
      if (end > origin) {
        joint.setRange(start, start + end - origin, from, origin);
      }
    }
    return joint;
  }

  /// The first line, 0 for the first of [text], of each run of lines added
  /// or removed: the file's changes, in order (task 452).
  late final List<int> changes = List.unmodifiable([
    for (var k = 0; k < kinds.length; k++)
      if (kinds[k] != MdChange.kept &&
          (k == 0 || kinds[k - 1] == MdChange.kept))
        k,
  ]);

  /// The runs of lines all added or all removed, in order: where in [text]
  /// each starts, and where the line after its last does, null at the end.
  late final List<({MdChange kind, int start, int? next})> runs = [
    for (var k = 0, end = 0; k < kinds.length; k = end)
      if (_runEnd(k) case final to when (end = to) > k)
        if (kinds[k] != MdChange.kept)
          (
            kind: kinds[k],
            start: _jointStarts[k],
            next: to < kinds.length ? _jointStarts[to] : null,
          ),
  ];

  /// The line after the last one of [line]'s kind from it on.
  int _runEnd(int line) {
    var end = line + 1;
    while (end < kinds.length && kinds[end] == kinds[line]) {
      end++;
    }
    return end;
  }

  /// The line of [text] that line [number] of the file is, 1 for the first;
  /// null for one it has not.
  int? jointOfFileLine(int number) => number < 1 || number > _jointOfFile.length
      ? null
      : _jointOfFile[number - 1];

  /// The line of [text] that line [number] of the base is, 1 for the first,
  /// kept or removed; null for one it has not.
  int? jointOfBaseLine(int number) => number < 1 || number > _jointOfBase.length
      ? null
      : _jointOfBase[number - 1];

  /// The number of the base's line each line of [text] is, 1 for the first;
  /// 0 for an added one.
  late final List<int> baseNumbers = () {
    var number = 0;
    return List<int>.unmodifiable([
      for (final kind in kinds) kind == MdChange.added ? 0 : ++number,
    ]);
  }();

  late final List<int> _jointOfBase = [
    for (var k = 0; k < kinds.length; k++)
      if (kinds[k] != MdChange.added) k,
  ];

  /// The line [line] of [text] without its end.
  String lineOf(int line) =>
      text.substring(_jointStarts[line], _jointStarts[line + 1] - 1);

  /// Where line [line] of [text] starts in it, the first or the last one
  /// past them.
  int startOf(int line) =>
      kinds.isEmpty ? 0 : _jointStarts[line.clamp(0, kinds.length - 1)];

  /// The line of [text] the offset [jointOffset] in it is on, 0 for the
  /// first.
  int lineAt(int jointOffset) => kinds.isEmpty
      ? 0
      : _lastAtOrBefore(_jointStarts, jointOffset).clamp(0, kinds.length - 1);

  /// Whether the file is not its base, byte for byte.
  final bool changed;

  final int _fileLength;

  /// Where each line of the file starts in it, and its length last.
  final Int32List _fileStarts;

  /// Where each line of [text] starts in it, and its length last.
  final Int32List _jointStarts;

  /// The line of [text] each line of the file is.
  final Int32List _jointOfFile;

  /// Where an offset in the file stands in [text]: on the same character
  /// of the same line, or its line's end, past it; the file's end at the
  /// text's.
  int jointOf(int fileOffset) {
    final lines = _jointOfFile.length;
    if (lines == 0) return 0;
    if (fileOffset >= _fileLength) return text.length;
    final offset = fileOffset < 0 ? 0 : fileOffset;
    final line = (_lastAtOrBefore(_fileStarts, offset)).clamp(0, lines - 1);
    final joint = _jointOfFile[line];
    final start = _jointStarts[joint];
    final length = _jointStarts[joint + 1] - 1 - start;
    final column = offset - _fileStarts[line];
    return start + (column < length ? column : length);
  }

  /// Where an offset in [text] stands in the file: on the same character of
  /// the same line, or its line's end, past it; on a removed line, at the
  /// start of the file's line under it, or at the file's end when none is.
  int fileOf(int jointOffset) {
    if (kinds.isEmpty) return 0;
    if (jointOffset >= text.length) return _fileLength;
    final offset = jointOffset < 0 ? 0 : jointOffset;
    final joint = _lastAtOrBefore(
      _jointStarts,
      offset,
    ).clamp(0, kinds.length - 1);
    for (var k = joint; k < kinds.length; k++) {
      if (kinds[k] == MdChange.removed) continue;
      final line = numbers[k] - 1;
      if (k != joint) return _fileStarts[line];
      final column = offset - _jointStarts[joint];
      final length = _jointStarts[joint + 1] - 1 - _jointStarts[joint];
      return _fileStarts[line] + (column < length ? column : length);
    }
    return _fileLength;
  }

  static int _lastAtOrBefore(Int32List starts, int offset) {
    var low = 0, high = starts.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (starts[middle] <= offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low - 1;
  }

  /// A text's lines, each with its `\n` when it has one.
  static List<String> _lines(String text) {
    final lines = <String>[];
    var start = 0;
    while (start < text.length) {
      final end = text.indexOf('\n', start);
      if (end < 0) {
        lines.add(text.substring(start));
        break;
      }
      lines.add(text.substring(start, end + 1));
      start = end + 1;
    }
    return lines;
  }
}

/// [MdDiff.of] away from the window, in an isolate: a text from
/// `mdReadAwayFrom` on takes it more than a frame.
Future<MdDiff> mdDiffAway(String base, String file) =>
    Isolate.run(() => MdDiff.of(base, file));

/// Myers' middle snake, after `diff-match-patch`'s `diff_bisect`: marks
/// the lines of [a] [removed] and those of [b] [added], in linear room.
final class _Myers {
  _Myers(this.a, this.b, this.removed, this.added, this.limit, int ids)
    : _reach = limit ~/ 2 + 1,
      _counts = Int32List(ids) {
    _v1 = Int32List(2 * _reach + 2)..fillRange(0, 2 * _reach + 2, -1);
    _v2 = Int32List(2 * _reach + 2)..fillRange(0, 2 * _reach + 2, -1);
  }

  final Int32List a, b;
  final Uint8List removed, added;
  final int limit;

  /// The most steps [_bisect] takes from either end.
  final int _reach;

  /// The furthest each diagonal got from the start and from the end, -1
  /// where none did: made once and set back after each [_bisect] to what
  /// it touched, as a new pair for each would cost more than the search.
  late final Int32List _v1, _v2;

  /// How many times each line is in a range of [a], while [_fewest]
  /// counts; nought between.
  final Int32List _counts;

  /// The fewest edits the ranges could take: the lines of either with no
  /// pair on the other side.
  int _fewest(int aLow, int aHigh, int bLow, int bHigh) {
    for (var i = aLow; i < aHigh; i++) {
      _counts[a[i]]++;
    }
    var paired = 0;
    for (var j = bLow; j < bHigh; j++) {
      if (_counts[b[j]] > 0) {
        _counts[b[j]]--;
        paired++;
      }
    }
    for (var i = aLow; i < aHigh; i++) {
      _counts[a[i]] = 0;
    }
    return aHigh - aLow + bHigh - bLow - 2 * paired;
  }

  void compare(int aLow, int aHigh, int bLow, int bHigh) {
    while (aLow < aHigh && bLow < bHigh && a[aLow] == b[bLow]) {
      aLow++;
      bLow++;
    }
    while (aLow < aHigh && bLow < bHigh && a[aHigh - 1] == b[bHigh - 1]) {
      aHigh--;
      bHigh--;
    }
    if (aLow == aHigh) {
      for (var j = bLow; j < bHigh; j++) {
        added[j] = 1;
      }
      return;
    }
    if (bLow == bHigh) {
      for (var i = aLow; i < aHigh; i++) {
        removed[i] = 1;
      }
      return;
    }
    // Past the limit by the lines with no pair alone, the search is not
    // begun: a file written anew is not searched through for seconds.
    final split = _fewest(aLow, aHigh, bLow, bHigh) > limit
        ? null
        : _bisect(aLow, aHigh, bLow, bHigh);
    if (split == null) {
      for (var i = aLow; i < aHigh; i++) {
        removed[i] = 1;
      }
      for (var j = bLow; j < bHigh; j++) {
        added[j] = 1;
      }
      return;
    }
    compare(aLow, split.x, bLow, split.y);
    compare(split.x, aHigh, split.y, bHigh);
  }

  /// Where the middle snake of the two ranges starts, or null past
  /// [limit] edits.
  ({int x, int y})? _bisect(int aLow, int aHigh, int bLow, int bHigh) {
    _touched = 0;
    _v1[_reach + 1] = 0;
    _v2[_reach + 1] = 0;
    try {
      return _snake(aLow, aHigh, bLow, bHigh);
    } finally {
      final from = (_reach - _touched - 2).clamp(0, _v1.length);
      final to = (_reach + _touched + 3).clamp(0, _v1.length);
      _v1.fillRange(from, to, -1);
      _v2.fillRange(from, to, -1);
    }
  }

  /// The furthest step [_snake] took.
  var _touched = 0;

  ({int x, int y})? _snake(int aLow, int aHigh, int bLow, int bHigh) {
    final n = aHigh - aLow, m = bHigh - bLow;
    final most = (n + m + 1) ~/ 2;
    final reach = most < _reach ? most : _reach;
    final offset = _reach;
    final v1 = _v1, v2 = _v2;
    final length = v1.length;
    final delta = n - m;
    final front = delta.isOdd;
    var k1start = 0, k1end = 0, k2start = 0, k2end = 0;
    for (var d = 0; d < reach; d++) {
      _touched = d;
      for (var k1 = -d + k1start; k1 <= d - k1end; k1 += 2) {
        final k1offset = offset + k1;
        var x1 = k1 == -d || (k1 != d && v1[k1offset - 1] < v1[k1offset + 1])
            ? v1[k1offset + 1]
            : v1[k1offset - 1] + 1;
        var y1 = x1 - k1;
        while (x1 < n && y1 < m && a[aLow + x1] == b[bLow + y1]) {
          x1++;
          y1++;
        }
        v1[k1offset] = x1;
        if (x1 > n) {
          k1end += 2;
        } else if (y1 > m) {
          k1start += 2;
        } else if (front) {
          final k2offset = offset + delta - k1;
          if (k2offset >= 0 && k2offset < length && v2[k2offset] != -1) {
            if (x1 >= n - v2[k2offset]) return (x: aLow + x1, y: bLow + y1);
          }
        }
      }
      for (var k2 = -d + k2start; k2 <= d - k2end; k2 += 2) {
        final k2offset = offset + k2;
        var x2 = k2 == -d || (k2 != d && v2[k2offset - 1] < v2[k2offset + 1])
            ? v2[k2offset + 1]
            : v2[k2offset - 1] + 1;
        var y2 = x2 - k2;
        while (x2 < n && y2 < m && a[aHigh - x2 - 1] == b[bHigh - y2 - 1]) {
          x2++;
          y2++;
        }
        v2[k2offset] = x2;
        if (x2 > n) {
          k2end += 2;
        } else if (y2 > m) {
          k2start += 2;
        } else if (!front) {
          final k1offset = offset + delta - k2;
          if (k1offset >= 0 && k1offset < length && v1[k1offset] != -1) {
            final x1 = v1[k1offset];
            final y1 = offset + x1 - k1offset;
            if (x1 >= n - x2) return (x: aLow + x1, y: bLow + y1);
          }
        }
      }
    }
    return null;
  }
}
