import 'dart:math' as math;

import 'md_doc.dart';
import 'md_inline.dart';
import 'md_layout.dart';

/// Two places of the source, carets between its characters: [base] where
/// a press put it, [extent] where the drag took it. Held in the source, a
/// selection outlives a new width and lines gone out of view.
final class MdSelection {
  const MdSelection(this.base, this.extent, {this.bars = false});

  final int base, extent;

  /// Whether it starts on a quote's bar rather than on its words
  /// ([mdOnBars]): then the bars of the quotes it takes are painted and
  /// copied with it, and neither when it starts on words. The owner's words
  /// of 2026-12-27: «если копирование начинается с |, то и выделять
  /// и копировать вместе с |. а если с текста, то выделять и копировать
  /// без |».
  final bool bars;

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
      other.bars == bars;

  @override
  int get hashCode => Object.hash(base, extent, bars);

  @override
  String toString() => 'MdSelection($base, $extent${bars ? ', bars' : ''})';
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

/// The units of [line] outside a table that a selection may take: from its
/// first character to its last, not what the view draws before them — a
/// frame's mark, a quote's bar, a continued line's indent — nor after them,
/// a frame's time on the right. TODO.md, the owner's, «в истории выделение
/// сейчас выделяет и левые отступы», and the owner's word of 2026-11-15,
/// «время в истории не надо выделять». A table's line, and a line of the
/// view's alone, whole.
({int from, int to}) mdOwnUnits(MdScreenLine line) {
  final whole = (from: 0, to: line.text.length);
  if (line.table != null) return whole;
  final from = line.sources.indexWhere((source) => source >= 0);
  if (from < 0) return whole;
  return (
    from: from,
    to: line.sources.lastIndexWhere((source) => source >= 0) + 1,
  );
}

/// Whether [column] of [line] is on its quote's bars or left of them: a
/// selection that starts there takes the bars ([MdSelection.bars]). The
/// space after the last bar is the words', where a press beside them goes.
bool mdOnBars(MdScreenLine line, double column) {
  final bars = line.bars;
  return bars != null && column < line.columns[bars.to - 1];
}

/// How a selection takes the units of a quote's line: none of those before
/// [lead], the blank a frame leads its lines with; the bars, up to [bars],
/// and what else the view draws before the words, up to [words], when it
/// goes with bars ([taken]); of a line of [blank] nothing but the bars.
typedef MdQuoteSpan = ({
  int lead,
  int from,
  int bars,
  int words,
  bool taken,
  bool blank,
});

/// How [selection] takes [line]; null on a line of no quote.
///
/// A selection that goes with bars ([MdSelection.bars]) takes those of each
/// line it holds a character of, its first line's too where a new width put
/// its start inside the line. A quote's blank line has no character: it goes
/// by its place in the source ([MdScreenLine.blankAt]).
MdQuoteSpan? mdQuoteSpan(MdScreenLine line, MdSelection selection) {
  final bars = line.bars;
  if (bars == null) return null;
  final words = line.sources.indexWhere((source) => source >= 0);
  final blankAt = line.blankAt;
  final blank = blankAt != null;
  final held = blankAt != null
      ? selection.holds(blankAt)
      : line.sources.any((source) => source >= 0 && selection.holds(source));
  final marked = line.text.substring(0, bars.from).trim().isNotEmpty;
  return (
    lead: marked && !blank ? 0 : bars.from,
    from: bars.from,
    bars: bars.to,
    words: blank ? bars.to : words,
    taken: selection.bars && held,
    blank: blank,
  );
}

/// Whether a selection takes unit [u] of a line by its [quote]; null when
/// the quote has no say in it.
bool? mdQuoteTakes(MdQuoteSpan? quote, int u) => switch (quote) {
  null => null,
  _ when u < quote.lead => false,
  _ when u < quote.from => null,
  _ when u < quote.bars => quote.taken,
  _ when quote.blank => false,
  _ when quote.taken && u < quote.words => true,
  _ => null,
};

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
      ? MdSelection(start, end, bars: selection.bars)
      : MdSelection(end, start, bars: selection.bars);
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
/// bars, after it from past them.
int mdCaretAt(MdLayout layout, int line, double column) {
  final at = layout.line(line);
  if (at.blankAt case final blank?) {
    return mdOnBars(at, column) ? blank : blank + 1;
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
/// What the view adds is copied when the selection runs over it
/// ([mdHolds]): an item's indent, a table's frames; a quote's bars when it
/// starts on one ([MdSelection.bars]). A
/// wrapped line joins the one before by the space it was wrapped at, or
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
  for (var i = from; i <= to; i++) {
    final line = layout.line(i);
    // Kept under a line for what stands over the text ([MdLayout.rooms]).
    if (line.room) continue;
    final kept = StringBuffer();
    var lead = true;
    var firstSource = -1;
    var last = copied;
    var any = false;
    final after = mdSourcesAfter(layout, i);
    // Its frame's time stays out; its mark in, as Claude Code's are.
    final own = mdOwnUnits(line).to;
    // The indent its code has in common with the lines around stays out,
    // a deeper first line's own goes with it.
    final indentFrom = mdOwnUnits(line).from;
    final indent = mdIndentSpan(layout, line, indents, selection);
    final quote = mdQuoteSpan(line, selection);
    for (var u = 0; u < line.text.length; u++) {
      final source = line.sources[u];
      if (source >= 0) before = source;
      final mark = mdBeforeIn(layout, line, before);
      final byQuote = mdQuoteTakes(quote, u);
      final inside =
          byQuote ??
          u < own &&
              !(u >= indentFrom && u < indent.cut) &&
              (u >= indent.cut && u < indent.kept ||
                  mdHolds(selection, mark, source, after[u]));
      if (!inside) continue;
      if (source >= 0 && firstSource < 0) firstSource = source;
      any = true;
      // A wrap goes on the line before it, what leads it left out; the
      // first line copied has none, and keeps its bars.
      if (lead &&
          source < 0 &&
          line.continues &&
          line.table == null &&
          (started || byQuote == null)) {
        continue;
      }
      lead = false;
      kept.write(line.text[u]);
      if (source >= 0) last = source;
    }
    if (line.text.isEmpty || !any && (quote?.blank ?? false)) {
      if (started && before != null && selection.holds(before)) out.add('');
      before = line.blankAt ?? before;
      continue;
    }
    if (!any) continue;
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
    before = line.blankAt ?? before;
    started = true;
  }
  while (out.isNotEmpty && out.last.isEmpty) {
    out.removeLast();
  }
  return out.join('\n');
}

/// The source between the selection's ends, widened to whole marks it
/// cuts ([MdRun.wraps]); from a node's first character, its marks before
/// it too (`#`, `- `, `>`, a fence), to its last, those after it; a
/// table's rows whole.
String mdCopyMarkdown(MdLayout layout, MdSelection selection) {
  if (selection.isEmpty) return '';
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
          if (run.sources.first >= to || run.sources.last < from) continue;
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
  return doc.text.substring(start, end);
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
