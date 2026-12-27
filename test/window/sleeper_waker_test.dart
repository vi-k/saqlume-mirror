import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/codex_draft.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/snapshot.dart';
import 'package:saqlume/window/sleeper_waker.dart';

import '../support/claude_screens.dart';
import '../support/codex_editor.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';
import '../support/window_app.dart';
import '../support/window_consoles.dart';

/// A sleeping holder brought back as a case sees it: what it says of
/// itself, and how often it was let go.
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

/// The waker of task 277 over fake consoles and a fake helper's box.
void main() {
  const s1 = 'claude s1';
  const s2 = 'codex 01a164ad-82ff-7c60-b8ab-944bee4e580a';
  const pause = Duration(milliseconds: 250);

  late Map<String, FakeSessionInput> inputs;
  late Set<String> asleep;
  late List<String> missed;
  late List<TrackerOwed> roused;
  late Map<String, _FakeWake> wakes;
  late Map<String, List<TrackerNote>> box;
  late List<List<Object>> givenBack;
  late List<List<Object>> went;
  late List<String> taken;
  late SleeperWaker waker;
  Object? takeFails;
  Object? giveBackFails;
  String? rouseRefuses;
  // Called once the helper answered a take, before the window has the
  // notes.
  void Function()? onTaken;

  TrackerOwed owed(String holder, int serial) => TrackerOwed(
    holder: holder,
    serial: serial,
    jobId: holder == s1 ? 'bb0b8993' : null,
    threadId: holder == s2 ? holder.split(' ').last : null,
  );

  setUp(() {
    inputs = {};
    asleep = {s1, s2};
    missed = [];
    roused = [];
    wakes = {};
    box = {
      s1: [
        (id: 'n1', text: 'Saqlume: a word on task 4'),
        (id: 'n2', text: 'Saqlume: task 4 accepted'),
      ],
      s2: [(id: 'n3', text: 'Saqlume: a word on task 5')],
    };
    givenBack = [];
    went = [];
    taken = [];
    takeFails = null;
    giveBackFails = null;
    rouseRefuses = null;
    onTaken = null;
    final sessions = fakeSessions(
      inputs: inputs,
      asleep: asleep,
      missed: missed,
    );
    waker = SleeperWaker(
      sessions: () => sessions,
      rouse: (owed) {
        roused.add(owed);
        if (rouseRefuses case final why?) return (wake: null, why: why);
        return (wake: wakes[owed.holder] = _FakeWake(), why: null);
      },
      take: (holder) async {
        taken.add(holder);
        if (takeFails case final error?) throw error;
        final notes = box.remove(holder) ?? const [];
        onTaken?.call();
        return notes;
      },
      done: (holder, ids) async => went.add([holder, ids]),
      giveBack: (holder, ids) async {
        givenBack.add([holder, ids]);
        if (giveBackFails case final error?) throw error;
      },
    );
  });

  /// The session [holder] up in its console, its prompt taking words.
  FakeSessionInput up(String holder) {
    asleep.remove(holder);
    return inputs[holder] = FakeSessionInput();
  }

  test('a sleeping holder is woken unseen, waited for, and its notes typed '
      'in one text', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();
      expect(roused, [owed(s1, 1)]);
      expect(taken, isEmpty, reason: 'nothing taken before its prompt');

      async.elapse(const Duration(seconds: 3));
      final input = up(s1);
      async.elapse(pause);

      expect(taken, [s1]);
      expect(input.sent, [
        'Saqlume: a word on task 4\n\nSaqlume: task 4 accepted',
      ]);
      expect(wakes[s1]!.let, 1, reason: 'typed at once: let go');
      expect(went, [
        [
          s1,
          ['n1', 'n2'],
        ],
      ], reason: 'the helper lets the notes typed go');
      expect(missed, isEmpty);
      expect(givenBack, isEmpty);
    });
  });

  test('every holder named is woken at once, none waiting for another', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1), owed(s2, 4)]);
      async.flushMicrotasks();
      expect(roused, [owed(s1, 1), owed(s2, 4)]);

      final codex = up(s2);
      async.elapse(pause);
      expect(codex.sent, ['Saqlume: a word on task 5']);
      expect(taken, [s2], reason: 'the other still waits for its prompt');
    });
  });

  test('a serial wakes once in a window; a greater one wakes again', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();
      expect(roused, hasLength(1), reason: 'being woken');

      up(s1);
      async.elapse(pause);
      asleep.add(s1);
      inputs.remove(s1);
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();
      expect(roused, hasLength(1), reason: 'the same serial, woken before');

      waker.follow([owed(s1, 2)]);
      async.flushMicrotasks();
      expect(roused, [owed(s1, 1), owed(s1, 2)]);
    });
  });

  test('a holder whose row does not stand asleep is left for later', () {
    fakeAsync((async) {
      asleep.remove(s1);
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();
      expect(roused, isEmpty);

      asleep.add(s1);
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();
      expect(roused, [owed(s1, 1)], reason: 'the serial was not spent');
    });
  });

  test('a prompt that never comes sounds the alert, the notes left in the '
      'box', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      async.elapse(const Duration(seconds: 59));
      expect(missed, isEmpty);

      async.elapse(const Duration(seconds: 2));
      expect(missed.single, contains(s1));
      expect(missed.single, contains('did not come in 60 s'));
      expect(taken, isEmpty);
      expect(wakes[s1]!.let, 1);
    });
  });

  // The review of task 572, round 1, finding 5.
  test('one still coming up is waited for past the patience, and told once '
      'it is up', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();
      wakes[s1]!.comingUp = true;
      async.elapse(const Duration(minutes: 5));
      expect(missed, isEmpty);
      expect(wakes[s1]!.let, 0);

      wakes[s1]!.comingUp = false;
      final input = up(s1);
      async.elapse(pause);
      expect(input.sent, hasLength(1));
      expect(missed, isEmpty);
    });
  });

  test('a session that fails to come back sounds the alert at once', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();
      wakes[s1]!.failure = '`claude attach` ended with 1';
      async.elapse(pause);

      expect(missed.single, contains('`claude attach` ended with 1'));
      expect(taken, isEmpty);
      expect(wakes[s1]!.let, 1);
    });
  });

  test('a session nothing brings back sounds the alert', () {
    fakeAsync((async) {
      rouseRefuses = 'the helper named no job';
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();

      expect(missed.single, contains('the helper named no job'));
      expect(taken, isEmpty);
    });
  });

  test('a prompt asking the owner is not typed into until it is free', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      final input = up(s1)..askingOwner = true;
      async.elapse(const Duration(seconds: 2));
      expect(taken, isEmpty);

      input.askingOwner = false;
      async.elapse(pause);
      expect(input.sent, hasLength(1));
    });
  });

  test('notes the console waits to send hold it until they go', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      final input = up(s1);
      input.typing = true;
      async.elapse(pause);
      expect(input.sent, hasLength(1));
      expect(wakes[s1]!.let, 0, reason: 'held until its Enter');

      expect(went, isEmpty, reason: 'not gone before its Enter');

      input.sendAll();
      async.flushMicrotasks();
      expect(wakes[s1]!.let, 1);
      expect(went, [
        [
          s1,
          ['n1', 'n2'],
        ],
      ]);
      expect(givenBack, isEmpty);
      expect(missed, isEmpty);
    });
  });

  test('notes the console drops go back into the box, and the window is '
      'told', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      final input = up(s1);
      input.typing = true;
      async.elapse(pause);

      input.dropAll();
      async.flushMicrotasks();
      expect(givenBack, [
        [
          s1,
          ['n1', 'n2'],
        ],
      ], reason: 'by their ids');
      expect(went, isEmpty);
      expect(missed.single, contains('gave the notes up'));
      expect(missed.single, contains('they are back in its box'));
      expect(wakes[s1]!.let, 1);
    });
  });

  test('notes the console takes none of go back into the box', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      up(s1).takes = false;
      async.elapse(pause);

      expect(givenBack, [
        [
          s1,
          ['n1', 'n2'],
        ],
      ]);
      expect(went, isEmpty);
      expect(missed.single, contains(s1));
      expect(wakes[s1]!.let, 1);
    });
  });

  test('an empty box types nothing: the woken session took its notes '
      'itself', () {
    fakeAsync((async) {
      box.remove(s1);
      waker.follow([owed(s1, 1)]);
      final input = up(s1);
      async.elapse(pause);

      expect(taken, [s1]);
      expect(input.sent, isEmpty);
      expect(missed, isEmpty);
      expect(wakes[s1]!.let, 1);
    });
  });

  test('a helper that gives no notes types nothing and says so', () {
    fakeAsync((async) {
      takeFails = const HelperProtocolException(
        'unknown_route',
        'No such route.',
      );
      waker.follow([owed(s1, 1)]);
      final input = up(s1);
      async.elapse(pause);

      expect(input.sent, isEmpty);
      expect(missed.single, contains('gave none of its notes'));
      expect(wakes[s1]!.let, 1);
    });
  });

  test('a waker closed wakes nobody and tells nothing', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      async.flushMicrotasks();
      waker.close();
      async.elapse(const Duration(seconds: 61));
      waker.follow([owed(s2, 1)]);
      async.flushMicrotasks();

      expect(roused, [owed(s1, 1)]);
      expect(missed, isEmpty);
      expect(taken, isEmpty);
    });
  });

  test('a window that goes while the helper lends the notes gives them '
      'back', () {
    fakeAsync((async) {
      waker.follow([owed(s1, 1)]);
      up(s1);
      onTaken = waker.close;
      async.elapse(pause);

      expect(taken, [s1]);
      expect(inputs[s1]!.sent, isEmpty, reason: 'nothing typed');
      expect(givenBack, [
        [
          s1,
          ['n1', 'n2'],
        ],
      ]);
      expect(went, isEmpty);
      expect(missed, isEmpty, reason: 'a window that goes tells nothing');
      expect(wakes[s1]!.let, 1);
    });
  });

  test('notes the helper does not take back come back by themselves, and '
      'the line says so', () {
    fakeAsync((async) {
      giveBackFails = const HelperDisconnectedException();
      waker.follow([owed(s1, 1)]);
      final input = up(s1);
      input.typing = true;
      async.elapse(pause);

      input.dropAll();
      async.flushMicrotasks();
      expect(givenBack, [
        [
          s1,
          ['n1', 'n2'],
        ],
      ]);
      expect(missed.single, contains('did not take them back'));
      expect(missed.single, contains('by themselves in 2 minutes'));
      expect(missed.single, isNot(contains('stay in its box')));
    });
  });

  // The window whole: the first snapshot names a holder owed a wake, and
  // its console comes up unseen, the centre where it was; once the helper
  // sees its process and its prompt stands, the notes go in.
  testWidgets('the window wakes a sleeping holder unseen and types its notes '
      'into its console', (tester) async {
    final helper = FakeHelper()
      ..reply('tracker_notes_take', {
        'notes': [
          {'id': 'n1', 'text': 'Saqlume: a word on task 4'},
        ],
      });
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    const job = '7a1b2c3d';
    const owedJson = {'holder': 'claude conv-s', 'serial': 1, 'job_id': job};
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        unloadedSessions: [
          unloadedSessionJson(jobId: job, conversationId: 'conv-s', own: true),
        ],
        liveSessions: const [],
        sleepingSessions: ['claude conv-s'],
        trackerOwed: [owedJson],
      ),
    );
    final conductor = opened.consoles.conductor;
    final section = opened.controller.section;

    final woken = conductor.consoleShowing(job);
    expect(woken, isNotNull, reason: 'brought back');
    expect(world.spawns.single.arguments, ['attach', job]);
    expect(conductor.shown, isNull, reason: 'unseen');
    expect(opened.controller.centreJob, isNull);
    expect(opened.controller.section, section);

    // The helper sees its process, still owing it the wake for the same
    // serial: the row comes up, and its prompt.
    final tty = await ttyIn(tester, woken!);
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'woken',
            vendor: 'claude',
            state: 'waiting_input',
            conversationId: 'conv-s',
            jobId: job,
            tty: tty,
            own: true,
          ),
        ],
        liveSessions: ['claude conv-s'],
        trackerOwed: [owedJson],
      ),
    );
    await tester.pump();
    world.ptys.single.say(claudePrompt);
    for (var turn = 0; turn < 30; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      [
        for (final request in helper.requests)
          if (request.type == 'tracker_notes_take') request.payload,
      ],
      [
        {'holder': 'claude conv-s'},
      ],
    );
    expect(world.ptys.single.written.join(), contains('a word on task 4'));
    expect(
      [
        for (final request in helper.requests)
          if (request.type case 'tracker_notes_done' || 'tracker_notes_return')
            [request.type, request.payload],
      ],
      [
        [
          'tracker_notes_done',
          {
            'holder': 'claude conv-s',
            'ids': ['n1'],
          },
        ],
      ],
      reason: 'gone with Enter: the helper lets the note go, by its id',
    );
    expect(world.spawns, hasLength(1), reason: 'woken once');
    expect(conductor.shown, isNull, reason: 'still unseen');
    await hostAsks(tester, 'beforeQuit');
  });

  // The reviews of task 277, finding 1 of the first and 4 of the second:
  // codex's Return comes half a second after the paste, and a list of
  // codex's over the composer by then, an approval say, would take it. The
  // Return waits for the list to go: the words still in the composer go
  // then, and the helper is told so; a list that stays ninety seconds
  // gives the note back, and the helper is not told it went.
  const thread = '01a164ad-82ff-7c60-b8ab-944bee4e580a';
  const holder = 'codex $thread';

  /// The window woken a sleeping codex in a terminal of its own and pasted
  /// its note into codex's composer, an approval come over the composer
  /// before the Return: the helper, codex's pty and what was pasted. Once
  /// the approval goes, codex hands the draft [composer] gives on Ctrl-G
  /// ([codexHandsItsDraft]).
  Future<(FakeHelper, FakeConsolePty, String)> keptFromItsReturn(
    WidgetTester tester, {
    String? Function()? composer,
  }) async {
    final helper = FakeHelper()
      ..reply('tracker_notes_take', {
        'notes': [
          {'id': 'n1', 'text': 'Saqlume: a word on task 5'},
        ],
      });
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    final world = FakeConsoleWorld();
    addTearDown(world.cleanUp);
    const owedJson = {'holder': holder, 'serial': 1, 'thread_id': thread};
    final opened = await openWindow(
      tester,
      helper,
      world: world,
      snapshot: snapshotJson(
        unloadedSessions: [unloadedThreadJson(threadId: thread, own: true)],
        liveSessions: const [],
        sleepingSessions: [holder],
        trackerOwed: [owedJson],
      ),
    );
    final conductor = opened.consoles.conductor;
    await tester.pump(const Duration(milliseconds: 100));
    final terminal = conductor.shellTerminals.single;
    for (var turn = 0; turn < 10 && terminal.shell.tty == null; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final tty = terminal.shell.tty;
    expect(tty, isNotNull, reason: 'woken in a terminal of its own');

    // Codex runs in it, its composer up, and the helper sees its row.
    final pty = world.ptys.last;
    codexHandsItsDraft(world, terminal, pty, composer ?? () => null);
    pty.say('\x1b]133;A\x07% \x1b]133;B\x07codex\r\n\x1b]133;C\x07');
    pty.say('\x1b[?2004h\r\n› ');
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'woken',
            state: 'waiting_input',
            threadId: thread,
            tty: tty,
            own: true,
          ),
        ],
        liveSessions: [holder],
        trackerOwed: [owedJson],
      ),
    );
    pty.written.clear();
    for (var turn = 0; turn < 20; turn++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (pty.written.join().contains('a word on task 5')) break;
    }
    expect(pty.written.join(), contains('a word on task 5'), reason: 'pasted');
    final paste = RegExp(
      r'\x1b\[200~(.*)\x1b\[201~',
      dotAll: true,
    ).firstMatch(pty.written.join())!.group(1)!;

    // An approval comes over the composer before the Return.
    pty.say('\r\n› 1. Yes, proceed\r\n  2. No');
    for (var turn = 0; turn < 10; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(pty.written.where((each) => each == '\r'), isEmpty);
    expect(settled(helper), isEmpty, reason: 'neither yet');
    return (helper, pty, paste);
  }

  testWidgets("a note pasted into codex's composer and kept from its Return "
      'by a list goes once the list does, its draft the note', (tester) async {
    String? draft;
    final (helper, pty, paste) = await keptFromItsReturn(
      tester,
      composer: () => draft,
    );

    // The approval answered: the composer is back, the note in it, all of
    // it, as codex hands its draft over.
    draft = paste;
    pty.say('\x1b[2J\x1b[H› Saqlume: a word on task 5');
    for (var turn = 0; turn < 10; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(pty.written.where((each) => each == '\r'), hasLength(1));
    expect(
      pty.written.indexOf(codexEditorKey),
      inInclusiveRange(0, pty.written.indexOf('\r')),
      reason: 'its draft asked before the Return',
    );
    expect(settled(helper), [
      [
        'tracker_notes_done',
        {
          'holder': holder,
          'ids': ['n1'],
        },
      ],
    ]);
    await hostAsks(tester, 'beforeQuit');
  });

  // The third review of task 277, finding 1: the composer back after the
  // list holds other words — another note, beginning as this one does —
  // and a Return would send them as this note's.
  testWidgets("a note pasted into codex's composer, the composer back after "
      'a list with another draft, goes back into the box', (tester) async {
    String? draft;
    final (helper, pty, _) = await keptFromItsReturn(
      tester,
      composer: () => draft,
    );

    draft = 'Saqlume: a word on task 6';
    pty.say('\x1b[2J\x1b[H› Saqlume: a word on task 6');
    for (var turn = 0; turn < 10; turn++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(pty.written, contains(codexEditorKey), reason: 'its draft asked');
    expect(pty.written.where((each) => each == '\r'), isEmpty);
    expect(settled(helper), [
      [
        'tracker_notes_return',
        {
          'holder': holder,
          'ids': ['n1'],
        },
      ],
    ]);
    await hostAsks(tester, 'beforeQuit');
  });

  testWidgets("a note pasted into codex's composer and kept from its Return "
      'by a list that stays goes back into the box', (tester) async {
    final (helper, pty, _) = await keptFromItsReturn(tester);

    await tester.pump(const Duration(seconds: 85));
    expect(settled(helper), isEmpty, reason: 'still waited for');
    await tester.pump(const Duration(seconds: 6));

    expect(pty.written.where((each) => each == '\r'), isEmpty);
    expect(settled(helper), [
      [
        'tracker_notes_return',
        {
          'holder': holder,
          'ids': ['n1'],
        },
      ],
    ]);
    await hostAsks(tester, 'beforeQuit');
  });
}

/// What the window told [helper] of the notes it borrowed: went or given
/// back, in order.
List<List<Object?>> settled(FakeHelper helper) => [
  for (final request in helper.requests)
    if (request.type case 'tracker_notes_done' || 'tracker_notes_return')
      [request.type, request.payload],
];
