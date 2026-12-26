import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_file_drop.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/dragged_files.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/open_files_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerRoutineColour;
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/todo_io.dart';
import '../support/window_consoles.dart';

void main() {
  late Directory root;
  late String project;
  late TodoBook book;
  late WindowController window;
  late ConsoleLinks links;

  /// What the centre says is open beside its console; null for no console.
  CentreFiles? open;
  late List<String> shownPresses;
  late List<String> closed;

  setUp(() {
    root = Directory.systemTemp.createTempSync('open_files_block_test');
    final home = root.resolveSymbolicLinksSync();
    project = '$home/saqlume';
    Directory('$project/.git').createSync(recursive: true);
    Directory('$project/lib/panel').createSync(recursive: true);
    book = TodoBook(settle: const Duration(hours: 1), finder: findTodoAtOnce);
    window = WindowController(memory: ListMemory());
    shownPresses = [];
    closed = [];
    open = null;
    links =
        ConsoleLinks(
            opener: NoLinkOpener(),
            home: home,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..openFiles = (() => open)
          ..showOpenFile = shownPresses.add
          ..closeOpenFile = closed.add;
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<void> pump(
    WidgetTester tester, {
    Widget? below,
    TrackerBook? tracker,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 300,
                  height: 400,
                  child: ListView(
                    children: [
                      OpenFilesBlock(
                        book: book,
                        window: window,
                        links: links,
                        tracker: tracker,
                      ),
                    ],
                  ),
                ),
                ?below,
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<CompactRow> rowsOf(WidgetTester tester) => tester
      .widget<CompactBlock>(find.byType(CompactBlock))
      .rows
      .whereType<CompactRow>()
      .toList();

  CompactRow rowOf(WidgetTester tester, String path) =>
      rowsOf(tester)
          .singleWhere((row) => row.key == ValueKey('open-file:$path'));

  testWidgets('the tabs beside the console, in their order: the shown one '
      'lit, a fleeting one slanted, a name each, the path over it', (
    tester,
  ) async {
    final readme = '$project/README.md';
    final view = '$project/lib/panel/view.dart';
    final task = trackerTabPath(project, TrackerNumber(22));
    open = (
      files: [view, readme, task],
      shown: readme,
      fleeting: {view},
      held: const [],
    );
    await pump(tester);

    expect(
      [for (final row in rowsOf(tester)) row.label],
      ['view.dart', 'README.md', '#22'],
    );
    expect(rowOf(tester, readme).here, isTrue);
    expect(rowOf(tester, view).here, isFalse);
    expect(rowOf(tester, view).slanted, isTrue);
    expect(rowOf(tester, readme).slanted, isFalse);
    expect(rowOf(tester, view).tag, isNull);
    expect(rowOf(tester, view).hint, '~/saqlume/lib/panel/view.dart');
    expect(rowOf(tester, readme).hint, '~/saqlume/README.md');
    expect(rowOf(tester, task).hint, isNull);
    // The sign in the tree's narrow column, the name as near to it.
    expect(rowOf(tester, view).markColumn, isFalse);
    expect(rowOf(tester, view).secondMark, isA<Icon>());

    // A tab fleeting no more, told by the centre.
    open = (
      files: [view, readme, task],
      shown: readme,
      fleeting: const {},
      held: const [],
    );
    links.tellOpenFiles();
    await tester.pump();
    expect(rowOf(tester, view).slanted, isFalse);
  });

  testWidgets("a new item's tab is named, with no path, and carries "
      'nothing', (tester) async {
    final task = trackerNewTabPath(project, 'd1');
    final inEpic = trackerNewTabPath(project, 'd2', epic: 8);
    final epic = trackerNewTabPath(project, 'd3', isEpic: true);
    final routine = trackerNewTabPath(
      project,
      'd4',
      routine: RoutineKind.periodic,
    );
    open = (
      files: [task, inEpic, epic, routine],
      shown: task,
      fleeting: const {},
      held: const [],
    );
    await pump(tester);

    expect(
      [for (final row in rowsOf(tester)) row.label],
      ['New task', 'New task in #8', 'New epic', 'New routine'],
    );
    for (final path in [task, inEpic, epic, routine]) {
      expect(rowOf(tester, path).hint, isNull);
      expect(rowOf(tester, path).carries, isNull);
      expect(rowOf(tester, path).onSecondaryTap, isNull);
    }
  });

  testWidgets("a task's changes are named by its number and wear their own "
      'sign', (tester) async {
    final changes = trackerChangesTabPath(project, 22);
    open = (
      files: [changes],
      shown: changes,
      fleeting: const {},
      held: const [],
    );
    await pump(tester);
    expect(rowOf(tester, changes).label, 'Changes #22');
    expect(find.byIcon(Icons.difference_outlined), findsOneWidget);
  });

  testWidgets('a press shows the tab, the cross closes it', (tester) async {
    final readme = '$project/README.md';
    final guide = '$project/guide.md';
    open = (
      files: [readme, guide],
      shown: readme,
      fleeting: const {},
      held: const [],
    );
    await pump(tester);

    await tester.tap(find.text('guide.md'));
    await tester.pump();
    expect(shownPresses, [guide]);
    expect(closed, isEmpty);

    await tester.tap(find.byKey(ValueKey('open-file-close:$readme')));
    await tester.pump();
    expect(closed, [readme]);
    expect(shownPresses, [guide]);
  });

  // Task 238, requirement 6: a task the session holds has its cross, as
  // on its tab; task 62's «без крестика» gave way.
  testWidgets('a task the session holds has a cross', (tester) async {
    final readme = '$project/README.md';
    final task = trackerTabPath(project, TrackerNumber(22));
    open = (
      files: [task, readme],
      shown: readme,
      fleeting: const {},
      held: const [],
    );
    await pump(tester);

    expect(find.byKey(ValueKey('open-file-close:$readme')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('open-file:$task')));
    await tester.pump();
    expect(shownPresses, [task]);
    await tester.tap(find.byKey(ValueKey('open-file-close:$task')));
    await tester.pump();
    expect(closed, [task]);
  });

  // Task 324: a periodic task's tab wears its violet alarm clock, open or
  // closed, the closed one found in the archive; another task's the list.
  testWidgets('a periodic task\'s tab wears its alarm clock, open or '
      'closed', (tester) async {
    final helper = FakeHelper();
    Map<String, Object?> item(int number, {bool routine = false}) => {
      'number': number,
      'folder': '$number-pay',
      'is_epic': false,
      'epic': null,
      'title': 'Pay $number',
      'status': 'working',
      'order': 1024 * number,
      'created': '2026-11-19 10:00',
      'closed': null,
      'entries': 0,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
      'is_routine': routine,
    };
    helper
      ..reply('tracker_list', {
        'project': project,
        'exists': true,
        'revision': 1,
        'archive': {
          'version': 'v1',
          'writable': true,
          'epics': <String, Object?>{},
        },
        'items': [item(22), item(23, routine: true)],
        'aliases': <String, Object?>{},
        'notes': null,
      })
      ..reply('tracker_archive', {
        'version': 'v1',
        'rows': [
          {
            'number': 7,
            'kind': 'routine',
            'status': null,
            'title': 'Old 7',
            'epic': null,
            'path': '7-old',
            'created': '2026-11-01T10:00:00+05:00',
            'closed': '2026-11-30T14:02:11+05:00',
            'commit': 'abc1234',
          },
        ],
        'next': null,
      });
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
    await tester.runAsync(() async {
      await controller.start();
      await tracker.watch(project);
      await pumpEventQueue();
    });
    final task = trackerTabPath(project, TrackerNumber(22));
    final live = trackerTabPath(project, TrackerNumber(23));
    final gone = trackerTabPath(project, TrackerNumber(7));
    open = (
      files: [task, live, gone],
      shown: task,
      fleeting: const {},
      held: const [],
    );
    await pump(tester, tracker: tracker);
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(tracker.archived(project, 7)?.isRoutine, isTrue);

    for (final path in [live, gone]) {
      expect(rowOf(tester, path).secondMark, isA<AgentMark>(), reason: path);
      final mark = rowOf(tester, path).secondMark! as AgentMark;
      // Repeating: its arrows (task 393).
      expect(mark.sign, AgentSign.repeat, reason: path);
      expect(mark.color, trackerRoutineColour(Brightness.light));
    }
    expect(
      (rowOf(tester, task).secondMark! as Icon).icon,
      Icons.checklist,
      reason: 'another task\'s tab keeps the list',
    );
  });

  testWidgets('no file open, and no console in the centre', (tester) async {
    open = (files: const [], shown: null, fleeting: const {}, held: const []);
    await pump(tester);
    expect(find.text('No file is open'), findsOneWidget);

    open = null;
    links.tellOpenFiles();
    await tester.pump();
    expect(find.text('No session is open'), findsOneWidget);
  });

  testWidgets('a file\'s row dragged onto a console types its path there, '
      'from the console\'s folder; a task\'s tab carries nothing', (
    tester,
  ) async {
    final view = '$project/lib/panel/view.dart';
    final task = trackerTabPath(project, TrackerNumber(22));
    open = (
      files: [view, task],
      shown: view,
      fleeting: const {},
      held: const [],
    );
    final pasted = <String>[];
    await pump(
      tester,
      below: ConsoleFileDrop(
        folder: () => project,
        onPaste: pasted.add,
        child: const SizedBox(key: Key('console'), width: 300, height: 100),
      ),
    );
    expect(rowOf(tester, view).carries, isA<DraggedFiles>());
    expect(rowOf(tester, task).carries, isNull);

    final drag = await tester.startGesture(
      tester.getCenter(find.text('view.dart')),
    );
    await drag.moveBy(const Offset(0, 30));
    await tester.pump();
    await drag.moveTo(tester.getCenter(find.byKey(const Key('console'))));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(pasted, ['lib/panel/view.dart ']);
    // The row stays, and the drag was no press.
    expect(shownPresses, isEmpty);
    expect(rowsOf(tester).length, 2);
  });
}
