import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/owner_sends.dart';
import 'package:saqlume/console/sent_prompts.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/window/session_ender.dart';

import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';

/// The window's half of the end of a session whose work is over (task 530):
/// the helper's half is `SessionEndingTests.swift`.
void main() {
  final closedAt = DateTime.utc(2026, 12, 26, 9);
  final readyAt = closedAt.add(const Duration(minutes: 2));
  final heardAt = readyAt.add(const Duration(seconds: 3));

  SessionEnding ended({
    bool seen = true,
    String outcome = 'done',
    DateTime? at,
  }) => SessionEnding(
    project: '/p/saqlume',
    kind: 'task',
    number: 530,
    title: 'Icons',
    outcome: outcome,
    at: at ?? closedAt,
    seen: seen,
  );

  AgentSession row({
    String id = 's1',
    String state = 'waitingInput',
    SessionEnding? ending,
    DateTime? ready,
    DateTime? heard,
    String? askedMidTurnSince,
    String? waitsFor,
  }) {
    final json = agentSessionJson(
      id: id,
      vendor: 'claude',
      state: state,
      jobId: 'job-$id',
      tty: 'ttys00$id',
      conversationId: 'conv-$id',
      askedMidTurnSince: askedMidTurnSince,
    );
    return AgentSession.fromJson({
      ...json,
      'last_hook_event_at': (heard ?? heardAt).toIso8601String(),
      if (waitsFor != null)
        'waiting': {
          'for': waitsFor,
          'what': 'an answer',
          'since': heardAt.toIso8601String(),
        },
      'summary': {
        'at': closedAt.toIso8601String(),
        'ready_to_end_at': (ready ?? readyAt).toIso8601String(),
        if (ending ?? ended() case final ending)
          'ending': {
            'project': ending.project,
            'kind': ending.kind,
            'number': ending.number,
            'title': ending.title,
            'outcome': ending.outcome,
            'at': ending.at.toIso8601String(),
            'seen': ending.seen,
          },
      },
    });
  }

  AgentSession unloaded({SessionEnding? ending}) => UnloadedSession(
    id: 'u1',
    vendor: AgentVendor.claude,
    jobId: 'job-u1',
    threadId: null,
    conversationId: 'conv-u1',
    cwd: '~/p',
    cwdBasename: 'p',
    project: null,
    name: null,
    jobState: null,
    unloadedAt: heardAt,
    ending: ending ?? ended(),
    readyToEndAt: readyAt,
  ).asRow;

  group('sessionLeaving', () {
    SessionLeaving leaving(
      AgentSession row, {
      FakeSessionInput? input,
      bool noInput = false,
      bool holds = false,
      bool shown = false,
    }) => sessionLeaving(
      row,
      input: noInput ? null : input ?? FakeSessionInput(),
      holds: holds,
      shown: shown,
    );

    test('goes now once the answer is read and the centre shows another', () {
      expect(leaving(row()), SessionLeaving.now);
      expect(leaving(unloaded()), SessionLeaving.now);
    });

    test('has finished, and waits to be read or left', () {
      expect(leaving(row(ending: ended(seen: false))), SessionLeaving.finished);
      expect(leaving(row(), shown: true), SessionLeaving.finished);
      expect(
        leaving(unloaded(ending: ended(seen: false))),
        SessionLeaving.finished,
      );
    });

    test('stays without its own word since its work was over', () {
      expect(
        leaving(row(ready: closedAt.subtract(const Duration(seconds: 1)))),
        SessionLeaving.no,
      );
      expect(
        leaving(AgentSession.fromJson(agentSessionJson())),
        SessionLeaving.no,
      );
    });

    test('stays while its turn goes, anything runs under it, or it asks', () {
      for (final state in [
        'working',
        'backgroundJob',
        'runningSubagents',
        'waitingPermission',
        'launching',
      ]) {
        expect(leaving(row(state: state)), SessionLeaving.no, reason: state);
      }
      expect(
        leaving(row(askedMidTurnSince: heardAt.toIso8601String())),
        SessionLeaving.no,
      );
    });

    // Task 529: it says what it waits for as its turn ends.
    test('stays while it says it waits, for the owner or its own', () {
      expect(leaving(row(waitsFor: 'owner')), SessionLeaving.no);
      expect(leaving(row(waitsFor: 'own')), SessionLeaving.no);
    });

    // The tracker's probe of 2026-11-27: the snapshot `ready_to_end` went
    // out in still had the row of the turn before, and the lead was removed
    // 0.6 s after its word.
    test('stays while its row is of the turn before its word', () {
      expect(
        leaving(row(heard: readyAt.subtract(const Duration(seconds: 4)))),
        SessionLeaving.no,
      );
    });

    test('stays with an open item, but for one the owner ends', () {
      expect(leaving(row(), holds: true), SessionLeaving.no);
      expect(
        leaving(row(ending: ended(outcome: 'asked')), holds: true),
        SessionLeaving.now,
      );
    });

    test(
      'stays with words of the owner, or where the window cannot end it',
      () {
        expect(
          leaving(row(), input: FakeSessionInput()..drafting = true),
          SessionLeaving.no,
        );
        expect(
          leaving(row(), input: FakeSessionInput()..historyWords = true),
          SessionLeaving.no,
        );
        expect(
          leaving(row(), input: FakeSessionInput(canEnd: false)),
          SessionLeaving.no,
        );
        expect(leaving(row(), noInput: true), SessionLeaving.no);
      },
    );

    test('stays while words of the window are on their way into it', () {
      expect(
        leaving(row(), input: FakeSessionInput(atWork: true)),
        SessionLeaving.no,
      );
    });
  });

  group('SessionEnder', () {
    late List<AgentSession> rows;
    late Map<String, FakeSessionInput> inputs;
    late String? centre;
    late List<int> cancelled;
    late List<String> finished;
    late SessionEnder ender;
    Object? cancelFails;

    setUp(() {
      rows = [row()];
      inputs = {'s1': FakeSessionInput(), 'u1': FakeSessionInput()};
      centre = null;
      cancelled = [];
      finished = [];
      cancelFails = null;
      ender = SessionEnder(
        rows: () => rows,
        inputOf: (row) => inputs[row.id],
        holds: (row) => false,
        centre: () => (job: centre, tty: null, row: null),
        cancel: (project, number) async {
          cancelled.add(number);
          if (cancelFails case final error?) throw error;
        },
        finished: (row) => finished.add(row.id),
      );
      addTearDown(ender.close);
    });

    test('removes a session once, and its end is over with it', () async {
      ender
        ..follow()
        ..follow();
      await pumpEventQueue();
      ender.follow();

      expect(inputs['s1']!.removed, 1);
      expect(finished, ['s1']);
      expect(cancelled, [530]);
    });

    test('removes an unloaded one', () async {
      rows = [unloaded()];
      ender.follow();
      await pumpEventQueue();
      expect(inputs['u1']!.removed, 1);
    });

    test('waits for the centre to leave it', () async {
      centre = 'job-s1';
      ender.follow();
      expect(ender.of(rows.single), SessionLeaving.finished);
      expect(inputs['s1']!.removed, 0);

      centre = 'job-other';
      ender.follow();
      await pumpEventQueue();
      expect(inputs['s1']!.removed, 1);
    });

    test('keeps one the owner left words in, whatever comes of its console '
        'and of the words', () async {
      centre = 'job-s1';
      inputs['s1']!.drafting = true;
      ender.follow();

      centre = null;
      inputs['s1']!.drafting = false;
      ender.follow();
      await pumpEventQueue();
      ender.follow();

      expect(cancelled, [530]);
      expect(ender.of(rows.single), SessionLeaving.no);
      expect(inputs['s1']!.removed, 0);
    });

    test('an answer to its question still on its way as the owner leaves '
        'does not keep it', () async {
      centre = 'job-s1';
      inputs['s1']!.answerHeld = true;
      ender.follow();
      centre = null;
      ender.follow();
      await pumpEventQueue();
      expect(cancelled, isEmpty);
      expect(inputs['s1']!.removed, 0, reason: 'the answer has not gone yet');

      inputs['s1']!.answerHeld = false;
      ender.follow();
      await pumpEventQueue();
      expect(inputs['s1']!.removed, 1);
    });

    test(
      'keeps one the owner wrote to, before the helper hears of it',
      () async {
        centre = 'job-s1';
        ender.follow();
        ownerSends.said(sentKeyOf(rows.single));
        centre = null;
        ender.follow();
        await pumpEventQueue();

        expect(cancelled, [530]);
        expect(inputs['s1']!.removed, 0);

        // The mark gone, a later end of the same session is another.
        rows = [
          row(ending: ended(at: closedAt.add(const Duration(minutes: 1)))),
        ];
        ender.follow();
        expect(inputs['s1']!.removed, 1);
      },
    );

    test(
      "keeps one whose terminal took the owner's Return, and no other",
      () async {
        ownerSends.said(sentKeyOfTerminal('ttys009'));
        expect(cancelled, isEmpty);
        ownerSends.said(sentKeyOfTerminal('ttys00s1'));
        ender.follow();
        await pumpEventQueue();

        expect(cancelled, [530]);
        expect(inputs['s1']!.removed, 0);
      },
    );

    test(
      'tells the helper again when it did not hear of an end called off',
      () async {
        cancelFails = StateError('no helper');
        ownerSends.said(sentKeyOf(rows.single));
        await pumpEventQueue();
        cancelFails = null;
        ender.follow();
        await pumpEventQueue();
        ender.follow();

        expect(cancelled, [530, 530]);
        expect(inputs['s1']!.removed, 0);
      },
    );

    test(
      'one Claude Code does not let go of stays, and is not asked again',
      () async {
        inputs['s1']!.removes = false;
        ender.follow();
        await pumpEventQueue();
        ender.follow();

        expect(inputs['s1']!.removed, 1);
        expect(cancelled, [530]);
        expect(ender.of(rows.single), SessionLeaving.no);
      },
    );

    test('a prompt of the window itself is no word of the owner', () {
      sentPrompts.add(
        sentKeyOf(rows.single),
        '[event 530-4] Saqlume: task 530 is closed.',
      );
      expect(cancelled, isEmpty);
      sentPrompts.add(sentKeyOf(rows.single), 'wait, one more thing');
      expect(cancelled, [530]);
      sentPrompts.forget(sentKeyOf(rows.single));
    });
  });
}
