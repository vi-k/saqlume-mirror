import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/worktree_facts.dart';
import 'package:saqlume/project/worktree_list.dart';

void main() {
  late Directory temporary;
  late String disk;

  setUp(() {
    // Resolved: the temporary folder of macOS is under a link, and git
    // writes the resolved path into a worktree's files.
    temporary = Directory.systemTemp
        .createTempSync('worktree_list_test')
        .absolute;
    disk = temporary.resolveSymbolicLinksSync();
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  String folder(String path) {
    Directory(path).createSync(recursive: true);
    return path;
  }

  group('read from the files git leaves', () {
    /// A main checkout with `.git/HEAD` saying [head].
    String main(String name, {String head = 'ref: refs/heads/main'}) {
      final path = folder('$disk/$name');
      folder('$path/.git');
      File('$path/.git/HEAD').writeAsStringSync('$head\n');
      return path;
    }

    /// A worktree entry [id] of [main] whose folder is [path], as `git
    /// worktree add` writes one.
    String entry(
      String main,
      String id,
      String path, {
      String head = 'ref: refs/heads/feature',
      bool make = true,
      String? gitdir,
    }) {
      final admin = folder('$main/.git/worktrees/$id');
      File('$admin/gitdir').writeAsStringSync('${gitdir ?? '$path/.git'}\n');
      File('$admin/HEAD').writeAsStringSync('$head\n');
      File('$admin/commondir').writeAsStringSync('../..\n');
      if (make) {
        folder(path);
        File('$path/.git').writeAsStringSync('gitdir: $admin\n');
      }
      return admin;
    }

    test('a folder outside git has no list', () {
      expect(worktreesOf(folder('$disk/plain')), isNull);
    });

    test('a checkout with no worktrees is its own one', () {
      final project = main('solo');
      expect(worktreesOf(project), [
        Worktree(
          path: project,
          gitDir: '$project/.git',
          branch: 'main',
          touched: File('$project/.git/HEAD').lastModifiedSync(),
        ),
      ]);
    });

    test('the main checkout first, then the entries by name, wherever their '
        'folders are', () {
      final project = main('saqlume');
      entry(project, 'zeta', '$project/.claude/worktrees/zeta');
      entry(
        project,
        'alpha',
        '$disk/elsewhere/alpha',
        head: 'ref: refs/heads/a',
      );
      final list = worktreesOf(project)!;
      expect(list.map((worktree) => worktree.path), [
        project,
        '$disk/elsewhere/alpha',
        '$project/.claude/worktrees/zeta',
      ]);
      expect(list.map((worktree) => worktree.id), [null, 'alpha', 'zeta']);
      expect(list.map((worktree) => worktree.branch), ['main', 'a', 'feature']);
      expect(list[1].gitDir, '$project/.git/worktrees/alpha');
      expect(list.first.isMain, isTrue);
      expect(list[1].isMain, isFalse);
    });

    test('a detached head names its commit, whole', () {
      final project = main('detached', head: 'a' * 40);
      entry(project, 'w', '$disk/w', head: 'b' * 40);
      final list = worktreesOf(project)!;
      expect(list.first.branch, isNull);
      expect(list.first.commit, 'a' * 40);
      expect(list.last.commit, 'b' * 40);
    });

    test("git last touched an entry when the newest of its HEAD, index and "
        "reflog changed", () {
      final project = main('touched');
      final admin = entry(project, 'w', '$disk/w');
      final at = DateTime(2026, 11, 5, 10);
      File('$admin/HEAD').setLastModifiedSync(at);
      expect(worktreesOf(project)![1].touched, at);
      File('$admin/index')
        ..writeAsStringSync('')
        ..setLastModifiedSync(at.add(const Duration(minutes: 5)));
      folder('$admin/logs');
      File('$admin/logs/HEAD')
        ..writeAsStringSync('')
        ..setLastModifiedSync(at.add(const Duration(minutes: 9)));
      expect(
        worktreesOf(project)![1].touched,
        at.add(const Duration(minutes: 9)),
      );
    });

    test('a lock says its reason, an empty one too', () {
      final project = main('locks');
      final reasoned = entry(project, 'r', '$disk/r');
      File('$reasoned/locked').writeAsStringSync('on a stick\n');
      final bare = entry(project, 'b', '$disk/b');
      File('$bare/locked').writeAsStringSync('');
      entry(project, 'u', '$disk/u');
      final list = worktreesOf(project)!;
      expect(list.map((worktree) => worktree.locked), [
        null,
        '',
        'on a stick',
        null,
      ]);
    });

    test('an entry whose folder is gone is missing; one with no gitdir is not '
        'listed', () {
      final project = main('gone');
      entry(project, 'gone', '$disk/away', make: false);
      folder('$project/.git/worktrees/broken');
      final list = worktreesOf(project)!;
      expect(list.map((worktree) => worktree.id), [null, 'gone']);
      expect(list.last.missing, isTrue);
      expect(list.first.missing, isFalse);
    });

    test('a relative gitdir is read against the entry', () {
      final project = main('relative');
      final admin = entry(
        project,
        'w',
        '$project/.claude/worktrees/w',
        gitdir: '../../../.claude/worktrees/w/.git',
      );
      expect(admin, '$project/.git/worktrees/w');
      expect(worktreesOf(project)!.last.path, '$project/.claude/worktrees/w');
    });

    test('a checkout whose .git is a file is no project of its own', () {
      final path = folder('$disk/sub');
      File('$path/.git').writeAsStringSync('gitdir: ../elsewhere\n');
      expect(worktreesOf(path), isNull);
    });
  });

  group('what a checkout is in the middle of', () {
    late String gitDir;
    setUp(() => gitDir = folder('$disk/g'));

    test('nothing', () => expect(operationIn(gitDir), isNull));

    for (final (file, operation, directory) in [
      ('rebase-merge', WorktreeOperation.rebase, true),
      ('rebase-apply', WorktreeOperation.rebase, true),
      ('MERGE_HEAD', WorktreeOperation.merge, false),
      ('CHERRY_PICK_HEAD', WorktreeOperation.cherryPick, false),
      ('REVERT_HEAD', WorktreeOperation.revert, false),
      ('BISECT_LOG', WorktreeOperation.bisect, false),
    ]) {
      test('$file is a ${operation.name}', () {
        if (directory) {
          folder('$gitDir/$file');
        } else {
          File('$gitDir/$file').writeAsStringSync('x\n');
        }
        expect(operationIn(gitDir), operation);
      });
    }
  });

  group('how far a rebase has gone', () {
    late String gitDir;
    setUp(() => gitDir = folder('$disk/g'));

    test('none without a rebase', () => expect(rebaseStepIn(gitDir), isNull));

    test('a rebase of the merge kind counts by msgnum and end', () {
      folder('$gitDir/rebase-merge');
      File('$gitDir/rebase-merge/msgnum').writeAsStringSync('3\n');
      File('$gitDir/rebase-merge/end').writeAsStringSync('7\n');
      expect(rebaseStepIn(gitDir), (done: 3, all: 7));
    });

    test('one of the apply kind by next and last', () {
      folder('$gitDir/rebase-apply');
      File('$gitDir/rebase-apply/next').writeAsStringSync('2\n');
      File('$gitDir/rebase-apply/last').writeAsStringSync('5\n');
      expect(rebaseStepIn(gitDir), (done: 2, all: 5));
    });

    test('a rebase whose numbers are not written yet has no step', () {
      folder('$gitDir/rebase-merge');
      expect(rebaseStepIn(gitDir), isNull);
      File('$gitDir/rebase-merge/msgnum').writeAsStringSync('x\n');
      File('$gitDir/rebase-merge/end').writeAsStringSync('7\n');
      expect(rebaseStepIn(gitDir), isNull);
    });
  });

  group('the stash', () {
    test('none without its log', () {
      expect(stashCountOf(folder('$disk/p')), 0);
    });

    test('an entry to each line of its log', () {
      final project = folder('$disk/p');
      folder('$project/.git/logs/refs');
      File('$project/.git/logs/refs/stash').writeAsStringSync(
        '0000 1111 t <t@t> 1700000000 +0500\tWIP on main: one\n'
        '1111 2222 t <t@t> 1700000001 +0500\tOn main: two\n',
      );
      expect(stashCountOf(project), 2);
    });
  });

  final git = findGit();
  group('against what git itself lists', () {
    Future<String> run(List<String> arguments, String folder) async {
      final result = await Process.run(
        git!,
        arguments,
        workingDirectory: folder,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return '${result.stdout}';
    }

    test('the same checkouts, in the same order', () async {
      final project = folder('$disk/real');
      await run(['init', '-q', '-b', 'main'], project);
      await run([
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@t',
        'commit',
        '-q',
        '--allow-empty',
        '-m',
        'one',
      ], project);
      await run([
        'worktree',
        'add',
        '-q',
        '-b',
        'worktree-near',
        '.claude/worktrees/near',
      ], project);
      await run(['worktree', 'add', '-q', '-b', 'far', '$disk/far'], project);
      await run(['worktree', 'add', '-q', '--detach', '$disk/loose'], project);
      await run(['worktree', 'lock', '--reason', 'kept', '$disk/far'], project);
      final said = await run(['worktree', 'list', '--porcelain'], project);
      final listed = [
        for (final line in said.split('\n'))
          if (line.startsWith('worktree ')) line.substring('worktree '.length),
      ];
      final read = worktreesOf(project)!;
      expect(read.map((worktree) => worktree.path), listed);
      expect(read.map((worktree) => worktree.branch), [
        'main',
        'far',
        null,
        'worktree-near',
      ]);
      expect(read[1].locked, 'kept');
      expect(read[2].commit, hasLength(40));
    }, tags: 'macos');

    test('the stash counts what git stash list lists', () async {
      final project = folder('$disk/stashed');
      Future<void> said(List<String> arguments) => run([
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@t',
        ...arguments,
      ], project);
      await run(['init', '-q', '-b', 'main'], project);
      File('$project/a.txt').writeAsStringSync('a');
      await said(['add', 'a.txt']);
      await said(['commit', '-q', '-m', 'one']);
      expect(stashCountOf(project), 0);
      for (final text in ['b', 'c', 'd']) {
        File('$project/a.txt').writeAsStringSync(text);
        await said(['stash', 'push', '-q']);
      }
      await said(['stash', 'drop', '-q']);
      final listed = await run(['stash', 'list'], project);
      expect(stashCountOf(project), listed.trim().split('\n').length);
      expect(stashCountOf(project), 2);
    }, tags: 'macos');

    test('a rebase stopped on a conflict says its step', () async {
      final project = folder('$disk/rebased');
      Future<void> said(List<String> arguments) => run([
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@t',
        ...arguments,
      ], project);
      await run(['init', '-q', '-b', 'main'], project);
      File('$project/a.txt').writeAsStringSync('base');
      await said(['add', 'a.txt']);
      await said(['commit', '-q', '-m', 'base']);
      await said(['checkout', '-q', '-b', 'side']);
      for (final text in ['side 1', 'side 2']) {
        File('$project/a.txt').writeAsStringSync(text);
        await said(['commit', '-q', '-am', text]);
      }
      await said(['checkout', '-q', 'main']);
      File('$project/a.txt').writeAsStringSync('main');
      await said(['commit', '-q', '-am', 'main']);
      await said(['checkout', '-q', 'side']);
      final stopped = await Process.run(git!, [
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@t',
        'rebase',
        'main',
      ], workingDirectory: project);
      expect(stopped.exitCode, isNot(0));
      expect(operationIn('$project/.git'), WorktreeOperation.rebase);
      expect(rebaseStepIn('$project/.git'), (done: 1, all: 2));
    }, tags: 'macos');
  }, skip: git == null ? 'no git on this machine' : false);

  test("a remote's address leads to its page on GitHub, by https or ssh", () {
    for (final address in [
      'https://github.com/vi-k/saqlume.git',
      'https://github.com/vi-k/saqlume',
      'https://token@github.com/vi-k/saqlume.git',
      'git@github.com:vi-k/saqlume.git',
      'ssh://git@github.com/vi-k/saqlume.git',
    ]) {
      expect(repoPage(address), (
        host: RepoHost.gitHub,
        url: 'https://github.com/vi-k/saqlume',
      ));
    }
    expect(repoPage('git@github.com:vi-k/saqlume/more.git'), isNull);
    expect(repoPage('git@bitbucket.org:vi-k/saqlume.git'), isNull);
    expect(repoPage('/Users/someone/saqlume'), isNull);
  });

  /// The owner's word of 2026-11-09, «можем ли мы открывать коммит ещё и
  /// в GitLab?».
  test("a remote's address leads to its page on GitLab, its own server's "
      'too, and a commit to its page there', () {
    for (final address in [
      'https://gitlab.com/group/sub/saqlume.git',
      'git@gitlab.com:group/sub/saqlume.git',
      'ssh://git@gitlab.com:2222/group/sub/saqlume.git',
    ]) {
      expect(repoPage(address), (
        host: RepoHost.gitLab,
        url: 'https://gitlab.com/group/sub/saqlume',
      ));
    }
    expect(repoPage('https://gitlab.example.com:8443/team/app.git'), (
      host: RepoHost.gitLab,
      url: 'https://gitlab.example.com:8443/team/app',
    ));
    expect(repoPage('git@mygitlab.example.com:team/app.git'), isNull);
    expect(
      commitPage((host: RepoHost.gitLab, url: 'https://gitlab.com/a/b'), 'f0'),
      'https://gitlab.com/a/b/-/commit/f0',
    );
    expect(
      commitPage((host: RepoHost.gitHub, url: 'https://github.com/a/b'), 'f0'),
      'https://github.com/a/b/commit/f0',
    );
  });

  test("the page comes from origin's address in .git/config", () {
    final project = Directory.systemTemp.createTempSync('github-page').path;
    addTearDown(() => Directory(project).deleteSync(recursive: true));
    expect(repoPageOf(project), isNull);
    Directory('$project/.git').createSync();
    File('$project/.git/config').writeAsStringSync(
      '[core]\n\tbare = false\n'
      '[remote "upstream"]\n\turl = git@github.com:other/fork.git\n'
      '[remote "origin"]\n\turl = https://github.com/vi-k/saqlume.git\n'
      '\tfetch = +refs/heads/*:refs/remotes/origin/*\n',
    );
    expect(repoPageOf(project), (
      host: RepoHost.gitHub,
      url: 'https://github.com/vi-k/saqlume',
    ));
  });

  // Task 41: a project published after the window opened.
  test('a view has the page once the address is written, and reads no more '
      'than changed', () {
    final project = Directory.systemTemp.createTempSync('repo-pages').path;
    addTearDown(() => Directory(project).deleteSync(recursive: true));
    final pages = RepoPages();
    expect(pages.of(project), isNull);
    Directory('$project/.git').createSync();
    final config = File('$project/.git/config')
      ..writeAsStringSync('[core]\n\tbare = false\n');
    expect(pages.of(project), isNull);
    config.writeAsStringSync(
      '[remote "origin"]\n\turl = git@gitlab.com:team/app.git\n',
    );
    final page = pages.of(project);
    expect(page, (host: RepoHost.gitLab, url: 'https://gitlab.com/team/app'));
    expect(identical(pages.of(project), page), isTrue);
    config.deleteSync();
    expect(pages.of(project), isNull);
  });
}
