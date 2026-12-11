import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// A change [FolderWatcher] heard: the path that changed, and where it went
/// when it was moved.
typedef FolderEvent = ({String path, String? destination});

/// The window's watches of folders, kept off its isolate.
///
/// On macOS `Directory.watch` starts and stops an FSEvents stream with a
/// call to `fseventsd` that waits for its answer, on the isolate that asked.
/// The window asked on its own, at every switch of console, and a busy
/// `fseventsd` — 94 % of a core, 3.6 GB, on the owner's Mac on 2026-11-15 —
/// took up to a second a call: the window froze, its ripples with it, for
/// seconds at a switch. Here one isolate of its own starts and stops the
/// watches, and the window only sends it messages.
///
/// A watch let go of is not stopped at once but kept, quiet, for a while
/// ([kept], [keepFor]): a switch back to a console just shown asks nothing
/// of `fseventsd`. What changed while it was quiet is not told; every
/// follower reads its folder anew when it watches it, after [ready].
///
/// macOS loses folder events under load and says nothing of it: on
/// 2026-12-08, with `fseventsd` taking a core and 5 GB, 5 writes of 60 were
/// never told at a load of 7 to 15, and others came two minutes late (task
/// 210). So the isolate also keeps, for every watch someone listens to, the
/// kind, times and size of each path it watches, and compares them anew
/// every [every] for a folder and at least every [treeEvery] for a tree,
/// waiting a hundred times as long as its recent looks took ([backstopDelay]).
/// A path the look finds changed, come or gone is told as an event is; an
/// event of the system's brings the kept facts of its path up to date, and
/// an event whose change the look told already is not told again, for
/// [toldFor]. The first look tells what changed since the watch was asked
/// for: its follower may have read the path before the change. A folder
/// the look finds gone ends its watch, as its deletion's event does.
class FolderWatcher {
  FolderWatcher({
    this.kept = 16,
    this.keepFor = const Duration(minutes: 10),
    this.events = true,
    this.every = backstopFolderEvery,
    this.treeEvery = backstopTreeEvery,
    this.toldFor = const Duration(minutes: 5),
    @visibleForTesting this.firstLookAfter = Duration.zero,
    @visibleForTesting this.secondLookStalls = Duration.zero,
  });

  /// The window's own.
  static FolderWatcher get shared => _shared;
  static FolderWatcher _shared = FolderWatcher();

  /// The tests put a watcher of their own in the window's place:
  /// `test/flutter_test_config.dart` (task 146).
  @visibleForTesting
  static set shared(FolderWatcher watcher) => _shared = watcher;

  /// How many watches nobody listens to are kept at most, the longest quiet
  /// let go first.
  final int kept;

  /// How long a watch nobody listens to is kept: one quiet longer is let go
  /// at the next watch or let-go, no timer waits for it.
  final Duration keepFor;

  /// Whether the system's events are heard; false only in tests of the
  /// backstop alone, as if every event were lost.
  final bool events;

  /// How often the backstop looks at a folder at the most; null looks never,
  /// for tests of the system's events alone.
  final Duration? every;

  /// How often the backstop looks at a tree at the most; null looks never.
  final Duration? treeEvery;

  /// How long an event of a change the backstop told is not told again:
  /// macOS tells one up to minutes late, and what is kept of the changes
  /// told stays bounded.
  final Duration toldFor;

  /// How long the first look of a watch waits: for cases of a change made
  /// before it.
  final Duration firstLookAfter;

  /// How long the second look of each watch stands still in its middle, as
  /// a look kept waiting by a loaded machine: for cases of the backstop's
  /// wait after one.
  final Duration secondLookStalls;

  final _watches = <(String, bool), _Watch>{};
  final _byId = <int, _Watch>{};

  /// The watches nobody listens to, the longest quiet first.
  final _quiet = <_Watch>{};

  int _nextId = 0;
  int _nextPing = 0;
  final _pings = <int, ({int watch, Completer<void> done})>{};
  ReceivePort? _inbox;
  SendPort? _outbox;
  final _waiting = <List<Object?>>[];

  /// How many watches the isolate was asked to start: one a folder for as
  /// long as it is kept.
  @visibleForTesting
  int get started => _started;
  int _started = 0;

  /// How many watches are kept with nobody listening.
  @visibleForTesting
  int get quiet => _quiet.length;

