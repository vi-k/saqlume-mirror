import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/todo/todo_book.dart';

/// Lets a [TodoBook]'s file work go on until [done], and fails the case
/// when it has not come in [settleTodoIoFor].
///
/// The work is real I/O, which the fake clock of a widget test does not
/// drive: what a widget started waits for the real loop, and what comes back
/// from it for the fake one. Each turn gives a little of both.
///
/// Much of what a case waits for is a folder's event, and macOS tells it
/// through `fseventsd`. Busy beside other builds, it told it seconds late:
/// this gave up silently after a hundred turns, a second or so, and the case
/// failed further on, at whatever had not happened yet.
Future<void> settleTodoIo(WidgetTester tester, bool Function() done) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > settleTodoIoFor) {
      fail('the file work did not settle in ${settleTodoIoFor.inSeconds} s');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

/// How long a case waits on the real clock for a folder's event
/// ([settleTodoIo]): beside other sessions' builds `fseventsd` told one more
/// than ten seconds late (tasks 178 and 180). Well inside a case's own
/// ninety seconds (`dart_test.yaml`), so that the case says what it waited
/// for. A case that gets its event waits no longer for it.
const settleTodoIoFor = Duration(seconds: 60);

/// Runs [work], a document's write, on the real loop and turns both loops
/// as [settleTodoIo] does until it ends; what it threw is thrown here.
///
/// `tester.runAsync` alone turns only the real loop, and a document a widget
/// opened can have a step on the fake one ahead of [work] in its queue: a
/// re-read the folder told of while only the real loop turned. The write
/// then waits for the fake loop, which waits for `runAsync`, and the case
/// hung without CPU for minutes. Here it fails in a second, said.
Future<void> runTodoIo(
  WidgetTester tester,
  Future<void> Function() work,
) async {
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
  await settleTodoIo(tester, () => ended);
  if (error case final error?) Error.throwWithStackTrace(error, stack!);
  expect(ended, isTrue, reason: 'the file work did not end');
}

/// Takes the case's widgets away and disposes [book] inside the case,
/// writing what is pending, with both loops turning as in [settleTodoIo]: a
/// document a widget opened has its reads on the fake one. The widgets go
/// first, as a document read meanwhile would rebuild them over a disposed
/// one.
Future<void> closeTodoBook(WidgetTester tester, TodoBook book) async {
  await tester.pumpWidget(const SizedBox.shrink());
  var closed = false;
  await tester.runAsync(() async {
    unawaited(book.dispose().then((_) => closed = true));
  });
  await settleTodoIo(tester, () => closed);
  expect(closed, isTrue, reason: 'the book did not close');
}

/// A [TodoBook.find] that reads the disk at once and answers in the same
/// turn ([SynchronousFuture]), for cases over the offer of found files: the
/// book's own looks on an isolate, which the fake clock does not wait for.
Future<TodoFound> findTodoAtOnce(String project) =>
    SynchronousFuture(findTodoNow(project));
