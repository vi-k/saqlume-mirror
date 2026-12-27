import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Lets real file work go on until [done], and fails the case when it has
/// not come in [settleIoFor].
///
/// The work is real I/O, which the fake clock of a widget test does not
/// drive: what a widget started waits for the real loop, and what comes back
/// from it for the fake one. Each turn gives a little of both.
///
/// Much of what a case waits for is a folder's event, and macOS tells it
/// through `fseventsd`. Busy beside other builds, it told it seconds late:
/// this gave up silently after a hundred turns, a second or so, and the case
/// failed further on, at whatever had not happened yet.
///
/// The fake clock moves as the real one waited in each turn: the file work
/// has pauses of its own on it, as a read that found the file written over
/// under it has before it reads again. While the fake clock stood, that read
/// stood too, until this gave up (task 306).
Future<void> settleIo(WidgetTester tester, bool Function() done) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > settleIoFor) {
      fail('the file work did not settle in ${settleIoFor.inSeconds} s');
    }
    await tester.runAsync(() => Future<void>.delayed(_turn));
    await tester.pump(_turn);
  }
}

/// How long a turn of [settleIo] waits on the real loop, and how far it
/// moves the fake clock after.
const _turn = Duration(milliseconds: 10);

/// How long a case waits on the real clock for a folder's event
/// ([settleIo]): beside other sessions' builds `fseventsd` told one more
/// than ten seconds late (tasks 178 and 180). Well inside a case's own
/// ninety seconds (`dart_test.yaml`), so that the case says what it waited
/// for. A case that gets its event waits no longer for it.
const settleIoFor = Duration(seconds: 60);

/// Runs [work], a document's write, on the real loop and turns both loops
/// as [settleIo] does until it ends; what it threw is thrown here.
///
/// `tester.runAsync` alone turns only the real loop, and a document a widget
/// opened can have a step on the fake one ahead of [work] in its queue: a
/// re-read the folder told of while only the real loop turned. The write
/// then waits for the fake loop, which waits for `runAsync`, and the case
/// hung without CPU for minutes. Here it fails in a second, said.
Future<void> runIo(WidgetTester tester, Future<void> Function() work) async {
  var ended = false;
  Object? error;
  StackTrace? stack;
  await tester.runAsync(() async {
    unawaited(
      work().then(
        (_) => ended = true,
        onError: (Object e, StackTrace s) {
          error = e;
          stack = s;
          ended = true;
        },
      ),
    );
  });
  await settleIo(tester, () => ended);
  if (error case final error?) Error.throwWithStackTrace(error, stack!);
  expect(ended, isTrue, reason: 'the file work did not end');
}
