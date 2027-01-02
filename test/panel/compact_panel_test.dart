import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/fallback_agents.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/job_login.dart';
import 'package:saqlume/console/job_removal.dart';
import 'package:saqlume/console/terminal_row.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/ios_facts.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/core/platform/system_parts.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/block_menu.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agent_sections.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';
import 'package:saqlume/panel/blocks/chart_block.dart';
import 'package:saqlume/panel/blocks/consumers_block.dart';
import 'package:saqlume/panel/blocks/device_queues_block.dart';
import 'package:saqlume/panel/blocks/devices_block.dart';
import 'package:saqlume/panel/blocks/incidents_block.dart';
import 'package:saqlume/panel/blocks/load_desk_block.dart';
import 'package:saqlume/panel/blocks/queues_block.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/session_sections.dart';
import 'package:saqlume/panel/blocks/tracker_routine_block.dart';
import 'package:saqlume/panel/blocks/tracker_working_block.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/card_beside.dart' show cardWidth;
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/compact_panel.dart';
import 'package:saqlume/panel/hover_card.dart';
import 'package:saqlume/panel/panel_host.dart';
import 'package:saqlume/panel/session_presses.dart' show SessionPresses;
import 'package:saqlume/panel/side_fit.dart' show BlockFit, SideFit;
import 'package:saqlume/shared/charts/metric_chart.dart';
import 'package:saqlume/shared/charts/state_chart.dart';
import 'package:saqlume/shared/dialogs/show_session_dialog.dart';
import 'package:saqlume/shared/sign_beside.dart';
import 'package:saqlume/shared/window_measure.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_card.dart'
    show TrackerReleaseCard, TrackerTaskCard;
import 'package:saqlume/tracker/tracker_holding.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show TrackerNumber, TrackerRoutineKey, trackerTabPath;
import 'package:saqlume/tracker/tracker_pill.dart' show TrackerPill;
import 'package:saqlume/window/code_editors.dart';
import 'package:saqlume/window/edit_menu.dart';
import 'package:saqlume/window/session_decisions.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/action_log_heard.dart';
import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/panel_app.dart';
import '../support/snapshot_fixtures.dart';

/// The panel the owner keeps open while he works. Everything here is said in a
/// column 280 points wide, which is the whole point of it: a case at a
/// comfortable size would prove nothing about the thing under test.
void main() {
  late FakeHelper helper;

  /// No native host anywhere in this file, and that is the point: a side only
  /// reads. What the window tells the host it tells once for both sides,
  /// and its cases are in `test/window/`.
  setUp(() => helper = FakeHelper());

  Future<AppController> open(
    WidgetTester tester, {

    /// Nothing published at all when this is left out: the panel between its
    /// first frame and the helper's first answer, which is where it used to
    /// say the machine was empty.
    Map<String, Object?>? snapshot,
    PanelHost? host,
    bool madeUpCharts = false,

    /// A case whose helper goes away has to hand this in: the controller starts
    /// a beat of its own while the data on screen ages, and a live periodic
    /// timer fails the binding's «no pending timers» check before teardown can
    /// dispose the controller. See `test/support/hand_ticker.dart`.
    Ticker? ticker,

    /// Handed in only with [ticker], by a case about the faded blocks: the
    /// clock here stands still, and the grace has its cases in
    /// `app_controller_test.dart`.
    Duration staleGrace = AppController.defaultStaleGrace,

    /// The side at the window's width for it, beside an empty centre: for the
    /// cases that walk the pointer about while a card is open. In a surface
    /// as narrow as the side the card, pushed back inside it, lies over the
    /// rows the case means to reach.
    bool withCentre = false,

    /// What the window's «View → Signs» hands down.
    SignStyle signStyle = SignStyle.robots,

    /// Which panel the side is.
    WindowSide side = WindowSide.left,

    /// What the window hands down for the Agents block to tell the section
    /// of every session in: none, as in a panel of its own, when left out.
    SessionSections? sections,

    /// The ⋯ of each block: none, as in a panel of its own, when left out.
    Widget Function(CompactBlockKind kind, {List<Widget> extra})? blockMenu,

    /// The window's trackers, made over the panel's controller: none when
    /// left out.
    TrackerBook Function(AppController controller)? tracker,

    /// The project the trackers' blocks show: none when left out.
    ShownProject? shownProject,

    /// What the centre shows once the snapshot is in: the console of this
    /// job, or a terminal of the window on this tty. A card's unload and bin
    /// take a press only for the session the centre shows (task 395).
    String? centreJob,
    String? centreTty,
  }) async {
    tester.view.physicalSize = withCentre
        ? const Size(1200, 880)
        : const Size(280, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = HelperClient(
      transport: helper,
      delay: helper.waitBeforeReconnect,
    );
    DateTime clock() => DateTime.parse(fixedCapturedAt);
    // Named only when a case hands one in, so every other case keeps the
    // controller's own default rather than this file choosing one for it.
    final controller = ticker == null
        ? AppController(client: client, clock: clock, speaksToHost: false)
        : AppController(
            client: client,
            clock: clock,
            speaksToHost: false,
            ticker: ticker,
            staleGrace: staleGrace,
          );
    addTearDown(controller.dispose);
    final book = tracker?.call(controller);
    if (book != null) addTearDown(book.dispose);
    final app = PanelApp(
      controller: controller,
      tracker: book,
      shownProject: shownProject,
      host: host,
      madeUpCharts: madeUpCharts,
      withCentre: withCentre,
      signStyle: signStyle,
      side: side,
      blockMenu: blockMenu,
    );
    await tester.pumpWidget(
      sections == null
          ? app
          : SessionSectionsScope(notifier: sections, child: app),
    );
    await tester.pumpAndSettle();
    if (snapshot != null) {
      helper.publish(snapshot);
      await tester.pumpAndSettle();
    }
    if (centreJob != null) {
      controller.showConsole(centreJob);
      await tester.pumpAndSettle();
    }
    if (centreTty != null) {
      controller
        ..reportWindowTerminals({'centre-terminal': centreTty})
        ..showTerminal('centre-terminal');
      await tester.pumpAndSettle();
    }
    return controller;
  }

  /// The owner's word of 2026-11-06: «надо сделать все блоки в правых
  /// панелях сворачиваемыми. знак сворачивания впереди … это будет касаться
  /// и всех новых блоков».
  group('the blocks of the right panels fold', () {
    final fold = find.byKey(const ValueKey('block-fold'));
    Finder foldOf(String heading) => find.descendant(
      of: find
          .ancestor(of: find.text(heading), matching: find.byType(CompactBlock))
          .first,
      matching: fold,
    );

    // No incidents on the right, as in the window: they stand on the left
    // alone, over the agents, and the case of their own says they never
    // fold.
    testWidgets('on the right side every block but the agents folds by the '
        'mark in front of its name', (tester) async {
      helper.reply('set_panel_fold', {});
      await open(tester, snapshot: snapshotJson(), side: WindowSide.right);

      expect(foldOf('Processes'), findsOneWidget);
      expect(foldOf('Devices'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(AgentsBlock), matching: fold),
        findsNothing,
      );

      await tester.tap(foldOf('Processes'));
      await tester.pump();
      expect(
        helper.requests
            .lastWhere((request) => request.type == 'set_panel_fold')
            .payload,
        {'name': blockFold(CompactBlockKind.processes), 'folded': true},
      );
    });

    /// The owner's word of 2026-11-09, «по нажатию на заголовок графиков
    /// не перемещай в Обзор. пусть как у остальных блоков будет
    /// раскрытие/сворачивание».
    testWidgets('the charts heading folds the charts rather than opening the '
        'overview', (tester) async {
      helper.reply('set_panel_fold', {});
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshotJson(),
        host: host,
        side: WindowSide.right,
      );
      expect(foldOf('Charts'), findsOneWidget);
      expect(find.byKey(const Key('opens-charts')), findsNothing);

      await tester.tap(find.text('Charts'));
      await tester.pump();
      expect(host.sections, isEmpty);
      expect(
        helper.requests
            .lastWhere((request) => request.type == 'set_panel_fold')
            .payload,
        {'name': blockFold(CompactBlockKind.charts), 'folded': true},
      );
    });

    /// The owner's word of 2026-11-09: «давай блоки сделаем как разделы
    /// серого цвета. убери разделители между ними. значок вынеси вправо».
    testWidgets('a block that folds stands as a grey section: its ground, '
        'its band, the chevron at the band\'s right end, and no line '
        'between two', (tester) async {
      await open(tester, snapshot: snapshotJson(), side: WindowSide.right);
      final grounds = find.byKey(const ValueKey('block-ground'));
      final bands = find.byKey(const ValueKey('block-band'));
      final marks = fold.evaluate().length;
      expect(marks, greaterThan(1));
      expect(grounds, findsNWidgets(marks));
      expect(find.byKey(const ValueKey('block-rule')), findsNothing);

      final theme = Theme.of(tester.element(grounds.first));
      final grey = defaultSectionPaint.colour(theme.brightness);
      BoxDecoration of(Finder box) =>
          tester.widget<DecoratedBox>(box).decoration as BoxDecoration;
      // The ground and the band of a grey section of the agents: the
      // owner's word of 2026-12-11, «и заголовок, и фон должны быть такими
      // же, как в агентах» (task 268). Half way to the side's own colour
      // till then.
      expect(of(grounds.first).color, tintedGround(theme, grey));
      expect(of(grounds.first).borderRadius, BorderRadius.circular(6));
      expect(of(bands.first).color, headingBand(theme, grey));

      // The chevron at the right end of the band, as far in from it as the
      // name is from its left end.
      final band = tester.getRect(bands.first);
      final mark = tester.getRect(
        find.descendant(of: bands.first, matching: fold),
      );
      expect(band.right - mark.right, 4);
      final name = tester.getRect(
        find
            .descendant(
              of: bands.first,
              matching: find.byWidgetPredicate(
                (widget) => widget is Text && widget.style?.color != null,
              ),
            )
            .first,
      );
      // Before the name the block's own sign, where a section's folder
      // stands: the owner's word of 2026-11-09, «добавь блокам значки по
      // примеру разделов агентов, только каждому собственные».
      final sign = tester.getRect(
        find.descendant(
          of: bands.first,
          matching: find.byKey(const ValueKey('block-sign')),
        ),
      );
      expect(sign.left - band.left, 4);
      expect(name.left, greaterThan(sign.right));
      expect(name.right, lessThanOrEqualTo(mark.left));

      // Six points between two grounds standing one under the other, as
      // between two sections.
      final standing = [
        for (var i = 0; i < marks; i++) tester.getRect(grounds.at(i)),
      ]..sort((a, b) => a.top.compareTo(b.top));
      final gaps = [
        for (var i = 1; i < standing.length; i++)
          standing[i].top - standing[i - 1].bottom,
      ];
      expect(gaps, contains(6));
      expect(gaps.every((gap) => gap >= 6), isTrue, reason: '$gaps');

      // Under the agents too, by the owner's word of 2026-11-09, «да, и слева
      // сделай так же», and on the same ground: «блоки должны выглядеть
      // одинаково и на левой, и на правой панели».
      await open(tester, snapshot: snapshotJson());
      expect(grounds, findsWidgets);
      expect(of(grounds.first).color, tintedGround(theme, grey));
      expect(of(bands.first).color, headingBand(theme, grey));
    });

    testWidgets('every block that folds wears a sign of its own', (
      tester,
    ) async {
      final signs = {
        for (final kind in CompactBlockKind.values) ?blockSign(kind),
      };
      expect(signs, hasLength(23));
      expect(blockSign(CompactBlockKind.agents), isNull);

      await open(tester, snapshot: snapshotJson(), side: WindowSide.right);
      final drawn = tester
          .widgetList<AgentMark>(
            find.descendant(
              of: find.byKey(const ValueKey('block-band')),
              matching: find.byKey(const ValueKey('block-sign')),
            ),
          )
          .map((mark) => mark.sign)
          .toList();
      expect(drawn, isNotEmpty);
      expect(drawn.toSet(), hasLength(drawn.length));
      expect(drawn.every(signs.contains), isTrue);
    });

    // A gauge before the name of Runs, the owner's choice of 2026-12-14
    // (task 151): the kettlebell before it read as the lock of a leased
    // phone in Devices just above.
    test('the Runs block wears a gauge, not a kettlebell', () {
      expect(blockSign(CompactBlockKind.loadDesk), AgentSign.gauge);
    });

    /// The owner's word of 2026-11-09: «меню появляется при наведении как
    /// карточка в других местах».
    testWidgets('the heading of a block that folds opens a card with the '
        'block\'s name and what its ⋯ offered, and no ⋯ stands on it', (
      tester,
    ) async {
      var pressed = 0;
      await open(
        tester,
        snapshot: snapshotJson(),
        side: WindowSide.right,
        blockMenu: (kind, {extra = const []}) => TextButton(
          key: Key('menu-${kind.name}'),
          onPressed: () => pressed++,
          child: Text('to elsewhere ${kind.name}'),
        ),
      );
      final heading = find.descendant(
        of: find.ancestor(
          of: find.text('Processes'),
          matching: find.byKey(const ValueKey('block-band')),
        ),
        matching: find.byKey(const ValueKey('block-heading')),
      );
      expect(find.byKey(const Key('menu-processes')), findsNothing);

      await _cardOfSection(tester, heading);
      final card = find.byType(BlockHoverCard);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('Processes')),
        findsOneWidget,
      );
      final item = find.descendant(
        of: card,
        matching: find.byKey(const Key('menu-processes')),
      );
      expect(item, findsOneWidget);

      // As wide as what it says, not as every other card: the owner's word
      // of 2026-11-09, «пусть размер меню-карточки не будет идти вслед за
      // карточками. пусть будет размер под текст».
      expect(tester.getSize(card).width, lessThan(cardWidth));

      await tester.tap(item);
      await tester.pump();
      expect(pressed, 1);
    });

    /// The owner's word of 2026-11-09, «да, и слева сделай так же».
    testWidgets('on the Agents side a block folds too', (tester) async {
      await open(tester, snapshot: snapshotJson());
      expect(
        find.ancestor(
          of: find.text('Processes'),
          matching: find.byKey(const ValueKey('block-band')),
        ),
        findsOneWidget,
      );
      expect(fold, findsWidgets);
    });

    testWidgets('folded, a block keeps its heading and nothing under it', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactFolded: [blockFold(CompactBlockKind.processes)],
          ),
        ),
        side: WindowSide.right,
      );
      expect(find.text('Processes'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ConsumersBlock),
          matching: find.byType(CompactRow),
        ),
        findsNothing,
      );
      final heading = tester.getRect(
        find
            .ancestor(
              of: find.text('Processes'),
              matching: find.byType(CompactBlock),
            )
            .first,
      );
      expect(heading.height, lessThan(40));
    });
  });

  /// The owner's word of 2026-11-06: one heading line while none is open, a
  /// new one opening the block by itself. They stood over the agents then;
  /// since 2026-11-11 they are a block of Health that folds as any other.
  /// See `docs/records/2026-11-06-right-panel-tabs-design.md`.
  group('the incidents block', () {
    Map<String, Object?> standing(List<Map<String, Object?>> incidents) =>
        snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              for (final id in ['alerts', 'agents']) compactBlockJson(id),
            ],
          ),
          agents: [agentSessionJson(id: 'a', name: 'a-one')],
          incidents: incidents,
        );
    final block = find.byType(IncidentsBlock);
    Finder inBlock(Finder what) => find.descendant(of: block, matching: what);
    final rows = inBlock(find.byType(CompactRow));

    /// «пусть в происшествиях будет написано, что нет происшествий» (the
    /// owner, 2026-11-11).
    /// And no count on the heading: «счётчик происшествий в блоке теперь
    /// не нужен» (the owner, 2026-11-11).
    testWidgets('with none open the incidents say so under a heading with no '
        'count', (tester) async {
      await open(tester, snapshot: standing(const []));

      expect(block, findsOneWidget);
      expect(inBlock(find.text('No incidents')), findsOneWidget);
      expect(
        inBlock(find.byType(Text)),
        findsNWidgets(2),
        reason: 'the name and the line saying none',
      );
    });

    testWidgets('an incident opened shows its row in place of the line saying '
        'none; the last one closed says it again', (tester) async {
      await open(tester, snapshot: standing(const []));
      final bare = tester.getSize(block).height;

      helper.publish(standing([incidentJson()]));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('incident-row-incident-1')),
        findsOneWidget,
      );
      expect(find.text('No incidents'), findsNothing);

      helper.publish(standing(const []));
      await tester.pumpAndSettle();
      expect(rows, findsNothing);
      expect(inBlock(find.text('No incidents')), findsOneWidget);
      expect(tester.getSize(block).height, bare);
    });

    /// The side does not scroll: the owner's word of 2026-11-09, «панель не
    /// должна скроллиться. длинные блоки ограничиваются и скороллятся
    /// внутри», and «агенты ... забирают всегда всё, что нужно».
    testWidgets('twenty incidents scroll inside their block, and the agents '
        'under them stay whole in the side', (tester) async {
      await open(tester, snapshot: standing(const []));
      tester.view.physicalSize = const Size(280, 480);
      await tester.pumpAndSettle();
      final agents = find.byType(AgentsBlock);
      final agentsHeight = tester.getSize(agents).height;

      helper.publish(
        standing([
          for (var i = 0; i < 20; i++) incidentJson(id: 'incident-$i'),
        ]),
      );
      await tester.pumpAndSettle();

      final list = inBlock(find.byKey(const ValueKey('block-rows')));
      expect(tester.getSize(agents).height, agentsHeight);
      expect(tester.getBottomLeft(agents).dy, lessThanOrEqualTo(480));
      expect(
        tester.getSize(list).height,
        greaterThanOrEqualTo(2 * oneRowHeight(const WindowMeasure())),
      );
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      expect(scroll.position.maxScrollExtent, greaterThan(0));
    });

    /// An incident opening while the hand is on the agents grows its block
    /// at once, and the agents under it go down: the owner, task 427,
    /// «полная перестройка заново при любом изменении размера - и верхние, и
    /// нижние. не ждать ухода указателя».
    testWidgets('an incident opening while the pointer is on the agents grows '
        'the block at once, the agents going down (task 427)', (tester) async {
      await open(tester, snapshot: standing(const []));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('a-one')));
      await tester.pumpAndSettle();
      final bare = tester.getSize(block).height;
      final agentRow = tester.getRect(find.text('a-one'));

      // Two, so the block grows: one row stands where the line saying none
      // stood, and about as tall.
      helper.publish(
        standing([incidentJson(), incidentJson(id: 'incident-2')]),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.getSize(block).height, greaterThan(bare));
      expect(
        tester.getRect(find.byKey(const ValueKey('incident-row-incident-1'))),
        isNot(Rect.zero),
      );
      expect(tester.getRect(find.text('a-one')).top, greaterThan(agentRow.top));
      final grown = tester.getSize(block).height;

      await mouse.moveTo(const Offset(140, 879));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(block).height,
        grown,
        reason: 'nothing waited for the pointer to go',
      );
    });

    /// «по нажатию на заголовок происшествий не переходи в окно
    /// с происшествиями - только сворачивай/разворачивай, а при нажатии на
    /// происшествие переходи на соответствующее происшествие. также и при
    /// нажатии на "Происшествий нет" тоже переходи» (the owner, 2026-11-12).
    testWidgets('the heading folds the incidents; a row opens the page at its '
        'incident, and the line saying none opens the page', (tester) async {
      final asked = _RecordingHost();
      tester.view.physicalSize = const Size(280, 880);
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
      await tester.pumpWidget(PanelApp(controller: controller, host: asked));
      await tester.pumpAndSettle();
      helper.reply('set_panel_fold', {});
      helper.publish(standing([incidentJson()]));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('incident-row-incident-1')));
      await tester.pumpAndSettle();
      expect(asked.sections, [DashboardSection.alerts]);
      expect(asked.incidents, ['incident-1']);

      await tester.tap(inBlock(find.byKey(const ValueKey('block-heading'))));
      await tester.pumpAndSettle();
      expect(asked.sections, hasLength(1), reason: 'the heading opens nothing');
      expect(
        helper.requests.where((request) => request.type == 'set_panel_fold'),
        isNotEmpty,
        reason: 'it folds',
      );

      helper.publish(standing(const []));
      await tester.pumpAndSettle();
      await tester.tap(inBlock(find.text('No incidents')));
      await tester.pumpAndSettle();
      expect(asked.sections, [
        DashboardSection.alerts,
        DashboardSection.alerts,
      ]);
      expect(asked.incidents, ['incident-1', null]);
    });

    /// «блок можно как и другие переносить и разворачивать» (the owner,
    /// 2026-11-11).
    testWidgets('the incidents fold as any block', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactFolded: [blockFold(CompactBlockKind.alerts)],
          ),
          incidents: [incidentJson()],
        ),
      );

      expect(inBlock(find.byKey(const ValueKey('block-fold'))), findsOneWidget);
      expect(
        find.byKey(const ValueKey('incident-row-incident-1')),
        findsNothing,
      );
    });
  });

  for (final right in [null, 'processor']) {
    testWidgets(
      'chart row with right $right keeps half empty or spans the row',
      (tester) async {
        await open(
          tester,
          madeUpCharts: true,
          snapshot: snapshotJson(
            settings: settingsJson(
              compactBlocks: [
                for (var i = 1; i <= 6; i++)
                  {
                    'id': 'charts$i',
                    'shown': i == 1,
                    'charts': {'left': 'processor', 'right': right},
                  },
              ],
            ),
          ),
        );
        expect(find.byType(MetricChart), findsOneWidget);
        final rect = tester.getRect(find.byType(MetricChart));
        expect(rect.left, 8);
        expect(rect.width, right == null ? 128 : 264);
      },
    );
  }

  testWidgets('the same chart can occupy six independent full width rows', (
    tester,
  ) async {
    await open(
      tester,
      madeUpCharts: true,
      snapshot: snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            for (var i = 1; i <= 6; i++)
              {
                'id': 'charts$i',
                'shown': true,
                'charts': {'left': 'processor', 'right': 'processor'},
              },
          ],
        ),
      ),
    );
    expect(find.byType(MetricChart), findsNWidgets(6));
    final rects = [
      for (final element in find.byType(MetricChart).evaluate())
        tester.getRect(find.byElementPredicate((e) => e == element)),
    ];
    expect(rects.map((r) => r.width), everyElement(264));
    expect(rects.map((r) => r.top).toSet(), hasLength(6));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an enabled empty chart row keeps space while a disabled row does not',
    (tester) async {
      await open(
        tester,
        madeUpCharts: true,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              for (var i = 1; i <= 6; i++)
                {
                  'id': 'charts$i',
                  'shown': i == 1,
                  'charts': {'left': null, 'right': null},
                },
            ],
          ),
        ),
      );
      expect(find.byType(MetricChart), findsNothing);
      expect(find.byKey(const Key('empty-charts1')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('empty-charts1'))).height,
        greaterThanOrEqualTo(PanelChartSize.compact.height),
      );
      expect(find.byKey(const Key('empty-charts2')), findsNothing);
    },
  );

  /// The made-up day is the controller's: the host answers it at start, and
  /// the made-up day stands until the controller is told otherwise.
  testWidgets('the charts draw a made-up day while the controller says so', (
    tester,
  ) async {
    final controller = await open(
      tester,
      snapshot: snapshotJson(),
      madeUpCharts: true,
    );

    List<MemoryPressureLevel> drawnPressure() => tester
        .widgetList<MetricChart>(find.byType(MetricChart))
        .first
        .series
        .buckets
        .map((bucket) => bucket.memoryPressure)
        .toList();

    expect(
      drawnPressure(),
      contains(MemoryPressureLevel.critical),
      reason: 'a real machine at rest never reaches it',
    );

    controller.showMadeUpCharts(false);
    await tester.pumpAndSettle();

    expect(drawnPressure(), isNot(contains(MemoryPressureLevel.critical)));
  });

  testWidgets('an agent shows its name', (tester) async {
    // Not «saqlume»: the panel now carries that name itself, on the strip at
    // the top, and a case that looked for it by text alone would find the
    // window's own name and call it the row's.
    await open(
      tester,
      snapshot: snapshotJson(agents: [agentSessionJson(name: 'kokjai')]),
    );

    expect(find.text('kokjai'), findsOneWidget);
  });

  /// A session the agent never named is still a session, and the directory is
  /// what the owner recognises it by.
  testWidgets('an unnamed agent shows the directory it works in', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(agents: [agentSessionJson(cwdBasename: 'denary')]),
    );

    expect(find.text('denary'), findsOneWidget);
  });

  /// A session that came out of another one says only what tells it from its
  /// parent, and its own directory never reaches the row: it stands a step
  /// under the parent, whose word is right there to read, and
  /// «tt2375-user-recon» answers a question the owner did not ask. The vendor
  /// is spelled the short way the wire spells it. The owner's word 2026-09-14 —
  /// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
  testWidgets('a session started from another goes by its vendor, a step in', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'parent', name: 'arch'),
          agentSessionJson(
            id: 'child',
            vendor: 'codex',
            cwdBasename: 'tt2375-user-recon',
            parentSessionName: 'arch',
            parentSessionId: 'parent',
            // Waiting, for a sign to measure: a child at work wears none.
            state: 'waitingInput',
          ),
        ],
      ),
    );

    expect(find.text('› codex'), findsOneWidget);
    expect(
      find.text('tt2375-user-recon'),
      findsNothing,
      reason: 'the directory of a child session is on no row',
    );
    expect(
      find.textContaining('arch ›'),
      findsNothing,
      reason: 'the parent is above it, so its word is not said twice',
    );
    expect(
      _labelLeft(tester, '› codex') - _labelLeft(tester, 'arch'),
      closeTo(8, 0.5),
      reason: 'the step is what says where the row came from',
    );
    // And the step takes the mark column with it rather than moving the name
    // alone: the row stands under its parent whole.
    expect(
      _markLeft(tester, 'waiting-child') - _markLeft(tester, 'working-parent'),
      closeTo(8, 0.5),
      reason: 'the mark of a child steps in with its row',
    );
  });

  /// The robot at work is on no row under another, and the row keeps its
  /// mark column: the owner's word of 2026-12-14, task 305, «убрать у
  /// дочерних сессий в Агентах значок cup», «но отступ оставить».
  testWidgets('a session started from another wears no robot at work', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'parent', name: 'arch'),
          agentSessionJson(
            id: 'child',
            vendor: 'codex',
            name: 'worker',
            parentSessionName: 'arch',
            parentSessionId: 'parent',
          ),
          agentSessionJson(
            id: 'sibling',
            vendor: 'codex',
            name: 'caller',
            parentSessionName: 'arch',
            parentSessionId: 'parent',
            state: 'waitingInput',
          ),
        ],
      ),
    );

    expect(find.byKey(const Key('working-parent')), findsOneWidget);
    expect(
      find.byKey(const Key('working-child')),
      findsNothing,
      reason: 'a child at work wears no robot',
    );
    expect(
      find.byKey(const Key('waiting-sibling')),
      findsOneWidget,
      reason: 'the other signs of a child stay',
    );
    expect(
      _labelLeft(tester, '› worker'),
      closeTo(_labelLeft(tester, '› caller'), 0.5),
      reason: 'the empty mark column keeps the name where it stood',
    );
  });

  /// The directory is what is thrown away, not a word the owner typed himself:
  /// a session he renamed goes by that name.
  testWidgets('a name he typed himself is the whole of the row', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'parent', name: 'arch'),
          agentSessionJson(
            id: 'child',
            vendor: 'codex',
            name: 'TT-2356 team_logger',
            parentSessionName: 'arch',
            parentSessionId: 'parent',
          ),
        ],
      ),
    );

    expect(find.text('› TT-2356 team_logger'), findsOneWidget);
  });

  /// The one thing the owner asked the panel to say about state: whether the
  /// agent is waiting for him. Both waiting states mean the same to a reader.
  testWidgets('an agent waiting for a human is marked', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'saqlume', state: 'waitingInput'),
          agentSessionJson(id: 'session-2', name: 'denary', state: 'working'),
        ],
      ),
    );

    expect(find.byKey(const Key('waiting-session-1')), findsOneWidget);
    expect(find.byKey(const Key('waiting-session-2')), findsNothing);
  });

  testWidgets('permission and input are both waiting', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [agentSessionJson(state: 'waitingPermission')],
      ),
    );

    expect(find.byKey(const Key('waiting-session-1')), findsOneWidget);
  });

  /// The second thing a row says, and it is said in colour rather than by a
  /// second mark: half the sessions are waiting at any moment, and a column
  /// where every row carries something marks nothing. A sleeping one is as
  /// bright as a waiting one since the owner's word of 2026-10-24, «спящий
  /// агент тоже самое, что ждущий».
  testWidgets('a session nothing moves in has its name dimmed', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'a', name: 'busy-one', state: 'working'),
          agentSessionJson(id: 'b', name: 'idle-one', state: 'idleInferred'),
          agentSessionJson(id: 'c', name: 'ended-one', state: 'ended'),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    final quiet = quieted(theme, theme.textTheme.bodySmall)?.color;
    expect(_nameColour(tester, 'idle-one'), theme.textTheme.bodySmall?.color);
    expect(_nameColour(tester, 'ended-one'), quiet);
    expect(_nameColour(tester, 'busy-one'), theme.textTheme.bodySmall?.color);
  });

  /// The row he is working in stands on a ground of its own, by his word of
  /// 2026-09-09. The helper says which terminal is in front; the row whose own
  /// terminal that is — never one it was merely started from — is the one he is
  /// driving. See
  /// `docs/records/2026-09-09-owner-terminal-highlight-design.md`.
  testWidgets('the session he is working in stands on its own ground', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        ownerTerminal: 'ttys041',
        agents: [
          agentSessionJson(id: 'a', name: 'here-one', tty: 'ttys041'),
          agentSessionJson(id: 'b', name: 'other-one', tty: 'ttys002'),
          // Started from the terminal he is in, but not the session he drives
          // there: the tab belongs to the one above it.
          agentSessionJson(id: 'c', name: 'child-one', ancestorTty: 'ttys041'),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    bool onItsOwnGround(String name) => tester
        .widgetList<HereRowGround>(
          find.ancestor(
            of: find.text(name),
            matching: find.byType(HereRowGround),
          ),
        )
        .any((box) => box.frame == hereFrame(theme));

    expect(onItsOwnGround('here-one'), isTrue);
    expect(onItsOwnGround('other-one'), isFalse);
    expect(onItsOwnGround('child-one'), isFalse);
  });

  /// In the window's own console the centre says which row is in front, at
  /// once; the owner's terminal comes back from the helper a snapshot later,
  /// and kept the row he had left lit beside the one he went to. The owner's
  /// word of 2026-10-24: «видно два выделенных ряда».
  testWidgets('the owner\'s terminal does not light a row of the window\'s '
      'own console', (tester) async {
    final controller = await open(
      tester,
      snapshot: snapshotJson(
        // A snapshot behind: the console he has just left.
        ownerTerminal: 'ttys041',
        agents: [
          agentSessionJson(
            id: 'a',
            name: 'left-one',
            tty: 'ttys041',
            jobId: 'aaaaaaaa',
          ),
          agentSessionJson(
            id: 'b',
            name: 'gone-to',
            tty: 'ttys042',
            jobId: 'bbbbbbbb',
          ),
          agentSessionJson(id: 'c', name: 'elsewhere', tty: 'ttys050'),
        ],
      ),
    );
    controller
      ..reportConsoleTerminals(['ttys041', 'ttys042'])
      ..showConsole('bbbbbbbb');
    await tester.pumpAndSettle();

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    bool onItsOwnGround(String name) => tester
        .widgetList<HereRowGround>(
          find.ancestor(
            of: find.text(name),
            matching: find.byType(HereRowGround),
          ),
        )
        .any((box) => box.frame == hereFrame(theme));

    expect(onItsOwnGround('gone-to'), isTrue);
    expect(onItsOwnGround('left-one'), isFalse);

    // Another program's terminal is still told by the helper alone.
    helper.publish(
      snapshotJson(
        ownerTerminal: 'ttys050',
        agents: [
          agentSessionJson(
            id: 'a',
            name: 'left-one',
            tty: 'ttys041',
            jobId: 'aaaaaaaa',
          ),
          agentSessionJson(
            id: 'b',
            name: 'gone-to',
            tty: 'ttys042',
            jobId: 'bbbbbbbb',
          ),
          agentSessionJson(id: 'c', name: 'elsewhere', tty: 'ttys050'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(onItsOwnGround('elsewhere'), isTrue);
  });

  /// His own row stands in a blue frame on the panel's ground, and reads as
  /// every other: its name and its right edge in their own colours, a quiet
  /// session's too. The owner's word of 2026-11-09: «активную сессию в
  /// панели помечай только синим контуром. убери синий фон».
  testWidgets('his own row reads in the colours of every other', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        ownerTerminal: 'ttys041',
        agents: [
          agentSessionJson(id: 'a', name: 'here-one', tty: 'ttys041'),
          agentSessionJson(id: 'b', name: 'other-one', tty: 'ttys002'),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    Color? rightEdge(String name) => tester
        .widgetList<Text>(
          find.descendant(
            of: find
                .ancestor(of: find.text(name), matching: find.byType(InkWell))
                .first,
            matching: find.byType(Text),
          ),
        )
        .singleWhere((text) => text.data?.contains('%') ?? false)
        .style
        ?.color;

    expect(_nameColour(tester, 'here-one'), _nameColour(tester, 'other-one'));
    expect(rightEdge('here-one'), rightEdge('other-one'));
    expect(
      rightEdge('other-one'),
      quieted(theme, theme.textTheme.bodySmall)?.color,
    );
  });

  testWidgets('a quiet session on his own row is as quiet as another', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        ownerTerminal: 'ttys041',
        agents: [
          agentSessionJson(
            id: 'a',
            name: 'quiet-here',
            tty: 'ttys041',
            state: 'ended',
          ),
          agentSessionJson(
            id: 'b',
            name: 'quiet-there',
            tty: 'ttys002',
            state: 'ended',
          ),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    expect(
      _nameColour(tester, 'quiet-here'),
      _nameColour(tester, 'quiet-there'),
    );
    expect(
      _nameColour(tester, 'quiet-there'),
      quieted(theme, theme.textTheme.bodySmall)?.color,
    );
  });

  /// The row of the console in the centre stands on the same ground: the
  /// console is where the owner is. By its job at once, with no helper to
  /// say; by the console's own terminal once `←` took it elsewhere, and
  /// never by a terminal a row was only started from. Decision 12 of the
  /// step 2 plan.
  testWidgets('the row of the console in the centre stands on its own ground', (
    tester,
  ) async {
    final controller = await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'a',
            name: 'job-one',
            vendor: 'claude',
            jobId: '975e0f1b',
          ),
          agentSessionJson(
            id: 'b',
            name: 'tab-one',
            vendor: 'claude',
            tty: 'ttys010',
          ),
          agentSessionJson(
            id: 'c',
            name: 'child-one',
            vendor: 'claude',
            ancestorTty: 'ttys010',
          ),
        ],
      ),
    );
    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    bool onItsOwnGround(String name) => tester
        .widgetList<HereRowGround>(
          find.ancestor(
            of: find.text(name),
            matching: find.byType(HereRowGround),
          ),
        )
        .any((box) => box.frame == hereFrame(theme));

    expect(onItsOwnGround('job-one'), isFalse);

    controller.showConsole('975e0f1b');
    await tester.pumpAndSettle();
    expect(onItsOwnGround('job-one'), isTrue);
    expect(onItsOwnGround('tab-one'), isFalse);

    controller.reportCentreConsole(tty: 'ttys010');
    await tester.pumpAndSettle();
    expect(onItsOwnGround('job-one'), isFalse);
    expect(onItsOwnGround('tab-one'), isTrue);
    expect(onItsOwnGround('child-one'), isFalse);

    controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    expect(onItsOwnGround('tab-one'), isFalse);
  });

  /// «в агентах ripple-effect сейчас выходит за границы выделенного контура»
  /// (the owner, 2026-11-09): the ink of a press on the row he works in is
  /// the shape of its frame, and only there.
  /// «сейчас они как будто выше, чем надо. хоть в выделенном ряду, хоть
  /// в обычном» (the owner, 2026-11-09, of the sessions' marks): a session's
  /// mark stands under the middle of its line, on his own row and any other.
  testWidgets("a session's mark stands level with its row's letters, "
      "his own row's too", (tester) async {
    final controller = await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'x',
            name: 'codex-one',
            vendor: 'codex',
            tty: 'ttys004',
          ),
          agentSessionJson(id: 'y', name: 'codex-two', vendor: 'codex'),
        ],
      ),
    );
    controller.reportWindowTerminals({'t00000001': 'ttys004'});
    controller.showTerminal('t00000001');
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('codex-one'),
        matching: find.byType(HereRowGround),
      ),
      findsOneWidget,
    );

    final drops = <double>[];
    for (final name in ['codex-one', 'codex-two']) {
      final row = find
          .ancestor(of: find.text(name), matching: find.byType(InkWell))
          .first;
      final mark = find
          .descendant(of: row, matching: find.byType(AgentMark))
          .first;
      expect(
        find.ancestor(of: mark, matching: find.byType(SignBeside)),
        findsOneWidget,
        reason: name,
      );
      drops.add(tester.getCenter(mark).dy - tester.getRect(row).top);
    }
    expect(drops.first, moreOrLessEquals(drops.last));
  });

  testWidgets('the ink of a press on the row he works in keeps inside its '
      'frame', (tester) async {
    final controller = await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'x',
            name: 'codex-one',
            vendor: 'codex',
            tty: 'ttys004',
          ),
          agentSessionJson(id: 'y', name: 'codex-two', vendor: 'codex'),
        ],
      ),
    );
    controller.reportWindowTerminals({'t00000001': 'ttys004'});
    controller.showTerminal('t00000001');
    await tester.pumpAndSettle();

    InkWell inkOf(String name) => tester.widget<InkWell>(
      find.ancestor(of: find.text(name), matching: find.byType(InkWell)).first,
    );
    final ground = find.ancestor(
      of: find.text('codex-one'),
      matching: find.byType(HereRowGround),
    );
    final frame = find
        .descendant(
          of: ground,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).border != null,
          ),
        )
        .last;
    // The rectangle the ink is laid in: the pressed row's own.
    final row = tester.getRect(
      find
          .ancestor(of: find.text('codex-one'), matching: find.byType(InkWell))
          .first,
    );
    final ink = inkOf('codex-one').customBorder!;
    expect(
      ink.getOuterPath(row).getBounds(),
      rectMoreOrLessEquals(tester.getRect(frame), epsilon: 0.01),
    );
    // Its corners as round as the frame's: a corner of the row's rectangle
    // is outside it.
    final path = ink.getOuterPath(row);
    final box = tester.getRect(frame);
    expect(path.contains(box.topLeft + const Offset(0.5, 0.5)), isFalse);
    expect(path.contains(box.center), isTrue);
    // Any other row inks as it did, across the whole of it.
    expect(inkOf('codex-two').customBorder, isNull);
  });

  /// The owner's choice of 2026-10-22: codex's session in a terminal of the
  /// window is its own row, which stands where the owner is while the centre
  /// shows that terminal.
  testWidgets('a codex row stands on the ground of the terminal the centre '
      'shows', (tester) async {
    final controller = await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'x',
            name: 'codex-one',
            vendor: 'codex',
            tty: 'ttys004',
          ),
        ],
      ),
    );
    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    bool onItsOwnGround() => tester
        .widgetList<HereRowGround>(
          find.ancestor(
            of: find.text('codex-one'),
            matching: find.byType(HereRowGround),
          ),
        )
        .any((box) => box.frame == hereFrame(theme));

    controller.reportWindowTerminals({
      't00000001': 'ttys004',
      't00000002': 'ttys005',
    });
    controller.showTerminal('t00000002');
    await tester.pumpAndSettle();
    expect(onItsOwnGround(), isFalse);

    controller.showTerminal('t00000001');
    await tester.pumpAndSettle();
    expect(controller.centreTerminalTty, 'ttys004');
    expect(onItsOwnGround(), isTrue);

    controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    expect(onItsOwnGround(), isFalse);
  });

  /// The owner's word of 2026-10-23 on a conversation of codex pressed back
  /// into a terminal: «можем сделать так, чтобы всегда был только один ряд?
  /// и чтобы он сразу становился выделенным?».
  group('a codex conversation resumed in a terminal of the window', () {
    const thread = '01a164ad-82ff-7c60-b8ab-944bee4e580a';
    Map<String, Object?> threadRow() => agentSessionJson(
      id: 'thread-row',
      name: 'myфф',
      pid: null,
      threadId: thread,
      own: true,
    );
    Map<String, Object?> windowRow({String? threadId}) => agentSessionJson(
      id: 'window-row',
      name: 'myфф',
      tty: 'ttys004',
      threadId: threadId,
      own: true,
    );
    bool onItsOwnGround(WidgetTester tester) {
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      return tester
          .widgetList<HereRowGround>(
            find.ancestor(
              of: find.text('myфф'),
              matching: find.byType(HereRowGround),
            ),
          )
          .any((box) => box.frame == hereFrame(theme));
    }

    testWidgets('stands its row where the owner is before its window comes', (
      tester,
    ) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(agents: [threadRow()]),
      );
      controller.reportWindowTerminals(
        {'t00000001': 'ttys004'},
        resumed: {'t00000001': thread},
      );
      controller.showTerminal('t00000001');
      await tester.pumpAndSettle();

      expect(find.text('myфф'), findsOneWidget);
      expect(onItsOwnGround(tester), isTrue);

      controller.openSection(DashboardSection.overview);
      await tester.pumpAndSettle();
      expect(onItsOwnGround(tester), isFalse);
    });

    testWidgets('stands one row once its window comes, before the window '
        'names the conversation', (tester) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(agents: [threadRow()]),
      );
      controller.reportWindowTerminals(
        {'t00000001': 'ttys004'},
        resumed: {'t00000001': thread},
      );
      controller.showTerminal('t00000001');
      await tester.pumpAndSettle();

      helper.publish(snapshotJson(agents: [threadRow(), windowRow()]));
      await tester.pumpAndSettle();

      expect(find.text('myфф'), findsOneWidget);
      expect(
        controller.agentRows.map((row) => row.id),
        isNot(contains('thread-row')),
      );
      expect(onItsOwnGround(tester), isTrue);
    });

    testWidgets('stands one row when a window names the conversation, in any '
        'terminal', (tester) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            threadRow(),
            windowRow(threadId: thread),
          ],
        ),
      );

      expect(find.text('myфф'), findsOneWidget);
      expect(controller.agentRows.map((row) => row.id), ['window-row']);
    });
  });

  /// While the helper is down the rows are the last snapshot's: the terminal
  /// of a console whose viewer left went to the next console, on another job.
  /// The row of the first stands on no ground for it.
  testWidgets('a row does not stand on the ground of a terminal gone to '
      'another job', (tester) async {
    final controller = await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'a',
            name: 'job-x',
            vendor: 'claude',
            jobId: 'aaaaaaaa',
            tty: 'ttys010',
          ),
          agentSessionJson(
            id: 'b',
            name: 'job-y',
            vendor: 'claude',
            jobId: 'bbbbbbbb',
          ),
        ],
      ),
    );
    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    bool onItsOwnGround(String name) => tester
        .widgetList<HereRowGround>(
          find.ancestor(
            of: find.text(name),
            matching: find.byType(HereRowGround),
          ),
        )
        .any((box) => box.frame == hereFrame(theme));

    controller.showConsole('bbbbbbbb');
    controller.reportCentreConsole(job: 'bbbbbbbb', tty: 'ttys010');
    await tester.pumpAndSettle();

    expect(onItsOwnGround('job-y'), isTrue);
    expect(onItsOwnGround('job-x'), isFalse);
  });

  /// The press tells the host the job the row has, to tell the conversation
  /// from the terminal.
  testWidgets('a press on a row with a terminal and a job tells the host '
      'both', (tester) async {
    final host = _RecordingHost()..terminalFound = true;
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            name: 'kj',
            vendor: 'claude',
            jobId: 'aaaaaaaa',
            tty: 'ttys010',
          ),
        ],
      ),
      host: host,
    );

    await tester.tap(find.text('kj'));
    await tester.pumpAndSettle();

    expect(host.activations, ['ttys010']);
    expect(host.activationJobs, ['aaaaaaaa']);
  });

  /// A codex conversation no window shows: `codex resume` in a terminal of
  /// the window, in its folder. Point 3 of
  /// `docs/records/2026-10-22-codex-background-thread-design.md`.
  testWidgets('a press on a codex thread no window shows resumes it in its '
      'folder', (tester) async {
    final host = _RecordingHost();
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'thread-row',
            name: 'timer',
            cwd: '~/development',
            pid: null,
            threadId: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
          ),
        ],
      ),
      host: host,
    );

    await tester.tap(find.text('timer'));
    await tester.pumpAndSettle();

    expect(host.resumedThreads, [
      (folder: '~/development', thread: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10'),
    ]);
    expect(host.activations, isEmpty);
    expect(host.consoles, isEmpty);
  });

  /// A codex thread the server let go comes back the way a thread it holds
  /// does: `codex resume` in its folder.
  testWidgets('a press on a grey codex thread resumes it in its folder', (
    tester,
  ) async {
    final host = _RecordingHost();
    await open(
      tester,
      snapshot: snapshotJson(unloadedSessions: [unloadedThreadJson(own: true)]),
      host: host,
    );

    await tester.tap(find.text('myфф'));
    await tester.pumpAndSettle();

    expect(host.resumedThreads, [
      (
        folder: '~/development/my/saqlume',
        thread: '01a164ad-82ff-7c60-b8ab-944bee4e580a',
      ),
    ]);
    expect(host.consoles, isEmpty);
  });

  /// A window of codex names its thread too, since the helper keeps a thread
  /// whose window went: a press shows the window, and resumes nothing.
  testWidgets('a press on a codex window that names its thread shows its '
      'terminal', (tester) async {
    final host = _RecordingHost();
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'window-row',
            name: 'timer',
            cwd: '~/development',
            tty: 'ttys004',
            threadId: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
          ),
        ],
      ),
      host: host,
    );

    await tester.tap(find.text('timer'));
    await tester.pumpAndSettle();

    expect(host.activations, ['ttys004']);
    expect(host.resumedThreads, isEmpty);
  });

  /// An own conversation another program's terminal shows goes on in a
  /// terminal of the window, as an own job another terminal watches opens in
  /// the app's console: Saqlume's sessions are shown by Saqlume's terminal.
  /// The owner's word of 2026-10-22, 18:55, «работу с codex надо сделать
  /// ровно как работу с claude, насколько это возможно».
  testWidgets('a press on an own codex window in another terminal resumes '
      'its thread in the window', (tester) async {
    final host = _RecordingHost()..terminalFound = true;
    Map<String, Object?> window(String tty) => agentSessionJson(
      id: 'window-$tty',
      name: 'timer $tty',
      cwd: '~/development',
      tty: tty,
      own: true,
      threadId: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
    );
    final controller = await open(
      tester,
      snapshot: snapshotJson(agents: [window('ttys011'), window('ttys004')]),
      host: host,
    );
    controller.reportWindowTerminals({'t00000001': 'ttys004'});
    await tester.pumpAndSettle();

    await tester.tap(find.text('timer ttys011'));
    await tester.pumpAndSettle();
    expect(host.resumedThreads, [
      (folder: '~/development', thread: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10'),
    ]);
    expect(host.activations, isEmpty);

    await tester.tap(find.text('timer ttys004'));
    await tester.pumpAndSettle();
    expect(host.activations, ['ttys004']);
    expect(host.resumedThreads, hasLength(1));
  });

  /// A foreign codex thread asks first, as a foreign job of Claude Code no
  /// terminal shows does: going on in a terminal of the window makes it
  /// Saqlume's. The owner's word of 2026-10-22, 18:55, «работу с codex надо
  /// сделать ровно как работу с claude, насколько это возможно».
  group('a press on a foreign codex thread no window shows', () {
    Map<String, Object?> thread() => agentSessionJson(
      id: 'thread-row',
      name: 'timer',
      cwd: '~/development',
      pid: null,
      threadId: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
      own: false,
    );
    Iterable<Map<String, Object?>> marks() => helper.requests
        .where((request) => request.type == 'set_session_own')
        .map((request) => request.payload);
    AppLocalizations wordsOf(WidgetTester tester) =>
        AppLocalizations.of(tester.element(find.text('timer').first))!;

    testWidgets('asks, and «Show» makes it own and resumes it', (tester) async {
      helper.reply('set_session_own', {});
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [thread()]),
      );

      await tester.tap(find.text('timer'));
      await tester.pumpAndSettle();
      final words = wordsOf(tester);
      expect(find.text(words.showSessionTitle('timer')), findsOneWidget);
      expect(find.text(words.showSessionBodyThread), findsOneWidget);
      expect(host.resumedThreads, isEmpty);
      expect(marks(), isEmpty);

      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();
      expect(marks(), [
        {'session_id': 'thread-row', 'own': true},
      ]);
      expect(host.resumedThreads, [
        (
          folder: '~/development',
          thread: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
        ),
      ]);
    });

    testWidgets('«Cancel» leaves it foreign and resumes nothing', (
      tester,
    ) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [thread()]),
      );

      await tester.tap(find.text('timer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(wordsOf(tester).showSessionCancel));
      await tester.pumpAndSettle();

      expect(marks(), isEmpty);
      expect(host.resumedThreads, isEmpty);
    });

    testWidgets('«Show» resumes it and marks the row before the helper '
        'answers', (tester) async {
      helper
        ..reply('set_session_own', {})
        ..hold('set_session_own');
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [thread()]),
      );

      await tester.tap(find.text('timer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(wordsOf(tester).showSessionShow));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(host.resumedThreads, hasLength(1));
      expect(controller.agentRows.single.own, isTrue);

      helper.letGo('set_session_own');
      await tester.pumpAndSettle();
      expect(host.resumedThreads, hasLength(1));
    });

    /// The owner said «Show», and the codex resumed in the window is marked
    /// by the window once its row comes, apart from this row: a refused mark
    /// takes the row's mark back and leaves the codex going.
    testWidgets('a refused mark after «Show» leaves the codex going', (
      tester,
    ) async {
      helper
        ..refuse(
          'set_session_own',
          code: 'no_such_session',
          message: 'No session by that id.',
        )
        ..hold('set_session_own');
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [thread()]),
      );

      await tester.tap(find.text('timer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(wordsOf(tester).showSessionShow));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(host.resumedThreads, hasLength(1));

      helper.letGo('set_session_own');
      await tester.pumpAndSettle();
      expect(host.resumedThreads, hasLength(1));
      expect(controller.agentRows.single.own, isFalse);
      expect(controller.operationError, isNotNull);
    });
  });

  /// A press shows a session where Saqlume's terminal rules say: the owner's
  /// words of 2026-10-20 and
  /// `docs/records/2026-10-20-own-means-our-terminal-design.md`.
  group('a press on a job of Claude Code', () {
    Map<String, Object?> job({bool? own, String? tty}) => agentSessionJson(
      id: 'f',
      name: 'theirs',
      vendor: 'claude',
      jobId: '975e0f1b',
      startedBy: 'owner',
      tty: tty,
      own: own,
    );
    AppLocalizations wordsOf(WidgetTester tester) =>
        AppLocalizations.of(tester.element(find.text('theirs').first))!;
    Iterable<Map<String, Object?>> marks() => helper.requests
        .where((request) => request.type == 'set_session_own')
        .map((request) => request.payload);

    /// «если у сессии нет терминала, значит открыть мы её можем только у
    /// себя, поэтому выводим предупреждение».
    testWidgets('foreign, with no terminal, asks first, and «Show» makes it '
        'own and opens its console', (tester) async {
      helper.reply('set_session_own', {});
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job(own: false)]),
      );

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();
      final words = wordsOf(tester);
      expect(find.text(words.showSessionTitle('theirs')), findsOneWidget);
      expect(find.text(words.showSessionBody), findsOneWidget);
      expect(host.consoles, isEmpty);
      expect(marks(), isEmpty);

      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();
      expect(marks(), [
        {'session_id': 'f', 'own': true},
      ]);
      expect(host.consoles, ['975e0f1b']);
    });

    /// While the helper is down the row keeps the last snapshot's terminal,
    /// and a viewer that left gave it to the next console, on another job.
    /// The row has no terminal then, and asks as one with none does: until
    /// 2026-10-30 the host opened the job in the console unasked.
    testWidgets('foreign, its terminal gone to another job\'s console, asks '
        'first', (tester) async {
      helper.reply('set_session_own', {});
      final host = _RecordingHost()..consoleJobs['ttys010'] = 'bbbbbbbb';
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job(own: false, tty: 'ttys010')]),
      );

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();
      final words = wordsOf(tester);
      expect(find.text(words.showSessionTitle('theirs')), findsOneWidget);
      expect(host.activations, isEmpty);
      expect(host.consoles, isEmpty);

      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();
      expect(marks(), [
        {'session_id': 'f', 'own': true},
      ]);
      expect(host.consoles, ['975e0f1b']);
      expect(host.activations, isEmpty);
    });

    /// Its own job still on that console: the terminal is the row's, and the
    /// press goes there as before.
    testWidgets('foreign, its terminal on its own job\'s console, goes there '
        'unasked', (tester) async {
      final host = _RecordingHost()..consoleJobs['ttys010'] = '975e0f1b';
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job(own: false, tty: 'ttys010')]),
      );

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();

      expect(
        find.text(wordsOf(tester).showSessionTitle('theirs')),
        findsNothing,
      );
      expect(host.activations, ['ttys010']);
      expect(marks(), isEmpty);
    });

    testWidgets('«Cancel» leaves it foreign and opens nothing', (tester) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job(own: false)]),
      );

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(wordsOf(tester).showSessionCancel));
      await tester.pumpAndSettle();

      expect(
        find.text(wordsOf(tester).showSessionTitle('theirs')),
        findsNothing,
      );
      expect(marks(), isEmpty);
      expect(host.consoles, isEmpty);
    });

    testWidgets('«Show» opens the console and marks the row before the '
        'helper answers', (tester) async {
      helper
        ..reply('set_session_own', {})
        ..hold('set_session_own');
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job(own: false)]),
      );

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(wordsOf(tester).showSessionShow));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(host.consoles, ['975e0f1b']);
      expect(controller.agentRows.single.own, isTrue);

      helper.letGo('set_session_own');
      await tester.pumpAndSettle();
      expect(host.closedJobs, isEmpty);
    });

    testWidgets('a refused mark after «Show» closes the console it opened', (
      tester,
    ) async {
      helper
        ..refuse(
          'set_session_own',
          code: 'no_such_session',
          message: 'No session by that id.',
        )
        ..hold('set_session_own');
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job(own: false)]),
      );

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(wordsOf(tester).showSessionShow));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(host.consoles, ['975e0f1b']);

      helper.letGo('set_session_own');
      await tester.pumpAndSettle();
      expect(host.closedJobs, ['975e0f1b']);
      expect(controller.agentRows.single.own, isFalse);
    });

    /// The banner route hands the host's calls in bare: a console that
    /// would not open, or close, must not throw out of the question.
    testWidgets('a show or a take-back that throws leaves the answer whole', (
      tester,
    ) async {
      helper.refuse(
        'set_session_own',
        code: 'no_such_session',
        message: 'No session by that id.',
      );
      final controller = await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(agents: [job(own: false)]),
      );
      final answer = adoptSession(
        tester.element(find.text('theirs').first),
        controller,
        controller.agentRows.single,
        show: () async => throw StateError('no console'),
        takeBack: () async => throw StateError('no console'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(wordsOf(tester).showSessionShow));
      await tester.pumpAndSettle();

      expect(await answer, isFalse);
      expect(marks(), [
        {'session_id': 'f', 'own': true},
      ]);
    });

    testWidgets('one the helper said nothing of opens as before', (
      tester,
    ) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job()]),
      );

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(host.consoles, ['975e0f1b']);
    });

    testWidgets('own, watched in another terminal, opens in the app\'s '
        'console', (tester) async {
      final host = _RecordingHost()..terminalFound = true;
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job(own: true, tty: 'ttys011')]),
      );
      controller.reportConsoleTerminals(['ttys020']);
      await tester.pumpAndSettle();

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();

      expect(host.consoles, ['975e0f1b']);
      expect(host.activations, isEmpty);
    });

    testWidgets('foreign, in an app\'s console, shows it without asking', (
      tester,
    ) async {
      final host = _RecordingHost()..terminalFound = true;
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [job(own: false, tty: 'ttys020')]),
      );
      controller.reportConsoleTerminals(['ttys020']);
      await tester.pumpAndSettle();

      await tester.tap(find.text('theirs'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(host.activations, ['ttys020']);
    });
  });

  /// Section 7 of the design: a cold start with no helper shows Claude
  /// Code's own list of its background jobs, a name and a word each, and a
  /// press on a row opens its console. The helper's first snapshot takes its
  /// place.
  testWidgets('with no helper yet the block shows Claude Code\'s own list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(280, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    helper.acceptsConnections = false;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      speaksToHost: false,
      ticker: noTicker,
      fallback: FallbackAgents(
        home: '/Users/owner',
        ask: () async => jsonEncode([
          for (final (id, name, state) in [
            ('975e0f1b', 'kj', 'blocked'),
            ('aaaa0001', 'tt', 'done'),
            ('aaaa0002', 'pp', 'later'),
          ])
            {
              'kind': 'background',
              'id': id,
              'cwd': '/Users/owner/work',
              'name': name,
              'state': state,
            },
        ]),
      ),
    );
    addTearDown(controller.dispose);
    final host = _RecordingHost();
    await tester.pumpWidget(PanelApp(controller: controller, host: host));
    await tester.pumpAndSettle();

    expect(find.text('kj'), findsOneWidget);
    expect(find.text('waiting'), findsOneWidget);
    expect(find.text('done'), findsOneWidget);
    expect(find.text('pp'), findsOneWidget);
    expect(find.text('later'), findsNothing);
    await tester.tap(find.text('kj'));
    await tester.pumpAndSettle();
    expect(host.consoles, ['975e0f1b']);
    // «+» stands over this list too: a launch needs no helper.
    await tester.tap(find.byKey(const Key('agents-new-session')));
    await tester.pumpAndSettle();
    expect(host.starts, [isA<NewSessionAtHome>()]);
    // And only that one: without the helper its folders are not all known,
    // and the heading of one offers no «+» of its own.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(
        find.byKey(const ValueKey('section-heading-folder:~/work')),
      ),
    );
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.contains('new-session-'),
      ),
      findsNothing,
    );
    await mouse.moveTo(tester.getCenter(find.text('kj')));
    // The row's buttons are its card's, and a card opens once the pointer
    // rests: rested, there is no «+» either.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('row-new-session-975e0f1b')),
      findsNothing,
    );
    // Rows under the pointer hold their place; the helper's list below
    // replaces them only once it has gone.
    await mouse.removePointer();
    await tester.pump();

    // The beat stops here too: a live periodic timer would fail the case.
    // The reconnection crosses real streams, which the fake clock does not
    // drive.
    helper.acceptsConnections = true;
    helper.allowReconnect();
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(agents: [agentSessionJson(name: 'from-helper')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('kj'), findsNothing);
    expect(find.text('from-helper'), findsOneWidget);
  });

  /// Section 2 of `2026-10-17-new-session-dialog-design.md`: «+» in the
  /// heading of the agents asks the window for the picker at the home,
  /// whether the block has rows or none, and opens no page.
  for (final agents in [
    <Map<String, Object?>>[],
    [agentSessionJson(name: 'kj')],
  ]) {
    testWidgets(
      '«+» starts a new session at the home over ${agents.isEmpty ? 'no rows' : 'rows'}',
      (tester) async {
        final host = _RecordingHost();
        await open(
          tester,
          snapshot: snapshotJson(agents: agents),
          host: host,
        );

        await tester.tap(find.byKey(const Key('agents-new-session')));
        await tester.pumpAndSettle();

        expect(host.starts, [isA<NewSessionAtHome>()]);
        expect(host.sections, isEmpty);
      },
    );
  }

  /// `2026-10-22-terminals-without-an-agent-design.md`: the window's
  /// terminals stand at the top of the block, named by their folders; the
  /// button beside «+» opens one, a press shows it, the bin closes it.
  group('terminals with no agent', () {
    const rows = [
      (
        id: 't0000000a',
        name: 'saqlume',
        folder: 'saqlume',
        running: null,
        asleep: false,
        facts: null,
      ),
      (
        id: 't0000000b',
        name: '~',
        folder: '~',
        running: 'flutter',
        asleep: false,
        facts: null,
      ),
    ];

    Future<TestGesture> mouseOver(WidgetTester tester, Finder what) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(what));
      await tester.pump();
      return mouse;
    }

    final section = find.byKey(const ValueKey('section-terminals'));

    /// The owner's word of 2026-10-22: «все самостоятельные терминалы
    /// объединить в раздел, который также можно будет свободно перемещать».
    testWidgets('stand in a section of their own above the sessions, the one '
        'in the centre here', (tester) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(name: 'kj', cwd: '~/d/my', cwdBasename: 'my'),
          ],
        ),
      );
      controller
        ..reportTerminalRows(rows)
        ..showTerminal('t0000000b');
      await tester.pumpAndSettle();

      final first = find.byKey(const ValueKey('terminal-t0000000a'));
      final second = find.byKey(const ValueKey('terminal-t0000000b'));
      expect(_headings(tester).first, 'Terminals');
      expect(find.descendant(of: section, matching: first), findsOneWidget);
      expect(find.descendant(of: section, matching: second), findsOneWidget);
      expect(find.text('saqlume'), findsOneWidget);
      expect(find.text('flutter'), findsOneWidget);
      expect(
        tester.getTopLeft(first).dy,
        greaterThan(tester.getTopLeft(second).dy),
        reason: 'home first, whichever was opened first',
      );
      expect(
        tester.getTopLeft(find.text('kj')).dy,
        greaterThan(tester.getBottomLeft(first).dy),
      );
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      bool onItsOwnGround(String name) => tester
          .widgetList<HereRowGround>(
            find.ancestor(
              of: find.text(name),
              matching: find.byType(HereRowGround),
            ),
          )
          .any((box) => box.frame == hereFrame(theme));
      expect(onItsOwnGround('~'), isTrue);
      expect(onItsOwnGround('saqlume'), isFalse);

      controller.reportTerminalRows(const []);
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      expect(section, findsNothing);
    });

    testWidgets('the button beside «+» and «+» on the heading open one, a '
        'press shows it', (tester) async {
      final host = _RecordingHost();
      final controller = await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'kj')]),
        host: host,
      );
      controller.reportTerminalRows(rows);
      await tester.pumpAndSettle();

      final button = find.byKey(const Key('agents-new-terminal'));
      expect(tester.widget<BlockAction>(button).tooltip, 'New terminal (⌘T)');
      expect(
        tester.getTopRight(button).dx,
        lessThanOrEqualTo(
          tester.getTopLeft(find.byKey(const Key('agents-new-session'))).dx,
        ),
      );
      await tester.tap(button);
      await tester.tap(find.text('saqlume'));
      await tester.pumpAndSettle();
      await mouseOver(tester, _heading('Terminals'));
      final plus = find.byKey(const Key('section-new-terminal'));
      expect(tester.widget<BlockAction>(plus).tooltip, 'New terminal (⌘T)');
      await tester.tap(plus);
      await tester.pumpAndSettle();

      expect(host.terminalPresses, ['new', 'show t0000000a', 'new']);
      expect(host.consoles, isEmpty);
    });

    TerminalRow terminalIn(String id, String folder, [int? number]) => (
      id: id,
      name: number == null ? folder : '$folder $number',
      folder: folder,
      running: null,
      asleep: false,
      facts: null,
    );

    /// The terminals' rows from the top, by the folders they are named by.
    List<String> terminalOrder(WidgetTester tester, List<TerminalRow> rows) {
      final drawn = [
        for (final row in rows)
          (
            name: row.name,
            top: tester
                .getTopLeft(find.byKey(ValueKey('terminal-${row.id}')))
                .dy,
          ),
      ]..sort((a, b) => a.top.compareTo(b.top));
      return [for (final row in drawn) row.name];
    }

    // Task 522.
    testWidgets("one opened for a routine goes by its title, its folder on "
        'the card', (tester) async {
      final controller = await open(tester);
      controller.reportTerminalRows([
        (
          id: 't0000000a',
          name: 'Watch',
          folder: '~/development/my/saqlume',
          running: 'Watch',
          asleep: false,
          facts: null,
        ),
      ]);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('terminal-t0000000a'));
      expect(
        find.descendant(of: row, matching: find.text('Watch')),
        findsNWidgets(2),
      );
      await mouseOver(tester, row);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(TerminalHoverCard),
          matching: find.text('~/development/my/saqlume'),
        ),
        findsOneWidget,
      );
    });

    /// The owner's word of 2026-10-23: «сортируй терминалы в Терминалах
    /// по алфавиту и номеру, с учётом разделителей, так, чтобы /a-b
    /// не оказался раньше /a/b, и чтобы /a был выше /a/b. при переходе
    /// в другую папку, переноси ряд на своё новое место».
    testWidgets('stand by folder and number, and a row goes where its new '
        'folder puts it', (tester) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'kj')]),
      );
      final opened = [
        terminalIn('t0000000a', '~/a-b'),
        terminalIn('t0000000b', '~/a/b'),
        terminalIn('t0000000c', '~/a', 2),
        terminalIn('t0000000d', '~/a'),
      ];
      controller.reportTerminalRows(opened);
      await tester.pumpAndSettle();
      expect(terminalOrder(tester, opened), ['~/a', '~/a 2', '~/a/b', '~/a-b']);

      final moved = [
        for (final row in opened)
          row.id == 't0000000a' ? terminalIn('t0000000a', '~/a/a') : row,
      ];
      controller.reportTerminalRows(moved);
      await tester.pumpAndSettle();
      expect(terminalOrder(tester, moved), ['~/a', '~/a 2', '~/a/a', '~/a/b']);
    });

    /// The owner's word of 2026-10-23: «сделай значок в заголовке Терминалы
    /// сплошным».
    testWidgets('the heading wears the solid sign', (tester) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'kj')]),
      );
      controller.reportTerminalRows([terminalIn('t0000000a', '~/d/my')]);
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<AgentMark>(
              find.descendant(
                of: find.byKey(const ValueKey('section-heading-terminals')),
                matching: find.byType(AgentMark),
              ),
            )
            .sign,
        AgentSign.shellSolid,
      );
    });

    /// The owner's word of 2026-10-23, off the sheet of signs for it:
    /// «неработающий значок приглушённого цвета. работающий - сплошной
    /// значок с фонарём».
    testWidgets('a row running something wears the lit sign, one at its '
        'prompt a quiet outline', (tester) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'kj')]),
      );
      controller.reportTerminalRows(rows);
      await tester.pumpAndSettle();

      AgentMark markOf(String id) =>
          tester.widget<AgentMark>(find.byKey(Key('shell-$id')));
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      final idle = markOf('t0000000a');
      expect(idle.sign, AgentSign.shell);
      // The section's own grey, as no colour was given it.
      final tint = const SectionPaint(
        hue: SectionHue.grey,
        step: 0,
        byOwner: false,
      ).colour(theme.brightness);
      expect(
        idle.color,
        quietIn(theme, theme.textTheme.bodySmall, tint, further: true)!.color,
        reason: 'as a session mark that asks nothing',
      );
      final running = markOf('t0000000b');
      expect(running.sign, AgentSign.shellLit);
      expect(running.color, markMoving(theme.brightness));
      expect(running.accent, markLamp(theme.brightness));
    });

    testWidgets('the section moves among the folders and folds like them', (
      tester,
    ) async {
      helper
        ..reply('set_section_order', {})
        ..reply('set_panel_fold', {});
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(name: 'kj', cwd: '~/d/my', cwdBasename: 'my'),
          ],
        ),
      );
      controller.reportTerminalRows(rows);
      await tester.pumpAndSettle();
      expect(_headings(tester).first, 'Terminals');

      final mouse = await _carry(
        tester,
        _heading('Terminals'),
        tester
                .getRect(find.byKey(const ValueKey('section-folder:~/d/my')))
                .bottomCenter -
            const Offset(0, 3),
      );
      await mouse.up();
      await tester.pump();
      final request = helper.requests.lastWhere(
        (request) => request.type == 'set_section_order',
      );
      expect(request.payload, {
        'names': [agentsFolderFold('~/d/my'), agentsTerminalsFold],
      });

      await tester.tap(_heading('Terminals'));
      await tester.pump();
      expect(
        helper.requests
            .lastWhere((request) => request.type == 'set_panel_fold')
            .payload,
        {'name': agentsTerminalsFold, 'folded': true},
      );
    });

    testWidgets('folded, the section counts its terminals and shows none', (
      tester,
    ) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(name: 'kj')],
          settings: settingsJson(compactFolded: [agentsTerminalsFold]),
        ),
      );
      controller.reportTerminalRows(rows);
      await tester.pumpAndSettle();

      expect(_headings(tester).first, startsWith('Terminals'));
      expect(_headings(tester).first, contains('2'));
      expect(find.byKey(const ValueKey('terminal-t0000000a')), findsNothing);
    });

    /// The owner's word of 2026-10-22, «делай», on the card the agent offered:
    /// what the row cannot say, and its buttons along the edge with the bin.
    testWidgets('under the pointer a row is lit and opens its card, the bin '
        'among its buttons', (tester) async {
      final host = _RecordingHost();
      final controller = await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'kj')]),
        host: host,
        withCentre: true,
      );
      final now = DateTime.now();
      controller
        ..reportTerminalRows([
          (
            id: 't0000000a',
            name: '~/development/saqlume/lib',
            folder: '~/development/saqlume/lib',
            running: 'flutter test',
            asleep: false,
            facts: (
              project: 'saqlume',
              branch: 'main',
              shell: 'zsh',
              openedAt: now.subtract(const Duration(hours: 1)),
              runningSince: now.subtract(const Duration(minutes: 3)),
              last: (
                command: 'ls',
                status: 1,
                endedAt: now.subtract(const Duration(minutes: 5)),
              ),
              commands: 42,
            ),
          ),
          rows.last,
        ])
        ..showTerminal('t0000000a');
      await tester.pumpAndSettle();
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      final row = find.byKey(const ValueKey('terminal-t0000000a'));
      bool lit() => tester
          .widgetList<ColoredBox>(
            find.descendant(of: row, matching: find.byType(ColoredBox)),
          )
          .any((box) => box.color == theme.hoverColor);
      final card = find.byType(TerminalHoverCard);
      expect(lit(), isFalse);
      // The bin went from the row into the card.
      expect(find.byKey(const Key('terminal-close-t0000000a')), findsNothing);

      final mouse = await mouseOver(tester, row);
      expect(lit(), isTrue);
      expect(card, findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      final said = [
        for (final text in tester.widgetList<Text>(
          find.descendant(of: card, matching: find.byType(Text)),
        ))
          text.data ?? text.textSpan?.toPlainText() ?? '',
      ];
      expect(said, [
        '~/development/saqlume/lib',
        'zsh · project saqlume · branch main',
        'running flutter test for 3 min',
        startsWith('last: ls · exit code 1 · ended 5 min ago'),
        startsWith('opened 1 h ago'),
        "42 commands in the project's history",
      ]);
      AgentMark sign(String key) => tester.widget<AgentMark>(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(AgentMark),
        ),
      );
      expect(sign('terminal-beside-t0000000a').sign, AgentSign.plus);
      expect(sign('terminal-reveal-t0000000a').sign, AgentSign.finder);
      expect(sign('terminal-close-t0000000a').sign, AgentSign.bin);
      expect(sign('terminal-close-t0000000a').color, theme.colorScheme.error);

      // The pointer walks onto the card to press, as a hand does.
      for (final key in [
        'terminal-beside-t0000000a',
        'terminal-reveal-t0000000a',
      ]) {
        await mouse.moveTo(tester.getCenter(find.byKey(Key(key))));
        await tester.pump();
        await tester.tap(find.byKey(Key(key)));
        await tester.pump();
      }
      expect(host.terminalPresses, ['beside t0000000a', 'reveal t0000000a']);

      // A terminal with nothing known of it yet says only that it waits.
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('terminal-t0000000b'))),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<Text>(
              find.descendant(of: card, matching: find.byType(Text)),
            )
            .map((text) => text.data ?? text.textSpan?.toPlainText()),
        ['~', 'running flutter'],
      );

      await mouse.moveTo(tester.getCenter(find.text('kj')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byType(TerminalHoverCard), findsNothing);
      expect(lit(), isFalse);
    });

    testWidgets('the bin closes one that has run nothing at once and asks '
        'of one with output or a command running', (tester) async {
      final host = _RecordingHost()
        ..terminalBusy['t0000000b'] = ['flutter']
        ..terminalOutput.add('t0000000c');
      final controller = await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'kj')]),
        host: host,
        withCentre: true,
      );
      controller.reportTerminalRows([
        ...rows,
        (
          id: 't0000000c',
          name: '~/work',
          folder: '~/work',
          running: null,
          asleep: false,
          facts: null,
        ),
      ]);
      await tester.pumpAndSettle();
      final mouse = await mouseOver(tester, find.text('saqlume'));
      // The bin is in the card, which opens on the row under the pointer.
      Future<void> pressBin(String id, String name) async {
        await mouse.moveTo(tester.getCenter(find.text(name)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final bin = find.byKey(Key('terminal-close-$id'));
        await mouse.moveTo(tester.getCenter(bin));
        await tester.pump();
        await tester.tap(bin);
        await tester.pumpAndSettle();
      }

      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      await pressBin('t0000000a', 'saqlume');
      expect(find.byType(AlertDialog), findsNothing);
      expect(host.terminalPresses, ['close t0000000a']);

      // Its output alone: no command named, what goes said, the button red.
      await pressBin('t0000000c', '~/work');
      final dialog = find.byType(AlertDialog);
      Finder inDialog(String text) =>
          find.descendant(of: dialog, matching: find.text(text));
      expect(inDialog('Close the terminal ~/work?'), findsOneWidget);
      expect(
        inDialog('Everything it printed will be lost for good.'),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.textContaining('—')),
        findsNothing,
      );
      final close = find.ancestor(
        of: inDialog('Close terminal'),
        matching: find.byType(FilledButton),
      );
      expect(
        tester
            .widget<FilledButton>(close)
            .style
            ?.backgroundColor
            ?.resolve(const {}),
        theme.colorScheme.error,
      );
      await tester.tap(inDialog('Cancel'));
      await tester.pumpAndSettle();
      expect(host.terminalPresses, ['close t0000000a']);

      // A command running: named, and the output said after it.
      await pressBin('t0000000b', '~');
      expect(inDialog('Close the terminal ~?'), findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.textContaining('flutter')),
        findsOneWidget,
      );
      expect(
        inDialog('Everything it printed will be lost for good.'),
        findsOneWidget,
      );
      await tester.tap(inDialog('Close terminal'));
      await tester.pumpAndSettle();
      expect(host.terminalPresses, ['close t0000000a', 'close t0000000b']);
    });

    /// The owner's word of 2026-10-22: «хочу делать тихим неважную часть,
    /// а громким важную. определять мы можем по имеющемуся списку разделов».
    testWidgets('say loud the folder of the deepest section they stand in', (
      tester,
    ) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'a', name: 'a', cwd: '~/d'),
            agentSessionJson(id: 'b', name: 'b', cwd: '~/d/my/x'),
            agentSessionJson(id: 'c', name: 'c', cwd: '~/d/my/y'),
            agentSessionJson(id: 'd', name: 'd', cwd: '~/d/my/saq'),
            agentSessionJson(id: 'e', name: 'e', cwd: '~/d/my/saq'),
          ],
        ),
      );
      const folders = {
        't0000000a': '~/d',
        't0000000b': '~/d/my',
        't0000000c': '~/d/my/saq',
        't0000000d': '~/d/my/saq/lib',
        't0000000e': '~',
      };
      controller.reportTerminalRows([
        for (final MapEntry(key: id, value: folder) in folders.entries)
          (
            id: id,
            name: folder,
            folder: folder,
            running: null,
            asleep: false,
            facts: null,
          ),
      ]);
      await tester.pumpAndSettle();

      String loudOf(String id) {
        final text = tester.widget<RichText>(
          find
              .descendant(
                of: find.byKey(ValueKey('terminal-$id')),
                matching: find.byType(RichText),
              )
              .first,
        );
        final parts = (text.text as TextSpan).children!.first as TextSpan;
        final spans = parts.children!.cast<TextSpan>();
        expect(spans[0].style?.color, isNot(spans[1].style?.color));
        expect(spans[2].style?.color, spans[0].style?.color);
        return [spans[0].text, '[${spans[1].text}]', spans[2].text].join();
      }

      expect(loudOf('t0000000a'), '~/[d]');
      expect(loudOf('t0000000b'), '~/d/[my]');
      expect(loudOf('t0000000c'), '~/d/my/[saq]');
      expect(loudOf('t0000000d'), '~/d/my/[saq]/lib');
      expect(loudOf('t0000000e'), '[~]');
    });

    testWidgets('a long name is cut round the folder it is named by', (
      tester,
    ) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'a', name: 'a', cwd: '~/development/my/x'),
            agentSessionJson(id: 'b', name: 'b', cwd: '~/development/my/y'),
          ],
        ),
      );
      const long =
          '~/development/my/a-folder-with-a-long-name/and-another-one/the-end';
      controller.reportTerminalRows(const [
        (
          id: 't0000000a',
          name: long,
          folder: long,
          running: null,
          asleep: false,
          facts: null,
        ),
      ]);
      await tester.pumpAndSettle();

      final text = tester.widget<RichText>(
        find
            .descendant(
              of: find.byKey(const ValueKey('terminal-t0000000a')),
              matching: find.byType(RichText),
            )
            .first,
      );
      final shown = text.text.toPlainText();
      expect(shown, startsWith('…/my/'));
      expect(shown, endsWith('/the-end'));
      expect(shown, contains('…'));
      expect(shown.length, lessThan(long.length));
    });

    testWidgets('stand in every view of the block', (tester) async {
      // One he stopped watching, so that the control has something to put
      // away and is there.
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(name: 'kj'),
            agentSessionJson(id: 'q', name: 'quiet'),
          ],
          settings: settingsJson(mutedSessions: ['q']),
        ),
      );
      controller.reportTerminalRows(rows);
      await tester.pumpAndSettle();

      for (var press = 0; press < 2; press++) {
        expect(
          find.byKey(const ValueKey('terminal-t0000000a')),
          findsOneWidget,
          reason: 'view $press',
        );
        await tester.tap(find.byKey(const Key('agents-view')));
        await tester.pumpAndSettle();
      }
    });
  });

  /// The tooltip names the key as well: ⌘N lives in the File menu, and the
  /// owner who reaches for «+» learns it here.
  testWidgets('«+» names its key and stands after the view control', (
    tester,
  ) async {
    // One he stopped watching, so that the view control is there.
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(),
          agentSessionJson(id: 'q', name: 'quiet'),
        ],
        settings: settingsJson(mutedSessions: ['q']),
      ),
    );

    final plus = find.byKey(const Key('agents-new-session'));
    expect(tester.widget<BlockAction>(plus).tooltip, 'New session (⌘N)');
    expect(
      tester.getTopLeft(plus).dx,
      greaterThanOrEqualTo(
        tester.getTopRight(find.byKey(const Key('agents-view'))).dx,
      ),
    );
  });

  /// The frame of his row runs from edge to edge of the section the row
  /// stands in, two points short of either edge, round the whole row, mark
  /// and all: his words of 2026-10-14, «лента выделенного агента сейчас имеет
  /// внешние паддинги - убери их», and of 2026-10-21, «добавь тонкую 1pt
  /// обводку вокруг всего ряда». The full blue under it went by his word of
  /// 2026-11-09, «активную сессию в панели помечай только синим контуром.
  /// убери синий фон», and a faint one came back the same day: «добавь
  /// синего фону выделенной сессии». The name stays where the names of its
  /// neighbours are.
  testWidgets('his row stands in a frame on a faint blue of its own', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        ownerTerminal: 'ttys041',
        agents: [
          for (final (id, name, tty) in [
            ('a', 'here-one', 'ttys041'),
            ('b', 'other-one', 'ttys002'),
          ])
            agentSessionJson(
              id: id,
              name: name,
              tty: tty,
              cwd: '~/d/my',
              cwdBasename: 'my',
            ),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    final ground = find.ancestor(
      of: find.text('here-one'),
      matching: find.byWidgetPredicate(
        (widget) => widget is HereRowGround && widget.frame == hereFrame(theme),
      ),
    );
    expect(ground, findsOneWidget);
    final frameRect = tester.getRect(
      find
          .descendant(
            of: find.byKey(const ValueKey('section-folder:~/d/my')),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    // Not the full blue, which took a dark name to read on it: a faint one,
    // inside the frame and as round.
    final framed = tester.widget<HereRowGround>(ground);
    expect(
      find.descendant(
        of: ground,
        matching: find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == hereGround(theme),
        ),
      ),
      findsNothing,
    );
    final tint = find.descendant(
      of: ground,
      matching: find.byKey(const Key('here-tint')),
    );
    final tintDecoration =
        tester.widget<DecoratedBox>(tint).decoration as BoxDecoration;
    expect(tintDecoration.color, hereTint(theme));
    expect(hereTint(theme).a, lessThan(0.25));
    // The Agents block keeps its 0.16, the tracker's going to 0.08 (task
    // 301): the number itself, not the shared constant.
    expect(tintDecoration.color!.a, closeTo(0.16, 0.002));
    expect(framed.frame, hereFrame(theme));
    final line = tester.getRect(
      find.descendant(
        of: ground,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              (widget.decoration as BoxDecoration).border != null,
        ),
      ),
    );
    expect(line.left, frameRect.left + 2);
    expect(line.right, frameRect.right - 2);
    expect(tester.getRect(tint), line);
    // A point short of the row's bottom: «уменьши выделение снизу на 1pt».
    final row = tester.getRect(
      find.ancestor(of: ground, matching: find.byType(InkWell)).first,
    );
    expect(line.bottom, row.bottom - 1);
    expect(
      tester.getRect(find.text('here-one')).left,
      tester.getRect(find.text('other-one')).left,
    );
    expect(
      tester.getRect(find.text('here-one')).left - frameRect.left,
      greaterThan(4),
    );
  });

  /// The owner's word of 2026-11-09: «сейчас у первого блока в панели
  /// излишне большой отступ сверху». A block on its ground first stands as
  /// far from the top as from the side's edges, by his word of 2026-11-29,
  /// «сделай сверху и снизу отступ такой же, как с боков»; six points from
  /// the next.
  testWidgets('a first block on its ground stands as far from the top as '
      'from the sides', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            for (final id in ['processes', 'devices', 'agents'])
              compactBlockJson(id),
          ],
        ),
      ),
      side: WindowSide.right,
    );
    final standing = [
      for (final element
          in find.byKey(const ValueKey('block-ground')).evaluate())
        tester.getRect(find.byWidget(element.widget)),
    ]..sort((a, b) => a.top.compareTo(b.top));
    expect(standing.length, greaterThan(1));
    final panel = tester.getRect(find.byType(CompactPanel));
    expect(standing.first.left - panel.left, 4);
    expect(panel.right - standing.first.right, 4);
    expect(standing.first.top - panel.top, 4);
    expect(standing[1].top - standing.first.bottom, 6);
  });

  /// The owner's word of 2026-11-29, «всё равно есть пространство снизу»:
  /// nine points stood under a last block that filled the side, the room a
  /// scrolling side once ended in. As far from the bottom as from the sides:
  /// «сделай сверху и снизу отступ такой же, как с боков».
  testWidgets('a last block filling the side stands as far from the bottom '
      'as from the sides', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            for (final id in ['agents', 'devices', 'processes'])
              compactBlockJson(id),
          ],
        ),
        topConsumers: [
          for (var i = 0; i < 80; i++)
            topConsumerJson(programName: 'p$i', cpuCores: 0.5, pid: i + 1),
        ],
      ),
      side: WindowSide.right,
    );
    final standing = [
      for (final element
          in find.byKey(const ValueKey('block-ground')).evaluate())
        tester.getRect(find.byWidget(element.widget)),
    ]..sort((a, b) => a.top.compareTo(b.top));
    final panel = tester.getRect(find.byType(CompactPanel));
    expect(standing.last.left - panel.left, 4);
    expect(panel.bottom - standing.last.bottom, closeTo(4, 0.01));
  });

  /// The sections of the Agents block stand nearer the panel's edge than
  /// everything else, which stands eight — the block's own heading and its
  /// rows too. His word of 2026-10-14: «увеличь общие боковые паддинги везде,
  /// кроме разделов агентов». And six points are seen at either edge, by his
  /// word of 2026-10-21, «надо сделать и там, и там, чтобы визуально было
  /// 6 pt»: on the left side, six from the window's edge and five from the
  /// divider's line, which the side meets since 2026-11-09.
  testWidgets('the agents sections stand nearer the edge than the rest', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          for (final id in ['a', 'b'])
            agentSessionJson(
              id: id,
              name: '$id-one',
              cwd: '~/d/my',
              cwdBasename: 'my',
            ),
        ],
      ),
    );

    final frame = tester.getRect(
      find
          .descendant(
            of: find.byKey(const ValueKey('section-folder:~/d/my')),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect(frame.left, 6);
    expect(frame.right, 275);
    expect(tester.getRect(find.text('Agents')).left, 8);
    // The incidents head as every other block does, their sign first, since
    // they fold as a block of Health (2026-11-11).
    expect(
      tester.getRect(find.text('Alerts')).left,
      tester.getRect(find.text('Processes')).left,
    );
  });

  /// The owner's word of 2026-11-09: the rows hold still in the processes
  /// alone, and what keeps every block where it stands while the pointer is
  /// on the side is the side itself ([SideFit]), with no frost on the blocks
  /// that go on live.
  group('the side under the pointer', () {
    Map<String, Object?> standing({
      required List<Map<String, Object?>> processes,
      List<Map<String, Object?>> incidents = const [],
      List<String> blocks = const ['processes', 'agents'],
    }) => snapshotJson(
      settings: settingsJson(
        compactBlocks: [
          for (final id in blocks) compactBlockJson(id),
          compactBlockJson('machineLoad', shown: false),
        ],
      ),
      agents: [agentSessionJson(id: 'a', name: 'a-one')],
      incidents: incidents,
      topConsumers: processes,
    );

    Map<String, Object?> process(String name, int pid) => topConsumerJson(
      programName: name,
      cpuCores: 0.5,
      pid: pid,
      startedAt: fixedCapturedAt,
    );

    /// Every block of the side stands in it: «все блоки должно быть видно»
    /// (the owner, 2026-11-29).
    void allInSide(WidgetTester tester) {
      final side = find.byType(SideFit);
      final bottom = tester.getRect(side).bottom;
      for (final block
          in find
              .descendant(of: side, matching: find.byType(BlockFit))
              .evaluate()) {
        final box = block.renderObject! as RenderBox;
        final end = box.localToGlobal(Offset(0, box.size.height)).dy;
        expect(end, lessThanOrEqualTo(bottom + 0.5), reason: 'in the side');
      }
    }

    Future<TestGesture> onto(WidgetTester tester, String text) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text(text)));
      await tester.pumpAndSettle();
      return mouse;
    }

    // Task 427, the owner: «полная перестройка заново при любом изменении
    // размера - и верхние, и нижние. не ждать ухода указателя».
    testWidgets('the processes above going under the pointer on the agents '
        'move the agents up at once', (tester) async {
      final three = [process('aaa', 1), process('bbb', 2), process('ccc', 3)];
      await open(tester, snapshot: standing(processes: three));
      final mouse = await onto(tester, 'a-one');
      final row = tester.getRect(find.text('a-one'));
      expect(_heldProcesses, findsNothing, reason: 'no frost');

      helper.publish(standing(processes: [three.first]));
      await tester.pump();
      await tester.pump();

      expect(find.text('ccc'), findsNothing, reason: 'live');
      final moved = tester.getRect(find.text('a-one'));
      expect(moved.top, lessThan(row.top));

      await mouse.moveTo(const Offset(140, 879));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('a-one')), moved, reason: 'no wait');
    });

    testWidgets('alerts opening above the agents under the pointer move them '
        'down at once', (tester) async {
      Map<String, Object?> now({required bool second}) => standing(
        blocks: const ['alerts', 'agents'],
        processes: const [],
        incidents: [
          incidentJson(),
          if (second)
            incidentJson(
              id: 'incident-2',
              ruleId: 'host.swap_pressure',
              message: 'Swap is high.',
            ),
        ],
      );
      await open(tester, snapshot: now(second: false));
      final mouse = await onto(tester, 'a-one');
      final row = tester.getRect(find.text('a-one'));
      expect(
        find.descendant(of: find.byType(IncidentsBlock), matching: _held),
        findsNothing,
      );

      helper.publish(now(second: true));
      await tester.pump();
      await tester.pump();

      final moved = tester.getRect(find.text('a-one'));
      expect(moved.top, greaterThan(row.top));

      await mouse.moveTo(const Offset(140, 879));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('a-one')), moved, reason: 'no wait');
    });

    // What comes into a block shows at once, wherever the pointer is: over
    // it, on it or in the last block, every block staying in the side.
    for (final (on, blocks) in [
      ('a-one', const ['agents', 'alerts', 'processes']),
      ('No incidents', const ['agents', 'alerts', 'processes']),
      ('No incidents', const ['agents', 'processes', 'alerts']),
    ]) {
      testWidgets('alerts opening with the pointer on "$on", the blocks '
          '${blocks.join(', ')}, show at once, every block in the side', (
        tester,
      ) async {
        final many = [for (var i = 0; i < 40; i++) process('proc$i', 100 + i)];
        Map<String, Object?> now({required bool open}) => standing(
          blocks: blocks,
          processes: many,
          incidents: [
            if (open) ...[
              incidentJson(),
              incidentJson(
                id: 'incident-2',
                ruleId: 'host.swap_pressure',
                message: 'Swap is high.',
              ),
            ],
          ],
        );
        await open(tester, snapshot: now(open: false));
        // A side the processes fill: no air under them.
        tester.view.physicalSize = const Size(280, 380);
        await tester.pumpAndSettle();
        final mouse = await onto(tester, on);

        helper.publish(now(open: true));
        await tester.pump();
        await tester.pump();

        final row = find.byKey(const ValueKey('incident-row-incident-2'));
        expect(row.hitTestable(), findsOneWidget);
        allInSide(tester);
        final processes = tester.getRect(find.byType(ConsumersBlock));
        final alerts = tester.getRect(find.byType(IncidentsBlock));

        await mouse.moveTo(const Offset(140, 379));
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byType(ConsumersBlock)), processes);
        expect(tester.getRect(find.byType(IncidentsBlock)), alerts);
      });
    }

    /// Rests the pointer on [row] until its card opens, then moves it onto
    /// the card, level with the row.
    Future<TestGesture> ontoCard(
      WidgetTester tester,
      Finder row,
      Finder card,
    ) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget, reason: 'the card opened');
      await mouse.moveTo(
        Offset(tester.getRect(card).left + 20, tester.getCenter(row).dy),
      );
      await tester.pumpAndSettle();
      expect(card, findsOneWidget, reason: 'the pointer on the card');
      return mouse;
    }

    // Task 427: «Ряд сдвинулся — карточка переезжает вместе с ним».
    testWidgets('a card open over a row the side moves goes with the row', (
      tester,
    ) async {
      Map<String, Object?> now(int incidents) => standing(
        blocks: const ['alerts', 'agents'],
        processes: const [],
        incidents: [
          for (var i = 0; i < incidents; i++) incidentJson(id: 'incident-$i'),
        ],
      );
      await open(tester, snapshot: now(1));
      final row = find.descendant(
        of: find.byType(SideFit),
        matching: find.text('a-one'),
      );
      final card = find.byType(AgentHoverCard);
      await ontoCard(tester, row, card);
      final before = tester.getRect(row);
      final beside = tester.getTopLeft(card).dy - before.top;

      helper.publish(now(3));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      final after = tester.getRect(row);
      expect(after.top, greaterThan(before.top), reason: 'the row went down');
      expect(card, findsOneWidget);
      expect(
        tester.getTopLeft(card).dy - after.top,
        moreOrLessEquals(beside, epsilon: 0.5),
        reason: 'the card went with it',
      );
    });

    // «Ряд ушёл из виду, срезанный краем блока, — карточка закрывается».
    testWidgets('a card open over a row the side cuts away closes', (
      tester,
    ) async {
      Map<String, Object?> now(int agents) => snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            compactBlockJson('agents'),
            compactBlockJson('alerts'),
          ],
        ),
        agents: [
          for (var i = 0; i < agents; i++)
            agentSessionJson(id: 'a$i', name: 'agent $i'),
        ],
        incidents: [
          for (var i = 0; i < 20; i++) incidentJson(id: 'incident-$i'),
        ],
      );
      await open(tester, snapshot: now(1));
      tester.view.physicalSize = const Size(280, 420);
      await tester.pumpAndSettle();
      final block = tester.getRect(find.byType(IncidentsBlock));
      Finder row(int i) => find.byKey(ValueKey('incident-row-incident-$i'));
      // The lowest incident whose row stands whole in its block.
      final low = [for (var i = 0; i < 20; i++) row(i)].lastWhere(
        (row) =>
            row.evaluate().isNotEmpty &&
            tester.getRect(row).bottom < block.bottom - 4,
      );
      final card = find.byType(IncidentHoverCard);
      await ontoCard(tester, low, card);

      helper.publish(now(12));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      final cut = tester.getRect(find.byType(IncidentsBlock));
      expect(
        low.evaluate().isEmpty || tester.getRect(low).top >= cut.bottom,
        isTrue,
        reason: 'the row went out of sight',
      );
      expect(card, findsNothing);
    });

    Finder alertRow(int i) => find.byKey(ValueKey('incident-row-incident-$i'));
    Rect alertRows(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byType(IncidentsBlock),
            matching: find.byType(Scrollable),
          )
          .first,
    );

    // The review of task 427, round 1, finding 1: a list scrolled to its
    // end runs back to the new end as its block grows up, its rows standing
    // where they stood, and a card that went by its block's top stood over
    // the row above.
    testWidgets('a card over a row of a list scrolled to its end stays with '
        'the row as its block grows up', (tester) async {
      Map<String, Object?> now(int agents) => snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            compactBlockJson('agents'),
            compactBlockJson('alerts'),
            compactBlockJson('machineLoad', shown: false),
          ],
        ),
        agents: [
          for (var i = 0; i < agents; i++)
            agentSessionJson(id: 'a$i', name: 'agent $i'),
        ],
        incidents: [
          for (var i = 0; i < 20; i++) incidentJson(id: 'incident-$i'),
        ],
      );
      await open(tester, snapshot: now(4));
      tester.view.physicalSize = const Size(280, 420);
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(IncidentsBlock),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final rows = alertRows(tester);
      final row = [for (var i = 0; i < 20; i++) alertRow(i)].lastWhere(
        (row) =>
            row.evaluate().isNotEmpty &&
            tester.getRect(row).bottom <= rows.bottom + 0.5,
      );
      final card = find.byType(IncidentHoverCard);
      await ontoCard(tester, row, card);
      final beside = tester.getTopLeft(card).dy - tester.getRect(row).top;
      final blockTop = tester.getTopLeft(find.byType(IncidentsBlock)).dy;

      helper.publish(now(1));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(
        tester.getTopLeft(find.byType(IncidentsBlock)).dy,
        lessThan(blockTop),
        reason: 'the block grew up',
      );
      expect(card, findsOneWidget);
      expect(
        tester.getTopLeft(card).dy - tester.getRect(row).top,
        moreOrLessEquals(beside, epsilon: 0.5),
        reason: 'the card stayed with its row',
      );
    });

    // Round 1, finding 2: an incident coming in over the card's row moves
    // the row down within its block, the block's top standing still.
    testWidgets('a card over an incident goes down with it as a newer one '
        'comes in over it', (tester) async {
      final memory = incidentJson();
      final swap = incidentJson(
        id: 'incident-2',
        ruleId: 'host.swap_pressure',
        message: 'Swap is high.',
      );
      Map<String, Object?> now(List<Map<String, Object?>> incidents) =>
          standing(
            blocks: const ['alerts', 'agents'],
            processes: const [],
            incidents: incidents,
          );
      await open(tester, snapshot: now([memory]));
      final row = alertRow(1);
      final card = find.byType(IncidentHoverCard);
      await ontoCard(tester, row, card);
      final before = tester.getRect(row);
      final beside = tester.getTopLeft(card).dy - before.top;

      helper.publish(now([swap, memory]));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(tester.getRect(row).top, greaterThan(before.top));
      expect(card, findsOneWidget);
      expect(
        tester.getTopLeft(card).dy - tester.getRect(row).top,
        moreOrLessEquals(beside, epsilon: 0.5),
        reason: 'the card went down with its row',
      );
    });

    Map<String, Object?> agentsOver(int agents) => snapshotJson(
      settings: settingsJson(
        compactBlocks: [
          compactBlockJson('agents'),
          compactBlockJson('alerts'),
          for (final kind in CompactBlockKind.values)
            if (kind != CompactBlockKind.agents &&
                kind != CompactBlockKind.alerts)
              compactBlockJson(kind.name, shown: false),
        ],
      ),
      agents: [
        for (var i = 0; i < agents; i++)
          agentSessionJson(id: 'a$i', name: 'agent $i'),
      ],
      incidents: [for (var i = 0; i < 20; i++) incidentJson(id: 'incident-$i')],
    );

    /// Rests the pointer on [row] at [y] until its card opens, then moves it
    /// onto the card at the same height.
    Future<void> ontoCardAt(WidgetTester tester, Finder card, double y) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(Offset(20, y));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget, reason: 'the card opened');
      await mouse.moveTo(Offset(tester.getRect(card).left + 20, y));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget, reason: 'the pointer on the card');
    }

    // Round 1, finding 3: a card opened on a row cut more than half away
    // found no block by the row's centre, and stood open over the row once
    // it was out of sight.
    testWidgets('a card opened on a row cut more than half away closes as '
        'the row goes', (tester) async {
      await open(tester, snapshot: agentsOver(1));
      final block = find.byType(IncidentsBlock);
      // A height where the last row shown has less than half of it in
      // sight, and some.
      Finder? cut;
      for (var height = 400.0; height < 440 && cut == null; height++) {
        tester.view.physicalSize = Size(280, height);
        await tester.pumpAndSettle();
        final rows = alertRows(tester);
        for (var i = 0; i < 20 && cut == null; i++) {
          final rect = tester.getRect(alertRow(i));
          if (rows.bottom - rect.top >= 3 &&
              rect.center.dy > tester.getRect(block).bottom) {
            cut = alertRow(i);
          }
        }
      }
      final row = cut!;
      final card = find.byType(IncidentHoverCard);
      await ontoCardAt(tester, card, tester.getRect(row).top + 1.5);

      helper.publish(agentsOver(2));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(
        tester.getRect(row).top,
        greaterThanOrEqualTo(alertRows(tester).bottom),
        reason: 'the row out of sight',
      );
      expect(card, findsNothing);
    });

    // Round 1, finding 4: a card whose row went into the room under its
    // list was measured by the block's outer edge and stood open.
    testWidgets('a card closes as its row goes into the room under its '
        'list', (tester) async {
      await open(tester, snapshot: agentsOver(1));
      final block = find.byType(IncidentsBlock);
      // A height where two agents more move a row shown whole into the room
      // between the end of the list and the end of its block.
      Finder? row;
      for (var height = 400.0; height < 440 && row == null; height += 0.5) {
        tester.view.physicalSize = Size(280, height);
        helper.publish(agentsOver(1));
        await tester.pumpAndSettle();
        final rows = alertRows(tester);
        final whole = [
          for (var i = 0; i < 20; i++)
            if (tester.getRect(alertRow(i)).bottom <= rows.bottom) i,
        ];
        helper.publish(agentsOver(3));
        await tester.pumpAndSettle();
        final list = alertRows(tester);
        final end = tester.getRect(block).bottom;
        for (final i in whole) {
          final top = tester.getRect(alertRow(i)).top;
          if (top > list.bottom + 0.2 && top < end - 0.2) row = alertRow(i);
        }
      }
      expect(row, isNotNull, reason: 'a height found');
      helper.publish(agentsOver(1));
      await tester.pumpAndSettle();
      final card = find.byType(IncidentHoverCard);
      await ontoCardAt(tester, card, tester.getCenter(row!).dy);

      helper.publish(agentsOver(3));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      final rows = alertRows(tester);
      expect(tester.getRect(row).top, greaterThan(rows.bottom));
      expect(
        tester.getRect(row).top,
        lessThan(tester.getRect(block).bottom),
        reason: 'in the room under the list',
      );
      expect(card, findsNothing);
    });

    testWidgets('a process starting while the pointer is on the processes '
        'grows them none: their rows hold still', (tester) async {
      final many = [for (var i = 0; i < 40; i++) process('proc$i', 100 + i)];
      Map<String, Object?> now(List<Map<String, Object?>> processes) =>
          standing(
            blocks: const ['agents', 'processes', 'alerts'],
            processes: processes,
            incidents: [incidentJson()],
          );
      await open(tester, snapshot: now(many.sublist(0, 2)));
      final processes = find.byType(ConsumersBlock);
      final alerts = find.byType(IncidentsBlock);
      final before = tester.getRect(processes);
      final under = tester.getRect(alerts);
      await onto(tester, 'proc0');

      helper.publish(now(many));
      await tester.pump();
      await tester.pump();

      expect(tester.getRect(processes), before);
      expect(tester.getRect(alerts), under);
    });

    testWidgets('the alerts are live under the pointer: one that opens stands '
        'first, one that closes goes', (tester) async {
      final memory = incidentJson();
      final swap = incidentJson(
        id: 'incident-2',
        ruleId: 'host.swap_pressure',
        message: 'Swap is high.',
      );
      Map<String, Object?> now(List<Map<String, Object?>> incidents) =>
          standing(
            blocks: const ['alerts', 'agents'],
            processes: const [],
            incidents: incidents,
          );
      await open(tester, snapshot: now([memory]));
      final row = find.byKey(const ValueKey('incident-row-incident-1'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pumpAndSettle();
      final standingAt = tester.getRect(row);
      expect(
        find.descendant(of: find.byType(IncidentsBlock), matching: _held),
        findsNothing,
      );

      helper.publish(now([swap, memory]));
      await tester.pumpAndSettle();

      final newcomer = find.byKey(const ValueKey('incident-row-incident-2'));
      expect(tester.getRect(newcomer).top, standingAt.top);

      helper.publish(now([swap]));
      await tester.pumpAndSettle();

      expect(row, findsNothing);
    });

    /// The owner's word of 2026-11-12: «при открытии панель ToDo как будто
    /// зависает и ничего не показывает, пока я не наведусь на неё мышкой».
    /// The window started on Health a beat before his tab came, the pointer
    /// stood on the alerts, and a region that leaves the tree is never told
    /// the pointer left it: the side went on holding for a block it no
    /// longer had, every block of the tab at the height it had before.
    // The owner, 2026-11-30: «если нажать на блок с основной веткой, он не
    // раскрывается, пока я не уйду за пределы блока. а при закрытии блока -
    // второй блок не меняет свой размер, пока я не уйду за пределы блока».
    testWidgets('a block folded or opened under the pointer lets the side go '
        'at once', (tester) async {
      helper.reply('set_panel_fold', {});
      await open(
        tester,
        snapshot: standing(
          blocks: const ['processes', 'alerts'],
          processes: [process('aaa', 1), process('bbb', 2)],
          incidents: [
            for (var i = 0; i < 20; i++) incidentJson(id: 'incident-$i'),
          ],
        ),
      );
      tester.view.physicalSize = const Size(280, 420);
      await tester.pumpAndSettle();
      final alerts = find.byType(IncidentsBlock);
      final fold = find.descendant(
        of: find
            .ancestor(
              of: find.text('Processes'),
              matching: find.byType(CompactBlock),
            )
            .first,
        matching: find.byKey(const ValueKey('block-fold')),
      );
      final mouse = await onto(tester, 'Processes');
      final before = tester.getSize(alerts).height;

      await tester.tap(fold);
      await tester.pump();
      await tester.pump();
      expect(find.text('aaa'), findsNothing);
      final grown = tester.getSize(alerts).height;
      expect(grown, greaterThan(before), reason: 'took the room at once');

      // The pointer moves, the side holds again; the block opened under it
      // shows its rows at once, the incidents giving them their room.
      await mouse.moveTo(
        tester.getCenter(find.text('Processes')) + const Offset(1, 0),
      );
      await tester.pump();
      await tester.tap(fold);
      await tester.pump();
      await tester.pump();
      expect(find.text('aaa').hitTestable(), findsOneWidget);
      expect(tester.getSize(alerts).height, lessThan(grown));
    });

    // The owner, task 325: «блоки делят место между собой. блок
    // пириодических задач меньше, и он занял весь свой размер. но при
    // раскрытии задач на паузе, он не увеличился».
    testWidgets('a group unfolded inside a block under the pointer lets the '
        'side go at once (task 325)', (tester) async {
      final root = Directory.systemTemp.createTempSync('panel_periodic');
      addTearDown(() => root.deleteSync(recursive: true));
      final project = root.resolveSymbolicLinksSync();
      Directory('$project/.git').createSync();
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      final list = {
        'project': project,
        'exists': true,
        'revision': 1,
        'items': <Object?>[],
        'aliases': <String, Object?>{},
        'notes': null,
      };
      helper.reply('tracker_list', list);
      final shownProject = ShownProject();
      Map<String, Object?> routine(int number, String status) => {
        'project': project,
        'key': 'p$number',
        'title': 'Periodic $number',
        'status': status,
        'runner': 'command',
        'rule': 'every 30m',
      };
      await open(
        tester,
        tracker: TrackerBook.new,
        shownProject: shownProject,
        snapshot: {
          ...snapshotJson(
            settings: settingsJson(
              compactBlocks: [
                for (final kind in CompactBlockKind.values)
                  compactBlockJson(
                    kind.name,
                    shown:
                        kind == CompactBlockKind.trackerRoutine ||
                        kind == CompactBlockKind.processes,
                  ),
              ],
            ),
            topConsumers: [
              for (var i = 0; i < 30; i++) process('p$i', 100 + i),
            ],
          ),
          'routine_tasks': [
            routine(1, 'open'),
            for (var number = 2; number < 8; number++)
              routine(number, 'paused'),
          ],
        },
      );
      tester.view.physicalSize = const Size(280, 420);
      shownProject.show(project);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      final group = find.byKey(
        const ValueKey('tracker-routine-paused-periodic'),
      );
      expect(group, findsOneWidget);
      final routineBlock = find.byType(TrackerRoutineBlock);
      final processes = find.byKey(const ValueKey(CompactBlockKind.processes));
      await onto(tester, 'Periodic 1');
      final before = tester.getSize(routineBlock).height;
      final processesBefore = tester.getSize(processes).height;

      await tester.tap(group);
      await tester.pump();
      await tester.pump();

      expect(
        tester.getSize(routineBlock).height,
        greaterThan(before),
        reason: 'took the room the paused ones need at once',
      );
      expect(tester.getSize(processes).height, lessThan(processesBefore));
      expect(find.text('Periodic 7'), findsOneWidget);
    });

    // Offer 4 of task 325, task 339: the folds of an epic in the Backlog and
    // In progress held the block as the paused group did, the rows unfolded
    // cut under its edge until the pointer left the panel.
    for (final kind in [
      CompactBlockKind.trackerBacklog,
      CompactBlockKind.trackerWorking,
    ]) {
      for (final fold in ['epic', 'working', 'pending', 'closed']) {
        testWidgets('unfolding the $fold fold of an epic in ${kind.name} '
            'under the pointer lets the side go at once (task 339)', (
          tester,
        ) async {
          final root = Directory.systemTemp.createTempSync('panel_epic');
          addTearDown(() => root.deleteSync(recursive: true));
          final project = root.resolveSymbolicLinksSync();
          Directory('$project/.git').createSync();
          Directory('$project/.saqlume/tracker').createSync(recursive: true);
          Map<String, Object?> item(
            int number, {
            String? status,
            bool epic = false,
          }) => {
            'number': number,
            'folder': epic ? '$number-epic' : '1-epic/$number-task',
            'is_epic': epic,
            'epic': epic ? null : 1,
            'title': epic ? 'Storage' : 'Task $number',
            'status': status,
            'order': number * 1024,
            'created': '2026-11-19 10:00',
            'closed': status == 'done' ? '2026-11-19 11:00' : null,
            'entries': 0,
            'images': 0,
            'header_broken': false,
            'duplicate': false,
            'type': 'feature',
            // Led, the epic stands in In progress, out of the Backlog.
            if (epic && kind == CompactBlockKind.trackerWorking)
              'session': 'claude b',
          };
          helper.reply('tracker_list', {
            'project': project,
            'exists': true,
            'revision': 1,
            'items': [
              item(1, epic: true),
              for (var number = 2; number < 8; number++)
                item(
                  number,
                  status: switch (fold) {
                    'pending' => 'open',
                    'closed' => 'done',
                    _ => 'working',
                  },
                ),
            ],
            'aliases': <String, Object?>{},
            'notes': null,
          });
          final shownProject = ShownProject();
          await open(
            tester,
            tracker: TrackerBook.new,
            shownProject: shownProject,
            snapshot: snapshotJson(
              settings: settingsJson(
                compactBlocks: [
                  for (final shown in CompactBlockKind.values)
                    compactBlockJson(
                      shown.name,
                      shown:
                          shown == kind || shown == CompactBlockKind.processes,
                    ),
                ],
              ),
              topConsumers: [
                for (var i = 0; i < 30; i++) process('p$i', 100 + i),
              ],
            ),
          );
          tester.view.physicalSize = const Size(280, 420);
          shownProject.show(project);
          await tester.runAsync(pumpEventQueue);
          await tester.pumpAndSettle();
          final press = find.byKey(
            ValueKey(switch (fold) {
              'epic' => 'tracker-fold-1-epic',
              'closed' => 'tracker-closed-fold-1-epic',
              _ => 'tracker-group-fold-$fold-1-epic',
            }),
          );
          expect(press, findsOneWidget);
          // Folded first, by a touch that stands on nothing: the epic, its
          // group of tasks open, is shown at first.
          if (fold == 'epic') {
            await tester.tap(
              find.byKey(const ValueKey('tracker-group-fold-working-1-epic')),
            );
            await tester.pumpAndSettle();
            await tester.tap(press);
            await tester.pumpAndSettle();
          }
          expect(find.text('Task 7'), findsNothing);
          final block = find.byKey(ValueKey(kind));
          final processes = find.byKey(
            const ValueKey(CompactBlockKind.processes),
          );
          await onto(tester, 'Storage');
          final before = tester.getSize(block).height;
          final processesBefore = tester.getSize(processes).height;

          await tester.tap(press);
          await tester.pump();
          await tester.pump();

          expect(
            tester.getSize(block).height,
            greaterThan(before),
            reason: 'took the room the rows unfolded need at once',
          );
          expect(tester.getSize(processes).height, lessThan(processesBefore));
          expect(find.text('Task 7'), findsOneWidget);
        });
      }
    }

    /// A side of the tracker's block [kind] alone over a project whose list
    /// at each revision is [items]; [to] takes it to a revision, as the
    /// helper's snapshot names one.
    Future<
      ({
        Future<void> Function(int revision) to,
        Finder Function(String title) row,
      })
    >
    trackerSide(
      WidgetTester tester,
      CompactBlockKind kind,
      List<Map<String, Object?>> Function(int revision) items, {
      double height = 420,
    }) async {
      final root = Directory.systemTemp.createTempSync('panel_tracker_card');
      addTearDown(() => root.deleteSync(recursive: true));
      final project = root.resolveSymbolicLinksSync();
      Directory('$project/.git').createSync();
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      Map<String, Object?> listed(int revision) => {
        'project': project,
        'exists': true,
        'revision': revision,
        'archive': {
          'version': 'v1',
          'writable': true,
          'epics': <String, Object?>{},
        },
        'workflow': {
          'origin': 'standard',
          'problems': <Object?>[],
          'releases': true,
          'cycles': {
            'task': [
              {'id': 'build', 'name': 'Build', 'gate': false},
              {'id': 'review', 'name': 'Review', 'gate': false},
            ],
            'epic': [
              {'id': 'plan', 'name': 'Plan', 'gate': true},
            ],
            'release': [
              {'id': 'changes', 'name': 'Changes', 'gate': false},
            ],
          },
        },
        'items': items(revision),
        'aliases': <String, Object?>{},
        'notes': null,
      };
      Map<String, Object?> now(int revision) =>
          snapshotJson(
              settings: settingsJson(
                compactBlocks: [
                  compactBlockJson(kind.name),
                  for (final other in CompactBlockKind.values)
                    if (other != kind)
                      compactBlockJson(other.name, shown: false),
                ],
              ),
            )
            ..['trackers'] = [
              {'project': project, 'revision': revision},
            ];
      helper.reply('tracker_list', listed(1));
      final shownProject = ShownProject();
      await open(
        tester,
        tracker: TrackerBook.new,
        shownProject: shownProject,
        snapshot: now(1),
      );
      tester.view.physicalSize = Size(280, height);
      shownProject.show(project);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      Future<void> to(int revision) async {
        helper.reply('tracker_list', listed(revision));
        helper.publish(now(revision));
        await tester.runAsync(pumpEventQueue);
        await tester.pump();
        await tester.pump();
        await tester.pump();
      }

      Finder row(String title) =>
          find.descendant(of: find.byType(SideFit), matching: find.text(title));
      return (to: to, row: row);
    }

    Map<String, Object?> trackerItem(
      int number,
      String title, {
      String? status = 'open',
      bool isEpic = false,
      bool isRelease = false,
      int? epic,
      int? order,
      Map<String, Object?>? reviewRun,
    }) => {
      'number': number,
      'folder': '$number-item',
      'is_epic': isEpic,
      if (isRelease) 'is_release': true,
      'epic': epic,
      'title': title,
      'status': status,
      'order': order ?? number * 1024,
      'created': '2026-11-19 10:00',
      'closed': null,
      'entries': 0,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
      'type': isEpic || isRelease ? null : 'feature',
      if (reviewRun != null) ...{
        'stage': 'review',
        'entered': ['build', 'review'],
        'review_run': reviewRun,
      },
    };

    // Round 3 of the review of task 427, finding 1: an epic gone from between
    // loose tasks joins their two lists into one, the task after it is built
    // anew in the other list, and the card went on standing where the task
    // had stood.
    testWidgets('a card over a task goes up with it as the epic over it '
        'goes', (tester) async {
      final side = await trackerSide(
        tester,
        CompactBlockKind.trackerBacklog,
        (revision) => [
          trackerItem(1, 'Task one'),
          if (revision == 1) ...[
            trackerItem(2, 'The epic', isEpic: true),
            trackerItem(3, 'Its task', epic: 2),
          ],
          for (var number = 4; number < 8; number++)
            trackerItem(number, 'Task $number'),
        ],
      );
      final card = find.byType(TrackerTaskCard);
      await ontoCard(tester, side.row('Task 4'), card);
      final before = tester.getRect(side.row('Task 4'));
      final beside = tester.getTopLeft(card).dy - before.top;

      await side.to(2);

      expect(side.row('The epic'), findsNothing, reason: 'gone');
      expect(tester.getRect(side.row('Task 4')).top, lessThan(before.top));
      expect(card, findsOneWidget);
      expect(
        tester.getTopLeft(card).dy - tester.getRect(side.row('Task 4')).top,
        moreOrLessEquals(beside, epsilon: 0.5),
        reason: 'the card went up with its task',
      );
    });

    // Round 3, finding 2: a release's row was matched by its place, and the
    // card of the second, the first closed, stood over the third.
    testWidgets('a card over a release goes up with it as the release over '
        'it closes', (tester) async {
      final side = await trackerSide(
        tester,
        CompactBlockKind.trackerReleases,
        (revision) => [
          if (revision == 1)
            trackerItem(40, 'Release A', status: null, isRelease: true),
          trackerItem(41, 'Release B', status: null, isRelease: true),
          trackerItem(42, 'Release C', status: null, isRelease: true),
        ],
      );
      final card = find.byType(TrackerReleaseCard);
      await ontoCard(tester, side.row('Release B'), card);
      final before = tester.getRect(side.row('Release B'));
      final beside = tester.getTopLeft(card).dy - before.top;

      await side.to(2);

      expect(side.row('Release A'), findsNothing, reason: 'closed');
      expect(tester.getRect(side.row('Release B')).top, lessThan(before.top));
      expect(card, findsOneWidget);
      expect(
        tester.getTopLeft(card).dy - tester.getRect(side.row('Release B')).top,
        moreOrLessEquals(beside, epsilon: 0.5),
        reason: 'the card went up with its release',
      );
    });

    // Round 3, finding 3: the row was measured by its height as the card
    // opened, and a row cut at the top that lost its line of review, out of
    // sight now, still had its card open.
    testWidgets('a card over a row cut at the top closes as the row loses a '
        'line and goes out of sight', (tester) async {
      const run = {
        'id': 'r1',
        'stage': 'review',
        'brief': 2,
        'since': '2026-12-17T15:40:00+05:00',
        'phase': 'reviewer',
        'agent': {'vendor': 'codex'},
      };
      final side = await trackerSide(
        tester,
        CompactBlockKind.trackerWorking,
        (revision) => [
          for (var number = 1; number < 60; number++)
            trackerItem(
              number,
              'Task $number',
              status: 'working',
              reviewRun: number == 3 && revision == 1 ? run : null,
            ),
        ],
      );
      final line = find.byKey(const ValueKey('tracker-review-row-3'));
      expect(line, findsOneWidget);
      final list = find.descendant(
        of: find.byKey(const ValueKey(CompactBlockKind.trackerWorking)),
        matching: find.byType(Scrollable),
      );
      final window = tester.getRect(list.first);
      final position = tester.state<ScrollableState>(list.first).position;
      // Task 3 runs off the top but for its line of review, and less.
      final bottom = tester.getRect(line).bottom;
      position.jumpTo(position.pixels + bottom - window.top - 3);
      await tester.pumpAndSettle();
      expect(tester.getRect(line).bottom, moreOrLessEquals(window.top + 3));
      final card = find.byType(TrackerTaskCard);
      await ontoCardAt(tester, card, window.top + 1.5);
      expect(
        find.descendant(of: card, matching: find.text('Task 3')),
        findsOneWidget,
      );

      await side.to(2);

      expect(line, findsNothing, reason: 'the review is over');
      expect(card, findsNothing, reason: 'its row is out of sight');
    });

    // The review of task 427, round 2: the rows of the lazy window were
    // built by their place, and a task going from over the card's row left
    // the card standing over the task that came up into the place.
    testWidgets('a card over a task goes up with it as a task over it goes '
        'from the list', (tester) async {
      final root = Directory.systemTemp.createTempSync('panel_card_task');
      addTearDown(() => root.deleteSync(recursive: true));
      final project = root.resolveSymbolicLinksSync();
      Directory('$project/.git').createSync();
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      Map<String, Object?> item(int number, String status) => {
        'number': number,
        'folder': '$number-task',
        'is_epic': false,
        'epic': null,
        'title': 'Task $number',
        'status': status,
        'order': number * 1024,
        'created': '2026-11-19 10:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
        'type': 'feature',
      };
      Map<String, Object?> listed(int revision) => {
        'project': project,
        'exists': true,
        'revision': revision,
        'items': [
          for (var number = 1; number < 8; number++)
            item(number, number == 2 && revision > 1 ? 'working' : 'open'),
        ],
        'aliases': <String, Object?>{},
        'notes': null,
      };
      Map<String, Object?> now(int revision) =>
          snapshotJson(
              settings: settingsJson(
                compactBlocks: [
                  compactBlockJson(CompactBlockKind.trackerBacklog.name),
                  for (final kind in CompactBlockKind.values)
                    if (kind != CompactBlockKind.trackerBacklog)
                      compactBlockJson(kind.name, shown: false),
                ],
              ),
            )
            ..['trackers'] = [
              {'project': project, 'revision': revision},
            ];
      helper.reply('tracker_list', listed(1));
      final shownProject = ShownProject();
      await open(
        tester,
        tracker: TrackerBook.new,
        shownProject: shownProject,
        snapshot: now(1),
      );
      tester.view.physicalSize = const Size(280, 420);
      shownProject.show(project);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      Finder task(int number) => find.descendant(
        of: find.byType(SideFit),
        matching: find.text('Task $number'),
      );
      final card = find.byType(TrackerTaskCard);
      await ontoCard(tester, task(3), card);
      final before = tester.getRect(task(3));
      final beside = tester.getTopLeft(card).dy - before.top;

      helper.reply('tracker_list', listed(2));
      helper.publish(now(2));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(task(2), findsNothing, reason: 'gone from the list');
      expect(tester.getRect(task(3)).top, lessThan(before.top));
      expect(card, findsOneWidget);
      expect(
        tester.getTopLeft(card).dy - tester.getRect(task(3)).top,
        moreOrLessEquals(beside, epsilon: 0.5),
        reason: 'the card went up with its task',
      );
    });

    // The owner on the trial of task 427, 2026-12-21: «не сжимается при
    // уменьшении - нажал на "Только ждущие тебя"», and then «полная
    // перестройка заново при любом изменении размера - и верхние, и нижние.
    // не ждать ухода указателя».
    testWidgets('the side lays itself out anew at once as a block under the '
        'pointer shrinks and grows back: nothing waits for the pointer to go '
        '(task 427)', (tester) async {
      final root = Directory.systemTemp.createTempSync('panel_waiting');
      addTearDown(() => root.deleteSync(recursive: true));
      final project = root.resolveSymbolicLinksSync();
      Directory('$project/.git').createSync();
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      Map<String, Object?> item(int number, String status) => {
        'number': number,
        'folder': '$number-task',
        'is_epic': false,
        'epic': null,
        'title': 'Task $number',
        'status': status,
        'order': number * 1024,
        'created': '2026-11-19 10:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'duplicate': false,
        'type': 'feature',
      };
      helper.reply('tracker_list', {
        'project': project,
        'exists': true,
        'revision': 1,
        'items': [
          item(1, 'review'),
          for (var number = 2; number < 14; number++) item(number, 'working'),
        ],
        'aliases': <String, Object?>{},
        'notes': null,
      });
      final shownProject = ShownProject();
      await open(
        tester,
        tracker: TrackerBook.new,
        shownProject: shownProject,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              compactBlockJson(CompactBlockKind.trackerWorking.name),
              compactBlockJson(CompactBlockKind.processes.name),
              for (final kind in CompactBlockKind.values)
                if (kind != CompactBlockKind.trackerWorking &&
                    kind != CompactBlockKind.processes)
                  compactBlockJson(kind.name, shown: false),
            ],
          ),
          topConsumers: [for (var i = 0; i < 30; i++) process('p$i', 100 + i)],
        ),
      );
      tester.view.physicalSize = const Size(280, 420);
      shownProject.show(project);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      final working = find.byKey(
        const ValueKey(CompactBlockKind.trackerWorking),
      );
      final processes = find.byKey(const ValueKey(CompactBlockKind.processes));
      expect(
        tester.getTopLeft(working).dy,
        lessThan(tester.getTopLeft(processes).dy),
        reason: 'In progress over the processes',
      );
      List<Rect> side() => [tester.getRect(working), tester.getRect(processes)];
      final before = side();
      // On the heading's words, away from its button and any row's card.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getTopLeft(working) + const Offset(60, 10));
      await tester.pumpAndSettle();
      expect(side(), before, reason: 'the pointer alone moves nothing');
      final window = tester
          .widget<TrackerWorkingBlock>(find.byType(TrackerWorkingBlock))
          .window;

      window.setTrackerWaitingOnly(true);
      await tester.pump();
      await tester.pump();
      expect(find.text('Task 2'), findsNothing);
      final shrunk = side();
      expect(shrunk.first.height, lessThan(before.first.height));
      expect(
        shrunk.last.height,
        greaterThan(before.last.height),
        reason: 'the processes took the room at once',
      );

      window.setTrackerWaitingOnly(false);
      await tester.pump();
      await tester.pump();
      expect(find.text('Task 2'), findsOneWidget);
      expect(side(), before, reason: 'back as it stood');

      window.setTrackerWaitingOnly(true);
      await tester.pump();
      await tester.pump();
      await mouse.moveTo(const Offset(270, 415));
      await tester.pumpAndSettle();
      await mouse.removePointer();
      await tester.pumpAndSettle();
      expect(side(), shrunk, reason: 'the pointer gone, nothing moves');
      window.setTrackerWaitingOnly(false);
      await tester.pumpAndSettle();
    });

    // The owner, 2026-12-19: «блок выпуска не расширяется, когда
    // увеличивается его содержимое, если пространство панели занято другими
    // блоками». The tick of the Releases lets the side go as the paused
    // group's fold does (task 325), pressed by the mouse or by a key, and
    // the closed releases read after the press find it let go.
    for (final (how, byKey, late) in [
      ('of the mouse', false, false),
      ('of a key', true, false),
      ('read after the press', false, true),
    ]) {
      testWidgets('the tick of the Releases under the pointer lets the side '
          'go at once: the closed releases shown $how', (tester) async {
        final root = Directory.systemTemp.createTempSync('panel_releases');
        addTearDown(() => root.deleteSync(recursive: true));
        final project = root.resolveSymbolicLinksSync();
        Directory('$project/.git').createSync();
        Directory('$project/.saqlume/tracker').createSync(recursive: true);
        if (late) helper.hold('tracker_archive');
        helper
          ..reply('tracker_list', {
            'project': project,
            'exists': true,
            'revision': 1,
            'archive': {
              'version': 'v1',
              'writable': true,
              'epics': <String, Object?>{},
            },
            'workflow': {
              'origin': 'standard',
              'problems': <Object?>[],
              'releases': true,
              'cycles': {
                'task': [
                  {'id': 'build', 'name': 'Build', 'gate': false},
                ],
                'epic': [
                  {'id': 'plan', 'name': 'Plan', 'gate': true},
                ],
                'release': [
                  {'id': 'changes', 'name': 'Changes', 'gate': false},
                ],
              },
            },
            'items': [
              {
                'number': 40,
                'folder': '40-release',
                'is_epic': false,
                'is_release': true,
                'epic': null,
                'title': 'Next',
                'status': null,
                'order': 1024,
                'created': '2026-11-19 10:00',
                'closed': null,
                'entries': 0,
                'images': 0,
                'header_broken': false,
                'duplicate': false,
                'type': null,
              },
            ],
            'aliases': <String, Object?>{},
            'notes': null,
          })
          ..reply('tracker_archive', {
            'version': 'v1',
            'rows': [
              for (var number = 1; number < 9; number++)
                {
                  'number': number,
                  'kind': 'release',
                  'status': null,
                  'title': 'Old $number',
                  'epic': null,
                  'path': '$number-release',
                  'created': '2026-11-01T10:00:00+05:00',
                  'closed':
                      '2026-11-${(10 + number).toString()}T14:02:11+05:00',
                  'commit': 'abc1234',
                },
            ],
            'next': null,
          });
        final shownProject = ShownProject();
        await open(
          tester,
          tracker: TrackerBook.new,
          shownProject: shownProject,
          snapshot: snapshotJson(
            settings: settingsJson(
              compactBlocks: [
                for (final shown in CompactBlockKind.values)
                  compactBlockJson(
                    shown.name,
                    shown:
                        shown == CompactBlockKind.trackerReleases ||
                        shown == CompactBlockKind.processes,
                  ),
              ],
            ),
            topConsumers: [
              for (var i = 0; i < 30; i++) process('p$i', 100 + i),
            ],
          ),
        );
        tester.view.physicalSize = const Size(280, 420);
        shownProject.show(project);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        final block = find.byKey(
          const ValueKey(CompactBlockKind.trackerReleases),
        );
        final processes = find.byKey(
          const ValueKey(CompactBlockKind.processes),
        );
        expect(find.text('Old 1'), findsNothing);
        await onto(tester, 'Next');
        final before = tester.getSize(block).height;
        final processesBefore = tester.getSize(processes).height;

        final tick = find.byKey(const Key('tracker-releases-all'));
        if (byKey) {
          Focus.of(
            tester.element(
              find.descendant(of: tick, matching: find.byType(AgentMark)),
            ),
          ).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
        } else {
          await tester.tap(tick);
        }
        await tester.pump();
        await tester.pump();
        if (late) {
          expect(find.text('Old 1'), findsNothing, reason: 'not read yet');
          helper.letGo('tracker_archive');
          await tester.runAsync(pumpEventQueue);
          await tester.pump();
          await tester.pump();
        }

        expect(
          tester.getSize(block).height,
          greaterThan(before),
          reason: 'took the room the closed ones need at once',
        );
        expect(tester.getSize(processes).height, lessThan(processesBefore));
        expect(find.text('Old 1'), findsOneWidget);
      });
    }

    testWidgets('a block that goes from under the pointer lets the side go', (
      tester,
    ) async {
      final alerts = [
        for (var i = 0; i < 4; i++) incidentJson(id: 'incident-$i'),
      ];
      await open(
        tester,
        snapshot: standing(
          blocks: const ['processes', 'alerts'],
          processes: [process('aaa', 1)],
          incidents: alerts,
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('incident-row-incident-3'))),
      );
      await tester.pumpAndSettle();

      // The alerts put away, as a tab that does not hold them.
      helper.publish(
        snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              compactBlockJson('processes'),
              compactBlockJson('alerts', shown: false),
            ],
          ),
          agents: [agentSessionJson(id: 'a', name: 'a-one')],
          incidents: alerts,
          topConsumers: [
            for (final (i, name) in ['aaa', 'bbb', 'ccc', 'ddd'].indexed)
              process(name, i + 1),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(IncidentsBlock), findsNothing);
      final rows = find.descendant(
        of: find.byType(ConsumersBlock),
        matching: find.byKey(const ValueKey('block-rows')),
      );
      expect(
        tester.getRect(find.text('ddd')).bottom,
        lessThanOrEqualTo(tester.getRect(rows).bottom),
        reason: 'the block shows every row it has',
      );
    });
  });

  /// His words of 2026-10-23, «добавь немного синего фону замороженного
  /// блока», then «фон сделай ярче», «сделай 0.5», «верни 0.1» and «фон -
  /// 0.05»: inside the line, the frost's colour, and under the rows rather
  /// than over them, so that their words keep their colour.
  testWidgets('a held block is blue inside its line, under its rows', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        topConsumers: [
          topConsumerJson(programName: 'aaa', cpuCores: 0.5, pid: 1),
        ],
      ),
    );
    expect(find.byKey(const ValueKey('block-frost')), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_row('aaa')));
    await tester.pumpAndSettle();

    final frost = find.byKey(const ValueKey('block-frost'));
    expect(
      tester.getRect(frost),
      tester.getRect(find.byKey(const ValueKey('block-frame'))),
    );
    final ground = tester.widget<DecoratedBox>(
      find.descendant(of: frost, matching: find.byType(DecoratedBox)),
    );
    expect(
      (ground.decoration as BoxDecoration).color,
      CompactBlock.frostColour,
    );
    expect(CompactBlock.frostColour.a, closeTo(0.05, 0.005));
    final stack = tester.widget<Stack>(
      find.ancestor(of: frost, matching: find.byType(Stack)).first,
    );
    expect(
      stack.children.indexWhere((c) => c.key == const ValueKey('block-frost')),
      0,
      reason: 'first, under the rows',
    );
  });

  /// His word of 2026-10-23: «сделай сосульки случайного размера. запоминай
  /// размер только на время заморозки. повторный заморозка - новая
  /// генерация».
  testWidgets('the icicles keep their sizes while the block is held, and the '
      'next hold throws new ones', (tester) async {
    var seed = 0;
    Icicles.dice = () => math.Random(seed++);
    addTearDown(() => Icicles.dice = math.Random.new);
    await open(
      tester,
      snapshot: snapshotJson(
        topConsumers: [
          topConsumerJson(programName: 'aaa', cpuCores: 0.5, pid: 1),
          topConsumerJson(programName: 'bbb', cpuCores: 0.4, pid: 2),
        ],
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    List<IcicleCluster> sizes() => tester
        .state<IciclesState>(
          find.descendant(of: _heldProcesses, matching: find.byType(Icicles)),
        )
        .clusters;

    await mouse.moveTo(tester.getCenter(_row('aaa')));
    await tester.pumpAndSettle();
    final first = sizes();
    expect(first[0], isNot(first[1]), reason: 'top and bottom thrown apart');

    await mouse.moveTo(tester.getCenter(_row('bbb')));
    await tester.pumpAndSettle();
    expect(sizes(), same(first), reason: 'the same frost');

    await mouse.moveTo(const Offset(140, 879));
    await tester.pumpAndSettle();
    expect(find.byType(Icicles), findsNothing, reason: 'let go');

    await mouse.moveTo(tester.getCenter(_row('aaa')));
    await tester.pumpAndSettle();
    expect(sizes(), isNot(first), reason: 'a new frost');
  });

  /// And nothing stands out when what is in front of him is not a terminal at
  /// all: the helper says so by sending no name.
  testWidgets('no row stands out while he is not in a terminal', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [agentSessionJson(id: 'a', name: 'here-one', tty: 'ttys041')],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    expect(
      tester
          .widgetList<HereRowGround>(
            find.ancestor(
              of: find.text('here-one'),
              matching: find.byType(HereRowGround),
            ),
          )
          .where((box) => box.frame == hereFrame(theme)),
      isEmpty,
    );
  });

  /// A sleeping row is a waiting one, its name as bright and its mark the
  /// same: the owner's word of 2026-10-24, «спящий агент тоже самое, что
  /// ждущий». It was quiet, its mark a dull yellow, from 2026-10-14.
  testWidgets('a sleeping row is as bright as a waiting one', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'b', name: 'idle-one', state: 'idleInferred'),
          agentSessionJson(id: 'w', name: 'waits', state: 'waitingInput'),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    final mark = tester
        .widget<AgentMark>(find.byKey(const Key('idle-b')))
        .color;

    expect(mark, markWaitingSeen(theme.brightness));
    expect(_nameColour(tester, 'idle-one'), _nameColour(tester, 'waits'));
  });

  /// Waiting is not the same as spent: the session stopped on purpose and goes
  /// on the moment the owner answers. It carries the mark and keeps its colour,
  /// so the two questions never contradict each other on one row.
  testWidgets('a session waiting for the owner is still alive', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(name: 'asked-one', state: 'waitingPermission'),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    expect(_nameColour(tester, 'asked-one'), theme.textTheme.bodySmall?.color);
  });

  /// A tree the helper calls stuck is very much moving, whatever else is wrong
  /// with it. What to do about it is said by the incidents block.
  testWidgets('a session the helper calls stuck is not dimmed', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [agentSessionJson(name: 'stuck-one', state: 'possiblyStuck')],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    expect(_nameColour(tester, 'stuck-one'), theme.textTheme.bodySmall?.color);
    // The robot with its antenna hooked into a question, by the owner's pick
    // of 2026-10-18; a question before it, by his word of 2026-10-13.
    expect(
      tester.widget<AgentMark>(find.byKey(const Key('stuck-session-1'))).sign,
      AgentSign.stuck,
    );
  });

  /// Before the first snapshot there is nothing to draw, and an empty chart
  /// would read as an idle machine rather than as an unanswered question.
  testWidgets('the chart says so before anything has been measured', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(280, 880);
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

    await tester.pumpWidget(PanelApp(controller: controller));
    await tester.pumpAndSettle();

    // Nothing has been published here at all, so what an empty block says is
    // not «nothing measured» but «nothing heard» — see the group about the
    // panel with no news. The claim this case makes is the older one and still
    // the point: with no history there is no chart, because an empty day drawn
    // in full reads as an idle machine.
    expect(find.byType(MetricChart), findsNothing);
    expect(find.text('Waiting for the helper'), findsWidgets);
  });

  testWidgets('the chart is drawn once there is history', (tester) async {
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
              cpuPercentAverage: 20 + index % 10,
              cpuPercentPeak: 30 + index % 10,
            ),
        ],
      ),
    );

    await open(tester, snapshot: snapshotJson());

    expect(find.byType(MetricChart), findsNWidgets(2));
    expect(find.text('Memory'), findsOneWidget);
    final processor = tester.getRect(find.byType(MetricChart).first);
    final memory = tester.getRect(find.byType(MetricChart).last);
    expect(processor.top, memory.top);
    expect(memory.left - processor.right, 8);
    expect(processor.left, 8);
    expect(memory.right, 272);
    expect(processor.width, memory.width);

    for (final (leftName, rightName) in [
      ('lid', 'thermal'),
      ('network', 'swap'),
    ]) {
      final left = tester.getRect(find.byKey(Key('$leftName-chart')));
      final right = tester.getRect(find.byKey(Key('$rightName-chart')));
      expect(left.top, right.top);
      expect(left.left, 8);
      expect(right.right, 272);
      expect(right.left - left.right, 8);
      expect(left.width, right.width);
    }
    for (final (name, levels) in [
      ('lid', 4),
      ('thermal', 4),
      ('network', 2),
      ('swap', 3),
    ]) {
      final chart = tester.widget<LineChart>(
        find.descendant(
          of: find.byKey(Key('$name-chart')),
          matching: find.byType(LineChart),
        ),
      );
      expect(chart.data.extraLinesData.horizontalLines, hasLength(levels));
    }

    // No clock under any chart since they took one size, by the owner's word
    // of 2026-11-06; the ten-minute lines in the plot stay.
    expect(find.textContaining(RegExp(r'^\d{1,2}:\d\d$')), findsNothing);
    for (final chart in tester.widgetList<LineChart>(find.byType(LineChart))) {
      expect(chart.data.gridData.drawVerticalLine, isTrue);
      expect(
        chart.data.gridData.verticalInterval,
        const Duration(minutes: 10).inMilliseconds,
      );
    }
    expect(
      tester.widget<LineChart>(find.byType(LineChart).first).duration,
      Duration.zero,
    );
    expect(find.text('Nothing measured yet'), findsNothing);
  });

  /// The rule in the row, the sentence under the pointer: a sentence does not
  /// fit this width, and the owner asked to have it within reach all the same.
  /// The rule by the name the owner reads it under, not by the identifier it
  /// travels as.
  testWidgets('an open incident shows the rule that opened it', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        incidents: [
          incidentJson(
            ruleId: 'memory_pressure',
            message: 'qemu-system-aarch64 in client holds 218% of a core',
          ),
        ],
      ),
    );

    expect(find.text('Memory pressure'), findsOneWidget);
    expect(find.text('memory_pressure'), findsNothing);

    // The sentence is a card at the foot of the panel now, not a tooltip: one
    // kind of card for both the incident row and the agent's.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_row('Memory pressure')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(
      find.text('qemu-system-aarch64 in client holds 218% of a core'),
      findsOneWidget,
    );
  });

  /// The sentence is the panel's own, said in the reader's language. What the
  /// helper stored is English — it is the canonical record and does not move
  /// with him — and the panel was the last place still handing that record
  /// straight to the screen: the dashboard has built its own since reasons
  /// existed.
  testWidgets('the card says the sentence in the reader\'s language', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        incidents: [
          incidentJson(
            ruleId: 'stuck_process',
            message: 'the English record the helper stored',
            reason: {
              'code': 'stuckProcessHolding',
              'program': 'yes',
              'minutes': 30,
            },
            measurements: [
              {'subject': 'processCPU', 'unit': 'cores', 'number': 0.47},
            ],
          ),
        ],
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(_row('Process stuck at a steady load')),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(
      find.text('yes has held 47% of a core without a break for 30 min'),
      findsOneWidget,
    );
    expect(find.text('the English record the helper stored'), findsNothing);
  });

  /// A rule this build has no name for is shown as it came: an empty row would
  /// say nothing at all about an incident that is open.
  testWidgets('a rule this build cannot name is shown as it came', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        incidents: [incidentJson(ruleId: 'rule_from_a_newer_helper')],
      ),
    );

    expect(find.text('rule_from_a_newer_helper'), findsOneWidget);
  });

  group('a hook the agent has not been shown', () {
    Map<String, Object?> hooks({required bool trusted}) => {
      'hooks': [
        {
          'vendor': 'codex',
          'state': trusted ? 'ready' : 'needsRepair',
          if (!trusted) 'reasons': ['hooksNotTrusted'],
          'config_path': '/Users/owner/.codex/hooks.json',
        },
      ],
    };

    /// Codex will not run a hook it has not been shown, and the banner that
    /// says so comes and goes before the owner has read it. The panel keeps it
    /// standing with what is open until he has been to /hooks.
    testWidgets('stands with what is open, and says why under the pointer', (
      tester,
    ) async {
      helper.reply('describe_hooks', hooks(trusted: false));
      await open(tester, snapshot: snapshotJson());

      expect(find.text('Codex hook awaits /hooks'), findsOneWidget);
      expect(find.text('Nothing open'), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('Codex hook awaits /hooks')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'The hook stands in the configuration and will not run until you '
          'open /hooks there and trust it',
        ),
        findsOneWidget,
      );
    });

    /// The rules are ordered newest first by the moment they opened; the hook
    /// has no such moment, so it stands after them rather than pushing every
    /// incident down.
    testWidgets('stands below the incidents the rules have open', (
      tester,
    ) async {
      helper.reply('describe_hooks', hooks(trusted: false));
      await open(
        tester,
        snapshot: snapshotJson(
          incidents: [incidentJson(ruleId: 'memory_pressure')],
        ),
      );

      expect(
        tester.getCenter(_row('Memory pressure')).dy,
        lessThan(tester.getCenter(_row('Codex hook awaits /hooks')).dy),
      );
    });

    /// He trusts it in Codex, the configuration moves, the panel asks again —
    /// and the row goes with nothing else to wait for.
    testWidgets('leaves once the agent has been shown it', (tester) async {
      helper.reply('describe_hooks', hooks(trusted: false));
      await open(
        tester,
        snapshot: snapshotJson(hookConfigurationStamp: 'before'),
      );
      expect(find.text('Codex hook awaits /hooks'), findsOneWidget);

      helper.reply('describe_hooks', hooks(trusted: true));
      helper.publish(snapshotJson(hookConfigurationStamp: 'after'));
      await tester.pumpAndSettle();

      expect(find.text('Codex hook awaits /hooks'), findsNothing);
      expect(find.text('No incidents'), findsOneWidget);
    });
  });

  group('hooks that need repair', () {
    Map<String, Object?> hooks({required bool repaired}) => {
      'hooks': [
        for (final vendor in ['codex', 'claude'])
          {
            'vendor': vendor,
            'state': repaired ? 'ready' : 'needsRepair',
            if (!repaired) 'reasons': ['bridgeStale'],
            'config_path': '/Users/owner/.$vendor/hooks.json',
          },
      ],
    };

    /// One row for all of them — one press repairs the bridge for every agent —
    /// and the sentence the settings page says about it under the pointer.
    testWidgets('stand with what is open as one row, and say why', (
      tester,
    ) async {
      helper.reply('describe_hooks', hooks(repaired: false));
      await open(tester, snapshot: snapshotJson());

      expect(find.text('Hooks need repair'), findsOneWidget);
      expect(find.text('Nothing open'), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('Hooks need repair')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'The published hook bridge is older than this build. Repairing '
          'republishes it for every agent at once.',
        ),
        findsOneWidget,
      );
    });

    /// The press is on the row: the card under the pointer closes the moment
    /// the pointer leaves the row, so nothing on it can be reached.
    testWidgets('are repaired by the press on the row, and the row leaves', (
      tester,
    ) async {
      helper.reply('describe_hooks', hooks(repaired: false));
      await open(tester, snapshot: snapshotJson());

      expect(
        find.descendant(
          of: find.byKey(const Key('hook-repair-press')),
          matching: _sign(AgentSign.wrench),
        ),
        findsOneWidget,
      );
      helper.reply('describe_hooks', hooks(repaired: true));
      await tester.tap(find.byKey(const Key('hook-repair-press')));
      await tester.pumpAndSettle();

      expect(
        [
          for (final request in helper.requests)
            if (request.type == 'install_hook') request.payload['vendor'],
        ],
        ['codex'],
      );
      expect(find.text('Hooks need repair'), findsNothing);
      expect(find.text('No incidents'), findsOneWidget);
    });

    /// A click on the row itself opens where the hooks are said, not the
    /// alerts: no rule opened this row, and the alerts page has nothing about
    /// it (the owner's word 2026-10-05 18:17).
    testWidgets('open the hooks in the settings when the row is clicked', (
      tester,
    ) async {
      final host = _RecordingHost();
      helper.reply('describe_hooks', hooks(repaired: false));
      await open(tester, snapshot: snapshotJson(), host: host);

      await tester.tap(find.text('Hooks need repair'));
      await tester.pumpAndSettle();

      expect(host.sections, [DashboardSection.settings]);
      expect(host.anchors, [DashboardAnchor.hooks]);
      expect(
        helper.requests.where((request) => request.type == 'install_hook'),
        isEmpty,
        reason: 'the click is not the wrench',
      );
    });
  });

  testWidgets('a top consumer shows its name and its share', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        topConsumers: [topConsumerJson(programName: 'dart', cpuCores: 0.34)],
      ),
    );

    expect(find.text('dart'), findsOneWidget);
    // A share of the whole machine, said the way the overview says it.
    expect(find.text('34%'), findsOneWidget);
  });

  /// A value takes the room it needs, and the name takes everything else.
  ///
  /// The owner found the opposite: «4%» sat in the middle of the row with the
  /// rest of it empty, and the process name was cut off to make space nothing
  /// used. A row this narrow cannot afford to reserve half of itself for two
  /// characters.
  testWidgets('a short value leaves the rest of the row to the name', (
    tester,
  ) async {
    const name = 'com.example.long-running-daemon';
    await open(
      tester,
      snapshot: snapshotJson(
        topConsumers: [topConsumerJson(programName: name, cpuCores: 0.04)],
      ),
    );

    // The panel is 280 wide and a block is inset 8 on each side, so a row ends
    // at 272. The value belongs at that edge, which is where the eye runs down
    // a column of numbers.
    expect(tester.getRect(find.text('4%')).right, closeTo(272, 1));
    // And the name keeps what the value did not take, rather than the half the
    // layout used to hand it whatever it needed.
    expect(tester.getSize(find.text(name)).width, greaterThan(180));
  });

  /// The panel says «something is wrong» in one block and «here is who is busy»
  /// in another. A process a rule is complaining about is marked in the second,
  /// so the owner does not have to join the two by reading.
  testWidgets('a process an open incident names is marked', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        incidents: [
          incidentJson(
            ruleId: 'stuck_process',
            reason: {'code': 'stuckProcessHolding', 'program': 'yes'},
          ),
        ],
        topConsumers: [
          topConsumerJson(programName: 'yes', cpuCores: 1.0),
          topConsumerJson(programName: 'dart', cpuCores: 0.34),
        ],
      ),
    );

    expect(find.byKey(const Key('alerted-yes')), findsOneWidget);
    expect(find.byKey(const Key('alerted-dart')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('alerted-yes'))).data,
      '🟠',
      reason: 'the bot\'s own light, so the two read alike',
    );
  });

  /// The sign of a session's program beside the session's name, as every
  /// card names a session, and the column of marks for the incidents' lights
  /// alone, there only while one is lit. Until 2026-11-06 the sign stood in
  /// the one column a light took over, by the owner's word of 2026-10-26, «в
  /// процессах сделай одну обязательную колонку: значки о происшествиях
  /// перебивают значки программ»; the word of 2026-11-06 «значок + имя»
  /// moved the sign to the name, and the column had nothing else to hold.
  testWidgets('a session\'s sign stands by its name and a light in a column '
      'of its own', (tester) async {
    Map<String, Object?> snapshot({
      required bool sessions,
      required bool complaining,
    }) => snapshotJson(
      agents: [
        if (sessions)
          agentSessionJson(id: 'session-a', name: 'skills', vendor: 'claude'),
      ],
      incidents: [
        if (complaining)
          incidentJson(
            ruleId: 'stuck_process',
            reason: {'code': 'stuckProcessHolding', 'program': 'grep'},
          ),
      ],
      topConsumers: [
        topConsumerJson(
          programName: 'grep',
          cpuCores: 1.0,
          pid: 50941,
          sessionId: sessions ? 'session-a' : null,
          sessionName: sessions ? 'skills' : null,
        ),
        topConsumerJson(programName: 'dart', cpuCores: 0.34, pid: 600),
      ],
    );
    final grep = _row('skills: grep');
    double left(Finder row) => tester.getTopLeft(row).dx;
    // The session's own row in the agents' block wears its sign too.
    final processSign = find.descendant(
      of: find.byType(ConsumersBlock),
      matching: find.byType(VendorMark),
    );

    await open(tester, snapshot: snapshot(sessions: false, complaining: false));
    expect(processSign, findsNothing);
    final bare = left(_row('dart'));
    expect(left(_row('grep')), bare);

    helper.publish(snapshot(sessions: true, complaining: false));
    await tester.pumpAndSettle();
    final sign = tester.getRect(processSign);
    expect(sign.center.dy, closeTo(tester.getRect(grep).center.dy, 2));
    expect(sign.left, bare, reason: 'no column opens for the sign');
    expect(sign.right, lessThan(left(grep)));
    expect(left(_row('dart')), bare);

    helper.publish(snapshot(sessions: true, complaining: true));
    await tester.pumpAndSettle();
    final light = tester.getRect(find.byKey(const Key('alerted-grep')));
    expect(
      processSign,
      findsOneWidget,
      reason: 'the light does not take the sign\'s place',
    );
    expect(light.right, lessThan(tester.getRect(processSign).left));
    expect(left(_row('dart')), greaterThan(bare), reason: 'the column opens');
  });

  /// The owner reads the bot and the panel in turn, and asked for the panel to
  /// mark an incident with the light the bot uses: red for critical, orange for
  /// a warning — on the incident, and on the process it names.
  testWidgets('an incident and the process it names carry the bot\'s light', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        incidents: [
          incidentJson(
            id: 'hot',
            ruleId: 'stuck_process',
            severity: 'critical',
            reason: {'code': 'stuckProcessHolding', 'program': 'yes'},
          ),
          incidentJson(
            id: 'warm',
            ruleId: 'stuck_process',
            severity: 'warning',
            reason: {'code': 'stuckProcessHolding', 'program': 'yes'},
          ),
          incidentJson(
            id: 'mild',
            ruleId: 'memory_pressure',
            severity: 'warning',
          ),
        ],
        topConsumers: [topConsumerJson(programName: 'yes', cpuCores: 1.0)],
      ),
    );

    String light(String key) => tester.widget<Text>(find.byKey(Key(key))).data!;
    expect(light('incident-hot'), '🔴');
    expect(light('incident-warm'), '🟠');
    expect(light('incident-mild'), '🟠');
    expect(light('alerted-yes'), '🔴', reason: 'the worst thing said about it');
  });

  /// Every session by its name and by nothing else, by the owner's word of
  /// 2026-10-19: «пусть все агенты сортируются по имени (не выноси
  /// призывающие и неотслеживаемые отдельно). сортировка по алфавиту и номеру
  /// (TT-2 перед TT-10)». A call, a wait he has seen, one he stopped watching
  /// and one asleep stand where their names put them, and a number in a name
  /// is read as a number.
  testWidgets('every session stands by its name, its numbers read as numbers', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'a', name: 'TT-10', state: 'working'),
          agentSessionJson(id: 'b', name: 'alpha', state: 'idleInferred'),
          agentSessionJson(
            id: 'c',
            name: 'zulu',
            state: 'waitingInput',
            stateSource: 'hook',
            waitingSince: '2026-08-24T08:40:00.000Z',
            attention: 'unseen',
          ),
          agentSessionJson(id: 'd', name: 'TT-2', state: 'working'),
          agentSessionJson(
            id: 'e',
            name: 'mike',
            state: 'waitingInput',
            stateSource: 'hook',
            waitingSince: '2026-08-24T08:45:00.000Z',
            attention: 'seen',
          ),
          agentSessionJson(id: 'f', name: 'bravo', state: 'working'),
        ],
        settings: settingsJson(mutedSessions: ['b']),
      ),
    );

    expect(
      _names(tester, const {'TT-10', 'alpha', 'zulu', 'TT-2', 'mike', 'bravo'}),
      ['alpha', 'bravo', 'mike', 'TT-2', 'TT-10', 'zulu'],
    );
    expect(find.byKey(const Key('unseen-c')), findsOneWidget);
  });

  /// The panel is the owner's list. What a program started is somebody else's
  /// work happening on his machine: it stays visible, because it is using the
  /// Mac, but it stands apart on a ground of its own and never above his own.
  testWidgets('what a program started stands apart, below his own', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'b',
            name: 'observer-sessions-e2',
            state: 'working',
            startedBy: 'program',
          ),
          agentSessionJson(id: 'a', name: 'mine', state: 'idleInferred'),
        ],
      ),
    );

    expect(_names(tester, const {'mine', 'observer-sessions-e2'}), [
      'mine',
      'observer-sessions-e2',
    ]);
    expect(_headings(tester), ['Service']);
  });

  /// And no line falls inside a family. Claude Code in print mode says
  /// `sdk-cli` of itself, so a session the owner's own session started counts
  /// as «what a program started» — and the border drawn by that answer cut
  /// between a parent and its child. The owner watched `saqlume-d5` stand
  /// under `saqlume` looking like a section of one row, 2026-09-14.
  testWidgets('a line never falls between a parent and its child', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'a', name: 'mine', state: 'working'),
          agentSessionJson(
            id: 'b',
            name: 'saqlume-d5',
            state: 'working',
            startedBy: 'program',
            parentSessionName: 'mine',
            parentSessionId: 'a',
          ),
          agentSessionJson(
            id: 'c',
            name: 'observer-sessions-e2',
            state: 'working',
            startedBy: 'program',
          ),
        ],
      ),
    );

    expect(
      _names(tester, const {'mine', '› saqlume-d5', 'observer-sessions-e2'}),
      ['mine', '› saqlume-d5', 'observer-sessions-e2'],
    );
    expect(_headings(tester), [
      'Service',
    ], reason: 'the one break stands before what a program started on its own');
    expect(
      tester.getTopLeft(find.text('› saqlume-d5')).dy,
      lessThan(tester.getTopLeft(_heading('Service')).dy),
      reason: 'a child of his own session stands above the break, with him',
    );
  });

  /// A line with nothing on one side of it makes a claim that is not true.
  testWidgets('and no line when every session is his own', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'a', name: 'mine'),
          agentSessionJson(id: 'b', name: 'also-mine'),
        ],
      ),
    );

    expect(_headings(tester), isEmpty);
  });

  /// By the name the owner reads, which is the name the agent gave itself or
  /// the directory when it never gave one. Read the way he reads it: an
  /// uppercase letter is not a different letter.
  testWidgets('inside a group sessions are ordered by name', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'a', name: 'Banana'),
          agentSessionJson(id: 'b', name: 'apple'),
          agentSessionJson(id: 'c', cwdBasename: 'aardvark'),
        ],
      ),
    );

    expect(_names(tester, const {'Banana', 'apple', 'aardvark'}), [
      'aardvark',
      'apple',
      'Banana',
    ]);
  });

  /// A family stands together and takes one place, and the place is whichever
  /// of them stands highest. The owner watched `solo › Codex` stand four rows
  /// under `solo` because nothing was moving in it —
  /// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
  testWidgets('a session nothing moves in still stands under its parent', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'a', name: 'alpha'),
          agentSessionJson(
            id: 'b',
            vendor: 'codex',
            cwdBasename: 'solo',
            state: 'idleInferred',
            parentSessionName: 'solo',
            parentSessionId: 'c',
          ),
          agentSessionJson(id: 'c', name: 'solo', state: 'backgroundJob'),
        ],
      ),
    );

    expect(_names(tester, const {'alpha', 'solo', '› codex'}), [
      'alpha',
      'solo',
      '› codex',
    ]);
  });

  /// And the other way round: a parent nothing moves in is lifted by a child
  /// that is working, because the family is placed by its liveliest member.
  testWidgets('a working child lifts the family it belongs to', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'a', name: 'alpha', state: 'working'),
          agentSessionJson(
            id: 'b',
            vendor: 'codex',
            state: 'working',
            parentSessionName: 'zulu',
            parentSessionId: 'c',
          ),
          agentSessionJson(id: 'c', name: 'zulu', state: 'idleInferred'),
        ],
      ),
    );

    expect(_names(tester, const {'alpha', 'zulu', '› codex'}), [
      'alpha',
      'zulu',
      '› codex',
    ]);
  });

  /// A call from a child moves nothing: the family stands by its parent's name,
  /// the parent at its head, and the child's mark says it asks. The owner's
  /// word of 2026-10-19, «не выноси призывающие ... отдельно».
  testWidgets('a child that asks keeps its family where its name stands', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(
            id: 'a',
            name: 'alpha',
            state: 'waitingInput',
            waitingSince: '2026-08-24T09:00:00.000Z',
            attention: 'unseen',
          ),
          agentSessionJson(
            id: 'b',
            vendor: 'codex',
            state: 'waitingInput',
            waitingSince: '2026-08-24T08:00:00.000Z',
            attention: 'unseen',
            parentSessionName: 'zulu',
            parentSessionId: 'c',
          ),
          agentSessionJson(id: 'c', name: 'zulu', state: 'working'),
        ],
      ),
    );

    expect(_names(tester, const {'alpha', 'zulu', '› codex'}), [
      'alpha',
      'zulu',
      '› codex',
    ]);
  });

  /// Each block says its own emptiness in its own words: «no agents» and
  /// «nothing is using the machine» are different pieces of news.
  testWidgets('every block says its own emptiness', (tester) async {
    await open(tester, snapshot: snapshotJson());

    expect(find.text('No agents'), findsOneWidget);
    expect(find.text('No incidents'), findsOneWidget);
    expect(find.text('Nothing worth naming'), findsOneWidget);
  });

  /// An empty block says so rather than disappearing. A block that vanishes
  /// reads as «no data», which is a different claim than «no agents».
  testWidgets('an empty block says it is empty', (tester) async {
    await open(tester, snapshot: snapshotJson(agents: []));

    expect(find.text('No agents'), findsOneWidget);
  });

  /// White hits the eyes beside dark windows, and the panel is meant to sit
  /// beside them all day. Both windows read the same setting, so this is the
  /// panel's half of it.
  testWidgets('the panel is painted the way the setting says', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(settings: settingsJson(theme: 'dark')),
    );

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
    expect(
      Theme.of(tester.element(find.byType(CompactPanel))).brightness,
      Brightness.dark,
    );
  });

  testWidgets('and follows the machine when the owner has not chosen', (
    tester,
  ) async {
    await open(tester, snapshot: snapshotJson());

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );
  });

  /// The panel cannot open a section itself: the dashboard runs on another
  /// engine, in another isolate. It asks the host, and this is the asking.
  /// The owner arranges the panel, and the panel obeys the arrangement.
  ///
  /// Five claims about one list, because each is a different way of being wrong
  /// and only the first is the one anybody thinks of.
  group('the arrangement the owner made', () {
    List<String> drawnOrder(WidgetTester tester) {
      final found = <(double, String)>[];
      for (final kind in CompactBlockKind.values) {
        final finder = find.byKey(ValueKey(kind));
        if (finder.evaluate().isNotEmpty) {
          found.add((tester.getRect(finder).top, kind.name));
        }
      }
      found.sort((a, b) => a.$1.compareTo(b.$1));
      return [for (final (_, name) in found) name];
    }

    testWidgets('new rows replace old chart blocks above agents on upgrade', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              compactBlockJson('alerts'),
              compactBlockJson('processes'),
              compactBlockJson('agents'),
              compactBlockJson('overview'),
            ],
          ),
        ),
      );
      expect(drawnOrder(tester), [
        'alerts',
        'processes',
        'charts',
        'charts1',
        'charts2',
        'charts3',
        'agents',
        'devices',
        'trackerBacklog',
        'worktrees',
        'changes',
        'git',
        'files',
        'openFiles',
        'mainFiles',
        'trackerWorking',
        'trackerRoutine',
        'trackerReleases',
        'trackerDeferred',
        'trackerArchive',
        'loadDesk',
        'trackerRoutineManual',
        'trackerRoutineOnce',
        'trackerRoutineArchive',
        'queues',
        'machineLoad',
        'trackerRoutineEvent',
      ]);
    });

    testWidgets('saved slot order determines the left and right charts', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              {
                'id': 'charts1',
                'shown': true,
                'charts': {'left': 'memory', 'right': 'processor'},
              },
              {
                'id': 'charts2',
                'shown': true,
                'charts': {'left': 'thermal', 'right': 'lid'},
              },
              {
                'id': 'charts3',
                'shown': true,
                'charts': {'left': 'swap', 'right': 'network'},
              },
            ],
          ),
        ),
      );
      for (final (left, right) in [
        (PanelChartKind.memory, PanelChartKind.processor),
        (PanelChartKind.thermal, PanelChartKind.lid),
        (PanelChartKind.swap, PanelChartKind.network),
      ]) {
        final l = tester.getRect(find.byKey(ValueKey(left)));
        final r = tester.getRect(find.byKey(ValueKey(right)));
        expect(l.top, r.top);
        expect(l.left, lessThan(r.left));
      }
    });

    testWidgets('hidden agents do not hide new chart rows', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [compactBlockJson('agents', shown: false)],
          ),
        ),
      );
      expect(drawnOrder(tester), [
        'charts',
        'charts1',
        'charts2',
        'charts3',
        'alerts',
        'processes',
        'devices',
        'trackerBacklog',
        'worktrees',
        'changes',
        'git',
        'files',
        'openFiles',
        'mainFiles',
        'trackerWorking',
        'trackerRoutine',
        'trackerReleases',
        'trackerDeferred',
        'trackerArchive',
        'loadDesk',
        'trackerRoutineManual',
        'trackerRoutineOnce',
        'trackerRoutineArchive',
        'queues',
        'machineLoad',
        'trackerRoutineEvent',
      ]);
    });

    testWidgets('an unknown block contributes no widget or gap', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              compactBlockJson('future_block'),
              compactBlockJson('agents'),
            ],
          ),
        ),
      );
      expect(drawnOrder(tester), [
        'charts',
        'charts1',
        'charts2',
        'charts3',
        'agents',
        'alerts',
        'processes',
        'devices',
        'trackerBacklog',
        'worktrees',
        'changes',
        'git',
        'files',
        'openFiles',
        'mainFiles',
        'trackerWorking',
        'trackerRoutine',
        'trackerReleases',
        'trackerDeferred',
        'trackerArchive',
        'loadDesk',
        'trackerRoutineManual',
        'trackerRoutineOnce',
        'trackerRoutineArchive',
        'queues',
        'machineLoad',
        'trackerRoutineEvent',
      ]);
    });

    /// The Window card it once sent the owner to went with the tabs (the
    /// design of 2026-11-06): an empty panel asks for a block.
    testWidgets('a panel with no block to draw asks for one', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              for (final kind in compactBlockOrder)
                compactBlockJson(kind.name, shown: false),
            ],
          ),
        ),
      );
      expect(drawnOrder(tester), isEmpty);
      expect(
        find.text(
          'No blocks here. Choose them with a right click or the ⋯ button',
        ),
        findsOneWidget,
      );
    });

    /// The block of the device queues is there, only nobody holds a device
    /// (task 547): the panel says what will stand here instead.
    testWidgets('a panel whose block has nothing to show says what will '
        'stand there', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              for (final kind in compactBlockOrder)
                compactBlockJson(
                  kind.name,
                  shown: kind == CompactBlockKind.deviceQueues,
                ),
            ],
          ),
        ),
      );
      expect(drawnOrder(tester), isEmpty);
      expect(find.text('Nothing to show yet: Device queues'), findsOneWidget);
    });

    /// The owner's word of 2026-09-22: the charts are one block. Six blocks of
    /// one chart each were six headings and six places in his arrangement for
    /// one thing he thinks of as one thing — and the rows he turned on stand
    /// inside it now, in the order he gave them in their own card.
    testWidgets('the charts stand in one block, under one heading', (
      tester,
    ) async {
      await open(tester, snapshot: snapshotJson());

      expect(find.text('Charts'), findsOneWidget);
      final block = tester.getRect(
        find.byKey(const ValueKey(CompactBlockKind.charts)),
      );
      for (final row in [
        CompactBlockKind.charts1,
        CompactBlockKind.charts2,
        CompactBlockKind.charts3,
      ]) {
        final inside = tester.getRect(find.byKey(ValueKey(row)));
        expect(block.top, lessThan(inside.top));
        expect(block.bottom, greaterThanOrEqualTo(inside.bottom));
      }
    });

    /// The default layout: processor and memory, network and swap, the lid
    /// and heat — all of them drawn on the Mac.
    testWidgets('on the Mac the default chart rows draw the lid and the '
        'network', (tester) async {
      await open(tester, snapshot: snapshotJson());

      for (final kind in PanelChartKind.values) {
        expect(find.byKey(ValueKey(kind)), findsOneWidget, reason: '$kind');
      }
    });

    /// Task 421: on Linux the helper does not read the lid yet. The default
    /// layout stays as it is, and its third row draws without it, heat alone.
    /// Task 433: the helper reads the name servers there, so the second row
    /// draws the network beside swap.
    testWidgets('on Linux the default chart rows draw the network but no lid', (
      tester,
    ) async {
      debugKeysSystem = PlacesSystem.linux;
      addTearDown(() => debugKeysSystem = null);
      await open(tester, snapshot: snapshotJson());

      expect(find.byKey(const ValueKey(PanelChartKind.lid)), findsNothing);
      for (final kind in [
        PanelChartKind.processor,
        PanelChartKind.memory,
        PanelChartKind.network,
        PanelChartKind.swap,
        PanelChartKind.thermal,
      ]) {
        expect(find.byKey(ValueKey(kind)), findsOneWidget, reason: '$kind');
      }
      for (final row in [CompactBlockKind.charts2, CompactBlockKind.charts3]) {
        expect(find.byKey(ValueKey(row)), findsOneWidget, reason: '$row');
      }
      expect(tester.takeException(), isNull);
    });

    /// Task 113: where the helper found a lid to hold, its chart stands
    /// on Linux too.
    testWidgets('on Linux the lid chart draws where the helper found a lid', (
      tester,
    ) async {
      debugKeysSystem = PlacesSystem.linux;
      addTearDown(() => debugKeysSystem = null);
      addTearDown(() => lidPresentOnLinux = null);
      await open(
        tester,
        snapshot: snapshotJson(sleep: sleepStateJson(lidPresent: true)),
      );

      expect(find.byKey(const ValueKey(PanelChartKind.lid)), findsOneWidget);
      // The name servers are read on Linux too (task 433).
      expect(
        find.byKey(const ValueKey(PanelChartKind.network)),
        findsOneWidget,
      );
    });

    /// One look for the charts, by the owner's word of 2026-11-06: «графики
    /// остановить в одном виде: самый компактный вариант, но размер всех
    /// графиков как у первых двух». A row of states alone stands as tall as
    /// the processor, and no chart carries the clock.
    testWidgets('every chart is as tall as the processor\'s', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              {
                'id': 'charts1',
                'shown': true,
                'charts': {'left': 'processor', 'right': 'memory'},
              },
              {
                'id': 'charts2',
                'shown': true,
                'charts': {'left': 'network', 'right': null},
              },
              {
                'id': 'charts3',
                'shown': true,
                'charts': {'left': 'lid', 'right': 'thermal'},
              },
            ],
          ),
        ),
      );

      final processor = tester.widget<MetricChart>(
        find.descendant(
          of: find.byKey(const ValueKey(PanelChartKind.processor)),
          matching: find.byType(MetricChart),
        ),
      );
      expect(processor.height, PanelChartSize.compact.height);
      expect(processor.showTimeLabels, isFalse);
      for (final kind in [
        PanelChartKind.network,
        PanelChartKind.lid,
        PanelChartKind.thermal,
      ]) {
        final state = tester.widget<StateChart>(
          find.descendant(
            of: find.byKey(ValueKey(kind)),
            matching: find.byType(StateChart),
          ),
        );
        expect(state.height, processor.height, reason: '$kind');
        expect(state.showTimeLabels, isFalse, reason: '$kind');
      }
      expect(
        tester
            .getSize(find.byKey(const ValueKey(CompactBlockKind.charts2)))
            .height,
        tester
            .getSize(find.byKey(const ValueKey(CompactBlockKind.charts1)))
            .height,
      );
    });

    /// The size button went with the sizes: one look, nothing to press.
    testWidgets('the charts block has no size button', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(compactFolded: ['charts', 'charts_clockless']),
        ),
      );

      expect(
        find.descendant(
          of: find.byKey(const ValueKey(CompactBlockKind.charts)),
          matching: find.byType(BlockAction),
        ),
        findsNothing,
      );
      // The folds of the old sizes are left in the settings and read by no one.
      final processor = tester.widget<MetricChart>(
        find.descendant(
          of: find.byKey(const ValueKey(PanelChartKind.processor)),
          matching: find.byType(MetricChart),
        ),
      );
      expect(processor.height, PanelChartSize.compact.height);
    });

    /// The owner's word of 2026-11-06: «напротив названия графика — с правой
    /// стороны — текущее значение. тем же цветом, что и линия графика». The
    /// value is the last bucket's, which the live readings fold into, written
    /// as the Overview tile writes it; the colour is the line's at its right
    /// end, which follows the load bands and the memory pressure. Each reading
    /// here is a minute apart, so each has the last bucket to itself.
    testWidgets(
      'a chart\'s value stands right of its name in the colour its line ends in',
      (tester) async {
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
                  cpuPercentAverage: 30,
                  cpuPercentPeak: 40,
                ),
            ],
          ),
        );
        const used = 9 * 1024 * 1024 * 1024;
        await open(tester);
        // Each chart by its own rule: a hot processor beside calm memory, then
        // a calm processor beside memory under critical pressure.
        for (final (seconds, cpu, pressure, cpuHot, memoryHot) in [
          (0, 95.0, 'normal', true, false),
          (60, 20.0, 'critical', false, true),
        ]) {
          final at = DateTime.parse(fixedCapturedAt)
              .add(Duration(seconds: seconds))
              .toIso8601String();
          helper.publish(
            snapshotJson(
              capturedAt: at,
              host: hostSampleJson(
                capturedAt: at,
                cpuPercent: cpu,
                memoryUsedBytes: used,
                memoryPressure: pressure,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final context = tester.element(find.byType(MetricChart).first);
          final calm = Theme.of(context).colorScheme.primary;
          final words = AppLocalizations.of(context)!;

          for (final (kind, title, value, hot) in [
            (
              PanelChartKind.processor,
              'Processor',
              formatMachineCPU(cpu),
              cpuHot,
            ),
            (
              PanelChartKind.memory,
              'Memory',
              formatBytes(words, used),
              memoryHot,
            ),
          ]) {
            Finder inside(Finder finder) => find.descendant(
              of: find.byKey(ValueKey(kind)),
              matching: finder,
            );
            final said = inside(find.text(value));
            expect(said, findsOneWidget, reason: '$kind at $cpu');
            expect(
              tester.widget<Text>(said).style?.color,
              hot ? MetricChart.hotWords(Brightness.light) : calm,
              reason: '$kind at $cpu',
            );
            final name = tester.getRect(inside(find.text(title)));
            final at = tester.getRect(said);
            final chart = tester.getRect(inside(find.byType(MetricChart)));
            expect(at.left, greaterThan(name.right), reason: '$kind');
            expect(at.center.dy, closeTo(name.center.dy, 1), reason: '$kind');
            expect(at.right, closeTo(chart.right, 1), reason: '$kind');
          }
        }
      },
    );

    /// A block left standing over nothing: his own doing, and said in words.
    /// The switch that turns the block itself off is in the same settings.
    testWidgets('a charts block with every row hidden says so', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              for (var row = 1; row <= 6; row++)
                compactBlockJson('charts$row', shown: false),
            ],
          ),
        ),
      );

      expect(find.text('Charts'), findsOneWidget);
      expect(find.text('Every chart row is hidden'), findsOneWidget);
      expect(find.byType(MetricChart), findsNothing);
    });

    testWidgets('new installation draws three rows in their default order', (
      tester,
    ) async {
      await open(tester, snapshot: snapshotJson());
      expect(drawnOrder(tester), [
        'charts',
        'charts1',
        'charts2',
        'charts3',
        'agents',
        'alerts',
        'processes',
        'devices',
        'trackerBacklog',
        'worktrees',
        'changes',
        'git',
        'files',
        'openFiles',
        'mainFiles',
        'trackerWorking',
        'trackerRoutine',
        'trackerReleases',
        'trackerDeferred',
        'trackerArchive',
        'loadDesk',
        'trackerRoutineManual',
        'trackerRoutineOnce',
        'trackerRoutineArchive',
        'queues',
        'machineLoad',
        'trackerRoutineEvent',
      ]);
    });
  });

  /// An agent that stopped and waits for the owner has to be the first thing he
  /// sees — and has to stop being it the moment he has seen it, or answered.
  /// The owner's word of 2026-10-12: «надо для агентов создавать разделы …
  /// а то путаница возникает, когда агентов много», and «по умолчанию - по
  /// папке». See `docs/records/2026-10-12-sections-in-the-agents-block-design.md`.
  group('sections by folder', () {
    /// A session working in [folder]: its own work unless told otherwise.
    Map<String, Object?> at(
      String id,
      String folder, {
      String? name,
      String state = 'working',
      String? waitingSince,
      String? attention,
      bool? own,
      String? project,
    }) => agentSessionJson(
      id: id,
      name: name ?? id,
      project: project,
      cwd: folder,
      cwdBasename: folder.split('/').last,
      state: state,
      stateSource: state == 'waitingInput' ? 'hook' : null,
      waitingSince: waitingSince,
      attention: attention,
      own: own,
    );

    /// A session in [folder] that stopped for the owner and has not been seen.
    Map<String, Object?> calling(String id, String folder, {String? name}) =>
        at(
          id,
          folder,
          name: name,
          state: 'waitingInput',
          waitingSince: '2026-08-24T08:48:00.000Z',
          attention: 'unseen',
        );

    /// The rows standing on the ground of the section of [folder], in order,
    /// out of the names in [wanted].
    List<String?> inSection(
      WidgetTester tester,
      String folder,
      Set<String> wanted,
    ) => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(ValueKey('section-folder:$folder')),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data)
        .where(wanted.contains)
        .toList();

    Future<TestGesture> mouseOver(WidgetTester tester, Finder what) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(what));
      await tester.pump();
      return mouse;
    }

    testWidgets('sessions of one folder share a section, and it stands inside '
        'the block\'s own folder with the rest', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            at('t1', '~/d/tez', name: 'QR'),
            at('t2', '~/d/tez', name: 'hotfix'),
            at('k', '~/d/my/kj', name: 'kj'),
            at('c', '~/d', name: 'codex'),
          ],
        ),
      );

      // One session in `my` opens nothing: its row stands with codex under the
      // folder holding everyone, by the owner's word of 2026-10-14 — «без
      // папки не должно быть сессий». And `tez` stands inside it, by his word
      // of 2026-10-23: «пусть по умолчанию внутренние папки становятся
      // разделами внутри».
      expect(_headings(tester), ['d', 'tez']);
      expect(_names(tester, {'codex', 'kj', 'hotfix', 'QR'}), [
        'codex',
        'kj',
        'hotfix',
        'QR',
      ]);
      expect(inSection(tester, '~/d/tez', {'codex', 'kj', 'hotfix', 'QR'}), [
        'hotfix',
        'QR',
      ]);
      expect(inSection(tester, '~/d', {'codex', 'kj', 'hotfix', 'QR'}), [
        'codex',
        'kj',
        'hotfix',
        'QR',
      ]);
      expect(
        tester.getRect(_heading('tez')).top,
        greaterThanOrEqualTo(tester.getRect(find.text('kj')).bottom),
        reason: 'never a row after a section',
      );
    });

    /// A hatched row stands over the sections inside its own and under its
    /// own rows, by the owner's word of 2026-10-23: «подними чужие сессии над
    /// разделами». From 2026-10-20 it stood under them.
    testWidgets('a hatched row stands over the sections inside its own', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            at('s1', '~/d/my/solo', name: 'one'),
            at('s2', '~/d/my/solo', name: 'two'),
            at('a', '~/d/my', name: 'alien', own: false),
            at('m', '~/d/my', name: 'mine'),
            at('t1', '~/d/tez', name: 'QR'),
            at('t2', '~/d/tez', name: 'hotfix'),
          ],
        ),
      );

      const names = {'alien', 'mine', 'one', 'two'};
      expect(_headings(tester), ['d', 'my', 'solo', 'tez']);
      expect(inSection(tester, '~/d/my', names), [
        'mine',
        'alien',
        'one',
        'two',
      ]);
      expect(
        tester.getRect(find.text('alien')).bottom,
        lessThanOrEqualTo(
          tester
              .getRect(find.byKey(const ValueKey('section-folder:~/d/my/solo')))
              .top,
        ),
      );
    });

    /// «разделы переносить не надо»: a call moves no section, and since
    /// 2026-10-19 no row inside one either — «не выноси призывающие ...
    /// отдельно».
    testWidgets('a call stands by its name in its own section', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            at('a', '~/d/x', name: 'aaa'),
            at('b', '~/d/tez', name: 'bbb'),
            calling('z', '~/d/tez', name: 'zzz'),
          ],
        ),
      );

      expect(_names(tester, {'aaa', 'bbb', 'zzz'}), ['aaa', 'bbb', 'zzz']);
      expect(inSection(tester, '~/d/tez', {'aaa', 'bbb', 'zzz'}), [
        'bbb',
        'zzz',
      ]);
    });

    /// «не выноси ... неотслеживаемые отдельно», 2026-10-19: one he stopped
    /// watching keeps its section and its place by name.
    testWidgets('one he stopped watching stands by its name in its section', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            at('a', '~/d/tez', name: 'aaa'),
            at('z', '~/d/tez', name: 'zzz'),
            at('m', '~/d/x', name: 'mmm'),
          ],
          settings: settingsJson(mutedSessions: ['a']),
        ),
      );

      expect(_names(tester, {'aaa', 'zzz', 'mmm'}), ['mmm', 'aaa', 'zzz']);
      expect(inSection(tester, '~/d/tez', {'aaa', 'zzz'}), ['aaa', 'zzz']);
      // The cup at work, crossed out, by the owner's word of 2026-10-13: «не
      // отслеж: перечёркнутая "работает"». The number beside the control on
      // the block's heading wears it too, once such rows are out of sight.
      expect(
        tester.widget<AgentMark>(find.byKey(const Key('muted-a'))).sign,
        AgentSign.unwatched,
      );
    });

    /// A section is folded so that its quiet rows stop taking room, and a call
    /// is the one row the panel is for.
    testWidgets('a folded section keeps its calls in sight', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            at('b', '~/d/tez', name: 'bbb'),
            calling('z', '~/d/tez', name: 'zzz'),
            at('a', '~/d/x', name: 'aaa'),
          ],
          settings: settingsJson(compactFolded: [agentsFolderFold('~/d/tez')]),
        ),
      );

      expect(_headings(tester), ['d', 'tez +1']);
      expect(find.text('zzz'), findsOneWidget);
      expect(find.text('bbb'), findsNothing);
      expect(find.text('aaa'), findsOneWidget);
      expect(
        tester
            .widget<BlockFoldMark>(
              find.byKey(const Key('section-mark-folder:~/d/tez')),
            )
            .folded,
        isTrue,
      );
    });

    /// And it says how many it keeps out of sight: every session in it but
    /// the calls under its heading, in sections inside it too. His word of
    /// 2026-10-21: «закрытый раздел пусть показывает кол-во скрытых сессий».
    testWidgets('a folded section counts the sessions it hides', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            at('b', '~/d/tez', name: 'bbb'),
            at('c', '~/d/tez/api', name: 'ccc'),
            at('k', '~/d/tez/api', name: 'kkk'),
            calling('z', '~/d/tez', name: 'zzz'),
            at('a', '~/d/x', name: 'aaa'),
            agentSessionJson(id: 'p', name: 'observer', startedBy: 'program'),
            agentSessionJson(id: 'q', name: 'watcher', startedBy: 'program'),
          ],
          settings: settingsJson(
            compactFolded: [agentsFolderFold('~/d/tez'), 'agents_by_program'],
          ),
        ),
      );

      expect(_headings(tester), ['d', 'tez +3', 'Service +2']);
      expect(find.text('zzz'), findsOneWidget);
    });

    testWidgets('a call deep inside stands once under its folded parent', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            calling('z', '~/d/my/solo', name: 'zzz'),
            at('s', '~/d/my/solo', name: 'sss'),
            at('k', '~/d/my/kj', name: 'kj'),
            at('t', '~/d/tez', name: 'tez'),
          ],
          settings: settingsJson(compactFolded: [agentsFolderFold('~/d/my')]),
        ),
      );

      expect(_headings(tester), ['d', 'my +2']);
      expect(find.text('zzz'), findsOneWidget);
      expect(find.text('sss'), findsNothing);
      expect(find.text('kj'), findsNothing);
    });

    /// Sent and forgotten, like every fold: the rows move when the helper's
    /// snapshot arrives.
    testWidgets('a press on a section heading folds it by its folder', (
      tester,
    ) async {
      helper.reply('set_panel_fold', {});
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            at('t1', '~/d/tez', name: 'QR'),
            at('t2', '~/d/tez', name: 'hotfix'),
            at('c', '~/d', name: 'codex'),
          ],
        ),
      );

      await tester.tap(_heading('tez'));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'set_panel_fold',
      );
      expect(request.payload, {
        'name': agentsFolderFold('~/d/tez'),
        'folded': true,
      });
      expect(find.text('QR'), findsNothing, reason: 'folded at once');
    });

    /// «убираем только не отслеживаемые»: hidden, they leave the list and not
    /// the tree. His word of 2026-10-13: «когда неотслеживаемые не
    /// показываются, пусть кол-во сессий в разделах пишется в виде: 2+3 (2 -
    /// работающие, 3 - неотслеживаемые). если есть неотслеживаемые раздел
    /// показывать, даже если нет активных или одна активная».
    testWidgets('hidden, the ones he stopped watching keep their section and '
        'are counted apart', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            at('m1', '~/d/tez', name: 'hushed'),
            at('m2', '~/d/tez', name: 'hushed-too'),
            at('a', '~/d/my/x', name: 'aaa'),
            at('a2', '~/d/my/y', name: 'aaa-too'),
            at('b', '~/d/my/z', name: 'bbb'),
            at('c', '~/d', name: 'codex'),
          ],
          settings: settingsJson(
            mutedSessions: ['m1', 'm2', 'b'],
            compactFolded: ['agents_not_watched'],
          ),
        ),
      );

      expect(_headings(tester), ['d +3', 'my +1', 'tez +2']);
      expect(_mutedCount(tester), '3');
      for (final name in ['hushed', 'hushed-too', 'bbb']) {
        expect(find.text(name), findsNothing);
      }
      expect(inSection(tester, '~/d/my', {'aaa', 'aaa-too'}), [
        'aaa',
        'aaa-too',
      ]);
    });

    /// «…или одна активная»: one session in sight is no section by the rule
    /// of two, and the one put away beside it makes the two.
    testWidgets('a folder of one in sight and one hidden keeps its heading', (
      tester,
    ) async {
      Map<String, Object?> sessions({required bool hidden}) => snapshotJson(
        agents: [
          at('a', '~/d/tez', name: 'aaa'),
          at('m', '~/d/tez', name: 'hushed'),
          at('k', '~/d/my', name: 'kj'),
        ],
        settings: settingsJson(
          mutedSessions: ['m'],
          compactFolded: hidden ? ['agents_not_watched'] : [],
        ),
      );

      await open(tester, snapshot: sessions(hidden: true));

      expect(_headings(tester), ['d +1', 'tez +1']);
      expect(inSection(tester, '~/d/tez', {'aaa', 'hushed', 'kj'}), ['aaa']);

      // In sight they are rows like any other, and the count is one number.
      helper.publish(sessions(hidden: false));
      await tester.pump();
      await tester.pump();

      expect(_headings(tester), ['d', 'tez']);
      expect(inSection(tester, '~/d/tez', {'aaa', 'hushed', 'kj'}), [
        'aaa',
        'hushed',
      ]);
    });

    /// «No agents» would be a false claim about the machine: they are there,
    /// and the control beside the heading says how many. Put away, they keep
    /// their folder's heading, and only the folder he hid takes it with them.
    testWidgets('with all of them hidden the block does not say there are '
        'none', (tester) async {
      Map<String, Object?> sessions({required bool hid}) => snapshotJson(
        agents: [
          at('m1', '~/d/tez', name: 'hushed'),
          at('m2', '~/d/my', name: 'hushed-too'),
        ],
        settings: settingsJson(
          mutedSessions: ['m1', 'm2'],
          compactFolded: [
            'agents_not_watched',
            if (hid) hiddenPlaceFold(agentsFolderFold('~/d')),
          ],
        ),
      );

      await open(tester, snapshot: sessions(hid: false));

      expect(_headings(tester), ['d +2']);
      expect(find.text('No agents'), findsNothing);
      expect(_mutedCount(tester), '2');

      helper.publish(sessions(hid: true));
      await tester.pump();
      await tester.pump();

      expect(_headings(tester), isEmpty);
      expect(find.text('No agents'), findsNothing);
      expect(find.text('Only hidden ones'), findsOneWidget);
      expect(_mutedCount(tester), '2');
    });

    /// Live under the pointer since 2026-11-09, «убирай заморозку»: the tree
    /// takes the newcomers at once, and every section is drawn once — the
    /// shape that took the panel down three times, with a folder for a kind.
    testWidgets('under the pointer a newcomer takes its place at once', (
      tester,
    ) async {
      Map<String, Object?> sessions({required bool more}) => snapshotJson(
        agents: [
          at('t1', '~/d/tez', name: 'QR'),
          at('t2', '~/d/tez', name: 'hotfix'),
          at('k', '~/d/my/kj', name: 'kj'),
          at('c', '~/d', name: 'codex'),
          if (more) ...[
            at('t3', '~/d/tez/sub', name: 'aaa-new'),
            at('k2', '~/d/my/solo', name: 'solo'),
          ],
        ],
      );
      final names = {'QR', 'hotfix', 'kj', 'codex', 'aaa-new', 'solo'};

      await open(tester, snapshot: sessions(more: false));
      await mouseOver(tester, find.text('QR'));

      helper.publish(sessions(more: true));
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(_headings(tester), ['d', 'my', 'tez']);
      expect(_held, findsNothing);
      for (final name in names) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
    });

    testWidgets('hiding them under the pointer puts away what he hid', (
      tester,
    ) async {
      helper.reply('set_panel_fold', {});
      Map<String, Object?> sessions({required bool hidden}) => snapshotJson(
        agents: [
          at('t1', '~/d/tez', name: 'QR'),
          at('t2', '~/d/tez', name: 'hotfix'),
          at('q', '~/d/tez', name: 'quiet'),
          at('c', '~/d', name: 'codex'),
        ],
        settings: settingsJson(
          mutedSessions: ['q'],
          compactFolded: hidden ? ['agents_not_watched'] : [],
        ),
      );
      final names = {'QR', 'hotfix', 'quiet', 'codex'};

      await open(tester, snapshot: sessions(hidden: false));
      expect(_headings(tester), ['d', 'tez']);
      await mouseOver(tester, find.text('QR'));
      await tester.tap(find.byKey(const Key('agents-view')));
      await tester.pump();

      helper.publish(sessions(hidden: true));
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(_names(tester, names), ['codex', 'hotfix', 'QR']);
      expect(_headings(tester), ['d +1', 'tez +1']);
    });

    /// The helper reads the folder off the live process: a session that moves
    /// to another one, or tells it for the first time, moves with it at once,
    /// under the pointer too.
    testWidgets('under the pointer a session that changes folder moves at '
        'once', (tester) async {
      Map<String, Object?> sessions({required bool moved}) => snapshotJson(
        agents: [
          at('t1', '~/d/tez', name: 'QR'),
          at('t2', moved ? '~/d/my/sub' : '~/d/tez', name: 'hotfix'),
          at('k1', '~/d/my/kj', name: 'kj'),
          at('k2', '~/d/my/solo', name: 'solo'),
        ],
      );
      final names = {'QR', 'hotfix', 'kj', 'solo'};

      await open(tester, snapshot: sessions(moved: false));
      await mouseOver(tester, find.text('QR'));

      helper.publish(sessions(moved: true));
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(_headings(tester), ['d', 'my']);
      expect(inSection(tester, '~/d/my', names), ['hotfix', 'kj', 'solo']);
    });

    /// A codex window closed under the pointer leaves its conversation on
    /// codex's server, a row of its own with the same thread: it takes the
    /// window's place, with no ghost of the window above it. The owner's
    /// picture of 2026-10-26, 02:39.
    testWidgets('under the pointer a codex window closed gives its place to '
        'its conversation', (tester) async {
      const thread = '01a174fc-989c-7ec3-8e47-77cae6358bc1';
      Map<String, Object?> sessions({required bool closed}) => snapshotJson(
        agents: [
          at('a', '~/d/tez', name: 'aaa'),
          if (closed)
            agentSessionJson(
              id: 'thread-codex-$thread',
              name: 'bubble',
              cwd: '~/d/tez',
              cwdBasename: 'tez',
              pid: null,
              threadId: thread,
            )
          else
            agentSessionJson(
              id: 'w',
              name: 'bubble',
              cwd: '~/d/tez',
              cwdBasename: 'tez',
              state: 'working',
              tty: 'ttys004',
              threadId: thread,
            ),
          at('c', '~/d/tez', name: 'ccc'),
          // A section under it, so that the pointer stays on the block.
          at('z1', '~/d/zed', name: 'zed-one'),
          at('z2', '~/d/zed', name: 'zed-two'),
        ],
      );
      final names = {'aaa', 'bubble', 'ccc'};

      await open(tester, snapshot: sessions(closed: false));
      await mouseOver(tester, find.text('aaa'));

      helper.publish(sessions(closed: true));
      await tester.pump();
      await tester.pump();

      expect(inSection(tester, '~/d/tez', names), ['aaa', 'bubble', 'ccc']);
      expect(find.textContaining('bubble'), findsOneWidget);
    });

    /// A folded section shows the families that call, and a family is still
    /// calling while any of its sessions is: one call answered leaves the
    /// other where it was.
    testWidgets('one call answered under a folded heading leaves the other '
        'call of its family', (tester) async {
      helper.reply('acknowledge_session', {'changed': true});
      Map<String, Object?> sessions({required bool seen}) => snapshotJson(
        agents: [
          calling('r', '~/d/tez', name: 'rrr'),
          agentSessionJson(
            id: 'k',
            name: 'kid',
            cwd: '~/d/tez',
            cwdBasename: 'tez',
            state: 'waitingInput',
            stateSource: 'hook',
            waitingSince: '2026-08-24T08:49:00.000Z',
            attention: seen ? 'seen' : 'unseen',
            parentSessionName: 'rrr',
            parentSessionId: 'r',
          ),
          at('b', '~/d/tez', name: 'bbb'),
          // A section under it, so that the pointer stays on the block
          // whatever happens to the rows above.
          at('z1', '~/d/zed', name: 'zed-one'),
          at('z2', '~/d/zed', name: 'zed-two'),
        ],
        settings: settingsJson(compactFolded: [agentsFolderFold('~/d/tez')]),
      );

      await open(tester, withCentre: true, snapshot: sessions(seen: false));
      expect(_headings(tester), ['d', 'tez +1', 'zed']);
      expect(
        find.descendant(
          of: find.byType(AgentsBlock),
          matching: find.text('rrr'),
        ),
        findsOneWidget,
      );
      expect(find.text('› kid'), findsOneWidget);
      expect(find.text('bbb'), findsNothing);
      await mouseOver(tester, find.text('› kid'));
      // The buttons are in the card, which opens once the pointer rests.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('row-seen-k')));
      await tester.pump();

      helper.publish(sessions(seen: true));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(AgentsBlock),
          matching: find.text('rrr'),
        ),
        findsOneWidget,
        reason: 'it is still calling',
      );
      expect(find.byKey(const Key('unseen-r')), findsOneWidget);

      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(AgentsBlock),
          matching: find.text('rrr'),
        ),
        findsOneWidget,
      );
    });

    /// What the helper does by itself under the pointer, with the folders in
    /// it: a hidden session it stops keeping silent comes into sight in the
    /// section it was counted in, and the headings say so.
    testWidgets('a hidden silence the helper lifts under the pointer comes '
        'into sight where it was counted', (tester) async {
      Map<String, Object?> sessions({required bool muted}) => snapshotJson(
        agents: [
          at('t1', '~/d/tez', name: 'QR'),
          at('t2', '~/d/tez', name: 'hotfix'),
          at('q', '~/d/tez', name: 'quiet'),
          at('m', '~/d/my/kj', name: 'kj'),
          at('m2', '~/d/my/solo', name: 'solo'),
          at('c', '~/d', name: 'codex'),
        ],
        settings: settingsJson(
          mutedSessions: muted ? ['q', 'm', 'm2'] : ['m2'],
          compactFolded: ['agents_not_watched'],
        ),
      );
      final names = {'QR', 'hotfix', 'quiet', 'kj', 'solo', 'codex'};

      await open(tester, snapshot: sessions(muted: true));
      expect(_headings(tester), ['d +3', 'my +2', 'tez +1']);
      final mouse = await mouseOver(tester, find.text('QR'));

      helper.publish(sessions(muted: false));
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(_headings(tester), ['d +1', 'my +1', 'tez']);
      expect(inSection(tester, '~/d/tez', names), ['hotfix', 'QR', 'quiet']);
      expect(inSection(tester, '~/d/my', names), ['kj']);
      expect(find.text('solo'), findsNothing, reason: 'still hidden');

      await mouse.moveTo(const Offset(140, 4));
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(_headings(tester), ['d +1', 'my +1', 'tez']);
    });

    /// His word of 2026-10-21: «не только заголовку, а всему разделу. чтобы
    /// пользователю проще было ориентироваться». See
    /// `docs/records/2026-10-21-section-colours-design.md`.
    group('the colour of a section', () {
      final my = agentsFolderFold('~/d/my');
      final tez = agentsFolderFold('~/d/tez');
      const regress = {'id': 's1', 'folder': '~/d/tez', 'name': 'регресс'};

      Map<String, Object?> folders({
        List<Map<String, Object?>>? colours,
        bool tag = false,
      }) => snapshotJson(
        agents: [
          at('t1', '~/d/tez', name: 'QR'),
          at('t2', '~/d/tez', name: 'hotfix'),
          at('k1', '~/d/my', name: 'kj'),
          at('k2', '~/d/my', name: 'solo'),
        ],
        settings: settingsJson(
          sectionColours: colours,
          agentSections: tag ? [regress] : null,
          sessionSections: tag ? {'t1': 's1'} : null,
          // Set apart, so that its sections stand at the top with a band.
          compactFolded: [agentsApartFold('~/d')],
        ),
      );

      Brightness ground(WidgetTester tester) =>
          Theme.of(tester.element(find.byType(AgentsBlock))).brightness;

      /// The band under a section's heading: its colour in OKLCH over the
      /// section's ground ([headingBand]).
      Color? band(WidgetTester tester, String id) =>
          (tester
                      .widget<DecoratedBox>(
                        find.byKey(ValueKey('section-band-$id')),
                      )
                      .decoration
                  as BoxDecoration)
              .color;

      Color tinted(WidgetTester tester, SectionHue hue, {int step = 0}) =>
          headingBand(
            Theme.of(tester.element(find.byType(AgentsBlock))),
            SectionPaint(
              hue: hue,
              step: step,
              byOwner: false,
            ).colour(ground(tester)),
            depth: step,
          );

      /// The line round a section inside another, which has no band: its
      /// colour at 50 %.
      Color? outline(WidgetTester tester, String id) =>
          ((tester
                              .widget<DecoratedBox>(
                                find
                                    .descendant(
                                      of: find.byKey(ValueKey('section-$id')),
                                      matching: find.byType(DecoratedBox),
                                    )
                                    .first,
                              )
                              .decoration
                          as BoxDecoration)
                      .border
                  as Border?)
              ?.top
              .color;

      Color outlined(WidgetTester tester, SectionHue hue, {int step = 0}) =>
          SectionPaint(
            hue: hue,
            step: step,
            byOwner: false,
          ).colour(ground(tester)).withValues(alpha: 0.5);

      AgentMark circleOf(WidgetTester tester, Finder circle) =>
          tester.widget<AgentMark>(
            find.descendant(of: circle, matching: find.byType(AgentMark)),
          );

      List<Map<String, Object?>> sent() => [
        for (final request in helper.requests)
          if (request.type == 'set_section_colour') request.payload,
      ];

      /// His word of 2026-10-21: «добавь серый, чтобы был вариант, похожий на
      /// предыдущий. и он пусть будет по умолчанию. т.е. убери случайный выбор
      /// цвета для папки».
      testWidgets('a section nobody coloured is grey, a colour like the '
          'rest, and nothing is written', (tester) async {
        await open(tester, snapshot: folders(tag: true));
        await tester.pump();

        // `d`, set apart with nobody of its own, stands nowhere (task 409).
        expect(_headings(tester), ['my', 'tez', 'регресс']);
        expect(band(tester, 'folder:~/d/my'), tinted(tester, SectionHue.grey));
        expect(
          outline(tester, 'section:s1'),
          outlined(tester, SectionHue.grey, step: 1),
        );
        expect(
          _headingColour(tester, 'my'),
          const SectionPaint(
            hue: SectionHue.grey,
            step: 0,
            byOwner: false,
          ).words(ground(tester)),
        );
        expect(sent(), isEmpty);
      });

      testWidgets('his colour is the section\'s; one the panel once wrote '
          'is not read', (tester) async {
        await open(
          tester,
          snapshot: folders(
            colours: [
              sectionColourJson(my, 'green'),
              // As a helper of an older build still sends it.
              {'name': tez, 'colour': 'red', 'by_owner': false},
            ],
          ),
        );

        expect(band(tester, 'folder:~/d/my'), tinted(tester, SectionHue.green));
        expect(band(tester, 'folder:~/d/tez'), tinted(tester, SectionHue.grey));
      });

      /// The section every session stands in goes to the window, for the line
      /// of state to wear its colours: «сделай цвета статуса как раздела
      /// в Агентах» (the owner, 2026-11-09).
      testWidgets('the block tells the window every session\'s section', (
        tester,
      ) async {
        final sections = SessionSections();
        addTearDown(sections.dispose);
        await open(
          tester,
          snapshot: folders(
            colours: [sectionColourJson(my, 'green')],
            tag: true,
          ),
          sections: sections,
        );

        const green = SectionPaint(
          hue: SectionHue.green,
          step: 0,
          byOwner: true,
        );
        const grey = SectionPaint(
          hue: SectionHue.grey,
          step: 0,
          byOwner: false,
        );
        expect(sections.value, {
          'k1': (paint: green, depth: 0),
          'k2': (paint: green, depth: 0),
          // In his section inside the folder's, a step on from its grey.
          't1': (
            paint: const SectionPaint(
              hue: SectionHue.grey,
              step: 1,
              byOwner: false,
            ),
            depth: 1,
          ),
          't2': (paint: grey, depth: 0),
        });
      });

      /// «цвет названия агента в процессах и карточках (и везде, где мы
      /// пишем название сессии, кроме названия карточки агента) бери из
      /// цветов в панели агентов» (2026-11-09).
      testWidgets('a session named on a process row wears its section\'s '
          'colour', (tester) async {
        final sections = SessionSections();
        addTearDown(sections.dispose);
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('k1', '~/d/my', name: 'kj'),
              at('k2', '~/d/my', name: 'solo'),
            ],
            topConsumers: [
              topConsumerJson(
                programName: 'grep',
                cpuCores: 1.0,
                pid: 50941,
                sessionId: 'k1',
                sessionName: 'kj',
              ),
            ],
            settings: settingsJson(
              sectionColours: [sectionColourJson(my, 'green')],
              compactFolded: [agentsApartFold('~/d')],
            ),
          ),
          sections: sections,
        );
        await tester.pump();

        final coloured = <String, Color?>{};
        tester.widget<Text>(_row('kj: grep')).textSpan!.visitChildren((span) {
          if (span is TextSpan && (span.text ?? '').isNotEmpty) {
            coloured[span.text!] = span.style?.color;
          }
          return true;
        });
        expect(
          coloured['kj:'],
          const SectionPaint(
            hue: SectionHue.green,
            step: 0,
            byOwner: true,
          ).words(ground(tester)),
        );
      });

      /// His word of 2026-10-21: «сделай карточку сессий цвета раздела».
      testWidgets('the card of a session stands on its section\'s ground', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: folders(colours: [sectionColourJson(my, 'green')]),
        );
        await mouseOver(tester, find.text('kj'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        final theme = Theme.of(tester.element(find.byType(AgentsBlock)));
        final surface = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(AgentHoverCard),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(
          surface.color,
          tintedGround(
            theme,
            SectionPaint(
              hue: SectionHue.green,
              step: 0,
              byOwner: true,
            ).colour(theme.brightness),
          ),
        );
      });

      /// His word of 2026-10-21: «тихий цвет в карточках как тихий цвет в
      /// рядах (0.1)».
      testWidgets('the quiet words of a card are its row\'s quiet words', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: folders(colours: [sectionColourJson(my, 'green')]),
        );
        await mouseOver(tester, find.text('kj'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        final theme = Theme.of(tester.element(find.byType(AgentsBlock)));
        final green = SectionPaint(
          hue: SectionHue.green,
          step: 0,
          byOwner: true,
        ).colour(theme.brightness);
        final colours = <Color?>{};
        for (final text in tester.widgetList<RichText>(
          find.descendant(
            of: find.byType(AgentHoverCard),
            matching: find.byType(RichText),
          ),
        )) {
          text.text.visitChildren((span) {
            colours.add(span.style?.color);
            return true;
          });
        }
        expect(
          colours,
          contains(quietIn(theme, theme.textTheme.bodySmall, green)?.color),
        );
        expect(colours, isNot(contains(theme.colorScheme.onSurfaceVariant)));
      });

      /// A section inside another stands on a ground of its own, by his word
      /// of 2026-10-23, «у внутренних разделов пусть будет собственный фон,
      /// а не прозрачный», and the card of a session in it stands on that
      /// ground, as every card stands on its row's.
      testWidgets('the card of a session in a section inside another stands '
          'on that section\'s ground', (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a1', '~/d/my/kokjai', name: 'kj'),
              at('a2', '~/d/my/kokjai', name: 'kjb'),
              at('a3', '~/d/my', name: 'solo'),
              at('a4', '~/d/my/bible', name: 'bible'),
              at('t1', '~/d/tez', name: 'QR'),
            ],
            settings: settingsJson(
              sectionColours: [sectionColourJson(my, 'green')],
            ),
          ),
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('section-folder:~/d/my')),
            matching: find.byKey(
              const ValueKey('section-folder:~/d/my/kokjai'),
            ),
          ),
          findsOneWidget,
        );
        await mouseOver(tester, find.text('kj'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        final theme = Theme.of(tester.element(find.byType(AgentsBlock)));
        final surface = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(AgentHoverCard),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(
          surface.color,
          tintedGround(
            theme,
            SectionPaint(
              hue: SectionHue.green,
              step: 1,
              byOwner: false,
            ).colour(theme.brightness),
            depth: 2,
          ),
        );
      });

      /// His word of 2026-10-21: «сейчас цвет текста в рядах кажется серый.
      /// мы можем сделать, чтобы цвет соответствовал цвету раздела».
      testWidgets('the quiet words of a row lean to its section\'s colour', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              for (final (id, name, slot) in [
                ('k1', 'kj', 'c1'),
                ('k2', 'solo', 'c2'),
              ])
                agentSessionJson(
                  id: id,
                  name: name,
                  cwd: '~/d/my',
                  cwdBasename: 'my',
                  accountSlot: slot,
                ),
            ],
            settings: settingsJson(
              sectionColours: [sectionColourJson(my, 'green')],
            ),
          ),
        );

        final theme = Theme.of(tester.element(find.byType(AgentsBlock)));
        final grey = quieted(theme, theme.textTheme.bodySmall)!.color;
        final green = SectionPaint(
          hue: SectionHue.green,
          step: 0,
          byOwner: true,
        ).colour(theme.brightness);
        expect(
          tester.widget<Text>(find.text('c1')).style?.color,
          Color.lerp(grey, green, 0.1),
        );
      });

      /// His word of 2026-10-24: «сделай значки для claude и codex. добавляй
      /// их после названия сессии перед акаунтом, если в панели есть и codex,
      /// и claude. скрытые тоже считаются». Then a column of its own, «перенеси
      /// значки в отдельную колонку между значком состояния и названием», and
      /// on 2026-11-06 right before the name and with no condition: «в панели
      /// агентов надо тоже сделать значок рядом с названием, а не отдельной
      /// колонкой. и показывать его всегда без условий».
      testWidgets('a row names its program right before its name, always', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              agentSessionJson(
                id: 'k1',
                vendor: 'claude',
                name: 'kj',
                cwd: '~/d/my',
                cwdBasename: 'my',
                accountSlot: 'c1',
              ),
            ],
          ),
        );

        // One claude and no codex on the panel, and the sign is there.
        final mark = tester.widget<VendorMark>(find.byType(VendorMark));
        expect(mark.vendor, AgentVendor.claude);
        // Bright, in Claude's own colour.
        expect(mark.color, claudeColour);
        final sign = tester.getRect(find.byType(VendorMark));
        // The state's mark: the one on the same line, left of the sign.
        final onTheLine = [
          for (final mark in find.byType(AgentMark).evaluate())
            if (mark.renderObject case final RenderBox box)
              box.localToGlobal(Offset.zero) & box.size,
        ].where((rect) => (rect.center.dy - sign.center.dy).abs() < 3);
        expect(onTheLine, isNotEmpty);
        expect(
          sign.left,
          greaterThan(onTheLine.map((rect) => rect.right).reduce(math.min)),
        );
        final name = tester.getRect(find.text('kj'));
        expect(sign.right, lessThan(name.left));
        expect(
          name.left - sign.right,
          lessThanOrEqualTo(4),
          reason: 'beside the name',
        );
        // Level with the letters of the name's line, as every sign beside
        // words is set (`test/shared/sign_beside_test.dart` measures it on
        // SF).
        final beside = tester.widget<SignBeside>(
          find.ancestor(
            of: find.byType(VendorMark),
            matching: find.byType(SignBeside),
          ),
        );
        final text = tester.widget<Text>(find.text('kj'));
        expect(beside.style?.fontSize, text.style?.fontSize);
      });

      /// His word of 2026-10-21: «добавь немного цвета раздела белому цвету
      /// рядов».
      testWidgets('the name of a row leans a little to its section\'s colour', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              agentSessionJson(
                id: 'k1',
                name: 'kj',
                cwd: '~/d/my',
                cwdBasename: 'my',
              ),
            ],
            settings: settingsJson(
              sectionColours: [sectionColourJson(my, 'green')],
            ),
          ),
        );

        final theme = Theme.of(tester.element(find.byType(AgentsBlock)));
        final green = SectionPaint(
          hue: SectionHue.green,
          step: 0,
          byOwner: true,
        ).colour(theme.brightness);
        expect(
          tester.widget<Text>(find.text('kj')).style?.color,
          Color.lerp(theme.textTheme.bodySmall?.color, green, 0.1),
        );
      });

      /// His words of 2026-10-21: «можем такой же цвет сделать у всех
      /// неактивных значков» and «кол-во скрытых сессий таким же цветом».
      testWidgets('a mark that asks nothing is in the quietest word\'s '
          'colour, and the count of the hidden rows in the quiet one', (
        tester,
      ) async {
        Map<String, Object?> muted({required bool tucked}) => snapshotJson(
          agents: [
            at('t1', '~/d/tez', name: 'QR'),
            at('t2', '~/d/tez', name: 'hotfix'),
            at('k1', '~/d/my', name: 'kj'),
            at('k2', '~/d/my', name: 'solo'),
          ],
          settings: settingsJson(
            sectionColours: [sectionColourJson(my, 'green')],
            mutedSessions: ['k2'],
            compactFolded: tucked ? ['agents_not_watched'] : null,
          ),
        );
        await open(tester, snapshot: muted(tucked: false));

        final theme = Theme.of(tester.element(find.byType(AgentsBlock)));
        final green = SectionPaint(
          hue: SectionHue.green,
          step: 0,
          byOwner: true,
        ).colour(theme.brightness);
        final quietest = quietIn(
          theme,
          theme.textTheme.bodySmall,
          green,
          further: true,
        )?.color;
        expect(
          tester.widget<AgentMark>(find.byKey(const Key('muted-k2'))).color,
          quietest,
        );

        helper.publish(muted(tucked: true));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('section-put-away-folder:~/d/my')),
              )
              .style
              ?.color,
          quietIn(
            theme,
            theme.textTheme.bodySmall,
            green,
            lean: countTint,
          )?.color,
        );
      });

      /// The block's own folder folds by a name of its own, and keeps its
      /// colour by the folder's: one project, one colour, whatever its
      /// neighbours.
      testWidgets('a folder keeps its colour when it becomes the block\'s '
          'own and back', (tester) async {
        helper.reply('set_section_colour', {});
        final alone = snapshotJson(
          agents: [
            at('k1', '~/d/my', name: 'kj'),
            at('k2', '~/d/my', name: 'solo'),
          ],
          settings: settingsJson(
            sectionColours: [sectionColourJson(my, 'green')],
          ),
        );
        await open(tester, snapshot: alone);

        expect(_headings(tester), ['my']);
        expect(band(tester, 'folder:~/d/my'), tinted(tester, SectionHue.green));

        await _cardOfSection(tester, _heading('my'));
        await tester.tap(find.byKey(const Key('section-colour-folder:~/d/my')));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('section-colour-folder:~/d/my-pink')),
        );
        await tester.pump();
        expect(sent().single['name'], my);
      });

      testWidgets('a tag takes its folder\'s colour a step on, and the name '
          'and the sign take the section\'s', (tester) async {
        await open(
          tester,
          snapshot: folders(
            tag: true,
            colours: [sectionColourJson(tez, 'teal')],
          ),
        );

        expect(
          outline(tester, 'section:s1'),
          outlined(tester, SectionHue.teal, step: 1),
        );
        final colour = SectionPaint(
          hue: SectionHue.teal,
          step: 1,
          byOwner: false,
        ).words(ground(tester));
        expect(_headingColour(tester, 'регресс'), colour);
        expect(
          tester
              .widget<AgentMark>(
                find.descendant(
                  of: find.byKey(const ValueKey('section-heading-section:s1')),
                  matching: find.byType(AgentMark),
                ),
              )
              .color,
          colour,
        );
        expect(sent(), isEmpty);
      });

      testWidgets(
        'the circle in the card opens the set there, and a pick is his',
        (tester) async {
          helper.reply('set_section_colour', {});
          await open(tester, snapshot: folders());
          final circle = find.byKey(const Key('section-colour-folder:~/d/my'));
          expect(circle, findsNothing);

          await _cardOfSection(tester, _heading('my'));
          expect(circle, findsOneWidget);
          expect(
            circleOf(tester, circle).sign,
            AgentSign.swatchRing,
            reason: 'nobody chose it',
          );
          expect(
            circleOf(tester, circle).color,
            sectionHueColour(SectionHue.grey, ground(tester)),
          );
          await tester.tap(circle);
          await tester.pump();

          for (final hue in SectionHue.values) {
            expect(
              find.descendant(
                of: find.byType(SectionHoverCard),
                matching: find.byKey(
                  Key('section-colour-folder:~/d/my-${hue.name}'),
                ),
              ),
              findsOneWidget,
              reason: hue.name,
            );
          }
          // Each colour says its name, as the owner asked on 2026-11-01;
          // only the circle that opens the set says what it is for.
          for (final name in ['Grey', 'Sky', 'Indigo', 'Violet', 'Pink']) {
            expect(find.byTooltip(name), findsOneWidget, reason: name);
          }
          expect(find.byTooltip('Section colour'), findsOneWidget);
          expect(
            find.byKey(const Key('section-colour-reset-folder:~/d/my')),
            findsNothing,
          );

          await tester.tap(
            find.byKey(const Key('section-colour-folder:~/d/my-blue')),
          );
          await tester.pump();

          expect(sent(), [
            {'name': my, 'colour': 'blue', 'path': '~/d/my'},
          ]);
          expect(
            band(tester, 'folder:~/d/my'),
            tinted(tester, SectionHue.blue),
            reason: 'at once, before the answer',
          );
          expect(
            find.byKey(const Key('section-colour-folder:~/d/my-blue')),
            findsNothing,
            reason: 'closed on a pick',
          );
        },
      );

      testWidgets('a pick the helper refused is not drawn', (tester) async {
        helper.refuse(
          'set_section_colour',
          code: 'unknown_type',
          message: 'Unknown saqlume request type',
        );
        await open(tester, snapshot: folders());

        await _cardOfSection(tester, _heading('my'));
        await tester.tap(find.byKey(const Key('section-colour-folder:~/d/my')));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('section-colour-folder:~/d/my-blue')),
        );
        await tester.pump();
        await tester.pump();

        expect(sent().single['colour'], 'blue');
        expect(band(tester, 'folder:~/d/my'), tinted(tester, SectionHue.grey));
      });

      testWidgets(
        'his colour fills the circle, and «as it was» takes it away',
        (tester) async {
          helper.reply('set_section_colour', {});
          await open(
            tester,
            snapshot: folders(colours: [sectionColourJson(my, 'violet')]),
          );
          expect(
            band(tester, 'folder:~/d/my'),
            tinted(tester, SectionHue.violet),
          );

          await _cardOfSection(tester, _heading('my'));
          final circle = find.byKey(const Key('section-colour-folder:~/d/my'));
          expect(circleOf(tester, circle).sign, AgentSign.swatch);
          await tester.tap(circle);
          await tester.pump();
          final reset = find.byKey(
            const Key('section-colour-reset-folder:~/d/my'),
          );
          expect(reset, findsOneWidget);

          await tester.tap(reset);
          await tester.pump();

          expect(sent(), [
            {'name': my, 'colour': null, 'path': '~/d/my'},
          ]);
          expect(
            band(tester, 'folder:~/d/my'),
            tinted(tester, SectionHue.grey),
            reason: 'grey again',
          );
        },
      );

      testWidgets('the set closes with the card, and on a second press', (
        tester,
      ) async {
        await open(tester, snapshot: folders());
        final red = find.byKey(const Key('section-colour-folder:~/d/my-red'));
        final circle = find.byKey(const Key('section-colour-folder:~/d/my'));

        final mouse = await _cardOfSection(tester, _heading('my'));
        // Over to the card, as a hand goes to a button in it.
        await mouse.moveTo(tester.getCenter(circle));
        await tester.pump();
        await tester.tap(circle);
        await tester.pump();
        expect(red, findsOneWidget);
        await tester.tap(circle);
        await tester.pump();
        expect(red, findsNothing, reason: 'a second press');

        await tester.tap(circle);
        await tester.pump();
        expect(red, findsOneWidget);
        // Off the card and the side: the card waits for the rest of the move.
        await mouse.moveTo(const Offset(140, 4));
        await tester.pump(Duration.zero);
        expect(red, findsNothing, reason: 'gone with the card');
        await _cardOfSection(tester, _heading('tez'), mouse: mouse);
        expect(red, findsNothing, reason: 'not in the card of another one');
        await mouse.moveTo(const Offset(140, 4));
        await tester.pump(Duration.zero);
        await _cardOfSection(tester, _heading('my'), mouse: mouse);
        expect(red, findsNothing, reason: 'not open again by itself');
      });
    });

    /// His word of 2026-10-13: «надо сделать возможность прятать весь раздел -
    /// сессии внутри него при этом остаются такими как были. при появлении
    /// призыва - раздел показывать». And his choice the same minute of where
    /// one he hid stays: with the sessions he stopped watching, behind the one
    /// control in the block's heading.
    group('hiding a section', () {
      final tezHidden = hiddenPlaceFold(agentsFolderFold('~/d/tez'));

      Map<String, Object?> folders({
        List<String> folded = const [],
        bool call = false,
        List<String> muted = const [],
      }) => snapshotJson(
        agents: [
          at('t1', '~/d/tez', name: 'QR'),
          call
              ? calling('t2', '~/d/tez', name: 'hotfix')
              : at('t2', '~/d/tez', name: 'hotfix'),
          at('k1', '~/d/my', name: 'kj'),
          at('k2', '~/d/my', name: 'solo'),
        ],
        settings: settingsJson(mutedSessions: muted, compactFolded: folded),
      );

      /// His word of 2026-10-23, 23:06: «оставь плюс на заголовке, остальное
      /// в карточку».
      testWidgets('the heading of a section opens its card, with its buttons '
          'in it', (tester) async {
        await open(tester, snapshot: folders());
        final card = find.byType(SectionHoverCard);
        final heading = find.byKey(
          const ValueKey('section-heading-folder:~/d/tez'),
        );
        expect(card, findsNothing);

        await _cardOfSection(tester, _heading('tez'));
        expect(card, findsOneWidget);
        for (final fact in ['tez', '~/d/tez', '2 sessions']) {
          expect(
            find.descendant(of: card, matching: find.text(fact)),
            findsOneWidget,
            reason: fact,
          );
        }
        expect(
          find.descendant(
            of: card,
            matching: find.text('The section is hidden'),
          ),
          findsNothing,
        );

        for (final key in [
          'section-colour-folder:~/d/tez',
          'section-hide-folder:~/d/tez',
        ]) {
          final button = find.byKey(Key(key));
          expect(button, findsOneWidget, reason: key);
          expect(
            find.ancestor(of: button, matching: heading),
            findsNothing,
            reason: '$key is in the card',
          );
        }
        expect(
          find.descendant(of: heading, matching: find.byType(RowAction)),
          findsNothing,
          reason: 'none left on the heading',
        );

        final circle = find.byKey(const Key('section-colour-folder:~/d/tez'));
        await tester.tap(circle);
        await tester.pump();
        expect(
          find.descendant(
            of: card,
            matching: find.byKey(
              const Key('section-colour-folder:~/d/tez-red'),
            ),
          ),
          findsOneWidget,
          reason: 'the set opens in the card',
        );
      });

      testWidgets('the card of a hidden section in sight for a call says it '
          'is hidden', (tester) async {
        await open(tester, snapshot: folders(folded: [tezHidden], call: true));
        expect(_headings(tester), contains('tez'));

        await _cardOfSection(tester, _heading('tez'));
        expect(
          find.descendant(
            of: find.byType(SectionHoverCard),
            matching: find.text('The section is hidden'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('section-unhide-folder:~/d/tez')),
          findsOneWidget,
        );
      });

      testWidgets('the card of a section offers to hide it', (tester) async {
        helper.reply('set_panel_fold', {});
        await open(tester, snapshot: folders());
        final hide = find.byKey(const Key('section-hide-folder:~/d/tez'));
        expect(hide, findsNothing);

        await _cardOfSection(tester, _heading('tez'));
        expect(hide, findsOneWidget);
        expect(
          tester
              .widget<AgentMark>(
                find.descendant(of: hide, matching: find.byType(AgentMark)),
              )
              .sign,
          AgentSign.eyeShut,
        );
        expect(
          find.byKey(const Key('section-hide-folder:~/d/my')),
          findsNothing,
        );

        await tester.tap(hide);
        await tester.pumpAndSettle();

        final request = helper.requests.lastWhere(
          (request) => request.type == 'set_panel_fold',
        );
        expect(request.payload, {'name': tezHidden, 'folded': true});
        expect(find.text('QR'), findsOneWidget, reason: 'nothing on hope');
      });

      testWidgets('one he hid leaves the panel and is counted by the control '
          'in the heading', (tester) async {
        await open(
          tester,
          snapshot: folders(folded: [tezHidden, 'agents_not_watched']),
        );

        expect(_headings(tester), ['d +2', 'my']);
        expect(find.text('QR'), findsNothing);
        expect(find.text('hotfix'), findsNothing);
        // No session he stopped watching, and the number beside the control
        // is the two of the section he hid.
        expect(_mutedCount(tester), '2');
      });

      testWidgets('a session is counted once, hidden with its section and '
          'not watched', (tester) async {
        await open(
          tester,
          snapshot: folders(
            folded: [tezHidden, 'agents_not_watched'],
            muted: ['t1', 'k1'],
          ),
        );

        expect(_headings(tester), ['d +3', 'my +1']);
        expect(_mutedCount(tester), '3');
      });

      testWidgets('shown, one he hid stands faded with a button that brings '
          'it back', (tester) async {
        helper.reply('set_panel_fold', {});
        await open(tester, snapshot: folders(folded: [tezHidden]));

        expect(_headings(tester), ['d', 'my', 'tez']);
        expect(_faded(_heading('tez')), isTrue);
        expect(_faded(find.text('QR')), isTrue);
        expect(_faded(_heading('my')), isFalse);
        expect(_faded(find.text('kj')), isFalse);
        // In sight, so no number beside the control: it counts what is not.
        expect(_mutedCount(tester), isNull);

        await _cardOfSection(tester, _heading('tez'));
        final back = find.byKey(const Key('section-unhide-folder:~/d/tez'));
        expect(back, findsOneWidget);
        expect(_faded(back), isFalse, reason: 'the button is what he came for');
        expect(
          find.byKey(const Key('section-hide-folder:~/d/tez')),
          findsNothing,
        );

        await tester.tap(back);
        await tester.pumpAndSettle();

        final request = helper.requests.lastWhere(
          (request) => request.type == 'set_panel_fold',
        );
        expect(request.payload, {'name': tezHidden, 'folded': false});
      });

      testWidgets('a row of one he hid stands whole under the pointer', (
        tester,
      ) async {
        await open(tester, snapshot: folders(folded: [tezHidden]));
        expect(_faded(find.text('QR')), isTrue);

        await mouseOver(tester, find.text('QR'));

        expect(_faded(find.text('QR')), isFalse);
        expect(_faded(find.text('hotfix')), isTrue);
      });

      testWidgets('a call brings one he hid back as its name and the call', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: folders(
            folded: [tezHidden, 'agents_not_watched'],
            call: true,
          ),
        );

        expect(_headings(tester), ['d +2', 'my', 'tez']);
        expect(find.text('hotfix'), findsOneWidget);
        expect(find.text('QR'), findsNothing, reason: 'it does not call');
        expect(_faded(_heading('tez')), isTrue);
        expect(_faded(find.text('hotfix')), isFalse, reason: 'a call is whole');
        expect(find.byKey(const Key('unseen-t2')), findsOneWidget);
        // The fold that keeps the rest away is not the section's own.
        expect(
          find.byKey(const Key('section-mark-folder:~/d/tez')),
          findsNothing,
        );
      });

      testWidgets('the name a call brought back takes no press and offers '
          'the way back', (tester) async {
        helper.reply('set_panel_fold', {});
        final host = _RecordingHost();
        await open(
          tester,
          snapshot: folders(
            folded: [tezHidden, 'agents_not_watched'],
            call: true,
          ),
          host: host,
        );
        final folds = helper.requests
            .where((request) => request.type == 'set_panel_fold')
            .length;

        await tester.tap(_heading('tez'));
        await tester.pumpAndSettle();

        expect(
          helper.requests.where((request) => request.type == 'set_panel_fold'),
          hasLength(folds),
        );
        expect(host.sections, isEmpty, reason: 'nor the block\'s own press');

        await _cardOfSection(tester, _heading('tez'));
        expect(
          find.byKey(const Key('section-unhide-folder:~/d/tez')),
          findsOneWidget,
        );
        expect(_carried(_heading('tez')), findsNothing);
      });

      testWidgets('shown, a call in one he hid stands whole among faded rows', (
        tester,
      ) async {
        await open(tester, snapshot: folders(folded: [tezHidden], call: true));

        expect(_faded(find.text('hotfix')), isFalse);
        expect(_faded(find.text('QR')), isTrue);
        expect(
          find.byKey(const Key('section-mark-folder:~/d/tez')),
          findsOneWidget,
          reason: 'shown, it folds like any other',
        );
      });

      testWidgets('one he hid inside another is counted apart in its parent', (
        tester,
      ) async {
        final soloHidden = hiddenPlaceFold(agentsFolderFold('~/d/my/solo'));
        Map<String, Object?> nested({required bool tucked}) => snapshotJson(
          agents: [
            at('a', '~/d/my/x', name: 'aaa'),
            at('s1', '~/d/my/solo', name: 'solo-one'),
            at('s2', '~/d/my/solo', name: 'solo-two'),
            at('t', '~/d/tez', name: 'tez'),
          ],
          settings: settingsJson(
            compactFolded: [soloHidden, if (tucked) 'agents_not_watched'],
          ),
        );

        await open(tester, snapshot: nested(tucked: true));

        expect(_headings(tester), ['d +2', 'my +2']);
        expect(find.text('solo-one'), findsNothing);
        expect(_mutedCount(tester), '2');

        helper.publish(nested(tucked: false));
        await tester.pump();
        await tester.pump();

        expect(_headings(tester), ['d', 'my', 'solo']);
        expect(_faded(_heading('solo')), isTrue);
        expect(_faded(_heading('my')), isFalse);
      });

      testWidgets('what stands inside one he hid is faded with it', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/my/x', name: 'aaa'),
              at('s1', '~/d/my/solo', name: 'solo-one'),
              at('s2', '~/d/my/solo', name: 'solo-two'),
              at('t', '~/d/tez', name: 'tez'),
            ],
            settings: settingsJson(
              compactFolded: [hiddenPlaceFold(agentsFolderFold('~/d/my'))],
            ),
          ),
        );

        expect(_headings(tester), ['d', 'my', 'solo']);
        expect(_faded(_heading('my')), isTrue);
        expect(_faded(_heading('solo')), isTrue);
        expect(_faded(find.text('solo-one')), isTrue);
        expect(_faded(find.text('tez')), isFalse);
      });

      /// A heading that goes from under the pointer never says the pointer
      /// left it: it came back for a call with its button showing, the pointer
      /// long gone from the block.
      testWidgets('hidden under the pointer, it comes back for a call without '
          'the button', (tester) async {
        helper.reply('set_panel_fold', {});
        await open(tester, snapshot: folders(folded: ['agents_not_watched']));
        expect(_headings(tester), ['d', 'my', 'tez']);
        expect(_mutedCount(tester), isNull);

        final mouse = await _cardOfSection(tester, _heading('tez'));
        final hide = find.byKey(const Key('section-hide-folder:~/d/tez'));
        await mouse.moveTo(tester.getCenter(hide));
        await tester.pump();
        await tester.tap(hide);
        await tester.pump();

        helper.publish(folders(folded: ['agents_not_watched', tezHidden]));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_headings(tester), ['d +2', 'my']);
        expect(_mutedCount(tester), '2');

        await mouse.moveTo(const Offset(140, 4));
        await tester.pump(Duration.zero);
        helper.publish(
          folders(folded: ['agents_not_watched', tezHidden], call: true),
        );
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_headings(tester), ['d +2', 'my', 'tez']);
        expect(
          find.byKey(const Key('section-unhide-folder:~/d/tez')),
          findsNothing,
        );
      });

      testWidgets('what a program started hides too, and has nothing to come '
          'back for', (tester) async {
        helper.reply('set_panel_fold', {});
        Map<String, Object?> service({List<String> folded = const []}) =>
            snapshotJson(
              agents: [
                agentSessionJson(
                  id: 'p',
                  name: 'observer',
                  startedBy: 'program',
                ),
                at('w', '~/d/tez', name: 'work'),
              ],
              settings: settingsJson(compactFolded: folded),
            );
        const programHidden = 'agents_hidden:agents_by_program';

        await open(tester, snapshot: service());
        await _cardOfSection(tester, _heading('Service'));
        await tester.tap(find.byKey(const Key('section-hide-program')));
        await tester.pumpAndSettle();

        final request = helper.requests.lastWhere(
          (request) => request.type == 'set_panel_fold',
        );
        expect(request.payload, {'name': programHidden, 'folded': true});

        helper.publish(service(folded: [programHidden]));
        await tester.pump();
        await tester.pump();

        expect(_headings(tester), ['tez', 'Service']);
        expect(_faded(_heading('Service')), isTrue);
        expect(_faded(find.text('observer')), isTrue);

        helper.publish(service(folded: [programHidden, 'agents_not_watched']));
        await tester.pump();
        await tester.pump();

        expect(_headings(tester), ['tez']);
        expect(find.text('observer'), findsNothing);
        expect(find.text('work'), findsOneWidget);
        expect(_mutedCount(tester), '1');
      });
    });

    /// By the owner's word of 2026-10-14 the block had three views, and on
    /// 2026-11-09 he took the third away: «убери третий вид». One fold stands
    /// for the second, the one that puts away who is not watched.
    group('the two views of the block', () {
      const names = {
        'QR',
        'hotfix',
        'paused',
        'quiet',
        'kj',
        'solo',
        'observer',
      };
      const hideNotWatched =
          'Hide the ones not watched and the hidden sections';

      /// A session in [folder] that waits for him still, and he has seen it.
      Map<String, Object?> waiting(String id, String folder, {String? name}) =>
          at(
            id,
            folder,
            name: name,
            state: 'waitingInput',
            waitingSince: '2026-08-24T08:48:00.000Z',
            attention: 'seen',
          );

      /// Seven sessions: in `tez` one at work, one that calls, one that waits
      /// and one he stopped watching, which waits too; in `my` one at work
      /// and one asleep; and one a program started, at work.
      Map<String, Object?> sessions({
        List<String> folded = const [],
        List<String> muted = const ['q'],
      }) => snapshotJson(
        agents: [
          at('t1', '~/d/tez', name: 'QR'),
          calling('t2', '~/d/tez', name: 'hotfix'),
          waiting('t3', '~/d/tez', name: 'paused'),
          waiting('q', '~/d/tez', name: 'quiet'),
          at('k1', '~/d/my', name: 'kj'),
          at('k2', '~/d/my', name: 'solo', state: 'idleInferred'),
          agentSessionJson(id: 'p', name: 'observer', startedBy: 'program'),
        ],
        settings: settingsJson(mutedSessions: muted, compactFolded: folded),
      );

      /// What the helper was asked to fold by a press on the control, with
      /// [snapshot] on the screen.
      Future<List<Map<String, Object?>>> press(
        WidgetTester tester,
        Map<String, Object?> snapshot,
      ) async {
        helper.publish(snapshot);
        await tester.pumpAndSettle();
        final before = helper.requests.length;
        await tester.tap(find.byKey(const Key('agents-view')));
        await tester.pumpAndSettle();
        return [
          for (final request in helper.requests.skip(before))
            if (request.type == 'set_panel_fold') request.payload,
        ];
      }

      testWidgets('the second puts away the ones he stopped watching and '
          'counts them beside the control', (tester) async {
        await open(tester, snapshot: sessions(folded: ['agents_not_watched']));

        expect(find.text('quiet'), findsNothing);
        expect(_names(tester, names), hasLength(6));
        // The parent counts what is away under it too.
        expect(_headings(tester), ['d +1', 'my', 'tez +1', 'Service']);
        // The crossed robot as quiet as the rows it counts.
        expect(_signIn(tester, 'agents-away-not-watched'), AgentSign.unwatched);
        final theme = Theme.of(tester.element(find.byType(CompactBlock).first));
        final beside = tester.widget<AgentMark>(
          find.descendant(
            of: find.byKey(const Key('agents-away-not-watched')),
            matching: find.byType(AgentMark),
          ),
        );
        expect(beside.accent, isNull);
        expect(beside.color, isNot(markMoving(theme.brightness)));
        expect(_mutedCount(tester), '1');
        expect(find.byKey(const Key('agents-away-at-work')), findsNothing);
        expect(_viewSign(tester), AgentSign.cup);
        expect(_view(tester).tooltip, 'Show all');
      });

      /// His word of 2026-10-14: «рядом показывай число спрятанных … 0 не
      /// показывай». A number stands for what is out of sight now, so the
      /// first view has none.
      testWidgets('a number stands only for what is out of sight', (
        tester,
      ) async {
        await open(tester, snapshot: sessions());
        expect(_names(tester, names), hasLength(7));
        expect(_mutedCount(tester), isNull);
        expect(_viewSign(tester), AgentSign.unwatched);
        expect(_view(tester).tooltip, hideNotWatched);
        // «робот/зачеркнутый робот - только оба серые и без анимации» (the
        // owner, 2026-11-09): the line through it grey too, and still where
        // the rows' robots move.
        final sign = tester.widget<AgentMark>(
          find.descendant(
            of: find.byKey(const Key('agents-view')),
            matching: find.byType(AgentMark),
          ),
        );
        final grey = Theme.of(
          tester.element(find.byKey(const Key('agents-view'))),
        ).colorScheme.onSurfaceVariant;
        expect([sign.color, sign.accent, sign.lamp], [grey, grey, grey]);
        expect(
          find.ancestor(
            of: find.byWidget(sign),
            matching: find.byType(SignMotion),
          ),
          findsWidgets,
        );
        expect(
          SignMotion.movesIn(tester.element(find.byWidget(sign))),
          isFalse,
        );

        helper.publish(sessions(folded: ['agents_not_watched']));
        await tester.pump();
        await tester.pump();
        expect(_names(tester, names), hasLength(6));
        expect(_mutedCount(tester), '1');
        expect(_viewSign(tester), AgentSign.cup);

        // Nobody he stopped watching: the way back stays, with no number.
        helper.publish(sessions(folded: ['agents_not_watched'], muted: []));
        await tester.pump();
        await tester.pump();
        expect(_names(tester, names), hasLength(7));
        expect(_mutedCount(tester), isNull);
        expect(_view(tester).tooltip, 'Show all');
      });

      /// One control for two views: a press puts away, the next brings back.
      testWidgets('the control turns the block between the two views', (
        tester,
      ) async {
        helper.reply('set_panel_fold', {});
        await open(tester, snapshot: sessions());

        expect(await press(tester, sessions()), [
          {'name': 'agents_not_watched', 'folded': true},
        ]);
        // The second view at once, before the helper publishes it.
        expect(_view(tester).tooltip, 'Show all');
        expect(await press(tester, sessions(folded: ['agents_not_watched'])), [
          {'name': 'agents_not_watched', 'folded': false},
        ]);
        expect(_view(tester).tooltip, hideNotWatched);
      });

      /// With nobody put away the second view is the first one over again,
      /// and a press that changed nothing on the screen would read as a
      /// press that did not land.
      testWidgets('with nothing to put away the control is not offered', (
        tester,
      ) async {
        await open(tester, snapshot: sessions(muted: []));

        expect(_names(tester, names), hasLength(7));
        expect(find.byKey(const Key('agents-view')), findsNothing);
      });

      /// The fold of the third view, `agents_at_work`, saved by an older
      /// panel, puts nothing away: alone it is everything in sight, over the
      /// second it is the second.
      testWidgets('the fold of the third view an older panel saved says '
          'nothing more', (tester) async {
        helper.reply('set_panel_fold', {});
        await open(tester, snapshot: sessions(folded: ['agents_at_work']));

        expect(_names(tester, names), hasLength(7));
        expect(_headings(tester), ['d', 'my', 'tez', 'Service']);
        expect(_view(tester).tooltip, hideNotWatched);

        const both = ['agents_not_watched', 'agents_at_work'];
        helper.publish(sessions(folded: both));
        await tester.pump();
        await tester.pump();
        expect(_names(tester, names), hasLength(6));
        expect(_view(tester).tooltip, 'Show all');
        expect(await press(tester, sessions(folded: both)), [
          {'name': 'agents_not_watched', 'folded': false},
        ]);
      });

      /// A section he hid comes back for a call and for nothing less: one
      /// that merely waits stays hidden, and is counted with what he put away
      /// himself.
      testWidgets('a section he hid comes back for a call and not for a '
          'wait', (tester) async {
        final tezHidden = hiddenPlaceFold(agentsFolderFold('~/d/tez'));
        Map<String, Object?> hidden({required bool call}) => snapshotJson(
          agents: [
            call
                ? calling('t2', '~/d/tez', name: 'hotfix')
                : at('t2', '~/d/tez', name: 'hotfix'),
            waiting('t3', '~/d/tez', name: 'paused'),
            waiting('k1', '~/d/my', name: 'kj'),
            at('k2', '~/d/my', name: 'solo'),
          ],
          settings: settingsJson(
            compactFolded: ['agents_not_watched', tezHidden],
          ),
        );

        await open(tester, snapshot: hidden(call: false));
        expect(_names(tester, names), ['kj', 'solo']);
        expect(_headings(tester), ['d +2', 'my']);
        expect(_mutedCount(tester), '2');

        helper.publish(hidden(call: true));
        await tester.pump();
        await tester.pump();

        expect(_names(tester, names), ['kj', 'solo', 'hotfix']);
        expect(_headings(tester), ['d +2', 'my', 'tez']);
        expect(_faded(_heading('tez')), isTrue);
        expect(_mutedCount(tester), '2');
      });
    });

    group('the owner\'s sections', () {
      final regress = agentSectionJson(
        's1',
        folder: '~/d/tez',
        name: 'регресс',
      );

      /// The rows standing on the ground of [place], in order, out of the
      /// names in [wanted].
      List<String?> inPlace(
        WidgetTester tester,
        String place,
        Set<String> wanted,
      ) => tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(ValueKey('section-$place')),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data)
          .where(wanted.contains)
          .toList();

      testWidgets('a session the owner put in a section stands in it', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [at('a', '~/d/tez'), at('b', '~/d/tez')],
            settings: settingsJson(
              agentSections: [regress],
              sessionSections: {'b': 's1'},
            ),
          ),
        );

        // The folder holding everyone heads them, and his section stands
        // inside it.
        expect(_headings(tester), ['tez', 'регресс']);
        expect(inPlace(tester, 'section:s1', {'a', 'b'}), ['b']);
        expect(
          tester.getRect(_heading('регресс')).top,
          greaterThanOrEqualTo(tester.getRect(find.text('a')).bottom),
          reason: 'never a row after a section',
        );
      });

      testWidgets('a folder of one session gets a heading for its section', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [at('a', '~/d/tez'), at('k', '~/d/my')],
            settings: settingsJson(
              agentSections: [regress],
              sessionSections: {'a': 's1'},
            ),
          ),
        );

        expect(_headings(tester), ['d', 'tez', 'регресс']);
        expect(inPlace(tester, 'section:s1', {'a', 'k'}), ['a']);
        expect(inPlace(tester, 'folder:~/d/tez', {'a', 'k'}), ['a']);
      });

      /// His word of 2026-10-21, «не только заголовку, а всему разделу», over
      /// that of 2026-10-13 that named his sections in one colour and the
      /// panel's in another: a section is named in its own, a nested one in
      /// its parent's a step on, and the theme shades both.
      for (final (ground, brightness) in [
        ('light', Brightness.light),
        ('dark', Brightness.dark),
      ]) {
        testWidgets('on the $ground ground a section is named in its colour', (
          tester,
        ) async {
          await open(
            tester,
            snapshot: snapshotJson(
              agents: [
                at('a', '~/d/tez'),
                at('k', '~/d/my'),
                agentSessionJson(
                  id: 'p',
                  name: 'p',
                  cwd: '~/d/tez',
                  cwdBasename: 'tez',
                  startedBy: 'program',
                ),
              ],
              settings: settingsJson(
                theme: ground,
                agentSections: [regress],
                sessionSections: {'a': 's1'},
              ),
            ),
          );

          expect(_headings(tester), ['d', 'tez', 'регресс', 'Service']);
          Color paint(SectionHue hue, int step) => SectionPaint(
            hue: hue,
            step: step,
            byOwner: false,
          ).words(brightness);
          expect(_headingColour(tester, 'd'), paint(SectionHue.grey, 0));
          expect(_headingColour(tester, 'tez'), paint(SectionHue.grey, 1));
          expect(_headingColour(tester, 'регресс'), paint(SectionHue.grey, 2));
          expect(_headingColour(tester, 'Service'), paint(SectionHue.grey, 0));
        });
      }

      /// His word of 2026-10-13: «разделам/папкам дай значок папки (как
      /// в кнопке). предложи значок пользовательским разделам», and of his
      /// picks: «Служебные - 3, только полегче/потоньше / разделы - ярлык».
      /// A folder's section wears a folder, his own a tag, and what a program
      /// started a gear; each in the colour of its section.
      testWidgets('a section wears what kind it is', (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/tez'),
              at('k', '~/d/my'),
              agentSessionJson(
                id: 'p',
                name: 'p',
                cwd: '~/d/tez',
                cwdBasename: 'tez',
                startedBy: 'program',
              ),
            ],
            settings: settingsJson(
              agentSections: [regress],
              sessionSections: {'a': 's1'},
            ),
          ),
        );

        AgentMark kind(String id) => tester.widget<AgentMark>(
          find.descendant(
            of: find.byKey(ValueKey('section-heading-$id')),
            matching: find.byType(AgentMark),
          ),
        );
        Color paint(SectionHue hue, int step) => SectionPaint(
          hue: hue,
          step: step,
          byOwner: false,
        ).words(Brightness.light);
        for (final (id, sign, colour) in [
          ('folder:~/d/tez', AgentSign.folder, paint(SectionHue.grey, 1)),
          ('section:s1', AgentSign.tag, paint(SectionHue.grey, 2)),
          ('program', AgentSign.gear, paint(SectionHue.grey, 0)),
        ]) {
          expect(kind(id).sign, sign, reason: id);
          expect(kind(id).color, colour, reason: id);
        }
      });

      /// His word of 2026-10-13: «если сессия в пользовательском разделе, то
      /// раздел показывать всегда, даже когда родительский раздел свёрнут и
      /// сессия призывает». And his choice the same minute of how much of it:
      /// the name and the row that calls.
      group('a call in a section of his inside a folded folder', () {
        Map<String, Object?> folded({
          bool bareCall = false,
          List<String> also = const [],
        }) => snapshotJson(
          agents: [
            bareCall
                ? calling('a', '~/d/tez', name: 'aaa')
                : at('a', '~/d/tez', name: 'aaa'),
            calling('b', '~/d/tez', name: 'bbb'),
            at('c', '~/d/tez', name: 'ccc'),
            at('k', '~/d/my', name: 'kj'),
          ],
          settings: settingsJson(
            compactFolded: [agentsFolderFold('~/d/tez'), ...also],
            agentSections: [regress],
            sessionSections: {'b': 's1', 'c': 's1'},
          ),
        );
        const names = {'aaa', 'bbb', 'ccc', 'kj'};

        testWidgets('stands under the name of his section', (tester) async {
          await open(tester, snapshot: folded());

          expect(_headings(tester), ['d', 'tez +2', 'регресс']);
          expect(inPlace(tester, 'section:s1', names), ['bbb']);
          expect(inPlace(tester, 'folder:~/d/tez', names), ['bbb']);
          expect(
            _headingColour(tester, 'регресс'),
            SectionPaint(
              hue: SectionHue.grey,
              step: 2,
              byOwner: false,
            ).words(Brightness.light),
          );
          expect(find.text('ccc'), findsNothing, reason: 'it does not call');
          expect(find.text('aaa'), findsNothing);
          // The fold that keeps the rest away is the folder's, and the name
          // has no arrow to say otherwise.
          expect(
            find.byKey(const Key('section-mark-folder:~/d/tez')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('section-mark-section:s1')),
            findsNothing,
          );
        });

        testWidgets('its name takes no press and offers nothing under the '
            'pointer', (tester) async {
          helper.reply('set_panel_fold', {});
          await open(tester, snapshot: folded());

          await tester.tap(_heading('регресс'));
          await tester.pumpAndSettle();

          expect(
            helper.requests.where(
              (request) => request.type == 'set_panel_fold',
            ),
            isEmpty,
          );

          await mouseOver(tester, _heading('регресс'));
          expect(
            find.byKey(const Key('section-hide-section:s1')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        });

        testWidgets('a call outside his sections stands above the name', (
          tester,
        ) async {
          await open(tester, snapshot: folded(bareCall: true));

          expect(_headings(tester), ['d', 'tez +1', 'регресс']);
          expect(inPlace(tester, 'folder:~/d/tez', names), ['aaa', 'bbb']);
          expect(inPlace(tester, 'section:s1', names), ['bbb']);
          expect(
            tester.getRect(_heading('регресс')).top,
            greaterThanOrEqualTo(tester.getRect(find.text('aaa')).bottom),
            reason: 'never a row after a section',
          );
        });

        testWidgets('with no call in it the name does not come', (
          tester,
        ) async {
          await open(
            tester,
            snapshot: snapshotJson(
              agents: [
                calling('a', '~/d/tez', name: 'aaa'),
                at('b', '~/d/tez', name: 'bbb'),
                at('k', '~/d/my', name: 'kj'),
              ],
              settings: settingsJson(
                compactFolded: [agentsFolderFold('~/d/tez')],
                agentSections: [regress],
                sessionSections: {'b': 's1'},
              ),
            ),
          );

          expect(_headings(tester), ['d', 'tez +1']);
          expect(inPlace(tester, 'folder:~/d/tez', names), ['aaa']);
          expect(
            find.byKey(const ValueKey('section-section:s1')),
            findsNothing,
          );
        });

        /// Two folders deep: the folded one is `my`, and his section is of
        /// `my/solo` inside it. The folder between them stays unnamed — its
        /// name is where the session works, which the row says already.
        testWidgets('stands under his name through a folder between them', (
          tester,
        ) async {
          await open(
            tester,
            snapshot: snapshotJson(
              agents: [
                calling('z', '~/d/my/solo', name: 'zzz'),
                at('s', '~/d/my/solo', name: 'sss'),
                at('k', '~/d/my/kj', name: 'kj'),
                at('t', '~/d/tez', name: 'tez'),
              ],
              settings: settingsJson(
                compactFolded: [agentsFolderFold('~/d/my')],
                agentSections: [
                  agentSectionJson('s2', folder: '~/d/my/solo', name: 'срочно'),
                ],
                sessionSections: {'z': 's2'},
              ),
            ),
          );

          expect(_headings(tester), ['d', 'my +2', 'срочно']);
          expect(inPlace(tester, 'section:s2', {'zzz', 'sss', 'kj'}), ['zzz']);
          expect(find.text('sss'), findsNothing);
          expect(
            find.byKey(const ValueKey('section-folder:~/d/my/solo')),
            findsNothing,
          );
        });

        /// The folder he hid comes back for the call, and his section's name
        /// with it: both of his words of that day at once.
        testWidgets('comes back with a folder he hid', (tester) async {
          final tezHidden = hiddenPlaceFold(agentsFolderFold('~/d/tez'));

          await open(
            tester,
            snapshot: folded(also: [tezHidden, 'agents_not_watched']),
          );

          expect(_headings(tester), ['d +3', 'tez', 'регресс']);
          expect(inPlace(tester, 'section:s1', names), ['bbb']);
          expect(_faded(_heading('tez')), isTrue);
          expect(_faded(find.text('bbb')), isFalse);
        });

        /// His own section hidden, in a folder that is open: the call brings
        /// back its name and the row, and the rest of it stays away.
        testWidgets('a section of his he hid comes back for its call', (
          tester,
        ) async {
          final hisHidden = hiddenPlaceFold(ownerSectionFold('s1'));
          Map<String, Object?> open_({required bool call}) => snapshotJson(
            agents: [
              at('a', '~/d/tez', name: 'aaa'),
              call
                  ? calling('b', '~/d/tez', name: 'bbb')
                  : at('b', '~/d/tez', name: 'bbb'),
              at('c', '~/d/tez', name: 'ccc'),
              at('k', '~/d/my', name: 'kj'),
            ],
            settings: settingsJson(
              compactFolded: [hisHidden, 'agents_not_watched'],
              agentSections: [regress],
              sessionSections: {'b': 's1', 'c': 's1'},
            ),
          );

          await open(tester, snapshot: open_(call: false));

          expect(_headings(tester), ['d +2', 'tez +2']);
          expect(
            find.byKey(const ValueKey('section-section:s1')),
            findsNothing,
          );
          expect(_mutedCount(tester), '2');

          helper.publish(open_(call: true));
          await tester.pump();
          await tester.pump();

          expect(_headings(tester), ['d +2', 'tez +2', 'регресс']);
          expect(inPlace(tester, 'section:s1', names), ['bbb']);
          expect(_faded(_heading('регресс')), isTrue);
          expect(_faded(find.text('bbb')), isFalse);
          expect(
            find.byKey(const Key('section-mark-section:s1')),
            findsNothing,
          );
        });
      });

      testWidgets('an empty section of his is not drawn', (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [at('a', '~/d/tez'), at('b', '~/d/tez'), at('k', '~/d/my')],
            settings: settingsJson(agentSections: [regress]),
          ),
        );

        expect(_headings(tester), ['d', 'tez']);
        expect(find.byKey(const ValueKey('section-section:s1')), findsNothing);
      });

      /// The helper reads the folder off the live process, and a section
      /// belongs to the folder it was made in: a session that went elsewhere
      /// stands by where it works now.
      // The section's folder keeps its heading with sessions of its own, so a
      // place for the section is there to be wrongly taken.
      testWidgets('a session that moved to another folder stands by its '
          'folder', (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [at('a', '~/d/tez'), at('c', '~/d/tez'), at('b', '~/d/my')],
            settings: settingsJson(
              agentSections: [regress],
              sessionSections: {'b': 's1'},
            ),
          ),
        );

        expect(_headings(tester), ['d', 'tez']);
        expect(find.byKey(const ValueKey('section-section:s1')), findsNothing);
        expect(find.text('b'), findsOneWidget);
      });

      testWidgets('a section of his folds by its own name', (tester) async {
        helper.reply('set_panel_fold', {});
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [at('a', '~/d/tez'), at('b', '~/d/tez')],
            settings: settingsJson(
              agentSections: [regress],
              sessionSections: {'b': 's1'},
            ),
          ),
        );

        await tester.tap(_heading('регресс'));
        await tester.pumpAndSettle();

        final request = helper.requests.lastWhere(
          (request) => request.type == 'set_panel_fold',
        );
        expect(request.payload, {
          'name': ownerSectionFold('s1'),
          'folded': true,
        });
      });

      testWidgets('under the pointer a section the big window deleted lets '
          'its rows go at once', (tester) async {
        Map<String, Object?> sessions({required bool deleted}) => snapshotJson(
          agents: [at('a', '~/d/tez'), at('b', '~/d/tez'), at('c', '~/d/tez')],
          settings: settingsJson(
            agentSections: deleted ? [] : [regress],
            sessionSections: deleted ? {} : {'b': 's1', 'c': 's1'},
          ),
        );

        await open(tester, snapshot: sessions(deleted: false));
        await mouseOver(tester, find.text('b'));

        helper.publish(sessions(deleted: true));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_headings(tester), ['tez']);
        expect(_names(tester, {'a', 'b', 'c'}), ['a', 'b', 'c']);
      });

      testWidgets('a session that arrives under the pointer joins its '
          'section of his', (tester) async {
        Map<String, Object?> sessions({required bool more}) => snapshotJson(
          agents: [
            at('a', '~/d/tez'),
            at('b', '~/d/tez'),
            at('k', '~/d/my'),
            if (more) at('n', '~/d/tez'),
          ],
          settings: settingsJson(
            agentSections: [regress],
            sessionSections: {'b': 's1', if (more) 'n': 's1'},
          ),
        );

        await open(tester, snapshot: sessions(more: false));
        expect(_headings(tester), ['d', 'tez', 'регресс']);
        await mouseOver(tester, find.text('b'));

        helper.publish(sessions(more: true));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_headings(tester), ['d', 'tez', 'регресс']);
        expect(inPlace(tester, 'section:s1', {'a', 'b', 'k', 'n'}), ['b', 'n']);
      });

      // The session that came opens the folder's heading and his section
      // under it, the pointer on the block or not.
      testWidgets('a session that arrives under the pointer opens its section '
          'of his at once', (tester) async {
        Map<String, Object?> sessions({required bool more}) => snapshotJson(
          agents: [
            at('a', '~/d/tez'),
            at('k', '~/d/my'),
            if (more) at('n', '~/d/tez'),
          ],
          settings: settingsJson(
            agentSections: [regress],
            sessionSections: {if (more) 'n': 's1'},
          ),
        );

        await open(tester, snapshot: sessions(more: false));
        expect(_headings(tester), ['d']);
        await mouseOver(tester, find.text('a'));

        helper.publish(sessions(more: true));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_headings(tester), ['d', 'tez', 'регресс']);
        expect(inPlace(tester, 'section:s1', {'a', 'k', 'n'}), ['n']);
      });
    });

    group('moving a session', () {
      final regress = agentSectionJson(
        's1',
        folder: '~/d/tez',
        name: 'регресс',
      );
      final sprint = agentSectionJson('s2', folder: '~/d/tez', name: 'спринт');
      final elsewhere = agentSectionJson('s3', folder: '~/d/my', name: 'чужой');

      Map<String, Object?> sessions({
        Map<String, String> placed = const {},
        bool withA = true,
        bool withB = true,
        bool withN = false,
      }) => snapshotJson(
        agents: [
          if (withA) at('a', '~/d/tez'),
          if (withB) at('b', '~/d/tez'),
          at('k', '~/d/my'),
          if (withN) at('n', '~/d/tez'),
        ],
        settings: settingsJson(
          agentSections: [regress, sprint, elsewhere],
          sessionSections: placed,
        ),
      );

      /// The menu of [id]'s row, opened the way he opens it: the pointer on
      /// the row until its card opens, a press on its button in the card.
      Future<TestGesture> openMenu(WidgetTester tester, String id) async {
        final mouse = await mouseOver(tester, find.text(id));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final button = find.byKey(ValueKey('row-move-$id'));
        await mouse.moveTo(tester.getCenter(button));
        await tester.pump();
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('section-menu')), findsOneWidget);
        return mouse;
      }

      testWidgets('the move button stands on the root of a family with a '
          'folder', (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/tez'),
              agentSessionJson(
                id: 'c',
                name: 'c',
                cwd: '~/d/tez',
                cwdBasename: 'tez',
                parentSessionId: 'a',
              ),
              agentSessionJson(id: 'x', name: 'x', cwdBasename: 'x'),
              agentSessionJson(
                id: 'p',
                name: 'p',
                cwd: '~/d/tez',
                cwdBasename: 'tez',
                startedBy: 'program',
              ),
            ],
          ),
          withCentre: true,
        );

        final mouse = await mouseOver(tester, find.text('a'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('row-move-a')), findsOneWidget);
        // By the owner's word of 2026-10-13, «поменяй значок на кнопке -
        // теперь там больше подходит ярлык»: the folder went to the sections.
        expect(_signIn(tester, 'row-move-a'), AgentSign.tag);
        for (final (id, row) in [('c', '› c'), ('x', 'x'), ('p', 'p')]) {
          await mouse.moveTo(tester.getCenter(find.text(row)));
          // Resting, so the card follows even from a step on the way to it.
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          expect(find.byKey(ValueKey('row-tracking-$id')), findsOneWidget);
          expect(
            find.byKey(ValueKey('row-move-$id')),
            findsNothing,
            reason: id,
          );
        }
      });

      testWidgets('the menu offers the sections of the folder and no other', (
        tester,
      ) async {
        await open(
          tester,
          withCentre: true,
          snapshot: sessions(placed: {'a': 's1'}),
        );
        await openMenu(tester, 'a');

        Finder item(String id) => find.byKey(ValueKey('section-menu-$id'));
        expect(item('item-s1'), findsOneWidget);
        expect(item('item-s2'), findsOneWidget, reason: 'empty, and offered');
        expect(item('item-s3'), findsNothing);
        expect(item('none'), findsOneWidget);
        expect(item('new'), findsOneWidget);
        expect(
          find.descendant(of: item('item-s1'), matching: _sign(AgentSign.tick)),
          findsOneWidget,
        );
        for (final other in ['item-s2', 'none']) {
          expect(
            find.descendant(of: item(other), matching: _sign(AgentSign.tick)),
            findsNothing,
            reason: other,
          );
        }
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('section-menu')),
            matching: find.text('Без ярлыка'),
          ),
          findsNothing,
          reason: 'the panel speaks English in this file',
        );
        expect(find.text('No tag'), findsOneWidget);
        expect(find.text('New tag…'), findsOneWidget);
        expect(
          find.descendant(of: item('new'), matching: _sign(AgentSign.plus)),
          findsOneWidget,
        );
      });

      /// «сейчас TT-2740 работает в worktree и из-за этого не получает
      /// ярлыки»: a session in a worktree of `~/d/tez` is offered the
      /// sections of the checkout, and a new one is made there.
      Map<String, Object?> inAWorktree({
        Map<String, String> placed = const {},
      }) => snapshotJson(
        agents: [
          at('a', '~/d/tez'),
          at('k', '~/d/my'),
          agentSessionJson(
            id: 'w',
            name: 'w',
            cwd: '~/d/tez/.claude/worktrees/w',
            cwdBasename: 'w',
            project: '~/d/tez',
          ),
        ],
        settings: settingsJson(
          agentSections: [regress, sprint, elsewhere],
          sessionSections: placed,
        ),
      );

      testWidgets('a session in a worktree is offered the sections of its '
          'checkout', (tester) async {
        final host = _RecordingHost();
        await open(
          tester,
          host: host,
          withCentre: true,
          snapshot: inAWorktree(),
        );
        await openMenu(tester, 'w');

        Finder item(String id) => find.byKey(ValueKey('section-menu-$id'));
        expect(item('item-s1'), findsOneWidget);
        expect(item('item-s2'), findsOneWidget);
        expect(item('item-s3'), findsNothing);

        await tester.tap(item('new'));
        await tester.pumpAndSettle();
        expect(host.subjects, [('~/d/tez', 'w')]);
      });

      testWidgets('a session in a worktree stands in the section of its '
          'checkout', (tester) async {
        await open(
          tester,
          withCentre: true,
          snapshot: inAWorktree(placed: {'w': 's1'}),
        );

        expect(_headings(tester), ['d', 'tez', 'регресс']);
        expect(
          tester
              .widgetList<Text>(
                find.descendant(
                  of: find.byKey(const ValueKey('section-section:s1')),
                  matching: find.byType(Text),
                ),
              )
              .map((text) => text.data)
              .where({'a', 'k', 'w'}.contains),
          ['w'],
        );
      });

      /// «сесии, работающие в worktrees не объединять в папке worktrees
      /// в панели. пусть остаются в основной» (2026-11-06).
      testWidgets('sessions in worktrees stand in the folder of their '
          'checkout, without a section', (tester) async {
        // Two of them, as a lone one never made a folder of its own: two
        // made «worktrees» under the checkout's.
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/tez'),
              at('k', '~/d/my'),
              for (final name in ['w', 'v'])
                agentSessionJson(
                  id: name,
                  name: name,
                  cwd: '~/d/tez/.claude/worktrees/$name',
                  cwdBasename: name,
                  project: '~/d/tez',
                ),
            ],
          ),
        );

        expect(_headings(tester), ['d', 'tez']);
        final tez = find.byKey(const ValueKey('section-folder:~/d/tez'));
        expect(
          tester
              .widgetList<Text>(
                find.descendant(of: tez, matching: find.byType(Text)),
              )
              .map((text) => text.data)
              .where({'a', 'k', 'w', 'v'}.contains)
              .toSet(),
          {'a', 'w', 'v'},
        );
      });

      /// The card over a session's name in the window's line of state is
      /// its row's, buttons and all, made by the same code
      /// and asked of no Agents block: «сделай так же, как с трекером» (the
      /// owner's task 74, 2026-12-04).
      testWidgets('the line of state\'s card moves a session with no '
          'Agents block to ask', (tester) async {
        helper.reply('set_session_section', {});
        tester.view.physicalSize = const Size(1200, 880);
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
        final host = _RecordingHost();
        // The rows the Agents block last offered a «+» like them on.
        final sections = SessionSections()..likeable = {'a'};
        addTearDown(sections.dispose);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: Material(
              child: SessionSectionsScope(
                notifier: sections,
                child: SessionHeldCards(
                  controller: controller,
                  host: host,
                  child: Builder(
                    builder: (context) => ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) => Wrap(
                        children: [
                          ...?SessionCardsScope.of(context)
                              ?.partsOf('a')
                              ?.actions
                              ?.build(context),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        helper.publish(sessions());
        await tester.pumpAndSettle();
        expect(find.byType(AgentsBlock), findsNothing);

        // The row's buttons, its section's among them, and the «+» the block
        // offers on it.
        expect(find.byKey(const ValueKey('row-tracking-a')), findsOneWidget);
        expect(find.byKey(const ValueKey('row-new-session-a')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('row-move-a')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('section-menu')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('section-menu-item-s1')));
        await tester.pumpAndSettle();

        final request = helper.requests.lastWhere(
          (request) => request.type == 'set_session_section',
        );
        expect(request.payload, {'session_id': 'a', 'section_id': 's1'});
        expect(find.byKey(const ValueKey('section-menu')), findsNothing);

        // And the press that asks the window, for a new section there.
        await tester.tap(find.byKey(const ValueKey('row-move-a')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('section-menu-new')));
        await tester.pumpAndSettle();
        expect(host.sections, [DashboardSection.settings]);
        expect(host.anchors, [DashboardAnchor.agentSections]);
        expect(host.subjects, [('~/d/tez', 'a')]);

        // A menu of a session that ends goes with it: nothing in it is for
        // the session any more.
        await tester.tap(find.byKey(const ValueKey('row-move-a')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('section-menu')), findsOneWidget);
        helper.publish(sessions(withA: false));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('section-menu')), findsNothing);
      });

      testWidgets('a section pressed in the menu moves the session there', (
        tester,
      ) async {
        helper.reply('set_session_section', {});
        await open(tester, withCentre: true, snapshot: sessions());
        await openMenu(tester, 'a');

        await tester.tap(find.byKey(const ValueKey('section-menu-item-s1')));
        await tester.pumpAndSettle();

        final request = helper.requests.lastWhere(
          (request) => request.type == 'set_session_section',
        );
        expect(request.payload, {'session_id': 'a', 'section_id': 's1'});
        expect(find.byKey(const ValueKey('section-menu')), findsNothing);

        helper.publish(sessions(placed: {'a': 's1'}));
        await tester.pump();
        await tester.pump();

        // His own press, answered: the row goes where he sent it.
        expect(_headings(tester), ['d', 'tez', 'регресс']);
      });

      /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и
      /// только потом подтверждать (или отвергать)».
      testWidgets('the session stands in its section before the helper '
          'answers', (tester) async {
        helper.reply('set_session_section', {});
        helper.hold('set_session_section');
        await open(tester, withCentre: true, snapshot: sessions());
        await openMenu(tester, 'a');

        await tester.tap(find.byKey(const ValueKey('section-menu-item-s1')));
        await tester.pump();
        await tester.pump();

        expect(_headings(tester), ['d', 'tez', 'регресс']);
        helper.letGo('set_session_section');
        await tester.pumpAndSettle();
      });

      testWidgets('a refused move puts the session back', (tester) async {
        helper.refuse(
          'set_session_section',
          code: 'invalid_request',
          message: 'No section by that id.',
        );
        helper.hold('set_session_section');
        await open(tester, withCentre: true, snapshot: sessions());
        await openMenu(tester, 'a');
        await tester.tap(find.byKey(const ValueKey('section-menu-item-s1')));
        await tester.pump();
        await tester.pump();
        expect(_headings(tester), ['d', 'tez', 'регресс']);

        helper.letGo('set_session_section');
        await tester.pump();
        await tester.pump();
        expect(_headings(tester), ['d', 'tez']);
      });

      /// His row goes to its section under the open card, and another row
      /// stands where it stood. The card is still his row's, and so is a press
      /// in it.
      testWidgets(
        'a press in the card goes to its session after the list moved',
        (tester) async {
          helper.reply('set_session_section', {});
          helper.reply('set_session_tracking', {});
          await open(tester, withCentre: true, snapshot: sessions());
          Finder rowBox(String label) => find
              .ancestor(of: _row(label), matching: find.byType(InkWell))
              .first;
          final card = find.byType(AgentHoverCard);
          await openMenu(tester, 'a');
          final before = {
            for (final name in ['a', 'b', 'k'])
              name: tester.getRect(rowBox(name)).top,
          };

          await tester.tap(find.byKey(const ValueKey('section-menu-item-s1')));
          await tester.pumpAndSettle();
          helper.publish(sessions(placed: {'a': 's1'}));
          await tester.pump();
          await tester.pumpAndSettle();

          // The row moved under the card, and another took its place.
          final aTop = tester.getRect(rowBox('a')).top;
          expect(aTop, isNot(before['a']), reason: 'a went to its section');
          expect(
            [
              for (final name in ['b', 'k'])
                if (tester.getRect(rowBox(name)).top == before['a']) name,
            ],
            hasLength(1),
            reason: 'a row of another session stands where a stood',
          );
          expect(
            find.descendant(of: card, matching: find.text('a')),
            findsOneWidget,
            reason: "the card is still a's",
          );

          await tester.tap(
            find.descendant(
              of: card,
              matching: find.byKey(const ValueKey('row-tracking-a')),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            helper.requests
                .lastWhere((request) => request.type == 'set_session_tracking')
                .payload,
            {'session_id': 'a', 'muted': true},
          );
        },
      );

      testWidgets('«no section» takes it out', (tester) async {
        helper.reply('set_session_section', {});
        await open(
          tester,
          withCentre: true,
          snapshot: sessions(placed: {'a': 's1'}),
        );
        await openMenu(tester, 'a');

        await tester.tap(find.byKey(const ValueKey('section-menu-none')));
        await tester.pumpAndSettle();

        final request = helper.requests.lastWhere(
          (request) => request.type == 'set_session_section',
        );
        expect(request.payload, {'session_id': 'a', 'section_id': null});
      });

      testWidgets('«new section» opens the big window at the card with the '
          'folder and the session', (tester) async {
        final host = _RecordingHost();
        await open(tester, host: host, withCentre: true, snapshot: sessions());
        await openMenu(tester, 'a');

        await tester.tap(find.byKey(const ValueKey('section-menu-new')));
        await tester.pumpAndSettle();

        expect(host.sections, [DashboardSection.settings]);
        expect(host.anchors, [DashboardAnchor.agentSections]);
        expect(host.subjects, [('~/d/tez', 'a')]);
        expect(find.byKey(const ValueKey('section-menu')), findsNothing);
      });

      testWidgets('a press beside the menu closes it and asks nothing', (
        tester,
      ) async {
        await open(tester, withCentre: true, snapshot: sessions());
        await openMenu(tester, 'a');

        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('section-menu')), findsNothing);
        expect(
          helper.requests.where(
            (request) => request.type == 'set_session_section',
          ),
          isEmpty,
        );
      });

      /// Nothing is held since 2026-11-09, «убирай заморозку»: a session that
      /// ends while the menu of another one is open leaves at once, and the
      /// menu stays.
      testWidgets('the list goes on live while the menu is open', (
        tester,
      ) async {
        await open(tester, withCentre: true, snapshot: sessions());
        await openMenu(tester, 'a');

        helper.publish(sessions(withB: false));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('b'), findsNothing);
        expect(find.byKey(const ValueKey('section-menu')), findsOneWidget);
        expect(
          find.descendant(of: find.byType(AgentsBlock), matching: _held),
          findsNothing,
        );
      });

      testWidgets('the menu closes when the pointer leaves the window', (
        tester,
      ) async {
        await open(tester, withCentre: true, snapshot: sessions());
        final mouse = await openMenu(tester, 'a');

        await mouse.moveTo(const Offset(-20, -20));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('section-menu')), findsNothing);
      });

      testWidgets('the menu of a family that ended closes', (tester) async {
        await open(tester, withCentre: true, snapshot: sessions());
        await openMenu(tester, 'a');

        helper.publish(sessions(withA: false, withN: true));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('section-menu')), findsNothing);
      });
    });

    /// «хорошо бы иметь возможность их менять местами, чтобы не сортировать
    /// по имени», and then «сделай перенос разделов мышкой, а не по кнопкам»:
    /// the heading is carried up and down among its neighbours.
    group('ordering sections', () {
      Map<String, Object?> folders({List<String> order = const []}) =>
          snapshotJson(
            agents: [
              at('a', '~/d/tez'),
              at('b', '~/d/tez'),
              at('k', '~/d/my'),
              at('m', '~/d/my'),
            ],
            settings: settingsJson(sectionOrder: order),
          );

      Finder section(String place) => find.byKey(ValueKey('section-$place'));

      List<Object?> orders() => [
        for (final request in helper.requests)
          if (request.type == 'set_section_order') request.payload,
      ];

      testWidgets('a heading carried over the upper half of its neighbour '
          'puts the section before it, and the line says so on the way', (
        tester,
      ) async {
        helper.reply('set_section_order', {});
        await open(tester, snapshot: folders());
        expect(_headings(tester), ['d', 'my', 'tez']);
        final said = actionsHeard();

        final mouse = await _carry(
          tester,
          _heading('tez'),
          tester.getRect(section('folder:~/d/my')).topCenter +
              const Offset(0, 4),
        );
        final line = find.byKey(const ValueKey('section-drop-folder:~/d/my'));
        expect(line, findsOneWidget);
        expect(
          tester.getCenter(line).dy,
          lessThan(tester.getTopLeft(_heading('my')).dy),
          reason: 'above it',
        );
        await mouse.up();
        await tester.pump();

        final names = [agentsFolderFold('~/d/tez'), agentsFolderFold('~/d/my')];
        expect(orders(), [
          {'names': names},
        ]);
        expect(
          [for (final line in said) (line['event'], line['by'], line['what'])],
          [('section_change', 'drag', 'move')],
          reason: 'a line of the journal for the drop alone',
        );
        expect(line, findsNothing);
        expect(tester.takeException(), isNull);

        helper.publish(folders(order: names));
        await tester.pump();
        await tester.pump();

        // His own move, answered: the section goes where he dropped it.
        expect(_headings(tester), ['d', 'tez', 'my']);
      });

      /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем».
      testWidgets('a section dropped stands there before the helper answers', (
        tester,
      ) async {
        helper.reply('set_section_order', {});
        helper.hold('set_section_order');
        await open(tester, snapshot: folders());

        final mouse = await _carry(
          tester,
          _heading('tez'),
          tester.getRect(section('folder:~/d/my')).topCenter +
              const Offset(0, 4),
        );
        await mouse.up();
        await tester.pump();
        await tester.pump();

        expect(orders(), hasLength(1));
        expect(_headings(tester), ['d', 'tez', 'my']);
        helper.letGo('set_section_order');
        await tester.pumpAndSettle();
      });

      /// The owner's word of 2026-11-01: «перенос разделов агентов по
      /// образцу ToDo - без зеленой полосы».
      testWidgets('a copy of the carried heading stands where it would go, '
          'in full, and the one carried fades', (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/tez'),
              at('b', '~/d/tez'),
              at('c', '~/d/tez'),
            ],
            settings: settingsJson(
              agentSections: [
                agentSectionJson('s1', folder: '~/d/tez', name: 'регресс'),
                agentSectionJson('s2', folder: '~/d/tez', name: 'спринт'),
              ],
              sessionSections: {'a': 's1', 'b': 's2'},
            ),
          ),
        );
        final below = tester.getRect(section('section:s2'));
        final mouse = await _carry(
          tester,
          _heading('регресс'),
          below.bottomCenter - const Offset(0, 3),
        );
        final copy = find.byKey(const ValueKey('section-drop-section:s2'));
        expect(copy, findsOneWidget);
        expect(
          find.descendant(of: copy, matching: find.text('регресс')),
          findsOneWidget,
        );
        expect(
          tester.getRect(copy).top,
          greaterThanOrEqualTo(
            tester.getRect(find.text('спринт').first).bottom,
          ),
          reason: 'under the section it goes after',
        );
        expect(
          find.ancestor(
            of: copy,
            matching: find.byWidgetPredicate(
              (widget) => widget is Opacity && widget.opacity < 1,
            ),
          ),
          findsNothing,
          reason: 'in full',
        );
        expect(
          find.byWidgetPredicate(
            (widget) => widget is Opacity && widget.opacity == 0.6,
          ),
          findsOneWidget,
          reason: 'the heading under the pointer',
        );

        // The halves are the section's own: the copy opening under it
        // leaves its lower half where it was.
        await mouse.moveTo(below.bottomCenter - const Offset(0, 10));
        await tester.pump();
        expect(copy, findsOneWidget);
        await mouse.up();
        await tester.pump();
      });

      testWidgets('a heading of his carried over the lower half of its '
          'neighbour sends the whole run', (tester) async {
        helper.reply('set_section_order', {});
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/tez'),
              at('b', '~/d/tez'),
              at('c', '~/d/tez'),
            ],
            settings: settingsJson(
              agentSections: [
                agentSectionJson('s1', folder: '~/d/tez', name: 'регресс'),
                agentSectionJson('s2', folder: '~/d/tez', name: 'спринт'),
              ],
              sessionSections: {'a': 's1', 'b': 's2'},
            ),
          ),
        );
        expect(_headings(tester), ['tez', 'регресс', 'спринт']);

        final mouse = await _carry(
          tester,
          _heading('регресс'),
          tester.getRect(section('section:s2')).bottomCenter -
              const Offset(0, 3),
        );
        await mouse.up();
        await tester.pump();

        expect(orders(), [
          {
            'names': [ownerSectionFold('s2'), ownerSectionFold('s1')],
          },
        ]);
      });

      testWidgets('dropped where it stood or on a section of another run, '
          'it stays', (tester) async {
        await open(tester, snapshot: folders());

        final lines = find.byWidgetPredicate(
          (widget) => '${widget.key}'.contains('section-drop-'),
        );
        for (final (to, line) in [
          // Before the one after it: where it stands, so no copy shows there
          // (the owner's word of 2026-11-01 for the task list, «если раздел или
          // задачу нельзя положить в это место, то его/её копия и не должна
          // там появляться»).
          (
            tester.getRect(section('folder:~/d/tez')).topCenter +
                const Offset(0, 4),
            findsNothing,
          ),
          // On its parent's heading, which takes no section of its run.
          (tester.getCenter(_heading('d')), findsNothing),
        ]) {
          final mouse = await _carry(tester, _heading('my'), to);
          expect(lines, line);
          await mouse.up();
          await tester.pump();
        }

        expect(orders(), isEmpty);
        expect(_headings(tester), ['d', 'my', 'tez']);
      });

      /// «при нажатии - становится сжатой рукой и там сохраняется на всё
      /// время переноса», and «верни указатель руки при наведении».
      testWidgets('the pointer is the open hand over a heading, and the '
          'closed hand from the press to the drop', (tester) async {
        helper.reply('set_section_order', {});
        await open(tester, snapshot: folders());
        MouseCursor? cursor() =>
            RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: tester.getCenter(_heading('my')));
        addTearDown(mouse.removePointer);
        await tester.pump();
        expect(cursor(), SystemMouseCursors.grab);

        await mouse.down(tester.getCenter(_heading('my')));
        await tester.pump();
        expect(cursor(), SystemMouseCursors.grabbing, reason: 'pressed');

        await mouse.moveBy(const Offset(0, 20));
        await tester.pump();
        await mouse.moveTo(
          tester.getRect(section('folder:~/d/tez')).bottomCenter -
              const Offset(0, 3),
        );
        await tester.pump();
        expect(cursor(), SystemMouseCursors.grabbing, reason: 'carried');

        await mouse.up();
        await tester.pump();
        // Over the rows of the section it was dropped by, not a heading.
        expect(cursor(), SystemMouseCursors.basic, reason: 'dropped');
        expect(orders(), hasLength(1));
      });

      testWidgets('a press on a heading that can be carried still folds it', (
        tester,
      ) async {
        helper.reply('set_panel_fold', {});
        await open(tester, snapshot: folders());

        await tester.tap(_heading('my'));
        await tester.pump();

        expect(
          helper.requests
              .lastWhere((request) => request.type == 'set_panel_fold')
              .payload,
          {'name': agentsFolderFold('~/d/my'), 'folded': true},
        );
        expect(orders(), isEmpty);
      });

      testWidgets('a lone section is not carried', (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [at('a', '~/d/tez'), at('b', '~/d/tez')],
          ),
        );

        expect(_carried(_heading('tez')), findsNothing);
      });
    });

    /// His word of 2026-10-23: «нужна кнопка, по которой родительскую папку
    /// можно сделать самостоятельной (отделить от дочерних), и кнопка -
    /// вернуть обратно, когда дочерние внутри неё».
    group('a folder set apart', () {
      final apart = agentsApartFold('~/d');
      final top = agentsFolderFold('~/d');
      final my = agentsFolderFold('~/d/my');
      final tez = agentsFolderFold('~/d/tez');

      Map<String, Object?> folders({
        List<String> folded = const [],
        List<String> order = const [],
      }) => snapshotJson(
        agents: [
          at('a', '~/d/tez', name: 'aaa'),
          at('b', '~/d/tez', name: 'bbb'),
          at('k', '~/d/my', name: 'kkk'),
          at('m', '~/d/my', name: 'mmm'),
        ],
        settings: settingsJson(compactFolded: folded, sectionOrder: order),
      );
      const names = {'aaa', 'bbb', 'kkk', 'mmm'};

      AgentSign signOf(WidgetTester tester, Finder button) => tester
          .widget<AgentMark>(
            find.descendant(of: button, matching: find.byType(AgentMark)),
          )
          .sign;

      /// «если я по такой кнопке отделяю родительскую от дочерних, то
      /// располагаются они в списке в порядке: сначала родитель, затем дети,
      /// как они были внутри родителя».
      testWidgets('the heading of a folder with sections inside sets them '
          'apart, and they stand after it as they stood in it', (tester) async {
        helper.reply('set_panel_fold', {});
        helper.reply('set_section_order', {});
        await open(tester, snapshot: folders(order: [tez, my]));
        expect(_headings(tester), ['d', 'tez', 'my']);
        final setApart = find.byKey(const Key('section-apart-folder:~/d'));
        expect(setApart, findsNothing);

        final mouse = await _cardOfSection(tester, _heading('tez'));
        expect(
          find.byKey(const Key('section-apart-folder:~/d/tez')),
          findsNothing,
          reason: 'no section inside it',
        );
        await _cardOfSection(tester, _heading('d'), mouse: mouse);
        expect(setApart, findsOneWidget);
        expect(signOf(tester, setApart), AgentSign.sectionsApart);

        await tester.tap(setApart);
        await tester.pump();

        expect(
          helper.requests
              .lastWhere((request) => request.type == 'set_panel_fold')
              .payload,
          {'name': apart, 'folded': true},
        );
        expect(
          helper.requests
              .lastWhere((request) => request.type == 'set_section_order')
              .payload,
          {
            'names': [top, tez, my],
          },
        );

        helper.publish(folders(folded: [apart], order: [top, tez, my]));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        // With nobody of its own it stands nowhere, by his word of
        // 2026-12-18 (task 409): «раздел без своих рядов, где только
        // вложенные, не показывай».
        expect(_headings(tester), ['tez', 'my']);
        expect(inSection(tester, '~/d/tez', names), ['aaa', 'bbb']);
      });

      /// «при обратном объединении дочерние разделы, переместившись внутрь
      /// родителя, должны сохранить порядок между собой». Set apart with
      /// nobody of its own, it has no heading to carry the button, so each
      /// section it held carries it: his answer of 2026-12-18 (task 409),
      /// «Кнопка в карточке вложенного раздела».
      testWidgets('set apart with nobody of its own, it stands nowhere, and '
          'a section it held takes them back inside in their order', (
        tester,
      ) async {
        helper.reply('set_panel_fold', {});
        await open(
          tester,
          snapshot: folders(folded: [apart], order: [top, tez, my]),
        );
        expect(_headings(tester), ['tez', 'my']);

        await _cardOfSection(tester, _heading('tez'));
        final back = find.byKey(
          const Key('section-inside-folder:~/d-from-folder:~/d/tez'),
        );
        expect(back, findsOneWidget);
        expect(signOf(tester, back), AgentSign.sectionsInside);
        expect(
          tester
              .widget<Tooltip>(
                find.descendant(of: back, matching: find.byType(Tooltip)).first,
              )
              .message,
          'Take the folders back inside “d”',
        );

        await tester.tap(back);
        await tester.pump();

        expect(
          helper.requests
              .lastWhere((request) => request.type == 'set_panel_fold')
              .payload,
          {'name': apart, 'folded': false},
        );
        expect(
          helper.requests.where(
            (request) => request.type == 'set_section_order',
          ),
          isEmpty,
          reason: 'his order already holds theirs',
        );

        helper.publish(folders(order: [top, tez, my]));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_headings(tester), ['d', 'tez', 'my']);
        expect(inSection(tester, '~/d', names), ['aaa', 'bbb', 'kkk', 'mmm']);
      });

      testWidgets('set apart with a session of its own, it stands with the '
          'button on its heading, and the sections after it carry none', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/tez', name: 'aaa'),
              at('b', '~/d/tez', name: 'bbb'),
              at('k', '~/d/my', name: 'kkk'),
              at('m', '~/d/my', name: 'mmm'),
              at('o', '~/d', name: 'ooo'),
            ],
            settings: settingsJson(
              compactFolded: [apart],
              sectionOrder: [top, tez, my],
            ),
          ),
        );
        expect(_headings(tester), ['d', 'tez', 'my']);
        expect(inSection(tester, '~/d', {...names, 'ooo'}), ['ooo']);

        final mouse = await _cardOfSection(tester, _heading('tez'));
        expect(
          find.byKey(
            const Key('section-inside-folder:~/d-from-folder:~/d/tez'),
          ),
          findsNothing,
        );
        await _cardOfSection(tester, _heading('d'), mouse: mouse);
        expect(
          find.byKey(const Key('section-inside-folder:~/d')),
          findsOneWidget,
        );
      });

      testWidgets('pinned and set apart, it stands with nobody of its own', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/tez', name: 'aaa'),
              at('b', '~/d/tez', name: 'bbb'),
              at('k', '~/d/my', name: 'kkk'),
              at('m', '~/d/my', name: 'mmm'),
            ],
            settings: settingsJson(
              compactFolded: [apart],
              sectionOrder: [top, tez, my],
              pinnedFolders: ['~/d'],
            ),
          ),
        );
        expect(_headings(tester), ['d', 'tez', 'my']);
      });

      /// Carried among the sections after it, a folder set apart with nobody
      /// of its own keeps its place in his order right before them: sent
      /// without it, his order put it last, and it came back after
      /// everything once a session of its own came (task 409, the first
      /// round of review).
      testWidgets('a section carried past a folder set apart that stands '
          'nowhere keeps that folder before its sections in his order', (
        tester,
      ) async {
        helper.reply('set_section_order', {});
        await open(tester, snapshot: folders(folded: [apart]));
        expect(_headings(tester), ['my', 'tez']);

        final mouse = await _carry(
          tester,
          _heading('tez'),
          tester
                  .getRect(find.byKey(const ValueKey('section-folder:~/d/my')))
                  .topCenter +
              const Offset(0, 4),
        );
        await mouse.up();
        await tester.pump();

        expect(
          [
            for (final request in helper.requests)
              if (request.type == 'set_section_order') request.payload,
          ],
          [
            {
              'names': [top, tez, my],
            },
          ],
        );
      });

      /// Taken back inside by the button of its sections, a folder with
      /// nobody of its own whose sections are projects he pinned with nobody
      /// in them frames them, rather than going with both (task 409, the
      /// first round of review).
      testWidgets('a folder with nobody of its own stands for the pinned '
          'sections inside it', (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('e1', '~/e', name: 'eee'),
              at('e2', '~/e', name: 'fff'),
            ],
            settings: settingsJson(pinnedFolders: ['~/d/x', '~/d/y']),
          ),
        );

        expect(_headings(tester), containsAllInOrder(['d', 'x', 'y']));
      });

      /// Two set apart one inside the other, neither with anybody of its
      /// own: a section inside both carries a button for each.
      testWidgets('a section inside two folders set apart with nobody of '
          'their own takes itself back into either', (tester) async {
        helper.reply('set_panel_fold', {});
        final tezApart = agentsApartFold('~/d/tez');
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              at('a', '~/d/tez/x', name: 'aaa'),
              at('b', '~/d/tez/x', name: 'bbb'),
              at('c', '~/d/tez/y', name: 'ccc'),
              at('e', '~/d/tez/y', name: 'eee'),
              at('k', '~/d/my', name: 'kkk'),
              at('m', '~/d/my', name: 'mmm'),
            ],
            settings: settingsJson(compactFolded: [apart, tezApart]),
          ),
        );
        expect(_headings(tester), ['my', 'x', 'y']);

        final mouse = await _cardOfSection(tester, _heading('x'));
        expect(
          find.byKey(
            const Key('section-inside-folder:~/d/tez-from-folder:~/d/tez/x'),
          ),
          findsOneWidget,
        );
        final intoTop = find.byKey(
          const Key('section-inside-folder:~/d-from-folder:~/d/tez/x'),
        );
        expect(intoTop, findsOneWidget);

        await _cardOfSection(tester, _heading('my'), mouse: mouse);
        expect(
          find.byKey(const Key('section-inside-folder:~/d-from-folder:~/d/my')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const Key('section-inside-folder:~/d/tez-from-folder:~/d/my'),
          ),
          findsNothing,
          reason: 'my was never inside tez',
        );
      });
    });

    /// His word of 2026-11-20: «нужно сделать возможность зафиксировать
    /// раздел проекта, даже когда в нём одна сессия или даже нет сессий. в
    /// последнем случае в раздел добавь ряд "новая сессия"».
    group('a pinned section', () {
      const names = {'aaa', 'kkk', 'mmm', 'New session', 'Project'};

      Map<String, Object?> folders({
        List<Map<String, Object?>>? agents,
        List<String> pinned = const [],
      }) => snapshotJson(
        agents:
            agents ??
            [
              at('a', '~/d/tez', name: 'aaa'),
              at('k', '~/d/my', name: 'kkk'),
              at('m', '~/d/my', name: 'mmm'),
            ],
        settings: settingsJson(pinnedFolders: pinned),
      );

      /// His word of 2026-11-20: «булавку в карточке ряда убери, хватит в
      /// разделе». A lone session under another folder's heading has no
      /// section to pin from: its card makes one (task 41, choice Г1), and
      /// is the only one to.
      testWidgets("a row's card offers no pin but «Make it a section», on a "
          "lone session under another folder's heading", (tester) async {
        helper.reply('set_folder_pin', {});
        await open(tester, snapshot: folders());
        expect(_headings(tester), ['d', 'my']);
        expect(inSection(tester, '~/d', {'aaa'}), ['aaa']);

        final mouse = await mouseOver(tester, find.text('aaa'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('row-tracking-a')), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.contains('pin'),
          ),
          findsNothing,
        );
        final make = find.byKey(const Key('row-make-section-a'));
        expect(make, findsOneWidget);
        expect(_signIn(tester, 'row-make-section-a'), AgentSign.pin);
        await tester.tap(make);
        await tester.pump();
        expect(
          helper.requests
              .lastWhere((request) => request.type == 'set_folder_pin')
              .payload,
          {'folder': '~/d/tez', 'pinned': true},
        );

        // One in its own folder's section has it already.
        await mouse.moveTo(Offset.zero);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        await mouse.moveTo(tester.getCenter(find.text('kkk')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('row-tracking-k')), findsOneWidget);
        expect(find.byKey(const Key('row-make-section-k')), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('the card of a folder\'s section pins it, and lets it go', (
        tester,
      ) async {
        helper.reply('set_folder_pin', {});
        await open(tester, snapshot: folders());

        await _cardOfSection(tester, _heading('my'));
        final pin = find.byKey(const Key('section-pin-folder:~/d/my'));
        expect(pin, findsOneWidget);
        expect(_signIn(tester, 'section-pin-folder:~/d/my'), AgentSign.pin);
        await tester.tap(pin);
        await tester.pump();
        expect(
          helper.requests
              .lastWhere((request) => request.type == 'set_folder_pin')
              .payload,
          {'folder': '~/d/my', 'pinned': true},
        );

        helper.publish(folders(pinned: ['~/d/my']));
        await tester.pump();
        await tester.pump();
        // The card stays open under the pointer, and its pin turns.
        final unpin = find.byKey(const Key('section-unpin-folder:~/d/my'));
        expect(unpin, findsOneWidget);
        expect(
          _signIn(tester, 'section-unpin-folder:~/d/my'),
          AgentSign.pinned,
        );
        await tester.tap(unpin);
        await tester.pump();
        expect(
          helper.requests
              .lastWhere((request) => request.type == 'set_folder_pin')
              .payload,
          {'folder': '~/d/my', 'pinned': false},
        );
        expect(tester.takeException(), isNull);
      });

      // Task 41, choice А1: the project's row first in its section, in
      // place of «New session» in one with none; the page has the button.
      testWidgets('pinned, a folder keeps its heading with one session in it '
          'or none, its project first, and its press shows the page', (
        tester,
      ) async {
        final controller = await open(
          tester,
          snapshot: folders(
            agents: [
              at('a', '~/d/tez', name: 'aaa'),
              at('k', '~/d/my', name: 'kkk'),
            ],
            pinned: ['~/d/tez', '~/d/my', '~/d/kj'],
          ),
        );

        expect(_headings(tester), ['d', 'kj', 'my', 'tez']);
        expect(inSection(tester, '~/d/tez', names), ['Project', 'aaa']);
        expect(inSection(tester, '~/d/my', names), ['Project', 'kkk']);
        expect(inSection(tester, '~/d/kj', names), ['Project']);
        expect(find.byKey(const Key('project-row-folder:~/d')), findsNothing);
        // A folder on no host: «i» (the owner's word of 2026-12-11).
        expect(_signIn(tester, 'project-row-folder:~/d/kj'), AgentSign.info);
        expect(find.textContaining('New session'), findsNothing);

        final row = find.byKey(const Key('project-row-folder:~/d/kj'));
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(controller.centreProject, '~/d/kj');
        final theme = Theme.of(tester.element(find.byType(CompactPanel)));
        bool here(Finder row) => tester
            .widgetList<HereRowGround>(
              find.descendant(of: row, matching: find.byType(HereRowGround)),
            )
            .any((box) => box.frame == hereFrame(theme));
        expect(here(row), isTrue);
        expect(
          here(find.byKey(const Key('project-row-folder:~/d/my'))),
          isFalse,
        );
        expect(tester.takeException(), isNull);
      });

      // Task 41: unpinned, a section is a project's where a family works in
      // the main checkout of its repository; a folder of no repository and
      // no tracker, the home one say, has no project row.
      testWidgets("a repository's section has its project's row, another "
          'folder\'s has none', (tester) async {
        await open(
          tester,
          snapshot: folders(
            agents: [
              at('k', '~/d/my', name: 'kkk', project: '~/d/my'),
              at('m', '~/d/my', name: 'mmm', project: '~/d/my'),
              at('a', '~/h', name: 'aaa'),
              at('b', '~/h', name: 'bbb'),
            ],
          ),
        );

        expect(inSection(tester, '~/d/my', names), ['Project', 'kkk', 'mmm']);
        expect(inSection(tester, '~/h', {...names, 'bbb'}), ['aaa', 'bbb']);
        expect(find.byKey(const Key('project-row-folder:~/h')), findsNothing);
        expect(tester.takeException(), isNull);
      });

      // Task 41, the owner's word of 2026-12-11: «цвет Б. для значка можем
      // взять значок GitHub/GitLab для GitHub/GitLab проектов, и 5 для
      // остальных». The host by the repository's origin; the colour of the
      // section's name, as its heading's folder.
      testWidgets("a project's row wears its host's mark in its section's "
          'colour', (tester) async {
        final room = Directory.systemTemp.createTempSync('saqlume-hosts');
        addTearDown(() => room.deleteSync(recursive: true));
        final hub = '${room.path}/hub';
        final lab = '${room.path}/lab';
        for (final (folder, origin) in [
          (hub, 'git@github.com:owner/app.git'),
          (lab, 'https://gitlab.example.com/group/sub/app.git'),
        ]) {
          Directory('$folder/.git').createSync(recursive: true);
          File('$folder/.git/config')
              .writeAsStringSync('[remote "origin"]\n\turl = $origin\n');
        }
        await open(
          tester,
          snapshot: folders(
            agents: [
              at('h', hub, name: 'hhh'),
              at('l', lab, name: 'lll'),
            ],
            pinned: [hub, lab],
          ),
        );

        expect(_signIn(tester, 'project-row-folder:$hub'), AgentSign.github);
        expect(_signIn(tester, 'project-row-folder:$lab'), AgentSign.gitlab);
        final row = tester.widget<AgentMark>(
          find.descendant(
            of: find.byKey(Key('project-row-folder:$hub')),
            matching: find.byType(AgentMark),
          ),
        );
        expect(row.color, isNotNull);
        expect(row.color, _headingColour(tester, 'hub'));

        // Level with the letters, as a session's robot below it: «значки
        // надо выровнять. сейчас они уходят наверх» (2026-12-11).
        double drop(Finder row) {
          final mark = find
              .descendant(of: row, matching: find.byType(AgentMark))
              .first;
          expect(
            find.ancestor(of: mark, matching: find.byType(SignBeside)),
            findsOneWidget,
          );
          return tester.getCenter(mark).dy - tester.getRect(row).top;
        }

        final session = find
            .ancestor(of: find.text('hhh'), matching: find.byType(InkWell))
            .first;
        final project = find
            .ancestor(of: find.text('Project'), matching: find.byType(InkWell))
            .first;
        expect(drop(project), moreOrLessEquals(drop(session)));
        expect(tester.takeException(), isNull);
      });

      // Task 41, review: a project published after the window opened —
      // `origin` added to its repository — wears its host's mark on the next
      // snapshot, as the Git block's button already does, not «i» until the
      // window restarts.
      testWidgets("a project's row takes its host's mark once origin is "
          'added', (tester) async {
        final room = Directory.systemTemp.createTempSync('saqlume-origin');
        addTearDown(() => room.deleteSync(recursive: true));
        final hub = '${room.path}/hub';
        Directory('$hub/.git').createSync(recursive: true);
        File('$hub/.git/config').writeAsStringSync('[core]\n\tbare = false\n');
        await open(
          tester,
          snapshot: folders(
            agents: [at('h', hub, name: 'hhh')],
            pinned: [hub],
          ),
        );
        expect(_signIn(tester, 'project-row-folder:$hub'), AgentSign.info);

        File('$hub/.git/config').writeAsStringSync(
          '[core]\n\tbare = false\n'
          '[remote "origin"]\n\turl = git@github.com:owner/app.git\n',
        );
        helper.publish(
          folders(
            agents: [
              at('h', hub, name: 'hhh'),
              at('g', hub, name: 'ggg'),
            ],
            pinned: [hub],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('ggg'), findsOneWidget);
        expect(_signIn(tester, 'project-row-folder:$hub'), AgentSign.github);
        expect(tester.takeException(), isNull);
      });

      // Task 41: a folder with a tracker is a project's too. Its row counts
      // nothing: «число не нужно» (the owner's word of 2026-12-11).
      testWidgets("a tracker's section has its project's row, with no "
          'count on it', (tester) async {
        final room = Directory.systemTemp.createTempSync('saqlume-project');
        addTearDown(() => room.deleteSync(recursive: true));
        final folder = room.path;
        // A project of its own: a temporary folder inside another repository
        // — the clone a review runs in keeps its TMPDIR there — would be read
        // as that repository's, and the tracker looked for at its root.
        Directory('$folder/.git').createSync();
        Directory('$folder/.saqlume/tracker').createSync(recursive: true);
        Map<String, Object?> item(int number, String status) => {
          'number': number,
          'folder': '$number',
          'is_epic': false,
          'epic': null,
          'title': 'Task $number',
          'status': status,
          'order': number * 1024,
          'created': '2026-11-19 10:00',
          'closed': null,
          'entries': 0,
          'images': 0,
          'header_broken': false,
          'duplicate': false,
          'type': 'feature',
        };
        helper.reply('tracker_list', {
          'project': folder,
          'exists': true,
          'revision': 1,
          'items': [
            item(1, 'open'),
            item(2, 'working'),
            item(3, 'review'),
            item(4, 'review'),
          ],
          'aliases': <String, Object?>{},
          'notes': null,
        });
        await open(
          tester,
          tracker: TrackerBook.new,
          snapshot: folders(
            agents: [
              at('a', folder, name: 'aaa'),
              at('k', folder, name: 'kkk'),
            ],
          ),
        );
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();

        final row = find.byKey(Key('project-row-folder:$folder'));
        expect(row, findsOneWidget);
        expect(
          find
              .descendant(of: row, matching: find.byType(Text))
              .evaluate()
              .map((element) => (element.widget as Text).data),
          ['Project'],
        );
        expect(tester.takeException(), isNull);
      });
    });

    /// Section 2 of `2026-10-17-new-session-dialog-design.md`: «+» on a
    /// heading opens the picker in its folder, and «+» on a row of another
    /// folder starts a session like that one, with no picker at all.
    group('a new session from a heading or a row', () {
      /// A session of Claude Code in [folder]: the one vendor a launch
      /// starts.
      Map<String, Object?> claude(
        String id,
        String folder, {
        String? parent,
        String? startedBy,
      }) => agentSessionJson(
        id: id,
        vendor: 'claude',
        name: id,
        cwd: folder,
        cwdBasename: folder.split('/').last,
        parentSessionId: parent,
        startedBy: startedBy,
      );

      /// Whatever the block draws under a key that starts with [prefix].
      Finder keyedFrom(String prefix) => find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(prefix),
      );

      testWidgets('«+» on a folder\'s heading under the pointer opens the '
          'picker in that folder', (tester) async {
        final host = _RecordingHost();
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              claude('a', '~/d/tez'),
              claude('b', '~/d/tez'),
              claude('k', '~/d/my'),
              claude('m', '~/d/my'),
            ],
          ),
          host: host,
        );
        final plus = find.byKey(
          const Key('section-new-session-folder:~/d/tez'),
        );
        expect(plus, findsNothing, reason: 'only under the pointer');

        await mouseOver(tester, _heading('tez'));
        expect(plus, findsOneWidget);
        expect(keyedFrom('section-new-session-'), findsOneWidget);
        expect(tester.widget<BlockAction>(plus).tooltip, 'New session here');
        expect(
          _signIn(tester, 'section-new-session-folder:~/d/tez'),
          AgentSign.plus,
        );

        await tester.tap(plus);
        await tester.pumpAndSettle();

        final start = host.starts.single as NewSessionInFolder;
        expect(start.folder, '~/d/tez');
        expect(start.sectionId, isNull);
        expect(host.sections, isEmpty);
      });

      /// `docs/backlog.md`, «Терминалы»: «+ терминал» на заголовке
      /// раздела-папки.
      testWidgets('the terminal on a folder\'s heading under the pointer '
          'opens one in that folder', (tester) async {
        final host = _RecordingHost();
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              claude('a', '~/d/tez'),
              claude('b', '~/d/tez'),
              claude('k', '~/d/my'),
              claude('m', '~/d/my'),
            ],
          ),
          host: host,
        );
        final terminal = find.byKey(
          const Key('section-new-terminal-folder:~/d/my'),
        );
        expect(terminal, findsNothing, reason: 'only under the pointer');

        await mouseOver(tester, _heading('my'));
        expect(terminal, findsOneWidget);
        expect(keyedFrom('section-new-terminal-'), findsOneWidget);
        expect(
          tester.widget<BlockAction>(terminal).tooltip,
          'New terminal from this folder',
        );
        expect(
          _signIn(tester, 'section-new-terminal-folder:~/d/my'),
          AgentSign.shell,
        );
        await tester.tap(terminal);
        await tester.pumpAndSettle();

        expect(host.terminalPresses, ['in ~/d/my']);
        expect(host.starts, isEmpty);
      });

      testWidgets('the terminal on a section of his opens one in the folder '
          'it lives in', (tester) async {
        final host = _RecordingHost();
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [claude('a', '~/d/tez'), claude('b', '~/d/tez')],
            settings: settingsJson(
              agentSections: [
                agentSectionJson('s1', folder: '~/d/tez', name: 'регресс'),
              ],
              sessionSections: {'a': 's1'},
            ),
          ),
          host: host,
        );

        await mouseOver(tester, _heading('регресс'));
        await tester.tap(
          find.byKey(const Key('section-new-terminal-section:s1')),
        );
        await tester.pumpAndSettle();

        expect(host.terminalPresses, ['in ~/d/tez']);
      });

      testWidgets('«+» on a section of his carries the section along', (
        tester,
      ) async {
        final host = _RecordingHost();
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [claude('a', '~/d/tez'), claude('b', '~/d/tez')],
            settings: settingsJson(
              agentSections: [
                agentSectionJson('s1', folder: '~/d/tez', name: 'регресс'),
              ],
              sessionSections: {'a': 's1'},
            ),
          ),
          host: host,
        );
        expect(_headings(tester), ['tez', 'регресс']);

        await mouseOver(tester, _heading('регресс'));
        await tester.tap(
          find.byKey(const Key('section-new-session-section:s1')),
        );
        await tester.pumpAndSettle();

        final start = host.starts.single as NewSessionInFolder;
        expect(start.folder, '~/d/tez');
        expect(start.sectionId, 's1');
      });

      testWidgets('the folder in the card of a section and of a session shows '
          'it in the Finder', (tester) async {
        final host = _RecordingHost();
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              claude('a', '~/d/tez'),
              claude('b', '~/d/tez'),
              claude('k', '~/d/my'),
              claude('m', '~/d/my'),
            ],
            settings: settingsJson(
              agentSections: [
                agentSectionJson('s1', folder: '~/d/tez', name: 'регресс'),
              ],
              sessionSections: {'a': 's1'},
            ),
          ),
          host: host,
          withCentre: true,
        );
        final folder = find.byKey(const Key('section-reveal-folder:~/d/my'));
        expect(folder, findsNothing, reason: 'only in its card');

        final mouse = await _cardOfSection(tester, _heading('my'));
        expect(folder, findsOneWidget);
        expect(tester.widget<RowAction>(folder).tooltip, 'Show in Finder');
        expect(
          _signIn(tester, 'section-reveal-folder:~/d/my'),
          AgentSign.finder,
        );
        await tester.tap(folder);
        await tester.pumpAndSettle();
        // His section is a folder's too: the one it lives in.
        await _cardOfSection(tester, _heading('регресс'), mouse: mouse);
        await tester.tap(find.byKey(const Key('section-reveal-section:s1')));
        await tester.pumpAndSettle();

        await mouse.moveTo(tester.getCenter(_row('k')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final inCard = find.byKey(const ValueKey('row-reveal-k'));
        expect(_signIn(tester, 'row-reveal-k'), AgentSign.finder);
        await mouse.moveTo(tester.getCenter(inCard));
        await tester.pump();
        await tester.tap(inCard);
        await tester.pumpAndSettle();

        expect(host.revealedFolders, ['~/d/my', '~/d/tez', '~/d/my']);
      });

      testWidgets('what a program started has no «+» on its heading', (
        tester,
      ) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              claude('a', '~/d/tez'),
              claude('b', '~/d/tez'),
              claude('p', '~/d/tez', startedBy: 'program'),
            ],
          ),
        );

        await _cardOfSection(
          tester,
          find.byKey(const ValueKey('section-heading-program')),
        );

        expect(
          find.byKey(const Key('section-hide-program')),
          findsOneWidget,
          reason: 'its card is open',
        );
        expect(keyedFrom('section-new-session-'), findsNothing);
      });

      testWidgets('«+» on a row stands on the root of a family of Claude '
          'Code or codex from another folder and starts one like it', (
        tester,
      ) async {
        final host = _RecordingHost();
        final sections = SessionSections();
        addTearDown(sections.dispose);
        await open(
          tester,
          sections: sections,
          snapshot: snapshotJson(
            agents: [
              claude('a', '~/d/tez'),
              claude('b', '~/d/tez'),
              claude('native', '~/d/tez/native'),
              claude('c', '~/d/elsewhere', parent: 'a'),
              agentSessionJson(
                id: 'x',
                name: 'x',
                cwd: '~/d/tez/x',
                cwdBasename: 'x',
              ),
              agentSessionJson(
                id: 'g',
                vendor: 'agy',
                name: 'g',
                cwd: '~/d/tez/g',
                cwdBasename: 'g',
              ),
              claude('p', '~/d/tez/p', startedBy: 'program'),
              claude('k', '~/d/my'),
              claude('m', '~/d/my'),
              claude('solo', '~/d/solo'),
            ],
          ),
          host: host,
          withCentre: true,
        );
        // A folder of one family is no section: `native` stays in `tez`,
        // and the loner stands under the block's own folder.
        expect(inSection(tester, '~/d/tez', {'native'}), ['native']);
        expect(inSection(tester, '~/d', {'solo'}), ['solo']);

        final mouse = await mouseOver(tester, find.text('native'));
        // The buttons are in the card, which opens once the pointer rests,
        // and follows it from row to row once it rests again.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        for (final (id, row, offered) in [
          ('native', 'native', true),
          ('solo', 'solo', true),
          ('a', 'a', false),
          ('c', '› c', false),
          ('x', 'x', true),
          ('g', 'g', false),
          ('p', 'p', false),
        ]) {
          await mouse.moveTo(tester.getCenter(_row(row)));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          expect(
            find.byKey(ValueKey('row-tracking-$id')),
            findsOneWidget,
            reason: '$id shows its actions',
          );
          expect(
            find.byKey(ValueKey('row-new-session-$id')),
            offered ? findsOneWidget : findsNothing,
            reason: id,
          );
        }
        expect(tester.takeException(), isNull);
        // The same rows the card over a session's name in the line of state
        // offers it on: the block tells them for every row, in sight or not.
        expect(sections.likeable, {'native', 'solo', 'x'});

        await mouse.moveTo(tester.getCenter(_row('native')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final plus = find.byKey(const ValueKey('row-new-session-native'));
        expect(_signIn(tester, 'row-new-session-native'), AgentSign.plus);
        // What it does, said in its tooltip, as on a row.
        expect(
          find.descendant(
            of: plus,
            matching: find.byTooltip('New session in this folder'),
          ),
          findsOneWidget,
        );
        await mouse.moveTo(tester.getCenter(plus));
        await tester.pump();
        await tester.tap(plus);
        await tester.pumpAndSettle();

        expect(
          [
            for (final start in host.starts)
              (start as NewSessionLike).sample.id,
          ],
          ['native'],
        );
        expect(host.activations, isEmpty, reason: 'not a press on the row');
        expect(host.consoles, isEmpty);
      });
    });
  });

  /// A conversation Claude Code keeps as a background job after its
  /// supervisor took the process away, which `claude agents --all` lists and
  /// the panel did not. The owner's word of 2026-10-15: «показывай в панели
  /// всех агентов (--all)», the row called «выгружена», in its own folder. See
  /// `docs/records/2026-10-15-every-claude-background-session-in-the-panel-design.md`.
  group('a conversation Claude Code unloaded', () {
    const id = 'job-claude-501-bb0b8993';

    /// A session at work in [folder].
    Map<String, Object?> at(String id, String folder) => agentSessionJson(
      id: id,
      name: id,
      vendor: 'claude',
      cwd: folder,
      cwdBasename: folder.split('/').last,
    );

    Future<TestGesture> mouseOver(WidgetTester tester, Finder what) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(what));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    List<String> card(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(AgentHoverCard),
          matching: find.byType(Text),
        ),
      ))
        text.data ?? text.textSpan?.toPlainText() ?? '',
    ];

    /// One more row of the folder it works in, by its name like every other,
    /// by the owner's word of 2026-10-19: «пусть все агенты сортируются
    /// по имени». It stood with the waits already seen before, «равносильно
    /// ждущей», and after the live rows before that.
    /// Brought back while the pointer holds the block, the conversation is a
    /// row of a process under another id, and that row takes the unloaded
    /// one's place rather than standing at the end beside its ghost — as a
    /// launch gives way to its job's row. The owner, 2026-10-21: «в разделе
    /// появляется новая сессия с таким же именем, а старая продолжает висеть
    /// призраком со статусом "-". выделены обе сессии». And the other way, a
    /// row of the job gives way to its unloaded row.
    testWidgets('a row of the same job takes its place under the pointer', (
      tester,
    ) async {
      Map<String, Object?> snapshot({required bool back}) => snapshotJson(
        agents: [
          at('alpha', '~/d/tez'),
          if (back)
            agentSessionJson(
              id: 'process-claude-501-77-1',
              name: 'mike',
              cwd: '~/d/tez',
              cwdBasename: 'tez',
              jobId: 'bb0b8993',
            ),
          at('yankee', '~/d/tez'),
        ],
        unloadedSessions: [
          if (!back) unloadedSessionJson(name: 'mike', cwd: '~/d/tez'),
        ],
      );
      await open(tester, snapshot: snapshot(back: false));
      await mouseOver(tester, find.text('yankee'));

      helper.publish(snapshot(back: true));
      await tester.pump();
      await tester.pump();
      expect(_names(tester, {'alpha', 'yankee', 'mike'}), [
        'alpha',
        'mike',
        'yankee',
      ]);

      helper.publish(snapshot(back: false));
      await tester.pump();
      await tester.pump();
      expect(_names(tester, {'alpha', 'yankee', 'mike'}), [
        'alpha',
        'mike',
        'yankee',
      ]);
    });

    testWidgets('stands in the section of its folder, by its name', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [at('alpha', '~/d/tez'), at('yankee', '~/d/tez')],
          unloadedSessions: [unloadedSessionJson(name: 'mike', cwd: '~/d/tez')],
        ),
      );

      expect(_headings(tester), ['tez']);
      expect(_names(tester, {'alpha', 'yankee', 'mike'}), [
        'alpha',
        'mike',
        'yankee',
      ]);
    });

    /// One the owner stopped watching — stopping it from the panel does
    /// that — keeps its place by name, as any unwatched row does.
    testWidgets('keeps its place by name once it is not watched', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [at('yankee', '~/d/tez'), at('zulu', '~/d/tez')],
          unloadedSessions: [
            unloadedSessionJson(name: 'alpha', cwd: '~/d/tez'),
          ],
          settings: settingsJson(mutedSessions: [id]),
        ),
      );

      expect(_names(tester, {'alpha', 'yankee', 'zulu'}), [
        'alpha',
        'yankee',
        'zulu',
      ]);
    });

    /// Quiet, with the sleeping robot, as the sleeping row was: the owner's
    /// word of 2026-10-24, «выгруженную сессию сделай как сейчас спящий -
    /// и значок, и цвет текста». It stood bright with a ghost from
    /// 2026-10-18, «делать яркой как остальные (равносильно ждущей)».
    testWidgets('is quiet and wears the sleeping robot', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          // In the section the conversation is in: a name leans to its
          // section's colour, see [loudIn].
          agents: [
            for (final (id, name, state) in [
              ('w', 'work', 'working'),
              ('e', 'over', 'ended'),
            ])
              agentSessionJson(
                id: id,
                name: name,
                state: state,
                cwd: '~/development/my/dartboard',
                cwdBasename: 'dartboard',
              ),
          ],
          unloadedSessions: [unloadedSessionJson()],
        ),
      );

      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      final mark = tester.widget<AgentMark>(
        find.byKey(const Key('unloaded-$id')),
      );
      expect(mark.sign, AgentSign.asleep);
      expect(mark.color, markSleeping(theme.brightness));
      expect(mark.accent, markDropAsleep(theme.brightness));
      expect(_nameColour(tester, 'dartboard'), _nameColour(tester, 'over'));
      expect(
        _nameColour(tester, 'dartboard'),
        isNot(_nameColour(tester, 'work')),
      );
    });

    /// How long ago it was unloaded stood where the numbers stand from
    /// 2026-10-24, «вместо фразы "выгружена" писать время, сколько она
    /// выгружена», until the time came off every row on 2026-11-09: «убери
    /// в Агентах время в рядах сессий». The word went the same day: «слово
    /// "выгружена" не надо. об этом будет говорить отсутствие какого-либо
    /// текста».
    testWidgets('says nothing at its edge, not even that it is unloaded', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: const [],
          unloadedSessions: [
            unloadedSessionJson(unloadedAt: '2026-08-24T08:15:00.000Z'),
            unloadedSessionJson(
              jobId: 'cc0c9004',
              name: 'kj',
              cwd: '~/d/kj',
              unloadedAt: null,
            ),
          ],
        ),
      );

      expect(find.text('45 min'), findsNothing);
      expect(find.text('unloaded'), findsNothing);
    });

    /// One the owner stopped watching is as quiet as any unwatched row, and
    /// wears what was pressed rather than the ghost.
    testWidgets('is quiet once it is not watched', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'w', name: 'work'),
            agentSessionJson(id: 'e', name: 'over', state: 'ended'),
          ],
          unloadedSessions: [unloadedSessionJson()],
          settings: settingsJson(mutedSessions: [id]),
        ),
      );

      expect(find.byKey(const Key('unloaded-$id')), findsNothing);
      expect(
        tester.widget<AgentMark>(find.byKey(const Key('muted-$id'))).sign,
        AgentSign.unwatched,
      );
      expect(
        _nameColour(tester, 'dartboard'),
        isNot(_nameColour(tester, 'work')),
      );
    });

    /// It has no process, so there is nothing on it to stop; what the owner
    /// does with a row of his is still there.
    testWidgets('offers nothing to stop', (tester) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [at('w', '~/d/tez')],
          unloadedSessions: [unloadedSessionJson(cwd: '~/d/tez')],
        ),
      );

      final mouse = await mouseOver(tester, _row('dartboard'));
      expect(find.byKey(const Key('row-stop-$id')), findsNothing);
      expect(find.byKey(const Key('row-tracking-$id')), findsOneWidget);
      expect(find.byKey(const ValueKey('row-move-$id')), findsOneWidget);

      await mouse.moveTo(tester.getCenter(_row('w')));
      // A step down and toward the card is on the way to it: the card follows
      // once the pointer rests.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('row-stop-w')), findsOneWidget);
    });

    /// «да, делай «Удалить» с подтверждением», the owner's word of
    /// 2026-10-17: what a stop leaves in the list goes from it by `claude rm`.
    /// The owner's bin, in red, where a live row has its stop.
    testWidgets('offers to delete it, and a live row does not', (tester) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [at('w', '~/d/tez')],
          unloadedSessions: [unloadedSessionJson(cwd: '~/d/tez')],
        ),
      );

      final mouse = await mouseOver(tester, _row('dartboard'));
      final bin = tester.widget<AgentMark>(
        find.descendant(
          of: find.byKey(const Key('row-remove-$id')),
          matching: find.byType(AgentMark),
        ),
      );
      expect(bin.sign, AgentSign.bin);
      expect(
        bin.color,
        Theme.of(tester.element(_row('dartboard'))).colorScheme.error,
      );

      await mouse.moveTo(tester.getCenter(_row('w')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('row-stop-w')), findsOneWidget);
      expect(find.byKey(const Key('row-remove-w')), findsNothing);
    });

    testWidgets('asks before deleting, and «Cancel» deletes nothing', (
      tester,
    ) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(unloadedSessions: [unloadedSessionJson()]),
        host: host,
      );

      await mouseOver(tester, _row('dartboard'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();

      expect(find.text('Delete the conversation?'), findsOneWidget);
      expect(find.textContaining('bb0b8993'), findsOneWidget);
      expect(find.textContaining('is running'), findsNothing);
      // The way out has the focus: Enter must not delete.
      final cancel = find.widgetWithText(TextButton, 'Cancel');
      expect(tester.widget<TextButton>(cancel).autofocus, isTrue);
      await tester.tap(cancel);
      await tester.pumpAndSettle();

      expect(find.text('Delete the conversation?'), findsNothing);
      expect(host.removals, isEmpty);
    });

    /// The owner's word of 2026-10-20: «после удаления ряд ещё висит какое-то
    /// время. хорошо бы его удалять сразу, а не ждать ответа helper».
    testWidgets('deletes it by its job, and its row goes at once', (
      tester,
    ) async {
      final answer = Completer<JobRemoval>();
      final host = _RecordingHost()..answer = answer;
      final unloaded = snapshotJson(unloadedSessions: [unloadedSessionJson()]);
      await open(tester, withCentre: true, snapshot: unloaded, host: host);

      await mouseOver(tester, _row('dartboard'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      // Gone while Claude Code is still deleting it.
      expect(host.removals, ['bb0b8993']);
      expect(_row('dartboard'), findsNothing);

      answer.complete(const JobRemoved());
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(_row('dartboard'), findsNothing);

      // The helper has not looked again yet: its row stays away.
      helper.publish(unloaded);
      await tester.pumpAndSettle();
      expect(_row('dartboard'), findsNothing);

      // Once the helper has let it go, a row of that job is the helper's word
      // again.
      helper.publish(snapshotJson());
      await tester.pumpAndSettle();
      helper.publish(unloaded);
      await tester.pumpAndSettle();
      expect(_row('dartboard'), findsOneWidget);
    });

    /// The owner's word of 2026-10-23: an unloaded conversation of Saqlume's
    /// goes on under another login, picked in its card. Only moved, not
    /// woken, since 2026-10-28.
    group('moved to another login', () {
      const c1 = LaunchLogin(directory: '/Users/o/.claude-auth-1');
      const c2 = LaunchLogin(directory: '/Users/o/.claude-auth-2');

      testWidgets('its card offers the other logins, and a pick moves it', (
        tester,
      ) async {
        final host = _RecordingHost()
          ..logins = const [c1, c2, LaunchLogin.shared];
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            unloadedSessions: [
              unloadedSessionJson(accountSlot: 'c1', own: true),
            ],
          ),
          host: host,
        );

        await mouseOver(tester, _row('dartboard'));
        final play = tester.widget<AgentMark>(
          find.descendant(
            of: find.byKey(const Key('row-wake-under-$id')),
            matching: find.byType(AgentMark),
          ),
        );
        expect(play.sign, AgentSign.login);
        await tester.tap(find.byKey(const Key('row-wake-under-$id')));
        await tester.pumpAndSettle();

        final menu = find.byKey(const Key('login-menu'));
        expect(menu, findsOneWidget);
        expect(
          find
              .descendant(of: menu, matching: find.byType(Text))
              .evaluate()
              .map((element) => (element.widget as Text).data),
          ['c2', 'shared'],
          reason: 'the login it goes on with is not offered',
        );

        await tester.tap(find.byKey(Key('login-menu-item-${c2.key}')));
        await tester.pumpAndSettle();

        expect(host.moves, [('bb0b8993', c2)]);
        expect(menu, findsNothing);
        expect(find.byType(Dialog), findsNothing);
      });

      testWidgets('a foreign one has no such button, one at work a dead one', (
        tester,
      ) async {
        final host = _RecordingHost()..logins = const [c1, c2];
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            agents: [
              agentSessionJson(
                id: 'w',
                name: 'w',
                vendor: 'claude',
                cwd: '~/d/tez',
                cwdBasename: 'tez',
                jobId: 'aa11bb22',
                accountSlot: 'c1',
                own: true,
              ),
            ],
            unloadedSessions: [
              unloadedSessionJson(accountSlot: 'c1', own: false),
            ],
          ),
          host: host,
        );

        final mouse = await mouseOver(tester, _row('dartboard'));
        expect(find.byKey(const Key('row-remove-$id')), findsOneWidget);
        expect(find.byKey(const Key('row-wake-under-$id')), findsNothing);

        await mouse.moveTo(tester.getCenter(_row('w')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('row-unload-w')), findsOneWidget);
        // «у работающих кнопка неактивная», the owner's word of 2026-10-28.
        final dead = find.byKey(const Key('row-wake-under-w'));
        expect(dead, findsOneWidget);
        expect(tester.widget<RowAction>(dead).onPressed, isNull);
        expect(
          find.byTooltip('Restart under another login — once the turn is over'),
          findsOneWidget,
        );
      });

      /// The owner's word of 2026-10-28: «надо сделать переключение акаунта
      /// для ожидающей сессии».
      testWidgets('a waiting one of its own is restarted under the pick', (
        tester,
      ) async {
        final host = _RecordingHost()
          ..logins = const [c1, c2, LaunchLogin.shared];
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            agents: [
              agentSessionJson(
                id: 'w',
                name: 'w',
                vendor: 'claude',
                cwd: '~/d/tez',
                cwdBasename: 'tez',
                state: 'waitingInput',
                jobId: 'aa11bb22',
                accountSlot: 'c1',
                own: true,
              ),
            ],
          ),
          host: host,
        );

        await mouseOver(tester, _row('w'));
        final button = find.byKey(const Key('row-wake-under-w'));
        expect(tester.widget<RowAction>(button).onPressed, isNotNull);
        expect(find.byTooltip('Restart under another login'), findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('login-menu-item-${c2.key}')));
        await tester.pumpAndSettle();

        expect(host.restarts, [('aa11bb22', c2)]);
        expect(host.moves, isEmpty);
      });

      /// The owner's choice of 2026-10-30: a session asking a permission
      /// mid-turn wears the waiting sign, and its button takes a press too —
      /// after a question, since the restart cuts the turn off.
      testWidgets('one asking a permission is restarted once the owner agrees '
          'to cut its turn off', (tester) async {
        final host = _RecordingHost()..logins = const [c1, c2];
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            agents: [
              agentSessionJson(
                id: 'w',
                name: 'w',
                vendor: 'claude',
                cwd: '~/d/tez',
                cwdBasename: 'tez',
                state: 'waitingPermission',
                jobId: 'aa11bb22',
                accountSlot: 'c1',
                own: true,
              ),
            ],
          ),
          host: host,
        );

        final mouse = await mouseOver(tester, _row('w'));
        final button = find.byKey(const Key('row-wake-under-w'));
        expect(tester.widget<RowAction>(button).onPressed, isNotNull);
        expect(find.byTooltip('Restart under another login'), findsOneWidget);

        Future<void> pick() async {
          await mouse.moveTo(tester.getCenter(_row('w')));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('row-wake-under-w')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(Key('login-menu-item-${c2.key}')));
          await tester.pumpAndSettle();
        }

        await pick();
        expect(find.text('Restart under another login?'), findsOneWidget);
        expect(find.textContaining('asking a permission'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(host.restarts, isEmpty, reason: 'the owner kept the turn');

        await pick();
        await tester.tap(find.widgetWithText(FilledButton, 'Restart'));
        await tester.pumpAndSettle();
        expect(host.restarts, [('aa11bb22', c2)]);
        expect(find.byType(Dialog), findsNothing);
      });

      /// The owner's word of 2026-10-28: «перед перезапуском сессии надо
      /// проверить, что сессия не стала работающей». The menu stood open
      /// while a turn began.
      testWidgets('one at work again by the pick is left as it was', (
        tester,
      ) async {
        final host = _RecordingHost()..logins = const [c1, c2];
        Map<String, Object?> row(String state) => snapshotJson(
          agents: [
            agentSessionJson(
              id: 'w',
              name: 'w',
              vendor: 'claude',
              cwd: '~/d/tez',
              cwdBasename: 'tez',
              state: state,
              jobId: 'aa11bb22',
              accountSlot: 'c1',
              own: true,
            ),
          ],
        );
        await open(
          tester,
          withCentre: true,
          snapshot: row('waitingInput'),
          host: host,
        );

        await mouseOver(tester, _row('w'));
        await tester.tap(find.byKey(const Key('row-wake-under-w')));
        await tester.pumpAndSettle();
        helper.publish(row('working'));
        await tester.pump();
        await tester.pump();
        await tester.tap(find.byKey(Key('login-menu-item-${c2.key}')));
        await tester.pumpAndSettle();

        expect(host.restarts, isEmpty);
        expect(
          find.textContaining('The conversation is at work again'),
          findsOneWidget,
        );
      });

      testWidgets('a waiting one Claude Code did not unload says why', (
        tester,
      ) async {
        final host = _RecordingHost()
          ..logins = const [c1, c2]
          ..wake = const JobLoginNotChanged(JobLoginTrouble.notUnloaded);
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            agents: [
              agentSessionJson(
                id: 'w',
                name: 'w',
                vendor: 'claude',
                cwd: '~/d/tez',
                cwdBasename: 'tez',
                state: 'waitingInput',
                jobId: 'aa11bb22',
                accountSlot: 'c1',
                own: true,
              ),
            ],
          ),
          host: host,
        );

        await mouseOver(tester, _row('w'));
        await tester.tap(find.byKey(const Key('row-wake-under-w')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('login-menu-item-${c2.key}')));
        await tester.pumpAndSettle();

        expect(find.text('The login was not changed'), findsOneWidget);
        expect(find.textContaining('did not unload'), findsOneWidget);
      });

      /// The owner's word of 2026-10-30: «я хочу сразу видеть результат».
      /// The row names the picked login while the job is still being moved,
      /// and goes on naming it until the helper says the same.
      testWidgets('its row names the new login at once, until the helper '
          'agrees', (tester) async {
        final answer = Completer<JobLoginChange>();
        final host = _RecordingHost()
          ..logins = const [c1, c2]
          ..wakeAnswer = answer;
        Map<String, Object?> under(String slot) => snapshotJson(
          unloadedSessions: [unloadedSessionJson(accountSlot: slot, own: true)],
        );
        Finder named(String slot) => find.descendant(
          of: find.byType(AgentsBlock),
          matching: find.text(slot),
        );
        await open(tester, withCentre: true, snapshot: under('c1'), host: host);
        expect(named('c1'), findsOneWidget);

        final mouse = await mouseOver(tester, _row('dartboard'));
        await tester.tap(find.byKey(const Key('row-wake-under-$id')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('login-menu-item-${c2.key}')));
        await tester.pumpAndSettle();

        // Still being moved: the row already says where it goes.
        expect(host.moves, [('bb0b8993', c2)]);
        expect(named('c2'), findsOneWidget);
        expect(named('c1'), findsNothing);

        // A second press offers the login it came from, not the one it goes
        // to.
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        await mouse.moveTo(tester.getCenter(_row('dartboard')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('row-wake-under-$id')));
        await tester.pumpAndSettle();
        expect(find.byKey(Key('login-menu-item-${c1.key}')), findsOneWidget);
        expect(find.byKey(Key('login-menu-item-${c2.key}')), findsNothing);
        await tester.tapAt(const Offset(4, 4));
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('login-menu')), findsNothing);
        expect(named('c2'), findsOneWidget);

        answer.complete(const JobLoginChanged());
        await tester.pumpAndSettle();
        expect(named('c2'), findsOneWidget);

        // The helper has not looked again yet.
        helper.publish(under('c1'));
        await tester.pumpAndSettle();
        expect(named('c2'), findsOneWidget);

        // Once it agrees, the row is the helper's word again.
        helper.publish(under('c2'));
        await tester.pumpAndSettle();
        helper.publish(under('c1'));
        await tester.pumpAndSettle();
        expect(named('c1'), findsOneWidget);
      });

      testWidgets('a job left where it was names its old login again', (
        tester,
      ) async {
        final answer = Completer<JobLoginChange>();
        final host = _RecordingHost()
          ..logins = const [c1, c2]
          ..wakeAnswer = answer;
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            unloadedSessions: [
              unloadedSessionJson(accountSlot: 'c1', own: true),
            ],
          ),
          host: host,
        );
        Finder named(String slot) => find.descendant(
          of: find.byType(AgentsBlock),
          matching: find.text(slot),
        );

        await mouseOver(tester, _row('dartboard'));
        await tester.tap(find.byKey(const Key('row-wake-under-$id')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('login-menu-item-${c2.key}')));
        await tester.pumpAndSettle();
        expect(named('c2'), findsOneWidget);

        answer.complete(const JobLoginNotChanged(JobLoginTrouble.unreadable));
        await tester.pumpAndSettle();
        expect(find.text('The login was not changed'), findsOneWidget);
        expect(named('c1'), findsOneWidget);
        expect(named('c2'), findsNothing);
      });

      testWidgets('a job left where it was says why', (tester) async {
        final host = _RecordingHost()
          ..logins = const [c1, c2]
          ..wake = const JobLoginNotChanged(JobLoginTrouble.unreadable);
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            unloadedSessions: [
              unloadedSessionJson(accountSlot: 'c1', own: true),
            ],
          ),
          host: host,
        );

        await mouseOver(tester, _row('dartboard'));
        await tester.tap(find.byKey(const Key('row-wake-under-$id')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('login-menu-item-${c2.key}')));
        await tester.pumpAndSettle();

        expect(find.text('The login was not changed'), findsOneWidget);
        expect(find.textContaining('left as it was'), findsOneWidget);
      });
    });

    /// The owner's choice of 2026-10-23: a codex thread no window shows came
    /// back every time and had nothing to close it with.
    testWidgets('a codex thread no window shows is deleted by codex, its row '
        'gone at once and back when codex keeps it', (tester) async {
      const thread = '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10';
      final answer = Completer<JobRemoval>();
      final host = _RecordingHost()..answer = answer;
      final rows = snapshotJson(
        agents: [
          agentSessionJson(
            id: 't',
            name: 'home',
            vendor: 'codex',
            cwd: '~',
            pid: null,
            threadId: thread,
          ),
        ],
      );
      await open(tester, withCentre: true, snapshot: rows, host: host);

      await mouseOver(tester, _row('home'));
      expect(find.byKey(const Key('row-stop-t')), findsNothing);
      await tester.tap(find.byKey(const Key('row-remove-t')));
      await tester.pumpAndSettle();
      expect(find.text('Delete the conversation?'), findsOneWidget);
      expect(find.textContaining('Codex deletes'), findsOneWidget);
      expect(find.textContaining('worktree'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.threadRemovals, [thread]);
      expect(host.removals, isEmpty);
      expect(_row('home'), findsNothing);

      answer.complete(const JobNotRemoved('no such thread'));
      await tester.pumpAndSettle();
      expect(find.text('Codex answered:'), findsOneWidget);
      expect(find.text('no such thread'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();
      expect(_row('home'), findsOneWidget);
    });

    /// The owner's word of 2026-10-23, 00:44: «она должна остаться серым
    /// выгруженным рядом как у Claude». The bin is codex's delete, as on a
    /// thread the server still holds; there is nothing to stop or unload.
    testWidgets('a codex thread the server let go is a grey row with its bin', (
      tester,
    ) async {
      const thread = '01a164ad-82ff-7c60-b8ab-944bee4e580a';
      const id = 'thread-codex-501-$thread';
      final answer = Completer<JobRemoval>();
      final host = _RecordingHost()..answer = answer;
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(
          unloadedSessions: [
            unloadedThreadJson(
              own: true,
              unloadedAt: '2026-08-24T08:40:00.000Z',
            ),
          ],
        ),
      );

      await mouseOver(tester, _row('myфф'));
      expect(find.text('unloaded'), findsNothing);
      expect(find.byKey(const Key('row-unload-$id')), findsNothing);
      expect(find.byKey(const Key('row-stop-$id')), findsNothing);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Codex deletes'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.threadRemovals, [thread]);
      expect(host.removals, isEmpty);
      expect(_row('myфф'), findsNothing);
      answer.complete(const JobRemoved());
      await tester.pumpAndSettle();
    });

    /// The owner's word of 2026-10-23: «архивировать в кодексе это
    /// не выгрузить в claude» — the server unloads the thread by itself.
    testWidgets('a codex thread no window shows has no stop square', (
      tester,
    ) async {
      const thread = '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10';
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 't',
              name: 'home',
              vendor: 'codex',
              cwd: '~',
              pid: null,
              threadId: thread,
            ),
          ],
        ),
      );

      await mouseOver(tester, _row('home'));
      expect(find.byKey(const Key('row-remove-t')), findsOneWidget);
      expect(find.byKey(const Key('row-unload-t')), findsNothing);
      expect(find.byKey(const Key('row-stop-t')), findsNothing);
    });

    testWidgets('says what Claude Code said when the job stays', (
      tester,
    ) async {
      final host = _RecordingHost()
        ..removal = const JobNotRemoved(
          'kept bb0b8993 — its worktree is still at /w/dartboard',
        );
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(unloadedSessions: [unloadedSessionJson()]),
        host: host,
      );

      await mouseOver(tester, _row('dartboard'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('The conversation was not deleted'), findsOneWidget);
      expect(
        find.text('kept bb0b8993 — its worktree is still at /w/dartboard'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();

      // Still there, and the owner may ask again.
      expect(_row('dartboard'), findsOneWidget);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.text('Delete the conversation?'), findsOneWidget);
    });

    testWidgets('says why when Claude Code was not asked', (tester) async {
      final host = _RecordingHost()
        ..removal = const JobRemovalFailed(JobRemovalTrouble.noAnswer);
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(unloadedSessions: [unloadedSessionJson()]),
        host: host,
      );

      await mouseOver(tester, _row('dartboard'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('The conversation was not deleted'), findsOneWidget);
      expect(
        find.text('Claude Code did not answer within 30 seconds.'),
        findsOneWidget,
      );
    });

    /// It has no tab to go to, and `claude attach` wakes it: a press opens
    /// it in the app's own console, by its job.
    testWidgets('a press on an own one opens it in the console', (
      tester,
    ) async {
      final host = _RecordingHost()..terminalFound = true;
      await open(
        tester,
        snapshot: snapshotJson(
          unloadedSessions: [unloadedSessionJson(own: true)],
        ),
        host: host,
      );

      await tester.tap(_row('dartboard'));
      await tester.pumpAndSettle();

      expect(host.consoles, ['bb0b8993']);
      expect(host.activations, isEmpty);
      expect(host.sections, isEmpty);
    });

    /// The owner's 2026-10-20 report: woken unasked in the console, a foreign
    /// conversation came back foreign and the console closed under the hands
    /// typing in it. A helper too old to say whose it is asks as well.
    for (final own in [false, null]) {
      testWidgets('a press on one with own $own asks first, and «Show» '
          'marks its job', (tester) async {
        helper.reply('set_session_own', {});
        final host = _RecordingHost();
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            unloadedSessions: [unloadedSessionJson(own: own)],
          ),
          host: host,
        );

        await tester.tap(_row('dartboard'));
        await tester.pumpAndSettle();
        final words = AppLocalizations.of(tester.element(_row('dartboard')))!;
        expect(find.text(words.showSessionTitle('dartboard')), findsOneWidget);
        expect(host.consoles, isEmpty);

        await tester.tap(find.text(words.showSessionShow));
        await tester.pumpAndSettle();
        expect(
          helper.requests
              .where((request) => request.type == 'set_session_own')
              .map((request) => request.payload),
          [
            {'job_id': 'bb0b8993', 'own': true},
          ],
        );
        expect(host.consoles, ['bb0b8993']);
      });
    }

    /// What the card can say of a conversation with no process: Claude Code's
    /// word about the turn it was left in, when it was unloaded, and its id.
    /// Nothing about a process, and no commands that bring it back: «убери
    /// "вернуться" с agents и attach - это перестало быть актуальным» (the
    /// owner, 2026-11-09).
    testWidgets('its card says when it was unloaded and its id', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          unloadedSessions: [unloadedSessionJson(jobState: 'blocked')],
        ),
      );
      await mouseOver(tester, _row('dartboard'));

      final lines = card(tester);
      expect(lines, contains('Claude · unloaded · was waiting for an answer'));
      expect(
        lines.where((line) => line.startsWith('unloaded 45 min ago, ')),
        hasLength(1),
      );
      expect(lines, contains('bb0b8993'));
      expect(lines.where((line) => line.contains('come back')), isEmpty);
      expect(lines.where((line) => line.contains('attach')), isEmpty);
      expect(lines.where((line) => line.contains('process')), isEmpty);
      expect(lines.where((line) => line.contains('of a core')), isEmpty);
      expect(lines.where((line) => line.contains('pid')), isEmpty);
    });

    /// A codex thread the server let go says no word about a turn — codex
    /// keeps none — and its thread's end, copied whole.
    testWidgets('the card of a grey codex thread copies its whole id', (
      tester,
    ) async {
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
      await open(
        tester,
        snapshot: snapshotJson(unloadedSessions: [unloadedThreadJson()]),
      );
      await mouseOver(tester, _row('myфф'));

      final lines = card(tester);
      expect(lines, contains('Codex · unloaded'));
      expect(lines, contains('ee4e580a'));
      expect(lines.where((line) => line.contains('codex resume')), isEmpty);
      await tester.tap(find.byKey(const ValueKey('agent-card-id-copy')));
      await tester.pump();
      expect(copied, ['01a164ad-82ff-7c60-b8ab-944bee4e580a']);
    });

    /// The button that copies the id is square with eased corners, as the
    /// card's other buttons are, and the line ends where its sheets are seen
    /// rather than where its square does: «кнопка копирования id сессии
    /// в карточке почему-то круглая. у нас нигде нет круглых кнопок. и
    /// сделай, чтобы она выравнивалась не по невидимому краю кнопки, а по
    /// видимому краю значка» (the owner, 2026-11-09).
    testWidgets('the id copy button is square and ends at its sheets', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(unloadedSessions: [unloadedThreadJson()]),
      );
      await mouseOver(tester, _row('myфф'));

      final copy = find.byKey(const ValueKey('agent-card-id-copy'));
      final button = find.descendant(
        of: copy,
        matching: find.byType(IconButton),
      );
      final shape = tester
          .widget<Material>(
            find.descendant(of: button, matching: find.byType(Material)).first,
          )
          .shape;
      expect(shape, isA<RoundedRectangleBorder>());
      final line = tester.getRect(
        find.ancestor(of: copy, matching: find.byType(Row)).first,
      );
      final square = tester.getRect(button);
      expect(square.size, const Size.square(copyButtonSize));
      expect(square.right - copyMarkAir, moreOrLessEquals(line.right));
    });

    /// A word about the turn this build does not know is Claude Code's to
    /// explain, not the card's to guess; a moment the file did not give is not
    /// made up either.
    testWidgets('its card leaves unsaid what it cannot say', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          unloadedSessions: [
            unloadedSessionJson(jobState: 'awaiting_review', unloadedAt: null),
          ],
        ),
      );
      await mouseOver(tester, _row('dartboard'));

      final lines = card(tester);
      expect(lines, contains('Claude · unloaded'));
      expect(lines.where((line) => line.contains('ago')), isEmpty);
    });
  });

  /// A background conversation of Claude Code at work is unloaded and
  /// deleted by Claude Code: the owner's word of 2026-10-19, «если я хочу её
  /// завершить полностью, мне надо выгрузить, дождаться, когда обновится
  /// информация в панели, и только потом её можно удалить. хочется ускорить
  /// этот процесс, и отдельно сделать выгрузку», and the choice «призрак +
  /// корзина».
  group('a background conversation at work', () {
    const id = 'job-claude-501-975e0f1b';
    const job = '975e0f1b';

    Map<String, Object?> atWork() => agentSessionJson(
      id: id,
      name: 'kj',
      vendor: 'claude',
      state: 'working',
      jobId: job,
    );

    Future<TestGesture> mouseOver(WidgetTester tester, Finder what) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(what));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    /// The stop, and «Unload» in the question it asks.
    Future<void> unloadByStop(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('row-unload-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Unload'));
      await tester.pumpAndSettle();
    }

    List<Map<String, Object?>> tracking() => [
      for (final request in helper.requests)
        if (request.type == 'set_session_tracking') request.payload,
    ];

    testWidgets('offers the stop square and the bin, and a row with no job the '
        'stop', (tester) async {
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            atWork(),
            agentSessionJson(id: 't', name: 'term', vendor: 'claude'),
          ],
        ),
      );

      final mouse = await mouseOver(tester, _row('kj'));
      final theme = Theme.of(tester.element(_row('kj')));
      final stop = tester.widget<AgentMark>(
        find.descendant(
          of: find.byKey(const Key('row-unload-$id')),
          matching: find.byType(AgentMark),
        ),
      );
      // The sign of what the press does, the stop of a player, rather than
      // of the row it leaves; in red, since it takes the process away
      // mid-turn.
      expect(stop.sign, AgentSign.stop);
      expect(stop.color, theme.colorScheme.error);
      expect(_signIn(tester, 'row-remove-$id'), AgentSign.bin);
      expect(find.byKey(const Key('row-stop-$id')), findsNothing);

      await mouse.moveTo(tester.getCenter(_row('term')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('row-stop-t')), findsOneWidget);
      expect(find.byKey(const Key('row-unload-t')), findsNothing);
      expect(find.byKey(const Key('row-remove-t')), findsNothing);
    });

    /// «давай добавим тултипы ко всем кнопкам в рядах», the owner's word of
    /// 2026-10-19: a button says what it does once the pointer rests on it,
    /// and not while it only passes. The buttons are in the card since, and
    /// say it in a word beside the sign: the card is what waits for the
    /// pointer to rest.
    testWidgets('each button says what it does once the pointer rests on it', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            atWork(),
            agentSessionJson(id: 't', name: 'term', vendor: 'claude'),
          ],
        ),
      );
      final card = find.byType(AgentHoverCard);
      Finder said(String word) =>
          find.descendant(of: card, matching: find.byTooltip(word));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Unload the conversation'), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(said('Unload the conversation'), findsOneWidget);
      expect(said('Delete the conversation'), findsOneWidget);

      await mouse.moveTo(tester.getCenter(_row('term')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(said('Stop the session'), findsOneWidget);
    });

    /// «и диалог с предупреждением», the owner's word of 2026-10-19: the
    /// stop cuts a turn off, and the question says so while one is going.
    testWidgets(
      'the stop square asks first, warns of a turn going, and «Cancel» '
      'does nothing',
      (tester) async {
        final host = _RecordingHost();
        await open(
          tester,
          withCentre: true,
          centreJob: job,
          snapshot: snapshotJson(agents: [atWork()]),
          host: host,
        );

        await mouseOver(tester, _row('kj'));
        await tester.tap(find.byKey(const Key('row-unload-$id')));
        await tester.pumpAndSettle();

        expect(find.text('Unload the conversation?'), findsOneWidget);
        expect(find.textContaining('mid-turn'), findsOneWidget);
        expect(find.textContaining('claude attach 975e0f1b'), findsOneWidget);
        final cancel = find.widgetWithText(TextButton, 'Cancel');
        expect(tester.widget<TextButton>(cancel).autofocus, isTrue);
        final unload = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Unload'),
        );
        expect(
          unload.style?.backgroundColor?.resolve({}),
          Theme.of(tester.element(cancel)).colorScheme.error,
        );
        await tester.tap(cancel);
        await tester.pumpAndSettle();

        expect(find.byType(Dialog), findsNothing);
        expect(host.unloads, isEmpty);
        expect(tracking(), isEmpty);
      },
    );

    testWidgets('a session waiting for its next turn is not warned of one', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: id,
              name: 'kj',
              vendor: 'claude',
              state: 'waitingInput',
              jobId: job,
            ),
          ],
        ),
        host: _RecordingHost(),
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-unload-$id')));
      await tester.pumpAndSettle();

      expect(find.text('Unload the conversation?'), findsOneWidget);
      expect(find.textContaining('middle of a turn'), findsNothing);
    });

    /// The command the question names is the one the card will name once
    /// the row is grey: the alias of the session's login.
    testWidgets('the question names its login\'s alias', (tester) async {
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: id,
              name: 'kj',
              vendor: 'claude',
              state: 'waitingInput',
              jobId: job,
              accountSlot: 'c2',
            ),
          ],
        ),
        host: _RecordingHost(),
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-unload-$id')));
      await tester.pumpAndSettle();

      expect(find.textContaining('c2 attach 975e0f1b'), findsOneWidget);
      expect(find.textContaining('claude attach'), findsNothing);
    });

    testWidgets('the stop square unloads it once agreed, and stops watching it '
        'first', (tester) async {
      helper.reply('set_session_tracking', {});
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [atWork()]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await unloadByStop(tester);

      expect(host.unloads, [job]);
      expect(find.byType(Dialog), findsNothing);
      expect(tracking(), [
        {'session_id': id, 'muted': true},
      ]);

      // The process stays until the helper looks again, under a row that
      // already stands unloaded.
      final row = controller.agentRows.single;
      expect(row.state, AgentSessionState.unloaded);
      expect(row.jobId, job);
    });

    testWidgets('the row stands unloaded before Claude Code answers', (
      tester,
    ) async {
      helper.reply('set_session_tracking', {});
      final answer = Completer<JobUnload>();
      final host = _RecordingHost()..unloadAnswer = answer;
      final controller = await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [atWork()]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await unloadByStop(tester);

      expect(host.unloads, [job]);
      // Not answered yet: the row is already the unloaded conversation.
      expect(controller.agentRows.single.state, AgentSessionState.unloaded);
      answer.complete(const JobNotUnloaded('no'));
      await tester.pumpAndSettle();
      // Claude Code did not stop it: the row is at work again.
      expect(find.text('The conversation was not unloaded'), findsOneWidget);
      expect(
        controller.agentRows.single.state,
        isNot(AgentSessionState.unloaded),
      );
    });

    testWidgets('one already not watched is not silenced again', (
      tester,
    ) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [atWork()],
          settings: settingsJson(mutedSessions: [id]),
        ),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await unloadByStop(tester);

      expect(host.unloads, [job]);
      expect(tracking(), isEmpty);
    });

    testWidgets('says what Claude Code said when it did not stop, and '
        'watches it again', (tester) async {
      helper.reply('set_session_tracking', {});
      final host = _RecordingHost()
        ..unload = const JobNotUnloaded(
          "couldn't stop 975e0f1b — the background service may be restarting",
        );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [atWork()]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await unloadByStop(tester);

      expect(find.text('The conversation was not unloaded'), findsOneWidget);
      expect(
        find.text(
          "couldn't stop 975e0f1b — the background service may be restarting",
        ),
        findsOneWidget,
      );
      expect(tracking(), [
        {'session_id': id, 'muted': true},
        {'session_id': id, 'muted': false},
      ]);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();

      // Still at work, and the owner may press again.
      await unloadByStop(tester);
      expect(host.unloads, [job, job]);
    });

    testWidgets('the bin asks once, says the turn going is lost, and '
        'deletes it by its job', (tester) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            {...atWork(), 'cwd': '~/dev/kj'},
          ],
        ),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();

      expect(find.text('Delete the conversation?'), findsOneWidget);
      // Mid-turn, it says the answer begun is lost, not only that it runs
      // (task 193).
      expect(find.text(_midTurnRemoved), findsOneWidget);
      expect(find.text(_processRuns), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.removals, [job]);
      // Its project, for the page its console leaves (task 342).
      expect(host.removedProjects, ['~/dev/kj']);
      expect(host.unloads, isEmpty);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('the bin of a session at rest says its process runs', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: id,
              name: 'kj',
              vendor: 'claude',
              state: 'waitingInput',
              jobId: job,
            ),
          ],
        ),
        host: _RecordingHost(),
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();

      expect(find.text(_processRuns), findsOneWidget);
      expect(find.text(_midTurnRemoved), findsNothing);
      expect(find.byKey(const ValueKey('session-held-lines')), findsNothing);
    });

    /// Task 193: the owner deleted mid-turn the session that held #170, and
    /// the question said nothing of it; the task stayed with a session that
    /// was gone.
    testWidgets('the bin names what the session holds and lets it go once '
        'Claude Code deleted it', (tester) async {
      final holding = _Holding()..items = _heldItems;
      final host = _RecordingHost()..holding = holding;
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [atWork()]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();

      expect(holding.askedOf.last.jobId, job);
      expect(find.text(_heldLetGoBrief), findsOneWidget);
      expect(holding.released, isEmpty, reason: 'not before the press');

      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.removals, [job]);
      // By the session as pressed: it went by no other conversation since.
      expect([for (final row in holding.released.single) row.id], [id]);
    });

    testWidgets('a /clear while the bin asks names and lets go of what the '
        'conversation it went on with holds too, its row gone since', (
      tester,
    ) async {
      final holding = _Holding()..byConversation = {'conv-2': _heldItems};
      final host = _RecordingHost()..holding = holding;
      Map<String, Object?> row(String conversation) => agentSessionJson(
        id: id,
        name: 'kj',
        vendor: 'claude',
        state: 'waitingInput',
        jobId: job,
        conversationId: conversation,
      );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row('conv-1')]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('session-held-lines')), findsNothing);
      helper.publish(snapshotJson(agents: [row('conv-2')]));
      await tester.pumpAndSettle();
      // The tasks moved to the new conversation are named once a tracker
      // is heard of.
      holding.notifyListeners();
      await tester.pump();
      expect(find.text(_heldLetGoBrief), findsOneWidget);
      // The row gone before Claude Code answered: the conversation it went
      // by is not forgotten.
      helper.publish(snapshotJson(agents: []));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.removals, [job]);
      expect(
        [for (final row in holding.released.single) row.conversationId],
        ['conv-1', 'conv-2'],
      );
    });

    testWidgets('a conversation the row went by between two frames is let '
        'go of too', (tester) async {
      final holding = _Holding();
      final host = _RecordingHost()..holding = holding;
      Map<String, Object?> row(String conversation) => agentSessionJson(
        id: id,
        name: 'kj',
        vendor: 'claude',
        state: 'waitingInput',
        jobId: job,
        conversationId: conversation,
      );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row('conv-1')]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      helper
        ..publish(snapshotJson(agents: [row('conv-2')]))
        ..publish(snapshotJson(agents: []));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(
        [for (final row in holding.released.single) row.conversationId],
        ['conv-1', 'conv-2'],
      );
    });

    testWidgets('a conversation another session took up since is not let go '
        'of, nor named', (tester) async {
      final holding = _Holding()
        ..byConversation = {
          'conv-2': [_heldItems.last],
          'conv-3': [_heldItems.first],
        };
      final host = _RecordingHost()..holding = holding;
      Map<String, Object?> row(
        String conversation, {
        String rowId = id,
        String jobId = job,
      }) => agentSessionJson(
        id: rowId,
        name: 'kj',
        vendor: 'claude',
        state: 'waitingInput',
        jobId: jobId,
        conversationId: conversation,
      );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row('conv-1')]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [row('conv-2')]));
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [row('conv-3')]));
      await tester.pumpAndSettle();
      // `claude --resume conv-2` in another job.
      helper.publish(
        snapshotJson(
          agents: [
            row('conv-3'),
            row('conv-2', rowId: 'claude:501:300:2', jobId: 'job-2'),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Owner words'), findsOneWidget);
      expect(find.textContaining('Exact accept word'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(
        [for (final row in holding.released.single) row.conversationId],
        ['conv-1', 'conv-3'],
      );
    });

    testWidgets('the job back in another process while the bin asks is the '
        'session still', (tester) async {
      final holding = _Holding()..byConversation = {'conv-2': _heldItems};
      final host = _RecordingHost()..holding = holding;
      Map<String, Object?> row(String conversation, {String rowId = id}) =>
          agentSessionJson(
            id: rowId,
            name: 'kj',
            vendor: 'claude',
            state: 'waitingInput',
            jobId: job,
            conversationId: conversation,
          );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row('conv-1')]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      helper.publish(
        snapshotJson(agents: [row('conv-2', rowId: 'claude:501:400:2')]),
      );
      await tester.pumpAndSettle();
      expect(find.text(_heldLetGoBrief), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.removals, [job]);
      expect(
        [for (final row in holding.released.single) row.conversationId],
        ['conv-1', 'conv-2'],
      );
    });

    testWidgets('a /clear heard of after the tracker that names it still '
        'names it', (tester) async {
      final holding = _Holding()..byConversation = {'conv-2': _heldItems};
      final host = _RecordingHost()..holding = holding;
      Map<String, Object?> row(String conversation) => agentSessionJson(
        id: id,
        name: 'kj',
        vendor: 'claude',
        state: 'waitingInput',
        jobId: job,
        conversationId: conversation,
      );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row('conv-1')]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      // The tracker read first, its holder the conversation yet unheard of.
      holding.notifyListeners();
      await tester.pump();
      expect(find.byKey(const ValueKey('session-held-lines')), findsNothing);
      helper.publish(snapshotJson(agents: [row('conv-2')]));
      await tester.pumpAndSettle();

      expect(find.text(_heldLetGoBrief), findsOneWidget);
    });

    testWidgets('the process the job left, listed a cycle more by its '
        'conversation, leaves that conversation the session\'s', (
      tester,
    ) async {
      final holding = _Holding()
        ..byConversation = {
          'conv-1': [_heldItems.last],
        };
      final host = _RecordingHost()..holding = holding;
      const prior = 'claude:501:300:1';
      const current = 'claude:501:400:2';
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: prior,
              name: 'prior',
              vendor: 'claude',
              conversationId: 'conv-1',
              state: 'waitingInput',
            ),
            agentSessionJson(
              id: current,
              name: 'kj',
              vendor: 'claude',
              jobId: job,
              conversationId: 'conv-1',
              state: 'waitingInput',
            ),
          ],
        ),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$current')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Exact accept word'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.removals, [job]);
      expect(
        [for (final row in holding.released.single) row.conversationId],
        ['conv-1'],
      );
    });

    testWidgets('a conversation taken up by another session once the row '
        'is gone is not let go of, nor named', (tester) async {
      const conversation = '16a16afd-2a66-4ae8-854e-84d80be650ef';
      final holding = _Holding()
        ..byConversation = {
          conversation: [_heldItems.last],
        };
      final host = _RecordingHost()..holding = holding;
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: id,
              name: 'kj',
              vendor: 'claude',
              jobId: job,
              state: 'waitingInput',
              conversationId: conversation,
            ),
          ],
        ),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Exact accept word'), findsOneWidget);
      // `claude --resume` of it in a terminal, the job's row gone.
      helper.publish(
        snapshotJson(
          agents: [
            agentSessionJson(
              id: 'claude:501:400:2',
              name: 'resumed',
              vendor: 'claude',
              state: 'waitingInput',
              conversationId: conversation,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Exact accept word'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.removals, [job]);
      expect(holding.released.single, isEmpty);
    });

    testWidgets('the job gone on to another process while its old one is '
        'still listed is seen in both', (tester) async {
      final holding = _Holding()
        ..byConversation = {
          'conv-2': [_heldItems.last],
        };
      final host = _RecordingHost()..holding = holding;
      const oldId = 'claude:501:300:1';
      const newId = 'claude:501:400:2';
      Map<String, Object?> row(
        String rowId,
        String? jobId,
        String conversation,
      ) => agentSessionJson(
        id: rowId,
        name: 'kj',
        vendor: 'claude',
        state: 'waitingInput',
        jobId: jobId,
        conversationId: conversation,
      );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row(oldId, job, 'conv-1')]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$oldId')));
      await tester.pumpAndSettle();
      helper.publish(
        snapshotJson(
          agents: [row(oldId, null, 'conv-1'), row(newId, job, 'conv-2')],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Exact accept word'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.removals, [job]);
      expect(
        [for (final row in holding.released.single) row.conversationId],
        ['conv-1', 'conv-2'],
      );
    });

    testWidgets('a conversation another session took up since is known by '
        'any case of its id', (tester) async {
      const old = '16a16afd-2a66-4ae8-854e-84d80be650ef';
      final holding = _Holding()
        ..byConversation = {
          old: [_heldItems.last],
        };
      final host = _RecordingHost()..holding = holding;
      Map<String, Object?> row(
        String conversation, {
        String rowId = id,
        String jobId = job,
      }) => agentSessionJson(
        id: rowId,
        name: 'kj',
        vendor: 'claude',
        state: 'waitingInput',
        jobId: jobId,
        conversationId: conversation,
      );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row('conv-1')]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [row(old)]));
      await tester.pumpAndSettle();
      expect(find.textContaining('Exact accept word'), findsOneWidget);
      helper.publish(
        snapshotJson(
          agents: [
            row('conv-3'),
            row(old.toUpperCase(), rowId: 'claude:501:300:2', jobId: 'job-2'),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Exact accept word'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(
        [for (final row in holding.released.single) row.conversationId],
        ['conv-1', 'conv-3'],
      );
    });

    testWidgets('a turn that ended while the bin asks stays unsaid once the '
        'row is gone', (tester) async {
      Map<String, Object?> row(String state) => agentSessionJson(
        id: id,
        name: 'kj',
        vendor: 'claude',
        state: state,
        jobId: job,
      );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row('working')]),
        host: _RecordingHost(),
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.text(_midTurnRemoved), findsOneWidget);
      helper.publish(snapshotJson(agents: [row('waitingInput')]));
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: []));
      await tester.pumpAndSettle();

      expect(find.text(_midTurnRemoved), findsNothing);
      expect(find.text(_processRuns), findsOneWidget);
    });

    testWidgets('a turn begun while the bin asks is said then', (tester) async {
      Map<String, Object?> row(String state) => agentSessionJson(
        id: id,
        name: 'kj',
        vendor: 'claude',
        state: state,
        jobId: job,
      );
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [row('waitingInput')]),
        host: _RecordingHost(),
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.text(_processRuns), findsOneWidget);

      helper.publish(snapshotJson(agents: [row('working')]));
      await tester.pumpAndSettle();

      expect(find.text(_midTurnRemoved), findsOneWidget);
      expect(find.text(_processRuns), findsNothing);
    });

    testWidgets('a job left running after its turn ended is no turn going', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: id,
              name: 'kj',
              vendor: 'claude',
              state: 'backgroundJob',
              jobId: job,
            ),
          ],
        ),
        host: _RecordingHost(),
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();

      expect(find.text(_processRuns), findsOneWidget);
      expect(find.text(_midTurnRemoved), findsNothing);
    });

    testWidgets('a deletion Claude Code refused lets nothing go', (
      tester,
    ) async {
      final holding = _Holding()..items = _heldItems;
      final host = _RecordingHost()
        ..holding = holding
        ..removal = const JobNotRemoved('kept the worktree');
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [atWork()]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.removals, [job]);
      expect(find.text('kept the worktree'), findsOneWidget);
      expect(holding.released, isEmpty);
    });

    testWidgets('one item the session holds is one sentence', (tester) async {
      final holding = _Holding()..items = [_heldItems.last];
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [atWork()]),
        host: _RecordingHost()..holding = holding,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();

      expect(
        find.text('Holds task 170 “Exact accept word”: it will be let go.'),
        findsOneWidget,
      );
    });

    testWidgets('the question names what a tracker read after it came up '
        'holds', (tester) async {
      final holding = _Holding();
      final host = _RecordingHost()..holding = holding;
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [atWork()]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('session-held-lines')), findsNothing);

      holding.put(_heldItems);
      await tester.pump();

      expect(find.text(_heldLetGoBrief), findsOneWidget);
    });

    testWidgets('the unload names what the session holds and keeps it', (
      tester,
    ) async {
      helper.reply('set_session_tracking', {});
      final holding = _Holding()..items = _heldItems;
      final host = _RecordingHost()..holding = holding;
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [atWork()]),
        host: host,
      );

      await mouseOver(tester, _row('kj'));
      await tester.tap(find.byKey(const Key('row-unload-$id')));
      await tester.pumpAndSettle();

      expect(find.text(_heldStaysBrief), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Unload'));
      await tester.pumpAndSettle();

      expect(host.unloads, [job]);
      expect(holding.released, isEmpty);
    });

    testWidgets('the stop square says the turn is cut off and names what '
        'the session holds', (tester) async {
      helper.reply('prepare_stop', {
        'id': 'challenge-1',
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {'process_count': 2, 'resident_bytes': 1073741824},
        'expires_at': '2026-08-24T09:01:00.000Z',
      });
      final holding = _Holding()..items = _heldItems;
      final host = _RecordingHost()..holding = holding;
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 't', name: 'term', vendor: 'claude')],
        ),
        host: host,
      );

      await mouseOver(tester, _row('term'));
      await tester.tap(find.byKey(const Key('row-stop-t')));
      await tester.pumpAndSettle();

      expect(find.text('Stop this agent session?'), findsOneWidget);
      expect(
        find.text(
          'The session is in the middle of a turn: the work stops where it '
          'stands, and the answer it began is lost.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('task 170 “Exact accept word”, stage “Design”'),
        findsOneWidget,
      );
      expect(find.text(_heldStays), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(holding.released, isEmpty);
    });
  });

  /// A window of codex deletes as a job of Claude Code's does, and stops
  /// nothing: the owner's word of 2026-10-26, «у сессий claude есть кнопки
  /// "выгрузить" и "удалить", а у сессий codex - "остановить". хочется
  /// единообразия». It has no unload: codex cannot unload a conversation at
  /// once. See `docs/records/2026-10-26-codex-unload-and-remove-report.md`
  /// and `docs/records/2026-10-26-codex-cannot-unload-report.md`.
  group('a codex window', () {
    const id = 'w';
    const thread = '01a174fc-989c-7ec3-8e47-77cae6358bc1';

    Map<String, Object?> window({String? threadId = thread}) =>
        agentSessionJson(
          id: id,
          name: 'bubble',
          state: 'working',
          tty: 'ttys004',
          threadId: threadId,
        );

    Future<void> mouseOver(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('bubble')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    void stops() {
      helper.reply('prepare_stop', {
        'id': 'challenge-1',
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {'process_count': 2, 'resident_bytes': 1073741824},
        'expires_at': '2026-08-24T09:01:00.000Z',
      });
      helper.reply('confirm_stop', {
        'id': 'result-1',
        'operation': 'graceful',
        'state': 'completed',
        'reason': null,
        'exited': [
          {'pid': 100, 'start_time': 1, 'uid': 501},
        ],
        'remaining': <Object?>[],
        'exclusions': <Object?>[],
        'signal_attempts': <Object?>[],
      });
    }

    /// The requests of the stop, in their order.
    List<String> routes() => [
      for (final request in helper.requests)
        if (request.type.contains('stop')) request.type,
    ];

    testWidgets('offers its bin alone', (tester) async {
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(agents: [window()]),
      );

      await mouseOver(tester);
      expect(_signIn(tester, 'row-remove-$id'), AgentSign.bin);
      expect(find.byKey(const Key('row-unload-$id')), findsNothing);
      expect(find.byKey(const Key('row-stop-$id')), findsNothing);
    });

    /// Codex saves no conversation before its name or its first turn: the
    /// bin closes the window.
    testWidgets('with no conversation yet offers its bin alone', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(agents: [window(threadId: null)]),
      );

      await mouseOver(tester);
      expect(find.byKey(const Key('row-remove-$id')), findsOneWidget);
      expect(find.byKey(const Key('row-unload-$id')), findsNothing);
      expect(find.byKey(const Key('row-stop-$id')), findsNothing);
    });

    testWidgets('deletes by one question: the window closes, then codex '
        'deletes the conversation', (tester) async {
      stops();
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(agents: [window()]),
        host: host,
      );

      await mouseOver(tester);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.text('Delete the conversation?'), findsOneWidget);
      // Mid-turn, as a job of Claude Code's (task 193).
      expect(
        find.text('The session is mid-turn: the answer it began is lost.'),
        findsOneWidget,
      );
      expect(find.text('Its Codex window closes.'), findsOneWidget);
      expect(routes(), isEmpty, reason: 'nothing asked before the yes');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(routes(), ['prepare_stop', 'confirm_stop']);
      expect(host.threadRemovals, [thread]);
      expect(host.removals, isEmpty);
      expect(find.byType(Dialog), findsNothing);
    });

    /// The host is told the window's terminal and the session's project, for
    /// the terminal to close and the centre on it to show the project (task
    /// 342); the window leaves the terminal alone from the stop until codex
    /// has answered.
    testWidgets('deleting the window holds its terminal and tells the host '
        'its project', (tester) async {
      stops();
      final answer = Completer<JobRemoval>();
      final host = _RecordingHost()..answer = answer;
      final controller = await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(
          agents: [
            {...window(), 'cwd': '~/dev/kj'},
          ],
        ),
        host: host,
      );
      expect(controller.holdsCodexWindow('ttys004'), isFalse);

      await mouseOver(tester);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(controller.holdsCodexWindow('ttys004'), isFalse);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(routes(), ['prepare_stop', 'confirm_stop']);
      expect(host.threadRemovals, [thread]);
      expect(host.threadProjects, ['~/dev/kj']);
      expect(host.threadTtys, ['ttys004']);
      expect(controller.holdsCodexWindow('ttys004'), isTrue);
      expect(controller.holdsCodexWindow('ttys009'), isFalse);

      answer.complete(const JobRemoved());
      await tester.pumpAndSettle();
      expect(controller.holdsCodexWindow('ttys004'), isFalse);
    });

    /// A window with no thread yet is stopped, and a thread it gets while
    /// the bin asks is its own: what that one holds is named.
    testWidgets('with no conversation yet names what one it got since holds', (
      tester,
    ) async {
      stops();
      const other = '01a174fc-989c-7ec3-8e47-77cae6358bc2';
      final holding = _Holding()
        ..byConversation = {
          other: [_heldItems.last],
        };
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(agents: [window(threadId: null)]),
        host: _RecordingHost()..holding = holding,
      );

      await mouseOver(tester);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Exact accept word'), findsNothing);
      helper.publish(snapshotJson(agents: [window(threadId: other)]));
      await tester.pumpAndSettle();

      expect(find.textContaining('Exact accept word'), findsOneWidget);
    });

    /// A thread the window left while the bin asked is not stopped: what it
    /// holds is not named.
    testWidgets('with no conversation yet names what the thread it goes by '
        'now holds, not one it left', (tester) async {
      stops();
      const other = '01a174fc-989c-7ec3-8e47-77cae6358bc2';
      final holding = _Holding()
        ..byConversation = {
          thread: [_heldItems.first],
          other: [_heldItems.last],
        };
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(agents: [window(threadId: null)]),
        host: _RecordingHost()..holding = holding,
      );

      await mouseOver(tester);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [window()]));
      await tester.pumpAndSettle();
      expect(find.textContaining('Owner words'), findsOneWidget);
      helper.publish(snapshotJson(agents: [window(threadId: other)]));
      await tester.pumpAndSettle();

      expect(find.textContaining('Owner words'), findsNothing);
      expect(find.textContaining('Exact accept word'), findsOneWidget);
    });

    /// The window went on to another thread while the bin asked: codex
    /// deletes the thread pressed, and only what that one held goes (codex
    /// review of task 193, round 2).
    testWidgets('lets go of what the thread pressed held, not of the one '
        'the window went on to', (tester) async {
      stops();
      const other = '01a174fc-989c-7ec3-8e47-77cae6358bc2';
      final holding = _Holding()
        ..byConversation = {
          thread: [_heldItems.first],
          other: [_heldItems.last],
        };
      final host = _RecordingHost()..holding = holding;
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(agents: [window()]),
        host: host,
      );

      await mouseOver(tester);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [window(threadId: other)]));
      await tester.pumpAndSettle();
      holding.notifyListeners();
      await tester.pump();
      expect(find.textContaining('epic 186'), findsOneWidget);
      expect(find.textContaining('task 170'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(host.threadRemovals, [thread]);
      expect(
        [for (final row in holding.released.single) row.threadId],
        [thread],
      );
    });

    /// The window's process outlives its close by seconds, and the helper
    /// sees it go a cycle later still: the row goes at once instead, as a
    /// job's does. The owner's word of 2026-10-28, 17:36: «после удаления
    /// сессии codex, она ещё долго висит в панели».
    testWidgets('deleted, its row goes at once, before the helper looks', (
      tester,
    ) async {
      stops();
      final answer = Completer<JobRemoval>();
      final host = _RecordingHost()..answer = answer;
      final below = agentSessionJson(id: 'z', name: 'zeta', state: 'working');
      final both = snapshotJson(agents: [window(), below]);
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: both,
        host: host,
      );

      await mouseOver(tester);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      // Gone while codex is still deleting it.
      expect(host.threadRemovals, [thread]);
      expect(_row('bubble'), findsNothing);

      answer.complete(const JobRemoved());
      await tester.pumpAndSettle();
      // The helper still sees the window's process: its row stays away.
      helper.publish(both);
      await tester.pumpAndSettle();
      expect(_row('bubble'), findsNothing);

      // Once the helper has let it go, a row of that thread is its word
      // again.
      helper.publish(snapshotJson(agents: [below]));
      await tester.pumpAndSettle();
      helper.publish(both);
      await tester.pumpAndSettle();
      expect(_row('bubble'), findsOneWidget);
    });

    /// Codex did not delete the conversation: the row is back.
    testWidgets('not deleted, its row comes back', (tester) async {
      stops();
      final host = _RecordingHost()
        ..removal = const JobNotRemoved('Error: no such file');
      final below = agentSessionJson(id: 'z', name: 'zeta', state: 'working');
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(agents: [window(), below]),
        host: host,
      );

      await mouseOver(tester);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Error: no such file'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();
      expect(_row('bubble'), findsOneWidget);
    });

    testWidgets('a window the helper would not close deletes nothing', (
      tester,
    ) async {
      helper.reply('prepare_stop', {
        'id': null,
        'state': 'rejected',
        'reason': 'unsafeTarget',
        'channel': 'local',
        'operation': 'graceful',
        'summary': null,
        'expires_at': null,
      });
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(agents: [window()]),
        host: host,
      );

      await mouseOver(tester);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('saqlume will not stop this session'), findsOneWidget);
      expect(routes(), ['prepare_stop']);
      expect(host.threadRemovals, isEmpty);
    });
  });

  /// `claude agents` or `claude attach`, standing in its list or in
  /// a conversation nobody can name: a row of its own, its tab and nothing
  /// else. The owner's choice of 2026-10-15, option 1 of point 2 in
  /// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
  /// Task 395: the unload and the bin of a live session take a press only
  /// while the centre shows it. The owner's word of 2026-12-16, «давай
  /// сделаем запрет на выгрузку и удаление сессии, если она сейчас не
  /// в центре», after a bin meant for one row took the next one's session
  /// mid-turn.
  group('the unload and the bin only in the centre', () {
    const id = 'job-claude-501-975e0f1b';
    const job = '975e0f1b';
    const centred = 'aaaa0001';

    Map<String, Object?> live({String? tty, bool? own}) => agentSessionJson(
      id: id,
      name: 'kj',
      vendor: 'claude',
      state: 'working',
      jobId: job,
      tty: tty,
      own: own,
    );
    final inCentre = agentSessionJson(
      id: 'job-claude-501-$centred',
      name: 'saqlume-2',
      vendor: 'claude',
      state: 'waitingInput',
      jobId: centred,
    );

    Future<TestGesture> mouseOver(WidgetTester tester, String name) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row(name)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    Finder plateSays(String text) => find.descendant(
      of: find.byKey(const ValueKey('session-plate')),
      matching: find.text(text),
    );

    bool takes(WidgetTester tester, String key) =>
        tester.widget<RowAction>(find.byKey(Key(key))).onPressed != null;
    Finder said(String word) => find.descendant(
      of: find.byType(AgentHoverCard),
      matching: find.byTooltip(word),
    );

    testWidgets('a session the centre does not show has both dead, saying '
        'what to do, and a press asks nothing', (tester) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        centreJob: centred,
        host: host,
        snapshot: snapshotJson(agents: [live(), inCentre]),
      );

      await mouseOver(tester, 'kj');
      expect(takes(tester, 'row-unload-$id'), isFalse);
      expect(takes(tester, 'row-remove-$id'), isFalse);
      expect(
        said('Open the session in the centre to unload it'),
        findsOneWidget,
      );
      expect(
        said('Open the session in the centre to delete it'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-unload-$id')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(host.removals, isEmpty);
      expect(host.unloads, isEmpty);
    });

    testWidgets('the centre coming to the session brings both to life in '
        'the open card, and going away takes them', (tester) async {
      final controller = await open(
        tester,
        withCentre: true,
        centreJob: centred,
        snapshot: snapshotJson(agents: [live(), inCentre]),
      );

      await mouseOver(tester, 'kj');
      expect(takes(tester, 'row-remove-$id'), isFalse);

      controller.showConsole(job);
      await tester.pumpAndSettle();
      expect(takes(tester, 'row-unload-$id'), isTrue);
      expect(takes(tester, 'row-remove-$id'), isTrue);
      expect(said('Delete the conversation'), findsOneWidget);

      controller.showConsole(centred);
      await tester.pumpAndSettle();
      expect(takes(tester, 'row-unload-$id'), isFalse);
      expect(takes(tester, 'row-remove-$id'), isFalse);
    });

    testWidgets('a press on a card the centre left before its frame does '
        'nothing: the moment of the press decides', (tester) async {
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        centreJob: job,
        host: host,
        snapshot: snapshotJson(agents: [live(), inCentre]),
      );

      await mouseOver(tester, 'kj');
      expect(takes(tester, 'row-remove-$id'), isTrue);
      // No frame between: the card still holds the live buttons.
      controller.showConsole(centred);
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);

      controller.showConsole(job);
      await tester.pumpAndSettle();
      controller.showConsole(centred);
      await tester.tap(find.byKey(const Key('row-unload-$id')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(host.removals, isEmpty);
      expect(host.unloads, isEmpty);
    });

    // The owner's answer of 2026-12-16, «Корзиной с любого ряда, как сейчас».
    testWidgets('an unloaded conversation keeps its bin from any row', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        centreJob: centred,
        snapshot: snapshotJson(
          agents: [inCentre],
          unloadedSessions: [unloadedSessionJson(own: true)],
        ),
      );

      await mouseOver(tester, 'dartboard');
      const unloaded = 'job-claude-501-bb0b8993';
      expect(takes(tester, 'row-remove-$unloaded'), isTrue);
      await tester.tap(find.byKey(const Key('row-remove-$unloaded')));
      await tester.pumpAndSettle();
      expect(find.text('Delete the conversation?'), findsOneWidget);
      // At once that it is the unloaded one: the owner's word of 2026-12-16,
      // «удаление выгруженной сессии сразу должно быть видно, чтобы не
      // перепутать». No process to stop.
      expect(plateSays('unloaded · dartboard · bb0b8993'), findsOneWidget);
      expect(find.text(_processRuns), findsNothing);
    });

    // The owner's answer of 2026-12-16, «Работают, как сейчас»; while the
    // window has not said its terminals, every terminal counts as its own.
    testWidgets("a foreign job in another program's terminal keeps both, "
        'once the window has said its terminals', (tester) async {
      final controller = await open(
        tester,
        withCentre: true,
        centreJob: centred,
        snapshot: snapshotJson(
          agents: [
            live(tty: 'ttys011', own: false),
            inCentre,
          ],
        ),
      );

      await mouseOver(tester, 'kj');
      expect(takes(tester, 'row-remove-$id'), isFalse);

      controller.reportConsoleTerminals(['ttys020']);
      await tester.pumpAndSettle();
      expect(takes(tester, 'row-unload-$id'), isTrue);
      expect(takes(tester, 'row-remove-$id'), isTrue);
    });

    // The owner's word of 2026-12-16, «нужно сделать так, чтобы можно было
    // быстро прочитать»: the session by its name, state, folder and job,
    // as its row says them, and a turn that begins meanwhile said then.
    testWidgets('the questions name the session on a plate, as its row '
        'does', (tester) async {
      await open(
        tester,
        withCentre: true,
        centreJob: job,
        snapshot: snapshotJson(agents: [live(), inCentre]),
      );

      final mouse = await mouseOver(tester, 'kj');
      await tester.tap(find.byKey(const Key('row-remove-$id')));
      await tester.pumpAndSettle();
      expect(plateSays('kj'), findsOneWidget);
      expect(plateSays('working · saqlume · 975e0f1b'), findsOneWidget);
      expect(
        find.text(
          'Claude Code deletes the conversation and its worktree, if it '
          'has one. This cannot be undone.',
        ),
        findsOneWidget,
      );

      helper.publish(
        snapshotJson(
          agents: [
            {...live(), 'state': 'waitingInput'},
            inCentre,
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        plateSays('waiting for input · saqlume · 975e0f1b'),
        findsOneWidget,
      );
      expect(find.text(_processRuns), findsOneWidget);
      // What else Claude Code does is a quiet line, as the mock drew it,
      // and the plate's sign is a sign of the mock's size, in the middle
      // of the plate's two lines (the owner's trial of task 395).
      expect(
        tester.widget<Text>(find.text(_processRuns)).style?.color,
        Theme.of(tester.element(find.text(_processRuns)))
            .colorScheme
            .onSurfaceVariant,
      );
      final sign = find.descendant(
        of: find.byKey(const ValueKey('session-plate')),
        matching: find.byType(FittedBox),
      );
      expect(tester.getSize(sign), const Size.square(22));
      expect(
        tester.getCenter(sign).dy,
        moreOrLessEquals(
          tester.getCenter(find.byKey(const ValueKey('session-plate'))).dy,
          epsilon: 1,
        ),
      );
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-unload-$id')));
      await tester.pumpAndSettle();
      expect(find.text('Unload the conversation?'), findsOneWidget);
      expect(plateSays('kj'), findsOneWidget);
      expect(
        plateSays('waiting for input · saqlume · 975e0f1b'),
        findsOneWidget,
      );
    });

    // What goes is the thread pressed: a window that went on to another
    // keeps the plate on the one deleted (review of the design, round 1).
    testWidgets('a codex window gone on to another thread while the bin '
        'asks keeps the plate on the thread pressed', (tester) async {
      Map<String, Object?> window(String thread, String name, String state) =>
          agentSessionJson(
            id: 'w',
            name: name,
            state: state,
            tty: 'ttys004',
            threadId: thread,
          );
      await open(
        tester,
        withCentre: true,
        centreTty: 'ttys004',
        snapshot: snapshotJson(
          agents: [
            window('01a174fc-989c-7ec3-8e47-77cae6358bc1', 'bubble', 'working'),
          ],
        ),
      );

      await mouseOver(tester, 'bubble');
      await tester.tap(find.byKey(const Key('row-remove-w')));
      await tester.pumpAndSettle();
      expect(plateSays('bubble'), findsOneWidget);
      expect(plateSays('working · saqlume · codex'), findsOneWidget);
      expect(find.text('Its Codex window closes.'), findsOneWidget);

      helper.publish(
        snapshotJson(
          agents: [
            window('01a174fc-989c-7ec3-8e47-77cae6358bc2', 'other', 'idle'),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(plateSays('bubble'), findsOneWidget);
      expect(plateSays('working · saqlume · codex'), findsOneWidget);
      expect(plateSays('other'), findsNothing);
    });

    // The card over the name in the window's line of state is the row's,
    // and refuses as it does.
    testWidgets("the line of state's card refuses as the row's does", (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 880);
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
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Material(
            child: SessionHeldCards(
              controller: controller,
              host: _RecordingHost(),
              child: Builder(
                builder: (context) => ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => Wrap(
                    children: [
                      ...?SessionCardsScope.of(context)
                          ?.partsOf(id)
                          ?.actions
                          ?.build(context),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      helper.publish(snapshotJson(agents: [live(), inCentre]));
      await tester.pumpAndSettle();
      controller.showConsole(centred);
      await tester.pumpAndSettle();
      expect(takes(tester, 'row-unload-$id'), isFalse);
      expect(takes(tester, 'row-remove-$id'), isFalse);

      controller.showConsole(job);
      await tester.pumpAndSettle();
      expect(takes(tester, 'row-unload-$id'), isTrue);
      expect(takes(tester, 'row-remove-$id'), isTrue);
    });

    testWidgets("a codex window waits for the centre in the window's "
        "terminal only, not in another program's", (tester) async {
      Map<String, Object?> window(String id, String name, String tty) =>
          agentSessionJson(
            id: id,
            name: name,
            state: 'working',
            tty: tty,
            threadId: '01a174fc-989c-7ec3-8e47-77cae6358bc1',
          );
      final controller = await open(
        tester,
        withCentre: true,
        centreJob: centred,
        snapshot: snapshotJson(
          agents: [
            window('w', 'bubble', 'ttys004'),
            window('e', 'elsewhere', 'ttys011'),
            inCentre,
          ],
        ),
      );
      controller.reportWindowTerminals({'t1': 'ttys004'});
      await tester.pumpAndSettle();

      final mouse = await mouseOver(tester, 'bubble');
      expect(takes(tester, 'row-remove-w'), isFalse);
      Future<void> moveTo(String name) async {
        await mouse.moveTo(tester.getCenter(_row(name)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
      }

      await moveTo('elsewhere');
      expect(takes(tester, 'row-remove-e'), isTrue);

      controller.showTerminal('t1');
      await tester.pumpAndSettle();
      await moveTo('bubble');
      expect(takes(tester, 'row-remove-w'), isTrue);
    });
  });

  group('a tab that shows background conversations', () {
    const id = 'viewer-claude-501-51840-1792034400000000';

    Future<TestGesture> mouseOver(WidgetTester tester, Finder what) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(what));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    /// In the folder it was started in, by the name it was started as, and
    /// bright: a window with a list in it, in the blue his own sections are
    /// named in, and the name in the colour of a live row's, by the owner's
    /// words of 2026-10-19, «сделай ряд ярким, а не фоновым» and «значок у
    /// claude agents сделай синим»; and nothing where the numbers stand while
    /// it is in its list.
    testWidgets('is a bright row of its folder', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'w',
              name: 'work',
              cwd: '~/development/my/saqlume',
              cwdBasename: 'saqlume',
            ),
            agentSessionJson(
              id: 'a',
              name: 'alpha',
              cwd: '~/development/my/saqlume',
              cwdBasename: 'saqlume',
            ),
          ],
          viewers: [viewerSessionJson()],
        ),
      );

      expect(_headings(tester), ['saqlume']);
      // Last in its section, after the rows by name, by the owner's word of
      // 2026-10-19: «ряд claude agents вынеси в конец раздела».
      expect(_names(tester, {'alpha', 'work', 'claude agents'}), [
        'alpha',
        'work',
        'claude agents',
      ]);
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      final mark = tester.widget<AgentMark>(
        find.byKey(const Key('viewer-$id')),
      );
      expect(mark.sign, AgentSign.viewer);
      expect(mark.color, headingByTheOwner(theme.brightness));
      expect(_nameColour(tester, 'claude agents'), _nameColour(tester, 'work'));
      expect(find.text('in a conversation'), findsNothing);
      expect(find.byKey(const Key('ghost-$id')), findsNothing);
    });

    /// The login it was started with, where a session row says its own: the
    /// owner's word of 2026-10-21, «да, напиши на ряду», asked whose
    /// `claude agents` it is.
    testWidgets('says the login it was started with', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(viewers: [viewerSessionJson(accountSlot: 'c2')]),
      );

      expect(
        find.descendant(
          of: find.byType(CompactBlock),
          matching: find.text('c2'),
        ),
        findsOneWidget,
      );
    });

    /// In a conversation nobody can name, it says so where the numbers stand.
    testWidgets('says it is in a conversation', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          viewers: [
            viewerSessionJson(name: 'claude attach', inConversation: true),
          ],
        ),
      );

      expect(_row('claude attach'), findsOneWidget);
      expect(_row('in a conversation'), findsOneWidget);
    });

    /// Stopped by Ctrl+Z, it says so where the numbers stand, whatever it was
    /// in: its tab shows a shell. A press still goes to that tab, where `fg`
    /// brings it back. The owner's word of 2026-10-16, «Ctrl+Z - отдельным
    /// видом».
    testWidgets('says it is stopped', (tester) async {
      final host = _RecordingHost()..terminalFound = true;
      await open(
        tester,
        snapshot: snapshotJson(
          viewers: [
            viewerSessionJson(stopped: true),
            viewerSessionJson(
              pid: 51841,
              name: 'claude attach',
              tty: 'ttys013',
              inConversation: true,
              stopped: true,
            ),
          ],
        ),
        host: host,
      );

      expect(_row('stopped'), findsNWidgets(2));
      expect(_row('in a conversation'), findsNothing);
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      expect(
        tester.widget<AgentMark>(find.byKey(Key('viewer-$id'))).sign,
        AgentSign.viewer,
        reason: 'the same sign: the word is what differs',
      );
      // Quiet, in the grey of the section it stands in: see [quietIn].
      expect(
        tester.widget<Text>(_row('stopped').first).style?.color,
        quietIn(
          theme,
          theme.textTheme.bodySmall,
          sectionHueColour(SectionHue.grey, theme.brightness),
        )?.color,
      );

      await tester.tap(_row('claude agents'));
      await tester.pumpAndSettle();
      expect(host.activations, ['ttys012']);
      expect(host.consoles, isEmpty);
    });

    /// Nothing to stop, to stop watching or to move: under the pointer it
    /// says what it said before.
    testWidgets('offers nothing on its row', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          viewers: [viewerSessionJson(inConversation: true)],
        ),
      );

      await mouseOver(tester, _row('claude agents'));
      // Its card is open, and has none of them either.
      expect(find.byType(AgentHoverCard), findsOneWidget);
      expect(find.byKey(const Key('row-stop-$id')), findsNothing);
      expect(find.byKey(const Key('row-tracking-$id')), findsNothing);
      expect(find.byKey(const ValueKey('row-move-$id')), findsNothing);
      expect(_row('in a conversation'), findsOneWidget);
    });

    /// Its tab is the one thing it has: a press goes there, never to the
    /// console.
    testWidgets('a press goes to its tab', (tester) async {
      final host = _RecordingHost()..terminalFound = true;
      await open(
        tester,
        snapshot: snapshotJson(viewers: [viewerSessionJson()]),
        host: host,
      );

      await tester.tap(_row('claude agents'));
      await tester.pumpAndSettle();

      expect(host.activations, ['ttys012']);
      expect(host.consoles, isEmpty);
    });

    /// Its card says what it is and, in a conversation, that it is in one;
    /// how long it has run, its pid and its tab on one line, and no load.
    testWidgets('its card says what it is', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          viewers: [viewerSessionJson(inConversation: true)],
        ),
      );
      await mouseOver(tester, _row('claude agents'));

      final lines = [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(AgentHoverCard),
            matching: find.byType(Text),
          ),
        ))
          text.data ?? text.textSpan?.toPlainText() ?? '',
      ];
      expect(
        lines,
        contains('Claude · list of conversations · in a conversation'),
      );
      expect(
        lines.where(
          (line) => line.startsWith('pid ') && line.endsWith(' · ttys012'),
        ),
        hasLength(1),
      );
      expect(lines.where((line) => line.contains('of a core')), isEmpty);
      expect(lines.where((line) => line.contains('Ctrl+Z')), isEmpty);
    });

    /// Stopped, its card says so in its line and says how it comes back. The
    /// owner asked on 2026-10-16 whether the card should name Ctrl+Z; the
    /// helper sees the state, not the signal, so the card says «as after».
    testWidgets('its card says how a stopped one comes back', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          viewers: [viewerSessionJson(inConversation: true, stopped: true)],
        ),
      );
      await mouseOver(tester, _row('claude agents'));

      final lines = [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(AgentHoverCard),
            matching: find.byType(Text),
          ),
        ))
          text.data ?? text.textSpan?.toPlainText() ?? '',
      ];
      expect(lines, contains('Claude · list of conversations · stopped'));
      expect(
        lines,
        contains(
          'Stopped, as after Ctrl+Z; fg in the same tab brings it back.',
        ),
      );
    });
  });

  /// What a session says about its work — Claude Code's line about the job
  /// and the session's own `set_summary` — does not stand on the row: under
  /// the row's name it was taken off the day it came, «убери detail из
  /// панели» (the owner, 2026-11-06). The card says the summary's task and
  /// step: «в карточке сессии показывай блоки Задача и Сейчас вместо detail»
  /// (the owner's TODO.md, 2026-11-15); the job's line only for a session
  /// that says nothing of its own.
  group('what a job says it does', () {
    const long =
        'Rebased the branch onto main, ran the whole check, merged it, '
        'restarted the helper and looked at the window';
    Map<String, Object?> snapshot({bool summary = true}) => snapshotJson(
      agents: [
        {
          ...agentSessionJson(
            id: 'j',
            vendor: 'claude',
            name: 'panel',
            jobId: 'bb0b8993',
            jobDetail: long,
          ),
          if (summary)
            'summary': {
              'overall': 'Чиню панель агентов',
              'now': 'пишу тест карточки',
              'at': '2026-11-06T13:40:00.000Z',
            },
        },
      ],
    );

    Future<void> card(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('panel')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byType(AgentHoverCard), findsOneWidget);
    }

    /// The words under [key], whole, in a frame as wide as the card.
    void framed(WidgetTester tester, String key, String words) {
      final said = find.byKey(ValueKey(key));
      expect(tester.widget<Text>(said).data, words);
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.descendant(of: said, matching: find.byType(RichText)),
            )
            .didExceedMaxLines,
        isFalse,
      );
      final frame = find.byKey(ValueKey('$key-frame'));
      expect(
        tester.getSize(frame).width,
        tester
            .getSize(
              find.ancestor(of: frame, matching: find.byType(Column)).first,
            )
            .width,
      );
    }

    testWidgets('the row does not say it', (tester) async {
      await open(tester, snapshot: snapshot());

      expect(_row('panel'), findsOneWidget);
      for (final words in ['Rebased the branch', 'Чиню панель', 'пишу тест']) {
        expect(
          find.descendant(
            of: find.byType(CompactBlock),
            matching: find.textContaining(words),
          ),
          findsNothing,
          reason: words,
        );
      }
    });

    testWidgets('the card says the task and the step, each in its frame, '
        'and not the detail', (tester) async {
      await open(tester, snapshot: snapshot());
      await card(tester);

      framed(tester, 'agent-card-overall', 'Чиню панель агентов');
      framed(tester, 'agent-card-now', 'пишу тест карточки');
      expect(find.text('Goal'), findsOneWidget);
      expect(find.text('Step'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('agent-card-overall'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('agent-card-now'))).dy,
        ),
        reason: 'the task over the step',
      );
      expect(find.textContaining('Rebased the branch'), findsNothing);
    });

    // Task 529: what it waits for, under its step, and its limit.
    for (final (name, waiting, label, text) in [
      (
        'its own, to a limit',
        {'for': 'own', 'until': '2026-08-24T09:30:00.000Z'},
        'Waits for',
        'Сборку. If it takes longer, I will call at 09:30.',
      ),
      (
        'its own, to a limit of the day after',
        {'for': 'own', 'until': '2026-08-25T09:30:00.000Z'},
        'Waits for',
        'Сборку. If it takes longer, I will call on Aug 25 09:30.',
      ),
      (
        'its own, past the limit',
        {'for': 'own', 'until': '2026-08-24T08:55:00.000Z', 'overdue': true},
        'Waits for',
        'Сборку. The limit passed at 08:55.',
      ),
      (
        'its own, past a limit of the day before',
        {'for': 'own', 'until': '2026-08-23T08:55:00.000Z', 'overdue': true},
        'Waits for',
        'Сборку. The limit passed on Aug 23 08:55.',
      ),
      ('the owner', {'for': 'owner'}, 'Waits for you', 'Сборку'),
    ]) {
      testWidgets('the card says it waits for $name', (tester) async {
        final json = snapshot();
        final row = (json['agents']! as List).single as Map<String, Object?>;
        row['waiting'] = {
          'what': 'Сборку',
          'since': '2026-08-24T08:50:00.000Z',
          ...waiting,
        };
        await open(tester, snapshot: json);
        await card(tester);

        framed(tester, 'agent-card-waits', text);
        expect(find.text(label), findsOneWidget);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('agent-card-now'))).dy,
          lessThan(
            tester
                .getTopLeft(find.byKey(const ValueKey('agent-card-waits')))
                .dy,
          ),
        );
      });
    }

    // Tasks 530 and 583: the row and the card say that the session has
    // finished, and where to end it or keep it.
    Map<String, Object?> finished({String outcome = 'done'}) => snapshotJson(
      agents: [
        {
          ...agentSessionJson(
            id: 'j',
            vendor: 'claude',
            state: 'waitingInput',
            name: 'panel',
            jobId: 'bb0b8993',
          ),
          'summary': {
            'overall': 'Чиню панель агентов',
            'at': '2026-11-06T13:40:00.000Z',
            'ready_to_end_at': '2026-11-06T13:40:00.000Z',
            'ending': {
              'project': '/p/saqlume',
              'kind': 'task',
              'number': 530,
              'title': 'Icons',
              'outcome': outcome,
              'at': '2026-11-06T13:39:00.000Z',
            },
          },
        },
      ],
    );

    testWidgets('one that finished says so on its row in place of its load, '
        'and on its card where to end it', (tester) async {
      final host = _RecordingHost()..finishedRows.add('j');
      await open(tester, snapshot: finished(), host: host);

      expect(find.byKey(const Key('row-finished-j')), findsOneWidget);
      expect(find.byKey(const Key('row-load-j')), findsNothing);

      await card(tester);
      expect(find.text('Finished #530'), findsOneWidget);
      framed(
        tester,
        'agent-card-finished',
        'End it or keep it in its Conversation.',
      );
    });

    // Task 643: how many of the owner's decisions a session waits for, on
    // its row, and which, on its card.
    const item = TrackerNumber(642);
    const question = SessionDecision(SessionDecisionKind.question, item);
    final sign = find.byKey(const Key('row-decisions-j'));

    Future<void> openWaiting(
      WidgetTester tester,
      List<SessionDecision> decisions, {
      Map<String, Object?>? of,
    }) => open(
      tester,
      snapshot: of ?? snapshot(),
      host: _RecordingHost()..decisions['j'] = decisions,
    );

    testWidgets('one that waits for decisions says how many before its load, '
        'its row as high as without', (tester) async {
      await openWaiting(tester, const []);
      expect(sign, findsNothing);
      final height = tester.getSize(_row('panel')).height;

      await tester.pumpWidget(const SizedBox.shrink());
      await openWaiting(tester, const [question]);
      expect(
        find.descendant(of: sign, matching: find.text('1')),
        findsOneWidget,
      );
      expect(tester.getSize(_row('panel')).height, height);
      expect(
        tester.getTopRight(sign).dx,
        lessThan(tester.getTopLeft(find.byKey(const Key('row-load-j'))).dx),
      );
      expect(
        tester.widget<TrackerPill>(sign).colour,
        markCalling(Theme.of(tester.element(sign)).brightness),
      );
      expect(
        find.bySemanticsLabel(RegExp('waits for 1 decision')),
        findsOneWidget,
      );
    });

    testWidgets('the number follows the tabs pinned beside the sessions, '
        'with no word of the helper', (tester) async {
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshot(),
        host: host,
        tracker: TrackerBook.new,
      );
      expect(sign, findsNothing);
      host.decisions['j'] = const [question];
      tester
          .widget<CompactPanel>(find.byType(CompactPanel))
          .sources!
          .window
          .holdTrackerTabs({
            'job:bb0b8993': [trackerTabPath('/p', item)],
          });
      await tester.pump();
      expect(sign, findsOneWidget);
    });

    testWidgets('a hundred and more are 99+', (tester) async {
      await openWaiting(tester, List.filled(100, question));
      expect(
        find.descendant(of: sign, matching: find.text('99+')),
        findsOneWidget,
      );
    });

    testWidgets('in a panel as narrow as it goes the number stays whole', (
      tester,
    ) async {
      await openWaiting(tester, List.filled(100, question));
      final wide = tester.getSize(sign);
      tester.view.physicalSize = const Size(210, 880);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(sign), wide);
    });

    testWidgets('it stands before «finished» too', (tester) async {
      await open(
        tester,
        snapshot: finished(),
        host: _RecordingHost()
          ..finishedRows.add('j')
          ..decisions['j'] = const [question],
      );
      expect(sign, findsOneWidget);
      expect(find.byKey(const Key('row-finished-j')), findsOneWidget);
    });

    testWidgets('on a row the owner stopped watching it does not call', (
      tester,
    ) async {
      await openWaiting(tester, const [
        question,
      ], of: snapshot()..['settings'] = settingsJson(mutedSessions: ['j']));
      expect(
        tester.widget<TrackerPill>(sign).colour,
        isNot(markCalling(Theme.of(tester.element(sign)).brightness)),
      );
    });

    testWidgets('the card says what they are, the same of one item once, '
        'past four by their number', (tester) async {
      await openWaiting(tester, const [
        SessionDecision(SessionDecisionKind.asked),
        question,
        question,
        SessionDecision(SessionDecisionKind.finding, item),
        SessionDecision(SessionDecisionKind.acceptance, TrackerNumber(640)),
        SessionDecision(SessionDecisionKind.edit, TrackerRoutineKey('nightly')),
        SessionDecision(SessionDecisionKind.finding, TrackerNumber(640)),
      ]);
      await card(tester);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('agent-card-decisions')))
            .data,
        "waits for a decision: the agent's question, questions #642 ×2, "
        'offer #642, acceptance #640 and 2 more',
      );
    });

    testWidgets('the card of one that waits for none says nothing of it', (
      tester,
    ) async {
      await openWaiting(tester, const []);
      await card(tester);
      expect(find.byKey(const ValueKey('agent-card-decisions')), findsNothing);
    });

    testWidgets('a lead the owner ended finished no item', (tester) async {
      final host = _RecordingHost()..finishedRows.add('j');
      await open(
        tester,
        snapshot: finished(outcome: 'asked'),
        host: host,
      );
      await card(tester);
      expect(find.text('Finished'), findsOneWidget);
    });

    testWidgets('one that ends but has not finished yet says nothing of it', (
      tester,
    ) async {
      await open(tester, snapshot: finished(), host: _RecordingHost());
      await card(tester);
      expect(find.byKey(const Key('row-finished-j')), findsNothing);
      expect(find.byKey(const Key('row-load-j')), findsOneWidget);
      expect(find.byKey(const ValueKey('agent-card-finished')), findsNothing);
    });

    testWidgets('a session that says nothing has the detail in its frame', (
      tester,
    ) async {
      await open(tester, snapshot: snapshot(summary: false));
      await card(tester);

      framed(tester, 'agent-card-job-detail', long);
      expect(find.byKey(const ValueKey('agent-card-overall')), findsNothing);
    });
  });

  group('a name Claude Code lost', () {
    Future<TestGesture> mouseOver(WidgetTester tester, Finder what) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(what));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    List<String> cardLines(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(AgentHoverCard),
          matching: find.byType(Text),
        ),
      ))
        text.data ?? text.textSpan?.toPlainText() ?? '',
    ];

    /// `f7276d63` on 2026-10-17: renamed `saqlume-2` in its window, sent to
    /// the background, and Claude Code called it by the job's digits. The row
    /// goes by the name the owner gave it, in yellow, and a row whose name
    /// Claude Code kept stays in the ordinary colour.
    testWidgets('the row goes by it, in yellow', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'f7276d63',
              jobId: 'f7276d63',
              forgottenName: 'saqlume-2',
            ),
            agentSessionJson(id: 'k', name: 'kept', jobId: '19826431'),
          ],
        ),
      );

      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      expect(_row('saqlume-2'), findsOneWidget);
      expect(_row('f7276d63'), findsNothing);
      expect(_nameColour(tester, 'saqlume-2'), flaggedColour(theme));
      expect(_nameColour(tester, 'kept'), isNot(flaggedColour(theme)));
    });

    /// Its card says what happened and the command that gives the name back.
    testWidgets('its card says how to give it back', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              vendor: 'claude',
              name: 'f7276d63',
              jobId: 'f7276d63',
              forgottenName: 'saqlume-2',
            ),
          ],
        ),
      );
      await mouseOver(tester, _row('saqlume-2'));

      expect(
        cardLines(tester),
        contains(
          startsWith(
            'Claude Code lost this name when the session went to the '
            'background, and calls it f7276d63. To give the name back, type '
            'in the session:',
          ),
        ),
      );
      expect(cardLines(tester), contains('/rename saqlume-2'));
    });

    /// By the owner's word of 2026-10-20: «мы можем сделать это ссылкой,
    /// чтобы сразу вставить в терминал? и дополнительно добавить кнопку
    /// копирования». The link goes where a press on the row goes, and the
    /// console types the command there with no Enter (his choice).
    Map<String, Object?> lost({bool? own, String? tty}) => agentSessionJson(
      id: 'f',
      name: 'f7276d63',
      vendor: 'claude',
      jobId: 'f7276d63',
      startedBy: 'owner',
      forgottenName: 'saqlume-2',
      own: own,
      tty: tty,
    );
    final command = find.descendant(
      of: find.byType(AgentHoverCard),
      matching: find.text('/rename saqlume-2'),
    );

    testWidgets('the command is a link that types it in the console', (
      tester,
    ) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [lost(own: true)]),
      );
      await mouseOver(tester, _row('saqlume-2'));

      await tester.tap(command);
      await tester.pumpAndSettle();
      expect(host.consoles, ['f7276d63']);
      expect(host.typed, ['/rename saqlume-2']);
    });

    testWidgets('on a foreign job the link asks first, as the row does', (
      tester,
    ) async {
      helper.reply('set_session_own', {});
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [lost(own: false)]),
      );
      await mouseOver(tester, _row('saqlume-2'));
      final words = AppLocalizations.of(tester.element(command))!;

      await tester.tap(command);
      await tester.pumpAndSettle();
      expect(find.text(words.showSessionTitle('saqlume-2')), findsOneWidget);
      expect(host.consoles, isEmpty);

      await tester.tap(find.text(words.showSessionShow));
      await tester.pumpAndSettle();
      expect(host.consoles, ['f7276d63']);
      expect(host.typed, ['/rename saqlume-2']);
    });

    testWidgets('in another terminal the command is no link', (tester) async {
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [lost(own: false, tty: 'ttys044')]),
      );
      await mouseOver(tester, _row('saqlume-2'));

      await tester.tap(command);
      await tester.pumpAndSettle();
      expect(host.consoles, isEmpty);
      expect(host.activations, isEmpty);
      expect(find.byKey(const Key('rename-copy')), findsOneWidget);
    });

    /// By the owner's word of 2026-10-20, «хорошо бы сделать внешний вид,
    /// как у ссылки»: the command's own style hid the link's.
    testWidgets('the link looks like one', (tester) async {
      await open(
        tester,
        withCentre: true,
        host: _RecordingHost(),
        snapshot: snapshotJson(agents: [lost(own: true)]),
      );
      await mouseOver(tester, _row('saqlume-2'));
      final drawn = tester
          .renderObject<RenderParagraph>(
            find.descendant(of: command, matching: find.byType(RichText)),
          )
          .text
          .style;
      expect(drawn?.decoration, TextDecoration.underline);
      expect(
        drawn?.color,
        Theme.of(tester.element(command)).colorScheme.primary,
      );
    });

    testWidgets('the command that is no link does not look like one', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        host: _RecordingHost(),
        snapshot: snapshotJson(agents: [lost(own: false, tty: 'ttys044')]),
      );
      await mouseOver(tester, _row('saqlume-2'));
      final drawn = tester
          .renderObject<RenderParagraph>(
            find.descendant(of: command, matching: find.byType(RichText)),
          )
          .text
          .style;
      expect(drawn?.decoration, isNot(TextDecoration.underline));
    });

    testWidgets('the copy button beside it copies the command', (tester) async {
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
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [lost(own: true)]),
      );
      await mouseOver(tester, _row('saqlume-2'));
      AgentSign sign() => tester
          .widget<AgentMark>(
            find.descendant(
              of: find.byKey(const Key('rename-copy')),
              matching: find.byType(AgentMark),
            ),
          )
          .sign;

      expect(sign(), AgentSign.copy);
      await tester.tap(find.byKey(const Key('rename-copy')));
      await tester.pump();
      expect(copied, ['/rename saqlume-2']);
      expect(host.consoles, isEmpty);
      expect(sign(), AgentSign.tick);
      await tester.pump(const Duration(milliseconds: 1600));
      expect(sign(), AgentSign.copy);
    });

    /// A conversation with no process the job's file names nothing goes by
    /// the name too, rather than by its folder.
    testWidgets('an unloaded row goes by it too', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          unloadedSessions: [
            unloadedSessionJson(
              jobId: 'f7276d63',
              name: null,
              cwd: '~/development/my/saqlume',
              forgottenName: 'saqlume-2',
            ),
          ],
        ),
      );

      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      expect(_nameColour(tester, 'saqlume-2'), flaggedColour(theme));
      await mouseOver(tester, _row('saqlume-2'));
      expect(
        cardLines(tester).where((line) => line.contains('/rename saqlume-2')),
        hasLength(1),
      );
    });

    /// Codex keeps every name it is given, and loses only the one «New
    /// Session» asked for and the window never typed: codex held a screen of
    /// its own past the minute the launch waits. The window tells it, and
    /// the card offers the `/rename` as Claude Code's does. The owner's word
    /// of 2026-10-25, «бери /rename для codex».
    Map<String, Object?> unnamed({String tty = 'ttys004'}) => agentSessionJson(
      id: 'c',
      cwdBasename: 'panel',
      tty: tty,
      own: true,
      forgottenName: 'panel-2',
    );
    final codexCommand = find.descendant(
      of: find.byType(AgentHoverCard),
      matching: find.text('/rename panel-2'),
    );

    testWidgets('a codex card says codex did not get the name', (tester) async {
      await open(tester, snapshot: snapshotJson(agents: [unnamed()]));
      await mouseOver(tester, _row('panel-2'));

      expect(
        cardLines(tester),
        contains(
          startsWith(
            'Codex did not get this name: saqlume could not type it in '
            'time. To give the name, type in the session:',
          ),
        ),
      );
      expect(cardLines(tester), contains('/rename panel-2'));
    });

    testWidgets('on codex in a terminal of the window the command is a link '
        'that types it there', (tester) async {
      final host = _RecordingHost()..terminalFound = true;
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [unnamed()]),
      );
      controller.reportWindowTerminals({'t00000001': 'ttys004'});
      await tester.pumpAndSettle();
      await mouseOver(tester, _row('panel-2'));

      await tester.tap(codexCommand);
      await tester.pumpAndSettle();
      expect(host.activations, ['ttys004']);
      expect(host.typed, ['/rename panel-2']);
      expect(host.consoles, isEmpty);
    });

    testWidgets('on codex in another terminal the command is no link', (
      tester,
    ) async {
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [unnamed(tty: 'ttys044')]),
      );
      controller.reportWindowTerminals({'t00000001': 'ttys004'});
      await tester.pumpAndSettle();
      await mouseOver(tester, _row('panel-2'));

      await tester.tap(codexCommand);
      await tester.pumpAndSettle();
      expect(host.activations, isEmpty);
      expect(find.byKey(const Key('rename-copy')), findsOneWidget);
    });
  });

  group('a row with no console', () {
    /// By the owner's word of 2026-10-19, «убери призрака и у фоновых тоже»:
    /// a conversation no terminal holds, running or unloaded, wears nothing
    /// by its name but its login; the robot ghost that stood there is gone.
    testWidgets('wears nothing by its name but its login', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'e',
              vendor: 'claude',
              name: 'enarche',
              accountSlot: 'c2',
            ),
          ],
          unloadedSessions: [unloadedSessionJson()],
        ),
      );

      // Whatever marks the row wears stand in the column before the name.
      for (final name in ['enarche', 'dartboard']) {
        final row = find
            .ancestor(of: _row(name), matching: find.byType(Row))
            .last;
        final marks = find.descendant(
          of: row,
          matching: find.byWidgetPredicate((widget) => widget is AgentMark),
        );
        expect(marks, findsWidgets, reason: name);
        for (final mark in marks.evaluate()) {
          expect(
            tester.getTopRight(find.byWidget(mark.widget)).dx,
            lessThanOrEqualTo(tester.getTopLeft(_row(name)).dx),
            reason: name,
          );
        }
      }
      expect(find.text('c2'), findsOneWidget);
    });
  });

  group('a foreign row', () {
    /// The hatching of a row's ground.
    Finder hatchOf(String name) => find.ancestor(
      of: _row(name),
      matching: find.byKey(const Key('foreign-ground')),
    );

    /// The hatch says «not Saqlume's session» and only that, by the owner's
    /// word of 2026-10-19: «пусть все чужие сессии, не только со своим
    /// терминалом, становятся заштрихованными». A foreign row is hatched
    /// with a terminal or without one; an own row is clean in any terminal.
    /// `docs/records/2026-10-19-own-sessions-design.md`.
    testWidgets('is hatched anywhere, and an own row nowhere', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              tty: 'ttys011',
              own: false,
            ),
            agentSessionJson(id: 'b', name: 'background', own: false),
            agentSessionJson(id: 'o', name: 'mine', tty: 'ttys011', own: true),
            // A helper too old to say decides nothing either way.
            agentSessionJson(id: 'u', name: 'unknown', tty: 'ttys011'),
          ],
          viewers: [viewerSessionJson()],
        ),
      );

      expect(hatchOf('theirs'), findsOneWidget);
      expect(hatchOf('background'), findsOneWidget);
      expect(hatchOf('mine'), findsNothing);
      expect(hatchOf('unknown'), findsNothing);
      expect(hatchOf('claude agents'), findsNothing);
    });

    /// A tab of `claude agents` is no session, and the helper says nothing
    /// of it; it is the app's when one of its consoles runs it and another
    /// program's otherwise, as every row was before 2026-10-19. The owner,
    /// 2026-10-20, after leaving an own conversation for the list in another
    /// terminal: «claude agents стала незаштрихованной». Nothing is said
    /// before the window has named its terminals.
    testWidgets('a tab of conversations is hatched in another terminal', (
      tester,
    ) async {
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          viewers: [
            viewerSessionJson(tty: 'ttys008'),
            viewerSessionJson(
              pid: 51841,
              name: 'claude attach',
              tty: 'ttys025',
            ),
          ],
        ),
      );
      expect(hatchOf('claude agents'), findsNothing);

      controller.reportConsoleTerminals(['ttys025']);
      await tester.pumpAndSettle();

      expect(hatchOf('claude agents'), findsOneWidget);
      expect(hatchOf('claude attach'), findsNothing);
    });

    /// By the owner's word of 2026-10-19 23:40: «сделай, чтобы все чужие
    /// уходили вниз, как сейчас уходит claude agents», and of 2026-10-20,
    /// «сортируй все заштрихованные вместе по алфавиту». Own families by
    /// name, a tab of conversations of the app's after them, and every hatched
    /// row under all of them by name — a tab in another terminal among the
    /// foreign sessions.
    testWidgets('hatched rows stand below own ones, by name together', (
      tester,
    ) async {
      // One folder for all, the tab's: a row in another would stand in a
      // section of its own.
      const home = '~/development/my/saqlume';
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'a', name: 'alpha', own: false, cwd: home),
            agentSessionJson(id: 'z', name: 'zulu', own: true, cwd: home),
            agentSessionJson(id: 'm', name: 'mike', own: false, cwd: home),
            agentSessionJson(id: 'b', name: 'bravo', own: true, cwd: home),
          ],
          viewers: [viewerSessionJson()],
        ),
      );

      expect(
        _names(tester, const {
          'alpha',
          'zulu',
          'mike',
          'bravo',
          'claude agents',
        }),
        ['bravo', 'zulu', 'claude agents', 'alpha', 'mike'],
      );

      controller.reportConsoleTerminals(['ttys025']);
      await tester.pumpAndSettle();

      expect(hatchOf('claude agents'), findsOneWidget);
      expect(
        _names(tester, const {
          'alpha',
          'zulu',
          'mike',
          'bravo',
          'claude agents',
        }),
        ['bravo', 'zulu', 'alpha', 'claude agents', 'mike'],
      );
    });

    /// Whose a family is is its root's to say, as who started it is: a child
    /// stands under its root, whichever the child itself is.
    testWidgets('a family follows its root', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'a', name: 'alpha', own: false),
            agentSessionJson(
              id: 'a1',
              name: 'alpha-child',
              parentSessionName: 'alpha',
              parentSessionId: 'a',
              own: true,
            ),
            agentSessionJson(id: 'z', name: 'zulu', own: true),
            agentSessionJson(
              id: 'z1',
              name: 'zulu-child',
              parentSessionName: 'zulu',
              parentSessionId: 'z',
              own: true,
            ),
          ],
        ),
      );

      expect(
        _names(tester, const {
          'alpha',
          '› alpha-child',
          'zulu',
          '› zulu-child',
        }),
        ['zulu', '› zulu-child', 'alpha', '› alpha-child'],
      );
    });
  });

  group('the button that makes a session Saqlume\'s', () {
    TestGesture? mouse;
    setUp(() => mouse = null);

    /// The pointer onto [name]'s row, one mouse for the whole case.
    Future<void> onRow(WidgetTester tester, String name) async {
      var pointer = mouse;
      if (pointer == null) {
        pointer = mouse = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: Offset.zero);
        addTearDown(pointer.removePointer);
      }
      await pointer.moveTo(tester.getCenter(_row(name)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    Map<String, Object?> asked() => helper.requests
        .lastWhere((request) => request.type == 'set_session_own')
        .payload;

    /// The button's own [IconButton] and the tooltip over it, on the row.
    IconButton button(WidgetTester tester, String key) =>
        tester.widget<IconButton>(
          find
              .descendant(
                of: find.byKey(Key(key)),
                matching: find.byType(IconButton),
              )
              .first,
        );
    String tip(WidgetTester tester, String key) => tester
        .widget<Tooltip>(
          find
              .descendant(
                of: find.byKey(Key(key)),
                matching: find.byType(Tooltip),
              )
              .first,
        )
        .message!;
    AppLocalizations wordsOf(WidgetTester tester, String name) =>
        AppLocalizations.of(tester.element(_row(name)))!;

    /// A foreign job of Claude Code that no terminal shows.
    Map<String, Object?> foreignJob({String? tty}) => agentSessionJson(
      id: 'f',
      name: 'theirs',
      vendor: 'claude',
      jobId: '975e0f1b',
      startedBy: 'owner',
      tty: tty,
      own: false,
    );

    /// By the owner's word of 2026-10-19: «давай сделаем кнопку, чтобы
    /// сделать её своей»; since 2026-10-20 the job opens in the console the
    /// press makes it Saqlume's in, «когда делаем своей автоматически даём ей
    /// терминал и открываем её».
    testWidgets('on a foreign job with no terminal makes it own and opens its '
        'console', (tester) async {
      helper.reply('set_session_own', {});
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [foreignJob()]),
      );
      await onRow(tester, 'theirs');

      expect(find.byKey(const Key('row-foreign-f')), findsNothing);
      expect(_signIn(tester, 'row-own-f'), AgentSign.plug);
      await tester.tap(find.byKey(const Key('row-own-f')));
      await tester.pumpAndSettle();

      expect(asked(), {'session_id': 'f', 'own': true});
      expect(host.consoles, ['975e0f1b']);
    });

    /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и
    /// только потом подтверждать (или отвергать)».
    testWidgets('the console opens and the row is own before the helper '
        'answers', (tester) async {
      helper.reply('set_session_own', {});
      helper.hold('set_session_own');
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [foreignJob()]),
      );
      await onRow(tester, 'theirs');
      await tester.tap(find.byKey(const Key('row-own-f')));
      await tester.pump();

      expect(asked(), {'session_id': 'f', 'own': true});
      expect(host.consoles, ['975e0f1b']);
      expect(controller.agentRows.single.own, isTrue);
      expect(find.byKey(const Key('row-own-f')), findsNothing);

      // A snapshot taken before the helper marked it keeps the mark on.
      helper.publish(snapshotJson(agents: [foreignJob()]));
      await tester.pump();
      expect(controller.agentRows.single.own, isTrue);

      helper.letGo('set_session_own');
      await tester.pumpAndSettle();
      expect(host.closedJobs, isEmpty);
    });

    testWidgets('a refused mark closes the console it opened and comes off '
        'the row', (tester) async {
      helper.refuse(
        'set_session_own',
        code: 'no_such_session',
        message: 'No session by that id.',
      );
      helper.hold('set_session_own');
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(agents: [foreignJob()]),
      );
      await onRow(tester, 'theirs');
      await tester.tap(find.byKey(const Key('row-own-f')));
      await tester.pump();
      expect(host.consoles, ['975e0f1b']);

      helper.letGo('set_session_own');
      await tester.pumpAndSettle();

      expect(host.closedJobs, ['975e0f1b']);
      expect(controller.agentRows.single.own, isFalse);
      expect(controller.operationError, isNotNull);
    });

    /// The owner's word of 2026-10-20: «кнопку делать не активной с тултипом,
    /// что нужно сделать, чтобы сделать своей».
    testWidgets('on a row of another agent is dead and says why', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              vendor: 'agy',
              own: false,
            ),
          ],
        ),
      );
      await onRow(tester, 'theirs');

      expect(button(tester, 'row-own-f').onPressed, isNull);
      expect(
        tip(tester, 'row-own-f'),
        wordsOf(tester, 'theirs').rowActionOwnNotClaude,
      );
    });

    /// `docs/records/2026-10-22-own-codex-session-design.md`: codex is
    /// Saqlume's in a terminal of the window, and nowhere else.
    testWidgets('on codex in another terminal is dead and says where it can '
        'be', (tester) async {
      final controller = await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              tty: 'ttys012',
              own: false,
            ),
          ],
        ),
      );
      controller.reportWindowTerminals({'t00000001': 'ttys004'});
      await tester.pumpAndSettle();
      await onRow(tester, 'theirs');

      expect(button(tester, 'row-own-f').onPressed, isNull);
      expect(
        tip(tester, 'row-own-f'),
        wordsOf(tester, 'theirs').rowActionOwnCodexElsewhere,
      );
    });

    testWidgets('on codex in a terminal of the window marks it and opens no '
        'console', (tester) async {
      helper.reply('set_session_own', {});
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              tty: 'ttys004',
              own: false,
            ),
          ],
        ),
      );
      controller.reportWindowTerminals({'t00000001': 'ttys004'});
      await tester.pumpAndSettle();
      await onRow(tester, 'theirs');
      await tester.tap(find.byKey(const Key('row-own-f')));
      await tester.pumpAndSettle();

      expect(asked(), {'session_id': 'f', 'own': true});
      expect(host.consoles, isEmpty);
    });

    /// The owner's word of 2026-10-22, 18:55: codex as Claude Code. A thread
    /// no window shows is made own as a job with no terminal is, and opens in
    /// the window: by `codex resume` in a terminal of it.
    testWidgets('on a codex thread no window shows marks it and resumes it '
        'in the window', (tester) async {
      helper.reply('set_session_own', {});
      final host = _RecordingHost();
      await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              cwd: '~/d/my',
              pid: null,
              threadId: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
              own: false,
            ),
          ],
        ),
      );
      await onRow(tester, 'theirs');
      await tester.tap(find.byKey(const Key('row-own-f')));
      await tester.pumpAndSettle();

      expect(asked(), {'session_id': 'f', 'own': true});
      expect(host.resumedThreads, [
        (folder: '~/d/my', thread: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10'),
      ]);
      expect(host.consoles, isEmpty);
    });

    /// As «Show» does: the press was the owner's word, and the codex resumed
    /// in the window is marked by the window once its row comes.
    testWidgets('on a codex thread resumes it before the helper answers, and '
        'a refusal leaves it going', (tester) async {
      helper
        ..refuse(
          'set_session_own',
          code: 'no_such_session',
          message: 'No session by that id.',
        )
        ..hold('set_session_own');
      final host = _RecordingHost();
      final controller = await open(
        tester,
        withCentre: true,
        host: host,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              cwd: '~/d/my',
              pid: null,
              threadId: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
              own: false,
            ),
          ],
        ),
      );
      await onRow(tester, 'theirs');
      await tester.tap(find.byKey(const Key('row-own-f')));
      await tester.pump();

      expect(host.resumedThreads, hasLength(1));
      expect(controller.agentRows.single.own, isTrue);

      helper.letGo('set_session_own');
      await tester.pumpAndSettle();
      expect(host.resumedThreads, hasLength(1));
      expect(controller.agentRows.single.own, isFalse);
    });

    /// The owner's word of 2026-10-20: «а если сессиия не фоновая? сначала её
    /// фоновой надо сделать».
    testWidgets('on Claude Code not in the background is dead and says to '
        'send it there', (tester) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'f',
              name: 'theirs',
              vendor: 'claude',
              tty: 'ttys011',
              own: false,
            ),
          ],
        ),
      );
      await onRow(tester, 'theirs');

      expect(button(tester, 'row-own-f').onPressed, isNull);
      expect(
        tip(tester, 'row-own-f'),
        wordsOf(tester, 'theirs').rowActionOwnNotInBackground,
      );
    });

    testWidgets('on a job another terminal watches is dead and says to close '
        'it there', (tester) async {
      final controller = await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(agents: [foreignJob(tty: 'ttys011')]),
      );
      controller.reportConsoleTerminals(['ttys020']);
      await tester.pumpAndSettle();
      await onRow(tester, 'theirs');

      expect(button(tester, 'row-own-f').onPressed, isNull);
      expect(
        tip(tester, 'row-own-f'),
        wordsOf(tester, 'theirs').rowActionOwnInAnotherTerminal,
      );
      await tester.tap(find.byKey(const Key('row-own-f')));
      await tester.pumpAndSettle();
      expect(
        helper.requests.where((request) => request.type == 'set_session_own'),
        isEmpty,
      );
    });

    /// The owner's word of 2026-10-24: «давай уберём кнопку "Сделать чужой".
    /// будет делать только своей. один раз и навсегда».
    testWidgets('an own session has no plug in its card: it is own for good', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'o',
              name: 'mine',
              vendor: 'claude',
              jobId: '975e0f1b',
              cwd: '~/d/my',
              own: true,
            ),
          ],
        ),
      );
      await onRow(tester, 'mine');

      expect(find.byKey(const Key('row-reveal-o')), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is AgentMark &&
              (widget.sign == AgentSign.plug ||
                  widget.sign == AgentSign.plugCrossed),
        ),
        findsNothing,
      );
    });

    /// A child is its own parent's while the parent is: there is nothing of
    /// its own to take back, and nothing to give while the parent is own.
    testWidgets('is not on a row own through its parent, nor on one the '
        'helper said nothing of', (tester) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'p', name: 'parent', own: true),
            agentSessionJson(
              id: 'c',
              name: 'child',
              parentSessionName: 'parent',
              parentSessionId: 'p',
              own: true,
            ),
            agentSessionJson(id: 'u', name: 'unknown'),
          ],
        ),
      );

      await onRow(tester, '› child');
      expect(find.byKey(const Key('row-own-c')), findsNothing);
      await onRow(tester, 'unknown');
      expect(find.byKey(const Key('row-own-u')), findsNothing);
    });
  });

  group('a session waiting for the owner', () {
    Map<String, Object?> waiting({
      String id = 'session-1',
      String name = 'zzz',
      String attention = 'unseen',
      String since = '2026-08-24T08:48:00.000Z',
      String? startedBy,
    }) => agentSessionJson(
      id: id,
      name: name,
      vendor: 'claude',
      state: 'waitingInput',
      stateSource: 'hook',
      waitingSince: since,
      attention: attention,
      startedBy: startedBy,
    );

    /// It rings where its name puts it, by the owner's word of 2026-10-19:
    /// «не выноси призывающие ... отдельно». It stood above every other of
    /// his own before.
    testWidgets('one he has not seen rings where its name puts it', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'a', name: 'aaa', state: 'working'),
            waiting(id: 'z', name: 'zzz'),
          ],
        ),
      );

      expect(_names(tester, {'aaa', 'zzz'}), ['aaa', 'zzz']);
      expect(find.byKey(const Key('unseen-z')), findsOneWidget);
      // Its rings in a colour of their own, white and orange half and half
      // on the dark ground: the owner's pick of 2026-10-14, «В3».
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      expect(
        tester.widget<AgentMark>(find.byKey(const Key('unseen-z'))).accent,
        markRings(theme.brightness),
      );
      // And the yellow lamp of the robot at work on its antenna, by his word
      // of 2026-10-18: «сделай жёлтый фонарик у призывающего».
      expect(
        tester.widget<AgentMark>(find.byKey(const Key('unseen-z'))).lamp,
        markLamp(theme.brightness),
      );
    });

    /// No queue and no bands: calls, pauses he has seen and the one still
    /// working stand in the alphabet, however long each has waited. The owner's
    /// word of 2026-10-19, «пусть все агенты сортируются по имени (не выноси
    /// призывающие ... отдельно)». The calls stood first in the order they
    /// arrived before, the seen pauses under them.
    testWidgets('calls and pauses stand by name, not by how long they waited', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'w', name: 'work', state: 'working'),
            waiting(
              id: 's',
              name: 'solo',
              attention: 'seen',
              since: '2026-08-24T08:37:00.000Z',
            ),
            waiting(id: 'n2', name: 'newer', since: '2026-08-24T08:50:00.000Z'),
            waiting(
              id: 'a',
              name: 'arch',
              attention: 'seen',
              since: '2026-08-24T08:43:00.000Z',
            ),
            waiting(id: 'n1', name: 'older', since: '2026-08-24T08:46:00.000Z'),
          ],
        ),
      );

      expect(_names(tester, {'work', 'solo', 'newer', 'arch', 'older'}), [
        'arch',
        'newer',
        'older',
        'solo',
        'work',
      ]);
    });

    /// Seeing a wait changes the mark and nothing else.
    testWidgets('once seen it keeps its place and takes its ordinary mark', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'a', name: 'aaa', state: 'working'),
            waiting(id: 'z', name: 'zzz', attention: 'seen'),
          ],
        ),
      );

      expect(_names(tester, {'aaa', 'zzz'}), ['aaa', 'zzz']);
      expect(find.byKey(const Key('unseen-z')), findsNothing);
      expect(find.byKey(const Key('waiting-z')), findsOneWidget);
      // A pause once seen, by the owner's word; only the unseen one says what
      // it waits for, in the colour that catches the eye.
      expect(
        tester.widget<AgentMark>(find.byKey(const Key('waiting-z'))).sign,
        AgentSign.waiting,
      );
      expect(
        tester.widget<AgentMark>(find.byKey(const Key('waiting-z'))).color,
        isNot(markCalling(Brightness.light)),
      );
    });

    /// How long an agent had been waiting stood at the right edge until
    /// 2026-11-09, when the owner took the time off every row: «убери в Агентах
    /// время в рядах сессий. пусть там будет только процент загрузки, если он
    /// есть. и кол-во процессов». The state stands under the pointer, in his
    /// words. The raw state code and its source, which used to stand there
    /// while the agents' vocabulary was being learnt, are gone: he saw the
    /// last of them read right and asked for them to come off.
    testWidgets(
      'says its load and not how long it has waited, and the state under '
      'the pointer',
      (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              waiting(),
              agentSessionJson(id: 'w', name: 'work', state: 'working'),
            ],
          ),
        );

        expect(find.textContaining('12 min'), findsNothing);
        expect(_load(tester, 'session-1'), formatCoreShare(1.05));
        expect(_load(tester, 'w'), formatCoreShare(1.05));
        expect(find.textContaining('waitingInput'), findsNothing);
        expect(find.textContaining('working'), findsNothing);

        // What the state is called in words lives in the card now, where the
        // rest of what is known about the session is.
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(_row('zzz')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        // The card says the vendor and the state on one line, so this is a
        // fragment of it rather than the whole of it.
        expect(find.textContaining('waiting for input'), findsOneWidget);
        expect(find.textContaining('waitingInput'), findsNothing);
        // The row a banner went out about wears the colour that catches the
        // eye.
        final unseenMark = tester.widget<AgentMark>(
          find.byKey(const Key('unseen-session-1')),
        );
        expect(unseenMark.color, markCalling(Brightness.light));
        expect(
          unseenMark.sign,
          AgentSign.ringing,
          reason: 'it asked a question',
        );
      },
    );

    /// While a session works, the edge says how hard, as a share of one core
    /// — the owner reads the panel to see who is busy. A sleeping session says
    /// nothing there.
    testWidgets('a working session says its load at the edge', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'w',
              name: 'work',
              state: 'working',
              cpuCores: 1.05,
            ),
            agentSessionJson(
              id: 'z',
              name: 'zzz',
              state: 'idleInferred',
              cpuCores: 0.5,
            ),
            agentSessionJson(
              id: 'n',
              name: 'nnn',
              state: 'working',
              cpuCores: null,
            ),
          ],
        ),
      );

      expect(_load(tester, 'w'), formatCoreShare(1.05));
      // The sleeping row says its nought too, by the owner's word.
      expect(_load(tester, 'z'), formatCoreShare(0.5));
      // How many processes it holds stood after the sign of the processes
      // block until 2026-12-13: «убрать из панели агентов кол-во процессов…
      // оставить только проценты» (task 281). The card under the pointer
      // still counts them.
      expect(
        find.descendant(
          of: find.byKey(const Key('row-load-w')),
          matching: find.byType(AgentMark),
        ),
        findsNothing,
      );
      expect(find.textContaining('processes'), findsNothing);
      // A session the helper counted processes of but did not measure has
      // nothing at its edge.
      expect(find.byKey(const Key('row-load-n')), findsNothing);
    });

    /// The owner asked for «the percent, then through a dot the time» — and
    /// not since the session started, but how long the current work has been
    /// going. The helper says since when for a turn it saw begin; a session it
    /// only reads as busy, or a helper too old to say, leaves the percent alone.
    testWidgets('a working session says its load and no time', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'w',
              name: 'work',
              state: 'working',
              stateSource: 'hook',
              cpuCores: 0.05,
              workingSince: '2026-08-24T07:40:00.000Z',
            ),
            agentSessionJson(
              id: 'b',
              name: 'busy',
              state: 'activeInferred',
              stateSource: 'process',
              cpuCores: 0.5,
            ),
          ],
        ),
      );

      // How long the turn has gone stood after the load until 2026-11-09:
      // «пусть там будет только процент загрузки, если он есть», and the
      // count of its processes until 2026-12-13 (task 281).
      expect(_load(tester, 'w'), '5%');
      expect(_load(tester, 'b'), '50%');
      expect(find.textContaining('1 h 20 min'), findsNothing);
    });

    /// The time on a row is always the time since it last changed, by the
    /// owner's word of 2026-10-24: «у неотслеживаемой - время, сколько она не
    /// отслеживается. т.е. время - это всегда время после смены состояния».
    /// A silenced row counts from the silence, in the place of its own clock;
    /// a sleeping one from when it fell asleep. A silence the helper kept no
    /// time for, and a session it found asleep already, say what they said.
    testWidgets('a row says no time, watched or not', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'w',
              name: 'silenced at work',
              state: 'working',
              stateSource: 'hook',
              cpuCores: 0.05,
              workingSince: '2026-08-24T07:40:00.000Z',
            ),
            agentSessionJson(
              id: 'q',
              name: 'silenced at a wait',
              state: 'waitingInput',
              stateSource: 'hook',
              waitingSince: '2026-08-24T08:00:00.000Z',
            ),
            agentSessionJson(
              id: 'o',
              name: 'silenced long ago',
              state: 'working',
              stateSource: 'hook',
              cpuCores: 0.2,
              workingSince: '2026-08-24T08:20:00.000Z',
            ),
            agentSessionJson(
              id: 's',
              name: 'asleep',
              state: 'idleInferred',
              stateSource: 'process',
              cpuCores: 0.03,
              stateSince: '2026-08-24T08:00:00.000Z',
            ),
            agentSessionJson(
              id: 'f',
              name: 'found asleep',
              state: 'idleInferred',
              stateSource: 'process',
              cpuCores: 0.01,
            ),
          ],
          settings: settingsJson(
            mutedSessions: ['w', 'q', 'o'],
            mutedSince: {
              'w': '2026-08-24T08:30:00.000Z',
              'q': '2026-08-24T08:50:00.000Z',
            },
          ),
        ),
      );

      // Until 2026-11-09 each of these said how long since it last changed;
      // then «в неотслеживаемых тоже (и процент, и процессы)», and since
      // 2026-12-13 the percent alone (task 281).
      expect(_load(tester, 'w'), '5%');
      expect(_load(tester, 'q'), '105%');
      expect(_load(tester, 'o'), '20%');
      expect(_load(tester, 's'), '3%');
      expect(_load(tester, 'f'), '1%');
      expect(find.textContaining(' min'), findsNothing);
    });

    /// The helper measures processes and names each row by the process's own
    /// basename, so two copies of one program are two rows called the same thing.
    /// A key made of that name put two siblings under one key, and the panel came
    /// up with «Duplicate keys found» across the block instead of the list.
    testWidgets('two processes of one program are two rows, not a crash', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(programName: 'node', cpuCores: 1.2),
            topConsumerJson(programName: 'node', cpuCores: 0.8),
          ],
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('node'), findsNWidgets(2));
      expect(find.text('120%'), findsOneWidget);
      expect(find.text('80%'), findsOneWidget);
    });

    /// The helper anchors a session on a process, and a short-lived subprocess of
    /// an agent can be taken for an agent of its own — it then binds to the hook
    /// events of the session whose child it is and arrives carrying that session's
    /// id. Two rows under one id put two siblings under one key, and the block came
    /// up with «Duplicate keys found» instead of the agents.
    testWidgets('two sessions under one id are two rows, not a crash', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-1',
              name: 'kj',
              cwdBasename: 'kokjai',
              pid: 29268,
            ),
            agentSessionJson(id: 'session-1', cwdBasename: 'app', pid: 97903),
          ],
        ),
      );

      expect(tester.takeException(), isNull);
      expect(_row('kj'), findsOneWidget);
      expect(_row('app'), findsOneWidget);
    });

    /// The hold that keeps the rows still under the pointer must not lose one of
    /// them either. It remembers the order by id, and an id that names two rows
    /// remembered only one: the other left the block on the next snapshot, while
    /// the owner was looking straight at it.
    testWidgets('and neither row is lost while the pointer holds the order', (
      tester,
    ) async {
      Map<String, Object?> both() => snapshotJson(
        agents: [
          agentSessionJson(id: 'session-1', name: 'kj', pid: 29268),
          agentSessionJson(id: 'session-1', name: 'app', pid: 97903),
        ],
      );
      await open(tester, snapshot: both());

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('kj')));
      await tester.pump();
      helper.publish(both());
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(_row('kj'), findsOneWidget);
      expect(_row('app'), findsOneWidget);
    });

    /// And when the process cannot tell them apart either. A helper keeps a row
    /// for a few scans after its process is gone, and a new process takes the
    /// freed pid meanwhile — so two rows can carry one id and one pid and differ
    /// only in the moment they started. The panel is not the place to decide which
    /// of them is real; it is the place that must not fall over either way.
    testWidgets('and when the process cannot tell them apart either', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-1',
              name: 'kj',
              pid: 29268,
              startedAt: '2026-08-24T07:00:00.000Z',
            ),
            agentSessionJson(
              id: 'session-1',
              name: 'app',
              pid: 29268,
              startedAt: '2026-08-24T07:00:00.000Z',
            ),
          ],
        ),
      );

      expect(tester.takeException(), isNull);
      expect(_row('kj'), findsOneWidget);
      expect(_row('app'), findsOneWidget);
    });

    /// One sign for both waits. A permission and a question used to carry
    /// different marks, but which of the two a session reports is whichever
    /// hook its harness happened to send — so the difference was not the
    /// agent's, and its absence was unreadable. What it waits for is said in
    /// words instead. Once seen it is a pause like any other.
    testWidgets('a permission request carries the same unseen mark', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'p',
              name: 'asks',
              state: 'waitingPermission',
              waitingSince: '2026-08-24T08:30:00.000Z',
              attention: 'unseen',
            ),
            agentSessionJson(
              id: 's',
              name: 'seen',
              state: 'waitingPermission',
              waitingSince: '2026-08-24T08:30:00.000Z',
              attention: 'seen',
            ),
          ],
        ),
      );

      expect(
        tester.widget<AgentMark>(find.byKey(const Key('unseen-p'))).sign,
        AgentSign.ringing,
      );
      expect(
        tester.widget<AgentMark>(find.byKey(const Key('waiting-s'))).sign,
        AgentSign.waiting,
      );
    });

    /// No heading of their own any more, by the owner's word of 2026-10-12,
    /// and no place of their own since his word of 2026-10-19 — «не выноси
    /// ... неотслеживаемые отдельно»: by name in their section, wearing the
    /// sign of the button he pressed.
    testWidgets('one he stopped watching stands by its name, with the bell he '
        'pressed', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            waiting(id: 'q', name: 'quiet'),
            agentSessionJson(id: 'w', name: 'alpha', state: 'working'),
            agentSessionJson(id: 'x', name: 'work', state: 'working'),
          ],
          settings: settingsJson(mutedSessions: ['q']),
        ),
      );

      expect(_names(tester, {'quiet', 'alpha', 'work'}), [
        'alpha',
        'quiet',
        'work',
      ]);
      expect(_headings(tester), isEmpty);
      expect(find.byKey(const Key('unseen-q')), findsNothing);
      expect(find.byKey(const Key('waiting-q')), findsNothing);
      expect(
        _nameColour(tester, 'quiet'),
        isNot(equals(_nameColour(tester, 'work'))),
      );
      // Quieter than its name, by the owner's word of 2026-09-09. A bright
      // mark on a grey row kept asking for the attention the row was meant to
      // stop asking for; drawn in the name's own colour it stopped reading as
      // a mark and became part of the name.
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      final mark = tester.widget<AgentMark>(find.byKey(const Key('muted-q')));
      expect(mark.sign, AgentSign.unwatched);
      expect(
        mark.color,
        quietedFurther(theme, theme.textTheme.bodySmall)?.color,
      );
      expect(mark.color, isNot(_nameColour(tester, 'quiet')));
      // Its line a step louder than the cup, by his word of 2026-10-14:
      // «сделай неотслеживаемой черту ярче».
      expect(mark.accent, quieted(theme, theme.textTheme.bodySmall)?.color);
    });

    /// The ones he stopped watching are still his; what a program started
    /// never was. So the first stand by name among his own work, and the
    /// second apart under a heading of their own.
    testWidgets(
      'his own with the ones he stopped watching, then a program\'s',
      (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            agents: [
              agentSessionJson(
                id: 'p',
                name: 'observer-sessions-62',
                startedBy: 'program',
              ),
              waiting(id: 'q', name: 'zulu'),
              agentSessionJson(id: 'w', name: 'work', state: 'working'),
            ],
            settings: settingsJson(mutedSessions: ['q']),
          ),
        );

        expect(_names(tester, {'observer-sessions-62', 'zulu', 'work'}), [
          'work',
          'zulu',
          'observer-sessions-62',
        ]);
        expect(_headings(tester), ['Service']);
      },
    );

    /// The owner's word of 2026-10-12: «где-то заголовке блока добавить
    /// кнопку», and «убираем только не отслеживаемые». And of 2026-10-14:
    /// «рядом показывай число спрятанных … 0 не показывай» — the number is of
    /// the ones out of sight, so while they are shown the control says only
    /// what its press will do.
    testWidgets('shown, the ones he stopped watching are not counted in the '
        'block heading', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'p',
              name: 'observer-sessions-62',
              startedBy: 'program',
            ),
            waiting(id: 'q', name: 'quiet'),
            waiting(id: 'q2', name: 'quieter'),
            agentSessionJson(id: 'w', name: 'work', state: 'working'),
          ],
          settings: settingsJson(mutedSessions: ['q', 'q2']),
        ),
      );

      expect(_headings(tester), ['Service']);
      expect(_mutedCount(tester), isNull);
      expect(
        _view(tester).tooltip,
        'Hide the ones not watched and the hidden sections',
        reason: 'shown, and the press hides them',
      );
      expect(find.text('work'), findsOneWidget);
      expect(find.text('quiet'), findsOneWidget);
      expect(find.text('observer-sessions-62'), findsOneWidget);
    });

    testWidgets('hidden, they leave the list and keep their count', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'p',
              name: 'observer-sessions-62',
              startedBy: 'program',
            ),
            waiting(id: 'q', name: 'quiet'),
            agentSessionJson(id: 'w', name: 'work', state: 'working'),
          ],
          settings: settingsJson(
            mutedSessions: ['q'],
            compactFolded: ['agents_not_watched'],
          ),
        ),
      );

      expect(find.text('quiet'), findsNothing);
      expect(_headings(tester), ['Service']);
      expect(_mutedCount(tester), '1');
      expect(_signIn(tester, 'agents-away-not-watched'), AgentSign.unwatched);
      expect(
        _view(tester).tooltip,
        'Show all',
        reason: 'hidden, and the next press brings them back',
      );
      // What he did not hide is still on the screen.
      expect(find.text('observer-sessions-62'), findsOneWidget);
      expect(find.text('work'), findsOneWidget);
    });

    /// The row of a program's session has the same button, and his word of
    /// 2026-10-12 22:31 — «в Служебных не прячет неотслеживаемые» — is that
    /// the press there meant what it means everywhere else. So it stands by
    /// its name in its own section, like his, and the control counts it.
    testWidgets('one a program started he stopped watching stands by its name '
        'in the service section', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'pa',
              name: 'observer-a',
              startedBy: 'program',
            ),
            agentSessionJson(
              id: 'pb',
              name: 'observer-b',
              startedBy: 'program',
            ),
            waiting(id: 'q', name: 'quiet'),
            agentSessionJson(id: 'w', name: 'work', state: 'working'),
          ],
          settings: settingsJson(mutedSessions: ['q', 'pa']),
        ),
      );

      expect(_names(tester, {'observer-a', 'observer-b', 'quiet', 'work'}), [
        'quiet',
        'work',
        'observer-a',
        'observer-b',
      ]);
      expect(_headings(tester), ['Service']);
      expect(find.byKey(const Key('muted-pa')), findsOneWidget);
    });

    /// They left it whole until his word of 2026-10-13 — «если есть
    /// неотслеживаемые раздел показывать, даже если нет активных» — and a
    /// section of nothing else left with them.
    testWidgets('hidden, they are counted apart in the service section too', (
      tester,
    ) async {
      Map<String, Object?> sessions({
        required List<String> muted,
      }) => snapshotJson(
        agents: [
          agentSessionJson(id: 'pa', name: 'observer-a', startedBy: 'program'),
          agentSessionJson(id: 'pb', name: 'observer-b', startedBy: 'program'),
          agentSessionJson(id: 'w', name: 'work', state: 'working'),
        ],
        settings: settingsJson(
          mutedSessions: muted,
          compactFolded: ['agents_not_watched'],
        ),
      );

      await open(tester, snapshot: sessions(muted: ['pa']));

      expect(find.text('observer-a'), findsNothing);
      expect(find.text('observer-b'), findsOneWidget);
      expect(_headings(tester), ['Service +1']);
      expect(_mutedCount(tester), '1');

      // With nothing left in sight the section stays, as a folder's does.
      helper.publish(sessions(muted: ['pa', 'pb']));
      await tester.pump();
      await tester.pump();

      expect(find.text('observer-b'), findsNothing);
      expect(_headings(tester), ['Service +2']);
      expect(_mutedCount(tester), '2');
      expect(find.text('work'), findsOneWidget);
    });

    /// Sent and forgotten, like the pin: the helper answers with a snapshot and
    /// the rows move when it arrives. A panel that folded on hope would show a
    /// refused fold as made until the next cycle undid it.
    testWidgets('a press on the control asks the helper to hide them', (
      tester,
    ) async {
      helper.reply('set_panel_fold', {});
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            waiting(id: 'q', name: 'quiet'),
            agentSessionJson(id: 'w', name: 'work', state: 'working'),
          ],
          settings: settingsJson(mutedSessions: ['q']),
        ),
      );

      await tester.tap(find.byKey(const Key('agents-view')));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'set_panel_fold',
      );
      expect(request.payload, {'name': 'agents_not_watched', 'folded': true});
      expect(find.text('quiet'), findsNothing, reason: 'hidden at once');
    });

    testWidgets('and a press on a folded heading opens it again', (
      tester,
    ) async {
      helper.reply('set_panel_fold', {});
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'p',
              name: 'observer-sessions-62',
              startedBy: 'program',
            ),
          ],
          settings: settingsJson(compactFolded: ['agents_by_program']),
        ),
      );

      await tester.tap(_heading('Service'));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'set_panel_fold',
      );
      expect(request.payload, {'name': 'agents_by_program', 'folded': false});
    });

    /// A fold made in a later panel is not this one's to draw or to forget: it
    /// travels back to the helper untouched, like every other name in these
    /// settings.
    testWidgets('a fold this build cannot place folds nothing', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            waiting(id: 'q', name: 'quiet'),
            agentSessionJson(id: 'w', name: 'work', state: 'working'),
          ],
          settings: settingsJson(
            mutedSessions: ['q'],
            compactFolded: ['a_fold_from_a_later_build'],
          ),
        ),
      );

      expect(find.text('quiet'), findsOneWidget);
      expect(find.text('work'), findsOneWidget);
    });

    /// A session a program started is waiting for that program. Its file says
    /// `idle` the moment a turn ends, and `idle` is the word the panel reads as
    /// «the next move is his» — true of a session in a terminal, and never true
    /// of one nobody is sitting at. The owner met it on the observer sessions
    /// of claude-mem, which stop and start again every few seconds: the rows
    /// hung there in the colour of a call for nothing he could answer.
    ///
    /// The order and the banner already knew whose session it was — the band is
    /// the last one and no banner goes out — and the mark did not.
    testWidgets('one a program started waits without calling him', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            waiting(id: 'p', name: 'observer-sessions', startedBy: 'program'),
            agentSessionJson(id: 'w', name: 'work', state: 'working'),
          ],
        ),
      );

      expect(find.byKey(const Key('unseen-p')), findsNothing);
      final mark = tester.widget<AgentMark>(find.byKey(const Key('waiting-p')));
      expect(mark.sign, AgentSign.waiting);
      expect(mark.color, markWaitingSeen(Brightness.light));
      // And stays where such a row belongs: under the line, at the bottom.
      expect(_names(tester, {'observer-sessions', 'work'}), [
        'work',
        'observer-sessions',
      ]);
    });

    /// The card says what the row cannot; the actions are on the row itself, so
    /// nothing has to outlive the pointer. It carried them once, and the way
    /// down to them crossed other rows — which changed the card, so the buttons
    /// a press finally reached belonged to another session.
    testWidgets('the card goes as soon as the pointer leaves the row', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(agents: [waiting()]),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('zzz')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.textContaining('waiting for input'), findsOneWidget);

      // Up, away from the card: a way down towards it waits a moment first.
      // The Processes heading served here until the Sleep line went from
      // under the agents and brought it onto that way.
      await mouse.moveTo(tester.getTopLeft(_row('zzz')).translate(0, -20));
      await tester.pumpAndSettle();

      expect(find.textContaining('waiting for input'), findsNothing);
    });

    /// A path is answered from both ends — whose program it is, and which of its
    /// programs — so what a card too narrow for it drops is the middle. The tail
    /// is what `TextOverflow.ellipsis` would have taken, and the tail is the
    /// half that says which `node` this is.
    testWidgets('a path too long for the card is cut in its middle', (
      tester,
    ) async {
      const path =
          '~/Applications/Google Chrome.app/Contents/Frameworks/'
          'Google Chrome Framework.framework/Versions/143.0.7300.0/Helpers/'
          'Google Chrome Helper (Renderer).app/Contents/MacOS/'
          'Google Chrome Helper (Renderer)';
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              // Not the last component of the path, so that the card saying
              // that component is the path speaking and not the name.
              programName: 'chrome-helper',
              cpuCores: 0.4,
              pid: 4242,
              startedAt: '2026-08-24T06:00:00.000Z',
              programPath: path,
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('chrome-helper')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final shown = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(ConsumerHoverCard),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data ?? '')
          .toList();

      expect(
        shown.any((text) => text.endsWith('Google Chrome Helper (Renderer)')),
        isTrue,
        reason: 'the end of a path is the half that says which one it is',
      );
      expect(
        shown.every((text) => !text.contains('Versions')),
        isTrue,
        reason: 'and the middle is what a path gives up',
      );
      // How many lines a path gets, and therefore how much of its middle
      // survives, is the owner's number and it changes; which end goes does
      // not. The cutting itself is measured in `hover_card_test.dart`.
    });

    /// A helper too old to say which process a row is leaves the block nothing
    /// to hold the list by but the position, and the card reads the same
    /// position — so the two still say one thing. This was the whole rule
    /// before the wire carried an identity, and it stays as the floor under it.
    testWidgets('a card from an older helper follows the place it opened on', (
      tester,
    ) async {
      Map<String, Object?> listed(String first) => snapshotJson(
        topConsumers: [
          topConsumerJson(programName: first, cpuCores: 0.9),
          topConsumerJson(programName: 'runningboardd', cpuCores: 0.1),
        ],
      );
      await open(tester, snapshot: listed('WindowServer'));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('WindowServer')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.text('WindowServer'),
        ),
        findsOneWidget,
      );

      helper.publish(listed('kokjai'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.text('kokjai'),
        ),
        findsOneWidget,
        reason: 'the card must describe the row that is there now',
      );
    });

    /// The list re-sorts every five seconds, and it used to do it under the
    /// owner's hand: the row he was reading slid away and the card started
    /// answering about somebody else. Now nothing moves while the pointer is
    /// here — and the numbers keep moving, because a still number under a live
    /// heading is the other way to lie.
    testWidgets('the list holds still under the pointer, numbers apart', (
      tester,
    ) async {
      Map<String, Object?> listed({required double node}) => snapshotJson(
        topConsumers: [
          topConsumerJson(
            programName: 'node',
            cpuCores: node,
            pid: 4242,
            startedAt: '2026-08-24T06:00:00.000Z',
          ),
          topConsumerJson(
            programName: 'WindowServer',
            cpuCores: 0.5,
            origin: 'system',
            pid: 400,
            startedAt: '2026-08-20T03:29:05.000Z',
          ),
        ],
      );
      await open(tester, snapshot: listed(node: 0.9));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final before = tester.getRect(_row('node')).topLeft;
      // The pointer rests on the other row: under the pointer a number gives way
      // to the pin, and this case is about the numbers that stay on show.
      await mouse.moveTo(tester.getCenter(_row('WindowServer')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // The load swaps the order of the two rows; the pointer has not moved.
      helper.publish(listed(node: 0.1));
      await tester.pumpAndSettle();

      expect(
        tester.getRect(_row('node')).topLeft,
        before,
        reason: 'the row under the pointer must not move or change places',
      );
      expect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.text('WindowServer'),
        ),
        findsOneWidget,
        reason: 'the card stays with the process the pointer is on',
      );
      expect(
        find.descendant(
          of: find.byType(CompactBlock),
          matching: find.text('10%'),
        ),
        findsOneWidget,
        reason: 'the number is the newest one, held row or not',
      );
    });

    /// A process may end at any second, and the one under the pointer is the
    /// one the owner is deciding about. Its row keeps its place and says what
    /// happened; it does not vanish and let the next row take the pointer.
    testWidgets('a process that ends under the pointer keeps its row', (
      tester,
    ) async {
      final node = topConsumerJson(
        programName: 'node',
        cpuCores: 0.9,
        pid: 4242,
        startedAt: '2026-08-24T06:00:00.000Z',
      );
      final windowServer = topConsumerJson(
        programName: 'WindowServer',
        cpuCores: 0.5,
        origin: 'system',
        pid: 400,
        startedAt: '2026-08-20T03:29:05.000Z',
      );
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(topConsumers: [node, windowServer]),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('node')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // The other row ends first: the one under the pointer shows the pin
      // instead of a number, and the dash is a claim about a number.
      helper.publish(snapshotJson(topConsumers: [node]));
      await tester.pumpAndSettle();

      expect(
        _row('WindowServer'),
        findsOneWidget,
        reason: 'the row keeps its place',
      );
      expect(
        find.descendant(
          of: find.byType(CompactBlock),
          matching: find.text('—'),
        ),
        findsOneWidget,
        reason: 'and stops claiming a load it no longer has',
      );

      // And now the one being read ends. Its card says so rather than showing
      // the last numbers it happened to see.
      helper.publish(snapshotJson(topConsumers: const []));
      await tester.pumpAndSettle();

      expect(_row('node'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.textContaining('has ended'),
        ),
        findsOneWidget,
      );
    });

    /// The list says it is holding still, because a list that quietly stops
    /// following the machine is worse than one that moves. The saying costs no
    /// movement: the room for the line is taken whether or not it is drawn.
    testWidgets('the frame appears while the list is held, moving nothing', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'node',
              cpuCores: 0.9,
              pid: 4242,
              startedAt: '2026-08-24T06:00:00.000Z',
            ),
          ],
        ),
      );

      Color frame() {
        final line = find.descendant(
          of: find
              .ancestor(of: _row('node'), matching: find.byType(CompactBlock))
              .first,
          matching: find.byKey(const ValueKey('block-frame')),
        );
        if (line.evaluate().isEmpty) return Colors.transparent;
        final box = tester.widget<DecoratedBox>(
          find.descendant(of: line, matching: find.byType(DecoratedBox)).first,
        );
        return (box.decoration as BoxDecoration).border!.top.color;
      }

      // The top-left corner, not the whole rectangle: the width of a label
      // changes when the pointer arrives, because the number beside it gives way
      // to the pin. What must not change is where the row stands.
      final loose = tester.getRect(_row('node')).topLeft;
      final block = find.ancestor(
        of: _row('node'),
        matching: find.byType(CompactBlock),
      );
      final standing = tester.getRect(block);
      expect(frame(), Colors.transparent);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('node')));
      await tester.pumpAndSettle();

      expect(frame(), CompactBlock.lineColour);
      // The frost hangs from the line, in the line's colour made whole: one
      // mark rather than two.
      final icicles = tester.widget<Icicles>(
        find.descendant(of: block, matching: find.byType(Icicles)),
      );
      expect(icicles.colour, CompactBlock.frameColour);
      expect(
        tester.getRect(_row('node')).topLeft,
        loose,
        reason: 'the line is drawn into room that was already taken',
      );
      expect(
        tester.getRect(block),
        standing,
        reason:
            'the icicles at the bottom hang over the next block and push '
            'nothing down',
      );
    });

    /// A word this build has no case for used to read as the owner's own, so a
    /// system process would be shown as his to deal with. Not knowing whose a
    /// process is is not a reason to hand him power over it.
    testWidgets(
      'a process of an origin this build cannot name is not called his',
      (tester) async {
        await open(
          tester,
          snapshot: snapshotJson(
            topConsumers: [
              topConsumerJson(
                programName: 'launchd',
                cpuCores: 0.2,
                origin: 'container',
              ),
            ],
          ),
        );

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(_row('launchd')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(find.byType(ConsumerHoverCard), findsOneWidget);
        expect(find.text('yours'), findsNothing);
        expect(find.text('system'), findsOneWidget);
      },
    );

    /// A name is not an answer: two `node` are the same word and different
    /// programs. The card says which one — the path, who started it, what it
    /// holds and how long it has held it.
    testWidgets('a process card says which process it is', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'node',
              cpuCores: 0.9,
              pid: 4242,
              startedAt: '2026-08-24T06:00:00.000Z',
              residentBytes: 912 * 1024 * 1024,
              // Short enough to be shown whole however few lines a path is
              // given: what this case is about is that the card says it at all.
              programPath: '~/bin/node',
              parentName: 'cmux',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('node')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final card = find.byType(ConsumerHoverCard);
      expect(card, findsOneWidget);
      Finder inCard(Pattern text) =>
          find.descendant(of: card, matching: find.textContaining(text));
      expect(inCard('~/bin/node'), findsOneWidget);
      expect(inCard('started from cmux'), findsOneWidget);
      // Both axes of the load, and three hours of it: the snapshot is fixed at
      // nine, and this process started at six.
      expect(inCard('of a core'), findsOneWidget);
      expect(inCard('912 MB'), findsOneWidget);
      expect(inCard('3 h'), findsOneWidget);
      expect(inCard('pid 4242'), findsOneWidget);
    });

    /// A helper older than the panel says none of that, and the card says only
    /// what it was told. The two ship in one bundle and are registered apart,
    /// so this is the state of the owner's machine between a build and a
    /// re-registration, not a hypothetical.
    testWidgets('a card from an older helper says what it can', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [topConsumerJson(programName: 'node', cpuCores: 0.9)],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('node')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final card = find.byType(ConsumerHoverCard);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.textContaining('of a core')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('pid')),
        findsNothing,
        reason: 'nothing invented in place of what the wire did not carry',
      );
    });

    /// The pin is in the row's card, beside the pointer that is already there,
    /// and the helper is the one that acts on it: this side sends the name and
    /// waits for the snapshot that answers.
    testWidgets('a process row offers to pin the program', (tester) async {
      helper.reply('set_process_pin', {});
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'cmux',
              cpuCores: 0.4,
              pid: 300,
              startedAt: '2026-08-24T06:00:00.000Z',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('cmux')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('row-pin-cmux')));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'set_process_pin',
      );
      expect(request.payload, {'program_name': 'cmux', 'pinned': true});
    });

    /// The list holds still under the pointer, and a pin is the owner's own
    /// press: he asked for the program to go up among the pinned, so he is
    /// ready for it to leave from under the pointer — his word, 2026-09-27.
    /// The helper answers twice: the pin at once, on the rows already measured,
    /// and the order it asks for with the next measurement. The row moves on
    /// the second, and only that row: the others keep the places the hold put
    /// them in, though the load has since swapped them.
    group('a pin pressed under the pointer', () {
      /// [pinned] decides the pin the program wears and the order the helper
      /// composed around it: the helper answers a press with the two together.
      Map<String, Object?> listed({
        required bool pinned,
        required bool sorted,
      }) {
        final aaa = topConsumerJson(
          programName: 'aaa',
          cpuCores: sorted ? 0.2 : 0.9,
          pid: 1,
          startedAt: '2026-08-24T06:00:00.000Z',
        );
        final bbb = topConsumerJson(
          programName: 'bbb',
          cpuCores: sorted ? 0.8 : 0.5,
          pid: 2,
          startedAt: '2026-08-24T06:00:00.000Z',
        );
        final ccc = topConsumerJson(
          programName: 'ccc',
          cpuCores: 0.3,
          pid: 3,
          startedAt: '2026-08-24T06:00:00.000Z',
          pinned: pinned,
        );
        return snapshotJson(
          topConsumers: switch ((pinned, sorted)) {
            (true, true) => [ccc, bbb, aaa],
            (false, true) => [bbb, ccc, aaa],
            _ => [aaa, bbb, ccc],
          },
        );
      }

      Future<void> press(WidgetTester tester, String program) async {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(_row(program)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('row-pin-$program')));
        await tester.pump();
      }

      // The answer is the measurement the list was drawn from, composed again
      // with the new pin — the same instant. The row moves on it rather than on
      // the next measurement, which kept the owner waiting up to five seconds
      // (2026-09-27).
      testWidgets('a program he pins goes up to the pinned', (tester) async {
        helper.reply('set_process_pin', {});
        final names = {'aaa', 'bbb', 'ccc'};
        await open(
          tester,
          withCentre: true,
          snapshot: listed(pinned: false, sorted: false),
        );
        expect(_names(tester, names), ['aaa', 'bbb', 'ccc']);
        await press(tester, 'ccc');

        helper.publish(listed(pinned: true, sorted: true));
        await tester.pump();
        await tester.pump();
        expect(_names(tester, names), ['ccc', 'aaa', 'bbb']);
        expect(_heldProcesses, findsOneWidget);
      });

      /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и
      /// только потом подтверждать (или отвергать)».
      testWidgets('it goes up before the helper answers', (tester) async {
        helper.reply('set_process_pin', {});
        helper.hold('set_process_pin');
        final names = {'aaa', 'bbb', 'ccc'};
        await open(
          tester,
          withCentre: true,
          snapshot: listed(pinned: false, sorted: false),
        );
        await press(tester, 'ccc');
        await tester.pump();

        expect(_names(tester, names), ['ccc', 'aaa', 'bbb']);
        expect(_signIn(tester, 'row-pin-ccc'), AgentSign.pinned);
        expect(_heldProcesses, findsOneWidget);
        helper.letGo('set_process_pin');
        await tester.pump();
      });

      testWidgets('a pin refused comes off the row', (tester) async {
        helper.refuse(
          'set_process_pin',
          code: 'invalid_request',
          message: 'No program by that name.',
        );
        helper.hold('set_process_pin');
        final names = {'aaa', 'bbb', 'ccc'};
        await open(
          tester,
          withCentre: true,
          snapshot: listed(pinned: false, sorted: false),
        );
        await press(tester, 'ccc');
        await tester.pump();
        expect(_signIn(tester, 'row-pin-ccc'), AgentSign.pinned);
        expect(_names(tester, names), ['ccc', 'aaa', 'bbb']);

        helper.letGo('set_process_pin');
        await tester.pump();
        await tester.pump();
        expect(_signIn(tester, 'row-pin-ccc'), AgentSign.pin);
        // And its rows go back where they stood, under the pointer still.
        expect(_names(tester, names), ['aaa', 'bbb', 'ccc']);
        expect(_heldProcesses, findsOneWidget);
      });

      testWidgets('and one he lets go goes back among the rest', (
        tester,
      ) async {
        helper.reply('set_process_pin', {});
        final names = {'aaa', 'bbb', 'ccc'};
        await open(
          tester,
          withCentre: true,
          snapshot: listed(pinned: true, sorted: true),
        );
        expect(_names(tester, names), ['ccc', 'bbb', 'aaa']);
        await press(tester, 'ccc');

        helper.publish(listed(pinned: false, sorted: true));
        await tester.pump();
        await tester.pump();
        expect(_names(tester, names), ['bbb', 'ccc', 'aaa']);
      });
    });

    /// The pinned rows stand above the ones that earned their place, with a line
    /// between the two kinds. The helper decides which rows are which; the panel
    /// draws the line where the kind changes.
    testWidgets('pinned rows stand above the line', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'cmux',
              cpuCores: 0.05,
              pid: 300,
              startedAt: '2026-08-24T06:00:00.000Z',
              pinned: true,
            ),
            topConsumerJson(
              programName: 'WindowServer',
              cpuCores: 0.5,
              origin: 'system',
              pid: 400,
              startedAt: '2026-08-20T03:29:05.000Z',
            ),
          ],
        ),
      );

      expect(
        tester.getRect(_row('cmux')).top,
        lessThan(tester.getRect(_row('WindowServer')).top),
        reason: 'a pin outranks a load',
      );
      final divider = find.descendant(
        of: find.byType(ConsumersBlock),
        matching: find.byType(Divider),
      );
      expect(divider, findsOneWidget);
      expect(
        tester.getRect(divider).top,
        greaterThan(tester.getRect(_row('cmux')).top),
      );
      expect(
        tester.getRect(divider).bottom,
        lessThan(tester.getRect(_row('WindowServer')).top),
      );
    });

    /// A process its session's tree let go of — launchd has it, nobody waits
    /// for it — stands last, under a line named «Orphans», and its row says
    /// nothing of it. The owner's choice of 2026-11-05, «группой внизу», and
    /// word of 2026-11-09, «перенести название на разделитель у
    /// процесс-сирот, а слово "сирота" из процесса убрать».
    testWidgets('an orphan stands under a line named for the orphans', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 0.9,
              pid: 500,
              startedAt: '2026-08-24T06:00:00.000Z',
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
            topConsumerJson(
              programName: 'flutter_tester',
              cpuCores: 0,
              pid: 600,
              startedAt: '2026-08-24T05:00:00.000Z',
              parentName: 'launchd',
              sessionId: 'session-b',
              sessionName: 'saqlume',
              orphaned: true,
            ),
          ],
        ),
      );

      final orphan = _row('saqlume: flutter_tester');
      expect(orphan, findsOneWidget);
      expect(find.textContaining('orphan'), findsNothing);
      expect(_row('skills: grep'), findsOneWidget);
      final divider = find.descendant(
        of: find.byType(ConsumersBlock),
        matching: find.byKey(const ValueKey('group-line-Orphans')),
      );
      expect(divider, findsOneWidget);
      expect(
        find.descendant(of: divider, matching: find.text('Orphans')),
        findsOneWidget,
      );
      expect(
        tester.getRect(divider).top,
        greaterThan(tester.getRect(_row('skills: grep')).top),
      );
      expect(
        tester.getRect(divider).bottom,
        lessThan(tester.getRect(orphan).top),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(orphan));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.text(
            'its parent has ended and launchd took it in: nothing waits '
            'for it',
          ),
        ),
        findsOneWidget,
        reason: 'the card says what standing under the line means',
      );
    });

    /// A Gradle daemon a session let go works for other builds too: it stands
    /// under a line of its own above the orphans, by its own name, and its
    /// card does not say that nothing waits for it. The owner's word of
    /// 2026-12-26, «но 9280 отмечен сиротой» (task 524).
    testWidgets('a build daemon stands under its own line by its name', (
      tester,
    ) async {
      const at = '2026-08-24T05:00:00.000Z';
      Map<String, Object?> stray(int pid, String program, {String? daemon}) =>
          topConsumerJson(
            programName: program,
            cpuCores: 0,
            pid: pid,
            startedAt: at,
            parentName: 'launchd',
            sessionId: 'session-b',
            sessionName: 'hb#77',
            orphaned: true,
            buildDaemon: daemon,
          );
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 0.9,
              pid: 500,
              startedAt: at,
            ),
            // A daemon its session still holds is the session's own.
            topConsumerJson(
              programName: 'java',
              cpuCores: 0.5,
              pid: 9200,
              startedAt: at,
              sessionId: 'session-b',
              sessionName: 'hb#77',
              buildDaemon: 'gradle',
            ),
            stray(9280, 'java', daemon: 'gradle'),
            stray(9300, 'java', daemon: 'kotlin'),
            stray(9400, 'java'),
          ],
        ),
      );

      Finder line(String label) => find.descendant(
        of: find.byType(ConsumersBlock),
        matching: find.byKey(ValueKey('group-line-$label')),
      );
      final gradle = _row('Gradle daemon');
      final tops = [
        for (final part in [
          _row('grep'),
          _row('hb#77: Gradle daemon'),
          line('Build daemons'),
          gradle,
          _row('Kotlin daemon'),
          line('Orphans'),
          _row('hb#77: java'),
        ])
          tester.getRect(part).top,
      ];
      expect(tops, [...tops]..sort());
      expect(tops.toSet(), hasLength(7));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(gradle));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      Finder inCard(String text) => find.descendant(
        of: find.byType(ConsumerHoverCard),
        matching: find.textContaining(text),
      );
      expect(inCard('Gradle daemon'), findsOneWidget);
      expect(
        inCard(
          'a shared build daemon: it works for other builds too, and ends by '
          'itself when idle',
        ),
        findsOneWidget,
      );
      expect(inCard('nothing waits'), findsNothing);
      // The row leaves the session out; the card says who started it.
      expect(inCard('hb#77'), findsOneWidget);

      helper.reply('prepare_process_stop', {
        'id': 'challenge-1',
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {'process_count': 1, 'resident_bytes': 50724864},
        'expires_at': '2026-08-24T09:01:00.000Z',
      });
      await tester.tap(find.byKey(const Key('row-kill-9280')));
      await tester.pumpAndSettle();
      expect(find.text('Stop Gradle daemon?'), findsOneWidget);
    });

    /// Orphans and nothing else still stand under their line, at the top of
    /// the block: with no word on the rows, the line is what says it.
    testWidgets('orphans alone stand under their line at the top', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'flutter_tester',
              cpuCores: 0,
              pid: 800,
              orphaned: true,
            ),
          ],
        ),
      );

      final line = find.descendant(
        of: find.byType(ConsumersBlock),
        matching: find.byKey(const ValueKey('group-line-Orphans')),
      );
      expect(line, findsOneWidget);
      expect(_row('flutter_tester'), findsOneWidget);
      expect(
        tester.getRect(line).bottom,
        lessThanOrEqualTo(tester.getRect(_row('flutter_tester')).top),
      );
    });

    /// The pin is the owner's pick of the sixteenth sheet, outlined on a program
    /// he has not pinned and filled on one he has — the one running and the one
    /// that is not.
    testWidgets('the pin says whether the program is pinned', (tester) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'node',
              cpuCores: 0.5,
              pid: 4242,
              startedAt: '2026-08-24T06:00:00.000Z',
              pinned: true,
            ),
            topConsumerJson(
              programName: 'WindowServer',
              cpuCores: 0.5,
              origin: 'system',
              pid: 400,
              startedAt: '2026-08-20T03:29:05.000Z',
            ),
          ],
          pinnedNotRunning: ['cmux'],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      Future<AgentMark> pinOn(String program) async {
        await mouse.moveTo(tester.getCenter(_row(program)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        return tester.widget<AgentMark>(
          find.descendant(
            of: find.byKey(Key('row-pin-$program')),
            matching: find.byType(AgentMark),
          ),
        );
      }

      final button = Theme.of(tester.element(_row('node')))
          .colorScheme
          .onSurfaceVariant;
      for (final (program, sign) in [
        ('node', AgentSign.pinned),
        ('WindowServer', AgentSign.pin),
        ('cmux', AgentSign.pinned),
      ]) {
        final pin = await pinOn(program);
        expect(pin.sign, sign, reason: program);
        expect(pin.color, button, reason: program);
      }
    });

    /// Two things only the helper can say, because it sees every process and
    /// this side sees seven: that a pinned program is not running at all, and
    /// that some of its processes did not fit.
    testWidgets('a pin that shows nothing says why', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'node',
              cpuCores: 0.5,
              pid: 4242,
              startedAt: '2026-08-24T06:00:00.000Z',
              pinned: true,
            ),
          ],
          pinnedNotRunning: ['cmux'],
          pinnedHidden: 2,
        ),
      );

      expect(_row('cmux'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ConsumersBlock),
          matching: find.text('—'),
        ),
        findsOneWidget,
        reason: 'a program that is not running claims no load',
      );
      expect(
        find.descendant(
          of: find.byType(ConsumersBlock),
          matching: find.text('and 2 more'),
        ),
        findsOneWidget,
      );
    });

    /// The stop is offered on the owner's own processes and on nothing else:
    /// the helper runs without root, so a button on another user's process
    /// would be a promise the kernel refuses.
    testWidgets('only the owner’s own process is offered a stop', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'node',
              cpuCores: 0.9,
              pid: 4242,
              startedAt: '2026-08-24T06:00:00.000Z',
            ),
            topConsumerJson(
              programName: 'WindowServer',
              cpuCores: 0.5,
              origin: 'system',
              pid: 400,
              startedAt: '2026-08-20T03:29:05.000Z',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('WindowServer')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('row-pin-WindowServer')), findsOneWidget);
      expect(
        find.byKey(const Key('row-kill-400')),
        findsNothing,
        reason:
            'the helper cannot signal another user, so it does not offer to',
      );

      await mouse.moveTo(tester.getCenter(_row('node')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('row-kill-4242')), findsOneWidget);
      // The sign a session's stop wears, in the same red: the same act.
      final stop = tester.widget<AgentMark>(
        find.descendant(
          of: find.byKey(const Key('row-kill-4242')),
          matching: find.byType(AgentMark),
        ),
      );
      expect(stop.sign, AgentSign.power);
      expect(
        stop.color,
        Theme.of(tester.element(_row('node'))).colorScheme.error,
      );
    });

    /// A process the helper never stops has no stop to press: its card says why
    /// in its place, and keeps the pin. The owner pressed one on 2026-12-26 and
    /// was refused twice (task 535).
    testWidgets('a process never stopped says why in place of the stop', (
      tester,
    ) async {
      const at = '2026-08-24T06:00:00.000Z';
      const why = {
        'saqlume': 'this is saqlume itself: it does not stop itself',
        'helper': "this is saqlume's helper: saqlume does not stop it",
        'terminal':
            'saqlume does not stop terminals: other sessions may be running '
            'in them',
        'service':
            "the agent's shared service: all its sessions depend on it, so "
            'saqlume does not stop it',
      };
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [
            for (final (index, protection) in [...why.keys, null].indexed)
              topConsumerJson(
                programName: 'program-$index',
                cpuCores: 0.9 - index / 10,
                pid: 4000 + index,
                startedAt: at,
                stopProtection: protection,
              ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      for (final (index, line) in [...why.values, null].indexed) {
        await mouse.moveTo(tester.getCenter(_row('program-$index')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(find.byKey(Key('row-pin-program-$index')), findsOneWidget);
        expect(
          find.byKey(Key('row-kill-${4000 + index}')),
          line == null ? findsOneWidget : findsNothing,
        );
        for (final each in why.values) {
          expect(
            find.descendant(
              of: find.byType(ConsumerHoverCard),
              matching: find.text(each),
            ),
            each == line ? findsOneWidget : findsNothing,
          );
        }
      }
    });

    /// Pressing it opens the same two-step conversation a session gets, and the
    /// helper is asked about the process by the pair that names it.
    testWidgets('the stop asks the helper about that very process', (
      tester,
    ) async {
      helper.reply('prepare_process_stop', {
        'state': 'rejected',
        'operation': 'graceful',
        'reason': 'targetNotFound',
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'node',
              cpuCores: 0.9,
              pid: 4242,
              startedAt: '2026-08-24T06:00:00.000Z',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('node')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-kill-4242')));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'prepare_process_stop',
      );
      expect(request.payload, {
        'pid': 4242,
        'started_at': '2026-08-24T06:00:00.000Z',
      });
      // A refusal is a sentence about this process, not about a session.
      expect(find.textContaining('That process is gone'), findsOneWidget);
      expect(find.text('The stop did not start'), findsOneWidget);
      expect(find.textContaining('session'), findsNothing);
    });

    /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и только
    /// потом подтверждать (или отвергать)».
    group('a process stopped', () {
      Map<String, Object?> node({bool pinned = false}) => topConsumerJson(
        programName: 'node',
        cpuCores: 0.9,
        pid: 4242,
        startedAt: '2026-08-24T06:00:00.000Z',
        pinned: pinned,
      );
      Map<String, Object?> result({
        List<Map<String, Object?>> remaining = const [],
      }) => {
        'id': 'result-1',
        'operation': 'graceful',
        'state': remaining.isEmpty ? 'completed' : 'partial',
        'reason': null,
        'exited': [
          {'pid': 4242, 'start_time': 1, 'uid': 501},
        ],
        'remaining': remaining,
        'exclusions': <Object?>[],
        'signal_attempts': <Object?>[],
      };

      Future<void> kill(WidgetTester tester) async {
        helper.reply('prepare_process_stop', {
          'id': 'challenge-1',
          'state': 'ready',
          'reason': null,
          'channel': 'local',
          'operation': 'graceful',
          'summary': {'process_count': 1, 'resident_bytes': 1073741824},
          'expires_at': '2026-08-24T09:01:00.000Z',
        });
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(_row('node')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('row-kill-4242')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Stop'));
        await tester.pumpAndSettle();
      }

      testWidgets('goes from the list before the helper answers', (
        tester,
      ) async {
        helper.reply('confirm_stop', result());
        helper.hold('confirm_stop');
        final controller = await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(topConsumers: [node()]),
        );

        await kill(tester);

        expect(
          helper.requests.where((request) => request.type == 'confirm_stop'),
          hasLength(1),
        );
        // Not answered yet: the row is gone.
        expect(controller.topConsumers, isEmpty);
        helper.letGo('confirm_stop');
        await tester.pumpAndSettle();
        // The helper still lists it until it looks again.
        expect(controller.topConsumers, isEmpty);
      });

      testWidgets('a pinned one stands as not running at once', (tester) async {
        helper.reply('confirm_stop', result());
        helper.hold('confirm_stop');
        final controller = await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(topConsumers: [node(pinned: true)]),
        );

        await kill(tester);

        expect(controller.topConsumers, isEmpty);
        expect(controller.pinnedNotRunning, ['node']);
        helper.letGo('confirm_stop');
        await tester.pumpAndSettle();
      });

      testWidgets('one that survived comes back with the report', (
        tester,
      ) async {
        helper.reply(
          'confirm_stop',
          result(
            remaining: const [
              {'pid': 4243, 'start_time': 2, 'uid': 501},
            ],
          ),
        );
        final controller = await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(topConsumers: [node()]),
        );

        await kill(tester);

        expect(find.text('Not everything stopped'), findsOneWidget);
        expect(find.text('PID 4243'), findsOneWidget);
        expect(controller.topConsumers.map((process) => process.pid), [4242]);
      });
    });

    /// The whole path, with the home the helper already folded, and the prefix
    /// every session shares said in a quieter colour rather than cut.
    testWidgets('the card says where the agent works', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-1',
              name: 'zzz',
              cwd: '~/development/my/saqlume',
            ),
            agentSessionJson(
              id: 'session-2',
              name: 'other',
              cwd: '~/development/tez/taxi',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('zzz')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('~/development/my/saqlume', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('the row itself offers to see it and to stop watching', (
      tester,
    ) async {
      helper.reply('acknowledge_session', {'changed': true});
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(agents: [waiting()]),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('zzz')));
      // The buttons are in the card, which opens once the pointer rests.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('row-tracking-session-1')), findsOneWidget);
      // The sign its row will wear once he presses it.
      expect(_signIn(tester, 'row-tracking-session-1'), AgentSign.unwatched);
      // And the stop: «питание нашей рукой», in red.
      final stop = tester.widget<AgentMark>(
        find.descendant(
          of: find.byKey(const Key('row-stop-session-1')),
          matching: find.byType(AgentMark),
        ),
      );
      expect(stop.sign, AgentSign.power);
      expect(
        stop.color,
        Theme.of(tester.element(_row('zzz'))).colorScheme.error,
      );
      await tester.tap(find.byKey(const Key('row-seen-session-1')));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'acknowledge_session',
      );
      // With the beginning of the wait he saw (task 403).
      expect(request.payload, {
        'session_id': 'session-1',
        'since': '2026-08-24T08:48:00.000Z',
      });
    });

    testWidgets('and on a session he stopped watching, to watch again', (
      tester,
    ) async {
      helper.reply('set_session_tracking', {});
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'q', name: 'quiet', state: 'working')],
          settings: settingsJson(mutedSessions: ['q']),
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('quiet')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('row-seen-q')),
        findsNothing,
        reason: 'nothing to see: it is not waiting',
      );
      // The cup, not crossed: what a press gives back.
      expect(_signIn(tester, 'row-tracking-q'), AgentSign.cup);
      await tester.tap(find.byKey(const Key('row-tracking-q')));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'set_session_tracking',
      );
      expect(request.payload, {'session_id': 'q', 'muted': false});
    });
  });

  /// The panel is on screen from the moment the app starts, and the owner's
  /// theme lives in the helper's settings — a whole connection away. Opening in
  /// the machine's theme and turning into his a moment later is a flash at
  /// every launch, so the panel opens in the theme it was in last time and the
  /// helper's word replaces it when it arrives.
  /// A turn that ended with a job still running under it. The panel cannot tell
  /// a build that will come back from a process nobody will ever collect, so it
  /// says what it knows and, once the helper's patience is out, asks the owner
  /// to look for himself.
  /// A session nothing moves in wears the sign and the colours of a session
  /// waiting for the owner: his word of 2026-10-24, «спящий агент тоже самое,
  /// что ждущий». It wore the same robot with its eyes shut, duller, from
  /// 2026-10-18, and the waiting cup in a dull yellow before.
  testWidgets('a sleeping session wears the waiting robot', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'asleep', name: 'asleep', state: 'idleInferred'),
          agentSessionJson(id: 'waits', name: 'waits', state: 'waitingInput'),
          agentSessionJson(id: 'busy', name: 'busy', state: 'working'),
        ],
      ),
    );

    final asleep = tester.widget<AgentMark>(
      find.byKey(const Key('idle-asleep')),
    );
    final waiting = tester.widget<AgentMark>(
      find.byKey(const Key('waiting-waits')),
    );
    expect(asleep.sign, AgentSign.waiting);
    expect(waiting.sign, AgentSign.waiting);
    expect(asleep.color, waiting.color);
    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    expect(waiting.accent, markDrop(theme.brightness));
    expect(asleep.accent, waiting.accent);
    // And a session that is working wears neither.
    expect(find.byKey(const Key('idle-busy')), findsNothing);
  });

  /// A session that has ended is not asleep — it is gone, and its row says so
  /// with a dash where the numbers were.
  testWidgets('a session that ended wears no sleeping mark', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [agentSessionJson(id: 'over', name: 'over', state: 'ended')],
      ),
    );

    expect(find.byKey(const Key('idle-over')), findsNothing);
  });

  /// Work going on is what the column used to say by saying nothing, and an
  /// empty column is worth more as an admission than as the ordinary case. One
  /// sign for the three states that all mean work: the agent's own word, its
  /// word that it has subagents out, and the helper's guess from the load.
  ///
  /// The cup of the app's own icon, by the owner's word of 2026-10-13: «на
  /// место бегущего человечка, например, поместить нашу чашу кофе (значок
  /// программы)».
  testWidgets('a session at work wears our cup', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'busy', name: 'busy', state: 'working'),
          agentSessionJson(id: 'team', name: 'team', state: 'runningSubagents'),
          agentSessionJson(id: 'hot', name: 'hot', state: 'activeInferred'),
        ],
      ),
    );

    final theme = Theme.of(tester.element(find.byType(CompactPanel)));
    for (final id in ['busy', 'team', 'hot']) {
      final mark = tester.widget<AgentMark>(find.byKey(Key('working-$id')));
      expect(mark.sign, AgentSign.cup, reason: id);
      // A yellow lamp on the antenna, by the owner's word of 2026-10-18:
      // «только добавь жёлтый фонарик на антене».
      expect(mark.accent, markLamp(theme.brightness), reason: id);
    }
  });

  /// «View → Signs» reaches every sign of the block: the rows, the count of
  /// those at work in the header, and the button of an open card, which stands
  /// under the same ancestor. The steam is the grey the robots never read.
  testWidgets(
    'under the cups the working rows and the count carry their steam',
    (tester) async {
      await open(
        tester,
        withCentre: true,
        signStyle: SignStyle.cups,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'busy', name: 'busy', state: 'working'),
          ],
        ),
      );
      final brightness = Theme.of(tester.element(find.byType(CompactPanel)))
          .brightness;
      final row = tester.widget<AgentMark>(
        find.byKey(const Key('working-busy')),
      );
      expect(row.steam, markSteam(brightness));
      // And it reaches the canvas, not the field alone.
      _expectInkOn(
        tester,
        find.byKey(const Key('working-busy')),
        markSteam(brightness),
      );
      expect(
        SignStyleScope.of(
          tester.element(find.byKey(const Key('working-busy'))),
        ),
        SignStyle.cups,
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('busy')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final tracking = find.descendant(
        of: find.byKey(const Key('row-tracking-busy')),
        matching: find.byType(AgentMark),
      );
      expect(tracking, findsOneWidget);
      expect(SignStyleScope.of(tester.element(tracking)), SignStyle.cups);
    },
  );

  /// The row gives its mark a column sixteen points wide and tells the mark to
  /// fill it. An [Icon] centres its glyph in whatever it is handed; a sign
  /// painted to the size it was handed came out sixteen by fourteen — a
  /// seventh wider than it was drawn — on the first build the owner saw it in.
  ///
  /// And two points inside the cell an icon of fourteen takes, by his word of
  /// 2026-10-13, looking at that build: «значки большие, хочу поменьше. сделай
  /// на 2 п меньше».
  testWidgets('a sign is drawn square, two points inside its cell', (
    tester,
  ) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'busy', name: 'busy', state: 'working'),
          agentSessionJson(id: 'asleep', name: 'asleep', state: 'idleInferred'),
          agentSessionJson(
            id: 'calls',
            name: 'calls',
            state: 'waitingInput',
            waitingSince: '2026-08-24T08:30:00.000Z',
            attention: 'unseen',
          ),
        ],
      ),
    );

    for (final key in ['working-busy', 'idle-asleep', 'unseen-calls']) {
      expect(
        tester.getSize(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(CustomPaint),
          ),
        ),
        const Size.square(12),
        reason: key,
      );
    }
  });

  /// A session that has ended is not asleep — the row is grey for either, and
  /// the sign says which.
  testWidgets('a session that ended wears the cup upside down', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [agentSessionJson(id: 'over', name: 'over', state: 'ended')],
      ),
    );

    // The robot with its antenna broken off, by the owner's sheet of
    // 2026-10-18; the cup upside down before it, and a stop in a circle
    // before that.
    expect(
      tester.widget<AgentMark>(find.byKey(const Key('ended-over'))).sign,
      AgentSign.ended,
    );
  });

  /// The helper is registered out of the bundle and outlives the app that put
  /// it there, so a state word this build cannot name is a thing that happens
  /// on this machine. Every state the panel can name wears a sign, which leaves
  /// the empty mark column to say one thing and only that one.
  testWidgets('a state the panel cannot name wears nothing', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(
        agents: [
          agentSessionJson(id: 'x', name: 'newer', state: 'wonderingAloud'),
        ],
      ),
    );

    // The row is there, under the word the owner reads it by.
    expect(find.text('newer'), findsOneWidget);
    for (final mark in [
      'working',
      'idle',
      'ended',
      'stuck',
      'waiting',
      'unseen',
      'background',
    ]) {
      expect(find.byKey(Key('$mark-x')), findsNothing, reason: mark);
    }
  });

  /// The length of the list, by the owner's word of 2026-09-22: five, seven or
  /// ten. Offered in the block's ⋯, an item to each, by his word of
  /// 2026-11-09: «в Процессах изменение размера вынеси в меню блока».
  group('how long the list of processes is', () {
    List<Map<String, Object?>> busy(int count) => [
      for (var index = count; index > 0; index -= 1)
        topConsumerJson(
          programName: 'p$index',
          cpuCores: index / 100,
          pid: 400 + index,
          startedAt: '2026-08-24T06:00:00.000Z',
        ),
    ];

    /// What the block's card offers, as bare as a case needs: the block's own
    /// items and nothing else.
    Widget menu(CompactBlockKind kind, {List<Widget> extra = const []}) =>
        Column(
          key: Key('block-menu-${kind.name}'),
          mainAxisSize: MainAxisSize.min,
          children: extra,
        );

    /// Opens the card of the block's heading, by [mouse] if the case has
    /// one on the block already.
    Future<void> openMenu(WidgetTester tester, {TestGesture? mouse}) async {
      await _cardOfSection(
        tester,
        find.descendant(
          of: find.ancestor(
            of: find.text('Processes'),
            matching: find.byKey(const ValueKey('block-band')),
          ),
          matching: find.byKey(const ValueKey('block-heading')),
        ),
        mouse: mouse,
      );
    }

    Finder item(int rows) => find.byKey(Key('process-rows-$rows'));

    /// The lengths the switch lights: the one asked for, alone.
    List<int> ticked(WidgetTester tester) {
      final lit = tester
          .widget<ToggleButtons>(find.byKey(const Key('process-rows-switch')))
          .isSelected;
      return [
        for (final (index, rows) in processRowChoices.indexed)
          if (lit[index]) rows,
      ];
    }

    testWidgets('the length is asked for on its own route', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(topConsumers: busy(5)),
        blockMenu: menu,
      );

      await openMenu(tester);
      await tester.tap(item(7));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'change_setting',
      );
      expect(request.payload, {'key': 'processes.rows', 'value': 7});
      expect(
        helper.requests.where((request) => request.type == 'update_settings'),
        isEmpty,
        reason: 'the panel must never be a second writer of the whole object',
      );
    });

    /// «в меню процессов сделать один пункт "Показывать процессов:", а на
    /// следующей строке сделать переключатель: 5/7/10/15/20» (the owner,
    /// 2026-11-11).
    testWidgets('the ⋯ says what it shows over a switch of every length, the '
        'one asked for lit, and the heading has no control of its own', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(topConsumers: busy(5)),
        blockMenu: menu,
      );
      expect(find.byKey(const Key('process-rows')), findsNothing);

      await openMenu(tester);
      expect(find.text('Show processes:'), findsOneWidget);
      expect(processRowChoices, [5, 7, 10, 15, 20]);
      for (final rows in processRowChoices) {
        expect(item(rows), findsOneWidget);
        expect(
          tester.getTopLeft(item(rows)).dy,
          greaterThan(tester.getBottomLeft(find.text('Show processes:')).dy),
          reason: 'on the line under the words',
        );
      }
      expect(ticked(tester), [5]);

      helper.publish(
        snapshotJson(
          settings: settingsJson(compactProcessRows: 10),
          topConsumers: busy(10),
        ),
      );
      await tester.pumpAndSettle();
      expect(ticked(tester), [10]);
      expect(_row('p10'), findsOneWidget);

      // The length asked for already asks for nothing.
      await tester.tap(item(10));
      await tester.pumpAndSettle();
      expect(
        helper.requests.where((request) => request.type == 'change_setting'),
        isEmpty,
      );
    });

    /// A session or a line of the settings file asks for any length.
    testWidgets('a length that is none of the steps stands among them, lit', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(compactProcessRows: 9),
          topConsumers: busy(9),
        ),
        blockMenu: menu,
      );

      await openMenu(tester);
      final toggle = tester.widget<ToggleButtons>(
        find.byKey(const Key('process-rows-switch')),
      );
      expect(
        [for (final child in toggle.children) (child as Text).data],
        ['5', '7', '9', '10', '15', '20'],
      );
      expect(toggle.isSelected, [false, false, true, false, false, false]);

      await tester.tap(item(10));
      await tester.pumpAndSettle();
      expect(
        helper.requests
            .lastWhere((request) => request.type == 'change_setting')
            .payload,
        {'key': 'processes.rows', 'value': 10},
      );
    });

    /// A list asked for and then shown old for as long as the pointer stayed
    /// on the block would read as a menu that does nothing.
    testWidgets('asking for a different list lets go of the held one', (
      tester,
    ) async {
      Color frame() {
        final line = find.descendant(
          of: find
              .ancestor(of: _row('p1'), matching: find.byType(CompactBlock))
              .first,
          matching: find.byKey(const ValueKey('block-frame')),
        );
        if (line.evaluate().isEmpty) return Colors.transparent;
        final box = tester.widget<DecoratedBox>(
          find.descendant(of: line, matching: find.byType(DecoratedBox)).first,
        );
        return (box.decoration as BoxDecoration).border!.top.color;
      }

      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(topConsumers: busy(5)),
        blockMenu: menu,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('p1')));
      await tester.pumpAndSettle();
      expect(frame(), CompactBlock.lineColour);

      helper.reply('change_setting', {});
      helper.hold('change_setting');
      await openMenu(tester, mouse: mouse);
      await tester.tap(item(7));
      await tester.pumpAndSettle();
      expect(
        frame(),
        Colors.transparent,
        reason: 'nothing is being held: the list under him is not his choice',
      );
      // A snapshot the helper made before the press is not his choice either.
      helper.publish(snapshotJson(topConsumers: busy(5)));
      await tester.pump();
      expect(frame(), Colors.transparent);

      helper.letGo('change_setting');
      await tester.pump();
      helper.publish(
        snapshotJson(
          settings: settingsJson(compactProcessRows: 7),
          topConsumers: busy(7),
        ),
      );
      await tester.pumpAndSettle();

      expect(_row('p7'), findsOneWidget);
      expect(
        frame(),
        CompactBlock.lineColour,
        reason: 'the list he asked for is held the moment it arrives',
      );
      // And held it is: a process that ends now keeps its place.
      helper.publish(
        snapshotJson(
          settings: settingsJson(compactProcessRows: 7),
          topConsumers: busy(7).sublist(1),
        ),
      );
      await tester.pumpAndSettle();
      expect(_row('p7'), findsOneWidget);
    });

    testWidgets('a shorter list is cut at the press', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(compactProcessRows: 10),
          topConsumers: busy(10),
        ),
        blockMenu: menu,
      );
      helper.reply('change_setting', {});
      helper.hold('change_setting');

      await openMenu(tester);
      await tester.tap(item(5));
      await tester.pumpAndSettle();

      expect(_row('p6'), findsOneWidget);
      expect(_row('p5'), findsNothing);
      helper.letGo('change_setting');
    });
  });

  /// Whose work a process is, said on the row rather than only in its card: the
  /// owner's word of 2026-10-19, «у процессов сразу в названии пиши сессию,
  /// если она известна или можно вычислить».
  group('the session on a row of processes', () {
    testWidgets('a row says the session before the program', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
            topConsumerJson(programName: 'Finder', cpuCores: 0.5, pid: 600),
          ],
        ),
      );

      expect(_row('skills: grep'), findsOneWidget);
      // Nobody's process is its program and nothing else.
      expect(_row('Finder'), findsOneWidget);
    });

    /// The owner's word of 2026-10-24: «можем процессам из сессий добавлять
    /// значок claude и codex?». Beside the session's name since 2026-11-06,
    /// «значок + имя», and as much smaller as the name: «у уменьшенных
    /// названий сессий пусть и значок будет меньше. это общее правило».
    testWidgets('a session\'s process wears its program\'s mark', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'session-a', name: 'skills', vendor: 'claude'),
            agentSessionJson(id: 'session-b', name: 'mine', vendor: 'codex'),
          ],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
            topConsumerJson(
              programName: 'node',
              cpuCores: 0.8,
              pid: 50942,
              sessionId: 'session-b',
              sessionName: 'mine',
            ),
            topConsumerJson(programName: 'Finder', cpuCores: 0.5, pid: 600),
          ],
        ),
      );

      List<VendorMark> marksBy(Finder row) {
        final line = tester.getRect(row);
        return [
          for (final element in find.byType(VendorMark).evaluate())
            if (tester.getRect(find.byWidget(element.widget)).center.dy
                case final y when y > line.top && y < line.bottom)
              element.widget as VendorMark,
        ];
      }

      final claude = marksBy(_row('skills: grep')).single;
      expect(claude.vendor, AgentVendor.claude);
      expect(claude.color, claudeColour);
      expect(marksBy(_row('mine: node')).single.vendor, AgentVendor.codex);
      expect(marksBy(_row('Finder')), isEmpty);
      // No column for the signs: the sign stands where a bare name starts.
      expect(
        tester.getRect(find.byWidget(claude)).left,
        tester.getRect(_row('Finder')).left,
      );
      // The session's name is a step smaller than a row's, and so is its
      // sign.
      final theme = Theme.of(tester.element(_row('Finder')));
      final step =
          smaller(theme, theme.textTheme.bodySmall)!.fontSize! /
          theme.textTheme.bodySmall!.fontSize!;
      expect(step, lessThan(1));
      expect(
        tester.getSize(find.byWidget(claude)).width,
        closeTo(VendorMark.sideOf(AgentVendor.claude) * step, 0.01),
      );
    });

    /// The helper files a process under the session whose tree it came out
    /// of, and keeps it there once that session's process is gone, while the
    /// conversation goes on under the same name in a new one: Claude Code's
    /// session sent to the background. The owner's word of 2026-11-06, «у
    /// saqlume-devices в процессах почему-то нет значка. хотя это claude».
    testWidgets('a process of a session gone on under a new id finds it by '
        'name', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-new',
              name: 'devices',
              vendor: 'claude',
            ),
            agentSessionJson(id: 'twin-1', name: 'twins', vendor: 'claude'),
            agentSessionJson(id: 'twin-2', name: 'twins', vendor: 'codex'),
          ],
          topConsumers: [
            topConsumerJson(
              programName: 'zsh',
              cpuCores: 1.0,
              pid: 75360,
              sessionId: 'session-old',
              sessionName: 'devices',
            ),
            topConsumerJson(
              programName: 'node',
              cpuCores: 0.8,
              pid: 75361,
              sessionId: 'twin-old',
              sessionName: 'twins',
            ),
          ],
        ),
      );

      final signs = tester
          .widgetList<VendorMark>(find.byType(VendorMark))
          .where(
            (mark) =>
                tester.getRect(find.byWidget(mark)).center.dy >
                    tester.getRect(_row('devices: zsh')).top &&
                tester.getRect(find.byWidget(mark)).center.dy <
                    tester.getRect(_row('devices: zsh')).bottom,
          );
      expect(signs.single.vendor, AgentVendor.claude);
      // Two rows of one name do not say which one is meant.
      expect(
        tester
            .widgetList<VendorMark>(find.byType(VendorMark))
            .where(
              (mark) =>
                  tester.getRect(find.byWidget(mark)).center.dy >
                      tester.getRect(_row('twins: node')).top &&
                  tester.getRect(find.byWidget(mark)).center.dy <
                      tester.getRect(_row('twins: node')).bottom,
            ),
        isEmpty,
      );
    });

    /// The session is drawn in the colour every session's name wears, the
    /// program in the row's own. Yellow from the owner's word of 2026-10-19,
    /// «сделай название сессии жёлтым. оно важнее, чем название процесса»,
    /// and lilac since 2026-11-06, when the count took the yellow: «добавь
    /// цвет кол-ва процессов - это должно быть видно, а вот цвет сессии,
    /// наоборот, надо приглушить».
    testWidgets('the session on a row is lilac and the program is not', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
            topConsumerJson(programName: 'Finder', cpuCores: 0.5, pid: 600),
          ],
        ),
      );

      final theme = Theme.of(tester.element(_row('skills: grep')));
      final coloured = <String, Color?>{};
      tester.widget<Text>(_row('skills: grep')).textSpan!.visitChildren((span) {
        if (span is TextSpan && (span.text ?? '').isNotEmpty) {
          coloured[span.text!] = span.style?.color;
        }
        return true;
      });
      // The colon with it — «двоеточие тоже жёлтым».
      expect(coloured['skills:'], defaultSectionPaint.words(theme.brightness));
      // The program wears no colour of its own: it is drawn in the row's,
      // the colour of a name with no session in front of it.
      expect(coloured.containsKey(' grep'), isTrue);
      expect(coloured[' grep'], isNull);
      expect(
        _nameColour(tester, 'skills: grep'),
        _nameColour(tester, 'Finder'),
      );
    });

    /// A pin is the program's, whatever session a process of it came out of:
    /// the name on the row grew, and what the pin goes by did not.
    testWidgets('the pin on such a row is the program\'s', (tester) async {
      helper.reply('set_process_pin', {});
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              startedAt: '2026-08-24T06:00:00.000Z',
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('skills: grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-pin-grep')));
      await tester.pumpAndSettle();

      final request = helper.requests.lastWhere(
        (request) => request.type == 'set_process_pin',
      );
      expect(request.payload, {'program_name': 'grep', 'pinned': true});
    });
  });

  /// The owner's word of 2026-11-06: «давай объединим в процессах одинаковые
  /// процессы одной сессии. будем писать x3, а в карточке отдельно по каждой».
  group('the processes of one program in one session', () {
    Map<String, Object?> node(
      int pid,
      double cores, {
      String? session = 'session-a',
      String? sessionName = 'skills',
      String? parentName,
      String programName = 'node',
      String? stopProtection,
    }) => topConsumerJson(
      programName: programName,
      cpuCores: cores,
      pid: pid,
      startedAt: '2026-08-24T06:00:00.000Z',
      residentBytes: 100 * 1024 * 1024,
      parentName: parentName,
      sessionId: session,
      sessionName: session == null ? null : sessionName,
      stopProtection: stopProtection,
    );

    Finder inBlock(Finder finder) =>
        find.descendant(of: find.byType(CompactBlock), matching: finder);

    Finder inCard(Finder finder) =>
        find.descendant(of: find.byType(ConsumerHoverCard), matching: finder);

    Future<TestGesture> cardOver(WidgetTester tester, String row) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row(row)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    testWidgets('are one row that counts them and adds up their load', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(id: 'session-a', name: 'skills'),
            agentSessionJson(id: 'session-b', name: 'mine'),
          ],
          topConsumers: [
            node(101, 0.3),
            node(102, 0.2),
            node(201, 0.15, session: 'session-b', sessionName: 'mine'),
            node(103, 0.1),
            node(301, 0.05, session: null),
            node(302, 0.04, session: null),
          ],
        ),
      );

      expect(_row('skills: node'), findsOneWidget);
      expect(inBlock(find.text('×3')), findsOneWidget);
      // A subscript: smaller than the name, and lower — the owner's word of
      // 2026-11-06, «x3 сделай subscript и меньше шрифт».
      final name = tester.getRect(_row('skills: node'));
      final count = tester.getRect(inBlock(find.text('×3')));
      expect(count.height, lessThan(name.height));
      expect(count.bottom, greaterThan(name.bottom));
      expect(count.left, greaterThanOrEqualTo(name.right));
      // 0.3 + 0.2 + 0.1 of a core.
      expect(inBlock(find.text('60%')), findsOneWidget);
      // Another session's is its own row, and without a count.
      expect(_row('mine: node'), findsOneWidget);
      expect(inBlock(find.text('15%')), findsOneWidget);
      // Nobody's are not gathered: two programs may share a name.
      expect(_row('node'), findsNWidgets(2));
      expect(inBlock(find.textContaining('×')), findsOneWidget);
    });

    testWidgets('stand by what they hold together', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'Finder',
              cpuCores: 0.5,
              pid: 600,
              startedAt: '2026-08-24T06:00:00.000Z',
            ),
            node(101, 0.3),
            node(102, 0.3),
          ],
        ),
      );

      expect(
        tester.getTopLeft(_row('skills: node')).dy,
        lessThan(tester.getTopLeft(_row('Finder')).dy),
        reason: 'two at 0.3 are 0.6, above 0.5',
      );
    });

    testWidgets('a card says each process on its own', (tester) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            node(101, 0.3, parentName: 'zsh'),
            node(102, 0.2, parentName: 'zsh'),
            node(103, 0.1, parentName: 'rtk'),
          ],
        ),
      );

      await cardOver(tester, 'skills: node');

      expect(
        inCard(
          find.descendant(
            of: find.byType(Subscript),
            matching: find.text('×3'),
          ),
        ),
        findsOneWidget,
      );
      for (final (pid, share) in [(101, '30%'), (102, '20%'), (103, '10%')]) {
        expect(
          inCard(find.textContaining('pid $pid · $share of a core')),
          findsOneWidget,
        );
      }
      // A process's two lines touch, and air stands only between processes:
      // the owner's word of 2026-11-06, «между pid и работает убери пробел».
      final lines = [
        for (final element in inCard(find.textContaining('running')).evaluate())
          tester.getRect(find.byWidget(element.widget)),
      ]..sort((a, b) => a.top.compareTo(b.top));
      final pids = [
        for (final pid in [101, 102, 103])
          tester.getRect(inCard(find.textContaining('pid $pid ·'))),
      ];
      for (final (index, pid) in pids.indexed) {
        expect(lines[index].top, pid.bottom, reason: 'pid ${101 + index}');
        if (index > 0) {
          expect(pid.top, greaterThan(lines[index - 1].bottom));
        }
      }
      // What started them differs, so each says its own and the line of
      // where they came from says none.
      expect(inCard(find.textContaining('started from zsh')), findsNWidgets(2));
      expect(inCard(find.textContaining('started from rtk')), findsOneWidget);
      // The session is said once, for all three.
      expect(inCard(find.textContaining('skills')), findsOneWidget);
      // The pin is the program's, and the stop is for all three.
      expect(inCard(find.byKey(const Key('row-pin-node'))), findsOneWidget);
      expect(inCard(find.byKey(const Key('row-kill-101'))), findsOneWidget);
    });

    /// The owner's word of 2026-11-06: «давай кнопку остановки у собранного
    /// ряда». One question for the row, one stop for its processes: the
    /// helper answers the window in turn, and a stop each would hold the line
    /// for a wait each.
    testWidgets('a gathered row is stopped whole, in one stop', (tester) async {
      helper.reply('prepare_processes_stop', {
        'id': 'challenge-1',
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {
          'process_count': 2,
          'resident_bytes': 300 * 1024 * 1024,
          'child_count': 2,
          'pids': [101, 103],
        },
        'expires_at': '2026-08-24T09:01:00.000Z',
      });
      helper.hold('prepare_processes_stop');
      helper.reply('confirm_stop', {
        'id': 'result-1',
        'operation': 'graceful',
        'state': 'completed',
        'reason': null,
        'exited': [
          for (final pid in [101, 102, 103])
            {'pid': pid, 'start_time': 1, 'uid': 501},
        ],
        'remaining': <Object?>[],
        'exclusions': <Object?>[],
        'signal_attempts': <Object?>[],
      });
      helper.hold('confirm_stop');
      final controller = await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [node(101, 0.3), node(102, 0.2), node(103, 0.1)],
        ),
      );

      await cardOver(tester, 'skills: node');
      final stop = find.byKey(const Key('row-kill-101'));
      expect(inCard(find.byTooltip('Stop these processes')), findsOneWidget);
      await tester.tap(stop);
      await tester.pumpAndSettle();

      final asked = helper.requests.where(
        (request) => request.type.startsWith('prepare_'),
      );
      expect(asked.map((request) => request.type), ['prepare_processes_stop']);
      expect(asked.single.payload, {
        'processes': [
          for (final pid in [101, 102, 103])
            {'pid': pid, 'started_at': '2026-08-24T06:00:00.000Z'},
        ],
      });
      // Up at the press, with the row as the window drew it, and shut until
      // the helper answers.
      expect(find.text('Stop node ×3?'), findsOneWidget);
      expect(find.text('pid 101, 102, 103'), findsOneWidget);
      expect(
        find.text('The helper is checking the processes…'),
        findsOneWidget,
      );
      final go = find.widgetWithText(FilledButton, 'Stop');
      expect(tester.widget<FilledButton>(go).onPressed, isNull);

      // 102 ended meanwhile: the question names what the helper will signal —
      // the owner's word of 2026-11-06, «проверь содержимое», over a question
      // that named six pids and counted two.
      helper.letGo('prepare_processes_stop');
      await tester.pumpAndSettle();
      expect(find.text('Stop node ×2?'), findsOneWidget);
      expect(find.text('pid 101, 103'), findsOneWidget);
      expect(find.text('2 processes, 300 MB resident.'), findsOneWidget);
      expect(find.textContaining('2 child processes'), findsOneWidget);
      expect(find.textContaining('launchd inherits them'), findsOneWidget);
      expect(find.text('Interrupt each of them.'), findsOneWidget);

      await tester.tap(go);
      await tester.pumpAndSettle();

      expect(
        helper.requests.where((request) => request.type == 'confirm_stop'),
        hasLength(1),
      );
      // Not answered yet: the row is gone, all of it.
      expect(controller.topConsumers, isEmpty);
      helper.letGo('confirm_stop');
      await tester.pumpAndSettle();
      expect(controller.topConsumers, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
    });

    /// On Linux an orphan goes to the system's first process, not to launchd
    /// (task 421): the question says so with no word of the Mac's.
    testWidgets('on Linux the children of a stopped row go to the system', (
      tester,
    ) async {
      debugKeysSystem = PlacesSystem.linux;
      addTearDown(() => debugKeysSystem = null);
      helper.reply('prepare_processes_stop', {
        'id': 'challenge-1',
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {
          'process_count': 2,
          'resident_bytes': 300 * 1024 * 1024,
          'child_count': 2,
          'pids': [101, 103],
        },
        'expires_at': '2026-08-24T09:01:00.000Z',
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [node(101, 0.3), node(102, 0.2), node(103, 0.1)],
        ),
      );

      await cardOver(tester, 'skills: node');
      await tester.tap(find.byKey(const Key('row-kill-101')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'They have 2 child processes between them. Those keep running, '
          'and the system takes them in.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('launchd'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        helper.requests.where((request) => request.type == 'confirm_stop'),
        isEmpty,
      );
    });

    /// The helper refuses the whole row for one process it never stops, so one
    /// is enough to leave the row without a stop (task 535).
    testWidgets('one never stopped leaves the row without a stop', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            node(101, 0.3),
            node(102, 0.2, stopProtection: 'service'),
          ],
        ),
      );

      await cardOver(tester, 'skills: node');

      expect(find.byKey(const Key('row-pin-node')), findsOneWidget);
      expect(find.byKey(const Key('row-kill-101')), findsNothing);
      expect(
        inCard(find.textContaining("the agent's shared service")),
        findsOneWidget,
      );
    });

    /// A refusal is about the processes the owner pressed, and says nothing
    /// of a session (task 535).
    testWidgets('a refused stop of the row speaks of its processes', (
      tester,
    ) async {
      helper.reply('prepare_processes_stop', {
        'state': 'rejected',
        'operation': 'graceful',
        'reason': 'unsafeTarget',
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [node(101, 0.3), node(102, 0.2)],
        ),
      );

      await cardOver(tester, 'skills: node');
      await tester.tap(find.byKey(const Key('row-kill-101')));
      await tester.pumpAndSettle();

      expect(find.text('The stop did not start'), findsOneWidget);
      expect(
        find.text('saqlume must not send one of these processes a signal.'),
        findsOneWidget,
      );
      expect(find.textContaining('session'), findsNothing);
    });

    /// The owner's word of 2026-11-06: «если данные изменились, в окне это
    /// отобразится? или будем закрывать уже несуществующие процессы?» While
    /// the question is up, the helper says every second which of its processes
    /// still run, and the question follows; with none left there is nothing to
    /// agree to, and nothing is asked of the helper again.
    testWidgets('the question of a row follows what still runs', (
      tester,
    ) async {
      helper.reply('prepare_processes_stop', {
        'id': 'challenge-1',
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {
          'process_count': 3,
          'resident_bytes': 300 * 1024 * 1024,
          'pids': [101, 102, 103],
        },
        'expires_at': '2026-08-24T09:01:00.000Z',
      });
      helper.reply('check_stop', {
        'state': 'live',
        'process_count': 2,
        'resident_bytes': 200 * 1024 * 1024,
        'pids': [101, 103],
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [node(101, 0.3), node(102, 0.2), node(103, 0.1)],
        ),
      );
      await cardOver(tester, 'skills: node');
      await tester.tap(find.byKey(const Key('row-kill-101')));
      await tester.pumpAndSettle();
      expect(find.text('pid 101, 102, 103'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Stop node ×2?'), findsOneWidget);
      expect(find.text('pid 101, 103'), findsOneWidget);
      expect(find.text('2 processes, 200 MB resident.'), findsOneWidget);
      final checks = helper.requests.where(
        (request) => request.type == 'check_stop',
      );
      expect(checks.first.payload, {'challenge_id': 'challenge-1'});

      helper.reply('check_stop', {
        'state': 'live',
        'process_count': 0,
        'resident_bytes': 0,
        'pids': <int>[],
      });
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'They have all ended already: there is nothing left to stop.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Stop'), findsNothing);
      final asked = checks.length;
      await tester.pump(const Duration(seconds: 3));
      expect(checks.length, asked);

      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        helper.requests.where((request) => request.type == 'confirm_stop'),
        isEmpty,
      );
    });

    /// The owner's word of 2026-11-06: «в диалоговом окне на закрытие кол-во
    /// уменьшалось, а в панели увеличивалось … пусть не замораживает список -
    /// если в него добавляются процессы, то и в окно пусть добавляются». A
    /// process the row gains under the question is asked about with the rest,
    /// the way on shut until the helper answers, and the press stops what
    /// the second answer names.
    testWidgets('the question of a row grows with the row', (tester) async {
      Map<String, Object?> ready(String id, List<int> pids) => {
        'id': id,
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {
          'process_count': pids.length,
          'resident_bytes': pids.length * 100 * 1024 * 1024,
          'pids': pids,
        },
        'expires_at': '2026-08-24T09:01:00.000Z',
      };
      helper.replyInTurn('prepare_processes_stop', [
        ready('challenge-1', [101, 102]),
        ready('challenge-2', [101, 102, 104]),
      ]);
      helper.reply('confirm_stop', {
        'id': 'result-1',
        'operation': 'graceful',
        'state': 'completed',
        'reason': null,
        'exited': [
          for (final pid in [101, 102, 104])
            {'pid': pid, 'start_time': 1, 'uid': 501},
        ],
        'remaining': <Object?>[],
        'exclusions': <Object?>[],
        'signal_attempts': <Object?>[],
      });
      final controller = await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [node(101, 0.3), node(102, 0.2)],
        ),
      );
      await cardOver(tester, 'skills: node');
      await tester.tap(find.byKey(const Key('row-kill-101')));
      await tester.pumpAndSettle();
      expect(find.text('Stop node ×2?'), findsOneWidget);

      helper.hold('prepare_processes_stop');
      helper.publish(
        snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [node(101, 0.3), node(102, 0.2), node(104, 0.1)],
        ),
      );
      await tester.pumpAndSettle();

      final asked = helper.requests
          .where((request) => request.type == 'prepare_processes_stop')
          .toList();
      expect(asked, hasLength(2));
      expect(asked.last.payload, {
        'processes': [
          for (final pid in [101, 102, 104])
            {'pid': pid, 'started_at': '2026-08-24T06:00:00.000Z'},
        ],
      });
      expect(find.text('Stop node ×3?'), findsOneWidget);
      expect(find.text('pid 101, 102, 104'), findsOneWidget);
      expect(
        find.text('The helper is checking the processes…'),
        findsOneWidget,
      );
      final go = find.widgetWithText(FilledButton, 'Stop');
      expect(tester.widget<FilledButton>(go).onPressed, isNull);

      helper.letGo('prepare_processes_stop');
      await tester.pumpAndSettle();
      expect(find.text('3 processes, 300 MB resident.'), findsOneWidget);
      expect(tester.widget<FilledButton>(go).onPressed, isNotNull);

      await tester.tap(go);
      await tester.pumpAndSettle();
      final confirmed = helper.requests.where(
        (request) => request.type == 'confirm_stop',
      );
      expect(confirmed.single.payload, {'challenge_id': 'challenge-2'});
      expect(controller.topConsumers, isEmpty);
    });

    /// One process that ends under its question leaves nothing to agree to.
    testWidgets('the question of a process that ended says so', (tester) async {
      helper.reply('prepare_process_stop', {
        'id': 'challenge-1',
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {
          'process_count': 1,
          'resident_bytes': 1024 * 1024,
          'child_count': 0,
          'pids': [101],
        },
        'expires_at': '2026-08-24T09:01:00.000Z',
      });
      helper.reply('check_stop', {
        'state': 'live',
        'process_count': 0,
        'resident_bytes': 0,
        'pids': <int>[],
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [node(101, 0.3)],
        ),
      );
      await cardOver(tester, 'skills: node');
      await tester.tap(find.byKey(const Key('row-kill-101')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Stop'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.text('It has ended already: there is nothing left to stop.'),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Stop'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    /// A process of the row that ended is not asked about: the stop is for
    /// what still runs.
    testWidgets('the stop of a row asks about what still runs', (tester) async {
      helper.reply('prepare_process_stop', {
        'state': 'rejected',
        'operation': 'graceful',
        'reason': 'targetNotFound',
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(topConsumers: [node(101, 0.3), node(102, 0.2)]),
      );
      await cardOver(tester, 'skills: node');
      // 102 ends under the pointer: the row stands, and the card says so.
      helper.publish(snapshotJson(topConsumers: [node(101, 0.4)]));
      await tester.pumpAndSettle();
      expect(inBlock(find.text('×2')), findsOneWidget);

      await tester.tap(find.byKey(const Key('row-kill-101')));
      await tester.pumpAndSettle();

      final asked = helper.requests.where(
        (request) => request.type.startsWith('prepare_'),
      );
      expect(asked.map((request) => request.type), ['prepare_process_stop']);
      expect(asked.single.payload, {
        'pid': 101,
        'started_at': '2026-08-24T06:00:00.000Z',
      });
    });

    testWidgets('one that ends under the pointer is said ended in the card', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(topConsumers: [node(101, 0.3), node(102, 0.2)]),
      );

      await cardOver(tester, 'skills: node');
      helper.publish(snapshotJson(topConsumers: [node(101, 0.4)]));
      await tester.pumpAndSettle();

      // The row keeps its count while it is held, and its number is what is
      // still running.
      expect(inBlock(find.text('×2')), findsOneWidget);
      expect(inBlock(find.text('40%')), findsOneWidget);
      expect(
        inCard(find.textContaining('pid 102 · the process has ended')),
        findsOneWidget,
      );
      expect(
        inCard(find.textContaining('pid 101 · 40% of a core')),
        findsOneWidget,
      );
    });
  });

  /// Where a process came from: the one question a row of seven programs
  /// cannot answer, and the one the owner asks when a program he does not
  /// recognise is holding a core.
  group('the card of a process', () {
    /// Who started a process is a question a panel of rows cannot answer, and the
    /// owner had to walk the process tree by hand to answer it once: `grep` ←
    /// `rtk` ← the shell of a Bash tool call ← the session `skills`. What he
    /// wanted out of that walk was one name, so the card says the name.
    testWidgets('the card of a session started from another links to it, '
        'with the sign of its program', (tester) async {
      final host = _RecordingHost();
      await open(
        tester,
        host: host,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'p',
              name: 'parent',
              vendor: 'claude',
              tty: 'ttys004',
            ),
            agentSessionJson(
              id: 'k',
              name: 'kid',
              parentSessionId: 'p',
              parentSessionName: 'parent',
            ),
          ],
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('› kid')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final mark = find.byKey(const Key('parent-session-mark-p'));
      final link = find.byKey(const Key('parent-session-link-p'));
      expect(
        tester
            .widget<VendorMark>(
              find.descendant(of: mark, matching: find.byType(VendorMark)),
            )
            .vendor,
        AgentVendor.claude,
      );
      expect(tester.getCenter(mark).dx, lessThan(tester.getCenter(link).dx));
      final before = host.activations.length + host.consoles.length;
      await mouse.moveTo(tester.getCenter(link));
      await tester.pump();
      await tester.tap(link);
      await tester.pump();
      expect(host.activations.length + host.consoles.length, before + 1);
    });

    testWidgets('a card names the session the process came out of', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              parentName: 'rtk',
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('skills: grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.textContaining('in the session'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.textContaining('skills'),
        ),
        findsOneWidget,
      );
    });

    /// Whose it is, what ran it and whose work it was answer one question —
    /// where did this come from — and stood as two lines. One line now, by the
    /// owner's word 2026-09-12, the shape the card of a session already has.
    testWidgets('where a process came from stands on one line', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              parentName: 'rtk',
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('skills: grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final lines = [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(ConsumerHoverCard),
            matching: find.byType(Text),
          ),
        ))
          text.data ?? text.textSpan?.toPlainText() ?? '',
      ];

      expect(
        lines.any(
          (line) =>
              line.contains('yours') &&
              line.contains('started from rtk') &&
              line.contains('in the session'),
        ),
        isTrue,
      );
      // The name is a link inside that line, after the sign of its program.
      final line = find.ancestor(
        of: find.byKey(const Key('process-session-link-session-a')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.textSpan?.toPlainText().contains('started from rtk') ??
                  false),
        ),
      );
      expect(line, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('process-session-mark-session-a')),
          matching: find.byType(VendorMark),
        ),
        findsOneWidget,
      );
    });

    /// The name is the answer and the words around it are the label, so the
    /// name wears the card's own yellow — the colour «Yours» already stands in
    /// one line above — and stands without quotation marks around it: the
    /// colour tells it from the words, and the marks were saying the same thing
    /// twice. The card of a session says its own session line this way, and the
    /// owner asked for one way rather than two, 2026-09-12. Since 2026-11-06
    /// the name wears the colour of every session's name instead, the
    /// owner's «цвет сессии, наоборот, надо приглушить».
    testWidgets('the name of the session wears the sessions\' lilac', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('skills: grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final coloured = <String, Color?>{};
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.byType(Text),
        ),
      )) {
        text.textSpan?.visitChildren((span) {
          if (span is TextSpan && (span.text ?? '').isNotEmpty) {
            coloured[span.text!] = span.style?.color;
          }
          return true;
        });
      }
      final label = coloured.entries.firstWhere(
        (entry) => entry.key.contains('in the session'),
      );
      // The word the card already draws in that colour, one line above.
      final yellow = coloured['yours'];
      expect(yellow, isNotNull, reason: 'the origin word sets the colour');
      // The name is a link of its own inside the line.
      final name = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('process-session-link-session-a')),
          matching: find.byType(Text),
        ),
      );
      expect(name.data, 'skills');
      expect(
        name.style?.color,
        defaultSectionPaint.words(
          Theme.of(tester.element(find.byWidget(name))).brightness,
        ),
      );
      expect(label.value, isNot(name.style?.color));
      // And nothing drawn around the name: the colour already tells it from
      // the words it stands in.
      expect(
        coloured.keys.every(
          (part) => !part.contains('\u201c') && !part.contains('\u00ab'),
        ),
        isTrue,
      );
    });

    /// A path is read only when the name above it is not enough, so it is drawn
    /// a step smaller than the lines around it — in the card of a process and in
    /// the card of a session alike, by the owner's word of 2026-09-12.
    testWidgets('a path is drawn smaller than the lines around it', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              programPath: '/usr/bin/grep',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      final body = theme.textTheme.bodySmall?.fontSize;
      final path = tester
          .widget<Text>(
            find.descendant(
              of: find.byType(ConsumerHoverCard),
              matching: find.text('/usr/bin/grep'),
            ),
          )
          .style
          ?.fontSize;
      expect(body, isNotNull);
      expect(path, isNotNull);
      expect(path, lessThan(body!));

      // And the working directory of a session, which is the same kind of line.
      await mouse.moveTo(tester.getCenter(_row('skills')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // Found by what it says rather than by where it sits: the card is a column
      // that grows, and a case holding on to the second line of it would one day
      // be measuring something else.
      double? directory;
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(AgentHoverCard),
          matching: find.byType(Text),
        ),
      )) {
        final span = text.textSpan;
        if (span == null || span.toPlainText() != 'saqlume') continue;
        span.visitChildren((child) {
          directory ??= child.style?.fontSize;
          return directory == null;
        });
        directory ??= span.style?.fontSize;
      }
      expect(directory, isNotNull, reason: 'the working directory is drawn');
      expect(directory, lessThan(body));
    });

    /// A name and the path under it are one answer — which `node` this is,
    /// which of the owner's directories a session works in — so they stand
    /// together, and the card's only air is the air between groups. They used
    /// to be a step apart, which read as two answers. The owner's word
    /// 2026-09-12.
    testWidgets('a path stands right under the name it belongs to', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              programPath: '/usr/bin/grep',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // The line is found by what it says: a card is a column that grows, and
      // a case holding on to its second line would one day measure something
      // else. A [Text] rather than whatever it builds inside, so that a line
      // made of coloured pieces is still one rectangle.
      Rect lineIn(Type card, String content) => tester.getRect(
        find.descendant(
          of: find.byType(card),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data ?? widget.textSpan?.toPlainText()) == content,
          ),
        ),
      );

      expect(
        lineIn(ConsumerHoverCard, '/usr/bin/grep').top -
            lineIn(ConsumerHoverCard, 'grep').bottom,
        closeTo(0, 0.5),
      );

      // And a session's working directory, which is the same pair.
      await mouse.moveTo(tester.getCenter(_row('skills')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        lineIn(AgentHoverCard, 'saqlume').top -
            lineIn(AgentHoverCard, 'skills').bottom,
        closeTo(0, 0.5),
      );
    });

    /// A path recedes by colour as well as by size: it is read only when the
    /// name above it is not enough, and the card already has a colour for the
    /// lines that are not the answer — the one its numbers stand in. The owner's
    /// word 2026-09-12, about both cards.
    testWidgets('a path is drawn in the colour the card keeps for quiet lines', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-a',
              name: 'skills',
              cwd: '/Users/u/w',
            ),
          ],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              programPath: '/usr/bin/grep',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      Color? colourOf(Type card, Finder line) => tester
          .widget<Text>(find.descendant(of: find.byType(card), matching: line))
          .style
          ?.color;
      // The colour the card already says its numbers in.
      final quiet = colourOf(
        ConsumerHoverCard,
        find.textContaining('of a core'),
      );
      expect(quiet, isNotNull);
      expect(colourOf(ConsumerHoverCard, find.text('/usr/bin/grep')), quiet);

      await mouse.moveTo(tester.getCenter(_row('skills')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // The working directory is the same kind of line, and carries its shared
      // root in a colour of its own — so the part that tells one session from
      // another is the part read here.
      Color? distinctive;
      Color? shared;
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(AgentHoverCard),
          matching: find.byType(Text),
        ),
      )) {
        final span = text.textSpan;
        if (span == null || !span.toPlainText().startsWith('/Users/u/w')) {
          continue;
        }
        final colours = <Color?>[];
        span.visitChildren((child) {
          if (child is TextSpan && (child.text ?? '').isNotEmpty) {
            colours.add(child.style?.color);
          }
          return true;
        });
        distinctive = colours.last;
        shared = colours.length > 1 ? colours.first : null;
      }
      // In the quiet colour of its own card, which a session's card takes
      // from its row in a section: see [cardTheme].
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      final tint = tester
          .widget<AgentHoverCard>(find.byType(AgentHoverCard))
          .tint;
      expect(
        distinctive,
        tint == null ? quiet : cardQuietColour(cardTheme(theme, tint)),
        reason: 'the directory is a path like any',
      );
      expect(shared, isNot(distinctive));
    });

    /// Three groups, the same three the card of a session keeps: what the
    /// process is, where it came from, and the numbers. The owner asked for the
    /// air between them 2026-09-12.
    testWidgets('where it came from stands apart from the numbers', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-a', name: 'skills')],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('skills: grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      Rect lineWith(String text) => tester.getRect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.textContaining(text),
        ),
      );

      expect(
        lineWith('of a core').top - lineWith('in the session').bottom,
        closeTo(6.0, 0.5),
      );
    });

    /// And says that the session is gone when it is, because that is the case the
    /// question is usually asked in: a process still holding a core behind a
    /// session that ended is one nobody is going to come back and collect. The
    /// helper is not asked whether the session is still there — the panel has the
    /// list of them beside the list of processes.
    testWidgets('a card says when that session is no longer there', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'session-b', name: 'other')],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              parentName: 'rtk',
              sessionId: 'session-a',
              sessionName: 'skills',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('skills: grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ConsumerHoverCard),
          matching: find.textContaining('is gone'),
        ),
        findsOneWidget,
      );
    });

    /// A process no session claimed says nothing about one. An empty line would
    /// be a question the card raises and does not answer.
    testWidgets('a card of a process nobody claimed keeps quiet about it', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              parentName: 'rtk',
            ),
          ],
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final shown = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(ConsumerHoverCard),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data ?? '')
          .toList();
      expect(shown.every((text) => !text.contains('session')), isTrue);
    });
  });

  /// What the card of a session says beyond its name: which model it runs, and
  /// — for a session the owner did not start — which program did.
  /// The owner keeps one Claude Code login per alias and moves a project
  /// between them when a limit runs out; `/status` inside a session names
  /// whichever login wrote last. So the row says it, beside the name. His word
  /// of 2026-09-26.
  group('the login a session signs in with', () {
    testWidgets('stands beside the name', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              vendor: 'claude',
              cwdBasename: 'kokjai',
              accountSlot: 'c1',
            ),
          ],
        ),
      );

      expect(find.text('kokjai'), findsOneWidget);
      expect(find.text('c1'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('c1')).dx,
        greaterThan(tester.getTopRight(find.text('kokjai')).dx),
      );
    });

    testWidgets('and a long name gives way to it', (tester) async {
      const long =
          'TT-2375 the longest name a session was ever given by its owner';
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(vendor: 'claude', name: long, accountSlot: 'c2'),
          ],
        ),
      );

      final name = tester.renderObject<RenderParagraph>(find.text(long));
      final word = tester.renderObject<RenderParagraph>(find.text('c2'));
      expect(name.didExceedMaxLines, isTrue, reason: 'the name is cut');
      expect(word.didExceedMaxLines, isFalse, reason: 'the word is whole');
    });

    testWidgets('a session with none says nothing', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              vendor: 'codex',
              cwdBasename: 'kokjai',
              tty: 'ttys001',
            ),
          ],
        ),
      );

      final row = find
          .ancestor(of: find.text('kokjai'), matching: find.byType(InkWell))
          .first;
      final words = [
        for (final text in tester.widgetList<Text>(
          find.descendant(of: row, matching: find.byType(Text)),
        ))
          text.data,
      ];
      // The name, then its load: the share of a core, and since 2026-12-13
      // no count of its processes (task 281).
      expect(words, [
        'kokjai',
        formatCoreShare(1.05),
      ], reason: 'the name and its load, nothing between');
    });
  });

  group('the card of a session', () {
    Future<void> hover(WidgetTester tester, String name) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row(name)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    /// The card's own lines, apart from the words of the buttons at its foot.
    List<String> shown(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(_cardFacts((_) => true)))
        text.data ?? text.textSpan?.toPlainText() ?? '',
    ];

    /// What the session is doing answers itself in a word and changes every
    /// few seconds, so it went in the colour the card keeps for a line that is
    /// not the answer — the one its numbers already stand in. The owner's word
    /// 2026-09-12. Then in the colour the console's line of state says it in:
    /// «цвет "работает" такой же, как в статусе» (2026-11-09).
    testWidgets('what the session is doing stands in its state\'s colour', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(name: 'solo', model: 'opus[1m]')],
        ),
      );
      await hover(tester, 'solo');

      final coloured = <String, Color?>{};
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(AgentHoverCard),
          matching: find.byType(Text),
        ),
      )) {
        if (text.textSpan case final span?) {
          span.visitChildren((child) {
            if (child is TextSpan && (child.text ?? '').isNotEmpty) {
              coloured[child.text!] = child.style?.color;
            }
            return true;
          });
        } else if (text.data case final data?) {
          coloured[data] = text.style?.color;
        }
      }

      // The colour the card already says its numbers in, taken from them
      // rather than written down twice.
      final quiet = coloured.entries
          .firstWhere((entry) => entry.key.contains('of a core'))
          .value;
      expect(quiet, isNotNull, reason: 'the numbers set the colour');
      expect(
        coloured.entries
            .firstWhere((entry) => entry.key.contains('working'))
            .value,
        agentStateColour(
          AgentSessionState.working,
          Theme.of(tester.element(find.byType(AgentHoverCard))).brightness,
        ),
      );
      expect(
        coloured['Codex'],
        isNot(quiet),
        reason: 'whose agent it is is part of the answer',
      );
    });

    /// What the session is doing, how long the conversation and the process
    /// have gone, each how long and since when, a line each; the pid and the
    /// terminal on one of their own; the conversation's id at the right of
    /// the name, its end, copied whole. The owner's words of 2026-11-09: «в
    /// карточке агента pid и ttys отдельно одной строкой. добавь туда время
    /// беседы и процесса», «id сессии добавь, чтобы оно было во всех сессиях
    /// (можно прям в строку с названием, прижать вправо)», then «строку
    /// "фоновая задача" (и другие) вместе с беседой и процессом. добавь в ней
    /// время (сколько) и с какого времени. все три отдельной строкой».
    testWidgets('the lives, the process and its terminal, and the id', (
      tester,
    ) async {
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
      const conversation = '5d1c9e2a-0b7f-4c3e-8a61-2f9d4b7e1c08';
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'solo',
              tty: 'ttys004',
              stateSince: '2026-08-24T08:40:00.000Z',
              conversationStartedAt: '2026-08-23T08:00:00.000Z',
              conversationId: conversation,
            ),
          ],
        ),
      );
      await hover(tester, 'solo');

      String said(String key) =>
          tester.widget<Text>(find.byKey(ValueKey(key))).data!;
      // Since when at the left, how long at the right edge: «беседа с 10:49.
      // а время 11 мин прижатым вправо» (the owner, 2026-11-09).
      expect(said('agent-card-state'), matches(r'^working since \S+$'));
      expect(said('agent-card-state-for'), '20 min');
      expect(
        said('agent-card-conversation'),
        matches(r'^conversation since \S'),
      );
      expect(said('agent-card-conversation-for'), startsWith('1 d'));
      expect(said('agent-card-process'), matches(r'^process since \S+$'));
      expect(said('agent-card-process-for'), '1 h');
      final card = tester.getRect(find.byType(AgentHoverCard));
      for (final key in [
        'agent-card-state-for',
        'agent-card-conversation-for',
        'agent-card-process-for',
      ]) {
        expect(
          card.right - tester.getRect(find.byKey(ValueKey(key))).right,
          lessThan(24),
          reason: '$key stands at the right edge',
        );
      }
      expect(
        shown(tester).where((line) => line.contains('working')),
        hasLength(1),
        reason: 'the state stands on its own line, not beside the model',
      );
      expect(said('agent-card-where'), 'pid 4242 · ttys004');
      expect(
        shown(
          tester,
        ).where((line) => line.contains('of a core') && line.contains('pid')),
        isEmpty,
      );
      expect(said('agent-card-id'), '4b7e1c08');
      final name = tester.getRect(
        find.descendant(
          of: find.byType(AgentHoverCard),
          matching: find.text('solo'),
        ),
      );
      final id = tester.getRect(find.byKey(const ValueKey('agent-card-id')));
      expect(id.left, greaterThan(name.right));
      expect((id.center.dy - name.center.dy).abs(), lessThan(2));
      await tester.tap(find.byKey(const ValueKey('agent-card-id-copy')));
      await tester.pump();
      expect(copied, [conversation]);
    });

    /// A session whose conversation the helper does not know has no id to
    /// show, and the name has the line.
    testWidgets('no id, no room taken for one', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'solo')]),
      );
      await hover(tester, 'solo');

      expect(find.byKey(const ValueKey('agent-card-id')), findsNothing);
    });

    /// What the session is, all on one line: whose agent it is and which
    /// model it runs answer one question — what am I looking at — and they
    /// stood as two lines. The owner's word 2026-09-12, after he read the
    /// second line as an answer of its own. What it is doing went down to the
    /// lives with its time on 2026-11-09.
    testWidgets('what the session is stands on one line', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'solo',
              model: 'claude-haiku-4-5-20251001',
              modelSource: 'reported',
            ),
          ],
        ),
      );
      await hover(tester, 'solo');

      expect(
        shown(tester).any(
          (line) =>
              line.contains('Codex') &&
              line.contains('claude-haiku-4-5-20251001'),
        ),
        isTrue,
      );
    });

    /// Which login, beside the vendor it is a login to.
    testWidgets('the login stands on that line beside the vendor', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(vendor: 'claude', name: 'solo', accountSlot: 'c1'),
          ],
        ),
      );
      await hover(tester, 'solo');

      expect(
        shown(tester).any((line) => line.contains('Claude · account c1')),
        isTrue,
      );
    });

    /// A run that named its model settled the question, and the card says the
    /// word came from the session itself.
    testWidgets('a model the session named is marked as its own word', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'observer',
              model: 'claude-haiku-4-5-20251001',
              modelSource: 'reported',
            ),
          ],
        ),
      );
      await hover(tester, 'observer');

      expect(
        shown(
          tester,
        ).any((line) => line.contains('claude-haiku-4-5-20251001 (reported)')),
        isTrue,
      );
    });

    /// And a run that named none falls to the vendor's setting, which the card
    /// marks as the weaker claim it is: `/model` inside a session changes what it
    /// asks and leaves that setting alone.
    testWidgets('a model from the settings is marked as the default', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'solo',
              model: 'opus[1m]',
              modelSource: 'configured',
            ),
          ],
        ),
      );
      await hover(tester, 'solo');

      expect(
        shown(tester)
            .any((line) => line.contains('model opus[1m] (by default)')),
        isTrue,
      );
    });

    testWidgets('a session with no model to show says nothing about one', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'solo')]),
      );
      await hover(tester, 'solo');

      expect(shown(tester).every((line) => !line.contains('model')), isTrue);
    });

    /// The owner's question of 2026-10-28, «можно показывать в карточке, на
    /// какой версии cli работает сессия?»: the version right after the
    /// program's name.
    group('the version of its program', () {
      Future<List<String>> cardOf(
        WidgetTester tester,
        Map<String, Object?> snapshot,
        String name,
      ) async {
        await open(tester, snapshot: snapshot);
        await hover(tester, name);
        return shown(tester);
      }

      testWidgets('a session says which it runs', (tester) async {
        final lines = await cardOf(
          tester,
          snapshotJson(
            agents: [
              agentSessionJson(
                name: 'solo',
                vendor: 'claude',
                accountSlot: 'c2',
                cliVersion: '2.1.312',
              ),
            ],
          ),
          'solo',
        );

        expect(
          lines.any((line) => line.startsWith('Claude 2.1.312 · account c2')),
          isTrue,
        );
      });

      testWidgets('an unloaded one says which last ran it', (tester) async {
        final lines = await cardOf(
          tester,
          snapshotJson(
            unloadedSessions: [
              unloadedSessionJson(name: 'asleep', cliVersion: '2.1.309'),
            ],
          ),
          'asleep',
        );

        expect(
          lines.any((line) => line.startsWith('Claude 2.1.309 · ')),
          isTrue,
        );
      });

      testWidgets('none from the helper is none on the card', (tester) async {
        final lines = await cardOf(
          tester,
          snapshotJson(agents: [agentSessionJson(name: 'plain')]),
          'plain',
        );

        expect(lines, contains('Codex'));
      });
    });

    /// The case the line exists for: the owner saw rows he had not started and
    /// had to walk the process tree to find out whose they were.
    testWidgets('a session a program started names that program and its path', (
      tester,
    ) async {
      const script =
          '~/.claude/plugins/cache/thedotmack/claude-mem/13.12.4/scripts/'
          'worker-service.cjs';
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'observer-sessions-02',
              startedBy: 'program',
              parentName: 'bun',
              parentPath: script,
            ),
          ],
        ),
      );
      await hover(tester, 'observer-sessions-02');

      expect(
        shown(tester).any((line) => line.contains('started by bun')),
        isTrue,
      );
      expect(
        shown(tester).any((line) => line.contains('worker-service.cjs')),
        isTrue,
        reason: 'the path is the half that names the plugin',
      );
    });

    /// A plugin is named on the row, before the session's own word and in the
    /// yellow a process row names its session in: the owner took the observers
    /// of claude-mem for Claude's own work, by his word of 2026-10-19 — «я был
    /// уверен, что это сам claude их запускает. ... чтобы сразу было понятно,
    /// что это запускает сторонний плагин» — and the card answering it had to
    /// be opened first. A program that is no plugin leads with nothing.
    testWidgets('a session a plugin started leads its row with the plugin', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-a',
              name: 'observer-sessions',
              startedBy: 'program',
              parentName: 'bun',
              parentPlugin: 'claude-mem',
            ),
            agentSessionJson(
              id: 'session-b',
              name: 'nightly',
              startedBy: 'program',
              parentName: 'python3',
            ),
          ],
        ),
      );

      expect(_row('claude-mem: observer-sessions'), findsOneWidget);
      expect(_row('nightly'), findsOneWidget);
      final theme = Theme.of(tester.element(_row('nightly')));
      final coloured = <String, Color?>{};
      tester
          .widget<Text>(_row('claude-mem: observer-sessions'))
          .textSpan!
          .visitChildren((span) {
            if (span is TextSpan && (span.text ?? '').isNotEmpty) {
              coloured[span.text!] = span.style?.color;
            }
            return true;
          });
      expect(coloured['claude-mem:'], flaggedColour(theme));
      expect(coloured[' observer-sessions'], isNull);
    });

    /// And the card says it in words: a plugin, by its name, where it used to
    /// say the runtime the plugin runs on. The path stays under it.
    testWidgets('a session a plugin started is the plugin\'s in its card', (
      tester,
    ) async {
      const script =
          '~/.claude/plugins/cache/thedotmack/claude-mem/13.39.0/scripts/'
          'worker-service.cjs';
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'observer-sessions',
              startedBy: 'program',
              parentName: 'bun',
              parentPath: script,
              parentPlugin: 'claude-mem',
            ),
          ],
        ),
      );
      await hover(tester, 'claude-mem: observer-sessions');

      expect(
        shown(tester)
            .any((line) => line.contains('started by the plugin claude-mem')),
        isTrue,
      );
      expect(shown(tester).any((line) => line.contains('bun')), isFalse);
      expect(
        shown(tester).any((line) => line.contains('worker-service.cjs')),
        isTrue,
      );
    });

    /// A name the line is about wears the card's own yellow — the same one the
    /// card of a process gives the words of its session line — and the words
    /// around it are left plain. Three lines carry such a name: the model the
    /// session runs, the program that started it and the session it came out
    /// of. The owner's word 2026-09-12, a piece at a time as he saw them
    /// drawn. The session's name wears every session's lilac since
    /// 2026-11-06.
    testWidgets('the names the card is about wear its yellow', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'session-a',
              name: 'solo',
              model: 'opus[1m]',
              modelSource: 'configured',
              startedBy: 'program',
              parentName: 'bun',
              parentSessionName: 'arch',
            ),
          ],
          topConsumers: [
            topConsumerJson(
              programName: 'grep',
              cpuCores: 1.0,
              pid: 50941,
              sessionId: 'session-a',
              sessionName: 'solo',
            ),
          ],
        ),
      );

      Map<String, Color?> colouredIn(Type card) {
        final coloured = <String, Color?>{};
        for (final text in tester.widgetList<Text>(
          find.descendant(of: find.byType(card), matching: find.byType(Text)),
        )) {
          text.textSpan?.visitChildren((span) {
            if (span is TextSpan && (span.text ?? '').isNotEmpty) {
              coloured[span.text!] = span.style?.color;
            }
            return true;
          });
        }
        return coloured;
      }

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('solo: grep')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      // The colour the panel already draws that word in, taken from the card
      // that has had it since 2026-09-12 rather than written down twice.
      final yellow = colouredIn(ConsumerHoverCard)['yours'];
      expect(yellow, isNotNull, reason: 'the origin word sets the colour');

      await mouse.moveTo(tester.getCenter(_row('solo')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final coloured = colouredIn(AgentHoverCard);

      expect(coloured['opus[1m]'], yellow);
      expect(coloured['bun'], yellow);
      expect(
        coloured['arch'],
        defaultSectionPaint.words(
          Theme.of(tester.element(find.byType(AgentHoverCard))).brightness,
        ),
      );
      expect(
        coloured.entries
            .firstWhere((entry) => entry.key.contains('model'))
            .value,
        isNot(yellow),
        reason: 'the word around the name is not the answer',
      );
      expect(
        coloured.entries
            .firstWhere((entry) => entry.key.contains('started by'))
            .value,
        isNot(yellow),
      );
      expect(
        coloured.entries
            .firstWhere((entry) => entry.key.contains('the session'))
            .value,
        isNot(yellow),
      );
      // The name stands on its own, with nothing drawn around it: the owner
      // took the quotation marks off once the colour told the two apart.
      expect(coloured.keys.every((part) => !part.contains('\u201c')), isTrue);
    });

    /// Three things the card says about a session and three groups they fall
    /// into: what it is and what it runs, who started it, and the numbers. The
    /// owner asked for the air between them 2026-09-12.
    testWidgets('the model, the program and the numbers stand apart', (
      tester,
    ) async {
      const script =
          '~/.claude/plugins/cache/thedotmack/claude-mem/13.12.4/scripts/'
          'worker-service.cjs';
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'observer',
              model: 'claude-haiku-4-5-20251001',
              modelSource: 'reported',
              startedBy: 'program',
              parentName: 'bun',
              parentPath: script,
            ),
          ],
        ),
      );
      await hover(tester, 'observer');

      Rect lineWith(String text) => tester.getRect(
        find.descendant(
          of: find.byType(AgentHoverCard),
          matching: find.textContaining(text),
        ),
      );
      const gap = 6.0;

      // What it eats right under what it is, a fact of the same group: «строка
      // с процентом, памятью и кол-вом процессов пуст будет выше detail»
      // (the owner, 2026-11-09).
      expect(
        lineWith('of a core').top - lineWith('claude-haiku').bottom,
        closeTo(3, 0.5),
      );
      // And the process and its terminal under it, above the detail:
      // «подними pid и ttys выше detail» (2026-11-09).
      expect(
        tester.getRect(find.byKey(const ValueKey('agent-card-where'))).top -
            lineWith('of a core').bottom,
        closeTo(3, 0.5),
      );
      expect(
        lineWith('started by bun').top -
            tester
                .getRect(find.byKey(const ValueKey('agent-card-where')))
                .bottom,
        closeTo(gap, 0.5),
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('agent-card-state'))).top -
            lineWith('worker-service.cjs').bottom,
        closeTo(gap, 0.5),
      );
    });

    /// Three levels of air, by the owner's word 2026-09-12: none at all says the
    /// line belongs to the one above — a tail that wrapped, a path under its
    /// name — three points say a new fact, six a new group. With only two
    /// levels a wrapped tail and a new fact looked alike, and the owner read
    /// «модель» standing alone on a line as a fact of its own.
    testWidgets('a new fact stands closer than a new group', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'observer',
              model: 'claude-haiku-4-5-20251001',
              modelSource: 'reported',
              startedBy: 'program',
              parentName: 'bun',
              parentSessionName: 'arch',
            ),
          ],
        ),
      );
      await hover(tester, 'observer');

      Rect lineWith(String text) => tester.getRect(
        find.descendant(
          of: find.byType(AgentHoverCard),
          matching: find.textContaining(text),
        ),
      );

      // Two facts of one group: what started this session, and which session
      // it came out of.
      expect(
        lineWith('started from the session').top -
            lineWith('started by bun').bottom,
        closeTo(3, 0.5),
      );
      // The group they belong to stands twice as far from the one above it.
      expect(
        lineWith('started by bun').top -
            tester
                .getRect(find.byKey(const ValueKey('agent-card-where')))
                .bottom,
        closeTo(6, 0.5),
      );
      // And the numbers under what it is are facts of their own, a step
      // apart.
      expect(
        tester.getRect(find.byKey(const ValueKey('agent-card-where'))).top -
            lineWith('of a core').bottom,
        closeTo(3, 0.5),
      );
    });

    testWidgets('a session the owner started says nothing about a program', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'solo')]),
      );
      await hover(tester, 'solo');

      expect(
        shown(tester).every((line) => !line.contains('started by')),
        isTrue,
      );
    });

    /// The case the line exists for: the owner watched a session start another
    /// one and the card of the second said nothing about the first. Measured on
    /// the machine 2026-09-12 — a `codex` under the `claude` called `arch`. See
    /// `docs/records/2026-09-12-parent-session-line-design.md`.
    testWidgets('a session another one started names that session', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'tt2375-user-recon',
              ancestorTty: 'ttys006',
              parentSessionName: 'arch',
            ),
          ],
        ),
      );
      await hover(tester, 'tt2375-user-recon');

      expect(
        shown(tester).any((line) => line.contains('started from the session')),
        isTrue,
      );
      expect(shown(tester).any((line) => line.contains('arch')), isTrue);
    });

    /// It stands in the group about where the session came from, with the air
    /// above it that group has: what the session is and what it runs is one
    /// answer, who started it is another.
    testWidgets('the session it came out of stands in its own group', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'tt2375-user-recon',
              model: 'gpt-reserve',
              modelSource: 'reported',
              parentSessionName: 'arch',
            ),
          ],
        ),
      );
      await hover(tester, 'tt2375-user-recon');

      Rect lineWith(String text) => tester.getRect(
        _cardFacts(
          (line) =>
              (line.data ?? line.textSpan?.toPlainText() ?? '').contains(text),
        ),
      );

      expect(
        lineWith('the session').top - lineWith('pid ').bottom,
        closeTo(6.0, 0.5),
      );
    });

    testWidgets('a session no session started says nothing about one', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'solo')]),
      );
      await hover(tester, 'solo');

      expect(
        shown(tester).every((line) => !line.contains('the session')),
        isTrue,
      );
    });
  });

  group('a job the agent left behind', () {
    Map<String, Object?> holding({
      String id = 'j',
      String name = 'held',
      String? attention,
      String since = '2026-08-24T08:30:00.000Z',
      String? startedBy,
    }) => agentSessionJson(
      id: id,
      name: name,
      state: 'backgroundJob',
      stateSource: 'agentFile',
      backgroundSince: since,
      attention: attention,
      cpuCores: 0.02,
      startedBy: startedBy,
    );

    testWidgets('wears work going on rather than a call', (tester) async {
      await open(tester, snapshot: snapshotJson(agents: [holding()]));

      // The robot at work in the waiting sign's window, its lamp the working
      // robot's, by the owner's word of 2026-10-18; the cup at work before it,
      // a cezve on a burner before that, and a clock before that.
      final mark = tester.widget<AgentMark>(
        find.byKey(const Key('background-j')),
      );
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      expect(mark.sign, AgentSign.windowed);
      expect(mark.accent, markLamp(theme.brightness));

      // And says what it is under the pointer, in his language, the way every
      // other state does.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('held')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.textContaining('background job'), findsOneWidget);
    });

    /// How long it has held stood where the length of a turn stood, until the
    /// time came off every row on 2026-11-09; its load stays.
    testWidgets('says its load and not how long it has been held', (
      tester,
    ) async {
      await open(tester, snapshot: snapshotJson(agents: [holding()]));

      expect(find.textContaining('30 min'), findsNothing);
      expect(_load(tester, 'j'), '2%');
    });

    /// Before the patience is out the mark is there but quiet: a row that lit
    /// up for every background command is a light he learns to ignore.
    testWidgets('asks only once the helper says it has held long enough', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            holding(id: 'young', name: 'young'),
            holding(id: 'old', name: 'old', attention: 'unseen'),
          ],
        ),
      );

      final young = tester.widget<AgentMark>(
        find.byKey(const Key('background-young')),
      );
      final old = tester.widget<AgentMark>(
        find.byKey(const Key('background-old')),
      );
      expect(young.sign, AgentSign.windowed);
      // The calling one rings in its window, by the owner's word of
      // 2026-10-14: «призывающая фоновая задача - внутри пусть будет чашка
      // с волнами».
      expect(old.sign, AgentSign.windowedRinging);
      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      expect(young.accent, markLamp(theme.brightness));
      expect(old.accent, markRings(theme.brightness));
      expect(old.lamp, markLamp(theme.brightness));
      expect(
        young.color,
        isNot(equals(old.color)),
        reason: 'the young one is calling as loudly as the old one',
      );
    });

    /// And a row he stopped watching wears the bell he pressed instead, a step
    /// quieter than that row's own name, by his word of 2026-09-09. Such a row
    /// draws its name at the quiet step already, so a mark at the same step
    /// arrives as part of the name instead of as a mark on it.
    testWidgets('a job on a row he stopped watching gives way to the bell', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [holding(id: 'q', name: 'quiet')],
          settings: settingsJson(mutedSessions: ['q']),
        ),
      );

      final theme = Theme.of(tester.element(find.byType(CompactPanel)));
      expect(find.byKey(const Key('background-q')), findsNothing);
      final mark = tester
          .widget<AgentMark>(find.byKey(const Key('muted-q')))
          .color;

      expect(mark, quietedFurther(theme, theme.textTheme.bodySmall)?.color);
      expect(mark, isNot(_nameColour(tester, 'quiet')));
    });

    /// A job under a session a program started holds it for that program, and
    /// the clock says so at the weight of the small print: the same rule as the
    /// wait above, because the question behind both marks is whose move is next.
    testWidgets('a job a program is holding asks him for nothing', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            holding(
              id: 'p',
              name: 'observer-sessions',
              attention: 'unseen',
              startedBy: 'program',
            ),
          ],
        ),
      );

      final mark = tester.widget<AgentMark>(
        find.byKey(const Key('background-p')),
      );
      expect(mark.sign, AgentSign.windowed);
      expect(mark.color, markMoving(Brightness.light));
    });

    /// Asking or seen, it stands by its name, by the owner's word of
    /// 2026-10-19: «пусть все агенты сортируются по имени». It stood in one
    /// queue with the waits before, by when it began asking.
    testWidgets('stands by its name whether it asks or not', (tester) async {
      Map<String, Object?> agents({required String attention}) => snapshotJson(
        agents: [
          agentSessionJson(id: 'a', name: 'aaa', state: 'working'),
          holding(id: 'j', name: 'jjj', attention: attention),
          agentSessionJson(
            id: 'z',
            name: 'zzz',
            state: 'waitingInput',
            stateSource: 'hook',
            waitingSince: '2026-08-24T08:48:00.000Z',
            attention: 'unseen',
          ),
        ],
      );

      await open(tester, snapshot: agents(attention: 'unseen'));
      expect(_names(tester, {'aaa', 'jjj', 'zzz'}), ['aaa', 'jjj', 'zzz']);

      helper.publish(agents(attention: 'seen'));
      await tester.pumpAndSettle();
      expect(_names(tester, {'aaa', 'jjj', 'zzz'}), ['aaa', 'jjj', 'zzz']);
    });
  });

  /// A row is one click from its window and from nothing else. The block around
  /// it still opens the section; the row itself opens the window or opens
  /// nothing at all.
  group('a click on a session row', () {
    testWidgets('asks the host for the terminal the session is shown in', (
      tester,
    ) async {
      final host = _RecordingHost()..terminalFound = true;
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(name: 'kj', tty: 'ttys041')],
        ),
        host: host,
      );

      await tester.tap(find.text('kj'));
      await tester.pumpAndSettle();

      expect(host.activations, ['ttys041']);
      expect(host.sections, isEmpty);
    });

    /// A session started by another session has no terminal of its own, and its
    /// work goes on in the tab of the one that started it — measured on the live
    /// machine 2026-09-09, when the owner asked where the parent of
    /// `tt-2375-scopo-ladder` had gone. See
    /// `docs/records/2026-09-09-session-parent-navigation-design.md`.
    testWidgets('asks for the terminal it was started from when it has none', (
      tester,
    ) async {
      final host = _RecordingHost()..terminalFound = true;
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(name: 'kj', ancestorTty: 'ttys006')],
        ),
        host: host,
      );

      await tester.tap(find.text('kj'));
      await tester.pumpAndSettle();

      expect(host.activations, ['ttys006']);
      expect(host.sections, isEmpty);
    });

    /// The owner pressed one row and another session's window came forward.
    /// A snapshot lands every five seconds, and one that moves the row he
    /// pressed — a call answered did, while calls stood first; a name changed
    /// still does — hands the press, in rows kept only by position, to
    /// whatever session is standing there when the button comes up.
    testWidgets(
      'goes to the session he pressed, not to the one that moved under his pointer',
      (tester) async {
        final host = _RecordingHost()..terminalFound = true;
        Map<String, Object?> agents({required String name}) => snapshotJson(
          agents: [
            agentSessionJson(
              id: 'z',
              name: name,
              state: 'working',
              tty: 'ttys001',
            ),
            agentSessionJson(
              id: 'm',
              name: 'mmm',
              state: 'working',
              tty: 'ttys002',
            ),
          ],
        );
        await open(
          tester,
          snapshot: agents(name: 'aaa'),
          host: host,
        );
        expect(_names(tester, {'aaa', 'mmm'}), ['aaa', 'mmm']);

        final press = await tester.startGesture(
          tester.getCenter(find.text('aaa')),
        );
        await tester.pump(const Duration(milliseconds: 50));
        // Renamed: the row goes down the alphabet while the button is down.
        // Pumped by the frame, not settled: a press held through a settle is a
        // long press, and the tooltip would take it — that is not a click.
        helper.publish(agents(name: 'zzz'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(_names(tester, {'mmm', 'zzz'}), ['mmm', 'zzz']);
        await press.up();
        await tester.pumpAndSettle();

        expect(host.activations, ['ttys001']);
      },
    );

    /// The other half of the same complaint: the list moved in the moment
    /// between his eye choosing a row and his hand reaching it. A wait he just
    /// answered went back to work within seconds and stepped down, while calls
    /// stood first, and the order held still while the pointer was over the
    /// block. Since 2026-10-19 the name alone places a row, and what moves one
    /// is a name changed, a session come or a session gone — rare enough that
    /// on 2026-11-09 the owner took the hold away: «убирай заморозку». The
    /// rows under the pointer are live.
    group('the rows are live under the pointer', () {
      Map<String, Object?> agents({
        String name = 'aaa',
        bool withNewcomer = false,
      }) => snapshotJson(
        agents: [
          agentSessionJson(id: 'z', name: name, state: 'working'),
          agentSessionJson(id: 'm', name: 'mmm', state: 'working'),
          if (withNewcomer)
            agentSessionJson(id: 'b', name: 'bbb', state: 'working'),
        ],
      );

      Future<TestGesture> mouseOver(WidgetTester tester, Finder what) async {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(what));
        await tester.pump();
        return mouse;
      }

      testWidgets('a renamed row takes its place at once', (tester) async {
        await open(tester, snapshot: agents());
        expect(_names(tester, {'aaa', 'mmm'}), ['aaa', 'mmm']);
        await mouseOver(tester, find.text('aaa'));

        helper.publish(agents(name: 'zzz'));
        await tester.pump();
        await tester.pump();

        expect(_names(tester, {'mmm', 'zzz'}), ['mmm', 'zzz']);
      });

      /// And the buttons that were about to be pressed on it go with it.
      testWidgets('a session that ends under the pointer leaves at once', (
        tester,
      ) async {
        await open(tester, withCentre: true, snapshot: agents());
        await mouseOver(tester, find.text('mmm'));
        // The buttons are in the card, which opens once the pointer rests.
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('row-tracking-m')), findsOneWidget);

        helper.publish(
          snapshotJson(
            agents: [agentSessionJson(id: 'z', name: 'aaa', state: 'working')],
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(_names(tester, {'aaa', 'mmm'}), ['aaa']);
        expect(find.byKey(const Key('row-tracking-m')), findsNothing);
      });

      /// No frost on the block: it holds nothing.
      testWidgets('the block wears no frost under the pointer', (tester) async {
        await open(tester, snapshot: agents());
        await mouseOver(tester, find.text('aaa'));
        await tester.pump();

        expect(_held, findsNothing);
      });

      testWidgets('a session that appears under the pointer takes its place '
          'by its name', (tester) async {
        await open(tester, snapshot: agents());
        await mouseOver(tester, find.text('aaa'));

        helper.publish(agents(withNewcomer: true));
        await tester.pump();
        await tester.pump();

        expect(_names(tester, {'aaa', 'bbb', 'mmm'}), ['aaa', 'bbb', 'mmm']);
      });

      /// What the hold cost the headings, and what that cost the owner twice
      /// on 2026-09-22: a group standing in two runs.
      ///
      /// While the pointer held the list a session that arrived waited at the
      /// end — even when its kind already had a run higher up. A heading
      /// written at every change of group was then written twice, and two
      /// siblings under one key take the whole panel down with «Duplicate keys
      /// found»: he saw a red screen and then an empty window, and nothing was
      /// left in any log to say why. The hold is gone; the shape stays here.
      testWidgets('a kind that arrives in two runs keeps one heading', (
        tester,
      ) async {
        Map<String, Object?> withMore({required bool second}) => snapshotJson(
          agents: [
            agentSessionJson(id: 'm', name: 'hushed', state: 'working'),
            agentSessionJson(
              id: 'p',
              name: 'observer-sessions-e2',
              state: 'working',
              startedBy: 'program',
            ),
            if (second) ...[
              agentSessionJson(
                id: 'p2',
                name: 'observer-sessions-f3',
                state: 'working',
                startedBy: 'program',
              ),
              agentSessionJson(id: 'm2', name: 'hushed-too', state: 'working'),
            ],
          ],
          settings: settingsJson(mutedSessions: second ? ['m', 'm2'] : ['m']),
        );
        final names = {
          'hushed',
          'hushed-too',
          'observer-sessions-e2',
          'observer-sessions-f3',
        };

        await open(tester, snapshot: withMore(second: false));
        expect(_headings(tester), ['Service']);
        await mouseOver(tester, find.text('observer-sessions-e2'));

        helper.publish(withMore(second: true));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        // One heading for one kind, and it says how many it holds.
        expect(_headings(tester), ['Service']);
        expect(_names(tester, names), [
          'hushed',
          'hushed-too',
          'observer-sessions-e2',
          'observer-sessions-f3',
        ]);
      });

      /// His own press on a row: he stops watching it and it stays where its
      /// name puts it, by his word of 2026-10-19, «не выноси ...
      /// неотслеживаемые отдельно». It went to the end of his own work before,
      /// at once, by his word of 2026-09-27.
      testWidgets('a session he stops watching keeps its place by its name', (
        tester,
      ) async {
        helper.reply('set_session_tracking', {});
        Map<String, Object?> sessions({required bool pressed}) => snapshotJson(
          agents: [
            agentSessionJson(id: 'z', name: 'zzz', state: 'working'),
            agentSessionJson(id: 'a', name: 'aaa', state: 'working'),
            agentSessionJson(id: 'b', name: 'bbb', state: 'working'),
            agentSessionJson(
              id: 'p',
              name: 'observer-sessions-e2',
              state: 'working',
              startedBy: 'program',
            ),
          ],
          settings: settingsJson(mutedSessions: pressed ? ['a'] : []),
        );
        final names = {'zzz', 'aaa', 'bbb', 'observer-sessions-e2'};
        const order = ['aaa', 'bbb', 'zzz', 'observer-sessions-e2'];

        await open(
          tester,
          withCentre: true,
          snapshot: sessions(pressed: false),
        );
        expect(_names(tester, names), order);
        await mouseOver(tester, find.text('aaa'));
        // The buttons are in the card, which opens once the pointer rests.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const Key('row-tracking-a')));
        await tester.pump();
        expect(
          helper.requests
              .lastWhere((request) => request.type == 'set_session_tracking')
              .payload,
          {'session_id': 'a', 'muted': true},
        );

        helper.publish(sessions(pressed: true));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_names(tester, names), order);
        expect(_headings(tester), ['Service']);
      });

      /// And what it started stays with it: the place is the family's.
      testWidgets('and one he watches again, and its family with it', (
        tester,
      ) async {
        helper.reply('set_session_tracking', {});
        Map<String, Object?> sessions({required bool muted}) => snapshotJson(
          agents: [
            agentSessionJson(id: 'a', name: 'aaa', state: 'working'),
            agentSessionJson(
              id: 'k',
              name: 'kid',
              state: 'working',
              parentSessionId: 'a',
            ),
            agentSessionJson(id: 'b', name: 'bbb', state: 'working'),
          ],
          settings: settingsJson(mutedSessions: muted ? ['a'] : []),
        );
        final names = {'aaa', '› kid', 'bbb'};

        await open(tester, withCentre: true, snapshot: sessions(muted: true));
        expect(_names(tester, names), ['aaa', '› kid', 'bbb']);
        await mouseOver(tester, find.text('aaa'));
        // The buttons are in the card, which opens once the pointer rests.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const Key('row-tracking-a')));
        await tester.pump();

        helper.publish(sessions(muted: false));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_names(tester, names), ['aaa', '› kid', 'bbb']);
        expect(_headings(tester), isEmpty);
      });

      /// The other button on the row: a call he marks seen keeps its place
      /// too, as it would with no pointer over the block. It stepped down
      /// from the queue of calls before.
      testWidgets('a call he marks seen keeps its place', (tester) async {
        helper.reply('acknowledge_session', {'changed': true});
        Map<String, Object?> sessions({required bool seen}) => snapshotJson(
          agents: [
            agentSessionJson(
              id: 'y',
              name: 'yyy',
              state: 'waitingInput',
              stateSource: 'hook',
              waitingSince: '2026-08-24T08:40:00.000Z',
              attention: seen ? 'seen' : 'unseen',
            ),
            agentSessionJson(
              id: 'z',
              name: 'zzz',
              state: 'waitingInput',
              stateSource: 'hook',
              waitingSince: '2026-08-24T08:48:00.000Z',
              attention: 'unseen',
            ),
            agentSessionJson(id: 'a', name: 'aaa', state: 'working'),
          ],
        );
        final names = {'yyy', 'zzz', 'aaa'};

        await open(tester, withCentre: true, snapshot: sessions(seen: false));
        expect(_names(tester, names), ['aaa', 'yyy', 'zzz']);
        await mouseOver(tester, find.text('yyy'));
        // The buttons are in the card, which opens once the pointer rests.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const Key('row-seen-y')));
        await tester.pump();

        helper.publish(sessions(seen: true));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_names(tester, names), ['aaa', 'yyy', 'zzz']);
      });
    });

    /// The window could not be brought forward — a closed tab, a terminal this
    /// build cannot talk to — and nothing opens in its place. The dashboard is
    /// not where the press was going: the owner's word 2026-09-12.
    testWidgets('opens nothing when the host found no window', (tester) async {
      final host = _RecordingHost()..terminalFound = false;
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(name: 'kj', tty: 'ttys041')],
        ),
        host: host,
      );

      await tester.tap(find.text('kj'));
      await tester.pumpAndSettle();

      expect(host.activations, ['ttys041']);
      expect(host.sections, isEmpty);
    });

    /// A session with no terminal has no window to be taken to, and the host is
    /// not asked at all: the observer sessions of a plugin are the whole of
    /// this case on the owner's machine.
    testWidgets('opens nothing at all for a session with no terminal', (
      tester,
    ) async {
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshotJson(agents: [agentSessionJson(name: 'kj')]),
        host: host,
      );

      await tester.tap(find.text('kj'));
      await tester.pumpAndSettle();

      expect(host.activations, isEmpty);
      expect(host.consoles, isEmpty);
      expect(host.sections, isEmpty);
    });

    /// A conversation of Claude Code in the background that no terminal
    /// shows: the robot ghost by its name, and a press opens it in the app's
    /// own console by its job. See
    /// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
    testWidgets('opens a background conversation with no tab in the console', (
      tester,
    ) async {
      final host = _RecordingHost()..terminalFound = true;
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(name: 'kj', vendor: 'claude', jobId: '975e0f1b'),
          ],
        ),
        host: host,
      );

      await tester.tap(find.text('kj'));
      await tester.pumpAndSettle();

      expect(host.consoles, ['975e0f1b']);
      expect(host.activations, isEmpty);
      expect(host.sections, isEmpty);
    });

    /// A session the owner stops watching leaves the console with it, when
    /// the console is where it is: their word of 2026-10-15. The host is told
    /// the row's own terminal and closes only the window showing it.
    testWidgets('closes the console of a session the owner stops watching', (
      tester,
    ) async {
      helper.reply('set_session_tracking', {});
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'a',
              name: 'kj',
              vendor: 'claude',
              tty: 'ttys012',
              jobId: '975e0f1b',
            ),
          ],
        ),
        host: host,
        withCentre: true,
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-tracking-a')));
      await tester.pump();

      expect(
        helper.requests
            .lastWhere((request) => request.type == 'set_session_tracking')
            .payload,
        {'session_id': 'a', 'muted': true},
      );
      expect(host.closedConsoles, ['ttys012']);
      expect(host.closedProjects, [isNull], reason: 'a row with no folder');
      expect(host.activations, isEmpty, reason: 'the press was not on the row');
    });

    /// The console that goes leaves the page of the session's project in the
    /// centre (task 299): the main checkout of a worktree, else the folder;
    /// none for the home folder.
    test('the project a session not watched leaves its page of', () {
      AgentSession row({String? cwd, String? project}) => AgentSession.fromJson(
        agentSessionJson(id: 'a', cwd: cwd, project: project),
      );
      expect(SessionPresses.projectOf(row(cwd: '~/dev/kj')), '~/dev/kj');
      expect(
        SessionPresses.projectOf(
          row(cwd: '~/dev/kj/.claude/worktrees/x', project: '~/dev/kj'),
        ),
        '~/dev/kj',
      );
      expect(SessionPresses.projectOf(row(cwd: '~')), isNull);
      expect(SessionPresses.projectOf(row(cwd: '~/')), isNull);
      expect(SessionPresses.projectOf(row(cwd: '  ')), isNull);
      expect(SessionPresses.projectOf(row()), isNull);
    });

    testWidgets('stopping to watch a worktree session leaves its project', (
      tester,
    ) async {
      helper.reply('set_session_tracking', {});
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'a',
              name: 'kj',
              vendor: 'claude',
              tty: 'ttys012',
              jobId: '975e0f1b',
              cwd: '~/dev/kj/.claude/worktrees/x',
              project: '~/dev/kj',
            ),
          ],
        ),
        host: host,
        withCentre: true,
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-tracking-a')));
      await tester.pump();

      expect(host.closedConsoles, ['ttys012']);
      expect(host.closedProjects, ['~/dev/kj']);
    });

    /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и только
    /// потом подтверждать (или отвергать)».
    testWidgets('a silence shows on its button before the helper answers', (
      tester,
    ) async {
      helper.hold('set_session_tracking');
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(id: 'a', name: 'kj', vendor: 'claude')],
        ),
        withCentre: true,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(_signIn(tester, 'row-tracking-a'), AgentSign.unwatched);

      await tester.tap(find.byKey(const Key('row-tracking-a')));
      await tester.pumpAndSettle();

      expect(
        helper.requests.where(
          (request) => request.type == 'set_session_tracking',
        ),
        hasLength(1),
      );
      // Not answered yet: the button already offers to watch it again.
      expect(_signIn(tester, 'row-tracking-a'), AgentSign.cup);
      helper.letGo('set_session_tracking');
      await tester.pumpAndSettle();
    });

    testWidgets('a row seen stops calling before the helper answers', (
      tester,
    ) async {
      helper.hold('acknowledge_session');
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'a',
              name: 'kj',
              vendor: 'claude',
              state: 'waitingInput',
              waitingSince: '2026-08-24T08:30:00.000Z',
              attention: 'unseen',
            ),
          ],
        ),
        withCentre: true,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('row-seen-a')));
      await tester.pumpAndSettle();

      expect(
        helper.requests.where(
          (request) => request.type == 'acknowledge_session',
        ),
        hasLength(1),
      );
      // Not answered yet: the row no longer asks to be seen.
      expect(find.byKey(const Key('row-seen-a')), findsNothing);
      helper.letGo('acknowledge_session');
      await tester.pumpAndSettle();
    });

    /// Stopping watching closes the console, and with it the bottom terminal
    /// and what runs in it: the owner is asked first, as at Cmd-Q.
    testWidgets('stopping watching a session whose terminal runs a command '
        'asks first', (tester) async {
      helper.reply('set_session_tracking', {});
      final host = _RecordingHost()..busy['ttys012'] = ['flutter'];
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'a',
              name: 'kj',
              vendor: 'claude',
              tty: 'ttys012',
              jobId: '975e0f1b',
            ),
          ],
        ),
        host: host,
        withCentre: true,
      );
      Iterable<Object?> tracking() => helper.requests
          .where((request) => request.type == 'set_session_tracking')
          .map((request) => request.payload);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-tracking-a')));
      await tester.pumpAndSettle();

      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text('Stop watching kj?')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('A command is running: kj — flutter.'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: dialog, matching: find.text('Cancel')),
      );
      await tester.pumpAndSettle();

      expect(tracking(), isEmpty);
      expect(host.closedConsoles, isEmpty);

      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-tracking-a')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: dialog, matching: find.text('Stop watching')),
      );
      await tester.pumpAndSettle();

      expect(tracking(), [
        {'session_id': 'a', 'muted': true},
      ]);
      expect(host.closedConsoles, ['ttys012']);
    });

    /// Watching again closes nothing; nor does silencing a session whose tab
    /// is only its ancestor's, the session the console may be showing.
    testWidgets('closes no console for a tab that is not the session\'s', (
      tester,
    ) async {
      helper.reply('set_session_tracking', {});
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'c',
              name: 'child',
              vendor: 'claude',
              ancestorTty: 'ttys012',
            ),
            agentSessionJson(
              id: 'q',
              name: 'quiet',
              vendor: 'claude',
              tty: 'ttys013',
            ),
          ],
          settings: settingsJson(mutedSessions: ['q']),
        ),
        host: host,
        withCentre: true,
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('child')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-tracking-c')));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(_row('quiet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-tracking-q')));
      await tester.pump();

      expect(
        helper.requests
            .where((request) => request.type == 'set_session_tracking')
            .map((request) => request.payload),
        [
          {'session_id': 'c', 'muted': true},
          {'session_id': 'q', 'muted': false},
        ],
      );
      expect(host.closedConsoles, isEmpty);
      expect(host.consoles, isEmpty, reason: 'a session with no job');
      expect(host.activations, isEmpty, reason: 'a session with no job');
    });

    /// Watching a background conversation again brings it back as a press on
    /// its row does — the owner on 2026-10-17: «"отслеживать" не показывает
    /// консоль. а надо».
    testWidgets('opens the console of a conversation watched again', (
      tester,
    ) async {
      helper.reply('set_session_tracking', {});
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'a',
              name: 'kj',
              vendor: 'claude',
              jobId: '975e0f1b',
            ),
          ],
          settings: settingsJson(mutedSessions: ['a']),
        ),
        host: host,
        withCentre: true,
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('kj')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('row-tracking-a')));
      await tester.pump();

      expect(
        helper.requests
            .lastWhere((request) => request.type == 'set_session_tracking')
            .payload,
        {'session_id': 'a', 'muted': false},
      );
      expect(host.consoles, ['975e0f1b']);
      expect(host.closedConsoles, isEmpty);
    });

    /// A tab that shows the conversation is where the owner asked to be, and
    /// the console is not opened beside it.
    testWidgets('takes a background conversation with a tab to the tab', (
      tester,
    ) async {
      final host = _RecordingHost()..terminalFound = true;
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'kj',
              vendor: 'claude',
              tty: 'ttys009',
              jobId: '975e0f1b',
            ),
          ],
        ),
        host: host,
      );

      await tester.tap(find.text('kj'));
      await tester.pumpAndSettle();

      expect(host.activations, ['ttys009']);
      expect(host.consoles, isEmpty);
    });

    /// What a program started has no ghost and no console of its own to miss,
    /// and a press on it opens nothing, job or not.
    testWidgets('opens no console for a job a program started', (tester) async {
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              name: 'kj',
              vendor: 'claude',
              startedBy: 'program',
              jobId: '975e0f1b',
            ),
          ],
        ),
        host: host,
      );

      await tester.tap(find.text('kj'));
      await tester.pumpAndSettle();

      expect(host.consoles, isEmpty);
      expect(host.activations, isEmpty);
    });

    /// The owner pressed a row and the whole block lit up, and could not tell
    /// whether he had hit the row. What lights up is what was hit: the row is
    /// its own ink, and the heading is another, and neither contains the other.
    testWidgets('a press lights the row it lands on, not the block', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(name: 'kj', tty: 'ttys041')],
        ),
        host: _RecordingHost(),
      );

      final rowInk = find
          .ancestor(of: find.text('kj'), matching: find.byType(InkWell))
          .first;
      final headingInk = find
          .ancestor(of: find.text('Agents'), matching: find.byType(InkWell))
          .first;
      expect(rowInk, findsOneWidget);
      expect(headingInk, findsOneWidget);
      expect(
        find.descendant(of: rowInk, matching: find.text('Agents')),
        findsNothing,
        reason: 'the ink under a row must not reach the heading',
      );
      expect(
        find.descendant(of: headingInk, matching: find.text('kj')),
        findsNothing,
        reason: 'the ink under the heading must not reach the rows',
      );
    });

    testWidgets('the agents heading has no button action', (tester) async {
      final host = _RecordingHost();
      await open(
        tester,
        snapshot: snapshotJson(
          agents: [agentSessionJson(name: 'kj', tty: 'ttys041')],
        ),
        host: host,
      );

      await tester.tap(find.text('Agents'));
      await tester.pumpAndSettle();

      expect(host.activations, isEmpty);
      expect(host.sections, isEmpty);
      final headingInk = tester.widget<InkWell>(
        find
            .ancestor(of: find.text('Agents'), matching: find.byType(InkWell))
            .first,
      );
      expect(headingInk.onTap, isNull);
    });
  });

  testWidgets('clicking a block asks the host for its section', (tester) async {
    final asked = _RecordingHost();
    tester.view.physicalSize = const Size(280, 880);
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
    await tester.pumpWidget(PanelApp(controller: controller, host: asked));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();

    // The incidents open by the line saying there are none, not by their
    // heading: see «the incidents block».
    expect(find.byKey(const Key('opens-alerts')), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byType(IncidentsBlock),
        matching: find.byKey(const ValueKey('block-empty')),
      ),
    );
    await tester.pumpAndSettle();

    expect(asked.sections, [DashboardSection.alerts]);
    expect(asked.anchors, [
      null,
    ], reason: 'alerts is a page, not a place in one');
    expect(asked.incidents, [null]);

    // Processes stay in the panel; a chart still opens its place in the overview.
    await tester.tap(find.text('Processes'));
    await tester.pumpAndSettle();
    expect(asked.sections, [
      DashboardSection.alerts,
    ], reason: 'processes live only in the panel');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('opens-memory')));
    await tester.pumpAndSettle();

    expect(asked.sections, [
      DashboardSection.alerts,
      DashboardSection.overview,
    ]);
    expect(asked.anchors, [null, DashboardAnchor.memory]);
  });

  /// The card of a phone, which is where the address went when the row was cut
  /// to a name, a link and a button. The whole seam in one case: the block says
  /// which phone the pointer is on, the panel finds it in the newest answer and
  /// draws the card over the list.
  testWidgets('a phone under the pointer gets a card with its address', (
    tester,
  ) async {
    helper.reply('describe_adb', {
      'server': {'live': true, 'version': 41},
      'devices': [
        {
          'serial': '192.168.14.184:5555',
          'state': 'device',
          'link': 'network',
          'model': 'SM_A556E',
          'address': '192.168.14.184:5555',
        },
      ],
      'remembered': <Object?>[],
    });
    await open(
      tester,
      snapshot: snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            {'id': 'devices', 'shown': true},
            for (final id in ['sleep', 'alerts', 'processes', 'agents'])
              {'id': id, 'shown': false},
            for (var i = 1; i <= 6; i++)
              {
                'id': 'charts$i',
                'shown': false,
                'charts': {'left': 'processor', 'right': null},
              },
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_row('SM_A556E')));
    // The first card waits a quarter of a second, so a pointer crossing the
    // list on its way somewhere else lights nothing.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final card = find.byType(DeviceHoverCard);
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('192.168.14.184:5555')),
      findsOneWidget,
      reason: 'the address is what the row gave up and the card took',
    );
    expect(
      find.descendant(of: card, matching: find.text('on Wi-Fi · ready')),
      findsOneWidget,
    );
  });

  /// By the owner's word of 2026-09-24: a refusal, once read, goes by his hand.
  /// The whole way through — the press, the sentence under the row, the cross
  /// on it, and nothing left of it after.
  testWidgets('a refusal read in the panel is taken away by its cross', (
    tester,
  ) async {
    helper.reply('describe_adb', {
      'server': {'live': true, 'version': 41},
      'devices': <Object?>[],
      'remembered': [
        {
          'serial': 'RZCXC0LYZ8Y',
          'model': 'SM_A556E',
          'address': '192.168.15.157:5555',
          'remembered_at': fixedCapturedAt,
        },
      ],
    });
    helper.refuse(
      'connect_device_at_address',
      code: 'adb_phone_unreachable',
      message: 'Nothing on the network answers at that address.',
    );
    await open(
      tester,
      withCentre: true,
      snapshot: snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            {'id': 'devices', 'shown': true},
            for (final id in ['sleep', 'alerts', 'processes', 'agents'])
              {'id': id, 'shown': false},
            for (var i = 1; i <= 6; i++)
              {
                'id': 'charts$i',
                'shown': false,
                'charts': {'left': 'processor', 'right': null},
              },
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The row's buttons are in its card, which opens beside the row once the
    // pointer rests on it; the cross the case presses next stays on the row.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_row('SM_A556E')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(DeviceHoverCard),
        matching: find.byKey(const Key('adb-again-192.168.15.157:5555')),
      ),
    );
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    const sentence = ValueKey('adb-problem-192.168.15.157:5555');
    const cross = Key('adb-problem-dismiss-192.168.15.157:5555');
    expect(find.byKey(sentence), findsOneWidget);

    await tester.tap(find.byKey(cross));
    await tester.pumpAndSettle();

    expect(find.byKey(sentence), findsNothing);
    expect(find.byKey(cross), findsNothing);
    expect(
      helper.requests.where((r) => r.type == 'connect_device_at_address'),
      hasLength(1),
      reason: 'taking the sentence away asks adb nothing',
    );
  });

  /// The other half of that seam: the press the owner makes here changes the
  /// list he is pressing in. He disconnects the phone, adb stops listing it two
  /// seconds later, and his pointer has not moved. The row goes at once, by the
  /// owner's word of 2026-12-14 (task 151), and the card goes with it rather
  /// than stand over the row that took its place or go on describing a phone
  /// that is not there.
  testWidgets('a phone that leaves under the pointer takes its row and card', (
    tester,
  ) async {
    Map<String, Object?> adb({required bool listed}) => {
      'server': {'live': true, 'version': 41},
      'devices': [
        if (listed)
          {
            'serial': '192.168.14.184:5555',
            'state': 'device',
            'link': 'network',
            'model': 'SM_A556E',
            'address': '192.168.14.184:5555',
          },
      ],
      'remembered': <Object?>[],
    };
    helper.replyInTurn('describe_adb', [adb(listed: true), adb(listed: false)]);
    helper.reply('describe_adb', adb(listed: false));
    helper.reply('disconnect_device', const {});
    await open(
      tester,
      withCentre: true,
      snapshot: snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            {'id': 'devices', 'shown': true},
            for (final id in ['sleep', 'alerts', 'processes', 'agents'])
              {'id': id, 'shown': false},
            for (var i = 1; i <= 6; i++)
              {
                'id': 'charts$i',
                'shown': false,
                'charts': {'left': 'processor', 'right': null},
              },
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_row('SM_A556E')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(DeviceHoverCard), findsOneWidget);

    // The press itself, which is what takes the phone out of the list — and the
    // pointer stays exactly where it was, because a hand does not move for a
    // press. The press is in the row's card.
    await tester.tap(
      find.descendant(
        of: find.byType(DeviceHoverCard),
        matching: find.byKey(const Key('adb-off-192.168.14.184:5555')),
      ),
    );
    // Frame by frame, until the card is closed: in none of them, the frame
    // that drew the block without the row included, does the card say
    // anything of a phone that has gone — it closes rather than flash it.
    for (var frame = 0; frame < 200; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('gone'), findsNothing, reason: 'frame $frame');
      if (find.byType(DeviceHoverCard).evaluate().isEmpty) break;
    }
    await tester.pumpAndSettle();

    expect(_row('SM_A556E'), findsNothing);
    expect(find.text('No devices'), findsOneWidget);
    // The row left the tree without a word to the pointer: the block closes
    // the panel's card, and no button of it is left to press.
    expect(find.byType(DeviceHoverCard), findsNothing);
    expect(find.byKey(const Key('adb-off-192.168.14.184:5555')), findsNothing);
  });

  /// The buttons of a phone left its row for its card, and what they say
  /// changes while the card is open: a press under way rests them. The block
  /// says so, and the card is drawn again — without the pointer having moved
  /// anywhere.
  group('the buttons of a phone in its card', () {
    final card = find.byType(DeviceHoverCard);
    const toWifi = Key('adb-to-wifi-RZCX61HDS1H');

    Future<void> openWithPhone(WidgetTester tester) async {
      helper.reply('describe_adb', {
        'server': {'live': true, 'version': 41},
        'devices': [
          {
            'serial': 'RZCX61HDS1H',
            'state': 'device',
            'link': 'usb',
            'model': 'SM_A556E',
          },
        ],
        'remembered': <Object?>[],
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              {'id': 'devices', 'shown': true},
              for (final id in ['sleep', 'alerts', 'processes', 'agents'])
                {'id': id, 'shown': false},
              for (var i = 1; i <= 6; i++)
                {
                  'id': 'charts$i',
                  'shown': false,
                  'charts': {'left': 'processor', 'right': null},
                },
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// Rests the pointer on the phone's row until its card opens.
    Future<TestGesture> cardOver(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('SM_A556E')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    Finder inCard(Key button) =>
        find.descendant(of: card, matching: find.byKey(button));

    VoidCallback? pressOf(WidgetTester tester, Key button) => tester
        .widget<InkWell>(
          find.descendant(of: inCard(button), matching: find.byType(InkWell)),
        )
        .onTap;

    testWidgets("a press in a phone's card rests its button there", (
      tester,
    ) async {
      await openWithPhone(tester);
      await cardOver(tester);
      helper.hold('connect_device_over_wifi');

      expect(pressOf(tester, toWifi), isNotNull);
      await tester.tap(inCard(toWifi));
      await tester.pump();
      expect(card, findsOneWidget);
      expect(
        pressOf(tester, toWifi),
        isNull,
        reason: 'the card is drawn again where the press was',
      );

      helper.letGo('connect_device_over_wifi');
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(pressOf(tester, toWifi), isNotNull);
    });

    /// A card drawn again is not the pointer coming back to its row. Left for
    /// the centre, the card goes once the pointer's event is over, whatever
    /// the block says about its buttons in between.
    testWidgets('a card drawn again after the pointer left it still closes', (
      tester,
    ) async {
      await openWithPhone(tester);
      final mouse = await cardOver(tester);
      await mouse.moveTo(
        Offset(
          tester.getRect(card).left + 20,
          tester.getCenter(_row('SM_A556E')).dy,
        ),
      );
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);

      await mouse.moveTo(const Offset(1000, 600));
      // Before the close the move set off has fired: what a press's answer
      // would do just then.
      tester.widget<DevicesBlock>(find.byType(DevicesBlock)).onCardChanged!();
      await tester.pump(Duration.zero);
      await tester.pumpAndSettle();

      expect(card, findsNothing);
    });
  });

  /// The lease seam in one case: the snapshot's leases reach the block and
  /// both kinds of card, a press in a card reaches the helper by the phone's
  /// own name, and the press rests from the tap until the snapshot after its
  /// answer — so a second tap on Release in the meantime sends nothing. See
  /// `docs/records/2026-11-04-device-lease-design.md`, «Панель».
  testWidgets('a phone lease goes from the snapshot to the card and back', (
    tester,
  ) async {
    const udid = '00008110-001600DE0E0B801E';
    final android = {
      'device': 'RZCX61HDS1H',
      'platform': 'android',
      'holder': {
        'kind': 'session',
        'vendor': 'codex',
        'name': 'TT-2356 team_logger',
        'live': false,
      },
      'until': '2026-11-04T23:10:00Z',
      'apps': ['com.example.app'],
      'waiting': <Object?>[],
    };
    final iPhone = {
      'device': udid,
      'platform': 'ios',
      'holder': {'kind': 'owner'},
      'until': '2026-11-04T23:10:00Z',
      'apps': <Object?>[],
      'waiting': <Object?>[],
    };
    Map<String, Object?> withLeases(List<Object?> leases) => snapshotJson(
      settings: settingsJson(
        compactBlocks: [
          {'id': 'devices', 'shown': true},
          for (final id in ['sleep', 'alerts', 'processes', 'agents'])
            {'id': id, 'shown': false},
          for (var i = 1; i <= 6; i++)
            {
              'id': 'charts$i',
              'shown': false,
              'charts': {'left': 'processor', 'right': null},
            },
        ],
      ),
    )..['device_leases'] = leases;
    helper
      ..reply('describe_adb', {
        'server': {'live': true, 'version': 41},
        'devices': [
          {
            'serial': 'RZCX61HDS1H',
            'state': 'device',
            'link': 'usb',
            'model': 'SM_A556E',
          },
        ],
        'remembered': <Object?>[],
      })
      ..reply('describe_ios', {
        'devices': <Object?>[],
        'remembered': [
          {'udid': udid, 'name': 'iPhone (nashol)'},
        ],
      })
      ..reply('drop_device_lease', {
        'result': 'dropped',
        'device': 'RZCX61HDS1H',
      })
      ..reply('set_device_lease', {'result': 'taken', 'device': udid});
    await open(
      tester,
      withCentre: true,
      snapshot: withLeases([android, iPhone]),
    );
    await tester.pumpAndSettle();

    final block = tester.widget<DevicesBlock>(find.byType(DevicesBlock));
    expect(block.leases.keys, unorderedEquals(['RZCX61HDS1H', udid]));
    expect(find.byKey(const Key('lease-sign-RZCX61HDS1H')), findsOneWidget);
    expect(find.byKey(Key('lease-sign-${iosRowKey(udid)}')), findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    Future<void> cardOver(String name) async {
      await mouse.moveTo(tester.getCenter(_row(name)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    await cardOver('iPhone (nashol)');
    final iosCard = find.byType(IosDeviceHoverCard);
    expect(tester.widget<IosDeviceHoverCard>(iosCard).lease?.device, udid);
    expect(
      find.descendant(of: iosCard, matching: find.byType(LeaseFacts)),
      findsOneWidget,
    );

    await cardOver('SM_A556E');
    final card = find.byType(DeviceHoverCard);
    expect(tester.widget<DeviceHoverCard>(card).lease?.device, 'RZCX61HDS1H');
    expect(
      find.descendant(of: card, matching: find.byType(LeaseFacts)),
      findsOneWidget,
    );

    helper.hold('drop_device_lease');
    final release = find.descendant(
      of: card,
      matching: find.byKey(const Key('lease-drop-RZCX61HDS1H')),
    );
    final before = helper.requests.length;
    await tester.tap(release);
    await tester.pump();
    await tester.tap(release, warnIfMissed: false);
    await tester.pump();
    helper.letGo('drop_device_lease');
    await tester.pump();
    await tester.tap(release, warnIfMissed: false);
    await tester.pump();

    final drops = [
      for (final request in helper.requests.sublist(before))
        if (request.type == 'drop_device_lease') request,
    ];
    expect(drops, hasLength(1), reason: 'the press rests until the snapshot');
    expect(drops.single.payload, {'device': 'RZCX61HDS1H'});

    // The helper publishes the phone free, and the presses stand again.
    helper.publish(withLeases([iPhone]));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('lease-sign-RZCX61HDS1H')), findsNothing);
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const Key('lease-take-RZCX61HDS1H')),
      ),
      findsOneWidget,
    );

    helper.publish(withLeases(const []));
    await tester.pump();
    await tester.pump();
    await cardOver('iPhone (nashol)');
    await tester.tap(
      find.descendant(
        of: iosCard,
        matching: find.byKey(const Key('lease-take-$udid')),
      ),
    );
    await tester.pump();
    final takes = [
      for (final request in helper.requests)
        if (request.type == 'set_device_lease') request,
    ];
    expect(takes.single.payload, {'device': udid});
    expect(
      tester.widget<IosDeviceHoverCard>(iosCard).lease,
      isNull,
      reason: 'free until the helper says otherwise',
    );
    helper.publish(withLeases([iPhone]));
    await tester.pumpAndSettle();
  });

  /// The journal and the jump to the holder, in the card of a phone. The clock
  /// reads in the zone of the machine, so the cases pin UTC:
  /// `TZ=UTC flutter test`. See
  /// `docs/records/2026-11-05-lease-journal-design.md`, «Панель».
  group('lease journal and the jump to the holder', () {
    const serial = 'RZCX61HDS1H';
    const other = 'R5CX61HDS1H';

    Map<String, Object?> holder({
      String? row = 'a',
      bool live = true,
      bool owner = false,
      String name = 'observer',
    }) => owner
        ? {'kind': 'owner'}
        : {
            'kind': 'session',
            'vendor': 'claude',
            'name': name,
            'row_id': ?row,
            'live': live,
          };

    Map<String, Object?> entry(
      int minute, {
      String device = serial,
      String? app = 'com.other.app',
      Map<String, Object?>? by,
    }) => {
      'device': device,
      'platform': 'android',
      'at': '2026-08-20T10:${minute.toString().padLeft(2, '0')}:00Z',
      'what': 'adb install',
      'app': app,
      'holder': by ?? holder(),
    };

    Map<String, Object?> lease(Map<String, Object?> by) => {
      'device': serial,
      'platform': 'android',
      'holder': by,
      'until': '2026-11-04T23:10:00Z',
      'apps': <Object?>[],
      'waiting': <Object?>[],
    };

    Map<String, Object?> world({
      List<Object?> journal = const [],
      Map<String, Object?>? held,
      bool withSession = true,
      List<Map<String, Object?>> others = const [],
    }) {
      final json = snapshotJson(
        agents: [
          if (withSession)
            agentSessionJson(
              id: 'a',
              name: 'observer',
              vendor: 'claude',
              jobId: '975e0f1b',
            ),
          ...others,
        ],
        settings: settingsJson(
          compactBlocks: [
            {'id': 'devices', 'shown': true},
            for (final id in ['sleep', 'alerts', 'processes', 'agents'])
              {'id': id, 'shown': false},
            for (var i = 1; i <= 6; i++)
              {
                'id': 'charts$i',
                'shown': false,
                'charts': {'left': 'processor', 'right': null},
              },
          ],
        ),
      );
      json['device_leases'] = [?held];
      json['device_lease_journal'] = journal;
      return json;
    }

    late Finder card;

    /// Opens the panel and rests the pointer on the row named [row]; [card]
    /// becomes the card of that phone's kind.
    /// The mouse [openCard] opened the card with.
    late TestGesture cardMouse;

    Future<void> openCard(
      WidgetTester tester, {
      List<Object?> journal = const [],
      Map<String, Object?>? held,
      bool withSession = true,
      _RecordingHost? host,
      Map<String, Object?>? adb,
      Map<String, Object?>? ios,
      String row = 'SM_A556E',
      Finder? cardKind,
      List<Map<String, Object?>> others = const [],
    }) async {
      card = cardKind ?? find.byType(DeviceHoverCard);
      helper
        ..reply(
          'describe_adb',
          adb ??
              {
                'server': {'live': true, 'version': 41},
                'devices': [
                  {
                    'serial': serial,
                    'state': 'device',
                    'link': 'usb',
                    'model': 'SM_A556E',
                  },
                ],
                'remembered': <Object?>[],
              },
        )
        ..reply(
          'describe_ios',
          ios ?? {'devices': <Object?>[], 'remembered': <Object?>[]},
        );
      await open(
        tester,
        withCentre: true,
        snapshot: world(
          journal: journal,
          held: held,
          withSession: withSession,
          others: others,
        ),
        host: host,
      );
      await tester.pumpAndSettle();
      final mouse = cardMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row(row)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    Finder inCard(Finder what) => find.descendant(of: card, matching: what);

    /// The lines of the journal as the owner reads them. A session's name
    /// is a link: a text of its own inside the line, at its end, and its
    /// sign a placeholder.
    List<String> journalLines(WidgetTester tester) {
      final texts = find.descendant(
        of: inCard(find.byType(LeaseJournal)),
        matching: find.byType(Text),
      );
      final nested = find
          .descendant(of: texts, matching: find.byType(Text))
          .evaluate()
          .toSet();
      return [
        for (final element in texts.evaluate())
          if (!nested.contains(element))
            switch (element.widget as Text) {
              Text(:final data?) => data,
              final Text text =>
                text.textSpan!.toPlainText().replaceAll('\uFFFC', '') +
                    [
                      for (final inner
                          in find
                              .descendant(
                                of: find.byElementPredicate(
                                  (each) => each == element,
                                ),
                                matching: find.byType(Text),
                              )
                              .evaluate())
                        (inner.widget as Text).data ?? '',
                    ].join(),
            },
      ];
    }

    testWidgets('a free phone shows its five newest entries, in order', (
      tester,
    ) async {
      await openCard(
        tester,
        journal: [
          entry(30, device: other),
          for (var minute = 7; minute >= 1; minute--)
            entry(minute, app: minute == 7 ? null : 'com.other.app'),
        ],
      );

      expect(inCard(find.byType(LeaseFacts)), findsNothing);
      expect(journalLines(tester), [
        'Without a lease',
        '10:07 · adb install · observer',
        '10:06 · adb install · com.other.app · observer',
        '10:05 · adb install · com.other.app · observer',
        '10:04 · adb install · com.other.app · observer',
        '10:03 · adb install · com.other.app · observer',
      ]);
    });

    testWidgets('panel.lease_rows: as many entries as the setting says', (
      tester,
    ) async {
      await tester.pumpWidget(
        WindowValuesScope(
          values: WindowValues.fromJson({'panel.lease_rows': 2})!,
          child: MaterialApp(
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: LeaseJournal([
              for (var minute = 7; minute >= 1; minute--)
                DeviceLeaseJournalEntry.fromJson(entry(minute)),
            ]),
          ),
        ),
      );
      // The heading and two lines.
      expect(
        find.descendant(
          of: find.byType(LeaseJournal),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.textSpan?.toPlainText() ?? '').contains('adb install'),
          ),
        ),
        findsNWidgets(2),
      );
    });

    testWidgets('a held phone shows the journal under the lease facts', (
      tester,
    ) async {
      await openCard(
        tester,
        held: lease(holder(row: null)),
        journal: [
          entry(5, by: {'kind': 'owner'}),
        ],
      );

      expect(inCard(find.byType(LeaseFacts)), findsOneWidget);
      expect(journalLines(tester), [
        'Without a lease',
        '10:05 · adb install · com.other.app · Held by you',
      ]);
      expect(
        tester.getTopLeft(inCard(find.byType(LeaseJournal))).dy,
        greaterThanOrEqualTo(
          tester.getBottomLeft(inCard(find.byType(LeaseFacts))).dy,
        ),
      );
    });

    testWidgets('another phone entries and an empty journal show no group', (
      tester,
    ) async {
      await openCard(tester, journal: [entry(5, device: other)]);

      expect(find.text('Without a lease'), findsNothing);
      expect(inCard(find.byType(LeaseJournal)), findsNothing);
    });

    const udid = '00008110-001600DE0E0B801E';
    const noAndroid = {
      'server': {'live': true, 'version': 41},
      'devices': <Object?>[],
      'remembered': <Object?>[],
    };
    const lines = [
      'Without a lease',
      '10:09 · adb install · com.other.app · observer',
    ];

    testWidgets('an attached iPhone shows the journal of its udid', (
      tester,
    ) async {
      await openCard(
        tester,
        adb: noAndroid,
        ios: {
          'devices': [
            {'udid': udid, 'name': 'iPhone (nashol)', 'link': 'usb'},
          ],
          'remembered': <Object?>[],
        },
        row: 'iPhone (nashol)',
        cardKind: find.byType(IosDeviceHoverCard),
        journal: [
          entry(9, device: udid),
          entry(8, device: serial),
        ],
      );

      expect(journalLines(tester), lines);
    });

    testWidgets('a remembered iPhone shows the journal of its udid', (
      tester,
    ) async {
      await openCard(
        tester,
        adb: noAndroid,
        ios: {
          'devices': <Object?>[],
          'remembered': [
            {'udid': udid, 'name': 'iPhone (nashol)'},
          ],
        },
        row: 'iPhone (nashol)',
        cardKind: find.byType(IosDeviceHoverCard),
        journal: [entry(9, device: udid)],
      );

      expect(journalLines(tester), lines);
    });

    testWidgets('an Android phone on Wi-Fi shows the journal of its serial', (
      tester,
    ) async {
      await openCard(
        tester,
        adb: {
          'server': {'live': true, 'version': 41},
          'devices': [
            {
              'serial': '192.168.14.184:5555',
              'phone_serial': serial,
              'state': 'device',
              'link': 'network',
              'model': 'SM_A556E',
              'address': '192.168.14.184:5555',
            },
          ],
          'remembered': <Object?>[],
        },
        journal: [
          entry(9),
          entry(8, device: '192.168.14.184:5555'),
        ],
      );

      expect(journalLines(tester), lines);
    });

    testWidgets('the holder\'s sign and link follow its row while the card '
        'is open', (tester) async {
      final held = lease(holder());
      await openCard(tester, held: held, withSession: false);
      const mark = Key('lease-holder-mark-a');
      const link = Key('lease-holder-link-a');
      expect(find.byKey(mark), findsNothing);
      expect(find.byKey(link), findsNothing);

      helper.publish(world(held: held));
      await tester.pump();
      await tester.pump();
      expect(inCard(find.byKey(mark)), findsOneWidget);
      expect(inCard(find.byKey(link)), findsOneWidget);

      helper.publish(world(held: lease(holder(live: false))));
      await tester.pump();
      await tester.pump();
      expect(inCard(find.byKey(mark)), findsOneWidget);
      expect(find.byKey(link), findsNothing);
    });

    group('the holder\'s name', () {
      final mark = find.byKey(const Key('lease-holder-mark-a'));
      final link = find.byKey(const Key('lease-holder-link-a'));
      final release = find.byKey(const Key('lease-drop-$serial'));
      final seize = find.byKey(const Key('lease-seize-$serial'));

      testWidgets('of a live session with a row wears the sign of its '
          'program before it and presses that row', (tester) async {
        final host = _RecordingHost();
        await openCard(tester, held: lease(holder()), host: host);

        expect(inCard(mark), findsOneWidget);
        expect(inCard(link), findsOneWidget);
        expect(
          tester
              .widget<VendorMark>(
                find.descendant(
                  of: inCard(mark),
                  matching: find.byType(VendorMark),
                ),
              )
              .vendor,
          AgentVendor.claude,
        );
        expect(
          tester.getCenter(inCard(mark)).dx,
          lessThan(tester.getCenter(inCard(link)).dx),
        );
        final name = tester.widget<Text>(
          find.descendant(of: inCard(link), matching: find.byType(Text)),
        );
        expect(name.style?.decoration, TextDecoration.underline);
        expect(release, findsNothing);
        expect(seize, findsOneWidget);
        await tester.tap(inCard(link));
        await tester.pump();

        expect(host.consoles, ['975e0f1b']);
      });

      /// «сделай во всех карточках тексты выделяемые мышкой»: the name
      /// can be selected with the card's other words, and still wears the
      /// hand rather than the text cursor.
      testWidgets('of a live session wears the hand among words that can be '
          'selected', (tester) async {
        await openCard(tester, held: lease(holder()));
        await cardMouse.moveTo(tester.getCenter(inCard(link)));
        await tester.pump();
        expect(inCard(link), findsOneWidget);
        expect(
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.click,
        );
      });

      testWidgets('stands in a card whose words a drag selects and ⌘C '
          'copies', (tester) async {
        await openCard(tester, held: lease(holder()));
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
        final words = inCard(find.byType(RichText)).first;
        final paragraph = tester.renderObject<RenderParagraph>(words);
        expect(paragraph.selections, isEmpty);
        final box = tester.getRect(words);
        await cardMouse.moveTo(box.centerLeft + const Offset(1, 0));
        await tester.pump();
        await cardMouse.down(box.centerLeft + const Offset(1, 0));
        await tester.pump();
        await cardMouse.moveTo(box.centerRight - const Offset(1, 0));
        await tester.pump();
        await cardMouse.up();
        await tester.pump();
        expect(words, findsOneWidget);
        expect(paragraph.selections, isNotEmpty);

        // ⌘C is «Edit → Copy» of the menu bar, which the host hands to the
        // focus as [editFromMenu].
        expect(editFromMenu('copy'), isTrue);
        await tester.pump();
        expect(copied, hasLength(1));
        expect(
          paragraph.text.toPlainText(includePlaceholders: false),
          contains(copied.single.trim()),
        );
      });

      testWidgets('of the owner is plain', (tester) async {
        await openCard(tester, held: lease(holder(owner: true)));
        expect(mark, findsNothing);
        expect(link, findsNothing);
        expect(release, findsOneWidget);
      });

      testWidgets('of a session that has ended keeps the sign and is no link', (
        tester,
      ) async {
        await openCard(tester, held: lease(holder(live: false)));
        expect(inCard(mark), findsOneWidget);
        expect(link, findsNothing);
      });

      testWidgets('without a row id is plain', (tester) async {
        await openCard(tester, held: lease(holder(row: null)));
        expect(inCard(find.byType(LeaseFacts)), findsOneWidget);
        expect(link, findsNothing);
      });

      testWidgets('of a row the panel does not show is plain', (tester) async {
        await openCard(tester, held: lease(holder()), withSession: false);
        expect(mark, findsNothing);
        expect(link, findsNothing);
        expect(seize, findsOneWidget);
      });
    });

    /// What the helper told the session it also types into the session's
    /// console as the owner's prompt, and sends: a session waiting for the
    /// owner runs no tool, and the guard's note would wait with it. The
    /// owner's word of 2026-11-06: «давай просто отправлять сообщение
    /// промптом от имени пользователя».
    for (final (key, type) in [
      ('lease-seize', 'seize_device_lease'),
      ('lease-hand-over', 'hand_over_device_lease'),
    ]) {
      testWidgets('$key types what the session was told into its console', (
        tester,
      ) async {
        const notice = 'Saqlume: the owner needs the phone back.';
        final host = _RecordingHost();
        helper.reply(type, {
          'result': 'handing_over',
          'device': serial,
          'notice': notice,
        });
        await openCard(tester, held: lease(holder()), host: host);
        await tester.tap(inCard(find.byKey(Key('$key-$serial'))));
        await tester.pump();
        await tester.pump();

        expect(host.consoles, ['975e0f1b']);
        expect(host.typed, [notice]);
        expect(host.sent, [true]);

        helper.publish(world(held: lease(holder(owner: true))));
        await tester.pump();
        await tester.pump();
      });
    }

    /// A phone handed to a session asleep in its turn, which has not taken
    /// it: the note waits for it to wake, and does not wake it (task 480).
    testWidgets('a session asleep is not brought back to hear that the phone '
        'is gone', (tester) async {
      final host = _RecordingHost();
      helper.reply('seize_device_lease', {
        'result': 'seized',
        'device': serial,
        'notice': 'Saqlume: the owner took the phone.',
      });
      final held = lease(holder(row: 'job-claude-501-975e0f1b'));
      await openCard(tester, held: held, withSession: false, host: host);
      helper.publish(
        world(held: held, withSession: false)
          ..['unloaded_sessions'] = [
            unloadedSessionJson(jobId: '975e0f1b', own: true),
          ],
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(inCard(find.byKey(const Key('lease-seize-$serial'))));
      await tester.pump();
      await tester.pump();

      expect(
        [
          for (final request in helper.requests)
            if (request.type == 'seize_device_lease') request.payload['device'],
        ],
        [serial],
      );
      expect(host.consoles, isEmpty);
      expect(host.typed, isEmpty);

      helper.publish(world(held: lease(holder(owner: true))));
      await tester.pump();
      await tester.pump();
    });

    /// The same note waits in the session's box for its next call: the
    /// panel takes it out first, types what came out, and puts it back when
    /// the console gives the words up (task 48 of the tracker).
    group('the holder\'s note comes once', () {
      const notice = 'Saqlume: the owner needs the phone back.';
      List<Map<String, Object?>> takes() => [
        for (final request in helper.requests)
          if (request.type == 'take_lease_notice') request.payload,
      ];

      Future<_RecordingHost> press(
        WidgetTester tester, {
        required Map<String, Object?> taken,
      }) async {
        final host = _RecordingHost();
        helper
          ..reply('hand_over_device_lease', {
            'result': 'handing_over',
            'device': serial,
            'notice': notice,
            'notice_vendor': 'claude',
            'notice_session_id': 'conv-held',
          })
          ..reply('take_lease_notice', taken);
        await openCard(tester, held: lease(holder()), host: host);
        await tester.tap(inCard(find.byKey(Key('lease-hand-over-$serial'))));
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }
        return host;
      }

      Future<void> settle(WidgetTester tester) async {
        helper.publish(world(held: lease(holder(owner: true))));
        await tester.pump();
        await tester.pump();
      }

      testWidgets('typed out of the box', (tester) async {
        final host = await press(
          tester,
          taken: {'device': serial, 'notice': notice},
        );
        expect(takes(), [
          {'device': serial, 'vendor': 'claude', 'session_id': 'conv-held'},
        ]);
        expect(host.typed, [notice]);
        expect(host.sent, [true]);
        await settle(tester);
      });

      testWidgets('back in the box when the console gives the words up', (
        tester,
      ) async {
        final host = await press(
          tester,
          taken: {'device': serial, 'notice': notice},
        );
        host.drops.single!();
        await tester.pump();
        expect(takes().last, {
          'device': serial,
          'vendor': 'claude',
          'session_id': 'conv-held',
          'back': notice,
        });
        await settle(tester);
      });

      testWidgets('typed into the console of the process it is for, not '
          'another row of the conversation (the fifth review of task 179)', (
        tester,
      ) async {
        final host = _RecordingHost();
        final started = DateTime.parse('2026-08-24T08:00:00.000Z');
        helper
          ..reply('hand_over_device_lease', {
            'result': 'handing_over',
            'device': serial,
            'notice': notice,
            'notice_vendor': 'claude',
            'notice_session_id': 'conv-held',
            'notice_process': {
              'pid': 5151,
              'start_time': started.microsecondsSinceEpoch,
            },
          })
          ..reply('take_lease_notice', {'device': serial, 'notice': notice});
        await openCard(
          tester,
          held: lease(holder()),
          host: host,
          others: [
            agentSessionJson(
              id: 'b',
              name: 'resumed',
              vendor: 'claude',
              pid: 5151,
              jobId: 'b1b1b1b1',
            ),
          ],
        );
        await tester.tap(inCard(find.byKey(Key('lease-hand-over-$serial'))));
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }

        expect(host.consoles, ['b1b1b1b1']);
        expect(host.typed, [notice]);
        await settle(tester);
      });

      testWidgets('not typed when the session took it itself', (tester) async {
        final host = await press(tester, taken: {'device': serial});
        expect(takes(), hasLength(1));
        expect(host.consoles, isEmpty);
        expect(host.typed, isEmpty);
        await settle(tester);
      });
    });

    /// Nobody was told — the helper names no notice — and nothing is typed
    /// or opened.
    testWidgets('a press that told nobody types nothing', (tester) async {
      final host = _RecordingHost();
      helper.reply('hand_over_device_lease', {
        'result': 'handing_over',
        'device': serial,
      });
      await openCard(tester, held: lease(holder()), host: host);
      await tester.tap(
        inCard(find.byKey(const Key('lease-hand-over-$serial'))),
      );
      await tester.pump();
      await tester.pump();

      expect(host.consoles, isEmpty);
      expect(host.typed, isEmpty);

      helper.publish(world(held: lease(holder(owner: true))));
      await tester.pump();
      await tester.pump();
    });

    /// Each of the three ways to take a live session's phone back goes to
    /// the helper by its own route. See
    /// `docs/records/2026-11-06-lease-handover-design.md`.
    for (final (key, type, payload) in [
      ('lease-seize', 'seize_device_lease', {'device': serial}),
      (
        'lease-hand-over',
        'hand_over_device_lease',
        {'device': serial, 'to': 'owner'},
      ),
      (
        'lease-release-after',
        'hand_over_device_lease',
        {'device': serial, 'to': 'queue'},
      ),
    ]) {
      testWidgets('$key asks the helper for $type', (tester) async {
        await openCard(tester, held: lease(holder()));
        final before = helper.requests.length;
        await tester.tap(inCard(find.byKey(Key('$key-$serial'))));
        await tester.pump();

        final asked = [
          for (final request in helper.requests.sublist(before))
            if (request.type.contains('lease')) request,
        ];
        expect(asked.map((request) => request.type), [type]);
        expect(asked.single.payload, payload);

        // The press rests until the helper publishes what it did.
        helper.publish(world(held: lease(holder(owner: true))));
        await tester.pump();
        await tester.pump();
      });
    }
  });

  /// The buttons of a session left its row for its card, beside the side:
  /// `docs/records/2026-10-19-a-card-beside-the-row-design.md`, §3 and §4.
  group('the buttons of a session in its card', () {
    final card = find.byType(AgentHoverCard);

    /// The whole row of that label: what the pointer enters and leaves.
    Finder rowBox(String label) =>
        find.ancestor(of: _row(label), matching: find.byType(InkWell)).first;

    /// Everything the row says in words.
    List<String?> said(WidgetTester tester, String label) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(of: rowBox(label), matching: find.byType(Text)),
      ))
        text.data,
    ];

    /// Whether the row wears the ground of a row under the pointer.
    bool lit(WidgetTester tester, String label) {
      final ground = Theme.of(tester.element(_row(label))).hoverColor;
      return find
          .ancestor(
            of: _row(label),
            matching: find.byWidgetPredicate(
              (widget) => widget is ColoredBox && widget.color == ground,
            ),
          )
          .evaluate()
          .isNotEmpty;
    }

    /// Whether the open card is the one of [name].
    bool cardOf(String name) => find
        .descendant(of: card, matching: find.text(name))
        .evaluate()
        .isNotEmpty;

    Finder inCard(String key) =>
        find.descendant(of: card, matching: find.byKey(Key(key)));

    /// Rests the pointer on the row of [name] until its card opens.
    Future<TestGesture> cardOver(WidgetTester tester, String name) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row(name)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    /// Takes the pointer straight to the right, along the row of [name], onto
    /// its card.
    Future<void> ontoCard(
      WidgetTester tester,
      TestGesture mouse,
      String name,
    ) async {
      await mouse.moveTo(
        Offset(
          tester.getRect(card).left + 20,
          tester.getCenter(rowBox(name)).dy,
        ),
      );
      await tester.pumpAndSettle();
    }

    /// A session that calls the owner, waiting since 08:48.
    Map<String, Object?> calling(String id, String name, {String? cwd}) =>
        agentSessionJson(
          id: id,
          name: name,
          cwd: cwd,
          state: 'waitingInput',
          stateSource: 'hook',
          waitingSince: '2026-08-24T08:48:00.000Z',
          attention: 'unseen',
        );

    Map<String, Object?> working(String id, String name, {String? cwd}) =>
        agentSessionJson(
          id: id,
          name: name,
          vendor: 'claude',
          cwd: cwd,
          tty: 'ttys0$name',
        );

    testWidgets('the buttons of a session are in its card, not on its row', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(agents: [calling('mmm-id', 'mmm')]),
      );
      final quiet = said(tester, 'mmm');
      final words = AppLocalizations.of(tester.element(_row('mmm')))!;

      await cardOver(tester, 'mmm');

      expect(inCard('row-tracking-mmm-id'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CompactBlock),
          matching: find.byKey(const Key('row-tracking-mmm-id')),
        ),
        findsNothing,
      );
      // The row under the pointer says what it says without it: its load.
      expect(said(tester, 'mmm'), quiet);
      expect(
        find.descendant(
          of: rowBox('mmm'),
          matching: find.byKey(const Key('row-load-mmm-id')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: rowBox('mmm'),
          matching: find.text(
            formatDuration(words, const Duration(minutes: 12)),
          ),
        ),
        findsNothing,
      );
    });

    testWidgets('each button in the card says its word in a tooltip', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(agents: [working('mmm-id', 'mmm')]),
      );

      await cardOver(tester, 'mmm');

      expect(
        find.descendant(of: card, matching: find.byTooltip('Stop watching')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.byTooltip('Stop the session')),
        findsOneWidget,
      );
    });

    /// `docs/records/2026-10-24-open-in-editor-design.md`: </> opens the
    /// session's folder in a code editor, and names the editor when it is
    /// known which.
    group('</> in the card', () {
      CodeEditors editors(List<CodeEditor> found, {String? remembered}) =>
          CodeEditors(
            remembered: () => remembered,
            remember: (_) {},
            find: () async => found,
            open: (_, _, {line, column}) async => true,
          );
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

      testWidgets('opens the session\'s folder with the one editor there is', (
        tester,
      ) async {
        final host = _RecordingHost()..codeEditors = editors([code]);
        await host.codeEditors.refresh();
        await open(
          tester,
          withCentre: true,
          host: host,
          snapshot: snapshotJson(
            agents: [working('mmm-id', 'mmm', cwd: '~/d/my')],
          ),
        );

        final mouse = await cardOver(tester, 'mmm');
        final button = inCard('row-editor-mmm-id');
        expect(button, findsOneWidget);
        expect(_signIn(tester, 'row-editor-mmm-id'), AgentSign.code);
        expect(
          tester.widget<RowAction>(button).tooltip,
          'Open in Visual Studio Code',
        );
        expect(
          tester.widget<RowAction>(inCard('row-reveal-mmm-id')).tooltip,
          'Show in Finder',
        );
        await ontoCard(tester, mouse, 'mmm');
        await tester.tap(button);
        await tester.pumpAndSettle();

        expect(host.editorFolders, ['~/d/my']);
      });

      testWidgets('of several, it names none until one is remembered', (
        tester,
      ) async {
        final host = _RecordingHost()..codeEditors = editors([code, cursor]);
        await host.codeEditors.refresh();
        await open(
          tester,
          withCentre: true,
          host: host,
          snapshot: snapshotJson(
            agents: [working('mmm-id', 'mmm', cwd: '~/d/my')],
          ),
        );

        await cardOver(tester, 'mmm');

        expect(
          tester.widget<RowAction>(inCard('row-editor-mmm-id')).tooltip,
          'Open in a code editor',
        );
      });

      // Task 595: ⌘O and ⌥⌘R open the folder of what the centre shows, and
      // the card of any other session names no key.
      testWidgets('names the keys on the card of the session in the centre '
          'alone', (tester) async {
        final host = _RecordingHost()..codeEditors = editors([code]);
        await host.codeEditors.refresh();
        await open(
          tester,
          withCentre: true,
          host: host,
          centreTty: 'ttys042',
          snapshot: snapshotJson(
            agents: [
              {...working('mmm-id', 'mmm', cwd: '~/d/my'), 'tty': 'ttys042'},
              working('nnn-id', 'nnn', cwd: '~/d/my'),
            ],
          ),
        );
        String? tooltip(String key) =>
            tester.widget<RowAction>(inCard(key)).tooltip;

        final mouse = await cardOver(tester, 'mmm');
        expect(tooltip('row-editor-mmm-id'), 'Open in Visual Studio Code (⌘O)');
        expect(tooltip('row-reveal-mmm-id'), 'Show in Finder (⌥⌘R)');

        await mouse.moveTo(tester.getCenter(rowBox('nnn')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(tooltip('row-editor-nnn-id'), 'Open in Visual Studio Code');
        expect(tooltip('row-reveal-nnn-id'), 'Show in Finder');
      });

      testWidgets('a Mac with no editor has no </>', (tester) async {
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            agents: [working('mmm-id', 'mmm', cwd: '~/d/my')],
          ),
        );

        await cardOver(tester, 'mmm');

        expect(inCard('row-reveal-mmm-id'), findsOneWidget);
        expect(inCard('row-editor-mmm-id'), findsNothing);
      });

      /// The owner's words of 2026-10-24: of Finder's face, «в тёмной теме
      /// мне ближе вариант Б, в светлой - В», and of `</>` beside it, «Б
      /// в тёмной, А в светлой»; the light ones are the other cases'.
      testWidgets('Finder\'s face and </> are solid in the dark theme', (
        tester,
      ) async {
        final host = _RecordingHost()..codeEditors = editors([code]);
        await host.codeEditors.refresh();
        await open(
          tester,
          withCentre: true,
          host: host,
          snapshot: snapshotJson(
            agents: [working('mmm-id', 'mmm', cwd: '~/d/my')],
            settings: settingsJson(theme: 'dark'),
          ),
        );

        await cardOver(tester, 'mmm');

        expect(_signIn(tester, 'row-reveal-mmm-id'), AgentSign.finderSolid);
        expect(_signIn(tester, 'row-editor-mmm-id'), AgentSign.codeSolid);
      });
    });

    /// The thread of codex's server has no process of its own to stop: see
    /// `docs/records/2026-10-22-codex-background-thread-design.md`.
    testWidgets('a codex thread no window shows has no stop in its card', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [
            agentSessionJson(
              id: 'mmm-id',
              name: 'mmm',
              cwd: '~/d/my',
              pid: null,
              threadId: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
            ),
          ],
        ),
      );

      await cardOver(tester, 'mmm');

      expect(
        find.descendant(of: card, matching: find.byTooltip('Stop watching')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.byTooltip('Stop the session')),
        findsNothing,
      );
    });

    testWidgets(
      'marking a call seen in its card takes the button away and keeps the '
      'card',
      (tester) async {
        helper.reply('acknowledge_session', {'changed': true});
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(agents: [calling('mmm-id', 'mmm')]),
        );
        final mouse = await cardOver(tester, 'mmm');
        await ontoCard(tester, mouse, 'mmm');

        await tester.tap(inCard('row-seen-mmm-id'));
        await tester.pump();
        helper.publish(
          snapshotJson(
            agents: [
              agentSessionJson(
                id: 'mmm-id',
                name: 'mmm',
                state: 'waitingInput',
                stateSource: 'hook',
                waitingSince: '2026-08-24T08:48:00.000Z',
                attention: 'seen',
              ),
            ],
          ),
        );
        await tester.pump();

        expect(
          helper.requests
              .lastWhere((request) => request.type == 'acknowledge_session')
              .payload,
          {'session_id': 'mmm-id', 'since': '2026-08-24T08:48:00.000Z'},
        );
        expect(inCard('row-seen-mmm-id'), findsNothing);
        expect(inCard('row-tracking-mmm-id'), findsOneWidget);
        expect(cardOf('mmm'), isTrue);
      },
    );

    /// Nothing is held since 2026-11-09, «убирай заморозку»: a newcomer
    /// takes its place by its name under the open card, and the card stays
    /// its row's, going down with it (task 427).
    testWidgets('the list goes on live while the pointer is on the card', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [working('kkk-id', 'kkk'), working('mmm-id', 'mmm')],
        ),
      );
      final mouse = await cardOver(tester, 'mmm');
      await ontoCard(tester, mouse, 'mmm');
      // Into the card, off the edge a row's move would take from the hand.
      await mouse.moveTo(tester.getCenter(card));
      await tester.pumpAndSettle();
      final beside =
          tester.getRect(card).top - tester.getRect(rowBox('mmm')).top;

      helper.publish(
        snapshotJson(
          agents: [
            working('aaa-id', 'aaa'),
            working('kkk-id', 'kkk'),
            working('mmm-id', 'mmm'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(_names(tester, {'aaa', 'kkk', 'mmm'}), ['aaa', 'kkk', 'mmm']);
      expect(_held, findsNothing);
      expect(cardOf('mmm'), isTrue);
      expect(
        tester.getRect(card).top - tester.getRect(rowBox('mmm')).top,
        moreOrLessEquals(beside, epsilon: 0.5),
        reason: 'beside its row',
      );
    });

    testWidgets(
      'the row of the open card stays lit while the pointer is on the card',
      (tester) async {
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            agents: [working('kkk-id', 'kkk'), working('mmm-id', 'mmm')],
          ),
        );
        expect(lit(tester, 'mmm'), isFalse);
        final mouse = await cardOver(tester, 'mmm');
        expect(lit(tester, 'mmm'), isTrue);

        await ontoCard(tester, mouse, 'mmm');

        expect(lit(tester, 'mmm'), isTrue);
        expect(lit(tester, 'kkk'), isFalse);
      },
    );

    /// The way to a button low in the card crosses the rows under its own:
    /// they do not light up as it passes, and the card's row stays lit.
    testWidgets('the rows crossed on the way to the card stay unlit', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [
            working('kkk-id', 'kkk'),
            working('mmm-id', 'mmm'),
            working('ppp-id', 'ppp'),
          ],
        ),
      );
      final kkk = tester.getRect(rowBox('kkk'));
      final from = Offset(kkk.right - 30, kkk.center.dy);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(from);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(cardOf('kkk'), isTrue);

      final ppp = tester.getRect(rowBox('ppp'));
      final target = Offset(tester.getRect(card).left + 4, ppp.bottom + 4);
      final crossed = <String>{};
      for (var step = 1; step <= 10; step++) {
        final at = Offset.lerp(from, target, step / 10)!;
        for (final name in ['mmm', 'ppp']) {
          if (tester.getRect(rowBox(name)).contains(at)) crossed.add(name);
        }
        await mouse.moveTo(at);
        await tester.pump(const Duration(milliseconds: 16));
        expect(lit(tester, 'mmm'), isFalse, reason: 'mmm lit at step $step');
        expect(lit(tester, 'ppp'), isFalse, reason: 'ppp lit at step $step');
      }
      expect(crossed, {'mmm', 'ppp'}, reason: 'the way crossed both');
      await tester.pumpAndSettle();

      expect(cardOf('kkk'), isTrue);
      expect(lit(tester, 'kkk'), isTrue);
    });

    testWidgets('a session that ends under its card closes the card', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [working('kkk-id', 'kkk'), working('mmm-id', 'mmm')],
        ),
      );
      final mouse = await cardOver(tester, 'mmm');
      await ontoCard(tester, mouse, 'mmm');

      helper.publish(snapshotJson(agents: [working('kkk-id', 'kkk')]));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(card, findsNothing);
      expect(_row('mmm'), findsNothing);
      expect(lit(tester, 'kkk'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stopping from the card closes the card before the dialog', (
      tester,
    ) async {
      helper.reply('prepare_stop', {
        'id': 'challenge-1',
        'state': 'ready',
        'reason': null,
        'channel': 'local',
        'operation': 'graceful',
        'summary': {'process_count': 3, 'resident_bytes': 1073741824},
        'expires_at': '2026-08-24T09:01:00.000Z',
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [working('kkk-id', 'kkk'), working('mmm-id', 'mmm')],
        ),
      );
      final mouse = await cardOver(tester, 'mmm');
      await ontoCard(tester, mouse, 'mmm');

      await tester.tap(inCard('row-stop-mmm-id'));
      await tester.pumpAndSettle();

      expect(find.text('Stop this agent session?'), findsOneWidget);
      expect(card, findsNothing, reason: 'the card went before the dialog');

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Stop this agent session?'), findsNothing);
      expect(card, findsNothing);
      expect(lit(tester, 'mmm'), isFalse);
      expect(_held, findsNothing, reason: 'let go');
    });

    testWidgets('the tag menu opens from the card and keeps it open', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [working('mmm-id', 'mmm', cwd: '~/d/tez')],
        ),
      );
      final mouse = await cardOver(tester, 'mmm');
      await ontoCard(tester, mouse, 'mmm');

      await tester.tap(inCard('row-move-mmm-id'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('section-menu')), findsOneWidget);
      expect(cardOf('mmm'), isTrue);

      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('section-menu')), findsOneWidget);
      expect(cardOf('mmm'), isTrue, reason: 'the menu keeps it');
      // The menu stands under its button, in the card.
      expect(
        tester.getTopLeft(find.byKey(const Key('section-menu'))).dy,
        greaterThanOrEqualTo(tester.getRect(inCard('row-move-mmm-id')).top),
      );
    });

    testWidgets('a tag menu closed over the card leaves the card open', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [working('mmm-id', 'mmm', cwd: '~/d/tez')],
        ),
      );
      final mouse = await cardOver(tester, 'mmm');
      await ontoCard(tester, mouse, 'mmm');
      await tester.tap(inCard('row-move-mmm-id'));
      await tester.pumpAndSettle();

      // A press beside the menu, the pointer still on the card.
      await tester.tapAt(const Offset(1000, 700));
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('section-menu')), findsNothing);
      expect(cardOf('mmm'), isTrue);
    });

    testWidgets('a tag menu closed over nothing takes the card with it', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          agents: [
            working('kkk-id', 'kkk', cwd: '~/d/tez'),
            working('mmm-id', 'mmm', cwd: '~/d/tez'),
          ],
        ),
      );
      final mouse = await cardOver(tester, 'mmm');
      await ontoCard(tester, mouse, 'mmm');
      await tester.tap(inCard('row-move-mmm-id'));
      await tester.pumpAndSettle();

      await mouse.moveTo(const Offset(1000, 700));
      await tester.pump();
      await tester.tapAt(const Offset(1000, 700));
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('section-menu')), findsNothing);
      expect(card, findsNothing);
      expect(_held, findsNothing, reason: 'let go');
      expect(lit(tester, 'mmm'), isFalse);
    });
  });

  /// The pin and the stop of a process stood on its row, in place of its
  /// number, until 2026-10-19; now they are in its card, beside the side, and
  /// the row keeps its number under the pointer.
  group('the buttons of a process in its card', () {
    final card = find.byType(ConsumerHoverCard);

    /// The whole row of that label: what the pointer enters and leaves.
    Finder rowBox(String label) =>
        find.ancestor(of: _row(label), matching: find.byType(InkWell)).first;

    /// Everything the row says in words.
    List<String?> said(WidgetTester tester, String label) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(of: rowBox(label), matching: find.byType(Text)),
      ))
        text.data,
    ];

    /// Whether the row wears the ground of a row under the pointer.
    bool lit(WidgetTester tester, String label) {
      final ground = Theme.of(tester.element(_row(label))).hoverColor;
      return find
          .ancestor(
            of: _row(label),
            matching: find.byWidgetPredicate(
              (widget) => widget is ColoredBox && widget.color == ground,
            ),
          )
          .evaluate()
          .isNotEmpty;
    }

    Finder inCard(String key) =>
        find.descendant(of: card, matching: find.byKey(Key(key)));

    Finder onRow(String key) => find.descendant(
      of: find.byType(CompactBlock),
      matching: find.byKey(Key(key)),
    );

    /// Rests the pointer on the row of [name] until its card opens.
    Future<TestGesture> cardOver(WidgetTester tester, String name) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row(name)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    /// Takes the pointer straight to the right, along the row of [name], onto
    /// the card standing at [cardRect].
    Future<void> ontoCard(
      WidgetTester tester,
      TestGesture mouse,
      String name,
      Rect cardRect,
    ) async {
      await mouse.moveTo(
        Offset(cardRect.left + 20, tester.getCenter(rowBox(name)).dy),
      );
      await tester.pumpAndSettle();
    }

    Map<String, Object?> process(
      String name,
      int pid,
      double cores, {
      bool pinned = false,
    }) => topConsumerJson(
      programName: name,
      cpuCores: cores,
      pid: pid,
      startedAt: '2026-08-24T06:00:00.000Z',
      pinned: pinned,
    );

    testWidgets('the pin and the stop of a process are in its card', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(topConsumers: [process('node', 4242, 0.9)]),
      );
      final quiet = said(tester, 'node');

      await cardOver(tester, 'node');

      expect(inCard('row-pin-node'), findsOneWidget);
      expect(inCard('row-kill-4242'), findsOneWidget);
      expect(onRow('row-pin-node'), findsNothing);
      expect(onRow('row-kill-4242'), findsNothing);
      // Each with its word, the stop last.
      expect(
        find.descendant(of: card, matching: find.byTooltip('Pin to the top')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.byTooltip('Stop the process')),
        findsOneWidget,
      );
      // In reading order: to the right on the same line, or on the next one.
      final pin = tester.getTopLeft(inCard('row-pin-node'));
      final stop = tester.getTopLeft(inCard('row-kill-4242'));
      expect(
        stop.dy > pin.dy || (stop.dy == pin.dy && stop.dx > pin.dx),
        isTrue,
        reason: 'the stop stands after the pin: $pin, $stop',
      );
      // The row under the pointer keeps its share of a core.
      expect(said(tester, 'node'), quiet);
      expect(lit(tester, 'node'), isTrue);
    });

    // The card goes with its row (task 427, «Ряд сдвинулся — карточка
    // переезжает вместе с ним»), the pointer still on it.
    testWidgets('pinning from the card keeps the card, which goes up with its '
        'row', (tester) async {
      helper.reply('set_process_pin', {});
      final names = {'aaa', 'bbb', 'ccc'};
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [
            process('aaa', 1, 0.9),
            process('bbb', 2, 0.5),
            process('ccc', 3, 0.3),
          ],
        ),
      );
      final mouse = await cardOver(tester, 'ccc');
      final standing = tester.getRect(card);
      await ontoCard(tester, mouse, 'ccc', standing);
      final beside = standing.top - tester.getRect(rowBox('ccc')).top;

      await tester.tap(inCard('row-pin-ccc'));
      await tester.pump();
      expect(
        helper.requests
            .lastWhere((request) => request.type == 'set_process_pin')
            .payload,
        {'program_name': 'ccc', 'pinned': true},
      );

      // The helper's answer: ccc pinned and on top, and the load has swapped
      // aaa and bbb meanwhile.
      helper.publish(
        snapshotJson(
          topConsumers: [
            process('ccc', 3, 0.3, pinned: true),
            process('bbb', 2, 0.8),
            process('aaa', 1, 0.2),
          ],
        ),
      );
      await tester.pump();
      await tester.pump();

      // His own press moves his row, and only it: the list is still held.
      expect(_names(tester, names), ['ccc', 'aaa', 'bbb']);
      expect(_heldProcesses, findsOneWidget, reason: 'still held');
      expect(card, findsOneWidget);
      expect(tester.getRect(card).left, standing.left);
      expect(tester.getRect(card).top, lessThan(standing.top));
      expect(
        tester.getRect(card).top - tester.getRect(rowBox('ccc')).top,
        moreOrLessEquals(beside, epsilon: 0.5),
        reason: 'beside its row',
      );
      expect(lit(tester, 'ccc'), isTrue);
      expect(lit(tester, 'aaa'), isFalse);
      // And the pin in the card now lets go.
      expect(
        find.descendant(of: card, matching: find.byTooltip('Unpin')),
        findsOneWidget,
      );

      // Off the card and the side: the card closes and the list is let go.
      await mouse.moveTo(const Offset(1000, 600));
      await tester.pump(Duration.zero);
      await tester.pumpAndSettle();

      expect(card, findsNothing);
      expect(_held, findsNothing, reason: 'let go');
      expect(_names(tester, names), ['ccc', 'bbb', 'aaa']);
      expect(lit(tester, 'ccc'), isFalse);
    });

    testWidgets('a pinned program that is not running has a card to unpin it', (
      tester,
    ) async {
      helper.reply('set_process_pin', {});
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(
          topConsumers: [process('node', 4242, 0.5, pinned: true)],
          pinnedNotRunning: ['cmux'],
        ),
      );
      final line = find.text('Pinned, not running right now');
      final quiet = said(tester, 'cmux');

      final mouse = await cardOver(tester, 'cmux');

      expect(line, findsOneWidget);
      final pinnedCard = find
          .ancestor(of: line, matching: find.byType(Material))
          .first;
      expect(
        find.descendant(of: pinnedCard, matching: find.text('cmux')),
        findsOneWidget,
      );
      expect(onRow('row-pin-cmux'), findsNothing);
      expect(
        find.descendant(
          of: pinnedCard,
          matching: find.byKey(const Key('row-pin-cmux')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pinnedCard, matching: find.byTooltip('Unpin')),
        findsOneWidget,
      );
      expect(said(tester, 'cmux'), quiet, reason: 'the row keeps its «—»');
      expect(lit(tester, 'cmux'), isTrue);

      await ontoCard(tester, mouse, 'cmux', tester.getRect(pinnedCard));
      await tester.tap(find.byKey(const Key('row-pin-cmux')));
      await tester.pump();

      expect(
        helper.requests
            .lastWhere((request) => request.type == 'set_process_pin')
            .payload,
        {'program_name': 'cmux', 'pinned': false},
      );

      // The answer takes the line away, and the card about it goes with it.
      helper.publish(
        snapshotJson(topConsumers: [process('node', 4242, 0.5, pinned: true)]),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(line, findsNothing);
      expect(_row('cmux'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  /// Two silences the panel used to spell the same way, and both of them read
  /// as a claim about the machine. A helper that had died left the last rows
  /// standing and the owner read the panel as frozen; a helper that had not
  /// come up yet made the panel say there were no agents and no processes,
  /// about a machine it had been told nothing about. See
  /// `docs/records/2026-09-09-lid-hold-cleared-by-own-tests-report.md` for
  /// the morning that produced both.
  group('what the panel says when it has no news', () {
    testWidgets('before the first answer it says it is waiting, not empty', (
      tester,
    ) async {
      await open(tester);

      expect(find.text('Waiting for the helper'), findsWidgets);
      expect(find.text('No agents'), findsNothing);
      expect(find.text('Nothing worth naming'), findsNothing);
      expect(find.text('Nothing open'), findsNothing);
    });

    /// A helper the owner took off is not coming: an empty block says so,
    /// not that it waits; and before the registration is read it says
    /// neither (task 430). The panel's own controller reads no
    /// registration, so the ambient fact is set here as the panel sets it.
    testWidgets('with the helper taken off it says so, not that it waits', (
      tester,
    ) async {
      Future<String?> said({bool heldOff = false, bool unread = false}) async {
        String? line;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PanelIsWaiting(
              waiting: true,
              heldOff: heldOff,
              unread: unread,
              child: Builder(
                builder: (context) {
                  line = PanelIsWaiting.lineOf(context);
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        return line;
      }

      expect(await said(), 'Waiting for the helper');
      expect(await said(heldOff: true), 'The helper is unregistered');
      expect(await said(unread: true), '');
    });

    /// The other emptiness keeps its own words: a machine that has answered
    /// and has nothing to report is a claim, and this is where it is made.
    testWidgets('an answer with nothing in it still says so in its own words', (
      tester,
    ) async {
      await open(tester, snapshot: snapshotJson());

      expect(find.text('Waiting for the helper'), findsNothing);
      expect(find.text('No agents'), findsOneWidget);
      expect(find.text('Nothing worth naming'), findsOneWidget);
    });

    /// The rows stay readable — the owner still wants to know what the machine
    /// was doing when the helper went quiet — but they stop looking current.
    testWidgets('the blocks fade while what they show is no longer refreshed', (
      tester,
    ) async {
      await open(
        tester,
        snapshot: snapshotJson(),
        ticker: noTicker,
        staleGrace: Duration.zero,
      );
      double opacity() => tester
          .widgetList<Opacity>(find.byType(Opacity))
          .map((each) => each.opacity)
          .reduce((a, b) => a < b ? a : b);
      final whileLive = opacity();

      await helper.breakConnection();
      // Cancelling a subscription to a closed stream finishes on a real event
      // loop turn, which fake async does not provide on its own.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(whileLive, 1);
      expect(opacity(), lessThan(1));
    });

    /// A helper that answered once and died is not a helper that never
    /// answered: the rows are worth keeping, so the blocks must not fall back
    /// to the waiting line and throw the last reading away.
    testWidgets('a helper that dies leaves its last rows on the screen', (
      tester,
    ) async {
      await open(tester, snapshot: snapshotJson(), ticker: noTicker);

      await helper.breakConnection();
      // Cancelling a subscription to a closed stream finishes on a real event
      // loop turn, which fake async does not provide on its own.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(find.text('Waiting for the helper'), findsNothing);
    });

    /// The phones are not asked of a helper the window has lost: the ask
    /// fails at once, and its «the helper did not answer… repeat the action»
    /// stood in the banner after «Remove saqlume» took the helper away for
    /// good, over a removal that had gone through (task 114, on Linux).
    testWidgets('a helper gone quiet is not asked about the phones', (
      tester,
    ) async {
      helper.reply('describe_adb', {
        'server': {'live': true, 'version': 41},
        'devices': <Object?>[],
        'remembered': <Object?>[],
      });
      final controller = await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(
            compactBlocks: [
              {'id': 'devices', 'shown': true},
              for (final id in ['sleep', 'alerts', 'processes', 'agents'])
                {'id': id, 'shown': false},
              for (var i = 1; i <= 6; i++)
                {
                  'id': 'charts$i',
                  'shown': false,
                  'charts': {'left': 'processor', 'right': null},
                },
            ],
          ),
        ),
        ticker: noTicker,
      );
      await tester.pumpAndSettle();
      expect(
        helper.requests.where((each) => each.type == 'describe_adb'),
        isNotEmpty,
        reason: 'asked while the helper talks',
      );
      // Past the three seconds between asks, so the word of the lost
      // connection would ask again.
      await tester.pump(const Duration(seconds: 4));

      helper.acceptsConnections = false;
      await helper.breakConnection();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      expect(controller.operationError, isNull);
    });
  });

  /// The queues for the devices, on the same tab (task 547): there while a
  /// device is held, its presses the devices block's own.
  group('device queues', () {
    const device = 'R5CX61HDS1H';

    Map<String, Object?> held({Map<String, Object?>? handover}) =>
        snapshotJson()
          ..['device_leases'] = [
            {
              'device': device,
              'title': 'Galaxy',
              'platform': 'android',
              'holder': {
                'kind': 'session',
                'vendor': 'claude',
                'name': 'app-1',
                'live': true,
              },
              'until': '2026-08-24T12:00:00Z',
              'apps': <Object?>[],
              'waiting': <Object?>[],
              'handover': ?handover,
            },
          ];

    Future<TestGesture> onHolder(WidgetTester tester) async {
      final row = find.byKey(const ValueKey('device-queue:$device/holder'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      return mouse;
    }

    testWidgets('stand while a device is held, and their card goes with them', (
      tester,
    ) async {
      await open(tester, withCentre: true, snapshot: snapshotJson());
      expect(find.byType(DeviceQueuesBlock), findsNothing);
      helper.publish(held());
      await tester.pumpAndSettle();
      expect(find.byType(DeviceQueuesBlock), findsOneWidget);
      expect(find.text('Device queues'), findsOneWidget);
      await onHolder(tester);
      expect(find.byType(DeviceQueueHoverCard), findsOneWidget);

      helper.publish(snapshotJson());
      await tester.pumpAndSettle();
      expect(find.byType(DeviceQueuesBlock), findsNothing);
      expect(find.byType(DeviceQueueHoverCard), findsNothing);
      expect(find.byType(HoverCardButtons), findsNothing);
    });

    /// The block goes whole, the row with it: nothing in it is left to
    /// close the card, and the panel does.
    testWidgets('the card of the block\'s heading, open or about to, goes with '
        'the block', (tester) async {
      final busy = held();
      await open(
        tester,
        withCentre: true,
        side: WindowSide.right,
        blockMenu: (kind, {extra = const []}) => Text('menu ${kind.name}'),
        snapshot: busy,
      );
      final heading = find.text('Device queues');
      final card = find.text('menu deviceQueues');
      await tester.ensureVisible(heading);
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final at = tester.getCenter(heading);
      await mouse.moveTo(at);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);

      helper.publish(snapshotJson());
      await tester.pumpAndSettle();
      expect(find.byType(DeviceQueuesBlock), findsNothing);
      expect(card, findsNothing);

      // Gone before the quarter of a second its card waits.
      await mouse.moveTo(Offset.zero);
      helper.publish(busy);
      await tester.pumpAndSettle();
      await tester.ensureVisible(heading);
      await tester.pumpAndSettle();
      await mouse.moveTo(tester.getCenter(heading));
      await tester.pump(const Duration(milliseconds: 100));
      helper.publish(snapshotJson());
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byType(DeviceQueuesBlock), findsNothing);
      expect(card, findsNothing);
    });

    testWidgets('a device is asked back from the card', (tester) async {
      helper.reply('hand_over_device_lease', {
        'result': 'handing_over',
        'device': device,
      });
      await open(tester, withCentre: true, snapshot: held());
      await onHolder(tester);
      await tester.tap(find.byKey(const Key('lease-hand-over-$device')));
      await tester.pump();
      final asked = helper.requests.singleWhere(
        (request) => request.type == 'hand_over_device_lease',
      );
      expect(asked.payload['device'], device);
      expect(asked.payload['to'], 'owner');
      helper.publish(
        held(handover: {'to': 'owner', 'until': '2026-08-24T09:05:00Z'}),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Handing it to you by'), findsWidgets);
    });
  });

  /// The load of the machine (task 606), through the panel to the helper: the
  /// numbers follow the snapshot, and what turns a device off or stops a
  /// program asks first.
  group('the load', () {
    Map<String, Object?> group(
      String kind, {
      double cores = 1,
      Map<String, Object?> more = const {},
    }) => {'kind': kind, 'cores': cores, 'bytes': 1 << 30, ...more};
    Map<String, Object?> world({
      double cores = 1.9,
      List<Object?> shutdowns = const [],
    }) => {
      ...snapshotJson(
        settings: settingsJson(
          compactBlocks: [
            for (final kind in compactBlockOrder)
              compactBlockJson(
                kind.name,
                shown: kind == CompactBlockKind.machineLoad,
              ),
          ],
        ),
        agents: [agentSessionJson(id: 'a', name: 'hb#103')],
      ),
      'machine_load': {
        'cpus': 14,
        'cores': 12.4,
        'own_cores': 3 + cores,
        'memory_bytes': 31 << 30,
        'memory_total_bytes': 36 << 30,
        'own_memory_bytes': 4 << 30,
        'groups': [
          group('session', more: {'session': 'a'}),
          group(
            'device',
            cores: cores,
            more: {
              'device': 'S',
              'platform': 'ios_simulator',
              'title': 'iPhone 17',
            },
          ),
          group(
            'build_daemon',
            more: {
              'name': 'gradle',
              'processes': [
                {'pid': 41, 'started_at': fixedCapturedAt},
                {'pid': 42, 'started_at': fixedCapturedAt},
              ],
            },
          ),
        ],
      },
      'device_leases': <Object?>[],
      'device_shutdowns': shutdowns,
    };

    Future<TestGesture> openRow(WidgetTester tester, String label) async {
      await open(
        tester,
        snapshot: world(),
        side: WindowSide.right,
        withCentre: true,
      );
      return _cardOfSection(tester, find.text(label));
    }

    testWidgets('a simulator is turned off once the owner agrees', (
      tester,
    ) async {
      helper.reply('shut_down_device', {'device': 'S'});
      await openRow(tester, 'simulator iPhone 17, nobody\'s');
      Iterable<Object?> asked() => [
        for (final request in helper.requests)
          if (request.type == 'shut_down_device') request.payload,
      ];
      const off = Key('load-shut-down-load:device\u0000ios_simulator\u0000S');
      await tester.tap(find.byKey(off));
      await tester.pumpAndSettle();
      expect(find.text('Turn off the simulator iPhone 17?'), findsOneWidget);
      expect(asked(), isEmpty);
      await tester.tap(find.byKey(const Key('shut-down-confirm')));
      await tester.pumpAndSettle();
      expect(asked(), [
        {'device': 'S', 'lease': null},
      ]);

      helper.publish(
        world(
          cores: 2.5,
          shutdowns: [
            {'device': 'S', 'failed': false},
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('turning off'), findsOneWidget);
      helper.publish(world(cores: 2.6));
      await tester.pumpAndSettle();
      expect(find.text('2.6'), findsOneWidget);
    });

    testWidgets('a run that waits has its name, and the question of a device '
        'names those that go', (tester) async {
      Map<String, Object?> run(String token, String label) => {
        'token': token,
        'session': 'a',
        'cwd': '/p',
        'label': label,
        'command': [label],
        'since': fixedCapturedAt,
      };
      final world_ = world();
      final load = world_['machine_load']! as Map<String, Object?>;
      await open(
        tester,
        snapshot: {
          ...world_,
          'load_desk': {
            'held': false,
            'places': 2,
            'files': true,
            'holders': [
              {...run('t1', 'pausing'), 'place': 1, 'pausing': true},
              {
                ...run('t2', 'build'),
                'place': 2,
                'held_since': fixedCapturedAt,
              },
            ],
            'waiting': [
              {...run('t3', 'later'), 'position': 1},
            ],
            'outside': [
              {
                'kind': 'session_run',
                'key': '9-1',
                'session': 'a',
                'cwd': '/p',
                'command': ['flutter', 'test'],
                'since': fixedCapturedAt,
                'noticed_at': fixedCapturedAt,
                'cores': 3.0,
                'why': 'no_wrapper',
              },
            ],
            'orders': 0,
          },
          'device_leases': [
            {
              'device': 'S',
              'platform': 'ios',
              'title': 'iPhone 17',
              'holder': {
                'kind': 'session',
                'vendor': 'codex',
                'name': 'hb#103',
                'row_id': 'a',
                'live': true,
              },
              'until': '2099-08-20T01:00:00Z',
              'apps': <Object?>[],
              'taken_at': fixedCapturedAt,
              'waiting': <Object?>[],
            },
          ],
          'machine_load': {
            ...load,
            'groups': [
              ...load['groups']! as List<Object?>,
              group('run', more: {'session': 'a', 'token': 't3'}),
            ],
          },
        },
        side: WindowSide.right,
        withCentre: true,
      );
      await tester.tap(find.byKey(const Key('load-fold-load:session\u0000a')));
      await tester.pumpAndSettle();
      expect(find.text('run: later'), findsOneWidget);
      // It runs nothing yet: its card says so and has nothing to press.
      final mouse = await _cardOfSection(tester, find.text('run: later'));
      expect(find.textContaining('No. 1 in the queue'), findsOneWidget);
      expect(find.byKey(const Key('load-card-stop-t3')), findsNothing);
      expect(find.byKey(const Key('load-card-pause-t3')), findsNothing);
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      await _cardOfSection(
        tester,
        find.textContaining('simulator iPhone'),
        mouse: mouse,
      );
      await tester.tap(
        find.byKey(
          const Key('load-shut-down-load:device\u0000ios_simulator\u0000S'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'hb#103 has runs going now, maybe on this device: '
          'build, flutter test.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a build daemon is stopped by the question of processes', (
      tester,
    ) async {
      await openRow(tester, 'Gradle daemon');
      await tester.tap(
        find.byKey(const Key('load-stop-load:build_daemon\u0000gradle')),
      );
      await tester.pump();
      await tester.pump();
      final asked = helper.requests.lastWhere(
        (request) => request.type.startsWith('prepare_'),
      );
      expect('${asked.payload}', allOf(contains('41'), contains('42')));
    });
  });

  /// A project's queue, in the tab of its own (task 544): its presses go
  /// through the panel to the helper, a stop and a removal after a question.
  group('queues', () {
    const id = '/p/app\u0000landing';

    Map<String, Object?> holder({bool stopping = false}) => {
      'token': 't1',
      'place': 1,
      'cwd': '/p/app',
      'label': 'land.sh',
      'command': ['scripts/land.sh'],
      'since': fixedCapturedAt,
      'held_since': fixedCapturedAt,
      'stopping': stopping,
    };

    /// The panel with every block of it, the centre on a console of `/p/app`.
    Future<AppController> openQueues(
      WidgetTester tester, {
      List<Object?> queues = const [],
      List<Object?> proposals = const [],
    }) async {
      final shownProject = ShownProject()..show('/p/app');
      addTearDown(shownProject.dispose);
      final controller = await open(
        tester,
        withCentre: true,
        shownProject: shownProject,
        snapshot: snapshotJson(queues: queues, queueProposals: proposals),
      );
      // Every block shares the side here, and squeezed among them this one
      // shows its heading alone; in the window it has its tab to itself.
      tester.view.physicalSize = const Size(1200, 2000);
      await tester.pumpAndSettle();
      return controller;
    }

    List<Map<String, Object?>> asked(String type) => [
      for (final request in helper.requests)
        if (request.type == type) request.payload,
    ];

    Future<void> press(WidgetTester tester, Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    testWidgets('a command is stopped after a question about a command', (
      tester,
    ) async {
      helper.reply('stop_load_run', {'signalled': true});
      await openQueues(
        tester,
        queues: [
          queueJson(holders: [holder()]),
        ],
      );
      await press(tester, find.byTooltip('Stop the command'));
      expect(find.text('Stop the command?'), findsOneWidget);
      expect(
        find.text('The terminal stays: the command in it ends with code 143.'),
        findsOneWidget,
      );
      expect(asked('stop_load_run'), isEmpty);
      await press(
        tester,
        find.widgetWithText(FilledButton, 'Stop the command'),
      );
      expect(asked('stop_load_run'), [
        {
          'token': 't1',
          'queue': {'project': '/p/app', 'name': 'landing'},
        },
      ]);
    });

    testWidgets('a queue is removed from its card, after a question', (
      tester,
    ) async {
      helper.reply('remove_queue', <String, Object?>{});
      await openQueues(tester, queues: [queueJson()]);
      final name = find.text('landing');
      await tester.ensureVisible(name);
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(name));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byType(QueueHoverCard), findsOneWidget);
      await tester.tap(find.byKey(const Key('queue-remove-$id')));
      await tester.pumpAndSettle();
      expect(find.byType(QueueHoverCard), findsNothing);
      expect(find.text('Remove queue landing?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(asked('remove_queue'), isEmpty);

      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      await mouse.moveTo(tester.getCenter(name));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('queue-remove-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove the queue'));
      await tester.pumpAndSettle();
      expect(asked('remove_queue'), [
        {'project': '/p/app', 'name': 'landing'},
      ]);
    });

    testWidgets('what a session asks is answered from the block', (
      tester,
    ) async {
      helper.reply('answer_queue_proposal', <String, Object?>{});
      await openQueues(tester, proposals: [queueProposalJson()]);
      await tester.pump(const Duration(seconds: 1));
      await press(tester, find.byKey(const Key('queue-allow-ask-1')));
      expect(asked('answer_queue_proposal'), [
        {'id': 'ask-1', 'allow': true},
      ]);
    });
  });

  /// The runs of the helper's load desk, on the Queues tab (tasks 151 and
  /// 547): the hold in the heading and the stop on a holder's row go through
  /// the panel to the helper, each shown at once, the stop after a question.
  group('load desk', () {
    Map<String, Object?> holder({bool stopping = false}) => {
      'token': 't1',
      'place': 1,
      'cwd': '/nowhere/saqlume',
      'label': 'check.sh',
      'command': ['scripts/check.sh'],
      'since': '2026-08-20T00:00:00Z',
      'held_since': '2026-08-20T00:01:00Z',
      'stopping': stopping,
    };

    Map<String, Object?> desk({
      bool held = false,
      List<Map<String, Object?>> holders = const [],
      List<String> waiting = const [],
      List<Map<String, Object?>> standing = const [],
    }) => {
      'held': held,
      'places': 2,
      'share': {'cpus': 7, 'memory_mb': 16384},
      'files': true,
      'holders': holders,
      'waiting': [
        for (final (at, token) in waiting.indexed)
          {
            'token': token,
            'position': at + 1,
            'cwd': '/nowhere/saqlume',
            'label': 'run $token',
            'command': ['swift', 'test'],
            'since': '2026-08-20T00:00:00Z',
          },
      ],
      'standing': standing,
      'outside': <Object?>[],
      'orders': 0,
    };

    Finder loadBlock() => find.ancestor(
      of: find.text('Runs'),
      matching: find.byType(LoadDeskBlock),
    );

    Future<void> press(WidgetTester tester, Key key) async {
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    List<Map<String, Object?>> asked(String type) => [
      for (final request in helper.requests)
        if (request.type == type) request.payload,
    ];

    /// The owner's word of 2026-12-28: with no run it says so, for a heading
    /// alone looks like a folded block.
    testWidgets('stands named «Runs», and says so when there are none', (
      tester,
    ) async {
      final none = find.descendant(
        of: loadBlock(),
        matching: find.text('No runs'),
      );
      await open(tester, snapshot: snapshotJson(loadDesk: desk()));
      // Every block shares the side here, and squeezed among them this one
      // shows its heading alone; in the window it has its tab.
      tester.view.physicalSize = const Size(1200, 2000);
      await tester.pumpAndSettle();
      expect(none, findsOneWidget);
      helper.publish(snapshotJson(loadDesk: desk(holders: [holder()])));
      await tester.pumpAndSettle();
      expect(loadBlock(), findsOneWidget);
      expect(none, findsNothing);
      helper.publish(snapshotJson(loadDesk: desk(held: true)));
      await tester.pumpAndSettle();
      expect(none, findsOneWidget);
      // No desk: the one line, and still the block.
      helper.publish(snapshotJson());
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: loadBlock(),
          matching: find.text('The helper keeps no queue'),
        ),
        findsOneWidget,
      );
      expect(
        find.byTooltip(
          'The helper keeps no queue: saqlume-run starts commands at once, '
          'checks take the file queue',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the hold: «held» at once, the helper told, and let go the '
        'same way', (tester) async {
      helper
        ..reply('set_load_hold', {'held': true, 'changed': true, 'saved': true})
        ..hold('set_load_hold');
      await open(
        tester,
        snapshot: snapshotJson(loadDesk: desk(holders: [holder()])),
      );
      // A pump, not a settling: the helper thinks while the case looks, and
      // a settling would wait out the request's limit.
      await tester.ensureVisible(find.byKey(const Key('load-hold')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('load-hold')));
      await tester.pump();
      expect(find.byKey(const Key('load-busy-hold')), findsOneWidget);
      expect(asked('set_load_hold'), [
        {'held': true},
      ]);
      expect(find.text('held'), findsOneWidget);
      helper.letGo('set_load_hold');
      helper.publish(snapshotJson(loadDesk: desk(held: true)));
      await tester.pumpAndSettle();
      expect(find.text('held'), findsOneWidget);

      helper.reply('set_load_hold', {
        'held': false,
        'changed': true,
        'saved': true,
      });
      await press(tester, const Key('load-hold'));
      expect(asked('set_load_hold').last, {'held': false});
      helper.publish(snapshotJson(loadDesk: desk()));
      await tester.pumpAndSettle();
      expect(find.text('held'), findsNothing);
    });

    /// The card of a run is about the run by its key, and the run that ends
    /// takes its row and its card: the block closes the panel's card, by the
    /// owner's word of 2026-12-14 — the rows are not held under the pointer.
    testWidgets('a run that ends under its card takes the card with it', (
      tester,
    ) async {
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(loadDesk: desk(holders: [holder()])),
      );
      final run = find.byKey(const ValueKey('run:t1'));
      await tester.ensureVisible(run);
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(run));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byType(LoadRunHoverCard), findsOneWidget);
      expect(find.byType(HoverCardButtons), findsOneWidget);

      helper.publish(snapshotJson(loadDesk: desk()));
      await tester.pumpAndSettle();
      expect(run, findsNothing);
      // Closed, not standing empty with its edge of buttons.
      expect(find.byType(LoadRunHoverCard), findsNothing);
      expect(find.byType(HoverCardButtons), findsNothing);
    });

    /// The owner's words (task 526): «карточка при смене позиции не должна
    /// перемещаться, чтобы кнопки не скакали под указателем».
    group('the order of the waiting', () {
      final card = find.byType(LoadRunHoverCard);
      Finder row(String token) => find.byKey(ValueKey('run:$token'));
      Finder up(String token) => find.byKey(Key('load-up-$token'));

      List<String> order(WidgetTester tester, List<String> tokens) =>
          [...tokens.where((token) => row(token).evaluate().isNotEmpty)]..sort(
            (a, b) => tester
                .getTopLeft(row(a))
                .dy
                .compareTo(tester.getTopLeft(row(b)).dy),
          );

      /// Opens the card of [token] and brings the mouse onto its «Up».
      Future<TestGesture> ontoUp(WidgetTester tester, String token) async {
        await tester.ensureVisible(row(token));
        await tester.pumpAndSettle();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(row(token)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(card, findsOneWidget);
        await mouse.moveTo(tester.getCenter(up(token)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(card, findsOneWidget);
        return mouse;
      }

      testWidgets('presses one after another by a mouse that stands still '
          'take the run to the top, and its card stays', (tester) async {
        helper.reply('set_load_order', {
          'changed': true,
          'saved': true,
          'orders': 1,
        });
        final tokens = ['a', 'b', 'c', 'd', 'e'];
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(loadDesk: desk(waiting: tokens)),
        );
        final mouse = await ontoUp(tester, 'e');
        final button = tester.getCenter(up('e'));
        final stood = tester.getRect(card);
        final rowStood = tester.getTopLeft(row('e')).dy;
        for (var press = 0; press < 4; press += 1) {
          await mouse.down(button);
          await tester.pump();
          await mouse.up();
          await tester.pump();
          await tester.pump();
          expect(tester.getCenter(up('e')), button, reason: 'press $press');
        }
        expect(order(tester, tokens), ['e', 'a', 'b', 'c', 'd']);
        expect(asked('set_load_order').last, {
          'order': ['e', 'a', 'b', 'c', 'd'],
        });
        expect(tester.getTopLeft(row('e')).dy, lessThan(rowStood));
        expect(tester.getRect(card).topLeft, stood.topLeft);

        // Nowhere further: the button rests where it was, and a press on it
        // asks for nothing.
        final sent = asked('set_load_order').length;
        await mouse.down(button);
        await mouse.up();
        helper.publish(
          snapshotJson(loadDesk: desk(waiting: ['e', 'a', 'b', 'c', 'd'])),
        );
        await tester.pumpAndSettle();
        expect(asked('set_load_order'), hasLength(sent));
        expect(tester.getCenter(up('e')), button);

        // Off the card and the side, the card goes as any other.
        await mouse.moveTo(const Offset(1000, 600));
        await tester.pump(Duration.zero);
        await tester.pumpAndSettle();
        expect(card, findsNothing);
      });

      testWidgets('a paused run let go under its card: neither the queue nor '
          'its place brings another button under the pointer', (tester) async {
        helper.reply('set_load_order', {
          'changed': true,
          'saved': true,
          'orders': 1,
        });
        final paused = {
          ...holder(),
          'token': 'x',
          'stood_at': '2026-08-20T00:02:00Z',
          'by': ['owner'],
        };
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            loadDesk: desk(standing: [paused], waiting: ['a']),
          ),
        );
        await tester.ensureVisible(row('x'));
        await tester.pumpAndSettle();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(row('x')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        final stop = find.byKey(const Key('load-card-stop-x'));
        final spot = tester.getCenter(stop);
        await mouse.moveTo(spot);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        helper.publish(snapshotJson(loadDesk: desk(waiting: ['a', 'x'])));
        await tester.pumpAndSettle();
        expect(tester.getCenter(stop), spot);
        expect(
          tester.getTopLeft(up('x')).dy,
          greaterThan(tester.getRect(stop).bottom - 1),
        );
        await mouse.down(spot);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(asked('set_load_order'), isEmpty);
        expect(find.byType(Dialog), findsNothing);

        helper.publish(
          snapshotJson(
            loadDesk: desk(
              holders: [
                {...holder(), 'token': 'x', 'pausable': true},
              ],
              waiting: ['a'],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(stop), spot);
        expect(up('x'), findsNothing);
      });

      testWidgets('a run gone past the edge of the list keeps its card while '
          'the pointer is on it', (tester) async {
        final others = [
          for (var at = 0; at < 60; at += 1)
            {
              ...holder(),
              'token': 'r$at',
              'stood_at': '2026-08-20T00:02:00Z',
              'by': ['owner'],
            },
        ];
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            loadDesk: desk(standing: others, waiting: ['a', 'x']),
          ),
        );
        final mouse = await ontoUp(tester, 'x');
        final button = tester.getCenter(up('x'));
        final list = find.ancestor(
          of: row('x'),
          matching: find.byType(Scrollable),
        );
        final seenFrom = tester.getTopLeft(list.first).dy;
        helper.publish(
          snapshotJson(
            loadDesk: desk(
              holders: [
                {...holder(), 'token': 'x'},
              ],
              standing: others,
              waiting: ['a'],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(row('x')).dy, lessThan(seenFrom));
        expect(card, findsOneWidget);
        expect(tester.getCenter(up('x')), button);

        await mouse.moveTo(const Offset(1000, 600));
        await tester.pump(Duration.zero);
        await tester.pumpAndSettle();
        expect(card, findsNothing);
      });

      testWidgets('the queue that moves by itself, and the place the run is '
          'given, leave the card and its buttons where they are', (
        tester,
      ) async {
        await open(
          tester,
          withCentre: true,
          snapshot: snapshotJson(
            loadDesk: desk(holders: [holder()], waiting: ['a', 'b', 'c']),
          ),
        );
        await ontoUp(tester, 'c');
        final button = tester.getCenter(up('c'));
        final rowStood = tester.getTopLeft(row('c')).dy;
        helper.publish(snapshotJson(loadDesk: desk(waiting: ['c'])));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(row('c')).dy, isNot(rowStood));
        expect(tester.getCenter(up('c')), button);

        helper.publish(
          snapshotJson(
            loadDesk: desk(
              holders: [
                {...holder(), 'token': 'c'},
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(card, findsOneWidget);
        expect(tester.getCenter(up('c')), button);
        expect(
          tester.getTopLeft(find.byKey(const Key('load-card-stop-c'))).dy,
          greaterThan(button.dy),
          reason: 'the stop does not come under the pointer',
        );
      });
    });

    testWidgets('the stop asks first: «Cancel» sends nothing, «Stop the run» '
        'sends its token and the row stops at once; the second press kills, '
        'after its own question', (tester) async {
      helper.reply('stop_load_run', {
        'kill': false,
        'told': true,
        'signalled': 3,
      });
      await open(
        tester,
        withCentre: true,
        snapshot: snapshotJson(loadDesk: desk(holders: [holder()])),
      );
      await press(tester, const Key('load-stop-t1'));
      expect(find.byType(Dialog), findsOneWidget);
      final cancel = find.widgetWithText(TextButton, 'Cancel');
      expect(tester.widget<TextButton>(cancel).autofocus, isTrue);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(asked('stop_load_run'), isEmpty);

      await press(tester, const Key('load-stop-t1'));
      await tester.tap(find.widgetWithText(FilledButton, 'Stop the run'));
      await tester.pumpAndSettle();
      expect(asked('stop_load_run'), [
        {'token': 't1'},
      ]);
      expect(find.text('stopping'), findsOneWidget);

      helper
        ..reply('stop_load_run', {'kill': true, 'told': true, 'signalled': 3})
        ..publish(
          snapshotJson(loadDesk: desk(holders: [holder(stopping: true)])),
        );
      await tester.pumpAndSettle();
      await press(tester, const Key('load-stop-t1'));
      expect(find.textContaining('saqlume will send KILL'), findsOneWidget);
      final leave = find.widgetWithText(TextButton, 'Leave them running');
      expect(tester.widget<TextButton>(leave).autofocus, isTrue);
      await tester.tap(find.widgetWithText(FilledButton, 'Kill'));
      await tester.pumpAndSettle();
      // The helper kills a run it stops a second time: the same request.
      expect(asked('stop_load_run'), [
        {'token': 't1'},
        {'token': 't1'},
      ]);
    });
  });
}

/// The names the panel drew in its list, in the order it drew them.
///
/// Scoped to the blocks: the hover card at the foot of the window says the name
/// of the row under the pointer too, and it is not a row.
Iterable<String?> _names(WidgetTester tester, Set<String> wanted) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byType(CompactBlock),
        matching: find.byType(Text),
      ),
    )
    .map((text) => text.data)
    .where(wanted.contains);

/// A row of the list by its label, as opposed to the same words in the card.
/// What a session's row says at its right edge, its words apart: the share
/// of a core.
String _load(WidgetTester tester, String id) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(Key('row-load-$id')),
        matching: find.byType(Text),
      ),
    )
    .map((text) => text.data)
    .join(' ');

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

/// Where a row's label starts, which is how far in the row stands.
double _labelLeft(WidgetTester tester, String label) =>
    tester.getTopLeft(_row(label)).dx;

/// Where a row's mark stands, which is the other half of the same question: a
/// row that steps under another takes its mark column with it.
double _markLeft(WidgetTester tester, String key) =>
    tester.getTopLeft(find.byKey(Key(key))).dx;

/// What colour a row's name is drawn in, which is how the panel says whether
/// anything is still moving in that session.
Color? _nameColour(WidgetTester tester, String name) =>
    tester.widget<Text>(_row(name)).style?.color;

/// The headings of the sections in the agents block, in the order they stand,
/// found by the key each section's heading carries.
final _sectionHeadings = find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith('section-heading-'),
);

/// The headings in order, each its name and, when some of its rows are put
/// away, «+N» after a space.
List<String> _headings(WidgetTester tester) => [
  for (var at = 0; at < _sectionHeadings.evaluate().length; at++)
    [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: _sectionHeadings.at(at),
          matching: find.byType(Text),
        ),
      ))
        text.data!,
    ].join(' '),
];

/// Carries the heading under [heading] with the mouse to [to], and holds it
/// there: the gesture is the caller's to let go.
Future<TestGesture> _carry(
  WidgetTester tester,
  Finder heading,
  Offset to,
) async {
  final from = tester.getCenter(heading);
  final mouse = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
  addTearDown(mouse.removePointer);
  await tester.pump();
  // Past the slop first, which tells a carry from a press.
  await mouse.moveBy(Offset(0, to.dy < from.dy ? -20 : 20));
  await tester.pump();
  await mouse.moveTo(to);
  await tester.pump();
  return mouse;
}

/// Brings the mouse, [mouse] or a new one, onto the section's heading
/// [heading] and waits for its card to open beside the side.
Future<TestGesture> _cardOfSection(
  WidgetTester tester,
  Finder heading, {
  TestGesture? mouse,
}) async {
  var pointer = mouse;
  if (pointer == null) {
    pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
  }
  await pointer.moveTo(tester.getCenter(heading));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
  return pointer;
}

/// What carries the heading under [heading] with the mouse, if anything does.
Finder _carried(Finder heading) => find.ancestor(
  of: heading,
  matching: find.byWidgetPredicate((widget) => widget is Draggable),
);

/// The name on a section's heading, and not a row's of the same words.
Finder _heading(String name) =>
    find.descendant(of: _sectionHeadings, matching: find.text(name));

/// What colour a section's heading is written in, which is how the block says
/// who made the section.
Color? _headingColour(WidgetTester tester, String heading) =>
    tester.widget<Text>(find.text(heading)).style?.color;

/// Whether [what] is drawn faded, as what stands in a section the owner hid
/// is. The panel fades everything at once when its rows are stale, and that
/// one stands at full strength in every case here.
bool _faded(Finder what) => find
    .ancestor(
      of: what,
      matching: find.byWidgetPredicate(
        (widget) => widget is Opacity && widget.opacity < 1,
      ),
    )
    .evaluate()
    .isNotEmpty;

/// How many sessions the control in the agents block's heading says he
/// stopped watching or hid and are out of sight, and nothing when it says no
/// such number.
String? _mutedCount(WidgetTester tester) =>
    _awayCount(tester, 'agents-away-not-watched');

String? _awayCount(WidgetTester tester, String key) {
  final count = find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(Text),
  );
  if (count.evaluate().isEmpty) return null;
  return tester.widget<Text>(count).data;
}

/// The control in the agents block's heading that steps it through its views.
BlockAction _view(WidgetTester tester) =>
    tester.widget<BlockAction>(find.byKey(const Key('agents-view')));

/// A sign of the panel's own hand, found by what it is.
Finder _sign(AgentSign sign) => find.byWidgetPredicate(
  (widget) => widget is AgentMark && widget.sign == sign,
);

AgentSign _viewSign(WidgetTester tester) => tester
    .widget<AgentMark>(
      find.descendant(
        of: find.byKey(const Key('agents-view')),
        matching: find.byType(AgentMark),
      ),
    )
    .sign;

/// What the questions of task 193 say of a session's turn and of what it
/// holds.
const _midTurnRemoved =
    'The session is mid-turn: Claude Code stops it, and the answer it began '
    'is lost.';
const _processRuns = 'Claude Code stops its process first.';

/// The one line the questions that delete and unload a session name what it
/// holds in (task 395), for [_heldItems].
const _heldLetGoBrief = 'Holds: epic 186, task 170. They will be let go.';
const _heldStaysBrief = "Holds: epic 186, task 170. They stay the session's.";
const _heldStays =
    "They stay the session's: bring the conversation back, and the session "
    'goes on with them.';

const List<TrackerHeldItem> _heldItems = [
  (
    project: '/Users/owner/dev/app',
    kind: TrackerHeldKind.epic,
    number: 186,
    title: 'Owner words',
    stage: null,
  ),
  (
    project: '/Users/owner/dev/app',
    kind: TrackerHeldKind.task,
    number: 170,
    title: 'Exact accept word',
    stage: 'Design',
  ),
];

/// The window's trackers as the panel's questions ask them: what [items]
/// says, and what was let go.
final class _Holding extends ChangeNotifier implements TrackerHolding {
  List<TrackerHeldItem> items = const [];

  /// What a row by each conversation holds, when it is not [items].
  Map<String, List<TrackerHeldItem>> byConversation = const {};
  final List<AgentSession> askedOf = [];
  final List<List<AgentSession>> released = [];

  @override
  List<TrackerHeldItem> heldBy(AgentSession row) {
    askedOf.add(row);
    return byConversation[row.conversationId ?? row.threadId] ?? items;
  }

  @override
  Future<void> release(List<AgentSession> rows) async {
    released.add(rows);
  }

  /// A tracker read since: listeners hear of it.
  void put(List<TrackerHeldItem> next) {
    items = next;
    notifyListeners();
  }
}

class _RecordingHost implements PanelHost {
  final List<DashboardSection> sections = [];
  final List<DashboardAnchor?> anchors = [];

  /// The incident each opening was for, null for none.
  final List<String?> incidents = [];

  /// The folder and the session each opening was about, when it was about one.
  final List<(String?, String?)> subjects = [];
  final List<String> activations = [];

  /// The job of each activation, null for a row that has none.
  final List<String?> activationJobs = [];

  /// The job of each conversation the panel asked the host's console for.
  final List<String> consoles = [];

  /// What each of those was asked to type, when it was asked to.
  final List<String> typed = [];

  /// Whether each of [typed] was to be sent with Return.
  final List<bool> sent = [];

  /// The terminal of each conversation the console was asked to close for.
  final List<String> closedConsoles = [];

  /// The project each of [closedConsoles] was to leave its page of.
  final List<String?> closedProjects = [];

  /// The job of each conversation whose console was asked to close.
  final List<String> closedJobs = [];

  /// Whether a console shows the job a close is asked for.
  var consoleShowsJob = true;
  var terminalFound = false;

  /// The folder of each project whose page was asked for.
  final List<String> projects = [];

  @override
  void showProject(String folder) => projects.add(folder);

  @override
  void openSection(
    DashboardSection section, {
    DashboardAnchor? anchor,
    String? folder,
    String? session,
    String? incident,
  }) {
    sections.add(section);
    anchors.add(anchor);
    incidents.add(incident);
    if (folder != null || session != null) subjects.add((folder, session));
  }

  @override
  Future<bool> activateTerminal(
    String tty, {
    String? job,
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async {
    activations.add(tty);
    activationJobs.add(job);
    if (typing != null) {
      typed.add(typing);
      sent.add(send);
    }
    return terminalFound;
  }

  /// tty → the job the app's console on it shows.
  final Map<String, String> consoleJobs = {};

  @override
  bool showsAnotherJob(String tty, String job) => switch (consoleJobs[tty]) {
    final shown? => shown != job,
    null => false,
  };

  @override
  Future<bool> openConsole(
    String jobId, {
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async {
    consoles.add(jobId);
    if (typing != null) {
      typed.add(typing);
      sent.add(send);
      drops.add(onDropped);
    }
    return true;
  }

  /// What a console would call for each of [typed] it gave up on.
  final List<void Function()?> drops = [];

  @override
  Future<bool> closeConsole(String tty, {String? project}) async {
    closedConsoles.add(tty);
    closedProjects.add(project);
    return true;
  }

  @override
  Future<bool> closeConsoleShowing(String jobId) async {
    if (consoleShowsJob) closedJobs.add(jobId);
    return consoleShowsJob;
  }

  /// tty → what the bottom terminal of its console runs.
  final Map<String, List<String>> busy = {};

  @override
  Future<List<String>> busyCommandsOn(String tty) async =>
      busy[tty] ?? const [];

  /// job → what the bottom terminal of the console showing it runs.
  final Map<String, List<String>> busyJobs = {};

  @override
  Future<List<String>> busyCommandsShowing(String jobId) async =>
      busyJobs[jobId] ?? const [];

  /// The job of each «Удалить» that reached the host.
  final List<String> removals = [];

  /// The project each «Удалить» told with its job (task 342).
  final List<String?> removedProjects = [];

  /// What every one of them comes to.
  JobRemoval removal = const JobRemoved();

  /// When set, what they come to once the case says so: Claude Code still
  /// deleting.
  Completer<JobRemoval>? answer;

  /// The window's trackers, none unless the case gives them.
  TrackerHolding? holding;

  @override
  TrackerHolding? get trackerHolding => holding;

  /// The rows that go by themselves, by id.
  final finishedRows = <String>{};

  @override
  bool hasFinished(AgentSession session) => finishedRows.contains(session.id);

  /// What each row waits for the owner on, by id.
  final decisions = <String, List<SessionDecision>>{};

  @override
  List<SessionDecision> decisionsOf(AgentSession session) =>
      decisions[session.id] ?? const [];

  @override
  Future<JobRemoval> removeJob(String jobId, {String? project}) async {
    removals.add(jobId);
    removedProjects.add(project);
    return await answer?.future ?? removal;
  }

  /// The thread of each «Удалить» on a codex thread that reached the host.
  final List<String> threadRemovals = [];

  /// The project and the window's terminal each of them told (task 342).
  final List<String?> threadProjects = [];
  final List<String?> threadTtys = [];

  @override
  void closeCodexWindow(String tty, {String? project}) {}

  @override
  Future<JobRemoval> removeThread(
    String threadId, {
    String? project,
    String? tty,
  }) async {
    threadRemovals.add(threadId);
    threadProjects.add(project);
    threadTtys.add(tty);
    return await answer?.future ?? removal;
  }

  /// The job of each «Выгрузить» that reached the host.
  final List<String> unloads = [];

  /// What every one of them comes to.
  JobUnload unload = const JobUnloaded();

  /// Held open when set: what every one of them comes to once it completes.
  Completer<JobUnload>? unloadAnswer;

  @override
  Future<JobUnload> unloadJob(String jobId) async {
    unloads.add(jobId);
    return unloadAnswer?.future ?? unload;
  }

  /// The logins the window's new session dialog offers.
  List<LaunchLogin> logins = const [];

  @override
  List<LaunchLogin> get shownLogins => logins;

  /// The job and the login of each move that reached the host.
  final List<(String, LaunchLogin)> moves = [];

  /// What every one of them comes to.
  JobLoginChange wake = const JobLoginChanged();

  /// Held open when set: what every move comes to once it completes.
  Completer<JobLoginChange>? wakeAnswer;

  @override
  Future<JobLoginChange> moveJobUnder(String jobId, LaunchLogin login) async {
    moves.add((jobId, login));
    return wakeAnswer?.future ?? wake;
  }

  /// The job and the login of each restart that reached the host.
  final List<(String, LaunchLogin)> restarts = [];

  @override
  Future<JobLoginChange> restartJobUnder(
    String jobId,
    LaunchLogin login,
  ) async {
    restarts.add((jobId, login));
    return wake;
  }

  /// Every new session the panel asked the window for.
  final List<NewSessionStart> starts = [];

  @override
  void newSession(NewSessionStart start) => starts.add(start);

  /// The presses of the terminals' buttons and rows, in order: `new`,
  /// `show <id>`, `close <id>`.
  final List<String> terminalPresses = [];

  /// What each terminal's shell runs, by id, for «×» to ask about.
  final Map<String, List<String>> terminalBusy = {};

  @override
  void newTerminal() => terminalPresses.add('new');

  @override
  void showTerminal(String id) => terminalPresses.add('show $id');

  @override
  Future<List<String>> busyCommandsOfTerminal(String id) async =>
      terminalBusy[id] ?? const [];

  /// The terminals that hold output, for the bin to ask about.
  final Set<String> terminalOutput = {};

  @override
  bool terminalKeepsOutput(String id) => terminalOutput.contains(id);

  @override
  void closeTerminal(String id) => terminalPresses.add('close $id');

  @override
  void newTerminalBeside(String id) => terminalPresses.add('beside $id');

  @override
  void newTerminalIn(String folder) => terminalPresses.add('in $folder');

  @override
  void revealTerminal(String id) => terminalPresses.add('reveal $id');

  /// The folders «Show in Finder» asked for, in order.
  final revealedFolders = <String>[];

  /// The folder and thread of each codex conversation a row resumed.
  final resumedThreads = <({String folder, String thread})>[];

  @override
  void revealFolder(String folder) => revealedFolders.add(folder);

  @override
  void openAddress(Uri address) {}

  /// The editors the panel sees: none unless a case gives some.
  @override
  CodeEditors codeEditors = CodeEditors.none;

  /// The folder of each press on </>.
  final List<String> editorFolders = [];

  @override
  Future<void> openInEditor(BuildContext context, String folder) async =>
      editorFolders.add(folder);

  @override
  void showLaunch(String id) {}

  @override
  void resumeThread(String folder, String thread) =>
      resumedThreads.add((folder: folder, thread: thread));
}

/// The lines of the session's card that [test] picks, apart from the words of
/// the buttons at its foot: those name what a press does, and say nothing
/// about the session.
Finder _cardFacts(bool Function(Text line) test) => find.descendant(
  of: find.byType(AgentHoverCard),
  matching: find.byElementPredicate(
    (element) =>
        element.widget is Text &&
        test(element.widget as Text) &&
        element.findAncestorWidgetOfExactType<CardActions>() == null,
  ),
);

/// The sign drawn inside the control keyed [key]: a row's button or the
/// block heading's.
AgentSign _signIn(WidgetTester tester, String key) => tester
    .widget<AgentMark>(
      find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(AgentMark),
      ),
    )
    .sign;

/// The canvas of the mark under [mark]: whether something on it is drawn in
/// [ink]. The alpha is let go: the steam of a cup at work fades as it rises.
/// A recorded paint keeps its channels as floats, so they are compared as
/// bytes.
void _expectInkOn(WidgetTester tester, Finder mark, Color ink) => expect(
  tester.renderObject(
    find.descendant(of: mark, matching: find.byType(CustomPaint)).first,
  ),
  paints..something(
    (_, arguments) => arguments.any(
      (part) =>
          part is Paint &&
          part.color.toARGB32() & 0xFFFFFF == ink.toARGB32() & 0xFFFFFF,
    ),
  ),
);

/// A block holding its rows still: the line round it, which every held block
/// draws and its icicles hang from.
final _held = find.byKey(const ValueKey('block-frame'));

/// The line round the processes block alone: the blocks above the one under
/// the pointer are held too, and draw it as well.
final _heldProcesses = find.descendant(
  of: find.byType(ConsumersBlock),
  matching: _held,
);
