/// What the cases of [TodoBook] wait with: `test/todo/todo_book_test.dart`,
/// on the suite's folder watcher that looks, and
/// `test/todo/todo_book_events_test.dart`, on macOS's own events (task 253).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/todo/todo_book.dart';

/// A case's time: a wait below takes up to a minute.
const bookWait = Timeout(Duration(seconds: 90));

/// Polls every 20 ms, up to a minute, until [until] holds. The folder's
/// events come through `fseventsd`, and beside other builds they came later
/// than the three, then the ten seconds this once waited (tasks 178 and
/// 180).
Future<void> settleWatch(bool Function() until) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (!until()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('the watch did not settle in 60 s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Until [doc] has taken in a read of its file past the first [reads]
/// ([TodoDocument.reads]): the folder's event of what was written since has
/// come and been handled. A case where nothing is meant to happen waits for
/// this, not for a fixed time, which passes as well when the event comes
/// late, under load, after the case has looked.
Future<void> heard(TodoDocument doc, int reads) =>
    settleWatch(() => doc.reads > reads);

/// Until [witness], open on a file in a book of its own, reads [text]: the
/// folder's event of the write has come to the process. For a case where no
/// read of its own document is meant to come.
Future<void> witnessed(TodoDocument witness, String text) =>
    settleWatch(() => witness.text == text);

/// [doc] once it is no longer loading.
Future<TodoDocument> loaded(TodoDocument doc) async {
  await settleWatch(() => doc.state is! TodoLoading);
  return doc;
}
