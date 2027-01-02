import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/routine_event.dart';
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart'
    show CompactBlockKind, blockSign;
import 'package:saqlume/panel/block_fold.dart' show BlockTab;
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart' show markCalling;
import 'package:saqlume/panel/blocks/tracker_routine_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show TrackerRoutineKey, trackerNewTabOf, trackerTabPath;
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerRoutineColour;
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_consoles.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

/// The workflow of these cases as the list says it: releases accumulate
/// unless [on] is false, and a release's acceptance is a gate.
Map<String, Object?> _workflow({bool on = true}) => {
  'origin': 'standard',
  'problems': <Object?>[],
  'releases': on,
  'cycles': {
    'task': [
      {'id': 'build', 'name': 'Build', 'gate': false, 'optional': false},
      {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
    ],
    'epic': [
      {'id': 'plan', 'name': 'Plan', 'gate': true},
    ],
    'release': [
      {'id': 'changes', 'name': 'Changes', 'gate': false},
      {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
      {'id': 'publish', 'name': 'Publishing', 'gate': false},
    ],
  },
};

/// The block «Периодические» of
/// `docs/records/2026-12-13-periodic-tasks-design.md` (task 84).
void main() {
  late Directory root;
  late String project;
  late ShownProject shownProject;
  late WindowController window;
  late FakeHelper helper;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    root = Directory.systemTemp.createTempSync('tracker_routine_block_test');
    project = root.resolveSymbolicLinksSync();
    Directory('$project/.git').createSync();
    shownProject = ShownProject();
    addTearDown(shownProject.dispose);
    window = WindowController(memory: ListMemory());
    helper = FakeHelper();
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  void blockTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      await body(tester);
    }, variant: _macOS);
  }

  /// A tracker book over a helper that lists [items] for the project with
  /// the archive's [archived] rows, connected unless told otherwise.
  Future<TrackerBook> trackerOf(
    WidgetTester tester,
    List<Map<String, Object?>> items, {
    List<Map<String, Object?>> archived = const [],
    List<Map<String, Object?>> routineArchive = const [],
    bool on = true,
    bool connect = true,
    bool exists = true,
  }) async {
    final list = {
      'project': project,
      'exists': exists,
      'revision': 1,
      'archive': {
        'version': 'v1',
        'writable': true,
        'epics': <String, Object?>{},
      },
      'workflow': _workflow(on: on),
      'items': items,
      'aliases': <String, Object?>{},
      'notes': null,
      'routine_archive': routineArchive,
    };
    helper
      ..reply('tracker_list', list)
      ..reply('tracker_change', {...list, 'made': 40})
      ..reply('tracker_archive', {
        'version': 'v1',
        'rows': archived,
        'next': null,
      });
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final tracker = TrackerBook(controller);
    addTearDown(tracker.dispose);
    if (connect) {
      await tester.runAsync(() async {
        await controller.start();
        await pumpEventQueue();
      });
    }
    return tracker;
  }

  Future<void> pumpBlock(
    WidgetTester tester, {
    TrackerBook? tracker,
    ConsoleLinks? links,
    List<RoutineTaskSummary> tasks = const [],
    double width = 300,
    RoutineKind? kind,
    PanelTab? tab = PanelTab.routines,
    RoutineTerminals? terminals,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: ListView(
                shrinkWrap: true,
                children: [
                  BlockTab(
                    tab: tab,
                    child: TrackerRoutineBlock(
                      kind:
                          kind ??
                          tasks.firstOrNull?.kind ??
                          RoutineKind.periodic,
                      shown: shownProject,
                      tasks: tasks,
                      links: links,
                      tracker: tracker,
                      window: window,
                      terminals: terminals,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The block over [items], the project shown and its tracker made.
  Future<TrackerBook> shown(
    WidgetTester tester,
    List<RoutineTaskSummary> tasks, {
    ConsoleLinks? links,
    double width = 300,
    List<Map<String, Object?>> routineArchive = const [],
  }) async {
    Directory('$project/.saqlume/tracker').createSync(recursive: true);
    final tracker = await trackerOf(
      tester,
      const [],
      routineArchive: routineArchive,
    );
    shownProject.show(project);
    await pumpBlock(
      tester,
      tracker: tracker,
      links: links,
      tasks: tasks,
      width: width,
    );
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    return tracker;
  }

  ConsoleLinks linksTo(List<String> tabs) =>
      ConsoleLinks(
          opener: NoLinkOpener(),
          home: Directory.systemTemp.path,
          hostNames: const {},
          note: (_) {},
          beep: () {},
        )
        ..tab = (path, {line, at, from}) {
          tabs.add(path);
          return true;
        }
        // A row pressed: as a press on an item (task 238), told apart from
        // a tab opened (the review of task 125) and from its link `#N`.
        ..pressItem = ((project, number, {by}) =>
            tabs.add('place ${trackerTabPath(project, number)}'))
        ..trackerItem = (project, number) =>
            tabs.add('link ${trackerTabPath(project, number)}');

  final now = DateTime.parse(fixedCapturedAt);

  RoutineTaskSummary routine(
    int number,
    String title, {
    String? of,
    RoutineStatus status = RoutineStatus.open,
    String? rule = 'every 30m',
    DateTime? next,
    RoutinePhase? phase,
    bool commandChanged = false,
    RoutineRunLine? last,
    int editsOpen = 0,
    String? when,
    DateTime? due,
    RoutinePause? paused,
    bool lowered = false,
    bool once = false,
    bool manual = false,
    bool inTerminal = false,
    Map<String, RoutineDeafness> deaf = const {},
    String? notWritten,
  }) => RoutineTaskSummary(
    project: of ?? project,
    key: 'r$number',
    title: title,
    status: status,
    runner: RoutineRunner.command,
    rule: rule,
    next: manual ? null : next ?? now.add(const Duration(minutes: 20)),
    phase: phase,
    commandChanged: commandChanged,
    last: last,
    editsOpen: editsOpen,
    when: when,
    due: due,
    paused: paused,
    lowered: lowered,
    once: once,
    manual: manual,
    inTerminal: inTerminal,
    deaf: deaf,
    notWritten: notWritten,
  );

  CompactBlock head(WidgetTester tester) =>
      tester.widget<CompactBlock>(find.byType(CompactBlock));

  Finder key(String name) => find.byKey(ValueKey(name));

  String? pill(WidgetTester tester, int number) {
    final found = key('tracker-periodic-pill-r$number');
    if (found.evaluate().isEmpty) return null;
    final pill = tester.widget<TrackerPill>(found);
    // Solid in every state, as in its tab (task 499).
    expect(pill.onPlate, isTrue, reason: pill.words);
    return pill.words;
  }

  blockTest('a session\'s edit waits for you, its pill taking the task\'s '
      'feed to it (task 334)', (tester) async {
    final tabs = <String>[];
    late TrackerBook tracker;
    await withClock(Clock.fixed(now), () async {
      tracker = await shown(tester, [
        routine(2, 'Quiet'),
        routine(3, 'Edited', editsOpen: 1),
      ], links: linksTo(tabs));
    });
    expect(pill(tester, 2), isNull);
    expect(key('tracker-periodic-edits-r2'), findsNothing);
    expect(pill(tester, 3), 'WAITING FOR YOU');
    expect(
      tester.widget<TrackerOffersPill>(key('tracker-periodic-edits-r3')).count,
      1,
    );

    await tester.tap(key('tracker-periodic-edits-r3'));
    await tester.pumpAndSettle();
    final tab = trackerTabPath(project, const TrackerRoutineKey('r3'));
    expect(tabs, ['place $tab']);
    expect(tracker.offersAsked(tab), isTrue);
  });

  blockTest('the project\'s periodic tasks stand with their pills', (
    tester,
  ) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        routine(3, 'Paused', status: RoutineStatus.paused),
        routine(1, 'Going', phase: RoutinePhase.command),
        routine(2, 'Quiet'),
        routine(4, 'Met', status: RoutineStatus.stopped),
        routine(5, 'Changed', commandChanged: true),
        routine(6, 'Late', next: now.subtract(const Duration(minutes: 10))),
        routine(7, 'Elsewhere', of: '/elsewhere'),
      ]);
    });
    expect(head(tester).title, words.trackerRoutineBlockCount('periodic', 6));
    expect(
      key('tracker-periodic-r7'),
      findsNothing,
      reason: 'another project\'s task is not here',
    );
    final tops = [
      for (final number in [1, 2, 4, 5, 6])
        tester.getTopLeft(key('tracker-periodic-r$number')).dy,
    ];
    expect(tops, [...tops]..sort(), reason: 'by key');
    expect(pill(tester, 1), words.trackerRoutinePill('running'));
    expect(pill(tester, 2), isNull);
    // The one on pause stands under its folded row (task 325).
    expect(key('tracker-periodic-r3'), findsNothing);
    await tester.tap(key('tracker-routine-paused-periodic'));
    await tester.pumpAndSettle();
    expect(pill(tester, 3), words.trackerRoutinePill('paused'));
    expect(pill(tester, 4), words.trackerRoutinePill('conditionMet'));
    expect(pill(tester, 5), words.trackerRoutinePill('commandChanged'));
    expect(pill(tester, 6), words.trackerRoutinePill('overdue'));
  });

  blockTest('a task waiting for the owner to be away: a quiet outlined pill, '
      'its condition and due time, its interruption (task 152)', (
    tester,
  ) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        routine(
          152,
          'Models',
          rule: 'every 2h',
          when: 'away',
          phase: RoutinePhase.away,
          due: now.subtract(const Duration(minutes: 40)),
          last: RoutineRunLine(
            id: '152-3',
            started: now.subtract(const Duration(hours: 1)),
            ended: now.subtract(const Duration(minutes: 50)),
            outcome: RoutineOutcome.nothing,
            why: 'owner back',
            interrupted: 3,
          ),
        ),
      ]);
    });
    expect(pill(tester, 152), words.trackerRoutinePill('awaitingAway'));
    expect(
      tester.widget<TrackerPill>(key('tracker-periodic-pill-r152')).outlined,
      isTrue,
    );
    expect(find.textContaining(words.trackerRoutineWhenAway), findsOneWidget);
    expect(find.textContaining(words.trackerRoutineDue('')), findsOneWidget);
    expect(
      find.textContaining(
        words.trackerRoutineInterruptedTimes(
          words.trackerRoutineWhy('ownerBack'),
          3,
        ),
      ),
      findsOneWidget,
    );
  });

  blockTest('a run that stands has a quiet outlined pill and its reason, '
      'whole in the narrowest panel (task 152)', (tester) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        routine(
          349,
          'The full tier of the models while away',
          rule: 'every 10m',
          when: 'away',
          phase: RoutinePhase.command,
          paused: RoutinePause(
            by: const [LoadPauseBy.hot],
            since: now.subtract(const Duration(minutes: 3)),
          ),
        ),
        routine(350, 'Mail', phase: RoutinePhase.command, lowered: true),
      ], width: 244);
    });
    expect(tester.takeException(), isNull);
    expect(pill(tester, 349), 'RUN PAUSED');
    expect(
      tester.widget<TrackerPill>(key('tracker-periodic-pill-r349')).outlined,
      isTrue,
    );
    expect(find.textContaining('the Mac is hot'), findsOneWidget);
    expect(pill(tester, 350), 'RUNNING');
    expect(find.textContaining('running quietly'), findsOneWidget);
  });

  // The block of the narrowest panel, 260 less its sides: the pill of a
  // task waiting for the owner to be away stands whole beside a long title
  // in English, the longest of its languages (review of task 152, finding
  // 11).
  blockTest('the pill of a task waiting for the owner to be away fits the '
      'narrowest panel', (tester) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        routine(
          152,
          'The full tier of the models while away',
          when: 'away',
          phase: RoutinePhase.away,
          due: now.subtract(const Duration(minutes: 40)),
        ),
      ], width: 244);
    });
    expect(tester.takeException(), isNull);
    expect(pill(tester, 152), words.trackerRoutinePill('awaitingAway'));
  });

  // A run that found something is red as an agent calling, as the mock-up
  // has it (task 152, design «Окно», scene 5; review of task 152, finding
  // 14); any other end is quiet.
  blockTest('the line of a run that found something is red', (tester) async {
    RoutineRunLine ended(String id, RoutineOutcome outcome) => RoutineRunLine(
      id: id,
      started: now.subtract(const Duration(minutes: 11)),
      ended: now.subtract(const Duration(minutes: 10)),
      outcome: outcome,
    );
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        routine(1, 'Found', last: ended('1-2', RoutineOutcome.found)),
        routine(2, 'Nothing', last: ended('2-2', RoutineOutcome.nothing)),
      ]);
    });
    Color? colour(int number) => tester
        .widget<Text>(
          find.descendant(
            of: key('tracker-periodic-r$number'),
            matching: find.byKey(ValueKey('tracker-periodic-last-r$number')),
          ),
        )
        .style
        ?.color;
    final brightness = Theme.of(tester.element(key('tracker-periodic-r1')))
        .brightness;
    expect(colour(1), markCalling(brightness));
    expect(colour(2), isNot(markCalling(brightness)));
  });

  // Task 426, on its trial: a rule cut by «…» left a gap before the tail,
  // its box as wide as the place it was given and its words shorter.
  blockTest('a rule cut by «…» ends where its words end, the tail right '
      'after it', (tester) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        routine(1, 'Links', rule: 'at 09:00 mon,tue,wed,thu,fri'),
      ], width: 220);
    });
    final head = tester.renderObject<RenderParagraph>(
      key('tracker-periodic-rule-r1'),
    );
    final words = head.text.toPlainText();
    final boxes = head.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: words.length),
    );
    expect(head.didExceedMaxLines, isTrue, reason: 'cut by «…»');
    final drawn = boxes.map((box) => box.right).reduce(math.max);
    expect(head.size.width, closeTo(drawn, 1));
    expect(
      tester.getTopLeft(key('tracker-periodic-rule-tail-r1')).dx,
      closeTo(
        tester.getTopLeft(key('tracker-periodic-rule-r1')).dx + head.size.width,
        0.5,
      ),
    );
  });

  blockTest('a row says its rule, next time and last run', (tester) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        routine(
          1,
          'Mail',
          last: RoutineRunLine(
            id: '1-4',
            started: now.subtract(const Duration(minutes: 11)),
            ended: now.subtract(const Duration(minutes: 10)),
            outcome: RoutineOutcome.failed,
            why: 'exit 3',
          ),
        ),
        routine(2, 'Links', rule: 'at 09:00 mon,wed'),
        routine(3, 'Asked', rule: null),
        routine(4, 'Bill', rule: 'at 09:00 monthly 31'),
      ]);
    });
    // The rule's words, and the next time after them whole (task 426).
    expect(find.text('@r4 · every 31st at 09:00'), findsOneWidget);
    expect(
      tester.widget<Text>(key('tracker-periodic-rule-tail-r4')).data,
      startsWith(' · next '),
    );
    expect(
      find.textContaining(words.trackerRoutineEveryMinutes(30)),
      findsOneWidget,
    );
    expect(find.textContaining(words.trackerRoutineNext('')), findsWidgets);
    expect(
      find.textContaining(words.trackerRoutineFailed('exit 3')),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        words.trackerRoutineAtDays(
          '${words.trackerRoutineWeekday('mon')}, '
              '${words.trackerRoutineWeekday('wed')}',
          '09:00',
        ),
      ),
      findsOneWidget,
    );
    expect(find.textContaining(words.trackerRoutineOnRequest), findsOneWidget);
    expect(find.text(words.trackerRoutineNoRuns), findsNWidgets(3));
  });

  blockTest('a first run going is said so, not as no runs yet beside its '
      'RUNNING pill (the owner\'s word, 2026-12-14)', (tester) async {
    await shown(tester, [routine(84, 'Mail', phase: RoutinePhase.agent)]);
    expect(find.text(words.trackerRoutineFirstRun), findsOneWidget);
    expect(find.text(words.trackerRoutineNoRuns), findsNothing);
  });

  blockTest('a first run that stands is not said to go (task 152)', (
    tester,
  ) async {
    await shown(tester, [
      routine(
        84,
        'Mail',
        phase: RoutinePhase.command,
        paused: RoutinePause(by: const [LoadPauseBy.hot], since: now),
      ),
    ]);
    expect(find.text(words.trackerRoutineFirstRun), findsNothing);
    expect(find.text(words.trackerRoutineFirstRunPaused), findsOneWidget);
  });

  blockTest('a first run waiting for the window is no run going: it has '
      'had none yet (review round 3)', (tester) async {
    await shown(tester, [routine(84, 'Mail', phase: RoutinePhase.waiting)]);
    expect(find.text(words.trackerRoutineNoRuns), findsOneWidget);
    expect(find.text(words.trackerRoutineFirstRun), findsNothing);
  });

  blockTest('a press opens the task\'s tab', (tester) async {
    final tabs = <String>[];
    await shown(tester, [routine(84, 'Mail')], links: linksTo(tabs));
    await tester.tap(key('tracker-periodic-r84'));
    expect(tabs, [
      'place ${trackerTabPath(project, const TrackerRoutineKey('r84'))}',
    ]);
  });

  blockTest('a repeating row wears its violet arrows in the column before '
      'its title, no number, and its rule\'s line opens with its key and '
      'no sign (tasks 324, 393 and 426)', (tester) async {
    await shown(tester, [routine(84, 'Mail')]);
    final row = key('tracker-periodic-r84');
    final mark = find.descendant(
      of: row,
      matching: key('tracker-periodic-mark'),
    );
    expect(mark, findsOneWidget);
    final sign = tester.widget<AgentMark>(mark);
    expect(sign.sign, AgentSign.repeat);
    expect(
      sign.color,
      trackerRoutineColour(Brightness.light),
      reason: 'the palette\'s violet: «Б. Фиолетовый палитры»',
    );
    expect(
      tester.getTopLeft(mark).dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(of: row, matching: find.textContaining('Mail')),
            )
            .dx,
      ),
      reason: 'before the title',
    );
    expect(find.textContaining('#84'), findsNothing, reason: 'no number');
    expect(
      tester.widget<Text>(key('tracker-periodic-rule-r84')).data,
      startsWith('@r84 · '),
      reason: 'the key is the first words of the rule\'s line (choice B)',
    );
    expect(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) => widget is AgentMark && widget.sign == AgentSign.repeat,
        ),
      ),
      findsOneWidget,
      reason: 'the sign in the column stands for the old sign of the rule',
    );
    expect(
      blockSign(CompactBlockKind.trackerRoutine),
      AgentSign.repeat,
      reason: 'the block\'s heading wears the sign of its kind',
    );
  });

  // Task 393: a routine of one run.
  blockTest('a routine of one run wears the alarm clock, its rule is its '
      'moment, and with no run it has not run yet', (tester) async {
    await withClock(Clock.fixed(now), () async {
      final at = now.add(const Duration(hours: 3));
      String two(int n) => n.toString().padLeft(2, '0');
      await shown(tester, [
        routine(
          84,
          'Release',
          rule:
              'once ${at.year}-${two(at.month)}-${two(at.day)} '
              '${two(at.hour)}:${two(at.minute)}',
          next: at,
          once: true,
        ),
      ]);
      final mark = find.descendant(
        of: key('tracker-periodic-r84'),
        matching: key('tracker-periodic-mark'),
      );
      expect(tester.widget<AgentMark>(mark).sign, AgentSign.alarm);
      expect(find.text(words.trackerRoutineOnceNotYet), findsOneWidget);
      expect(find.text(words.trackerRoutineNoRuns), findsNothing);
      expect(find.textContaining('next'), findsNothing);
    });
  });

  blockTest('its one run going is said so, not as a first run', (tester) async {
    await shown(tester, [
      routine(
        84,
        'Release',
        rule: 'once 2026-12-20 09:00',
        phase: RoutinePhase.agent,
        once: true,
      ),
    ]);
    expect(find.text(words.trackerRoutineOnceRunning), findsOneWidget);
    expect(find.text(words.trackerRoutineFirstRun), findsNothing);
  });

  blockTest('a routine of one run stopped waits for the owner', (tester) async {
    await shown(tester, [
      routine(
        84,
        'Release',
        rule: 'once 2026-12-20 09:00',
        status: RoutineStatus.stopped,
        once: true,
      ),
    ]);
    expect(pill(tester, 84), 'WAITING FOR YOU');
  });

  // Task 522.
  group('▶ of a row', () {
    List<Object?> runs() => [
      for (final request in helper.requests)
        if (request.type == 'routine_run') request.payload['routine'],
    ];

    blockTest('stands on a repeating one and one run by hand, not on one of '
        'one run, one that waits for Allow, nor while a run goes', (
      tester,
    ) async {
      final tasks = [
        routine(1, 'Repeats'),
        routine(2, 'By hand', rule: 'manual', manual: true),
        routine(3, 'Once', rule: 'once 2027-01-01 09:00', once: true),
        routine(4, 'Changed', commandChanged: true),
        routine(5, 'Going', phase: RoutinePhase.command),
        routine(6, 'Away', when: 'away', phase: RoutinePhase.away),
      ];
      await withClock(Clock.fixed(now), () async {
        final tracker = await shown(tester, tasks);
        for (final task in tasks) {
          await pumpBlock(
            tester,
            tracker: tracker,
            tasks: tasks,
            kind: task.kind,
          );
          expect(key('tracker-periodic-${task.key}'), findsOneWidget);
          expect(
            key('tracker-periodic-run-${task.key}'),
            {'r1', 'r2', 'r6'}.contains(task.key)
                ? findsOneWidget
                : findsNothing,
            reason: task.key,
          );
        }
      });
    });

    blockTest('runs it without opening its tab, and the row says RUNNING '
        'before the helper answers and till its word', (tester) async {
      final tabs = <String>[];
      final idle = [routine(2, 'By hand', rule: 'manual', manual: true)];
      final tracker = await shown(tester, idle, links: linksTo(tabs));
      helper
        ..reply('routine_run', const {})
        ..hold('routine_run');
      await tester.tap(key('tracker-periodic-run-r2'));
      await tester.pump();
      expect(runs(), ['r2']);
      expect(tabs, isEmpty);
      expect(pill(tester, 2), 'RUNNING');
      expect(key('tracker-periodic-run-r2'), findsNothing);

      helper.letGo('routine_run');
      // An older summary, on its way as the press went, takes nothing back.
      await pumpBlock(
        tester,
        tracker: tracker,
        links: linksTo(tabs),
        tasks: [...idle],
      );
      expect(pill(tester, 2), 'RUNNING');

      // The run ended between two summaries: only its line is new.
      await pumpBlock(
        tester,
        tracker: tracker,
        links: linksTo(tabs),
        tasks: [
          routine(
            2,
            'By hand',
            rule: 'manual',
            manual: true,
            last: RoutineRunLine(
              id: 'r2-1',
              started: now,
              ended: now,
              outcome: RoutineOutcome.nothing,
            ),
          ),
        ],
      );
      expect(pill(tester, 2), isNull);
      expect(find.textContaining('done'), findsOneWidget);
      expect(key('tracker-periodic-run-r2'), findsOneWidget);
    });

    blockTest('pressed with no word of the helper after, says RUNNING ten '
        'seconds at most', (tester) async {
      await shown(tester, [
        routine(2, 'By hand', rule: 'manual', manual: true),
      ]);
      helper.reply('routine_run', const {});
      await tester.tap(key('tracker-periodic-run-r2'));
      await tester.pump(const Duration(seconds: 9));
      expect(pill(tester, 2), 'RUNNING');
      await tester.pump(const Duration(seconds: 2));
      expect(pill(tester, 2), isNull);
    });

    blockTest('refused, says why in the row till the routine changes', (
      tester,
    ) async {
      final idle = [
        routine(2, 'By hand', rule: 'manual', manual: true, inTerminal: true),
      ];
      final tracker = await shown(tester, idle);
      helper.refuse(
        'routine_run',
        code: 'tracker_routine_needs_window',
        message: 'x',
      );
      await tester.tap(key('tracker-periodic-run-r2'));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(pill(tester, 2), isNull);
      expect(
        tester.widget<Text>(key('tracker-periodic-refused-r2')).data,
        words.trackerRoutineRefused('tracker_routine_needs_window', 5),
      );

      await pumpBlock(tester, tracker: tracker, tasks: [...idle]);
      expect(key('tracker-periodic-refused-r2'), findsOneWidget);
      await pumpBlock(
        tester,
        tracker: tracker,
        tasks: [routine(2, 'By hand', rule: 'manual', manual: true)],
      );
      expect(key('tracker-periodic-refused-r2'), findsNothing);
    });

    blockTest('gives way to the terminal\'s sign while its run goes in one', (
      tester,
    ) async {
      final shownTerminals = <String>[];
      final going = [
        routine(
          2,
          'By hand',
          rule: 'manual',
          manual: true,
          inTerminal: true,
          phase: RoutinePhase.command,
        ),
      ];
      final tracker = await shown(tester, going);
      expect(key('tracker-periodic-terminal-r2'), findsNothing);
      await pumpBlock(
        tester,
        tracker: tracker,
        tasks: going,
        terminals: _Terminals((project, routine) {
          shownTerminals.add('$project $routine');
        }),
      );
      await tester.tap(key('tracker-periodic-terminal-r2'));
      expect(shownTerminals, ['$project r2']);
    });
  });

  // «сценарии разреши без трекера» (the owner, 2026-12-30, task 616).
  blockTest('the routines of a project with no tracker stand as with one, and '
      'none say so', (tester) async {
    Directory('$project/.saqlume/routines/r2').createSync(recursive: true);
    final tracker = await trackerOf(
      tester,
      const [],
      exists: false,
      routineArchive: const [
        {'key': 'stub', 'title': 'Stub', 'status': 'done'},
      ],
    );
    await tester.runAsync(() => tracker.watch(project));
    shownProject.show(project);
    final tasks = [routine(2, 'Mail', commandChanged: true)];
    await pumpBlock(tester, tracker: tracker, tasks: tasks);
    await tester.pumpAndSettle();
    expect(key('tracker-periodic-r2'), findsOneWidget);
    expect(routinesWaitingForOwner(tracker, tasks, project), 1);

    final bare = '$project/bare';
    Directory('$bare/.git').createSync(recursive: true);
    shownProject.show(bare);
    await tester.pumpAndSettle();
    expect(find.text(words.trackerRoutineNone), findsOneWidget);
    expect(find.text(words.trackerWorkingNoTracker), findsNothing);
  });

  // Task 522: «для закрытых отдельный блок - Архив».
  blockTest('the closed routines stand in a block of their own, by key, each '
      'its title and key, a press opening its tab', (tester) async {
    final tabs = <String>[];
    final tracker = await shown(
      tester,
      const [],
      routineArchive: const [
        {'key': 'stub', 'title': 'Stub', 'status': 'done'},
        {'key': 'bills', 'title': 'Bills', 'status': 'dropped', 'once': true},
      ],
    );
    Future<void> pumpArchive(PanelTab? tab) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: BlockTab(
            tab: tab,
            child: ListView(
              children: [
                TrackerRoutineArchiveBlock(
                  shown: shownProject,
                  links: linksTo(tabs),
                  tracker: tracker,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await pumpArchive(PanelTab.routines);
    expect(find.text(words.trackerRoutineArchiveNone), findsOneWidget);
    // The window keeps the shown project's list read (`SaqlumeWindow`).
    await tester.runAsync(() => tracker.watch(project));
    await tester.pumpAndSettle();
    expect(head(tester).title, 'Archive · 2');
    expect(
      tester.getTopLeft(key('tracker-periodic-closed-bills')).dy,
      lessThan(tester.getTopLeft(key('tracker-periodic-closed-stub')).dy),
      reason: 'by key',
    );
    expect(
      find.descendant(
        of: key('tracker-periodic-closed-stub'),
        matching: find.text('@stub'),
      ),
      findsOneWidget,
    );
    await tester.tap(key('tracker-periodic-closed-stub'));
    expect(tabs, [
      'place ${trackerTabPath(project, const TrackerRoutineKey('stub'))}',
    ]);
    for (final away in [PanelTab.tracker, null]) {
      await pumpArchive(away);
      expect(head(tester).title, 'Routine Archive · 2');
    }
  });

  // Task 522: «задачи Вручную, Периодические, Разовые сделай отдельными
  // блоками. у каждого блока своя кнопка +».
  group('a block for each kind (task 522)', () {
    List<RoutineTaskSummary> each() => [
      routine(1, 'By rule'),
      routine(2, 'By hand', rule: 'manual', manual: true),
      routine(3, 'One run', rule: 'once 2027-01-20 09:00', once: true),
      routine(4, 'Unknown', rule: 'when the moon is full'),
      routine(5, 'On events', rule: 'on low_power_mode:began'),
    ];

    blockTest('holds the routines of its kind, a rule this build cannot read '
        'among the periodic ones, and is named in full out of its tab', (
      tester,
    ) async {
      await withClock(Clock.fixed(now), () async {
        final tracker = await shown(tester, each());
        for (final (kind, rows, home, away) in [
          (RoutineKind.manual, {2}, 'By Hand · 1', 'Routines by Hand · 1'),
          (RoutineKind.once, {3}, 'One-Time · 1', 'One-Time Routines · 1'),
          (RoutineKind.event, {5}, 'On Events · 1', 'Routines on Events · 1'),
          (
            RoutineKind.periodic,
            {1, 4},
            'Periodic · 2',
            'Periodic Routines · 2',
          ),
        ]) {
          await pumpBlock(tester, tracker: tracker, tasks: each(), kind: kind);
          expect(head(tester).title, home);
          for (final number in [1, 2, 3, 4, 5]) {
            expect(
              key('tracker-periodic-r$number'),
              rows.contains(number) ? findsOneWidget : findsNothing,
              reason: '$number in ${kind.name}',
            );
          }
          for (final tab in [PanelTab.tracker, null]) {
            await pumpBlock(
              tester,
              tracker: tracker,
              tasks: each(),
              kind: kind,
              tab: tab,
            );
            expect(head(tester).title, away);
          }
        }
      });
    });

    blockTest('an empty one keeps its heading and its +, which opens a tab of '
        'its kind', (tester) async {
      final tabs = <String>[];
      final tracker = await shown(tester, const [], links: linksTo(tabs));
      await tester.runAsync(() => tracker.watch(project));
      for (final kind in RoutineKind.values) {
        tabs.clear();
        await pumpBlock(
          tester,
          tracker: tracker,
          links: linksTo(tabs),
          kind: kind,
        );
        expect(find.text(words.trackerRoutineNone), findsOneWidget);
        await tester.tap(key('tracker-routine-add-${kind.name}'));
        expect(trackerNewTabOf(tabs.single)?.routine, kind);
      }
    });

    blockTest('those on events fold apart too, and say under their rule what '
        'keeps them from running (task 383)', (tester) async {
      const rule = 'on low_power_mode:began low_disk_space:began';
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          routine(
            3,
            'Half deaf',
            rule: rule,
            deaf: const {'low_disk_space': RoutineDeafness.off},
          ),
          routine(4, 'Full disk', rule: rule, notWritten: 'No space left'),
          routine(
            5,
            'Paused',
            rule: rule,
            status: RoutineStatus.paused,
            notWritten: 'No space left',
          ),
        ]);
      });
      final error = Theme.of(tester.element(key('tracker-periodic-r3')))
          .colorScheme
          .error;
      Text trouble(int number) =>
          tester.widget<Text>(key('tracker-periodic-trouble-r$number-0'));
      expect(trouble(3).data, startsWith('Will not come, off'));
      expect(trouble(3).style?.color, isNot(error));
      expect(
        trouble(4).data,
        'Not started, its file could not be written: No space left',
      );
      expect(trouble(4).style?.color, error);

      expect(key('tracker-periodic-r5'), findsNothing);
      await tester.tap(key('tracker-routine-paused-event'));
      await tester.pumpAndSettle();
      expect(key('tracker-periodic-r5'), findsOneWidget);
      expect(
        key('tracker-periodic-trouble-r5-0'),
        findsNothing,
        reason: 'one on pause waits for nothing',
      );
      expect(window.layout.trackerRoutinePausedShown, {'$project#event'});
    });

    blockTest('those of one run on pause fold apart from the periodic ones', (
      tester,
    ) async {
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          routine(
            3,
            'One run',
            rule: 'once 2027-01-20 09:00',
            once: true,
            status: RoutineStatus.paused,
          ),
        ]);
      });
      expect(key('tracker-periodic-r3'), findsNothing);
      await tester.tap(key('tracker-routine-paused-once'));
      await tester.pumpAndSettle();
      expect(key('tracker-periodic-r3'), findsOneWidget);
      expect(window.layout.trackerRoutinePausedShown, {'$project#once'});
    });

    blockTest('the tab counts those that stand till the owner presses', (
      tester,
    ) async {
      await withClock(Clock.fixed(now), () async {
        final tasks = [
          routine(1, 'Changed', commandChanged: true),
          routine(2, 'Edited', rule: 'manual', manual: true, editsOpen: 1),
          routine(3, 'Late', next: now.subtract(const Duration(minutes: 10))),
          routine(4, 'Going', phase: RoutinePhase.command),
          routine(5, 'Elsewhere', of: '/elsewhere', commandChanged: true),
          // Their rows say the pause and the run: codex review of task 522,
          // round 1, finding 6.
          routine(6, 'Paused', status: RoutineStatus.paused),
          routine(7, 'P edited', status: RoutineStatus.paused, editsOpen: 2),
          routine(
            8,
            'P changed',
            status: RoutineStatus.paused,
            commandChanged: true,
          ),
          routine(9, 'G edited', phase: RoutinePhase.command, editsOpen: 1),
        ];
        final tracker = await shown(tester, tasks);
        expect(routinesWaitingForOwner(tracker, tasks, project), 5);
        expect(routinesWaitingForOwner(tracker, tasks, null), 0);
      });
    });
  });

  group('the tasks on pause (task 325)', () {
    double top(WidgetTester tester, String name) =>
        tester.getTopLeft(key(name)).dy;

    blockTest('stand under the others, folded under their row at first, '
        'as an epic\'s closed ones', (tester) async {
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          routine(1, 'Asleep', status: RoutineStatus.paused),
          routine(2, 'Going', phase: RoutinePhase.command),
          routine(3, 'Met', status: RoutineStatus.stopped),
          routine(4, 'Dozing', status: RoutineStatus.paused),
          routine(5, 'Quiet'),
        ]);
      });
      expect(
        head(tester).title,
        words.trackerRoutineBlockCount('periodic', 5),
        reason: 'the title counts them all',
      );
      expect(find.text(words.trackerRoutinePausedFold(2)), findsOneWidget);
      expect(key('tracker-periodic-r1'), findsNothing);
      expect(key('tracker-periodic-r4'), findsNothing);
      final fold = top(tester, 'tracker-routine-paused-periodic');
      for (final number in [2, 3, 5]) {
        expect(
          top(tester, 'tracker-periodic-r$number'),
          lessThan(fold),
          reason: 'the condition met is no pause: it calls the owner',
        );
      }
      expect(window.layout.trackerRoutinePausedShown, isEmpty);

      await tester.tap(key('tracker-routine-paused-periodic'));
      await tester.pumpAndSettle();
      expect(window.layout.trackerRoutinePausedShown, {project});
      final one = top(tester, 'tracker-periodic-r1');
      final four = top(tester, 'tracker-periodic-r4');
      expect(one, greaterThan(fold));
      expect(four, greaterThan(one), reason: 'by key');

      await tester.tap(key('tracker-routine-paused-periodic'));
      await tester.pumpAndSettle();
      expect(key('tracker-periodic-r1'), findsNothing);
      expect(window.layout.trackerRoutinePausedShown, isEmpty);
    });

    blockTest('one on pause whose run is going stands with the others by '
        'its pill', (tester) async {
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          routine(
            1,
            'Paused mid-run',
            status: RoutineStatus.paused,
            phase: RoutinePhase.command,
          ),
        ]);
      });
      expect(pill(tester, 1), words.trackerRoutinePill('running'));
      expect(key('tracker-routine-paused-periodic'), findsNothing);
    });

    blockTest('the one whose tab is on screen stands there folded too', (
      tester,
    ) async {
      window.showTrackerShown(
        trackerTabPath(project, const TrackerRoutineKey('r4')),
      );
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          routine(1, 'Asleep', status: RoutineStatus.paused),
          routine(4, 'Dozing', status: RoutineStatus.paused),
        ]);
      });
      expect(key('tracker-periodic-r1'), findsNothing);
      expect(key('tracker-periodic-r4'), findsOneWidget);
      window.showTrackerShown(
        trackerTabPath('/elsewhere', const TrackerRoutineKey('r1')),
      );
      await tester.pumpAndSettle();
      expect(
        key('tracker-periodic-r1'),
        findsNothing,
        reason: 'another project\'s tab of that number is not this one',
      );
      expect(key('tracker-periodic-r4'), findsNothing);
    });

    blockTest('stand unfolded as the layout keeps it', (tester) async {
      window.setTrackerRoutinePausedShown(project, true);
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          routine(1, 'Asleep', status: RoutineStatus.paused),
        ]);
      });
      expect(key('tracker-periodic-r1'), findsOneWidget);
    });
  });

  // «добавить кнопку создания периодических задач в блоке периодических
  // задач» (task 323).
  blockTest('the + opens the tab of a new periodic task, even with none', (
    tester,
  ) async {
    final tabs = <String>[];
    final tracker = await shown(tester, const [], links: linksTo(tabs));
    expect(
      key('tracker-routine-add-periodic'),
      findsNothing,
      reason: 'no + before the list is read',
    );
    // The window keeps the shown project's list read (`SaqlumeWindow`).
    await tester.runAsync(() => tracker.watch(project));
    await tester.pumpAndSettle();
    expect(
      tester.widget<BlockAction>(key('tracker-routine-add-periodic')).tooltip,
      words.trackerAddRoutine,
    );
    await tester.tap(key('tracker-routine-add-periodic'));
    final opened = trackerNewTabOf(tabs.single);
    expect(opened?.project, project);
    expect(opened?.routine, RoutineKind.periodic);
    expect(opened?.epic, isNull);
    expect(tracker.newDraft(tabs.single), isNull);
  });

  blockTest('no + where no tab opens', (tester) async {
    final tracker = await shown(tester, [routine(84, 'Mail')]);
    await tester.runAsync(() => tracker.watch(project));
    await tester.pumpAndSettle();
    expect(tracker.list(project), isNotNull);
    expect(key('tracker-routine-add-periodic'), findsNothing);
  });

  blockTest('a project with none says so', (tester) async {
    await shown(tester, [routine(1, 'Elsewhere', of: '/elsewhere')]);
    expect(head(tester).title, words.trackerRoutineBlockCount('periodic', 0));
    expect(find.text(words.trackerRoutineNone), findsOneWidget);
  });
}

/// A window whose terminals have every run.
final class _Terminals extends ChangeNotifier implements RoutineTerminals {
  _Terminals(this._show);
  final void Function(String project, String routine) _show;

  @override
  VoidCallback? showing(String project, String routine) =>
      () => _show(project, routine);
}
