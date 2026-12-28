import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:xterm2/xterm.dart';

import '../core/native/native_control.dart';
import '../core/platform/platform_keys.dart';
import '../markdown/md_copy.dart';
import 'console_table.dart';

/// What a copy of chosen cells gives.
enum ConsoleCopy {
  /// Cmd-C: their table in frames ([mdCopyFramed]).
  table,

  /// Cmd-Shift-C: their words alone ([mdCopyContent]).
  words,

  /// Cmd-Option-C: their table as Markdown ([mdCopyTable]).
  markdown,
}

/// Cells of a table drawn in a console chosen as in the Markdown view: the
/// owner's question of 2026-11-11, «можем мы такое же выделение таблиц
/// сделать и в консоли?».
///
/// An upright of the frame takes its row, a line across its column, a
/// corner or a crossing the whole table (the owner's words of 2026-11-11);
/// a drag from an upright the rows it goes over, from a line across the
/// columns.
/// The blank of a cell, the header's too, takes the cell and a drag from it
/// the rectangle; a third click in a cell takes the cell; Command adds or
/// takes away. A press on the words of a cell is the terminal's own
/// selection, the program's, until it is dragged into another cell, which
/// takes it on; a Command-press on a
/// link is the link's. Chosen cells are painted in the selection's colour,
/// their frame with them as the Markdown view lights it
/// ([ConsoleTable.paintedOf]); a press out of the table, or a write that
/// changes it, lets them go.
///
/// The program hears no press taken, so that a selection of its own, as
/// Claude Code draws one, would stay; it is sent a click to let it go.
/// Its own selection takes a table whole, as the Markdown view's does (the
/// owner's TODO.md, «можем мы при попытке выделить внешний текст вместе с
/// таблицей сразу выделять всю таблицу?»): a drag from out of a table
/// into it is heard at its far corner, and words of a cell dragged out of
/// their table start it over at the corner they go away from.
final class ConsoleTableCells implements TerminalPress {
  ConsoleTableCells({
    required this._terminal,
    required this._controller,
    required this._color,
    required this._isLink,
    this._onChoose,
    this._askDoubleClick = _hostDoubleClick,
  }) {
    _askWait();
  }

  static Future<Duration?> _hostDoubleClick() =>
      const NativeControl().doubleClickInterval();

  final Terminal _terminal;
  final TerminalController _controller;
  final Color Function() _color;
  final bool Function(CellOffset cell) _isLink;

  /// How soon a click after the last is its second, as the owner set it in
  /// the system; asked again at each press, for they may change it any time.
  final Future<Duration?> Function() _askDoubleClick;
  var _doubleClick = kDoubleTapTimeout;

  void _askWait() => unawaited(
    _askDoubleClick().then((wait) => _doubleClick = wait ?? _doubleClick),
  );

  /// Called as cells are chosen.
  final VoidCallback? _onChoose;

  ConsoleTable? _table;
  var _cells = <MdCell>{};
  final _painted = <TerminalHighlight>[];
  CellAnchor? _corner;
  _Press? _press;
  _Lines? _framePress;
  var _checking = false;

  /// The last click the program heard, the user's or one sent.
  ({CellOffset cell, DateTime at})? _heard;

  /// The press the program hears, held: where its selection starts, and
  /// the table it went down in, whose cells' words it selects as they are.
  ({CellOffset cell, ConsoleTable? own})? _held;

  /// The last press in a cell, and how many clicks it makes.
  ({ConsoleTable table, MdCell cell, DateTime at, int clicks})? _last;

  /// The cells chosen; none when no table's are.
  Set<MdCell> get chosen => Set.unmodifiable(_cells);

  late final _lines = _BufferLines(_terminal);

  @override
  bool down(CellOffset cell) {
    _press = null;
    _framePress = null;
    _held = null;
    final now = clock.now();
    _askWait();
    final table = consoleTableAt(_lines, cell.x, cell.y);
    if (table == null) {
      _last = null;
      letGo();
    }
    final taken = table != null && _downIn(table, cell, now);
    if (taken) {
      _letProgramGo(table, cell, now);
    } else {
      _heard = (cell: cell, at: now);
      _held = (cell: cell, own: table);
    }
    return taken;
  }

