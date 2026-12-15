import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/periodic_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart'
    show CompactBlockKind, blockSign;
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart' show markCalling;
import 'package:saqlume/panel/blocks/tracker_periodic_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show trackerNewTabOf, trackerTabPath;
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerPeriodicColour;
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/todo_io.dart';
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
  late TodoBook book;
  late WindowController window;
  late FakeHelper helper;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    root = Directory.systemTemp.createTempSync('tracker_periodic_block_test');
    project = root.resolveSymbolicLinksSync();
    Directory('$project/.git').createSync();
    book = TodoBook(settle: const Duration(hours: 1), finder: findTodoAtOnce);
    window = WindowController(memory: ListMemory());
    helper = FakeHelper();
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  void blockTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      await closingTodoBook(tester, () => book, () => body(tester));
    }, variant: _macOS);
  }

  /// A tracker book over a helper that lists [items] for the project with
  /// the archive's [archived] rows, connected unless told otherwise.
  Future<TrackerBook> trackerOf(
    WidgetTester tester,
    List<Map<String, Object?>> items, {
    List<Map<String, Object?>> archived = const [],
    bool on = true,
    bool connect = true,
  }) async {
    final list = {
      'project': project,
      'exists': true,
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
    List<PeriodicTaskSummary> tasks = const [],
    double width = 300,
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
                  TrackerPeriodicBlock(
                    book: book,
                    tasks: tasks,
                    links: links,
                    tracker: tracker,
                    window: window,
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
    List<PeriodicTaskSummary> tasks, {
    ConsoleLinks? links,
    double width = 300,
  }) async {
    Directory('$project/.tracker').createSync();
    final tracker = await trackerOf(tester, const []);
    book.showProject(project);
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
        ..tab = (path, {line}) {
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

  PeriodicTaskSummary periodic(
    int number,
    String title, {
    String? of,
    PeriodicStatus status = PeriodicStatus.open,
    String? rule = 'every 30m',
    DateTime? next,
    PeriodicPhase? phase,
    bool commandChanged = false,
    PeriodicRunLine? last,
    int editsOpen = 0,
    String? when,
    DateTime? due,
    PeriodicPause? paused,
    bool lowered = false,
  }) => PeriodicTaskSummary(
    project: of ?? project,
    number: number,
    title: title,
    status: status,
    runner: PeriodicRunner.command,
    rule: rule,
    next: next ?? now.add(const Duration(minutes: 20)),
    phase: phase,
    commandChanged: commandChanged,
    last: last,
    editsOpen: editsOpen,
    when: when,
    due: due,
    paused: paused,
    lowered: lowered,
  );

  CompactBlock head(WidgetTester tester) =>
      tester.widget<CompactBlock>(find.byType(CompactBlock));

  Finder key(String name) => find.byKey(ValueKey(name));

  String? pill(WidgetTester tester, int number) {
    final found = key('tracker-periodic-pill-$number');
    if (found.evaluate().isEmpty) return null;
    return tester.widget<TrackerPill>(found).words;
  }

  blockTest('a session\'s edit waits for you, its pill taking the task\'s '
      'feed to it (task 334)', (tester) async {
    final tabs = <String>[];
    late TrackerBook tracker;
    await withClock(Clock.fixed(now), () async {
      tracker = await shown(tester, [
        periodic(2, 'Quiet'),
        periodic(3, 'Edited', editsOpen: 1),
      ], links: linksTo(tabs));
    });
    expect(pill(tester, 2), isNull);
    expect(key('tracker-periodic-edits-2'), findsNothing);
    expect(pill(tester, 3), 'WAITING FOR YOU');
    expect(
      tester.widget<TrackerOffersPill>(key('tracker-periodic-edits-3')).count,
      1,
    );

    await tester.tap(key('tracker-periodic-edits-3'));
    await tester.pumpAndSettle();
    final tab = trackerTabPath(project, 3);
    expect(tabs, ['place $tab']);
    expect(tracker.offersAsked(tab), isTrue);
  });

  blockTest('the project\'s periodic tasks stand with their pills', (
    tester,
  ) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        periodic(3, 'Paused', status: PeriodicStatus.paused),
        periodic(1, 'Going', phase: PeriodicPhase.command),
        periodic(2, 'Quiet'),
        periodic(4, 'Met', status: PeriodicStatus.stopped),
        periodic(5, 'Changed', commandChanged: true),
        periodic(6, 'Late', next: now.subtract(const Duration(minutes: 10))),
        periodic(7, 'Elsewhere', of: '/elsewhere'),
      ]);
    });
    expect(head(tester).title, words.trackerPeriodicBlock(6));
    expect(
      key('tracker-periodic-7'),
      findsNothing,
      reason: 'another project\'s task is not here',
    );
    final tops = [
      for (final number in [1, 2, 4, 5, 6])
        tester.getTopLeft(key('tracker-periodic-$number')).dy,
    ];
    expect(tops, [...tops]..sort(), reason: 'by number');
    expect(pill(tester, 1), words.trackerPeriodicPill('running'));
    expect(pill(tester, 2), isNull);
    // The one on pause stands under its folded row (task 325).
    expect(key('tracker-periodic-3'), findsNothing);
    await tester.tap(key('tracker-periodic-paused-fold'));
    await tester.pumpAndSettle();
    expect(pill(tester, 3), words.trackerPeriodicPill('paused'));
    expect(pill(tester, 4), words.trackerPeriodicPill('conditionMet'));
    expect(pill(tester, 5), words.trackerPeriodicPill('commandChanged'));
    expect(pill(tester, 6), words.trackerPeriodicPill('overdue'));
  });

  blockTest('a task waiting for the owner to be away: a quiet outlined pill, '
      'its condition and due time, its interruption (task 152)', (
    tester,
  ) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        periodic(
          152,
          'Models',
          rule: 'every 2h',
          when: 'away',
          phase: PeriodicPhase.away,
          due: now.subtract(const Duration(minutes: 40)),
          last: PeriodicRunLine(
            id: '152-3',
            started: now.subtract(const Duration(hours: 1)),
            ended: now.subtract(const Duration(minutes: 50)),
            outcome: PeriodicOutcome.nothing,
            why: 'owner back',
            interrupted: 3,
          ),
        ),
      ]);
    });
    expect(pill(tester, 152), words.trackerPeriodicPill('awaitingAway'));
    expect(
      tester.widget<TrackerPill>(key('tracker-periodic-pill-152')).outlined,
      isTrue,
    );
    expect(find.textContaining(words.trackerPeriodicWhenAway), findsOneWidget);
    expect(find.textContaining(words.trackerPeriodicDue('')), findsOneWidget);
    expect(
      find.textContaining(
        words.trackerPeriodicInterruptedTimes(
          words.trackerPeriodicWhy('ownerBack'),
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
        periodic(
          349,
          'The full tier of the models while away',
          rule: 'every 10m',
          when: 'away',
          phase: PeriodicPhase.command,
          paused: PeriodicPause(
            by: const [LoadPauseBy.hot],
            since: now.subtract(const Duration(minutes: 3)),
          ),
        ),
        periodic(350, 'Mail', phase: PeriodicPhase.command, lowered: true),
      ], width: 244);
    });
    expect(tester.takeException(), isNull);
    expect(pill(tester, 349), 'RUN PAUSED');
    expect(
      tester.widget<TrackerPill>(key('tracker-periodic-pill-349')).outlined,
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
        periodic(
          152,
          'The full tier of the models while away',
          when: 'away',
          phase: PeriodicPhase.away,
          due: now.subtract(const Duration(minutes: 40)),
        ),
      ], width: 244);
    });
    expect(tester.takeException(), isNull);
    expect(pill(tester, 152), words.trackerPeriodicPill('awaitingAway'));
  });

  // A run that found something is red as an agent calling, as the mock-up
  // has it (task 152, design «Окно», scene 5; review of task 152, finding
  // 14); any other end is quiet.
  blockTest('the line of a run that found something is red', (tester) async {
    PeriodicRunLine ended(String id, PeriodicOutcome outcome) =>
        PeriodicRunLine(
          id: id,
          started: now.subtract(const Duration(minutes: 11)),
          ended: now.subtract(const Duration(minutes: 10)),
          outcome: outcome,
        );
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        periodic(1, 'Found', last: ended('1-2', PeriodicOutcome.found)),
        periodic(2, 'Nothing', last: ended('2-2', PeriodicOutcome.nothing)),
      ]);
    });
    Color? colour(int number) => tester
        .widget<Text>(
          find.descendant(
            of: key('tracker-periodic-$number'),
            matching: find.byKey(ValueKey('tracker-periodic-last-$number')),
          ),
        )
        .style
        ?.color;
    final brightness = Theme.of(tester.element(key('tracker-periodic-1')))
        .brightness;
    expect(colour(1), markCalling(brightness));
    expect(colour(2), isNot(markCalling(brightness)));
  });

  blockTest('a row says its rule, next time and last run', (tester) async {
    await withClock(Clock.fixed(now), () async {
      await shown(tester, [
        periodic(
          1,
          'Mail',
          last: PeriodicRunLine(
            id: '1-4',
            started: now.subtract(const Duration(minutes: 11)),
            ended: now.subtract(const Duration(minutes: 10)),
            outcome: PeriodicOutcome.failed,
            why: 'exit 3',
          ),
        ),
        periodic(2, 'Links', rule: 'at 09:00 mon,wed'),
        periodic(3, 'Asked', rule: null),
        periodic(4, 'Bill', rule: 'at 09:00 monthly 31'),
      ]);
    });
    expect(find.textContaining('every 31st at 09:00 · next '), findsOneWidget);
    expect(
      find.textContaining(words.trackerPeriodicEveryMinutes(30)),
      findsOneWidget,
    );
    expect(find.textContaining(words.trackerPeriodicNext('')), findsWidgets);
    expect(
      find.textContaining(words.trackerPeriodicFailed('exit 3')),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        words.trackerPeriodicAtDays(
          '${words.trackerPeriodicWeekday('mon')}, '
              '${words.trackerPeriodicWeekday('wed')}',
          '09:00',
        ),
      ),
      findsOneWidget,
    );
    expect(find.textContaining(words.trackerPeriodicOnRequest), findsOneWidget);
    expect(find.text(words.trackerPeriodicNoRuns), findsNWidgets(3));
  });

  blockTest('a first run going is said so, not as no runs yet beside its '
      'RUNNING pill (the owner\'s word, 2026-12-14)', (tester) async {
    await shown(tester, [periodic(84, 'Mail', phase: PeriodicPhase.agent)]);
    expect(find.text(words.trackerPeriodicFirstRun), findsOneWidget);
    expect(find.text(words.trackerPeriodicNoRuns), findsNothing);
  });

  blockTest('a first run that stands is not said to go (task 152)', (
    tester,
  ) async {
    await shown(tester, [
      periodic(
        84,
        'Mail',
        phase: PeriodicPhase.command,
        paused: PeriodicPause(by: const [LoadPauseBy.hot], since: now),
      ),
    ]);
    expect(find.text(words.trackerPeriodicFirstRun), findsNothing);
    expect(find.text(words.trackerPeriodicFirstRunPaused), findsOneWidget);
  });

  blockTest('a first run waiting for the window is no run going: it has '
      'had none yet (review round 3)', (tester) async {
    await shown(tester, [periodic(84, 'Mail', phase: PeriodicPhase.waiting)]);
    expect(find.text(words.trackerPeriodicNoRuns), findsOneWidget);
    expect(find.text(words.trackerPeriodicFirstRun), findsNothing);
  });

  blockTest('a press opens the task\'s tab', (tester) async {
    final tabs = <String>[];
    await shown(tester, [periodic(84, 'Mail')], links: linksTo(tabs));
    await tester.tap(key('tracker-periodic-84'));
    expect(tabs, ['place ${trackerTabPath(project, 84)}']);
  });

  blockTest('a row wears its violet alarm clock in the column before its '
      'number, and its rule\'s line no sign (task 324)', (tester) async {
    await shown(tester, [periodic(84, 'Mail')]);
    final row = key('tracker-periodic-84');
    final mark = find.descendant(
      of: row,
      matching: key('tracker-periodic-mark'),
    );
    expect(mark, findsOneWidget);
    final sign = tester.widget<AgentMark>(mark);
    expect(sign.sign, AgentSign.alarm);
    expect(
      sign.color,
      trackerPeriodicColour(Brightness.light),
      reason: 'the palette\'s violet: «Б. Фиолетовый палитры»',
    );
    expect(
      tester.getTopLeft(mark).dx,
      lessThan(tester.getTopLeft(find.textContaining('#84')).dx),
      reason: 'before the number',
    );
    expect(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) => widget is AgentMark && widget.sign == AgentSign.repeat,
        ),
      ),
      findsNothing,
      reason: 'the clock in the column stands for the old sign of the rule',
    );
    expect(
      blockSign(CompactBlockKind.trackerPeriodic),
      AgentSign.alarm,
      reason: 'the block\'s heading wears the same clock',
    );
  });

  group('the tasks on pause (task 325)', () {
    double top(WidgetTester tester, String name) =>
        tester.getTopLeft(key(name)).dy;

    blockTest('stand under the others, folded under their row at first, '
        'as an epic\'s closed ones', (tester) async {
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          periodic(1, 'Asleep', status: PeriodicStatus.paused),
          periodic(2, 'Going', phase: PeriodicPhase.command),
          periodic(3, 'Met', status: PeriodicStatus.stopped),
          periodic(4, 'Dozing', status: PeriodicStatus.paused),
          periodic(5, 'Quiet'),
        ]);
      });
      expect(
        head(tester).title,
        words.trackerPeriodicBlock(5),
        reason: 'the title counts them all',
      );
      expect(find.text(words.trackerPeriodicPausedFold(2)), findsOneWidget);
      expect(key('tracker-periodic-1'), findsNothing);
      expect(key('tracker-periodic-4'), findsNothing);
      final fold = top(tester, 'tracker-periodic-paused-fold');
      for (final number in [2, 3, 5]) {
        expect(
          top(tester, 'tracker-periodic-$number'),
          lessThan(fold),
          reason: 'the condition met is no pause: it calls the owner',
        );
      }
      expect(window.layout.trackerPeriodicPausedShown, isEmpty);

      await tester.tap(key('tracker-periodic-paused-fold'));
      await tester.pumpAndSettle();
      expect(window.layout.trackerPeriodicPausedShown, {project});
      final one = top(tester, 'tracker-periodic-1');
      final four = top(tester, 'tracker-periodic-4');
      expect(one, greaterThan(fold));
      expect(four, greaterThan(one), reason: 'by number');

      await tester.tap(key('tracker-periodic-paused-fold'));
      await tester.pumpAndSettle();
      expect(key('tracker-periodic-1'), findsNothing);
      expect(window.layout.trackerPeriodicPausedShown, isEmpty);
    });

    blockTest('one on pause whose run is going stands with the others by '
        'its pill', (tester) async {
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          periodic(
            1,
            'Paused mid-run',
            status: PeriodicStatus.paused,
            phase: PeriodicPhase.command,
          ),
        ]);
      });
      expect(pill(tester, 1), words.trackerPeriodicPill('running'));
      expect(key('tracker-periodic-paused-fold'), findsNothing);
    });

    blockTest('the one whose tab is on screen stands there folded too', (
      tester,
    ) async {
      window.showTrackerShown(trackerTabPath(project, 4));
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          periodic(1, 'Asleep', status: PeriodicStatus.paused),
          periodic(4, 'Dozing', status: PeriodicStatus.paused),
        ]);
      });
      expect(key('tracker-periodic-1'), findsNothing);
      expect(key('tracker-periodic-4'), findsOneWidget);
      window.showTrackerShown(trackerTabPath('/elsewhere', 1));
      await tester.pumpAndSettle();
      expect(
        key('tracker-periodic-1'),
        findsNothing,
        reason: 'another project\'s tab of that number is not this one',
      );
      expect(key('tracker-periodic-4'), findsNothing);
    });

    blockTest('stand unfolded as the layout keeps it', (tester) async {
      window.setTrackerPeriodicPausedShown(project, true);
      await withClock(Clock.fixed(now), () async {
        await shown(tester, [
          periodic(1, 'Asleep', status: PeriodicStatus.paused),
        ]);
      });
      expect(key('tracker-periodic-1'), findsOneWidget);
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
      key('tracker-periodic-add'),
      findsNothing,
      reason: 'no + before the list is read',
    );
    // The window keeps the shown project's list read (`SaqlumeWindow`).
    await tester.runAsync(() => tracker.watch(project));
    await tester.pumpAndSettle();
    expect(
      tester.widget<BlockAction>(key('tracker-periodic-add')).tooltip,
      words.trackerAddPeriodic,
    );
    await tester.tap(key('tracker-periodic-add'));
    final opened = trackerNewTabOf(tabs.single);
    expect(opened?.project, project);
    expect(opened?.periodic, isTrue);
    expect(opened?.epic, isNull);
    expect(tracker.newDraft(tabs.single), isNull);
  });

  blockTest('no + where no tab opens', (tester) async {
    final tracker = await shown(tester, [periodic(84, 'Mail')]);
    await tester.runAsync(() => tracker.watch(project));
    await tester.pumpAndSettle();
    expect(tracker.list(project), isNotNull);
    expect(key('tracker-periodic-add'), findsNothing);
  });

  blockTest('a project with none says so', (tester) async {
    await shown(tester, [periodic(1, 'Elsewhere', of: '/elsewhere')]);
    expect(head(tester).title, words.trackerPeriodicBlock(0));
    expect(find.text(words.trackerPeriodicNone), findsOneWidget);
  });
}
