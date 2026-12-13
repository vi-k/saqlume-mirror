import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';

import '../support/folder_watcher_harness.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('folder_watcher_test');
    root = Directory(root.resolveSymbolicLinksSync());
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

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
    final watcher = FolderWatcher(
      events: false,
      every: watchLook,
      treeEvery: watchLook,
    );
    await heard(watcher.watch(root.path), root, 'a.txt');
    expect(watcher.started, 1);
    expect(watcher.quiet, 1);
    final event = await heard(watcher.watch(root.path), root, 'c.txt');
    expect(event.path, '${root.path}/c.txt');
    expect(watcher.started, 1, reason: 'the kept watch served');
    expect(watcher.quiet, 1);
  });

  test('past the kept number the longest quiet watch is stopped', () async {
    final watcher = FolderWatcher(
      kept: 1,
      events: false,
      every: watchLook,
      treeEvery: watchLook,
    );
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
      final watcher = FolderWatcher(
        keepFor: const Duration(minutes: 10),
        events: false,
        every: watchLook,
        treeEvery: watchLook,
      );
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

  group('the backstop, as if macOS lost every event (task 210)', () {
    /// A watcher that hears no event of the system's and looks often.
    FolderWatcher blind() =>
        FolderWatcher(events: false, every: watchLook, treeEvery: watchLook);

    /// The events of [folder]'s watch until [test] holds of them, or [watchWait].
    Future<List<FolderEvent>> until(
      List<FolderEvent> events,
      bool Function(List<FolderEvent>) test,
    ) async {
      final deadline = DateTime.now().add(watchWait);
      while (!test(events) && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(watchStep);
      }
      return events;
    }

    bool tells(List<FolderEvent> events, String path) =>
        events.any((event) => event.path == path);

    test('a file written in a folder is told', () async {
      final watcher = blind();
      final events = <FolderEvent>[];
      final subscription = watcher.watch(root.path).listen(events.add);
      await watcher.ready(root.path).timeout(watchWait);
      final file = File('${root.path}/a.txt');
      await file.writeAsString('a');
      await until(events, (events) => tells(events, file.path));
      await subscription.cancel();
      expect(events.map((event) => event.path), contains(file.path));
    });

    test('a file written under a watched tree is told', () async {
      final watcher = blind();
      final inner = await Directory('${root.path}/inner').create();
      final events = <FolderEvent>[];
      final subscription = watcher
          .watch(root.path, recursive: true)
          .listen(events.add);
      await watcher.ready(root.path, recursive: true).timeout(watchWait);
      final file = File('${inner.path}/b.txt');
      await file.writeAsString('b');
      await until(events, (events) => tells(events, file.path));
      await subscription.cancel();
      expect(events.map((event) => event.path), contains(file.path));
    });

    test('a file removed and one renamed are told, both names of the '
        'renamed', () async {
      final watcher = blind();
      final gone = File('${root.path}/gone.txt')..writeAsStringSync('g');
      final from = File('${root.path}/from.txt')..writeAsStringSync('f');
      final to = '${root.path}/to.txt';
      final events = <FolderEvent>[];
      final subscription = watcher.watch(root.path).listen(events.add);
      await watcher.ready(root.path).timeout(watchWait);
      await gone.delete();
      await from.rename(to);
      await until(
        events,
        (events) =>
            tells(events, gone.path) &&
            tells(events, from.path) &&
            tells(events, to),
      );
      await subscription.cancel();
      expect(
        events.map((event) => event.path),
        containsAll([gone.path, from.path, to]),
      );
    });

    test('a change is told once, and the next change again', () async {
      final watcher = blind();
      final file = File('${root.path}/once.txt');
      final events = <FolderEvent>[];
      final subscription = watcher.watch(root.path).listen(events.add);
      await watcher.ready(root.path).timeout(watchWait);
      await file.writeAsString('1');
      await until(events, (events) => tells(events, file.path));
      // Five looks more, and the change is not told again.
      await Future<void>.delayed(watchLook * 5);
      expect(events.where((event) => event.path == file.path), hasLength(1));
      await file.writeAsString('22');
      await until(
        events,
        (events) => events.where((event) => event.path == file.path).length > 1,
      );
      await subscription.cancel();
      expect(events.where((event) => event.path == file.path), hasLength(2));
    });

    // It was a case of macOS's own events, which failed: one write is told
    // by up to three of them, a create and two modifies, and the case
    // counted them as changes (task 280). Here one event is heard, and the
    // next look is a second after the first at the earliest
    // ([backstopDelay]): the event comes before it, as a rule. A look first
    // would tell the change itself and drop the event as told, and the case
    // would guard less that run, but not fail.
    test('a change the system tells and the backstop sees is told once '
        '(task 210)', () async {
      const every = Duration(seconds: 1);
      final watcher = FolderWatcher(
        events: false,
        every: every,
        treeEvery: every,
      );
      final file = File('${root.path}/both.txt');
      final events = <FolderEvent>[];
      int told(File file) =>
          events.where((event) => event.path == file.path).length;
      final subscription = watcher.watch(root.path).listen(events.add);
      await watcher.ready(root.path).timeout(watchWait);
      // Written whole under another name and moved: a look sees no file or
      // the whole one, never the empty file of a write half done, which the
      // event would tell again as grown (review round 1).
      final part = await File('${root.path}/both.part').writeAsString('both');
      await part.rename(file.path);
      await watcher.hear(root.path, file.path).timeout(watchWait);
      expect(told(file), 1);
      // Only a look tells the mark, and the look that finds it found the
      // file too, after its event: it does not tell the change again.
      final mark = await File('${root.path}/mark.txt').writeAsString('m');
      await until(events, (_) => told(mark) > 0);
      await pumpEventQueue();
      await subscription.cancel();
      expect(told(mark), 1, reason: 'a look came');
      expect(told(file), 1);
    });

    test('a watch of a folder deleted ends', () async {
      final watcher = blind();
      final gone = await Directory('${root.path}/gone').create();
      final ended = Completer<void>();
      final subscription = watcher
          .watch(gone.path)
          .listen((_) {}, onDone: ended.complete, onError: (Object _) {});
      await watcher.ready(gone.path).timeout(watchWait);
      await gone.delete(recursive: true);
      await ended.future.timeout(watchWait);
      await subscription.cancel();
      expect(watcher.quiet, 0, reason: 'nothing to keep');
    });

    test('what changed while a watch was quiet is not told when it is '
        'taken again, and what changes after is', () async {
      final watcher = blind();
      await watcher.watch(root.path).listen((_) {}).cancel();
      expect(watcher.quiet, 1);
      final before = File('${root.path}/before.txt');
      await before.writeAsString('b');
      final events = <FolderEvent>[];
      final subscription = watcher.watch(root.path).listen(events.add);
      await watcher.ready(root.path).timeout(watchWait);
      final after = File('${root.path}/after.txt');
      await after.writeAsString('a');
      await until(events, (events) => tells(events, after.path));
      await subscription.cancel();
      expect(events.map((event) => event.path), [after.path]);
    });
  });

  group('an event that comes late (task 210, review round 1)', () {
    /// A watcher that hears only the events a case gives it, and looks only
    /// when its watch starts.
    FolderWatcher deaf() => FolderWatcher(
      events: false,
      every: const Duration(hours: 1),
      treeEvery: const Duration(hours: 1),
    );

    test('one of a change the first look found and did not tell is '
        'told', () async {
      final watcher = deaf();
      final file = File('${root.path}/late.txt');
      // Written before the watch was asked for: the first look does not
      // tell it, and its event comes late.
      await file.writeAsString('late');
      final events = <FolderEvent>[];
      final subscription = watcher.watch(root.path).listen(events.add);
      await watcher.ready(root.path).timeout(watchWait);
      await watcher.hear(root.path, file.path).timeout(watchWait);
      await pumpEventQueue();
      await subscription.cancel();
      expect(events.map((event) => event.path), [file.path]);
    });

    test('one of a change the backstop told is not told again, and one of '
        'the next change is', () async {
      final watcher = FolderWatcher(
        events: false,
        every: watchLook,
        treeEvery: watchLook,
      );
      final file = File('${root.path}/told.txt');
      final events = <FolderEvent>[];
      final subscription = watcher.watch(root.path).listen(events.add);
      await watcher.ready(root.path).timeout(watchWait);
      await file.writeAsString('1');
      final deadline = DateTime.now().add(watchWait);
      while (events.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(watchStep);
      }
      expect(events.map((event) => event.path), [file.path]);
      await watcher.hear(root.path, file.path).timeout(watchWait);
      await watcher.hear(root.path, file.path).timeout(watchWait);
      await pumpEventQueue();
      expect(events, hasLength(1), reason: 'the backstop told it, each event');
      // Its next change, heard before any look sees it.
      final again = deaf();
      final more = <FolderEvent>[];
      final second = again.watch(root.path).listen(more.add);
      await again.ready(root.path).timeout(watchWait);
      await file.writeAsString('22');
      await again.hear(root.path, file.path).timeout(watchWait);
      await pumpEventQueue();
      await subscription.cancel();
      await second.cancel();
      expect(more.map((event) => event.path), [file.path]);
    });
  });

  group('the first look (task 210, review round 2)', () {
    /// A watcher that hears no event of the system's and looks only once,
    /// a moment after its watch was asked for.
    ///
    /// Every case here is tagged `macos`: each needs the change time of
    /// what was written right after the watch was asked for to be no
    /// earlier than the moment asked. APFS stamps it by the fine clock, and
    /// Linux by a coarse one, a tick behind `DateTime.now()`: there the
    /// first look misses the change, two cases failed (the mirror's CI,
    /// 2026-12-09 to 12) and the other two would pass without the look's
    /// telling that they guard (the codex review, round 1).
    FolderWatcher late() => FolderWatcher(
      events: false,
      every: const Duration(hours: 1),
      treeEvery: const Duration(hours: 1),
      firstLookAfter: const Duration(milliseconds: 500),
    );

    test('tells a file written after the watch was asked for', () async {
      final watcher = late();
      final old = File('${root.path}/old.txt')..writeAsStringSync('o');
      final events = <FolderEvent>[];
      final subscription = watcher.watch(root.path).listen(events.add);
      // After the owner read the folder, before the first look.
      final file = File('${root.path}/new.txt')..writeAsStringSync('n');
      await watcher.ready(root.path).timeout(watchWait);
      await pumpEventQueue();
      await subscription.cancel();
      final paths = events.map((event) => event.path);
      expect(paths, contains(file.path));
      expect(paths, isNot(contains(old.path)), reason: 'written before');
    }, tags: 'macos');

    test('does not tell again what an event told during it (review round '
        '3)', () async {
      final watcher = late();
      final events = <FolderEvent>[];
      final subscription = watcher.watch(root.path).listen(events.add);
      final file = File('${root.path}/both.txt')..writeAsStringSync('b');
      // Its event, during the first look; the hear waits for the look.
      await watcher.hear(root.path, file.path).timeout(watchWait);
      await pumpEventQueue();
      await subscription.cancel();
      expect(events.where((event) => event.path == file.path), hasLength(1));
    }, tags: 'macos');

    test('what it told the listeners before a quiet does not reach the '
        'listeners after (review round 3)', () async {
      final watcher = FolderWatcher(
        events: false,
        every: const Duration(hours: 1),
        treeEvery: const Duration(hours: 1),
        firstLookAfter: const Duration(milliseconds: 500),
      );
      // The isolate up, so that it looks while the window is held.
      final other = Directory('${root.path}/other')..createSync();
      final warm = watcher.watch(other.path).listen((_) {});
      await watcher.ready(other.path).timeout(watchWait);
      final first = watcher.watch(root.path).listen((_) {});
      File('${root.path}/old.txt').writeAsStringSync('o');
      // The window held while the first look tells old.txt: its message
      // waits in the port while the first listener goes and a second comes,
      // with no await between.
      sleep(const Duration(seconds: 2));
      unawaited(first.cancel());
      final events = <FolderEvent>[];
      final second = watcher.watch(root.path).listen(events.add);
      await watcher.ready(root.path).timeout(watchWait);
      await pumpEventQueue();
      await second.cancel();
      await warm.cancel();
      expect(
        events.map((event) => event.path),
        isNot(contains('${root.path}/old.txt')),
      );
    }, tags: 'macos');

    test(
      'tells a folder whose file went after the watch was asked for',
      () async {
        final watcher = late();
        final inner = await Directory('${root.path}/inner').create();
        final file = File('${inner.path}/gone.txt')..writeAsStringSync('g');
        final events = <FolderEvent>[];
        final subscription = watcher
            .watch(root.path, recursive: true)
            .listen(events.add);
        file.deleteSync();
        await watcher.ready(root.path, recursive: true).timeout(watchWait);
        await pumpEventQueue();
        await subscription.cancel();
        expect(events.map((event) => event.path), contains(inner.path));
      },
      tags: 'macos',
    );
  });

  test('what the backstop told is told again by an event after toldFor '
      '(task 210, review round 2)', () async {
    final watcher = FolderWatcher(
      events: false,
      every: watchLook,
      treeEvery: watchLook,
      toldFor: const Duration(milliseconds: 300),
    );
    final file = File('${root.path}/aged.txt');
    final events = <FolderEvent>[];
    final subscription = watcher.watch(root.path).listen(events.add);
    await watcher.ready(root.path).timeout(watchWait);
    await file.writeAsString('1');
    final deadline = DateTime.now().add(watchWait);
    while (events.isEmpty && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(watchStep);
    }
    // Long enough for a look to find the mark older than toldFor.
    await Future<void>.delayed(const Duration(seconds: 1));
    await watcher.hear(root.path, file.path).timeout(watchWait);
    await pumpEventQueue();
    await subscription.cancel();
    expect(events.where((event) => event.path == file.path), hasLength(2));
  });

  test('the backstop waits a hundred times as long as its shortest recent '
      'look took, never less than its floor, nor more than a ceiling', () {
    const floor = Duration(seconds: 10);
    const ms = Duration(milliseconds: 1);
    expect(backstopDelay([ms * 20], floor), floor);
    expect(backstopDelay([ms * 300], floor), const Duration(seconds: 30));
    expect(
      backstopDelay([ms * 400, ms * 300, ms * 900], floor),
      const Duration(seconds: 30),
    );
    expect(
      backstopDelay([ms * 300], floor, ceiling: const Duration(seconds: 20)),
      const Duration(seconds: 20),
    );
  });

  test('one look kept waiting does not have the backstop wait a hundred '
      'times as long (task 210, the full check)', () async {
    // A tree: a folder's wait has a ceiling besides.
    final watcher = FolderWatcher(
      events: false,
      treeEvery: watchLook,
      secondLookStalls: const Duration(seconds: 1),
    );
    final events = <FolderEvent>[];
    final subscription = watcher
        .watch(root.path, recursive: true)
        .listen(events.add);
    await watcher.ready(root.path, recursive: true).timeout(watchWait);
    // The second look stands still a second; the third would come a hundred
    // seconds later, were the wait the last look's.
    await Future<void>.delayed(const Duration(seconds: 2));
    final file = File('${root.path}/after.txt')..writeAsStringSync('a');
    final heard = Stopwatch()..start();
    while (!events.any((event) => event.path == file.path)) {
      if (heard.elapsed > const Duration(seconds: 10)) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await subscription.cancel();
    expect(events.map((event) => event.path), contains(file.path));
  });
}
