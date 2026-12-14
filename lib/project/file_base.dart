import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../console/project_files.dart';
import '../todo/todo_text.dart';
import 'folder_watcher.dart';
import 'worktree_facts.dart';
import 'worktree_watch.dart' show FolderWatch;

/// What git said: its exit code and the bytes it printed.
typedef GitBytes = ({int code, List<int> out});

/// Runs git with [arguments] in [folder] and keeps what it printed as
/// bytes: [gitBytesRunner] in the window, a double in the tests.
typedef GitBytesRunner = Future<GitBytes> Function(
  List<String> arguments, {
  required String folder,
});

/// The window's runner of [git] for [FileBases]: as [gitRunner], without
/// optional locks and in the C locale, but what git prints is kept as bytes,
/// a file's text being read in them.
GitBytesRunner gitBytesRunner(String git) =>
    (arguments, {required folder}) async {
      final result = await Process.run(
        git,
        ['--no-optional-locks', ...arguments],
        workingDirectory: folder,
        environment: const {'GIT_OPTIONAL_LOCKS': '0', 'LC_ALL': 'C'},
        stdoutEncoding: null,
      );
      return (code: result.exitCode, out: result.stdout as List<int>);
    };

Stream<String> _watchFolder(String folder) =>
    FolderWatcher.shared.watchPaths(folder);

/// A file's text in its checkout's last commit, as git would put it in the
/// checkout ([FileBases]): [text], or null when the file has none to be
/// told against — outside git, ignored by it, not UTF-8 there, or git not
/// on this Mac. A file the commit has not, and git does not ignore, has an
/// empty one: it is new, all added.
final class FileBase {
  const FileBase(this.text);

  /// No base: the file is not told against one.
  static const none = FileBase(null);

  final String? text;

  @override
  bool operator ==(Object other) => other is FileBase && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

/// The bases of the files the window's tabs show ([FileBase]), read from
/// git and read again when the checkout's `HEAD` moves: a commit, a
/// checkout of another branch, a reset, a rebase. One for the window.
///
/// A file's checkout is the nearest folder up with a `.git` in it
/// ([checkoutOf]). Its text there is `git cat-file --filters HEAD:<path>`,
/// as git would write it in the checkout — its line ends by
/// `.gitattributes`, its smudge filters run: without them a file of
/// `eol=crlf` or of LFS would be all changed — and read as the tab reads
/// the file ([readTodoBytes]): a mark first gone, a file all in `\r\n`
/// read with `\n` (the review of task 27's design, finding 2). A path the
/// commit has not is asked of `git check-ignore`: ignored, it has no base;
/// else of the index, whether git took it for a file renamed, whose base is
/// then the commit's text at the path it had (the owner on 2026-12-14:
/// «Сравнивать с прежним путём в коммите»); else it is new.
///
/// Git is asked one process at a time, away from the frame. The shared git
/// directory of a checkout and its own are watched while a file of it is
/// [keep]: `HEAD`, `packed-refs` and `refs/` read every base of the
/// checkout again, at most once a [settle]; its index reads again those
/// the commit had not, as a file renamed is told by the index. The file's
/// own changes are its tab's; they read no base again.
class FileBases extends ChangeNotifier {
  FileBases({
    String? Function()? findGit,
    GitBytesRunner Function(String git)? runner,
    FolderWatch? watch,
    bool Function(String path)? exists,
    this.settle = const Duration(seconds: 1),
  }) : _findGit = findGit ?? _findGitOnThisMac,
       _runner = runner ?? gitBytesRunner,
       _watch = watch ?? _watchFolder,
       _exists = exists ?? _existsOnDisk;

  static String? _findGitOnThisMac() => findGit();

