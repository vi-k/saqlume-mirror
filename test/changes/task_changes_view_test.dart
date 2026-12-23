import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/changes/task_changes_view.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/golden_clock.dart';
import '../support/task_changes_fakes.dart';

void main() {
  late FakeChanges helper;
  late List<ChangesSpot> spots;
  late TaskChangesBook book;
  final grid = find.byType(MdGridView);
  Finder key(String name) => find.byKey(ValueKey('changes-$name'));

  setUp(() {
    helper = FakeChanges();
    spots = [];
  });

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(1000, 600),
    Brightness brightness = Brightness.light,
    Locale locale = const Locale('en'),
    ChangesSpot spot = const ChangesSpot(),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    book = helper.book(spot: spot);
    addTearDown(book.dispose);
    await withClock(Clock.fixed(edgeTime(5)), () async {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          theme: brightness == Brightness.dark
              ? dashboardDarkTheme
              : dashboardLightTheme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TaskChangesView(
            book: book,
            links: ConsoleLinks(
              opener: const _NoOpener(),
              home: '/Users/ann',
              hostNames: const {},
              note: (_) {},
              beep: () {},
            ),
            stageName: (stage) => stage == 'trial' ? 'Trial' : stage,
            onSpot: spots.add,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
    });
  }

  /// The words of the row [name], as they stand.
  String said(WidgetTester tester, String name) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(of: key(name), matching: find.byType(Text)),
    ))
      text.data ?? text.textSpan!.toPlainText(),
  ].join('|');

  Future<void> press(WidgetTester tester, String name) async {
    await tester.tap(key(name), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump(Duration.zero);
  }

  testWidgets('the parts of the work are named by what they follow, with '
      'their counts', (tester) async {
    await show(tester);
    expect(said(tester, 'part-whole'), 'The whole task|3 · +60 −3');
    expect(said(tester, 'part-uncommitted'), 'Uncommitted|1 · +2');
    expect(said(tester, 'part-1'), 'Before the design review|1 · +10');
    expect(said(tester, 'part-2'), 'After design review 1|2 · +20 −1');
    expect(said(tester, 'part-3'), startsWith('After the return · Trial|, '));
    expect(
      find.descendant(of: key('files'), matching: find.text('Files · 2')),
      findsOneWidget,
    );
  });

  testWidgets('a part and a file pressed are shown, the place told to be '
      'kept', (tester) async {
    helper.rows['2-3'] = [
      changedFile('lib/a.dart', old: 'old', now: 'new'),
      changedFile('lib/c.dart', status: 'deleted', old: 'gone')..remove('new'),
    ];
    await show(tester);
    await press(tester, 'part-2');
    expect(said(tester, 'path'), isEmpty);
    expect(tester.widget<Text>(key('path')).data, 'lib/a.dart');
    expect(mdGridDrawn(tester, grid), ['text of old', 'text of new']);
    await press(tester, 'file-lib/c.dart');
    expect(mdGridDrawn(tester, grid), ['text of gone']);
    expect(spots.last.written, book.spot.written);
    expect(ChangesSpot.parse(spots.last.written).file, 'lib/c.dart');
  });

  testWidgets('with Shift the parts up to the one pressed are taken', (
    tester,
  ) async {
    await show(tester);
    await press(tester, 'part-1');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(tester, 'part-2');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(book.choice, const ChangesStretches(1, 2));
  });

  testWidgets('the arrows, N and P go through the edits of all the files', (
    tester,
  ) async {
    helper.rows['1-null'] = [
      changedFile('a', old: 'a1', now: 'a2'),
      changedFile('b', old: 'b1', now: 'b2'),
    ];
    helper.texts['a1'] = '1\n2\n3\n4\n5\n'.codeUnits;
    helper.texts['a2'] = '1\nx\n3\n4\ny\n'.codeUnits;
    await show(tester);
    String at() => tester.widget<Text>(key('at')).data!;
    expect(at(), 'edit 1 of 2');
    await press(tester, 'next');
    expect(at(), 'edit 2 of 2');
    await press(tester, 'next');
    expect(tester.widget<Text>(key('path')).data, 'b');
    expect(book.canStep(forward: true), isFalse);

    await tester.tap(grid);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(tester.widget<Text>(key('path')).data, 'a');
    expect(at(), 'edit 2 of 2');
    await tester.tap(grid);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(at(), 'edit 1 of 2');
  });

  testWidgets('in a narrow place the parts and the files are two menus over '
      'the file', (tester) async {
    await show(tester, size: const Size(500, 600));
    expect(key('side'), findsNothing);
    expect(said(tester, 'parts-menu'), 'The whole task');
    expect(said(tester, 'files-menu'), 'design.md|3');
    await tester.tap(key('parts-menu'));
    await tester.pumpAndSettle();
    await press(tester, 'part-2');
    await tester.pumpAndSettle();
    expect(key('parts'), findsNothing);
    expect(said(tester, 'parts-menu'), 'After design review 1');
    await tester.tap(key('files-menu'));
    await tester.pumpAndSettle();
    await press(tester, 'file-lib/b.dart');
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(key('path')).data, 'lib/b.dart');
  });

  group('says why there is nothing', () {
    Future<void> says(WidgetTester tester, String text) async {
      await show(tester);
      expect(tester.widget<Text>(key('said').first).data, text);
    }

    testWidgets('no session took the task', (tester) async {
      helper.summary = {...helper.summary, 'stretches': [], 'total': null};
      await says(tester, 'No session has taken this task yet.');
    });

    testWidgets('begun before this version', (tester) async {
      helper.summary = {
        ...helper.summary,
        'stretches': [],
        'total': null,
        'old': true,
      };
      await says(
        tester,
        'The task was begun before this version, and there is nothing left to '
        'put its changes together from.',
      );
    });

    testWidgets('a helper that does not know of it, with nothing to press', (
      tester,
    ) async {
      helper.failure = const HelperProtocolException('unknown_request', 'no');
      await says(
        tester,
        'The helper is older than the app and keeps no changes of tasks. '
        'Register it again in Settings → Helper service.',
      );
      expect(find.byType(TextButton), findsNothing);
    });

    testWidgets('a refusal, asked again by a press', (tester) async {
      helper.failure = const HelperProtocolException('io', 'No disk');
      await says(tester, 'The changes did not read: No disk');
      helper.failure = null;
      await tester.tap(find.text('Read again'));
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(key('part-whole'), findsOneWidget);
    });

    testWidgets('a part with no edits', (tester) async {
      helper.rows['1-null'] = [];
      await says(tester, 'No edits here.');
    });

    testWidgets('a file that is no text', (tester) async {
      helper.rows['1-null'] = [changedFile('a.png')..['binary'] = true];
      await says(tester, 'Not a text file: there are no lines to compare.');
    });
  });

  group('picture', () {
    goldensNeedUTC();
    for (final brightness in Brightness.values) {
      testWidgets('of the tab, ${brightness.name}', (tester) async {
        helper.rows['1-null'] = [
          changedFile('docs/design.md', status: 'added')..['document'] = true,
          changedFile('lib/panel/view.dart', old: 'v1', now: 'v2', removed: 1)
            ..['mixed'] = true,
          changedFile('lib/panel/new.dart', status: 'added', added: 12),
          changedFile('lib/gone.dart', status: 'deleted', added: 0, removed: 9),
        ];
        helper.texts['v1'] = '# Title\none\ntwo\nthree\n'.codeUnits;
        helper.texts['v2'] = '# Title\none\nTWO\nthree\nfour\n'.codeUnits;
        await show(
          tester,
          size: const Size(900, 360),
          brightness: brightness,
          locale: const Locale('ru'),
          spot: ChangesSpot.parse('?part=whole&file=lib%2Fpanel%2Fview.dart'),
        );
        await expectLater(
          find.byType(TaskChangesView),
          matchesGoldenFile('../goldens/task-changes-${brightness.name}.png'),
        );
      }, tags: 'macos');
    }
  });
}

final class _NoOpener implements LinkOpener {
  const _NoOpener();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
