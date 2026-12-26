import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// One checkout of a repository, as `git worktree list` names it: the main
/// checkout, or a worktree added to it, wherever its folder is.
///
/// Read from the files git leaves rather than from git, as `projectOf` and
/// `gitBranchOf` in `lib/console/project_history.dart` are: the list stands
/// on a Mac with no git at all. See
/// `docs/records/2026-11-05-worktrees-block-design.md`.
@immutable
final class Worktree {
  const Worktree({
    required this.path,
    required this.gitDir,
    this.id,
    this.branch,
    this.commit,
    this.locked,
    this.missing = false,
    this.touched,
  });

  /// The checkout's folder.
  final String path;

  /// The checkout's own git directory: the main checkout's `.git`, or
  /// `.git/worktrees/<id>` of a worktree. Its `HEAD`, its index and what it
  /// is in the middle of ([operationIn]) are there.
  final String gitDir;

  /// The worktree's name under `.git/worktrees`; null for the main checkout.
  final String? id;

  /// The branch the checkout stands on, without `refs/heads/`; null for a
  /// detached head.
  final String? branch;

  /// The commit a detached head stands on, all forty digits; null on a
  /// branch.
  final String? commit;

  /// Why the worktree is locked, empty for a lock with no reason; null when
  /// it is not locked.
  final String? locked;

  /// Whether the folder git names for it is gone: what `git worktree list`
  /// calls prunable.
  final bool missing;

  /// When git last moved in the checkout: the newest of its `HEAD`, index
  /// and reflog in [gitDir], which `worktree add`, a commit, a checkout and
  /// a rebase write. Null when none of them can be read.
  ///
  /// A worktree just added, or one a session has just committed in, looks
  /// merged and clean as one long done with does; this tells them apart.
  final DateTime? touched;

  bool get isMain => id == null;

  @override
  bool operator ==(Object other) =>
      other is Worktree &&
      other.path == path &&
      other.gitDir == gitDir &&
      other.id == id &&
      other.branch == branch &&
      other.commit == commit &&
      other.locked == locked &&
      other.missing == missing &&
      other.touched == touched;

  @override
  int get hashCode =>
      Object.hash(path, gitDir, id, branch, commit, locked, missing, touched);

  @override
  String toString() =>
      'Worktree($path, ${branch ?? commit}'
      '${locked == null ? '' : ', locked'}${missing ? ', missing' : ''})';
}

/// The checkouts of the repository whose main checkout is [project], in the
/// order `git worktree list` gives them: the main checkout first, then the
/// worktrees by name. Null when [project] has no `.git` directory of its own
/// — outside git, a submodule, a checkout with its git directory elsewhere.
///
/// A worktree entry with no readable `gitdir` is left out: there is no
/// folder to show it by.
List<Worktree>? worktreesOf(String project) {
  final common = '$project/.git';
  if (!Directory(common).existsSync()) return null;
  final head = _head(common);
  final list = [
    Worktree(
      path: project,
      gitDir: common,
      branch: head.branch,
      commit: head.commit,
      touched: _touched(common),
    ),
  ];
  final List<Directory> entries;
  try {
    entries = Directory('$common/worktrees')
        .listSync()
        .whereType<Directory>()
        .toList();
  } on FileSystemException {
    return list;
  }
  final ids = [
    for (final entry in entries)
      entry.uri.pathSegments.lastWhere((part) => part.isNotEmpty),
  ]..sort();
  for (final id in ids) {
    final admin = '$common/worktrees/$id';
    final String gitdir;
    try {
      gitdir = File('$admin/gitdir').readAsStringSync().trim();
    } on FileSystemException {
      continue;
    }
    if (gitdir.isEmpty) continue;
    final dot = _absolute(gitdir, admin);
    final path = dot.endsWith('/.git')
        ? dot.substring(0, dot.length - '/.git'.length)
        : Directory(dot).parent.path;
    final head = _head(admin);
    String? locked;
    try {
      locked = File('$admin/locked').readAsStringSync().trim();
    } on FileSystemException {
      locked = null;
    }
    list.add(
      Worktree(
        path: path,
        gitDir: admin,
        id: id,
        branch: head.branch,
        commit: head.commit,
        locked: locked,
        missing:
            FileSystemEntity.typeSync(dot, followLinks: false) ==
            FileSystemEntityType.notFound,
        touched: _touched(admin),
      ),
    );
  }
  return list;
}

