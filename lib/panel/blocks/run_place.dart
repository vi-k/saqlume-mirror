import 'dart:io';

import '../../console/project_files.dart' show checkoutOf;
import '../../console/project_history.dart' show projectOf;

/// The project a session or a run is in, by its name, and its worktree's name
/// when that is not the main checkout.
typedef RunPlace = ({String project, String? copy});

/// The [RunPlace] of folders as git leaves them: read once per folder.
class RunPlaces {
  final Map<String, RunPlace> _met = {};

  /// The project of [cwd] by git, whichever worktree or subfolder of it that
  /// is.
  RunPlace of(String cwd) => _met.putIfAbsent(cwd, () {
    final project = projectOf(cwd);
    final checkout = checkoutOf(
      cwd,
      exists: (path) =>
          FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
    );
    return (
      project: folderName(project),
      copy: checkout == null || checkout == project
          ? null
          : folderName(checkout),
    );
  });
}

/// The last part of [path].
String folderName(String path) {
  final trimmed = path.endsWith('/') && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  return trimmed.substring(trimmed.lastIndexOf('/') + 1);
}
