import 'dart:math' as math;

import 'package:flutter/widgets.dart' show CharacterRange;
import 'package:xterm2/core.dart' show unicodeV11;

/// What a line of a markdown file is, for its colours.
enum MdLineKind { plain, heading, fence, code, quote, list, rule }

/// How a column of a table is aligned, by the colons of its rule.
enum MdAlign { none, left, right, centre }

/// What a piece of a line is: its marks stay in it, shown and never hidden.
enum MdMark { text, bold, italic, boldItalic, code, link, marker }

/// One piece of a line, in order: the pieces of a line join back to it.
final class MdSpan {
  const MdSpan(this.text, this.mark, {this.target});

  final String text;
  final MdMark mark;

  /// Where a [MdMark.link] leads, as written between its brackets.
  final String? target;
}

/// A line of the file or a table of several: what [readMarkdown] gives.
sealed class MdBlock {
  const MdBlock();
}

/// A line of the file outside a table, as written.
final class MdLine extends MdBlock {
  const MdLine({
    required this.line,
    required this.text,
    required this.kind,
    required this.spans,
    this.level = 0,
  });

  /// Its line in the file, from 0.
  final int line;
  final String text;
  final MdLineKind kind;

  /// The level of a heading, 1 to 6; 0 for any other line.
  final int level;

  /// Its pieces; joined, they are [text].
  final List<MdSpan> spans;
}

/// A table: its header, the rule under it and its rows, cells as written
/// with their marks, trimmed of the spaces around them.
final class MdTable extends MdBlock {
  const MdTable({
    required this.firstLine,
    required this.lineCount,
    required this.header,
    required this.aligns,
    required this.rows,
  });

  /// The header's line in the file, from 0.
  final int firstLine;

  /// How many lines of the file it takes: header, rule and rows.
  final int lineCount;

  /// As many cells as the longest line of the table had; the shorter ones,
  /// the header among them, are padded with empty cells.
  final List<String> header;
  final List<MdAlign> aligns;
  final List<List<String>> rows;

  /// The width of each column in cells: its widest cell, three at least,
  /// so that the rule has its three dashes.
  List<int> get widths => mdWidths(header, rows);
}

/// The blocks of [text], line by line: tables gathered, everything else a
/// line of its own.
///
/// Headings are those with `#`; an underline of `===` or `---` makes none,
/// and `---` is a rule. Code is fenced with ``` or `~~~` only, never
/// indented; a fence is one however far it is indented, as in a list.
List<MdBlock> readMarkdown(String text) {
  if (text.isEmpty) return const [];
  final lines = text.split('\n');
  if (text.endsWith('\n')) lines.removeLast();
  final blocks = <MdBlock>[];
  MdFence? fence;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (fence != null) {
      final closes = mdFenceCloses(fence, line);
      blocks.add(_whole(i, line, closes ? MdLineKind.fence : MdLineKind.code));
      if (closes) fence = null;
      continue;
    }
    if (mdFenceOpened(line) case final open?) {
      fence = open;
      blocks.add(_whole(i, line, MdLineKind.fence));
      continue;
    }
    if (_tableAt(lines, i) case final table?) {
      blocks.add(table);
      i += table.lineCount - 1;
      continue;
    }
    blocks.add(_line(i, line));
  }
  return blocks;
}

/// A dot takes no `\r`, which a line pasted with Windows' ends keeps.
final _fence = RegExp(r'^(\s*)(`{3,}|~{3,})([^\n]*)$');

/// The marks a block of code is open between.
typedef MdFence = ({String mark, int length});

/// The fence [line] opens code with, if it does: a fence of backticks has
/// none in its info string, as in CommonMark, so that ```` ```bash x``` ````
/// is words with code in them, not code to the end of the file (the README's
/// install line, joined into one by a reflow, was drawn so).
MdFence? mdFenceOpened(String line) {
  final open = _fence.firstMatch(line);
  if (open == null) return null;
  if (open[2]![0] == '`' && open[3]!.contains('`')) return null;
  return (mark: open[2]![0], length: open[2]!.length);
}

