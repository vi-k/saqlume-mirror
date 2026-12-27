import 'dart:convert';
import 'dart:io';

import 'git_presence.dart';
import 'worktree_facts.dart';

/// Why a repository was not made: what git or the system said of it, or null
/// for a folder that is not there.
typedef RepositoryRefusal = ({String? said});

/// Makes an empty git repository in [folder] with [run]: `git init`, no
/// commit and no `.gitignore`, for what goes into the first commit is the
/// owner's to say (task 593). The first branch is named by the owner's own
/// settings of git. Null once it is there, and when it was there already:
/// an agent may have been first.
Future<RepositoryRefusal?> startRepository(String folder, GitRunner run) async {
  if (!Directory(folder).existsSync()) return (said: null);
  if (gitHolderOf(folder) != null) return null;
  try {
    final made = await run(const ['init'], folder: folder);
    if (made.exitCode == 0) return null;
    final said = const LineSplitter()
        .convert('${made.stderr}')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .lastOrNull;
    return (
      said: said?.replaceFirst('fatal: ', '') ?? 'git init: ${made.exitCode}',
    );
  } on ProcessException catch (error) {
    return (said: error.message);
  }
}
