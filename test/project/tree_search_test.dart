import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/tree_search.dart';
import 'package:saqlume/project/worktree_facts.dart' show findGit;

void main() {
  test('the rows a filter leaves: names holding it, either case, the '
      'folders down to them open, folders first, the Finder\'s order', () {
    final rows = filteredRows('/r', [
      'b10.md',
      'b9.md',
      'z/B1.md',
      'a/x.txt',
      'a/c/b.md',
    ], 'b').rows;
    expect(
      [for (final row in rows) (row.path, row.depth, row.folder, row.open)],
      [
        ('/r/a', 1, true, true),
        ('/r/a/c', 2, true, true),
        ('/r/a/c/b.md', 3, false, false),
        ('/r/z', 1, true, true),
        ('/r/z/B1.md', 2, false, false),
        ('/r/b9.md', 1, false, false),
        ('/r/b10.md', 1, false, false),
      ],
    );
  });

  // The owner on 2026-11-30: «введя capbook, я хочу найти файл
  // capture_book. так работает быстрый поиск файлов в vscode (Cmd-p)».
  test('the letters typed fall in a name in their order, gaps between '
      'them, as VS Code\'s quick open finds files', () {
    expect(matchName('capture_book.dart', 'capbook')?.letters, [
      0, 1, 2, 8, 9, 10, 11, //
    ]);
    expect(matchName('CaptureBook.dart', 'capbook')?.letters, [
      0, 1, 2, 7, 8, 9, 10, //
    ]);
    // Spaces typed are left out.
    expect(matchName('capture_book.dart', 'cap book'), isNotNull);
    // Out of order, or a letter missing: no file.
    expect(matchName('capture_book.dart', 'bookcap'), isNull);
    expect(matchName('capture_book.dart', 'capbookz'), isNull);
    expect(matchName('ab', 'abc'), isNull);
    // Of the ways the letters fall, word starts and letters together win:
    // `fb` takes the f and the b that start words, not the first b.
    expect(matchName('abfile_block.dart', 'fb')?.letters, [2, 7]);
    expect(matchName('files_block.dart', 'block')?.letters, [6, 7, 8, 9, 10]);
    // A name whose letters stand together scores over one where they are
    // scattered, and a word's start over a word's middle.
    int score(String name, String query) => matchName(name, query)!.score;
    expect(
      score('book.dart', 'book'),
      greaterThan(score('b_o_o_k.md', 'book')),
    );
    expect(
      score('my_book.md', 'book'),
      greaterThan(score('mybook.md', 'book')),
    );
  });

  test('the file found best is Enter\'s, and past the most kept the best '
      'stay', () {
    final found = filteredRows('/r', [
      'lib/cxaxpxbxoxoxk.md',
      'lib/capture_book.dart',
      'notes.md',
    ], 'capbook');
    expect(found.best, '/r/lib/capture_book.dart');
    expect(
      [
        for (final row in found.rows)
          if (!row.folder) row.path,
      ],
      ['/r/lib/capture_book.dart', '/r/lib/cxaxpxbxoxoxk.md'],
    );
    expect(found.letters['/r/lib/capture_book.dart'], [0, 1, 2, 8, 9, 10, 11]);
    expect(found.letters['/r/lib'], isNull);

    final kept = filteredRows(
      '/r',
      ['a/bxxxxxxxook.md', 'b/book.md', 'c/bxxook.md'],
      'book',
      most: 2,
    );
    expect(
      [
        for (final row in kept.rows)
          if (!row.folder) row.name,
      ],
      ['book.md', 'bxxook.md'],
    );
    expect(kept.best, '/r/b/book.md');
    expect(filteredRows('/r', ['a.md'], 'zz').best, isNull);
  });

  test('outside git every file is read, git\'s own folder never', () async {
    final root = Directory.systemTemp.createTempSync('tree_search_test');
    addTearDown(() => root.deleteSync(recursive: true));
    File('${root.path}/a.md').createSync();
    File('${root.path}/lib/b.dart').createSync(recursive: true);
    File('${root.path}/x/.git/HEAD').createSync(recursive: true);
    final found = await everyFileOnDisk(most: 50000)(root.path);
    expect(found?..sort(), ['a.md', 'lib/b.dart']);
    // files.search_limit
    expect(await everyFileOnDisk(most: 1)(root.path), hasLength(1));
  });

  // Task 307: the filter looks through what the tree would show, without
  // the Finder's files the tree leaves out.
  test('the filter leaves out what the tree never shows: AppleDouble files '
      'and .DS_Store, in git and outside it', () async {
    void lay(Directory root) {
      for (final path in [
        'main.dart',
        '._main.dart',
        '.DS_Store',
        '.._x',
        'a._b',
        'lib/b.dart',
        'lib/._b.dart',
      ]) {
        File('${root.path}/$path').createSync(recursive: true);
      }
    }

    const kept = ['.._x', 'a._b', 'lib/b.dart', 'main.dart'];
    final bare = Directory.systemTemp.createTempSync('tree_search_test');
    addTearDown(() => bare.deleteSync(recursive: true));
    lay(bare);
    expect((await everyFileOnDisk(most: 50000)(bare.path))?..sort(), kept);

    final git = findGit();
    if (git == null) return markTestSkipped('no git on this Mac');
    final checkout = Directory.systemTemp.createTempSync('tree_search_git');
    addTearDown(() => checkout.deleteSync(recursive: true));
    await Process.run(git, ['init', '-q'], workingDirectory: checkout.path);
    lay(checkout);
    expect(
      (await everyFileOnDisk(git: git, most: 50000)(checkout.path))?..sort(),
      kept,
    );
  }, tags: 'macos');
}
