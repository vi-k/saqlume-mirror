import 'dart:convert';

/// How many columns, in code points, the lines written for tasks take at
/// most, their indent and marker included.
const todoWidth = 80;

/// A task of a Markdown list: a bullet, with a `[ ]` or `[x]` box or none.
/// A bullet without a box is an open task, the owner's word of 2026-11-13:
/// «воспринимать обычный список как пункты».
///
/// Its words are the first paragraph: the marker line and the lines that
/// continue it. A comment may follow after a blank line, in paragraphs.
final class TodoItem {
  const TodoItem({
    required this.line,
    required this.wordsEnd,
    required this.lastLine,
    required this.indent,
    required this.done,
    required this.boxed,
    required this.box,
    required this.text,
    required this.note,
    required this.noteFixed,
  });

  /// The 0-based line of the marker.
  final int line;

  /// The 0-based last line of the words: the marker line itself, or the last
  /// of the indented lines that continue it.
  final int wordsEnd;

  /// The 0-based last line of the item: the last line of the comment, or
  /// [wordsEnd] if there is none.
  final int lastLine;

  /// How many whitespace characters stand before the marker.
  final int indent;

  /// Whether the box is ticked, `x` or `X`.
  final bool done;

  /// Whether the marker has a box after it, `[ ]` or a ticked one.
  final bool boxed;

  /// The offset in the whole text of the `[` of the box, or of where one
  /// would stand: two characters past the indent, after the marker and its
  /// space.
  final int box;

  /// The words of the item, without the marker and the box: the first line
  /// and the lines that continue it, trimmed, a space between.
  final String text;

  /// The comment: its paragraphs a line feed apart, the lines of each
  /// trimmed and a space apart; empty if there is none.
  final String note;

  /// Whether a line of the comment is indented otherwise than two spaces
  /// deeper than the marker, so that it may be code and is not edited.
  final bool noteFixed;
}

/// A Markdown `#` heading, and the section it opens.
final class TodoHeading {
  const TodoHeading({
    required this.line,
    required this.level,
    required this.text,
    required this.end,
  });

  /// The 0-based line of the heading.
  final int line;

  /// How many `#` open the heading, 1 to 6.
  final int level;

  final String text;

  /// The 0-based line after the last of its section, as Markdown has it:
  /// that of the next heading of its level or higher, or the number of
  /// lines of the text. The headings of a lower level before it stand in
  /// the section.
  final int end;
}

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
final _todoTxt = RegExp(r'^(x \d{4}-\d\d-\d\d |\([A-Z]\) )');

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

/// Which of [lines] are fence lines or stand between fences of a fenced code
/// block, where nothing is a task or a heading.
List<bool> _fenced(List<String> lines) => [
  for (final end in _fences(lines)) end >= 0,
];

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
  var offset = 0;
  for (var i = 0; i < lines.length; i++) {
    final match = fences[i] >= 0 ? null : _taskOf(_body(lines[i]));
    if (match != null) {
      final indent = match.group(1)!.length;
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
      var fixed = false;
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
          fixed = true;
          last = fences[at];
        } else if (deeper(at)) {
          final body = _body(lines[at]);
          if (_columns(body) != column + 2 ||
              _opensBlock(body, column) ||
              (_hardBreak(body) && deeper(at + 1))) {
            fixed = true;
          }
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
          wordsEnd: wordsEnd,
          lastLine: last,
          indent: indent,
          done: match.group(3) != null && match.group(3) != ' ',
          boxed: match.group(3) != null,
          box: offset + indent + 2,
          text: words.join(' '),
          note: paragraphs.join('\n'),
          noteFixed: fixed,
        ),
      );
    }
    offset += lines[i].length + 1;
  }
  return items;
}

String _body(String line) =>
    line.endsWith('\r') ? line.substring(0, line.length - 1) : line;

/// The `\r` at the end of [line], if it has one.
String _cr(String line) => line.endsWith('\r') ? '\r' : '';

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

