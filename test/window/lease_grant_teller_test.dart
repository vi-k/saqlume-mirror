import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/tracker/tracker_model.dart' show TrackerProcess;
import 'package:saqlume/tracker/tracker_sessions.dart';
import 'package:saqlume/window/lease_grant_teller.dart';
import 'package:saqlume/window/sleeper_waker.dart' show SleeperWake;

import '../support/claude_screens.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';
import '../support/window_app.dart';
import '../support/window_consoles.dart';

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

/// The helper's box of the notes of grants: each lent by its session's id,
/// aside till the window says what became of it.
final class _FakeBox {
  _FakeBox(this.notes);

  /// The notes that wait, by the session's id.
  final Map<String, String> notes;

  /// The notes lent, by their id.
  final lent = <String, (String session, String text)>{};

  /// What was asked: the vendor and id of each session, its process's too.
  final asked = <String>[];
  final processes = <int?>[];
  final done = <String>[];
  final back = <String>[];

  /// The words the helper writes anew when asked for them again.
  static const anew =
      'Saqlume: the phone sim-1 you waited for is yours until 12:27.';

  /// Thrown in place of an answer.
  Object? refuses;

  /// Run before a take is answered.
  void Function() meanwhile = () {};

  var _serial = 0;

  Future<GrantNotice> take(
    String device, {
    required String vendor,
    required String sessionId,
    TrackerProcess? process,
    bool again = false,
  }) async {
    asked.add('$device $vendor $sessionId${again ? ' again' : ''}');
    processes.add(process?.pid);
    if (refuses case final error?) throw error;
    meanwhile();
    if (lent.values.any((each) => each.$1 == sessionId)) {
      return (note: null, lent: true);
    }
    final text = notes.remove(sessionId) ?? (again ? anew : null);
    if (text == null) return (note: null, lent: false);
    final id = 'n${++_serial}';
    lent[id] = (sessionId, text);
    return (note: (id: id, text: text), lent: false);
  }

  Future<void> went(String id) async {
    done.add(id);
    lent.remove(id);
  }

  Future<void> giveBack(String id) async {
    back.add(id);
    final (session, text) = lent.remove(id)!;
    notes[session] = text;
  }
}

