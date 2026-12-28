import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show kPrimaryButton, kSecondaryButton, kTouchSlop;
import 'package:flutter/rendering.dart'
    show
        RenderParagraph,
        RenderProxyBox,
        Selectable,
        SelectedContent,
        SelectedContentRange,
        SelectionEdgeUpdateEvent,
        SelectionEvent,
        SelectionEventType,
        SelectionGeometry,
        SelectionPoint,
        SelectionRegistrant,
        SelectionResult,
        SelectionStatus,
        SelectionUtils,
        GranularlyExtendSelectionEvent,
        DirectionallyExtendSelectionEvent;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart' show HardwareKeyboard, KeyEvent;
import 'package:material_ui/material_ui.dart';

import '../console/claude_theme.dart';
import '../console/console_file_menu.dart';
import '../console/console_link.dart';
import '../console/console_palette.dart';
import '../core/platform/platform_keys.dart';
import 'md_copy.dart';
import 'md_doc.dart';
import 'md_glyphs.dart' show codeToneColour;
import 'md_grid_view.dart' show mdLinkPath;
import 'md_inline.dart';
import 'md_text.dart';

/// [text] read as markdown and drawn in the theme's own type rather than on
/// the console's grid: the words of a chat's bubble, as the tracker's feed
/// has its words (the owner's word of 2026-11-20: «не консольный режим,
/// а обычный шрифт, пузыри из bubble»). Read by the same reader as the grid
/// ([MdDoc]): paragraphs and headings with their bold, italic, struck and
/// code words and their links, items behind their markers, quotes behind a
/// bar, code in a block, tables drawn here cell by cell, rules. Not
/// [markdown], the words as written, one paragraph.
///
/// In the console's colours, as History draws the same words: «цвет шрифтов
/// сделай, как в консоли»; code too in the ordinary type, only its colour
/// its own: «шрифт не надо моноширинный - сделай обычный» (the owner,
/// 2026-11-20).
///
/// Laid out to its words: as wide as its widest line, not the room it has,
/// so that a bubble round it is as wide as it. Each text is as wide as its
/// longest line ([TextWidthBasis.longestLine]), with no intrinsic pass over
/// the words: a bubble asked its words' widest line again at every layout,
/// and a long chat scrolled at a cost (the owner, 2026-11-20:
/// «IntrinsicWidth медленный. можем избавиться?»).
///
/// With [links], what is under a Command-click opens as History's grid
/// opens it (`MdGridView`): a link by its address, else a path the line
/// names ([lineLinkAt]), read from [folder]; a file's name without its
/// folders is looked for in its project ([ConsoleFileMenu]). A link under
/// the mouse is underlined, and with Command held a hand stands over it.
/// The owner's word of 2026-11-20: «ссылки на файлы/картинки должны
/// нажиматься, как в обычной истории».
final class MdRich extends StatefulWidget {
  const MdRich(
    this.text, {
    super.key,
    this.style,
    this.markdown = true,
    this.links,
    this.menu,
    this.folder,
    this.tail,
    this.tailWidth = 0,
    this.found = const [],
    this.shown,
    this.onShown,
    this.cells,
    this.questions = const [],
  });

  final String text;

  /// The words' style; the theme's body in the console's foreground when
  /// none.
  final TextStyle? style;

  /// Whether [text] is read as markdown; else it is drawn as written.
  final bool markdown;

  final ConsoleLinks? links;

  /// The menu a Command-click on [links] opens through: one round many
  /// blocks, which then hold none of their own; with none, a menu of its
  /// own round this one. A menu in every block of a long chat was built
  /// with each as it scrolled into sight (a CPU profile of 2026-11-20).
  final ConsoleFileMenuController? menu;

  /// The folder relative paths are read from: the session's.
  final String? folder;

  /// What stands in the bottom right corner, a message's time: the last
  /// line of words goes round it, [tailWidth] kept free at its end, rather
  /// than give it a line of its own (the owner, 2026-11-20: «время в пузыре
  /// не забирает строку, текст сообщения просто описывает её»). The room is
  /// held to the last word, which goes down with it when the line has no
  /// room for both: «нужно было перенести последнее слово вниз». Under the
  /// last block, on the right, when that is no words: a table, code, a
  /// rule.
  final Widget? tail;

  final double tailWidth;

  /// The matches of ⌘F in the words, each in one of the texts they are
  /// drawn in ([mdRichTexts]): their ground VS Code's, as History's grid
  /// has it.
  final List<MdRichMatch> found;

  /// The match of [found] shown, its ground the stronger; none when none
  /// of them is.
  final int? shown;

  /// Told where the match [shown] stands on the screen once it is laid out,
  /// after every build: for the page to bring it into sight.
  final ValueChanged<Rect>? onShown;

  /// Where the cells chosen in its tables are kept, one table's for the
  /// whole page, and the name the page knows this block by there. With
  /// none, a table's words are selected as the rest are.
  final ({MdCellChoice choice, Object owner})? cells;

  /// Where the questions of a picker answer stand in [text] when not
  /// [markdown], [start, end) in UTF-16 units: drawn bold in the words'
  /// colour, as History draws them ([MdInk.question]).
  final List<({int start, int end})> questions;

  @override
  State<MdRich> createState() => _MdRichState();
}

/// The cells chosen in a table of the [MdRich]s of a page, one table's at a
/// time, as History's grid chooses them: «выделение таблицы и копирование»
/// (the owner, 2026-11-21). Kept by the name the page gives a block, so
/// that a block built anew as it scrolls back into sight shows them still.
final class MdCellChoice extends ChangeNotifier {
  Object? _owner;
  int? _node;
  MdTable? _table;
  var _cells = const <MdCell>{};
  MdCell? _anchor;
  int? _pointer;

  /// The table of [cells]; none with none chosen.
  MdTable? get table => _cells.isEmpty ? null : _table;

  Set<MdCell> get cells => _cells;

  /// The cells chosen in the [node]th block of [owner]'s words.
  Set<MdCell> cellsIn(Object owner, int node) =>
      owner == _owner && node == _node ? _cells : const {};

