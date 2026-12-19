import 'dart:io';

import 'package:flutter/foundation.dart';

import '../console/console_launch.dart' show isExecutableFile;
import '../core/platform/host_commands.dart';
import '../core/platform/places.dart';

/// Runs git with [arguments] in [folder]. [gitRunner] in the window, a
/// double in the tests.
typedef GitRunner = Future<ProcessResult> Function(
  List<String> arguments, {
  required String folder,
});

/// Where git is on this Mac, or null when it has none.
///
/// Never `/usr/bin/git`: on a Mac without the developer tools that is a
/// stub, and running it puts up the system's offer to install them. The
/// developer directory is read as `xcode-select -s` writes it, a link, as
/// `CoreDeviceActions` reads it, rather than by running `xcode-select`.
///
/// On Linux `/usr/bin/git` is git itself, first, then `/usr/local` and the
/// folders of [path] (task 111).
String? findGit({
  bool Function(String path) isExecutable = _isExecutable,
  String? Function(String link) linkTarget = _linkTarget,
  HostCommands? host,
  String? path,
}) {
  final commands = host ?? HostCommands.current;
  if (commands.system == PlacesSystem.linux) {
    for (final candidate in commands.linuxGitCandidates(
      path ?? Platform.environment['PATH'] ?? '',
    )) {
      if (isExecutable(candidate)) return candidate;
    }
    return null;
  }
  final selected = linkTarget('/var/db/xcode_select_link');
  for (final candidate in [
    '/opt/homebrew/bin/git',
    '/usr/local/bin/git',
    if (selected != null) '$selected/usr/bin/git',
    '/Library/Developer/CommandLineTools/usr/bin/git',
    '/Applications/Xcode.app/Contents/Developer/usr/bin/git',
  ]) {
    if (isExecutable(candidate)) return candidate;
  }
  return null;
}

bool _isExecutable(String path) {
  try {
    return isExecutableFile(path);
  } on FileSystemException {
    return false;
  }
}

String? _linkTarget(String link) {
  try {
    return Link(link).targetSync();
  } on FileSystemException {
    return null;
  }
}

/// The window's runner of [git]: without optional locks, so that a `git
/// status` here never takes the index's lock a commit of an agent's needs
/// in the same second, and in the C locale, whose words the parsers below
/// read.
GitRunner gitRunner(String git) =>
    (arguments, {required folder}) => Process.run(
      git,
      ['--no-optional-locks', ...arguments],
      workingDirectory: folder,
      environment: const {'GIT_OPTIONAL_LOCKS': '0', 'LC_ALL': 'C'},
    );

/// How a checkout's head stands against another commit: [ahead] of its own,
/// [behind] of the other's.
typedef CommitCounts = ({int ahead, int behind});

/// The changes `git status` names in a checkout, path by path; a path both
/// staged and changed again counts in both.
@immutable
final class WorktreeChanges {
  const WorktreeChanges({
    this.staged = 0,
    this.changed = 0,
    this.untracked = 0,
    this.conflicted = 0,
    this.paths = 0,
  });

  /// The counts of [entries], as [parseStatus] makes them.
  factory WorktreeChanges.of(List<StatusEntry> entries) {
    var staged = 0, changed = 0, untracked = 0, conflicted = 0;
    for (final entry in entries) {
      if (entry.untracked) untracked++;
      if (entry.conflicted) conflicted++;
      if (entry.staged) staged++;
      if (entry.changed) changed++;
    }
    return WorktreeChanges(
      staged: staged,
      changed: changed,
      untracked: untracked,
      conflicted: conflicted,
      paths: entries.length,
    );
  }

  /// Paths in the index that differ from the head.
  final int staged;

  /// Paths in the folder that differ from the index.
  final int changed;

  /// Paths git does not track and does not ignore; a new folder is one.
  final int untracked;

  /// Paths a merge left unresolved.
  final int conflicted;

  /// The paths at all: the number the row shows.
  final int paths;

  bool get isClean => paths == 0;

