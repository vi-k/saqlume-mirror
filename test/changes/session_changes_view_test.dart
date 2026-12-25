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

import '../support/task_changes_fakes.dart';

/// A stretch of a session's work, as [sessionJson] takes them.
Map<String, Object?> stretch(
  int from, {
  int? to,
  int files = 1,
  Map<String, Object?> more = const {},
}) => {
  'from': from,
  'to': to,
  'kind': 'message',
  'at': edgeTime(from).millisecondsSinceEpoch ~/ 1000,
  if (to != null) ...{
    'to_kind': 'message',
    'to_at': edgeTime(to).millisecondsSinceEpoch ~/ 1000,
  },
  'files': files,
  'added': files * 10,
  'removed': 0,
  'said': 'word $from',
  ...more,
};

Map<String, Object?> sessionJson(
  List<Map<String, Object?>> stretches, {
  List<Map<String, Object?>>? totals,
  Map<String, Object?> more = const {},
}) => {
  'session': 'claude-s1',
  'record': 'k3f9x2ab',
  'project': '/project',
  'stretches': stretches,
  'totals':
      totals ??
      [
        if (stretches.isNotEmpty)
          stretch(stretches.first['from']! as int)..remove('said'),
      ],
  'uncommitted': {'files': 1, 'added': 2, 'removed': 0},
  'late': false,
  'code': true,
  'repository': '/project',
  'objects': '/objects',
  'alternates': '/alternates',
  'copy': '/project',
  ...more,
};

