import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/job_removal.dart';

void main() {
  late Directory home;

  setUp(() {
    home = Directory.systemTemp.createTempSync('saqlume-removal-');
    addTearDown(() => home.deleteSync(recursive: true));
  });

  /// A `claude` of the case's own: a shell script that answers as the case
  /// says Claude Code does.
  String claude(String body) {
    final script = File('${home.path}/claude')
      ..writeAsStringSync('#!/bin/sh\n$body\n');
    Process.runSync('/bin/chmod', ['755', script.path]);
    return script.path;
  }

  /// The job's state as Claude Code keeps it while the job is there.
  void keep(String job) {
    Directory('${home.path}/.claude/jobs/$job').createSync(recursive: true);
    File('${home.path}/.claude/jobs/$job/state.json').writeAsStringSync('{}');
  }

  Future<JobRemoval> remove(
    String job,
    String? executable, {
    Duration patience = const Duration(seconds: 30),
  }) => removeClaudeJob(
    job,
    claude: () async => executable,
    environment: const {'SAQLUME_CASE': 'console', 'PATH': '/usr/bin:/bin'},
    home: home.path,
    patience: patience,
  );

  test('asks `claude rm <job>` by its path, in the home, with the console\'s '
      'environment alone', () async {
    keep('975e0f1b');
    final said = File('${home.path}/said');
    final path = claude(
      'printf "%s|%s|%s|%s" "\$*" "\$(/bin/pwd -P)" "\$SAQLUME_CASE" '
      '"\${FLUTTER_TEST-unset}" > ${said.path}\n'
      'echo "removed 975e0f1b"',
    );

    expect(await remove('975e0f1b', path), isA<JobRemoved>());
    expect(
      said.readAsStringSync(),
      'rm 975e0f1b|${home.resolveSymbolicLinksSync()}|console|unset',
    );
  });

  test(
    'a job Claude Code kept comes back with its words, both streams',
    () async {
      keep('975e0f1b');
      final path = claude(
        'echo "kept 975e0f1b — its worktree is still at /w/x"\n'
        'echo "  it has commits that are on no remote"\n'
        'echo "couldn\'t remove the worktree" >&2\n'
        'exit 1',
      );

      final removal = await remove('975e0f1b', path);

      expect(
        removal,
        isA<JobNotRemoved>().having(
          (it) => it.said,
          'said',
          'kept 975e0f1b — its worktree is still at /w/x\n'
              '  it has commits that are on no remote\n'
              "couldn't remove the worktree",
        ),
      );
    },
  );

  test('a job whose state is gone is not asked about: `rm` takes a part of '
      'a name as well', () async {
    final asked = File('${home.path}/asked');
    final path = claude('touch ${asked.path}');

    expect(await remove('975e0f1b', path), isA<JobRemoved>());
    expect(asked.existsSync(), isFalse);
  });

  test('a name of another shape never reaches the command line', () async {
    keep('975e0f1b');
    final asked = File('${home.path}/asked');
    final path = claude('touch ${asked.path}');

    for (final name in ['975e0f1', 'panel', '975e0f1b\n', '-x']) {
      expect(
        await remove(name, path),
        isA<JobRemovalFailed>().having(
          (it) => it.trouble,
          'trouble',
          JobRemovalTrouble.notAJob,
        ),
      );
    }
    expect(asked.existsSync(), isFalse);
  });

  test('no claude, one that does not start and one that hangs', () async {
    keep('975e0f1b');
    Matcher failed(JobRemovalTrouble trouble) =>
        isA<JobRemovalFailed>().having((it) => it.trouble, 'trouble', trouble);

    expect(await remove('975e0f1b', null), failed(JobRemovalTrouble.noClaude));
    expect(
      await remove('975e0f1b', '${home.path}/missing'),
      failed(JobRemovalTrouble.notStarted),
    );
    final hanging = claude('exec /bin/sleep 30');
    final watch = Stopwatch()..start();
    expect(
      await remove(
        '975e0f1b',
        hanging,
        patience: const Duration(milliseconds: 200),
      ),
      failed(JobRemovalTrouble.noAnswer),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a failure that says nothing is still a failure', () async {
    keep('975e0f1b');
    final path = claude('exit 1');

    expect(
      await remove('975e0f1b', path),
      isA<JobNotRemoved>().having((it) => it.said, 'said', ''),
    );
  });

  group('a codex thread', () {
    const thread = '01a164ea-9d15-7973-a139-a23314c359dd';

    Future<JobRemoval> delete(String id, String? executable) =>
        removeCodexThread(
          id,
          codex: () async => executable,
          environment: const {'SAQLUME_CASE': 'console'},
          home: home.path,
        );

    test('asks `codex delete --force <thread>` by its path, in the home, '
        'with the console\'s environment alone', () async {
      final said = File('${home.path}/said');
      final path = claude(
        'printf "%s|%s|%s" "\$*" "\$(/bin/pwd -P)" "\$SAQLUME_CASE" '
        '> ${said.path}',
      );

      expect(await delete(thread, path), isA<JobRemoved>());
      expect(
        said.readAsStringSync(),
        'delete --force $thread|${home.resolveSymbolicLinksSync()}|console',
      );
    });

    test('comes back with codex\'s words when it did not delete', () async {
      final path = claude('echo "no thread $thread" >&2\nexit 1');

      expect(
        await delete(thread, path),
        isA<JobNotRemoved>().having(
          (it) => it.said,
          'said',
          'no thread $thread',
        ),
      );
    });

    test('an id of another shape never reaches the command line, and no '
        'codex is no codex', () async {
      final asked = File('${home.path}/asked');
      final path = claude('touch ${asked.path}');
      Matcher failed(JobRemovalTrouble trouble) => isA<JobRemovalFailed>()
          .having((it) => it.trouble, 'trouble', trouble);

      for (final id in [
        '975e0f1b',
        '--all',
        '$thread\n',
        thread.toUpperCase(),
      ]) {
        expect(await delete(id, path), failed(JobRemovalTrouble.notAThread));
      }
      expect(asked.existsSync(), isFalse);
      expect(await delete(thread, null), failed(JobRemovalTrouble.noCodex));
    });
  });

  group('unload', () {
    Future<JobUnload> unload(String job, String? executable) => unloadClaudeJob(
      job,
      claude: () async => executable,
      environment: const {'SAQLUME_CASE': 'console', 'PATH': '/usr/bin:/bin'},
      home: home.path,
    );

    test('asks `claude stop <job>` the way a removal asks `rm`', () async {
      keep('975e0f1b');
      final said = File('${home.path}/said');
      final path = claude(
        'printf "%s|%s|%s" "\$*" "\$(/bin/pwd -P)" "\$SAQLUME_CASE" '
        '> ${said.path}\n'
        'echo "975e0f1b was stopped"',
      );

      expect(await unload('975e0f1b', path), isA<JobUnloaded>());
      expect(
        said.readAsStringSync(),
        'stop 975e0f1b|${home.resolveSymbolicLinksSync()}|console',
      );
    });

    test('comes back with Claude Code\'s words when it did not stop', () async {
      keep('975e0f1b');
      final path = claude(
        'echo "couldn\'t confirm 975e0f1b was stopped" >&2\nexit 1',
      );

      expect(
        await unload('975e0f1b', path),
        isA<JobNotUnloaded>().having(
          (it) => it.said,
          'said',
          "couldn't confirm 975e0f1b was stopped",
        ),
      );
    });

    test('asks nothing about a job that is gone or a name of another shape, '
        'and says why when there is no claude', () async {
      final asked = File('${home.path}/asked');
      final path = claude('touch ${asked.path}');

      expect(await unload('975e0f1b', path), isA<JobUnloaded>());
      expect(
        await unload('panel', path),
        isA<JobUnloadFailed>().having(
          (it) => it.trouble,
          'trouble',
          JobRemovalTrouble.notAJob,
        ),
      );
      expect(asked.existsSync(), isFalse);

      keep('975e0f1b');
      expect(
        await unload('975e0f1b', null),
        isA<JobUnloadFailed>().having(
          (it) => it.trouble,
          'trouble',
          JobRemovalTrouble.noClaude,
        ),
      );
    });
  });
}
