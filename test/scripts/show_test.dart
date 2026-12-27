import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'landing_repo.dart';

/// `scripts/show.sh` on a repository of the case's own (tasks 348, 350, 537
/// and 546).
/// The build, the two restarts and the queues are stand-ins: nothing of the
/// owner's window, helper, queues or `main` is reached.
void main() {
  const list = LandingRepo.list;
  const shown = ['build', 'helper', 'window', 'helper --register'];
  late LandingRepo repo;

  setUp(() {
    repo = LandingRepo();
    addTearDown(repo.dispose);
  });

  ProcessResult show([List<String> arguments = const []]) =>
      repo.run('show.sh', arguments);

  Future<LandingRun> begin([String? branch]) =>
      repo.start('show.sh', [?branch]);

  Future<void> ends(LandingRun run, int code) async {
    expect(await run.process.exitCode, code, reason: run.output);
  }

  /// A branch of a document alone: nothing of it is checked.
  void document(String name) => repo.branch(name, {'docs/$name.md': name});

  /// Nothing of a show is left behind.
  void isClean() {
    expect(repo.locks, isEmpty);
    expect(
      Directory('${repo.copy.path}/.git/saqlume-shows/waiting').listSync(),
      isEmpty,
    );
  }

  test('a branch is landed, built and shown', () {
    repo
      ..branch('whole', {'lib/new.dart': 'new'})
      ..commit('neighbour', {'lib/other.dart': 'other'});
    final result = show(['whole']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(repo.calls, ['pub', 'analyze', ...shown]);
    expect(repo.at('main'), repo.at('whole'));
    expect(repo.arrivals, [
      '@main: land whole',
      'show: whole',
      '@main: show: whole',
    ]);
    isClean();
  });

  test('a red check stops the show before the merge', () {
    repo
      ..branch('red', {'lib/new.dart': 'new'})
      ..during('analyze', 'exit 1');
    final before = repo.at('main');
    final result = show(['red']);
    expect(result.exitCode, 10);
    expect(result.stderr, contains('not shown: red is not landed'));
    expect(repo.at('main'), before);
    expect(repo.calls, ['pub', 'analyze']);
    isClean();
  });

  for (final queue in ['show', '@main']) {
    test('without a place of $queue nothing is shown', () {
      repo.write('no-$queue', '', into: repo.root);
      expect(show().exitCode, 75);
      expect(repo.calls, isEmpty);
      isClean();
    });
  }

  test('a main checkout with edits, and one on another branch', () {
    repo.write('lib/kept.dart', 'kept');
    repo
      ..commit('kept', {})
      ..write('lib/kept.dart', 'edited');
    final edited = show();
    expect(edited.exitCode, 2);
    expect(edited.stderr, allOf(contains('has edits'), contains('kept.dart')));
    repo
      ..git(['checkout', '-q', 'lib/kept.dart'])
      ..git(['checkout', '-q', '-b', 'other']);
    final elsewhere = show();
    expect(elsewhere.exitCode, 2);
    expect(elsewhere.stderr, contains("is on 'other', not main"));
    expect(repo.calls, isEmpty);
    isClean();
  });

  group('shows asked for together', () {
    /// Three of them, all in the queue before the first has its place. They
    /// begin from the last, so that their order by process is not by name.
    Future<List<LandingRun>> three() async {
      ['a', 'b', 'c'].forEach(document);
      await repo.hold('show');
      final runs = <LandingRun>[];
      for (final branch in ['c', 'b', 'a']) {
        runs.add(await begin(branch));
        await repo.arrived('show: $branch');
      }
      repo.open('show');
      return runs;
    }

    for (final (code, calls, prepare) in [
      (0, shown, () {}),
      (
        1,
        ['build'],
        () => repo.during('build', 'echo "no such name"; exit 65'),
      ),
      (
        3,
        ['build', 'helper', 'window'],
        () => repo.write('window', '3\n', into: repo.root),
      ),
      (7, shown, () => repo.write('helper', '1\n1\n', into: repo.root)),
    ]) {
      test('are one build and one restart, with code $code for all', () async {
        prepare();
        final runs = await three();
        for (final run in runs) {
          await ends(run, code);
        }
        expect(repo.calls, calls);
        // The one that built says whose code it was too.
        for (final run in runs) {
          expect(run.output, contains('shown together'));
          expect(run.output, contains(': a, b, c'));
          if (code == 1) expect(run.output, contains('no such name'));
        }
        isClean();
      });
    }

    test('are shown without the one that conflicts', () async {
      repo
        ..branch('a', {'docs/shared.md': 'a'})
        ..branch('b', {'docs/shared.md': 'b'})
        ..branch('c', {'docs/c.md': 'c'});
      await repo.hold('show');
      final a = await begin('a');
      await repo.arrived('show: a');
      final b = await begin('b');
      await ends(b, 9);
      final c = await begin('c');
      await repo.arrived('show: c');
      repo.open('show');
      await ends(a, 0);
      await ends(c, 0);
      expect(c.output, contains('shown together: a, c\n'));
      expect(repo.calls, shown);
    });

    // Its landing stands behind the build, which stands behind another's.
    test('take in one whose branch has yet to land', () async {
      ['other', 'late'].forEach(document);
      await repo.hold('@main');
      final first = await begin();
      await repo.arrived('@main: show: main');
      final late = await begin('late');
      await repo.arrived('@main: land late');
      repo.open('@main');
      await ends(first, 0);
      await ends(late, 0);
      expect(first.output, contains('go first: late\n'));
      expect(repo.calls, shown);
      isClean();
    });
  });

  group('a landing that does not end', () {
    void waiting(int pid) =>
        repo.write('.git/saqlume-shows/waiting/$pid', '0 landing stuck\n');

    test('holds the build no longer than it may', () {
      waiting(pid);
      final result = repo.run(
        'show.sh',
        [],
        more: {'SAQLUME_SHOW_PATIENCE': '0'},
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('go first: stuck'));
      expect(repo.calls, shown);
    });

    test('of a session that is gone holds nothing', () {
      waiting(
        int.parse('${Process.runSync('/bin/bash', ['-c', r'echo $$']).stdout}'),
      );
      final result = show();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, isNot(contains('go first')));
      isClean();
    });
  });

  test('a show asked for in the middle of a build has its own', () async {
    repo.during('build', repo.gate('build'));
    final first = await begin();
    await repo.reached('build');
    final second = await begin();
    await repo.arrived('show: main', times: 2);
    repo.open('build');
    await ends(first, 0);
    await ends(second, 0);
    // The second build after the first restart, not under it.
    expect(repo.calls, [...shown, ...shown]);
  });

  test('a show after the owner kept the window builds afresh', () {
    repo.write('window', '3\n', into: repo.root);
    expect(show().exitCode, 3);
    expect(show().exitCode, 0);
    expect(repo.calls, ['build', 'helper', 'window', ...shown]);
  });

  test('five logs are kept', () {
    for (var i = 0; i < 7; i++) {
      expect(show().exitCode, 0);
    }
    final logs = [
      for (final file in Directory(
        '${repo.copy.path}/.git/saqlume-shows',
      ).listSync().whereType<File>())
        if (file.path.endsWith('.log')) file.uri.pathSegments.last,
    ]..sort();
    expect(logs, ['3.log', '4.log', '5.log', '6.log', '7.log']);
  });

  group('main during a show', () {
    test('a failed build is code 1, once', () {
      repo.during('build', 'exit 65');
      expect(show().exitCode, 1);
      expect(repo.calls, ['build']);
      isClean();
    });

    for (final (name, code) in [('that went well', 0), ('it broke', 65)]) {
      test('a merge past the queue has a build $name made again', () {
        repo.during('build', repo.mergePast('lib/past.dart', code: code));
        final result = show();
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(repo.calls, ['build', ...shown]);
      });
    }

    test('a landing waits for the build and not for the restart', () async {
      document('one');
      repo
        ..during('build', repo.gate('build'))
        ..during('window', repo.gate('window'));
      final before = repo.at('main');
      final run = await begin();
      await repo.reached('build');
      final landing = await repo.start('land.sh', ['one']);
      await repo.arrived('@main: land one');
      expect(repo.at('main'), before);
      repo.open('build');
      await repo.reached('window');
      await ends(landing, 0);
      expect(repo.at('main'), repo.at('one'));
      repo.open('window');
      await ends(run, 0);
      expect(repo.calls, shown);
      isClean();
    });
  });

  group('a show that is stopped', () {
    test('while it builds ends the build, and the next one builds', () async {
      repo.during(
        'build',
        'echo \$\$ >"${repo.root.path}/pid"\n${repo.gate('build')}',
      );
      final run = await begin();
      await repo.reached('build');
      final build = repo.read('pid').trim();
      final next = await begin();
      await repo.arrived('show: main', times: 2);
      run.process.kill();
      await ends(run, 143);
      expect(Process.runSync('/bin/ps', ['-p', build]).exitCode, 1);
      repo.open('build');
      await ends(next, 0);
      expect(repo.calls, ['build', ...shown]);
      isClean();
    });

    test('while it waits lands no more than it has', () async {
      document('one');
      await repo.hold('show');
      final run = await begin('one');
      await repo.arrived('show: one');
      run.process.kill();
      await ends(run, 143);
      expect(repo.calls, isEmpty);
      isClean();
    });

    // The window has asked the owner: with the script gone, a yes would leave
    // no window.
    test('while the owner is asked goes on to its end', () async {
      repo.during('window', repo.gate('window'));
      final run = await begin();
      await repo.reached('window');
      run.process.kill();
      Process.killPid(int.parse(repo.lockedBy('saqlume-window.lock')));
      repo.open('window');
      await ends(run, 0);
      expect(repo.calls, shown);
      isClean();
    });

    test('dead in the middle of a build leaves it to the next', () async {
      repo.during('build', repo.gate('build'));
      final run = await begin();
      await repo.reached('build');
      final next = await begin();
      await repo.arrived('show: main', times: 2);
      Process.killPid(
        int.parse(repo.lockedBy('saqlume-window.lock')),
        ProcessSignal.sigkill,
      );
      await ends(run, 137);
      // The build goes on, and the next one stands behind it.
      await repo.arrived('@main: show: main', times: 2);
      expect(repo.calls, ['build']);
      repo.open('build');
      await ends(next, 0);
      expect(repo.calls, ['build', ...shown]);
      isClean();
    });

    // Its window would be another show's by then.
    test('dead before its build began leaves no build behind', () async {
      await repo.hold('@main');
      final run = await begin();
      await repo.arrived('@main: show: main');
      Process.killPid(
        int.parse(repo.lockedBy('saqlume-window.lock')),
        ProcessSignal.sigkill,
      );
      await ends(run, 137);
      final next = await begin();
      await repo.arrived('@main: show: main', times: 2);
      repo.open('@main');
      await ends(next, 0);
      expect(repo.calls, shown);
      isClean();
    });
  });

  // The lines of `scripts/restart-app.sh` that stand in the queue, without the
  // rest of it, which would quit the owner's window. The window is a number in
  // a file.
  group('a restart', () {
    setUp(() {
      final script = File('scripts/restart-app.sh').readAsStringSync();
      final lines = script.substring(
        script.indexOf('stand_in_queue() {'),
        script.indexOf('# osascript below too'),
      );
      repo
        ..write('window-pid', '100\n', into: repo.root)
        ..commit('restart', {
          'scripts/restart-app.sh.body':
              '''
set -euo pipefail
ROOT="${repo.copy.path}"
INSTEAD_OF=""
if [[ "\${1:-}" == --instead-of ]]; then
  INSTEAD_OF="\$2"
  shift 2
fi
BUNDLE=bundle
source "\$ROOT/scripts/queue.sh"
source "\$ROOT/scripts/old_locks.sh"
holder() { cat "${repo.root.path}/window-pid"; }
copies() { holder; }
$lines
echo window >>"${repo.root.path}/calls"
echo \$((\$(holder) + 1)) >"${repo.root.path}/window-pid"
''',
        });
    });

    test('of its own stands in the queue of the shows', () {
      final result = repo.run('restart-app.sh', []);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(repo.arrivals, ['show: restart']);
      expect(repo.calls, ['window']);
      expect(repo.locks, isEmpty);
    });

    test('of its own is done by the show before it', () async {
      repo.during('build', repo.gate('build'));
      final run = await begin();
      await repo.reached('build');
      final restart = await repo.start('restart-app.sh', []);
      await repo.arrived('show: restart');
      repo.open('build');
      await ends(run, 0);
      await ends(restart, 0);
      expect(restart.output, contains('restarted already: pid 101'));
      expect(repo.calls, shown);
      expect(repo.locks, isEmpty);
    });

    test('of its own without the queue goes at once', () {
      repo.write('no-show', '', into: repo.root);
      final result = repo.run('restart-app.sh', []);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('without the queue'));
      expect(repo.calls, ['window']);
      expect(repo.locks, isEmpty);
    });

    // The show of a branch not rebased yet holds its lock to the end of the
    // restart: `main` alone before task 537, the window's after it.
    for (final lock in ['saqlume-show.lock', 'saqlume-window.lock']) {
      test(
        'of an old show with $lock goes on while a new show waits',
        () async {
          repo.write('scripts/old-show.sh', '''
#!/bin/bash
lock="${repo.copy.path}/.git/$lock"
mkdir "\$lock" && echo "\$\$ old" >"\$lock/holder"
trap 'rm -rf "\$lock"' EXIT
${repo.gate('old')}
"\$(dirname "\$0")/restart-app.sh"
''');
          final old = await repo.start('old-show.sh', []);
          await repo.reached('old');
          final show = await begin();
          await show.says('waiting for $lock');
          repo.open('old');
          await ends(old, 0);
          await ends(show, 0);
          expect(repo.calls, ['window', ...shown]);
          isClean();
        },
      );
    }
  });

  // Task 350.
  group('the list of the helper inputs', () {
    test('a file missing from it stops the show before the merge', () {
      repo.branch('forgot', {'native/Sources/New.swift': 'new'});
      final before = repo.at('main');
      final result = show(['forgot']);
      expect(result.exitCode, 10, reason: '${result.stderr}');
      expect(
        result.stdout,
        contains('missing: native/Sources/New.swift; add to $list'),
      );
      expect(repo.at('main'), before);
      expect(repo.calls, isEmpty);
    });

    // What is built is `main`, not the tree the branch had when it was merged.
    test('a branch merged before is judged by the main that is built', () {
      repo.branch('merged', {'lib/new.dart': 'new'});
      repo.git(['merge', '-q', '--ff-only', 'merged']);
      repo.commit('forgot', {'native/Sources/New.swift': 'new'});
      final result = show(['merged']);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(
        result.stderr,
        allOf(
          contains('in main:'),
          contains('missing: native/Sources/New.swift; add to $list'),
          contains('not shown: main is not built'),
        ),
      );
      expect(repo.calls, isEmpty);
      isClean();
    });
  });

  // Task 348: the helper launchd brings up is looked at after the window, and
  // the window is what can register it again.
  group('the helper of the build shown', () {
    test('the window output goes to a file the registration reads', () {
      expect(show().exitCode, 0);
      final log = 'log ${repo.root.path}/tmp/com.saqlume.Saqlume.window.log';
      expect(repo.read('window.env').trim(), log);
      expect(repo.read('helper.env').trim().split('\n'), [log, log]);
    });

    // 2 and 4 were passed over in silence: none runs, or another copy's.
    for (final code in [1, 2, 3, 4]) {
      test('a helper that is not right ($code) is mended by the window', () {
        repo.write('helper', '$code\n0\n', into: repo.root);
        final result = show();
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(repo.calls, shown);
      });

      test('a helper that stays not right ($code) is code 7', () {
        repo.write('helper', '$code\n$code\n', into: repo.root);
        expect(show().exitCode, 7);
      });
    }

    test('a window the owner kept is asked to register it too', () {
      repo.write('helper', '2\n0\n', into: repo.root);
      repo.write('window', '3\n', into: repo.root);
      expect(show().exitCode, 3);
      expect(repo.calls, shown);
    });

    test('a window the owner kept is let be when the helper is right', () {
      repo.write('window', '3\n', into: repo.root);
      expect(show().exitCode, 3);
      expect(repo.calls, ['build', 'helper', 'window']);
    });
  });
}