/// The newest change of the files in [gitDir] that git writes as it moves.
DateTime? _touched(String gitDir) {
  DateTime? newest;
  for (final name in const ['HEAD', 'index', 'logs/HEAD']) {
    final DateTime changed;
    try {
      changed = File('$gitDir/$name').lastModifiedSync();
    } on FileSystemException {
      continue;
    }
    if (newest == null || changed.isAfter(newest)) newest = changed;
  }
  return newest;
}

/// What a checkout is in the middle of.
enum WorktreeOperation { rebase, merge, cherryPick, revert, bisect }

/// What the checkout of [gitDir] is in the middle of, from the files git
/// leaves there while it is; null when nothing.
WorktreeOperation? operationIn(String gitDir) {
  bool there(String name) =>
      FileSystemEntity.typeSync('$gitDir/$name') !=
      FileSystemEntityType.notFound;
  if (there('rebase-merge') || there('rebase-apply')) {
    return WorktreeOperation.rebase;
  }
  if (there('MERGE_HEAD')) return WorktreeOperation.merge;
  if (there('CHERRY_PICK_HEAD')) return WorktreeOperation.cherryPick;
  if (there('REVERT_HEAD')) return WorktreeOperation.revert;
  if (there('BISECT_LOG')) return WorktreeOperation.bisect;
  return null;
}

/// How far a rebase in [gitDir] has gone: the commit it stands at, of all
/// it replays, from the numbers git writes as it goes — `msgnum` and `end`
/// in `rebase-merge`, `next` and `last` in `rebase-apply`. Null without a
/// rebase, and while the numbers are not written or do not read.
({int done, int all})? rebaseStepIn(String gitDir) {
  int? number(String name) {
    try {
      return int.tryParse(File('$gitDir/$name').readAsStringSync().trim());
    } on FileSystemException {
      return null;
    }
  }

  for (final (folder, done, all) in const [
    ('rebase-merge', 'msgnum', 'end'),
    ('rebase-apply', 'next', 'last'),
  ]) {
    final at = number('$folder/$done'), of = number('$folder/$all');
    if (at != null && of != null) return (done: at, all: of);
  }
  return null;
}

/// How many entries the stash of the repository whose main checkout is
/// [project] holds: a line each in its reflog, which `git stash list`
/// reads too. One stash for every checkout of the repository.
int stashCountOf(String project) {
  try {
    return File('$project/.git/logs/refs/stash')
        .readAsLinesSync()
        .where((line) => line.isNotEmpty)
        .length;
  } on FileSystemException {
    return 0;
  }
}

/// The branch or the commit `HEAD` in [gitDir] says.
({String? branch, String? commit}) _head(String gitDir) {
  final String head;
  try {
    head = File('$gitDir/HEAD').readAsStringSync().trim();
  } on FileSystemException {
    return (branch: null, commit: null);
  }
  if (head.startsWith('ref:')) {
    final ref = head.substring('ref:'.length).trim();
    return (
      branch: ref.startsWith('refs/heads/')
          ? ref.substring('refs/heads/'.length)
          : ref,
      commit: null,
    );
  }
  return (
    branch: null,
    commit: RegExp(r'^[0-9a-f]{40,64}$').hasMatch(head) ? head : null,
  );
}

