import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/folder_watcher.dart';

import 'support/rounding_golden_comparator.dart';

/// Every case file under `test/` runs here first.
///
/// A `flutter test` killed mid-run — by a timeout around it, by the IDE's
/// stop, by a session that ended — leaves the flutter_tester of the file it
/// was running: nothing tells it, and it waits for its tool for ever. Found
/// 2026-10-21 with 41 of them, the oldest from 17 October. The tester's
/// stdin is a pipe from the tool, and the pipe closes when the tool goes:
/// the tester goes with it.
///
/// Goldens are compared allowing for the anti-aliasing of another macOS:
/// see [RoundingGoldenComparator].
///
/// The window's folder watcher looks at the folders itself, ten times
/// a second, instead of hearing macOS's events. `fseventsd` is one for the
/// whole Mac: with several files of cases waiting on it, or other builds
/// beside, an event came seconds late, at times more than a minute, and the
/// suite spent most of its ten minutes waiting (task 146; the cases that
/// failed waiting, task 253). The look is the window's own backstop
/// (task 210) and the files are real; what the events themselves do is
/// the subject of the files tagged `fsevents`, which make watchers of their
/// own and run alone, after the suite (`scripts/check.sh`).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  stdin.listen((_) {}, onDone: () => exit(1));
  FolderWatcher.shared = FolderWatcher(
    events: false,
    every: const Duration(milliseconds: 100),
    treeEvery: const Duration(milliseconds: 100),
  );
  if (goldenFileComparator case final LocalFileComparator local) {
    goldenFileComparator = RoundingGoldenComparator(
      local.basedir.resolve('golden_test.dart'),
    );
  }
  await testMain();
}
