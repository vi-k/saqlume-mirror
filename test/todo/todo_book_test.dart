import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/todo/todo_book.dart';

/// Directory watching on macOS is FSEvents and comes late, so the cases wait
/// for what they expect instead of sleeping a fixed time.
const _wait = Timeout(Duration(seconds: 90));

/// Polls every 20 ms, up to a minute, until [until] holds. The folder's
/// events come through `fseventsd`, and beside other builds they came later
/// than the three, then the ten seconds this once waited (tasks 178 and
/// 180).
Future<void> settleWatch(bool Function() until) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (!until()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('the watch did not settle in 60 s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Until [doc] has taken in a read of its file past the first [reads]
/// ([TodoDocument.reads]): the folder's event of what was written since has
/// come and been handled. A case where nothing is meant to happen waits for
/// this, not for a fixed time, which passes as well when the event comes
/// late, under load, after the case has looked.
Future<void> heard(TodoDocument doc, int reads) =>
    settleWatch(() => doc.reads > reads);

/// Until [witness], open on a file in a book of its own, reads [text]: the
/// folder's event of the write has come to the process. For a case where no
/// read of its own document is meant to come.
Future<void> witnessed(TodoDocument witness, String text) =>
    settleWatch(() => witness.text == text);

/// [doc] once it is no longer loading.
Future<TodoDocument> loaded(TodoDocument doc) async {
  await settleWatch(() => doc.state is! TodoLoading);
  return doc;
}

void main() {
  late Directory root;
  late String dir;
  late String path;
  late List<TodoBook> books;

  // The book with macOS's own folder events, as in the window: the suite's
  // shared watcher only looks (`flutter_test_config.dart`), and how a book
  // lives with the events is what these cases are about.
  final events = FolderWatcher();

  TodoBook newBook({
    Duration settle = Duration.zero,
    Duration rewatch = const Duration(seconds: 2),
    FolderWatcher? watcher,
  }) {
    final book = TodoBook(
      settle: settle,
      rewatch: rewatch,
      watcher: watcher ?? events,
    );
    books.add(book);
    return book;
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('todo_book');
    dir = root.path;
    path = '$dir/TODO.md';
    File(path).writeAsStringSync('- [ ] a\n');
    books = [];
  });

  tearDown(() async {
    for (final book in books) {
      await book.dispose();
    }
    root.deleteSync(recursive: true);
  });

  test('one document per path', () {
    final book = newBook();
    expect(identical(book.open(path), book.open(path)), isTrue);
    expect(identical(book.open(path), book.open('$dir/other.md')), isFalse);
  }, timeout: _wait);

  test('a held document is let go with its last hold', () {
    final book = newBook();
    final held = book.hold(path);
    expect(identical(book.hold(path), held), isTrue);
    book.release(path);
    expect(identical(book.hold(path), held), isTrue);
    book
      ..release(path)
      ..release(path);
    expect(identical(book.hold(path), held), isFalse);
  }, timeout: _wait);

  test('a document opened is kept past its holds', () {
    final book = newBook();
    final opened = book.open(path);
    expect(identical(book.hold(path), opened), isTrue);
    book.release(path);
    expect(identical(book.open(path), opened), isTrue);
    expect(identical(book.hold(path), opened), isTrue);
  }, timeout: _wait);

  test('a document closed past the book is not handed out again', () async {
    final book = newBook();
    final closed = await loaded(book.open(path));
    await closed.close();
    File(path).writeAsStringSync('- [ ] b\n');

    final doc = await loaded(book.open(path));
    expect(identical(doc, closed), isFalse);
    expect(doc.text, '- [ ] b\n');
    doc.edit('- [ ] c\n');
    await doc.flush();
    expect(File(path).readAsStringSync(), '- [ ] c\n');
  }, timeout: _wait);

  test('a file emptied for good reads empty', () async {
    final doc = await loaded(newBook().open(path));
    File(path).writeAsStringSync('');
    await settleWatch(() => doc.text.isEmpty);
    expect(doc.state, isA<TodoReady>());
  }, timeout: _wait);

  test('a file is read on open', () async {
    final doc = await loaded(newBook().open(path));
    expect(doc.state, isA<TodoReady>());
    expect(doc.text, '- [ ] a\n');
    expect(doc.path, path);
  }, timeout: _wait);

  test('an edit is written after the settle, bytes kept', () async {
    File(path)
        .writeAsBytesSync([0xEF, 0xBB, 0xBF, ...utf8.encode('- [ ] a\r\n')]);
    final doc = await loaded(newBook().open(path));
    expect(doc.text, '- [ ] a\n');
    doc.edit('- [x] a\n');
    await doc.flush();
    expect(File(path).readAsBytesSync(), [
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode('- [x] a\r\n'),
    ]);
  }, timeout: _wait);

  test('an edit lands by itself once the settle has passed', () async {
    final doc = await loaded(
      newBook(settle: const Duration(seconds: 1)).open(path),
    );
    doc.edit('- [x] a\n');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(File(path).readAsStringSync(), '- [ ] a\n');
    await settleWatch(() => File(path).readAsStringSync() == '- [x] a\n');
  }, timeout: _wait);

  test('typing again puts the write off', () async {
    final doc = await loaded(
      newBook(settle: const Duration(seconds: 1)).open(path),
    );
    doc.edit('- [ ] ab\n');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    doc.edit('- [ ] abc\n');
    // Past the first edit's settle, inside the second's.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(File(path).readAsStringSync(), '- [ ] a\n');
    await settleWatch(() => File(path).readAsStringSync() == '- [ ] abc\n');
  }, timeout: _wait);

  test('own write is not news', () async {
    final doc = await loaded(newBook().open(path));
    doc.edit('- [ ] b\n');
    await doc.flush();
    final reads = doc.reads;
    var news = 0;
    doc.addListener(() => news++);
    await heard(doc, reads);
    expect(doc.state, isA<TodoReady>());
    expect(doc.text, '- [ ] b\n');
    expect(news, 0);
  }, timeout: _wait);

  test('own write is not news while the next edit waits', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] b\n');
    await doc.flush();
    final reads = doc.reads;
    doc.edit('- [ ] b\n- [ ] c\n');
    await heard(doc, reads);
    expect(doc.state, isA<TodoReady>());
    expect(doc.text, '- [ ] b\n- [ ] c\n');
    // The echo of the first write is not merged and written back early.
    expect(File(path).readAsStringSync(), '- [ ] b\n');
  }, timeout: _wait);

  test('an outside change is read when nothing is pending', () async {
    final doc = await loaded(newBook().open(path));
    File(path).writeAsStringSync('- [ ] c\n');
    await settleWatch(() => doc.text == '- [ ] c\n');
    expect(doc.state, isA<TodoReady>());
  }, timeout: _wait);

  test('external change while dirty merges different lines', () async {
    File(path).writeAsStringSync('- [ ] a\n- [ ] b\n');
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [x] a\n- [ ] b\n');
    File(path).writeAsStringSync('- [ ] a\n- [ ] b\n- [ ] c\n');
    await settleWatch(() => doc.text == '- [x] a\n- [ ] b\n- [ ] c\n');
    expect(doc.state, isA<TodoReady>());
    await settleWatch(
      () => File(path).readAsStringSync() == '- [x] a\n- [ ] b\n- [ ] c\n',
    );
  }, timeout: _wait);

  test('external change while dirty on the same line keeps both', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] mine\n');
    File(path).writeAsStringSync('- [ ] theirs\n');
    await settleWatch(() => doc.state is TodoConflict);
    expect((doc.state as TodoConflict).outside, '- [ ] theirs\n');
    expect(doc.text, '- [ ] mine\n');
    await doc.flush(); // a conflict writes nothing
    expect(File(path).readAsStringSync(), '- [ ] theirs\n');
    doc.keepMine();
    expect(doc.state, isA<TodoReady>());
    await doc.flush();
    expect(File(path).readAsStringSync(), '- [ ] mine\n');
  }, timeout: _wait);

  test('a conflict can take the outside file', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] mine\n');
    File(path).writeAsStringSync('- [ ] theirs\n');
    await settleWatch(() => doc.state is TodoConflict);
    doc.takeOutside();
    expect(doc.state, isA<TodoReady>());
    expect(doc.text, '- [ ] theirs\n');
    await doc.flush();
    expect(File(path).readAsStringSync(), '- [ ] theirs\n');
    // Nothing is pending any more: the next outside change is simply read.
    File(path).writeAsStringSync('- [ ] next\n');
    await settleWatch(() => doc.text == '- [ ] next\n');
  }, timeout: _wait);

  test('a file written over under a read is read again', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] mine\n');
    // The write lands after the read has its bytes, as one did beside a
    // re-read on 2026-11-15: the read holds the old file, and the file is
    // longer now. Taken as they are, the old bytes say nothing changed, and
    // the edit went over the outside write.
    doc.afterRead = () {
      doc.afterRead = null;
      File(path).writeAsStringSync('- [ ] theirs\n- [ ] b\n');
    };
    await doc.flush();
    expect(doc.state, isA<TodoConflict>());
    expect((doc.state as TodoConflict).outside, '- [ ] theirs\n- [ ] b\n');
    expect(File(path).readAsStringSync(), '- [ ] theirs\n- [ ] b\n');
  }, timeout: _wait);

  test('typing during a conflict waits for the choice', () async {
    final doc = await loaded(newBook().open(path));
    doc.edit('- [ ] mine\n');
    // The settle is zero, so only the conflict holds the write back.
    File(path).writeAsStringSync('- [ ] theirs\n');
    await settleWatch(() => doc.state is TodoConflict);
    doc.edit('- [ ] mine more\n');
    await Future<void>.delayed(Duration.zero); // the zero settle's turn
    await doc.flush();
    expect(doc.state, isA<TodoConflict>());
    expect(File(path).readAsStringSync(), '- [ ] theirs\n');
    doc.keepMine();
    await doc.flush();
    expect(File(path).readAsStringSync(), '- [ ] mine more\n');
  }, timeout: _wait);

  test('a file renamed over by another editor is still followed', () async {
    final doc = await loaded(newBook().open(path));
    File('$dir/tmp').writeAsStringSync('- [ ] d\n');
    File('$dir/tmp').renameSync(path);
    await settleWatch(() => doc.text == '- [ ] d\n');
    // And the next save of that editor too.
    File('$dir/tmp').writeAsStringSync('- [ ] e\n');
    File('$dir/tmp').renameSync(path);
    await settleWatch(() => doc.text == '- [ ] e\n');
  }, timeout: _wait);

  test('a write keeps the file itself', () async {
    final doc = await loaded(newBook().open(path));
    final link = '$dir/link.md';
    Link(link).createSync(path);
    final hard = '$dir/hard.md';
    Process.runSync('ln', [path, hard]);
    doc.edit('- [x] a\n');
    await doc.flush();
    expect(File(hard).readAsStringSync(), '- [x] a\n');
    expect(File(link).readAsStringSync(), '- [x] a\n');
  }, timeout: _wait);

  test('missing and not utf-8', () async {
    final book = newBook();
    expect((await loaded(book.open('$dir/none.md'))).state, isA<TodoMissing>());
    final bad = '$dir/bad.md';
    File(bad).writeAsBytesSync([0xC3, 0x28]);
    expect((await loaded(book.open(bad))).state, isA<TodoNotUtf8>());
  }, timeout: _wait);

  // A long file is decoded in an isolate (a log of 18 MB held the window
  // half a second): read as a short one is, its breaks and all.
  test('a long file reads as a short one, decoded away', () async {
    final long = '$dir/long.log';
    final line = 'entry ${'é' * 40} ${'x' * 60}';
    final lines = [for (var i = 0; i < 4000; i++) '$i $line'];
    File(long).writeAsStringSync('${lines.join('\r\n')}\r\n');
    expect(File(long).lengthSync(), greaterThan(256 * 1024));
    final doc = await loaded(newBook().open(long));
    expect(doc.state, isA<TodoReady>());
    expect(doc.text, '${lines.join('\n')}\n');

    final reads = doc.reads;
    File(long).writeAsStringSync('${lines.reversed.join('\n')}\n');
    await settleWatch(() => doc.reads > reads && doc.text.startsWith('3999 '));
    expect(doc.text, '${lines.reversed.join('\n')}\n');

    File(long).writeAsBytesSync([...utf8.encode(lines.join('\n')), 0xC3, 0x28]);
    await settleWatch(() => doc.state is TodoNotUtf8);
    final bad = '$dir/long-bad.log';
    File(bad).writeAsBytesSync([...utf8.encode(lines.join('\n')), 0xC3, 0x28]);
    expect((await loaded(newBook().open(bad))).state, isA<TodoNotUtf8>());
  }, timeout: _wait);

  group('as if macOS lost every event of the folder (task 210)', () {
    /// A watcher that hears no event of the system's: its backstop alone
    /// tells what changed.
    FolderWatcher blind() => FolderWatcher(
      events: false,
      every: const Duration(milliseconds: 100),
      treeEvery: const Duration(milliseconds: 100),
    );

    test('an outside change is read when nothing is pending', () async {
      final doc = await loaded(newBook(watcher: blind()).open(path));
      File(path).writeAsStringSync('- [ ] c\n');
      await settleWatch(() => doc.text == '- [ ] c\n');
      expect(doc.state, isA<TodoReady>());
    }, timeout: _wait);

    test('a deleted file is missing until it comes back', () async {
      final doc = await loaded(newBook(watcher: blind()).open(path));
      File(path).deleteSync();
      await settleWatch(() => doc.state is TodoMissing);
      File(path).writeAsStringSync('- [ ] a\n');
      await settleWatch(() => doc.state is TodoReady);
      expect(doc.text, '- [ ] a\n');
    }, timeout: _wait);

    test('a folder deleted and made again is watched again', () async {
      final inner = Directory('$dir/inner')..createSync();
      final file = '${inner.path}/TODO.md';
      File(file).writeAsStringSync('- [ ] a\n');
      final doc = await loaded(newBook(watcher: blind()).open(file));
      inner.deleteSync(recursive: true);
      await settleWatch(() => doc.state is TodoMissing);
      inner.createSync();
      File(file).writeAsStringSync('- [ ] b\n');
      await settleWatch(() => doc.text == '- [ ] b\n');
      expect(doc.state, isA<TodoReady>());
    }, timeout: _wait);
  });

  test('a deleted file is missing until it comes back', () async {
    final doc = await loaded(newBook().open(path));
    File(path).deleteSync();
    await settleWatch(() => doc.state is TodoMissing);
    File(path).writeAsStringSync('- [ ] a\n');
    await settleWatch(() => doc.state is TodoReady);
    expect(doc.text, '- [ ] a\n');
  }, timeout: _wait);

  /// A file kept elsewhere and linked into the project: a change made to it
  /// through its own path is heard in its own folder only, never in the
  /// link's.
  test('a task file that is a link hears the file it leads to', () async {
    final shared = Directory('$dir/shared')..createSync();
    final real = File('${shared.path}/TODO.md')..writeAsStringSync('- [ ] a\n');
    final project = Directory('$dir/project')..createSync();
    final link = Link('${project.path}/TODO.md')..createSync(real.path);
    final book = newBook();
    final doc = await loaded(book.open(link.path));
    expect(doc.text, '- [ ] a\n');

    real.writeAsStringSync('- [ ] b\n');
    await settleWatch(() => doc.text == '- [ ] b\n');

    // Led to another file, the link is followed there.
    final other = Directory('$dir/other')..createSync();
    final next = File('${other.path}/TODO.md')..writeAsStringSync('- [ ] c\n');
    link.updateSync(next.path);
    await settleWatch(() => doc.text == '- [ ] c\n');
    next.writeAsStringSync('- [ ] d\n');
    await settleWatch(() => doc.text == '- [ ] d\n');
    final witness = await loaded(newBook().open(real.path));
    real.writeAsStringSync('- [ ] gone\n');
    await witnessed(witness, '- [ ] gone\n');
    expect(doc.text, '- [ ] d\n', reason: 'the old file is not followed');
  }, timeout: _wait);

  /// Two projects with one file, one by its path and one by a link: two
  /// documents, each hearing what the other writes.
  test('one file under two paths: each document hears the other', () async {
    final link = Link('$dir/linked.md')..createSync(path);
    final book = newBook();
    final byPath = await loaded(book.open(path));
    final byLink = await loaded(book.open(link.path));

    byLink.edit('- [ ] a\n- [ ] from the link\n');
    await byLink.flush();
    await settleWatch(() => byPath.text == '- [ ] a\n- [ ] from the link\n');

    byPath.edit('- [x] a\n- [ ] from the link\n');
    await byPath.flush();
    await settleWatch(() => byLink.text == '- [x] a\n- [ ] from the link\n');
    expect(FileSystemEntity.isLinkSync(link.path), isTrue);
  }, timeout: _wait);

  test('a folder deleted and made again is watched again', () async {
    final folder = Directory('$dir/project')..createSync();
    final file = File('${folder.path}/TODO.md')..writeAsStringSync('- [ ] a\n');
    final book = newBook(rewatch: const Duration(milliseconds: 100));
    final doc = await loaded(book.open(file.path));

    // macOS ends the watch of a folder that goes.
    folder.deleteSync(recursive: true);
    await settleWatch(() => doc.state is TodoMissing);

    folder.createSync();
    file.writeAsStringSync('- [ ] back\n');
    await settleWatch(
      () => doc.state is TodoReady && doc.text == '- [ ] back\n',
    );

    // Watched again, not read once: a later change is heard too.
    file.writeAsStringSync('- [ ] later\n');
    await settleWatch(() => doc.text == '- [ ] later\n');
  }, timeout: _wait);

  test('a folder not there at the start is watched once it comes', () async {
    final folder = Directory('$dir/later');
    final file = File('${folder.path}/TODO.md');
    final book = newBook(rewatch: const Duration(milliseconds: 100));
    final doc = await loaded(book.open(file.path));
    expect(doc.state, isA<TodoMissing>());

    folder.createSync();
    file.writeAsStringSync('- [ ] new\n');
    await settleWatch(
      () => doc.state is TodoReady && doc.text == '- [ ] new\n',
    );
  }, timeout: _wait);

  test(
    'an edit waiting on a folder that went goes to it once it is back',
    () async {
      final folder = Directory('$dir/project')..createSync();
      final file = File('${folder.path}/TODO.md')
        ..writeAsStringSync('- [ ] a\n');
      final book = newBook(
        settle: const Duration(hours: 1),
        rewatch: const Duration(milliseconds: 100),
      );
      final doc = await loaded(book.open(file.path));
      doc.edit('- [ ] mine\n');

      folder.deleteSync(recursive: true);
      await doc.flush();
      expect(doc.state, isA<TodoMissing>());
      expect(file.existsSync(), isFalse);

      folder.createSync();
      await settleWatch(
        () => file.existsSync() && file.readAsStringSync() == '- [ ] mine\n',
      );
      await settleWatch(() => doc.state is TodoReady);
    },
    timeout: _wait,
  );

  test('an edit waiting on a folder made again before the backstop looked goes '
      'to it (task 210, review round 1)', () async {
    final folder = Directory('$dir/project')..createSync();
    final file = File('${folder.path}/TODO.md')..writeAsStringSync('- [ ] a\n');
    // Hears no event of the system's, as if macOS lost them, and looks
    // only once the case has made the folder again.
    final watcher = FolderWatcher(
      events: false,
      every: const Duration(seconds: 2),
    );
    final book = newBook(
      settle: const Duration(hours: 1),
      rewatch: const Duration(hours: 1),
      watcher: watcher,
    );
    final doc = await loaded(book.open(file.path));
    doc.edit('- [ ] mine\n');

    folder.deleteSync(recursive: true);
    await doc.flush();
    expect(doc.state, isA<TodoMissing>());
    folder.createSync();

    await settleWatch(
      () => file.existsSync() && file.readAsStringSync() == '- [ ] mine\n',
    );
    await settleWatch(() => doc.state is TodoReady);
  }, timeout: _wait);

  test('an edit waiting on a folder whose event of coming back is lost goes to '
      'it (task 210, review round 2)', () async {
    final folder = Directory('$dir/project')..createSync();
    final file = File('${folder.path}/TODO.md')..writeAsStringSync('- [ ] a\n');
    // Hears only the events the case gives it, and looks only at first.
    final watcher = FolderWatcher(
      events: false,
      every: const Duration(hours: 1),
    );
    final book = newBook(
      settle: const Duration(hours: 1),
      rewatch: const Duration(milliseconds: 100),
      watcher: watcher,
    );
    final doc = await loaded(book.open(file.path));
    doc.edit('- [ ] mine\n');

    folder.deleteSync(recursive: true);
    await doc.flush();
    expect(doc.state, isA<TodoMissing>());
    // The file's going told while the folder is still gone, and its
    // coming back never.
    await watcher.hear(folder.path, file.path);
    await pumpEventQueue();
    folder.createSync();

    await settleWatch(
      () => file.existsSync() && file.readAsStringSync() == '- [ ] mine\n',
    );
    await settleWatch(() => doc.state is TodoReady);
  }, timeout: _wait);

  test('an edit the file came back with waits for no folder: the next edit '
      'waits its settle (task 210, review round 2)', () async {
    final folder = Directory('$dir/project')..createSync();
    final file = File('${folder.path}/TODO.md')..writeAsStringSync('- [ ] a\n');
    final watcher = FolderWatcher(
      events: false,
      every: const Duration(hours: 1),
    );
    final book = newBook(
      settle: const Duration(hours: 1),
      rewatch: const Duration(hours: 1),
      watcher: watcher,
    );
    final doc = await loaded(book.open(file.path));
    doc.edit('- [ ] mine\n');
    folder.deleteSync(recursive: true);
    await doc.flush();
    expect(doc.state, isA<TodoMissing>());

    // The file comes back with the edit itself.
    folder.createSync();
    file.writeAsStringSync('- [ ] mine\n');
    await watcher.hear(folder.path, file.path);
    await settleWatch(() => doc.state is TodoReady);

    doc.edit('- [ ] next\n');
    await watcher.hear(folder.path, file.path);
    await pumpEventQueue(times: 50);
    expect(file.readAsStringSync(), '- [ ] mine\n');
  }, timeout: _wait);

  test('an edit waiting on the folder a link leads to tries no write until it '
      'is back (task 210, review round 3)', () async {
    final folder = Directory('$dir/project')..createSync();
    final away = Directory('$dir/away')..createSync();
    File('${away.path}/TODO.md').writeAsStringSync('- [ ] a\n');
    final file = '${folder.path}/TODO.md';
    Link(file).createSync('${away.path}/TODO.md');
    final watcher = FolderWatcher(
      events: false,
      every: const Duration(hours: 1),
    );
    final book = newBook(
      settle: const Duration(hours: 1),
      rewatch: const Duration(milliseconds: 50),
      watcher: watcher,
    );
    final doc = await loaded(book.open(file));
    doc.edit('- [ ] mine\n');

    away.deleteSync(recursive: true);
    await doc.flush();
    expect(doc.state, isA<TodoMissing>());
    final states = <Type>[];
    doc.addListener(() => states.add(doc.state.runtimeType));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(states, isEmpty, reason: 'no try at a folder that is not there');

    away.createSync();
    await settleWatch(
      () =>
          File('${away.path}/TODO.md').existsSync() &&
          File('${away.path}/TODO.md').readAsStringSync() == '- [ ] mine\n',
    );
  }, timeout: _wait);

  test('a file deleted under an unsaved edit is written again', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] mine\n');
    File(path).deleteSync();
    await doc.close();
    expect(File(path).readAsStringSync(), '- [ ] mine\n');
  }, timeout: _wait);

  test('a file deleted under an edit the watch saw is written again', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] mine\n');
    File(path).deleteSync();
    await settleWatch(() => doc.state is TodoMissing);
    await doc.flush();
    expect(File(path).readAsStringSync(), '- [ ] mine\n');
    expect(doc.state, isA<TodoReady>());
  }, timeout: _wait);

  test('a file that cannot be written stays ready, says why and keeps the '
      'edit for the next write', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    Process.runSync('chmod', ['444', path]);
    addTearDown(() => Process.runSync('chmod', ['644', path]));

    doc.edit('- [ ] mine\n');
    await doc.flush();

    expect(doc.state, isA<TodoReady>());
    expect(doc.writeFailure, isNotNull);
    expect(doc.text, '- [ ] mine\n');
    expect(File(path).readAsStringSync(), '- [ ] a\n');

    Process.runSync('chmod', ['644', path]);
    await doc.flush();

    expect(File(path).readAsStringSync(), '- [ ] mine\n');
    expect(doc.writeFailure, isNull);
    expect(doc.state, isA<TodoReady>());
  }, timeout: _wait);

  test('a file rewritten without a pause holds a write back only so '
      'long', () async {
    File(path).writeAsStringSync('- [ ] a\n- [ ] keep\n- [ ] n0\n');
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    var n = 0;
    var rewriting = true;
    // Rewrites the last line between every two reads of the document, each
    // time whole: a write in place cuts the file first, and on a slow runner
    // the reads kept meeting it cut, past their rereads, and took a conflict
    // (CI, 2026-12-08). Cut files have cases of their own above.
    Future<void> rewrite() async {
      while (rewriting) {
        n++;
        File('$path.next')
          ..writeAsStringSync('- [ ] a\n- [ ] keep\n- [ ] n$n\n')
          ..renameSync(path);
        await Future<void>.delayed(Duration.zero);
      }
    }

    doc.edit('- [ ] mine\n- [ ] keep\n- [ ] n0\n');
    final rewriter = rewrite();
    await doc.flush().timeout(const Duration(seconds: 5));
    rewriting = false;
    await rewriter;

    expect(doc.state, isA<TodoReady>());
    expect(doc.text, startsWith('- [ ] mine\n'), reason: 'still pending');
    await doc.flush();
    expect(
      File(path).readAsStringSync(),
      '- [ ] mine\n- [ ] keep\n- [ ] n$n\n',
    );
  }, timeout: _wait);

  test('a deleted file without an edit stays deleted', () async {
    final doc = await loaded(newBook().open(path));
    File(path).deleteSync();
    await settleWatch(() => doc.state is TodoMissing);
    await doc.close();
    expect(File(path).existsSync(), isFalse);
  }, timeout: _wait);

  test('a file that stops being utf-8 is not written over', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] mine\n');
    File(path).writeAsBytesSync([0xC3, 0x28]);
    await settleWatch(() => doc.state is TodoNotUtf8);
    await doc.flush();
    expect(File(path).readAsBytesSync(), [0xC3, 0x28]);
    File(path).writeAsStringSync('- [ ] a\n- [ ] b\n');
    // Mine is still pending and merges with what came back.
    await settleWatch(() => doc.state is! TodoNotUtf8);
    expect(doc.state, isA<TodoConflict>());
  }, timeout: _wait);

  test('flush writes what is pending', () async {
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] e\n');
    await doc.flush();
    expect(File(path).readAsStringSync(), '- [ ] e\n');
  }, timeout: _wait);

  // The outside write lands just before the save, before its folder event:
  // the save itself sees it, merges and writes the merge in the same step.
  for (final (name, finish) in [
    ('flush', (TodoDocument doc) => doc.flush()),
    ('close', (TodoDocument doc) => doc.close()),
  ]) {
    test('$name writes the merge with a change not yet seen', () async {
      File(path).writeAsStringSync('- [ ] a\n- [ ] b\n');
      final doc = await loaded(
        newBook(settle: const Duration(hours: 1)).open(path),
      );
      doc.edit('- [x] a\n- [ ] b\n');
      File(path).writeAsStringSync('- [ ] a\n- [ ] b\n- [ ] c\n');
      await finish(doc);
      expect(File(path).readAsStringSync(), '- [x] a\n- [ ] b\n- [ ] c\n');
      expect(doc.text, '- [x] a\n- [ ] b\n- [ ] c\n');
    }, timeout: _wait);
  }

  test('closing in a conflict writes both sides between markers', () async {
    File(path).writeAsStringSync('- [ ] a\r\n- [ ] b\r\n');
    final doc = await loaded(
      newBook(settle: const Duration(hours: 1)).open(path),
    );
    doc.edit('- [ ] mine\n- [ ] b\n- [ ] more\n');
    // The close itself finds the conflict: the watch has not told yet.
    File(path).writeAsStringSync('- [ ] theirs\r\n- [ ] b\r\n');
    await doc.close();
    expect(
      File(path).readAsStringSync(),
      '<<<<<<< Saqlume\r\n- [ ] mine\r\n=======\r\n- [ ] theirs\r\n'
      '>>>>>>> TODO.md\r\n- [ ] b\r\n- [ ] more\r\n',
    );
  }, timeout: _wait);

  test('flushAll in a conflict writes the markers and shows them', () async {
    final book = newBook(settle: const Duration(hours: 1));
    final doc = await loaded(book.open(path));
    doc.edit('- [ ] mine\n');
    File(path).writeAsStringSync('- [ ] theirs\n');
    await settleWatch(() => doc.state is TodoConflict);
    await book.flushAll();
    final reads = doc.reads;
    const both =
        '<<<<<<< Saqlume\n- [ ] mine\n=======\n- [ ] theirs\n'
        '>>>>>>> TODO.md\n';
    expect(File(path).readAsStringSync(), both);
    expect(doc.state, isA<TodoReady>());
    expect(doc.text, both);
    await heard(doc, reads);
    expect(doc.state, isA<TodoReady>());
  }, timeout: _wait);

  test('flushAll and dispose write what is pending', () async {
    final book = newBook(settle: const Duration(hours: 1));
    final other = '$dir/other.md';
    File(other).writeAsStringSync('');
    final doc = await loaded(book.open(path));
    final second = await loaded(book.open(other));
    doc.edit('- [ ] f\n');
    second.edit('- [ ] g\n');
    await book.flushAll();
    expect(File(path).readAsStringSync(), '- [ ] f\n');
    expect(File(other).readAsStringSync(), '- [ ] g\n');
    doc.edit('- [ ] h\n');
    books.remove(book);
    await book.dispose();
    expect(File(path).readAsStringSync(), '- [ ] h\n');
    // A closed document follows the file no more.
    final witness = await loaded(newBook().open(path));
    File(path).writeAsStringSync('- [ ] i\n');
    await witnessed(witness, '- [ ] i\n');
    expect(doc.text, '- [ ] h\n');
  }, timeout: _wait);

  test('a disposed document follows the file no more', () async {
    final doc = await loaded(newBook().open(path));
    doc.dispose();
    final witness = await loaded(newBook().open(path));
    File(path).writeAsStringSync('- [ ] outside\n');
    // Nothing is told, which would throw after dispose.
    await witnessed(witness, '- [ ] outside\n');
    expect(doc.text, '- [ ] a\n');
    doc.edit('- [ ] late\n');
    await doc.flush();
    expect(File(path).readAsStringSync(), '- [ ] outside\n');
  }, timeout: _wait);

  test('a disposed book opens nothing', () async {
    final book = newBook();
    books.remove(book);
    await book.dispose();
    expect(() => book.open(path), throwsStateError);
  }, timeout: _wait);

  test('every change of the text or the state is told', () async {
    final doc = newBook(settle: const Duration(hours: 1)).open(path);
    var news = 0;
    doc.addListener(() => news++);
    await loaded(doc);
    expect(news, 1);
    doc.edit('- [ ] mine\n');
    expect(news, 2);
    File(path).writeAsStringSync('- [ ] theirs\n');
    await settleWatch(() => doc.state is TodoConflict);
    expect(news, 3);
    doc.keepMine();
    expect(news, 4);
  }, timeout: _wait);

  test('the shown project', () {
    final book = newBook();
    var news = 0;
    book.addListener(() => news++);
    expect(book.shownProject, isNull);
    book.showProject('/p');
    expect(book.shownProject, '/p');
    book.showProject('/p');
    expect(news, 1, reason: 'the same project again is no news');
    book.showProject('/q');
    expect(book.shownProject, '/q');
    expect(news, 2);
  }, timeout: _wait);

  test("the shown console's folder and job, for the Git block", () {
    final book = newBook();
    var news = 0;
    book.addListener(() => news++);
    book.showProject('/p', folder: '/p/.claude/worktrees/w', job: 'a1b2c3d4');
    expect(book.shownFolder, '/p/.claude/worktrees/w');
    expect(book.shownJob, 'a1b2c3d4');
    book.showProject('/p', folder: '/p', job: 'a1b2c3d4');
    expect(book.shownFolder, '/p');
    expect(news, 2, reason: 'another folder of the same project is news');
    book.showProject(null, folder: '/p', job: 'a1b2c3d4');
    expect(book.shownFolder, isNull);
    expect(book.shownJob, isNull, reason: 'no session, no folder of one');
  }, timeout: _wait);

  /// The owner's word of 2026-10-30, «ToDo должен показывать только
  /// из открытой сессии».
  test('no session shown is no project, and takes no task', () {
    final book = newBook();
    var news = 0;
    book.addListener(() => news++);
    final sent = <String>[];
    bool send(String task, {required bool send, void Function()? onDropped}) {
      sent.add(task);
      return true;
    }

    book.showProject('/p', send: send);
    expect(book.shownSend, isNotNull);
    book.shownSend!('task', send: true);
    expect(sent, ['task']);
    expect(news, 1);

    book.showProject(null, send: send);
    expect(book.shownProject, isNull);
    expect(book.shownSend, isNull, reason: 'no session to send to');
    expect(news, 2);
    book.showProject(null);
    expect(news, 2, reason: 'none again is no news');
  }, timeout: _wait);

  /// The owner's word of 2026-10-30, «нужна отмена действий».
  test(
    'undo takes the edits back one by one, and redo puts them again',
    () async {
      final doc = await loaded(
        newBook(settle: const Duration(hours: 1)).open(path),
      );
      expect(doc.canUndo, isFalse);
      doc
        ..edit('- [x] a\n')
        ..edit('- [x] a\n- [ ] b\n');
      expect(doc.canUndo, isTrue);
      expect(doc.canRedo, isFalse);

      expect(doc.undo(), isTrue);
      expect(doc.text, '- [x] a\n');
      expect(doc.undo(), isTrue);
      expect(doc.text, '- [ ] a\n');
      expect(doc.canUndo, isFalse);
      expect(doc.undo(), isFalse);

      expect(doc.redo(), isTrue);
      expect(doc.text, '- [x] a\n');
      expect(doc.canRedo, isTrue);
      doc.edit('- [x] a\n- [ ] c\n');
      expect(doc.canRedo, isFalse, reason: 'a new edit starts a new way');
      expect(doc.undo(), isTrue);
      expect(doc.text, '- [x] a\n');

      await doc.flush();
      expect(File(path).readAsStringSync(), '- [x] a\n');
    },
    timeout: _wait,
  );

  /// The owner's choice of 2026-10-30: «Отменить только моё».
  test('undo after an outside change takes back only the own edit', () async {
    File(path).writeAsStringSync('- [ ] a\n- [ ] b\n- [ ] c\n- [ ] d\n');
    final doc = await loaded(newBook().open(path));
    doc.edit('- [x] a\n- [ ] b\n- [ ] c\n- [ ] d\n');
    await doc.flush();
    File(path).writeAsStringSync('- [x] a\n- [ ] b\n- [ ] c\n- [x] d\n');
    await settleWatch(() => doc.text.endsWith('- [x] d\n'));

    expect(doc.undo(), isTrue);
    expect(doc.text, '- [ ] a\n- [ ] b\n- [ ] c\n- [x] d\n');
    expect(doc.redo(), isTrue);
    expect(doc.text, '- [x] a\n- [ ] b\n- [ ] c\n- [x] d\n');
  }, timeout: _wait);

  test('undo leaves an edit whose lines were changed outside since, and '
      'forgets it', () async {
    File(path).writeAsStringSync('- [ ] a\n- [ ] b\n- [ ] c\n- [ ] d\n');
    final doc = await loaded(newBook().open(path));
    doc
      ..edit('- [ ] a\n- [ ] b\n- [ ] c\n- [x] d\n')
      ..edit('- [x] a\n- [ ] b\n- [ ] c\n- [x] d\n');
    await doc.flush();
    File(path).writeAsStringSync('- [x] a2\n- [ ] b\n- [ ] c\n- [x] d\n');
    await settleWatch(() => doc.text.startsWith('- [x] a2\n'));

    expect(doc.undo(), isFalse);
    expect(doc.text, '- [x] a2\n- [ ] b\n- [ ] c\n- [x] d\n');
    expect(doc.canUndo, isTrue, reason: 'the edit before it is still there');
    expect(doc.undo(), isTrue);
    expect(doc.text, '- [x] a2\n- [ ] b\n- [ ] c\n- [ ] d\n');
  }, timeout: _wait);
}
