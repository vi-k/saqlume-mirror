import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/tracker_releases_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show TrackerNumber, trackerTabPath;
import 'package:saqlume/tracker/tracker_pill.dart' show TrackerPill;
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

/// «Блок „Выпуски“» of
/// `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`.
void main() {
  late Directory root;
  late String project;
  late TodoBook book;
  late WindowController window;
  late FakeHelper helper;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    root = Directory.systemTemp.createTempSync('tracker_releases_block_test');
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

  Map<String, Object?> task(
    int number,
    String title, {
    String status = 'open',
    int? release,
  }) => {
    'number': number,
    'folder': '$number',
    'is_epic': false,
    'epic': null,
    'title': title,
    'status': status,
    'order': number * 1024,
    'created': '2026-11-19 10:00',
    'closed': null,
    'entries': 0,
    'images': 0,
    'header_broken': false,
    'duplicate': false,
    'type': 'feature',
    'release': ?release,
  };

  Map<String, Object?> release(int number, String title, {String? stage}) => {
    ...task(number, title),
    'folder': '$number-release',
    'is_release': true,
    'status': null,
    'type': null,
    'stage': ?stage,
  };

  /// A closed release of the archive's index, closed on [day] of November.
  Map<String, Object?> closed(int number, String title, int day) => {
    'number': number,
    'kind': 'release',
    'status': null,
    'title': title,
    'epic': null,
    'path': '$number-release',
    'created': '2026-11-01T10:00:00+05:00',
    'closed': '2026-11-${day.toString().padLeft(2, '0')}T14:02:11+05:00',
    'commit': 'abc1234',
  };

  List<Map<String, Object?>> changes() => [
    for (final request in helper.requests)
      if (request.type == 'tracker_change')
        (request.payload['change']! as Map).cast<String, Object?>(),
  ];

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
              width: 300,
              child: ListView(
                shrinkWrap: true,
                children: [
                  TrackerReleasesBlock(
                    book: book,
                    window: window,
                    links: links,
                    tracker: tracker,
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
    List<Map<String, Object?>> items, {
    List<Map<String, Object?>> archived = const [],
    bool on = true,
    ConsoleLinks? links,
  }) async {
    Directory('$project/.tracker').createSync();
    final tracker = await trackerOf(tester, items, archived: archived, on: on);
    book.showProject(project);
    await pumpBlock(tester, tracker: tracker, links: links);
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
        ..tab = (path, {line, at}) {
          tabs.add(path);
          return true;
        }
        // A row pressed: as a press on an item (task 238), told apart from
        // a tab opened (the review of task 125) and from its link `#N`.
        ..pressItem = ((project, number, {by}) =>
            tabs.add('place ${trackerTabPath(project, number)}'))
        ..trackerItem = (project, number) =>
            tabs.add('link ${trackerTabPath(project, number)}');

  CompactBlock head(WidgetTester tester) =>
      tester.widget<CompactBlock>(find.byType(CompactBlock));

  Finder key(String name) => find.byKey(ValueKey(name));

  blockTest('open releases stand with their count, stage and pill', (
    tester,
  ) async {
    await shown(tester, [
      release(5, 'v1.0', stage: 'changes'),
      task(6, 'Part', status: 'working', release: 5),
      task(7, 'Loose'),
    ]);
    expect(head(tester).title, words.trackerReleasesBlock(1));
    expect(key('tracker-release-head-5-release'), findsOneWidget);
    expect(find.text('v1.0'), findsOneWidget);
    expect(find.textContaining(words.trackerReleaseCount(1)), findsOneWidget);
    expect(find.textContaining('Changes'), findsOneWidget);
    expect(key('tracker-row-6'), findsNothing, reason: 'tasks are not here');
    expect(key('tracker-archived-release-3'), findsNothing);
  });

  blockTest('all tells VoiceOver whether it is on, and a closed one is a '
      'button', (tester) async {
    final semantics = tester.ensureSemantics();
    await shown(
      tester,
      [release(5, 'v1.0')],
      archived: [closed(3, 'v0.9', 20)],
    );
    final all = find.semantics.byLabel(words.trackerReleasesShowAll);
    Matcher says({required bool on}) => isSemantics(
      // A button that is on is read by macOS as a button alone.
      isButton: false,
      hasTapAction: true,
      hasToggledState: true,
      isToggled: on,
    );
    expect(all.evaluate().single, says(on: false));
    tester.semantics.tap(all);
    await tester.pumpAndSettle();
    expect(all.evaluate().single, says(on: true));
    for (final name in ['v1.0', 'v0.9']) {
      expect(
        find.semantics.byLabel(RegExp(RegExp.escape(name))).evaluate().single,
        isSemantics(isButton: true, hasTapAction: true),
        reason: name,
      );
    }
    semantics.dispose();
  });

  blockTest('all adds the closed ones below, newest first, for the project', (
    tester,
  ) async {
    await shown(
      tester,
      [release(5, 'v1.0')],
      archived: [closed(2, 'v0.8', 10), closed(3, 'v0.9', 20)],
    );
    expect(key('tracker-archived-release-3'), findsNothing);
    await tester.tap(key('tracker-releases-all'));
    await tester.pumpAndSettle();
    expect(window.layout.trackerAllReleases, {project});
    final open = tester.getTopLeft(key('tracker-release-head-5-release')).dy;
    final newer = tester.getTopLeft(key('tracker-archived-release-3')).dy;
    final older = tester.getTopLeft(key('tracker-archived-release-2')).dy;
    expect(open, lessThan(newer));
    expect(newer, lessThan(older));
    // Solid, as in the tab of a release (task 499).
    expect(
      tester.widget<TrackerPill>(key('tracker-release-pill-3')).onPlate,
      isTrue,
    );
    // The head counts the open ones.
    expect(head(tester).title, words.trackerReleasesBlock(1));
    await tester.tap(key('tracker-releases-all'));
    await tester.pumpAndSettle();
    expect(window.layout.trackerAllReleases, isEmpty);
    expect(key('tracker-archived-release-3'), findsNothing);
  });

  // Task 268: open before the owner, a closed release wears the frame «here»
  // as an open one does.
  blockTest('a closed release open in the tab wears the frame «here»', (
    tester,
  ) async {
    window.setTrackerAllReleases(project, true);
    await shown(
      tester,
      [release(5, 'v1.0')],
      archived: [closed(3, 'v0.9', 20)],
    );
    expect(find.byType(HereRowGround), findsNothing);
    window.showTrackerHere({trackerTabPath(project, TrackerNumber(3))});
    await tester.pump();
    expect(find.byType(HereRowGround), findsOneWidget);
    expect(key('tracker-here-3'), findsOneWidget);
    // An open release's whole section wears it, as an epic's does.
    window.showTrackerHere({trackerTabPath(project, TrackerNumber(5))});
    await tester.pump();
    expect(find.byType(HereRowGround), findsNothing);
    final section =
        tester
                .widget<DecoratedBox>(
                  find.descendant(
                    of: key('tracker-here-5'),
                    matching: key('tracker-release-5-release'),
                  ),
                )
                .decoration
            as BoxDecoration;
    expect(
      section.border,
      Border.all(
        color: hereFrame(Theme.of(tester.element(key('tracker-here-5')))),
      ),
    );
  });

  blockTest('a closed release opens its tab', (tester) async {
    final tabs = <String>[];
    window.setTrackerAllReleases(project, true);
    await shown(
      tester,
      const [],
      archived: [closed(3, 'v0.9', 20)],
      links: linksTo(tabs),
    );
    await tester.tap(key('tracker-archived-release-3'));
    await tester.pumpAndSettle();
    expect(tabs, ['place ${trackerTabPath(project, TrackerNumber(3))}']);
  });

  blockTest('plus asks a name and makes an empty release', (tester) async {
    await shown(tester, [release(5, 'v1.0')]);
    await tester.tap(key('tracker-releases-add'));
    await tester.pumpAndSettle();
    await tester.enterText(key('tracker-release-name-field'), ' hotfix 0.5.1 ');
    await tester.tap(find.text(words.trackerNewCreate));
    await tester.pumpAndSettle();
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(changes(), [
      {'kind': 'new_release', 'title': 'hotfix 0.5.1'},
    ]);
  });

  blockTest('a cancelled name makes nothing', (tester) async {
    await shown(tester, [release(5, 'v1.0')]);
    await tester.tap(key('tracker-releases-add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(words.stopCancel));
    await tester.pumpAndSettle();
    expect(changes(), isEmpty);
  });

  blockTest('releases off say so and have no plus', (tester) async {
    await shown(tester, [release(5, 'v1.0')], on: false);
    expect(find.text(words.trackerReleasesOffNote), findsOneWidget);
    expect(key('tracker-releases-add'), findsNothing);
    // A release made before stays in view.
    expect(key('tracker-release-head-5-release'), findsOneWidget);
  });

  blockTest('no releases says so', (tester) async {
    await shown(tester, [task(7, 'Loose')]);
    expect(find.text(words.trackerReleasesNone), findsOneWidget);
    expect(key('tracker-releases-add'), findsOneWidget);
  });

  blockTest('without a session, a helper or a tracker the block says so as '
      'the tracker block does', (tester) async {
    final tracker = await trackerOf(tester, const []);
    await pumpBlock(tester, tracker: tracker);
    expect(find.text(words.todoBlockNoConsole), findsOneWidget);

    book.showProject(project);
    await tester.pumpAndSettle();
    expect(find.text(words.trackerWorkingNoTracker), findsOneWidget);

    Directory('$project/.tracker').createSync();
    await pumpBlock(tester);
    expect(find.text(words.todoTrackerNeedsHelper), findsOneWidget);
  });
}
