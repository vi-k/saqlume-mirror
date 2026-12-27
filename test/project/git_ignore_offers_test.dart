import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/git_ignore_offers.dart';
import 'package:saqlume/project/worktree_facts.dart';

/// Waits until [ignore] tells its listeners, or fails in ten seconds.
Future<void> _heard(GitIgnoreOffers ignore) {
  final heard = Completer<void>();
  void listener() {
    ignore.removeListener(listener);
    heard.complete();
  }

  ignore.addListener(listener);
  return heard.future.timeout(const Duration(seconds: 10));
}

/// Git without the settings and excludes of this Mac's user, which could
/// ignore a `TODO.md` of every project: what [home] holds instead.
Map<String, String> _bare(String home) => {
  'HOME': home,
  'XDG_CONFIG_HOME': home,
  'GIT_CONFIG_NOSYSTEM': '1',
  'LC_ALL': 'C',
};

/// A [GitIgnoreOffers] asking git as [_bare] runs it.
GitIgnoreOffers _ignoreOf(String git, String home) => GitIgnoreOffers(
  findGit: () => git,
  runner: (git) =>
      (arguments, {required folder}) => Process.run(
        git,
        arguments,
        workingDirectory: folder,
        environment: _bare(home),
      ),
);

/// What git says of the file at [path], asked by a new [GitIgnoreOffers].
Future<bool> _untracked(GitIgnoreOffers ignore, String path) async {
  final heard = _heard(ignore);
  expect(ignore.untracked(path), isFalse, reason: 'not asked yet');
  await heard;
  return ignore.untracked(path);
}

