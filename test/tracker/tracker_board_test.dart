import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/held_plates.dart';
import 'package:saqlume/console/held_view.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_board.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_done.dart';
import 'package:saqlume/tracker/tracker_row_entries.dart';
import 'package:saqlume/tracker/tracker_task_view.dart' show TrackerHeldStages;

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';

const _cycle = [
  {'id': 'design', 'name': 'Design', 'gate': true},
  {'id': 'build', 'name': 'Build', 'gate': false},
];

/// The board the tab «In progress» and the top of a Conversation share (task
/// 567), as the Conversation has it: of several projects, what is done with
/// no term. What the tab alone shows is `tracker_working_view_test.dart`'s.
void main() {
  late FakeHelper helper;
  late DateTime now;
  late List<String> opened;
  late HeldView view;
  late bool doneFolded;
  late String a;
  late String b;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    helper = FakeHelper();
    now = DateTime(2026, 12, 26, 12);
    opened = [];
    view = HeldView.compact;
    doneFolded = false;
    final root = Directory.systemTemp.createTempSync('saqlume-board');
    addTearDown(() => root.deleteSync(recursive: true));
    final real = root.resolveSymbolicLinksSync();
    a = '$real/app';
    b = '$real/site';
    for (final project in [a, b]) {
      Directory('$project/.git').createSync(recursive: true);
      Directory('$project/.tracker').createSync();
    }
  });

  Map<String, Object?> item(int number, {bool isEpic = false}) => {
    'number': number,
    'folder': '$number-x',
    'is_epic': isEpic,
    'title': 'Item $number',
    'status': isEpic ? null : 'working',
    'order': number * 1024,
    'session': 'claude me',
    'stage': ?(isEpic ? null : 'build'),
  };

  Map<String, Object?> row(int number, {required Duration ago}) => {
    'number': number,
    'kind': 'task',
    'status': 'done',
    'title': 'Old $number',
    'path': '$number-old',
    'closed':
        '${now.subtract(ago).toUtc().toIso8601String().substring(0, 19)}Z',
    'cycle': _cycle,
    'stage': 'build',
    'entered': ['design'],
    'held_by': 'claude me',
  };

  /// The board of [items] and [archive] by project, a button over it turning
  /// its view.
  Future<void> show(
    WidgetTester tester, {
    required Map<String, List<Map<String, Object?>>> items,
    Map<String, List<Map<String, Object?>>> archive = const {},
    Duration? doneKept,
    bool archiveFails = false,
    String? routine,
  }) async {
    if (archiveFails) {
      helper.refuse(
        'tracker_archive',
        code: 'tracker_archive_failed',
        message: 'no',
      );
    } else {
      helper.replyBy(
        'tracker_archive',
        (payload) => {
          'version': 'v1',
          'rows': archive[payload['project']] ?? const <Object?>[],
          'next': null,
        },
      );
    }
    helper.replyBy(
      'tracker_list',
      (payload) => {
        'project': payload['project'],
        'exists': true,
        'revision': 1,
        'items': items[payload['project']],
        if (routine != null && payload['project'] == a)
          'routines': [
            {
              'number': 0,
              'key': routine,
              'folder': 'routines/$routine',
              'is_routine': true,
              'title': 'The mail',
              'status': null,
              'session': 'claude me',
              'routine': {'status': 'open', 'runner': 'agent'},
            },
          ],
        'aliases': <String, Object?>{},
        'notes': null,
        'archive': {'version': 'v1'},
        'workflow': {
          'origin': 'standard',
          'problems': <Object?>[],
          'cycles': {'task': _cycle, 'epic': _cycle},
        },
      },
    );
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final book = TrackerBook(controller);
    addTearDown(book.dispose);
    await tester.runAsync(() async {
      await controller.start();
      for (final project in items.keys) {
        await book.watch(project);
      }
      await pumpEventQueue();
    });
    tester.view
      ..physicalSize = const Size(900, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: StatefulBuilder(
              builder: (context, setState) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextButton(
                    onPressed: () => setState(() => view = view.next),
                    child: const Text('turn'),
                  ),
                  TrackerBoard(
                    key: const ValueKey('board'),
                    book: book,
                    padding: HeldMeasures.inset,
                    view: view,
                    doneKept: doneKept,
                    doneFolded: doneFolded,
                    onDoneFold: (folded) => setState(() => doneFolded = folded),
                    parts: [
                      for (final project in items.keys)
                        if (book.list(project) case final list?)
                          (
                            project: project,
                            list: list,
                            places: trackerSessionPlaces(list, [
                              ...list.items,
                              ...list.routines,
                            ]),
                            done: (now) => trackerDoneLately(
                              list,
                              book.archive(project)?.rows ?? const [],
                              now,
                              kept: doneKept,
                              mine: (_) => true,
                              shown: const {},
                            ),
                            folds: (
                              isFolded: (_, _) => true,
                              onFold: (_, _, {required folded}) {},
                            ),
                            steps: const {},
                            onOpen: (item) => opened.add(
                              '${project == a ? 'a' : 'b'}${item.ref.written}',
                            ),
                          ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
  }

  Finder key(String key) => find.byKey(ValueKey(key));

  /// The titles of the plates and sections drawn, from the top.
  List<String> drawn(WidgetTester tester) {
    final found = [
      for (final element in find.byType(HeldTaskPlate).evaluate())
        (
          tester.getRect(find.byWidget(element.widget)).top,
          (element.widget as HeldTaskPlate).keyed.task.title,
        ),
      for (final element in find.byType(HeldItemSection).evaluate())
        (
          tester.getRect(find.byWidget(element.widget)).top,
          (element.widget as HeldItemSection).keyed.task.title,
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, title) in found) title];
  }

  testWidgets('of two projects: each by number, the epics wider apart, what '
      'is done of both in one section at the foot, the first closed first', (
    tester,
  ) async {
    await show(
      tester,
      items: {
        a: [item(9), item(3), item(5, isEpic: true)],
        b: [item(2)],
      },
      archive: {
        a: [
          row(30, ago: const Duration(days: 2)),
          row(31, ago: const Duration(days: 40)),
        ],
        b: [row(32, ago: const Duration(days: 9))],
      },
    );
    expect(drawn(tester), [
      'Item 3',
      'Item 5',
      'Item 9',
      'Item 2',
      'Old 31',
      'Old 32',
      'Old 30',
    ]);
    final board = tester.getRect(key('board'));
    final third = tester.getRect(key('held-3-plate'));
    final epic = tester.getRect(key('held-5-section'));
    final ninth = tester.getRect(key('held-9-plate'));
    expect(third.topLeft - board.topLeft, const Offset(4, 4));
    expect(epic.top - third.bottom, 8);
    expect(ninth.top - epic.bottom, 8);
    expect(tester.getRect(key('held-2-plate')).top - ninth.bottom, 6);

    // With no term its heading names none.
    expect(find.text(words.trackerClosedFold(3)), findsOneWidget);
    await tester.tap(key('tracker-working-fold-done'));
    await tester.pumpAndSettle();
    expect(doneFolded, isTrue);
    expect(drawn(tester), ['Item 3', 'Item 5', 'Item 9', 'Item 2']);
  });

  testWidgets('what is done stays with no term, and goes with one', (
    tester,
  ) async {
    for (final (kept, left) in [
      (null, ['Old 30']),
      (const Duration(hours: 24), <String>[]),
    ]) {
      var at = now;
      await tester.pumpWidget(const SizedBox.shrink());
      await withClock(Clock(() => at), () async {
        await show(
          tester,
          items: {a: []},
          archive: {
            a: [row(30, ago: const Duration(hours: 23, minutes: 50))],
          },
          doneKept: kept,
        );
        expect(drawn(tester), ['Old 30']);
        at = at.add(const Duration(minutes: 10));
        await tester.pump(const Duration(minutes: 10));
        await tester.pump();
        expect(drawn(tester), left);
        // Past midnight its hour is another day's.
        at = at.add(const Duration(hours: 13));
        await tester.pump(const Duration(hours: 13));
        await tester.pump();
        expect(drawn(tester), left);
      });
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // «если у сессии только выполненные задачи, то пусть не будет строки
  // "Выполненные"» (the owner, 2026-12-27).
  group('the row over what is done (task 581)', () {
    List<Map<String, Object?>> done() => [
      row(30, ago: const Duration(hours: 2)),
    ];

    testWidgets('is not there with nothing in progress, and nothing is folded '
        'then', (tester) async {
      for (final folded in [false, true]) {
        doneFolded = folded;
        await tester.pumpWidget(const SizedBox.shrink());
        await show(tester, items: {a: [], b: []}, archive: {a: done()});
        expect(key('tracker-working-fold-done'), findsNothing);
        expect(drawn(tester), ['Old 30']);
        expect(
          tester.getRect(key('held-30-plate')).topLeft -
              tester.getRect(key('board')).topLeft,
          const Offset(4, 4),
        );
      }
    });

    testWidgets('is there under an item of any project, and folds', (
      tester,
    ) async {
      doneFolded = true;
      await show(
        tester,
        items: {
          a: [],
          b: [item(3)],
        },
        archive: {a: done()},
      );
      expect(key('tracker-working-fold-done'), findsOne);
      expect(drawn(tester), ['Item 3']);
    });

    testWidgets('is there whatever is in progress when it says a term', (
      tester,
    ) async {
      doneFolded = true;
      await withClock(
        Clock(() => now),
        () => show(
          tester,
          items: {a: []},
          archive: {a: done()},
          doneKept: const Duration(hours: 24),
        ),
      );
      expect(find.text(words.projectPageDone(24, 1)), findsOne);
      expect(drawn(tester), isEmpty);
    });

    testWidgets('is not there with nothing done', (tester) async {
      await show(
        tester,
        items: {
          a: [item(3)],
        },
      );
      expect(key('tracker-working-fold-done'), findsNothing);
      expect(drawn(tester), ['Item 3']);
    });

    testWidgets('leaves why an archive could not be read', (tester) async {
      await show(tester, items: {a: []}, archiveFails: true);
      expect(key('tracker-working-fold-done'), findsNothing);
      expect(key('tracker-working-archive-problem:$a'), findsOne);
    });
  });

  testWidgets('with nothing to show it takes no room', (tester) async {
    await show(tester, items: {a: [], b: []});
    expect(tester.getSize(key('board')).height, 0);
  });

  // Task 237, finding 2 of its review: each view drew an item's stages in
  // another place, and each turn of it built them anew.
  testWidgets("a turn of the view keeps each item's stages where they were "
      'read', (tester) async {
    await show(
      tester,
      items: {
        a: [item(5, isEpic: true), item(3)],
        b: [item(3)],
      },
    );
    Set<State> states() => {
      ...tester.stateList<State>(find.byType(TrackerHeldStages)),
    };
    final before = states();
    expect(before, hasLength(greaterThanOrEqualTo(2)));
    for (final next in [HeldView.full, HeldView.compact]) {
      await tester.tap(find.text('turn'));
      await tester.pumpAndSettle();
      expect(view, next);
      expect(states(), before);
    }
  });

  testWidgets('archives that cannot be read say whose they are', (
    tester,
  ) async {
    await show(
      tester,
      items: {
        a: [item(3)],
        b: [],
      },
      archiveFails: true,
    );
    String said(String project) => tester
        .widget<Text>(key('tracker-working-archive-problem:$project'))
        .data!;
    expect(said(a), startsWith('app: '));
    expect(said(b), startsWith('site: '));
  });

  // A routine has no number of its own (task 426).
  testWidgets('a routine is named by its key, and a press opens it', (
    tester,
  ) async {
    await show(
      tester,
      items: {
        a: [item(3)],
        b: [],
      },
      routine: 'mail',
    );
    expect(find.text('@mail'), findsOneWidget);
    expect(find.text('#0'), findsNothing);
    await tester.tap(find.text('@mail'));
    await tester.tap(key('held-3-plate'));
    expect(opened, ['a@mail', 'a#3']);
  });
}