/// Whether [line] closes [fence]: the same mark, at least as many, and
/// nothing after them.
bool mdFenceCloses(MdFence fence, String line) {
  final close = _fence.firstMatch(line);
  return close != null &&
      close[2]![0] == fence.mark &&
      close[2]!.length >= fence.length &&
      close[3]!.trim().isEmpty;
}

/// The marks that close the block of code [text] leaves open; null when it
/// leaves none.
String? mdFenceLeftOpen(String text) {
  MdFence? open;
  for (final line in text.split('\n')) {
    if (open == null) {
      open = mdFenceOpened(line);
    } else if (mdFenceCloses(open, line)) {
      open = null;
    }
  }
  return open == null ? null : open.mark * open.length;
}

/// The bars of a quote [line] starts with, [most] of them at most, and where
/// they end.
({int count, int end}) mdQuoteBars(String line, {int? most}) {
  var count = 0, end = 0;
  while (most == null || count < most) {
    final bar = _quoteBar.matchAsPrefix(line, end);
    if (bar == null) break;
    count++;
    end = bar.end;
  }
  return (count: count, end: end);
}

final _quoteBar = RegExp(r' {0,3}>[ \t]?');

final _heading = RegExp(r'^ {0,3}(#{1,6})(\s|$)');
final _rule = RegExp(r'^ {0,3}([-*_])(\s*\1){2,}\s*$');
final _quote = RegExp(r'^\s*(>\s?)+');
final _list = RegExp(r'^(\s*)([-*+]|\d+[.)])(?=\s)');
final _delimiter = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');

MdLine _whole(int at, String text, MdLineKind kind) => MdLine(
  line: at,
  text: text,
  kind: kind,
  spans: [MdSpan(text, kind == MdLineKind.rule ? MdMark.marker : MdMark.code)],
);

MdLine _line(int at, String text) {
  if (_heading.firstMatch(text) case final heading?) {
    return MdLine(
      line: at,
      text: text,
      kind: MdLineKind.heading,
      level: heading[1]!.length,
      spans: mdInline(text),
    );
  }
  if (_rule.hasMatch(text)) return _whole(at, text, MdLineKind.rule);
  final spans = <MdSpan>[];
  var kind = MdLineKind.plain;
  var rest = text;
  if (_quote.firstMatch(rest) case final quote?) {
    kind = MdLineKind.quote;
    spans.add(MdSpan(quote[0]!, MdMark.marker));
    rest = rest.substring(quote.end);
  }
  if (_list.firstMatch(rest) case final item?) {
    if (kind == MdLineKind.plain) kind = MdLineKind.list;
    if (item[1]!.isNotEmpty) spans.add(MdSpan(item[1]!, MdMark.text));
    spans.add(MdSpan(item[2]!, MdMark.marker));
    rest = rest.substring(item.end);
  }
  return MdLine(
    line: at,
    text: text,
    kind: kind,
    spans: [...spans, ...mdInline(rest)],
  );
}

/// The table whose header is [lines] at [at], if there is one: a line with
/// a `|` over a rule of as many cells with a `|` of its own — a `---`
/// alone under a line is a rule — and every line after them that is not
/// blank and has a `|`.
MdTable? _tableAt(List<String> lines, int at) {
  if (at + 1 >= lines.length) return null;
  final head = lines[at];
  final rule = lines[at + 1];
  if (!head.contains('|') || !rule.contains('|')) return null;
  if (!_delimiter.hasMatch(rule)) return null;
  final header = mdCells(head);
  final marks = mdCells(rule);
  if (header.length != marks.length) return null;
  final rows = <List<String>>[];
  var end = at + 2;
  while (end < lines.length &&
      lines[end].trim().isNotEmpty &&
      lines[end].contains('|') &&
      mdFenceOpened(lines[end]) == null) {
    rows.add(mdCells(lines[end]));
    end++;
  }
  final columns = [
    header.length,
    for (final row in rows) row.length,
  ].reduce(math.max);
  List<String> padded(List<String> cells) => [
    ...cells,
    for (var i = cells.length; i < columns; i++) '',
  ];
  return MdTable(
    firstLine: at,
    lineCount: end - at,
    header: padded(header),
    aligns: [
      for (final mark in marks) _alignOf(mark),
      for (var i = marks.length; i < columns; i++) MdAlign.none,
    ],
    rows: [for (final row in rows) padded(row)],
  );
}

