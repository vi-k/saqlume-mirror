import 'package:flutter/foundation.dart';

import '../markdown/md_diff.dart';
import 'task_changes.dart';

/// Lines [from] to [to] of the text whose blob is [blob], 1 for the first,
/// both ends taken in.
typedef BlobLines = ({String blob, int from, int to});

/// Where a comment on a task's changes was put (task 382): the file, and the
/// lines, in texts that never change. Where they are in another text of the
/// file, [findLines] says.
@immutable
final class LinePlace {
  const LinePlace({
    required this.file,
    this.old,
    this.now,
    this.code = const [],
    required this.at,
    this.from,
    this.to,
    this.uncommitted = false,
  });

  static LinePlace? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final file = json['file'], at = json['at'];
    if (file is! String || at is! int) return null;
    BlobLines? side(String key) => switch (json['lines']) {
      final Map<String, Object?> sides => switch (sides[key]) {
        {'blob': final String blob, 'from': final int from, 'to': final int to}
            when from > 0 && to >= from =>
          (blob: blob, from: from, to: to),
        _ => null,
      },
      _ => null,
    };
    return LinePlace(
      file: file,
      old: side('old'),
      now: side('new'),
      code: switch (json['code']) {
        final List<Object?> lines => List.unmodifiable(
          lines.whereType<String>(),
        ),
        _ => const [],
      },
      at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
      from: switch (json['from']) {
        final int from => from,
        _ => null,
      },
      to: switch (json['to']) {
        final int to => to,
        _ => null,
      },
      uncommitted: json['uncommitted'] == true,
    );
  }

  Map<String, Object?> toJson() {
    Map<String, Object?> side(BlobLines lines) => {
      'blob': lines.blob,
      'from': lines.from,
      'to': lines.to,
    };
    return {
      'file': file,
      if (onLines)
        'lines': {
          if (old case final old?) 'old': side(old),
          if (now case final now?) 'new': side(now),
        },
      if (code.isNotEmpty) 'code': code,
      'at': at.millisecondsSinceEpoch ~/ 1000,
      'from': ?from,
      'to': ?to,
      if (uncommitted) 'uncommitted': true,
    };
  }

  /// The file's [ChangedFile.key] where the comment was put.
  final String file;

  /// The lines taken, as each side's text has them: removed ones are the
  /// old side's alone, added ones the new one's. Both null for a comment on
  /// the file.
  final BlobLines? old, now;

  /// The lines as they were on the screen, each with its sign first: a
  /// space, `+` or `-`.
  final List<String> code;

  final DateTime at;

  /// The boundaries of the part it was put in; [to] null for the task's copy
  /// as it was then. Neither for one put among the [uncommitted].
  final int? from, to;
  final bool uncommitted;

  bool get onLines => old != null || now != null;

  /// The blobs its lines are in.
  Iterable<String> get blobs => [?old?.blob, ?now?.blob];

  /// The side its lines are looked for by: the new one unless they were all
  /// removed.
  BlobLines? get anchor => now ?? old;

  /// The lines of [anchor], without their signs; none when some of them were
  /// left out: those that are here do not follow each other.
  List<String> get anchorCode => [
    if (!code.any((line) => line.startsWith(_cut)))
      for (final line in code)
        if (line.isNotEmpty && line[0] != (now == null ? '+' : '-'))
          line.substring(1),
  ];

  @override
  bool operator ==(Object other) =>
      other is LinePlace &&
      other.file == file &&
      other.old == old &&
      other.now == now &&
      other.at == at &&
      other.from == from &&
      other.to == to &&
      other.uncommitted == uncommitted &&
      listEquals(other.code, code);

  @override
  int get hashCode => Object.hash(file, old, now, at, from, to, uncommitted);
}

/// The place of the lines [first] to [last] of [diff], 0 for the first, as
/// the file [file] shows them between two boundaries, or [uncommitted];
/// null when the file has no text to be found by.
LinePlace? placeOfLines(
  MdDiff diff,
  ChangedFile file, {
  required int first,
  required int last,
  required DateTime at,
  int? from,
  int? to,
  bool uncommitted = false,
}) {
  BlobLines? side(String? blob, int Function(int line) numberOf) {
    if (blob == null) return null;
    int? low, high;
    for (var line = first; line <= last; line++) {
      final number = numberOf(line);
      if (number == 0) continue;
      low ??= number;
      high = number;
    }
    return low == null || high == null
        ? null
        : (blob: blob, from: low, to: high);
  }

  final old = side(file.old, (line) => diff.baseNumbers[line]);
  final now = side(file.now, (line) => diff.numbers[line]);
  if (old == null && now == null) return null;
  return LinePlace(
    file: file.key,
    old: old,
    now: now,
    code: _codeOf(diff, first, last),
    at: at,
    from: from,
    to: to,
    uncommitted: uncommitted,
  );
}