  /// Where the cells chosen in the [node]th block of [owner]'s words were
  /// chosen from: what Shift-press stretches them from.
  MdCell? anchorIn(Object owner, int node) =>
      cellsIn(owner, node).isEmpty ? null : _anchor;

  void choose(
    Object owner,
    int node,
    MdTable table,
    Set<MdCell> cells, {
    required MdCell anchor,
  }) {
    _owner = owner;
    _node = node;
    _table = table;
    _cells = cells;
    _anchor = anchor;
    notifyListeners();
  }

  void clear() {
    if (_cells.isEmpty) return;
    _owner = null;
    _node = null;
    _table = null;
    _cells = const {};
    _anchor = null;
    notifyListeners();
  }

  /// Opens the menu of the cells chosen at a point on the screen: what the
  /// page that holds the choice sets. A right press in a table asks it.
  void Function(Offset global)? onMenu;

  /// A press of [pointer] went down in a table: the page lets the cells be.
  void pressed(int pointer) => _pointer = pointer;

  /// Whether [pointer] went down in a table.
  bool pressedBy(int pointer) => _pointer == pointer;

  /// The cells chosen as copied, as History's grid copies them: in frames,
  /// [markdown] as a markdown table, [content] their words alone. None
  /// with none chosen.
  String? copy({bool markdown = false, bool content = false}) {
    final table = this.table;
    if (table == null) return null;
    if (content) return mdCopyContent(table, _cells);
    return markdown ? mdCopyTable(table, _cells) : mdCopyFramed(table, _cells);
  }
}

/// A press in a table, until it comes up: the cell it went down in, and the
/// cells chosen before it, which a Command-press keeps.
final class _TablePress {
  _TablePress(this.node, this.table, this.from, this.before);

  final int node;
  final MdTable table;
  final MdCell from;
  final Set<MdCell> before;
  MdCell? to;
}

/// A match of ⌘F in [MdRich]'s words: the [text]th of [mdRichTexts], from
/// [start] to [end] there.
typedef MdRichMatch = ({int text, int start, int end});

/// The texts [MdRich] draws [text] in, in the order it lays them out: a
/// paragraph's or a heading's words, a code block's, a table's cells row
/// by row, its header first; [text] as one when not [markdown]. What ⌘F
/// finds in «История 2» ([MdRichMatch.text]): «поиск как в Истории» (the
/// owner, 2026-11-21).
List<String> mdRichTexts(String text, {bool markdown = true}) {
  if (!markdown) return [text];
  final doc = MdDoc.parse(text);
  String joined(List<MdRun> runs) => runs.map((run) => run.text).join();
  return [
    for (final (index, node) in doc.nodes.indexed)
      ...switch (node.kind) {
        MdNodeKind.rule => const <String>[],
        MdNodeKind.table => [
          for (final row in [node.table!.header, ...node.table!.rows])
            for (var c = 0; c < node.table!.header.length; c++)
              joined(_cellRuns(c < row.length ? row[c] : '', doc.references)),
        ],
        _ => [joined(mdRuns(doc, index))],
      },
  ];
}

/// A table cell's [text] read as markdown.
List<MdRun> _cellRuns(String text, Map<String, String> references) =>
    mdInlineRuns(
      text,
      List.generate(text.length, (i) => i),
      references: references,
    );

/// The marks of [MdRich.found] on a run: a match, and the one shown.
const _foundInk = 1 << 20, _shownInk = 1 << 21;

/// A run of text of a bubble that a press reads: its runs, and the line of
/// the source a run's unit comes from with the unit's place in it.
final class _Text {
  _Text(this.key, this.runs, this.lineOf);

  final GlobalKey key;
  final List<MdRun> runs;
  final (String, int)? Function(int source) lineOf;
}

/// What is under the mouse or a press: the text, its run and the source of
/// the unit there, -1 for none.
typedef _Hit = ({int text, int run, int source});

final class _MdRichState extends State<MdRich> {
  late MdDoc _doc = MdDoc.parse(widget.text);

  /// The texts drawn by the last build, in the order they were built, and
  /// the keys they are found by, kept from build to build.
  var _texts = <_Text>[];
  final _keys = <GlobalKey>[];

  /// The texts of [mdRichTexts] laid out by the last build, by their
  /// number there: the texts of [_texts] each is drawn in, and where in it
  /// each of them starts. A paragraph's last word is a text of its own
  /// ([_words]).
  var _drawnIn = <List<({int text, int base})>>[];

  final _seeker = ConsoleFileMenuController();

  /// Where the mouse is over the words, globally; null away from them.
  Offset? _hoverAt;

  /// The link under the mouse: its text and run.
  ({int text, int run})? _pointed;

  /// Whether Command is held: the hand over [_pointed].
  var _command = false;

  /// Where a press with Command went down, until it comes up.
  Offset? _pressAt;

  /// Each table cell's box, by its block, row and column.
  final _cellKeys = <(int, int, int), GlobalKey>{};

  /// A press choosing cells, until it comes up.
  _TablePress? _tablePress;

  /// The table, by its block's number, a press went down in, until it
  /// lets go: a drag from it chooses cells and selects no words.
  int? _heldTable;

  /// The tables, by their blocks' numbers, a selection of words takes:
  /// drawn with every cell chosen.
  final _wordsTake = <int>{};

