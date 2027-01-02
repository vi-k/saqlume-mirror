import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/console/bottom_terminal.dart';
import 'package:saqlume/console/codex_draft.dart';
import 'package:saqlume/console/console_caret.dart' show ConsoleCaretPainter;
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/console_pty.dart';
import 'package:saqlume/console/console_session.dart';
import 'package:saqlume/console/console_view.dart';
import 'package:saqlume/console/conversation_prompt.dart'
    show codexResumedOnTty, conversationPromptDrafts, promptDraftKey;
import 'package:saqlume/console/drawer_colour.dart' show DrawerColour;
import 'package:saqlume/console/drawer_line.dart' show drawerLineColours;
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/history_list.dart';
import 'package:saqlume/console/job_removal.dart';
import 'package:saqlume/console/project_history.dart';
import 'package:saqlume/console/prompt_drafts.dart';
import 'package:saqlume/console/session_end_card.dart' show SessionEndCard;
import 'package:saqlume/console/session_heading.dart';
import 'package:saqlume/console/session_words.dart' show SessionStatusLine;
import 'package:saqlume/console/shell_terminal.dart';
import 'package:saqlume/console/shell_view.dart';
import 'package:saqlume/core/ipc/routine_calls.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/host_sample.dart' show ThermalLevel;
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/core/model/rule_catalogue.dart' show LoadBands;
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/shortcut.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/core/platform/system_parts.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launch_memory.dart';
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/markdown/md_view.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';
import 'package:saqlume/panel/blocks/git_block.dart';
import 'package:saqlume/panel/blocks/incidents_block.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/session_sections.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/compact_panel.dart';
import 'package:saqlume/project/git_presence.dart';
import 'package:saqlume/project/git_watch.dart';
import 'package:saqlume/project/saqlume_folder.dart'
    show SaqlumeFolderUntracker;
import 'package:saqlume/shared/charts/machine_lanes.dart' show thermalFairWords;
import 'package:saqlume/shared/charts/metric_chart.dart';
import 'package:saqlume/tracker/tracker_analytics_view.dart';
import 'package:saqlume/tracker/tracker_board.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show
        TrackerMode,
        TrackerNumber,
        trackerNewTabOf,
        trackerNewTabPath,
        trackerTabPath;
import 'package:saqlume/tracker/tracker_new_view.dart';
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_push.dart';
import 'package:saqlume/tracker/tracker_saving.dart';
import 'package:saqlume/tracker/tracker_saving_git.dart';
import 'package:saqlume/tracker/tracker_saving_note.dart';
import 'package:saqlume/window/agent_versions.dart';
import 'package:saqlume/window/centre.dart';
import 'package:saqlume/window/code_editors.dart';
import 'package:saqlume/window/file_tabs_bar.dart';
import 'package:saqlume/window/heat_sign.dart';
import 'package:saqlume/window/history_drawer.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/routines_tab_offer.dart';
import 'package:saqlume/window/saqlume_window.dart';
import 'package:saqlume/window/source_tab_offer.dart';
import 'package:saqlume/window/status_bar.dart';
import 'package:saqlume/window/status_bar_limits.dart';
import 'package:saqlume/window/status_bar_row.dart';
import 'package:saqlume/window/stop_switcher.dart';
import 'package:saqlume/window/tab_rail.dart';
import 'package:saqlume/window/tracker_tab_offer.dart';
import 'package:saqlume/window/window_layout.dart';
import 'package:xterm2/xterm.dart' show TerminalStyle, TerminalView;

import '../markdown/md_grid_helpers.dart';
import '../support/action_log_heard.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_launch_store.dart';
import '../support/fake_native_host.dart';
import '../support/real_io.dart';
import '../support/right_fold.dart';
import '../support/snapshot_fixtures.dart';
import '../support/where_it_stands.dart';
import '../support/window_app.dart';
import '../support/window_consoles.dart';

/// How long a carried block is held over a tab's button to open it.
const _tabWait = Duration(milliseconds: 600);

void main() {
  late FakeHelper helper;
  late FakeNativeHost host;
  final words = lookupAppLocalizations(const Locale('en'));

  /// Where each picker the window opened was asked to start.
  final pickedAt = <String?>[];

  setUp(() {
    pickedAt.clear();
    helper = FakeHelper();
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Finder inside(String area, Finder what) =>
      find.descendant(of: find.byKey(Key(area)), matching: what);

  double widthOf(WidgetTester tester, String area) =>
      tester.getSize(find.byKey(Key(area))).width;

  List<Object?> told(String method, String argument) => [
    for (final call in host.calls)
      if (call.method == method) (call.arguments as Map)[argument],
  ];

  /// The owner picks [folder] in every picker, or cancels it with null.
  FolderChooser picks(String? folder) => ({required hidden, startingAt}) async {
    pickedAt.add(startingAt);
    return folder;
  };

  /// The launches of a case with the shared login alone, read: the dialog
  /// has it chosen and asks only the name.
  Future<LaunchController> oneLogin() async {
    final launches = caseLaunches(
      store: FakeLaunchStore(
        const LaunchMemory(seeded: true, logins: [LaunchLogin.shared]).encode(),
      ),
    );
    await launches.load();
    return launches;
  }

  /// «Start» in the dialog.
  Future<void> start(WidgetTester tester) async {
    await tester.tap(find.text(words.newSessionStart));
    await tester.pumpAndSettle();
  }

  /// What the window asked the helper to place, in order.
  List<Object?> placed() => [
    for (final request in helper.requests)
      if (request.type == 'set_session_section') request.payload,
  ];

  testWidgets('the agents on the left, the blocks on the right, the page in '
      'the centre', (tester) async {
    await openWindow(tester, helper, snapshot: snapshotJson());

    expect(
      inside('window-left', find.text(words.sectionAgents)),
      findsOneWidget,
    );
    expect(
      inside('window-right', find.text(words.blockCharts)),
      findsOneWidget,
    );
    expect(inside('window-left', find.text(words.blockCharts)), findsNothing);
    expect(
      inside('window-centre', find.byKey(DashboardSection.overview.key)),
      findsOneWidget,
    );
    expect(widthOf(tester, 'window-left'), 300);
    expect(widthOf(tester, 'window-right'), 300);
  });

  /// The block of [kind] on the side [area].
  Finder blockOn(String area, CompactBlockKind kind) =>
      inside(area, find.byKey(ValueKey('block-drop-${kind.name}')));

  /// «происшествия из панели агентов перенеси отдельным блоком в Здоровье»
  /// (the owner, 2026-11-11). From 2026-11-06 they stood over the agents.
  testWidgets('the incidents stand first in Health, not over the agents', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(incidents: [incidentJson()]),
    );

    expect(inside('window-left', find.byType(IncidentsBlock)), findsNothing);
    final incidents = blockOn('window-right', CompactBlockKind.alerts);
    expect(incidents, findsOneWidget);
    expect(
      tester.getTopLeft(incidents).dy,
      lessThan(
        tester.getTopLeft(blockOn('window-right', CompactBlockKind.charts)).dy,
      ),
    );
  });

  /// «блок можно как и другие переносить и разворачивать» and «при нажатии
  /// на происшествия в статусе открывать блок происшествий» (the owner,
  /// 2026-11-11).
  testWidgets('the incidents carry and fold as any block, and the status '
      'bar opens them', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        settings: settingsJson(
          compactFolded: [blockFold(CompactBlockKind.alerts)],
        ),
        incidents: [incidentJson()],
      ),
    );
    final row = find.byKey(const ValueKey('incident-row-incident-1'));

    expect(find.byKey(const ValueKey('block-carry-alerts')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(IncidentsBlock),
        matching: find.byKey(const ValueKey('block-fold')),
      ),
      findsOneWidget,
    );
    expect(row, findsNothing, reason: 'folded');

    opened.window.openTab(PanelTab.tracker);
    await tester.pumpAndSettle();
    expect(find.byType(IncidentsBlock), findsNothing);

    await tester.tap(find.byKey(const ValueKey('status-bar-incidents-press')));
    await tester.pumpAndSettle();
    expect(opened.window.layout.memoryHere.tab, PanelTab.health);
    expect(row, findsOneWidget, reason: 'opened');
  });

  /// The tab the column of buttons draws open; null while the panel is
  /// folded.
  SidePanel? openTab(WidgetTester tester) =>
      tester.widget<TabRail>(find.byType(TabRail)).open;

  /// The owner's word of 2026-11-06: one panel on the right, a column of
  /// buttons opening its tabs, as in VS Code. See
  /// `docs/records/2026-11-06-right-panel-tabs-design.md`.
  testWidgets('the right panel draws the blocks of the tab open', (
    tester,
  ) async {
    await openWindow(tester, helper, snapshot: snapshotJson());

    expect(openTab(tester), PanelTab.health);
    for (final kind in [
      CompactBlockKind.charts,
      CompactBlockKind.processes,
      CompactBlockKind.devices,
    ]) {
      expect(blockOn('window-right', kind), findsOneWidget, reason: kind.name);
    }
    expect(blockOn('window-right', CompactBlockKind.worktrees), findsNothing);
    expect(
      blockOn('window-right', CompactBlockKind.trackerBacklog),
      findsNothing,
    );
    // The column stands at the window's right edge, past the panel.
    final rail = find.byType(TabRail);
    expect(
      tester.getTopRight(rail).dx,
      tester.getTopRight(find.byType(SaqlumeWindow)).dx,
    );
    expect(
      tester.getTopRight(find.byKey(const Key('window-right'))).dx,
      tester.getTopLeft(rail).dx,
    );

    await tester.tap(find.byKey(const Key('tab-source')));
    await tester.pumpAndSettle();
    expect(openTab(tester), PanelTab.source);
    expect(blockOn('window-right', CompactBlockKind.worktrees), findsOneWidget);
    expect(blockOn('window-right', CompactBlockKind.git), findsOneWidget);
    expect(blockOn('window-right', CompactBlockKind.charts), findsNothing);

    await tester.tap(find.byKey(const Key('tab-tracker')));
    await tester.pumpAndSettle();
    // With no session's console in the centre there is no tracker, and the
    // tab holds no blocks (task 588).
    expect(
      blockOn('window-right', CompactBlockKind.trackerBacklog),
      findsNothing,
    );
    expect(find.byType(TrackerTabOffer), findsOneWidget);
    expect(blockOn('window-right', CompactBlockKind.git), findsNothing);
  });

  /// As in VS Code: the open tab's button folds the panel, and the column
  /// stays to open it again.
  testWidgets('the open tab pressed again folds the panel and the rail '
      'stays', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());

    await tester.tap(find.byKey(const Key('tab-health')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('window-right')), findsNothing);
    expect(find.byKey(const Key('divider-right')), findsNothing);
    expect(openTab(tester), isNull);
    expect(find.byKey(const Key('tab-health')), findsOneWidget);
    expect(
      tester.getTopRight(find.byType(TabRail)).dx,
      tester.getTopRight(find.byType(SaqlumeWindow)).dx,
    );
    expect(WindowLayout.decode(opened.memory.writes.last)!.tabMemory, {
      noProjectPlace: (tab: PanelTab.health, folded: true),
    });
    expect(
      told('setMinimumWindowSize', 'width').last,
      480 + 220 + WindowLayout.dividerWidth + TabRail.width,
    );

    // Another tab's button opens the panel on it.
    await tester.tap(find.byKey(const Key('tab-source')));
    await tester.pumpAndSettle();
    expect(openTab(tester), PanelTab.source);
    expect(widthOf(tester, 'window-right'), 300);
    expect(blockOn('window-right', CompactBlockKind.git), findsOneWidget);
    expect(
      told('setMinimumWindowSize', 'width').last,
      480 + 220 + 260 + 2 * WindowLayout.dividerWidth + TabRail.width,
    );
  });

  /// The owner's word of 2026-11-06 22:35, «вкладку теперь надо будет
  /// хранить отдельно для каждого проекта».
  testWidgets('each project keeps its own tab', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: 'aaaa0001',
      ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'a', vendor: 'claude', jobId: 'aaaa0001'),
          agentSessionJson(
            id: 'session-2',
            name: 'b',
            vendor: 'claude',
            jobId: 'bbbb0002',
          ),
        ],
      ),
      // Each viewer leaves at the Ctrl+Z that lets it go at the end.
      world: FakeConsoleWorld()
        ..folders['aaaa0001'] = '/Users/owner/work/a'
        ..folders['bbbb0002'] = '/Users/owner/work/b'
        ..leavesOnWrite = {'\x1a'},
    );
    await tester.pumpAndSettle();
    expect(opened.window.layout.place, '/Users/owner/work/a');
    expect(openTab(tester), PanelTab.health);

    await tester.tap(find.byKey(const Key('tab-source')));
    await tester.pumpAndSettle();
    expect(openTab(tester), PanelTab.source);

    await hostOpensConsole(tester, 'bbbb0002');
    await tester.pumpAndSettle();
    expect(opened.window.layout.place, '/Users/owner/work/b');
    expect(openTab(tester), PanelTab.health, reason: 'a project never seen');
    expect(blockOn('window-right', CompactBlockKind.charts), findsOneWidget);

    await hostOpensConsole(tester, 'aaaa0001');
    await tester.pumpAndSettle();
    expect(openTab(tester), PanelTab.source);
    expect(blockOn('window-right', CompactBlockKind.git), findsOneWidget);

    // The centre with no project keeps one of its own.
    await hostSays(tester, 'openSection', {'section': 'settings'});
    expect(opened.window.layout.place, noProjectPlace);
    expect(openTab(tester), PanelTab.health);
    expect(WindowLayout.decode(opened.memory.writes.last)!.tabMemory, {
      '/Users/owner/work/a': (tab: PanelTab.source, folded: false),
    });
    await opened.consoles.conductor.releaseAll();
  });

  /// The files open beside a console outlive the window, and go only with
  /// their row, once the helper has said which rows there are. See
  /// `docs/records/2026-11-10-md-viewer-design.md`.
  group('file tabs', () {
    late Directory room;
    setUp(() {
      room = Directory.systemTemp.createTempSync('saqlume-window-tabs');
      addTearDown(() => room.deleteSync(recursive: true));
    });

    Map<String, Object?> oneRow({
      String capturedAt = fixedCapturedAt,
      List<Map<String, Object?>> unloadedSessions = const [],
    }) => snapshotJson(
      capturedAt: capturedAt,
      agents: [
        agentSessionJson(name: 'a', vendor: 'claude', jobId: 'aaaa0001'),
      ],
      unloadedSessions: unloadedSessions,
    );

    /// [fixedCapturedAt] and [seconds] more.
    String later(int seconds) =>
        DateTime.parse(fixedCapturedAt)
            .add(Duration(seconds: seconds))
            .toIso8601String();

    WindowLayout tabbed(Map<String, String> files) {
      var layout = WindowLayout.initial.showing(
        DashboardSection.overview,
        job: 'aaaa0001',
      );
      for (final MapEntry(:key, :value) in files.entries) {
        layout = layout.withFileOpened(key, value);
      }
      return layout;
    }

    testWidgets('tabs come back after a restart', (tester) async {
      final path = '${room.path}/notes.md';
      File(path).writeAsStringSync('# Heading A\n');
      final opened = await openWindow(
        tester,
        helper,
        // The viewer leaves at the Ctrl+Z that lets it go at the end.
        world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
        layout: tabbed({'job:aaaa0001': path}),
        snapshot: oneRow(),
      );
      await settleIo(
        tester,
        () =>
            find.byType(MarkdownView).evaluate().isNotEmpty &&
            mdGridDrawn(
              tester,
              find.byType(MarkdownView),
            ).contains('Heading A'),
      );
      expect(find.byType(FileTabsBar), findsOneWidget);
      expect(find.text('notes.md'), findsOneWidget);
      expect(find.byType(MarkdownView), findsOneWidget);
      expect(opened.window.layout.fileTabs.keys, ['job:aaaa0001']);
      await opened.consoles.conductor.releaseAll();
    });

    // Task 62 of the tracker: «показывать её вкладкой на ряду с консолью,
    // сразу справа от неё. без крестика»; let go, it leaves the console, and
    // the owner on it goes with it to its project's page (tasks 125 and 623: «если активна
    // вкладка Задачи и сессия закрывает задачу, то уходит выделение сессии,
    // а в центре остаётся страница с одной этой задачей»; the tab no longer
    // closes with the session: «при завершении сессией задачи вкладка
    // Задачи закрывается!»).
    group("a session's task", () {
      late String project;
      late String task;
      late String page;
      const job = 'job:aaaa0001';

      setUp(() {
        project = room.resolveSymbolicLinksSync();
        Directory('$project/.saqlume/tracker').createSync(recursive: true);
        task = trackerTabPath(project, TrackerNumber(13));
        page = projectPageKey(project);
      });

      /// The project's page in the centre, on the task's tab.
      WindowLayout reading() => WindowLayout.initial
          .showing(DashboardSection.overview, project: project)
          .withFileOpened(page, task);

      /// The tab shown of the project's page, while it is in the centre.
      String? read(WindowCase opened) =>
          opened.controller.centreProject == project
          ? opened.window.layout.fileTabs[page]?.shown
          : null;

      Map<String, Object?> listOf(
        int revision, {
        String? holder,
        bool routine = false,
        bool another = false,
      }) => {
        'project': project,
        'exists': true,
        'revision': revision,
        'git': 'ok',
        'items': [
          {
            'number': 13,
            'folder': '13-task',
            'is_epic': false,
            'epic': null,
            'title': 'Pinned',
            'status': holder == null ? 'open' : 'working',
            'order': 1024,
            'created': '2026-12-02 10:00',
            'closed': null,
            'session': ?holder,
            if (routine) 'is_routine': true,
            if (routine)
              'routine': {
                'status': 'open',
                'runner': 'agent',
                'rule': 'daily 09:00',
              },
          },
          if (another)
            {
              'number': 14,
              'folder': '14-task',
              'is_epic': false,
              'epic': null,
              'title': 'Linked',
              'status': 'open',
              'order': 2048,
              'created': '2026-12-02 10:00',
              'closed': null,
            },
        ],
        'aliases': <String, Object?>{},
        'notes': null,
      };
      Map<String, Object?> snapshot(int revision, String capturedAt) => {
        ...snapshotJson(
          capturedAt: capturedAt,
          agents: [
            agentSessionJson(
              name: 'a',
              vendor: 'claude',
              jobId: 'aaaa0001',
              conversationId: 'conv-1',
              cwd: project,
            ),
          ],
        ),
        'trackers': [
          {'project': project, 'revision': revision},
        ],
      };

      /// The list at [revision] without 13, its archive at [version].
      Map<String, Object?> archived(int revision, String version) =>
          listOf(revision)
            ..['items'] = const <Object?>[]
            ..['archive'] = {
              'version': version,
              'writable': true,
              'epics': <String, Object?>{},
            };

      /// The archive's index holds 13, done, at the versions [holding].
      void archiveHas13(Set<String> holding) => helper.replyBy(
        'tracker_archive',
        (payload) => {
          'version': payload['version'],
          'rows': [
            if (holding.contains(payload['version']))
              {
                'number': 13,
                'kind': 'task',
                'status': 'done',
                'title': 'Pinned',
                'epic': null,
                'path': '13-task',
                'created': '2026-12-02T10:00:00+05:00',
                'closed': '2026-12-03T10:00:00+05:00',
                'commit': 'c0ffee12',
              },
          ],
          'next': null,
        },
      );

      Future<WindowCase> openOn(
        WidgetTester tester,
        WindowLayout layout, {
        String? holder,
        bool routine = false,
        bool another = false,
      }) async {
        helper.reply(
          'tracker_list',
          listOf(1, holder: holder, routine: routine, another: another),
        );
        final opened = await openWindow(
          tester,
          helper,
          // The viewer leaves at the Ctrl+Z that lets it go at the end.
          world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
          layout: layout,
          snapshot: snapshot(1, fixedCapturedAt),
        );
        await tester.pumpAndSettle();
        return opened;
      }

      /// The close on the bar of the tab whose name is [label].
      Future<void> closeTab(WidgetTester tester, String label) async {
        await tester.tap(
          find.descendant(
            of: find
                .ancestor(
                  of: find.descendant(
                    of: find.byType(FileTabsBar),
                    matching: find.text(label),
                  ),
                  matching: find.byType(InkWell),
                )
                .first,
            matching: find.byType(BlockAction),
          ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
      }

      // Task 637: «открываю задачу по ссылке. она открывается в проекте.
      // потом закрываю её. я хочу вернуть обратно, откуда открыл» (the
      // owner, 2026-12-30), by Control-Tab's stack.
      group('closed goes back by the stack of Control-Tab', () {
        final onConsole = WindowLayout.initial.showing(
          DashboardSection.overview,
          job: 'aaaa0001',
        );

        for (final full in [true, false]) {
          testWidgets('to the ${full ? 'Conversation' : 'console'} its link '
              'was pressed in', (tester) async {
            final opened = await openOn(tester, onConsole);
            opened.window.setHistoryDrawerOf(
              job,
              HistoryDrawerPlace(full: full),
              turned: true,
            );
            await tester.pumpAndSettle();
            opened.consoles.links.trackerItem!(project, TrackerNumber(13));
            await tester.pumpAndSettle();
            expect(read(opened), task);

            await closeTab(tester, '#13');
            expect(opened.controller.centreProject, isNull);
            expect(opened.controller.centreJob, 'aaaa0001');
            expect(opened.window.layout.fileTabs[job]?.shown, isNull);
            expect(opened.window.layout.historyDrawerOf(job).full, full);
            expect(opened.window.layout.fileTabs[page], isNull);
            await opened.consoles.conductor.releaseAll();
          });
        }

        testWidgets('step by step through tasks opened one from another, a '
            'tab open already too', (tester) async {
          final other = trackerTabPath(project, TrackerNumber(14));
          final opened = await openOn(
            tester,
            onConsole.withFileOpened(page, other),
            another: true,
          );
          opened.consoles.links.trackerItem!(project, TrackerNumber(13));
          await tester.pumpAndSettle();
          opened.consoles.links.trackerItem!(project, TrackerNumber(14));
          await tester.pumpAndSettle();
          expect(read(opened), other);

          await closeTab(tester, '#14');
          expect(read(opened), task);
          await closeTab(tester, '#13');
          expect(opened.controller.centreJob, 'aaaa0001');
          await opened.consoles.conductor.releaseAll();
        });

        testWidgets('to the tab shown before it on the same page', (
          tester,
        ) async {
          final notes = '${room.path}/notes.md';
          File(notes).writeAsStringSync('# Notes\n');
          final opened = await openOn(
            tester,
            reading().withFileOpened(page, notes),
          );
          expect(read(opened), notes);
          opened.consoles.links.trackerItem!(project, TrackerNumber(13));
          await tester.pumpAndSettle();
          expect(read(opened), task);

          await closeTab(tester, '#13');
          expect(read(opened), notes);
        });

        testWidgets('past a session that is gone', (tester) async {
          final opened = await openOn(tester, onConsole);
          await hostSays(tester, 'openSection', {'section': 'settings'});
          await tester.pumpAndSettle();
          await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
          await tester.pumpAndSettle();
          opened.consoles.links.trackerItem!(project, TrackerNumber(13));
          await tester.pumpAndSettle();
          opened.consoles.world.ptys.single.leave();
          helper.publish(snapshot(1, later(5))..['agents'] = <Object?>[]);
          await tester.pumpAndSettle();
          expect(read(opened), task);

          await closeTab(tester, '#13');
          expect(opened.controller.centreProject, isNull);
          expect(opened.controller.centreJob, isNull);
          expect(opened.controller.section, DashboardSection.settings);
          await opened.consoles.conductor.releaseAll();
        });

        // The review of task 637: the terminal remembered the session it was
        // shown over, and its end attached a console to the job deleted.
        testWidgets('from a terminal closed after a session deleted, past '
            'that session', (tester) async {
          final opened = await openOn(
            tester,
            WindowLayout.initial.showing(DashboardSection.settings),
          );
          await hostSays(tester, 'newTerminal', {});
          await tester.pumpAndSettle();
          final conductor = opened.consoles.conductor;
          final terminal = conductor.shellTerminals.single;
          await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
          await tester.pumpAndSettle();
          final viewer = opened.consoles.world.ptys.last;
          final host = tester
              .widget<CentrePages>(find.byType(CentrePages))
              .host;
          final removal = host.removeJob('aaaa0001', project: project);
          viewer.leave();
          await tester.pumpAndSettle();
          expect(await removal, isA<JobRemoved>());
          expect(opened.controller.centreTerminal, terminal.id);

          conductor.closeTerminal(terminal.id);
          await tester.pumpAndSettle();
          expect(opened.controller.centreJob, isNull);
          expect(opened.controller.centreTerminal, isNull);
          expect(opened.controller.section, DashboardSection.settings);
          expect(conductor.consoles, isEmpty);
          await tester.pump(const Duration(seconds: 3));
          await conductor.releaseAll();
        });

        // The same review: a command in the terminal under the console keeps
        // the console of a job deleted, and it was gone back to.
        testWidgets('past a session deleted whose bottom terminal runs a '
            'command', (tester) async {
          final opened = await openOn(
            tester,
            WindowLayout.initial.showing(DashboardSection.settings),
          );
          final world = opened.consoles.world;
          final conductor = opened.consoles.conductor;
          opened.consoles.links.trackerItem!(project, TrackerNumber(13));
          await tester.pumpAndSettle();
          await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
          await tester.pumpAndSettle();
          final viewer = world.ptys.last;
          final bottom = conductor.bottomOf(conductor.consoles.single);
          await bottom.start(folder: '/Users/owner', columns: 80, rows: 24);
          final pid = world.ptys.last.pid;
          world.children[pid] = ['flutter'];
          expect(await conductor.readBusyOf(bottom), ['flutter']);
          final host = tester
              .widget<CentrePages>(find.byType(CentrePages))
              .host;
          final removal = host.removeJob('aaaa0001', project: project);
          viewer.leave();
          await tester.pumpAndSettle();
          expect(await removal, isA<JobRemoved>());
          helper.publish(snapshot(1, later(5))..['agents'] = <Object?>[]);
          await tester.pumpAndSettle();
          expect(read(opened), task);
          expect(conductor.consoles, hasLength(1), reason: 'its command runs');

          await closeTab(tester, '#13');
          expect(opened.controller.centreJob, isNull);
          expect(opened.controller.centreProject, isNull);
          expect(opened.controller.section, DashboardSection.settings);
          world.children[pid] = [];
          await conductor.releaseAll();
          await tester.pump(const Duration(seconds: 3));
        });

        testWidgets('to a session the owner does not watch', (tester) async {
          final opened = await openOn(tester, onConsole);
          helper.publish(
            snapshot(1, later(5))
              ..['settings'] = settingsJson(
                mutedSessions: [opened.controller.agentRows.single.id],
              ),
          );
          await tester.pumpAndSettle();
          expect(opened.controller.settings.mutedSessions, isNotEmpty);
          opened.consoles.links.trackerItem!(project, TrackerNumber(13));
          await tester.pumpAndSettle();

          await closeTab(tester, '#13');
          expect(opened.controller.centreJob, 'aaaa0001');
          await opened.consoles.conductor.releaseAll();
        });

        testWidgets('and one not shown changes nothing on the screen', (
          tester,
        ) async {
          final notes = '${room.path}/notes.md';
          File(notes).writeAsStringSync('# Notes\n');
          final opened = await openOn(
            tester,
            onConsole.withFileOpened(page, task),
          );
          opened.controller.showProject(project);
          opened.window.openFileTab(page, notes);
          await tester.pumpAndSettle();
          expect(read(opened), notes);

          await closeTab(tester, '#13');
          expect(read(opened), notes);
          await opened.consoles.conductor.releaseAll();
        });
      });

      // Task 637: «и при закрытии сессии тоже хочу возвращаться назад по
      // стеку Ctrl-Tab», where task 342 showed the project's page. The task
      // open beside its console goes to the project's page (task 234), and
      // is no place to go back to: it was the session's own tab.
      for (final (ends, tab) in [
        (false, false),
        (true, false),
        (false, true),
        (true, true),
      ]) {
        testWidgets('a session deleted${ends ? ', its viewer ended first' : ''}'
            '${tab ? ', a task left open beside it' : ''}: the centre goes '
            'back by the stack', (tester) async {
          final opened = await openOn(
            tester,
            WindowLayout.initial.showing(DashboardSection.settings),
          );
          await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
          await tester.pumpAndSettle();
          if (tab) {
            opened.window.openFileTab(job, task);
            await tester.pumpAndSettle();
            opened.window.showFileTab(job, null);
            await tester.pumpAndSettle();
          }
          final gate = Completer<void>();
          opened.consoles.world.removalGate = gate.future;
          final host = tester
              .widget<CentrePages>(find.byType(CentrePages))
              .host;
          final removal = host.removeJob('aaaa0001', project: project);
          await tester.pump();
          if (ends) {
            opened.consoles.world.ptys.single.leave();
            await tester.pumpAndSettle();
          }
          gate.complete();
          expect(await removal, isA<JobRemoved>());
          await tester.pumpAndSettle();
          expect(opened.controller.centreJob, isNull);
          expect(opened.controller.centreProject, isNull);
          expect(opened.controller.section, DashboardSection.settings);
          if (tab) {
            expect(opened.window.layout.fileTabs[page]?.files, [task]);
          }
          await opened.consoles.conductor.releaseAll();
        });
      }

      // «пусть не открываются» (the owner, 2026-12-27, task 576).
      testWidgets('is here while held with no tab opened, and leaves once '
          'let go', (tester) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial.showing(
            DashboardSection.overview,
            job: 'aaaa0001',
          ),
          holder: 'claude conv-1',
        );
        expect(
          opened.window.layout.fileTabs[job],
          FileTabs(files: const [], held: [task]),
        );
        expect(
          find.descendant(
            of: find.byType(FileTabsBar),
            matching: find.text('#13'),
          ),
          findsNothing,
        );
        // The session's page in the centre: its task is here (task 125),
        // its tab not shown: no fold keeps it in sight (task 245's design
        // review, finding 1).
        expect(opened.window.trackerHere.value, {task});
        expect(opened.window.trackerShown.value, isNull);

        helper.reply('tracker_list', listOf(2));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job], isNull);
        expect(opened.window.trackerHere.value, isEmpty);
        // The console was shown, and stays.
        expect(opened.controller.centreJob, 'aaaa0001');
        expect(opened.controller.centreProject, isNull);
        await opened.consoles.conductor.releaseAll();
      });

      /// [listOf] with 13 held and its offers in [states].
      Map<String, Object?> waiting(int revision, List<String> states) {
        final list = listOf(revision, holder: 'claude conv-1');
        (list['items']! as List).cast<Map<String, Object?>>().single
          ..['stamp'] = 's$revision'
          ..['offers'] = [
            for (final (index, state) in states.indexed)
              {'number': index + 1, 'state': state},
          ];
        return list;
      }

      // Its row hears the tabs alone, while the centre shows none of it.
      testWidgets('a task pinned beside it brings its decisions to its row', (
        tester,
      ) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial.showing(DashboardSection.settings),
        );
        final id = opened.controller.agentRows.single.id;
        final sign = find.byKey(Key('row-decisions-$id'));
        helper.reply(
          'tracker_list',
          waiting(2, ['open', 'open'])..update('items', (items) {
            (items! as List).cast<Map<String, Object?>>().single
              ..remove('session')
              ..['status'] = 'open';
            return items;
          }),
        );
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(sign, findsNothing);
        opened.window.holdTrackerTabs({
          job: [task],
        });
        await tester.pump();
        expect(sign, findsOneWidget);
      });

      // Task 643: the number on its row follows the trackers and the tabs
      // they pin, with no other word of the helper's, and is the number its
      // Conversation says.
      testWidgets("the decisions on it are counted on the session's row, and "
          'go once decided', (tester) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial.showing(
            DashboardSection.overview,
            job: 'aaaa0001',
          ),
        );
        final id = opened.controller.agentRows.single.id;
        final sign = find.byKey(Key('row-decisions-$id'));
        expect(sign, findsNothing);

        helper.reply('tracker_list', waiting(3, ['open', 'open']));
        helper.publish(snapshot(3, later(10)));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job]?.held, [task]);
        expect(
          find.descendant(of: sign, matching: find.text('2')),
          findsOneWidget,
        );
        final line = tester
            .widget<HistoryDrawer>(find.byType(HistoryDrawer))
            .offers;
        expect(line?.offers, hasLength(2));

        helper.reply('tracker_list', waiting(4, ['drop', 'task']));
        helper.publish(snapshot(4, later(15)));
        await tester.pumpAndSettle();
        expect(sign, findsNothing);
        await opened.consoles.conductor.releaseAll();
      });

      testWidgets('let go while the owner is on it: the centre goes to its '
          "project's page", (tester) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial.showing(
            DashboardSection.overview,
            job: 'aaaa0001',
          ),
          holder: 'claude conv-1',
        );
        opened.window.openFileTab(job, task);
        await tester.pumpAndSettle();
        expect(opened.window.trackerShown.value, task, reason: 'its tab shown');

        helper.reply('tracker_list', listOf(2));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job], isNull);
        expect(read(opened), task);
        expect(opened.controller.centreJob, isNull);
        expect(opened.window.layout.centreProject, project);
        expect(opened.window.trackerHere.value, {task});
        expect(opened.window.trackerShown.value, task, reason: 'on the page');

        // The session gone, the page stays.
        helper.publish(snapshot(2, later(120))..['agents'] = <Object?>[]);
        await tester.pumpAndSettle();
        expect(read(opened), task);
        await opened.consoles.conductor.releaseAll();
      });

      testWidgets("taken while it is read in its project: the centre goes to "
          "the session's console, on its tab, the files stay", (tester) async {
        final notes = '${room.path}/notes.md';
        File(notes).writeAsStringSync('# Notes\n');
        final opened = await openOn(
          tester,
          reading().withFileOpened(page, notes).withFileShown(page, task),
        );
        expect(read(opened), task);
        expect(opened.window.trackerHere.value, {task});

        helper.reply('tracker_list', listOf(2, holder: 'claude conv-1'));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(opened.controller.centreProject, isNull);
        expect(opened.controller.centreJob, 'aaaa0001');
        expect(
          opened.window.layout.fileTabs[job],
          FileTabs(files: [task], shown: task, held: [task]),
        );
        expect(opened.window.layout.fileTabs[page], FileTabs(files: [notes]));
        // On its tab, not on the Conversation: the window follows the item
        // as a link does, not as a press (task 238, requirement 10).
        expect(opened.window.layout.historyDrawerOf(job).full, isFalse);
        await opened.consoles.conductor.releaseAll();
      });

      // Task 238, requirement 11: «Баннер задачи работает как нажатие в
      // панели».
      testWidgets("a banner of a task a session holds: its Conversation, "
          'then its tab', (tester) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial.showing(
            DashboardSection.overview,
            job: 'aaaa0001',
          ),
          holder: 'claude conv-1',
        );
        opened.controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        expect(opened.controller.centreJob, isNull);
        final said = actionsHeard();

        await hostAsks(tester, 'openItem', {'item': task});
        await tester.pumpAndSettle();
        expect(
          [for (final line in said) (line['event'], line['by'])],
          [('item_open', 'banner')],
        );
        expect(opened.controller.centreJob, 'aaaa0001');
        expect(opened.window.layout.historyDrawerOf(job).full, isTrue);
        expect(opened.window.layout.fileTabs[job]?.shown, isNull);

        await hostAsks(tester, 'openItem', {'item': task});
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job]?.shown, task);
        await opened.consoles.conductor.releaseAll();
      });

      // Task 238, requirement 12: «Цвет вкладки и её текста — цвет блока
      // панели, в котором стоит пункт», the window's choice for the block;
      // the line under the tabs wears the tab's shown.
      testWidgets("its tab over the centre wears the colour of its block", (
        tester,
      ) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial
              .showing(DashboardSection.overview, job: 'aaaa0001')
              .withBlockColour(
                CompactBlockKind.trackerWorking,
                const DrawerColour.hue(SectionHue.red),
              ),
          holder: 'claude conv-1',
        );
        opened.window.openFileTab(job, task);
        await tester.pumpAndSettle();
        final line = find.descendant(
          of: find.byKey(const ValueKey('file-tabs-line')),
          matching: find.byType(ColoredBox),
        );
        final brightness = Theme.of(tester.element(line)).brightness;
        expect(
          tester.widget<ColoredBox>(line).color,
          drawerLineColours(
            brightness,
            const SectionPaint(hue: SectionHue.red, step: 0, byOwner: true),
          ).line,
        );
        await opened.consoles.conductor.releaseAll();
      });

      // Task 238, requirement 8: the tab closed stays closed across a
      // restart while the session holds the task.
      testWidgets('its tab closed stays closed after a restart', (
        tester,
      ) async {
        final shape = WindowLayout.initial
            .showing(DashboardSection.overview, job: 'aaaa0001')
            .withTasksHeld({
              job: [task],
            })
            .withFileOpened(job, task)
            .withFileClosed(job, task);
        final opened = await openOn(
          tester,
          WindowLayout.decode(shape.encode())!,
          holder: 'claude conv-1',
        );
        expect(
          opened.window.layout.fileTabs[job],
          FileTabs(files: const [], held: [task]),
        );
        expect(
          find.descendant(
            of: find.byType(FileTabsBar),
            matching: find.text('#13'),
          ),
          findsNothing,
        );
        await opened.consoles.conductor.releaseAll();
      });

      testWidgets("its tab closed in its project leaves Control-Tab's round, "
          'and a press brings it back', (tester) async {
        final opened = await openOn(tester, reading());
        await tester.tap(
          find.descendant(
            of: find
                .ancestor(
                  of: find.descendant(
                    of: find.byType(FileTabsBar),
                    matching: find.text('#13'),
                  ),
                  matching: find.byType(InkWell),
                )
                .first,
            matching: find.byType(BlockAction),
          ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(opened.controller.centreProject, project);
        expect(opened.window.layout.fileTabs[page], isNull);
        await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
        await tester.pumpAndSettle();
        await controlTab(tester);
        expect(opened.controller.centreProject, project, reason: 'its page');
        expect(read(opened), isNull);

        await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
        await tester.pumpAndSettle();
        await hostAsks(tester, 'openItem', {'item': task});
        await tester.pumpAndSettle();
        expect(read(opened), task);
        await controlTab(tester);
        expect(opened.controller.centreJob, 'aaaa0001');
        await controlTab(tester);
        expect(read(opened), task);
        await opened.consoles.conductor.releaseAll();
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The review of task 293: a press opens the item itself, but the file
      // the page was left on was shown for a moment, and went into the round.
      testWidgets("opened over a file its project's page was left on: "
          'Control-Tab goes back where the press came from', (tester) async {
        final notes = '${room.path}/notes.md';
        File(notes).writeAsStringSync('# Notes\n');
        final opened = await openOn(
          tester,
          WindowLayout.initial
              .showing(DashboardSection.overview, job: 'aaaa0001')
              .withFileOpened(page, notes),
        );
        await hostAsks(tester, 'openItem', {'item': task});
        await tester.pumpAndSettle();
        expect(read(opened), task);
        expect(opened.window.layout.fileTabs[page]?.files, [notes, task]);

        await controlTab(tester);
        expect(opened.controller.centreProject, isNull);
        expect(opened.controller.centreJob, 'aaaa0001');
        await opened.consoles.conductor.releaseAll();
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The review of task 293: a task's tab closed shows another in two
      // changes of the layout, and the tab between them was never seen.
      testWidgets("its tab closed: Control-Tab goes back past the tab the "
          'close passed through', (tester) async {
        final notes = '${room.path}/notes.md';
        File(notes).writeAsStringSync('# Notes\n');
        final opened = await openOn(
          tester,
          WindowLayout.initial
              .showing(DashboardSection.overview, job: 'aaaa0001')
              .withFileOpened(job, notes)
              .withFileOpened(job, task)
              .withFileShown(job, null),
        );
        final window = opened.window;
        window.showFileTab(job, notes);
        await tester.pumpAndSettle();
        window.showFileTab(job, null);
        await tester.pumpAndSettle();
        window.setHistoryDrawerOf(
          job,
          const HistoryDrawerPlace(full: true),
          turned: true,
        );
        await tester.pumpAndSettle();
        window.showFileTab(job, task);
        await tester.pumpAndSettle();

        // The Conversation shown before it comes back (task 637), the layout
        // passing through notes.md, its neighbour in the files.
        await tester.tap(
          find.descendant(
            of: find
                .ancestor(
                  of: find.descendant(
                    of: find.byType(FileTabsBar),
                    matching: find.text('#13'),
                  ),
                  matching: find.byType(InkWell),
                )
                .first,
            matching: find.byType(BlockAction),
          ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job]?.shown, isNull);
        expect(window.layout.historyDrawerOf(job).full, isTrue);

        await controlTab(tester);
        expect(window.layout.historyDrawerOf(job).full, isFalse);
        expect(window.layout.fileTabs[job]?.shown, isNull, reason: 'Console');
        await opened.consoles.conductor.releaseAll();
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets("its tab closed with none on its left: the tab of the "
          "project's own shown last", (tester) async {
        final opened = await openOn(tester, reading());
        opened.window.changeProjectPage(
          project,
          (page) => page.copyWith(tab: ProjectPageTab.analytics),
        );
        await tester.pumpAndSettle();
        expect(read(opened), task);
        await tester.tap(
          find.descendant(
            of: find
                .ancestor(
                  of: find.descendant(
                    of: find.byType(FileTabsBar),
                    matching: find.text('#13'),
                  ),
                  matching: find.byType(InkWell),
                )
                .first,
            matching: find.byType(BlockAction),
          ),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(opened.controller.centreProject, project);
        expect(read(opened), isNull);
        expect(find.byType(TrackerAnalyticsView), findsOneWidget);
      });

      // Task 166: «нужен общий стек и для сессий, и для задач». The task's
      // page is a stop of Control-Tab as the console is, and comes back on
      // the tab it showed.
      testWidgets("Control-Tab goes between the project's page and a session's "
          'console, the page on its file', (tester) async {
        final notes = '${room.path}/notes.md';
        File(notes).writeAsStringSync('# Notes\n');
        final opened = await openOn(
          tester,
          reading().withFileOpened(page, notes),
        );
        expect(read(opened), notes);
        await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
        await tester.pumpAndSettle();
        expect(opened.controller.centreJob, 'aaaa0001');

        await controlTab(tester);
        expect(read(opened), notes, reason: 'the tab it showed');
        expect(opened.controller.centreJob, isNull);
        await controlTab(tester);
        expect(opened.controller.centreJob, 'aaaa0001');
        expect(opened.controller.centreProject, isNull);
        await opened.consoles.conductor.releaseAll();
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // Task 166, the owner at its trial: «сессии своим цветом, значок
      // реальный из панели»; a task no session holds is a tab of its
      // project's page there as in the bar (task 623).
      testWidgets("Control-Tab's list names the task as a tab of its project "
          "and the session in its section's colour, with the panel's mark", (
        tester,
      ) async {
        final opened = await openOn(tester, reading());
        await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.controlLeft,
          platform: 'macos',
        );
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.tab,
          platform: 'macos',
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.tab, platform: 'macos');
        await tester.pump(const Duration(milliseconds: 250));
        final list = tester.widget<StopSwitcher>(find.byType(StopSwitcher));
        final context = tester.element(find.byType(StopSwitcher));
        final brightness = Theme.of(context).brightness;
        // A row on each tab (task 293): the console's, the task's, then
        // those never shown, each tab named as its bar names it.
        final [session, shown, ...] = list.rows;
        final conversation = list.rows.singleWhere(
          (row) => row.tab == AppLocalizations.of(context)!.viewHistory,
        );
        final words = AppLocalizations.of(context)!;
        expect(session.tab, words.fileTabConsole);
        expect(shown.name, project.split('/').last);
        expect(shown.tab, startsWith('#13'));
        expect((shown.sign as AgentMark).sign, AgentSign.folder);
        expect(conversation.name, session.name);
        expect(session.colour, sessionNameColour(context, 'conv-1'));
        // The working cup in the colour of work, as the session's row in
        // the Agents block wears it; the list drew a grey cup for every
        // session before.
        final mark = session.sign as AgentMark;
        expect(mark.sign, AgentSign.cup);
        expect(mark.color, markMoving(brightness));
        // The name is written in its colour.
        final name = tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(StopSwitcher),
                matching: find.text(session.name),
              ),
            )
            .first;
        expect(name.style?.color, session.colour);
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.controlLeft,
          platform: 'macos',
        );
        await tester.pump();
        await opened.consoles.conductor.releaseAll();
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // Task 613: the run's state is in no list of the tracker, which says
      // nothing as it changes.
      testWidgets("a routine's plate over the Conversation turns with its run "
          'as the snapshot tells it', (tester) async {
        helper.reply(
          'tracker_list',
          listOf(1)
            ..['items'] = const <Object?>[]
            ..['routines'] = [
              {
                'number': 0,
                'key': 'mail',
                'folder': 'routines/mail',
                'is_routine': true,
                'title': 'The mail',
                'status': null,
                'session': 'claude conv-1',
                'routine': {'status': 'open', 'runner': 'agent'},
              },
            ],
        );
        Map<String, Object?> doing(
          int second,
          String state, {
          bool running = true,
        }) => snapshot(1, later(second))
          ..['agents'] = [
            agentSessionJson(
              name: 'a',
              vendor: 'claude',
              state: state,
              jobId: 'aaaa0001',
              conversationId: 'conv-1',
              cwd: project,
            ),
          ]
          ..['routine_tasks'] = [
            {
              'project': project,
              'key': 'mail',
              'title': 'The mail',
              'status': 'open',
              'runner': 'agent',
              if (running) ...{
                'phase': 'agent',
                'run': 'mail-1',
                'session': 'claude conv-1',
              },
            },
          ];
        final opened = await openWindow(
          tester,
          helper,
          world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
          layout: WindowLayout.initial.showing(
            DashboardSection.overview,
            job: 'aaaa0001',
          ),
          snapshot: doing(0, 'working'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('file-tab-history')));
        await tester.pumpAndSettle();
        List<String> said() => [
          for (final pill in tester.widgetList<TrackerPill>(
            find.descendant(
              of: find.byType(TrackerBoard),
              matching: find.byType(TrackerPill),
            ),
          ))
            pill.words,
        ];
        expect(find.byType(TrackerBoard), findsOneWidget);
        expect(said(), ['RUNNING']);
        for (final (second, state, running, words) in [
          (5, 'waitingPermission', true, ['WAITING FOR YOU']),
          (10, 'working', true, ['RUNNING']),
          (15, 'working', false, const <String>[]),
        ]) {
          helper.publish(doing(second, state, running: running));
          await tester.pumpAndSettle();
          expect(said(), words, reason: '$second s');
        }
        await opened.consoles.conductor.releaseAll();
      });

      testWidgets("taken by a session, the task's tab in its project leaves "
          "Control-Tab's round: its place is the console", (tester) async {
        final opened = await openOn(tester, reading());
        await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
        await tester.pumpAndSettle();

        helper.reply('tracker_list', listOf(2, holder: 'claude conv-1'));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job]?.held, [task]);

        expect(opened.window.layout.fileTabs[page], isNull);
        await controlTab(tester);
        expect(opened.controller.centreJob, 'aaaa0001');
        expect(opened.controller.centreProject, isNull);
        await opened.consoles.conductor.releaseAll();
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The review of task 166: taken and let go while the centre stood
      // elsewhere, the task came back to the round unshown. Its place went
      // to the console, and it comes back the way it left: shown.
      testWidgets("a task taken and let go out of sight is back in "
          "Control-Tab's round only once it is shown", (tester) async {
        final opened = await openOn(tester, reading());
        await hostAsks(tester, 'openConsole', {'job': 'aaaa0001'});
        await tester.pumpAndSettle();
        opened.controller.openSection(DashboardSection.settings);
        await tester.pumpAndSettle();

        helper.reply('tracker_list', listOf(2, holder: 'claude conv-1'));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job]?.held, [task]);
        helper.reply('tracker_list', listOf(3));
        helper.publish(snapshot(3, later(6)));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job]?.held ?? [], isEmpty);

        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.controlLeft,
          platform: 'macos',
        );
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.tab,
          platform: 'macos',
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.tab, platform: 'macos');
        await tester.pump(const Duration(milliseconds: 250));
        final names = [
          for (final row
              in tester.widget<StopSwitcher>(find.byType(StopSwitcher)).rows)
            row.tab,
        ];
        expect(names.nonNulls.where((name) => name.startsWith('#13')), isEmpty);
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.controlLeft,
          platform: 'macos',
        );
        await tester.pump();
        await opened.consoles.conductor.releaseAll();
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // Task 270: the tab of a task deleted closes in its project as over a
      // console ([closeGoneTrackerTabs]), and leaves shown what its cross
      // does: the tab on its left on the bar, where the files stand after
      // the items whatever was opened first (the review of task 623).
      for (final (what, others, left) in [
        ('alone', const <String>[], null),
        ('a file opened before it', const ['notes'], null),
        ('an item and a file opened before it', const ['12', 'notes'], '12'),
      ]) {
        testWidgets('its tab in its project closes once the task is deleted, '
            '$what: ${left == null ? "the project's own" : 'the item'} '
            'shown', (tester) async {
          final notes = '${room.path}/notes.md';
          File(notes).writeAsStringSync('# Notes\n');
          String tab(String name) => name == 'notes'
              ? notes
              : trackerTabPath(project, TrackerNumber(int.parse(name)));
          var layout = WindowLayout.initial.showing(
            DashboardSection.overview,
            project: project,
          );
          for (final other in others) {
            layout = layout.withFileOpened(page, tab(other));
          }
          final opened = await openOn(
            tester,
            layout.withFileOpened(page, task),
          );
          expect(read(opened), task);

          final list = listOf(2);
          final item = (list['items']! as List).single as Map<String, Object?>;
          helper.reply(
            'tracker_list',
            list
              ..['items'] = [
                {...item, 'number': 12, 'folder': '12-task'},
              ],
          );
          helper.publish(snapshot(2, later(5)));
          await tester.pumpAndSettle();
          expect(opened.controller.centreProject, project);
          expect(
            opened.window.layout.fileTabs[page],
            others.isEmpty
                ? null
                : FileTabs(
                    files: [for (final other in others) tab(other)],
                    shown: left == null ? null : tab(left),
                  ),
          );
          await opened.consoles.conductor.releaseAll();
        });
      }

      // Task 270: a new item's words beside it outlive it.
      testWidgets("a new item's words beside it stay once the task is "
          'deleted', (tester) async {
        final opened = await openOn(tester, reading());
        final tracker = tester
            .widget<FileTabsBar>(find.byType(FileTabsBar))
            .tracker!;
        final draft = trackerNewTabPath(project, tracker.newDraftId());
        opened.window.openFileTab(page, draft);
        await tester.pumpAndSettle();
        tracker.keepNewDraft(draft, title: 'Pay by card', body: '');

        helper.reply('tracker_list', listOf(2)..['items'] = const <Object?>[]);
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[page]?.files, [draft]);
        expect(read(opened), draft);
        expect(tracker.newDraft(draft)?.title, 'Pay by card');
        await opened.consoles.conductor.releaseAll();
      });

      // Task 270: one gone into the archive keeps its tab, which shows it
      // from there, and so does one the list is without while the archive
      // of its version is not read whole yet.
      testWidgets('its tab stays once the task goes into the archive', (
        tester,
      ) async {
        archiveHas13(const {'v2'});
        final opened = await openOn(tester, reading());
        expect(read(opened), task);

        helper.hold('tracker_archive');
        helper.reply('tracker_list', archived(2, 'v2'));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(read(opened), task, reason: 'not read yet');

        helper.letGo('tracker_archive');
        await tester.pumpAndSettle();
        expect(read(opened), task, reason: 'in the archive');
        await opened.consoles.conductor.releaseAll();
      });

      // Task 270: deleted from the archive, as its own page's bin does
      // (task 157), the tab goes too.
      testWidgets('its tab closes once the task is let out of the archive', (
        tester,
      ) async {
        archiveHas13(const {'v2'});
        final opened = await openOn(tester, reading());
        helper.reply('tracker_list', archived(2, 'v2'));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(read(opened), task);

        helper.reply('tracker_list', archived(3, 'v3'));
        helper.publish(snapshot(3, later(10)));
        await tester.pumpAndSettle();
        expect(opened.controller.centreProject, project);
        expect(opened.window.layout.fileTabs[page], isNull);
        await opened.consoles.conductor.releaseAll();
      });

      // The review of task 125: a codex conversation no terminal of the
      // window runs takes the task. The centre does not resume it to follow
      // the task: a resume is a press's to start; and the conductor telling
      // of a terminal it opens does not send the centre after it again.
      // Requirement 3 of task 576: «Консоли сессии в окне нет — центр
      // остаётся, где был».
      testWidgets('taken by a codex conversation the window runs no terminal '
          'of: it stays while it is read, nothing resumed', (tester) async {
        const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';
        final opened = await openOn(tester, reading());
        final conductor = opened.consoles.conductor;
        expect(read(opened), task);

        final outside = {
          'agents': [
            agentSessionJson(
              id: 'external',
              name: 'outside',
              vendor: 'codex',
              threadId: thread,
              cwd: project,
              tty: '/dev/ttys055',
            ),
          ],
        };
        helper.reply('tracker_list', listOf(2, holder: 'codex $thread'));
        for (final seconds in [5, 10]) {
          helper.publish({...snapshot(2, later(seconds)), ...outside});
          await tester.pumpAndSettle();
          expect(
            opened.window.layout.fileTabs['thread:$thread']?.held,
            contains(task),
          );
          expect(conductor.shellTerminals, isEmpty);
          expect(read(opened), task);
        }

        // Read no longer, it leaves for its one place, opened there by the
        // owner alone (task 576).
        opened.window.showFileTab(page, null);
        helper.publish({...snapshot(2, later(20)), ...outside});
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[page], isNull);
        expect(
          opened.window.layout.fileTabs['thread:$thread'],
          FileTabs(files: const [], held: [task]),
        );
        expect(opened.controller.centreProject, project);
        await conductor.releaseAll();
      });

      // The review of task 576, finding 1: an item made on the project's
      // page is read on a tab there, and a session took it from under the
      // centre with no tab at its console.
      testWidgets("read on the project's page: the centre goes with it to the "
          "console of the session that took it", (tester) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial.withFileOpened(page, task),
        );
        opened.controller.showProject(project);
        await tester.pumpAndSettle();
        expect(opened.controller.centreProject, project);

        helper.reply('tracker_list', listOf(2, holder: 'claude conv-1'));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(opened.controller.centreJob, 'aaaa0001');
        expect(
          opened.window.layout.fileTabs[job],
          FileTabs(files: [task], shown: task, held: [task]),
        );
        expect(opened.window.layout.fileTabs[page], isNull);
        await opened.consoles.conductor.releaseAll();
      });

      // Made there, sent to a session and left for elsewhere, it opens no
      // tab by itself: «пусть не открываются» (task 576); its place is the
      // session's now, and it leaves the page (task 623).
      testWidgets("on the project's page and not read: it closes there, none "
          "opens at the session's console", (tester) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial
              .withFileOpened(page, task)
              .showing(DashboardSection.overview, job: 'aaaa0001'),
        );
        helper.reply('tracker_list', listOf(2, holder: 'claude conv-1'));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(
          opened.window.layout.fileTabs[job],
          FileTabs(files: const [], held: [task]),
        );
        expect(opened.window.layout.fileTabs[page], isNull);
        expect(opened.controller.centreJob, 'aaaa0001');
        await opened.consoles.conductor.releaseAll();
      });

      testWidgets("taken while a file is read beside it: its tab closes, the "
          'file still read', (tester) async {
        final notes = '${room.path}/notes.md';
        File(notes).writeAsStringSync('# Notes\n');
        final opened = await openOn(
          tester,
          reading().withFileOpened(page, notes),
        );
        helper.reply('tracker_list', listOf(2, holder: 'claude conv-1'));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(read(opened), notes);
        expect(opened.window.layout.fileTabs[page]?.files, [notes]);
        expect(
          opened.window.layout.fileTabs[job],
          FileTabs(files: const [], held: [task]),
        );
        await opened.consoles.conductor.releaseAll();
      });

      // The review of task 125: a task of the epic a session leads, open
      // beside its console, moved to an epic no session leads: its tab goes
      // to its project's page, and the centre on it with it.
      testWidgets("moved out of the epic a session leads: its tab leaves the "
          "console for its project's page", (tester) async {
        Map<String, Object?> item(
          int number, {
          bool epic = false,
          int? of,
          String? lead,
        }) => {
          'number': number,
          'folder': '$number-item',
          'is_epic': epic,
          'epic': of,
          'title': 'Item $number',
          'status': lead == null ? 'open' : 'working',
          'order': number * 1024,
          'created': '2026-12-02 10:00',
          'closed': null,
          'session': ?lead,
        };
        Map<String, Object?> listIn(int revision, int epic) => {
          'project': project,
          'exists': true,
          'revision': revision,
          'git': 'ok',
          'items': [
            item(10, epic: true, lead: 'claude conv-1'),
            item(11, epic: true),
            item(13, of: epic),
          ],
          'aliases': <String, Object?>{},
          'notes': null,
        };
        final ten = trackerTabPath(project, TrackerNumber(10));
        helper.reply('tracker_list', listIn(1, 10));
        final opened = await openWindow(
          tester,
          helper,
          world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
          layout: WindowLayout.initial.showing(
            DashboardSection.overview,
            job: 'aaaa0001',
          ),
          snapshot: snapshot(1, fixedCapturedAt),
        );
        await tester.pumpAndSettle();
        final links = tester
            .widget<CentrePages>(find.byType(CentrePages))
            .links;
        links.trackerItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job]?.held, [ten]);
        expect(opened.window.layout.fileTabs[job]?.shown, task);

        helper.reply('tracker_list', listIn(2, 11));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(opened.window.layout.fileTabs[job]?.files, isEmpty);
        expect(opened.window.layout.fileTabs[job]?.held, [ten]);
        expect(
          opened.window.layout.fileTabs[page],
          FileTabs(files: [task], shown: task),
        );
        expect(read(opened), task);
        await opened.consoles.conductor.releaseAll();
      });

      /// Epics 10 and 11, the second led by [lead], and the task in [epic].
      Map<String, Object?> epicsAt(int revision, int epic, {String? lead}) {
        final list = listOf(revision);
        final item = (list['items']! as List).single as Map<String, Object?>;
        return list
          ..['items'] = [
            for (final number in [10, 11])
              {
                ...item,
                'number': number,
                'folder': '$number-epic',
                'is_epic': true,
                'title': 'Epic $number',
                if (number == 11 && lead != null) ...{
                  'status': 'working',
                  'session': lead,
                },
              },
            {...item, 'epic': epic, 'folder': '$epic-epic/13-task'},
          ];
      }

      testWidgets('moved into the epic a session leads: the centre goes with '
          'it to the console', (tester) async {
        final opened = await openOn(tester, reading());
        const lead = 'claude conv-1';
        helper.reply('tracker_list', epicsAt(2, 10, lead: lead));
        helper.publish(snapshot(2, later(5)));
        await tester.pumpAndSettle();
        expect(read(opened), task);

        helper.reply('tracker_list', epicsAt(3, 11, lead: lead));
        helper.publish(snapshot(3, later(10)));
        await tester.pumpAndSettle();
        expect(opened.controller.centreJob, 'aaaa0001');
        expect(opened.window.layout.fileTabs[job]?.shown, task);
        expect(opened.window.layout.fileTabs[page], isNull);
        await opened.consoles.conductor.releaseAll();
      });

      // The review of task 623: a second tab of the task stayed beside the
      // console, the session selected in Agents over an item it leads no
      // more.
      for (final (what, after) in [
        ('let go', () => epicsAt(3, 11)),
        ('deleted', () => listOf(3)),
      ]) {
        for (final onTask in [true, false]) {
          testWidgets('its epic $what by the session leading it while '
              '${onTask ? 'the task' : 'the console'} is shown: its tab '
              'leaves the console', (tester) async {
            final opened = await openOn(
              tester,
              WindowLayout.initial.showing(
                DashboardSection.overview,
                job: 'aaaa0001',
              ),
            );
            helper.reply('tracker_list', epicsAt(2, 11, lead: 'claude conv-1'));
            helper.publish(snapshot(2, later(5)));
            await tester.pumpAndSettle();
            await hostAsks(tester, 'openItem', {'item': task});
            await tester.pumpAndSettle();
            opened.window.showFileTab(job, onTask ? task : null);
            await tester.pumpAndSettle();
            expect(opened.window.layout.fileTabs[job]?.files, [task]);
            expect(opened.window.layout.fileTabs[page], isNull);

            helper.reply('tracker_list', after());
            helper.publish(snapshot(3, later(10)));
            await tester.pumpAndSettle();
            expect(opened.window.layout.fileTabs[job], isNull);
            expect(
              opened.window.layout.fileTabs[page],
              onTask ? FileTabs(files: [task], shown: task) : null,
            );
            expect(read(opened), onTask ? task : null);
            expect(opened.controller.centreJob, onTask ? isNull : 'aaaa0001');
            await opened.consoles.conductor.releaseAll();
          });
        }
      }

      // The review of task 623: its place is beside the same console still,
      // and the console stood there instead of what the owner was reading.
      for (final (what, words) in [
        ('let go', const {'status': 'open'}),
        (
          'closed',
          const {
            'status': 'done',
            'closed': '2026-12-03T10:00:00+05:00',
            'held_by': 'claude conv-1',
          },
        ),
      ]) {
        testWidgets('$what by the session that leads its epic while it is '
            'read: it stays shown beside the console', (tester) async {
          const lead = 'claude conv-1';
          final epic = trackerTabPath(project, TrackerNumber(11));
          Map<String, Object?> withTask(
            int revision,
            Map<String, Object?> words,
          ) {
            final list = epicsAt(revision, 11, lead: lead);
            final items = list['items']! as List<Object?>;
            return list
              ..['items'] = [
                ...items.take(2),
                {...items.last! as Map<String, Object?>, ...words},
              ];
          }

          final opened = await openOn(
            tester,
            WindowLayout.initial.showing(
              DashboardSection.overview,
              job: 'aaaa0001',
            ),
          );
          helper.reply(
            'tracker_list',
            withTask(2, const {'status': 'working', 'session': lead}),
          );
          helper.publish(snapshot(2, later(5)));
          await tester.pumpAndSettle();
          opened.window.openFileTab(job, task);
          await tester.pumpAndSettle();
          expect(opened.window.layout.fileTabs[job]?.held, [epic, task]);

          helper.reply('tracker_list', withTask(3, words));
          helper.publish(snapshot(3, later(10)));
          await tester.pumpAndSettle();
          expect(
            opened.window.layout.fileTabs[job],
            FileTabs(files: [task], shown: task, held: [epic]),
          );
          expect(opened.controller.centreJob, 'aaaa0001');
          expect(opened.window.layout.fileTabs[page], isNull);
          await opened.consoles.conductor.releaseAll();
        });
      }

      // Requirement 5 of task 623: an epic taken takes its tasks.
      for (final onEpic in [true, false]) {
        testWidgets(
          'its epic taken while ${onEpic ? 'the epic is read' : 'a '
                    'section is shown'}: both leave the project',
          (tester) async {
            final epic = trackerTabPath(project, TrackerNumber(11));
            final shape = WindowLayout.initial
                .withFileOpened(page, task)
                .withFileOpened(page, epic);
            final opened = await openOn(
              tester,
              onEpic
                  ? shape.showing(DashboardSection.overview, project: project)
                  : shape,
            );
            helper.reply('tracker_list', epicsAt(2, 11));
            helper.publish(snapshot(2, later(5)));
            await tester.pumpAndSettle();
            expect(opened.window.layout.fileTabs[page]?.files, [task, epic]);

            helper.reply('tracker_list', epicsAt(3, 11, lead: 'claude conv-1'));
            helper.publish(snapshot(3, later(10)));
            await tester.pumpAndSettle();
            expect(opened.window.layout.fileTabs[page], isNull);
            expect(
              opened.window.layout.fileTabs[job],
              onEpic
                  ? FileTabs(files: [epic], shown: epic, held: [epic])
                  : FileTabs(files: const [], held: [epic]),
            );
            expect(opened.controller.centreJob, onEpic ? 'aaaa0001' : null);
            await opened.consoles.conductor.releaseAll();
          },
        );
      }

      // Task 623: «открыв #600, я не понял, какой это проект. слева
      // в агентах ничего не выделено» (the owner, 2026-12-29).
      testWidgets('no session holds it: it opens on the page of its project, '
          'one tab however often, its project selected in Agents', (
        tester,
      ) async {
        final opened = await openOn(
          tester,
          WindowLayout.initial.showing(
            DashboardSection.overview,
            job: 'aaaa0001',
          ),
        );
        for (var time = 0; time < 2; time++) {
          await hostAsks(tester, 'openItem', {'item': task});
          await tester.pumpAndSettle();
          expect(read(opened), task);
          expect(opened.window.layout.fileTabs[page]?.files, [task]);
          expect(opened.window.trackerHere.value, {task});
          expect(
            tester.widget<AgentsBlock>(find.byType(AgentsBlock)).projectShown,
            project,
          );
          opened.controller.openSection(DashboardSection.overview);
          await tester.pumpAndSettle();
        }
        await opened.consoles.conductor.releaseAll();
      });

      // Requirement 3: `tez#41` goes to the page of tez.
      testWidgets("an item of another project opens on that project's page", (
        tester,
      ) async {
        final opened = await openOn(tester, reading());
        final links = tester
            .widget<CentrePages>(find.byType(CentrePages))
            .links;
        links.trackerItem!('/work/tez', TrackerNumber(41));
        await tester.pumpAndSettle();
        expect(opened.controller.centreProject, '/work/tez');
        final there = trackerTabPath('/work/tez', TrackerNumber(41));
        expect(
          opened.window.layout.fileTabs[projectPageKey('/work/tez')],
          FileTabs(files: [there], shown: there),
        );
        expect(opened.window.layout.fileTabs[page]?.files, [task]);
      });

      // Requirement 6: the project's row shows what is the project's own.
      testWidgets("the project's row shows a tab of its own, the task's kept", (
        tester,
      ) async {
        final opened = await openOn(tester, reading());
        tester.widget<AgentsBlock>(find.byType(AgentsBlock)).onShowProject!(
          project,
        );
        await tester.pumpAndSettle();
        expect(opened.controller.centreProject, project);
        expect(read(opened), isNull);
        expect(opened.window.layout.fileTabs[page]?.files, [task]);
      });

      // The page of a working copy keeps the main folder's tracker: the
      // item's one place is the main folder's page.
      testWidgets("on the page of another folder: it goes to its project's", (
        tester,
      ) async {
        final elsewhere = projectPageKey('$project/copy');
        final opened = await openOn(
          tester,
          WindowLayout.initial.withFileOpened(elsewhere, task),
        );
        expect(opened.window.layout.fileTabs[elsewhere], isNull);
        expect(opened.window.layout.fileTabs[page]?.files, [task]);
      });

      // The review of task 134: a session leading two epics has the tasks
      // of both beside its console; each a tab of its own, no group (task
      // 238, requirement 5).
      testWidgets('a session leading two epics has a tab for each item it '
          'holds the owner opened, no group', (tester) async {
        Map<String, Object?> item(
          int number, {
          bool epic = false,
          int? inEpic,
          bool held = false,
        }) => {
          'number': number,
          'folder': '$number-item',
          'is_epic': epic,
          'epic': inEpic,
          'title': 'Item $number',
          'status': held ? 'working' : 'open',
          'order': 1024 * number,
          'created': '2026-12-02 10:00',
          'closed': null,
          if (held) 'session': 'claude conv-1',
        };
        helper.reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'git': 'ok',
          'items': [
            item(10, epic: true, held: true),
            item(11, inEpic: 10),
            item(20, epic: true, held: true),
            item(21, inEpic: 20, held: true),
          ],
          'aliases': <String, Object?>{},
          'notes': null,
        });
        final opened = await openWindow(
          tester,
          helper,
          world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
          layout: WindowLayout.initial.showing(
            DashboardSection.overview,
            job: 'aaaa0001',
          ),
          snapshot: snapshot(1, fixedCapturedAt),
        );
        await tester.pumpAndSettle();
        expect(find.text('Epic #10'), findsNothing);
        for (final number in [10, 20, 21]) {
          opened.window.openFileTab(
            job,
            trackerTabPath(project, TrackerNumber(number)),
          );
        }
        await tester.pumpAndSettle();
        expect(find.text('Epic #10'), findsOneWidget);
        expect(find.text('Epic #20'), findsOneWidget);
        expect(find.text('#21'), findsOneWidget);
        expect(find.text('#11'), findsNothing);
        expect(find.textContaining('Tasks'), findsNothing);
        await opened.consoles.conductor.releaseAll();
      });
    });

    // The review of 2026-12-02: the snapshot names only the trackers the
    // window asked of, and a session takes a task without it.
    testWidgets("a task a session took in a project the window has not read "
        'is held all the same', (tester) async {
      final project = room.resolveSymbolicLinksSync();
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      helper.reply('tracker_list', {
        'project': project,
        'exists': true,
        'revision': 1,
        'git': 'ok',
        'items': [
          {
            'number': 13,
            'folder': '13-task',
            'is_epic': false,
            'epic': null,
            'title': 'Pinned',
            'status': 'working',
            'order': 1024,
            'created': '2026-12-02 10:00',
            'closed': null,
            'session': 'claude conv-1',
          },
        ],
        'aliases': <String, Object?>{},
        'notes': null,
      });
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'a',
              vendor: 'claude',
              jobId: 'aaaa0001',
              conversationId: 'conv-1',
              cwd: project,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final task = trackerTabPath(project, TrackerNumber(13));
      expect(
        opened.window.layout.fileTabs['job:aaaa0001'],
        FileTabs(files: const [], held: [task]),
      );
    });

    testWidgets("tabs wait for the helper's list before going", (tester) async {
      final path = '${room.path}/notes.md';
      File(path).writeAsStringSync('# Heading A\n');
      final opened = await openWindow(
        tester,
        helper,
        // The viewer leaves at the Ctrl+Z that lets it go at the end.
        world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
        layout: tabbed({'job:aaaa0001': path, 'job:cccc0003': path}),
      );
      expect(opened.window.layout.fileTabs.keys, {
        'job:aaaa0001',
        'job:cccc0003',
      });
      helper.publish(oneRow());
      await tester.pumpAndSettle();
      // Missing from one list is not gone.
      expect(opened.window.layout.fileTabs.keys, {
        'job:aaaa0001',
        'job:cccc0003',
      });
      helper.publish(oneRow(capturedAt: later(60)));
      await tester.pumpAndSettle();
      expect(opened.window.layout.fileTabs.keys, ['job:aaaa0001']);
      expect(WindowLayout.decode(opened.memory.writes.last)!.fileTabs.keys, [
        'job:aaaa0001',
      ]);
      await opened.consoles.conductor.releaseAll();
    });

    /// A helper just started counts the unloaded conversations from its
    /// second cycle: its first list has none of them. The owner's words of
    /// 2026-11-12, «после восстановления сессии все файлы оказались
    /// закрыты. сессия была выгружена».
    testWidgets("an unloaded conversation's tabs outlive a fresh helper's "
        'first list', (tester) async {
      final path = '${room.path}/notes.md';
      File(path).writeAsStringSync('# Heading A\n');
      final unloaded = [unloadedSessionJson(jobId: 'cccc0003')];
      final opened = await openWindow(
        tester,
        helper,
        // The viewer leaves at the Ctrl+Z that lets it go at the end.
        world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
        layout: tabbed({'job:aaaa0001': path, 'job:cccc0003': path}),
        snapshot: oneRow(unloadedSessions: unloaded),
      );
      helper.publish(oneRow(capturedAt: later(3)));
      await tester.pumpAndSettle();
      helper.publish(oneRow(capturedAt: later(6), unloadedSessions: unloaded));
      await tester.pumpAndSettle();
      helper.publish(
        oneRow(capturedAt: later(120), unloadedSessions: unloaded),
      );
      await tester.pumpAndSettle();
      expect(opened.window.layout.fileTabs.keys, {
        'job:aaaa0001',
        'job:cccc0003',
      });
      await opened.consoles.conductor.releaseAll();
    });

    /// A prompt sent from an unloaded conversation's Conversation, held
    /// still as the helper's row of the process that woke it comes, is held
    /// for that row: shown waiting there, Esc there takes it back (task
    /// 408).
    testWidgets("a send held for an unloaded conversation's row goes on "
        'held for the row of the process that woke it', (tester) async {
      final unloaded = unloadedSessionJson(
        jobId: 'cccc0003',
        conversationId: 'talk-3',
      );
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(unloadedSessions: [unloaded]),
      );
      final said = <String>[];
      heldSends.hold(
        unloaded['id']! as String,
        HeldSend(
          kind: HeldKind.prompt,
          text: 'go on',
          go: () => said.add('go'),
          back: () => said.add('back'),
        ),
      );
      helper.publish(
        snapshotJson(
          capturedAt: later(3),
          agents: [
            agentSessionJson(
              id: 'process-claude-501-7-1',
              vendor: 'claude',
              jobId: 'cccc0003',
              conversationId: 'talk-3',
            ),
          ],
        ),
      );
      await tester.pump();
      expect(heldSends.holds(unloaded['id']! as String), isFalse);
      expect(heldSends.of('process-claude-501-7-1').map((send) => send.text), [
        'go on',
      ]);
      expect(heldSends.undoAll('process-claude-501-7-1'), isTrue);
      expect(said, ['back']);
      await opened.consoles.conductor.releaseAll();
    });

    testWidgets('a tab whose file went before the restart stays, with the '
        'note', (tester) async {
      final words = lookupAppLocalizations(const Locale('en'));
      final path = '${room.path}/gone.md';
      final opened = await openWindow(
        tester,
        helper,
        // The viewer leaves at the Ctrl+Z that lets it go at the end.
        world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
        layout: tabbed({'job:aaaa0001': path}),
        snapshot: oneRow(),
      );
      await settleIo(
        tester,
        () => find.text(words.markdownFileGone).evaluate().isNotEmpty,
      );
      expect(find.text(words.markdownFileGone), findsOneWidget);
      expect(find.text('gone.md'), findsOneWidget);
      expect(opened.window.layout.fileTabs.keys, ['job:aaaa0001']);
      await opened.consoles.conductor.releaseAll();
    });
  });

  /// «Не отслеживать» on a console the owner opened over a page: the
  /// centre shows the session's project, and the right panel follows that
  /// project, not the page under it (task 299, review round 1).
  testWidgets('a console not watched over a page leaves its project in '
      'both the centre and the panel', (tester) async {
    helper.reply('set_session_tracking', {});
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'a',
            name: 'kj',
            vendor: 'claude',
            jobId: '975e0f1b',
            cwd: '~/work/panel',
            tty: 'ttys010',
            own: true,
          ),
        ],
      ),
      world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
    );
    expect(opened.consoles.conductor.shown?.tty, 'ttys010');
    expect(opened.controller.section, DashboardSection.alerts);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('session-status-name'))),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('session-status-card')),
        matching: find.byKey(const ValueKey('row-tracking-a')),
      ),
    );
    await tester.pumpAndSettle();

    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.centreProject, '~/work/panel');
    expect(find.byType(ConsoleView), findsNothing);
    expect(opened.window.layout.place, '/Users/owner/work/panel');
  });

  /// The design of 2026-11-06, «Перенос блоков»: a block carried by its
  /// heading onto a tab's button goes last in that tab, and held there a
  /// while opens the tab, as Finder's folders spring open.
  group('a block carried onto the column of tabs', () {
    const charts = CompactBlockKind.charts;
    const processes = CompactBlockKind.processes;
    const devices = CompactBlockKind.devices;

    /// Takes [kind] by its heading and carries it to [to], the button still
    /// down.
    Future<TestGesture> carry(
      WidgetTester tester,
      CompactBlockKind kind,
      Offset to,
    ) async {
      final mouse = await tester.startGesture(
        tester.getCenter(find.byKey(ValueKey('block-carry-${kind.name}'))),
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await tester.pump();
      // Past the slop first, which tells a carry from a press.
      await mouse.moveBy(const Offset(0, 20));
      await tester.pump();
      await mouse.moveTo(to);
      await tester.pump();
      return mouse;
    }

    Offset button(WidgetTester tester, PanelTab tab) =>
        tester.getCenter(find.byKey(Key('tab-${tab.name}')));

    Future<WindowCase> open(WidgetTester tester) => openWindow(
      tester,
      helper,
      size: const Size(1400, 1600),
      snapshot: snapshotJson(),
    );

    /// Ruling 8 of the review of 2026-11-07: the tab opens with the block,
    /// as it does from the ⋯, and in one write.
    testWidgets('a block dropped on a tab\'s button stands last in it, the '
        'tab opened', (tester) async {
      final opened = await open(tester);
      final writes = opened.memory.writes.length;

      final mouse = await carry(
        tester,
        charts,
        button(tester, PanelTab.source),
      );
      expect(find.byKey(const Key('tab-source-aimed')), findsOneWidget);
      await mouse.up();
      await tester.pumpAndSettle();

      final layout = opened.window.layout;
      expect(layout.blocksOf(PanelTab.source), [
        CompactBlockKind.worktrees,
        CompactBlockKind.changes,
        CompactBlockKind.git,
        charts,
      ]);
      expect(layout.blocksOf(PanelTab.health), [
        CompactBlockKind.alerts,
        processes,
        devices,
      ]);
      expect(openTab(tester), PanelTab.source);
      expect(blockOn('window-right', charts), findsOneWidget);
      expect(opened.memory.writes.length, writes + 1);
      expect(
        WindowLayout.decode(opened.memory.writes.last)!
            .blocksOf(PanelTab.source),
        layout.blocksOf(PanelTab.source),
      );
    });

    /// A block let go on a button of a folded panel does not vanish: the
    /// panel unfolds on the tab it went to.
    testWidgets('a block dropped from the left on a button of a folded panel '
        'opens the panel on its tab', (tester) async {
      final opened = await openWindow(
        tester,
        helper,
        size: const Size(1400, 1600),
        layout: WindowLayout.initial
            .carriedToLeft(processes)
            .copyWith(
              tabMemory: {noProjectPlace: (tab: PanelTab.health, folded: true)},
            ),
        snapshot: snapshotJson(),
      );
      expect(find.byKey(const Key('window-right')), findsNothing);

      final mouse = await carry(
        tester,
        processes,
        button(tester, PanelTab.source),
      );
      await mouse.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('window-right')), findsOneWidget);
      expect(openTab(tester), PanelTab.source);
      expect(blockOn('window-right', processes), findsOneWidget);
      final layout = opened.window.layout;
      expect(layout.left, isEmpty);
      expect(layout.blocksOf(PanelTab.source), [
        CompactBlockKind.worktrees,
        CompactBlockKind.changes,
        CompactBlockKind.git,
        processes,
      ]);
      expect(
        WindowLayout.decode(opened.memory.writes.last)!
            .tabMemory[noProjectPlace],
        (tab: PanelTab.source, folded: false),
      );
    });

    testWidgets('a block held over a button for 600 ms opens its tab, and the '
        'carry goes on', (tester) async {
      final opened = await open(tester);

      final mouse = await carry(
        tester,
        devices,
        button(tester, PanelTab.source),
      );
      await tester.pump(_tabWait);
      await tester.pump();
      expect(openTab(tester), PanelTab.source);
      expect(
        blockOn('window-right', CompactBlockKind.worktrees),
        findsOneWidget,
      );
      expect(blockOn('window-right', devices), findsNothing);

      // Over the upper half of the worktrees, in the tab it opened.
      await mouse.moveTo(
        tester
                .getRect(blockOn('window-right', CompactBlockKind.worktrees))
                .topCenter +
            const Offset(0, 6),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('block-copy-worktrees')),
        findsOneWidget,
      );
      await mouse.up();
      await tester.pumpAndSettle();

      final layout = opened.window.layout;
      expect(layout.blocksOf(PanelTab.source), [
        devices,
        CompactBlockKind.worktrees,
        CompactBlockKind.changes,
        CompactBlockKind.git,
      ]);
      expect(layout.blocksOf(PanelTab.health), [
        CompactBlockKind.alerts,
        charts,
        processes,
      ]);
      expect(blockOn('window-right', devices), findsOneWidget);
      expect(openTab(tester), PanelTab.source);
    });

    testWidgets('a block passing over a button quicker does not open it', (
      tester,
    ) async {
      final opened = await open(tester);
      final before = opened.window.layout.encode();
      final writes = opened.memory.writes.length;

      final mouse = await carry(
        tester,
        devices,
        button(tester, PanelTab.source),
      );
      await tester.pump(_tabWait - const Duration(milliseconds: 1));
      // On, into the centre, which takes no block.
      await mouse.moveTo(
        tester.getCenter(find.byKey(const Key('window-centre'))),
      );
      await tester.pump(_tabWait);
      expect(openTab(tester), PanelTab.health);
      await mouse.up();
      await tester.pumpAndSettle();

      expect(opened.window.layout.encode(), before);
      expect(opened.memory.writes, hasLength(writes));
    });

    /// Review focus 3: «в той же вкладке» is no place to send it.
    testWidgets('a block dropped on the button of its own tab changes nothing '
        'and writes nothing', (tester) async {
      final opened = await open(tester);
      final before = opened.window.layout.encode();
      final writes = opened.memory.writes.length;

      // Processes stands in the middle of Health: last there would move it.
      final mouse = await carry(
        tester,
        processes,
        button(tester, PanelTab.health),
      );
      expect(find.byKey(const Key('tab-health-aimed')), findsNothing);
      await mouse.up();
      await tester.pumpAndSettle();

      expect(opened.window.layout.encode(), before);
      expect(opened.memory.writes, hasLength(writes));
    });

    /// The agents' group takes a block as one, and the incidents are of it:
    /// a block put down on them stands under the agents, never over them.
    testWidgets('a block dropped on the agents\' top stands under them', (
      tester,
    ) async {
      final opened = await open(tester);
      final agents = inside('window-left', find.byType(AgentsBlock));

      final mouse = await carry(
        tester,
        processes,
        tester.getRect(agents).topCenter + const Offset(0, 4),
      );
      await mouse.up();
      await tester.pumpAndSettle();

      expect(opened.window.layout.left, [processes]);
      expect(
        tester.getTopLeft(blockOn('window-left', processes)).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(agents).dy),
      );
    });

    /// The right side carried a block within its tab through the old
    /// right-hand list, which the tab does not draw.
    testWidgets('a block carried within its tab moves there', (tester) async {
      final opened = await open(tester);

      final mouse = await carry(
        tester,
        devices,
        tester.getRect(blockOn('window-right', charts)).topCenter +
            const Offset(0, 6),
      );
      await mouse.up();
      await tester.pumpAndSettle();

      expect(opened.window.layout.blocksOf(PanelTab.health), [
        CompactBlockKind.alerts,
        devices,
        charts,
        processes,
      ]);
      expect(
        tester.getTopLeft(blockOn('window-right', devices)).dy,
        lessThan(tester.getTopLeft(blockOn('window-right', charts)).dy),
      );
    });
  });

  /// The owner's word of 2026-11-02, «левую панель предлагаю сделать
  /// постоянной (не прятать)»: only the right side folds.
  testWidgets('the left side stands always; the right one folded goes whole '
      'and the window may be narrower', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());

    expect(widthOf(tester, 'window-left'), 300);
    expect(find.byKey(const Key('divider-left')), findsOneWidget);

    await hostSays(tester, 'toggleTab', {'tab': 'health'});
    expect(find.byKey(const Key('window-right')), findsNothing);
    expect(find.byKey(const Key('divider-right')), findsNothing);
    expect(WindowLayout.decode(opened.memory.writes.last)!.rightShut, isTrue);
    expect(
      told('setMinimumWindowSize', 'width').last,
      480 + 220 + WindowLayout.dividerWidth + TabRail.width,
    );

    await hostSays(tester, 'toggleTab', {'tab': 'health'});
    expect(widthOf(tester, 'window-right'), 300);
    expect(told('setMinimumWindowSize', 'width').last, 998);
  });

  /// ⌃⌘H, ⌃⌘G and ⌃⌘T are items of the «View» menu, so they arrive from
  /// the host, one message naming the tab: a tab not open opens, the panel
  /// unfolded; the open one's folds the panel, as its button does. The
  /// design of 2026-11-06, «Клавиши и меню «Вид»».
  testWidgets('toggleTab from the host toggles that tab', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    expect(openTab(tester), PanelTab.health);

    await hostSays(tester, 'toggleTab', {'tab': 'source'});
    expect(openTab(tester), PanelTab.source);
    expect(blockOn('window-right', CompactBlockKind.git), findsOneWidget);
    await hostSays(tester, 'toggleTab', {'tab': 'source'});
    expect(openTab(tester), isNull);
    expect(find.byKey(const Key('window-right')), findsNothing);
    await hostSays(tester, 'toggleTab', {'tab': 'tracker'});
    expect(openTab(tester), PanelTab.tracker);
    await hostSays(tester, 'toggleTab', {'tab': 'health'});
    expect(openTab(tester), PanelTab.health);
    expect(WindowLayout.decode(opened.memory.writes.last)!.rightShut, isFalse);

    // A word this build lacks changes nothing and writes nothing.
    final writes = opened.memory.writes.length;
    await hostSays(tester, 'toggleTab', {'tab': 'sideways'});
    await hostSays(tester, 'toggleTab', {});
    expect(openTab(tester), PanelTab.health);
    expect(opened.memory.writes.length, writes);
  });

  testWidgets('a divider moves its side within its limits and is written '
      'once the drag ends', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    final before = opened.memory.writes.length;
    // The owner's task of 2026-11-11, «можем сделать изменение ширины панелей
    // кратным ширине символов в консоли?»: a side stops where the centre
    // holds whole columns of the console's font, a column from the pointer
    // at most.
    final column = consoleCell().width;
    void wholeColumns() {
      final centre = tester.getSize(find.byKey(const Key('window-centre')));
      expect(
        centre.width - (centre.width / column).floor() * column,
        lessThan(1),
      );
    }

    await tester.drag(
      find.byKey(const Key('divider-left')),
      const Offset(100, 0),
    );
    await tester.pumpAndSettle();
    expect(widthOf(tester, 'window-left'), closeTo(400, column));
    wholeColumns();
    expect(opened.memory.writes.length, before + 1);

    await tester.drag(
      find.byKey(const Key('divider-left')),
      const Offset(300, 0),
    );
    await tester.pumpAndSettle();
    // At its limit it stops at the last whole column inside it.
    expect(
      widthOf(tester, 'window-left'),
      inInclusiveRange(480.0 - column, 480.0),
    );
    wholeColumns();

    await tester.drag(
      find.byKey(const Key('divider-right')),
      const Offset(-60, 0),
    );
    await tester.pumpAndSettle();
    expect(widthOf(tester, 'window-right'), closeTo(360, column));
    wholeColumns();
  });

  /// The line of a divider stands at the console's edge: in the middle, the
  /// two points past it on the console's side showed as a strip of the
  /// panel's colour. The owner's word of 2026-10-21, «я бы лучше просто
  /// сдвинул яркую полосу к краю».
  testWidgets('the line of a divider stands at the console\'s edge', (
    tester,
  ) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    final centre = tester.getRect(find.byKey(const Key('window-centre')));

    Rect line(String divider) => tester.getRect(
      find.descendant(
        of: find.byKey(Key('$divider-line')),
        matching: find.byType(VerticalDivider),
      ),
    );
    expect(line('divider-left').right, centre.left);
    expect(line('divider-right').left, centre.right);
  });

  /// The owner's word of 2026-11-09: «из-за него у нас слева больше
  /// пространства, чем справа, и есть разрывы между границей и разделителями
  /// блоков. можем разделитель сделать через Stack, чтобы он был сверху, но
  /// не отнимал место?». The row keeps the line alone, a side's lines run up
  /// to it, and the grip lies over the line, either side of it.
  testWidgets('a divider takes only its line from the row; its grip lies '
      'over it', (tester) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    for (final (side, divider) in [
      ('window-left', 'divider-left'),
      ('window-right', 'divider-right'),
    ]) {
      final panel = tester.getRect(find.byKey(Key(side)));
      final line = tester.getRect(find.byKey(Key('$divider-line')));
      final grip = tester.getRect(find.byKey(Key(divider)));
      expect(line.width, 1, reason: divider);
      expect(
        side == 'window-left' ? panel.right : panel.left,
        side == 'window-left' ? line.left : line.right,
        reason: '$side meets its line',
      );
      expect(grip.left, lessThan(line.left), reason: divider);
      expect(grip.right, greaterThan(line.right), reason: divider);
      expect(grip.center.dx, closeTo(line.center.dx, 0.5), reason: divider);
    }
  });

  /// Review fix: a drag notifies the layout on every move of the pointer,
  /// and the Overview's charts fold up to a day of samples each time they
  /// are built. The centre listens to what it shows by itself; a divider is
  /// not its business.
  testWidgets('a divider drag does not build the centre again', (tester) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    final before = tester.widget<CentrePages>(find.byType(CentrePages));

    await tester.drag(
      find.byKey(const Key('divider-left')),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();

    expect(widthOf(tester, 'window-left'), 360);
    final after = tester.widget<CentrePages>(find.byType(CentrePages));
    expect(identical(before, after), isTrue);
  });

  /// Review focus 2: a frame restored from a wider screen, or the frames
  /// before the host has widened the window.
  testWidgets('a window narrower than its minimum draws without overflow', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      size: const Size(700, 700),
      snapshot: snapshotJson(),
    );

    expect(tester.takeException(), isNull);
    expect(told('setMinimumWindowSize', 'width'), [998]);
    expect(widthOf(tester, 'window-left'), 220.0);
    expect(find.byKey(const Key('window-centre')), findsOneWidget);
  });

  /// Before any snapshot nothing else changes the layout, so only the start
  /// itself can tell the host: a window restored too narrow is widened by it.
  testWidgets('tells the host its minimum width at start', (tester) async {
    await openWindow(tester, helper, size: const Size(700, 700));

    expect(told('setMinimumWindowSize', 'width'), [998]);
    expect(told('setMinimumWindowSize', 'height'), [480]);
  });

  /// The least sizes are settings (task 564).
  testWidgets('tells the host the least size the settings file says', (
    tester,
  ) async {
    final opened = await openWindow(tester, helper);
    opened.window.takeSettings(
      (layout) => layout.withValues(
        WindowValues.fromJson({
          'window.centre_least': 600,
          'window.height_least': 700,
        })!,
      ),
    );
    await tester.pump();
    expect(told('setMinimumWindowSize', 'width'), [998, 1118]);
    expect(told('setMinimumWindowSize', 'height'), [480, 700]);
  });

  /// Task 564: the host's own shortcuts are the defaults; a refusal is told
  /// again on the next change.
  testWidgets('tells the host the shortcuts in force, at start and on a '
      'change', (tester) async {
    final opened = await openWindow(tester, helper);
    Object? at(Object? keys, String name) =>
        switch ((keys! as Map)['keys.$name']) {
          final Map<Object?, Object?> keys => keys['key'],
          _ => null,
        };
    List<Object?> calls() => [
      for (final call in host.calls)
        if (call.method == 'setMenuKeys') call.arguments,
    ];
    expect(calls(), hasLength(1));
    expect(calls().single! as Map, hasLength(WindowAction.values.length));
    expect(at(calls().single, 'terminal'), 'j');

    void settle(Map<String, Object?> said) => opened.window.takeSettings(
      (layout) => layout.withValues(WindowValues.fromJson(said)!),
    );
    settle({'keys.terminal': 'shift+cmd+k', 'keys.history': ''});
    await tester.pump();
    expect(calls(), hasLength(2));
    expect(at(calls().last, 'terminal'), 'k');
    expect(at(calls().last, 'history'), isNull);

    settle({
      'keys.terminal': 'shift+cmd+k',
      'keys.history': '',
      'pointer.tip_wait': 900,
    });
    await tester.pump();
    expect(calls(), hasLength(2), reason: 'none of them changed');
  });

  /// A chart rather than the heading of the charts: on the right the
  /// heading folds the block, by the owner's word of 2026-11-09.
  testWidgets('a chart on a side opens its page in the centre, and the title '
      'names it', (tester) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    await hostSays(tester, 'openSection', {'section': 'settings'});

    await tester.tap(
      inside('window-right', find.byKey(const Key('opens-memory'))),
    );
    await tester.pumpAndSettle();

    expect(
      inside('window-centre', find.byKey(DashboardSection.overview.key)),
      findsOneWidget,
    );
    expect(
      told('setWindowTitle', 'title').last,
      'saqlume · coding agent console — Overview',
    );
  });

  testWidgets('the host opens a section in the centre', (tester) async {
    await openWindow(tester, helper, snapshot: snapshotJson());

    await hostSays(tester, 'openSection', {'section': 'settings'});

    expect(find.byKey(DashboardSection.settings.key), findsOneWidget);
    expect(
      told('setWindowTitle', 'title').last,
      'saqlume · coding agent console — Settings',
    );
  });

  /// Review focus 5.
  testWidgets('the title follows the language', (tester) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    expect(
      told('setWindowTitle', 'title').last,
      'saqlume · coding agent console — Overview',
    );

    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await tester.pumpAndSettle();

    expect(
      told('setWindowTitle', 'title').last,
      'saqlume · coding agent console — Обзор',
    );
  });

  /// TODO.md, the owner's, 2026-11-11: the strip over the bottom terminal
  /// wears «цвет ... из раздела терминалов», whatever is on the panel.
  testWidgets("the window tells the Terminals section's colour from the "
      'settings', (tester) async {
    SectionPaint told() => tester
        .widget<SessionSectionsScope>(find.byType(SessionSectionsScope))
        .notifier!
        .terminals;
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        settings: settingsJson(
          sectionColours: [
            {'name': 'agents_terminals', 'colour': 'teal'},
          ],
        ),
      ),
    );
    expect(
      told(),
      const SectionPaint(hue: SectionHue.teal, step: 0, byOwner: true),
    );

    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    expect(told(), defaultSectionPaint, reason: 'grey once he took it away');
  });

  /// The owner's word of 2026-10-17: when this build and its helper were
  /// made moves from the foot of the left side into the About panel, and is
  /// said in a debug build only, as it was.
  testWidgets('a debug window hands the About panel when it and its helper '
      'were built', (tester) async {
    helper.reply('hello', {'built_at': '2026-09-05T00:05:00.000Z'});
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      builtAt: DateTime(2026, 9, 4, 22, 14),
    );

    expect(told('setAboutLines', 'lines').last, [
      words.aboutBuiltAt(formatDayAndTime(words, DateTime(2026, 9, 4, 22, 14))),
      // The wire carries UTC and the line is drawn in the machine's own time.
      words.aboutHelperBuiltAt(
        formatDayAndTime(words, DateTime.parse('2026-09-05T00:05:00.000Z')),
      ),
    ]);
    expect(
      find.textContaining('22:14'),
      findsNothing,
      reason: 'the left side says it no more',
    );
  });

  /// A release says nothing there: the moments answer a question only the
  /// owner asks, and AppKit's panel names the version by itself.
  testWidgets('a release hands the About panel nothing', (tester) async {
    helper.reply('hello', {'built_at': '2026-09-05T00:05:00.000Z'});
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      builtAt: DateTime(2026, 9, 4, 22, 14),
      showBuildMoments: false,
    );

    expect(told('setAboutLines', 'lines'), isEmpty);
    expect(find.textContaining('22:14'), findsNothing);
  });

  /// Told on a change only: the controller notifies on every snapshot, and
  /// the words follow the language. A helper too old to know its moment
  /// leaves the build's own line.
  testWidgets('the About panel is told again only when its words change', (
    tester,
  ) async {
    final built = DateTime(2026, 9, 4, 22, 14);
    await openWindow(tester, helper, snapshot: snapshotJson(), builtAt: built);
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();

    expect(told('setAboutLines', 'lines'), [
      [words.aboutBuiltAt(formatDayAndTime(words, built))],
    ]);

    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await tester.pumpAndSettle();

    final russian = lookupAppLocalizations(const Locale('ru'));
    expect(told('setAboutLines', 'lines'), hasLength(2));
    expect(told('setAboutLines', 'lines').last, [
      russian.aboutBuiltAt(formatDayAndTime(russian, built)),
    ]);
  });

  /// Review focus 3: the layout is the app's, so the window is laid out the
  /// way it was left before the helper has said a word.
  testWidgets('lays out before the helper answers', (tester) async {
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial
          .resized(WindowSide.left, 360, windowWidth: 1400)
          .foldedRight(),
    );

    expect(widthOf(tester, 'window-left'), 360);
    expect(find.byKey(const Key('window-right')), findsNothing);
    expect(find.byKey(const Key('window-centre')), findsOneWidget);
  });

  /// Review focus 3: the panel's arrangement is taken over once, from the
  /// first snapshot, and the helper's field is not read after that.
  testWidgets('the seed comes with the first snapshot and only once', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            {'id': 'processes', 'shown': true},
            {'id': 'devices', 'shown': false},
          ],
        ),
      ),
    );

    // Hidden then, last in its tab now: there is no hiding.
    expect(
      opened.window.layout.blocksOf(PanelTab.health).first,
      CompactBlockKind.processes,
    );
    expect(
      opened.window.layout.blocksOf(PanelTab.health).last,
      CompactBlockKind.devices,
    );
    final writes = opened.memory.writes.length;

    helper.publish(
      snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            {'id': 'devices', 'shown': true},
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      opened.window.layout.blocksOf(PanelTab.health).first,
      CompactBlockKind.processes,
    );
    expect(opened.memory.writes.length, writes);
  });

  /// Review focus 4, rewritten by the design of 2026-11-06: «Скрыть» goes
  /// (the owner's word of 23:29), and a block hidden before the tabs stands
  /// in its tab, so a tab draws its blocks hidden or not and never says
  /// they all are.
  testWidgets('a tab draws its blocks hidden or not', (tester) async {
    final layout = WindowLayout.fromJson({
      'right': [for (final kind in WindowLayout.movable) kind.name],
      'hidden': [for (final kind in WindowLayout.movable) kind.name],
    })!;
    await openWindow(tester, helper, layout: layout, snapshot: snapshotJson());

    expect(openTab(tester), PanelTab.health);
    expect(blockOn('window-right', CompactBlockKind.charts), findsOneWidget);
    expect(find.text(words.panelNoBlocks), findsNothing);
  });

  /// The same on the left: with «Скрыть» gone, a block hidden there before
  /// the tabs would have nothing to bring it back, and goes to its tab.
  testWidgets('a block hidden on the left before the tabs stands in its '
      'tab', (tester) async {
    final layout = WindowLayout.fromJson({
      'left': ['devices'],
      'right': ['charts', 'processes'],
      'hidden': ['devices'],
    })!;
    await openWindow(tester, helper, layout: layout, snapshot: snapshotJson());

    expect(blockOn('window-left', CompactBlockKind.devices), findsNothing);
    expect(blockOn('window-right', CompactBlockKind.devices), findsOneWidget);
  });

  /// The Window card the sentence of an empty side led to went with the
  /// tabs: a tab with no blocks says where they come from, and leads
  /// nowhere.
  testWidgets('a tab every block was carried away from asks for one', (
    tester,
  ) async {
    var layout = WindowLayout.initial;
    for (final kind in layout.blocksOf(PanelTab.source)) {
      layout = layout.carriedToLeft(kind);
    }
    final opened = await openWindow(
      tester,
      helper,
      layout: layout,
      snapshot: snapshotJson(),
    );
    await tester.tap(find.byKey(const Key('tab-source')));
    await tester.pumpAndSettle();

    final sentence = inside('window-right', find.text(words.panelNoBlocks));
    expect(sentence, findsOneWidget);

    await tester.tap(sentence);
    await tester.pumpAndSettle();
    expect(opened.controller.section, DashboardSection.overview);
  });

  /// Moved here from the panel: the window is what remembers the theme now.
  testWidgets('opens in the theme it was in last time, and writes the '
      'helper\'s down once', (tester) async {
    await openWindow(tester, helper, initialTheme: AppTheme.dark);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );

    helper.publish(snapshotJson(settings: settingsJson(theme: 'light')));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(settings: settingsJson(theme: 'light')));
    await tester.pumpAndSettle();

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );
    expect(told('rememberTheme', 'theme'), ['light']);
  });

  /// The title bar is the system's, above the content: the three areas start
  /// at the top of what Flutter is given, with no strip of the app's own.
  testWidgets('the three areas start at the top, under the system title bar', (
    tester,
  ) async {
    await openWindow(tester, helper, snapshot: snapshotJson());

    for (final area in ['window-left', 'window-centre', 'window-right']) {
      expect(tester.getTopLeft(find.byKey(Key(area))).dy, 0, reason: area);
    }
  });

  /// Decision 10 of the step 2 plan: the centre comes up on the console it
  /// showed when the window was last closed, named by its row.
  testWidgets('a console remembered in the layout opens in the centre', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
    );

    expect(inside('window-centre', find.byType(ConsoleView)), findsOneWidget);
    expect(find.byKey(DashboardSection.alerts.key), findsNothing);
    expect(opened.consoles.world.spawns.single.arguments, [
      'attach',
      '975e0f1b',
    ]);
    expect(
      told('setWindowTitle', 'title').last,
      // The session is named by its heading over the console.
      'saqlume · coding agent console',
    );
  });

  /// The owner's task of 2026-11-11: «перенеси строку статуса вниз на всю
  /// ширину приложения. фон такой же как у панелей ... добавь туда (справа)
  /// значение нагрузки процессора со значком и нагрев в виде какого-нибудь
  /// значка - например, цветного термометра».
  testWidgets('the status bar runs under the whole window, the machine on '
      'its right', (tester) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        host: hostSampleJson(cpuPercent: 42.4, thermalState: 'serious'),
      ),
    );

    final bar = find.byKey(const ValueKey('window-status-bar'));
    final window = tester.getRect(find.byType(SaqlumeWindow));
    final drawn = tester.getRect(bar);
    expect(drawn.left, window.left);
    expect(drawn.right, window.right);
    expect(drawn.bottom, window.bottom);
    expect(drawn.height, 1 + SessionStatusLine.height);
    for (final area in ['window-left', 'window-centre', 'window-right']) {
      expect(
        tester.getRect(find.byKey(Key(area))).bottom,
        lessThanOrEqualTo(drawn.top),
        reason: area,
      );
    }
    expect(
      tester.getRect(find.byType(TabRail)).bottom,
      lessThanOrEqualTo(drawn.top),
    );
    // In the panels' theme, on the ground of the column of tab buttons:
    // «цвет фона как фон, где размещены вкладки правой панели»; the line
    // over it the panels' dividers' own, «полосу разделитель сделай цветом
    // как разделитель у панели» (the owner, 2026-11-11).
    final sides = Theme.of(
      tester.element(find.byKey(const ValueKey('status-bar-cpu'))),
    );
    expect(
      tester
          .widget<Theme>(
            find
                .descendant(
                  of: find.byKey(const Key('window-left')),
                  matching: find.byType(Theme),
                )
                .first,
          )
          .data
          .colorScheme
          .surface,
      sides.colorScheme.surface,
    );
    final ground = tester.widget<DecoratedBox>(bar).decoration as BoxDecoration;
    final rail =
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: find.byType(TabRail),
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;
    expect(ground.color, rail.color);
    final divider = tester.element(find.byType(VerticalDivider).first);
    expect(
      (ground.border! as Border).top.color,
      DividerTheme.of(divider).color ??
          Theme.of(divider).colorScheme.outlineVariant,
    );

    // The overview in the centre, no session: the machine alone.
    expect(find.byKey(const ValueKey('session-status-line')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('status-bar-cpu')),
        matching: find.text('42%'),
      ),
      findsOneWidget,
    );
    // Calm load in the bar's quiet grey, where the chart is green: «процент
    // нагрузки делай цветом как на графике. только вместо зеленого серый».
    final quiet = quietIn(sides, sides.textTheme.bodySmall, null)!.color;
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('status-bar-cpu')),
              matching: find.text('42%'),
            ),
          )
          .style
          ?.color,
      quiet,
    );
    // The chip in the load's colour, as the memory's stick: «в статусбаре
    // пусть значки памяти и cpu тоже меняют цвет» (the owner's TODO.md,
    // 2026-11-16).
    expect(
      tester
          .widget<AgentMark>(
            find.descendant(
              of: find.byKey(const ValueKey('status-bar-cpu')),
              matching: find.byType(AgentMark),
            ),
          )
          .color,
      quiet,
    );
    final heat = find.byKey(const ValueKey('status-bar-heat'));
    final thermometer = tester.widget<HeatSign>(
      find.descendant(of: heat, matching: find.byType(HeatSign)),
    );
    expect(thermometer.level, ThermalLevel.serious);
    expect(thermometer.fill, MetricChart.warmWords(Brightness.light));
    expect(tester.getRect(heat).right, lessThanOrEqualTo(drawn.right));
    // A dot between the load and the heat, as between each two: «между cpu
    // и термометром нужна средняя точка» (the owner, 2026-11-11).
    final cpu = tester.getRect(find.byKey(const ValueKey('status-bar-cpu')));
    final dots = find.descendant(of: bar, matching: find.text('  ·  '));
    expect(
      tester
          .widgetList(dots)
          .map((dot) => tester.getRect(find.byWidget(dot)))
          .where(
            (dot) =>
                dot.left >= cpu.right && dot.right <= tester.getRect(heat).left,
          ),
      hasLength(1),
    );
    expect(
      tester.getRect(heat).left,
      greaterThan(tester.getRect(find.byKey(const Key('window-centre'))).left),
    );
  });

  /// «процент нагрузки делай цветом как на графике. только вместо зеленого
  /// серый. термометр ... вместо зеленого серый» (the owner, 2026-11-11):
  /// the load by the load rule's bands, the heat by its level, the calm of
  /// either grey.
  testWidgets('the status bar colours the load as its chart and the heat by '
      'its level, calm grey', (tester) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        host: hostSampleJson(cpuPercent: 80, thermalState: 'fair'),
      ),
    );
    final load = find.descendant(
      of: find.byKey(const ValueKey('status-bar-cpu')),
      matching: find.text('80%'),
    );
    // Between the rule's «stays open» and «opens», the fallback 75 and 85.
    expect(
      tester.widget<Text>(load).style?.color,
      MetricChart.warmWords(Brightness.light),
    );
    // Its chip as well: «в статусбаре пусть значки памяти и cpu тоже меняют
    // цвет» (the owner's TODO.md, 2026-11-16).
    expect(
      tester
          .widget<AgentMark>(
            find.descendant(
              of: find.byKey(const ValueKey('status-bar-cpu')),
              matching: find.byType(AgentMark),
            ),
          )
          .color,
      MetricChart.warmWords(Brightness.light),
    );
    expect(
      tester
          .widget<HeatSign>(
            find.descendant(
              of: find.byKey(const ValueKey('status-bar-heat')),
              matching: find.byType(HeatSign),
            ),
          )
          .fill,
      thermalFairWords(Brightness.light),
    );

    final sides = Theme.of(tester.element(load));
    final quiet = quietIn(sides, sides.textTheme.bodySmall, null)!.color;
    const bands = LoadBands.fallback;
    expect(loadColour(sides, 40, bands), quiet);
    expect(loadColour(sides, 75, bands), quiet);
    expect(
      loadColour(sides, 92, bands),
      MetricChart.hotWords(Brightness.light),
    );
    expect(heatColour(sides, ThermalLevel.nominal), quiet);
    expect(heatColour(sides, ThermalLevel.unknown), quiet);
    expect(
      heatColour(sides, ThermalLevel.serious),
      MetricChart.warmWords(Brightness.light),
    );
    expect(
      heatColour(sides, ThermalLevel.critical),
      MetricChart.hotWords(Brightness.light),
    );
  });

  /// «настройки сделай сразу в контекстном меню (только показать/убрать).
  /// из окна настроек их убери» (the owner, 2026-11-11): the right button
  /// anywhere on the bar opens a menu of ticks, one a press, and the menu
  /// stays for the next.
  testWidgets('the right button on the status bar opens its menu, where its '
      'parts are shown and taken off', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
      // The scope that hands the window's heading down stands with the
      // signs'.
      signsFollowView: true,
    );
    final cpu = find.byKey(const ValueKey('status-bar-cpu'));
    final processor = find.byKey(const ValueKey('status-bar-item-processor'));
    final branch = find.byKey(const ValueKey('status-bar-part-branch'));
    expect(processor, findsNothing);
    expect(cpu, findsOneWidget);
    // On the session's name as anywhere on the bar.
    await tester.tap(
      find.byKey(const ValueKey('session-status-name')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    for (final item in StatusBarItem.values) {
      expect(
        find.byKey(ValueKey('status-bar-item-${item.name}')),
        findsOneWidget,
        reason: item.name,
      );
    }
    expect(branch, findsOneWidget);
    expect(
      find.byKey(const ValueKey('status-bar-exact-times')),
      findsOneWidget,
    );
    expect(find.text('Status Line Settings…'), findsNothing);

    await tester.tap(processor);
    await tester.pumpAndSettle();
    expect(cpu, findsNothing);
    expect(
      opened.window.layout.sessionHeading.shows(StatusBarItem.processor),
      isFalse,
      reason: 'kept with the window',
    );
    expect(processor, findsOneWidget, reason: 'the menu stays open');
    await tester.tap(processor);
    await tester.pumpAndSettle();
    expect(cpu, findsOneWidget);

    await tester.tap(branch);
    await tester.pumpAndSettle();
    expect(
      opened.window.layout.sessionHeading.parts
          .firstWhere((choice) => choice.part == SessionHeadingPart.branch)
          .shown,
      isFalse,
    );
  });

  /// What the menu takes off stands no more, and what it puts back stands
  /// again, at once.
  testWidgets('the status bar leaves out what the menu takes off', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.withSessionHeading(
        SessionHeading.initial.withItem(StatusBarItem.processor, false),
      ),
      snapshot: snapshotJson(),
      // The scope that hands the window's heading down stands with the
      // signs'.
      signsFollowView: true,
    );
    final cpu = find.byKey(const ValueKey('status-bar-cpu'));
    final heat = find.byKey(const ValueKey('status-bar-heat'));
    expect(cpu, findsNothing);
    expect(heat, findsOneWidget);

    opened.window.setSessionHeading(
      SessionHeading.initial.withItem(StatusBarItem.heat, false),
    );
    await tester.pump();
    expect(cpu, findsOneWidget);
    expect(heat, findsNothing);
  });

  /// «ждущие сессии (одним значком как в системном статусе), добавь
  /// происшествия, память, не спать, связь с helper» (the owner,
  /// 2026-11-11): left of the machine, in [StatusBarItem]'s order, the
  /// incidents first, «происшествия пусть будут первыми в строке».
  testWidgets('the status bar shows the incidents, the agents, keep awake, '
      'the helper and the memory before the machine', (tester) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        host: hostSampleJson(
          memoryUsedBytes: 24 * 1024 * 1024 * 1024,
          memoryTotalBytes: 32 * 1024 * 1024 * 1024,
          memoryPressure: 'warning',
        ),
        incidents: [
          incidentJson(),
          incidentJson(id: 'incident-2', severity: 'critical'),
        ],
      ),
    );
    final lefts = [
      for (final key in [
        'status-bar-incidents',
        'status-bar-agents',
        'status-bar-sleep',
        'status-bar-helper',
        'status-bar-memory',
        'status-bar-cpu',
        'status-bar-heat',
      ])
        tester.getRect(find.byKey(ValueKey(key))).left,
    ];
    expect(lefts, orderedEquals([...lefts]..sort()));

    Text textIn(String key, String text) => tester.widget<Text>(
      find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text)),
    );
    // Two open, one critical: the count in the worst one's colour, the red
    // the machine's own words are in on a light ground (task 506).
    expect(
      textIn('status-bar-incidents', '2').style?.color,
      MetricChart.hotWords(Brightness.light),
    );
    expect(
      tester
          .widget<AgentMark>(
            find.descendant(
              of: find.byKey(const ValueKey('status-bar-incidents')),
              matching: find.byType(AgentMark),
            ),
          )
          .sign,
      AgentSign.error,
    );
    // Three quarters of the memory, under the kernel's warning: orange as
    // the memory chart draws it.
    expect(
      textIn('status-bar-memory', '75%').style?.color,
      MetricChart.warmWords(Brightness.light),
    );
    // Its stick in that colour too: «в статусбаре пусть значки памяти
    // и cpu тоже меняют цвет» (the owner's TODO.md, 2026-11-16).
    final stick = find.descendant(
      of: find.byKey(const ValueKey('status-bar-memory')),
      matching: find.byWidgetPredicate(
        (widget) => widget is AgentMark && widget.sign == AgentSign.memory,
      ),
    );
    expect(stick, findsOneWidget);
    expect(
      tester.widget<AgentMark>(stick).color,
      MetricChart.warmWords(Brightness.light),
    );
    // The helper answers: its plug, not crossed.
    expect(
      tester
          .widget<AgentMark>(
            find.descendant(
              of: find.byKey(const ValueKey('status-bar-helper')),
              matching: find.byType(AgentMark),
            ),
          )
          .sign,
      AgentSign.plug,
    );
  });

  /// The window of a Claude session signed in as c1 in the centre, and the
  /// limits of [logins] from the helper.
  Future<WindowCase> openWithSession(
    WidgetTester tester, {
    String centre = 'c1',
    List<String?> logins = const ['c1'],
    Size size = const Size(1000, 900),
  }) => openWindow(
    tester,
    helper,
    size: size,
    layout: WindowLayout.initial.showing(
      DashboardSection.alerts,
      job: '975e0f1b',
    ),
    snapshot: snapshotJson(
      agents: [
        agentSessionJson(
          name: 'kj',
          vendor: 'claude',
          jobId: '975e0f1b',
          accountSlot: centre,
        ),
      ],
      rateLimits: [for (final login in logins) _limitsJson(login)],
    ),
    // The scope that hands the window's heading down stands with the
    // signs'.
    signsFollowView: true,
  );

  /// «перемести индикатор к правой группе, также через среднюю точку» (the
  /// owner, 2026-12-04): the first of the right end's items, as they stand in
  /// [StatusBarItem], a dot between it and the next.
  testWidgets('the status bar sets the Claude limits first among the right '
      'end\'s items, a dot after them', (tester) async {
    // Wide enough for the login in two thirds of the room beside the
    // session's line, in the test's type.
    await openWithSession(tester, size: const Size(1400, 900));
    expect(
      tester
          .renderObject<RenderStatusBarRow>(find.byType(StatusBarRow))
          .shownOf(StatusBarLeave.first),
      1,
    );
    final limits = find.byKey(const ValueKey('status-bar-limits'));
    final line = find.byKey(const ValueKey('session-status-line'));
    final incidents = find.byKey(const ValueKey('status-bar-incidents'));
    expect(limits, findsOneWidget);
    final at = tester.getRect(limits);
    // The session's line takes all the room up to the right end, the limits
    // its first item.
    expect(tester.getRect(line).right, moreOrLessEquals(at.left - 12));
    final dots = [
      for (final dot in find.text('  ·  ').evaluate())
        tester.getRect(find.byWidget(dot.widget)),
    ];
    expect(
      dots.where(
        (dot) =>
            (dot.left - at.right).abs() < 0.5 &&
            (dot.right - tester.getRect(incidents).left).abs() < 0.5,
      ),
      hasLength(1),
      reason: 'a dot between the limits and the incidents',
    );
    final words = tester.getRect(line).right;
    expect(
      dots.where((dot) => dot.left >= words && dot.right <= at.left),
      isEmpty,
      reason: 'nothing of the right end before them',
    );
  });

  /// «лимиты cluade показывать всегда для всех аккаунтов. название аккаунта
  /// сразу после значка claude» (the owner, 2026-12-08, task 232), in place
  /// of the centre session's own login alone of 2026-12-04.
  testWidgets('the status bar shows the limits of every login, a dot between '
      'two, with a session of another login in the centre or none', (
    tester,
  ) async {
    final limits = find.byKey(const ValueKey('status-bar-limits'));
    Map<String, Object?> snapshot(
      List<String?> logins, {
      bool session = true,
    }) => snapshotJson(
      agents: [
        if (session)
          agentSessionJson(
            name: 'kj',
            vendor: 'claude',
            jobId: '975e0f1b',
            accountSlot: 'c2',
          ),
      ],
      rateLimits: [for (final login in logins) _limitsJson(login)],
    );
    // Wide enough for three logins in the test's type, whose every letter
    // is as wide as the type is high.
    await openWithSession(
      tester,
      centre: 'c2',
      logins: ['c1'],
      size: const Size(3000, 900),
    );
    expect(find.byKey(const ValueKey('session-status-line')), findsOneWidget);
    expect(limits, findsOneWidget, reason: 'c1, though not the session\'s');
    expect(
      find.descendant(of: limits, matching: find.textContaining('c1 5')),
      findsOneWidget,
    );

    helper.publish(snapshot([null, 'c1', 'c2']));
    await tester.pumpAndSettle();
    expect(limits, findsNWidgets(3));
    expect(
      tester
          .renderObject<RenderStatusBarRow>(find.byType(StatusBarRow))
          .shownOf(StatusBarLeave.first),
      3,
    );
    // In the helper's order, the shared login first, each named.
    final at = [
      for (final word in ['shared', 'c1', 'c2'])
        tester.getRect(
          find.ancestor(of: find.textContaining('$word 5'), matching: limits),
        ),
    ];
    expect(at[0].right, lessThan(at[1].left));
    expect(at[1].right, lessThan(at[2].left));
    final dots = [
      for (final dot in find.text('  ·  ').evaluate())
        tester.getRect(find.byWidget(dot.widget)),
    ];
    for (final (left, right) in [(at[0], at[1]), (at[1], at[2])]) {
      expect(
        dots.where(
          (dot) =>
              (dot.left - left.right).abs() < 0.5 &&
              (dot.right - right.left).abs() < 0.5,
        ),
        hasLength(1),
        reason: 'a dot between two logins',
      );
    }

    // No session in the centre: the numbers stay.
    helper.publish(snapshot(['c1', 'c2'], session: false));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('session-status-line')),
      findsNothing,
      reason: 'no session in the centre',
    );
    expect(limits, findsNWidgets(2));
    expect(
      tester
          .renderObject<RenderStatusBarRow>(find.byType(StatusBarRow))
          .shownOf(StatusBarLeave.first),
      2,
      reason: 'both shown, not only in the tree',
    );
    expect(find.byKey(const ValueKey('status-bar-cpu')), findsOneWidget);
  });

  /// More logins than room never push the bar past the window's edge: the
  /// limits take at most two thirds of what the machine's items leave the
  /// session's line and them, as many logins from the first as fit whole.
  testWidgets('the status bar keeps of the limits the logins that fit whole '
      'in two thirds of the room beside the session\'s line', (tester) async {
    await openWithSession(
      tester,
      logins: [null, 'c1', 'c2'],
      size: const Size(1700, 900),
    );
    expect(tester.takeException(), isNull, reason: 'no overflow');
    final row = tester.renderObject<RenderStatusBarRow>(
      find.byType(StatusBarRow),
    );
    expect(row.shownOf(StatusBarLeave.first), inInclusiveRange(1, 2));
    final line = tester.getRect(
      find.byKey(const ValueKey('session-status-line')),
    );
    final end = tester
        .getRect(find.byKey(const ValueKey('status-bar-incidents')))
        .left;
    final room = end - line.left;
    expect(
      end - line.right,
      lessThanOrEqualTo(room * 2 / 3),
      reason: 'two thirds of the session\'s line, the gap and the limits',
    );
    expect(
      line.width,
      greaterThanOrEqualTo(room / 3 - 12 - 0.5),
      reason: 'the session\'s line keeps its third, less the gap',
    );
    // The first login stands first.
    final shared = tester.getRect(find.textContaining('shared 5'));
    expect(shared.left, greaterThan(line.right));
    expect(shared.right, lessThan(end));
  });

  /// With no session's line beside them, nothing keeps the limits to two
  /// thirds of the room: «лимиты cluade показывать всегда для всех
  /// аккаунтов» (the owner, 2026-12-08).
  testWidgets('the status bar gives the limits the whole room with no '
      'session in the centre', (tester) async {
    await openWindow(
      tester,
      helper,
      size: const Size(1700, 900),
      snapshot: snapshotJson(
        rateLimits: [
          for (final login in [null, 'c1', 'c2']) _limitsJson(login),
        ],
      ),
    );
    expect(tester.takeException(), isNull, reason: 'no overflow');
    expect(find.byKey(const ValueKey('session-status-line')), findsNothing);
    final row = tester.renderObject<RenderStatusBarRow>(
      find.byType(StatusBarRow),
    );
    expect(row.shownOf(StatusBarLeave.first), 3);
    final end = tester
        .getRect(find.byKey(const ValueKey('status-bar-incidents')))
        .left;
    expect(
      end - tester.getRect(find.textContaining('shared 5')).left,
      greaterThan(
        (end - tester.getRect(find.byType(StatusBarRow)).left) * 2 / 3,
      ),
      reason: 'the case needs more than two thirds of the room',
    );
  });

  /// A login none of whose sessions runs keeps its last numbers in the
  /// helper's book, and a helper with monitoring off sends no snapshot to
  /// draw the bar again: the bar does it itself, on the clock.
  testWidgets('the status bar fades a login\'s limits after an hour and '
      'takes them off after a day, with no new snapshot', (tester) async {
    await openWithSession(tester);
    final limits = find.byKey(const ValueKey('status-bar-limits'));
    final fade = find.ancestor(of: limits, matching: find.byType(Opacity));
    expect(limits, findsOneWidget);
    expect(fade, findsNothing);

    await tester.pump(const Duration(hours: 1, seconds: 1));
    expect(limits, findsOneWidget);
    expect(fade, findsOneWidget, reason: 'over an hour old');

    await tester.pump(const Duration(hours: 23));
    expect(limits, findsNothing, reason: 'over a day old');
  });

  testWidgets('the status bar\'s card of a login goes with its item, never '
      'to the login after it', (tester) async {
    await openWithSession(
      tester,
      logins: ['c1', 'c2'],
      size: const Size(3000, 900),
    );
    final card = find.byKey(const ValueKey('status-bar-limits-card'));
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    await pointer.moveTo(tester.getCenter(find.textContaining('c1 5')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.textContaining('c1')),
      findsWidgets,
    );
    await pointer.moveTo(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget, reason: 'the pointer on the card');

    // c1's numbers are now two days old: its item goes, c2 stands first.
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            name: 'kj',
            vendor: 'claude',
            jobId: '975e0f1b',
            accountSlot: 'c1',
          ),
        ],
        rateLimits: [
          _limitsJson('c1', age: const Duration(days: 2)),
          _limitsJson('c2'),
        ],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('c1 5'), findsNothing);
    expect(find.textContaining('c2 5'), findsOneWidget);
    expect(card, findsNothing, reason: 'c1\'s card went with c1');
  });

  testWidgets('the status bar\'s card of a login moves with its item', (
    tester,
  ) async {
    await openWithSession(
      tester,
      logins: ['c1', 'c2', 'c3'],
      size: const Size(3000, 900),
    );
    final card = find.byKey(const ValueKey('status-bar-limits-card'));
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    await pointer.moveTo(tester.getCenter(find.textContaining('c2 5')));
    await tester.pump(const Duration(milliseconds: 300));
    await pointer.moveTo(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget, reason: 'the pointer on the card');
    final before = tester.getCenter(card).dx;

    // c3 leaves: the limits stand against the machine's items, and c2 moves
    // right into its place.
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            name: 'kj',
            vendor: 'claude',
            jobId: '975e0f1b',
            accountSlot: 'c1',
          ),
        ],
        rateLimits: [
          _limitsJson('c1'),
          _limitsJson('c2'),
          _limitsJson('c3', age: const Duration(days: 2)),
        ],
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('c3 5'), findsNothing);
    expect(card, findsOneWidget, reason: 'c2 is still there');
    expect(
      find.descendant(of: card, matching: find.textContaining('c2')),
      findsWidgets,
    );
    final item = find.ancestor(
      of: find.textContaining('c2 5'),
      matching: find.byKey(const ValueKey('status-bar-limits')),
    );
    expect(tester.getCenter(card).dx, greaterThan(before));
    expect(
      tester.getCenter(card).dx,
      moreOrLessEquals(tester.getCenter(item).dx),
      reason: 'its middle over the item\'s, where the item is now',
    );
  });

  /// Task 565: the owner says what order the right end stands in, and may
  /// leave out the limits of one login.
  testWidgets('the status bar\'s right end stands in the owner\'s order', (
    tester,
  ) async {
    final opened = await openWithSession(
      tester,
      logins: ['c1', 'c2'],
      size: const Size(3000, 900),
    );
    double left(Finder what) => tester.getRect(what).left;
    double at(String key) => left(find.byKey(ValueKey('status-bar-$key')));
    expect(left(find.textContaining('c2 5')), lessThan(at('incidents')));
    expect(at('incidents'), lessThan(at('cpu')));

    opened.window.setSessionHeading(
      SessionHeading(
        items: const [
          (item: StatusBarItem.processor, shown: true),
          (item: StatusBarItem.helper, shown: true),
          (item: StatusBarItem.limits, shown: true),
          (item: StatusBarItem.incidents, shown: true),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(at('cpu'), lessThan(at('helper')));
    expect(at('helper'), lessThan(left(find.textContaining('c1 5'))));
    expect(
      left(find.textContaining('c1 5')),
      lessThan(left(find.textContaining('c2 5'))),
    );
    expect(left(find.textContaining('c2 5')), lessThan(at('incidents')));
  });

  testWidgets('the status bar\'s menu takes the limits of one login off, the '
      'shared one apart from .claude-shared, and a new one stands', (
    tester,
  ) async {
    Map<String, Object?> snapshot(List<String?> logins) => snapshotJson(
      agents: [
        agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
      ],
      rateLimits: [for (final login in logins) _limitsJson(login)],
    );
    final limits = find.byKey(const ValueKey('status-bar-limits'));
    Finder row(String name) => find.byKey(ValueKey('status-bar-account-$name'));
    final opened = await openWithSession(tester, size: const Size(4000, 900));
    Future<void> press(Finder what) async {
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    await tester.tap(
      find.byKey(const ValueKey('window-status-bar')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(row('c1'), findsNothing, reason: 'one login has nothing to choose');

    helper.publish(snapshot([null, 'c1', 'shared']));
    await tester.pumpAndSettle();
    // The menu is built anew with its next press or opening.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('window-status-bar')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(limits, findsNWidgets(3));
    await press(row('/shared'));
    expect(limits, findsNWidgets(2), reason: '.claude-shared stays');
    expect(opened.window.layout.sessionHeading.hiddenAccounts, ['/shared']);

    helper.publish(snapshot([null, 'c1', 'c7', 'shared']));
    await tester.pumpAndSettle();
    expect(limits, findsNWidgets(3), reason: 'c7, never seen before');

    // With Claude's limits off as a whole a login's row waits.
    await press(find.byKey(const ValueKey('status-bar-item-limits')));
    expect(limits, findsNothing);
    await press(row('/shared'));
    expect(opened.window.layout.sessionHeading.hiddenAccounts, ['/shared']);
    await press(find.byKey(const ValueKey('status-bar-item-limits')));
    await press(row('/shared'));
    expect(limits, findsNWidgets(4));
  });

  /// No login fits: the machine's items keep their room after the session's
  /// line, and no more.
  testWidgets('the status bar keeps the room before the machine\'s items when '
      'no login fits', (tester) async {
    // In the test's type a login does not fit two thirds of the room beside
    // the session's line in a window of a thousand.
    await openWithSession(tester);
    expect(
      tester
          .renderObject<RenderStatusBarRow>(find.byType(StatusBarRow))
          .shownOf(StatusBarLeave.first),
      0,
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('status-bar-incidents'))).left -
          tester
              .getRect(find.byKey(const ValueKey('session-status-line')))
              .right,
      moreOrLessEquals(12),
    );
  });

  testWidgets('the status bar gives the session\'s line all the room when '
      'no login fits and the machine\'s items are off', (tester) async {
    final login = 'x' * 60;
    await openWindow(
      tester,
      helper,
      size: const Size(1000, 900),
      layout: WindowLayout.initial
          .showing(DashboardSection.alerts, job: '975e0f1b')
          .withSessionHeading(
            SessionHeading(
              items: [
                for (final item in StatusBarItem.values)
                  (item: item, shown: item == StatusBarItem.limits),
              ],
            ),
          ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            name: 'kj',
            vendor: 'claude',
            jobId: '975e0f1b',
            accountSlot: 'c1',
          ),
        ],
        rateLimits: [_limitsJson(login)],
      ),
      signsFollowView: true,
    );
    expect(
      tester
          .renderObject<RenderStatusBarRow>(find.byType(StatusBarRow))
          .shownOf(StatusBarLeave.first),
      0,
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('session-status-line'))).right,
      moreOrLessEquals(
        tester.getRect(find.byKey(const ValueKey('window-status-bar'))).right -
            8,
      ),
      reason: 'no room left for a right end that has nothing to show',
    );
  });

  testWidgets('the status bar\'s card of a login goes when the bar has no '
      'room for the login any more', (tester) async {
    await openWithSession(
      tester,
      logins: ['c1', 'c2'],
      size: const Size(3000, 900),
    );
    final card = find.byKey(const ValueKey('status-bar-limits-card'));
    final row = tester.renderObject<RenderStatusBarRow>(
      find.byType(StatusBarRow),
    );
    expect(row.shownOf(StatusBarLeave.first), 2);
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    await pointer.moveTo(tester.getCenter(find.textContaining('c2 5')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget);
    await pointer.moveTo(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget, reason: 'the pointer on the card');

    // The window narrows until only c1 fits.
    var width = 3000.0;
    while (row.shownOf(StatusBarLeave.first) == 2) {
      width -= 50;
      tester.view.physicalSize = Size(width, 900);
      await tester.pump();
    }
    expect(row.shownOf(StatusBarLeave.first), 1);
    await tester.pump();
    expect(card, findsNothing);
    expect(tester.takeException(), isNull);
  });

  /// «в контекстном меню панели разбей всё по группам: Сессия, Аккаунт,
  /// Машина» (the owner, 2026-12-07, task 94): a quiet heading over each
  /// group, which no press takes, and a rule between two.
  testWidgets('the status bar\'s menu stands in the groups of the session, '
      'the account and the machine', (tester) async {
    final opened = await openWithSession(tester);
    await tester.tap(
      find.byKey(const ValueKey('window-status-bar')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    Rect at(String key) => tester.getRect(find.byKey(ValueKey(key)));
    final session = at('status-bar-group-session');
    final account = at('status-bar-group-account');
    final machine = at('status-bar-group-machine');
    expect(find.text('Session'), findsOneWidget);
    expect(find.text('Account'), findsOneWidget);
    expect(find.text('Machine'), findsOneWidget);

    expect(
      at('status-bar-part-state').top,
      greaterThanOrEqualTo(session.bottom),
    );
    expect(
      at('status-bar-part-context').bottom,
      lessThanOrEqualTo(at('status-bar-exact-times').top),
      reason: 'the context last of the parts',
    );
    expect(account.top, greaterThan(at('status-bar-exact-times').bottom));
    expect(
      at('status-bar-item-limits').top,
      greaterThanOrEqualTo(account.bottom),
    );
    // codex's limits after Claude's, in the same group (task 79).
    expect(
      at('status-bar-item-codexLimits').top,
      greaterThanOrEqualTo(at('status-bar-item-limits').bottom),
    );
    expect(machine.top, greaterThan(at('status-bar-item-codexLimits').bottom));
    // The rest of the right end, in its order (requirement 11).
    const machineItems = [
      StatusBarItem.incidents,
      StatusBarItem.agents,
      StatusBarItem.sleep,
      StatusBarItem.lid,
      StatusBarItem.helper,
      StatusBarItem.memory,
      StatusBarItem.processor,
      StatusBarItem.heat,
    ];
    expect(
      StatusBarItem.values.where(
        (item) => item.group == StatusBarGroup.machine,
      ),
      machineItems,
    );
    var above = machine.bottom;
    for (final item in machineItems) {
      final row = at('status-bar-item-${item.name}');
      expect(row.top, greaterThanOrEqualTo(above), reason: item.name);
      above = row.bottom;
    }
    final rules = [
      for (final rule in find.byType(Divider).evaluate())
        tester.getRect(find.byWidget(rule.widget)),
    ];
    expect(
      rules.where((rule) => rule.bottom <= session.top),
      isEmpty,
      reason: 'no rule over the first group',
    );
    for (final group in [account, machine]) {
      expect(
        rules.where(
          (rule) => rule.bottom <= group.top && rule.top >= group.top - 12,
        ),
        hasLength(1),
        reason: 'a rule over the group',
      );
    }

    final before = opened.window.layout.sessionHeading.toJson();
    await tester.tap(find.byKey(const ValueKey('status-bar-group-machine')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('status-bar-group-machine')),
      findsOneWidget,
      reason: 'a heading is no item: the menu stays',
    );
    expect(opened.window.layout.sessionHeading.toJson(), before);
  });

  testWidgets('the status bar\'s menu takes the limits off as the first of '
      'the right end\'s items', (tester) async {
    final opened = await openWithSession(tester);
    final limits = find.byKey(const ValueKey('status-bar-limits'));
    expect(limits, findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('window-status-bar')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    final times = tester.getRect(
      find.byKey(const ValueKey('status-bar-exact-times')),
    );
    final item = find.byKey(const ValueKey('status-bar-item-limits'));
    final at = tester.getRect(item);
    expect(at.top, greaterThanOrEqualTo(times.bottom));
    final rules = [
      for (final rule in find.byType(Divider).evaluate())
        tester.getRect(find.byWidget(rule.widget)),
    ];
    expect(
      rules.where((rule) => rule.top >= times.bottom && rule.bottom <= at.top),
      hasLength(1),
      reason: 'the rule before the right end\'s items',
    );

    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(limits, findsNothing);
    expect(
      opened.window.layout.sessionHeading.shownItems.toSet(),
      StatusBarItem.values.toSet().difference({StatusBarItem.limits}),
    );
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(limits, findsOneWidget);
  });

  group("the status bar's tracker saving (task 88)", () {
    const project = '/work/app';
    late List<TrackerSavingFacts> pushed;
    late List<String> asked;

    /// The window of [openWithSession] with a saving whose git finds no
    /// tracker, the centre's console of [project], and [view] in place of
    /// what its tracker would say.
    Future<(WindowCase, TrackerSaving)> openWithSaving(
      WidgetTester tester, {
      TrackerSavingView? view = const TrackerSavingView(
        shape: TrackerSavedShape.never,
      ),
      Size size = const Size(1400, 900),
      String project = project,
    }) async {
      pushed = [];
      asked = [];
      final saving = TrackerSaving(
        git: (arguments, {required folder}) async {
          asked.add(folder);
          return ProcessResult(0, 1, '', 'not a git repository');
        },
        watch: (_) => const Stream.empty(),
        environment: () async => const {},
        pusher: (facts, {required environment, progress}) async {
          pushed.add(facts);
          return const TrackerPushOutcome.saved();
        },
      );
      addTearDown(saving.dispose);
      final opened = await openWindow(
        tester,
        helper,
        size: size,
        layout: WindowLayout.initial.showing(
          DashboardSection.alerts,
          job: '975e0f1b',
        ),
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'kj',
              vendor: 'claude',
              jobId: '975e0f1b',
              accountSlot: 'c1',
            ),
          ],
          rateLimits: [_limitsJson('c1')],
        ),
        signsFollowView: true,
        trackerSaving: saving,
      );
      opened.shownProject.show(project);
      await tester.pumpAndSettle();
      expect(saving.shown, project, reason: "the centre's project");
      saving.debugView(project, view);
      await tester.pumpAndSettle();
      return (opened, saving);
    }

    final item = find.byKey(const ValueKey('status-bar-tracker-saving'));
    final limits = find.byKey(const ValueKey('status-bar-limits'));

    testWidgets('stands left of the limits, a dot between', (tester) async {
      await openWithSaving(tester);
      expect(item, findsOneWidget);
      final at = tester.getRect(item);
      final line = tester.getRect(
        find.byKey(const ValueKey('session-status-line')),
      );
      expect(at.left, moreOrLessEquals(line.right + 12));
      final dots = [
        for (final dot in find.text('  ·  ').evaluate())
          tester.getRect(find.byWidget(dot.widget)),
      ];
      expect(
        dots.where(
          (dot) =>
              (dot.left - at.right).abs() < 0.5 &&
              (dot.right - tester.getRect(limits).left).abs() < 0.5,
        ),
        // The row keeps its `lead` and its `empty` in the tree both, at
        // one place: one of them shows.
        isNotEmpty,
        reason: 'a dot between it and the limits',
      );
    });

    testWidgets('a press saves the centre\'s project', (tester) async {
      final (_, saving) = await openWithSaving(tester);
      asked.clear();
      await tester.tap(item);
      // The press reads the tracker of the centre's project to push it; the
      // fake git finds none there, so nothing goes.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(asked, isNotEmpty);
      expect(asked, everyElement('$project/.saqlume'));
      expect(pushed, isEmpty);
      expect(saving.shown, project);
    });

    testWidgets('a .saqlume put back in the project shown is read', (
      tester,
    ) async {
      final root = Directory.systemTemp.createTempSync('saving-');
      addTearDown(() => root.deleteSync(recursive: true));
      final main = '${root.resolveSymbolicLinksSync()}/app';
      Directory('$main/.git').createSync(recursive: true);
      await openWithSaving(tester, view: null, project: main);
      asked.clear();
      helper.publish({
        ...snapshotJson(),
        'trackers': [
          {'project': main, 'revision': 1},
        ],
      });
      await tester.pumpAndSettle();
      expect(asked, isEmpty, reason: 'there is none yet');

      Directory('$main/.saqlume/tracker').createSync(recursive: true);
      helper.publish({
        ...snapshotJson(),
        'trackers': [
          {'project': main, 'revision': 2},
        ],
      });
      await tester.pumpAndSettle();
      expect(asked, isNotEmpty);
      expect(asked, everyElement('$main/.saqlume'));

      asked.clear();
      helper.publish({
        ...snapshotJson(),
        'trackers': [
          {'project': main, 'revision': 3},
        ],
      });
      await tester.pumpAndSettle();
      expect(asked, isEmpty, reason: 'once, its watch tells the rest');
    });

    testWidgets('stands not without a tracker to save', (tester) async {
      await openWithSaving(tester, view: null);
      expect(item, findsNothing);
      expect(limits, findsOneWidget);
    });

    testWidgets("the menu's session group takes it off and puts it back", (
      tester,
    ) async {
      final (opened, _) = await openWithSaving(tester);
      await tester.tap(
        find.byKey(const ValueKey('window-status-bar')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      final entry = find.byKey(const ValueKey('status-bar-item-trackerSaving'));
      final at = tester.getRect(entry);
      expect(
        at.top,
        greaterThanOrEqualTo(
          tester
              .getRect(find.byKey(const ValueKey('status-bar-exact-times')))
              .bottom,
        ),
      );
      expect(
        at.bottom,
        lessThanOrEqualTo(
          tester
              .getRect(find.byKey(const ValueKey('status-bar-group-account')))
              .top,
        ),
        reason: "in the session's group",
      );
      expect(find.text('.saqlume Saving'), findsOneWidget);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(item, findsNothing);
      expect(
        opened.window.layout.sessionHeading.shownItems,
        StatusBarItem.values.skip(1),
      );
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(item, findsOneWidget);
    });

    /// It takes its room out of the limits' share: the session's line
    /// keeps its third, as with no saving, and the logins go first.
    testWidgets('a narrow window drops the limits before it, and it before '
        "the session's line", (tester) async {
      await openWithSaving(tester, size: const Size(1000, 900));
      expect(
        tester
            .renderObject<RenderStatusBarRow>(find.byType(StatusBarRow))
            .shownOf(StatusBarLeave.last),
        1,
      );
      expect(
        tester
            .renderObject<RenderStatusBarRow>(find.byType(StatusBarRow))
            .shownOf(StatusBarLeave.first),
        0,
      );
    });

    testWidgets('a narrower window drops it too, with no overflow', (
      tester,
    ) async {
      await openWithSaving(tester, size: const Size(800, 900));
      expect(
        tester
            .renderObject<RenderStatusBarRow>(find.byType(StatusBarRow))
            .shownOf(StatusBarLeave.last),
        0,
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the status bar has no limits when the helper sends none', (
    tester,
  ) async {
    await openWindow(tester, helper, snapshot: snapshotJson(rateLimits: []));
    expect(find.byKey(const ValueKey('status-bar-cpu')), findsOneWidget);
    expect(find.byKey(const ValueKey('status-bar-limits')), findsNothing);
  });

  /// Task 79: codex's limits, from the `token_count` events of its
  /// threads' files, stand as Claude's do (task 59): after Claude's logins,
  /// a dot between, OpenAI's knot for the spark and no account, since the
  /// helper knows one codex account; whichever session the centre shows,
  /// with a codex session among the rows; taken off and back from the
  /// bar's menu on their own.
  testWidgets('the status bar shows codex\'s limits after Claude\'s logins, '
      'with OpenAI\'s knot and no account', (tester) async {
    Map<String, Object?> snapshot({bool claude = true}) => snapshotJson(
      agents: [
        agentSessionJson(
          name: 'kj',
          vendor: 'claude',
          jobId: '975e0f1b',
          accountSlot: 'c1',
        ),
        agentSessionJson(
          id: 'codex-row',
          name: 'outside',
          vendor: 'codex',
          threadId: '019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4d',
        ),
      ],
      rateLimits: [if (claude) _limitsJson('c1')],
      codexRateLimits: _codexLimitsJson(),
    );
    final opened = await openWindow(
      tester,
      helper,
      size: const Size(3000, 900),
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshot(),
      signsFollowView: true,
    );
    final claude = find.byKey(const ValueKey('status-bar-limits'));
    final codex = find.byKey(const ValueKey('status-bar-codex-limits'));
    expect(claude, findsOneWidget);
    expect(codex, findsOneWidget);
    expect(
      find.descendant(
        of: codex,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is VendorMark && widget.vendor == AgentVendor.codex,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: codex, matching: find.text('7d 34%')),
      findsOneWidget,
      reason: 'the week alone, no account before it',
    );
    final (left, right) = (tester.getRect(claude), tester.getRect(codex));
    expect(left.right, lessThan(right.left));
    final dots = [
      for (final dot in find.text('  ·  ').evaluate())
        tester.getRect(find.byWidget(dot.widget)),
    ];
    expect(
      dots.where(
        (dot) =>
            (dot.left - left.right).abs() < 0.5 &&
            (dot.right - right.left).abs() < 0.5,
      ),
      hasLength(1),
      reason: 'a dot between Claude\'s login and codex',
    );

    // No Claude login heard: codex stands alone.
    helper.publish(snapshot(claude: false));
    await tester.pumpAndSettle();
    expect(claude, findsNothing);
    expect(codex, findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('window-status-bar')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    final item = find.byKey(const ValueKey('status-bar-item-codexLimits'));
    expect(
      find.descendant(of: item, matching: find.textContaining('Codex')),
      findsOneWidget,
    );
    expect(
      tester.getRect(item).top,
      greaterThanOrEqualTo(
        tester
            .getRect(find.byKey(const ValueKey('status-bar-item-limits')))
            .bottom,
      ),
      reason: 'in the account\'s group, after Claude\'s',
    );
    // Task 648: the forecast's switch, last of the group, on at first.
    final pace = find.byKey(const ValueKey('status-bar-limit-pace'));
    MenuItemButton menuItem() => tester.widget<MenuItemButton>(pace);
    expect(tester.getRect(pace).top, tester.getRect(item).bottom);
    expect((menuItem().leadingIcon as AgentMark?)?.sign, AgentSign.tick);
    expect(tester.widget<StatusBarLimits>(_limitsOf(codex)).pace, isTrue);
    await tester.tap(pace);
    await tester.pumpAndSettle();
    expect(opened.window.layout.sessionHeading.limitPace, isFalse);
    expect(tester.widget<StatusBarLimits>(_limitsOf(codex)).pace, isFalse);

    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(codex, findsNothing);
    expect(
      opened.window.layout.sessionHeading.shownItems.toSet(),
      StatusBarItem.values.toSet().difference({StatusBarItem.codexLimits}),
    );
    // Nothing to forecast once both are taken off.
    expect(menuItem().onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('status-bar-item-limits')));
    await tester.pumpAndSettle();
    expect(menuItem().onPressed, isNull);
  });

  testWidgets('the status bar names the session whose console the centre '
      'shows', (tester) async {
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
    );

    final line = find.byKey(const ValueKey('session-status-line'));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('window-status-bar')),
        matching: line,
      ),
      findsOneWidget,
    );
    expect(inside('window-centre', line), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('session-status-name')),
        matching: find.text('kj'),
      ),
      findsOneWidget,
    );
  });

  /// The card over the session's name on the line is its row's, buttons and
  /// all, made by the window itself: «сделай кнопки всегда, и у карточки
  /// сессии тоже», «сделай так же, как с трекером» (the owner's task 74,
  /// 2026-12-04).
  testWidgets('the card over the session\'s name on the status bar has its '
      'row\'s buttons', (tester) async {
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('session-status-name'))),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    final card = find.byKey(const ValueKey('session-status-card'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const ValueKey('row-tracking-session-1')),
      ),
      findsOneWidget,
    );
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
  });

  /// «при нажатии в другом месте строки и по Esc меню должно закрываться»
  /// and «в меню сделай открытый глаз/закрытый глаз. закрытый серым.
  /// галочка для переключателей пусть будет все-таки слева» (the owner,
  /// 2026-11-11).
  testWidgets('the status bar\'s menu closes on a press elsewhere on the bar '
      'and on Esc, an open or a shut eye before each part', (tester) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      signsFollowView: true,
    );
    final bar = find.byKey(const ValueKey('window-status-bar'));
    final processor = find.byKey(const ValueKey('status-bar-item-processor'));
    Future<void> openMenu() async {
      await tester.tap(bar, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(processor, findsOneWidget);
    }

    await openMenu();
    AgentSign? signOf(Widget? icon) => icon is AgentMark ? icon.sign : null;
    final times = find.byKey(const ValueKey('status-bar-exact-times'));
    MenuItemButton menuItem(Finder item) => tester.widget<MenuItemButton>(item);
    expect(signOf(menuItem(processor).leadingIcon), AgentSign.eye);
    expect(menuItem(processor).trailingIcon, isNull);
    // The one switch has its tick before the words too, none while off.
    expect(menuItem(times).leadingIcon, isNotNull);
    expect(signOf(menuItem(times).leadingIcon), isNull, reason: 'off');
    expect(menuItem(times).trailingIcon, isNull);
    await tester.tap(times);
    await tester.pumpAndSettle();
    expect(signOf(menuItem(times).leadingIcon), AgentSign.tick);
    // Taken off: the eye shut, in the bar's grey.
    await tester.tap(processor);
    await tester.pumpAndSettle();
    final shut = menuItem(processor).leadingIcon! as AgentMark;
    expect(shut.sign, AgentSign.eyeShut);
    expect(shut.color, statusBarQuiet(Theme.of(tester.element(processor))));

    // The bar's middle holds nothing but its ground with no session shown.
    await tester.tapAt(tester.getCenter(bar));
    await tester.pumpAndSettle();
    expect(processor, findsNothing);

    await openMenu();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(processor, findsNothing);
  });

  /// «при нажатии на агента переходить в первую сессию, которая показала
  /// этот знак» (the owner, 2026-11-11).
  testWidgets('a press on the status bar\'s robot opens the session that '
      'first showed its sign', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            name: 'later',
            vendor: 'claude',
            jobId: 'aaaa0001',
            state: 'waitingInput',
            startedBy: 'owner',
            own: true,
            waitingSince: '2026-08-24T08:30:00.000Z',
          ),
          agentSessionJson(
            id: 'session-2',
            name: 'first',
            vendor: 'claude',
            jobId: 'bbbb0002',
            state: 'waitingInput',
            startedBy: 'owner',
            own: true,
            waitingSince: '2026-08-24T08:10:00.000Z',
          ),
          // At work since before either: not the sign the robot shows.
          agentSessionJson(
            id: 'session-3',
            name: 'busy',
            vendor: 'claude',
            jobId: 'cccc0003',
            startedBy: 'owner',
            own: true,
            workingSince: '2026-08-24T08:00:00.000Z',
          ),
        ],
      ),
    );
    expect(opened.controller.statusAgentsSession, 'session-2');

    await tester.tap(find.byKey(const ValueKey('status-bar-agents-press')));
    // A console's caret blinks: the window never settles.
    await tester.pump();
    await tester.pump();
    expect(opened.window.layout.centreJob, 'bbbb0002');
  });

  /// «при нажатии на "Спать" соответствующее меню» (the owner, 2026-11-11).
  testWidgets('a press on keep awake opens its menu', (tester) async {
    await openWindow(tester, helper, snapshot: snapshotJson());
    helper.reply('change_setting', {});
    expect(find.byTooltip('Awake while agents work'), findsOneWidget);

    final press = find.byKey(const ValueKey('status-bar-sleep-press'));
    await tester.tap(press);
    await tester.pumpAndSettle();
    final always = find.byKey(const ValueKey('sleep-mode-always'));
    expect(always, findsOneWidget);
    expect(find.byKey(const ValueKey('sleep-lid-hold')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('status-bar-item-processor')),
      findsNothing,
    );
    // The robot pressed again closes it rather than opening it anew.
    await tester.tap(press);
    await tester.pumpAndSettle();
    expect(always, findsNothing);

    await tester.tap(press);
    await tester.pumpAndSettle();
    await tester.tap(always);
    await tester.pumpAndSettle();
    expect(
      helper.requests
          .where((request) => request.type == 'change_setting')
          .map((request) => request.payload)
          .last,
      {'key': 'sleep.prevent', 'value': 'always'},
    );
    expect(always, findsNothing, reason: 'a choice closes it');
  });

  /// The menu's content, moved here from the Sleep line of the Agents panel
  /// when the owner took the line off: «убери строку сна из панели агентов -
  /// достачно в строке статуса и в настройках» (2026-11-11).
  group('the keep awake menu', () {
    Finder button(String key) => find.byKey(ValueKey(key));

    /// The first sign on [key]: a menu item's own, before its tick.
    AgentMark mark(WidgetTester tester, String key) => tester.widget<AgentMark>(
      find.descendant(of: button(key), matching: find.byType(AgentMark)).first,
    );

    bool ticked(WidgetTester tester, String key) => tester
        .widgetList<AgentMark>(
          find.descendant(of: button(key), matching: find.byType(AgentMark)),
        )
        .any((mark) => mark.sign == AgentSign.tick);

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(button('status-bar-sleep-press'));
      await tester.pumpAndSettle();
    }

    Map<String, Object?>? lastChoice() => helper.requests
        .where((request) => request.type == 'change_setting')
        .map((request) => request.payload)
        .lastOrNull;

    testWidgets('offers each mode in its robot, the answer ticked', (
      tester,
    ) async {
      await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(settings: settingsJson(sleepMode: 'always')),
      );
      final colours = Theme.of(tester.element(button('status-bar-sleep')))
          .colorScheme;
      await openMenu(tester);

      expect(mark(tester, 'sleep-mode-off').sign, AgentSign.robotAsleep);
      expect(mark(tester, 'sleep-mode-agentsOnly').sign, AgentSign.robot);
      expect(mark(tester, 'sleep-mode-always').sign, AgentSign.robotStaring);
      expect(mark(tester, 'sleep-mode-always').color, colours.primary);
      expect(ticked(tester, 'sleep-mode-always'), isTrue);
      expect(ticked(tester, 'sleep-mode-off'), isFalse);
      expect(ticked(tester, 'sleep-mode-agentsOnly'), isFalse);
      expect(mark(tester, 'sleep-lid-hold').sign, AgentSign.lid);
      // Weakest first, as Settings has them now.
      final tops = [
        'sleep-mode-off',
        'sleep-mode-agentsOnly',
        'sleep-mode-always',
        'sleep-lid-hold',
      ].map((key) => tester.getRect(button(key)).top).toList();
      expect(tops, [...tops]..sort());
    });

    testWidgets('sends a mode on its own, not the whole settings', (
      tester,
    ) async {
      await openWindow(tester, helper, snapshot: snapshotJson());
      helper.reply('change_setting', {});
      await openMenu(tester);
      await tester.tap(button('sleep-mode-off'));
      await tester.pumpAndSettle();

      expect(lastChoice(), {'key': 'sleep.prevent', 'value': 'off'});
      expect(
        helper.requests.where((request) => request.type == 'update_settings'),
        isEmpty,
        reason: 'the window must never be a second writer of the whole object',
      );
    });

    testWidgets('the lid item sends the opposite of what stands', (
      tester,
    ) async {
      await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(settings: settingsJson(lidHoldEnabled: false)),
      );
      helper.reply('change_setting', {});
      await openMenu(tester);
      await tester.tap(button('sleep-lid-hold'));
      await tester.pumpAndSettle();

      expect(lastChoice(), {'key': 'sleep.with_lid_closed', 'value': true});
    });

    testWidgets('the lid item says how long the hold may stand', (
      tester,
    ) async {
      await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(
          settings: settingsJson(
            lidHoldEnabled: true,
            lidHoldTimeLimitSeconds: 4 * 60 * 60,
          ),
        ),
      );
      await openMenu(tester);
      expect(
        find.descendant(
          of: button('sleep-lid-hold'),
          matching: find.text('Hold a closed lid too\nLet go after 4 h'),
        ),
        findsOneWidget,
      );
    });

    /// By the owner's word of 2026-10-13: «в кнопке про крышку, если выбрано
    /// "Без ограничения" не пиши "Без ограничения"».
    testWidgets('a lid with no limit says nothing of a limit', (tester) async {
      await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(
          settings: settingsJson(
            lidHoldEnabled: true,
            lidHoldTimeLimitSeconds: 0,
          ),
        ),
      );
      await openMenu(tester);
      expect(
        find.descendant(
          of: button('sleep-lid-hold'),
          matching: find.text('Hold a closed lid too'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the lid cannot be asked for while sleep is never prevented', (
      tester,
    ) async {
      await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(
          settings: settingsJson(sleepMode: 'off', lidHoldEnabled: true),
        ),
      );
      await openMenu(tester);
      await tester.tap(button('sleep-lid-hold'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(lastChoice(), isNull);
    });

    /// Task 421: the helper holds no lid on Linux yet; the menu keeps its
    /// modes and offers no lid, not even one a setting brought from the Mac
    /// holds.
    testWidgets('on Linux offers the modes and no lid, even one brought '
        'from the Mac', (tester) async {
      debugKeysSystem = PlacesSystem.linux;
      addTearDown(() => debugKeysSystem = null);
      await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(
          settings: settingsJson(sleepMode: 'always', lidHoldEnabled: true),
        ),
      );
      await openMenu(tester);

      for (final mode in ['off', 'agentsOnly', 'always']) {
        expect(button('sleep-mode-$mode'), findsOneWidget, reason: mode);
      }
      expect(ticked(tester, 'sleep-mode-always'), isTrue);
      expect(button('sleep-lid-hold'), findsNothing);
    });

    /// Task 113: a laptop under Plasma, where the helper found a lid to
    /// hold, has the lid in the menu.
    testWidgets('on Linux offers the lid where the helper found one', (
      tester,
    ) async {
      debugKeysSystem = PlacesSystem.linux;
      addTearDown(() => debugKeysSystem = null);
      addTearDown(() => lidPresentOnLinux = null);
      await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(
          settings: settingsJson(sleepMode: 'always', lidHoldEnabled: true),
          sleep: sleepStateJson(lidPresent: true),
        ),
      );
      await openMenu(tester);

      expect(button('sleep-lid-hold'), findsOneWidget);
    });
  });

  /// «красного робота при закрытой крышке тоже в строку», then «раздели
  /// значки "Спать" средней точкой. при нажатии на красного робота
  /// выключать/включать. у каждого свой тултип» (the owner, 2026-11-11).
  testWidgets('the lid stands after keep awake, a dot between, and a press '
      'holds it or lets it go', (tester) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(settings: settingsJson(lidHoldEnabled: true)),
    );
    helper.reply('change_setting', {});
    final sleep = find.byKey(const ValueKey('status-bar-sleep'));
    final lid = find.byKey(const ValueKey('status-bar-lid'));
    AgentMark robot() => tester.widget<AgentMark>(
      find.descendant(of: lid, matching: find.byType(AgentMark)),
    );
    expect(find.descendant(of: sleep, matching: lid), findsNothing);
    final dots = find.descendant(
      of: find.byKey(const ValueKey('window-status-bar')),
      matching: find.text('  ·  '),
    );
    expect(
      tester
          .widgetList(dots)
          .map((dot) => tester.getRect(find.byWidget(dot)))
          .where(
            (dot) =>
                dot.left >= tester.getRect(sleep).right &&
                dot.right <= tester.getRect(lid).left,
          ),
      hasLength(1),
    );
    expect(robot().sign, AgentSign.lid);
    expect(robot().color, Theme.of(tester.element(lid)).colorScheme.error);
    // The panel's Sleep line says the same of its own robot.
    Finder tip(String words) => find.descendant(
      of: find.byKey(const ValueKey('window-status-bar')),
      matching: find.byTooltip(words),
    );
    expect(tip('Awake while agents work'), findsOneWidget);
    // What is so now, not what a press would do.
    expect(tip('Hold a closed lid too'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('status-bar-lid-press')));
    await tester.pump();
    expect(
      helper.requests
          .where((request) => request.type == 'change_setting')
          .map((request) => request.payload)
          .last,
      {'key': 'sleep.with_lid_closed', 'value': false},
    );
    // Let go, it stays, grey, to be held again.
    expect(robot().color, statusBarQuiet(Theme.of(tester.element(lid))));
    expect(tip('Sleep when the lid is shut'), findsOneWidget);
  });

  /// Sleep never prevented leaves no lid to hold.
  testWidgets('the status bar shows no lid while sleep is let be', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        settings: settingsJson(sleepMode: 'off', lidHoldEnabled: true),
      ),
    );
    expect(find.byKey(const ValueKey('status-bar-lid')), findsNothing);
  });

  /// Task 421: no lid on Linux yet — no robot for it on the bar, not even
  /// for a hold a setting brought from the Mac asks for, and no line for it
  /// in the bar's menu of parts; the rest of the bar stays.
  testWidgets('on Linux the status bar shows no lid and its menu no line '
      'for it, even with one brought from the Mac', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
      signsFollowView: true,
    );
    expect(find.byKey(const ValueKey('status-bar-sleep')), findsOneWidget);
    expect(find.byKey(const ValueKey('status-bar-lid')), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('session-status-name')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    for (final item in StatusBarItem.values) {
      expect(
        find.byKey(ValueKey('status-bar-item-${item.name}')),
        item == StatusBarItem.lid ? findsNothing : findsOneWidget,
        reason: item.name,
      );
    }
  });

  /// Task 113: with a lid the helper found, the bar has its robot again.
  testWidgets('on Linux the status bar shows the lid the helper found', (
    tester,
  ) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    addTearDown(() => lidPresentOnLinux = null);
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(lidPresent: true),
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
      signsFollowView: true,
    );
    expect(find.byKey(const ValueKey('status-bar-lid')), findsOneWidget);
  });

  /// «при нажатии на helper открыть настройки с Helper» (the owner,
  /// 2026-11-11).
  testWidgets('a press on the status bar\'s helper opens its card of '
      'Settings', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());

    await tester.tap(find.byKey(const ValueKey('status-bar-helper-press')));
    await tester.pumpAndSettle();
    expect(opened.controller.section, DashboardSection.settings);
    expect(find.text('Helper service').hitTestable(), findsOneWidget);
  });

  /// «при нажатии на память, процессор, нагрев открывать блок с графиками»
  /// (the owner, 2026-11-11): its tab open, the panel unfolded, the block
  /// unfolded.
  for (final item in ['memory', 'cpu', 'heat']) {
    testWidgets('a press on the status bar\'s $item opens the block of '
        'charts', (tester) async {
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.foldedRight(),
        snapshot: snapshotJson(),
      );
      final tab = opened.window.layout.tabOf(CompactBlockKind.charts);
      expect(tab, isNotNull);

      await tester.tap(find.byKey(ValueKey('status-bar-$item-press')));
      await tester.pumpAndSettle();
      expect(opened.window.layout.memoryHere, (tab: tab!, folded: false));
      expect(
        opened.window.layout.blockShut(CompactBlockKind.charts, tab, [
          blockFold(CompactBlockKind.charts),
        ]),
        isFalse,
      );
    });
  }

  /// «на нагреве надпись: "Нагрев: умеренный" - в мужском роде» and «у
  /// процессора "Процессор: 33%"» (the owner, 2026-11-11).
  testWidgets('the status bar\'s processor and heat say what they show', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        host: hostSampleJson(cpuPercent: 33.2, thermalState: 'fair'),
      ),
    );
    expect(find.byTooltip('Processor: 33%'), findsOneWidget);
    expect(find.byTooltip('Heat: fair'), findsOneWidget);
  });

  testWidgets('the console font chosen in Settings reaches the console', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial
          .showing(DashboardSection.alerts, job: '975e0f1b')
          .withConsoleFont('JetBrains Mono'),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
    );
    TerminalStyle shown() =>
        tester.widget<TerminalView>(find.byType(TerminalView).first).textStyle;

    expect(shown(), consoleTextStyleFor('JetBrains Mono'));

    opened.window.setConsoleWeight(300);
    await tester.pump();

    expect(shown(), consoleTextStyleFor('JetBrains Mono', weight: 300));

    opened.window.setConsoleBold(800);
    await tester.pump();

    expect(
      shown(),
      consoleTextStyleFor('JetBrains Mono', weight: 300, bold: 800),
    );

    opened.window
      ..setConsoleFont(null)
      ..setConsoleWeight(null)
      ..setConsoleBold(null);
    await tester.pump();

    expect(shown(), consoleTextStyle);

    // The settings file's size (task 564), for every grid of the window.
    opened.window.takeSettings(
      (layout) =>
          layout.withValues(WindowValues.fromJson({'console.font_size': 20})!),
    );
    await tester.pump();

    expect(shown(), consoleTextStyleFor(null, size: 20));
    expect(shown().fontSize, 20);
  });

  /// A page asked for takes the console's place; the console lives on out
  /// of sight, and the layout forgets it.
  testWidgets('a page asked for hides the console and the layout forgets it', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    expect(opened.window.layout.centreJob, '975e0f1b');

    await hostSays(tester, 'openSection', {'section': 'settings'});

    expect(find.byType(ConsoleView), findsNothing);
    expect(find.byKey(DashboardSection.settings.key), findsOneWidget);
    expect(opened.consoles.conductor.shown, isNull);
    expect(opened.consoles.conductor.consoles, hasLength(1));
    expect(WindowLayout.decode(opened.memory.writes.last)!.centreJob, isNull);
    expect(
      told('setWindowTitle', 'title').last,
      'saqlume · coding agent console — Settings',
    );
  });

  /// The panel's tracker follows only the session open in the centre: the
  /// owner's word of 2026-10-30, «ToDo должен показывать только из открытой
  /// сессии».
  testWidgets('a page asked for leaves the panel no project of tasks', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    expect(opened.consoles.conductor.shown, isNotNull);
    opened.shownProject.show(
      '/p',
      send: (_, {required send, onDropped}) => true,
    );

    await hostSays(tester, 'openSection', {'section': 'settings'});
    await tester.pump();

    expect(opened.shownProject.project, isNull);
    expect(opened.shownProject.send, isNull);
  });

  // «при первом нажатии на задачу в блоке "В работе" блок пустеет… через
  // несколько секунд появляются другие задачи» (the owner, task 125): a
  // console opened the first time heard no folder yet, and the panel had no
  // project meanwhile.
  testWidgets('a console with no folder heard yet goes by its row\'s', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('window_row_folder');
    addTearDown(() => root.deleteSync(recursive: true));
    final project = root.resolveSymbolicLinksSync();
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [agentSessionJson(id: 'it', jobId: '975e0f1b', cwd: project)],
      ),
      // No folder for the job: the console has not heard it.
      world: FakeConsoleWorld(),
    );
    await tester.pump();
    await tester.pump();

    expect(opened.shownProject.project, project);
  });

  /// A console whose viewer left by itself stands as its line while it is
  /// shown, and goes once the centre shows something else. Decision 11.
  /// The owner's word of 2026-10-22, 22:50: «закрываем терминал. убираем
  /// выделение ряда и показываем Обзор».
  testWidgets('a console whose viewer ended closes, and the centre shows '
      'the overview', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    expect(opened.controller.centreJob, '975e0f1b');
    opened.consoles.world.ptys.single.leave();
    await tester.pumpAndSettle();

    expect(opened.consoles.conductor.consoles, isEmpty);
    expect(find.text(words.consoleClosed), findsNothing);
    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.section, DashboardSection.overview);
    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
  });

  /// «при закрытии сессии открывай окно из стека, а не Обзор, как сейчас»
  /// (the owner, task 166): the console that ended gives the centre back to
  /// what it showed before.
  testWidgets('a console whose viewer ended gives the centre back to what '
      'it showed before', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final console = opened.consoles.world.ptys.single;
    await hostSays(tester, 'newTerminal', {});
    await tester.pumpAndSettle();
    final [terminal] = opened.consoles.conductor.shellTerminals;
    await hostSays(tester, 'openSection', {'section': 'settings'});
    await tester.pumpAndSettle();
    await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
    await tester.pumpAndSettle();
    expect(opened.controller.centreJob, '975e0f1b');

    console.leave();
    await tester.pumpAndSettle();
    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.centreTerminal, isNull);
    expect(opened.controller.section, DashboardSection.settings);
    expect(terminal.id, isNotEmpty);
    await opened.consoles.conductor.releaseAll();
  });

  /// «Удалить» on the job in the centre, whose viewer ends before Claude
  /// Code says the job is gone, with nothing shown before it: the centre
  /// shows the session's project, as the answer would (task 637).
  testWidgets('a console that ends while «Удалить» deletes its job leaves '
      'the project in the centre', (tester) async {
    final gate = Completer<void>();
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.alerts,
        job: '975e0f1b',
      ),
      world: FakeConsoleWorld()..removalGate = gate.future,
      snapshot: snapshotJson(),
    );
    final console = opened.consoles.world.ptys.single;
    final host = tester.widget<CentrePages>(find.byType(CentrePages)).host;
    expect(opened.controller.centreJob, '975e0f1b');

    final removal = host.removeJob('975e0f1b', project: '~/dev/kj');
    await tester.pump();
    console.leave();
    await tester.pumpAndSettle();
    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.centreProject, '~/dev/kj');
    expect(opened.controller.section, DashboardSection.alerts);

    gate.complete();
    expect(await removal, isA<JobRemoved>());
    await tester.pumpAndSettle();
    expect(opened.controller.centreProject, '~/dev/kj');
    await opened.consoles.conductor.releaseAll();
  });

  /// With no helper to name its row, the title says the folder of the job.
  testWidgets('the title names a console by its folder without the helper', (
    tester,
  ) async {
    helper.acceptsConnections = false;
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      world: FakeConsoleWorld()
        ..folders = {'975e0f1b': '/Users/owner/work/panel'},
    );

    expect(
      told('setWindowTitle', 'title').last,
      'saqlume · coding agent console — panel',
    );
  });

  /// Decision 4 of the step 2 plan: a row of a background job with no
  /// terminal opens its console in the centre of the same window.
  testWidgets('a press on a job with no terminal opens its console in the '
      'centre', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
    );

    await tester.tap(inside('window-left', find.text('kj')));
    await tester.pumpAndSettle();

    expect(inside('window-centre', find.byType(ConsoleView)), findsOneWidget);
    expect(opened.consoles.world.spawns.single.arguments, [
      'attach',
      '975e0f1b',
    ]);
    expect(told('activateTerminal', 'tty'), isEmpty);
    expect(
      told('setWindowTitle', 'title').last,
      // The session is named by its heading over the console.
      'saqlume · coding agent console',
    );
  });

  /// Decision 6: a banner of a background job no terminal shows opens its
  /// console in the centre. The job came back through the notification
  /// centre, and one of another shape opens nothing.
  testWidgets('a banner opens the console of its job, of the right shape '
      'only', (tester) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());

    expect(
      await hostAsks(tester, 'openConsole', {'job': '975e0f1b; rm -rf ~'}),
      isFalse,
    );
    expect(await hostAsks(tester, 'openConsole', {'job': 42}), isFalse);
    expect(opened.consoles.world.spawns, isEmpty);

    expect(await hostAsks(tester, 'openConsole', {'job': '975e0f1b'}), isTrue);

    expect(inside('window-centre', find.byType(ConsoleView)), findsOneWidget);
    expect(opened.consoles.world.spawns.single.arguments, [
      'attach',
      '975e0f1b',
    ]);
    expect(opened.window.layout.centreJob, '975e0f1b');
  });

  /// A banner goes where a press on its row goes: a foreign job no terminal
  /// shows opens once the owner has said it may become Saqlume's. The window
  /// takes the banner at once; the question is its own business.
  group('a banner of a foreign job', () {
    Map<String, Object?> foreign({bool own = false, String? tty}) =>
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              vendor: 'claude',
              jobId: '975e0f1b',
              startedBy: 'owner',
              tty: tty,
              own: own,
            ),
          ],
        );
    Iterable<Map<String, Object?>> marks() => helper.requests
        .where((request) => request.type == 'set_session_own')
        .map((request) => request.payload);
    AppLocalizations wordsOf(WidgetTester tester) =>
        AppLocalizations.of(tester.element(find.byType(AlertDialog)))!;

    testWidgets('asks before its console opens', (tester) async {
      helper.reply('set_session_own', {});
      final opened = await openWindow(tester, helper, snapshot: foreign());

      expect(
        await hostAsks(tester, 'openConsole', {'job': '975e0f1b'}),
        isTrue,
      );
      final words = wordsOf(tester);
      expect(find.text(words.showSessionTitle('theirs')), findsOneWidget);
      expect(opened.consoles.world.spawns, isEmpty);

      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();
      expect(
        helper.requests
            .where((request) => request.type == 'set_session_own')
            .map((request) => request.payload),
        [
          {'session_id': 'f', 'own': true},
        ],
      );
      expect(opened.consoles.world.spawns.single.arguments, [
        'attach',
        '975e0f1b',
      ]);
    });

    /// While the helper is down its row keeps the last snapshot's terminal,
    /// which a viewer that left gave to a console on another job: the row has
    /// no terminal, and its banner asks as one with none does. Until
    /// 2026-10-30 it opened the job in the console unasked.
    testWidgets('asks when its terminal went to another job\'s console', (
      tester,
    ) async {
      helper.reply('set_session_own', {});
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              vendor: 'claude',
              jobId: '975e0f1b',
              startedBy: 'owner',
              tty: 'ttys010',
              own: false,
            ),
            agentSessionJson(
              id: 'o',
              name: 'ours',
              vendor: 'claude',
              jobId: 'bbbbbbbb',
              startedBy: 'owner',
              own: true,
            ),
          ],
        ),
      );
      await hostAsks(tester, 'openConsole', {'job': 'bbbbbbbb'});
      await tester.pumpAndSettle();
      expect(await ttyIn(tester, opened.consoles.conductor.shown!), 'ttys010');

      expect(
        await hostAsks(tester, 'openConsole', {'job': '975e0f1b'}),
        isTrue,
      );
      final words = wordsOf(tester);
      expect(find.text(words.showSessionTitle('theirs')), findsOneWidget);
      expect(opened.consoles.world.spawns, hasLength(1));

      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();
      expect(marks(), [
        {'session_id': 'f', 'own': true},
      ]);
      expect(opened.consoles.world.spawns.last.arguments, [
        'attach',
        '975e0f1b',
      ]);
    });

    testWidgets('«Show» opens its console before the helper answers', (
      tester,
    ) async {
      helper
        ..reply('set_session_own', {})
        ..hold('set_session_own');
      final opened = await openWindow(tester, helper, snapshot: foreign());

      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      await tester.tap(find.text(wordsOf(tester).showSessionShow));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(opened.consoles.world.spawns.single.arguments, [
        'attach',
        '975e0f1b',
      ]);

      helper.letGo('set_session_own');
      await tester.pumpAndSettle();
    });

    testWidgets('«Cancel» opens nothing', (tester) async {
      final opened = await openWindow(tester, helper, snapshot: foreign());

      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      await tester.tap(find.text(wordsOf(tester).showSessionCancel));
      await tester.pumpAndSettle();

      expect(opened.consoles.world.spawns, isEmpty);
      expect(
        helper.requests.where((request) => request.type == 'set_session_own'),
        isEmpty,
      );
    });

    testWidgets('a second banner while the question is up asks nothing more', (
      tester,
    ) async {
      helper.reply('set_session_own', {});
      final opened = await openWindow(tester, helper, snapshot: foreign());

      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      expect(
        await hostAsks(tester, 'openConsole', {'job': '975e0f1b'}),
        isTrue,
      );
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text(wordsOf(tester).showSessionShow));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(marks(), [
        {'session_id': 'f', 'own': true},
      ]);
      expect(opened.consoles.world.spawns, hasLength(1));
    });

    testWidgets('«Show» on a session gone while asked opens nothing', (
      tester,
    ) async {
      helper.reply('set_session_own', {});
      final opened = await openWindow(tester, helper, snapshot: foreign());

      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      final words = wordsOf(tester);
      helper.publish(snapshotJson());
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();

      expect(marks(), isEmpty);
      expect(opened.consoles.world.spawns, isEmpty);
    });

    testWidgets('«Show» on a session a terminal took while asked neither '
        'marks nor opens it', (tester) async {
      helper.reply('set_session_own', {});
      final opened = await openWindow(tester, helper, snapshot: foreign());

      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      final words = wordsOf(tester);
      helper.publish(foreign(tty: 'ttys011'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();

      expect(marks(), isEmpty);
      expect(opened.consoles.world.spawns, isEmpty);
    });

    testWidgets('«Show» on a session made Saqlume\'s while asked opens it '
        'with no mark', (tester) async {
      helper.reply('set_session_own', {});
      final opened = await openWindow(tester, helper, snapshot: foreign());

      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      final words = wordsOf(tester);
      helper.publish(foreign(own: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();

      expect(marks(), isEmpty);
      expect(opened.consoles.world.spawns.single.arguments, [
        'attach',
        '975e0f1b',
      ]);
    });
  });

  /// A banner of a session whose viewer runs in a console, and the host
  /// raising the owner's terminal again, bring that console back into the
  /// centre: the host knows the terminal from the mirror, Dart the console.
  testWidgets('the host shows the console on a terminal, and only a '
      'console\'s', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);
    await hostSays(tester, 'openSection', {'section': 'settings'});
    expect(find.byType(ConsoleView), findsNothing);

    expect(await hostAsks(tester, 'showConsole', {'tty': 'ttys041'}), isFalse);
    expect(find.byKey(DashboardSection.settings.key), findsOneWidget);

    expect(await hostAsks(tester, 'showConsole', {'tty': tty}), isTrue);
    expect(inside('window-centre', find.byType(ConsoleView)), findsOneWidget);
    expect(opened.controller.centreJob, '975e0f1b');
  });

  /// Cmd-Q asks the window first what its bottom terminals run: the
  /// question in the owner's words when one runs something, else nothing.
  testWidgets('the host is asked the quit question over a busy bottom '
      'terminal', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final conductor = opened.consoles.conductor;
    final world = opened.consoles.world;
    await ttyIn(tester, conductor.shown!);
    expect(await hostAsks(tester, 'quitQuestion'), isNull);

    final bottom = conductor.bottomOf(conductor.shown!);
    await bottom.start(folder: '/Users/owner', columns: 80, rows: 24);
    world.children[world.ptys.last.pid] = ['flutter'];
    final words = AppLocalizations.of(
      tester.element(find.byType(ConsoleView)),
    )!;

    expect(await hostAsks(tester, 'quitQuestion'), {
      'title': words.quitBusyTitle,
      'message': words.quitBusyOne('975e0f1b — flutter'),
      'cancel': words.quitBusyCancel,
      'quit': words.quitBusyQuit,
    });
    await bottom.release(quitting: true);
  });

  /// A new tracker task, epic or periodic task written in its tab and not
  /// made waits on the disk over the quit (the owner's task 336): the
  /// question of quitting has nothing of it to name.
  testWidgets('the quit does not name the tab of a new task that holds '
      'words', (tester) async {
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final book = tester.widget<CentrePages>(find.byType(CentrePages)).tracker!;
    const project = '/Users/owner/dev/app';
    final epic = trackerNewTabPath(project, book.newDraftId(), isEpic: true);
    book.keepNewDraft(epic, title: 'Payments', body: '');
    expect(await hostAsks(tester, 'quitQuestion'), isNull);
  });

  /// Task 336: ⌘Q with no console and no terminal in the window asks
  /// nothing, the host goes straight to `beforeQuit`; a new task written
  /// and not made is written then, and after the start its tab stands where
  /// it stood with all that was typed. A tab of one with nothing kept goes,
  /// as it went before.
  testWidgets("a new task written and not made comes back after a quit "
      'with no consoles, its tab where it stood', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    const project = '/Users/owner/dev/app';
    final key = pageFilesKey(DashboardSection.overview);
    final written = trackerNewTabPath(project, 'd1');
    final blank = trackerNewTabPath(project, 'd2', isEpic: true);
    final opened = await openWindow(tester, helper, world: world);
    expect(opened.consoles.conductor.shown, isNull);
    expect(opened.consoles.conductor.shellTerminals, isEmpty);
    final book = tester.widget<CentrePages>(find.byType(CentrePages)).tracker!;
    expect([book.newDraftId(), book.newDraftId()], ['d1', 'd2']);
    opened.window
      ..openFileTab(key, written)
      ..openFileTab(key, blank)
      ..showFileTab(key, written);
    await tester.pumpAndSettle();
    book.keepNewDraft(written, title: 'Pay by card', body: 'и наличными');

    expect(await hostAsks(tester, 'beforeQuit'), isNull);

    final left = WindowLayout.decode(opened.window.layout.encode())!;
    await tester.pumpWidget(const SizedBox());
    final again = await openWindow(tester, helper, layout: left, world: world);
    expect(again.window.layout.fileTabs[key]?.files, [written]);
    expect(again.window.layout.fileTabs[key]?.shown, written);
    final next = tester.widget<CentrePages>(find.byType(CentrePages)).tracker!;
    expect(next.newDraft(written)?.title, 'Pay by card');
    expect(next.newDraft(written)?.body, 'и наличными');
    expect(next.newDraftId(), isNot('d1'));
    expect(find.byType(TrackerNewView), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TrackerNewView),
        matching: find.text('Pay by card'),
      ),
      findsOneWidget,
    );
  });

  /// The owner's word of 2026-11-13: the question waits as a plaque over
  /// the centre, the window stays his, a press on a place goes where the
  /// command runs, and the answer comes when he gives it.
  testWidgets('the quit asks by a plaque that goes to the command and '
      'waits for the owner', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final conductor = opened.consoles.conductor;
    final world = opened.consoles.world;
    final console = conductor.shown!;
    await ttyIn(tester, console);
    final bottom = conductor.bottomOf(console);
    await bottom.start(folder: '/Users/owner', columns: 80, rows: 24);
    final shell = world.ptys.last.pid;
    world.children[shell] = ['flutter'];
    final words = AppLocalizations.of(
      tester.element(find.byType(ConsoleView)),
    )!;
    expect(await hostAsks(tester, 'quitQuestion'), isNotNull);

    const codec = StandardMethodCodec();
    var answered = false;
    Object? answer;
    unawaited(
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'saqlume/window',
            codec.encodeMethodCall(const MethodCall('quitAsk')),
            (data) {
              answered = true;
              answer = data == null ? null : codec.decodeEnvelope(data);
            },
          ),
    );
    await tester.pump();
    expect(find.byKey(const Key('quit-plaque')), findsOneWidget);
    final place = find.text('975e0f1b — flutter');
    expect(place, findsOneWidget);

    // The owner went to a page meanwhile: the place brings the console
    // back, its bottom terminal open.
    opened.controller.openSection(DashboardSection.settings);
    await tester.pump();
    expect(find.byType(ConsoleView), findsNothing);
    await tester.tap(place);
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump();
    }
    expect(find.byType(ConsoleView), findsOneWidget);
    expect(opened.consoles.bottoms.of('975e0f1b').open, isTrue);
    expect(find.byKey(const Key('quit-plaque')), findsOneWidget);

    // Not armed yet: a click meant for what stood there answers nothing.
    await tester.tap(find.byKey(const Key('quit-plaque-quit')));
    await tester.pump();
    expect(answered, isFalse);

    // The command ends: the plaque says so on its next look.
    world.children[shell] = const [];
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(words.quitPlaqueNothingRuns), findsOneWidget);
    expect(place, findsNothing);

    await tester.tap(find.byKey(const Key('quit-plaque-cancel')));
    await tester.pump();
    expect(answered, isTrue);
    expect(answer, isFalse);
    expect(find.byKey(const Key('quit-plaque')), findsNothing);
    await bottom.release(quitting: true);
  });

  // Task 522: the owner's press shows the terminal its command goes in, and
  // a failure seen there has no banner.
  testWidgets('a routine run by the owner goes under the Conversation, out '
      'from under a tab, and is seen there', (tester) async {
    final project = Directory.systemTemp.createTempSync('routine_terminal');
    addTearDown(() => project.deleteSync(recursive: true));
    final folder = project.resolveSymbolicLinksSync();
    Directory('$folder/.git').createSync();
    File('$folder/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    final notes = File('$folder/notes.md')..writeAsStringSync('# Notes\n');
    const job = '975e0f1b';
    const row = 'job:$job';
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(DashboardSection.overview, job: job),
      snapshot: snapshotJson(
        agents: [
          {
            ...agentSessionJson(name: 'a', vendor: 'claude', jobId: job),
            'cwd': folder,
          },
        ],
      ),
      world: FakeConsoleWorld()..folders[job] = folder,
    );
    final conductor = opened.consoles.conductor;
    final console = conductor.shown!;
    await ttyIn(tester, console);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    opened.window.openFileTab(row, notes.path);
    await tester.pump();
    expect(opened.window.layout.fileTabs[row]?.shown, notes.path);
    final calls = opened.controller.routineCalls!;
    RoutineTerminalOrder order(int count, RoutinePlace place) =>
        RoutineTerminalOrder(
          project: folder,
          routine: 'watch',
          title: 'Watch',
          run: 'watch-$count',
          place: place,
          by: RoutineTrigger.owner,
          keeper: '/bin/saqlume-run',
          address: 'abc/watch/watch-$count',
        );
    bool seen(int count) =>
        opened.controller.routineRunSeen!(folder, 'watch', 'watch-$count');

    expect(await calls.terminal(order(1, RoutinePlace.bottom)), isNull);
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump();
    }
    expect(conductor.shellTerminals, isEmpty);
    expect(opened.window.layout.fileTabs[row]?.shown, isNull);
    expect(opened.consoles.bottoms.of(job).open, isTrue);
    expect(seen(1), isTrue);
    expect(seen(2), isFalse, reason: 'another run');

    opened.window.showFileTab(row, notes.path);
    expect(seen(1), isFalse, reason: 'under a tab');
    opened.window.showFileTab(row, null);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(seen(1), isFalse, reason: 'another app is at the front');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(seen(1), isTrue);
    opened.controller.openSection(DashboardSection.settings);
    await tester.pump();
    expect(seen(1), isFalse, reason: 'a page is in the centre');

    // A page has no terminal under it: one of the routine's own.
    expect(await calls.terminal(order(2, RoutinePlace.bottom)), isNull);
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump();
    }
    final terminal = conductor.shellTerminals.single;
    expect(opened.controller.centreTerminal, terminal.id);
    expect(seen(2), isTrue);
    expect(opened.window.layout.terminals.single.routine, (
      project: folder,
      key: 'watch',
    ));
    unawaited(conductor.releaseAll());
    await tester.pump(const Duration(seconds: 5));
  });

  /// Decision 5: the host keeps a mirror of the consoles' terminals and of
  /// the one in the centre. It is told on a change only: the conductor
  /// tells of every turn of every console, and a console still starting has
  /// no terminal to tell.
  testWidgets('the host is told the consoles\' terminals on a change only', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);
    opened.consoles.world.ptys.single.say('hello');
    await tester.pumpAndSettle();

    await hostSays(tester, 'openSection', {'section': 'settings'});
    await hostSays(tester, 'openSection', {'section': 'alerts'});

    expect(
      host.calls
          .where((call) => call.method == 'consoleTerminals')
          .map((call) => call.arguments),
      [
        {
          'ttys': [tty],
          'shown': tty,
        },
        {
          'ttys': [tty],
          'shown': null,
        },
      ],
    );
  });

  /// A console under a file's tab is out of the owner's sight: its session
  /// finishing there calls him, as from any other place (task 18).
  testWidgets("a console under a file's tab is not told as shown", (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);
    Object? shown() =>
        (host.calls
                .where((call) => call.method == 'consoleTerminals')
                .last
                .arguments
            as Map)['shown'];
    expect(shown(), tty);

    final notes = '${Directory.systemTemp.path}/saqlume-task-18.md';
    opened.window.openFileTab('job:975e0f1b', notes);
    await tester.pump();
    expect(shown(), isNull, reason: "under a file's tab it is out of sight");
    opened.window.showFileTab('job:975e0f1b', null);
    await tester.pump();
    expect(shown(), tty);
  });

  /// A banner is the owner asking for the session by name: it shows the
  /// session itself, not the file over it, and the host takes him for there
  /// (the second review of task 18).
  testWidgets("a banner shows the console itself, not the file over it", (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);
    final notes = '${Directory.systemTemp.path}/saqlume-task-18.md';
    opened.window.openFileTab('job:975e0f1b', notes);
    await tester.pump();

    expect(await hostAsks(tester, 'showConsole', {'tty': tty}), isTrue);
    expect(opened.window.layout.fileTabs['job:975e0f1b']?.shown, isNull);
    expect(
      (host.calls
              .where((call) => call.method == 'consoleTerminals')
              .last
              .arguments
          as Map)['shown'],
      tty,
    );
  });

  /// «View → Animation», by the owner's word of 2026-10-24: the item stills
  /// the window's signs and starts them again, and its tick is the window's,
  /// told on a change only.
  testWidgets('View → Animation stills the signs and starts them again', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      signsFollowView: true,
      layout: WindowLayout.initial.withSignsMove(false),
    );
    bool moves() => SignMotion.movesIn(
      tester.element(find.byKey(const Key('window-left'))),
    );

    expect(moves(), isFalse);
    await hostSays(tester, 'toggleSignMotion', {});
    expect(moves(), isTrue);
    await hostSays(tester, 'toggleSignMotion', {});
    expect(moves(), isFalse);
    expect(told('setSignMotionMenu', 'on'), [false, true, false]);
  });

  /// The app's own window keeps its signs still whatever the layout says
  /// (`SaqlumeApp.signsMayMove`, the owner's word of 2026-11-21): a step of a
  /// sign redraws the whole window on macOS. The item is hidden, and a word
  /// of it from the host moves nothing either.
  testWidgets('signs that may not move stand still under View → Animation', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      signsFollowView: true,
      signsMayMove: false,
    );
    bool moves() => SignMotion.movesIn(
      tester.element(find.byKey(const Key('window-left'))),
    );

    expect(moves(), isFalse);
    await hostSays(tester, 'toggleSignMotion', {});
    expect(moves(), isFalse);
  });

  /// «View → Signs»: the choice is the window's, told to the host on a change
  /// only, and the rows under it draw by it. A word this build lacks is no
  /// choice.
  testWidgets('View → Signs switches the signs between robots and cups', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      signsFollowView: true,
      snapshot: snapshotJson(
        agents: [agentSessionJson(id: 'busy', name: 'busy', state: 'working')],
      ),
    );
    SignStyle drawn() => SignStyleScope.of(
      tester.element(find.byKey(const Key('working-busy'))),
    );

    expect(drawn(), SignStyle.robots);
    await hostSays(tester, 'setSignStyle', {'style': 'cups'});
    expect(drawn(), SignStyle.cups);
    await hostSays(tester, 'setSignStyle', {'style': 'teapots'});
    expect(drawn(), SignStyle.cups);
    await hostSays(tester, 'setSignStyle', {'style': 'robots'});
    expect(drawn(), SignStyle.robots);
    expect(told('setSignStyleMenu', 'style'), ['robots', 'cups', 'robots']);
  });

  /// Only the scopes above the window follow «View → Signs» and «View →
  /// Animation» (`SaqlumeApp._moving`): the window's widget is the one built
  /// before, and its state and the console's live on, the terminal in it too.
  testWidgets('View → Signs and Animation leave the window and its console', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      signsFollowView: true,
      layout: WindowLayout.initial
          .showing(DashboardSection.overview, job: '975e0f1b')
          .withSignsMove(false),
      snapshot: snapshotJson(),
    );
    await ttyIn(tester, opened.consoles.conductor.shown!);
    final window = tester.widget(find.byType(SaqlumeWindow));
    final windowState = tester.state(find.byType(SaqlumeWindow));
    final console = tester.state(find.byType(ConsoleView));

    await hostSays(tester, 'setSignStyle', {'style': 'cups'});
    await hostSays(tester, 'toggleSignMotion', {});
    // The switch is seen inside the console, so it did reach it.
    final inside = tester.element(find.byType(ConsoleView));
    expect(SignStyleScope.of(inside), SignStyle.cups);
    expect(SignMotion.movesIn(inside), isTrue);
    await hostSays(tester, 'toggleSignMotion', {});

    expect(
      identical(tester.widget(find.byType(SaqlumeWindow)), window),
      isTrue,
    );
    expect(
      identical(tester.state(find.byType(SaqlumeWindow)), windowState),
      isTrue,
    );
    expect(identical(tester.state(find.byType(ConsoleView)), console), isTrue);
  });

  /// «View → Terminal» and ⌘J: the item is the shown console's, said to the
  /// host on a change only, and the host's word reaches that console.
  testWidgets('the item is available only over a console with a job', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    opened.consoles.world.ptys.single.say('hello');
    await tester.pumpAndSettle();

    await hostSays(tester, 'toggleBottomTerminal', {});
    expect(opened.consoles.bottoms.of('975e0f1b').open, isTrue);

    await hostSays(tester, 'openSection', {'section': 'settings'});
    await hostSays(tester, 'openSection', {'section': 'alerts'});
    await hostSays(tester, 'toggleBottomTerminal', {});

    expect(opened.consoles.bottoms.of('975e0f1b').open, isTrue);
    expect(told('setTerminalMenuAvailable', 'available'), [true, false]);
    final conductor = opened.consoles.conductor;
    await conductor
        .existingBottomOf(conductor.consoles.single)!
        .release(quitting: true);
  });

  /// «View → Conversation» and ⌘Y: History's tab over the console and the
  /// console's back, kept with the row: «беседу сделать отдельной вкладкой
  /// наравне с Консолью» (the owner's task 74, 2026-12-03). ⌥⌘Y showed and
  /// put away its drawer under the console, and ⌘Y turned that between
  /// there and over the whole console, till «убери Беседу из Консоли» (the
  /// owner, 2026-12-04).
  testWidgets("the conversation item turns between History's tab and the "
      "console's", (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    await tester.pumpAndSettle();
    bool full() => opened.window.layout.historyDrawerOf('job:975e0f1b').full;

    expect(full(), isFalse);
    for (final expected in [true, false, true]) {
      await hostSays(tester, 'toggleHistory', {});
      expect(full(), expected);
    }
    expect(
      WindowLayout.fromJson(opened.window.layout.toJson())!
          .historyDrawerOf('job:975e0f1b')
          .full,
      isTrue,
      reason: 'kept with the row',
    );
  });

  /// History's tab beside the console's (the owner's task 74, 2026-12-03):
  /// ⌘Y over a file shown shows it, as a press on the tab does, and does
  /// not take it down.
  testWidgets('the conversation item over a file shown shows History', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    await tester.pumpAndSettle();
    const key = 'job:975e0f1b';
    const file = '/Users/owner/work/a.md';
    HistoryDrawerPlace drawer() => opened.window.layout.historyDrawerOf(key);
    String? shown() => opened.window.layout.fileTabs[key]?.shown;

    // Over the console's tab.
    opened.window.openFileTab(key, file);
    await tester.pump();
    expect(shown(), file);
    expect(drawer().full, isFalse);
    await hostSays(tester, 'toggleHistory', {});
    expect(drawer().full, isTrue);
    expect(shown(), isNull, reason: 'History shown, the file let go');
    await hostSays(tester, 'toggleHistory', {});
    expect(drawer().full, isFalse);

    // Over History's.
    opened.window
      ..setHistoryDrawerOf(key, drawer().copyWith(full: true))
      ..showFileTab(key, file);
    await tester.pump();
    expect(shown(), file);
    await hostSays(tester, 'toggleHistory', {});
    expect(drawer().full, isTrue, reason: 'over the file, it stays');
    expect(shown(), isNull);
    await hostSays(tester, 'toggleHistory', {});
    expect(drawer().full, isFalse);
  });

  /// The numbers on the buttons: the changes of the checkout the console's
  /// session works in on Source Control, the open tasks of its project on To
  /// Do; none for zero.
  Finder badge(String tab) => find.descendant(
    of: find.byKey(Key('tab-$tab')),
    matching: find.byKey(Key('tab-$tab-count')),
  );

  String? badgeText(WidgetTester tester, String tab) =>
      badge(tab).evaluate().isEmpty
      ? null
      : tester
            .widget<Text>(
              find.descendant(of: badge(tab), matching: find.byType(Text)),
            )
            .data;

  /// The console's header asks the real `git` of the repository the case
  /// built, as it does for any folder: lets those processes end.
  Future<void> drainProcesses(WidgetTester tester) async {
    // One question after another, each answered by a real process.
    for (var turn = 0; turn < 12; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  /// Takes the window down and lets what it had asked of `git` end.
  Future<void> endCounted(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    for (var turn = 0; turn < 3; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(seconds: 30));
    }
  }

  Future<
    ({
      WindowCase opened,
      String project,
      String worktree,
      List<String> asked,
      List<GitWatch> made,
    })
  >
  openCounted(
    WidgetTester tester, {
    required List<Map<String, Object?>> agents,
    Map<String, String> folders = const {},
  }) async {
    final root = Directory.systemTemp.createTempSync('window_counts');
    addTearDown(() => root.deleteSync(recursive: true));
    final project = root.resolveSymbolicLinksSync();
    final worktree = '$project/.claude/worktrees/near';
    // A repository with one linked worktree, as git leaves its files.
    final admin = '$project/.git/worktrees/near';
    Directory(admin).createSync(recursive: true);
    File('$project/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    File('$admin/gitdir').writeAsStringSync('$worktree/.git\n');
    File('$admin/HEAD').writeAsStringSync('ref: refs/heads/near\n');
    File('$admin/commondir').writeAsStringSync('../..\n');
    Directory(worktree).createSync(recursive: true);
    File('$worktree/.git').writeAsStringSync('gitdir: $admin\n');
    // Two open tasks, and an epic, which is none.
    Directory('$project/.saqlume/tracker').createSync(recursive: true);
    helper.reply('tracker_list', {
      'project': project,
      'exists': true,
      'revision': 1,
      'git': 'ok',
      'items': [
        for (var number = 1; number <= 3; number++)
          {
            'number': number,
            'folder': '$number',
            'is_epic': number == 3,
            'epic': null,
            'title': 'Item $number',
            'status': 'open',
            'order': number * 1024,
            'created': '2026-11-19 10:00',
            'closed': null,
          },
      ],
      'aliases': <String, Object?>{},
      'notes': null,
    });
    final asked = <String>[];
    final made = <GitWatch>[];
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [
          for (final agent in agents)
            {
              ...agent,
              'cwd': (agent['cwd'] as String).replaceAll('@', project),
            },
        ],
      ),
      world: FakeConsoleWorld()
        ..folders['975e0f1b'] = project
        ..folders['aaaa0001'] = project
        ..leavesOnWrite = {'\x1a'},
      watchGit: () {
        final watch = fakeGitWatch(
          changes: {project: 2, worktree: 5},
          asked: asked,
        );
        made.add(watch);
        return watch;
      },
    );
    await tester.pump();
    await settleIo(tester, () => asked.any((a) => a.endsWith(' status')));
    await drainProcesses(tester);
    return (
      opened: opened,
      project: project,
      worktree: worktree,
      asked: asked,
      made: made,
    );
  }

  testWidgets('Source Control counts the changes of the checkout the '
      'session works in, Tracker its open tasks', (tester) async {
    final c = await openCounted(
      tester,
      agents: [
        agentSessionJson(
          vendor: 'claude',
          jobId: '975e0f1b',
          cwd: '@/.claude/worktrees/near',
        ),
      ],
    );

    expect(
      c.opened.shownProject.folder,
      c.project,
      reason: 'the console\'s own folder',
    );
    // The helper's row says the worktree, as the Git block reads it.
    expect(badgeText(tester, 'source'), '5');
    expect(badgeText(tester, 'tracker'), '2');
    expect(badge('health'), findsNothing);
    await endCounted(tester);
  });

  testWidgets('the Git block of the Source tab reads the window\'s watch', (
    tester,
  ) async {
    final c = await openCounted(
      tester,
      agents: [
        agentSessionJson(
          vendor: 'claude',
          jobId: '975e0f1b',
          cwd: '@/.claude/worktrees/near',
        ),
      ],
    );
    c.opened.window.openTab(PanelTab.source);
    await tester.pump();

    expect(find.byType(GitBlock), findsOneWidget);
    expect(c.made, hasLength(1), reason: 'one watch, the windows own');
    expect(
      tester.widget<GitBlock>(find.byType(GitBlock)).shared,
      same(c.made.single),
    );
    await endCounted(tester);
  });

  testWidgets('a console switch shows the new console\'s numbers, never the '
      'old ones', (tester) async {
    final c = await openCounted(
      tester,
      agents: [
        agentSessionJson(
          vendor: 'claude',
          jobId: '975e0f1b',
          cwd: '@/.claude/worktrees/near',
        ),
        agentSessionJson(
          id: 'session-2',
          vendor: 'claude',
          jobId: 'aaaa0001',
          cwd: '@',
        ),
      ],
    );
    expect(badgeText(tester, 'source'), '5');

    await hostOpensConsole(tester, 'aaaa0001');
    await settleIo(tester, () => badgeText(tester, 'source') == '2');
    await drainProcesses(tester);
    expect(badgeText(tester, 'source'), '2');
    expect(badgeText(tester, 'tracker'), '2');
    await c.opened.consoles.conductor.releaseAll();
    await endCounted(tester);
  });

  testWidgets('a page with no project shows no counts', (tester) async {
    final c = await openCounted(
      tester,
      agents: [agentSessionJson(vendor: 'claude', jobId: '975e0f1b', cwd: '@')],
    );
    expect(badgeText(tester, 'source'), '2');

    await hostSays(tester, 'openSection', {'section': 'alerts'});
    await tester.pumpAndSettle();
    expect(c.opened.window.layout.place, noProjectPlace);
    expect(badge('source'), findsNothing);
    expect(badge('tracker'), findsNothing);
    await endCounted(tester);
  });

  /// Over a project with no tracker the tab opens on the offer of one, and
  /// takes no keys either, by ⌃⌘T or by its button.
  testWidgets('the tracker tab over a project with no tracker opens its '
      'offer, the keys where they were', (tester) async {
    final root = Directory.systemTemp.createTempSync('window_offer_keys');
    addTearDown(() => root.deleteSync(recursive: true));
    final project = root.resolveSymbolicLinksSync();
    File('$project/todo.md').writeAsStringSync('- [ ] a\n');
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
      world: FakeConsoleWorld()
        ..folders['975e0f1b'] = project
        ..leavesOnWrite = {'\x1a'},
    );
    await tester.pump();
    expect(opened.shownProject.project, project);
    String? keys() => FocusManager.instance.primaryFocus?.debugLabel;
    expect(keys(), 'console');
    final offer = find.byKey(const Key('tracker-tab-start'));

    await hostSays(tester, 'toggleTab', {'tab': 'tracker'});
    expect(openTab(tester), PanelTab.tracker);
    expect(offer, findsOneWidget);
    expect(keys(), 'console');
    await hostSays(tester, 'toggleTab', {'tab': 'tracker'});
    expect(openTab(tester), isNull);
    expect(keys(), 'console');
    await tester.tap(find.byKey(const Key('tab-tracker')));
    await tester.pumpAndSettle();
    expect(openTab(tester), PanelTab.tracker);
    expect(offer, findsOneWidget);
    expect(keys(), 'console');
    expect(badge('tracker'), findsNothing, reason: 'the file is not counted');
    // The look for the file ends on the real loop.
    await settleIo(
      tester,
      () => find.textContaining('todo.md').evaluate().isNotEmpty,
    );

    await opened.consoles.conductor.releaseAll();
  });

  /// «сейчас, если трекера нет, на вкладе трекера блоки всё равно стоят.
  /// убери […] на вкладку трекера, если трекера нет, переносить блоки
  /// нельзя» (the owner, 2026-12-27, task 588).
  // The Tracker tab (task 588) and the Routines tab (task 591).
  group('the tabs of a tracker, in a project with none', () {
    const git = CompactBlockKind.git;
    const processes = CompactBlockKind.processes;
    final words = lookupAppLocalizations(const Locale('en'));
    late String project;

    setUp(() {
      final root = Directory.systemTemp.createTempSync('window_tracker_tab');
      addTearDown(() => root.deleteSync(recursive: true));
      project = root.resolveSymbolicLinksSync();
    });

    Map<String, Object?> made() => {
      'project': project,
      'exists': true,
      'revision': 1,
      'git': 'ok',
      'items': <Object?>[],
      'aliases': <String, Object?>{},
      'notes': null,
    };

    void listed() => helper.reply('tracker_list', made());

    Future<WindowCase> open(
      WidgetTester tester, {
      WindowLayout? layout,
      SaqlumeFolderUntracker? untrack,
    }) async {
      final opened = await openWindow(
        tester,
        helper,
        size: const Size(1400, 1600),
        untrack: untrack,
        layout: (layout ?? WindowLayout.initial).showing(
          DashboardSection.overview,
          job: '975e0f1b',
        ),
        snapshot: snapshotJson(),
        world: FakeConsoleWorld()
          ..folders['975e0f1b'] = project
          ..leavesOnWrite = {'\x1a'},
      );
      await tester.pumpAndSettle();
      expect(opened.shownProject.project, project);
      return opened;
    }

    Finder refusal() => find.byKey(const Key('tracker-tab-import-refused'));

    testWidgets('tracker: the words and the button, not a block, till '
        'the tracker is made, and again once it is deleted', (tester) async {
      const tab = PanelTab.tracker;
      final opened = await open(tester);
      await hostSays(tester, 'toggleTab', {'tab': tab.name});
      final start = find.byKey(const Key('tracker-tab-start'));
      void bare() {
        expect(find.text(words.trackerWorkingNoTracker), findsOneWidget);
        expect(start, findsOneWidget);
        expect(find.text(words.panelNoBlocks), findsNothing);
        for (final kind in WindowLayout.initial.blocksOf(tab)) {
          expect(blockOn('window-right', kind), findsNothing, reason: '$kind');
        }
      }

      await settleIo(
        tester,
        () => tester.widget<ButtonStyleButton>(start).enabled,
      );
      bare();

      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      listed();
      helper.reply('tracker_change', made());
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(find.byType(TrackerTabOffer), findsNothing);
      for (final kind in WindowLayout.initial.blocksOf(tab)) {
        expect(blockOn('window-right', kind), findsOneWidget, reason: '$kind');
      }
      expect(refusal(), findsNothing);

      Directory('$project/.saqlume/tracker').deleteSync();
      await hostSays(tester, 'removeTracker', {});
      await tester.tap(find.byKey(const Key('remove-tracker-confirm')));
      await tester.pumpAndSettle();
      bare();
      await opened.consoles.conductor.releaseAll();
    });

    // «трекер отдельной кнопкой, сценарии разреши без трекера» (the owner,
    // 2026-12-30, task 616).
    testWidgets('routines: the words and the button of a new one, till a '
        'session makes the first, with no tracker', (tester) async {
      final opened = await open(tester);
      await hostSays(tester, 'toggleTab', {'tab': 'routines'});
      final add = find.byKey(const Key('routines-tab-new'));
      expect(find.byType(RoutinesTabOffer), findsOneWidget);
      expect(find.text(words.trackerRoutineNone), findsOneWidget);
      expect(find.text(words.routinesTabSays), findsOneWidget);
      expect(find.text(words.trackerWorkingNoTracker), findsNothing);
      expect(
        blockOn('window-right', CompactBlockKind.trackerRoutineManual),
        findsNothing,
      );

      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(
        opened.window.layout.fileTabs.values.expand((tabs) => tabs.files),
        contains(
          predicate<String>(
            (path) => trackerNewTabOf(path)?.routine == RoutineKind.manual,
          ),
        ),
      );
      expect(
        helper.requests.where((request) => request.type == 'tracker_change'),
        isEmpty,
        reason: 'no tracker is made',
      );

      Directory('$project/.saqlume/routines/mail').createSync(recursive: true);
      helper
        ..reply('tracker_list', {
          ...made(),
          'exists': false,
          'routine_archive': [
            {'key': 'mail', 'title': 'Mail', 'status': 'done'},
          ],
        })
        ..publish(
          snapshotJson()
            ..['trackers'] = [
              {'project': project, 'revision': 1},
            ],
        );
      await tester.pumpAndSettle();
      expect(find.byType(RoutinesTabOffer), findsNothing);
      expect(
        blockOn('window-right', CompactBlockKind.trackerRoutineManual),
        findsOneWidget,
      );
      await hostSays(tester, 'toggleTab', {'tab': 'tracker'});
      expect(find.byType(TrackerTabOffer), findsOneWidget);
      await opened.consoles.conductor.releaseAll();
    });

    // The review of task 616, findings 5 and 7: with no tracker the Backlog
    // is not there to say it.
    testWidgets('its folder in the git of the project is said over the tabs, '
        'with the button that takes it out', (tester) async {
      Directory('$project/.saqlume/routines/mail').createSync(recursive: true);
      Map<String, Object?> list(String git, {bool seen = false}) => {
        ...made(),
        'exists': false,
        'git': git,
        'seen_by_git': seen,
        'routine_archive': [
          {'key': 'mail', 'title': 'Mail', 'status': 'done'},
        ],
      };
      helper.reply('tracker_list', list('in_project_git'));
      final asked = <String>[];
      var goes = false;
      final opened = await open(
        tester,
        untrack: (project) async {
          asked.add(project);
          return goes;
        },
      );
      final untrack = find.byKey(const Key('tracker-untrack'));
      for (final tab in [
        PanelTab.queues,
        PanelTab.tracker,
        PanelTab.routines,
      ]) {
        await hostSays(tester, 'toggleTab', {'tab': tab.name});
        await settleIo(tester, () => untrack.evaluate().isNotEmpty);
        expect(untrack, findsOneWidget, reason: tab.name);
        expect(find.text(words.trackerInProjectGit), findsOneWidget);
      }

      await tester.tap(untrack);
      await tester.pumpAndSettle();
      expect(find.text(words.trackerUntrackFailed), findsOneWidget);

      goes = true;
      helper.reply('tracker_list', list('ok', seen: true));
      await tester.tap(untrack);
      await settleIo(tester, () => untrack.evaluate().isEmpty);
      await tester.pumpAndSettle();
      expect(asked, [project, project]);
      expect(find.text(words.saqlumeSeenByGit), findsOneWidget);

      helper
        ..reply('tracker_list', list('ok'))
        ..publish(
          snapshotJson()
            ..['trackers'] = [
              {'project': project, 'revision': 2},
            ],
        );
      await settleIo(
        tester,
        () => find.text(words.saqlumeSeenByGit).evaluate().isEmpty,
      );
      expect(untrack, findsNothing);
      await opened.consoles.conductor.releaseAll();
    });

    testWidgets('with a tracker the Backlog says it, once', (tester) async {
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      helper.reply('tracker_list', {...made(), 'git': 'in_project_git'});
      final opened = await open(tester);
      final untrack = find.byKey(const Key('tracker-untrack'));
      for (final tab in [PanelTab.tracker, PanelTab.routines]) {
        await hostSays(tester, 'toggleTab', {'tab': tab.name});
        await settleIo(tester, () => untrack.evaluate().isNotEmpty);
        expect(untrack, findsOneWidget, reason: tab.name);
      }
      await opened.consoles.conductor.releaseAll();
    });

    for (final tab in [PanelTab.tracker, PanelTab.routines]) {
      testWidgets('${tab.name}: a block carried to it is on its home tab', (
        tester,
      ) async {
        final opened = await open(
          tester,
          layout: WindowLayout.initial.carriedToTab(git, tab),
        );
        await hostSays(tester, 'toggleTab', {'tab': tab.name});
        expect(blockOn('window-right', git), findsNothing);
        await hostSays(tester, 'toggleTab', {'tab': 'source'});
        expect(blockOn('window-right', git), findsOneWidget);
        expect(
          WindowLayout.decode(opened.memory.writes.last)!.blocksOf(tab),
          contains(git),
          reason: 'it is written where the owner put it',
        );
        await opened.consoles.conductor.releaseAll();
      });

      testWidgets(
        '${tab.name}: its button takes no block and opens under none',
        (tester) async {
          final opened = await open(tester);
          final before = opened.window.layout.toJson();
          final mouse = await tester.startGesture(
            tester.getCenter(
              find.byKey(ValueKey('block-carry-${processes.name}')),
            ),
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await tester.pump();
          await mouse.moveBy(const Offset(0, 20));
          await tester.pump();
          await mouse.moveTo(
            tester.getCenter(find.byKey(Key('tab-${tab.name}'))),
          );
          await tester.pump();
          expect(find.byKey(Key('tab-${tab.name}-aimed')), findsNothing);
          await tester.pump(_tabWait * 2);
          expect(openTab(tester), PanelTab.health);
          await mouse.up();
          await tester.pumpAndSettle();
          expect(opened.window.layout.toJson(), before);
          await opened.consoles.conductor.releaseAll();
        },
      );
    }

    // The tracker made, its blocks take the place of the button, and only
    // the Backlog tells why the tasks did not come over (the review of the
    // design, finding 2); on the Routines tab no block of its own does.
    const tracker = PanelTab.tracker;
    const routines = PanelTab.routines;
    for (final (says, tab, backlog, tall, line) in [
      (
        'the Backlog says it, and the tab does not',
        tracker,
        tracker,
        null,
        false,
      ),
      (
        'with the Backlog on the left the tab says it',
        tracker,
        null,
        null,
        true,
      ),
      (
        'under a block taking the whole tab the tab says it',
        tracker,
        tracker,
        CompactBlockKind.trackerArchive,
        true,
      ),
      ('the Routines tab says it', routines, tracker, null, true),
      (
        'the Backlog on the Routines tab says it, and the tab does not',
        routines,
        routines,
        null,
        false,
      ),
    ]) {
      testWidgets('the tasks refused after the tracker is made: $says', (
        tester,
      ) async {
        File('$project/todo.md').writeAsStringSync('- [ ] a\n');
        final opened = await open(
          tester,
          layout: backlog == null
              ? WindowLayout.initial.carriedToLeft(
                  CompactBlockKind.trackerBacklog,
                )
              : WindowLayout.initial.carriedToTab(
                  CompactBlockKind.trackerBacklog,
                  backlog,
                  beside: backlog == tracker
                      ? CompactBlockKind.trackerWorking
                      : null,
                ),
        );
        if (tall != null) opened.window.setTall(tab, tall);
        await hostSays(tester, 'toggleTab', {'tab': tracker.name});
        final start = find.byKey(const Key('tracker-tab-start'));
        await settleIo(
          tester,
          // The Backlog on the left looks for the file by itself, and may be
          // the first to name it: the button is what is pressed.
          () =>
              start.evaluate().isNotEmpty &&
              tester.widget<ButtonStyleButton>(start).enabled,
        );
        Directory('$project/.saqlume/tracker').createSync(recursive: true);
        listed();
        helper
          ..reply('tracker_change', made())
          ..refuseIf(
            'tracker_change',
            (payload) => (payload['change']! as Map)['kind'] == 'import_todo',
            code: 'tracker_write_failed',
            message: 'The disk is full.',
          );
        await tester.tap(start);
        await settleIo(
          tester,
          () => find.byType(TrackerTabOffer).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();
        if (tab != tracker) {
          await hostSays(tester, 'toggleTab', {'tab': tab.name});
          await tester.pumpAndSettle();
        }
        expect(refusal(), line ? findsOneWidget : findsNothing);
        await opened.consoles.conductor.releaseAll();
      });
    }
  });

  /// «тоже самое надо сделать с вкладкой Git» (the owner, 2026-12-27, task
  /// 593), with the window's own word on repositories and the real git.
  group('the Git tab, in a project outside git', () {
    const git = CompactBlockKind.git;
    const processes = CompactBlockKind.processes;
    final words = lookupAppLocalizations(const Locale('en'));
    final start = find.byKey(const Key('source-tab-start'));
    late String project;

    setUp(() {
      final root = Directory.systemTemp.createTempSync('window_source_tab');
      addTearDown(() => root.deleteSync(recursive: true));
      project = root.resolveSymbolicLinksSync();
    });

    Future<WindowCase> open(
      WidgetTester tester, {
      WindowLayout? layout,
      String? cwd,
    }) async {
      final opened = await openWindow(
        tester,
        helper,
        size: const Size(1400, 1600),
        layout: (layout ?? WindowLayout.initial).showing(
          DashboardSection.overview,
          job: '975e0f1b',
        ),
        snapshot: snapshotJson(
          agents: [agentSessionJson(jobId: '975e0f1b', cwd: cwd ?? project)],
        ),
        world: FakeConsoleWorld()
          ..folders['975e0f1b'] = project
          ..leavesOnWrite = {'\x1a'},
        watchRepository: GitPresence.new,
      );
      await tester.pumpAndSettle();
      expect(opened.shownProject.project, project);
      return opened;
    }

    void bare() {
      expect(find.text(words.repositoryNone), findsOneWidget);
      expect(start, findsOneWidget);
      expect(find.text(words.panelNoBlocks), findsNothing);
      for (final kind in WindowLayout.initial.blocksOf(PanelTab.source)) {
        expect(blockOn('window-right', kind), findsNothing, reason: '$kind');
      }
    }

    void stands() {
      expect(find.byType(SourceTabOffer), findsNothing);
      for (final kind in WindowLayout.initial.blocksOf(PanelTab.source)) {
        expect(blockOn('window-right', kind), findsOneWidget, reason: '$kind');
      }
      // The watches of the blocks heard of it too.
      expect(find.textContaining('not in git'), findsNothing);
    }

    testWidgets('the words and the button, not a block, till a repository is '
        'made, and again once it is gone', (tester) async {
      final opened = await open(tester);
      await hostSays(tester, 'toggleTab', {'tab': 'source'});
      bare();

      // By a hand outside the window, both ways: each is waited for, for the
      // cases' watcher sees nothing of what came and went between its looks.
      await tester.runAsync(
        () => Process.run('git', ['init'], workingDirectory: project),
      );
      await settleIo(tester, () => start.evaluate().isEmpty);
      stands();
      Directory('$project/.git').deleteSync(recursive: true);
      await settleIo(tester, () => start.evaluate().isNotEmpty);
      bare();

      await tester.tap(start);
      await settleIo(tester, () => start.evaluate().isEmpty);
      stands();
      expect(File('$project/.git/HEAD').existsSync(), isTrue);
      await opened.consoles.conductor.releaseAll();
      await endCounted(tester);
    });

    testWidgets('its button takes no block and opens under none', (
      tester,
    ) async {
      final opened = await open(tester);
      final before = opened.window.layout.toJson();
      final mouse = await tester.startGesture(
        tester.getCenter(find.byKey(ValueKey('block-carry-${processes.name}'))),
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await tester.pump();
      await mouse.moveBy(const Offset(0, 20));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(find.byKey(const Key('tab-source'))));
      await tester.pump();
      expect(find.byKey(const Key('tab-source-aimed')), findsNothing);
      await tester.pump(_tabWait * 2);
      expect(openTab(tester), PanelTab.health);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(opened.window.layout.toJson(), before);
      await opened.consoles.conductor.releaseAll();
    });

    testWidgets('a block carried to it is on its home tab', (tester) async {
      final opened = await open(
        tester,
        layout: WindowLayout.initial.carriedToTab(processes, PanelTab.source),
      );
      expect(blockOn('window-right', processes), findsOneWidget);
      await hostSays(tester, 'toggleTab', {'tab': 'source'});
      expect(blockOn('window-right', processes), findsNothing);
      bare();
      await opened.consoles.conductor.releaseAll();
    });

    testWidgets('a session working in a repository elsewhere has the blocks', (
      tester,
    ) async {
      final elsewhere = Directory.systemTemp.createTempSync('window_elsewhere');
      addTearDown(() => elsewhere.deleteSync(recursive: true));
      final folder = elsewhere.resolveSymbolicLinksSync();
      await tester.runAsync(
        () => Process.run('git', ['init'], workingDirectory: folder),
      );
      final opened = await open(tester, cwd: folder);
      await hostSays(tester, 'toggleTab', {'tab': 'source'});
      expect(blockOn('window-right', git), findsOneWidget);
      expect(start, findsNothing);
      await opened.consoles.conductor.releaseAll();
      await endCounted(tester);
    });

    testWidgets('with no session in the centre says that alone', (
      tester,
    ) async {
      await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        watchRepository: GitPresence.new,
      );
      await hostSays(tester, 'toggleTab', {'tab': 'source'});
      expect(find.byType(SourceTabOffer), findsOneWidget);
      expect(start, findsNothing);
      expect(blockOn('window-right', git), findsNothing);
    });
  });

  // «"Удалить трекер" перенеси в Инструменты» (the owner, task 125): the
  // item names the project shown and is there while it has a tracker.
  testWidgets('Tools deletes the tracker of the project shown', (tester) async {
    final root = Directory.systemTemp.createTempSync('window_tracker_remove');
    addTearDown(() => root.deleteSync(recursive: true));
    final project = root.resolveSymbolicLinksSync();
    final name = project.split('/').last;
    Directory('$project/.saqlume/tracker').createSync(recursive: true);
    helper.reply('tracker_list', {
      'project': project,
      'exists': true,
      'revision': 1,
      'git': 'ok',
      'items': <Object?>[],
      'aliases': <String, Object?>{},
      'notes': null,
    });
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
      world: FakeConsoleWorld()
        ..folders['975e0f1b'] = project
        ..leavesOnWrite = {'\x1a'},
    );
    await tester.pumpAndSettle();
    expect(opened.shownProject.project, project);
    final words = lookupAppLocalizations(const Locale('en'));
    expect(
      told('setTrackerMenu', 'title').last,
      'Delete the Tracker of $name…',
    );

    // Asked first: Cancel keeps it.
    await hostSays(tester, 'removeTracker', {});
    expect(find.text(words.trackerRemoveTitle(name)), findsOneWidget);
    await tester.tap(find.text(words.stopCancel));
    await tester.pumpAndSettle();
    expect(told('trashTracker', 'folder'), isEmpty);

    // A refusal is said, and the tracker stays.
    host.fail(
      'trashTracker',
      PlatformException(code: 'trash_failed', message: 'not allowed'),
    );
    await hostSays(tester, 'removeTracker', {});
    await tester.tap(find.byKey(const Key('remove-tracker-confirm')));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerRemoveFailed('not allowed')), findsOneWidget);
    await tester.tap(find.text(words.stopClose));
    await tester.pumpAndSettle();
    expect(
      told('setTrackerMenu', 'title').last,
      'Delete the Tracker of $name…',
    );

    host.worksAgain('trashTracker');
    await hostSays(tester, 'removeTracker', {});
    Directory('$project/.saqlume/tracker').deleteSync();
    await tester.tap(find.byKey(const Key('remove-tracker-confirm')));
    await tester.pumpAndSettle();
    expect(told('trashTracker', 'folder'), [
      '$project/.saqlume/tracker',
      '$project/.saqlume/tracker',
    ]);
    expect(told('setTrackerMenu', 'title').last, isNull);

    // Nothing to delete: the item does nothing.
    await hostSays(tester, 'removeTracker', {});
    expect(find.byKey(const Key('remove-tracker-confirm')), findsNothing);

    await opened.consoles.conductor.releaseAll();
  });

  /// Task 67 of the tracker: «при переключении на вкладку трекера всегда
  /// открывается новая задача». Over a tracker, whose block has no field of
  /// a new task, opening the Tracker tab by ⌃⌘T or by its button opens the
  /// tab and nothing else: no tab of a new task in the centre, the keys
  /// where they were. A new task is the block's «+».
  testWidgets('the Tracker tab over a tracker opens no new task tab', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('window_tracker_new');
    addTearDown(() => root.deleteSync(recursive: true));
    final project = root.resolveSymbolicLinksSync();
    Directory('$project/.saqlume/tracker').createSync(recursive: true);
    helper.reply('tracker_list', {
      'project': project,
      'exists': true,
      'revision': 1,
      'git': 'ok',
      'items': [
        {
          'number': 1,
          'folder': '1-task',
          'is_epic': false,
          'epic': null,
          'title': 'Kept',
          'status': 'open',
          'order': 1024,
          'created': '2026-11-19 10:00',
          'closed': null,
        },
      ],
      'aliases': <String, Object?>{},
      'notes': null,
    });
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
      world: FakeConsoleWorld()
        ..folders['975e0f1b'] = project
        ..leavesOnWrite = {'\x1a'},
    );
    await tester.pumpAndSettle();
    expect(opened.shownProject.project, project);
    List<String> tabs() => [
      for (final tabs in opened.window.layout.fileTabs.values) ...tabs.files,
    ];
    expect(tabs(), isEmpty);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');

    // By ⌃⌘T: the tracker's rows, and the console keeps the keys.
    await hostSays(tester, 'toggleTab', {'tab': 'tracker'});
    expect(openTab(tester), PanelTab.tracker);
    expect(find.text('Kept'), findsOneWidget, reason: "the tracker's rows");
    expect(tabs(), isEmpty);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');

    // Folded and opened again by ⌃⌘T, then by the button from another tab
    // of the panel: still nothing in the centre.
    await hostSays(tester, 'toggleTab', {'tab': 'tracker'});
    expect(openTab(tester), isNull);
    await hostSays(tester, 'toggleTab', {'tab': 'tracker'});
    expect(openTab(tester), PanelTab.tracker);
    await hostSays(tester, 'toggleTab', {'tab': 'health'});
    expect(openTab(tester), PanelTab.health);
    await tester.tap(find.byKey(const Key('tab-tracker')));
    await tester.pumpAndSettle();
    expect(openTab(tester), PanelTab.tracker);
    expect(find.text('Kept'), findsOneWidget);
    expect(tabs(), isEmpty);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');

    // The block's «+» still opens one.
    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    expect(tabs(), [trackerNewTabPath(project, 'd1')]);

    await opened.consoles.conductor.releaseAll();
  });

  /// «File → Open in Code Editor» (⌘O) and «Show in Finder» (⌥⌘R): available
  /// while the conversation in the console has a folder, the first while the
  /// Mac has an editor; ⌘O opens the folder as </> in its card does. See
  /// `docs/records/2026-10-24-open-in-editor-design.md`.
  testWidgets('the folder items follow the conversation in the console', (
    tester,
  ) async {
    host
      ..reply('codeEditors', [
        {
          'id': 'vscode',
          'name': 'Visual Studio Code',
          'app': '/Applications/Visual Studio Code.app',
        },
      ])
      ..reply('openInCodeEditor', true);
    await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            name: 'kj',
            vendor: 'claude',
            jobId: '975e0f1b',
            cwd: '~/development/my/saqlume',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(told('setFolderMenu', 'editor').last, isTrue);
    expect(told('setFolderMenu', 'finder').last, isTrue);
    await hostSays(tester, 'openInEditor', {});
    expect(told('openInCodeEditor', 'path'), [
      '/Users/owner/development/my/saqlume',
    ]);

    await hostSays(tester, 'openSection', {'section': 'alerts'});
    await hostSays(tester, 'openInEditor', {});

    expect(told('setFolderMenu', 'editor').last, isFalse);
    expect(told('setFolderMenu', 'finder').last, isFalse);
    expect(told('openInCodeEditor', 'path'), hasLength(1));
  });

  /// Task 595: «когда я на странице проекта не работает Cmd-O, хотя карточка
  /// ряда это обещает», then «то, что в центре».
  testWidgets("the folder items open the project whose page the centre shows", (
    tester,
  ) async {
    host
      ..reply('codeEditors', [
        {
          'id': 'vscode',
          'name': 'Visual Studio Code',
          'app': '/Applications/Visual Studio Code.app',
        },
      ])
      ..reply('openInCodeEditor', true);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            name: 'kj',
            vendor: 'claude',
            jobId: '975e0f1b',
            cwd: '~/work/other',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(told('setFolderMenu', 'editor').last, isFalse);
    expect(told('setFolderMenu', 'finder').last, isFalse);

    opened.controller.showProject('~/work/panel');
    await tester.pumpAndSettle();
    expect(told('setFolderMenu', 'editor').last, isTrue);
    expect(told('setFolderMenu', 'finder').last, isTrue);
    await hostSays(tester, 'openInEditor', {});
    expect(told('openInCodeEditor', 'path'), ['/Users/owner/work/panel']);

    // The console over the page: its conversation's again.
    opened.controller.showConsole('975e0f1b');
    await tester.pumpAndSettle();
    await hostSays(tester, 'openInEditor', {});
    expect(told('openInCodeEditor', 'path').last, '/Users/owner/work/other');
  });

  /// Task 595: codex runs in a terminal of the window, which is no console.
  testWidgets('the folder items follow codex in the terminal in the centre', (
    tester,
  ) async {
    host
      ..reply('codeEditors', [
        {
          'id': 'vscode',
          'name': 'Visual Studio Code',
          'app': '/Applications/Visual Studio Code.app',
        },
      ])
      ..reply('openInCodeEditor', true);
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    await hostSays(tester, 'newTerminal', const {});
    await tester.pumpAndSettle();
    final terminal = opened.consoles.conductor.shellTerminals.single;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(told('setFolderMenu', 'editor').last, isFalse);

    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'codex-row',
            vendor: 'codex',
            tty: terminal.shell.tty,
            cwd: '~/work/panel',
            own: true,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(told('setFolderMenu', 'editor').last, isTrue);
    expect(told('setFolderMenu', 'finder').last, isTrue);
    await hostSays(tester, 'openInEditor', {});
    expect(told('openInCodeEditor', 'path'), ['/Users/owner/work/panel']);
    await opened.consoles.conductor.releaseAll();
  });

  /// A Cmd-click on a text file in a console goes to the window's code
  /// editor while the window is up, and to the system once it is gone.
  testWidgets('the consoles open text in the editor while the window is up', (
    tester,
  ) async {
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    final links = opened.consoles.links;

    expect(links.editor, isA<CodeEditorForConsole>());
    await tester.pumpWidget(const SizedBox());
    expect(links.editor, isNull);
  });

  /// «Edit» in the menu bar: the host names the item, and the console the
  /// owner is typing in does what the item's key does there.
  testWidgets('an item of Edit reaches the console with the focus', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, Object?>{'text': 'from the menu'}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
    );
    final pty = opened.consoles.world.ptys.single;
    pty.say('hello');
    await tester.pumpAndSettle();
    pty.written.clear();

    await hostSays(tester, 'edit', {'action': 'paste'});

    expect(pty.written.join(), 'from the menu');
    final conductor = opened.consoles.conductor;
    await conductor
        .existingBottomOf(conductor.consoles.single)
        ?.release(quitting: true);
  });

  /// The helper alone reads what a viewer shows. Once its snapshot puts
  /// another job on the console's terminal — `←` in the viewer went to
  /// another conversation — the title and the layout follow it.
  testWidgets('a console follows the job the helper sees on its terminal', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
        ],
      ),
    );
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);

    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
          agentSessionJson(
            id: 'session-2',
            name: 'other',
            vendor: 'claude',
            tty: tty,
            jobId: 'aaaa0001',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(opened.consoles.conductor.shown?.showing, 'aaaa0001');
    expect(opened.controller.centreConsole, (job: 'aaaa0001', tty: tty));
    expect(opened.window.layout.centreJob, 'aaaa0001');
    expect(
      told('setWindowTitle', 'title').last,
      // The session is named by its heading over the console.
      'saqlume · coding agent console',
    );
  });

  /// Decision 7: at Cmd-Q the host asks the window to let its consoles go
  /// and waits for the answer; by then every viewer was told Ctrl+Z, and
  /// Claude Code keeps the job running.
  testWidgets('Cmd-Q lets every console go before the window answers', (
    tester,
  ) async {
    final world = FakeConsoleWorld()..leavesOnWrite = {'\x1a'};
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
      world: world,
    );
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);

    expect(await hostAsks(tester, 'beforeQuit'), isNull);

    expect(world.ptys.single.written, ['\x1a']);
    expect(world.ptys.single.signals, isEmpty);
    expect(world.journal, contains('console $tty: released by ctrl-z'));
  });

  /// «промпт в Беседе не сохраняется после рестарта saqlume», «можно
  /// не сохранять на каждой правке, а только при выходе?» (the owner's task
  /// 119, 2026-12-05): History's prompts' drafts go to the disk at the quit,
  /// one sent and emptied this run off it.
  testWidgets('Cmd-Q writes History\'s prompts\' drafts before the window '
      'answers', (tester) async {
    addTearDown(conversationPromptDrafts.clear);
    final opened = await openWindow(tester, helper);
    final drafts = opened.consoles.conductor.promptDrafts;
    drafts.keep('sent', PromptDraft.atEnd('отправлено'));
    conversationPromptDrafts
      ..read('sent', drafts.of('sent'))
      ..put('sent', null)
      ..put('abc', const PromptDraft('почини это', base: 2, extent: 4));
    expect(drafts.of('abc'), isNull, reason: 'not before the quit');

    expect(await hostAsks(tester, 'beforeQuit'), isNull);

    expect(
      drafts.of('abc'),
      const PromptDraft('почини это', base: 2, extent: 4),
    );
    expect(drafts.of('sent'), isNull);
  });

  // «сразу, через 1, 2, 3 сек» (the owner's task 317): the book holds the
  // sends as long as the window's layout says, from the start and after a
  // change in Settings.
  testWidgets('the book holds as long as the layout says', (tester) async {
    addTearDown(() => heldSends.delay = heldSendDelay);
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.withSendDelay(Duration.zero),
    );
    expect(heldSends.delay, Duration.zero);
    opened.window.setSendDelay(const Duration(seconds: 2));
    await tester.pump();
    expect(heldSends.delay, const Duration(seconds: 2));
  });

  // Task 355: the journal of the owner's actions is kept as the window's
  // layout says, from the start and after a change in Settings.
  testWidgets("the owner's actions are written while the layout says so", (
    tester,
  ) async {
    addTearDown(() => actionLog.enabled = true);
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.withActionLog(false),
    );
    expect(actionLog.enabled, isFalse);
    opened.window.setActionLog(true);
    await tester.pump();
    expect(actionLog.enabled, isTrue);
  });

  testWidgets('Cmd-Q waits for a press still being written, and a disk that '
      'hangs holds it a second, no more', (tester) async {
    addTearDown(() => actionLog.writeTo(null));
    await openWindow(tester, helper);
    final disk = Completer<void>();
    actionLog
      ..writeTo((_) => disk.future)
      ..record('pressed', const {});
    var answered = false;
    // Not [hostAsks], which pumps until the answer.
    unawaited(
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'saqlume/window',
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('beforeQuit'),
            ),
            (_) => answered = true,
          ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(answered, isFalse);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(answered, isTrue);
  });

  // «окно держит отправленный промпт ... около 3 секунд» (the owner's task
  // 258): a quit asked meanwhile takes it back, the question first, before
  // anything can go while it stands; the quit writes its draft.
  testWidgets('Cmd-Q takes back what is held: nothing goes after the '
      'question, and the quit writes the prompt into its draft', (
    tester,
  ) async {
    addTearDown(conversationPromptDrafts.clear);
    addTearDown(heldSends.forget);
    final opened = await openWindow(tester, helper);
    final drafts = opened.consoles.conductor.promptDrafts;
    var went = 0;
    String? back;
    heldSends.hold(
      'row',
      HeldSend(
        kind: HeldKind.prompt,
        text: 'почини',
        go: () => went++,
        back: () {
          back = 'почини';
          conversationPromptDrafts.put('abc', PromptDraft.atEnd('почини'));
        },
      ),
    );

    expect(await hostAsks(tester, 'quitQuestion'), isNull);
    expect(back, 'почини');
    expect(heldSends.holds('row'), isFalse);
    await tester.pump(heldSendDelay);
    expect(went, 0);

    expect(await hostAsks(tester, 'beforeQuit'), isNull);
    expect(drafts.of('abc'), PromptDraft.atEnd('почини'));
  });

  testWidgets('a quit past the question takes back what is held before it '
      'writes the drafts', (tester) async {
    addTearDown(conversationPromptDrafts.clear);
    addTearDown(heldSends.forget);
    final opened = await openWindow(tester, helper);
    final drafts = opened.consoles.conductor.promptDrafts;
    heldSends.hold(
      'row',
      HeldSend(
        kind: HeldKind.prompt,
        text: 'почини',
        go: () {},
        back: () =>
            conversationPromptDrafts.put('abc', PromptDraft.atEnd('почини')),
      ),
    );
    expect(await hostAsks(tester, 'beforeQuit'), isNull);
    expect(drafts.of('abc'), PromptDraft.atEnd('почини'));
  });

  testWidgets("after the data went no action of the owner's is written", (
    tester,
  ) async {
    host
      ..reply('trashLocalData', null)
      ..reply('quit', null);
    final written = actionsHeard();
    final opened = await openWindow(tester, helper);
    actionLog.record('before', const {});

    expect(await opened.controller.trashLocalDataAndQuit(), isTrue);
    await tester.pumpAndSettle();
    actionLog.record('after', const {});
    await tester.pump();

    expect([for (final each in written) each['event']], ['before']);
  });

  testWidgets('a quit after the data went writes no prompt draft', (
    tester,
  ) async {
    host
      ..reply('trashLocalData', null)
      ..reply('quit', null);
    addTearDown(conversationPromptDrafts.clear);
    final opened = await openWindow(tester, helper);
    final drafts = opened.consoles.conductor.promptDrafts;
    conversationPromptDrafts.put('abc', PromptDraft.atEnd('почини'));

    expect(await opened.controller.trashLocalDataAndQuit(), isTrue);
    await tester.pumpAndSettle();
    expect(await hostAsks(tester, 'beforeQuit'), isNull);

    expect(drafts.of('abc'), isNull);
    expect(Directory(drafts.directory).existsSync(), isFalse);
  });

  /// The Trash refused the data after the window let go of it: the folder
  /// is where it was, and the window, staying open, keeps its drafts at the
  /// quit again (review of the design of task 431, round 2, finding 5).
  testWidgets('a quit after the Trash refused the data writes the prompt '
      'drafts again', (tester) async {
    host.fail(
      'trashLocalData',
      PlatformException(code: 'trash_failed', message: 'another volume'),
    );
    addTearDown(conversationPromptDrafts.clear);
    final opened = await openWindow(tester, helper);
    final drafts = opened.consoles.conductor.promptDrafts;

    expect(await opened.controller.trashLocalDataAndQuit(), isFalse);
    await tester.pumpAndSettle();
    conversationPromptDrafts.put('abc', PromptDraft.atEnd('почини'));
    expect(await hostAsks(tester, 'beforeQuit'), isNull);

    expect(host.calls.map((call) => call.method), isNot(contains('quit')));
    expect(drafts.of('abc'), PromptDraft.atEnd('почини'));
  });

  /// `2026-10-22-terminals-without-an-agent-design.md`.
  group('a terminal with no agent', () {
    /// A world whose shells' places go with the case.
    FakeConsoleWorld world() {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      return world;
    }

    /// «Tools → Claude and Codex Versions…»: the owner's word of 2026-11-09
    /// «вполне допустимо запускать прям в терминале». The script's path is
    /// one word for the shell, a space in it or not, and the shell stays.
    testWidgets('the versions of Claude and Codex run at home in a new '
        'terminal in the centre', (tester) async {
      final consoles = world();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );

      await hostSays(tester, 'agentVersions', {
        'script': "/Apps/my saqlume's.app/Contents/Resources/agent-versions.sh",
      });

      final conductor = opened.consoles.conductor;
      final terminal = conductor.shellTerminals.single;
      expect(terminal.startsIn, '/Users/owner');
      expect(inside('window-centre', find.byType(ShellView)), findsOneWidget);
      final pty = consoles.ptys.last;
      pty.say('\x1b]133;A\x07% \x1b]133;B\x07');
      await tester.pumpAndSettle();
      expect(
        pty.written.join(),
        endsWith(
          "'/Apps/my saqlume'\\''s.app/Contents/Resources/"
          "agent-versions.sh' --pause --lang=en && exit\r",
        ),
      );
      await conductor.releaseAll();
    });

    /// The owner's word of 2026-11-09 «давай В»: a line over the Health
    /// tab's blocks while old versions lie unused, which opens the script.
    testWidgets('unused old versions stand in a line over Health, which runs '
        'the script; nothing free, no line', (tester) async {
      var summary = 'claude 2.1.318 312108\ncodex-server 0.166.0 102400\n';
      final versions = AgentVersions(
        script: '/Apps/saqlume.app/Contents/Resources/agent-versions.sh',
        run: (_, _) async => ProcessResult(0, 0, summary, ''),
      );
      await tester.runAsync(versions.refresh);
      final consoles = world();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
        agentVersions: versions,
      );

      final strip = find.byKey(const Key('old-versions-strip'));
      expect(
        inside('window-right', find.textContaining('Claude 2.1.318')),
        findsOneWidget,
      );
      expect(find.textContaining('Codex server 0.166.0'), findsOneWidget);
      await tester.tap(strip);
      await tester.pumpAndSettle();
      final terminal = opened.consoles.conductor.shellTerminals.single;
      expect(terminal.startsIn, '/Users/owner');
      final pty = consoles.ptys.last;
      pty.say('\x1b]133;A\x07% \x1b]133;B\x07');
      await tester.pumpAndSettle();
      expect(
        pty.written.join(),
        endsWith(
          "'/Apps/saqlume.app/Contents/Resources/agent-versions.sh' --pause "
          "--lang=en && exit\r",
        ),
      );

      summary = '';
      await tester.runAsync(versions.refresh);
      await tester.pumpAndSettle();
      expect(strip, findsNothing);
      await opened.consoles.conductor.releaseAll();
      // Its burst of questions after the run, before the case's timers are
      // counted.
      versions.dispose();
    });

    // Task 355: codex in a terminal of the window offers its ways on the
    // same strip, through a view of its own.
    testWidgets("a press on codex's suggestion goes into the journal", (
      tester,
    ) async {
      final pressed = actionsHeard();
      final consoles = world();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', const {});
      await tester.pumpAndSettle();
      final terminal = opened.consoles.conductor.shellTerminals.single;
      for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
        await tester.pump(const Duration(seconds: 1));
      }
      consoles.ptys.last
        ..say('\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07')
        ..say('\x1b[?2004h\r\n› ');
      const thread = '01a164ad-82ff-7c60-b8ab-944bee4e580a';
      helper.publish(
        snapshotJson(
          agents: [
            {
              ...agentSessionJson(
                id: 'codex-row',
                state: 'waiting_input',
                threadId: thread,
                tty: terminal.shell.tty,
                own: true,
              ),
              'summary': {
                'now': 'жду',
                'suggestions': ['/rename it', 'влей'],
                'at': '2026-12-15T11:00:00.000Z',
              },
            },
          ],
        ),
      );
      await tester.pumpAndSettle();
      final typed = consoles.ptys.last.written..clear();
      // One right after a command takes no press till the command's Return:
      // both went under it (the review of task 495, finding 1).
      await tester.tap(find.byKey(const ValueKey('strip-suggestion-0')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const ValueKey('strip-suggestion-1')));
      await tester.pump(const Duration(seconds: 1));
      expect(typed, ['\x1b[200~/rename it\x1b[201~', '\r']);
      expect(
        pressed.where((line) => line['event'] == 'suggestion_pressed'),
        hasLength(1),
      );
      pressed.clear();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('strip-suggestion-1')));
      await tester.pump(const Duration(seconds: 1));
      expect(typed.skip(2), ['\x1b[200~влей\x1b[201~', '\r']);
      final said = pressed.singleWhere(
        (line) => line['event'] == 'suggestion_pressed',
      );
      expect(said, containsPair('agent', 'codex'));
      expect(said, containsPair('session_id', thread));
      expect(said, containsPair('place', 'strip'));
      expect(said, containsPair('text', 'влей'));
      await opened.consoles.conductor.releaseAll();
    });

    testWidgets('a word with no script opens nothing', (tester) async {
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world(),
      );

      await hostSays(tester, 'agentVersions', {});

      expect(opened.consoles.conductor.shellTerminals, isEmpty);
    });

    testWidgets('⌘T over a page opens one at home in the centre, its row '
        'above the agents, and the layout keeps it', (tester) async {
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world(),
      );

      await hostSays(tester, 'newTerminal', {});

      final conductor = opened.consoles.conductor;
      final terminal = conductor.shellTerminals.single;
      expect(terminal.startsIn, '/Users/owner');
      expect(inside('window-centre', find.byType(ShellView)), findsOneWidget);
      expect(terminal.shell.state, isA<BottomLive>());
      expect(
        inside('window-left', find.byKey(ValueKey('terminal-${terminal.id}'))),
        findsOneWidget,
      );
      expect(
        told('setWindowTitle', 'title').last,
        'saqlume · coding agent console — ~',
      );
      final kept = WindowLayout.decode(opened.memory.writes.last)!;
      expect(kept.terminals, [
        (id: terminal.id, folder: '/Users/owner', routine: null),
      ]);
      expect(kept.centreTerminal, terminal.id);
      await conductor.releaseAll();
    });

    testWidgets('one opened over a console starts at home all the same, '
        'and its exit brings the console back', (tester) async {
      final consoles = world()..folders['975e0f1b'] = '/Users/owner/work/kj';
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.showing(
          DashboardSection.overview,
          job: '975e0f1b',
        ),
        snapshot: snapshotJson(),
        world: consoles,
      );
      final conductor = opened.consoles.conductor;
      await ttyIn(tester, conductor.shown!);

      await hostSays(tester, 'newTerminal', {});

      final terminal = conductor.shellTerminals.single;
      expect(terminal.startsIn, '/Users/owner');
      expect(find.byType(ConsoleView), findsNothing);
      expect(find.byType(ShellView), findsOneWidget);

      consoles.ptys.last.leave();
      await tester.pumpAndSettle();

      expect(conductor.shellTerminals, isEmpty);
      expect(find.byType(ShellView), findsNothing);
      expect(inside('window-centre', find.byType(ConsoleView)), findsOneWidget);
      expect(opened.controller.centreJob, '975e0f1b');
      final kept = WindowLayout.decode(opened.memory.writes.last)!;
      expect(kept.terminals, isEmpty);
      expect(kept.centreJob, '975e0f1b');
    });

    /// The owner's word of 2026-10-30, «при переключении на сессию codex
    /// в панели остаётся ToDo прошлой сессии»: codex runs in a terminal.
    testWidgets('a terminal over a console leaves the panel no project of '
        'tasks, and the console back brings it back', (tester) async {
      final consoles = world()..folders['975e0f1b'] = '/Users/owner/work/kj';
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial.showing(
          DashboardSection.overview,
          job: '975e0f1b',
        ),
        snapshot: snapshotJson(),
        world: consoles,
      );
      final conductor = opened.consoles.conductor;
      await ttyIn(tester, conductor.shown!);
      await tester.pump();
      expect(opened.shownProject.project, isNotNull);

      await hostSays(tester, 'newTerminal', {});
      await tester.pump();
      expect(find.byType(ShellView), findsOneWidget);
      expect(opened.shownProject.project, isNull);

      consoles.ptys.last.leave();
      await tester.pumpAndSettle();
      expect(find.byType(ConsoleView), findsOneWidget);
      expect(opened.shownProject.project, isNotNull);
    });

    // «на Консоль переключает только сам пользователь» (the owner's task
    // 74, 2026-12-03), and «почини и то, что в бэклог ушло»: a codex of
    // «New Session», whose conversation only its window's row names, keeps
    // History's tab and its prompt the keys while the helper has lost that
    // row for a while.
    testWidgets("a codex of «New Session» keeps History's tab while the "
        "helper has lost its window's row for a while", (tester) async {
      const thread = '01a164ad-82ff-7c60-b8ab-944bee4e5801';
      final consoles = world();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', {});
      final terminal = opened.consoles.conductor.shellTerminals.last;
      for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
        await tester.pump(const Duration(seconds: 1));
      }
      // As «New Session» opens it: for codex, no conversation to resume.
      terminal.forCodex = true;
      void rows({required bool window}) => helper.publish(
        snapshotJson(
          agents: [
            if (window)
              agentSessionJson(
                id: 'process-codex-502-61-1',
                vendor: 'codex',
                tty: terminal.shell.tty,
                threadId: thread,
              ),
          ],
        ),
      );
      String? key() =>
          centreTabsKey(opened.controller, opened.consoles.conductor);
      final tab = find.byKey(const ValueKey('file-tab-history'));
      final over = find.byKey(const ValueKey('history-over'));
      bool prompted() =>
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('conversation-prompt-field')),
              )
              .focusNode
              ?.hasPrimaryFocus ??
          false;

      rows(window: true);
      await tester.pump(const Duration(seconds: 1));
      expect(key(), 'thread:$thread');
      await tester.tap(tab);
      await tester.pump(const Duration(seconds: 1));
      expect(over, findsOneWidget);
      expect(prompted(), isTrue);

      rows(window: false);
      await tester.pump(const Duration(seconds: 1));
      expect(key(), 'thread:$thread', reason: 'its tabs stay where they are');
      expect(tab, findsOneWidget);
      expect(over, findsOneWidget);
      expect(prompted(), isTrue, reason: 'no key goes to codex');

      rows(window: true);
      await tester.pump(const Duration(seconds: 1));
      expect(over, findsOneWidget);
      expect(prompted(), isTrue);
      await opened.consoles.conductor.releaseAll();
    });

    /// The owner's word of 2026-10-30, «про codex не понял. почему там
    /// "Сессия не открыта"?»: codex in a terminal is a session too.
    testWidgets("a codex in the terminal shown gives the panel its folder's "
        'tasks, and a task sent goes into its composer', (tester) async {
      final consoles = world();
      final window = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', {});
      final opened = consoles.ptys.last;
      await tester.pump();
      expect(
        window.shownProject.project,
        isNull,
        reason: 'a shell is no session',
      );

      final terminal = find
          .byType(ShellView)
          .evaluate()
          .map((element) => (element.widget as ShellView).terminal)
          .single;
      terminal.forCodex = true;
      opened.say('\x1b[?2004h\r\n› ');
      helper.publish(snapshotJson());
      await tester.pump();
      await tester.pump();
      expect(window.shownProject.project, projectOf(terminal.folder));
      expect(window.shownProject.folder, terminal.folder);
      expect(window.shownProject.job, isNull, reason: 'codex has no job');
      expect(window.shownProject.send, isNotNull);

      opened.written.clear();
      expect(window.shownProject.send!('A task: a\n\nwhy', send: true), isTrue);
      await tester.pump(const Duration(milliseconds: 100));
      expect(opened.written, ['\x1b[200~A task: a\n\nwhy\x1b[201~']);
      await tester.pump(const Duration(milliseconds: 500));
      expect(opened.written.last, '\r');

      // A Command-click only puts it into the composer: no Return after.
      opened.written.clear();
      expect(window.shownProject.send!('c\n', send: false), isTrue);
      await tester.pump(const Duration(milliseconds: 600));
      expect(opened.written, ['\x1b[200~c\n\x1b[201~']);

      // Codex gone from the screen: a key would land in whatever is there.
      opened.say('\x1b[2J\x1b[H% ');
      await tester.pump();
      opened.written.clear();
      expect(
        window.shownProject.send!('b', send: true),
        isFalse,
        reason: 'the row wears no sign',
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(opened.written, isEmpty, reason: 'no composer, no keys');
      await window.consoles.conductor.releaseAll();
    });

    /// The owner's word of 2026-10-30, «заметил, что там и нижнего
    /// терминала нет. надо!»: codex has what Claude Code has.
    testWidgets("a codex in the terminal shown has the project's terminal "
        'and its tasks, and a shell alone has neither', (tester) async {
      final consoles = world();
      final window = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', {});
      final opened = consoles.ptys.last;
      await tester.pump();
      expect(find.byKey(const Key('bottom-strip')), findsNothing);
      expect(
        told('setTerminalMenuAvailable', 'available'),
        isNot(contains(true)),
      );

      final terminal = find
          .byType(ShellView)
          .evaluate()
          .map((element) => (element.widget as ShellView).terminal)
          .single;
      terminal.forCodex = true;
      opened.say('\x1b[?2004h\r\n› ');
      helper.publish(snapshotJson());
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('bottom-strip')), findsOneWidget);
      expect(find.byKey(const Key('shell-terminal')), findsOneWidget);
      expect(told('setTerminalMenuAvailable', 'available').last, isTrue);

      final conductor = window.consoles.conductor;
      final shells = consoles.ptys.length;
      await hostSays(tester, 'toggleBottomTerminal', {});
      await tester.pump();
      expect(consoles.ptys, hasLength(shells + 1), reason: 'its own shell');
      expect(find.byKey(const Key('bottom-terminal')), findsOneWidget);
      expect(
        conductor.existingTerminalBottomOf(terminal),
        isNotNull,
        reason: "the terminal's, not a console's",
      );

      terminal.forCodex = false;
      helper.publish(snapshotJson());
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('bottom-strip')), findsNothing);
      expect(find.byKey(const Key('shell-terminal')), findsOneWidget);
      expect(told('setTerminalMenuAvailable', 'available').last, isFalse);
      expect(consoles.ptys[shells].signals, [
        ConsoleSignal.hangUp,
      ], reason: 'a shell at its prompt goes with codex');
      expect(conductor.existingTerminalBottomOf(terminal), isNull);
      consoles.ptys[shells].leave();
      await tester.pump();
      await conductor.releaseAll();
    });

    /// The owner's word of 2026-10-30, «делай первый»: no shell lives on
    /// unseen.
    testWidgets('codex gone from a terminal whose bottom shell runs a '
        'command leaves it shown without the tasks until it ends', (
      tester,
    ) async {
      final consoles = world();
      final window = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', {});
      final opened = consoles.ptys.last;
      await tester.pump();
      final terminal = find
          .byType(ShellView)
          .evaluate()
          .map((element) => (element.widget as ShellView).terminal)
          .single;
      terminal.forCodex = true;
      opened.say('\x1b[?2004h\r\n› ');
      helper.publish(snapshotJson());
      await tester.pump();
      await tester.pump();
      await hostSays(tester, 'toggleBottomTerminal', {});
      await tester.pump();
      final conductor = window.consoles.conductor;
      final bottom = consoles.ptys.last;
      consoles.children[bottom.pid] = ['npm'];

      terminal.forCodex = false;
      helper.publish(snapshotJson());
      await tester.pump();
      await tester.pump();
      expect(bottom.signals, isEmpty);
      expect(conductor.bottomOutlivesCodex(terminal), isTrue);
      expect(find.byKey(const Key('bottom-terminal')), findsOneWidget);
      expect(told('setTerminalMenuAvailable', 'available').last, isTrue);

      consoles.children[bottom.pid] = [];
      unawaited(conductor.existingTerminalBottomOf(terminal)!.readBusy());
      await tester.pump();
      await tester.pump();
      expect(bottom.signals, [ConsoleSignal.hangUp]);
      bottom.leave();
      await tester.pump();
      expect(find.byKey(const Key('bottom-strip')), findsNothing);
      expect(find.byKey(const Key('bottom-terminal')), findsNothing);
      expect(find.byKey(const Key('shell-terminal')), findsOneWidget);
      expect(told('setTerminalMenuAvailable', 'available').last, isFalse);
      await conductor.releaseAll();
    });

    /// The owner's word of 2026-10-22: «после перезапуска окна
    /// не запускать терминалы, пусть они висят в выгруженном состоянии
    /// до тех пор, пока пользователь не зайдёт в них».
    /// The owner's word of 2026-10-22, 15:14: «после перезапуска
    /// открывается сразу в нём же, но значок остаётся спящим».
    testWidgets('the ones remembered stand again asleep but the one the '
        'centre shows, which starts under its kept screen', (tester) async {
      final consoles = world();
      File('${consoles.shellRoot}/terminals/t0000000b/screen.ans')
        ..createSync(recursive: true)
        ..writeAsStringSync('% make kept\r\n');
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial
            .withTerminals(const [
              (id: 't0000000a', folder: '/Users/owner', routine: null),
              (id: 't0000000b', folder: '/Users/owner/work/kj', routine: null),
            ])
            .showing(DashboardSection.alerts, terminal: 't0000000b'),
        snapshot: snapshotJson(),
        world: consoles,
      );
      final conductor = opened.consoles.conductor;

      expect(
        [for (final terminal in conductor.shellTerminals) terminal.id],
        ['t0000000a', 't0000000b'],
      );
      expect(opened.controller.centreTerminal, 't0000000b');
      expect(find.byType(ShellView), findsOneWidget);
      expect(consoles.spawns, hasLength(1), reason: 'the one shown is in');
      expect(find.text('~/work/kj'), findsOneWidget);
      AgentSign signOf(String id) =>
          tester.widget<AgentMark>(find.byKey(Key('shell-$id'))).sign;
      // Asleep, it looks as one awake at its prompt: the owner's word of
      // 2026-10-23, «приглушённость убери. спящий значок тоже не нужен».
      expect(signOf('t0000000a'), AgentSign.shell);
      expect(signOf('t0000000b'), AgentSign.shell);
      Color? colourOf(String id) =>
          tester.widget<AgentMark>(find.byKey(Key('shell-$id'))).color;
      final theme = Theme.of(
        tester.element(find.byKey(Key('shell-t0000000a'))),
      );
      final awake = colourOf('t0000000b');
      expect(colourOf('t0000000a'), awake);
      expect(awake, isNot(hereName(theme)), reason: 'not on the blue');
      final screen = conductor.shellTerminals.last.shell.terminal.buffer;
      expect(screen.lines[0].getText().trimRight(), '% make kept');

      // A press on its row is coming in.
      await tester.tap(find.byKey(const ValueKey('terminal-t0000000a')));
      await tester.pump();
      await tester.pump();
      expect(opened.controller.centreTerminal, 't0000000a');
      expect(consoles.spawns, hasLength(2));
      expect(signOf('t0000000a'), AgentSign.shell);
      expect(colourOf('t0000000a'), awake, reason: 'in the centre or not');
      expect(colourOf('t0000000b'), awake);

      await hostSays(tester, 'openSection', {'section': 'alerts'});
      expect(find.byType(ShellView), findsNothing);
      expect(find.byKey(DashboardSection.alerts.key), findsOneWidget);
      expect(
        WindowLayout.decode(opened.memory.writes.last)!.centreTerminal,
        isNull,
      );
      await conductor.releaseAll();
    });

    /// The restart of 2026-10-22 at 11:20 brought none back: the console in
    /// the centre opened first and wrote the layout down with no terminals
    /// before they were read.
    testWidgets('they stand again under a console the centre shows', (
      tester,
    ) async {
      final consoles = world()..folders['975e0f1b'] = '/Users/owner/work/kj';
      final opened = await openWindow(
        tester,
        helper,
        layout: WindowLayout.initial
            .withTerminals(const [
              (id: 't0000000a', folder: '/Users/owner', routine: null),
              (id: 't0000000b', folder: '/Users/owner/work/kj', routine: null),
            ])
            .showing(DashboardSection.overview, job: '975e0f1b'),
        snapshot: snapshotJson(),
        world: consoles,
      );
      final conductor = opened.consoles.conductor;

      expect(
        [for (final terminal in conductor.shellTerminals) terminal.id],
        ['t0000000a', 't0000000b'],
      );
      expect(opened.controller.centreJob, '975e0f1b');
      expect(
        WindowLayout.decode(opened.memory.writes.last)!.terminals,
        hasLength(2),
      );
    });

    /// The owner's word of 2026-10-22: «можем добавить историю репозитория
    /// в зависимости от того, в какой папке сейчас находимся?»
    testWidgets('Command-Up at its prompt opens the history of the folder '
        'its shell stands in now', (tester) async {
      final consoles = world();
      HistoryBook(root: consoles.shellRoot)
        ..record('/Users/owner/work/panel', 'git status')
        ..record('/Users/owner/work/panel', 'git log');
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', {});
      final shell = consoles.ptys.last;
      consoles.shellFolders[shell.pid] = '/Users/owner/work/panel';
      await tester.pump(const Duration(seconds: 2));
      shell.say('\x1b]133;A\x07% \x1b]133;B\x07git');
      await tester.pump();
      await tester.pump();

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp, platform: 'macos');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(HistoryList), findsOneWidget);
      expect(find.byKey(const ValueKey('history:git log')), findsOneWidget);
      shell.written.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
      await tester.pump();
      await tester.pump();

      expect(shell.written, ['\x05\x15git log']);
      expect(find.byType(HistoryList), findsNothing);
      await opened.consoles.conductor.releaseAll();
    });

    /// With no console in the window the host would quit without a word:
    /// it is told how many terminals there are.
    testWidgets('the host is told how many there are', (tester) async {
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world(),
      );
      await hostSays(tester, 'newTerminal', {});
      await hostSays(tester, 'newTerminal', {});
      final conductor = opened.consoles.conductor;
      conductor.closeTerminal(conductor.shellTerminals.first.id);
      await tester.pump();
      conductor.closeTerminal(conductor.shellTerminals.first.id);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      expect(
        host.calls
            .where((call) => call.method == 'consoleTerminals')
            .map((call) => call.arguments),
        [
          {'ttys': <String>[], 'shown': null, 'terminals': 1},
          {'ttys': <String>[], 'shown': null, 'terminals': 2},
          {'ttys': <String>[], 'shown': null, 'terminals': 1},
          {'ttys': <String>[], 'shown': null},
        ],
      );
      await conductor.releaseAll();
    });

    testWidgets('Cmd-Q names one whose shell runs a command', (tester) async {
      final consoles = world();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', {});
      expect(await hostAsks(tester, 'quitQuestion'), isNull);

      consoles.children[consoles.ptys.last.pid] = ['flutter'];
      expect(await hostAsks(tester, 'quitQuestion'), {
        'title': words.quitBusyTitle,
        'message': words.quitBusyOne('~ — flutter'),
        'cancel': words.quitBusyCancel,
        'quit': words.quitBusyQuit,
      });
      await opened.consoles.conductor.releaseAll();
    });

    /// The owner's word of 2026-10-23, over «~/development/my 4 — node»: «но
    /// у меня нет в панели ни той, ни другой». A terminal codex runs in
    /// stands as codex's row, and codex runs as `node`.
    testWidgets('Cmd-Q names one codex runs in by its row, and codex', (
      tester,
    ) async {
      final consoles = world();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', {});
      expect(await hostAsks(tester, 'quitQuestion'), isNull);
      final tty = opened.consoles.conductor.shellTerminals.last.shell.tty!;
      consoles.children[consoles.ptys.last.pid] = ['node'];
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'process-codex-502-61-1',
              name: 'myфф',
              vendor: 'codex',
              tty: tty,
            ),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(await hostAsks(tester, 'quitQuestion'), {
        'title': words.quitBusyTitle,
        'message': words.quitBusyOne('myфф — codex'),
        'cancel': words.quitBusyCancel,
        'quit': words.quitBusyQuit,
      });
      await opened.consoles.conductor.releaseAll();
    });

    /// The owner's word of 2026-10-23: «эти команды не идут. они в ждущем
    /// режиме. их можно безопасно закрыть и позже восстановить». A
    /// conversation of codex's server outlives its window, as a job of
    /// Claude's daemon outlives its console.
    testWidgets('Cmd-Q asks nothing of a codex window whose conversation '
        'codex\'s server keeps', (tester) async {
      final consoles = world();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: consoles,
      );
      await hostSays(tester, 'newTerminal', {});
      final terminal = opened.consoles.conductor.shellTerminals.last;
      for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
        await tester.pump(const Duration(seconds: 1));
      }
      final tty = terminal.shell.tty!;
      consoles.children[consoles.ptys.last.pid] = ['node'];
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'process-codex-502-61-1',
              name: 'myфф',
              vendor: 'codex',
              tty: tty,
              threadId: '01a164ad-82ff-7c60-b8ab-944bee4e580a',
            ),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(await hostAsks(tester, 'quitQuestion'), isNull);
      await opened.consoles.conductor.releaseAll();
    });

    /// `docs/records/2026-10-23-codex-draft-kept-at-quit-report.md`.
    group("codex's draft over a quit", () {
      const thread = '01a164ad-82ff-7c60-b8ab-944bee4e580a';
      const draft = 'first line\n\n  second, after a blank one';

      /// A codex window of [thread] in a terminal of the window, its
      /// composer holding [composer], its `codex` the stubs' own when
      /// [wrapped], its row in [state]. Ctrl-G runs Saqlume's editor on what
      /// codex holds, as codex does. [above]: the lines codex draws over the
      /// composer, a list of its.
      Future<({WindowCase opened, ShellTerminal terminal, FakeConsolePty pty})>
      codexWindow(
        WidgetTester tester, {
        required FakeConsoleWorld consoles,
        String composer = draft,
        bool wrapped = true,
        String state = 'working',
        List<String> above = const [],
      }) async {
        final opened = await openWindow(
          tester,
          helper,
          snapshot: snapshotJson(),
          world: consoles,
        );
        await hostSays(tester, 'newTerminal', {});
        final terminal = opened.consoles.conductor.shellTerminals.last;
        for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        final pty = consoles.ptys.last;
        if (wrapped) {
          File('${terminal.directory}/$codexDraftWrapped')
              .writeAsStringSync('');
        }
        pty
          ..onWrite = (text) {
            if (text == codexEditorKey) {
              codexEditor(consoles, terminal, composer);
            }
          }
          ..say(
            '\x1b[2J\x1b[H${[...above, if (above.isNotEmpty) '', ''].join('\r\n')}'
            '\x1b[1m›\x1b[0m ${composer.replaceAll('\n', '\r\n  ')}'
            '\r\n\r\n  gpt-6 high · ~\r\n',
          );
        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: 'process-codex-502-61-1',
                name: 'myфф',
                vendor: 'codex',
                state: state,
                tty: terminal.shell.tty,
                threadId: thread,
              ),
            ],
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        return (opened: opened, terminal: terminal, pty: pty);
      }

      testWidgets('Cmd-Q takes the draft and asks nothing; it is kept once '
          'the quit goes on', (tester) async {
        final consoles = world();
        final it = await codexWindow(tester, consoles: consoles);
        final drafts = it.opened.consoles.conductor.codexDrafts;

        expect(await hostAsks(tester, 'quitQuestion'), isNull);
        expect(it.pty.written, contains(codexEditorKey));
        expect(drafts.of(thread), isNull, reason: 'the quit may be cancelled');

        await hostAsks(tester, 'beforeQuit');
        expect(drafts.of(thread), draft);
      });

      // The plaque waits while the owner works in the window: what he types
      // into codex meanwhile is taken anew at «Выйти», not lost.
      testWidgets('«Выйти» on the plaque takes the drafts anew: what was '
          'typed under it is kept', (tester) async {
        final consoles = world();
        final it = await codexWindow(tester, consoles: consoles);
        final drafts = it.opened.consoles.conductor.codexDrafts;
        // Codex's own window asks nothing: a command in another one does.
        await hostSays(tester, 'newTerminal', {});
        final other = it.opened.consoles.conductor.shellTerminals.last;
        for (var turn = 0; turn < 10 && other.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        consoles.children[consoles.ptys.last.pid] = ['flutter'];
        expect(await hostAsks(tester, 'quitQuestion'), isNotNull);

        const later = 'typed under the plaque';
        it.pty.onWrite = (text) {
          if (text == codexEditorKey) {
            codexEditor(consoles, it.terminal, later);
          }
        };
        const codec = StandardMethodCodec();
        Object? answer;
        unawaited(
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                'saqlume/window',
                codec.encodeMethodCall(const MethodCall('quitAsk')),
                (data) {
                  answer = data == null ? null : codec.decodeEnvelope(data);
                },
              ),
        );
        await tester.pump();
        // Armed a moment after it shows.
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.byKey(const Key('quit-plaque-quit')));
        for (var turn = 0; turn < 30 && answer == null; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(answer, isTrue);

        await hostAsks(tester, 'beforeQuit');
        expect(drafts.of(thread), later);
      });

      /// The question of an earlier Cmd-Q still waits when saqlume is
      /// removed: it is answered «Quit», or that quit would hold up the
      /// removal's own (task 640).
      testWidgets('the removal answers the plaque of a quit that waits, and '
          'the draft is kept', (tester) async {
        host.reply('quit', null);
        final consoles = world();
        final it = await codexWindow(tester, consoles: consoles);
        final drafts = it.opened.consoles.conductor.codexDrafts;
        await hostSays(tester, 'newTerminal', {});
        final other = it.opened.consoles.conductor.shellTerminals.last;
        for (var turn = 0; turn < 10 && other.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        consoles.children[consoles.ptys.last.pid] = ['flutter'];
        expect(await hostAsks(tester, 'quitQuestion'), isNotNull);
        const codec = StandardMethodCodec();
        Object? answer;
        unawaited(
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                'saqlume/window',
                codec.encodeMethodCall(const MethodCall('quitAsk')),
                (data) {
                  answer = data == null ? null : codec.decodeEnvelope(data);
                },
              ),
        );
        await tester.pump();
        expect(find.byKey(const Key('quit-plaque')), findsOneWidget);

        await it.opened.controller.quitAfterRemoval();
        for (var turn = 0; turn < 30 && answer == null; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(answer, isTrue);
        expect(find.byKey(const Key('quit-plaque')), findsNothing);
        expect(host.calls.last.method, 'quit');
        expect(host.calls.last.arguments, {'asked': true});

        await hostAsks(tester, 'beforeQuit');
        expect(drafts.of(thread), draft);
      });

      testWidgets('a codex that does not hand its draft over at «Выйти» '
          'keeps the one taken at the question', (tester) async {
        final consoles = world();
        final it = await codexWindow(tester, consoles: consoles);
        final drafts = it.opened.consoles.conductor.codexDrafts;
        // Codex's own window asks nothing: a command in another one does.
        await hostSays(tester, 'newTerminal', {});
        final other = it.opened.consoles.conductor.shellTerminals.last;
        for (var turn = 0; turn < 10 && other.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        consoles.children[consoles.ptys.last.pid] = ['flutter'];
        expect(await hostAsks(tester, 'quitQuestion'), isNotNull);

        // A list over the composer now: codex lets Ctrl-G pass.
        it.pty.onWrite = (_) {};
        const codec = StandardMethodCodec();
        Object? answer;
        unawaited(
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                'saqlume/window',
                codec.encodeMethodCall(const MethodCall('quitAsk')),
                (data) {
                  answer = data == null ? null : codec.decodeEnvelope(data);
                },
              ),
        );
        await tester.pump();
        // Armed a moment after it shows.
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.byKey(const Key('quit-plaque-quit')));
        for (var turn = 0; turn < 30 && answer == null; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(answer, isTrue);

        await hostAsks(tester, 'beforeQuit');
        expect(drafts.of(thread), draft);
      });

      testWidgets('an empty composer forgets the draft kept before', (
        tester,
      ) async {
        final consoles = world();
        final it = await codexWindow(tester, consoles: consoles, composer: '');
        final drafts = it.opened.consoles.conductor.codexDrafts
          ..keep(thread, 'old');

        expect(await hostAsks(tester, 'quitQuestion'), isNull);
        await hostAsks(tester, 'beforeQuit');

        expect(drafts.of(thread), isNull);
      });

      testWidgets('a draft codex does not hand over is named in the '
          'question', (tester) async {
        final consoles = world();
        final it = await codexWindow(
          tester,
          consoles: consoles,
          wrapped: false,
        );

        final question = await hostAsks(tester, 'quitQuestion');

        expect(it.pty.written, isNot(contains(codexEditorKey)));
        expect((question! as Map)['message'], words.quitUnsent('myфф'));
        // The removal's window is told the same: its quit asks nothing.
        expect(await it.opened.controller.unsentTexts!(), ['myфф']);
        await it.opened.consoles.conductor.releaseAll();
      });

      const mentions = [
        '  Mentions',
        '› Sites           Build and deploy websites            Plugin',
        '  enter/tab insert · esc close · ↑/↓ select · ←/→ filter',
      ];

      // The owner's word of 2026-10-28: what Esc does in a codex of another
      // version no screen promises, «если есть сомнения, лучше не делать».
      for (final state in ['waitingInput', 'working']) {
        testWidgets('a list over the composer of a window $state gets no '
            'Esc: the draft Ctrl-G cannot take is named in the question', (
          tester,
        ) async {
          final consoles = world();
          final it = await codexWindow(
            tester,
            consoles: consoles,
            composer: 'hello @sc',
            state: state,
            above: mentions,
          );
          // Codex passes Ctrl-G by while a list is open.
          it.pty.onWrite = (_) {};

          final question = await hostAsks(tester, 'quitQuestion');

          expect(it.pty.written, isNot(contains('\x1b')));
          expect(it.pty.written, contains(codexEditorKey));
          expect(
            (question! as Map)['message'],
            contains(words.quitUnsent('myфф')),
          );
          await it.opened.consoles.conductor.releaseAll();
        });
      }

      testWidgets('a draft a list hides is named in the question: the '
          'composer showed it last', (tester) async {
        final consoles = world();
        final it = await codexWindow(
          tester,
          consoles: consoles,
          state: 'waitingPermission',
        );
        it.pty.say(
          '\x1b[2J\x1b[H  Would you like to run the following command?\r\n'
          '\r\n› 1. Yes, proceed (y)\r\n'
          '  2. No, and tell Codex what to do differently (esc)\r\n'
          '\r\n  Press enter to confirm or esc to cancel\r\n',
        );
        await tester.pump(const Duration(seconds: 1));

        final question = await hostAsks(tester, 'quitQuestion');

        expect(it.pty.written, isNot(contains(codexEditorKey)));
        expect(it.pty.written, isNot(contains('\x1b')), reason: 'Esc refuses');
        expect(
          (question! as Map)['message'],
          contains(words.quitUnsent('myфф')),
        );
        await it.opened.consoles.conductor.releaseAll();
      });

      const picker =
          '\x1b[2J\x1b[H  Select Model and Effort\r\n'
          '\r\n› 1. GPT-5.5 (current)  Legacy coding model.\r\n'
          '\r\n  enter select · esc back\r\n';

      testWidgets('a picker that hides the composer gets no Esc either: '
          'what Esc does there no screen promises', (tester) async {
        final consoles = world();
        final it = await codexWindow(tester, consoles: consoles);
        it.pty.say(picker);
        await tester.pump(const Duration(seconds: 1));

        final question = await hostAsks(tester, 'quitQuestion');

        expect(it.pty.written, isNot(contains('\x1b')));
        expect(it.pty.written, isNot(contains(codexEditorKey)));
        expect(
          (question! as Map)['message'],
          contains(words.quitUnsent('myфф')),
        );
        await it.opened.consoles.conductor.releaseAll();
      });

      testWidgets('a conversation resumed from its row gets its kept draft '
          'back as soon as codex shows its composer, its row at work or not', (
        tester,
      ) async {
        final consoles = world();
        helper.reply('set_session_own', {});
        final opened = await openWindow(
          tester,
          helper,
          snapshot: snapshotJson(),
          world: consoles,
        );
        final drafts = opened.consoles.conductor.codexDrafts
          ..keep(thread, draft);
        final side = tester.widget<CompactPanel>(
          find.byType(CompactPanel).first,
        );
        side.host.resumeThread('~', thread);
        await tester.pumpAndSettle();
        final terminal = opened.consoles.conductor.shellTerminals.single;
        for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        final pty = consoles.ptys.last;
        File('${terminal.directory}/$codexDraftWrapped').writeAsStringSync('');
        String? given;
        pty.onWrite = (text) {
          if (text == codexEditorKey) {
            given = codexEditor(consoles, terminal, '');
          }
        };
        // A codex just resumed loads the processor: its row reads at work.
        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: 'process-codex-502-61-1',
                vendor: 'codex',
                cwd: '~',
                tty: terminal.shell.tty,
                threadId: thread,
                state: 'activeInferred',
              ),
            ],
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(given, isNull, reason: 'codex shows no composer yet');

        pty.say(
          '\x1b[2J\x1b[H\x1b[1m›\x1b[0m \x1b[2mAsk Codex\x1b[0m\r\n\r\n'
          '  gpt-6 high\r\n',
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        expect(given, draft);
        expect(drafts.of(thread), isNull);
        expect(
          codexEditorKey.allMatches(pty.written.join()),
          hasLength(1),
          reason: 'given once',
        );
        await opened.consoles.conductor.releaseAll();
      });

      // The review of task 642, finding 11.
      testWidgets('the words for a session an error stopped wait for its '
          'kept draft, and give way to it', (tester) async {
        final consoles = world();
        final opened = await openWindow(
          tester,
          helper,
          snapshot: snapshotJson(),
          world: consoles,
        );
        opened.consoles.conductor.codexDrafts.keep(thread, draft);
        await hostSays(tester, 'newTerminal', {});
        final terminal = opened.consoles.conductor.shellTerminals.last;
        for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        final pty = consoles.ptys.last;
        File('${terminal.directory}/$codexDraftWrapped').writeAsStringSync('');
        var asked = 0;
        // Codex lets the first Ctrl-G pass, and draws the draft a moment
        // after its editor ended.
        pty
          ..onWrite = (text) {
            if (text != codexEditorKey || ++asked < 5) return;
            codexEditor(consoles, terminal, '');
            Timer(
              const Duration(milliseconds: 300),
              () => pty.say('\x1b[2J\x1b[H\x1b[1m›\x1b[0m first line\r\n'),
            );
          }
          ..say('\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07')
          ..say(
            '\x1b[2J\x1b[H\x1b[1m›\x1b[0m \x1b[2mAsk Codex\x1b[0m\r\n\r\n'
            '  gpt-6 high\r\n',
          );
        helper.publish(
          snapshotJson(
            agents: [
              {
                ...agentSessionJson(
                  id: 'process-codex-502-61-1',
                  vendor: 'codex',
                  cwd: '~',
                  tty: terminal.shell.tty,
                  threadId: thread,
                  state: 'waitingInput',
                ),
                'resuming': {'episode': 'e1', 'why': 'connection'},
              },
            ],
          ),
        );
        await tester.pump();
        bool? went;
        unawaited(
          opened.controller.routineCalls!
              .goOn(
                const SessionGoOnOrder(
                  holder: 'codex $thread',
                  episode: 'e1',
                  text: 'Saqlume: on',
                ),
              )
              .then((said) => went = said),
        );
        for (var turn = 0; turn < 40 && went == null; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(asked, greaterThanOrEqualTo(5));
        expect(went, isFalse);
        expect(pty.written.join(), isNot(contains('Saqlume: on')));
        await opened.consoles.conductor.releaseAll();
      });

      testWidgets('a conversation resumed by hand in a terminal of the '
          'window gets its kept draft back too', (tester) async {
        final consoles = world();
        final opened = await openWindow(
          tester,
          helper,
          snapshot: snapshotJson(),
          world: consoles,
        );
        final drafts = opened.consoles.conductor.codexDrafts
          ..keep(thread, draft);
        await hostSays(tester, 'newTerminal', {});
        final terminal = opened.consoles.conductor.shellTerminals.last;
        for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        final pty = consoles.ptys.last;
        File('${terminal.directory}/$codexDraftWrapped').writeAsStringSync('');
        String? given;
        pty
          ..onWrite = (text) {
            if (text == codexEditorKey) {
              given = codexEditor(consoles, terminal, '');
            }
          }
          // `codex resume` the owner typed.
          ..say(
            '\x1b[2J\x1b[H\x1b[1m›\x1b[0m \x1b[2mAsk Codex\x1b[0m\r\n\r\n'
            '  gpt-6 high\r\n',
          );
        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: 'process-codex-502-61-1',
                vendor: 'codex',
                cwd: '~',
                tty: terminal.shell.tty,
                threadId: thread,
                state: 'waitingInput',
              ),
            ],
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        expect(given, draft);
        expect(drafts.of(thread), isNull);
        await opened.consoles.conductor.releaseAll();
      });

      // The second review of task 408, finding 1: the Conversation of a
      // codex window naming no thread yet goes by the thread its terminal
      // resumes, as the window tells it.
      testWidgets('a conversation resumed from its row is told by its '
          "terminal's tty for History's prompt", (tester) async {
        final consoles = world();
        helper.reply('set_session_own', {});
        final opened = await openWindow(
          tester,
          helper,
          snapshot: snapshotJson(),
          world: consoles,
        );
        addTearDown(() => codexResumedOnTty = const {});
        final side = tester.widget<CompactPanel>(
          find.byType(CompactPanel).first,
        );
        side.host.resumeThread('~', thread);
        await tester.pumpAndSettle();
        final terminal = opened.consoles.conductor.shellTerminals.single;
        for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: 'process-codex-502-61-1',
                vendor: 'codex',
                cwd: '~',
                tty: terminal.shell.tty,
              ),
            ],
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(codexResumedOnTty, {terminal.shell.tty!: thread});

        // Named, it goes by its own conversation, and after `/new` by its
        // row till the next is named, not by the one it resumed (the third
        // review of task 408).
        helper.publish(
          snapshotJson(
            capturedAt: '2026-08-24T09:00:05.000Z',
            agents: [
              agentSessionJson(
                id: 'process-codex-502-61-1',
                vendor: 'codex',
                cwd: '~',
                tty: terminal.shell.tty,
                threadId: thread,
              ),
            ],
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(codexResumedOnTty, isEmpty);
        await opened.consoles.conductor.releaseAll();
      });

      testWidgets('a draft codex never takes is typed for every tenth of a '
          'second for ten seconds, then taken back and kept for the next '
          'resume', (tester) async {
        final consoles = world();
        helper.reply('set_session_own', {});
        final opened = await openWindow(
          tester,
          helper,
          snapshot: snapshotJson(),
          world: consoles,
        );
        final drafts = opened.consoles.conductor.codexDrafts
          ..keep(thread, draft);
        final side = tester.widget<CompactPanel>(
          find.byType(CompactPanel).first,
        );
        side.host.resumeThread('~', thread);
        await tester.pumpAndSettle();
        final terminal = opened.consoles.conductor.shellTerminals.single;
        for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        final pty = consoles.ptys.last;
        File('${terminal.directory}/$codexDraftWrapped').writeAsStringSync('');
        pty.say(
          '\x1b[2J\x1b[H\x1b[1m›\x1b[0m \x1b[2mAsk Codex\x1b[0m\r\n\r\n'
          '  gpt-6 high\r\n',
        );
        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: 'process-codex-502-61-1',
                vendor: 'codex',
                cwd: '~',
                tty: terminal.shell.tty,
                threadId: thread,
                state: 'waitingInput',
              ),
            ],
          ),
        );
        for (var turn = 0; turn < 15; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }

        expect(codexEditorKey.allMatches(pty.written.join()), hasLength(100));
        expect(codexDraftGiven(terminal.directory), isTrue);
        expect(drafts.of(thread), draft);
        await opened.consoles.conductor.releaseAll();
      });
    });
  });

  /// Review focus 1 of the step 3 plan, as it stands with the picker: ⌘N
  /// over a launch asks a folder and leaves the launch alone. Another
  /// launch takes the centre, and the first lives on out of sight to its
  /// job (task 278): it was let go before.
  testWidgets('⌘N over a launch leaves it, and another launch leaves it '
      'alive out of sight', (tester) async {
    final world = FakeConsoleWorld();
    var folder = '/Users/owner/work/panel';
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: ({required hidden, startingAt}) async {
        pickedAt.add(startingAt);
        return folder;
      },
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    final launch = world.ptys.single;

    folder = '/Users/owner/work/kokjai';
    await hostSays(tester, 'newSession', {});
    await tester.tap(find.text(words.newSessionCancel));
    await tester.pumpAndSettle();
    expect(inside('window-centre', find.byType(ConsoleView)), findsOneWidget);
    expect(launch.signals, isEmpty);

    await hostSays(tester, 'newSession', {});
    await start(tester);

    expect(world.spawns.last.workingDirectory, '/Users/owner/work/kokjai');
    expect(opened.consoles.conductor.consoles, hasLength(2));
    await tester.pump(const Duration(seconds: 3));
    expect(launch.signals, isEmpty);
    expect(launch.written, isEmpty);
    await opened.consoles.conductor.releaseAll();
  });

  /// Review focus 5 of the step 3 plan: ⌘N over the console of a job asks a
  /// folder, and the picker cancelled leaves the console where it was, its
  /// viewer sent nothing.
  testWidgets('⌘N over a job\'s console leaves its viewer alone', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.showing(
        DashboardSection.overview,
        job: '975e0f1b',
      ),
      snapshot: snapshotJson(),
      chooseFolder: picks(null),
    );
    final viewer = opened.consoles.world.ptys.single;

    await hostSays(tester, 'newSession', {});
    await tester.pump(const Duration(seconds: 3));

    expect(pickedAt, ['/Users/owner']);
    expect(inside('window-centre', find.byType(ConsoleView)), findsOneWidget);
    expect(opened.consoles.conductor.consoles, hasLength(1));
    expect(viewer.written, isEmpty);
    expect(viewer.signals, isEmpty);
    expect(opened.window.layout.centreJob, '975e0f1b');
  });

  /// Review focus 5 of the step 3 plan: the job a launch found takes the
  /// centre. The layout remembers it, the title says the folder until the
  /// helper names the row, and the row stands on the ground of the one in
  /// front of the owner the moment it comes.
  testWidgets('a launch that finds its job hands it to the centre', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    expect(
      told('setWindowTitle', 'title').last,
      'saqlume · coding agent console — panel',
    );

    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);

    expect(world.spawns.last.arguments, ['attach', 'ab12cd34']);
    expect(opened.controller.centreJob, 'ab12cd34');
    expect(opened.controller.centreLaunches, isFalse);
    expect(opened.window.layout.centre, DashboardSection.overview);
    expect(opened.window.layout.centreJob, 'ab12cd34');
    expect(
      told('setWindowTitle', 'title').last,
      'saqlume · coding agent console — panel',
    );

    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            name: 'kj',
            vendor: 'claude',
            tty: tty,
            jobId: 'ab12cd34',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(
      told('setWindowTitle', 'title').last,
      // The session is named by its heading over the console.
      'saqlume · coding agent console',
    );
    final row = inside('window-left', find.text('kj'));
    final theme = Theme.of(tester.element(row));
    expect(
      tester
          .widgetList<HereRowGround>(
            find.ancestor(of: row, matching: find.byType(HereRowGround)),
          )
          .any((box) => box.frame == hereFrame(theme)),
      isTrue,
    );
  });

  /// «я только что создал сессию, начал писать промпт в Беседе, через
  /// несколько секунд экран моргнул и мой введённый текст исчез» (the owner,
  /// 2026-12-16, task 384): what is written in the Conversation of a launch
  /// goes on in it once the helper's row of its job takes the launch's
  /// place — shown all along, shut meanwhile, or left for a page and back
  /// (the first review of task 384, findings 1 and 2).
  for (final meanwhile in ['shown', 'shut', 'away']) {
    testWidgets("what is written in a launch's Conversation stays as the "
        "helper's row of its job comes, the Conversation $meanwhile", (
      tester,
    ) async {
      // The drafts are the window's run's: none from the case before.
      conversationPromptDrafts.clear();
      addTearDown(conversationPromptDrafts.clear);
      final world = FakeConsoleWorld();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world,
        launches: await oneLogin(),
        chooseFolder: picks('/Users/owner/work/panel'),
      );
      await hostSays(tester, 'newSession', {});
      await start(tester);
      world.ptys.single
        ..say('backgrounded · ab12cd34')
        ..leave();
      await tester.pumpAndSettle();
      final tty = await ttyIn(tester, opened.consoles.conductor.shown!);

      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('conversation-prompt-field'));
      await tester.enterText(field, 'half a prompt');
      await tester.pump();
      const key = 'job:ab12cd34';
      void drawer({required bool full}) => opened.window.setHistoryDrawerOf(
        key,
        opened.window.layout.historyDrawerOf(key).copyWith(full: full),
      );
      switch (meanwhile) {
        case 'shut':
          drawer(full: false);
        case 'away':
          opened.controller.showProject('/Users/owner/work/panel');
      }
      await tester.pumpAndSettle();
      if (meanwhile != 'shown') expect(field, findsNothing);

      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              name: 'kj',
              vendor: 'claude',
              tty: tty,
              jobId: 'ab12cd34',
              conversationId: 'ab12cd34-0000-4000-8000-000000000001',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      switch (meanwhile) {
        case 'shut':
          drawer(full: true);
        case 'away':
          await tester.tap(inside('window-left', find.text('kj')));
      }
      await tester.pumpAndSettle();
      if (meanwhile == 'away' && field.evaluate().isEmpty) {
        await tester.tap(find.byKey(const ValueKey('file-tab-history')));
        await tester.pumpAndSettle();
      }

      expect(field, findsOneWidget);
      final text = tester.widget<TextField>(field).controller!;
      expect(text.text, 'half a prompt');
      expect(text.selection, const TextSelection.collapsed(offset: 13));
    });
  }

  /// «при создании новой сессии, если быстро переключиться на Беседу
  /// и начать писать, через какое-то время промпт стирается» (the owner,
  /// 2026-12-26, task 528): the console of a new session gets the terminal
  /// of one just let go, and the helper still says that one's session is
  /// there. The new session's Conversation is its own all along, and the
  /// other's has nothing of what is written in it.
  testWidgets("what is written in a new session's Conversation stays, its "
      "terminal another session's a moment before", (tester) async {
    conversationPromptDrafts.clear();
    addTearDown(conversationPromptDrafts.clear);
    const theirs = 'eeeeeeee-0000-4000-8000-000000000001';
    // The launch's own pty is the first, its viewer's the second.
    const tty = 'ttys011';
    Map<String, Object?> other({String? tty}) => agentSessionJson(
      id: 'other',
      name: 'other',
      vendor: 'claude',
      tty: tty,
      ttyLeader: tty == null ? null : 900,
      jobId: 'eeeeeeee',
      conversationId: theirs,
    );
    final world = FakeConsoleWorld();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(agents: [other(tty: tty)]),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    world.ptys.last
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    expect(await ttyIn(tester, opened.consoles.conductor.shown!), tty);

    // The helper has not caught up yet.
    helper.publish(snapshotJson(agents: [other(tty: tty)]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('file-tab-history')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('conversation-prompt-field'));
    await tester.enterText(field, 'half a prompt');
    await tester.pump();

    // Nor in the next snapshots, however late: a scan that failed says what
    // the one before it said, under a new date.
    for (final at in ['09:00:05', '09:01:00']) {
      helper.publish(
        snapshotJson(
          capturedAt: '2026-08-24T$at.000Z',
          agents: [other(tty: tty)],
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'half a prompt');
      expect(opened.consoles.conductor.shown!.showing, 'ab12cd34');
    }

    helper.publish(
      snapshotJson(
        agents: [
          other(),
          agentSessionJson(
            id: 'new',
            name: 'kj',
            vendor: 'claude',
            tty: tty,
            ttyLeader: 4243,
            jobId: 'ab12cd34',
            conversationId: 'ab12cd34-0000-4000-8000-000000000001',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(field).controller!.text, 'half a prompt');
    expect(conversationPromptDrafts[theirs], isNull);
  });

  /// The window hides a console no page holds, and a failed launch out of
  /// sight goes like a closed console: nothing leads back to it.
  testWidgets('a failed launch closed is let go', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      centreOnly: true,
      snapshot: snapshotJson(),
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    final pty = opened.consoles.world.ptys.single;
    pty.leave(code: 1);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('console-launch-close')));
    await tester.pumpAndSettle();

    expect(opened.consoles.conductor.consoles, isEmpty);
    expect(opened.consoles.conductor.shown, isNull);
    expect(pty.signals, isEmpty);
    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
  });

  /// Section 2 of `2026-10-17-new-session-dialog-design.md`: «+» over the
  /// agents on the left opens the picker at the home, then the dialog, and
  /// the launch goes into a console of the centre with the name the dialog
  /// offered.
  testWidgets('«+» on the left picks a folder from the home and launches '
      'with its name', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );

    await tester.tap(find.byKey(const Key('agents-new-session')));
    await tester.pumpAndSettle();
    expect(pickedAt, ['/Users/owner']);
    await start(tester);

    final spawn = opened.consoles.world.spawns.single;
    expect(spawn.arguments, ['--bg', '--name=panel']);
    expect(spawn.workingDirectory, '/Users/owner/work/panel');
    expect(spawn.environment['CLAUDE_SECURESTORAGE_CONFIG_DIR'], '');
    expect(inside('window-centre', find.byType(ConsoleView)), findsOneWidget);
    expect(opened.controller.centreLaunches, isTrue);
    expect(
      opened.launches.memory.launches.first.folder,
      '/Users/owner/work/panel',
    );
  });

  /// A start from the tracker reaches the launch of Claude Code with its
  /// prompt as the last argument, after `--`.
  testWidgets('a tracker start launches Claude Code with its prompt', (
    tester,
  ) async {
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: await oneLogin(),
      chooseFolder: picks(null),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(
      const NewSessionForTracker(
        folder: '/Users/owner/work/panel',
        name: 'Pay',
        prompt: '-Do task 4 "Pay"\nread it',
        title: 'Pay',
        mode: TrackerMode.interactive,
      ),
    );
    await tester.pumpAndSettle();
    expect(pickedAt, isEmpty, reason: 'the folder is the tracker\'s');
    await start(tester);

    final spawn = opened.consoles.world.spawns.single;
    expect(spawn.arguments, [
      '--bg',
      '--name=Pay',
      '--',
      '-Do task 4 "Pay"\nread it',
    ]);
    expect(spawn.workingDirectory, '/Users/owner/work/panel');
  });

  /// Decision 15: «File → New Session…» says no folder, a recent folder of
  /// the submenu says its own. The host's answer does not wait for the
  /// owner.
  testWidgets('the host\'s new session starts at the home or at its folder', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: await oneLogin(),
      chooseFolder: picks(null),
    );

    await hostSays(tester, 'newSession', {});
    await hostSays(tester, 'newSession', {
      'folder': '/Users/owner/work/kokjai',
    });

    expect(pickedAt, ['/Users/owner', '/Users/owner/work/kokjai']);
    expect(find.text(words.newSessionStart), findsNothing);
    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
  });

  /// A picker the host could not open is a press that did nothing, and a
  /// second press asks again.
  testWidgets('a picker the host could not open is dropped', (tester) async {
    final failures = <Object>[
      PlatformException(code: 'no-panel'),
      MissingPluginException('chooseFolder'),
    ];
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      chooseFolder: ({required hidden, startingAt}) async {
        pickedAt.add(startingAt);
        throw failures.removeAt(0);
      },
    );

    await hostSays(tester, 'newSession', {});
    await hostSays(tester, 'newSession', {});

    expect(pickedAt, ['/Users/owner', '/Users/owner']);
    expect(tester.takeException(), isNull);
    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
  });

  /// Any other failure of a new session is a bug, not a cancelled picker:
  /// it reaches the zone, and so Flutter's report.
  testWidgets('a new session\'s failure past the picker is reported', (
    tester,
  ) async {
    final launches = LaunchController(
      store: FakeLaunchStore(),
      home: '/Users/owner',
      listHome: () async => const [],
      folderExists: (folder) =>
          folder == '/Users/owner/work/gone' ? throw StateError('disk') : true,
    );
    addTearDown(launches.dispose);
    await launches.load();
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: launches,
      chooseFolder: picks(null),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);

    final reported = <Object>[];
    runZonedGuarded(
      () => side.host.newSession(const NewSessionInFolder('~/work/gone')),
      (error, _) => reported.add(error),
    );
    await tester.pumpAndSettle();

    expect(pickedAt, isEmpty);
    expect(reported, [isA<StateError>()]);
  });

  /// Rule 15 of `2026-10-17-new-session-dialog-plan.md`: the host asks
  /// for a new session by name, and the page its ⌘N used to name is no
  /// start any more.
  testWidgets('the host\'s ⌘N names a new session, and the page it named '
      'starts nothing', (tester) async {
    final asked = <String?>[];
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      chooseFolder: ({required hidden, startingAt}) async {
        asked.add(startingAt);
        return null;
      },
    );

    await hostSays(tester, 'openSection', {'section': 'newSession'});
    expect(asked, isEmpty);

    await hostSays(tester, 'newSession', {});
    expect(asked, hasLength(1));
  });

  /// Decision 10: a launch from a section of the owner's goes into it once,
  /// when the job's row comes, and not before.
  testWidgets('a launch from a section of the owner\'s goes into it once its '
      'row comes', (tester) async {
    final world = FakeConsoleWorld();
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);

    side.host.newSession(
      const NewSessionInFolder('~/work/panel', sectionId: 'sec-1'),
    );
    await tester.pumpAndSettle();
    await start(tester);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    expect(placed(), isEmpty);

    final row = agentSessionJson(
      id: 'session-9',
      vendor: 'claude',
      cwd: '~/work/panel',
      jobId: 'ab12cd34',
    );
    helper.publish(snapshotJson(agents: [row]));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(agents: [row]));
    await tester.pumpAndSettle();

    expect(placed(), [
      {'session_id': 'session-9', 'section_id': 'sec-1'},
    ]);
  });

  /// What the window asked the helper to make Saqlume's, in order.
  List<Object?> markedOwn() => [
    for (final request in helper.requests)
      if (request.type == 'set_session_own') request.payload,
  ];

  /// A press on a codex conversation's row is the owner's word that the
  /// window it opens is Saqlume's: its row is marked once, by its id, and a
  /// codex started there later is not. See
  /// `docs/records/2026-10-22-own-codex-session-design.md`.
  testWidgets('a codex window opened from its conversation\'s row is marked '
      'once its row comes', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    helper.reply('set_session_own', {});
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    const thread = '01a162a6-d728-7b71-b2c7-386e6a1a62e1';

    side.host.resumeThread('~', thread);
    await tester.pumpAndSettle();
    final terminal = opened.consoles.conductor.shellTerminals.single;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final tty = terminal.shell.tty!;
    expect(opened.controller.windowTerminals, {tty});
    expect(markedOwn(), isEmpty);

    final row = agentSessionJson(
      id: 'process-codex-502-61-1',
      vendor: 'codex',
      cwd: '~',
      tty: tty,
      own: false,
    );
    helper.publish(snapshotJson(agents: [row]));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        agents: [
          {...row, 'state': 'idleInferred'},
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(markedOwn(), [
      {'session_id': 'process-codex-502-61-1', 'own': true},
    ]);

    // Marked, the terminal still shows the conversation: a press on its row
    // in another program's terminal comes back to it rather than opening
    // one more.
    expect(terminal.resuming, isNull);
    side.host.resumeThread('~', thread);
    await tester.pumpAndSettle();
    expect(opened.consoles.conductor.shellTerminals, [terminal]);
    await opened.consoles.conductor.releaseAll();
  });

  /// «New Session» with codex: no console, a terminal of the window in the
  /// centre running `codex`, its window's row marked Saqlume's and put in
  /// the section once it comes, and its conversation named by `/rename` once
  /// it has one and waits. The owner's choice of 2026-10-22: «Печатать
  /// /rename». See `docs/records/2026-10-22-codex-new-session-design.md`.
  group('a codex launch', () {
    Future<
      ({
        WindowCase opened,
        ShellTerminal terminal,
        FakeConsolePty pty,
        LaunchController launches,
      })
    >
    launchCodex(
      WidgetTester tester, {
      NewSessionStart from = const NewSessionInFolder(
        '~/work/panel',
        sectionId: 'sec-1',
      ),
      List<Map<String, Object?>> agents = const [],
      bool untilNamed = true,
      WindowValues? values,
      Future<void> Function(FakeConsoleWorld world)? beforeShell,
    }) async {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      helper
        ..reply('set_session_own', {})
        ..reply('set_session_section', {});
      final launches = LaunchController(
        store: FakeLaunchStore(
          const LaunchMemory(
            seeded: true,
            logins: [LaunchLogin.shared],
            lastAgent: AgentVendor.codex,
          ).encode(),
        ),
        home: '/Users/owner',
        listHome: () async => const [],
        folderExists: (_) => true,
        agents: () async => const [AgentVendor.claude, AgentVendor.codex],
      );
      addTearDown(launches.dispose);
      await launches.load();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(agents: agents),
        world: world,
        launches: launches,
        chooseFolder: ({required hidden, startingAt}) async =>
            '/Users/owner/work/panel',
      );
      if (values != null) {
        opened.window.takeSettings((layout) => layout.withValues(values));
      }
      final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
      side.host.newSession(from);
      await tester.pumpAndSettle();
      await start(tester);
      await beforeShell?.call(world);
      final terminal = opened.consoles.conductor.shellTerminals.single;
      for (
        var turn = 0;
        untilNamed && turn < 10 && terminal.shell.tty == null;
        turn++
      ) {
        await tester.pump(const Duration(seconds: 1));
      }
      return (
        opened: opened,
        terminal: terminal,
        pty: world.ptys.last,
        launches: launches,
      );
    }

    /// What was typed into the terminal after its shell's own start.
    String typed(FakeConsolePty pty) => pty.written.join();

    testWidgets('starts codex in a terminal of the window, marks its row '
        'and names its conversation once it shows its composer', (
      tester,
    ) async {
      final it = await launchCodex(tester);
      final tty = it.terminal.shell.tty!;

      expect(it.opened.consoles.conductor.consoles, isEmpty);
      expect(it.opened.controller.centreTerminal, it.terminal.id);
      expect(it.terminal.startsIn, '/Users/owner/work/panel');
      expect(it.launches.memory.lastAgent, AgentVendor.codex);
      expect(
        it.launches.memory.launches.first.folder,
        '/Users/owner/work/panel',
      );

      final row = agentSessionJson(
        id: 'process-codex-502-61-1',
        vendor: 'codex',
        cwd: '~/work/panel',
        tty: tty,
        own: false,
      );
      helper.publish(snapshotJson(agents: [row]));
      await tester.pumpAndSettle();

      expect(markedOwn(), [
        {'session_id': 'process-codex-502-61-1', 'own': true},
      ]);
      expect(placed(), [
        {'session_id': 'process-codex-502-61-1', 'section_id': 'sec-1'},
      ]);
      expect(typed(it.pty), isNot(contains('/rename')));

      // Codex saves no conversation before its first turn: the row waits
      // with no thread, and the name is typed all the same.
      final waiting = {...row, 'state': 'waitingInput', 'own': true};
      helper.publish(snapshotJson(agents: [waiting]));
      await tester.pump(const Duration(seconds: 1));
      expect(
        typed(it.pty),
        isNot(contains('/rename')),
        reason: 'no composer on the screen yet',
      );

      // Its folder screen: a key typed into the list would choose.
      it.pty.say(
        '\x1b[2J\x1b[H  Folder access\r\n\r\n'
        '› 1. Trust and continue\r\n  2. Keep current directory\r\n',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(typed(it.pty), isNot(contains('/rename')));

      // No snapshot comes with the composer: the window looks by itself.
      it.pty.say(
        '\x1b[2J\x1b[H  >_ OpenAI Codex (v0.163.0)\r\n\r\n'
        '› Ask Codex to do anything\r\n\r\n  ? for shortcuts\r\n',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename panel'));

      // The Return waits for codex to show the name it read, then a pause.
      await tester.pump(const Duration(seconds: 2));
      expect(typed(it.pty), endsWith('\x15/rename panel'));
      it.pty.say('\x1b[3;1H\x1b[2K› /rename panel');
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename panel'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename panel\r'));
      expect(it.terminal.launching, isNull);

      helper.publish(snapshotJson(agents: [waiting]));
      await tester.pumpAndSettle();
      expect(
        '/rename'.allMatches(typed(it.pty)),
        hasLength(1),
        reason: 'named once',
      );
      expect(markedOwn(), hasLength(1));
      await it.opened.consoles.conductor.releaseAll();
    });

    // The review of task 624: the helper's first start was still putting
    // its server of MCP into Codex's settings, and the first conversation
    // went without the help. The shell waits too: a line the owner typed
    // meanwhile would be wiped by `codex` (the review of task 628).
    testWidgets('waits for the first word of the hooks, its shell too', (
      tester,
    ) async {
      helper.hold('describe_hooks');
      final it = await launchCodex(
        tester,
        beforeShell: (world) async {
          await tester.pump(const Duration(seconds: 3));
          expect(world.spawns, isEmpty);
          helper.letGo('describe_hooks');
          await tester.pump(const Duration(seconds: 1));
        },
      );
      expect(it.opened.controller.centreTerminal, it.terminal.id);
      it.pty.say('\x1b]133;A\x07% \x1b]133;B\x07');
      await tester.pump(const Duration(seconds: 1));

      expect(typed(it.pty), endsWith('codex\r'));
      await it.opened.consoles.conductor.releaseAll();
    });

    /// The helper sees codex's process a cycle or more after its window is
    /// in front of the owner: the launch stands as a row till then. The
    /// owner's word of 2026-10-26, 01:32: «сессия в ряду появляется
    /// не скоро, хотя консоль уже передо мной».
    testWidgets('stands as a row of its own, lit, in its section, until '
        'the helper\'s row of codex on its terminal comes', (tester) async {
      final it = await launchCodex(tester);
      final tty = it.terminal.shell.tty!;
      final id = 'launch:${it.terminal.id}';

      final launching = it.opened.controller.agentRows.single;
      expect(launching.id, id);
      expect(launching.state, AgentSessionState.launching);
      expect(launching.vendor, AgentVendor.codex);
      expect(launching.name, 'panel');
      expect(launching.cwd, '~/work/panel');
      expect(launching.tty, tty);
      expect(it.opened.controller.placements[id], 'sec-1');
      expect(it.opened.controller.centreLaunchRow, id);
      expect(it.opened.controller.centreTerminalTty, tty);
      // On its row: the line of state under the console wears the same
      // sign, «добавь в строку статуса значок состояния сессии» (the owner,
      // 2026-11-09).
      expect(
        find.descendant(
          of: find.byType(AgentsBlock),
          matching: find.byKey(Key('launching-$id')),
        ),
        findsOneWidget,
      );

      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'process-codex-502-61-1',
              vendor: 'codex',
              cwd: '~/work/panel',
              tty: tty,
              own: false,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        [for (final row in it.opened.controller.agentRows) row.id],
        ['process-codex-502-61-1'],
      );
      expect(find.byKey(Key('launching-$id')), findsNothing);
      await it.opened.consoles.conductor.releaseAll();
    });

    /// The terminal of a codex window just closed is the next one's by the
    /// same name, and the helper still says the window gone is there (task
    /// 528): it is not taken for the launch's, and what is written in the
    /// launch's Conversation is not that conversation's.
    testWidgets('is not the codex window that was on its terminal before', (
      tester,
    ) async {
      conversationPromptDrafts.clear();
      addTearDown(conversationPromptDrafts.clear);
      const theirs = '01a164ad-82ff-7c60-b8ab-944bee4e5801';
      const tty = 'ttys010';
      Map<String, Object?> codex(String id, String thread, int leader) =>
          agentSessionJson(
            id: id,
            vendor: 'codex',
            cwd: '~/work/panel',
            tty: tty,
            ttyLeader: leader,
            own: false,
            threadId: thread,
          );
      final gone = codex('process-codex-502-60-1', theirs, 900);
      final it = await launchCodex(tester, agents: [gone]);
      expect(it.terminal.shell.tty, tty);
      helper.publish(snapshotJson(agents: [gone]));
      await tester.pumpAndSettle();

      Iterable<Object?> marked() => helper.requests
          .where((request) => request.type == 'set_session_own')
          .map((request) => request.payload['session_id']);
      expect(marked(), isEmpty);
      expect(it.terminal.launching?.marked, isFalse);
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('conversation-prompt-field'));
      await tester.enterText(field, 'half a prompt');
      await tester.pump();

      // The helper lets a window go once two scans have missed it: a scan of
      // after the launch still says the closed one, and may say both.
      final own = codex(
        'process-codex-502-61-1',
        '01a164ad-82ff-7c60-b8ab-944bee4e5802',
        4242,
      );
      helper.publish(
        snapshotJson(capturedAt: '2026-08-24T09:00:05.000Z', agents: [gone]),
      );
      await tester.pumpAndSettle();
      expect(marked(), isEmpty);
      expect(tester.widget<TextField>(field).controller!.text, 'half a prompt');

      helper.publish(
        snapshotJson(
          capturedAt: '2026-08-24T09:00:10.000Z',
          agents: [gone, own],
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(field).controller!.text, 'half a prompt');
      expect(conversationPromptDrafts[theirs], isNull);
      expect(marked(), ['process-codex-502-61-1']);
      await it.opened.consoles.conductor.releaseAll();
    });

    /// The shell is asked its terminal two seconds after it starts: the
    /// launch has its Conversation and the way back to it by its row before
    /// that (the third review of task 528).
    testWidgets('has its Conversation and its row before its terminal is '
        'known', (tester) async {
      final it = await launchCodex(tester, untilNamed: false);
      expect(it.terminal.shell.tty, isNull);
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('conversation-prompt-field')),
        findsOneWidget,
      );

      final controller = it.opened.controller;
      controller.showProject('/Users/owner/work/panel');
      await tester.pump();
      expect(controller.centreTerminal, isNull);
      await tester.tap(find.byKey(Key('launching-launch:${it.terminal.id}')));
      await tester.pump();
      expect(it.terminal.shell.tty, isNull);
      expect(controller.centreTerminal, it.terminal.id);
      await it.opened.consoles.conductor.releaseAll();
    });

    /// The helper may see codex before the window learns its terminal, which
    /// it asks the shell each two seconds: that codex is the launch's own
    /// (the first review of task 528).
    testWidgets('is the codex the helper saw before the window knew its '
        'terminal', (tester) async {
      const id = 'process-codex-502-61-1';
      final own = agentSessionJson(
        id: id,
        vendor: 'codex',
        cwd: '~/work/panel',
        tty: 'ttys010',
        ttyLeader: 4242,
        own: false,
      );
      final it = await launchCodex(tester, agents: [own]);
      expect(it.terminal.shell.tty, 'ttys010');
      helper.publish(snapshotJson(agents: [own]));
      await tester.pumpAndSettle();

      expect(markedOwn(), [
        {'session_id': id, 'own': true},
      ]);
      expect([for (final row in it.opened.controller.agentRows) row.id], [id]);
      await it.opened.consoles.conductor.releaseAll();
    });

    /// What is written in the Conversation of a codex launch stays there,
    /// open, as the helper's row of codex's window comes naming its
    /// conversation at once, the centre's key going from the terminal's to
    /// the thread's: the first review of task 384, finding 3.
    for (final (thread, shut) in [
      (false, false),
      (true, false),
      (true, true),
    ]) {
      testWidgets("keeps what is written in its Conversation as the helper's "
          "row of codex comes${thread ? ' with its thread' : ''}"
          "${shut ? ', the Conversation shut meanwhile' : ''}", (tester) async {
        conversationPromptDrafts.clear();
        addTearDown(conversationPromptDrafts.clear);
        final it = await launchCodex(tester);
        final tty = it.terminal.shell.tty!;
        await tester.tap(find.byKey(const ValueKey('file-tab-history')));
        await tester.pumpAndSettle();
        final field = find.byKey(const ValueKey('conversation-prompt-field'));
        await tester.enterText(field, 'half a prompt');
        await tester.pump();
        final tab = find.byKey(const ValueKey('file-tab-history'));
        if (shut) {
          final key = 'terminal:${it.terminal.id}';
          it.opened.window.setHistoryDrawerOf(
            key,
            it.opened.window.layout.historyDrawerOf(key).copyWith(full: false),
          );
          await tester.pumpAndSettle();
          expect(field, findsNothing);
        }

        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: 'process-codex-502-61-1',
                vendor: 'codex',
                cwd: '~/work/panel',
                tty: tty,
                own: false,
                threadId: thread
                    ? '01a164ad-82ff-7c60-b8ab-944bee4e5801'
                    : null,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        if (shut) {
          await tester.tap(tab);
          await tester.pumpAndSettle();
        }

        expect(field, findsOneWidget, reason: 'the Conversation stays open');
        expect(
          tester.widget<TextField>(field).controller!.text,
          'half a prompt',
        );
        await it.opened.consoles.conductor.releaseAll();
      });
    }

    /// The minute a launch waits is for typing into codex, not for its row:
    /// what was written meanwhile, its mark and its section come to a row
    /// the helper shows later, and nothing is typed (task 566).
    for (final shut in [false, true]) {
      testWidgets('gives what is written in its Conversation to a row that '
          "comes after its patience${shut ? ', the Conversation shut' : ''}", (
        tester,
      ) async {
        conversationPromptDrafts.clear();
        addTearDown(conversationPromptDrafts.clear);
        final it = await launchCodex(tester);
        await tester.tap(find.byKey(const ValueKey('file-tab-history')));
        await tester.pumpAndSettle();
        final field = find.byKey(const ValueKey('conversation-prompt-field'));
        await tester.enterText(field, 'half a prompt');
        await tester.pump();
        if (shut) {
          final key = 'terminal:${it.terminal.id}';
          it.opened.window.setHistoryDrawerOf(
            key,
            it.opened.window.layout.historyDrawerOf(key).copyWith(full: false),
          );
          await tester.pumpAndSettle();
          expect(field, findsNothing);
        }
        await tester.pump(const Duration(minutes: 1, seconds: 1));
        await tester.pumpAndSettle();
        expect(it.terminal.launching, isNull);

        final row = agentSessionJson(
          id: 'process-codex-502-61-1',
          vendor: 'codex',
          cwd: '~/work/panel',
          tty: it.terminal.shell.tty,
          own: false,
        );
        helper.publish(snapshotJson(agents: [row]));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));

        final shown = it.opened.controller.agentRows.single;
        expect(
          conversationPromptDrafts[promptDraftKey(shown)]?.text,
          'half a prompt',
        );
        expect(markedOwn(), [
          {'session_id': 'process-codex-502-61-1', 'own': true},
        ]);
        expect(placed(), [
          {'session_id': 'process-codex-502-61-1', 'section_id': 'sec-1'},
        ]);
        it.pty.say(
          '\x1b[2J\x1b[H  >_ OpenAI Codex (v0.164.0)\r\n\r\n'
          '› Ask Codex to do anything\r\n\r\n  ? for shortcuts\r\n',
        );
        await tester.pump(const Duration(seconds: 2));
        expect(typed(it.pty), isNot(contains('/rename')));
        await it.opened.consoles.conductor.releaseAll();
      });
    }

    for (final (ended, waited) in [
      ('after its minute', const Duration(minutes: 1, seconds: 1)),
      ('within its minute', const Duration(seconds: 1)),
    ]) {
      testWidgets('gives nothing to the row of another codex, its own having '
          'ended $ended with no row', (tester) async {
        conversationPromptDrafts.clear();
        addTearDown(conversationPromptDrafts.clear);
        final it = await launchCodex(tester);
        it.pty.say('\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07');
        await tester.pump(waited);
        it.pty.say('\x1b]133;D;1\x07\x1b]133;A\x07\x1b]133;B\x07');
        await tester.pump(const Duration(seconds: 1));

        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: 'process-codex-502-62-1',
                vendor: 'codex',
                cwd: '~/work/panel',
                tty: it.terminal.shell.tty,
                own: false,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        expect(markedOwn(), isEmpty);
        await it.opened.consoles.conductor.releaseAll();
      });
    }

    /// Under the pointer the helper's row of codex takes the launch's place
    /// too, with no ghost of it left. The owner's word of 2026-10-26, 02:16,
    /// when the block held its rows there: «плохо работает в замороженном
    /// блоке». It holds none since 2026-11-09.
    testWidgets('gives its place under the pointer to the helper\'s row of '
        'codex on its terminal', (tester) async {
      final it = await launchCodex(tester);
      final tty = it.terminal.shell.tty!;
      final launching = find.byKey(Key('launching-launch:${it.terminal.id}'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(inside('window-left', launching)));
      await tester.pumpAndSettle();

      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'process-codex-502-61-1',
              vendor: 'codex',
              cwd: '~/work/panel',
              tty: tty,
              own: false,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(launching, findsNothing);
      expect(
        inside(
          'window-left',
          find.byKey(const Key('working-process-codex-502-61-1')),
        ),
        findsOneWidget,
      );
      await it.opened.consoles.conductor.releaseAll();
    });

    /// A codex just started loads the processor: its row reads at work for
    /// seconds, and before that there is no row at all. The owner's word of
    /// 2026-10-26, 00:25: «много времени проходят до переименования».
    testWidgets('names its conversation as soon as codex shows its '
        'composer, with no row yet or one at work by its processor', (
      tester,
    ) async {
      final it = await launchCodex(tester);
      it.pty.say(
        '\x1b[2J\x1b[H  >_ OpenAI Codex (v0.164.0)\r\n\r\n'
        '› Ask Codex to do anything\r\n\r\n  ? for shortcuts\r\n',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename panel'));
      it.pty.say('\x1b[3;1H\x1b[2K› /rename panel');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename panel\r'));
      expect(it.terminal.launching, isNotNull, reason: 'its row is to mark');

      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'process-codex-502-61-1',
              vendor: 'codex',
              cwd: '~/work/panel',
              tty: it.terminal.shell.tty,
              state: 'activeInferred',
              own: false,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(markedOwn(), [
        {'session_id': 'process-codex-502-61-1', 'own': true},
      ]);
      expect(
        '/rename'.allMatches(typed(it.pty)),
        hasLength(1),
        reason: 'named once',
      );
      expect(it.terminal.launching, isNull);
      await it.opened.consoles.conductor.releaseAll();
    });

    /// A codex just started draws its composer before it reads the keyboard:
    /// the name and a Return typed meanwhile reach it at once, as a paste,
    /// and the Return is a new line of it. The owner's word of 2026-10-26,
    /// 01:16: «появилось /rename bubble-2, но сообщение не отправилось».
    testWidgets('types no Return until codex shows the name it read, and '
        'none over a new line a paste left', (tester) async {
      final it = await launchCodex(tester);
      it.pty.say(
        '\x1b[2J\x1b[H  >_ OpenAI Codex (v0.164.0)\r\n\r\n'
        '› Ask Codex to do anything\r\n\r\n  ? for shortcuts\r\n',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename panel'));

      await tester.pump(const Duration(seconds: 5));
      expect(typed(it.pty), isNot(contains('\r')), reason: 'nothing read');

      // Read as a paste with a new line in it: the composer runs on.
      it.pty.say('\x1b[3;1H\x1b[2K› /rename panel\r\n\x1b[2K  x');
      await tester.pump(const Duration(seconds: 2));
      expect(typed(it.pty), isNot(contains('\r')));

      it.pty.say('\x1b[3;1H\x1b[2K› /rename panel\r\n\x1b[2K');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename panel\r'));
      await it.opened.consoles.conductor.releaseAll();
    });

    /// The composer of a codex that shows nothing typed in it.
    const emptyComposer =
        '\x1b[2J\x1b[H  >_ OpenAI Codex (v0.164.0)\r\n\r\n'
        '› Ask Codex to do anything\r\n\r\n  ? for shortcuts\r\n';

    const fromTracker = NewSessionForTracker(
      folder: '/Users/owner/work/panel',
      name: 'Pay',
      prompt: 'Do task 4 "Pay"',
      title: 'Pay',
      mode: TrackerMode.interactive,
    );

    /// The alert sounds the window plays from now on.
    List<Object?> alerts(WidgetTester tester) {
      final sounds = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemSound.play' &&
              call.arguments == 'SystemSoundType.alert') {
            sounds.add(call.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      return sounds;
    }

    /// Codex named by `/rename Pay`, its Return typed, the composer shown
    /// as it was typed in.
    Future<void> named(WidgetTester tester, FakeConsolePty pty) async {
      pty.say(emptyComposer);
      await tester.pump(const Duration(milliseconds: 500));
      pty.say('\x1b[3;1H\x1b[2K› /rename Pay');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(pty), endsWith('\x15/rename Pay\r'));
    }

    testWidgets('sends its prompt only after the name, once codex shows an '
        'empty composer again', (tester) async {
      final it = await launchCodex(tester, from: fromTracker);

      // Not before the name: the composer shows empty, `/rename` is typed.
      it.pty.say(emptyComposer);
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename Pay'));
      expect(typed(it.pty), isNot(contains('Do task')));

      it.pty.say('\x1b[3;1H\x1b[2K› /rename Pay');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('\x15/rename Pay\r'));
      // The name is still in the composer: not yet.
      await tester.pump(const Duration(seconds: 1));
      expect(typed(it.pty), isNot(contains('Do task')));
      expect(it.terminal.launching, isNotNull);

      // Codex took the name and shows its composer empty again.
      it.pty.say('\x1b[3;1H\x1b[2K› \x1b[2mAsk Codex to do anything\x1b[0m');
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('Do task 4 "Pay"'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(typed(it.pty), endsWith('Do task 4 "Pay"\r'));

      // Marked own, the launch is done and sends nothing again.
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'process-codex-502-61-1',
              vendor: 'codex',
              cwd: '~/work/panel',
              tty: it.terminal.shell.tty,
              own: false,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect('Do task'.allMatches(typed(it.pty)), hasLength(1));
      expect(it.terminal.launching, isNull);
      await it.opened.consoles.conductor.releaseAll();
    });

    testWidgets('sends no prompt once codex has ended, the shell being at '
        'its prompt', (tester) async {
      final it = await launchCodex(tester, from: fromTracker);
      // The shell's prompt, then `codex` run at it.
      it.pty.say('\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07');
      await named(tester, it.pty);

      // Codex fails after its name; the composer is still on the screen.
      it.pty.say('\x1b]133;D;1\x07\x1b]133;A\x07\x1b]133;B\x07');
      it.pty.say('\x1b[3;1H\x1b[2K› \x1b[2mAsk Codex to do anything\x1b[0m');
      await tester.pump(const Duration(seconds: 2));
      expect(typed(it.pty), isNot(contains('Do task')));

      await tester.pump(const Duration(minutes: 1));
      expect(typed(it.pty), isNot(contains('Do task')));
      await it.opened.consoles.conductor.releaseAll();
    });

    testWidgets('sends no prompt into a line of the owner\'s', (tester) async {
      final it = await launchCodex(tester, from: fromTracker);
      final sounds = alerts(tester);
      await named(tester, it.pty);

      it.pty.say('\x1b[3;1H\x1b[2K› half a thought');
      await tester.pump(const Duration(seconds: 2));
      expect(typed(it.pty), isNot(contains('Do task')));
      expect(sounds, isEmpty);

      // Given up after a minute, with the line still there: put nowhere,
      // and the owner hears the new session has no task.
      await tester.pump(const Duration(minutes: 1));
      expect(typed(it.pty), isNot(contains('Do task')));
      expect(it.terminal.launching, isNull);
      expect(sounds, ['SystemSoundType.alert']);
      await it.opened.consoles.conductor.releaseAll();
    });

    testWidgets('puts no prompt into a codex never named, and the owner '
        'hears it', (tester) async {
      final it = await launchCodex(tester, from: fromTracker);
      final sounds = alerts(tester);
      final row = agentSessionJson(
        id: 'process-codex-502-61-1',
        vendor: 'codex',
        cwd: '~/work/panel',
        tty: it.terminal.shell.tty,
        own: true,
        state: 'working',
      );
      helper.publish(snapshotJson(agents: [row]));
      it.pty.say(emptyComposer);
      // A turn going the whole minute: `/rename` is never typed.
      await tester.pump(const Duration(seconds: 2));
      expect(typed(it.pty), isNot(contains('/rename')));

      await tester.pump(const Duration(minutes: 1));
      expect(typed(it.pty), isNot(contains('Do task')));
      expect(it.terminal.launching, isNull);
      expect(sounds, ['SystemSoundType.alert']);
      await it.opened.consoles.conductor.releaseAll();
    });

    // sessions.codex_prompt_wait: a minute until the owner has it another way.
    for (final minutes in [1, 3]) {
      testWidgets('puts the prompt with no Return when the launch outlived its '
          'patience of $minutes min, the name sent and the composer empty', (
        tester,
      ) async {
        final it = await launchCodex(
          tester,
          from: fromTracker,
          values: WindowValues.fromJson({
            'sessions.codex_prompt_wait': minutes * 60,
          }),
        );
        // A launch goes by the wait it began with.
        it.opened.window.takeSettings(
          (layout) => layout.withValues(
            WindowValues.fromJson({'sessions.codex_prompt_wait': 10})!,
          ),
        );
        final row = agentSessionJson(
          id: 'process-codex-502-61-1',
          vendor: 'codex',
          cwd: '~/work/panel',
          tty: it.terminal.shell.tty,
          own: true,
          state: 'waitingInput',
        );
        helper.publish(snapshotJson(agents: [row]));
        await tester.pump(const Duration(milliseconds: 500));
        await named(tester, it.pty);

        // A turn going holds the prompt back, as it holds the name.
        helper.publish(
          snapshotJson(
            agents: [
              {...row, 'state': 'working'},
            ],
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        it.pty.say('\x1b[3;1H\x1b[2K› \x1b[2mAsk Codex to do anything\x1b[0m');
        await tester.pump(const Duration(seconds: 5));
        expect(typed(it.pty), isNot(contains('Do task')));

        final sounds = alerts(tester);
        if (minutes > 1) {
          await tester.pump(const Duration(minutes: 1));
          expect(typed(it.pty), isNot(contains('Do task')));
        }
        await tester.pump(const Duration(minutes: 1) * minutes);
        expect(typed(it.pty), endsWith('Do task 4 "Pay"'));
        await tester.pump(const Duration(seconds: 2));
        expect(typed(it.pty), isNot(endsWith('\r')), reason: 'no Return');
        expect(it.terminal.launching, isNull);
        expect(sounds, isEmpty, reason: 'put, for the owner to send');
        await it.opened.consoles.conductor.releaseAll();
      });
    }

    /// A turn already going is the owner's line sent: typed into it, the
    /// name would wait in codex's queue as a message of the owner's.
    testWidgets('names nothing while codex works, and gives up after a '
        'minute', (tester) async {
      final it = await launchCodex(tester);
      final row = agentSessionJson(
        id: 'process-codex-502-61-1',
        vendor: 'codex',
        cwd: '~/work/panel',
        tty: it.terminal.shell.tty,
        threadId: '01a163dc-9f7e-7c63-b187-b82275ddc239',
      );
      it.pty.say('› Ask Codex to do anything\r\n');
      helper.publish(snapshotJson(agents: [row]));
      await tester.pump(const Duration(seconds: 2));
      expect(typed(it.pty), isNot(contains('/rename')));
      expect(it.terminal.launching, isNotNull);

      await tester.pump(const Duration(minutes: 1, seconds: 1));
      helper.publish(
        snapshotJson(
          agents: [
            {...row, 'state': 'waitingInput'},
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(typed(it.pty), isNot(contains('/rename')));
      expect(it.terminal.launching, isNull);
      await it.opened.consoles.conductor.releaseAll();
    });

    /// The name given up is not dropped: the row goes by it and its card
    /// offers the `/rename`, as for a name Claude Code lost, until codex
    /// calls the conversation by it. The owner's word of 2026-10-25, «бери
    /// /rename для codex».
    testWidgets('a name given up stays the row\'s to offer until codex '
        'takes it', (tester) async {
      final it = await launchCodex(tester);
      final row = agentSessionJson(
        id: 'process-codex-502-61-1',
        vendor: 'codex',
        cwd: '~/work/panel',
        tty: it.terminal.shell.tty,
        own: true,
      );
      helper.publish(snapshotJson(agents: [row]));
      await tester.pumpAndSettle();
      AgentSession shown() => it.opened.controller.agentRows.single;
      expect(shown().forgottenName, isNull);

      await tester.pump(const Duration(minutes: 1, seconds: 1));
      await tester.pumpAndSettle();
      expect(it.terminal.launching, isNull);
      expect(shown().forgottenName, 'panel');
      expect(shown().renameCommand, '/rename panel');

      // The card's link types it with no Enter, and only into codex's
      // composer: a key typed into one of its lists chooses.
      final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
      final tty = it.terminal.shell.tty!;
      await side.host.activateTerminal(tty, typing: '/rename panel');
      expect(typed(it.pty), isNot(contains('/rename')));
      it.pty.say('› Ask Codex to do anything\r\n');
      await tester.pump();
      await side.host.activateTerminal(tty, typing: '/rename panel');
      expect(typed(it.pty), endsWith('/rename panel'));
      expect(it.opened.controller.centreTerminal, it.terminal.id);

      helper.publish(
        snapshotJson(
          agents: [
            {...row, 'name': 'panel'},
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(shown().forgottenName, isNull);
      expect(it.terminal.unnamed, isNull);
      await it.opened.consoles.conductor.releaseAll();
    });

    /// The prompt of the terminal's shell, then `codex` run at it.
    void runCodex(FakeConsolePty pty) => pty.say(
      '\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07'
      '› \x1b[2mAsk Codex to do anything\x1b[0m\r\n',
    );

    /// «Удалить» on the row of the codex window (task 342): its terminal
    /// closes however codex ended — the stop's signal ends it with 130 — and
    /// the centre on it shows what stood there before (task 637), or the
    /// tracker's tab of its row at the tab's place, whether codex ends before the helper says
    /// it stopped or after. Out of sight, the centre stays where it is.
    /// Its work over, «End it» under its Conversation does the same with no
    /// question of its own (task 583).
    for (final (mode, status, tab, late, inCentre, asked) in [
      ('a signal', 130, false, false, true, false),
      ('an exit', 0, false, false, true, false),
      ('an exit, a tab shown', 0, true, false, true, false),
      ('a signal after the answer, a tab shown', 130, true, true, true, false),
      ('a signal, out of sight', 130, false, false, false, false),
      ('a signal, from its Conversation', 130, false, false, true, true),
    ]) {
      testWidgets('deleting a codex window ended by $mode closes its terminal '
          'and leaves ${tab
              ? 'its tab'
              : inCentre
              ? 'what was before it'
              : 'the centre'}', (tester) async {
        const id = 'process-codex-502-61-1';
        const thread = '01a174fc-989c-7ec3-8e47-77cae6358bc1';
        const folder = '~/work/panel';
        final it = await launchCodex(tester);
        final controller = it.opened.controller;
        final conductor = it.opened.consoles.conductor;
        runCodex(it.pty);
        helper
          ..reply('prepare_stop', {
            'id': 'challenge-1',
            'state': 'ready',
            'reason': null,
            'channel': 'local',
            'operation': 'graceful',
            'summary': {'process_count': 1, 'resident_bytes': 1024},
            'expires_at': '2026-08-24T09:01:00.000Z',
          })
          ..reply('confirm_stop', {
            'id': 'result-1',
            'operation': 'graceful',
            'state': 'completed',
            'reason': null,
            'exited': [
              {'pid': 4242, 'start_time': 1, 'uid': 501},
            ],
            'remaining': <Object?>[],
            'exclusions': <Object?>[],
            'signal_attempts': <Object?>[],
          })
          ..reply('set_session_tracking', {})
          ..hold('confirm_stop');
        helper.publish(
          snapshotJson(
            agents: [
              {
                ...agentSessionJson(
                  id: id,
                  vendor: 'codex',
                  name: 'bubble',
                  cwd: folder,
                  tty: it.terminal.shell.tty,
                  own: true,
                  threadId: thread,
                  state: asked ? 'waitingInput' : 'working',
                ),
                if (asked) ...{
                  'last_hook_event_at': '2026-08-24T08:12:00.000Z',
                  'conversation': {'key': 'codex:$thread', 'length': 1},
                  'summary': {
                    'at': '2026-08-24T08:11:00.000Z',
                    'ready_to_end_at': '2026-08-24T08:11:00.000Z',
                    'ending': {
                      'outcome': 'offered',
                      'at': '2026-08-24T08:11:00.000Z',
                    },
                  },
                },
              },
            ],
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        final task = trackerTabPath(
          '/Users/owner/work/panel',
          TrackerNumber(42),
        );
        if (tab) {
          it.opened.window.openFileTab('thread:$thread', task);
          await tester.pumpAndSettle();
        }
        // In the centre to be deleted at all (task 395).
        expect(controller.centreTerminal, it.terminal.id);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(
          tester.getCenter(inside('window-left', find.text('bubble'))),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        if (asked) {
          it.opened.window.setHistoryDrawerOf(
            'thread:$thread',
            const HistoryDrawerPlace(full: true),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('session-end-yes')));
        } else {
          await tester.tap(find.byKey(const Key('row-remove-$id')));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        }
        await tester.pumpAndSettle();
        // Out of sight: the owner went elsewhere while codex deletes it.
        if (!inCentre) {
          await hostSays(tester, 'openSection', {'section': 'settings'});
          await tester.pumpAndSettle();
          expect(controller.centreTerminal, isNull);
        }
        void codexEnds() =>
            it.pty.say('\x1b]133;D;$status\x07\x1b]133;A\x07% \x1b]133;B\x07');
        if (!late) {
          codexEnds();
          await tester.pump(const Duration(seconds: 1));
          expect(conductor.shellTerminals, [
            it.terminal,
          ], reason: 'held until codex has answered');
        }
        helper.letGo('confirm_stop');
        await tester.pumpAndSettle();
        if (late) {
          codexEnds();
          await tester.pump(const Duration(seconds: 1));
        }
        helper.publish(snapshotJson());
        await tester.pumpAndSettle();

        expect(it.opened.consoles.world.removedThreads, [thread]);
        expect(conductor.shellTerminals, isEmpty);
        expect(controller.centreTerminal, isNull);
        expect(controller.holdsCodexWindow(it.terminal.shell.tty), isFalse);
        if (tab) {
          expect(
            it
                .opened
                .window
                .layout
                .fileTabs[projectPageKey(controller.centreProject!)]
                ?.shown,
            task,
          );
        } else if (inCentre) {
          expect(controller.centreProject, isNull);
          expect(controller.section, DashboardSection.overview);
        } else {
          expect(controller.centreProject, isNull);
          expect(controller.section, DashboardSection.settings);
        }
        // The closed terminal's shell is let go in its own time.
        await tester.pump(const Duration(seconds: 3));
        await conductor.releaseAll();
      });
    }

    // The review of task 637: codex saves no conversation before its name or
    // first turn, and the stop's 130 left a bare shell in the centre.
    for (final late in [false, true]) {
      testWidgets('deleting a codex window with no conversation yet, codex '
          'ending ${late ? 'after' : 'before'} the answer, closes its '
          'terminal and goes back', (tester) async {
        const id = 'process-codex-502-61-1';
        final it = await launchCodex(tester);
        final controller = it.opened.controller;
        final conductor = it.opened.consoles.conductor;
        runCodex(it.pty);
        helper
          ..reply('prepare_stop', {
            'id': 'challenge-1',
            'state': 'ready',
            'reason': null,
            'channel': 'local',
            'operation': 'graceful',
            'summary': {'process_count': 1, 'resident_bytes': 1024},
            'expires_at': '2026-08-24T09:01:00.000Z',
          })
          ..reply('confirm_stop', {
            'id': 'result-1',
            'operation': 'graceful',
            'state': 'completed',
            'reason': null,
            'exited': [
              {'pid': 4242, 'start_time': 1, 'uid': 501},
            ],
            'remaining': <Object?>[],
            'exclusions': <Object?>[],
            'signal_attempts': <Object?>[],
          })
          ..reply('set_session_tracking', {})
          ..hold('confirm_stop');
        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: id,
                vendor: 'codex',
                name: 'bubble',
                cwd: '~/work/panel',
                tty: it.terminal.shell.tty,
                own: true,
                state: 'waitingInput',
              ),
            ],
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(controller.centreTerminal, it.terminal.id);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(
          tester.getCenter(inside('window-left', find.text('bubble'))),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('row-remove-$id')));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
        Future<void> codexEnds() async {
          it.pty.say('\x1b]133;D;130\x07\x1b]133;A\x07% \x1b]133;B\x07');
          await tester.pump(const Duration(seconds: 1));
        }

        if (!late) await codexEnds();
        helper.letGo('confirm_stop');
        await tester.pumpAndSettle();
        if (late) await codexEnds();
        helper.publish(snapshotJson());
        await tester.pumpAndSettle();

        expect(it.opened.consoles.world.removedThreads, isEmpty);
        expect(conductor.shellTerminals, isEmpty);
        expect(controller.centreTerminal, isNull);
        expect(controller.centreProject, isNull);
        expect(controller.section, DashboardSection.overview);
        expect(controller.holdsCodexWindow(it.terminal.shell.tty), isFalse);
        await tester.pump(const Duration(seconds: 3));
        await conductor.releaseAll();
      });
    }

    // The review of task 583, finding 3: its row is the conversation's own
    // still, with no tty, and the terminal opened from it stayed.
    for (final leaves in [false, true]) {
      testWidgets('ending a conversation just opened, its window not seen '
          'yet${leaves ? ', codex leaving meanwhile' : ''}, closes its '
          'terminal and goes back', (tester) async {
        const thread = '01a174fc-989c-7ec3-8e47-77cae6358bc1';
        const folder = '~/work/panel';
        Map<String, Object?> snapshot() => snapshotJson(
          unloadedSessions: [
            {
              ...unloadedThreadJson(
                threadId: thread,
                name: 'bubble',
                cwd: folder,
                own: true,
              ),
              'conversation': {'key': 'codex:$thread', 'length': 1},
              'ready_to_end_at': '2026-08-24T08:11:00.000Z',
              'ending': {
                'outcome': 'offered',
                'at': '2026-08-24T08:11:00.000Z',
              },
            },
          ],
        );
        final gate = Completer<void>();
        final consoles = FakeConsoleWorld()..removalGate = gate.future;
        addTearDown(consoles.cleanUp);
        final opened = await openWindow(
          tester,
          helper,
          world: consoles,
          snapshot: snapshot(),
        );
        final controller = opened.controller;
        final conductor = opened.consoles.conductor
          ..codexDrafts.keep(thread, 'Check the build');
        tester
            .widget<CompactPanel>(find.byType(CompactPanel).first)
            .host
            .resumeThread(folder, thread);
        await tester.pumpAndSettle();
        final terminal = conductor.shellTerminals.single;
        for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        runCodex(consoles.ptys.last);
        opened.window.setHistoryDrawerOf(
          'thread:$thread',
          const HistoryDrawerPlace(full: true),
        );
        await tester.pumpAndSettle();
        expect(controller.centreTerminal, terminal.id);

        // A draft kept over the window's restart, on its way back and then
        // in codex's line, is not deleted with the conversation (round 2,
        // finding 1).
        bool drafted() => tester
            .widget<SessionEndCard>(find.byType(SessionEndCard))
            .ask
            .drafted;
        expect(drafted(), isTrue, reason: 'on its way back');
        conductor.codexDrafts.drop(thread);
        consoles.ptys.last.say('\x1b[2J\x1b[H› Check the build\r\n');
        helper.publish(snapshot());
        await tester.pumpAndSettle();
        expect(drafted(), isTrue, reason: "in codex's line");
        await tester.tap(find.byKey(const Key('session-end-yes')));
        await tester.pumpAndSettle();
        expect(consoles.removedThreads, isEmpty);
        // A list of codex's, or words that read as one (finding 3).
        consoles.ptys.last.say('\x1b[2J\x1b[H› 1. Check the build\r\n');
        helper.publish(snapshot());
        await tester.pumpAndSettle();
        expect(drafted(), isFalse);
        expect(find.textContaining('Codex shows a list'), findsOneWidget);
        await tester.tap(find.byKey(const Key('session-end-yes')));
        await tester.pumpAndSettle();
        expect(consoles.removedThreads, isEmpty);
        consoles.ptys.last.say(
          '\x1b[2J\x1b[H› \x1b[2mAsk Codex to do anything\x1b[0m\r\n',
        );
        helper.publish(snapshot());
        await tester.pumpAndSettle();
        expect(drafted(), isFalse);

        await tester.tap(find.byKey(const Key('session-end-yes')));
        await tester.pumpAndSettle();
        expect(consoles.removedThreads, [thread]);
        if (leaves) {
          consoles.ptys.last.say(
            '\x1b]133;D;0\x07\x1b]133;A\x07% \x1b]133;B\x07',
          );
          await tester.pump(const Duration(seconds: 1));
        }
        expect(conductor.shellTerminals, [
          terminal,
        ], reason: 'held until codex has answered');
        gate.complete();
        await tester.pumpAndSettle();

        expect(conductor.shellTerminals, isEmpty);
        expect(controller.centreTerminal, isNull);
        expect(controller.centreProject, isNull);
        expect(controller.section, DashboardSection.overview);
        expect(controller.holdsCodexWindow(terminal.shell.tty), isFalse);
        await tester.pump(const Duration(seconds: 3));
        await conductor.releaseAll();
      });
    }

    /// The owner's words of 2026-10-22, 22:43 and 22:50: codex's session in
    /// its own row, not under «Terminals», and its end closes the terminal
    /// and shows «Overview».
    testWidgets('stands as the row of codex, not of a terminal, and its end '
        'closes the terminal and shows the overview', (tester) async {
      final it = await launchCodex(tester);
      final controller = it.opened.controller;
      final tty = it.terminal.shell.tty!;
      runCodex(it.pty);
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'process-codex-502-61-1',
              vendor: 'codex',
              cwd: '~/work/panel',
              tty: tty,
            ),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(controller.terminalRows, isEmpty);
      expect(controller.centreTerminalTty, tty);
      expect(controller.windowTerminals, {tty});

      it.pty.say('\x1b]133;D;0\x07\x1b]133;A\x07% \x1b]133;B\x07');
      await tester.pump(const Duration(seconds: 1));

      expect(it.opened.consoles.conductor.shellTerminals, isEmpty);
      expect(controller.centreTerminal, isNull);
      expect(controller.section, DashboardSection.overview);
      await it.opened.consoles.conductor.releaseAll();
    });

    // Task 166: «при закрытии сессии открывай окно из стека».
    testWidgets("its end gives the centre back to what it showed before", (
      tester,
    ) async {
      final it = await launchCodex(tester);
      final controller = it.opened.controller;
      runCodex(it.pty);
      await tester.pump(const Duration(seconds: 1));
      await hostSays(tester, 'openSection', {'section': 'settings'});
      await tester.pump(const Duration(seconds: 1));
      await controlTab(tester);
      expect(controller.centreTerminal, it.terminal.id);

      it.pty.say('\x1b]133;D;0\x07\x1b]133;A\x07% \x1b]133;B\x07');
      await tester.pump(const Duration(seconds: 1));
      expect(it.opened.consoles.conductor.shellTerminals, isEmpty);
      expect(controller.centreTerminal, isNull);
      expect(controller.section, DashboardSection.settings);
      await it.opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('its list of agents is codex left too', (tester) async {
      final it = await launchCodex(tester);
      runCodex(it.pty);
      await tester.pump(const Duration(seconds: 1));
      expect(it.opened.consoles.conductor.shellTerminals, hasLength(1));

      it.pty.say(
        '\x1b[2J\x1b[H  Agent command center  Group: Project  g\r\n'
        '  › ○ panel                         Ready           2m ago\r\n'
        '\r\n  ? help  esc back  ↑/↓ move  enter open  n new\r\n',
      );
      // The look comes within 500 ms; the shell it let go has a second to
      // hang up.
      await tester.pump(const Duration(seconds: 2));

      expect(it.opened.consoles.conductor.shellTerminals, isEmpty);
      expect(it.opened.controller.section, DashboardSection.overview);
      await it.opened.consoles.conductor.releaseAll();
    });

    /// A start that failed says why on the screen: the terminal stays, and
    /// goes back to «Terminals» once no codex window stands on it.
    testWidgets('a codex that ended with an error leaves its terminal '
        'among the terminals', (tester) async {
      final it = await launchCodex(tester);
      runCodex(it.pty);
      it.pty.say(
        'Error: no thread\r\n'
        '\x1b]133;D;1\x07\x1b]133;A\x07% \x1b]133;B\x07',
      );
      await tester.pump(const Duration(seconds: 1));

      expect(it.opened.consoles.conductor.shellTerminals, [it.terminal]);
      expect(it.terminal.forCodex, isFalse);
      expect(it.opened.controller.centreTerminal, it.terminal.id);
      expect(it.opened.controller.terminalRows.map((row) => row.id), [
        it.terminal.id,
      ]);

      // codex run in it again is the owner's: its window hides the row, and
      // its end closes nothing.
      runCodex(it.pty);
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'process-codex-502-62-1',
              vendor: 'codex',
              cwd: '~/work/panel',
              tty: it.terminal.shell.tty,
            ),
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(it.opened.controller.terminalRows, isEmpty);
      it.pty.say('\x1b]133;D;0\x07\x1b]133;A\x07% \x1b]133;B\x07');
      helper.publish(snapshotJson());
      await tester.pump(const Duration(seconds: 1));
      expect(it.opened.consoles.conductor.shellTerminals, [it.terminal]);
      expect(it.opened.controller.terminalRows, hasLength(1));
      await it.opened.consoles.conductor.releaseAll();
    });
  });

  /// The owner's words of 2026-10-22, 18:49: a press on a codex window in a
  /// terminal of the window did nothing, and a conversation's row pressed
  /// again before the helper saw its window opened a terminal each time.
  testWidgets('a codex row shows its terminal of the window, and its '
      'conversation pressed again shows the one resuming it', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    final terminals = opened.consoles.conductor;
    const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';

    side.host.resumeThread('~', thread);
    await tester.pumpAndSettle();
    final resuming = terminals.shellTerminals.single;
    side.host.newTerminal();
    await tester.pumpAndSettle();
    expect(opened.controller.centreTerminal, isNot(resuming.id));
    side.host.resumeThread('~', thread);
    await tester.pumpAndSettle();

    expect(terminals.shellTerminals, hasLength(2));
    expect(opened.controller.centreTerminal, resuming.id);

    for (var turn = 0; turn < 10 && resuming.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    side.host.newTerminal();
    await tester.pumpAndSettle();
    expect(await side.host.activateTerminal(resuming.shell.tty!), isTrue);
    expect(opened.controller.centreTerminal, resuming.id);
    await terminals.releaseAll();
  });

  /// `codex resume` that failed is over: waking the conversation again runs
  /// it again, in the same terminal, and a press on its row in one of its
  /// own (task 480).
  testWidgets('a codex resume that ended with an error is tried again', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';
    const run = '\x05\x15codex resume $thread\r';
    final folder = Directory.systemTemp.resolveSymbolicLinksSync();
    final terminal = terminals.wakeTerminal(folder, thread)!;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final pty = world.ptys.last..say('\x1b]133;A\x07% \x1b]133;B\x07');
    await tester.pump(const Duration(seconds: 1));
    int runs() => pty.written.where((each) => each == run).length;
    void fail() => pty.say(
      '\r\n\x1b]133;C\x07Error: no server\r\n'
      '\x1b]133;D;1\x07\x1b]133;A\x07% \x1b]133;B\x07',
    );
    expect(runs(), 1);

    for (final attempt in [2, 3]) {
      fail();
      await tester.pump(const Duration(seconds: 1));
      expect(terminal.forCodex, isFalse);
      expect(terminals.wakeTerminal(folder, thread), same(terminal));
      await tester.pump(const Duration(seconds: 1));
      expect(runs(), attempt);
      expect(terminal.forCodex, isTrue, reason: 'the end was the last one');
      expect(terminals.shellTerminals, [terminal]);
    }

    fail();
    await tester.pump(const Duration(seconds: 1));
    tester
        .widget<CompactPanel>(find.byType(CompactPanel).first)
        .host
        .resumeThread(folder, thread);
    await tester.pumpAndSettle();
    expect(terminals.shellTerminals, hasLength(2));
    await terminals.releaseAll();
  });

  /// The owner opens the terminal where a wake failed and types in it: the
  /// next wake clears no line of theirs (task 480, the second review,
  /// finding 3).
  testWidgets('a codex resume is not tried again over a line being typed', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';
    final folder = Directory.systemTemp.resolveSymbolicLinksSync();
    final terminal = terminals.wakeTerminal(folder, thread)!;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final pty = world.ptys.last..say('\x1b]133;A\x07% \x1b]133;B\x07');
    await tester.pump(const Duration(seconds: 1));
    pty.say(
      '\r\n\x1b]133;C\x07Error: no server\r\n'
      '\x1b]133;D;1\x07\x1b]133;A\x07% \x1b]133;B\x07git st',
    );
    await tester.pump(const Duration(seconds: 1));
    expect(terminal.shell.input, 'git st');
    final written = pty.written.length;

    expect(terminals.wakeTerminal(folder, thread), isNot(same(terminal)));
    await tester.pump(const Duration(seconds: 1));
    expect(pty.written, hasLength(written));
    expect(terminals.shellTerminals, hasLength(2));
    await terminals.releaseAll();
  });

  /// A terminal opened from a conversation's row, and `/new` in it while the
  /// conversation works: codex goes on with it at its server, the helper
  /// gives it a row of its own, and the panel shows that row. A press on it
  /// opens a terminal of its own, the first one being on another
  /// conversation (task 450, the first review, finding 1).
  testWidgets('a codex conversation left at work by the terminal that '
      'resumed it has its row, and a press on it opens another', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    final terminals = opened.consoles.conductor;
    const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';
    side.host.resumeThread('~', thread);
    await tester.pumpAndSettle();
    final first = terminals.shellTerminals.single;
    for (var turn = 0; turn < 10 && first.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    Map<String, Object?> window({String? threadId}) => agentSessionJson(
      id: 'window',
      name: 'kj',
      tty: first.shell.tty!,
      threadId: threadId,
    );
    final own = agentSessionJson(
      id: 'own',
      name: 'left',
      pid: null,
      threadId: thread,
    );
    Future<List<String>> rows(List<Map<String, Object?>> agents) async {
      helper.publish(snapshotJson(agents: agents));
      await tester.pump(const Duration(seconds: 1));
      return [for (final row in opened.controller.agentRows) row.id];
    }

    // Till the helper names the window's conversation, they are one row.
    expect(await rows([window(), own]), ['window']);
    expect(await rows([window(threadId: thread)]), ['window']);
    expect(first.resumed, thread);

    expect(await rows([window(), own]), unorderedEquals(['window', 'own']));
    expect(first.resumed, isNull);
    expect(first.threadSeen, isNull);
    side.host.resumeThread('~', thread);
    await tester.pump(const Duration(seconds: 1));
    expect(terminals.shellTerminals, hasLength(2));
    expect(opened.controller.centreTerminal, terminals.shellTerminals.last.id);

    var released = false;
    unawaited(terminals.releaseAll().then((_) => released = true));
    for (var turn = 0; turn < 50 && !released; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(released, isTrue);
  });

  /// The owner's word of 2026-10-24: «активная сессия - codex. я нажимаю на
  /// сессию development и получаю Обзор». The console came up and went in
  /// the same millisecond: shown by the conductor before the controller
  /// heard of it, it was hidden by a window that, asked anything in between,
  /// still thought the centre a terminal's. So the controller is told
  /// first: whenever the conductor shows a console, the centre holds it.
  for (final codex in [true, false]) {
    testWidgets('a press on a conversation over '
        '${codex ? 'codex\'s' : 'a'} terminal tells the centre before the '
        'console shows', (tester) async {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world,
      );
      final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
      final terminals = opened.consoles.conductor;
      const job = '975e0f1b';
      // A console's cursor blinks: settling would wait for ever.
      Future<void> settle() async {
        for (var turn = 0; turn < 5; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await side.host.openConsole(job);
      await settle();
      final tty = await ttyIn(tester, terminals.shown!);
      Future<void> leave() async {
        if (codex) {
          side.host.resumeThread('~', '01a163dc-9f7e-7c63-b187-b82275ddc239');
        } else {
          side.host.newTerminal();
        }
        await settle();
        expect(opened.controller.centreTerminal, isNotNull);
      }

      final shownWithout = <String>[];
      void watch() {
        if (terminals.shown?.job case final shown?
            when opened.controller.centreJob != shown) {
          shownWithout.add(shown);
        }
      }

      terminals.addListener(watch);
      addTearDown(() => terminals.removeListener(watch));
      // A press on the row of a conversation in the app's console, and the
      // way a banner and a raised terminal take.
      for (final press in [
        () => side.host.activateTerminal(tty, job: job),
        () => side.host.openConsole(job),
      ]) {
        await leave();
        await press();
        await settle();

        expect(shownWithout, isEmpty);
        expect(opened.controller.centreTerminal, isNull);
        expect(opened.controller.centreJob, job);
        expect(terminals.shown?.job, job);
      }
      await hostAsks(tester, 'beforeQuit');
    });
  }

  /// Control-Tab goes back to what the centre showed before, and letting
  /// Control go makes that the latest: the owner's word of 2026-10-24,
  /// «нужно сделать переключение сессий по Ctrl-Tab», and his choice of the
  /// recent ones first.
  testWidgets('Control-Tab turns the centre to the terminal shown before', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    Future<void> settle() async {
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (var opening = 0; opening < 3; opening++) {
      await hostSays(tester, 'newTerminal', {});
    }
    await settle();
    final [first, second, third] = terminals.shellTerminals;
    expect(opened.controller.centreTerminal, third.id);

    Future<void> turn() async {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'macos',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab, platform: 'macos');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab, platform: 'macos');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'macos',
      );
      await settle();
    }

    // Three, so that the order is not merely a circle.
    await turn();
    expect(opened.controller.centreTerminal, second.id);
    await turn();
    expect(opened.controller.centreTerminal, third.id, reason: 'and back');
    expect(first.id, isNot(third.id));
    await terminals.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// A section's page is a stop of Control-Tab too, on the file open over
  /// it: «пусть страницы разделов тоже входят» (the owner, task 166). The
  /// page itself and the file over it are two stops (task 293).
  testWidgets("Control-Tab goes between a terminal and a section's page", (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    final controller = opened.controller;
    await hostSays(tester, 'newTerminal', {});
    for (var turn = 0; turn < 5; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final [terminal] = terminals.shellTerminals;
    await hostSays(tester, 'openSection', {'section': 'settings'});
    await tester.pump();
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.settings);
    // A file open over the page comes back with it, as ⌘, would not bring
    // it (the review of task 166: no case had one).
    final page = pageFilesKey(DashboardSection.settings);
    const file = '/nowhere/workflow-standard.md';
    opened.window.openFileTab(page, file);
    await tester.pump();

    // The page itself, shown before the file, is the stop before it.
    await controlTab(tester);
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.settings);
    expect(opened.window.layout.fileTabs[page]?.shown, isNull);
    await controlTab(tester);
    expect(opened.window.layout.fileTabs[page]?.shown, file);
    // The terminal, never shown, after them.
    await controlTab(tester, presses: 2);
    expect(controller.centreTerminal, terminal.id);
    await controlTab(tester);
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.settings);
    expect(opened.window.layout.fileTabs[page]?.shown, file);
    await terminals.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// Task 41: a project's page is a stop of Control-Tab; since task 293 on
  /// each of its tabs, and with no close.
  testWidgets("Control-Tab goes between a terminal and a project's page "
      'and its tabs; the page has no close', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final room = Directory.systemTemp.createTempSync('saqlume-project');
    addTearDown(() => room.deleteSync(recursive: true));
    final folder = room.path;
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    final controller = opened.controller;
    await hostSays(tester, 'newTerminal', {});
    for (var turn = 0; turn < 5; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final [terminal] = terminals.shellTerminals;
    controller.showProject(folder);
    await tester.pump();
    const file = '/nowhere/notes.md';
    opened.window.openFileTab(projectPageKey(folder), file);
    await tester.pump();
    // «у таба страницы проекта убрать крестик - страницу проекта нельзя
    // закрыть» (the owner, task 293).
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('file-tab-page')),
        matching: find.byType(BlockAction),
      ),
      findsNothing,
    );

    // The project itself, then the file over it: two stops (task 293).
    await controlTab(tester);
    expect(controller.centreProject, folder);
    expect(
      opened.window.layout.fileTabs[projectPageKey(folder)]?.shown,
      isNull,
    );
    await controlTab(tester, presses: 2);
    expect(controller.centreTerminal, terminal.id);
    await controlTab(tester);
    expect(controller.centreTerminal, isNull);
    expect(controller.centreProject, folder);
    expect(
      opened.window.layout.fileTabs[projectPageKey(folder)]?.shown,
      isNull,
    );
    await controlTab(tester, presses: 2);
    expect(controller.centreProject, folder);
    expect(opened.window.layout.fileTabs[projectPageKey(folder)]?.shown, file);
    await terminals.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// Task 532: the tabs of a project's page are stops of their own.
  testWidgets("Control-Tab goes through the tabs of a project's page", (
    tester,
  ) async {
    final room = Directory.systemTemp.createTempSync('saqlume-project');
    addTearDown(() => room.deleteSync(recursive: true));
    Directory('${room.path}/.saqlume/tracker').createSync(recursive: true);
    final folder = room.path;
    helper.reply('tracker_list', {
      'project': folder,
      'exists': true,
      'revision': 1,
      'items': <Object?>[],
      'aliases': <String, Object?>{},
      'notes': null,
    });
    final opened = await openWindow(tester, helper, snapshot: snapshotJson());
    final controller = opened.controller;
    final window = opened.window;
    ProjectPageTab tab() => window.layout.projectPageOf(folder).tab;
    Future<void> show(ProjectPageTab tab) async {
      window.changeProjectPage(folder, (page) => page.copyWith(tab: tab));
      await tester.pump();
    }

    controller.openSection(DashboardSection.settings);
    await tester.pump();
    controller.showProject(folder);
    await tester.pump();
    await show(ProjectPageTab.analytics);
    await show(ProjectPageTab.working);

    await controlTab(tester);
    expect(
      (controller.centreProject, tab()),
      (folder, ProjectPageTab.analytics),
    );
    await controlTab(tester, presses: 2);
    expect((controller.centreProject, tab()), (folder, ProjectPageTab.project));
    await controlTab(tester, presses: 3);
    expect(controller.centreProject, isNull);
    expect(controller.section, DashboardSection.settings);
    // Back to the tab left, not to the page's first.
    await controlTab(tester);
    expect((controller.centreProject, tab()), (folder, ProjectPageTab.project));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// Task 293: «между вкладками на одной странице переключаться по
  /// Ctrl-Tab нельзя. надо сделать». A session's Console, its
  /// Conversation and each file beside them are stops of their own.
  group("Control-Tab through a session's tabs", () {
    const a = 'job:aaaa0001';
    const b = 'job:bbbb0002';
    late Directory room;
    late String notes;

    setUp(() {
      room = Directory.systemTemp.createTempSync('saqlume-session-tabs');
      notes = '${room.path}/notes.md';
      File(notes).writeAsStringSync('# Notes\n');
    });
    tearDown(() => room.deleteSync(recursive: true));

    Future<WindowCase> openOn(WidgetTester tester, WindowLayout layout) async {
      final opened = await openWindow(
        tester,
        helper,
        layout: layout,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(name: 'a', vendor: 'claude', jobId: 'aaaa0001'),
            agentSessionJson(
              id: 'session-2',
              name: 'b',
              vendor: 'claude',
              jobId: 'bbbb0002',
            ),
          ],
        ),
        world: FakeConsoleWorld()
          ..folders['aaaa0001'] = room.path
          ..folders['bbbb0002'] = room.path
          ..leavesOnWrite = {'\x1a'},
      );
      await tester.pumpAndSettle();
      return opened;
    }

    void showConversation(WindowCase opened, String key, {bool full = true}) =>
        opened.window.setHistoryDrawerOf(
          key,
          opened.window.layout.historyDrawerOf(key).copyWith(full: full),
        );

    testWidgets('goes back from a file to the Console beside it, and on', (
      tester,
    ) async {
      final opened = await openOn(
        tester,
        WindowLayout.initial
            .showing(DashboardSection.overview, job: 'aaaa0001')
            .withFileOpened(a, notes)
            .withFileShown(a, null),
      );
      opened.window.showFileTab(a, notes);
      await tester.pumpAndSettle();

      await controlTab(tester);
      expect(opened.controller.centreJob, 'aaaa0001');
      expect(opened.window.layout.fileTabs[a]?.shown, isNull);
      expect(opened.window.layout.historyDrawerOf(a).full, isFalse);
      await controlTab(tester);
      expect(opened.window.layout.fileTabs[a]?.shown, notes);
      // Two presses: the Conversation, never shown, comes last.
      await controlTab(tester, presses: 2);
      expect(opened.controller.centreJob, 'aaaa0001');
      expect(opened.window.layout.fileTabs[a]?.shown, isNull);
      expect(opened.window.layout.historyDrawerOf(a).full, isTrue);
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The owner on 2026-12-17: «общая проблема - меню не закрывается при
    // Ctrl-Tab», nor for ⌘1 to ⌘3: the centre goes to another place, and the
    // menu of the one before it stays over it.
    testWidgets('closes a menu open over the window, and so do the keys of '
        'the pages', (tester) async {
      final opened = await openOn(
        tester,
        WindowLayout.initial
            .showing(DashboardSection.overview, job: 'aaaa0001')
            .withFileOpened(a, notes)
            .withFileShown(a, null),
      );
      opened.window.showFileTab(a, notes);
      await tester.pumpAndSettle();
      final ofTab = find.text('Show in Finder');
      final ofBar = find.byKey(const ValueKey('status-bar-item-limits'));
      Future<void> menuOf(Finder anchor, Finder item) async {
        await tester.tap(anchor, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        expect(item, findsOneWidget);
      }

      final tab = find.text('notes.md').first;
      final bar = find.byKey(const ValueKey('window-status-bar'));

      await menuOf(tab, ofTab);
      await controlTab(tester);
      expect(opened.window.layout.fileTabs[a]?.shown, isNull);
      expect(ofTab, findsNothing);

      // A menu of another part of the window, from the same keys.
      await menuOf(bar, ofBar);
      await controlTab(tester);
      expect(opened.window.layout.fileTabs[a]?.shown, notes);
      expect(ofBar, findsNothing);

      await menuOf(bar, ofBar);
      await hostSays(tester, 'openSection', {
        'section': 'settings',
        'by': 'viewMenu',
      });
      await tester.pumpAndSettle();
      expect(opened.controller.section, DashboardSection.settings);
      expect(ofBar, findsNothing);
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 293: a file's tab reached by Control-Tab keeps the
    // Conversation under it, as a press on the tab does.
    testWidgets('from the Conversation to a file, which closed shows the '
        'Conversation again', (tester) async {
      final opened = await openOn(
        tester,
        WindowLayout.initial
            .showing(DashboardSection.overview, job: 'aaaa0001')
            .withFileOpened(a, notes),
      );
      opened.window.showFileTab(a, null);
      showConversation(opened, a);
      await tester.pumpAndSettle();

      await controlTab(tester);
      expect(opened.window.layout.fileTabs[a]?.shown, notes);
      opened.window.closeFileTab(a, notes);
      await tester.pumpAndSettle();
      expect(opened.window.layout.historyDrawerOf(a).full, isTrue);
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 293: the panel names the new session before the
    // centre shows it, and the tab of the one it leaves went to it.
    testWidgets('from one session to another keeps each on its own tab', (
      tester,
    ) async {
      final opened = await openOn(
        tester,
        WindowLayout.initial.showing(
          DashboardSection.overview,
          job: 'aaaa0001',
        ),
      );
      await hostOpensConsole(tester, 'bbbb0002');
      await tester.pumpAndSettle();
      showConversation(opened, b);
      await tester.pumpAndSettle();
      // Back to the first: its Console, not the Conversation of the second.
      await hostOpensConsole(tester, 'aaaa0001');
      await tester.pumpAndSettle();
      expect(opened.controller.centreJob, 'aaaa0001');
      expect(opened.window.layout.historyDrawerOf(a).full, isFalse);

      await controlTab(tester);
      expect(opened.controller.centreJob, 'bbbb0002');
      expect(opened.window.layout.historyDrawerOf(b).full, isTrue);
      await controlTab(tester);
      expect(opened.controller.centreJob, 'aaaa0001');
      expect(opened.window.layout.historyDrawerOf(a).full, isFalse);
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // Task 380: «при переключении между Беседами по Ctrl-Tab теряется фокус
    // и надо заново в поле промпта» (the owner, 2026-12-16). The prompt is
    // built again in the other session's console, its node keeping the
    // keys: the field held them, Command-V pasted, but the Mac's typing
    // went nowhere till a press in it. So by a press on the row as by
    // Control-Tab.
    testWidgets("from one session's Conversation to another's, the keys go "
        "to the prompt there", (tester) async {
      final opened = await openOn(
        tester,
        WindowLayout.initial.showing(
          DashboardSection.overview,
          job: 'aaaa0001',
        ),
      );
      String? keys() => FocusManager.instance.primaryFocus?.debugLabel;
      final field = find.byKey(const ValueKey('conversation-prompt-field'));
      // The block the field draws where the letters go: none without a
      // place for them, though the field holds the keys. «фокус сораняется,
      // но курсора в поле промпта нет» (the owner, task 380).
      // And within the field: a draft longer than the field is shown at
      // its cursor, not at its first lines.
      bool caretShown() {
        final editable = tester
            .state<EditableTextState>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .renderEditable;
        final painter = editable.foregroundPainter;
        if (painter is! ConsoleCaretPainter) return false;
        final block = painter.blockOf(editable);
        return block != null &&
            block.rect.top >= 0 &&
            block.rect.bottom <= editable.size.height + 0.5;
      }

      TextEditingController controller() => tester
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .controller;

      // Typed as the Mac types: through the system's text input, which the
      // field holds only while it is connected to it.
      Future<void> typed(String words) async {
        expect(keys(), 'conversation-prompt');
        expect(caretShown(), isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        tester.testTextInput.enterText(words);
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(
                find.descendant(of: field, matching: find.byType(EditableText)),
              )
              .controller
              .text,
          words,
        );
      }

      showConversation(opened, a);
      await tester.pumpAndSettle();
      await typed('on a');
      // The second opens on its Conversation: its Console is no stop yet.
      showConversation(opened, b);
      await hostOpensConsole(tester, 'bbbb0002');
      await tester.pumpAndSettle();
      expect(opened.window.layout.historyDrawerOf(b).full, isTrue);
      await typed('to b');

      await controlTab(tester);
      expect(opened.controller.centreJob, 'aaaa0001');
      expect(opened.window.layout.historyDrawerOf(a).full, isTrue);
      await typed('to a');
      // The cursor left inside the words stays where it was.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'to a',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();
      await controlTab(tester);
      expect(opened.controller.centreJob, 'bbbb0002');
      // A draft longer than the field, its cursor at its last line.
      await typed(
        [for (var line = 1; line <= 30; line++) 'line $line'].join('\n'),
      );
      await controlTab(tester);
      expect(opened.controller.centreJob, 'aaaa0001');
      expect(controller().selection, const TextSelection.collapsed(offset: 2));
      expect(caretShown(), isTrue);
      await controlTab(tester);
      expect(opened.controller.centreJob, 'bbbb0002');
      await typed('to b again');
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 293: ⌘1 to ⌘3 go back to the session, on the tab
    // it shows by then, the one they left closed meanwhile.
    testWidgets('⌘1 goes back to the session whose tab it left has closed', (
      tester,
    ) async {
      final opened = await openOn(
        tester,
        WindowLayout.initial
            .showing(DashboardSection.overview, job: 'aaaa0001')
            .withFileOpened(a, notes),
      );
      expect(opened.window.layout.fileTabs[a]?.shown, notes);
      Future<void> key() async {
        await hostSays(tester, 'openSection', {
          'section': 'overview',
          'by': 'viewMenu',
        });
        await tester.pumpAndSettle();
      }

      await key();
      expect(opened.controller.centreJob, isNull);
      opened.window.closeFileTab(a, notes);
      await tester.pumpAndSettle();
      await key();
      expect(opened.controller.centreJob, 'aaaa0001');
      expect(opened.window.layout.fileTabs[a], isNull);

      // A tab still open but no longer shown: back on the one shown.
      opened.window.openFileTab(a, notes);
      await tester.pumpAndSettle();
      await key();
      expect(opened.controller.centreJob, isNull);
      opened.window.showFileTab(a, null);
      await tester.pumpAndSettle();
      await key();
      expect(opened.controller.centreJob, 'aaaa0001');
      expect(opened.window.layout.fileTabs[a]?.shown, isNull);
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  /// Control held past a moment after Control-Tab shows the whole round:
  /// «можем по какому-то сочетанию клавиш показывать весь стек?» (the owner,
  /// task 166), and his choice of a list under the held Control, as ⌘Tab.
  group("Control-Tab's list", () {
    Future<(WindowCase, List<ShellTerminal>)> openThree(
      WidgetTester tester, {
      FakeConsoleWorld? world,
    }) async {
      world ??= FakeConsoleWorld();
      addTearDown(world.cleanUp);
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world,
      );
      for (var opening = 0; opening < 3; opening++) {
        await hostSays(tester, 'newTerminal', {});
      }
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return (opened, opened.consoles.conductor.shellTerminals);
    }

    Future<void> control(WidgetTester tester, {required bool down}) => down
        ? tester.sendKeyDownEvent(
            LogicalKeyboardKey.controlLeft,
            platform: 'macos',
          )
        : tester.sendKeyUpEvent(
            LogicalKeyboardKey.controlLeft,
            platform: 'macos',
          );

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(key, platform: 'macos');
      await tester.sendKeyUpEvent(key, platform: 'macos');
      await tester.pump();
    }

    // The second review of task 166: a row closed between the press and the
    // release gave its place, and the press, to the row after it.
    testWidgets('a press on a row that closes under it picks nothing', (
      tester,
    ) async {
      final (opened, [first, second, _]) = await openThree(tester);
      final controller = opened.controller;
      await control(tester, down: true);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 250));
      expect(controller.centreTerminal, second.id);
      // The rows: the third, the second, the first, the Overview.
      final pressing = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('switcher-row-2'))),
      );
      await tester.pump();
      opened.consoles.conductor.closeTerminal(first.id);
      await tester.pump();
      await pressing.up();
      await tester.pump();
      expect(controller.centreTerminal, second.id);
      expect(find.byType(StopSwitcher), findsOneWidget);
      await control(tester, down: false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The third review of task 166: a terminal whose session the owner did
    // not watch when a round began lost its place in the order, and once
    // he watched it again the next Control-Tab went past it; one he
    // stopped watching while the list stood kept a row that took no press.
    for (final when in ['when a round begins', 'while the list stands']) {
      testWidgets('a terminal whose session goes unwatched $when is passed '
          'by and keeps its place', (tester) async {
        final (opened, [first, second, third]) = await openThree(tester);
        final controller = opened.controller;
        final unwatched = when == 'when a round begins' ? second : first;
        for (var turn = 0; turn < 10 && unwatched.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        final row = agentSessionJson(
          id: 'session-unwatched',
          name: 'kj',
          tty: unwatched.shell.tty!,
        );
        Future<void> watch({required bool muted}) async {
          helper.publish(
            snapshotJson(
              agents: [row],
              settings: settingsJson(
                mutedSessions: [if (muted) 'session-unwatched'],
              ),
            ),
          );
          for (var turn = 0; turn < 5; turn++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        StopSwitcher switcher() =>
            tester.widget<StopSwitcher>(find.byType(StopSwitcher));
        if (when == 'when a round begins') {
          await watch(muted: true);
          await control(tester, down: true);
          await press(tester, LogicalKeyboardKey.tab);
          await tester.pump(const Duration(milliseconds: 300));
          expect(controller.centreTerminal, first.id);
          // The third, the first, the Overview.
          expect(switcher().rows, hasLength(3));
          await press(tester, LogicalKeyboardKey.escape);
          await control(tester, down: false);
          await tester.pump();
          expect(controller.centreTerminal, third.id);
          await watch(muted: false);
          await controlTab(tester);
          expect(controller.centreTerminal, second.id);
        } else {
          await control(tester, down: true);
          await press(tester, LogicalKeyboardKey.tab);
          await tester.pump(const Duration(milliseconds: 300));
          expect(controller.centreTerminal, second.id);
          // The third, the second, the first, the Overview.
          expect(switcher().rows, hasLength(4));
          await watch(muted: true);
          expect(switcher().rows, hasLength(3));
          expect(switcher().at, 1);
          await control(tester, down: false);
          await tester.pump();
          expect(controller.centreTerminal, second.id);
          await watch(muted: false);
          // The second, the third, the first: the first kept its place.
          await control(tester, down: true);
          await press(tester, LogicalKeyboardKey.tab);
          await press(tester, LogicalKeyboardKey.tab);
          await control(tester, down: false);
          await tester.pump();
          expect(controller.centreTerminal, first.id);
        }
        var released = false;
        unawaited(
          opened.consoles.conductor.releaseAll().then((_) => released = true),
        );
        for (var turn = 0; turn < 50 && !released; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(released, isTrue);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    // The fourth review of task 166: the terminal a round began on, its
    // session unwatched and watched again while the list stood, was
    // forgotten, and Esc left the centre on the one the round had reached;
    // a round begun over an unwatched terminal had nowhere to go back to.
    for (final when in ['during the round', 'before the round']) {
      testWidgets('Esc goes back to a terminal unwatched $when', (
        tester,
      ) async {
        final (opened, [_, second, third]) = await openThree(tester);
        final controller = opened.controller;
        for (var turn = 0; turn < 10 && third.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        final row = agentSessionJson(
          id: 'session-unwatched',
          name: 'kj',
          tty: third.shell.tty!,
        );
        Future<void> watch({required bool muted}) async {
          helper.publish(
            snapshotJson(
              agents: [row],
              settings: settingsJson(
                mutedSessions: [if (muted) 'session-unwatched'],
              ),
            ),
          );
          for (var turn = 0; turn < 5; turn++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        expect(controller.centreTerminal, third.id);
        if (when == 'before the round') await watch(muted: true);
        await control(tester, down: true);
        await press(tester, LogicalKeyboardKey.tab);
        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.centreTerminal, second.id);
        expect(find.byType(StopSwitcher), findsOneWidget);
        if (when == 'during the round') {
          await watch(muted: true);
          await watch(muted: false);
        }
        await press(tester, LogicalKeyboardKey.escape);
        expect(find.byType(StopSwitcher), findsNothing);
        expect(controller.centreTerminal, third.id);
        await control(tester, down: false);
        await tester.pump();
        expect(controller.centreTerminal, third.id);
        var released = false;
        unawaited(
          opened.consoles.conductor.releaseAll().then((_) => released = true),
        );
        for (var turn = 0; turn < 50 && !released; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(released, isTrue);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    // The review of task 166: the wait of a round let go at once must not
    // bring the list into the next one before its own wait is out.
    testWidgets("a quick round's wait brings no list into the next round", (
      tester,
    ) async {
      final (opened, _) = await openThree(tester);
      await control(tester, down: true);
      await press(tester, LogicalKeyboardKey.tab);
      await control(tester, down: false);
      await tester.pump(const Duration(milliseconds: 100));

      await control(tester, down: true);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byType(StopSwitcher), findsNothing, reason: 'not yet');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(StopSwitcher), findsOneWidget);
      await control(tester, down: false);
      await tester.pump();
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 166: the window's watch over the keys said it had
    // the arrows and Esc, and Flutter gave them to the terminal all the
    // same, `\x1B[1;5B` and `\x1B[27;5;27~` typed into its shell.
    testWidgets('the arrows and Esc over the list go to no terminal', (
      tester,
    ) async {
      final world = FakeConsoleWorld();
      final (opened, [_, second, third]) = await openThree(
        tester,
        world: world,
      );
      await control(tester, down: true);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(StopSwitcher), findsOneWidget);
      expect(opened.controller.centreTerminal, second.id);
      List<String> typed() => [
        for (final pty in world.ptys) pty.written.join(),
      ];
      final before = typed();

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(tester.widget<StopSwitcher>(find.byType(StopSwitcher)).at, 2);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(StopSwitcher), findsNothing);
      expect(opened.controller.centreTerminal, third.id);
      expect(typed(), before);
      await control(tester, down: false);
      await tester.pump();
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 166: a terminal closed while the list stood stayed
    // in the round, and the next Tab stood still on it.
    testWidgets('a stop closed in the middle of a round leaves it', (
      tester,
    ) async {
      final (opened, [first, second, _]) = await openThree(tester);
      final controller = opened.controller;
      await control(tester, down: true);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 250));
      expect(controller.centreTerminal, second.id);
      expect(
        tester.widget<StopSwitcher>(find.byType(StopSwitcher)).rows,
        hasLength(4),
      );

      opened.consoles.conductor.closeTerminal(first.id);
      await tester.pump();
      final list = tester.widget<StopSwitcher>(find.byType(StopSwitcher));
      expect(list.rows, hasLength(3));
      expect(list.at, 1, reason: 'still on the terminal it stood on');

      await press(tester, LogicalKeyboardKey.tab);
      expect(controller.centreTerminal, isNull);
      expect(controller.section, DashboardSection.overview);
      await control(tester, down: false);
      await tester.pump();
      // The closed terminal's shell goes on the clock.
      await tester.pump(const Duration(seconds: 2));
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a quick Control-Tab does not show it; Control held does, '
        'and Tab and the arrow walk it', (tester) async {
      final (opened, [first, second, third]) = await openThree(tester);
      final controller = opened.controller;
      expect(controller.centreTerminal, third.id);

      await controlTab(tester);
      expect(find.byType(StopSwitcher), findsNothing);
      expect(controller.centreTerminal, second.id);

      await control(tester, down: true);
      await press(tester, LogicalKeyboardKey.tab);
      expect(controller.centreTerminal, third.id);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(StopSwitcher), findsNothing, reason: 'not yet');
      await tester.pump(const Duration(milliseconds: 150));
      final list = tester.widget<StopSwitcher>(find.byType(StopSwitcher));
      // The three terminals and the Overview the centre showed first.
      expect(list.rows, hasLength(4));
      // In the panel's small type, and as wide as its names rather than
      // nearly the screen: the owner at task 166's trial, «панель
      // растягивается почти на всю ширину экрана, хотя тексты в ней гораздо
      // уже», «размер шрифта надо уменьшить - сделай как в других панелях».
      final small = Theme.of(tester.element(find.byType(StopSwitcher)))
          .textTheme
          .bodySmall!
          .fontSize;
      for (final text in tester.widgetList<RichText>(
        find.descendant(
          of: find.byType(StopSwitcher),
          matching: find.byType(RichText),
        ),
      )) {
        expect(text.text.style?.fontSize, small, reason: '${text.text}');
      }
      // Each name in the middle of its row, the framed one too: the frame
      // let its row shrink to its words and stand them at the top, «сейчас
      // выделенный ряд уходит наверх» (the owner at task 166's trial).
      final middles = [
        for (var index = 0; index < list.rows.length; index++)
          tester
              .getCenter(
                find
                    .descendant(
                      of: find.byKey(ValueKey('switcher-row-$index')),
                      matching: find.byType(Text),
                    )
                    .first,
              )
              .dy,
      ];
      for (var index = 1; index < middles.length; index++) {
        expect(
          middles[index] - middles[index - 1],
          moreOrLessEquals(StopSwitcher.rowHeight),
          reason: 'rows ${index - 1} and $index, the framed one 1',
        );
      }
      final card = find
          .descendant(
            of: find.byType(StopSwitcher),
            matching: find.byType(Material),
          )
          .first;
      final names = find.descendant(
        of: find.byType(StopSwitcher),
        matching: find.text('Overview'),
      );
      expect(
        tester.getSize(card).width,
        lessThan(tester.getSize(names).width + 120),
        reason: 'the widest name, its sign and the air around it',
      );
      expect(list.at, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('switcher-here')),
          matching: find.byKey(const ValueKey('switcher-row-1')),
        ),
        findsOneWidget,
      );

      await press(tester, LogicalKeyboardKey.tab);
      expect(controller.centreTerminal, first.id);
      expect(tester.widget<StopSwitcher>(find.byType(StopSwitcher)).at, 2);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(controller.centreTerminal, isNull, reason: 'the Overview');
      expect(tester.widget<StopSwitcher>(find.byType(StopSwitcher)).at, 3);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(controller.centreTerminal, third.id);
      expect(tester.widget<StopSwitcher>(find.byType(StopSwitcher)).at, 1);

      await control(tester, down: false);
      await tester.pump();
      expect(find.byType(StopSwitcher), findsNothing);
      expect(controller.centreTerminal, third.id);
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('Esc ends the round where it began; a press on a row shows '
        'it', (tester) async {
      final (opened, [first, second, third]) = await openThree(tester);
      final controller = opened.controller;

      await control(tester, down: true);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.centreTerminal, first.id);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(StopSwitcher), findsNothing);
      expect(controller.centreTerminal, third.id);
      await control(tester, down: false);
      await tester.pump();
      expect(controller.centreTerminal, third.id);

      await control(tester, down: true);
      await press(tester, LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('switcher-row-2')));
      await tester.pump();
      expect(find.byType(StopSwitcher), findsNothing);
      expect(controller.centreTerminal, first.id);
      await control(tester, down: false);
      await tester.pump();
      expect(controller.centreTerminal, first.id);
      // The one picked is the latest: a press goes back to where it was.
      await controlTab(tester);
      expect(controller.centreTerminal, third.id);
      expect(second.id, isNot(first.id));
      await opened.consoles.conductor.releaseAll();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  /// ⌘1, ⌘2 and ⌘3 remember the session they took the centre from, and the
  /// key of the page in front goes back to it: the owner's word of
  /// 2026-10-28, «нажатие ⌘1, ⌘2, ⌘3 запоминало текущую сессию и при
  /// повторном нажатии возвращало к ней». A banner's page does not.
  testWidgets('the View menu\'s page keys go back to the session they left', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    final controller = opened.controller;
    Future<void> settle() async {
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> key(String section) async {
      await hostSays(tester, 'openSection', {
        'section': section,
        'by': 'viewMenu',
      });
      await settle();
    }

    await hostSays(tester, 'newTerminal', {});
    await settle();
    final [terminal] = terminals.shellTerminals;
    expect(controller.centreTerminal, terminal.id);

    await key('overview');
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.overview);
    await key('overview');
    expect(controller.centreTerminal, terminal.id, reason: 'the same key');

    // Another page in between keeps what is remembered.
    await key('alerts');
    await key('overview');
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.overview);
    await key('overview');
    expect(controller.centreTerminal, terminal.id);

    // A banner's page, asked again, stays the page.
    await key('alerts');
    await hostSays(tester, 'openSection', {'section': 'alerts'});
    await settle();
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.alerts);

    // A session closed since is not gone back to.
    terminals.closeTerminal(terminal.id);
    await settle();
    await key('alerts');
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.alerts);
    await terminals.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// A page's key, ⌘, as ⌘1 to ⌘3, shows the page itself, not a file open
  /// over it, which stays its tab; over the page itself it goes back to the
  /// session it left. A banner's «Settings…» shows the page itself too.
  /// «⌘, пусть всегда сначала показывает сами Настройки» (the owner, task 77,
  /// 2026-12-04).
  testWidgets("a page's key shows the page, not the file over it", (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    final controller = opened.controller;
    final window = opened.window;
    final page = pageFilesKey(DashboardSection.settings);
    const file = '/nowhere/workflow-standard.md';
    Future<void> settle() async {
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> key() async {
      await hostSays(tester, 'openSection', {
        'section': 'settings',
        'by': 'viewMenu',
      });
      await settle();
    }

    await hostSays(tester, 'newTerminal', {});
    await settle();
    final [terminal] = terminals.shellTerminals;

    await key();
    expect(controller.section, DashboardSection.settings);
    window.openFileTab(page, file);
    await settle();
    expect(window.layout.fileTabs[page]?.shown, file);

    // Over the file: the page itself, the file kept as its tab.
    await key();
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.settings);
    expect(window.layout.fileTabs[page]?.shown, isNull);
    expect(window.layout.fileTabs[page]?.files, [file]);
    // Over the page itself: back to the session.
    await key();
    expect(controller.centreTerminal, terminal.id);

    // From the session: the page itself, not the file it was left with.
    window.showFileTab(page, file);
    await settle();
    await key();
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.settings);
    expect(window.layout.fileTabs[page]?.shown, isNull);

    // A banner's «Settings…».
    window.showFileTab(page, file);
    await settle();
    await hostSays(tester, 'openSection', {'section': 'settings'});
    await settle();
    expect(window.layout.fileTabs[page]?.shown, isNull);
    await terminals.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// The Settings and the Overview come back scrolled where they were left,
  /// by the wheel or the trackpad: the owner's word of 2026-11-01, «сейчас
  /// настройки всегда открываются с начала. сделай сохранение состояния
  /// скролла. также и у Обзора. у Происшествий не надо».
  for (final device in [PointerDeviceKind.mouse, PointerDeviceKind.trackpad]) {
    testWidgets('a page comes back scrolled where it was left '
        '(${device.name})', (tester) async {
      final opened = await openWindow(
        tester,
        helper,
        size: const Size(1400, 560),
        snapshot: snapshotJson(),
      );
      final controller = opened.controller;
      Future<void> show(DashboardSection section) async {
        controller.openSection(section);
        await tester.pumpAndSettle();
      }

      ScrollPosition position(DashboardSection section) => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byKey(section.key),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;

      Future<void> scrollDown(DashboardSection section) async {
        final at = tester.getCenter(find.byKey(section.key));
        if (device == PointerDeviceKind.mouse) {
          final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
          await tester.sendEventToBinding(wheel.scroll(const Offset(0, 240)));
        } else {
          final pad = TestPointer(2, PointerDeviceKind.trackpad);
          await tester.sendEventToBinding(pad.panZoomStart(at));
          for (var step = 1; step <= 6; step++) {
            await tester.sendEventToBinding(
              pad.panZoomUpdate(at, pan: Offset(0, -40.0 * step)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.sendEventToBinding(pad.panZoomEnd());
        }
        await tester.pumpAndSettle();
      }

      for (final section in [
        DashboardSection.settings,
        DashboardSection.overview,
      ]) {
        await show(section);
        await scrollDown(section);
        final left = position(section).pixels;
        expect(left, greaterThan(0), reason: '${section.name} scrolls');

        await show(DashboardSection.alerts);
        await show(section);
        expect(position(section).pixels, left, reason: section.name);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  /// The owner's path of 2026-11-01: «открываю настройки, делаю скролл,
  /// открываю Обзор, закрываю обзор (возвращаюсь к сессии), открываю
  /// настройки - состояние сбросилось». Scrolled to the end, the page came
  /// back short of it: on its first frame the cards that ask the helper are
  /// not drawn yet, the page is shorter, and the place it was left at was
  /// cut to the shorter end and kept so. It waits for the page to grow back
  /// now.
  testWidgets('the Settings keep their scroll through a session shown '
      'between', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      size: const Size(1400, 560),
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    final controller = opened.controller;
    Future<void> settle() async {
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> key(String section) async {
      await hostSays(tester, 'openSection', {
        'section': section,
        'by': 'viewMenu',
      });
      await settle();
    }

    ScrollPosition settings() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(DashboardSection.settings.key),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;

    await hostSays(tester, 'newTerminal', {});
    await settle();
    final [terminal] = terminals.shellTerminals;

    await key('settings');
    final at = tester.getCenter(find.byKey(DashboardSection.settings.key));
    final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, 5000)));
    await settle();
    final left = settings().pixels;
    expect(left, settings().maxScrollExtent, reason: 'at the end');

    await key('overview');
    await key('overview');
    expect(controller.centreTerminal, terminal.id, reason: 'the session');
    await key('settings');
    expect(settings().pixels, left);
    await terminals.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// A card the panel asks for wins over where the page was left: going
  /// back there as the page grows does not pull it away from the card.
  testWidgets('the Settings opened at a card show it, wherever they were '
      'left', (tester) async {
    final opened = await openWindow(
      tester,
      helper,
      size: const Size(1400, 560),
      snapshot: snapshotJson(),
    );
    final controller = opened.controller;
    Future<void> settle() async {
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    controller.openSection(DashboardSection.settings);
    await settle();
    final at = tester.getCenter(find.byKey(DashboardSection.settings.key));
    final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, 5000)));
    await settle();
    controller.openSection(DashboardSection.alerts);
    await settle();

    controller.openSection(
      DashboardSection.settings,
      anchor: DashboardAnchor.helper,
    );
    await settle();

    final card = tester.getRect(find.text('Helper service'));
    final page = tester.getRect(find.byKey(DashboardSection.settings.key));
    expect(card.top, inInclusiveRange(page.top, page.bottom));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// ⌘, goes back to the session as ⌘1–⌘3 do: the owner's word of
  /// 2026-11-01, «кнопка Cmd+, пусть возвращает обратно в сессию при
  /// повторном нажатии как Cmd+1/2/3». The host marks it as the View menu's.
  testWidgets('⌘, goes back to the session it left', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    final controller = opened.controller;
    Future<void> settle() async {
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> settings() async {
      await hostSays(tester, 'openSection', {
        'section': 'settings',
        'by': 'viewMenu',
      });
      await settle();
    }

    await hostSays(tester, 'newTerminal', {});
    await settle();
    final [terminal] = terminals.shellTerminals;
    expect(controller.centreTerminal, terminal.id);

    await settings();
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.settings);
    await settings();
    expect(controller.centreTerminal, terminal.id, reason: 'the same key');

    // Settings from a banner, not ⌘,, stay the page.
    await settings();
    await hostSays(tester, 'openSection', {'section': 'settings'});
    await settle();
    expect(controller.centreTerminal, isNull);
    expect(controller.section, DashboardSection.settings);
    await terminals.releaseAll();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// Control-Tab passes by a session the owner does not watch, whether its
  /// console or the terminal it runs in: his word of 2026-10-27, «Ctrl-Tab
  /// пусть не переключает на неотслеживаемую сессию». A codex conversation
  /// pressed open is passed by from its first second: until the helper sees
  /// codex in the terminal, the silence stands on the conversation's row,
  /// which has no terminal. He was taken there that way on the same day.
  for (final where in ['in a console', 'in a terminal', 'of codex resumed']) {
    testWidgets('Control-Tab passes by an unwatched session $where', (
      tester,
    ) async {
      final world = FakeConsoleWorld();
      addTearDown(world.cleanUp);
      const job = '975e0f1b';
      const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world,
      );
      final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
      final terminals = opened.consoles.conductor;
      // A console's cursor blinks: settling would wait for ever.
      Future<void> settle() async {
        for (var turn = 0; turn < 5; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      side.host.newTerminal();
      await settle();
      final first = opened.controller.centreTerminal;
      final Map<String, Object?> row;
      if (where == 'of codex resumed') {
        side.host.resumeThread('~', thread);
        await settle();
        row = agentSessionJson(
          id: 'session-unwatched',
          name: 'kj',
          pid: null,
          threadId: thread,
        );
      } else if (where == 'in a terminal') {
        side.host.newTerminal();
        await settle();
        final terminal = terminals.shellTerminals.last;
        for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        row = agentSessionJson(
          id: 'session-unwatched',
          name: 'kj',
          tty: terminal.shell.tty!,
        );
      } else {
        await side.host.openConsole(job);
        await settle();
        row = agentSessionJson(
          id: 'session-unwatched',
          name: 'kj',
          vendor: 'claude',
          tty: await ttyIn(tester, terminals.shown!),
          jobId: job,
        );
      }
      helper.publish(
        snapshotJson(
          agents: [row],
          settings: settingsJson(mutedSessions: ['session-unwatched']),
        ),
      );
      await settle();
      side.host.newTerminal();
      await settle();
      final last = opened.controller.centreTerminal;

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'macos',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab, platform: 'macos');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab, platform: 'macos');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'macos',
      );
      await settle();

      expect(opened.controller.centreJob, isNull);
      expect(opened.controller.centreTerminal, first);
      expect(first, isNot(last));
      // A console lets go on the window's timers: they have to run.
      var released = false;
      unawaited(terminals.releaseAll().then((_) => released = true));
      for (var turn = 0; turn < 50 && !released; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(released, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  // The second review of task 166: a session in a terminal unwatched for a
  // while lost the terminal's place in Control-Tab's order, the stack kept
  // to what Control-Tab walks rather than to what is still there.
  testWidgets('a terminal whose session goes unwatched for a while keeps its '
      "place in Control-Tab's order", (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    Future<void> settle() async {
      for (var turn = 0; turn < 5; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (var opening = 0; opening < 3; opening++) {
      await hostSays(tester, 'newTerminal', {});
      await settle();
    }
    final [_, second, third] = terminals.shellTerminals;
    for (var turn = 0; turn < 10 && second.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(opened.controller.centreTerminal, third.id);
    final row = agentSessionJson(
      id: 'session-in-second',
      name: 'kj',
      tty: second.shell.tty!,
    );
    helper.publish(
      snapshotJson(
        agents: [row],
        settings: settingsJson(mutedSessions: ['session-in-second']),
      ),
    );
    await settle();
    helper.publish(
      snapshotJson(
        agents: [row],
        settings: settingsJson(mutedSessions: []),
      ),
    );
    await settle();

    await controlTab(tester);
    expect(opened.controller.centreTerminal, second.id);
    var released = false;
    unawaited(terminals.releaseAll().then((_) => released = true));
    for (var turn = 0; turn < 50 && !released; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(released, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// A terminal opened for codex is not kept as an empty shell: the window
  /// remembers the conversation the centre shows, and the next launch
  /// resumes it, as it opens the console of the job the centre showed. The
  /// owner's word of 2026-10-23: «их можно безопасно закрыть и позже
  /// восстановить».
  testWidgets('a codex conversation in the centre is remembered, not its '
      'terminal', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    final terminals = opened.consoles.conductor;
    const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';

    side.host.resumeThread('~', thread);
    await tester.pumpAndSettle();
    final resuming = terminals.shellTerminals.single;
    expect(opened.window.layout.terminals, isEmpty);
    expect(opened.window.layout.centreThread, (
      folder: resuming.folder,
      thread: thread,
    ));

    side.host.newTerminal();
    await tester.pumpAndSettle();
    expect(opened.window.layout.centreThread, isNull);
    expect(opened.window.layout.terminals, hasLength(1));
    await terminals.releaseAll();
  });

  testWidgets('the codex conversation the centre showed comes back resumed '
      'in a terminal opened for it', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.withTerminals(
        const [],
        centreThread: (folder: '/Users/owner/work/kj', thread: thread),
      ),
      snapshot: snapshotJson(),
      world: world,
    );
    await tester.pumpAndSettle();

    final terminal = opened.consoles.conductor.shellTerminals.single;
    expect(terminal.resuming, thread);
    expect(terminal.forCodex, isTrue);
    expect(terminal.folder, '/Users/owner/work/kj');
    expect(opened.controller.centreTerminal, terminal.id);
    await opened.consoles.conductor.releaseAll();
  });

  /// A banner of a codex in a terminal of the window: the host knows the
  /// terminal by its tty, and asks the window to show it as it asks for a
  /// console. The owner's word of 2026-10-22, 18:55, codex as Claude Code.
  testWidgets('a banner of a codex in a terminal of the window shows that '
      'terminal', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    await hostSays(tester, 'newTerminal', {});
    final terminal = terminals.shellTerminals.single;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final tty = terminal.shell.tty!;
    expect(
      host.calls
          .where((call) => call.method == 'consoleTerminals')
          .map((call) => (call.arguments as Map)['terminal_ttys'])
          .last,
      [tty],
    );
    await hostSays(tester, 'newTerminal', {});
    expect(opened.controller.centreTerminal, isNot(terminal.id));

    expect(await hostAsks(tester, 'showConsole', {'tty': tty}), isTrue);
    expect(opened.controller.centreTerminal, terminal.id);
    await terminals.releaseAll();
  });

  /// The owner in a terminal of the window is where a codex in it waits for
  /// him: the host takes its tty for his, as a console's, and the helper
  /// marks that wait seen. The owner's word of 2026-10-29, 18:41: «сессия
  /// saqlume-world-codex призывающая, хотя я был в ней».
  testWidgets('the terminal of the window in the centre is the one the host '
      'is told is shown', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
    );
    final terminals = opened.consoles.conductor;
    await hostSays(tester, 'newTerminal', {});
    final terminal = terminals.shellTerminals.single;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final tty = terminal.shell.tty!;
    Object? shown() =>
        (host.calls
                .where((call) => call.method == 'consoleTerminals')
                .last
                .arguments
            as Map)['shown'];

    expect(opened.controller.centreTerminal, terminal.id);
    expect(shown(), tty);

    final notes = '${Directory.systemTemp.path}/saqlume-task-18.md';
    final key = 'terminal:${terminal.id}';
    opened.window.openFileTab(key, notes);
    await tester.pump();
    expect(shown(), isNull, reason: "under a file's tab it is out of sight");
    opened.window.showFileTab(key, null);
    await tester.pump();
    expect(shown(), tty);

    opened.controller.openSection(DashboardSection.overview);
    await tester.pump();
    expect(shown(), isNull, reason: 'a page in the centre is no terminal');
    await terminals.releaseAll();
  });

  /// A routine the centre showed by its number stays shown by its key once
  /// the helper moved it apart, with the files beside it (task 426, the first
  /// review, finding 6).
  testWidgets('a routine moved apart stays shown in its project, at its '
      'key', (tester) async {
    const project = '/p';
    const from = 'tracker:/p#84', to = 'tracker:/p@mail';
    const file = '/p/docs/a.md';
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial
          .withFileOpened(projectPageKey(project), file)
          .withFileOpened(projectPageKey(project), from)
          .showing(DashboardSection.overview, project: project),
    );

    helper.publish(
      snapshotJson()
        ..['trackers'] = [
          {
            'project': project,
            'moved_routines': {'84': 'mail'},
          },
        ],
    );
    await tester.pumpAndSettle();

    expect(opened.controller.centreProject, project);
    expect(
      opened.window.layout.fileTabs[projectPageKey(project)],
      const FileTabs(files: [file, to], shown: to),
    );
  });

  /// A banner of a codex thread no window shows hands the window its row:
  /// what a press on it does, asking first when it is foreign.
  testWidgets('a banner of a codex thread no window shows asks, then resumes '
      'it', (tester) async {
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    helper.reply('set_session_own', {});
    const thread = '01a163dc-9f7e-7c63-b187-b82275ddc239';
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'process-codex-502-0-1',
            name: 'my',
            vendor: 'codex',
            cwd: '~',
            pid: null,
            threadId: thread,
            own: false,
          ),
        ],
      ),
      world: world,
    );
    final terminals = opened.consoles.conductor;

    // A button of a banner goes to the helper and opens nothing (task 152).
    helper.reply('routine_return_answer', const {'answer': 'lower'});
    await hostAsks(tester, 'pressBannerButton', {
      'id': 'periodic:tracker:/p#84@back 84-12',
      'button': 'lower',
    });
    expect(helper.requests.last.type, 'routine_return_answer');
    expect(helper.requests.last.payload['answer'], 'lower');

    expect(
      await hostAsks(tester, 'openSession', {'session': 'process-codex-x'}),
      isFalse,
    );
    expect(
      await hostAsks(tester, 'openSession', {
        'session': 'process-codex-502-0-1',
      }),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(terminals.shellTerminals, isEmpty);
    final words = AppLocalizations.of(
      tester.element(find.byType(AlertDialog)),
    )!;
    await tester.tap(find.text(words.showSessionShow));
    await tester.pumpAndSettle();

    expect(markedOwn(), [
      {'session_id': 'process-codex-502-0-1', 'own': true},
    ]);
    expect(terminals.shellTerminals.single.resuming, thread);
    await terminals.releaseAll();
  });

  /// Task 278: the centre gone to a page before the launch read its job
  /// let the launch go, and the job `claude --bg` had started stayed
  /// foreign and out of its section.
  testWidgets('a launch the centre left marks its job and goes into its '
      'section, the centre left where the owner put it', (tester) async {
    final world = FakeConsoleWorld();
    helper
      ..reply('set_session_own', {})
      ..reply('set_session_section', {});
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(
      const NewSessionInFolder('~/work/panel', sectionId: 'sec-1'),
    );
    await tester.pumpAndSettle();
    await start(tester);

    opened.controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    expect(opened.controller.centreLaunches, isFalse);
    expect(world.ptys.single.signals, isEmpty);

    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();

    expect(markedOwn(), [
      {'job_id': 'ab12cd34', 'own': true},
    ]);
    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.section, DashboardSection.overview);
    final row = agentSessionJson(
      id: 'session-9',
      vendor: 'claude',
      cwd: '~/work/panel',
      jobId: 'ab12cd34',
    );
    helper.publish(snapshotJson(agents: [row]));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(agents: [row]));
    await tester.pumpAndSettle();
    expect(placed(), [
      {'session_id': 'session-9', 'section_id': 'sec-1'},
    ]);
    expect(opened.controller.centreJob, isNull);
  });

  /// Task 278: a launch out of sight lives on, and its row is the way back
  /// to it — to answer what claude asks there, or close it.
  testWidgets('a press on the row of a launch out of sight brings its '
      'console back to the centre', (tester) async {
    final world = FakeConsoleWorld();
    helper.reply('set_session_own', {});
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(const NewSessionInFolder('~/work/panel'));
    await tester.pumpAndSettle();
    await start(tester);
    final launch = opened.consoles.conductor.shown!;
    opened.controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    expect(opened.consoles.conductor.shown, isNull);

    await tester.tap(find.byKey(const Key('launching-launch:1')));
    await tester.pumpAndSettle();

    expect(opened.controller.centreLaunches, isTrue);
    expect(opened.consoles.conductor.shown, same(launch));
    expect(opened.controller.centreLaunchRow, 'launch:1');
    expect(world.ptys.single.signals, isEmpty);

    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    expect(opened.controller.centreJob, 'ab12cd34');
  });

  /// Task 289: «Закрыть» under a launch that goes on ends it, the centre
  /// back where it was. A job `claude --bg` had started all the same is
  /// marked Saqlume's and goes into its section, and no console opens on it.
  testWidgets('«Закрыть» under a launch that goes on ends it and keeps the '
      'job it started Saqlume\'s', (tester) async {
    final world = FakeConsoleWorld();
    helper
      ..reply('set_session_own', {})
      ..reply('set_session_section', {});
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(
      const NewSessionInFolder('~/work/panel', sectionId: 'sec-1'),
    );
    await tester.pumpAndSettle();
    await start(tester);
    expect(find.byKey(const Key('launching-launch:1')), findsOneWidget);
    expect(find.text('The session is starting'), findsOneWidget);

    await tester.tap(find.byKey(const Key('console-launching-close')));
    await tester.pumpAndSettle();

    expect(opened.controller.centreLaunches, isFalse);
    expect(opened.consoles.conductor.shown, isNull);
    expect(find.byKey(const Key('launching-launch:1')), findsNothing);
    expect(world.ptys.single.signals, [ConsoleSignal.hangUp]);

    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave(signal: 1);
    await tester.pumpAndSettle();

    expect(markedOwn(), [
      {'job_id': 'ab12cd34', 'own': true},
    ]);
    expect(world.spawns, hasLength(1), reason: 'no viewer opens on it');
    expect(opened.consoles.conductor.consoles, isEmpty);
    expect(opened.controller.centreJob, isNull);
    final row = agentSessionJson(
      id: 'session-9',
      vendor: 'claude',
      cwd: '~/work/panel',
      jobId: 'ab12cd34',
    );
    helper.publish(snapshotJson(agents: [row]));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(agents: [row]));
    await tester.pumpAndSettle();
    expect(placed(), [
      {'session_id': 'session-9', 'section_id': 'sec-1'},
    ]);
    expect(opened.controller.centreJob, isNull);
  });

  testWidgets('a launch that has its job stands no «Закрыть»', (tester) async {
    final world = FakeConsoleWorld();
    helper.reply('set_session_own', {});
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(const NewSessionInFolder('~/work/panel'));
    await tester.pumpAndSettle();
    await start(tester);
    expect(find.byKey(const Key('console-launching-close')), findsOneWidget);

    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('console-launching')), findsNothing);
    expect(world.spawns.last.arguments, ['attach', 'ab12cd34']);
  });

  /// A session the window launched is Saqlume's from its first word: the
  /// mark goes by its job the moment the console reads it, with no wait for
  /// its row. `docs/records/2026-10-19-own-sessions-design.md`.
  testWidgets('a launch marks its job once the job is read', (tester) async {
    final world = FakeConsoleWorld();
    helper.reply('set_session_own', {});
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);

    side.host.newSession(const NewSessionInFolder('~/work/panel'));
    await tester.pumpAndSettle();
    await start(tester);
    expect(markedOwn(), isEmpty);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();

    expect(markedOwn(), [
      {'job_id': 'ab12cd34', 'own': true},
    ]);
    final row = agentSessionJson(
      id: 'session-9',
      vendor: 'claude',
      cwd: '~/work/panel',
      jobId: 'ab12cd34',
    );
    helper.publish(snapshotJson(agents: [row]));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        agents: [
          {...row, 'own': true},
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(markedOwn(), hasLength(1));
  });

  /// Saqlume's terminal shows Saqlume's sessions only: a console on a job
  /// the helper calls foreign closes, and the job works on with no terminal.
  /// The owner's choice of 2026-10-20 for «сессия my сейчас с нарушением:
  /// фоновая, открывается здесь, но не своя».
  group('a console showing a foreign job', () {
    bool shows(WindowCase opened, String job) =>
        opened.consoles.conductor.consoles.any(
          (console) =>
              console.showing == job &&
              (console.state is ConsoleLive ||
                  console.state is ConsoleStarting),
        );
    Map<String, Object?> row({bool? own}) => agentSessionJson(
      id: 'f',
      name: 'theirs',
      vendor: 'claude',
      jobId: '975e0f1b',
      startedBy: 'owner',
      own: own,
    );

    testWidgets('closes once a later snapshot calls it foreign', (
      tester,
    ) async {
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(agents: [row()]),
      );
      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      expect(shows(opened, '975e0f1b'), isTrue);

      helper.publish(snapshotJson(agents: [row(own: false)]));
      await tester.pumpAndSettle();

      expect(shows(opened, '975e0f1b'), isFalse);
      expect(
        helper.requests.where(
          (request) =>
              request.type == 'remove_job' || request.type == 'unload_job',
        ),
        isEmpty,
      );
      // The viewer takes its own two seconds to leave.
      await tester.pump(const Duration(seconds: 3));
    });

    /// Closing the console ends what its bottom terminal runs, and nobody
    /// pressed anything to be asked: it waits for the command to end.
    testWidgets('stays while its bottom terminal runs a command', (
      tester,
    ) async {
      final world = FakeConsoleWorld();
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(agents: [row()]),
        world: world,
      );
      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      final conductor = opened.consoles.conductor;
      final console = conductor.consoles.singleWhere(
        (console) => console.showing == '975e0f1b',
      );
      final bottom = conductor.bottomOf(console);
      await bottom.start(folder: '/Users/owner', columns: 80, rows: 24);
      final pid = world.ptys.last.pid;
      world.children[pid] = ['flutter'];

      helper.publish(snapshotJson(agents: [row(own: false)]));
      await tester.pumpAndSettle();
      expect(shows(opened, '975e0f1b'), isTrue);

      world.children[pid] = [];
      helper.publish(snapshotJson(agents: [row(own: false)]));
      await tester.pumpAndSettle();
      expect(shows(opened, '975e0f1b'), isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('stays while the snapshot is one from before it opened', (
      tester,
    ) async {
      helper.reply('set_session_own', {});
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(agents: [row(own: false)]),
      );
      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});
      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();
      expect(shows(opened, '975e0f1b'), isTrue);

      helper.publish(snapshotJson(agents: [row(own: true)]));
      await tester.pumpAndSettle();
      expect(shows(opened, '975e0f1b'), isTrue);
    });

    testWidgets('stays when the job is own', (tester) async {
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(agents: [row(own: true)]),
      );
      await hostAsks(tester, 'openConsole', {'job': '975e0f1b'});

      helper.publish(snapshotJson(agents: [row(own: true)]));
      await tester.pumpAndSettle();

      expect(shows(opened, '975e0f1b'), isTrue);
    });

    testWidgets('a launch stays though its job reads foreign', (tester) async {
      final world = FakeConsoleWorld();
      helper.reply('set_session_own', {});
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world,
        launches: await oneLogin(),
        chooseFolder: picks('/Users/owner/work/panel'),
      );
      final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
      side.host.newSession(const NewSessionInFolder('~/work/panel'));
      await tester.pumpAndSettle();
      await start(tester);
      world.ptys.single
        ..say('backgrounded · ab12cd34')
        ..leave();
      await tester.pumpAndSettle();

      final launched = agentSessionJson(
        id: 'session-9',
        vendor: 'claude',
        cwd: '~/work/panel',
        jobId: 'ab12cd34',
        own: false,
      );
      helper.publish(snapshotJson(agents: [launched]));
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [launched]));
      await tester.pumpAndSettle();

      expect(shows(opened, 'ab12cd34'), isTrue);
    });

    /// A launch is Saqlume's by being launched here, and only its own job is:
    /// `←` in its console and another conversation picked in Claude Code's
    /// list puts a job there the helper may call foreign, which closes as in
    /// any console. Until 2026-10-30 a launch's console kept it.
    testWidgets('a launch that went to a foreign job by ← closes', (
      tester,
    ) async {
      final world = FakeConsoleWorld();
      helper.reply('set_session_own', {});
      final opened = await openWindow(
        tester,
        helper,
        snapshot: snapshotJson(),
        world: world,
        launches: await oneLogin(),
        chooseFolder: picks('/Users/owner/work/panel'),
      );
      final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
      side.host.newSession(const NewSessionInFolder('~/work/panel'));
      await tester.pumpAndSettle();
      await start(tester);
      world.ptys.single
        ..say('backgrounded · ab12cd34')
        ..leave();
      await tester.pumpAndSettle();
      final console = opened.consoles.conductor.consoles.single;
      final tty = await ttyIn(tester, console);

      final launched = agentSessionJson(
        id: 'session-9',
        vendor: 'claude',
        cwd: '~/work/panel',
        jobId: 'ab12cd34',
        own: true,
      );
      final picked = agentSessionJson(
        id: 'session-10',
        name: 'theirs',
        vendor: 'claude',
        jobId: 'cd34ef56',
        startedBy: 'owner',
        tty: tty,
        own: false,
      );
      helper.publish(snapshotJson(agents: [launched, picked]));
      await tester.pumpAndSettle();
      expect(console.showing, 'cd34ef56');
      helper.publish(snapshotJson(agents: [launched, picked]));
      await tester.pumpAndSettle();

      expect(shows(opened, 'cd34ef56'), isFalse);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('a mark the helper refused is tried again on the next report', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    helper.refuse('set_session_own', code: 'request_failed', message: 'busy');
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(const NewSessionInFolder('~/work/panel'));
    await tester.pumpAndSettle();
    await start(tester);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    expect(markedOwn(), hasLength(1));

    helper
      ..stopRefusing('set_session_own')
      ..reply('set_session_own', {});
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();

    expect(markedOwn(), [
      {'job_id': 'ab12cd34', 'own': true},
      {'job_id': 'ab12cd34', 'own': true},
    ]);
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    expect(markedOwn(), hasLength(2));
  });

  /// A refused mark speaks once per job: the banner the first time, and the
  /// tries on every report after it go quietly. The owner's choice of
  /// 2026-10-21 for «`_markLaunchesOwn` шумит баннерами».
  testWidgets('a refused mark puts up one banner, not one per report', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    helper.refuse('set_session_own', code: 'request_failed', message: 'busy');
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(const NewSessionInFolder('~/work/panel'));
    await tester.pumpAndSettle();
    await start(tester);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    // The refusal's own words: the fake's empty answers to the connection's
    // first questions put up a banner too.
    expect(opened.controller.operationError, words.failureRequestFailed);

    // The helper's answer comes to the window on the real event loop, which
    // pumpAndSettle does not turn: without a turn before each report, whether
    // the refusal was back to be tried again was a race, and the count with
    // it. One try for the launch, one for the dismissal's notice and one per
    // report.
    Future<void> refusalBack() =>
        tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await refusalBack();
    opened.controller.dismissError();
    await refusalBack();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    await refusalBack();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();

    expect(markedOwn(), hasLength(4));
    expect(opened.controller.operationError, isNull);
  });

  /// A launch's job stays in the layout until the helper takes its mark, so
  /// that a window gone in between leaves it to the next one.
  testWidgets('a launch is remembered until its mark is taken', (tester) async {
    final world = FakeConsoleWorld();
    helper.refuse('set_session_own', code: 'request_failed', message: 'busy');
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(const NewSessionInFolder('~/work/panel'));
    await tester.pumpAndSettle();
    await start(tester);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    expect(opened.window.layout.unmarkedLaunches, ['ab12cd34']);
    expect(WindowLayout.decode(opened.memory.writes.last)?.unmarkedLaunches, [
      'ab12cd34',
    ]);

    helper
      ..stopRefusing('set_session_own')
      ..reply('set_session_own', {});
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();

    expect(opened.window.layout.unmarkedLaunches, isEmpty);
    expect(
      WindowLayout.decode(opened.memory.writes.last)?.unmarkedLaunches,
      isEmpty,
    );
  });

  /// 2026-10-30: a rebuild restarted the window fourteen seconds after the
  /// owner pressed «New session», before the mark was taken. The next window
  /// opened the job's console as a job, marked nothing, and the session came
  /// up foreign.
  testWidgets('the next window marks a launch the last one left unmarked', (
    tester,
  ) async {
    helper.reply('set_session_own', {});
    final opened = await openWindow(
      tester,
      helper,
      layout: WindowLayout.initial.withUnmarkedLaunch(
        'ab12cd34',
        unmarked: true,
      ),
      snapshot: snapshotJson(),
    );

    expect(markedOwn(), [
      {'job_id': 'ab12cd34', 'own': true},
    ]);
    expect(opened.window.layout.unmarkedLaunches, isEmpty);
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    expect(markedOwn(), hasLength(1));
  });

  /// 2026-10-30: a launch read its job while the window was getting its
  /// connection back, and the banner said «the helper did not answer» over
  /// a mark the next report made anyway.
  testWidgets('a launch waits for the helper to be back before its mark', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    helper.reply('set_session_own', {});
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    side.host.newSession(const NewSessionInFolder('~/work/panel'));
    await tester.pumpAndSettle();
    await start(tester);
    await helper.breakConnection();
    // The client's way out awaits a cancel that answers from the root zone,
    // which the test's clock does not turn.
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    // Said by what was asked before: the fake answers some of the window's
    // first questions with an empty payload, and a question still out when
    // the helper went fails with it.
    opened.controller.dismissError();
    expect(opened.controller.isConnected, isFalse);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();

    expect(markedOwn(), isEmpty);
    expect(opened.controller.operationError, isNull);
    expect(opened.window.layout.unmarkedLaunches, ['ab12cd34']);

    helper
      ..acceptsConnections = true
      ..allowReconnect();
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();

    expect(opened.controller.isConnected, isTrue);
    expect(markedOwn(), [
      {'job_id': 'ab12cd34', 'own': true},
    ]);
    // The connection's first questions meet the fake's empty answers again.
    expect(
      opened.controller.operationError,
      isNot(words.failureHelperDisconnected),
    );
    expect(opened.window.layout.unmarkedLaunches, isEmpty);
  });

  /// Whether [what] stands on the ground of the row in front of the owner.
  bool onHereGround(WidgetTester tester, Finder what) {
    final theme = Theme.of(tester.element(what));
    return tester
        .widgetList<HereRowGround>(
          find.ancestor(of: what, matching: find.byType(HereRowGround)),
        )
        .any((box) => box.frame == hereFrame(theme));
  }

  /// Section 2 of `docs/records/2026-10-18-launching-row-design.md`: the
  /// launch stands on the left the moment it starts, in front of the owner,
  /// with nothing to press on it — the helper does not know it yet. The
  /// owner's word of 2026-10-18: «мы можем сразу помещать ряд в нужное место
  /// и выделять его».
  testWidgets('a launch stands on the left at once, in front of the owner', (
    tester,
  ) async {
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);

    final mark = inside(
      'window-left',
      find.byKey(const Key('launching-launch:1')),
    );
    expect(mark, findsOneWidget);
    expect(
      inside('window-left', find.text(words.agentStateLaunching)),
      findsOneWidget,
    );
    expect(onHereGround(tester, mark), isTrue);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(mark));
    // The buttons of a session are its card's, and a card opens once the
    // pointer rests: rested, there are none for a launch.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('row-stop-launch:1')), findsNothing);
    expect(find.byKey(const Key('row-tracking-launch:1')), findsNothing);
    expect(find.byKey(const Key('row-new-session-launch:1')), findsNothing);
  });

  /// Section 2: the launch's row stays in front of the owner by its job, and
  /// gives way to the helper's row of the job, which keeps the place.
  testWidgets('a launch gives way to the helper\'s row of its job', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);

    final mark = inside(
      'window-left',
      find.byKey(const Key('launching-launch:1')),
    );
    expect(mark, findsOneWidget);
    expect(onHereGround(tester, mark), isTrue);

    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'session-9',
            name: 'kj',
            vendor: 'claude',
            cwd: '~/work/panel',
            tty: tty,
            jobId: 'ab12cd34',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('launching-launch:1')), findsNothing);
    expect(
      onHereGround(tester, inside('window-left', find.text('kj'))),
      isTrue,
    );
  });

  /// Section 2: the helper's row once shown is the session; a snapshot that
  /// loses it a while, as a helper starting again does, brings no launch back.
  testWidgets('a launch the helper has shown does not come back', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'session-9',
            name: 'kj',
            vendor: 'claude',
            cwd: '~/work/panel',
            tty: tty,
            jobId: 'ab12cd34',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    helper.publish(snapshotJson());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('launching-launch:1')), findsNothing);
  });

  /// Section 2, under the owner's hand: the block holds its rows while the
  /// pointer rests on it, and the helper's row of the job takes the launch's
  /// place there rather than standing beside a row that is gone.
  testWidgets('a held launch gives its place to the helper\'s row', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);
    final mark = inside(
      'window-left',
      find.byKey(const Key('launching-launch:1')),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(mark));
    await tester.pumpAndSettle();

    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'session-9',
            name: 'kj',
            vendor: 'claude',
            cwd: '~/work/panel',
            tty: tty,
            jobId: 'ab12cd34',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('launching-launch:1')), findsNothing);
    final row = inside(
      'window-left',
      find.byKey(const Key('working-session-9')),
    );
    expect(row, findsOneWidget);
    expect(onHereGround(tester, row), isTrue);
  });

  /// Under the pointer before its console read its job, the launch still
  /// gives its place by the job read meanwhile. The owner's picture of
  /// 2026-10-26, 02:24, from when the block held its rows: the launch's ghost
  /// under the pointer, and the helper's row below it.
  testWidgets('a launch under the pointer before its job gives its place to '
      'the helper\'s row', (tester) async {
    final world = FakeConsoleWorld();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    final launching = find.byKey(const Key('launching-launch:1'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(inside('window-left', launching)));
    await tester.pumpAndSettle();

    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    final tty = await ttyIn(tester, opened.consoles.conductor.shown!);
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'session-9',
            name: 'kj',
            vendor: 'claude',
            cwd: '~/work/panel',
            tty: tty,
            jobId: 'ab12cd34',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(launching, findsNothing);
    final row = inside(
      'window-left',
      find.byKey(const Key('working-session-9')),
    );
    expect(row, findsOneWidget);
    expect(onHereGround(tester, row), isTrue);
  });

  /// Section 3: the launch's row holds its name in the window too, and a
  /// launch that failed and was closed gives it back.
  testWidgets('a launch holds its name until it is let go', (tester) async {
    final world = FakeConsoleWorld();
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    String? offered() => tester
        .widget<TextField>(find.byKey(const Key('new-session-name')))
        .controller
        ?.text;

    await hostSays(tester, 'newSession', {});
    await start(tester);
    await hostSays(tester, 'newSession', {});
    expect(offered(), 'panel-2');
    await tester.tap(find.byKey(const Key('new-session-cancel')));
    await tester.pumpAndSettle();

    world.ptys.single.leave(code: 1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('console-launch-close')));
    await tester.pumpAndSettle();
    await hostSays(tester, 'newSession', {});
    expect(offered(), 'panel');
  });

  /// Section 2: a launch that ended with no job has no row.
  testWidgets('a failed launch takes its row away', (tester) async {
    final world = FakeConsoleWorld();
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    await hostSays(tester, 'newSession', {});
    await start(tester);
    expect(find.byKey(const Key('launching-launch:1')), findsOneWidget);

    world.ptys.single.leave(code: 1);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('launching-launch:1')), findsNothing);
  });

  /// Section 2: a launch from the owner's section stands in it from the first
  /// second, and the helper's row of its job stays there until the settings
  /// say it is — then the settings alone say where it stands.
  testWidgets('a launch from the owner\'s section stands in it throughout', (
    tester,
  ) async {
    final world = FakeConsoleWorld();
    final sections = [
      agentSectionJson('sec-1', folder: '~/work/panel', name: 'sprint'),
    ];
    Map<String, Object?> withRow({Map<String, String>? placed}) => snapshotJson(
      agents: [
        agentSessionJson(
          id: 'session-9',
          name: 'kj',
          vendor: 'claude',
          cwd: '~/work/panel',
          jobId: 'ab12cd34',
        ),
      ],
      settings: settingsJson(agentSections: sections, sessionSections: placed),
    );
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(settings: settingsJson(agentSections: sections)),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    Finder sprint() => inside('window-left', find.textContaining('sprint'));

    side.host.newSession(
      const NewSessionInFolder('~/work/panel', sectionId: 'sec-1'),
    );
    await tester.pumpAndSettle();
    await start(tester);
    expect(sprint(), findsOneWidget);

    world.ptys.single
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    helper.publish(withRow());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('launching-launch:1')), findsNothing);
    expect(sprint(), findsOneWidget);
    expect(placed(), [
      {'session_id': 'session-9', 'section_id': 'sec-1'},
    ]);

    helper.publish(withRow(placed: {'session-9': 'sec-1'}));
    await tester.pumpAndSettle();
    expect(sprint(), findsOneWidget);

    // The owner takes it out of the section: the launch says nothing more.
    helper.publish(withRow());
    await tester.pumpAndSettle();
    expect(sprint(), findsNothing);
  });

  /// «Ещё раз» launches the same request again, and its section goes with
  /// it; a launch closed with no job takes its section away with it.
  testWidgets('a launch again keeps its section, one closed with no job '
      'drops it', (tester) async {
    final world = FakeConsoleWorld();
    await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      world: world,
      launches: await oneLogin(),
      chooseFolder: picks('/Users/owner/work/panel'),
    );
    final side = tester.widget<CompactPanel>(find.byType(CompactPanel).first);
    Map<String, Object?> row(String id, String job) => agentSessionJson(
      id: id,
      vendor: 'claude',
      cwd: '~/work/panel',
      jobId: job,
    );

    side.host.newSession(
      const NewSessionInFolder('~/work/panel', sectionId: 'sec-1'),
    );
    await tester.pumpAndSettle();
    await start(tester);
    world.ptys.last.leave(code: 1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('console-launch-again')));
    await tester.pumpAndSettle();
    world.ptys.last
      ..say('backgrounded · ab12cd34')
      ..leave();
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(agents: [row('session-9', 'ab12cd34')]));
    await tester.pumpAndSettle();
    expect(placed(), [
      {'session_id': 'session-9', 'section_id': 'sec-1'},
    ]);

    side.host.newSession(
      const NewSessionInFolder('~/work/panel', sectionId: 'sec-2'),
    );
    await tester.pumpAndSettle();
    await start(tester);
    world.ptys.last.leave(code: 1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('console-launch-close')));
    await tester.pumpAndSettle();
    await hostSays(tester, 'newSession', {});
    await start(tester);
    world.ptys.last
      ..say('backgrounded · cd34ef56')
      ..leave();
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        agents: [row('session-9', 'ab12cd34'), row('session-10', 'cd34ef56')],
      ),
    );
    await tester.pumpAndSettle();

    expect(placed(), hasLength(1));
  });

  /// Decision 13: the «File» menu's recent folders are told when they
  /// change, once a change: a snapshot every five seconds is not one, and
  /// does not ask the disk about ten folders either.
  testWidgets('the recent folders are told to the host once a change', (
    tester,
  ) async {
    var diskAsks = 0;
    var values = const WindowValues();
    final launches = LaunchController(
      values: () => values,
      home: '/Users/owner',
      listHome: () async => const [],
      folderExists: (_) {
        diskAsks += 1;
        return true;
      },
      store: FakeLaunchStore(
        LaunchMemory(
          seeded: true,
          logins: const [LaunchLogin.shared],
          launches: [
            LaunchRecord(
              folder: '/Users/owner/work/panel',
              at: DateTime.utc(2026, 8, 24, 7),
              login: '',
            ),
          ],
        ).encode(),
      ),
    );
    addTearDown(launches.dispose);
    await launches.load();
    final opened = await openWindow(
      tester,
      helper,
      snapshot: snapshotJson(),
      launches: launches,
      chooseFolder: picks('/Users/owner/other/panel'),
    );
    final asked = diskAsks;
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    expect(diskAsks, asked);
    expect(told('setRecentFolders', 'folders'), [
      [
        {'path': '/Users/owner/work/panel', 'title': 'panel'},
      ],
    ]);

    // A row's folder, a worktree's say, is not on the list, and the list
    // is not made anew: «добавляй туда только папки, которые пользователь
    // сам выбирает» (the owner, 2026-11-22).
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            vendor: 'claude',
            cwd: '~/work/panel/.claude/worktrees/fix',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(diskAsks, asked);
    expect(told('setRecentFolders', 'folders'), hasLength(1));

    await hostSays(tester, 'newSession', {});
    await start(tester);

    expect(told('setRecentFolders', 'folders'), hasLength(2));
    expect(told('setRecentFolders', 'folders').last, [
      {'path': '/Users/owner/other/panel', 'title': '~/other/panel'},
      {'path': '/Users/owner/work/panel', 'title': '~/work/panel'},
    ]);

    // Fewer of them by the settings file: the menu is told at once.
    values = WindowValues.fromJson({'launch.recent': 1})!;
    opened.window.takeSettings((layout) => layout.withValues(values));
    await tester.pumpAndSettle();
    expect(told('setRecentFolders', 'folders').last, [
      {'path': '/Users/owner/other/panel', 'title': 'panel'},
    ]);
  });
}

/// The host's «openConsole» for [job]. Not `hostSays`: the answer to the
/// host waits on frames, so it is not awaited before them.
Future<void> hostOpensConsole(WidgetTester tester, String job) async {
  var answered = false;
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'saqlume/window',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('openConsole', {'job': job}),
          ),
          (_) => answered = true,
        ),
  );
  for (var i = 0; i < 10 && !answered; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(answered, isTrue);
}

/// Saqlume's editor as codex runs it on Ctrl-G in [terminal]: [composer] in
/// its file, and what it leaves there, the composer after it. Typed while
/// the window answers the host, inside a pump: its check is synchronous.
String codexEditor(
  FakeConsoleWorld world,
  ShellTerminal terminal,
  String composer,
) {
  final file = File('${terminal.directory}/codex-seed.md')
    ..writeAsStringSync(composer);
  final result = Process.runSync(
    '/bin/sh',
    [codexEditorPath(world.shellRoot), file.path],
    environment: {'SAQLUME_DRAFTS': terminal.directory},
  );
  expectSync(result.exitCode, 0, reason: '${result.stderr}');
  return file.readAsStringSync();
}

/// The limits of the login [slot] as the helper publishes them: both windows
/// still running on the case's clock, which starts at the moment the case
/// does, the numbers changed [age] ago.
Map<String, Object?> _limitsJson(String? slot, {Duration age = Duration.zero}) {
  final now = clock.now().toUtc();
  return {
    'account_slot': ?slot,
    'five_hour': {
      'used_percentage': 32.0,
      'resets_at': now.add(const Duration(hours: 2)).toIso8601String(),
    },
    'seven_day': {
      'used_percentage': 57.0,
      'resets_at': now.add(const Duration(days: 3)).toIso8601String(),
    },
    'received_at': now.subtract(age).toIso8601String(),
  };
}

/// codex's limits as the helper sends them: the week alone, as on a plan
/// with no five hours, its numbers changed [age] ago.
Finder _limitsOf(Finder row) =>
    find.ancestor(of: row, matching: find.byType(StatusBarLimits));

Map<String, Object?> _codexLimitsJson({Duration age = Duration.zero}) {
  final now = clock.now().toUtc();
  return {
    'seven_day': {
      'used_percentage': 34.0,
      'resets_at': now.add(const Duration(days: 3)).toIso8601String(),
    },
    'received_at': now.subtract(age).toIso8601String(),
  };
}

/// One Control-Tab on a Mac: Control down, Tab pressed and let go, Control
/// let go, and the centre given its time.
Future<void> controlTab(WidgetTester tester, {int presses = 1}) async {
  await tester.sendKeyDownEvent(
    LogicalKeyboardKey.controlLeft,
    platform: 'macos',
  );
  for (var press = 0; press < presses; press++) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.tab, platform: 'macos');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.tab, platform: 'macos');
  }
  await tester.sendKeyUpEvent(
    LogicalKeyboardKey.controlLeft,
    platform: 'macos',
  );
  for (var turn = 0; turn < 5; turn++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
