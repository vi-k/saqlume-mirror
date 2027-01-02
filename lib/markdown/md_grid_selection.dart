import 'dart:math' as math;

import 'md_doc.dart';
import 'md_inline.dart';
import 'md_layout.dart';
import 'md_text.dart' show mdQuoteBars;

/// What a selection starts on, and so which of what the view draws beside
/// the words is painted and copied with it: on the [words], neither a
/// message's mark nor a quote's bars; on a quote's [bars], the bars; on a
/// message's mark ([MdFrame.mark]), the [marks] with the indents under them,
/// and the bars. The owner's words of 2026-12-27: «если копирование
/// начинается с |, то и выделять и копировать вместе с |. а если с текста, то
/// выделять и копировать без |», and, of `⏺` and the other marks, «если
/// выделение начинается с них, то выделать и копировать и вместе с ними,
/// и отступами. если без них - то и без отступов».
enum MdStart { words, bars, marks }

/// Two places of the source, carets between its characters: [base] where
/// a press put it, [extent] where the drag took it. Held in the source, a
/// selection outlives a new width and lines gone out of view.
final class MdSelection {
  const MdSelection(this.base, this.extent, {this.on = MdStart.words});

  final int base, extent;

  /// What it starts on ([mdStartOn]).
  final MdStart on;

  int get start => math.min(base, extent);
  int get end => math.max(base, extent);
  bool get isEmpty => base == extent;

  /// Whether the character at [source] is inside.
  bool holds(int source) => source >= start && source < end;

  @override
  bool operator ==(Object other) =>
      other is MdSelection &&
      other.base == base &&
      other.extent == extent &&
      other.on == on;

  @override
  int get hashCode => Object.hash(base, extent, on);

  @override
  String toString() =>
      'MdSelection($base, $extent${on == MdStart.words ? '' : ', ${on.name}'})';
}

/// The source of the character drawn nearest before [unit] of [line] in
/// reading order, or null when none is.
int? _before(MdLayout layout, int line, int unit) {
  var at = layout.line(line);
  var u = math.min(unit, at.text.length - 1);
  var index = line;
  while (true) {
    for (; u >= 0; u--) {
      if (at.sources[u] >= 0) return at.sources[u];
    }
    if (index == 0) return null;
    index--;
    at = layout.line(index);
    u = at.text.length - 1;
  }
}

/// The units of [line] that are its own: from its first character to its
/// last, not what the view draws before them — a frame's mark, a quote's bar,
/// an indent — nor after them, a frame's time on the right. TODO.md, the
/// owner's, «в истории выделение сейчас выделяет и левые отступы», and the
/// owner's word of 2026-11-15, «время в истории не надо выделять». A table's
/// line, and a line of the view's alone, whole but for its frame's.
({int from, int to}) mdOwnUnits(MdScreenLine line) {
  final whole = (
    from: line.frame?.lead ?? 0,
    to: line.frame?.aside ?? line.text.length,
  );
  if (line.table != null) return whole;
  final from = line.sources.indexWhere((source) => source >= 0);
  if (from < 0) return whole;
  return (
    from: from,
    to: line.sources.lastIndexWhere((source) => source >= 0) + 1,
  );
}

/// What a selection that starts at [column] of [line] starts on: its
/// message's mark; its quote's bars or left of them; else its words. The
/// space after the mark or the last bar is the words', where a press beside
/// them goes, and so is the indent under a mark.
MdStart mdStartOn(MdScreenLine line, double column) {
  final mark = line.frame?.mark ?? 0;
  if (mark > 0 && column < mark) return MdStart.marks;
  final bars = line.bars;
  return bars != null && column < line.columns[bars.to - 1]
      ? MdStart.bars
      : MdStart.words;
}