  /// A selection of words took the table of the [node]th block, or let it
  /// go.
  void _tableTaken(int node, bool taken) {
    void apply() {
      if (!mounted) return;
      if (taken ? _wordsTake.add(node) : _wordsTake.remove(node)) {
        setState(() {});
      }
    }

    // A selection let go as the page is built is told after it.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  /// Whether the last build drew cells chosen.
  var _showedCells = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_keyChanged);
    widget.cells?.choice.addListener(_choiceChanged);
  }

  @override
  void didUpdateWidget(MdRich old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _doc = MdDoc.parse(widget.text);
      _pointed = null;
      _cellKeys.clear();
    }
    if (old.cells?.choice != widget.cells?.choice) {
      old.cells?.choice.removeListener(_choiceChanged);
      widget.cells?.choice.addListener(_choiceChanged);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keyChanged);
    widget.cells?.choice.removeListener(_choiceChanged);
    super.dispose();
  }

  /// The cells chosen changed: drawn again when they are or were here.
  void _choiceChanged() {
    final cells = widget.cells;
    if (!mounted || cells == null) return;
    if (_showedCells || cells.choice._owner == cells.owner) setState(() {});
  }

  /// The cell of the table that is the [node]th block under [global].
  MdCell? _cellAt(int node, Offset global) {
    for (final MapEntry(key: (n, row, column), value: key)
        in _cellKeys.entries) {
      if (n != node) continue;
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if ((Offset.zero & box.size).contains(box.globalToLocal(global))) {
        return (row: row, column: column);
      }
    }
    return null;
  }

  /// A press in the table that is the [node]th block: its cell chosen, or
  /// with Command added to those chosen or taken from them, or with Shift
  /// the rectangle from where they were chosen to it.
  void _tableDown(int node, MdTable table, PointerDownEvent event) {
    final cells = widget.cells;
    if (cells == null) return;
    if (event.buttons & kSecondaryButton != 0) {
      _tableMenu(node, table, event, cells.choice, cells.owner);
      return;
    }
    if (event.buttons & kPrimaryButton == 0) return;
    final cell = _cellAt(node, event.position);
    if (cell == null) return;
    final choice = cells.choice..pressed(event.pointer);
    final keys = HardwareKeyboard.instance;
    final before = choice.cellsIn(cells.owner, node);
    if (keys.isShiftPressed) {
      if (choice.anchorIn(cells.owner, node) case final anchor?) {
        choice.choose(
          cells.owner,
          node,
          table,
          mdRectangle(anchor, cell),
          anchor: anchor,
        );
        _tablePress = _TablePress(node, table, anchor, const {});
        return;
      }
    }
    final command = primaryHeld(keys);
    final chosen = !command
        ? {cell}
        : before.contains(cell)
        ? before.difference({cell})
        : before.union({cell});
    choice.choose(cells.owner, node, table, chosen, anchor: cell);
    _tablePress = _TablePress(node, table, cell, command ? before : const {});
  }

  /// A right press in the table that is the [node]th block: the menu of
  /// its cells chosen, the whole table when the cell under it is not among
  /// them. «Сделай правую кнопку для копирования таблиц» (the owner,
  /// 2026-11-22).
  void _tableMenu(
    int node,
    MdTable table,
    PointerDownEvent event,
    MdCellChoice choice,
    Object owner,
  ) {
    final onMenu = choice.onMenu;
    if (onMenu == null) return;
    final cell = _cellAt(node, event.position);
    if (cell == null) return;
    choice.pressed(event.pointer);
    if (!choice.cellsIn(owner, node).contains(cell)) {
      choice.choose(
        owner,
        node,
        table,
        mdAllCells(table),
        anchor: (row: 0, column: 0),
      );
    }
    onMenu(event.position);
  }

  /// A press in a table moved into another cell: the rectangle between
  /// them chosen, with the cells chosen before it under Command.
  void _tableMove(PointerMoveEvent event) {
    final press = _tablePress;
    final cells = widget.cells;
    if (press == null || cells == null) return;
    final cell = _cellAt(press.node, event.position);
    if (cell == null || cell == (press.to ?? press.from)) return;
    press.to = cell;
    cells.choice.choose(
      cells.owner,
      press.node,
      press.table,
      press.before.union(mdRectangle(press.from, cell)),
      anchor: press.from,
    );
  }

  bool _keyChanged(KeyEvent event) {
    _point();
    return false;
  }

  void _hover(PointerEvent event) {
    _hoverAt = event.position;
    _point();
  }

  /// Takes [_pointed] anew, the link under [_hoverAt], and [_command].
  void _point() {
    if (!mounted || widget.links == null) return;
    final at = _hoverAt;
    final hit = at == null ? null : _hitAt(at);
    final run = hit == null ? null : _texts[hit.text].runs[hit.run];
    final pointed = run != null && run.ink & MdInk.link != 0
        ? (text: hit!.text, run: hit.run)
        : null;
    final command = primaryHeld();
    if (pointed == _pointed && command == _command) return;
    setState(() {
      _pointed = pointed;
      _command = command;
    });
  }

  /// The text, run and source under [global]; null off the words. A text's
  /// last word stands in a text of its own inside it ([_words]): the
  /// placeholder's place in the outer one is no run, and the inner one is
  /// asked next.
  _Hit? _hitAt(Offset global) {
    for (final (index, text) in _texts.indexed) {
      final paragraph = _paragraphIn(
        text.key.currentContext?.findRenderObject(),
      );
      if (paragraph == null || !paragraph.attached) continue;
      final local = paragraph.globalToLocal(global);
      if (!(Offset.zero & paragraph.size).contains(local)) continue;
      final caret = paragraph.getPositionForOffset(local).offset;
      for (final offset in [caret, caret - 1]) {
        if (offset < 0) continue;
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: offset, extentOffset: offset + 1),
        );
        if (!boxes.any((box) => box.toRect().contains(local))) continue;
        var start = 0;
        for (final (r, run) in text.runs.indexed) {
          final end = start + run.text.length;
          if (offset < end) {
            final unit = offset - start;
            return (
              text: index,
              run: r,
              source: unit < run.sources.length ? run.sources[unit] : -1,
            );
          }
          start = end;
        }
      }
    }
    return null;
  }

  /// Opens what is under [global]: its link, or a path its line names.
  void _open(Offset global) {
    final links = widget.links;
    final hit = _hitAt(global);
    if (links == null || hit == null) return;
    final text = _texts[hit.text];
    final run = text.runs[hit.run];
    final folder = widget.folder;
    String? target;
    if (run.target case final written?) {
      // A section of a page the bubble does not show.
      if (written.startsWith('#')) return;
      target = folder == null ? written : mdLinkPath(written, folder: folder);
    } else if (hit.source >= 0) {
      final (line, index) = text.lineOf(hit.source) ?? ('', -1);
      if (index < 0) return;
      target = lineLinkAt(links, line, index, folder: folder);
    }
    if (target == null) {
      links.journal('cmd-click: no link');
    } else if (!(widget.menu ?? _seeker).follow(
      target,
      global,
      folder: folder,
    )) {
      links.journal('cmd-click: a link, no menu to follow it');
    }
  }

  /// The key of the [index]th text, the same from build to build.
  GlobalKey _keyAt(int index) {
    while (_keys.length <= index) {
      _keys.add(GlobalKey());
    }
    return _keys[index];
  }

  /// Takes [runs] as the next text of the build, a part of the [logical]th
  /// of [mdRichTexts] starting [base] into it: its number.
  int _take(
    List<MdRun> runs,
    (String, int)? Function(int source) lineOf, {
    required int logical,
    int base = 0,
  }) {
    final index = _texts.length;
    _texts.add(_Text(_keyAt(index), runs, lineOf));
    while (_drawnIn.length <= logical) {
      _drawnIn.add([]);
    }
    _drawnIn[logical].add((text: index, base: base));
    return index;
  }

  /// The next of [mdRichTexts] the build lays out: its number.
  int _nextLogical() {
    _drawnIn.add([]);
    return _drawnIn.length - 1;
  }

  /// [runs], the [logical]th of [mdRichTexts], cut where the matches of
  /// [MdRich.found] in it start and end, each piece within one marked.
  List<MdRun> _marked(List<MdRun> runs, int logical) {
    final shown = widget.shown;
    final marks = [
      for (final (index, match) in widget.found.indexed)
        if (match.text == logical)
          (
            start: match.start,
            end: match.end,
            ink: index == shown ? _shownInk : _foundInk,
          ),
    ];
    if (marks.isEmpty) return runs;
    final marked = <MdRun>[];
    var at = 0;
    for (final run in runs) {
      final length = run.text.length;
      if (length == 0) {
        marked.add(run);
        continue;
      }
      final cuts = <int>{0, length};
      for (final mark in marks) {
        for (final cut in [mark.start - at, mark.end - at]) {
          if (cut > 0 && cut < length) cuts.add(cut);
        }
      }
      final sorted = cuts.toList()..sort();
      for (var k = 0; k + 1 < sorted.length; k++) {
        final (from, to) = (sorted[k], sorted[k + 1]);
        var ink = run.ink;
        for (final mark in marks) {
          if (mark.start <= at + from && at + to <= mark.end) ink |= mark.ink;
        }
        final piece = _slice(run, from, to);
        marked.add(
          ink == run.ink
              ? piece
              : MdRun(
                  piece.text,
                  piece.sources,
                  ink: ink,
                  target: run.target,
                  picture: run.picture,
                  standIn: run.standIn,
                  wraps: run.wraps,
                ),
        );
      }
      at += length;
    }
    return marked;
  }

  /// Tells [MdRich.onShown] where the match shown stands on the screen.
  void _tellShown() {
    final onShown = widget.onShown;
    final shown = widget.shown;
    if (!mounted || onShown == null || shown == null) return;
    if (shown >= widget.found.length) return;
    final match = widget.found[shown];
    if (match.text >= _drawnIn.length) return;
    Rect? around;
    for (final part in _drawnIn[match.text]) {
      final paragraph = _paragraphIn(
        _texts[part.text].key.currentContext?.findRenderObject(),
      );
      if (paragraph == null || !paragraph.attached || !paragraph.hasSize) {
        continue;
      }
      final length = _texts[part.text].runs.fold(
        0,
        (sum, run) => sum + run.text.length,
      );
      final start = math.max(0, match.start - part.base);
      final end = math.min(length, match.end - part.base);
      if (start >= end) continue;
      for (final box in paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      )) {
        final rect = MatrixUtils.transformRect(
          paragraph.getTransformTo(null),
          box.toRect(),
        );
        around = around == null ? rect : around.expandToInclude(rect);
      }
    }
    if (around != null) onShown(around);
  }

  /// The line of the source [source] is in and its place there.
  (String, int)? _docLineOf(int source) {
    final starts = _doc.lineStarts;
    if (starts.isEmpty) return null;
    var low = 0, high = starts.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (starts[middle] <= source) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return (_doc.sourceLines[low], source - starts[low]);
  }

  /// The line of the words as written that [source] is in, and its place.
  (String, int)? _plainLineOf(int source) {
    final words = widget.text;
    if (source < 0 || source >= words.length) return null;
    final start = source == 0 ? 0 : words.lastIndexOf('\n', source - 1) + 1;
    final end = words.indexOf('\n', source);
    return (
      words.substring(start, end < 0 ? words.length : end),
      source - start,
    );
  }

  /// Whether the last block is words, which the tail can stand at the end
  /// of.
  bool get _endsInWords =>
      !widget.markdown ||
      _doc.nodes.isNotEmpty &&
          switch (_doc.nodes.last.kind) {
            MdNodeKind.paragraph || MdNodeKind.heading => true,
            _ => false,
          };

  @override
  Widget build(BuildContext context) {
    _texts = [];
    _drawnIn = [];
    _showedCells = false;
    if (widget.onShown != null && widget.shown != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tellShown());
    }
    final brightness = Theme.of(context).brightness;
    final paint = _Paint(brightness);
    // The style's own colour when it has one: a prompt's words on History's
    // band.
    final base = (widget.style ?? Theme.of(context).textTheme.bodyMedium)!
        .copyWith(color: widget.style?.color ?? paint.text);
    final tail = widget.tail;
    final wrapped = tail != null && _endsInWords;
    final Widget words;
    if (!widget.markdown) {
      final written = widget.text;
      final runs = <MdRun>[];
      void run(int from, int to, [int ink = 0]) {
        if (to <= from) return;
        runs.add(
          MdRun(
            written.substring(from, to),
            List.generate(to - from, (i) => from + i),
            ink: ink,
          ),
        );
      }

      var at = 0;
      for (final question in widget.questions) {
        final from = question.start.clamp(at, written.length);
        final to = question.end.clamp(from, written.length);
        run(at, from);
        run(from, to, MdInk.question);
        at = to;
      }
      run(at, written.length);
      words = _words(
        runs.isEmpty ? [MdRun(written, const [])] : runs,
        base,
        paint,
        lineOf: _plainLineOf,
        room: wrapped ? widget.tailWidth : 0,
      );
    } else {
      final blocks = <Widget>[];
      for (final (index, node) in _doc.nodes.indexed) {
        final last = index == _doc.nodes.length - 1;
        final block = _block(
          index,
          node,
          base,
          paint,
          room: wrapped && last ? widget.tailWidth : 0,
        );
        final around = _around(node, block, base, paint);
        blocks.add(
          Padding(
            padding: EdgeInsets.only(
              top: index == 0 ? 0 : (node.gapBefore ? 8 : 2),
            ),
            // A block's words selected as one: its item's marker and its
            // words together.
            child: widget.cells == null
                ? around
                : _SelectionJoin(child: around),
          ),
        );
      }
      final column = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: blocks,
      );
      // The blocks selected copy a line each: Flutter joins what is
      // selected with nothing between, «Починил ряд.•раз•двакод».
      words = widget.cells == null
          ? column
          : _SelectionJoin(separator: '\n', child: column);
    }
    final Widget drawn;
    if (tail == null) {
      drawn = words;
    } else if (wrapped) {
      drawn = Stack(
        children: [
          words,
          Positioned(right: 0, bottom: 1, child: tail),
        ],
      );
    } else {
      // Under the last block on the right, the words at least as wide as
      // the tail: the column as wide as they, with no intrinsic pass.
      drawn = Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: widget.tailWidth),
            child: words,
          ),
          const SizedBox(height: 2),
          tail,
        ],
      );
    }
    final links = widget.links;
    if (links == null) return drawn;
    final pointed = MouseRegion(
      opaque: false,
      onEnter: _hover,
      onHover: _hover,
      onExit: (_) {
        _hoverAt = null;
        _point();
      },
      child: Listener(
        onPointerDown: (event) =>
            _pressAt = event.buttons == kPrimaryButton && primaryHeld()
            ? event.position
            : null,
        onPointerUp: (event) {
          final at = _pressAt;
          _pressAt = null;
          if (at == null || (event.position - at).distance > kTouchSlop) {
            return;
          }
          _open(at);
        },
        onPointerCancel: (_) => _pressAt = null,
        // The text under a selection area stands in a region of its own
        // with the selection's cursor ([Text]), over this one.
        child: DefaultSelectionStyle.merge(
          mouseCursor: _pointed != null && _command
              ? SystemMouseCursors.click
              : null,
          child: drawn,
        ),
      ),
    );
    if (widget.menu != null) return pointed;
    return ConsoleFileMenu(links: links, controller: _seeker, child: pointed);
  }

  /// [runs] as one text in [style], [room] kept free at its end.
  ///
  /// The room is one piece with the last word: both in one placeholder, a
  /// text of its own beside the room, so that a line with no space for them
  /// sends the word down with the room. A word joiner does not hold them:
  /// the engine breaks a line before a placeholder whatever stands before
  /// it, and the time stood alone on a line.
  Widget _words(
    List<MdRun> runs,
    TextStyle style,
    _Paint paint, {
    required (String, int)? Function(int source) lineOf,
    double room = 0,
  }) {
    final logical = _nextLogical();
    runs = _marked(runs, logical);
    if (room <= 0) {
      final index = _take(runs, lineOf, logical: logical);
      return Text.rich(
        textWidthBasis: TextWidthBasis.longestLine,
        key: _texts[index].key,
        TextSpan(style: style, children: _spans(runs, paint, index)),
      );
    }
    final (head, last) = _lastWord(runs);
    final index = _take(head, lineOf, logical: logical);
    final word = _take(
      last,
      lineOf,
      logical: logical,
      base: head.fold(0, (sum, run) => sum + run.text.length),
    );
    return Text.rich(
      textWidthBasis: TextWidthBasis.longestLine,
      key: _texts[index].key,
      TextSpan(
        style: style,
        children: [
          ..._spans(head, paint, index),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                // A word wider than the line, a path most often, breaks
                // inside its own share of the line rather than past its end.
                Flexible(
                  child: Text.rich(
                    textWidthBasis: TextWidthBasis.longestLine,
                    key: _texts[word].key,
                    TextSpan(style: style, children: _spans(last, paint, word)),
                  ),
                ),
                SizedBox(width: room),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// [runs] cut before their last word: what comes before it, and the word,
  /// which may span runs, `**слово**.`.
  static (List<MdRun>, List<MdRun>) _lastWord(List<MdRun> runs) {
    final head = [...runs];
    final word = <MdRun>[];
    final space = RegExp(r'\s');
    while (head.isNotEmpty) {
      final run = head.removeLast();
      final cut = run.text.lastIndexOf(space);
      if (cut < 0) {
        word.insert(0, run);
        continue;
      }
      if (cut + 1 < run.text.length) {
        word.insert(0, _slice(run, cut + 1, run.text.length));
      }
      head.add(_slice(run, 0, cut + 1));
      break;
    }
    return (head, word);
  }

  static MdRun _slice(MdRun run, int start, int end) => MdRun(
    run.text.substring(start, end),
    end <= run.sources.length ? run.sources.sublist(start, end) : const [],
    ink: run.ink,
    target: run.target,
    picture: run.picture,
    standIn: run.standIn,
    wraps: run.wraps,
  );

  /// [block] behind its quotes' bars and its item's marker, or indented
  /// under the item it continues.
  Widget _around(MdNode node, Widget block, TextStyle base, _Paint paint) {
    var drawn = block;
    final item = node.item;
    final em = (base.fontSize ?? 14) * 0.6;
    if (item != null) {
      final marker = switch (item.task) {
        true => '☑',
        false => '☐',
        null =>
          item.marker == '-' || item.marker == '*' || item.marker == '+'
              ? '•'
              : item.marker,
      };
      drawn = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: em * 3,
            child: Text(
              marker,
              style: base.copyWith(color: paint.quiet),
              textAlign: TextAlign.right,
            ),
          ),
          SizedBox(width: em),
          Flexible(child: drawn),
        ],
      );
    }
    // The item's own column is its marker's: what stands in it is the
    // marker's row, and its continuation under the words.
    final indent = item == null ? node.indent : item.column;
    if (indent > 0) {
      drawn = Padding(
        padding: EdgeInsets.only(left: indent * em + (item == null ? em : 0)),
        child: drawn,
      );
    }
    for (var q = 0; q < node.quotes; q++) {
      drawn = Container(
        padding: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: paint.quiet, width: 3)),
        ),
        child: drawn,
      );
    }
    return drawn;
  }

  Widget _block(
    int index,
    MdNode node,
    TextStyle base,
    _Paint paint, {
    required double room,
  }) {
    switch (node.kind) {
      case MdNodeKind.rule:
        return SizedBox(
          width: 120,
          child: Divider(height: 9, color: paint.rule),
        );
      case MdNodeKind.code:
        final logical = _nextLogical();
        final runs = _marked(mdRuns(_doc, index), logical);
        final at = _take(runs, _docLineOf, logical: logical);
        final codeStyle = base.copyWith(color: paint.code);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: paint.codeGround,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text.rich(
            textWidthBasis: TextWidthBasis.longestLine,
            key: _texts[at].key,
            TextSpan(
              style: codeStyle,
              children: [
                for (final run in runs)
                  TextSpan(text: run.text, style: _codeStyle(run.ink, paint)),
              ],
            ),
            softWrap: true,
          ),
        );
      case MdNodeKind.table:
        // The cells' numbers among the texts taken here, in this build's
        // order: the table lays its cells out later, in its own build.
        final first = _drawnIn.length;
        final table = node.table!;
        for (
          var k = 0;
          k < table.header.length * (table.rows.length + 1);
          k++
        ) {
          _nextLogical();
        }
        final cells = widget.cells;
        // Taken whole by a selection of words, as the cells chosen are
        // drawn.
        final chosen = _wordsTake.contains(index)
            ? mdAllCells(table)
            : cells?.choice.cellsIn(cells.owner, index) ?? const <MdCell>{};
        if (chosen.isNotEmpty) _showedCells = true;
        final drawn = _TableDrawn(
          table: table,
          chosen: chosen,
          chosenGround: paint.chosen,
          cellKey: (row, column) =>
              _cellKeys.putIfAbsent((index, row, column), GlobalKey.new),
          cell: (text, {required bool header, required int at}) {
            final style = header
                ? base.copyWith(fontWeight: FontWeight.bold)
                : base;
            final logical = first + at;
            final runs = _marked(_cellRuns(text, _doc.references), logical);
            final taken = _take(
              runs,
              (source) => source < text.length ? (text, source) : null,
              logical: logical,
            );
            return (
              key: _texts[taken].key,
              span: TextSpan(
                style: style,
                children: _spans(runs, paint, taken),
              ),
            );
          },
          line: paint.rule,
          headerGround: paint.codeGround,
        );
        if (cells == null) return drawn;
        // Its cells are chosen, not its words: a press takes a cell, a drag
        // the rectangle it goes over, as in History. A selection of words
        // from outside it takes it whole, and copies it in frames, as
        // History's: «выделение текста вокруг таблицы сейчас не выделяет
        // таблицу» (the owner's TODO.md, 2026-11-22).
        return _TableSelection(
          copied: () => mdCopyFramed(table, mdAllCells(table)),
          held: () => _heldTable == index,
          onTaken: (taken) => _tableTaken(index, taken),
          child: SelectionContainer.disabled(
            child: Listener(
              onPointerDown: (event) {
                _heldTable = index;
                _tableDown(index, table, event);
              },
              onPointerMove: _tableMove,
              onPointerUp: (_) {
                _tablePress = null;
                _heldTable = null;
              },
              onPointerCancel: (_) {
                _tablePress = null;
                _heldTable = null;
              },
              child: drawn,
            ),
          ),
        );
      case MdNodeKind.paragraph || MdNodeKind.heading:
        // A heading is the text's own size, bold in the accent: «размер
        // заголовков в ответах сессии такого же размера, как весь текст»
        // (the owner, 2026-11-20).
        final style = node.kind == MdNodeKind.heading
            ? base.copyWith(color: paint.accent, fontWeight: FontWeight.bold)
            : base;
        return _words(
          mdRuns(_doc, index),
          style,
          paint,
          lineOf: _docLineOf,
          room: room,
        );
    }
  }

  /// [runs] of the [text]th text in the console's colours, as History's
  /// grid inks them (`MdGlyphs.styleOf`): code and links in Claude Code's,
  /// quiet words in its grey, the accent in the window's green; the link
  /// under the mouse underlined.
  List<InlineSpan> _spans(List<MdRun> runs, _Paint paint, int text) => [
    for (final (r, run) in runs.indexed)
      () {
        final ink = run.ink;
        var style = const TextStyle();
        if (ink & MdInk.code != 0) {
          style = style.copyWith(
            color: paint.code,
            backgroundColor: paint.codeGround,
          );
        } else if (ink & MdInk.quiet != 0) {
          style = style.copyWith(color: paint.quiet);
        }
        if (ink & MdInk.accent != 0) {
          style = style.copyWith(color: paint.accent);
        }
        if (ink & (MdInk.bold | MdInk.question) != 0) {
          style = style.copyWith(fontWeight: FontWeight.bold);
        }
        if (ink & MdInk.italic != 0) {
          style = style.copyWith(fontStyle: FontStyle.italic);
        }
        final pointed = _pointed == (text: text, run: r);
        final lines = <TextDecoration>[
          if (pointed) TextDecoration.underline,
          if (ink & MdInk.strike != 0) TextDecoration.lineThrough,
        ];
        if (lines.isNotEmpty) {
          style = style.copyWith(decoration: TextDecoration.combine(lines));
        }
        // A link in code keeps code's colour, as Claude Code's does.
        if (ink & MdInk.link != 0 && ink & MdInk.code == 0) {
          style = style.copyWith(color: paint.link);
        }
        if (_foundStyle(ink, paint) case final found?) {
          style = style.merge(found);
        }
        return TextSpan(text: run.text, style: style);
      }(),
  ];
}

