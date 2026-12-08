import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  stdin.listen((_) {}, onDone: () => exit(1));
  if (goldenFileComparator case final LocalFileComparator local) {
    goldenFileComparator = RoundingGoldenComparator(
      local.basedir.resolve('golden_test.dart'),
    );
  }
  await testMain();
}