/// Whether [selection] takes unit [u] of a quote's [line] by the quote:
/// its bars, and what else the view draws between them and the words, when
/// the selection starts on bars or on a mark and holds a character of the
/// line — its first line's too where a new width put its start inside the
/// line. A quote's blank line has no character: it goes by its place in the
/// source ([MdScreenLine.blankAt]), and has nothing but the bars. Null when
/// the quote has no say in it.
bool? _quoteTakes(MdScreenLine line, MdSelection selection, int u) {
  final bars = line.bars;
  if (bars == null || u < bars.from) return null;
  final blankAt = line.blankAt;
  if (u >= bars.to && blankAt != null) return false;
  final words = line.sources.indexWhere((source) => source >= 0);
  if (u >= bars.to && u >= words) return null;
  final taken =
      selection.on != MdStart.words &&
      (blankAt != null
          ? selection.holds(blankAt)
          : line.sources.any(
              (source) => source >= 0 && selection.holds(source),
            ));
  return taken || u < bars.to ? taken : null;
}

/// Which units of line [index] of [layout] a selection takes, painted and
/// copied alike, and the character drawn last up to the line's end.
/// [before] is the one drawn last before the line, [indents] what the
/// selection leaves out of its code ([mdCommonIndents]).
///
/// A message's mark and the indent under it go with the line when the
/// selection starts on a mark ([MdStart.marks]), its time never. What leads
/// a wrap is taken by a mark or a bar alone: the copy joins a wrap to the
/// line before it. An item's indent is of the text, and goes with it.
({List<bool> units, int? before}) mdTaken(
  MdLayout layout,
  int index,
  MdSelection selection,
  Map<int, int> indents,
  int? before,
) {
  final line = layout.line(index);
  final units = List.filled(line.text.length, false);
  final own = mdOwnUnits(line);
  final after = mdSourcesAfter(layout, index);
  final (:cut, :kept) = mdIndentSpan(layout, line, indents, selection);
  final table = line.table != null;
  final blank = !table && line.sources.every((source) => source < 0);
  final lead = line.frame?.lead ?? 0;
  var any = false;
  for (var u = 0; u < units.length; u++) {
    final source = line.sources[u];
    if (source >= 0) before = source;
    if (u < lead || u >= own.to) continue;
    final takes =
        _quoteTakes(line, selection, u) ??
        !blank &&
            !(u >= own.from && u < cut) &&
            !(u < own.from && line.continues && !table) &&
            (u >= cut && u < kept ||
                mdHolds(
                  selection,
                  mdBeforeIn(layout, line, before),
                  source,
                  after[u],
                ));
    units[u] = takes;
    any = any || takes;
  }
  if (selection.on == MdStart.marks &&
      (any || mdRoomHead(line) && selection.holds(line.frame!.start))) {
    units.fillRange(0, lead, true);
  }
  return (units: units, before: line.blankAt ?? before);
}

/// Whether [line] is the first of the blank lines a frame keeps before its
/// words ([MdFrame.room]): its mark and its time, and no words.
bool mdRoomHead(MdScreenLine line) =>
    line.frameRoom && (line.frame?.mark ?? 0) > 0;

/// For each unit of line [index] of [layout], the source of the first
/// character drawn at or after it on the line; -1 past the last.
///
/// A table's line across stands between characters of its own: a rule
/// for the first character of the row under it, the bottom for the
/// table's last, so that [mdHolds] takes it only when the selection goes
/// on past it. A row's last word selected took the rule under it into the
/// copy, and the table's last word its bottom (review of task 91). Only
/// the text look: the source look's delimiter row is text the selection
/// across the header took before, and keeps taking.
List<int> mdSourcesAfter(MdLayout layout, int index) {
  final line = layout.line(index);
  // The source look draws its `|---|` as text and keeps the old way.
  final edge = layout.look == MdLook.text ? line.table?.edge : null;
  switch (edge) {
    case MdTableEdge.rule when index + 1 < layout.lineCount:
      final under = layout.line(index + 1).sources;
      return List.filled(
        line.text.length,
        under.firstWhere((source) => source >= 0, orElse: () => -1),
      );
    case MdTableEdge.bottom:
      return List.filled(line.text.length, layout.doc.nodes[line.node].end - 1);
    default:
  }
  final after = List.filled(line.text.length, -1);
  var next = -1;
  for (var u = line.text.length - 1; u >= 0; u--) {
    if (line.sources[u] >= 0) next = line.sources[u];
    after[u] = next;
  }
  return after;
}

