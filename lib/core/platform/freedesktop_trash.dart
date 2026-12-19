import 'dart:io';

/// The user's Trash as the freedesktop.org specification lays it out, the
/// one Dolphin shows: `$XDG_DATA_HOME/Trash`, a file under `files/` and its
/// `info/<name>.trashinfo` beside it (task 111; the rules of
/// `FreedesktopTrash` in the helper, task 110).
///
/// The info file is made first and exclusively: it is what reserves the
/// name, so two things trashed under one name never take the same place.
/// What lies on another file system is refused rather than copied: the
/// home Trash is for the home file system, and a copy could lose the
/// original halfway.
class FreedesktopTrash {
  FreedesktopTrash({required String dataHome, DateTime Function()? now})
    : root = '$dataHome/Trash',
      _now = now ?? DateTime.now;

  /// The Trash of the user whose data folder is [environment]'s
  /// `XDG_DATA_HOME`, or `~/.local/share`.
  factory FreedesktopTrash.of(Map<String, String> environment) {
    final named = environment['XDG_DATA_HOME'];
    return FreedesktopTrash(
      dataHome: named != null && named.startsWith('/')
          ? named
          : '${environment['HOME'] ?? ''}/.local/share',
    );
  }

  final String root;
  final DateTime Function() _now;

  /// Moves the file or folder at the absolute [path] to the Trash. Throws a
  /// [FileSystemException] when there is nothing there, when it lies on
  /// another file system, or when it could not be moved; nothing is left
  /// behind then.
  void move(String path) {
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      throw FileSystemException('nothing to trash', path);
    }
    final files = Directory('$root/files');
    final info = Directory('$root/info');
    for (final folder in [files, info]) {
      if (!folder.existsSync()) folder.createSync(recursive: true);
    }
    final base = path.substring(path.lastIndexOf('/') + 1);
    for (var attempt = 1; ; attempt++) {
      final name = attempt == 1 ? base : '$base.$attempt';
      final infoFile = File('${info.path}/$name.trashinfo');
      try {
        infoFile.createSync(exclusive: true);
      } on FileSystemException catch (error) {
        if (infoFile.existsSync() || error.osError?.errorCode == 17) continue;
        rethrow;
      }
      try {
        infoFile.writeAsStringSync(trashInfo(path));
        _rename(path, '${files.path}/$name');
      } on FileSystemException {
        try {
          infoFile.deleteSync();
        } on FileSystemException {
          // An info file without its file is skipped by every file manager.
        }
        rethrow;
      }
      return;
    }
  }

  /// The info file's text: the original path, escaped as a URL path, and
  /// when, in local time without a zone, as the specification asks.
  String trashInfo(String path) {
    final at = _now();
    String two(int value) => value.toString().padLeft(2, '0');
    final date =
        '${at.year.toString().padLeft(4, '0')}-${two(at.month)}-${two(at.day)}'
        'T${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
    // By segments: `Uri(path:)` leaves a `%` of the name as it is, and
    // `a%20b.txt` came back as `a b.txt` (review of task 111, finding 9).
    final escaped = Uri(pathSegments: path.split('/')).path;
    return '[Trash Info]\nPath=$escaped\nDeletionDate=$date\n';
  }

  /// `rename(2)`, which never copies: across file systems it fails.
  static void _rename(String from, String to) {
    switch (FileSystemEntity.typeSync(from, followLinks: false)) {
      case FileSystemEntityType.directory:
        Directory(from).renameSync(to);
      case FileSystemEntityType.link:
        Link(from).renameSync(to);
      default:
        File(from).renameSync(to);
    }
  }
}
