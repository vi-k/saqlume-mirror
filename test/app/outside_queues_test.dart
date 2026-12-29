import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/outside_queue_answer.dart';
import 'package:saqlume/app/outside_queue_command.dart';
import 'package:saqlume/app/outside_queues.dart';
import 'package:saqlume/core/model/outside_queue.dart';
import 'package:saqlume/core/model/project_queue.dart';

final class _Asking implements OutsideAsking {
  _Asking(this.command);

  final String command;
  final _said = Completer<OutsideSaid>();
  final _gone = Completer<void>();
  final stops = <Duration?>[];

  void end(OutsideSaid said, {bool gone = true}) {
    if (!_said.isCompleted) _said.complete(said);
    if (gone) go();
  }

  void go() => _gone.complete();

  @override
  Future<OutsideSaid> get said => _said.future;
  @override
  Future<void> get gone => _gone.future;
  @override
  Future<void> stop({Duration? within}) async => stops.add(within);
}

OutsideEnded _jobs(int count) => OutsideEnded(
  code: 0,
  output:
      '{"saqlume_queue":1,"waiting":[],"running":['
      '${[for (var at = 0; at < count; at++) '{"id":"$at","title":"t"}'].join(',')}]}',
);

OutsideQueue _queue(String name, [String command = 'c']) => OutsideQueue(
  name: name,
  command: command,
  allowed: QueueAllowed(at: DateTime.utc(2026)),
);

