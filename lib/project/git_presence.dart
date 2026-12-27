import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../shared/path_names.dart';
import 'folder_watcher.dart';

/// Whether [folder] is a git directory, as git itself judges one: a `.git`
/// git has not finished, as an `init` that failed halfway leaves, is none.
bool _isGitDirectory(String folder) =>
    File('$folder/HEAD').existsSync() &&
    Directory('$folder/objects').existsSync() &&
    Directory('$folder/refs').existsSync();

/// The folder on the way up from [folder], itself first, that has the git
/// directory git would use there: with a `.git` in it, a directory or a
/// worktree's or a submodule's file, or a bare repository itself. Null
/// outside git. Read from files, without running git, as `projectOf` is.
String? gitHolderOf(String folder) {
  var directory = folder;
  while (true) {
    final dot = '$directory/.git';
    if (_isGitDirectory(dot) ||
        File(dot).existsSync() ||
        _isGitDirectory(directory)) {
      return directory;
    }
    final parent = Directory(directory).parent.path;
    if (parent == directory) return null;
    directory = parent;
  }
}

/// The changes right in a folder, as [FolderWatcher.watch] tells them; a
/// controller in the tests.
typedef FolderEvents = Stream<FolderEvent> Function(String folder);

Stream<FolderEvent> _watchFolder(String folder) =>
    FolderWatcher.shared.watch(folder);

/// Whether the centre's project or the folder its session works in is in a
/// git repository (task 593): with neither, the Git tab holds no blocks.
/// Hears a repository made there or taken away, by the button of the tab or
/// by an agent's `git init`.
class GitPresence extends ChangeNotifier {
  GitPresence({
    FolderEvents? watch,
    this.settle = const Duration(milliseconds: 300),
    String? home,
  }) : _watch = watch ?? _watchFolder,
       _home = home ?? Platform.environment['HOME'];

  final FolderEvents _watch;
  final String? _home;

  /// How long changes are gathered into one reading.
  final Duration settle;

  /// The folders followed, each with what [gitHolderOf] said last.
  Map<String, String?> _holders = const {};
  final _subscriptions = <String, StreamSubscription<FolderEvent>>{};
  Timer? _settling;
  bool _disposed = false;

  /// Whether one of the folders followed is in a repository.
  bool get found => _holders.values.any((holder) => holder != null);

  /// Follows [folders]. Reads them now and tells nobody: it is called while
  /// the layout is told its place, which asks [found] right after.
  void follow(Set<String> folders) {
    if (_disposed || setEquals(folders, _holders.keys.toSet())) return;
    _read(folders);
  }

  /// Reads the folders again now, and tells the listeners when a repository
  /// has come or gone.
  void again() {
    if (_disposed) return;
    final before = _holders;
    _read(before.keys.toSet());
    if (!mapEquals(before, _holders)) notifyListeners();
  }

  void _read(Set<String> folders) {
    _settling?.cancel();
    _settling = null;
    _holders = {for (final folder in folders) folder: gitHolderOf(folder)};
    // The folder a `.git` may come to or go from, and one not finished yet.
    final wanted = {
      for (final MapEntry(key: folder, value: holder) in _holders.entries) ...{
        holder ?? folder,
        if (holder == null && Directory('$folder/.git').existsSync())
          '$folder/.git',
      },
    }..removeWhere((folder) => folder == '/' || folder == _home);
    for (final folder in _subscriptions.keys.toList()) {
      if (!wanted.contains(folder)) {
        unawaited(_subscriptions.remove(folder)!.cancel());
      }
    }
    for (final folder in wanted) {
      if (_subscriptions.containsKey(folder)) continue;
      _subscriptions[folder] = _watch(folder).listen(
        (event) => _heard(folder, event),
        onError: (Object _, StackTrace _) {},
        // The folder went: the next reading watches it again.
        onDone: () => _subscriptions.remove(folder),
      );
    }
  }

  void _heard(String folder, FolderEvent event) {
    if (pathBaseName(folder) != '.git' &&
        pathBaseName(event.path) != '.git' &&
        pathBaseName(event.destination ?? '') != '.git') {
      return;
    }
    _settling ??= Timer(settle, again);
  }

  @override
  void dispose() {
    _disposed = true;
    _settling?.cancel();
    for (final subscription in _subscriptions.values) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    super.dispose();
  }
}
