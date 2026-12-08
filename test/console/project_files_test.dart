import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/project_files.dart';

/// The owner's question of 2026-11-11, «в файлах документации файлы часто
/// записаны без пути. мы может искать такие файлы в проекте и предлагать
/// открыть их?».
void main() {
  late Directory room;
  late String root;

  setUp(() {
    room = Directory.systemTemp.createTempSync('saqlume-project-files');
    root = room.path;
    for (final path in [
      'lib/markdown/md_view.dart',
      'lib/console/md_view.dart',
      'md_view.dart',
      'test/markdown/md_view_test.dart',
      '.claude/worktrees/x/lib/markdown/md_view.dart',
      'build/macos/md_view.dart',
      'node_modules/a/md_view.dart',
    ]) {
      File('$root/$path').createSync(recursive: true);
    }
  });

  tearDown(() => room.deleteSync(recursive: true));

  test('a name is found anywhere in the project, nearest first', () {
    expect(findInProjectNow(root, 'md_view.dart'), [
      '$root/md_view.dart',
      '$root/lib/console/md_view.dart',
      '$root/lib/markdown/md_view.dart',
    ]);
  });

  test('a path without its first folders is found by its end', () {
    expect(findInProjectNow(root, 'markdown/md_view.dart'), [
      '$root/lib/markdown/md_view.dart',
    ]);
  });

  // An agent's build named without its folders: «да, пусть ищет и в
  // основной копии» (the owner, 2026-11-16), for `Авер_usfm.zip` in
  // `aver-sources/build/` of the main checkout.
  test('what builds make is looked in only when the rest has none', () {
    File('$root/tools/build/Авер_usfm.zip').createSync(recursive: true);
    expect(findInProjectNow(root, 'Авер_usfm.zip'), [
      '$root/tools/build/Авер_usfm.zip',
    ]);
    expect(
      findInProjectNow(root, 'md_view.dart'),
      isNot(contains('$root/build/macos/md_view.dart')),
      reason: 'found elsewhere, the builds are passed by',
    );
  });

  // The owner on 2026-11-21: «в сессии hisbible не открывается файл
  // настройки-низ-тёмная.png». The disk kept `ё` as `е` and a mark, the
  // conversation wrote it as one letter, and `-светлая`, with no `ё`,
  // opened.
  test('a name is found in either form of its letters', () {
    const one = 'тёмная';
    const two = 'те\u0308мная';
    File('$root/bench/a/низ-$two.png').createSync(recursive: true);
    File('$root/bench/b/верх-$one.png').createSync(recursive: true);
    File('$root/bench/$two/край.png').createSync(recursive: true);
    expect(findInProjectNow(root, 'низ-$one.png'), [
      '$root/bench/a/низ-$one.png',
    ]);
    expect(findInProjectNow(root, 'верх-$two.png'), [
      '$root/bench/b/верх-$two.png',
    ]);
    expect(findInProjectNow(root, '$one/край.png'), [
      '$root/bench/$one/край.png',
    ]);
    for (final path in [
      ...findInProjectNow(root, 'низ-$one.png'),
      ...findInProjectNow(root, 'верх-$two.png'),
      ...findInProjectNow(root, '$one/край.png'),
    ]) {
      expect(File(path).existsSync(), isTrue, reason: path);
    }
  }, tags: 'macos');

  test('a folder or a link with the name is no file', () {
    Directory('$root/docs/notes.md').createSync(recursive: true);
    Link('$root/docs/link.md').createSync('$root/md_view.dart');
    expect(findInProjectNow(root, 'notes.md'), isEmpty);
    expect(findInProjectNow(root, 'link.md'), isEmpty);
  });

  // The owner on 2026-11-21: «в сессии saqlume-chat не открывается
  // 2026-11-21-app-scope-astra.md», an answer an agent kept in `.git/wip`
  // and named without the folder.
  test('hidden folders are looked in last, to the nearest level', () {
    for (final path in [
      '.git/wip/answer.md',
      '.claude/worktrees/x/notes/answer.md',
      '.git/wip/md_view.dart',
    ]) {
      File('$root/$path').createSync(recursive: true);
    }
    expect(findInProjectNow(root, 'answer.md'), ['$root/.git/wip/answer.md']);
    expect(
      findInProjectNow(root, 'md_view.dart'),
      isNot(contains('$root/.git/wip/md_view.dart')),
      reason: 'found elsewhere, the hidden folders are passed by',
    );
  });

  test('a name nowhere is nothing', () {
    expect(findInProjectNow(root, 'gone.md'), isEmpty);
  });

  test('the search runs apart and finds the same', () async {
    expect(await findInProject(root, 'markdown/md_view.dart'), [
      '$root/lib/markdown/md_view.dart',
    ]);
  });

  test("a project is the nearest folder up with a .git, a worktree's own", () {
    Directory('$root/.git').createSync();
    Directory('$root/wt/docs').createSync(recursive: true);
    File('$root/wt/.git').writeAsStringSync('gitdir: x\n');
    expect(checkoutOf('$root/lib/markdown', exists: _exists), root);
    expect(checkoutOf('$root/wt/docs', exists: _exists), '$root/wt');
    expect(checkoutOf('/', exists: (_) => false), isNull);
  });
}

bool _exists(String path) =>
    FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