  static bool _existsOnDisk(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  final String? Function() _findGit;
  final GitBytesRunner Function(String git) _runner;
  final FolderWatch _watch;
  final bool Function(String path) _exists;

  /// How long changes of a checkout's git directory are gathered into one
  /// reading of its bases.
  final Duration settle;

  late final String? _git = _findGit();
  late final GitBytesRunner? _run = switch (_git) {
    final git? => _runner(git),
    null => null,
  };

  /// The bases known, by path; a path asked for and not yet answered is
  /// not here.
  final _bases = <String, FileBase>{};

  /// Of the paths in [_bases], those whose commit had them not: new, or
  /// renamed.
  final _unborn = <String>{};

  /// The paths [keep] last named.
  var _kept = <String>{};

  /// The checkout of each path kept, null outside git.
  final _checkouts = <String, String?>{};

  /// The git directories of each checkout of a path kept, once git told
  /// them, and the watches on them.
  final _gitDirs = <String, ({String own, String common})>{};
  final _subscriptions = <String, List<StreamSubscription<String>>>{};
  final _settling = <String, Timer>{};

  /// What [_settled] reads again of a checkout: all its bases, or only
  /// those the commit had not.
  final _readAll = <String>{};

  final _queue = <String>[];
  var _asking = false;
  var _disposed = false;

  /// The base of [path] as far as git has told it; null before it has,
  /// and then it is asked, unless it is being asked already. Listeners
  /// are told when it answers. The path is kept ([keep]) till the next
  /// [keep] names others.
  FileBase? of(String path) {
    final known = _bases[path];
    if (known != null) return known;
    if (_disposed) return null;
    if (_run == null) return FileBase.none;
    _kept = {..._kept, path};
    _enqueue(path);
    return null;
  }

  /// The paths whose bases are wanted: the files the tabs show. The bases
  /// of others are let go, and the watches of checkouts none of them is
  /// in stop.
  void keep(Iterable<String> paths) {
    if (_disposed) return;
    final kept = paths.toSet();
    if (setEquals(kept, _kept)) return;
    _kept = kept;
    _bases.removeWhere((path, _) => !kept.contains(path));
    _unborn.removeWhere((path) => !kept.contains(path));
    _checkouts.removeWhere((path, _) => !kept.contains(path));
    _queue.removeWhere((path) => !kept.contains(path));
    final checkouts = {for (final path in kept) ?_checkouts[path]};
    for (final checkout in _subscriptions.keys.toList()) {
      if (checkouts.contains(checkout)) continue;
      for (final subscription in _subscriptions.remove(checkout)!) {
        unawaited(subscription.cancel());
      }
      _gitDirs.remove(checkout);
      _settling.remove(checkout)?.cancel();
      _readAll.remove(checkout);
    }
  }

  void _enqueue(String path) {
    if (_queue.contains(path)) return;
    _queue.add(path);
    if (!_asking) unawaited(_drain());
  }

  Future<void> _drain() async {
    _asking = true;
    try {
      while (_queue.isNotEmpty && !_disposed) {
        final path = _queue.removeAt(0);
        FileBase base;
        try {
          base = await _ask(path);
        } on IOException {
          base = FileBase.none;
        }
        if (_disposed) return;
        // Let go while it was asked: what came is no one's.
        if (!_kept.contains(path)) continue;
        if (_bases[path] == base) continue;
        _bases[path] = base;
        notifyListeners();
      }
    } finally {
      _asking = false;
    }
  }

  /// Asks git for [path]'s base: a link's is its target's, as its tab
  /// reads the target (`TodoDocument`), not the link's own words (the
  /// review of task 27's code, finding 8).
  Future<FileBase> _ask(String link) async {
    final run = _run!;
    final String path;
    try {
      path = FileSystemEntity.isLinkSync(link)
          ? File(link).resolveSymbolicLinksSync()
          : link;
    } on FileSystemException {
      return FileBase.none;
    }
    final slash = path.lastIndexOf('/');
    if (slash <= 0) return FileBase.none;
    final checkout = _checkouts.putIfAbsent(
      link,
      () => checkoutOf(path.substring(0, slash), exists: _exists),
    );
    if (checkout == null) return FileBase.none;
    if (!_gitDirs.containsKey(checkout)) await _watchCheckout(checkout, run);
    final inside = path.substring(checkout.length + 1);
    _unborn.remove(link);
    final committed = await _committed(run, checkout, inside);
    if (committed != null) return committed;
    final ignored = await run([
      'check-ignore',
      '-q',
      '--',
      inside,
    ], folder: checkout);
    if (ignored.code != 1) return FileBase.none;
    _unborn.add(link);
    final from = await _renamedFrom(run, checkout, inside);
    if (from != null) {
      return await _committed(run, checkout, from) ?? const FileBase('');
    }
    return const FileBase('');
  }

  /// [inside]'s text in the checkout's commit, null when the commit has it
  /// not.
  Future<FileBase?> _committed(
    GitBytesRunner run,
    String checkout,
    String inside,
  ) async {
    final said = await run([
      'cat-file',
      '--filters',
      'HEAD:$inside',
    ], folder: checkout);
    if (said.code != 0) return null;
    return switch (readTodoBytes(said.out)) {
      final read? => FileBase(read.text),
      null => FileBase.none,
    };
  }

  /// The path the index says [inside] was renamed from, against the
  /// commit; null when it says no rename to it.
  Future<String?> _renamedFrom(
    GitBytesRunner run,
    String checkout,
    String inside,
  ) async {
    final said = await run([
      'diff',
      '--cached',
      '-M',
      '--name-status',
      '-z',
      'HEAD',
    ], folder: checkout);
    if (said.code != 0) return null;
    return renamedFromIn(utf8.decode(said.out, allowMalformed: true), inside);
  }

  /// Asks git where the checkout's own git directory and the shared one
  /// are, and watches them.
  Future<void> _watchCheckout(String checkout, GitBytesRunner run) async {
    final said = await run([
      'rev-parse',
      '--path-format=absolute',
      '--git-dir',
      '--git-common-dir',
    ], folder: checkout);
    if (_disposed || _gitDirs.containsKey(checkout)) return;
    final lines = utf8
        .decode(said.out, allowMalformed: true)
        .trim()
        .split('\n');
    if (said.code != 0 || lines.length != 2) return;
    final dirs = (own: lines[0], common: lines[1]);
    _gitDirs[checkout] = dirs;
    final subscriptions = _subscriptions[checkout] = [];
    for (final folder in {dirs.own, dirs.common}) {
      try {
        subscriptions.add(
          _watch(folder).listen(
            (path) => _changed(checkout, dirs, path),
            onError: (Object _, StackTrace _) {},
          ),
        );
      } on FileSystemException {
        // Gone between the answer and the watch: its bases stay as read.
      }
    }
  }

  void _changed(
    String checkout,
    ({String own, String common}) dirs,
    String path,
  ) {
    if (_disposed) return;
    final moved =
        path == '${dirs.own}/HEAD' ||
        path == '${dirs.common}/packed-refs' ||
        path.startsWith('${dirs.common}/refs/');
    final indexed = path == '${dirs.own}/index';
    if (!moved && !indexed) return;
    if (moved) _readAll.add(checkout);
    _settling[checkout] ??= Timer(settle, () => _settled(checkout));
  }

  void _settled(String checkout) {
    _settling.remove(checkout);
    if (_disposed) return;
    final all = _readAll.remove(checkout);
    for (final path in _kept) {
      if (_checkouts[path] != checkout) continue;
      if (!all && !_unborn.contains(path)) continue;
      _enqueue(path);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final subscriptions in _subscriptions.values) {
      for (final subscription in subscriptions) {
        unawaited(subscription.cancel());
      }
    }
    _subscriptions.clear();
    for (final timer in _settling.values) {
      timer.cancel();
    }
    _settling.clear();
    _queue.clear();
    super.dispose();
  }
}

/// The path `git diff --name-status -z` ([said]) says [path] was renamed
/// from, or null when it names no rename to it: `R<score>`, the old path
/// and the new one, each ended by a nought.
@visibleForTesting
String? renamedFromIn(String said, String path) {
  final parts = said.split('\u0000');
  var i = 0;
  while (i < parts.length) {
    final status = parts[i];
    if (status.isEmpty) break;
    if (status.startsWith('R') || status.startsWith('C')) {
      if (i + 2 >= parts.length) break;
      if (status.startsWith('R') && parts[i + 2] == path) return parts[i + 1];
      i += 3;
    } else {
      i += 2;
    }
  }
  return null;
}
