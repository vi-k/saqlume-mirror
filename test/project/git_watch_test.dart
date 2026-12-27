import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/git_watch.dart';
import 'package:saqlume/project/worktree_facts.dart' show commitFormat;
import 'package:saqlume/project/worktree_list.dart';

void main() {
  late Directory temporary;
  late String project;
  late String near;
  late String other;

  /// The branch's commits, newest first, by their subjects; null for the
  /// one commit every `log` says.
  List<String>? history;

  /// A worktree entry [id] of the project at [path], as `git worktree add`
  /// leaves one.
  void entry(String id, String path) {
    final admin = '$project/.git/worktrees/$id';
    Directory(admin).createSync(recursive: true);
    File('$admin/gitdir').writeAsStringSync('$path/.git\n');
    File('$admin/HEAD').writeAsStringSync('ref: refs/heads/worktree-$id\n');
    File('$admin/commondir').writeAsStringSync('../..\n');
    Directory(path).createSync(recursive: true);
    File('$path/.git').writeAsStringSync('gitdir: $admin\n');
  }

  setUp(() {
    history = null;
    temporary = Directory.systemTemp.createTempSync('git_watch_test');
    project = '${temporary.resolveSymbolicLinksSync()}/p';
    near = '$project/.claude/worktrees/near';
    other = '$project/.claude/worktrees/other';
    Directory('$project/.git').createSync(recursive: true);
    File('$project/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    entry('near', near);
    entry('other', other);
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  /// The runs git was asked for, as `<folder> <first argument>…`, and how
  /// many were under way at once at most.
  late List<String> runs;
  late int most;
  late Map<String, StreamController<String>> watched;

  /// What `log` says of [history] for [arguments]: `-n` of them past
  /// `--skip`.
  String logOf(List<String> arguments) {
    final count = int.parse(arguments[arguments.indexOf('-n') + 1]);
    final skip =
        [
          for (final argument in arguments)
            if (argument.startsWith('--skip='))
              int.parse(argument.substring(7)),
        ].firstOrNull ??
        0;
    return [
      for (final subject in history!.skip(skip).take(count))
        '\u001e${subject.padLeft(40, '0')}\u001f${subject.padLeft(7, '0')}'
            '\u001f1700000000\u001ft\u001f\u001f$subject\u001f\n',
    ].join();
  }

  GitWatch watch({bool git = true, bool upstream = false, int page = 5}) {
    runs = [];
    most = 0;
    watched = {};
    var going = 0;
    return GitWatch(
      findGit: () => git ? '/opt/homebrew/bin/git' : null,
      runner: (_) => (arguments, {required folder}) async {
        runs.add('$folder ${arguments.join(' ')}');
        going++;
        if (going > most) most = going;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        going--;
        if (arguments.first == 'rev-list' &&
            arguments.last.startsWith('@{upstream}') &&
            !upstream) {
          return ProcessResult(0, 128, '', 'fatal: no upstream');
        }
        final said = switch (arguments.first) {
          'rev-list' => '3\t1\n',
          'status' => ' M a.dart\u0000?? b/\u0000',
          'log' when history != null => logOf(arguments),
          _ =>
            '\u001e${'a' * 40}\u001fa123456\u001f1700000000\u001ft\u001f'
                '\u001fone\u001f\n',
        };
        return ProcessResult(0, 0, said, '');
      },
      watch: (folder) => (watched[folder] = StreamController<String>()).stream,
      page: page,
    );
  }

  /// [path] said to the watch of the folder it is in.
  void touch(String path) => watched.entries
      .where((each) => path.startsWith('${each.key}/') || path == each.key)
      .reduce((a, b) => a.key.length > b.key.length ? a : b)
      .value
      .add(path);

  /// The kinds of the runs since [runs] was last cleared.
  List<String> kinds() => [
    for (final run in runs) run.split(' ').skip(1).take(1).join(),
  ];

  test('follows the checkout of a folder: its branch, its commits against '
      "main's branch and its upstream, its changes and its last commits, "
      'one run at a time', () {
    fakeAsync((async) {
      final subject = watch();
      subject.follow('$near/lib');
      expect(subject.checkout?.path, near);
      expect(subject.checkout?.branch, 'worktree-near');
      expect(subject.main?.path, project);
      async.elapse(const Duration(seconds: 1));
      expect(runs, [
        '$near rev-list --left-right --cherry-pick --count '
            'refs/heads/main...HEAD',
        '$near rev-list --left-right --cherry-pick --count @{upstream}...HEAD',
        '$near status --porcelain=v1 -z --untracked-files=normal',
        '$near log -n 5 --shortstat --format=$commitFormat',
      ]);
      expect(most, 1);
      final facts = subject.facts;
      expect(facts.base, (ahead: 1, behind: 3));
      expect(facts.upstream, isNull);
      expect(facts.status!.map((entry) => entry.path), ['a.dart', 'b/']);
      expect(facts.commits!.single.subject, 'one');
      expect(facts.operation, isNull);
      expect(facts.stash, 0);
      subject.dispose();
    });
  });

  test('the main checkout counts against its upstream alone', () {
    fakeAsync((async) {
      final subject = watch(upstream: true);
      subject.follow(project);
      async.elapse(const Duration(seconds: 1));
      expect(kinds(), ['rev-list', 'status', 'log']);
      expect(runs.first, contains('@{upstream}...HEAD'));
      expect(subject.facts.base, isNull);
      expect(subject.facts.upstream, (ahead: 1, behind: 3));
      subject.dispose();
    });
  });

  test('a folder outside git has no checkout and asks nothing', () {
    fakeAsync((async) {
      final outside = '${temporary.resolveSymbolicLinksSync()}/plain';
      Directory(outside).createSync();
      final subject = watch();
      subject.follow(outside);
      async.elapse(const Duration(seconds: 1));
      expect(subject.folder, outside);
      expect(subject.checkout, isNull);
      expect(runs, isEmpty);
      subject.dispose();
    });
  });

  test('again, a repository made in the same folder is followed, git looked '
      'for anew', () {
    fakeAsync((async) {
      final plain = '${temporary.resolveSymbolicLinksSync()}/plain';
      Directory(plain).createSync();
      var git = false;
      final asked = <String>[];
      var told = 0;
      final subject = GitWatch(
        findGit: () => git ? '/opt/homebrew/bin/git' : null,
        runner: (_) => (arguments, {required folder}) async {
          asked.add('$folder ${arguments.first}');
          return ProcessResult(0, 0, '', '');
        },
        watch: (_) => const Stream<String>.empty(),
      )..addListener(() => told++);
      subject.again();
      expect(told, 0, reason: 'it follows nothing');
      subject.follow(plain);
      expect(subject.checkout, isNull);

      Directory('$plain/.git').createSync();
      File('$plain/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
      git = true;
      subject.follow(plain);
      expect(subject.checkout, isNull, reason: 'the same folder is not read');
      subject.again();
      expect(subject.checkout?.branch, 'main');
      expect(told, 1);
      async.elapse(const Duration(seconds: 1));
      expect(asked, contains('$plain status'));
      subject.dispose();
    });
  });

  test('without git the files still say the operation and the stash', () {
    fakeAsync((async) {
      Directory('$project/.git/worktrees/near/rebase-merge').createSync();
      File('$project/.git/worktrees/near/rebase-merge/msgnum')
          .writeAsStringSync('2\n');
      File('$project/.git/worktrees/near/rebase-merge/end')
          .writeAsStringSync('4\n');
      Directory('$project/.git/logs/refs').createSync(recursive: true);
      File('$project/.git/logs/refs/stash').writeAsStringSync('a\nb\n');
      final subject = watch(git: false);
      subject.follow(near);
      async.elapse(const Duration(seconds: 1));
      expect(subject.gitFound, isFalse);
      expect(runs, isEmpty);
      expect(subject.facts.operation, WorktreeOperation.rebase);
      expect(subject.facts.step, (done: 2, all: 4));
      expect(subject.facts.stash, 2);
      expect(subject.facts.status, isNull);
      subject.dispose();
    });
  });

  test('an edit in the folder asks its changes once it is quiet, and not '
      'twice within the spacing', () {
    fakeAsync((async) {
      final subject = watch();
      subject.follow(near);
      // Past the spacing of the first asking.
      async.elapse(const Duration(seconds: 11));
      runs.clear();
      touch('$near/lib/a.dart');
      async.elapse(const Duration(seconds: 1));
      touch('$near/lib/a.dart');
      async.elapse(const Duration(milliseconds: 1900));
      expect(runs, isEmpty);
      async.elapse(const Duration(milliseconds: 200));
      expect(kinds(), ['status']);
      runs.clear();
      touch('$near/lib/b.dart');
      async.elapse(const Duration(seconds: 5));
      expect(runs, isEmpty);
      async.elapse(const Duration(seconds: 6));
      expect(kinds(), ['status']);
      subject.dispose();
    });
  });

  test('a ref moving reads the branch and the commits again, once a settle; '
      "another worktree's files ask nothing", () {
    fakeAsync((async) {
      final subject = watch();
      subject.follow(near);
      async.elapse(const Duration(seconds: 1));
      runs.clear();
      touch('$project/.git/worktrees/other/HEAD');
      touch('$project/.git/worktrees/other/index');
      touch('$project/.git/objects/ab/cdef');
      async.elapse(const Duration(seconds: 3));
      expect(runs, isEmpty);

      File('$project/.git/worktrees/near/HEAD')
          .writeAsStringSync('ref: refs/heads/renamed\n');
      touch('$project/.git/refs/heads/main');
      touch('$project/.git/worktrees/near/HEAD');
      async.elapse(const Duration(milliseconds: 1100));
      expect(subject.checkout?.branch, 'renamed');
      expect(kinds(), ['rev-list', 'rev-list', 'log']);
      subject.dispose();
    });
  });

  test("its own index moving asks its changes, as a commit or an add there "
      'changes them', () {
    fakeAsync((async) {
      final subject = watch();
      subject.follow(near);
      async.elapse(const Duration(seconds: 11));
      runs.clear();
      touch('$project/.git/worktrees/near/index');
      async.elapse(const Duration(seconds: 3));
      expect(kinds(), containsAll(['status', 'log']));
      subject.dispose();
    });
  });

  test('the stash and an operation are read again as git writes them', () {
    fakeAsync((async) {
      final subject = watch();
      subject.follow(near);
      async.elapse(const Duration(seconds: 1));
      var told = 0;
      subject.addListener(() => told++);
      Directory('$project/.git/logs/refs').createSync(recursive: true);
      File('$project/.git/logs/refs/stash').writeAsStringSync('a\n');
      File('$project/.git/worktrees/near/MERGE_HEAD').writeAsStringSync('x\n');
      touch('$project/.git/logs/refs/stash');
      touch('$project/.git/worktrees/near/MERGE_HEAD');
      async.elapse(const Duration(seconds: 2));
      expect(subject.facts.stash, 1);
      expect(subject.facts.operation, WorktreeOperation.merge);
      expect(told, greaterThan(0));
      subject.dispose();
    });
  });

  test('following another folder drops what git says of the one before', () {
    fakeAsync((async) {
      final subject = watch();
      subject.follow(near);
      async.elapse(const Duration(milliseconds: 5));
      subject.follow(other);
      async.elapse(const Duration(seconds: 1));
      expect(subject.checkout?.path, other);
      expect(runs.where((run) => run.startsWith('$near ')), hasLength(1));
      expect(runs.where((run) => run.startsWith('$other ')), hasLength(4));
      expect(subject.facts.commits, isNotNull);
      expect(watched.keys, containsAll([other, '$project/.git']));
      subject.follow(null);
      expect(subject.checkout, isNull);
      expect(subject.facts.status, isNull);
      subject.dispose();
    });
  });

  test('the same folder again asks nothing more', () {
    fakeAsync((async) {
      final subject = watch();
      subject.follow(near);
      async.elapse(const Duration(seconds: 1));
      runs.clear();
      subject.follow(near);
      async.elapse(const Duration(seconds: 1));
      expect(runs, isEmpty);
      subject.dispose();
    });
  });

  /// The owner's word of 2026-11-09: «коммиты позже станут графом, но уже
  /// сейчас выводи их тоже без ограничений, но также с ленивой подгрузкой».
  group('the commits come a page at a time', () {
    List<String> subjects(GitWatch subject) => [
      for (final commit in subject.facts.commits!) commit.subject,
    ];

    test('the first page first, the next one when asked, and none past the '
        'last', () {
      fakeAsync((async) {
        history = [for (var i = 120; i > 0; i--) 'c$i'];
        final subject = watch(page: 50);
        subject.follow(near);
        async.elapse(const Duration(seconds: 1));
        expect(subjects(subject), history!.take(50));
        expect(subject.facts.allCommits, isFalse);

        runs.clear();
        subject.moreCommits();
        async.elapse(const Duration(seconds: 1));
        expect(
          runs.single,
          endsWith('log -n 50 --skip=50 --shortstat --format=$commitFormat'),
        );
        expect(subjects(subject), history!.take(100));
        expect(subject.facts.allCommits, isFalse);

        subject.moreCommits();
        async.elapse(const Duration(seconds: 1));
        expect(subjects(subject), history);
        expect(subject.facts.allCommits, isTrue);

        runs.clear();
        subject.moreCommits();
        async.elapse(const Duration(seconds: 1));
        expect(runs, isEmpty);
        subject.dispose();
      });
    });

    test('asked twice before git answers, the next page is asked once', () {
      fakeAsync((async) {
        history = [for (var i = 120; i > 0; i--) 'c$i'];
        final subject = watch(page: 50);
        subject.follow(near);
        async.elapse(const Duration(seconds: 1));
        runs.clear();
        subject.moreCommits();
        subject.moreCommits();
        async.elapse(const Duration(seconds: 1));
        expect(runs, hasLength(1));
        expect(subject.facts.commits, hasLength(100));
        subject.dispose();
      });
    });

    test('a ref moving asks the first page again and keeps the pages read '
        'under it', () {
      fakeAsync((async) {
        history = [for (var i = 120; i > 0; i--) 'c$i'];
        final subject = watch(page: 50);
        subject.follow(near);
        async.elapse(const Duration(seconds: 1));
        subject.moreCommits();
        async.elapse(const Duration(seconds: 1));

        history = ['c122', 'c121', ...history!];
        runs.clear();
        touch('$project/.git/refs/heads/worktree-near');
        async.elapse(const Duration(seconds: 2));
        expect(runs.where((run) => run.contains(' log ')), hasLength(1));
        expect(subjects(subject), history!.take(102));
        expect(subject.facts.allCommits, isFalse);
        subject.dispose();
      });
    });

    test('a history written anew starts again from its first page', () {
      fakeAsync((async) {
        history = [for (var i = 120; i > 0; i--) 'c$i'];
        final subject = watch(page: 50);
        subject.follow(near);
        async.elapse(const Duration(seconds: 1));
        subject.moreCommits();
        async.elapse(const Duration(seconds: 1));

        history = [for (var i = 120; i > 0; i--) 'r$i'];
        touch('$project/.git/refs/heads/worktree-near');
        async.elapse(const Duration(seconds: 2));
        expect(subjects(subject), history!.take(50));
        subject.dispose();
      });
    });

    test('a branch shorter than a page has all its commits at once', () {
      fakeAsync((async) {
        history = ['c2', 'c1'];
        final subject = watch(page: 50);
        subject.follow(near);
        async.elapse(const Duration(seconds: 1));
        expect(subjects(subject), ['c2', 'c1']);
        expect(subject.facts.allCommits, isTrue);
        subject.dispose();
      });
    });
  });
}