  @override
  bool operator ==(Object other) =>
      other is WorktreeChanges &&
      other.staged == staged &&
      other.changed == changed &&
      other.untracked == untracked &&
      other.conflicted == conflicted &&
      other.paths == paths;

  @override
  int get hashCode =>
      Object.hash(staged, changed, untracked, conflicted, paths);

  @override
  String toString() =>
      'WorktreeChanges(staged $staged, changed $changed, untracked '
      '$untracked, conflicted $conflicted, paths $paths)';
}

/// One path `git status` names, with its two letters: [index], how the
/// index differs from the head, and [folder], how the folder differs from
/// the index.
@immutable
final class StatusEntry {
  const StatusEntry(
    this.path, {
    required this.index,
    required this.folder,
    this.from,
  });

  /// Relative to the checkout, as git prints it; a folder git does not
  /// track ends in `/`.
  final String path;

  /// The path a rename or a copy came from; null for anything else.
  final String? from;

  /// The first letter of `git status --porcelain`.
  final String index;

  /// The second.
  final String folder;

  bool get untracked => index == '?' && folder == '?';

  /// Left unresolved by a merge: one of git's seven pairs.
  bool get conflicted => _conflicts.contains('$index$folder');

  /// In the index and different from the head.
  bool get staged => !untracked && !conflicted && index != ' ';

  /// In the folder and different from the index.
  bool get changed => !untracked && !conflicted && folder != ' ';

  /// Not in the folder any more: there is nothing to open.
  bool get gone =>
      !conflicted && (folder == 'D' || (index == 'D' && folder == ' '));

  /// The one letter the Git block marks the path by: `U` for a conflict,
  /// `?` for a path git does not track, otherwise the index's letter, or
  /// the folder's when the index has none.
  String get sign {
    if (conflicted) return 'U';
    if (untracked) return '?';
    return index != ' ' ? index : folder;
  }

  @override
  bool operator ==(Object other) =>
      other is StatusEntry &&
      other.path == path &&
      other.from == from &&
      other.index == index &&
      other.folder == folder;

  @override
  int get hashCode => Object.hash(path, from, index, folder);

  @override
  String toString() =>
      'StatusEntry($index$folder $path${from == null ? '' : ' <- $from'})';
}

/// A checkout's last commit, for its card.
typedef LastCommit = ({String short, DateTime at, String subject});

/// What a commit changed, as `--shortstat` counts it: [files] changed, and
/// lines inserted and deleted.
typedef CommitStat = ({int files, int insertions, int deletions});

/// A branch or a tag that points at a commit, as `%D` names it: a local
/// branch, a remote one (`origin/main`), or a [tag].
typedef GitRef = ({String name, bool tag});

/// A commit of a checkout's branch, for the Git block: its [subject], the
/// [body] of its message under it, empty when it has none, its [stat], null
/// for a merge, whose changes git does not count, and the [refs] that point
/// at it.
typedef GitCommit = ({
  String hash,
  String short,
  DateTime at,
  String author,
  List<GitRef> refs,
  String subject,
  String body,
  CommitStat? stat,
});

/// How the head of [folder] stands against [base], as `rev-list
/// --left-right --count` counts `base...HEAD`. Null when git refuses: a
/// base that is not there, an upstream the branch has none of.
///
/// A commit whose change is on both sides is counted on neither
/// (`--cherry-pick`): a worktree's commit that `main` took by cherry-pick
/// has another hash there, and without it the worktree read as holding
/// work `main` lacks when it held none.
Future<CommitCounts?> commitsAgainst(
  String base, {
  required String folder,
  required GitRunner run,
}) async {
  final result = await _run(run, [
    'rev-list',
    '--left-right',
    '--cherry-pick',
    '--count',
    '$base...HEAD',
  ], folder);
  return result == null ? null : parseLeftRight(result);
}

/// The changes in [folder]: `git status --porcelain=v1 -z`; null when git
/// refuses.
Future<WorktreeChanges?> changesIn({
  required String folder,
  required GitRunner run,
}) async => switch (await statusIn(folder: folder, run: run)) {
  final entries? => WorktreeChanges.of(entries),
  null => null,
};

