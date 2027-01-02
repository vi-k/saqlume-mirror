import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/offers_place.dart';
import 'package:saqlume/console/session_heading.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/tracker/tracker_model.dart' show TrackerNumber;
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/list_memory.dart';
import '../support/where_it_stands.dart';

Settings panelSaid(List<CompactBlockChoice> blocks) =>
    Settings(sleepMode: SleepMode.agentsOnly, compactBlocks: blocks);

void main() {
  test('a part of the layout tells its listeners when it changes, and only '
      'then', () {
    final controller = WindowController(memory: ListMemory());
    addTearDown(controller.dispose);
    final byNumber = controller.watch(
      (layout) => layout.trackerArchiveByNumber,
    );
    var told = 0;
    void hear() => told++;
    byNumber.addListener(hear);

    controller.toggleTab(PanelTab.health);
    controller.resize(WindowSide.right, 420, windowWidth: 3000);
    controller.setTrackerWaitingOnly(!controller.layout.trackerWaitingOnly);
    expect(told, 0, reason: 'nothing of the Archive changed');
    expect(byNumber.value, isEmpty);

    controller.setTrackerArchiveByNumber('/p', true);
    expect(told, 1);
    expect(byNumber.value, {'/p'});
    controller.setTrackerArchiveByNumber('/p', true);
    expect(told, 1, reason: 'the same order again');

    byNumber.removeListener(hear);
    controller.setTrackerArchiveByNumber('/q', true);
    expect(told, 1);
    expect(byNumber.value, {'/p', '/q'}, reason: 'read now');
  });

  test('loads what the memory holds', () async {
    final stored = WindowLayout.initial
        .carriedToLeft(CompactBlockKind.devices)
        .encode();
    final window = await WindowController.load(ListMemory(stored));
    expect(window.layout.left, [CompactBlockKind.devices]);
  });

  test(
    'a memory that fails or holds nothing readable gives the first layout',
    () async {
      final failing = ListMemory()..refuses = true;
      expect(
        (await WindowController.load(failing)).layout.encode(),
        WindowLayout.initial.encode(),
      );
      expect(
        (await WindowController.load(ListMemory('{{'))).layout.encode(),
        WindowLayout.initial.encode(),
      );
    },
  );

  test('every change is told and written down', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    var told = 0;
    window.addListener(() => told += 1);

    window.carryBlockToTab(
      CompactBlockKind.devices,
      PanelTab.health,
      beside: CompactBlockKind.processes,
      before: true,
    );
    window.carryBlockToLeft(CompactBlockKind.processes);
    window.carryBlockToTab(CompactBlockKind.charts, PanelTab.tracker);
    window.toggleTab(PanelTab.health);
    window.showCentre(DashboardSection.settings);
    await pumpEventQueue();

    expect(told, 5);
    expect(memory.writes, hasLength(5));
    final last = WindowLayout.decode(memory.writes.last)!;
    expect(last.blocksOf(PanelTab.health), [
      CompactBlockKind.alerts,
      CompactBlockKind.devices,
    ]);
    expect(last.blocksOf(PanelTab.tracker), [
      CompactBlockKind.trackerReleases,
      CompactBlockKind.trackerWorking,
      CompactBlockKind.trackerBacklog,
      CompactBlockKind.trackerDeferred,
      CompactBlockKind.trackerArchive,
      CompactBlockKind.charts,
    ]);
    expect(last.left, [CompactBlockKind.processes]);
    expect(last.rightShut, isTrue);
    expect(last.centre, DashboardSection.settings);
  });

  test('the signs are stilled and started again, and written down', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    var told = 0;
    window.addListener(() => told += 1);

    window.toggleSignMotion();
    expect(window.layout.signsMove, isFalse);
    window.toggleSignMotion();
    await pumpEventQueue();

    expect(window.layout.signsMove, isTrue);
    expect(told, 2);
    expect(
      [for (final text in memory.writes) WindowLayout.decode(text)!.signsMove],
      [false, true],
    );
  });

  /// The settings file is owed each press, and only what was pressed (task
  /// 561).
  test('a press on a setting is owed to the settings file', () async {
    final memory = ListMemory();
    var now = DateTime.fromMillisecondsSinceEpoch(1000);
    final window = WindowController(memory: memory, clock: () => now);
    window
      ..setSignStyle(SignStyle.robots)
      ..toggleTab(PanelTab.health);
    expect(window.layout.settingsOwed, isEmpty);

    window.setSessionHeading(
      window.layout.sessionHeading.withItem(StatusBarItem.heat, false),
    );
    expect(window.layout.settingsOwed, {'status_bar.right': 1000});
    window
      ..setSignStyle(SignStyle.cups)
      ..setSignStyle(SignStyle.robots);
    expect(
      window.layout.settingsOwed['signs.style'],
      1001,
      reason: 'two presses of one moment are two',
    );
    expect(memory.writes, hasLength(4), reason: 'the press and its mark');
    expect(
      WindowLayout.decode(memory.stored)!.settingsOwed,
      window.layout.settingsOwed,
    );

    now = DateTime.fromMillisecondsSinceEpoch(5000);
    window
      ..setSendDelay(Duration.zero)
      ..takeSettings(
        (layout) => layout.withSignsMove(false),
        paid: {'signs.style': 1000, 'status_bar.right': 1000},
      );
    expect(window.layout.signsMove, isFalse);
    expect(window.layout.settingsOwed, {
      'signs.style': 1001,
      'conversation.send_delay': 5000,
    });
  });

  test('a colour of a block or a queue is owed too', () {
    final window = WindowController(memory: ListMemory())
      ..setBlockColour(CompactBlockKind.git, const DrawerColour.session())
      ..setQueueFolded(
        '/work/app',
        'main',
        panel: PanelTab.queues,
        folded: true,
      );
    expect(window.layout.settingsOwed.keys, ['panel.block_colours']);
    window.setQueueColour('/work/app', 'main', SectionHue.blue);
    expect(window.layout.settingsOwed.keys, [
      'panel.block_colours',
      'queues.colours',
    ]);
  });

  /// What is there may still be read by the next run, and the settings file
  /// must not take the first layout for the owner's choice.
  test('a memory that could not be read is not written over', () async {
    final memory = ListMemory('{"kept": true}')..refuses = true;
    final window = await WindowController.load(memory);
    expect(window.remembers, isFalse);
    memory.refuses = false;
    window.setSignStyle(SignStyle.cups);
    await pumpEventQueue();
    expect(window.layout.signStyle, SignStyle.cups);
    expect(memory.stored, '{"kept": true}');

    expect((await WindowController.load(ListMemory())).remembers, isTrue);
  });

  test('the sign style is changed and written down', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    var told = 0;
    window.addListener(() => told += 1);

    window.setSignStyle(SignStyle.cups);
    await pumpEventQueue();

    expect(window.layout.signStyle, SignStyle.cups);
    expect(told, 1);
    expect(
      [for (final text in memory.writes) WindowLayout.decode(text)!.signStyle],
      [SignStyle.cups],
    );
  });

  test('the console font is changed and written down', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);

    window.setConsoleFont('JetBrains Mono');
    await pumpEventQueue();

    expect(window.layout.consoleFont, 'JetBrains Mono');
    expect(
      [
        for (final text in memory.writes)
          WindowLayout.decode(text)!.consoleFont,
      ],
      ['JetBrains Mono'],
    );
  });

  test('the console weight is changed and written down', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);

    window.setConsoleWeight(300);
    await pumpEventQueue();

    expect(window.layout.consoleWeight, 300);
    expect(
      [
        for (final text in memory.writes)
          WindowLayout.decode(text)!.consoleWeight,
      ],
      [300],
    );
  });

  test('the bold weight is changed and written down', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);

    window.setConsoleBold(800);
    await pumpEventQueue();

    expect(window.layout.consoleBold, 800);
    expect(
      [
        for (final text in memory.writes)
          WindowLayout.decode(text)!.consoleBold,
      ],
      [800],
    );
  });

  /// Review fix: a block moved onto a folded side vanished with no sign of
  /// where it went. The ⋯ sends a block into a tab through here, and opens
  /// the folded panel on it.
  test('a block sent into a tab of a folded panel unfolds it', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    window.toggleTab(PanelTab.health);

    window.carryBlockToLeft(CompactBlockKind.devices);
    window.sendBlockToTab(CompactBlockKind.devices, PanelTab.health);
    await pumpEventQueue();

    expect(
      window.layout.blocksOf(PanelTab.health).last,
      CompactBlockKind.devices,
    );
    expect(window.layout.rightShut, isFalse);
    final written = WindowLayout.decode(memory.writes.last)!;
    expect(written.blocksOf(PanelTab.health).last, CompactBlockKind.devices);
    expect(written.rightShut, isFalse);
  });

  test('a change to the same layout says nothing', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    var told = 0;
    window.addListener(() => told += 1);

    window.carryBlockToTab(CompactBlockKind.devices, PanelTab.health);
    window.showCentre(DashboardSection.overview);
    await pumpEventQueue();

    expect(told, 0);
    expect(memory.writes, isEmpty);
  });

  test('a drag is drawn at once and written once it ends', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    var told = 0;
    window.addListener(() => told += 1);

    window.resize(WindowSide.left, 320, windowWidth: 2000);
    window.resize(WindowSide.left, 340, windowWidth: 2000);
    await pumpEventQueue();
    expect(told, 2);
    expect(memory.writes, isEmpty);

    window.resizeEnded();
    await pumpEventQueue();
    expect(WindowLayout.decode(memory.writes.single)!.leftWidth, 340);
  });

  test(
    'the seed comes once and only before the owner arranged anything',
    () async {
      final memory = ListMemory();
      final window = WindowController(memory: memory);

      window.seedFrom(
        panelSaid([const CompactBlockChoice(id: 'processes', shown: false)]),
      );
      window.seedFrom(
        panelSaid([const CompactBlockChoice(id: 'devices', shown: false)]),
      );
      await pumpEventQueue();

      // Hidden then, last in its tab now.
      expect(window.layout.blocksOf(PanelTab.health), [
        CompactBlockKind.charts,
        CompactBlockKind.alerts,
        CompactBlockKind.devices,
        CompactBlockKind.processes,
      ]);
      expect(memory.writes, hasLength(1));
    },
  );

  test('the seed does not undo what the owner did first', () async {
    final window = WindowController(memory: ListMemory());
    window.carryBlockToLeft(CompactBlockKind.processes);

    window.seedFrom(
      panelSaid([const CompactBlockChoice(id: 'processes', shown: false)]),
    );

    expect(window.layout.left, [CompactBlockKind.processes]);
    expect(window.layout.tabOf(CompactBlockKind.processes), isNull);
  });

  test('a resize before the first snapshot does not cost the seed', () async {
    final window = WindowController(memory: ListMemory());
    window.resize(WindowSide.left, 400, windowWidth: 2000);
    window.resizeEnded();

    window.seedFrom(
      panelSaid([const CompactBlockChoice(id: 'processes', shown: false)]),
    );

    expect(
      window.layout.blocksOf(PanelTab.health).last,
      CompactBlockKind.processes,
    );
    expect(window.layout.leftWidth, 400);
  });

  test('the console in the centre is written down, and a page takes its '
      'place', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);

    window.showCentre(DashboardSection.overview, job: '975e0f1b');
    window.showCentre(DashboardSection.overview, job: '975e0f1b');
    window.showCentre(DashboardSection.alerts);
    await pumpEventQueue();

    expect(memory.writes, hasLength(2));
    expect(WindowLayout.decode(memory.writes.first)!.centreJob, '975e0f1b');
    expect(WindowLayout.decode(memory.writes.last)!.centreJob, isNull);
    expect(window.layout.centre, DashboardSection.alerts);
  });

  test('the place of the centre is drawn at once and never written', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    addTearDown(window.dispose);
    var told = 0;
    window.addListener(() => told += 1);

    window.showPlace('/p');
    window.showPlace('/p');
    await pumpEventQueue();

    expect(window.layout.place, '/p');
    expect(told, 1);
    expect(memory.writes, isEmpty);
  });

  test('a tab pressed is remembered at the place and written down', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    addTearDown(window.dispose);

    window.showPlace('/p');
    window.toggleTab(PanelTab.source);
    window.toggleTab(PanelTab.source);
    await pumpEventQueue();

    expect(window.layout.memoryHere, (tab: PanelTab.source, folded: true));
    expect(memory.writes, hasLength(2));
    expect(WindowLayout.decode(memory.writes.last)!.tabMemory, {
      '/p': (tab: PanelTab.source, folded: true),
    });

    window.showPlace(noProjectPlace);
    expect(window.layout.memoryHere, (tab: PanelTab.health, folded: false));
  });

  test('a tab opened opens the panel and never folds it', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    addTearDown(window.dispose);
    window.toggleTab(PanelTab.health);

    window.openTab(PanelTab.tracker);
    window.openTab(PanelTab.tracker);
    await pumpEventQueue();

    expect(window.layout.memoryHere, (tab: PanelTab.tracker, folded: false));
    expect(memory.writes, hasLength(2), reason: 'the second changed nothing');
  });

  test('a write the memory refuses does not escape the press', () async {
    final memory = ListMemory()..refuses = true;
    final window = WindowController(memory: memory);

    window.carryBlockToTab(
      CompactBlockKind.processes,
      PanelTab.health,
      beside: CompactBlockKind.charts,
      before: true,
    );
    await pumpEventQueue();

    expect(
      window.layout.blocksOf(PanelTab.health)[1],
      CompactBlockKind.processes,
    );
  });

  test('file tabs are told and written down', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    addTearDown(window.dispose);
    const key = 'job:0123abcd';
    window.openFileTab(key, '/p/a.md');
    window.openFileTab(key, '/p/b.md');
    window.moveFileTab(key, '/p/b.md', 0);
    await pumpEventQueue();
    expect(WindowLayout.decode(memory.writes.last)!.fileTabs[key]!.files, [
      '/p/b.md',
      '/p/a.md',
    ]);
    window.showFileTab(key, null);
    window.closeFileTab(key, '/p/a.md');
    window.keepFileTabs((_) => true);
    await pumpEventQueue();
    expect(memory.writes, hasLength(5));
    final last = WindowLayout.decode(memory.writes.last)!;
    expect(last.fileTabs[key], const FileTabs(files: ['/p/b.md']));
    window.keepFileTabs((_) => false);
    await pumpEventQueue();
    expect(WindowLayout.decode(memory.writes.last)!.fileTabs, isEmpty);
  });

  test("a row's History is written down and goes with it", () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    addTearDown(window.dispose);
    const key = 'job:0123abcd';
    window.setHistoryDrawerOf(key, const HistoryDrawerPlace(full: true));
    await pumpEventQueue();
    expect(
      WindowLayout.decode(memory.writes.last)!.sessionPanes[key],
      const SessionPanes(historyFull: true),
    );
    window.keepFileTabs((_) => true);
    window.keepFileTabs((_) => false);
    await pumpEventQueue();
    expect(WindowLayout.decode(memory.writes.last)!.sessionPanes, isEmpty);
  });

  // Codex review of task 283, finding 1: the window took a place told
  // again only when its writing changed, and the one chosen was not
  // written.
  test("a row's offer chosen, gone for a moment, goes when the owner "
      'chooses the one standing in', () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    addTearDown(window.dispose);
    const key = 'job:0123abcd';
    const shown = (project: '/p', item: TrackerNumber(237), offer: 1);
    const chosen = (project: '/p', item: TrackerNumber(213), offer: 0);
    window.setOffersOf(
      key,
      const OffersPlace(
        open: true,
        shown: shown,
        chosen: chosen,
        chosenStage: 'design',
      ),
    );
    expect(window.layout.offersOf(key).chosen, chosen);
    window.setOffersOf(key, const OffersPlace(open: true, shown: shown));
    expect(
      window.layout.offersOf(key),
      const OffersPlace(open: true, shown: shown),
    );
    await pumpEventQueue();
    expect(
      WindowLayout.decode(memory.writes.last)!.offersOf(key),
      const OffersPlace(open: true, shown: shown),
    );
  });

  test("a row's view of the tasks it holds is written down", () async {
    final memory = ListMemory();
    final window = WindowController(memory: memory);
    addTearDown(window.dispose);
    const key = 'job:0123abcd';
    window.setHeldViewOf(key, HeldView.full);
    expect(window.layout.heldViewOf(key), HeldView.full);
    await pumpEventQueue();
    expect(
      WindowLayout.decode(memory.writes.last)!.heldViewOf(key),
      HeldView.full,
    );
  });
}
