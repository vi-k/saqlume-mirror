import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/own_rules.dart';

import '../../support/snapshot_fixtures.dart';

AgentSession session({
  String vendor = 'claude',
  String? jobId,
  String? tty,
  String? startedBy,
  bool? own,
  int? pid = 4242,
  String? threadId,
  String? ancestorTty,
}) => AgentSession.fromJson(
  agentSessionJson(
    vendor: vendor,
    jobId: jobId,
    tty: tty,
    ancestorTty: ancestorTty,
    startedBy: startedBy,
    own: own,
    pid: pid,
    threadId: threadId,
  ),
);

/// Which sessions may become Saqlume's, and what a press on their row asks:
/// `docs/records/2026-10-20-own-means-our-terminal-design.md`.
void main() {
  group('whyNotOwn', () {
    test('a session of another agent is notClaude, whatever else it has', () {
      expect(
        whyNotOwn(session(vendor: 'agy', jobId: '975e0f1b'), {}),
        OwnRefusal.notClaude,
      );
    });

    // `docs/records/2026-10-22-own-codex-session-design.md`.
    test('codex may be made own in a terminal of the window only', () {
      expect(
        whyNotOwn(
          session(vendor: 'codex', tty: 'ttys004'),
          {},
          windowTerminals: {'ttys004'},
        ),
        isNull,
      );
      for (final (tty, window) in [
        ('ttys012', {'ttys004'}),
        ('ttys004', null),
        (null, {'ttys004'}),
      ]) {
        expect(
          whyNotOwn(session(vendor: 'codex', tty: tty), {
            'ttys004',
          }, windowTerminals: window),
          OwnRefusal.codexElsewhere,
          reason: '$tty in $window',
        );
      }
    });

    // The owner's word of 2026-10-22, 18:55: codex as Claude Code. A thread
    // with no window is a job with no terminal; a window that names its
    // thread is still a window.
    test('a codex thread no window shows may be made own', () {
      const thread = '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10';
      expect(
        whyNotOwn(session(vendor: 'codex', pid: null, threadId: thread), {}),
        isNull,
      );
      expect(
        whyNotOwn(
          session(vendor: 'codex', tty: 'ttys012', threadId: thread),
          {},
          windowTerminals: {'ttys004'},
        ),
        OwnRefusal.codexElsewhere,
      );
    });

    test('Claude without a job is notInBackground, in any terminal', () {
      expect(
        whyNotOwn(session(tty: 'ttys011'), {'ttys011'}),
        OwnRefusal.notInBackground,
      );
      expect(
        whyNotOwn(session(tty: 'ttys011'), {}),
        OwnRefusal.notInBackground,
      );
    });

    test('a job in a terminal no console runs on is inAnotherTerminal', () {
      expect(
        whyNotOwn(session(jobId: '975e0f1b', tty: 'ttys011'), {'ttys020'}),
        OwnRefusal.inAnotherTerminal,
      );
    });

    test('a terminal is another one while the window has not said', () {
      expect(
        whyNotOwn(session(jobId: '975e0f1b', tty: 'ttys011'), null),
        OwnRefusal.inAnotherTerminal,
      );
    });

    test('a job with no terminal, or in a console, may be made own', () {
      expect(whyNotOwn(session(jobId: '975e0f1b'), null), isNull);
      expect(
        whyNotOwn(session(jobId: '975e0f1b', tty: 'ttys020'), {'ttys020'}),
        isNull,
      );
    });
  });

  test('asksBeforeShowing: only a foreign job of the owner with no '
      'terminal', () {
    AgentSession job(bool? own, {String? tty}) =>
        session(jobId: '975e0f1b', startedBy: 'owner', own: own, tty: tty);
    expect(asksBeforeShowing(job(false)), isTrue);
    expect(asksBeforeShowing(job(true)), isFalse);
    expect(asksBeforeShowing(job(null)), isFalse);
    expect(asksBeforeShowing(job(false, tty: 'ttys011')), isFalse);
  });

  /// A helper too old to say whose an unloaded conversation is would have
  /// the press open it in the console unasked, and the conversation, woken
  /// there as a foreign job, closes it under the owner's hands.
  test('asksBeforeShowing: an unloaded job asks unless it is own', () {
    AgentSession unloaded(bool? own) =>
        UnloadedSession.fromJson(unloadedSessionJson(own: own)).asRow;
    expect(asksBeforeShowing(unloaded(false)), isTrue);
    expect(asksBeforeShowing(unloaded(null)), isTrue);
    expect(asksBeforeShowing(unloaded(true)), isFalse);
  });

  test('opensInOwnConsole: an own job watched in another terminal', () {
    final watched = session(jobId: '975e0f1b', tty: 'ttys011', own: true);
    expect(opensInOwnConsole(watched, {'ttys020'}), isTrue);
    expect(opensInOwnConsole(watched, {'ttys011'}), isFalse);
    expect(
      opensInOwnConsole(session(tty: 'ttys011', own: true), {'ttys020'}),
      isFalse,
    );
    expect(
      opensInOwnConsole(
        session(jobId: '975e0f1b', tty: 'ttys011', own: false),
        {'ttys020'},
      ),
      isFalse,
    );
  });

  /// Codex as Claude Code, the owner's word of 2026-10-22: an own
  /// conversation continued in another program's terminal opens in a
  /// terminal of the window, as an own job opens in its console.
  test('resumesInOwnTerminal: an own codex conversation in another '
      'terminal', () {
    const thread = '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10';
    AgentSession codex({
      String? tty = 'ttys011',
      bool? own = true,
      String? threadId = thread,
      int? pid = 4242,
    }) => session(
      vendor: 'codex',
      tty: tty,
      own: own,
      threadId: threadId,
      pid: pid,
    );
    expect(resumesInOwnTerminal(codex(), {'ttys020'}), isTrue);
    expect(resumesInOwnTerminal(codex(), {'ttys011'}), isFalse);
    expect(resumesInOwnTerminal(codex(), null), isFalse);
    expect(resumesInOwnTerminal(codex(own: false), {'ttys020'}), isFalse);
    expect(resumesInOwnTerminal(codex(threadId: null), {'ttys020'}), isFalse);
    expect(
      resumesInOwnTerminal(codex(pid: null, tty: null), {'ttys020'}),
      isFalse,
      reason: 'a thread no window shows opens by its own rule',
    );
    expect(
      resumesInOwnTerminal(
        session(tty: 'ttys011', own: true, threadId: thread),
        {'ttys020'},
      ),
      isFalse,
      reason: 'Claude Code goes to its console',
    );
  });

  /// Task 395: the unload and the bin of a live session the window shows in
  /// its own centre take a press only from the centre; the rows the owner
  /// answered «как сейчас» of 2026-12-16 keep them.
  group('endsFromCentreOnly', () {
    const job = '975e0f1b';
    const thread = '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10';

    test('a job the console shows waits for the centre', () {
      for (final (row, consoles, why) in [
        (session(jobId: job), {'ttys020'}, 'no terminal'),
        (session(jobId: job, tty: 'ttys020'), {'ttys020'}, 'in a console'),
        (
          session(jobId: job, tty: 'ttys011', own: true),
          {'ttys020'},
          'own, watched in another program',
        ),
        (session(jobId: job, own: false), {'ttys020'}, 'foreign, no terminal'),
        (session(jobId: job, tty: 'ttys011'), null, 'terminals not said yet'),
      ]) {
        expect(
          endsFromCentreOnly(row, consoleTerminals: consoles),
          isTrue,
          reason: why,
        );
      }
    });

    test("a foreign job in another program's terminal keeps its bin", () {
      expect(
        endsFromCentreOnly(
          session(jobId: job, tty: 'ttys011', own: false),
          consoleTerminals: {'ttys020'},
        ),
        isFalse,
      );
      expect(
        endsFromCentreOnly(
          session(jobId: job, tty: 'ttys011'),
          consoleTerminals: {'ttys020'},
        ),
        isFalse,
      );
    });

    test('an unloaded conversation and a thread no window shows keep '
        'their bin', () {
      expect(
        endsFromCentreOnly(
          UnloadedSession.fromJson(unloadedSessionJson(own: true)).asRow,
          consoleTerminals: {'ttys020'},
        ),
        isFalse,
      );
      expect(
        endsFromCentreOnly(
          session(vendor: 'codex', pid: null, threadId: thread, own: true),
          windowTerminals: {'ttys004'},
        ),
        isFalse,
      );
    });

    test('a codex window waits for the centre in a terminal of the '
        'window only', () {
      AgentSession window({String? tty, String? ancestorTty}) => session(
        vendor: 'codex',
        tty: tty,
        ancestorTty: ancestorTty,
        threadId: thread,
      );
      expect(
        endsFromCentreOnly(
          window(tty: 'ttys004'),
          windowTerminals: {'ttys004'},
        ),
        isTrue,
      );
      expect(
        endsFromCentreOnly(window(tty: 'ttys004')),
        isTrue,
        reason: 'terminals not said yet',
      );
      expect(
        endsFromCentreOnly(
          window(tty: 'ttys011'),
          windowTerminals: {'ttys004'},
        ),
        isFalse,
        reason: "another program's terminal",
      );
      expect(
        endsFromCentreOnly(
          window(ancestorTty: 'ttys004'),
          windowTerminals: {'ttys004'},
        ),
        isFalse,
        reason:
            'codex a program started has no centre, whatever its '
            "parent's terminal",
      );
      expect(endsFromCentreOnly(window()), isFalse);
    });

    test('Claude Code with no job has nothing to wait for', () {
      expect(
        endsFromCentreOnly(
          session(tty: 'ttys020'),
          consoleTerminals: {'ttys020'},
        ),
        isFalse,
      );
    });
  });
}
