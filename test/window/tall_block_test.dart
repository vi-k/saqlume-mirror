import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/action_log_heard.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// A block over the whole height of its side, and the blocks of a project
/// kept as the owner left them there: task 521, his words of 2026-12-25,
/// «бывает тесно. постоянно делаю вручную» and «чтобы у каждого проекта
/// было своё состояние блоков ToDo, Git и Explorer». See
/// `docs/records/2026-12-25-tall-block-design.md`.
void main() {
  const alerts = CompactBlockKind.alerts;
  const charts = CompactBlockKind.charts;
  const processes = CompactBlockKind.processes;
  const devices = CompactBlockKind.devices;
  const git = CompactBlockKind.git;
  const changes = CompactBlockKind.changes;
  const files = CompactBlockKind.files;
  const mainFiles = CompactBlockKind.mainFiles;

  late FakeHelper helper;
  late Directory root;
  late String project;
  late String near;
  late String other;

  setUp(() {
    helper = FakeHelper()..reply('set_panel_fold', {});
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    root = Directory.systemTemp.createTempSync('tall_block_test');
    final home = root.resolveSymbolicLinksSync();
    project = '$home/saqlume';
    near = '$project/.claude/worktrees/near';
    other = '$home/other';
    for (final main in [project, other]) {
      Directory('$main/.git').createSync(recursive: true);
      File('$main/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    }
    final admin = '$project/.git/worktrees/near';
    Directory(admin).createSync(recursive: true);
    File('$admin/gitdir').writeAsStringSync('$near/.git\n');
    File('$admin/HEAD').writeAsStringSync('ref: refs/heads/near\n');
    File('$admin/commondir').writeAsStringSync('../..\n');
    Directory(near).createSync(recursive: true);
    File('$near/.git').writeAsStringSync('gitdir: $admin\n');
  });

  tearDown(() => root.deleteSync(recursive: true));

  Finder block(CompactBlockKind kind) => find.byKey(ValueKey(kind));
  Finder part(CompactBlockKind kind, String key) =>
      find.descendant(of: block(kind), matching: find.byKey(ValueKey(key)));
  Finder heading(CompactBlockKind kind) =>
      find.byKey(ValueKey('block-carry-${kind.name}'));
  Finder button(CompactBlockKind kind) => part(kind, 'block-tall');

  /// The blocks of [kinds] drawn open.
  Set<CompactBlockKind> open(
    WidgetTester tester,
    List<CompactBlockKind> kinds,
  ) => {
    for (final kind in kinds)
      if (tester
          .widgetList<BlockFold>(
            find.descendant(of: block(kind), matching: find.byType(BlockFold)),
          )
          .any((fold) => fold.kind == kind && !fold.folded))
        kind,
  };
  const health = [alerts, charts, processes, devices];

  /// The mouse of the case, on nothing yet.
  Future<TestGesture> mouse(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    return mouse;
  }

  /// Rests [pointer] on the heading of [kind] and presses its button.
  Future<void> pressTall(
    WidgetTester tester,
    TestGesture pointer,
    CompactBlockKind kind,
  ) async {
    await pointer.moveTo(tester.getCenter(heading(kind)));
    await tester.pumpAndSettle();
    await tester.tap(button(kind));
    await tester.pumpAndSettle();
  }

  Future<WindowCase> openHealth(
    WidgetTester tester, {
    WindowLayout? layout,
    List<String> folded = const [],
  }) => openWindow(
    tester,
    helper,
    layout: layout,
    size: const Size(1400, 1200),
    snapshot: snapshotJson(
      settings: settingsJson(compactFolded: folded),
      incidents: [incidentJson()],
      topConsumers: [topConsumerJson()],
    ),
  );

  List<Object?> foldsAsked() => [
    for (final request in helper.requests)
      if (request.type == 'set_panel_fold') request.payload,
  ];

  testWidgets('the button shows under the pointer, makes the block tall, '
      'and brings every block back as it stood', (tester) async {
    final heard = actionsHeard();
    final opened = await openHealth(
      tester,
      folded: [blockFold(processes), blockFold(devices)],
    );
    expect(open(tester, health), {alerts, charts});
    expect(find.byKey(const ValueKey('block-tall')), findsNothing);

    // A folded block as well as an open one.
    final pointer = await mouse(tester);
    await pressTall(tester, pointer, processes);
    expect(open(tester, health), {processes});
    expect(opened.window.layout.tallOn(PanelTab.health), processes);

    await pointer.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(button(processes), findsOneWidget, reason: 'stays on the tall one');
    expect(find.byKey(const ValueKey('block-tall')), findsOneWidget);

    await tester.tap(button(processes));
    await tester.pumpAndSettle();
    expect(open(tester, health), {alerts, charts});
    expect(foldsAsked(), isEmpty, reason: 'nobody folded anything');
    expect(
      [
        for (final line in heard)
          if (line['event'] case 'block_tall' || 'block_fold')
            (line['event'], line['what'], line['on']),
      ],
      [('block_tall', 'processes', true), ('block_tall', 'processes', false)],
    );
  });

  testWidgets('a press on a heading or its mark moves the height, on the '
      'tall one gives it back', (tester) async {
    final opened = await openHealth(
      tester,
      layout: WindowLayout.initial.withTall(PanelTab.health, processes),
    );
    expect(open(tester, health), {processes});

    await tester.tap(heading(alerts));
    await tester.pumpAndSettle();
    expect(open(tester, health), {alerts});
    await tester.tap(part(charts, 'block-fold'));
    await tester.pumpAndSettle();
    expect(open(tester, health), {charts});

    await tester.tap(heading(charts));
    await tester.pumpAndSettle();
    expect(open(tester, health), health.toSet());
    expect(opened.window.layout.tallOn(PanelTab.health), isNull);
    expect(foldsAsked(), isEmpty);
  });

  testWidgets('the tall block takes the height but the headings', (
    tester,
  ) async {
    await openHealth(tester);
    final before = tester.getSize(block(charts)).height;
    final pointer = await mouse(tester);
    await pressTall(tester, pointer, charts);
    expect(tester.getSize(block(charts)).height, greaterThanOrEqualTo(before));
    for (final kind in [alerts, processes, devices]) {
      expect(tester.getSize(block(kind)).height, lessThan(30), reason: '$kind');
    }
  });

  testWidgets('one block beside the agents is offered no height, and two '
      'are', (tester) async {
    final opened = await openHealth(
      tester,
      layout: WindowLayout.initial.carriedToLeft(devices),
    );
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(heading(devices)));
    await tester.pumpAndSettle();
    expect(button(devices), findsNothing);

    opened.window.carryBlockToLeft(processes, beside: devices, before: false);
    await tester.pumpAndSettle();
    await pressTall(tester, pointer, devices);
    expect(open(tester, [devices, processes]), {devices});
    expect(opened.window.layout.tallOn(null), devices);
    expect(open(tester, [alerts, charts]), {alerts, charts});

    // Alone again, it stands as it was left, and offers nothing.
    opened.window.carryBlockToTab(processes, PanelTab.health);
    await tester.pumpAndSettle();
    expect(open(tester, [devices]), {devices});
    expect(button(devices), findsNothing);
  });

  testWidgets('the status bar brings the incidents into sight past a tall '
      'block', (tester) async {
    final opened = await openHealth(
      tester,
      layout: WindowLayout.initial.withTall(PanelTab.health, processes),
      folded: [blockFold(alerts)],
    );
    await tester.tap(find.byKey(const ValueKey('status-bar-incidents-press')));
    await tester.pumpAndSettle();
    expect(opened.window.layout.tallOn(PanelTab.health), isNull);
    expect(open(tester, health), containsAll([alerts, processes]));
    expect(foldsAsked(), [
      {'name': blockFold(alerts), 'folded': false},
    ]);
  });

  testWidgets('a screen reader finds the button with no pointer', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await openHealth(tester);
    expect(button(charts), findsOneWidget);
  });

  group('the blocks of a project', () {
    Future<WindowCase> openProject(
      WidgetTester tester,
      String folder,
      PanelTab tab,
    ) async {
      final opened = await openHealth(tester);
      await show(tester, opened, folder, tab);
      return opened;
    }

    testWidgets('stand as they were left in each, its worktree with it', (
      tester,
    ) async {
      final opened = await openProject(tester, project, PanelTab.source);
      await tester.tap(heading(git));
      await tester.pumpAndSettle();
      expect(open(tester, [changes, git]), {changes});
      expect(foldsAsked(), isEmpty, reason: 'the helper keeps no fold of it');

      await show(tester, opened, other, PanelTab.source);
      expect(open(tester, [changes, git]), {changes, git});
      final pointer = await mouse(tester);
      await pressTall(tester, pointer, git);
      expect(open(tester, [changes, git]), {git});

      await show(tester, opened, near, PanelTab.source);
      expect(opened.window.layout.place, near);
      expect(opened.window.layout.blocksPlace, project);
      expect(open(tester, [changes, git]), {changes});

      await show(tester, opened, other, PanelTab.source);
      expect(open(tester, [changes, git]), {git});
    });

    testWidgets('a block of the machine among them is one for all', (
      tester,
    ) async {
      final opened = await openProject(tester, project, PanelTab.source);
      opened.window.carryBlockToTab(processes, PanelTab.source);
      await tester.pumpAndSettle();
      await tester.tap(heading(processes));
      await tester.pumpAndSettle();
      expect(foldsAsked(), [
        {'name': blockFold(processes), 'folded': true},
      ]);
      await show(tester, opened, other, PanelTab.source);
      expect(open(tester, [processes]), isEmpty);
    });

    testWidgets('the main checkout\'s files tall give way while there is '
        'nothing beside, and come back', (tester) async {
      final opened = await openProject(tester, near, PanelTab.explorer);
      final pointer = await mouse(tester);
      await pressTall(tester, pointer, mainFiles);
      expect(open(tester, [mainFiles, files]), {mainFiles});

      await show(tester, opened, project, PanelTab.explorer);
      expect(open(tester, [files]), {files});

      await show(tester, opened, near, PanelTab.explorer);
      expect(open(tester, [mainFiles, files]), {mainFiles});
    });
  });
}

/// Shows the page of the project in [folder] in the centre, [tab] open.
Future<void> show(
  WidgetTester tester,
  WindowCase opened,
  String folder,
  PanelTab tab,
) async {
  opened.controller.showProject(folder);
  await tester.pumpAndSettle();
  opened.window.openTab(tab);
  await tester.pumpAndSettle();
}
