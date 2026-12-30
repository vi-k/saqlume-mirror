/// What git says of the history of a project's `.saqlume`, the tracker's among
/// all there, and its remote, for saving it there:
/// task 88, «Что окно знает о репозитории» of
/// `docs/records/2026-12-15-tracker-saving-design.md`.
///
/// Every call names the history outright, `--git-dir=<project>/.saqlume/.git`,
/// and runs in `.saqlume`: a history gone missing must not let git climb to
/// the project's own repository and read, or later push, that one.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../project/saqlume_folder.dart';
import '../project/worktree_facts.dart' show GitRunner;
import 'tracker_saving_note.dart';

/// Where a tracker's history is pushed: the remote git itself would push the
/// branch to, as the design chose it.
@immutable
final class TrackerRemote {
  const TrackerRemote({
    required this.name,
    required this.branch,
    required this.addresses,
    required this.settings,
  });

  /// The remote's name in the history's settings.
  final String name;

  /// The branch on the remote the history's branch goes to.
  final String branch;

  /// Where a push goes, as `git remote get-url --push --all` says.
  final List<String> addresses;

  /// The remote's own settings, `remote.<name>.<key>` as git lists them,
  /// without `fetch`, `push` and `mirror`: what a push to a remote of one run
  /// takes on ([TrackerPush]).
  final List<(String, String)> settings;

  /// The target the window's note is about.
  String get target => trackerSavingTarget(addresses, branch);
}

/// What git says of a tracker's history.
@immutable
final class TrackerSavingFacts {
  const TrackerSavingFacts({
    required this.folder,
    required this.gitDirectory,
    required this.branch,
    required this.head,
    required this.remote,
    required this.remotes,
    required this.push,
  });

  /// The history's folder, `<project>/.saqlume`.
  final String folder;

  /// The history's git directory, as git names it.
  final String gitDirectory;

  /// The history's branch.
  final String branch;

  /// The commit the branch stands at.
  final String head;

  final TrackerRemote remote;

  /// The names of every remote the history has: a remote of one run must
  /// not take one of them ([TrackerPush]).
  final Set<String> remotes;

  /// The last `update by push` of the remote branch's reflog: the last push
  /// from anywhere that git wrote down; null when there is none.
  final TrackerPushMark? push;

  /// The window's note, beside the history's own settings.
  File get note => File('$gitDirectory/info/saqlume-saved.json');
}

/// The git directory option of the history of [folder].
String trackerGitDirOption(String folder) => '--git-dir=$folder/.git';

