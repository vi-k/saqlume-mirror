import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/terminal_screen.dart';
import 'package:xterm2/xterm.dart';

void main() {
  List<String> linesOf(Terminal terminal) => [
    for (var y = 0; y < terminal.mainBuffer.lines.length; y++)
      terminal.mainBuffer.lines[y].getText().trimRight(),
  ]..removeWhere((line) => line.isEmpty);

  test('the columns `ls` lines up with tabs come back where they stood', () {
    // BSD `ls` pads its columns with tabs; the terminal keeps one in the
    // cell it was written at.
    final kept = Terminal()..resize(40, 5);
    kept.write('bible\tbubble\tdartboard\r\n');
    kept.write('enarche\tformat\tkokjai\r\n');

    final text = terminalScreen(kept);
    expect(text, isNot(contains('\t')));
    final shown = Terminal()..resize(40, 5);
    shown.write(text);
    expect(linesOf(shown), [
      'bible   bubble  dartboard',
      'enarche format  kokjai',
    ]);
  });

  void printLines(Terminal terminal, int from, int to) {
    for (var i = from; i < to; i++) {
      terminal.write('\x1b[3${i % 8}mline $i\x1b[0m \x1b[1mbold\x1b[0m\r\n');
    }
  }

  test('a screen kept with a cache says what one without it says as the '
      'output goes on', () {
    final terminal = Terminal(maxLines: 30)..resize(40, 5);
    final cache = ScreenCache();
    printLines(terminal, 0, 12);
    expect(terminalScreen(terminal, cache: cache), terminalScreen(terminal));

    // More output, past what the buffer holds; a line on the screen
    // written over; the screen erased.
    printLines(terminal, 12, 40);
    terminal.write('\x1b[2A\rwritten over\x1b[K\x1b[2B');
    expect(terminalScreen(terminal, cache: cache), terminalScreen(terminal));
    terminal.write('\x1b[2J');
    expect(terminalScreen(terminal, cache: cache), terminalScreen(terminal));
  });

  test('a cache cleared at a resize follows a screen that grew and shrank '
      'between two keeps', () {
    final terminal = Terminal(maxLines: 30)..resize(40, 5);
    final cleared = ScreenCache();
    final stale = ScreenCache();
    bool over(String line, {required bool last}) => line == 'written over';
    printLines(terminal, 0, 20);
    terminalScreen(terminal, leaves: over, cache: cleared);
    terminalScreen(terminal, leaves: over, cache: stale);

    // Taller, the scrollback's last lines are on the screen again, and the
    // cursor writes over one of them; back to the height it was.
    terminal.resize(40, 12);
    terminal.write('\x1b[9A\rwritten over\x1b[K\x1b[9B');
    terminal.resize(40, 5);
    cleared.clear();

    final screen = terminalScreen(terminal);
    expect(screen, contains('written over'));
    expect(terminalScreen(terminal, cache: cleared), screen);
    // What the clear is for: the line's own text, kept before it changed.
    expect(terminalScreen(terminal, cache: stale), isNot(screen));

    // The text [leaves] reads goes with it.
    final left = terminalScreen(terminal, leaves: over);
    expect(left, isNot(contains('written over')));
    expect(terminalScreen(terminal, leaves: over, cache: cleared), left);
    expect(terminalScreen(terminal, leaves: over, cache: stale), isNot(left));
  });

  test('a cache cleared at a resize follows the lines a new width reflows', () {
    final terminal = Terminal(maxLines: 30)..resize(30, 5);
    final cache = ScreenCache();
    for (var i = 0; i < 12; i++) {
      terminal.write('${'long line $i ' * 4}\r\n');
    }
    terminalScreen(terminal, cache: cache);

    terminal.resize(18, 5);
    cache.clear();
    expect(terminalScreen(terminal, cache: cache), terminalScreen(terminal));
  });
}
