import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/block_menu.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/tracker_backlog_block.dart';
import 'package:saqlume/panel/blocks/tracker_shelf_block.dart';
import 'package:saqlume/panel/blocks/tracker_working_block.dart';
import 'package:saqlume/project/git_ignore_offers.dart';
import 'package:saqlume/tracker/todo_file.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_filter_menu.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show TrackerAddTask, TrackerDatePeriod, TrackerTypeKey, trackerTabPath;
import 'package:saqlume/tracker/tracker_rows.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/real_io.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_workflow_fixture.dart';
import '../support/window_consoles.dart';
import '../support/worktree_on_disk.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

/// The search of the file at once, on the case's own isolate.
Future<TodoImport> _findNow(
  String project,
  Map<String, String?> chosen,
) async => todoImportOf(project, chosen);

final _start = find.byKey(const Key('tracker-start'));

final _en = lookupAppLocalizations(const Locale('en'));
final _ru = lookupAppLocalizations(const Locale('ru'));

void main() {
  late Directory root;
  late String project;
  late String name;
  late String file;
  late ShownProject shown;
  late GitIgnoreOffers ignore;
  late WindowController window;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tracker_backlog_block_test');
    project = root.resolveSymbolicLinksSync();
    name = project.substring(project.lastIndexOf('/') + 1);
    file = '$project/todo.md';
    shown = ShownProject();
    addTearDown(shown.dispose);
    // No git by default: a real one would answer on the real clock.
    ignore = GitIgnoreOffers.off();
    window = WindowController(memory: ListMemory());
  });

  tearDown(() {
    window.dispose();
    ignore.dispose();
    root.deleteSync(recursive: true);
  });

  void blockTest(
    String description,
    Future<void> Function(WidgetTester) body,
  ) => testWidgets(description, body, variant: _macOS);

  /// [withMenu]: under a side's slot for the ⋯, as the window puts it.
  Future<void> pumpBlock(
    WidgetTester tester, {
    bool withMenu = false,
    ConsoleLinks? links,
    bool namesProject = true,
    TrackerBook? tracker,
    TodoImportFinder find = _findNow,
    VoidCallback? onCloseCard,
    ValueNotifier<bool>? fold,
    TrackerShelf shelf = TrackerShelf.backlog,
    bool working = false,
    PanelTab? tab = PanelTab.tracker,
  }) async {
    Widget plain() => working
        ? TrackerWorkingBlock(
            shown: shown,
            window: window,
            links: links,
            tracker: tracker,
            onCloseCard: onCloseCard,
          )
        : shelf == TrackerShelf.backlog
        ? TrackerBacklogBlock(
            shown: shown,
            window: window,
            ignore: ignore,
            links: links,
            tracker: tracker,
            findImport: find,
            onCloseCard: onCloseCard,
          )
        : TrackerShelfPanelBlock(
            shelf: shelf,
            shown: shown,
            window: window,
            links: links,
            tracker: tracker,
            onCloseCard: onCloseCard,
          );
    // Under a fold of the side's, as the window gives every block one.
    Widget block() => fold == null
        ? plain()
        : ValueListenableBuilder(
            valueListenable: fold,
            builder: (context, folded, _) => BlockFold(
              folded: folded,
              onFold: ({required folded}) => fold.value = folded,
              child: plain(),
            ),
          );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: BlockTab(
            tab: tab,
            child: BlockNamesProject(
              names: namesProject,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 300,
                  // A side of the window: a list, as tall as its blocks.
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      if (withMenu)
                        BlockMenuSlot(
                          button: const SizedBox.shrink(),
                          child: block(),
                        )
                      else
                        block(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// [controller] connected to its helper: the connection is made on real
  /// time, which the fake clock does not run.
  Future<void> connectTo(WidgetTester tester, AppController controller) =>
      tester.runAsync(() async {
        await controller.start();
        await pumpEventQueue();
      });

  /// The links of a console whose tabs open into [tabs].
  ConsoleLinks tabLinks(List<String> tabs) =>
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

  /// A tracker book over a helper that lists [items] for [main], connected
  /// unless told otherwise; the controller is handed back to start later.
  Future<(AppController, TrackerBook, FakeHelper)> trackerOf(
    WidgetTester tester,
    String main, {
    List<Map<String, Object?>> items = const [],
    List<Map<String, Object?>> archived = const [],
    bool connect = true,
    String? git,
    Map<String, Object?>? workflow,
  }) async {
    final helper = FakeHelper();
    final list = {
      'project': main,
      'exists': true,
      'revision': 1,
      'git': ?git,
      'workflow': ?workflow,
      'items': items,
      'aliases': <String, Object?>{},
      'notes': null,
      if (archived.isNotEmpty)
        'archive': {
          'version': 'v1',
          'writable': true,
          'epics': <String, Object?>{},
        },
    };
    helper
      ..reply('tracker_list', list)
      ..reply('tracker_change', list)
      ..reply('tracker_archive', {
        'version': 'v1',
        'rows': archived,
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
    if (connect) await connectTo(tester, controller);
    return (controller, tracker, helper);
  }

  Map<String, Object?> task(
    int number,
    String title, {
    String status = 'open',
    String? closed,
    String? type,
    List<String>? tags,
    Map<String, String>? fields,
  }) => {
    'number': number,
    'folder': '$number',
    'is_epic': false,
    'epic': null,
    'title': title,
    'status': status,
    'order': number * 1024,
    'created': '2026-11-19 10:00',
    'closed': closed,
    'entries': 0,
    'images': 0,
    'header_broken': false,
    'duplicate': false,
    'type': ?type,
    'tags': ?tags,
    'fields': ?fields,
  };

  /// A task done in the archive's index, as the helper answers it.
  Map<String, Object?> archivedTask(int number, {List<String>? tags}) => {
    'number': number,
    'kind': 'task',
    'status': 'done',
    'title': 'Old $number',
    'epic': null,
    'path': '$number-old',
    'created': '2026-11-01T10:00:00+05:00',
    'closed': '2026-11-30T14:02:11+05:00',
    'commit': 'abc1234',
    'type': 'feature',
    'tags': ?tags,
  };

  blockTest('a project with .tracker shows its rows, one without it the '
      'offer', (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final other = '$project/other';
    Directory('$other/.git').createSync(recursive: true);
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'From the tracker'), task(2, 'Another')],
    );

    shown.show(project);
    await pumpBlock(tester, tracker: tracker);
    await tester.pumpAndSettle();
    expect(find.byType(TrackerRows), findsOneWidget);
    expect(find.textContaining('From'), findsOneWidget);
    expect(
      find.text(_en.trackerShelfBlockProjectCount('backlog', name, 2)),
      findsOneWidget,
      reason: 'the heading names the tracker and counts its open tasks',
    );
    expect(_start, findsNothing);

    shown.show(other);
    await tester.pumpAndSettle();
    expect(find.byType(TrackerRows), findsNothing);
    expect(_start, findsOneWidget);
    expect(find.text('Backlog'), findsOneWidget);
  });

  // «убери из меню бэклога "Показать в Finder"», the workflow is In
  // progress's, and «"Удалить трекер" перенеси в Инструменты» (the owner,
  // task 125): the window's case «Tools deletes the tracker of the project
  // shown».
  blockTest("the backlog's ⋯ over a tracker has no Finder, workflow or "
      'delete', (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'From the tracker')],
    );
    final links = ConsoleLinks(
      opener: NoLinkOpener(),
      home: Directory.systemTemp.path,
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );
    shown.show(project);
    await pumpBlock(tester, withMenu: true, links: links, tracker: tracker);
    await tester.pumpAndSettle();
    expect(find.byType(TrackerRows), findsOneWidget);

    await tester.tap(find.byKey(const Key('block-menu-trackerBacklog')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Finder'), findsNothing);
    expect(find.text(_en.trackerRemove), findsNothing);
  });

  blockTest('tracker without helper says it needs the helper', (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (controller, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'Waits for the helper')],
      connect: false,
    );

    shown.show(project);
    await pumpBlock(tester, tracker: tracker);
    final words = lookupAppLocalizations(const Locale('en'));
    expect(find.text(words.trackerNeedsHelper), findsOneWidget);
    expect(find.byType(TrackerRows), findsNothing);

    await connectTo(tester, controller);
    await tester.pumpAndSettle();
    expect(find.text(words.trackerNeedsHelper), findsNothing);
    expect(find.textContaining('Waits'), findsOneWidget);
  });

  blockTest('a console in a worktree shows the main copy\'s tracker', (
    tester,
  ) async {
    final worktree = worktreeOf(project);
    Directory('$project/.tracker').createSync();
    final (_, tracker, helper) = await trackerOf(
      tester,
      project,
      items: [task(1, 'In the main copy')],
    );

    final tabs = <String>[];
    shown.show(worktree);
    await pumpBlock(tester, tracker: tracker, links: tabLinks(tabs));
    await tester.pumpAndSettle();

    expect(find.textContaining('In the'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    expect(tabs, ['tracker-new:$project#d1'], reason: "the main copy's");
    final asked = {
      for (final request in helper.requests)
        if (request.type.startsWith('tracker_')) request.payload['project'],
    };
    expect(asked, {project});
    expect(Directory('$worktree/.tracker').existsSync(), isFalse);
  });

  /// The kinds of the changes the helper was asked for, in order.
  /// The items of the open ⋯ that are the block's own, not those every
  /// block has: where it goes, and that it hides.
  List<String> ownMenuItems(WidgetTester tester) => [
    for (final item in tester.widgetList<MenuItemButton>(
      find.byType(MenuItemButton),
    ))
      if (item.key case ValueKey(:final String value)
          when !value.startsWith('block-menu-'))
        value,
  ];

  List<String> changesAsked(FakeHelper helper) => [
    for (final request in helper.requests)
      if (request.type == 'tracker_change')
        (request.payload['change']! as Map)['kind']! as String,
  ];

  /// [project] with a tracker of [items], its console shown, the block
  /// pumped over it and its rows read.
  Future<FakeHelper> trackerShown(
    WidgetTester tester,
    List<Map<String, Object?>> items, {
    bool withMenu = false,
    ConsoleLinks? links,
    String? git,
    List<Map<String, Object?>> archived = const [],
    TrackerShelf shelf = TrackerShelf.backlog,
    Map<String, Object?>? workflow,
    ValueNotifier<bool>? fold,
  }) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (_, tracker, helper) = await trackerOf(
      tester,
      project,
      items: items,
      archived: archived,
      git: git,
      workflow: workflow,
    );
    shown.show(project);
    await pumpBlock(
      tester,
      withMenu: withMenu,
      links: links,
      tracker: tracker,
      shelf: shelf,
      fold: fold,
    );
    await tester.pumpAndSettle();
    return helper;
  }

  // «Панель» of `docs/records/2026-11-30-tracker-archive-design.md`: the
  // panel shows only open work. A closed task not yet archived stands with
  // the archive, which the usual filter leaves out (task 82).
  blockTest('the header has no closed switch', (tester) async {
    await trackerShown(tester, [
      task(1, 'Still open'),
      task(2, 'Done one', status: 'done', closed: '2026-11-20 10:00'),
    ], links: tabLinks([]));
    final words = lookupAppLocalizations(const Locale('en'));
    expect(
      find.text(words.trackerShelfBlockProjectCount('backlog', name, 1)),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tracker-closed-toggle')), findsNothing);
    expect(find.byKey(const Key('tracker-add')), findsOneWidget);
    expect(
      find.textContaining('Done one'),
      findsNothing,
      reason: 'a closed one stands with the archive',
    );
  });

  blockTest('plus opens a new task tab', (tester) async {
    final tabs = <String>[];
    final helper = await trackerShown(tester, [
      task(1, 'Already here'),
    ], links: tabLinks(tabs));

    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    expect(tabs, [
      'tracker-new:$project#d1',
      'tracker-new:$project#d2',
    ], reason: 'a new draft each press');
    expect(find.byKey(const ValueKey('tracker-new')), findsNothing);
    expect(changesAsked(helper), isEmpty);

    // The «+» of an epic's card: the same tab, in the epic.
    tester.widget<TrackerRows>(find.byType(TrackerRows)).onAdd!(7);
    expect(tabs.last, 'tracker-new:$project#d3@7');
  });

  // «Блоки вкладки» of
  // `docs/records/2026-12-05-tracker-tab-rework-design.md`.
  group('the Deferred and the Archive (task 125)', () {
    Finder key(String key) => find.byKey(ValueKey(key));
    TrackerBook bookOf(WidgetTester tester) =>
        tester.widget<TrackerRows>(find.byType(TrackerRows)).book;
    final items = [
      task(1, 'Open one'),
      task(2, 'At work', status: 'working'),
      task(3, 'Put off', status: 'deferred'),
      task(4, 'Later', status: 'deferred'),
      task(5, 'Closed', status: 'done', closed: '2026-11-20 10:00'),
    ];
    final archived = [archivedTask(6), archivedTask(5)];

    blockTest('each block names itself and counts its tasks', (tester) async {
      await trackerShown(tester, items, links: tabLinks([]));
      expect(
        find.text(_en.trackerShelfBlockProjectCount('backlog', name, 1)),
        findsOneWidget,
        reason: 'the open one only',
      );
      expect(find.text('Open one'), findsOneWidget);
      expect(find.text('At work'), findsNothing, reason: 'In progress has it');

      await trackerShown(
        tester,
        items,
        links: tabLinks([]),
        shelf: TrackerShelf.deferred,
      );
      expect(
        find.text(_en.trackerShelfBlockProjectCount('deferred', name, 2)),
        findsOneWidget,
      );
      expect(find.text('Put off'), findsOneWidget);
      expect(find.text('Open one'), findsNothing);

      await trackerShown(
        tester,
        items,
        links: tabLinks([]),
        archived: archived,
        shelf: TrackerShelf.archive,
      );
      expect(
        find.text(_en.trackerShelfBlockProjectCount('archive', name, 2)),
        findsOneWidget,
        reason: 'the closed one and the archived one, each number once',
      );
      expect(
        tester.getTopLeft(find.text('Old 6')).dy,
        lessThan(tester.getTopLeft(find.text('Closed')).dy),
        reason: 'the greater number first',
      );
      expect(
        (
          _ru.trackerShelfBlock('backlog'),
          _ru.trackerShelfBlock('deferred'),
          _ru.trackerShelfBlock('archive'),
        ),
        ('Бэклог', 'Отложенные', 'Архив'),
      );
      expect(
        (
          _en.trackerShelfBlock('backlog'),
          _en.trackerShelfBlock('deferred'),
          _en.trackerShelfBlock('archive'),
        ),
        ('Backlog', 'Deferred', 'Archive'),
      );
    });

    blockTest('+ of the Deferred opens a deferred task, the Archive has none', (
      tester,
    ) async {
      final tabs = <String>[];
      await trackerShown(
        tester,
        items,
        links: tabLinks(tabs),
        shelf: TrackerShelf.deferred,
      );
      await tester.tap(key('tracker-add@deferred'));
      await tester.pumpAndSettle();
      expect(tabs, ['tracker-new:$project#d1']);
      expect(bookOf(tester).newDraft(tabs.single)?.deferred, isTrue);

      await trackerShown(
        tester,
        items,
        links: tabLinks(tabs),
        shelf: TrackerShelf.archive,
      );
      expect(find.byKey(const ValueKey('tracker-add@archive')), findsNothing);
      expect(key('tracker-filter@archive'), findsOneWidget);
    });

    // «при переезде на другую вкладку - Архив задач» (the owner, task 522).
    blockTest('the Archive out of the Tracker tab says whose it is', (
      tester,
    ) async {
      await trackerShown(
        tester,
        items,
        archived: archived,
        shelf: TrackerShelf.archive,
      );
      final tracker = bookOf(tester);
      for (final (tab, name) in [
        (PanelTab.tracker, 'Archive · 2'),
        (PanelTab.routines, 'Task Archive · 2'),
        (null, 'Task Archive · 2'),
      ]) {
        await pumpBlock(
          tester,
          tracker: tracker,
          shelf: TrackerShelf.archive,
          tab: tab,
          namesProject: false,
        );
        await tester.pumpAndSettle();
        expect(find.text(name), findsOneWidget, reason: '$tab');
      }
      expect(_ru.trackerShelfBlock('archiveAway'), 'Архив задач');
    });

    blockTest('without a session, a helper or a tracker a block says so as '
        'In progress does', (tester) async {
      final (_, tracker, _) = await trackerOf(tester, project, items: []);
      await pumpBlock(tester, tracker: tracker, shelf: TrackerShelf.archive);
      expect(find.text(_en.blockNoConsole), findsOneWidget);
      expect(find.text(_en.trackerShelfBlock('archive')), findsOneWidget);

      shown.show(project);
      await tester.pumpAndSettle();
      expect(find.text(_en.trackerWorkingNoTracker), findsOneWidget);

      Directory('$project/.tracker').createSync();
      await pumpBlock(tester, shelf: TrackerShelf.deferred);
      expect(find.text(_en.trackerNeedsHelper), findsOneWidget);
    });
  });

  blockTest('the menu opens a new epic', (tester) async {
    final tabs = <String>[];
    await trackerShown(
      tester,
      [task(1, 'Loose')],
      withMenu: true,
      links: tabLinks(tabs),
    );
    final words = lookupAppLocalizations(const Locale('en'));

    await tester.tap(find.byKey(const Key('block-menu-trackerBacklog')));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerNewEpic), findsOneWidget);
    expect(words.trackerNewEpic, 'New epic');
    expect(_ru.trackerNewEpic, 'Новый эпик');
    expect(ownMenuItems(tester), ['backlog-new-epic']);
    await tester.tap(find.byKey(const Key('backlog-new-epic')));
    await tester.pumpAndSettle();
    expect(tabs, ['tracker-new:$project#d1@epic']);
    expect(find.byKey(const ValueKey('tracker-new-epic')), findsNothing);
  });

  // A new task carries no tag: rows narrowed to one would not show it, so
  // «+», an epic's «+» and «New epic» show the whole tracker again as they
  // open the tab.
  blockTest('a new task or epic shows the whole tracker', (tester) async {
    final tabs = <String>[];
    await trackerShown(
      tester,
      [task(1, 'Loose')],
      withMenu: true,
      links: tabLinks(tabs),
    );
    final rows = tester.widget<TrackerRows>(find.byType(TrackerRows));
    final tracker = rows.book;

    Future<void> narrowed() async {
      tracker.setTags(project, {'db'});
      await tester.pumpAndSettle();
      expect(tracker.tags(project), {'db'});
    }

    await narrowed();
    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    expect(tracker.tags(project), isEmpty, reason: '«+»');
    expect(tabs.last, 'tracker-new:$project#d1');

    await narrowed();
    tester.widget<TrackerRows>(find.byType(TrackerRows)).onAdd!(7);
    await tester.pumpAndSettle();
    expect(tracker.tags(project), isEmpty, reason: "an epic's «+»");

    await narrowed();
    await tester.tap(find.byKey(const Key('block-menu-trackerBacklog')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('backlog-new-epic')));
    await tester.pumpAndSettle();
    expect(tracker.tags(project), isEmpty, reason: '«New epic»');
    expect(tabs.last, 'tracker-new:$project#d3@epic');
  });

  blockTest('without tabs nothing new is offered', (tester) async {
    await trackerShown(tester, [task(1, 'Loose')], withMenu: true);
    final words = lookupAppLocalizations(const Locale('en'));

    expect(find.byKey(const Key('tracker-add')), findsNothing);
    await tester.tap(find.byKey(const Key('block-menu-trackerBacklog')));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerRemove), findsNothing);
    expect(ownMenuItems(tester), isEmpty);
  });

  blockTest('missing git shows how to install it', (tester) async {
    await trackerShown(tester, [task(1, 'Hidden')], git: 'missing');
    final words = lookupAppLocalizations(const Locale('en'));

    expect(find.text(words.trackerGitMissing), findsOneWidget);
    expect(
      words.trackerGitMissing,
      "The tracker needs git. Install Apple's developer tools "
      '(xcode-select --install) or git from Homebrew.',
    );
    expect(
      lookupAppLocalizations(const Locale('ru')).trackerGitMissing,
      'Трекеру нужен git. Поставь инструменты разработчика Apple '
      '(xcode-select --install) или git из Homebrew.',
    );
    expect(find.textContaining('Hidden'), findsNothing, reason: 'no list');
    expect(find.byKey(const Key('tracker-add')), findsNothing);
    expect(find.byKey(const Key('tracker-untrack')), findsNothing);
  });

  blockTest("tracker in the project's git offers to untrack", (tester) async {
    final ran = <(List<String>, String)>[];
    ignore.dispose();
    ignore = GitIgnoreOffers(
      findGit: () => 'git',
      runner: (_) => (arguments, {required folder}) async {
        ran.add((arguments, folder));
        // Tracked by the project: git offers nothing to ignore.
        return ProcessResult(0, 0, '', '');
      },
    );
    File('$project/.gitignore').writeAsStringSync('build/\n');
    final helper = await trackerShown(tester, [
      task(1, 'Hidden'),
    ], git: 'in_project_git');
    final words = lookupAppLocalizations(const Locale('en'));

    expect(find.text(words.trackerInProjectGit), findsOneWidget);
    expect(
      words.trackerInProjectGit,
      "The .tracker folder is tracked by the project's git, and the tracker "
      "keeps its own history. Untrack it in the project's git.",
    );
    expect(
      _ru.trackerInProjectGit,
      'Папка .tracker лежит в git проекта, а трекер ведёт свою историю. '
      'Сними её с учёта в git проекта.',
    );
    expect(words.trackerUntrack, 'Untrack');
    expect(_ru.trackerUntrack, 'Снять с учёта');
    expect(find.textContaining('Hidden'), findsNothing, reason: 'no list');
    expect(find.byKey(const Key('tracker-add')), findsNothing);
    int listed() => helper.requests
        .where((request) => request.type == 'tracker_list')
        .length;
    final before = listed();

    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await settleIo(tester, () => listed() > before);
    await tester.pumpAndSettle();

    final untrack = ['rm', '-r', '--cached', '-q', '.tracker'];
    expect(
      ran.where((run) => listEquals(run.$1, untrack) && run.$2 == project),
      hasLength(1),
    );
    const ignored = 'build/\n.tracker/\n';
    expect(File('$project/.gitignore').readAsStringSync(), ignored);

    // Pressed again, the line is not written twice.
    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await settleIo(
      tester,
      () => ran.where((run) => listEquals(run.$1, untrack)).length == 2,
    );
    await tester.pumpAndSettle();
    expect(File('$project/.gitignore').readAsStringSync(), ignored);
  });

  blockTest('untrack writes no second line and runs git once at a time', (
    tester,
  ) async {
    final ran = <List<String>>[];
    final answer = Completer<ProcessResult>();
    ignore.dispose();
    ignore = GitIgnoreOffers(
      findGit: () => 'git',
      runner: (_) => (arguments, {required folder}) {
        ran.add(arguments);
        return answer.future;
      },
    );
    const ignored = 'build/\n.tracker/\n';
    File('$project/.gitignore').writeAsStringSync(ignored);
    final helper = await trackerShown(tester, [
      task(1, 'Hidden'),
    ], git: 'in_project_git');
    final untrack = ['rm', '-r', '--cached', '-q', '.tracker'];
    int listed() => helper.requests
        .where((request) => request.type == 'tracker_list')
        .length;
    final before = listed();

    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await tester.pump();
    expect(
      ran.where((run) => listEquals(run, untrack)),
      hasLength(1),
      reason: 'the second press waits for the first',
    );

    answer.complete(ProcessResult(0, 0, '', ''));
    // Untracked, the list is read again.
    await settleIo(tester, () => listed() > before);
    await tester.pumpAndSettle();
    expect(File('$project/.gitignore').readAsStringSync(), ignored);
  });

  blockTest('untrack refused by git says so', (tester) async {
    ignore.dispose();
    ignore = GitIgnoreOffers(
      findGit: () => 'git',
      runner: (_) =>
          (arguments, {required folder}) async =>
              ProcessResult(0, 128, '', 'fatal: not a git repository'),
    );
    File('$project/.gitignore').writeAsStringSync('build/\n');
    await trackerShown(tester, [task(1, 'Hidden')], git: 'in_project_git');
    final words = lookupAppLocalizations(const Locale('en'));

    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await settleIo(
      tester,
      () => find.text(words.trackerUntrackFailed).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text(words.trackerUntrackFailed), findsOneWidget);
    expect(
      words.trackerUntrackFailed,
      'The .tracker folder was not untracked: git refused, or .gitignore '
      'could not be written.',
    );
    expect(
      _ru.trackerUntrackFailed,
      'Папка .tracker не снята с учёта: git отказал или .gitignore не '
      'записался.',
    );
    expect(File('$project/.gitignore').readAsStringSync(), 'build/\n');
  });

  /// The task files the owner chose, by project, as a build that kept tasks
  /// in them left them in the layout.
  void chose(Map<String, String?> files) {
    window.dispose();
    window = WindowController(
      memory: ListMemory(),
      layout: WindowLayout.decode(jsonEncode({'todo_files': files})),
    );
  }

  /// What the change `import_todo` the helper was asked for carries.
  Map<Object?, Object?> imported(FakeHelper helper) => helper.requests
      .where((request) => request.type == 'tracker_change')
      .map((request) => request.payload['change']! as Map)
      .singleWhere((change) => change['kind'] == 'import_todo');

  bool startTakesPress(WidgetTester tester) =>
      tester.widget<TextButton>(_start).enabled;

  final refused = find.byKey(const Key('tracker-start-refused'));

  group('a project with no tracker (task 584)', () {
    blockTest('no session open is one line', (tester) async {
      final (_, tracker, _) = await trackerOf(tester, project);
      await pumpBlock(tester, tracker: tracker);
      expect(find.text('Backlog'), findsOneWidget);
      expect(find.text(_en.blockNoConsole), findsOneWidget);
      expect(_start, findsNothing);
    });

    blockTest('a window of no trackers says it needs the helper', (
      tester,
    ) async {
      shown.show(project);
      await pumpBlock(tester);
      expect(find.text(_en.trackerNeedsHelper), findsOneWidget);
      expect(_start, findsNothing);
    });

    blockTest('without the helper the button takes no press and says '
        'why', (tester) async {
      final (controller, tracker, _) = await trackerOf(
        tester,
        project,
        connect: false,
      );
      shown.show(project);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      expect(find.text('Start a tracker'), findsOneWidget);
      expect(startTakesPress(tester), isFalse);
      expect(find.text(_en.trackerNeedsHelper), findsOneWidget);

      await connectTo(tester, controller);
      await tester.pumpAndSettle();
      expect(startTakesPress(tester), isTrue);
      expect(find.text(_en.trackerNeedsHelper), findsNothing);
    });

    blockTest('the home folder and the root of the disk are offered '
        'none', (tester) async {
      final (_, tracker, _) = await trackerOf(tester, project);
      await pumpBlock(tester, tracker: tracker);
      for (final (folder, says) in [
        (Platform.environment['HOME']!, _en.trackerNotAtHome),
        ('/', _en.trackerNotAtRoot),
      ]) {
        shown.show(folder);
        await tester.pumpAndSettle();
        expect(find.text(says), findsOneWidget, reason: folder);
        expect(_start, findsNothing, reason: folder);
      }
      expect(
        (_ru.trackerNotAtHome, _ru.trackerNotAtRoot),
        (
          'Здесь трекер не завести: это домашняя папка',
          'Здесь трекер не завести: это корень диска',
        ),
      );
    });

    // Pressed before the search is over it would leave the tasks behind.
    blockTest('the button waits for the search of a task file', (tester) async {
      final (_, tracker, _) = await trackerOf(tester, project);
      final search = Completer<TodoImport>();
      shown.show(project);
      await pumpBlock(tester, tracker: tracker, find: (_, _) => search.future);
      expect(startTakesPress(tester), isFalse);
      expect(find.text(_en.trackerNeedsHelper), findsNothing);

      search.complete((file: '$project/docs/plan.md', missing: null));
      await tester.pumpAndSettle();
      expect(startTakesPress(tester), isTrue);
      expect(find.text('Move to a tracker'), findsOneWidget);
      expect(find.textContaining('tasks of docs/plan.md move'), findsOneWidget);
    });

    blockTest('a search that fails found no file', (tester) async {
      final (_, tracker, _) = await trackerOf(tester, project);
      shown.show(project);
      await pumpBlock(
        tester,
        tracker: tracker,
        find: (_, _) async => throw const FileSystemException('gone'),
      );
      await tester.pumpAndSettle();
      expect(startTakesPress(tester), isTrue);
      expect(find.text('Start a tracker'), findsOneWidget);
    });

    blockTest('the open tasks of the file found move over, the file '
        'stays', (tester) async {
      Directory('$project/.git').createSync();
      final (_, tracker, helper) = await trackerOf(
        tester,
        project,
        items: [task(1, 'Moved over')],
      );
      final bytes = [
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('- [ ] Moved over\r\n- [x] done one\n'),
      ];
      File(file).writeAsBytesSync(bytes);
      shown.show(project);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      expect(find.text('Move to a tracker'), findsOneWidget);
      expect(find.textContaining('tasks of todo.md move'), findsOneWidget);

      await tester.tap(_start);
      await settleIo(tester, () => changesAsked(helper).length == 2);
      await tester.pumpAndSettle();

      expect(changesAsked(helper), ['create', 'import_todo']);
      expect(imported(helper)['tasks'], [
        {'title': 'Moved over'},
      ]);
      expect(find.byType(TrackerRows), findsOneWidget);
      expect(find.text('Moved over'), findsOneWidget);
      expect(_start, findsNothing);
      expect(File(file).readAsBytesSync(), bytes);
    });

    // Outside git a folder keeps its own tracker (2026-11-20: «пусть будет»).
    blockTest('with no file found an empty tracker is started', (tester) async {
      final (_, tracker, helper) = await trackerOf(tester, project);
      shown.show(project);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      expect(find.text('Start a tracker'), findsOneWidget);
      expect(find.text(_en.projectPageTrackerNone), findsOneWidget);

      await tester.tap(_start);
      await tester.pumpAndSettle();
      expect(changesAsked(helper), ['create']);
      expect(find.byType(TrackerRows), findsOneWidget);
    });

    blockTest('a file chosen once goes first; gone, it is said beside its '
        'namesake', (tester) async {
      final (_, tracker, helper) = await trackerOf(tester, project);
      File(file).writeAsStringSync('- [ ] beside\n');
      final docs = Directory('$project/docs')..createSync();
      final chosen = File('${docs.path}/todo.md')
        ..writeAsStringSync('- [ ] chosen\n');
      chose({project: chosen.path});
      shown.show(project);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      expect(find.textContaining('tasks of docs/todo.md move'), findsOneWidget);
      expect(find.textContaining('File not found'), findsNothing);

      chosen.deleteSync();
      shown.show(null);
      await tester.pump();
      shown.show(project);
      await tester.pumpAndSettle();
      expect(find.text('File not found: docs/todo.md'), findsOneWidget);
      expect(find.textContaining('tasks of todo.md move'), findsOneWidget);
      await tester.tap(_start);
      await settleIo(tester, () => changesAsked(helper).length == 2);
      expect(imported(helper)['tasks'], [
        {'title': 'beside'},
      ]);
    });

    blockTest('where the owner once said there are no tasks no file is '
        'looked for', (tester) async {
      final (_, tracker, helper) = await trackerOf(tester, project);
      File(file).writeAsStringSync('- [ ] a\n');
      chose({project: null});
      shown.show(project);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      expect(find.text('Start a tracker'), findsOneWidget);
      await tester.tap(_start);
      await tester.pumpAndSettle();
      expect(changesAsked(helper), ['create']);
    });

    blockTest("a worktree's console is offered its project's file", (
      tester,
    ) async {
      final worktree = worktreeOf(project);
      File('$worktree/todo.md').writeAsStringSync('- [ ] its copy\n');
      File('$project/plan.md').writeAsStringSync("- [ ] the project's\n");
      chose({project: '$project/plan.md'});
      final (_, tracker, helper) = await trackerOf(tester, project);
      shown.show(worktree);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      expect(find.textContaining('tasks of plan.md move'), findsOneWidget);
      await tester.tap(_start);
      await settleIo(tester, () => changesAsked(helper).length == 2);
      expect(imported(helper)['tasks'], [
        {'title': "the project's"},
      ]);
    });

    blockTest("a worktree's console is offered no file where its project "
        'has no tasks by choice', (tester) async {
      final worktree = worktreeOf(project);
      File('$project/todo.md').writeAsStringSync("- [ ] the project's\n");
      chose({project: null});
      final (_, tracker, _) = await trackerOf(tester, project);
      shown.show(worktree);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      expect(find.text('Start a tracker'), findsOneWidget);
    });

    blockTest('a file that is not UTF-8 makes no tracker, and is told', (
      tester,
    ) async {
      final (_, tracker, helper) = await trackerOf(tester, project);
      File(file).writeAsBytesSync([0x2d, 0x20, 0x5b, 0x20, 0x5d, 0x20, 0xff]);
      shown.show(project);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      await tester.tap(_start);
      await settleIo(tester, () => refused.evaluate().isNotEmpty);

      // dart:io says a decode failure as a FileSystemException, in English.
      expect(
        tester.widget<Text>(refused).data,
        contains('the task file did not read'),
      );
      expect(changesAsked(helper), isEmpty);

      // The file taken away, the next search finds none.
      File(file).deleteSync();
      await tester.tap(_start);
      await settleIo(
        tester,
        () => find.text('Start a tracker').evaluate().isNotEmpty,
      );
    });

    blockTest('a refused start says why over the offer, till the next '
        'press', (tester) async {
      final (_, tracker, helper) = await trackerOf(tester, project);
      helper.refuse(
        'tracker_change',
        code: 'tracker_exists',
        message: 'A tracker is already here.',
      );
      shown.show(project);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      await tester.tap(_start);
      await tester.pumpAndSettle();

      expect(changesAsked(helper), ['create'], reason: 'nothing retried');
      expect(refused, findsOneWidget);
      expect(
        find.textContaining('the project has a tracker already'),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(refused).dy,
        lessThan(tester.getTopLeft(_start).dy),
      );
      expect(startTakesPress(tester), isTrue);

      // Another project has no such refusal.
      final other = Directory('$project/other/.git')
        ..createSync(recursive: true);
      shown.show(other.parent.path);
      await tester.pumpAndSettle();
      expect(refused, findsNothing);
      shown.show(project);
      await tester.pumpAndSettle();
      expect(refused, findsOneWidget);

      helper.stopRefusing('tracker_change');
      await tester.tap(_start);
      await tester.pumpAndSettle();
      expect(refused, findsNothing);
      expect(find.byType(TrackerRows), findsOneWidget);
    });

    blockTest('a refused import leaves the tracker with the reason over its '
        'rows', (tester) async {
      Directory('$project/.git').createSync();
      final (_, tracker, helper) = await trackerOf(
        tester,
        project,
        items: [task(1, 'Half there')],
      );
      helper.refuseIf(
        'tracker_change',
        (payload) => (payload['change']! as Map)['kind'] == 'import_todo',
        code: 'tracker_write_failed',
        message: 'The disk is full.',
      );
      File(file).writeAsStringSync('- [ ] Half there\n- [ ] Not there\n');
      shown.show(project);
      await pumpBlock(tester, tracker: tracker);
      await tester.pumpAndSettle();
      await tester.tap(_start);
      await settleIo(tester, () => refused.evaluate().isNotEmpty);

      expect(changesAsked(helper), ['create', 'import_todo']);
      expect(find.byType(TrackerRows), findsOneWidget);
      expect(
        find.textContaining('nothing could be written to the disk.'),
        findsOneWidget,
      );
    });

    // The block goes with its tab, and one that stays may show another
    // project by the time the helper answers.
    for (final leaves in ['the tab', 'the project']) {
      blockTest('an import refused once the owner left $leaves is said when '
          'they are back', (tester) async {
        Directory('$project/.git').createSync();
        final (_, tracker, helper) = await trackerOf(
          tester,
          project,
          items: [task(1, 'Half there')],
        );
        helper
          ..refuseIf(
            'tracker_change',
            (payload) => (payload['change']! as Map)['kind'] == 'import_todo',
            code: 'tracker_write_failed',
            message: 'The disk is full.',
          )
          ..hold('tracker_change');
        File(file).writeAsStringSync('- [ ] Half there\n- [ ] Not there\n');
        shown.show(project);
        await pumpBlock(tester, tracker: tracker);
        await tester.pumpAndSettle();
        await tester.tap(_start);
        await settleIo(tester, () => changesAsked(helper).isNotEmpty);

        if (leaves == 'the tab') {
          await tester.pumpWidget(const SizedBox());
        } else {
          shown.show(null);
          await tester.pump();
        }
        helper.letGo('tracker_change');
        await settleIo(tester, () => tracker.problem(project) != null);
        expect(changesAsked(helper), ['create', 'import_todo']);

        await tester.pumpWidget(const SizedBox());
        shown.show(project);
        await pumpBlock(tester, tracker: tracker);
        await tester.pumpAndSettle();
        expect(find.byType(TrackerRows), findsOneWidget);
        expect(
          find.textContaining(
            'The tracker was made, but not every task came over: '
            'nothing could be written to the disk.',
          ),
          findsOneWidget,
        );
      });
    }
  });

  blockTest('an unignored tracker offers .gitignore', (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    var said = '?? .tracker/\n';
    ignore.dispose();
    ignore = GitIgnoreOffers(
      findGit: () => 'git',
      runner: (_) =>
          (arguments, {required folder}) async => ProcessResult(
            0,
            0,
            arguments.first == 'rev-parse' ? '$project\n\n' : said,
            '',
          ),
    );
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'A task')],
    );
    shown.show(project);
    await pumpBlock(tester, tracker: tracker);
    await tester.pumpAndSettle();
    final offer = find.text('.tracker is neither in git nor in .gitignore');
    expect(offer, findsOneWidget);
    expect(find.text('A task'), findsOneWidget);

    said = '!! .tracker/\n';
    await tester.tap(find.byKey(const Key('git-ignore-add')));
    await settleIo(tester, () => offer.evaluate().isEmpty);
    await tester.pump();

    expect(File('$project/.gitignore').readAsStringSync(), '/.tracker\n');
    expect(offer, findsNothing);
  });

  blockTest("a task's words open its tab beside the console", (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'Open me')],
    );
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

    shown.show(project);
    await pumpBlock(tester, tracker: tracker, links: links);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tracker-words-1')));

    expect(tabs, ['tracker:$project#1']);
  });

  // Task 424: a project of no type has «New type…» too, and so makes
  // its first type; the helper writes it, and its file opens. A new type
  // of no base is a shape of the fixture of the helper's requests.
  blockTest("the ⋯ of what is working has nothing of the project's page", (
    tester,
  ) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'From the tracker')],
    );
    shown.show(project);
    await pumpBlock(
      tester,
      withMenu: true,
      links: tabLinks([]),
      tracker: tracker,
      working: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('block-menu-trackerWorking')));
    await tester.pumpAndSettle();
    // The project's order of work (task 533) and its types (task 534).
    expect(ownMenuItems(tester), isEmpty);
  });

  // «Блок «Трекер»» of `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`:
  // the funnel's menu of statuses, kinds and tags, the magnifier's search
  // line, «· скрыто M» and the cross (task 82).
  group("the heading's filter (task 82)", () {
    Finder key(String key) => find.byKey(ValueKey(key));
    TrackerBook bookOf(WidgetTester tester) =>
        tester.widget<TrackerRows>(find.byType(TrackerRows)).book;
    bool ticked(String item) => find
        .descendant(of: key(item), matching: find.byType(AgentMark))
        .evaluate()
        .isNotEmpty;
    Future<void> press(WidgetTester tester, String item) async {
      await tester.tap(key(item));
      await tester.pumpAndSettle();
    }

    blockTest('the funnel ticks kinds and tags and keeps its menu open', (
      tester,
    ) async {
      await trackerShown(tester, [
        task(1, 'Crash', type: 'bug', tags: ['db']),
        task(2, 'Plain', type: 'feature'),
      ], links: tabLinks([]));

      expect(
        tester.getCenter(key('tracker-filter')).dx,
        lessThan(tester.getCenter(key('tracker-search')).dx),
      );
      expect(
        tester.getCenter(key('tracker-search')).dx,
        lessThan(tester.getCenter(key('tracker-add')).dx),
        reason: 'the + keeps the end',
      );
      expect(key('tracker-filter-reset'), findsNothing);
      expect(find.byTooltip(_en.trackerFilterTip), findsOneWidget);
      expect(
        (_en.trackerFilterTip, _ru.trackerFilterTip),
        ('Filter', 'Фильтр'),
      );

      await press(tester, 'tracker-filter');
      expect(
        find.byKey(const ValueKey('tracker-filter-status-open')),
        findsNothing,
        reason: 'each status has its block (task 125)',
      );
      for (final kind in ['feature', 'bug', 'debt']) {
        expect(ticked('tracker-filter-type-$kind'), isTrue, reason: kind);
      }
      expect(ticked('tracker-filter-tag-db'), isFalse);
      expect(
        find.descendant(
          of: key('tracker-filter-tag-db'),
          matching: find.text('#db'),
        ),
        findsOneWidget,
      );

      await press(tester, 'tracker-filter-type-bug');
      expect(window.layout.trackerHiddenTypes, {
        project: {TrackerTypeKey.bug},
      });
      expect(ticked('tracker-filter-type-bug'), isFalse);
      expect(find.textContaining('Crash'), findsNothing);

      await press(tester, 'tracker-filter-tag-db');
      expect(bookOf(tester).tags(project), {'db'});
      expect(ticked('tracker-filter-tag-db'), isTrue);
      expect(
        key('tracker-filter-type-bug'),
        findsOneWidget,
        reason: 'the menu stays open for the next tick',
      );

      await press(tester, 'tracker-filter-tag-db');
      expect(bookOf(tester).tags(project), isEmpty);
      await press(tester, 'tracker-filter-type-bug');
      expect(window.layout.trackerHiddenTypes, isEmpty);
      expect(find.textContaining('Crash'), findsOneWidget);
    });

    blockTest('the funnel tells VoiceOver what is ticked', (tester) async {
      final semantics = tester.ensureSemantics();
      await trackerShown(tester, [
        task(1, 'Crash', type: 'bug', tags: ['db']),
        task(2, 'Plain', type: 'feature'),
      ]);
      await press(tester, 'tracker-filter');
      Matcher says({required bool on}) =>
          isSemantics(hasCheckedState: true, isChecked: on, hasTapAction: true);
      final bug = key('tracker-filter-type-bug');
      final tag = key('tracker-filter-tag-db');
      expect(tester.getSemantics(bug), says(on: true));
      expect(tester.getSemantics(tag), says(on: false));
      await press(tester, 'tracker-filter-type-bug');
      await press(tester, 'tracker-filter-tag-db');
      expect(tester.getSemantics(bug), says(on: false));
      expect(tester.getSemantics(tag), says(on: true));
      semantics.dispose();
    });

    // Task 424: the funnel offers the project's types, by their names; a
    // key hidden that the project no longer offers keeps its item, by its
    // key, while it is hidden, else its tasks would not come back.
    blockTest("the funnel offers the project's types and keeps a hidden "
        'key it no longer offers', (tester) async {
      final idea = TrackerTypeKey.fromWire('idea')!;
      window.setTrackerTypeHidden(project, idea, hidden: true);
      await trackerShown(
        tester,
        [task(1, 'Out today', type: 'post'), task(2, 'Someday', type: 'idea')],
        links: tabLinks([]),
        workflow: {
          'origin': 'project',
          'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
          'types': [
            trackerTypeJson('post', name: 'Post'),
            trackerTypeJson('feature', name: 'Feature'),
          ],
          'default_type': 'post',
        },
      );
      expect(find.textContaining('Someday'), findsNothing);

      await press(tester, 'tracker-filter');
      for (final kind in ['bug', 'debt']) {
        expect(key('tracker-filter-type-$kind'), findsNothing, reason: kind);
      }
      for (final (kind, name) in [('post', 'Post'), ('feature', 'Feature')]) {
        expect(ticked('tracker-filter-type-$kind'), isTrue, reason: kind);
        expect(
          find.descendant(
            of: key('tracker-filter-type-$kind'),
            matching: find.text(name),
          ),
          findsOneWidget,
          reason: kind,
        );
      }
      expect(ticked('tracker-filter-type-idea'), isFalse);
      expect(
        find.descendant(
          of: key('tracker-filter-type-idea'),
          matching: find.text('idea'),
        ),
        findsOneWidget,
        reason: 'the key itself, the project has no type of it',
      );

      await press(tester, 'tracker-filter-type-idea');
      expect(window.layout.trackerHiddenTypes, isEmpty);
      expect(find.textContaining('Someday'), findsOneWidget);
      expect(
        key('tracker-filter-type-idea'),
        findsNothing,
        reason: 'shown again, a key the project does not offer goes',
      );
    });

    blockTest('each tag says its count in its block', (tester) async {
      final items = [
        task(1, 'One', tags: ['db']),
        task(2, 'Two', status: 'working', tags: ['db', 'ui']),
        task(3, 'Three', status: 'deferred', tags: ['ui']),
        task(
          4,
          'Four',
          status: 'done',
          closed: '2026-11-20 10:00',
          tags: ['db'],
        ),
      ];
      final archived = [
        archivedTask(5, tags: ['db']),
        archivedTask(6),
      ];
      String count(String item) =>
          tester.widget<Text>(key('$item-count')).data!;

      await trackerShown(
        tester,
        items,
        links: tabLinks([]),
        archived: archived,
      );
      await press(tester, 'tracker-filter');
      expect(key('tracker-filter-type-feature-count'), findsNothing);
      expect(count('tracker-filter-tag-db'), '1', reason: 'the open one');
      expect(key('tracker-filter-tag-ui'), findsNothing, reason: 'none open');
    });

    blockTest('the Archive counts its tags over the closed and the archived', (
      tester,
    ) async {
      await trackerShown(
        tester,
        [
          task(1, 'One', tags: ['db']),
          task(
            4,
            'Four',
            status: 'done',
            closed: '2026-11-20 10:00',
            tags: ['db', 'ui'],
          ),
        ],
        links: tabLinks([]),
        archived: [
          archivedTask(5, tags: ['db']),
          archivedTask(6),
        ],
        shelf: TrackerShelf.archive,
      );
      String count(String item) =>
          tester.widget<Text>(key('$item-count')).data!;
      await press(tester, 'tracker-filter@archive');
      expect(count('tracker-filter-tag-db'), '2');
      expect(count('tracker-filter-tag-ui'), '1');
      expect(
        tester.getTopLeft(key('tracker-filter-tag-db')).dy,
        lessThan(tester.getTopLeft(key('tracker-filter-tag-ui')).dy),
        reason: 'the more carried first',
      );
    });

    // «последние первыми», «надо сделать отдельную кнопку для сортировки»,
    // «сделай меню для кнопки» (the owner, task 136): the Archive's own
    // button opens a menu of both orders, the one in use ticked.
    blockTest('the Archive\'s order button offers both orders, the one in '
        'use ticked', (tester) async {
      await trackerShown(
        tester,
        [task(4, 'Four', status: 'done', closed: '2026-12-02T10:00:00+05:00')],
        links: tabLinks([]),
        archived: [archivedTask(5), archivedTask(6)],
        shelf: TrackerShelf.archive,
      );
      List<String> shown() {
        final titles = ['Four', 'Old 5', 'Old 6'];
        return titles..sort(
          (a, b) => tester
              .getTopLeft(find.text(a))
              .dy
              .compareTo(tester.getTopLeft(find.text(b)).dy),
        );
      }

      const button = 'tracker-row-order@archive';
      const closed = 'tracker-row-order-closed';
      const number = 'tracker-row-order-number';
      Color? sign() => tester
          .widget<AgentMark>(
            find.descendant(of: key(button), matching: find.byType(AgentMark)),
          )
          .color;
      final lit = Theme.of(tester.element(key(button))).colorScheme.primary;

      expect(shown(), ['Four', 'Old 6', 'Old 5'], reason: 'the latest first');
      expect(
        tester.getCenter(key(button)).dx,
        lessThan(tester.getCenter(key('tracker-filter@archive')).dx),
        reason: 'before the funnel',
      );
      expect(sign(), isNull);
      expect(find.byTooltip(_en.trackerArchiveOrderTip), findsOneWidget);
      expect(
        (
          _ru.trackerArchiveOrderTip,
          _ru.trackerArchiveOrder('closed'),
          _ru.trackerArchiveOrder('number'),
        ),
        ('Порядок', 'По времени завершения', 'По номеру'),
      );
      expect(key(closed), findsNothing);

      await press(tester, button);
      expect(
        find.descendant(
          of: key(closed),
          matching: find.text(_en.trackerArchiveOrder('closed')),
        ),
        findsOneWidget,
      );
      expect(ticked(closed), isTrue);
      expect(ticked(number), isFalse);
      expect(
        tester.getTopLeft(key(closed)).dy,
        lessThan(tester.getTopLeft(key(number)).dy),
      );

      await press(tester, number);
      expect(key(number), findsNothing, reason: 'the menu closes');
      expect(window.layout.trackerArchiveByNumber, {project});
      expect(shown(), ['Old 6', 'Old 5', 'Four']);
      expect(sign(), lit, reason: 'not the usual order');

      await press(tester, button);
      expect(ticked(number), isTrue);
      expect(ticked(closed), isFalse);
      await press(tester, closed);
      expect(window.layout.trackerArchiveByNumber, isEmpty);
      expect(shown(), ['Four', 'Old 6', 'Old 5']);
      expect(sign(), isNull);

      await press(tester, 'tracker-filter@archive');
      expect(key('tracker-filter-type-feature'), findsOneWidget);
      expect(
        key(closed),
        findsNothing,
        reason: 'the funnel keeps no order (task 136)',
      );
    });

    // The order by a date field (task 425): «По каждому полю даты: свой
    // пункт в меню порядка» (the owner, 2026-12-22).
    final posts = {
      'origin': 'project',
      'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
      'types': [
        trackerTypeJson(
          'post',
          name: 'Post',
          fields: [
            trackerFieldJson('day', 'date', name: 'День выхода', important: true),
            trackerFieldJson('time', 'text', name: 'Час'),
            trackerFieldJson('linkedin-day', 'date', name: 'День LinkedIn'),
          ],
        ),
        trackerTypeJson(
          'news',
          name: 'News',
          fields: [trackerFieldJson('day', 'date', name: 'Day')],
        ),
        trackerTypeJson('feature', name: 'Feature'),
      ],
      'default_type': 'feature',
    };

    blockTest('the order button shows only where a date field is', (
      tester,
    ) async {
      await trackerShown(tester, [task(1, 'Plain')], links: tabLinks([]));
      expect(key('tracker-filter'), findsOneWidget);
      expect(key('tracker-row-order'), findsNothing, reason: 'no date field');
      expect(find.byType(TrackerRowOrderButton), findsNothing);
    });

    blockTest('a block of posts has the order button', (tester) async {
      await trackerShown(
        tester,
        [task(1, 'Out', type: 'post'), task(2, 'Plain', type: 'feature')],
        links: tabLinks([]),
        workflow: posts,
      );
      expect(key('tracker-row-order'), findsOneWidget);
      expect(
        tester.getCenter(key('tracker-row-order')).dx,
        lessThan(tester.getCenter(key('tracker-filter')).dx),
        reason: 'before the funnel, as the Archive\'s',
      );
    });

    blockTest('a block of no date field has none, the Archive has its own', (
      tester,
    ) async {
      await trackerShown(
        tester,
        [task(2, 'Plain', type: 'feature')],
        links: tabLinks([]),
        workflow: posts,
        archived: [archivedTask(5)],
        shelf: TrackerShelf.archive,
      );
      expect(key('tracker-row-order@archive'), findsOneWidget);
      await press(tester, 'tracker-row-order@archive');
      expect(key('tracker-row-order-closed'), findsOneWidget);
      expect(key('tracker-row-order-number'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'tracker-row-order-day-',
              ),
        ),
        findsNothing,
        reason: 'no task of its with a date field',
      );
    });

    blockTest('menu items are named as the type file names the field', (
      tester,
    ) async {
      await trackerShown(
        tester,
        [
          task(1, 'Later', type: 'post', fields: {'day': '2099-01-02'}),
          task(2, 'Sooner', type: 'post', fields: {'day': '2099-01-01'}),
          task(3, 'Plain', type: 'feature'),
          task(4, 'Newsy', type: 'news'),
        ],
        links: tabLinks([]),
        workflow: posts,
      );
      List<String> shown() {
        final titles = ['Later', 'Sooner', 'Plain', 'Newsy'];
        return titles..sort(
          (a, b) => tester
              .getTopLeft(find.text(a))
              .dy
              .compareTo(tester.getTopLeft(find.text(b)).dy),
        );
      }

      Color? sign() => tester
          .widget<AgentMark>(
            find.descendant(
              of: key('tracker-row-order'),
              matching: find.byType(AgentMark),
            ),
          )
          .color;
      final lit = Theme.of(tester.element(key('tracker-row-order')))
          .colorScheme
          .primary;
      expect(shown(), ['Later', 'Sooner', 'Plain', 'Newsy']);
      expect(sign(), isNull);

      await press(tester, 'tracker-row-order');
      String said(String item) => tester
          .widget<Text>(
            find.descendant(of: key(item), matching: find.byType(Text)),
          )
          .data!;
      expect(
        said('tracker-row-order-number'),
        _en.trackerArchiveOrder('number'),
      );
      expect(key('tracker-row-order-closed'), findsNothing, reason: 'Archive');
      expect(said('tracker-row-order-day-day'), 'День выхода');
      expect(said('tracker-row-order-day-linkedin-day'), 'День LinkedIn');
      expect(
        tester.getTopLeft(key('tracker-row-order-number')).dy,
        lessThan(tester.getTopLeft(key('tracker-row-order-day-day')).dy),
      );
      expect(
        tester.getTopLeft(key('tracker-row-order-day-day')).dy,
        lessThan(
          tester.getTopLeft(key('tracker-row-order-day-linkedin-day')).dy,
        ),
      );
      expect(ticked('tracker-row-order-number'), isTrue);
      expect(ticked('tracker-row-order-day-day'), isFalse);

      await press(tester, 'tracker-row-order-day-day');
      expect(key('tracker-row-order-day-day'), findsNothing, reason: 'closed');
      expect(window.layout.trackerRowOrder, {project: 'day'});
      expect(shown(), ['Sooner', 'Later', 'Plain', 'Newsy']);
      expect(sign(), lit, reason: 'not the usual order');

      await press(tester, 'tracker-row-order');
      expect(ticked('tracker-row-order-day-day'), isTrue);
      await press(tester, 'tracker-row-order-number');
      expect(window.layout.trackerRowOrder, isEmpty);
      expect(shown(), ['Later', 'Sooner', 'Plain', 'Newsy']);

      // A key chosen that no type has now keeps its item, by its key.
      window.setTrackerRowOrder(project, 'gone');
      await tester.pumpAndSettle();
      await press(tester, 'tracker-row-order');
      expect(said('tracker-row-order-day-gone'), 'gone');
      expect(ticked('tracker-row-order-day-gone'), isTrue);
    });

    // Task 448: the last post gone to another block, its field is named, not
    // keyed.
    blockTest('a field chosen that no task here has keeps its name', (
      tester,
    ) async {
      window.setTrackerRowOrder(project, 'linkedin-day');
      await trackerShown(
        tester,
        [task(3, 'Plain', type: 'feature')],
        links: tabLinks([]),
        workflow: posts,
      );
      await press(tester, 'tracker-row-order');
      expect(
        find.descendant(
          of: key('tracker-row-order-day-linkedin-day'),
          matching: find.text('День LinkedIn'),
        ),
        findsOneWidget,
      );
    });

    // The filter by a date field (task 425): «группа на каждое поле даты
    // типов блока, под названием поля».
    blockTest('one date field is a group', (tester) async {
      final soon = DateTime.now().add(const Duration(days: 3));
      String wire(DateTime day) =>
          '${day.year}-${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}';
      await trackerShown(
        tester,
        [
          task(1, 'Gone by', type: 'news', fields: {'day': '2020-01-01'}),
          task(2, 'Soon', type: 'news', fields: {'day': wire(soon)}),
          task(3, 'Plain', type: 'feature'),
        ],
        links: tabLinks([]),
        workflow: {
          ...posts,
          'types': [
            trackerTypeJson(
              'news',
              name: 'News',
              fields: [trackerFieldJson('day', 'date', name: 'Day')],
            ),
            trackerTypeJson('feature', name: 'Feature'),
          ],
        },
      );
      Color? funnel() => tester
          .widget<AgentMark>(
            find.descendant(
              of: key('tracker-filter'),
              matching: find.byType(AgentMark),
            ),
          )
          .color;
      expect(funnel(), isNull);
      await press(tester, 'tracker-filter');
      expect(
        find.descendant(
          of: key('tracker-filter-periods-day'),
          matching: find.text('Day'),
        ),
        findsOneWidget,
        reason: 'under the name of the field',
      );
      expect(find.byType(SubmenuButton), findsNothing);
      for (final period in TrackerDatePeriod.values) {
        final item = 'tracker-filter-period-day-${period.name}';
        expect(ticked(item), isTrue, reason: item);
        expect(
          find.descendant(
            of: key(item),
            matching: find.text(_en.trackerDatePeriod(period.name)),
          ),
          findsOneWidget,
          reason: item,
        );
      }
      // Each period says how many of the block's tasks it holds, as a tag
      // does: «Без даты» the task of a type with no such field too.
      String count(String item) =>
          tester.widget<Text>(key('$item-count')).data!;
      expect(
        [
          for (final period in TrackerDatePeriod.values)
            count('tracker-filter-period-day-${period.name}'),
        ],
        ['1', '0', '1', '0', '1'],
      );
      expect(
        [
          for (final period in TrackerDatePeriod.values)
            _ru.trackerDatePeriod(period.name),
        ],
        ['Раньше', 'Сегодня', 'В ближайшие 7 дней', 'Позже', 'Без даты'],
      );
      expect(
        tester.getTopLeft(key('tracker-filter-type-feature')).dy,
        lessThan(tester.getTopLeft(key('tracker-filter-periods-day')).dy),
        reason: 'after the kinds',
      );

      await press(tester, 'tracker-filter-period-day-before');
      expect(
        key('tracker-filter-period-day-before'),
        findsOneWidget,
        reason: 'the menu stays open',
      );
      expect(ticked('tracker-filter-period-day-before'), isFalse);
      expect(window.layout.trackerHiddenPeriods, {
        project: {
          'day': {TrackerDatePeriod.before},
        },
      });
      expect(find.text('Gone by'), findsNothing);
      expect(find.text('Soon'), findsOneWidget);
      expect(find.text('Plain'), findsOneWidget);
      await press(tester, 'tracker-filter-period-day-none');
      expect(find.text('Plain'), findsNothing, reason: 'no day of it');
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(funnel(), isNotNull, reason: 'lit while it hides');

      // The cross shows them all again.
      window.setTrackerFilterUsual(project);
      await tester.pumpAndSettle();
      expect(window.layout.trackerHiddenPeriods, isEmpty);
      expect(find.text('Gone by'), findsOneWidget);
    });

    blockTest('two date fields are submenus', (tester) async {
      await trackerShown(
        tester,
        [
          task(1, 'Out', type: 'post', fields: {'day': '2020-01-01'}),
        ],
        links: tabLinks([]),
        workflow: posts,
      );
      await press(tester, 'tracker-filter');
      expect(find.byType(SubmenuButton), findsNWidgets(2));
      expect(key('tracker-filter-period-day-before'), findsNothing);
      expect(
        tester.getTopLeft(key('tracker-filter-periods-day')).dy,
        lessThan(
          tester.getTopLeft(key('tracker-filter-periods-linkedin-day')).dy,
        ),
      );
      await press(tester, 'tracker-filter-periods-linkedin-day');
      expect(key('tracker-filter-period-linkedin-day-before'), findsOneWidget);
      await press(tester, 'tracker-filter-period-linkedin-day-later');
      expect(window.layout.trackerHiddenPeriods, {
        project: {
          'linkedin-day': {TrackerDatePeriod.later},
        },
      });
      expect(find.text('Out'), findsOneWidget, reason: 'no LinkedIn day');
    });

    blockTest('one key of two types is one group', (tester) async {
      await trackerShown(
        tester,
        [task(1, 'Out', type: 'post'), task(2, 'Newsy', type: 'news')],
        links: tabLinks([]),
        workflow: posts,
      );
      await press(tester, 'tracker-filter');
      expect(key('tracker-filter-periods-day'), findsOneWidget);
      expect(
        find.descendant(
          of: key('tracker-filter-periods-day'),
          matching: find.text('День выхода'),
        ),
        findsOneWidget,
        reason: 'named as the first type in the project names it',
      );
      expect(find.text('Day'), findsNothing);
      expect(find.byType(SubmenuButton), findsNWidgets(2));
    });

    blockTest("the Archive's funnel has no period group", (tester) async {
      await trackerShown(
        tester,
        [
          task(
            4,
            'Four',
            type: 'post',
            status: 'done',
            closed: '2026-12-02 10:00',
          ),
        ],
        links: tabLinks([]),
        workflow: posts,
        archived: [archivedTask(5)],
        shelf: TrackerShelf.archive,
      );
      await press(tester, 'tracker-filter@archive');
      expect(key('tracker-filter-type-post'), findsOneWidget);
      expect(key('tracker-filter-periods-day'), findsNothing);
      expect(find.byType(SubmenuButton), findsNothing);
    });

    blockTest('the funnel lights while the choice is not the usual one', (
      tester,
    ) async {
      await trackerShown(tester, [task(1, 'Plain')], links: tabLinks([]));
      Color? funnel() => tester
          .widget<AgentMark>(
            find.descendant(
              of: key('tracker-filter'),
              matching: find.byType(AgentMark),
            ),
          )
          .color;
      final lit = Theme.of(tester.element(key('tracker-filter')))
          .colorScheme
          .primary;

      expect(funnel(), isNull);
      window.setTrackerTypeHidden(project, null, hidden: true);
      await tester.pumpAndSettle();
      expect(funnel(), lit, reason: 'a kind hidden');

      window.setTrackerTypeHidden(project, null, hidden: false);
      bookOf(tester).setSearch(project, 'plain');
      await tester.pumpAndSettle();
      expect(funnel(), isNull, reason: 'the search line says its own words');
      expect(key('tracker-filter-reset'), findsOneWidget);

      bookOf(tester).setTags(project, {'db'});
      await tester.pumpAndSettle();
      expect(funnel(), lit, reason: 'a tag ticked');
      // Another block's filter is not this one's.
      bookOf(tester).setTags(project, {});
      bookOf(tester).setTags(project, {'db'}, shelf: TrackerShelf.archive);
      await tester.pumpAndSettle();
      expect(funnel(), isNull, reason: 'the Archive\'s tag');
    });

    blockTest('the head says 2 hidden and the cross brings the usual choice '
        'back', (tester) async {
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      window.setTrackerTypeHidden(
        TrackerShelf.archive.keyOf(project),
        TrackerTypeKey.debt,
        hidden: true,
      );
      await trackerShown(tester, [
        task(1, 'Crash', type: 'bug'),
        task(2, 'Hang', type: 'bug'),
        task(3, 'Plain', type: 'feature'),
      ], links: tabLinks([]));
      final open = _en.trackerShelfBlockProjectCount('backlog', name, 3);

      expect(find.text(open), findsOneWidget);
      expect(
        find.text(_en.trackerBlockHidden(2)),
        findsOneWidget,
        reason: 'a hidden kind is still open work',
      );
      expect(_en.trackerBlockHidden(2), '· 2 hidden');
      expect(_ru.trackerBlockHidden(2), '· скрыто 2');
      expect(find.byTooltip(_en.trackerFilterReset), findsOneWidget);
      expect(
        (_en.trackerFilterReset, _ru.trackerFilterReset),
        ('Back to the usual filter', 'Вернуть обычный фильтр'),
      );

      bookOf(tester).setTags(project, {'db'});
      bookOf(tester).setSearch(project, 'plain');
      await tester.pumpAndSettle();
      expect(find.text(_en.trackerBlockHidden(3)), findsOneWidget);

      await press(tester, 'tracker-filter-reset');
      expect(window.layout.trackerHiddenTypes, {
        '$project@archive': {TrackerTypeKey.debt},
      }, reason: 'the Archive keeps its own');
      expect(bookOf(tester).tags(project), isEmpty);
      expect(bookOf(tester).search(project), '');
      expect(find.text(open), findsOneWidget);
      expect(key('tracker-filter-reset'), findsNothing);
      expect(key('tracker-search-field'), findsNothing);
      expect(find.textContaining('Crash'), findsOneWidget);
    });

    blockTest('the search line finds #12 and words and Esc clears it', (
      tester,
    ) async {
      await trackerShown(tester, [
        task(12, 'Crash on start'),
        task(3, 'Plain thing'),
      ], links: tabLinks([]));
      final field = key('tracker-search-field');

      expect(field, findsNothing);
      expect(find.byTooltip(_en.trackerSearchTip), findsOneWidget);
      expect((_en.trackerSearchTip, _ru.trackerSearchTip), ('Search', 'Поиск'));
      await press(tester, 'tracker-search');
      expect(field, findsOneWidget);
      expect(find.text(_en.trackerSearchHint), findsOneWidget);
      expect(
        (_en.trackerSearchHint, _ru.trackerSearchHint),
        ('Number or words', 'Номер или слова'),
      );

      await tester.enterText(field, '#12');
      await tester.pumpAndSettle();
      expect(find.textContaining('Crash'), findsOneWidget);
      expect(find.textContaining('Plain'), findsNothing);
      expect(bookOf(tester).search(project), '#12');

      await tester.enterText(field, 'PLAIN');
      await tester.pumpAndSettle();
      expect(find.textContaining('Crash'), findsNothing);
      expect(find.textContaining('Plain'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(bookOf(tester).search(project), '');
      expect(find.textContaining('Crash'), findsOneWidget);
      expect(find.textContaining('Plain'), findsOneWidget);
    });

    // Task 521: the line of a folded block is out of sight, and the
    // magnifier closed it there, the words typed gone with it.
    blockTest('the magnifier of a folded block opens it, the words kept', (
      tester,
    ) async {
      final fold = ValueNotifier(false);
      addTearDown(fold.dispose);
      await trackerShown(
        tester,
        [task(12, 'Crash on start'), task(3, 'Plain thing')],
        links: tabLinks([]),
        fold: fold,
      );
      final field = key('tracker-search-field');
      bool typing() => tester
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus;

      await press(tester, 'tracker-search');
      await tester.enterText(field, 'crash');
      await tester.pumpAndSettle();
      expect(typing(), isTrue);

      // Opened by its heading, the line leaves the keys where they are.
      fold.value = true;
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      fold.value = false;
      await tester.pumpAndSettle();
      expect(typing(), isFalse);

      fold.value = true;
      await tester.pumpAndSettle();
      await press(tester, 'tracker-search');
      expect(fold.value, isFalse);
      expect(find.widgetWithText(TextField, 'crash'), findsOneWidget);
      expect(typing(), isTrue);
      expect(find.textContaining('Plain'), findsNothing);

      // Open, the magnifier closes the line, as ever.
      await press(tester, 'tracker-search');
      expect(field, findsNothing);
      expect(bookOf(tester).search(project), '');
    });

    blockTest('a tag pressed on a row ticks only it in the menu', (
      tester,
    ) async {
      await trackerShown(tester, [
        task(1, 'Both', tags: ['db', 'ui']),
        task(2, 'Face', tags: ['ui']),
      ], links: tabLinks([]));

      await press(tester, 'tracker-tag-1-db');
      expect(bookOf(tester).tags(project), {'db'});

      await press(tester, 'tracker-filter');
      expect(ticked('tracker-filter-tag-db'), isTrue);
      expect(ticked('tracker-filter-tag-ui'), isFalse);
    });

    blockTest('the no-kind flag stands only while a typeless task shows', (
      tester,
    ) async {
      final items = [
        task(1, 'Made', type: 'feature'),
        task(2, 'Old one', status: 'deferred'),
        task(3, 'Later', status: 'deferred', type: 'bug'),
      ];
      await trackerShown(tester, items, links: tabLinks([]));
      expect(
        (_en.trackerTypeNone, _ru.trackerTypeNone),
        ('No kind', 'Без типа'),
      );

      await press(tester, 'tracker-filter');
      expect(
        key('tracker-filter-type-none'),
        findsNothing,
        reason: 'the typeless one is the Deferred\'s',
      );

      await trackerShown(
        tester,
        items,
        links: tabLinks([]),
        shelf: TrackerShelf.deferred,
      );
      await press(tester, 'tracker-filter@deferred');
      expect(key('tracker-filter-type-none'), findsOneWidget);
      expect(ticked('tracker-filter-type-none'), isTrue);
      await press(tester, 'tracker-filter-type-none');
      expect(window.layout.trackerHiddenTypes, {
        '$project@deferred': {null},
      });
      expect(
        key('tracker-filter-type-none'),
        findsOneWidget,
        reason: 'hidden, it stays to be shown again',
      );
      expect(ticked('tracker-filter-type-none'), isFalse);
    });

    blockTest('the menu has no Archive or Deferred', (tester) async {
      await trackerShown(
        tester,
        [task(1, 'Loose'), task(2, 'Later', status: 'deferred')],
        withMenu: true,
        links: tabLinks([]),
      );

      await tester.tap(find.byKey(const Key('block-menu-trackerBacklog')));
      await tester.pumpAndSettle();
      expect(ownMenuItems(tester), ['backlog-new-epic']);
    });

    blockTest('every task hidden says the filter hides every task', (
      tester,
    ) async {
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      await trackerShown(tester, [
        task(1, 'Crash', type: 'bug'),
      ], links: tabLinks([]));

      expect(find.text(_en.trackerAllHidden), findsOneWidget);
      expect(
        (_en.trackerAllHidden, _ru.trackerAllHidden),
        ('Every task is hidden by the filter', 'Все задачи спрятаны фильтром'),
      );
      expect(
        find.text(_en.trackerShelfBlockProjectCount('backlog', name, 1)),
        findsOneWidget,
      );
      expect(find.text(_en.trackerBlockHidden(1)), findsOneWidget);
    });
  });

  // «Новая задача на виду» of
  // `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`: a new
  // task the filter hides is said under the heading, with «Show» (task 82,
  // Review Focus 5 of its plan).
  group('a new task the filter hides (task 82)', () {
    Finder key(String key) => find.byKey(ValueKey(key));
    TrackerBook bookOf(WidgetTester tester) =>
        tester.widget<TrackerRows>(find.byType(TrackerRows)).book;

    /// The window adds [fresh], of [type], after [items], as its new task's
    /// tab does: the helper answers the list with it and its number.
    Future<void> addTask(
      WidgetTester tester,
      FakeHelper helper,
      List<Map<String, Object?>> items,
      Map<String, Object?> fresh,
      TrackerTypeKey type,
    ) async {
      helper.reply('tracker_change', {
        'project': project,
        'exists': true,
        'revision': fresh['number'],
        'items': [...items, fresh],
        'aliases': <String, Object?>{},
        'notes': null,
        'made': fresh['number'],
      });
      await tester.runAsync(
        () => bookOf(tester).add(
          project,
          TrackerAddTask(title: fresh['title']! as String, type: type),
        ),
      );
      await tester.pumpAndSettle();
    }

    blockTest('a new task the filter hides is said under the head and Show '
        'brings it', (tester) async {
      final items = [task(1, 'One', type: 'feature')];
      final helper = await trackerShown(tester, items, links: tabLinks([]));
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      bookOf(tester).setSearch(project, 'One');
      await tester.pumpAndSettle();

      await addTask(
        tester,
        helper,
        items,
        task(2, 'Fresh', type: 'bug'),
        TrackerTypeKey.bug,
      );

      expect(find.textContaining('Fresh'), findsNothing);
      expect(find.text(_en.trackerNewHidden(2)), findsOneWidget);
      expect(
        (_en.trackerNewHidden(2), _ru.trackerNewHidden(2)),
        ('#2 is hidden by the filter', '#2 спрятана фильтром'),
      );
      expect((_en.trackerNewShow, _ru.trackerNewShow), ('Show', 'Показать'));
      expect(
        tester.getTopLeft(key('tracker-new-hidden')).dy,
        lessThan(tester.getTopLeft(key('tracker-row-1')).dy),
        reason: 'under the heading, over the rows',
      );

      await tester.tap(key('tracker-new-show'));
      await tester.pumpAndSettle();

      expect(key('tracker-new-hidden'), findsNothing);
      expect(window.layout.trackerHiddenTypes[project] ?? const {}, isEmpty);
      expect(bookOf(tester).search(project), '');
      expect(find.textContaining('Fresh'), findsOneWidget);
    });

    // A new task of a led epic stands in In progress with it, where no
    // filter hides (task 168): the Backlog says nothing of it.
    blockTest("a new task of another block's epic is not this block's to "
        'say', (tester) async {
      final items = [
        task(1, 'One', type: 'feature'),
        {
          ...task(8, 'Big'),
          'is_epic': true,
          'status': null,
          'type': null,
          'session': 'claude abc',
        },
      ];
      final helper = await trackerShown(tester, items, links: tabLinks([]));
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      await tester.pumpAndSettle();

      await addTask(tester, helper, items, {
        ...task(2, 'Fresh', type: 'bug'),
        'epic': 8,
        'folder': '8/2',
      }, TrackerTypeKey.bug);

      expect(key('tracker-new-hidden'), findsNothing);
      expect(find.text(_en.trackerNewHidden(2)), findsNothing);
    });

    blockTest('the line goes with the next filter change or the next new '
        'task', (tester) async {
      final items = [task(1, 'One', type: 'feature')];
      final helper = await trackerShown(tester, items, links: tabLinks([]));
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      await tester.pumpAndSettle();

      final fresh = task(2, 'Fresh', type: 'bug');
      await addTask(tester, helper, items, fresh, TrackerTypeKey.bug);
      expect(find.text(_en.trackerNewHidden(2)), findsOneWidget);

      // Another kind hidden: the line goes, the task still hidden.
      window.setTrackerTypeHidden(project, TrackerTypeKey.debt, hidden: true);
      await tester.pumpAndSettle();
      expect(key('tracker-new-hidden'), findsNothing);
      expect(bookOf(tester).justAdded(project), isNull);
      expect(find.textContaining('Fresh'), findsNothing);

      final two = [...items, fresh];
      final later = task(3, 'Later', type: 'bug');
      await addTask(tester, helper, two, later, TrackerTypeKey.bug);
      expect(find.text(_en.trackerNewHidden(3)), findsOneWidget);

      // The next new task, shown: the line goes.
      await addTask(
        tester,
        helper,
        [...two, later],
        task(4, 'Plain', type: 'feature'),
        TrackerTypeKey.feature,
      );
      expect(key('tracker-new-hidden'), findsNothing);
      expect(find.textContaining('Plain'), findsOneWidget);
    });
  });
}
