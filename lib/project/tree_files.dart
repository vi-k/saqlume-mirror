import 'dart:io';

import '../core/native/native_control.dart';

/// What the Explorer's tree does to the files it shows: from the backlog's
/// second round of the Explorer, agreed by the owner on 2026-11-30, «да,
/// всё по рекомендации». Each takes whole paths and throws when it could
/// not be done; a name taken is told by [exists] first.
abstract interface class TreeFiles {
  /// Whether anything, a file, a folder or a link, is at [path].
  Future<bool> exists(String path);

  /// Makes an empty file at [path], and the folders before it that are
  /// not there.
  Future<void> makeFile(String path);

  /// Makes a folder at [path], and the folders before it that are not
  /// there.
  Future<void> makeFolder(String path);

  /// Moves or renames the file or folder at [from] to [to].
  Future<void> move(String from, String to);

  /// Moves the file or folder at [path] to the Trash.
  Future<void> trash(String path);
}

/// [TreeFiles] on the disk, the Trash the host's.
final class DiskTreeFiles implements TreeFiles {
  const DiskTreeFiles();

  @override
  Future<bool> exists(String path) async =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  @override
  Future<void> makeFile(String path) =>
      File(path).create(recursive: true, exclusive: true);

  @override
  Future<void> makeFolder(String path) async {
    if (await exists(path)) {
      throw FileSystemException('There is something there already', path);
    }
    await Directory(path).create(recursive: true);
  }

  @override
  Future<void> move(String from, String to) async {
    if (await exists(to)) {
      throw FileSystemException('There is something there already', to);
    }
    final entity = switch (FileSystemEntity.typeSync(
      from,
      followLinks: false,
    )) {
      FileSystemEntityType.directory => Directory(from),
      FileSystemEntityType.link => Link(from),
      _ => File(from),
    };
    await entity.rename(to);
  }

  @override
  Future<void> trash(String path) => const NativeControl().trashFile(path);
}

/// The folder [path] is in: none for the disk's root.
String? folderOf(String path) {
  final slash = path.lastIndexOf('/');
  if (slash < 0) return null;
  return slash == 0 ? '/' : path.substring(0, slash);
}

/// Whether [name], typed into the tree's field, is a name to give: with
/// [nested], one with folders before it too, as VS Code takes `docs/new.md`
/// for a new file in a new folder.
bool isTreeName(String name, {bool nested = false}) {
  final parts = name.split('/');
  if (!nested && parts.length > 1) return false;
  return parts.every((part) => part.isNotEmpty && part != '.' && part != '..');
}