void main() {
  group('the line of .gitignore', () {
    test('anchors the path at the top', () {
      expect(gitIgnoreLineOf('TODO.md'), '/TODO.md');
      expect(gitIgnoreLineOf('notes/TODO.md'), '/notes/TODO.md');
    });

    test('escapes the wildcards and a backslash', () {
      expect(gitIgnoreLineOf(r'a*b?[c]\d.md'), r'/a\*b\?\[c]\\d.md');
    });

    test('escapes the spaces it ends with, which git drops', () {
      expect(gitIgnoreLineOf('my tasks  '), r'/my tasks\ \ ');
      expect(gitIgnoreLineOf('tab\t'), '/tab\t');
    });

    test('is none for a name with a line break', () {
      expect(gitIgnoreLineOf('a\nb'), isNull);
      expect(gitIgnoreLineOf('a\rb'), isNull);
    });
  });

  group('appended to .gitignore', () {
    late Directory folder;
    late File file;

    setUp(() {
      folder = Directory.systemTemp.createTempSync('todo_ignore_test');
      file = File('${folder.path}/.gitignore');
    });

    tearDown(() => folder.deleteSync(recursive: true));

    test('makes the file when there is none', () async {
      await appendGitIgnoreLine(file, '/TODO.md');
      expect(file.readAsStringSync(), '/TODO.md\n');
    });

    test('goes on a line of its own', () async {
      file.writeAsStringSync('build');
      await appendGitIgnoreLine(file, '/TODO.md');
      expect(file.readAsStringSync(), 'build\n/TODO.md\n');
      await appendGitIgnoreLine(file, '/NOTES.md');
      expect(file.readAsStringSync(), 'build\n/TODO.md\n/NOTES.md\n');
    });

    test("keeps the file's own line breaks", () async {
      file.writeAsStringSync('build\r\n.dart_tool');
      await appendGitIgnoreLine(file, '/TODO.md');
      expect(file.readAsStringSync(), 'build\r\n.dart_tool\r\n/TODO.md\r\n');
    });

    test('leaves bytes that are not UTF-8 as they are', () async {
      file.writeAsBytesSync([0xFF, 0x0A]);
      await appendGitIgnoreLine(file, '/TODO.md');
      expect(file.readAsBytesSync(), [0xFF, 0x0A, ...'/TODO.md\n'.codeUnits]);
    });
  });

  group('without git', () {
    test('offers nothing and adds nothing', () async {
      final ignore = GitIgnoreOffers.off();
      addTearDown(ignore.dispose);
      expect(ignore.offers('/p/TODO.md'), isFalse);
      expect(await ignore.add('/p/TODO.md'), isFalse);
      expect(ignore.failed('/p/TODO.md'), isFalse);
    });
  });

  group('with a git that says', () {
    late List<List<String>> asked;
    late String status;
    late DateTime now;
    late GitIgnoreOffers ignore;

    setUp(() {
      asked = [];
      status = '?? TODO.md\n';
      now = DateTime(2026, 11, 13);
      ignore = GitIgnoreOffers(
        findGit: () => 'git',
        runner: (_) => (arguments, {required folder}) async {
          asked.add(arguments);
          return ProcessResult(0, 0, status, '');
        },
        now: () => now,
      );
    });

    tearDown(() => ignore.dispose());

    test('asks once while the answer is fresh, again after', () async {
      final heard = _heard(ignore);
      expect(ignore.offers('/p/TODO.md'), isFalse);
      expect(ignore.offers('/p/TODO.md'), isFalse, reason: 'being asked');
      await heard;
      expect(ignore.offers('/p/TODO.md'), isTrue);
      expect(asked, [
        ['status', '--porcelain=v1', '--ignored', '--', ':(literal)TODO.md'],
      ]);
      now = now.add(ignore.fresh);
      status = '!! TODO.md\n';
      final again = _heard(ignore);
      expect(ignore.offers('/p/TODO.md'), isTrue, reason: 'the last answer');
      await again;
      expect(ignore.offers('/p/TODO.md'), isFalse);
      expect(asked, hasLength(2));
    });

    test('offers nothing for a file git keeps', () async {
      status = '';
      final heard = _heard(ignore);
      ignore.offers('/p/TODO.md');
      await heard;
      expect(ignore.untracked('/p/TODO.md'), isFalse);
    });

    test('takes the offer away when dismissed', () async {
      final heard = _heard(ignore);
      ignore.offers('/p/TODO.md');
      await heard;
      ignore.dismiss('/p/TODO.md');
      expect(ignore.offers('/p/TODO.md'), isFalse);
      expect(ignore.untracked('/p/TODO.md'), isTrue);
    });
  });

  final git = findGit();
  group('asked of git itself', () {
    late Directory temporary;
    late String project;
    late String home;

    /// A new [GitIgnoreOffers] of the case's git.
    GitIgnoreOffers fresh() {
      final ignore = _ignoreOf(git!, home);
      addTearDown(ignore.dispose);
      return ignore;
    }

    Future<bool> untracked(String path) => _untracked(fresh(), path);

    Future<void> ok(List<String> arguments, String folder) async {
      final result = await Process.run(
        git!,
        ['-c', 'user.name=t', '-c', 'user.email=t@t', ...arguments],
        workingDirectory: folder,
        environment: _bare(home),
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    setUp(() async {
      temporary = Directory.systemTemp.createTempSync('todo_ignore_test');
      project = '${temporary.resolveSymbolicLinksSync()}/p';
      home = '${temporary.resolveSymbolicLinksSync()}/home';
      Directory(project).createSync();
      Directory(home).createSync();
      await ok(['init', '-q', '-b', 'main'], project);
      await ok(['commit', '-q', '--allow-empty', '-m', 'one'], project);
    });

    tearDown(() => temporary.deleteSync(recursive: true));

    test('a file at the top: untracked, then ignored', () async {
      final path = '$project/TODO.md';
      File(path).writeAsStringSync('- a\n');
      expect(await untracked(path), isTrue);
      final ignore = fresh();
      expect(await ignore.add(path), isTrue);
      expect(ignore.offers(path), isFalse, reason: 'gone at once');
      expect(File('$project/.gitignore').readAsStringSync(), '/TODO.md\n');
      expect(await untracked(path), isFalse);
    }, tags: 'macos');

    test('a file in a folder git has not seen', () async {
      Directory('$project/notes').createSync();
      final path = '$project/notes/TODO.md';
      File(path).writeAsStringSync('- a\n');
      expect(await untracked(path), isTrue);
      final ignore = fresh();
      expect(await ignore.add(path), isTrue);
      expect(
        File('$project/.gitignore').readAsStringSync(),
        '/notes/TODO.md\n',
      );
      expect(await untracked(path), isFalse);
    }, tags: 'macos');

    test('a file git keeps is not offered', () async {
      final path = '$project/TODO.md';
      File(path).writeAsStringSync('- a\n');
      await ok(['add', 'TODO.md'], project);
      await ok(['commit', '-q', '-m', 'tasks'], project);
      expect(await untracked(path), isFalse);
      File(path).writeAsStringSync('- a\n- b\n');
      expect(await untracked(path), isFalse, reason: 'changed, still kept');
    }, tags: 'macos');

    test('a folder that is not a checkout: nothing, and add fails', () async {
      final away = '${temporary.resolveSymbolicLinksSync()}/away';
      Directory(away).createSync();
      final path = '$away/TODO.md';
      File(path).writeAsStringSync('- a\n');
      expect(await untracked(path), isFalse);
      final ignore = fresh();
      expect(await ignore.add(path), isFalse);
      expect(ignore.failed(path), isTrue);
      expect(File('$away/.gitignore').existsSync(), isFalse);
    }, tags: 'macos');
  }, skip: git == null ? 'no git on this Mac' : null);
}
