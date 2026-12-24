import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/platform/host_commands.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/project/worktree_facts.dart';

void main() {
  group('findGit', () {
    const mac = HostCommands(PlacesSystem.macos);

    test('never the stub, and Homebrew before the developer tools', () {
      final asked = <String>[];
      final found = findGit(
        isExecutable: (path) {
          asked.add(path);
          return path != '/opt/homebrew/bin/git';
        },
        linkTarget: (_) => '/Applications/Xcode-beta.app/Contents/Developer',
        host: mac,
      );
      expect(found, '/usr/local/bin/git');
      expect(asked, isNot(contains('/usr/bin/git')));
    });

    test("the developer directory xcode-select chose, then the tools'", () {
      final found = findGit(
        isExecutable: (path) =>
            path ==
                '/Applications/Xcode-beta.app/Contents/Developer/usr/bin/git' ||
            path == '/Library/Developer/CommandLineTools/usr/bin/git',
        linkTarget: (_) => '/Applications/Xcode-beta.app/Contents/Developer',
        host: mac,
      );
      expect(
        found,
        '/Applications/Xcode-beta.app/Contents/Developer/usr/bin/git',
      );
    });

    test('none at all', () {
      expect(
        findGit(isExecutable: (_) => false, linkTarget: (_) => null, host: mac),
        isNull,
      );
    });
  });

  group('parsers', () {
    test('rev-list says behind, then ahead', () {
      expect(parseLeftRight('12\t4\n'), (ahead: 4, behind: 12));
      expect(parseLeftRight('0\t0'), (ahead: 0, behind: 0));
      expect(parseLeftRight(''), isNull);
      expect(parseLeftRight('fatal'), isNull);
    });

    test('status counts each path once, a renamed one with its origin', () {
      final said = [
        'M  staged.dart',
        ' M changed.dart',
        'MM both.dart',
        'R  new.dart',
        'old.dart',
        '?? fresh/',
        'UU conflict.dart',
        'AA added-twice.dart',
        '',
      ].join('\u0000');
      expect(
        parseStatus(said),
        const WorktreeChanges(
          staged: 3,
          changed: 2,
          untracked: 1,
          conflicted: 2,
          paths: 7,
        ),
      );
      expect(parseStatus('').isClean, isTrue);
    });

    test('status entries keep the path, what changed it and where a rename '
        'came from', () {
      final said = [
        'M  staged.dart',
        ' M changed.dart',
        'AM added.dart',
        ' D gone.dart',
        'D  removed.dart',
        'R  new.dart',
        'old.dart',
        '?? fresh/',
        'UU conflict.dart',
        'DD both-gone.dart',
        '',
      ].join('\u0000');
      final entries = parseStatusEntries(said);
      expect(entries.map((entry) => entry.path), [
        'staged.dart',
        'changed.dart',
        'added.dart',
        'gone.dart',
        'removed.dart',
        'new.dart',
        'fresh/',
        'conflict.dart',
        'both-gone.dart',
      ]);
      expect(entries.map((entry) => entry.sign).join(), 'MMADDR?UU');
      expect(entries[5].from, 'old.dart');
      expect(entries.where((entry) => entry.from != null), hasLength(1));
      expect(
        [
          for (final entry in entries)
            if (entry.gone) entry.path,
        ],
        ['gone.dart', 'removed.dart'],
      );
      expect(
        [
          for (final entry in entries)
            if (entry.staged) entry.path,
        ],
        ['staged.dart', 'added.dart', 'removed.dart', 'new.dart'],
      );
      expect(
        [
          for (final entry in entries)
            if (entry.changed) entry.path,
        ],
        ['changed.dart', 'added.dart', 'gone.dart'],
      );
      expect(WorktreeChanges.of(entries), parseStatus(said));
    });

    test('recent commits, each whole, with its body and its count', () {
      // As `log --shortstat` prints them: the count after the message, and
      // none at all for a merge.
      final said = [
        '',
        '${'a' * 40}\u001fa123456\u001f1700000000\u001fНастя Т\u001f'
            'HEAD -> main, origin/main, tag: v1\u001ffix: a\u001f'
            'Why it was.\n\nCo-Authored-By: x\n\n\n'
            ' 6 files changed, 105 insertions(+), 4 deletions(-)\n',
        '${'b' * 40}\u001fb123456\u001f1690000000\u001ft\u001f\u001ffeat: c\u001f\n\n'
            ' 1 file changed, 1 deletion(-)\n',
        '${'c' * 40}\u001fc123456\u001f1680000000\u001ft\u001fHEAD\u001fMerge x\u001f\n',
      ].join('\u001e');
      final commits = parseCommits(said);
      expect(commits, hasLength(3));
      expect(commits[0].hash, 'a' * 40);
      expect(commits[0].short, 'a123456');
      expect(commits[0].at, DateTime.fromMillisecondsSinceEpoch(1700000000000));
      expect(commits[0].author, 'Настя Т');
      expect(commits[0].subject, 'fix: a');
      expect(commits[0].refs, [
        (name: 'main', tag: false),
        (name: 'origin/main', tag: false),
        (name: 'v1', tag: true),
      ]);
      expect(commits[1].refs, isEmpty);
      expect(commits[2].refs, isEmpty);
      expect(commits[0].body, 'Why it was.\n\nCo-Authored-By: x');
      expect(commits[0].stat, (files: 6, insertions: 105, deletions: 4));
      expect(commits[1].subject, 'feat: c');
      expect(commits[1].body, '');
      expect(commits[1].stat, (files: 1, insertions: 0, deletions: 1));
      expect(commits[2].body, '');
      expect(commits[2].stat, isNull);
      expect(parseCommits(''), isEmpty);
      expect(parseCommits('garbage'), isEmpty);
    });

    test('a message wrapped by hand reads one line a paragraph, its lists, '
        'code and trailers kept', () {
      expect(
        unwrapMessage(
          'The card made a strip\na few points tall.\n\n'
          '- one item\n  that goes on\n- another\n\n'
          'Run it so:\n\n    flutter test\n    flutter analyze\n\n'
          'Signed-off-by: A <a@b>\nReviewed-by: B <b@c>\n',
        ),
        'The card made a strip a few points tall.\n\n'
        '- one item that goes on\n- another\n\n'
        'Run it so:\n\n    flutter test\n    flutter analyze\n\n'
        'Signed-off-by: A <a@b>\nReviewed-by: B <b@c>',
      );
      expect(unwrapMessage(''), '');
    });

    test("a message's co-authors, by name, in its order", () {
      expect(
        coAuthorsOf(
          'Why.\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\n'
          'co-authored-by: Настя\nCo-Authored-By:   <a@b>\n',
        ),
        ['Claude Opus 5.5', 'Настя'],
      );
      expect(coAuthorsOf('Why. Co-Authored-By: no one'), isEmpty);
      expect(
        withoutCoAuthors(
          'Why.\n\nNot co-authored-by: anyone.\n\n'
          'Co-Authored-By: Claude <a@b>\nco-authored-by: Настя',
        ),
        'Why.\n\nNot co-authored-by: anyone.',
      );
    });

    test('a last commit, its subject whole', () {
      final read = parseLastCommit('abc1234\u00001700000000\u0000fix: a, b\n')!;
      expect(read.short, 'abc1234');
      expect(read.at, DateTime.fromMillisecondsSinceEpoch(1700000000000));
      expect(read.subject, 'fix: a, b');
      expect(parseLastCommit(''), isNull);
    });
  });

  final git = findGit();
  group('asked of git itself', () {
    late Directory temporary;
    late String project;
    late GitRunner run;

    Future<void> ok(List<String> arguments, String folder) async {
      final result = await Process.run(git!, [
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@t',
        ...arguments,
      ], workingDirectory: folder);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    setUp(() async {
      temporary = Directory.systemTemp.createTempSync('worktree_facts_test');
      project = '${temporary.resolveSymbolicLinksSync()}/p';
      Directory(project).createSync();
      run = gitRunner(git!);
      await ok(['init', '-q', '-b', 'main'], project);
      await ok(['commit', '-q', '--allow-empty', '-m', 'one'], project);
    });

    tearDown(() => temporary.deleteSync(recursive: true));

    test('commits of its own and of main', () async {
      final away = '${temporary.resolveSymbolicLinksSync()}/w';
      await ok(['worktree', 'add', '-q', '-b', 'w', away], project);
      expect(await commitsAgainst('refs/heads/main', folder: away, run: run), (
        ahead: 0,
        behind: 0,
      ));
      // Each with a change of its own: empty ones are one change to
      // `--cherry-pick`, and cancel out across the sides.
      Future<void> commit(String folder, String file, String subject) async {
        File('$folder/$file').writeAsStringSync(subject);
        await ok(['add', file], folder);
        await ok(['commit', '-q', '-m', subject], folder);
      }

      await commit(away, 'a.txt', 'mine');
      await commit(away, 'b.txt', 'mine too');
      await commit(project, 'c.txt', 'theirs');
      expect(await commitsAgainst('refs/heads/main', folder: away, run: run), (
        ahead: 2,
        behind: 1,
      ));
      final last = (await lastCommitIn(folder: away, run: run))!;
      expect(last.subject, 'mine too');
    }, tags: 'macos');

    test(
      'a commit main took by cherry-pick is not counted as its own',
      () async {
        final away = '${temporary.resolveSymbolicLinksSync()}/w';
        await ok(['worktree', 'add', '-q', '-b', 'w', away], project);
        File('$away/a.txt').writeAsStringSync('a');
        await ok(['add', 'a.txt'], away);
        await ok(['commit', '-q', '-m', 'mine'], away);
        await ok(['commit', '-q', '--allow-empty', '-m', 'theirs'], project);
        await ok(['cherry-pick', 'w'], project);
        expect(
          await commitsAgainst('refs/heads/main', folder: away, run: run),
          (ahead: 0, behind: 1),
        );
      },
      tags: 'macos',
    );

    group('removing a worktree', () {
      late String away;

      setUp(() async {
        away = '${temporary.resolveSymbolicLinksSync()}/w';
        await ok(['worktree', 'add', '-q', '-b', 'w', away], project);
      });

      Future<bool> branchThere(String name) async =>
          (await Process.run(git!, [
            'rev-parse',
            '--verify',
            '-q',
            'refs/heads/$name',
          ], workingDirectory: project)).exitCode ==
          0;

      Future<WorktreeRemoval> remove() => removeWorktree(
        away,
        branch: 'w',
        base: 'refs/heads/main',
        project: project,
        run: run,
      );

      Future<void> commitAway() async {
        File('$away/a.txt').writeAsStringSync('a');
        await ok(['add', 'a.txt'], away);
        await ok(['commit', '-q', '-m', 'mine'], away);
      }

      test('a clean one goes with its merged branch', () async {
        final removal = await remove();
        expect((removal as WorktreeRemoved).branchLeft, isNull);
        expect(Directory(away).existsSync(), isFalse);
        expect(await branchThere('w'), isFalse);
      }, tags: 'macos');

      test('one with a change stays, and says why', () async {
        File('$away/a.txt').writeAsStringSync('a');
        final removal = await remove();
        expect((removal as WorktreeNotRemoved).said, isNotEmpty);
        expect(Directory(away).existsSync(), isTrue);
        expect(await branchThere('w'), isTrue);
      }, tags: 'macos');

      test('a branch main took by cherry-pick goes too', () async {
        await commitAway();
        await ok(['commit', '-q', '--allow-empty', '-m', 'theirs'], project);
        await ok(['cherry-pick', 'w'], project);
        final removal = await remove();
        expect((removal as WorktreeRemoved).branchLeft, isNull);
        expect(await branchThere('w'), isFalse);
      }, tags: 'macos');

      test('a branch with work of its own stays', () async {
        await commitAway();
        final removal = await remove();
        expect((removal as WorktreeRemoved).branchLeft, 'w');
        expect(Directory(away).existsSync(), isFalse);
        expect(await branchThere('w'), isTrue);
      }, tags: 'macos');
    });

    test('recent commits, newest first, as many as asked', () async {
      for (final subject in ['two', 'three']) {
        await ok(['commit', '-q', '--allow-empty', '-m', subject], project);
      }
      File('$project/four.txt').writeAsStringSync('one\ntwo\n');
      await ok(['add', 'four.txt'], project);
      await ok(['commit', '-q', '-m', 'four', '-m', 'Why four.'], project);
      final commits = (await recentCommitsIn(
        folder: project,
        run: run,
        count: 3,
      ))!;
      expect(commits.map((commit) => commit.subject), ['four', 'three', 'two']);
      expect(commits.first.author, 't');
      expect(commits.first.hash, hasLength(40));
      expect(commits.first.hash, startsWith(commits.first.short));
      expect(commits.first.body, 'Why four.');
      expect(commits.first.refs, [(name: 'main', tag: false)]);
      expect(commits.first.stat, (files: 1, insertions: 2, deletions: 0));
      expect(commits[1].body, '');
      expect(commits[1].stat, isNull);
    }, tags: 'macos');

    test('a branch with no commit yet has none, and no refusal', () async {
      final fresh = '${temporary.resolveSymbolicLinksSync()}/fresh';
      Directory(fresh).createSync();
      await ok(['init', '-q', '-b', 'main'], fresh);
      expect(await recentCommitsIn(folder: fresh, run: run), isEmpty);
    }, tags: 'macos');

    test('a rename staged is one entry with its origin', () async {
      File('$project/old.txt').writeAsStringSync('the same text\n' * 20);
      await ok(['add', 'old.txt'], project);
      await ok(['commit', '-q', '-m', 'old'], project);
      await ok(['mv', 'old.txt', 'new.txt'], project);
      final entries = (await statusIn(folder: project, run: run))!;
      expect(entries, hasLength(1));
      expect(entries.single.path, 'new.txt');
      expect(entries.single.from, 'old.txt');
      expect(entries.single.sign, 'R');
    }, tags: 'macos');

    test('no upstream is no counts', () async {
      expect(
        await commitsAgainst('@{upstream}', folder: project, run: run),
        isNull,
      );
    }, tags: 'macos');

    test('changes, with the index left as it was', () async {
      File('$project/a.txt').writeAsStringSync('a');
      File('$project/c.txt').writeAsStringSync('c');
      await ok(['add', 'a.txt', 'c.txt'], project);
      await ok(['commit', '-q', '-m', 'a'], project);
      // Touched without a change: a status that may refresh the index
      // writes it now, and takes its lock to do so — the lock a commit of
      // an agent's needs in the same second.
      final touched = DateTime.now().add(const Duration(seconds: 5));
      File('$project/c.txt').setLastModifiedSync(touched);
      File('$project/a.txt').writeAsStringSync('changed');
      File('$project/b.txt').writeAsStringSync('new');
      final index = File('$project/.git/index');
      final before = index.readAsBytesSync();
      expect(
        await changesIn(folder: project, run: run),
        const WorktreeChanges(changed: 1, untracked: 1, paths: 2),
      );
      expect(index.readAsBytesSync(), before);
    }, tags: 'macos');
  }, skip: git == null ? 'no git on this machine' : false);
}
