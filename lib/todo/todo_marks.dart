import '../window/window_layout.dart';
import 'todo_merge.dart';
import 'todo_text.dart';

/// [kept] placed in [text], the text of its file now.
///
/// A mark goes where its task's line went from the text it was placed in
/// ([todoLineAfter]), with the words the task has there: the lines above
/// it come or gone, its words rewritten, in the rows or outside, while a
/// view of the file was open or not. Two tasks of the same words keep a
/// mark each, at their lines.
///
/// A task with other words at the line is its task rewritten only if,
/// of the tasks the text held, its own words are the nearest to the words
/// there now ([_likeness]), and alike at least by [_rewriteLikeness]. A run
/// of lines replaced together starts at the line, and a task deleted beside
/// a neighbour edited is such a run: the mark went to the neighbour and
/// took its words, and an undo that brought the task back left it there
/// (the owner, 2026-11-06: «я удалил задачу выделения цветов - цвет и
/// значок агента перешёл на ряд ниже. после отмены не вернулся»). A task
/// written since the text the marks were placed in is no task it held, and
/// is nearest to none: the likeness asked keeps the mark off it, the case
/// of 2026-11-09, a task deleted with tasks written below it while no view
/// of the file was open.
///
/// A mark whose line went with no task in its place, or which never had
/// one, goes to the first task of its words that no other mark is at: a
/// task cut and put back elsewhere, or a mark kept by its words alone by a
/// build before. With none, it waits with no line for the next send to drop
/// it.
TodoMarks followTodoMarks(TodoMarks kept, String text) {
  final seen = kept.text;
  if (seen == text && kept.marks.every((mark) => mark.line != null)) {
    return kept;
  }
  final tasks = {for (final item in todoItems(text)) item.line: item};
  final before = seen == null
      ? const <String>[]
      : [for (final item in todoItems(seen)) item.text];
  final taken = <int>{};
  final placed = List<TodoSent?>.filled(kept.marks.length, null);
  for (final (index, mark) in kept.marks.indexed) {
    final line = mark.line;
    if (line == null || seen == null) continue;
    final now = todoLineAfter(seen, text, line);
    final task = now == null ? null : tasks[now];
    if (task == null) continue;
    if (task.text != mark.words && !_nearest(mark.words, task.text, before)) {
      continue;
    }
    if (!taken.add(task.line)) continue;
    placed[index] = mark.placed(words: task.text, line: task.line);
  }
  for (final (index, mark) in kept.marks.indexed) {
    if (placed[index] != null) continue;
    int? line;
    for (final task in tasks.values) {
      if (task.text == mark.words && taken.add(task.line)) {
        line = task.line;
        break;
      }
    }
    placed[index] = mark.placed(words: mark.words, line: line);
  }
  return TodoMarks(text: text, marks: [for (final mark in placed) mark!]);
}

/// How alike a task's words rewritten are to its words at least, by
/// characters ([_likeness]) or by words ([_wordsKept]). Two tasks of the
/// owner's file of 2026-11-09, unlike in all but their language, were alike
/// by 0.19 to 0.37 in characters and kept a word in ten at most; words
/// mended keep more than half their characters, and words added to keep all
/// the words they had.
const _rewriteLikeness = 0.5;

/// Whether [words] are, of the words of every task in [before], the nearest
/// to [now], none strictly nearer, and are [now] rewritten at all: alike by
/// [_rewriteLikeness] in characters or in words.
bool _nearest(String words, String now, List<String> before) {
  final own = _likeness(words, now);
  if (own < _rewriteLikeness && _wordsKept(words, now) < _rewriteLikeness) {
    return false;
  }
  return !before.any((other) => _likeness(other, now) > own);
}

/// How much alike two words are, from 0 to 1: the characters they share in
/// order, twice over, against both lengths.
double _likeness(String a, String b) {
  if (a.isEmpty && b.isEmpty) return 1;
  return 2 * _common(a.codeUnits, b.codeUnits) / (a.length + b.length);
}

/// The share, from 0 to 1, of the words of the shorter of [a] and [b]
/// that the other has in the same order, case aside: a task added to keeps
/// all of its own.
double _wordsKept(String a, String b) {
  final first = _words(a);
  final second = _words(b);
  final fewer = first.length < second.length ? first.length : second.length;
  if (fewer == 0) return 0;
  return _common(first, second) / fewer;
}

List<String> _words(String text) => [
  for (final match in _word.allMatches(text.toLowerCase())) match[0]!,
];

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// How many items [a] and [b] share in order: their longest common
/// subsequence.
int _common<T>(List<T> a, List<T> b) {
  final row = List<int>.filled(b.length + 1, 0);
  for (var i = 0; i < a.length; i++) {
    var diagonal = 0;
    for (var j = 0; j < b.length; j++) {
      final above = row[j + 1];
      row[j + 1] = a[i] == b[j]
          ? diagonal + 1
          : (row[j] > above ? row[j] : above);
      diagonal = above;
    }
  }
  return row[b.length];
}
