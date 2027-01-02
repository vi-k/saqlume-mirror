import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter/widgets.dart' show Size, ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/changes/task_changes_view.dart';
import 'package:saqlume/console/console_view.dart';
import 'package:saqlume/console/conversation_view.dart';
import 'package:saqlume/console/shell_view.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/dashboard/alerts/alerts_page.dart';
import 'package:saqlume/dashboard/overview/overview_page.dart';
import 'package:saqlume/dashboard/project/project_page.dart';
import 'package:saqlume/dashboard/settings/settings_page.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_view.dart';
import 'package:saqlume/tracker/tracker_analytics_view.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_new_view.dart';
import 'package:saqlume/tracker/tracker_task_view.dart';
import 'package:saqlume/tracker/tracker_working_view.dart';
import 'package:saqlume/window/centre.dart';
import 'package:saqlume/window/file_tabs.dart' show projectPageKey;
import 'package:saqlume/window/image_file_view.dart';
import 'package:saqlume/window/project_page_layout.dart';
import 'package:saqlume/window/window_controller.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/rebuilds.dart';
import '../support/snapshot_fixtures.dart';
import '../support/task_changes_fakes.dart';
import '../support/tracker_sessions_fakes.dart';
import '../support/window_consoles.dart';

const _job = '975e0f1b';

/// Each thing the centre can show, by the name its cases go by.
enum _Shown {
  conversation,
  console,
  file,
  changes,
  task,
  epic,
  project,
  working,
  analytics,
  overview,
  alerts,
  settings,
  terminal,
  picture,
  form,
}

/// What else of the app's own the centre's file builds, and why it has no
/// cases of its own.
const _besides = <String, String>{
  'HtmlPageView': "a page of the native side's, built anew by its own tab",
  'AppSelector': 'it selects',
  'TrackerSelector': 'it selects',
  'CentrePages': 'the centre itself',
  '_Notices': 'over every view: counted in the cases of each',
  '_Notice': 'one of them',
  'FileTabsBar': 'over every view of a session',
  'HeldViewTabs': "on the bar of an epic's page",
  'HistoryDrawer': 'the Conversation stands in it',
  'ContentMeasured': 'around each view',
  'DrawerColoursScope': 'around each view',
  'SessionEndPlace': 'around the console',
  '_SessionBoard': 'under the console',
  'TrackerBoard': 'in it',
  'TrackerHeldCards': "around a task's page",
  '_HeldFile': 'around a file',
  'TabMarks': 'around a file that takes remarks',
  'ProjectShortName': "on a project's page",
  'ProjectTrackerCards': "on a project's page",
  'ConsentPlaque': 'while it asks',
  '_ConsentRequest': 'while it asks',
  'QuitPlaque': 'while it asks',
  'AgentMark': 'on a tab',
};

