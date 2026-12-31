import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/job_login.dart';
import 'package:saqlume/console/job_removal.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launching_row.dart';
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/card_beside.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/compact_panel.dart';
import 'package:saqlume/panel/hover_card.dart';
import 'package:saqlume/panel/panel_host.dart';
import 'package:saqlume/tracker/tracker_holding.dart';
import 'package:saqlume/window/code_editors.dart';
import 'package:saqlume/window/session_decisions.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/panel_app.dart';
import '../support/snapshot_fixtures.dart';

/// The card of a row stands beside the side, over the centre, and the pointer
/// can walk to it: `docs/records/2026-10-19-a-card-beside-the-row-design.md`,
/// §1 and §2.
void main() {
  late FakeHelper helper;

  setUp(() => helper = FakeHelper());

  /// Three sessions, one under another, in the order of their names.
  Map<String, Object?> three({
    Map<String, Object?>? settings,
    String? charlieModel,
    String? ownerTerminal,
  }) => snapshotJson(
    agents: [
      for (final (index, name) in ['alpha', 'bravo', 'charlie'].indexed)
        agentSessionJson(
          id: '$name-id',
          name: name,
          vendor: 'claude',
          tty: 'ttys00$index',
          model: name == 'charlie' ? charlieModel : null,
        ),
    ],
    settings: settings,
    ownerTerminal: ownerTerminal,
  );

  Future<AppController> open(
    WidgetTester tester, {
    PanelHost? host,
    Size window = const Size(1200, 800),
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      PanelApp(controller: controller, host: host, withCentre: true),
    );
    await tester.pumpAndSettle();
    helper.publish(three());
    await tester.pumpAndSettle();
    return controller;
  }

  Future<TestGesture> mouse(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    return mouse;
  }

  /// Rests the pointer at [at] until the card of the row there opens.
  Future<void> restAt(WidgetTester tester, TestGesture mouse, Offset at) async {
    await mouse.moveTo(at);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  final card = find.byType(AgentHoverCard);

  /// Whether the open card is the one of [name].
  bool cardOf(String name) => find
      .descendant(of: card, matching: find.text(name))
      .evaluate()
      .isNotEmpty;

  testWidgets('a card stands right of the side, level with its row', (
    tester,
  ) async {
    await open(tester);
    final pointer = await mouse(tester);
    await restAt(tester, pointer, tester.getCenter(_row('alpha')));

    expect(card, findsOneWidget);
    // What the eye sees of it, not the box it is laid out in: only the
    // divider stands between the side and the card's surface.
    final surface = tester.getRect(
      find.descendant(of: card, matching: find.byType(Material)).first,
    );
    expect(
      surface.topLeft,
      Offset(
        WindowLayout.defaultLeftWidth + WindowLayout.dividerWidth,
        tester.getRect(_rowBox('alpha')).top,
      ),
    );
    expect(surface.width, cardWidth);
  });

  testWidgets('a card stays while the pointer walks onto it', (tester) async {
    await open(tester);
    final pointer = await mouse(tester);
    final start = tester.getCenter(_row('alpha'));
    await restAt(tester, pointer, start);
    final target = tester.getRect(card).center;

    for (final t in [1 / 3, 2 / 3, 1.0]) {
      await pointer.moveTo(Offset.lerp(start, target, t)!);
      await tester.pump(const Duration(milliseconds: 16));
      expect(card, findsOneWidget, reason: 'the card left at step $t');
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(card, findsOneWidget);
    expect(cardOf('alpha'), isTrue);
  });

  testWidgets(
    'a pointer crossing two rows on its way to the card keeps the card',
    (tester) async {
      await open(tester);
      final pointer = await mouse(tester);
      final alpha = tester.getRect(_rowBox('alpha'));
      final from = Offset(alpha.right - 30, alpha.center.dy);
      await restAt(tester, pointer, from);
      expect(cardOf('alpha'), isTrue);

      // Down past bravo and charlie, and into the card under charlie's level:
      // a slant the owner's hand takes on its way to a button low in the card.
      final charlie = tester.getRect(_rowBox('charlie'));
      final target = Offset(tester.getRect(card).left + 4, charlie.bottom + 4);
      final crossed = <String>{};
      for (var step = 1; step <= 10; step++) {
        final at = Offset.lerp(from, target, step / 10)!;
        for (final name in ['bravo', 'charlie']) {
          if (tester.getRect(_rowBox(name)).contains(at)) crossed.add(name);
        }
        await pointer.moveTo(at);
        await tester.pump(const Duration(milliseconds: 16));
        expect(cardOf('alpha'), isTrue, reason: 'switched at step $step');
      }
      expect(crossed, {'bravo', 'charlie'}, reason: 'the way crossed both');
      await tester.pump(const Duration(milliseconds: 400));
      expect(cardOf('alpha'), isTrue);
    },
  );

  testWidgets('a pointer resting on another row on the way switches after '
      '300 ms', (tester) async {
    await open(tester);
    final pointer = await mouse(tester);
    final alpha = tester.getRect(_rowBox('alpha'));
    final from = Offset(alpha.right - 4, alpha.center.dy);
    await restAt(tester, pointer, from);

    // A little way right and down, onto bravo: inside the way to the card.
    final bravo = tester.getRect(_rowBox('bravo'));
    await pointer.moveTo(Offset(alpha.right - 1, bravo.center.dy));
    await tester.pump(const Duration(milliseconds: 200));
    expect(cardOf('alpha'), isTrue, reason: 'still on the way');

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(cardOf('bravo'), isTrue, reason: 'it stopped: bravo is where it is');
  });

  testWidgets('leaving both the row and the card closes it', (tester) async {
    await open(tester);
    final pointer = await mouse(tester);
    await restAt(tester, pointer, tester.getCenter(_row('alpha')));
    await pointer.moveTo(tester.getRect(card).center);
    await tester.pump();

    await pointer.moveTo(const Offset(1000, 600));
    // A turn, no more: the close waits only for the event to say whether the
    // pointer went onto a row of the side instead.
    await tester.pump(Duration.zero);

    expect(card, findsNothing);
  });

  testWidgets('going from a card of the left side onto the right side closes '
      'it', (tester) async {
    // The window as narrow as the left side, its card and the right side:
    // the card's edge touches the right side's rows.
    const width = 300 + WindowLayout.dividerWidth + 320 + 300.0;
    tester.view.physicalSize = const Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);
    unawaited(controller.start());
    final host = _Host();
    await tester.pumpWidget(
      LocalizedApp(
        controller: controller,
        home: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 300,
              child: CompactPanel(
                controller: controller,
                host: host,
                blocks: const [CompactBlockKind.agents],
                chartRows: const [],
              ),
            ),
            const Expanded(child: ColoredBox(color: Color(0xFF1E1E1E))),
            SizedBox(
              width: 300,
              child: CompactPanel(
                controller: controller,
                host: host,
                blocks: const [CompactBlockKind.processes],
                chartRows: const [],
                side: WindowSide.right,
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    helper.publish({
      ...three(),
      'top_consumers': [
        for (final name in ['WindowServer', 'runningboardd', 'mds_stores'])
          topConsumerJson(programName: name, cpuCores: 0.3),
      ],
    });
    await tester.pumpAndSettle();

    final pointer = await mouse(tester);
    await restAt(tester, pointer, tester.getCenter(_row('alpha')));
    final open = tester.getRect(card);
    expect(open.right, width - 300, reason: 'the card reaches the right side');
    final onIt = Offset(
      open.right - 4,
      tester.getCenter(_row('mds_stores')).dy,
    );
    await pointer.moveTo(Offset(open.center.dx, onIt.dy));
    await tester.pump();
    await pointer.moveTo(onIt);
    await tester.pump();

    await pointer.moveTo(tester.getCenter(_row('mds_stores')));
    await tester.pump(Duration.zero);
    await tester.pump();

    expect(card, findsNothing);
    // And the left block lets go of its list: the pointer is on the other
    // side, and no card of the left one is open any more.
    expect(
      find.descendant(
        of: find.byType(CompactPanel).first,
        matching: find.byType(Icicles),
      ),
      findsNothing,
    );
  });

  /// Whether the row of [name] wears the ground of the row a card is about.
  bool lit(WidgetTester tester, String name) {
    final ground = Theme.of(tester.element(_row(name))).hoverColor;
    return find
        .ancestor(
          of: _row(name),
          matching: find.byWidgetPredicate(
            (widget) => widget is ColoredBox && widget.color == ground,
          ),
        )
        .evaluate()
        .isNotEmpty;
  }

  /// The card's place in the window's overlay, whatever it draws.
  final besideTheSide = find.byWidgetPredicate(
    (widget) =>
        widget is CustomSingleChildLayout &&
        widget.delegate is CardBesideLayout,
  );

  final held = find.byType(Icicles);

  testWidgets('a launch row opens no card, lights nothing and holds nothing', (
    tester,
  ) async {
    final controller = await open(tester);
    controller.reportLaunches(const [
      LaunchingSession(
        id: 'launch:1',
        folder: '/Users/o/dev/delta',
        name: 'delta',
      ),
    ], home: '/Users/o');
    await tester.pumpAndSettle();
    final pointer = await mouse(tester);

    await restAt(tester, pointer, tester.getCenter(_row('delta')));

    // A launch the helper does not know yet has nothing to say in a card.
    expect(besideTheSide, findsNothing);
    expect(lit(tester, 'delta'), isFalse);

    await pointer.moveTo(const Offset(1000, 600));
    await tester.pump(Duration.zero);
    await tester.pump();

    expect(held, findsNothing, reason: 'no card holds the list');
  });

  testWidgets('leaving the side off the window closes the card at once', (
    tester,
  ) async {
    await open(tester);
    final pointer = await mouse(tester);
    final alpha = tester.getCenter(_row('alpha'));
    await restAt(tester, pointer, alpha);

    // Away from the card, past the window's left edge.
    await pointer.moveTo(Offset(-20, alpha.dy));
    await tester.pump(Duration.zero);

    expect(card, findsNothing);
  });

  testWidgets('leaving the side below the card closes it at once', (
    tester,
  ) async {
    await open(tester);
    final pointer = await mouse(tester);
    await restAt(tester, pointer, tester.getCenter(_row('alpha')));
    final open_ = tester.getRect(card);

    // Into the centre, under the card: not on the way to it.
    await pointer.moveTo(Offset(open_.center.dx, open_.bottom + 40));
    await tester.pump(Duration.zero);

    expect(card, findsNothing);
  });

  testWidgets('a row gone from under the pointer does not keep the card', (
    tester,
  ) async {
    await open(tester);
    final pointer = await mouse(tester);
    await restAt(tester, pointer, tester.getCenter(_row('alpha')));
    expect(cardOf('alpha'), isTrue);

    // The owner puts the agents block away with the pointer on its row: the
    // row goes, and a region that goes says nothing as it goes.
    helper.publish(
      three(
        settings: settingsJson(
          compactBlocks: [
            {'id': 'agents', 'shown': false},
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_row('alpha'), findsNothing);

    await pointer.moveTo(const Offset(1000, 600));
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(milliseconds: 400));

    expect(card, findsNothing);
  });

  testWidgets('a card pushed up by the bottom stays put under the pointer as '
      'it grows', (tester) async {
    // Short enough that the card of the last row is pushed up to fit.
    await open(tester, window: const Size(1200, 350));
    // The agents under the charts alone: no list under them to leave its
    // heading room in a side this short, so they stand whole.
    final settings = settingsJson(
      compactBlocks: [
        for (final id in ['processes', 'devices']) {'id': id, 'shown': false},
      ],
    );
    helper.publish(three(settings: settings));
    await tester.pumpAndSettle();
    final pointer = await mouse(tester);
    await restAt(tester, pointer, tester.getCenter(_row('charlie')));
    final before = tester.getRect(card);
    expect(
      before.top,
      lessThan(tester.getRect(_rowBox('charlie')).top),
      reason: 'pushed up by the window',
    );
    await pointer.moveTo(
      Offset(before.left + 20, tester.getCenter(_row('charlie')).dy),
    );
    await tester.pumpAndSettle();

    // The session says one more thing, and its card grows a line.
    helper.publish(three(settings: settings, charlieModel: 'claude-opus-4'));
    await tester.pumpAndSettle();

    final after = tester.getRect(card);
    expect(after.height, greaterThan(before.height), reason: 'it grew');
    expect(after.top, before.top, reason: 'and stayed where it stood');
    expect(cardOf('charlie'), isTrue);
  });

  testWidgets('a click on the card body does nothing', (tester) async {
    final host = _Host();
    await open(tester, host: host);
    final pointer = await mouse(tester);
    await restAt(tester, pointer, tester.getCenter(_row('alpha')));

    await tester.tapAt(
      tester.getRect(card).center,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(host.activations, isEmpty);
    expect(host.sections, isEmpty);
  });

  testWidgets('Esc leaves the card open', (tester) async {
    await open(tester);
    final pointer = await mouse(tester);
    await restAt(tester, pointer, tester.getCenter(_row('alpha')));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(card, findsOneWidget);
  });

  /// A press with the hovering pointer itself, so it stays where it pressed.
  Future<void> press(WidgetTester tester, TestGesture mouse, Offset at) async {
    await mouse.down(at);
    await mouse.up();
    await tester.pump();
  }

  group('a press on a session', () {
    testWidgets('closes its card, and the card stays closed while the pointer '
        'rests on the row', (tester) async {
      final host = _Host();
      await open(tester, host: host);
      final pointer = await mouse(tester);
      final alpha = tester.getCenter(_row('alpha'));
      await restAt(tester, pointer, alpha);

      await press(tester, pointer, alpha);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(host.activations, ['ttys000']);
      expect(card, findsNothing);
    });

    testWidgets('before the card opened keeps it from opening', (tester) async {
      await open(tester);
      final pointer = await mouse(tester);
      final alpha = tester.getCenter(_row('alpha'));
      await pointer.moveTo(alpha);
      await tester.pump(const Duration(milliseconds: 100));

      await press(tester, pointer, alpha);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(card, findsNothing);
    });

    testWidgets('lets the card open again once the pointer leaves the row', (
      tester,
    ) async {
      await open(tester);
      final pointer = await mouse(tester);
      final alpha = tester.getCenter(_row('alpha'));
      await restAt(tester, pointer, alpha);
      await press(tester, pointer, alpha);
      await tester.pumpAndSettle();

      await restAt(tester, pointer, tester.getCenter(_row('bravo')));
      expect(cardOf('bravo'), isTrue, reason: 'another row opens its card');

      await restAt(tester, pointer, alpha);
      expect(cardOf('alpha'), isTrue, reason: 'the pressed row, come back to');
    });

    /// The owner's word of 2026-10-21: «кнопка на активной сессии - вызов
    /// карточки, если она закрыта», and then «зачем кнопка? просто нажатие
    /// на ряд».
    testWidgets('again while the pointer rests on the row brings the card '
        'back', (tester) async {
      final host = _Host();
      await open(tester, host: host);
      final pointer = await mouse(tester);
      final alpha = tester.getCenter(_row('alpha'));
      await restAt(tester, pointer, alpha);
      await press(tester, pointer, alpha);
      await tester.pumpAndSettle();
      expect(card, findsNothing);

      await press(tester, pointer, alpha);
      await tester.pumpAndSettle();

      expect(cardOf('alpha'), isTrue);
      expect(host.activations, ['ttys000'], reason: 'it is in front already');
    });

    testWidgets('on the session in front opens its closed card rather than '
        'going to it', (tester) async {
      final host = _Host();
      await open(tester, host: host);
      helper.publish(three(ownerTerminal: 'ttys000'));
      await tester.pumpAndSettle();
      final pointer = await mouse(tester);
      final alpha = tester.getCenter(_row('alpha'));
      await pointer.moveTo(alpha);
      await tester.pump(const Duration(milliseconds: 100));
      expect(card, findsNothing, reason: 'the first card waits');

      await press(tester, pointer, alpha);
      await tester.pumpAndSettle();

      expect(cardOf('alpha'), isTrue);
      expect(host.activations, isEmpty);
    });

    testWidgets('on the session in front with its card open goes to it, as '
        'on any row', (tester) async {
      final host = _Host();
      await open(tester, host: host);
      helper.publish(three(ownerTerminal: 'ttys000'));
      await tester.pumpAndSettle();
      final pointer = await mouse(tester);
      final alpha = tester.getCenter(_row('alpha'));
      await restAt(tester, pointer, alpha);

      await press(tester, pointer, alpha);
      await tester.pumpAndSettle();

      expect(card, findsNothing);
      expect(host.activations, ['ttys000']);
    });
  });
}

/// A row's label in the list, as opposed to the same words in its card.
Finder _row(String label) => find.descendant(
  of: find.byType(CompactBlock),
  matching: find.byElementPredicate(
    (element) => switch (element.widget) {
      Text(:final data, :final textSpan) =>
        (data ?? textSpan?.toPlainText()) == label && !_inHeading(element),
      _ => false,
    },
    description: 'a row named "$label"',
  ),
);

/// Whether a text stands on a section's heading, whose name may be a row's
/// too: a section of a folder is named like the sessions working in it.
bool _inHeading(Element element) {
  var inside = false;
  element.visitAncestorElements((above) {
    if (above.widget.key case ValueKey<String>(:final value)
        when value.startsWith('section-heading-')) {
      inside = true;
      return false;
    }
    return true;
  });
  return inside;
}

/// The whole row of that label: what the pointer enters and leaves.
Finder _rowBox(String label) =>
    find.ancestor(of: _row(label), matching: find.byType(InkWell)).first;

class _Host implements PanelHost {
  final List<DashboardSection> sections = [];
  final List<String> activations = [];

  @override
  void showProject(String folder) {}

  @override
  void openSection(
    DashboardSection section, {
    DashboardAnchor? anchor,
    String? folder,
    String? session,
    String? incident,
  }) => sections.add(section);

  @override
  Future<bool> activateTerminal(
    String tty, {
    String? job,
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async {
    activations.add(tty);
    return true;
  }

  @override
  bool showsAnotherJob(String tty, String job) => false;

  @override
  Future<bool> openConsole(
    String jobId, {
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async => true;

  @override
  Future<bool> closeConsole(String tty, {String? project}) async => true;

  @override
  Future<bool> closeConsoleShowing(String jobId) async => true;

  @override
  Future<List<String>> busyCommandsOn(String tty) async => const [];

  @override
  Future<List<String>> busyCommandsShowing(String jobId) async => const [];

  @override
  TrackerHolding? get trackerHolding => null;

  @override
  bool hasFinished(Object session) => false;

  @override
  List<SessionDecision> decisionsOf(Object session) => const [];

  @override
  Future<JobRemoval> removeJob(String jobId, {String? project}) async =>
      const JobRemoved();

  @override
  Future<JobUnload> unloadJob(String jobId) async => const JobUnloaded();

  @override
  void closeCodexWindow(String tty, {String? project}) {}

  @override
  Future<JobRemoval> removeThread(
    String threadId, {
    String? project,
    String? tty,
  }) async => const JobRemoved();

  @override
  List<LaunchLogin> get shownLogins => const [];

  @override
  Future<JobLoginChange> moveJobUnder(String jobId, LaunchLogin login) async =>
      const JobLoginChanged();

  @override
  Future<JobLoginChange> restartJobUnder(
    String jobId,
    LaunchLogin login,
  ) async => const JobLoginChanged();

  @override
  void newSession(NewSessionStart start) {}

  @override
  void newTerminal() {}

  @override
  void showTerminal(String id) {}

  @override
  Future<List<String>> busyCommandsOfTerminal(String id) async => const [];

  @override
  bool terminalKeepsOutput(String id) => false;

  @override
  void closeTerminal(String id) {}

  @override
  void newTerminalBeside(String id) {}

  @override
  void newTerminalIn(String folder) {}

  @override
  void revealTerminal(String id) {}

  @override
  void revealFolder(String folder) {}

  @override
  void openAddress(Uri address) {}

  @override
  CodeEditors get codeEditors => CodeEditors.none;

  @override
  Future<void> openInEditor(BuildContext context, String folder) async {}

  @override
  void showLaunch(String id) {}

  @override
  void resumeThread(String folder, String thread) {}
}
