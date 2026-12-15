import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/project/worktree_facts.dart';
import 'package:saqlume/tracker/tracker_push.dart';
import 'package:saqlume/tracker/tracker_saving_git.dart';

/// Gives [values] in turn, then the last again.
final class _Dice implements math.Random {
  _Dice(this.values);

  final List<int> values;
  var _at = 0;

  @override
  int nextInt(int max) => values[math.min(_at++, values.length - 1)];

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;
}

void main() {
  final gitPath = findGit();

  late Directory home;
  late String project;
  late String tracker;
  late GitRunner git;
  late Map<String, String> environment;
  late List<Future<void>> spawned;

  Future<String> run(List<String> arguments, {String? folder}) async {
    final result = await git(arguments, folder: folder ?? tracker);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return '${result.stdout}'.trim();
  }

  Future<String> bare(String name) async {
    final path = '${home.path}/$name.git';
    await run(['init', '-q', '--bare', '-b', 'main', path], folder: home.path);
    return path;
  }

  Future<String> commit(String message, {String? folder}) async {
    await run(['commit', '-q', '--allow-empty', '-m', message], folder: folder);
    return run(['rev-parse', 'HEAD'], folder: folder);
  }

  Future<String?> headOf(String repository, [String branch = 'main']) async {
    final result = await git([
      'rev-parse',
      '--verify',
      '--quiet',
      'refs/heads/$branch',
    ], folder: repository);
    return result.exitCode == 0 ? '${result.stdout}'.trim() : null;
  }

  Future<RunSpawner> spawner() async =>
      (
        executable,
        arguments, {
        required workingDirectory,
        required environment,
      }) async {
        final process = await spawnRun(
          executable,
          arguments,
          workingDirectory: workingDirectory,
          environment: environment,
        );
        spawned.add(process.exitCode.then((_) {}));
        return process;
      };

  Future<TrackerPushOutcome> push({
    math.Random? random,
    String? head,
    List<int>? progress,
  }) async {
    final facts = (await readTrackerSavingFacts(git, project))!;
    return TrackerPush(
      git: gitPath!,
      spawn: await spawner(),
      random: random,
    ).push(
      head == null
          ? facts
          : TrackerSavingFacts(
              tracker: facts.tracker,
              gitDirectory: facts.gitDirectory,
              branch: facts.branch,
              head: head,
              remote: facts.remote,
              remotes: facts.remotes,
              push: facts.push,
            ),
      environment: environment,
      progress: progress?.add,
    );
  }

  setUp(() async {
    spawned = [];
    home = Directory.systemTemp.createTempSync('tracker-push');
    final root = home.resolveSymbolicLinksSync();
    project = '$root/project';
    tracker = '$project/.tracker';
    Directory(tracker).createSync(recursive: true);
    Directory('$root/home').createSync();
    // A home of the test's own: the user's settings are not read.
    environment = trackerPushEnvironment({
      'HOME': '$root/home',
      'PATH': '/usr/bin:/bin',
      'GIT_DIR': '/nowhere',
    }, sshAgent: null);
    git = (arguments, {required folder}) => Process.run(
      gitPath!,
      arguments,
      workingDirectory: folder,
      environment: {
        ...environment,
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_AUTHOR_NAME': 't',
        'GIT_AUTHOR_EMAIL': 't@t',
        'GIT_COMMITTER_NAME': 't',
        'GIT_COMMITTER_EMAIL': 't@t',
      },
      includeParentEnvironment: false,
    );
    await run(['init', '-q', '-b', 'main']);
  });
  tearDown(() async {
    await Future.wait(spawned);
    home.deleteSync(recursive: true);
  });

  test('the environment lets nothing stop and ask', () {
    expect(
      trackerPushEnvironment({
        'PATH': '/bin',
        'GIT_DIR': '/x',
        'GIT_ASKPASS': '/askpass',
        'SSH_AUTH_SOCK': '/old',
      }, sshAgent: '/agent'),
      {
        'PATH': '/bin',
        'SSH_AUTH_SOCK': '/agent',
        'LC_ALL': 'C',
        'GIT_TERMINAL_PROMPT': '0',
        'GIT_ASKPASS': '',
        'SSH_ASKPASS': '',
      },
    );
    expect(
      trackerPushEnvironment({
        'SSH_AUTH_SOCK': '/old',
      }, sshAgent: null).containsKey('SSH_AUTH_SOCK'),
      isFalse,
    );
  });

  group('on real git', () {
    test('a first push and a second one', () async {
      final server = await bare('server');
      await run(['remote', 'add', 'origin', server]);
      final first = await commit('a');
      expect((await push()).saved, isTrue);
      expect(await headOf(server), first);
      expect((await push()).saved, isTrue);
      final second = await commit('b');
      expect((await push()).saved, isTrue);
      expect(await headOf(server), second);
      // No local ref of the remote's was written, and no remote left.
      expect(
        await run(['for-each-ref', '--format=%(refname)', 'refs/remotes']),
        isEmpty,
      );
      expect(await run(['remote']), 'origin');
    }, tags: 'macos');

    test('changes on the server the history lacks: rejected', () async {
      final server = await bare('server');
      await run(['remote', 'add', 'origin', server]);
      await commit('a');
      expect((await push()).saved, isTrue);
      final other = '${home.path}/other';
      await run(['clone', '-q', server, other], folder: home.path);
      final theirs = await commit('theirs', folder: other);
      await run(['push', '-q'], folder: other);
      await commit('ours');
      final outcome = await push();
      expect(outcome.failure, TrackerPushFailure.rejected);
      expect(await headOf(server), theirs);
    }, tags: 'macos');

    test("a server's hook declines: refused, in its words", () async {
      final server = await bare('server');
      File('$server/hooks/pre-receive')
        ..writeAsStringSync('#!/bin/sh\necho "no trackers here" >&2\nexit 1\n')
        ..setLastModifiedSync(DateTime.now());
      await Process.run('/bin/chmod', ['+x', '$server/hooks/pre-receive']);
      await run(['remote', 'add', 'origin', server]);
      await commit('a');
      final outcome = await push();
      expect(outcome.failure, TrackerPushFailure.refused);
      expect(outcome.words, contains('pre-receive hook declined'));
      expect(outcome.words, contains('no trackers here'));
    }, tags: 'macos');

    test("the history's own pre-push hook does not run", () async {
      final server = await bare('server');
      await run(['remote', 'add', 'origin', server]);
      final hook = '$tracker/.git/hooks/pre-push';
      File(hook).writeAsStringSync('#!/bin/sh\nexit 1\n');
      await Process.run('/bin/chmod', ['+x', hook]);
      final head = await commit('a');
      expect((await push()).saved, isTrue);
      expect(await headOf(server), head);
    }, tags: 'macos');

    test('no repository there: missing', () async {
      await run(['remote', 'add', 'origin', '${home.path}/none.git']);
      await commit('a');
      final outcome = await push();
      expect(outcome.failure, TrackerPushFailure.missing);
      expect(outcome.words, contains('does not appear to be a git'));
    }, tags: 'macos');

    test('two pushurls: saved only when both took it', () async {
      final a = await bare('a');
      final b = await bare('b');
      await run(['remote', 'add', 'origin', a]);
      await run(['config', '--add', 'remote.origin.pushurl', a]);
      await run(['config', '--add', 'remote.origin.pushurl', b]);
      final head = await commit('a');
      expect((await push()).saved, isTrue);
      expect(await headOf(a), head);
      expect(await headOf(b), head);
      await run(['config', '--add', 'remote.origin.pushurl', '/none.git']);
      await commit('b');
      expect((await push()).saved, isFalse);
    }, tags: 'macos');

    test('insteadOf and pushInsteadOf apply once, as git reads them', () async {
      Directory('${home.path}/real').createSync();
      Directory('${home.path}/decoy').createSync();
      final real = await bare('real/t');
      final decoy = await bare('decoy/t');
      final fetched = await bare('fetched');
      await run(['remote', 'add', 'origin', 'fake:t']);
      await run(['config', 'url.$fetched.insteadOf', 'fake:t']);
      await run(['config', 'url.${home.path}/real/.pushInsteadOf', 'fake:']);
      // Applied once more to the rewritten address, the push would land here.
      await run([
        'config',
        'url.${home.path}/decoy/.pushInsteadOf',
        '${home.path}/real/',
      ]);
      final head = await commit('a');
      expect((await push()).saved, isTrue);
      expect(await headOf(real), head);
      expect(await headOf(decoy), isNull);
      expect(await headOf(fetched), isNull);
    }, tags: 'macos');

    test(
      'a fetch mapping onto local branches does not roll a commit back',
      () async {
        final server = await bare('server');
        await run(['remote', 'add', 'origin', server]);
        await run([
          'config',
          'remote.origin.fetch',
          '+refs/heads/*:refs/heads/*',
        ]);
        await commit('a');
        expect((await push()).saved, isTrue);
        final pushed = await commit('b');
        // The helper commits while the push is under way. Git moves a local
        // ref only when the branch is on the server already.
        final later = await commit('c');
        expect((await push(head: pushed)).saved, isTrue);
        expect(await headOf(server), pushed);
        expect(await headOf(tracker), later);
      },
      tags: 'macos',
    );

    test('push.recurseSubmodules=only still pushes the history', () async {
      final server = await bare('server');
      await run(['remote', 'add', 'origin', server]);
      await run(['config', 'push.recurseSubmodules', 'only']);
      final head = await commit('a');
      expect((await push()).saved, isTrue);
      expect(await headOf(server), head);
    }, tags: 'macos');

    test(
      'a remote of the same name as the one of the run is passed over',
      () async {
        final server = await bare('server');
        final decoy = await bare('decoy');
        await run(['remote', 'add', 'origin', server]);
        await run(['remote', 'add', 'saqlume-00000000', decoy]);
        await run(['config', 'remote.pushDefault', 'origin']);
        final head = await commit('a');
        expect((await push(random: _Dice([0, 1]))).saved, isTrue);
        expect(await headOf(server), head);
        expect(await headOf(decoy), isNull);
      },
      tags: 'macos',
    );
  }, skip: gitPath == null ? 'no git' : false);

  group('a process of its own', () {
    TrackerSavingFacts facts() => TrackerSavingFacts(
      tracker: tracker,
      gitDirectory: '$tracker/.git',
      branch: 'main',
      head: 'f' * 40,
      remote: const TrackerRemote(
        name: 'origin',
        branch: 'main',
        addresses: ['x'],
        settings: [('url', 'x')],
      ),
      remotes: const {'origin'},
      push: null,
    );

    test('a git that says nothing is stopped', () async {
      final outcome = await TrackerPush(
        git: '/bin/sleep',
        silence: const Duration(milliseconds: 200),
        spawn: (_, _, {required workingDirectory, required environment}) =>
            spawnRun(
              '/bin/sleep',
              ['30'],
              workingDirectory: workingDirectory,
              environment: environment,
            ),
      ).push(facts(), environment: environment);
      expect(outcome.failure, TrackerPushFailure.silent);
    });

    test('output held open after git ended is not waited for', () async {
      final clock = Stopwatch()..start();
      final outcome = await TrackerPush(
        git: '/bin/sh',
        spawn: (_, _, {required workingDirectory, required environment}) =>
            spawnRun(
              '/bin/sh',
              ['-c', '/bin/sleep 6 & exit 0'],
              workingDirectory: workingDirectory,
              environment: environment,
            ),
      ).push(facts(), environment: environment);
      expect(outcome.saved, isTrue);
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('progress is heard, and only the outcome is kept as words', () async {
      final percents = <int>[];
      final outcome = await TrackerPush(
        git: '/bin/sh',
        spawn: (_, _, {required workingDirectory, required environment}) =>
            spawnRun(
              '/bin/sh',
              [
                '-c',
                r'''printf 'Enumerating objects: 5, done.\n' >&2
printf 'Writing objects:  50%% (1/2)\r' >&2
printf 'Writing objects: 100%% (2/2), 200 bytes | 1 KiB/s, done.\n' >&2
printf 'Total 2 (delta 0), reused 0 (delta 0), pack-reused 0\n' >&2
printf 'fatal: unable to access: Could not resolve host: github.com\n' >&2
exit 128''',
              ],
              workingDirectory: workingDirectory,
              environment: environment,
            ),
      ).push(facts(), environment: environment, progress: percents.add);
      expect(percents, [50, 100]);
      expect(outcome.failure, TrackerPushFailure.offline);
      expect(
        outcome.words,
        'fatal: unable to access: Could not resolve host: github.com',
      );
    });
  });

  group('what a failure says', () {
    test('by the words of git', () {
      TrackerPushFailure? of(String words) =>
          trackerPushFailure('', words).failure;
      expect(
        of('fatal: Failed to connect to github.com port 443'),
        TrackerPushFailure.offline,
      );
      expect(
        of('ssh: connect to host github.com port 22: Operation timed out'),
        TrackerPushFailure.offline,
      );
      expect(
        of(
          "fatal: could not read Username for 'https://github.com': "
          'terminal prompts disabled',
        ),
        TrackerPushFailure.login,
      );
      expect(
        of('git@github.com: Permission denied (publickey).'),
        TrackerPushFailure.login,
      );
      expect(of('ERROR: Repository not found.'), TrackerPushFailure.missing);
      expect(of('error: something else'), TrackerPushFailure.other);
    });

    test('rejected wins over the other address', () {
      final out = [
        'To a',
        '=\trefs/heads/main:refs/heads/main\t[up to date]',
        'Done',
        'To b',
        '!\tabc:refs/heads/main\t[rejected] (fetch first)',
        'Done',
      ].join('\n');
      expect(
        trackerPushFailure(out, 'error: failed to push').failure,
        TrackerPushFailure.rejected,
      );
    });
  });
}
