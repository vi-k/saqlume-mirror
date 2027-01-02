import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/blocks/tracker_working_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_filter.dart' show TrackerShelf;
import 'package:saqlume/tracker/tracker_filter_menu.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show
        TrackerAddTask,
        TrackerDatePeriod,
        TrackerNumber,
        TrackerTypeKey,
        trackerNewTabOf,
        trackerTabPath;
import 'package:saqlume/tracker/tracker_rows.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/found_words.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_workflow_fixture.dart';
import '../support/window_consoles.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

/// «Блок „В работе“» of
/// `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`.
void main() {
  late Directory root;
  late String project;
  late ShownProject shownProject;
  late WindowController window;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    root = Directory.systemTemp.createTempSync('tracker_working_block_test');
    project = root.resolveSymbolicLinksSync();
    Directory('$project/.git').createSync();
    shownProject = ShownProject();
    addTearDown(shownProject.dispose);
    window = WindowController(memory: ListMemory());
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  void blockTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      await body(tester);
    }, variant: _macOS);
  }

  Map<String, Object?> task(
    int number,
    String title, {
    String status = 'open',
    int? epic,
    Map<String, Object?> more = const {},
  }) => {
    'number': number,
    'folder': epic == null ? '$number' : '$epic/$number',
    'is_epic': false,
    'epic': epic,
    'title': title,
    'status': status,
    'order': number * 1024,
    'created': '2026-11-19 10:00',
    'closed': null,
    'entries': 0,
    'images': 0,
    'header_broken': false,
    'duplicate': false,
    'type': 'feature',
    ...more,
  };

  Map<String, Object?> epic(
    int number,
    String title, {
    String? atGate,
    String? session,
  }) => {
    ...task(number, title),
    'is_epic': true,
    'status': null,
    'type': null,
    'at_gate': ?atGate,
    'session': ?session,
  };

  /// A tracker book over a helper that lists [items] for the project,
  /// connected unless told otherwise.
  Future<TrackerBook> trackerOf(
    WidgetTester tester,
    List<Map<String, Object?>> items, {
    bool connect = true,
    Map<String, Object?>? workflow,
    FakeHelper? by,
  }) async {
    final helper = by ?? FakeHelper();
    final list = {
      'project': project,
      'exists': true,
      'revision': 1,
      'items': items,
      'aliases': <String, Object?>{},
      'notes': null,
      'workflow': ?workflow,
    };
    helper
      ..reply('tracker_list', list)
      ..reply('tracker_change', list);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final tracker = TrackerBook(controller);
    addTearDown(tracker.dispose);
    if (connect) {
      await tester.runAsync(() async {
        await controller.start();
        await pumpEventQueue();
      });
    }
    return tracker;
  }

  Future<void> pumpBlock(
    WidgetTester tester, {
    TrackerBook? tracker,
    ConsoleLinks? links,
    void Function(String? id)? onHover,
    ValueNotifier<bool>? fold,
  }) async {
    // The buttons the last row handed the panel's card, drawn under the
    // block as the card would draw them.
    final actions = ValueNotifier<RowCardActions?>(null);
    addTearDown(actions.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: ListView(
                shrinkWrap: true,
                children: [
                  switch (TrackerWorkingBlock(
                    shown: shownProject,
                    window: window,
                    links: links,
                    tracker: tracker,
                    onHover: onHover == null
                        ? null
                        : (id, row, card, handed) {
                            onHover(id);
                            actions.value = handed;
                          },
                  )) {
                    final block when fold == null => block,
                    final block => ValueListenableBuilder(
                      valueListenable: fold,
                      builder: (context, folded, _) => BlockFold(
                        folded: folded,
                        onFold: ({required folded}) => fold.value = folded,
                        child: block,
                      ),
                    ),
                  },
                  ValueListenableBuilder(
                    valueListenable: actions,
                    builder: (context, handed, _) =>
                        Row(children: [...?handed?.build(context)]),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The block over [items], the project shown and its tracker made.
  Future<TrackerBook> shown(
    WidgetTester tester,
    List<Map<String, Object?>> items, {
    ConsoleLinks? links,
    void Function(String? id)? onHover,
    Map<String, Object?>? workflow,
    FakeHelper? by,
    ValueNotifier<bool>? fold,
  }) async {
    Directory('$project/.saqlume/tracker').createSync(recursive: true);
    final tracker = await trackerOf(tester, items, workflow: workflow, by: by);
    shownProject.show(project);
    await pumpBlock(
      tester,
      tracker: tracker,
      links: links,
      onHover: onHover,
      fold: fold,
    );
    return tracker;
  }

  CompactBlock head(WidgetTester tester) =>
      tester.widget<CompactBlock>(find.byType(CompactBlock));

  Finder key(String name) => find.byKey(ValueKey(name));

  blockTest('the head says how many wait', (tester) async {
    await shown(tester, [
      task(1, 'Open one'),
      task(2, 'Working', status: 'working'),
      task(3, 'On review', status: 'review'),
      task(4, 'Returned', status: 'returned'),
    ]);
    expect(head(tester).title, words.trackerWorkingBlock(3));
    expect(head(tester).titleEnd, words.trackerWorkingWaiting(1));
    expect(key('tracker-row-1'), findsNothing, reason: 'open, not at work');
    expect(key('tracker-row-2'), findsOneWidget);
    expect(key('tracker-row-3'), findsOneWidget);
    expect(key('tracker-row-4'), findsOneWidget);
    // Those waiting first.
    expect(
      tester.getTopLeft(key('tracker-row-3')).dy,
      lessThan(tester.getTopLeft(key('tracker-row-2')).dy),
    );
  });

  // Task 513: its tooltip says what the next press does, and nothing said
  // whether it is on.
  blockTest('the toggle tells VoiceOver whether it is on', (tester) async {
    final semantics = tester.ensureSemantics();
    await shown(tester, [task(2, 'Working', status: 'working')]);
    Matcher says({required bool on}) => isSemantics(
      label: words.trackerWorkingShowWaiting,
      tooltip: '',
      // A button that is on is read by macOS as a button alone.
      isButton: false,
      hasTapAction: true,
      hasToggledState: true,
      isToggled: on,
    );
    final toggle = find.semantics.byLabel(words.trackerWorkingShowWaiting);
    expect(toggle.evaluate().single, says(on: false));
    tester.semantics.tap(toggle);
    await tester.pumpAndSettle();
    expect(window.layout.trackerWaitingOnly, isTrue);
    expect(toggle.evaluate().single, says(on: true));
    semantics.dispose();
  });

  blockTest('the head says no waiting while none waits', (tester) async {
    await shown(tester, [task(2, 'Working', status: 'working')]);
    expect(head(tester).title, words.trackerWorkingBlock(1));
    expect(head(tester).titleEnd, isNull);
  });

  blockTest('the toggle keeps those waiting for the owner, for the window', (
    tester,
  ) async {
    await shown(tester, [
      task(2, 'Working', status: 'working'),
      task(3, 'On review', status: 'review'),
      epic(8, 'Plan me', atGate: 'plan'),
    ]);
    await tester.tap(key('tracker-working-waiting'));
    await tester.pumpAndSettle();
    expect(window.layout.trackerWaitingOnly, isTrue);
    expect(key('tracker-row-2'), findsNothing);
    expect(key('tracker-row-3'), findsOneWidget);
    expect(key('tracker-epic-head-8'), findsOneWidget);
    expect(
      key('tracker-fold-8'),
      findsOneWidget,
      reason: 'its sections fold as the Backlog\'s (task 168)',
    );
    // The head still counts all of them.
    expect(head(tester).title, words.trackerWorkingBlock(3));
    await tester.tap(key('tracker-working-waiting'));
    await tester.pumpAndSettle();
    expect(window.layout.trackerWaitingOnly, isFalse);
    expect(key('tracker-row-2'), findsOneWidget);
  });

  blockTest('a led epic stands with every task of its; one at work of an '
      'epic not led stands alone', (tester) async {
    // «эпик располагается в блоках только по своему статусу, а не по
    // статусу задач. все задачи эпика, вне зависимости от состояния, идут
    // за эпиком»; «задача работает вне эпика, она отделяется от эпика и
    // уходит в блок "В работе" отдельно без эпика» (the owner, task 168).
    await shown(tester, [
      epic(8, 'Big work', session: 'claude abc'),
      task(11, 'Part', status: 'working', epic: 8),
      task(13, 'Open part', epic: 8),
      task(14, 'Put off', status: 'deferred', epic: 8),
      task(16, 'Done part', status: 'done', epic: 8),
      epic(9, 'Idle'),
      task(15, 'Taken alone', status: 'working', epic: 9),
      task(17, 'Idle open', epic: 9),
      task(12, 'Loose', status: 'working'),
    ]);
    final section = key('tracker-epic-8');
    expect(section, findsOneWidget);
    for (final (group, row) in [('working', 11), ('pending', 13)]) {
      expect(key('tracker-row-8/$row'), findsNothing, reason: '$group, folded');
      await tester.tap(key('tracker-group-fold-$group-8'));
      await tester.pumpAndSettle();
    }
    for (final row in [
      'tracker-epic-head-8',
      'tracker-row-8/11',
      'tracker-row-8/13',
      'tracker-row-8/14',
    ]) {
      expect(
        find.descendant(of: section, matching: key(row)),
        findsOneWidget,
        reason: row,
      );
    }
    expect(key('tracker-row-8/16'), findsNothing, reason: 'closed, folded');
    final closed = key('tracker-closed-fold-8');
    expect(find.descendant(of: section, matching: closed), findsOneWidget);
    await tester.tap(closed);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: section, matching: key('tracker-row-8/16')),
      findsOneWidget,
    );
    // Kept by In progress's own key: each block keeps its own folds of an
    // epic's groups (the requirements of task 245).
    expect(window.layout.trackerGroupsShown['$project@working'], {8});
    expect(window.layout.trackerGroupsShown[project], isNull);

    expect(key('tracker-epic-9'), findsNothing, reason: 'the Backlog\'s');
    expect(key('tracker-row-9/17'), findsNothing);
    expect(key('tracker-row-9/15'), findsOneWidget, reason: 'apart');
    expect(key('tracker-row-12'), findsOneWidget);
    for (final row in ['tracker-row-12', 'tracker-row-9/15']) {
      expect(
        find.descendant(of: section, matching: key(row)),
        findsNothing,
        reason: row,
      );
    }
    expect(head(tester).title, words.trackerWorkingBlock(6));

    // It folds as the Backlog does, with the Backlog's fold.
    await tester.tap(key('tracker-fold-8'));
    await tester.pumpAndSettle();
    expect(key('tracker-row-8/11'), findsNothing);
    expect(key('tracker-closed-fold-8'), findsNothing);
    expect(window.layout.trackerFolded[project], {8});
  });

  blockTest('a row\'s card and press work as in the tracker block', (
    tester,
  ) async {
    final tabs = <String>[];
    final links =
        ConsoleLinks(
            opener: NoLinkOpener(),
            home: Directory.systemTemp.path,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..tab = (path, {line, at, from}) {
            tabs.add(path);
            return true;
          }
          // A row pressed: as a press on an item, the holding session's
          // Conversation first (task 238); its link `#N` shows its tab at once.
          ..pressItem = ((project, number, {by}) =>
              tabs.add(trackerTabPath(project, number)))
          ..trackerItem = (project, number) =>
              tabs.add('link ${trackerTabPath(project, number)}');
    final hovered = <String?>[];
    await shown(
      tester,
      [task(2, 'Working', status: 'working')],
      links: links,
      onHover: hovered.add,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(key('tracker-row-2')));
    await tester.pumpAndSettle();
    expect(hovered.last, TrackerRows.rowId('2', TrackerRowsView.working));

    await tester.tap(key('tracker-words-2'));
    await tester.pumpAndSettle();
    expect(tabs, [trackerTabPath(project, TrackerNumber(2))]);
  });

  blockTest('the card of an epic at work adds a task to it', (tester) async {
    // A led epic stands here alone, not in the Backlog (task 168): its «+»
    // must not go with the Backlog's heading (review of 2026-12-06).
    final tabs = <String>[];
    final links =
        ConsoleLinks(
            opener: NoLinkOpener(),
            home: Directory.systemTemp.path,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..tab = (path, {line, at, from}) {
            tabs.add(path);
            return true;
          };
    final tracker = await shown(
      tester,
      [
        epic(8, 'Big work', session: 'claude abc'),
        task(11, 'Part', status: 'working', epic: 8),
      ],
      links: links,
      onHover: (_) {},
    );
    tracker.setTags(project, {'ui'});
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(key('tracker-epic-head-8')));
    await tester.pumpAndSettle();

    await tester.tap(key('tracker-epic-add-8'));
    await tester.pumpAndSettle();
    final opened = trackerNewTabOf(tabs.single);
    expect(opened?.project, project);
    expect(opened?.epic, 8);
    expect(tracker.tags(project), {
      'ui',
    }, reason: 'the new task stays here, the Backlog\'s filter its own');
  });

  blockTest('a led epic with no task stands here, uncounted', (tester) async {
    // The epic's lead takes it before it has a task (task 168's review):
    // its place is here, though the heading counts tasks and gates only.
    await shown(tester, [epic(8, 'Big work', session: 'claude abc')]);
    expect(key('tracker-epic-head-8'), findsOneWidget);
    expect(find.text(words.trackerWorkingNone), findsNothing);
    expect(head(tester).title, words.trackerWorkingBlock(0));
    await tester.tap(key('tracker-working-waiting'));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerWorkingNoneWaiting), findsOneWidget);
  });

  blockTest('an epic asking the owner stands here with no lead', (
    tester,
  ) async {
    // The heading said «1 waiting», and the block «Nobody waits for you»
    // (task 454).
    await shown(tester, [
      {
        ...epic(8, 'Big work'),
        'offers': [
          {'number': 1, 'state': 'ask'},
        ],
      },
    ]);
    expect(head(tester).titleEnd, words.trackerWorkingWaiting(1));
    expect(key('tracker-epic-head-8'), findsOneWidget);
    await tester.tap(key('tracker-working-waiting'));
    await tester.pumpAndSettle();
    expect(key('tracker-epic-head-8'), findsOneWidget);
    expect(key('tracker-epic-offers-pill-8'), findsOneWidget);
    expect(find.text(words.trackerWorkingNoneWaiting), findsNothing);
  });

  blockTest('an empty block says nothing is in progress', (tester) async {
    await shown(tester, [task(1, 'Open one')]);
    expect(find.text(words.trackerWorkingNone), findsOneWidget);
    await tester.tap(key('tracker-working-waiting'));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerWorkingNoneWaiting), findsOneWidget);
  });

  blockTest('without a session, a helper or a tracker the block says so as '
      'the tracker block does', (tester) async {
    final tracker = await trackerOf(tester, const []);
    await pumpBlock(tester, tracker: tracker);
    expect(find.text(words.blockNoConsole), findsOneWidget);

    shownProject.show(project);
    await tester.pumpAndSettle();
    expect(find.text(words.trackerWorkingNoTracker), findsOneWidget);

    Directory('$project/.saqlume/tracker').createSync(recursive: true);
    await pumpBlock(tester);
    expect(find.text(words.trackerNeedsHelper), findsOneWidget);
  });

  // The order and the funnel by a date field (task 448).
  group('by a date field', () {
    Map<String, Object?> workflow({bool one = false}) => {
      'origin': 'project',
      'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
      'types': [
        trackerTypeJson(
          'post',
          name: 'Post',
          fields: [
            trackerFieldJson('day', 'date', name: 'Day out'),
            if (!one)
              trackerFieldJson('linkedin-day', 'date', name: 'LinkedIn'),
          ],
        ),
        trackerTypeJson('feature', name: 'Feature'),
      ],
      'default_type': 'feature',
    };
    Map<String, Object?> post(
      int number,
      String title, {
      String status = 'working',
      int? epic,
      String? day,
    }) => task(
      number,
      title,
      status: status,
      epic: epic,
      more: {
        'type': 'post',
        'fields': {'day': ?day},
      },
    );
    // Far days and gone ones: the machine's own day is the block's.
    List<Map<String, Object?>> posts() => [
      post(2, 'Undated waits', status: 'review'),
      post(3, 'Late waits', status: 'review', day: '2099-01-02'),
      post(4, 'Soon', day: '2099-01-01'),
      post(5, 'Gone', day: '2020-01-01'),
      task(6, 'Open', more: {'type': 'post'}),
    ];

    Future<void> press(WidgetTester tester, String name) async {
      await tester.tap(key(name));
      await tester.pumpAndSettle();
    }

    List<int> rows(WidgetTester tester, List<int> numbers) =>
        [
          for (final number in numbers)
            if (key('tracker-row-$number').evaluate().isNotEmpty) number,
        ]..sort(
          (a, b) => tester
              .getTopLeft(key('tracker-row-$a'))
              .dy
              .compareTo(tester.getTopLeft(key('tracker-row-$b')).dy),
        );
    const all = [2, 3, 4, 5];
    Finder within(String name, Finder what) =>
        find.descendant(of: key(name), matching: what);

    blockTest('no date field, no order and no funnel', (tester) async {
      await shown(tester, [
        task(2, 'Working', status: 'working'),
        post(6, 'Open', status: 'open'),
      ], workflow: workflow());
      expect(key('tracker-row-2'), findsOneWidget);
      expect(find.byType(TrackerRowOrderButton), findsNothing);
      expect(find.byType(TrackerFilterMenu), findsNothing);
      expect(key('tracker-working-waiting'), findsOneWidget);
    });

    blockTest('the order stands all together by the day, the choice its own', (
      tester,
    ) async {
      window.setTrackerRowOrder(project, 'linkedin-day');
      await shown(tester, posts(), workflow: workflow());
      expect(rows(tester, all), [2, 3, 4, 5], reason: 'those waiting first');
      double at(String name) => tester.getCenter(key(name)).dx;
      expect(
        at('tracker-row-order@working'),
        lessThan(at('tracker-filter@working')),
      );
      expect(
        at('tracker-filter@working'),
        lessThan(at('tracker-working-waiting')),
        reason: 'the person keeps its place',
      );

      await press(tester, 'tracker-row-order@working');
      expect(
        within('tracker-row-order-day-day', find.text('Day out')),
        findsOneWidget,
      );
      await press(tester, 'tracker-row-order-day-day');
      expect(rows(tester, all), [4, 3, 5, 2]);
      expect(window.layout.trackerRowOrder, {
        project: 'linkedin-day',
        '$project@working': 'day',
      }, reason: "the Backlog's stays");

      await press(tester, 'tracker-working-waiting');
      expect(rows(tester, all), [3, 2]);
      await press(tester, 'tracker-working-waiting');
      await press(tester, 'tracker-row-order@working');
      await press(tester, 'tracker-row-order-number');
      expect(rows(tester, all), [2, 3, 4, 5]);
    });

    blockTest('the order in use is told to VoiceOver', (tester) async {
      final semantics = tester.ensureSemantics();
      await shown(tester, posts(), workflow: workflow(one: true));
      window.setTrackerRowOrder('$project@working', 'day');
      await tester.pumpAndSettle();
      await press(tester, 'tracker-row-order@working');
      for (final (item, on) in [
        ('tracker-row-order-number', false),
        ('tracker-row-order-day-day', true),
      ]) {
        expect(
          tester.getSemantics(key(item)),
          isSemantics(
            hasCheckedState: true,
            isChecked: on,
            isInMutuallyExclusiveGroup: true,
            hasTapAction: true,
          ),
          reason: item,
        );
      }
      semantics.dispose();
    });

    blockTest('the funnel hides by the days alone, says how many, and its '
        'cross leaves the order and the person', (tester) async {
      await shown(tester, posts(), workflow: workflow(one: true));
      window.setTrackerRowOrder('$project@working', 'day');
      await tester.pumpAndSettle();
      expect(find.byTooltip(words.trackerFilterTip), findsOneWidget);
      expect(key('tracker-filter-reset@working'), findsNothing);

      await press(tester, 'tracker-filter@working');
      expect(
        find.byKey(const ValueKey('tracker-filter-type-post')),
        findsNothing,
        reason: 'the periods alone',
      );
      expect(find.byType(SubmenuButton), findsNothing);
      String count(TrackerDatePeriod period) => tester
          .widget<Text>(key('tracker-filter-period-day-${period.name}-count'))
          .data!;
      expect(
        [for (final period in TrackerDatePeriod.values) count(period)],
        ['1', '0', '0', '2', '1'],
        reason: 'the open one is not of the block',
      );
      await press(tester, 'tracker-filter-period-day-none');
      await press(tester, 'tracker-filter-period-day-before');
      expect(rows(tester, all), [4, 3], reason: 'one waiting is hidden too');
      expect(window.layout.trackerHiddenPeriods, {
        '$project@working': {
          'day': {TrackerDatePeriod.before, TrackerDatePeriod.none},
        },
      });
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(within('tracker-filter@working', find.text('2')), findsOneWidget);
      expect(
        find.byTooltip(
          '${words.trackerFilterTip} ${words.trackerBlockHidden(2)}',
        ),
        findsOneWidget,
      );
      // The heading counts them all, hidden or not.
      expect(head(tester).title, words.trackerWorkingBlock(4));
      expect(head(tester).titleEnd, words.trackerWorkingWaiting(2));

      await press(tester, 'tracker-working-waiting');
      expect(rows(tester, all), [3]);
      expect(
        within('tracker-filter@working', find.text('2')),
        findsOneWidget,
        reason: 'the funnel counts its own, not what the person hides',
      );
      await press(tester, 'tracker-filter-reset@working');
      expect(window.layout.trackerHiddenPeriods, isEmpty);
      expect(window.layout.trackerRowOrder, {'$project@working': 'day'});
      expect(window.layout.trackerWaitingOnly, isTrue);
      expect(rows(tester, all), [3, 2]);
      expect(key('tracker-filter-reset@working'), findsNothing);
      expect(within('tracker-filter@working', find.byType(Text)), findsNothing);
    });

    blockTest('a choice outlives the tasks it was made for, by its name', (
      tester,
    ) async {
      const later = TrackerDatePeriod.later;
      window
        ..setTrackerRowOrder('$project@working', 'day')
        ..setTrackerPeriodHidden('$project@working', 'day', later, hidden: true)
        ..setTrackerPeriodHidden(
          '$project@working',
          'gone',
          later,
          hidden: true,
        );
      await shown(tester, [
        task(2, 'Working', status: 'working'),
      ], workflow: workflow());
      await press(tester, 'tracker-row-order@working');
      expect(
        within('tracker-row-order-day-day', find.text('Day out')),
        findsOneWidget,
      );
      await press(tester, 'tracker-row-order-number');
      expect(find.byType(TrackerRowOrderButton), findsNothing);

      await press(tester, 'tracker-filter@working');
      expect(
        within('tracker-filter-periods-day', find.text('Day out')),
        findsOneWidget,
      );
      expect(
        within('tracker-filter-periods-gone', find.text('gone')),
        findsOneWidget,
        reason: 'a key no type has: by the key',
      );
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      await press(tester, 'tracker-filter-reset@working');
      expect(find.byType(TrackerFilterMenu), findsNothing);
    });

    blockTest('every row hidden says the filter hides them', (tester) async {
      await shown(tester, [
        post(5, 'Gone', day: '2020-01-01'),
      ], workflow: workflow());
      void hide(TrackerDatePeriod period) => window.setTrackerPeriodHidden(
        '$project@working',
        'day',
        period,
        hidden: true,
      );
      hide(TrackerDatePeriod.before);
      await tester.pumpAndSettle();
      expect(find.text(words.trackerAllHidden), findsOneWidget);
      // None waits, the funnel or not.
      await press(tester, 'tracker-working-waiting');
      expect(find.text(words.trackerWorkingNoneWaiting), findsOneWidget);
      expect(find.text(words.trackerAllHidden), findsNothing);
    });

    blockTest('a new task the funnel hides is said, and Show brings it under '
        'the person too', (tester) async {
      final helper = FakeHelper();
      final items = [
        epic(8, 'Big work', session: 'claude abc'),
        post(11, 'Part', status: 'review', epic: 8, day: '2099-01-01'),
      ];
      final tracker = await shown(
        tester,
        items,
        workflow: workflow(),
        by: helper,
      );
      window
        ..setTrackerWaitingOnly(true)
        ..setTrackerPeriodHidden(
          '$project@working',
          'day',
          TrackerDatePeriod.none,
          hidden: true,
        );
      await tester.pumpAndSettle();
      helper.reply('tracker_change', {
        'project': project,
        'exists': true,
        'revision': 2,
        'items': [...items, post(12, 'Fresh', status: 'open', epic: 8)],
        'aliases': <String, Object?>{},
        'notes': null,
        'workflow': workflow(),
        'made': 12,
      });
      await tester.runAsync(
        () => tracker.add(
          project,
          TrackerAddTask(
            title: 'Fresh',
            type: TrackerTypeKey.fromWire('post'),
            epic: 8,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(words.trackerNewHidden(12)), findsOneWidget);
      expect(key('tracker-row-8/12'), findsNothing);

      await press(tester, 'tracker-new-show@working');
      expect(key('tracker-new-hidden@working'), findsNothing);
      expect(key('tracker-row-8/12'), findsOneWidget);
      expect(window.layout.trackerWaitingOnly, isFalse);
      expect(window.layout.trackerHiddenPeriods, isEmpty);
    });

    blockTest('the funnel says its own while words are typed, and its cross '
        'empties both', (tester) async {
      final tracker = await shown(tester, posts(), workflow: workflow());
      window.setTrackerPeriodHidden(
        '$project@working',
        'day',
        TrackerDatePeriod.before,
        hidden: true,
      );
      tracker.setSearch(project, 'waits', shelf: TrackerShelf.working);
      await tester.pumpAndSettle();
      expect(rows(tester, all), [2, 3]);
      expect(within('tracker-filter@working', find.text('1')), findsOneWidget);

      window.setTrackerWaitingOnly(true);
      await press(tester, 'tracker-filter-reset@working');
      expect(window.layout.trackerHiddenPeriods, isEmpty);
      expect(tracker.search(project, shelf: TrackerShelf.working), '');
      expect(key('tracker-search@working-field'), findsNothing);
      expect(window.layout.trackerWaitingOnly, isTrue);
    });
  });

  // Task 596.
  group('the search', () {
    const magnifier = 'tracker-search@working';
    const field = 'tracker-search@working-field';
    List<Map<String, Object?>> tasks() => [
      task(2, 'Courier card', status: 'working'),
      task(3, 'Plain waits', status: 'review'),
      epic(8, 'Big work', session: 'claude abc'),
      task(11, 'Courier call', epic: 8),
      epic(9, 'Asks', atGate: 'plan'),
    ];
    Future<void> press(WidgetTester tester, String name) async {
      await tester.tap(key(name));
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String typed) async {
      await tester.enterText(key(field), typed);
      await tester.pumpAndSettle();
    }

    blockTest('keeps what the words find, a task of a folded group too, and '
        'the heading counts all', (tester) async {
      final tracker = await shown(tester, tasks());
      expect(key(field), findsNothing);
      await press(tester, magnifier);
      expect(find.text(words.trackerSearchHint), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: key(field),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(key('tracker-row-8/11'), findsNothing, reason: 'folded');

      final title = head(tester).title;
      await type(tester, 'courier');
      expect(key('tracker-row-2'), findsOneWidget);
      expect(key('tracker-row-8/11'), findsOneWidget);
      expect(key('tracker-row-3'), findsNothing);
      expect(find.textContaining('Asks'), findsNothing);
      expect(head(tester).title, title);
      expect(head(tester).titleEnd, words.trackerWorkingWaiting(2));
      expect(
        key('tracker-filter-reset@working'),
        findsNothing,
        reason: 'the line has its own cross',
      );
      expect(tracker.search(project), '', reason: 'not of the Backlog');

      await type(tester, 'nothing such');
      expect(find.text(words.trackerAllHidden), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key(field), findsNothing);
      expect(key('tracker-row-3'), findsOneWidget);

      await press(tester, magnifier);
      await type(tester, '#3');
      await press(tester, magnifier);
      expect(key(field), findsNothing);
      expect(key('tracker-row-2'), findsOneWidget);
    });

    blockTest('the magnifier of a folded block opens it, the words kept', (
      tester,
    ) async {
      final fold = ValueNotifier(false);
      addTearDown(fold.dispose);
      final tracker = await shown(tester, tasks(), fold: fold);
      tracker.setSearch(project, 'plain', shelf: TrackerShelf.working);
      fold.value = true;
      await tester.pumpAndSettle();
      expect(key(field), findsNothing);
      await press(tester, magnifier);
      expect(fold.value, isFalse);
      expect(find.widgetWithText(TextField, 'plain'), findsOneWidget);
      expect(key('tracker-row-2'), findsNothing);
    });

    blockTest('a new task the words hide is said, and Show empties them', (
      tester,
    ) async {
      final helper = FakeHelper();
      final tracker = await shown(tester, tasks(), by: helper);
      tracker.setSearch(project, 'courier', shelf: TrackerShelf.working);
      await tester.pumpAndSettle();
      helper.reply('tracker_change', {
        'project': project,
        'exists': true,
        'revision': 2,
        'items': [...tasks(), task(12, 'Fresh', epic: 8)],
        'aliases': <String, Object?>{},
        'notes': null,
        'made': 12,
      });
      await tester.runAsync(
        () => tracker.add(
          project,
          TrackerAddTask(
            title: 'Fresh',
            type: TrackerTypeKey.fromWire('feature'),
            epic: 8,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(words.trackerNewHidden(12)), findsOneWidget);
      await press(tester, 'tracker-new-show@working');
      expect(tracker.search(project, shelf: TrackerShelf.working), '');
      expect(key(field), findsNothing);
      expect(key('tracker-row-8/12'), findsOneWidget);
    });

    // Round 1 of the review of task 596: the line built again took the keys
    // from the console, and the last letter emptied closed it.
    blockTest('coming back to a project, the line waits for a press and '
        'stays while it is emptied', (tester) async {
      final other = Directory('$project/other')..createSync();
      Directory('${other.path}/.git').createSync();
      Directory('${other.path}/.saqlume/tracker').createSync(recursive: true);
      final helper = FakeHelper();
      final tracker = await shown(tester, tasks(), by: helper);
      helper.replyBy(
        'tracker_list',
        (payload) => {
          'project': payload['project'],
          'exists': true,
          'revision': 1,
          'items': tasks(),
          'aliases': <String, Object?>{},
          'notes': null,
        },
      );
      Future<void> go(String? to) async {
        await tester.runAsync(() async {
          to == null ? shownProject.show(null) : shownProject.show(to);
          await pumpEventQueue();
        });
        await tester.pumpAndSettle();
      }

      bool typing() => tester
          .widget<EditableText>(
            find.descendant(
              of: key(field),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus;

      await press(tester, magnifier);
      expect(typing(), isTrue);
      await type(tester, 'plain');
      await go(other.path);
      expect(key(field), findsNothing);
      await go(project);
      expect(find.widgetWithText(TextField, 'plain'), findsOneWidget);
      expect(typing(), isFalse, reason: 'after another project');
      await go(null);
      await go(project);
      expect(typing(), isFalse, reason: 'after no project');

      await go(other.path);
      await press(tester, magnifier);
      expect(typing(), isTrue);
      await go(project);
      await type(tester, 'p');
      await type(tester, '');
      expect(key(field), findsOneWidget);
      expect(tracker.search(project, shelf: TrackerShelf.working), '');
      expect(key('tracker-row-2'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key(field), findsNothing);
    });

    blockTest('words found before the block was built stay in a line the last '
        'letter does not close', (tester) async {
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      final tracker = await trackerOf(tester, tasks());
      tracker.setSearch(project, 'p', shelf: TrackerShelf.working);
      shownProject.show(project);
      await pumpBlock(tester, tracker: tracker);
      await type(tester, '');
      expect(key(field), findsOneWidget);
    });

    blockTest('a release with no title is found by the name its row says', (
      tester,
    ) async {
      final tracker = await shown(tester, [
        ...tasks(),
        {
          ...task(5, 'release'),
          'folder': '5-release',
          'is_release': true,
          'status': null,
          'type': null,
          'at_gate': 'acceptance',
        },
      ]);
      final name = words.trackerReleaseUntitled(5);
      Future<void> search(String typed) async {
        tracker.setSearch(project, typed, shelf: TrackerShelf.working);
        await tester.pumpAndSettle();
      }

      final row = key('tracker-release-head-5-release');
      expect(row, findsOneWidget);
      await search(name.toLowerCase());
      expect(row, findsOneWidget);
      expect(foundWords(tester).join(' '), name);
      await search('courier');
      expect(row, findsNothing);
    });
  });
}