  bool _downIn(ConsoleTable table, CellOffset cell, DateTime now) {
    final command = primaryHeld();
    final row = table.rowAt(cell.y);
    final upright = table.edges.contains(cell.x);
    if (row == null || upright) {
      _last = null;
      final column = table.columnAt(cell.x);
      final some = switch (row) {
        _ when row == null && upright => mdAllCells(table.table),
        null => mdColumnCells(table.table, column!),
        _ => mdRowCells(table.table, row),
      };
      final before = _cellsOf(table);
      _choose(table, command ? _toggled(table, some) : some);
      // A drag from an upright takes the rows it goes over, one from a line
      // across the columns, as in the Markdown view: the owner's words of
      // 2026-11-12, «а выделение строк и стобцов протяжкой в консоли можно
      // сделать?».
      if (!(row == null && upright)) {
        _framePress = _Lines(
          table,
          rows: row != null,
          from: row ?? column!,
          command: command,
          before: before,
        );
      }
      return true;
    }
    final at = table.cellAt(cell.x, cell.y)!;
    final clicks = _clicksAt(table, at, now);
    final text = _lines.at(cell.x, cell.y) != ' ';
    if (command && text && _isLink(cell)) return false;
    if (clicks >= 3 && !command) {
      _choose(table, {at});
      return true;
    }
    _press = _Press(
      table,
      at,
      command: command,
      text: text && !command,
      before: _cellsOf(table),
    );
    if (command) return true;
    // A header cell is a cell as a row's is: TODO.md, the owner's, «сейчас
    // нельзя выделить текст внутри заголовка», and their words of
    // 2026-11-11, «сделай выделение в ячейке заголовка точно таким же, как
    // в обычной ячейке»; a line across takes the column.
    if (text) {
      letGo();
      return false;
    }
    _choose(table, {at});
    return true;
  }

  /// How many clicks a press on [cell] makes: the next of the last, in the
  /// same cell within the system's wait for a double click.
  int _clicksAt(ConsoleTable table, MdCell cell, DateTime now) {
    final last = _last;
    final clicks =
        last != null &&
            _sameTable(table, last.table) &&
            last.cell == cell &&
            now.difference(last.at) < _doubleClick
        ? last.clicks + 1
        : 1;
    _last = (table: table, cell: cell, at: now, clicks: clicks);
    return clicks;
  }

  @override
  bool move(CellOffset cell) {
    if (_framePress case final lines?) {
      _moveLines(lines, cell);
      return true;
    }
    final press = _press;
    if (press == null) return false;
    final table = press.table;
    if (press.text && (cell.y < table.top || cell.y > table.bottom)) {
      _startOver(table, down: cell.y > table.bottom);
      return false;
    }
    final to = table.cellAt(cell.x, cell.y);
    if (to == null || to == press.to) return !press.text;
    if (!press.cells && to == press.from) return !press.text;
    if (press.text) {
      // The program's selection, dragged out of its cell: the press is
      // taken here, and the program is let go once it has the button back.
      press.text = false;
      _last = null;
      final now = clock.now();
      scheduleMicrotask(() => _letProgramGo(press.table, cell, now));
    }
    press
      ..cells = true
      ..to = to;
    final rectangle = mdRectangle(press.from, to);
    _choose(
      press.table,
      press.command ? press.before.union(rectangle) : rectangle,
    );
    return true;
  }

  /// A press on the frame moved: the rows, or the columns, from where it
  /// went down to the one [cell] is in; none on a line that parts them.
  void _moveLines(_Lines lines, CellOffset cell) {
    final table = lines.table;
    if (cell.y < table.top || cell.y > table.bottom) return;
    final to = lines.rows ? table.rowAt(cell.y) : table.columnAt(cell.x);
    if (to == null || to == lines.to) return;
    lines.to = to;
    final some = {
      for (var i = math.min(lines.from, to); i <= math.max(lines.from, to); i++)
        ...(lines.rows
            ? mdRowCells(table.table, i)
            : mdColumnCells(table.table, i)),
    };
    _choose(table, lines.command ? lines.before.union(some) : some);
  }