MdAlign _alignOf(String mark) {
  final left = mark.startsWith(':');
  final right = mark.endsWith(':') && mark.length > 1;
  return switch ((left, right)) {
    (true, true) => MdAlign.centre,
    (true, false) => MdAlign.left,
    (false, true) => MdAlign.right,
    (false, false) => MdAlign.none,
  };
}

/// The cells of a table's [line], trimmed: split at every `|` not after a
/// `\`, in `code` too as GFM splits it, without the empty edges a leading
/// and a trailing `|` leave.
List<String> mdCells(String line) => [
  for (final cell in mdCellRanges(line)) line.substring(cell.start, cell.end),
];

/// Where each of [mdCells] stands in [line], [end] exclusive.
List<({int start, int end})> mdCellRanges(String line) {
  final lead = line.length - line.trimLeft().length;
  final text = line.trim();
  final cells = <({int start, int end})>[];
  var start = 0;
  var i = 0;
  var trailing = false;
  while (i < text.length) {
    final char = text[i];
    if (char == r'\') {
      i += 2;
      continue;
    }
    if (char == '|') {
      cells.add((start: start, end: i));
      start = i + 1;
      trailing = i == text.length - 1;
    }
    i++;
  }
  if (!trailing || start < text.length) {
    cells.add((start: start, end: text.length));
  }
  if (text.startsWith('|') && cells.isNotEmpty) cells.removeAt(0);
  return [
    for (final cell in cells)
      () {
        final raw = text.substring(cell.start, cell.end);
        final from = cell.start + raw.length - raw.trimLeft().length;
        final to = math.max(
          from,
          cell.end - (raw.length - raw.trimRight().length),
        );
        return (start: lead + from, end: lead + to);
      }(),
  ];
}

int _runAt(String text, int at, String char) {
  var end = at;
  while (end < text.length && text[end] == char) {
    end++;
  }
  return end - at;
}

/// Where a run of exactly [length] [text]'s backticks starts at or after
/// [from]; null when there is none.
int? _closingRun(String text, int from, int length) {
  var i = from;
  while (i < text.length) {
    if (text[i] != '`') {
      i++;
      continue;
    }
    final run = _runAt(text, i, '`');
    if (run == length) return i;
    i += run;
  }
  return null;
}

final _link = RegExp(r'\[([^\]]*)\]\(([^()\s]*)(?:\s+"[^"]*")?\)');
final _wordChar = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// The pieces of [line]: code, links, bold and italic, each with its marks
/// in it, and the text between. Paths and addresses in plain text are not
/// looked for here: a press finds them.
List<MdSpan> mdInline(String line) {
  final spans = <MdSpan>[];
  final text = StringBuffer();
  void flush() {
    if (text.isEmpty) return;
    spans.add(MdSpan('$text', MdMark.text));
    text.clear();
  }

  void piece(MdSpan span) {
    flush();
    spans.add(span);
  }

  bool word(int at) =>
      at >= 0 && at < line.length && _wordChar.hasMatch(line[at]);

  var i = 0;
  while (i < line.length) {
    final char = line[i];
    if (char == r'\' && i + 1 < line.length) {
      text.write(line.substring(i, i + 2));
      i += 2;
      continue;
    }
    if (char == '`') {
      final run = _runAt(line, i, '`');
      final close = _closingRun(line, i + run, run);
      if (close == null) {
        text.write(line.substring(i, i + run));
        i += run;
      } else {
        piece(MdSpan(line.substring(i, close + run), MdMark.code));
        i = close + run;
      }
      continue;
    }
    if (char == '[') {
      final link = _link.matchAsPrefix(line, i);
      if (link != null) {
        piece(MdSpan(link[0]!, MdMark.link, target: link[2]));
        i = link.end;
        continue;
      }
    }
    if (char == '*' || char == '_') {
      final run = math.min(_runAt(line, i, char), 3);
      // An underscore marks only at the edge of a word: snake_case is a
      // name.
      final opens = char == '*' || !word(i - 1);
      final close = opens ? _emphasisEnd(line, i + run, char, run) : null;
      if (close != null && (char == '*' || !word(close + run))) {
        piece(
          MdSpan(line.substring(i, close + run), switch (run) {
            1 => MdMark.italic,
            2 => MdMark.bold,
            _ => MdMark.boldItalic,
          }),
        );
        i = close + run;
        continue;
      }
      final all = _runAt(line, i, char);
      text.write(line.substring(i, i + all));
      i += all;
      continue;
    }
    text.write(char);
    i++;
  }
  flush();
  return spans;
}

