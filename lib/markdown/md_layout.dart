import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xterm2/core.dart' show unicodeV11;

import 'md_ansi.dart';
import 'md_cuts.dart';
import 'md_doc.dart';
import 'md_inline.dart';
import 'md_text.dart';

/// Where a table's drawn line stands: frames, the header, a body row.
enum MdTableEdge { top, header, rule, body, bottom }

/// A column of a drawn table line, in columns of the line: from its left
/// frame to its right one, and its text.
typedef MdTableColumn = ({int start, int end, int textStart, int textEnd});

/// What a drawn line of a table is.
final class MdTableLine {
  const MdTableLine(this.edge, this.row, this.columns);

  final MdTableEdge edge;

  /// 0 the header, rows from 1; -1 a frame; a rule the row over it, 0 the
  /// header's.
  final int row;
  final List<MdTableColumn> columns;
}

/// The blank lines [MdLayout.pictureRows] keeps for a node's pictures, and
/// whether its [words], their captions, are drawn under them.
typedef MdPictureRows = ({int rows, bool words});

/// The columns the bars of [node]'s quotes and its item's indent take before
/// its words in the text look.
int mdPrefixOf(MdNode node) => 2 * node.quotes + node.indent;

/// A line of the screen: its text with, per UTF-16 unit, the column it is
/// drawn at, the source offset it came from (-1 for what the view adds:
/// frames, bars, indents) and its [MdInk] bits.
final class MdScreenLine {
  const MdScreenLine({
    required this.node,
    required this.text,
    required this.columns,
    required this.sources,
    required this.inks,
    required this.width,
    this.continues = false,
    this.table,
    this.ground = MdGround.none,
    this.room = false,
    this.frameRoom = false,
    this.picture = false,
    this.bars,
    this.blankAt,
    this.frame,
  });

  /// The node it is drawn for.
  final int node;
  final String text;
  final List<int> columns;
  final List<int> sources;
  final List<int> inks;

  /// How many columns it takes.
  final int width;

  /// Whether it is a wrap of the line before it.
  final bool continues;
  final MdTableLine? table;

  /// What it stands on, all of its width: its frame's ground
  /// ([MdFrame.ground], [MdGround]).
  final int ground;

  /// Whether it is one of the blank lines kept under a source line
  /// ([MdLayout.rooms]): nothing of the text, and [continues], as it is of
  /// that line.
  final bool room;

  /// Whether it is one of the blank lines a frame keeps before its words
  /// ([MdFrame.room]), the first of them, with its mark and its time, too:
  /// nothing of the text.
  final bool frameRoom;

  /// Whether it is one of the blank lines its node's pictures stand on
  /// ([MdLayout.pictureRows]): the quote's bars and, on the first of them,
  /// the item's marker, and nothing else of the text.
  final bool picture;

  /// The units of a quote's bars before its words, the space after each
  /// among them; null on a line of no quote.
  final ({int from, int to})? bars;

  /// Where a quote's line with nothing but its bars stands in the source:
  /// a character of its own there, the `>` of a lone one; null on any other
  /// line. None of its units has a source to tell it by.
  final int? blankAt;

  /// What of it is its frame's ([MdFrame]); null out of one, and on a line
  /// with nothing drawn.
  final MdFrameUnits? frame;
}

/// The units of a line that are its frame's: its [mark], none but on its
/// first line, among the [lead] before its own; its aside from [aside] on,
/// the line's end when it has none. [start] is where the frame's parts start
/// in the source.
typedef MdFrameUnits = ({int mark, int lead, int aside, int start});

/// A [MdDoc] laid out in screen lines [columns] wide, each line built for
/// its node when it is asked for.
///
/// How many lines a node takes is counted on construction from the node's
/// runs, without building its lines; [at] recounts for another width and
/// keeps the runs the doc holds, its last used ones ([MdDocCache]).
///
/// The [MdLook.source] look draws the source line for line, every mark in
/// it and quiet: a line of text wraps at the width, a table is aligned
/// ([mdRow]) and code is as written, neither wrapped, scrolled sideways
/// when wider. A node draws the lines before it since the node before
/// (blank ones, a link's definition), the last node the lines after it.
///
/// Counting reads every node's inline marks, and a long conversation's
/// took half a second: «последнее время стало очень долго происходить
/// переключение на другую сессию» (the owner's TODO.md, 2026-11-15). So a
/// layout given [atLeast] counts from the end, a frame of the text look
/// ([MdDoc.frames]) at a time, until it has that many lines, and the frames
/// above wait for [countMore]: the lines are numbered from the first one
/// counted, and the ones counted later stand above them. A frame is counted
/// whole, as its first lines stop before its aside. The source look, a
/// file's, read from its start, counts down from its first node instead,
/// one at a time, and the nodes below wait: a long log held the window
/// counting its every line (20 MB, 3 s). So does the text look of a doc
/// without frames read from its start ([fromStart]), a markdown file's: as
/// it counted from the end, and a doc without frames is all before its first
/// frame, it counted the whole file before its first lines showed
/// (`docs/architecture.md`, 1.4 s on a debug build; task 302). Without
/// [atLeast] it counts all at once. Asking for a node not counted yet ([firstLineOf], [topLineOf],
/// [placeOf]) counts up to it, then tells [onGrown].
final class MdLayout {
  MdLayout(
    this.doc, {
    required MdLook look,
    required this.columns,
    int? atLeast,
    this.startLines = 0,
    this.fromStart = false,
    this.rooms = const {},
    this.pictureRows = const {},
  }) : assert(
         rooms.isEmpty || look != MdLook.text,
         'The lines of the source look alone are source lines',
       ),
       assert(
         pictureRows.isEmpty || look == MdLook.text,
         'The text look alone shows pictures',
       ),
       look = look == MdLook.changes ? MdLook.source : look {
    final frames = look == MdLook.text ? doc.frames : const <MdFrame>[];
    var frame = -1;
    for (final node in doc.nodes) {
      while (frame + 1 < frames.length &&
          frames[frame + 1].start <= node.start) {
        frame++;
      }
      _frameOf.add(frame);
    }
    final count = doc.nodes.length;
    _gaps = List.filled(count, 0);
    _narrow = List.filled(count, 0);
    _fromEnd = List.filled(count + 1, 0);
    _first = count;
    _down =
        atLeast != null &&
        (look == MdLook.source || fromStart && doc.frames.isEmpty);
    _before = List.filled(_down ? count + 1 : 0, 0);
    if (_down) {
      while (_last < count && lineCount < atLeast!) {
        _countDown();
      }
    } else if (atLeast == null) {
      while (_first > 0) {
        _countFrame();
      }
    } else {
      while (_first > 0 && lineCount < atLeast) {
        _countFrame();
      }
    }
  }

  final MdDoc doc;

  /// How the doc is laid out: [MdLook.changes] as the source, its lines
  /// marked by the grid.
  final MdLook look;
  final int columns;

  /// Blank lines over the first node in the text look, its blank line
  /// before it as a node after another has one: a conversation's page
  /// starts a line down, «наверху сделай оступ в одну строку - и в беседе,
  /// и в задаче» (the owner, 2026-11-29).
  final int startLines;

  /// Whether the view reads the text from its start rather than from its
  /// end: a text look without frames then counts down, as the source look
  /// does.
  final bool fromStart;

  /// How many blank screen lines stand under each source line of the source
  /// look, by its number from 0: room for what the view lays over them, a
  /// comment on the line (task 382). They are counted as the line's own, so
  /// that every place in the text is where it is drawn.
  final Map<int, int> rooms;

  /// The blank lines kept in the text look for the pictures of a node, by
  /// its number: after the blank line before it and before its words, its
  /// own as they are (task 517). A node of pictures not here is drawn by
  /// its captions.
  final Map<int, MdPictureRows> pictureRows;

  /// Told when a node asked for counted the frames above: the lines shown
  /// moved down by what they took.
  void Function()? onGrown;

  /// The first node counted; the ones before it wait for [countMore].
  late int _first;

  /// Whether the nodes are counted from the first down, the ones after
  /// [_last] waiting for [countMore]; the lines [_before] each.
  late final bool _down;
  var _last = 0;
  late final List<int> _before;