/// A code block's run of [ink]: its tone's colour, a match's ground.
TextStyle? _codeStyle(int ink, _Paint paint) {
  final colour = codeToneColour(MdInk.toneOf(ink), paint.brightness);
  final found = _foundStyle(ink, paint);
  if (colour == null) return found;
  return TextStyle(color: colour).merge(found);
}

/// The ground of a match of ⌘F on a run of [ink]; none off the matches.
TextStyle? _foundStyle(int ink, _Paint paint) => switch (ink) {
  _ when ink & _shownInk != 0 => TextStyle(backgroundColor: paint.foundShown),
  _ when ink & _foundInk != 0 => TextStyle(backgroundColor: paint.found),
  _ => null,
};

/// The first paragraph at or under [object].
RenderParagraph? _paragraphIn(RenderObject? object) {
  if (object == null || object is RenderParagraph) {
    return object as RenderParagraph?;
  }
  RenderParagraph? found;
  object.visitChildren((child) => found ??= _paragraphIn(child));
  return found;
}

/// The console's colours for one brightness, as History's grid has them
/// (`MdPaint`).
final class _Paint {
  _Paint(this.brightness)
    : text = consoleTheme(brightness).foreground,
      code = claudeTheme(brightness).code,
      link = claudeTheme(brightness).link,
      quiet = claudeTheme(brightness).inactive,
      accent = consoleAccent(brightness),
      rule = claudeTheme(brightness).inactive.withValues(alpha: 0.6),
      codeGround = consoleTheme(brightness).foreground.withValues(alpha: 0.08),
      // History's grid's ([MdPaint.found], [MdPaint.foundShown]).
      chosen = consoleTheme(brightness).selection,
      found = const Color(0x55EA5C00),
      foundShown = brightness == Brightness.light
          ? const Color(0xFFA8AC94)
          : const Color(0xFF9E6A03);

