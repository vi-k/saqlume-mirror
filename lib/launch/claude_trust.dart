import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../console/claude_theme.dart' show claudeConfigDir;
import '../core/platform/host_commands.dart';

/// Claude Code's global file for [environment], the one that keeps which
/// folders are trusted: `.claude.json` in `CLAUDE_CONFIG_DIR` when that is a
/// path, else in [home]; but the older `.config.json` in its configuration
/// folder while that is a file with words in it, or an empty one with no
/// `.claude.json` beside. As Claude Code 2.1.332's `getGlobalClaudeFile`
/// (`rE`). [fileSize] is the size of the file at a path, null when there is
/// none.
String claudeGlobalConfigPath(
  Map<String, String> environment, {
  required String home,
  required int? Function(String path) fileSize,
}) {
  final set = environment['CLAUDE_CONFIG_DIR'];
  final folder = set != null && set.startsWith('/') ? set : home;
  final current = '$folder/.claude.json';
  final legacy = '${claudeConfigDir(environment, home: home)}/.config.json';
  return switch (fileSize(legacy)) {
    null => current,
    0 when fileSize(current) != null => current,
    _ => legacy,
  };
}

/// Whether Claude Code trusts [folder], from the root, by its global file
/// [config]: true when `projects[<path>].hasTrustDialogAccepted` is true for
/// [folder] or a folder over it, up to the root of the git repository
/// [folder] is in, or up to `/` outside one. A folder in a repository is not
/// trusted by a trust given over the repository: Claude Code 2.1.332 walks
/// no further than its root (`Oh` under `Th`). Null when [config] says
/// nothing that can be read: no file, or not the shape Claude Code writes; a
/// file with no `projects` yet trusts nothing.
///
/// In a folder not trusted, Claude Code 2.1.341 and later has `claude --bg`
/// ask whether to trust it before the session starts, in the launch's own
/// terminal; before 2.1.341 the session started, and once unloaded Claude
/// Code would not wake it: «Couldn't wake … — Workspace not trusted». See
/// `docs/records/2026-11-30-a-folder-claude-does-not-trust-design.md`.
///
/// [home] is never trusted, whatever the file says: Claude Code 2.1.339
/// keeps no trust of the home folder, its trust dialog answering for one
/// session only, and will not start or wake a background session there
/// («The home directory is trusted one session at a time»).
///
/// [folder] and [home] are compared as written: [readClaudeTrust] gives
/// them with their links followed, as Claude Code matches them.
bool? claudeTrustsFolder(
  String folder, {
  required Object? config,
  required String home,
  required bool Function(String path) exists,
}) {
  var path = _withoutEndSlash(folder);
  if (!path.startsWith('/')) return null;
  if (path == _withoutEndSlash(home)) return false;
  if (config is! Map<String, Object?>) return null;
  final projects = config['projects'] ?? const <String, Object?>{};
  if (projects is! Map<String, Object?>) return null;
  final root = _gitRootOf(path, exists);
  while (true) {
    final entry = projects[path];
    if (entry is Map<String, Object?> &&
        entry['hasTrustDialogAccepted'] == true) {
      return true;
    }
    if (path == root || path == '/') return false;
    final up = path.substring(0, path.lastIndexOf('/'));
    path = up.isEmpty ? '/' : up;
  }
}

/// The nearest folder at [path] or over it with a `.git` in it, a folder or
/// a worktree's file; null when there is none up to `/`.
String? _gitRootOf(String path, bool Function(String path) exists) {
  var at = path;
  while (true) {
    if (exists(at == '/' ? '/.git' : '$at/.git')) return at;
    if (at == '/') return null;
    final up = at.substring(0, at.lastIndexOf('/'));
    at = up.isEmpty ? '/' : up;
  }
}

String _withoutEndSlash(String path) => path.length > 1 && path.endsWith('/')
    ? path.substring(0, path.length - 1)
    : path;

/// [folder], from the root, with every link on its way followed and no
/// slash at its end: the folder Claude Code means by it. As written, but for
/// the slash, when it cannot be followed: gone, or not readable.
Future<String> realFolder(String folder) async {
  try {
    return await Directory(folder).resolveSymbolicLinks();
  } on FileSystemException {
    return _withoutEndSlash(folder);
  }
}

