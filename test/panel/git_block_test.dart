import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/changes_block.dart';
import 'package:saqlume/panel/blocks/git_block.dart';
import 'package:saqlume/panel/compact_block.dart'
    show CardActions, RowCardActions;
import 'package:saqlume/panel/lazy_tail.dart';
import 'package:saqlume/project/commit_pulls.dart';
import 'package:saqlume/project/git_watch.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/shown_project.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/host_doubles.dart';
import '../support/snapshot_fixtures.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  late Directory root;
  late String home;
  late String project;
  late String near;
  late ShownProject shownProject;

  /// What git says, by the checkout's folder name and the command.
  late Map<String, Map<String, String>> said;
  late List<String> asked;

  setUp(() {
    root = Directory.systemTemp.createTempSync('git_block_test');
    home = root.resolveSymbolicLinksSync();
    project = '$home/saqlume';
    near = '$project/.claude/worktrees/near';
    Directory('$project/.git').createSync(recursive: true);
    File('$project/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    final admin = '$project/.git/worktrees/near';
    Directory(admin).createSync(recursive: true);
    File('$admin/gitdir').writeAsStringSync('$near/.git\n');
    File('$admin/HEAD').writeAsStringSync('ref: refs/heads/worktree-near\n');
    File('$admin/commondir').writeAsStringSync('../..\n');
    Directory(near).createSync(recursive: true);
    File('$near/.git').writeAsStringSync('gitdir: $admin\n');
    shownProject = ShownProject();
    addTearDown(shownProject.dispose);
    asked = [];
    said = {
      'near': {
        'rev-list base': '3\t1\n',
        'rev-list upstream': '!fatal: no upstream configured',
        'status': [
          ' M lib/a.dart',
          'A  lib/new.dart',
          ' D lib/gone.dart',
          'R  lib/renamed.dart',
          'lib/old.dart',
          '?? docs/',
          '',
        ].join('\u0000'),
      },
      'saqlume': {'rev-list upstream': '1\t2\n', 'status': ''},
    };
  });

  tearDown(() => root.deleteSync(recursive: true));

  /// Read when `log` is asked, by the clock the block reads its age with:
  /// a time taken once as the group was declared grew by however long the
  /// cases before waited, and «5 min», rounded, read «6 min» half a minute
  /// later (the full check, 2026-12-04).
  String commits() => [
    '',
    '${'a' * 40}\u001faaaaaaa\u001f${clock.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch ~/ 1000}\u001fNastya\u001f'
        'HEAD -> worktree-near, tag: v1\u001ffeat: the block\u001f'
        'Why the\nblock.\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\n'
        '\n\n 6 files changed, 105 insertions(+), 4 deletions(-)\n',
    '${'b' * 40}\u001fbbbbbbb\u001f${clock.now().subtract(const Duration(hours: 3)).millisecondsSinceEpoch ~/ 1000}\u001ft\u001f\u001fdocs: the design\u001f\n',
  ].join('\u001e');

  /// The branch's commits by their subjects, newest first, answered a page
  /// at a time; null for [commits] to every `log`.
  List<String>? history;
  setUp(() => history = null);

  String logOf(List<String> arguments) {
    final count = int.parse(arguments[arguments.indexOf('-n') + 1]);
    final skip =
        [
          for (final argument in arguments)
            if (argument.startsWith('--skip='))
              int.parse(argument.substring(7)),
        ].firstOrNull ??
        0;
    return [
      for (final subject in history!.skip(skip).take(count))
        '\u001e${subject.padLeft(40, '0')}\u001f${subject.padLeft(7, '0')}'
            '\u001f1700000000\u001ft\u001f\u001f$subject\u001f\n',
    ].join();
  }

  GitWatch watch() => GitWatch(
    findGit: () => '/opt/homebrew/bin/git',
    runner: (_) => (arguments, {required folder}) async {
      final name = folder.substring(folder.lastIndexOf('/') + 1);
      final kind = switch (arguments) {
        ['rev-list', ..., final range] when range.startsWith('@{upstream}') =>
          'rev-list upstream',
        ['rev-list', ...] => 'rev-list base',
        [final first, ...] => first,
        [] => '',
      };
      asked.add('$name $kind');
      final answer =
          said[name]?[kind] ??
          switch (kind) {
            'log' when history != null => logOf(arguments),
            'log' => commits(),
            'status' => '',
            _ => '0\t0\n',
          };
      // `!` first: git refused, and said the rest.
      if (answer.startsWith('!')) {
        return ProcessResult(0, 128, '', answer.substring(1));
      }
      return ProcessResult(0, 0, answer, '');
    },
    watch: (_) => const Stream<String>.empty(),
  );

  /// The card the block gave the panel last, drawn under it.
  final card = ValueNotifier<WidgetBuilder?>(null);
  final cardActions = ValueNotifier<RowCardActions?>(null);
  late List<String> opened;
  late List<String> pages;

  /// What the hosts were asked, and their answer: commit `a…` came in by
  /// pull request 42, any other by none.
  late List<String> hostAsks;
  CommitPulls pullsDouble({List<Object?>? ofA}) => CommitPulls(
    asks: HostDouble((uri, _) async {
      hostAsks.add('$uri');
      return hostSaid(
        jsonEncode(
          uri.path.contains('a' * 40)
              ? ofA ??
                    [
                      {
                        'number': 42,
                        'title': 'feat: the block',
                        'html_url': 'https://github.com/vi-k/saqlume/pull/42',
                        'state': 'closed',
                        'merged_at': '2026-11-09T10:00:00Z',
                      },
                    ]
              : <Object?>[],
        ),
      );
    }).asks,
  );

  void showCard(
    String? id,
    Rect row,
    WidgetBuilder? builder,
    RowCardActions? actions,
  ) {
    card.value = builder;
    cardActions.value = actions;
  }

  Future<void> pumpBlock(
    WidgetTester tester, {
    List<AgentSession> sessions = const [],
    bool editor = true,
    bool namesProject = true,
    bool changes = false,
    ConsoleLinks? links,
    CommitPulls? pulls,
    TrackerBook? tracker,
    WindowValues values = const WindowValues(),
  }) async {
    opened = [];
    pages = [];
    hostAsks = [];
    card.value = null;
    cardActions.value = null;
    await tester.pumpWidget(
      WindowValuesScope(
        values: values,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: BlockNamesProject(
              names: namesProject,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 300,
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      if (changes)
                        ChangesBlock(
                          shown: shownProject,
                          sessions: sessions,
                          home: home,
                          watch: watch,
                          onHover: showCard,
                          onOpenInEditor: editor ? opened.add : null,
                          links: links,
                          tracker: tracker,
                        )
                      else
                        GitBlock(
                          shown: shownProject,
                          sessions: sessions,
                          home: home,
                          watch: watch,
                          onHover: showCard,
                          onOpenUrl: pages.add,
                          pulls: pulls ?? pullsDouble(),
                        ),
                      ValueListenableBuilder(
                        valueListenable: card,
                        builder: (context, builder, _) =>
                            builder?.call(context) ?? const SizedBox.shrink(),
                      ),
                      // The card's buttons, which the panel stands along its
                      // edge.
                      ValueListenableBuilder(
                        valueListenable: cardActions,
                        builder: (context, actions, _) => actions == null
                            ? const SizedBox.shrink()
                            : CardActions(children: actions.build(context)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  void blockTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      await body(tester);
    }, variant: _macOS);
  }

  /// The texts on the row of [key], label first.
  List<String> rowTexts(WidgetTester tester, String key) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(Text),
      ),
    ))
      text.data ?? text.textSpan!.toPlainText(),
  ];

  /// Scrolls the list down a few rows at a time until nothing more comes at
  /// its end: the rows drawn, or git asked, a part at a time ([LazyTail]).
  /// A step rather than a jump to the end: the list guesses its length
  /// from its children it has laid out, and a jump past the block it
  /// guessed wrong throws the block out.
  Future<void> scrollToTheEnd(WidgetTester tester) async {
    for (
      var i = 0;
      i < 60 && find.byType(LazyTail).evaluate().isNotEmpty;
      i++
    ) {
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      position.jumpTo(
        math.min(position.pixels + 400, position.maxScrollExtent),
      );
      // The frame that finds the end near, and the one that draws more.
      await tester.pump();
      await tester.pump();
      await tester.pump();
    }
  }

  /// The count by the Changes block's name.
  String? countOf(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('changes-count'))).data;

  /// The size the label of the row of [key] is drawn at.
  double sizeOf(WidgetTester tester, String key) => tester
      .renderObject<RenderParagraph>(
        find
            .descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(RichText),
            )
            .last,
      )
      .text
      .style!
      .fontSize!;

  AgentSession session(String cwd, {String job = 'aaaaaaaa', String? parent}) =>
      AgentSession(
        id: 's1',
        parentSessionId: parent,
        vendor: AgentVendor.claude,
        state: AgentSessionState.working,
        stateName: 'working',
        cwdBasename: cwd.split('/').last,
        cwd: cwd,
        jobId: job,
      );

  // One mouse a case: a second pointer of the same device trips the tracker.
  TestGesture? mouse;
  setUp(() => mouse = null);

  Future<void> hover(WidgetTester tester, String key) async {
    var pointer = mouse;
    if (pointer == null) {
      pointer = mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(pointer.removePointer);
      await pointer.addPointer(location: Offset.zero);
    }
    await pointer.moveTo(tester.getCenter(find.byKey(ValueKey(key))));
    await tester.pump();
  }

  blockTest('a commit in many pull requests: the merged first, three lines '
      'and a count', (tester) async {
    Map<String, Object?> pull(
      int number,
      String state, {
      bool merged = false,
    }) => {
      'number': number,
      'title': 'pull $number',
      'html_url': 'https://github.com/vi-k/saqlume/pull/$number',
      'state': state,
      'merged_at': merged ? '2026-11-09T10:00:00Z' : null,
    };
    File('$project/.git/config').writeAsStringSync(
      '[remote "origin"]\n\turl = git@github.com:vi-k/saqlume.git\n',
    );
    shownProject.show(project, folder: near);
    await pumpBlock(
      tester,
      pulls: pullsDouble(
        ofA: [
          pull(1, 'closed'),
          pull(2, 'open'),
          pull(3, 'closed', merged: true),
          pull(4, 'open'),
        ],
      ),
    );
    await hover(tester, 'git-commit-${'a' * 40}');
    await tester.pump(pullAskDelay);
    await tester.pump();
    final lines = [
      for (final number in [3, 2, 4, 1])
        find.textContaining('#$number pull $number', findRichText: true),
    ];
    expect(lines[0], findsOneWidget);
    expect(lines[1], findsOneWidget);
    expect(lines[2], findsOneWidget);
    expect(lines[3], findsNothing);
    expect(
      tester.getTopLeft(lines[1]).dy,
      greaterThan(tester.getTopLeft(lines[0]).dy),
    );
    expect(
      tester.getTopLeft(lines[2]).dy,
      greaterThan(tester.getTopLeft(lines[1]).dy),
    );
    expect(find.text('and 1 more'), findsOneWidget);
    await tester.tap(lines[1]);
    expect(pages.last, 'https://github.com/vi-k/saqlume/pull/2');
  });

  blockTest('no session open says so', (tester) async {
    await pumpBlock(tester);
    expect(find.text('Git'), findsOneWidget);
    expect(find.text('No session is open'), findsOneWidget);
  });

  blockTest('a folder outside git says so', (tester) async {
    final plain = '$home/plain';
    Directory(plain).createSync();
    shownProject.show(plain, folder: plain);
    await pumpBlock(tester);
    expect(find.text('plain is not in git'), findsOneWidget);
    expect(asked, isEmpty);
  });

  blockTest("follows the worktree the console's session moved to, as the "
      'helper says it, over the folder the console read', (tester) async {
    shownProject.show(project, folder: project, job: 'aaaaaaaa');
    await pumpBlock(
      tester,
      sessions: [
        // Another console's session and a subagent of this one stand in the
        // main checkout first; neither is where this console works.
        session('~/saqlume', job: 'bbbbbbbb'),
        session('~/saqlume', parent: 's0'),
        session('~/saqlume/.claude/worktrees/near/lib'),
      ],
    );
    expect(find.text('Git · near'), findsOneWidget);
    expect(rowTexts(tester, 'git-branch'), ['worktree-near']);
    expect(rowTexts(tester, 'git-against'), ['against main', '+1', '−3']);
    expect(find.byKey(const ValueKey('changes-path-lib/a.dart')), findsNothing);
    expect(rowTexts(tester, 'git-commits'), ['Commits']);
    // The subject alone, a step smaller than its heading and level with it:
    // the hash and the age are the card's.
    expect(rowTexts(tester, 'git-commit-${'a' * 40}'), ['feat: the block']);
    expect(
      sizeOf(tester, 'git-commit-${'a' * 40}'),
      lessThan(sizeOf(tester, 'git-commits')),
    );
    expect(
      tester.getTopLeft(find.text('feat: the block')).dx,
      tester.getTopLeft(find.text('Commits')).dx,
    );
    expect(find.byKey(const ValueKey('git-stash')), findsNothing);
    expect(find.byKey(const ValueKey('git-operation')), findsNothing);
  });

  /// The owner's word of 2026-11-06: «название проекта в них указывать
  /// только, если блоки находятся в панели Системы, а не в панели Проекта».
  /// A worktree's name is not the project's: it says which of them.
  blockTest("by the project's console the heading leaves the project's name "
      "to it and keeps a worktree's", (tester) async {
    shownProject.show(project, folder: project, job: 'aaaaaaaa');
    await pumpBlock(tester, namesProject: false);
    expect(find.text('Git'), findsOneWidget);
    expect(find.text('Git · saqlume'), findsNothing);

    shownProject.show(project, folder: near, job: 'aaaaaaaa');
    await pumpBlock(tester, namesProject: false);
    expect(find.text('Git · near'), findsOneWidget);
  });

  blockTest('without the helper knowing the session, the folder the console '
      'read', (tester) async {
    shownProject.show(project, folder: near, job: 'aaaaaaaa');
    await pumpBlock(tester);
    expect(find.text('Git · near'), findsOneWidget);
  });

  blockTest('the main checkout says its upstream and nothing against '
      'itself', (tester) async {
    shownProject.show(project, folder: project, job: 'aaaaaaaa');
    await pumpBlock(tester);
    expect(find.text('Git · saqlume'), findsOneWidget);
    expect(rowTexts(tester, 'git-branch'), ['main', '↑2', '↓1']);
    expect(find.byKey(const ValueKey('git-against')), findsNothing);
    expect(asked.where((each) => each.contains('rev-list base')), isEmpty);

    await pumpBlock(tester, changes: true);
    expect(find.text('Changes'), findsOneWidget);
    expect(find.text('No changes'), findsOneWidget);
  });

  /// The owner's word of 2026-11-09: «в панели Git вынеси изменения
  /// отдельным блоком».
  blockTest('the changes stand in a block of their own, its count by its '
      'name', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester, changes: true);
    expect(find.text('Changes'), findsOneWidget);
    expect(countOf(tester), '5');
    expect(
      find.byKey(const ValueKey('changes-path-lib/a.dart')),
      findsOneWidget,
    );
    expect(rowTexts(tester, 'changes-path-lib/renamed.dart'), [
      'R',
      'lib/renamed.dart',
    ]);
    expect(rowTexts(tester, 'changes-path-docs/'), ['?', 'docs/']);
    // The Git block's own rows are not here.
    expect(find.byKey(const ValueKey('git-branch')), findsNothing);
  });

  // Task 452: the tasks the console's session holds, first, whatever its
  // folder has uncommitted; an epic it leads has no changes of its own.
  blockTest("the changes of the task the console's session holds head the "
      'block', (tester) async {
    Map<String, Object?> item(int number, {bool epic = false}) => {
      'number': number,
      'folder': '$number-task',
      'is_epic': epic,
      'epic': null,
      'title': 'Task $number',
      'status': epic ? null : 'working',
      'order': 1024,
      'created': '2026-12-01T10:00:00+05:00',
      'closed': null,
      'entries': 0,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
    };
    final helper = FakeHelper()
      ..reply('tracker_list', {
        'project': project,
        'exists': true,
        'revision': 1,
        'items': [item(22), item(23, epic: true)],
        'aliases': <String, Object?>{},
        'notes': null,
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
    await tester.runAsync(() async {
      await controller.start();
      await tracker.watch(project);
      await pumpEventQueue();
    });
    final asked = <(String, int, ChangesNear?)>[];
    var held = [
      for (final number in [23, 22])
        trackerTabPath(project, TrackerNumber(number)),
    ];
    final links =
        ConsoleLinks(
            opener: _NoOpener(),
            home: home,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..openFiles = () {
            return (
              files: const [],
              shown: null,
              fleeting: const {},
              held: held,
            );
          }
          ..taskChanges = (project, number, {at, comment}) =>
              asked.add((project, number, at));
    final row = find.byKey(const ValueKey('changes-task-22'));

    // Its folder has nothing uncommitted: said under the row.
    shownProject.show(project, folder: project);
    await pumpBlock(tester, changes: true, links: links, tracker: tracker);
    expect(rowTexts(tester, 'changes-task-22'), ['Changes of #22']);
    expect(find.byKey(const ValueKey('changes-task-23')), findsNothing);
    expect(find.text('No changes'), findsOneWidget);
    expect(
      tester.getTopLeft(row).dy,
      lessThan(tester.getTopLeft(find.text('No changes')).dy),
    );
    await tester.tap(row);
    expect(asked, [(project, 22, null)]);

    // Above the files, and none of their count.
    shownProject.show(project, folder: near);
    await pumpBlock(tester, changes: true, links: links, tracker: tracker);
    expect(countOf(tester), '5');
    expect(
      tester.getTopLeft(row).dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('changes-path-lib/a.dart')))
            .dy,
      ),
    );

    // Let go by the session.
    held = const [];
    links.tellOpenFiles();
    await tester.pump();
    expect(row, findsNothing);
  });

  blockTest("the session of the centre has a row to all it changed, under "
      "its task's", (tester) async {
    final opened = <String>[];
    String? session = 'claude-s1';
    final links =
        ConsoleLinks(
            opener: _NoOpener(),
            home: home,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..centreSession = (() => session)
          ..sessionChanges = (key, {from, packet}) => opened.add(key);
    final row = find.byKey(const ValueKey('changes-session'));
    shownProject.show(project, folder: near);
    await pumpBlock(tester, changes: true, links: links);
    expect(rowTexts(tester, 'changes-session'), ['Session changes']);
    expect(countOf(tester), '5', reason: 'none of the files');
    await tester.tap(row);
    expect(opened, ['claude-s1']);
    session = null;
    links.tellOpenFiles();
    await tester.pump();
    expect(row, findsNothing);
  });

  blockTest('the comments never sent whose changes are gone have a row, with '
      'nothing uncommitted too', (tester) async {
    final helper = FakeHelper()
      ..refuse(
        'session_comments',
        code: 'session_changes_gone',
        message: 'Gone.',
      );
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    final tracker = TrackerBook(
      controller,
      drafts: TrackerDrafts('$home/drafts'),
    );
    addTearDown(tracker.dispose);
    final drafts = tracker.sessionLineDrafts(project, 'claude-s1', 'k3f9');
    for (final text in ['Why?', 'And this?']) {
      final id = drafts
          .begin(
            place: LinePlace(
              file: 'a.dart',
              now: (blob: 'a2', from: 2, to: 2),
              code: const ['+two'],
              at: DateTime(2026, 12, 20),
            ),
          )
          .id;
      drafts
        ..type(id, text)
        ..accept(id);
    }
    drafts.save();
    await tester.runAsync(() async {
      await controller.start();
      await pumpEventQueue();
    });
    final row = find.byKey(const ValueKey('changes-lost-comments'));
    shownProject.show(project, folder: project);
    await pumpBlock(tester, changes: true, tracker: tracker);
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
    expect(rowTexts(tester, 'changes-lost-comments'), ['Comments not sent: 2']);
    expect(find.text('No changes'), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lost-comments-delete')));
    await tester.pumpAndSettle();
    await tester.runAsync(pumpEventQueue);
    await tester.pump();
    expect(row, findsNothing);
  });

  blockTest('a press on a path opens it in the editor; a deleted one '
      'opens nothing', (tester) async {
    shownProject.show(project, folder: near, job: 'aaaaaaaa');
    await pumpBlock(tester, changes: true);
    await tester.tap(find.byKey(const ValueKey('changes-path-lib/a.dart')));
    await tester.tap(find.byKey(const ValueKey('changes-path-docs/')));
    await tester.tap(find.byKey(const ValueKey('changes-path-lib/gone.dart')));
    expect(opened, ['$near/lib/a.dart', '$near/docs']);
  });

  // The owner on 2026-12-14: «Вкладка в виде «Изменения», редактор в меню».
  blockTest("a press on a file a tab shows opens its tab in the look of "
      'changes, fleeting; anything else, the editor', (tester) async {
    final previews = <(String, bool, bool)>[];
    final links =
        ConsoleLinks(
            opener: _NoOpener(),
            home: home,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..preview = (path, {required keep, changes = false}) {
            previews.add((path, keep, changes));
            return true;
          };
    shownProject.show(project, folder: near, job: 'aaaaaaaa');
    await pumpBlock(tester, changes: true, links: links);
    await tester.tap(find.byKey(const ValueKey('changes-path-lib/a.dart')));
    await tester.tap(find.byKey(const ValueKey('changes-path-docs/')));
    await tester.tap(find.byKey(const ValueKey('changes-path-lib/gone.dart')));
    await tester.pump();
    expect(previews, [('$near/lib/a.dart', false, true)]);
    expect(opened, ['$near/docs']);
  });

  blockTest("the right button offers the file's menu; a path gone, none", (
    tester,
  ) async {
    final links = ConsoleLinks(
      opener: _NoOpener(),
      home: home,
      hostNames: const {},
      note: (_) {},
      beep: () {},
    )..tab = (path, {line, at, from}) => true;
    File('$near/lib/a.dart').createSync(recursive: true);
    shownProject.show(project, folder: near, job: 'aaaaaaaa');
    await pumpBlock(tester, changes: true, links: links);
    await tester.tap(
      find.byKey(const ValueKey('changes-path-lib/gone.dart')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open in Code Editor'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('changes-path-lib/a.dart')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open in Tab'), findsOneWidget);
    expect(find.text('Open in Code Editor'), findsOneWidget);
    expect(find.text('Show in Finder'), findsOneWidget);
  });

  blockTest('no editor, and a path is no press', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester, changes: true, editor: false);
    await tester.tap(find.byKey(const ValueKey('changes-path-lib/a.dart')));
    expect(opened, isEmpty);
  });

  /// The owner's word of 2026-11-09: «выводи их без ограничений, но с
  /// ленивой подгрузкой».
  blockTest('every path, conflicts first, drawn a page at a time as the '
      'list nears its end', (tester) async {
    said['near']!['status'] = [
      for (var i = 0; i < 119; i++) ' M f$i.dart',
      'UU clash.dart',
      '',
    ].join('\u0000');
    shownProject.show(project, folder: near);
    await pumpBlock(tester, changes: true);
    List<String> paths() => [
      for (final widget in tester.widgetList(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'changes-path-',
              ),
          skipOffstage: false,
        ),
      ))
        (widget.key! as ValueKey<String>).value,
    ];
    expect(countOf(tester), '120');
    expect(paths().first, 'changes-path-clash.dart');
    expect(paths(), hasLength(50));
    expect(find.byType(LazyTail), findsOneWidget);

    await scrollToTheEnd(tester);
    expect(paths(), hasLength(120));
    expect(paths().last, 'changes-path-f118.dart');
    expect(find.byType(LazyTail), findsNothing);
  });

  blockTest('panel.changed_files: as many files at once as the setting says', (
    tester,
  ) async {
    said['near']!['status'] = [
      for (var i = 0; i < 119; i++) ' M f$i.dart',
      '',
    ].join('\u0000');
    shownProject.show(project, folder: near);
    Finder paths() => find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('changes-path-'),
      skipOffstage: false,
    );
    await pumpBlock(
      tester,
      changes: true,
      values: WindowValues.fromJson({'panel.changed_files': 80})!,
    );
    expect(paths(), findsNWidgets(80));
    // Changed while the block stands.
    await pumpBlock(
      tester,
      changes: true,
      values: WindowValues.fromJson({'panel.changed_files': 100})!,
    );
    expect(paths(), findsNWidgets(100));
  });

  blockTest('panel.commit_lines: the card of a commit cuts its message there', (
    tester,
  ) async {
    shownProject.show(project);
    await pumpBlock(
      tester,
      values: WindowValues.fromJson({'panel.commit_lines': 3})!,
    );
    await hover(tester, 'git-commit-${'a' * 40}');
    final message = find.text(
      'feat: the block\n\nWhy the block.',
      findRichText: true,
    );
    final drawn = tester.widget(message);
    expect(switch (drawn) {
      Text(:final maxLines) => maxLines,
      RichText(:final maxLines) => maxLines,
      _ => null,
    }, 3);
  });

  blockTest('a rebase stopped says its step and its conflicts; the stash '
      'says its count', (tester) async {
    final admin = '$project/.git/worktrees/near';
    Directory('$admin/rebase-merge').createSync();
    File('$admin/rebase-merge/msgnum').writeAsStringSync('2\n');
    File('$admin/rebase-merge/end').writeAsStringSync('4\n');
    Directory('$project/.git/logs/refs').createSync(recursive: true);
    File('$project/.git/logs/refs/stash').writeAsStringSync('a\nb\nc\n');
    said['near']!['status'] = 'UU lib/a.dart\u0000';
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    expect(rowTexts(tester, 'git-operation'), ['rebase 2/4', 'conflicts: 1']);
    expect(find.byKey(const ValueKey('git-conflicts')), findsNothing);
    expect(rowTexts(tester, 'git-stash'), ['Project stash: 3']);
    // Over the commits, which have no end.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('git-stash'))).dy,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey('git-commits'))).dy),
    );

    await hover(tester, 'git-operation');
    expect(find.text('In the middle of rebase'), findsOneWidget);
    expect(find.text('At commit 2 of 4'), findsOneWidget);

    await pumpBlock(tester, changes: true);
    expect(rowTexts(tester, 'changes-path-lib/a.dart'), ['U', 'lib/a.dart']);
  });

  blockTest('cards say what git did to a path, and a commit whole', (
    tester,
  ) async {
    File('$project/.git/config').writeAsStringSync(
      '[remote "origin"]\n\turl = git@github.com:vi-k/saqlume.git\n',
    );
    shownProject.show(project, folder: near);
    await pumpBlock(tester, changes: true);
    await hover(tester, 'changes-path-lib/renamed.dart');
    expect(find.text('In the index: renamed'), findsOneWidget);
    expect(find.text('Was lib/old.dart'), findsOneWidget);

    await hover(tester, 'changes-path-lib/gone.dart');
    expect(find.text('Not in the index: deleted'), findsOneWidget);
    expect(find.text('Not in the folder: nothing to open'), findsOneWidget);

    await pumpBlock(tester);

    // As the code editor's card of a commit has it: who and when, the
    // co-authors, the whole message without their lines, what it changed,
    // the refs on it, its hash and its page.
    await hover(tester, 'git-commit-${'a' * 40}');
    // The name with the short hash across from it at the right edge;
    // under it, with nothing between, the day and the time, and at the
    // right how long ago without «ago»: «сделай хэш напротив имени,
    // прижатым вправо. время - строкой ниже, без пробела».
    final author = find.text('Nastya');
    final hash = find.text('aaaaaaa');
    final age = find.text('5 min');
    expect(author, findsOneWidget);
    expect(age, findsOneWidget);
    expect(tester.getCenter(hash).dy, tester.getCenter(author).dy);
    expect(
      tester.getTopLeft(hash).dx,
      greaterThan(tester.getTopRight(author).dx),
    );
    final date = find.textContaining(RegExp(r'\d\d:\d\d$'));
    expect(date, findsOneWidget);
    // The co-author right under the author, the time under them both:
    // «пусть соавтор будет рядом с автором, а время ниже».
    final coAuthor = find.text(
      'Claude Opus 5.5 (co-author)',
      findRichText: true,
    );
    expect(tester.getTopLeft(coAuthor).dy, tester.getBottomLeft(author).dy);
    expect(tester.getTopLeft(coAuthor).dx, tester.getTopLeft(author).dx);
    expect(tester.getTopLeft(date).dy, tester.getBottomLeft(coAuthor).dy);
    // The date at the left edge, under the signs: «прижми дату влево».
    expect(tester.getTopLeft(date).dx, lessThan(tester.getTopLeft(author).dx));
    expect(tester.getCenter(age).dy, tester.getCenter(date).dy);
    expect(tester.getTopRight(age).dx, tester.getTopRight(hash).dx);
    expect(find.textContaining('ago'), findsNothing);
    expect(tester.widget<Text>(date).data, isNot(contains('(')));
    expect(
      find.text('Claude Opus 5.5 (co-author)', findRichText: true),
      findsOneWidget,
    );
    // The subject and the paragraph under it stand apart by a third of a
    // line, not a blank one.
    final message = find.text(
      'feat: the block\n\nWhy the block.',
      findRichText: true,
    );
    expect(message, findsOneWidget);
    final line = tester.getSize(find.text('aaaaaaa')).height;
    expect(tester.getSize(message).height, lessThan(2.5 * line));
    expect(tester.getSize(message).height, greaterThan(2.15 * line));
    // What it changed, a line each with nothing between them: «строки
    // изменений пусть будут каждая отдельной строкой без пробела между
    // ними».
    final files = find.text('6\u00a0files\u00a0changed');
    final added = find.text('105\u00a0insertions(+)');
    final taken = find.text('4\u00a0deletions(-)');
    expect(files, findsOneWidget);
    expect(added, findsOneWidget);
    expect(taken, findsOneWidget);
    expect(tester.getTopLeft(added).dy, tester.getBottomLeft(files).dy);
    expect(tester.getTopLeft(taken).dy, tester.getBottomLeft(added).dy);
    expect(find.text('worktree-near'), findsWidgets);
    expect(find.text('v1'), findsOneWidget);
    // The panel's signs for the author and the co-author, the branch, the
    // tag, the commit and its page: «нарисуй значки автора, ветки и коммита».
    Finder sign(AgentSign sign) => find.byWidgetPredicate(
      (widget) => widget is AgentMark && widget.sign == sign,
    );
    expect(sign(AgentSign.person), findsNWidgets(2));
    expect(sign(AgentSign.branch), findsOneWidget);
    expect(sign(AgentSign.tag), findsOneWidget);
    expect(sign(AgentSign.commit), findsOneWidget);
    expect(sign(AgentSign.globe), findsOneWidget);
    // The short hash in the first line, the whole one nowhere.
    expect(find.text('aaaaaaa'), findsOneWidget);
    expect(find.text('a' * 40), findsNothing);
    // Copying and the page are the card's buttons, along its edge, not
    // words in it: «сделать кнопками карточки (сбоку)».
    expect(find.text('Open on GitHub'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(CardActions),
        matching: find.byKey(Key('page:${'a' * 40}')),
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Open on GitHub'), findsOneWidget);
    await tester.tap(find.byKey(Key('page:${'a' * 40}')));
    expect(pages, ['https://github.com/vi-k/saqlume/commit/${'a' * 40}']);
    // The pull requests the commit is in, asked of the host once the card
    // has been open a moment, and kept: «отдельный запрос при открытии
    // карточки. с задержкой только наверное? и кэшированием?». A line each,
    // the whole of it in a tooltip, a press opening it, no buttons: «при
    // наведении - полный текст в тултипе. и открывать ко клику на нём. т.е.
    // без кнопок».
    final pullLine = find.text(
      '#42 feat: the block merged',
      findRichText: true,
    );
    expect(hostAsks, isEmpty);
    expect(pullLine, findsNothing);
    await tester.pump(pullAskDelay);
    await tester.pump();
    expect(hostAsks, [
      'https://api.github.com/repos/vi-k/saqlume/commits/${'a' * 40}/pulls',
    ]);
    expect(pullLine, findsOneWidget);
    // Under the date, before the message.
    expect(
      tester.getTopLeft(pullLine).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(date).dy),
    );
    expect(sign(AgentSign.pullRequest), findsOneWidget);
    expect(find.byTooltip('#42 feat: the block (merged)'), findsOneWidget);
    // Two lines, not one: «давай текст в две строки».
    expect(
      tester
          .widget<RichText>(
            find.descendant(
              of: find.byTooltip('#42 feat: the block (merged)'),
              matching: find.byType(RichText),
            ),
          )
          .maxLines,
      2,
    );
    expect(find.byKey(Key('pulls:${'a' * 40}')), findsNothing);
    await tester.tap(pullLine);
    expect(pages.last, 'https://github.com/vi-k/saqlume/pull/42');
    // Another commit asks for its own, and says it is in none: «если нет
    // PR/MR - писать об этом». Back on this one, the answer kept shows at
    // once and nothing is asked again.
    await hover(tester, 'git-commit-${'b' * 40}');
    expect(pullLine, findsNothing);
    expect(find.text('No pull requests'), findsNothing);
    await tester.pump(pullAskDelay);
    await tester.pump();
    expect(hostAsks, hasLength(2));
    expect(find.text('No pull requests'), findsOneWidget);
    await hover(tester, 'git-commit-${'a' * 40}');
    expect(pullLine, findsOneWidget);
    await tester.pump(pullAskDelay);
    expect(hostAsks, hasLength(2));
    // The short hash to read, the whole one to copy.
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
    final copy = find.byKey(Key('copy:${'a' * 40}'));
    expect(
      find.descendant(of: find.byType(CardActions), matching: copy),
      findsOneWidget,
    );
    expect(find.byTooltip('Copy the full hash'), findsOneWidget);
    await tester.tap(copy);
    await tester.pump();
    expect(copied, ['a' * 40]);
    expect(
      find.descendant(of: copy, matching: sign(AgentSign.tick)),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 1600));
    expect(
      find.descendant(of: copy, matching: sign(AgentSign.copy)),
      findsOneWidget,
    );

    // A commit with no message under its subject, no count and no refs:
    // its subject alone, and no line of either.
    await hover(tester, 'git-commit-${'b' * 40}');
    expect(find.text('bbbbbbb'), findsOneWidget);
    expect(find.text('docs: the design'), findsWidgets);
    expect(find.textContaining('changed', findRichText: true), findsNothing);
    expect(find.text('v1'), findsNothing);
    expect(find.textContaining('co-author', findRichText: true), findsNothing);

    await hover(tester, 'git-branch');
    expect(find.text('Branch worktree-near'), findsOneWidget);
    expect(find.text('Commits of its own, not in main: 1'), findsOneWidget);
    expect(find.text('No upstream'), findsOneWidget);
  });

  test("a commit's count reads in Russian as git says it in English", () {
    final words = lookupAppLocalizations(const Locale('ru'));
    expect(words.gitCardFilesChanged(1), '1 файл изменён');
    expect(words.gitCardFilesChanged(6), '6 файлов изменено');
    expect(words.gitCardInsertions(105), '105 строк добавлено');
    expect(words.gitCardInsertions(2), '2 строки добавлено');
    expect(words.gitCardDeletions(4), '4 строки удалено');
    expect(words.gitCardDeletions(21), '21 строка удалена');
  });

  blockTest('without git, the files still speak', (tester) async {
    shownProject.show(project, folder: near);
    await tester.pumpWidget(const SizedBox());
    final noGit = GitWatch(
      findGit: () => null,
      watch: (_) => const Stream<String>.empty(),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: SizedBox(
            width: 300,
            child: GitBlock(
              shown: shownProject,
              sessions: const [],
              home: home,
              watch: () => noGit,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(rowTexts(tester, 'git-branch'), ['worktree-near']);
    expect(find.byKey(const ValueKey('git-no-git')), findsOneWidget);
    expect(find.byKey(const ValueKey('git-changes')), findsNothing);
  });

  /// The owner's word of 2026-11-09: «коммиты позже станут графом, но уже
  /// сейчас выводи их тоже без ограничений, но также с ленивой подгрузкой».
  blockTest('every commit of the branch, a page asked as the list nears its '
      'end', (tester) async {
    history = [for (var i = 120; i > 0; i--) 'c$i'];
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    int shown() => find
        .byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith('git-commit-'),
          skipOffstage: false,
        )
        .evaluate()
        .length;
    expect(shown(), 50);
    expect(asked.where((each) => each.endsWith(' log')), hasLength(1));

    await scrollToTheEnd(tester);
    expect(shown(), 120);
    expect(asked.where((each) => each.endsWith(' log')), hasLength(3));
    expect(find.byType(LazyTail), findsNothing);
  });
}

final class _NoOpener implements LinkOpener {
  @override
  Future<bool> open(Uri uri) async => true;

  @override
  Future<bool> select(String path) async => true;
}