/// Where the run of [length] [char]s closing an emphasis opened before
/// [from] starts: not right after it, not after a space, and not part of a
/// longer run; null when there is none.
int? _emphasisEnd(String line, int from, String char, int length) {
  if (from >= line.length || line[from] == ' ') return null;
  var i = from + 1;
  while (i < line.length) {
    if (line[i] != char) {
      i++;
      continue;
    }
    final run = _runAt(line, i, char);
    if (run == length && line[i - 1] != ' ') return i;
    i += run;
  }
  return null;
}

/// How many cells of the console's font [text] takes: two for a wide
/// character, one for a Cyrillic or a Latin one, none for a combining mark.
int mdColumns(String text) {
  var columns = 0;
  for (var i = 0; i < text.length;) {
    final end = mdCharacterEnd(text, i);
    columns += mdCharacterWidth(text, i, end);
    i = end;
  }
  return columns;
}

/// Where the character of [text] that begins at [from] ends for the grid:
/// its code point's end, or that of an emoji made of several — joined by
/// U+200D, of a skin's tone, a flag's two letters — which is one character
/// (task 502). A mark of no width is one of its own.
int mdCharacterEnd(String text, int from) {
  final rune = _runeAt(text, from);
  final end = from + (rune > 0xFFFF ? 2 : 1);
  if (rune < 0x2190 || end >= text.length) return end;
  final next = text.codeUnitAt(end) == 0xFE0F ? end + 1 : end;
  if (next >= text.length) return end;
  final after = _runeAt(text, next);
  final joined =
      after == 0x200D ||
      after >= 0x1F3FB && after <= 0x1F3FF ||
      _isFlagLetter(rune) && _isFlagLetter(after);
  if (!joined) return end;
  final whole = CharacterRange.at(text, end);
  return math.max(end, text.length - whole.stringAfterLength);
}

/// The cells of the character of [text] from [from] to [end], as
/// [mdCharacterEnd] has it: two at most, however many parts it is made of.
int mdCharacterWidth(String text, int from, int end) {
  var width = 0;
  for (var i = from; i < end;) {
    final rune = _runeAt(text, i);
    width += math.max(0, unicodeV11.wcwidth(rune));
    i += rune > 0xFFFF ? 2 : 1;
  }
  return math.min(2, width);
}

bool _isFlagLetter(int rune) => rune >= 0x1F1E6 && rune <= 0x1F1FF;

int _runeAt(String text, int at) {
  final unit = text.codeUnitAt(at);
  if (unit < 0xD800 || unit > 0xDBFF || at + 1 >= text.length) return unit;
  final low = text.codeUnitAt(at + 1);
  return low < 0xDC00 || low > 0xDFFF
      ? unit
      : 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00);
}

/// The width of each column of [header] and [rows] in cells: its widest
/// cell, three at least.
List<int> mdWidths(List<String> header, List<List<String>> rows) => [
  for (var column = 0; column < header.length; column++)
    [
      3,
      mdColumns(header[column]),
      for (final row in rows)
        if (column < row.length) mdColumns(row[column]),
    ].reduce(math.max),
];

