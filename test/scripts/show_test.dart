import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'landing_repo.dart';

/// `scripts/show.sh` on a repository of the case's own (tasks 348, 350
/// and 537).
/// The build and the two restarts are stand-ins that write down that they were
/// called and say the code the case gives them: nothing of the owner's window,
/// helper or `main` is reached.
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

  test('a branch is merged, built and shown', () {
    repo
      ..branch('whole', {'lib/new.dart': 'new'})
      ..commit('neighbour', {'lib/other.dart': 'other'});
    final result = show(['whole']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(repo.calls, ['pub', 'analyze', ...shown]);
    expect(repo.at('main'), repo.at('whole'));
    expect(repo.locks, isEmpty);
  });

  test('a red check stops the show before the merge', () {
    repo
      ..branch('red', {'lib/new.dart': 'new'})
      ..during('analyze', 'exit 1');
    final before = repo.at('main');
    final result = show(['red']);
    expect(result.exitCode, 10);
    expect(result.stderr, contains('red is neither merged nor built'));
    expect(repo.at('main'), before);
    expect(repo.calls, ['pub', 'analyze']);
    expect(repo.locks, isEmpty);
  });

  // Task 537: one lock over every landing and the build.
  group('main during a show', () {
    test('a failed build is code 1, once', () {
      repo.during('build', 'exit 65');
      expect(show().exitCode, 1);
      expect(repo.calls, ['build']);
      expect(repo.locks, isEmpty);
    });

    for (final (name, code) in [('that went well', 0), ('it broke', 65)]) {
      test('a merge past the lock has a build $name made again', () {
        repo.during('build', repo.mergePast('lib/past.dart', code: code));
        final result = show();
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(repo.calls, ['build', ...shown]);
      });
    }

    test('a landing waits for the build and not for the restart', () async {
      repo
        ..branch('one', {'docs/one.md': 'one'})
        ..during('build', repo.gate('build'))
        ..during('window', repo.gate('window'));
      final run = await repo.start('show.sh', []);
      await repo.reached('build');
      expect(repo.run('land.sh', ['one']).exitCode, 6);
      repo.open('build');
      await repo.reached('window');
      final landed = repo.run('land.sh', ['one']);
      expect(landed.exitCode, 0, reason: '${landed.stderr}');
      // Another show would build over the bundle being started.
      expect(show().exitCode, 6);
      repo.open('window');
      expect(await run.process.exitCode, 0, reason: run.output);
      expect(repo.calls, shown);
      expect(repo.locks, isEmpty);
    });
  });

  // The lines of `scripts/restart-app.sh` that take the lock, without the rest
  // of it, which would quit the owner's window.
  group('a restart', () {
    setUp(() {
      final script = File('scripts/restart-app.sh').readAsStringSync();
      final start = script.indexOf('if ! held_above');
      final lines = script.substring(
        start,
        script.indexOf('\nfi\n', start) + 4,
      );
      repo.commit('restart', {
        'scripts/restart-app.sh':
            '''
#!/bin/bash
set -euo pipefail
source "\$(dirname "\$0")/landing.sh"
$lines
echo window >>"${repo.root.path}/calls"
''',
      });
    });

    test('of its own waits for the show under way', () async {
      repo.during('build', repo.gate('build'));
      final run = await repo.start('show.sh', []);
      await repo.reached('build');
      expect(repo.run('restart-app.sh', []).exitCode, 6);
      repo.open('build');
      expect(await run.process.exitCode, 0, reason: run.output);
      expect(repo.calls, shown);
      expect(repo.run('restart-app.sh', []).exitCode, 0);
      expect(repo.locks, isEmpty);
    });

    // A copy not rebased yet: its show holds the lock of `main` alone, to the
    // end of the restart.
    test('of an old show goes on while a new show waits for it', () async {
      repo.write('scripts/old-show.sh', '''
#!/bin/bash
lock="${repo.copy.path}/.git/saqlume-show.lock"
mkdir "\$lock" && echo "\$\$ old" >"\$lock/holder"
trap 'rm -rf "\$lock"' EXIT
${repo.gate('old')}
"\$(dirname "\$0")/restart-app.sh"
''');
      final old = await repo.start('old-show.sh', []);
      await repo.reached('old');
      final show = await repo.start('show.sh', []);
      await show.says('waiting for saqlume-show.lock');
      expect(repo.locks, hasLength(2));
      repo.open('old');
      expect(await old.process.exitCode, 0, reason: old.output);
      expect(await show.process.exitCode, 0, reason: show.output);
      expect(repo.calls, ['window', ...shown]);
    });
  });

  group('the list of the helper inputs (task 350)', () {
    test('a file missing from it stops the show before the merge', () {
      repo.branch('forgot', {'native/Sources/New.swift': 'new'});
      final before = repo.at('main');
      final result = show(['forgot']);
      expect(result.exitCode, 8, reason: '${result.stderr}');
      expect(
        result.stderr,
        allOf(
          contains('missing: native/Sources/New.swift; add to $list'),
          contains(r'  $(SRCROOT)/../native/Sources/New.swift'),
          contains('not shown: forgot is neither merged nor built'),
        ),
      );
      expect(repo.at('main'), before);
      expect(repo.calls, isEmpty);
      // The next show does not wait for this one.
      expect(repo.locks, isEmpty);
    });

    test('a file it names that is gone stops the show too', () {
      repo.branch('removed', {'docs/why.md': 'why'});
      final copy = repo.copyOf('removed');
      repo
        ..git(['rm', '-q', 'native/Sources/One.swift'], into: copy)
        ..git(['commit', '-q', '-m', 'removed'], into: copy);
      final result = show(['removed']);
      expect(result.exitCode, 8, reason: '${result.stderr}');
      expect(
        result.stderr,
        contains('gone: native/Sources/One.swift is not there; remove line 2'),
      );
      expect(repo.calls, isEmpty);
    });

    // What is built is `main`, not the tree the branch had when it was merged.
    test('a branch merged before is judged by the main that is built', () {
      repo.branch('merged', {'lib/new.dart': 'new'});
      repo.git(['merge', '-q', '--ff-only', 'merged']);
      repo.commit('forgot', {'native/Sources/New.swift': 'new'});
      final result = show(['merged']);
      expect(result.exitCode, 8, reason: '${result.stderr}');
      expect(
        result.stderr,
        allOf(
          contains('in main:'),
          contains('missing: native/Sources/New.swift; add to $list'),
          contains('not shown: main, which already has merged, is not built'),
        ),
      );
      expect(repo.calls, isEmpty);
    });

    test('a branch that mends the list of main is shown', () {
      repo.commit('forgot', {'native/Sources/New.swift': 'new'});
      // `main` itself is not built while its list is short.
      expect(show().exitCode, 8);
      expect(repo.calls, isEmpty);

      repo.branch('mended', {
        list:
            '${File('${repo.copy.path}/$list').readAsStringSync()}'
            r'$(SRCROOT)/../native/Sources/New.swift',
      });
      final result = show(['mended']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(repo.calls, ['pub', 'analyze', ...shown]);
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
