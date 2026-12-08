import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/other_copy.dart';

/// A repository with a worktree under it and another beside, on the disk as
/// git makes them: `.git` a folder in the checkout, a file in a worktree.
void main() {
  late String repo;
  late String one;
  late String two;
  late String elsewhere;

  bool exists(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
  String? read(String path) {
    try {
      return File(path).readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  String worktree(String main, String name) {
    final folder = '$main/.claude/worktrees/$name';
    Directory('$main/.git/worktrees/$name').createSync(recursive: true);
    Directory('$folder/app').createSync(recursive: true);
    File('$folder/.git')
        .writeAsStringSync('gitdir: $main/.git/worktrees/$name\n');
    return folder;
  }

  setUp(() {
    final room = Directory.systemTemp.createTempSync('saqlume-other-copy');
    addTearDown(() => room.deleteSync(recursive: true));
    repo = '${room.path}/hisbible';
    Directory('$repo/app').createSync(recursive: true);
    one = worktree(repo, 'stage4-2');
    two = worktree(repo, 'stage4-3');
    elsewhere = '${room.path}/saqlume';
    Directory('$elsewhere/.git').createSync(recursive: true);
  });

  OtherCopy? of(String session, String shell) =>
      otherCopyOf(session: session, shell: shell, exists: exists, read: read);

  test('a session gone into a worktree leaves the shell in the checkout', () {
    expect(
      of(one, repo),
      OtherCopy(
        session: one,
        shell: repo,
        to: one,
        sessionIsMain: false,
        shellIsMain: true,
      ),
    );
  });

  test('cd keeps the folder the shell is in when the copy has it', () {
    expect(of(one, '$repo/app')?.to, '$one/app');
    Directory('$repo/docs').createSync();
    expect(of(one, '$repo/docs')?.to, one, reason: 'no docs in the worktree');
  });

  test('back in the checkout, and from one worktree to another', () {
    expect(
      of(repo, '$one/app'),
      OtherCopy(
        session: repo,
        shell: one,
        to: '$repo/app',
        sessionIsMain: true,
        shellIsMain: false,
      ),
    );
    expect(of(two, one)?.to, two);
  });

  test('nothing in the same copy, in another repository or outside git', () {
    expect(of(one, '$one/app'), isNull);
    expect(of(repo, '$repo/app'), isNull);
    expect(of(one, elsewhere), isNull, reason: "the owner's own cd");
    expect(of(one, Directory.systemTemp.path), isNull);
  });

  test('a path is one word of the shell', () {
    expect(shellWord('/a b/c'), "'/a b/c'");
    expect(shellWord("/it's"), r"'/it'\''s'");
  });
}
