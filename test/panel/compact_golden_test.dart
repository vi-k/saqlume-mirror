@Tags(['macos'])
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/panel/card_beside.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/shared/charts/metric_chart.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/golden_clock.dart';
import '../support/panel_app.dart';
import '../support/snapshot_fixtures.dart';

/// The compact panel read in Russian, which is where it is most likely to break:
/// the words are longer than the English ones and the column is 280 points wide.
///
/// The clock and every timestamp are fixed, so the image says something about the
/// layout and nothing about the day it was taken.
void main() {
  goldensNeedUTC();
  // The icicles' sizes are thrown at each frost: the pictures throw them from
  // one seed.
  setUp(() => Icicles.dice = () => math.Random(7));
  tearDown(() => Icicles.dice = math.Random.new);

  /// What the picture is cut to. Named once, because the case that checks a row
  /// fell inside the picture has to mean the same rectangle.
  const frame = Size(280, 880);

  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    helper.reply(
      'query_host_series',
      hostSeriesJson(
        bucketSeconds: 60,
        buckets: [
          for (var index = 60; index > 0; index -= 1)
            hostSeriesBucketJson(
              start: DateTime.parse(fixedCapturedAt)
                  .subtract(Duration(minutes: index))
                  .toIso8601String(),
              cpuPercentAverage: 18 + (index % 12) * 3.5,
              cpuPercentPeak: 30 + (index % 12) * 4.0,
            ),
        ],
      ),
    );
  });

  testWidgets('the whole panel, read in Russian', (tester) async {
    tester.view.physicalSize = frame;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      chartSpan: const Duration(hours: 1),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(PanelApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        settings: settingsJson(language: 'ru', theme: 'light'),
        agents: [
          agentSessionJson(
            name: 'saqlume',
            state: 'waitingInput',
            tty: 'ttys001',
          ),
          agentSessionJson(
            id: 'session-2',
            vendor: 'claude',
            name: 'denary',
            state: 'working',
            tty: 'ttys002',
          ),
        ],
        incidents: [
          incidentJson(ruleId: 'memory_pressure'),
          incidentJson(
            id: 'incident-2',
            ruleId: 'stuck_process',
            severity: 'critical',
          ),
        ],
        topConsumers: [
          topConsumerJson(
            programName: 'WindowServer',
            cpuCores: 0.45,
            origin: 'system',
          ),
          topConsumerJson(programName: 'dart', cpuCores: 0.34),
        ],
      ),
    );
    await tester.pumpAndSettle();

    // A golden proves what is inside the frame and says nothing about what fell
    // out of it. The last row of the last block has to be in the picture, or the
    // picture guards less than it looks like it does.
    expect(
      tester.getRect(find.text('dart')).bottom,
      lessThanOrEqualTo(frame.height),
      reason: 'the picture ends above this, so the golden does not guard it',
    );
    // The chart is drawn by a library that fills the box it is given; a box wider
    // than the block's padding would put it under the window's edge.
    expect(
      tester.getRect(find.byType(MetricChart).first).right,
      lessThanOrEqualTo(frame.width - 8),
      reason: 'the chart runs past the padding the blocks are laid out with',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../goldens/compact-russian.png'),
    );
  });

  /// The same panel as the owner arranged it: two blocks moved and one turned
  /// off. The order is guarded by cases of its own; what this picture guards is
  /// that the blocks still lay out when they are not in the order they were
  /// written in — the chart in particular, which is the only block whose height
  /// is not decided by its rows.
  testWidgets('the panel the owner arranged', (tester) async {
    tester.view.physicalSize = frame;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      chartSpan: const Duration(hours: 1),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(PanelApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        settings: settingsJson(
          language: 'ru',
          theme: 'light',
          compactBlocks: [
            compactBlockJson('agents'),
            compactBlockJson('processes'),
            compactBlockJson('alerts', shown: false),
            compactBlockJson('charts1'),
          ],
        ),
        agents: [
          agentSessionJson(
            name: 'saqlume',
            state: 'waitingInput',
            tty: 'ttys001',
          ),
          agentSessionJson(
            id: 'session-2',
            vendor: 'claude',
            name: 'denary',
            state: 'working',
            tty: 'ttys002',
          ),
        ],
        incidents: [incidentJson(ruleId: 'memory_pressure')],
        topConsumers: [topConsumerJson(programName: 'dart', cpuCores: 0.34)],
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../goldens/compact-arranged.png'),
    );
  });

  /// One agent stopped and waits for the owner, unseen; one he stopped watching.
  /// What this picture guards is the row of the first — the filled mark, the
  /// duration at the right edge in Russian — and the second last of all, with
  /// the bell he pressed and the count of such rows in the block's heading.
  testWidgets('a session waiting for the owner and one he stopped watching', (
    tester,
  ) async {
    tester.view.physicalSize = frame;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      chartSpan: const Duration(hours: 1),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(PanelApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        settings: settingsJson(
          language: 'ru',
          theme: 'light',
          mutedSessions: ['session-3'],
        ),
        agents: [
          agentSessionJson(
            id: 'session-1',
            vendor: 'claude',
            name: 'kj',
            state: 'waitingInput',
            stateSource: 'hook',
            tty: 'ttys001',
            waitingSince: '2026-08-24T08:48:00.000Z',
            attention: 'unseen',
          ),
          agentSessionJson(
            id: 'session-2',
            vendor: 'claude',
            name: 'denary',
            state: 'working',
            stateSource: 'hook',
            tty: 'ttys002',
            workingSince: '2026-08-24T07:40:00.000Z',
          ),
          agentSessionJson(
            id: 'session-3',
            vendor: 'claude',
            name: 'observer',
            state: 'working',
            stateSource: 'hook',
            tty: 'ttys003',
          ),
        ],
        topConsumers: [topConsumerJson(programName: 'dart', cpuCores: 0.34)],
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../goldens/compact-waiting.png'),
    );
  });

  /// The sections of the agents block on the dark ground the owner keeps the
  /// panel on: a folder at the top with a folder inside it, one more beside
  /// it, the block's own folder beside both over the row working in it, one
  /// he stopped watching last in its section, his own terminal's row on its
  /// ground inside a section, a conversation with no console, and what a
  /// program started at the bottom, and `claude agents` in the folder inside.
  /// Three rows are in terminals not the app's and stand hatched: codex,
  /// `claude agents`, and his own terminal's row, hatched over its ground.
  /// What this picture guards is the steps of ground, the hatching, and that
  /// every row stands where the tree puts it.
  testWidgets('the agents block in sections', (tester) async {
    tester.view.physicalSize = frame;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      chartSpan: const Duration(hours: 1),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);

    Map<String, Object?> at(
      String id,
      String folder,
      String name, {
      String state = 'working',
      String? tty,
      bool console = true,
      bool own = true,
    }) => agentSessionJson(
      id: id,
      vendor: 'claude',
      name: name,
      cwd: folder,
      cwdBasename: folder.split('/').last,
      state: state,
      stateSource: 'hook',
      tty: tty ?? (console ? 'ttys1-$id' : null),
      own: own,
    );

    await tester.pumpWidget(PanelApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        settings: settingsJson(
          language: 'ru',
          theme: 'dark',
          mutedSessions: ['m'],
        ),
        ownerTerminal: 'ttys000',
        agents: [
          at('c', '~/development', 'codex', own: false),
          at(
            's',
            '~/development/my/saqlume',
            'saqlume',
            tty: 'ttys000',
            own: false,
          ),
          at('e', '~/development/my/enarche', 'enarche', console: false),
          at('k1', '~/development/my/kokjai', 'kj'),
          at('k2', '~/development/my/kokjai', 'kj-2'),
          at('m', '~/development/my/dartboard', 'dartboard'),
          at('t1', '~/development/tez/tez-taxi-monorepo', 'QR'),
          at('t2', '~/development/tez/tez-taxi-monorepo', 'hotfix', own: false),
          agentSessionJson(
            id: 'p',
            vendor: 'claude',
            name: 'observer-sessions-e2',
            state: 'working',
            startedBy: 'program',
            own: false,
          ),
        ],
        viewers: [
          viewerSessionJson(tty: 'ttys2-v', cwd: '~/development/my/kokjai'),
        ],
      ),
    );
    // Codex, the session in the owner's terminal and `hotfix` are not
    // Saqlume's: hatched, and `hotfix` under `QR` though its name comes first.
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../goldens/compact-sections.png'),
    );
  });

  /// A section of the owner's in a folder he has one session in, and the
  /// menu its row's button opens, on the dark ground. What this picture
  /// guards is that one session is enough for the folder's heading once a
  /// section of his holds it, and the menu over the window: his sections of
  /// the folder, the empty one too, the mark on the one the session is in,
  /// and the two ways out. The button is the card's, so the side stands
  /// beside a centre wide enough for the card, and the card stays open under
  /// the menu.
  testWidgets('a section of the owner\'s and the menu that moves a session', (
    tester,
  ) async {
    // The side, the divider, the card and its margin.
    tester.view.physicalSize = const Size(
      WindowLayout.defaultLeftWidth +
          WindowLayout.dividerWidth +
          cardWidth +
          40,
      880,
    );
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      chartSpan: const Duration(hours: 1),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);

    Map<String, Object?> at(String id, String folder, String name) =>
        agentSessionJson(
          id: id,
          vendor: 'claude',
          name: name,
          cwd: folder,
          cwdBasename: folder.split('/').last,
          state: 'working',
          stateSource: 'hook',
          tty: 'ttys1-$id',
        );
    const tez = '~/development/tez/tez-taxi-monorepo';

    await tester.pumpWidget(PanelApp(controller: controller, withCentre: true));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        settings: settingsJson(
          language: 'ru',
          theme: 'dark',
          agentSections: [
            agentSectionJson('s1', folder: tez, name: 'срочные баги'),
            agentSectionJson('s2', folder: tez, name: 'регресс'),
          ],
          sessionSections: {'t': 's1'},
        ),
        agents: [
          at('s', '~/development/my/saqlume', 'saqlume'),
          at('e', '~/development/my/enarche', 'enarche'),
          at('t', tez, 'hotfix'),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(
        find.descendant(
          of: find.byType(CompactBlock),
          matching: find.text('hotfix'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('row-move-t'));
    await mouse.moveTo(tester.getCenter(button));
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('section-menu')), findsOneWidget);

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../goldens/compact-owner-sections.png'),
    );
  });
}
