import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/todo/todo_text.dart';

void main() {
  test('an item takes its continuation lines', () {
    final items = todoItems('- [ ] one\n  more\n- [x] two\n');
    expect(items.map((i) => (i.line, i.lastLine, i.done)), [
      (0, 1, false),
      (2, 2, true),
    ]);
  });

  test('item text and box offset', () {
    final items = todoItems('# H\n  - [x] two\n');
    expect(items.single.text, 'two');
    expect(items.single.indent, 2);
    expect(items.single.box, 8);
  });

  test('a blank line ends the words; a line no deeper ends the item', () {
    final items = todoItems('- [ ] one\n\n  more\n\nstray\n');
    expect(items.single.wordsEnd, 0);
    expect(items.single.note, 'more');
    expect(items.single.lastLine, 2);
    expect(todoItems('- [ ] one\n\nstray\n').single.lastLine, 0);
  });

  test('ticking a box changes the one character', () {
    const text = '* [ ] a\n- [X] b\n';
    final items = todoItems(text);
    expect(toggleTodo(text, items[0]), '* [x] a\n- [X] b\n');
  });

  test('opening a ticked task makes it a plain list item', () {
    const text = '* [ ] a\n- [X] b\n  more\n- [x] c\n';
    final items = todoItems(text);
    expect(toggleTodo(text, items[1]), '* [ ] a\n- b\n  more\n- [x] c\n');
    expect(toggleTodo(text, items[2]), '* [ ] a\n- [X] b\n  more\n- c\n');
  });

  test('a plain list item is an open task, ticked by a box put in', () {
    const text = '# H\n\n- a\n  cont\n  - b\n1. n\n+ c\n- [ ] d\n  e\n';
    final items = todoItems(text);
    expect(items.map((i) => (i.text, i.done, i.boxed)), [
      ('a cont', false, false),
      ('b', false, false),
      ('c', false, false),
      ('d e', false, true),
    ]);
    expect(items.map((i) => text[i.box]), ['a', 'b', 'c', '[']);
    expect(
      toggleTodo(text, items[1]),
      '# H\n\n- a\n  cont\n  - [x] b\n1. n\n+ c\n- [ ] d\n  e\n',
    );
    final ticked = toggleTodo(text, items[2]);
    expect(ticked, text.replaceFirst('+ c', '+ [x] c'));
    // Opened again, it is the plain item it was.
    expect(toggleTodo(ticked, todoItems(ticked)[2]), text);
  });

  test('a task read before it was ticked or opened elsewhere stays', () {
    const plain = '- a\n';
    const boxed = '- [ ] a\n';
    final item = todoItems(plain).single;
    expect(toggleTodo(boxed, item), boxed);
    expect(toggleTodo(plain, todoItems(boxed).single), plain);
  });

  test('a ticked box without words is opened in place', () {
    const text = '- [x]\n- [x]\r\n- [x]';
    final items = todoItems(text);
    expect(toggleTodo(text, items[0]), '- [ ]\n- [x]\r\n- [x]');
    expect(toggleTodo(text, items[1]), '- [x]\n- [ ]\r\n- [x]');
    expect(toggleTodo(text, items[2]), '- [x]\n- [x]\r\n- [ ]');
  });

  test('a bullet without words or a box is no task', () {
    expect(todoItems('- \n-   \n* \t\n'), isEmpty);
  });

  test('formatTodo fills the words of a plain item', () {
    final long = List.filled(20, 'word').join(' ');
    expect(
      formatTodo('- $long\n'),
      '- ${List.filled(15, 'word').join(' ')}\n'
      '  ${List.filled(5, 'word').join(' ')}\n',
    );
  });

  test('append adds the missing newline', () {
    expect(appendTodo('- [ ] a', 'b'), '- [ ] a\n- b\n');
    expect(appendTodo('', 'b'), '- b\n');
    expect(appendTodo('- [ ] a\n', 'b'), '- [ ] a\n- b\n');
  });

  test('writing text that already has CRLF does not double the return', () {
    final shape = readTodoBytes(utf8.encode('a\r\nb'))!;
    expect(writeTodoBytes(shape, 'a\r\nb\nc'), utf8.encode('a\r\nb\r\nc'));
  });

  test('crlf and bom survive', () {
    final bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode('- [ ] a\r\n- [ ] b')];
    final shape = readTodoBytes(bytes)!;
    expect(shape.text, '- [ ] a\n- [ ] b');
    final toggled = toggleTodo(shape.text, todoItems(shape.text).first);
    expect(writeTodoBytes(shape, toggled), [
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode('- [x] a\r\n- [ ] b'),
    ]);
  });

  test('not utf-8 reads as nothing', () {
    expect(readTodoBytes([0xC3, 0x28]), isNull);
  });

  test('todo.txt is told apart', () {
    expect(looksLikeTodoTxt('x 2026-10-01 done\n(A) call\nbuy milk\n'), isTrue);
    expect(looksLikeTodoTxt('- buy milk\n'), isFalse);
  });

  test('headings carry their level', () {
    expect(todoHeadings('# A\ntext\n## B\n').map((h) => (h.line, h.level)), [
      (0, 1),
      (2, 2),
    ]);
  });

  test('a mixed-ending file round-trips byte for byte', () {
    final original = utf8.encode('- [ ] a\r\n- [ ] b\n- [x] c\r\n');
    final shape = readTodoBytes(original)!;
    expect(shape.crlf, isFalse);
    expect(shape.text, '- [ ] a\r\n- [ ] b\n- [x] c\r\n');
    final items = todoItems(shape.text);
    expect(items.map((i) => (i.text, shape.text[i.box])), [
      ('a', '['),
      ('b', '['),
      ('c', '['),
    ]);
    final written = writeTodoBytes(shape, toggleTodo(shape.text, items[0]));
    expect(written, utf8.encode('- [x] a\r\n- [ ] b\n- [x] c\r\n'));
    expect(written.length, original.length);
  });

  test('a lone carriage return is ordinary text', () {
    final shape = readTodoBytes(utf8.encode('- [ ] a\rb\r\n- [ ] c\r\n'))!;
    expect(shape.crlf, isTrue);
    expect(todoItems(shape.text).first.text, 'a\rb');
  });

  test('a carriage-return-only line is blank', () {
    const text = '- [ ] a\r\n\r\n  stray\r\n';
    final item = todoItems(text).single;
    expect((item.wordsEnd, item.lastLine, item.note), (0, 2, 'stray'));
  });

  test('a file without a final newline', () {
    const text = '- [ ] a\n- [x] b';
    final items = todoItems(text);
    expect(items.map((i) => i.text), ['a', 'b']);
    expect(toggleTodo(text, items[1]), '- [ ] a\n- b');
  });

  test('an empty task is a task', () {
    final items = todoItems('- [ ]\n- [x]\n');
    expect(items.map((i) => (i.text, i.done)), [('', false), ('', true)]);
  });

  test('a box needs a space or the end of the line after it', () {
    expect(todoItems('- [ ]x\n'), isEmpty);
    expect(todoItems('- [x]y\n'), isEmpty);
    // A link is words, not a box.
    expect(todoItems('- [a](b)\n- [c][d]\n').map((i) => i.text), [
      '[a](b)',
      '[c][d]',
    ]);
  });

  test('todo.txt at exactly a third and just below', () {
    expect(looksLikeTodoTxt('(A) a\nb\nc\n'), isTrue);
    expect(looksLikeTodoTxt('(A) a\nb\nc\nd\n'), isFalse);
  });

  test('a plain item is ticked and opened in CRLF text', () {
    const text = '- a\r\n- b\r\n';
    final ticked = toggleTodo(text, todoItems(text)[1]);
    expect(ticked, '- a\r\n- [x] b\r\n');
    expect(toggleTodo(ticked, todoItems(ticked)[1]), text);
  });

  test('a deeper sub-bullet ends its parent', () {
    final items = todoItems('- [ ] a\n  more\n  - [ ] sub\n    tail\n');
    expect(items.map((i) => (i.line, i.lastLine)), [(0, 1), (2, 3)]);
  });

  test('other boxes, rules and fenced lines are left alone', () {
    const text =
        '- [-] x\n- [~] y\n* * *\n- - -\n***\n'
        '```\n- a\n- [ ] t\n# h\n```\n'
        '~~~\n- b\n~~~\n- c\n';
    expect(todoItems(text).map((i) => i.text), ['c']);
    expect(todoHeadings(text), isEmpty);
  });

  test('a fence is one only as CommonMark has it', () {
    // Four columns in: indented code, not a fence.
    expect(todoItems('    ```\n- [ ] a\n    ```\n').map((i) => i.text), ['a']);
    // A backtick in the info string: words, not a fence; the second line
    // opens one.
    expect(todoItems('``` a ` b\n- [ ] t\n```\n').map((i) => i.text), ['t']);
    // A tilde fence may have backticks after it.
    expect(todoItems('~~~ a ` b\n- [ ] t\n~~~\n'), isEmpty);
    // A closing fence four columns in does not close.
    expect(todoItems('```\ncode\n    ```\n- [ ] t\n'), isEmpty);
    // Three columns in, both still fence.
    expect(todoItems('   ```\n- [ ] t\n   ```\n- [ ] u\n').map((i) => i.text), [
      'u',
    ]);
  });

  test(
    'an unclosed fence runs to the end, and only its own kind closes it',
    () {
      // Not closed: the rest of the file is code, as CommonMark has it.
      expect(todoItems('- [ ] a\n```\n- [ ] b\n- [ ] c\n').map((i) => i.text), [
        'a',
      ]);
      // A tilde fence is not closed by backticks, nor the other way round.
      expect(
        todoItems('~~~\n- [ ] a\n```\n- [ ] b\n~~~\n- [ ] c\n')
            .map((i) => i.text),
        ['c'],
      );
      expect(
        todoItems('```\n- [ ] a\n~~~\n- [ ] b\n```\n- [ ] c\n')
            .map((i) => i.text),
        ['c'],
      );
      // A shorter fence does not close a longer one.
      expect(
        todoItems('````\n- [ ] a\n```\n- [ ] b\n````\n- [ ] c\n')
            .map((i) => i.text),
        ['c'],
      );
    },
  );

  test('a fence under an item counts its indent from the item\'s words', () {
    // Four columns past the words: indented code, and the sub-task is one.
    expect(todoItems('- [ ] a\n\n      ```\n  - [ ] b\n').map((i) => i.text), [
      'a',
      'b',
    ]);
    // Three past them: a fence, which holds the line under it.
    expect(todoItems('- [ ] a\n\n     ```\n  - [ ] b\n').map((i) => i.text), [
      'a',
    ]);
  });

  test('a stale item leaves the text alone', () {
    const text = '- [ ] a\n- b\n';
    final item = todoItems(text).first;
    expect(toggleTodo('x- [ ] a\n- b\n', item), 'x- [ ] a\n- b\n');
    expect(toggleTodo('- [-] a\n', item), '- [-] a\n');
    expect(toggleTodo('- [', item), '- [');
    expect(toggleTodo('', item), '');
  });

  test('appendTodo flattens and trims the task', () {
    expect(appendTodo('', ' a\r\nb\n'), '- a b\n');
    expect(appendTodo('- [ ] z\n', ' \r\n '), '- [ ] z\n');
    expect(appendTodo('', ''), '');
  });
  test('renameTodo changes the words after the box and nothing else', () {
    const text = '# Now\n  * [x] old words\n    more\n- [ ] b\n';
    final item = todoItems(text).first;
    expect(item.text, 'old words more');
    // The continuation line is words too: the new words take its place.
    expect(
      renameTodo(text, item, ' new\r\nwords '),
      '# Now\n  * [x] new words\n- [ ] b\n',
    );
    // A CR at the end of the line stays there.
    const crlf = '- [ ] a\r\n- [ ] b\n';
    expect(
      renameTodo(crlf, todoItems(crlf).first, 'z'),
      '- [ ] z\r\n- [ ] b\n',
    );
    // An item without words gets its first ones.
    const bare = '- [ ]\n';
    expect(renameTodo(bare, todoItems(bare).first, 'a'), '- [ ] a\n');
  });

  test('renameTodo leaves the text alone for empty words or a stale item', () {
    const text = '- [ ] a\n- [ ] b\n';
    final item = todoItems(text)[1];
    expect(renameTodo(text, item, '  \n '), text);
    // Another item at its line, or its words changed meanwhile.
    expect(renameTodo('- [ ] b\n', item, 'z'), '- [ ] b\n');
    expect(renameTodo('- [ ] a\n- [ ] bb\n', item, 'z'), '- [ ] a\n- [ ] bb\n');
    // The same item, ticked meanwhile, is still the item.
    expect(renameTodo('- [ ] a\n- [x] b\n', item, 'z'), '- [ ] a\n- [x] z\n');
  });

  test('removeTodo takes the item and its continuation lines', () {
    const text = '- [ ] a\n- [ ] b\n  more\n  - [ ] nested\n- [ ] c\n';
    final items = todoItems(text);
    expect(
      removeTodo(text, items[1]),
      '- [ ] a\n  - [ ] nested\n- [ ] c\n',
      reason: 'the nested task stays',
    );
    expect(removeTodo(text, items[0]), text.substring(8));
    expect(
      removeTodo('- [ ] a\n- [ ] x', todoItems('- [ ] a\n- [ ] x')[1]),
      '- [ ] a',
    );
    expect(
      removeTodo('- [ ] a\r\n- [ ] x', todoItems('- [ ] a\r\n- [ ] x')[1]),
      '- [ ] a',
    );
    expect(removeTodo('- [ ] a', todoItems('- [ ] a').first), '');
  });

  test('removeTodo leaves the text alone for a stale item', () {
    const text = '- [ ] a\n- [ ] b\n';
    final item = todoItems(text)[1];
    expect(removeTodo('- [ ] b\n', item), '- [ ] b\n');
    expect(removeTodo('- [ ] a\n- [ ] c\n', item), '- [ ] a\n- [ ] c\n');
  });

  /// [n] times the word `word`, a space between: 15 of them fill a line of
  /// 80 after `- [ ] ` or two spaces.
  String words(int n) => List.filled(n, 'word').join(' ');

  test('an item reads its words and its comment', () {
    const text = '- [ ] one\n  two\n  three\n\n  a\n  b\n\n  c\n\n- [ ] next\n';
    final items = todoItems(text);
    expect(items.map((i) => (i.line, i.wordsEnd, i.lastLine)), [
      (0, 2, 7),
      (9, 9, 9),
    ]);
    expect(items.first.text, 'one two three');
    expect(items.first.note, 'a b\nc');
    expect(items.first.noteFixed, isFalse);
    expect(items.last.note, '');
  });

  test('a task nested under a comment is an item of its own', () {
    const text = '- [ ] p\n\n  note\n  - [ ] sub\n- [ ] q\n';
    final items = todoItems(text);
    expect(items.map((i) => (i.line, i.lastLine, i.indent)), [
      (0, 2, 0),
      (3, 3, 2),
      (4, 4, 0),
    ]);
    expect(items.first.note, 'note');
  });

  test('wrapTodo fills lines of 80 greedily', () {
    final given = [for (var i = 0; i < 30; i++) 'w${'o' * (i % 6)}$i'];
    expect(given.join(' ').length, greaterThanOrEqualTo(170));
    final lines = wrapTodo('- [ ] ', '  ', given.join(' '));
    expect(lines.first, startsWith('- [ ] '));
    for (final line in lines.skip(1)) {
      expect(line, startsWith('  '));
    }
    for (final line in lines) {
      expect(line.runes.length, lessThanOrEqualTo(todoWidth));
    }
    final back = [
      for (final line in lines) ...line.substring(line.indexOf('w')).split(' '),
    ];
    expect(back, given);
    for (var i = 0; i + 1 < lines.length; i++) {
      final next = lines[i + 1].trim().split(' ').first;
      expect(lines[i].runes.length + 1 + next.length, greaterThan(todoWidth));
    }

    final wide = 'x' * 100;
    expect(wrapTodo('- [ ] ', '  ', 'a b $wide c'), [
      '- [ ] a b',
      '  $wide',
      '  c',
    ]);
  });

  test('wrapTodo counts code points', () {
    final faces = List.filled(37, '\u{1F600}').join(' ');
    expect(wrapTodo('- [ ] ', '  ', faces), ['- [ ] $faces']);
  });

  test('wrapTodo does not start a line with a word that opens a block', () {
    final lines = wrapTodo(
      '- [ ] ',
      '  ',
      '${List.filled(37, 'a').join(' ')} - b',
    );
    expect(lines, ['- [ ] ${List.filled(37, 'a').join(' ')} -', '  b']);
  });

  test('renameTodo fills the words again and keeps the comment', () {
    const comment = '\n  note one\n\n      code\n';
    const text = '- [ ] old\n  words\n$comment- [ ] b\n';
    expect(
      renameTodo(text, todoItems(text).first, words(20)),
      '- [ ] ${words(15)}\n  ${words(5)}\n$comment- [ ] b\n',
    );
    // A mixed file: the new line ends as the marker line does.
    const mixed = '- [ ] a\r\n- [ ] b\n';
    expect(
      renameTodo(mixed, todoItems(mixed).first, words(20)),
      '- [ ] ${words(15)}\r\n  ${words(5)}\r\n- [ ] b\n',
    );
  });

  test('noteTodo adds, replaces and takes away the comment', () {
    const bare = '- [ ] x';
    expect(
      noteTodo(bare, todoItems(bare).first, 'a\nb'),
      '- [ ] x\n\n  a\n\n  b',
    );
    const noted = '- [ ] x\n\n  old\n  more\n- [ ] y\n';
    final item = todoItems(noted).first;
    expect(noteTodo(noted, item, ' new \n'), '- [ ] x\n\n  new\n- [ ] y\n');
    expect(noteTodo(noted, item, ''), '- [ ] x\n- [ ] y\n');
    const last = '- [ ] x\n\n  a\n\n  b';
    expect(noteTodo(last, todoItems(last).first, ' \n '), '- [ ] x');
    // Each paragraph is filled.
    expect(
      noteTodo(bare, todoItems(bare).first, words(20)),
      '- [ ] x\n\n  ${words(15)}\n  ${words(5)}',
    );
  });

  test('noteTodo leaves a comment it cannot edit, or a stale item, alone', () {
    const code = '- [ ] x\n\n  look:\n\n      code\n';
    final item = todoItems(code).single;
    expect(item.noteFixed, isTrue);
    expect(noteTodo(code, item, 'z'), code);
    expect(noteTodo('- [ ] y\n', item, 'z'), '- [ ] y\n');
  });

  test('reworkTodo writes the words and the comment at once', () {
    const text = '- [ ] buy milk\n\n  old\n- [ ] y\n';
    final item = todoItems(text).first;
    final cut = reworkTodo(text, item, words: 'buy ', note: 'milk\nold');
    expect(cut, '- [ ] buy\n\n  milk\n\n  old\n- [ ] y\n');
    expect(
      reworkTodo(cut, todoItems(cut).first, words: 'buy milk', note: 'old'),
      text,
    );
    expect(
      reworkTodo(text, item, words: 'buy milk', note: '\nold'),
      text,
      reason: 'what reads as it did stays',
    );
  });

  test('reworkTodo leaves words it would not change filled as they are', () {
    const text = '- [ ] one\\\n  two\n';
    final item = todoItems(text).single;
    expect(
      reworkTodo(text, item, words: item.text, note: 'why'),
      '- [ ] one\\\n  two\n\n  why\n',
    );
  });

  test('reworkTodo leaves a comment it cannot edit, no words, or a stale '
      'item alone', () {
    const code = '- [ ] x\n\n  look:\n\n      code\n';
    final item = todoItems(code).single;
    expect(reworkTodo(code, item, words: 'x y', note: ''), code);
    const text = '- [ ] x\n';
    final x = todoItems(text).single;
    expect(reworkTodo(text, x, words: ' ', note: 'z'), text);
    expect(reworkTodo('- [ ] y\n', x, words: 'x', note: 'z'), '- [ ] y\n');
  });

  test('noteTodo ends its new lines as the marker line ends', () {
    const text = '- [ ] x\r\n- [ ] y\n';
    expect(
      noteTodo(text, todoItems(text).first, 'a\nb'),
      '- [ ] x\r\n\r\n  a\r\n\r\n  b\r\n- [ ] y\n',
    );
  });

  test('removeTodo takes the comment, the nested task stays', () {
    const text = '- [ ] a\n\n  note\n  - [ ] sub\n- [ ] b\n';
    expect(removeTodo(text, todoItems(text).first), '  - [ ] sub\n- [ ] b\n');
  });

  /// [text] with the task at [from] among its tasks moved to [to], [after]
  /// it or before.
  String? moved(String text, int from, int to, {required bool after}) {
    final items = todoItems(text);
    return moveTodo(text, items[from], items[to], after: after)?.text;
  }

  test('moveTodo puts the task before or after another', () {
    const text = '- [ ] a\n- [ ] b\n- [ ] c\n';
    expect(moved(text, 0, 2, after: true), '- [ ] b\n- [ ] c\n- [ ] a\n');
    expect(moved(text, 0, 2, after: false), '- [ ] b\n- [ ] a\n- [ ] c\n');
    expect(moved(text, 2, 0, after: false), '- [ ] c\n- [ ] a\n- [ ] b\n');
    expect(moved(text, 2, 0, after: true), '- [ ] a\n- [ ] c\n- [ ] b\n');
    final items = todoItems(text);
    expect(moveTodo(text, items[0], items[2], after: true)?.line, 2);
    expect(moveTodo(text, items[2], items[0], after: false)?.line, 0);
  });

  test('moveTodo leaves a task where it already stands', () {
    const text = '- [ ] a\n- [ ] b\n';
    expect(moved(text, 0, 0, after: true), isNull);
    expect(moved(text, 0, 1, after: false), isNull);
    expect(moved(text, 1, 0, after: true), isNull);
  });

  test('moveTodo takes the comment and the nested tasks along', () {
    const text =
        '- [ ] a\n\n  note\n  - [ ] sub\n\n    sub note\n'
        '    - [ ] deeper\n  - [ ] sub two\n- [ ] b\n  more b\n'
        '  - [ ] b sub\n';
    expect(
      moved(text, 0, 4, after: true),
      '- [ ] b\n  more b\n  - [ ] b sub\n'
      '- [ ] a\n\n  note\n  - [ ] sub\n\n    sub note\n'
      '    - [ ] deeper\n  - [ ] sub two\n',
    );
    expect(
      moved(text, 1, 3, after: true),
      '- [ ] a\n\n  note\n  - [ ] sub two\n  - [ ] sub\n\n    sub note\n'
      '    - [ ] deeper\n- [ ] b\n  more b\n  - [ ] b sub\n',
    );
  });

  test('moveTodo keeps a task among those of its level', () {
    const text = '- [ ] a\n  - [ ] sub\n- [ ] b\n  - [ ] b sub\n- [x] c\n';
    // A nested task does not go out from under its task, nor in under
    // another, and an open one does not go among the done.
    expect(moved(text, 1, 2, after: false), isNull);
    expect(moved(text, 1, 3, after: true), isNull);
    expect(moved(text, 0, 4, after: true), isNull);
    expect(
      [for (final item in todoSiblings(text, todoItems(text)[2])) item.text],
      ['a', 'b'],
    );
    expect(todoSiblings('- [ ] z\n', todoItems(text)[2]), isEmpty);
  });

  test('moveTodo moves a task under another heading', () {
    const text = '# One\n\n- [ ] a\n- [ ] b\n\n# Two\n\n- [ ] c\n';
    expect(
      moved(text, 0, 2, after: false),
      '# One\n\n- [ ] b\n\n# Two\n\n- [ ] a\n- [ ] c\n',
    );
    expect(
      moved(text, 2, 0, after: true),
      '# One\n\n- [ ] a\n- [ ] c\n- [ ] b\n\n# Two\n',
    );
  });

  test('moveTodo moves the line feeds of the lines with them', () {
    expect(moved('- [ ] a\n- [ ] b', 0, 1, after: true), '- [ ] b\n- [ ] a');
    expect(
      moved('- [ ] a\r\n- [ ] b', 0, 1, after: true),
      '- [ ] b\r\n- [ ] a',
    );
    expect(
      moved('- [ ] a\r\n- [ ] b\r\n', 1, 0, after: false),
      '- [ ] b\r\n- [ ] a\r\n',
    );
  });

  test('moveTodo takes a fenced block under the task whole', () {
    const text = '- [ ] a\n\n  ```\n  - [ ] code\n\n  ```\n- [ ] b\n';
    expect(
      moved(text, 0, 1, after: true),
      '- [ ] b\n- [ ] a\n\n  ```\n  - [ ] code\n\n  ```\n',
    );
  });

  test('moveTodo leaves the text alone for a stale task', () {
    const text = '- [ ] a\n- [ ] b\n';
    final items = todoItems(text);
    expect(moveTodo('- [ ] b\n', items[1], items[0], after: false), isNull);
    expect(
      moveTodo('- [ ] a\n- [ ] c\n', items[0], items[1], after: true),
      isNull,
    );
  });

  test('appendTodo fills the new task', () {
    expect(appendTodo('', words(20)), '- ${words(15)}\n  ${words(5)}\n');
  });

  test('formatTodo fills the tasks and nothing else', () {
    final long = words(20);
    final text =
        '# $long\n```\n- [ ] $long\n```\n$long\n'
        '- [ ] $long\n\n  $long\n- [ ] x\n\n      $long\n';
    final formatted =
        '# $long\n```\n- [ ] $long\n```\n$long\n'
        '- [ ] ${words(15)}\n  ${words(5)}\n\n  ${words(15)}\n  ${words(5)}\n'
        '- [ ] x\n\n      $long\n';
    expect(formatTodo(text), formatted);
    expect(formatTodo(formatted), formatted);
  });

  test('a line that opens a block ends the words and fixes the comment', () {
    const text = '- [ ] step\n  1. a\n  2. b\n- [ ] next\n';
    final item = todoItems(text).first;
    expect((item.wordsEnd, item.lastLine), (0, 2));
    expect((item.text, item.noteFixed), ('step', true));
    const heading = '- [ ] x\n\n  # Plan\n  step one\n';
    expect(todoItems(heading).single.noteFixed, isTrue);
    expect(todoItems(heading).single.lastLine, 3);
  });

  test('formatTodo keeps the blocks inside an item, a box or none', () {
    const kept = [
      '- [ ] step\n  1. a\n  2. b\n',
      '- [ ] x\n\n  1. a\n  2. b\n',
      '- [ ] x\n\n  > a\n  > b\n',
      '- [ ] x\n\n  | a | b |\n  |---|---|\n  | 1 | 2 |\n',
      '- [ ] x\n\n  # Plan\n  step one\n',
      '- [ ] title\n  ---\n',
      '- [ ] title\n  ===\n',
      '- [ ] x\n  <div>\n  </div>\n',
      '- [ ] a  \n  b\n',
      '- [ ] a\\\n  b\n',
      '- [ ] a\rb\n',
      '- [ ] x\n\n  ```\n  code\n  ```\n',
      '- [ ] x\n        code\n',
    ];
    for (final text in kept) {
      expect(formatTodo(text), text, reason: text);
      final plain = text.replaceFirst('- [ ] ', '- ');
      expect(formatTodo(plain), plain, reason: plain);
    }
  });

  test('a fence in the comment belongs to it', () {
    const text = '- [ ] x\n\n  look:\n\n  ```sh\n  make\n  ```\n- [ ] y\n';
    final items = todoItems(text);
    expect(items.map((i) => i.text), ['x', 'y']);
    expect((items.first.lastLine, items.first.noteFixed), (6, true));
    expect(removeTodo(text, items.first), '- [ ] y\n');
    expect(noteTodo(text, items.first, ''), text);
    const right = '- [ ] x\n  ```\n  code\n  ```\n- [ ] y\n';
    expect(todoItems(right).first.lastLine, 3);
    expect(removeTodo(right, todoItems(right).first), '- [ ] y\n');
  });

  test('noteTodo escapes a first word that would open a block', () {
    const text = '- [ ] x\n- [ ] y\n';
    final x = todoItems(text).first;
    const notes = [
      '```',
      '~~~',
      '- [ ] buy milk',
      '- y',
      '* y',
      '+ y',
      'see:\n```sh\nmake\n```',
      '# h',
      '###### h',
      '> q',
      '| a | b |',
      '1. a\n2. b',
      '1) a',
      '---',
      '===',
      '***',
      '___',
      '<!-- c -->',
    ];
    for (final note in notes) {
      final noted = noteTodo(text, x, note);
      final items = todoItems(noted);
      expect(items.map((i) => i.text), ['x', 'y'], reason: note);
      expect(items.first.note, note, reason: noted);
      expect(items.first.noteFixed, isFalse, reason: noted);
      expect(formatTodo(noted), noted, reason: noted);
    }
    expect(noteTodo(text, x, '- y'), '- [ ] x\n\n  \\- y\n- [ ] y\n');
    expect(noteTodo(text, x, '1. a'), '- [ ] x\n\n  1\\. a\n- [ ] y\n');
    // Another backslash is the owner's and stays.
    const own = '- [ ] x\n\n  \\a and \\- b\n';
    expect(todoItems(own).single.note, '\\a and \\- b');
  });

  test('wrapTodo does not start a line with a rule or an underline', () {
    final as = List.filled(37, 'a').join(' ');
    for (final word in ['---', '===', '***', '___', '<!--', '|', '<div>']) {
      expect(wrapTodo('- [ ] ', '  ', '$as $word b'), [
        '- [ ] $as $word',
        '  b',
      ], reason: word);
    }
  });

  test('a mixed file keeps the end of the marker line', () {
    const text = '- [ ] a\r\n  b\n\r\n  c\r\n';
    expect(formatTodo(text), '- [ ] a b\r\n\r\n  c\r\n');
    expect(formatTodo(formatTodo(text)), formatTodo(text));
    // The marker line ends in a line feed and the words in CRLF.
    const other = '- [ ] a\n  b\r\n- [ ] c\n';
    final item = todoItems(other).first;
    expect(renameTodo(other, item, 'z'), '- [ ] z\n- [ ] c\n');
    expect(
      renameTodo(other, item, words(20)),
      '- [ ] ${words(15)}\n  ${words(5)}\r\n- [ ] c\n',
    );
  });

  test('ticking or taking away a neighbour keeps a fixed comment', () {
    const comment = '\n  look:\n\n      code\n';
    const text = '- [ ] p\n- [ ] a\n$comment- [ ] b\n';
    final items = todoItems(text);
    expect(items[1].noteFixed, isTrue);
    expect(toggleTodo(text, items[0]), '- [x] p\n- [ ] a\n$comment- [ ] b\n');
    expect(toggleTodo(text, items[1]), '- [ ] p\n- [x] a\n$comment- [ ] b\n');
    expect(toggleTodo(text, items[2]), '- [ ] p\n- [ ] a\n$comment- [x] b\n');
    expect(removeTodo(text, items[0]), '- [ ] a\n$comment- [ ] b\n');
    expect(removeTodo(text, items[2]), '- [ ] p\n- [ ] a\n$comment');
    expect(removeTodo(text, items[1]), '- [ ] p\n- [ ] b\n');
  });

  test('a link wider than a line stays whole', () {
    final url = 'https://example.com/${'a' * 90}';
    const text = '- [ ] old\n';
    expect(
      renameTodo(text, todoItems(text).single, 'see $url now'),
      '- [ ] see\n  $url\n  now\n',
    );
    expect(formatTodo('- [ ] see $url now\n'), '- [ ] see\n  $url\n  now\n');
    expect(
      formatTodo('- [ ] see\n  $url\n  now\n'),
      '- [ ] see\n  $url\n  now\n',
    );
  });

  test('a fence in a comment ends where its item ends', () {
    const text = '- [ ] x\n\n  ```\n  code\n- [ ] y\n- [ ] z\n';
    final items = todoItems(text);
    expect(items.map((i) => i.text), ['x', 'y', 'z']);
    expect((items.first.lastLine, items.first.noteFixed), (3, true));
    expect(removeTodo(text, items.first), '- [ ] y\n- [ ] z\n');
    expect(todoItems('- x\n\n  ```\n  code\n- y\n').map((i) => i.text), [
      'x',
      'y',
    ]);
    // A fence at the end of the text leaves the last line feed alone.
    const end = '- [ ] a\n- [ ] x\n\n  ```\n  code\n';
    expect(removeTodo(end, todoItems(end)[1]), '- [ ] a\n');

    // The line at column 0 is not the item's: it opens a fence of its own.
    const closed = '- [ ] x\n\n  ```\n  code\n```\n- [ ] y\n';
    final x = todoItems(closed).single;
    expect(x.lastLine, 3);
    expect(removeTodo(closed, x), '```\n- [ ] y\n');
  });

  test('a backslash typed before an opener stays', () {
    const text = '- [ ] x\n- [ ] y\n';
    final x = todoItems(text).first;
    for (final note in [r'\- x', r'1\. a', r'\```', r'\\- x', r'1\\) a']) {
      final noted = noteTodo(text, x, note);
      final items = todoItems(noted);
      expect(items.map((i) => i.text), ['x', 'y'], reason: noted);
      expect(items.first.note, note, reason: noted);
      expect(formatTodo(noted), noted, reason: noted);
    }
    expect(noteTodo(text, x, r'\- x'), '- [ ] x\n\n  \\\\- x\n- [ ] y\n');
    expect(noteTodo(text, x, r'1\. a'), '- [ ] x\n\n  1\\\\. a\n- [ ] y\n');
  });

  test('a tab indents to the next multiple of four columns', () {
    const text = '- [ ] a\n\tcode\n\tmore\n';
    expect(formatTodo(text), text);
    expect(formatTodo('- a\n\tcode\n\tmore\n'), '- a\n\tcode\n\tmore\n');
    // Four columns are two deeper than a marker two columns in.
    final item = todoItems('  - [ ] a\n\n\tnote\n').single;
    expect((item.lastLine, item.note), (2, 'note'));
  });

  test('the words are trimmed line by line', () {
    expect(todoItems('- [ ]  a  \n  b\n').single.text, 'a b');
    expect(todoItems('- [ ] a \n').single.text, 'a');
  });

  group('sections', () {
    TodoHeading heading(String text, String words) =>
        todoHeadings(text).firstWhere((h) => h.text == words);

    test('a section ends at a heading of its level or higher', () {
      const text = '# T\n## A\n- [ ] a\n### A1\n- [ ] a1\n## B\n- [ ] b\n';
      expect(todoHeadings(text).map((h) => (h.text, h.end)), [
        ('T', 8),
        ('A', 5),
        ('A1', 5),
        ('B', 8),
      ]);
    });

    test('a heading is renamed with its own #, on one line', () {
      const text = '## A\n- [ ] a\n';
      expect(
        renameHeading(text, heading(text, 'A'), '  New \n name '),
        '## New name\n- [ ] a\n',
      );
      const crlf = '## A\r\n- [ ] a\r\n';
      expect(
        renameHeading(crlf, heading(crlf, 'A'), 'New'),
        '## New\r\n- [ ] a\r\n',
      );
      expect(renameHeading('## B\n', heading(text, 'A'), 'New'), '## B\n');
      expect(renameHeading(text, heading(text, 'A'), ' '), '- [ ] a\n');
    });

    test('a heading goes alone, its tasks stay', () {
      const text = '- [ ] x\n\n## A\n\n- [ ] a\n';
      expect(removeHeading(text, heading(text, 'A')), '- [ ] x\n\n- [ ] a\n');
      const first = '## A\n- [ ] a\n';
      expect(removeHeading(first, heading(first, 'A')), '- [ ] a\n');
      const last = '- [ ] a\n## A';
      expect(removeHeading(last, heading(last, 'A')), '- [ ] a');
    });

    /// The owner's word of 2026-11-01: «нужен выбор: удалить только
    /// заголовок раздела или весь раздел с задачами».
    test('a section goes whole, with its tasks and the sections under it', () {
      const text =
          '- [ ] x\n\n## A\n\n- [ ] a\n### A1\n- [ ] a1\n\n## B\n\n- [ ] b\n';
      expect(
        removeSection(text, heading(text, 'A')),
        '- [ ] x\n\n## B\n\n- [ ] b\n',
      );
      expect(
        removeSection(text, heading(text, 'A1')),
        '- [ ] x\n\n## A\n\n- [ ] a\n\n## B\n\n- [ ] b\n',
        reason: 'B stays a blank line apart from the task over it',
      );
      expect(
        removeSection(text, heading(text, 'B')),
        '- [ ] x\n\n## A\n\n- [ ] a\n### A1\n- [ ] a1\n',
        reason: 'the last one takes the blank line over it',
      );
      const bare = '- [ ] x\n## A\n- [ ] a';
      expect(removeSection(bare, heading(bare, 'A')), '- [ ] x');
      const crlf = '## A\r\n- [ ] a\r\n## B\r\n- [ ] b\r\n';
      expect(removeSection(crlf, heading(crlf, 'A')), '## B\r\n- [ ] b\r\n');
      const only = '## A\n- [ ] a\n';
      expect(removeSection(only, heading(only, 'A')), '');
      expect(removeSection('## B\n', heading(text, 'A')), '## B\n');
    });

    test('a section holds what is not blank under its heading', () {
      const text = '## A\n\n## B\n- [ ] b\n## C\n### C1\n';
      expect(todoSectionHolds(text, heading(text, 'A')), isFalse);
      expect(todoSectionHolds(text, heading(text, 'B')), isTrue);
      expect(todoSectionHolds(text, heading(text, 'C')), isTrue);
      expect(todoSectionHolds(text, heading(text, 'C1')), isFalse);
      expect(todoSectionHolds('## X\n', heading(text, 'A')), isFalse);
    });

    test('a new section takes the level of the last heading', () {
      expect(todoNewSectionLevel(''), 2);
      expect(todoNewSectionLevel('- [ ] a\n'), 2);
      expect(todoNewSectionLevel('# TODO\n\n- [ ] a\n'), 2);
      expect(todoNewSectionLevel('# TODO\n## A\n'), 2);
      expect(todoNewSectionLevel('# A\n# B\n'), 1);
      expect(todoNewSectionLevel('### X\n'), 3);
      expect(todoNewSectionLevel('intro\n# A\n'), 1);
    });

    test('a new section goes to the end after a blank line', () {
      expect(appendSection('# TODO\n', 'Work'), '# TODO\n\n## Work\n');
      expect(appendSection('- [ ] a', 'B'), '- [ ] a\n\n## B\n');
      expect(appendSection('', ' B \n c'), '## B c\n');
      expect(appendSection('## A\n\n', ' '), '## A\n\n');
      expect(
        appendSection('## A\n- [ ] a\n\n', 'B'),
        '## A\n- [ ] a\n\n## B\n',
      );
    });

    test('a task added to a section is its last, before what is under it', () {
      const text = '## A\n- [ ] a\n\n### A1\n- [ ] a1\n## B\n';
      expect(addTodoIn(text, heading(text, 'A'), 'new'), (
        text: '## A\n- [ ] a\n- new\n\n### A1\n- [ ] a1\n## B\n',
        line: 2,
      ));
      expect(addTodoIn(text, heading(text, 'B'), 'new'), (
        text: '$text\n- new\n',
        line: 7,
      ));
      expect(addTodoIn('## B', heading('## B', 'B'), 'x'), (
        text: '## B\n\n- x',
        line: 2,
      ));
      const crlf = '## B\r\n';
      expect(addTodoIn(crlf, heading(crlf, 'B'), 'x'), (
        text: '## B\r\n\r\n- x\r\n',
        line: 2,
      ));
      expect(addTodoIn(text, heading(text, 'A'), '  '), isNull);
      expect(addTodoIn('## C\n', heading(text, 'A'), 'x'), isNull);
    });

    /// «сейчас в ToDo новая задача уходит к последнему разделу. потом её
    /// приходится перемещать», and «последней перед первым разделом» (the
    /// owner, 2026-11-10).
    test('a new task goes last before the first section', () {
      const text = '- [ ] a\n\n## B\n- [ ] b\n';
      expect(addTodoOnTop(text, 'new'), (
        text: '- [ ] a\n- new\n\n## B\n- [ ] b\n',
        line: 1,
      ));
      // No blank line before the heading: one is put.
      expect(addTodoOnTop('- [ ] a\n## B\n', 'new'), (
        text: '- [ ] a\n- new\n\n## B\n',
        line: 1,
      ));
      // Nothing before the first section: the task begins the text.
      expect(addTodoOnTop('## B\n- [ ] b\n', 'new'), (
        text: '- new\n\n## B\n- [ ] b\n',
        line: 0,
      ));
      // The blank lines there stay as they were.
      expect(addTodoOnTop('\n\n## B\n', 'new'), (
        text: '- new\n\n\n## B\n',
        line: 0,
      ));
      // A comment of the last task stays with it.
      expect(addTodoOnTop('- [ ] a\n  note\n\n## B\n', 'new'), (
        text: '- [ ] a\n  note\n- new\n\n## B\n',
        line: 2,
      ));
      // The name of the file is no section.
      const titled = '# TODO\n\n- [ ] a\n\n## B\n- [ ] b\n';
      expect(addTodoOnTop(titled, 'new'), (
        text: '# TODO\n\n- [ ] a\n- new\n\n## B\n- [ ] b\n',
        line: 3,
      ));
      // No section: the end.
      expect(addTodoOnTop('- [ ] a\n', 'new'), (
        text: '- [ ] a\n- new\n',
        line: 1,
      ));
      expect(addTodoOnTop('', 'new'), (text: '- new\n', line: 0));
      const crlf = '- [ ] a\r\n## B\r\n';
      expect(addTodoOnTop(crlf, ' new \n x'), (
        text: '- [ ] a\r\n- new x\r\n\r\n## B\r\n',
        line: 1,
      ));
      expect(addTodoOnTop(text, '  '), isNull);
    });

    test('a task put into a section goes first, with what is under it', () {
      const text = '- [ ] x\n  - [ ] sub\n## A\nintro\n- [ ] a\n## B\n';
      final items = todoItems(text);
      expect(moveTodoInto(text, items[0], heading(text, 'A')), (
        text: '## A\nintro\n- [ ] x\n  - [ ] sub\n- [ ] a\n## B\n',
        line: 2,
      ));
      expect(moveTodoInto(text, items[0], heading(text, 'B')), (
        text: '## A\nintro\n- [ ] a\n## B\n\n- [ ] x\n  - [ ] sub\n',
        line: 5,
      ));
      // The blank line it had under its heading goes with it.
      const apart = '## A\n\n- [ ] x\n\n## B\n';
      expect(
        moveTodoInto(apart, todoItems(apart).single, heading(apart, 'B')),
        (text: '## A\n\n## B\n\n- [ ] x\n', line: 4),
      );
      // Nested under another task, or first already.
      expect(moveTodoInto(text, items[1], heading(text, 'A')), isNull);
      expect(moveTodoInto(text, items[2], heading(text, 'A')), isNull);
    });

    test('a task put over a heading goes last in what stands over it', () {
      const text = '## A\n\n- [ ] a\n\n## B\n\n- [ ] x\n- [ ] y\n';
      final items = todoItems(text);
      expect(moveTodoOver(text, items[1], heading(text, 'B')), (
        text: '## A\n\n- [ ] a\n- [ ] x\n\n## B\n\n- [ ] y\n',
        line: 3,
      ));
      // Nothing over the heading: the task goes before it, in no section.
      const first = '## B\n\n- [ ] x\n- [ ] y\n';
      expect(moveTodoOver(first, todoItems(first)[0], heading(first, 'B')), (
        text: '- [ ] x\n\n## B\n\n- [ ] y\n',
        line: 0,
      ));
      // The last task of its section, the only one: its blank line goes too.
      const only = '## A\n\n## B\n\n- [ ] x\n';
      expect(moveTodoOver(only, todoItems(only)[0], heading(only, 'B')), (
        text: '## A\n\n- [ ] x\n\n## B\n',
        line: 2,
      ));
      // Last over the heading already, or nested under another task.
      const there = '- [ ] x\n  - [ ] sub\n\n## B\n';
      final under = todoItems(there);
      expect(moveTodoOver(there, under[0], heading(there, 'B')), isNull);
      expect(moveTodoOver(there, under[1], heading(there, 'B')), isNull);
      expect(moveTodoOver('## C\n', under[0], heading(there, 'B')), isNull);
    });

    /// The owner's word of 2026-10-31, «я не могу перенести задачу 2 в раздел
    /// A под задачей 1».
    test('a task moves next to its neighbour over a heading between', () {
      const text = '\n\n## A\n\n- [ ] 1\n\n## B\n\n- [ ] 2\n';
      final items = todoItems(text);
      expect(moveTodo(text, items[1], items[0], after: true), (
        text: '\n\n## A\n\n- [ ] 1\n- [ ] 2\n\n## B\n',
        line: 5,
      ));
      expect(moveTodo(text, items[0], items[1], after: false), (
        text: '\n\n## A\n\n## B\n\n- [ ] 1\n- [ ] 2\n',
        line: 6,
      ));
      // Neighbours with no heading between already stand there.
      const near = '- [ ] a\n\n- [ ] b\n';
      final both = todoItems(near);
      expect(moveTodo(near, both[1], both[0], after: true), isNull);
      expect(moveTodo(near, both[0], both[1], after: false), isNull);
    });

    test('a task stands a blank line apart from the heading over it', () {
      const text = '## A\n- [ ] a\n## B\n- [ ] b\n';
      final items = todoItems(text);
      expect(moveTodo(text, items[1], items[0], after: false), (
        text: '## A\n\n- [ ] b\n- [ ] a\n## B\n',
        line: 2,
      ));
      expect(appendTodo('## A\n', 'b'), '## A\n\n- b\n');
      expect(appendTodo('## A', 'b'), '## A\n\n- b\n');
      expect(appendTodo('## A\n\n', 'b'), '## A\n\n- b\n');
      final apart = todoItems('## A\n\n- [ ] x\n\n## B\n').single;
      expect(removeTodo('## A\n\n- [ ] x\n\n## B\n', apart), '## A\n\n## B\n');
      expect(removeTodo('## A\n\n- [ ] x\n', apart), '## A\n');
      expect(removeTodo('## A\r\n\r\n- [ ] x', apart), '## A');
      expect(
        removeTodo('## A\n\n- [ ] x\n- [ ] y\n', apart),
        '## A\n\n- [ ] y\n',
      );
    });

    test('a section moves whole among those of its level', () {
      const text =
          '## A\n- [ ] a\n\n## B\n- [ ] b\n### B1\n- [ ] b1\n\n## C\n- [ ] c';
      final a = heading(text, 'A');
      final b = heading(text, 'B');
      final c = heading(text, 'C');
      expect(todoSectionSiblings(text, a).map((h) => h.text), ['A', 'B', 'C']);
      expect(
        todoSectionSiblings(text, heading(text, 'B1')).map((h) => h.text),
        ['B1'],
      );
      expect(moveSection(text, c, a, after: false), (
        text:
            '## C\n- [ ] c\n## A\n- [ ] a\n\n## B\n- [ ] b\n### B1\n'
            '- [ ] b1\n',
        line: 0,
      ));
      expect(moveSection(text, a, b, after: true), (
        text:
            '## B\n- [ ] b\n### B1\n- [ ] b1\n\n## A\n- [ ] a\n\n## C\n'
            '- [ ] c',
        line: 5,
      ));
      expect(moveSection(text, a, b, after: false), isNull);
      expect(moveSection(text, heading(text, 'B1'), a, after: true), isNull);
    });
  });
}