  final Brightness brightness;
  final Color text, code, link, quiet, accent, rule, codeGround;
  final Color found, foundShown;

  /// The ground of a table's cells chosen: the console's selection's.
  final Color chosen;
}

/// A markdown table laid out here rather than by [Table]: each column as
/// wide as its widest cell, up to [_most], its cells wrapping under that,
/// each row as high as its highest cell, with a line round the table, under
/// the header and between the columns and rows (the owner, 2026-11-20:
/// «таблицы рисуй вручную»). Wider than the room, it scrolls sideways.
/// Its child's words selected as one text, [separator] between the parts.
class _SelectionJoin extends StatefulWidget {
  const _SelectionJoin({this.separator = '', required this.child});

  final String separator;
  final Widget child;

  @override
  State<_SelectionJoin> createState() => _SelectionJoinState();
}

class _SelectionJoinState extends State<_SelectionJoin> {
  late final _joined = _Joined(widget.separator);

  @override
  void dispose() {
    _joined.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _joined, child: widget.child);
}

/// What is selected under a [_SelectionJoin], copied with its separator.
class _Joined extends StaticSelectionContainerDelegate {
  _Joined(this.separator);

  final String separator;

  @override
  SelectedContent? getSelectedContent() {
    final parts = [
      for (final selectable in selectables)
        if (selectable.getSelectedContent()?.plainText case final text?
            when text.isNotEmpty)
          text,
    ];
    if (parts.isEmpty) return null;
    return SelectedContent(plainText: parts.join(separator));
  }
}

