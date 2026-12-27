import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/todo_file.dart';

void main() {
  group('the task files of a project', () {
    late Directory dir;
    late String root;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('todo_file');
      root = dir.path;
    });

    tearDown(() => dir.deleteSync(recursive: true));

    void touch(String relative) {
      final file = File('$root/$relative');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('');
    }

    test('root first, then folders by name, then by the list of names', () {
      for (final name in [
        'Backlog.md',
        'TODO',
        'zeta/to-do.md',
        'Alpha/tasks.txt',
        'Alpha/todo.md',
        '.hidden/todo.md',
        'deep/x/todo.md',
        'notes.md',
        'todo.org',
      ]) {
        touch(name);
      }
      expect(findTodoFiles(root).map((p) => p.substring(root.length + 1)), [
        'TODO',
        'Backlog.md',
        'Alpha/todo.md',
        'Alpha/tasks.txt',
        'zeta/to-do.md',
      ]);
    });

    test('a folder named like a todo is not a file', () {
      Directory('$root/todo').createSync();
      expect(findTodoFiles(root), isEmpty);
    });

    test('a folder that cannot be read is passed over, the rest is found', () {
      touch('TODO.md');
      touch('docs/tasks.md');
      touch('locked/todo.md');
      final locked = '$root/locked';
      Process.runSync('chmod', ['000', locked]);
      addTearDown(() => Process.runSync('chmod', ['755', locked]));
      expect(findTodoFiles(root).map((p) => p.substring(root.length + 1)), [
        'TODO.md',
        'docs/tasks.md',
      ]);
    });

    test('a project that cannot be read finds nothing', () {
      touch('TODO.md');
      Process.runSync('chmod', ['000', root]);
      addTearDown(() => Process.runSync('chmod', ['755', root]));
      expect(findTodoFiles(root), isEmpty);
    });

    test('a link is found by its own path, to a file or a folder', () {
      final away = Directory.systemTemp.createTempSync('todo_file_away');
      addTearDown(() => away.deleteSync(recursive: true));
      File('${away.path}/notes.md').writeAsStringSync('');
      File('${away.path}/todo.md').writeAsStringSync('');
      Link('$root/TODO.md').createSync('${away.path}/notes.md');
      Link('$root/shared').createSync(away.path);
      Link('$root/tasks.md').createSync('$root/nowhere.md');
      expect(findTodoFiles(root).map((p) => p.substring(root.length + 1)), [
        'TODO.md',
        'shared/todo.md',
      ]);
    });

    test('.todo is neither a name nor an extension of a task file', () {
      touch('.todo');
      touch('todo.todo');
      touch('docs/.todo');
      expect(findTodoFiles(root), isEmpty);
    });

    test('a missing project finds nothing', () {
      expect(findTodoFiles('/no/such/place'), isEmpty);
    });
  });

  group('the file a new tracker takes its tasks from', () {
    late String root;

    setUp(() {
      final dir = Directory.systemTemp.createTempSync('todo_import');
      addTearDown(() => dir.deleteSync(recursive: true));
      root = dir.path;
      Directory('$root/docs').createSync();
      File('$root/docs/tasks.md').writeAsStringSync('');
    });

    test('is the first one found while none was chosen', () {
      expect(todoImportOf(root, {'/other': '/other/TODO.md'}), (
        file: '$root/docs/tasks.md',
        missing: null,
      ));
      expect(todoImportOf('$root/docs/none', const {}), (
        file: null,
        missing: null,
      ));
    });

    test('is the one chosen, whatever its name', () {
      File('$root/plan.md').writeAsStringSync('');
      expect(todoImportOf(root, {root: '$root/plan.md'}), (
        file: '$root/plan.md',
        missing: null,
      ));
    });

    test('is one found beside the word that the chosen one is gone', () {
      expect(todoImportOf(root, {root: '$root/tasks.md'}), (
        file: '$root/docs/tasks.md',
        missing: '$root/tasks.md',
      ));
      File('$root/docs/tasks.md').deleteSync();
      expect(todoImportOf(root, {root: '$root/tasks.md'}), (
        file: null,
        missing: '$root/tasks.md',
      ));
    });

    test('is none where the owner said there are no tasks', () {
      expect(todoImportOf(root, {root: null}), (file: null, missing: null));
    });

    test('is found the same on an isolate of its own', () async {
      expect(await findTodoImport(root, const {}), (
        file: '$root/docs/tasks.md',
        missing: null,
      ));
    });
  });

  group('the tasks of a text', () {
    /// The words, the comment and the tick of every task of [text].
    List<(String, String, bool)> read(String text) => [
      for (final item in todoItems(text)) (item.text, item.note, item.done),
    ];

    test('an item takes its continuation lines, a plain bullet is open', () {
      expect(read('- [ ] one\n  more\n- [x] two\n* [X] three\n+ four\n'), [
        ('one more', '', false),
        ('two', '', true),
        ('three', '', true),
        ('four', '', false),
      ]);
      expect(todoItems('# H\n\n- a\n  cont\n  - b\n').map((i) => i.line), [
        2,
        4,
      ]);
    });

    test('the comment is the paragraphs after the words, nested tasks '
        'apart', () {
      expect(
        read('- [ ] one\n  two\n\n  a\n  b\n\n  c\n  - [ ] sub\n\nstray\n'),
        [('one two', 'a b\nc', false), ('sub', '', false)],
      );
      // A line no deeper than the marker is not the item's.
      expect(read('- [ ] one\n\nstray\n'), [('one', '', false)]);
      // A block that is no paragraph is the comment, a fenced one whole.
      expect(read('- [ ] step\n  1. a\n- [ ] next\n'), [
        ('step', '1. a', false),
        ('next', '', false),
      ]);
      expect(
        read('- [ ] x\n\n  ```sh\n  - [ ] make\n  ```\n- [ ] y\n')
            .map((i) => i.$1),
        ['x', 'y'],
      );
    });

    test('CRLF and mixed breaks are no part of the words', () {
      expect(read('- [ ] a\r\n\r\n  why\r\n- [ ] b\n- [x] c'), [
        ('a', 'why', false),
        ('b', '', false),
        ('c', '', true),
      ]);
    });

    test('a backslash the older builds put before an opener goes, another '
        'stays', () {
      String note(String line) => todoItems('- [ ] x\n\n  $line\n').single.note;
      expect(note(r'\- y'), '- y');
      expect(note(r'\# h'), '# h');
      expect(note(r'1\. a'), '1. a');
      expect(note(r'\\- x'), r'\- x');
      expect(note(r'\a and \- b'), r'\a and \- b');
    });

    test('a tab indents to the next multiple of four columns', () {
      // Four columns are two deeper than a marker two columns in.
      expect(read('  - [ ] a\n\n\tnote\n'), [('a', 'note', false)]);
    });

    test('a bullet without words or a box is no task', () {
      expect(todoItems('- \n-   \n* \t\n'), isEmpty);
    });

    test('headings carry their level', () {
      expect(todoHeadings('# A\ntext\n## B\n').map((h) => (h.line, h.level)), [
        (0, 1),
        (2, 2),
      ]);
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
      expect(todoItems('    ```\n- [ ] a\n    ```\n').map((i) => i.text), [
        'a',
      ]);
      // A backtick in the info string: words, not a fence; the second line
      // opens one.
      expect(todoItems('``` a ` b\n- [ ] t\n```\n').map((i) => i.text), ['t']);
      // A tilde fence may have backticks after it.
      expect(todoItems('~~~ a ` b\n- [ ] t\n~~~\n'), isEmpty);
      // A closing fence four columns in does not close.
      expect(todoItems('```\ncode\n    ```\n- [ ] t\n'), isEmpty);
      // Three columns in, both still fence.
      expect(
        todoItems('   ```\n- [ ] t\n   ```\n- [ ] u\n').map((i) => i.text),
        ['u'],
      );
    });

    test(
      'an unclosed fence runs to the end, and only its own kind closes it',
      () {
        // Not closed: the rest of the file is code, as CommonMark has it.
        expect(
          todoItems('- [ ] a\n```\n- [ ] b\n- [ ] c\n').map((i) => i.text),
          ['a'],
        );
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
      expect(
        todoItems('- [ ] a\n\n      ```\n  - [ ] b\n').map((i) => i.text),
        ['a', 'b'],
      );
      // Three past them: a fence, which holds the line under it.
      expect(todoItems('- [ ] a\n\n     ```\n  - [ ] b\n').map((i) => i.text), [
        'a',
      ]);
    });

    test('the words are trimmed line by line', () {
      expect(todoItems('- [ ]  a  \n  b\n').single.text, 'a b');
      expect(todoItems('- [ ] a \n').single.text, 'a');
    });

    test('a title is the one first heading on the first line', () {
      expect(todoTitleHeading('\n# Tasks\n## A\n')?.text, 'Tasks');
      expect(todoTitleHeading('# A\n# B\n'), isNull);
      expect(todoTitleHeading('- a\n# Tasks\n'), isNull);
      expect(todoTitleHeading('## A\n'), isNull);
    });
  });
}