  /// How many lines each node and the nodes after it take, its blank line
  /// before it counted; 0 past the last.
  late final List<int> _fromEnd;
  final _built = <int, List<MdScreenLine>>{};
  final _tables = <int, _TableShape>{};

  /// The lines drawn before each node: its blank line in the text look,
  /// the source lines before it in the source look.
  late final List<int> _gaps;

  /// The source look's nodes with a line wider than [columns].
  final _wide = <int>{};

  /// Each node's frame in [MdDoc.frames]; -1 for none.
  final _frameOf = <int>[];

  /// How many of each node's first lines stop before its frame's aside.
  late final List<int> _narrow;

  /// The lines counted so far: all of them once [complete].
  int get lineCount => _down ? _before[_last] : _fromEnd[_first];

  /// Whether every node is counted.
  bool get complete => _down ? _last == doc.nodes.length : _first == 0;

  /// Whether the nodes waiting are below the ones counted, the source
  /// look's, rather than above them.
  bool get countsDown => _down;

  /// Grows by the lines counted above the ones there were, by which those
  /// moved down: by every line counted but when counting down, which adds
  /// them below.
  int get linesAbove => _down ? 0 : lineCount;

  /// Counts the frames above the ones counted, the nearest first, or the
  /// nodes below them when counting down, for about [budget] and at least
  /// one; the lines they added.
  int countMore(Duration budget) {
    if (complete) return 0;
    final before = lineCount;
    final watch = Stopwatch()..start();
    do {
      _down ? _countDown() : _countFrame();
    } while (!complete && watch.elapsed < budget);
    return lineCount - before;
  }

  /// Counts every node not counted yet, telling [onGrown] when it counted
  /// any: for End in a view counting down, whose end is still to be found.
  void countAll() {
    if (complete) return;
    while (!complete) {
      _down ? _countDown() : _countFrame();
    }
    onGrown?.call();
  }

  /// Counts up to the node that holds [source] or comes after it, without
  /// telling [onGrown]: for the one laying the view out, which moves its
  /// lines itself.
  void reachSource(int source) {
    final nodes = doc.nodes;
    if (_down) {
      while (_last < nodes.length &&
          (_last == 0 || nodes[_last - 1].end <= source)) {
        _countDown();
      }
      return;
    }
    while (_first > 0 && nodes[_first - 1].end > source) {
      _countFrame();
    }
  }

  /// Counts up to [node], telling [onGrown] when it counted anything.
  void _reach(int node) {
    if (_down) {
      if (node < _last) return;
      while (_last <= node) {
        _countDown();
      }
    } else {
      if (node >= _first) return;
      while (_first > node) {
        _countFrame();
      }
    }
    onGrown?.call();
  }

  /// Counts the node after the ones counted down: the source look's, or
  /// the text look's of a doc without frames, whose node takes its blank
  /// line before it and its own lines, no aside beside them.
  void _countDown() {
    final node = _last;
    if (look == MdLook.text) {
      final gap = node == 0
          ? startLines
          : doc.nodes[node].gapBefore
          ? 1
          : 0;
      _gaps[node] = gap;
      _before[node + 1] = _before[node] + gap + _count(node);
      _last++;
      return;
    }
    final range = _sourceRange(node);
    final gap = _sourceCount(node, range.from, range.own);
    _gaps[node] = gap;
    _before[node + 1] =
        _before[node] + gap + _sourceCount(node, range.own, range.to);
    _last++;
  }

  /// Counts the frame before the nodes counted: its nodes from the first,
  /// as a frame's first lines depend on the lines before them in it. Before
  /// the first frame and without frames, every node left; in the source
  /// look, one node.
  void _countFrame() {
    var start = _first - 1;
    if (look == MdLook.text) {
      while (start > 0 && !_opens(start)) {
        start--;
      }
    }
    final spans = <int>[];
    var line = 0;
    // The first line of the frame being drawn.
    var top = 0;
    for (var node = start; node < _first; node++) {
      if (look == MdLook.source) {
        final range = _sourceRange(node);
        final gap = _sourceCount(node, range.from, range.own);
        _gaps[node] = gap;
        spans.add(gap + _sourceCount(node, range.own, range.to));
      } else {
        final opens = _opens(node);
        final gap = node == 0
            ? startLines
            : opens
            ? (_frameAt(node)!.close ? 0 : 1)
            : doc.nodes[node].gapBefore
            ? 1
            : 0;
        _gaps[node] = gap;
        if (opens) top = line + gap;
        // The frame's room is the first node's, before its words.
        final room = opens ? _frameAt(node)!.room : 0;
        _narrow[node] = _asideRoom(node) == 0
            ? 0
            : math.max(0, 2 - (line + gap + room - top));
        final span = gap + room + _count(node);
        spans.add(span);
        line += span;
      }
    }
    for (var node = _first - 1; node >= start; node--) {
      _fromEnd[node] = _fromEnd[node + 1] + spans[node - start];
    }
    _first = start;
  }

  /// The first line of [node], counted, its blank line before it with it.
  int _top(int node) => _down ? _before[node] : lineCount - _fromEnd[node];

  /// The drawn line at [index], built for its node on demand.
  MdScreenLine line(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final node = _nodeAt(index);
    return _linesOf(node)[index - _top(node)];
  }

  /// The first drawn line of [node], after the blank line before it.
  int firstLineOf(int node) {
    _reach(node);
    return _top(node) + _gap(node);
  }

  /// The last line drawn for [node] with what stands after it before the
  /// next node's words, its blank line: the line before the next node's
  /// first drawn line, the last line for the last node. Counts up to it:
  /// a selection to the end of a text counted down ends at its last line,
  /// not at the last line counted so far.
  int lastLineOf(int node) {
    if (node + 1 < doc.nodes.length) return firstLineOf(node + 1) - 1;
    _reach(node);
    return lineCount - 1;
  }

  /// The first line drawn for [node] with the lines before it: the blank
  /// line in the text look, the source lines in the source one.
  int topLineOf(int node) {
    _reach(node);
    return _top(node);
  }

  /// The first drawn line of the node that holds [source] or comes after
  /// it, the line of the last node past them; 0 for one not counted yet,
  /// which is not counted for it, the end of the lines counted when they
  /// are counted down. No line is built: for a map of a long
  /// text, which asks for many.
  int lineOfNodeAt(int source) {
    if (doc.nodes.isEmpty) return 0;
    final node = _nodeOfSource(source);
    if (!_counted(node)) return _down ? lineCount : 0;
    return _top(node) + _gap(node);
  }

  /// Whether the line of the node at [source] is counted yet, so that
  /// [lineOfNodeAt] says where it is and not the edge it is set to till
  /// then: a map of the text leaves out what is not.
  bool countedAt(int source) =>
      doc.nodes.isEmpty || _counted(_nodeOfSource(source));

  /// Whether [node] is one of the doc's, its lines counted.
  bool counted(int node) => node < doc.nodes.length && _counted(node);

  bool _counted(int node) => _down ? node < _last : node >= _first;

