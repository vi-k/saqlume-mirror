import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/shell_input.dart';
import 'package:xterm2/xterm.dart';

void main() {
  const a = '\x1b]133;A\x07';
  const b = '\x1b]133;B\x07';
  const c = '\x1b]133;C\x07';

  Terminal terminal({int columns = 80}) =>
      Terminal(maxLines: 1000)..resize(columns, 24);

  test('no marks, no input', () {
    final shell = terminal()..write('user@Mac % git st');
    expect(readShellInput(shell), isNull);
  });

  test('the input after B', () {
    final shell = terminal()..write('${a}user@Mac % ${b}git st');
    expect(readShellInput(shell), 'git st');
  });

  test('an input longer than the width is one line', () {
    final typed = 'echo ${'x' * 40}';
    final shell = terminal(columns: 20)..write('$a% $b$typed');
    expect(readShellInput(shell), typed);
  });

  test('a space where the line wraps is kept', () {
    // "% ", 17 letters and the space fill the first row of 20.
    final typed = '${'y' * 17} tail';
    final shell = terminal(columns: 20)..write('$a% $b$typed');
    expect(readShellInput(shell), typed);
  });

  test('the cursor in the middle reads the whole line', () {
    final shell = terminal()..write('$a% ${b}git status\x1b[5D');
    expect(readShellInput(shell), 'git status');
  });

  test('a redrawn line reads as redrawn', () {
    final shell = terminal()
      ..write('$a% ${b}git status')
      ..write('\r$a% ${b}ls\x1b[K');
    expect(readShellInput(shell), 'ls');
  });

  test('a command of two lines reads as two lines', () {
    final shell = terminal()..write('$a% ${b}for f in *\r\ndo echo');
    expect(readShellInput(shell), 'for f in *\ndo echo');
  });

  test('after C there is no input', () {
    final shell = terminal()..write('$a% ${b}ls\r\n$c');
    expect(readShellInput(shell), isNull);
  });

  test('the input of the last prompt only', () {
    final shell = terminal()
      ..write('$a% ${b}ls\r\n${c}file\r\n')
      ..write('\x1b]133;D;0\x07$a% ${b}pwd');
    expect(readShellInput(shell), 'pwd');
  });
}
