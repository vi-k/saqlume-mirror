import 'dart:math';
import 'dart:typed_data';

/// The most cells of the table of one side's changes: 16 MB. Past it the
/// lines between the ends both texts share are one change, which merges more
/// coarsely — a change of the other side among them is a conflict — but
/// loses nothing, and does not take the memory of a pasted book.
const _mostCells = 1 << 22;

/// A run of lines that one side changed: the lines `start` to `end` of the
/// base, end exclusive, became [lines]. An insertion has `start == end`.
typedef _Change = ({int start, int end, List<String> lines, bool mine});

/// Merges two edits of a task file that both started from [base]: [mine]
/// and [theirs], line by line.
///
/// Each side's changes are the runs of lines it replaced, deleted or inserted
/// against [base], found through the longest common subsequence of lines.
/// A change only one side made is taken as it is. Changes of the two sides
/// that overlap or touch — on the same lines, at the same place or on directly
/// neighbouring lines — are taken only if they come to the same text;
/// otherwise the edits conflict and the result is null.
///
/// A line is what stands between line feeds: the last line of a text without
/// a final feed is a line like the others, and the final feed is an empty line
/// after the last one. A `\r` before a feed stays part of its line.
String? mergeTodo({
  required String base,
  required String mine,
  required String theirs,
}) => _merge(base, mine, theirs, null);

/// [mergeTodo] that keeps both sides where they conflict, so that nothing
/// is lost when the file has to be written before the owner chooses.
///
/// Each conflicting run stands between git-style markers:
///
/// ```text
/// <<<<<<< mineLabel
/// mine's lines
/// =======
/// theirs' lines
/// >>>>>>> theirsLabel
/// ```
///
/// The lines that merged cleanly stay plain around them. The markers end in
/// `\n`; a file written in CRLF gets `\r\n` from its shape, like every line.
String markTodoConflicts({
  required String base,
  required String mine,
  required String theirs,
  required String mineLabel,
  required String theirsLabel,
}) => _merge(base, mine, theirs, (ours, others, atEnd) {
  // A run that reaches the end of the text ends in the empty line after its
  // last line feed, if it has one; the closing marker takes that feed.
  var feed = false;
  List<String> body(List<String> side) {
    if (!atEnd || side.isEmpty || side.last.isNotEmpty) return side;
    feed = true;
    return side.sublist(0, side.length - 1);
  }

  return [
    '<<<<<<< $mineLabel',
    ...body(ours),
    '=======',
    ...body(others),
    '>>>>>>> $theirsLabel',
    if (feed) '',
  ];
})!;

/// The lines a conflicting run is written as: [ours] and [others] are the
/// run of the base with each side's changes made, and [atEnd] tells whether
/// the run reaches the end of the text.
typedef _Marks = List<String> Function(
  List<String> ours,
  List<String> others,
  bool atEnd,
);

/// The merge of [mergeTodo]. A conflict makes it null, unless [marks] says
/// how to write both sides of it.
String? _merge(String base, String mine, String theirs, _Marks? marks) {
  if (mine == theirs || theirs == base) return mine;
  if (mine == base) return theirs;
  final old = base.split('\n');
  final changes = [
    ..._changes(old, mine.split('\n'), mine: true),
    ..._changes(old, theirs.split('\n'), mine: false),
  ]..sort(_order);
  final merged = <String>[];
  var at = 0;
  var next = 0;
  while (next < changes.length) {
    final group = [changes[next++]];
    final start = group.first.start;
    var end = group.first.end;
    // One side's own changes never touch: a common line stands between them.
    while (next < changes.length && changes[next].start <= end) {
      end = max(end, changes[next].end);
      group.add(changes[next++]);
    }
    final ours = _apply(old, start, end, group.where((c) => c.mine));
    final others = _apply(old, start, end, group.where((c) => !c.mine));
    final byMine = group.any((c) => c.mine);
    final byTheirs = group.any((c) => !c.mine);
    merged.addAll(old.sublist(at, start));
    if (byMine && byTheirs && !_same(ours, others)) {
      if (marks == null) return null;
      merged.addAll(marks(ours, others, end == old.length));
    } else {
      merged.addAll(byTheirs ? others : ours);
    }
    at = end;
  }
  merged.addAll(old.sublist(at));
  return merged.join('\n');
}