  /// The node at source offset [source], or the first after it.
  int _nodeOfSource(int source) {
    final nodes = doc.nodes;
    var low = 0, high = nodes.length - 1;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (nodes[middle].end <= source) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  /// The line [lineOfNodeAt] says, less the blank line before its node:
  /// where what comes before that node ends.
  int topLineOfNodeAt(int source) {
    final first = lineOfNodeAt(source);
    final nodes = doc.nodes;
    if (first == 0 || nodes.isEmpty) return first;
    return first - _gap(_nodeAt(first));
  }

  /// A node drawn wider than [columns]: scrolled sideways. A code file's
  /// lines all are once one of them is.
  bool sideways(int node) => look == MdLook.source
      ? (doc.language != null ? _wide.isNotEmpty : _wide.contains(node))
      : doc.nodes[node].kind == MdNodeKind.table && _shape(node).sideways;

  /// The node whose sideways scroll [node] follows: its own, or a code
  /// file's first, as the file scrolls sideways as one.
  int sidewaysKey(int node) => doc.language != null ? 0 : node;

  /// The widest line of [node], counted already, in columns: how far it
  /// scrolls sideways. Kept: a table on its way asks at every frame.
  int widthOf(int node) =>
      _widths[node] ??= _linesOf(node)
          .fold(0, (widest, line) => math.max(widest, line.width));
  final _widths = <int, int>{};

  /// The widest line of a code file, in columns: how far it scrolls
  /// sideways.
  int get widest => _widest;
  var _widest = 0;

  /// The drawn line and unit of [source]; null when not drawn (a mark).
  ({int line, int unit})? placeOf(int source) {
    final node = _nodeOf(source);
    if (node == null) return null;
    _reach(node);
    final lines = _linesOf(node);
    for (var i = 0; i < lines.length; i++) {
      final unit = lines[i].sources.indexOf(source);
      if (unit >= 0) return (line: _top(node) + i, unit: unit);
    }
    return null;
  }

  /// The first and the last drawn character of source offsets [start] up to
  /// [end]; null when none is drawn. A space a line wrapped at is not: a
  /// match that began with it was not found again on the screen (the first
  /// review of task 445, finding 2).
  ({({int line, int unit}) first, ({int line, int unit}) last})? placesOf(
    int start,
    int end,
  ) {
    for (var from = start; from < math.max(start + 1, end); from++) {
      final first = placeOf(from);
      if (first == null) continue;
      for (var to = end - 1; to > from; to--) {
        if (placeOf(to) case final last?) return (first: first, last: last);
      }
      return (first: first, last: first);
    }
    return null;
  }

  /// The source offset a selection at [line], [column] stands for: the
  /// character's own, or the nearest one before it in reading order; 0
  /// when nothing stands before it.
  int sourceNear(int line, int column) {
    var at = this.line(line);
    var unit = -1;
    for (var u = 0; u < at.text.length; u++) {
      if (at.columns[u] > column) break;
      unit = u;
    }
    while (unit > 0 && at.columns[unit - 1] == at.columns[unit]) {
      unit--;
    }
    var index = line;
    while (true) {
      for (var u = unit; u >= 0; u--) {
        if (at.sources[u] >= 0) return at.sources[u];
      }
      if (index == 0) return 0;
      index--;
      at = this.line(index);
      unit = at.text.length - 1;
    }
  }

  /// The source offset [line] shows first: its first drawn character's, or
  /// the next line's when it draws none (a blank line, a frame); the start
  /// of its pictures' own source on a line of them; the last one drawn when
  /// no line after it draws any.
  int sourceAtLine(int line) {
    for (var index = line; index < lineCount; index++) {
      final drawn = this.line(index);
      for (final source in drawn.sources) {
        if (source >= 0) return source;
      }
      if (drawn.picture) return doc.nodes[drawn.node].start;
    }
    return lineCount == 0 ? 0 : sourceNear(lineCount - 1, columns);
  }

  /// The line that draws [source]; for a mark or the space between blocks,
  /// the first line drawn after it; the last line past the end; 0 above
  /// the lines counted, which are not counted for it, and the last one
  /// counted below them when they are counted down.
  int lineNear(int source) {
    if (!_down && _first > 0 && source < doc.nodes[_first].start) return 0;
    final nodes = doc.nodes;
    if (_down &&
        _last < nodes.length &&
        (_last == 0 || source >= nodes[_last - 1].end)) {
      return math.max(0, lineCount - 1);
    }
    for (var at = math.max(0, source); at < doc.text.length; at++) {
      final place = placeOf(at);
      if (place != null) return place.line;
      if (_picturedLine(at) case final line?) return line;
    }
    return math.max(0, lineCount - 1);
  }

  /// The first line of the pictures of the node at [source], a mark before
  /// their captions or anything of pictures drawn without them; null off
  /// pictures shown.
  int? _picturedLine(int source) {
    if (pictureRows.isEmpty) return null;
    final node = _nodeOf(source);
    final kept = node == null ? null : pictureRows[node];
    if (node == null || kept == null) return null;
    final words = mdRuns(doc, node).firstOrNull?.sources.firstOrNull;
    return !kept.words || words == null || source < words
        ? firstLineOf(node)
        : null;
  }

  /// The source line drawn line [index] is drawn for, in the source look:
  /// the one it starts, or the one it wraps when it [MdScreenLine.continues].
  /// A code file's line is its source line, never wrapped, but for the
  /// [rooms] over it.
  int sourceLineOf(int index) {
    assert(look == MdLook.source);
    if (doc.language != null && rooms.isEmpty) return index;
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final node = _nodeAt(index);
    final lines = _linesOf(node);
    var source = _sourceRange(node).from;
    for (var at = index - _top(node); at > 0; at--) {
      if (!lines[at].continues) source++;
    }
    return source;
  }

  /// The first and the last line source line [source] is drawn on, its
  /// [rooms] left out; null for one not there, or not counted yet, which is
  /// not counted for it.
  ({int first, int last})? linesOfSource(int source) {
    assert(look == MdLook.source);
    if (source < 0 || source >= doc.sourceLines.length || doc.nodes.isEmpty) {
      return null;
    }
    final node = _drawerOfLine(source);
    if (!_counted(node)) return null;
    final lines = _linesOf(node);
    var at = _sourceRange(node).from - 1;
    int? first, last;
    for (var i = 0; i < lines.length; i++) {
      if (!lines[i].continues) at++;
      if (at > source) break;
      if (at < source || lines[i].room) continue;
      last = i;
      first ??= i;
    }
    if (first == null || last == null) return null;
    return (first: _top(node) + first, last: _top(node) + last);
  }

  /// The first of the [rooms] under source line [source]; null when it has
  /// none, or is not counted yet.
  int? roomOf(int source) => (rooms[source] ?? 0) == 0
      ? null
      : switch (linesOfSource(source)) {
          final drawn? => drawn.last + 1,
          null => null,
        };

  /// The same doc and look at another width, its parsed runs reused.
  MdLayout at(int columns) => MdLayout(
    doc,
    look: look,
    columns: columns,
    startLines: startLines,
    rooms: rooms,
    pictureRows: pictureRows,
  );

  /// The counted node [line] is drawn for, the last one past the end.
  int nodeAt(int line) => _nodeAt(line);

  int _nodeAt(int line) {
    var low = _down ? 0 : _first;
    var high = _down ? _last - 1 : doc.nodes.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_top(middle) <= line) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// The node whose source holds [source], or null between nodes; in the
  /// source look, the node that draws its line.
  int? _nodeOf(int source) {
    if (look == MdLook.source) return _drawerOf(source);
    final nodes = doc.nodes;
    var low = 0, high = nodes.length - 1, found = -1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      if (nodes[middle].start <= source) {
        found = middle;
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    if (found < 0 || source >= nodes[found].end) return null;
    return found;
  }

  int _gap(int node) => _gaps[node];

  /// What the view draws before [node]'s own text, in columns.
  /// The columns before the words of [node] in the text look: its frame's
  /// lead, its quotes' bars and its item's indent.
  int leftOf(int node) => _leadOf(node) + mdPrefixOf(doc.nodes[node]);

  int _prefix(MdNode node) => mdPrefixOf(node);

  int _room(int index) =>
      math.max(1, columns - _leadOf(index) - _prefix(doc.nodes[index]));

  /// The frame [index] is drawn in; none in the source look.
  MdFrame? _frameAt(int index) =>
      _frameOf[index] < 0 ? null : doc.frames[_frameOf[index]];

  /// Whether [index] is the first node of its frame.
  bool _opens(int index) =>
      _frameOf[index] >= 0 &&
      (index == 0 || _frameOf[index - 1] != _frameOf[index]);

  /// The columns its frame's lead takes.
  int _leadOf(int index) => _frameAt(index) == null ? 0 : MdFrame.lead;

  /// The columns its frame's aside takes from its first lines, the space
  /// before it with it.
  int _asideRoom(int index) => switch (_frameAt(index)?.aside) {
    final aside? => aside.length + MdFrame.beforeAside,
    null => 0,
  };

  /// What [index] may take of a line across: less its frame's aside on its
  /// first lines, for a table or a rule all of it.
  int _across(int index) => math.max(
    1,
    columns - _leadOf(index) - (_narrow[index] > 0 ? _asideRoom(index) : 0),
  );

  int _count(int index) => switch (pictureRows[index]) {
    null => _countWords(index),
    (:final rows, :final words) => rows + (words ? _countWords(index) : 0),
  };

  int _countWords(int index) {
    final node = doc.nodes[index];
    return switch (node.kind) {
      MdNodeKind.rule => 1,
      MdNodeKind.table => _shape(index).lineCount,
      MdNodeKind.code => _wrap(
        _flowOf(index),
        _room(index),
        words: false,
        narrow: _narrow[index],
        narrowBy: _asideRoom(index),
      ),
      MdNodeKind.paragraph || MdNodeKind.heading => _wrap(
        _flowOf(index),
        _room(index),
        words: true,
        narrow: _narrow[index],
        narrowBy: _asideRoom(index),
        hang: _hangOf(index),
      ),
    };
  }

  /// How far in the lines a line of [index] wraps into stand past it
  /// ([MdFrame.hang]): none but in a paragraph.
  int _hangOf(int index) => doc.nodes[index].kind == MdNodeKind.paragraph
      ? _frameAt(index)?.hang ?? 0
      : 0;

  _Flow _flowOf(int index) => doc.cache.putIfAbsent((#flow, index), () {
    final node = doc.nodes[index];
    final frame = _frameAt(index);
    final flow = _Flow.of(
      mdRuns(doc, index),
      ink:
          switch (node) {
            MdNode(kind: MdNodeKind.heading, level: 1) =>
              MdInk.bold | MdInk.title,
            MdNode(kind: MdNodeKind.heading) => MdInk.bold,
            _ => 0,
          } |
          (frame?.ink ?? 0),
      code: node.kind == MdNodeKind.code,
      links: frame?.links ?? true,
    );
    if (frame == null || frame.spans.isEmpty) return flow;
    return _Flow(flow.text, flow.sources, [
      for (var i = 0; i < flow.inks.length; i++)
        flow.inks[i] | frame.spanInkAt(flow.sources[i]),
    ]);
  }) as _Flow;

  List<MdScreenLine> _linesOf(int index) {
    final kept = _built[index];
    if (kept != null) return kept;
    if (_built.length >= 512) _built.clear();
    if (look == MdLook.source) {
      return _built[index] = List.unmodifiable(_sourceLinesOf(index));
    }
    final node = doc.nodes[index];
    final ground = _frameAt(index)?.ground ?? MdGround.none;
    final lines = <MdScreenLine>[
      for (var at = 0; at < _gap(index); at++)
        MdScreenLine(
          node: index,
          text: '',
          columns: const [],
          sources: const [],
          inks: const [],
          width: 0,
          // Between two frames a plain line, in one its ground.
          ground: _opens(index) ? MdGround.none : ground,
        ),
    ];
    // The frame's room, its mark and aside on the first of its lines.
    final room = _opens(index) ? _frameAt(index)!.room : 0;
    for (var at = 0; at < room; at++) {
      final line = _Line(index, ground: ground, frameRoom: true);
      if (at == 0) {
        _enter(line, index, first: true, room: true);
        _leave(line, index, first: true, room: true);
      }
      lines.add(line.done());
    }
    switch (node.kind) {
      case MdNodeKind.rule:
        final line = _Line(index, ground: ground);
        _enter(line, index, first: true);
        line.add('─' * _across(index), node.start, MdInk.quiet);
        _leave(line, index, first: true);
        lines.add(line.done());
      case MdNodeKind.table:
        _drawTable(index, lines);
      case MdNodeKind.code || MdNodeKind.paragraph || MdNodeKind.heading:
        final flow = _flowOf(index);
        final hang = _hangOf(index);
        var first = true;
        final pictures = pictureRows[index];
        for (var at = 0; at < (pictures?.rows ?? 0); at++) {
          final line = _Line(index, ground: ground, picture: true);
          _enter(line, index, first: first);
          _lead(line, index, node, first);
          _leave(line, index, first: first);
          first = false;
          lines.add(line.done());
        }
        if (!(pictures?.words ?? true)) break;
        _wrap(
          flow,
          _room(index),
          words: node.kind != MdNodeKind.code,
          narrow: _narrow[index],
          narrowBy: _asideRoom(index),
          hang: hang,
          emit: (from, to, continues) {
            final line = _Line(index, continues: continues, ground: ground);
            _enter(line, index, first: first);
            _lead(line, index, node, first);
            if (continues) line.pad(hang);
            flow.into(line, from, to);
            if (node.quotes > 0 && line.sources.every((at) => at < 0)) {
              final at = from < flow.sources.length ? flow.sources[from] : -1;
              // A block of code may hold no line at all: its fences alone.
              line.blankAt = at >= 0
                  ? at
                  : (node.content.lastOrNull?.start ?? node.end) - 1;
            }
            _leave(line, index, first: first);
            first = false;
            lines.add(line.done());
          },
        );
    }
    return _built[index] = List.unmodifiable(lines);
  }

  /// The frame's lead: its mark on the frame's first line, then the space
  /// to its lines' column. The first line is its [room]'s first when it has
  /// room ([MdFrame.room]), its words' first when it has none.
  void _enter(_Line line, int index, {required bool first, bool room = false}) {
    final frame = _frameAt(index);
    if (frame == null) return;
    final mark = _heads(index, first: first, room: room) ? frame.mark : null;
    if (mark == null) {
      line.pad(MdFrame.lead);
    } else {
      line
        ..add(mark, -1, frame.ink | frame.markInk)
        ..pad(math.max(0, MdFrame.lead - line.column));
    }
    line.frame = (
      mark: mark?.length ?? 0,
      lead: line.sources.length,
      start: frame.start,
    );
  }

  /// The frame's aside on the right of its first line.
  void _leave(_Line line, int index, {required bool first, bool room = false}) {
    final aside = _frameAt(index)?.aside;
    if (aside == null || !_heads(index, first: first, room: room)) return;
    line
      ..aside = line.sources.length
      ..pad(math.max(1, columns - aside.length - line.column))
      // In its words' colour on a ground of their own, as «История 2»'s;
      // another session's name and time in its yellow, «время и имя тоже
      // жёлтым» (the owner's task 252, 2026-12-10).
      ..add(
        aside,
        -1,
        MdInk.quiet |
            (_frameAt(index)!.ink &
                (MdInk.accent | MdInk.step | MdInk.said | MdInk.otherSession)),
      );
  }

  /// Whether the line of [index], its [first] or a line of its frame's
  /// [room], is the frame's first: the one its mark and aside stand on.
  bool _heads(int index, {required bool first, required bool room}) =>
      room || (first && _opens(index) && _frameAt(index)!.room == 0);

  /// The quote's bars and the item's indent, its marker on [first], in the
  /// ink its frame's spans give its place ([MdFrame.spans]): a picker's
  /// ways, grey to their marker (the owner's task 123).
  void _lead(_Line line, int index, MdNode node, bool first) {
    final from = line.column;
    final bars = line.sources.length;
    for (var q = 0; q < node.quotes; q++) {
      line
        ..add('│', -1, MdInk.quiet)
        ..pad(1);
    }
    if (node.quotes > 0) line.bars = (from: bars, to: line.sources.length);
    final item = node.item;
    if (!first || item == null) {
      line.pad(node.indent);
      return;
    }
    line.pad(item.column);
    final frame = _frameAt(index);
    int ink(int source) => frame?.spanInkAt(source) ?? 0;
    final task = item.task;
    if (task != null) {
      line.add(task ? '☑' : '☐', item.start, ink(item.start));
    } else {
      for (var i = 0; i < item.marker.length; i++) {
        line.add(item.marker[i], item.start + i, ink(item.start + i));
      }
    }
    line.pad(math.max(0, node.indent - (line.column - from) + 2 * node.quotes));
  }

  /// The table [index]'s shape, kept for the last tables asked for, as
  /// their lines are: it holds their cells' flows.
  _TableShape _shape(int index) {
    final kept = _tables[index];
    if (kept != null) return kept;
    if (_tables.length >= 512) _tables.clear();
    return _tables[index] = _TableShape(
      _cellsOf(index),
      doc.nodes[index].table!.aligns,
      _across(index),
    );
  }

  /// Each table row's cells as flows, the header first and bold.
  List<List<_Flow>> _cellsOf(int index) => doc.cache.putIfAbsent(
    (#cells, index),
    () {
      final table = doc.nodes[index].table!;
      final count = table.header.length;
      return [
        for (var row = 0; row <= table.rows.length; row++)
          () {
            final at = table.firstLine + (row == 0 ? 0 : row + 1);
            final text = doc.sourceLines[at];
            final start = doc.lineStarts[at];
            final ranges = mdCellRanges(text);
            return [
              for (var column = 0; column < count; column++)
                if (column < ranges.length)
                  _Flow.of(
                    mdInlineRuns(
                      text.substring(ranges[column].start, ranges[column].end),
                      [
                        for (
                          var i = ranges[column].start;
                          i < ranges[column].end;
                          i++
                        )
                          start + i,
                      ],
                      references: doc.references,
                      numbers: doc.numbers,
                      pictures: doc.pictures,
                      ink:
                          (row == 0 ? MdInk.bold : 0) |
                          (_frameAt(index)?.ink ?? 0),
                    ),
                    links: _frameAt(index)?.links ?? true,
                  )
                else
                  _Flow.empty,
            ];
          }(),
      ];
    },
  ) as List<List<_Flow>>;

  void _drawTable(int index, List<MdScreenLine> lines) {
    final shape = _shape(index);
    final widths = shape.widths;
    final aligns = doc.nodes[index].table!.aligns;
    final ground = _frameAt(index)?.ground ?? MdGround.none;
    final spans = <MdTableColumn>[];
    var at = _leadOf(index);
    for (final width in widths) {
      spans.add((
        start: at,
        end: at + width + 3,
        textStart: at + 2,
        textEnd: at + 2 + width,
      ));
      at += width + 3;
    }
    MdScreenLine frame(
      MdTableEdge edge,
      int row,
      String l,
      String m,
      String r,
    ) {
      final line = _Line(
        index,
        table: MdTableLine(edge, row, spans),
        ground: ground,
      );
      final first = edge == MdTableEdge.top;
      _enter(line, index, first: first);
      for (var c = 0; c < widths.length; c++) {
        line
          ..add(c == 0 ? l : m, -1, MdInk.quiet)
          ..add('─' * (widths[c] + 2), -1, MdInk.quiet);
      }
      line.add(r, -1, MdInk.quiet);
      _leave(line, index, first: first);
      return line.done();
    }

    void row(int row) {
      final cells = shape.cells[row];
      final wrapped = [
        for (var c = 0; c < widths.length; c++) _spansOf(cells[c], widths[c]),
      ];
      final height = wrapped.map((spans) => spans.length).reduce(math.max);
      for (var l = 0; l < height; l++) {
        final line = _Line(
          index,
          continues: l > 0,
          table: MdTableLine(
            row == 0 ? MdTableEdge.header : MdTableEdge.body,
            row,
            spans,
          ),
          ground: ground,
        );
        _enter(line, index, first: false);
        for (var c = 0; c < widths.length; c++) {
          line
            ..add('│', -1, MdInk.quiet)
            ..pad(1);
          final flow = cells[c];
          final span = l < wrapped[c].length ? wrapped[c][l] : null;
          final width = span == null ? 0 : flow.widthOf(span.$1, span.$2);
          final free = widths[c] - width;
          final before = switch (aligns[c]) {
            MdAlign.right => free,
            MdAlign.centre => free ~/ 2,
            _ => 0,
          };
          line.pad(before);
          if (span != null) flow.into(line, span.$1, span.$2);
          line.pad(free - before + 1);
        }
        line.add('│', -1, MdInk.quiet);
        lines.add(line.done());
      }
    }

    lines.add(frame(MdTableEdge.top, -1, '┌', '┬', '┐'));
    row(0);
    lines.add(frame(MdTableEdge.rule, 0, '├', '┼', '┤'));
    for (var r = 1; r < shape.cells.length; r++) {
      if (r > 1 && shape.ruled) {
        lines.add(frame(MdTableEdge.rule, r - 1, '├', '┼', '┤'));
      }
      row(r);
    }
    lines.add(frame(MdTableEdge.bottom, -1, '└', '┴', '┘'));
  }

  static List<(int, int)> _spansOf(_Flow flow, int width) {
    final spans = <(int, int)>[];
    _wrap(
      flow,
      width,
      words: true,
      cell: true,
      emit: (from, to, _) => spans.add((from, to)),
    );
    return spans;
  }
}

/// The source look.
extension on MdLayout {
  /// The source lines [node] draws: from [from], its own from [own], to
  /// [to] exclusive.
  ({int from, int own, int to}) _sourceRange(int node) {
    final nodes = doc.nodes;
    final from = node == 0
        ? 0
        : nodes[node - 1].firstLine + nodes[node - 1].lineCount;
    final own = math.max(from, nodes[node].firstLine);
    final to = node == nodes.length - 1
        ? doc.sourceLines.length
        : math.max(own, nodes[node].firstLine + nodes[node].lineCount);
    return (from: from, own: own, to: to);
  }

  /// How many lines source lines [from] to [to] draw; a line wider than
  /// [columns] that does not wrap marks [node] [sideways].
  int _sourceCount(int node, int from, int to) {
    var count = 0;
    for (var line = from; line < to; line++) {
      count += rooms[line] ?? 0;
      if (_wrapsAsText) {
        // A text file's line, counted from its text: its runs, built for
        // every line and kept, held the window on a long log (20 MB, 3 s).
        count += mdTextLineCount(doc.sourceLines[line], columns);
        continue;
      }
      final drawn = _sourceLine(line);
      if (drawn.wraps) {
        count += _wrap(drawn.flow, columns, words: true);
      } else {
        count++;
        if (drawn.flow.width > columns) _wide.add(node);
        if (drawn.flow.width > _widest) _widest = drawn.flow.width;
      }
    }
    return count;
  }

  /// The node that draws the source line [source] is in.
  int? _drawerOf(int source) {
    final nodes = doc.nodes;
    if (nodes.isEmpty || source < 0 || source > doc.text.length) return null;
    return _drawerOfLine(doc.lineOf(source));
  }

  /// The node that draws source line [line].
  int _drawerOfLine(int line) {
    var low = 0, high = doc.nodes.length - 1;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_sourceRange(middle).to > line) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    return low;
  }

  /// Whether the doc is a text file's, every line of it wrapped as text:
  /// counted by [mdTextLineCount].
  bool get _wrapsAsText => doc.plain && doc.language == null;

  List<MdScreenLine> _sourceLinesOf(int index) {
    final range = _sourceRange(index);
    final lines = <MdScreenLine>[];
    for (var at = range.from; at < range.to; at++) {
      final drawn = _sourceLine(at);
      final flow = drawn.flow;
      if (!drawn.wraps) {
        final line = _Line(index, table: drawn.table);
        flow.into(line, 0, flow.length);
        lines.add(line.done());
      } else {
        _wrap(
          flow,
          columns,
          words: true,
          emit: (from, to, continues) {
            final line = _Line(index, continues: continues);
            flow.into(line, from, to);
            lines.add(line.done());
          },
        );
      }
      for (var room = rooms[at] ?? 0; room > 0; room--) {
        lines.add(
          MdScreenLine(
            node: index,
            text: '',
            columns: const [],
            sources: const [],
            inks: const [],
            width: 0,
            continues: true,
            room: true,
          ),
        );
      }
    }
    return lines;
  }

  /// The source line [at] as drawn, kept by the doc: its width does not
  /// change it.
  _SourceLine _sourceLine(int at) => doc.cache.putIfAbsent((#source, at), () {
    final block = _blockAt(at);
    if (block is MdTable) return _sourceTableLine(block, at);
    final line = block as MdLine;
    final start = doc.lineStarts[at];
    final runs = <MdRun>[];
    if (doc.language != null) {
      // A code file's line, in its tones once they are cut.
      mdTonedRuns(
        runs,
        line.text,
        0,
        line.text.length,
        0,
        doc.tones,
        start,
        (i) => start + i,
        symbols: doc.symbols,
      );
      return _SourceLine(_Flow.of(runs, code: true), wraps: false);
    }
    if (doc.looks case final looks?) {
      // A text file's line in its ANSI escape codes' looks: a log's colours.
      mdAnsiRuns(
        runs,
        line.text,
        0,
        line.text.length,
        0,
        looks,
        start,
        (i) => start + i,
      );
      return _SourceLine(_Flow.of(runs, code: true), wraps: true);
    }
    if (doc.inks case final inks?) {
      // A line of a markdown file's changes, as its source look draws it.
      mdInkedRuns(runs, line.text, inks, start);
      return _SourceLine(_Flow.of(runs, code: true), wraps: true);
    }
    if (doc.tones case final tones?) {
      // A text file in a language it was found to hold
      // (`codeLanguageOfText`): its tones, its lines wrapped as a text
      // file's are.
      mdTonedRuns(
        runs,
        line.text,
        0,
        line.text.length,
        0,
        tones,
        start,
        (i) => start + i,
      );
      return _SourceLine(_Flow.of(runs, code: true), wraps: true);
    }
    switch (line.kind) {
      case MdLineKind.fence:
        _sourceRun(
          runs,
          line.text,
          0,
          line.text.length,
          start,
          MdInk.codeBlock,
        );
        return _SourceLine(_Flow.of(runs, code: true), wraps: false);
      case MdLineKind.code:
        _sourceCode(runs, line.text, at, start);
        return _SourceLine(_Flow.of(runs, code: true), wraps: false);
      case MdLineKind.rule:
        _sourceRun(runs, line.text, 0, line.text.length, start, MdInk.quiet);
      case MdLineKind.heading:
        _sourceSpans(
          runs,
          line.spans,
          start,
          MdInk.heading | MdInk.bold | (line.level == 1 ? MdInk.title : 0),
        );
      case _:
        _sourceSpans(runs, line.spans, start, 0);
    }
    return _SourceLine(_Flow.of(runs, code: true), wraps: true);
  }) as _SourceLine;

  /// Code line [at], [text] from [start] in the source, in its block's
  /// tones: the indent its block does not take in code's colour.
  void _sourceCode(List<MdRun> runs, String text, int at, int start) {
    final node = _codeNodeAt(at);
    final tones = node == null ? null : mdCodeTones(doc, node);
    final k = node == null ? -1 : at - doc.nodes[node].firstLine - 1;
    if (tones == null || k < 0 || k >= tones.lineStarts.length) {
      _sourceRun(runs, text, 0, text.length, start, MdInk.codeBlock);
      return;
    }
    final range = doc.nodes[node!].content[k];
    final from = (range.start - start).clamp(0, text.length);
    final to = (range.end - start).clamp(from, text.length);
    _sourceRun(runs, text, 0, from, start, MdInk.codeBlock);
    mdTonedRuns(
      runs,
      text,
      from,
      to,
      MdInk.codeBlock,
      tones.tones,
      tones.lineStarts[k],
      (i) => start + i,
    );
    _sourceRun(runs, text, to, text.length, start, MdInk.codeBlock);
  }

  /// The code node source line [at] is in, if any.
  int? _codeNodeAt(int at) => (doc.cache.whole(#codeNodes, () {
    final nodes = List<int?>.filled(doc.sourceLines.length, null);
    for (final (index, node) in doc.nodes.indexed) {
      if (node.kind != MdNodeKind.code) continue;
      for (var i = 0; i < node.lineCount; i++) {
        nodes[node.firstLine + i] = index;
      }
    }
    return nodes;
  }) as List<int?>)[at];

  /// The block of [readMarkdown] each source line is in.
  MdBlock _blockAt(int at) => (doc.cache.whole(#sourceBlocks, () {
    final blocks = List<MdBlock?>.filled(doc.sourceLines.length, null);
    for (final block in doc.blocks) {
      switch (block) {
        case MdLine():
          blocks[block.line] = block;
        case MdTable():
          for (var i = 0; i < block.lineCount; i++) {
            blocks[block.firstLine + i] = block;
          }
      }
    }
    return blocks;
  }) as List<MdBlock?>)[at]!;

