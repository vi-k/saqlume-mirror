import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/git_presence.dart';
import 'package:saqlume/project/repository_start.dart';
import 'package:saqlume/project/worktree_facts.dart';

/// A repository made by the real git, in a folder of the case's own and
/// without this computer's settings of git (task 593).
void main() {
  late String root;
  late String project;
  late int runs;

  setUp(() {
    final temporary = Directory.systemTemp.createTempSync('repository_start');
    addTearDown(() => temporary.deleteSync(recursive: true));
    root = temporary.resolveSymbolicLinksSync();
    project = '$root/p';
    Directory(project).createSync();
    File('$project/a.txt').writeAsStringSync('a\n');
    runs = 0;
  });

  Future<ProcessResult> git(List<String> arguments, {required String folder}) =>
      Process.run(
        findGit()!,
        arguments,
        workingDirectory: folder,
        environment: {
          'HOME': root,
          'XDG_CONFIG_HOME': root,
          'GIT_CONFIG_NOSYSTEM': '1',
          'LC_ALL': 'C',
        },
      );

  Future<ProcessResult> counted(
    List<String> arguments, {
    required String folder,
  }) {
    runs++;
    return git(arguments, folder: folder);
  }

  test('is empty: no commit, no .gitignore, the files as they were', () async {
    expect(await startRepository(project, counted), isNull);
    expect(gitHolderOf(project), project);
    expect(
      (await git(['rev-parse', 'HEAD'], folder: project)).exitCode,
      isNot(0),
    );
    expect(
      (await git(['status', '--porcelain'], folder: project)).stdout,
      '?? a.txt\n',
    );
    expect(
      {
        for (final entry in Directory(project).listSync())
          entry.path.substring(project.length + 1),
      },
      {'.git', 'a.txt'},
    );
  });

  test('takes the first branch from the owner\'s settings', () async {
    File('$root/.gitconfig')
        .writeAsStringSync('[init]\n\tdefaultBranch = trunk\n');
    expect(await startRepository(project, counted), isNull);
    expect(
      File('$project/.git/HEAD').readAsStringSync(),
      'ref: refs/heads/trunk\n',
    );
  });

  test('is there already, in the folder or over it: nothing is run', () async {
    await git(['init'], folder: project);
    Directory('$project/lib').createSync();
    expect(await startRepository(project, counted), isNull);
    expect(await startRepository('$project/lib', counted), isNull);
    expect(runs, 0);
    expect(Directory('$project/lib/.git').existsSync(), isFalse);
  });

  test('a branch name git refuses is said each time, though git left a part '
      'of .git', () async {
    File('$root/.gitconfig')
        .writeAsStringSync('[init]\n\tdefaultBranch = a..b\n');
    for (var turn = 0; turn < 2; turn++) {
      final refusal = await startRepository(project, counted);
      expect(refusal?.said, contains('a..b'), reason: '$turn');
      expect(refusal?.said, isNot(startsWith('fatal')));
    }
    File('$root/.gitconfig').deleteSync();
    expect(await startRepository(project, counted), isNull);
    expect(gitHolderOf(project), project);
  });

  test('a folder gone, a git that does not start and one that says nothing '
      'are refusals', () async {
    expect(await startRepository('$root/gone', counted), (said: null));
    expect(runs, 0);
    expect(
      await startRepository(
        project,
        (arguments, {required folder}) =>
            throw const ProcessException('git', ['init'], 'No such file'),
      ),
      (said: 'No such file'),
    );
    expect(
      await startRepository(
        project,
        (arguments, {required folder}) async => ProcessResult(0, 7, '', '\n'),
      ),
      (said: 'git init: 7'),
    );
  });
}
