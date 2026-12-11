@Tags(['fsevents'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';

import '../support/folder_watcher_harness.dart';

/// A watch with macOS's own events: what the system tells is heard, a
/// folder deleted ends its watch. The watcher looks too, every two seconds,
/// as the window's does. The other cases are `folder_watcher_test.dart`;
/// these run alone, after the suite, by their tag (`scripts/check.sh`,
/// task 253).
void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('folder_watcher_events');
    root = Directory(root.resolveSymbolicLinksSync());
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('a file written in a watched folder is heard', () async {
    final watcher = FolderWatcher();
    final event = await heard(watcher.watch(root.path), root, 'a.txt');
    expect(event.path, '${root.path}/a.txt');
  });

  test('a recursive watch hears a file under the folder', () async {
    final watcher = FolderWatcher();
    final inner = await Directory('${root.path}/inner').create();
    final event = await heard(
      watcher.watch(root.path, recursive: true),
      inner,
      'b.txt',
    );
    expect(event.path, '${inner.path}/b.txt');
  }, tags: 'macos');

  test('ready completes once the watch hears', () async {
    final watcher = FolderWatcher();
    final events = <FolderEvent>[];
    final subscription = watcher.watch(root.path).listen(events.add);
    await watcher.ready(root.path).timeout(watchWait);
    await File('${root.path}/g.txt').writeAsString('g');
    final deadline = DateTime.now().add(watchWait);
    while (!events.any((event) => event.path.endsWith('/g.txt')) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(watchStep);
    }
    await subscription.cancel();
    expect(events.map((event) => event.path), contains('${root.path}/g.txt'));
    await watcher.ready('${root.path}/nobody').timeout(watchWait);
  });

  test('a watch of a folder deleted ends', () async {
    final watcher = FolderWatcher();
    final gone = await Directory('${root.path}/gone').create();
    final events = watcher.watch(gone.path).asBroadcastStream();
    await heard(events, gone, 'f.txt');
    final ended = Completer<void>();
    events.listen((_) {}, onDone: ended.complete, onError: (Object _) {});
    await gone.delete(recursive: true);
    await ended.future.timeout(watchWait);
    expect(watcher.quiet, 0, reason: 'nothing to keep');
  });

  test('a change the system tells and the backstop sees is told once '
      '(task 210)', () async {
    final watcher = FolderWatcher(every: watchLook, treeEvery: watchLook);
    final events = <FolderEvent>[];
    final subscription = watcher.watch(root.path).listen(events.add);
    await watcher.ready(root.path).timeout(watchWait);
    final file = File('${root.path}/both.txt');
    await file.writeAsString('both');
    final deadline = DateTime.now().add(watchWait);
    while (!events.any((event) => event.path == file.path) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(watchStep);
    }
    // Long enough for the other of the two to come, had it been told.
    await Future<void>.delayed(const Duration(seconds: 2));
    await subscription.cancel();
    expect(events.where((event) => event.path == file.path), hasLength(1));
  }, tags: 'macos');
}
