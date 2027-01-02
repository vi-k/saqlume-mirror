import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/file_tree.dart';
import 'package:saqlume/project/worktree_facts.dart' show findGit;

/// A disk of folders in memory: each folder's entries by its whole path, a
/// name ending in `/` a folder.
class _Disk {
  _Disk(this.folders);

  final Map<String, List<String>> folders;
  final reads = <String>[];

  Future<List<TreeEntry>?> list(String folder) async {
    reads.add(folder);
    final names = folders[folder];
    if (names == null) return null;
    return [
      for (final name in names)
        name.endsWith('/')
            ? (name: name.substring(0, name.length - 1), folder: true)
            : (name: name, folder: false),
    ];
  }
}

void main() {
  late _Disk disk;
  late StreamController<String> heard;
  final told = <(String, Set<String>)>[];

  FileTree tree({IgnoredAsk? ignored}) => FileTree(
    list: disk.list,
    ignored: ignored,
    watch: (_) => heard.stream,
    settle: Duration.zero,
    onOpenChanged: (root, open) => told.add((root, open)),
  );

  List<String> shown(FileTree tree) => [
    for (final row in tree.rows)
      '${'  ' * row.depth}${row.folder ? (row.open ? '▾ ' : '▸ ') : ''}'
          '${row.name}${row.ignored ? ' ·' : ''}',
  ];

  setUp(() {
    disk = _Disk({
      '/p': [
        'b.txt',
        'lib/',
        '.git/',
        '.DS_Store',
        'A.md',
        '.claude/',
        'file10',
        'file9',
      ],
      '/p/lib': ['main.dart', 'src/'],
      '/p/lib/src': ['x.dart'],
      '/w': ['w.md'],
    });
    heard = StreamController<String>.broadcast();
    told.clear();
  });

  tearDown(() => heard.close());

  test('the first root is open: folders first, by name as the Finder '
      'orders them, without .git and .DS_Store', () async {
    final files = tree()..setRoots(['/p']);
    await pumpEventQueue();
    expect(shown(files), [
      '▾ p',
      '  ▸ .claude',
      '  ▸ lib',
      '  A.md',
      '  b.txt',
      '  file9',
      '  file10',
    ]);
    files.dispose();
  });

  // Task 307: on exFAT macOS writes an AppleDouble `._name` beside each
  // file; the tree leaves them out by the name's start alone. A folder by
  // that name is no AppleDouble file and is shown.
  test('the AppleDouble files beside files are not shown, a name with `._` '
      'elsewhere is, and so is a folder', () async {
    disk.folders['/p'] = ['._main.dart', 'main.dart', '.._x', 'a._b', '._lib/'];
    final files = tree()..setRoots(['/p']);
    await pumpEventQueue();
    expect(shown(files), [
      '▾ p',
      '  ▸ ._lib',
      '  .._x',
      '  a._b',
      '  main.dart',
    ]);
    files.dispose();
  });

  // Task 662: the Files stand on both sides of the window, each with a tree of
  // its own.
  test('the folders another tree opened and closed are taken, and nothing '
      'is told of it', () async {
    final files = tree()..setRoots(['/p']);
    await pumpEventQueue();
    files.setOpen('/p/.claude', open: true);
    told.clear();
    files.adoptOpen('/p', {'', 'lib', 'lib/src'});
    await pumpEventQueue();
    expect(files.openUnder('/p'), {'', 'lib', 'lib/src'});
    expect(shown(files), containsAllInOrder(['    ▾ src', '      x.dart']));
    files.adoptOpen('/p', {''});
    expect(files.openUnder('/p'), {''});
    // A root it does not show is none of its.
    files.adoptOpen('/w', {''});
    expect(files.openUnder('/w'), isEmpty);
    expect(told, isEmpty);
    files.dispose();
  });

  test('a root over the last stands closed, and opening it reads it', () async {
    final files = tree()..setRoots(['/p', '/w']);
    await pumpEventQueue();
    expect(shown(files).first, '▸ p');
    expect(disk.reads, isNot(contains('/p')));
    files.setOpen('/p', open: true);
    await pumpEventQueue();
    expect(shown(files), contains('  ▸ lib'));
    expect(told.last.$1, '/p');
    expect(told.last.$2, {''});
    files.dispose();
  });

  test('an opened folder shows what is in it, one step deeper, and is told '
      'from its root', () async {
    final files = tree()..setRoots(['/p']);
    await pumpEventQueue();
    files.setOpen('/p/lib', open: true);
    await pumpEventQueue();
    expect(shown(files).sublist(2, 5), [
      '  ▾ lib',
      '    ▸ src',
      '    main.dart',
    ]);
    expect(told.last.$1, '/p');
    expect(told.last.$2, {'', 'lib'});
    files.setOpen('/p/lib', open: false);
    expect(shown(files), contains('  ▸ lib'));
    expect(told.last.$1, '/p');
    expect(told.last.$2, {''});
    files.dispose();
  });

  test('what git ignores is quiet, and so is everything under it', () async {
    final files = tree(
      ignored: (folder, names) async => folder == '/p' ? {'lib'} : {},
    )..setRoots(['/p']);
    await pumpEventQueue();
    files.setOpen('/p/lib', open: true);
    await pumpEventQueue();
    files.setOpen('/p/lib/src', open: true);
    await pumpEventQueue();
    expect(
      shown(files),
      containsAll(['  ▾ lib ·', '    ▾ src ·', '      x.dart ·']),
    );
    expect(shown(files), contains('  A.md'));
    files.dispose();
  });

  test('a change heard under a folder read reads it again', () async {
    final files = tree()..setRoots(['/p']);
    await pumpEventQueue();
    disk.folders['/p'] = [...disk.folders['/p']!, 'new.md'];
    heard.add('/p/new.md');
    await pumpEventQueue();
    expect(shown(files), contains('  new.md'));
    files.dispose();
  });

  test('a change under a folder not read reads nothing', () async {
    final files = tree()..setRoots(['/p']);
    await pumpEventQueue();
    disk.reads.clear();
    heard.add('/p/lib/src/y.dart');
    await pumpEventQueue();
    expect(disk.reads, isEmpty);
    files.dispose();
  });

  test('the folders remembered open are open again, and one gone is '
      'forgotten', () async {
    final files = tree()
      ..setRoots(
        ['/p'],
        open: {
          '/p': {'/p', '/p/lib', '/p/lib/src', '/p/gone'},
        },
      );
    await pumpEventQueue();
    expect(shown(files), contains('      x.dart'));
    expect(files.isOpen('/p/gone'), isFalse);
    expect(told.last.$2, {'', 'lib', 'lib/src'});
    files.dispose();
  });

  test('reveal opens the folders down to a file', () async {
    final files = tree()..setRoots(['/p']);
    await pumpEventQueue();
    expect(await files.reveal('/p/lib/src/x.dart'), isTrue);
    expect(shown(files), contains('      x.dart'));
    expect(await files.reveal('/elsewhere/x'), isFalse);
    files.dispose();
  });

  test('collapse all leaves the root open and nothing under it', () async {
    final files = tree()..setRoots(['/p']);
    await pumpEventQueue();
    await files.reveal('/p/lib/src/x.dart');
    files.collapseAll('/p');
    expect(shown(files), contains('  ▸ lib'));
    expect(told.last.$1, '/p');
    expect(told.last.$2, {''});
    files.dispose();
  });

  test('a root nested in another is the root of its own paths', () async {
    final files = tree()..setRoots(['/p/lib', '/p']);
    expect(files.rootOf('/p/lib/main.dart'), '/p/lib');
    expect(files.rootOf('/p/A.md'), '/p');
    files.dispose();
  });

  test('a root nested in another is not shown again inside it, and its '
      'folders are its own', () async {
    disk.folders['/p/lib/src'] = ['x.dart', 'deep/'];
    disk.folders['/p/lib/src/deep'] = ['d.dart'];
    final files = tree()
      ..setRoots(
        ['/p', '/p/lib'],
        open: {
          '/p': {'/p'},
        },
      );
    await pumpEventQueue();
    files.setOpen('/p/lib/src', open: true);
    await pumpEventQueue();
    expect(shown(files), [
      '▾ p',
      '  ▸ .claude',
      '  A.md',
      '  b.txt',
      '  file9',
      '  file10',
      '▾ lib',
      '  ▾ src',
      '    ▸ deep',
      '    x.dart',
      '  main.dart',
    ]);
    expect(files.openUnder('/p'), {''});
    expect(files.openUnder('/p/lib'), {'', 'src'});
    files.collapseAll('/p');
    expect(files.isOpen('/p/lib/src'), isTrue);
    files.setOpenDeep('/p', open: false);
    expect(files.isOpen('/p/lib'), isTrue);
    files.setRoots(['/p/lib']);
    expect(files.isOpen('/p/lib/src'), isTrue);
    files.dispose();
  });

  test('a folder read does not close a root nested in it as gone', () async {
    // The main checkout read holds no `x`: the worktree in it is a root of
    // its own, and stays open.
    disk.folders['/p/x/w'] = ['w.md'];
    final files = tree()..setRoots(['/p', '/p/x/w']);
    await pumpEventQueue();
    files.setOpen('/p', open: true);
    await pumpEventQueue();
    expect(files.isOpen('/p/x/w'), isTrue);
    expect(shown(files).last, '  w.md');
    files.dispose();
  });

  test('roots taken away take their folders with them', () async {
    final files = tree()..setRoots(['/w', '/p']);
    await pumpEventQueue();
    files.setRoots(['/w']);
    await pumpEventQueue();
    expect(shown(files), ['▸ w']);
    files.dispose();
  });

  test('git says which names of a folder it ignores', () async {
    final git = findGit();
    if (git == null) return markTestSkipped('no git on this Mac');
    final folder = await Directory.systemTemp.createTemp('file-tree');
    addTearDown(() => folder.delete(recursive: true));
    await Process.run(git, ['init', '-q'], workingDirectory: folder.path);
    File('${folder.path}/.gitignore').writeAsStringSync('build/\n*.log\n');
    Directory('${folder.path}/build').createSync();
    File('${folder.path}/run.log').writeAsStringSync('');
    File('${folder.path}/kept.md').writeAsStringSync('');
    final ask = gitIgnoredAsk(git);
    expect(await ask(folder.path, ['build', 'run.log', 'kept.md']), {
      'build',
      'run.log',
    });
    expect(await ask(folder.path, ['kept.md']), isEmpty);
    final outside = await Directory.systemTemp.createTemp('file-tree-bare');
    addTearDown(() => outside.delete(recursive: true));
    expect(await ask(outside.path, ['a']), isEmpty);
  }, tags: 'macos');

  test('a folder lister reads files, folders and a link to a folder', () async {
    final folder = await Directory.systemTemp.createTemp('file-tree-list');
    addTearDown(() => folder.delete(recursive: true));
    Directory('${folder.path}/sub').createSync();
    File('${folder.path}/a.txt').writeAsStringSync('');
    Link('${folder.path}/to-sub').createSync('${folder.path}/sub');
    final entries = await listFolder(folder.path);
    expect(
      entries,
      unorderedEquals([
        (name: 'sub', folder: true),
        (name: 'a.txt', folder: false),
        (name: 'to-sub', folder: true),
      ]),
    );
    expect(await listFolder('${folder.path}/none'), isNull);
  });
}
