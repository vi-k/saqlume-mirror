/// What the cases of [FolderWatcher] wait with:
/// `test/project/folder_watcher_test.dart` and, on macOS's own events,
/// `test/project/folder_watcher_events_test.dart` (task 253).
library;

import 'dart:async';
import 'dart:io';

import 'package:saqlume/project/folder_watcher.dart';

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
      await Future.any([got.future, Future.delayed(watchStep)]);
    }
    return await got.future.timeout(watchWait);
  } finally {
    await subscription.cancel();
  }
}

/// How often the backstop looks in its cases.
const watchLook = Duration(milliseconds: 100);

const watchStep = Duration(milliseconds: 100);

/// How long a case waits for what it expects; it goes on as soon as it
/// comes. Under load macOS tells an event late or never, and the backstop
/// looks at a tree at least ten seconds apart (task 211).
const watchWait = Duration(seconds: 60);
