@Tags(['fsevents'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/todo/todo_book.dart';

import '../support/todo_book_harness.dart';

/// A book's life with macOS's own folder events: a file renamed over by
/// another editor, a folder gone and made again, a folder that comes late.
/// The other cases of the book are `todo_book_test.dart`, on the suite's
/// watcher that looks; these run alone, after the suite, by their tag
/// (`scripts/check.sh`, task 253). The watcher looks too, every two seconds,
/// as the window's does: a lost event is found by the look.
void main() {
  late Directory root;
  late String dir;
  late String path;
  late List<TodoBook> books;

  final events = FolderWatcher();

  TodoBook newBook({Duration rewatch = const Duration(seconds: 2)}) {
    final book = TodoBook(
      settle: Duration.zero,
      rewatch: rewatch,
      watcher: events,
    );
    books.add(book);
    return book;
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('todo_book_events');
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

  test('a file renamed over by another editor is still followed', () async {
    final doc = await loaded(newBook().open(path));
    File('$dir/tmp').writeAsStringSync('- [ ] d\n');
    File('$dir/tmp').renameSync(path);
    await settleWatch(() => doc.text == '- [ ] d\n');
    // And the next save of that editor too.
    File('$dir/tmp').writeAsStringSync('- [ ] e\n');
    File('$dir/tmp').renameSync(path);
    await settleWatch(() => doc.text == '- [ ] e\n');
  }, timeout: bookWait);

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
  }, timeout: bookWait);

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
  }, timeout: bookWait);
}