/// The paths `git status --porcelain=v1 -z` names in [folder], in its
/// order; null when git refuses.
Future<List<StatusEntry>?> statusIn({
  required String folder,
  required GitRunner run,
}) async {
  final result = await _run(run, [
    'status',
    '--porcelain=v1',
    '-z',
    '--untracked-files=normal',
  ], folder);
  return result == null ? null : parseStatusEntries(result);
}

/// The last [count] commits of [folder]'s head, newest first. None on a
/// branch with no commit yet; null when git refuses otherwise.
Future<List<GitCommit>?> recentCommitsIn({
  required String folder,
  required GitRunner run,
  int count = 5,
  int skip = 0,
}) async {
  try {
    final result = await run([
      'log',
      '-n',
      '$count',
      if (skip > 0) '--skip=$skip',
      '--shortstat',
      '--format=$commitFormat',
    ], folder: folder);
    if (result.exitCode == 0) return parseCommits('${result.stdout}');
    // In the C locale [gitRunner] asks for.
    if ('${result.stderr}'.contains('does not have any commits')) {
      return const [];
    }
    return null;
  } on ProcessException {
    return null;
  }
}

/// The last commit of [folder]'s head; null when git refuses, as on a
/// branch with no commit yet.
Future<LastCommit?> lastCommitIn({
  required String folder,
  required GitRunner run,
}) async {
  final result = await _run(run, [
    'log',
    '-1',
    '--format=%h%x00%ct%x00%s',
  ], folder);
  return result == null ? null : parseLastCommit(result);
}

/// What came of [removeWorktree].
sealed class WorktreeRemoval {
  const WorktreeRemoval();
}

/// The folder is gone; [branchLeft] names its branch when the branch stayed,
/// as it holds work its base lacks.
final class WorktreeRemoved extends WorktreeRemoval {
  const WorktreeRemoved({this.branchLeft});

  final String? branchLeft;
}

/// Git kept the folder, and [said] why: a change made since the row was
/// read, a lock, a folder that is not a worktree any more.
final class WorktreeNotRemoved extends WorktreeRemoval {
  const WorktreeNotRemoved(this.said);

  final String said;
}

/// Removes the worktree at [path] of [project], and then its [branch] when
/// all of the branch's work is in [base].
///
/// Without `--force`: a worktree with a change git keeps, and says so. The
/// branch goes by `branch -d` when it is merged into [base], and when it is
/// not, by `-D` only when `git cherry` finds every one of its commits in
/// [base] already: a branch `main` took by cherry-pick has other hashes there
/// and is not merged to `-d`, though nothing of it would be lost.
Future<WorktreeRemoval> removeWorktree(
  String path, {
  required String? branch,
  required String base,
  required String project,
  required GitRunner run,
}) async {
  final removed = await _said(run, ['worktree', 'remove', path], project);
  if (!removed.ok) return WorktreeNotRemoved(removed.said);
  if (branch == null) return const WorktreeRemoved();
  if ((await _said(run, ['branch', '-d', branch], project)).ok) {
    return const WorktreeRemoved();
  }
  final cherry = await _run(run, ['cherry', base, branch], project);
  final lines = cherry?.split('\n').where((line) => line.isNotEmpty) ?? [];
  if (cherry != null && lines.every((line) => line.startsWith('-'))) {
    if ((await _said(run, ['branch', '-D', branch], project)).ok) {
      return const WorktreeRemoved();
    }
  }
  return WorktreeRemoved(branchLeft: branch);
}

/// Has git forget the worktree at [path] of [project], whose folder is gone:
/// `git worktree remove` of that one record, where `git worktree prune`
/// forgets every gone folder at once. Without `--force`, which git refuses
/// for a folder that is not there. The branch stays: nothing tells what of
/// its work the base lacks without asking, and forgetting the record loses
/// nothing.
Future<WorktreeRemoval> forgetWorktree(
  String path, {
  required String project,
  required GitRunner run,
}) async {
  final forgotten = await _said(run, ['worktree', 'remove', path], project);
  if (!forgotten.ok) return WorktreeNotRemoved(forgotten.said);
  return const WorktreeRemoved();
}

