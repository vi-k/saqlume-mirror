import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/ipc/routine_calls.dart';
import 'package:saqlume/window/run_session_teller.dart';
import 'package:saqlume/window/sleeper_waker.dart';

import '../support/tracker_sessions_fakes.dart';

final class _FakeWake implements SleeperWake {
  @override
  String? failure;

  @override
  bool comingUp = false;

  /// How many times [done] was called.
  var let = 0;

  @override
  void done() => let++;
}

/// The words the helper has for the session of a periodic run after the
/// Mac's sleep (task 399).
void main() {
  const holder = 'claude r1';
  const order = RoutineSayOrder(
    project: '/Users/me/mail',
    run: 'check-mail-3',
    holder: holder,
    text: 'Saqlume: go on',
  );

  late Map<String, FakeSessionInput> inputs;
  late List<_FakeWake> wakes;
  late RunSessionTeller teller;

  setUp(() {
    inputs = {};
    wakes = [];
    final sessions = fakeSessions(inputs: inputs);
    teller = RunSessionTeller(
      sessions: () => sessions,
      wake: (holder) {
        wakes.add(_FakeWake());
        return wakes.last;
      },
    );
  });

  /// What [RunSessionTeller.say] answered by now; null while it waits.
  bool? Function() say(FakeAsync async) {
    bool? answer;
    teller.say(order).then((said) => answer = said);
    async.flushMicrotasks();
    return () => answer;
  }

  test('go into a session at rest, and are said once they went', () {
    fakeAsync((async) {
      final input = inputs[holder] = FakeSessionInput()..typing = true;
      final answer = say(async);
      expect(input.sent, ['Saqlume: go on']);
      expect(answer(), isNull, reason: 'its Enter is still to come');
      expect(wakes.single.let, 0, reason: 'held till then');
      input.sendAll();
      async.flushMicrotasks();
      expect(answer(), isTrue);
      expect(wakes.single.let, 1);
    });
  });

  test('the console drops are not said', () {
    fakeAsync((async) {
      final input = inputs[holder] = FakeSessionInput()..typing = true;
      final answer = say(async);
      input.dropAll();
      async.flushMicrotasks();
      expect(answer(), isFalse);
      expect(wakes.single.let, 1);
    });
  });

  test('never go into a turn going, a question to the owner, the owner\'s '
      'words or a session gone', () {
    for (final input in [
      FakeSessionInput(atWork: true),
      FakeSessionInput(askingOwner: true),
      FakeSessionInput()..drafting = true,
      null,
    ]) {
      fakeAsync((async) {
        inputs.clear();
        if (input != null) inputs[holder] = input;
        final answer = say(async);
        expect(answer(), isFalse);
        expect(input?.sent ?? const [], isEmpty);
        expect(wakes, isEmpty, reason: 'no console is brought up for it');
      });
    }
  });

  test('about a place go into a session with a job under it, and into no turn '
      'that goes (task 552)', () {
    for (final (input, goes) in [
      (FakeSessionInput(atWork: true)..rests = true, true),
      (FakeSessionInput(atWork: true)..rests = false, false),
      (FakeSessionInput()..rests = false, false),
    ]) {
      fakeAsync((async) {
        inputs[holder] = input;
        bool? answer;
        teller
            .tell(const SessionSayOrder(holder: holder, text: 'Saqlume: place'))
            .then((told) => answer = told);
        async.flushMicrotasks();
        expect(answer, goes);
        expect(input.sent, [if (goes) 'Saqlume: place']);
      });
    }
  });

  test('wait for a console brought up unseen', () {
    fakeAsync((async) {
      final input = inputs[holder] = FakeSessionInput(ready: false);
      final answer = say(async);
      async.elapse(const Duration(seconds: 3));
      expect(answer(), isNull);
      input.ready = true;
      async.elapse(teller.pause);
      expect(input.sent, ['Saqlume: go on']);
      expect(answer(), isTrue);
      expect(wakes.single.let, 1);
    });
  });

  test('are given up when the console does not come, the session goes to '
      'work or the patience is over', () {
    fakeAsync((async) {
      inputs[holder] = FakeSessionInput(ready: false);
      final failed = say(async);
      wakes.last.failure = 'its viewer left';
      async.elapse(teller.pause);
      expect(failed(), isFalse);

      final working = say(async);
      inputs[holder]!.atWork = true;
      async.elapse(teller.pause);
      expect(working(), isFalse);

      inputs[holder]!.atWork = false;
      final late = say(async);
      async.elapse(teller.patience + teller.pause);
      expect(late(), isFalse);
      expect(wakes.map((wake) => wake.let), everyElement(1));
      expect(inputs[holder]!.sent, isEmpty);
    });
  });
}