/// Whether a unit [selection] holds: a character by its source, what the
/// view adds by the character [before] it, and, between two characters of
/// its line, by the one [after] it too. A cell's last word selected so
/// takes no frame and no padding up to the next cell's (the owner's words
/// of 2026-11-11: «выделяет слово и "│ " ячейки справа»).
bool mdHolds(MdSelection selection, int? before, int source, int after) =>
    before != null &&
    selection.holds(before) &&
    (source >= 0 || after < 0 || selection.holds(after));

/// [selection] with an end inside a table widened to the table's edge
/// when its other end is outside it: text selected together with a table
/// takes all of it. TODO.md, the owner's: «можем мы при попытке выделить
/// внешний текст вместе с таблицей сразу выделять всю таблицу?».
MdSelection mdWholeTables(MdDoc doc, MdSelection selection) {
  if (selection.isEmpty) return selection;
  MdNode? tableOf(int at, {required bool end}) {
    for (final node in doc.nodes) {
      if (node.kind != MdNodeKind.table) continue;
      final inside = end
          ? at > node.start && at <= node.end
          : at >= node.start && at < node.end;
      if (inside) return node;
    }
    return null;
  }

  final first = tableOf(selection.start, end: false);
  final last = tableOf(selection.end, end: true);
  if (identical(first, last) && first != null) return selection;
  final start = first?.start ?? selection.start;
  final end = last?.end ?? selection.end;
  return selection.base <= selection.extent
      ? MdSelection(start, end, on: selection.on)
      : MdSelection(end, start, on: selection.on);
}

/// The character [before] a unit of [line] as [mdHolds] takes it: in a
/// table, its first one at the earliest, so that its top frame and the
/// frame its first line starts with go with it, whichever side the
/// selection came from.
int? mdBeforeIn(MdLayout layout, MdScreenLine line, int? before) {
  if (line.table == null) return before;
  final first = layout.doc.nodes[line.node].start;
  return before == null || before < first ? first : before;
}

/// The source of the character drawn last before [line], or null when
/// none is: what the view adds at the line's start counts as it.
int? mdSourceBefore(MdLayout layout, int line) =>
    line == 0 ? null : _before(layout, line - 1, 1 << 30);

/// The caret a press at [line], [column] puts: before the character
/// pressed, after it when its right half was; past a line's end, after its
/// last character; on what the view adds (an indent, a frame), before the
/// next character of the line, or after the one before. On a quote's blank
/// line, before its place in the source ([MdScreenLine.blankAt]) from its
/// bars or its message's mark, after it from past them. In the room a frame
/// keeps before its words, its mark's line among it, before those words: the
/// character before is of another message. Beside a picture, before its
/// caption, or what comes after one without.
int mdCaretAt(MdLayout layout, int line, double column) {
  final at = layout.line(line);
  if (at.blankAt case final blank?) {
    return mdStartOn(at, column) == MdStart.words ? blank + 1 : blank;
  }
  if (at.frameRoom || at.picture && at.sources.every((from) => from < 0)) {
    for (var i = line + 1; i < layout.lineCount; i++) {
      final under = layout.line(i);
      if (under.blankAt case final blank?) return blank;
      for (final source in under.sources) {
        if (source >= 0) return source;
      }
    }
  }
  final cell = column.floor();
  var unit = -1;
  for (var u = 0; u < at.text.length; u++) {
    if (at.columns[u] > cell) break;
    unit = u;
  }
  if (unit >= 0 && cell < at.width) {
    var first = unit;
    while (first > 0 && at.columns[first - 1] == at.columns[unit]) {
      first--;
    }
    var after = unit + 1;
    while (after < at.text.length && at.columns[after] == at.columns[unit]) {
      after++;
    }
    if (at.sources[first] >= 0) {
      final next = after < at.text.length ? at.columns[after] : at.width;
      final from = at.columns[first];
      final half = (column - from) / math.max(1, next - from) >= 0.5;
      return half ? at.sources[after - 1] + 1 : at.sources[first];
    }
    for (var u = after; u < at.text.length; u++) {
      if (at.sources[u] >= 0) return at.sources[u];
    }
  } else if (unit < 0) {
    for (var u = 0; u < at.text.length; u++) {
      if (at.sources[u] >= 0) return at.sources[u];
    }
  }
  final before = _before(layout, line, at.text.length - 1);
  return before == null ? 0 : before + 1;
}

