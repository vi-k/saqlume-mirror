import 'md_doc.dart';
import 'md_inline.dart';
import 'md_text.dart' show mdCellRanges;

/// The places of [query] in [doc] as [look] draws it, in the source and in
/// reading order: what ⌘F finds in a file's tab and on History's page (the
/// owner's word of 2026-11-19: «нужно добавить поиск по Cmd-F в открытых
/// файлах и в истории»).
///
/// The text look is searched as it reads, its marks gone: `**a** b` is
/// found by `a b`, a soft break is a space, a table's cell is searched on
/// its own. The source look is searched as written. Case is not told apart.
/// A match never runs from one node, or one cell, into the next.
List<MdRange> mdFind(MdDoc doc, MdLook look, String query) {
  if (query.isEmpty) return const [];
  final needle = _folded(query);
  final found = <MdRange>[];
  for (final hay in _haysOf(doc, look)) {
    final text = hay.folded;
    final sources = hay.sources;
    var at = text.indexOf(needle);
    while (at >= 0) {
      final end = at + needle.length;
      found.add(
        sources == null
            ? (start: at, end: end)
            : (start: sources[at], end: sources[end - 1] + 1),
      );
      at = text.indexOf(needle, end);
    }
  }
  found.sort((a, b) => a.start != b.start ? a.start - b.start : a.end - b.end);
  return found;
}

/// The index of the match in [found] that holds [source]; null when none
/// does. [found] is in order and its matches apart, as [mdFind] gives them.
int? mdFoundAt(List<MdRange> found, int source) {
  var low = 0, high = found.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (found[middle].start <= source) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  if (low == 0) return null;
  return source < found[low - 1].end ? low - 1 : null;
}

/// The index of the first match in [found] that starts at [source] or after
/// it, the first one when none does; null when [found] is empty.
int? mdFoundFrom(List<MdRange> found, int source) {
  if (found.isEmpty) return null;
  var low = 0, high = found.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (found[middle].start < source) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low == found.length ? 0 : low;
}

/// The last of [found] that starts at [source] or before it, the last of
/// all when none does: where a search that goes up from [source] stops
/// first ([MdGridView.findsUp]); null when nothing was found.
int? mdFoundUpFrom(List<MdRange> found, int source) {
  if (found.isEmpty) return null;
  var low = 0, high = found.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (found[middle].start <= source) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low == 0 ? found.length - 1 : low - 1;
}

/// A text looked in: [folded] as [_folded] makes it, and each unit's source
/// offset; none when the text is the source itself.
typedef _Hay = ({String folded, List<int>? sources});

/// [doc]'s texts to look in for [look], kept by the doc: a query typed a
/// letter at a time looks in the same ones.
List<_Hay> _haysOf(MdDoc doc, MdLook look) =>
    doc.cache.whole((#find, look), () {
      if (look == MdLook.source) {
        return <_Hay>[(folded: _folded(doc.text), sources: null)];
      }
      final hays = <_Hay>[];
      void add(List<MdRun> runs) {
        if (runs.isEmpty) return;
        final text = StringBuffer();
        final sources = <int>[];
        for (final run in runs) {
          // A file's name in the place of a caption is no word of the text.
          if (run.standIn) continue;
          text.write(run.text);
          sources.addAll(run.sources);
        }
        if (sources.isEmpty) return;
        hays.add((folded: _folded('$text'), sources: sources));
      }

      for (final (index, node) in doc.nodes.indexed) {
        switch (node.kind) {
          case MdNodeKind.rule:
            break;
          case MdNodeKind.table:
            final table = node.table!;
            for (var row = 0; row <= table.rows.length; row++) {
              final at = table.firstLine + (row == 0 ? 0 : row + 1);
              if (at >= doc.sourceLines.length) break;
              final line = doc.sourceLines[at];
              final start = doc.lineStarts[at];
              for (final cell in mdCellRanges(line)) {
                add(
                  mdInlineRuns(
                    line.substring(cell.start, cell.end),
                    [for (var i = cell.start; i < cell.end; i++) start + i],
                    references: doc.references,
                    numbers: doc.numbers,
                    pictures: doc.pictures,
                  ),
                );
              }
            }
          case MdNodeKind.paragraph || MdNodeKind.heading || MdNodeKind.code:
            add(mdRuns(doc, index));
        }
      }
      return hays;
    }) as List<_Hay>;

/// [text] as ⌘F looks in it: lowercased unit for unit, every unit at its
/// place ([_folded]).
String mdFold(String text) => _folded(text);

/// [text] lowercased unit for unit: a letter whose lowercase is longer, as
/// `İ`'s is, stays as it is, so that every unit keeps its place.
String _folded(String text) {
  final lower = text.toLowerCase();
  if (lower.length == text.length) return lower;
  final out = StringBuffer();
  for (final unit in text.codeUnits) {
    final one = String.fromCharCode(unit);
    final low = one.toLowerCase();
    out.write(low.length == 1 ? low : one);
  }
  return '$out';
}