/// The words that a phone waited for is the session's (tasks 45 and 468).
void main() {
  final until = DateTime(2026, 12, 1, 12, 27);
  const note = _FakeBox.anew;

  /// The snapshot's lease of `sim-1`, given from the queue to the row [id].
  Map<String, DeviceLease> given(
    String id, {
    bool claim = true,
    DateTime? till,
    String vendor = 'claude',
  }) => {
    'sim-1': DeviceLease(
      device: 'sim-1',
      platform: 'ios',
      holder: SessionHolder(vendor: vendor, rowId: id, live: true),
      until: till ?? until,
      claim: claim,
    ),
  };

  AgentSession row(String id, String conversation, {String? job, int? pid}) =>
      AgentSession(
        id: id,
        vendor: AgentVendor.claude,
        state: AgentSessionState.waitingInput,
        stateName: 'waitingInput',
        cwdBasename: 'hisbible',
        conversationId: conversation,
        jobId: job,
        pid: pid,
        startedAt: pid == null ? null : DateTime.utc(2026, 12, 8, 10, 0, pid),
      );

  final rows = [row('row-b', 'conv-b', job: '7a1b2c3d')];
  late Map<String, FakeSessionInput> inputs;
  late FakeSessionInput input;
  late _FakeBox box;
  late List<_FakeWake> wakes;
  late List<String> woken;

  /// The sessions asleep brought back, and whether one may be now.
  late List<String> roused;
  late bool rouses;

  LeaseGrantTeller telling(TrackerSessions sessions) => LeaseGrantTeller(
    sessions: () => sessions,
    wake: (holder, job) {
      woken.add('$holder $job');
      wakes.add(_FakeWake());
      return wakes.last;
    },
    rouse: (holder, row) {
      if (!rouses) return null;
      roused.add('$holder ${row.unloaded?.jobId ?? row.unloaded?.threadId}');
      wakes.add(_FakeWake());
      return wakes.last;
    },
    take: box.take,
    done: box.went,
    giveBack: box.giveBack,
  );

  late LeaseGrantTeller teller;

  setUp(() {
    input = FakeSessionInput();
    inputs = {'claude conv-b': input};
    box = _FakeBox({'conv-b': note});
    wakes = [];
    woken = [];
    roused = [];
    rouses = true;
    teller = telling(fakeSessions(inputs: inputs));
  });

  /// One snapshot, and what it sets off at once.
  void snapshot(
    FakeAsync async, [
    Map<String, DeviceLease>? leases,
    List<AgentSession>? shown,
  ]) {
    unawaited(teller.follow(leases ?? given('row-b'), shown ?? rows));
    async.flushMicrotasks();
  }

  test('go in on the first snapshot of the window: the phone was given '
      'before it came up', () {
    fakeAsync((async) {
      snapshot(async);
      expect(input.sent, [note]);
      expect(box.asked, ['sim-1 claude conv-b']);
      expect(box.done, ['n1']);
      expect(woken, isEmpty, reason: 'its console takes words already');
    });
  });

  test('go in while a job goes on under the turn that is over', () {
    fakeAsync((async) {
      input
        ..atWork = true
        ..rests = true;
      snapshot(async);
      expect(input.sent, [note]);
    });
  });

  test('are said once: the next snapshots of the grant type nothing', () {
    fakeAsync((async) {
      snapshot(async);
      snapshot(async);
      expect(input.sent, [note]);
      expect(box.asked, hasLength(1));
    });
  });

  test('come for a lease given from the queue alone', () {
    fakeAsync((async) {
      snapshot(async, given('row-b', claim: false));
      expect(box.asked, isEmpty);
      expect(input.sent, isEmpty);
    });
  });

  for (final (what, stands, goes)
      in <(String, void Function(), void Function())>[
        ('a turn', () => input.rests = false, () => input.rests = true),
        (
          'a question to the owner',
          () => input.askingOwner = true,
          () => input.askingOwner = false,
        ),
        (
          "the owner's draft",
          () => input.drafting = true,
          () => input.drafting = false,
        ),
      ]) {
    test('wait for $what to go, and the note stays in its box', () {
      fakeAsync((async) {
        stands();
        snapshot(async);
        expect(input.sent, isEmpty);
        expect(box.asked, isEmpty);
        expect(woken, isEmpty);
        goes();
        snapshot(async);
        expect(input.sent, [note]);
      });
    });
  }

  test('go back to the box when the console drops them, and are typed '
      'again', () {
    fakeAsync((async) {
      input.typing = true;
      snapshot(async);
      expect(input.sent, [note]);
      expect(box.done, isEmpty, reason: 'its Enter is still to come');
      snapshot(async);
      expect(input.sent, [note]);
      expect(box.asked, hasLength(1), reason: 'one attempt at a time');
      input.dropAll();
      async.flushMicrotasks();
      expect(box.back, ['n1']);

      input.typing = true;
      snapshot(async);
      expect(input.sent, [note, note]);
      input.sendAll();
      async.flushMicrotasks();
      expect(box.done, ['n2']);
      snapshot(async);
      expect(input.sent, hasLength(2));
    });
  });

  test('go back when the session went to work while the helper answered', () {
    fakeAsync((async) {
      box.meanwhile = () => input.rests = false;
      snapshot(async);
      expect(input.sent, isEmpty);
      expect(box.back, ['n1']);
      box.meanwhile = () {};
      input.rests = true;
      snapshot(async);
      expect(input.sent, [note]);
    });
  });

  test('are asked for again after a refusal and while they are lent', () {
    fakeAsync((async) {
      box.refuses = StateError('no answer');
      snapshot(async);
      expect(input.sent, isEmpty);

      box
        ..refuses = null
        ..lent['old'] = ('conv-b', note);
      snapshot(async);
      expect(input.sent, isEmpty);

      box.lent.clear();
      snapshot(async);
      expect(input.sent, [note]);
      expect(box.asked, hasLength(3));
    });
  });

  test('the session took itself are not asked for again', () {
    fakeAsync((async) {
      box.notes.clear();
      snapshot(async);
      snapshot(async);
      expect(input.sent, isEmpty);
      expect(box.asked, hasLength(1));
    });
  });

  test('come for each grant: the same phone given to the session again', () {
    fakeAsync((async) {
      snapshot(async);
      box.notes['conv-b'] = 'again';
      snapshot(async, given('row-b', till: DateTime(2026, 12, 1, 13)));
      expect(input.sent, [note, 'again']);
    });
  });

  test('come to a session with no console by one brought up unseen, and '
      'let go after', () {
    fakeAsync((async) {
      input.ready = false;
      snapshot(async);
      expect(woken, ['claude conv-b 7a1b2c3d']);
      async.elapse(const Duration(seconds: 3));
      expect(box.asked, isEmpty, reason: 'borrowed when the prompt is there');
      snapshot(async);
      expect(woken, hasLength(1));

      input
        ..ready = true
        ..typing = true;
      async.elapse(teller.pause);
      expect(input.sent, [note]);
      expect(wakes.single.let, 0, reason: 'held till Enter');
      input.sendAll();
      async.flushMicrotasks();
      expect(wakes.single.let, 1);
    });
  });

  test('bring a console up once a minute at most, and go into one that came '
      'later at once', () {
    fakeAsync((async) {
      input.ready = false;
      snapshot(async);
      wakes.single.failure = 'its viewer left';
      async.elapse(teller.pause);
      expect(wakes.single.let, 1);
      async.elapse(const Duration(seconds: 5));
      snapshot(async);
      expect(woken, hasLength(1));

      async.elapse(teller.wakeAgain);
      snapshot(async);
      expect(woken, hasLength(2));
      async.elapse(teller.patience + teller.pause);
      expect(wakes.last.let, 1, reason: 'its patience is over');
      expect(box.asked, isEmpty);

      input.ready = true;
      snapshot(async);
      expect(input.sent, [note]);
      expect(woken, hasLength(2));
    });
  });

  test('never bring a terminal up for codex', () {
    fakeAsync((async) {
      final codex = AgentSession(
        id: 'row-x',
        vendor: AgentVendor.codex,
        state: AgentSessionState.waitingInput,
        stateName: 'waitingInput',
        cwdBasename: 'x',
        threadId: 'thread-b',
      );
      inputs['codex thread-b'] = FakeSessionInput(ready: false);
      snapshot(async, given('row-x', vendor: 'codex'), [codex]);
      expect(woken, isEmpty);
      expect(box.asked, isEmpty);
    });
  });

  test('never go into a session the window does not type into, nor to a '
      'holder with no row', () {
    fakeAsync((async) {
      input.types = false;
      snapshot(async);
      snapshot(async, given('row-gone'));
      expect(box.asked, isEmpty);
      expect(woken, isEmpty);
    });
  });

  test('borrowed as the window goes are given back', () {
    fakeAsync((async) {
      box.meanwhile = () => teller.close();
      snapshot(async);
      expect(input.sent, isEmpty);
      expect(box.back, ['n1']);
    });
  });

  test('go into the console of the row the lease names, not another row of '
      'its conversation, by its process (task 179)', () {
    fakeAsync((async) {
      final other = FakeSessionInput();
      teller = telling(
        fakeSessions(
          // By the id alone, the other process's row.
          inputs: {'claude conv-b': other},
          byProcess: {('claude conv-b', 10): input},
        ),
      );
      snapshot(async, null, [
        row('row-b', 'conv-b', pid: 10),
        row('row-c', 'conv-b', pid: 20),
      ]);
      expect(input.sent, [note]);
      expect(other.sent, isEmpty);
      expect(box.processes, [10]);
    });
  });

  /// A codex window after `/new` shows its new thread and still holds
  /// under the one it left until its holdings follow it: a phone given to
  /// either is its own, and the helper gives a note only to the holder of
  /// its phone (task 308).
  group('of a codex window between two threads', () {
    // Built from the helper's words, as a snapshot brings it.
    final window = AgentSession.fromJson({
      ...agentSessionJson(
        id: 'row-x',
        vendor: 'codex',
        state: 'waitingInput',
        conversationId: 'thread-b',
        threadId: 'thread-b',
      ),
      'previous_thread_id': 'thread-a',
    });

    void handOver(FakeAsync async) {
      teller = telling(fakeSessions(inputs: {'codex thread-b': input}));
      snapshot(async, given('row-x', vendor: 'codex'), [window]);
    }

    test('a phone the thread it left holds: its note comes', () {
      fakeAsync((async) {
        box = _FakeBox({'thread-a': note});
        handOver(async);
        expect(input.sent, [note]);
        expect(box.done, ['n1']);
      });
    });

    test('a phone the thread it shows holds: its note comes, asked first', () {
      fakeAsync((async) {
        box = _FakeBox({'thread-b': note});
        handOver(async);
        expect(input.sent, [note]);
        expect(box.asked, ['sim-1 codex thread-b']);
      });
    });

    /// The window's row once it shows [thread], [left] still holding.
    AgentSession showing(String thread, {String? left}) => AgentSession(
      id: 'row-x',
      vendor: AgentVendor.codex,
      state: AgentSessionState.waitingInput,
      stateName: 'waitingInput',
      cwdBasename: 'x',
      threadId: thread,
      previousThreadId: left,
    );

    for (final (what, before, moves) in [
      ('from the thread it shows', showing('thread-a'), 1),
      // The new thread is asked for before the move, the old one after it.
      (
        'from the thread it left, between the two asked for',
        showing('thread-b', left: 'thread-a'),
        2,
      ),
    ]) {
      test('a note moved $what as it is asked for comes from the new one, '
          'and is asked for no more once taken', () {
        fakeAsync((async) {
          box = _FakeBox({'thread-a': note});
          final typing = FakeSessionInput();
          teller = telling(
            fakeSessions(
              inputs: {'codex thread-a': typing, 'codex thread-b': typing},
            ),
          );
          final grant = given('row-x', vendor: 'codex');
          var asks = 0;
          box.meanwhile = () {
            if (++asks == moves) {
              box.notes['thread-b'] = box.notes.remove('thread-a')!;
            }
          };
          snapshot(async, grant, [before]);
          expect(typing.sent, isEmpty);
          expect(box.asked, hasLength(moves));

          box.notes.remove('thread-b');
          snapshot(async, grant, [before]);
          expect(box.asked, hasLength(moves), reason: 'the same holders');

          box.notes['thread-b'] = note;
          final after = [showing('thread-b')];
          snapshot(async, grant, after);
          expect(typing.sent, [note]);
          expect(box.done, ['n1']);
          snapshot(async, grant, after);
          expect(typing.sent, [note]);
        });
      });
    }
  });

  // The helper hands a phone to a session asleep in its turn, and names its
  // grey row the holder (task 480).
  group('of a session unloaded since it queued', () {
    AgentSession asleep(AgentSession row, {bool own = true}) =>
        row.stoppedAt(DateTime(2026, 12))!.withOwn(own);
    final grey = asleep(row('grey-b', 'conv-b', job: '7a1b2c3d'));

    test('bring it back unseen, and go in once its prompt takes words', () {
      fakeAsync((async) {
        // Nothing of it runs: the window has no console of its.
        inputs.clear();
        snapshot(async, given('grey-b'), [grey]);
        expect(roused, ['claude conv-b 7a1b2c3d']);
        async.elapse(const Duration(seconds: 20));
        expect(box.asked, isEmpty, reason: 'its process starts still');

        // Its process is up under a row of its own, the prompt not yet.
        inputs['claude conv-b'] = input
          ..ready = false
          ..rests = false;
        snapshot(async);
        async.elapse(const Duration(seconds: 5));
        expect(woken, isEmpty, reason: 'one attempt at a time');
        input
          ..ready = true
          ..typing = true;
        async.elapse(teller.pause);
        expect(input.sent, [note]);
        expect(wakes.single.let, 0, reason: 'held till Enter');
        input.sendAll();
        async.flushMicrotasks();
        expect(wakes.single.let, 1);
        expect(box.done, ['n1']);

        input.rests = true;
        snapshot(async);
        expect(
          box.asked,
          hasLength(1),
          reason: 'its row is new, not the grant',
        );
      });
    });

    test('bring back a conversation of codex the same way', () {
      fakeAsync((async) {
        inputs.clear();
        box = _FakeBox({'thread-b': note});
        teller = telling(fakeSessions(inputs: inputs));
        final thread = asleep(
          AgentSession(
            id: 'grey-x',
            vendor: AgentVendor.codex,
            state: AgentSessionState.waitingInput,
            stateName: 'waitingInput',
            cwdBasename: 'x',
            threadId: 'thread-b',
          ),
        );
        snapshot(async, given('grey-x', vendor: 'codex'), [thread]);
        expect(roused, ['codex thread-b thread-b']);
        inputs['codex thread-b'] = input;
        async.elapse(teller.pause);
        expect(input.sent, [note]);
      });
    });

    test('try again a minute later while the phone is its', () {
      fakeAsync((async) {
        inputs.clear();
        snapshot(async, given('grey-b'), [grey]);
        wakes.single.failure = 'attach ended with 1';
        async.elapse(teller.pause);
        expect(wakes.single.let, 1);
        snapshot(async, given('grey-b'), [grey]);
        expect(roused, hasLength(1));

        async.elapse(teller.wakeAgain);
        snapshot(async, given('grey-b'), [grey]);
        expect(roused, hasLength(2));
        async.elapse(teller.sleeperPatience + teller.pause);
        expect(wakes.last.let, 1, reason: 'its patience is over');
        expect(box.asked, isEmpty);
        expect(box.notes, {'conv-b': note});
      });
    });

    test('wait while it may not be brought back, not a minute more', () {
      fakeAsync((async) {
        inputs.clear();
        rouses = false;
        snapshot(async, given('grey-b'), [grey]);
        expect(roused, isEmpty);
        rouses = true;
        snapshot(async, given('grey-b'), [grey]);
        expect(roused, hasLength(1));
      });
    });

    test("leave a session that is not Saqlume's asleep", () {
      fakeAsync((async) {
        inputs.clear();
        snapshot(async, given('grey-b'), [asleep(rows.single, own: false)]);
        snapshot(async, given('row-b'), [asleep(rows.single, own: false)]);
        expect(roused, isEmpty);
      });
    });

    for (final (how, read) in [
      ('typed', () => box.done),
      ('that it read itself', () => <String>[]),
    ]) {
      test('$how and unloaded before it took the phone: it is brought back '
          'and told anew, once', () {
        fakeAsync((async) {
          if (how != 'typed') box.notes.clear();
          snapshot(async);
          expect(box.done, read());
          final before = input.sent.length;
          input.sent.clear();
          box.asked.clear();

          final console = inputs.remove('claude conv-b')!;
          snapshot(async, given('grey-b'), [grey]);
          expect(roused, ['claude conv-b 7a1b2c3d']);
          inputs['claude conv-b'] = console;
          async.elapse(teller.pause);
          expect(box.asked, ['sim-1 claude conv-b again']);
          expect(input.sent, [note]);

          // The grey row stands a snapshot longer, then the new one.
          async.elapse(teller.wakeAgain);
          snapshot(async, given('grey-b'), [grey]);
          snapshot(async);
          snapshot(async);
          expect(roused, hasLength(1));
          expect(input.sent, [note]);
          expect(before, how == 'typed' ? 1 : 0);
        });
      });
    }

    test('stop waiting for it as the window goes', () {
      fakeAsync((async) {
        inputs.clear();
        snapshot(async, given('grey-b'), [grey]);
        teller.close();
        async.elapse(teller.pause);
        expect(wakes.single.let, 1);
        expect(async.pendingTimers, isEmpty);
      });
    });
  });

  group('holdersOfRow', () {
    test('names Claude Code by its conversation and codex by its thread, '
        'then by the thread its window left', () {
      final codex = AgentSession(
        id: 'row-c',
        vendor: AgentVendor.codex,
        state: AgentSessionState.waitingInput,
        stateName: 'waitingInput',
        cwdBasename: 'x',
        threadId: 'thread-c',
        previousThreadId: 'thread-a',
      );
      expect(holdersOfRow('row-b', [row('row-b', 'conv-b')]), [
        'claude conv-b',
      ]);
      expect(holdersOfRow('row-c', [codex]), [
        'codex thread-c',
        'codex thread-a',
      ]);
      expect(holdersOfRow('row-z', [codex]), isEmpty);
    });
  });

  // The window whole: its first snapshot has a phone given to a session
  // with a job under its turn and no console. One comes up unseen, the
  // centre where it was, and the words go in.
  testWidgets('the window brings a console up unseen and types the words '
      'into it', (tester) async {
    const job = '7a1b2c3d';
    final helper = FakeHelper()
      ..reply('grant_notice_take', {
        'device': 'sim-1',
        'notice': {'id': 'n1', 'text': note},
      });
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot:
          snapshotJson(
              agents: [
                agentSessionJson(
                  id: 'row-b',
                  vendor: 'claude',
                  state: 'backgroundJob',
                  conversationId: 'conv-b',
                  jobId: job,
                ),
              ],
            )
            ..['device_leases'] = [
              {
                'device': 'sim-1',
                'platform': 'ios',
                'holder': {
                  'kind': 'session',
                  'vendor': 'claude',
                  'row_id': 'row-b',
                  'live': true,
                },
                'until': '2026-12-01T12:27:00Z',
                'apps': <Object?>[],
                'waiting': <Object?>[],
                'claim': true,
              },
            ],
    );
    final conductor = opened.consoles.conductor;
    final section = opened.controller.section;
    final woken = conductor.consoleShowing(job);
    expect(woken, isNotNull, reason: 'brought up');
    await ttyIn(tester, woken!);
    world.ptys.single.say(claudePrompt);
    for (var turn = 0; turn < 30; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(world.ptys.single.written.join(), contains(note));
    expect(
      [
        for (final request in helper.requests)
          if (request.type.startsWith('grant_notice_')) request.type,
      ],
      ['grant_notice_take', 'grant_notice_done'],
    );
    expect(conductor.shown, isNull, reason: 'unseen');
    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.section, section);
    await hostAsks(tester, 'beforeQuit');
  });

  // The same window with the session asleep, only its grey row there: the
  // console comes up on its job, and the words wait for its process.
  testWidgets('the window brings a session asleep back unseen', (tester) async {
    const job = '7a1b2c3d';
    final helper = FakeHelper()
      ..reply('grant_notice_take', {
        'device': 'sim-1',
        'notice': {'id': 'n1', 'text': note},
      });
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    Map<String, Object?> lease(String row) => {
      'device': 'sim-1',
      'platform': 'ios',
      'holder': {
        'kind': 'session',
        'vendor': 'claude',
        'row_id': row,
        'live': true,
      },
      'until': '2026-12-01T12:27:00Z',
      'apps': <Object?>[],
      'waiting': <Object?>[],
      'claim': true,
    };
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        agents: const [],
        unloadedSessions: [
          unloadedSessionJson(jobId: job, conversationId: 'conv-b', own: true),
        ],
      )..['device_leases'] = [lease('job-claude-501-$job')],
    );
    final conductor = opened.consoles.conductor;
    final woken = conductor.consoleShowing(job);
    expect(woken, isNotNull, reason: 'brought up');
    await ttyIn(tester, woken!);
    world.ptys.single.say(claudePrompt);
    await tester.pump(const Duration(seconds: 1));
    expect(world.ptys.single.written.join(), isNot(contains(note)));

    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'row-b',
            vendor: 'claude',
            state: 'waitingInput',
            conversationId: 'conv-b',
            jobId: job,
          ),
        ],
      )..['device_leases'] = [lease('row-b')],
    );
    for (var turn = 0; turn < 30; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(world.ptys.single.written.join(), contains(note));
    expect(conductor.shown, isNull, reason: 'unseen');
    expect(opened.controller.centreJob, isNull);
    await hostAsks(tester, 'beforeQuit');
  });
}
