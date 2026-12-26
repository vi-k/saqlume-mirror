import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/block_menu.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/todo_block.dart';
import 'package:saqlume/panel/blocks/tracker_shelf_block.dart';
import 'package:saqlume/panel/blocks/tracker_working_block.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/todo/todo_ignore.dart';
import 'package:saqlume/todo/todo_pane.dart';
import 'package:saqlume/todo/todo_rows.dart';
import 'package:saqlume/todo/todo_text.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_filter_menu.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show
        TrackerAddTask,
        TrackerDatePeriod,
        TrackerRef,
        TrackerTypeKey,
        trackerTabPath;
import 'package:saqlume/tracker/tracker_rows.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/todo_io.dart';
import '../support/todo_note.dart';
import '../support/tracker_workflow_fixture.dart';
import '../support/window_consoles.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

/// The owner cancels every panel of a task file.
final TodoChooser _cancels = (
  file: (_) async => null,
  newFile: (_, _) async => null,
);

Finder _box(int line) => find.byKey(Key('todo-box-$line'));
Finder _item(int line) => find.byKey(Key('todo-item-$line'));
final _done = find.byKey(const Key('todo-done'));
final _newTask = find.byKey(const Key('todo-new'));
final _edit = find.byKey(const Key('todo-edit'));

void main() {
  late Directory root;
  late String project;
  late String name;
  late String file;
  late TodoBook book;
  late WindowController window;

  setUp(() {
    root = Directory.systemTemp.createTempSync('todo_block_test');
    project = root.resolveSymbolicLinksSync();
    name = project.substring(project.lastIndexOf('/') + 1);
    file = '$project/todo.md';
    book = TodoBook(settle: const Duration(hours: 1), finder: findTodoAtOnce);
    window = WindowController(memory: ListMemory());
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  /// A case over the block; the book is closed at the end inside the case,
  /// its file work being real I/O.
  void blockTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      await closingTodoBook(tester, () => book, () => body(tester));
    }, variant: _macOS);
  }

  /// [withMenu]: under a side's slot for the ⋯, as the window puts it.
  Future<void> pumpBlock(
    WidgetTester tester, {
    bool withMenu = false,
    ConsoleLinks? links,
    bool namesProject = true,
    TrackerBook? tracker,
    FocusNode? keys,
    VoidCallback? onCloseCard,
    ValueNotifier<bool>? fold,
    TrackerShelf shelf = TrackerShelf.backlog,
    bool working = false,
    PanelTab? tab = PanelTab.todo,
  }) async {
    Widget plain() => working
        ? TrackerWorkingBlock(
            book: book,
            window: window,
            links: links,
            tracker: tracker,
            onCloseCard: onCloseCard,
          )
        : shelf == TrackerShelf.backlog
        ? TodoBlock(
            book: book,
            window: window,
            choose: _cancels,
            links: links,
            tracker: tracker,
            onCloseCard: onCloseCard,
          )
        : TrackerShelfPanelBlock(
            shelf: shelf,
            book: book,
            window: window,
            links: links,
            tracker: tracker,
            onCloseCard: onCloseCard,
          );
    // Under a fold of the side's, as the window gives every block one.
    Widget block() => fold == null
        ? plain()
        : ValueListenableBuilder(
            valueListenable: fold,
            builder: (context, folded, _) => BlockFold(
              folded: folded,
              onFold: ({required folded}) => fold.value = folded,
              child: plain(),
            ),
          );
    Widget around(Widget child) =>
        keys == null ? child : TodoNewTaskFocus(node: keys, child: child);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: BlockTab(
            tab: tab,
            child: BlockNamesProject(
              names: namesProject,
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 300,
                  // A side of the window: a list, as tall as its blocks.
                  child: around(
                    ListView(
                      shrinkWrap: true,
                      children: [
                        if (withMenu)
                          BlockMenuSlot(
                            button: const SizedBox.shrink(),
                            child: block(),
                          )
                        else
                          block(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// [text] as the project's task file, its console shown, the file read.
  Future<TodoDocument> shown(WidgetTester tester, String text) async {
    File(file).writeAsStringSync(text);
    window.setTodoFile(project, file);
    book.showProject(project);
    await pumpBlock(tester);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();
    return document;
  }

  /// `docs/backlog.md`, To Do: «Блок перестраивается на каждое изменение
  /// `WindowController`». A divider dragged changes the layout on every
  /// frame.
  blockTest('a change of the layout that is not the tasks\' builds nothing', (
    tester,
  ) async {
    await shown(tester, '## A\n- [ ] a\n- [x] done\n');
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);

    window.toggleTab(PanelTab.health, world: false);
    window.resize(WindowSide.right, 420, windowWidth: 3000);
    expect(tester.binding.hasScheduledFrame, isFalse);

    window.setTodoFolded(file, 'A', folded: true);
    expect(tester.binding.hasScheduledFrame, isTrue, reason: 'its fold');
    await tester.pumpAndSettle();
    expect(find.text('a'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    window.setTodoDoneOpen(!window.layout.todoDoneOpen);
    expect(tester.binding.hasScheduledFrame, isTrue, reason: '«Done»');
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    window.setTodoFile(project, null);
    expect(tester.binding.hasScheduledFrame, isTrue, reason: 'its file');
  });

  /// `docs/backlog.md`, To Do: «„Показать в Finder“ открывает папку,
  /// а не выделяет файл».
  blockTest('«Show in Finder» asks the Finder to select the task file', (
    tester,
  ) async {
    File(file).writeAsStringSync('- [ ] a\n');
    window.setTodoFile(project, file);
    book.showProject(project);
    final opener = NoLinkOpener();
    final links = ConsoleLinks(
      opener: opener,
      home: Directory.systemTemp.path,
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );
    await pumpBlock(tester, withMenu: true, links: links);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('todo-reveal')));
    await tester.pumpAndSettle();

    expect(opener.selected, [file]);
    expect(opener.asked, isEmpty, reason: 'its folder is not opened');
  });

  blockTest('«Change file…» ends in Cancel, back to the file, not in Close', (
    tester,
  ) async {
    File(file).writeAsStringSync('- [ ] a\n');
    window.setTodoFile(project, file);
    book.showProject(project);
    await pumpBlock(tester, withMenu: true);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();
    expect(find.text('a'), findsOneWidget);

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('todo-change-file')));
    await tester.pump();
    await settleTodoIo(tester, () => find.text('Cancel').evaluate().isNotEmpty);

    expect(find.text('a'), findsNothing, reason: 'the offer stands instead');
    expect(find.text('Close'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pump();

    expect(find.text('a'), findsOneWidget, reason: 'the rows are back');
    expect(window.layout.todoFiles[project], file);
  });

  /// The book again, with a git that says [said] of the task file — the
  /// case changes it — and has the project for the top of its checkout.
  Future<void> withGit(String Function() said) async {
    await book.dispose();
    book = TodoBook(
      settle: const Duration(hours: 1),
      finder: findTodoAtOnce,
      ignore: TodoIgnore(
        findGit: () => 'git',
        runner: (_) =>
            (arguments, {required folder}) async => ProcessResult(
              0,
              0,
              arguments.first == 'rev-parse' ? '$project\n\n' : said(),
              '',
            ),
      ),
    );
  }

  final ignoreOffer = find.text('todo.md is neither in git nor in .gitignore');

  /// `TODO.md` 2026-11-13: «предлагать занести TODO.md в gitignore».
  blockTest('a file git neither keeps nor ignores is offered to .gitignore', (
    tester,
  ) async {
    var said = '?? todo.md\n';
    await withGit(() => said);
    await shown(tester, '- a\n');
    await tester.pump();
    expect(ignoreOffer, findsOneWidget);
    expect(find.text('a'), findsOneWidget, reason: 'over the rows');

    said = '!! todo.md\n';
    await tester.tap(find.byKey(const Key('todo-ignore-add')));
    final ignored = File('$project/.gitignore');
    await settleTodoIo(tester, () => ignoreOffer.evaluate().isEmpty);
    await tester.pump();

    expect(ignored.readAsStringSync(), '/todo.md\n');
    expect(ignoreOffer, findsNothing);
  });

  blockTest("«Don't offer» takes the line away", (tester) async {
    await withGit(() => '?? todo.md\n');
    await shown(tester, '- a\n');
    await tester.pump();
    expect(ignoreOffer, findsOneWidget);

    await tester.tap(find.byKey(const Key('todo-ignore-dismiss')));
    await tester.pump();

    expect(ignoreOffer, findsNothing);
    expect(File('$project/.gitignore').existsSync(), isFalse);
  });

  for (final (said, does) in [('', 'keeps'), ('!! todo.md\n', 'ignores')]) {
    blockTest('a file git $does is offered nothing', (tester) async {
      await withGit(() => said);
      await shown(tester, '- a\n');
      await tester.pump();
      expect(find.text('a'), findsOneWidget);
      expect(find.byKey(const Key('todo-ignore-offer')), findsNothing);
    });
  }

  blockTest('the ⋯ puts the file in .gitignore while git does not keep it', (
    tester,
  ) async {
    var said = '?? todo.md\n';
    await withGit(() => said);
    File(file).writeAsStringSync('- a\n');
    window.setTodoFile(project, file);
    book.showProject(project);
    await pumpBlock(tester, withMenu: true);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byKey(const Key('todo-ignore-dismiss')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    said = '!! todo.md\n';
    await tester.tap(find.byKey(const Key('todo-ignore-file')));
    final ignored = File('$project/.gitignore');
    await settleTodoIo(tester, () => !book.ignore.untracked(file));
    await tester.pumpAndSettle();
    expect(ignored.readAsStringSync(), '/todo.md\n');

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('todo-ignore-file')), findsNothing);
  });

  /// The owner's word of 2026-10-30 of the triangle, «кнопка есть везде»,
  /// and of the block, «ToDo должен показывать только из открытой сессии».
  blockTest('a row sends its task to the open session, and with none the '
      'tasks are gone', (tester) async {
    final sent = <String>[];
    File(file).writeAsStringSync('- [ ] a\n');
    window.setTodoFile(project, file);
    book.showProject(
      project,
      send: (task, {required send, onDropped}) {
        sent.add(task);
        return true;
      },
    );
    await pumpBlock(tester);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('a')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('todo-send-0')));
    await tester.pump();
    expect(sent, ['A task from ${todoBaseName(file)}: a']);

    book.showProject(null);
    await tester.pump();
    expect(find.text('a'), findsNothing);
    expect(find.text('No session is open'), findsOneWidget);
  });

  blockTest('the heading names the project and counts the open items', (
    tester,
  ) async {
    final document = await shown(tester, '- [ ] a\n- [x] b\n- [ ] c\n');

    expect(find.text('To Do · $name · 2'), findsOneWidget);

    document.edit('- [ ] a\n- [x] b\n- [x] c\n');
    await tester.pump();
    expect(find.text('To Do · $name · 1'), findsOneWidget);
  });

  /// The owner's word of 2026-11-06: «название проекта в них указывать
  /// только, если блоки находятся в панели Системы, а не в панели Проекта».
  blockTest("by the project's console the heading leaves its name to it", (
    tester,
  ) async {
    File(file).writeAsStringSync('- [ ] a\n- [x] b\n- [ ] c\n');
    window.setTodoFile(project, file);
    book.showProject(project);
    await pumpBlock(tester, namesProject: false);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();

    expect(find.text('To Do · 2'), findsOneWidget);
    expect(find.textContaining(name), findsNothing);
  });

  blockTest('rows are the items, every heading small above its own', (
    tester,
  ) async {
    await shown(
      tester,
      '- [ ] first\n'
      '# Now\n'
      '- [ ] a\n'
      'some prose\n'
      '- [ ] b\n'
      '## Empty\n'
      '# Later\n'
      '  - [ ] c\n'
      '# Done only\n'
      '- [x] d\n',
    );

    // A section with no open task keeps its caption: a new one is seen.
    for (final text in [
      'first',
      'a',
      'b',
      'c',
      'Now',
      'Empty',
      'Later',
      'Done only',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('some prose'), findsNothing);
    expect(find.text('d'), findsNothing);

    final order = [
      for (final text in [
        'first',
        'Now',
        'a',
        'b',
        'Empty',
        'Later',
        'c',
        'Done only',
      ])
        tester.getTopLeft(find.text(text)).dy,
    ];
    for (var i = 1; i < order.length; i++) {
      expect(order[i], greaterThan(order[i - 1]), reason: '$i');
    }
    final heading = tester.widget<Text>(find.text('Now'));
    final item = tester.widget<Text>(find.text('a'));
    expect(
      heading.style!.fontSize!,
      lessThan(item.style!.fontSize!),
      reason: 'a small caption',
    );
    expect(item.maxLines, isNull, reason: 'the words whole');
  });

  blockTest('the box toggles the item in the shared document', (tester) async {
    final document = await shown(tester, '- [ ] a\n- [ ] b\n');

    await tester.tap(_box(1));
    await tester.pump();
    expect(document.text, '- [ ] a\n- [x] b\n');
    expect(identical(book.open(file), document), isTrue);
    expect(find.text('To Do · $name · 1'), findsOneWidget);

    await runTodoIo(tester, document.flush);
    expect(File(file).readAsStringSync(), '- [ ] a\n- [x] b\n');
    expect(_edit, findsNothing, reason: 'the box is not the words');
  });

  blockTest('done items fold under Done (N), folded at first', (tester) async {
    final document = await shown(tester, '- [ ] a\n- [x] b\n- [X] c\n');

    expect(find.text('Done (2)'), findsOneWidget);
    expect(find.text('b'), findsNothing);
    expect(window.layout.todoDoneOpen, isFalse);

    await tester.tap(_done);
    await tester.pump();
    expect(window.layout.todoDoneOpen, isTrue);
    expect(find.text('b'), findsOneWidget);
    expect(find.text('c'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('b')).dy,
      greaterThan(tester.getTopLeft(_done).dy),
    );

    // A done item opens again from under the fold, a plain list item.
    await tester.tap(_box(2));
    await tester.pump();
    expect(document.text, '- [ ] a\n- [x] b\n- c\n');
    expect(find.text('Done (1)'), findsOneWidget);

    await tester.tap(_done);
    await tester.pump();
    expect(window.layout.todoDoneOpen, isFalse);
    expect(find.text('b'), findsNothing);
  });

  blockTest('a move note coming and going keeps what is typed in New task '
      'and its keys', (tester) async {
    await shown(tester, '- [ ] a\n');
    await tester.tap(_newTask);
    await tester.enterText(_newTask, 'b');
    await tester.pump();

    // A move refused at once: a file that is not there.
    unawaited(
      book.move(
        project: project,
        from: '$project/gone.md',
        kept: const {},
        onWritten: (_) {},
      ),
    );
    await tester.pump();
    expect(book.moveNote(project), isNotNull);
    var field = tester.widget<TextField>(_newTask);
    expect(field.controller!.text, 'b');
    expect(field.focusNode!.hasFocus, isTrue, reason: 'the note came');

    book.forgetMoveNote(project);
    await tester.pump();
    field = tester.widget<TextField>(_newTask);
    expect(field.controller!.text, 'b');
    expect(field.focusNode!.hasFocus, isTrue, reason: 'the note went');
  });

  /// Ruling 14 of `docs/records/2026-11-06-right-panel-tabs-design.md`:
  /// the note is seen once the block drew it, and goes when the block stops
  /// drawing it, as it went with the console's panel hidden.
  blockTest('a move note drawn goes once the block stops drawing it, and '
      'stays while the block is built again', (tester) async {
    Future<void> refused() async {
      unawaited(
        book.move(
          project: project,
          from: '$project/gone.md',
          kept: const {},
          onWritten: (_) {},
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('todo-move-note')), findsOneWidget);
    }

    await shown(tester, '- [ ] a\n');
    await refused();

    // Built again, by the layout and by the tree: the note stays.
    window.setTodoDoneOpen(true);
    await pumpBlock(tester);
    await tester.pump();
    expect(book.moveNote(project), isNotNull);
    expect(find.byKey(const Key('todo-move-note')), findsOneWidget);

    // Another project in the centre: the one drawn is seen.
    book.showProject('/elsewhere');
    await tester.pump();
    await tester.pump();
    expect(book.moveNote(project), isNull);

    book.showProject(project);
    await tester.pump();
    await refused();

    // The block gone, as with another tab or the panel folded.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(book.moveNote(project), isNull);
  });

  /// A note the block never drew is not seen by its going.
  blockTest('a move note of a project the block does not show stays', (
    tester,
  ) async {
    await shown(tester, '- [ ] a\n');
    book.showProject('/elsewhere');
    await tester.pump();
    unawaited(
      book.move(
        project: project,
        from: '$project/gone.md',
        kept: const {},
        onWritten: (_) {},
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(book.moveNote(project), isNotNull);
  });

  blockTest('after a conflict button the rows take the keys again', (
    tester,
  ) async {
    bool keysInRows() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TodoRows>() !=
        null;
    final document = await shown(tester, '- [ ] a\n');
    for (final (button, theirs, kept) in [
      ('Keep mine', '- [ ] theirs\n', '- [ ] mine\n'),
      ('Take the file', '- [ ] theirs 2\n', '- [ ] theirs 2\n'),
    ]) {
      await tester.tap(_newTask);
      await tester.pump();
      expect(keysInRows(), isTrue, reason: 'before $button');
      document.edit('- [ ] mine\n');
      await runTodoIo(tester, () async {
        File(file).writeAsStringSync(theirs);
        await document.flush();
      });
      await tester.pump();
      // The conflict closes the field: the rows take no press in it.
      expect(document.state, isA<TodoConflict>(), reason: button);
      expect(_newTask, findsNothing, reason: button);

      await tester.tap(find.text(button));
      await tester.pump();
      expect(document.state, isA<TodoReady>(), reason: button);
      expect(document.text, kept, reason: button);

      await tester.tap(_newTask);
      await tester.pump();
      expect(keysInRows(), isTrue, reason: 'after $button');
      await tester.enterText(_newTask, 'next');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(document.text, '$kept- next\n', reason: button);
      await runTodoIo(tester, document.flush);
    }
  });

  blockTest('New task appends to the end of the file', (tester) async {
    final document = await shown(tester, '- [ ] a');

    await tester.tap(_newTask);
    await tester.enterText(_newTask, 'b');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(document.text, '- [ ] a\n- b\n');
    expect(find.text('b'), findsOneWidget);
    final field = tester.widget<TextField>(_newTask);
    expect(field.controller!.text, isEmpty);
    expect(field.focusNode!.hasFocus, isTrue, reason: 'for the next one');

    await tester.enterText(_newTask, '   ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(document.text, '- [ ] a\n- b\n', reason: 'nothing typed');
  });

  blockTest('a press on the words edits them in the row', (tester) async {
    final document = await shown(tester, '# Now\n- [ ] a\n- [ ] b\n');

    await tester.tap(_item(2));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<TextField>(_edit).controller!.text, 'b');
    expect(tester.widget<TextField>(_edit).focusNode!.hasFocus, isTrue);

    await tester.enterText(_edit, 'bee');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(document.text, '# Now\n- [ ] a\n- [ ] bee\n');
    expect(_edit, findsNothing);
  });

  blockTest('a task shows its comment under its words', (tester) async {
    await shown(tester, '- [ ] a\n\n  why\n\n  how\n- [ ] b\n');

    final note = find.byKey(const Key('todo-note-0'));
    expect(note, findsOneWidget);
    expect(find.text('why\nhow'), findsOneWidget);
    final why = todoNoteParagraph(tester, 0, 'why');
    final how = todoNoteParagraph(tester, 0, 'how');
    expect(why.top, greaterThan(tester.getTopLeft(find.text('a')).dy));
    expect(how.top, greaterThan(why.bottom));
    expect(tester.getTopLeft(find.text('b')).dy, greaterThan(how.top));
  });

  blockTest('no session open, a declined project, no tasks — one line', (
    tester,
  ) async {
    await pumpBlock(tester);
    expect(find.text('To Do'), findsOneWidget);
    expect(find.text('No session is open'), findsOneWidget);
    expect(_newTask, findsNothing);

    window.setTodoFile(project, null);
    book.showProject(project);
    await tester.pump();
    expect(find.text('To Do · $name'), findsOneWidget);
    expect(find.text('$name keeps no tasks'), findsOneWidget);
    expect(_newTask, findsNothing);
    expect(find.text('Choose file…'), findsNothing);

    File(file).writeAsStringSync('# Plans\nprose\n');
    window.setTodoFile(project, file);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();
    expect(find.text('No tasks'), findsOneWidget);
    expect(find.text('Plans'), findsOneWidget, reason: 'a section to fill');
    expect(_newTask, findsOneWidget, reason: 'the first task goes here');
  });

  blockTest('a project with no choice shows the offer', (tester) async {
    File(file).writeAsStringSync('- [ ] a\n');
    book.showProject(project);
    await pumpBlock(tester);

    expect(find.text('Found todo.md. Keep the tasks in it?'), findsOneWidget);
    expect(find.text('Choose file…'), findsOneWidget);
    expect(_newTask, findsNothing);

    await tester.tap(find.text('Take'));
    await tester.pump();
    expect(window.layout.todoFiles, {project: file});
    await settleTodoIo(tester, () => find.text('a').evaluate().isNotEmpty);
    expect(find.text('a'), findsOneWidget);
    expect(find.text('Take'), findsNothing);
  });

  blockTest('a move from the block says what it left behind', (tester) async {
    final docs = Directory('$project/docs')..createSync();
    final from = File('${docs.path}/tasks.md')..writeAsStringSync('- a\n');
    Process.runSync('chmod', ['555', docs.path]);
    addTearDown(() => Process.runSync('chmod', ['755', docs.path]));
    book.showProject(project);
    await pumpBlock(tester);

    await tester.tap(find.text('Move to TODO.md'));
    const says =
        'Moved to TODO.md, but docs/tasks.md could not be deleted: both files '
        'are there now';
    await settleTodoIo(tester, () => find.text(says).evaluate().isNotEmpty);

    expect(find.text(says), findsOneWidget);
    expect(window.layout.todoFiles, {project: '$project/TODO.md'});
    expect(from.readAsStringSync(), '- a\n');
    await settleTodoIo(tester, () => find.text('a').evaluate().isNotEmpty);
    expect(
      tester.getTopLeft(find.text(says)).dy,
      lessThan(tester.getTopLeft(find.text('a')).dy),
    );

    book.forgetMoveNote(project);
    await tester.pump();
    expect(find.text(says), findsNothing);
  });

  blockTest('a stale Move press in the block says why nothing moved', (
    tester,
  ) async {
    final docs = Directory('$project/docs')..createSync();
    File('${docs.path}/tasks.md').writeAsStringSync('- a\n');
    book.showProject(project);
    await pumpBlock(tester);
    // TODO.md comes after the offer was read.
    File('$project/TODO.md').writeAsStringSync('- [ ] b\n');

    await tester.tap(find.text('Move to TODO.md'));
    await tester.pump();

    expect(
      find.text('docs/tasks.md was not moved: TODO.md is there already'),
      findsOneWidget,
    );
    expect(File('${docs.path}/tasks.md').readAsStringSync(), '- a\n');
  });

  blockTest('a file gone shows the offer under its notice', (tester) async {
    final document = await shown(tester, '- [ ] a\n');
    File(file).deleteSync();
    await settleTodoIo(tester, () => document.state is TodoMissing);
    await tester.pump();

    expect(find.text('File not found: $file'), findsOneWidget);
    expect(find.text('Choose file…'), findsOneWidget);
    expect(_newTask, findsNothing);
  });

  blockTest('the block follows the console shown', (tester) async {
    await shown(tester, '- [ ] a\n');
    final other = Directory('$project/other')..createSync();
    window.setTodoFile(other.path, null);

    book.showProject(other.path);
    await tester.pump();
    expect(find.text('other keeps no tasks'), findsOneWidget);
    expect(find.text('a'), findsNothing);

    book.showProject(project);
    await tester.pump();
    expect(find.text('a'), findsOneWidget);
  });

  /// The owner's word of 2026-11-01: «черновик не надо делать - сохраняй
  /// сразу при выходе». What is typed for one project goes to its file, not
  /// over to the next.
  blockTest('New task typed for a project goes to its file on a switch', (
    tester,
  ) async {
    final document = await shown(tester, '- [ ] a\n');
    final other = Directory('$project/other')..createSync();
    final otherFile = '${other.path}/todo.md';
    File(otherFile).writeAsStringSync('- [ ] z\n');
    window.setTodoFile(other.path, otherFile);
    final otherDocument = (await tester.runAsync(
      () async => book.open(otherFile),
    ))!;
    await tester.tap(_newTask);
    await tester.enterText(_newTask, 'b');

    book.showProject(other.path);
    await tester.pump();
    await settleTodoIo(tester, () => otherDocument.state is TodoReady);
    await tester.pump();
    await tester.pump();
    expect(tester.widget<TextField>(_newTask).controller!.text, isEmpty);
    expect(document.text, '- [ ] a\n- b\n');

    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(otherDocument.text, '- [ ] z\n');
  });

  /// The owner's word of 2026-11-01: «записал новую задачу, ткнул в другом
  /// месте, но, кажется, она так и осталась висеть несохранённой».
  blockTest('New task left for another place is added', (tester) async {
    final document = await shown(tester, '- [ ] a\n');
    await tester.tap(_newTask);
    await tester.enterText(_newTask, 'b');
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    expect(document.text, '- [ ] a\n- b\n');
    expect(tester.widget<TextField>(_newTask).controller!.text, isEmpty);
  });

  /// As Cmd-Q lets the keys go ([SaqlumeWindow], `beforeQuit`): the task is
  /// in the document two microtasks on, before the files are written.
  blockTest('New task is in the file as soon as the keys are let go', (
    tester,
  ) async {
    final document = await shown(tester, '- [ ] a\n');
    await tester.tap(_newTask);
    await tester.enterText(_newTask, 'b');
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.value();
    await Future<void>.value();
    expect(document.text, '- [ ] a\n- b\n');
  });

  blockTest('New task goes to the file as the rows go', (tester) async {
    final document = await shown(tester, '- [ ] a\n');
    await tester.tap(_newTask);
    await tester.enterText(_newTask, 'b');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(document.text, '- [ ] a\n- b\n');

    await pumpBlock(tester);
    await tester.pump();
    expect(tester.widget<TextField>(_newTask).controller!.text, isEmpty);
  });

  blockTest(
    'a plain list taken from the block is its tasks, ticked by a box put in',
    (tester) async {
      File(file).writeAsStringSync('- a\n- b\n');
      book.showProject(project);
      await pumpBlock(tester);

      await tester.tap(find.text('Take'));
      await tester.pump();
      await settleTodoIo(tester, () => find.text('a').evaluate().isNotEmpty);
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      expect(find.text('No tasks'), findsNothing);
      final document = book.open(file);
      expect(document.text, '- a\n- b\n', reason: 'taken as it is');

      // The owner's word of 2026-11-13: «при отметке добавлять [x]. при
      // удалении отметки возвращать к обычному списку».
      await tester.tap(_box(1));
      await tester.pump();
      expect(document.text, '- a\n- [x] b\n');
      await tester.tap(_done);
      await tester.pump();
      await tester.tap(_box(1));
      await tester.pump();
      expect(document.text, '- a\n- b\n');
    },
  );

  blockTest('a box pressed over a newer text finds its item again', (
    tester,
  ) async {
    final document = await shown(tester, '- [ ] a\n- [ ] b\n');

    // The text changes and the block is not built again before the press.
    document.edit('- [ ] aaaa\n- [ ] b\n');
    await tester.tap(_box(1));
    expect(document.text, '- [ ] aaaa\n- [x] b\n', reason: 'b, at its line');
    await tester.pump();

    document.edit('- [x] b\n');
    await tester.tap(_box(0));
    expect(document.text, '- [x] b\n', reason: 'aaaa is gone: nothing');
  });

  blockTest('New task keeps what is typed when the file went', (tester) async {
    File(file).writeAsStringSync('- [ ] a\n');
    window.setTodoFile(project, file);
    book.showProject(project);
    // Opened on the real loop, so that it hears the file go between frames.
    final document = (await tester.runAsync(() async => book.open(file)))!;
    await pumpBlock(tester);
    await settleTodoIo(tester, () => document.state is TodoReady);
    await tester.pump();
    await tester.tap(_newTask);
    await tester.enterText(_newTask, 'b');

    File(file).deleteSync();
    // On the real loop alone: the field must still stand when the action
    // comes, as it does between frames. As long as [settleTodoIo] waits,
    // the folder's event coming late under load (tasks 178 and 180).
    await tester.runAsync(() async {
      final watch = Stopwatch()..start();
      while (document.state is! TodoMissing &&
          watch.elapsed < settleTodoIoFor) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(document.state, isA<TodoMissing>());
    await tester.testTextInput.receiveAction(TextInputAction.done);

    expect(tester.widget<TextField>(_newTask).controller!.text, 'b');
  });

  blockTest(
    'in a conflict the boxes take no press and the choice stands over the rows',
    (tester) async {
      final document = await shown(tester, '- [ ] a\n- [ ] b\n');
      document.edit('- [ ] mine\n- [ ] b\n');
      File(file).writeAsStringSync('- [ ] theirs\n- [ ] b\n');
      await runTodoIo(tester, document.flush);
      await tester.pump();
      expect(document.state, isA<TodoConflict>());

      expect(find.text('mine'), findsOneWidget, reason: 'the rows stay');
      await tester.tap(_box(1));
      await tester.pump();
      expect(document.text, '- [ ] mine\n- [ ] b\n');
      await tester.tap(_item(1));
      await tester.pump();
      expect(_edit, findsNothing, reason: 'nor do the words');
      expect(_newTask, findsNothing);
      // The choice stands over the rows, as it stood in the console's pane.
      expect(find.byType(TodoConflictBar), findsOneWidget);
      expect(
        find.text(
          'The file changed outside: choose in the To Do by the console',
        ),
        findsNothing,
      );
    },
  );

  /// [controller] connected to its helper: the connection is made on real
  /// time, which the fake clock does not run.
  Future<void> connectTo(WidgetTester tester, AppController controller) =>
      tester.runAsync(() async {
        await controller.start();
        await pumpEventQueue();
      });

  /// The links of a console whose tabs open into [tabs].
  ConsoleLinks tabLinks(List<String> tabs) =>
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
        // A row pressed: as a press on an item, the holding session's
        // Conversation first (task 238); its link `#N` shows its tab at once.
        ..pressItem = ((project, number, {by}) =>
            tabs.add(trackerTabPath(project, number)))
        ..trackerItem = (project, number) =>
            tabs.add('link ${trackerTabPath(project, number)}');

  /// A tracker book over a helper that lists [items] for [main], connected
  /// unless told otherwise; the controller is handed back to start later.
  Future<(AppController, TrackerBook, FakeHelper)> trackerOf(
    WidgetTester tester,
    String main, {
    List<Map<String, Object?>> items = const [],
    List<Map<String, Object?>> archived = const [],
    bool connect = true,
    String? git,
    Map<String, Object?>? workflow,
  }) async {
    final helper = FakeHelper();
    final list = {
      'project': main,
      'exists': true,
      'revision': 1,
      'git': ?git,
      'workflow': ?workflow,
      'items': items,
      'aliases': <String, Object?>{},
      'notes': null,
      if (archived.isNotEmpty)
        'archive': {
          'version': 'v1',
          'writable': true,
          'epics': <String, Object?>{},
        },
    };
    helper
      ..reply('tracker_list', list)
      ..reply('tracker_change', list)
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
    if (connect) await connectTo(tester, controller);
    return (controller, tracker, helper);
  }

  Map<String, Object?> task(
    int number,
    String title, {
    String status = 'open',
    String? closed,
    String? type,
    List<String>? tags,
    Map<String, String>? fields,
  }) => {
    'number': number,
    'folder': '$number',
    'is_epic': false,
    'epic': null,
    'title': title,
    'status': status,
    'order': number * 1024,
    'created': '2026-11-19 10:00',
    'closed': closed,
    'entries': 0,
    'images': 0,
    'header_broken': false,
    'duplicate': false,
    'type': ?type,
    'tags': ?tags,
    'fields': ?fields,
  };

  /// A task done in the archive's index, as the helper answers it.
  Map<String, Object?> archivedTask(int number, {List<String>? tags}) => {
    'number': number,
    'kind': 'task',
    'status': 'done',
    'title': 'Old $number',
    'epic': null,
    'path': '$number-old',
    'created': '2026-11-01T10:00:00+05:00',
    'closed': '2026-11-30T14:02:11+05:00',
    'commit': 'abc1234',
    'type': 'feature',
    'tags': ?tags,
  };

  blockTest('a project with .tracker shows tracker rows, without it the file '
      'rows', (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final other = '$project/other';
    Directory('$other/.git').createSync(recursive: true);
    File('$other/todo.md').writeAsStringSync('- [ ] from the file\n');
    window.setTodoFile(other, '$other/todo.md');
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'From the tracker'), task(2, 'Another')],
    );

    book.showProject(project);
    await pumpBlock(tester, tracker: tracker);
    await tester.pumpAndSettle();
    expect(find.byType(TrackerRows), findsOneWidget);
    expect(find.textContaining('From'), findsOneWidget);
    expect(
      find.text(
        lookupAppLocalizations(const Locale('en'))
            .trackerShelfBlockProjectCount('backlog', name, 2),
      ),
      findsOneWidget,
      reason: 'the heading names the tracker and counts its open tasks',
    );

    book.showProject(other);
    await tester.pump();
    final document = book.open('$other/todo.md');
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();
    expect(find.byType(TrackerRows), findsNothing);
    expect(find.byType(TodoRows), findsOneWidget);
    expect(find.text('from the file'), findsOneWidget);
  });

  // «убери из меню бэклога "Показать в Finder"», the workflow is In
  // progress's, and «"Удалить трекер" перенеси в Инструменты» (the owner,
  // task 125): the window's case «Tools deletes the tracker of the project
  // shown».
  blockTest("the backlog's ⋯ over a tracker has no Finder, workflow or "
      'delete', (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'From the tracker')],
    );
    final links = ConsoleLinks(
      opener: NoLinkOpener(),
      home: Directory.systemTemp.path,
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );
    book.showProject(project);
    await pumpBlock(tester, withMenu: true, links: links, tracker: tracker);
    await tester.pumpAndSettle();
    expect(find.byType(TrackerRows), findsOneWidget);

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('todo-reveal')), findsNothing);
    expect(find.byKey(const Key('todo-tracker-workflow')), findsNothing);
    expect(find.byKey(const Key('todo-remove-tracker')), findsNothing);
  });

  blockTest('tracker without helper says it needs the helper', (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (controller, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'Waits for the helper')],
      connect: false,
    );

    book.showProject(project);
    await pumpBlock(tester, tracker: tracker);
    final words = lookupAppLocalizations(const Locale('en'));
    expect(find.text(words.todoTrackerNeedsHelper), findsOneWidget);
    expect(find.byType(TrackerRows), findsNothing);

    await connectTo(tester, controller);
    await tester.pumpAndSettle();
    expect(find.text(words.todoTrackerNeedsHelper), findsNothing);
    expect(find.textContaining('Waits'), findsOneWidget);
  });

  blockTest('a console in a worktree shows the main copy\'s tracker', (
    tester,
  ) async {
    Directory('$project/.git/worktrees/x').createSync(recursive: true);
    File('$project/.git/worktrees/x/commondir').writeAsStringSync('../..\n');
    Directory('$project/.tracker').createSync();
    final worktree = '$project/.claude/worktrees/x';
    Directory(worktree).createSync(recursive: true);
    File('$worktree/.git')
        .writeAsStringSync('gitdir: $project/.git/worktrees/x\n');
    final (_, tracker, helper) = await trackerOf(
      tester,
      project,
      items: [task(1, 'In the main copy')],
    );

    final tabs = <String>[];
    book.showProject(worktree);
    await pumpBlock(tester, tracker: tracker, links: tabLinks(tabs));
    await tester.pumpAndSettle();

    expect(find.textContaining('In the'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    expect(tabs, ['tracker-new:$project#d1'], reason: "the main copy's");
    final asked = {
      for (final request in helper.requests)
        if (request.type.startsWith('tracker_')) request.payload['project'],
    };
    expect(asked, {project});
    expect(Directory('$worktree/.tracker').existsSync(), isFalse);
  });

  /// The kinds of the changes the helper was asked for, in order.
  List<String> changesAsked(FakeHelper helper) => [
    for (final request in helper.requests)
      if (request.type == 'tracker_change')
        (request.payload['change']! as Map)['kind']! as String,
  ];

  /// [project] with a tracker of [items], its console shown, the block
  /// pumped over it and its rows read.
  Future<FakeHelper> trackerShown(
    WidgetTester tester,
    List<Map<String, Object?>> items, {
    bool withMenu = false,
    ConsoleLinks? links,
    String? git,
    List<Map<String, Object?>> archived = const [],
    TrackerShelf shelf = TrackerShelf.backlog,
    Map<String, Object?>? workflow,
    ValueNotifier<bool>? fold,
  }) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (_, tracker, helper) = await trackerOf(
      tester,
      project,
      items: items,
      archived: archived,
      git: git,
      workflow: workflow,
    );
    book.showProject(project);
    await pumpBlock(
      tester,
      withMenu: withMenu,
      links: links,
      tracker: tracker,
      shelf: shelf,
      fold: fold,
    );
    await tester.pumpAndSettle();
    return helper;
  }

  // «Панель» of `docs/records/2026-11-30-tracker-archive-design.md`: the
  // panel shows only open work. A closed task not yet archived stands with
  // the archive, which the usual filter leaves out (task 82).
  blockTest('the header has no closed switch', (tester) async {
    await trackerShown(tester, [
      task(1, 'Still open'),
      task(2, 'Done one', status: 'done', closed: '2026-11-20 10:00'),
    ], links: tabLinks([]));
    final words = lookupAppLocalizations(const Locale('en'));
    expect(
      find.text(words.trackerShelfBlockProjectCount('backlog', name, 1)),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tracker-closed-toggle')), findsNothing);
    expect(find.byKey(const Key('tracker-add')), findsOneWidget);
    expect(
      find.textContaining('Done one'),
      findsNothing,
      reason: 'a closed one stands with the archive',
    );
  });

  blockTest('plus opens a new task tab', (tester) async {
    final tabs = <String>[];
    final helper = await trackerShown(tester, [
      task(1, 'Already here'),
    ], links: tabLinks(tabs));

    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    expect(tabs, [
      'tracker-new:$project#d1',
      'tracker-new:$project#d2',
    ], reason: 'a new draft each press');
    expect(find.byKey(const ValueKey('tracker-new')), findsNothing);
    expect(changesAsked(helper), isEmpty);

    // The «+» of an epic's card: the same tab, in the epic.
    tester.widget<TrackerRows>(find.byType(TrackerRows)).onAdd!(7);
    expect(tabs.last, 'tracker-new:$project#d3@7');
  });

  // «Блоки вкладки» of
  // `docs/records/2026-12-05-tracker-tab-rework-design.md`.
  group('the Deferred and the Archive (task 125)', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    Finder key(String key) => find.byKey(ValueKey(key));
    TrackerBook bookOf(WidgetTester tester) =>
        tester.widget<TrackerRows>(find.byType(TrackerRows)).book;
    final items = [
      task(1, 'Open one'),
      task(2, 'At work', status: 'working'),
      task(3, 'Put off', status: 'deferred'),
      task(4, 'Later', status: 'deferred'),
      task(5, 'Closed', status: 'done', closed: '2026-11-20 10:00'),
    ];
    final archived = [archivedTask(6), archivedTask(5)];

    blockTest('each block names itself and counts its tasks', (tester) async {
      await trackerShown(tester, items, links: tabLinks([]));
      expect(
        find.text(en.trackerShelfBlockProjectCount('backlog', name, 1)),
        findsOneWidget,
        reason: 'the open one only',
      );
      expect(find.text('Open one'), findsOneWidget);
      expect(find.text('At work'), findsNothing, reason: 'In progress has it');

      await trackerShown(
        tester,
        items,
        links: tabLinks([]),
        shelf: TrackerShelf.deferred,
      );
      expect(
        find.text(en.trackerShelfBlockProjectCount('deferred', name, 2)),
        findsOneWidget,
      );
      expect(find.text('Put off'), findsOneWidget);
      expect(find.text('Open one'), findsNothing);

      await trackerShown(
        tester,
        items,
        links: tabLinks([]),
        archived: archived,
        shelf: TrackerShelf.archive,
      );
      expect(
        find.text(en.trackerShelfBlockProjectCount('archive', name, 2)),
        findsOneWidget,
        reason: 'the closed one and the archived one, each number once',
      );
      expect(
        tester.getTopLeft(find.text('Old 6')).dy,
        lessThan(tester.getTopLeft(find.text('Closed')).dy),
        reason: 'the greater number first',
      );
      expect(
        (
          ru.trackerShelfBlock('backlog'),
          ru.trackerShelfBlock('deferred'),
          ru.trackerShelfBlock('archive'),
        ),
        ('Бэклог', 'Отложенные', 'Архив'),
      );
      expect(
        (
          en.trackerShelfBlock('backlog'),
          en.trackerShelfBlock('deferred'),
          en.trackerShelfBlock('archive'),
        ),
        ('Backlog', 'Deferred', 'Archive'),
      );
    });

    blockTest('+ of the Deferred opens a deferred task, the Archive has none', (
      tester,
    ) async {
      final tabs = <String>[];
      await trackerShown(
        tester,
        items,
        links: tabLinks(tabs),
        shelf: TrackerShelf.deferred,
      );
      await tester.tap(key('tracker-add@deferred'));
      await tester.pumpAndSettle();
      expect(tabs, ['tracker-new:$project#d1']);
      expect(bookOf(tester).newDraft(tabs.single)?.deferred, isTrue);

      await trackerShown(
        tester,
        items,
        links: tabLinks(tabs),
        shelf: TrackerShelf.archive,
      );
      expect(find.byKey(const ValueKey('tracker-add@archive')), findsNothing);
      expect(key('tracker-filter@archive'), findsOneWidget);
    });

    // «при переезде на другую вкладку - Архив задач» (the owner, task 522).
    blockTest('the Archive out of the To Do tab says whose it is', (
      tester,
    ) async {
      await trackerShown(
        tester,
        items,
        archived: archived,
        shelf: TrackerShelf.archive,
      );
      final tracker = bookOf(tester);
      for (final (tab, name) in [
        (PanelTab.todo, 'Archive · 2'),
        (PanelTab.routines, 'Task Archive · 2'),
        (null, 'Task Archive · 2'),
      ]) {
        await pumpBlock(
          tester,
          tracker: tracker,
          shelf: TrackerShelf.archive,
          tab: tab,
          namesProject: false,
        );
        await tester.pumpAndSettle();
        expect(find.text(name), findsOneWidget, reason: '$tab');
      }
      expect(ru.trackerShelfBlock('archiveAway'), 'Архив задач');
    });

    blockTest('without a session, a helper or a tracker a block says so as '
        'In progress does', (tester) async {
      final (_, tracker, _) = await trackerOf(tester, project, items: []);
      await pumpBlock(tester, tracker: tracker, shelf: TrackerShelf.archive);
      expect(find.text(en.todoBlockNoConsole), findsOneWidget);
      expect(find.text(en.trackerShelfBlock('archive')), findsOneWidget);

      book.showProject(project);
      await tester.pumpAndSettle();
      expect(find.text(en.trackerWorkingNoTracker), findsOneWidget);

      Directory('$project/.tracker').createSync();
      await pumpBlock(tester, shelf: TrackerShelf.deferred);
      expect(find.text(en.todoTrackerNeedsHelper), findsOneWidget);
    });
  });

  blockTest('the menu opens a new epic', (tester) async {
    final tabs = <String>[];
    await trackerShown(
      tester,
      [task(1, 'Loose')],
      withMenu: true,
      links: tabLinks(tabs),
    );
    final words = lookupAppLocalizations(const Locale('en'));

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    expect(find.text(words.todoTrackerNewEpic), findsOneWidget);
    expect(words.todoTrackerNewEpic, 'New epic');
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(ru.todoTrackerNewEpic, 'Новый эпик');
    expect(find.byKey(const Key('todo-keep-history')), findsNothing);
    await tester.tap(find.byKey(const Key('todo-new-epic')));
    await tester.pumpAndSettle();
    expect(tabs, ['tracker-new:$project#d1@epic']);
    expect(find.byKey(const ValueKey('tracker-new-epic')), findsNothing);
  });

  // A new task carries no tag: rows narrowed to one would not show it, so
  // «+», an epic's «+» and «New epic» show the whole tracker again as they
  // open the tab.
  blockTest('a new task or epic shows the whole tracker', (tester) async {
    final tabs = <String>[];
    await trackerShown(
      tester,
      [task(1, 'Loose')],
      withMenu: true,
      links: tabLinks(tabs),
    );
    final rows = tester.widget<TrackerRows>(find.byType(TrackerRows));
    final tracker = rows.book;

    Future<void> narrowed() async {
      tracker.setTags(project, {'db'});
      await tester.pumpAndSettle();
      expect(tracker.tags(project), {'db'});
    }

    await narrowed();
    await tester.tap(find.byKey(const Key('tracker-add')));
    await tester.pumpAndSettle();
    expect(tracker.tags(project), isEmpty, reason: '«+»');
    expect(tabs.last, 'tracker-new:$project#d1');

    await narrowed();
    tester.widget<TrackerRows>(find.byType(TrackerRows)).onAdd!(7);
    await tester.pumpAndSettle();
    expect(tracker.tags(project), isEmpty, reason: "an epic's «+»");

    await narrowed();
    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('todo-new-epic')));
    await tester.pumpAndSettle();
    expect(tracker.tags(project), isEmpty, reason: '«New epic»');
    expect(tabs.last, 'tracker-new:$project#d3@epic');
  });

  blockTest('without tabs nothing new is offered', (tester) async {
    await trackerShown(tester, [task(1, 'Loose')], withMenu: true);
    final words = lookupAppLocalizations(const Locale('en'));

    expect(find.byKey(const Key('tracker-add')), findsNothing);
    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    expect(find.text(words.todoTrackerRemove), findsNothing);
    expect(find.byKey(const Key('todo-new-epic')), findsNothing);
    expect(find.byKey(const Key('todo-archive')), findsNothing);
  });

  blockTest('missing git shows how to install it', (tester) async {
    await trackerShown(tester, [task(1, 'Hidden')], git: 'missing');
    final words = lookupAppLocalizations(const Locale('en'));

    expect(find.text(words.trackerGitMissing), findsOneWidget);
    expect(
      words.trackerGitMissing,
      "The tracker needs git. Install Apple's developer tools "
      '(xcode-select --install) or git from Homebrew.',
    );
    expect(
      lookupAppLocalizations(const Locale('ru')).trackerGitMissing,
      'Трекеру нужен git. Поставь инструменты разработчика Apple '
      '(xcode-select --install) или git из Homebrew.',
    );
    expect(find.textContaining('Hidden'), findsNothing, reason: 'no list');
    expect(find.byKey(const Key('tracker-add')), findsNothing);
    expect(find.byKey(const Key('tracker-untrack')), findsNothing);
  });

  blockTest("tracker in the project's git offers to untrack", (tester) async {
    final ran = <(List<String>, String)>[];
    await book.dispose();
    book = TodoBook(
      settle: const Duration(hours: 1),
      finder: findTodoAtOnce,
      ignore: TodoIgnore(
        findGit: () => 'git',
        runner: (_) => (arguments, {required folder}) async {
          ran.add((arguments, folder));
          // Tracked by the project: git offers nothing to ignore.
          return ProcessResult(0, 0, '', '');
        },
      ),
    );
    File('$project/.gitignore').writeAsStringSync('build/\n');
    final helper = await trackerShown(tester, [
      task(1, 'Hidden'),
    ], git: 'in_project_git');
    final words = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));

    expect(find.text(words.trackerInProjectGit), findsOneWidget);
    expect(
      words.trackerInProjectGit,
      "The .tracker folder is tracked by the project's git, and the tracker "
      "keeps its own history. Untrack it in the project's git.",
    );
    expect(
      ru.trackerInProjectGit,
      'Папка .tracker лежит в git проекта, а трекер ведёт свою историю. '
      'Сними её с учёта в git проекта.',
    );
    expect(words.trackerUntrack, 'Untrack');
    expect(ru.trackerUntrack, 'Снять с учёта');
    expect(find.textContaining('Hidden'), findsNothing, reason: 'no list');
    expect(find.byKey(const Key('tracker-add')), findsNothing);
    int listed() => helper.requests
        .where((request) => request.type == 'tracker_list')
        .length;
    final before = listed();

    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await settleTodoIo(tester, () => listed() > before);
    await tester.pumpAndSettle();

    final untrack = ['rm', '-r', '--cached', '-q', '.tracker'];
    expect(
      ran.where((run) => listEquals(run.$1, untrack) && run.$2 == project),
      hasLength(1),
    );
    const ignored = 'build/\n.tracker/\n';
    expect(File('$project/.gitignore').readAsStringSync(), ignored);

    // Pressed again, the line is not written twice.
    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await settleTodoIo(
      tester,
      () => ran.where((run) => listEquals(run.$1, untrack)).length == 2,
    );
    await tester.pumpAndSettle();
    expect(File('$project/.gitignore').readAsStringSync(), ignored);
  });

  blockTest('untrack writes no second line and runs git once at a time', (
    tester,
  ) async {
    final ran = <List<String>>[];
    final answer = Completer<ProcessResult>();
    await book.dispose();
    book = TodoBook(
      settle: const Duration(hours: 1),
      finder: findTodoAtOnce,
      ignore: TodoIgnore(
        findGit: () => 'git',
        runner: (_) => (arguments, {required folder}) {
          ran.add(arguments);
          return answer.future;
        },
      ),
    );
    const ignored = 'build/\n.tracker/\n';
    File('$project/.gitignore').writeAsStringSync(ignored);
    final helper = await trackerShown(tester, [
      task(1, 'Hidden'),
    ], git: 'in_project_git');
    final untrack = ['rm', '-r', '--cached', '-q', '.tracker'];
    int listed() => helper.requests
        .where((request) => request.type == 'tracker_list')
        .length;
    final before = listed();

    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await tester.pump();
    expect(
      ran.where((run) => listEquals(run, untrack)),
      hasLength(1),
      reason: 'the second press waits for the first',
    );

    answer.complete(ProcessResult(0, 0, '', ''));
    // Untracked, the list is read again.
    await settleTodoIo(tester, () => listed() > before);
    await tester.pumpAndSettle();
    expect(File('$project/.gitignore').readAsStringSync(), ignored);
  });

  blockTest('untrack refused by git says so', (tester) async {
    await book.dispose();
    book = TodoBook(
      settle: const Duration(hours: 1),
      finder: findTodoAtOnce,
      ignore: TodoIgnore(
        findGit: () => 'git',
        runner: (_) =>
            (arguments, {required folder}) async =>
                ProcessResult(0, 128, '', 'fatal: not a git repository'),
      ),
    );
    File('$project/.gitignore').writeAsStringSync('build/\n');
    await trackerShown(tester, [task(1, 'Hidden')], git: 'in_project_git');
    final words = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));

    await tester.tap(find.byKey(const Key('tracker-untrack')));
    await settleTodoIo(
      tester,
      () => find.text(words.trackerUntrackFailed).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text(words.trackerUntrackFailed), findsOneWidget);
    expect(
      words.trackerUntrackFailed,
      'The .tracker folder was not untracked: git refused, or .gitignore '
      'could not be written.',
    );
    expect(
      ru.trackerUntrackFailed,
      'Папка .tracker не снята с учёта: git отказал или .gitignore не '
      'записался.',
    );
    expect(File('$project/.gitignore').readAsStringSync(), 'build/\n');
  });

  blockTest('Move to tracker creates, imports and switches the block', (
    tester,
  ) async {
    Directory('$project/.git').createSync();
    final (_, tracker, helper) = await trackerOf(
      tester,
      project,
      items: [task(1, 'Moved over')],
    );
    const text = '- [ ] Moved over\n- [x] done one\n';
    File(file).writeAsStringSync(text);
    window.setTodoFile(project, file);
    book.showProject(project);
    await pumpBlock(tester, withMenu: true, tracker: tracker);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();
    expect(find.byType(TrackerRows), findsNothing);

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('todo-move-to-tracker')));
    await tester.pumpAndSettle();

    expect(changesAsked(helper), ['create', 'import_todo']);
    final import =
        helper.requests
                .where((request) => request.type == 'tracker_change')
                .last
                .payload['change']!
            as Map;
    expect(import['tasks'], [
      {'title': 'Moved over'},
    ]);
    expect(find.byType(TrackerRows), findsOneWidget);
    expect(find.text('Moved over'), findsOneWidget);
    expect(File(file).readAsStringSync(), text, reason: 'the file stays');
  });

  blockTest('the offer starts an empty tracker and the block switches', (
    tester,
  ) async {
    Directory('$project/.git').createSync();
    final (_, tracker, helper) = await trackerOf(tester, project);
    window.setTodoFile(project, '$project/none.md');
    book.showProject(project);
    await pumpBlock(tester, tracker: tracker);
    final document = book.open('$project/none.md');
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('todo-offer-tracker')));
    await tester.pumpAndSettle();

    expect(changesAsked(helper), ['create']);
    expect(find.byType(TrackerRows), findsOneWidget);
  });

  blockTest('the offer moves the found file over, and says so', (tester) async {
    Directory('$project/.git').createSync();
    final (_, tracker, helper) = await trackerOf(
      tester,
      project,
      items: [task(1, 'From the found file')],
    );
    const text = '- [ ] From the found file\n';
    File(file).writeAsStringSync(text);
    window.setTodoFile(project, '$project/gone.md');
    book.showProject(project);
    await pumpBlock(tester, tracker: tracker);
    final document = book.open('$project/gone.md');
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pumpAndSettle();

    final words = lookupAppLocalizations(const Locale('en'));
    expect(find.text(words.todoTrackerStart), findsNothing);
    expect(find.text(words.todoTrackerMove), findsOneWidget);
    await tester.tap(find.byKey(const Key('todo-offer-tracker')));
    await settleTodoIo(tester, () => changesAsked(helper).length == 2);
    await tester.pumpAndSettle();

    expect(changesAsked(helper), ['create', 'import_todo']);
    final import =
        helper.requests
                .where((request) => request.type == 'tracker_change')
                .last
                .payload['change']!
            as Map;
    expect(import['tasks'], [
      {'title': 'From the found file'},
    ]);
    expect(File(file).readAsStringSync(), text, reason: 'the file stays');
    expect(find.byType(TrackerRows), findsOneWidget);
  });

  blockTest('with no file found the offer says Start a tracker', (
    tester,
  ) async {
    Directory('$project/.git').createSync();
    final (_, tracker, _) = await trackerOf(tester, project);
    window.setTodoFile(project, '$project/none.md');
    book.showProject(project);
    await pumpBlock(tester, tracker: tracker);
    final document = book.open('$project/none.md');
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pumpAndSettle();

    final words = lookupAppLocalizations(const Locale('en'));
    expect(find.text(words.todoTrackerStart), findsOneWidget);
    expect(find.text(words.todoTrackerMove), findsNothing);
  });

  // Outside git a folder keeps its own tracker (2026-11-20: «пусть будет»).
  blockTest('outside git the offer has a tracker too', (tester) async {
    final (_, tracker, _) = await trackerOf(tester, project);
    window.setTodoFile(project, '$project/none.md');
    book.showProject(project);
    await pumpBlock(tester, tracker: tracker);
    final document = book.open('$project/none.md');
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('todo-offer-tracker')), findsOneWidget);
  });

  blockTest("outside git the file's ⋯ has a tracker too", (tester) async {
    final (_, tracker, _) = await trackerOf(tester, project);
    File(file).writeAsStringSync('- [ ] a\n');
    window.setTodoFile(project, file);
    book.showProject(project);
    await pumpBlock(tester, withMenu: true, tracker: tracker);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('todo-move-to-tracker')), findsOneWidget);
  });

  /// The ⋯ of [project] with its file declined, opened.
  Future<void> openDeclinedMenu(
    WidgetTester tester,
    TrackerBook tracker,
  ) async {
    window.setTodoFile(project, null);
    book.showProject(project);
    await pumpBlock(tester, withMenu: true, tracker: tracker);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
  }

  blockTest('a declined file in git has Start a tracker in the ⋯', (
    tester,
  ) async {
    Directory('$project/.git').createSync();
    final (_, tracker, _) = await trackerOf(tester, project);
    await openDeclinedMenu(tester, tracker);
    expect(find.byKey(const Key('todo-start-tracker')), findsOneWidget);
  });

  blockTest('outside git a declined file leaves a tracker in the ⋯ too', (
    tester,
  ) async {
    final (_, tracker, _) = await trackerOf(tester, project);
    await openDeclinedMenu(tester, tracker);
    expect(find.byKey(const Key('todo-start-tracker')), findsOneWidget);
  });

  blockTest('a found file that is not UTF-8 says the start failed', (
    tester,
  ) async {
    Directory('$project/.git').createSync();
    final (_, tracker, helper) = await trackerOf(tester, project);
    File(file).writeAsBytesSync([0x2d, 0x20, 0x5b, 0x20, 0x5d, 0x20, 0xff]);
    window.setTodoFile(project, '$project/gone.md');
    book.showProject(project);
    await pumpBlock(tester, tracker: tracker);
    final document = book.open('$project/gone.md');
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('todo-offer-tracker')));
    await settleTodoIo(
      tester,
      () =>
          find.byKey(const Key('tracker-start-refused')).evaluate().isNotEmpty,
    );

    // dart:io says a decode failure as a FileSystemException, in English.
    expect(
      tester.widget<Text>(find.byKey(const Key('tracker-start-refused'))).data,
      contains('the task file did not read'),
    );
    expect(changesAsked(helper), isEmpty);
  });

  blockTest('a refused import leaves the tracker block with the reason', (
    tester,
  ) async {
    Directory('$project/.git').createSync();
    final (_, tracker, helper) = await trackerOf(
      tester,
      project,
      items: [task(1, 'Half there')],
    );
    helper.refuseIf(
      'tracker_change',
      (payload) => (payload['change']! as Map)['kind'] == 'import_todo',
      code: 'tracker_write_failed',
      message: 'The disk is full.',
    );
    File(file).writeAsStringSync('- [ ] Half there\n- [ ] Not there\n');
    window.setTodoFile(project, file);
    book.showProject(project);
    await pumpBlock(tester, withMenu: true, tracker: tracker);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('todo-move-to-tracker')));
    await tester.pumpAndSettle();

    expect(changesAsked(helper), ['create', 'import_todo']);
    expect(find.byType(TrackerRows), findsOneWidget);
    expect(find.byKey(const Key('tracker-start-refused')), findsOneWidget);
    expect(
      find.textContaining('nothing could be written to the disk.'),
      findsOneWidget,
    );
  });

  blockTest('a refused start says why and stays a file block', (tester) async {
    Directory('$project/.git').createSync();
    final (_, tracker, helper) = await trackerOf(tester, project);
    helper.refuse(
      'tracker_change',
      code: 'tracker_exists',
      message: 'A tracker is already here.',
    );
    File(file).writeAsStringSync('- [ ] a\n');
    window.setTodoFile(project, file);
    book.showProject(project);
    await pumpBlock(tester, withMenu: true, tracker: tracker);
    final document = book.open(file);
    await settleTodoIo(tester, () => document.state is! TodoLoading);
    await tester.pump();

    await tester.tap(find.byKey(const Key('block-menu-todo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('todo-move-to-tracker')));
    await tester.pumpAndSettle();

    expect(changesAsked(helper), ['create'], reason: 'nothing retried');
    expect(find.byKey(const Key('tracker-start-refused')), findsOneWidget);
    expect(
      find.textContaining('the project has a tracker already'),
      findsOneWidget,
    );
    expect(find.byType(TrackerRows), findsNothing);
  });

  blockTest('an unignored tracker offers .gitignore', (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    var said = '?? .tracker/\n';
    await book.dispose();
    book = TodoBook(
      settle: const Duration(hours: 1),
      finder: findTodoAtOnce,
      ignore: TodoIgnore(
        findGit: () => 'git',
        runner: (_) =>
            (arguments, {required folder}) async => ProcessResult(
              0,
              0,
              arguments.first == 'rev-parse' ? '$project\n\n' : said,
              '',
            ),
      ),
    );
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'A task')],
    );
    book.showProject(project);
    await pumpBlock(tester, tracker: tracker);
    await tester.pumpAndSettle();
    final offer = find.text('.tracker is neither in git nor in .gitignore');
    expect(offer, findsOneWidget);
    expect(find.text('A task'), findsOneWidget);

    said = '!! .tracker/\n';
    await tester.tap(find.byKey(const Key('todo-ignore-add')));
    await settleTodoIo(tester, () => offer.evaluate().isEmpty);
    await tester.pump();

    expect(File('$project/.gitignore').readAsStringSync(), '/.tracker\n');
    expect(offer, findsNothing);
  });

  blockTest("a task's words open its tab beside the console", (tester) async {
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    final (_, tracker, _) = await trackerOf(
      tester,
      project,
      items: [task(1, 'Open me')],
    );
    final tabs = <String>[];
    final links =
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
          // A row pressed: as a press on an item, the holding session's
          // Conversation first (task 238); its link `#N` shows its tab at once.
          ..pressItem = ((project, number, {by}) =>
              tabs.add(trackerTabPath(project, number)))
          ..trackerItem = (project, number) =>
              tabs.add('link ${trackerTabPath(project, number)}');

    book.showProject(project);
    await pumpBlock(tester, tracker: tracker, links: links);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tracker-words-1')));

    expect(tabs, ['tracker:$project#1']);
  });

  // Task 9 of the tracker stages: «⋯ блока трекера» of «Окно» in
  // `docs/records/2026-11-30-tracker-stages-design.md`.
  group('the project workflow of the ⋯', () {
    String own() => '$project/.tracker/workflow.md';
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

    /// The block with its ⋯ over a tracker whose helper answers
    /// `tracker_workflow` by [answer]; hands back the helper and the files
    /// asked to open. As the helper does, it refuses a payload its decoding
    /// refuses, and an answer to a request without the project describes
    /// no project file (fix round 1). [tab] stands for the window's tabs,
    /// none by default; [workflow], the list's workflow, none by default.
    Future<(FakeHelper, NoLinkOpener)> pumpTracker(
      WidgetTester tester,
      Map<String, Object?> Function(Map<String, Object?> payload) answer, {
      bool Function(String path, {int? line, String? at})? tab,
      void Function(String project, TrackerRef item)? item,
      Map<String, Object?>? workflow,
    }) async {
      Directory('$project/.git').createSync();
      Directory('$project/.tracker').createSync();
      final (_, tracker, helper) = await trackerOf(
        tester,
        project,
        items: [task(1, 'From the tracker')],
        workflow: workflow,
      );
      refuseWorkflowShapesTheHelperRefuses(helper);
      helper.replyBy('tracker_workflow', (payload) {
        final answered = answer(payload);
        if (payload.containsKey('project')) return answered;
        return {
          ...answered,
          'files': [
            for (final file in answered['files']! as List<Object?>)
              if ((file! as Map<String, Object?>)['origin'] != 'project') file,
          ],
        };
      });
      final opener = NoLinkOpener();
      final links =
          ConsoleLinks(
              opener: opener,
              home: Directory.systemTemp.path,
              hostNames: const {},
              note: (_) {},
              beep: () {},
              exists: (_) => true,
            )
            ..tab = tab
            ..trackerItem = item;
      book.showProject(project);
      await pumpBlock(
        tester,
        withMenu: true,
        links: links,
        tracker: tracker,
        working: true,
      );
      await tester.pumpAndSettle();
      return (helper, opener);
    }

    // In In progress's ⋯: «"Порядок работы проекта" перенеси в блок
    // "В работе"» (the owner, task 125).
    Future<void> openWorkflow(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('block-menu-trackerWorking')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('todo-tracker-workflow')));
      await tester.pumpAndSettle();
    }

    List<Map<String, Object?>> asked(FakeHelper helper) => [
      for (final request in helper.requests)
        if (request.type == 'tracker_workflow') request.payload,
    ];

    // How the stages go is the project page's now (task 269): the dialog
    // asks the workflow alone.
    blockTest('the dialog counts no stages any more', (tester) async {
      final (helper, _) = await pumpTracker(tester, (_) => files());

      await openWorkflow(tester);
      expect(find.byKey(const Key('tracker-workflow-close')), findsOneWidget);
      expect(find.byKey(const Key('tracker-analytics')), findsNothing);
      expect(
        helper.requests.map((request) => request.type),
        isNot(contains('tracker_analytics')),
      );
    });

    // Task 424: a project of no type has «New type…» too, and so makes
    // its first type; the helper writes it, and its file opens. A new type
    // of no base is a shape of the fixture of the helper's requests.
    blockTest('«New type…» of a project with no type makes one and opens '
        'its file', (tester) async {
      final made = '$project/.tracker/types/post.md';
      final (helper, opener) = await pumpTracker(
        tester,
        (payload) => switch (payload['action']) {
          'new_type' => {
            ...files(origin: 'project', copied: true),
            'path': made,
          },
          _ => files(),
        },
        workflow: {
          'origin': 'project',
          'problems': <Object?>[],
          'cycles': {'task': null, 'epic': <Object?>[]},
          'types': <Object?>[],
          'default_type': null,
        },
      );

      await tester.tap(find.byKey(const Key('block-menu-trackerWorking')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('todo-tracker-new-type')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tracker-type-name')),
        'Пост',
      );
      await tester.pump();
      final key = find.byKey(const ValueKey('tracker-type-key'));
      expect(tester.widget<Text>(key).data, contains('post'));
      final sign = find.byKey(const ValueKey('tracker-type-sign-comment'));
      await tester.ensureVisible(sign);
      await tester.pumpAndSettle();
      await tester.tap(sign);
      final save = find.byKey(const ValueKey('tracker-type-save'));
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(asked(helper), [
        {
          'project': project,
          'action': 'new_type',
          'name': 'Пост',
          'sign': 'comment',
          'colour': 'grey',
        },
      ]);
      expect(opener.asked, [Uri.file(made)]);
      expect(find.byKey(const ValueKey('tracker-type-name')), findsNothing);
    });

    blockTest('a copy for the project is made and opened', (tester) async {
      final (helper, opener) = await pumpTracker(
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
      final words = lookupAppLocalizations(const Locale('en'));

      await openWorkflow(tester);
      expect(find.text(words.trackerWorkflowProjectTitle), findsOneWidget);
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

    // Task 77: a file looked at in a tab of the window closes the dialog,
    // for the tab under it to be seen; one opened to be edited leaves it.
    blockTest('a file shown in a tab closes the dialog; a copy made to be '
        'edited leaves it standing', (tester) async {
      const effective =
          '/Users/owner/Library/Application Support/Saqlume/'
          'workflow-effective-project.md';
      final tabs = <String>[];
      final (_, opener) = await pumpTracker(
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
        tab: (path, {line, at}) {
          tabs.add(path);
          return true;
        },
      );
      final words = lookupAppLocalizations(const Locale('en'));
      final title = find.text(words.trackerWorkflowProjectTitle);

      await openWorkflow(tester);
      await tester.tap(find.text('Make a full copy'));
      await tester.pumpAndSettle();
      expect(opener.asked, [Uri.file(own())]);
      expect(tabs, isEmpty);
      expect(title, findsOneWidget);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tabs, [own()]);
      expect(title, findsNothing);

      await openWorkflow(tester);
      await tester.tap(find.text('View what applies'));
      await tester.pumpAndSettle();
      expect(tabs, [own(), effective]);
      expect(title, findsNothing);
      expect(opener.asked, [Uri.file(own())]);
    });

    blockTest('the project\'s copy opens, and goes only after asking', (
      tester,
    ) async {
      final (helper, opener) = await pumpTracker(
        tester,
        (payload) => switch (payload['action']) {
          'forget_project' => files(),
          _ => files(origin: 'project', copied: true),
        },
      );

      await openWorkflow(tester);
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

    blockTest('a newer standard over the project\'s copy replaces it', (
      tester,
    ) async {
      final (helper, opener) = await pumpTracker(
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

      await openWorkflow(tester);
      expect(
        find.text('A new version of the standard workflow is out.'),
        findsOneWidget,
      );
      await tester.tap(find.text('View'));
      await tester.pumpAndSettle();
      expect(opener.asked, [Uri.file(standard)]);
      // «View» names the project, which the helper takes as its answer's
      // context: the dialog still speaks of the project's copy.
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
    blockTest('a newer standard over the owner\'s file replaces it, the '
        'project kept in view', (tester) async {
      final (helper, _) = await pumpTracker(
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

      await openWorkflow(tester);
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

    blockTest('the dialog reads the files again when the workflow mark '
        'moves', (tester) async {
      var broken = false;
      final (helper, _) = await pumpTracker(
        tester,
        (_) => broken
            ? files(
                owned: true,
                problem: {'line': 2, 'message': 'No task cycle.'},
              )
            : files(origin: 'user', owned: true),
      );
      await openWorkflow(tester);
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

    blockTest('the project dialog makes an addition or a full copy', (
      tester,
    ) async {
      final (helper, opener) = await pumpTracker(
        tester,
        (payload) => switch (payload['action']) {
          'extend_project' => files(
            origin: 'project',
            copied: true,
            extending: true,
            base: 'standard',
            path: own(),
          ),
          'show_effective' => files(path: '$project/.tracker/effective.md'),
          _ => files(),
        },
      );

      await openWorkflow(tester);
      expect(find.text('Make an addition'), findsOneWidget);
      expect(find.text('Make a full copy'), findsOneWidget);
      expect(find.text('View what applies'), findsOneWidget);

      await tester.tap(find.text('View what applies'));
      await tester.pumpAndSettle();
      expect(opener.asked, [Uri.file('$project/.tracker/effective.md')]);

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

    blockTest('an addition over an old copy offers to replace the owner\'s '
        'file', (tester) async {
      final (helper, _) = await pumpTracker(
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

      await openWorkflow(tester);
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

    blockTest('a refusal is said in the dialog by its code', (tester) async {
      final (helper, _) = await pumpTracker(tester, (_) => files());
      helper.refuseIf(
        'tracker_workflow',
        (payload) => payload['action'] == 'copy_to_project',
        code: 'tracker_exists',
        message: 'This project has its own workflow already.',
      );

      await openWorkflow(tester);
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
  });

  // «Блок «Трекер»» of `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`:
  // the funnel's menu of statuses, kinds and tags, the magnifier's search
  // line, «· скрыто M» and the cross (task 82).
  group("the heading's filter (task 82)", () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    Finder key(String key) => find.byKey(ValueKey(key));
    TrackerBook bookOf(WidgetTester tester) =>
        tester.widget<TrackerRows>(find.byType(TrackerRows)).book;
    bool ticked(String item) => find
        .descendant(of: key(item), matching: find.byType(AgentMark))
        .evaluate()
        .isNotEmpty;
    Future<void> press(WidgetTester tester, String item) async {
      await tester.tap(key(item));
      await tester.pumpAndSettle();
    }

    blockTest('the funnel ticks kinds and tags and keeps its menu open', (
      tester,
    ) async {
      await trackerShown(tester, [
        task(1, 'Crash', type: 'bug', tags: ['db']),
        task(2, 'Plain', type: 'feature'),
      ], links: tabLinks([]));

      expect(
        tester.getCenter(key('tracker-filter')).dx,
        lessThan(tester.getCenter(key('tracker-search')).dx),
      );
      expect(
        tester.getCenter(key('tracker-search')).dx,
        lessThan(tester.getCenter(key('tracker-add')).dx),
        reason: 'the + keeps the end',
      );
      expect(key('tracker-filter-reset'), findsNothing);
      expect(find.byTooltip(en.trackerFilterTip), findsOneWidget);
      expect((en.trackerFilterTip, ru.trackerFilterTip), ('Filter', 'Фильтр'));

      await press(tester, 'tracker-filter');
      expect(
        find.byKey(const ValueKey('tracker-filter-status-open')),
        findsNothing,
        reason: 'each status has its block (task 125)',
      );
      for (final kind in ['feature', 'bug', 'debt']) {
        expect(ticked('tracker-filter-type-$kind'), isTrue, reason: kind);
      }
      expect(ticked('tracker-filter-tag-db'), isFalse);
      expect(
        find.descendant(
          of: key('tracker-filter-tag-db'),
          matching: find.text('#db'),
        ),
        findsOneWidget,
      );

      await press(tester, 'tracker-filter-type-bug');
      expect(window.layout.trackerHiddenTypes, {
        project: {TrackerTypeKey.bug},
      });
      expect(ticked('tracker-filter-type-bug'), isFalse);
      expect(find.textContaining('Crash'), findsNothing);

      await press(tester, 'tracker-filter-tag-db');
      expect(bookOf(tester).tags(project), {'db'});
      expect(ticked('tracker-filter-tag-db'), isTrue);
      expect(
        key('tracker-filter-type-bug'),
        findsOneWidget,
        reason: 'the menu stays open for the next tick',
      );

      await press(tester, 'tracker-filter-tag-db');
      expect(bookOf(tester).tags(project), isEmpty);
      await press(tester, 'tracker-filter-type-bug');
      expect(window.layout.trackerHiddenTypes, isEmpty);
      expect(find.textContaining('Crash'), findsOneWidget);
    });

    blockTest('the funnel tells VoiceOver what is ticked', (tester) async {
      final semantics = tester.ensureSemantics();
      await trackerShown(tester, [
        task(1, 'Crash', type: 'bug', tags: ['db']),
        task(2, 'Plain', type: 'feature'),
      ]);
      await press(tester, 'tracker-filter');
      Matcher says({required bool on}) =>
          isSemantics(hasCheckedState: true, isChecked: on, hasTapAction: true);
      final bug = key('tracker-filter-type-bug');
      final tag = key('tracker-filter-tag-db');
      expect(tester.getSemantics(bug), says(on: true));
      expect(tester.getSemantics(tag), says(on: false));
      await press(tester, 'tracker-filter-type-bug');
      await press(tester, 'tracker-filter-tag-db');
      expect(tester.getSemantics(bug), says(on: false));
      expect(tester.getSemantics(tag), says(on: true));
      semantics.dispose();
    });

    // Task 424: the funnel offers the project's types, by their names; a
    // key hidden that the project no longer offers keeps its item, by its
    // key, while it is hidden, else its tasks would not come back.
    blockTest("the funnel offers the project's types and keeps a hidden "
        'key it no longer offers', (tester) async {
      final idea = TrackerTypeKey.fromWire('idea')!;
      window.setTrackerTypeHidden(project, idea, hidden: true);
      await trackerShown(
        tester,
        [task(1, 'Out today', type: 'post'), task(2, 'Someday', type: 'idea')],
        links: tabLinks([]),
        workflow: {
          'origin': 'project',
          'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
          'types': [
            trackerTypeJson('post', name: 'Post'),
            trackerTypeJson('feature', name: 'Feature'),
          ],
          'default_type': 'post',
        },
      );
      expect(find.textContaining('Someday'), findsNothing);

      await press(tester, 'tracker-filter');
      for (final kind in ['bug', 'debt']) {
        expect(key('tracker-filter-type-$kind'), findsNothing, reason: kind);
      }
      for (final (kind, name) in [('post', 'Post'), ('feature', 'Feature')]) {
        expect(ticked('tracker-filter-type-$kind'), isTrue, reason: kind);
        expect(
          find.descendant(
            of: key('tracker-filter-type-$kind'),
            matching: find.text(name),
          ),
          findsOneWidget,
          reason: kind,
        );
      }
      expect(ticked('tracker-filter-type-idea'), isFalse);
      expect(
        find.descendant(
          of: key('tracker-filter-type-idea'),
          matching: find.text('idea'),
        ),
        findsOneWidget,
        reason: 'the key itself, the project has no type of it',
      );

      await press(tester, 'tracker-filter-type-idea');
      expect(window.layout.trackerHiddenTypes, isEmpty);
      expect(find.textContaining('Someday'), findsOneWidget);
      expect(
        key('tracker-filter-type-idea'),
        findsNothing,
        reason: 'shown again, a key the project does not offer goes',
      );
    });

    blockTest('each tag says its count in its block', (tester) async {
      final items = [
        task(1, 'One', tags: ['db']),
        task(2, 'Two', status: 'working', tags: ['db', 'ui']),
        task(3, 'Three', status: 'deferred', tags: ['ui']),
        task(
          4,
          'Four',
          status: 'done',
          closed: '2026-11-20 10:00',
          tags: ['db'],
        ),
      ];
      final archived = [
        archivedTask(5, tags: ['db']),
        archivedTask(6),
      ];
      String count(String item) =>
          tester.widget<Text>(key('$item-count')).data!;

      await trackerShown(
        tester,
        items,
        links: tabLinks([]),
        archived: archived,
      );
      await press(tester, 'tracker-filter');
      expect(key('tracker-filter-type-feature-count'), findsNothing);
      expect(count('tracker-filter-tag-db'), '1', reason: 'the open one');
      expect(key('tracker-filter-tag-ui'), findsNothing, reason: 'none open');
    });

    blockTest('the Archive counts its tags over the closed and the archived', (
      tester,
    ) async {
      await trackerShown(
        tester,
        [
          task(1, 'One', tags: ['db']),
          task(
            4,
            'Four',
            status: 'done',
            closed: '2026-11-20 10:00',
            tags: ['db', 'ui'],
          ),
        ],
        links: tabLinks([]),
        archived: [
          archivedTask(5, tags: ['db']),
          archivedTask(6),
        ],
        shelf: TrackerShelf.archive,
      );
      String count(String item) =>
          tester.widget<Text>(key('$item-count')).data!;
      await press(tester, 'tracker-filter@archive');
      expect(count('tracker-filter-tag-db'), '2');
      expect(count('tracker-filter-tag-ui'), '1');
      expect(
        tester.getTopLeft(key('tracker-filter-tag-db')).dy,
        lessThan(tester.getTopLeft(key('tracker-filter-tag-ui')).dy),
        reason: 'the more carried first',
      );
    });

    // «последние первыми», «надо сделать отдельную кнопку для сортировки»,
    // «сделай меню для кнопки» (the owner, task 136): the Archive's own
    // button opens a menu of both orders, the one in use ticked.
    blockTest('the Archive\'s order button offers both orders, the one in '
        'use ticked', (tester) async {
      await trackerShown(
        tester,
        [task(4, 'Four', status: 'done', closed: '2026-12-02T10:00:00+05:00')],
        links: tabLinks([]),
        archived: [archivedTask(5), archivedTask(6)],
        shelf: TrackerShelf.archive,
      );
      List<String> shown() {
        final titles = ['Four', 'Old 5', 'Old 6'];
        return titles..sort(
          (a, b) => tester
              .getTopLeft(find.text(a))
              .dy
              .compareTo(tester.getTopLeft(find.text(b)).dy),
        );
      }

      const button = 'tracker-row-order@archive';
      const closed = 'tracker-row-order-closed';
      const number = 'tracker-row-order-number';
      Color? sign() => tester
          .widget<AgentMark>(
            find.descendant(of: key(button), matching: find.byType(AgentMark)),
          )
          .color;
      final lit = Theme.of(tester.element(key(button))).colorScheme.primary;

      expect(shown(), ['Four', 'Old 6', 'Old 5'], reason: 'the latest first');
      expect(
        tester.getCenter(key(button)).dx,
        lessThan(tester.getCenter(key('tracker-filter@archive')).dx),
        reason: 'before the funnel',
      );
      expect(sign(), isNull);
      expect(find.byTooltip(en.trackerArchiveOrderTip), findsOneWidget);
      expect(
        (
          ru.trackerArchiveOrderTip,
          ru.trackerArchiveOrder('closed'),
          ru.trackerArchiveOrder('number'),
        ),
        ('Порядок', 'По времени завершения', 'По номеру'),
      );
      expect(key(closed), findsNothing);

      await press(tester, button);
      expect(
        find.descendant(
          of: key(closed),
          matching: find.text(en.trackerArchiveOrder('closed')),
        ),
        findsOneWidget,
      );
      expect(ticked(closed), isTrue);
      expect(ticked(number), isFalse);
      expect(
        tester.getTopLeft(key(closed)).dy,
        lessThan(tester.getTopLeft(key(number)).dy),
      );

      await press(tester, number);
      expect(key(number), findsNothing, reason: 'the menu closes');
      expect(window.layout.trackerArchiveByNumber, {project});
      expect(shown(), ['Old 6', 'Old 5', 'Four']);
      expect(sign(), lit, reason: 'not the usual order');

      await press(tester, button);
      expect(ticked(number), isTrue);
      expect(ticked(closed), isFalse);
      await press(tester, closed);
      expect(window.layout.trackerArchiveByNumber, isEmpty);
      expect(shown(), ['Four', 'Old 6', 'Old 5']);
      expect(sign(), isNull);

      await press(tester, 'tracker-filter@archive');
      expect(key('tracker-filter-type-feature'), findsOneWidget);
      expect(
        key(closed),
        findsNothing,
        reason: 'the funnel keeps no order (task 136)',
      );
    });

    // The order by a date field (task 425): «По каждому полю даты: свой
    // пункт в меню порядка» (the owner, 2026-12-22).
    final posts = {
      'origin': 'project',
      'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
      'types': [
        trackerTypeJson(
          'post',
          name: 'Post',
          fields: [
            trackerFieldJson('day', 'date', name: 'День выхода', row: true),
            trackerFieldJson('time', 'text', name: 'Час'),
            trackerFieldJson('linkedin-day', 'date', name: 'День LinkedIn'),
          ],
        ),
        trackerTypeJson(
          'news',
          name: 'News',
          fields: [trackerFieldJson('day', 'date', name: 'Day')],
        ),
        trackerTypeJson('feature', name: 'Feature'),
      ],
      'default_type': 'feature',
    };

    blockTest('the order button shows only where a date field is', (
      tester,
    ) async {
      await trackerShown(tester, [task(1, 'Plain')], links: tabLinks([]));
      expect(key('tracker-filter'), findsOneWidget);
      expect(key('tracker-row-order'), findsNothing, reason: 'no date field');
      expect(find.byType(TrackerRowOrderButton), findsNothing);
    });

    blockTest('a block of posts has the order button', (tester) async {
      await trackerShown(
        tester,
        [task(1, 'Out', type: 'post'), task(2, 'Plain', type: 'feature')],
        links: tabLinks([]),
        workflow: posts,
      );
      expect(key('tracker-row-order'), findsOneWidget);
      expect(
        tester.getCenter(key('tracker-row-order')).dx,
        lessThan(tester.getCenter(key('tracker-filter')).dx),
        reason: 'before the funnel, as the Archive\'s',
      );
    });

    blockTest('a block of no date field has none, the Archive has its own', (
      tester,
    ) async {
      await trackerShown(
        tester,
        [task(2, 'Plain', type: 'feature')],
        links: tabLinks([]),
        workflow: posts,
        archived: [archivedTask(5)],
        shelf: TrackerShelf.archive,
      );
      expect(key('tracker-row-order@archive'), findsOneWidget);
      await press(tester, 'tracker-row-order@archive');
      expect(key('tracker-row-order-closed'), findsOneWidget);
      expect(key('tracker-row-order-number'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'tracker-row-order-day-',
              ),
        ),
        findsNothing,
        reason: 'no task of its with a date field',
      );
    });

    blockTest('menu items are named as the type file names the field', (
      tester,
    ) async {
      await trackerShown(
        tester,
        [
          task(1, 'Later', type: 'post', fields: {'day': '2099-01-02'}),
          task(2, 'Sooner', type: 'post', fields: {'day': '2099-01-01'}),
          task(3, 'Plain', type: 'feature'),
          task(4, 'Newsy', type: 'news'),
        ],
        links: tabLinks([]),
        workflow: posts,
      );
      List<String> shown() {
        final titles = ['Later', 'Sooner', 'Plain', 'Newsy'];
        return titles..sort(
          (a, b) => tester
              .getTopLeft(find.text(a))
              .dy
              .compareTo(tester.getTopLeft(find.text(b)).dy),
        );
      }

      Color? sign() => tester
          .widget<AgentMark>(
            find.descendant(
              of: key('tracker-row-order'),
              matching: find.byType(AgentMark),
            ),
          )
          .color;
      final lit = Theme.of(tester.element(key('tracker-row-order')))
          .colorScheme
          .primary;
      expect(shown(), ['Later', 'Sooner', 'Plain', 'Newsy']);
      expect(sign(), isNull);

      await press(tester, 'tracker-row-order');
      String said(String item) => tester
          .widget<Text>(
            find.descendant(of: key(item), matching: find.byType(Text)),
          )
          .data!;
      expect(
        said('tracker-row-order-number'),
        en.trackerArchiveOrder('number'),
      );
      expect(key('tracker-row-order-closed'), findsNothing, reason: 'Archive');
      expect(said('tracker-row-order-day-day'), 'День выхода');
      expect(said('tracker-row-order-day-linkedin-day'), 'День LinkedIn');
      expect(
        tester.getTopLeft(key('tracker-row-order-number')).dy,
        lessThan(tester.getTopLeft(key('tracker-row-order-day-day')).dy),
      );
      expect(
        tester.getTopLeft(key('tracker-row-order-day-day')).dy,
        lessThan(
          tester.getTopLeft(key('tracker-row-order-day-linkedin-day')).dy,
        ),
      );
      expect(ticked('tracker-row-order-number'), isTrue);
      expect(ticked('tracker-row-order-day-day'), isFalse);

      await press(tester, 'tracker-row-order-day-day');
      expect(key('tracker-row-order-day-day'), findsNothing, reason: 'closed');
      expect(window.layout.trackerRowOrder, {project: 'day'});
      expect(shown(), ['Sooner', 'Later', 'Plain', 'Newsy']);
      expect(sign(), lit, reason: 'not the usual order');

      await press(tester, 'tracker-row-order');
      expect(ticked('tracker-row-order-day-day'), isTrue);
      await press(tester, 'tracker-row-order-number');
      expect(window.layout.trackerRowOrder, isEmpty);
      expect(shown(), ['Later', 'Sooner', 'Plain', 'Newsy']);

      // A key chosen that no type has now keeps its item, by its key.
      window.setTrackerRowOrder(project, 'gone');
      await tester.pumpAndSettle();
      await press(tester, 'tracker-row-order');
      expect(said('tracker-row-order-day-gone'), 'gone');
      expect(ticked('tracker-row-order-day-gone'), isTrue);
    });

    // Task 448: the last post gone to another block, its field is named, not
    // keyed.
    blockTest('a field chosen that no task here has keeps its name', (
      tester,
    ) async {
      window.setTrackerRowOrder(project, 'linkedin-day');
      await trackerShown(
        tester,
        [task(3, 'Plain', type: 'feature')],
        links: tabLinks([]),
        workflow: posts,
      );
      await press(tester, 'tracker-row-order');
      expect(
        find.descendant(
          of: key('tracker-row-order-day-linkedin-day'),
          matching: find.text('День LinkedIn'),
        ),
        findsOneWidget,
      );
    });

    // The filter by a date field (task 425): «группа на каждое поле даты
    // типов блока, под названием поля».
    blockTest('one date field is a group', (tester) async {
      final soon = DateTime.now().add(const Duration(days: 3));
      String wire(DateTime day) =>
          '${day.year}-${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}';
      await trackerShown(
        tester,
        [
          task(1, 'Gone by', type: 'news', fields: {'day': '2020-01-01'}),
          task(2, 'Soon', type: 'news', fields: {'day': wire(soon)}),
          task(3, 'Plain', type: 'feature'),
        ],
        links: tabLinks([]),
        workflow: {
          ...posts,
          'types': [
            trackerTypeJson(
              'news',
              name: 'News',
              fields: [trackerFieldJson('day', 'date', name: 'Day')],
            ),
            trackerTypeJson('feature', name: 'Feature'),
          ],
        },
      );
      Color? funnel() => tester
          .widget<AgentMark>(
            find.descendant(
              of: key('tracker-filter'),
              matching: find.byType(AgentMark),
            ),
          )
          .color;
      expect(funnel(), isNull);
      await press(tester, 'tracker-filter');
      expect(
        find.descendant(
          of: key('tracker-filter-periods-day'),
          matching: find.text('Day'),
        ),
        findsOneWidget,
        reason: 'under the name of the field',
      );
      expect(find.byType(SubmenuButton), findsNothing);
      for (final period in TrackerDatePeriod.values) {
        final item = 'tracker-filter-period-day-${period.name}';
        expect(ticked(item), isTrue, reason: item);
        expect(
          find.descendant(
            of: key(item),
            matching: find.text(en.trackerDatePeriod(period.name)),
          ),
          findsOneWidget,
          reason: item,
        );
      }
      // Each period says how many of the block's tasks it holds, as a tag
      // does: «Без даты» the task of a type with no such field too.
      String count(String item) =>
          tester.widget<Text>(key('$item-count')).data!;
      expect(
        [
          for (final period in TrackerDatePeriod.values)
            count('tracker-filter-period-day-${period.name}'),
        ],
        ['1', '0', '1', '0', '1'],
      );
      expect(
        [
          for (final period in TrackerDatePeriod.values)
            ru.trackerDatePeriod(period.name),
        ],
        ['Раньше', 'Сегодня', 'В ближайшие 7 дней', 'Позже', 'Без даты'],
      );
      expect(
        tester.getTopLeft(key('tracker-filter-type-feature')).dy,
        lessThan(tester.getTopLeft(key('tracker-filter-periods-day')).dy),
        reason: 'after the kinds',
      );

      await press(tester, 'tracker-filter-period-day-before');
      expect(
        key('tracker-filter-period-day-before'),
        findsOneWidget,
        reason: 'the menu stays open',
      );
      expect(ticked('tracker-filter-period-day-before'), isFalse);
      expect(window.layout.trackerHiddenPeriods, {
        project: {
          'day': {TrackerDatePeriod.before},
        },
      });
      expect(find.text('Gone by'), findsNothing);
      expect(find.text('Soon'), findsOneWidget);
      expect(find.text('Plain'), findsOneWidget);
      await press(tester, 'tracker-filter-period-day-none');
      expect(find.text('Plain'), findsNothing, reason: 'no day of it');
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(funnel(), isNotNull, reason: 'lit while it hides');

      // The cross shows them all again.
      window.setTrackerFilterUsual(project);
      await tester.pumpAndSettle();
      expect(window.layout.trackerHiddenPeriods, isEmpty);
      expect(find.text('Gone by'), findsOneWidget);
    });

    blockTest('two date fields are submenus', (tester) async {
      await trackerShown(
        tester,
        [
          task(1, 'Out', type: 'post', fields: {'day': '2020-01-01'}),
        ],
        links: tabLinks([]),
        workflow: posts,
      );
      await press(tester, 'tracker-filter');
      expect(find.byType(SubmenuButton), findsNWidgets(2));
      expect(key('tracker-filter-period-day-before'), findsNothing);
      expect(
        tester.getTopLeft(key('tracker-filter-periods-day')).dy,
        lessThan(
          tester.getTopLeft(key('tracker-filter-periods-linkedin-day')).dy,
        ),
      );
      await press(tester, 'tracker-filter-periods-linkedin-day');
      expect(key('tracker-filter-period-linkedin-day-before'), findsOneWidget);
      await press(tester, 'tracker-filter-period-linkedin-day-later');
      expect(window.layout.trackerHiddenPeriods, {
        project: {
          'linkedin-day': {TrackerDatePeriod.later},
        },
      });
      expect(find.text('Out'), findsOneWidget, reason: 'no LinkedIn day');
    });

    blockTest('one key of two types is one group', (tester) async {
      await trackerShown(
        tester,
        [task(1, 'Out', type: 'post'), task(2, 'Newsy', type: 'news')],
        links: tabLinks([]),
        workflow: posts,
      );
      await press(tester, 'tracker-filter');
      expect(key('tracker-filter-periods-day'), findsOneWidget);
      expect(
        find.descendant(
          of: key('tracker-filter-periods-day'),
          matching: find.text('День выхода'),
        ),
        findsOneWidget,
        reason: 'named as the first type in the project names it',
      );
      expect(find.text('Day'), findsNothing);
      expect(find.byType(SubmenuButton), findsNWidgets(2));
    });

    blockTest("the Archive's funnel has no period group", (tester) async {
      await trackerShown(
        tester,
        [
          task(
            4,
            'Four',
            type: 'post',
            status: 'done',
            closed: '2026-12-02 10:00',
          ),
        ],
        links: tabLinks([]),
        workflow: posts,
        archived: [archivedTask(5)],
        shelf: TrackerShelf.archive,
      );
      await press(tester, 'tracker-filter@archive');
      expect(key('tracker-filter-type-post'), findsOneWidget);
      expect(key('tracker-filter-periods-day'), findsNothing);
      expect(find.byType(SubmenuButton), findsNothing);
    });

    blockTest('the funnel lights while the choice is not the usual one', (
      tester,
    ) async {
      await trackerShown(tester, [task(1, 'Plain')], links: tabLinks([]));
      Color? funnel() => tester
          .widget<AgentMark>(
            find.descendant(
              of: key('tracker-filter'),
              matching: find.byType(AgentMark),
            ),
          )
          .color;
      final lit = Theme.of(tester.element(key('tracker-filter')))
          .colorScheme
          .primary;

      expect(funnel(), isNull);
      window.setTrackerTypeHidden(project, null, hidden: true);
      await tester.pumpAndSettle();
      expect(funnel(), lit, reason: 'a kind hidden');

      window.setTrackerTypeHidden(project, null, hidden: false);
      bookOf(tester).setSearch(project, 'plain');
      await tester.pumpAndSettle();
      expect(funnel(), isNull, reason: 'the search line says its own words');
      expect(key('tracker-filter-reset'), findsOneWidget);

      bookOf(tester).setTags(project, {'db'});
      await tester.pumpAndSettle();
      expect(funnel(), lit, reason: 'a tag ticked');
      // Another block's filter is not this one's.
      bookOf(tester).setTags(project, {});
      bookOf(tester).setTags(project, {'db'}, shelf: TrackerShelf.archive);
      await tester.pumpAndSettle();
      expect(funnel(), isNull, reason: 'the Archive\'s tag');
    });

    blockTest('the head says 2 hidden and the cross brings the usual choice '
        'back', (tester) async {
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      window.setTrackerTypeHidden(
        TrackerShelf.archive.keyOf(project),
        TrackerTypeKey.debt,
        hidden: true,
      );
      await trackerShown(tester, [
        task(1, 'Crash', type: 'bug'),
        task(2, 'Hang', type: 'bug'),
        task(3, 'Plain', type: 'feature'),
      ], links: tabLinks([]));
      final open = en.trackerShelfBlockProjectCount('backlog', name, 3);

      expect(find.text(open), findsOneWidget);
      expect(
        find.text(en.trackerBlockHidden(2)),
        findsOneWidget,
        reason: 'a hidden kind is still open work',
      );
      expect(en.trackerBlockHidden(2), '· 2 hidden');
      expect(ru.trackerBlockHidden(2), '· скрыто 2');
      expect(find.byTooltip(en.trackerFilterReset), findsOneWidget);
      expect(
        (en.trackerFilterReset, ru.trackerFilterReset),
        ('Back to the usual filter', 'Вернуть обычный фильтр'),
      );

      bookOf(tester).setTags(project, {'db'});
      bookOf(tester).setSearch(project, 'plain');
      await tester.pumpAndSettle();
      expect(find.text(en.trackerBlockHidden(3)), findsOneWidget);

      await press(tester, 'tracker-filter-reset');
      expect(window.layout.trackerHiddenTypes, {
        '$project@archive': {TrackerTypeKey.debt},
      }, reason: 'the Archive keeps its own');
      expect(bookOf(tester).tags(project), isEmpty);
      expect(bookOf(tester).search(project), '');
      expect(find.text(open), findsOneWidget);
      expect(key('tracker-filter-reset'), findsNothing);
      expect(key('tracker-search-field'), findsNothing);
      expect(find.textContaining('Crash'), findsOneWidget);
    });

    blockTest('the search line finds #12 and words and Esc clears it', (
      tester,
    ) async {
      await trackerShown(tester, [
        task(12, 'Crash on start'),
        task(3, 'Plain thing'),
      ], links: tabLinks([]));
      final field = key('tracker-search-field');

      expect(field, findsNothing);
      expect(find.byTooltip(en.trackerSearchTip), findsOneWidget);
      expect((en.trackerSearchTip, ru.trackerSearchTip), ('Search', 'Поиск'));
      await press(tester, 'tracker-search');
      expect(field, findsOneWidget);
      expect(find.text(en.trackerSearchHint), findsOneWidget);
      expect(
        (en.trackerSearchHint, ru.trackerSearchHint),
        ('Number or words', 'Номер или слова'),
      );

      await tester.enterText(field, '#12');
      await tester.pumpAndSettle();
      expect(find.textContaining('Crash'), findsOneWidget);
      expect(find.textContaining('Plain'), findsNothing);
      expect(bookOf(tester).search(project), '#12');

      await tester.enterText(field, 'PLAIN');
      await tester.pumpAndSettle();
      expect(find.textContaining('Crash'), findsNothing);
      expect(find.textContaining('Plain'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(bookOf(tester).search(project), '');
      expect(find.textContaining('Crash'), findsOneWidget);
      expect(find.textContaining('Plain'), findsOneWidget);
    });

    // Task 521: the line of a folded block is out of sight, and the
    // magnifier closed it there, the words typed gone with it.
    blockTest('the magnifier of a folded block opens it, the words kept', (
      tester,
    ) async {
      final fold = ValueNotifier(false);
      addTearDown(fold.dispose);
      await trackerShown(
        tester,
        [task(12, 'Crash on start'), task(3, 'Plain thing')],
        links: tabLinks([]),
        fold: fold,
      );
      final field = key('tracker-search-field');
      bool typing() => tester
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus;

      await press(tester, 'tracker-search');
      await tester.enterText(field, 'crash');
      await tester.pumpAndSettle();
      expect(typing(), isTrue);

      // Opened by its heading, the line leaves the keys where they are.
      fold.value = true;
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      fold.value = false;
      await tester.pumpAndSettle();
      expect(typing(), isFalse);

      fold.value = true;
      await tester.pumpAndSettle();
      await press(tester, 'tracker-search');
      expect(fold.value, isFalse);
      expect(find.widgetWithText(TextField, 'crash'), findsOneWidget);
      expect(typing(), isTrue);
      expect(find.textContaining('Plain'), findsNothing);

      // Open, the magnifier closes the line, as ever.
      await press(tester, 'tracker-search');
      expect(field, findsNothing);
      expect(bookOf(tester).search(project), '');
    });

    blockTest('a tag pressed on a row ticks only it in the menu', (
      tester,
    ) async {
      await trackerShown(tester, [
        task(1, 'Both', tags: ['db', 'ui']),
        task(2, 'Face', tags: ['ui']),
      ], links: tabLinks([]));

      await press(tester, 'tracker-tag-1-db');
      expect(bookOf(tester).tags(project), {'db'});

      await press(tester, 'tracker-filter');
      expect(ticked('tracker-filter-tag-db'), isTrue);
      expect(ticked('tracker-filter-tag-ui'), isFalse);
    });

    blockTest('the no-kind flag stands only while a typeless task shows', (
      tester,
    ) async {
      final items = [
        task(1, 'Made', type: 'feature'),
        task(2, 'Old one', status: 'deferred'),
        task(3, 'Later', status: 'deferred', type: 'bug'),
      ];
      await trackerShown(tester, items, links: tabLinks([]));
      expect((en.trackerTypeNone, ru.trackerTypeNone), ('No kind', 'Без типа'));

      await press(tester, 'tracker-filter');
      expect(
        key('tracker-filter-type-none'),
        findsNothing,
        reason: 'the typeless one is the Deferred\'s',
      );

      await trackerShown(
        tester,
        items,
        links: tabLinks([]),
        shelf: TrackerShelf.deferred,
      );
      await press(tester, 'tracker-filter@deferred');
      expect(key('tracker-filter-type-none'), findsOneWidget);
      expect(ticked('tracker-filter-type-none'), isTrue);
      await press(tester, 'tracker-filter-type-none');
      expect(window.layout.trackerHiddenTypes, {
        '$project@deferred': {null},
      });
      expect(
        key('tracker-filter-type-none'),
        findsOneWidget,
        reason: 'hidden, it stays to be shown again',
      );
      expect(ticked('tracker-filter-type-none'), isFalse);
    });

    blockTest('the menu has no Archive or Deferred', (tester) async {
      await trackerShown(
        tester,
        [task(1, 'Loose'), task(2, 'Later', status: 'deferred')],
        withMenu: true,
        links: tabLinks([]),
      );

      await tester.tap(find.byKey(const Key('block-menu-todo')));
      await tester.pumpAndSettle();
      expect(key('todo-new-epic'), findsOneWidget);
      expect(key('todo-archive'), findsNothing);
      expect(key('todo-deferred'), findsNothing);
    });

    blockTest('every task hidden says the filter hides every task', (
      tester,
    ) async {
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      await trackerShown(tester, [
        task(1, 'Crash', type: 'bug'),
      ], links: tabLinks([]));

      expect(find.text(en.trackerAllHidden), findsOneWidget);
      expect(
        (en.trackerAllHidden, ru.trackerAllHidden),
        ('Every task is hidden by the filter', 'Все задачи спрятаны фильтром'),
      );
      expect(
        find.text(en.trackerShelfBlockProjectCount('backlog', name, 1)),
        findsOneWidget,
      );
      expect(find.text(en.trackerBlockHidden(1)), findsOneWidget);
    });
  });

  // «Новая задача на виду» of
  // `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`: a new
  // task the filter hides is said under the heading, with «Show» (task 82,
  // Review Focus 5 of its plan).
  group('a new task the filter hides (task 82)', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));
    Finder key(String key) => find.byKey(ValueKey(key));
    TrackerBook bookOf(WidgetTester tester) =>
        tester.widget<TrackerRows>(find.byType(TrackerRows)).book;

    /// The window adds [fresh], of [type], after [items], as its new task's
    /// tab does: the helper answers the list with it and its number.
    Future<void> addTask(
      WidgetTester tester,
      FakeHelper helper,
      List<Map<String, Object?>> items,
      Map<String, Object?> fresh,
      TrackerTypeKey type,
    ) async {
      helper.reply('tracker_change', {
        'project': project,
        'exists': true,
        'revision': fresh['number'],
        'items': [...items, fresh],
        'aliases': <String, Object?>{},
        'notes': null,
        'made': fresh['number'],
      });
      await tester.runAsync(
        () => bookOf(tester).add(
          project,
          TrackerAddTask(title: fresh['title']! as String, type: type),
        ),
      );
      await tester.pumpAndSettle();
    }

    blockTest('a new task the filter hides is said under the head and Show '
        'brings it', (tester) async {
      final items = [task(1, 'One', type: 'feature')];
      final helper = await trackerShown(tester, items, links: tabLinks([]));
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      bookOf(tester).setSearch(project, 'One');
      await tester.pumpAndSettle();

      await addTask(
        tester,
        helper,
        items,
        task(2, 'Fresh', type: 'bug'),
        TrackerTypeKey.bug,
      );

      expect(find.textContaining('Fresh'), findsNothing);
      expect(find.text(en.trackerNewHidden(2)), findsOneWidget);
      expect(
        (en.trackerNewHidden(2), ru.trackerNewHidden(2)),
        ('#2 is hidden by the filter', '#2 спрятана фильтром'),
      );
      expect((en.trackerNewShow, ru.trackerNewShow), ('Show', 'Показать'));
      expect(
        tester.getTopLeft(key('tracker-new-hidden')).dy,
        lessThan(tester.getTopLeft(key('tracker-row-1')).dy),
        reason: 'under the heading, over the rows',
      );

      await tester.tap(key('tracker-new-show'));
      await tester.pumpAndSettle();

      expect(key('tracker-new-hidden'), findsNothing);
      expect(window.layout.trackerHiddenTypes[project] ?? const {}, isEmpty);
      expect(bookOf(tester).search(project), '');
      expect(find.textContaining('Fresh'), findsOneWidget);
    });

    // A new task of a led epic stands in In progress with it, where no
    // filter hides (task 168): the Backlog says nothing of it.
    blockTest("a new task of another block's epic is not this block's to "
        'say', (tester) async {
      final items = [
        task(1, 'One', type: 'feature'),
        {
          ...task(8, 'Big'),
          'is_epic': true,
          'status': null,
          'type': null,
          'session': 'claude abc',
        },
      ];
      final helper = await trackerShown(tester, items, links: tabLinks([]));
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      await tester.pumpAndSettle();

      await addTask(tester, helper, items, {
        ...task(2, 'Fresh', type: 'bug'),
        'epic': 8,
        'folder': '8/2',
      }, TrackerTypeKey.bug);

      expect(key('tracker-new-hidden'), findsNothing);
      expect(find.text(en.trackerNewHidden(2)), findsNothing);
    });

    blockTest('the line goes with the next filter change or the next new '
        'task', (tester) async {
      final items = [task(1, 'One', type: 'feature')];
      final helper = await trackerShown(tester, items, links: tabLinks([]));
      window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
      await tester.pumpAndSettle();

      final fresh = task(2, 'Fresh', type: 'bug');
      await addTask(tester, helper, items, fresh, TrackerTypeKey.bug);
      expect(find.text(en.trackerNewHidden(2)), findsOneWidget);

      // Another kind hidden: the line goes, the task still hidden.
      window.setTrackerTypeHidden(project, TrackerTypeKey.debt, hidden: true);
      await tester.pumpAndSettle();
      expect(key('tracker-new-hidden'), findsNothing);
      expect(bookOf(tester).justAdded(project), isNull);
      expect(find.textContaining('Fresh'), findsNothing);

      final two = [...items, fresh];
      final later = task(3, 'Later', type: 'bug');
      await addTask(tester, helper, two, later, TrackerTypeKey.bug);
      expect(find.text(en.trackerNewHidden(3)), findsOneWidget);

      // The next new task, shown: the line goes.
      await addTask(
        tester,
        helper,
        [...two, later],
        task(4, 'Plain', type: 'feature'),
        TrackerTypeKey.feature,
      );
      expect(key('tracker-new-hidden'), findsNothing);
      expect(find.textContaining('Plain'), findsOneWidget);
    });
  });
}