  @override
  CellOffset heardAt(CellOffset cell) {
    final held = _held;
    if (held == null) return cell;
    final table = _tableOn(cell.x, cell.y);
    if (table == null || _sameTable(table, held.own)) return cell;
    final from = held.cell;
    final down = cell.y > from.y || cell.y == from.y && cell.x >= from.x;
    return down
        ? CellOffset(table.right, table.bottom)
        : CellOffset(table.left, table.top);
  }

  /// The table drawn over line [y], [x] in it or beside it.
  ConsoleTable? _tableOn(int x, int y) {
    final at = consoleTableAt(_lines, x, y);
    if (at != null || y < 0 || y >= _lines.count) return at;
    for (var left = 0; left < _lines.width(y); left++) {
      if (_lines.at(left, y) == ' ') continue;
      return consoleTableAt(_lines, left, y);
    }
    return null;
  }

  /// The program's selection of words in a cell, dragged out of [table],
  /// pressed again at the corner it goes away from, so that it takes the
  /// table whole; more than a cell away, it is no second click.
  void _startOver(ConsoleTable table, {required bool down}) {
    final corner = down
        ? CellOffset(table.left, table.top)
        : CellOffset(table.right, table.bottom);
    _press = null;
    _held = (cell: corner, own: null);
    final y = corner.y - _terminal.buffer.scrollBack;
    _terminal.mouseInput(
      TerminalMouseButton.left,
      TerminalMouseButtonState.down,
      CellOffset(corner.x, y.clamp(0, _terminal.viewHeight - 1)),
    );
    _heard = (cell: corner, at: clock.now());
  }

  @override
  void up(CellOffset cell) {
    _framePress = null;
    final press = _press;
    _press = null;
    if (press == null || press.cells || !press.command) return;
    _choose(press.table, _toggled(press.table, {press.from}));
  }

  @override
  void cancel() {
    _press = null;
    _framePress = null;
  }

  /// Sends the program a click by [cell], so that a selection of its own
  /// goes. Not by the last it heard within half a second: that one would
  /// make it a double click, which selects a word.
  void _letProgramGo(ConsoleTable table, CellOffset cell, DateTime now) {
    final heard = _heard;
    var at = cell;
    if (heard != null && now.difference(heard.at) < _programsWait) {
      bool far(CellOffset c) =>
          (c.x - heard.cell.x).abs() > 1 || (c.y - heard.cell.y).abs() > 1;
      if (!far(cell)) {
        final frame = [
          for (final y in [cell.y, table.top, table.bottom])
            for (final x in [table.left, table.right]) CellOffset(x, y),
        ];
        final away = frame.where(far);
        if (away.isEmpty) return;
        at = away.first;
      }
    }
    final y = at.y - _terminal.buffer.scrollBack;
    if (y < 0) return;
    final shown = CellOffset(at.x, y);
    _terminal
      ..mouseInput(
        TerminalMouseButton.left,
        TerminalMouseButtonState.down,
        shown,
      )
      ..mouseInput(
        TerminalMouseButton.left,
        TerminalMouseButtonState.up,
        shown,
      );
    _heard = (cell: at, at: now);
  }

  /// The chosen cells' text as [how] says; null with none chosen.
  String? copy(ConsoleCopy how) {
    final table = _table?.table;
    if (table == null || _cells.isEmpty) return null;
    return switch (how) {
      ConsoleCopy.table => mdCopyFramed(table, _cells, text: _verbatim),
      ConsoleCopy.words => mdCopyContent(table, _cells),
      ConsoleCopy.markdown => mdCopyTable(table, _cells),
    };
  }

  /// Lets the chosen cells go.
  void letGo() {
    _unpaint();
    _corner?.dispose();
    _corner = null;
    _table = null;
    _cells = {};
    _terminal.removeListener(_changed);
  }

  void dispose() => letGo();

  Set<MdCell> _cellsOf(ConsoleTable table) =>
      _sameTable(table, _table) ? _cells : const {};

  Set<MdCell> _toggled(ConsoleTable table, Set<MdCell> some) {
    final cells = _cellsOf(table);
    return cells.containsAll(some) ? cells.difference(some) : cells.union(some);
  }

