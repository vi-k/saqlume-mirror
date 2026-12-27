import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/project/watched_file.dart';

import '../support/watched_file_harness.dart';

void main() {
  late Directory root;
  late String dir;
  late String path;
  late List<WatchedFiles> kept;

  WatchedFiles files({
    Duration rewatch = const Duration(seconds: 2),
    FolderWatcher? watcher,
  }) {
    // Without a watcher of its own, the suite's, which looks
    // (`flutter_test_config.dart`): all files of a case on one watcher, so
    // that a witness hears what the file under test would. The cases of
    // macOS's own events are `watched_file_events_test.dart` (task 253).
    final files = WatchedFiles(rewatch: rewatch, watcher: watcher);
    kept.add(files);
    return files;
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('watched_file');
    dir = root.path;
    path = '$dir/notes.md';
    File(path).writeAsStringSync('a\n');
    kept = [];
  });

  tearDown(() {
    for (final files in kept) {
      files.dispose();
    }
    root.deleteSync(recursive: true);
  });

  test('one file per path, let go with its last hold', () {
    final held = files();
    final file = held.hold(path);
    expect(identical(held.hold(path), file), isTrue);
    expect(identical(held.hold('$dir/other.md'), file), isFalse);
    held.release(path);
    expect(identical(held.hold(path), file), isTrue);
    held
      ..release(path)
      ..release(path);
    expect(identical(held.hold(path), file), isFalse);
    // One never held is nothing to let go.
    held.release('$dir/none.md');
  }, timeout: watchWait);

  test('a file is read when it is held', () async {
    final file = await loaded(files().hold(path));
    expect(file.state, WatchedFileState.ready);
    expect(file.text, 'a\n');
    expect(file.path, path);
  }, timeout: watchWait);

  // A watch whose start keeps it from hearing for 30 s, as a busy fseventsd
  // kept it 15 s on 2026-12-12: its first look waits that long.
  FolderWatcher slowWatcher() => FolderWatcher(
    events: false,
    every: const Duration(milliseconds: 100),
    firstLookAfter: const Duration(seconds: 30),
  );

  test('a file is read before its folder\'s watch hears', () async {
    final took = Stopwatch()..start();
    final file = await loaded(files(watcher: slowWatcher()).hold(path));
    expect(took.elapsed, lessThan(const Duration(seconds: 10)));
    expect(file.state, WatchedFileState.ready);
    expect(file.text, 'a\n');
  }, timeout: watchWait);

  test('a change before the watch hears is read once it does', () async {
    final file = await loaded(files(watcher: slowWatcher()).hold(path));
    File(path).writeAsStringSync('b\n');
    await settleWatch(() => file.text == 'b\n');
    expect(file.state, WatchedFileState.ready);
  }, timeout: watchWait);

  test('an outside change is read, a file emptied for good too', () async {
    final file = await loaded(files().hold(path));
    File(path).writeAsStringSync('c\n');
    await settleWatch(() => file.text == 'c\n');
    File(path).writeAsStringSync('');
    await settleWatch(() => file.text.isEmpty);
    expect(file.state, WatchedFileState.ready);
  }, timeout: watchWait);

  test('a file written over under a read is read again', () async {
    final file = await loaded(files().hold(path));
    // The second write lands after the read has the bytes of the first, as
    // one did beside a re-read on 2026-11-15: the file is longer now, and
    // the bytes read are of no file that is there.
    final texts = <String>[];
    file
      ..addListener(() => texts.add(file.text))
      ..afterRead = () {
        file.afterRead = null;
        File(path).writeAsStringSync('b\nc\n');
      };
    File(path).writeAsStringSync('b\n');
    await settleWatch(() => file.text == 'b\nc\n');
    expect(texts, ['b\nc\n']);
  }, timeout: watchWait);

  test('missing and not utf-8', () async {
    final held = files();
    expect(
      (await loaded(held.hold('$dir/none.md'))).state,
      WatchedFileState.missing,
    );
    final bad = '$dir/bad.md';
    File(bad).writeAsBytesSync([0xC3, 0x28]);
    expect((await loaded(held.hold(bad))).state, WatchedFileState.notUtf8);
  }, timeout: watchWait);

  test('a file that stops being utf-8 keeps its last text', () async {
    final file = await loaded(files().hold(path));
    File(path).writeAsBytesSync([0xC3, 0x28]);
    await settleWatch(() => file.state == WatchedFileState.notUtf8);
    expect(file.text, 'a\n');
    File(path).writeAsStringSync('b\n');
    await settleWatch(() => file.state == WatchedFileState.ready);
    expect(file.text, 'b\n');
  }, timeout: watchWait);

  // A long file is decoded in an isolate (a log of 18 MB held the window
  // half a second): read as a short one is, its breaks and all.
  test('a long file reads as a short one, decoded away', () async {
    final long = '$dir/long.log';
    final line = 'entry ${'é' * 40} ${'x' * 60}';
    final lines = [for (var i = 0; i < 4000; i++) '$i $line'];
    File(long).writeAsStringSync('${lines.join('\r\n')}\r\n');
    expect(File(long).lengthSync(), greaterThan(256 * 1024));
    final file = await loaded(files().hold(long));
    expect(file.state, WatchedFileState.ready);
    expect(file.text, '${lines.join('\n')}\n');

    final reads = file.reads;
    File(long).writeAsStringSync('${lines.reversed.join('\n')}\n');
    await settleWatch(
      () => file.reads > reads && file.text.startsWith('3999 '),
    );
    expect(file.text, '${lines.reversed.join('\n')}\n');

    File(long).writeAsBytesSync([...utf8.encode(lines.join('\n')), 0xC3, 0x28]);
    await settleWatch(() => file.state == WatchedFileState.notUtf8);
    final bad = '$dir/long-bad.log';
    File(bad).writeAsBytesSync([...utf8.encode(lines.join('\n')), 0xC3, 0x28]);
    expect((await loaded(files().hold(bad))).state, WatchedFileState.notUtf8);
  }, timeout: watchWait);

  group('as if macOS lost every event of the folder (task 210)', () {
    /// A watcher that hears no event of the system's: its backstop alone
    /// tells what changed.
    FolderWatcher blind() => FolderWatcher(
      events: false,
      every: const Duration(milliseconds: 100),
      treeEvery: const Duration(milliseconds: 100),
    );

    test('an outside change is read', () async {
      final file = await loaded(files(watcher: blind()).hold(path));
      File(path).writeAsStringSync('c\n');
      await settleWatch(() => file.text == 'c\n');
      expect(file.state, WatchedFileState.ready);
    }, timeout: watchWait);

    test('a deleted file is missing until it comes back', () async {
      final file = await loaded(files(watcher: blind()).hold(path));
      File(path).deleteSync();
      await settleWatch(() => file.state == WatchedFileState.missing);
      File(path).writeAsStringSync('a\n');
      await settleWatch(() => file.state == WatchedFileState.ready);
      expect(file.text, 'a\n');
    }, timeout: watchWait);

    test('a folder deleted and made again is watched again', () async {
      final inner = Directory('$dir/inner')..createSync();
      final inside = '${inner.path}/notes.md';
      File(inside).writeAsStringSync('a\n');
      final file = await loaded(files(watcher: blind()).hold(inside));
      inner.deleteSync(recursive: true);
      await settleWatch(() => file.state == WatchedFileState.missing);
      inner.createSync();
      File(inside).writeAsStringSync('b\n');
      await settleWatch(() => file.text == 'b\n');
      expect(file.state, WatchedFileState.ready);
    }, timeout: watchWait);
  });

  test('a deleted file is missing until it comes back', () async {
    final file = await loaded(files().hold(path));
    File(path).deleteSync();
    await settleWatch(() => file.state == WatchedFileState.missing);
    expect(file.text, 'a\n', reason: 'the last text stays');
    File(path).writeAsStringSync('a\n');
    await settleWatch(() => file.state == WatchedFileState.ready);
    expect(file.text, 'a\n');
  }, timeout: watchWait);

  /// A file kept elsewhere and linked into the project: a change made to it
  /// through its own path is heard in its own folder only, never in the
  /// link's.
  test('a file that is a link hears the file it leads to', () async {
    final shared = Directory('$dir/shared')..createSync();
    final real = File('${shared.path}/notes.md')..writeAsStringSync('a\n');
    final project = Directory('$dir/project')..createSync();
    final link = Link('${project.path}/notes.md')..createSync(real.path);
    final file = await loaded(files().hold(link.path));
    expect(file.text, 'a\n');

    real.writeAsStringSync('b\n');
    await settleWatch(() => file.text == 'b\n');

    // Led to another file, the link is followed there.
    final other = Directory('$dir/other')..createSync();
    final next = File('${other.path}/notes.md')..writeAsStringSync('c\n');
    link.updateSync(next.path);
    await settleWatch(() => file.text == 'c\n');
    next.writeAsStringSync('d\n');
    await settleWatch(() => file.text == 'd\n');
    final witness = await loaded(files().hold(real.path));
    real.writeAsStringSync('gone\n');
    await witnessed(witness, 'gone\n');
    expect(file.text, 'd\n', reason: 'the old file is not followed');
  }, timeout: watchWait);

  test('one file under two paths is heard by both', () async {
    final link = Link('$dir/linked.md')..createSync(path);
    final held = files();
    final byPath = await loaded(held.hold(path));
    final byLink = await loaded(held.hold(link.path));
    File(path).writeAsStringSync('b\n');
    await settleWatch(() => byPath.text == 'b\n' && byLink.text == 'b\n');
  }, timeout: watchWait);

  test('let go or disposed, a file is followed no more', () async {
    final held = files();
    final let = await loaded(held.hold(path));
    held.release(path);
    final still = await loaded(held.hold(path));
    kept.remove(held);
    held.dispose();
    final witness = await loaded(files().hold(path));
    File(path).writeAsStringSync('outside\n');
    // Nothing is told, which would throw after dispose.
    await witnessed(witness, 'outside\n');
    expect(let.text, 'a\n');
    expect(still.text, 'a\n');
    expect(() => held.hold(path), throwsStateError);
  }, timeout: watchWait);

  test('every change of the text or the state is told, and nothing '
      'else', () async {
    final file = files().hold(path);
    var news = 0;
    file.addListener(() => news++);
    await loaded(file);
    expect(news, 1);
    final reads = file.reads;
    // Written again as it is.
    File(path).writeAsStringSync('a\n');
    await heard(file, reads);
    expect(news, 1);
    File(path).writeAsStringSync('b\n');
    await settleWatch(() => file.text == 'b\n');
    expect(news, 2);
    File(path).deleteSync();
    await settleWatch(() => file.state == WatchedFileState.missing);
    expect(news, 3);
  }, timeout: watchWait);

  test('a fixed text is of no file', () async {
    final fixed = WatchedFile.fixed(path, 'as it was\n');
    addTearDown(fixed.dispose);
    expect(fixed.state, WatchedFileState.ready);
    final witness = await loaded(files().hold(path));
    File(path).writeAsStringSync('b\n');
    await witnessed(witness, 'b\n');
    expect(fixed.text, 'as it was\n');
  }, timeout: watchWait);
}