/// Whether git finished well, and what it said when it did not.
Future<({bool ok, String said})> _said(
  GitRunner run,
  List<String> arguments,
  String folder,
) async {
  try {
    final result = await run(arguments, folder: folder);
    return (ok: result.exitCode == 0, said: '${result.stderr}'.trim());
  } on ProcessException catch (error) {
    return (ok: false, said: error.message);
  }
}

/// What git printed, or null when it did not finish well or could not be
/// started at all.
Future<String?> _run(
  GitRunner run,
  List<String> arguments,
  String folder,
) async {
  try {
    final result = await run(arguments, folder: folder);
    if (result.exitCode != 0) return null;
    return '${result.stdout}';
  } on ProcessException {
    return null;
  }
}

/// `<behind>\t<ahead>`, as `rev-list --left-right --count base...HEAD`
/// prints it; null for anything else.
CommitCounts? parseLeftRight(String said) {
  final parts = said.trim().split(RegExp(r'\s+'));
  if (parts.length != 2) return null;
  final behind = int.tryParse(parts[0]);
  final ahead = int.tryParse(parts[1]);
  if (behind == null || ahead == null) return null;
  return (ahead: ahead, behind: behind);
}

/// The unresolved pairs of `git status`'s two letters.
const _conflicts = {'DD', 'AU', 'UD', 'UA', 'DU', 'AA', 'UU'};

/// `git status --porcelain=v1 -z`: an entry `XY path` per path, ended by a
/// zero byte, and for a rename or a copy the path it came from in the next.
WorktreeChanges parseStatus(String said) =>
    WorktreeChanges.of(parseStatusEntries(said));

/// The entries of [parseStatus], path by path.
List<StatusEntry> parseStatusEntries(String said) {
  final parts = said.split('\u0000');
  final entries = <StatusEntry>[];
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    if (part.length < 4) continue;
    final x = part[0], y = part[1];
    String? from;
    if ((x == 'R' || x == 'C') && i + 1 < parts.length) from = parts[++i];
    entries.add(
      StatusEntry(part.substring(3), index: x, folder: y, from: from),
    );
  }
  return entries;
}

/// What [recentCommitsIn] asks `log --shortstat` to print of a commit: a
/// record separator first, so that the count git prints after the message
/// stays in the commit's own record.
const commitFormat = '%x1e%H%x1f%h%x1f%ct%x1f%an%x1f%D%x1f%s%x1f%b';

/// The count `--shortstat` ends a record with, in the C locale; a part with
/// nothing to count git leaves out.
final _shortStat = RegExp(
  r'\n (\d+) files? changed'
  r'(?:, (\d+) insertions?\(\+\))?'
  r'(?:, (\d+) deletions?\(-\))?\n*$',
);

/// The commits `log --shortstat --format=`[commitFormat] prints; what does
/// not read as one is left out.
List<GitCommit> parseCommits(String said) => [
  for (final record in said.split('\u001e'))
    if (record.split('\u001f')
        case [
          final hash,
          final short,
          final seconds,
          final author,
          final refs,
          final subject,
          ...final rest,
        ]
        when hash.isNotEmpty && int.tryParse(seconds) != null)
      _commit(
        hash: hash,
        short: short,
        seconds: int.parse(seconds),
        author: author,
        refs: parseRefs(refs),
        subject: subject,
        rest: rest.join('\u001f'),
      ),
];

/// The refs `%D` names, as `HEAD -> main, origin/main, tag: v1` reads: the
/// branch `HEAD` stands on without the arrow, and a detached `HEAD` left out.
List<GitRef> parseRefs(String said) => [
  for (final part in said.split(', '))
    if (part.trim() case final name when name.isNotEmpty && name != 'HEAD')
      if (name.startsWith('tag: '))
        (name: name.substring(5), tag: true)
      else
        (
          name: name.startsWith('HEAD -> ') ? name.substring(8) : name,
          tag: false,
        ),
];

