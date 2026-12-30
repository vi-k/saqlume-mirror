import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/centre.dart';
import 'package:saqlume/window/recent_stops.dart';
import 'package:saqlume/window/stop_switcher.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// Task 234: «не закрывать окно задачи при завершении сессии». A session
/// that leaves the window takes no tab of the tracker with it: each goes to
/// the place of its item without that row, and the centre on one with it.
void main() {
  late FakeHelper helper;
  late Directory room;
  late String project;
  late String ten;
  late String thirteen;
  late String fourteen;
  const job = 'job:aaaa0001';
  const other = 'job:bbbb0002';

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    room = Directory.systemTemp.createTempSync('saqlume-row-leaves');
    addTearDown(() => room.deleteSync(recursive: true));
    project = room.resolveSymbolicLinksSync();
    Directory('$project/.saqlume/tracker').createSync(recursive: true);
    ten = trackerTabPath(project, TrackerNumber(10));
    thirteen = trackerTabPath(project, TrackerNumber(13));
    fourteen = trackerTabPath(project, TrackerNumber(14));
  });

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

  /// Epic 10, led by [lead], task 13 in it, task 14 in none.
  Map<String, Object?> listOf(int revision, {String? lead = 'claude conv-1'}) =>
      {
        'project': project,
        'exists': true,
        'revision': revision,
        'git': 'ok',
        'items': [item(10, epic: true, lead: lead), item(13, of: 10), item(14)],
        'aliases': <String, Object?>{},
        'notes': null,
      };

  Map<String, Object?> rowA() => agentSessionJson(
    name: 'a',
    vendor: 'claude',
    jobId: 'aaaa0001',
    conversationId: 'conv-1',
    cwd: project,
  );

  Map<String, Object?> rowB() => agentSessionJson(
    id: 'session-2',
    name: 'b',
    vendor: 'claude',
    jobId: 'bbbb0002',
    conversationId: 'conv-2',
    cwd: project,
  );

  String later(int seconds) =>
      DateTime.parse(fixedCapturedAt)
          .add(Duration(seconds: seconds))
          .toIso8601String();

  Map<String, Object?> snapshot(
    int revision,
    String capturedAt, {
    List<Map<String, Object?>>? agents,
    List<Map<String, Object?>> unloaded = const [],
  }) => {
    ...snapshotJson(
      capturedAt: capturedAt,
      agents: agents ?? [rowA()],
      unloadedSessions: unloaded,
    ),
    'trackers': [
      {'project': project, 'revision': revision},
    ],
  };

  Future<WindowCase> openOn(
    WidgetTester tester,
    WindowLayout layout, {
    List<Map<String, Object?>>? agents,
    List<Map<String, Object?>> unloaded = const [],
    String? lead = 'claude conv-1',
  }) async {
    helper
      ..reply('tracker_list', listOf(1, lead: lead))
      ..replyBy(
        'tracker_task',
        (payload) => {
          'item': switch (payload['number']) {
            10 => item(10, epic: true, lead: lead),
            14 => item(14),
            final number => item(number! as int, of: 10),
          },
          'request': '',
          'conversation': <Object?>[],
        },
      );
    final opened = await openWindow(
      tester,
      helper,
      world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
      layout: layout,
      snapshot: snapshot(
        1,
        fixedCapturedAt,
        agents: agents,
        unloaded: unloaded,
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  CentrePages centre(WidgetTester tester) =>
      tester.widget<CentrePages>(find.byType(CentrePages));

  /// The lead ended once it wrapped up, as the tracker ends it: its job
  /// deleted, the epic not let go.
  Future<void> deleteJob(WidgetTester tester) async {
    unawaited(centre(tester).host.removeJob('aaaa0001'));
    await tester.pumpAndSettle();
  }

  /// The rows of [snapshot] gone from the helper's lists for longer than
  /// the window waits.
  Future<void> missedForAMinute(
    WidgetTester tester, {
    List<Map<String, Object?>> agents = const [],
  }) async {
    for (final seconds in [5, 70]) {
      helper.publish(snapshot(1, later(seconds), agents: agents));
      await tester.pumpAndSettle();
    }
  }

  Future<void> done(WindowCase opened) async {
    await opened.consoles.conductor.releaseAll();
  }

  WindowLayout onConsole() =>
      WindowLayout.initial.showing(DashboardSection.overview, job: 'aaaa0001');

  // Requirement 1, the row's «Удалить»: a task of the epic it leads goes to
  // its project's page, no row leading the epic now, and lasts a restart
  // (requirement 9). The centre on the Console goes as ever (requirement
  // 6).
  testWidgets("deleted on its row: a task of the epic it led goes to its "
      "project's page, not shown, and lasts a restart", (tester) async {
    // «Удалить» stands on a conversation with no process.
    final opened = await openOn(
      tester,
      onConsole(),
      agents: const [],
      unloaded: [
        unloadedSessionJson(
          jobId: 'aaaa0001',
          conversationId: 'conv-1',
          name: 'a',
          cwd: project,
        ),
      ],
    );
    final links = centre(tester).links;
    links.trackerItem!(project, TrackerNumber(13));
    await tester.pumpAndSettle();
    opened.window.showFileTab(job, null);
    await tester.pumpAndSettle();
    expect(opened.window.layout.fileTabs[job]?.files, [thirteen]);
    helper.reply('tracker_change', listOf(2, lead: null));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_row('a')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('row-remove-job-claude-501-aaaa0001')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(opened.consoles.world.removed, ['aaaa0001']);
    expect(
      opened.window.layout.fileTabs[projectPageKey(project)],
      FileTabs(files: [thirteen]),
    );
    expect(
      opened.window.layout.fileTabs[job]?.files ?? const <String>[],
      isNot(contains(thirteen)),
    );
    expect(opened.controller.centreJob, isNull);
    final restarted = WindowLayout.decode(opened.window.layout.encode())!;
    expect(restarted.fileTabs[projectPageKey(project)]?.files, [thirteen]);
    await done(opened);
  });

  // Requirement 2: the centre goes with the tab it shows, the comment in
  // hand, rather than to «Overview».
  testWidgets("a lead ended while its task's tab is shown: the centre goes "
      "with it to its project's page, the comment focused again", (
    tester,
  ) async {
    final opened = await openOn(tester, onConsole());
    centre(tester).links.trackerItem!(project, TrackerNumber(13));
    await tester.pumpAndSettle();
    expect(opened.window.layout.fileTabs[job]?.shown, thirteen);
    final comment = find.byKey(const ValueKey('tracker-comment'));
    await tester.tap(comment);
    await tester.enterText(comment, 'half a thought');
    await tester.pumpAndSettle();

    await deleteJob(tester);

    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.centreProject, project);
    expect(
      opened.window.layout.fileTabs[projectPageKey(project)],
      FileTabs(files: [thirteen], shown: thirteen),
    );
    final field = tester.widget<EditableText>(
      find.descendant(of: comment, matching: find.byType(EditableText)),
    );
    expect(field.controller.text, 'half a thought');
    expect(field.focusNode.hasFocus, isTrue);
    await done(opened);
  });

  // Requirement 5: the epic the lead held stays held, its row gone: its
  // tab shown goes to its project's page, the centre with it.
  testWidgets("a lead ended on its epic's tab: the centre goes to its "
      "project's page", (tester) async {
    final opened = await openOn(tester, onConsole());
    opened.window.openFileTab(job, ten);
    await tester.pumpAndSettle();

    await deleteJob(tester);

    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.centreProject, project);
    expect(opened.window.layout.fileTabs[projectPageKey(project)]?.shown, ten);
    await done(opened);
  });

  // Requirement 1: a task of no epic goes to its project's page, the centre on
  // it with it.
  testWidgets('a task of no epic shown beside a lead ended: the centre goes '
      "to its project's page", (tester) async {
    final opened = await openOn(tester, onConsole());
    // As a task made in a new task's tab there stands.
    opened.window.openFileTab(job, fourteen);
    await tester.pumpAndSettle();
    final comment = find.byKey(const ValueKey('tracker-comment'));
    await tester.tap(comment);
    await tester.enterText(comment, 'half a thought');
    await tester.pumpAndSettle();

    await deleteJob(tester);

    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.centreProject, project);
    expect(
      opened.window.layout.fileTabs[projectPageKey(project)],
      FileTabs(files: [fourteen], shown: fourteen),
    );
    expect(
      opened.window.layout.fileTabs[job]?.files,
      isNot(contains(fourteen)),
    );
    // The page builds its view anew: the comment is the draft's, and
    // the keys are back in it.
    final field = tester.widget<EditableText>(
      find.descendant(of: comment, matching: find.byType(EditableText)),
    );
    expect(field.controller.text, 'half a thought');
    expect(field.focusNode.hasFocus, isTrue);
    await done(opened);
  });

  // Task 623: the changes of a task are the row's own, and go with it; the
  // place of the tab shown was looked up there and was none.
  testWidgets('a row deleted with the changes of its task shown: the task '
      "beside goes to its project's page, which shows a tab of its own", (
    tester,
  ) async {
    final opened = await openOn(
      tester,
      onConsole()
          .withFileOpened(job, fourteen)
          .withFileOpened(job, trackerChangesTabPath(project, 10)),
    );
    // With the session's project, as its row's «Удалить» says it.
    unawaited(centre(tester).host.removeJob('aaaa0001', project: project));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(opened.controller.centreProject, project);
    expect(
      opened.window.layout.fileTabs[projectPageKey(project)],
      FileTabs(files: [fourteen]),
    );
    await done(opened);
  });

  // Requirement 1: the epic led by another row: a task's tab goes there.
  testWidgets("a task's tab beside a row deleted goes to the row leading its "
      'epic', (tester) async {
    final opened = await openOn(
      tester,
      onConsole().withFileOpened(job, thirteen).withFileShown(job, null),
      agents: [rowA(), rowB()],
      lead: 'claude conv-2',
    );
    expect(opened.window.layout.fileTabs[job]?.files, [thirteen]);

    await deleteJob(tester);

    expect(opened.window.layout.fileTabs[other]?.files, contains(thirteen));
    expect(
      opened.window.layout.fileTabs[job]?.files ?? const <String>[],
      isNot(contains(thirteen)),
    );
    await done(opened);
  });

  // Requirements 1 to 3: a new task's words go with its tab to its
  // project's page, its field in hand.
  testWidgets("a new task shown beside a row deleted: to its project's page "
      'with its words and its field', (tester) async {
    final opened = await openOn(tester, onConsole());
    final tracker = centre(tester).tracker!;
    final path = trackerNewTabPath(project, tracker.newDraftId());
    opened.window.openFileTab(job, path);
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('tracker-new-title'));
    await tester.tap(title);
    await tester.enterText(title, 'Half a task');
    await tester.pumpAndSettle();

    await deleteJob(tester);

    final page = projectPageKey(project);
    expect(
      opened.window.layout.fileTabs[page],
      FileTabs(files: [path], shown: path),
    );
    expect(opened.controller.centreProject, project);
    expect(opened.controller.centreJob, isNull);
    expect(tracker.newDraft(path)?.title, 'Half a task');
    final field = tester.widget<EditableText>(
      find.descendant(of: title, matching: find.byType(EditableText)),
    );
    expect(field.focusNode.hasFocus, isTrue);
    await done(opened);
  });

  // Requirement 3: a minute missed by the lists takes no words with it.
  testWidgets("a new task of the epic beside a row missed for a minute: to "
      "its project's page, its words kept", (tester) async {
    final opened = await openOn(tester, onConsole());
    final tracker = centre(tester).tracker!;
    final path = trackerNewTabPath(project, tracker.newDraftId(), epic: 10);
    opened.window
      ..openFileTab(job, path)
      ..showFileTab(job, null);
    tracker.keepNewDraft(path, title: 'Kept', body: 'words');
    opened.controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();

    await missedForAMinute(tester);

    expect(opened.window.layout.fileTabs[job], isNull);
    expect(opened.window.layout.fileTabs[projectPageKey(project)]?.files, [
      path,
    ]);
    expect(tracker.newDraft(path)?.body, 'words');
    await done(opened);
  });

  // Requirement 6: the files go with the row, as ever; a tracker's tab
  // goes to its place.
  testWidgets("a row missed for a minute: its files go with it, its task's "
      "tab to its project's page", (tester) async {
    final notes = '${room.path}/notes.md';
    File(notes).writeAsStringSync('# Notes\n');
    final opened = await openOn(
      tester,
      onConsole().withFileOpened(job, notes).withFileOpened(job, thirteen),
    );
    opened.controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    expect(opened.window.layout.fileTabs[job]?.files, [notes, thirteen]);

    await missedForAMinute(tester);

    expect(opened.window.layout.fileTabs[job], isNull);
    expect(
      opened.window.layout.fileTabs[projectPageKey(project)],
      FileTabs(files: [thirteen]),
    );
    await done(opened);
  });

  // Requirement 4: while the row is missed, a link and a press go to the
  // item's place without it, not to its console.
  testWidgets('a link and a press while the row is missed go to the place '
      'without it', (tester) async {
    final opened = await openOn(tester, onConsole());
    opened.controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    helper.publish(snapshot(1, later(5), agents: const []));
    await tester.pumpAndSettle();

    final links = centre(tester).links;
    links.trackerItem!(project, TrackerNumber(13));
    await tester.pumpAndSettle();
    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.centreProject, project);
    expect(
      opened.window.layout.fileTabs[projectPageKey(project)]?.shown,
      thirteen,
    );

    links.pressItem!(project, TrackerNumber(10));
    await tester.pumpAndSettle();
    expect(opened.controller.centreJob, isNull);
    expect(opened.window.layout.fileTabs[projectPageKey(project)]?.shown, ten);
    await done(opened);
  });

  // Requirement 7: Control-Tab's stop of the tab moved is its new place,
  // once.
  testWidgets("Control-Tab to a task's tab moved goes to its new place, "
      'which the list names once', (tester) async {
    final opened = await openOn(tester, onConsole());
    centre(tester).links.trackerItem!(project, TrackerNumber(13));
    await tester.pumpAndSettle();
    opened.controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();

    await deleteJob(tester);
    expect(opened.controller.centreProject, isNull);

    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.controlLeft,
      platform: 'macos',
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.tab, platform: 'macos');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.tab, platform: 'macos');
    await tester.pump(const Duration(milliseconds: 300));
    final stops = [
      for (final row
          in tester.widget<StopSwitcher>(find.byType(StopSwitcher)).rows)
        row.stop,
    ];
    expect(stops.where((stop) => stop is CentreStop && stop.tab == thirteen), [
      ProjectStop(project, tab: thirteen),
    ]);
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.controlLeft,
      platform: 'macos',
    );
    for (var turn = 0; turn < 5; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(opened.controller.centreProject, project);
    expect(
      opened.window.layout.fileTabs[projectPageKey(project)]?.shown,
      thirteen,
    );
    await done(opened);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Requirement 8: a soft end leaves the row and its tabs.
  testWidgets('a row unloaded keeps its tabs', (tester) async {
    final opened = await openOn(
      tester,
      onConsole().withFileOpened(job, thirteen).withFileShown(job, null),
    );
    opened.controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();

    for (final seconds in [5, 70]) {
      helper.publish(
        snapshot(
          1,
          later(seconds),
          agents: const [],
          unloaded: [
            unloadedSessionJson(jobId: 'aaaa0001', conversationId: 'conv-1'),
          ],
        ),
      );
      await tester.pumpAndSettle();
    }

    expect(opened.window.layout.fileTabs[job]?.files, contains(thirteen));
    expect(opened.window.layout.fileTabs[projectPageKey(project)], isNull);
    await done(opened);
  });
}

/// The row named [label] in a block of the panel.
Finder _row(String label) =>
    find.descendant(of: find.byType(CompactBlock), matching: find.text(label));
