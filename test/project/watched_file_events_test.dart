@Tags(['fsevents'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/project/watched_file.dart';

import '../support/watched_file_harness.dart';

/// A file followed by macOS's own folder events: one renamed over by an
/// editor, a folder gone and made again, a folder that comes late. The other
/// cases are `watched_file_test.dart`, on the suite's watcher that looks;
/// these run alone, after the suite, by their tag (`scripts/check.sh`, task
/// 253). The watcher looks too, every two seconds, as the window's does: a
/// lost event is found by the look.
void main() {
  late Directory root;
  late String dir;
  late String path;
  late WatchedFiles files;

  setUp(() {
    root = Directory.systemTemp.createTempSync('watched_file_events');
    dir = root.path;
    path = '$dir/notes.md';
    File(path).writeAsStringSync('a\n');
    files = WatchedFiles(
      rewatch: const Duration(milliseconds: 100),
      watcher: FolderWatcher(),
    );
  });

  tearDown(() {
    files.dispose();
    root.deleteSync(recursive: true);
  });

  test('a file renamed over by another editor is still followed', () async {
    final file = await loaded(files.hold(path));
    File('$dir/tmp').writeAsStringSync('d\n');
    File('$dir/tmp').renameSync(path);
    await settleWatch(() => file.text == 'd\n');
    // And the next save of that editor too.
    File('$dir/tmp').writeAsStringSync('e\n');
    File('$dir/tmp').renameSync(path);
    await settleWatch(() => file.text == 'e\n');
  }, timeout: watchWait);

  test('a folder deleted and made again is watched again', () async {
    final folder = Directory('$dir/project')..createSync();
    final inside = File('${folder.path}/notes.md')..writeAsStringSync('a\n');
    final file = await loaded(files.hold(inside.path));

    // macOS ends the watch of a folder that goes.
    folder.deleteSync(recursive: true);
    await settleWatch(() => file.state == WatchedFileState.missing);

    folder.createSync();
    inside.writeAsStringSync('back\n');
    await settleWatch(
      () => file.state == WatchedFileState.ready && file.text == 'back\n',
    );

    // Watched again, not read once: a later change is heard too.
    inside.writeAsStringSync('later\n');
    await settleWatch(() => file.text == 'later\n');
  }, timeout: watchWait);

  test('a folder not there at the start is watched once it comes', () async {
    final folder = Directory('$dir/later');
    final inside = File('${folder.path}/notes.md');
    final file = await loaded(files.hold(inside.path));
    expect(file.state, WatchedFileState.missing);

    folder.createSync();
    inside.writeAsStringSync('new\n');
    await settleWatch(
      () => file.state == WatchedFileState.ready && file.text == 'new\n',
    );
  }, timeout: watchWait);
}
