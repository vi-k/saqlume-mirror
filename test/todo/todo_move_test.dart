import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/todo/todo_text.dart';

/// Directory watching on macOS is FSEvents and comes late, so the cases wait
/// for what they expect instead of sleeping a fixed time.
const _wait = Timeout(Duration(seconds: 90));

/// Polls every 20 ms, up to a minute, until [until] holds: beside other
/// builds `fseventsd` told an event more than three seconds late (tasks 178
/// and 180). Without a condition, long enough for the folder events of what
/// was just done to be handled, if they come in time; a case waiting so
/// checks only what an event coming late would not change.
Future<void> _settle([bool Function()? until]) async {
  if (until == null) {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    return;
  }
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (!until()) {
    if (DateTime.now().isAfter(deadline)) fail('did not settle in 60 s');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<TodoDocument> _loaded(TodoDocument document) async {
  await _settle(() => document.state is! TodoLoading);
  return document;
}

/// The inode of [path], which a rename keeps and a new file does not.
String _inode(String path) =>
    (Process.runSync('stat', ['-f', '%i', path]).stdout as String).trim();

void _chmod(String mode, String path) {
  final done = Process.runSync('chmod', [mode, path]);
  expect(done.exitCode, 0, reason: '${done.stderr}');
}

void main() {
  late Directory root;
  late String project;
  late String todo;
  late List<TodoBook> books;
  late List<String> written;

  /// The window's other projects and their files, as `todoFiles` has them.
  late Map<String, String?> kept;

  TodoBook newBook() {
    final book = TodoBook(settle: const Duration(hours: 1));
    books.add(book);
    return book;
  }

  /// [TodoBook.move] of [from]; [then] runs once TODO.md is written, before
  /// the old file is deleted.
  Future<TodoMoved> move(TodoBook book, String from, {void Function()? then}) =>
      book.move(
        project: project,
        from: from,
        kept: kept,
        onWritten: (to) {
          written.add(to);
          then?.call();
        },
      );

  bool canMove(TodoBook book, String from) =>
      book.canMove(project, from, kept: kept);

  setUp(() {
    root = Directory.systemTemp.createTempSync('todo_move');
    project = '${root.resolveSymbolicLinksSync()}/project';
    todo = '$project/TODO.md';
    Directory('$project/docs').createSync(recursive: true);
    books = [];
    written = [];
    kept = {};
  });

  tearDown(() async {
    for (final book in books) {
      await book.dispose();
    }
    _chmod('755', project);
    _chmod('755', '$project/docs');
    root.deleteSync(recursive: true);
  });

  test('a plain list moves to TODO.md as it is, the old file gone', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('# Later\n- a\n  - b\n- [x] c\n');
    final book = newBook();
    expect(canMove(book, from), isTrue);

    expect(await move(book, from), TodoMoved.moved);

    // Its items are tasks already, without boxes: the owner's word of
    // 2026-11-13, «не переводить имеющийся список на [ ]».
    const tasks = '# Later\n- a\n  - b\n- [x] c\n';
    expect(File(todo).readAsStringSync(), tasks);
    expect(File(from).existsSync(), isFalse);
    expect(written, [todo]);
    expect(book.moveNote(project), isNull);
    final document = await _loaded(book.open(todo));
    expect(document.text, tasks);
  }, timeout: _wait);

  test(
    'a root todo.md becomes TODO.md by a change of case',
    () async {
      final from = '$project/todo.md';
      File(from).writeAsStringSync('- a\n- b\n');
      final caseless = File(todo).existsSync();
      final before = _inode(from);
      final book = newBook();
      expect(canMove(book, from), caseless);
      if (!caseless) return markTestSkipped('the disk tells case apart');

      expect(await move(book, from), TodoMoved.moved);

      expect(
        Directory(project)
            .listSync()
            .map((entity) => entity.path.substring(project.length + 1))
            .where((name) => name != 'docs'),
        ['TODO.md'],
      );
      expect(File(todo).readAsStringSync(), '- a\n- b\n');
      expect(_inode(todo), before, reason: 'renamed, not written anew');
      expect(written, [todo]);
    },
    timeout: _wait,
    tags: 'macos',
  );

  test(
    'the case is changed first, the tasks filled after it',
    () async {
      final from = '$project/todo.md';
      final long = List.filled(20, 'word').join(' ');
      File(from).writeAsStringSync('- $long\n');
      if (!File(todo).existsSync()) {
        return markTestSkipped('the disk tells case apart');
      }
      // The rename goes through; the write of the filled tasks, an edit,
      // does not.
      _chmod('444', from);
      final book = newBook();

      expect(await move(book, from), TodoMoved.moved);

      expect(
        Directory(project)
            .listSync()
            .map((entity) => entity.path.substring(project.length + 1))
            .where((name) => name != 'docs'),
        ['TODO.md'],
      );
      expect(File(todo).readAsStringSync(), '- $long\n', reason: 'as it was');
      expect(
        book.open(todo).text,
        '- ${List.filled(15, 'word').join(' ')}\n'
        '  ${List.filled(5, 'word').join(' ')}\n',
        reason: 'the edit is pending',
      );
      _chmod('644', todo);
    },
    timeout: _wait,
    tags: 'macos',
  );

  test('a press over another TODO.md moves nothing and says why', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    File(todo).writeAsStringSync('- [ ] mine\n');
    final book = newBook();

    expect(canMove(book, from), isFalse);
    expect(canMove(book, todo), isFalse);
    expect(await move(book, from), TodoMoved.notMoved);

    expect(File(todo).readAsStringSync(), '- [ ] mine\n');
    expect(File(from).readAsStringSync(), '- a\n');
    expect(written, isEmpty);
    final note = book.moveNote(project)!;
    expect((note.from, note.trouble), (from, TodoMoveTrouble.taken));
  }, timeout: _wait);

  test('a file gone, or the project folder with it, is said gone', () async {
    final book = newBook();
    final from = '$project/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final document = book.open(from);
    await document.flush();
    File(from).deleteSync();

    expect(await move(book, from), TodoMoved.notMoved);
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.gone);

    Directory(project).deleteSync(recursive: true);
    expect(await move(book, '$project/backlog.md'), TodoMoved.notMoved);
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.gone);
    // Back for the tear-down, which gives the folders their mode again.
    Directory('$project/docs').createSync(recursive: true);
  }, timeout: _wait);

  test('a file outside the project is not moved', () async {
    final from = '${root.resolveSymbolicLinksSync()}/notes/todo.md';
    Directory(todoParent(from)).createSync();
    File(from).writeAsStringSync('- a\n');
    final book = newBook();

    expect(canMove(book, from), isFalse);
    expect(await move(book, from), TodoMoved.notMoved);

    expect(File(from).readAsStringSync(), '- a\n');
    expect(File(todo).existsSync(), isFalse);
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.failed);
  }, timeout: _wait);

  test("a file another project keeps is not moved", () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    kept = {project: from, '/elsewhere': from};
    final book = newBook();

    expect(book.mayMove(project, from, kept: kept), isFalse);
    expect(await move(book, from), TodoMoved.notMoved);

    expect(File(from).readAsStringSync(), '- a\n');
    expect(File(todo).existsSync(), isFalse);
    kept = {project: from};
    expect(canMove(book, from), isTrue, reason: 'its own is no bar');
  }, timeout: _wait);

  test('a nested project keeps its own files', () async {
    final sub = '$project/sub';
    Directory(sub).createSync();
    final known = '$sub/TODO.md';
    File(known).writeAsStringSync('- [ ] sub\n');
    kept = {sub: known};
    final book = newBook();
    expect(canMove(book, known), isFalse, reason: 'a project of the window');
    expect(await move(book, known), TodoMoved.notMoved);
    expect(File(known).existsSync(), isTrue);

    final repo = '$project/repo';
    Directory('$repo/.git').createSync(recursive: true);
    File('$repo/tasks.md').writeAsStringSync('- a\n');
    expect(todoMoveFree(project, '$repo/tasks.md'), isFalse);
    expect(canMove(book, '$repo/tasks.md'), isFalse, reason: 'a repository');
    expect(await move(book, '$repo/tasks.md'), TodoMoved.notMoved);
    expect(File('$repo/tasks.md').existsSync(), isTrue);
    expect(File(todo).existsSync(), isFalse);
  }, timeout: _wait);

  test('any file of a known project nested in this one stays', () async {
    final sub = '$project/sub';
    Directory(sub).createSync();
    // The window keeps the sub-project's TODO.md, not this file.
    final from = '$sub/tasks.md';
    File(from).writeAsStringSync('- a\n');
    kept = {sub: '$sub/TODO.md'};
    final book = newBook();

    expect(todoMoveFree(project, from), isTrue, reason: 'no .git there');
    expect(book.mayMove(project, from, kept: kept), isFalse);
    expect(await move(book, from), TodoMoved.notMoved);

    expect(File(from).readAsStringSync(), '- a\n');
    expect(File(todo).existsSync(), isFalse);
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.failed);
  }, timeout: _wait);

  test('a folder with a .git file, a worktree or submodule, stays', () async {
    final worktree = '$project/wt';
    Directory(worktree).createSync();
    File('$worktree/.git').writeAsStringSync('gitdir: /elsewhere/.git\n');
    final from = '$worktree/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final book = newBook();

    expect(todoMoveFree(project, from), isFalse);
    expect(canMove(book, from), isFalse);
    expect(await move(book, from), TodoMoved.notMoved);

    expect(File(from).readAsStringSync(), '- a\n');
    expect(File(todo).existsSync(), isFalse);
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.failed);
  }, timeout: _wait);

  test('a file reached through a linked folder outside stays', () async {
    final notes = '${root.resolveSymbolicLinksSync()}/notes';
    Directory(notes).createSync();
    File('$notes/todo.md').writeAsStringSync('- a\n');
    Link('$project/notes').createSync(notes);
    final from = '$project/notes/todo.md';
    final book = newBook();

    expect(todoMoveFree(project, from), isFalse);
    expect(canMove(book, from), isFalse);
    expect(await move(book, from), TodoMoved.notMoved);

    expect(File('$notes/todo.md').readAsStringSync(), '- a\n');
    expect(File(todo).existsSync(), isFalse);
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.failed);

    // A linked file is the project's: only the link would go.
    final elsewhere = '${root.resolveSymbolicLinksSync()}/elsewhere.md';
    File(elsewhere).writeAsStringSync('- b\n');
    Link('$project/docs/tasks.md').createSync(elsewhere);
    expect(todoMoveFree(project, '$project/docs/tasks.md'), isTrue);
  }, timeout: _wait);

  test('a pending edit made just before the move is in TODO.md', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final book = newBook();
    final document = await _loaded(book.open(from));
    document.edit('- a\n- b\n');

    expect(await move(book, from), TodoMoved.moved);

    expect(File(todo).readAsStringSync(), '- a\n- b\n');
    expect(File(from).existsSync(), isFalse);
  }, timeout: _wait);

  test('edits made while the move runs all go to TODO.md', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- [ ] a\n');
    final book = newBook();
    final old = await _loaded(book.open(from));

    var done = false;
    final moving = move(book, from).whenComplete(() => done = true);
    final typed = <String>[];
    // One edit at every turn of the loop, in each step of the move.
    while (!done) {
      final task = 'e${typed.length}';
      typed.add(task);
      old.edit(appendTodo(old.text, task));
      await Future<void>.delayed(Duration.zero);
    }
    expect(await moving, TodoMoved.moved);
    expect(typed.length, greaterThan(2));
    await old.flush();

    final next = book.open(todo);
    expect(identical(old.movedTo, next), isTrue);
    expect(todoItems(next.text).map((item) => item.text), ['a', ...typed]);
    expect(File(todo).readAsStringSync(), next.text, reason: 'written');
    expect(File(from).existsSync(), isFalse);
  }, timeout: _wait);

  test(
    'the old document hands edits on and never brings its file back',
    () async {
      final from = '$project/docs/tasks.md';
      File(from).writeAsStringSync('- a\n');
      final book = newBook();
      final old = await _loaded(book.open(from));
      old.edit('- a\n- b\n');

      expect(await move(book, from), TodoMoved.moved);
      old.edit('${old.text}- [ ] late\n');
      await old.flush();
      await _settle();
      await book.flushAll();

      expect(File(from).existsSync(), isFalse);
      expect(File(todo).readAsStringSync(), '- a\n- b\n- [ ] late\n');
      final again = book.open(from);
      expect(identical(again, old), isFalse, reason: 'the book let it go');
      await _settle(() => again.state is TodoMissing);
      books.remove(book);
      await book.dispose();
      expect(File(from).existsSync(), isFalse);
    },
    timeout: _wait,
  );

  test('the byte order mark and CRLF go to TODO.md', () async {
    final from = '$project/docs/tasks.md';
    File(from)
        .writeAsBytesSync([0xEF, 0xBB, 0xBF, ...utf8.encode('- a\r\n- b\r\n')]);

    expect(await move(newBook(), from), TodoMoved.moved);

    expect(File(todo).readAsBytesSync(), [
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode('- a\r\n- b\r\n'),
    ]);
  }, timeout: _wait);

  test('a task longer than 80 columns is filled in TODO.md', () async {
    final from = '$project/docs/tasks.md';
    final long = List.filled(20, 'word').join(' ');
    File(from).writeAsStringSync('# Later\n- [ ] $long\n- $long\n');

    expect(await move(newBook(), from), TodoMoved.moved);

    final tail = '  ${List.filled(5, 'word').join(' ')}';
    final head = List.filled(15, 'word').join(' ');
    expect(
      File(todo).readAsStringSync(),
      '# Later\n- [ ] $head\n$tail\n- $head\n$tail\n',
    );
  }, timeout: _wait);

  for (final (index, name) in [
    (0, 'filled'),
    (1, 'next to it'),
    (2, 'below'),
  ]) {
    test('a tick handed on after the move to a task $name merges', () async {
      final from = '$project/docs/tasks.md';
      final long = List.filled(20, 'word').join(' ');
      File(from).writeAsStringSync('- [ ] $long\n- [ ] short\n- [ ] third\n');
      final book = newBook();
      final old = await _loaded(book.open(from));

      expect(await move(book, from), TodoMoved.moved);
      old.edit(toggleTodo(old.text, todoItems(old.text)[index]));
      await old.flush();
      await book.flushAll();

      final text = File(todo).readAsStringSync();
      expect(text, isNot(contains('<<<<<<<')));
      expect(todoItems(text).map((item) => (item.text, item.done)), [
        (long, index == 0),
        ('short', index == 1),
        ('third', index == 2),
      ]);
    }, timeout: _wait);
  }

  test('an old file that cannot be deleted stays beside TODO.md', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    _chmod('555', '$project/docs');
    final book = newBook();

    expect(await move(book, from), TodoMoved.keptBoth);

    expect(File(todo).readAsStringSync(), '- a\n');
    expect(File(from).readAsStringSync(), '- a\n');
    expect(written, [todo]);
    final note = book.moveNote(project)!;
    expect((note.from, note.trouble), (from, TodoMoveTrouble.notDeleted));
    book.forgetMoveNote(project);
    expect(book.moveNote(project), isNull);
  }, timeout: _wait);

  test('an old file written outside at the last moment is kept', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final book = newBook();

    final moved = await move(
      book,
      from,
      then: () => File(from).writeAsStringSync('- a\n- outside\n'),
    );

    expect(moved, TodoMoved.keptBoth);
    expect(File(from).readAsStringSync(), '- a\n- outside\n');
    expect(File(todo).readAsStringSync(), '- a\n');
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.changed);
  }, timeout: _wait);

  test('a TODO.md gone at the last moment keeps the old file', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final book = newBook();

    final moved = await move(book, from, then: () => File(todo).deleteSync());

    expect(moved, TodoMoved.keptBoth);
    expect(File(from).readAsStringSync(), '- a\n', reason: 'the only copy');
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.notDeleted);
  }, timeout: _wait);

  test(
    'a TODO.md written over at the last moment keeps the old file',
    () async {
      final from = '$project/docs/tasks.md';
      File(from).writeAsStringSync('- a\n');
      final book = newBook();

      final moved = await move(
        book,
        from,
        then: () => File(todo).writeAsBytesSync([0x2d, 0x20, 0xff, 0xfe]),
      );

      expect(moved, TodoMoved.keptBoth);
      expect(File(from).readAsStringSync(), '- a\n');
      expect(book.moveNote(project)?.trouble, TodoMoveTrouble.notDeleted);
    },
    timeout: _wait,
  );

  test('an old file that cannot be read at the end is kept', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final book = newBook();

    final moved = await move(book, from, then: () => _chmod('000', from));

    expect(moved, TodoMoved.keptBoth);
    expect(File(from).existsSync(), isTrue);
    expect(File(todo).readAsStringSync(), '- a\n');
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.notDeleted);
    _chmod('644', from);
  }, timeout: _wait);

  test('an old file whose edit cannot be written is not moved, the edit '
      'kept', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final book = newBook();
    final old = await _loaded(book.open(from));
    _chmod('444', from);
    addTearDown(() => _chmod('644', from));
    old.edit('- a\n- b\n');

    expect(await move(book, from), TodoMoved.notMoved);

    expect(File(todo).existsSync(), isFalse);
    expect(File(from).readAsStringSync(), '- a\n');
    expect(old.text, '- a\n- b\n');
    expect(old.writeFailure, isNotNull);
  }, timeout: _wait);

  test('a TODO.md that cannot be written moves nothing, edits kept', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final book = newBook();
    final old = await _loaded(book.open(from));
    old.edit('- a\n- b\n');
    _chmod('555', project);

    final moving = move(book, from);
    // Typed as the move begins: it is written before the file is taken.
    old.edit('- a\n- b\n- c\n');
    expect(await moving, TodoMoved.notMoved);

    expect(File(todo).existsSync(), isFalse);
    expect(File(from).readAsStringSync(), '- a\n- b\n- c\n');
    expect(written, isEmpty);
    final note = book.moveNote(project)!;
    expect((note.from, note.trouble), (from, TodoMoveTrouble.failed));
    expect(identical(book.open(from), old), isTrue, reason: 'it follows on');
    old.edit('- a\n- b\n- c\n- d\n');
    await old.flush();
    expect(File(from).readAsStringSync(), '- a\n- b\n- c\n- d\n');
  }, timeout: _wait);

  test('a file in a conflict is not moved', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- [ ] a\n');
    final book = newBook();
    final document = await _loaded(book.open(from));
    document.edit('- [ ] mine\n');
    File(from).writeAsStringSync('- [ ] theirs\n');
    await document.flush();
    expect(document.state, isA<TodoConflict>());

    expect(canMove(book, from), isFalse);
    expect(await move(book, from), TodoMoved.notMoved);
    expect(File(todo).existsSync(), isFalse);
    expect(book.moveNote(project), isNull, reason: 'the conflict says it');

    document.takeOutside();
    expect(canMove(book, from), isTrue);
  }, timeout: _wait);

  test('a file not in UTF-8 is not moved', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsBytesSync([0x2d, 0x20, 0xff, 0xfe]);
    final book = newBook();

    expect(await move(book, from), TodoMoved.notMoved);

    expect(File(todo).existsSync(), isFalse);
    expect(File(from).readAsBytesSync(), [0x2d, 0x20, 0xff, 0xfe]);
    expect(book.moveNote(project)?.trouble, TodoMoveTrouble.failed);
  }, timeout: _wait);

  test('a quit during a move writes what was typed since the file was taken '
      'to TODO.md', () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsStringSync('- a\n');
    final book = newBook();
    final document = await _loaded(book.open(from));
    // Pending, and written to the old file before the move takes it: undo
    // is there until the document lets go of the file.
    document.edit('- a\n- b\n');
    final moving = move(book, from);
    while (document.canUndo) {
      await Future<void>.delayed(Duration.zero);
    }
    document.edit('- a\n- b\n- c\n');

    await book.flushAll();

    // Read at once, as the app is gone the moment the host has its answer.
    final files = [todo, from].where((path) => File(path).existsSync());
    expect(
      files.map((path) => File(path).readAsStringSync()),
      contains(contains('c')),
      reason: 'the words typed during the move are in a file',
    );
    expect(await moving, TodoMoved.moved);
    expect(File(todo).readAsStringSync(), '- a\n- b\n- c\n');
  }, timeout: _wait);

  for (final (how, spoil) in [
    ('gone', () => File('$project/TODO.md').deleteSync()),
    (
      'not UTF-8',
      () => File('$project/TODO.md')
        ..deleteSync()
        ..writeAsBytesSync([0x2d, 0x20, 0xff, 0xfe]),
    ),
  ]) {
    test('a TODO.md $how before it is read moves nothing, and what was typed '
        'during the move goes to the old file', () async {
      final from = '$project/docs/tasks.md';
      File(from).writeAsStringSync('- a\n');
      final book = newBook();
      final document = await _loaded(book.open(from));
      // Pending, and written to the old file before the move takes it.
      document.edit('- a\n- b\n');
      book.afterMoveWrite = () {
        // Typed once the file is taken, and the TODO.md spoiled before its
        // document reads it.
        document.edit('- a\n- b\n- c\n');
        spoil();
      };
      final moving = move(book, from);

      expect(await moving, TodoMoved.notMoved);

      expect(written, isEmpty, reason: 'the layout keeps the old file');
      expect(book.moveNote(project)?.trouble, TodoMoveTrouble.failed);
      expect(identical(book.open(from), document), isTrue);
      await document.flush();
      expect(File(from).readAsStringSync(), '- a\n- b\n- c\n');
    }, timeout: _wait);
  }

  test('a document a view took during a move that failed stays the '
      "view's", () async {
    final from = '$project/docs/tasks.md';
    File(from).writeAsBytesSync([0x2d, 0x20, 0xff, 0xfe]);
    final book = newBook();

    final moving = move(book, from);
    // Opened by the move alone; a view takes it before the move is over.
    final seen = book.open(from);
    var told = 0;
    seen.addListener(() => told++);

    expect(await moving, TodoMoved.notMoved);

    expect(identical(book.open(from), seen), isTrue, reason: 'still the one');
    File(from).writeAsStringSync('- a\n');
    await _settle(() => seen.state is TodoReady);
    expect(seen.text, '- a\n');
    expect(told, greaterThan(0));
  }, timeout: _wait);
}
