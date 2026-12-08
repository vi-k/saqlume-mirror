import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('folder_watcher_test');
    root = Directory(root.resolveSymbolicLinksSync());
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  /// The first event of [events] whose path ends with [name], written into
  /// [folder] again until it comes: a watch just asked for starts in the
  /// watcher's isolate a moment later.
  Future<FolderEvent> heard(
    Stream<FolderEvent> events,
    Directory folder,
    String name,
  ) async {
    final got = Completer<FolderEvent>();
    final subscription = events.listen((event) {
      if (event.path.endsWith('/$name') && !got.isCompleted) {
        got.complete(event);
      }
    });
    try {
      var round = 0;
      while (!got.isCompleted && round++ < 50) {
        await File('${folder.path}/$name').writeAsString('$round');
        await Future.any([got.future, Future.delayed(_step)]);
      }
      return await got.future.timeout(_wait);
    } finally {
      await subscription.cancel();
    }
  }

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

  test('two listeners of one folder share one watch', () async {
    final watcher = FolderWatcher();
    final first = watcher.watch(root.path).listen((_) {});
    final second = watcher.watch(root.path).listen((_) {});
    expect(watcher.started, 1);
    await first.cancel();
    expect(watcher.quiet, 0, reason: 'the second still listens');
    await second.cancel();
    expect(watcher.quiet, 1);
  });

  test('a watch let go of is kept, and a listener takes it again without '
      'starting another', () async {
    final watcher = FolderWatcher();
    await heard(watcher.watch(root.path), root, 'a.txt');
    expect(watcher.started, 1);
    expect(watcher.quiet, 1);
    final event = await heard(watcher.watch(root.path), root, 'c.txt');
    expect(event.path, '${root.path}/c.txt');
    expect(watcher.started, 1, reason: 'the kept watch served');
    expect(watcher.quiet, 1);
  });

  test('past the kept number the longest quiet watch is stopped', () async {
    final watcher = FolderWatcher(kept: 1);
    final one = await Directory('${root.path}/one').create();
    final two = await Directory('${root.path}/two').create();
    await watcher.watch(one.path).listen((_) {}).cancel();
    await watcher.watch(two.path).listen((_) {}).cancel();
    expect(watcher.quiet, 1);
    await watcher.watch(two.path).listen((_) {}).cancel();
    expect(watcher.started, 2, reason: 'the second was kept');
    await heard(watcher.watch(one.path), one, 'd.txt');
    expect(watcher.started, 3, reason: 'the first was stopped');
  });

  test('a watch quiet for longer than it is kept is stopped at the next '
      'watch', () async {
    var now = DateTime(2026, 11, 15, 22);
    await withClock(Clock(() => now), () async {
      final watcher = FolderWatcher(keepFor: const Duration(minutes: 10));
      final other = await Directory('${root.path}/other').create();
      await watcher.watch(root.path).listen((_) {}).cancel();
      now = now.add(const Duration(minutes: 9));
      await watcher.watch(root.path).listen((_) {}).cancel();
      expect(watcher.started, 1, reason: 'kept for nine minutes');
      now = now.add(const Duration(minutes: 10));
      final subscription = watcher.watch(other.path).listen((_) {});
      expect(watcher.quiet, 0, reason: 'the first quiet ten minutes');
      await subscription.cancel();
      await heard(watcher.watch(root.path), root, 'e.txt');
      expect(watcher.started, 3);
    });
  });

  test('ready completes once the watch hears', () async {
    final watcher = FolderWatcher();
    final events = <FolderEvent>[];
    final subscription = watcher.watch(root.path).listen(events.add);
    await watcher.ready(root.path).timeout(_wait);
    await File('${root.path}/g.txt').writeAsString('g');
    final deadline = DateTime.now().add(_wait);
    while (!events.any((event) => event.path.endsWith('/g.txt')) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(_step);
    }
    await subscription.cancel();
    expect(events.map((event) => event.path), contains('${root.path}/g.txt'));
    await watcher.ready('${root.path}/nobody').timeout(_wait);
  });

  test('a watch of a folder deleted ends', () async {
    final watcher = FolderWatcher();
    final gone = await Directory('${root.path}/gone').create();
    final events = watcher.watch(gone.path).asBroadcastStream();
    await heard(events, gone, 'f.txt');
    final ended = Completer<void>();
    events.listen((_) {}, onDone: ended.complete, onError: (Object _) {});
    await gone.delete(recursive: true);
    await ended.future.timeout(_wait);
    expect(watcher.quiet, 0, reason: 'nothing to keep');
  });
}

const _step = Duration(milliseconds: 100);
const _wait = Duration(seconds: 10);
