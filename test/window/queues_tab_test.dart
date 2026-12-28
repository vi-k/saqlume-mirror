import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/panel/hover_card.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_rail.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// The Queues tab of the right panel (task 547): the machine's queues stand
/// under the project's, so the block of the project's says whose they are.
void main() {
  const project = '/Users/owner/dev/app';
  const job = '975e0f1b';

  Future<WindowCase> open(
    WidgetTester tester, {
    List<Object?> leases = const [],
  }) async {
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    final opened = await openWindow(
      tester,
      FakeHelper(),
      size: const Size(1700, 900),
      layout: WindowLayout.initial.showing(DashboardSection.overview, job: job),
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
        'queues': <Object?>[queueJson(project: project)],
        'device_leases': leases,
      },
      world: FakeConsoleWorld()..leavesOnWrite = {'\x1a'},
    );
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    await hostSays(tester, 'toggleTab', {'tab': 'queues'});
    await tester.pumpAndSettle();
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
