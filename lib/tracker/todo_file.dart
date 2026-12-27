import 'dart:io';
import 'dart:isolate';

import '../shared/path_names.dart';

/// The file whose open tasks a new tracker of a project takes along
/// ([findTodoImport]): [file], or none; [missing] is the file the owner
/// chose in a build that kept tasks in files (0.5.0 and before), when it is
/// not there any more.
typedef TodoImport = ({String? file, String? missing});

/// Looks for the [TodoImport] of [project], by the files [chosen] in the
/// layout ([WindowLayout.todoFiles]).
typedef TodoImportFinder = Future<TodoImport> Function(
  String project,
  Map<String, String?> chosen,
);

/// [todoImportOf] on an isolate of its own: a project on a slow or network
/// disk holds up that isolate and not the window's.
Future<TodoImport> findTodoImport(
  String project,
  Map<String, String?> chosen,
) => Isolate.run(() => todoImportOf(project, chosen));

/// The [TodoImport] of [project], read from the disk here and now: the file
/// [chosen] for it, if it is there, else the first of [findTodoFiles]. A
/// null in [chosen] is the owner's «no tasks in this project», and brings
/// none.
TodoImport todoImportOf(String project, Map<String, String?> chosen) {
  final file = chosen[project];
  if (file == null && chosen.containsKey(project)) {
    return (file: null, missing: null);
  }
  if (file != null && FileSystemEntity.isFileSync(file)) {
    return (file: file, missing: null);
  }
  return (file: findTodoFiles(project).firstOrNull, missing: file);
}

/// The normalised names of task files, in the order they are offered.
const _names = ['todo', 'todos', 'todolist', 'tasks', 'task', 'backlog'];

const _extensions = {'', '.md', '.markdown', '.txt'};

/// Finds the task files that already lie in [project]: the files in its root
/// and in its first-level folders, whose names look like `TODO.md`,
/// `to-do.txt` or `Backlog`.
///
/// Folders whose name starts with a dot are skipped, and nothing deeper than
/// the first level is read. The root comes first, then the folders by
/// lower-cased name; inside one folder the files go by the position of their
/// name in the list of known names, then by lower-cased file name. Returns
/// absolute paths, and an empty list when the project cannot be read.
List<String> findTodoFiles(String project) {
  final folders = <String>[];
  try {
    for (final entity in Directory(project).listSync(followLinks: false)) {
      final name = pathBaseName(entity.path);
      if (name.startsWith('.')) continue;
      if (FileSystemEntity.isDirectorySync(entity.path)) {
        folders.add(entity.path);
      }
    }
  } on FileSystemException {
    return const [];
  }
  // The path itself last: two names that differ only in case would otherwise
  // come in the listing's order, and List.sort is not stable.
  folders.sort((a, b) {
    final byName = pathBaseName(a)
        .toLowerCase()
        .compareTo(pathBaseName(b).toLowerCase());
    return byName != 0 ? byName : a.compareTo(b);
  });
  return [
    ..._filesIn(project),
    for (final folder in folders) ..._filesIn(folder),
  ];
}

List<String> _filesIn(String folder) {
  final found = <(int, String, String)>[];
  try {
    for (final entity in Directory(folder).listSync(followLinks: false)) {
      final name = pathBaseName(entity.path);
      final dot = name.lastIndexOf('.');
      final stem = dot <= 0 ? name : name.substring(0, dot);
      final extension = dot <= 0 ? '' : name.substring(dot).toLowerCase();
      if (!_extensions.contains(extension)) continue;
      final rank = _names.indexOf(
        stem.toLowerCase().replaceAll(RegExp(r'[-_ ]'), ''),
      );
      if (rank < 0 || !FileSystemEntity.isFileSync(entity.path)) continue;
      found.add((rank, name.toLowerCase(), entity.path));
    }
  } on FileSystemException {
    return const [];
  }
  found.sort((a, b) {
    final byRank = a.$1.compareTo(b.$1);
    if (byRank != 0) return byRank;
    final byName = a.$2.compareTo(b.$2);
    return byName != 0 ? byName : a.$3.compareTo(b.$3);
  });
  return [for (final (_, _, path) in found) path];
}