  /// A line of [table], aligned as [mdRow] and [mdRule] align it: its
  /// cells' marks in them, bars and padding of no source.
  _SourceLine _sourceTableLine(MdTable table, int at) {
    final widths = doc.cache.putIfAbsent((
      #sourceWidths,
      table.firstLine,
    ), () => table.widths) as List<int>;
    final aligns = table.aligns;
    final spans = <MdTableColumn>[];
    var column = 0;
    for (final width in widths) {
      spans.add((
        start: column,
        end: column + width + 3,
        textStart: column + 2,
        textEnd: column + 2 + width,
      ));
      column += width + 3;
    }
    final runs = <MdRun>[];
    void quiet(String text) =>
        runs.add(MdRun(text, List.filled(text.length, -1), ink: MdInk.quiet));
    void pad(int count) {
      if (count > 0) runs.add(MdRun(' ' * count, List.filled(count, -1)));
    }

    final row = at - table.firstLine;
    if (row == 1) {
      quiet(mdRule(widths, aligns));
      return _SourceLine(
        _Flow.of(runs),
        wraps: false,
        table: MdTableLine(MdTableEdge.rule, 0, spans),
      );
    }
    final cells = row == 0 ? table.header : table.rows[row - 2];
    final ranges = mdCellRanges(doc.sourceLines[at]);
    final start = doc.lineStarts[at];
    quiet('|');
    for (var c = 0; c < widths.length; c++) {
      final cell = c < cells.length ? cells[c] : '';
      final free = math.max(0, widths[c] - mdColumns(cell));
      final before = switch (aligns[c]) {
        MdAlign.right => free,
        MdAlign.centre => free ~/ 2,
        MdAlign.none || MdAlign.left => 0,
      };
      pad(1 + before);
      if (cell.isNotEmpty && c < ranges.length) {
        _sourceSpans(
          runs,
          mdInline(cell),
          start + ranges[c].start,
          row == 0 ? MdInk.bold : 0,
        );
      }
      pad(free - before + 1);
      quiet('|');
    }
    return _SourceLine(
      _Flow.of(runs),
      wraps: false,
      table: MdTableLine(
        row == 0 ? MdTableEdge.header : MdTableEdge.body,
        row == 0 ? 0 : row - 1,
        spans,
      ),
    );
  }
}

