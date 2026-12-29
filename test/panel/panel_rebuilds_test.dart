import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';
import 'package:saqlume/panel/blocks/chart_block.dart';
import 'package:saqlume/panel/blocks/consumers_block.dart';
import 'package:saqlume/panel/blocks/devices_block.dart';
import 'package:saqlume/panel/blocks/incidents_block.dart';
import 'package:saqlume/panel/compact_panel.dart';
import 'package:saqlume/panel/hover_card.dart';
import 'package:saqlume/panel/panel_host.dart';

import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/rebuilds.dart';
import '../support/snapshot_fixtures.dart';

/// What the panel builds again when the controller notifies. The controller
/// notifies on every word of the helper; a block is to be built again only
/// when what it shows has changed.
///
/// The panel here is built once, as the window builds it: its blocks are
/// the window's layout, not the snapshot's, so nothing above the panel is
/// rebuilt by a snapshot.
void main() {
  late FakeHelper helper;
  late Rebuilds builds;

  setUp(() {
    helper = FakeHelper();
    builds = Rebuilds.watch();
  });

  const blocks = [
    CompactBlockKind.charts,
    CompactBlockKind.agents,
    CompactBlockKind.alerts,
    CompactBlockKind.processes,
    CompactBlockKind.devices,
  ];

  // The clock goes on, as in life: a snapshot is heard later than the one
  // before it, whatever it says. It stood still here once, and the panel was
  // built whole for a month at every snapshot with this file green (#615).
  var heard = 0;

  Future<AppController> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(280, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = HelperClient(
      transport: helper,
      delay: helper.waitBeforeReconnect,
    );
    final controller = AppController(
      client: client,
      clock: () =>
          DateTime.parse(fixedCapturedAt).add(Duration(milliseconds: heard++)),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);
    final consoles = ConsoleConductor(runtime: FakeConsoleWorld().runtime());
    addTearDown(consoles.dispose);
    unawaited(controller.start());
    await tester.pumpWidget(
      LocalizedApp(
        controller: controller,
        home: CompactPanel(
          controller: controller,
          host: WindowPanelHost(controller, consoles),
          blocks: blocks,
          chartRows: arrangedChartRows(const []),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Map<String, Object?> snapshot({
    String capturedAt = fixedCapturedAt,
    String state = 'working',
    double cpuCores = 1.05,
    int memoryBytes = 912 * 1024 * 1024,
    int processCount = 7,
  }) => snapshotJson(
    capturedAt: capturedAt,
    agents: [
      agentSessionJson(
        state: state,
        cpuCores: cpuCores,
        memoryBytes: memoryBytes,
        processCount: processCount,
      ),
    ],
    incidents: [incidentJson()],
    topConsumers: [topConsumerJson()],
  );

  /// How many times each block was built again by [publish].
  Future<Map<Type, int>> buildsOf(
    WidgetTester tester,
    Map<String, Object?> published,
  ) async {
    builds.clear();
    helper.publish(published);
    // The first lets the snapshot in, the second draws the frame it asked
    // for.
    await tester.pump();
    await tester.pump();
    return {
      for (final type in const [
        AgentsBlock,
        IncidentsBlock,
        ConsumersBlock,
        DevicesBlock,
        ProcessorBlock,
      ])
        type: builds[type],
    };
  }

  testWidgets('a snapshot that says what the last one said builds no block '
      'again', (tester) async {
    await open(tester);
    helper.publish(snapshot());
    await tester.pumpAndSettle();
    for (final type in const [
      AgentsBlock,
      IncidentsBlock,
      ConsumersBlock,
      DevicesBlock,
      ProcessorBlock,
    ]) {
      expect(find.byType(type), findsOneWidget, reason: '$type is shown');
    }

    expect(await buildsOf(tester, snapshot()), {
      AgentsBlock: 0,
      IncidentsBlock: 0,
      ConsumersBlock: 0,
      DevicesBlock: 0,
      ProcessorBlock: 0,
    });
  });

  /// Every widget under the panel, not the blocks named above: what is new
  /// in the panel is watched here without a word.
  testWidgets('a snapshot that says what the last one said builds nothing '
      'at all', (tester) async {
    await open(tester);
    helper.publish(snapshot());
    await tester.pumpAndSettle();

    await buildsOf(tester, snapshot());
    expect(builds.byType, isEmpty);
  });

  testWidgets('a session that changed its state builds the agents again and '
      'nothing else', (tester) async {
    await open(tester);
    helper.publish(snapshot());
    await tester.pumpAndSettle();

    expect(await buildsOf(tester, snapshot(state: 'waiting')), {
      AgentsBlock: 1,
      IncidentsBlock: 0,
      ConsumersBlock: 0,
      DevicesBlock: 0,
      ProcessorBlock: 0,
    });
  });

  /// A session's share of a core and its memory change with nearly every
  /// snapshot, and its row shows only the share: that is the row's to say,
  /// in a cell of its own, and the block is not built again for it.
  testWidgets('a session that only took another share of a core builds the '
      'agents again not at all, and its row says the new share', (
    tester,
  ) async {
    await open(tester);
    helper.publish(snapshot());
    await tester.pumpAndSettle();
    expect(find.text('105%'), findsOneWidget);

    expect(
      await buildsOf(
        tester,
        snapshot(cpuCores: 0.42, memoryBytes: 1024 * 1024 * 1024),
      ),
      {
        AgentsBlock: 0,
        IncidentsBlock: 0,
        ConsumersBlock: 0,
        DevicesBlock: 0,
        ProcessorBlock: 0,
      },
    );
    expect(find.text('105%'), findsNothing);
    expect(find.text('42%'), findsOneWidget);

    // The row says its share of a core alone: how many processes it holds
    // came off it on 2026-12-13 (task 281).
    await buildsOf(tester, snapshot(cpuCores: 0.42, processCount: 9));
    expect(find.text('9'), findsNothing);
  });

  testWidgets('a new reading of the machine builds the charts again and not '
      'the agents', (tester) async {
    await open(tester);
    helper.publish(snapshot());
    await tester.pumpAndSettle();

    final next = await buildsOf(
      tester,
      snapshot(capturedAt: '2026-08-24T09:00:05.000Z'),
    );
    expect(next[ProcessorBlock], greaterThan(0));
    expect(next[AgentsBlock], 0);
    expect(next[DevicesBlock], 0);
  });

  /// Rests the pointer on [target] until the card of its row opens.
  Future<void> rest(WidgetTester tester, Finder target) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(target));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  /// An open card selects what it says, as the blocks do: a snapshot that
  /// says nothing new of it does not build it again.
  testWidgets('an open card of an incident is built again by no snapshot', (
    tester,
  ) async {
    await open(tester);
    helper.publish(snapshot());
    await tester.pumpAndSettle();
    await rest(tester, find.byKey(const ValueKey('incident-row-incident-1')));
    expect(find.byType(IncidentHoverCard), findsOneWidget);

    await buildsOf(tester, snapshot(state: 'waiting'));
    await buildsOf(tester, snapshot(cpuCores: 0.42));
    expect(builds[IncidentHoverCard], 0);
    expect(find.byType(IncidentHoverCard), findsOneWidget);
  });

  testWidgets('an open card of a session is built again for what it says of '
      'it, and by nothing else', (tester) async {
    await open(tester);
    helper.publish(snapshot());
    await tester.pumpAndSettle();
    await rest(tester, find.byKey(const Key('row-load-session-1')));
    expect(find.byType(AgentHoverCard), findsOneWidget);

    await buildsOf(tester, snapshot());
    expect(builds[AgentHoverCard], 0);

    await buildsOf(tester, snapshot(cpuCores: 0.42));
    expect(builds[AgentHoverCard], greaterThan(0));
    expect(
      find.descendant(
        of: find.byType(AgentHoverCard),
        matching: find.textContaining('42%'),
      ),
      findsWidgets,
    );
  });
}