/// What git says of [project]'s `.saqlume`; null when it has no
/// history, no branch, no commit or no remote to push to — no button then.
Future<TrackerSavingFacts?> readTrackerSavingFacts(
  GitRunner git,
  String project,
) async {
  final folder = saqlumeFolderOf(project);
  final gitDir = trackerGitDirOption(folder);
  Future<String?> ask(List<String> arguments) async {
    try {
      final result = await git([gitDir, ...arguments], folder: folder);
      if (result.exitCode != 0) return null;
      return '${result.stdout}';
    } on ProcessException {
      return null;
    }
  }

  final directory = (await ask(['rev-parse', '--absolute-git-dir']))?.trim();
  if (directory == null || directory.isEmpty) return null;
  final branch = (await ask(['symbolic-ref', '--quiet', '--short', 'HEAD']))
      ?.trim();
  if (branch == null || branch.isEmpty) return null;
  final head = (await ask([
    'rev-parse',
    '--verify',
    '--quiet',
    'HEAD^{commit}',
  ]))?.trim();
  if (head == null || head.isEmpty) return null;
  final listed = await ask(['config', '--list', '-z']);
  if (listed == null) return null;
  final settings = parseGitConfigList(listed);
  final chosen = chooseTrackerRemote(settings, branch);
  if (chosen == null) return null;
  final addresses = [
    for (final line
        in (await ask(['remote', 'get-url', '--push', '--all', chosen.name]) ??
                '')
            .split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (addresses.isEmpty) return null;
  final prefix = 'remote.${chosen.name}.';
  final remote = TrackerRemote(
    name: chosen.name,
    branch: chosen.branch,
    addresses: addresses,
    settings: [
      for (final (key, value) in settings)
        if (key.startsWith(prefix) &&
            !const {
              'fetch',
              'push',
              'mirror',
            }.contains(key.substring(prefix.length)))
          (key.substring(prefix.length), value),
    ],
  );
  final log = await ask([
    'reflog',
    'show',
    '--date=unix',
    '--format=%H %gd %gs',
    'refs/remotes/${chosen.name}/${chosen.branch}',
    '--',
  ]);
  return TrackerSavingFacts(
    folder: folder,
    gitDirectory: directory,
    branch: branch,
    head: head,
    remote: remote,
    remotes: trackerRemoteNames(settings),
    push: log == null ? null : lastPushIn(log),
  );
}

/// When the first commit of [folder]'s history after [commit] was made: the
/// oldest of those `HEAD` has and [commit] has not; null when there is none,
/// or [commit] is not in the history.
Future<DateTime?> firstCommitAfter(
  GitRunner git,
  String folder,
  String commit,
) async {
  try {
    final result = await git([
      trackerGitDirOption(folder),
      'log',
      '--reverse',
      '--format=%ct',
      '$commit..HEAD',
      '--',
    ], folder: folder);
    if (result.exitCode != 0) return null;
    final first = '${result.stdout}'.split('\n').first.trim();
    final seconds = int.tryParse(first);
    if (seconds == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  } on ProcessException {
    return null;
  }
}

/// The settings `git config --list -z` gives, key and value, in its order.
List<(String, String)> parseGitConfigList(String listed) => [
  for (final entry in listed.split('\u0000'))
    if (entry.isNotEmpty)
      switch (entry.indexOf('\n')) {
        -1 => (entry, ''),
        final at => (entry.substring(0, at), entry.substring(at + 1)),
      },
];

/// The remote a push of [branch] goes to and the branch it lands on, as the
/// design chose them from [settings]: the first remote that exists of
/// `branch.<branch>.pushRemote`, `remote.pushDefault`,
/// `branch.<branch>.remote`, `origin` and the only one there is — git's own
/// order, but a name the history does not have is passed over, as
/// `remote.pushDefault` may come from the user's settings. The branch is
/// `branch.<branch>.merge` when the push goes to `branch.<branch>.remote`,
/// else the same name.
({String name, String branch})? chooseTrackerRemote(
  List<(String, String)> settings,
  String branch,
) {
  String? last(String key) {
    String? found;
    for (final (k, v) in settings) {
      if (k == key) found = v;
    }
    return found;
  }

  final remotes = trackerRemoteNames(settings);
  final upstream = last('branch.$branch.remote');
  final name =
      [
        last('branch.$branch.pushremote'),
        last('remote.pushdefault'),
        upstream,
        'origin',
        if (remotes.length == 1) remotes.single,
      ].firstWhere(
        (name) => name != null && remotes.contains(name),
        orElse: () => null,
      );
  if (name == null) return null;
  final merge = last('branch.$branch.merge');
  final onRemote = name == upstream && merge != null
      ? merge.replaceFirst(RegExp('^refs/heads/'), '')
      : branch;
  return (name: name, branch: onRemote);
}

/// The remotes [settings] name: those with an address.
///
/// Section and variable names come lower case from git; a subsection, the
/// remote's name, keeps its case.
Set<String> trackerRemoteNames(List<(String, String)> settings) => {
  for (final (key, _) in settings)
    if (key.startsWith('remote.') &&
        (key.endsWith('.url') || key.endsWith('.pushurl')) &&
        key.lastIndexOf('.') > 'remote.'.length)
      key.substring('remote.'.length, key.lastIndexOf('.')),
};

/// The newest `update by push` of a reflog as `git reflog show --date=unix
/// --format='%H %gd %gs'` prints it, newest first.
TrackerPushMark? lastPushIn(String log) {
  final line = RegExp(r'^([0-9a-f]{40,64}) \S*@\{(\d+)\} update by push');
  for (final entry in log.split('\n')) {
    final match = line.firstMatch(entry);
    if (match == null) continue;
    return TrackerPushMark(
      commit: match.group(1)!,
      time: DateTime.fromMillisecondsSinceEpoch(
        int.parse(match.group(2)!) * 1000,
        isUtc: true,
      ),
    );
  }
  return null;
}
