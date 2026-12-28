import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launch_memory.dart';

import '../support/fake_launch_store.dart';
import '../support/fake_native_host.dart';

const home = '/Users/owner';
const c1 = LaunchLogin(directory: '$home/.claude-auth-1');
const c2 = LaunchLogin(directory: '$home/.claude-auth-2');
const c10 = LaunchLogin(directory: '$home/.claude-auth-10');

/// The folders of a made-up home: three logins out of order, a login folder
/// of another name, and folders that are no login at all.
const homeNames = [
  '.claude-auth-2',
  '.claude-auth-1',
  '.claude-auth-10',
  '.claude-work',
  '.config',
  'Documents',
];

/// A controller on [store] in the made-up home. [listed] counts the times
/// the home was asked for its folders.
LaunchController controller(
  FakeLaunchStore store, {
  List<String> names = homeNames,
  Set<String> folders = const {},
  void Function()? listed,
}) => LaunchController(
  store: store,
  home: home,
  listHome: () async {
    listed?.call();
    return names;
  },
  folderExists: folders.contains,
  clock: () => DateTime.utc(2026, 10, 17, 12),
);

/// A controller already read from [store], with the memories it told its
/// listeners of after that.
Future<(LaunchController, List<LaunchMemory>)> loaded(
  FakeLaunchStore store, {
  Set<String> folders = const {},
}) async {
  final launches = controller(store, folders: folders);
  addTearDown(launches.dispose);
  await launches.load();
  final told = <LaunchMemory>[];
  launches.addListener(() => told.add(launches.memory));
  return (launches, told);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The switch is a setting of the settings file too, and it is owed there
  /// before its value is written (task 561).
  test(
    'the switch of the limits is owed first, and taken with no press',
    () async {
      final store = FakeLaunchStore();
      final order = <String>[];
      final launches = LaunchController(
        store: store,
        home: home,
        listHome: () async => const [],
        owePollLimits: () => order.add('owed, ${store.writes.length} written'),
      );
      addTearDown(launches.dispose);
      await launches.load();
      expect(launches.remembers, isTrue);

      launches.setPollLimits(true);
      expect(order, isEmpty, reason: 'it is so already');
      launches.setPollLimits(false);
      expect(order, ['owed, 1 written']);
      launches.takePollLimits(true);
      expect(launches.memory.pollLimits, isTrue);
      expect(order, hasLength(1));

      final unread = controller(FakeLaunchStore()..throws = true);
      addTearDown(unread.dispose);
      await unread.load();
      expect(unread.remembers, isFalse);
    },
  );

  group('the logins', () {
    /// Decision 4 of the plan: `.claude-auth-*` by their word, a number as a
    /// number, then the shared login; a login folder of another name is the
    /// owner's to add.
    test(
      'are seeded from the home by their word, the shared one last',
      () async {
        final store = FakeLaunchStore();
        final launches = controller(store);
        addTearDown(launches.dispose);

        await launches.load();

        expect(launches.logins, [c1, c2, c10, LaunchLogin.shared]);
        expect(
          [for (final login in launches.logins) login.word],
          ['c1', 'c2', 'c10', null],
        );
        expect(launches.memory.seeded, isTrue);
        expect(store.writes, hasLength(1));
        expect(LaunchMemory.decode(store.stored).logins, launches.logins);
      },
    );

    test('are seeded once: a login removed does not come back', () async {
      final store = FakeLaunchStore();
      final (first, _) = await loaded(store);
      first.removeLogin(c2);
      var listed = 0;

      final second = controller(store, listed: () => listed += 1);
      addTearDown(second.dispose);
      await second.load();

      expect(second.logins, [c1, c10, LaunchLogin.shared]);
      expect(listed, 0);
    });

    test('are seeded again from a memory this build cannot read', () async {
      final launches = controller(FakeLaunchStore('{"seeded": "yes"'));
      addTearDown(launches.dispose);

      await launches.load();

      expect(launches.logins, [c1, c2, c10, LaunchLogin.shared]);
    });

    test('are the shared one alone when the home cannot be listed', () async {
      final store = FakeLaunchStore();
      final launches = LaunchController(
        store: store,
        home: home,
        listHome: () async => throw const FileSystemException('no home'),
      );
      addTearDown(launches.dispose);

      await launches.load();

      expect(launches.logins, [LaunchLogin.shared]);
      expect(launches.memory.seeded, isTrue);
    });

    /// A login's folder is taken as the panel gave it, a slash at the end
    /// left off; it goes before the shared one.
    test('take a folder whose name gives a new word', () async {
      final store = FakeLaunchStore();
      final (launches, told) = await loaded(store);

      expect(launches.addLogin('$home/.claude-work/'), LoginAddition.added);

      const work = LaunchLogin(directory: '$home/.claude-work');
      expect(launches.logins, [c1, c2, c10, work, LaunchLogin.shared]);
      expect(LaunchMemory.decode(store.stored).logins, launches.logins);
      expect(told, hasLength(1));
    });

    /// Two logins with one word could not be told apart on a row.
    test('refuse a folder that gives no word, or a word taken', () async {
      final store = FakeLaunchStore();
      final (launches, told) = await loaded(store);
      final before = launches.logins;

      expect(
        launches.addLogin('$home/.claude-auth-\u{7}'),
        LoginAddition.noWord,
      );
      expect(launches.addLogin('/'), LoginAddition.noWord);
      expect(
        launches.addLogin('/Volumes/Disk/.claude-auth-1'),
        LoginAddition.taken,
      );
      expect(launches.addLogin('$home/.claude-auth-2'), LoginAddition.taken);

      expect(launches.logins, before);
      expect(store.writes, hasLength(1));
      expect(told, isEmpty);
      expect(() => launches.addLogin('.claude-auth-3'), throwsArgumentError);
    });

    /// There would be no way to bring it back.
    test('keep the shared login, which is never removed', () async {
      final store = FakeLaunchStore();
      final (launches, told) = await loaded(store);

      launches.removeLogin(LaunchLogin.shared);

      expect(launches.logins, [c1, c2, c10, LaunchLogin.shared]);
      expect(store.writes, hasLength(1));
      expect(told, isEmpty);
    });

    test('are hidden and shown again, and written each time', () async {
      final store = FakeLaunchStore();
      final (launches, told) = await loaded(store);

      launches.setHidden(c2, true);
      expect(launches.logins, [c1, c2.hiding(true), c10, LaunchLogin.shared]);
      expect(launches.shownLogins, [c1, c10, LaunchLogin.shared]);
      launches.setHidden(c2, false);

      expect(launches.shownLogins, [c1, c2, c10, LaunchLogin.shared]);
      expect(store.writes, hasLength(3));
      expect(told, hasLength(2));
    });

    /// The page needs one login to start with.
    test('keep one shown: the last shown is not hidden', () async {
      final store = FakeLaunchStore();
      final (launches, _) = await loaded(store);

      for (final login in [c1, c2, c10, LaunchLogin.shared]) {
        launches.setHidden(login, true);
      }

      expect(launches.shownLogins, [LaunchLogin.shared]);
      expect(store.writes, hasLength(4));
    });

    test('show the shared one again when the last shown is removed', () async {
      final store = FakeLaunchStore();
      final (launches, _) = await loaded(store);
      for (final login in [LaunchLogin.shared, c2, c10]) {
        launches.setHidden(login, true);
      }

      launches.removeLogin(c1);

      expect(launches.logins, [
        c2.hiding(true),
        c10.hiding(true),
        LaunchLogin.shared,
      ]);
      expect(launches.shownLogins, [LaunchLogin.shared]);
    });
  });

  group('a launch', () {
    test('is remembered with its login', () async {
      final store = FakeLaunchStore();
      final (launches, told) = await loaded(store);

      launches.remember('$home/p', c2);

      expect(launches.memory.launches, [
        LaunchRecord(
          folder: '$home/p',
          at: DateTime.utc(2026, 10, 17, 12),
          login: c2.key,
        ),
      ]);
      expect(
        LaunchMemory.decode(store.stored).launches,
        launches.memory.launches,
      );
      expect(told, hasLength(1));
    });

    test('is offered again among the recent folders', () async {
      final (launches, _) = await loaded(
        FakeLaunchStore(),
        folders: {'$home/p'},
      );
      launches.remember('$home/p', c1);
      launches.remember('$home/q', c1);

      expect(launches.recentFolders(), ['$home/p']);
    });

    /// Decision 13 of the dialog's plan: the «File» menu offers ten.
    test('offers ten recent folders, or as many as asked', () async {
      final folders = {for (var n = 1; n <= 10; n++) '$home/p$n'};
      final (launches, _) = await loaded(
        FakeLaunchStore(
          LaunchMemory(
            seeded: true,
            logins: const [LaunchLogin.shared],
            launches: [
              for (var n = 10; n >= 1; n--)
                LaunchRecord(
                  folder: '$home/p$n',
                  at: DateTime.utc(2026, 10, 17, n),
                ),
            ],
          ).encode(),
        ),
        folders: folders,
      );

      expect(launches.recentFolders(), [
        for (var n = 10; n >= 1; n--) '$home/p$n',
      ]);
      expect(launches.recentFolders(limit: 2), ['$home/p10', '$home/p9']);
    });

    test('launch.recent: as many are offered and kept as it says', () async {
      var values = WindowValues.fromJson({'launch.recent': 12})!;
      final store = FakeLaunchStore();
      final launches = LaunchController(
        store: store,
        home: home,
        listHome: () async => const [],
        folderExists: (_) => true,
        values: () => values,
      );
      addTearDown(launches.dispose);
      await launches.load();
      for (var n = 1; n <= 14; n++) {
        launches.remember('$home/p$n', LaunchLogin.shared);
      }
      expect(launches.recentFolders(), hasLength(12));
      // As many again after a restart.
      expect(LaunchMemory.decode(store.stored).launches, hasLength(12));

      values = WindowValues.fromJson({'launch.recent': 2})!;
      expect(launches.recentFolders(), ['$home/p14', '$home/p13']);
      launches.rememberCodex('$home/p15');
      expect(launches.memory.launches, hasLength(2));
    });
  });

  group('a store', () {
    /// A memory that could not be read may still be there: written over, it
    /// would lose the owner's logins and launches for good.
    test('that cannot be read is written nothing in this run', () async {
      final store = FakeLaunchStore()..throws = true;
      final (launches, _) = await loaded(store);
      store.throws = false;

      launches.remember('$home/p', c1);

      expect(launches.logins, [c1, c2, c10, LaunchLogin.shared]);
      expect(launches.memory.launches.single.folder, '$home/p');
      expect(store.writes, isEmpty);
    });

    test('that cannot be written leaves the controller going', () async {
      final store = FakeLaunchStore();
      final (launches, told) = await loaded(store);
      store.throws = true;

      launches.remember('$home/p', c1);
      launches.setHidden(c2, true);
      await pumpEventQueue();

      expect(launches.memory.launches.single.folder, '$home/p');
      expect(launches.shownLogins, [c1, c10, LaunchLogin.shared]);
      expect(told, hasLength(2));
    });
  });

  group('the host', () {
    test('keeps the memory for the controller', () async {
      final host = FakeNativeHost()
        ..reply('launchMemory', '{"seeded":true}')
        ..reply('rememberLaunchMemory', null);
      const store = NativeLaunchStore(NativeControl());

      expect(await store.read(), '{"seeded":true}');
      await store.write('{}');

      expect(
        [for (final call in host.calls) call.method],
        ['launchMemory', 'rememberLaunchMemory'],
      );
      expect(host.calls.last.arguments, {'memory': '{}'});
    });

    test('that refuses lets the refusal reach the controller', () async {
      FakeNativeHost().fail('launchMemory', PlatformException(code: 'gone'));

      await expectLater(
        const NativeLaunchStore(NativeControl()).read(),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  test('the folders of a home are its directories, dot ones too', () async {
    final room = Directory.systemTemp.createTempSync('saqlume-launch-home');
    addTearDown(() => room.deleteSync(recursive: true));
    Directory('${room.path}/.claude-auth-1').createSync();
    Directory('${room.path}/Documents').createSync();
    File('${room.path}/.zshrc').writeAsStringSync('');

    final names = await directoryNames(room.path);

    expect(names..sort(), ['.claude-auth-1', 'Documents']);
  });

  test('a folder of a worktree is found in the main checkout on the disk', () {
    final room = Directory.systemTemp
        .createTempSync('saqlume-launch-main')
        .resolveSymbolicLinksSync();
    addTearDown(() => Directory(room).deleteSync(recursive: true));
    final main = '$room/project';
    final worktree = '$main/.claude/worktrees/kj';
    Directory('$main/.git/worktrees/kj').createSync(recursive: true);
    Directory('$main/native').createSync();
    Directory('$worktree/native').createSync(recursive: true);
    File('$worktree/.git')
        .writeAsStringSync('gitdir: $main/.git/worktrees/kj\n');
    final it = LaunchController(
      store: FakeLaunchStore(null),
      home: home,
      listHome: () async => const [],
    );

    expect(it.mainFolderOf('$worktree/native'), '$main/native');
    expect(it.mainFolderOf('$main/native'), isNull);
  });

  /// The owner's word of 2026-10-22: «claude / codex (только те, что есть
  /// на машине)».
  test('a new session offers the agents found, Claude Code first', () async {
    Future<List<AgentVendor>> offered({String? claude, String? codex}) =>
        foundAgents(claude: () async => claude, codex: () async => codex);

    expect(await offered(claude: '/c', codex: '/x'), [
      AgentVendor.claude,
      AgentVendor.codex,
    ]);
    expect(await offered(claude: '/c'), [AgentVendor.claude]);
    expect(await offered(codex: '/x'), [AgentVendor.codex]);
    expect(await offered(), [AgentVendor.claude]);
  });

  test('the agents missing are those not found, both with neither', () async {
    Future<List<AgentVendor>> missing({String? claude, String? codex}) =>
        missingAgents(claude: () async => claude, codex: () async => codex);

    expect(await missing(claude: '/c', codex: '/x'), isEmpty);
    expect(await missing(codex: '/x'), [AgentVendor.claude]);
    expect(await missing(claude: '/c'), [AgentVendor.codex]);
    expect(await missing(), [AgentVendor.claude, AgentVendor.codex]);
  });

  test('a codex launch is remembered with codex last', () async {
    final store = FakeLaunchStore(
      const LaunchMemory(seeded: true, logins: [LaunchLogin.shared]).encode(),
    );
    final controller = LaunchController(
      store: store,
      home: home,
      listHome: () async => const [],
      clock: () => DateTime.utc(2026, 10, 22, 19),
    );
    await controller.load();

    controller.rememberCodex('$home/p');

    expect(controller.memory.lastAgent, AgentVendor.codex);
    expect(
      LaunchMemory.decode(store.writes.last).launches.single.folder,
      '$home/p',
    );
  });
}
