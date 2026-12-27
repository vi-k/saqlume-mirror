import 'dart:io';

/// Makes the folder of a worktree of [project], a main checkout, with the
/// files git leaves for one, and answers its path.
String worktreeOf(String project) {
  final git = Directory('$project/.git/worktrees/x')
    ..createSync(recursive: true);
  File('${git.path}/commondir').writeAsStringSync('../..\n');
  final worktree = '$project/.claude/worktrees/x';
  Directory(worktree).createSync(recursive: true);
  File('$worktree/.git').writeAsStringSync('gitdir: ${git.path}\n');
  return worktree;
}