final _wordChar = RegExp(r'[\p{L}\p{N}_]', unicode: true);

/// The word around [caret] in the source: its letters, digits and `_`;
/// empty when none is there.
MdSelection mdWordAt(MdLayout layout, int caret) {
  final text = layout.doc.text;
  bool word(int at) =>
      at >= 0 && at < text.length && _wordChar.hasMatch(text[at]);
  var start = caret, end = caret;
  if (!word(caret) && word(caret - 1)) start = end = caret - 1;
  while (word(start - 1)) {
    start--;
  }
  while (word(end)) {
    end++;
  }
  return MdSelection(start, end);
}

/// The node around [caret], whole, its marks too; empty between nodes.
MdSelection mdNodeAround(MdLayout layout, int caret) {
  final nodes = layout.doc.nodes;
  for (final node in nodes) {
    if (node.start <= caret && caret <= node.end) {
      return MdSelection(node.start, node.end);
    }
  }
  return MdSelection(caret, caret);
}

/// The code [line] belongs to, for its common indent: 0 for a code
/// file's, a code block's node and 1 for a block's, none for other text
/// or a wrap of the line before.
int? _codeOf(MdLayout layout, MdScreenLine line, int from) {
  if (line.continues) return null;
  if (layout.doc.language != null) return 0;
  if (from < line.inks.length && line.inks[from] & MdInk.codeBlock != 0) {
    return line.node + 1;
  }
  return null;
}

/// Whether unit [u] of [line] is a space of code's own.
bool _codeSpace(MdLayout layout, MdScreenLine line, int u) =>
    line.text[u] == ' ' &&
    line.sources[u] >= 0 &&
    (layout.doc.language != null || line.inks[u] & MdInk.codeBlock != 0);

/// The indent [selection] leaves out of the code it reaches: by the code
/// ([_codeOf]), the least indent of its lines whose text the selection
/// reaches from their start, in drawn columns. A selection of indented
/// lines is drawn and copied as if they stood at the edge, their indents
/// among them kept (the owner on 2026-11-22: «выделяй и копируй без общего
/// отступа»).
Map<int, int> mdCommonIndents(MdLayout layout, MdSelection selection) {
  final indents = <int, int>{};
  if (selection.isEmpty) return indents;
  final nodes = _nodesOf(layout.doc, selection);
  if (nodes == null) return indents;
  final from = layout.topLineOf(nodes.$1);
  final to = layout.lastLineOf(nodes.$2);
  for (var i = from; i <= to; i++) {
    final line = layout.line(i);
    final own = mdOwnUnits(line);
    final code = _codeOf(layout, line, own.from);
    if (code == null) continue;
    var u = own.from;
    while (u < own.to && _codeSpace(layout, line, u)) {
      u++;
    }
    // A line of spaces, or one whose text the selection starts in, has no
    // say in the indent.
    if (u >= own.to) continue;
    final first = line.sources[u];
    if (first < selection.start || first >= selection.end) continue;
    final indent = u - own.from;
    indents[code] = math.min(indents[code] ?? indent, indent);
  }
  return indents;
}

/// How [selection] takes the indent of [line], by [indents]
/// ([mdCommonIndents]): never its units from [MdScreenLine]'s own first to
/// [cut], the indent in common; always those from [cut] to [kept], the
/// rest of its indent, when the selection takes the line's text from its
/// start — the first line of a selection deeper than the lines after it
/// is copied as deep (the owner on 2026-11-22: «если в выделение включен
/// первый символ первой строки, то и на первой строке корректируй
/// выделение, когда уровень вложенности повышается»). Both are the line's
/// own first unit for a line not of code.
({int cut, int kept}) mdIndentSpan(
  MdLayout layout,
  MdScreenLine line,
  Map<int, int> indents,
  MdSelection selection,
) {
  final from = mdOwnUnits(line).from;
  final code = _codeOf(layout, line, from);
  if (code == null) return (cut: from, kept: from);
  final indent = indents[code] ?? 0;
  var u = from;
  while (u < from + indent &&
      u < line.text.length &&
      _codeSpace(layout, line, u)) {
    u++;
  }
  final cut = u;
  while (u < line.text.length && _codeSpace(layout, line, u)) {
    u++;
  }
  final text = u < line.text.length ? line.sources[u] : -1;
  final kept = text >= 0 && selection.holds(text) ? u : cut;
  return (cut: cut, kept: kept);
}