void main() {
  late FakeChanges helper;
  late TaskChangesBook book;
  late List<int> opened;
  Finder key(String name) => find.byKey(ValueKey('changes-$name'));

  setUp(() {
    helper = FakeChanges();
    opened = [];
  });

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(1000, 600),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    book = helper.book(of: const ChangesOfSession('claude-s1'));
    addTearDown(book.dispose);
    await withClock(Clock.fixed(edgeTime(5)), () async {
      await tester.pumpWidget(
        MaterialApp(
          theme: dashboardLightTheme,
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
            stageName: (stage) => stage,
            onTask: opened.add,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);
    });
  }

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

  /// What the helper says next, asked for by a boundary more.
  Future<void> moved(WidgetTester tester, Map<String, Object?> summary) async {
    helper
      ..summary = summary
      ..moved();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  /// The parts from the top down.
  List<String> parts(WidgetTester tester) {
    final rows = <(double, String)>[
      for (final row in tester.widgetList(
        find.byWidgetPredicate(
          (widget) => switch (widget.key) {
            ValueKey(value: final String key) =>
              key.startsWith('changes-part-') || key.startsWith('changes-idle'),
            _ => false,
          },
        ),
      ))
        (
          tester.getTopLeft(find.byWidget(row)).dy,
          (row.key! as ValueKey<String>).value.substring(8),
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, key) in rows) key];
  }

  testWidgets('the stretches go by the messages, the last one first, and '
      'those without edits in a row are one row, which unfolds', (
    tester,
  ) async {
    helper.summary = sessionJson([
      stretch(1, to: 2),
      stretch(2, to: 3, files: 0),
      stretch(3, to: 4, files: 0),
      stretch(4, to: 5, more: {'said': '  two\n lines '}),
      stretch(5, to: 6, files: 0),
      stretch(6, files: 0),
    ]);
    await show(tester);
    expect(parts(tester), [
      'part-whole',
      'part-uncommitted',
      'part-6',
      'part-5',
      'part-4',
      'idle-2',
      'part-1',
    ]);
    expect(said(tester, 'part-4'), startsWith('two lines|, '));
    await press(tester, 'idle-2');
    expect(parts(tester).skip(4), [
      'part-4',
      'idle-2',
      'part-3',
      'part-2',
      'part-1',
    ]);
    await press(tester, 'part-2');
    await press(tester, 'idle-2');
    expect(
      parts(tester),
      contains('part-2'),
      reason: 'the one shown is not hidden',
    );
  });

  testWidgets('the time a task was held is one stretch by its number, and '
      "opens the task's changes", (tester) async {
    helper.summary = sessionJson([
      stretch(1, to: 2),
      stretch(
        2,
        more: {
          'kind': 'task',
          'said': null,
          'tasks': [382, 453],
        },
      ),
    ]);
    await show(tester);
    expect(said(tester, 'part-2'), startsWith('#382, #453|, '));
    await press(tester, 'task-453');
    expect(opened, [453]);
    expect(book.choice, const ChangesWhole(), reason: 'the link alone');
    // Beside the links.
    await tester.tapAt(
      tester.getRect(key('part-2')).centerLeft + const Offset(10, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(book.choice, const ChangesStretches(2, 2));
  });

  testWidgets("the message whole is under the pointer, beside its row", (
    tester,
  ) async {
    final long = 'line of many\n' * 80;
    helper.summary = sessionJson([
      stretch(1, more: {'said': long}),
    ]);
    await show(tester);
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(pointer.removePointer);
    final row = tester.getRect(key('part-1'));
    await pointer.addPointer(location: row.center);
    await pointer.moveTo(row.center + const Offset(2, 0));
    await tester.pump(const Duration(seconds: 1));
    final card = tester.getRect(key('card-1'));
    expect(card.left, greaterThanOrEqualTo(row.right));
    expect(find.text(long), findsOneWidget);
    expect(card.height, lessThanOrEqualTo(360));
    await pointer.moveTo(card.center);
    await tester.pump(const Duration(seconds: 1));
    expect(key('card-1'), findsOneWidget, reason: 'the pointer is on it');
  });

  testWidgets('a new message leaves the stretch chosen chosen, and where it '
      'stands', (tester) async {
    final many = [for (var id = 1; id <= 60; id++) stretch(id, to: id + 1)];
    helper.summary = sessionJson([...many, stretch(61)]);
    await show(tester);
    await press(tester, 'part-55');
    final place = tester.getRect(key('part-55'));
    await moved(
      tester,
      sessionJson([...many, stretch(61, to: 62), stretch(62)]),
    );
    expect(book.choice, const ChangesStretches(55, 55));
    expect(tester.getRect(key('part-55')), place);
    expect(
      tester.getRect(key('parts')).height,
      lessThanOrEqualTo(300),
      reason: 'the files stay in sight',
    );
  });

  group('work left in another copy', () {
    setUp(() {
      helper.summary = sessionJson(
        [
          stretch(1, to: 2, more: {'folder': '/project'}),
          stretch(2, to: 3, more: {'folder': '/project', 'to_kind': 'end'}),
          stretch(4, more: {'folder': '/copies/tree', 'continued': true}),
        ],
        totals: [
          stretch(1, to: 3, more: {'folder': '/project', 'to_kind': 'end'}),
          stretch(4, more: {'folder': '/copies/tree'}),
        ],
        more: {'copy': '/copies/tree'},
      );
    });

    testWidgets('has a whole of its own', (tester) async {
      await show(tester);
      expect(parts(tester).take(2), ['part-whole', 'part-whole-1']);
      expect(
        said(tester, 'part-whole'),
        startsWith('The whole session · tree'),
      );
      expect(said(tester, 'part-4'), startsWith('tree · word 4'));
      helper.asked.clear();
      await press(tester, 'part-whole-1');
      expect(helper.asked, ['1-3@0']);
      expect(
        ChangesSpot.parse(book.spot.written).choice,
        const ChangesWhole(1),
      );
    });

    testWidgets('is not chosen together with what followed', (tester) async {
      await show(tester);
      await press(tester, 'part-1');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(tester, 'part-4');
      expect(book.choice, const ChangesStretches(4, 4));
      await press(tester, 'part-2');
      expect(book.choice, const ChangesStretches(2, 2));
      await press(tester, 'part-1');
      expect(book.choice, const ChangesStretches(1, 2));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    });
  });

  testWidgets('a session begun anew shows its whole: its numbers are others', (
    tester,
  ) async {
    helper.summary = sessionJson([stretch(1, to: 2), stretch(2)]);
    await show(tester);
    await press(tester, 'part-1');
    helper
      ..rows['1-2'] = [changedFile('lib/new.dart', now: 'n')]
      ..asked.clear();
    await moved(
      tester,
      sessionJson(
        [stretch(1, to: 2), stretch(2)],
        more: {'record': 'zzzzzzzz'},
      ),
    );
    expect(book.choice, const ChangesWhole());
    await press(tester, 'part-1');
    expect(helper.asked, contains('1-2@0'), reason: 'not what was read before');
    expect(key('file-lib/new.dart'), findsOneWidget);
  });

  group('says', () {
    testWidgets('which folder it follows, till others work there', (
      tester,
    ) async {
      helper.summary = sessionJson([
        stretch(1, to: 2, more: {'shared': true}),
        stretch(2),
      ]);
      await show(tester);
      expect(find.textContaining('Folder project.'), findsOneWidget);
      await press(tester, 'part-1');
      expect(find.textContaining('Folder project.'), findsNothing);
      expect(find.textContaining('Other sessions'), findsOneWidget);
    });

    testWidgets('that git threw a stretch away, and asks nothing of it', (
      tester,
    ) async {
      helper.summary = sessionJson([
        stretch(1, to: 2, files: 0, more: {'lost': true}),
        stretch(2),
      ]);
      await show(tester);
      helper.asked.clear();
      await press(tester, 'part-1');
      expect(helper.asked, isEmpty);
      expect(find.textContaining('Git no longer has'), findsNWidgets(2));
    });

    testWidgets('that snapshots began late, where they begin', (tester) async {
      helper.summary = sessionJson(
        [stretch(1, to: 2), stretch(2)],
        more: {'late': true},
      );
      await show(tester);
      expect(find.textContaining('Snapshots began'), findsOneWidget);
      await press(tester, 'part-2');
      expect(find.textContaining('Snapshots began'), findsNothing);
      await press(tester, 'part-1');
      expect(find.textContaining('Snapshots began'), findsOneWidget);
    });

    testWidgets('that the first snapshots were not taken', (tester) async {
      helper.summary = sessionJson(const [], more: {'missed': true});
      await show(tester);
      expect(find.textContaining('at your message was not'), findsOneWidget);
      await moved(
        tester,
        sessionJson(
          [
            stretch(1, to: 2, more: {'missed': true}),
            stretch(2),
          ],
          totals: [
            stretch(1, more: {'missed': true})..remove('said'),
          ],
          more: {'late': true},
        ),
      );
      final missed = find.textContaining('the messages before were not');
      expect(missed, findsOneWidget);
      expect(find.textContaining('Snapshots began'), findsNothing);
      await press(tester, 'part-2');
      expect(missed, findsNothing);
      await press(tester, 'part-1');
      expect(missed, findsOneWidget);
    });

    testWidgets('why there is nothing', (tester) async {
      final none = sessionJson(const [], more: {'record': null});
      helper.summary = none;
      await show(tester);
      expect(
        find.textContaining('no snapshots of this session'),
        findsOneWidget,
      );
      await moved(tester, {...none, 'code': false});
      expect(find.textContaining('is not in git'), findsOneWidget);
      await moved(tester, sessionJson([stretch(1)]));
      await moved(tester, none);
      expect(find.textContaining('were forgotten'), findsOneWidget);
    });

    testWidgets('that the helper is of a build before', (tester) async {
      helper.failure = const HelperProtocolException('invalid_request', 'no');
      await show(tester);
      expect(
        find.textContaining('keeps no changes of sessions'),
        findsOneWidget,
      );
    });
  });

  testWidgets('in a narrow place the stretches are in a menu', (tester) async {
    helper.summary = sessionJson([
      stretch(1, to: 2, files: 0),
      stretch(2, to: 3, files: 0),
      stretch(3),
    ]);
    await show(tester, size: const Size(500, 600));
    await press(tester, 'parts-menu');
    await press(tester, 'idle-1');
    await press(tester, 'part-2');
    expect(book.choice, const ChangesStretches(2, 2));
  });
}

final class _NoOpener implements LinkOpener {
  const _NoOpener();

  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}