/// A line of a table: each cell padded to its column's width by the
/// column's alignment, between `| ` and ` |`, or [bar] for the `|`.
String mdRow(
  List<String> cells,
  List<int> widths,
  List<MdAlign> aligns, {
  String bar = '|',
}) {
  final out = StringBuffer(bar);
  for (var column = 0; column < widths.length; column++) {
    final cell = column < cells.length ? cells[column] : '';
    final gap = math.max(0, widths[column] - mdColumns(cell));
    final before = switch (aligns[column]) {
      MdAlign.right => gap,
      MdAlign.centre => gap ~/ 2,
      MdAlign.none || MdAlign.left => 0,
    };
    out
      ..write(' ')
      ..write(' ' * before)
      ..write(cell)
      ..write(' ' * (gap - before))
      ..write(' $bar');
  }
  return '$out';
}

/// The rule under a table's header: dashes as wide as each column with its
/// spaces, the colons of its alignment at their ends.
String mdRule(List<int> widths, List<MdAlign> aligns) {
  final out = StringBuffer('|');
  for (var column = 0; column < widths.length; column++) {
    final room = widths[column] + 2;
    out
      ..write(switch (aligns[column]) {
        MdAlign.none => '-' * room,
        MdAlign.left => ':${'-' * (room - 1)}',
        MdAlign.right => '${'-' * (room - 1)}:',
        MdAlign.centre => ':${'-' * (room - 2)}:',
      })
      ..write('|');
  }
  return '$out';
}

/// A whole table, aligned: header, rule and rows, joined by line breaks,
/// with no break after the last.
String mdTableText(
  List<String> header,
  List<List<String>> rows,
  List<MdAlign> aligns,
) {
  final widths = mdWidths(header, rows);
  return [
    mdRow(header, widths, aligns),
    mdRule(widths, aligns),
    for (final row in rows) mdRow(row, widths, aligns),
  ].join('\n');
}

/// The cell, from 0, where the text of [column] starts in a line drawn by
/// [mdRow].
int mdCellStart(List<int> widths, int column) {
  var start = 2;
  for (var before = 0; before < column; before++) {
    start += widths[before] + 3;
  }
  return start;
}

final _notInSlug = RegExp(r'[^\p{L}\p{N}\p{M} _-]', unicode: true);

/// The anchor GitHub gives the heading [heading]: its words lowercased,
/// marks dropped, each space a dash. The hashes before it are dropped.
String mdSlug(String heading) => heading
    .replaceFirst(RegExp(r'^\s*#+\s*'), '')
    .trim()
    .toLowerCase()
    .replaceAll(_notInSlug, '')
    .replaceAll(' ', '-');

/// [text] in lines of [columns] cells, as the console's grid sets them: a
/// word that does not fit after another on the next line, one longer than
/// a line cut at its edge. What lays its plain lines so counts them
/// so too: its height is the same as what it draws.
List<String> consoleWrap(String text, int columns) {
  final most = math.max(1, columns);
  final lines = <String>[];
  for (final paragraph in text.split('\n')) {
    var line = '';
    var width = 0;
    for (final word in paragraph.split(' ')) {
      var rest = word;
      var restWidth = mdColumns(rest);
      final room = width == 0 ? most : most - width - 1;
      if (restWidth <= room) {
        line = width == 0 ? rest : '$line $rest';
        width += (width == 0 ? 0 : 1) + restWidth;
        continue;
      }
      if (width > 0) {
        lines.add(line);
        line = '';
        width = 0;
      }
      // Longer than a line: cut at its edge.
      while (restWidth > most) {
        var cut = 0;
        var cutWidth = 0;
        while (cut < rest.length) {
          final end = mdCharacterEnd(rest, cut);
          final charWidth = mdCharacterWidth(rest, cut, end);
          if (cutWidth + charWidth > most && cut > 0) break;
          cut = end;
          cutWidth += charWidth;
        }
        lines.add(rest.substring(0, cut));
        rest = rest.substring(cut);
        restWidth = mdColumns(rest);
      }
      line = rest;
      width = restWidth;
    }
    lines.add(line);
  }
  return lines;
}