/// A table in a selection of words: one piece, taken whole by a selection
/// that reaches it from outside, and copied as [copied] says. A press in
/// it chooses cells: while [held], no selection takes it.
class _TableSelection extends SingleChildRenderObjectWidget {
  const _TableSelection({
    required this.copied,
    required this.held,
    required this.onTaken,
    super.child,
  });

  final String Function() copied;
  final bool Function() held;
  final ValueChanged<bool> onTaken;

  @override
  _RenderTableSelection createRenderObject(BuildContext context) =>
      _RenderTableSelection(copied, held, onTaken)
        ..registrar = SelectionContainer.maybeOf(context);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTableSelection renderObject,
  ) {
    renderObject
      ..copied = copied
      ..held = held
      ..onTaken = onTaken
      ..registrar = SelectionContainer.maybeOf(context);
  }
}

class _RenderTableSelection extends RenderProxyBox
    with Selectable, SelectionRegistrant {
  _RenderTableSelection(this.copied, this.held, this.onTaken);

  String Function() copied;
  bool Function() held;
  ValueChanged<bool> onTaken;

  final _geometry = ValueNotifier(
    const SelectionGeometry(status: SelectionStatus.none, hasContent: true),
  );

  /// The selection's edges, in the table's own points; null with none.
  Offset? _start;
  Offset? _end;

  bool get _taken => _geometry.value.status == SelectionStatus.uncollapsed;

  @override
  SelectionGeometry get value => _geometry.value;

  @override
  void addListener(VoidCallback listener) => _geometry.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _geometry.removeListener(listener);

  @override
  List<Rect> get boundingBoxes => [Offset.zero & size];

  void _update() {
    final was = _taken;
    final start = _start;
    final end = _end;
    final span = start == null || end == null
        ? Rect.zero
        : Rect.fromPoints(start, end);
    if (span.isEmpty || held()) {
      _geometry.value = const SelectionGeometry(
        status: SelectionStatus.none,
        hasContent: true,
      );
    } else {
      final whole = Offset.zero & size;
      final first = SelectionPoint(
        localPosition: whole.bottomLeft,
        lineHeight: whole.height,
        handleType: TextSelectionHandleType.left,
      );
      final last = SelectionPoint(
        localPosition: whole.bottomRight,
        lineHeight: whole.height,
        handleType: TextSelectionHandleType.right,
      );
      final reversed =
          start!.dy > end!.dy || (start.dy == end.dy && start.dx > end.dx);
      _geometry.value = SelectionGeometry(
        status: SelectionStatus.uncollapsed,
        hasContent: true,
        startSelectionPoint: reversed ? last : first,
        endSelectionPoint: reversed ? first : last,
        selectionRects: [whole],
      );
    }
    if (_taken != was) onTaken(_taken);
  }

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    var result = SelectionResult.none;
    final whole = Offset.zero & size;
    switch (event.type) {
      case SelectionEventType.startEdgeUpdate:
      case SelectionEventType.endEdgeUpdate:
        final point = globalToLocal(
          (event as SelectionEdgeUpdateEvent).globalPosition,
        );
        final adjusted = SelectionUtils.adjustDragOffset(whole, point);
        if (event.type == SelectionEventType.startEdgeUpdate) {
          _start = adjusted;
        } else {
          _end = adjusted;
        }
        result = SelectionUtils.getResultBasedOnRect(whole, point);
      case SelectionEventType.clear:
        _start = _end = null;
      case SelectionEventType.selectAll:
      case SelectionEventType.selectWord:
      case SelectionEventType.selectParagraph:
        _start = Offset.zero;
        _end = whole.bottomRight;
        result = SelectionResult.end;
      case SelectionEventType.granularlyExtendSelection:
        result = SelectionResult.end;
        final extend = event as GranularlyExtendSelectionEvent;
        if (_start == null || _end == null) {
          _start = _end = extend.forward ? Offset.zero : whole.bottomRight;
        }
        final to = extend.forward ? whole.bottomRight : Offset.zero;
        if (extend.isEnd) {
          if (to == _end) {
            result = extend.forward
                ? SelectionResult.next
                : SelectionResult.previous;
          }
          _end = to;
        } else {
          if (to == _start) {
            result = extend.forward
                ? SelectionResult.next
                : SelectionResult.previous;
          }
          _start = to;
        }
      case SelectionEventType.directionallyExtendSelection:
        result = SelectionResult.end;
        final extend = event as DirectionallyExtendSelectionEvent;
        final dx = globalToLocal(Offset(extend.dx, 0)).dx;
        final to = dx < 0 ? Offset.zero : whole.bottomRight;
        if (extend.isEnd) {
          _end = to;
        } else {
          _start = to;
        }
    }
    _update();
    return result;
  }

  @override
  SelectedContent? getSelectedContent() =>
      _taken ? SelectedContent(plainText: copied()) : null;

  @override
  SelectedContentRange? getSelection() => _taken
      ? SelectedContentRange(startOffset: 0, endOffset: contentLength)
      : null;

  @override
  int get contentLength => copied().length;

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) {}

  @override
  void dispose() {
    super.dispose();
    _geometry.dispose();
  }
}

