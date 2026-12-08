import 'dart:io';

import 'todo_text.dart';

/// The normalised names of task files, in the order they are offered.
const _names = ['todo', 'todos', 'todolist', 'tasks', 'task', 'backlog'];

const _extensions = {'', '.md', '.markdown', '.txt'};

/// Finds the task files that already lie in [project]: the files in its root
/// and in its first-level folders, whose names look like `TODO.md`,
/// `to-do.txt` or `Backlog`.
///
/// Folders whose name starts with a dot are skipped, and nothing deeper than
/// the first level is read. The root comes first, then the folders by
/// lower-cased name; inside one folder the files go by the position of their
/// name in the list of known names, then by lower-cased file name. Returns
/// absolute paths, and an empty list when the project cannot be read.
List<String> findTodoFiles(String project) {
  final folders = <String>[];
  try {
    for (final entity in Directory(project).listSync(followLinks: false)) {
      final name = todoBaseName(entity.path);
      if (name.startsWith('.')) continue;
      if (FileSystemEntity.isDirectorySync(entity.path)) {
        folders.add(entity.path);
      }
    }
  } on FileSystemException {
    return const [];
  }
  // The path itself last: two names that differ only in case would otherwise
  // come in the listing's order, and List.sort is not stable.
  folders.sort((a, b) {
    final byName = todoBaseName(a)
        .toLowerCase()
        .compareTo(todoBaseName(b).toLowerCase());
    return byName != 0 ? byName : a.compareTo(b);
  });
  return [
    ..._filesIn(project),
    for (final folder in folders) ..._filesIn(folder),
  ];
}

List<String> _filesIn(String folder) {
  final found = <(int, String, String)>[];
  try {
    for (final entity in Directory(folder).listSync(followLinks: false)) {
      final name = todoBaseName(entity.path);
      final dot = name.lastIndexOf('.');
      final stem = dot <= 0 ? name : name.substring(0, dot);
      final extension = dot <= 0 ? '' : name.substring(dot).toLowerCase();
      if (!_extensions.contains(extension)) continue;
      final rank = _names.indexOf(
        stem.toLowerCase().replaceAll(RegExp(r'[-_ ]'), ''),
      );
      if (rank < 0 || !FileSystemEntity.isFileSync(entity.path)) continue;
      found.add((rank, name.toLowerCase(), entity.path));
    }
  } on FileSystemException {
    return const [];
  }
  found.sort((a, b) {
    final byRank = a.$1.compareTo(b.$1);
    if (byRank != 0) return byRank;
    final byName = a.$2.compareTo(b.$2);
    return byName != 0 ? byName : a.$3.compareTo(b.$3);
  });
  return [for (final (_, _, path) in found) path];
}