/// The first and the last node [selection] reaches, or null for none. A
/// node reaches back to the end of the one before it, and the last one to
/// the text's end: the source look draws the lines between nodes, a
/// reference's definition among them, with the node after them.
(int, int)? _nodesOf(MdDoc doc, MdSelection selection) {
  int? first, last;
  final nodes = doc.nodes;
  for (var n = 0; n < nodes.length; n++) {
    final start = n == 0 ? 0 : nodes[n - 1].end;
    final end = n + 1 == nodes.length ? doc.text.length : nodes[n].end;
    if (end > selection.start - 1 && start < selection.end) {
      first ??= n;
      last = n;
    }
    if (start >= selection.end) break;
  }
  return first == null ? null : (first, last!);
}

/// Whether the text look dropped a space of [node]'s words between the
/// characters at [from] and [to], a line wrapped there: with marks after
/// it, `cd **ef**`, the space is not the character before [to].
bool _spaceBetween(MdLayout layout, int node, int from, int to) {
  if (layout.look != MdLook.text) return false;
  for (final run in mdRuns(layout.doc, node)) {
    if (run.sources.isEmpty || run.sources.last <= from) continue;
    if (run.sources.first >= to) break;
    for (var i = 0; i < run.sources.length; i++) {
      final source = run.sources[i];
      if (source > from && source < to && run.text[i].trim().isEmpty) {
        return true;
      }
    }
  }
  return false;
}

/// What a selection copies as the view shows it: drawn characters whose
/// [MdLayout.sourceNear] is inside it, wraps joined back, lines by `\n`.
///
/// What the view adds is copied when it is painted ([mdTaken]): an item's
/// indent and a table's frames when the selection runs over them, a quote's
/// bars and a message's marks by what it starts on ([MdStart]). A wrapped
/// line joins the one before by the space it was wrapped at, or
/// by nothing where a word was cut; a table's lines stay as drawn.
String mdCopyShown(MdLayout layout, MdSelection selection) {
  if (selection.isEmpty) return '';
  final nodes = _nodesOf(layout.doc, selection);
  if (nodes == null) return '';
  final (first, last) = nodes;
  final from = layout.topLineOf(first);
  final to = layout.lastLineOf(last);
  final text = layout.doc.text;
  final indents = mdCommonIndents(layout, selection);
  final out = <String>[];
  var before = mdSourceBefore(layout, from);
  var started = false;
  // The last character copied: a space a line was wrapped after is drawn
  // there already, as code's are.
  var copied = -1;
  // An item's marker copied beside its picture, and the column past it: its
  // caption goes on after it.
  ({int node, int column})? marked;
  for (var i = from; i <= to; i++) {
    final line = layout.line(i);
    // Kept under a line for what stands over the text ([MdLayout.rooms]),
    // or before a frame's words, its mark's line apart ([MdFrame.room]).
    if (line.room || line.frameRoom && !mdRoomHead(line)) continue;
    final kept = StringBuffer();
    var lead = true;
    var firstSource = -1;
    var last = copied;
    var any = false;
    final over = before;
    final taken = mdTaken(layout, i, selection, indents, before);
    before = taken.before;
    final captions = marked?.node == line.node;
    for (var u = 0; u < line.text.length; u++) {
      if (!taken.units[u]) continue;
      final source = line.sources[u];
      if (source >= 0 && firstSource < 0) firstSource = source;
      any = true;
      // A wrap goes on the line before it, what leads it left out; the
      // first line copied has none, and keeps its mark and its bars.
      if (lead &&
          source < 0 &&
          (line.continues || captions) &&
          line.table == null &&
          started) {
        continue;
      }
      lead = false;
      kept.write(line.text[u]);
      if (source >= 0) last = source;
    }
    if (line.picture) {
      if (firstSource >= 0) {
        out.add('$kept');
        copied = last;
        started = true;
        final end = line.sources.lastIndexWhere((source) => source >= 0);
        marked = (node: line.node, column: line.columns[end] + 1);
      }
      continue;
    }
    if (!any &&
        line.table == null &&
        !mdRoomHead(line) &&
        line.sources.every((source) => source < 0)) {
      if (started && over != null && selection.holds(over)) out.add('');
      continue;
    }
    if (!any) continue;
    if (marked case (:final column, node: _)? when captions) {
      marked = null;
      final start = line.columns[line.sources.indexOf(firstSource)];
      out.last = '${out.last}${' ' * math.max(1, start - column)}$kept';
      copied = last;
      continue;
    }
    if (started && line.continues && line.table == null && out.isNotEmpty) {
      final gap =
          firstSource > 0 &&
              firstSource - 1 > copied &&
              (text[firstSource - 1].trim().isEmpty ||
                  _spaceBetween(layout, line.node, copied, firstSource))
          ? ' '
          : '';
      out.last = '${out.last}$gap$kept';
    } else {
      out.add('$kept');
    }
    copied = last;
    started = true;
  }
  while (out.isNotEmpty && out.last.isEmpty) {
    out.removeLast();
  }
  return out.join('\n');
}

