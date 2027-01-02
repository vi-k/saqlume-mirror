import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/dashboard/project/project_page.dart';
import 'package:saqlume/dashboard/project/project_short_name.dart';
import 'package:saqlume/dashboard/project/project_tracker_cards.dart';
import 'package:saqlume/dashboard/project/project_types_card.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/compact_block.dart' show flaggedColour;
import 'package:saqlume/tracker/todo_file.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_filter.dart' show TrackerShelf;
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_offers.dart' show trackerRefusalSaid;
import 'package:saqlume/tracker/tracker_short_name.dart';
import 'package:saqlume/tracker/tracker_workflow_view.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/real_io.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_workflow_fixture.dart';
import '../support/window_consoles.dart';
import '../support/worktree_on_disk.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

final _start = find.byKey(const Key('project-page-start-tracker'));
final _create = find.byKey(const Key('project-page-create-task'));
final _shortName = find.byKey(const Key('project-page-short-name-open'));
final _name = find.byKey(const Key('project-page-short-name'));
final _save = find.byKey(const Key('project-page-short-name-save'));

/// The short name and the card of the tracker on a project's page (task 533).
void main() {
  late Directory root;
  late String project;
  late String folder;
  late WindowController window;

  setUp(() {
    root = Directory.systemTemp.createTempSync('project_cards_test');
    project = root.resolveSymbolicLinksSync();
    folder = project.substring(project.lastIndexOf('/') + 1);
    Directory('$project/.git').createSync();
    window = WindowController(memory: ListMemory());
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  void cardTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, body, variant: _macOS);
  }

  /// The project's list as the helper answers it, its workflow with the short
  /// name [name]; a helper of before says neither it nor [fields].
  Map<String, Object?> list({
    int revision = 1,
    String? git,
    String? name,
    List<String>? fields = const [],
    List<Map<String, Object?>>? types,
    String? defaultType,
    bool workflow = true,
  }) => {
    'project': project,
    'exists': true,
    'revision': revision,
    'git': ?git,
    if (workflow)
      'workflow': {
        'origin': 'standard',
        'problems': <Object?>[],
        'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
        'types': ?types,
        'default_type': ?defaultType,
        if (fields != null) 'short_name': name,
        'session_fields': ?fields,
      },
    'items': <Object?>[],
    'aliases': <String, Object?>{},
    'notes': null,
  };

  /// Lets what came from the helper, on the real loop, reach the widgets.
  Future<void> turns(WidgetTester tester) async {
    for (var turn = 0; turn < 3; turn++) {
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
    }
  }

  /// The cards over a helper that answers [answer] for the project's list;
  /// [tracked], the project has a tracker, which the window follows.
  Future<(FakeHelper, TrackerBook, NoLinkOpener, List<String>)> pumpCards(
    WidgetTester tester, {
    Map<String, Object?>? answer,
    bool tracked = true,
    bool connect = true,
    bool Function(String path, {int? line, String? at, String? from})? tab,
    void Function(FakeHelper helper)? before,
    TodoImportFinder? find,
    String? page,
  }) async {
    if (tracked) {
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
    }
    final helper = FakeHelper()
      ..reply('tracker_list', answer ?? list())
      ..reply('tracker_change', answer ?? list())
      ..reply('tracker_workflow', {'origin': 'standard', 'files': <Object?>[]});
    refuseWorkflowShapesTheHelperRefuses(helper);
    before?.call(helper);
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
    if (tracked) unawaited(tracker.watch(project));
    final opener = NoLinkOpener();
    final tabs = <String>[];
    final links =
        ConsoleLinks(
            opener: opener,
            home: root.parent.resolveSymbolicLinksSync(),
            hostNames: const {},
            note: (_) {},
            beep: () {},
            exists: (_) => true,
          )
          ..tab =
              tab ??
              (path, {line, at, from}) {
                if (!path.startsWith('tracker')) return false;
                tabs.add(path);
                return true;
              };
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ProjectShortName(
                  project: project,
                  tracker: tracker,
                  home: links.home,
                ),
                ProjectTrackerCards(
                  project: page ?? project,
                  tracker: tracker,
                  window: window,
                  links: links,
                  findImport:
                      find ??
                      (project, chosen) async => todoImportOf(project, chosen),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await turns(tester);
    return (helper, tracker, opener, tabs);
  }

  bool pressable(WidgetTester tester, Finder button) =>
      tester.widget<ButtonStyleButton>(button).enabled;

  /// Whether the button that says [label] takes a press.
  bool pressed(WidgetTester tester, String label) => pressable(
    tester,
    find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    ),
  );

  List<Object?> changes(FakeHelper helper) => [
    for (final request in helper.requests)
      if (request.type == 'tracker_change')
        (request.payload['change']! as Map)['kind'],
  ];

  List<Map<String, Object?>> saves(FakeHelper helper) => [
    for (final request in helper.requests)
      if (request.payload['action'] == 'short_name') request.payload,
  ];

  List<Map<String, Object?>> asked(FakeHelper helper) => [
    for (final request in helper.requests)
      if (request.type == 'tracker_workflow') request.payload,
  ];

  test('a short name is held to the rule the helper holds it to', () {
    final cases = jsonDecode(
      File('protocol/fixtures/tracker-short-names.json').readAsStringSync(),
    ) as Map<String, Object?>;
    for (final name in (cases['fits']! as List).cast<String>()) {
      expect(trackerShortNameFits(name), isTrue, reason: jsonEncode(name));
    }
    for (final name in (cases['does_not_fit']! as List).cast<String>()) {
      expect(trackerShortNameFits(name), isFalse, reason: jsonEncode(name));
    }
  });

  group('a project with no tracker', () {
    cardTest('starts one with no task file', (tester) async {
      final (helper, _, _, _) = await pumpCards(tester, tracked: false);
      expect(find.text('Start a tracker'), findsOneWidget);
      expect(_shortName, findsNothing);
      expect(_create, findsNothing);

      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      await tester.tap(_start);
      await turns(tester);
      expect(changes(helper), ['create']);
      expect(_start, findsNothing);
      expect(_create, findsOneWidget);
    });

    cardTest('takes the open tasks of the file found, which is named', (
      tester,
    ) async {
      File('$project/TODO.md').writeAsStringSync('- [ ] a\n- [x] b\n');
      final (helper, _, _, _) = await pumpCards(tester, tracked: false);
      expect(find.text('Move to a tracker'), findsOneWidget);
      expect(find.textContaining('of TODO.md move'), findsOneWidget);

      await tester.tap(_start);
      await settleIo(tester, () => changes(helper).length == 2);
      expect(changes(helper), ['create', 'import_todo']);
    });

    // Pressed before the search is over it would leave the tasks behind.
    cardTest('waits for the search of a task file', (tester) async {
      final search = Completer<TodoImport>();
      await pumpCards(tester, tracked: false, find: (_, _) => search.future);
      expect(find.text('Start a tracker'), findsOneWidget);
      expect(pressable(tester, _start), isFalse);

      search.complete((file: '$project/doc/plan.md', missing: null));
      await turns(tester);
      expect(find.textContaining('of doc/plan.md move'), findsOneWidget);
      expect(pressable(tester, _start), isTrue);
    });

    /// The task files the owner chose, by project, as a build that kept
    /// tasks in them left them in the layout.
    void chose(Map<String, String?> files) {
      window.dispose();
      window = WindowController(
        memory: ListMemory(),
        layout: WindowLayout.decode(jsonEncode({'todo_files': files})),
      );
    }

    cardTest('«no tasks here» brings none along', (tester) async {
      File('$project/TODO.md').writeAsStringSync('- [ ] a\n');
      chose({project: null});
      await pumpCards(tester, tracked: false);
      expect(find.text('Start a tracker'), findsOneWidget);
      expect(pressable(tester, _start), isTrue);
    });

    cardTest('a chosen file that is gone is said, and the one found '
        'offered', (tester) async {
      File('$project/tasks.md').writeAsStringSync('- [ ] a\n');
      chose({project: '$project/gone.md'});
      final (helper, _, _, _) = await pumpCards(tester, tracked: false);
      expect(find.textContaining('File not found: gone.md\n'), findsOneWidget);
      expect(find.textContaining('of tasks.md move'), findsOneWidget);
      await tester.tap(_start);
      await settleIo(tester, () => changes(helper).length == 2);
      expect(File('$project/tasks.md').readAsStringSync(), '- [ ] a\n');
    });

    cardTest('a refusal stays under the button till the next press', (
      tester,
    ) async {
      final (helper, _, _, _) = await pumpCards(
        tester,
        tracked: false,
        before: (helper) => helper.refuse(
          'tracker_change',
          code: 'tracker_write_failed',
          message: 'The disk is full.',
        ),
      );
      await tester.tap(_start);
      await turns(tester);
      expect(
        find.textContaining('The tracker could not be started'),
        findsOneWidget,
      );
      expect(pressable(tester, _start), isTrue);

      helper.stopRefusing('tracker_change');
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      await tester.tap(_start);
      await turns(tester);
      expect(find.textContaining('could not be started'), findsNothing);
      expect(_create, findsOneWidget);
    });

    cardTest('tasks that did not come over are said beside the tracker', (
      tester,
    ) async {
      File('$project/TODO.md').writeAsStringSync('- [ ] a\n');
      final (helper, _, _, _) = await pumpCards(
        tester,
        tracked: false,
        before: (helper) => helper.refuseIf(
          'tracker_change',
          (payload) => (payload['change']! as Map)['kind'] == 'import_todo',
          code: 'tracker_write_failed',
          message: 'The disk is full.',
        ),
      );
      Directory('$project/.saqlume/tracker').createSync(recursive: true);
      await tester.tap(_start);
      await settleIo(tester, () => changes(helper).length == 2);
      await turns(tester);
      expect(_create, findsOneWidget);
      expect(find.textContaining('not every task came over'), findsOneWidget);
    });

    // The page says it no more, the blocks of the tracker's tab do.
    cardTest('tasks that did not come over once the page was left are told '
        'the tracker', (tester) async {
      File('$project/TODO.md').writeAsStringSync('- [ ] a\n');
      final (helper, tracker, _, _) = await pumpCards(
        tester,
        tracked: false,
        before: (helper) => helper
          ..refuseIf(
            'tracker_change',
            (payload) => (payload['change']! as Map)['kind'] == 'import_todo',
            code: 'tracker_write_failed',
            message: 'The disk is full.',
          )
          ..hold('tracker_change'),
      );
      await tester.tap(_start);
      await settleIo(tester, () => changes(helper).isNotEmpty);
      await tester.pumpWidget(const SizedBox());
      helper.letGo('tracker_change');
      await settleIo(tester, () => tracker.problem(project) != null);
      expect(changes(helper), ['create', 'import_todo']);
      expect(
        trackerRefusalSaid(
          lookupAppLocalizations(const Locale('en')),
          tracker.problem(project)!,
        ),
        startsWith(
          'The tracker was made, but not every task came over: '
          'nothing could be written to the disk.',
        ),
      );
    });

    cardTest("a worktree's page goes by its project's choice of a file", (
      tester,
    ) async {
      final worktree = worktreeOf(project);
      File('$worktree/todo.md').writeAsStringSync('- [ ] its copy\n');
      File('$project/todo.md').writeAsStringSync('- [ ] beside\n');
      File('$project/plan.md').writeAsStringSync("- [ ] the project's\n");
      chose({project: '$project/plan.md'});
      await pumpCards(tester, tracked: false, page: worktree);
      expect(find.textContaining('of plan.md move'), findsOneWidget);
    });

    cardTest("a worktree's page is offered no file where its project has no "
        'tasks by choice', (tester) async {
      final worktree = worktreeOf(project);
      File('$project/todo.md').writeAsStringSync('- [ ] a\n');
      chose({project: null});
      await pumpCards(tester, tracked: false, page: worktree);
      expect(find.text('Start a tracker'), findsOneWidget);
      expect(pressable(tester, _start), isTrue);
    });

    cardTest('needs the helper', (tester) async {
      await pumpCards(tester, tracked: false, connect: false);
      expect(pressable(tester, _start), isFalse);
      expect(find.text('The task tracker needs the helper'), findsOneWidget);
    });
  });

  group('the buttons', () {
    cardTest('open the tab of a new task, epic or scenario', (tester) async {
      final (_, tracker, _, tabs) = await pumpCards(tester);
      for (final (key, isEpic, routine) in [
        ('task', false, null),
        ('epic', true, null),
        ('scenario', false, RoutineKind.manual),
      ]) {
        tracker.setTags(project, {'ui'});
        await tester.tap(find.byKey(Key('project-page-create-$key')));
        await tester.pumpAndSettle();
        final made = trackerNewTabOf(tabs.last)!;
        expect((made.project, made.epic), (project, null), reason: key);
        expect((made.isEpic, made.routine), (isEpic, routine), reason: key);
        // Rows of one tag would not show the new item, which carries none.
        expect(
          tracker.tags(project, shelf: TrackerShelf.backlog),
          routine == null ? isEmpty : {'ui'},
          reason: key,
        );
      }
      expect(tabs, hasLength(3));
    });

    cardTest('are off with the reason where the tracker cannot work', (
      tester,
    ) async {
      await pumpCards(tester, answer: list(git: 'in_project_git'));
      expect(pressable(tester, _create), isFalse);
      expect(pressable(tester, _shortName), isFalse);
      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(
        find.textContaining("is tracked by the project's git"),
        findsOneWidget,
      );
    });

    cardTest('are off without the helper', (tester) async {
      await pumpCards(tester, connect: false);
      expect(pressable(tester, _create), isFalse);
      expect(find.byType(TrackerWorkflowPanel), findsNothing);
      expect(find.text('The task tracker needs the helper'), findsOneWidget);
    });
  });

  group('the types of task (task 534)', () {
    Finder key(String key) => find.byKey(Key('project-page-$key'));
    final post = '/tmp/types/post.md';
    List<Map<String, Object?>> types({bool bug = true}) => [
      trackerTypeJson('feature', name: 'Feature', listed: true),
      trackerTypeJson('post', name: 'Post', listed: true, file: post),
      trackerTypeJson(
        'bug',
        name: 'Bug',
        origin: 'standard',
        listed: bug,
        offered: bug,
      ),
    ];

    /// The `tracker_workflow` requests about types, past the page's own
    /// reading of the files.
    List<Map<String, Object?>> asked(FakeHelper helper) => [
      for (final request in helper.requests)
        if (request.type == 'tracker_workflow' &&
            request.payload['action'] != 'status')
          request.payload,
    ];

    cardTest('each stands with its file and its bin, the first given to a '
        'new task', (tester) async {
      final (_, _, opener, _) = await pumpCards(
        tester,
        answer: list(types: types(bug: false), defaultType: 'feature'),
      );
      expect(find.text('Task types'), findsOneWidget);
      expect(
        find.descendant(
          of: key('type-feature'),
          matching: find.text('default type'),
        ),
        findsOneWidget,
      );
      expect(find.text('default type'), findsOneWidget);
      expect(key('type-drop-feature'), findsOneWidget);
      expect(key('type-file-feature'), findsNothing);
      expect(key('type-return-feature'), findsNothing);
      // Out of the choice: under the heading, with the way back alone.
      expect(key('type-drop-bug'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Bug')).dy,
        greaterThan(tester.getTopLeft(find.text('Not offered')).dy),
      );
      await tester.tap(key('type-file-post'));
      await turns(tester);
      expect(opener.asked, [Uri.file(post)]);
    });

    cardTest('a press on one opens its sign and colour', (tester) async {
      await pumpCards(tester, answer: list(types: types()));
      expect(find.text('Not offered'), findsNothing);
      await tester.tap(find.text('Post'));
      await tester.pumpAndSettle();
      expect(find.text('Sign and colour: Post'), findsOneWidget);
    });

    cardTest('one taken away is returned, and a refusal is said', (
      tester,
    ) async {
      final (helper, _, _, _) = await pumpCards(
        tester,
        answer: list(types: types(bug: false)),
      );
      helper.hold('tracker_workflow');
      await tester.tap(key('type-return-bug'));
      await tester.pump();
      expect(pressable(tester, key('type-return-bug')), isFalse);
      helper.letGo('tracker_workflow');
      await turns(tester);
      expect(asked(helper).last, {
        'project': project,
        'action': 'offer_type',
        'key': 'bug',
      });
      expect(pressable(tester, key('type-return-bug')), isTrue);

      helper.refuse(
        'tracker_workflow',
        code: 'tracker_workflow_changed',
        message: 'changed',
      );
      await tester.tap(key('type-return-bug'));
      await turns(tester);
      final said = find.descendant(
        of: find.byType(ProjectTypesCard),
        matching: find.byWidgetPredicate(
          (widget) => widget is ProjectPageLine && widget.failed,
        ),
      );
      expect(said, findsOneWidget);
    });

    cardTest('one that works is made the default by its star', (tester) async {
      final broken = trackerTypeJson(
        'debt',
        name: 'Debt',
        listed: true,
        offered: false,
        problem: 'types/debt.md, line 3: no stages',
        stages: null,
      );
      final (helper, _, _, _) = await pumpCards(
        tester,
        answer: list(
          types: [...types(bug: false), broken],
          defaultType: 'feature',
        ),
      );
      // Not on the default, one that does not work, or one out of the choice.
      for (final type in ['feature', 'debt', 'bug']) {
        expect(key('type-default-$type'), findsNothing, reason: type);
      }
      IconButton star() => tester.widget<IconButton>(key('type-default-post'));
      expect(star().tooltip, 'Make default');
      helper.hold('tracker_workflow');
      await tester.tap(key('type-default-post'));
      await tester.pump();
      expect(star().onPressed, isNull);
      helper.letGo('tracker_workflow');
      await turns(tester);
      expect(asked(helper).last, {
        'project': project,
        'action': 'default_type',
        'key': 'post',
      });
      expect(star().onPressed, isNotNull);
    });

    cardTest('the bin asks what uses the type and takes it away', (
      tester,
    ) async {
      final (helper, _, _, _) = await pumpCards(
        tester,
        answer: list(types: types()),
      );
      helper.reply('tracker_workflow', {
        'key': 'bug',
        'live': 0,
        'closed': 0,
        'erases': false,
        'next_default': null,
        'targets': <Object?>[],
      });
      await tester.tap(key('type-drop-bug'));
      await turns(tester);
      expect(asked(helper).last, {
        'project': project,
        'action': 'type_use',
        'key': 'bug',
      });
      await tester.tap(find.byKey(const ValueKey('tracker-type-drop')));
      await turns(tester);
      expect(asked(helper).last, {
        'project': project,
        'action': 'drop_type',
        'key': 'bug',
        'to': null,
        'erase': false,
      });
      expect(find.text('Delete the type “Bug”?'), findsNothing);
    });

    cardTest('the last one that works keeps its bin off, a broken one not', (
      tester,
    ) async {
      await pumpCards(
        tester,
        answer: list(
          types: [
            trackerTypeJson('feature', name: 'Feature', listed: true),
            trackerTypeJson(
              'post',
              name: 'Post',
              listed: true,
              offered: false,
              file: post,
              problem: 'types/post.md, line 3: no stages',
              stages: null,
            ),
          ],
        ),
      );
      IconButton bin(String type) =>
          tester.widget<IconButton>(key('type-drop-$type'));
      expect(bin('feature').onPressed, isNull);
      expect(bin('feature').tooltip, contains('last type stays'));
      expect(bin('post').onPressed, isNotNull);
      expect(find.text('types/post.md, line 3: no stages'), findsOneWidget);
      // Broken, it is mended in its file: no sign to choose.
      await tester.tap(find.text('Post'));
      await tester.pumpAndSettle();
      expect(find.text('Sign and colour: Post'), findsNothing);
    });

    cardTest('of a helper of before have no bin, no file and no way back', (
      tester,
    ) async {
      await pumpCards(
        tester,
        answer: list(
          types: [
            trackerTypeJson('feature', name: 'Feature'),
            trackerTypeJson('bug', name: 'Bug', offered: false),
          ],
        ),
      );
      expect(find.byTooltip('Delete the type'), findsNothing);
      expect(find.byTooltip('Make default'), findsNothing);
      expect(find.text('Return'), findsNothing);
      expect(find.text('Open type file'), findsNothing);
      expect(find.text('Bug'), findsOneWidget);
    });

    cardTest('are read only where the tracker cannot work', (tester) async {
      final (_, _, opener, _) = await pumpCards(
        tester,
        answer: list(git: 'in_project_git', types: types(bug: false)),
      );
      expect(pressable(tester, key('new-type')), isFalse);
      expect(pressable(tester, key('type-return-bug')), isFalse);
      expect(
        tester.widget<IconButton>(key('type-drop-post')).onPressed,
        isNull,
      );
      // A file opens without the helper.
      await tester.tap(key('type-file-post'));
      await turns(tester);
      expect(opener.asked, [Uri.file(post)]);
    });

    cardTest('of a project with none has the first one made, and its file '
        'opens', (tester) async {
      final (helper, _, opener, _) = await pumpCards(
        tester,
        answer: list(types: []),
      );
      helper.reply('tracker_workflow', {
        'origin': 'project',
        'files': <Object?>[],
        'path': post,
      });
      await tester.tap(key('new-type'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tracker-type-name')),
        'Пост',
      );
      await tester.pump();
      final said = find.byKey(const ValueKey('tracker-type-key'));
      expect(tester.widget<Text>(said).data, contains('post'));
      final sign = find.byKey(const ValueKey('tracker-type-sign-comment'));
      await tester.ensureVisible(sign);
      await tester.pumpAndSettle();
      await tester.tap(sign);
      final save = find.byKey(const ValueKey('tracker-type-save'));
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await turns(tester);
      expect(asked(helper).last, {
        'project': project,
        'action': 'new_type',
        'name': 'Пост',
        'sign': 'comment',
        'colour': 'grey',
      });
      expect(opener.asked, [Uri.file(post)]);
      expect(find.byKey(const ValueKey('tracker-type-name')), findsNothing);
    });
  });

  group('the short name', () {
    // «подними короткое имя выше» (the owner, 2026-12-26): it stood below
    // the button beside the project's name.
    testWidgets('stands right under the name, not under the button beside '
        'it', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: ProjectPage(
              name: 'saqlume',
              folder: '~/saqlume',
              onNewSession: () {},
              shortName: const Text('sq'),
            ),
          ),
        ),
      );
      expect(
        tester.getTopLeft(find.text('sq')),
        tester.getBottomLeft(find.text('saqlume')),
      );
    });

    /// Presses the name, or the link that sets one.
    Future<void> open(WidgetTester tester) async {
      await tester.tap(_shortName);
      await tester.pumpAndSettle();
    }

    /// The project's list as [answer] now, told by the snapshot.
    Future<void> outside(
      WidgetTester tester,
      FakeHelper helper,
      Map<String, Object?> answer,
    ) async {
      helper
        ..reply('tracker_list', answer)
        ..publish({
          ...snapshotJson(),
          'trackers': [
            {'project': project, 'revision': answer['revision']},
          ],
        });
      await turns(tester);
    }

    String typed(WidgetTester tester) =>
        tester.widget<TextField>(_name).controller!.text;

    cardTest('is set by Enter, the field gone, and taken away empty', (
      tester,
    ) async {
      final (helper, _, _, _) = await pumpCards(tester);
      expect(find.text('Set a short name'), findsOneWidget);
      expect(_name, findsNothing);
      expect(_save, findsNothing);

      await open(tester);
      expect(_shortName, findsNothing);
      expect(tester.widget<TextField>(_name).focusNode!.hasFocus, isTrue);
      expect(
        find.text("Not set, the folder's name stands in: $folder#12."),
        findsOneWidget,
      );
      await tester.enterText(_name, ' sq ');
      await tester.pump();
      expect(find.text("A task's session is called sq#12."), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await turns(tester);
      expect(_name, findsNothing);
      // Saved, the list not here yet.
      expect(
        find.descendant(of: _shortName, matching: find.text('sq')),
        findsOneWidget,
      );

      await outside(tester, helper, list(revision: 2, name: 'sq'));
      await open(tester);
      expect(typed(tester), 'sq');
      await tester.enterText(_name, '');
      await tester.pump();
      await tester.tap(_save);
      await turns(tester);
      expect(find.text('Set a short name'), findsOneWidget);
      expect(saves(helper), [
        {'project': project, 'action': 'short_name', 'name': 'sq'},
        {'project': project, 'action': 'short_name', 'name': null},
      ]);
    });

    cardTest('left as it was asks nothing: Enter, the button, a press '
        'elsewhere', (tester) async {
      final (helper, _, _, _) = await pumpCards(
        tester,
        answer: list(name: 'sq'),
      );
      for (final leave in <Future<void> Function()>[
        () => tester.testTextInput.receiveAction(TextInputAction.done),
        () => tester.tap(_save),
        () async => tester.widget<TextField>(_name).focusNode!.unfocus(),
      ]) {
        await open(tester);
        expect(_name, findsOneWidget);
        await leave();
        await turns(tester);
        expect(_name, findsNothing);
        expect(_shortName, findsOneWidget);
      }
      expect(saves(helper), isEmpty);

      // What is typed is not lost by a press elsewhere.
      await open(tester);
      await tester.enterText(_name, 'tez');
      tester.widget<TextField>(_name).focusNode!.unfocus();
      await turns(tester);
      expect(typed(tester), 'tez');
    });

    cardTest('that does not do is not saved, and Esc brings the old back', (
      tester,
    ) async {
      final (helper, _, _, _) = await pumpCards(
        tester,
        answer: list(name: 'sq'),
      );
      await open(tester);
      await tester.enterText(_name, 'sq 2');
      await tester.pump();
      expect(find.textContaining('Does not do'), findsOneWidget);
      expect(pressable(tester, _save), isFalse);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await turns(tester);
      expect(saves(helper), isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_name, findsNothing);
      await open(tester);
      expect(typed(tester), 'sq');
      expect(find.textContaining('Does not do'), findsNothing);
    });

    cardTest('refused stays typed, with the reason', (tester) async {
      await pumpCards(
        tester,
        before: (helper) => helper.refuseIf(
          'tracker_workflow',
          (payload) => payload['action'] == 'short_name',
          code: 'tracker_workflow_broken',
          message: 'The file does not apply.',
        ),
      );
      await open(tester);
      await tester.enterText(_name, 'sq');
      await tester.pump();
      await tester.tap(_save);
      await turns(tester);
      expect(typed(tester), 'sq');
      expect(pressable(tester, _save), isTrue);
      expect(tester.widget<TextField>(_name).focusNode!.hasFocus, isTrue);
      expect(
        find.textContaining('The workflow did not change'),
        findsOneWidget,
      );
    });

    cardTest('takes no press while it is being saved', (tester) async {
      final (helper, _, _, _) = await pumpCards(tester);
      helper.hold('tracker_workflow');
      await open(tester);
      await tester.enterText(_name, 'sq');
      await tester.pump();
      await tester.tap(_save);
      await tester.pump();
      expect(tester.widget<TextField>(_name).enabled, isFalse);
      expect(pressable(tester, _save), isFalse);
      helper.letGo('tracker_workflow');
      await turns(tester);
      expect(_name, findsNothing);
      expect(saves(helper), hasLength(1));
    });

    cardTest('changed outside is the one shown, but not over what is '
        'typed', (tester) async {
      final (helper, _, _, _) = await pumpCards(
        tester,
        answer: list(name: 'sq'),
      );
      await outside(tester, helper, list(revision: 2, name: 'tez'));
      expect(find.text('tez'), findsOneWidget);

      await open(tester);
      expect(typed(tester), 'tez');
      await tester.enterText(_name, 'mine');
      await outside(tester, helper, list(revision: 3, name: 'app'));
      expect(typed(tester), 'mine');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.text('app'), findsOneWidget);
    });

    cardTest('of another project is warned of, and saved all the same', (
      tester,
    ) async {
      final (helper, _, _, _) = await pumpCards(
        tester,
        before: (helper) {
          helper.reply('tracker_directory', {
            'projects': [
              for (final (path, names) in [
                (project, ['own', folder]),
                ('${root.parent.resolveSymbolicLinksSync()}/work/App', ['App']),
              ])
                {
                  'project': path,
                  'names': names,
                  'numbers': <Object?>[],
                  'routines': <Object?>[],
                },
            ],
          });
        },
      );
      helper.publish({...snapshotJson(), 'tracker_directory_mark': 1});
      await turns(tester);
      await open(tester);
      await tester.enterText(_name, 'own');
      await tester.pump();
      expect(find.textContaining('goes by'), findsNothing, reason: 'its own');

      await tester.enterText(_name, 'app');
      await tester.pump();
      final warning = find.text(
        '~/work/App goes by app too: links like app#12 from other projects '
        'will not work.',
      );
      expect(warning, findsOneWidget);
      expect(
        tester.widget<Text>(warning).style!.color,
        flaggedColour(Theme.of(tester.element(warning))),
      );
      await tester.tap(_save);
      await turns(tester);
      expect(saves(helper).last['name'], 'app');
      expect(_name, findsNothing);
      expect(warning, findsOneWidget, reason: 'the name saved is warned of');
    });

    cardTest('says the fields that name a session before it', (tester) async {
      await pumpCards(
        tester,
        answer: list(
          name: 'tez',
          fields: ['tickets', 'mr'],
          types: [
            trackerTypeJson(
              'feature',
              fields: [trackerFieldJson('tickets', 'text', name: 'Tickets')],
            ),
          ],
        ),
      );
      await open(tester);
      expect(
        find.text(
          'A task that has “Tickets” or “mr” filled in names its session by '
          'it.',
        ),
        findsOneWidget,
      );
    });

    cardTest('is not there with a helper of before', (tester) async {
      await pumpCards(tester, answer: list(fields: null));
      expect(_create, findsOneWidget);
      expect(_shortName, findsNothing);
    });
  });

  // The order of work: «⋯ блока трекера» of «Окно» in
  // `docs/records/2026-11-30-tracker-stages-design.md`, on the project's page
  // since task 533.
  group('the project workflow', () {
    String own() => '$project/.saqlume/tracker/workflow.md';
    const user = '/Users/owner/Library/Application Support/Saqlume/workflow.md';
    const standard =
        '/Users/owner/Library/Application Support/Saqlume/workflow-standard.md';

    Map<String, Object?> files({
      String origin = 'standard',
      bool copied = false,
      bool owned = false,
      Map<String, Object?>? problem,
      bool newer = false,
      String? path,
      String? base,
      String? outdated,
      bool extending = false,
    }) => {
      'origin': origin,
      'base': base,
      'outdated': outdated,
      'files': [
        {
          'origin': 'project',
          'path': own(),
          'exists': copied,
          'extends': extending,
          'version': copied ? 1 : null,
          'problem': null,
          'warnings': <Object?>[],
        },
        {
          'origin': 'user',
          'path': user,
          'exists': owned,
          'version': null,
          'problem': problem,
          'warnings': <Object?>[],
        },
        {
          'origin': 'standard',
          'path': standard,
          'exists': true,
          'version': 2,
          'problem': null,
          'warnings': <Object?>[],
        },
      ],
      'standard_is_newer': newer,
      'path': ?path,
    };

    /// The cards over a tracker whose helper answers `tracker_workflow` by
    /// [reply], and its list by [answer]; hands back the helper and the files
    /// asked to open. An answer to a request without the project describes no
    /// project file. [tab] stands for the window's tabs, none by default.
    Future<(FakeHelper, NoLinkOpener)> pumpWorkflow(
      WidgetTester tester,
      Map<String, Object?> Function(Map<String, Object?> payload) reply, {
      bool Function(String path, {int? line, String? at, String? from})? tab,
      Map<String, Object?>? answer,
    }) async {
      final (helper, _, opener, _) = await pumpCards(
        tester,
        tab: tab,
        answer: answer,
        before: (helper) => helper.replyBy('tracker_workflow', (payload) {
          final answered = reply(payload);
          if (payload.containsKey('project')) return answered;
          return {
            ...answered,
            'files': [
              for (final file in answered['files']! as List<Object?>)
                if ((file! as Map<String, Object?>)['origin'] != 'project')
                  file,
            ],
          };
        }),
      );
      return (helper, opener);
    }

    cardTest('a copy for the project is made and opened', (tester) async {
      final (helper, opener) = await pumpWorkflow(
        tester,
        (payload) => switch (payload['action']) {
          'copy_to_project' => files(
            origin: 'project',
            copied: true,
            path: own(),
          ),
          _ => files(),
        },
      );

      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(find.text('Open'), findsNothing);

      await tester.tap(find.text('Make a full copy'));
      await tester.pumpAndSettle();

      expect(asked(helper), [
        {'project': project, 'action': 'describe'},
        {'project': project, 'action': 'copy_to_project'},
      ]);
      expect(opener.asked, [Uri.file(own())]);
      expect(find.text('Workflow: this project\'s copy'), findsOneWidget);
      expect(find.text('Make a full copy'), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    });

    // Task 77: a file is looked at in a tab of the window, and edited in the
    // editor.
    cardTest('a file to look at goes into a tab, a copy made to the editor', (
      tester,
    ) async {
      const effective =
          '/Users/owner/Library/Application Support/Saqlume/'
          'workflow-effective-project.md';
      final tabs = <String>[];
      final (_, opener) = await pumpWorkflow(
        tester,
        (payload) => switch (payload['action']) {
          'copy_to_project' => files(
            origin: 'project',
            copied: true,
            path: own(),
          ),
          'show_effective' => files(path: effective),
          _ => files(),
        },
        tab: (path, {line, at, from}) {
          tabs.add(path);
          return true;
        },
      );

      await tester.tap(find.text('Make a full copy'));
      await tester.pumpAndSettle();
      expect(opener.asked, [Uri.file(own())]);
      expect(tabs, isEmpty);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tabs, [own()]);
      await tester.tap(find.text('View what applies'));
      await tester.pumpAndSettle();
      expect(tabs, [own(), effective]);
      expect(opener.asked, [Uri.file(own())]);
    });

    cardTest('the project\'s copy opens, and goes only after asking', (
      tester,
    ) async {
      final (helper, opener) = await pumpWorkflow(
        tester,
        (payload) => switch (payload['action']) {
          'forget_project' => files(),
          _ => files(origin: 'project', copied: true),
        },
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(opener.asked, [Uri.file(own())]);

      await tester.tap(find.text('Back to the shared one…'));
      await tester.pumpAndSettle();
      expect(find.text('Go back to the shared workflow?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(asked(helper).map((payload) => payload['action']), ['describe']);

      await tester.tap(find.text('Back to the shared one…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tracker-workflow-confirm')));
      await tester.pumpAndSettle();

      expect(asked(helper).map((payload) => payload['action']), [
        'describe',
        'forget_project',
      ]);
      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(find.text('Make a full copy'), findsOneWidget);
    });

    cardTest('a newer standard over the project\'s copy replaces it', (
      tester,
    ) async {
      final (helper, opener) = await pumpWorkflow(
        tester,
        (payload) => switch (payload['action']) {
          'show_standard' => files(
            origin: 'project',
            copied: true,
            newer: true,
            path: standard,
          ),
          'replace_with_standard' => files(origin: 'project', copied: true),
          _ => files(origin: 'project', copied: true, newer: true),
        },
      );

      expect(
        find.text('A new version of the standard workflow is out.'),
        findsOneWidget,
      );
      await tester.tap(find.text('View'));
      await tester.pumpAndSettle();
      expect(opener.asked, [Uri.file(standard)]);
      // «View» names the project, which the helper takes as its answer's
      // context: the card still speaks of the project's copy.
      expect(asked(helper)[1], {'project': project, 'action': 'show_standard'});
      expect(find.text('Workflow: this project\'s copy'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      expect(find.textContaining('did not change'), findsNothing);

      await tester.tap(find.text('Replace with the standard…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tracker-workflow-confirm')));
      await tester.pumpAndSettle();

      expect(asked(helper).last, {
        'project': project,
        'action': 'replace_with_standard',
        'scope': 'project',
      });
      expect(
        find.text('A new version of the standard workflow is out.'),
        findsNothing,
      );
    });

    // Fix round 1: the press failed against the helper's decoding when the
    // owner's own file governs.
    cardTest('a newer standard over the owner\'s file replaces it, the '
        'project kept in view', (tester) async {
      final (helper, _) = await pumpWorkflow(
        tester,
        (payload) => switch (payload['action']) {
          'replace_with_standard' => files(
            origin: 'user',
            owned: true,
            path: user,
          ),
          _ => files(origin: 'user', owned: true, newer: true),
        },
      );

      expect(find.text('Workflow: your own'), findsOneWidget);
      await tester.tap(find.text('Replace with the standard…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tracker-workflow-confirm')));
      await tester.pumpAndSettle();

      expect(asked(helper).last, {
        'project': project,
        'action': 'replace_with_standard',
        'scope': 'user',
      });
      expect(find.textContaining('did not change'), findsNothing);
      expect(
        find.text('A new version of the standard workflow is out.'),
        findsNothing,
      );
      expect(find.text('Make a full copy'), findsOneWidget);
    });

    cardTest('the files are read again when the workflow mark '
        'moves', (tester) async {
      var broken = false;
      final (helper, _) = await pumpWorkflow(
        tester,
        (_) => broken
            ? files(
                owned: true,
                problem: {'line': 2, 'message': 'No task cycle.'},
              )
            : files(origin: 'user', owned: true),
      );
      expect(find.text('Workflow: your own'), findsOneWidget);

      // The owner broke his file in the editor; the helper saw it. The
      // connection was made outside the fake clock.
      broken = true;
      helper.publish({...snapshotJson(), 'tracker_workflow_mark': 1});
      for (var turn = 0; turn < 3; turn++) {
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
      }

      expect(asked(helper).map((payload) => payload['action']), [
        'describe',
        'describe',
      ]);
      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(
        find.text('Your workflow.md is not used. Line 2: No task cycle.'),
        findsOneWidget,
      );
    });

    cardTest('an addition is made, or a full copy', (tester) async {
      final (helper, opener) = await pumpWorkflow(
        tester,
        (payload) => switch (payload['action']) {
          'extend_project' => files(
            origin: 'project',
            copied: true,
            extending: true,
            base: 'standard',
            path: own(),
          ),
          'show_effective' => files(
            path: '$project/.saqlume/tracker/effective.md',
          ),
          _ => files(),
        },
      );

      expect(find.text('Make an addition'), findsOneWidget);
      expect(find.text('Make a full copy'), findsOneWidget);
      expect(find.text('View what applies'), findsOneWidget);

      await tester.tap(find.text('View what applies'));
      await tester.pumpAndSettle();
      expect(opener.asked, [
        Uri.file('$project/.saqlume/tracker/effective.md'),
      ]);

      await tester.tap(find.text('Make an addition'));
      await tester.pumpAndSettle();

      expect(asked(helper), [
        {'project': project, 'action': 'describe'},
        {'project': project, 'action': 'show_effective'},
        {'project': project, 'action': 'extend_project'},
      ]);
      expect(opener.asked.last, Uri.file(own()));
      expect(
        find.text('Workflow: this project\'s addition to the standard'),
        findsOneWidget,
      );
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Make an addition'), findsNothing);
      expect(find.text('View what applies'), findsOneWidget);
    });

    // The review of task 533, round 1, finding 5: the presses that change the
    // project's file are off where its tracker takes no change, with the
    // reason above them; what only shows stays.
    for (final (what, made, off, on) in [
      (
        'no file',
        () => files(),
        ['Make an addition', 'Make a full copy'],
        ['View what applies'],
      ),
      (
        'an old copy',
        () => files(origin: 'project', copied: true, newer: true),
        ['Back to the shared one…', 'Replace with the standard…'],
        ['Open', 'View', 'View what applies'],
      ),
      (
        'the owner\'s old file, outside the project',
        () => files(origin: 'user', owned: true, newer: true),
        ['Make an addition', 'Make a full copy'],
        ['Replace with the standard…', 'View'],
      ),
    ]) {
      cardTest('a tracker that takes no change: $what', (tester) async {
        await pumpWorkflow(
          tester,
          (_) => made(),
          answer: list(git: 'in_project_git'),
        );
        for (final label in off) {
          expect(pressed(tester, label), isFalse, reason: label);
        }
        for (final label in on) {
          expect(pressed(tester, label), isTrue, reason: label);
        }
      });
    }

    cardTest('an addition over an old copy offers to replace the owner\'s '
        'file', (tester) async {
      final (helper, _) = await pumpWorkflow(
        tester,
        (payload) => switch (payload['action']) {
          'replace_with_standard' => files(
            origin: 'project',
            copied: true,
            extending: true,
            base: 'user',
          ),
          _ => files(
            origin: 'project',
            copied: true,
            extending: true,
            owned: true,
            base: 'user',
            outdated: 'user',
            newer: true,
          ),
        },
      );

      expect(
        find.text('Workflow: this project\'s addition to your own'),
        findsOneWidget,
      );
      await tester.tap(find.text('Replace with the standard…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tracker-workflow-confirm')));
      await tester.pumpAndSettle();

      expect(asked(helper).last, {
        'project': project,
        'action': 'replace_with_standard',
        'scope': 'user',
      });
    });

    cardTest('a refusal is said in the dialog by its code', (tester) async {
      final (helper, _) = await pumpWorkflow(tester, (_) => files());
      helper.refuseIf(
        'tracker_workflow',
        (payload) => payload['action'] == 'copy_to_project',
        code: 'tracker_exists',
        message: 'This project has its own workflow already.',
      );

      await tester.tap(find.text('Make a full copy'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'The workflow did not change: this project has its own workflow '
          'already.',
        ),
        findsOneWidget,
      );
    });

    // A file of the short name and the repositories alone is no order of work
    // of the project's own (task 533).
    cardTest("over the project's setup alone makes a copy, and says what "
        'stays', (tester) async {
      final (helper, _) = await pumpWorkflow(
        tester,
        (payload) => switch (payload['action']) {
          'copy_to_project' => {
            ...files(origin: 'project', copied: true, newer: true, path: own()),
            'keeps_setup': true,
          },
          _ => {...files(copied: true), 'setup': true, 'keeps_setup': true},
        },
      );
      const stays = "The project's short name and repositories stay.";

      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(find.text('Open'), findsNothing);
      expect(find.text('Back to the shared one…'), findsNothing);
      expect(find.text('Make an addition'), findsOneWidget);
      await tester.tap(find.text('Make a full copy'));
      await tester.pumpAndSettle();

      for (final press in [
        'Back to the shared one…',
        'Replace with the standard…',
      ]) {
        await tester.tap(find.text(press));
        await tester.pumpAndSettle();
        expect(find.textContaining(stays), findsOneWidget, reason: press);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
      expect(asked(helper), hasLength(2));
    });
  });
}
