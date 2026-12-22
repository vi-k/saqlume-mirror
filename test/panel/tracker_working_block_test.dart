import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/tracker_working_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show TrackerNumber, trackerNewTabOf, trackerTabPath;
import 'package:saqlume/tracker/tracker_rows.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/todo_io.dart';
import '../support/window_consoles.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

/// «Блок „В работе“» of
/// `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`.
void main() {
  late Directory root;
  late String project;
  late TodoBook book;
  late WindowController window;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    root = Directory.systemTemp.createTempSync('tracker_working_block_test');
    project = root.resolveSymbolicLinksSync();
    Directory('$project/.git').createSync();
    book = TodoBook(settle: const Duration(hours: 1), finder: findTodoAtOnce);
    window = WindowController(memory: ListMemory());
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  void blockTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      await closingTodoBook(tester, () => book, () => body(tester));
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
  }) async {
    final helper = FakeHelper();
    final list = {
      'project': project,
      'exists': true,
      'revision': 1,
      'items': items,
      'aliases': <String, Object?>{},
      'notes': null,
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
                  TrackerWorkingBlock(
                    book: book,
                    window: window,
                    links: links,
                    tracker: tracker,
                    onHover: onHover == null
                        ? null
                        : (id, row, card, handed) {
                            onHover(id);
                            actions.value = handed;
                          },
                  ),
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
  }) async {
    Directory('$project/.tracker').createSync();
    final tracker = await trackerOf(tester, items);
    book.showProject(project);
    await pumpBlock(tester, tracker: tracker, links: links, onHover: onHover);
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
    expect(window.layout.trackerClosedShown['$project@working'], {8});
    expect(window.layout.trackerClosedShown[project], isNull);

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
          ..tab = (path, {line, at}) {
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
          ..tab = (path, {line, at}) {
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
    expect(find.text(words.todoBlockNoConsole), findsOneWidget);

    book.showProject(project);
    await tester.pumpAndSettle();
    expect(find.text(words.trackerWorkingNoTracker), findsOneWidget);

    Directory('$project/.tracker').createSync();
    await pumpBlock(tester);
    expect(find.text(words.todoTrackerNeedsHelper), findsOneWidget);
  });
}