/// [claudeTrustsFolder] on the disk: [configPath] read now, as Claude Code
/// rewrites it with every session, for [folder] and [home] with their links
/// followed. Null when it cannot be read; the home is never trusted, read
/// or not.
Future<bool?> readClaudeTrust(
  String folder,
  String configPath, {
  required String home,
}) async {
  final real = await realFolder(folder);
  final realHome = await realFolder(home);
  if (real == realHome) return false;
  Object? config;
  try {
    config = jsonDecode(await File(configPath).readAsString());
  } on Exception {
    return null;
  }
  return claudeTrustsFolder(
    real,
    config: config,
    home: realHome,
    exists: (path) =>
        FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound,
  );
}

/// What Claude Code 2.1.339 writes for a folder it first meets, but trusted:
/// the fields every entry of its global file has.
const _newProject = <String, Object?>{
  'allowedTools': <Object?>[],
  'mcpContextUris': <Object?>[],
  'mcpServers': <String, Object?>{},
  'enabledMcpjsonServers': <Object?>[],
  'disabledMcpjsonServers': <Object?>[],
  'hasTrustDialogAccepted': true,
  'hasClaudeMdExternalIncludesApproved': false,
  'hasClaudeMdExternalIncludesWarningShown': false,
};

/// Claude Code's global file [config] with each of [folders], from the root,
/// trusted, as its trust dialog leaves it: `projects[<folder>]
/// .hasTrustDialogAccepted` true, the rest of a folder's entry kept, a new
/// entry in the shape Claude Code writes. Claude Code's own words for a
/// folder it will not trust say the same: «set projects[…]
/// .hasTrustDialogAccepted to true». Null when [config] is not the shape
/// Claude Code writes: nothing should be written over it.
Map<String, Object?>? claudeConfigTrusting(
  Object? config,
  Iterable<String> folders,
) {
  if (config is! Map<String, Object?>) return null;
  final projects = config['projects'] ?? <String, Object?>{};
  if (projects is! Map<String, Object?>) return null;
  final trusted = {...projects};
  for (final folder in folders) {
    final path = _withoutEndSlash(folder);
    if (!path.startsWith('/')) return null;
    final entry = trusted[path];
    if (entry != null && entry is! Map<String, Object?>) return null;
    trusted[path] = {
      ...(entry as Map<String, Object?>? ?? _newProject),
      'hasTrustDialogAccepted': true,
    };
  }
  return {...config, 'projects': trusted};
}

/// Writes Claude Code's trust of [folder], from the root, into its global
/// file at [configPath], as [claudeConfigTrusting] says; true once it is
/// there. [folder] as written and with its links followed: Claude Code
/// matches the folder its links lead to.
///
/// Claude Code rewrites the file with every session under proper-lockfile's
/// lock: the folder `<file>.lock` (seen beside `.claude.json` while sessions
/// saved it, 2026-12-08), held while it reads the file, changes it and
/// renames a whole new one over it. This does the same under the same lock:
/// no session's change between the reading and the renaming is lost, and
/// none reads half a file.
///
/// - The lock is made with `mkdir`, which fails when it is there, and is
///   waited for [wait] at most; a second lock, for no longer than what is
///   left of [hold]. A lock left by another writer is not taken over here:
///   told by its age only, it could be removed just as another writer took
///   it over and made it anew, and two would write at once. Claude Code's
///   own next save takes such a lock over.
/// - A lock a crashed write of this app left is let go by the next write:
///   each write keeps the path and the time of the locks it took in its
///   own folder, and a folder left a minute ago or more is a crashed
///   write's (a live one is done in seconds). Its lock is removed only while
///   it is the one made then, by its time; renamed away first and its time
///   checked again, so a lock made anew meanwhile is put back, not removed.
///   Behind a link two locks are taken, and Claude Code takes one of them
///   only: the other, left by a crash, would else hold every press after.
/// - The file is replaced only within [hold] of taking the first lock and
///   while the locks are still the ones made here: a write stalled long
///   enough for Claude Code to take a lock over gives up rather than
///   overwrite what it wrote. A lock is let go only while it is still this
///   one.
/// - A file behind a link, as dotfiles often are, is read and replaced where
///   the link leads, once followed, and both the link's lock and the
///   file's are taken: renamed over the link, the new file would cut it.
/// - The new file is made in that folder of this write's own, closed to
///   others before anything is in it, as a copy of the old one with its
///   permissions, owner and access list: the file holds the account, and a
///   file made open and closed after could be read by whoever opened it in
///   between.
///
/// Writes of this process go one after another, so two of them never let go
/// of one crashed write's lock at once.
///
/// [beforeReplace] runs once the new file is written, just before it
/// replaces the old: for a case to play a writer that comes in there.
Future<bool> writeClaudeTrust(
  String folder,
  String configPath, {
  Duration wait = const Duration(seconds: 5),
  Duration hold = const Duration(seconds: 1),
  @visibleForTesting Future<void> Function()? beforeReplace,
}) {
  final write = _writes.then(
    (_) => _writeClaudeTrust(
      folder,
      configPath,
      wait: wait,
      hold: hold,
      beforeReplace: beforeReplace,
    ),
  );
  // A write that failed past its own care leaves the next one waiting on
  // nothing: the queue goes on.
  _writes = write.onError((_, _) => false);
  return write;
}