  void _choose(ConsoleTable table, Set<MdCell> cells) {
    if (cells.isEmpty) {
      letGo();
      return;
    }
    if (_table == null) _terminal.addListener(_changed);
    _corner?.dispose();
    _corner = _terminal.buffer.createAnchor(table.left, table.top);
    _table = table;
    _cells = cells;
    _controller.clearSelection();
    _paint();
    _onChoose?.call();
  }

  void _paint() {
    _unpaint();
    final table = _table;
    if (table == null) return;
    final buffer = _terminal.buffer;
    for (final (:y, :from, :to) in table.paintedOf(_cells)) {
      _painted.add(
        _controller.highlight(
          p1: buffer.createAnchor(from, y),
          p2: buffer.createAnchor(to, y),
          color: _color(),
        ),
      );
    }
  }

  void _unpaint() {
    for (final highlight in _painted) {
      highlight.dispose();
    }
    _painted.clear();
  }

  /// The terminal was written to: once a burst is over, the table is read
  /// again where its corner went, and its cells are let go unless it is the
  /// same.
  void _changed() {
    if (_checking) return;
    _checking = true;
    scheduleMicrotask(() {
      _checking = false;
      final table = _table;
      final corner = _corner;
      if (table == null || corner == null) return;
      final now = corner.attached && identical(corner.line, _lineOf(corner))
          ? consoleTableAt(_lines, corner.x, corner.y)
          : null;
      if (now == null || now.left != table.left || !_sameText(now, table)) {
        letGo();
        return;
      }
      if (now.top != table.top) {
        _table = now;
        _paint();
      }
    });
  }

  /// The line of the shown buffer at [corner]'s place: another one when
  /// the terminal turned to its other buffer.
  BufferLine? _lineOf(CellAnchor corner) {
    final lines = _terminal.buffer.lines;
    final y = corner.y;
    return y < lines.length ? lines[y] : null;
  }
}

String _verbatim(String text) => text;

/// How soon a click after the last is its second to the program, whatever
/// the system says: in Claude Code 2.1.322.
const _programsWait = Duration(milliseconds: 500);

bool _sameTable(ConsoleTable a, ConsoleTable? b) =>
    b != null && a.top == b.top && a.left == b.left;

bool _sameText(ConsoleTable a, ConsoleTable b) {
  final rows = a.table.rows;
  return listEquals(a.edges, b.edges) &&
      listEquals(a.table.header, b.table.header) &&
      rows.length == b.table.rows.length &&
      rows.indexed.every((row) => listEquals(row.$2, b.table.rows[row.$1])) &&
      a.bottom - a.top == b.bottom - b.top;
}

final class _Press {
  _Press(
    this.table,
    this.from, {
    required this.command,
    required this.text,
    required this.before,
  }) : to = from;

  final ConsoleTable table;
  final MdCell from;
  final bool command;

  /// Whether it went down on words and is the program's, not yet taken.
  bool text;

  /// The cells of its table chosen when it went down.
  final Set<MdCell> before;

  MdCell to;

  /// Whether it went into another cell and chooses cells.
  bool cells = false;
}

/// A press on the frame of [table]: the rows, or the columns, it takes from
/// [from] to [to] as it is dragged.
final class _Lines {
  _Lines(
    this.table, {
    required this.rows,
    required this.from,
    required this.command,
    required this.before,
  }) : to = from;

  final ConsoleTable table;

  /// Whether it takes rows, gone down on an upright; else columns.
  final bool rows;
  final int from;
  final bool command;

  /// The cells of its table chosen when it went down.
  final Set<MdCell> before;

  int to;
}

/// The shown buffer of a terminal, as a table is read from it.
final class _BufferLines implements ConsoleLines {
  _BufferLines(this._terminal);

  final Terminal _terminal;

  @override
  int get count => _terminal.buffer.lines.length;

  @override
  int width(int y) => _terminal.buffer.lines[y].length;

  @override
  String at(int x, int y) {
    final line = _terminal.buffer.lines[y];
    if (x >= line.length) return ' ';
    final code = line.getCodePoint(x);
    if (code != 0) return String.fromCharCode(code);
    return x > 0 && line.getWidth(x - 1) == 2 ? '' : ' ';
  }
}