/// A task of a Markdown list: a bullet, with a `[ ]` or `[x]` box or none.
/// A bullet without a box is an open task, the owner's word of 2026-11-13:
/// «воспринимать обычный список как пункты».
///
/// Its words are the first paragraph: the marker line and the lines that
/// continue it. A comment may follow after a blank line, in paragraphs.
final class TodoItem {
  const TodoItem({
    required this.line,
    required this.done,
    required this.text,
    required this.note,
  });

  /// The 0-based line of the marker.
  final int line;

  /// Whether the box is ticked, `x` or `X`.
  final bool done;

  /// The words of the item, without the marker and the box: the first line
  /// and the lines that continue it, trimmed, a space between.
  final String text;

  /// The comment: its paragraphs a line feed apart, the lines of each
  /// trimmed and a space apart; empty if there is none.
  final String note;
}

/// A Markdown `#` heading: its 0-based line, how many `#` open it, 1 to 6,
/// and its words.
typedef TodoHeading = ({int line, int level, String text});

/// A bullet, with a box after it or none: the box is `[ ]`, `[x]` or `[X]`
/// followed by a space or the end of the line, and anything else is words.
final _task = RegExp(
  r'^(\s*)([-*+]) (?:\[( |x|X)\](?: |$))?(.*)$',
  dotAll: true,
);
final _bullet = RegExp(r'^(\s*)([-*+]) ', dotAll: true);

/// Words that begin as a box of another kind, `[-]` or `[ ]x`: not a link
/// such as `[a](b)` or `[a][b]`.
final _otherBox = RegExp(r'^\[.\](?![(\[])', dotAll: true);
final _break = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');
final _heading = RegExp(r'^(#{1,6}) +(.*?)\s*$', dotAll: true);
final _fence = RegExp(r'^\s*(`{3,}|~{3,})');

/// The lines of [text]. A `\r` before the line feed stays at the end of its
/// line; the parsers below ignore it.
List<String> _lines(String text) => text.split('\n');

/// For each of [lines], the last line of the fenced code block it is a fence
/// line of or stands in, or -1 outside such blocks.
///
/// As CommonMark has it, a fence is indented at most three columns past the
/// words of the list item it stands in, or past the edge outside items:
/// deeper, it is a line of indented code. A backtick fence opens only if no
/// backtick follows it on its line, and a closing fence has nothing after it.
///
/// A block inside a list item ends with the item, at the line before the
/// first non-blank one indented no deeper than its marker, if it is not
/// closed before. An unclosed block ends at its last non-blank line.
List<int> _fences(List<String> lines) {
  final ends = List.filled(lines.length, -1);
  var start = 0;
  while (start < lines.length) {
    final body = _body(lines[start]);
    final open = _fence.firstMatch(body)?.group(1);
    if (open == null) {
      start++;
      continue;
    }
    final within = _container(lines, ends, start);
    // The words of a `- ` item start two columns past its marker.
    final most = (within < 0 ? 0 : within + 2) + 3;
    if (_columns(body) > most ||
        (open[0] == '`' &&
            body.substring(body.indexOf(open) + open.length).contains('`'))) {
      start++;
      continue;
    }
    var end = lines.length - 1;
    var closed = false;
    for (var at = start + 1; at < lines.length; at++) {
      final body = _body(lines[at]);
      if (within >= 0 && body.trim().isNotEmpty && _columns(body) <= within) {
        end = at - 1;
        break;
      }
      final fence = _fence.firstMatch(lines[at])?.group(1);
      if (fence != null &&
          fence[0] == open[0] &&
          fence.length >= open.length &&
          lines[at].trim() == fence &&
          _columns(body) <= most) {
        end = at;
        closed = true;
        break;
      }
    }
    while (!closed && end > start && _body(lines[end]).trim().isEmpty) {
      end--;
    }
    ends.fillRange(start, end + 1, end);
    start = end + 1;
  }
  return ends;
}

