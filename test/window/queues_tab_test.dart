import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/hover_card.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_rail.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/where_it_stands.dart';
import '../support/window_app.dart';

/// The Queues tab of the right panel (task 547): the machine's queues stand
/// over the project's (task 598), whose heading says whose they are.
void main() {
  const project = '/Users/owner/dev/app';
  const job = '975e0f1b';

  Future<WindowCase> open(
    WidgetTester tester, {
    List<Object?> leases = const [],
    List<String> queues = const ['landing'],
    WindowLayout? layout,
  }) async {
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    final opened = await openWindow(
      tester,
      FakeHelper(),
      size: const Size(1700, 900),
      layout: (layout ?? WindowLayout.initial).showing(
        DashboardSection.overview,
        job: job,
      ),
      snapshot: {
        ...snapshotJson(
          agents: [
            agentSessionJson(
              name: 'a',
              vendor: 'claude',
              jobId: job,
              cwd: project,
              project: project,
            ),
          ],
        ),
        'queues': <Object?>[
          for (final name in queues) queueJson(project: project, name: name),
        ],
        'device_leases': leases,
      },
      world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
    );
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    if (tester.widget<TabRail>(find.byType(TabRail)).open != PanelTab.queues) {
      await hostSays(tester, 'toggleTab', {'tab': 'queues'});
      await tester.pumpAndSettle();
    }
    expect(tester.widget<TabRail>(find.byType(TabRail)).open, PanelTab.queues);
    return opened;
  }

  testWidgets('the block of the queues names the project of the '
      'console on its own tab', (tester) async {
    final opened = await open(tester);
    expect(find.text('Queues · app'), findsOneWidget);
    expect(find.text('landing'), findsOneWidget);
    await opened.consoles.conductor.releaseAll();
  });

  Finder heading(String name) =>
      find.byKey(ValueKey('section-heading-queue:$project\u0000$name'));
  Finder block(CompactBlockKind kind) => find.byKey(ValueKey(kind));
  double top(WidgetTester tester, Finder of) => tester.getTopLeft(of).dy;
  const purpose = 'Вливание в main, по одному';

  /// Rests the pointer on the heading of the runs, which shows its buttons.
  Future<void> onRuns(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('block-carry-loadDesk'))),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('they stand under the machine\'s, with no fold, colour or carry '
      'of the whole', (tester) async {
    final opened = await open(tester);
    expect(
      top(tester, block(CompactBlockKind.loadDesk)),
      lessThan(top(tester, find.text('Queues · app'))),
    );
    expect(find.byKey(const ValueKey('block-carry-loadDesk')), findsOneWidget);
    expect(find.byKey(const ValueKey('block-carry-queues')), findsNothing);
    expect(
      find.descendant(
        of: block(CompactBlockKind.queues),
        matching: find.byKey(const ValueKey('block-heading')),
      ),
      findsNothing,
    );
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('a block carried onto them goes over them or under, by the half '
      'it is over', (tester) async {
    final opened = await open(
      tester,
      layout: WindowLayout.initial.carriedToTab(
        CompactBlockKind.processes,
        PanelTab.queues,
        beside: CompactBlockKind.queues,
        before: true,
      ),
    );
    final mouse = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('block-carry-loadDesk'))),
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveBy(const Offset(0, 20));
    await tester.pump();
    final copy = find.byKey(const ValueKey('block-copy-queues'));
    await mouse.moveTo(tester.getCenter(find.text('Queues · app')));
    await tester.pump();
    expect(top(tester, copy), lessThan(top(tester, find.text('Queues · app'))));
    await mouse.moveTo(
      tester.getBottomLeft(block(CompactBlockKind.queues)) +
          const Offset(40, -4),
    );
    await tester.pump();
    expect(top(tester, copy), greaterThan(top(tester, heading('landing'))));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(opened.window.layout.blocksOf(PanelTab.queues), [
      CompactBlockKind.machineLoad,
      CompactBlockKind.deviceQueues,
      CompactBlockKind.outsideQueues,
      CompactBlockKind.processes,
      CompactBlockKind.queues,
      CompactBlockKind.loadDesk,
    ]);
    expect(
      top(tester, find.byKey(const ValueKey('block-carry-loadDesk'))),
      greaterThan(top(tester, heading('landing'))),
    );
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('the runs take the whole height from them alone, and a press on '
      'one gives it back', (tester) async {
    final opened = await open(tester, queues: ['a', 'b']);
    opened.window.setQueueFolded(
      project,
      'b',
      panel: PanelTab.queues,
      folded: true,
    );
    await tester.pumpAndSettle();
    expect(find.text(purpose), findsOneWidget);
    await onRuns(tester);
    expect(find.byKey(const ValueKey('block-tall')), findsOneWidget);

    opened.window.setTall(PanelTab.queues, CompactBlockKind.loadDesk);
    await tester.pumpAndSettle();
    expect(find.text(purpose), findsNothing);
    expect(heading('a'), findsOneWidget);
    expect(heading('b'), findsOneWidget);
    expect(opened.window.layout.keptQueues.at(project).folded, {'b'});

    await tester.tap(heading('b'));
    await tester.pumpAndSettle();
    expect(opened.window.layout.tallOn(PanelTab.queues), isNull);
    expect(find.text(purpose), findsNWidgets(2));
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('guests from the Tracker, they fold as they stand there', (
    tester,
  ) async {
    const queues = CompactBlockKind.queues;
    final opened = await open(
      tester,
      layout: WindowLayout.initial
          .withBlockOn(PanelTab.tracker, queues)
          .withBlockOff(PanelTab.queues, queues),
    );
    expect(opened.window.layout.takesBlocks(PanelTab.tracker), isFalse);
    expect(find.text(purpose), findsOneWidget);
    await tester.tap(heading('landing'));
    await tester.pumpAndSettle();
    expect(find.text(purpose), findsNothing);
    expect(
      opened.window.layout.keptQueues.at(project).foldedOn(PanelTab.tracker),
      {'landing'},
    );
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('with no queue the runs have no height to take', (tester) async {
    final opened = await open(
      tester,
      queues: const [],
      layout: WindowLayout.initial.carriedToTab(
        CompactBlockKind.machineLoad,
        PanelTab.health,
      ),
    );
    expect(find.text('Queues · app'), findsOneWidget);
    await onRuns(tester);
    expect(find.byKey(const ValueKey('block-tall')), findsNothing);
    await opened.consoles.conductor.releaseAll();
  });

  testWidgets('their order, colours and folds outlive the window', (
    tester,
  ) async {
    final opened = await open(
      tester,
      queues: ['a', 'b', 'c'],
      layout: WindowLayout.decode(
        WindowLayout.initial
            .withQueueOrder(project, ['b', 'a'])
            .withQueueFolded(project, 'b', panel: PanelTab.queues, folded: true)
            .encode(),
      ),
    );
    expect(top(tester, heading('b')), lessThan(top(tester, heading('a'))));
    expect(top(tester, heading('a')), lessThan(top(tester, heading('c'))));
    expect(find.text(purpose), findsNWidgets(2));
    // The one new to the order is in it now.
    expect(opened.window.layout.keptQueues.at(project).order, ['b', 'a', 'c']);
    await opened.consoles.conductor.releaseAll();
  });

  /// The card stands over the centre, and the pointer on it leaves no row as a
  /// key opens another tab: kept, it would press on a lease nobody updates.
  testWidgets('the card of a device goes with the tab, the pointer on it', (
    tester,
  ) async {
    final opened = await open(
      tester,
      leases: [
        {
          'device': 'A-1',
          'title': 'Bench',
          'platform': 'ios',
          'holder': {
            'kind': 'session',
            'vendor': 'claude',
            'name': 'b',
            'live': true,
          },
          'until': '2026-08-24T12:00:00Z',
          'apps': <Object?>[],
          'waiting': <Object?>[],
        },
      ],
    );
    final card = find.byType(DeviceQueueHoverCard);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('device-queue:A-1/holder'))),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    await mouse.moveTo(tester.getCenter(card));
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);

    await hostSays(tester, 'toggleTab', {'tab': 'explorer'});
    await tester.pumpAndSettle();
    expect(
      tester.widget<TabRail>(find.byType(TabRail)).open,
      PanelTab.explorer,
    );
    expect(card, findsNothing);
    await opened.consoles.conductor.releaseAll();
  });
}