  /// The changes in [folder], and under it with [recursive]. Each call has a
  /// stream of its own; listeners of one folder share one watch. The watch
  /// starts in the watcher's isolate a moment after the listen: [ready]
  /// says when.
  Stream<FolderEvent> watch(String folder, {bool recursive = false}) {
    late final StreamController<FolderEvent> controller;
    controller = StreamController<FolderEvent>(
      onListen: () => _attach((folder, recursive), controller),
      onCancel: () => _detach((folder, recursive), controller),
    );
    return controller.stream;
  }

  /// The paths that change in [folder] and under it.
  Stream<String> watchPaths(String folder) =>
      watch(folder, recursive: true).map((event) => event.path);

  /// Completes once a change in [folder] is heard by its listeners: the
  /// watch has started, and a kept one has stopped being quiet. At once
  /// when nobody watches it.
  Future<void> ready(String folder, {bool recursive = false}) {
    final watch = _watches[(folder, recursive)];
    if (watch == null) return Future.value();
    final ping = _nextPing++;
    final done = Completer<void>();
    _pings[ping] = (watch: watch.id, done: done);
    _send(['ping', watch.id, ping]);
    return done.future;
  }

  /// Has the watch of [folder] take an event of the system's at [path], as
  /// if macOS told it now, and completes once it has: for cases of an event
  /// that comes late.
  @visibleForTesting
  Future<void> hear(String folder, String path, {bool recursive = false}) {
    final watch = _watches[(folder, recursive)];
    if (watch == null) return Future.value();
    _send(['hear', watch.id, path]);
    return ready(folder, recursive: recursive);
  }

  void _attach((String, bool) key, StreamController<FolderEvent> listener) {
    _letGoOfOld();
    var watch = _watches[key];
    if (watch == null) {
      watch = _Watch(_nextId++, key);
      _watches[key] = watch;
      _byId[watch.id] = watch;
      _started++;
      _send(['watch', watch.id, key.$1, key.$2, _now(), watch.generation]);
    } else if (_quiet.remove(watch)) {
      watch.quietSince = null;
      _send(['loud', watch.id, _now(), ++watch.generation]);
    }
    watch.listeners.add(listener);
  }

  /// The time now as the file system has it, not [clock]'s: the first look
  /// sets the times of what it finds against it.
  static int _now() => DateTime.now().microsecondsSinceEpoch;

  void _detach((String, bool) key, StreamController<FolderEvent> listener) {
    final watch = _watches[key];
    if (watch == null || !watch.listeners.remove(listener)) return;
    if (watch.listeners.isEmpty) {
      _send(['quiet', watch.id]);
      watch.quietSince = clock.now();
      _quiet.add(watch);
    }
    _letGoOfOld();
  }

  void _letGoOfOld() {
    final now = clock.now();
    for (final watch in [..._quiet]) {
      if (now.difference(watch.quietSince!) >= keepFor) _stop(watch);
    }
    while (_quiet.length > kept) {
      _stop(_quiet.first);
    }
  }

  void _stop(_Watch watch) {
    _forget(watch);
    _send(['stop', watch.id]);
  }

  void _forget(_Watch watch) {
    _quiet.remove(watch);
    _watches.remove(watch.key);
    _byId.remove(watch.id);
    _pings.removeWhere((_, ping) {
      if (ping.watch != watch.id) return false;
      ping.done.complete();
      return true;
    });
  }

  void _send(List<Object?> message) {
    final outbox = _outbox;
    if (outbox != null) return outbox.send(message);
    _waiting.add(message);
    if (_inbox != null) return;
    // In the root zone: the port outlives whatever zone asked first, a
    // test's fake time among them.
    Zone.root.run(() {
      final inbox = _inbox = ReceivePort('folder watcher');
      inbox.listen(_heard);
      unawaited(
        Isolate.spawn(
          _watchHere,
          (
            out: inbox.sendPort,
            events: events,
            folderEvery: every?.inMicroseconds,
            treeEvery: treeEvery?.inMicroseconds,
            toldFor: toldFor.inMicroseconds,
            firstLookAfter: firstLookAfter.inMicroseconds,
            secondLookStalls: secondLookStalls.inMicroseconds,
          ),
          debugName: 'folder watcher',
          errorsAreFatal: false,
        ),
      );
    });
  }

