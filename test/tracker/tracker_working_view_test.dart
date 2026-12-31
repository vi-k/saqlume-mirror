import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/held_plates.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/block_colour.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart' show markCalling;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_epic_tasks.dart';
import 'package:saqlume/tracker/tracker_filter.dart' show TrackerEpicGroup;
import 'package:saqlume/tracker/tracker_sessions.dart';
import 'package:saqlume/tracker/tracker_stage_card.dart';
import 'package:saqlume/tracker/tracker_stage_pills.dart';
import 'package:saqlume/tracker/tracker_working_view.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';

const _cycle = [
  {'id': 'design', 'name': 'Design', 'gate': true},
  {'id': 'build', 'name': 'Build', 'gate': false},
  {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
];
const _epicCycle = [
  {'id': 'plan', 'name': 'Plan', 'gate': true},
  {'id': 'work', 'name': 'Work', 'gate': false},
];

const _releaseCycle = [
  {'id': 'changes', 'name': 'Changes', 'gate': false},
  {'id': 'compose', 'name': 'Compose', 'gate': true},
  {'id': 'publish', 'name': 'Publish', 'gate': false},
];

const _atGate = {'at_gate': 'compose'};

/// The tab «In Progress» of a project's page (task 532).
void main() {
  late FakeHelper helper;
  late DateTime now;
  late ProjectPageLayout page;
  late List<int> opened;
  late List<Map<String, Object?>> acts;
  late TrackerBook shownBook;
  Map<int, String>? stepsNow;

  /// The epic whose tab of tasks [show] shows in place of the page's, and
  /// whether the owner has gone to another tab; [again] draws it so.
  int? epicTab;
  var away = false;
  late VoidCallback again;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    helper = FakeHelper();
    now = DateTime(2026, 12, 26, 12);
    page = const ProjectPageLayout(tab: ProjectPageTab.working);
    opened = [];
    acts = [];
    stepsNow = null;
    epicTab = null;
    away = false;
    actionLog.writeTo(
      (line) => acts.add(jsonDecode(line) as Map<String, Object?>),
    );
  });
  tearDown(() => actionLog.writeTo(null));

  /// A case with the view's clock at [now], as its rows are dated: what is
  /// done stands for a day, and on the Mac's own clock the rows aged.
  void testAtNow(String name, WidgetTesterCallback body) => testWidgets(
    name,
    (tester) => withClock(Clock(() => now), () => body(tester)),
  );

  Map<String, Object?> item(
    int number, {
    String status = 'working',
    int? epic,
    bool isEpic = false,
    bool isRelease = false,
    String? folder,
    String? stage = 'build',
    Map<String, Object?> more = const {},
  }) => {
    'number': number,
    'folder': folder ?? (epic == null ? '$number-x' : '$epic-x/$number-x'),
    'is_epic': isEpic,
    'is_release': isRelease,
    'epic': ?epic,
    'title': 'Item $number',
    'status': isEpic || isRelease ? null : status,
    'order': number * 1024,
    if (status == 'working' || isEpic) 'session': 'claude $number',
    'stage': ?(isEpic ? 'work' : stage),
    ...more,
  };

  Map<String, Object?> row(
    int number, {
    String kind = 'task',
    String status = 'done',
    Duration ago = const Duration(hours: 1),
    int? epic,
  }) => {
    'number': number,
    'kind': kind,
    'status': status,
    'title': 'Old $number',
    'epic': ?epic,
    'path': '$number-old',
    'closed':
        '${now.subtract(ago).toUtc().toIso8601String().substring(0, 19)}Z',
    'cycle': kind == 'epic' ? _epicCycle : _cycle,
    'stage': kind == 'epic' ? 'work' : 'acceptance',
    'entered': kind == 'epic' ? ['plan', 'work'] : ['design', 'build'],
  };

  Future<void> show(
    WidgetTester tester, {
    List<Map<String, Object?>> items = const [],
    List<Map<String, Object?>> archive = const [],
    Map<int, String> steps = const {},
    bool archiveFails = false,
    Size size = const Size(900, 3000),
    WindowValues values = const WindowValues(),
  }) async {
    final root = Directory.systemTemp.createTempSync('saqlume-working');
    addTearDown(() => root.deleteSync(recursive: true));
    final project = root.resolveSymbolicLinksSync();
    Directory('$project/.git').createSync();
    Directory('$project/.saqlume/tracker').createSync(recursive: true);
    if (archiveFails) {
      helper.refuse(
        'tracker_archive',
        code: 'tracker_archive_failed',
        message: 'no',
      );
    } else {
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
      'items': items,
      'aliases': <String, Object?>{},
      'notes': null,
      'archive': {'version': 'v1', 'epics': <String, Object?>{}},
      'workflow': {
        'origin': 'standard',
        'problems': <Object?>[],
        'cycles': {
          'task': _cycle,
          'epic': _epicCycle,
          'release': _releaseCycle,
        },
      },
    });
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final book = TrackerBook(controller);
    addTearDown(book.dispose);
    shownBook = book;
    await tester.runAsync(() async {
      await controller.start();
      await book.watch(project);
      await pumpEventQueue();
    });
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WindowValuesScope(
        values: values,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: BlockColoursScope(
            chosen: const {
              CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.sky),
              CompactBlockKind.trackerBacklog: DrawerColour.hue(
                SectionHue.violet,
              ),
              CompactBlockKind.trackerDeferred: DrawerColour.hue(
                SectionHue.yellow,
              ),
            },
            onChoose: (_, _) {},
            session: null,
            child: Material(
              child: StatefulBuilder(
                builder: (context, setState) {
                  again = () => setState(() {});
                  void onPage(
                    ProjectPageLayout Function(ProjectPageLayout) change,
                  ) => setState(() => page = change(page));
                  return ListenableBuilder(
                    listenable: book,
                    builder: (context, _) => switch (epicTab) {
                      _ when away => const SizedBox.shrink(),
                      final epic? => TrackerEpicTasks(
                        book: book,
                        project: project,
                        epic: book
                            .list(project)!
                            .items
                            .firstWhere((item) => item.number == epic),
                        paint: const SectionPaint(
                          hue: SectionHue.sky,
                          step: 0,
                          byOwner: false,
                        ),
                        page: page,
                        onPage: onPage,
                        onOpen: opened.add,
                        onAddress: (_) {},
                        steps: stepsNow ?? steps,
                      ),
                      null => TrackerWorkingView(
                        book: book,
                        project: project,
                        page: page,
                        onPage: onPage,
                        onOpen: opened.add,
                        onAddress: (_) {},
                        steps: stepsNow ?? steps,
                      ),
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
  }

  /// The numbers of the plates and sections drawn, from the top.
  List<int> drawn(WidgetTester tester) {
    final found = <(Rect, int)>[];
    for (final element in find.byType(HeldTaskPlate).evaluate()) {
      final plate = element.widget as HeldTaskPlate;
      found.add((
        tester.getRect(find.byWidget(plate)),
        plate.keyed.task.number,
      ));
    }
    for (final element in find.byType(HeldSection).evaluate()) {
      final section = element.widget as HeldSection;
      found.add((
        tester.getRect(find.byWidget(section)),
        int.parse('${section.sectionKey}'.replaceAll(RegExp('[^0-9]'), '')),
      ));
    }
    found.sort((a, b) {
      final byTop = a.$1.top.compareTo(b.$1.top);
      return byTop != 0 ? byTop : a.$1.left.compareTo(b.$1.left);
    });
    return [for (final (_, number) in found) number];
  }

  HeldTaskPlate plate(WidgetTester tester, int number) => tester
      .widgetList<HeldTaskPlate>(find.byType(HeldTaskPlate))
      .singleWhere((plate) => plate.keyed.task.number == number);

  testAtNow('by number, an epic whole: its tasks at work, those pending, '
      'the deferred last, and those done but not dropped, the first '
      'closed first', (tester) async {
    await show(
      tester,
      items: [
        item(40),
        item(10, isEpic: true),
        item(12, epic: 10),
        item(11, epic: 10),
        item(13, epic: 10, status: 'deferred', stage: null),
        item(15, epic: 10, status: 'open', stage: null),
        item(5, status: 'review', stage: 'design'),
        item(6, status: 'open', stage: null),
      ],
      archive: [
        row(20, epic: 10, ago: const Duration(days: 9)),
        row(21, epic: 10, ago: const Duration(days: 3)),
        row(22, epic: 10, status: 'dropped'),
      ],
    );

    expect(drawn(tester), [5, 10, 11, 12, 15, 13, 20, 21, 40]);
    expect(find.text(words.trackerWorkingFold(2)), findsOneWidget);
    expect(find.text(words.trackerPendingFold(2)), findsOneWidget);
    expect(find.text(words.trackerClosedFold(2)), findsOneWidget);
  });

  testAtNow('each group stands in the colour of its block', (tester) async {
    await show(
      tester,
      items: [
        item(10, isEpic: true),
        item(11, epic: 10),
        item(12, epic: 10, status: 'open', stage: null),
        item(13, epic: 10, status: 'deferred', stage: null),
      ],
      archive: [row(20, epic: 10), row(30)],
    );

    CompactBlockKind? of(int number) => plate(tester, number).keyed.task.block;
    expect(of(11), CompactBlockKind.trackerWorking);
    expect(of(12), CompactBlockKind.trackerBacklog);
    expect(of(13), CompactBlockKind.trackerDeferred);
    expect(of(20), CompactBlockKind.trackerArchive);
    expect(of(30), CompactBlockKind.trackerArchive);
  });

  testAtNow('tracker.closed_shown: what is done stands that long, and the '
      'heading says how long', (tester) async {
    await show(
      tester,
      archive: [row(30)],
      values: WindowValues.fromJson({'tracker.closed_shown': 48})!,
    );
    expect(find.text(words.projectPageDone(48, 1)), findsOneWidget);
    expect(find.text('Done in 48 hours · 1'), findsOneWidget);
  });

  // Each step of a scroll drew every plate, and with an epic of hundreds it
  // stuttered («Страница "В работе" лагает при скролле», the owner,
  // 2026-12-29).
  for (final epic in [null, 10]) {
    final tab = epic == null ? 'the page' : "an epic's tab";
    testAtNow('a scroll of $tab draws no plate again', (tester) async {
      epicTab = epic;
      await show(
        tester,
        size: const Size(900, 600),
        items: [item(10, isEpic: true)],
        archive: [for (var n = 0; n < 100; n++) row(300 + n, epic: 10)],
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final words = tester.renderObject(find.text('Old 310'));
      var scrolled = 0;
      var drawn = 0;
      debugOnProfilePaint = (object) {
        scrolled++;
        if (object == words) drawn++;
      };
      try {
        for (var step = 1; step <= 5; step++) {
          position.jumpTo(step * 40);
          await tester.pump();
        }
      } finally {
        debugOnProfilePaint = null;
      }
      expect(position.pixels, 200);
      expect(scrolled, greaterThan(0));
      expect(drawn, 0);
    });
  }

  testAtNow('its plates move as the view turns and a group folds', (
    tester,
  ) async {
    page = page.copyWith(
      workingView: HeldView.full,
      epicViews: {10: HeldView.full},
    );
    await show(
      tester,
      items: [
        item(7),
        item(10, isEpic: true),
        for (final n in [11, 12]) item(n, epic: 10),
        for (final n in [13, 14]) item(n, epic: 10, status: 'open'),
      ],
      archive: [
        for (final n in [20, 21]) row(n, epic: 10),
        for (final n in [30, 31]) row(n),
      ],
    );
    for (final view in [
      HeldView.compact,
      HeldView.line,
      HeldView.full,
      HeldView.compact,
    ]) {
      page = page.copyWith(workingView: view, epicViews: {10: view});
      tester
          .widget<TrackerWorkingView>(find.byType(TrackerWorkingView))
          .onPage((page) => page);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: view.name);
      for (var press = 0; press < 2; press++) {
        await tester.tap(find.text(words.trackerPendingFold(2)));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '${view.name} folds');
      }
    }
  });

  // Codex's review of 2026-12-29: the rows built before kept the places they
  // had in the other view, and the page, built anew, stood elsewhere.
  for (final epic in [null, 10]) {
    final tab = epic == null ? 'the page' : "an epic's tab";
    testAtNow('$tab comes back where it was left after a turn of the view', (
      tester,
    ) async {
      epicTab = epic;
      page = page.copyWith(
        workingView: HeldView.compact,
        epicViews: {10: HeldView.compact},
      );
      await show(
        tester,
        size: const Size(900, 600),
        items: [item(10, isEpic: true)],
        archive: [for (var n = 0; n < 200; n++) row(300 + n, epic: 10)],
      );
      Future<void> scroll(double by) async {
        for (var done = 0.0; done < by; done += 300) {
          await tester.drag(
            find.byType(SingleChildScrollView),
            const Offset(0, -300),
          );
          await tester.pump();
        }
      }

      int first() => tester
          .widgetList<HeldTaskPlate>(find.byType(HeldTaskPlate).hitTestable())
          .first
          .keyed
          .task
          .number;

      await scroll(3000);
      page = page.copyWith(
        workingView: HeldView.full,
        epicViews: {10: HeldView.full},
      );
      again();
      await tester.pump();
      await scroll(600);
      final left = first();
      expect(left, greaterThan(310));

      away = true;
      again();
      await tester.pump();
      expect(find.byType(HeldTaskPlate), findsNothing);
      away = false;
      again();
      await tester.pump();
      expect(first(), left);
    });

    // «на большом кол-ве задач кнопки нажимаются с задержкой» (the owner,
    // 2026-12-29, task 619): every plate of the board was built before the
    // press showed at all.
    for (final at in [0.0, 700.0]) {
      testAtNow('$tab scrolled by $at turns the plates in sight at once, and '
          'the rest after them with nothing moving', (tester) async {
        epicTab = epic;
        page = page.copyWith(
          workingView: HeldView.compact,
          epicViews: {10: HeldView.compact},
        );
        const size = Size(900, 600);
        await show(
          tester,
          size: size,
          items: [item(10, isEpic: true)],
          archive: [for (var n = 0; n < 200; n++) row(300 + n, epic: 10)],
        );
        // Each plate by its task: its view and where it stands.
        Map<int, (HeldView, Rect)> plates() => {
          for (final element
              in find
                  .byWidgetPredicate(
                    (each) => each is HeldTaskPlate || each is HeldLinePlate,
                  )
                  .evaluate())
            switch (element.widget) {
              HeldTaskPlate(:final keyed) ||
              HeldLinePlate(:final keyed) => keyed.task.number,
              _ => 0,
            }: (
              switch (element.widget) {
                HeldTaskPlate(:final view) => view,
                _ => HeldView.line,
              },
              switch (element.renderObject! as RenderBox) {
                final box => box.localToGlobal(Offset.zero) & box.size,
              },
            ),
        };
        Map<int, (HeldView, Rect)> inSight() => {
          for (final MapEntry(:key, :value) in plates().entries)
            if (value.$2.overlaps(Offset.zero & size)) key: value,
        };

        for (final view in [
          HeldView.full,
          HeldView.compact,
          HeldView.line,
          HeldView.full,
          HeldView.line,
          HeldView.compact,
        ]) {
          final place = tester
              .state<ScrollableState>(
                find.descendant(
                  of: find.byType(SingleChildScrollView),
                  matching: find.byType(Scrollable),
                ),
              )
              .position;
          expect(place.maxScrollExtent, greaterThan(0));
          place.jumpTo(at);
          await tester.pump();
          page = page.copyWith(workingView: view, epicViews: {10: view});
          again();
          await tester.pump();
          final seen = inSight();
          expect(seen, isNotEmpty);
          // How many a row of the line holds is a guess at the top: those
          // past it turn in the frames after.
          final guessed = view == HeldView.line && at == 0;
          final views = {for (final (view, _) in seen.values) view};
          expect(
            views,
            guessed ? contains(view) : {view},
            reason: 'to ${view.name}',
          );
          if (at == 0 || view != HeldView.line) {
            expect(
              plates().values.where((plate) => plate.$1 != view),
              isNotEmpty,
              reason: 'to ${view.name}, those far under wait',
            );
          }
          for (var frame = 0; tester.binding.hasScheduledFrame; frame++) {
            expect(frame, lessThan(30));
            await tester.pump(const Duration(milliseconds: 16));
            if (!guessed) {
              expect(inSight(), seen, reason: 'to ${view.name}');
            }
          }
          expect(plates(), hasLength(200));
          expect(
            {for (final (view, _) in plates().values) view},
            {view},
            reason: 'to ${view.name}, in the end',
          );
        }
      });
    }

    // Its second review: the compact view is the shorter.
    testAtNow('$tab turned at its foot shows its plates as it comes back', (
      tester,
    ) async {
      epicTab = epic;
      page = page.copyWith(
        workingView: HeldView.full,
        epicViews: {10: HeldView.full},
      );
      await show(
        tester,
        size: const Size(900, 600),
        items: [item(10, isEpic: true)],
        archive: [for (var n = 0; n < 80; n++) row(300 + n, epic: 10)],
      );
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      page = page.copyWith(
        workingView: HeldView.compact,
        epicViews: {10: HeldView.compact},
      );
      again();
      await tester.pump();
      away = true;
      again();
      await tester.pump();
      away = false;
      again();
      await tester.pump();
      expect(find.text('Old 379').hitTestable(), findsOneWidget);
    });

    testAtNow('$tab turns its view with the card of a stage open', (
      tester,
    ) async {
      epicTab = epic;
      page = page.copyWith(
        workingView: HeldView.compact,
        epicViews: {10: HeldView.compact},
      );
      await show(tester, items: [item(10, isEpic: true), item(11, epic: 10)]);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      for (final (from, view) in [
        (HeldView.compact, HeldView.full),
        (HeldView.full, HeldView.compact),
        (HeldView.compact, HeldView.line),
        (HeldView.full, HeldView.line),
      ]) {
        page = page.copyWith(workingView: from, epicViews: {10: from});
        again();
        await tester.pump();
        await mouse.moveTo(
          tester.getCenter(
            find.byKey(
              ValueKey(
                from == HeldView.full
                    ? 'held-11-stage-build'
                    : 'held-11-cell-build',
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(
          find.byType(TrackerStageCard),
          findsOneWidget,
          reason: 'before ${view.name}',
        );
        page = page.copyWith(workingView: view, epicViews: {10: view});
        again();
        await tester.pump();
        expect(
          tester.takeException(),
          isNull,
          reason: '${from.name} to ${view.name}',
        );
        await tester.pump();
        expect(find.byType(TrackerStageCard), findsNothing);
        await mouse.moveTo(Offset.zero);
        await tester.pump(const Duration(seconds: 1));
      }
    });
  }

  // The centre hands the tab over at every word of the helper, several times
  // a second while sessions work (2026-12-29).
  for (final epic in [null, 10]) {
    final tab = epic == null ? 'the page' : "an epic's tab";
    testAtNow(
      '$tab handed over again with nothing changed on it builds no plate; '
      'with a step, a session, the view or the day changed, it does',
      (tester) async {
        epicTab = epic;
        page = page.copyWith(
          workingView: HeldView.full,
          epicViews: {10: HeldView.full},
        );
        await show(
          tester,
          items: [
            item(7),
            item(10, isEpic: true),
            item(11, epic: 10),
            item(12, status: 'review', more: {'accepted': '2026-12-26 11:00'}),
          ],
          archive: [row(30)],
          steps: const {11: 'Runs the tests'},
        );
        Future<bool> builtAgain([VoidCallback? change]) async {
          final before = plate(tester, 11);
          change?.call();
          again();
          await tester.pump();
          return !identical(plate(tester, 11), before);
        }

        expect(await builtAgain(), isFalse);
        expect(
          await builtAgain(() => stepsNow = {11: 'Runs the tests'}),
          isFalse,
        );

        expect(
          await builtAgain(() => stepsNow = {11: 'Writes it down'}),
          isTrue,
        );
        expect(find.text('Writes it down'), findsOneWidget);

        TrackerSessions sessions({required bool live}) => TrackerSessions(
          console: (_) => null,
          live: (_) => live,
          name: (_) => null,
          start: (_) {},
          missed: (_) {},
        );
        shownBook.sessions = sessions(live: true);
        await builtAgain();
        expect(
          await builtAgain(() => shownBook.sessions = sessions(live: false)),
          isTrue,
        );
        expect(
          await builtAgain(
            () => page = page.copyWith(
              workingView: HeldView.compact,
              epicViews: {10: HeldView.compact},
            ),
          ),
          isTrue,
        );
        // The compact view shows no step.
        expect(await builtAgain(() => stepsNow = {11: 'Commits'}), isFalse);
        // The days on the plates are told from today.
        expect(
          await builtAgain(() => now = now.add(const Duration(days: 1))),
          isTrue,
        );
      },
    );
  }

  testAtNow('a group folds by a press, kept in the layout and told to the '
      'journal', (tester) async {
    await show(
      tester,
      items: [
        item(10, isEpic: true),
        item(11, epic: 10, status: 'open', stage: null),
      ],
      archive: [row(30)],
    );
    expect(drawn(tester), [10, 11, 30]);

    await tester.tap(find.text(words.trackerPendingFold(1)));
    await tester.pumpAndSettle();
    expect(drawn(tester), [10, 30]);
    expect(page.isFolded(TrackerEpicGroup.pending, 10), isTrue);
    expect(acts.last, containsPair('item', 10));
    expect(acts.last, containsPair('what', 'pending'));

    await tester.tap(find.text(words.projectPageDone(24, 1)));
    await tester.pumpAndSettle();
    expect(drawn(tester), [10]);
    expect(page.doneFolded, isTrue);

    await tester.tap(find.text(words.trackerPendingFold(1)));
    await tester.tap(find.text(words.projectPageDone(24, 1)));
    await tester.pumpAndSettle();
    expect(drawn(tester), [10, 11, 30]);
    expect(page, const ProjectPageLayout(tab: ProjectPageTab.working));
  });

  // «надо добавить во вкладках эпикам раздел сворачиваемый "В работе", как
  // "Выполненные" и "В ожидании"» (the owner, 2026-12-29, task 611).
  testAtNow('the tasks at work stand under a row of their own that folds '
      'them, over those pending; none at work, no row', (tester) async {
    await show(
      tester,
      items: [
        item(10, isEpic: true),
        item(11, epic: 10),
        item(12, epic: 10, status: 'open', stage: null),
        item(20, isEpic: true),
        item(21, epic: 20, status: 'open', stage: null),
      ],
    );
    final row = find.byKey(const ValueKey('tracker-working-fold-working-10'));
    expect(
      find.descendant(
        of: row,
        matching: find.text(words.trackerWorkingFold(1)),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('tracker-working-fold-working-20')),
      findsNothing,
    );
    expect(drawn(tester), [10, 11, 12, 20, 21]);
    expect(
      tester.getBottomLeft(row).dy,
      lessThan(tester.getTopLeft(find.byWidget(plate(tester, 11))).dy),
    );

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(drawn(tester), [10, 12, 20, 21]);
    expect(page.isFolded(TrackerEpicGroup.working, 10), isTrue);
    expect(acts.last, containsPair('item', 10));
    expect(acts.last, containsPair('what', 'working'));

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(drawn(tester), [10, 11, 12, 20, 21]);
    expect(page, const ProjectPageLayout(tab: ProjectPageTab.working));
  });

  testAtNow('a press on a number opens its item', (tester) async {
    await show(
      tester,
      items: [item(10, isEpic: true), item(11, epic: 10)],
      archive: [row(30)],
    );
    for (final title in ['Item 11', 'Item 10', 'Old 30']) {
      await tester.tap(find.textContaining(title).first);
      await tester.pumpAndSettle();
    }
    expect(opened, [11, 10, 30]);
  });

  // The review of task 532, finding 4: only the number and the title did.
  testAtNow('a press anywhere on a plate or a heading opens its item once', (
    tester,
  ) async {
    final items = [
      item(3, isRelease: true, stage: 'compose', more: _atGate),
      item(
        7,
        more: {
          'offers': [
            {'number': 1, 'state': 'ask'},
          ],
        },
      ),
      item(10, isEpic: true),
      item(11, epic: 10),
      item(12, isEpic: true),
    ];
    final archive = [row(30), row(40, kind: 'epic')];
    Finder key(String key) => find.byKey(ValueKey(key));
    Future<void> press(Offset at) async {
      await tester.tapAt(at);
      await tester.pumpAndSettle();
    }

    for (final view in const [HeldView.full, HeldView.compact]) {
      page = page.copyWith(workingView: view, epicViews: {10: view});
      await show(
        tester,
        items: items,
        archive: archive,
        steps: const {7: 'Runs the tests'},
      );
      opened.clear();
      for (final n in [7, 11, 30]) {
        final plate = tester.getRect(key('held-$n-plate'));
        await press(plate.topLeft + const Offset(3, 3));
        await press(plate.bottomRight - const Offset(3, 3));
        await press(tester.getCenter(key('held-$n')));
      }
      await press(tester.getCenter(key('tracker-working-decide-7')));
      expect(opened, [7, 7, 7, 11, 11, 11, 30, 30, 30, 7], reason: view.name);

      opened.clear();
      for (final n in [3, 10, 40]) {
        await press(tester.getCenter(key('held-$n-state')));
        final band = tester.getRect(key('held-$n-band'));
        await press(band.centerRight - const Offset(2, 0));
      }
      expect(opened, [3, 3, 10, 10, 40, 40], reason: view.name);
      // The stages under an epic's heading are of it (task 541).
      if (view == HeldView.full) {
        opened.clear();
        final stages = tester.getRect(key('held-10-stages'));
        await press(stages.center);
        await press(stages.centerRight - const Offset(2, 0));
        expect(opened, [10, 10]);
      }
      // A section of no tasks opens by all of it, an epic at work with none
      // too (the review of task 541); one with tasks by its heading: between
      // them nothing is pressed.
      opened.clear();
      for (final n in [3, 12, 40, 10]) {
        await press(
          tester.getRect(key('held-$n-section')).bottomCenter -
              const Offset(0, 2),
        );
      }
      expect(opened, [3, 12, 40], reason: view.name);
    }
  });

  // Its finding 6: a release had none.
  testAtNow('a release and an epic wear their signs before the number', (
    tester,
  ) async {
    for (final view in HeldView.values) {
      page = page.copyWith(workingView: view, epicViews: {10: view});
      await show(
        tester,
        items: [
          item(3, isRelease: true, stage: 'compose', more: _atGate),
          item(10, isEpic: true),
        ],
      );
      for (final (n, sign) in [(3, AgentSign.tag), (10, AgentSign.peak)]) {
        final mark = tester.widget<AgentMark>(
          find.byKey(ValueKey('held-$n-band-sign')),
        );
        expect(mark.sign, sign, reason: '${view.name} $n');
      }
    }
  });

  group('a release (task 659)', () {
    Finder key(String key) => find.byKey(ValueKey(key));
    Map<String, Object?> release({String? title}) => item(
      3,
      isRelease: true,
      stage: 'compose',
      more: {
        ..._atGate,
        'entered': ['changes', 'compose'],
        'title': ?title,
      },
    );

    testAtNow('has its stages as cells in the compact view, and its stage '
        'now alone in the line; an epic that alone in both', (tester) async {
      for (final view in HeldView.values) {
        page = page.copyWith(workingView: view);
        await show(tester, items: [release(), item(10, isEpic: true)]);
        final compact = view == HeldView.compact;
        for (final stage in ['changes', 'compose', 'publish']) {
          expect(
            key('held-3-cell-$stage'),
            compact ? findsOneWidget : findsNothing,
            reason: '${view.name} $stage',
          );
        }
        expect(
          key('held-3-now'),
          view == HeldView.line ? findsOneWidget : findsNothing,
          reason: view.name,
        );
        expect(
          key('held-10-now'),
          view == HeldView.full ? findsNothing : findsOneWidget,
          reason: view.name,
        );
        expect(key('held-10-cells'), findsNothing, reason: view.name);
      }
    });

    testAtNow('has the cells right before its state, whatever its title, '
        'on a band as high as before', (tester) async {
      page = page.copyWith(workingView: HeldView.line);
      await show(tester, items: [release()]);
      final height = tester.getSize(key('held-3-band')).height;

      page = page.copyWith(workingView: HeldView.compact);
      for (final (title, width) in [
        ('1.0', 900.0),
        ('A release with a long name ' * 6, 900.0),
        ('A release with a long name ' * 6, 360.0),
      ]) {
        await show(
          tester,
          items: [release(title: title)],
          size: Size(width, 600),
        );
        final reason = '${title.length} at $width';
        expect(tester.takeException(), isNull, reason: reason);
        final band = tester.getRect(key('held-3-band'));
        final cells = tester.getRect(key('held-3-cells'));
        final state = tester.getRect(key('held-3-state'));
        expect(band.height, height, reason: reason);
        expect(state.left - cells.right, moreOrLessEquals(8), reason: reason);
        expect(
          tester.getRect(key('held-3')).right,
          lessThanOrEqualTo(cells.left),
          reason: reason,
        );
        expect(
          tester.getRect(key('held-3-number')).width,
          greaterThan(0),
          reason: reason,
        );
      }
    });

    testAtNow('waiting, calls by the cell of its stage now, whose name keeps '
        "the title's colour; a task's name calls too", (tester) async {
      page = page.copyWith(workingView: HeldView.compact);
      await show(
        tester,
        items: [
          release(),
          item(5, status: 'review', stage: 'design'),
        ],
      );
      final calling = markCalling(Brightness.light);
      Color? cell(String name) =>
          (tester.widget<Container>(key(name)).decoration! as BoxDecoration)
              .color;
      Color? name(int n) {
        final span =
            tester.widget<Text>(key('held-$n-cell-now')).textSpan! as TextSpan;
        return span.children!.first.style!.color;
      }

      expect(cell('held-3-cell-compose'), calling);
      expect(name(3), tester.widget<Text>(key('held-3')).style!.color);
      expect(name(3), isNot(calling));
      expect(cell('held-5-cell-design'), calling);
      expect(name(5), calling);
    });

    testAtNow('opens the card of a stage over its cell, and itself by a '
        'press there', (tester) async {
      page = page.copyWith(workingView: HeldView.compact);
      await show(tester, items: [release()]);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(key('held-3-cell-changes')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(
        tester.widget<TrackerStageCard>(find.byType(TrackerStageCard)).stage,
        'changes',
      );
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(key('held-3-cell-publish'));
      await tester.pumpAndSettle();
      expect(opened, [3]);
    });
  });

  testAtNow('what the session does now stands in the full view alone', (
    tester,
  ) async {
    page = page.copyWith(
      workingView: HeldView.full,
      epicViews: {10: HeldView.full},
    );
    const steps = {10: 'Leading it', 11: 'Writing the test'};
    final items = [item(10, isEpic: true), item(11, epic: 10)];
    await show(tester, items: items, steps: steps);
    expect(find.text('Leading it'), findsOneWidget);
    expect(find.text('Writing the test'), findsOneWidget);

    page = page.copyWith(
      workingView: HeldView.compact,
      epicViews: {10: HeldView.compact},
    );
    await show(tester, items: items, steps: steps);
    expect(find.text('Leading it'), findsNothing);
    expect(find.text('Writing the test'), findsNothing);
    // The epic's stage now takes the place of all its stages.
    expect(find.byKey(const ValueKey('held-10-now')), findsOneWidget);
    expect(find.byKey(const ValueKey('held-10-stages')), findsNothing);
  });

  // Each view draws the stage now its own way, and the card is of what is
  // drawn (task 542).
  testAtNow('the card of a stage opens over the stage now in each view, '
      'and not over the number', (tester) async {
    final items = [item(10, isEpic: true), item(11, epic: 10)];
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    Future<void> over(Offset place) async {
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(TrackerStageCard), findsNothing);
      await mouse.moveTo(place);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    String shown() =>
        tester.widget<TrackerStageCard>(find.byType(TrackerStageCard)).stage;

    for (final view in const [HeldView.full, HeldView.compact]) {
      page = page.copyWith(workingView: view, epicViews: {10: view});
      await show(tester, items: items);
      final task = view == HeldView.full
          ? 'held-11-stage-build'
          : 'held-11-cell-build';
      final epic = view == HeldView.full ? 'held-10-stage-work' : 'held-10-now';

      await over(tester.getCenter(find.byKey(ValueKey(task))));
      expect(shown(), 'build', reason: view.name);
      await over(tester.getCenter(find.byKey(ValueKey(epic))));
      expect(shown(), 'work', reason: view.name);
      await over(
        tester.getTopLeft(find.textContaining('Item 11').first) +
            const Offset(4, 4),
      );
      expect(
        find.byType(TrackerStageCard),
        findsNothing,
        reason: '${view.name}, over the number',
      );
    }
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 300));
  });

  testAtNow('a task whose wait ended says it may go on, in each view', (
    tester,
  ) async {
    final items = [
      item(7, status: 'open', stage: null, more: {'woke': '2026-12-26 11:00'}),
    ];
    for (final view in const [HeldView.full, HeldView.compact]) {
      page = page.copyWith(workingView: view, epicViews: {10: view});
      await show(tester, items: items);
      expect(drawn(tester), [7], reason: view.name);
      expect(
        find.text(words.trackerMayGoOnPill, findRichText: true),
        findsOneWidget,
        reason: view.name,
      );
    }
  });

  testAtNow('how much waits for the owner stands by its task', (tester) async {
    final items = [
      item(
        7,
        status: 'working',
        more: {
          'offers': [
            {'number': 1, 'state': 'ask'},
            {'number': 2, 'state': 'ask'},
          ],
        },
      ),
      item(8),
    ];
    for (final view in const [HeldView.full, HeldView.compact]) {
      page = page.copyWith(workingView: view, epicViews: {10: view});
      await show(tester, items: items);
      expect(
        find.byKey(const ValueKey('tracker-working-decide-7')),
        findsOneWidget,
        reason: view.name,
      );
      expect(
        find.byKey(const ValueKey('tracker-working-decide-8')),
        findsNothing,
        reason: view.name,
      );
    }
  });

  testAtNow('two folders of one number both stand, each saying so', (
    tester,
  ) async {
    await show(
      tester,
      items: [
        item(7, folder: '7-a', more: {'duplicate': true}),
        item(7, folder: '7-b', more: {'duplicate': true}),
      ],
    );
    expect(drawn(tester), [7, 7]);
    expect(find.text(words.trackerTwoFolders), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testAtNow('a task done stands with the stages it went by, an epic closed '
      'as a section, each with when it closed', (tester) async {
    page = page.copyWith(
      workingView: HeldView.full,
      epicViews: {10: HeldView.full},
    );
    await show(
      tester,
      archive: [
        row(30, ago: const Duration(minutes: 75)),
        row(31, kind: 'epic', ago: const Duration(hours: 13)),
        row(32, epic: 31, ago: const Duration(hours: 14)),
      ],
    );
    expect(find.text(words.projectPageNothingWorking), findsOneWidget);
    expect(drawn(tester), [31, 30]);
    expect(find.byType(TrackerStagePills), findsNWidgets(2));
    expect(find.text('10:45'), findsOneWidget);
    expect(find.text(words.yesterdayAt('23:00')), findsOneWidget);
  });

  testAtNow('an epic stands wider apart from what is round it than tasks '
      'from one another', (tester) async {
    await show(
      tester,
      items: [
        item(1),
        item(2),
        item(3, isEpic: true, stage: 'work'),
        item(4, epic: 3),
        item(5),
      ],
    );
    Rect at(String key) => tester.getRect(find.byKey(ValueKey(key)));
    expect(at('held-2-plate').top - at('held-1-plate').bottom, 6);
    expect(at('held-3-section').top - at('held-2-plate').bottom, 8);
    expect(at('held-5-plate').top - at('held-3-section').bottom, 8);
  });

  testAtNow('what is done goes when its day is over, by itself', (
    tester,
  ) async {
    var at = now;
    await withClock(Clock(() => at), () async {
      await show(
        tester,
        archive: [
          row(30, ago: const Duration(hours: 23, minutes: 50)),
          row(31, ago: const Duration(hours: 1)),
        ],
      );
      expect(drawn(tester), [30, 31]);
      at = at.add(const Duration(minutes: 10));
      await tester.pump(const Duration(minutes: 10));
      await tester.pump();
      expect(drawn(tester), [31]);
    });
    await tester.pumpWidget(const SizedBox());
  });

  testAtNow('an archive that cannot be read says why', (tester) async {
    await show(tester, items: [item(7)], archiveFails: true);
    expect(
      find.byWidgetPredicate(
        (widget) => switch (widget.key) {
          ValueKey<String>(:final value) => value.startsWith(
            'tracker-working-archive-problem:',
          ),
          _ => false,
        },
      ),
      findsOneWidget,
    );
    expect(drawn(tester), [7]);
  });

  testAtNow('in the narrowest centre nothing overflows', (tester) async {
    for (final view in HeldView.values) {
      page = page.copyWith(workingView: view, epicViews: {10: view});
      await show(
        tester,
        size: const Size(480.0, 3000),
        items: [
          item(10, isEpic: true, more: {'title': 'A long title ' * 8}),
          item(
            11,
            epic: 10,
            more: {
              'title': 'A long title ' * 8,
              'offers': [
                {'number': 1, 'state': 'ask'},
              ],
            },
          ),
        ],
        archive: [
          row(30),
          row(31, kind: 'epic'),
        ],
        steps: {10: 'A long step ' * 10, 11: 'A long step ' * 10},
      );
      expect(tester.takeException(), isNull, reason: view.name);
    }
  });
}
