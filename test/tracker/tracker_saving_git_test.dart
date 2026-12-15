import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/worktree_facts.dart';
import 'package:saqlume/tracker/tracker_saving_git.dart';

void main() {
  final gitPath = findGit();

  late Directory home;
  late String project;
  late String tracker;
  late GitRunner git;

  // The window's own runner, but blind to this Mac's settings: a test must
  // not read the user's `remote.pushDefault`.
  GitRunner isolated(String path) =>
      (arguments, {required folder}) => Process.run(
        path,
        ['--no-optional-locks', ...arguments],
        workingDirectory: folder,
        environment: {
          'GIT_OPTIONAL_LOCKS': '0',
          'LC_ALL': 'C',
          'GIT_CONFIG_GLOBAL': '/dev/null',
          'GIT_CONFIG_NOSYSTEM': '1',
          'GIT_AUTHOR_NAME': 't',
          'GIT_AUTHOR_EMAIL': 't@t',
          'GIT_COMMITTER_NAME': 't',
          'GIT_COMMITTER_EMAIL': 't@t',
        },
      );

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

  Future<String> commit(String message) async {
    await run(['commit', '-q', '--allow-empty', '-m', message]);
    return run(['rev-parse', 'HEAD']);
  }

  setUp(() async {
    home = Directory.systemTemp.createTempSync('saving-git');
    project = '${home.resolveSymbolicLinksSync()}/project';
    tracker = '$project/.tracker';
    Directory(tracker).createSync(recursive: true);
    git = isolated(gitPath!);
    await run(['init', '-q', '-b', 'main']);
  });
  tearDown(() => home.deleteSync(recursive: true));

  group('on real git', () {
    test('no commit, no remote: nothing to save', () async {
      expect(await readTrackerSavingFacts(git, project), isNull);
      await commit('a');
      expect(await readTrackerSavingFacts(git, project), isNull);
    }, tags: 'macos');

    test('origin, its reflog of a push, and fetch is no push', () async {
      final server = await bare('server');
      await run(['remote', 'add', 'origin', server]);
      final first = await commit('a');
      var facts = (await readTrackerSavingFacts(git, project))!;
      expect(facts.remote.name, 'origin');
      expect(facts.remote.branch, 'main');
      expect(facts.remote.addresses, [server]);
      expect(facts.head, first);
      expect(facts.branch, 'main');
      expect(facts.push, isNull);
      expect(facts.gitDirectory, '$tracker/.git');
      expect(facts.note.path, '$tracker/.git/info/saqlume-saved.json');

      await run(['push', '-q', 'origin', 'main']);
      facts = (await readTrackerSavingFacts(git, project))!;
      expect(facts.push?.commit, first);

      // Someone else moves the server on; a fetch writes the reflog too,
      // but not as a push.
      final other = '${home.path}/other';
      await run(['clone', '-q', server, other], folder: home.path);
      await run(['commit', '-q', '--allow-empty', '-m', 'b'], folder: other);
      await run(['push', '-q'], folder: other);
      await run(['fetch', '-q', 'origin']);
      facts = (await readTrackerSavingFacts(git, project))!;
      expect(facts.push?.commit, first);
    }, tags: 'macos');

    test(
      'pushRemote wins, a pushDefault the tracker lacks is passed over',
      () async {
        final a = await bare('a');
        final b = await bare('b');
        await commit('a');
        await run(['remote', 'add', 'origin', a]);
        await run(['remote', 'add', 'saving', b]);
        await run(['config', 'remote.pushDefault', 'nowhere']);
        expect(
          (await readTrackerSavingFacts(git, project))!.remote.name,
          'origin',
        );
        await run(['config', 'remote.pushDefault', 'saving']);
        expect(
          (await readTrackerSavingFacts(git, project))!.remote.name,
          'saving',
        );
        await run(['config', 'branch.main.pushRemote', 'origin']);
        expect(
          (await readTrackerSavingFacts(git, project))!.remote.name,
          'origin',
        );
      },
      tags: 'macos',
    );

    test('branch.merge names the branch on the upstream', () async {
      final server = await bare('server');
      await commit('a');
      await run(['remote', 'add', 'Backup', server]);
      await run(['config', 'branch.main.remote', 'Backup']);
      await run(['config', 'branch.main.merge', 'refs/heads/tracker']);
      final facts = (await readTrackerSavingFacts(git, project))!;
      expect(facts.remote.name, 'Backup');
      expect(facts.remote.branch, 'tracker');
    }, tags: 'macos');

    test(
      'the only remote, under any name; its settings without fetch',
      () async {
        await commit('a');
        await run(['remote', 'add', 'github', '../server.git']);
        await run(['config', '--add', 'remote.github.pushurl', 'git@x:a.git']);
        await run(['config', '--add', 'remote.github.pushurl', 'git@y:a.git']);
        final facts = (await readTrackerSavingFacts(git, project))!;
        expect(facts.remote.name, 'github');
        expect(facts.remote.addresses, ['git@x:a.git', 'git@y:a.git']);
        expect(facts.remote.settings, [
          ('url', '../server.git'),
          ('pushurl', 'git@x:a.git'),
          ('pushurl', 'git@y:a.git'),
        ]);
      },
      tags: 'macos',
    );

    test('a relative address is kept as written', () async {
      await commit('a');
      await run(['remote', 'add', 'origin', '../server.git']);
      final facts = (await readTrackerSavingFacts(git, project))!;
      expect(facts.remote.addresses, ['../server.git']);
    }, tags: 'macos');

    test('a missing history never reads the project repository', () async {
      // The project is a repository with a remote; its tracker has none.
      final server = await bare('server');
      await run(['init', '-q', '-b', 'main'], folder: project);
      await run(['remote', 'add', 'origin', server], folder: project);
      await run(['commit', '-q', '--allow-empty', '-m', 'p'], folder: project);
      Directory('$tracker/.git').deleteSync(recursive: true);
      expect(await readTrackerSavingFacts(git, project), isNull);
    }, tags: 'macos');

    test('the first commit after a saved one', () async {
      final first = await commit('a');
      expect(await firstCommitAfter(git, tracker, first), isNull);
      await commit('b');
      await commit('c');
      final after = await firstCommitAfter(git, tracker, first);
      final times = (await run(['log', '--format=%ct', '$first..HEAD']))
          .split('\n');
      expect(after?.millisecondsSinceEpoch, int.parse(times.last) * 1000);
      expect(await firstCommitAfter(git, tracker, 'f' * 40), isNull);
    }, tags: 'macos');
  }, skip: gitPath == null ? 'no git' : false);

  group('reading git', () {
    test('a config list keeps order, values with new lines and no value', () {
      expect(
        parseGitConfigList('a.b\nx\u0000c.d\nline1\nline2\u0000e.f\u0000'),
        [('a.b', 'x'), ('c.d', 'line1\nline2'), ('e.f', '')],
      );
    });

    test('the newest push of a reflog, past other entries', () {
      const h1 = 'a40e3e979c3746839f18c9ed7f1aec15001198cf';
      const h2 = 'b40e3e979c3746839f18c9ed7f1aec15001198cf';
      final log = [
        '$h2 origin/main@{1797357900} fetch: fast-forward',
        '$h1 origin/main@{1797357817} update by push',
      ].join('\n');
      final push = lastPushIn(log)!;
      expect(push.commit, h1);
      expect(
        push.time,
        DateTime.fromMillisecondsSinceEpoch(1797357817 * 1000, isUtc: true),
      );
      expect(lastPushIn('$h2 origin/main@{1} fetch: fast-forward'), isNull);
    });
  });
}