/// The most lines of code a comment is sent with: its first ones and its
/// last ones, with a line between them that says how many were left out.
const _firstLines = 40, _lastLines = 20;

/// The longest line of them, in characters.
const _longestLine = 400;

/// What stands for what was left out.
const _cut = '…';

List<String> _codeOf(MdDiff diff, int first, int last) {
  String line(int at) {
    final text = diff.lineOf(at);
    var end = text.length;
    if (end > _longestLine) {
      end = _longestLine;
      // Not between the two halves of a letter.
      if (text.codeUnitAt(end - 1) & 0xfc00 == 0xd800) end--;
    }
    return [
      switch (diff.kinds[at]) {
        MdChange.kept => ' ',
        MdChange.added => '+',
        MdChange.removed => '-',
      },
      text.substring(0, end),
      if (end < text.length) _cut,
    ].join();
  }

  final count = last - first + 1;
  const most = _firstLines + _lastLines;
  return [
    for (var at = 0; at < count; at++)
      if (count <= most + 1 || at < _firstLines || at >= count - _lastLines)
        line(first + at)
      else if (at == _firstLines)
        '$_cut ${count - most} lines $_cut',
  ];
}

/// Where a comment stands in the changes shown: under their line [line], 0
/// for the first, or over them all when null. [changed]: its lines are not
/// there as they were.
typedef FoundPlace = ({int? line, bool changed});

/// Where the lines of [place] are in the changes [shown], of the file from
/// the blob [old] to the blob [now]; null when they are not there yet.
///
/// [toNow] and [toOld] are the changes from the text [place] was put in
/// ([LinePlace.anchor]) to each side's; null where that text is gone, and
/// the lines are then looked for by their words. [reached]: the part shown
/// ends no earlier than the one the comment was put in.
FoundPlace? findLines(
  LinePlace place, {
  required MdDiff shown,
  required String? old,
  required String? now,
  required MdDiff? toNow,
  required MdDiff? toOld,
  required bool reached,
}) {
  final anchor = place.anchor;
  if (anchor == null) return (line: null, changed: false);
  FoundPlace? under(int? line) =>
      line == null ? null : (line: line, changed: false);

  if (anchor.blob == now) {
    final line = shown.jointOfFileLine(anchor.to);
    // Where it was put, a line removed may be the last one taken.
    final gone = switch (place) {
      LinePlace(now: _?, old: final was?) when was.blob == old =>
        shown.jointOfBaseLine(was.to),
      _ => null,
    };
    if (line != null) return under(gone != null && gone > line ? gone : line);
  } else if (anchor.blob == old) {
    if (shown.jointOfBaseLine(anchor.to) case final line?) return under(line);
  }

  if (toNow == null || toOld == null) {
    return _findWords(place, shown, reached: reached);
  }
  final here = _kept(toNow, anchor);
  if (here.all) return under(shown.jointOfFileLine(here.last!));
  final before = _kept(toOld, anchor);
  if (before.all) return under(shown.jointOfBaseLine(before.last!));
  if (!reached) return null;
  final last = here.last ?? here.above;
  return (
    line: last == null ? null : shown.jointOfFileLine(last),
    changed: true,
  );
}

/// Whether the lines [anchor] are all in the text [old] or [now], as they
/// were: [findLines] shows a comment on them then, whatever part it is of.
/// False where a text is gone.
bool areLinesThere(
  BlobLines anchor, {
  required String? old,
  required String? now,
  required MdDiff? toNow,
  required MdDiff? toOld,
}) =>
    anchor.blob == now ||
    anchor.blob == old ||
    toNow != null &&
        toOld != null &&
        (_kept(toNow, anchor).all || _kept(toOld, anchor).all);