/// The [MdInk] of each unit of the markdown [text] as the source look draws
/// it: for lines of it drawn apart from it, a file's changes
/// ([MdDoc.inks]). A table's bars and rule are quiet, its cells padded there
/// alone.
Int32List mdSourceInks(String text) {
  final doc = MdDoc.parse(text);
  final layout = MdLayout(doc, look: MdLook.source, columns: 80, atLeast: 0);
  final inks = Int32List(text.length);
  for (var at = 0; at < doc.sourceLines.length; at++) {
    if (layout._blockAt(at) is MdTable) {
      final start = doc.lineStarts[at];
      inks.fillRange(start, start + doc.sourceLines[at].length, MdInk.quiet);
    }
    final flow = layout._sourceLine(at).flow;
    for (var i = 0; i < flow.sources.length; i++) {
      if (flow.sources[i] >= 0) inks[flow.sources[i]] = flow.inks[i];
    }
  }
  return inks;
}

/// The line [text], [start] in its source, as runs of the [inks] of its
/// units there.
void mdInkedRuns(List<MdRun> runs, String text, Int32List inks, int start) {
  var from = 0;
  while (from < text.length) {
    final ink = inks[start + from];
    var to = from + 1;
    while (to < text.length && inks[start + to] == ink) {
      to++;
    }
    _sourceRun(runs, text, from, to, start, ink);
    from = to;
  }
}

