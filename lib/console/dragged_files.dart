import 'pasted_paths.dart';

/// Files carried by the pointer out of a list of the window's own, the
/// Explorer's tree or its open files, to be let go over a console: the
/// in-window twin of the files a Finder drag brings ([FileDrop]).
final class DraggedFiles {
  const DraggedFiles(this.paths);

  /// The files, by their whole paths.
  final List<String> paths;
}

/// [paths] as a console takes files let go over it: as Terminal types
/// them, with a space after the last, each from [folder] when it is in it
/// and whole when not. The owner, 2026-11-30, «да, всё по рекомендации»:
/// a path from the session's folder is shorter, to the agent and to the
/// shell alike, and says the same.
String droppedPaths(List<String> paths, {String? folder}) {
  final base = switch (folder) {
    null || '' || '/' => null,
    final folder when folder.endsWith('/') => folder,
    final folder => '$folder/',
  };
  return '${pastedPaths([for (final path in paths)
    if (base != null && path.startsWith(base) && path.length > base.length) path.substring(base.length) else path])} ';
}
