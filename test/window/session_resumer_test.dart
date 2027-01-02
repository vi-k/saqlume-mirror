import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/ipc/routine_calls.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/window/session_resumer.dart';
import 'package:saqlume/window/sleeper_waker.dart';

import '../support/snapshot_fixtures.dart';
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

/// The words the helper has for a session an error stopped (task 642).
void main() {
  const order = SessionGoOnOrder(
    holder: 'claude conv-1',
    episode: 'e1',
    text: 'Saqlume: the limit has reset.',
  );

  AgentSession live({String? episode = 'e1'}) => AgentSession.fromJson({
    ...agentSessionJson(
      vendor: 'claude',
      state: 'waitingInput',
      jobId: 'aaaa0001',
      conversationId: 'conv-1',
    ),
    if (episode != null) 'resuming': {'episode': episode, 'why': 'limit'},
  });
  AgentSession asleep() => UnloadedSession.fromJson({
    ...unloadedSessionJson(jobId: 'aaaa0001', conversationId: 'conv-1'),
    'resuming': {'episode': 'e1', 'why': 'limit'},
  }).asRow;

  late List<AgentSession> rows;
  late FakeSessionInput? input;
  late List<_FakeWake> wakes;
  late bool wakeable;
  late bool draftComes;
  late SessionResumer resumer;

  setUp(() {
    rows = [live()];
    input = FakeSessionInput();
    wakes = [];
    wakeable = true;
    draftComes = false;
    resumer = SessionResumer(
      rows: () => rows,
      inputOf: (row) => input,
      wake: (holder, row) {
        if (!wakeable) return null;
        wakes.add(_FakeWake());
        return wakes.last;
      },
      draftComes: (row) => draftComes,
    );
  });

  /// What [SessionResumer.goOn] answered by now; null while it waits.
  bool? Function() goOn(FakeAsync async, [SessionGoOnOrder said = order]) {
    bool? answer;
    resumer.goOn(said).then((went) => answer = went);
    async.flushMicrotasks();
    return () => answer;
  }

  test('go into the session that waits for that error, once they went', () {
    fakeAsync((async) {
      input!.typing = true;
      final answer = goOn(async);
      expect(input!.sent, ['Saqlume: the limit has reset.']);
      expect(answer(), isNull, reason: 'its Enter is still to come');
      expect(wakes.single.let, 0, reason: 'held till then');
      input!.sendAll();
      async.flushMicrotasks();
      expect(answer(), isTrue);
      expect(wakes.single.let, 1);
    });
  });

  test('never go into one that waits no more, or for another error', () {
    for (final row in [live(episode: null), live(episode: 'e2'), null]) {
      fakeAsync((async) {
        rows = [?row];
        expect(goOn(async)(), isFalse);
        expect(input!.sent, isEmpty);
        expect(wakes, isEmpty, reason: 'no console is brought up for it');
      });
    }
  });

  test("never go over a question, the owner's words or a turn", () {
    for (final taken in [
      FakeSessionInput(askingOwner: true),
      FakeSessionInput()..drafting = true,
      FakeSessionInput()..historyWords = true,
      FakeSessionInput()..rests = false,
    ]) {
      fakeAsync((async) {
        input = taken;
        expect(goOn(async)(), isFalse);
        expect(taken.sent, isEmpty);
        expect(wakes, isEmpty);
      });
    }
  });

  test('bring an unloaded session back and wait for its prompt', () {
    fakeAsync((async) {
      rows = [asleep()];
      input = null;
      final answer = goOn(async);
      async.elapse(const Duration(seconds: 5));
      input = FakeSessionInput(ready: false)..asksInstead = true;
      async.elapse(const Duration(seconds: 5));
      expect(answer(), isNull);
      rows = [live()];
      input!
        ..ready = true
        ..asksInstead = false;
      async.elapse(resumer.pause);
      expect(input!.sent, hasLength(1));
      expect(answer(), isTrue);
      expect(wakes.single.let, 1);
    });
  });

  // The switch turned off or the owner's own message while the console came
  // up.
  test('are taken back while the console comes up', () {
    for (final change in <void Function()>[
      () => rows = [live(episode: null)],
      () => rows = [],
      () => input!.drafting = true,
      () => wakes.last.failure = 'its viewer left',
    ]) {
      fakeAsync((async) {
        rows = [live()];
        input = FakeSessionInput(ready: false);
        final answer = goOn(async);
        async.elapse(const Duration(seconds: 1));
        expect(answer(), isNull);
        change();
        if (wakes.last.failure == null) input!.ready = true;
        async.elapse(resumer.pause);
        expect(answer(), isFalse);
        expect(input!.sent, isEmpty);
        expect(wakes.last.let, 1);
      });
    }
  });

  // Codex comes up with an empty composer a moment before the draft of the
  // owner's is back in it (the review of task 642, finding 11).
  test("wait for the owner's draft on its way back, and give way to it", () {
    fakeAsync((async) {
      draftComes = true;
      final answer = goOn(async);
      async.elapse(const Duration(seconds: 2));
      expect(input!.sent, isEmpty);
      expect(answer(), isNull);
      input!.drafting = true;
      draftComes = false;
      async.elapse(resumer.pause);
      expect(answer(), isFalse);
      expect(input!.sent, isEmpty);
    });
    fakeAsync((async) {
      // Not taken by codex, it stays kept elsewhere and holds nothing up.
      input = FakeSessionInput();
      draftComes = true;
      final answer = goOn(async);
      async.elapse(const Duration(seconds: 2));
      draftComes = false;
      async.elapse(resumer.pause);
      expect(answer(), isTrue);
    });
  });

  test('are given up within the minute the helper waits', () {
    fakeAsync((async) {
      input = FakeSessionInput(ready: false);
      final answer = goOn(async);
      async.elapse(const Duration(seconds: 41));
      expect(answer(), isFalse);
      expect(wakes.single.let, 1);
    });
  });

  test("a thread of codex's is typed into in the terminal it is in, and "
      'brought up in one where it is in none', () {
    const thread = SessionGoOnOrder(
      holder: 'codex T1',
      episode: 'e1',
      text: 'Saqlume: on',
    );
    final row = AgentSession.fromJson({
      ...agentSessionJson(vendor: 'codex', state: 'waitingInput'),
      'thread_id': 't1',
      'resuming': {'episode': 'e1', 'why': 'connection'},
    });
    fakeAsync((async) {
      rows = [row];
      expect(goOn(async, thread)(), isTrue);
      expect(wakes, isEmpty);

      final resumed = input = FakeSessionInput(ready: false)..types = false;
      final answer = goOn(async, thread);
      expect(wakes, hasLength(1));
      input = FakeSessionInput();
      async.elapse(resumer.pause);
      expect(answer(), isTrue);
      expect(resumed.sent, isEmpty);

      // In a terminal outside the window.
      input = null;
      wakeable = false;
      expect(goOn(async, thread)(), isFalse);
    });
  });
}