/// [text] from [from] to [to] as a run of [ink], its first unit at
/// [start] in the source.
void _sourceRun(
  List<MdRun> runs,
  String text,
  int from,
  int to,
  int start,
  int ink,
) {
  if (from >= to) return;
  runs.add(
    MdRun(text.substring(from, to), [
      for (var i = from; i < to; i++) start + i,
    ], ink: ink),
  );
}

/// [spans] as runs, the first at [start] in the source, each over [base]:
/// a piece's words in its mark's ink, its marks quiet.
void _sourceSpans(List<MdRun> runs, List<MdSpan> spans, int start, int base) {
  var at = 0;
  for (final span in spans) {
    final text = span.text;
    final ink = base | _markInk(span.mark);
    final (lead, tail) = switch (span.mark) {
      MdMark.italic => (1, 1),
      MdMark.bold => (2, 2),
      MdMark.boldItalic => (3, 3),
      MdMark.code => () {
        var run = 0;
        while (run < text.length && text[run] == '`') {
          run++;
        }
        return (run, run);
      }(),
      MdMark.link => (1, text.length - text.indexOf(']')),
      MdMark.text || MdMark.marker => (0, 0),
    };
    final end = math.max(lead, text.length - tail);
    _sourceRun(runs, text, 0, lead, start + at, ink | MdInk.quiet);
    _sourceRun(runs, text, lead, end, start + at, ink);
    _sourceRun(runs, text, end, text.length, start + at, ink | MdInk.quiet);
    at += text.length;
  }
}