/// The last of this process's writes of Claude Code's trust, which the next
/// waits for. Never fails.
Future<Object?> _writes = Future<Object?>.value();

Future<bool> _writeClaudeTrust(
  String folder,
  String configPath, {
  required Duration wait,
  required Duration hold,
  required Future<void> Function()? beforeReplace,
}) async {
  final held = <_Lock>[];
  Directory? own;
  try {
    final folders = {_withoutEndSlash(folder), await realFolder(folder)};
    final target = await File(configPath).resolveSymbolicLinks();
    // Told apart by the folder they are in, links followed: the link's lock
    // and the file's are one when only a folder over the file is a link.
    final locks = {
      for (final file in [configPath, target])
        '${await realFolder(File(file).parent.path)}/'
            '${file.substring(file.lastIndexOf('/') + 1)}.lock',
    };
    await _recoverCrashed(target);
    final folderOfOwn = Directory(
      '$target.saqlume.$pid.${DateTime.now().microsecondsSinceEpoch}',
    );
    final made = await Process.run('/bin/mkdir', [
      '-m',
      '700',
      folderOfOwn.path,
    ]);
    if (made.exitCode != 0) return false;
    own = folderOfOwn;
    if ((await folderOfOwn.stat()).mode & 0x1ff != 0x1c0) return false;
    // Without the access list it took from the folder it is in: one entry
    // there made to pass on to new files would pass on to the new file too,
    // and the old file's list would come to it on top of that.
    if (HostCommands.current.foldersInheritAccessLists) {
      final cleared = await Process.run('/bin/chmod', ['-N', folderOfOwn.path]);
      if (cleared.exitCode != 0) return false;
    }
    final record = File('${folderOfOwn.path}/$_record');
    // Held from the first lock on: waiting for the second ages the first,
    // and is worth only what is left of the hold.
    DateTime? taken;
    for (final path in locks) {
      final left = taken == null
          ? wait
          : hold - DateTime.now().difference(taken);
      if (left < Duration.zero) return false;
      final lock = await _Lock.take(path, wait: left);
      if (lock == null) return false;
      taken ??= DateTime.now();
      held.add(lock);
      await record.writeAsString(
        '${jsonEncode([lock.path, lock.made.microsecondsSinceEpoch])}\n',
        mode: FileMode.append,
        flush: true,
      );
    }
    final file = File(target);
    final config = claudeConfigTrusting(
      jsonDecode(await file.readAsString()),
      folders,
    );
    if (config == null) return false;
    // A copy of the old file first, then written over: `cp -p` carries its
    // permissions, owner and, on macOS, its access list over to the new.
    final temporary = File('${folderOfOwn.path}/new.json');
    final copied = await Process.run('/bin/cp', ['-p', target, temporary.path]);
    if (copied.exitCode != 0) return false;
    await temporary.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config),
      flush: true,
    );
    await beforeReplace?.call();
    if (DateTime.now().difference(taken!) > hold) return false;
    for (final lock in held) {
      if (!await lock.isOurs()) return false;
    }
    await temporary.rename(target);
    return true;
  } on Exception {
    return false;
  } finally {
    // The locks first: a crash between leaves the folder with its record,
    // and a lock gone or made anew since is left alone by its time.
    for (final lock in held.reversed) {
      await lock.release();
    }
    try {
      if (own != null && await own.exists()) {
        await own.delete(recursive: true);
      }
    } on FileSystemException {
      // Left beside the file: the next write sweeps it.
    }
  }
}

