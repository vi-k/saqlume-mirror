import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/app_dialog.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/changes/line_comments_book.dart' show LineCommentsTo;
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/changes/task_changes_view.dart';
import 'package:saqlume/console/chosen_ways.dart' show chosenWays;
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_view.dart';
import 'package:saqlume/console/conversation_view.dart';
import 'package:saqlume/console/drawer_colour.dart'
    show DrawerColour, DrawerKind, consolePaint, historyPaint;
import 'package:saqlume/console/drawer_line.dart'
    show DrawerLine, drawerLineColours;
import 'package:saqlume/console/drawer_line.dart' show DrawerGuide;
import 'package:saqlume/console/held_plates.dart' show HeldTaskPlate;
import 'package:saqlume/console/held_sends.dart' show heldSendDelay;
import 'package:saqlume/console/held_view_tabs.dart';
import 'package:saqlume/console/offers_place.dart';
import 'package:saqlume/console/sent_prompts.dart'
    show sentKeyOfJob, sentPrompts;
import 'package:saqlume/console/session_words.dart' show SessionWordsField;
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/dashboard/settings/settings_page.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_view.dart' show MdGridView;
import 'package:saqlume/markdown/md_inline.dart' show MdInk;
import 'package:saqlume/markdown/md_view.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart'
    show AgentMark, AgentSign;
import 'package:saqlume/panel/blocks/section_colours.dart' show SectionHue;
import 'package:saqlume/panel/compact_block.dart' show BlockAction, PlainPress;
import 'package:saqlume/panel/panel_host.dart';
import 'package:saqlume/project/file_base.dart';
import 'package:saqlume/project/watched_file.dart';
import 'package:saqlume/tracker/tracker_board.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_card.dart' show TrackerTaskCard;
import 'package:saqlume/tracker/tracker_feed.dart' show TrackerFeed;
import 'package:saqlume/tracker/tracker_filter.dart' show TrackerEpicGroup;
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_new_view.dart';
import 'package:saqlume/tracker/tracker_pill.dart' show TrackerPill;
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerRoutineColour;
import 'package:saqlume/tracker/tracker_rows.dart' show TrackerHeldCards;
import 'package:saqlume/tracker/tracker_task_view.dart' show TrackerTaskView;
import 'package:saqlume/tracker/tracker_working_view.dart';
import 'package:saqlume/window/centre.dart';
import 'package:saqlume/window/code_editors.dart';
import 'package:saqlume/window/file_tabs_bar.dart';
import 'package:saqlume/window/history_drawer.dart';
import 'package:saqlume/window/html_page_view.dart';
import 'package:saqlume/window/image_file_view.dart';
import 'package:saqlume/window/linux_pages.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/tracker_held_tabs.dart'
    show trackerHolderTabs, trackerTasksHeld;
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../markdown/md_grid_helpers.dart';
import '../markdown/md_picture_files.dart';
import '../support/action_log_heard.dart';
import '../support/centre_app.dart';
import '../support/claude_screens.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/mark_fixtures.dart';
import '../support/real_io.dart';
import '../support/snapshot_fixtures.dart';
import '../support/task_changes_fakes.dart';
import '../support/tracker_sessions_fakes.dart';
import '../support/tracker_workflow_fixture.dart';
import '../support/window_consoles.dart';

