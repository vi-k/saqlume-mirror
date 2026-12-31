import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/held_plates.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_board.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_done.dart';
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_entries.dart';
import 'package:saqlume/tracker/tracker_task_view.dart' show TrackerHeldStages;

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';
import '../support/tracker_workflow_fixture.dart';

final _tickets = trackerFieldJson(
  'tickets',
  'text',
  important: true,
  links: {'TT-{n}': 'https://jira.example/browse/TT-{n}'},
);

/// The board the tab «In progress» and the top of a Conversation share (task
/// 567), as the Conversation has it: of several projects, what is done with
/// no term. What the tab alone shows is `tracker_working_view_test.dart`'s.
void main() {
  late FakeHelper helper;
  late DateTime now;
  late List<String> opened;
  late List<Uri> pages;
  late HeldView view;
  late List<HeldView> views;
  late bool groupsFolded;
  late String buildName;
  late bool doneFolded;
  late String a;
  late String b;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    helper = FakeHelper();
    now = DateTime(2026, 12, 26, 12);
    opened = [];
    pages = [];
    view = HeldView.compact;
    views = const [HeldView.full, HeldView.compact];
    groupsFolded = true;
    buildName = 'Build';
    doneFolded = false;
    final root = Directory.systemTemp.createTempSync('saqlume-board');
    addTearDown(() => root.deleteSync(recursive: true));
    final real = root.resolveSymbolicLinksSync();
    a = '$real/app';
    b = '$real/site';
    for (final project in [a, b]) {
      Directory('$project/.git').createSync(recursive: true);
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
    }
  });

  List<Map<String, Object?>> cycle() => [
    {'id': 'design', 'name': 'Design', 'gate': true},
    {'id': 'build', 'name': buildName, 'gate': false},
  ];

  Map<String, Object?> item(
    int number, {
    bool isEpic = false,
    bool isRelease = false,
    int? epic,
    Map<String, String> fields = const {},
  }) => {
    'epic': ?epic,
    if (fields.isNotEmpty) 'fields': fields,
    'number': number,
    'folder': '$number-x',
    'is_epic': isEpic,
    'is_release': isRelease,
    if (isRelease) 'marked': true,
    'title': 'Item $number',
    'status': isEpic || isRelease ? null : 'working',
    'order': number * 1024,
    'session': 'claude me',
    'stage': ?(isEpic || isRelease ? null : 'build'),
  };

  Map<String, Object?> row(
    int number, {
    required Duration ago,
    Map<String, String> fields = const {},
    String kind = 'task',
    int? epic,
  }) => {
    'epic': ?epic,
    if (fields.isNotEmpty) 'fields': fields,
    'number': number,
    'kind': kind,
    'status': 'done',
    'title': 'Old $number',
    'path': '$number-old',
    'closed':
        '${now.subtract(ago).toUtc().toIso8601String().substring(0, 19)}Z',
    'cycle': cycle(),
    'stage': 'build',
    'entered': ['design'],
    'held_by': 'claude me',
  };

  /// The snapshot with what the run of [routine] of the first project does:
  /// [run] over a routine open and held.
  Map<String, Object?> running(String routine, Map<String, Object?> run) =>
      snapshotJson()
        ..['routine_tasks'] = [
          {
            'project': a,
            'key': routine,
            'title': 'The mail',
            'status': 'open',
            'runner': 'agent',
            'session': 'claude me',
            ...run,
          },
        ];

  /// The board of [items] and [archive] by project, a button over it turning
  /// its view.
  Future<void> show(
    WidgetTester tester, {
    required Map<String, List<Map<String, Object?>>> items,
    Map<String, List<Map<String, Object?>>> archive = const {},
    Duration? doneKept,
    bool archiveFails = false,
    String? routine,
    Map<String, Object?>? run,
    bool asks = false,
    bool releaseStages = false,
    double width = 900,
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
          'cycles': {
            'task': cycle(),
            'epic': cycle(),
            if (releaseStages) 'release': cycle(),
          },
          'types': [
            trackerTypeJson(
              'feature',
              stages: ['design', 'build'],
              fields: [_tickets, trackerFieldJson('note', 'text')],
            ),
          ],
          'default_type': 'feature',
          'epic_fields': [_tickets],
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
    final book = TrackerBook(controller)
      ..sessions = fakeSessions(
        inputs: {'claude me': FakeSessionInput(askingOwner: asks)},
      );
    addTearDown(book.dispose);
    await tester.runAsync(() async {
      await controller.start();
      if (run != null) helper.publish(running(routine!, run));
      for (final project in items.keys) {
        await book.watch(project);
      }
      await pumpEventQueue();
    });
    tester.view
      ..physicalSize = Size(width, 2000)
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
                    onPressed: () => setState(
                      () => view =
                          views[(views.indexOf(view) + 1) % views.length],
                    ),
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
                    onAddress: pages.add,
                    parts: [
                      for (final project in items.keys)
                        if (book.list(project) case final list?)
                          (
                            project: project,
                            list: list,
                            places: trackerSessionPlaces(
                              list,
                              [...list.items, ...list.routines],
                              archive: book.archive(project)?.rows ?? const [],
                            ),
                            done: (now) => trackerDoneLately(
                              list,
                              book.archive(project)?.rows ?? const [],
                              now,
                              kept: doneKept,
                              mine: (_) => true,
                              shown: {
                                for (final item in list.items)
                                  if (item.isEpic) item.folder,
                              },
                            ),
                            folds: (
                              isFolded: (group, _) =>
                                  groupsFolded &&
                                  group != TrackerEpicGroup.working,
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

  // Task 599: «мне нужно тоже самое и внутри вкладок, на плашках задач».
  testWidgets('important fields stand between the number and the title', (
    tester,
  ) async {
    await show(
      tester,
      items: {
        a: [
          item(1, isEpic: true, fields: {'tickets': 'TT-1'}),
          item(2, epic: 1, fields: {'tickets': 'TT-2', 'note': 'quiet'}),
          item(3, fields: {'tickets': 'TT-3'}),
          item(4, fields: {'note': 'quiet'}),
        ],
      },
      archive: {
        a: [
          row(5, ago: const Duration(minutes: 5), fields: {'tickets': 'TT-5'}),
        ],
      },
    );
    String said(int number) => tester
        .widget<Text>(find.byKey(ValueKey('held-$number')))
        .textSpan!
        .toPlainText();
    for (final _ in const [HeldView.full, HeldView.compact]) {
      expect(said(1), 'TT-1 Item 1', reason: '$view');
      expect(said(2), 'TT-2 Item 2', reason: '$view');
      expect(said(3), 'TT-3 Item 3', reason: '$view');
      expect(said(4), 'Item 4', reason: '$view');
      expect(said(5), 'TT-5 Old 5', reason: '$view');
      await tester.tap(find.text('turn'));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  // Task 602: «следующей задачей надо будет добавить возможность делать из
  // полей ссылки».
  testWidgets('a number of an important field opens its page, the rest of '
      'the plate its item', (tester) async {
    await show(
      tester,
      items: {
        a: [
          item(1, isEpic: true, fields: {'tickets': 'TT-1'}),
          item(2, epic: 1, fields: {'tickets': 'TT-2, TT-22 later'}),
          item(3, fields: {'tickets': 'TT-3'}),
        ],
      },
      archive: {
        a: [
          row(5, ago: const Duration(minutes: 5), fields: {'tickets': 'TT-5'}),
        ],
      },
    );
    Future<void> press(String words) async {
      await tester.tapOnText(find.textRange.ofSubstring(words));
      await tester.pump();
    }

    for (final _ in const [HeldView.full, HeldView.compact]) {
      for (final ticket in ['TT-1', 'TT-2,', 'TT-22', 'TT-3', 'TT-5']) {
        await press(ticket);
      }
      expect(
        [for (final page in pages) page.pathSegments.last],
        ['TT-1', 'TT-2', 'TT-22', 'TT-3', 'TT-5'],
        reason: '$view',
      );
      expect(opened, isEmpty, reason: '$view: the page alone');
      pages.clear();
      for (final words in ['Item 1', 'later', 'Item 3', 'Old 5']) {
        await press(words);
      }
      expect(opened, ['a#1', 'a#2', 'a#3', 'a#5'], reason: '$view');
      expect(pages, isEmpty, reason: '$view');
      opened.clear();
      await tester.tap(find.text('turn'));
      await tester.pumpAndSettle();
    }
  });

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

  testWidgets('the row of what is done stands as far from what is over it as '
      'from what is under it, at the foot and in an epic', (tester) async {
    groupsFolded = false;
    views = HeldView.values;
    for (final epic in [2, 5]) {
      await show(
        tester,
        items: {
          a: [item(3), item(epic, isEpic: true), item(6, epic: epic)],
        },
        archive: {
          a: [
            row(30, ago: const Duration(days: 2)),
            row(31, ago: const Duration(days: 2), epic: epic),
          ],
        },
      );
      for (final _ in views) {
        final last = epic == 5 ? 'an epic' : 'a task';
        Rect plate(int number) => tester.getRect(
          key('held-$number-${view == HeldView.line ? 'line' : 'plate'}'),
        );
        (double, double) room(Rect over, String fold, Rect under) {
          final said = tester.getRect(
            find.descendant(of: key(fold), matching: find.byType(Text)),
          );
          return (said.top - over.bottom, under.top - said.bottom);
        }

        expect(
          room(
            epic == 5 ? tester.getRect(key('held-5-section')) : plate(3),
            'tracker-working-fold-done',
            plate(30),
          ),
          (10, 10),
          reason: '$view, after $last',
        );
        expect(room(plate(6), 'tracker-working-fold-closed-$epic', plate(31)), (
          4,
          4,
        ), reason: '$view, in an epic');
        await tester.tap(find.text('turn'));
        await tester.pumpAndSettle();
      }
    }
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
    views = HeldView.values;
    for (final next in [HeldView.line, HeldView.full, HeldView.compact]) {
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

  // Its state as its row in the panel says it, in every view: with no stages
  // the plate would say nothing of the run (task 613).
  group('the state of a routine on its plate (task 613)', () {
    const going = {'phase': 'agent', 'run': 'mail-1'};

    /// The words of the pills on the board.
    List<String> pills(WidgetTester tester) => [
      for (final pill in tester.widgetList<TrackerPill>(
        find.byType(TrackerPill),
      ))
        pill.words,
    ];

    setUp(() {
      view = HeldView.full;
      views = HeldView.values;
    });

    for (final (name, run, asks, said) in [
      ('going', going, false, 'RUNNING'),
      ('its session asking the owner', going, true, 'WAITING FOR YOU'),
      (
        'standing',
        {
          ...going,
          'paused': {
            'by': ['owner'],
            'since': '2026-12-26T06:00:00Z',
          },
        },
        false,
        'RUN PAUSED',
      ),
    ]) {
      testWidgets('$name, it says $said in each view', (tester) async {
        final semantics = tester.ensureSemantics();
        await show(
          tester,
          items: {a: []},
          routine: 'mail',
          run: run,
          asks: asks,
        );
        for (final _ in HeldView.values) {
          expect(pills(tester), [said], reason: '$view');
          expect(
            find.bySemanticsLabel(RegExp(said, caseSensitive: false)),
            findsOneWidget,
            reason: '$view',
          );
          await tester.tap(find.text('turn'));
          await tester.pumpAndSettle();
        }
        semantics.dispose();
      });
    }

    testWidgets('one that waits for its time, or that no snapshot names, '
        'says nothing', (tester) async {
      for (final run in [const <String, Object?>{}, null]) {
        await show(tester, items: {a: []}, routine: 'mail', run: run);
        for (final _ in HeldView.values) {
          expect(pills(tester), isEmpty, reason: '$view');
          expect(key('held-0-line-state'), findsNothing);
          await tester.tap(find.text('turn'));
          await tester.pumpAndSettle();
        }
      }
    });

    testWidgets('in full and compact a long key is cut before the state in '
        'a narrow window, whole over the pointer, a short one is not', (
      tester,
    ) async {
      final long = 'r${'outine' * 6}';
      for (final routine in ['mail', long]) {
        await show(
          tester,
          items: {a: []},
          routine: routine,
          run: going,
          width: 320,
        );
        for (final _ in const [HeldView.full, HeldView.compact]) {
          final number = find.text('@$routine');
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: number, matching: find.byType(RichText)),
          );
          expect(paragraph.didExceedMaxLines, routine == long);
          expect(
            tester.getRect(number).right,
            lessThan(tester.getRect(find.text('RUNNING')).left),
            reason: '$view',
          );
          expect(
            find.byTooltip('@$long'),
            routine == long ? findsOneWidget : findsNothing,
          );
          expect(tester.takeException(), isNull, reason: '$view');
          await tester.tap(find.text('turn'));
          await tester.pumpAndSettle();
        }
        // Back over the line to the full view.
        view = HeldView.full;
      }
    });

    testWidgets('in a line it stands flush with the key, and in a narrow '
        'window the key is cut, not the state', (tester) async {
      view = HeldView.line;
      final long = 'r${'outine' * 6}';
      for (final (routine, width) in [('mail', 900.0), (long, 260.0)]) {
        await show(
          tester,
          items: {a: []},
          routine: routine,
          run: going,
          width: width,
        );
        final plate = tester.getRect(key('held-0-line'));
        final state = tester.getRect(key('held-0-line-state'));
        expect(state.right, plate.right, reason: routine);
        expect(state.top, plate.top, reason: routine);
        expect(state.bottom, plate.bottom, reason: routine);
        expect(
          tester.getRect(find.text('@$routine')).right,
          lessThanOrEqualTo(state.left),
        );
        expect(plate.right, lessThanOrEqualTo(width));
        bool cut(Finder text) => tester
            .renderObject<RenderParagraph>(
              find.descendant(of: text, matching: find.byType(RichText)),
            )
            .didExceedMaxLines;
        expect(cut(find.text('@$routine')), routine == long);
        expect(cut(find.text('RUNNING')), isFalse);
        expect(tester.takeException(), isNull);
      }
    });
  });

  // «в Беседе нужно вернуть режим "В строку"» (the owner, 2026-12-29).
  group('in a line (task 608)', () {
    setUp(() {
      view = HeldView.line;
      views = HeldView.values;
    });

    Rect plate(WidgetTester tester, int number) =>
        tester.getRect(key('held-$number-line'));

    testWidgets('tasks beside each other share a line, an epic breaks it, '
        "each group of an epic's has its own", (tester) async {
      groupsFolded = false;
      await show(
        tester,
        items: {
          a: [
            item(1),
            item(2),
            item(3, isEpic: true),
            item(4, epic: 3),
            item(5, epic: 3),
            item(6),
            item(7),
          ],
        },
        archive: {
          a: [
            row(20, ago: const Duration(hours: 3), epic: 3),
            row(21, ago: const Duration(hours: 2), epic: 3),
            row(22, ago: const Duration(hours: 2)),
            row(23, ago: const Duration(hours: 1), kind: 'epic'),
          ],
        },
      );
      final section = tester.getRect(key('held-3-section'));
      for (final (left, right) in [
        (1, 2),
        (4, 5),
        (20, 21),
        (6, 7),
        (22, 23),
      ]) {
        final first = plate(tester, left);
        final second = plate(tester, right);
        expect(second.top, first.top, reason: '#$left and #$right');
        expect(
          second.left - first.right,
          HeldMeasures.gap,
          reason: '#$left and #$right',
        );
      }
      expect(plate(tester, 1).bottom, lessThan(section.top));
      for (final number in [4, 5, 20, 21]) {
        expect(
          section.contains(plate(tester, number).center),
          isTrue,
          reason: '#$number',
        );
      }
      expect(plate(tester, 20).top, greaterThan(plate(tester, 4).bottom));
      expect(plate(tester, 6).top, greaterThan(section.bottom));
      expect(plate(tester, 22).top, greaterThan(plate(tester, 6).bottom));
      expect(find.byType(HeldTaskPlate), findsNothing);
      expect(tester.takeException(), isNull);
    });

    // «плашки выполненных сделай такими же как остальные» (2026-12-29).
    testWidgets('what is done is a plate as the others, its state in the '
        "stage's place, an epic closed too", (tester) async {
      await show(
        tester,
        items: {
          a: [item(3)],
        },
        archive: {
          a: [
            row(22, ago: const Duration(hours: 2)),
            row(23, ago: const Duration(hours: 1), kind: 'epic'),
          ],
        },
      );
      expect(find.byType(HeldClosedChip), findsNothing);
      expect(find.byType(HeldItemSection), findsNothing);
      for (final (number, state) in [(22, 'DONE'), (23, 'CLOSED')]) {
        expect(
          find.descendant(
            of: key('held-$number-line'),
            matching: find.text(state),
          ),
          findsOne,
          reason: '#$number',
        );
        expect(plate(tester, number).height, plate(tester, 3).height);
        await tester.tap(key('held-$number-number'));
      }
      expect(opened, ['a#22', 'a#23']);
    });

    // «коротким плашкам нужны important поля» (2026-12-29).
    testWidgets('important fields stand after the number, a number in them '
        'opens its page, the rest of the plate its item', (tester) async {
      await show(
        tester,
        items: {
          a: [
            item(2, fields: {'tickets': 'TT-2, TT-22 later', 'note': 'quiet'}),
            item(4, fields: {'note': 'quiet'}),
          ],
        },
        archive: {
          a: [
            row(5, ago: const Duration(hours: 1), fields: {'tickets': 'TT-5'}),
          ],
        },
      );
      String said(int number) => tester
          .widget<Text>(key('held-$number-line-fields'))
          .textSpan!
          .toPlainText();
      expect(said(2), 'TT-2, TT-22 later');
      expect(said(5), 'TT-5');
      expect(key('held-4-line-fields'), findsNothing);
      expect(
        tester.getRect(key('held-2-line-fields')).left,
        greaterThan(tester.getRect(key('held-2-number')).right),
      );
      for (final ticket in ['TT-2,', 'TT-22', 'TT-5']) {
        await tester.tapOnText(find.textRange.ofSubstring(ticket));
        await tester.pump();
      }
      expect(
        [for (final page in pages) page.pathSegments.last],
        ['TT-2', 'TT-22', 'TT-5'],
      );
      expect(opened, isEmpty);
      await tester.tapOnText(find.textRange.ofSubstring('later'));
      await tester.tap(key('held-4-number'));
      expect(opened, ['a#2', 'a#4']);
      expect(pages, hasLength(3));
    });

    /// Whether the words under [key] are cut with an ellipsis.
    bool cut(WidgetTester tester, Finder of) => tester
        .renderObject<RenderParagraph>(
          find
              .descendant(
                of: of,
                matching: find.byType(RichText),
                matchRoot: true,
              )
              .first,
        )
        .didExceedMaxLines;

    // The review of the task, finding 1: the fields and the stage had half
    // the line each, however little the other took.
    testWidgets('neither the fields nor the stage is cut while the two fit', (
      tester,
    ) async {
      for (final (stage, tickets) in [
        ('Build', 'TT-1234 TT-1235 later'),
        ('Build as they decided', 'TT-1'),
      ]) {
        buildName = stage;
        await tester.pumpWidget(const SizedBox.shrink());
        await show(
          tester,
          items: {
            a: [
              item(2, fields: {'tickets': tickets}),
            ],
          },
          width: 480,
        );
        expect(cut(tester, key('held-2-line-fields')), isFalse, reason: stage);
        expect(cut(tester, key('held-2-line-stage')), isFalse, reason: stage);
        // Longer than half the line, the one or the other.
        final longer = tester
            .getSize(
              key(
                stage == 'Build' ? 'held-2-line-fields' : 'held-2-line-stage',
              ),
            )
            .width;
        expect(longer, greaterThan(236), reason: stage);
        expect(plate(tester, 2).width, lessThan(472), reason: stage);
      }
    });

    testWidgets('in a narrow window the fields are cut, the number and the '
        'stage whole', (tester) async {
      await show(
        tester,
        items: {
          a: [
            item(2, fields: {'tickets': 'TT-2 ${'long ' * 20}'}),
          ],
        },
        width: 260,
      );
      expect(cut(tester, key('held-2-line-fields')), isTrue);
      expect(cut(tester, key('held-2-number')), isFalse);
      final stage = tester.getRect(key('held-2-line-stage'));
      expect(stage.right, plate(tester, 2).right);
      expect(
        tester.getRect(key('held-2-line-fields')).right,
        lessThanOrEqualTo(stage.left),
      );
      expect(plate(tester, 2).right, lessThanOrEqualTo(260));
      expect(tester.takeException(), isNull);
    });

    testWidgets("a routine's long key is cut with an ellipsis in a narrow "
        'window', (tester) async {
      final long = 'r${'outine' * 6}';
      await show(tester, items: {a: []}, routine: long, width: 260);
      final text = find.text('@$long');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isTrue);
      expect(paragraph.overflow, TextOverflow.ellipsis);
      expect(tester.getRect(text).right, lessThan(260));
      expect(tester.takeException(), isNull);
      await tester.tap(text);
      expect(opened, ['a@$long']);
    });
  });

  // Task 659: a release its session leads, not begun yet, stands here alone:
  // the page «In progress» has those that wait at a gate.
  testWidgets('a release at none of its stages yet has their cells in the '
      'compact view, and no name', (tester) async {
    view = HeldView.compact;
    await show(
      tester,
      items: {
        a: [item(3, isRelease: true)],
      },
      releaseStages: true,
    );
    for (final stage in ['design', 'build']) {
      final cell = tester.widget<Container>(key('held-3-cell-$stage'));
      expect((cell.decoration! as BoxDecoration).color, isNull, reason: stage);
    }
    expect(key('held-3-cell-now'), findsNothing);
  });

  // Task 659: the stages of a release stand on its band as cells, and one
  // whose project has no stages for releases has the band without them.
  testWidgets('a release of no stages has its title and its state in the '
      'middle of its band, in each view', (tester) async {
    for (final each in views) {
      view = each;
      await show(
        tester,
        items: {
          a: [item(3, isRelease: true)],
        },
      );
      final band = tester.getRect(key('held-3-band'));
      expect(key('held-3-cells'), findsNothing, reason: each.name);
      expect(key('held-3-now'), findsNothing, reason: each.name);
      for (final part in ['held-3', 'held-3-state']) {
        expect(
          tester.getRect(key(part)).center.dy,
          moreOrLessEquals(band.center.dy, epsilon: 1),
          reason: '${each.name} $part',
        );
      }
    }
  });
}