/// What of the lines [of] the base of [diff] has in its file: whether all of
/// them, the last one there, and the last line there of those above them.
({bool all, int? last, int? above}) _kept(MdDiff diff, BlobLines of) {
  int? inFile(int number) {
    final joint = diff.jointOfBaseLine(number);
    if (joint == null || diff.kinds[joint] != MdChange.kept) return null;
    return diff.numbers[joint];
  }

  var all = true;
  int? last;
  for (var number = of.from; number <= of.to; number++) {
    final there = inFile(number);
    if (there == null) {
      all = false;
    } else {
      last = there;
    }
  }
  int? above;
  for (var number = of.from - 1; number > 0 && above == null; number--) {
    above = inFile(number);
  }
  return (all: all, last: last, above: above);
}

/// [findLines] by the words of the lines, where they are found once.
FoundPlace? _findWords(LinePlace place, MdDiff shown, {required bool reached}) {
  final words = place.anchorCode;
  int? once(MdChange without) {
    final joints = [
      for (var line = 0; line < shown.kinds.length; line++)
        if (shown.kinds[line] != without) line,
    ];
    int? found;
    for (var start = 0; start + words.length <= joints.length; start++) {
      var same = true;
      for (var i = 0; same && i < words.length; i++) {
        same = shown.lineOf(joints[start + i]) == words[i];
      }
      if (!same) continue;
      if (found != null) return null;
      found = joints[start + words.length - 1];
    }
    return found;
  }

  if (words.isNotEmpty) {
    final line = once(MdChange.removed) ?? once(MdChange.added);
    if (line != null) return (line: line, changed: false);
  }
  if (!reached) return null;
  final anchor = place.anchor!;
  final count = shown.kinds.where((kind) => kind != MdChange.removed).length;
  final number = anchor.to < count ? anchor.to : count;
  return (line: shown.jointOfFileLine(number), changed: true);
}

/// A file renamed between two boundaries next to each other, or since the
/// last one ([to] null).
typedef FileRename = ({int from, int? to, String was, String now});

/// The boundaries of a task's work in order, by when each was.
typedef ChangeBounds = List<({int id, DateTime at})>;

/// Where among [bounds] the place [place] was put in ends: at the boundary
/// with that number in the list, or after it by a half, when it was put on
/// what came after it and was not kept.
double _endOf(LinePlace place, ChangeBounds bounds) {
  if (place.to case final to?) {
    final at = bounds.indexWhere((bound) => bound.id == to);
    if (at >= 0) return at.toDouble();
  }
  final before = bounds.where((bound) => !bound.at.isAfter(place.at)).length;
  return before - 0.5;
}

/// Where among [bounds] the part shown ends: at the boundary [to], or now.
double _edgeOf(int? to, ChangeBounds bounds) {
  if (to == null) return bounds.length.toDouble();
  final at = bounds.indexWhere((bound) => bound.id == to);
  return at < 0 ? bounds.length.toDouble() : at.toDouble();
}

/// Whether a part of the work up to the boundary [to], null for now, ends no
/// earlier than the one [place] was put in.
bool placeReached(LinePlace place, ChangeBounds bounds, {required int? to}) =>
    _edgeOf(to, bounds) >= _endOf(place, bounds);

/// The [ChangedFile.key] the file of [place] has in a part of the work up to
/// the boundary [to], null for now: led by [renames] from where the comment
/// was put.
String fileOfPlace(
  LinePlace place,
  ChangeBounds bounds,
  List<FileRename> renames, {
  required int? to,
}) {
  if (place.file.startsWith('task:')) return place.file;
  final start = _endOf(place, bounds), end = _edgeOf(to, bounds);
  // Between which two places in the list each rename was.
  final steps =
      [
        for (final rename in renames)
          (
            rename: rename,
            first: _edgeOf(rename.from, bounds),
            last: _edgeOf(rename.to, bounds),
          ),
      ]..sort((a, b) {
        final byFirst = a.first.compareTo(b.first);
        return byFirst != 0 ? byFirst : a.rename.was.compareTo(b.rename.was);
      });
  var file = place.file;
  // One step takes a file once: of two that changed names, each goes on.
  double? taken;
  if (end >= start) {
    for (final step in steps) {
      // The one it was put in too: by its name then, the file was renamed
      // after that.
      if (step.last <= start || step.last > end || step.first == taken) {
        continue;
      }
      if (step.rename.was != file) continue;
      file = step.rename.now;
      taken = step.first;
    }
  } else {
    for (final step in steps.reversed) {
      if (step.first >= start || step.first < end || step.first == taken) {
        continue;
      }
      if (step.rename.now != file) continue;
      file = step.rename.was;
      taken = step.first;
    }
  }
  return file;
}