/// The column of the marker of the list item that the line [at] of [lines]
/// stands in, or -1 if it stands in none; [ends] are the fenced blocks
/// before it, as [_fences] has them.
int _container(List<String> lines, List<int> ends, int at) {
  // Only a line indented less than every non-blank line after it can be
  // the marker; the lines of a fenced block count by its opening line.
  var limit = _columns(_body(lines[at]));
  for (var line = at - 1; line >= 0 && limit > 0; line--) {
    final body = _body(lines[line]);
    if (body.trim().isEmpty) continue;
    if (ends[line] >= 0 && line > 0 && ends[line - 1] == ends[line]) continue;
    final column = _columns(body);
    if (column >= limit) continue;
    if (ends[line] < 0 && _bullet.hasMatch(body)) return column;
    limit = column;
  }
  return -1;
}

/// The task [body], a line outside fenced blocks, opens, or null: a bullet
/// with a box, or one without a box that has words, is not a rule and does
/// not begin with a box of another kind ([_otherBox]).
RegExpMatch? _taskOf(String body) {
  final match = _task.firstMatch(body);
  if (match == null || match.group(3) != null) return match;
  final words = match.group(4)!;
  if (words.trim().isEmpty ||
      _break.hasMatch(body) ||
      _otherBox.hasMatch(words)) {
    return null;
  }
  return match;
}

/// The tasks of [text], in order.
///
/// A task is a bullet, `-`, `*` or `+` and a space, with a box or none. A
/// box is `[ ]`, `[x]` or `[X]` followed by a space or the end of the line;
/// a bullet without one is open, and it needs words, so that a rule such as
/// `- - -` is none, nor is one that begins with a box of another kind, such
/// as `[-]`. The words of an item are its first paragraph: the marker line and
/// the non-blank lines after it, indented deeper than its marker, that open
/// no block of their own ([_opensBlock]) and are not fenced. What follows
/// them indented deeper than the marker, other than list items, is its
/// comment: paragraphs after blank lines, but also any other block, a fenced
/// one whole. Blank lines belong to the item only if a line of the comment
/// follows them. A `\r` at the end of a line belongs to the line end, not to
/// the text.
List<TodoItem> todoItems(String text) {
  final lines = _lines(text);
  final fences = _fences(lines);
  final items = <TodoItem>[];
  for (var i = 0; i < lines.length; i++) {
    final match = fences[i] >= 0 ? null : _taskOf(_body(lines[i]));
    if (match == null) continue;
    final column = _columns(match.group(1)!);
    bool deeper(int at) =>
        at < lines.length && fences[at] < 0 && _continues(lines[at], column);
    final first = (match.group(4) ?? '').trim();
    final words = [if (first.isNotEmpty) first];
    var wordsEnd = i;
    while (deeper(wordsEnd + 1) &&
        !_opensBlock(_body(lines[wordsEnd + 1]), column)) {
      wordsEnd++;
      words.add(_body(lines[wordsEnd]).trim());
    }
    var last = wordsEnd;
    while (true) {
      var at = last + 1;
      while (at < lines.length &&
          fences[at] < 0 &&
          _body(lines[at]).trim().isEmpty) {
        at++;
      }
      if (at < lines.length && fences[at] >= 0) {
        // A fenced block opened deeper than the marker, whole.
        if (fences[at - 1] == fences[at] ||
            _columns(_body(lines[at])) <= column) {
          break;
        }
        last = fences[at];
      } else if (deeper(at)) {
        last = at;
      } else {
        break;
      }
    }
    final paragraphs = <String>[];
    var paragraph = <String>[];
    for (var at = wordsEnd + 1; at <= last + 1; at++) {
      final line = at <= last ? _body(lines[at]).trim() : '';
      if (line.isNotEmpty) {
        paragraph.add(paragraph.isEmpty ? _unescape(line) : line);
      } else if (paragraph.isNotEmpty) {
        paragraphs.add(paragraph.join(' '));
        paragraph = [];
      }
    }
    items.add(
      TodoItem(
        line: i,
        done: match.group(3) != null && match.group(3) != ' ',
        text: words.join(' '),
        note: paragraphs.join('\n'),
      ),
    );
  }
  return items;
}

