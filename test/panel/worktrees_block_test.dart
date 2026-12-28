import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/blocks/worktrees_block.dart';
import 'package:saqlume/panel/compact_block.dart'
    show RowCardActions, Subscript, flaggedColour;
import 'package:saqlume/project/worktree_watch.dart';
import 'package:saqlume/window/shown_project.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  late Directory root;
  late String home;
  late String project;
  late ShownProject shownProject;

  /// What git says, by the checkout's folder name and the command.
  late Map<String, Map<String, String>> said;
  late List<String> asked;

  /// The whole of each `git worktree` asked, as the block asked it.
  late List<List<String>> forgot;

  /// A worktree [id] of the project at [path] on [branch], as `git worktree
  /// add` leaves one; [folder] false leaves its folder out. Git last moved
  /// in it [moved] ago: a day, past [worktreeFresh], unless a case says.
  void entry(
    String id,
    String path, {
    String? branch,
    String? locked,
    bool folder = true,
    Duration moved = const Duration(days: 1),
  }) {
    final admin = '$project/.git/worktrees/$id';
    Directory(admin).createSync(recursive: true);
    File('$admin/gitdir').writeAsStringSync('$path/.git\n');
    File('$admin/HEAD')
      ..writeAsStringSync('ref: refs/heads/${branch ?? id}\n')
      ..setLastModifiedSync(DateTime.now().subtract(moved));
    if (locked != null) File('$admin/locked').writeAsStringSync(locked);
    if (!folder) return;
    Directory(path).createSync(recursive: true);
    File('$path/.git').writeAsStringSync('gitdir: $admin\n');
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('worktrees_block_test');
    home = root.resolveSymbolicLinksSync();
    project = '$home/saqlume';
    Directory('$project/.git').createSync(recursive: true);
    File('$project/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    shownProject = ShownProject();
    addTearDown(shownProject.dispose);
    asked = [];
    forgot = [];
    said = {
      'saqlume': {
        'rev-list': '0\t2\n',
        'status': ' M a\u0000 M b\u0000?? c\u0000',
      },
    };
  });

  tearDown(() => root.deleteSync(recursive: true));

  WorktreeWatch watch() => WorktreeWatch(
    findGit: () => '/opt/homebrew/bin/git',
    runner: (_) => (arguments, {required folder}) async {
      final name = folder.substring(folder.lastIndexOf('/') + 1);
      asked.add('$name ${arguments.first}');
      if (arguments.first == 'worktree') forgot.add(arguments);
      final answer =
          said[name]?[arguments.first] ??
          switch (arguments.first) {
            'rev-list' => '0\t0\n',
            'status' => '',
            _ => 'abc1234\u00001700000000\u0000feat: a thing\n',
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

  /// The buttons the block gave the card last, drawn under it.
  final buttons = ValueNotifier<RowCardActions?>(null);

  /// What the buttons asked of the panel: `terminal <path>`, `reveal
  /// <path>`, `close`.
  late List<String> pressed;

  Future<void> pumpBlock(
    WidgetTester tester, {
    List<AgentSession> sessions = const [],
    double width = 300,
    bool editor = true,
    String? editorName,
    bool namesProject = true,
    Listenable? repository,
    WindowValues values = const WindowValues(),
  }) async {
    pressed = [];
    card.value = null;
    buttons.value = null;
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
                  width: width,
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      WorktreesBlock(
                        shown: shownProject,
                        sessions: sessions,
                        home: home,
                        watch: watch,
                        repository: repository,
                        onHover: (id, row, builder, actions) {
                          card.value = builder;
                          buttons.value = actions;
                        },
                        onNewTerminalIn: (folder) =>
                            pressed.add('terminal $folder'),
                        onRevealFolder: (folder) =>
                            pressed.add('reveal $folder'),
                        onOpenInEditor: editor
                            ? (folder) => pressed.add('editor $folder')
                            : null,
                        editorName: editorName,
                        onCloseCard: () => pressed.add('close'),
                        sessionLink: (
                          markOf: (context, id) => id == 'gone'
                              ? null
                              : VendorMark(
                                  id.startsWith('codex')
                                      ? AgentVendor.codex
                                      : AgentVendor.claude,
                                  color: Colors.orange,
                                ),
                          open: (id) => pressed.add('open $id'),
                        ),
                      ),
                      ValueListenableBuilder(
                        valueListenable: card,
                        builder: (context, builder, _) =>
                            builder?.call(context) ?? const SizedBox.shrink(),
                      ),
                      ValueListenableBuilder(
                        valueListenable: buttons,
                        builder: (context, actions, _) =>
                            Row(children: actions?.build(context) ?? const []),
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

  /// The texts on the row of the checkout at [path], name first.
  /// The line the quiet worktrees stand under, named «Merged».
  final quietLine = find.byKey(const ValueKey('group-line-Merged'));

  List<String> rowTexts(WidgetTester tester, String path) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey('worktree-$path')),
        matching: find.byType(Text),
      ),
    ))
      text.data ?? text.textSpan!.toPlainText(),
  ];

  blockTest('no session open says so', (tester) async {
    await pumpBlock(tester);
    expect(find.text('Worktree'), findsOneWidget);
    expect(find.text('No session is open'), findsOneWidget);
  });

  // Nothing outside git tells of one (task 593).
  blockTest('a repository made there is told, and its checkout stands', (
    tester,
  ) async {
    final plain = '$home/plain';
    Directory(plain).createSync();
    shownProject.show(plain);
    final repository = ValueNotifier(0);
    addTearDown(repository.dispose);
    await pumpBlock(tester, repository: repository);
    expect(find.text('plain is not in git'), findsOneWidget);
    Directory('$plain/.git').createSync();
    File('$plain/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    await pumpBlock(tester, repository: repository);
    expect(find.text('plain is not in git'), findsOneWidget);
    repository.value++;
    await tester.pump();
    expect(find.text('plain is not in git'), findsNothing);
    expect(find.byKey(ValueKey('worktree-$plain')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    repository.value++;
    expect(tester.takeException(), isNull);
  });

  blockTest('a project outside git says so', (tester) async {
    final plain = '$home/plain';
    Directory(plain).createSync();
    shownProject.show(plain);
    await pumpBlock(tester);
    expect(find.text('plain is not in git'), findsOneWidget);
    expect(asked, isEmpty);
  });

  blockTest('rows say commits, changes, branches, agents, locks and the '
      'folders gone; the quiet ones stand under a line named «Merged»', (
    tester,
  ) async {
    final claude = '$project/.claude/worktrees';
    entry('answer-keys', '$claude/answer-keys', branch: 'worktree-answer-keys');
    entry('tez-hotfix', '$home/tez-hotfix', branch: 'fix/eta');
    entry('with-agent', '$claude/with-agent');
    entry('old-one', '$claude/old-one');
    entry('older-one', '$claude/older-one');
    entry('held', '$claude/held', locked: 'on a USB disk');
    entry('gone', '$home/gone', folder: false);
    said['answer-keys'] = {'rev-list': '3\t4\n'};
    said['tez-hotfix'] = {'status': ' M x\u0000'};
    shownProject.show(project);
    await pumpBlock(
      tester,
      sessions: [
        const AgentSession(
          id: 's1',
          vendor: AgentVendor.claude,
          state: AgentSessionState.working,
          stateName: 'working',
          cwdBasename: 'lib',
          cwd: '~/saqlume/.claude/worktrees/with-agent/lib',
        ),
      ],
    );

    expect(find.text('Worktree · saqlume · 8'), findsOneWidget);
    expect(rowTexts(tester, project), ['saqlume', 'main', '↑2', '✎3']);
    // The branch Claude Code names after the folder is not said again.
    expect(rowTexts(tester, '$claude/answer-keys'), ['answer-keys', '+4']);
    expect(rowTexts(tester, '$home/tez-hotfix'), [
      'tez-hotfix',
      'fix/eta',
      'merged',
      '✎1',
    ]);
    // Merged and clean, but a session works there.
    expect(rowTexts(tester, '$claude/with-agent'), ['with-agent', 'merged']);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('worktree-$claude/with-agent')),
        matching: find.byType(CustomPaint),
      ),
      findsWidgets,
    );
    expect(rowTexts(tester, '$claude/held'), ['held', 'merged']);
    expect(find.byKey(Key('worktree-locked-$claude/held')), findsOneWidget);
    expect(rowTexts(tester, '$home/gone'), ['gone', 'folder gone']);
    // Nothing to say: in sight, never folded, under the line that names
    // them, and the line under every row with something to say.
    expect(quietLine, findsOneWidget);
    final quietName = find.descendant(
      of: quietLine,
      matching: find.text('Merged'),
    );
    expect(quietName, findsOneWidget);
    // In the middle of the line, the line running out to both sides.
    expect(
      tester.getCenter(quietName).dx,
      moreOrLessEquals(tester.getCenter(quietLine).dx, epsilon: 0.5),
    );
    double top(String path) =>
        tester.getTopLeft(find.byKey(ValueKey('worktree-$path'))).dy;
    final line = tester.getRect(quietLine);
    for (final path in [
      project,
      '$claude/answer-keys',
      '$home/tez-hotfix',
      '$claude/with-agent',
      '$claude/held',
      '$home/gone',
    ]) {
      expect(top(path), lessThan(line.top), reason: path);
    }
    expect(rowTexts(tester, '$claude/old-one'), ['old-one', 'merged']);
    expect(rowTexts(tester, '$claude/older-one'), ['older-one', 'merged']);
    expect(top('$claude/old-one'), greaterThanOrEqualTo(line.bottom));
    expect(top('$claude/older-one'), greaterThan(top('$claude/old-one')));
    // No row of its own to fold them under any more.
    expect(find.byKey(const ValueKey('worktrees-quiet')), findsNothing);
    // A folder gone is not asked.
    expect(asked.where((each) => each.startsWith('gone ')), isEmpty);
  });

  blockTest('the sessions of a checkout are a sign to each program with '
      'how many, and fit a narrow panel beside the numbers', (tester) async {
    said['saqlume'] = {
      'rev-list': '0\t383\n',
      'status': ' M a\u0000 M b\u0000',
    };
    shownProject.show(project);
    await pumpBlock(
      tester,
      width: 320,
      sessions: [
        for (var i = 0; i < 6; i++)
          AgentSession(
            id: 's$i',
            vendor: i == 2 ? AgentVendor.codex : AgentVendor.claude,
            state: AgentSessionState.working,
            stateName: 'working',
            cwdBasename: 'saqlume',
            cwd: '~/saqlume',
          ),
      ],
    );
    expect(tester.takeException(), isNull);
    final texts = rowTexts(tester, project);
    expect(texts, containsAllInOrder(['saqlume', 'main', '×5', '↑383', '✎2']));
    expect(texts.where((text) => text.startsWith('+')), isEmpty);
    final signs = find.descendant(
      of: find.byKey(ValueKey('worktree-$project')),
      matching: find.byType(VendorMark),
    );
    expect(tester.widgetList<VendorMark>(signs).map((each) => each.vendor), [
      AgentVendor.claude,
      AgentVendor.codex,
    ]);
    final claude = tester.getRect(
      find.byKey(const ValueKey('worktree-signs-claude')),
    );
    final codex = tester.getRect(
      find.byKey(const ValueKey('worktree-signs-codex')),
    );
    expect(claude.right, lessThan(codex.left));
    // The count a subscript to its sign, small and in the row's grey: the
    // owner's word of 2026-11-06, «надо subscript и меньше шрифт, как
    // в процессах, только цвет можно оставить серый».
    final count = find.descendant(
      of: find.byKey(const ValueKey('worktree-signs-claude')),
      matching: find.byType(Subscript),
    );
    expect(count, findsOneWidget);
    final five = tester.widget<Text>(
      find.descendant(of: count, matching: find.text('×5')),
    );
    final theme = Theme.of(tester.element(count));
    expect(
      five.style?.fontSize,
      closeTo(theme.textTheme.bodySmall!.fontSize! * Subscript.scale, 0.01),
    );
    expect(five.style?.color, isNotNull);
    expect(five.style?.color, isNot(flaggedColour(theme)));
    final sign = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('worktree-signs-claude')),
        matching: find.byType(VendorMark),
      ),
    );
    // Set from the sign's foot, and from there the subscript's own drop.
    expect(tester.getRect(count).bottom, sign.bottom);
  });

  /// The mouse over the row of the checkout at [path], and the card and its
  /// buttons drawn.
  Future<void> Function(String path) hovering(WidgetTester tester) {
    TestGesture? mouse;
    return (path) async {
      if (mouse == null) {
        mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse!.addPointer(location: Offset.zero);
        addTearDown(mouse!.removePointer);
      }
      await mouse!.moveTo(
        tester.getCenter(find.byKey(ValueKey('worktree-$path'))),
      );
      await tester.pump();
      await tester.pump();
    };
  }

  blockTest("a card names the sessions in its checkout as links with their "
      "program's sign", (tester) async {
    shownProject.show(project);
    await pumpBlock(
      tester,
      sessions: [
        for (final (id, name) in [('a', 'first'), ('gone', 'second')])
          AgentSession(
            id: id,
            name: name,
            vendor: AgentVendor.claude,
            state: AgentSessionState.working,
            stateName: 'working',
            cwdBasename: 'saqlume',
            cwd: '~/saqlume',
          ),
      ],
    );
    await hovering(tester)(project);
    expect(find.byKey(const Key('worktree-agent-mark-a')), findsOneWidget);
    expect(find.byKey(const Key('worktree-agent-mark-gone')), findsNothing);
    await tester.tap(find.byKey(const Key('worktree-agent-link-a')));
    expect(pressed, ['open a']);
  });

  blockTest("a session's sign stays on the line of its name, and the knot is "
      'as much smaller than the spark as on a row', (tester) async {
    shownProject.show(project);
    const ids = ['claude-1', 'codex-1', 'claude-2', 'codex-2'];
    await pumpBlock(
      tester,
      sessions: [
        for (final id in ids)
          AgentSession(
            id: id,
            name: 'saqlume-$id',
            vendor: id.startsWith('codex')
                ? AgentVendor.codex
                : AgentVendor.claude,
            state: AgentSessionState.working,
            stateName: 'working',
            cwdBasename: 'saqlume',
            cwd: '~/saqlume',
          ),
      ],
    );
    await hovering(tester)(project);
    final lines = <double>{};
    for (final id in ids) {
      final mark = tester.getRect(find.byKey(Key('worktree-agent-mark-$id')));
      final link = tester.getRect(find.byKey(Key('worktree-agent-link-$id')));
      expect(
        (mark.center.dy - link.center.dy).abs(),
        lessThan(link.height / 2),
        reason: '$id: sign at $mark, name at $link',
      );
      expect(mark.right, lessThanOrEqualTo(link.left), reason: id);
      lines.add(link.top);
    }
    expect(lines.length, greaterThan(1), reason: 'the names must wrap');
    final spark = tester.getRect(
      find.descendant(
        of: find.byKey(const Key('worktree-agent-mark-claude-1')),
        matching: find.byType(VendorMark),
      ),
    );
    final knot = tester.getRect(
      find.descendant(
        of: find.byKey(const Key('worktree-agent-mark-codex-1')),
        matching: find.byType(VendorMark),
      ),
    );
    expect(
      knot.width / spark.width,
      closeTo(
        VendorMark.sideOf(AgentVendor.codex) /
            VendorMark.sideOf(AgentVendor.claude),
        0.001,
      ),
    );
  });

  blockTest('work nobody is doing and a stuck checkout are yellow, on the row '
      'and on the card', (tester) async {
    final claude = '$project/.claude/worktrees';
    entry('left', '$claude/left');
    entry('worked', '$claude/worked');
    entry('stuck', '$claude/stuck');
    entry('gone', '$claude/gone', folder: false);
    for (final name in ['left', 'worked']) {
      said[name] = {'rev-list': '0\t3\n', 'status': ' M a\u0000'};
    }
    said['stuck'] = {'rev-list': '0\t1\n', 'status': 'UU a\u0000'};
    shownProject.show(project);
    await pumpBlock(
      tester,
      sessions: [
        AgentSession(
          id: 'w',
          vendor: AgentVendor.claude,
          state: AgentSessionState.working,
          stateName: 'working',
          cwdBasename: 'worked',
          cwd: '$claude/worked',
        ),
      ],
    );
    final context = tester.element(find.byType(WorktreesBlock));
    final yellow = flaggedColour(Theme.of(context));
    Color? colourOf(String path, String text) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(ValueKey('worktree-$path')),
            matching: find.text(text),
          ),
        )
        .style
        ?.color;
    expect(colourOf('$claude/left', '+3'), yellow);
    expect(colourOf('$claude/left', '✎1'), yellow);
    expect(colourOf('$claude/worked', '+3'), isNot(yellow));
    expect(colourOf('$claude/worked', '✎1'), isNot(yellow));
    expect(colourOf('$claude/stuck', 'conflict'), yellow);
    expect(colourOf('$claude/gone', 'folder gone'), yellow);

    final hover = hovering(tester);
    await hover('$claude/left');
    Color? cardColour(String text) =>
        tester.widget<Text>(find.text(text)).style?.color;
    expect(cardColour('Commits of its own, not in main: 3'), yellow);
    expect(cardColour('Staged 0 · changed 1 · new 0'), yellow);
    await hover('$claude/worked');
    expect(cardColour('Commits of its own, not in main: 3'), isNot(yellow));
  });

  blockTest('a card has a terminal, the Finder and the editor, and the bin '
      'only where nothing is lost', (tester) async {
    final claude = '$project/.claude/worktrees';
    entry('old-one', '$claude/old-one');
    entry('busy', '$claude/busy');
    said['busy'] = {'status': ' M x\u0000'};
    shownProject.show(project);
    await pumpBlock(tester);
    final hover = hovering(tester);

    await hover(project);
    expect(find.byKey(Key('worktree-terminal-$project')), findsOneWidget);
    expect(find.byKey(Key('worktree-reveal-$project')), findsOneWidget);
    expect(find.byKey(Key('worktree-editor-$project')), findsOneWidget);
    expect(find.byTooltip('Open in a code editor'), findsOneWidget);
    expect(find.byKey(Key('worktree-remove-$project')), findsNothing);
    await hover('$claude/busy');
    expect(find.byKey(Key('worktree-remove-$claude/busy')), findsNothing);

    await hover('$claude/old-one');
    await tester.tap(find.byKey(Key('worktree-terminal-$claude/old-one')));
    await tester.tap(find.byKey(Key('worktree-reveal-$claude/old-one')));
    await tester.tap(find.byKey(Key('worktree-editor-$claude/old-one')));
    expect(pressed, [
      'terminal $claude/old-one',
      'reveal $claude/old-one',
      'editor $claude/old-one',
    ]);
    expect(find.byKey(Key('worktree-remove-$claude/old-one')), findsOneWidget);
  });

  blockTest("the editor's button names the editor chosen", (tester) async {
    shownProject.show(project);
    await pumpBlock(tester, editorName: 'Cursor');
    await hovering(tester)(project);
    expect(find.byTooltip('Open in Cursor'), findsOneWidget);
  });

  blockTest("there is no editor's button while the Mac has no editor", (
    tester,
  ) async {
    shownProject.show(project);
    await pumpBlock(tester, editor: false);
    await hovering(tester)(project);
    expect(find.byKey(Key('worktree-terminal-$project')), findsOneWidget);
    expect(find.byKey(Key('worktree-editor-$project')), findsNothing);
  });

  blockTest('a worktree git moved in within the hour stands among the rows '
      'with no bin, and goes under the line as the hour ends', (tester) async {
    final claude = '$project/.claude/worktrees';
    entry('just-merged', '$claude/just-merged', moved: Duration(minutes: 59));
    entry('old-one', '$claude/old-one');
    shownProject.show(project);
    await pumpBlock(tester);
    double top(String path) =>
        tester.getTopLeft(find.byKey(ValueKey('worktree-$path'))).dy;
    double headingTop() => tester.getTopLeft(quietLine).dy;
    expect(top('$claude/just-merged'), lessThan(headingTop()));
    expect(top('$claude/old-one'), greaterThan(headingTop()));
    final hover = hovering(tester);
    await hover('$claude/just-merged');
    expect(find.text('Git last moved here 59 minutes ago'), findsOneWidget);
    expect(
      find.text(
        'Fresh: for 1 h after git moves, it stays above the line and has '
        'no bin',
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('worktree-remove-$claude/just-merged')),
      findsNothing,
    );
    await hover('$claude/old-one');
    expect(find.text('Git last moved here a day ago'), findsOneWidget);
    expect(find.textContaining('Fresh:'), findsNothing);

    await tester.pump(const Duration(minutes: 2));
    expect(top('$claude/just-merged'), greaterThan(headingTop()));
    await hover('$claude/just-merged');
    expect(find.textContaining('Fresh:'), findsNothing);
    expect(
      find.byKey(Key('worktree-remove-$claude/just-merged')),
      findsOneWidget,
    );
  });

  blockTest(
    'worktrees.fresh_for: that long it is fresh, and the card says so',
    (tester) async {
      final claude = '$project/.claude/worktrees';
      entry('merged', '$claude/merged', moved: const Duration(minutes: 90));
      shownProject.show(project);
      await pumpBlock(tester);
      final hover = hovering(tester);
      await hover('$claude/merged');
      expect(find.byKey(Key('worktree-remove-$claude/merged')), findsOneWidget);

      await pumpBlock(
        tester,
        values: WindowValues.fromJson({'worktrees.fresh_for': 120})!,
      );
      await hover(project);
      await hover('$claude/merged');
      expect(find.textContaining('Fresh: for 2 h after'), findsOneWidget);
      expect(find.byKey(Key('worktree-remove-$claude/merged')), findsNothing);
    },
  );

  blockTest('the bin asks first, and git removes the worktree and its '
      'branch', (tester) async {
    final away = '$project/.claude/worktrees/old-one';
    entry('old-one', away);
    shownProject.show(project);
    await pumpBlock(tester);
    await hovering(tester)(away);
    asked.clear();

    await tester.tap(find.byKey(Key('worktree-remove-$away')));
    await tester.pumpAndSettle();
    expect(pressed, ['close']);
    expect(find.text('Delete the worktree old-one?'), findsOneWidget);
    expect(
      find.text(
        'The folder ~/saqlume/.claude/worktrees/old-one goes, with what git '
        'does not keep in it: builds and caches.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('So does the branch old-one: its work is in main already.'),
      findsOneWidget,
    );
    expect(asked, isEmpty);

    await tester.tap(find.byKey(const Key('worktree-remove-confirm')));
    await tester.pumpAndSettle();
    expect(asked, containsAllInOrder(['saqlume worktree', 'saqlume branch']));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Delete the worktree old-one?'), findsNothing);
  });

  blockTest('what git refused, it says', (tester) async {
    final away = '$project/.claude/worktrees/old-one';
    entry('old-one', away);
    said['saqlume']!['worktree'] = '!fatal: it has changes';
    shownProject.show(project);
    await pumpBlock(tester);
    await hovering(tester)(away);
    await tester.tap(find.byKey(Key('worktree-remove-$away')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('worktree-remove-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('The worktree was not deleted'), findsOneWidget);
    expect(find.text('fatal: it has changes'), findsOneWidget);
    expect(asked.where((each) => each.contains('branch')), isEmpty);
  });

  blockTest("a gone folder's card forgets it with git, one record, and keeps "
      'its branch', (tester) async {
    final gone = '$project/.claude/worktrees/gone';
    entry('gone', gone, folder: false);
    entry('other-gone', '$project/.claude/worktrees/other-gone', folder: false);
    shownProject.show(project);
    await pumpBlock(tester);
    await hovering(tester)(gone);
    expect(find.byKey(Key('worktree-terminal-$gone')), findsNothing);
    expect(find.byKey(Key('worktree-reveal-$gone')), findsNothing);
    expect(find.byKey(Key('worktree-editor-$gone')), findsNothing);
    expect(find.byKey(Key('worktree-remove-$gone')), findsNothing);
    expect(
      find.text('The folder is gone; the bin forgets it, its branch stays'),
      findsOneWidget,
    );
    asked.clear();

    await tester.tap(find.byKey(Key('worktree-forget-$gone')));
    await tester.pumpAndSettle();
    expect(asked.first, 'saqlume worktree');
    expect(asked.where((each) => each.contains('branch')), isEmpty);
    expect(forgot, [
      ['worktree', 'remove', gone],
    ]);
    expect(pressed, contains('close'));
    expect(find.byType(AlertDialog), findsNothing);
  });

  blockTest('what git refused to forget, it says', (tester) async {
    final gone = '$project/.claude/worktrees/gone';
    entry('gone', gone, folder: false);
    said['saqlume'] = {
      'worktree': '!fatal: cannot remove a locked working tree',
    };
    shownProject.show(project);
    await pumpBlock(tester);
    await hovering(tester)(gone);
    await tester.tap(find.byKey(Key('worktree-forget-$gone')));
    await tester.pumpAndSettle();
    expect(find.text('The gone folder was not forgotten'), findsOneWidget);
    expect(
      find.text('fatal: cannot remove a locked working tree'),
      findsOneWidget,
    );
  });

  blockTest('a detached head says its commit', (tester) async {
    final away = '$home/away';
    entry('away', away);
    File('$project/.git/worktrees/away/HEAD')
        .writeAsStringSync('${'0123456789abcdef' * 2}01234567\n');
    said['away'] = {'status': '?? new\u0000'};
    shownProject.show(project);
    await pumpBlock(tester);
    expect(rowTexts(tester, away), ['away', '0123456', 'merged', '✎1']);
  });

  blockTest('the card says everything known, and asks git now', (tester) async {
    final keys = '$project/.claude/worktrees/answer-keys';
    entry('answer-keys', keys, locked: '');
    said['answer-keys'] = {
      'rev-list': '12\t4\n',
      'status': 'M  a\u0000 M b\u0000?? c\u0000',
    };
    shownProject.show(project);
    await pumpBlock(tester);
    asked.clear();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(find.byKey(ValueKey('worktree-$keys'))),
    );
    await tester.pump();
    expect(asked, ['answer-keys status', 'answer-keys log']);
    // The panel draws the card again as git answers: here, by pumping it
    // anew.
    final drawn = card.value;
    card.value = null;
    await tester.pump();
    card.value = drawn;
    await tester.pump();

    expect(
      find.text('~/saqlume/.claude/worktrees/answer-keys'),
      findsOneWidget,
    );
    expect(find.text('Branch answer-keys'), findsOneWidget);
    expect(find.textContaining('abc1234 · feat: a thing · '), findsOneWidget);
    expect(find.text('Commits of its own, not in main: 4'), findsOneWidget);
    expect(find.text('New in main since: 12'), findsOneWidget);
    expect(find.text('Staged 1 · changed 1 · new 1'), findsOneWidget);
    expect(find.text('Locked'), findsOneWidget);
  });

  blockTest("the main checkout's card says its upstream", (tester) async {
    said['saqlume'] = {'status': ''};
    shownProject.show(project);
    await pumpBlock(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(find.byKey(ValueKey('worktree-$project'))),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Main checkout'), findsOneWidget);
    expect(find.text('Even with its upstream'), findsOneWidget);
    expect(find.text('No changes'), findsOneWidget);
  });
}
