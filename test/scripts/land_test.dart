import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'landing_repo.dart';

/// `scripts/land.sh` and the check it lands with, `scripts/landing_check.sh`,
/// on a repository of the case's own (tasks 537 and 546). The landing itself
/// is `saqlume-run`'s and has its cases in `native/`; here a stand-in does it.
void main() {
  late LandingRepo repo;

  setUp(() {
    repo = LandingRepo();
    addTearDown(repo.dispose);
  });

  test('a branch behind main is checked on it and landed', () {
    repo
      ..branch('fox/one', {'lib/one.dart': 'one'})
      ..commit('neighbour', {'lib/two.dart': 'two'});
    final result = repo.run('land.sh', ['fox/one']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(repo.git(['log', '--format=%s']), 'fox/one\nneighbour\nstart');
    // The localisations first: the analyzer is red without a new string.
    expect(repo.calls, ['pub', 'analyze']);
    expect(repo.arrivals, ['@main: land fox/one']);
  });

  for (final arguments in [
    <String>[],
    ['main'],
    ['--into'],
    ['one', 'two'],
  ]) {
    test('$arguments is no branch to land', () {
      final result = repo.run('land.sh', arguments);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('usage: scripts/land.sh'));
      expect(repo.arrivals, isEmpty);
    });
  }

  test('the code of the landing is the code of the script', () {
    repo
      ..branch('one', {'lib/shared.dart': 'one'})
      ..commit('neighbour', {'lib/shared.dart': 'two'});
    expect(repo.run('land.sh', ['one']).exitCode, 9);
    repo.write('no-@main', '', into: repo.root);
    final refused = repo.run('land.sh', ['one']);
    expect(refused.exitCode, 75);
    expect(refused.stderr, contains('has not allowed'));
  });

  group('what is checked', () {
    const untouched = '${LandingRepo.list} is untouched';
    for (final (name, files, calls) in [
      ('documents', {'docs/a.md': 'a', 'README.md': 'a'}, <String>[]),
      ('the helper', {'native/Sources/One.swift': untouched}, ['swift']),
      (
        'fixtures of both',
        {'protocol/fixtures/a.json': 'a'},
        ['pub', 'analyze', 'swift'],
      ),
      (
        'the window and a document',
        {'lib/a.dart': 'a', 'docs/a.md': 'a'},
        ['pub', 'analyze'],
      ),
    ]) {
      test(name, () {
        repo.branch('one', files);
        final result = repo.run('land.sh', ['one']);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(repo.calls, calls);
      });
    }

    test('nothing outside a landing', () {
      final result = repo.run('landing_check.sh', []);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('scripts/land.sh <branch> runs it'));
    });
  });

  group('a red check', () {
    void red(List<String> words) {
      final main = repo.at('main');
      final result = repo.run('land.sh', ['one']);
      expect(result.exitCode, 10, reason: '${result.stderr}');
      for (final word in words) {
        expect(result.stdout, contains(word));
      }
      expect(repo.at('main'), main);
    }

    test('shows what its step said, and the step last', () {
      repo
        ..branch('one', {'lib/one.dart': 'one'})
        ..during('analyze', 'echo "undefined name fox"; exit 1');
      red(['undefined name fox\nred: flutter analyze\n']);
    });

    test('a file of the helper missing from the list, with its line', () {
      repo.branch('one', {'native/Sources/New.swift': 'new'});
      red([
        'missing: native/Sources/New.swift',
        r'  $(SRCROOT)/../native/Sources/New.swift',
      ]);
      expect(repo.calls, isEmpty);
    });
  });

  test('the conventions that came with main are named', () {
    repo
      ..branch('one', {'docs/one.md': 'one'})
      ..branch('two', {'docs/two.md': 'two'})
      ..commit('neighbour', {'docs/conventions.md': 'rules'});
    const words = 'read them again:\n  docs/conventions.md\n';
    expect(repo.run('land.sh', ['one']).stdout, contains(words));
    repo.branch('three', {'docs/conventions.md': 'its own rules'});
    expect(repo.run('land.sh', ['three']).stdout, isNot(contains(words)));
  });

  group('the wrapper', () {
    const old = 'echo "usage: saqlume-run [--label LABEL]" >&2\n';
    final installed = Platform.isMacOS
        ? 'home/Library/Application Support/Saqlume/bin/saqlume-run'
        : 'home/.local/share/saqlume/bin/saqlume-run';

    /// Lands `one` with SAQLUME_RUN_BIN of [bin] and says whether the wrapper
    /// was built for it.
    bool builds(String? bin) {
      final result = repo.run(
        'land.sh',
        ['one'],
        more: {'SAQLUME_RUN_BIN': bin},
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(repo.at('main'), repo.at('one'));
      return repo.calls.contains('swift');
    }

    setUp(() {
      final wrapper = repo.read('bin/saqlume-run.body');
      repo
        ..branch('one', {'docs/one.md': 'one'})
        ..standIn(installed, wrapper, into: repo.root)
        ..during('swift', '''
mkdir -p "${repo.copy.path}/native/.build/debug"
cp -P "${repo.root.path}/bin/saqlume-run"* "${repo.copy.path}/native/.build/debug/"
''');
    });

    test('is the one installed', () => expect(builds(null), isFalse));

    test('is the one installed when the one named is older', () {
      repo.standIn('old', old, into: repo.root);
      expect(builds('${repo.root.path}/old'), isFalse);
    });

    test('is built when it is asked for', () => expect(builds(''), isTrue));

    for (final (name, text) in [
      ('is older than the scripts', old),
      ('fails', 'kill -9 \$\$\n'),
    ]) {
      test('is built when the one installed $name', () {
        repo.write('$installed.body', text, into: repo.root);
        expect(builds(null), isTrue);
      });
    }

    test('that cannot be built is a place not given', () {
      repo.during('swift', 'exit 1');
      final result = repo.run(
        'land.sh',
        ['one'],
        more: {'SAQLUME_RUN_BIN': ''},
      );
      expect(result.exitCode, 75);
      expect(result.stderr, contains('no saqlume-run to stand in the queues'));
    });
  });
}
