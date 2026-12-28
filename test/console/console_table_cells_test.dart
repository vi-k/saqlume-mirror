import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_table_cells.dart';
import 'package:xterm2/xterm.dart';

const _color = Color(0x33112233);

// As Claude Code 2.1.322 drew one, two spaces in from the edge.
const _drawn = [
  '  Some words before it',
  '  ┌──────┬────────────┐',
  '  │ Name │   Notes    │',
  '  ├──────┼────────────┤',
  '  │ one  │ short      │',
  '  ├──────┼────────────┤',
  '  │ two  │ a longer   │',
  '  │      │ note       │',
  '  └──────┴────────────┘',
  '  and after it',
];

typedef _Console = ({
  Terminal terminal,
  TerminalController controller,
  ConsoleTableCells cells,
});

_Console _console({
  bool Function(CellOffset)? isLink,
  StringBuffer? told,
  Duration doubleClick = const Duration(milliseconds: 500),
}) {
  final terminal = Terminal()..write(_drawn.join('\r\n'));
  if (told != null) {
    // A program that hears the mouse, as Claude Code does.
    terminal
      ..write('\x1b[?1000h\x1b[?1006h')
      ..onOutput = told.write;
  }
  final controller = TerminalController();
  final cells = ConsoleTableCells(
    terminal: terminal,
    controller: controller,
    color: () => _color,
    isLink: isLink ?? (_) => false,
    askDoubleClick: () async => doubleClick,
  );
  addTearDown(() {
    cells.dispose();
    controller.dispose();
  });
  return (terminal: terminal, controller: controller, cells: cells);
}

/// A click: down and up over the same cell; what down said.
bool _click(ConsoleTableCells cells, int x, int y) {
  final at = CellOffset(x, y);
  final taken = cells.down(at);
  if (taken) cells.up(at);
  return taken;
}

/// The stretches painted, each `y:from-to`.
List<String> _painted(TerminalController controller) => [
  for (final highlight in controller.highlights)
    '${highlight.range!.begin.y}:${highlight.range!.begin.x}-'
        '${highlight.range!.end.x}',
]..sort();

typedef MdCellLike = ({int row, int column});

const one = {(row: 1, column: 0), (row: 1, column: 1)};
const two = {(row: 2, column: 0), (row: 2, column: 1)};

