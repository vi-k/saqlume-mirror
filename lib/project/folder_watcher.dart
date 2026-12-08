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
class FolderWatcher {
  FolderWatcher({this.kept = 16, this.keepFor = const Duration(minutes: 10)});

  /// The window's own.
  static final shared = FolderWatcher();

  /// How many watches nobody listens to are kept at most, the longest quiet
  /// let go first.
  final int kept;

  /// How long a watch nobody listens to is kept: one quiet longer is let go
  /// at the next watch or let-go, no timer waits for it.
  final Duration keepFor;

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

  void _attach((String, bool) key, StreamController<FolderEvent> listener) {
    _letGoOfOld();
    var watch = _watches[key];
    if (watch == null) {
      watch = _Watch(_nextId++, key);
      _watches[key] = watch;
      _byId[watch.id] = watch;
      _started++;
      _send(['watch', watch.id, key.$1, key.$2]);
    } else if (_quiet.remove(watch)) {
      watch.quietSince = null;
      _send(['loud', watch.id]);
    }
    watch.listeners.add(listener);
  }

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
          inbox.sendPort,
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
      case ['event', final int id, final String path, final String? to]:
        for (final listener in [...?_byId[id]?.listeners]) {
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
}

/// The watcher's isolate: starts, quiets and stops the watches it is told
/// to, and tells what they hear. Messages are taken in the order sent, so a
/// ping is answered once all asked before it is done.
void _watchHere(SendPort out) {
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  final watches = <int, StreamSubscription<FileSystemEvent>>{};
  final quiet = <int>{};
  inbox.listen((message) {
    switch (message) {
      case ['watch', final int id, final String path, final bool recursive]:
        try {
          watches[id] = Directory(path)
              .watch(recursive: recursive)
              .listen(
                (event) {
                  if (quiet.contains(id)) return;
                  out.send([
                    'event',
                    id,
                    event.path,
                    if (event is FileSystemMoveEvent)
                      event.destination
                    else
                      null,
                  ]);
                },
                onError: (Object error, StackTrace _) =>
                    out.send(['error', id, '$error']),
                onDone: () {
                  watches.remove(id);
                  quiet.remove(id);
                  out.send(['done', id]);
                },
              );
        } on Object catch (error) {
          out
            ..send(['error', id, '$error'])
            ..send(['done', id]);
        }
      case ['quiet', final int id]:
        quiet.add(id);
      case ['loud', final int id]:
        quiet.remove(id);
      case ['ping', final int _, final int ping]:
        out.send(['pong', ping]);
      case ['stop', final int id]:
        quiet.remove(id);
        unawaited(watches.remove(id)?.cancel());
    }
  });
}
