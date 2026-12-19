import 'dart:convert';
import 'dart:io';

import '../agents/desk/owner_only.dart';
import '../core/platform/places.dart';

/// Where the journal of the owner's actions in the window lives: a folder of
/// its own beside the helper's. What is in it stays on this Mac till the user
/// sends the file of «Help → Save Log…», which takes it without the owner's
/// words (`actionLine`).
String actionLogPath(String home) => Places.forHome(home).actions;

/// The journal on the disk, `actions.jsonl` in [directory] and the older
/// `actions.jsonl.1` to `.4`, as the helper keeps its own
/// (`DiagnosticsLogger`): a JSON object a line, the oldest file going when
/// the newest is full.
///
/// The folder and the files are the owner's alone. Each line is on the disk
/// before the next is taken. A second copy of the app writes into the same
/// files: a lock on `actions.lock` keeps the two from one another, for
/// `dart:io` has no append the system itself makes whole.
final class ActionLogFiles {
  ActionLogFiles(
    this.directory, {
    this.longestFile = 1024 * 1024,
    this.olderFiles = 4,
  }) : assert(olderFiles > 0, 'a full file has to go somewhere');

  final String directory;

  /// The most bytes a file takes, and how many full ones are kept beside the
  /// one written.
  final int longestFile;
  final int olderFiles;

  /// The files there are, the oldest lines first.
  List<File> oldestFirst() =>
      [for (var older = olderFiles; older >= 0; older--) _file(older)]
          .where((file) => file.existsSync())
          .toList();

  static const _newLine = 0x0A;

  File _file(int older) =>
      File('$directory/actions.jsonl${older == 0 ? '' : '.$older'}');

  /// Writes [line] after the last one. Throws when it cannot, and leaves no
  /// part of it behind.
  Future<void> append(String line) async {
    final folder = Directory(directory);
    await folder.parent.create(recursive: true);
    await keepOwnerOnlyDirectory(folder);
    final lock = await File('$directory/actions.lock')
        .open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      await _appendLocked(utf8.encode(line));
    } finally {
      // Lets go of the lock too.
      await lock.close();
    }
  }

  Future<void> _appendLocked(List<int> line) async {
    final file = _file(0);
    final open = await _open(file);
    try {
      final length = await open.length();
      // The end of the app, or of the Mac, may have cut the last line short:
      // this one starts on a line of its own.
      final bytes = [
        if (length > 0 && !await _endsLine(open, length)) _newLine,
        ...line,
        _newLine,
      ];
      if (length > 0 && length + bytes.length > longestFile) {
        await _turn();
        return await _appendLocked(line);
      }
      await open.setPosition(length);
      try {
        await open.writeFrom(bytes);
        await open.flush();
      } on FileSystemException {
        // A full disk took a part of it.
        await open.truncate(length);
        rethrow;
      }
    } finally {
      await open.close();
    }
  }

  /// [file] to write after its last line, made the owner's alone.
  static Future<RandomAccessFile> _open(File file) async {
    if (!await file.exists()) {
      await file.create();
      await keepOwnerOnly(ownerOnlyFileMode, file.path);
    }
    return file.open(mode: FileMode.append);
  }

  static Future<bool> _endsLine(RandomAccessFile open, int length) async {
    await open.setPosition(length - 1);
    return await open.readByte() == _newLine;
  }

  /// The full file becomes the first of the older ones, and the oldest goes:
  /// a rename takes the place of what is there.
  Future<void> _turn() async {
    for (var older = olderFiles; older > 0; older--) {
      final newer = _file(older - 1);
      if (await newer.exists()) await newer.rename(_file(older).path);
    }
  }
}