void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<AppController> open(
    WidgetTester tester, {
    bool answer = true,
    WindowConsoles? consoles,
    Map<String, Object?>? snapshot,
    WindowController? window,
    Widget? aside,
    TrackerBook Function(AppController controller)? tracker,
    PanelHost Function(AppController controller)? host,
    ShownProject? shownProject,
    FileBases? bases,
  }) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A helper that does not answer is one the client cannot reach: connected
    // with nothing yet published is not the state the waiting notice is for.
    helper.acceptsConnections = answer;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final book = tracker?.call(controller);
    if (book != null) addTearDown(book.dispose);
    await tester.pumpWidget(
      CentreApp(
        controller: controller,
        consoles: consoles,
        window: window,
        aside: aside,
        tracker: book,
        host: host?.call(controller),
        shownProject: shownProject,
        bases: bases,
      ),
    );
    await tester.pumpAndSettle();
    if (answer) {
      helper.publish(snapshot ?? snapshotJson());
      await tester.pumpAndSettle();
    }
    return controller;
  }

  testWidgets('the centre shows the page the controller has open', (
    tester,
  ) async {
    final controller = await open(tester);

    for (final section in DashboardSection.values) {
      controller.openSection(section);
      await tester.pumpAndSettle();
      expect(find.byKey(section.key), findsOneWidget, reason: section.name);
    }
  });

  /// What has to be read before any number on the page stands over it, in
  /// the centre and not on a side: a side is too narrow for a sentence.
  testWidgets('the notices stand over the page', (tester) async {
    await open(tester, answer: false);
    final words = lookupAppLocalizations(const Locale('en'));

    final notice = tester.getRect(find.text(words.noticeWaiting));
    final page = tester.getRect(find.byKey(DashboardSection.overview.key));

    expect(notice.bottom, lessThanOrEqualTo(page.top));
  });

  /// The console of a job over the page, under the same notices; the page
  /// again once the controller holds none. Decision 10 of the step 2 plan.
  testWidgets('the centre shows the console it holds, and the page after', (
    tester,
  ) async {
    final consoles = windowConsoles();
    final controller = await open(tester, consoles: consoles);

    controller.showConsole('975e0f1b');
    consoles.conductor.open('975e0f1b');
    await tester.pumpAndSettle();
    expect(find.byType(ConsoleView), findsOneWidget);
    expect(find.byKey(DashboardSection.overview.key), findsNothing);

    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();
    expect(find.byType(ConsoleView), findsNothing);
    expect(find.byKey(DashboardSection.alerts.key), findsOneWidget);
  });

  /// The console's words stand under it, from the row of its job in the
  /// snapshot, and follow the snapshot: the owner's word of 2026-11-06,
  /// «сделай отдельное поле ниже окна сессии, выше нижнего терминала».
  testWidgets('the console is given what its job says of its work', (
    tester,
  ) async {
    Map<String, Object?> said(String task) => snapshotJson(
      agents: [
        agentSessionJson(id: 'other', jobId: 'aaaaaaaa', jobDetail: 'not it'),
        {
          ...agentSessionJson(id: 'it', jobId: '975e0f1b'),
          'summary': {'overall': task, 'at': '2026-11-06T13:40:00.000Z'},
        },
      ],
    );
    final consoles = windowConsoles();
    final window = WindowController(
      memory: ListMemory(),
    )..setHistoryDrawerOf('job:975e0f1b', const HistoryDrawerPlace(full: true));
    addTearDown(window.dispose);
    final controller = await open(
      tester,
      consoles: consoles,
      snapshot: said('reading the code'),
      window: window,
    );

    controller.showConsole('975e0f1b');
    consoles.conductor.open('975e0f1b');
    await tester.pumpAndSettle();
    expect(
      tester.widget<ConsoleView>(find.byType(ConsoleView)).session?.id,
      'it',
    );
    String? told() => tester
        .widget<ConsoleView>(find.byType(ConsoleView))
        .session
        ?.summary
        ?.overall;
    expect(told(), 'reading the code');
    expect(find.textContaining('not it'), findsNothing);

    helper.publish(said('writing the test'));
    await tester.pumpAndSettle();
    expect(told(), 'writing the test');
  });

  /// A job held with no console shown — not opened yet, or let go — leaves
  /// the page in place rather than an empty centre.
  testWidgets('a held job with no console shown leaves the page', (
    tester,
  ) async {
    final consoles = windowConsoles();
    final controller = await open(tester, consoles: consoles);

    controller.showConsole('975e0f1b');
    await tester.pumpAndSettle();

    expect(find.byType(ConsoleView), findsNothing);
    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
  });

  /// Review focus 5: a console started while a page is shown takes its grid
  /// from the font and the centre's last layout, not from xterm2's 80×24.
  testWidgets('a console opened behind a page starts at the centre\'s grid', (
    tester,
  ) async {
    final consoles = windowConsoles();
    await open(tester, consoles: consoles);
    final area = tester.getSize(find.byKey(const Key('centre-area')));

    consoles.conductor.open('975e0f1b');
    await tester.pumpAndSettle();

    final grid = consoleGrid(area);
    final spawn = consoles.world.spawns.single;
    expect((spawn.columns, spawn.rows), (grid.columns, grid.rows));
    expect(spawn.columns, isNot(80));
  });

  /// What the window does with the owner's choice: a console of its own
  /// launching it, and the centre holding that console.
  void launchIn(
    AppController controller,
    WindowConsoles consoles,
    String folder,
  ) {
    consoles.conductor.launch(
      LaunchRequest(folder: folder, storage: '', name: 'panel'),
    );
    controller.showLaunching();
  }

  /// Decision 11 of `2026-10-17-new-session-dialog-plan.md`: a launch
  /// holds the centre over the section it was made over, in a console of
  /// its own.
  testWidgets('a launch holds the centre over its section', (tester) async {
    final consoles = windowConsoles();
    final controller = await open(tester, consoles: consoles);
    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();

    launchIn(controller, consoles, '/Users/owner/work/panel');
    await tester.pumpAndSettle();

    expect(find.byType(ConsoleView), findsOneWidget);
    expect(find.byKey(DashboardSection.alerts.key), findsNothing);
    expect(controller.section, DashboardSection.alerts);
    expect(controller.centreLaunches, isTrue);
    final spawn = consoles.world.spawns.single;
    expect(spawn.arguments, ['--bg', '--name=panel']);
    expect(spawn.workingDirectory, '/Users/owner/work/panel');
  });

  /// Review focus 5 of the step 3 plan: until it has a row, or a job, a
  /// launch is named by its folder.
  testWidgets('the title names a launch by its folder', (tester) async {
    final consoles = windowConsoles();
    final controller = await open(tester, consoles: consoles);
    final words = lookupAppLocalizations(const Locale('en'));
    String title() => centreTitle(
      controller,
      consoles.conductor,
      words,
      layout: WindowLayout.initial,
    );
    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();
    expect(title(), 'saqlume · coding agent console — Alerts');

    launchIn(controller, consoles, '/Users/owner/work/panel/');
    await tester.pumpAndSettle();

    expect(title(), 'saqlume · coding agent console — panel');
  });

  /// Decision 9: the title names the conversation in the centre, never with
  /// the title the viewer sets.
  testWidgets(
    'the title names the console by its row, its folder, or its job',
    (tester) async {
      final world = FakeConsoleWorld()
        ..folders = {'aaaa0001': '/Users/owner/work/panel'};
      final consoles = windowConsoles(world: world);
      final controller = await open(
        tester,
        consoles: consoles,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
            agentSessionJson(
              id: 'session-2',
              cwdBasename: 'tt',
              vendor: 'claude',
              jobId: 'bbbb0002',
            ),
          ],
        ),
      );
      final words = lookupAppLocalizations(const Locale('en'));
      String title() => centreTitle(
        controller,
        consoles.conductor,
        words,
        layout: WindowLayout.initial,
      );

      expect(title(), 'saqlume · coding agent console — Overview');

      controller.showConsole('975e0f1b');
      consoles.conductor.open('975e0f1b');
      await tester.pumpAndSettle();
      // A row's session is named by its heading over the console, not
      // again in the title: «убери название сессии из заголовка
      // приложения» (the owner, 2026-11-07).
      expect(title(), 'saqlume · coding agent console');

      controller.showConsole('bbbb0002');
      consoles.conductor.open('bbbb0002');
      await tester.pumpAndSettle();
      expect(title(), 'saqlume · coding agent console');

      // No row for it: the folder its job runs in, once the console read it.
      controller.showConsole('aaaa0001');
      consoles.conductor.open('aaaa0001');
      await tester.pumpAndSettle();
      expect(title(), 'saqlume · coding agent console — panel');

      controller.showConsole('cccc0003');
      consoles.conductor.open('cccc0003');
      await tester.pumpAndSettle();
      expect(title(), 'saqlume · coding agent console — cccc0003');

      // `←` took the console to Claude Code's list.
      controller.reportCentreConsole(tty: 'ttys013');
      expect(title(), 'saqlume · coding agent console — list of conversations');
    },
  );

  /// Decision 11: «Закрыть» under a failed launch takes the centre back to
  /// the section the launch was made over, and the launch goes.
  testWidgets('a failed launch closed goes back to its section', (
    tester,
  ) async {
    final consoles = windowConsoles();
    final controller = await open(tester, consoles: consoles);
    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();
    launchIn(controller, consoles, '/Users/owner/work/panel');
    await tester.pumpAndSettle();

    consoles.world.ptys.single.leave(code: 1);
    await tester.pumpAndSettle();
    expect(find.text('Launch failed (code 1)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('console-launch-close')));
    await tester.pumpAndSettle();

    expect(controller.centreLaunches, isFalse);
    expect(controller.section, DashboardSection.alerts);
    expect(find.byKey(DashboardSection.alerts.key), findsOneWidget);
    expect(find.byType(ConsoleView), findsNothing);
  });

  /// Decision 11: a launch made over the console of a job, closed after it
  /// failed, gives the centre back to that console. The console is shown
  /// again, not started again.
  testWidgets('a failed launch closed goes back to the console it covered', (
    tester,
  ) async {
    final consoles = windowConsoles();
    final controller = await open(tester, consoles: consoles);
    controller.showConsole('975e0f1b');
    final viewer = consoles.conductor.open('975e0f1b');
    await tester.pumpAndSettle();
    launchIn(controller, consoles, '/Users/owner/work/panel');
    await tester.pumpAndSettle();
    consoles.world.ptys.last.leave(code: 1);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('console-launch-close')));
    await tester.pumpAndSettle();

    expect(controller.centreJob, '975e0f1b');
    expect(controller.centreLaunches, isFalse);
    expect(
      tester.widget<ConsoleView>(find.byType(ConsoleView)).console,
      same(viewer),
    );
    expect(consoles.world.spawns, hasLength(2));
    expect(consoles.conductor.consoles, [viewer]);
  });

  /// The files open beside a console, as tabs over the centre: the owner's
  /// words of 2026-11-10, «я хочу, чтобы saqlume сам мог открывать md без
  /// сторонних инструментов. только чтение». See
  /// `docs/records/2026-11-10-md-viewer-design.md`.
  test("a conversation's tabs live while a window resumes it", () {
    // The helper has not yet named the conversation in the window's row.
    bool live(String key) => fileTabsLive(
      key,
      rows: const [],
      terminals: const [],
      threads: const {'t1'},
    );
    expect(live('thread:t1'), isTrue);
    expect(live('thread:t2'), isFalse);
  });

  /// A page is no row to go missing: its tabs stay till the owner closes
  /// them (task 77).
  test("a page's tabs live always", () {
    for (final section in DashboardSection.values) {
      expect(
        fileTabsLive(
          'page:${section.name}',
          rows: const [],
          terminals: const [],
        ),
        isTrue,
        reason: section.name,
      );
    }
  });

  /// A fresh helper's first list holds no unloaded conversation, and the
  /// tabs of them all went by it: the owner's words of 2026-11-12, «после
  /// восстановления сессии все файлы оказались закрыты».
  test('a row missing from one list keeps its tabs; missing a minute, it '
      'loses them', () {
    final watch = FileTabsWatch();
    final start = DateTime.utc(2026, 11, 12, 4, 26, 29);
    Set<String> gone(Set<String> live, Duration after) => watch.gone(
      const ['job:a', 'job:b'],
      live: live.contains,
      at: start.add(after),
    );

    expect(gone({'job:a'}, Duration.zero), isEmpty);
    // The next list has it again: missing starts afresh.
    expect(gone({'job:a', 'job:b'}, const Duration(seconds: 3)), isEmpty);
    expect(gone({'job:a'}, const Duration(seconds: 6)), isEmpty);
    expect(gone({'job:a'}, const Duration(seconds: 65)), isEmpty);
    expect(gone({'job:a'}, const Duration(seconds: 66)), {'job:b'});
    expect(gone(const {}, const Duration(seconds: 67)), {'job:b'});
  });

  test('a key no longer asked about is forgotten', () {
    final watch = FileTabsWatch();
    final start = DateTime.utc(2026, 11, 12);
    expect(watch.gone(const ['job:a'], live: (_) => false, at: start), isEmpty);
    expect(
      watch.gone(const [], live: (_) => false, at: start.add(fileTabsPatience)),
      isEmpty,
    );
    // Asked again, it is missing from now, not from before.
    expect(
      watch.gone(
        const ['job:a'],
        live: (_) => false,
        at: start.add(fileTabsPatience * 1.5),
      ),
      isEmpty,
    );
  });

  group('file tabs', () {
    final words = lookupAppLocalizations(const Locale('en'));
    late Directory room;
    late String a;
    late String b;
    late WindowController window;
    late NoLinkOpener opener;
    late List<(String, String?)> browsed;

    setUp(() {
      browsed = [];
      room = Directory.systemTemp.createTempSync('saqlume-centre-tabs');
      addTearDown(() => room.deleteSync(recursive: true));
      a = '${room.path}/a.md';
      b = '${room.path}/b.md';
      File(a).writeAsStringSync('# A\n');
      File(b).writeAsStringSync('# B\n');
      window = WindowController(memory: ListMemory());
      addTearDown(window.dispose);
      opener = NoLinkOpener();
    });

    /// The window's consoles, whose links find the files there are and no
    /// folder, on [world] when given.
    WindowConsoles tabConsoles({FakeConsoleWorld? world}) {
      final consoles = windowConsoles(world: world);
      return (
        world: consoles.world,
        conductor: consoles.conductor,
        links: ConsoleLinks(
          opener: opener,
          home: '/Users/owner',
          hostNames: const {},
          note: (_) {},
          beep: () {},
          exists: (path) => File(path).existsSync(),
          isFolder: (_) => false,
          browse: (path, {at}) async {
            browsed.add((path, at));
            return false;
          },
        ),
        bottoms: consoles.bottoms,
      );
    }

    /// The centre over the console of [job], two rows in the snapshot.
    Future<(AppController, WindowConsoles)> console(
      WidgetTester tester, {
      String job = '975e0f1b',
      Widget? aside,
      TrackerBook Function(AppController controller)? tracker,
      FileBases? bases,
    }) async {
      final consoles = tabConsoles();
      final controller = await open(
        tester,
        consoles: consoles,
        window: window,
        aside: aside,
        tracker: tracker,
        bases: bases,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'it', jobId: '975e0f1b'),
            agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
          ],
        ),
      );
      await show(tester, controller, consoles, job);
      return (controller, consoles);
    }

    Future<void> cmdClick(
      WidgetTester tester,
      WindowConsoles consoles,
      String path,
    ) async {
      await consoles.links.open(path);
      await tester.pumpAndSettle();
    }

    double areaHeight(WidgetTester tester) =>
        tester.getSize(find.byKey(const Key('centre-area'))).height;

    // History's tab beside the console's (the owner's task 74,
    // 2026-12-03): the bar over a session's console with no file open too.
    // Its drawer under the console, its handle on the terminal's strip, is
    // gone: «убери Беседу из Консоли» (the owner, 2026-12-04).
    testWidgets("a session's console has the bar, and no History under it", (
      tester,
    ) async {
      await console(tester);
      expect(find.byType(FileTabsBar), findsOneWidget);
      expect(find.byType(ConversationView), findsNothing);
      expect(find.byType(ConsoleView), findsOneWidget);
    });

    /// «отдельная живая страница шрифтом консоли. ответы и промпты друг за
    /// другом» (the owner, 2026-11-12).
    testWidgets("the history drawer shows the session's conversation, live", (
      tester,
    ) async {
      Map<String, Object?> entry(String kind, String text, int minute) => {
        'kind': kind,
        'text': text,
        'at': '2026-11-12T10:0$minute:00Z',
      };
      Map<String, Object?> said(int length) => snapshotJson(
        agents: [
          {
            ...agentSessionJson(id: 'it', jobId: '975e0f1b'),
            'conversation': {'key': 'claude:abc', 'length': length},
          },
        ],
      );
      helper.reply('describe_conversation', {
        'key': 'claude:abc',
        'entries': [
          entry('prompt', 'почини панель', 0),
          entry('answer', 'Починил **ряд**.', 1),
        ],
      });
      final consoles = tabConsoles();
      final controller = await open(
        tester,
        consoles: consoles,
        window: window,
        snapshot: said(2),
      );
      await show(tester, controller, consoles, '975e0f1b');

      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isTrue);
      // The first open asks nothing: the conversations are kept on disk
      // always, «Беседу хранить всегда на диске» (the owner's task 296).
      expect(find.byType(AppDialog), findsNothing);
      final page = find.byType(ConversationView);
      expect(page, findsOneWidget);
      expect(
        helper.requests
            .where((r) => r.type == 'describe_conversation')
            .last
            .payload,
        {'key': 'claude:abc'},
      );
      String drawn() => mdGridDrawn(tester, page).join('\n');
      expect(drawn(), contains('почини панель'));
      expect(drawn(), contains('Починил ряд.'));

      // A message more: the row says so, and the page reads it again.
      helper.reply('describe_conversation', {
        'key': 'claude:abc',
        'entries': [
          entry('prompt', 'почини панель', 0),
          entry('answer', 'Починил **ряд**.', 1),
          entry('prompt', 'влей', 2),
        ],
      });
      helper.publish(said(3));
      await tester.pumpAndSettle();
      expect(drawn(), contains('влей'));

      // The console under it all along; its tab shows it.
      expect(find.byType(ConsoleView), findsOneWidget);
      await tester.tap(find.text(words.fileTabConsole));
      await tester.pumpAndSettle();
      expect(find.byType(ConversationView), findsNothing);
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isFalse);
    });

    testWidgets('a conversation with nothing said yet says so', (tester) async {
      await console(tester);
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      expect(find.text(words.conversationEmpty), findsOneWidget);
    });

    /// «состояние окон История и Сводка сохранять для каждой сессии
    /// отдельно» (TODO.md, the owner's, 2026-11-17).
    testWidgets('each session keeps its own History', (tester) async {
      final drawn = find.byKey(const Key('history-drawer'));
      HistoryDrawerPlace place() =>
          tester.widget<HistoryDrawer>(find.byType(HistoryDrawer)).place;
      // «высоту Истории и фильтр тоже храни для каждой сессии» (the owner,
      // 2026-11-17): what History sends of its filter, as its filters do.
      void filtered(String key, HistoryFilter filter) =>
          window.setHistoryDrawerOf(
            key,
            window.layout.historyDrawerOf(key).copyWith(filter: filter),
          );
      final (controller, consoles) = await console(tester);
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      filtered('job:975e0f1b', HistoryFilter.tasks);
      await tester.pumpAndSettle();
      expect(drawn, findsOneWidget);

      // The other session: its console's tab shown, as it was; filtered on
      // its own.
      await show(tester, controller, consoles, 'aaaaaaaa');
      expect(drawn, findsNothing);
      expect((place().full, place().filter), (false, HistoryFilter.all));
      filtered('job:aaaaaaaa', HistoryFilter.prompts);
      await tester.pumpAndSettle();
      expect(place().filter, HistoryFilter.prompts);

      // Back: as the owner left it.
      await show(tester, controller, consoles, '975e0f1b');
      expect(drawn, findsOneWidget);
      expect((place().full, place().filter), (true, HistoryFilter.tasks));
      expect(window.layout.sessionPanes.keys, {'job:975e0f1b', 'job:aaaaaaaa'});
    });

    /// «выгруженные и неотслеживаемые не учитывай» (the owner,
    /// 2026-12-02): of the bottom terminals' lines a drag shows. History's
    /// drawer under the console showed theirs too, till «убери Беседу
    /// из Консоли» (the owner, 2026-12-04).
    testWidgets('a drag shows the lines of the sessions watched and loaded '
        'alone', (tester) async {
      final consoles = tabConsoles();
      final controller = await open(
        tester,
        consoles: consoles,
        window: window,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'it', jobId: '975e0f1b', cwd: '/p/one'),
            agentSessionJson(id: 'other', jobId: 'aaaaaaaa', cwd: '/p/one'),
            agentSessionJson(id: 'quiet', jobId: 'cccccccc'),
            agentSessionJson(id: 'far', jobId: 'dddddddd', cwd: '/p/two'),
            // A conversation of codex's server, no window open on it.
            agentSessionJson(
              id: 'thread',
              threadId: 'th-1',
              pid: null,
              cwd: '/p/one',
            ),
          ],
          unloadedSessions: [unloadedSessionJson(jobId: 'bbbbbbbb')],
          settings: settingsJson(mutedSessions: ['quiet']),
        ),
      );
      // The helper's rows, not the window's consoles: one closed, as all
      // are after a restart, counts too.
      for (final job in ['aaaaaaaa', 'bbbbbbbb', 'cccccccc']) {
        consoles.conductor.open(job);
      }
      await show(tester, controller, consoles, '975e0f1b');

      expect(
        tester.widget<ConsoleView>(find.byType(ConsoleView)).beside,
        unorderedEquals(['975e0f1b', 'aaaaaaaa', 'dddddddd']),
      );
    });

    testWidgets('a file shown covers History', (tester) async {
      final (_, consoles) = await console(tester);
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      await cmdClick(tester, consoles, a);
      expect(find.byType(MarkdownView), findsOneWidget);
      expect(find.byType(ConversationView), findsNothing);
    });

    testWidgets('Cmd-click on a markdown path opens a tab and shows it', (
      tester,
    ) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      expect(find.byType(FileTabsBar), findsOneWidget);
      expect(find.byType(MarkdownView), findsOneWidget);
      expect(find.byType(ConsoleView), findsNothing);
      expect(find.byType(ConsoleView, skipOffstage: false), findsOneWidget);
      expect(
        window.layout.fileTabs['job:975e0f1b'],
        FileTabs(files: [a], shown: a),
      );
    });

    // The owner's word of 2026-11-18: «Делай: Cmd-клик открывает картинку
    // во вкладке, без новых пакетов».
    testWidgets('Cmd-click on a picture opens it in a tab of its own look', (
      tester,
    ) async {
      final picture = '${room.path}/shot.png';
      File(picture).writeAsBytesSync(const [0]);
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, picture);
      expect(find.byType(ImageFileView), findsOneWidget);
      expect(find.byType(MarkdownView), findsNothing);
      expect(find.byType(ConsoleView), findsNothing);
      expect(
        window.layout.fileTabs['job:975e0f1b'],
        FileTabs(files: [picture], shown: picture),
      );
      await cmdClick(tester, consoles, a);
      expect(find.byType(MarkdownView), findsOneWidget);
      expect(find.byType(ImageFileView), findsNothing);
    });

    // Task 410: on Linux a page's tab is saqlume-page's, shown while it may
    // be; a window whose program cannot start (no Qt WebEngine) closes the
    // pages' tabs, restored ones too, and the page shown goes to the browser,
    // as before.
    testWidgets(
      "on Linux a page's tabs close when saqlume-page cannot show them",
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        final was = linuxPagesInTabs;
        linuxPagesInTabs = () => LinuxPages.shared.engine.value != false;
        addTearDown(() => linuxPagesInTabs = was);
        final page = '${room.path}/a.html';
        File(page).writeAsStringSync('<p>a</p>');
        expect(consoleLinkIsTabPage(page), isTrue, reason: 'not asked yet');
        window
          ..openFileTab('job:975e0f1b', a)
          ..openFileTab('job:975e0f1b', page)
          ..setFilePlace('job:975e0f1b', page, 0, anchor: '?x=1#end');
        await console(tester);
        await tester.pump();
        await tester.pump();
        expect(LinuxPages.shared.engine.value, isFalse);
        expect(consoleLinkIsTabPage(page), isFalse);
        expect(window.layout.fileTabs['job:975e0f1b']!.files, [a]);
        // At the place its tab was to open it (task 440).
        expect(browsed, [(page, '?x=1#end')]);
        expect(opener.asked, [Uri.file(page)]);
      },
    );

    // Task 410: the program answers --check before the window is built, and
    // a window started without Qt WebEngine let a page's tab read back from
    // the layout stay, its source shown as code. It closes, and no browser
    // comes up at the start.
    testWidgets(
      "on Linux a page's tab read back goes when the engine said no before",
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        final was = linuxPagesInTabs;
        linuxPagesInTabs = () => LinuxPages.shared.engine.value != false;
        addTearDown(() => linuxPagesInTabs = was);
        // The answer is the window's for its run: a case before may have
        // had it, and its check waits in that case's fake time.
        if (LinuxPages.shared.engine.value == null) {
          await tester.runAsync(LinuxPages.shared.check);
        }
        expect(LinuxPages.shared.engine.value, isFalse);
        final page = '${room.path}/b.html';
        File(page).writeAsStringSync('<p>b</p>');
        window
          ..openFileTab('job:975e0f1b', a)
          ..openFileTab('job:975e0f1b', page);
        await console(tester);
        await tester.pump();
        await tester.pump();
        expect(window.layout.fileTabs['job:975e0f1b']!.files, [a]);
        expect(opener.asked, isEmpty, reason: 'no one opened it now');
      },
    );

    // Task 394: «html во вкладке через WKWebView, сначала проба». A page is
    // a platform view, made anew for another file.
    testWidgets(
      'Cmd-click on a page opens it in a tab, a page of its own per file',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        final made = <Object?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          (call) async {
            if (call.method == 'create') {
              made.add(
                const StandardMessageCodec().decodeMessage(
                  ByteData.sublistView(
                    (call.arguments as Map)['params'] as Uint8List,
                  ),
                ),
              );
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform_views,
            null,
          ),
        );
        final kept = <Set<String>>[];
        final gone = <Object?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(HtmlPages.channelName),
          (call) async {
            switch (call.method) {
              case 'keep':
                kept.add(Set.of((call.arguments as List).cast<String>()));
              case 'go':
                gone.add(call.arguments);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel(HtmlPages.channelName),
            null,
          ),
        );
        final first = '${room.path}/a.html';
        final second = '${room.path}/b.html';
        File(first).writeAsStringSync('<p>a</p>');
        File(second).writeAsStringSync('<p>b</p>');
        final (_, consoles) = await console(tester);

        await cmdClick(tester, consoles, first);
        expect(find.byType(HtmlPageView), findsOneWidget);
        expect(find.byType(MarkdownView), findsNothing);
        expect(find.byType(ConsoleView), findsNothing);
        expect(
          window.layout.fileTabs['job:975e0f1b'],
          FileTabs(files: [first], shown: first),
        );

        await cmdClick(tester, consoles, second);
        expect(
          tester.widget<HtmlPageView>(find.byType(HtmlPageView)).path,
          second,
        );
        expect(made.map((params) => (params! as Map)['path']), [first, second]);
        // Each page lives while its tab is open (the owner's answer of
        // 2026-12-17, «А: страница живёт, пока вкладка открыта»).
        expect(made.map((params) => (params! as Map)['key']), [
          'job:975e0f1b\n$first',
          'job:975e0f1b\n$second',
        ]);
        expect(kept.last, {
          for (final path in window.layout.fileTabs['job:975e0f1b']!.files)
            'job:975e0f1b\n$path',
        });
        expect(kept.last, contains('job:975e0f1b\n$second'));

        // A link of the page to another file opens it as a Cmd-click does:
        // in a tab beside.
        final third = '${room.path}/c.html';
        File(third).writeAsStringSync('<p>c</p>');
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          HtmlPages.channelName,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('open', '${Uri.file(third)}#top'),
          ),
          (_) {},
        );
        await tester.pump();
        await tester.pump();
        expect(
          tester.widget<HtmlPageView>(find.byType(HtmlPageView)).path,
          third,
        );
        // At the place the link named (task 406): a page made now opens
        // there, from the layout.
        expect(window.layout.fileTabs['job:975e0f1b']!.anchors, {
          third: '#top',
        });
        expect((made.last! as Map)['anchor'], '#top');

        // Where a page is read is kept in the layout, once the scrolling
        // stops, for its page after a restart.
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          HtmlPages.channelName,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('place', {
              'key': 'job:975e0f1b\n$second',
              'place': 640,
              'anchor': '#/3',
            }),
          ),
          (_) {},
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          window.layout.fileTabs['job:975e0f1b']!.places,
          isNot(contains(second)),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(window.layout.fileTabs['job:975e0f1b']!.places, {
          third: 0,
          second: 640,
        });
        expect(window.layout.fileTabs['job:975e0f1b']!.anchors, {
          third: '#top',
          second: '#/3',
        });
        await cmdClick(tester, consoles, second);
        final page = tester.widget<HtmlPageView>(find.byType(HtmlPageView));
        expect((page.path, page.place, page.anchor), (second, 640, '#/3'));

        // Task 406: a link to a place in a page whose tab is open sends its
        // page there, and the place goes into the layout at once, over a
        // place its page told just before; its tab shows the page, not its
        // source.
        window.setFileLook('job:975e0f1b', second, MdLook.source);
        await tester.pump();
        expect(window.layout.fileTabs['job:975e0f1b']!.sources, {second});
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          HtmlPages.channelName,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('place', {
              'key': 'job:975e0f1b\n$second',
              'place': 900,
              'anchor': '#/5',
            }),
          ),
          (_) {},
        );
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          HtmlPages.channelName,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('open', '${Uri.file(second)}?lang=ru#x'),
          ),
          (_) {},
        );
        await tester.pump();
        expect(gone.last, {'key': 'job:975e0f1b\n$second', 'at': '?lang=ru#x'});
        expect(window.layout.fileTabs['job:975e0f1b']!.sources, isEmpty);
        expect(
          window.layout.fileTabs['job:975e0f1b']!.anchors[second],
          '?lang=ru#x',
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(window.layout.fileTabs['job:975e0f1b']!.places[second], 0);
        expect(
          window.layout.fileTabs['job:975e0f1b']!.anchors[second],
          '?lang=ru#x',
          reason: 'the place told before does not come after it',
        );
        expect(gone, hasLength(2), reason: 'c.html#top asked its page too');
      },
    );

    // Task 406: a link to a Markdown file's section opens its tab with that
    // heading asked of its view; a line, as before.
    testWidgets("Cmd-click on a Markdown file's section asks its heading", (
      tester,
    ) async {
      final notes = '${room.path}/notes.md';
      File(notes).writeAsStringSync('# Notes\n\n## Ошибки\n');
      final (_, consoles) = await console(tester);

      await cmdClick(tester, consoles, '$notes#ошибки');
      var view = tester.widget<MarkdownView>(find.byType(MarkdownView));
      expect(
        (view.path, view.jump?.line, view.jump?.anchor),
        (notes, null, 'ошибки'),
      );

      await cmdClick(tester, consoles, '$notes:2');
      view = tester.widget<MarkdownView>(find.byType(MarkdownView));
      expect((view.jump?.line, view.jump?.anchor), (2, null));
    });

    // The owner on 2026-11-21: «можем текстовые файлы (txt) тоже открывать
    // у себя?», and of the kinds, «txt и log».
    testWidgets('Cmd-click on a text file opens it plain, with no switch', (
      tester,
    ) async {
      final notes = '${room.path}/run.log';
      File(notes).writeAsStringSync('# not a heading\n');
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, notes);
      final view = tester.widget<MarkdownView>(find.byType(MarkdownView));
      expect(view.plain, isTrue);
      expect(view.look, MdLook.source);
      expect(find.byKey(const ValueKey('file-look-text')), findsNothing);
      expect(find.byKey(const ValueKey('file-look-source')), findsNothing);
      expect(
        window.layout.fileTabs['job:975e0f1b'],
        FileTabs(files: [notes], shown: notes),
      );
      await cmdClick(tester, consoles, a);
      expect(
        tester.widget<MarkdownView>(find.byType(MarkdownView)).plain,
        isFalse,
      );
      expect(find.byKey(const ValueKey('file-look-text')), findsOneWidget);
    });

    // The owner on 2026-11-22, of a code file's Command-click: «1 по
    // умолчанию у нас».
    testWidgets('Cmd-click on a code file opens it plain, in its language', (
      tester,
    ) async {
      final code = '${room.path}/main.dart';
      File(code).writeAsStringSync('void main() {}\n');
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, code);
      final view = tester.widget<MarkdownView>(find.byType(MarkdownView));
      expect(view.plain, isTrue);
      expect(view.language, 'dart');
      expect(view.look, MdLook.source);
      expect(find.byKey(const ValueKey('file-look-text')), findsNothing);
      expect(
        window.layout.fileTabs['job:975e0f1b'],
        FileTabs(files: [code], shown: code),
      );
    });

    // The owner on 2026-11-28: «можем заменять \/ и /\ unicode символом?»,
    // and of switching it, «переключатель в строке вкладок как сейчас у .md
    // файлов».
    testWidgets('a TLA+ file opens in its symbols, its source a switch away', (
      tester,
    ) async {
      final spec = '${room.path}/M.tla';
      File(spec).writeAsStringSync('Init == x \\in S\n');
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, spec);
      MarkdownView view() =>
          tester.widget<MarkdownView>(find.byType(MarkdownView));
      expect(view().language, 'tla');
      expect(view().look, MdLook.source);
      expect(view().symbols, isTrue);
      expect(find.text('Symbols'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('file-look-source')));
      await tester.pumpAndSettle();
      expect(view().symbols, isFalse);
      expect(window.layout.fileTabs['job:975e0f1b']!.sources, {spec});
      await tester.tap(find.byKey(const ValueKey('file-look-text')));
      await tester.pumpAndSettle();
      expect(view().symbols, isTrue);

      // «символы ещё и в .cfg» (the owner, 2026-11-29): TLC's beside it.
      final model = '${room.path}/MC.cfg';
      File(model).writeAsStringSync('CONSTANT N <- Three\n');
      await cmdClick(tester, consoles, model);
      expect(view().language, 'tlc');
      expect(view().symbols, isTrue);
      expect(find.text('Symbols'), findsOneWidget);
    });

    // The owner's word of 2026-11-20: «Esc должен закрывать картинку и
    // возвращать назад».
    testWidgets('Esc closes a picture and goes back to what was shown', (
      tester,
    ) async {
      final picture = '${room.path}/shot.png';
      File(picture).writeAsBytesSync(const [0]);
      final (_, consoles) = await console(tester);
      // Opened over the console: back to the console.
      await cmdClick(tester, consoles, picture);
      expect(find.byType(ImageFileView), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ImageFileView), findsNothing);
      expect(find.byType(ConsoleView), findsOneWidget);
      expect(window.layout.fileTabs['job:975e0f1b'], isNull);

      // Opened over a file, with another tab between: back to that file.
      await cmdClick(tester, consoles, a);
      await cmdClick(tester, consoles, b);
      window.showFileTab('job:975e0f1b', a);
      await tester.pumpAndSettle();
      await cmdClick(tester, consoles, picture);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        window.layout.fileTabs['job:975e0f1b'],
        FileTabs(files: [a, b], shown: a),
      );
    });

    // Task 24 of the tracker: «при переходе с вкладки на вкладку сейчас
    // теряется масштаб и позиция картинок».
    testWidgets('a picture shown again keeps its zoom and place', (
      tester,
    ) async {
      final picture = '${room.path}/shot.png';
      File(picture).writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAYAAACddGYaAAAAFElEQVR4nGP4z8DAAMT/'
          'QZgBmQMAfJ0J90j7VrwAAAAASUVORK5CYII=',
        ),
      );
      final (_, consoles) = await console(tester);
      final shown = find.byKey(const ValueKey('image-file-picture'));
      ImageFileViewState view() =>
          tester.state<ImageFileViewState>(find.byType(ImageFileView));
      Future<void> read() async {
        await settleIo(tester, () => shown.evaluate().isNotEmpty);
        expect(shown, findsOneWidget);
      }

      await cmdClick(tester, consoles, picture);
      // A tab like any, so that the file opened next is a tab beside it.
      await tester.tap(find.text('shot.png'));
      await tester.pumpAndSettle();
      await read();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.equal);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(view().scale, closeTo(1.25, 1e-9));
      final place = tester.getRect(shown);

      await cmdClick(tester, consoles, a);
      expect(find.byType(ImageFileView), findsNothing);
      await tester.tap(find.text('shot.png'));
      await tester.pumpAndSettle();
      await read();
      expect(view().scale, closeTo(1.25, 1e-9));
      expect(tester.getRect(shown), place);
    });

    // The owner's question of 2026-11-11, «можем сделать правой кнопкой на
    // файлах открывать меню: открыть во вкладке, открыть в редакторе,
    // показать в Finder? и в консоли, и в файлах?».
    testWidgets('a right press on a path in a terminal opens it in a tab', (
      tester,
    ) async {
      final (controller, consoles) = await console(tester);
      final terminal = consoles.conductor.openTerminal(room.path);
      controller.showTerminal(terminal.id);
      await tester.pumpAndSettle();
      final screen = terminal.shell.terminal;
      screen.write('\r\nsee $a\r\n');
      await tester.pump();
      final row = [
        for (var y = 0; y < screen.buffer.lines.length; y++)
          screen.buffer.lines[y].toString(),
      ].indexWhere((line) => line.startsWith('see /'));
      expect(row, isNot(-1));

      final size = consoleCell();
      await tester.tapAt(
        tester.getTopLeft(find.byKey(const Key('shell-terminal'))) +
            Offset(5.5 * size.width, (row + 0.5) * size.height),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open in Tab'));
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownView), findsOneWidget);
      expect(window.layout.fileTabs.values.single.files, [a]);
      // The shell goes, as its exit would take it.
      consoles.world.ptys.last.leave();
      await tester.pumpAndSettle();
    });

    /// The file shown, once read: its reading is real I/O.
    Future<List<String>> drawn(WidgetTester tester) async {
      final view = find.byType(MarkdownView);
      await settleIo(tester, () => mdGridDrawn(tester, view).isNotEmpty);
      return mdGridDrawn(tester, view);
    }

    /// A tab's name in the bar.
    Finder tabName(String path) => find.descendant(
      of: find.byType(FileTabsBar),
      matching: find.text(path.split('/').last),
    );

    bool slanted(WidgetTester tester, String path) =>
        tester.widget<Text>(tabName(path)).style?.fontStyle == FontStyle.italic;

    Future<void> esc(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    // The owner on 2026-11-22: «если файл был открыт из вкладки, и ещё не
    // было перехода на другую вкладку, его можно закрыть через Esc. после
    // этого возвращаемся на вкладку, из которой файл был открыт. это
    // касается и картинок. можно на это время писать имя файла курсивом.
    // если нажать на заголовок вкладки, режим отключается».
    group('a tab opened from a tab, not left since', () {
      testWidgets('is slanted, and Esc closes it back to where it was', (
        tester,
      ) async {
        final (_, consoles) = await console(tester);
        await cmdClick(tester, consoles, a);
        await drawn(tester);
        expect(slanted(tester, a), isTrue);

        await esc(tester);
        expect(window.layout.fileTabs['job:975e0f1b'], isNull);
        expect(find.byType(ConsoleView), findsOneWidget);

        // From a file's tab: back to that tab.
        await cmdClick(tester, consoles, a);
        await tester.tap(tabName(a));
        await tester.pumpAndSettle();
        await cmdClick(tester, consoles, b);
        await drawn(tester);
        expect(slanted(tester, a), isFalse);
        expect(slanted(tester, b), isTrue);
        await esc(tester);
        expect(
          window.layout.fileTabs['job:975e0f1b'],
          FileTabs(files: [a], shown: a),
        );
      });

      testWidgets('another tab shown makes it a tab like any', (tester) async {
        final (_, consoles) = await console(tester);
        await cmdClick(tester, consoles, a);
        await tester.tap(find.text('Console'));
        await tester.pumpAndSettle();
        await tester.tap(tabName(a));
        await tester.pumpAndSettle();
        await drawn(tester);
        expect(slanted(tester, a), isFalse);

        await esc(tester);
        expect(
          window.layout.fileTabs['job:975e0f1b'],
          FileTabs(files: [a], shown: a),
        );
      });

      testWidgets('a press on its own name makes it a tab like any', (
        tester,
      ) async {
        final picture = '${room.path}/shot.png';
        File(picture).writeAsBytesSync(const [0]);
        final (_, consoles) = await console(tester);
        await cmdClick(tester, consoles, picture);
        expect(slanted(tester, picture), isTrue);

        await tester.tap(tabName(picture));
        await tester.pumpAndSettle();
        expect(slanted(tester, picture), isFalse);
        await esc(tester);
        expect(find.byType(ImageFileView), findsOneWidget);
        expect(
          window.layout.fileTabs['job:975e0f1b'],
          FileTabs(files: [picture], shown: picture),
        );
      });

      testWidgets('an arrow to the next picture stays with the task the first '
          'was opened from', (tester) async {
        final picture = '${room.path}/shot.png';
        File(picture).writeAsBytesSync(const [0]);
        File('${room.path}/shot2.png').writeAsBytesSync(const [0]);
        await console(tester);
        const task = 'tracker:/p#7';
        window.openFileTab('job:975e0f1b', picture, from: task);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ImageFileView));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        final tabs = window.layout.fileTabs['job:975e0f1b']!;
        expect(tabs.shown, isNot(picture));
        expect(tabs.askedBy, {tabs.shown!: task});
      });

      testWidgets('an arrow to the next picture and Esc are a line each in '
          'the journal', (tester) async {
        final picture = '${room.path}/shot.png';
        File(picture).writeAsBytesSync(const [0]);
        File('${room.path}/shot2.png').writeAsBytesSync(const [0]);
        final (_, consoles) = await console(tester);
        await cmdClick(tester, consoles, picture);
        final said = actionsHeard();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs['job:975e0f1b']?.shown, isNot(picture));
        await esc(tester);
        expect(window.layout.fileTabs['job:975e0f1b'], isNull);
        expect(
          [
            for (final line in said)
              (line['event'], line['by'], line['what'], line['file']),
          ],
          [
            ('tab_open', 'key', 'file', 'png'),
            ('tab_close', 'key', 'file', 'png'),
          ],
        );
      });

      testWidgets('a tab open already is not one', (tester) async {
        final (_, consoles) = await console(tester);
        await cmdClick(tester, consoles, a);
        await tester.tap(find.text('Console'));
        await tester.pumpAndSettle();
        await cmdClick(tester, consoles, a);
        await drawn(tester);
        expect(slanted(tester, a), isFalse);
        await esc(tester);
        expect(find.byType(MarkdownView), findsOneWidget);
      });
    });

    // The Explorer, as VS Code's preview: a press opens a fleeting tab, the
    // next press takes its place, a double click keeps it. See
    // `docs/records/2026-11-29-explorer-design.md`.
    group('a file pressed in the Explorer', () {
      Future<void> press(
        WindowConsoles consoles,
        WidgetTester tester,
        String path, {
        bool keep = false,
      }) async {
        expect(consoles.links.preview!(path, keep: keep), isTrue);
        await tester.pumpAndSettle();
      }

      testWidgets('takes the place of the fleeting tab shown, and the '
          'centre says which file it shows', (tester) async {
        final (_, consoles) = await console(tester);
        expect(consoles.links.shownFile!(), isNull);
        await press(consoles, tester, a);
        expect(slanted(tester, a), isTrue);
        expect(consoles.links.shownFile!(), a);

        await press(consoles, tester, b);
        expect(
          window.layout.fileTabs['job:975e0f1b'],
          FileTabs(files: [b], shown: b),
        );
        expect(slanted(tester, b), isTrue);
        // Esc goes back where the first press came from: the console.
        await esc(tester);
        expect(window.layout.fileTabs['job:975e0f1b'], isNull);
      });

      // Task 577, requirement 4: «И тогда, когда он уже был показан, а его
      // вкладку увели прокруткой».
      testWidgets('or its link, is brought into sight when its tab, shown '
          'already, was scrolled away', (tester) async {
        final (_, consoles) = await console(tester);
        const job = 'job:975e0f1b';
        await press(consoles, tester, a, keep: true);
        for (var i = 0; i < 20; i++) {
          window.openFileTab(job, '$a-$i.md');
        }
        window.showFileTab(job, a);
        await tester.pumpAndSettle();
        final scroll = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byKey(const ValueKey('file-tabs-strip')),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        for (final (name, ask) in [
          ('a press', () => consoles.links.preview!(a, keep: false)),
          ('a link', () => consoles.links.tab!(a)),
        ]) {
          scroll.jumpTo(scroll.maxScrollExtent);
          await tester.pumpAndSettle();
          expect(scroll.pixels, greaterThan(0), reason: name);
          expect(ask(), isTrue, reason: name);
          await tester.pumpAndSettle();
          expect(scroll.pixels, 0, reason: name);
        }
      });

      // The review of task 577, round 2, finding 1: asked for and shown in
      // one frame, the tab was brought into sight twice, and past it.
      testWidgets('or its link, or its row in Open Files, brings a tab far '
          'past the edge into sight, not past it', (tester) async {
        final (_, consoles) = await console(tester);
        const job = 'job:975e0f1b';
        final files = [for (var i = 0; i < 21; i++) '$a-$i.md'];
        for (final path in files) {
          window.openFileTab(job, path);
        }
        await tester.pumpAndSettle();
        final strip = find.byKey(const ValueKey('file-tabs-strip'));
        final scroll = tester
            .state<ScrollableState>(
              find.descendant(of: strip, matching: find.byType(Scrollable)),
            )
            .position;
        for (final (name, ask) in [
          ('a press', (path) => consoles.links.preview!(path, keep: false)),
          ('a link', (path) => consoles.links.tab!(path)),
          ('Open Files', (path) => consoles.links.showOpenFile!(path)),
        ]) {
          for (final path in [
            for (final i in [3, 6, 8, 10, 12, 19]) files[i],
          ]) {
            for (final from in [files.first, files.last]) {
              window.showFileTab(job, from);
              await tester.pumpAndSettle();
              expect(
                scroll.pixels,
                from == files.first ? 0 : scroll.maxScrollExtent,
              );
              ask(path);
              await tester.pumpAndSettle();
              expect(window.layout.fileTabs[job]?.shown, path);
              final view = tester.getRect(strip);
              final tab = tester.getRect(
                find.descendant(
                  of: strip,
                  matching: find.byKey(ValueKey(path), skipOffstage: false),
                  skipOffstage: false,
                ),
              );
              final reason = '$name, $path from $from';
              expect(
                tab.left,
                greaterThanOrEqualTo(view.left - 0.5),
                reason: reason,
              );
              expect(
                tab.right,
                lessThanOrEqualTo(view.right + 0.5),
                reason: reason,
              );
            }
          }
        }
      });

      testWidgets('kept, is a tab like any, and the next press opens one '
          'of its own', (tester) async {
        final (_, consoles) = await console(tester);
        await press(consoles, tester, a);
        await press(consoles, tester, a, keep: true);
        await drawn(tester);
        expect(slanted(tester, a), isFalse);

        await press(consoles, tester, b);
        expect(
          window.layout.fileTabs['job:975e0f1b'],
          FileTabs(files: [a, b], shown: b),
        );
        expect(slanted(tester, b), isTrue);
        // A tab open already is shown, and stays as it was.
        await press(consoles, tester, a);
        expect(window.layout.fileTabs['job:975e0f1b']?.shown, a);
        expect(slanted(tester, a), isFalse);
      });
    });

    // The owner on 2026-12-14: «Вкладка в виде «Изменения», редактор
    // в меню», and «Обычный: «Изменения» ставит только блок «Изменения»».
    testWidgets("a press in the Changes block shows the file's changes "
        'against its last commit; a fleeting tab gone on to another file '
        'leaves the look behind', (tester) async {
      final asked = <String>[];
      final bases = FileBases(
        findGit: () => '/usr/bin/git',
        runner: (_) => (arguments, {required folder}) async {
          asked.add(arguments.join(' '));
          return switch (arguments) {
            ['rev-parse', ...] => (
              code: 0,
              out: utf8.encode('${room.path}/.git\n${room.path}/.git\n'),
            ),
            ['cat-file', _, 'HEAD:a.md'] => (
              code: 0,
              out: utf8.encode('# A0\n'),
            ),
            ['cat-file', _, 'HEAD:b.md'] => (
              code: 0,
              out: utf8.encode('# B\n'),
            ),
            _ => (code: 1, out: const <int>[]),
          };
        },
        watch: (_) => const Stream.empty(),
        exists: (path) => path == '${room.path}/.git',
      );
      addTearDown(bases.dispose);
      final (_, consoles) = await console(tester, bases: bases);
      MarkdownView view() =>
          tester.widget<MarkdownView>(find.byType(MarkdownView));
      Finder look(String name) => find.byKey(ValueKey('file-look-$name'));
      // The file is read, and git asked, on the real loop.
      Future<void> settled(bool Function() done) async {
        await settleIo(tester, done);
        await tester.pumpAndSettle();
      }

      expect(consoles.links.preview!(a, keep: false, changes: true), isTrue);
      await tester.pumpAndSettle();
      await settled(() => view().look == MdLook.changes);
      expect(view().base, '# A0\n');
      expect(window.layout.fileTabs['job:975e0f1b']!.changes, {a});
      expect(look('changes'), findsOneWidget);
      // The look under it a press away, and back.
      await tester.tap(look('source'));
      await tester.pumpAndSettle();
      expect(view().look, MdLook.source);
      expect(view().base, isNull);
      expect(look('changes'), findsOneWidget);
      await tester.tap(look('changes'));
      await tester.pumpAndSettle();
      expect(view().look, MdLook.changes);

      // Another file in the fleeting tab's place: the look of changes not
      // carried there, the rest of the tab as ever.
      expect(consoles.links.preview!(b, keep: false), isTrue);
      await tester.pumpAndSettle();
      await settled(
        () =>
            view().document.state == WatchedFileState.ready &&
            asked.contains('cat-file --filters HEAD:b.md'),
      );
      final tabs = window.layout.fileTabs['job:975e0f1b']!;
      expect(tabs.files, [b]);
      expect(tabs.shown, b);
      expect(tabs.changes, isEmpty);
      expect(view().look, MdLook.source);
      expect(view().base, isNull);
      // Its text is its commit's: no changes, and no look of them.
      expect(look('changes'), findsNothing);
      // Its changes, had it any, a press away: the base was read.
      expect(bases.of(b)?.text, '# B\n');
    });

    // Task 394: an html file's looks are its page, its source as code, and
    // its changes while it has them.
    testWidgets(
      'a page shows as a page, its source as code, its changes as a '
      "text file's",
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        for (final channel in [
          SystemChannels.platform_views,
          const MethodChannel(HtmlPages.channelName),
        ]) {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (call) async => null,
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null),
          );
        }
        final page = '${room.path}/deck.html';
        File(page).writeAsStringSync('<p>new</p>\n');
        final bases = FileBases(
          findGit: () => '/usr/bin/git',
          runner: (_) =>
              (arguments, {required folder}) async => switch (arguments) {
                ['rev-parse', ...] => (
                  code: 0,
                  out: utf8.encode('${room.path}/.git\n${room.path}/.git\n'),
                ),
                ['cat-file', _, 'HEAD:deck.html'] => (
                  code: 0,
                  out: utf8.encode('<p>old</p>\n'),
                ),
                _ => (code: 1, out: const <int>[]),
              },
          watch: (_) => const Stream.empty(),
          exists: (path) => path == '${room.path}/.git',
        );
        addTearDown(bases.dispose);
        final (_, consoles) = await console(tester, bases: bases);
        MarkdownView view() =>
            tester.widget<MarkdownView>(find.byType(MarkdownView));
        Finder look(String name) => find.byKey(ValueKey('file-look-$name'));

        expect(
          consoles.links.preview!(page, keep: false, changes: true),
          isTrue,
        );
        await tester.pumpAndSettle();
        await settleIo(
          tester,
          () =>
              find.byType(MarkdownView).evaluate().isNotEmpty &&
              view().look == MdLook.changes,
        );
        await tester.pumpAndSettle();
        expect(view().base, '<p>old</p>\n');
        expect(view().plain, isTrue);
        expect(view().language, 'markup');
        expect(find.byType(HtmlPageView), findsNothing);
        // Task 647: remarks are written on the page alone.
        final marks = find.byKey(const ValueKey('file-marks'));
        expect(marks, findsNothing);

        await tester.tap(look('text'));
        await tester.pumpAndSettle();
        expect(find.byType(HtmlPageView), findsOneWidget);
        expect(find.byType(MarkdownView), findsNothing);
        expect(look('changes'), findsOneWidget);
        await tester.tap(marks);
        await tester.pumpAndSettle();
        final shown = tester.widget<HtmlPageView>(find.byType(HtmlPageView));
        expect(shown.mode!.on, isTrue);
        expect(shown.marks!.refusal(), isNull);

        await tester.tap(look('source'));
        await tester.pumpAndSettle();
        expect(marks, findsNothing);
        expect(find.byType(HtmlPageView), findsNothing);
        expect(view().look, MdLook.source);
        expect(view().language, 'markup');
        expect(view().base, isNull);
      },
    );

    // Task 394, review: a page's place is its scroll in points, its
    // source's an offset in the text. The source wrote over the page's, and
    // opened at it.
    testWidgets(
      "a page's source keeps its place apart from the page's",
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        for (final channel in [
          SystemChannels.platform_views,
          const MethodChannel(HtmlPages.channelName),
        ]) {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (call) async => null,
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null),
          );
        }
        const row = 'job:975e0f1b';
        final page = '${room.path}/deck.html';
        File(page).writeAsStringSync('<p>line</p>\n' * 300);
        final (_, consoles) = await console(tester);
        expect(consoles.links.preview!(page, keep: true), isTrue);
        await tester.pumpAndSettle();
        window.setFilePlace(row, page, 640, anchor: '#/3');
        await tester.pumpAndSettle();

        Future<MarkdownView> source() async {
          await tester.tap(find.byKey(const ValueKey('file-look-source')));
          await tester.pumpAndSettle();
          await settleIo(
            tester,
            () => find.byType(MarkdownView).evaluate().isNotEmpty,
          );
          await tester.pumpAndSettle();
          return tester.widget<MarkdownView>(find.byType(MarkdownView));
        }

        final view = await source();
        expect(view.place, isNull, reason: 'the scroll is no text offset');

        view.onPlace!(1200, 0);
        await tester.pump(const Duration(seconds: 1));
        expect(window.layout.fileTabs[row]!.places, {page: 640});
        expect(window.layout.fileTabs[row]!.anchors, {page: '#/3'});

        // Back on the page and to the source again: each where it was.
        await tester.tap(find.byKey(const ValueKey('file-look-text')));
        await tester.pumpAndSettle();
        final shown = tester.widget<HtmlPageView>(find.byType(HtmlPageView));
        expect((shown.place, shown.anchor), (640, '#/3'));
        expect((await source()).place, 1200);
      },
    );

    // The Open Files block reads the tabs, shows and closes them through
    // the links, as the tabs themselves do.
    testWidgets('the open files told to the Open Files block, a press and a '
        'close as on the tab', (tester) async {
      final (_, consoles) = await console(tester);
      final links = consoles.links;
      var told = 0;
      links.openFilesChanged.addListener(() => told++);
      final none = links.openFiles!();
      expect(none?.files, isEmpty);
      expect(none?.shown, isNull);
      expect(links.preview!(a, keep: true), isTrue);
      await tester.pumpAndSettle();
      expect(links.preview!(b, keep: false), isTrue);
      await tester.pumpAndSettle();
      final two = links.openFiles!();
      expect(two?.files, [a, b]);
      expect(two?.shown, b);
      expect(two?.fleeting, {b});

      // A press on the fleeting tab shown keeps it, and says so.
      links.showOpenFile!(b);
      await tester.pumpAndSettle();
      expect(told, 1);
      expect(links.openFiles!()?.fleeting, isEmpty);
      expect(slanted(tester, b), isFalse);

      links.showOpenFile!(a);
      await tester.pumpAndSettle();
      expect(window.layout.fileTabs['job:975e0f1b']?.shown, a);

      links.closeOpenFile!(a);
      await tester.pumpAndSettle();
      expect(
        window.layout.fileTabs['job:975e0f1b'],
        FileTabs(files: [b], shown: null),
      );
    });

    testWidgets('a new tab opens as text', (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      expect(
        tester.widget<MarkdownView>(find.byType(MarkdownView)).look,
        MdLook.text,
      );
      expect(await drawn(tester), ['A']);
    });

    testWidgets('the text switch stands first, the source one after', (
      tester,
    ) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      final text = tester.getCenter(
        find.byKey(const ValueKey('file-look-text')),
      );
      final source = tester.getCenter(
        find.byKey(const ValueKey('file-look-source')),
      );
      expect(text.dx, lessThan(source.dx));
    });

    testWidgets('a tab left and shown again opens where it was read', (
      tester,
    ) async {
      // The owner's word of 2026-11-11: «сейчас не сохраняется позиция
      // файла, после того, как я ухожу и возвращаюсь».
      File(
        a,
      ).writeAsStringSync([for (var i = 0; i < 200; i++) 'p$i'].join('\n\n'));
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      await drawn(tester);
      final view = find.byType(MarkdownView);
      final cell = mdGridUnder(tester, view).cellSize;
      tester
          .state<ScrollableState>(
            find.descendant(of: view, matching: find.byType(Scrollable)),
          )
          .position
          .jumpTo(60 * cell.height);
      await tester.pump();
      expect((await drawn(tester)).first, 'p30');

      window.showFileTab('job:975e0f1b', null);
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownView), findsNothing);
      window.showFileTab('job:975e0f1b', a);
      await tester.pumpAndSettle();

      expect((await drawn(tester)).first, 'p30');
    });

    String paragraphs() => [for (var i = 0; i < 200; i++) 'p$i'].join('\n\n');

    testWidgets(
      'where a file is read goes to the layout, kept over a restart',
      (tester) async {
        // The owner's word of 2026-11-11: «да, помни через рестарт».
        final text = paragraphs();
        File(a).writeAsStringSync(text);
        final (_, consoles) = await console(tester);
        await cmdClick(tester, consoles, a);
        await drawn(tester);
        final view = find.byType(MarkdownView);
        final cell = mdGridUnder(tester, view).cellSize;
        tester
            .state<ScrollableState>(
              find.descendant(of: view, matching: find.byType(Scrollable)),
            )
            .position
            .jumpTo(60 * cell.height);
        await tester.pump();
        expect((await drawn(tester)).first, 'p30');
        await tester.pump(const Duration(seconds: 1));
        expect(
          window.layout.fileTabs['job:975e0f1b']!.places[a],
          text.indexOf('\n\np30\n') + 2,
        );
      },
    );

    testWidgets('a file left for its tall picture opens again in the middle '
        'of it', (tester) async {
      // Task 517.
      final picture = '${File(a).parent.path}/tall.png';
      File(picture).writeAsBytesSync(pngOf(80, 900));
      File(a).writeAsStringSync('${paragraphs()}\n\n![](tall.png)\n\nend');
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      await drawn(tester);
      final view = find.byType(MarkdownView);
      ScrollPosition scroll() => tester
          .state<ScrollableState>(
            find.descendant(of: view, matching: find.byType(Scrollable)),
          )
          .position;
      final rows = mdGridUnder(tester, view);
      await settleIo(
        tester,
        () => rows.mdLayout!.pictureRows.values.any((it) => it.rows > 6),
      );
      final layout = rows.mdLayout!;
      final cell = rows.cellSize.height;
      scroll().jumpTo(
        (layout.firstLineOf(layout.pictureRows.keys.single) + 5) * cell,
      );
      await tester.pump();
      await tester.pump();
      final left = scroll().pixels;
      final shown = find.descendant(of: view, matching: find.byType(Image));
      final at = tester.getRect(shown);
      await tester.tapAt(
        Offset(at.center.dx, tester.getTopLeft(view).dy + 20),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(view, findsNothing, reason: "the picture's own tab is shown");
      expect(window.layout.fileTabs['job:975e0f1b']!.shown, picture);

      await cmdClick(tester, consoles, a);
      await drawn(tester);
      expect(scroll().pixels, left);
      expect(tester.getRect(shown), at);
    });

    testWidgets('a link with a line opens the tab at that line', (
      tester,
    ) async {
      // TODO.md, the owner's, 2026-11-17: «мы умеем открывать ссылки
      // с номерами строк file.md:12 на нужной строке?».
      final text = paragraphs();
      File(a).writeAsStringSync(text);
      final (_, consoles) = await console(tester);
      // p30 stands on line 61: a paragraph, then a blank line.
      await cmdClick(tester, consoles, '$a:61');
      expect((await drawn(tester)).first, 'p30');

      final view = find.byType(MarkdownView);
      tester
          .state<ScrollableState>(
            find.descendant(of: view, matching: find.byType(Scrollable)),
          )
          .position
          .jumpTo(0);
      await tester.pump();
      expect((await drawn(tester)).first, 'p0');
      await cmdClick(tester, consoles, '$a:61');
      expect((await drawn(tester)).first, 'p30', reason: 'the tab shown');

      await cmdClick(tester, consoles, a);
      expect((await drawn(tester)).first, 'p30', reason: 'no line: as left');
      await tester.pump(const Duration(seconds: 1));
      expect(
        window.layout.fileTabs['job:975e0f1b']!.places[a],
        text.indexOf('p30'),
      );
    });

    testWidgets('a tab opens where the layout says it was read', (
      tester,
    ) async {
      final text = paragraphs();
      File(a).writeAsStringSync(text);
      window
        ..openFileTab('job:975e0f1b', a)
        ..setFilePlace('job:975e0f1b', a, text.indexOf('\n\np30\n') + 2);
      await console(tester);
      expect((await drawn(tester)).first, 'p30');
    });

    testWidgets('the switch shows the file as source', (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      expect(await drawn(tester), ['A']);
      await tester.tap(find.text(words.markdownLookSource));
      await tester.pumpAndSettle();
      expect(await drawn(tester), ['# A']);
      expect(window.layout.fileTabs['job:975e0f1b']!.sources, {a});
      await tester.tap(find.text(words.markdownLookText));
      await tester.pumpAndSettle();
      expect(await drawn(tester), ['A']);
      expect(window.layout.fileTabs['job:975e0f1b']!.sources, isEmpty);
    });

    testWidgets("the file reads its bare paths from the console's folder", (
      tester,
    ) async {
      final consoles = tabConsoles();
      consoles.world.folders['975e0f1b'] = '/Users/owner/work/a';
      final controller = await open(
        tester,
        consoles: consoles,
        window: window,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'it', jobId: '975e0f1b')],
        ),
      );
      await show(tester, controller, consoles, '975e0f1b');
      await cmdClick(tester, consoles, a);
      expect(
        tester.widget<MarkdownView>(find.byType(MarkdownView)).folder,
        '/Users/owner/work/a',
      );
    });

    /// The owner's word of 2026-11-10: «табы прижми влево».
    testWidgets('the tabs stand at the left edge', (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      final area = tester.getRect(find.byKey(const Key('centre-area')));
      final bar = tester.getRect(find.byType(FileTabsBar));
      expect(bar.left, area.left);
      expect(bar.width, area.width);
      expect(
        tester.getTopLeft(find.text(words.fileTabConsole)).dx,
        area.left + 12,
      );
    });

    // «беседу сделать отдельной вкладкой наравне с Консолью. всегда есть,
    // не закрывается ... на Консоль переключает только сам пользователь»
    // (the owner's task 74, 2026-12-03). Over the whole console History's
    // tab stood for the console's till then, and with no file open it lay
    // alone over the centre's top: «когда беседа развёрнута, показывай
    // вкладки, даже если она одна» (2026-11-28).
    testWidgets("a session's row has the console's tab and History's always, "
        'the tabs over the centre, not over the console', (tester) async {
      await console(tester);
      final bar = find.byType(FileTabsBar);
      final history = find.byKey(const ValueKey('file-tab-history'));
      expect(bar, findsOneWidget, reason: 'with no file open');
      expect(tester.widget<FileTabsBar>(bar).tabs.files, isEmpty);
      expect(find.text(words.fileTabConsole), findsOneWidget);
      expect(
        find.descendant(of: history, matching: find.text(words.viewHistory)),
        findsOneWidget,
      );
      final area = tester.getRect(find.byKey(const Key('centre-area')));
      expect(area.top, tester.getRect(bar).bottom);
      expect(tester.widget<FileTabsBar>(bar).conversationShown, isFalse);

      // A press on it shows it.
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isTrue);
      expect(tester.widget<FileTabsBar>(bar).conversationShown, isTrue);
      expect(
        tester.getRect(find.byKey(const ValueKey('history-over'))).top,
        area.top,
      );
      // Its header right under the line under the tabs, History's orange:
      // «разделительную полосу цвета вкладки верни» (the owner's task 115,
      // 2026-12-05), after a morning with none; none along its page's top,
      // «у Беседы убери верхнюю разделительную линию» (2026-12-04).
      expect(
        tester.getRect(find.byKey(const ValueKey('session-words-field'))).top,
        area.top,
      );
      expect(area.top, tester.getRect(bar).bottom);
      Color line() => tester
          .widget<ColoredBox>(
            find.descendant(
              of: find.byKey(const ValueKey('file-tabs-line')),
              matching: find.byType(ColoredBox),
            ),
          )
          .color;
      final brightness = Theme.of(tester.element(bar)).brightness;
      expect(line(), drawerLineColours(brightness, historyPaint).line);
      // Again, it stays.
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isTrue);

      // The console's tab, the console.
      await tester.tap(find.text(words.fileTabConsole));
      await tester.pumpAndSettle();
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isFalse);
      expect(find.byKey(const ValueKey('history-over')), findsNothing);
      expect(tester.widget<FileTabsBar>(bar).conversationShown, isFalse);
      // Under the console's tab its indigo.
      expect(line(), drawerLineColours(brightness, consolePaint).line);
      expect(
        tester.getRect(find.byKey(const Key('centre-area'))),
        area,
        reason: 'the console as high under either tab',
      );
    });

    // A press on the question of permission at History's page's end shows
    // the console, where it is answered (the owner's task 195): the page
    // is told how, and it is the console's tab's way.
    testWidgets("History's page shows the console as the console's tab does", (
      tester,
    ) async {
      await console(tester);
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isTrue);

      tester
          .widget<ConversationView>(find.byType(ConversationView))
          .onConsole!();
      await tester.pumpAndSettle();
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isFalse);
      expect(find.byKey(const ValueKey('history-over')), findsNothing);
      expect(
        tester.widget<FileTabsBar>(find.byType(FileTabsBar)).conversationShown,
        isFalse,
      );
    });

    testWidgets("History's tab over a file shown shows History, and the "
        "console's tab the console", (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      expect(find.byType(MarkdownView), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownView), findsNothing);
      expect(find.byType(ConversationView), findsOneWidget);
      expect(window.layout.fileTabs['job:975e0f1b']!.shown, isNull);
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isTrue);

      await tester.tap(find.text('a.md'));
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownView), findsOneWidget);
      expect(find.byType(ConversationView), findsNothing);
      await tester.tap(find.text(words.fileTabConsole));
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownView), findsNothing);
      expect(window.layout.historyDrawerOf('job:975e0f1b').full, isFalse);
    });

    // «правая кнопка на табе Беседы должна вызывать контекстное меню
    // Беседы» (the owner's task 74, 2026-12-03).
    testWidgets("the right button on History's tab opens its handle's menu, "
        'whose filter shows History with its entries', (tester) async {
      await console(tester);
      await tester.tap(
        find.byKey(const ValueKey('file-tab-history')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      // No colours in it: «закрепи цвета Беседы и Задач и убери настройки
      // из меню» (the owner's task 74, 2026-12-04).
      expect(find.byKey(const Key('history-menu-tasks-heading')), findsNothing);
      expect(find.byKey(const Key('history-colour-orange')), findsNothing);
      await tester.tap(find.byKey(const Key('history-menu-filter-tasks')));
      await tester.pumpAndSettle();
      final place = window.layout.historyDrawerOf('job:975e0f1b');
      expect(place.filter, HistoryFilter.tasks);
      expect(place.full, isTrue);
    });

    /// The keys of History's own prompt, while its tab is shown.
    FocusNode? promptKeys(WidgetTester tester) => tester
        .widget<TextField>(
          find.byKey(const ValueKey('conversation-prompt-field')),
        )
        .focusNode;

    // «на Консоль переключает только сам пользователь» (the owner's task
    // 74, 2026-12-03): the keys stay with what is seen, not with the
    // console unseen under History.
    testWidgets("on History's tab another session's, shown on its own, "
        'gives the keys to its prompt, not to the console under it', (
      tester,
    ) async {
      final (controller, consoles) = await console(tester);
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      expect(promptKeys(tester)!.hasPrimaryFocus, isTrue);
      window.setHistoryDrawerOf(
        'job:aaaaaaaa',
        window.layout.historyDrawerOf('job:aaaaaaaa').copyWith(full: true),
      );

      await show(tester, controller, consoles, 'aaaaaaaa');
      expect(find.byKey(const ValueKey('history-over')), findsOneWidget);
      expect(promptKeys(tester)!.hasPrimaryFocus, isTrue);
      expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('console'));
    });

    /// The helper's list with the row of the console shown or without it,
    /// captured [at] the fixtures' time or later.
    void rows({required bool its, String at = fixedCapturedAt}) =>
        helper.publish(
          snapshotJson(
            capturedAt: at,
            agents: [
              if (its) agentSessionJson(id: 'it', jobId: '975e0f1b'),
              agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
            ],
          ),
        );

    final summary = find.byKey(const ValueKey('session-words-field'));

    // The same word: a row the helper loses for a while — as it reconnects
    // — takes neither History's tab away nor the keys of its prompt, nor
    // the summary over its page or the way its prompt goes, and the console
    // under it stays where it was. «почини и то, что в бэклог ушло» (the
    // owner, 2026-12-03).
    testWidgets("History's tab stays shown, its prompt with the keys and its "
        "way, while the session's row is gone for a while", (tester) async {
      await console(tester);
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      final prompt = promptKeys(tester)!;
      expect(prompt.hasPrimaryFocus, isTrue);
      expect(summary, findsOneWidget);
      expect(chosenWays.takesPrompt('it'), isTrue);
      final area = areaHeight(tester);

      rows(its: false);
      await tester.pumpAndSettle();
      expect(find.byType(ConsoleView), findsOneWidget);
      expect(find.byKey(const ValueKey('file-tab-history')), findsOneWidget);
      expect(find.byKey(const ValueKey('history-over')), findsOneWidget);
      expect(prompt.hasPrimaryFocus, isTrue);
      expect(areaHeight(tester), area);
      expect(summary, findsOneWidget, reason: 'the page does not jump');
      expect(chosenWays.takesPrompt('it'), isTrue, reason: 'it still sends');
      expect(chosenWays.takes('it'), isTrue, reason: 'suggestions still go');

      rows(its: true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('history-over')), findsOneWidget);
      expect(prompt.hasPrimaryFocus, isTrue);
      expect(areaHeight(tester), area);
      expect(summary, findsOneWidget);
    });

    // «при переключении в Консоль возвращай ей фокус» (the owner's task
    // 74, 2026-12-04): the console's tab pressed from History's, the keys
    // go to the console wherever they stood — History's prompt, or nowhere
    // after a press on its header.
    testWidgets("the console's tab pressed from History's gives the console "
        'the keys, wherever they stood', (tester) async {
      await console(tester);
      final history = find.byKey(const ValueKey('file-tab-history'));
      final consoleTab = find.text(words.fileTabConsole);

      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(promptKeys(tester)!.hasPrimaryFocus, isTrue);
      await tester.tap(consoleTab);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');

      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(promptKeys(tester)!.hasPrimaryFocus, isTrue);
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      expect(promptKeys(tester)!.hasFocus, isFalse);
      await tester.tap(consoleTab);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');

      // A dialog over the window keeps its keys: the tab switched under it,
      // as ⌘Y from the menu bar switches it, either way.
      await tester.tap(history);
      await tester.pumpAndSettle();
      final dialogKeys = FocusNode(debugLabel: 'dialog');
      addTearDown(dialogKeys.dispose);
      unawaited(
        showDialog<void>(
          context: tester.element(history),
          builder: (_) => Dialog(
            child: Focus(
              focusNode: dialogKeys,
              autofocus: true,
              child: const SizedBox.square(dimension: 40),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(dialogKeys.hasPrimaryFocus, isTrue);
      void shown({required bool full}) => window.setHistoryDrawerOf(
        'job:975e0f1b',
        window.layout.historyDrawerOf('job:975e0f1b').copyWith(full: full),
      );
      shown(full: false);
      await tester.pumpAndSettle();
      expect(dialogKeys.hasPrimaryFocus, isTrue);
      shown(full: true);
      await tester.pumpAndSettle();
      expect(dialogKeys.hasPrimaryFocus, isTrue);
      Navigator.of(tester.element(find.byType(Dialog))).pop();
      await tester.pumpAndSettle();
    });

    // «ещё баг: могу выделить текст в шапке Беседы, но он не копируется
    // со Cmd-C» (the owner's task 381, 2026-12-16): a press on the header
    // took the keys from History's prompt, and Command-C, which the frame
    // round the console copies the header's words with, found them nowhere.
    // The entries gone up over the page are the header since task 614.
    testWidgets("on History's tab words chosen in its header go to the "
        'clipboard on Command-C, wherever the keys stood', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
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
      final said = [
        {
          'kind': 'task',
          'text': 'writing the field test',
          'at': fixedCapturedAt,
        },
        for (var i = 0; i < 80; i++)
          {'kind': 'answer', 'text': 'answer $i', 'at': fixedCapturedAt},
      ];
      helper.reply('describe_conversation', {
        'key': 'claude:header',
        'entries': said,
        'next': said.length,
        'reset': false,
      });
      final consoles = tabConsoles();
      final controller = await open(
        tester,
        consoles: consoles,
        window: window,
        snapshot: snapshotJson(
          agents: [
            {
              ...agentSessionJson(id: 'it', jobId: '975e0f1b'),
              'conversation': {'key': 'claude:header', 'length': said.length},
            },
            agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
          ],
        ),
      );
      await show(tester, controller, consoles, '975e0f1b');
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      final prompt = promptKeys(tester)!;
      expect(prompt.hasPrimaryFocus, isTrue);

      Future<void> chooseTheLine() async {
        final line = tester.getRect(
          find.byKey(const ValueKey('conversation-pin-task-0')),
        );
        final mouse = await tester.startGesture(
          line.centerLeft + const Offset(1, 0),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await mouse.moveTo(line.centerRight - const Offset(1, 0));
        await tester.pump();
        await mouse.up();
        await tester.pump();
        await mouse.removePointer();
        await tester.pump();
      }

      Future<void> commandC() async {
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.metaLeft,
          platform: 'macos',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.metaLeft,
          platform: 'macos',
        );
        await tester.pump();
      }

      await chooseTheLine();
      expect(prompt.hasPrimaryFocus, isTrue, reason: 'the press took none');
      await commandC();
      expect(copied, ['writing the field test']);

      // From nowhere, as a press beside the prompt leaves them: back to it.
      prompt.unfocus();
      await tester.pump();
      expect(prompt.hasFocus, isFalse);
      await chooseTheLine();
      expect(prompt.hasPrimaryFocus, isTrue);
      await commandC();
      expect(copied, ['writing the field test', 'writing the field test']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // And on the console's tab the row gone and back moves nothing: the
    // console keeps the keys and its height.
    testWidgets("on the console's tab the session's row gone for a while and "
        'back keeps the keys with the console', (tester) async {
      await console(tester);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');
      final area = areaHeight(tester);

      rows(its: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file-tab-history')), findsOneWidget);
      expect(areaHeight(tester), area);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');

      rows(its: true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file-tab-history')), findsOneWidget);
      expect(areaHeight(tester), area);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');
    });

    // A row the lists have missed as long as the files beside it wait for
    // ([fileTabsPatience]) is gone: History's tab goes with it, a deleted
    // session's not kept for ever.
    testWidgets("a row missed for the files' patience takes History's tab "
        'with it', (tester) async {
      await console(tester);
      final tab = find.byKey(const ValueKey('file-tab-history'));
      final start = DateTime.parse(fixedCapturedAt);
      String later(Duration by) => start.add(by).toIso8601String();

      rows(
        its: false,
        at: later(fileTabsPatience - const Duration(seconds: 1)),
      );
      await tester.pumpAndSettle();
      expect(tab, findsOneWidget);

      rows(its: false, at: later(fileTabsPatience));
      await tester.pumpAndSettle();
      expect(tab, findsNothing);
      expect(find.byType(ConsoleView), findsOneWidget);
    });

    testWidgets("back from a file on History's tab, its prompt has the keys, "
        'though they were elsewhere as the file was shown', (tester) async {
      final elsewhere = FocusNode(debugLabel: 'elsewhere');
      addTearDown(elsewhere.dispose);
      final (_, consoles) = await console(
        tester,
        aside: Focus(focusNode: elsewhere, child: const SizedBox(height: 4)),
      );
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      // As the Explorer's tree opens one: the keys out of the console's area.
      elsewhere.requestFocus();
      await tester.pump();
      await cmdClick(tester, consoles, a);
      expect(find.byType(MarkdownView), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownView), findsNothing);
      expect(promptKeys(tester)!.hasPrimaryFocus, isTrue);
    });

    testWidgets("from History's tab to a file and on to the console's tab, "
        'the console has the keys', (tester) async {
      final (_, consoles) = await console(tester);
      await tester.tap(find.byKey(const ValueKey('file-tab-history')));
      await tester.pumpAndSettle();
      expect(promptKeys(tester)!.hasPrimaryFocus, isTrue);
      await cmdClick(tester, consoles, a);
      expect(find.byType(MarkdownView), findsOneWidget);

      await tester.tap(find.text(words.fileTabConsole));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('history-over')), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');
    });

    testWidgets('a file shown takes the keys', (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      final keys = FocusManager.instance.primaryFocus?.context;
      expect(keys?.findAncestorWidgetOfExactType<MarkdownView>(), isNotNull);
    });

    testWidgets('the same file again shows its tab, no second one', (
      tester,
    ) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      await cmdClick(tester, consoles, b);
      await cmdClick(tester, consoles, a);
      expect(
        window.layout.fileTabs['job:975e0f1b'],
        FileTabs(files: [a, b], shown: a),
      );
      expect(find.text('a.md'), findsOneWidget);
      expect(find.text('b.md'), findsOneWidget);
    });

    testWidgets('each row has its own tabs', (tester) async {
      final (controller, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      await show(tester, controller, consoles, 'aaaaaaaa');
      expect(find.text('a.md'), findsNothing);
      await cmdClick(tester, consoles, b);
      expect(find.text('b.md'), findsOneWidget);
      expect(find.text('a.md'), findsNothing);
      await show(tester, controller, consoles, '975e0f1b');
      expect(find.text('a.md'), findsOneWidget);
      expect(find.text('b.md'), findsNothing);
    });

    testWidgets('a console moved by ← keeps its own tabs', (tester) async {
      final (controller, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      consoles.conductor.shown!.follow('bbbbbbbb');
      await tester.pumpAndSettle();
      expect(centreTabsKey(controller, consoles.conductor), 'job:975e0f1b');
      expect(find.text('a.md'), findsOneWidget);
    });

    testWidgets('a file no longer shown is let go of', (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      final shown = tester
          .widget<MarkdownView>(find.byType(MarkdownView))
          .document;
      await tester.tap(find.text(words.fileTabConsole));
      await tester.pumpAndSettle();
      final files = tester
          .widget<CentrePages>(find.byType(CentrePages))
          .watchedFiles;
      expect(identical(files.hold(a), shown), isFalse);
      files.release(a);
    });

    group("a new tracker item's tab", () {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';

      /// The centre over the console, a new task's tab of [project] open
      /// and shown, the helper answering an empty list; the book, and the
      /// tab's path.
      Future<(TrackerBook, String)> newTab(WidgetTester tester) async {
        helper.reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'items': <Object?>[],
          'aliases': <String, Object?>{},
          'notes': null,
        });
        late TrackerBook book;
        await console(
          tester,
          tracker: (controller) => book = TrackerBook(controller),
        );
        final path = trackerNewTabPath(project, book.newDraftId());
        window.openFileTab(job, path);
        await tester.pumpAndSettle();
        return (book, path);
      }

      testWidgets('shows its view, and closes at once when empty', (
        tester,
      ) async {
        await newTab(tester);
        expect(find.byType(TrackerNewView), findsOneWidget);

        await tester.tap(find.byTooltip(words.fileTabClose));
        await tester.pumpAndSettle();
        expect(find.text(words.trackerNewDiscardAsk), findsNothing);
        expect(window.layout.fileTabs[job], isNull);
      });

      testWidgets('with words asks before it closes', (tester) async {
        final (book, path) = await newTab(tester);
        await tester.enterText(
          find.byKey(const ValueKey('tracker-new-title')),
          'Pay by card',
        );
        await tester.pump();

        await tester.tap(find.byTooltip(words.fileTabClose));
        await tester.pumpAndSettle();
        expect(find.text(words.trackerNewDiscardAsk), findsOneWidget);
        await tester.tap(find.text(words.stopCancel));
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job]?.files, [path]);
        expect(book.newDraft(path)?.title, 'Pay by card');

        await tester.tap(find.byTooltip(words.fileTabClose));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('tracker-new-discard')));
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job], isNull);
        expect(book.newDraft(path), isNull);
      });

      testWidgets('becomes the tab of the task made, in its place', (
        tester,
      ) async {
        final (book, path) = await newTab(tester);
        window.openFileTab(job, a);
        window.moveFileTab(job, a, 0);
        window.showFileTab(job, path);
        await tester.pumpAndSettle();
        helper.reply('tracker_change', {
          'project': project,
          'exists': true,
          'revision': 2,
          'items': <Object?>[],
          'aliases': <String, Object?>{},
          'notes': null,
          'made': 15,
        });
        await tester.enterText(
          find.byKey(const ValueKey('tracker-new-title')),
          'Pay by card',
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('tracker-new-create')));
        await tester.pumpAndSettle();

        final made = trackerTabPath(project, TrackerNumber(15));
        expect(
          window.layout.fileTabs[job],
          FileTabs(files: [a, made], shown: made),
        );
        expect(book.newDraft(path), isNull);
        expect(find.byType(TrackerNewView), findsNothing);
      });

      testWidgets('while creating, its close keeps it without asking', (
        tester,
      ) async {
        final (book, path) = await newTab(tester);
        helper
          ..reply('tracker_change', {
            'project': project,
            'exists': true,
            'revision': 2,
            'items': <Object?>[],
            'aliases': <String, Object?>{},
            'notes': null,
            'made': 15,
          })
          ..hold('tracker_change');
        await tester.enterText(
          find.byKey(const ValueKey('tracker-new-title')),
          'Pay by card',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('tracker-new-create')));
        await tester.pump();

        await tester.tap(find.byTooltip(words.fileTabClose));
        await tester.pumpAndSettle();
        expect(find.text(words.trackerNewDiscardAsk), findsNothing);
        expect(window.layout.fileTabs[job]?.files, [path]);

        helper.letGo('tracker_change');
        await tester.pumpAndSettle();
        final made = trackerTabPath(project, TrackerNumber(15));
        expect(window.layout.fileTabs[job]?.files, [made]);
        expect(book.newDraft(path), isNull);
      });

      // The view is let go while it makes the task: what it was given is
      // what tells the window of the task made (task 160).
      testWidgets('let go while creating, still becomes the task made', (
        tester,
      ) async {
        final (book, path) = await newTab(tester);
        window.openFileTab(job, a);
        window.moveFileTab(job, a, 0);
        window.showFileTab(job, path);
        await tester.pumpAndSettle();
        helper
          ..reply('tracker_change', {
            'project': project,
            'exists': true,
            'revision': 2,
            'items': <Object?>[],
            'aliases': <String, Object?>{},
            'notes': null,
            'made': 15,
          })
          ..hold('tracker_change');
        await tester.enterText(
          find.byKey(const ValueKey('tracker-new-title')),
          'Pay by card',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('tracker-new-create')));
        await tester.pump();

        window.showFileTab(job, a);
        await tester.pumpAndSettle();
        expect(find.byType(TrackerNewView), findsNothing);

        helper.letGo('tracker_change');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final made = trackerTabPath(project, TrackerNumber(15));
        expect(
          window.layout.fileTabs[job],
          FileTabs(files: [a, made], shown: a),
        );
        expect(book.newDraft(path), isNull);
      });
    });

    // The review of task 599, finding 3: a field the plate does not show let
    // go of the words chosen.
    testWidgets('of the fields of a task held, the important alone let go of '
        'the words chosen, and their numbers open pages', (tester) async {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      Map<String, Object?> list(int revision, Map<String, String> fields) => {
        'project': project,
        'exists': true,
        'revision': revision,
        'items': [
          {
            'number': 13,
            'folder': '13-feed',
            'is_epic': false,
            'title': 'The feed',
            'status': 'working',
            'order': 1024,
            'type': 'feature',
            'fields': fields,
          },
        ],
        'aliases': <String, Object?>{},
        'notes': null,
        'workflow': {
          'origin': 'standard',
          'problems': <Object?>[],
          'cycles': {
            'task': [
              {'id': 'build', 'name': 'Build'},
            ],
            'epic': <Object?>[],
          },
          'types': [
            trackerTypeJson(
              'feature',
              fields: [
                trackerFieldJson(
                  'tickets',
                  'text',
                  important: true,
                  links: {'TT-{n}': 'https://jira.example/browse/TT-{n}'},
                ),
                trackerFieldJson('note', 'text'),
              ],
            ),
          ],
          'default_type': 'feature',
        },
      };
      late TrackerBook book;
      await console(
        tester,
        tracker: (controller) => book = TrackerBook(controller),
      );
      Future<String> said(int revision, Map<String, String> fields) async {
        helper.reply('tracker_list', list(revision, fields));
        await tester.runAsync(() async {
          if (revision == 1) {
            await book.watch(project);
          } else {
            helper.publish(
              snapshotJson(
                  agents: [agentSessionJson(id: 'it', jobId: '975e0f1b')],
                )
                ..['trackers'] = [
                  {'project': project, 'revision': revision},
                ],
            );
          }
          await pumpEventQueue();
        });
        window.holdTrackerTabs({
          job: [trackerTabPath(project, TrackerNumber(13))],
        });
        await tester.pumpAndSettle();
        expect(book.list(project)!.items.single.fields, fields);
        return tester
            .widget<ConversationView>(find.byType(ConversationView))
            .heldTasks!
            .said;
      }

      await _pressHistoryTab(tester);
      final first = await said(1, {'tickets': 'TT-1', 'note': 'one'});
      expect(first, contains('TT-1'));
      expect(await said(2, {'tickets': 'TT-1', 'note': 'two'}), first);
      expect(
        await said(3, {'tickets': 'TT-2', 'note': 'two'}),
        contains('TT-2'),
      );

      // Task 602: under the words chosen, a press on it is the link's.
      await tester.tapOnText(find.textRange.ofSubstring('TT-2'));
      await tester.pump();
      expect(opener.asked, [Uri.parse('https://jira.example/browse/TT-2')]);
      expect(find.byType(TrackerTaskView), findsNothing);
    });

    /// «первой строкой над "Задачей" поместить задачу трекера с её
    /// состоянием и этапом. ... по нажатию открывать задачу» (the owner's
    /// task 80, 2026-12-04).
    testWidgets("the task a session holds heads its Conversation's summary, "
        'a press on it shows its tab', (tester) async {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      final item = {
        'number': 13,
        'folder': '13-feed',
        'is_epic': false,
        'epic': null,
        'title': 'The *feed*',
        'status': 'working',
        'order': 1024,
        'created': '2026-11-19T15:40:00+05:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
      };
      helper
        ..reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'items': [item],
          'aliases': <String, Object?>{},
          'notes': null,
        })
        ..reply('tracker_task', {
          'item': item,
          'folder': '$project/.saqlume/tracker/13-feed',
          'body': 'Pictures in the feed, please.',
          'entries': <Object?>[],
        });
      late TrackerBook book;
      await console(
        tester,
        tracker: (controller) => book = TrackerBook(controller),
      );
      await tester.runAsync(() => book.watch(project));
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      // Its plate at the top of the Conversation since task 237: the title
      // as written, its number apart.
      final held = find.byKey(const ValueKey('held-13'));
      expect(held, findsNothing);

      // In the full view, which has the pill of a task plainly at work.
      window.setHeldViewOf(job, HeldView.full);
      final path = trackerTabPath(project, TrackerNumber(13));
      window.holdTrackerTabs({
        job: [path],
      });
      await tester.pumpAndSettle();
      expect(held, findsOneWidget);
      expect(tester.widget<Text>(held).textSpan!.toPlainText(), 'The *feed*');
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('held-13-number'))).data,
        '#13',
      );
      // Its folder is the page's too, which reads a file named alone there
      // (task 86), with its number, which a menu of several says.
      expect(
        tester
            .widget<ConversationView>(find.byType(ConversationView))
            .heldTasks
            ?.folders,
        [(number: 13, folder: '$project/.saqlume/tracker/13-feed')],
      );
      // The panel's pill, as its row draws it (task 82).
      String pillWords() => tester
          .widget<TrackerPill>(
            find.descendant(
              of: find.byKey(const ValueKey('held-13-state')),
              matching: find.byType(TrackerPill),
            ),
          )
          .words;
      expect(pillWords(), words.trackerStatusPill('working'));
      expect(window.layout.fileTabs[job]?.shown, isNot(path));

      // Handed over: the tracker read anew says so, the tabs as they were.
      helper.reply('tracker_list', {
        'project': project,
        'exists': true,
        'revision': 3,
        'items': [
          {...item, 'status': 'review'},
        ],
        'aliases': <String, Object?>{},
        'notes': null,
      });
      helper.publish(
        snapshotJson(
            agents: [
              agentSessionJson(id: 'it', jobId: '975e0f1b'),
              agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
            ],
          )
          ..['trackers'] = [
            {'project': project, 'revision': 3},
          ],
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      // It waits for the owner: its pill says so, no «!» calls (task 82).
      expect(pillWords(), words.trackerStatusPill('review'));
      expect(find.text('!'), findsNothing);

      // Resting on its line, its tab or its page's title opens no card:
      // «убери показ карточки задачи из Беседы, из Задачи, из таба Задачи»
      // (the owner's task 115, 2026-12-05), after a card over each from
      // task 74 (2026-12-04) and that morning.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      final card = find.byType(TrackerTaskCard);
      await mouse.moveTo(tester.getCenter(held));
      await tester.pump(const Duration(milliseconds: 600));
      expect(card, findsNothing);
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(
        tester.getTopLeft(held) + const Offset(8, 6),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(window.layout.fileTabs[job]?.shown, path);
      final tab = find.descendant(
        of: find.byType(FileTabsBar),
        matching: find.text('#13'),
      );
      await mouse.moveTo(tester.getCenter(tab));
      await tester.pump(const Duration(milliseconds: 600));
      expect(card, findsNothing);
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      expect(window.layout.fileTabs[job]?.shown, isNot(path));
      await mouse.removePointer();

      await tester.tapAt(
        tester.getTopLeft(held) + const Offset(8, 6),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(window.layout.fileTabs[job]?.shown, path);

      // Its tab closed, the session holding it still: the summary names
      // it still, and a press there opens its tab again (task 238,
      // requirement 8; the risk 6 of its design).
      await tester.tap(_closeOfTab('#13'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(window.layout.fileTabs[job]?.files, isNot(contains(path)));
      expect(window.layout.fileTabs[job]?.held, [path]);
      expect(tab, findsNothing);
      expect(held, findsOneWidget);
      await tester.tapAt(
        tester.getTopLeft(held) + const Offset(8, 6),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(window.layout.fileTabs[job]?.shown, path);
      expect(tab, findsOneWidget);

      // The session says no folder, and its page has the buttons of its
      // own project's card all the same: «нет кнопки запуска задачи
      // в самостоятельном окне задачи» (the owner's task 157).
      expect(find.byKey(const ValueKey('tracker-heading-mode')), findsOne);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tracker-heading-work')),
          matching: find.byKey(const ValueKey('tracker-card-remove-13')),
        ),
        findsOne,
      );
      // A task of the session's own project: its page has its card's
      // buttons but the one that opens the page, «во вкладку задачи добавь
      // все недостающие кнопки из карточки Задачи» (the owner's task 115,
      // 2026-12-05). Its folder written from home, as the helper writes it.
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(id: 'it', jobId: '975e0f1b', cwd: '~/dev/app'),
            agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
          ],
        ),
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      final work = find.byKey(const ValueKey('tracker-heading-work'));
      expect(
        find.descendant(
          of: work,
          matching: find.byKey(const ValueKey('tracker-card-remove-13')),
        ),
        findsOne,
      );
      expect(find.byKey(const ValueKey('tracker-card-open-13')), findsNothing);
      // No ⋯: the mode is set in its «Mode ▾», «кнопку ... убери» (the
      // owner's task 115, 2026-12-05).
      expect(find.byKey(const ValueKey('tracker-task-more-13')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('tracker-tab-mode')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tracker-tab-mode-auto')), findsOne);
    });

    testWidgets('what a task changed stands in a tab of its own, once, on '
        'the part asked for, and its book goes with the tab', (tester) async {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      helper
        ..reply('describe_task_changes', summaryJson())
        ..reply('task_changes_files', {
          'files': [changedFile('lib/a.dart', old: 'a1', now: 'a2')],
        });
      await console(tester, tracker: TrackerBook.new);
      final open = tester
          .widget<CentrePages>(find.byType(CentrePages))
          .links
          .taskChanges!;
      final path = trackerChangesTabPath(project, 13);
      open(
        project,
        13,
        at: const ChangesNear.review(stage: 'design', round: 1),
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(window.layout.fileTabs[job]?.shown, path);
      expect(
        find.descendant(
          of: find.byType(FileTabsBar),
          matching: find.text('Changes #13'),
        ),
        findsOneWidget,
      );
      TaskChangesBook shown() =>
          tester.widget<TaskChangesView>(find.byType(TaskChangesView)).book;
      final book = shown();
      expect(book.choice, const ChangesStretches(2, 2));

      // Asked for again, with no part named: the same tab, where it was.
      open(project, 13);
      await tester.pumpAndSettle();
      expect(
        window.layout.fileTabs[job]?.files.where((file) => file == path),
        hasLength(1),
      );
      expect(shown(), same(book));
      expect(book.choice, const ChangesStretches(2, 2));

      // What it stood on is kept with the tab.
      await tester.pump(const Duration(seconds: 2));
      expect(
        window.layout.fileTabs[job]?.anchors[path],
        startsWith('?part=2-2'),
      );

      await tester.tap(
        _closeOfTab('Changes #13'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.byType(TaskChangesView), findsNothing);
      expect(() => book.addListener(() {}), throwsFlutterError);
      expect(tester.takeException(), isNull);
    });

    testWidgets('what a session changed stands in a tab by its name, on the '
        'message asked for, and leads to the changes of a task it held', (
      tester,
    ) async {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      final summary = summaryJson();
      final stretches = summary['stretches']! as List<Object?>;
      helper
        ..reply('describe_task_changes', {
          ...summary,
          'record': 'k3f9x2ab',
          'project': project,
          'stretches': [
            for (final (index, stretch) in stretches.indexed)
              {
                ...stretch! as Map<String, Object?>,
                'kind': index == 0 ? 'task' : 'message',
                if (index == 0) 'tasks': [13] else 'said': 'do $index',
                'said_of': index,
              },
          ],
          'totals': [summary['total']],
        })
        ..reply('task_changes_files', {
          'files': [changedFile('lib/a.dart', old: 'a1', now: 'a2')],
        });
      await console(tester, tracker: TrackerBook.new);
      final links = tester.widget<CentrePages>(find.byType(CentrePages)).links;
      expect(
        await tester.runAsync(() => links.sessionChangedAfter!('claude-s1')),
        {0: 1, 1: 2, 2: 3},
      );
      links.sessionChanges!('claude-s1', from: 2);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      final path = sessionChangesTabPath('claude-s1');
      expect(window.layout.fileTabs[job]?.shown, path);
      expect(
        find.descendant(
          of: find.byType(FileTabsBar),
          matching: find.text('Session changes'),
        ),
        findsOneWidget,
      );
      final book = tester
          .widget<TaskChangesView>(find.byType(TaskChangesView))
          .book;
      expect(book.of, const ChangesOfSession('claude-s1'));
      expect(book.choice, const ChangesStretches(2, 2));
      // The right panel lists them on the centre's own books (task 483), and
      // a press on a task there comes here.
      final listed = links.changesShown!()!;
      expect(listed.book, same(book));
      listed.onTask(13);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(
        window.layout.fileTabs[job]?.shown,
        trackerChangesTabPath(project, 13),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets("the comments on a session's changes go by the name those "
        'are kept under, and a packet opens on its first', (tester) async {
      const project = '/Users/owner/dev/app';
      final summary = summaryJson();
      Map<String, Object?> changes(String record) => {
        ...summary,
        'record': record,
        'project': project,
        'line_comments': true,
        'stretches': [
          for (final stretch in summary['stretches']! as List<Object?>)
            {...stretch! as Map<String, Object?>, 'kind': 'message'},
        ],
        'totals': [summary['total']],
      };
      final place = LinePlace(
        file: 'lib/a.dart',
        now: (blob: 'a2', from: 1, to: 1),
        code: const ['+one'],
        at: edgeTime(1),
      );
      final asked = <Object?>[];
      helper
        ..reply('describe_task_changes', changes('k3f9x2ab'))
        ..reply('task_changes_files', {
          'files': [changedFile('lib/a.dart', old: 'a1', now: 'a2')],
        })
        ..replyBy('session_comments', (payload) {
          asked.add(payload['record']);
          return {
            'line_comments': {
              'packets': [
                {'number': 2, 'id': 'p2', 'at': 1, 'delivered': 1},
              ],
              'comments': [
                {
                  'number': 1,
                  'id': 'c1',
                  'place': place.toJson(),
                  'thread': [
                    {'packet': 2, 'text': 'Why?'},
                  ],
                  'closed': false,
                },
              ],
            },
          };
        });
      await console(tester, tracker: TrackerBook.new);
      Future<void> settle() async {
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
      }

      final links = tester.widget<CentrePages>(find.byType(CentrePages)).links;
      links.sessionChanges!(
        'claude-s1',
        packet: (record: 'k3f9x2ab', number: 2),
      );
      for (var i = 0; i < 3; i++) {
        await settle();
      }
      TaskChangesView view() =>
          tester.widget<TaskChangesView>(find.byType(TaskChangesView));
      final comments = view().comments!;
      expect(comments.takes, isTrue);
      expect(comments.at, 'c1');
      expect(asked.toSet(), {'k3f9x2ab'});
      expect(
        comments.reader.to,
        LineCommentsTo.nobody,
        reason: 'no row has this conversation',
      );
      for (final (state, to, working) in [
        ('activeInferred', LineCommentsTo.noteAtWork, true),
        ('idleInferred', LineCommentsTo.noteWhenWritten, false),
      ]) {
        helper.publish(
          snapshotJson(
            agents: [
              {
                ...agentSessionJson(id: 'it', jobId: '975e0f1b', state: state),
                'conversation': {'key': 'claude:s1', 'length': 1},
                'changes': 3,
              },
            ],
          ),
        );
        await settle();
        expect(view().comments, same(comments));
        expect(comments.reader.to, to, reason: 'the window types into none');
        expect(comments.reader.working, working);
      }

      // Cleared and begun anew: other changes, other comments.
      helper.reply('describe_task_changes', changes('m7new'));
      view().book.retry();
      await settle();
      expect(view().comments, isNot(same(comments)));
      expect(asked.last, 'm7new');
      expect(() => comments.addListener(() {}), throwsFlutterError);
      expect(tester.takeException(), isNull);
    });

    // A periodic task's plate wears its violet alarm clock where a task's
    // wears its kind, and it takes no press: a periodic task has no kind
    // to turn (task 324).
    testWidgets("a periodic task's plate wears its alarm clock, which takes "
        'no press', (tester) async {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      final item = {
        'number': 13,
        'folder': '13-feed',
        'is_epic': false,
        'epic': null,
        'title': 'The feed',
        'status': 'working',
        'order': 1024,
        'created': '2026-11-19T15:40:00+05:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
        'is_routine': true,
        'routine': {'status': 'open', 'runner': 'agent', 'rule': 'daily 09:00'},
      };
      helper
        ..reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'items': [item],
          'aliases': <String, Object?>{},
          'notes': null,
        })
        ..reply('tracker_task', {
          'item': item,
          'folder': '$project/.saqlume/tracker/13-feed',
          'body': 'Read the news.',
          'entries': <Object?>[],
        });
      late TrackerBook book;
      await console(
        tester,
        tracker: (controller) => book = TrackerBook(controller),
      );
      await tester.runAsync(() => book.watch(project));
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      window.holdTrackerTabs({
        job: [trackerTabPath(project, TrackerNumber(13))],
      });
      await tester.pumpAndSettle();

      final sign = find.byKey(const ValueKey('held-13-type-periodic'));
      expect(sign, findsOneWidget);
      final mark = tester.widget<AgentMark>(
        find.descendant(of: sign, matching: find.byType(AgentMark)),
      );
      // A repeating one's arrows (task 393).
      expect(mark.sign, AgentSign.repeat);
      expect(
        mark.color,
        trackerRoutineColour(Theme.of(tester.element(sign)).brightness),
      );
      expect(
        find.descendant(of: sign, matching: find.byType(PlainPress)),
        findsNothing,
      );
    });

    /// The tracker of [project] with task 13 open, outside an epic, nobody
    /// holding it.
    Map<String, Object?> openTask(String project) => {
      'number': 13,
      'folder': '13-feed',
      'is_epic': false,
      'epic': null,
      'title': 'The feed',
      'status': 'open',
      'order': 1024,
      'created': '2026-11-19T15:40:00+05:00',
      'closed': null,
      'entries': 0,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
    };

    void replyTracker(String project) => helper
      ..reply('tracker_list', {
        'project': project,
        'exists': true,
        'revision': 1,
        'items': [openTask(project)],
        'aliases': <String, Object?>{},
        'notes': null,
      })
      ..reply('tracker_task', {
        'item': openTask(project),
        'folder': '$project/.saqlume/tracker/13-feed',
        'body': 'Pictures in the feed, please.',
        'entries': <Object?>[],
      });

    // «сейчас нет кнопки запуска задачи в самостоятельном окне задачи»
    // (the owner's task 157): a task read with no console beside it has its
    // card's buttons, and ▶ starts a new session at once, there
    // being no current one to take it.
    testWidgets(
      "a task on its project's page has its card's buttons, ▶ starting a "
      'new session at once',
      (tester) async {
        const project = '/Users/owner/dev/app';
        replyTracker(project);
        final started = <NewSessionStart>[];
        late TrackerBook book;
        final shownProject = ShownProject();
        addTearDown(shownProject.dispose);
        final controller = await open(
          tester,
          window: window,
          shownProject: shownProject,
          tracker: (controller) =>
              book = TrackerBook(controller)
                ..sessions = fakeSessions(started: started),
        );
        await tester.runAsync(() => book.watch(project));
        window.openFileTab(
          projectPageKey('~/dev/app'),
          trackerTabPath(project, TrackerNumber(13)),
        );
        controller.showProject('~/dev/app');
        await tester.pumpAndSettle();

        final work = find.byKey(const ValueKey('tracker-heading-work'));
        expect(
          find.descendant(
            of: work,
            matching: find.byKey(const ValueKey('tracker-card-remove-13')),
          ),
          findsOne,
        );
        final play = find.descendant(
          of: work,
          matching: find.byKey(const ValueKey('tracker-play-13')),
        );
        expect(play, findsOne);
        await tester.tap(play);
        await tester.pumpAndSettle();
        expect(
          find.text(words.trackerToCurrentSession),
          findsNothing,
          reason: 'no menu',
        );
        final start = started.single as NewSessionForTracker;
        expect(start.folder, project);
        expect(start.prompt, words.trackerDoTaskPrompt(13, 'The feed'));
      },
    );

    // The review of task 157's design, finding 1: the console shown tells
    // the panel its «To the current session» a frame after it is
    // built, and the cards of a task's tab kept the one of the console
    // shown before until the centre was built again for something else.
    testWidgets("a task's tab over a console another replaced takes the "
        "new console's «To the current session»", (tester) async {
      const project = '/Users/owner/dev/app';
      replyTracker(project);
      late TrackerBook book;
      final shownProject = ShownProject();
      addTearDown(shownProject.dispose);
      final consoles = tabConsoles();
      final controller = await open(
        tester,
        consoles: consoles,
        window: window,
        shownProject: shownProject,
        tracker: (controller) =>
            book = TrackerBook(controller)..sessions = fakeSessions(),
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'it', jobId: '975e0f1b', cwd: '~/dev/app'),
            agentSessionJson(id: 'other', jobId: 'aaaaaaaa', cwd: '~/dev/app'),
          ],
        ),
      );
      await tester.runAsync(() => book.watch(project));
      window.openFileTab(
        'job:aaaaaaaa',
        trackerTabPath(project, TrackerNumber(13)),
      );
      await show(tester, controller, consoles, '975e0f1b');
      expect(shownProject.job, '975e0f1b');
      final before = shownProject.send;

      await show(tester, controller, consoles, 'aaaaaaaa');
      expect(shownProject.job, 'aaaaaaaa');
      expect(shownProject.send, isNot(before));
      final cards = tester.widget<TrackerHeldCards>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('tracker-play-13')),
              matching: find.byType(TrackerHeldCards),
            )
            .first,
      );
      expect(cards.project, project);
      expect(cards.onSend, shownProject.send);
    });

    // The review of task 157, finding 1: with the same task's tab over both
    // consoles, the tab's page outlived the move from one to the other, and
    // its ▶ kept the «To the current session» of the console left: the
    // owner's words went to a console not shown.
    testWidgets("«To the current session» of a task's tab goes to the console "
        'shown, its tab over the console left too', (tester) async {
      const project = '/Users/owner/dev/app';
      replyTracker(project);
      late TrackerBook book;
      final shownProject = ShownProject();
      addTearDown(shownProject.dispose);
      final consoles = tabConsoles();
      final controller = await open(
        tester,
        consoles: consoles,
        window: window,
        shownProject: shownProject,
        tracker: (controller) =>
            book = TrackerBook(controller)..sessions = fakeSessions(),
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'it', jobId: '975e0f1b', cwd: '~/dev/app'),
            agentSessionJson(id: 'other', jobId: 'aaaaaaaa', cwd: '~/dev/app'),
          ],
        ),
      );
      await tester.runAsync(() => book.watch(project));
      for (final job in ['975e0f1b', 'aaaaaaaa']) {
        window.openFileTab(
          'job:$job',
          trackerTabPath(project, TrackerNumber(13)),
        );
      }
      await show(tester, controller, consoles, '975e0f1b');
      await show(tester, controller, consoles, 'aaaaaaaa');
      await show(tester, controller, consoles, '975e0f1b');
      expect(shownProject.job, '975e0f1b');

      await tester.tap(find.byKey(const ValueKey('tracker-play-13')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.trackerToCurrentSession));
      await tester.pump();
      final conductor = consoles.conductor;
      // The words wait for a prompt no fake console draws.
      expect(conductor.consoleShowing('975e0f1b')!.holdsWords, isTrue);
      expect(
        conductor.consoleShowing('aaaaaaaa')!.holdsWords,
        isFalse,
        reason: 'the console left',
      );
    });

    // The same with the console of another project left: ▶ of the task's
    // tab over its own project's console has the menu, not the dialog.
    testWidgets("▶ of a task's tab has the menu once the console of its "
        "project is shown, another project's left", (tester) async {
      const project = '/Users/owner/dev/app';
      replyTracker(project);
      late TrackerBook book;
      final shownProject = ShownProject();
      addTearDown(shownProject.dispose);
      final consoles = tabConsoles();
      final started = <NewSessionStart>[];
      final controller = await open(
        tester,
        consoles: consoles,
        window: window,
        shownProject: shownProject,
        tracker: (controller) =>
            book = TrackerBook(controller)
              ..sessions = fakeSessions(started: started),
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'it', jobId: '975e0f1b', cwd: '~/dev/app'),
            agentSessionJson(
              id: 'other',
              jobId: 'aaaaaaaa',
              cwd: '~/dev/other',
            ),
          ],
        ),
      );
      await tester.runAsync(() => book.watch(project));
      for (final job in ['975e0f1b', 'aaaaaaaa']) {
        window.openFileTab(
          'job:$job',
          trackerTabPath(project, TrackerNumber(13)),
        );
      }
      await show(tester, controller, consoles, '975e0f1b');
      await show(tester, controller, consoles, 'aaaaaaaa');
      await show(tester, controller, consoles, '975e0f1b');

      await tester.tap(find.byKey(const ValueKey('tracker-play-13')));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerToCurrentSession), findsOneWidget);
      expect(started, isEmpty, reason: 'no dialog');
    });

    // «нужен где-то в Беседе в одном месте список предложений, чтобы не
    // искать их по задачам» (the owner's task 219, 2026-12-08).
    testWidgets('the open offers of the task a session holds stand under '
        'its prompt; a press decides with the owner\'s words and opens no '
        'task; decided anywhere, the offer goes', (tester) async {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      Map<String, Object?> item(List<Map<String, Object?>> offers, String at) =>
          {
            'number': 13,
            'folder': '13-feed',
            'is_epic': false,
            'epic': null,
            'title': 'The feed',
            'status': 'working',
            'order': 1024,
            'created': '2026-11-19T15:40:00+05:00',
            'closed': null,
            'entries': 1,
            'images': 0,
            'header_broken': false,
            'duplicate': false,
            'stamp': at,
            'offers': offers,
          };
      Map<String, Object?> list(int revision, Map<String, Object?> item) => {
        'project': project,
        'exists': true,
        'revision': revision,
        'items': [item],
        'aliases': <String, Object?>{},
        'notes': null,
      };
      final open = item([
        {'number': 1, 'state': 'open'},
        {'number': 2, 'state': 'open'},
      ], 's1');
      helper
        ..reply('tracker_list', list(1, open))
        ..reply('tracker_task', {
          'item': open,
          'folder': '$project/.saqlume/tracker/13-feed',
          'body': 'The feed.',
          'entries': [
            {
              'at': '2026-12-06 10:10',
              'author': 'note',
              'text':
                  'offer 1 by claude app: The parser drops tabs\n'
                  'recommend: drop: Not ours.\n'
                  '\n'
                  'The header loses its tabs.',
            },
            {
              'at': '2026-12-06 10:11',
              'author': 'note',
              'text': 'offer 2 by claude app: The pty leaks\n\nIt does.',
            },
          ],
        });
      late TrackerBook book;
      await console(
        tester,
        tracker: (controller) => book = TrackerBook(controller),
      );
      await tester.runAsync(() => book.watch(project));
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      final line = find.byKey(const ValueKey('conversation-offers-line'));
      expect(line, findsNothing);

      final path = trackerTabPath(project, TrackerNumber(13));
      window.holdTrackerTabs({
        job: [path],
      });
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.text(words.conversationOffers(2)), findsOneWidget);
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(window.layout.offersOf(job), const OffersPlace(open: true));
      expect(find.text('The parser drops tabs'), findsOneWidget);
      expect(
        find.text('#13 The feed · finding from claude app'),
        findsOneWidget,
      );

      // Decided here: the helper answers with the list as it stands.
      helper.reply(
        'tracker_change',
        list(
          2,
          item([
            {'number': 1, 'state': 'drop'},
            {'number': 2, 'state': 'open'},
          ], 's2'),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('conversation-offer-drop')));
      // Held a few seconds before it goes (task 258).
      await tester.pump(heldSendDelay);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      final changes = [
        for (final request in helper.requests)
          if (request.type == 'tracker_change') request.payload,
      ];
      expect(changes.map((payload) => payload['change']), [
        {
          'kind': 'decide_offer',
          'number': 13,
          'offer': 1,
          'decision': 'drop',
          'delivered': false,
        },
      ]);
      expect(find.text(words.conversationOffers(1)), findsOneWidget);
      expect(find.text('The pty leaks'), findsOneWidget);
      expect(window.layout.fileTabs[job]?.shown, isNot(path));

      // Decided in the feed, or in another window: the list read anew.
      helper.reply(
        'tracker_list',
        list(
          3,
          item([
            {'number': 1, 'state': 'drop'},
            {'number': 2, 'state': 'task'},
          ], 's3'),
        ),
      );
      helper.publish(
        snapshotJson(
            agents: [agentSessionJson(id: 'it', jobId: '975e0f1b')],
          )
          ..['trackers'] = [
            {'project': project, 'revision': 3},
          ],
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(line, findsNothing);
      expect(window.layout.offersOf(job), const OffersPlace());
    });

    // Task 267: a question of the session and the stage it handed over, in
    // the same list, answered and accepted as from the task's tab.
    testWidgets('a question and the acceptance of the stage stand there too; '
        'the words typed are the task\'s draft', (tester) async {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      Map<String, Object?> list(int revision, String state) => {
        'project': project,
        'exists': true,
        'revision': revision,
        'items': [
          {
            'number': 13,
            'folder': '13-feed',
            'is_epic': false,
            'epic': null,
            'title': 'The feed',
            'status': 'review',
            'order': 1024,
            'closed': null,
            'stamp': 's$revision',
            'stage': 'design',
            'entered': ['design'],
            'marked': true,
            'wait_since': 4,
            'offers': [
              {'number': 1, 'state': state},
            ],
          },
        ],
        'aliases': <String, Object?>{},
        'notes': null,
        'workflow': {
          'origin': 'standard',
          'problems': <Object?>[],
          'cycles': {
            'task': [
              {'id': 'design', 'name': 'Design', 'gate': true},
              {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
            ],
          },
        },
      };
      helper
        ..reply('tracker_list', list(1, 'ask'))
        ..reply('tracker_task', {
          'item': (list(1, 'ask')['items']! as List).single,
          'folder': '$project/.saqlume/tracker/13-feed',
          'body': 'The feed.',
          'entries': [
            {
              'at': '2026-12-06 10:10',
              'author': 'note',
              'text': 'question 1 by claude app: Tabs?\noption: Yes',
            },
          ],
        });
      late TrackerBook book;
      await console(
        tester,
        tracker: (controller) => book = TrackerBook(controller),
      );
      await tester.runAsync(() => book.watch(project));
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      final path = trackerTabPath(project, TrackerNumber(13));
      window.holdTrackerTabs({
        job: [path],
      });
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.text(words.conversationOffers(2)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('conversation-offers-line')));
      await tester.pumpAndSettle();
      expect(find.text('Tabs?'), findsOneWidget);

      final field = find.descendant(
        of: find.byKey(const ValueKey('tracker-question-1-own')),
        matching: find.byType(EditableText),
      );
      await tester.tap(field);
      await tester.enterText(field, 'One list');
      expect(book.draft(path)?.answers, {1: 'One list'});
      helper.reply('tracker_change', list(2, 'answered'));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(heldSendDelay);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      List<Object?> changes() => [
        for (final request in helper.requests)
          if (request.type == 'tracker_change') request.payload['change'],
      ];
      expect(changes(), [
        {
          'kind': 'answer_question',
          'number': 13,
          'offer': 1,
          'text': 'One list',
          'delivered': false,
        },
      ]);
      expect(book.draft(path), isNull);

      // The question gone, the acceptance is the one left, and free.
      expect(
        find.text(words.conversationAcceptStage('Design')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('conversation-accept-accept')),
      );
      await tester.pump(heldSendDelay);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'accept_stage',
        'number': 13,
        'stage': 'design',
        'since': 4,
      });
    });

    // «Н-А»: the last decided while History is not shown, the block is not
    // there to see it go (the review of task 219, round 1, finding 3).
    group('the last offer decided while the console is shown', () {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      final line = find.byKey(const ValueKey('conversation-offers-line'));
      final opened = find.byKey(const ValueKey('conversation-offers-open'));
      final path = trackerTabPath(project, TrackerNumber(13));

      void listed(int revision, Map<int, String> offers) {
        helper
          ..reply('tracker_list', _offersList(project, revision, offers))
          ..reply('tracker_task', _offersTask(project, revision, offers));
      }

      void published(int revision) => helper.publish(
        snapshotJson(
            agents: [
              agentSessionJson(id: 'it', jobId: '975e0f1b'),
              agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
            ],
          )
          ..['trackers'] = [
            {'project': project, 'revision': revision},
          ],
      );

      testWidgets('History shown again, they are forgotten open; the next '
          'comes folded', (tester) async {
        listed(1, {1: 'open'});
        late TrackerBook book;
        await console(
          tester,
          tracker: (controller) => book = TrackerBook(controller),
        );
        await tester.runAsync(() => book.watch(project));
        window.holdTrackerTabs({
          job: [path],
        });
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        await tester.tap(line);
        await tester.pumpAndSettle();
        expect(opened, findsOneWidget);
        expect(window.layout.offersOf(job), const OffersPlace(open: true));

        await tester.tap(find.byKey(const ValueKey('file-tab-console')));
        await tester.pumpAndSettle();
        expect(line, findsNothing);
        // Decided in the feed, or in another session's Conversation.
        listed(2, {1: 'drop'});
        published(2);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        expect(line, findsNothing);
        expect(window.layout.offersOf(job), const OffersPlace());

        listed(3, {1: 'drop', 2: 'open'});
        published(3);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(line, findsOneWidget);
        expect(opened, findsNothing, reason: 'Н-А: comes folded');
      });

      /// Opens the offers of the session of [job] in its History, then
      /// shows what [away] shows instead: its Conversation's block is gone.
      Future<(AppController, WindowConsoles, TrackerBook)> openThenAway(
        WidgetTester tester,
        Future<void> Function(AppController, WindowConsoles) away,
      ) async {
        listed(1, {1: 'open'});
        late TrackerBook book;
        final (controller, consoles) = await console(
          tester,
          tracker: (controller) => book = TrackerBook(controller),
        );
        await tester.runAsync(() => book.watch(project));
        window.holdTrackerTabs({
          job: [path],
        });
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        await tester.tap(line);
        await tester.pumpAndSettle();
        expect(opened, findsOneWidget);
        expect(window.layout.offersOf(job), const OffersPlace(open: true));
        await away(controller, consoles);
        expect(line, findsNothing);
        return (controller, consoles, book);
      }

      /// The last offer decided and a new one made, History of [job] shown
      /// neither time: the new one comes folded.
      Future<void> decidedThenNew(
        WidgetTester tester,
        Future<void> Function() back,
      ) async {
        listed(2, {1: 'drop'});
        published(2);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        listed(3, {1: 'drop', 2: 'open'});
        published(3);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(
          window.layout.offersOf(job),
          const OffersPlace(),
          reason: 'Н-А: comes folded',
        );

        await back();
        await tester.pumpAndSettle();
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(line, findsOneWidget);
        expect(opened, findsNothing, reason: 'Н-А: comes folded');
      }

      // The review's second round of task 219: the last decided and a new
      // one made while the console is shown, History not shown between.
      testWidgets('decided and a new one made, the console shown all the '
          'while: the new one comes folded', (tester) async {
        await openThenAway(tester, (_, _) async {
          await tester.tap(find.byKey(const ValueKey('file-tab-console')));
          await tester.pumpAndSettle();
        });
        await decidedThenNew(tester, () => _pressHistoryTab(tester));
      });

      testWidgets("decided and a new one made, another session's "
          'Conversation shown all the while: the new one comes folded', (
        tester,
      ) async {
        late AppController shownBy;
        late WindowConsoles shownIn;
        await openThenAway(tester, (controller, consoles) async {
          shownBy = controller;
          shownIn = consoles;
          await show(tester, controller, consoles, 'aaaaaaaa');
          await _pressHistoryTab(tester);
          await tester.pumpAndSettle();
          expect(find.byType(ConversationView), findsOneWidget);
        });
        await decidedThenNew(tester, () async {
          await show(tester, shownBy, shownIn, '975e0f1b');
          if (find.byType(ConversationView).evaluate().isEmpty) {
            await _pressHistoryTab(tester);
          }
        });
      });

      // Codex review of task 334, round 1, finding 6: a session that
      // proposed an edit of a periodic task holds no task, and its list
      // opened was forgotten on each read of the tracker.
      testWidgets('an edit it proposed, holding no task, keeps its list '
          'open over a read of the tracker', (tester) async {
        // A routine, by its key apart from the items (task 426).
        Map<String, Object?> list(int revision) => {
          ..._offersList(project, revision, {}),
          'items': const <Object?>[],
          'routines': [
            {
              ..._offersItem(revision, {1: 'edit'}),
              'number': 0,
              'key': 'feed',
              'folder': 'routines/feed',
              'status': null,
              'is_routine': true,
              'routine': {
                'status': 'open',
                'runner': 'agent',
                'edit_open': {
                  'number': 1,
                  'session': 'claude conv-it',
                  'title': 'Later',
                },
              },
            },
          ],
        };
        void listed(int revision) => helper
          ..reply('tracker_list', list(revision))
          ..reply('tracker_task', {
            ..._offersTask(project, revision, {}),
            'item': (list(revision)['routines']! as List).single,
          });
        void read(int revision) {
          listed(revision);
          helper.publish(
            snapshotJson(
                agents: [
                  agentSessionJson(
                    id: 'it',
                    vendor: 'claude',
                    jobId: '975e0f1b',
                    cwd: project,
                    conversationId: 'conv-it',
                  ),
                  agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
                ],
              )
              ..['trackers'] = [
                {'project': project, 'revision': revision},
              ],
          );
        }

        listed(1);
        late TrackerBook book;
        await console(
          tester,
          tracker: (controller) => book = TrackerBook(controller),
        );
        read(1);
        await tester.runAsync(() => book.watch(project));
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        await tester.tap(line);
        await tester.pumpAndSettle();
        expect(opened, findsOneWidget);
        expect(window.layout.offersOf(job), const OffersPlace(open: true));

        read(2);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(window.layout.offersOf(job), const OffersPlace(open: true));
        expect(opened, findsOneWidget);
      });

      // Requirement 13: kept open over a restart, before the tracker is
      // read there are no offers, and none were decided.
      testWidgets('kept open, they stay so till the list is read, and come '
          'open', (tester) async {
        window
          ..holdTrackerTabs({
            job: [path],
          })
          ..setOffersOf(job, const OffersPlace(open: true));
        listed(1, {1: 'open'});
        helper.hold('tracker_list');
        late TrackerBook book;
        await console(
          tester,
          tracker: (controller) => book = TrackerBook(controller),
        );
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        expect(line, findsNothing);
        expect(window.layout.offersOf(job), const OffersPlace(open: true));

        helper.letGo('tracker_list');
        await tester.runAsync(() => book.watch(project));
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(opened, findsOneWidget);
        expect(window.layout.offersOf(job), const OffersPlace(open: true));
      });
    });

    /// «кратко показать остальные задачи этой сессии — выполненные и
    /// снятые ... Задачу, которую сессия отпустила, а закрыла другая,
    /// не показывать» and the offer 1 of task 86: its page reads a file
    /// named alone in the folders of the tasks it held before too (the
    /// owner's task 182, 2026-12-08).
    testWidgets('the tasks a session closed stand under its own, a press '
        "opens one; its page reads the folders of those it held before", (
      tester,
    ) async {
      const project = '/Users/owner/dev/app';
      const job = 'job:975e0f1b';
      const me = 'claude conv-it';
      Map<String, Object?> live(
        int number,
        String status, {
        String? session,
        List<String> heldBefore = const [],
      }) => {
        'number': number,
        'folder': '$number-item',
        'is_epic': false,
        'epic': null,
        'title': 'Item $number',
        'status': status,
        'order': number * 1024,
        'created': '2026-11-19T15:40:00+05:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
        'session': session,
        'held_before': heldBefore,
      };
      Map<String, Object?> row(
        int number,
        String status,
        String holder,
        String closed,
      ) => {
        'number': number,
        'kind': 'task',
        'status': status,
        'title': 'Row $number',
        'epic': null,
        'path': '$number-row',
        'created': null,
        'closed': closed,
        'commit': 'c$number',
        'held_by': holder,
      };
      final rows = [
        row(89, 'done', me, '2026-12-08T09:00:00+05:00'),
        row(118, 'dropped', me, '2026-12-08T10:00:00+05:00'),
        row(50, 'done', 'claude other', '2026-12-08T08:00:00+05:00'),
      ];
      final items = [
        live(21, 'working', session: me),
        live(20, 'open', heldBefore: [me]),
      ];
      helper
        ..reply('tracker_archive', {
          'version': 'v1',
          'rows': rows,
          'next': null,
        })
        ..reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'archive': {'version': 'v1'},
          'items': items,
          'aliases': <String, Object?>{},
          'notes': null,
        })
        ..replyBy('tracker_archived_task', (payload) {
          final number = payload['number']! as int;
          return {
            'archived': true,
            'row': rows.firstWhere((row) => row['number'] == number),
            'item': {...live(number, 'done'), 'folder': '$number-row'},
            'folder': '/cache/$number-c$number',
            'body': '',
            'entries': <Object?>[],
          };
        });
      late TrackerBook book;
      final (controller, _) = await console(
        tester,
        tracker: (controller) => book = TrackerBook(controller),
      );
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'it',
              vendor: 'claude',
              jobId: '975e0f1b',
              conversationId: 'CONV-IT',
            ),
            agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
          ],
        ),
      );
      await tester.runAsync(() async {
        await book.watch(project);
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      window.holdTrackerTabs({
        job: [trackerTabPath(project, TrackerNumber(21))],
      });
      helper.hold('tracker_archived_task');
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      // The snapshots the line asked for, awaited by a Command-click until
      // the helper answers (the second review of task 182, finding 1).
      final pending = tester
          .widget<ConversationView>(find.byType(ConversationView))
          .heldTasks
          ?.foldersPending;
      expect(pending, isNotNull);
      var told = false;
      unawaited(pending!.then((_) => told = true));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(told, isFalse, reason: 'the helper holds its answers');
      helper.letGo('tracker_archived_task');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(told, isTrue);
      expect(
        tester
            .widget<ConversationView>(find.byType(ConversationView))
            .heldTasks
            ?.foldersPending,
        isNull,
      );

      Finder plate(int number) => find.byKey(ValueKey('held-$number-plate'));
      final done = find.byKey(const ValueKey('tracker-working-fold-done'));
      // «в Беседе выполненные сразу раскрыты и безграничны по времени» (the
      // owner, 2026-12-26, task 567): this one closed weeks ago.
      expect(
        find.descendant(
          of: done,
          matching: find.text(words.trackerClosedFold(1)),
        ),
        findsOne,
      );
      expect(
        tester.getTopLeft(done).dy,
        greaterThan(tester.getBottomLeft(plate(21)).dy),
      );
      expect(
        tester.getTopLeft(plate(89)).dy,
        greaterThan(tester.getBottomLeft(done).dy),
      );
      expect(plate(118), findsNothing, reason: 'dropped, in the Archive alone');
      expect(plate(50), findsNothing, reason: "another session's");
      // Its own task's folder first; then the one it let go of, and those
      // it closed, the latest first, in their snapshots.
      expect(
        tester
            .widget<ConversationView>(find.byType(ConversationView))
            .heldTasks
            ?.folders,
        [
          (number: 21, folder: '$project/.saqlume/tracker/21-item'),
          (number: 20, folder: '$project/.saqlume/tracker/20-item'),
          (number: 118, folder: '/cache/118-c118'),
          (number: 89, folder: '/cache/89-c89'),
        ],
      );

      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(plate(89), findsNothing);
      expect(
        WindowLayout.decode(window.layout.encode())!.isHeldDoneFolded(job),
        isTrue,
      );

      // Task 581: with nothing but what is done over the Conversation its row
      // goes, and no fold hides it, nor from what lets go of the selection.
      String said() => tester
          .widget<ConversationView>(find.byType(ConversationView))
          .heldTasks!
          .said;
      expect(said(), isNot(contains('#89')));
      window.holdTrackerTabs(const {});
      await tester.pumpAndSettle();
      expect(plate(21), findsNothing);
      expect(done, findsNothing);
      expect(plate(89), findsOne);
      expect(said(), contains('#89'));
      // The next item taken brings the row back, folded as it was.
      window.holdTrackerTabs({
        job: [trackerTabPath(project, TrackerNumber(21))],
      });
      await tester.pumpAndSettle();
      expect(done, findsOne);
      expect(plate(89), findsNothing);

      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(window.layout.isHeldDoneFolded(job), isFalse);

      await tester.tap(plate(89));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(controller.centreProject, '~/dev/app');
      expect(
        window.layout.fileTabs[projectPageKey('~/dev/app')]?.shown,
        trackerTabPath(project, TrackerNumber(89)),
      );
    });

    /// The first review of task 182, finding 5: 122 closed tasks in a
    /// centre of 480 × 360 made the header higher than History, which
    /// overflowed and pushed its page out. The header takes half of it at
    /// most and scrolls there; the page keeps the rest.
    testWidgets('a header of many closed tasks scrolls and leaves the page '
        'its room', (tester) async {
      const project = '/Users/owner/dev/app';
      const me = 'claude conv-it';
      final rows = [
        for (var number = 1; number <= 122; number++)
          {
            'number': number,
            'kind': 'task',
            'status': 'done',
            'title': 'Row $number',
            'epic': null,
            'path': '$number-row',
            'created': null,
            'closed': '2026-12-08T09:00:00+05:00',
            'commit': 'c$number',
            'held_by': me,
          },
      ];
      helper
        ..reply('tracker_archive', {
          'version': 'v1',
          'rows': rows,
          'next': null,
        })
        ..reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'archive': {'version': 'v1'},
          'items': const <Object?>[],
          'aliases': <String, Object?>{},
          'notes': null,
        })
        ..refuse(
          'tracker_archived_task',
          code: 'tracker_no_item',
          message: 'No such item.',
        );
      late TrackerBook book;
      await console(
        tester,
        tracker: (controller) => book = TrackerBook(controller),
      );
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'it',
              vendor: 'claude',
              jobId: '975e0f1b',
              conversationId: 'CONV-IT',
            ),
          ],
        ),
      );
      await tester.runAsync(() async {
        await book.watch(project);
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(480, 360);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final page = tester.getRect(find.byType(ConversationView));
      final header = tester.getRect(
        find.byKey(const ValueKey('session-words-scroll')),
      );
      // The first closed first.
      final first = find.byKey(const ValueKey('held-1-plate'));
      final last = find.byKey(const ValueKey('held-122-plate'));
      expect(first, findsOne);
      expect(header.bottom, lessThanOrEqualTo(page.top));
      // Half of History at most, the window 360 high.
      expect(header.height, lessThanOrEqualTo(180));
      expect(page.height, greaterThan(0));
      // The last line out of sight, under the header's bottom, until the
      // header is scrolled to it with the wheel: a drag there chooses words.
      expect(tester.getRect(last).top, greaterThan(header.bottom));
      final wheel = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(wheel.hover(header.center));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 20000)));
      await tester.pumpAndSettle();
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(header.bottom));
    });

    const epicProject = '/Users/owner/dev/app';

    /// The Conversation of a session that leads epic 30 and holds its task
    /// 31, open: another holds 32, 33 is open, 89 and 90 are done, 91 is
    /// dropped; 118, of no epic, the session closed itself.
    Future<TrackerBook> leadsEpic(
      WidgetTester tester, {
      bool archiveFails = false,
      bool held = true,
    }) async {
      const project = epicProject;
      const job = 'job:975e0f1b';
      const me = 'claude conv-it';
      Map<String, Object?> live(
        int number,
        String status, {
        bool isEpic = false,
        int? epic,
        String? session = me,
      }) => {
        'number': number,
        'folder': '$number-item',
        'is_epic': isEpic,
        'epic': epic,
        'title': 'Item $number',
        'status': status,
        'order': number * 1024,
        'created': '2026-11-19T15:40:00+05:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
        'session': session,
        'held_before': const <String>[],
      };
      Map<String, Object?> row(
        int number,
        String status,
        int? epic,
        String closed, {
        String by = me,
      }) => {
        'number': number,
        'kind': 'task',
        'status': status,
        'title': 'Row $number',
        'epic': epic,
        'path': '$number-row',
        'created': null,
        'closed': closed,
        'commit': 'c$number',
        'held_by': by,
      };
      final rows = [
        row(90, 'done', 30, '2026-12-08T08:00:00+05:00', by: 'claude other'),
        row(91, 'dropped', 30, '2026-12-08T08:30:00+05:00'),
        row(89, 'done', 30, '2026-12-08T09:00:00+05:00'),
        row(118, 'done', null, '2026-12-08T10:00:00+05:00'),
      ];
      helper
        ..reply('tracker_archive', {
          'version': 'v1',
          'rows': rows,
          'next': null,
        })
        ..reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'archive': {'version': 'v1'},
          'items': [
            live(30, 'working', isEpic: true),
            live(31, 'working', epic: 30),
            live(32, 'working', epic: 30, session: 'claude other'),
            live(33, 'open', epic: 30, session: null),
          ],
          'aliases': <String, Object?>{},
          'notes': null,
        })
        ..replyBy('tracker_archived_task', (payload) {
          final number = payload['number']! as int;
          return {
            'archived': true,
            'row': rows.firstWhere((row) => row['number'] == number),
            'item': {...live(number, 'done'), 'folder': '$number-row'},
            'folder': '/cache/$number-c$number',
            'body': '',
            'entries': <Object?>[],
          };
        });
      if (archiveFails) {
        helper.refuse('tracker_archive', code: 'internal', message: 'no git');
      }
      late TrackerBook book;
      await console(
        tester,
        tracker: (controller) => book = TrackerBook(controller),
      );
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'it',
              vendor: 'claude',
              jobId: '975e0f1b',
              conversationId: 'CONV-IT',
            ),
          ],
        ),
      );
      await tester.runAsync(() async {
        await book.watch(project);
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      if (held) {
        window.holdTrackerTabs({
          job: [
            trackerTabPath(project, TrackerNumber(30)),
            trackerTabPath(project, TrackerNumber(31)),
          ],
        });
      }
      await _pressHistoryTab(tester);
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      return book;
    }

    Finder heldKey(String key) => find.byKey(ValueKey(key));
    Finder groupOf(TrackerEpicGroup group) =>
        heldKey('tracker-working-fold-${group.name}-30');

    /// «в Беседе с эпиком надо сделать эпик так же как "В работе", только
    /// разделы по умолчанию свернуты» (the owner, 2026-12-26, task 567).
    testWidgets('the epic a session leads has all its tasks, those not begun '
        'and done folded till opened', (tester) async {
      await leadsEpic(tester);
      final section = heldKey('held-30-section');
      expect(section, findsOne);
      expect(heldKey('held-30-state'), findsOne);
      for (final number in [31, 32]) {
        expect(
          find.descendant(of: section, matching: heldKey('held-$number-plate')),
          findsOne,
          reason: '#$number, whoever holds it',
        );
      }
      expect(
        find.descendant(
          of: groupOf(TrackerEpicGroup.working),
          matching: find.text(words.trackerWorkingFold(2)),
        ),
        findsOne,
      );
      expect(
        find.descendant(
          of: groupOf(TrackerEpicGroup.pending),
          matching: find.text(words.trackerPendingFold(1)),
        ),
        findsOne,
      );
      expect(
        find.descendant(
          of: groupOf(TrackerEpicGroup.closed),
          matching: find.text(words.trackerClosedFold(2)),
        ),
        findsOne,
        reason: 'the one dropped is in the Archive alone',
      );
      for (final number in [33, 89, 90, 91]) {
        expect(heldKey('held-$number-plate'), findsNothing);
      }
      // What it closed out of the epic at the foot, open.
      expect(
        tester.getTopLeft(heldKey('held-118-plate')).dy,
        greaterThan(tester.getBottomLeft(section).dy),
      );
      expect(
        find.descendant(
          of: heldKey('tracker-working-fold-done'),
          matching: find.text(words.trackerClosedFold(1)),
        ),
        findsOne,
      );

      await tester.tap(groupOf(TrackerEpicGroup.pending));
      await tester.pumpAndSettle();
      expect(heldKey('held-33-plate'), findsOne);
      expect(heldKey('held-89-plate'), findsNothing);
      await tester.tap(groupOf(TrackerEpicGroup.closed));
      await tester.pumpAndSettle();
      expect(heldKey('held-89-plate'), findsOne);
      expect(heldKey('held-90-plate'), findsOne);
      expect(heldKey('held-91-plate'), findsNothing);

      // The session's own, kept with the window's layout; the page of the
      // project keeps its groups as they were, open.
      final epic = trackerTabPath(epicProject, const TrackerNumber(30));
      final read = WindowLayout.decode(window.layout.encode())!;
      for (final group in [TrackerEpicGroup.pending, TrackerEpicGroup.closed]) {
        expect(read.isHeldEpicShown('job:975e0f1b', group, epic), isTrue);
      }
      expect(window.layout.projectPages, isEmpty);

      await tester.tap(groupOf(TrackerEpicGroup.pending));
      await tester.pumpAndSettle();
      expect(heldKey('held-33-plate'), findsNothing);
      expect(heldKey('held-89-plate'), findsOne);
    });

    /// «хочу, что бы можно было менять размер шапки в Беседе, как сейчас
    /// у Терминала. и также с полосой-подсказкой» (the owner's task 629,
    /// 2026-12-30).
    testWidgets("the plates' line is dragged for the session shown alone, "
        'and shows where the others the owner watches have theirs', (
      tester,
    ) async {
      await leadsEpic(tester);
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'it',
              vendor: 'claude',
              jobId: '975e0f1b',
              conversationId: 'CONV-IT',
            ),
            for (final (id, job) in [
              ('other', 'aaaaaaaa'),
              ('quiet', 'cccccccc'),
              ('bare', 'dddddddd'),
              ('untouched', 'eeeeeeee'),
            ])
              agentSessionJson(id: id, jobId: job, cwd: epicProject),
          ],
          unloadedSessions: [unloadedSessionJson(jobId: 'bbbbbbbb')],
          settings: settingsJson(mutedSessions: ['quiet']),
        ),
      );
      await tester.pumpAndSettle();
      final task = trackerTabPath(epicProject, const TrackerNumber(32));
      window
        ..holdTrackerTabs({
          'job:975e0f1b': [
            trackerTabPath(epicProject, const TrackerNumber(30)),
            trackerTabPath(epicProject, const TrackerNumber(31)),
          ],
          for (final job in ['aaaaaaaa', 'bbbbbbbb', 'cccccccc', 'eeeeeeee'])
            'job:$job': [task],
        })
        ..setHeaderLinesOf('job:aaaaaaaa', 5)
        ..setHeaderLinesOf('job:bbbbbbbb', 6)
        ..setHeaderLinesOf('job:cccccccc', 7)
        // No task of its own: no plates, no line.
        ..setHeaderLinesOf('job:dddddddd', 8);
      await tester.pumpAndSettle();

      final header = heldKey('session-words-scroll');
      final rule = heldKey('history-summary-rule');
      final before = tester.getSize(header).height;
      final row = consoleCell().height;
      final gesture = await tester.startGesture(
        tester.getCenter(rule),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, -10));
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      final guides = find.byWidgetPredicate(
        (widget) => widget is DrawerGuide && widget.name == 'header',
      );
      expect(guides, findsOneWidget);
      expect(
        tester.getRect(guides).top - tester.getRect(header).top,
        moreOrLessEquals(5 * row),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(guides, findsNothing);

      final after = tester.getSize(header).height;
      expect(after, moreOrLessEquals(before - 50, epsilon: row / 2));
      final kept = WindowLayout.decode(window.layout.encode())!;
      expect(kept.headerLinesOf('job:975e0f1b'), (after / row).round());
      expect(kept.headerLinesOf('job:aaaaaaaa'), 5);
      expect(kept.headerLinesOf('job:eeeeeeee'), isNull);

      // Another view of the plates leaves the height.
      window.setHeldViewOf('job:975e0f1b', HeldView.full);
      await tester.pumpAndSettle();
      expect(tester.getSize(header).height, moreOrLessEquals(after));
    });

    testWidgets('its tasks at work are open till folded, kept for the '
        'session', (tester) async {
      await leadsEpic(tester);
      final epic = trackerTabPath(epicProject, const TrackerNumber(30));
      bool shown() =>
          WindowLayout.decode(window.layout.encode())!
              .isHeldEpicShown('job:975e0f1b', TrackerEpicGroup.working, epic);
      expect(shown(), isTrue);

      await tester.tap(groupOf(TrackerEpicGroup.working));
      await tester.pumpAndSettle();
      for (final number in [31, 32]) {
        expect(heldKey('held-$number-plate'), findsNothing);
      }
      expect(groupOf(TrackerEpicGroup.pending), findsOne);
      expect(shown(), isFalse);

      await tester.tap(groupOf(TrackerEpicGroup.working));
      await tester.pumpAndSettle();
      expect(heldKey('held-31-plate'), findsOne);
      expect(shown(), isTrue);
    });

    testWidgets("a press on a task's plate opens it, on its sign too, as on "
        '«In progress»', (tester) async {
      await leadsEpic(tester);
      await tester.tap(heldKey('held-31-type-none'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(
        helper.requests.where((request) => request.type == 'tracker_change'),
        isEmpty,
      );
      expect(
        window.layout.fileTabs.values.single.shown,
        trackerTabPath(epicProject, const TrackerNumber(31)),
      );
    });

    // What lets the words chosen at the top of the Conversation go: a task
    // of the epic another session holds, renamed by it, and a group opened
    // (the review of the design of task 567, finding 2).
    testWidgets("the epic's words said tell another session's change", (
      tester,
    ) async {
      final book = await leadsEpic(tester);
      String said() => tester
          .widget<SessionWordsField>(find.byType(SessionWordsField))
          .held!
          .said;

      final before = said();
      expect(before, contains('Item 32'));
      // One in a folded group is not on the screen: its change lets go of
      // nothing (the review of task 567).
      expect(before, isNot(contains('Item 33')));
      expect(before, isNot(contains('Row 89')));
      await tester.tap(groupOf(TrackerEpicGroup.pending));
      await tester.pumpAndSettle();
      final opened = said();
      expect(opened, contains('Item 33'));

      helper.reply('tracker_list', {
        'project': epicProject,
        'exists': true,
        'revision': 2,
        'archive': {'version': 'v1'},
        'items': [
          for (final item in book.list(epicProject)!.items)
            {
              'number': item.number,
              'folder': item.folder,
              'is_epic': item.isEpic,
              'epic': item.epic,
              'title': item.number == 32 ? 'Renamed' : item.title,
              'status': item.status?.name,
              'session': item.number == 32 ? 'claude other' : 'claude conv-it',
            },
        ],
        'aliases': <String, Object?>{},
        'notes': null,
      });
      helper.publish(
        snapshotJson(
            agents: [
              agentSessionJson(
                id: 'it',
                vendor: 'claude',
                jobId: '975e0f1b',
                conversationId: 'CONV-IT',
              ),
            ],
          )
          ..['trackers'] = [
            {'project': epicProject, 'revision': 2},
          ],
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(said(), isNot(opened));
      expect(said(), contains('Renamed'));

      // No title stands on a plate of the line, and none of its words can be
      // chosen: what another session calls a task lets go of nothing. The
      // epic's band has its own, and a group opened moves what is under it.
      window.setHeldViewOf('job:975e0f1b', HeldView.line);
      await tester.pumpAndSettle();
      final line = said();
      expect(line, isNot(contains('Renamed')));
      expect(line, isNot(contains('Item 33')));
      expect(line, contains('Item 30'));
      await tester.tap(groupOf(TrackerEpicGroup.pending));
      await tester.pumpAndSettle();
      expect(said(), isNot(line));
    });

    // The bar of an epic counts the tasks done by the list, the group by the
    // archive's rows: short of one another, the board says why (the review
    // of the design of task 567, finding 1).
    testWidgets('an archive not read whole is said over the foot', (
      tester,
    ) async {
      await leadsEpic(tester, archiveFails: true);
      expect(heldKey('tracker-working-archive-problem:$epicProject'), findsOne);
    });

    // The review of task 567: a project with nothing held any more and no
    // row of its archive read gave no part, and the failure went unsaid.
    testWidgets('an archive not read is said with nothing held any more, of '
        "the session's own projects alone", (tester) async {
      await leadsEpic(tester, archiveFails: true, held: false);
      final problem = heldKey('tracker-working-archive-problem:$epicProject');
      expect(problem, findsNothing);
      window
        ..holdTrackerTabs({
          'job:975e0f1b': [trackerTabPath(epicProject, TrackerNumber(31))],
        })
        ..holdTrackerTabs(const {});
      await tester.pumpAndSettle();
      expect(heldKey('held-31-plate'), findsNothing);
      expect(problem, findsOne);
    });

    testWidgets('closing the shown tab shows the console', (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      await tester.tap(find.byTooltip(words.fileTabClose));
      await tester.pumpAndSettle();
      expect(find.text('a.md'), findsNothing);
      expect(find.byType(ConsoleView), findsOneWidget);
      expect(window.layout.fileTabs, isEmpty);
    });

    // «по правой кнопке на табе дай меню, где можно будет поменять цвет
    // таба» (the owner's task 115, 2026-12-05): one for the window, kept
    // in its layout.
    testWidgets("the console's tab's colour is chosen on its right button "
        "into the window's layout", (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      final mouse = await tester.startGesture(
        tester.getCenter(find.text(words.fileTabConsole)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump(const Duration(milliseconds: 80));
      await mouse.up();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('consoleTab-colour-red')));
      await tester.pumpAndSettle();
      expect(window.layout.drawerColours, {
        DrawerKind.consoleTab: const DrawerColour.hue(SectionHue.red),
      });
    });

    testWidgets("back on the console, the console has the keys", (
      tester,
    ) async {
      final (_, consoles) = await console(tester);
      final keys = FocusManager.instance.primaryFocus;
      expect(keys, isNotNull);
      await cmdClick(tester, consoles, a);
      expect(FocusManager.instance.primaryFocus, isNot(keys));
      await tester.tap(find.text(words.fileTabConsole));
      await tester.pumpAndSettle();
      expect(find.byType(ConsoleView), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, keys);
    });

    // «при переключении сессий через панель стал уходить фокус с консоли»
    // (the owner, 2026-11-29): a console's autofocus gives way to whatever
    // else in the window had the keys before it, the Explorer's tree.
    testWidgets("another session's console takes the keys the console had, "
        'whatever had them before', (tester) async {
      final elsewhere = FocusNode(debugLabel: 'elsewhere');
      addTearDown(elsewhere.dispose);
      final (controller, consoles) = await console(
        tester,
        aside: Focus(focusNode: elsewhere, child: const SizedBox(height: 4)),
      );
      final first = FocusManager.instance.primaryFocus!;
      expect(first.debugLabel, 'console');
      elsewhere.requestFocus();
      await tester.pump();
      first.requestFocus();
      await tester.pump();
      expect(first.hasPrimaryFocus, isTrue);

      await show(tester, controller, consoles, 'aaaaaaaa');
      final keys = FocusManager.instance.primaryFocus;
      expect(keys?.debugLabel, 'console');
      expect(keys, isNot(same(first)), reason: "the other session's");

      // With the keys elsewhere, the console shown next leaves them there.
      elsewhere.requestFocus();
      await tester.pump();
      await show(tester, controller, consoles, '975e0f1b');
      expect(FocusManager.instance.primaryFocus, same(elsewhere));
    });

    testWidgets('a console first shown under its file gets the keys with its '
        'tab', (tester) async {
      // As after a restart: the tab is there before the console is.
      window.openFileTab('job:975e0f1b', a);
      await console(tester);
      expect(find.byType(MarkdownView), findsOneWidget);
      await tester.tap(find.text(words.fileTabConsole));
      await tester.pumpAndSettle();
      expect(find.byType(ConsoleView), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'console');
    });

    testWidgets("the bar takes its height from the console's grid", (
      tester,
    ) async {
      final (_, consoles) = await console(tester);
      // No file, the bar all the same: History's tab is there (the owner's
      // task 74, 2026-12-03).
      final before = areaHeight(tester);
      final bar = tester.getSize(find.byType(FileTabsBar)).height;
      // The owner's word of 2026-11-10: «давай табы сделаем меньше по
      // высоте»; the line under them under that, «разделительную полосу
      // цвета вкладки верни» (the owner's task 115, 2026-12-05).
      expect(bar, 22 + DrawerLine.thickness);
      expect(
        tester.getTopLeft(find.byKey(const Key('centre-area'))).dy,
        tester.getBottomLeft(find.byType(FileTabsBar)).dy,
      );
      await cmdClick(tester, consoles, a);
      expect(areaHeight(tester), before, reason: 'a file takes no more');
    });

    testWidgets("a file tab's menu shows it in the Finder", (tester) async {
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      await tester.tapAt(
        tester.getCenter(find.text('a.md')),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text(words.menuOpenInEditor), findsOneWidget);
      await tester.tap(find.text(words.menuRevealInFinder));
      await tester.pumpAndSettle();
      expect(opener.selected, [a]);
    });

    // The owner's word of 2026-11-22: «для файлов нужна возможность
    // скопировать путь».
    testWidgets("a file tab's menu copies its path", (tester) async {
      final copied = <String?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String?);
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
      final (_, consoles) = await console(tester);
      await cmdClick(tester, consoles, a);
      await tester.tapAt(
        tester.getCenter(find.text('a.md')),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(
        find.text(words.menuCopyRelativePath),
        findsNothing,
        reason: 'in no git checkout',
      );
      await tester.tap(find.text(words.menuCopyPath));
      await tester.pumpAndSettle();
      expect(copied, [a]);
      expect(opener.selected, isEmpty);

      // From the checkout's root once it lies in one: a worktree's `.git`
      // is a file.
      File('${room.path}/.git').writeAsStringSync('gitdir: elsewhere\n');
      await tester.tapAt(
        tester.getCenter(find.text('a.md')),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.menuCopyRelativePath));
      await tester.pumpAndSettle();
      expect(copied.last, 'a.md');
    });

    /// A page has tabs of its own over it, as a row's console has: «делай
    /// просмотр файлов порядка работы во вкладке окна» (the owner,
    /// 2026-12-03), Settings showing no console. See
    /// `docs/records/2026-12-03-workflow-view-tab-design.md`.
    /// A tracker item pressed shows it at its one place (the owner's task
    /// 125), and one no session of the window holds on the page of its
    /// project: «открывать все такие безхозные задачи и эпики сразу
    /// в проекте» (task 623).
    group("a tracker item's place", () {
      const project = '/Users/owner/dev/app';
      const folder = '~/dev/app';
      final page = projectPageKey(folder);

      /// The tab of its project's page the centre shows.
      String? read(AppController controller) =>
          controller.centreProject == folder
          ? window.layout.fileTabs[page]?.shown
          : null;

      const job = 'job:975e0f1b';
      Map<String, Object?> itemOf(
        int number,
        String title, {
        bool epic = false,
        int? inEpic,
        String status = 'open',
      }) => {
        'number': number,
        'folder': '$number-${title.toLowerCase()}',
        'is_epic': epic,
        'epic': inEpic,
        'title': title,
        'status': status,
        'order': number * 1024,
        'created': '2026-11-19T15:40:00+05:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
      };

      /// The centre over the overview, the tracker of [project] read with
      /// [items].
      Future<(AppController, WindowConsoles)> withTracker(
        WidgetTester tester,
        List<Map<String, Object?>> items, {
        bool console = false,
        List<Map<String, Object?>>? archive,
        List<Map<String, Object?>> routines = const [],
      }) async {
        if (archive != null) {
          helper.reply('tracker_archive', {
            'version': 'v1',
            'rows': archive,
            'next': null,
          });
        }
        helper.reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'archive': ?(archive == null ? null : {'version': 'v1'}),
          'items': items,
          'routines': routines,
          'aliases': <String, Object?>{},
          'notes': null,
        });
        helper.replyBy('tracker_task', (payload) {
          final item = items.firstWhere(
            (item) => item['number'] == payload['number'],
          );
          return {
            'item': item,
            'folder': '$project/.saqlume/tracker/${item['folder']}',
            'body': 'The words of #${item['number']}.',
            'entries': <Object?>[],
          };
        });
        late TrackerBook book;
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          tracker: (controller) => book = TrackerBook(controller),
          snapshot: snapshotJson(
            agents: [
              agentSessionJson(id: 'it', jobId: '975e0f1b'),
              agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
            ],
          ),
        );
        await tester.runAsync(() async {
          await book.watch(project);
          // The archive's page, asked once the list names it.
          await pumpEventQueue();
        });
        await tester.pumpAndSettle();
        return (controller, consoles);
      }

      Finder onBar(String words) => find.descendant(
        of: find.byType(FileTabsBar),
        matching: find.text(words),
      );

      testWidgets("a task of no session: on its project's page, on its tab", (
        tester,
      ) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed'),
        ]);
        final path = trackerTabPath(project, TrackerNumber(13));

        consoles.links.trackerItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();

        expect(controller.centreProject, folder);
        expect(centrePageShown(controller, consoles.conductor), isNull);
        expect(centreFilesKey(controller, consoles.conductor), page);
        expect(
          window.layout.fileTabs[page],
          FileTabs(files: [path], shown: path),
        );
        expect(onBar('#13'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('file-tab-page')),
            matching: find.text(words.agentsProjectRow),
          ),
          findsOneWidget,
        );
        expect(find.byType(TrackerTaskView), findsOneWidget);
        expect(
          find.byKey(DashboardSection.overview.key).hitTestable(),
          findsNothing,
        );
        // The panel keeps the page's project: «страница задачи из бэклога
        // теряет проект. трекер пустой» (the owner, task 125).
        final centre = tester.widget<CentrePages>(find.byType(CentrePages));
        expect(centre.shownProject.project, project);
        // The window's name says both; on the page's own tab, the project.
        String title() => centreTitle(
          controller,
          consoles.conductor,
          words,
          layout: window.layout,
          tracker: tester.widget<FileTabsBar>(find.byType(FileTabsBar)).tracker,
        );
        expect(title(), '$windowName — app · #13 Feed');
        window.showFileTab(page, null);
        await tester.pumpAndSettle();
        expect(title(), '$windowName — app');
      });

      // Task 539: the groups folded are the project's page's to keep, for its
      // tab «In progress» too; the tab shown is the epic's own, and so is the
      // view since task 619.
      // «давай у эпиков запоминать для каждого» (the owner, 2026-12-29).
      testWidgets('each epic keeps the view chosen on its own tab', (
        tester,
      ) async {
        final (_, consoles) = await withTracker(tester, [
          itemOf(10, 'Payments', epic: true),
          itemOf(13, 'Card', inEpic: 10, status: 'working'),
          itemOf(20, 'Search', epic: true),
          itemOf(23, 'Index', inEpic: 20, status: 'working'),
        ]);
        Finder key(String key) => find.byKey(ValueKey(key));
        Future<HeldView> viewOn(int epic) async {
          consoles.links.trackerItem!(project, TrackerNumber(epic));
          await tester.pumpAndSettle();
          return tester.widget<HeldViewTabs>(find.byType(HeldViewTabs)).view;
        }

        expect(await viewOn(10), HeldView.compact);
        await tester.tap(key('held-view-line'));
        await tester.pumpAndSettle();
        expect(key('held-13-line'), findsOneWidget);

        expect(await viewOn(20), HeldView.compact);
        expect(key('held-23-plate'), findsOneWidget);
        await tester.tap(key('held-view-full'));
        await tester.pumpAndSettle();

        expect(await viewOn(10), HeldView.line);
        expect(key('held-13-line'), findsOneWidget);
        expect(await viewOn(20), HeldView.full);
      });

      testWidgets("an epic's tab shares the folds of its tasks with its "
          "project's, not their view, and keeps the tab it was left on", (
        tester,
      ) async {
        final (_, consoles) = await withTracker(tester, [
          itemOf(10, 'Payments', epic: true),
          itemOf(13, 'Card', inEpic: 10, status: 'working'),
          itemOf(14, 'Refund', inEpic: 10),
        ]);
        Finder key(String key) => find.byKey(ValueKey(key));
        consoles.links.trackerItem!(project, TrackerNumber(10));
        await tester.pumpAndSettle();
        expect(key('held-13-plate'), findsOneWidget);
        expect(find.byType(TrackerFeed), findsNothing);

        await tester.tap(key('held-view-full'));
        await tester.pumpAndSettle();
        expect(window.layout.projectPageOf(project).epicViews, {
          10: HeldView.full,
        });
        expect(
          tester.widget<HeldTaskPlate>(find.byType(HeldTaskPlate).first).view,
          HeldView.full,
        );
        await tester.tap(
          key('tracker-working-fold-${TrackerEpicGroup.pending.name}-10'),
        );
        await tester.pumpAndSettle();
        expect(key('held-13-plate'), findsOneWidget);
        expect(key('held-14-plate'), findsNothing);

        window
          ..showFileTab(page, null)
          ..changeProjectPage(
            project,
            (page) => page.copyWith(tab: ProjectPageTab.working),
          );
        await tester.pumpAndSettle();
        final working = tester
            .widget<TrackerWorkingView>(find.byType(TrackerWorkingView))
            .page;
        expect(working.workingView, isNull);
        expect(working.isFolded(TrackerEpicGroup.pending, 10), isTrue);
        expect(
          tester.widget<HeldTaskPlate>(find.byType(HeldTaskPlate).first).view,
          HeldView.compact,
        );
        // The settings turn what the owner chose nothing for, at once.
        window.takeSettings(
          (layout) => layout.withValues(
            WindowValues.fromJson({
              'tracker.view_in_progress': 'line',
              'tracker.view_in_epic': 'compact',
            })!,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(HeldTaskPlate), findsNothing);
        expect(key('held-13-line'), findsOneWidget);
        expect(
          tester.widget<HeldViewTabs>(key('project-working-view')).view,
          HeldView.line,
        );

        consoles.links.trackerItem!(project, TrackerNumber(10));
        await tester.pumpAndSettle();
        await tester.tap(key('tracker-epic-tab-talk'));
        await tester.pumpAndSettle();
        expect(find.byType(TrackerFeed), findsOneWidget);
        expect(window.layout.trackerEpicTalkOf(project, 10), isTrue);
        window.showFileTab(page, null);
        await tester.pumpAndSettle();
        consoles.links.trackerItem!(project, TrackerNumber(10));
        await tester.pumpAndSettle();
        expect(find.byType(TrackerFeed), findsOneWidget);
      });

      testWidgets("a task of an epic: on the project's page, beside the epic", (
        tester,
      ) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(10, 'Payments', epic: true),
          itemOf(13, 'Card', inEpic: 10),
          itemOf(14, 'Refund', inEpic: 10),
        ]);
        final epic = trackerTabPath(project, TrackerNumber(10));
        final task = trackerTabPath(project, TrackerNumber(13));

        consoles.links.trackerItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();

        expect(controller.centreProject, folder);
        expect(
          window.layout.fileTabs[page],
          FileTabs(files: [task], shown: task),
        );
        expect(onBar('Epic #10'), findsNothing);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is TrackerTaskView && widget.key == ValueKey(task),
          ),
          findsOneWidget,
        );

        // The epic pressed: its own tab, the task's beside it.
        consoles.links.trackerItem!(project, TrackerNumber(10));
        await tester.pumpAndSettle();
        expect(
          window.layout.fileTabs[page],
          FileTabs(files: [task, epic], shown: epic),
        );
        expect(onBar('Epic #10'), findsOneWidget);
        // No console to give the keys back to: the epic's first field, its
        // folder's name, took them and stood selected whole. «при открытии
        // задачи из эпика и потом при переключении на эпик - в эпике
        // почему-то выделено название папки» (the owner, task 125).
        final keys = FocusManager.instance.primaryFocus?.context;
        expect(
          keys?.findAncestorWidgetOfExactType<EditableText>(),
          isNull,
          reason: '${keys?.widget}',
        );

        // No group of the epic's tasks: each open one is a tab of its own,
        // the others open from the panel (task 238, requirement 5; the
        // group of task 125 till then).
        expect(find.text('Tasks 2'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(FileTabsBar),
            matching: find.text('#13'),
          ),
          findsOneWidget,
        );
        final other = trackerTabPath(project, TrackerNumber(14));
        consoles.links.pressItem!(project, TrackerNumber(14));
        await tester.pumpAndSettle();
        expect(controller.centreProject, folder);
        expect(
          window.layout.fileTabs[page],
          FileTabs(files: [task, epic, other], shown: other),
        );
      });

      // The review of task 125: a task gone to the archive keeps its place.
      testWidgets("an epic's task in the archive opens on the project's page", (
        tester,
      ) async {
        final (controller, consoles) = await withTracker(
          tester,
          [itemOf(10, 'Payments', epic: true), itemOf(13, 'Card', inEpic: 10)],
          archive: [
            {
              'number': 14,
              'kind': 'task',
              'title': 'Old',
              'status': 'done',
              'path': '10-payments/14-old',
              'commit': 'abc',
              'epic': 10,
            },
          ],
        );
        final old = trackerTabPath(project, TrackerNumber(14));
        consoles.links.trackerItem!(project, TrackerNumber(14));
        await tester.pumpAndSettle();
        expect(read(controller), old);
      });

      testWidgets('a task the console in the window holds: on its tab there', (
        tester,
      ) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        final path = trackerTabPath(project, TrackerNumber(13));
        await show(tester, controller, consoles, '975e0f1b');
        window.holdTrackerTabs({
          job: [path],
        });
        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        expect(controller.centreJob, isNull);

        consoles.links.trackerItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();

        expect(controller.centreJob, '975e0f1b');
        expect(controller.centreProject, isNull);
        expect(window.layout.fileTabs[job]?.shown, path);
        expect(window.layout.fileTabs[page], isNull);
      });

      testWidgets("a console shown takes the item's place, its tabs kept", (
        tester,
      ) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed'),
        ]);
        final path = trackerTabPath(project, TrackerNumber(13));
        consoles.links.trackerItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        await cmdClick(tester, consoles, a);
        expect(
          window.layout.fileTabs[page],
          FileTabs(files: [path, a], shown: a),
        );

        await show(tester, controller, consoles, '975e0f1b');
        expect(controller.centreProject, isNull);
        expect(find.byType(ConsoleView), findsOneWidget);

        // Back: the item, its file beside it as it was.
        consoles.links.trackerItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(read(controller), path);
        expect(window.layout.fileTabs[page]?.files, [path, a]);
      });

      /// Whether the centre shows the Conversation of [key]: its tab, no
      /// file nor item over it.
      bool conversationShown(String key) =>
          window.layout.historyDrawerOf(key).full &&
          window.layout.fileTabs[key]?.shown == null;

      // Task 238, requirements 1 and 2: «нажатие на него в панели открывает
      // Беседу этой сессии», then «вкладку пункта рядом с ней. Следующее
      // нажатие оставляет вкладку пункта».
      testWidgets("a press on an item a session holds: its Conversation, then "
          "its tab, which stays", (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        final path = trackerTabPath(project, TrackerNumber(13));
        await show(tester, controller, consoles, '975e0f1b');
        window.holdTrackerTabs({
          job: [path],
        });
        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        expect(controller.centreJob, isNull);

        consoles.links.pressItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(controller.centreJob, '975e0f1b');
        expect(conversationShown(job), isTrue);

        consoles.links.pressItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job]?.shown, path);

        consoles.links.pressItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job]?.shown, path);
        expect(controller.centreJob, '975e0f1b');

        // From the console, and from a file of the row: the Conversation.
        window
          ..setHistoryDrawerOf(
            job,
            window.layout.historyDrawerOf(job).copyWith(full: false),
          )
          ..showFileTab(job, null);
        await tester.pumpAndSettle();
        expect(find.byType(ConsoleView).hitTestable(), findsOneWidget);
        consoles.links.pressItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(conversationShown(job), isTrue);

        await cmdClick(tester, consoles, a);
        expect(window.layout.fileTabs[job]?.shown, a);
        consoles.links.pressItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(conversationShown(job), isTrue);
      });

      // Task 541 (the review of task 539, finding 3): a plate in a tab opens
      // its task at once, as one on an epic's tab does; a row of the panel
      // opens the Conversation first.
      testWidgets("a press on a plate of the project's tab in progress opens "
          'the task itself, one a session holds too', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        final path = trackerTabPath(project, TrackerNumber(13));
        await show(tester, controller, consoles, '975e0f1b');
        window.holdTrackerTabs({
          job: [path],
        });
        controller.showProject(project);
        window.changeProjectPage(
          project,
          (page) => page.copyWith(tab: ProjectPageTab.working),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('held-13-plate')).last);
        await tester.pumpAndSettle();
        expect(controller.centreJob, '975e0f1b');
        expect(window.layout.fileTabs[job]?.shown, path);
      });

      // Requirement 3: «Если задачу эпика никто не держит, а у эпика есть
      // ведущий, нажатие открывает вкладку задачи у ведущего, а не его
      // Беседу».
      testWidgets("a press on an epic's task no one holds: its tab beside the "
          "console leading the epic", (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(10, 'Payments', epic: true, status: 'working'),
          itemOf(13, 'Card', inEpic: 10),
        ]);
        final epic = trackerTabPath(project, TrackerNumber(10));
        final task = trackerTabPath(project, TrackerNumber(13));
        await show(tester, controller, consoles, '975e0f1b');
        window.holdTrackerTabs({
          job: [epic],
        });
        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();

        consoles.links.pressItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(controller.centreJob, '975e0f1b');
        expect(window.layout.fileTabs[job]?.shown, task);
        expect(window.layout.historyDrawerOf(job).full, isFalse);
      });

      // Requirement 4: an item no session of the window holds, the page of
      // its project (task 623).
      testWidgets("a press on an item no session holds: its project's page", (
        tester,
      ) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        final path = trackerTabPath(project, TrackerNumber(13));
        consoles.links.pressItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(read(controller), path);
        expect(controller.centreJob, isNull);
      });

      // The design's case «сессия без консоли — страница»: a session whose
      // row has no console in the window, a `claude` outside it, pins its
      // task nowhere, and a press on the task opens its project's page.
      testWidgets("a press on an item of a session with no console: its "
          "project's page", (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          {
            ...itemOf(13, 'Feed', status: 'working'),
            'session': 'claude conv-far',
          },
        ]);
        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(id: 'it', jobId: '975e0f1b'),
              agentSessionJson(
                id: 'far',
                vendor: 'claude',
                conversationId: 'CONV-FAR',
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        final book = tester.widget<CentreApp>(find.byType(CentreApp)).tracker!;
        final path = trackerTabPath(project, TrackerNumber(13));
        final rows = controller.agentRows;
        expect(trackerHolderTabs('claude conv-far', rows, const []), (
          key: null,
        ), reason: 'its row is there, with no console');
        final held = trackerTasksHeld(
          lists: [book.list(project)!],
          heldBefore: const [],
          hasTracker: (_) => true,
          holderOf: (holder) => trackerHolderTabs(
            holder,
            rows,
            consoles.conductor.shellTerminals,
          ),
        );
        expect(held.held, isEmpty);
        expect(held.unsure, isEmpty);
        window.holdTrackerTabs(held.held);
        await tester.pumpAndSettle();

        consoles.links.pressItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(read(controller), path);
        expect(controller.centreJob, isNull);
        expect(onBar('#13'), findsOneWidget);
      });

      // The design's case «шапка Беседы перечисляет закрытый пункт»: of two
      // items a session holds, one's tab closed, the Conversation's summary
      // names both still (task 238, «Коротко»: «Шапка Беседы показывает
      // и такие пункты»).
      testWidgets("the Conversation's summary names an item held whose tab "
          'is closed', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
          itemOf(14, 'Card', status: 'working'),
        ]);
        final feed = trackerTabPath(project, TrackerNumber(13));
        final card = trackerTabPath(project, TrackerNumber(14));
        await show(tester, controller, consoles, '975e0f1b');
        window
          ..holdTrackerTabs({
            job: [feed, card],
          })
          ..openFileTab(job, feed)
          ..showFileTab(job, null);
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job]?.files, [feed]);
        expect(window.layout.fileTabs[job]?.held, [feed, card]);
        expect(onBar('#13'), findsOneWidget);
        expect(onBar('#14'), findsNothing);

        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        String heldTitle(int number) => tester
            .widget<Text>(find.byKey(ValueKey('held-$number')))
            .textSpan!
            .toPlainText();
        expect([heldTitle(13), heldTitle(14)], ['Feed', 'Card']);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('held-13-plate'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('held-14-plate'))).dy,
          ),
        );
        expect(
          find.descendant(
            of: find.byType(TrackerBoard),
            matching: find.byWidgetPredicate(
              (widget) => switch (widget.key) {
                ValueKey<String>(:final value) => value.endsWith('-plate'),
                _ => false,
              },
            ),
          ),
          findsNWidgets(2),
        );
      });

      // Task 237: the button in the bar of tabs, as over «In progress»
      // (task 567), turns the view of the items a session holds, and the
      // window keeps the view of each row; a row no view was chosen for has
      // the full one, its tasks of no epic (task 539).
      testWidgets("the view of a session's items is its row's, kept by the "
          'window', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        await show(tester, controller, consoles, '975e0f1b');
        window.holdTrackerTabs({
          job: [trackerTabPath(project, TrackerNumber(13))],
        });
        await tester.pumpAndSettle();
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        HeldView drawn() =>
            tester.widget<TrackerBoard>(find.byType(TrackerBoard)).view;
        expect(window.layout.heldViewOf(job), isNull);
        expect(drawn(), HeldView.full);
        final button = find.byKey(const ValueKey('held-view-tabs'));
        expect(
          find.descendant(of: find.byType(FileTabsBar), matching: button),
          findsOne,
        );
        for (final view in [
          HeldView.compact,
          HeldView.line,
          HeldView.full,
          HeldView.compact,
        ]) {
          await tester.tap(find.byKey(ValueKey('held-view-${view.name}')));
          await tester.pumpAndSettle();
          expect(window.layout.heldViewOf(job), view);
          expect(drawn(), view);
        }
        expect(find.byKey(const ValueKey('held-13-plate')), findsOne);
        expect(
          WindowLayout.decode(window.layout.encode())!.heldViewOf(job),
          HeldView.compact,
        );

        // Of the Conversation alone: over the console there is no board.
        await tester.tap(find.text(words.fileTabConsole));
        await tester.pumpAndSettle();
        expect(button, findsNothing);
      });

      // «по умолчанию режим "Компактно"», «надо в Беседе, где задача, но нет
      // эпика» (the owner, 2026-12-26, task 539).
      testWidgets('with an epic among the items the view starts compact; with '
          'no items there are no tabs of the views; the setting of each holds '
          'over it', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(10, 'Payments', epic: true),
          itemOf(13, 'Feed', status: 'working'),
        ]);
        await show(tester, controller, consoles, '975e0f1b');
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        final button = find.byKey(const ValueKey('held-view-tabs'));
        expect(button, findsNothing);
        expect(find.byType(TrackerBoard), findsNothing);
        window.holdTrackerTabs({
          job: [
            for (final n in [10, 13]) trackerTabPath(project, TrackerNumber(n)),
          ],
        });
        await tester.pumpAndSettle();
        expect(button, findsOne);
        HeldView drawn() =>
            tester.widget<TrackerBoard>(find.byType(TrackerBoard)).view;
        expect(drawn(), HeldView.compact);
        // «две настройки для Беседы: отдельно для задачи, отдельно для
        // эпика» (the owner, 2026-12-29).
        void start({required HeldView tasks, required HeldView epic}) =>
            window.takeSettings(
              (layout) => layout.withValues(
                WindowValues.fromJson({
                  'tracker.view_in_conversation_tasks': tasks.name,
                  'tracker.view_in_conversation_epic': epic.name,
                })!,
              ),
            );
        for (final (tasks, epic) in [
          (HeldView.compact, HeldView.line),
          (HeldView.line, HeldView.full),
        ]) {
          for (final (numbers, view) in [
            ([10, 13], epic),
            ([13], tasks),
            ([10], epic),
          ]) {
            start(tasks: tasks, epic: epic);
            window.holdTrackerTabs({
              job: [
                for (final n in numbers)
                  trackerTabPath(project, TrackerNumber(n)),
              ],
            });
            await tester.pumpAndSettle();
            expect(drawn(), view, reason: '$numbers');
            expect(
              tester.widget<HeldViewTabs>(button).view,
              view,
              reason: '$numbers',
            );
            expect(window.layout.heldViewOf(job), isNull);
          }
        }
        // A press on the one lit makes it the owner's: the setting moves it
        // no more.
        await tester.tap(find.byKey(const ValueKey('held-view-full')));
        window.takeSettings(
          (layout) => layout.withValues(const WindowValues()),
        );
        await tester.pumpAndSettle();
        expect(window.layout.heldViewOf(job), HeldView.full);
        expect(drawn(), HeldView.full);
      });

      // «в эпике лагает» (the owner, 2026-12-29): with the groups of an epic
      // open over the Conversation, each word of the sessions built all its
      // plates again, and each step of a scroll drew them all.
      testWidgets('the board over a Conversation is built again only as it '
          'changes, and a scroll draws no plate of it again', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(10, 'Payments', epic: true),
          for (var number = 11; number <= 50; number++)
            itemOf(number, 'Item $number', inEpic: 10),
        ]);
        final epic = trackerTabPath(project, TrackerNumber(10));
        await show(tester, controller, consoles, '975e0f1b');
        window
          ..holdTrackerTabs({
            job: [epic],
          })
          ..setHeldEpicShown(job, TrackerEpicGroup.pending, epic, shown: true);
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        TrackerBoard board() => tester.widget(find.byType(TrackerBoard));

        var before = board();
        var step = 0;
        Future<void> word() async {
          helper.publish(
            snapshotJson(
              agents: [
                agentSessionJson(id: 'it', jobId: '975e0f1b'),
                agentSessionJson(id: 'other ${step++}', jobId: 'aaaaaaaa'),
              ],
            ),
          );
          await tester.pump();
          await tester.pump();
        }

        final field = tester.widget(find.byType(SessionWordsField));
        await word();
        expect(
          tester.widget(find.byType(SessionWordsField)),
          same(field),
          reason: 'the word is of another session',
        );
        expect(board(), same(before));

        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byKey(const ValueKey('session-words-scroll')),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(position.maxScrollExtent, greaterThan(200));
        final words = tester.renderObject(
          find.byKey(const ValueKey('held-14')),
        );
        var scrolled = 0;
        var drawn = 0;
        debugOnProfilePaint = (object) {
          scrolled++;
          if (object == words) drawn++;
        };
        try {
          for (var step = 1; step <= 5; step++) {
            position.jumpTo(step * 10);
            await tester.pump();
          }
        } finally {
          debugOnProfilePaint = null;
        }
        expect(scrolled, greaterThan(0));
        expect(drawn, 0);

        // A press on a group, a turn of the view and an item let go of are
        // seen at once.
        window.setHeldEpicShown(
          job,
          TrackerEpicGroup.pending,
          epic,
          shown: false,
        );
        await tester.pumpAndSettle();
        expect(board(), isNot(same(before)));
        expect(find.byKey(const ValueKey('held-14')), findsNothing);
        before = board();
        window.setHeldViewOf(job, HeldView.line);
        await tester.pumpAndSettle();
        expect(board().view, HeldView.line);
        window.holdTrackerTabs(const {});
        await tester.pumpAndSettle();
        expect(find.byType(TrackerBoard), findsNothing);
      });

      // The state of a run is in no list of the tracker: the board, built
      // again only as it changes, is to notice it all the same (task 613).
      testWidgets(
        'the board over a Conversation follows the run of a routine',
        (tester) async {
          final (controller, consoles) = await withTracker(
            tester,
            const [],
            routines: [
              {
                'number': 0,
                'key': 'mail',
                'folder': 'routines/mail',
                'is_routine': true,
                'title': 'The mail',
                'status': null,
                'session': 'claude it',
                'routine': {'status': 'open', 'runner': 'agent'},
              },
            ],
          );
          await show(tester, controller, consoles, '975e0f1b');
          window.holdTrackerTabs({
            job: [trackerTabPath(project, const TrackerRoutineKey('mail'))],
          });
          Future<void> runs(Map<String, Object?> run) async {
            helper.publish(
              snapshotJson(
                  agents: [agentSessionJson(id: 'it', jobId: '975e0f1b')],
                )
                ..['routine_tasks'] = [
                  {
                    'project': project,
                    'key': 'mail',
                    'title': 'The mail',
                    'status': 'open',
                    'runner': 'agent',
                    'session': 'claude it',
                    ...run,
                  },
                ],
            );
            await tester.pumpAndSettle();
          }

          await runs(const {});
          await _pressHistoryTab(tester);
          await tester.pumpAndSettle();
          List<String> pills() => [
            for (final pill in tester.widgetList<TrackerPill>(
              find.descendant(
                of: find.byType(TrackerBoard),
                matching: find.byType(TrackerPill),
              ),
            ))
              pill.words,
          ];
          expect(find.byType(TrackerBoard), findsOneWidget);
          expect(pills(), isEmpty);
          await runs(const {'phase': 'agent', 'run': 'mail-1'});
          expect(pills(), ['RUNNING']);
          await runs(const {});
          expect(pills(), isEmpty);
        },
      );

      // «и "В работе" и в Беседе должен быть один виджет» (the owner,
      // 2026-12-26, task 567).
      testWidgets('the top of a Conversation and the tab in progress draw one '
          'board', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        await show(tester, controller, consoles, '975e0f1b');
        window.holdTrackerTabs({
          job: [trackerTabPath(project, TrackerNumber(13))],
        });
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        Finder on(Type place) => find.descendant(
          of: find.byType(place),
          matching: find.byType(TrackerBoard),
        );
        expect(on(SessionWordsField), findsOne);
        controller.showProject(project);
        window.changeProjectPage(
          project,
          (page) => page.copyWith(tab: ProjectPageTab.working),
        );
        await tester.pumpAndSettle();
        expect(on(TrackerWorkingView), findsOne);
        expect(on(SessionWordsField), findsNothing);
      });

      /// Where the tracker's items on the bar stand scrolled.
      ScrollPosition itemsScroll(WidgetTester tester) => tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('file-tabs-strip')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;

      // «Вид», 3: «открытая вкладка сама подводится в видимую часть ... при
      // открытии из панели, по `#N`». The review of task 238, finding 1: a
      // tab shown already, scrolled out of sight, stayed there.
      testWidgets("a press or a link on an item whose tab is shown, scrolled "
          'out of sight, brings it back', (tester) async {
        final numbers = [
          for (var number = 101; number <= 120; number++) number,
        ];
        final (controller, consoles) = await withTracker(tester, [
          for (final number in numbers)
            itemOf(number, 'Item', status: 'working'),
        ]);
        final paths = [
          for (final number in numbers)
            trackerTabPath(project, TrackerNumber(number)),
        ];
        await show(tester, controller, consoles, '975e0f1b');
        window.holdTrackerTabs({job: paths});
        for (final path in paths) {
          window.openFileTab(job, path);
        }
        window.showFileTab(job, paths.first);
        await tester.pumpAndSettle();
        final scroll = itemsScroll(tester);
        expect(scroll.maxScrollExtent, greaterThan(0), reason: 'no room');
        expect(scroll.pixels, 0);

        for (final (name, ask) in [
          (
            'a press',
            () => consoles.links.pressItem!(project, TrackerNumber(101)),
          ),
          (
            'a link',
            () => consoles.links.trackerItem!(project, TrackerNumber(101)),
          ),
          (
            'the Open Files block',
            () => consoles.links.showOpenFile!(paths.first),
          ),
        ]) {
          scroll.jumpTo(scroll.maxScrollExtent);
          await tester.pumpAndSettle();
          ask();
          await tester.pumpAndSettle();
          expect(window.layout.fileTabs[job]?.shown, paths.first, reason: name);
          expect(itemsScroll(tester).pixels, 0, reason: name);
        }
      });

      // The review of task 238, finding 2: the bar's items scrolled on one
      // row stood scrolled so on the next, as many items there, none shown.
      testWidgets("another row's items start from their own scroll", (
        tester,
      ) async {
        final mine = [for (var number = 101; number <= 120; number++) number];
        final theirs = [for (var number = 201; number <= 220; number++) number];
        final (controller, consoles) = await withTracker(tester, [
          for (final number in [...mine, ...theirs])
            itemOf(number, 'Item', status: 'working'),
        ]);
        await show(tester, controller, consoles, '975e0f1b');
        final held = {
          job: [
            for (final number in mine)
              trackerTabPath(project, TrackerNumber(number)),
          ],
          'job:aaaaaaaa': [
            for (final number in theirs)
              trackerTabPath(project, TrackerNumber(number)),
          ],
        };
        window.holdTrackerTabs(held);
        for (final MapEntry(:key, value: paths) in held.entries) {
          for (final path in paths) {
            window.openFileTab(key, path);
          }
          window.showFileTab(key, null);
        }
        await tester.pumpAndSettle();
        final scroll = itemsScroll(tester);
        expect(scroll.maxScrollExtent, greaterThan(0), reason: 'no room');
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pumpAndSettle();

        await show(tester, controller, consoles, 'aaaaaaaa');
        expect(window.layout.fileTabs['job:aaaaaaaa']?.files, hasLength(20));
        expect(window.layout.fileTabs['job:aaaaaaaa']?.shown, isNull);
        expect(itemsScroll(tester).pixels, 0);
      });

      // Requirement 11: «Ссылка #N в ленте или Беседе сразу открывает
      // вкладку пункта»; requirement 8, its tab closed opens so again.
      testWidgets("a link shows the item's tab at once, one closed too", (
        tester,
      ) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        final path = trackerTabPath(project, TrackerNumber(13));
        await show(tester, controller, consoles, '975e0f1b');
        window
          ..holdTrackerTabs({
            job: [path],
          })
          ..openFileTab(job, path)
          ..closeFileTab(job, path);
        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job]?.files, isEmpty);

        consoles.links.trackerItem!(project, TrackerNumber(13));
        await tester.pumpAndSettle();
        expect(controller.centreJob, '975e0f1b');
        expect(window.layout.fileTabs[job]?.files, [path]);
        expect(window.layout.fileTabs[job]?.shown, path);
      });

      // Task 647: a remark on a file goes to the task it was opened from.
      testWidgets("a file opened from a task's page, by its files or a link, "
          'remembers the task; opened otherwise, it forgets', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        final task = trackerTabPath(project, TrackerNumber(13));
        await show(tester, controller, consoles, '975e0f1b');
        window.openFileTab(job, task);
        await tester.pumpAndSettle();
        final page = tester.widget<TrackerTaskView>(
          find.byType(TrackerTaskView),
        );
        final feed = tester.widget<TrackerFeed>(find.byType(TrackerFeed));
        Map<String, String>? asked() => window.layout.fileTabs[job]?.askedBy;

        page.onOpenFile!(a);
        await tester.pumpAndSettle();
        expect(asked(), {a: task});

        await consoles.links.open(a);
        await tester.pumpAndSettle();
        expect(asked(), isEmpty);

        await feed.links.open(a);
        await tester.pumpAndSettle();
        expect(asked(), {a: task});

        // Pinned, it still does; asked for in the Explorer, no more.
        window.showFileTab(job, task);
        window.showFileTab(job, a);
        await tester.pumpAndSettle();
        expect(asked(), {a: task});
        await consoles.links.openFromTree(a, keep: false);
        await tester.pumpAndSettle();
        expect(asked(), isEmpty);
      });

      // Task 647: what is written of a place goes to the comment of the task
      // the picture was opened from, else to the prompt of the session
      // beside it, its Conversation open or not.
      testWidgets('remarks on a picture go to the task it was opened from, '
          'else to the prompt', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
        ]);
        final task = trackerTabPath(project, TrackerNumber(13));
        final picture = '${room.path}/login.png';
        await tester.runAsync(
          () async => File(picture).writeAsBytes(await pictureOf(40, 30)),
        );
        await show(tester, controller, consoles, '975e0f1b');
        final button = find.byKey(const ValueKey('file-marks'));
        Future<String> goes() async {
          final shown = find.byKey(const ValueKey('image-file-picture'));
          await pumpUntilDrawn(tester, () => shown.evaluate().isNotEmpty);
          final modes = window.markModes.of(job, picture);
          if (!modes.on) await tester.tap(button);
          await tester.pump();
          await tester.tapAt(
            tester.getCenter(shown),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          return tester
              .widget<Text>(find.byKey(const ValueKey('mark-note-goes')))
              .data!;
        }

        window.openFileTab(job, picture);
        await tester.pumpAndSettle();
        expect(await goes(), 'To the prompt · Enter adds it');
        await tester.enterText(
          find.byKey(const ValueKey('mark-note-field')),
          'kept',
        );

        // The same tab opened from the task's page: the words stay with it.
        window.openFileTab(job, picture, from: task);
        await tester.pumpAndSettle();
        expect(await goes(), 'To the comment on #13 · Enter adds it');
        expect(window.markModes.of(job, picture).words.text, 'kept');

        // A file with no places to write on has no button.
        window.openFileTab(job, a);
        await tester.pumpAndSettle();
        expect(button, findsNothing);
        // Closed, its words go with the tab.
        window.closeFileTab(job, picture);
        await tester.pumpAndSettle();
        expect(window.markModes.of(job, picture).words.text, isEmpty);
      });

      // Requirement 8: «Показывается соседняя слева, а если её нет —
      // Беседа», left as the bar stands, the epics first (risk 3).
      testWidgets("an item's tab shown closed: its left neighbour on the bar, "
          'then the Conversation', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(10, 'Payments', epic: true, status: 'working'),
          itemOf(13, 'Feed', status: 'working'),
        ]);
        final epic = trackerTabPath(project, TrackerNumber(10));
        final task = trackerTabPath(project, TrackerNumber(13));
        await show(tester, controller, consoles, '975e0f1b');
        window
          ..holdTrackerTabs({
            job: [task, epic],
          })
          ..openFileTab(job, epic)
          ..openFileTab(job, task);
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job]?.files.first, task);

        await tester.tap(_closeOfTab('#13'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[job]?.shown, epic);
        expect(window.layout.fileTabs[job]?.held, [task, epic]);

        await tester.tap(
          _closeOfTab('Epic #10'),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(conversationShown(job), isTrue);
        expect(window.layout.fileTabs[job]?.files, isEmpty);
      });

      // Task 507 and its review: left of the first tab of the owner's own
      // stands the console, whatever kind of tab it is, and left of the
      // others the one the bar shows there, the tracker's before the files
      // however they were opened.
      testWidgets('the first tab after the held ones closed: the console, '
          'the next ones: their left on the bar', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(13, 'Feed', status: 'working'),
          itemOf(14, 'Card'),
        ]);
        final held = trackerTabPath(project, TrackerNumber(13));
        final item = trackerTabPath(project, TrackerNumber(14));
        final changes = trackerChangesTabPath(project, 13);
        await show(tester, controller, consoles, '975e0f1b');
        for (final first in [item, changes]) {
          window
            ..holdTrackerTabs({
              job: [held],
            })
            ..openFileTab(job, held)
            ..openFileTab(job, a)
            ..openFileTab(job, first)
            ..showFileTab(job, a);
          await tester.pumpAndSettle();
          expect(window.layout.fileTabs[job]?.files, [held, a, first]);

          void close(String path) => tester
              .widget<FileTabsBar>(find.byType(FileTabsBar))
              .onClose(path);
          close(a);
          await tester.pumpAndSettle();
          expect(window.layout.fileTabs[job]?.shown, first);
          close(first);
          await tester.pumpAndSettle();
          expect(window.layout.fileTabs[job]?.files, [held]);
          expect(window.layout.fileTabs[job]?.shown, isNull);
          expect(conversationShown(job), isFalse);
        }
      });

      // Task 623: an item is a tab like any of its project's page, closed
      // with no question; a new item's words beside it stay.
      testWidgets("on its project's page an item's tab closes as any there, "
          'a draft of words beside it kept', (tester) async {
        final (controller, consoles) = await withTracker(tester, [
          itemOf(10, 'Payments', epic: true),
        ]);
        final epic = trackerTabPath(project, TrackerNumber(10));
        consoles.links.trackerItem!(project, TrackerNumber(10));
        await tester.pumpAndSettle();
        final book = tester
            .widget<FileTabsBar>(find.byType(FileTabsBar))
            .tracker!;
        final draft = trackerNewTabPath(project, book.newDraftId(), epic: 10);
        window.openFileTab(page, draft);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('tracker-new-title')),
          'Pay by card',
        );
        await tester.pump();
        window.showFileTab(page, epic);
        await tester.pumpAndSettle();
        // The page itself does not close (task 293).
        expect(_closeOfTab(words.agentsProjectRow), findsNothing);

        await tester.tap(
          _closeOfTab('Epic #10'),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.text(words.trackerNewDiscardAsk), findsNothing);
        expect(controller.centreProject, folder);
        expect(window.layout.fileTabs[page], FileTabs(files: [draft]));
        expect(book.newDraft(draft)?.title, 'Pay by card');
      });
    });

    /// Task 41: a project's page, by its folder as the snapshot writes it.
    group("a project's page", () {
      const folder = '~/dev/app';

      testWidgets('names the project, says its folder, starts a session in '
          'it, and the right panel follows it', (tester) async {
        final starts = <NewSessionStart>[];
        final shownProject = ShownProject();
        addTearDown(shownProject.dispose);
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          shownProject: shownProject,
          host: (controller) => WindowPanelHost(
            controller,
            consoles.conductor,
            const NativeControl(),
            starts.add,
          ),
        );

        controller.showProject(folder);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('project-page:$folder')),
          findsOneWidget,
        );
        expect(find.text('app'), findsOneWidget);
        expect(find.text(folder), findsOneWidget);
        expect(shownProject.project, '/Users/owner/dev/app');
        expect(
          centreTitle(
            controller,
            consoles.conductor,
            words,
            layout: window.layout,
          ),
          '$windowName — app',
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('file-tab-page')),
            matching: find.text(words.agentsProjectRow),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('project-page-new-session')));
        expect(starts, hasLength(1));
        expect((starts.single as NewSessionInFolder).folder, folder);

        // A project's page does not close: its tab has no cross (task 293).
        expect(_closeOfTab(words.agentsProjectRow), findsNothing);

        controller.openSection(DashboardSection.alerts);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('project-page:$folder')),
          findsNothing,
        );
        expect(shownProject.project, isNull);
      });

      // Task 533: the links under the folder and the cards of the tracker.
      testWidgets('has links to its folder and to its repository on the web', (
        tester,
      ) async {
        final room = Directory.systemTemp.createTempSync('saqlume-project');
        addTearDown(() => room.deleteSync(recursive: true));
        Directory('${room.path}/.git').createSync();
        final config = File('${room.path}/.git/config')
          ..writeAsStringSync('[core]\n');
        final opened = NoLinkOpener();
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          tracker: TrackerBook.new,
          host: (controller) => WindowPanelHost(
            controller,
            consoles.conductor,
            const NativeControl(),
            (_) {},
            () {},
            opened,
          ),
        );
        final repo = find.byKey(const Key('project-page-repo'));

        controller.showProject(room.path);
        await tester.pumpAndSettle();
        expect(repo, findsNothing);
        expect(
          find.byKey(const Key('project-page-start-tracker')),
          findsOneWidget,
        );
        // ⌥⌘R opens the same folder here (task 595).
        expect(
          find.text('${words.rowActionRevealInFinder} (⌥⌘R)'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('project-page-reveal')));
        expect(opened.asked, [Uri.directory(room.path)]);

        // Published since: the link comes once the page is built again.
        config.writeAsStringSync(
          '[remote "origin"]\n\turl = https://github.com/ann/app.git\n',
        );
        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        controller.showProject(room.path);
        await tester.pumpAndSettle();
        expect(find.text(words.gitCardOpenOnGitHub), findsOneWidget);
        await tester.tap(repo);
        expect(opened.asked.last, Uri.parse('https://github.com/ann/app'));
      });

      // «добавь кнопку открытия проекта в редакторе» (the owner,
      // 2026-12-26).
      testWidgets('has a link to its folder in the code editor, once the '
          'computer has one', (tester) async {
        final room = Directory.systemTemp.createTempSync('saqlume-project');
        addTearDown(() => room.deleteSync(recursive: true));
        const code = CodeEditor(
          id: 'vscode',
          name: 'Visual Studio Code',
          app: '/Applications/Visual Studio Code.app',
        );
        const cursor = CodeEditor(
          id: 'cursor',
          name: 'Cursor',
          app: '/Applications/Cursor.app',
        );
        var installed = <CodeEditor>[];
        final opened = <(String, String)>[];
        final editors = CodeEditors(
          remembered: () => null,
          remember: (_) {},
          find: () async => installed,
          open: (editor, path, {line, column}) async {
            opened.add((editor.id, path));
            return true;
          },
        );
        addTearDown(editors.dispose);
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          host: (controller) => WindowPanelHost(
            controller,
            consoles.conductor,
            const NativeControl(),
            (_) {},
            () {},
            NoLinkOpener(),
            () => const [],
            editors,
          ),
        );
        final link = find.byKey(const Key('project-page-editor'));
        controller.showProject(room.path);
        await tester.pumpAndSettle();
        expect(link, findsNothing);

        installed = [code];
        await editors.refresh();
        await tester.pumpAndSettle();
        expect(
          find.text('${words.worktreeOpenInEditor('Visual Studio Code')} (⌘O)'),
          findsOneWidget,
        );
        await tester.tap(link);
        await tester.pumpAndSettle();
        expect(opened, [('vscode', room.path)]);

        // Of several the owner is asked, and the link names none.
        installed = [code, cursor];
        await editors.refresh();
        await tester.pumpAndSettle();
        expect(
          find.text('${words.worktreeOpenInCodeEditor} (⌘O)'),
          findsOneWidget,
        );
      });

      /// A folder that keeps a tracker of [items].
      String withTracker([List<Map<String, Object?>> items = const []]) {
        final room = Directory.systemTemp.createTempSync('saqlume-project');
        addTearDown(() => room.deleteSync(recursive: true));
        Directory('${room.path}/.saqlume/tracker').createSync(recursive: true);
        helper
          ..reply('tracker_list', {
            'project': room.path,
            'exists': true,
            'revision': 1,
            'items': items,
            'aliases': <String, Object?>{},
            'notes': null,
          })
          ..reply('tracker_analytics', {
            'from': '2026-11-12T12:00:00Z',
            'to': '2026-12-12T12:00:00Z',
            'step': 'week',
            'figures': <String, Object?>{},
            'gates': <Object?>[],
            'stages': <Object?>[],
          });
        return room.path;
      }

      Map<String, Object?> task(int number, {String status = 'working'}) => {
        'number': number,
        'folder': '$number-x',
        'is_epic': false,
        'title': 'Item $number',
        'status': status,
        'session': 'claude a',
      };

      final working = find.byKey(
        const ValueKey('file-tab-project-tab:working'),
      );
      final analytics = find.byKey(
        const ValueKey('file-tab-project-tab:analytics'),
      );
      final pageTab = find.byKey(const ValueKey('file-tab-page'));

      // Tasks 269 and 532: how the work of a project's tracker goes stands
      // on a tab of its own, asked of the helper once it is shown.
      testWidgets('a project with a tracker has a tab of its analytics', (
        tester,
      ) async {
        final room = withTracker();
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          tracker: TrackerBook.new,
        );
        List<Object?> asked() => [
          for (final request in helper.requests)
            if (request.type == 'tracker_analytics') request.payload,
        ];

        controller.showProject(room);
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('project-page:$room')), findsOneWidget);
        expect(find.byKey(const Key('tracker-analytics')), findsNothing);
        expect(asked(), isEmpty);

        await tester.tap(analytics);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tracker-analytics')), findsOneWidget);
        expect(find.byKey(ValueKey('project-page:$room')), findsNothing);
        expect(asked(), [
          {'project': room, 'days': 30},
        ]);
        expect(
          find.byKey(const ValueKey('project-working-view')),
          findsNothing,
        );

        // A project without one has its page alone, whatever tab the other
        // was left on, which is there again with it.
        controller.showProject(folder);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tracker-analytics')), findsNothing);
        expect(working, findsNothing);
        expect(analytics, findsNothing);
        expect(pageTab, findsOneWidget);
        controller.showProject(room);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tracker-analytics')), findsOneWidget);
      });

      // Task 532.
      testWidgets('the tab in progress says how much waits, turns the view of '
          'its tasks, and gives way to a file', (tester) async {
        final room = withTracker([task(1), task(2, status: 'review')]);
        final consoles = tabConsoles();
        late final TrackerBook book;
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          tracker: (controller) => book = TrackerBook(controller),
        );
        controller.showProject(room);
        await tester.runAsync(() async {
          await book.watch(room);
          await pumpEventQueue();
        });
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: working,
            matching: find.text(
              '${words.blockTrackerWorking} ${words.trackerWorkingWaiting(1)}',
            ),
          ),
          findsOneWidget,
        );

        await tester.tap(working);
        await tester.pumpAndSettle();
        expect(find.byType(TrackerWorkingView), findsOneWidget);
        expect(find.byType(HeldTaskPlate), findsNWidgets(2));
        expect(window.layout.projectPageOf(room).tab, ProjectPageTab.working);

        final view = find.byKey(const ValueKey('project-working-view'));
        await tester.tap(find.byKey(const ValueKey('held-view-full')));
        await tester.pumpAndSettle();
        expect(window.layout.projectPageOf(room).workingView, HeldView.full);
        expect(window.layout.projectPageOf(room).epicViews, isEmpty);
        expect(
          tester
              .widget<TrackerWorkingView>(find.byType(TrackerWorkingView))
              .page,
          window.layout.projectPageOf(room),
        );

        // A file over the page: its tab is the one shown, the page's button
        // is not there; a press on the page's tab comes back to it.
        window.openFileTab(projectPageKey(room), a);
        await tester.pumpAndSettle();
        expect(view, findsNothing);
        expect(find.byType(TrackerWorkingView).hitTestable(), findsNothing);
        await tester.tap(working);
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[projectPageKey(room)]?.shown, isNull);
        expect(view, findsOneWidget);

        await tester.tap(pageTab);
        await tester.pumpAndSettle();
        expect(window.layout.projectPageOf(room).tab, ProjectPageTab.project);
        expect(find.byType(TrackerWorkingView), findsNothing);
      });

      // The page of a working copy keeps its own tab, and the view and the
      // folds of the tasks by the tracker's folder: kept by the copy's, its
      // tab «In progress» and the epic opened from it parted (the review of
      // the design of task 539, point 90 of the bar).
      testWidgets("a working copy's page shares the folds of its tasks with "
          "the epic's", (tester) async {
        final items = [
          {...task(10), 'is_epic': true},
          {...task(13), 'epic': 10},
          {...task(14, status: 'open'), 'epic': 10},
        ];
        final room = withTracker(items);
        final copy = '$room/.claude/worktrees/card';
        Directory('$room/.git/worktrees/card').createSync(recursive: true);
        File('$room/.git/worktrees/card/commondir')
            .writeAsStringSync('../..\n');
        Directory(copy).createSync(recursive: true);
        File('$copy/.git')
            .writeAsStringSync('gitdir: $room/.git/worktrees/card\n');
        helper.replyBy(
          'tracker_task',
          (payload) => {
            'item': items.firstWhere(
              (item) => item['number'] == payload['number'],
            ),
            'folder': '$room/.saqlume/tracker/x',
            'body': '',
            'entries': <Object?>[],
          },
        );
        final consoles = tabConsoles();
        late final TrackerBook book;
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          tracker: (controller) => book = TrackerBook(controller),
        );
        Finder key(String key) => find.byKey(ValueKey(key));
        controller.showProject(copy);
        await tester.runAsync(() async {
          await book.watch(copy);
          await pumpEventQueue();
        });
        await tester.pumpAndSettle();
        await tester.tap(working);
        await tester.pumpAndSettle();
        await tester.tap(key('held-view-full'));
        await tester.pumpAndSettle();
        final pending = key(
          'tracker-working-fold-${TrackerEpicGroup.pending.name}-10',
        );
        await tester.tap(pending);
        await tester.pumpAndSettle();
        expect(key('held-14-plate'), findsNothing);

        consoles.links.trackerItem!(room, TrackerNumber(10));
        await tester.pumpAndSettle();
        expect(find.byType(TrackerWorkingView), findsNothing);
        expect(
          tester.widget<HeldTaskPlate>(find.byType(HeldTaskPlate)).view,
          HeldView.compact,
        );
        expect(key('held-14-plate'), findsNothing);
        await tester.tap(key('held-view-line'));
        await tester.pumpAndSettle();
        await tester.tap(pending);
        await tester.pumpAndSettle();

        controller.showProject(copy);
        await tester.pumpAndSettle();
        final page = tester
            .widget<TrackerWorkingView>(find.byType(TrackerWorkingView))
            .page;
        expect(page.workingView, HeldView.full);
        expect(page.epicViews, {10: HeldView.line});
        expect(page.isFolded(TrackerEpicGroup.pending, 10), isFalse);
      });

      testWidgets('a file opened over it goes by the page, and stays with it', (
        tester,
      ) async {
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
        );
        controller.showProject(folder);
        await tester.pumpAndSettle();

        await cmdClick(tester, consoles, a);
        expect(
          window.layout.fileTabs[projectPageKey(folder)],
          FileTabs(files: [a], shown: a),
        );

        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        controller.showProject(folder);
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs[projectPageKey(folder)]?.shown, a);
      });
    });

    group('over a page', () {
      testWidgets('a markdown link opens a tab over it, named by the page', (
        tester,
      ) async {
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
        );
        expect(centreTabsKey(controller, consoles.conductor), isNull);
        expect(centreFilesKey(controller, consoles.conductor), 'page:overview');

        await cmdClick(tester, consoles, a);
        expect(
          window.layout.fileTabs['page:overview'],
          FileTabs(files: [a], shown: a),
        );
        expect(opener.asked, isEmpty);
        expect(consoles.links.shownFile!(), a);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('file-tab-page')),
            matching: find.text(words.sectionOverview),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('file-tab-console')), findsNothing);
        expect(await drawn(tester), ['A']);
      });

      testWidgets('Esc on its fleeting tab goes back to the page', (
        tester,
      ) async {
        final consoles = tabConsoles();
        await open(tester, consoles: consoles, window: window);
        await cmdClick(tester, consoles, a);
        expect(slanted(tester, a), isTrue);

        await esc(tester);
        expect(window.layout.fileTabs['page:overview'], isNull);
        expect(find.byType(FileTabsBar), findsNothing);
        // The page is under the file all along: the file is what goes, and
        // the page is what a press meets.
        expect(find.byType(MarkdownView), findsNothing);
        expect(
          find.byKey(DashboardSection.overview.key).hitTestable(),
          findsOneWidget,
        );
      });

      testWidgets('each page has its own tabs', (tester) async {
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
        );
        await cmdClick(tester, consoles, a);

        controller.openSection(DashboardSection.settings);
        await tester.pumpAndSettle();
        expect(find.byType(FileTabsBar), findsNothing);
        expect(find.byKey(DashboardSection.settings.key), findsOneWidget);
        await cmdClick(tester, consoles, b);
        expect(
          window.layout.fileTabs['page:settings'],
          FileTabs(files: [b], shown: b),
        );

        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        expect(
          window.layout.fileTabs['page:overview'],
          FileTabs(files: [a], shown: a),
        );
        expect(tabName(a), findsOneWidget);
        expect(tabName(b), findsNothing);
      });

      /// What a page is opened for, an anchor on it, is not to lie under
      /// the file shown over it (task 77, review); a bare press keeps the
      /// file, as a row's console keeps its own.
      testWidgets('opened for something on it, a page shows itself, not '
          'its file', (tester) async {
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
        );
        controller.openSection(DashboardSection.settings);
        await tester.pumpAndSettle();
        await cmdClick(tester, consoles, a);
        expect(window.layout.fileTabs['page:settings']!.shown, a);

        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        controller.openSection(DashboardSection.settings);
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs['page:settings']!.shown, a);
        expect(find.byType(MarkdownView), findsOneWidget);

        controller.openSection(
          DashboardSection.settings,
          anchor: DashboardAnchor.hooks,
        );
        await tester.pumpAndSettle();
        expect(window.layout.fileTabs['page:settings']!.files, [a]);
        expect(window.layout.fileTabs['page:settings']!.shown, isNull);
        expect(find.byType(MarkdownView), findsNothing);
      });

      /// From page to page nothing the panel watches changes: the centre
      /// tells the Open Files block itself (task 77, review).
      testWidgets("the Open Files block is told of another page's files", (
        tester,
      ) async {
        final consoles = tabConsoles();
        final links = consoles.links;
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
        );
        await cmdClick(tester, consoles, a);
        var told = 0;
        links.openFilesChanged.addListener(() => told++);

        controller.openSection(DashboardSection.settings);
        await tester.pumpAndSettle();
        expect(told, 1);
        expect(links.openFiles!()?.files, isEmpty);

        controller.openSection(DashboardSection.overview);
        await tester.pumpAndSettle();
        expect(told, 2);
        expect(links.openFiles!()?.files, [a]);
      });

      /// The workflow card of Settings looks at a file in a tab over the
      /// page and edits it in the code editor, through the window's links.
      /// A console the centre waited for comes with the conductor's word
      /// alone: the files go by its row's key then, and the block is told
      /// (task 77, second review).
      testWidgets('the Open Files block is told of a console the conductor '
          'shows', (tester) async {
        final consoles = tabConsoles();
        final links = consoles.links;
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          snapshot: snapshotJson(
            agents: [agentSessionJson(id: 'it', jobId: '975e0f1b')],
          ),
        );
        await cmdClick(tester, consoles, a);
        expect(links.openFiles!()?.files, [a]);
        controller.showConsole('975e0f1b');
        await tester.pump();
        expect(centreFilesKey(controller, consoles.conductor), 'page:overview');
        var told = 0;
        links.openFilesChanged.addListener(() => told++);

        consoles.conductor.open('975e0f1b');
        await tester.pumpAndSettle();
        expect(centreFilesKey(controller, consoles.conductor), 'job:975e0f1b');
        expect(told, 1);
        expect(links.openFiles!()?.files, isEmpty);
      });

      testWidgets("Settings' workflow files go by the window's links", (
        tester,
      ) async {
        final consoles = tabConsoles();
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
        );
        controller.openSection(DashboardSection.settings);
        await tester.pumpAndSettle();
        final page = tester.widget<SettingsPage>(find.byType(SettingsPage));
        expect(page.viewFile, consoles.links.viewFile);
        expect(page.editFile, consoles.links.editFile);
      });

      testWidgets('a file pressed in the Explorer opens a tab over it', (
        tester,
      ) async {
        final consoles = tabConsoles();
        await open(tester, consoles: consoles, window: window);
        await consoles.links.openFromTree(a, keep: false);
        await tester.pumpAndSettle();
        expect(
          window.layout.fileTabs['page:overview'],
          FileTabs(files: [a], shown: a),
        );
        expect(opener.asked, isEmpty);
      });

      testWidgets("a console shown goes by its row's tabs, not the page's", (
        tester,
      ) async {
        final (controller, consoles) = await console(tester);
        expect(centreFilesKey(controller, consoles.conductor), 'job:975e0f1b');
        controller.openSection(DashboardSection.settings);
        await tester.pumpAndSettle();
        expect(centreFilesKey(controller, consoles.conductor), 'page:settings');
        // History is a row's: over a page there is none to put.
        expect(centreTabsKey(controller, consoles.conductor), isNull);
      });
    });

    // The owner's word on the proposal of task 208 (2026-12-08): «продолжи»
    // and «повтори» after an error «и в поле под консолью», the terminal's
    // strip, as in History under the error, by one rule and one choice.
    group("the window's ways after an error on the strip", () {
      final failedAt = DateTime.utc(2026, 11, 12, 10, 1);
      Map<String, Object?> entry(String kind, String text, int minute) => {
        'kind': kind,
        'text': text,
        'at': '2026-11-12T10:0$minute:00Z',
      };
      final failed = [
        entry('prompt', 'fix the panel', 0),
        entry('failure', 'API Error: Overloaded.', 1),
      ];

      /// The helper's list with the console's row, [id], saying its
      /// conversation is [length] long, and what the session said,
      /// [summary]. Each case a row of its own: the ways chosen are the
      /// window's, kept across cases.
      Map<String, Object?> said(
        String id,
        int length, {
        Map<String, Object?>? summary,
        String state = 'idleInferred',
        List<Map<String, Object?>>? questions,
      }) => snapshotJson(
        agents: [
          {
            // Waiting, as a session whose turn an error ended: one at
            // work has its ways spent.
            ...agentSessionJson(id: id, jobId: '975e0f1b', state: state),
            'conversation': {'key': 'claude:failed', 'length': length},
            'summary': ?summary,
            'console_questions': ?questions,
          },
        ],
      );

      /// The console of the row over [entries], its prompt up, what it was
      /// written so far let go. It tells what it sends the window's own
      /// book, as the window's consoles do, for History to read
      /// ([sentPrompts]); the case leaves it as it found it.
      /// The consoles of the last [failing].
      late WindowConsoles shown;

      Future<FakeConsolePty> failing(
        WidgetTester tester,
        String id,
        List<Map<String, Object?>> entries, {
        Map<String, Object?>? summary,
        String state = 'idleInferred',
        List<Map<String, Object?>>? questions,
        double? raised,
      }) async {
        helper.reply('describe_conversation', {
          'key': 'claude:failed',
          'entries': entries,
        });
        final consoles = tabConsoles(world: FakeConsoleWorld()..sent = null);
        shown = consoles;
        if (raised != null) {
          consoles.bottoms.remember('975e0f1b', open: true, share: raised);
        }
        addTearDown(() => sentPrompts.forget(sentKeyOfJob('975e0f1b')));
        final controller = await open(
          tester,
          consoles: consoles,
          window: window,
          snapshot: said(
            id,
            entries.length,
            summary: summary,
            state: state,
            questions: questions,
          ),
        );
        await show(tester, controller, consoles, '975e0f1b');
        final pty = consoles.world.ptys.last;
        pty.say(claudePrompt);
        await tester.pump();
        pty.written.clear();
        return pty;
      }

      Finder box(int index) => find.byKey(ValueKey('strip-suggestion-$index'));
      final strip = find.byKey(const ValueKey('strip-suggestions'));

      /// The words of box [index] on the strip.
      Text wordsOf(WidgetTester tester, int index) => tester.widget<Text>(
        find.descendant(of: box(index), matching: find.byType(Text)),
      );

      /// The words on the strip, a box each.
      List<String> onStrip(WidgetTester tester) => [
        for (var index = 0; box(index).evaluate().isNotEmpty; index++)
          wordsOf(tester, index).data!,
      ];

      /// Whether the way of box [index] is drawn quiet: chosen.
      bool quiet(WidgetTester tester, int index) =>
          wordsOf(tester, index).style!.color!.a < 1;

      /// The inks of the ways under the error on History's page, its tab
      /// shown, a way each, as they are written: lit, quiet once chosen,
      /// none once spent.
      Future<List<int>> inHistory(WidgetTester tester) async {
        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        final ways = tester
            .widget<MdGridView>(find.byType(MdGridView))
            .frames
            .singleWhere((frame) => frame.mark == '›');
        return [
          for (final span in [
            ...ways.spans,
          ]..sort((a, b) => a.start.compareTo(b.start)))
            span.ink,
        ];
      }

      // Task 411, its show: Claude Code's `/model` stood in the console,
      // and History said nothing over its prompt.
      testWidgets('History says over its prompt that the console asks a '
          'question in its input line\'s place, and no more once it went', (
        tester,
      ) async {
        final words = lookupAppLocalizations(const Locale('en'));
        final asks = find.text(words.conversationConsoleAsks);
        final pty = await failing(tester, 'console-asks', failed);
        await _pressHistoryTab(tester);
        await tester.pump();
        expect(asks, findsNothing);

        pty.say(claudeLimitMenu);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1100));
        expect(asks, findsOneWidget);

        // A prompt sent meanwhile waits for the question, and is said to:
        // it came back refused before (the show of task 411).
        final held = find.text(words.conversationConsoleAsksHeld);
        await tester.enterText(
          find.byKey(const ValueKey('conversation-prompt-field')),
          '#411 accept trial',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(heldSendDelay);
        await tester.pump(const Duration(seconds: 2));
        expect(held, findsOneWidget);
        expect(find.text(words.conversationPromptAsks), findsNothing);
        expect(pty.written.join(), isNot(contains('#411')));
        // Seen, that it is not lost: «его не было видно ни в Беседе, ни
        // в строке промпта» (the owner at the second show).
        final waiting = find.text('❯ #411 accept trial');
        expect(waiting, findsOneWidget);

        pty.say(claudePrompt);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(asks, findsNothing);
        expect(held, findsNothing);
        // Kept a moment after the question went, and seen meanwhile
        // (codex review of task 411, round 1, finding 1).
        expect(waiting, findsOneWidget);
        expect(
          find.text(words.conversationConsoleWaits),
          findsOneWidget,
          reason: 'what waits is said (codex review, round 2, finding 6)',
        );
        await tester.pump(const Duration(seconds: 8));
        expect(waiting, findsNothing);
        expect(find.text(words.conversationConsoleWaits), findsNothing);
        expect(pty.written, ['\x1b[200~#411 accept trial\x1b[201~', '\r']);
      });

      // Task 481: the console asked while the bridge was swapped, and the
      // Conversation said «ждёт ввода» over a question it did not name.
      testWidgets('a picker no guard holds is read over the prompt, and gone '
          'the moment the console has its prompt back', (tester) async {
        final words = lookupAppLocalizations(const Locale('en'));
        final pty = await failing(
          tester,
          'console-questions',
          failed,
          state: 'waitingPermission',
          questions: [
            {
              'question': 'Which colour?',
              'multi_select': false,
              'options': [
                {'label': 'Red', 'description': 'warm'},
                {'label': 'Blue'},
              ],
            },
            {
              'question': 'Which sizes?',
              'multi_select': false,
              'options': [
                {'label': 'Small'},
              ],
            },
          ],
        );
        pty.say(claudeLimitMenu);
        await tester.pump();
        await _pressHistoryTab(tester);
        await tester.pump();

        expect(find.text(words.conversationConsoleAnswerThere), findsOneWidget);
        expect(find.text(words.conversationConsoleAsks), findsNothing);
        for (final line in [
          '? Which colour?',
          '  · Red — warm',
          '  · Blue',
          '? Which sizes?',
          '  · Small',
        ]) {
          expect(find.text(line, findRichText: true), findsOneWidget);
        }
        await tester.pump(const Duration(milliseconds: 1100));

        pty.say(claudePrompt);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text(words.conversationConsoleAnswerThere), findsNothing);
        expect(
          find.text('? Which colour?', findRichText: true),
          findsNothing,
          reason: 'answered, though the helper has not said so yet',
        );
        await tester.pump(const Duration(seconds: 8));
      });

      // Codex review of task 481, round 1: the list was held to a third of
      // the window, and the bottom terminal leaves the Conversation less.
      for (final raised in [0.5, 0.7, 0.85]) {
        testWidgets('a long picker of the console leaves the prompt its field '
            'over a bottom terminal at $raised', (tester) async {
          final pty = await failing(
            tester,
            'console-questions-$raised',
            failed,
            raised: raised,
            questions: [
              for (var i = 1; i <= 4; i++)
                {
                  'question': 'Which part $i?',
                  'multi_select': false,
                  'options': [
                    for (var j = 1; j <= 4; j++) {'label': 'Way $i.$j'},
                  ],
                },
            ],
          );
          pty.say(claudeLimitMenu);
          await tester.pump();
          await _pressHistoryTab(tester);
          await tester.pump();

          expect(tester.takeException(), isNull);
          final list = find.byKey(
            const ValueKey('conversation-console-questions'),
          );
          final field = find.byKey(const ValueKey('conversation-prompt-field'));
          final bottom = tester
              .getRect(find.byKey(const ValueKey('history-over')))
              .bottom;
          expect(field.hitTestable(), findsOneWidget);
          expect(tester.getRect(field).bottom, lessThanOrEqualTo(bottom));
          expect(
            tester.getRect(list).bottom,
            lessThanOrEqualTo(tester.getRect(field).top),
          );
          await tester.pump(const Duration(seconds: 8));
          final conductor = shown.conductor;
          await conductor
              .existingBottomOf(conductor.shown!)!
              .release(quitting: true);
        });
      }

      testWidgets('the strip offers «★ continue» and «try again», and a click '
          "sends one, History's and the strip's spent by it at once", (
        tester,
      ) async {
        final pressed = actionsHeard();
        final pty = await failing(tester, 'strip-sends', failed);
        expect(onStrip(tester), ['★ continue', 'try again']);
        expect(quiet(tester, 0), isFalse);

        await tester.tap(box(0));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(seconds: 1));
        expect(pty.written, ['\x1b[200~continue\x1b[201~', '\r']);
        expect(pressed.single, containsPair('offered_by', 'error'));
        expect(pressed.single, containsPair('place', 'strip'));
        expect(pressed.single, containsPair('text', 'continue'));
        expect(chosenWays.of('strip-sends', list: windowWaysList(failedAt)), {
          'continue',
        }, reason: "chosen of the list History keys the error's ways by");
        expect(
          chosenWays.of('strip-sends'),
          isEmpty,
          reason: "not of the session's",
        );
        // The prompt sent after the error takes them off the strip at once,
        // as the helper's does, History's page having it after them: they
        // stood, and a second click sent «continue» again (the review of
        // task 208, round 4, finding 2).
        expect(strip, findsNothing, reason: 'spent by the prompt sent');

        // On History's page the prompt sent stands after them before the
        // helper brings it: spent, none lit.
        final inks = await inHistory(tester);
        expect(
          tester
              .widget<MdGridView>(find.byType(MdGridView))
              .frames
              .map((frame) => frame.mark),
          ['❯', '∷', '›', '❯'],
          reason: 'the prompt sent on the page, after them',
        );
        expect(inks, isEmpty, reason: 'spent, they take a Command-click alone');
        expect(strip, findsNothing, reason: 'none on the strip under it');
      });

      testWidgets('a Command-click puts one into the prompt, chosen on '
          "History's page too, and one chosen there goes quiet on the strip", (
        tester,
      ) async {
        final pty = await failing(tester, 'strip-puts', failed);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(box(1));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(seconds: 11));
        expect(pty.written, ['\x1b[200~try again\n\x1b[201~']);
        expect(quiet(tester, 1), isTrue);
        expect(quiet(tester, 0), isFalse);

        // History's page: the way chosen quiet, the other lit.
        final inks = await inHistory(tester);
        expect(inks, [MdInk.said | MdInk.quiet, MdInk.quiet]);

        // Chosen there, as a press on the page chooses it, it goes quiet on
        // the strip.
        chosenWays.choose(
          'strip-puts',
          'continue',
          list: windowWaysList(failedAt),
        );
        await tester.tap(find.text(words.fileTabConsole));
        await tester.pumpAndSettle();
        expect(onStrip(tester), ['★ continue', 'try again']);
        expect(quiet(tester, 0), isTrue);
        expect(quiet(tester, 1), isTrue);
      });

      testWidgets("the owner's prompt after the error takes them off the "
          'strip', (tester) async {
        await failing(tester, 'strip-prompted', failed);
        expect(onStrip(tester), ['★ continue', 'try again']);

        final prompted = [...failed, entry('prompt', 'continue', 2)];
        helper.reply('describe_conversation', {
          'key': 'claude:failed',
          'entries': prompted,
        });
        helper.publish(said('strip-prompted', prompted.length));
        await tester.pumpAndSettle();
        expect(strip, findsNothing);
      });

      testWidgets("the session's ways given before the error give way to the "
          "window's, and those it gave after it stand alone", (tester) async {
        const before = '2026-11-12T10:00:30Z';
        final listed = [
          entry('prompt', 'fix the panel', 0),
          {...entry('suggestions', 'build it', 0), 'at': before},
          entry('failure', 'API Error: Overloaded.', 1),
        ];
        await failing(
          tester,
          'strip-own',
          listed,
          summary: {
            'now': 'building',
            'suggestions': ['build it'],
            'at': before,
            'suggestions_at': before,
          },
        );
        expect(onStrip(tester), ['★ continue', 'try again']);

        // The session gives its own after the error: the summary says so
        // with the row, before the conversation is read again.
        final given = {
          'now': 'building',
          'suggestions': ['check it'],
          'at': '2026-11-12T10:02:00Z',
          'suggestions_at': '2026-11-12T10:02:00Z',
        };
        helper.publish(said('strip-own', listed.length, summary: given));
        await tester.pumpAndSettle();
        expect(onStrip(tester), ['check it']);

        final answered = [...listed, entry('suggestions', 'check it', 2)];
        helper.reply('describe_conversation', {
          'key': 'claude:failed',
          'entries': answered,
        });
        helper.publish(said('strip-own', answered.length, summary: given));
        await tester.pumpAndSettle();
        expect(onStrip(tester), ['check it']);
      });

      // The review of task 208, round 4, finding 2: a turn the scheduler
      // fires (`/loop`) comes with no prompt, and a plain click on the
      // strip sent «continue» into it, where History's page has them spent.
      testWidgets("with the agent at work they stand spent, as History's: "
          'quiet, a click sends nothing, one with Command puts the way into '
          'the prompt', (tester) async {
        final pty = await failing(
          tester,
          'strip-working',
          failed,
          state: 'working',
        );
        expect(onStrip(tester), ['★ continue', 'try again']);

        await tester.tap(box(0));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(seconds: 11));
        expect(pty.written, isEmpty, reason: 'a plain click sends nothing');
        expect(
          chosenWays.of('strip-working', list: windowWaysList(failedAt)),
          isEmpty,
        );
        expect(quiet(tester, 0), isTrue);
        expect(quiet(tester, 1), isTrue);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(box(1));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(seconds: 11));
        expect(pty.written, ['\x1b[200~try again\n\x1b[201~']);
      });

      // The review of task 208, round 4, finding 4: the helper writes the
      // session's ways into the conversation with an answer alone, and the
      // strip showed those given after the error by `set_summary`, History's
      // page the window's under the same error.
      testWidgets('ways the session gave after the error with no answer '
          "stand under it on History's page as on the strip, the window's "
          'nowhere', (tester) async {
        await failing(
          tester,
          'strip-later',
          failed,
          summary: {
            'now': 'building',
            'suggestions': ['check it'],
            'at': '2026-11-12T10:02:00Z',
            'suggestions_at': '2026-11-12T10:02:00Z',
          },
        );
        expect(onStrip(tester), ['check it']);

        await _pressHistoryTab(tester);
        await tester.pumpAndSettle();
        final grid = tester.widget<MdGridView>(find.byType(MdGridView));
        expect(grid.frames.map((frame) => frame.mark), ['❯', '∷', '›']);
        expect(grid.text.substring(grid.frames.last.start), 'check it');
        expect(grid.text, isNot(contains('continue')));
      });

      // The session's own ways on the strip are spent as History's are
      // (`latestWaysSpent` by `waysSpent`): a plain click sent them in the
      // agent's turn, and after a prompt sent from the strip, before the
      // helper brought it and cleared them (task 208, after the review's
      // round 4).
      group("the session's own ways on the strip", () {
        final asked = [entry('prompt', 'fix the panel', 0)];
        const given = {
          'now': 'building',
          'suggestions': ['check it', 'build it'],
          'at': '2026-11-12T10:00:30Z',
          'suggestions_at': '2026-11-12T10:00:30Z',
        };

        testWidgets('are spent by a prompt sent from it: a plain click on '
            'another sends nothing', (tester) async {
          final pty = await failing(tester, 'own-sent', asked, summary: given);
          expect(onStrip(tester), ['check it', 'build it']);
          expect(quiet(tester, 1), isFalse);

          await tester.tap(box(0));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(seconds: 1));
          expect(pty.written, ['\x1b[200~check it\x1b[201~', '\r']);
          pty.written.clear();

          await tester.tap(box(1));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(seconds: 11));
          expect(pty.written, isEmpty, reason: 'spent by the prompt sent');
          expect(quiet(tester, 1), isTrue);
        });

        // «сначала /rename, потом „принимаю“» (task 495).
        testWidgets('are not spent by a command sent from it', (tester) async {
          final pty = await failing(
            tester,
            'own-command',
            asked,
            summary: {
              ...given,
              'suggestions': ['/rename it', 'build it'],
            },
          );
          await tester.tap(box(0));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(seconds: 1));
          expect(pty.written, ['\x1b[200~/rename it\x1b[201~', '\r']);
          pty.written.clear();
          expect(quiet(tester, 1), isFalse);

          await tester.tap(box(1));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(seconds: 11));
          expect(pty.written, ['\x1b[200~build it\x1b[201~', '\r']);
        });

        // The review of task 495, finding 1: the phrase took the command's
        // place before its paste, and went under one Enter with it after.
        for (final (ms, meta) in [
          (100, false),
          (300, false),
          (100, true),
          (300, true),
        ]) {
          testWidgets('take no press for $ms ms after a command, not typed '
              'yet${meta ? ', with Command' : ''}', (tester) async {
            final id = 'own-hasty-$ms-$meta';
            final pty = await failing(
              tester,
              id,
              asked,
              summary: {
                ...given,
                'suggestions': ['/rename it', 'build it'],
              },
            );
            await tester.tap(box(0));
            await tester.pump(Duration(milliseconds: ms));
            expect(quiet(tester, 1), isTrue);
            if (meta) {
              await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
            }
            await tester.tap(box(1));
            if (meta) {
              await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
            }
            await tester.pump(const Duration(milliseconds: 600));
            await tester.pump(const Duration(seconds: 1));
            expect(pty.written, ['\x1b[200~/rename it\x1b[201~', '\r']);
            expect(chosenWays.of(id), isNot(contains('build it')));
            pty.written.clear();

            await tester.pump();
            expect(quiet(tester, 1), isFalse, reason: 'live once it went');
            await tester.tap(box(1));
            await tester.pump(const Duration(milliseconds: 600));
            await tester.pump(const Duration(seconds: 11));
            expect(pty.written, ['\x1b[200~build it\x1b[201~', '\r']);
          });
        }

        testWidgets('are spent while the agent is at work: a plain click '
            'sends nothing, one with Command puts the way into the prompt', (
          tester,
        ) async {
          final pty = await failing(
            tester,
            'own-working',
            asked,
            summary: given,
            state: 'working',
          );
          expect(onStrip(tester), ['check it', 'build it']);

          await tester.tap(box(0));
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(seconds: 11));
          expect(pty.written, isEmpty, reason: 'a plain click sends nothing');
          expect(quiet(tester, 0), isTrue);
          expect(quiet(tester, 1), isTrue);

          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.tap(box(1));
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump(const Duration(seconds: 11));
          expect(pty.written, ['\x1b[200~build it\n\x1b[201~']);
        });
      });
    });
  });
}