/// Where [line] of [before] stands in [after], lines counted from 0 between
/// line feeds as [mergeTodo] counts them: the same line moved by what was
/// put in or taken out above it, or, where a run of lines starting at it was
/// replaced, the start of what replaced it. Null once it went with no line in
/// its place, or is past the end.
int? todoLineAfter(String before, String after, int line) {
  final old = before.split('\n');
  if (line < 0 || line >= old.length) return null;
  if (before == after) return line;
  var by = 0;
  for (final change in _changes(old, after.split('\n'), mine: true)) {
    if (line < change.start) break;
    if (line < change.end) {
      return line == change.start && change.lines.isNotEmpty
          ? change.start + by
          : null;
    }
    by += change.lines.length - (change.end - change.start);
  }
  return line + by;
}

int _order(_Change a, _Change b) {
  if (a.start != b.start) return a.start - b.start;
  if (a.end != b.end) return a.end - b.end;
  return a.mine == b.mine ? 0 : (a.mine ? -1 : 1);
}

/// The changes that turn [old] into [now], in order.
List<_Change> _changes(
  List<String> old,
  List<String> now, {
  required bool mine,
}) {
  // The lines both ends share need no table.
  var lo = 0;
  while (lo < old.length && lo < now.length && old[lo] == now[lo]) {
    lo++;
  }
  var oldEnd = old.length;
  var nowEnd = now.length;
  while (oldEnd > lo && nowEnd > lo && old[oldEnd - 1] == now[nowEnd - 1]) {
    oldEnd--;
    nowEnd--;
  }
  final rows = oldEnd - lo;
  final columns = nowEnd - lo;
  if (rows * columns > _mostCells) {
    return [
      (start: lo, end: oldEnd, lines: now.sublist(lo, nowEnd), mine: mine),
    ];
  }
  final width = columns + 1;
  // `common[i * width + j]` is the length of the longest common subsequence
  // of the old lines from `lo + i` and the new ones from `lo + j`.
  final common = Uint32List((rows + 1) * width);
  for (var i = rows - 1; i >= 0; i--) {
    for (var j = columns - 1; j >= 0; j--) {
      common[i * width + j] = old[lo + i] == now[lo + j]
          ? common[(i + 1) * width + j + 1] + 1
          : max(common[(i + 1) * width + j], common[i * width + j + 1]);
    }
  }
  final changes = <_Change>[];
  var i = 0;
  var j = 0;
  var fromI = 0;
  var fromJ = 0;
  void close() {
    if (fromI < i || fromJ < j) {
      changes.add((
        start: lo + fromI,
        end: lo + i,
        lines: now.sublist(lo + fromJ, lo + j),
        mine: mine,
      ));
    }
  }

  while (i < rows || j < columns) {
    if (i < rows && j < columns && old[lo + i] == now[lo + j]) {
      close();
      i++;
      j++;
      fromI = i;
      fromJ = j;
    } else if (j == columns ||
        (i < rows &&
            common[(i + 1) * width + j] >= common[i * width + j + 1])) {
      i++;
    } else {
      j++;
    }
  }
  close();
  return changes;
}

/// The base lines from [start] to [end] with one side's [changes] made.
List<String> _apply(
  List<String> old,
  int start,
  int end,
  Iterable<_Change> changes,
) {
  final result = <String>[];
  var at = start;
  for (final change in changes) {
    result
      ..addAll(old.sublist(at, change.start))
      ..addAll(change.lines);
    at = change.end;
  }
  return result..addAll(old.sublist(at, end));
}

bool _same(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
