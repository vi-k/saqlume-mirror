import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'folder_watcher.dart';
import 'worktree_facts.dart';
import 'worktree_list.dart';

/// The paths that change in a folder and under it. [FolderWatcher] in the
/// window, a controller in the tests.
typedef FolderWatch = Stream<String> Function(String folder);

Stream<String> _watchFolder(String folder) =>
    FolderWatcher.shared.watchPaths(folder);

/// What git said of one checkout, as far as it has been asked.
typedef WorktreeFacts = ({
  /// Against the main checkout's branch, or for the main checkout its
  /// upstream; null before git answered, without git, or when it refused —
  /// a main checkout with no upstream.
  CommitCounts? commits,

  /// Null before git answered and without git.
  WorktreeChanges? changes,

  /// Asked only for the card ([WorktreeWatch.ask]).
  LastCommit? last,

  /// What the checkout is in the middle of, from its files.
  WorktreeOperation? operation,
});

/// The checkouts of the project whose console the centre shows, and what
/// git says of each, kept fresh while the block that shows them is there.
///
/// The list is read from files at once ([worktreesOf]); git is asked one
/// process at a time, never two together. A change under the shared git
/// directory — a ref, a head, a worktree come or gone — reads the list
/// again and asks every checkout its commits, at most once a [settle]. A
/// change in a checkout's folder asks its changes once the folder has been
/// quiet for [quiet], and not sooner than [spacing] after the last time:
/// a build writing into `build/` costs one `git status` a [spacing], and a
/// checkout nobody touches costs nothing. See
/// `docs/records/2026-11-05-worktrees-block-design.md`.
class WorktreeWatch extends ChangeNotifier {
  WorktreeWatch({
    String? Function()? findGit,
    GitRunner Function(String git)? runner,
    FolderWatch? watch,
    this.settle = const Duration(seconds: 1),
    this.quiet = const Duration(seconds: 2),
    this.spacing = const Duration(seconds: 10),
  }) : _findGit = findGit ?? _findGitOnThisMac,
       _runner = runner ?? gitRunner,
       _watch = watch ?? _watchFolder;

  static String? _findGitOnThisMac() => findGit();

  final String? Function() _findGit;
  final GitRunner Function(String git) _runner;
  final FolderWatch _watch;

  /// How long changes of the shared git directory are gathered into one
  /// reading.
  final Duration settle;

  /// How long a checkout's folder stays quiet before its changes are asked.
  final Duration quiet;

  /// The least time between two askings of one checkout's changes.
  final Duration spacing;

  /// Found once, on the first project: git does not come and go while the
  /// window is open often enough to look for it every time.
  late String? _git = _findGit();
  late GitRunner? _run = _runnerOf(_git);

  GitRunner? _runnerOf(String? git) => git == null ? null : _runner(git);

  String? _project;
  List<Worktree>? _worktrees;
  final _facts = <String, WorktreeFacts>{};

  /// Each project followed gets a number, and an answer of git for an
  /// earlier one is dropped.
  int _generation = 0;
  final _subscriptions = <String, StreamSubscription<String>>{};
  Timer? _settling;
  final _quieting = <String, Timer>{};
  final _askedAt = <String, DateTime>{};

  /// What is waiting to be asked of git, in order, each once.
  final _queue = <_Ask>[];
  bool _asking = false;
  bool _disposed = false;

  /// The project followed: the main checkout of the console's folder.
  String? get project => _project;

  /// Its checkouts, main first; null when there is no project or it is not
  /// a git repository of its own.
  List<Worktree>? get worktrees => _worktrees;

  /// Whether git was found to ask; the list stands without it.
  bool get gitFound => _git != null;

  /// What git has said of the checkout at [path] so far.
  WorktreeFacts factsOf(String path) =>
      _facts[path] ??
      (commits: null, changes: null, last: null, operation: null);

  /// Follows [project], or nothing for null. Reads its list now and asks
  /// git about it after; tells the listeners when git answers, but not now:
  /// it is called while the block is built, and the block reads [worktrees]
  /// right after.
  void follow(String? project) {
    if (_disposed || project == _project) return;
    _stop();
    _project = project;
    if (project == null) return;
    _readList();
    _watchFolders();
    _askAll(changes: true);
  }

  /// Follows the same project anew: a repository was made there or taken away,
  /// which nothing says of a folder outside git ([GitPresence]). Git is
  /// looked for again too when there was none.
  void again() {
    final project = _project;
    if (_disposed || project == null) return;
    if (_git == null) {
      _git = _findGit();
      _run = _runnerOf(_git);
    }
    _project = null;
    follow(project);
    _notify();
  }