/// The console of [job] in the centre, as a press on its row shows it.
Future<void> show(
  WidgetTester tester,
  AppController controller,
  WindowConsoles consoles,
  String job,
) async {
  controller.showConsole(job);
  consoles.conductor.open(job);
  await tester.pumpAndSettle();
}

/// The close of the tab named [label] on the bar of tabs.
Finder _closeOfTab(String label) => find.descendant(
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
);

/// A press on History's tab over the console: it shows History.
Future<void> _pressHistoryTab(WidgetTester tester) =>
    tester.tap(find.byKey(const ValueKey('file-tab-history')));

/// The list of [project] with task 13 alone, its [offers] by number in the
/// states given (`open`, `task`, `fix`, `drop`), at [revision].
Map<String, Object?> _offersList(
  String project,
  int revision,
  Map<int, String> offers,
) => {
  'project': project,
  'exists': true,
  'revision': revision,
  'items': [_offersItem(revision, offers)],
  'aliases': <String, Object?>{},
  'notes': null,
};

/// Task 13 in a list at [revision], its [offers] as [_offersList] has them.
Map<String, Object?> _offersItem(int revision, Map<int, String> offers) => {
  'number': 13,
  'folder': '13-feed',
  'is_epic': false,
  'epic': null,
  'title': 'The feed',
  'status': 'working',
  'order': 1024,
  'created': '2026-11-19T15:40:00+05:00',
  'closed': null,
  'entries': offers.length,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'stamp': 's$revision',
  'offers': [
    for (final MapEntry(key: number, value: state) in offers.entries)
      {'number': number, 'state': state},
  ],
};

/// Task 13 of [project] read at [revision], its feed saying each of
/// [offers].
Map<String, Object?> _offersTask(
  String project,
  int revision,
  Map<int, String> offers,
) => {
  'item': _offersItem(revision, offers),
  'folder': '$project/.saqlume/tracker/13-feed',
  'body': 'The feed.',
  'entries': [
    for (final number in offers.keys)
      {
        'at': '2026-12-06 10:1$number',
        'author': 'note',
        'text': 'offer $number by claude app: Offer $number\n\nIt is.',
      },
  ],
};
