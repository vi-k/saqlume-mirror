import 'package:test/test.dart';
import 'package:xterm2_core/xterm2_core.dart';

/// Saqlume: F23 — a shrink keeps the lines with text under the cursor, as
/// Terminal.app and iTerm2 do: the lines over them go into the scrollback
/// instead. Claude Code keeps its cursor in its input, its frame and status
/// lines under it, and a console that lost them to History opened over it
/// showed none of them till Claude Code drew them again: «в консоли при
/// открытой наполовину беседе съедаются нижние строки консоли» (Saqlume's
/// owner, 2026-11-28).
void main() {
  /// A screen of [height] rows: the transcript, the input with the cursor
  /// at its third column, and [footer] lines under it.
  Terminal screen({
    int height = 20,
    int transcript = 14,
    List<String> footer = const ['status one', 'status two'],
    bool hiddenCursor = false,
  }) {
    final terminal = Terminal(maxLines: 1000)..resize(40, height);
    if (hiddenCursor) terminal.write('\x1b[?25l');
    for (var i = 0; i < transcript; i++) {
      terminal.write('transcript $i\r\n');
    }
    terminal.write('> input');
    for (final line in footer) {
      terminal.write('\r\n$line');
    }
    if (footer.isNotEmpty) terminal.write('\x1b[${footer.length}A');
    terminal.write('\r\x1b[2C');
    return terminal;
  }

  List<String> rows(Terminal terminal) => [
        for (var y = 0; y < terminal.viewHeight; y++)
          terminal.buffer.lines[terminal.buffer.scrollBack + y]
              .toString()
              .trimRight(),
      ];

  test(
      'the lines with text under the cursor stay, those over it go into '
      'the scrollback', () {
    final terminal = screen();
    expect(terminal.buffer.cursorY, 14);

    terminal.resize(40, 10);
    expect(rows(terminal), [
      'transcript 7',
      'transcript 8',
      'transcript 9',
      'transcript 10',
      'transcript 11',
      'transcript 12',
      'transcript 13',
      '> input',
      'status one',
      'status two',
    ]);
    expect(terminal.buffer.cursorY, 7, reason: 'still on its input');
    expect(terminal.buffer.cursorX, 2);
    expect(terminal.buffer.lines[0].toString().trimRight(), 'transcript 0');
    expect(terminal.buffer.scrollBack, 7);
  });

  test(
      'the empty lines under the cursor go first, and with room enough '
      'nothing goes into the scrollback', () {
    final terminal = screen(transcript: 3);
    expect(terminal.buffer.cursorY, 3);

    terminal.resize(40, 10);
    expect(terminal.buffer.scrollBack, 0);
    expect(rows(terminal).take(6), [
      'transcript 0',
      'transcript 1',
      'transcript 2',
      '> input',
      'status one',
      'status two',
    ]);
    expect(terminal.buffer.cursorY, 3);
  });

  test('a cursor under all the text goes up with it, as before', () {
    final terminal = screen(footer: const []);
    expect(terminal.buffer.cursorY, 14);

    terminal.resize(40, 10);
    expect(rows(terminal).last, '> input');
    expect(terminal.buffer.cursorY, 9);
  });

  test(
      'grown again, the screen comes back from the scrollback as it '
      'stood', () {
    final terminal = screen();
    final before = rows(terminal);

    terminal.resize(40, 10);
    terminal.resize(40, 20);
    expect(rows(terminal), before);
    expect(terminal.buffer.cursorY, 14);
  });

  test('the saved cursor goes up with its line', () {
    for (final footer in [
      const <String>[],
      const ['status one', 'status two'],
    ]) {
      final terminal = screen(footer: footer);
      terminal.write('\x1b7');

      terminal.resize(40, 10);
      terminal.write('\x1b[H\x1b8X');
      expect(rows(terminal)[9 - footer.length], '> Xnput',
          reason: '${footer.length} lines under the cursor');
    }
  });

  test(
      'with the cursor hidden, as Claude Code keeps it, the lines under it '
      'stay too', () {
    final terminal = screen(hiddenCursor: true);

    terminal.resize(40, 10);
    expect(rows(terminal).sublist(7), ['> input', 'status one', 'status two']);
    expect(terminal.buffer.cursorY, 7);
  });

  test(
      'a cursor on the top row cannot go up, and the lines under it go as '
      'before', () {
    final terminal = Terminal(maxLines: 1000)..resize(40, 6);
    for (var i = 0; i < 6; i++) {
      terminal.write('row $i${i < 5 ? '\r\n' : ''}');
    }
    terminal.write('\x1b[H');

    terminal.resize(40, 3);
    expect(rows(terminal), ['row 0', 'row 1', 'row 2']);
    expect(terminal.buffer.cursorY, 0);
  });

  test(
      'the alternate screen, which its program draws anew, drops the '
      'lines under the cursor as before', () {
    final terminal = Terminal(maxLines: 1000)..resize(40, 10);
    terminal.write('\x1b[?1049h');
    for (var i = 0; i < 10; i++) {
      terminal.write('\x1b[${i + 1};1Hrow $i');
    }
    terminal.write('\x1b[3;1H');

    terminal.resize(40, 5);
    expect(rows(terminal), ['row 0', 'row 1', 'row 2', 'row 3', 'row 4']);
    expect(terminal.buffer.cursorY, 2);
  });
}