/// What the centre builds again when the controller or the trackers' book
/// speaks: a word of what it does not show builds nothing (#615). Every
/// widget under it is counted, so a new part of it is watched here without
/// a word, and the clock goes on, as in life.
void main() {
  late FakeHelper helper;
  late AppController controller;
  late WindowController window;
  late WindowConsoles consoles;
  late TrackerBook book;
  late Rebuilds builds;
  late String project;
  late String elsewhere;
  late Set<String> live;
  late Map<String, int> revisions;
  late List<Map<String, Object?>> items;
  var heard = 0;
  // Whether the session has a conversation of its own.
  var talks = false;

  setUp(() {
    talks = false;
    // On the disk: a project's page asks whether its tracker's folder is
    // there.
    final root = Directory.systemTemp.createTempSync('saqlume-rebuilds');
    addTearDown(() => root.deleteSync(recursive: true));
    final dev = root.resolveSymbolicLinksSync();
    project = '$dev/app';
    elsewhere = '$dev/other';
    for (final each in [project, elsewhere]) {
      Directory('$each/.git').createSync(recursive: true);
      Directory('$each/.saqlume/tracker').createSync(recursive: true);
    }
    helper = FakeHelper();
    live = {'claude c-other'};
    revisions = {project: 1, elsewhere: 1};
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    builds = Rebuilds.watch();
    // A text field asks what the clipboard holds as it opens, and is built
    // once by the answer. The engine's came late on a busy Mac, in the count
    // of a case, and the check of 2026-12-29 passed on the second try alone.
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.hasStrings' ? {'value': false} : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  });

  Map<String, Object?> item(int number, {String? epic, bool isEpic = false}) =>
      {
        'number': number,
        'folder': isEpic ? '$number-window' : '$number-feed',
        'is_epic': isEpic,
        'epic': isEpic || epic == null ? null : 20,
        'title': isEpic ? 'The window' : 'The feed',
        'status': 'open',
        'order': 1024 * number,
        'created': '2026-08-20T15:40:00+05:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
        'stage': isEpic ? 'work' : 'build',
      };

  /// A snapshot a moment after the one before it, with new readings of the
  /// machine and of every session, as the helper sends them.
  Map<String, Object?> snapshot({String other = 'working', String? step}) {
    final at = DateTime.parse(fixedCapturedAt)
        .add(Duration(seconds: 5 * heard++))
        .toIso8601String();
    Map<String, Object?> session(String id, String job) => {
      ...agentSessionJson(
        id: id,
        vendor: 'claude',
        conversationId: 'c-$id',
        jobId: job,
        cwd: project,
        cpuCores: heard / 10,
        memoryBytes: 1024 * 1024 * heard,
      ),
      if (talks && id == 'it')
        'conversation': {'key': 'claude:abc', 'length': 2},
      'last_hook_event_at': at,
    };
    return snapshotJson(
        capturedAt: at,
        agents: [
          session('it', _job),
          {
            ...session('other', 'aaaaaaaa'),
            'state': other,
            if (step != null) 'summary': {'now': step, 'at': fixedCapturedAt},
          },
        ],
      )
      ..['trackers'] = [
        for (final MapEntry(:key, :value) in revisions.entries)
          {'project': key, 'revision': value},
      ];
  }

  /// What the helper says of the session's conversation.
  Map<String, Object?> talk() => {
    'key': 'claude:abc',
    'entries': [
      for (final (kind, text) in [('prompt', 'Mend it'), ('answer', 'Mended')])
        {
          'kind': kind,
          'text': text,
          'at': DateTime(2026, 12, 10, 10).toUtc().toIso8601String(),
        },
    ],
  };

  Future<void> open(WidgetTester tester, _Shown what) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    items = [
      item(13),
      item(20, isEpic: true)..['session'] = 'claude c-lead',
      item(21, epic: '20-window')
        ..['folder'] = '20-window/21-feed'
        ..['status'] = 'working'
        ..['session'] = 'claude c-other',
    ];
    helper
      ..replyBy('tracker_list', (payload) {
        final asked = payload['project']! as String;
        return {
          'project': asked,
          'exists': true,
          'revision': revisions[asked],
          'items': asked == project ? items : [item(13)],
          'aliases': <String, Object?>{},
          'notes': null,
          'archive': {
            'version': 'v${revisions[asked]}',
            'epics': <String, Object?>{},
          },
          'workflow': {
            'origin': 'standard',
            'problems': <Object?>[],
            'cycles': {
              'task': [
                {'id': 'build', 'name': 'Build'},
                {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
              ],
              'epic': [
                {'id': 'work', 'name': 'Work'},
              ],
            },
          },
        };
      })
      ..replyBy(
        'tracker_archive',
        (payload) => {
          'version': payload['version'] ?? 'v1',
          'rows': <Object?>[],
          'next': null,
        },
      )
      ..reply('describe_task_changes', summaryJson())
      ..reply('task_changes_files', {
        'files': [changedFile('lib/a.dart', old: 'a1', now: 'a2')],
      })
      ..replyBy('tracker_task', (payload) {
        final epic = what == _Shown.epic;
        return {
          'item': items.firstWhere(
            (each) => each['number'] == (epic ? 20 : 13),
          ),
          'folder':
              '$project/.saqlume/tracker/${epic ? '20-window' : '13-feed'}',
          'body': 'Pictures in the feed, please.',
          'entries': <Object?>[],
        };
      });
    controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () =>
          DateTime.parse(fixedCapturedAt)
              .add(Duration(milliseconds: 5000 * heard)),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    book = TrackerBook(controller)..sessions = fakeSessions(live: live);
    addTearDown(book.dispose);
    consoles = windowConsoles();
    await tester.pumpWidget(
      CentreApp(
        controller: controller,
        consoles: consoles,
        window: window,
        tracker: book,
      ),
    );
    await tester.pumpAndSettle();
    helper.publish(snapshot());
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await book.watch(project);
      await book.watch(elsewhere);
      await pumpEventQueue();
    });

    Future<void> console() async {
      controller.showConsole(_job);
      consoles.conductor.open(_job);
      await tester.pumpAndSettle();
    }

    // The view that says the most of a task: what its holder does now too.
    window.changeProjectPage(
      project,
      (page) => page
          .copyWith(workingView: HeldView.full)
          .withEpicView(20, HeldView.full),
    );
    switch (what) {
      case _Shown.console:
        await console();
        window.setHistoryDrawerOf(
          'job:$_job',
          window.historyDrawerOf('job:$_job').copyWith(full: false),
          turned: true,
        );
      case _Shown.conversation:
        await console();
        window.setHistoryDrawerOf(
          'job:$_job',
          window.historyDrawerOf('job:$_job').copyWith(full: true),
          turned: true,
        );
      case _Shown.file:
        await console();
        final room = Directory.systemTemp.createTempSync('saqlume-rebuilds');
        addTearDown(() => room.deleteSync(recursive: true));
        final file = File('${room.path}/a.md')..writeAsStringSync('# A\n');
        window.openFileTab('job:$_job', file.path);
      case _Shown.changes:
        await console();
        window.openFileTab('job:$_job', trackerChangesTabPath(project, 13));
      case _Shown.task:
        window.openFileTab(
          projectPageKey(project),
          trackerTabPath(project, const TrackerNumber(13)),
        );
        controller.showProject(project);
      case _Shown.epic:
        window.openFileTab(
          projectPageKey(project),
          trackerTabPath(project, const TrackerNumber(20)),
        );
        controller.showProject(project);
      case _Shown.project:
        window.showFileTab(projectPageKey(project), null);
        controller.showProject(project);
      case _Shown.working:
        controller.showProject(project);
        window.changeProjectPage(
          project,
          (page) => page.copyWith(tab: ProjectPageTab.working),
        );
      case _Shown.analytics:
        controller.showProject(project);
        window.changeProjectPage(
          project,
          (page) => page.copyWith(tab: ProjectPageTab.analytics),
        );
      case _Shown.overview:
        controller.openSection(DashboardSection.overview);
      case _Shown.alerts:
        controller.openSection(DashboardSection.alerts);
      case _Shown.settings:
        controller.openSection(DashboardSection.settings);
      case _Shown.terminal:
        final terminal = consoles.conductor.openTerminal(project);
        controller.showTerminal(terminal.id);
      case _Shown.picture:
        await console();
        final picture = File('$project/shot.png')..writeAsBytesSync(const [0]);
        window.openFileTab('job:$_job', picture.path);
      case _Shown.form:
        await console();
        window.openFileTab(
          'job:$_job',
          trackerNewTabPath(project, book.newDraftId()),
        );
    }
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(find.byType(_viewOf(what)), findsOne, reason: 'it is shown');
  }

  Future<Map<Type, int>> after(
    WidgetTester tester,
    void Function() speak,
  ) async {
    builds.clear();
    speak();
    await tester.pump();
    await tester.pump();
    return {...builds.byType};
  }

  /// The book tells what it read of [of], whose revision has moved.
  Future<Map<Type, int>> afterTracker(WidgetTester tester, String of) => tester
      .runAsync(() async {
        revisions[of] = revisions[of]! + 1;
        helper
          ..hold('tracker_list')
          ..publish(snapshot());
        await pumpEventQueue();
      })
      .then((_) async {
        await tester.pump();
        await tester.pump();
        builds.clear();
        await tester.runAsync(() async {
          helper.letGo('tracker_list');
          await pumpEventQueue();
        });
        await tester.pump();
        await tester.pump();
        return {...builds.byType};
      });

  for (final what in _Shown.values) {
    group(what.name, () {
      // The Overview shows the readings themselves: each snapshot is a new
      // page of it.
      final readings = what == _Shown.overview;

      testWidgets('a snapshot of new readings builds '
          '${readings ? 'the page' : 'nothing'}', (tester) async {
        await open(tester, what);
        final built = await after(tester, () => helper.publish(snapshot()));
        if (readings) {
          expect(built[OverviewPage], 1);
          expect(built.keys, isNot(contains(CentrePages)));
        } else {
          expect(built, isEmpty);
        }
      });

      testWidgets("a turn of another session's builds nothing", (tester) async {
        await open(tester, what);
        expect(
          await after(tester, () => helper.publish(snapshot(other: 'idle'))),
          isEmpty,
        );
      }, skip: readings);

      testWidgets("a word of another project's tracker builds nothing", (
        tester,
      ) async {
        await open(tester, what);
        final before = book.list(elsewhere);
        expect(await afterTracker(tester, elsewhere), isEmpty);
        expect(book.list(elsewhere), isNot(same(before)), reason: 'it spoke');
        // The form listens to the book itself, as it did before the centre
        // selected: a word of a tracker's comes seldom.
      }, skip: what == _Shown.form);
    });
  }

  test('every view the centre makes has its cases', () {
    final made = _madeByCentre();
    expect(made, contains('ConsoleView'), reason: 'the source is read');
    final known = {
      for (final what in _Shown.values) '${_viewOf(what)}',
      ..._besides.keys,
    };
    expect(
      made.difference(known),
      isEmpty,
      reason:
          'A new view of the centre goes to _Shown, and its cases count what '
          'it builds; what is no view of its own, to _besides with the reason '
          '(«Подписка на известия» in docs/conventions.md).',
    );
    // In the drawer, which another file makes.
    expect(known.difference(made), {'$ConversationView'});
  });

  group('what is shown is built as it changes', () {
    // «при полностью раскрытой беседе после рестарта saqlume история
    // не загрузилась» (the owner, 2026-11-27): the row of the next snapshot
    // equals the one before it, and the page is to have it all the same.
    testWidgets('conversation: read again with the next snapshot after a read '
        'that failed, and no more once it is read', (tester) async {
      talks = true;
      var refused = true;
      helper
        ..refuseIf(
          'describe_conversation',
          (_) => refused,
          code: 'busy',
          message: 'no',
        )
        ..reply('describe_conversation', talk());
      int reads() => helper.requests
          .where((each) => each.type == 'describe_conversation')
          .length;
      Future<void> next() async {
        await tester.runAsync(() async {
          helper.publish(snapshot());
          await pumpEventQueue();
        });
        await tester.pump();
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
      }

      await open(tester, _Shown.conversation);
      final before = reads();
      expect(before, greaterThan(0));
      expect(find.byType(MdGridView), findsNothing);
      await next();
      expect(reads(), greaterThan(before), reason: 'it failed again');
      refused = false;
      await next();
      expect(
        mdGridDrawn(tester, find.byType(MdGridView).first).join('\n'),
        contains('Mended'),
      );
      final read = reads();
      await next();
      await next();
      expect(reads(), read);
      expect(await after(tester, () => helper.publish(snapshot())), isEmpty);
    });

    testWidgets('conversation: the day going over', (tester) async {
      talks = true;
      helper.reply('describe_conversation', talk());
      var now = DateTime(2026, 12, 10, 23, 59);
      await withClock(Clock(() => now), () async {
        await open(tester, _Shown.conversation);
        String drawn() => [
          for (final page in find.byType(MdGridView).evaluate())
            ...mdGridDrawn(tester, find.byWidget(page.widget)),
        ].join('\n').toLowerCase();
        expect(drawn(), contains('mended'));
        expect(drawn(), isNot(contains('yest.')));
        expect(await after(tester, () => helper.publish(snapshot())), isEmpty);
        now = DateTime(2026, 12, 11, 0, 1);
        await after(tester, () => helper.publish(snapshot()));
        await tester.pumpAndSettle();
        expect(drawn(), contains('yest.'));
      });
    });

    for (final what in [_Shown.epic, _Shown.working]) {
      testWidgets('${what.name}: what the holder of a task does now', (
        tester,
      ) async {
        await open(tester, what);
        expect(
          find.textContaining('Runs the tests', findRichText: true),
          findsNothing,
        );
        await after(
          tester,
          () => helper.publish(snapshot(step: 'Runs the tests')),
        );
        expect(
          find.textContaining('Runs the tests', findRichText: true),
          findsWidgets,
        );
      });

      testWidgets('${what.name}: an archive that cannot be read', (
        tester,
      ) async {
        await open(tester, what);
        final problem = ValueKey('tracker-working-archive-problem:$project');
        expect(find.byKey(problem), findsNothing);
        helper.refuse(
          'tracker_archive',
          code: 'tracker_archive_failed',
          message: 'no',
        );
        await afterTracker(tester, project);
        expect(find.byKey(problem), findsOne);
      });

      testWidgets('${what.name}: the day going over', (tester) async {
        var now = DateTime(2026, 12, 10, 23, 59);
        await withClock(Clock(() => now), () async {
          await open(tester, what);
          expect(
            await after(tester, () => helper.publish(snapshot())),
            isEmpty,
          );
          now = DateTime(2026, 12, 11, 0, 1);
          expect(
            await after(tester, () => helper.publish(snapshot())),
            isNotEmpty,
          );
        });
      });

      testWidgets('${what.name}: the end of a session that heard the owner', (
        tester,
      ) async {
        await open(tester, what);
        items = [
          for (final each in items)
            if (each['number'] == 21)
              {
                ...each,
                'status': 'review',
                'stage': 'acceptance',
                'accepted': 'acceptance',
                'heard': 'claude c-other',
              }
            else
              each,
        ];
        await afterTracker(tester, project);
        expect(find.text('ACCEPTED'), findsOne);
        expect(find.textContaining('1 waiting'), findsNothing);
        live.clear();
        await after(tester, () => helper.publish(snapshot()));
        expect(find.text('ACCEPTED'), findsNothing);
        expect(find.text('REVIEW'), findsOne);
        // The count on the tab of the project's page, over the epic's too.
        expect(find.textContaining('1 waiting', findRichText: true), findsOne);
      });
    }

    testWidgets("task: a new title of the task's own", (tester) async {
      await open(tester, _Shown.task);
      items = [
        for (final each in items)
          if (each['number'] == 13) {...each, 'title': 'Anew'} else each,
      ];
      await afterTracker(tester, project);
      expect(find.textContaining('Anew', findRichText: true), findsWidgets);
    });
  });
}