/// [path] against [base] when it is relative, with `.` and `..` taken out
/// by the letter, as `project_history.dart` does: resolving links would part
/// a worktree from its checkout.
String _absolute(String path, String base) {
  final parts = <String>[];
  for (final part in (path.startsWith('/') ? path : '$base/$path').split('/')) {
    switch (part) {
      case '' || '.':
        break;
      case '..':
        if (parts.isNotEmpty) parts.removeLast();
      default:
        parts.add(part);
    }
  }
  return '/${parts.join('/')}';
}

/// The page of [project]'s repository on the web, from the address its
/// `origin` has in `.git/config`; null when it has none, or one on a host
/// that is not GitHub or GitLab.
RepoPage? repoPageOf(String project) {
  final String text;
  try {
    text = File('$project/.git/config').readAsStringSync();
  } on FileSystemException {
    return null;
  }
  var origin = false;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('[')) {
      origin = _originSection.hasMatch(line);
      continue;
    }
    if (!origin) continue;
    if (_urlLine.firstMatch(line)?.group(1) case final url?) {
      return repoPage(url.trim());
    }
  }
  return null;
}

final _originSection = RegExp(r'^\[remote\s+"origin"\]$');
final _urlLine = RegExp(r'^url\s*=\s*(.+)$');

/// [repoPageOf] of the projects a view draws, read again when a project's
/// `.git/config` changes — its time and size, one `stat` a call — so one
/// published after the window opened has its page on the next build, not
/// after a restart (the review of task 41).
final class RepoPages {
  final _read = <String, ((DateTime, int), RepoPage?)>{};

  /// The page of the repository in [project], by its whole path.
  RepoPage? of(String project) {
    final stat = FileStat.statSync('$project/.git/config');
    final seen = (stat.modified, stat.size);
    if (_read[project] case (final at, final page) when at == seen) return page;
    final page = stat.type == FileSystemEntityType.notFound
        ? null
        : repoPageOf(project);
    _read[project] = (seen, page);
    return page;
  }
}

/// Who keeps a repository's pages on the web.
enum RepoHost { gitHub, gitLab }

/// A repository's page on the web, and who keeps it.
typedef RepoPage = ({RepoHost host, String url});

/// The page of the commit [hash] of the repository at [page].
String commitPage(RepoPage page, String hash) => switch (page.host) {
  RepoHost.gitHub => '${page.url}/commit/$hash',
  RepoHost.gitLab => '${page.url}/-/commit/$hash',
};

/// The page a remote's [address] leads to, by https or by ssh: on GitHub,
/// `github.com`; on GitLab, `gitlab.com` or a server of its own whose name
/// has `gitlab` as a part, as `gitlab.example.com`, where a group may hold
/// groups. Null for any other host. The owner's word of 2026-11-09, «можем
/// ли мы открывать коммит ещё и в GitLab?».
RepoPage? repoPage(String address) {
  final match = _remote.firstMatch(address);
  if (match == null) return null;
  final host = (match.group(1) ?? match.group(3) ?? match.group(4))!
      .toLowerCase();
  // Only the web's own port, by https: one of ssh says nothing of it.
  final port = match.group(2);
  final path = match.group(5)!;
  final parts = path.split('/');
  if (parts.length < 2 || parts.any((part) => part.isEmpty)) return null;
  if (host == 'github.com') {
    if (parts.length != 2) return null;
    return (host: RepoHost.gitHub, url: 'https://github.com/$path');
  }
  if (host.split('.').contains('gitlab')) {
    final web = port == null ? host : '$host:$port';
    return (host: RepoHost.gitLab, url: 'https://$web/$path');
  }
  return null;
}

final _remote = RegExp(
  r'^(?:https://(?:[^@/]+@)?([^/:@]+)(?::(\d+))?/|'
  r'ssh://(?:[^@/]+@)?([^/:@]+)(?::\d+)?/|'
  r'[^@/:]+@([^/:@]+):)([^:]+?)(?:\.git)?/?$',
);
