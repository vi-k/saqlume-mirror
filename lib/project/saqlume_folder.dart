/// The folder of a project Saqlume keeps its own things in (task 616):
/// the tracker, the routines and the queues, with one history of git apart from
/// the project's.
library;

import 'dart:io';

import 'worktree_facts.dart';

const saqlumeFolderName = '.saqlume';

/// The folder of [project], a project's main checkout.
String saqlumeFolderOf(String project) => '$project/$saqlumeFolderName';

/// Its task tracker's.
String trackerFolderOf(String project) => '${saqlumeFolderOf(project)}/tracker';

/// Where the file or folder lies the helper names by [short]: from the
/// tracker's folder, but a routine's from the one above.
String trackerPathOf(String project, String short) =>
    short == _routines || short.startsWith('$_routines/')
    ? '${saqlumeFolderOf(project)}/$short'
    : '${trackerFolderOf(project)}/$short';

const _routines = 'routines';

/// Takes the folder of a project off its git, by [untrackSaqlumeFolder] but
/// in the cases. Says whether it went through.
typedef SaqlumeFolderUntracker = Future<bool> Function(String project);

String? _findGit() => findGit();

/// Takes the folder of [project] off the project's git, its files left as
/// they are (`git rm -r --cached`): it has a history of its own, which the
/// project's git must not hold. The helper then names it in the project's
/// `info/exclude`, at its next reading.
Future<bool> untrackSaqlumeFolder(
  String project, {
  String? Function() findGit = _findGit,
  GitRunner Function(String git) runner = gitRunner,
}) async {
  final git = findGit();
  if (git == null) return false;
  try {
    final result = await runner(git)([
      'rm',
      '-r',
      '--cached',
      '-q',
      saqlumeFolderName,
    ], folder: project);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}
