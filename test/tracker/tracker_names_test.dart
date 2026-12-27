import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Since task 584 the tracker is called the tracker in the code too, by the
/// owner's word: «в коде тоже надо сделать рефакторинг, чтобы трекер
/// назывался везде трекером». `todo` names only the project's task file a new
/// tracker takes tasks from, and what older builds wrote.
void main() {
  /// The names of the task file and of the import of its tasks, by its name
  /// in the protocol, wherever they stand.
  const ofTheFile = {
    'todo_file',
    'TodoImport',
    'TodoImportFinder',
    'findTodoImport',
    'todoItems',
    'todoHeadings',
    'todoTitleHeading',
    'todoFiles',
    'todo_files',
    'trackerImportFromTodo',
    'TrackerImportTodo',
    'importTodo',
    'import_todo',
  };

  /// Where the bare word stands: the text of the task file, and the names a
  /// build before wrote, read as those of now.
  const plain = {
    'lib/tracker/tracker_start.dart',
    'lib/panel/block_arrangement.dart',
    'lib/window/panel_tab.dart',
  };

  test('todo names nothing of the tracker in the code', () {
    final wrong = <String>[];
    final met = <String>{};
    for (final root in ['lib', 'macos/Runner', 'linux/runner']) {
      for (final file in Directory(root).listSync(recursive: true)) {
        if (file is! File || !_source.hasMatch(file.path)) continue;
        final path = file.path;
        if (path == _reader || path.contains('l10n/app_localizations')) {
          continue;
        }
        if (_todo.hasMatch(path)) wrong.add(path);
        final names = {
          for (final match in _todo.allMatches(
            file.readAsStringSync().replaceAll(_comment, ''),
          ))
            match[0]!,
        }..removeWhere((name) => name.contains('oDouble'));
        met.addAll(names);
        if (names.remove('todo')) {
          met.add(path);
          if (!plain.contains(path)) wrong.add('$path: todo');
        }
        for (final name in names.difference(ofTheFile)) {
          wrong.add('$path: $name');
        }
      }
    }
    expect(wrong, isEmpty);
    // What is said no more leaves the lists.
    expect(met, containsAll({...ofTheFile, ...plain}));
  });
}

const _reader = 'lib/tracker/todo_file.dart';
final _source = RegExp(r'\.(dart|arb|swift|cc|h)$');

/// A comment over its own line or after the code; not the `//` of an address.
final _comment = RegExp(r'(^|\s)//.*$', multiLine: true);
final _todo = RegExp(r'\w*to_?do\w*', caseSensitive: false);