final class _TableDrawn extends StatelessWidget {
  const _TableDrawn({
    required this.table,
    required this.cell,
    required this.line,
    required this.headerGround,
    this.chosen = const {},
    this.chosenGround,
    this.cellKey,
  });

  final MdTable table;

  /// The cells chosen, on [chosenGround].
  final Set<MdCell> chosen;
  final Color? chosenGround;

  /// The key of the box of the cell in [row] and [column], the header's 0.
  final GlobalKey Function(int row, int column)? cellKey;

  /// The [at]th cell, counted row by row from the header's first.
  final ({Key key, TextSpan span}) Function(
    String text, {
    required bool header,
    required int at,
  })
  cell;
  final Color line;
  final Color headerGround;

  /// The widest a column is laid out, its words wrapping under it.
  static const _most = 320.0;
  static const _pad = EdgeInsets.symmetric(horizontal: 8, vertical: 4);

  @override
  Widget build(BuildContext context) {
    final count = table.header.length;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    List<({Key key, TextSpan span})> spans(List<String> row, int r) => [
      for (var c = 0; c < count; c++)
        cell(c < row.length ? row[c] : '', header: r == 0, at: r * count + c),
    ];
    final rows = [
      spans(table.header, 0),
      for (final (r, row) in table.rows.indexed) spans(row, r + 1),
    ];
    final widths = List.filled(count, 0.0);
    for (final row in rows) {
      for (final (c, cell) in row.indexed) {
        final painter = TextPainter(
          text: cell.span,
          textDirection: direction,
          textScaler: scaler,
        )..layout();
        widths[c] = math.max(
          widths[c],
          math.min(painter.width.ceilToDouble() + 1, _most),
        );
        painter.dispose();
      }
    }
    TextAlign align(int c) =>
        switch (c < table.aligns.length ? table.aligns[c] : MdAlign.none) {
          MdAlign.right => TextAlign.right,
          MdAlign.centre => TextAlign.center,
          _ => TextAlign.left,
        };
    final side = BorderSide(color: line);
    Widget drawnRow(int r) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (c, cell) in rows[r].indexed)
            Container(
              key: cellKey?.call(r, c),
              width: widths[c] + _pad.horizontal,
              padding: _pad,
              decoration: BoxDecoration(
                color: chosen.contains((row: r, column: c))
                    ? chosenGround
                    : r == 0
                    ? headerGround
                    : null,
                border: Border(
                  left: c == 0 ? BorderSide.none : side,
                  top: r == 0 ? BorderSide.none : side,
                ),
              ),
              child: Text.rich(
                textWidthBasis: TextWidthBasis.longestLine,
                cell.span,
                key: cell.key,
                textAlign: align(c),
              ),
            ),
        ],
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.fromBorderSide(side),
          borderRadius: BorderRadius.circular(4),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [for (var r = 0; r < rows.length; r++) drawnRow(r)],
          ),
        ),
      ),
    );
  }
}