String _body(String line) =>
    line.endsWith('\r') ? line.substring(0, line.length - 1) : line;

/// The columns the indent of [body] takes, a tab reaching the next multiple
/// of four.
int _columns(String body) {
  var columns = 0;
  for (final unit in body.codeUnits) {
    if (unit == 0x09) {
      columns = columns ~/ 4 * 4 + 4;
    } else if (unit == 0x20) {
      columns++;
    } else {
      break;
    }
  }
  return columns;
}

/// Whether [line] is not blank, not a list item, and indented deeper than a
/// marker at [column].
bool _continues(String line, int column) {
  final body = _body(line);
  if (body.trim().isEmpty || _bullet.hasMatch(body)) return false;
  return _columns(body) > column;
}

/// The start of a line, after its indent, that opens a block other than a
/// list item or a fence: an ordered list, a quote, a table row, a heading,
/// a setext underline or HTML.
final _block = RegExp(
  r'^(?:\d{1,9}[.)](?:\s|$)|>|\||#{1,6}(?:\s|$)|=+\s*$|-+\s*$|<[A-Za-z/!?])',
);

/// Whether [body], a line under a marker at [column], opens a block of its
/// own rather than going on with a paragraph: one of [_block], a rule, or
/// code indented four columns deeper than the words.
bool _opensBlock(String body, int column) =>
    _columns(body) >= column + 6 ||
    _block.hasMatch(body.trimLeft()) ||
    _break.hasMatch(body);

/// The breaks between words, which a no-break space is not.
final _space = RegExp(r'[ \t\r\n]+');

/// A word that would make a line it begins a list item, a heading, a quote,
/// a table row, a rule or a setext underline, HTML or a fence, and so not a
/// line of the paragraph any more.
final _opener = RegExp(
  r'^(?:[-*+]|-+|=+|\*+|_+|#{1,6}|\d{1,9}[.)]|[>|].*|<[A-Za-z/!?].*'
  r'|`{3,}.*|~{3,}.*)$',
);

final _ordered = RegExp(r'^\d{1,9}[.)]$');

/// An ordered marker with any backslashes before its `.` or `)`.
final _orderedEscaped = RegExp(r'^(\d{1,9})(\\*)[.)]$');

/// [word] without the backslashes before it.
String _bare(String word) => word.replaceFirst(RegExp(r'^\\+'), '');

/// [line], the first of a paragraph of a comment, trimmed, without the one
/// `\` a build before task 584 put before a word that would open a block
/// ([_opener]). Any other `\` stays.
String _unescape(String line) {
  final word = line.split(_space).first;
  final ordered = _orderedEscaped.firstMatch(word);
  if (ordered != null) {
    if (ordered.group(2)!.isEmpty) return line;
    final at = ordered.group(1)!.length;
    return '${line.substring(0, at)}${line.substring(at + 1)}';
  }
  final bare = _bare(word);
  if (bare.length < word.length &&
      _opener.hasMatch(bare) &&
      !_ordered.hasMatch(bare)) {
    return line.substring(1);
  }
  return line;
}

/// The `#` headings of [text], in order.
List<TodoHeading> todoHeadings(String text) {
  final lines = _lines(text);
  final fences = _fences(lines);
  return [
    for (var i = 0; i < lines.length; i++)
      if (fences[i] < 0)
        if (_heading.firstMatch(_body(lines[i])) case final match?)
          (line: i, level: match.group(1)!.length, text: match.group(2)!),
  ];
}

/// The first heading of [text] if it names the file: the only one of the
/// first level, on the first line that is not blank. Null otherwise.
TodoHeading? todoTitleHeading(String text) {
  final first = _lines(text)
      .indexWhere((line) => _body(line).trim().isNotEmpty);
  final ones = todoHeadings(text).where((heading) => heading.level == 1);
  return ones.length == 1 && ones.single.line == first ? ones.single : null;
}