/// The names a message's `Co-Authored-By:` lines give, without their
/// addresses, in the message's order.
List<String> coAuthorsOf(String body) => [
  for (final match in _coAuthor.allMatches(body))
    if (match.group(1)!.trim() case final name when name.isNotEmpty) name,
];

/// [body] without its `Co-Authored-By:` lines, which the card of a commit
/// says above its message, and the blank lines they leave at its end.
String withoutCoAuthors(String body) =>
    body.replaceAll(_coAuthorLine, '').trimRight();

/// [body] as one line a paragraph, for a card that wraps it to its own
/// width: git messages are wrapped by hand at about 72 characters, and a
/// narrower card cut each of those lines again (the owner's word of
/// 2026-11-06, «в описании текст странно разрывается»).
///
/// Paragraphs stay apart by a blank line. A line keeps its own start where
/// joining would change what it says: an item of a list, a line indented as
/// code, a trailer such as `Signed-off-by:`, and whatever follows code or a
/// trailer. An item's indented continuation joins the item.
String unwrapMessage(String body) => [
  for (final paragraph in body.split(_blankLine))
    if (paragraph.trim().isNotEmpty) _unwrapParagraph(paragraph),
].join('\n\n');

String _unwrapParagraph(String paragraph) {
  final lines = <String>[];
  var inItem = false;
  var keeps = false;
  for (final line in paragraph.trimRight().split('\n')) {
    if (line.trim().isEmpty) continue;
    final item = _listItem.hasMatch(line);
    final trailer = _trailerLine.hasMatch(line);
    final code = !inItem && _codeLine.hasMatch(line);
    if (lines.isNotEmpty && !item && !trailer && !code && !keeps) {
      lines.last = '${lines.last} ${line.trim()}';
      continue;
    }
    lines.add(line.trimRight());
    inItem = item;
    keeps = code || trailer;
  }
  return lines.join('\n');
}

final _blankLine = RegExp(r'\n[ \t]*\n');
final _listItem = RegExp(r'^\s*(?:[-*+•]|\d+[.)])\s');
final _codeLine = RegExp(r'^(?: {4}|\t)');
final _trailerLine = RegExp(r'^[A-Za-z]+(?:-[A-Za-z]+)+:\s');

final _coAuthorLine = RegExp(
  r'^co-authored-by:[^\n]*(?:\n|$)',
  multiLine: true,
  caseSensitive: false,
);

final _coAuthor = RegExp(
  r'^co-authored-by:[ \t]*([^<\n]*?)[ \t]*(?:<[^>\n]*>)?[ \t]*$',
  multiLine: true,
  caseSensitive: false,
);

GitCommit _commit({
  required String hash,
  required String short,
  required int seconds,
  required String author,
  required List<GitRef> refs,
  required String subject,
  required String rest,
}) {
  final stat = _shortStat.firstMatch(rest);
  int count(int group) => int.parse(stat?.group(group) ?? '0');
  return (
    hash: hash,
    short: short,
    at: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
    author: author,
    refs: refs,
    subject: subject,
    body: (stat == null ? rest : rest.substring(0, stat.start)).trim(),
    stat: stat == null
        ? null
        : (files: count(1), insertions: count(2), deletions: count(3)),
  );
}

/// `<short>\0<seconds>\0<subject>`, as `log -1 --format=%h%x00%ct%x00%s`
/// prints it; null for anything else.
LastCommit? parseLastCommit(String said) {
  final parts = said.trimRight().split('\u0000');
  if (parts.length < 3) return null;
  final seconds = int.tryParse(parts[1]);
  if (parts[0].isEmpty || seconds == null) return null;
  return (
    short: parts[0],
    at: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
    subject: parts.sublist(2).join(' '),
  );
}
