import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/tracker/tracker_sessions.dart';
import 'package:saqlume/window/lease_grant_teller.dart';

import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';

void main() {
  final until = DateTime(2026, 12, 1, 12, 27);

  SessionHolder session(String row) =>
      SessionHolder(vendor: 'claude', rowId: row, live: true);

  DeviceLease lease(
    LeaseHolderView holder, {
    List<LeaseHolderView> line = const [],
    String device = 'sim-1',
  }) => DeviceLease(
    device: device,
    platform: 'ios',
    holder: holder,
    until: until,
    waiting: [
      for (final waiter in line) LeaseWaiterView(holder: waiter, until: until),
    ],
  );

  AgentSession row(String id, String conversation) => AgentSession(
    id: id,
    vendor: AgentVendor.claude,
    state: AgentSessionState.waitingInput,
    stateName: 'waiting_input',
    cwdBasename: 'hisbible',
    conversationId: conversation,
  );

  group('grantsFromTheLine', () {
    test('a phone handed to one who stood in its line', () {
      final before = {
        'sim-1': lease(session('a'), line: [session('b')]),
      };
      final after = {'sim-1': lease(session('b'))};
      expect(grantsFromTheLine(before, after), [after['sim-1']]);
    });

    test('one further down the line, as after a sleep, counts too', () {
      final before = {
        'sim-1': lease(session('a'), line: [session('c'), session('b')]),
      };
      final after = {
        'sim-1': lease(session('b'), line: [session('c')]),
      };
      expect(grantsFromTheLine(before, after), [after['sim-1']]);
    });

    test('a free phone taken is no grant', () {
      expect(
        grantsFromTheLine(const {}, {'sim-1': lease(session('b'))}),
        isEmpty,
      );
    });

    test('the same holder renewing is no grant', () {
      final before = {
        'sim-1': lease(session('a'), line: [session('b')]),
      };
      final after = {
        'sim-1': lease(session('a'), line: [session('b')]),
      };
      expect(grantsFromTheLine(before, after), isEmpty);
    });

    test('the owner seizing a phone with a line is no grant', () {
      final before = {
        'sim-1': lease(session('a'), line: [session('b')]),
      };
      final after = {
        'sim-1': lease(const OwnerHolder(), line: [session('b')]),
      };
      expect(grantsFromTheLine(before, after), isEmpty);
    });

    test('a session is told by its row, whatever else changed of it', () {
      final before = {
        'sim-1': lease(
          session('a'),
          line: [
            const SessionHolder(vendor: 'claude', rowId: 'b', live: false),
          ],
        ),
      };
      final after = {
        'sim-1': lease(
          const SessionHolder(
            vendor: 'claude',
            rowId: 'b',
            name: 'hisbible',
            live: true,
          ),
        ),
      };
      expect(grantsFromTheLine(before, after), [after['sim-1']]);
    });
  });

  group('LeaseGrantTeller', () {
    const note =
        'Saqlume: the phone sim-1 you waited for is yours until 12:27.';
    final rows = [row('row-b', 'conv-b')];
    late FakeSessionInput input;
    // The helper's box: the note of each session id, taken out and put back.
    late Map<String, String> box;
    late List<String> asked;
    // Run as the helper answers a take, before the answer comes.
    void Function() meanwhile = () {};

    LeaseGrantTeller teller() => LeaseGrantTeller(
      sessions: () => TrackerSessions(
        console: (holder) => holder == 'claude conv-b' ? input : null,
        live: (_) => true,
        name: (_) => null,
        start: (_) {},
        missed: (_) {},
      ),
      take:
          (device, {required vendor, required sessionId, process, back}) async {
            asked.add(
              '$device $vendor $sessionId${back != null ? ' back' : ''}',
            );
            if (back != null) {
              box[sessionId] = back;
              return null;
            }
            meanwhile();
            return box.remove(sessionId);
          },
    );

    setUp(() {
      input = FakeSessionInput();
      box = {'conv-b': note};
      asked = [];
      meanwhile = () {};
    });

    Future<void> handOver(LeaseGrantTeller teller) async {
      await teller.follow({
        'sim-1': lease(session('a'), line: [session('row-b')]),
      }, rows);
      await teller.follow({'sim-1': lease(session('row-b'))}, rows);
    }

    test(
      "types the helper's note into a session at rest, out of its box",
      () async {
        await handOver(teller());
        expect(input.sent, [note]);
        expect(asked, ['sim-1 claude conv-b']);
        expect(box, isEmpty, reason: 'the note comes once');
      },
    );

    test('types into the console of the row the lease names, not another '
        'row of its conversation, and asks for that process\'s note (task '
        '179)', () async {
      final other = FakeSessionInput();
      final processes = <int?>[];
      AgentSession process(String id, int pid) => AgentSession(
        id: id,
        vendor: AgentVendor.claude,
        state: AgentSessionState.waitingInput,
        stateName: 'waiting_input',
        cwdBasename: 'hisbible',
        conversationId: 'conv-b',
        pid: pid,
        startedAt: DateTime.utc(2026, 12, 8, 10, 0, 0, pid),
      );
      final both = [process('row-b', 10), process('row-c', 20)];
      final teller = LeaseGrantTeller(
        sessions: () => TrackerSessions(
          // By the id alone, the other process's row.
          console: (holder) => other,
          processConsole: (holder, process) =>
              process.pid == 10 ? input : other,
          live: (_) => true,
          name: (_) => null,
          start: (_) {},
          missed: (_) {},
        ),
        take:
            (
              device, {
              required vendor,
              required sessionId,
              process,
              back,
            }) async {
              processes.add(process?.pid);
              return back == null ? box.remove(sessionId) : null;
            },
      );

      await teller.follow({
        'sim-1': lease(session('a'), line: [session('row-b')]),
      }, both);
      await teller.follow({'sim-1': lease(session('row-b'))}, both);

      expect(input.sent, [note]);
      expect(other.sent, isEmpty);
      expect(processes, [10]);
    });

    test(
      'says it once: the next snapshot of the same lease types nothing',
      () async {
        final once = teller();
        await handOver(once);
        await once.follow({'sim-1': lease(session('row-b'))}, rows);
        expect(input.sent, hasLength(1));
      },
    );

    test('a note the session took itself is not typed', () async {
      box.clear();
      await handOver(teller());
      expect(input.sent, isEmpty);
    });

    test('words the console gave up on go back to the box', () async {
      await handOver(teller());
      input.dropAll();
      await pumpEventQueue();
      expect(box, {'conv-b': note});
    });

    test('a session that started a turn while the note was taken gets it '
        'back in its box', () async {
      meanwhile = () => input.atWork = true;
      await handOver(teller());
      expect(input.sent, isEmpty);
      expect(box, {'conv-b': note});
    });

    for (final (what, busy) in <(String, void Function(FakeSessionInput))>[
      ('at work: its next call takes the note', (input) => input.atWork = true),
      ('asking the owner', (input) => input.askingOwner = true),
      ('whose console takes no words', (input) => input.ready = false),
    ]) {
      test('leaves the note in the box of a session $what', () async {
        busy(input);
        await handOver(teller());
        expect(input.sent, isEmpty);
        expect(asked, isEmpty);
        expect(box, {'conv-b': note});
      });
    }

    test('the first snapshot only sets what to compare with', () async {
      await teller().follow({'sim-1': lease(session('row-b'))}, rows);
      expect(asked, isEmpty);
    });

    test('a holder with no row in the window is not asked for', () async {
      final gone = teller();
      await gone.follow({
        'sim-1': lease(session('a'), line: [session('row-gone')]),
      }, rows);
      await gone.follow({'sim-1': lease(session('row-gone'))}, rows);
      expect(asked, isEmpty);
    });
  });

  /// A codex window after `/new` shows its new thread and still holds
  /// under the one it left until its holdings follow it: a phone handed to
  /// either is its own, and the helper gives a note only to the holder of
  /// its phone (task 308).
  group('LeaseGrantTeller of a codex window between two threads', () {
    const note =
        'Saqlume: the phone sim-1 you waited for is yours until 12:27.';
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
    late FakeSessionInput input;
    late Map<String, String> box;
    late List<String> asked;

    LeaseGrantTeller teller() => LeaseGrantTeller(
      sessions: () => TrackerSessions(
        console: (_) => null,
        // The window's console, found by its process whatever id names it.
        processConsole: (holder, process) =>
            process.pid == window.pid ? input : null,
        live: (_) => true,
        name: (_) => null,
        start: (_) {},
        missed: (_) {},
      ),
      take:
          (device, {required vendor, required sessionId, process, back}) async {
            asked.add('$vendor $sessionId${back != null ? ' back' : ''}');
            if (back != null) {
              box[sessionId] = back;
              return null;
            }
            return box.remove(sessionId);
          },
    );

    setUp(() {
      input = FakeSessionInput();
      asked = [];
    });

    Future<void> handOver() async {
      const holder = SessionHolder(vendor: 'codex', rowId: 'row-x', live: true);
      final told = teller();
      await told.follow(
        {
          'sim-1': lease(session('a'), line: [holder]),
        },
        [window],
      );
      await told.follow({'sim-1': lease(holder)}, [window]);
    }

    test('a phone the thread it left holds: its note comes', () async {
      box = {'thread-a': note};
      await handOver();
      expect(input.sent, [note]);
      expect(box, isEmpty, reason: 'the note comes once');
    });

    test(
      'a phone the thread it shows holds: its note comes, asked first',
      () async {
        box = {'thread-b': note};
        await handOver();
        expect(input.sent, [note]);
        expect(asked, ['codex thread-b']);
      },
    );
  });

  group('holdersOfRow', () {
    test('names Claude Code by its conversation and codex by its thread, '
        'then by the thread its window left', () {
      final codex = AgentSession(
        id: 'row-c',
        vendor: AgentVendor.codex,
        state: AgentSessionState.waitingInput,
        stateName: 'waiting_input',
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
}
