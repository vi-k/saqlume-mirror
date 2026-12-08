import 'dart:async';
import 'dart:io';

/// Every case file under `test/` runs here first.
///
/// A `flutter test` killed mid-run — by a timeout around it, by the IDE's
/// stop, by a session that ended — leaves the flutter_tester of the file it
/// was running: nothing tells it, and it waits for its tool for ever. Found
/// 2026-10-21 with 41 of them, the oldest from 17 October. The tester's
/// stdin is a pipe from the tool, and the pipe closes when the tool goes:
/// the tester goes with it.
///
/// A copy of the app's `test/flutter_test_config.dart`: `flutter test` looks
/// for this file inside the package it runs, and the fork depends on nothing
/// of the app.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  stdin.listen((_) {}, onDone: () => exit(1));
  await testMain();
}
