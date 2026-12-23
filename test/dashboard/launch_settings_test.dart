import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/dashboard/desktop_controls.dart';
import 'package:saqlume/dashboard/settings/launch_settings.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launch_memory.dart';

import '../support/fake_launch_store.dart';

const _home = '/Users/owner';
const _c1 = LaunchLogin(directory: '$_home/.claude-auth-1');
const _work = LaunchLogin(directory: '$_home/.claude-work');

void main() {
  late FakeLaunchStore store;
  late List<({bool hidden, String? startingAt})> asked;
  String? chosen;

  setUp(() {
    asked = [];
    chosen = null;
  });

  /// The card's list alone, over a memory of [logins].
  Future<LaunchController> open(
    WidgetTester tester, {
    List<LaunchLogin> logins = const [_c1, _work, LaunchLogin.shared],
  }) async {
    store = FakeLaunchStore(
      LaunchMemory(seeded: true, logins: logins).encode(),
    );
    final launches = LaunchController(
      store: store,
      home: _home,
      listHome: () async => const [],
      folderExists: (_) => true,
    );
    addTearDown(launches.dispose);
    await launches.load();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: Scaffold(
          body: LaunchLogins(
            launches: launches,
            chooseFolder: ({required hidden, startingAt}) async {
              asked.add((hidden: hidden, startingAt: startingAt));
              return chosen;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return launches;
  }

  Finder row(LaunchLogin login) => find.byKey(Key('launch-login-${login.key}'));

  Finder shownSwitch(LaunchLogin login) =>
      find.byKey(Key('launch-login-shown-${login.key}'));

  Finder remove(LaunchLogin login) =>
      find.byKey(Key('launch-login-remove-${login.key}'));

  Future<void> add(WidgetTester tester, String? folder) async {
    chosen = folder;
    await tester.tap(find.byKey(const Key('launch-login-add')));
    await tester.pumpAndSettle();
  }

  testWidgets('the limits are asked for until the owner says no', (
    tester,
  ) async {
    final launches = await open(tester);
    final tile = find.byKey(const Key('launch-poll-limits'));
    DesktopSwitch shown() => tester.widget(
      find.descendant(of: tile, matching: find.byType(DesktopSwitch)),
    );
    expect(shown().value, isTrue);

    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(shown().value, isFalse);
    expect(launches.memory.pollLimits, isFalse);
    expect(LaunchMemory.decode(await store.read()).pollLimits, isFalse);
  });

  testWidgets('a login shows its word and its path from home', (tester) async {
    await open(tester);

    for (final (login, word, path) in [
      (_c1, 'c1', '~/.claude-auth-1'),
      (_work, 'work', '~/.claude-work'),
    ]) {
      expect(
        find.descendant(of: row(login), matching: find.text(word)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(login), matching: find.text(path)),
        findsOneWidget,
      );
    }
  });

  /// Decision 3: the shared login has no folder to name, and no way back if
  /// it were taken away; it can only be hidden.
  testWidgets('the shared login has its name, no path and no remove', (
    tester,
  ) async {
    await open(tester);

    final shared = row(LaunchLogin.shared);
    expect(
      find.descendant(of: shared, matching: find.text('shared')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: shared, matching: find.byType(Text)),
      findsOneWidget,
    );
    expect(remove(LaunchLogin.shared), findsNothing);
    expect(shownSwitch(LaunchLogin.shared), findsOneWidget);
  });

  testWidgets('the switch hides a login from the page and shows it again', (
    tester,
  ) async {
    final launches = await open(tester);

    await tester.tap(shownSwitch(_c1));
    await tester.pumpAndSettle();
    expect(launches.shownLogins, [_work, LaunchLogin.shared]);
    expect(tester.widget<DesktopSwitch>(shownSwitch(_c1)).value, isFalse);
    expect(store.writes, isNotEmpty);

    await tester.tap(shownSwitch(_c1));
    await tester.pumpAndSettle();
    expect(launches.shownLogins, [_c1, _work, LaunchLogin.shared]);
  });

  /// The page needs one login to start with: the last one shown keeps its
  /// switch on.
  testWidgets('the last login shown cannot be hidden', (tester) async {
    await open(tester, logins: [_c1, LaunchLogin.shared.hiding(true)]);

    expect(tester.widget<DesktopSwitch>(shownSwitch(_c1)).onChanged, isNull);
    expect(
      tester.widget<DesktopSwitch>(shownSwitch(LaunchLogin.shared)).onChanged,
      isNotNull,
    );
  });

  /// Decision 3 and Task 3's rule: taken off the list, the last login shown
  /// gives the shared one back, so the page still has one.
  testWidgets('the last login shown removed brings the shared one back', (
    tester,
  ) async {
    final launches = await open(
      tester,
      logins: [_c1, LaunchLogin.shared.hiding(true)],
    );

    await tester.tap(remove(_c1));
    await tester.pumpAndSettle();

    expect(launches.logins, [LaunchLogin.shared]);
    expect(
      tester.widget<DesktopSwitch>(shownSwitch(LaunchLogin.shared)).value,
      isTrue,
    );
  });

  testWidgets('remove takes a login off the list', (tester) async {
    final launches = await open(tester);

    await tester.tap(remove(_work));
    await tester.pumpAndSettle();

    expect(row(_work), findsNothing);
    expect(launches.logins, [_c1, LaunchLogin.shared]);
  });

  /// Decision 14: a login's folder starts with a dot, so the panel shows the
  /// hidden files.
  testWidgets('add login chooses with hidden files and adds the folder', (
    tester,
  ) async {
    final launches = await open(tester);

    await add(tester, '$_home/.claude-auth-3');

    expect(asked.single.hidden, isTrue);
    expect(
      find.descendant(
        of: row(const LaunchLogin(directory: '$_home/.claude-auth-3')),
        matching: find.text('c3'),
      ),
      findsOneWidget,
    );
    expect(launches.logins.map((login) => login.word), contains('c3'));
  });

  /// Section 8 of `2026-10-17-new-session-dialog-design.md`: the panel
  /// opens in the folder the logins share, the home when they share none
  /// inside it.
  for (final (which, logins, folder) in [
    ('two logins in the home', const [_c1, _work, LaunchLogin.shared], _home),
    (
      'two logins in a folder of the home',
      const [
        LaunchLogin(directory: '$_home/logins/.claude-auth-1'),
        LaunchLogin(directory: '$_home/logins/.claude-work'),
        LaunchLogin.shared,
      ],
      '$_home/logins',
    ),
    (
      'a login outside the home',
      const [
        LaunchLogin(directory: '/Volumes/disk/.claude-auth-1'),
        LaunchLogin.shared,
      ],
      _home,
    ),
    ('the shared login alone', const [LaunchLogin.shared], _home),
  ]) {
    testWidgets('add login starts the panel where the logins are: $which', (
      tester,
    ) async {
      await open(tester, logins: logins);

      await add(tester, null);

      expect(asked, [(hidden: true, startingAt: folder)]);
    });
  }

  /// Decision 1: the word is the helper's rule, and a folder it gives no
  /// word for would be a login no row could name.
  testWidgets('a folder whose name gives no word is not added, and says so', (
    tester,
  ) async {
    final launches = await open(tester);
    final long = '$_home/.claude-auth-${'x' * 30}';

    await add(tester, long);

    expect(launches.logins, hasLength(3));
    expect(
      find.text(
        'This folder\'s name gives no word: ~/.claude-auth-${'x' * 30}',
      ),
      findsOneWidget,
    );
  });

  /// Two logins with one word could not be told apart on a row.
  testWidgets('a second login with the same word is not added, and says so', (
    tester,
  ) async {
    final launches = await open(tester);

    await add(tester, '/Volumes/disk/.claude-auth-1');

    expect(launches.logins, hasLength(3));
    expect(
      find.text('A login with this word is already on the list: c1'),
      findsOneWidget,
    );
  });

  testWidgets('a cancelled choice adds nothing and says nothing', (
    tester,
  ) async {
    final launches = await open(tester);

    await add(tester, null);

    expect(asked, hasLength(1));
    expect(launches.logins, hasLength(3));
    expect(store.writes, isEmpty);
    expect(find.textContaining('word'), findsNothing);
  });

  testWidgets('the reason goes once a login is added', (tester) async {
    await open(tester);
    await add(tester, '/Volumes/disk/.claude-auth-1');
    expect(find.textContaining('already on the list'), findsOneWidget);

    await add(tester, '$_home/.claude-auth-3');

    expect(find.textContaining('already on the list'), findsNothing);
  });
}