/// The source between the selection's ends, widened to whole marks it
/// cuts ([MdRun.wraps]), a picture's where it ends on one; from a node's
/// first character, its marks before it too (`#`, `- `, `>`, a fence), to
/// its last, those after it; a table's rows whole.
String mdCopyMarkdown(MdLayout layout, MdSelection selection) {
  final (from, to) = _markdownOf(layout, selection);
  return layout.doc.text.substring(from, to);
}

/// What a selection is quoted as ([mdQuote]): the markdown it copies, each
/// entry of the page ([MdFrame]) by itself, a blank line between two, without
/// what nobody said there ([MdFrame.unsaid]). Empty when it holds nothing
/// else.
String mdQuoted(MdLayout layout, MdSelection selection) {
  final MdSelection(:start, :end) = selection;
  final frames = layout.doc.frames;
  final said = <String>[];
  // The words from [from] to the next that are not, or to the entry's end.
  var from = start;
  void take(int to) {
    if (to <= from) return;
    if (_quotedPart(layout, from, math.min(to, end)) case final part
        when part.isNotEmpty) {
      said.add(part);
    }
  }

  for (final (index, frame) in frames.indexed) {
    final until = index + 1 < frames.length
        ? frames[index + 1].start
        : layout.doc.text.length;
    if (until <= start) continue;
    if (frame.start >= end) break;
    for (final own in frame.unsaid) {
      if (own.end <= from || own.start >= end) continue;
      take(own.start);
      from = own.end;
    }
    if (from >= end) break;
    take(until);
    from = math.max(from, until);
  }
  if (frames.isEmpty) take(end);
  return mdQuote(said.join('\n\n'));
}

/// The markdown between [start] and [end], of one entry: as
/// [mdCopyMarkdown] has it, but a piece of a block of code between its
/// fences and as far in as its lines stand, a piece of a quote behind its
/// bars, which a part of a line leaves behind, and one item of a list as its
/// words: alone it is no list.
String _quotedPart(MdLayout layout, int start, int end) {
  final doc = layout.doc;
  final text = doc.text;
  final chosen = start;
  while (start < end && text[start].trim().isEmpty) {
    start++;
  }
  while (end > start && text[end - 1].trim().isEmpty) {
    end--;
  }
  if (start == end) return '';
  var (from, to) = _markdownOf(layout, MdSelection(start, end));
  final nodes = _nodesOf(doc, MdSelection(from, to));
  if (nodes == null) return text.substring(from, to);
  final first = doc.nodes[nodes.$1], last = doc.nodes[nodes.$2];
  final line = _lineOf(doc, from);
  final bars = mdQuoteBars(doc.sourceLines[line], most: first.quotes).end;
  if (first.kind == MdNodeKind.code && first.start < from) {
    // The indent of its first line goes with it when it was chosen too, or
    // when lines follow, which keep theirs.
    final words = doc.lineStarts[line] + bars;
    if (words < from &&
        text.substring(words, from).trim().isEmpty &&
        (chosen < from || _lineOf(doc, end - 1) > line)) {
      from = doc.lineStarts[line];
    }
  }
  var part = text.substring(from, to);
  if (first == last && first.item != null && from == first.start) {
    part = part
        .replaceFirstMapped(_itemMark, (mark) => mark[1]!)
        .replaceAllMapped(_itemIndent, (indent) => indent[1]!);
  }
  final into = math.min(from - doc.lineStarts[line], bars);
  part = '${doc.sourceLines[line].substring(0, into)}$part';
  if (first.kind == MdNodeKind.code && first.start < from && from < first.end) {
    part = '${doc.sourceLines[first.firstLine]}\n$part';
  }
  if (last.kind == MdNodeKind.code && last.start < to && to < last.end) {
    final open = doc.sourceLines[last.firstLine];
    final marks = _fenceMarks.firstMatch(open);
    if (marks != null) {
      part = '$part\n${open.substring(0, marks.start)}${marks[0]}';
    }
  }
  return part;
}

