// The trust is written with macOS's tools (`chmod -N` takes an access list
// off): a Linux runner's chmod has no such flag, and every write fails there.
@Tags(['macos'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/launch/claude_trust.dart';

const _home = '/Users/owner';

Map<String, Object?> _projects(Map<String, Object?> projects) => {
  'projects': projects,
};

const _trusted = {'hasTrustDialogAccepted': true};
const _refused = {'hasTrustDialogAccepted': false};

void main() {
  group('whether Claude Code trusts a folder', () {
    bool? trusts(
      String folder,
      Object? config, {
      Set<String> repositories = const {},
    }) => claudeTrustsFolder(
      folder,
      config: config,
      home: _home,
      exists: repositories.contains,
    );

    test('trusts a folder trusted itself, and not one refused or never '
        'asked', () {
      expect(
        trusts('$_home/work', _projects({'$_home/work': _trusted})),
        isTrue,
      );
      expect(
        trusts('$_home/work', _projects({'$_home/work': _refused})),
        isFalse,
      );
      expect(trusts('$_home/work', _projects({})), isFalse);
    });

    test('a trust over a folder outside a repository reaches it', () {
      final config = _projects({'$_home/development': _trusted});

      expect(trusts('$_home/development/notes/day', config), isTrue);
      expect(trusts('$_home/development/', config), isTrue);
      expect(trusts('$_home/other', config), isFalse);
    });

    // The owner's ne-pishu-kod on 2026-11-30: ~/development trusted, the
    // folder a repository of its own, and Claude Code would not wake it.
    test('a trust over a repository does not reach into it', () {
      final config = _projects({'$_home/development': _trusted});
      const repositories = {'$_home/development/ne-pishu-kod/.git'};

      expect(
        trusts(
          '$_home/development/ne-pishu-kod',
          config,
          repositories: repositories,
        ),
        isFalse,
      );
      expect(
        trusts(
          '$_home/development/ne-pishu-kod/lib',
          config,
          repositories: repositories,
        ),
        isFalse,
      );
    });

    test('a trust of a repository reaches its folders', () {
      final config = _projects({'$_home/work/app': _trusted});
      const repositories = {'$_home/work/app/.git'};

      expect(
        trusts('$_home/work/app/lib/src', config, repositories: repositories),
        isTrue,
      );
    });

    // Claude Code 2.1.339 keeps the home's trust for one session only and
    // will not start or wake a background session there, whatever its file
    // says of the home or a folder over it.
    test('the home is never trusted', () {
      final config = _projects({_home: _trusted, '/Users': _trusted});

      expect(trusts(_home, config), isFalse);
      expect(trusts('$_home/', config), isFalse);
      expect(trusts('$_home/notes', config), isTrue);
    });

    test('says nothing of a file of another shape, nor of a folder not from '
        'the root', () {
      expect(trusts('$_home/work', null), isNull);
      expect(trusts('$_home/work', const ['projects']), isNull);
      expect(trusts('$_home/work', const {'projects': 'none'}), isNull);
      expect(trusts('work', _projects({'work': _trusted})), isNull);
    });
  });

  group('Claude Code\'s global file', () {
    String path(
      Map<String, String> environment, [
      Map<String, int> sizes = const {},
    ]) => claudeGlobalConfigPath(
      environment,
      home: _home,
      fileSize: (path) => sizes[path],
    );

    test('is .claude.json in the home, or in CLAUDE_CONFIG_DIR when that is '
        'a path', () {
      expect(path(const {}), '$_home/.claude.json');
      expect(
        path(const {'CLAUDE_CONFIG_DIR': '/opt/claude'}),
        '/opt/claude/.claude.json',
      );
      expect(
        path(const {'CLAUDE_CONFIG_DIR': 'relative'}),
        '$_home/.claude.json',
      );
    });

    test('is the older .config.json while it has words in it', () {
      expect(
        path(const {}, const {
          '$_home/.claude/.config.json': 12,
          '$_home/.claude.json': 400,
        }),
        '$_home/.claude/.config.json',
      );
    });

    test('an empty .config.json is taken only with no .claude.json', () {
      expect(
        path(const {}, const {'$_home/.claude/.config.json': 0}),
        '$_home/.claude/.config.json',
      );
      expect(
        path(const {}, const {
          '$_home/.claude/.config.json': 0,
          '$_home/.claude.json': 400,
        }),
        '$_home/.claude.json',
      );
    });
  });

  group('Claude Code\'s trust written', () {
    test('sets the trust of a folder it has, and keeps the rest', () {
      final config = {
        'numStartups': 3,
        'projects': {
          '$_home/work': {
            'allowedTools': ['Bash'],
            'hasTrustDialogAccepted': false,
          },
          '$_home/other': _refused,
        },
      };

      expect(claudeConfigTrusting(config, ['$_home/work/']), {
        'numStartups': 3,
        'projects': {
          '$_home/work': {
            'allowedTools': ['Bash'],
            'hasTrustDialogAccepted': true,
          },
          '$_home/other': _refused,
        },
      });
      // The file read stays as it was: the write may still fail.
      expect(
        (config['projects']! as Map)['$_home/work'],
        containsPair('hasTrustDialogAccepted', false),
      );
    });

    test('a folder it never met gets an entry as Claude Code writes one', () {
      final trusted = claudeConfigTrusting({'numStartups': 3}, ['$_home/new']);

      expect(trusted?['projects'], {
        '$_home/new': {
          'allowedTools': <Object?>[],
          'mcpContextUris': <Object?>[],
          'mcpServers': <String, Object?>{},
          'enabledMcpjsonServers': <Object?>[],
          'disabledMcpjsonServers': <Object?>[],
          'hasTrustDialogAccepted': true,
          'hasClaudeMdExternalIncludesApproved': false,
          'hasClaudeMdExternalIncludesWarningShown': false,
        },
      });
      expect(
        claudeTrustsFolder(
          '$_home/new',
          config: trusted,
          home: _home,
          exists: (_) => false,
        ),
        isTrue,
      );
    });

    test('writes nothing over a file of another shape', () {
      expect(claudeConfigTrusting(null, ['$_home/new']), isNull);
      expect(claudeConfigTrusting(const ['projects'], ['$_home/new']), isNull);
      expect(
        claudeConfigTrusting(const {'projects': 'none'}, ['$_home/new']),
        isNull,
      );
      expect(
        claudeConfigTrusting(
          const {
            'projects': {'$_home/new': true},
          },
          ['$_home/new'],
        ),
        isNull,
      );
      expect(claudeConfigTrusting(const {}, ['new']), isNull);
    });
  });

  group('Claude Code\'s trust written on the disk', () {
    late Directory root;
    late String configPath;
    late Directory folder;

    setUp(() {
      root = Directory.systemTemp.createTempSync('claude-trust-');
      configPath = '${root.path}/.claude.json';
      folder = Directory('${root.path}/new')..createSync();
    });
    tearDown(() => root.deleteSync(recursive: true));

    Future<Map<String, Object?>> read() async =>
        jsonDecode(await File(configPath).readAsString())
            as Map<String, Object?>;

    Future<bool?> trusted(String path) =>
        readClaudeTrust(path, configPath, home: _home);

    test('trusts the folder, keeps the rest and the file\'s permissions, '
        'and leaves no lock or temporary file', () async {
      File(configPath).writeAsStringSync(
        jsonEncode({
          'numStartups': 3,
          'oauthAccount': {'emailAddress': 'owner@example.com'},
          'projects': <String, Object?>{},
        }),
      );
      await Process.run('/bin/chmod', ['600', configPath]);
      final real = await folder.resolveSymbolicLinks();
      expect(await trusted(real), isFalse);

      expect(await writeClaudeTrust(folder.path, configPath), isTrue);

      expect(await trusted(folder.path), isTrue);
      expect(await trusted(real), isTrue);
      final config = await read();
      expect(config['numStartups'], 3);
      expect(config['oauthAccount'], {'emailAddress': 'owner@example.com'});
      expect(File(configPath).statSync().mode & 0x1ff, 0x180);
      expect(root.listSync().map((entry) => entry.path).toSet(), {
        configPath,
        folder.path,
      });
    });

    // A session reading the file while it is written reads the old one
    // whole or the new one whole: the new file is renamed over the old, and
    // one opened before still holds the old.
    test('replaces the file whole rather than writing into it', () async {
      const before = '{"numStartups": 3}';
      File(configPath).writeAsStringSync(before);
      final opened = '${root.path}/opened';
      expect((await Process.run('/bin/ln', [configPath, opened])).exitCode, 0);

      expect(await writeClaudeTrust(folder.path, configPath), isTrue);

      expect(File(opened).readAsStringSync(), before);
      expect(await trusted(folder.path), isTrue);
    });

    test(
      'a file behind a link is replaced where it is, keeping the link',
      () async {
        final kept = Directory('${root.path}/dotfiles')..createSync();
        final real = File('${kept.path}/claude.json')..writeAsStringSync('{}');
        Link(configPath).createSync(real.path);

        expect(await writeClaudeTrust(folder.path, configPath), isTrue);

        expect(FileSystemEntity.isLinkSync(configPath), isTrue);
        expect(await trusted(folder.path), isTrue);
        expect(kept.listSync().map((entry) => entry.path), [real.path]);
      },
    );

    // Claude Code matches the folder a link leads to; on macOS the
    // temporary folder's own way has one too, /tmp to /private/tmp.
    test(
      'a folder reached through a link is trusted where it leads too',
      () async {
        File(configPath).writeAsStringSync('{}');
        final link = Link('${root.path}/link')..createSync(folder.path);

        expect(await writeClaudeTrust(link.path, configPath), isTrue);

        final projects = (await read())['projects']! as Map<String, Object?>;
        expect(
          projects.keys,
          containsAll([link.path, await folder.resolveSymbolicLinks()]),
        );
      },
    );

    test('waits for a session holding the lock, and keeps its write', () async {
      File(configPath).writeAsStringSync(jsonEncode({'numStartups': 3}));
      final lock = Directory('$configPath.lock')..createSync();
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 300), () {
          // The session's write, renamed in under its lock.
          File(configPath).writeAsStringSync(jsonEncode({'numStartups': 4}));
          lock.deleteSync();
        }),
      );

      expect(await writeClaudeTrust(folder.path, configPath), isTrue);

      final config = await read();
      expect(config['numStartups'], 4);
      expect(await trusted(folder.path), isTrue);
      expect(lock.existsSync(), isFalse);
    });

    test('gives up on a lock held too long, writing nothing and leaving it '
        'held', () async {
      File(configPath).writeAsStringSync('{}');
      final lock = Directory('$configPath.lock')..createSync();

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          wait: const Duration(milliseconds: 200),
        ),
        isFalse,
      );

      expect(File(configPath).readAsStringSync(), '{}');
      expect(lock.existsSync(), isTrue);
    });

    test(
      'writes nothing over a file it cannot read, and lets the lock go',
      () async {
        File(configPath).writeAsStringSync('{"projects": [');

        expect(await writeClaudeTrust(folder.path, configPath), isFalse);

        expect(File(configPath).readAsStringSync(), '{"projects": [');
        expect(Directory('$configPath.lock').existsSync(), isFalse);
        expect(
          await writeClaudeTrust(folder.path, '${root.path}/none'),
          isFalse,
        );
      },
    );

    test('a write stalled past its hold gives up, writing nothing', () async {
      File(configPath).writeAsStringSync('{}');

      expect(
        await writeClaudeTrust(folder.path, configPath, hold: Duration.zero),
        isFalse,
      );

      expect(File(configPath).readAsStringSync(), '{}');
      expect(root.listSync().map((entry) => entry.path).toSet(), {
        configPath,
        folder.path,
      });
    });

    // Claude Code takes a lock it finds stale; a write stalled that long
    // must not rename its old reading over what Claude Code wrote since.
    test('a lock taken over meanwhile is left to its taker, and nothing is '
        'written', () async {
      File(configPath).writeAsStringSync('{}');
      final lock = Directory('$configPath.lock');

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          beforeReplace: () async {
            lock.deleteSync();
            await Future<void>.delayed(const Duration(milliseconds: 20));
            lock.createSync();
            File(configPath).writeAsStringSync('{"numStartups": 4}');
          },
        ),
        isFalse,
      );

      expect(File(configPath).readAsStringSync(), '{"numStartups": 4}');
      expect(lock.existsSync(), isTrue);
    });

    // Told by its age only, a stale lock could be removed just as another
    // writer took it over anew; Claude Code's own next save takes it.
    test('a lock left long ago is waited for, not taken over', () async {
      File(configPath).writeAsStringSync('{}');
      final lock = Directory('$configPath.lock')..createSync();
      expect(
        (await Process.run('/usr/bin/touch', [
          '-m',
          '-t',
          '202001010000',
          lock.path,
        ])).exitCode,
        0,
      );

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          wait: const Duration(milliseconds: 200),
        ),
        isFalse,
      );

      expect(File(configPath).readAsStringSync(), '{}');
      expect(lock.existsSync(), isTrue);
    });

    test('folders a crashed write left a minute ago or more are swept, a '
        'fresh one is left', () async {
      File(configPath).writeAsStringSync('{}');
      final crashed = Directory('$configPath.saqlume.1.1')..createSync();
      File('${crashed.path}/new.json').writeAsStringSync('{}');
      expect(
        (await Process.run('/usr/bin/touch', [
          '-m',
          '-t',
          '202001010000',
          crashed.path,
        ])).exitCode,
        0,
      );
      final fresh = Directory('$configPath.saqlume.2.2')..createSync();

      expect(await writeClaudeTrust(folder.path, configPath), isTrue);

      expect(crashed.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
    });

    test('a file behind a link waits for the lock of the file it leads to '
        'too', () async {
      final kept = Directory('${root.path}/dotfiles')..createSync();
      final real = File('${kept.path}/claude.json')..writeAsStringSync('{}');
      Link(configPath).createSync(real.path);
      Directory('${real.path}.lock').createSync();

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          wait: const Duration(milliseconds: 200),
        ),
        isFalse,
      );

      expect(real.readAsStringSync(), '{}');
      expect(Directory('$configPath.lock').existsSync(), isFalse);
    });

    test(
      'a link turned elsewhere meanwhile leaves the other file alone',
      () async {
        final first = File('${root.path}/first.json')..writeAsStringSync('{}');
        final second = File('${root.path}/second.json')
          ..writeAsStringSync('{"second": true}');
        final link = Link(configPath)..createSync(first.path);

        expect(
          await writeClaudeTrust(
            folder.path,
            configPath,
            beforeReplace: () async => link.updateSync(second.path),
          ),
          isTrue,
        );

        expect(second.readAsStringSync(), '{"second": true}');
        expect(
          (jsonDecode(first.readAsStringSync()) as Map)['projects'],
          isNotEmpty,
        );
      },
    );

    // Made open and closed after, the new file could be opened by another
    // in between and read through that once the account is in it.
    test('the new file is made where only its writer reaches it', () async {
      File(configPath).writeAsStringSync('{}');
      await Process.run('/bin/chmod', ['600', configPath]);
      // Everything the write made beside the file, but the locks, by where
      // it is: a folder closed to others, and the new file only inside it.
      final made = <String>[];

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          beforeReplace: () async {
            for (final entry in root.listSync(recursive: true)) {
              if (entry.path == configPath ||
                  entry.path == folder.path ||
                  entry.path.endsWith('.lock') ||
                  // The write's record of its locks: paths and times only.
                  entry.path.endsWith('/locks')) {
                continue;
              }
              final mode = entry.statSync().mode & 0x1ff;
              final inside = entry.parent.path == root.path
                  ? 'beside'
                  : 'inside';
              made.add(
                '${entry is Directory ? 'folder' : 'file'} $inside '
                '${mode.toRadixString(8)}',
              );
            }
          },
        ),
        isTrue,
      );

      expect(made, unorderedEquals(['folder beside 700', 'file inside 600']));
    });

    test(
      'the new file keeps the old one\'s access list, and one that denies '
      'writing it is not written over',
      () async {
        Future<void> allow(String entry) async => expect(
          (await Process.run('/bin/chmod', ['+a', entry, configPath])).exitCode,
          0,
        );
        File(configPath).writeAsStringSync('{}');
        await allow('everyone allow readattr');

        expect(await writeClaudeTrust(folder.path, configPath), isTrue);

        final listed = await Process.run('/bin/ls', ['-le', configPath]);
        expect(listed.stdout as String, contains('everyone allow readattr'));
        expect(await trusted(folder.path), isTrue);

        File(configPath).writeAsStringSync('{}');
        await allow('everyone deny write');

        expect(await writeClaudeTrust(folder.path, configPath), isFalse);

        expect(File(configPath).readAsStringSync(), '{}');
        expect(root.listSync().map((entry) => entry.path).toSet(), {
          configPath,
          folder.path,
        });
      },
      // chmod +a and its access lists are macOS's.
      tags: ['macos'],
    );

    test(
      'the new file takes no access list from the folder it is in',
      () async {
        File(configPath).writeAsStringSync('{}');
        expect(
          (await Process.run('/bin/chmod', [
            '+a',
            'everyone allow read,file_inherit,directory_inherit',
            root.path,
          ])).exitCode,
          0,
        );

        expect(await writeClaudeTrust(folder.path, configPath), isTrue);

        final listed = await Process.run('/bin/ls', ['-le', configPath]);
        expect(listed.stdout as String, isNot(contains('everyone')));
      },
      // chmod +a and its access lists are macOS's.
      tags: ['macos'],
    );

    test('the hold counts from the first lock, its wait for the second '
        'included', () async {
      final kept = Directory('${root.path}/dotfiles')..createSync();
      final real = File('${kept.path}/claude.json')..writeAsStringSync('{}');
      Link(configPath).createSync(real.path);
      final second = Directory('${real.path}.lock')..createSync();
      // Let go of twice the hold after the first lock is taken, as the
      // write's own record of it says, and not after the case began: a busy
      // machine may be long on the way to that lock (task 440).
      var written = false;
      bool firstTaken() => kept.listSync().any((entry) {
        final record = File('${entry.path}/locks');
        return record.existsSync() && record.lengthSync() > 0;
      });
      final released = () async {
        while (!written && !firstTaken()) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
        second.deleteSync();
      }();

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          hold: const Duration(milliseconds: 200),
        ),
        isFalse,
      );
      written = true;

      expect(real.readAsStringSync(), '{}');
      // The case's own release of the lock, before the folder goes.
      await released;
    });

    // A crashed write's lock, as it left it: the lock made long ago, and its
    // own folder beside the file keeping the lock's path and time.
    Future<Directory> crashedWith(String target, Directory lock) async {
      expect(
        (await Process.run('/usr/bin/touch', [
          '-m',
          '-t',
          '202001010000',
          lock.path,
        ])).exitCode,
        0,
      );
      final made = lock.statSync().modified.microsecondsSinceEpoch;
      final crashed = Directory('$target.saqlume.1.1')..createSync();
      File('${crashed.path}/locks')
          .writeAsStringSync('${jsonEncode([lock.path, made])}\n');
      expect(
        (await Process.run('/usr/bin/touch', [
          '-m',
          '-t',
          '202001010000',
          crashed.path,
        ])).exitCode,
        0,
      );
      return crashed;
    }

    // Claude Code takes one of a link's two locks: the other, left by
    // a crash of this app, no one else would ever let go of.
    test('a lock a crashed write of this app left behind a link is let go '
        'of by the next', () async {
      final kept = Directory('${root.path}/dotfiles')..createSync();
      final real = File('${kept.path}/claude.json')..writeAsStringSync('{}');
      Link(configPath).createSync(real.path);
      final lock = Directory('$configPath.lock')..createSync();
      final crashed = await crashedWith(real.path, lock);

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          wait: const Duration(milliseconds: 300),
        ),
        isTrue,
      );

      expect(await trusted(folder.path), isTrue);
      expect(lock.existsSync(), isFalse);
      expect(crashed.existsSync(), isFalse);
      expect(kept.listSync().map((entry) => entry.path).toSet(), {real.path});
    });

    test('a record the crash cut short still lets go of what it holds, and '
        'its folder is swept', () async {
      File(configPath).writeAsStringSync('{}');
      final lock = Directory('$configPath.lock')..createSync();
      final crashed = await crashedWith(configPath, lock);
      final record = File('${crashed.path}/locks');
      final whole = record.readAsStringSync();
      record.writeAsStringSync('$whole["$configPath.lo');
      expect(
        (await Process.run('/usr/bin/touch', [
          '-m',
          '-t',
          '202001010000',
          crashed.path,
        ])).exitCode,
        0,
      );

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          wait: const Duration(milliseconds: 300),
        ),
        isTrue,
      );

      expect(lock.existsSync(), isFalse);
      expect(crashed.existsSync(), isFalse);
    });

    test('a lock made anew since a crashed write recorded it is left to its '
        'maker', () async {
      File(configPath).writeAsStringSync('{}');
      final lock = Directory('$configPath.lock')..createSync();
      final crashed = await crashedWith(configPath, lock);
      // Another took it over since: the folder there now is made later.
      lock.deleteSync();
      lock.createSync();

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          wait: const Duration(milliseconds: 200),
        ),
        isFalse,
      );

      expect(lock.existsSync(), isTrue);
      expect(crashed.existsSync(), isFalse);
      expect(File(configPath).readAsStringSync(), '{}');
    });

    test('a second lock is waited for no longer than what is left of the '
        'hold', () async {
      final kept = Directory('${root.path}/dotfiles')..createSync();
      final real = File('${kept.path}/claude.json')..writeAsStringSync('{}');
      Link(configPath).createSync(real.path);
      final second = Directory('${real.path}.lock')..createSync();
      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 1500),
          second.deleteSync,
        ),
      );
      final watch = Stopwatch()..start();

      expect(
        await writeClaudeTrust(
          folder.path,
          configPath,
          wait: const Duration(seconds: 3),
          hold: const Duration(milliseconds: 200),
        ),
        isFalse,
      );

      expect(watch.elapsed, lessThan(const Duration(milliseconds: 1000)));
      expect(Directory('$configPath.lock').existsSync(), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 1600));
    });

    test('writes of one process at once wait for each other, and every '
        'folder is kept', () async {
      File(configPath).writeAsStringSync('{}');
      final folders = [
        for (var index = 0; index < 12; index++)
          Directory('${root.path}/project-$index')..createSync(),
      ];

      final written = await [
        for (final each in folders) writeClaudeTrust(each.path, configPath),
      ].wait;

      expect(written, everyElement(isTrue));
      for (final each in folders) {
        expect(await trusted(each.path), isTrue);
      }
      expect(Directory('$configPath.lock').existsSync(), isFalse);
    });

    test('reads a folder by where its links lead, up to that repository\'s '
        'root', () async {
      final repository = Directory('${root.path}/repo/inner')
        ..createSync(recursive: true);
      Directory('${root.path}/repo/.git').createSync();
      final trustedFolder = Directory('${root.path}/lexical')..createSync();
      final alias = Link('${trustedFolder.path}/alias')
        ..createSync(repository.path);
      File(configPath).writeAsStringSync(
        jsonEncode({
          'projects': {
            await trustedFolder.resolveSymbolicLinks(): {
              'hasTrustDialogAccepted': true,
            },
          },
        }),
      );

      expect(await trusted(alias.path), isFalse);

      expect(await writeClaudeTrust(alias.path, configPath), isTrue);
      expect(await trusted(repository.path), isTrue);
      expect(await trusted(alias.path), isTrue);
    });

    test('the home is untrusted through a link or with a slash, and a file '
        'with no projects yet trusts nothing', () async {
      final home = Directory('${root.path}/home')..createSync();
      final homeLink = Link('${root.path}/home-link')..createSync(home.path);
      File(configPath).writeAsStringSync('{"numStartups": 3}');

      Future<bool?> read(String path) =>
          readClaudeTrust(path, configPath, home: home.path);
      expect(await read(homeLink.path), isFalse);
      expect(await read('${home.path}/'), isFalse);
      expect(await read(folder.path), isFalse);
      expect(
        await readClaudeTrust(
          home.path,
          '${root.path}/none',
          home: homeLink.path,
        ),
        isFalse,
      );
    });
  });
}