int _markInk(MdMark mark) => switch (mark) {
  MdMark.text => 0,
  MdMark.bold => MdInk.bold,
  MdMark.italic => MdInk.italic,
  MdMark.boldItalic => MdInk.bold | MdInk.italic,
  MdMark.code => MdInk.code,
  MdMark.link => MdInk.link,
  MdMark.marker => MdInk.quiet,
};

/// A source line as the source look draws it.
final class _SourceLine {
  const _SourceLine(this.flow, {required this.wraps, this.table});

  final _Flow flow;

  /// Whether it wraps at the width: text does, a table and code do not.
  final bool wraps;
  final MdTableLine? table;
}

/// A table's column widths at a width, and how many lines it draws.
///
/// A word stays whole while the view has room for it: the widest columns
/// give way first, each no further than its longest word; words made of
/// parts, a path or a name, are cut between them next ([MdCut]). A table
/// still wider than the view is scrolled [sideways], its short cells on a
/// line and its long text wrapped at a third of the view: of the owner's
/// three widths on 2026-12-23 «В. Середина», between columns as narrow as
/// they go and every cell on a line (task 445).
final class _TableShape {
  _TableShape(this.cells, List<MdAlign> aligns, int columns) {
    int widest(int column, int Function(_Flow cell) of) =>
        [3, for (final row in cells) of(row[column])].reduce(math.max);
    final count = aligns.length;
    final natural = [
      for (var c = 0; c < count; c++) widest(c, (cell) => cell.width),
    ];
    int total(List<int> widths) =>
        1 + widths.fold(0, (sum, width) => sum + width + 3);

    /// [from] with the widest columns narrowed first, none under its
    /// [least], till the table fits.
    List<int> narrowed(List<int> from, List<int> least) {
      final widths = [...from];
      for (var excess = total(widths) - columns; excess > 0; excess--) {
        int? widest;
        for (var c = 0; c < count; c++) {
          if (widths[c] > least[c] &&
              (widest == null || widths[c] > widths[widest])) {
            widest = c;
          }
        }
        if (widest == null) break;
        widths[widest]--;
      }
      return widths;
    }

    var sideways = false;
    final List<int> room;
    if (total(natural) <= columns) {
      room = natural;
    } else {
      final words = [
        for (var c = 0; c < count; c++)
          widest(c, (cell) => cell.longest(parts: false)),
      ];
      if (total(words) <= columns) {
        room = narrowed(natural, words);
      } else {
        // A part wider than the view is cut to it: a column is never
        // wider than what is seen at once.
        final view = math.max(3, columns - 4);
        final parts = [
          for (var c = 0; c < count; c++)
            math.min(view, widest(c, (cell) => cell.longest(parts: true))),
        ];
        sideways = total(parts) > columns;
        room = !sideways
            ? narrowed(natural, parts)
            : [
                for (var c = 0; c < count; c++)
                  math.max(parts[c], math.min(natural[c], columns ~/ 3)),
              ];
      }
    }
    this.sideways = sideways;
    var lines = 3;
    var wraps = false;
    // Wrapped, a text seldom fills the room its column has: the column is
    // as wide as its longest line, and wraps there as in all of the room
    // («в тестовой таблице последняя колонка шире, чем содержимое», the
    // owner, 2026-12-23).
    final longest = List.filled(count, 3);
    for (final (r, row) in cells.indexed) {
      var height = 1;
      for (var c = 0; c < count; c++) {
        height = math.max(
          height,
          _wrap(
            row[c],
            room[c],
            words: true,
            cell: true,
            emit: (from, to, _) =>
                longest[c] = math.max(longest[c], row[c].widthOf(from, to)),
          ),
        );
      }
      lines += height;
      if (r > 0 && height > 1) wraps = true;
    }
    widths = longest;
    ruled = wraps;
    if (ruled) lines += math.max(0, cells.length - 2);
    lineCount = lines;
  }

  final List<List<_Flow>> cells;
  late final bool sideways;

  /// Whether a rule stands between its body rows: one of them wraps, and
  /// rows of several lines ran together with no line between them. A table
  /// of a line a row keeps its height: «наш вариант компактнее,
  /// консольный вариант читабельней. как сохранить преимущества обоих?»
  /// (the owner's task 91, variant Б chosen 2026-12-14).
  late final bool ruled;
  late final List<int> widths;
  late final int lineCount;
}

/// A drawn line being built.
final class _Line {
  _Line(
    this.node, {
    this.continues = false,
    this.table,
    this.ground = MdGround.none,
    this.frameRoom = false,
    this.picture = false,
  });

  final int node;
  final bool continues;
  final MdTableLine? table;
  final int ground;
  final bool frameRoom;
  final bool picture;
  final text = StringBuffer();
  final columns = <int>[];
  final sources = <int>[];
  final inks = <int>[];
  int column = 0;

  /// [MdScreenLine.bars].
  ({int from, int to})? bars;

  /// [MdScreenLine.blankAt].
  int? blankAt;

  /// [MdScreenLine.frame], and where its aside starts, once drawn.
  ({int mark, int lead, int start})? frame;
  int? aside;

  /// [chars] from [source] in [ink], each unit a column wide.
  void add(String chars, int source, int ink) {
    for (var i = 0; i < chars.length; i++) {
      unit(chars[i], source, ink, 1);
    }
  }

  /// A unit [width] columns wide; one of no width (a combining mark, a
  /// surrogate's second half) stands in the column of the unit before it.
  void unit(String unit, int source, int ink, int width) {
    text.write(unit);
    columns.add(width == 0 && columns.isNotEmpty ? columns.last : column);
    sources.add(source);
    inks.add(ink);
    column += width;
  }

  void pad(int count) {
    for (var i = 0; i < count; i++) {
      unit(' ', -1, 0, 1);
    }
  }

  MdScreenLine done() => MdScreenLine(
    node: node,
    text: '$text',
    columns: List.unmodifiable(columns),
    sources: List.unmodifiable(sources),
    inks: List.unmodifiable(inks),
    width: column,
    continues: continues,
    table: table,
    ground: ground,
    frameRoom: frameRoom,
    picture: picture,
    bars: bars,
    blankAt: blankAt,
    frame: switch (frame) {
      null => null,
      final frame => (
        mark: frame.mark,
        lead: frame.lead,
        aside: aside ?? sources.length,
        start: frame.start,
      ),
    },
  );
}

/// A node's or a cell's text as characters with their widths: what the
/// lines are cut from.
final class _Flow {
  _Flow(this.text, this.sources, this.inks) {
    var i = 0;
    while (i < text.length) {
      starts.add(i);
      final end = mdCharacterEnd(text, i);
      widths.add(mdCharacterWidth(text, i, end));
      i = end;
    }
    starts.add(text.length);
  }

  /// [runs] joined, every unit inked [ink] too; tabs as spaces, to the
  /// next stop of four in [code]. Without [links], a link's words lose its
  /// ink, a task's number's not ([MdFrame.links]).
  factory _Flow.of(
    List<MdRun> runs, {
    int ink = 0,
    bool code = false,
    bool links = true,
  }) {
    final text = StringBuffer();
    final sources = <int>[];
    final inks = <int>[];
    var column = 0;
    for (final run in runs) {
      final keep = links || run.number ? ~0 : ~MdInk.link;
      for (var i = 0; i < run.text.length; i++) {
        final unit = run.text[i];
        if (unit == '\t') {
          final spaces = code ? 4 - column % 4 : 1;
          for (var s = 0; s < spaces; s++) {
            text.write(' ');
            sources.add(run.sources[i]);
            inks.add((run.ink | ink) & keep);
          }
          column += spaces;
          continue;
        }
        text.write(unit);
        sources.add(run.sources[i]);
        inks.add((run.ink | ink) & keep);
        column = unit == '\n' ? 0 : column + 1;
      }
    }
    return _Flow('$text', sources, inks);
  }