/// The file in a write's own folder that keeps the locks it took, a line
/// each: their path and the time they were made at.
const _record = 'locks';

/// Lets go of the locks a write of this app that crashed left, as its own
/// folder `<target>.saqlume.<pid>.<time>` beside [target] keeps them, and
/// removes the folder: one left a minute ago or more, while a live write is
/// done in seconds.
Future<void> _recoverCrashed(String target) async {
  final name = '${target.substring(target.lastIndexOf('/') + 1)}.saqlume.';
  final crashed = <Directory>[];
  try {
    await for (final entry in File(target).parent.list(followLinks: false)) {
      if (entry is Directory &&
          entry.path
              .substring(entry.path.lastIndexOf('/') + 1)
              .startsWith(name) &&
          DateTime.now().difference((await entry.stat()).modified) >=
              const Duration(minutes: 1)) {
        crashed.add(entry);
      }
    }
  } on FileSystemException {
    // Left for the next write.
  }
  // Each on its own: one that cannot be read or removed leaves the others
  // to be let go of all the same.
  for (final entry in crashed) {
    try {
      final record = File('${entry.path}/$_record');
      if (await record.exists()) {
        for (final line in await record.readAsLines()) {
          final Object? kept;
          try {
            kept = jsonDecode(line);
          } on FormatException {
            // A line the crash cut short: its lock is left for Claude Code.
            continue;
          }
          if (kept case [final String path, final int made]) {
            await _Lock.letGoCrashed(
              path,
              DateTime.fromMicrosecondsSinceEpoch(made),
            );
          }
        }
      }
      await entry.delete(recursive: true);
    } on FileSystemException {
      // Left for the next write.
    }
  }
}

/// A proper-lockfile lock this made: the folder [path] and the time it was
/// made at, which tells it from one another writer made after taking it
/// over.
final class _Lock {
  _Lock._(this.path, this.made);

  final String path;
  final DateTime made;

  /// Makes the folder [path], retrying while another holds it, for [wait]
  /// at most; null when it could not. Dart's [Directory.create] answers a
  /// folder already there as made, so `mkdir`, which refuses it.
  static Future<_Lock?> take(String path, {required Duration wait}) async {
    final until = DateTime.now().add(wait);
    while (true) {
      if ((await Process.run('/bin/mkdir', [path])).exitCode == 0) {
        return _Lock._(path, (await Directory(path).stat()).modified);
      }
      if (!DateTime.now().isBefore(until)) return null;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Removes the lock at [path] a crashed write of this app made at [made],
  /// while it is that one. Renamed away before it is removed, and its time
  /// checked again there: one made anew between the first look and the
  /// renaming is put back.
  static Future<void> letGoCrashed(String path, DateTime made) async {
    try {
      final there = await Directory(path).stat();
      if (there.type != FileSystemEntityType.directory ||
          there.modified != made) {
        return;
      }
      final away = await Directory(path).rename(
        '$path.saqlume-gone.$pid.${DateTime.now().microsecondsSinceEpoch}',
      );
      if ((await away.stat()).modified == made) {
        await away.delete();
      } else if (await FileSystemEntity.type(path) ==
          FileSystemEntityType.notFound) {
        await away.rename(path);
      } else {
        // Another took the place meanwhile: the one renamed away is no
        // longer anyone's lock.
        await away.delete();
      }
    } on FileSystemException {
      // Gone or taken meanwhile: nothing of this write's to let go of.
    }
  }

  /// Whether the folder at [path] is still the one made here.
  Future<bool> isOurs() async {
    final there = await Directory(path).stat();
    return there.type == FileSystemEntityType.directory &&
        there.modified == made;
  }

  /// Removes the lock while it is still this one; another's is left.
  Future<void> release() async {
    try {
      if (await isOurs()) await Directory(path).delete();
    } on FileSystemException {
      // Gone already: nothing holds it.
    }
  }
}
