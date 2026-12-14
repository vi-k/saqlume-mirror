import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/file_base.dart';
import 'package:saqlume/project/worktree_facts.dart';

void main() {
  test('a rename is read from the -z list of name-status', () {
    final said = [
      'M',
      'kept.dart',
      'R087',
      'old/name.md',
      'new/name.md',
      'C100',
      'a.md',
      'copy.md',
      'A',
      'fresh.md',
      '',
    ].join('\u0000');
    expect(renamedFromIn(said, 'new/name.md'), 'old/name.md');
    expect(renamedFromIn(said, 'copy.md'), isNull);
    expect(renamedFromIn(said, 'fresh.md'), isNull);
    expect(renamedFromIn('', 'x'), isNull);
  });

  final git = findGit();
  group('against a real checkout', () {
    late String repo;
    late StreamController<String> events;
    late FileBases bases;
    final watched = <String>[];

    Future<void> run(List<String> arguments) async {
      final result = await Process.run(git!, [
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@t',
        ...arguments,
      ], workingDirectory: repo);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    void write(String name, Object text) {
      final file = File('$repo/$name')..parent.createSync(recursive: true);
      text is String
          ? file.writeAsStringSync(text)
          : file.writeAsBytesSync(text as List<int>);
    }

    /// The base of [name] once git has told it.
    Future<FileBase> baseOf(String name) async {
      final path = '$repo/$name';
      for (var i = 0; i < 500; i++) {
        if (bases.of(path) case final base?) return base;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('no answer for $name');
    }

    setUp(() async {
      repo = Directory.systemTemp
          .createTempSync('file_base_test')
          .resolveSymbolicLinksSync();
      await run(['init', '-q', '-b', 'main']);
      write('kept.md', 'one\ntwo\n');
      write('crlf.txt', 'a\r\nb\r\n');
      write('.gitignore', 'ignored.log\n');
      await run(['add', '.']);
      await run(['commit', '-q', '-m', 'one']);
      events = StreamController<String>.broadcast();
      watched.clear();
      bases = FileBases(
        watch: (folder) {
          watched.add(folder);
          return events.stream;
        },
        settle: const Duration(milliseconds: 20),
      );
    });

    tearDown(() async {
      bases.dispose();
      await events.close();
      Directory(repo).deleteSync(recursive: true);
    });

    test("a committed file's base is its text in the commit", () async {
      write('kept.md', 'one\nTWO\n');
      expect((await baseOf('kept.md')).text, 'one\ntwo\n');
    });

    test("a link's base is its target's text in the commit", () async {
      // The review of task 27's code, finding 8: the commit holds the
      // link's words, and its tab reads the target.
      Link('$repo/link.md').createSync('kept.md');
      await run(['add', '.']);
      await run(['commit', '-q', '-m', 'link']);
      expect((await baseOf('link.md')).text, 'one\ntwo\n');
    });

    test('a file all in CRLF is read with LF, as its tab reads it', () async {
      expect((await baseOf('crlf.txt')).text, 'a\nb\n');
    });

    test('a new file has an empty base', () async {
      write('fresh.md', 'new\n');
      expect((await baseOf('fresh.md')).text, '');
    });

    test('an ignored file has none', () async {
      write('ignored.log', 'noise\n');
      expect(await baseOf('ignored.log'), FileBase.none);
    });

    test('a file outside git has none', () async {
      final outside = Directory.systemTemp.createTempSync('file_base_out');
      addTearDown(() => outside.deleteSync(recursive: true));
      final path = '${outside.resolveSymbolicLinksSync()}/loose.md';
      File(path).writeAsStringSync('x');
      FileBase? base;
      for (var i = 0; i < 200 && base == null; i++) {
        base = bases.of(path);
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(base, FileBase.none);
    });

    test('a file not UTF-8 in the commit has none', () async {
      write('latin.txt', [0x63, 0x61, 0x66, 0xE9, 0x0A]);
      await run(['add', '.']);
      await run(['commit', '-q', '-m', 'latin']);
      expect(await baseOf('latin.txt'), FileBase.none);
    });

    test('a renamed file is told against its old path', () async {
      await run(['mv', 'kept.md', 'moved.md']);
      write('moved.md', 'one\ntwo\nthree\n');
      expect((await baseOf('moved.md')).text, 'one\ntwo\n');
    });

    test('a branch with no commit yet: every file is new', () async {
      await run(['checkout', '-q', '--orphan', 'empty']);
      expect((await baseOf('kept.md')).text, '');
    });

    test('a commit reads the base again once HEAD moves', () async {
      write('kept.md', 'one\nTWO\n');
      expect((await baseOf('kept.md')).text, 'one\ntwo\n');
      expect(watched, contains('$repo/.git'));
      await run(['commit', '-q', '-am', 'two']);
      var told = 0;
      bases.addListener(() => told++);
      events.add('$repo/.git/objects/ab/cdef');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(told, 0, reason: "git's objects read nothing again");
      events.add('$repo/.git/refs/heads/main');
      for (var i = 0; i < 200 && told == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(bases.of('$repo/kept.md')?.text, 'one\nTWO\n');
    });

    test('a rename staged later is seen once the index changes', () async {
      write('later.md', 'one\ntwo\n');
      expect((await baseOf('later.md')).text, '');
      File('$repo/kept.md').deleteSync();
      await run(['add', '-A']);
      var told = 0;
      bases.addListener(() => told++);
      events.add('$repo/.git/index');
      for (var i = 0; i < 200 && told == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(bases.of('$repo/later.md')?.text, 'one\ntwo\n');
    });

    test('a path let go is not answered, and its watch stops', () async {
      final path = '$repo/kept.md';
      expect(bases.of(path), isNull);
      bases.keep(const []);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      bases.keep([path]);
      expect(bases.of(path), isNull, reason: 'asked again, not kept');
      expect((await baseOf('kept.md')).text, 'one\ntwo\n');
    });
  }, skip: git == null ? 'no git on this machine' : false);
}
