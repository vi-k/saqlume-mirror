import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/todo/todo_finder.dart';

void main() {
  late Directory dir;
  late String root;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('todo_finder');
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
    final away = Directory.systemTemp.createTempSync('todo_finder_away');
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
}