/// Whether [body] ends in a Markdown hard line break: two spaces or a `\`.
bool _hardBreak(String body) => body.endsWith('  ') || body.endsWith(r'\');

/// Whether the words of [item] are left as they are when the file is
/// filled: a line of them breaks hard before the next, holds a lone `\r`,
/// or goes on from the marker line after a tab, which spaces would not
/// keep.
bool _keepsWords(List<String> lines, TodoItem item) {
  for (var at = item.line; at <= item.wordsEnd; at++) {
    final body = _body(lines[at]);
    if (body.contains('\r') ||
        (at < item.wordsEnd && _hardBreak(body)) ||
        (at > item.line && _tabbed.hasMatch(body))) {
      return true;
    }
  }
  return false;
}

final _tabbed = RegExp(r'^[ ]*\t');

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

/// [paragraph], trimmed, with a `\` before its first word if that word,
/// backslashes before it aside, would open a block ([_opener]): before the
/// `.` or `)` of an ordered marker, before the word otherwise, as Markdown
/// escapes them. A backslash that stands there already is doubled, so that
/// [_unescape] takes away only the one written here.
String _escape(String paragraph) {
  final word = paragraph.split(_space).first;
  final ordered = _orderedEscaped.firstMatch(word);
  if (ordered != null) {
    final at = ordered.group(1)!.length;
    return '${paragraph.substring(0, at)}\\${paragraph.substring(at)}';
  }
  final bare = _bare(word);
  if (_opener.hasMatch(bare) && !_ordered.hasMatch(bare)) {
    return '\\$paragraph';
  }
  return paragraph;
}

/// [line], the first of a paragraph of a comment, trimmed, without the one
/// `\` that [_escape] writes. Any other `\` stays.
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

/// [words] filled into lines of at most [width] code points, without line
/// breaks: the first begins with [head], the others with [indent].
///
/// The words are those between spaces, tabs and line breaks, and each line
/// takes as many as fit. A word wider than a line stands on a line of its
/// own. A word that would open a block ([_opener]), or one after a word
/// ending in `\`, which would break the line hard, stays on the line before,
/// however long that gets.
List<String> wrapTodo(
  String head,
  String indent,
  String words, {
  int width = todoWidth,
}) {
  final lines = <String>[];
  var line = head;
  var columns = head.runes.length;
  String? before;
  for (final word in words.split(_space)) {
    if (word.isEmpty) continue;
    final size = word.runes.length;
    if (before == null) {
      line += word;
      columns += size;
    } else if (columns + 1 + size <= width ||
        _opener.hasMatch(word) ||
        before.endsWith(r'\')) {
      line += ' $word';
      columns += 1 + size;
    } else {
      lines.add(line);
      line = '$indent$word';
      columns = indent.runes.length + size;
    }
    before = word;
  }
  return lines..add(line);
}

/// [lines] with those from [start] up to [end] replaced by [bodies], each
/// ending in [cr], the `\r` of a line break written anew.
///
/// A single line in place of others keeps the end of the first of them, as
/// the marker line does. Otherwise the break after the last is the one the
/// replaced lines had. At the end of the text there is none, and lines
/// removed from there take the break that led to them along.
void _splice(
  List<String> lines,
  int start,
  int end,
  List<String> bodies,
  String cr,
) {
  final atEnd = end == lines.length;
  final added = [for (final body in bodies) '$body$cr'];
  if (added.isNotEmpty && end > start && (added.length > 1 || atEnd)) {
    added.last = '${bodies.last}${_cr(lines[end - 1])}';
  } else if (added.isNotEmpty && atEnd) {
    added.last = bodies.last;
  }
  if (atEnd && start > 0) {
    final before = lines[start - 1];
    if (added.isEmpty && end > start) {
      lines[start - 1] = _body(before);
    } else if (added.isNotEmpty && end == start && !before.endsWith('\r')) {
      lines[start - 1] = '$before$cr';
    }
  }
  lines.replaceRange(start, end, added);
}

/// [lines] with the words of [item] made [words], filled to [todoWidth].
void _putWords(List<String> lines, TodoItem item, String words) {
  final marker = lines[item.line];
  // The marker, and a space and the three characters of the box, if any.
  final head = '${marker.substring(0, item.indent + (item.boxed ? 5 : 1))} ';
  final indent = '${marker.substring(0, item.indent)}  ';
  final filled = wrapTodo(head, indent, words);
  _splice(lines, item.line, item.wordsEnd + 1, filled, _cr(marker));
}

/// [lines] with the comment of [item] made [note]: a blank line, then each
/// of its non-blank paragraphs filled to [todoWidth], a blank line between.
/// A first word that would open a block is escaped ([_escape]).
void _putNote(List<String> lines, TodoItem item, String note) {
  final marker = lines[item.line];
  final indent = '${marker.substring(0, item.indent)}  ';
  final bodies = [
    for (final paragraph in note.split('\n'))
      if (paragraph.trim().isNotEmpty) ...[
        '',
        ...wrapTodo(indent, indent, _escape(paragraph.trim())),
      ],
  ];
  _splice(lines, item.wordsEnd + 1, item.lastLine + 1, bodies, _cr(marker));
}

/// The `#` headings of [text], in order.
List<TodoHeading> todoHeadings(String text) {
  final lines = _lines(text);
  final fenced = _fenced(lines);
  final found = [
    for (var i = 0; i < lines.length; i++)
      if (!fenced[i])
        if (_heading.firstMatch(_body(lines[i])) case final match?)
          (line: i, level: match.group(1)!.length, text: match.group(2)!),
  ];
  return [
    for (final (at, heading) in found.indexed)
      TodoHeading(
        line: heading.line,
        level: heading.level,
        text: heading.text,
        end:
            found
                .skip(at + 1)
                .where((next) => next.level <= heading.level)
                .firstOrNull
                ?.line ??
            lines.length,
      ),
  ];
}

/// The heading of [text] that [built] was read as, from an older text: at
/// the same line, of the same level and with the same words, or null.
TodoHeading? todoHeadingAgain(String text, TodoHeading built) {
  for (final heading in todoHeadings(text)) {
    if (heading.line == built.line) {
      return heading.level == built.level && heading.text == built.text
          ? heading
          : null;
    }
  }
  return null;
}

/// The line after the section of [heading] itself, among [headings] of the
/// text: that of the next heading of any level, or its [TodoHeading.end].
int _ownEnd(List<TodoHeading> headings, TodoHeading heading) =>
    headings.where((next) => next.line > heading.line).firstOrNull?.line ??
    heading.end;

/// [words] on one line, a space between them.
String _oneLine(String words) => words.trim().split(_space).join(' ');

/// [text] given a line feed at its end if it has none, the `\r` too if a
/// line of it ends with one, as [lines]: the last of them is then always
/// the empty one after the last line feed, and the others all move alike.
/// The [tail] added is cut off again by [_withoutTail].
({List<String> lines, String tail}) _withTail(String text) {
  final tail = text.endsWith('\n')
      ? ''
      : text.contains('\r\n')
      ? '\r\n'
      : '\n';
  return (lines: _lines('$text$tail'), tail: tail);
}

String _withoutTail(List<String> lines, String tail) {
  final joined = lines.join('\n');
  return joined.substring(0, joined.length - tail.length);
}

/// The line after the last that is not blank among [lines] from [start] up
/// to [end], or [start] if all are blank.
int _afterLastWords(List<String> lines, int start, int end) {
  for (var at = end - 1; at >= start; at--) {
    if (_body(lines[at]).trim().isNotEmpty) return at + 1;
  }
  return start;
}

bool _isHeading(String line) => _heading.hasMatch(_body(line));

bool _isBlank(String line) => _body(line).trim().isEmpty;

/// [at] among [lines], where a task is to be put, or the line after it with
/// a blank line put at [at] first if [at] is right under a heading: a task
/// stands a blank line apart from the heading over it, the owner's word of
/// 2026-10-31 «в самом файле сделай строку отступа между разделом
/// и пунктами».
int _apartFromHeading(List<String> lines, int at) {
  if (at == 0 || !_isHeading(lines[at - 1])) return at;
  lines.insert(at, _cr(lines[at - 1]));
  return at + 1;
}

/// Whether the blank line under a heading went from [lines] with the task
/// that stood after it up to [at], taken away: the line at [at] is blank
/// too, or there is none. The blank line was then the one
/// [_apartFromHeading] puts, and staying it would make two.
bool _closeGap(List<String> lines, int at) {
  if (at < 2 ||
      at > lines.length ||
      !_isBlank(lines[at - 1]) ||
      !_isHeading(lines[at - 2]) ||
      (at < lines.length && !_isBlank(lines[at]))) {
    return false;
  }
  lines.removeAt(at - 1);
  return true;
}

/// [text] with the words of [heading] made [words], found again by its line
/// and its words as they were read; its `#` stay as they were. Line breaks
/// inside [words] become spaces, and no words take the heading away
/// ([removeHeading]). If the text no longer has the heading, it comes back
/// unchanged.
String renameHeading(String text, TodoHeading heading, String words) {
  final found = todoHeadingAgain(text, heading);
  if (found == null) return text;
  final one = _oneLine(words);
  if (one.isEmpty) return removeHeading(text, found);
  final lines = _lines(text);
  final line = lines[found.line];
  lines[found.line] = '${'#' * found.level} $one${_cr(line)}';
  return lines.join('\n');
}

/// [text] without the line of [heading], found again by its line and its
/// words as they were read: what stood in its section stays, in the section
/// above. A blank line under it goes too where a blank line, or the start of
/// the text, stands over it. If the text no longer has the heading, it
/// comes back unchanged.
String removeHeading(String text, TodoHeading heading) {
  final found = todoHeadingAgain(text, heading);
  if (found == null) return text;
  final (:lines, :tail) = _withTail(text);
  final at = found.line;
  final blankUnder =
      at + 1 < lines.length - 1 && _body(lines[at + 1]).trim().isEmpty;
  final blankOver = at == 0 || _body(lines[at - 1]).trim().isEmpty;
  lines.removeRange(at, blankUnder && blankOver ? at + 2 : at + 1);
  return _withoutTail(lines, tail);
}

/// [text] without the section of [heading], found again by its line and its
/// words as they were read: the heading, what stands under it and the
/// sections under it, up to the next heading of its level or a higher one,
/// the blank lines before that heading with it, unless no blank line stands
/// over the section: then they stay, and the next heading stays apart from
/// what is over it. A section that ended the text takes the blank lines over
/// it too, and the text then ends as it ended before. If the text no longer has the heading, it comes back
/// unchanged. The owner's word of 2026-11-01: «нужен выбор: удалить только
/// заголовок раздела или весь раздел с задачами» — the heading alone goes
/// by [removeHeading].
String removeSection(String text, TodoHeading heading) {
  final found = todoHeadingAgain(text, heading);
  if (found == null) return text;
  final (:lines, :tail) = _withTail(text);
  // The empty line after the last line feed stays last.
  final last = lines.length - 1;
  final end = found.end < last ? found.end : last;
  var start = found.line;
  var cut = end;
  if (end == last) {
    while (start > 0 && _isBlank(lines[start - 1])) {
      start--;
    }
  } else if (start > 0 && !_isBlank(lines[start - 1])) {
    cut = _afterLastWords(lines, start + 1, end);
  }
  lines.removeRange(start, cut);
  return _withoutTail(lines, tail);
}

/// Whether anything but blank lines stands in the section of [heading],
/// found again by its line and its words: a task, a line of words or a
/// heading under it. False if the text no longer has the heading.
bool todoSectionHolds(String text, TodoHeading heading) {
  final found = todoHeadingAgain(text, heading);
  if (found == null) return false;
  final lines = _lines(text);
  return lines
      .sublist(found.line + 1, found.end)
      .any((line) => !_isBlank(line));
}

/// The level a new section of [text] takes ([appendSection]): that of its
/// last heading, but one lower if that is the only heading of the first
/// level and the first line that is not blank, the name of the file; `##`
/// in a text with none.
int todoNewSectionLevel(String text) {
  final headings = todoHeadings(text);
  if (headings.isEmpty) return 2;
  final last = headings.last;
  final first = _lines(text)
      .indexWhere((line) => _body(line).trim().isNotEmpty);
  final title =
      last.level == 1 &&
      last.line == first &&
      headings.where((heading) => heading.level == 1).length == 1;
  return title ? 2 : last.level;
}

/// [text] with the heading [words] at its end, of the level
/// [todoNewSectionLevel] gives, after a blank line. Line breaks inside
/// [words] become spaces; no words leave the text as it is.
String appendSection(String text, String words) {
  final one = _oneLine(words);
  if (one.isEmpty) return text;
  final lead = text.isEmpty || text.endsWith('\n\n') || text.endsWith('\n\r\n')
      ? ''
      : text.endsWith('\n')
      ? '\n'
      : '\n\n';
  return '$text$lead${'#' * todoNewSectionLevel(text)} $one\n';
}

/// [text] with the task `- [task]`, filled to [todoWidth], last among
/// the tasks before its first section, a blank line apart from it: the
/// owner's word of 2026-11-10, «сейчас в ToDo новая задача уходит к
/// последнему разделу. потом её приходится перемещать», and of the field
/// moved over the rows, «последней перед первым разделом». A first heading
/// that names the file ([_title]) is no section: the task goes last under
/// it, before the first heading under it. In a text with no section, at its
/// end. Returns the text and the line the task's marker stands at then, or
/// null if [task] is empty; line breaks inside it become spaces.
({String text, int line})? addTodoOnTop(String text, String task) {
  final one = _oneLine(task);
  if (one.isEmpty) return null;
  final headings = todoHeadings(text);
  if (_title(text, headings) case final title?) {
    return addTodoIn(text, title, one);
  }
  if (headings.isEmpty) {
    final appended = appendTodo(text, one);
    return (text: appended, line: todoItems(appended).last.line);
  }
  final first = headings.first;
  final (:lines, :tail) = _withTail(text);
  final at = _afterLastWords(lines, 0, first.line);
  final cr = _cr(lines[first.line]);
  // Nothing but the heading under it: a blank line between them.
  if (at == first.line) lines.insert(at, cr);
  lines.insertAll(at, [
    for (final line in wrapTodo('- ', '  ', one)) '$line$cr',
  ]);
  return (text: _withoutTail(lines, tail), line: at);
}

/// The heading that names the file [text], if it has one: the only one of
/// the first level, on the first line that is not blank.
TodoHeading? todoTitleHeading(String text) => _title(text, todoHeadings(text));

/// The first heading of [text], among its [headings], if it names the
/// file: the only one of the first level, on the first line that is not
/// blank. Null otherwise.
TodoHeading? _title(String text, List<TodoHeading> headings) {
  final first = _lines(text)
      .indexWhere((line) => _body(line).trim().isNotEmpty);
  final ones = headings.where((heading) => heading.level == 1).toList();
  return ones.length == 1 && ones.single.line == first ? ones.single : null;
}

/// [text] with the task `- [task]`, filled to [todoWidth], last among
/// the tasks of the section of [heading] itself, before any heading under
/// it: after the last line of that section that is not blank, or under the
/// heading. The heading is found again by its line and its words as they
/// were read. Returns the text and the line the task's marker stands at
/// then, or null if the text no longer has the heading or [task] is empty;
/// line breaks inside it become spaces.
({String text, int line})? addTodoIn(
  String text,
  TodoHeading heading,
  String task,
) {
  final one = _oneLine(task);
  final found = todoHeadingAgain(text, heading);
  if (one.isEmpty || found == null) return null;
  final (:lines, :tail) = _withTail(text);
  final own = _ownEnd(todoHeadings(text), found);
  final at = _afterLastWords(
    lines,
    found.line + 1,
    own < lines.length - 1 ? own : lines.length - 1,
  );
  final cr = _cr(lines[found.line]);
  final put = _apartFromHeading(lines, at);
  lines.insertAll(put, [
    for (final line in wrapTodo('- ', '  ', one)) '$line$cr',
  ]);
  return (text: _withoutTail(lines, tail), line: put);
}

/// Whether [item] of [text], found again by its line and its words, is
/// nested under none of its tasks, and so may be put into a section
/// ([moveTodoInto]).
bool todoTopLevel(String text, TodoItem item) {
  final items = todoItems(text);
  final at = items.indexWhere(
    (other) => other.line == item.line && other.text == item.text,
  );
  return at >= 0 && _parents(text, items)[at] < 0;
}

/// [text] with [item], its comment and the tasks nested under it put first
/// among the tasks of the section of [heading] itself: before its first
/// task nested under none, or, with none, after the last line of that
/// section that is not blank, or under the heading. Both are found again by
/// their line and their words as they were read. Returns the text and the
/// line [item]'s marker stands at then, or null if the text no longer has
/// either, [item] is nested under another task, or it already stands there.
///
/// The lines move whole, a `\r` at their end with them; a text without a
/// final line feed still ends without one.
({String text, int line})? moveTodoInto(
  String text,
  TodoItem item,
  TodoHeading heading,
) {
  final found = todoHeadingAgain(text, heading);
  if (found == null) return null;
  final items = todoItems(text);
  final parents = _parents(text, items);
  final from = items.indexWhere(
    (other) => other.line == item.line && other.text == item.text,
  );
  if (from < 0 || parents[from] >= 0) return null;
  final own = _ownEnd(todoHeadings(text), found);
  final first = [
    for (final (place, other) in items.indexed)
      if (parents[place] < 0 && other.line > found.line && other.line < own)
        other,
  ].firstOrNull;
  final moved = items[from];
  if (first?.line == moved.line) return null;
  final (:lines, :tail) = _withTail(text);
  var at =
      first?.line ??
      _afterLastWords(
        lines,
        found.line + 1,
        own < lines.length - 1 ? own : lines.length - 1,
      );
  final end = _blockEnd(lines, moved) + 1;
  final block = lines.sublist(moved.line, end);
  lines.removeRange(moved.line, end);
  if (at > moved.line) at -= block.length;
  if (_closeGap(lines, moved.line) && at >= moved.line) at--;
  at = _apartFromHeading(lines, at);
  lines.insertAll(at, block);
  return (text: _withoutTail(lines, tail), line: at);
}

/// [text] with [item], its comment and the tasks nested under it put right
/// over [heading]: last in what stands over the heading, after its last
/// line that is not blank, up to the heading before it, or the start of the
/// text. So a task goes last in the section over, or before the first
/// heading, in none. Both are found again by their line and their words as
/// they were read. Returns the text and the line [item]'s marker stands at
/// then, or null if the text no longer has either, [item] is nested under
/// another task, or it already stands there.
///
/// A blank line stands between the task and a heading under it, as one
/// does under a heading ([_apartFromHeading]).
({String text, int line})? moveTodoOver(
  String text,
  TodoItem item,
  TodoHeading heading,
) {
  final found = todoHeadingAgain(text, heading);
  if (found == null) return null;
  final items = todoItems(text);
  final parents = _parents(text, items);
  final from = items.indexWhere(
    (other) => other.line == item.line && other.text == item.text,
  );
  if (from < 0 || parents[from] >= 0) return null;
  final start =
      todoHeadings(text)
          .where((other) => other.line < found.line)
          .lastOrNull
          ?.line ??
      -1;
  final (:lines, :tail) = _withTail(text);
  final moved = items[from];
  final end = _blockEnd(lines, moved) + 1;
  var at = _afterLastWords(lines, start + 1, found.line);
  if (at == end && moved.line > start) return null;
  final block = lines.sublist(moved.line, end);
  lines.removeRange(moved.line, end);
  if (at > moved.line) at -= block.length;
  if (_closeGap(lines, moved.line) && at >= moved.line) at--;
  at = _apartFromHeading(lines, at);
  lines.insertAll(at, block);
  final under = at + block.length;
  if (under < lines.length && _isHeading(lines[under])) {
    lines.insert(under, _cr(lines[under]));
  }
  return (text: _withoutTail(lines, tail), line: at);
}

/// The headings of [text] that [heading], found again by its line and its
/// words, changes places with ([moveSection]), in order, [heading] among
/// them: those of its level in the same section of a higher level, or in
/// none. Empty if the text no longer has the heading.
List<TodoHeading> todoSectionSiblings(String text, TodoHeading heading) {
  final found = todoHeadingAgain(text, heading);
  if (found == null) return const [];
  final headings = todoHeadings(text);
  int? parentOf(TodoHeading of) => headings
      .where(
        (above) =>
            above.level < of.level &&
            above.line < of.line &&
            above.end > of.line,
      )
      .lastOrNull
      ?.line;
  final parent = parentOf(found);
  return [
    for (final other in headings)
      if (other.level == found.level && parentOf(other) == parent) other,
  ];
}

/// [text] with the section of [heading], with the headings under it, put
/// before [target]'s section, or [after] it, both found again by their line
/// and their words as they were read. Returns the text and the line
/// [heading] stands at then, or null if the text no longer has either,
/// [target] is not among the [todoSectionSiblings] of [heading], or
/// [heading] already stands there.
///
/// The lines move whole, a `\r` at their end with them, the blank ones
/// before the next heading among them: a section that ended the text
/// without a final line feed comes after one, and the blank line it moved
/// in front of may end it.
({String text, int line})? moveSection(
  String text,
  TodoHeading heading,
  TodoHeading target, {
  required bool after,
}) {
  final siblings = todoSectionSiblings(text, heading);
  final from = siblings.indexWhere((found) => found.line == heading.line);
  final to = siblings.indexWhere(
    (found) =>
        found.line == target.line &&
        found.level == target.level &&
        found.text == target.text,
  );
  if (from < 0 || to < 0 || to == from || to == from + (after ? -1 : 1)) {
    return null;
  }
  final (:lines, :tail) = _withTail(text);
  // The empty line after the last line feed stays last.
  final last = lines.length - 1;
  int endOf(TodoHeading section) => section.end < last ? section.end : last;
  final moved = siblings[from];
  final end = endOf(moved);
  final block = lines.sublist(moved.line, end);
  var at = after ? endOf(siblings[to]) : siblings[to].line;
  lines.removeRange(moved.line, end);
  if (at > moved.line) at -= block.length;
  lines.insertAll(at, block);
  return (text: _withoutTail(lines, tail), line: at);
}

/// [text] with [item] ticked if it is open and opened if it is ticked.
///
/// A task without a box is given `[x] ` after its marker, and a `[ ]` is
/// ticked in place; a ticked task loses its box and the space after it, and
/// stands a plain list item again: the owner's word of 2026-11-13, «при
/// отметке добавлять [x]. при удалении отметки возвращать к обычному
/// списку». A ticked box with no words after it is opened in place instead,
/// for a bullet without words is no task. The words are not filled again.
/// If the text no longer has the task where [item] says, it comes back
/// unchanged.
String toggleTodo(String text, TodoItem item) {
  final at = item.box;
  if (at < 2 || at > text.length) return text;
  if (!'-*+'.contains(text[at - 2]) || text[at - 1] != ' ') return text;
  final boxed =
      at + 3 <= text.length &&
      text[at] == '[' &&
      text[at + 2] == ']' &&
      ' xX'.contains(text[at + 1]) &&
      (at + 3 == text.length || ' \r\n'.contains(text[at + 3]));
  if (boxed != item.boxed) return text;
  if (!boxed) return text.replaceRange(at, at, '[x] ');
  if (!item.done) return text.replaceRange(at + 1, at + 2, 'x');
  final words = at + 3 < text.length && text[at + 3] == ' ';
  return words
      ? text.replaceRange(at, at + 4, '')
      : text.replaceRange(at + 1, at + 2, ' ');
}

/// The task of [text] that [built] was read as, from an older text: at the
/// same line with the same words, or null if another task or none stands
/// there now. Whether it is ticked may have changed.
TodoItem? todoItemAgain(String text, TodoItem built) {
  for (final item in todoItems(text)) {
    if (item.line == built.line) return item.text == built.text ? item : null;
  }
  return null;
}

/// [text] with the words of [item] made [words], found again by its line and
/// its words as they were read.
///
/// The lines of the words give way to [words] filled to [todoWidth]
/// ([wrapTodo]); the comment and the box stay as they are. If the text no
/// longer has the task, or [words] are empty, it comes back unchanged.
String renameTodo(String text, TodoItem item, String words) {
  final found = todoItemAgain(text, item);
  if (found == null || words.trim().isEmpty) return text;
  final lines = _lines(text);
  _putWords(lines, found, words);
  return lines.join('\n');
}

/// [text] with the comment of [item] made [note], found again by its line
/// and its words as they were read.
///
/// The comment is a blank line, then each paragraph of [note], a line of it
/// each, filled to [todoWidth] two spaces deeper than the marker, with blank
/// lines between. An empty [note] takes the comment away, the blank line
/// before it too. If the text no longer has the task, or its comment is
/// [TodoItem.noteFixed], it comes back unchanged.
String noteTodo(String text, TodoItem item, String note) {
  final found = todoItemAgain(text, item);
  if (found == null || found.noteFixed) return text;
  final lines = _lines(text);
  _putNote(lines, found, note);
  return lines.join('\n');
}

/// [text] with the words of [item] made [words] and its comment made
/// [note] in one write, as [renameTodo] and [noteTodo] make them: the task
/// cut in two at the words, or a paragraph of the comment joined to them.
///
/// Words or a comment that read as they did stay as they are. If the text
/// no longer has the task, [words] are empty, or its comment is
/// [TodoItem.noteFixed], it comes back unchanged.
String reworkTodo(
  String text,
  TodoItem item, {
  required String words,
  required String note,
}) {
  final found = todoItemAgain(text, item);
  if (found == null || found.noteFixed || words.trim().isEmpty) return text;
  final lines = _lines(text);
  // The comment first: it stands below the words, which stay put.
  if (_read(note) != found.note) _putNote(lines, found, note);
  if (_read(words) != found.text) _putWords(lines, found, words);
  return lines.join('\n');
}

/// [written], paragraphs a line feed apart, as [TodoItem.text] and
/// [TodoItem.note] read it back: the words of each a space apart, no blank
/// paragraph.
String _read(String written) => written
    .split('\n')
    .map((paragraph) => paragraph.trim().split(_space).join(' '))
    .where((paragraph) => paragraph.isNotEmpty)
    .join('\n');

/// [text] with the words of every task, and every comment that is not
/// [TodoItem.noteFixed], filled to [todoWidth]. Headings, code and the other
/// lines stay as they are, and so do words that break a line hard or hold a
/// lone `\r`.
String formatTodo(String text) {
  final lines = _lines(text);
  // From the end, so that the lines of the tasks still to fill stay put.
  for (final item in todoItems(text).reversed) {
    if (item.note.isNotEmpty && !item.noteFixed) {
      _putNote(lines, item, item.note);
    }
    if (item.text.isNotEmpty && !_keepsWords(lines, item)) {
      _putWords(lines, item, item.text);
    }
  }
  return lines.join('\n');
}

/// [text] without [item], its continuation lines and its comment, found
/// again by its line and its words as they were read. If the text no longer
/// has the task, it comes back unchanged.
///
/// The tasks nested under it stay where they are.
String removeTodo(String text, TodoItem item) {
  final found = todoItemAgain(text, item);
  if (found == null) return text;
  final lines = _lines(text)..removeRange(found.line, found.lastLine + 1);
  final last = found.line == lines.length;
  _closeGap(lines, found.line);
  // The task was the last line of a text without a final line feed: the
  // line before it loses the `\r` of the break that led to it too.
  if (last && lines.isNotEmpty && lines.last.endsWith('\r')) {
    lines.last = lines.last.substring(0, lines.last.length - 1);
  }
  return lines.join('\n');
}

/// The last line of [item] with what is nested under it, among [lines]: the
/// last that is not blank before the first one indented no deeper than its
/// marker. A fenced block under it ends there too ([_fences]).
int _blockEnd(List<String> lines, TodoItem item) {
  final column = _columns(lines[item.line]);
  var end = item.lastLine;
  for (var at = item.lastLine + 1; at < lines.length; at++) {
    final body = _body(lines[at]);
    if (body.trim().isEmpty) continue;
    if (_columns(body) <= column) break;
    end = at;
  }
  return end;
}

/// For each of [items] of [text], the place among them of the task it is
/// nested under ([_blockEnd]), or -1.
List<int> _parents(String text, List<TodoItem> items) {
  final lines = _lines(text);
  final ends = [for (final item in items) _blockEnd(lines, item)];
  final parents = <int>[];
  // The places of the tasks whose lines go on past the one at hand, the
  // nearest last.
  final open = <int>[];
  for (final (place, item) in items.indexed) {
    while (open.isNotEmpty && ends[open.last] < item.line) {
      open.removeLast();
    }
    parents.add(open.isEmpty ? -1 : open.last);
    open.add(place);
  }
  return parents;
}

/// The tasks of [text] that [item], found again by its line and its words,
/// changes places with ([moveTodo]), in order, [item] among them: those
/// nested under the same task, or under none, with its indent, open as it
/// is open or done as it is done. Empty if the text no longer has the task.
List<TodoItem> todoSiblings(String text, TodoItem item) {
  final items = todoItems(text);
  final at = items.indexWhere(
    (found) => found.line == item.line && found.text == item.text,
  );
  if (at < 0) return const [];
  final parents = _parents(text, items);
  final found = items[at];
  return [
    for (final (place, other) in items.indexed)
      if (parents[place] == parents[at] &&
          other.indent == found.indent &&
          other.done == found.done)
        other,
  ];
}

/// [text] with [item], its comment and the tasks nested under it put before
/// [target], or [after] it and what is nested under it, both found again by
/// their line and their words as they were read; and the line [item]'s
/// marker stands at then. Null if the text no longer has either, [target]
/// is not among the [todoSiblings] of [item], or [item] already stands
/// there: next to [target] with no heading between.
///
/// The lines move whole, a `\r` at their end with them; a text without a
/// final line feed still ends without one.
({String text, int line})? moveTodo(
  String text,
  TodoItem item,
  TodoItem target, {
  required bool after,
}) {
  final siblings = todoSiblings(text, item);
  final from = siblings.indexWhere((found) => found.line == item.line);
  final to = siblings.indexWhere(
    (found) => found.line == target.line && found.text == target.text,
  );
  if (from < 0 || to < 0 || to == from) return null;
  // A last line without a line feed is given one, the `\r` too if the line
  // before ends with it, so that it moves as any other line does.
  final tail = text.endsWith('\n')
      ? ''
      : text.contains('\r\n')
      ? '\r\n'
      : '\n';
  final lines = _lines('$text$tail');
  final moved = siblings[from];
  final end = _blockEnd(lines, moved);
  // A neighbour it already stands next to, unless a heading stands between:
  // the owner's word of 2026-10-31, «я не могу перенести задачу 2 в раздел
  // A под задачей 1».
  if (to == from + (after ? -1 : 1)) {
    final between = after
        ? lines.sublist(_blockEnd(lines, siblings[to]) + 1, moved.line)
        : lines.sublist(end + 1, siblings[to].line);
    if (!between.any(_isHeading)) return null;
  }
  final block = lines.sublist(moved.line, end + 1);
  var at = after ? _blockEnd(lines, siblings[to]) + 1 : siblings[to].line;
  lines.removeRange(moved.line, end + 1);
  if (at > moved.line) at -= block.length;
  if (_closeGap(lines, moved.line) && at >= moved.line) at--;
  at = _apartFromHeading(lines, at);
  lines.insertAll(at, block);
  final joined = lines.join('\n');
  return (text: joined.substring(0, joined.length - tail.length), line: at);
}

/// [text] with the task `- [task]` at the end, filled to [todoWidth],
/// after a line feed if the text does not end with one.
///
/// Line breaks inside [task] become spaces; a task that is empty then leaves
/// the text as it is.
String appendTodo(String text, String task) {
  final one = task.trim();
  if (one.isEmpty) return text;
  final lines = _lines(text);
  // The line the task comes after: the last, or the one before the empty
  // line after a final line feed.
  final over = text.endsWith('\n') ? lines[lines.length - 2] : lines.last;
  final lead =
      (text.isEmpty || text.endsWith('\n') ? '' : '\n') +
      (_isHeading(over) ? '\n' : '');
  return '$text$lead${wrapTodo('- ', '  ', one).join('\n')}\n';
}

/// Whether [text] looks like a todo.txt file rather than Markdown: it has no
/// list items, and at least a third of its non-blank lines read `x 2026-…` or
/// `(A) …`.
bool looksLikeTodoTxt(String text) {
  final lines = _lines(text).where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty || lines.any(_bullet.hasMatch)) return false;
  final marked = lines.where(_todoTxt.hasMatch).length;
  return marked * 3 >= lines.length;
}

/// What a task file looked like on disk, so that writing it back changes
/// nothing but the owner's edit.
final class TodoBytes {
  const TodoBytes({required this.bom, required this.crlf, required this.text});

  /// Whether the file began with a UTF-8 byte order mark.
  final bool bom;

  /// Whether every line break of the file was `\r\n`. A file with mixed
  /// breaks is not `crlf`; its text keeps the `\r` it had.
  final bool crlf;

  /// The text with the mark removed. In a `crlf` file the line ends are `\n`.
  final String text;
}

/// Reads [bytes] as a task file, or returns null if they are not UTF-8.
TodoBytes? readTodoBytes(List<int> bytes) {
  final String decoded;
  try {
    decoded = utf8.decode(bytes);
  } on FormatException {
    return null;
  }
  // `utf8.decode` drops a leading mark by itself, so it is read off the bytes.
  final bom =
      bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF;
  final breaks = '\n'.allMatches(decoded).length;
  final crlf = breaks > 0 && '\r\n'.allMatches(decoded).length == breaks;
  return TodoBytes(
    bom: bom,
    crlf: crlf,
    text: crlf ? decoded.replaceAll('\r\n', '\n') : decoded,
  );
}

/// The bytes of [text] in the [shape] the file was read in.
List<int> writeTodoBytes(TodoBytes shape, String text) {
  final body = shape.crlf ? text.replaceAll(RegExp(r'\r?\n'), '\r\n') : text;
  return utf8.encode('${shape.bom ? '\uFEFF' : ''}$body');
}

/// The last part of [path], without a trailing slash.
String todoBaseName(String path) {
  final trimmed = path.endsWith('/') && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  return trimmed.substring(trimmed.lastIndexOf('/') + 1);
}

/// The folder [path] is in.
String todoParent(String path) {
  final slash = path.lastIndexOf('/');
  return slash <= 0 ? '/' : path.substring(0, slash);
}
