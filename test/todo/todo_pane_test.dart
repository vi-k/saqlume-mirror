import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/todo_block.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/todo/todo_pane.dart';
import 'package:saqlume/todo/todo_rows.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/list_memory.dart';
import '../support/todo_io.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

Widget _host(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: localizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Material(child: child),
);

/// The owner's choices of a file, as the host's panels would answer them.
final class _Panels {
  String? file;
  String? newFile;
  final asked = <String>[];

  late final TodoChooser chooser = (
    file: (String startingAt) async {
      asked.add('file $startingAt');
      return file;
    },
    newFile: (String startingAt, String name) async {
      asked.add('new $startingAt $name');
      return newFile;
    },
  );
}

void main() {
  late Directory root;
  late String project;
  late TodoBook book;
  late WindowController window;
  late _Panels panels;

  setUp(() {
    root = Directory.systemTemp.createTempSync('todo_pane_test');
    project = root.resolveSymbolicLinksSync();
    book = TodoBook(settle: const Duration(hours: 1), finder: findTodoAtOnce);
    window = WindowController(memory: ListMemory());
    panels = _Panels();
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  /// A case over the To Do block of [project], which took over what the
  /// console's pane did on the owner's word of 2026-11-02; the book is closed
  /// at the end inside the case, its file work being real I/O.
  void paneTest(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await closeTodoBook(tester, book);
      }
    }, variant: _macOS);
  }

  /// The block of [project], its console shown, «New task» on [focus] as
  /// the right panel's To Do tab gives it.
  Widget block(FocusNode focus) => TodoNewTaskFocus(
    node: focus,
    child: ListView(
      shrinkWrap: true,
      children: [TodoBlock(book: book, window: window, choose: panels.chooser)],
    ),
  );

  Future<FocusNode> pumpPane(WidgetTester tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    book.showProject(project);
    await tester.pumpWidget(_host(SizedBox(width: 400, child: block(focus))));
    return focus;
  }

  paneTest('the first open finds files and Take remembers the choice', (
    tester,
  ) async {
    File('$project/TODO.md').writeAsStringSync('- [ ] root\n');
    Directory('$project/docs').createSync();
    File('$project/docs/backlog.md').writeAsStringSync('- [ ] docs\n');
    await pumpPane(tester);

    expect(find.text('Found TODO.md. Keep the tasks in it?'), findsOneWidget);
    expect(
      find.text('Found docs/backlog.md. Keep the tasks in it?'),
      findsOneWidget,
    );
    expect(find.byType(TodoRows), findsNothing);

    await tester.tap(find.text('Take').last);
    await tester.pump();
    expect(window.layout.todoFiles, {project: '$project/docs/backlog.md'});

    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().isNotEmpty,
    );
    await tester.pump();
    expect(find.text('docs'), findsOneWidget);
  });

  paneTest('a file taken and then gone is not offered again', (tester) async {
    File('$project/TODO.md').writeAsStringSync('- [ ] root\n');
    Directory('$project/docs').createSync();
    final taken = File('$project/docs/backlog.md')
      ..writeAsStringSync('- [ ] docs\n');
    await pumpPane(tester);
    await tester.tap(find.text('Take').last);
    await tester.pump();
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().isNotEmpty,
    );
    // The file is read at once and again once its folder's watch hears: a
    // deletion in the middle of that read has it try again after a pause,
    // which the fake clock never lets pass.
    final document = book.open(taken.path);
    await settleTodoIo(tester, () => document.reads >= 2);

    taken.deleteSync();
    await settleTodoIo(
      tester,
      () => find.text('File not found: ${taken.path}').evaluate().isNotEmpty,
    );

    expect(find.text('File not found: ${taken.path}'), findsOneWidget);
    expect(
      find.text('Found docs/backlog.md. Keep the tasks in it?'),
      findsNothing,
    );
    expect(find.text('Found TODO.md. Keep the tasks in it?'), findsOneWidget);
  });

  paneTest('a project with nothing found says so and offers the rest', (
    tester,
  ) async {
    await pumpPane(tester);
    final name = project.substring(project.lastIndexOf('/') + 1);

    expect(find.text('$name has no task file.'), findsOneWidget);
    expect(find.text('Take'), findsNothing);
    expect(find.text('Choose file…'), findsOneWidget);

    panels.file = '$project/notes.md';
    File(panels.file!).writeAsStringSync('- [ ] picked\n');
    await tester.tap(find.text('Choose file…'));
    await tester.pump();
    expect(panels.asked, ['file $project']);
    expect(window.layout.todoFiles, {project: '$project/notes.md'});
  });

  /// `docs/backlog.md`, To Do: «Синхронный `findTodoFiles` в обработчике
  /// событий (сетевые диски)».
  paneTest('the offer stands while the files are looked for, and an answer '
      'for a project left is dropped', (tester) async {
    File('$project/TODO.md').writeAsStringSync('- [ ] root\n');
    final other = Directory.systemTemp
        .createTempSync('todo_pane_other')
        .resolveSymbolicLinksSync();
    addTearDown(() => Directory(other).deleteSync(recursive: true));
    final looks = <String, Completer<TodoFound>>{};
    book = TodoBook(
      settle: const Duration(hours: 1),
      finder: (project) => (looks[project] = Completer()).future,
    );
    String name(String path) => path.substring(path.lastIndexOf('/') + 1);

    /// The finder answers [project]'s last look; what the answer set going
    /// is let through before the frame.
    Future<void> answer(String project) async {
      looks[project]!.complete(findTodoNow(project));
      await tester.idle();
      await tester.pump();
    }

    await pumpPane(tester);
    expect(looks.keys, [project]);
    expect(find.text('Choose file…'), findsOneWidget);
    expect(find.text('Take'), findsNothing);
    expect(find.text('${name(project)} has no task file.'), findsNothing);

    book.showProject(other);
    await tester.pump();
    expect(looks.keys, [project, other]);
    await answer(project);
    expect(find.text('Take'), findsNothing, reason: 'the project left');

    await answer(other);
    expect(find.text('${name(other)} has no task file.'), findsOneWidget);

    book.showProject(project);
    await tester.pump();
    expect(find.text('${name(other)} has no task file.'), findsNothing);
    await answer(project);
    expect(find.text('Found TODO.md. Keep the tasks in it?'), findsOneWidget);
  });

  paneTest('an offer turned to another project drops the answer it asked '
      'before', (tester) async {
    File('$project/TODO.md').writeAsStringSync('- [ ] root\n');
    final other = Directory.systemTemp
        .createTempSync('todo_pane_other')
        .resolveSymbolicLinksSync();
    addTearDown(() => Directory(other).deleteSync(recursive: true));
    final looks = <String, Completer<TodoFound>>{};
    book = TodoBook(
      settle: const Duration(hours: 1),
      finder: (project) => (looks[project] = Completer()).future,
    );
    Widget offer(String project) => _host(
      TodoProjectOffer(
        book: book,
        window: window,
        project: project,
        choose: panels.chooser,
      ),
    );

    await tester.pumpWidget(offer(project));
    await tester.pumpWidget(offer(other));
    expect(looks.keys, [project, other]);
    looks[project]!.complete(findTodoNow(project));
    await tester.idle();
    await tester.pump();
    expect(find.text('Take'), findsNothing);

    looks[other]!.complete(findTodoNow(other));
    await tester.idle();
    await tester.pump();
    final name = other.substring(other.lastIndexOf('/') + 1);
    expect(find.text('$name has no task file.'), findsOneWidget);
  });

  paneTest('a look that fails finds nothing', (tester) async {
    book = TodoBook(
      settle: const Duration(hours: 1),
      finder: (_) => Future.error(const FileSystemException('disk gone')),
    );
    await pumpPane(tester);
    await tester.idle();
    await tester.pump();
    final name = project.substring(project.lastIndexOf('/') + 1);
    expect(find.text('$name has no task file.'), findsOneWidget);
    expect(find.text('Choose file…'), findsOneWidget);
  });

  test(
    'the book looks on an isolate of its own and finds what is there',
    () async {
      Directory('$project/docs').createSync();
      File('$project/docs/backlog.md').writeAsStringSync('- [ ] docs\n');
      // A repository of its own inside the project: its file is not moved.
      Directory('$project/sub/.git').createSync(recursive: true);
      File('$project/sub/tasks.md').writeAsStringSync('- [ ] sub\n');
      expect(TodoBook().find, findTodoApart);

      final found = await findTodoApart(project);
      expect(found.files, [
        '$project/docs/backlog.md',
        '$project/sub/tasks.md',
      ]);
      expect(found.free, {'$project/docs/backlog.md'});
    },
  );

  paneTest('Close remembers that the project needs no tasks', (tester) async {
    await pumpPane(tester);
    await tester.tap(find.text('Close'));
    await tester.pump();

    expect(window.layout.todoFiles, {project: null});
  });

  paneTest('Create takes an existing file without writing to it', (
    tester,
  ) async {
    final file = File('$project/todo.md')..writeAsStringSync('keep\n');
    final before = DateTime(2020);
    file.setLastModifiedSync(before);
    panels.newFile = file.path;
    await pumpPane(tester);

    await tester.tap(find.text('Create…'));
    await tester.pump();
    expect(panels.asked, ['new $project TODO.md']);
    expect(window.layout.todoFiles, {project: file.path});
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().isNotEmpty,
    );

    expect(file.readAsStringSync(), 'keep\n');
    expect(file.lastModifiedSync(), before);
  });

  paneTest('Create makes a new file empty', (tester) async {
    panels.newFile = '$project/tasks.md';
    await pumpPane(tester);

    await tester.tap(find.text('Create…'));
    await tester.pump();

    expect(File('$project/tasks.md').readAsStringSync(), '');
    expect(window.layout.todoFiles, {project: '$project/tasks.md'});
  });

  paneTest('a file gone says where it was and offers the files again', (
    tester,
  ) async {
    window.setTodoFile(project, '$project/gone.md');
    await pumpPane(tester);
    await settleTodoIo(
      tester,
      () => find.text('File not found: $project/gone.md').evaluate().isNotEmpty,
    );

    expect(find.text('File not found: $project/gone.md'), findsOneWidget);
    expect(find.text('Choose file…'), findsOneWidget);
    expect(find.byType(TodoRows), findsNothing);
  });

  paneTest('a file not in UTF-8 is not opened', (tester) async {
    File('$project/todo.md').writeAsBytesSync([0x2d, 0x20, 0xff, 0xfe]);
    window.setTodoFile(project, '$project/todo.md');
    await pumpPane(tester);
    final says = 'todo.md is not UTF-8 and cannot be opened here';
    await settleTodoIo(tester, () => find.text(says).evaluate().isNotEmpty);

    expect(find.text(says), findsOneWidget);
    expect(find.byType(TodoRows), findsNothing);
  });

  /// The owner's word of 2026-11-02 took the pane and its question away:
  /// a plain list is made tasks by the block's ⋯.
  paneTest('a list without boxes, taken, is shown as its tasks', (
    tester,
  ) async {
    File('$project/backlog.md').writeAsStringSync('- a\n');
    await pumpPane(tester);
    await tester.tap(find.text('Take'));
    await tester.pump();
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().isNotEmpty,
    );

    expect(find.text('Make'), findsNothing);
    expect(find.text('No tasks'), findsNothing);
    expect(find.text('a'), findsOneWidget);
    expect(book.open('$project/backlog.md').text, '- a\n');
  });

  paneTest('a todo.txt file is shown with a warning', (tester) async {
    File('$project/todo.txt')
        .writeAsStringSync('(A) call\nx 2026-10-01 done\n');
    window.setTodoFile(project, '$project/todo.txt');
    await pumpPane(tester);
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().isNotEmpty,
    );

    expect(
      find.text(
        'todo.txt is a todo.txt file, not a Markdown checklist: it will have '
        'no boxes.',
      ),
      findsOneWidget,
    );
  });

  paneTest('two consoles share the tasks', (tester) async {
    final file = File('$project/todo.md')..writeAsStringSync('- [ ] a\n');
    window.setTodoFile(project, file.path);
    final focuses = [FocusNode(), FocusNode()];
    for (final focus in focuses) {
      addTearDown(focus.dispose);
    }
    book.showProject(project);
    await tester.pumpWidget(
      _host(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final focus in focuses) Expanded(child: block(focus)),
          ],
        ),
      ),
    );
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().length == 2,
    );

    final newTask = find.byKey(const Key('todo-new'));
    await tester.tap(newTask.first);
    await tester.enterText(newTask.first, 'b');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(find.text('b'), findsNWidgets(2));
    expect(file.readAsStringSync(), '- [ ] a\n', reason: 'not saved yet');
    expect(focuses.first.hasFocus, isTrue, reason: '«New task» is on focus');
  });

  /// Two blocks of [project] side by side.
  Future<void> pumpTwo(WidgetTester tester) async {
    final focuses = [FocusNode(), FocusNode()];
    for (final focus in focuses) {
      addTearDown(focus.dispose);
    }
    book.showProject(project);
    await tester.pumpWidget(
      _host(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final focus in focuses) Expanded(child: block(focus)),
          ],
        ),
      ),
    );
  }

  paneTest('Move to TODO.md moves a plain list and both consoles follow', (
    tester,
  ) async {
    Directory('$project/docs').createSync();
    final from = File('$project/docs/tasks.md')
      ..writeAsStringSync('- a\n- b\n');
    await pumpTwo(tester);
    expect(find.text('Move to TODO.md'), findsNWidgets(2));

    await tester.tap(find.text('Move to TODO.md').first);
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().length == 2 && !from.existsSync(),
    );

    final todo = '$project/TODO.md';
    expect(File(todo).readAsStringSync(), '- a\n- b\n');
    expect(from.existsSync(), isFalse);
    expect(window.layout.todoFiles, {project: todo});
    final document = book.open(todo);
    for (final rows in tester.widgetList<TodoRows>(find.byType(TodoRows))) {
      expect(identical(rows.document, document), isTrue);
    }
    expect(find.text('a'), findsNWidgets(2));
    expect(find.textContaining('Make'), findsNothing, reason: 'tasks already');
  });

  /// The block of [project] over docs/tasks.md holding [text], read.
  Future<TodoDocument> pumpTasks(WidgetTester tester, String text) async {
    Directory('$project/docs').createSync();
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync(text);
    window.setTodoFile(project, from);
    await pumpPane(tester);
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().isNotEmpty,
    );
    return book.open(from);
  }

  /// Moves docs/tasks.md as the block's ⋯ would, and waits for the rows of
  /// TODO.md.
  Future<TodoDocument> moveTasks(WidgetTester tester) async {
    final todo = '$project/TODO.md';
    TodoMoved? moved;
    unawaited(
      moveTodoFile(
        book,
        window,
        project,
        '$project/docs/tasks.md',
      ).then((done) => moved = done),
    );
    await settleTodoIo(tester, () => moved != null);
    expect(moved, TodoMoved.moved);
    await tester.pump();
    await tester.pump();
    final next = book.open(todo);
    expect(
      identical(tester.widget<TodoRows>(find.byType(TodoRows)).document, next),
      isTrue,
    );
    return next;
  }

  paneTest('a task being typed stays in New task over the move', (
    tester,
  ) async {
    await pumpTasks(tester, '- [ ] a\n');
    final field = find.byKey(const Key('todo-new'));
    await tester.tap(field);
    await tester.enterText(field, 'half');
    await tester.pump();

    final next = await moveTasks(tester);

    expect(tester.widget<TextField>(field).controller!.text, 'half');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(next.text, '- [ ] a\n- half\n');
  });

  paneTest('words being edited in a row go to TODO.md over the move', (
    tester,
  ) async {
    await pumpTasks(tester, '- a\n- [ ] b\n');
    await tester.tap(find.byKey(const Key('todo-item-1')));
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byKey(const Key('todo-edit')), 'bee');
    await tester.pump();

    final next = await moveTasks(tester);
    await tester.pump();

    expect(next.text, '- a\n- [ ] bee\n');
    await runTodoIo(tester, next.flush);
    expect(File('$project/TODO.md').readAsStringSync(), '- a\n- [ ] bee\n');
  });

  paneTest('Move to TODO.md is not offered over another TODO.md', (
    tester,
  ) async {
    File('$project/TODO.md').writeAsStringSync('- [ ] root\n');
    Directory('$project/docs').createSync();
    File('$project/docs/tasks.md').writeAsStringSync('- a\n');
    await pumpPane(tester);

    expect(find.text('Take'), findsNWidgets(2));
    expect(find.text('Move to TODO.md'), findsNothing);
  });

  paneTest('an old file left behind is said over the rows', (tester) async {
    final docs = Directory('$project/docs')..createSync();
    File('${docs.path}/tasks.md').writeAsStringSync('- a\n');
    Process.runSync('chmod', ['555', docs.path]);
    addTearDown(() => Process.runSync('chmod', ['755', docs.path]));
    await pumpPane(tester);

    await tester.tap(find.text('Move to TODO.md'));
    const says =
        'Moved to TODO.md, but docs/tasks.md could not be deleted: both files '
        'are there now';
    await settleTodoIo(
      tester,
      () =>
          find.text(says).evaluate().isNotEmpty &&
          find.byType(TodoRows).evaluate().isNotEmpty,
    );

    expect(find.text(says), findsOneWidget);
    expect(File('$project/TODO.md').readAsStringSync(), '- a\n');
    expect(File('${docs.path}/tasks.md').readAsStringSync(), '- a\n');
    expect(window.layout.todoFiles, {project: '$project/TODO.md'});
    expect(
      tester.getTopLeft(find.text(says)).dy,
      lessThan(tester.getTopLeft(find.text('a')).dy),
    );
  });

  paneTest('a file that cannot be written is said over the rows, which '
      'stay', (tester) async {
    final file = File('$project/TODO.md')..writeAsStringSync('- [ ] a\n');
    window.setTodoFile(project, file.path);
    await pumpPane(tester);
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().isNotEmpty,
    );

    final document = book.open(file.path);
    Process.runSync('chmod', ['444', file.path]);
    addTearDown(() => Process.runSync('chmod', ['644', file.path]));
    document.edit('- [ ] mine\n');
    await runTodoIo(tester, document.flush);
    await tester.pump();

    final says = find.byKey(const Key('todo-write-failed'));
    expect(says, findsOneWidget);
    expect(
      tester.widget<Text>(says).data,
      startsWith('TODO.md could not be written: '),
    );
    expect(find.textContaining('File not found'), findsNothing);
    expect(find.text('mine'), findsOneWidget, reason: 'the rows stay');
    expect(
      tester.getTopLeft(says).dy,
      lessThan(tester.getTopLeft(find.text('mine')).dy),
    );

    Process.runSync('chmod', ['644', file.path]);
    await runTodoIo(tester, document.flush);
    await tester.pump();
    expect(says, findsNothing);
    expect(file.readAsStringSync(), '- [ ] mine\n');
  });

  paneTest('the tasks are rows, under the conflict bar in a conflict', (
    tester,
  ) async {
    final file = File('$project/todo.md')
      ..writeAsStringSync('- [ ] a\n- [ ] b\n');
    window.setTodoFile(project, file.path);
    await pumpPane(tester);
    await settleTodoIo(
      tester,
      () => find.byType(TodoRows).evaluate().isNotEmpty,
    );
    expect(find.byType(TodoRows), findsOneWidget);
    expect(find.text('a'), findsOneWidget);
    expect(find.byType(TodoConflictBar), findsNothing);

    final document = book.open(file.path);
    document.edit('- [ ] mine\n- [ ] b\n');
    await runTodoIo(tester, () async {
      file.writeAsStringSync('- [ ] theirs\n- [ ] b\n');
      await document.flush();
    });
    await tester.pump();
    expect(document.state, isA<TodoConflict>());

    expect(find.text('The file changed outside'), findsOneWidget);
    expect(find.text('mine'), findsOneWidget, reason: 'the rows stay');
    expect(
      tester.getTopLeft(find.byType(TodoConflictBar)).dy,
      lessThan(tester.getTopLeft(find.text('mine')).dy),
    );
    expect(
      find.text('The file changed outside: choose in the To Do by the console'),
      findsNothing,
      reason: 'the choice is here',
    );

    await tester.tap(find.text('Take the file'));
    await tester.pump();
    expect(document.text, '- [ ] theirs\n- [ ] b\n');
    expect(find.text('theirs'), findsOneWidget);
    expect(find.byType(TodoConflictBar), findsNothing);
  });
}
