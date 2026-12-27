import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../console/project_history.dart';
import 'folder_watcher.dart';
import 'worktree_facts.dart';
import 'worktree_list.dart';
import 'worktree_watch.dart' show FolderWatch;

Stream<String> _watchFolder(String folder) =>
    FolderWatcher.shared.watchPaths(folder);

/// What the Git block knows of one checkout, as far as git has been asked.
typedef GitFacts = ({
  /// Against the main checkout's branch; null for the main checkout itself,
  /// before git answered, and without git.
  CommitCounts? base,

  /// Against the branch's upstream; null when it has none, before git
  /// answered, and without git.
  CommitCounts? upstream,

  /// The paths `git status` names, in its order; null before git answered
  /// and without git.
  List<StatusEntry>? status,

  /// The branch's last commits, newest first, as many pages of them as were
  /// asked ([GitWatch.moreCommits]); null before git answered and without
  /// git.
  List<GitCommit>? commits,

  /// Whether [commits] are all the branch has: git said fewer than a page.
  bool allCommits,

  /// What the checkout is in the middle of, from its files.
  WorktreeOperation? operation,

  /// How far a rebase has gone, from its files.
  ({int done, int all})? step,

  /// The entries of the repository's stash, one for all its checkouts.
  int stash,

  /// The repository's page on GitHub or GitLab, from the address of its
  /// `origin`; null for a repository kept elsewhere or nowhere.
  RepoPage? page,
});

const GitFacts _nothing = (
  base: null,
  upstream: null,
  status: null,
  commits: null,
  allCommits: false,
  operation: null,
  step: null,
  stash: 0,
  page: null,
);

