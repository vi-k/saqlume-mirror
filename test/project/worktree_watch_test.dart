import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/worktree_facts.dart';
import 'package:saqlume/project/worktree_watch.dart';

void main() {
  late Directory temporary;
  late String project;
  late String near;
  late String far;

  /// A worktree entry [id] of the project at [path], as `git worktree add`
  /// leaves one.
  void entry(String id, String path) {
    final admin = '$project/.git/worktrees/$id';
    Directory(admin).createSync(recursive: true);
    File('$admin/gitdir').writeAsStringSync('$path/.git\n');
    File('$admin/HEAD').writeAsStringSync('ref: refs/heads/$id\n');
    Directory(path).createSync(recursive: true);
    File('$path/.git').writeAsStringSync('gitdir: $admin\n');
  }

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('worktree_watch_test');
    project = '${temporary.path}/p';
    near = '$project/.claude/worktrees/near';
    far = '${temporary.path}/far';
    Directory('$project/.git').createSync(recursive: true);
    File('$project/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    entry('near', near);
    entry('far', far);
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  /// The runs git was asked for, as `<folder> <first argument>…`, and how
  /// many were under way at once at most.
  late List<String> runs;
  late int most;
  late Map<String, StreamController<String>> watched;

  WorktreeWatch watch({bool git = true}) {
    runs = [];
    most = 0;
    watched = {};
    var going = 0;
    return WorktreeWatch(
      findGit: () => git ? '/opt/homebrew/bin/git' : null,
      runner: (_) => (arguments, {required folder}) async {
        runs.add('$folder ${arguments.join(' ')}');
        going++;
        if (going > most) most = going;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        going--;
        final said = switch (arguments.first) {
          'rev-list' => '1\t2\n',
          'status' => ' M a.dart\u0000?? b/\u0000',
          _ => 'abc1234\u00001700000000\u0000subject\n',
        };
        return ProcessResult(0, 0, said, '');
      },
      watch: (folder) => (watched[folder] = StreamController<String>()).stream,
    );
  }

  void touch(String path) => watched.entries
      .where((each) => path.startsWith(each.key))
      .reduce((a, b) => a.key.length > b.key.length ? a : b)
      .value
      .add(path);

  test('removes a checkout from the project, its branch against main, and '
      'reads the list again at once', () {
    fakeAsync((async) {
      final subject = watch();
      subject.follow(project);
      async.elapse(const Duration(seconds: 1));
      runs.clear();
      // As git leaves it once it removed the checkout.
      Directory('$project/.git/worktrees/near').deleteSync(recursive: true);
      Directory(near).deleteSync(recursive: true);
      WorktreeRemoval? removal;
      unawaited(subject.remove(near).then((said) => removal = said));
      async.elapse(const Duration(milliseconds: 100));
      expect(removal, isA<WorktreeRemoved>());
      expect(runs.take(2), [
        '$project worktree remove $near',
        '$project branch -d near',
      ]);
      expect(subject.worktrees!.map((each) => each.path), [project, far]);
      WorktreeRemoval? main = const WorktreeRemoved();
      unawaited(subject.remove(project).then((said) => main = said));
      async.elapse(const Duration(milliseconds: 100));
      expect(main, isNull);
      subject.dispose();
    });
  });

  test('forgets a checkout whose folder is gone, and only such a one', () {
    fakeAsync((async) {
      Directory(near).deleteSync(recursive: true);
      final subject = watch();
      subject.follow(project);
      async.elapse(const Duration(seconds: 1));
      runs.clear();
      WorktreeRemoval? there = const WorktreeRemoved();
      unawaited(subject.forget(far).then((said) => there = said));
      async.elapse(const Duration(milliseconds: 100));
      expect(there, isNull);
      expect(runs, isEmpty);

      WorktreeRemoval? forgotten;
      unawaited(subject.forget(near).then((said) => forgotten = said));
      async.elapse(const Duration(milliseconds: 100));
      expect(forgotten, isA<WorktreeRemoved>());
      expect(runs.first, '$project worktree remove $near');
      expect(runs.where((each) => each.contains(' branch ')), isEmpty);
      subject.dispose();
    });
  });

  test('follows a project: the list at once, git one run at a time after', () {
    fakeAsync((async) {
      final subject = watch();
      var told = 0;
      subject.addListener(() => told++);
      subject.follow(project);
      expect(told, 0);
      expect(subject.worktrees!.map((each) => each.path), [project, far, near]);
      async.elapse(const Duration(seconds: 1));
      expect(most, 1);
      expect(runs, [
        '$project rev-list --left-right --cherry-pick --count @{upstream}...HEAD',
        '$project status --porcelain=v1 -z --untracked-files=normal',
        '$far rev-list --left-right --cherry-pick --count refs/heads/main...HEAD',
        '$far status --porcelain=v1 -z --untracked-files=normal',
        '$near rev-list --left-right --cherry-pick --count refs/heads/main...HEAD',
        '$near status --porcelain=v1 -z --untracked-files=normal',
      ]);
      expect(subject.factsOf(near).commits, (ahead: 2, behind: 1));
      expect(subject.factsOf(near).changes!.paths, 2);
      expect(told, greaterThan(0));
      // The project's folder holds the near one; the far one is its own.
      expect(watched.keys.toSet(), {project, far});
      subject.dispose();
    });
  });

  test("a change in a checkout asks its changes once it is quiet, and not "
      "sooner than the spacing after", () {
    fakeAsync((async) {
      final subject = watch()..follow(project);
      // Past the spacing of the first asking, made on following.
      async.elapse(const Duration(seconds: 15));
      runs.clear();
      touch('$near/build/a.o');
      async.elapse(const Duration(milliseconds: 1500));
      touch('$near/build/b.o');
      async.elapse(const Duration(milliseconds: 1500));
      expect(runs, isEmpty);
      async.elapse(const Duration(seconds: 1));
      expect(runs, ['$near status --porcelain=v1 -z --untracked-files=normal']);
      // Ten seconds from that asking, however quiet the folder is sooner.
      runs.clear();
      async.elapse(const Duration(seconds: 1));
      touch('$near/lib/c.dart');
      async.elapse(const Duration(seconds: 3));
      expect(runs, isEmpty);
      async.elapse(const Duration(seconds: 6));
      expect(runs, ['$near status --porcelain=v1 -z --untracked-files=normal']);
      subject.dispose();
    });
  });

  test('a change in the main checkout is its own, not a nested one', () {
    fakeAsync((async) {
      final subject = watch()..follow(project);
      async.elapse(const Duration(seconds: 15));
      runs.clear();
      touch('$near/lib/x.dart');
      async.elapse(const Duration(seconds: 3));
      expect(runs, ['$near status --porcelain=v1 -z --untracked-files=normal']);
      runs.clear();
      touch('$project/lib/main.dart');
      touch('$far/x');
      async.elapse(const Duration(seconds: 3));
      expect(runs.toSet(), {
        '$project status --porcelain=v1 -z --untracked-files=normal',
        '$far status --porcelain=v1 -z --untracked-files=normal',
      });
      subject.dispose();
    });
  });

  test('a change of the shared git directory reads the list again and '
      'counts everyone, once a settle', () {
    fakeAsync((async) {
      final subject = watch()..follow(project);
      async.elapse(const Duration(seconds: 15));
      runs.clear();
      entry('new', '${temporary.path}/new');
      touch('$project/.git/worktrees/new/HEAD');
      touch('$project/.git/refs/heads/new');
      expect(subject.worktrees, hasLength(3));
      async.elapse(const Duration(seconds: 2));
      expect(subject.worktrees, hasLength(4));
      expect(runs.where((run) => run.contains('rev-list')), hasLength(4));
      expect(
        runs,
        contains(
          '${temporary.path}/new status --porcelain=v1 -z --untracked-files=normal',
        ),
      );
      expect(watched.keys, contains('${temporary.path}/new'));
      subject.dispose();
    });
  });

  test("a checkout's index is in the shared directory: a commit there asks "
      'its changes', () {
    fakeAsync((async) {
      final subject = watch()..follow(project);
      async.elapse(const Duration(seconds: 15));
      runs.clear();
      touch('$project/.git/worktrees/far/index');
      async.elapse(const Duration(seconds: 3));
      expect(
        runs,
        contains('$far status --porcelain=v1 -z --untracked-files=normal'),
      );
      expect(runs.where((run) => run.contains('status')), hasLength(1));
      subject.dispose();
    });
  });

  test('a card asks now, the last commit too', () {
    fakeAsync((async) {
      final subject = watch()..follow(project);
      async.elapse(const Duration(seconds: 1));
      runs.clear();
      subject.ask(far);
      async.elapse(const Duration(milliseconds: 100));
      expect(runs, [
        '$far status --porcelain=v1 -z --untracked-files=normal',
        '$far log -1 --format=%h%x00%ct%x00%s',
      ]);
      expect(subject.factsOf(far).last!.subject, 'subject');
      subject.dispose();
    });
  });

  test('another project drops what git says of the first', () {
    fakeAsync((async) {
      final subject = watch()..follow(project);
      async.elapse(const Duration(milliseconds: 5));
      subject.follow(null);
      async.elapse(const Duration(seconds: 1));
      expect(subject.worktrees, isNull);
      expect(subject.factsOf(project).commits, isNull);
      expect(runs, hasLength(1));
      expect(watched.values.every((each) => !each.hasListener), isTrue);
      subject.dispose();
    });
  });

  test('without git the list stands and nothing is run', () {
    fakeAsync((async) {
      final subject = watch(git: false)..follow(project);
      async.elapse(const Duration(seconds: 1));
      expect(subject.gitFound, isFalse);
      expect(subject.worktrees, hasLength(3));
      expect(runs, isEmpty);
      subject.dispose();
    });
  });

  test('a folder outside git has no list', () {
    fakeAsync((async) {
      final plain = '${temporary.path}/plain';
      Directory(plain).createSync();
      final subject = watch()..follow(plain);
      async.elapse(const Duration(seconds: 1));
      expect(subject.worktrees, isNull);
      expect(runs, isEmpty);
      subject.dispose();
    });
  });

  test('again, a repository made in the same folder is followed, git looked '
      'for anew', () {
    fakeAsync((async) {
      final plain = '${temporary.path}/plain';
      Directory(plain).createSync();
      var git = false;
      final asked = <String>[];
      var told = 0;
      final subject = WorktreeWatch(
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
      expect(subject.worktrees, isNull);

      Directory('$plain/.git').createSync();
      File('$plain/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
      git = true;
      subject.follow(plain);
      expect(subject.worktrees, isNull, reason: 'the same folder is not read');
      subject.again();
      expect(subject.worktrees?.single.branch, 'main');
      expect(told, 1);
      async.elapse(const Duration(seconds: 1));
      expect(asked, contains('$plain status'));
      subject.dispose();
    });
  });
}