  /// Asks git about the checkout at [path] now, its last commit too: its
  /// card has just opened.
  void ask(String path) {
    if (_disposed || _worktrees?.any((each) => each.path == path) != true) {
      return;
    }
    _enqueue(_Ask(path, _AskKind.changes));
    _enqueue(_Ask(path, _AskKind.last));
  }

  /// Removes the checkout at [path] with its branch ([removeWorktree]), and
  /// reads the list again at once rather than at the folder's next event.
  /// Null when there is no git or no such checkout, or it is the main one.
  Future<WorktreeRemoval?> remove(String path) async {
    final run = _run;
    final project = _project;
    final worktrees = _worktrees;
    if (_disposed || run == null || project == null || worktrees == null) {
      return null;
    }
    final worktree = worktrees.where((each) => each.path == path).firstOrNull;
    if (worktree == null || worktree.isMain) return null;
    final base = _baseFor(worktree, worktrees.first);
    if (base == null) return null;
    final removal = await removeWorktree(
      path,
      branch: worktree.branch,
      base: base,
      project: project,
      run: run,
    );
    if (!_disposed && _project == project) {
      _settling?.cancel();
      _settled();
    }
    return removal;
  }

  /// Forgets the checkout at [path] whose folder is gone ([forgetWorktree]),
  /// and reads the list again at once. Null when there is no git or no such
  /// checkout, or its folder is there.
  Future<WorktreeRemoval?> forget(String path) async {
    final run = _run;
    final project = _project;
    final worktrees = _worktrees;
    if (_disposed || run == null || project == null || worktrees == null) {
      return null;
    }
    final worktree = worktrees.where((each) => each.path == path).firstOrNull;
    if (worktree == null || worktree.isMain || !worktree.missing) return null;
    final forgotten = await forgetWorktree(path, project: project, run: run);
    if (!_disposed && _project == project) {
      _settling?.cancel();
      _settled();
    }
    return forgotten;
  }

  void _stop() {
    _generation++;
    for (final subscription in _subscriptions.values) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _settling?.cancel();
    _settling = null;
    for (final timer in _quieting.values) {
      timer.cancel();
    }
    _quieting.clear();
    _askedAt.clear();
    _queue.clear();
    _facts.clear();
    _worktrees = null;
  }

  void _readList() {
    final project = _project;
    if (project == null) return;
    final read = worktreesOf(project);
    _worktrees = read;
    final paths = {
      for (final worktree in read ?? const <Worktree>[]) worktree.path,
    };
    _facts.removeWhere((path, _) => !paths.contains(path));
    for (final worktree in read ?? const <Worktree>[]) {
      final known = factsOf(worktree.path);
      _facts[worktree.path] = (
        commits: known.commits,
        changes: known.changes,
        last: known.last,
        operation: worktree.missing ? null : operationIn(worktree.gitDir),
      );
    }
  }

  /// The project's folder, which holds its git directory and the worktrees
  /// made under it, and each worktree's that lies outside it.
  void _watchFolders() {
    final project = _project;
    final worktrees = _worktrees;
    if (project == null || worktrees == null) return;
    final wanted = {
      project,
      for (final worktree in worktrees)
        if (!worktree.missing && !_inside(worktree.path, project))
          worktree.path,
    };
    for (final folder in _subscriptions.keys.toList()) {
      if (!wanted.contains(folder)) {
        unawaited(_subscriptions.remove(folder)!.cancel());
      }
    }
    for (final folder in wanted) {
      if (_subscriptions.containsKey(folder)) continue;
      try {
        _subscriptions[folder] = _watch(folder)
            .listen(_changed, onError: (Object _, StackTrace _) {});
      } on FileSystemException {
        // A folder gone between the list and the watch: the next reading
        // of the list says so.
      }
    }
  }

  void _changed(String path) {
    final project = _project;
    final worktrees = _worktrees;
    if (_disposed || project == null || worktrees == null) return;
    final common = '$project/.git';
    if (_inside(path, common)) {
      _settling ??= Timer(settle, _settled);
      // A checkout's index lives in the shared directory: a commit or an
      // add there is a change of that checkout's.
      if (path == '$common/index') {
        _changesSoon(project);
      } else if (path.startsWith('$common/worktrees/')) {
        final id = path.substring('$common/worktrees/'.length).split('/').first;
        for (final worktree in worktrees) {
          if (worktree.id == id) _changesSoon(worktree.path);
        }
      }
      return;
    }
    Worktree? owner;
    for (final worktree in worktrees) {
      if (_inside(path, worktree.path) &&
          (owner == null || worktree.path.length > owner.path.length)) {
        owner = worktree;
      }
    }
    if (owner != null) _changesSoon(owner.path);
  }

