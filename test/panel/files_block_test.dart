import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/dragged_files.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/blocks/files_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/side_fit.dart';
import 'package:saqlume/project/file_tree.dart';
import 'package:saqlume/project/git_watch.dart';
import 'package:saqlume/project/tree_files.dart';
import 'package:saqlume/shared/window_measure.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/action_log_heard.dart';
import '../support/list_memory.dart';
import '../support/window_consoles.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  late Directory root;
  late String home;
  late String project;
  late String near;
  late ShownProject shownProject;
  late WindowController window;
  late ConsoleLinks links;

  /// The files the tree reads, by folder; a name ending in `/` a folder.
  late Map<String, List<String>> disk;

  /// What git says of the changes, by the checkout's folder name.
  late Map<String, String> status;

  /// The files pressed open, and whether each was kept.
  late List<(String, bool)> previews;
  String? shown;
  late _Files files;
  var beeps = 0;

  /// What the filter looks through, by root; a root not here never answers.
  late Map<String, Completer<List<String>?>> every;

  /// The roots asked for all their files, in turn.
  late List<String> asked;

  setUp(() {
    root = Directory.systemTemp.createTempSync('files_block_test');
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
    window = WindowController(memory: ListMemory());
    previews = [];
    shown = null;
    files = _Files(() => disk);
    beeps = 0;
    every = {};
    asked = [];
    links =
        ConsoleLinks(
            opener: NoLinkOpener(),
            home: home,
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..preview = (path, {required keep, changes = false}) {
            previews.add((path, keep));
            return true;
          }
          ..shownFile = () => shown;
    disk = {
      near: ['lib/', 'docs/', 'README.md'],
      '$near/lib': ['a.dart', 'b.dart'],
      '$near/docs': ['guide.md'],
      project: ['.claude/', 'lib/', 'pubspec.yaml'],
      '$project/.claude': ['worktrees/'],
      '$project/.claude/worktrees': ['near/'],
      '$project/lib': ['main.dart'],
    };
    status = {
      'near': [' M lib/a.dart', '?? docs/', ''].join('\u0000'),
      'saqlume': '',
    };
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<List<TreeEntry>?> list(String folder) async => [
    for (final name in disk[folder] ?? const <String>[])
      name.endsWith('/')
          ? (name: name.substring(0, name.length - 1), folder: true)
          : (name: name, folder: false),
  ];

  GitWatch watch() => GitWatch(
    findGit: () => '/opt/homebrew/bin/git',
    runner: (_) => (arguments, {required folder}) async {
      final name = folder.substring(folder.lastIndexOf('/') + 1);
      final answer = switch (arguments) {
        ['status', ...] => status[name] ?? '',
        ['log', ...] => '',
        _ => '0\t0\n',
      };
      return ProcessResult(0, 0, answer, '');
    },
    watch: (_) => const Stream<String>.empty(),
    quiet: Duration.zero,
    settle: Duration.zero,
    spacing: Duration.zero,
  );

  FilesBlock filesBlock({bool main = false}) => FilesBlock(
    key: ValueKey(('files', main)),
    main: main,
    shown: shownProject,
    sessions: const [],
    home: home,
    window: window,
    links: links,
    watch: watch,
    tree: (told) => FileTree(
      list: list,
      watch: (_) => const Stream<String>.empty(),
      settle: Duration.zero,
      onOpenChanged: told,
    ),
    doubleClick: () async => const Duration(seconds: 30),
    files: files,
    beep: () => beeps++,
    everyFile: (root) {
      asked.add(root);
      return (every[root] ??= Completer()).future;
    },
  );

  /// The blocks [kinds], main or not, in a side [height] tall, over
  /// another block of three rows.
  Future<void> pumpSide(
    WidgetTester tester, {
    double height = 300,
    List<bool> kinds = const [false],
    ValueNotifier<bool>? fold,
  }) async {
    final slots = [
      for (var i = 0; i <= kinds.length; i++) FitSlot(FitRole.shared),
    ];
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
              height: height,
              child: SideFit(
                slots: slots,
                floorRows: 2 * oneRowHeight(const WindowMeasure()),
                children: [
                  for (final (i, main) in kinds.indexed)
                    BlockFit(
                      key: ValueKey(main ? 'main-fit' : 'here-fit'),
                      slot: slots[i],
                      child: fold == null
                          ? filesBlock(main: main)
                          : ValueListenableBuilder(
                              valueListenable: fold,
                              builder: (_, folded, _) => BlockFold(
                                folded: folded,
                                onFold: ({required folded}) =>
                                    fold.value = folded,
                                child: filesBlock(main: main),
                              ),
                            ),
                    ),
                  BlockFit(
                    key: const ValueKey('other'),
                    slot: slots.last,
                    child: CompactBlock(
                      title: 'Other',
                      empty: '',
                      rows: [
                        for (var i = 0; i < 3; i++)
                          CompactRow(key: ValueKey('other-$i'), label: 'o$i'),
                      ],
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

  /// The blocks [kinds], main or not, one under another as the Explorer
  /// stands them, on as many [sides] of the window.
  Future<void> pumpBlock(
    WidgetTester tester, {
    List<bool> kinds = const [false],
    int sides = 1,
    FocusNode? keys,
    WindowValues values = const WindowValues(),
  }) async {
    await tester.pumpWidget(
      WindowValuesScope(
        values: values,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Focus(
              focusNode: keys,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 300,
                  height: 600,
                  child: ListView(
                    children: [
                      for (var side = 0; side < sides; side++)
                        KeyedSubtree(
                          key: ValueKey(('files-side', side)),
                          child: Column(
                            children: [
                              for (final main in kinds) filesBlock(main: main),
                            ],
                          ),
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
    await tester.pumpAndSettle();
  }

  Finder row(String name) => find.text(name);

  Finder inBlock(bool main, Finder finder) => find.descendant(
    of: find.byKey(ValueKey(('files', main))),
    matching: finder,
  );

  ScrollableState scrollOf(WidgetTester tester, Finder fit) =>
      tester.state<ScrollableState>(
        find.descendant(of: fit, matching: find.byType(Scrollable)),
      );

  testWidgets('panel.tree_rows: as many rows at once as the setting says', (
    tester,
  ) async {
    disk[near] = [
      for (var i = 0; i < 400; i++) 'f${'$i'.padLeft(3, '0')}.dart',
    ];
    shownProject.show(project, folder: near);
    Finder rows() =>
        find.textContaining(RegExp(r'^f\d{3}\.dart$'), skipOffstage: false);
    await pumpBlock(tester);
    final usual = rows().evaluate().length;
    expect(usual, inInclusiveRange(190, 200));
    await pumpBlock(
      tester,
      values: WindowValues.fromJson({'panel.tree_rows': 300})!,
    );
    expect(rows().evaluate().length, usual + 100);
  }, variant: _macOS);

  testWidgets('without a console the block says so', (tester) async {
    await pumpBlock(tester);
    expect(find.text('No session is open'), findsOneWidget);
  }, variant: _macOS);

  // The owner, 2026-11-30: «сделай основную ветку и текущую отдельными
  // блоками … заголовок = родительской папке … внутри блока уже не
  // указывать родительскую папку. а название ветки отдельной строкой ниже».
  testWidgets('a session in a worktree: the main checkout and its own each a '
      'block, the folder its heading, the branch its first row', (
    tester,
  ) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester, kinds: [true, false]);
    // The headings, and no row of the root under them.
    expect(inBlock(true, row('saqlume')), findsOneWidget);
    expect(inBlock(false, row('near')), findsOneWidget);
    expect(inBlock(true, row('main')), findsOneWidget);
    expect(inBlock(false, row('worktree-near')), findsOneWidget);
    expect(inBlock(true, row('pubspec.yaml')), findsOneWidget);
    expect(inBlock(false, row('README.md')), findsOneWidget);
    expect(inBlock(false, row('pubspec.yaml')), findsNothing);
    // The branch over the files, and the root's children not stepped in.
    final branch = tester.getTopLeft(inBlock(false, row('worktree-near')));
    final lib = tester.getTopLeft(inBlock(false, row('lib')));
    expect(branch.dy, lessThan(lib.dy));
    final shown = tester
        .widget<CompactBlock>(inBlock(false, find.byType(CompactBlock)))
        .rows
        .whereType<CompactRow>();
    expect(shown.first.hint, 'worktree-near');
    expect(shown.first.dimmed, isTrue);
    expect({for (final row in shown.skip(1)) row.nesting}, {0});
    expect(
      tester.getTopLeft(inBlock(true, row('saqlume'))).dy,
      lessThan(tester.getTopLeft(inBlock(false, row('near'))).dy),
    );
  }, variant: _macOS);

  testWidgets('a session in the main checkout: the main block goes, its '
      'own shows the main checkout', (tester) async {
    shownProject.show(project, folder: project);
    await pumpBlock(tester, kinds: [true, false]);
    expect(inBlock(true, find.byType(CompactBlock)), findsNothing);
    expect(inBlock(false, row('saqlume')), findsOneWidget);
    expect(inBlock(false, row('main')), findsOneWidget);
    expect(inBlock(false, row('pubspec.yaml')), findsOneWidget);
  }, variant: _macOS);

  // Task 427: the owner, 2026-12-19, «блок выпуска не расширяется, когда
  // увеличивается его содержимое, если простанство панели занято другими
  // блоками», and 2026-12-21, «полная перестройка заново при любом
  // изменении размера». A folder opened the first time is read after the
  // press, and the side lays itself out anew once it is.
  testWidgets('a folder opened under the pointer shows its files at once, '
      'the block under it giving the room', (tester) async {
    shownProject.show(project, folder: near);
    final slots = [FitSlot(FitRole.shared), FitSlot(FitRole.shared)];
    Future<void> pump() => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              height: 300,
              child: SideFit(
                slots: slots,
                floorRows: 2 * oneRowHeight(const WindowMeasure()),
                children: [
                  BlockFit(
                    key: const ValueKey('here-fit'),
                    slot: slots.first,
                    child: filesBlock(),
                  ),
                  BlockFit(
                    key: const ValueKey('other'),
                    slot: slots.last,
                    child: CompactBlock(
                      title: 'Other',
                      empty: '',
                      rows: [
                        for (var i = 0; i < 40; i++)
                          CompactRow(key: ValueKey('other-$i'), label: 'o$i'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await pump();
    await tester.pumpAndSettle();
    final here = tester.getRect(find.byKey(const ValueKey('here-fit')));

    await tester.tap(row('lib'));
    await tester.pumpAndSettle();

    expect(row('a.dart').hitTestable(), findsOneWidget);
    expect(row('b.dart').hitTestable(), findsOneWidget);
    expect(row('README.md').hitTestable(), findsOneWidget, reason: 'in sight');
    final grown = tester.getRect(find.byKey(const ValueKey('here-fit')));
    expect(grown.top, here.top, reason: 'its top stands still');
    expect(grown.height, greaterThan(here.height));
    final other = find.byKey(const ValueKey('other'));
    expect(tester.getRect(other).bottom, lessThanOrEqualTo(300.5));
  }, variant: _macOS);

  // Task 662: a block may stand on both sides of the window.
  testWidgets('a folder opened in one block opens in the other of the same '
      'root, and each keeps what the other opened', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester, sides: 2);
    Finder at(int side, String name) => find.descendant(
      of: find.byKey(ValueKey(('files-side', side))),
      matching: find.text(name),
    );
    await tester.tap(at(0, 'lib'));
    await tester.pumpAndSettle();
    expect(at(1, 'a.dart'), findsOneWidget);
    await tester.tap(at(1, 'docs'));
    await tester.pumpAndSettle();
    expect(at(0, 'guide.md'), findsOneWidget);
    expect(window.layout.explorerOpen[near], ['', 'docs', 'lib']);
    await tester.tap(at(1, 'lib'));
    await tester.pumpAndSettle();
    expect(at(0, 'a.dart'), findsNothing);
    expect(window.layout.explorerOpen[near], ['', 'docs']);
  }, variant: _macOS);

  testWidgets('a folder pressed opens, is remembered, and pressed again '
      'closes', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(row('lib'));
    await tester.pumpAndSettle();
    expect(row('a.dart'), findsOneWidget);
    expect(window.layout.explorerOpen[near], ['', 'lib']);
    await tester.tap(row('lib'));
    await tester.pumpAndSettle();
    expect(row('a.dart'), findsNothing);
    expect(window.layout.explorerOpen[near], ['']);
  }, variant: _macOS);

  testWidgets('git marks a changed file by its letter and a folder holding '
      'one by a dot', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    expect(find.byKey(ValueKey('files-dot:$near/lib')), findsOneWidget);
    expect(find.byKey(ValueKey('files-dot:$near/docs')), findsOneWidget);
    await tester.tap(row('lib'));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('files-dot:$near/lib')), findsNothing);
    final sign = tester.widget<Text>(
      find.byKey(ValueKey('files-sign:$near/lib/a.dart')),
    );
    expect(sign.data, 'M');
    expect(find.byKey(ValueKey('files-sign:$near/lib/b.dart')), findsNothing);
    await tester.tap(row('docs'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(ValueKey('files-sign:$near/docs/guide.md')))
          .data,
      'U',
    );
  }, variant: _macOS);

  // The backlog's second round of the Explorer, taken up 2026-11-30: the
  // name of a file in its change's colour, a folder's in the strongest of
  // what it holds, as VS Code writes them.
  testWidgets('git colours a changed file\'s name and its folders\' names, '
      'the rest in the row\'s own', (tester) async {
    status['near'] = [
      ' M lib/a.dart',
      '?? lib/c.dart',
      '?? docs/',
      'UU README.md',
      '',
    ].join('\u0000');
    disk['$near/lib'] = ['a.dart', 'b.dart', 'c.dart'];
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(row('lib'));
    await tester.pumpAndSettle();
    await tester.tap(row('docs'));
    await tester.pumpAndSettle();
    final colours = {
      for (final shown
          in tester
              .widget<CompactBlock>(find.byType(CompactBlock))
              .rows
              .whereType<CompactRow>())
        shown.label: shown.labelColour,
    };
    Color? signOf(String path) => tester
        .widget<Text>(find.byKey(ValueKey('files-sign:$path')))
        .style
        ?.color;
    final changed = signOf('$near/lib/a.dart');
    final added = signOf('$near/lib/c.dart');
    expect(changed, isNotNull);
    expect(added, isNot(changed));
    expect(colours['a.dart'], changed);
    expect(colours['c.dart'], added);
    expect(colours['b.dart'], isNull);
    // A change over a newcomer, a conflict over all.
    expect(colours['lib'], changed);
    expect(colours['docs'], added);
    expect(colours['guide.md'], added);
    expect(colours['README.md'], signOf('$near/README.md'));
    expect(colours['README.md'], isNot(changed));
  }, variant: _macOS);

  testWidgets('a file pressed opens fleeting, pressed again at once is kept', (
    tester,
  ) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(row('README.md'));
    await tester.pump();
    expect(previews, [('$near/README.md', false)]);
    await tester.tap(row('README.md'));
    await tester.pump();
    expect(previews.last, ('$near/README.md', true));
    // A third press starts over: a press, not a double click.
    await tester.tap(row('README.md'));
    await tester.pump();
    expect(previews.last, ('$near/README.md', false));
  }, variant: _macOS);

  testWidgets('the file a tab shows is lit, the folders down to it open, '
      'in its own checkout only', (tester) async {
    shown = '$near/lib/b.dart';
    shownProject.show(project, folder: near);
    await pumpBlock(tester, kinds: [true, false]);
    expect(inBlock(false, row('b.dart')), findsOneWidget);
    expect(window.layout.explorerOpen[near], ['', 'lib']);
    // The main checkout holds the worktree's folder, and opens nothing
    // down to it.
    expect(window.layout.explorerOpen[project], isNot(contains('.claude')));
    expect(inBlock(true, row('worktrees')), findsNothing);
  }, variant: _macOS);

  testWidgets('a press on the tree leaves the keys where they were', (
    tester,
  ) async {
    // The owner, 2026-11-29: "убери фокус с блока файлов. клавиши отмени".
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    final before = FocusManager.instance.primaryFocus;
    await tester.tap(row('lib'));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(before));
    // The folder opened by the press; the arrows close nothing.
    expect(row('a.dart'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(row('a.dart'), findsOneWidget);
  }, variant: _macOS);

  testWidgets('collapse closes every folder, the root left open', (
    tester,
  ) async {
    shown = '$near/lib/b.dart';
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(find.byKey(const ValueKey('files-collapse-all')));
    await tester.pumpAndSettle();
    expect(row('b.dart'), findsNothing);
    expect(row('lib'), findsOneWidget);
    expect(window.layout.explorerOpen[near], ['']);
  }, variant: _macOS);

  testWidgets('a root remembered closed opens anyway: it has no row to '
      'open it by', (tester) async {
    window.setExplorerOpen(near, const {});
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    expect(row('README.md'), findsOneWidget);
  }, variant: _macOS);

  testWidgets('many files share the side: the block scrolls inside itself, '
      'the block under it in sight', (tester) async {
    disk[near] = [for (var i = 0; i < 40; i++) 'f$i.md'];
    shownProject.show(project, folder: near);
    await pumpSide(tester);
    expect(
      tester.getBottomLeft(find.byKey(const ValueKey('other'))).dy,
      lessThanOrEqualTo(300),
    );
    expect(find.text('o2').hitTestable(), findsOneWidget);
    expect(
      scrollOf(
        tester,
        find.byKey(const ValueKey('here-fit')),
      ).position.maxScrollExtent,
      greaterThan(0),
    );
  }, variant: _macOS);

  // The backlog's second round of the Explorer, taken up 2026-11-30: the
  // place the tree stood scrolled at, kept for each root.
  testWidgets('back at a root, its tree stands scrolled where it was left', (
    tester,
  ) async {
    disk[near] = [for (var i = 0; i < 40; i++) 'f$i.md'];
    disk[project] = [for (var i = 0; i < 40; i++) 'm$i.md'];
    shownProject.show(project, folder: near);
    await pumpSide(tester);
    final here = find.byKey(const ValueKey('here-fit'));
    scrollOf(tester, here).position.jumpTo(200);
    await tester.pump();

    shownProject.show(project, folder: project);
    await tester.pumpAndSettle();
    expect(row('m0.md'), findsOneWidget);
    expect(scrollOf(tester, here).position.pixels, 0);
    scrollOf(tester, here).position.jumpTo(60);
    await tester.pump();

    shownProject.show(project, folder: near);
    await tester.pumpAndSettle();
    expect(row('f0.md'), findsOneWidget);
    expect(scrollOf(tester, here).position.pixels, 200);
    shownProject.show(project, folder: project);
    await tester.pumpAndSettle();
    expect(scrollOf(tester, here).position.pixels, 60);
  }, variant: _macOS);

  // Task 521: another block tall leaves this one its heading alone, and the
  // tree is built anew when it comes back.
  testWidgets('opened after a fold, the tree stands scrolled where it was, '
      'and the filter holds its words', (tester) async {
    disk[near] = [for (var i = 0; i < 40; i++) 'f$i.md'];
    shownProject.show(project, folder: near);
    final fold = ValueNotifier(false);
    addTearDown(fold.dispose);
    await pumpSide(tester, fold: fold);
    final here = find.byKey(const ValueKey('here-fit'));
    scrollOf(tester, here).position.jumpTo(200);
    await tester.pump();
    fold.value = true;
    await tester.pumpAndSettle();
    expect(row('f10.md'), findsNothing);
    fold.value = false;
    await tester.pumpAndSettle();
    expect(scrollOf(tester, here).position.pixels, 200);

    // The magnifier of the folded block opens it and keeps the words.
    final field = find.byKey(const ValueKey('files-filter-field'));
    await tester.tap(find.byKey(const ValueKey('files-filter')));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'f1');
    fold.value = true;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('files-filter')));
    await tester.pump();
    await tester.pump();
    expect(fold.value, isFalse);
    expect(tester.widget<TextField>(field).controller!.text, 'f1');
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
  }, variant: _macOS);

  testWidgets('both checkouts long, the two blocks share the side, each '
      'scrolling on its own', (tester) async {
    disk[near] = [for (var i = 0; i < 40; i++) 'f$i.md'];
    disk[project] = [for (var i = 0; i < 40; i++) 'm$i.md'];
    shownProject.show(project, folder: near);
    await pumpSide(tester, height: 500, kinds: [true, false]);
    expect(
      tester.getBottomLeft(find.byKey(const ValueKey('other'))).dy,
      lessThanOrEqualTo(500),
    );
    final main = find.byKey(const ValueKey('main-fit'));
    final here = find.byKey(const ValueKey('here-fit'));
    for (final fit in [main, here]) {
      expect(
        tester.getSize(fit).height,
        greaterThan(3 * oneRowHeight(const WindowMeasure())),
      );
      expect(scrollOf(tester, fit).position.maxScrollExtent, greaterThan(0));
    }
    // The main checkout's rows scroll; the worktree's stay.
    scrollOf(tester, main).position.jumpTo(200);
    await tester.pump();
    expect(row('f0.md').hitTestable(), findsOneWidget);
    expect(row('m0.md').hitTestable(), findsNothing);
  }, variant: _macOS);

  test('a file pressed in the tree opens in a tab when one takes it, else '
      'in the code editor or by the system', () async {
    final opened = <Uri>[];
    final paths = ConsoleLinks(
      opener: _Opener(opened),
      home: '/u',
      hostNames: const {},
      note: (_) {},
      beep: () {},
      exists: (_) => true,
      browse: (path, {at}) async => false,
    );
    final taken = <(String, bool)>[];
    paths.preview = (path, {required keep, changes = false}) {
      taken.add((path, keep));
      return true;
    };
    await paths.openFromTree('/p/a.md', keep: false);
    await paths.openFromTree('/p/a.zip', keep: true);
    await paths.openFromTree('/p/page.html', keep: false);
    expect(taken, [('/p/a.md', false)]);
    expect(opened, [Uri.file('/p/a.zip'), Uri.file('/p/page.html')]);
    paths.preview = (path, {required keep, changes = false}) => false;
    await paths.openFromTree('/p/b.md', keep: false);
    expect(opened.last, Uri.file('/p/b.md'));
  });

  /// Opens the menu of the row [name] and presses [item] there. The menu
  /// opens for what is on the disk: the row's file or folder is put there.
  Future<void> fromMenu(WidgetTester tester, String name, String item) async {
    final path = '$near/$name';
    if (name.contains('.')) {
      File(path).createSync(recursive: true);
    } else {
      Directory(path).createSync(recursive: true);
    }
    await tester.tap(row(name), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text(item));
    await tester.pumpAndSettle();
  }

  Finder field() => find.byKey(const ValueKey('files-name-field'));

  String typed(WidgetTester tester) =>
      tester.widget<TextField>(field()).controller!.text;

  // The second round of the Explorer, agreed by the owner on 2026-11-30:
  // «да, всё по рекомендации» — the name typed in the row, as in VS Code.
  testWidgets('a rename types the new name in the row, the name before its '
      'extension chosen; Enter gives it, and the keys back', (tester) async {
    shownProject.show(project, folder: near);
    final keys = FocusNode(debugLabel: 'console');
    addTearDown(keys.dispose);
    await pumpBlock(tester, keys: keys);
    keys.requestFocus();
    await tester.pump();
    await fromMenu(tester, 'README.md', 'Rename…');
    expect(typed(tester), 'README.md');
    expect(
      tester.widget<TextField>(field()).controller!.selection,
      const TextSelection(baseOffset: 0, extentOffset: 6),
    );
    await tester.enterText(field(), 'NOTES.md');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(files.done, ['move $near/README.md $near/NOTES.md']);
    expect(field(), findsNothing);
    // The keys back where they were.
    expect(keys.hasPrimaryFocus, isTrue);
    expect(row('NOTES.md'), findsOneWidget);
    expect(row('README.md'), findsNothing);
  }, variant: _macOS);

  testWidgets('a new file goes first in its folder, opens kept, and a name '
      'taken there beeps and keeps the field', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await fromMenu(tester, 'lib', 'New File…');
    // The folder opened, the field first in it.
    final fieldAt = tester.getTopLeft(field()).dy;
    expect(fieldAt, greaterThan(tester.getTopLeft(row('lib')).dy));
    expect(fieldAt, lessThan(tester.getTopLeft(row('a.dart')).dy));
    expect(typed(tester), '');

    await tester.enterText(field(), 'a.dart');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(beeps, 1);
    expect(files.done, isEmpty);
    expect(field(), findsOneWidget);

    await tester.enterText(field(), 'c.dart');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(files.done, ['file $near/lib/c.dart']);
    expect(row('c.dart'), findsOneWidget);
    expect(previews.last, ('$near/lib/c.dart', true));
  }, variant: _macOS);

  testWidgets('a new folder beside a file, in the file\'s folder; Esc leaves '
      'the field with nothing done', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await fromMenu(tester, 'README.md', 'New Folder…');
    await tester.enterText(field(), 'notes');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(field(), findsNothing);
    expect(files.done, isEmpty);

    await fromMenu(tester, 'README.md', 'New Folder…');
    await tester.enterText(field(), 'notes');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(files.done, ['folder $near/notes']);
    expect(row('notes'), findsOneWidget);
    // A folder opens in no tab.
    expect(previews, isEmpty);
  }, variant: _macOS);

  testWidgets('delete sends the file to the Trash at once', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await fromMenu(tester, 'README.md', 'Delete');
    expect(files.done, ['trash $near/README.md']);
    expect(row('README.md'), findsNothing);
  }, variant: _macOS);

  testWidgets('a row dragged onto a folder of its tree moves there; onto a '
      'file, into the file\'s folder', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(row('lib'));
    await tester.pumpAndSettle();

    Future<void> drag(String from, String onto) async {
      final gesture = await tester.startGesture(tester.getCenter(row(from)));
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(row(onto)));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    // Onto a file of the root: into the root.
    await drag('a.dart', 'README.md');
    expect(files.done, ['move $near/lib/a.dart $near/a.dart']);
    await drag('README.md', 'docs');
    expect(files.done.last, 'move $near/README.md $near/docs/README.md');
    // Onto its own folder, nothing.
    files.done.clear();
    await drag('b.dart', 'lib');
    expect(files.done, isEmpty);
    expect(beeps, 0);
  }, variant: _macOS);

  testWidgets('in the journal a folder named as a file has no kind, and a '
      'row carried in the tree is a line', (tester) async {
    disk[near]!.add('company.rs/');
    disk['$near/company.rs'] = [];
    Directory('$near/company.rs').createSync(recursive: true);
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    final said = actionsHeard();
    await tester.tap(row('company.rs'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(files.done, ['trash $near/company.rs']);

    final gesture = await tester.startGesture(
      tester.getCenter(row('README.md')),
    );
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(row('docs')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(files.done.last, 'move $near/README.md $near/docs/README.md');
    expect(
      [
        for (final line in said)
          {
            for (final MapEntry(:key, :value) in line.entries)
              if (key != 'timestamp' && !key.startsWith('centre')) key: value,
          },
      ],
      [
        {'event': 'file_change', 'what': 'delete', 'count': 1},
        {'event': 'file_change', 'by': 'drag', 'what': 'move', 'count': 1},
      ],
    );
  }, variant: _macOS);

  Finder filterField() => find.byKey(const ValueKey('files-filter-field'));

  // The second round of the Explorer, agreed by the owner on 2026-11-30.
  // The review of task 564: the owner did not find a file, asked for a
  // higher limit, and looks again with the filter still open.
  testWidgets('another limit of the search lists the root anew under an open '
      'filter, the old list standing till then', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(find.byKey(const ValueKey('files-filter')));
    await tester.pumpAndSettle();
    await tester.enterText(filterField(), 'data');
    every[near]!.complete(['docs/guide.md', 'docs/data.dart']);
    await tester.pumpAndSettle();
    expect(find.text('data.dart'), findsOneWidget);

    final again = every[near] = Completer();
    await pumpBlock(
      tester,
      values: WindowValues.fromJson({'files.search_limit': 100000})!,
    );
    expect(asked, [near, near]);
    expect(find.text('data.dart'), findsOneWidget);
    again.complete(['docs/data.dart', 'lib/data_more.dart']);
    await tester.pumpAndSettle();
    expect(find.text('data_more.dart'), findsOneWidget);
  });

  testWidgets('the filter leaves the files whose names hold what is typed, '
      'through the whole root, their folders open; Esc gives the tree back', (
    tester,
  ) async {
    shownProject.show(project, folder: near);
    final keys = FocusNode(debugLabel: 'console');
    addTearDown(keys.dispose);
    await pumpBlock(tester, keys: keys);
    keys.requestFocus();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('files-filter')));
    await tester.pumpAndSettle();
    expect(filterField(), findsOneWidget);
    // Empty, it leaves the tree as it is.
    expect(row('README.md'), findsOneWidget);

    await tester.enterText(filterField(), 'A.D');
    await tester.pump();
    expect(find.text('Looking…'), findsOneWidget);
    every[near]!.complete([
      'README.md',
      'lib/a.dart',
      'lib/b.dart',
      'docs/guide.md',
      'docs/deep/data.dart',
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Looking…'), findsNothing);
    // The letters in their order, gaps between them, as VS Code's quick
    // open finds files: README.md holds an a, a dot and a d too.
    for (final name in [
      'docs',
      'deep',
      'data.dart',
      'lib',
      'a.dart',
      'README.md',
    ]) {
      expect(row(name), findsOneWidget, reason: name);
    }
    for (final name in ['b.dart', 'guide.md']) {
      expect(row(name), findsNothing, reason: name);
    }
    // In the tree's order, folders first.
    double at(String name) => tester.getTopLeft(row(name)).dy;
    expect(at('docs'), lessThan(at('deep')));
    expect(at('data.dart'), lessThan(at('lib')));
    expect(at('lib'), lessThan(at('a.dart')));
    // Enter opens the file found best: its letters together.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(previews, [('$near/lib/a.dart', false)]);
    // A folder pressed stays open under the filter, and the press gives
    // the keys back to the console.
    await tester.tap(row('lib'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(row('a.dart'), findsOneWidget);
    expect(keys.hasPrimaryFocus, isTrue);

    await tester.enterText(filterField(), 'zzz');
    await tester.pumpAndSettle();
    // A search field of the Mac: the magnifier inside the frame, the cross
    // that closes it beside it, the caret inside.
    final frame = tester.getRect(
      find.byKey(const ValueKey('files-filter-frame')),
    );
    final magnifier = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('files-filter-frame')),
        matching: find.byIcon(Icons.search),
      ),
    );
    final cross = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('files-filter-close')),
        matching: find.byIcon(Icons.close),
      ),
    );
    expect(frame.height, 22);
    // No ink round the frame: the owner on 2026-11-30, «убери подсветку
    // поля».
    final ink = tester.widget<InkWell>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('files-filter-frame')),
            matching: find.byType(InkWell),
          )
          .first,
    );
    expect(
      ink.overlayColor?.resolve({WidgetState.hovered}),
      Colors.transparent,
    );
    expect(ink.splashFactory, NoSplash.splashFactory);
    expect(magnifier.left - frame.left, inInclusiveRange(5, 7));
    // Outside the frame, after it, level with its middle.
    expect(cross.left, greaterThan(frame.right));
    expect(cross.center.dy, closeTo(frame.center.dy, 0.5));
    // The words in the frame's middle: a field told to centre its text set
    // it four points low on the Mac, the owner's picture of 2026-11-30.
    expect(
      tester.getRect(find.byType(EditableText)).center.dy,
      closeTo(frame.center.dy, 0.5),
    );
    expect(
      tester.widget<TextField>(filterField()).cursorHeight,
      lessThan(frame.height - 6),
    );
    expect(find.text('No file\'s name holds “zzz”'), findsOneWidget);
    // The arrows move in the field, not between the menu's items: the
    // owner on 2026-11-30, «в фильтре не работают стрелки».
    TextEditingValue typed() =>
        tester.widget<TextField>(filterField()).controller!.value;
    expect(typed().selection.baseOffset, 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(typed().selection.baseOffset, 2);

    // The cross empties the field and closes it, as Esc does: the owner on
    // 2026-11-30, «пусть крестик будет не для очистки, а для очистки
    // и закрытия поля».
    final close = find.byKey(const ValueKey('files-filter-close'));
    await tester.tap(close, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(filterField(), findsNothing);
    expect(close, findsNothing);
    expect(keys.hasPrimaryFocus, isTrue);
    expect(row('README.md'), findsOneWidget);
    expect(row('a.dart'), findsNothing);

    // Opened again, it is empty; Esc closes it as well.
    await tester.tap(find.byKey(const ValueKey('files-filter')));
    await tester.pumpAndSettle();
    expect(typed().text, isEmpty);
    // Empty, the cross is there all the same: it closes the field.
    expect(close, findsOneWidget);
    await tester.enterText(filterField(), 'a');
    await tester.pumpAndSettle();
    // The pointer still stands on the cross, and the first Esc would go to
    // its tooltip, as on any tooltip of Flutter's.
    Tooltip.dismissAllToolTips();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(filterField(), findsNothing);
    expect(keys.hasPrimaryFocus, isTrue);
    expect(row('README.md'), findsOneWidget);
    // The tree's own folders as they were: lib closed.
    expect(row('a.dart'), findsNothing);
  }, variant: _macOS);

  // The owner on 2026-11-30: «сделай стрелки вверх-вниз по найденному
  // в фильтре».
  testWidgets('under the filter the arrows pick a file found and Enter '
      'opens it; typing picks the best again', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(find.byKey(const ValueKey('files-filter')));
    await tester.pumpAndSettle();
    await tester.enterText(filterField(), '.dart');
    every[near]!.complete([
      'README.md',
      'lib/a.dart',
      'lib/b.dart',
      'docs/guide.md',
      'docs/deep/data.dart',
    ]);
    await tester.pumpAndSettle();

    List<String> picked() => [
      for (final row
          in tester
              .widget<CompactBlock>(find.byType(CompactBlock))
              .rows
              .whereType<CompactRow>())
        if (row.lit) row.label,
    ];
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    // The file found best is lit before any arrow, the first of the
    // shortest names: it is Enter's. Its letters are marked.
    expect(picked(), ['a.dart']);
    final aDart = tester
        .widget<CompactBlock>(find.byType(CompactBlock))
        .rows
        .whereType<CompactRow>()
        .singleWhere((row) => row.label == 'a.dart');
    expect(aDart.labelLetters, [1, 2, 3, 4, 5]);
    final runs = (tester.widget<Text>(row('a.dart')).textSpan! as TextSpan)
        .children!
        .cast<TextSpan>();
    expect(
      [for (final run in runs) (run.text, run.style?.fontWeight)],
      [('a', null), ('.dart', FontWeight.bold)],
    );
    await press(LogicalKeyboardKey.arrowDown);
    expect(picked(), ['b.dart']);
    // At the end it stays.
    await press(LogicalKeyboardKey.arrowDown);
    expect(picked(), ['b.dart']);
    await press(LogicalKeyboardKey.arrowUp);
    expect(picked(), ['a.dart']);
    // Up past the folder between, and at the top it stays.
    await press(LogicalKeyboardKey.arrowUp);
    expect(picked(), ['data.dart']);
    await press(LogicalKeyboardKey.arrowUp);
    expect(picked(), ['data.dart']);
    // The arrows moved no caret: it stands at the end of what is typed.
    final typed = tester.widget<TextField>(filterField()).controller!;
    expect(typed.selection.baseOffset, 5);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(previews, [('$near/docs/deep/data.dart', false)]);

    // Typing picks the best again.
    await tester.enterText(filterField(), 'dart');
    await tester.pumpAndSettle();
    expect(picked(), ['a.dart']);
    // A file pressed is the one picked from then on.
    await tester.tap(row('b.dart'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(picked(), ['b.dart']);
  }, variant: _macOS);

  bool lit(WidgetTester tester, String path) => tester
      .widget<CompactBlock>(find.byType(CompactBlock))
      .rows
      .whereType<CompactRow>()
      .singleWhere((row) => row.key == ValueKey('files:$path'))
      .lit;

  Future<void> pressWith(
    WidgetTester tester,
    LogicalKeyboardKey key,
    String name,
  ) async {
    await tester.sendKeyDownEvent(key);
    await tester.tap(row(name), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('Command chooses rows one by one and opens none; Delete takes '
      'them all to the Trash', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await pressWith(tester, LogicalKeyboardKey.metaLeft, 'README.md');
    await pressWith(tester, LogicalKeyboardKey.metaLeft, 'lib');
    expect(lit(tester, '$near/README.md'), isTrue);
    expect(lit(tester, '$near/lib'), isTrue);
    expect(lit(tester, '$near/docs'), isFalse);
    // Neither opened: the folder stays closed, the file in no tab.
    expect(row('a.dart'), findsNothing);
    expect(previews, isEmpty);
    // Pressed again, a row goes out of the choice.
    await pressWith(tester, LogicalKeyboardKey.metaLeft, 'lib');
    expect(lit(tester, '$near/lib'), isFalse);
    await pressWith(tester, LogicalKeyboardKey.metaLeft, 'docs');

    await fromMenu(tester, 'README.md', 'Delete');
    expect(files.done, ['trash $near/docs', 'trash $near/README.md']);
    expect(row('README.md'), findsNothing);
    expect(row('docs'), findsNothing);
  }, variant: _macOS);

  testWidgets('Shift chooses the rows from the one pressed last; a plain '
      'press lets them go', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(row('docs'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await pressWith(tester, LogicalKeyboardKey.shiftLeft, 'lib');
    for (final path in ['docs', 'docs/guide.md', 'lib']) {
      expect(lit(tester, '$near/$path'), isTrue, reason: path);
    }
    expect(lit(tester, '$near/README.md'), isFalse);

    await tester.tap(row('README.md'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    for (final path in ['docs', 'docs/guide.md', 'lib', 'README.md']) {
      expect(lit(tester, '$near/$path'), isFalse, reason: path);
    }
  }, variant: _macOS);

  testWidgets('the rows chosen go together onto a folder and onto a '
      'console', (tester) async {
    shownProject.show(project, folder: near);
    await pumpBlock(tester);
    await tester.tap(row('lib'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await pressWith(tester, LogicalKeyboardKey.metaLeft, 'a.dart');
    await pressWith(tester, LogicalKeyboardKey.metaLeft, 'b.dart');
    final carried = tester
        .widget<CompactBlock>(find.byType(CompactBlock))
        .rows
        .whereType<CompactRow>()
        .singleWhere((row) => row.key == ValueKey('files:$near/lib/b.dart'))
        .carries;
    expect((carried! as DraggedFiles).paths, [
      '$near/lib/a.dart',
      '$near/lib/b.dart',
    ]);

    final gesture = await tester.startGesture(tester.getCenter(row('b.dart')));
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(row('docs')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(files.done, [
      'move $near/lib/a.dart $near/docs/a.dart',
      'move $near/lib/b.dart $near/docs/b.dart',
    ]);
  }, variant: _macOS);
}

final class _Opener implements LinkOpener {
  _Opener(this.opened);

  final List<Uri> opened;

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return true;
  }

  @override
  Future<bool> select(String path) async => true;
}

/// The tests' disk under the tree, changed as the block asks.
final class _Files implements TreeFiles {
  _Files(this._disk);

  final Map<String, List<String>> Function() _disk;

  /// What was done, as `<what> <path>…`.
  final done = <String>[];

  static String _folder(String path) =>
      path.substring(0, path.lastIndexOf('/'));
  static String _name(String path) => path.substring(path.lastIndexOf('/') + 1);

  @override
  Future<bool> exists(String path) async {
    final names = _disk()[_folder(path)] ?? const [];
    return names.contains(_name(path)) || names.contains('${_name(path)}/');
  }

  @override
  Future<void> makeFile(String path) async {
    done.add('file $path');
    (_disk()[_folder(path)] ??= []).add(_name(path));
  }

  @override
  Future<void> makeFolder(String path) async {
    done.add('folder $path');
    (_disk()[_folder(path)] ??= []).add('${_name(path)}/');
    _disk()[path] = [];
  }

  @override
  Future<void> move(String from, String to) async {
    done.add('move $from $to');
    final disk = _disk();
    final names = disk[_folder(from)]!;
    final folder = names.remove('${_name(from)}/');
    if (!folder) names.remove(_name(from));
    (disk[_folder(to)] ??= []).add(folder ? '${_name(to)}/' : _name(to));
    for (final key in [...disk.keys]) {
      if (key == from || key.startsWith('$from/')) {
        disk['$to${key.substring(from.length)}'] = disk.remove(key)!;
      }
    }
  }

  @override
  Future<void> trash(String path) async {
    done.add('trash $path');
    final names = _disk()[_folder(path)]!;
    if (!names.remove(_name(path))) names.remove('${_name(path)}/');
  }
}