/// What an item of a list starts with, after the bars of its quote, and how
/// far in its next lines stand.
final _itemMark = RegExp(
  r'^((?: {0,3}>[ \t]?)*)[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t]+)?',
);
final _itemIndent = RegExp(r'(\n(?: {0,3}>[ \t]?)*)[ \t]+');

final _fenceMarks = RegExp('`{3,}|~{3,}');

/// What breaks a line for any who read one: of Dart's, of Swift's and of
/// JavaScript's. Each line of a quote has its `>`: the tracker takes one
/// without it for the owner's own words.
final _lineBreak = RegExp(r'\r\n|[\n\v\f\r\u0085\u2028\u2029]');

/// [markdown] as a quote: a `>` before each of its lines, the spaces they
/// end with gone, which a page breaks its lines by and a field does not
/// show. Empty for none.
String mdQuote(String markdown) {
  final said = markdown.trim();
  if (said.isEmpty) return '';
  return said
      .split(_lineBreak)
      .map((line) => line.trimRight())
      .map((line) => line.isEmpty ? '>' : '> $line')
      .join('\n');
}

/// The ends of [mdCopyMarkdown]'s source.
(int, int) _markdownOf(MdLayout layout, MdSelection selection) {
  if (selection.isEmpty) return (0, 0);
  final doc = layout.doc;
  var start = selection.start, end = selection.end;
  var changed = true;
  while (changed) {
    changed = false;
    final nodes = _nodesOf(doc, MdSelection(start, end));
    if (nodes == null) break;
    for (var n = nodes.$1; n <= nodes.$2; n++) {
      final node = doc.nodes[n];
      var from = start, to = end;
      if (node.kind == MdNodeKind.table) {
        if (from > node.start && from < node.end) {
          from = doc.lineStarts[_lineOf(doc, from)];
        }
        if (to > node.start && to < node.end) {
          final line = _lineOf(doc, to - 1);
          to = doc.lineStarts[line] + doc.sourceLines[line].length;
        }
      } else {
        for (final run in mdRuns(doc, n)) {
          if (run.sources.isEmpty) continue;
          // An end at a caption's first character is one put on its picture
          // ([mdCaretAt]), whose marks open before it: they go whole.
          final past = run.picture == null
              ? run.sources.first >= to
              : run.sources.first > to;
          if (past || run.sources.last < from) continue;
          for (final wrap in run.wraps) {
            if (wrap.start < to &&
                wrap.end > from &&
                !(from <= wrap.start && wrap.end <= to)) {
              from = math.min(from, wrap.start);
              to = math.max(to, wrap.end);
            }
          }
        }
        final content = node.content;
        final head = content.isEmpty ? node.end : content.first.start;
        final tail = content.isEmpty ? node.start : content.last.end;
        if (from > node.start && from <= head) from = node.start;
        if (to >= tail && to < node.end) to = node.end;
      }
      if (from != start || to != end) {
        start = from;
        end = to;
        changed = true;
      }
    }
  }
  return (start, end);
}

int _lineOf(MdDoc doc, int source) {
  final starts = doc.lineStarts;
  var low = 0, high = starts.length - 1;
  while (low < high) {
    final middle = (low + high + 1) >> 1;
    if (starts[middle] <= source) {
      low = middle;
    } else {
      high = middle - 1;
    }
  }
  return low;
}