/// The checkout one folder is in — the console's in the centre — and what
/// git says of it, kept fresh while the Git block is there.
///
/// As [WorktreeWatch] does for all the checkouts of a project, but for one:
/// the branch, the operation, its step and the stash are read from files;
/// git is asked one process at a time. A change under the shared git
/// directory — a ref, this checkout's `HEAD`, the stash — reads the files
/// again and asks the commits, at most once a [settle]; another worktree's
/// own files and git's objects ask nothing. A change in the checkout's
/// folder, or in its index, asks its changes once the folder has been quiet
/// for [quiet], and not sooner than [spacing] after the last time. See
/// `docs/records/2026-11-06-git-block-design.md`.
class GitWatch extends ChangeNotifier {
  GitWatch({
    String? Function()? findGit,
    GitRunner Function(String git)? runner,
    FolderWatch? watch,
    this.settle = const Duration(seconds: 1),
    this.quiet = const Duration(seconds: 2),
    this.spacing = const Duration(seconds: 10),
    this.page = 50,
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

  /// How long the checkout's folder stays quiet before its changes are
  /// asked.
  final Duration quiet;

  /// The least time between two askings of its changes.
  final Duration spacing;

  /// How many of the branch's commits are asked at a time: the first ones
  /// when a ref moves, the next ones by [moreCommits].
  final int page;

  late String? _git = _findGit();
  late GitRunner? _run = _runnerOf(_git);

  GitRunner? _runnerOf(String? git) => git == null ? null : _runner(git);

  String? _folder;
  String? _project;
  Worktree? _checkout;
  Worktree? _main;
  GitFacts _facts = _nothing;

  /// Each folder followed gets a number, and an answer of git for an
  /// earlier one is dropped.
  int _generation = 0;
  final _subscriptions = <String, StreamSubscription<String>>{};
  Timer? _settling;
  Timer? _quieting;
  DateTime? _askedAt;

  final _queue = <_Ask>[];
  bool _asking = false;
  bool _disposed = false;

  /// The folder followed.
  String? get folder => _folder;

  /// The checkout [folder] is in; null when there is no folder, or it is
  /// outside a git repository of its own.
  Worktree? get checkout => _checkout;

  /// The project's main checkout, which [checkout] may be.
  Worktree? get main => _main;

  /// The main checkout while [checkout] is a worktree beside it; null while
  /// the session works in the main checkout itself.
  Worktree? get mainBeside => switch ((_checkout, _main)) {
    (final here?, final main?) when main.path != here.path => main,
    _ => null,
  };

  /// Whether git was found to ask; the files are read without it.
  bool get gitFound => _git != null;

  /// What is known of [checkout] so far.
  GitFacts get facts => _facts;

  /// Asks the next [page] of the branch's commits, unless they are all
  /// there or being asked already. The block asks as its rows near their
  /// end: the owner's word of 2026-11-09, «коммиты … выводи их тоже без
  /// ограничений, но также с ленивой подгрузкой».
  void moreCommits() {
    if (_disposed || _facts.commits == null || _facts.allCommits) return;
    if (_askingMore) return;
    _askingMore = true;
    _enqueue(_Ask.moreCommits);
  }

  /// Whether the next page waits in the queue or is being asked: the queue
  /// lets the one under way go.
  bool _askingMore = false;

  /// Follows the checkout [folder] is in, or nothing for null. Reads its
  /// files now and asks git after; tells the listeners when git answers,
  /// but not now: it is called while the block is built, and the block
  /// reads [checkout] right after.
  void follow(String? folder) {
    if (_disposed || folder == _folder) return;
    _stop();
    _folder = folder;
    if (folder == null) return;
    _project = projectOf(folder);
    _readFiles();
    _watchFolders();
    _enqueueAll(changes: true);
  }

  /// Follows the same folder anew: a repository was made there or taken away,
  /// which nothing says of a folder outside git ([GitPresence]). Git is
  /// looked for again too when there was none.
  void again() {
    final folder = _folder;
    if (_disposed || folder == null) return;
    if (_git == null) {
      _git = _findGit();
      _run = _runnerOf(_git);
    }
    _folder = null;
    follow(folder);
    _notify();
  }

  void _stop() {
    _generation++;
    for (final subscription in _subscriptions.values) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _settling?.cancel();
    _settling = null;
    _quieting?.cancel();
    _quieting = null;
    _askedAt = null;
    _queue.clear();
    _askingMore = false;
    _facts = _nothing;
    _project = null;
    _checkout = null;
    _main = null;
  }

  /// The checkout from the list of the project's, and what its files say.
  void _readFiles() {
    final folder = _folder, project = _project;
    if (folder == null || project == null) return;
    final worktrees = worktreesOf(project);
    Worktree? owner;
    for (final worktree in worktrees ?? const <Worktree>[]) {
      if (worktree.missing || !_inside(folder, worktree.path)) continue;
      if (owner == null || worktree.path.length > owner.path.length) {
        owner = worktree;
      }
    }
    _checkout = owner;
    _main = owner == null ? null : worktrees!.first;
    if (owner == null) {
      _facts = _nothing;
      return;
    }
    _put(
      operation: (operationIn(owner.gitDir),),
      step: (rebaseStepIn(owner.gitDir),),
      stash: stashCountOf(project),
      page: (repoPageOf(project),),
    );
  }

  /// The checkout's folder, and the shared git directory when the folder
  /// does not hold it.
  void _watchFolders() {
    final checkout = _checkout, project = _project;
    if (checkout == null || project == null) return;
    final common = '$project/.git';
    for (final folder in {
      checkout.path,
      if (!_inside(common, checkout.path)) common,
    }) {
      try {
        _subscriptions[folder] = _watch(folder)
            .listen(_changed, onError: (Object _, StackTrace _) {});
      } on FileSystemException {
        // A folder gone between the list and the watch: nothing to say of
        // it, and the next follow reads it again.
      }
    }
  }

  void _changed(String path) {
    final checkout = _checkout, project = _project;
    if (_disposed || checkout == null || project == null) return;
    final common = '$project/.git';
    if (!_inside(path, common)) {
      if (_inside(path, checkout.path)) _changesSoon();
      return;
    }
    // Git's objects come with a ref that moves, and another worktree's own
    // files are its business: every one's, for the main checkout.
    if (_inside(path, '$common/objects')) return;
    if (path.startsWith('$common/worktrees/') &&
        (checkout.isMain || !_inside(path, checkout.gitDir))) {
      return;
    }
    _settling ??= Timer(settle, _settled);
    if (path == '${checkout.gitDir}/index') _changesSoon();
  }

  void _settled() {
    _settling = null;
    if (_disposed || _checkout == null) return;
    _readFiles();
    _enqueueAll(changes: false);
    _notify();
  }

  void _changesSoon() {
    _quieting?.cancel();
    var wait = quiet;
    if (_askedAt case final last?) {
      final allowed = last.add(spacing).difference(clock.now());
      if (allowed > wait) wait = allowed;
    }
    _quieting = Timer(wait, () {
      _quieting = null;
      _enqueue(_Ask.status);
    });
  }

  void _enqueueAll({required bool changes}) {
    _enqueue(_Ask.base);
    _enqueue(_Ask.upstream);
    if (changes) _enqueue(_Ask.status);
    _enqueue(_Ask.commits);
  }

  void _enqueue(_Ask ask) {
    if (_run == null || _checkout == null || _queue.contains(ask)) return;
    _queue.add(ask);
    if (!_asking) unawaited(_drain());
  }

  /// Asks what waits, one run at a time. A folder followed meanwhile
  /// empties the queue and fills it again, and the same loop goes on with
  /// it; [_answer] drops what came for the one before.
  Future<void> _drain() async {
    _asking = true;
    try {
      while (_queue.isNotEmpty && !_disposed) {
        try {
          await _answer(_queue.removeAt(0));
        } on IOException {
          // The folder went away between the list and the run: the next
          // follow says so, and the rest are still to be asked.
        }
      }
    } finally {
      _asking = false;
    }
  }

  Future<void> _answer(_Ask ask) async {
    final run = _run!;
    final checkout = _checkout, main = _main;
    if (checkout == null || main == null) return;
    final generation = _generation;
    final folder = checkout.path;
    switch (ask) {
      case _Ask.base:
        final base = _baseFor(checkout, main);
        if (base == null) return;
        final counts = await commitsAgainst(base, folder: folder, run: run);
        if (generation != _generation) return;
        _put(base: (counts,));
      case _Ask.upstream:
        final counts = await commitsAgainst(
          '@{upstream}',
          folder: folder,
          run: run,
        );
        if (generation != _generation) return;
        _put(upstream: (counts,));
      case _Ask.status:
        _askedAt = clock.now();
        final status = await statusIn(folder: folder, run: run);
        if (generation != _generation) return;
        _put(
          status: (status,),
          operation: (operationIn(checkout.gitDir),),
          step: (rebaseStepIn(checkout.gitDir),),
        );
      case _Ask.commits:
        final first = await recentCommitsIn(
          folder: folder,
          run: run,
          count: page,
        );
        if (generation != _generation) return;
        final (:commits, :all) = _onTop(first, _facts.commits);
        _put(commits: (commits,), allCommits: all);
      case _Ask.moreCommits:
        final known = _facts.commits;
        if (known == null || _facts.allCommits) {
          _askingMore = false;
          return;
        }
        final List<GitCommit>? next;
        try {
          next = await recentCommitsIn(
            folder: folder,
            run: run,
            count: page,
            skip: known.length,
          );
        } finally {
          if (generation == _generation) _askingMore = false;
        }
        if (generation != _generation || next == null) return;
        // Read again: the first page may have come in between.
        final now = _facts.commits ?? known;
        // A commit made meanwhile moves the rest down by one, and the page
        // starts with one already known.
        final seen = {for (final commit in now) commit.hash};
        _put(
          commits: (
            [
              ...now,
              for (final commit in next)
                if (!seen.contains(commit.hash)) commit,
            ],
          ),
          allCommits: next.length < page,
        );
    }
    _notify();
  }

  /// What a worktree's commits are counted against: the main checkout's
  /// branch, or its commit when detached. Nothing for the main checkout,
  /// which has only its upstream.
  static String? _baseFor(Worktree checkout, Worktree main) {
    if (checkout.isMain) return null;
    if (main.branch case final branch?) return 'refs/heads/$branch';
    return main.commit;
  }

  /// The [first] page git said now over the pages read before it, [known]:
  /// those under the page's last commit stay, as a ref that moved on keeps
  /// its history. A page that ends on none of them — a branch rewritten, or
  /// more new commits than a page — starts the reading again.
  ({List<GitCommit>? commits, bool all}) _onTop(
    List<GitCommit>? first,
    List<GitCommit>? known,
  ) {
    if (first == null) return (commits: null, all: false);
    final whole = first.length < page;
    if (whole || known == null || first.isEmpty) {
      return (commits: first, all: whole);
    }
    final last = first.last.hash;
    final at = known.indexWhere((commit) => commit.hash == last);
    if (at < 0) return (commits: first, all: false);
    return (commits: [...first, ...known.skip(at + 1)], all: _facts.allCommits);
  }

  /// A one-element record stands for «set this, null included».
  void _put({
    (CommitCounts?,)? base,
    (CommitCounts?,)? upstream,
    (List<StatusEntry>?,)? status,
    (List<GitCommit>?,)? commits,
    bool? allCommits,
    (WorktreeOperation?,)? operation,
    (({int done, int all})?,)? step,
    int? stash,
    (RepoPage?,)? page,
  }) {
    final known = _facts;
    _facts = (
      base: base == null ? known.base : base.$1,
      upstream: upstream == null ? known.upstream : upstream.$1,
      status: status == null ? known.status : status.$1,
      commits: commits == null ? known.commits : commits.$1,
      allCommits: allCommits ?? known.allCommits,
      operation: operation == null ? known.operation : operation.$1,
      step: step == null ? known.step : step.$1,
      stash: stash ?? known.stash,
      page: page == null ? known.page : page.$1,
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

enum _Ask { base, upstream, status, commits, moreCommits }