  void _heard(Object? message) {
    switch (message) {
      case final SendPort outbox:
        _outbox = outbox;
        _waiting.forEach(outbox.send);
        _waiting.clear();
      case [
        'event',
        final int id,
        final int generation,
        final String path,
        final String? to,
      ]:
        // One told for the listeners before a quiet is none of theirs now.
        final watch = _byId[id];
        if (watch == null || watch.generation != generation) return;
        for (final listener in [...watch.listeners]) {
          listener.add((path: path, destination: to));
        }
      case ['error', final int id, final String text]:
        final watch = _byId[id];
        if (watch == null) return;
        for (final listener in [...watch.listeners]) {
          listener.addError(FileSystemException(text, watch.key.$1));
        }
      case ['pong', final int ping]:
        _pings.remove(ping)?.done.complete();
      case ['done', final int id]:
        final watch = _byId[id];
        if (watch == null) return;
        _forget(watch);
        for (final listener in [...watch.listeners]) {
          unawaited(listener.close());
        }
    }
  }
}

final class _Watch {
  _Watch(this.id, this.key);

  final int id;
  final (String, bool) key;
  final listeners = <StreamController<FolderEvent>>{};

  /// When the last listener went; null while one listens.
  DateTime? quietSince;

  /// How many times the watch was taken again after a quiet: an event
  /// carries the one it was told in, and one of an earlier is dropped.
  int generation = 0;
}

/// How often the backstop looks at a watched folder at the most.
const backstopFolderEvery = Duration(seconds: 2);

/// How often the backstop looks at a watched tree at the most: a project's
/// tree is thousands of paths.
const backstopTreeEvery = Duration(seconds: 10);

/// The wait before the backstop's next look at a watch: at least [floor],
/// and a hundred times as long as the shortest of its recent [looks] took,
/// so that the looks take at most a hundredth of a core on a tree of any
/// size; at most [ceiling] when given. The shortest, not the last: a look
/// is timed by the clock, and one kept waiting by a loaded machine (its
/// listing in the queue of I/O, a pause to collect garbage) took a hundred
/// times its cost, and had the backstop wait a minute just when macOS
/// loses events (task 210, the full check).
@visibleForTesting
Duration backstopDelay(
  Iterable<Duration> looks,
  Duration floor, {
  Duration? ceiling,
}) {
  final cost = looks.reduce((a, b) => a < b ? a : b);
  final share = cost * 100;
  final wait = share > floor ? share : floor;
  return ceiling != null && wait > ceiling ? ceiling : wait;
}

/// How many of a watch's recent looks [backstopDelay] weighs.
const backstopLooksWeighed = 3;

/// How many floors a folder's backstop waits at the most: a folder's look
/// is one listing, cheap whatever the clock says of it. A tree's wait has
/// no ceiling: its looks cost by its size.
const backstopFolderCeiling = 10;

/// What the backstop keeps of a path: its kind, and for a file or a link
/// its times and size. A folder's own times change with its entries, which
/// a tree's look sees as paths of their own, and a folder's look does not
/// watch.
typedef _Facts = ({
  FileSystemEntityType type,
  DateTime? modified,
  DateTime? changed,
  int? size,
});

/// The facts of [path], following a link; null when nothing is there.
_Facts? _factsOf(String path) {
  final stat = FileStat.statSync(path);
  return switch (stat.type) {
    FileSystemEntityType.notFound => null,
    FileSystemEntityType.directory => (
      type: stat.type,
      modified: null,
      changed: null,
      size: null,
    ),
    _ => (
      type: stat.type,
      modified: stat.modified,
      changed: stat.changed,
      size: stat.size,
    ),
  };
}

/// One watch in the watcher's isolate.
final class _Kept {
  _Kept(this.id, this.path, this.recursive);

  final int id;
  final String path;
  final bool recursive;

  StreamSubscription<FileSystemEvent>? events;

  /// The facts of every path watched, as the last look and the events since
  /// found them; null before the first look and while quiet.
  Map<String, _Facts>? facts;

  /// The paths events told of during the look under way: the look read
  /// them, maybe, before the change.
  Set<String>? touched;

  /// The paths the backstop told of, with what it found of each, null for
  /// one gone, and when, in microseconds since the epoch: an event of that
  /// very change is told already. Only these: an event of a change the
  /// first look found and did not tell is told.
  final told = <String, ({_Facts? facts, int at})>{};

  /// The look under way, or the last one.
  Future<void> looked = Future.value();
  Timer? next;

  /// How long the recent looks took, the latest last
  /// ([backstopLooksWeighed] of them).
  final looks = <Duration>[];

  /// How many looks began, for [FolderWatcher.secondLookStalls].
  int begun = 0;
  bool quiet = false;
  bool ended = false;

