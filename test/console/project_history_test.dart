import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/project_history.dart';
import 'package:saqlume/console/shell_place.dart';
import 'package:saqlume/shared/fnv.dart';

void main() {
  group('leavesItsFolder', () {
    const home = '/Users/owner';
    const here = '/Users/owner/development/my';
    bool leaves(String command, [String folder = here]) =>
        leavesItsFolder(command, folder, home: home);

    test('a cd up, home, back or to elsewhere leaves', () {
      for (final command in [
        'cd ..',
        'cd ../..',
        'cd ../',
        '  cd   ..  ',
        'cd ../other',
        'cd',
        'cd ~',
        'cd ~/elsewhere',
        'cd -',
        'cd /',
        'cd /tmp',
      ]) {
        expect(leaves(command), isTrue, reason: command);
      }
    });

    test('a cd in, or one going nowhere, stays', () {
      for (final command in [
        'cd lib',
        'cd ./lib/src',
        'cd .',
        'cd ../my/lib',
        'cd ~/development/my/lib',
        'cd $here/lib',
      ]) {
        expect(leaves(command), isFalse, reason: command);
      }
    });

    test('a cd with more to do, or the shell to expand, stays', () {
      for (final command in [
        'cd .. && ls',
        'cd ..; ls',
        'cd "../other"',
        r'cd $OLDPWD',
        'cd ~owner',
        'cd ../*',
        'cdx ..',
        'ls ..',
      ]) {
        expect(leaves(command), isFalse, reason: command);
      }
    });

    test('at the root of the disk only another root leaves', () {
      expect(leaves('cd ..', '/'), isFalse);
      expect(leaves('cd tmp', '/'), isFalse);
    });
  });

  group('leadingCd', () {
    const home = '/Users/owner';
    const here = '/Users/owner/development/my';
    ({String to, String separator, String rest})? cd(String command) =>
        leadingCd(command, here, home: home);

    test('names where it goes and what it runs there', () {
      expect(cd('cd lib'), (to: '$here/lib', separator: '', rest: ''));
      expect(cd('cd .. && flutter test'), (
        to: '/Users/owner/development',
        separator: '&&',
        rest: 'flutter test',
      ));
      expect(cd('cd ../solo;ls'), (
        to: '/Users/owner/development/solo',
        separator: ';',
        rest: 'ls',
      ));
      expect(cd('cd')?.to, home);
      expect(cd('cd ~/notes')?.to, '$home/notes');
      expect(cd('cd /tmp/../var')?.to, '/var');
    });

    test('knows nothing of a cd the shell expands, or of another command', () {
      for (final command in [
        'cd -',
        'cd "lib"',
        r'cd $OLDPWD',
        'cd ~owner',
        'cd l*',
        'cd lib | cat',
        'cd .. || ls',
        'cdx lib',
        'ls && cd lib',
      ]) {
        expect(cd(command), isNull, reason: command);
      }
    });
  });

  group('historyFrom', () {
    const home = '/Users/owner';
    const enarche = '/Users/owner/development/my/enarche';
    List<String> from(String here, List<HistoryEntry> entries) => [
      for (final entry in historyFrom(entries, here, home: home)) entry.command,
    ];
    HistoryEntry given(String command, String folder) =>
        HistoryEntry(command: command, given: folder);

    /// The owner's word of 2026-10-22: «чтобы она вела в нужную папку из
    /// любой подпапки? а там, где переход не нужен (уже находимся в папке),
    /// то команду cd убираем».
    test('a cd leads from here to where it led', () {
      final entries = [given('cd development/my/enarche', home)];
      expect(from(home, entries), ['cd development/my/enarche']);
      expect(from(enarche, entries), isEmpty);
      expect(from('$enarche/lib/src', entries), ['cd ../..']);
      expect(from('/Users/owner/development/solo', entries), [
        'cd ../my/enarche',
      ]);
      expect(from('/tmp/x', entries), ['cd ~/development/my/enarche']);
    });

    test('a cd with more to do loses its cd where it is not needed', () {
      final entries = [
        given('cd lib && flutter test', enarche),
        given('cd ..; ls', '$enarche/lib'),
      ];
      expect(from('$enarche/lib', entries), ['flutter test', 'cd ..; ls']);
      expect(from(enarche, entries), ['cd lib && flutter test', 'ls']);
      expect(from('$enarche/test', entries), [
        'cd ../lib && flutter test',
        'cd ..; ls',
      ]);
    });

    test('the shortest name wins', () {
      final entries = [given('cd', enarche), given('cd /', enarche)];
      expect(from(enarche, entries), ['cd ~', 'cd /']);
      expect(from('/Users', entries), ['cd ~', 'cd /']);
      expect(from('$home/a', [given('cd b', home)]), ['cd ~/b']);
      expect(from('$home/dev/a', [given('cd dev/b', home)]), ['cd ../b']);
    });

    test('a command that does not know its folder stands as it was', () {
      final entries = [
        const HistoryEntry(command: 'cd lib'),
        given('ls', enarche),
        given('cd -', enarche),
      ];
      expect(from('$enarche/lib', entries), ['cd lib', 'ls', 'cd -']);
    });
  });

  late Directory temporary;
  late String root;
  late String disk;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('project_history_test');
    root = '${temporary.path}/Application Support/Saqlume';
    disk = '${temporary.path}/my dev';
    Directory(disk).createSync(recursive: true);
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  String folder(String path) {
    Directory(path).createSync(recursive: true);
    return path;
  }

  /// A main checkout at [main] and its worktree at [worktree], linked the
  /// way `git worktree add` links them.
  void worktreeOf(String main, String worktree) {
    final gitdir = '$main/.git/worktrees/w';
    Directory(gitdir).createSync(recursive: true);
    File('$gitdir/commondir').writeAsStringSync('../..\n');
    folder(worktree);
    File('$worktree/.git').writeAsStringSync('gitdir: $gitdir\n');
  }

  String commands(String project) =>
      '$root/history/${fnv1a64(project)}/commands.jsonl';

  test('a folder outside git is its own project', () {
    final plain = folder('$disk/plain');
    expect(projectOf(plain), plain);
  });

  test('a worktree belongs to its main checkout', () {
    final main = folder('$disk/saqlume');
    final worktree = '$main/.claude/worktrees/w';
    worktreeOf(main, worktree);
    expect(projectOf(worktree), main);
  });

  test('a folder deep inside a checkout belongs to it', () {
    final main = folder('$disk/saqlume');
    folder('$main/.git');
    expect(projectOf(folder('$main/lib/console')), main);
  });

  group('gitBranchOf', () {
    test('names the branch HEAD stands on, from deep inside the checkout', () {
      final main = folder('$disk/saqlume');
      folder('$main/.git');
      File('$main/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
      expect(gitBranchOf(folder('$main/lib/console')), 'main');
    });

    test('a detached HEAD is the first digits of its commit', () {
      final main = folder('$disk/saqlume');
      folder('$main/.git');
      File('$main/.git/HEAD')
          .writeAsStringSync('60371559a4e1b2c3d4e5f60718293a4b5c6d7e8f\n');
      expect(gitBranchOf(main), '6037155');
    });

    test("a worktree's is its own, from the directory its .git names", () {
      final main = folder('$disk/saqlume');
      final worktree = '$main/.claude/worktrees/w';
      worktreeOf(main, worktree);
      File('$main/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
      File('$main/.git/worktrees/w/HEAD')
          .writeAsStringSync('ref: refs/heads/feature/card\n');
      expect(gitBranchOf(worktree), 'feature/card');
    });

    test('outside git there is none', () {
      expect(gitBranchOf(folder('$disk/plain')), isNull);
    });
  });

  test('a book is counted without being made', () {
    final project = folder('$disk/p');
    folder('$project/.git');
    final book = HistoryBook(root: root);
    expect(book.countOf(project), isNull);
    expect(Directory('$root/history').existsSync(), isFalse);
    book
      ..record(project, 'ls')
      ..record(project, 'make');
    expect(book.countOf(folder('$project/lib')), 2);
  });

  test('a command is one JSON line with its moment', () {
    final project = folder('$disk/p');
    HistoryBook(
      root: root,
      clock: () => DateTime.utc(2026, 10, 20, 11, 2, 3),
    ).record(project, 'git status');
    expect(
      File(commands(project)).readAsStringSync(),
      '{"at":"2026-10-20T11:02:03.000Z","command":"git status",'
      '"in":"$project"}\n',
    );
    expect(
      File('$root/history/${fnv1a64(project)}/path').readAsStringSync(),
      '$project\n',
    );
  });

  test('a command with a newline survives', () {
    final project = folder('$disk/p');
    final book = HistoryBook(root: root);
    book.record(project, 'for f in *\ndo echo \$f\ndone');
    expect(book.read(project).single.command, 'for f in *\ndo echo \$f\ndone');
    expect(File(commands(project)).readAsLinesSync(), hasLength(1));
  });

  test('two folders of one project write one file', () {
    final main = folder('$disk/saqlume');
    final worktree = '$main/.claude/worktrees/w';
    worktreeOf(main, worktree);
    final book = HistoryBook(root: root);
    for (var i = 0; i < 50; i++) {
      book.record(main, 'main $i');
      book.record(worktree, 'worktree $i');
    }
    final read = book.read(worktree).map((entry) => entry.command).toList();
    expect(read, [
      for (var i = 0; i < 50; i++) ...['main $i', 'worktree $i'],
    ]);
  });

  test('latest first, each once', () {
    final entries = [
      const HistoryEntry(command: 'a'),
      const HistoryEntry(command: 'b'),
      const HistoryEntry(command: 'a'),
    ];
    expect(latestFirst(entries).map((entry) => entry.command), ['a', 'b']);
  });

  test('the filter ignores case', () {
    final entries = [
      const HistoryEntry(command: 'flutter test'),
      const HistoryEntry(command: 'git status'),
    ];
    expect(
      latestFirst(entries, filter: 'FLUTTER').map((entry) => entry.command),
      ['flutter test'],
    );
  });

  test('past the limit the file is cut to the newest', () {
    final project = folder('$disk/p');
    final book = HistoryBook(root: root);
    for (var i = 1; i <= 12001; i++) {
      book.record(project, 'command $i');
    }
    final read = book.read(project);
    expect(read, hasLength(HistoryBook.limit));
    expect(read.first.command, 'command 2002');
    final lines = File(commands(project)).readAsLinesSync();
    expect(lines, hasLength(HistoryBook.limit));
    expect(jsonDecode(lines.first)['command'], 'command 2002');
  });

  test('old folder histories become the start', () {
    final main = folder('$disk/saqlume');
    final worktree = '$main/.claude/worktrees/w';
    worktreeOf(main, worktree);
    final zsh = '$root/shells/${shellFolderKey(main)}';
    Directory(zsh).createSync(recursive: true);
    File('$zsh/path').writeAsStringSync('$main\n');
    File('$zsh/.zsh_history').writeAsStringSync(
      ': 1729000100:0;ls\n'
      ': 1729000300:0;for f in *\\\ndo echo\\\ndone\n'
      'plain\n',
    );
    final bash = '$root/shells/${shellFolderKey(worktree)}';
    Directory(bash).createSync(recursive: true);
    File('$bash/path').writeAsStringSync('$worktree\n');
    File('$bash/.bash_history').writeAsStringSync('#1729000200\nmake\n');
    final other = '$root/shells/${shellFolderKey('$disk/other')}';
    Directory(other).createSync(recursive: true);
    File('$other/path').writeAsStringSync('$disk/other\n');
    File('$other/.bash_history').writeAsStringSync('not this\n');

    final read = HistoryBook(root: root).read(main);
    expect(read.map((entry) => entry.command), [
      'plain',
      'ls',
      'make',
      'for f in *\ndo echo\ndone',
    ]);
    expect(read.first.at, isNull);
    expect(
      read[1].at,
      DateTime.fromMillisecondsSinceEpoch(1729000100 * 1000, isUtc: true),
    );
  });

  test("an old fish history of the project's folder becomes the start", () {
    final project = folder('$disk/p');
    final place = '$root/shells/${shellFolderKey(project)}';
    Directory(place).createSync(recursive: true);
    File('$place/path').writeAsStringSync('$project\n');
    final fish = '${temporary.path}/fish';
    Directory(fish).createSync();
    File('$fish/saqlume_${shellFolderKey(project)}_history').writeAsStringSync(
      '- cmd: echo a\\\\b\\nc\n'
      '  when: 1729000000\n'
      '  paths:\n'
      '    - a\n',
    );
    final read = HistoryBook(root: root, fishData: fish).read(project);
    expect(read.single.command, 'echo a\\b\nc');
    expect(read.single.at!.millisecondsSinceEpoch, 1729000000 * 1000);
  });

  test('metafied zsh bytes read as UTF-8', () {
    final project = folder('$disk/p');
    final place = '$root/shells/${shellFolderKey(project)}';
    Directory(place).createSync(recursive: true);
    File('$place/path').writeAsStringSync('$project\n');
    // "привет" has no byte zsh metafies; я and щ do (0x8f, 0x89).
    final metafied = <int>[
      for (final byte in utf8.encode('echo ящик'))
        if (byte >= 0x83 && byte <= 0xa2) ...[0x83, byte ^ 0x20] else byte,
      0x0a,
    ];
    expect(metafied, contains(0x83));
    File('$place/.zsh_history').writeAsBytesSync(metafied);
    expect(HistoryBook(root: root).read(project).single.command, 'echo ящик');
  });

  test('a project whose root is gone is swept', () {
    final project = folder('$disk/p');
    HistoryBook(root: root).record(project, 'ls');
    Directory(project).deleteSync();
    sweepHistories(root);
    expect(
      Directory('$root/history/${fnv1a64(project)}').existsSync(),
      isFalse,
    );
  });

  test('a project whose root is there is kept', () {
    final project = folder('$disk/p');
    HistoryBook(root: root).record(project, 'ls');
    sweepHistories(root);
    expect(File(commands(project)).existsSync(), isTrue);
  });

  test('a project on an absent volume is kept', () {
    const project = '/Volumes/Saqlume Absent Disk 7f3a/p';
    final place = '$root/history/${fnv1a64(project)}';
    Directory(place).createSync(recursive: true);
    File('$place/path').writeAsStringSync('$project\n');
    sweepHistories(root);
    expect(Directory(place).existsSync(), isTrue);
  }, tags: 'macos');
}