/// The widget [what] is shown by.
Type _viewOf(_Shown what) => switch (what) {
  _Shown.conversation => ConversationView,
  _Shown.console => ConsoleView,
  _Shown.file => MarkdownView,
  _Shown.changes => TaskChangesView,
  _Shown.task || _Shown.epic => TrackerTaskView,
  _Shown.project => ProjectPage,
  _Shown.working => TrackerWorkingView,
  _Shown.analytics => TrackerAnalyticsView,
  _Shown.overview => OverviewPage,
  _Shown.alerts => AlertsPage,
  _Shown.settings => SettingsPage,
  _Shown.terminal => ShellView,
  _Shown.picture => ImageFileView,
  _Shown.form => TrackerNewView,
};

/// The names of the app's own widgets that the centre's file makes: what
/// [_viewOf] and [_besides] name between them.
Set<String> _madeByCentre() {
  final parents = <String, String>{
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart'))
        for (final found in RegExp(
          r'^(?:(?:final|abstract|base|sealed) )*class (\w+)(?:<[^{]*?>)?'
          r'\s+extends (\w+)',
          multiLine: true,
        ).allMatches(file.readAsStringSync()))
          found[1]!: found[2]!,
  };
  bool isWidget(String name) => switch (parents[name]) {
    null => name.endsWith('Widget') || name == 'ValueListenableBuilder',
    final parent => isWidget(parent),
  };
  final source = File('lib/window/centre.dart')
      .readAsLinesSync()
      .where((line) => !line.trimLeft().startsWith('//'))
      .join('\n');
  return {
    for (final made in RegExp(
      r'(?<![\w.])(_?[A-Z]\w*)(?:<[^()]*?>)?(?:\.(?!of\b|shownOf\b)\w+)?\(',
    ).allMatches(source))
      if (parents.containsKey(made[1]) && isWidget(made[1]!)) made[1]!,
  };
}