void main() {
  void run(
    void Function(FakeAsync time, OutsideQueues queues, List<_Asking> asked)
    body,
  ) => fakeAsync((time) {
    final asked = <_Asking>[];
    final queues = OutsideQueues(
      start: (command) {
        final asking = _Asking(command);
        asked.add(asking);
        return asking;
      },
      now: () => DateTime.utc(2026).add(time.elapsed),
    );
    body(time, queues, asked);
    queues.dispose();
  });

  void see(OutsideQueues queues, {bool place = true, bool window = true}) =>
      queues.watch(place: place, window: window);

  test('it asks only while both the place and the window are on show', () {
    run((time, queues, asked) {
      queues.follow([_queue('a')]);
      see(queues, window: false);
      see(queues, place: false);
      time.elapse(const Duration(minutes: 5));
      expect(asked, isEmpty);
      see(queues);
      expect(asked, hasLength(1));
      asked.last.end(_jobs(1));
      time.elapse(const Duration(seconds: 9));
      expect(asked, hasLength(1));
      time.elapse(const Duration(seconds: 1));
      expect(asked, hasLength(2));
      see(queues, place: false);
      asked.last.end(_jobs(1));
      time.elapse(const Duration(minutes: 5));
      expect(asked, hasLength(2));
    });
  });

  test('a place shut forgets, and the answer on its way too', () {
    run((time, queues, asked) {
      queues.follow([_queue('a')]);
      see(queues);
      asked.last.end(_jobs(3));
      time.elapse(const Duration(seconds: 10));
      expect(queues.of('a')!.answer!.running, hasLength(3));
      see(queues, place: false);
      expect(queues.of('a')!.answer, isNull);
      see(queues);
      // One at a time: the old one still runs.
      expect(asked, hasLength(2));
      asked.last.end(_jobs(2));
      time.flushMicrotasks();
      expect(queues.of('a')!.answer, isNull);
      expect(asked, hasLength(3));
      asked.last.end(_jobs(1));
      time.flushMicrotasks();
      expect(queues.of('a')!.answer!.running, hasLength(1));
    });
  });

  test('a window covered keeps the answer fifteen seconds', () {
    for (final (away, kept) in [(5, true), (60, false)]) {
      run((time, queues, asked) {
        queues.follow([_queue('a')]);
        see(queues);
        asked.last.end(_jobs(1));
        time.flushMicrotasks();
        see(queues, window: false);
        time.elapse(Duration(seconds: away));
        expect(asked, hasLength(1));
        see(queues);
        expect(queues.of('a')!.answer != null, kept, reason: '$away');
        expect(asked, hasLength(2));
      });
    }
  });

  test('the first answer is spoken of when it takes long', () {
    run((time, queues, asked) {
      queues.follow([_queue('a')]);
      see(queues);
      time.elapse(const Duration(milliseconds: 1900));
      expect(queues.of('a')!.slow, isFalse);
      time.elapse(const Duration(milliseconds: 200));
      expect(queues.of('a')!.slow, isTrue);
      asked.last.end(_jobs(0));
      time.flushMicrotasks();
      expect(queues.of('a')!.slow, isFalse);
      time.elapse(const Duration(seconds: 15));
      expect(queues.of('a')!.slow, isFalse, reason: 'the second is not');
    });
  });

  test('no connection keeps the jobs and tells since when', () {
    run((time, queues, asked) {
      queues.follow([_queue('a')]);
      see(queues);
      asked.last.end(const OutsideEnded(code: 75));
      time.elapse(const Duration(seconds: 10));
      expect(queues.of('a')!.trouble, isA<OutsideAway>());
      expect(queues.of('a')!.answeredAt, isNull);
      asked.last.end(_jobs(2));
      time.elapse(const Duration(seconds: 10));
      expect(queues.of('a')!.trouble, isNull);
      asked.last.end(const OutsideEnded(code: 75));
      time.flushMicrotasks();
      final state = queues.of('a')!;
      expect(state.trouble, isA<OutsideAway>());
      expect(state.answer!.running, hasLength(2));
      expect(state.answeredAt, DateTime.utc(2026, 1, 1, 0, 0, 10));
    });
  });

  test('what went wrong is told by its kind', () {
    run((time, queues, asked) {
      queues.follow([_queue('a')]);
      see(queues);
      asked.last.end(const OutsideEnded(code: 1, trouble: 'why'));
      time.elapse(const Duration(seconds: 10));
      final broken = queues.of('a')!.trouble! as OutsideBroken;
      expect((broken.said as OutsideEnded).trouble, 'why');
      asked.last.end(const OutsideEnded(code: 0, output: '{'));
      time.flushMicrotasks();
      expect(
        (queues.of('a')!.trouble! as OutsideMisread).fault,
        const OutsideShapeFault.notJson(1),
      );
    });
  });

  test('a command that hung is told at once and asked in a minute', () {
    run((time, queues, asked) {
      queues.follow([_queue('a')]);
      see(queues);
      asked.last.end(const OutsideLate(), gone: false);
      time.flushMicrotasks();
      expect(
        (queues.of('a')!.trouble! as OutsideBroken).said,
        isA<OutsideLate>(),
      );
      time.elapse(const Duration(seconds: 2));
      asked.last.go();
      time.elapse(const Duration(seconds: 57));
      expect(asked, hasLength(1));
      time.elapse(const Duration(seconds: 1));
      expect(asked, hasLength(2));
      // One that does not go is not joined by another.
      asked.last.end(const OutsideLate(), gone: false);
      time.elapse(const Duration(minutes: 5));
      expect(asked, hasLength(2));
      asked.last.go();
      time.flushMicrotasks();
      expect(asked, hasLength(3));
    });
  });

  test('a command changed is asked anew, one taken off is stopped', () {
    run((time, queues, asked) {
      queues.follow([_queue('a', 'one'), _queue('b', 'two')]);
      see(queues);
      expect(asked.map((one) => one.command), ['one', 'two']);
      queues.follow([_queue('a', 'three')]);
      expect(asked.map((one) => one.stops.length), [1, 1, 0]);
      expect(asked.last.command, 'three');
      expect(queues.of('b'), isNull);
      asked.first.end(_jobs(5));
      time.flushMicrotasks();
      expect(queues.of('a')!.answer, isNull);
      asked.last.end(_jobs(1));
      time.flushMicrotasks();
      expect(queues.of('a')!.answer!.running, hasLength(1));
      // The same again is nothing new.
      var told = 0;
      queues
        ..addListener(() => told++)
        ..follow([_queue('a', 'three')]);
      expect(told, 0);
    });
  });

  test('the end stops all that runs, in 300 ms, and asks no more', () {
    run((time, queues, asked) {
      queues.follow([_queue('a', 'one'), _queue('b', 'two')]);
      see(queues);
      queues.follow([_queue('b', 'two')]);
      var stopped = false;
      unawaited(queues.stop().then((_) => stopped = true));
      time.flushMicrotasks();
      expect(stopped, isTrue);
      for (final one in asked) {
        expect(one.stops.last, const Duration(milliseconds: 300));
        one.end(_jobs(1));
      }
      time.elapse(const Duration(minutes: 5));
      expect(asked, hasLength(2));
    });
  });

  test('an application that goes on after the end asks again', () {
    run((time, queues, asked) {
      queues.follow([_queue('a')]);
      see(queues);
      unawaited(queues.stop());
      asked.single.end(const OutsideLate());
      time.elapse(const Duration(minutes: 5));
      expect(asked, hasLength(1));
      queues.resume();
      expect(asked, hasLength(2));
      asked.last.end(_jobs(1));
      time.flushMicrotasks();
      expect(queues.of('a')!.answer!.running, hasLength(1));
      time.elapse(OutsideQueues.step);
      expect(asked, hasLength(3));
      asked.last.end(_jobs(1));
    });
  });
}