void main() {
  test('a click on the blank of a cell chooses it, painted', () {
    final (:terminal, :controller, :cells) = _console();
    expect(_click(cells, 19, 4), isTrue);
    expect(cells.chosen, {(row: 1, column: 1)});
    expect(_painted(controller), ['4:9-23'], reason: 'with its uprights');
    expect(controller.highlights.first.color, _color);
    expect(
      cells.copy(ConsoleCopy.table),
      '┌───────┐\n'
      '│ Notes │\n'
      '├───────┤\n'
      '│ short │\n'
      '└───────┘',
    );
  });

  test('a wrapped cell is chosen over all its lines', () {
    final (:terminal, :controller, :cells) = _console();
    _click(cells, 20, 7);
    expect(cells.chosen, {(row: 2, column: 1)});
    expect(_painted(controller), ['6:9-23', '7:9-23']);
    expect(cells.copy(ConsoleCopy.words), 'a longer note');
  });

  test('a drag from cell to cell chooses the rectangle', () {
    final (:terminal, :controller, :cells) = _console();
    expect(cells.down(const CellOffset(7, 4)), isTrue);
    cells
      ..move(const CellOffset(8, 4))
      ..move(const CellOffset(20, 7))
      ..up(const CellOffset(20, 7));
    expect(cells.chosen, {
      (row: 1, column: 0),
      (row: 1, column: 1),
      (row: 2, column: 0),
      (row: 2, column: 1),
    });
    expect(
      cells.copy(ConsoleCopy.markdown),
      '| Name | Notes         |\n'
      '|------|---------------|\n'
      '| one  | short         |\n'
      '| two  | a longer note |',
    );
    expect(cells.copy(ConsoleCopy.words), 'one  short\ntwo  a longer note');
  });

  // The owner's words of 2026-11-11: «сделай выделение в ячейке заголовка
  // точно таким же, как в обычной ячейке».
  test('a header cell is chosen as a body cell is', () {
    final (:terminal, :controller, :cells) = _console();
    expect(cells.down(const CellOffset(5, 2)), isFalse, reason: 'words');
    expect(_click(cells, 19, 2), isTrue);
    expect(cells.chosen, {(row: 0, column: 1)});
    expect(cells.down(const CellOffset(19, 2)), isTrue);
    expect(cells.move(const CellOffset(19, 4)), isTrue);
    cells.up(const CellOffset(19, 4));
    expect(cells.chosen, {(row: 0, column: 1), (row: 1, column: 1)});
  });

  // The owner's words of 2026-11-11: «углы и перекрестия между ячейками -
  // вся таблица; вертикальная линия слева, справа, между ячейками - строка;
  // горизонтальная линия сверху, снизу, между ячейками - столбец».
  test('an upright takes its row, a line across its column, a corner all', () {
    final (:terminal, :controller, :cells) = _console();
    Set<MdCellLike> at(int x, int y) {
      expect(_click(cells, x, y), isTrue, reason: '$x,$y');
      return cells.chosen;
    }

    const header = {(row: 0, column: 0), (row: 0, column: 1)};
    const first = {
      (row: 0, column: 0),
      (row: 1, column: 0),
      (row: 2, column: 0),
    };
    const second = {
      (row: 0, column: 1),
      (row: 1, column: 1),
      (row: 2, column: 1),
    };
    expect(at(2, 4), one, reason: 'the left upright');
    expect(at(9, 4), one, reason: 'an upright between');
    expect(at(22, 7), two, reason: 'the right upright, a wrapped line');
    expect(at(2, 2), header, reason: 'the header is a row');
    expect(at(5, 1), first, reason: 'the top');
    expect(at(15, 3), second, reason: 'a rule');
    expect(at(15, 8), second, reason: 'the bottom');
    for (final (x, y) in [(2, 1), (9, 1), (22, 1), (9, 3), (22, 5), (2, 8)]) {
      cells.letGo();
      expect(at(x, y), hasLength(6), reason: 'the corner $x,$y');
    }
  });

  // The owner's words of 2026-11-12: «а выделение строк и стобцов
  // протяжкой в консоли можно сделать?», as the Markdown view's
  // `a drag along the frame takes the rows or the columns it goes over`.
  test('a drag along the frame takes the rows or the columns it goes over', () {
    final (:terminal, :controller, :cells) = _console();
    Set<MdCellLike> drag(List<(int, int)> path) {
      final (x, y) = path.first;
      expect(cells.down(CellOffset(x, y)), isTrue, reason: '$x,$y');
      for (final (x, y) in path.skip(1)) {
        expect(cells.move(CellOffset(x, y)), isTrue, reason: 'to $x,$y');
      }
      final (lastX, lastY) = path.last;
      cells.up(CellOffset(lastX, lastY));
      return cells.chosen;
    }

    Set<MdCellLike> rows(List<int> rows) => {
      for (final row in rows)
        for (final column in [0, 1]) (row: row, column: column),
    };
    Set<MdCellLike> columns(List<int> columns) => {
      for (final row in [0, 1, 2])
        for (final column in columns) (row: row, column: column),
    };

    expect(drag([(2, 4), (2, 6)]), rows([1, 2]), reason: 'down the left frame');
    expect(
      drag([(22, 7), (15, 3), (5, 2)]),
      rows([0, 1, 2]),
      reason: 'up, over a rule and the cells',
    );
    expect(drag([(9, 4), (3, 2)]), rows([0, 1]), reason: 'from an upright');
    expect(
      drag([(15, 3), (5, 5), (5, 8)]),
      columns([0, 1]),
      reason: 'a line across, sideways',
    );
    expect(
      drag([(5, 1), (15, 4), (5, 4)]),
      columns([0]),
      reason: 'back to where it went down',
    );
    cells.letGo();
    expect(cells.down(const CellOffset(2, 1)), isTrue);
    cells
      ..move(const CellOffset(15, 4))
      ..up(const CellOffset(15, 4));
    expect(cells.chosen, hasLength(6), reason: 'a corner takes all still');
  });

  test('a press on words dragged into another cell chooses cells', () {
    final told = StringBuffer();
    final (:terminal, :controller, :cells) = _console(told: told);
    expect(cells.down(const CellOffset(12, 4)), isFalse);
    expect(cells.move(const CellOffset(14, 4)), isFalse, reason: 'its cell');
    expect(cells.move(const CellOffset(9, 4)), isFalse, reason: 'a frame');
    expect(cells.move(const CellOffset(7, 4)), isTrue);
    expect(cells.chosen, one);
    expect(cells.move(const CellOffset(7, 6)), isTrue);
    cells.up(const CellOffset(7, 6));
    expect(cells.chosen, {...one, ...two});
  });

  test('a press dragged into another cell has the program let go', () async {
    final told = StringBuffer();
    final (:terminal, :controller, :cells) = _console(told: told);
    cells.down(const CellOffset(12, 4));
    cells.move(const CellOffset(7, 4));
    expect(told.toString(), '', reason: 'the button is let go first');
    await Future<void>.delayed(Duration.zero);
    expect(told.toString(), '\x1b[<0;8;5M\x1b[<0;8;5m');
  });

  // TODO.md, the owner's: «можем мы при попытке выделить внешний текст
  // вместе с таблицей сразу выделять всю таблицу?».
  test('a drag from words before a table into it is heard at its end', () {
    final (:terminal, :controller, :cells) = _console();
    expect(cells.down(const CellOffset(4, 0)), isFalse);
    expect(cells.heardAt(const CellOffset(9, 0)), const CellOffset(9, 0));
    expect(cells.heardAt(const CellOffset(12, 4)), const CellOffset(22, 8));
    expect(
      cells.heardAt(const CellOffset(0, 2)),
      const CellOffset(22, 8),
      reason: 'beside it',
    );
    expect(cells.heardAt(const CellOffset(4, 9)), const CellOffset(4, 9));
  });

  test('a drag from words after a table into it is heard at its start', () {
    final (:terminal, :controller, :cells) = _console();
    expect(cells.down(const CellOffset(4, 9)), isFalse);
    expect(cells.heardAt(const CellOffset(12, 4)), const CellOffset(2, 1));
    expect(cells.heardAt(const CellOffset(4, 0)), const CellOffset(4, 0));
  });

  test('words of a cell dragged out of the table start at its far corner', () {
    final told = StringBuffer();
    final (:terminal, :controller, :cells) = _console(told: told);
    expect(cells.down(const CellOffset(12, 4)), isFalse);
    expect(
      cells.heardAt(const CellOffset(14, 6)),
      const CellOffset(14, 6),
      reason: 'words of its own table, as they are',
    );
    expect(cells.move(const CellOffset(4, 9)), isFalse);
    expect(told.toString(), '\x1b[<0;3;2M', reason: 'pressed at the top');
    expect(cells.heardAt(const CellOffset(4, 9)), const CellOffset(4, 9));
    expect(cells.heardAt(const CellOffset(12, 4)), const CellOffset(22, 8));
    expect(cells.chosen, isEmpty);

    told.clear();
    expect(cells.down(const CellOffset(14, 6)), isFalse);
    expect(cells.move(const CellOffset(4, 0)), isFalse);
    expect(told.toString(), '\x1b[<0;23;9M', reason: 'at the bottom');
    expect(cells.heardAt(const CellOffset(12, 4)), const CellOffset(2, 1));
  });

  test('a press taken has the program let its selection go', () async {
    final told = StringBuffer();
    final (:terminal, :controller, :cells) = _console(told: told);
    _click(cells, 19, 4);
    await Future<void>.delayed(Duration.zero);
    expect(told.toString(), '\x1b[<0;20;5M\x1b[<0;20;5m');
  });

  // Claude Code 2.1.322 counts a click within 500 ms and one cell of the
  // last as the next of a double or triple one.
  test('the click a taken press sends is no second click of the last', () {
    final told = StringBuffer();
    final (:terminal, :controller, :cells) = _console(told: told);
    var now = DateTime(2026, 11, 11);
    withClock(Clock(() => now), () {
      expect(cells.down(const CellOffset(15, 4)), isFalse);
      now = now.add(const Duration(milliseconds: 300));
      expect(cells.down(const CellOffset(16, 4)), isTrue);
    });
    return Future<void>.delayed(Duration.zero).then((_) {
      expect(told.toString(), '\x1b[<0;3;5M\x1b[<0;3;5m');
    });
  });

  test('a third click in a cell chooses it', () {
    final (:terminal, :controller, :cells) = _console();
    var now = DateTime(2026, 11, 11);
    withClock(Clock(() => now), () {
      expect(cells.down(const CellOffset(12, 4)), isFalse);
      now = now.add(const Duration(milliseconds: 200));
      expect(cells.down(const CellOffset(13, 4)), isFalse);
      now = now.add(const Duration(milliseconds: 200));
      expect(_click(cells, 12, 4), isTrue);
      expect(cells.chosen, {(row: 1, column: 1)});
      now = now.add(const Duration(seconds: 1));
      expect(cells.down(const CellOffset(4, 4)), isFalse);
      now = now.add(const Duration(milliseconds: 200));
      expect(cells.down(const CellOffset(4, 4)), isFalse);
      now = now.add(const Duration(milliseconds: 600));
      expect(cells.down(const CellOffset(4, 4)), isFalse, reason: 'too late');
    });
  });

  /// The owner's own wait, set in the system (task 564).
  test('how soon the next click is one more is the system\'s', () async {
    for (final (system, taken) in [(700, true), (300, false)]) {
      final (:terminal, :controller, :cells) = _console(
        doubleClick: Duration(milliseconds: system),
      );
      await Future<void>.delayed(Duration.zero);
      var now = DateTime(2026, 11, 11);
      withClock(Clock(() => now), () {
        cells.down(const CellOffset(12, 4));
        now = now.add(const Duration(milliseconds: 600));
        cells.down(const CellOffset(12, 4));
        now = now.add(const Duration(milliseconds: 600));
        expect(cells.down(const CellOffset(12, 4)), taken, reason: '$system');
      });
    }
  });

  test('a press on the words of a row is the text selection', () {
    final (:terminal, :controller, :cells) = _console();
    _click(cells, 19, 4);
    expect(cells.down(const CellOffset(12, 4)), isFalse);
    expect(cells.chosen, isEmpty, reason: 'the cells are let go');
    expect(controller.highlights, isEmpty);
  });

  // TODO.md, the owner's: «сейчас нельзя выделить текст внутри заголовка».
  test('a press on the words of the header is the text selection', () {
    final (:terminal, :controller, :cells) = _console();
    _click(cells, 19, 4);
    expect(cells.down(const CellOffset(14, 2)), isFalse);
    expect(cells.chosen, isEmpty);
  });

  test('a press out of the table lets the cells go', () {
    final (:terminal, :controller, :cells) = _console();
    _click(cells, 19, 4);
    expect(cells.down(const CellOffset(4, 0)), isFalse);
    expect(cells.chosen, isEmpty);
    expect(cells.copy(ConsoleCopy.table), isNull);
  });

  test('chosen cells let the terminal selection go', () {
    final (:terminal, :controller, :cells) = _console();
    controller.setSelection(
      terminal.buffer.createAnchor(2, 0),
      terminal.buffer.createAnchor(8, 0),
    );
    _click(cells, 19, 4);
    expect(controller.selection, isNull);
  });

  test('a table redrawn otherwise lets its cells go', () async {
    final (:terminal, :controller, :cells) = _console();
    _click(cells, 19, 4);
    terminal.write('\x1b[5;5Hxx');
    await Future<void>.delayed(Duration.zero);
    expect(cells.chosen, isEmpty);
    expect(controller.highlights, isEmpty);
  });

  test('a write that leaves the table alone keeps them', () async {
    final (:terminal, :controller, :cells) = _console();
    _click(cells, 19, 4);
    terminal.write('\x1b[11;1Hmore');
    await Future<void>.delayed(Duration.zero);
    expect(cells.chosen, {(row: 1, column: 1)});
  });

  testWidgets('Command adds and takes away, and leaves links be', (
    tester,
  ) async {
    final (:terminal, :controller, :cells) = _console(
      isLink: (cell) => cell.y == 4 && cell.x >= 11 && cell.x < 16,
    );
    _click(cells, 19, 4);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    _click(cells, 20, 6);
    expect(cells.chosen, {(row: 1, column: 1), (row: 2, column: 1)});
    _click(cells, 19, 4);
    expect(cells.chosen, {(row: 2, column: 1)});
    _click(cells, 2, 4);
    expect(cells.chosen, hasLength(3), reason: 'the row added');
    expect(cells.down(const CellOffset(12, 4)), isFalse, reason: 'a link');
    expect(cells.chosen, hasLength(3), reason: 'kept for the link');
    expect(_click(cells, 5, 6), isTrue, reason: 'words, no link');
    expect(cells.chosen, hasLength(4));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  });
}
