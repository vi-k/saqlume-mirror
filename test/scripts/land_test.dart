import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'landing_repo.dart';

/// `scripts/land.sh` on a repository of the case's own (task 537).
void main() {
  late LandingRepo repo;

  setUp(() {
    repo = LandingRepo();
    addTearDown(repo.dispose);
  });

  test('a branch behind main is rebased, checked and landed', () {
    repo
      ..branch('fox/one', {'lib/one.dart': 'one'})
      ..commit('neighbour', {'lib/two.dart': 'two'});
    final result = repo.run('land.sh', ['fox/one']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(repo.at('main'), repo.at('fox/one'));
    expect(repo.git(['log', '--format=%s']), 'fox/one\nneighbour\nstart');
    // The localisations first: the analyzer is red without a new string.
    expect(repo.calls, ['pub', 'analyze']);
    expect(repo.locks, isEmpty);
  });

  test('two branches of one base land at the first try', () async {
    repo
      ..branch('one', {'lib/one.dart': 'one'})
      ..branch('two', {'lib/two.dart': 'two'})
      ..during('analyze', repo.gate('check'));
    final one = await repo.start('land.sh', ['one']);
    await repo.reached('check');
    final two = await repo.start('land.sh', ['two']);
    await two.says('waiting for saqlume-show.lock');
    repo.open('check');
    expect(await one.process.exitCode, 0, reason: one.output);
    expect(await two.process.exitCode, 0, reason: two.output);
    expect(repo.git(['log', '--format=%s']), 'two\none\nstart');
    expect(repo.locks, isEmpty);
  });

  test('a branch main already has is no error', () {
    repo.branch('one', {'lib/one.dart': 'one'});
    expect(repo.run('land.sh', ['one']).exitCode, 0);
    final again = repo.run('land.sh', ['one']);
    expect(again.exitCode, 0);
    expect(again.stdout, contains('main already has one'));
    expect(repo.calls, ['pub', 'analyze']);
  });

  group('what is checked', () {
    final list = '${LandingRepo.list} is untouched';
    for (final (name, files, calls) in [
      ('documents', {'docs/a.md': 'a', 'README.md': 'a'}, <String>[]),
      ('the helper', {'native/Sources/One.swift': list}, ['swift']),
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
  });

  group('refused', () {
    late String main;

    /// Lands `one`, which is refused with [code], and [words] in its output.
    void refused(int code, List<String> words) {
      main = repo.at('main');
      final result = repo.run('land.sh', ['one']);
      expect(result.exitCode, code, reason: '${result.stderr}');
      for (final word in [...words, 'not landed: one']) {
        expect(result.stderr, contains(word));
      }
      expect(repo.at('main'), main);
      expect(repo.locks, isEmpty);
    }

    test('a conflict leaves the branch as it was and names the file', () {
      repo
        ..branch('one', {'lib/лиса.dart': 'one'})
        ..commit('neighbour', {'lib/лиса.dart': 'two'});
      final before = repo.at('one');
      refused(9, ['a conflict with main', '  lib/лиса.dart']);
      expect(repo.at('one'), before);
      expect(
        repo.git(['status', '-b', '--porcelain'], into: repo.copyOf('one')),
        '## one',
      );
      expect(repo.calls, isEmpty);
    });

    test('a red check leaves the branch rebased and shows the output', () {
      repo
        ..branch('one', {'lib/one.dart': 'one'})
        ..commit('neighbour', {'lib/two.dart': 'two'})
        ..during('analyze', 'echo "undefined name fox"; exit 1');
      refused(10, ['red: flutter analyze', 'undefined name fox']);
      expect(repo.git(['merge-base', 'main', 'one']), main);
    });

    test('a file of the helper missing from the list', () {
      repo.branch('one', {'native/Sources/New.swift': 'new'});
      refused(8, ['missing: native/Sources/New.swift']);
      expect(repo.calls, isEmpty);
    });

    test('a copy with edits', () {
      repo
        ..branch('one', {'lib/one.dart': 'one'})
        ..write('lib/one.dart', 'edited', into: repo.copyOf('one'));
      refused(2, ['has edits', 'lib/one.dart']);
    });

    test('a copy edited while it is checked', () {
      repo
        ..branch('one', {'lib/one.dart': 'one'})
        ..during('analyze', 'echo edited >lib/one.dart');
      refused(2, ['has edits', 'lib/one.dart']);
    });

    test('a copy with an unfinished merge', () {
      repo
        ..branch('one', {'lib/one.dart': 'one'})
        ..branch('two', {'lib/two.dart': 'two'})
        ..git([
          'merge',
          '-q',
          '--no-commit',
          '--no-ff',
          'two',
        ], into: repo.copyOf('one'));
      refused(2, ['unfinished git operation (MERGE_HEAD)']);
    });

    test('a branch in no copy, and none at all', () {
      refused(2, ['there is no branch one']);
      repo
        ..branch('one', {'lib/one.dart': 'one'})
        ..git(['worktree', 'remove', repo.copyOf('one').path]);
      refused(2, ['checked out in no copy']);
    });

    test('a main checkout on another branch', () {
      repo
        ..branch('one', {'lib/one.dart': 'one'})
        ..git(['checkout', '-q', '-b', 'other']);
      refused(2, ["is on 'other', not main"]);
    });
  });

  test('a merge past the lock has the branch rebased and checked again', () {
    repo
      ..branch('one', {'lib/one.dart': 'one'})
      ..during('analyze', repo.mergePast('lib/past.dart'));
    final result = repo.run('land.sh', ['one']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(repo.git(['log', '--format=%s']), 'one\npast\nstart');
    expect(repo.calls, ['pub', 'analyze', 'pub', 'analyze']);
  });

  group('what to look at once more', () {
    void apart() => repo
      ..commit('shared', {'lib/shared.dart': '1\n2\n3\n4\n5\n6\n7\n'})
      ..branch('one', {
        'lib/shared.dart': 'one\n2\n3\n4\n5\n6\n7\n',
        'lib/own.dart': 'own',
      })
      ..commit('neighbour', {
        'lib/shared.dart': '1\n2\n3\n4\n5\n6\nseven\n',
        'lib/other.dart': 'other',
        'AGENTS.md': 'rules',
      });

    Matcher named() => allOf(
      contains('run the tests around them:\n  lib/shared.dart\nthe rules'),
      contains('read them again:\n  AGENTS.md\n'),
    );

    test('the files both changed and the rules that came', () {
      apart();
      expect(repo.run('land.sh', ['one']).stdout, named());
    });

    // Git told it as the new name alone, and `main` had the old one.
    test('a file the branch renamed is named by the name main changed', () {
      const lines = '1\n2\n3\n4\n5\n6\n';
      repo
        ..commit('shared', {'lib/old.dart': '${lines}7\n'})
        ..branch('one', {'lib/own.dart': 'own'});
      final copy = repo.copyOf('one');
      repo
        ..git(['mv', 'lib/old.dart', 'lib/new.dart'], into: copy)
        ..commit('renamed', {'lib/new.dart': 'one\n${lines}7\n'}, into: copy)
        ..commit('neighbour', {'lib/old.dart': '${lines}seven\n'});
      final result = repo.run('land.sh', ['one']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('run the tests around them:\n  lib/old'));
    });

    // The second time the branch stands on the `main` that brought them.
    test('they are named after a red check too', () {
      apart();
      repo.during('analyze', 'exit 1');
      expect(repo.run('land.sh', ['one']).exitCode, 10);
      repo.during('analyze', '');
      final result = repo.run('land.sh', ['one']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, named());
      expect(repo.exists('copy/.git/landing-bases/one'), isFalse);
    });
  });

  group('the lock', () {
    test('of a holder that is gone is taken over', () {
      final gone = Process.runSync('/bin/bash', [
        '-c',
        r'echo $$',
      ]).stdout.toString().trim();
      repo
        ..branch('one', {'docs/one.md': 'one'})
        ..write('.git/saqlume-show.lock/holder', '$gone fox\n');
      final result = repo.run('land.sh', ['one']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('is gone; taking it over'));
    });

    test('of a living holder is waited for, and left to it', () {
      repo
        ..branch('one', {'docs/one.md': 'one'})
        ..write('.git/saqlume-show.lock/holder', '$pid fox\n');
      final result = repo.run('land.sh', ['one']);
      expect(result.exitCode, 6);
      expect(result.stderr, contains('was not free in 0 s: $pid fox'));
      expect(repo.locks, ['saqlume-show.lock']);
    });

    test('is let go at a signal, with the check it was running', () async {
      repo
        ..branch('one', {'lib/one.dart': 'one'})
        ..during(
          'analyze',
          'echo \$\$ >"${repo.root.path}/pid"\n'
              '${repo.gate('check')}',
        );
      final run = await repo.start('land.sh', ['one']);
      await repo.reached('check');
      final check = repo.read('pid').trim();
      run.process.kill();
      expect(await run.process.exitCode, 143);
      expect(repo.locks, isEmpty);
      expect(Process.runSync('/bin/ps', ['-p', check]).exitCode, 1);
    });
  });
}