  void _settled() {
    _settling = null;
    if (_disposed || _project == null) return;
    final before = _worktrees;
    _readList();
    _watchFolders();
    final known = {for (final worktree in before ?? const []) worktree.path};
    for (final worktree in _worktrees ?? const <Worktree>[]) {
      if (!known.contains(worktree.path)) {
        _enqueue(_Ask(worktree.path, _AskKind.changes));
      }
    }
    _askAll(changes: false);
    _notify();
  }

  void _changesSoon(String path) {
    _quieting[path]?.cancel();
    final last = _askedAt[path];
    var wait = quiet;
    if (last != null) {
      final allowed = last.add(spacing).difference(clock.now());
      if (allowed > wait) wait = allowed;
    }
    _quieting[path] = Timer(wait, () {
      _quieting.remove(path);
      _enqueue(_Ask(path, _AskKind.changes));
    });
  }

  void _askAll({required bool changes}) {
    for (final worktree in _worktrees ?? const <Worktree>[]) {
      _enqueue(_Ask(worktree.path, _AskKind.commits));
      if (changes) _enqueue(_Ask(worktree.path, _AskKind.changes));
    }
  }

  void _enqueue(_Ask ask) {
    if (_run == null || _queue.contains(ask)) return;
    _queue.add(ask);
    if (!_asking) unawaited(_drain());
  }

  /// Asks what waits, one run at a time. A project followed meanwhile
  /// empties the queue and fills it again, and the same loop goes on with
  /// it; [_answer] drops what came for the one before.
  Future<void> _drain() async {
    _asking = true;
    try {
      while (_queue.isNotEmpty && !_disposed) {
        try {
          await _answer(_queue.removeAt(0));
        } on IOException {
          // A checkout whose folder went away between the list and the
          // run: the next reading of the list says so, and the rest are
          // still to be asked.
        }
      }
    } finally {
      _asking = false;
    }
  }

  Future<void> _answer(_Ask ask) async {
    final run = _run!;
    final worktrees = _worktrees;
    if (worktrees == null) return;
    final worktree = worktrees
        .where((each) => each.path == ask.path)
        .firstOrNull;
    if (worktree == null || worktree.missing) return;
    final generation = _generation;
    switch (ask.kind) {
      case _AskKind.commits:
        final base = _baseFor(worktree, worktrees.first);
        if (base == null) return;
        final commits = await commitsAgainst(
          base,
          folder: worktree.path,
          run: run,
        );
        if (generation != _generation) return;
        _put(worktree.path, commits: (commits,));
      case _AskKind.changes:
        _askedAt[worktree.path] = clock.now();
        final changes = await changesIn(folder: worktree.path, run: run);
        if (generation != _generation) return;
        _put(
          worktree.path,
          changes: (changes,),
          operation: (operationIn(worktree.gitDir),),
        );
      case _AskKind.last:
        final last = await lastCommitIn(folder: worktree.path, run: run);
        if (generation != _generation) return;
        _put(worktree.path, last: (last,));
    }
    _notify();
  }

  /// What [worktree]'s commits are counted against: the main checkout's
  /// branch, or its commit when detached; the upstream for the main
  /// checkout itself.
  static String? _baseFor(Worktree worktree, Worktree main) {
    if (worktree.isMain) return '@{upstream}';
    if (main.branch case final branch?) return 'refs/heads/$branch';
    return main.commit;
  }

  /// A one-element record stands for «set this, null included».
  void _put(
    String path, {
    (CommitCounts?,)? commits,
    (WorktreeChanges?,)? changes,
    (LastCommit?,)? last,
    (WorktreeOperation?,)? operation,
  }) {
    final known = factsOf(path);
    _facts[path] = (
      commits: commits == null ? known.commits : commits.$1,
      changes: changes == null ? known.changes : changes.$1,
      last: last == null ? known.last : last.$1,
      operation: operation == null ? known.operation : operation.$1,
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stop();
    super.dispose();
  }
}

bool _inside(String path, String folder) =>
    path == folder || path.startsWith('$folder/');

enum _AskKind { commits, changes, last }

@immutable
final class _Ask {
  const _Ask(this.path, this.kind);

  final String path;
  final _AskKind kind;

  @override
  bool operator ==(Object other) =>
      other is _Ask && other.path == path && other.kind == kind;

  @override
  int get hashCode => Object.hash(path, kind);
}