  /// Counts the first looks and quiets: a look begun before one of them
  /// says nothing when it ends, as a first look begun before a quiet and
  /// ending after the watch was loud again would tell from the time the
  /// first was asked for.
  int round = 0;

  /// The generation of the listeners the watch tells, as the window counts
  /// them ([_Watch.generation]).
  int generation = 0;

  /// While the first look is under way, the facts of each path an event
  /// told of then, as it found them: the first look does not tell that
  /// again. Null otherwise.
  Map<String, _Facts?>? early;
}

/// The watcher's isolate: starts, quiets and stops the watches it is told
/// to, tells what they hear, and looks at them anew for what the system did
/// not tell. Messages are taken in the order sent, and a ping is answered
/// once all asked before it is done, the first look of its watch too.
void _watchHere(
  ({
    SendPort out,
    bool events,
    int? folderEvery,
    int? treeEvery,
    int toldFor,
    int firstLookAfter,
    int secondLookStalls,
  })
  start,
) {
  final (
    :out,
    events: hearEvents,
    :folderEvery,
    :treeEvery,
    :toldFor,
    :firstLookAfter,
    :secondLookStalls,
  ) = start;
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  final watches = <int, _Kept>{};

  Duration? floorOf(_Kept kept) {
    final micros = kept.recursive ? treeEvery : folderEvery;
    return micros == null ? null : Duration(microseconds: micros);
  }

  int now() => DateTime.now().microsecondsSinceEpoch;

  /// Tells [kept]'s listeners of [path], moved to [to].
  void say(_Kept kept, String path, String? to) =>
      out.send(['event', kept.id, kept.generation, path, to]);

  /// Tells [path] changed, as found ([facts], null when it is gone).
  void tell(_Kept kept, String path, _Facts? facts) {
    kept.told[path] = (facts: facts, at: now());
    say(kept, path, null);
  }

  void end(_Kept kept) {
    if (kept.ended) return;
    kept.ended = true;
    kept.next?.cancel();
    unawaited(kept.events?.cancel());
    watches.remove(kept.id);
    out.send(['done', kept.id]);
  }

  /// The facts of every path under [kept], or null when its folder is gone.
  /// A folder under it that cannot be read is passed over.
  Future<Map<String, _Facts>?> look(_Kept kept) async {
    final root = Directory(kept.path);
    final found = <String, _Facts>{};
    await for (final entity
        in root
            .list(recursive: kept.recursive, followLinks: false)
            .handleError((Object _) {})) {
      final facts = _factsOf(entity.path);
      if (facts != null) found[entity.path] = facts;
    }
    if (!root.existsSync()) return null;
    return found;
  }

  late final Future<void> Function(_Kept kept) compare;

  void schedule(_Kept kept, Duration took) {
    final floor = floorOf(kept);
    if (floor == null || kept.quiet || kept.ended) return;
    kept.next?.cancel();
    kept.looks.add(took);
    if (kept.looks.length > backstopLooksWeighed) kept.looks.removeAt(0);
    final ceiling = kept.recursive ? null : floor * backstopFolderCeiling;
    kept.next = Timer(backstopDelay(kept.looks, floor, ceiling: ceiling), () {
      kept.looked = compare(kept);
    });
  }

  /// Looks at [kept] and returns what it found, the paths events told of
  /// meanwhile read again; null when the watch ended or went quiet
  /// meanwhile, or its folder is gone, which ends it.
  Future<(Map<String, _Facts>, Duration)?> lookAgain(_Kept kept) async {
    final took = Stopwatch()..start();
    final round = kept.round;
    final touched = kept.touched = <String>{};
    if (++kept.begun == 2 && secondLookStalls > 0) {
      await Future<void>.delayed(Duration(microseconds: secondLookStalls));
    }
    final found = await look(kept);
    if (identical(kept.touched, touched)) kept.touched = null;
    if (kept.ended || kept.quiet || kept.round != round) return null;
    if (found == null) {
      end(kept);
      return null;
    }
    for (final path in touched) {
      final facts = _factsOf(path);
      if (facts == null) {
        found.remove(path);
      } else {
        found[path] = facts;
      }
    }
    return (found, took.elapsed);
  }

  /// Takes the first look at [kept], asked for at [since] (microseconds
  /// since the epoch), and tells what changed since then: its follower reads
  /// its folder once it watches, maybe before the change, and an event of it
  /// may never come. A folder by its own change time, which its entries
  /// coming and going set.
  Future<void> baseline(_Kept kept, int since) async {
    kept.next?.cancel();
    kept.facts = null;
    kept.told.clear();
    final round = ++kept.round;
    if (floorOf(kept) == null) return;
    final early = kept.early = {};
    if (firstLookAfter > 0) {
      await Future<void>.delayed(Duration(microseconds: firstLookAfter));
      if (kept.round != round) return;
    }
    final looked = await lookAgain(kept);
    if (identical(kept.early, early)) kept.early = null;
    if (looked == null) return;
    final found = kept.facts = looked.$1;
    // An event during the look told the path as it found it.
    bool after(String path) {
      if (early.containsKey(path) && early[path] == found[path]) return false;
      final changed = found[path]?.changed ?? FileStat.statSync(path).changed;
      return changed.microsecondsSinceEpoch >= since;
    }

    if (!early.containsKey(kept.path) && after(kept.path)) {
      say(kept, kept.path, null);
    }
    for (final MapEntry(:key, :value) in found.entries) {
      if (after(key)) tell(kept, key, value);
    }
    schedule(kept, looked.$2);
  }

  compare = (kept) async {
    final looked = await lookAgain(kept);
    final before = kept.facts;
    if (looked == null || before == null) return;
    final (found, took) = looked;
    kept.facts = found;
    final stale = now() - toldFor;
    kept.told.removeWhere((_, told) => told.at < stale);
    for (final MapEntry(:key, :value) in found.entries) {
      if (before[key] != value) tell(kept, key, value);
    }
    for (final path in before.keys) {
      if (!found.containsKey(path)) tell(kept, path, null);
    }
    schedule(kept, took);
  };

  /// Brings the kept facts of [path] up to date; whether the event is news:
  /// not of a change the backstop told already.
  bool news(_Kept kept, String? path) {
    if (path == null) return false;
    kept.touched?.add(path);
    kept.early?[path] = path == kept.path ? null : _factsOf(path);
    final facts = kept.facts;
    if (facts == null || path == kept.path) return true;
    final now = _factsOf(path);
    if (now == null) {
      facts.remove(path);
    } else {
      facts[path] = now;
    }
    // Every event of a change told is not news, a second one too; one of
    // a change after it is.
    final told = kept.told[path];
    if (told == null) return true;
    if (told.facts == now) return false;
    kept.told.remove(path);
    return true;
  }

  void heard(_Kept kept, FileSystemEvent event) {
    if (kept.quiet || kept.ended) return;
    final destination = event is FileSystemMoveEvent ? event.destination : null;
    // Both, not the first that changed: each is brought up to date.
    final changed = news(kept, event.path) | news(kept, destination);
    if (!changed) return;
    say(kept, event.path, destination);
  }

  inbox.listen((message) {
    switch (message) {
      case [
        'watch',
        final int id,
        final String path,
        final bool recursive,
        final int since,
        final int generation,
      ]:
        final kept = watches[id] = _Kept(id, path, recursive)
          ..generation = generation;
        if (hearEvents) {
          try {
            kept.events = Directory(path)
                .watch(recursive: recursive)
                .listen(
                  (event) => heard(kept, event),
                  onError: (Object error, StackTrace _) =>
                      out.send(['error', id, '$error']),
                  onDone: () => end(kept),
                );
          } on Object catch (error) {
            out.send(['error', id, '$error']);
            end(kept);
            return;
          }
        }
        kept.looked = baseline(kept, since);
      case ['quiet', final int id]:
        final kept = watches[id];
        if (kept == null) return;
        kept
          ..quiet = true
          ..round += 1
          ..early = null
          ..facts = null
          ..told.clear();
        kept.next?.cancel();
      case ['loud', final int id, final int since, final int generation]:
        final kept = watches[id];
        if (kept == null) return;
        kept
          ..quiet = false
          ..generation = generation;
        kept.looked = baseline(kept, since);
      case ['hear', final int id, final String path]:
        final kept = watches[id];
        if (kept != null) heard(kept, FileSystemModifyEvent(path, false, true));
      case ['ping', final int id, final int ping]:
        final looked = watches[id]?.looked ?? Future<void>.value();
        unawaited(looked.whenComplete(() => out.send(['pong', ping])));
      case ['stop', final int id]:
        final kept = watches.remove(id);
        if (kept == null) return;
        kept
          ..ended = true
          ..next?.cancel();
        unawaited(kept.events?.cancel());
    }
  });
}