  static final empty = _Flow('', const [], const []);

  final String text;
  final List<int> sources;
  final List<int> inks;

  /// The first unit of each character, and the text's length last.
  final starts = <int>[];
  final widths = <int>[];

  int get length => widths.length;

  int get width => widths.fold(0, (sum, width) => sum + width);

  int widthOf(int from, int to) {
    var sum = 0;
    for (var c = from; c < to; c++) {
      sum += widths[c];
    }
    return sum;
  }

  bool isSpace(int c) => text.codeUnitAt(starts[c]) == 0x20;

  bool isBreak(int c) => text.codeUnitAt(starts[c]) == 0x0A;

  /// Where a line of a table's cell may be cut besides its spaces.
  late final cuts = mdCuts(text, starts, widths);

  /// The widest run of characters a table's cell keeps together: its words
  /// whole, or, in [parts], cut after the signs of a path or a name too.
  int longest({required bool parts}) {
    var most = 0, run = 0;
    for (var c = 0; c < length; c++) {
      if (isSpace(c) || cuts[c] == MdCut.word || parts && cuts[c] != 0) run = 0;
      if (!isSpace(c)) most = math.max(most, run += widths[c]);
    }
    return most;
  }

  /// Characters [from] to [to] into [line].
  void into(_Line line, int from, int to) {
    for (var c = from; c < to; c++) {
      final width = widths[c];
      for (var u = starts[c]; u < starts[c + 1]; u++) {
        line.unit(text[u], sources[u], inks[u], u == starts[c] ? width : 0);
      }
    }
  }
}

/// How many lines a text file's line [text] takes [columns] wide, as its
/// drawn line, its tabs to stops of four ([_Flow.of]), wraps between
/// words ([_wrap]): without the runs it is drawn from.
int mdTextLineCount(String text, int columns) {
  var ascii = true, tabs = false, narrow = true;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit >= 0x80) ascii = false;
    // Below U+1100 no character is wider than a column.
    if (unit >= 0x1100) narrow = false;
    if (unit == 0x09) tabs = true;
  }
  if (narrow && !tabs && text.length <= columns) return 1;
  var drawn = text;
  if (text.contains('\t')) {
    final out = StringBuffer();
    var column = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x09) {
        final spaces = 4 - column % 4;
        out.write(' ' * spaces);
        column += spaces;
      } else {
        out.writeCharCode(text.codeUnitAt(i));
        column++;
      }
    }
    drawn = '$out';
  }
  if (ascii) return _asciiLineCount(drawn, columns);
  return _wrap(_Flow(drawn, const [], const []), columns, words: true);
}

/// Each ASCII character's width, as [_Flow] has it.
final _asciiWidths = Uint8List.fromList([
  for (var rune = 0; rune < 0x80; rune++) math.max(0, unicodeV11.wcwidth(rune)),
]);

/// [_wrapSegment]'s count, words wrapped, of a line [text] of ASCII but
/// `\n`, its tabs spaces: read from the text, with no [_Flow] built, as a
/// log's long lines are many.
int _asciiLineCount(String text, int width) {
  var count = 0;
  var start = 0, end = 0, column = 0;
  var c = 0, space = 0, spaceEnd = 0;
  final to = text.length;
  while (c < to) {
    if (text.codeUnitAt(c) == 0x20) {
      final first = c;
      while (c < to && text.codeUnitAt(c) == 0x20) {
        c++;
      }
      if (first == start) {
        column = c - first;
        end = c;
      } else {
        space = c - first;
        spaceEnd = c;
      }
      continue;
    }
    final wordStart = c;
    var w = 0;
    while (c < to && text.codeUnitAt(c) != 0x20) {
      w += _asciiWidths[text.codeUnitAt(c)];
      c++;
    }
    final empty = end == start;
    final gap = empty || spaceEnd != wordStart ? 0 : space;
    if (column + gap + w <= width) {
      column += gap + w;
      end = c;
      space = 0;
      continue;
    }
    if (!empty) {
      count++;
      start = end = wordStart;
      column = 0;
    }
    if (w <= width) {
      column = w;
      end = c;
    } else {
      for (var k = wordStart; k < c; k++) {
        final kw = _asciiWidths[text.codeUnitAt(k)];
        if (column + kw > width && column > 0) {
          count++;
          start = k;
          column = 0;
        }
        column += kw;
        end = k + 1;
      }
    }
    space = 0;
  }
  return count + 1;
}

/// Cuts [flow] into lines [width] columns wide, the first [narrow] of them
/// [narrowBy] narrower, at `\n` and, when [words], between words, a word
/// longer than a line cut where it fills one; spaces where a line is cut
/// are not drawn. A line that wraps the line before is [hang] narrower
/// still, for the columns it stands further in ([MdFrame.hang]). Calls
/// [emit] with each line's characters and whether it wraps the line
/// before; returns the count.
int _wrap(
  _Flow flow,
  int width, {
  required bool words,
  void Function(int from, int to, bool continues)? emit,
  int narrow = 0,
  int narrowBy = 0,
  int hang = 0,
  bool cell = false,
}) {
  int widthAt(int line) =>
      line < narrow ? math.max(1, width - narrowBy) : width;
  var count = 0;
  var from = 0;
  while (true) {
    var to = from;
    while (to < flow.length && !flow.isBreak(to)) {
      to++;
    }
    count += _wrapSegment(
      flow,
      from,
      to,
      widthAt,
      count,
      words,
      emit,
      hang,
      cell,
    );
    if (to >= flow.length) return count;
    from = to + 1;
  }
}

/// A segment's lines, the line at [before] first, each as wide as
/// [widthAt] says, those after its first [hang] narrower.
int _wrapSegment(
  _Flow flow,
  int from,
  int to,
  int Function(int line) widthAt,
  int before,
  bool words,
  void Function(int from, int to, bool continues)? emit, [
  int hang = 0,
  bool cell = false,
]) {
  var count = 0;
  var width = widthAt(before);
  var start = from, end = from, column = 0;
  void cut() {
    emit?.call(start, end, count > 0);
    count++;
    width = math.max(1, widthAt(before + count) - hang);
  }

  if (!words) {
    for (var c = from; c < to; c++) {
      final w = flow.widths[c];
      if (column + w > width && column > 0) {
        cut();
        start = c;
        column = 0;
      }
      column += w;
      end = c + 1;
    }
    cut();
    return count;
  }
  var c = from;
  var space = 0, spaceEnd = from;
  while (c < to) {
    if (flow.isSpace(c)) {
      var w = 0;
      final first = c;
      while (c < to && flow.isSpace(c)) {
        w += flow.widths[c];
        c++;
      }
      if (first == start) {
        column = w;
        end = c;
      } else {
        space = w;
        spaceEnd = c;
      }
      continue;
    }
    final wordStart = c;
    var w = 0;
    while (c < to &&
        !flow.isSpace(c) &&
        !(cell && c > wordStart && flow.cuts[c] == MdCut.word)) {
      w += flow.widths[c];
      c++;
    }
    final empty = end == start;
    final gap = empty || spaceEnd != wordStart ? 0 : space;
    if (column + gap + w <= width) {
      column += gap + w;
      end = c;
    } else {
      if (!empty) {
        cut();
        start = end = wordStart;
        column = 0;
      }
      if (w <= width) {
        column = w;
        end = c;
      } else {
        for (var k = wordStart; k < c;) {
          var next = k + 1;
          var kw = flow.widths[k];
          if (cell) {
            // A cell's word goes over in its parts, a part wider than the
            // column by characters.
            while (next < c && flow.cuts[next] == MdCut.none) {
              kw += flow.widths[next++];
            }
            if (kw > width) {
              next = k + 1;
              kw = flow.widths[k];
            }
          }
          if (column + kw > width && column > 0) {
            cut();
            start = k;
            column = 0;
          }
          column += kw;
          end = k = next;
        }
      }
    }
    space = 0;
  }
  cut();
  return count;
}
