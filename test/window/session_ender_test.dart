import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/conversation_prompt.dart'
    show conversationPromptDrafts, promptDraftKey;
import 'package:saqlume/console/owner_sends.dart';
import 'package:saqlume/console/prompt_drafts.dart' show PromptDraft;
import 'package:saqlume/console/sent_prompts.dart';
import 'package:saqlume/core/ipc/helper_client.dart'
    show HelperProtocolException;
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/window/session_ender.dart';

import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';

/// The window's half of the end of a session whose work is over (tasks 530
/// and 583): the helper's half is `SessionEndingTests.swift`.
void main() {
  final closedAt = DateTime.utc(2026, 12, 26, 9);
  final readyAt = closedAt.add(const Duration(minutes: 2));
  final heardAt = readyAt.add(const Duration(seconds: 3));

  SessionEnding ended({String outcome = 'done', DateTime? at}) => SessionEnding(
    outcome: outcome,
    at: at ?? closedAt,
    item: outcome == 'offered'
        ? null
        : (project: '/p/saqlume', kind: 'task', number: 530, title: 'Icons'),
  );

  AgentSession row({
    String id = 's1',
    String state = 'waitingInput',
    SessionEnding? ending,
    DateTime? ready,
    DateTime? heard,
    String? askedMidTurnSince,
    String? waitsFor,
    String? job = 'job',
  }) {
    final json = agentSessionJson(
      id: id,
      vendor: 'claude',
      state: state,
      jobId: job == null ? null : '$job-$id',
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
            if (ending.item case final item?) ...{
              'project': item.project,
              'kind': item.kind,
              'number': item.number,
              'title': item.title,
            },
            'outcome': ending.outcome,
            'at': ending.at.toIso8601String(),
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

  AgentSession codex({String? thread, String? tty}) => AgentSession.fromJson({
    ...agentSessionJson(
      id: 'c1',
      state: 'waitingInput',
      threadId: thread,
      conversationId: thread ?? 'conv-c1',
      tty: tty,
      pid: tty == null ? null : 4242,
    ),
    'last_hook_event_at': heardAt.toIso8601String(),
    'summary': {
      'at': closedAt.toIso8601String(),
      'ready_to_end_at': readyAt.toIso8601String(),
      'ending': {'outcome': 'offered', 'at': closedAt.toIso8601String()},
    },
  });

  group('sessionFinished', () {
    bool finished(
      AgentSession row, {
      FakeSessionInput? input,
      bool noInput = false,
      bool holds = false,
    }) => sessionFinished(
      row,
      input: noInput ? null : input ?? FakeSessionInput(),
      holds: holds,
    );

    test('with its item closed, its end offered, or unloaded', () {
      expect(finished(row()), isTrue);
      expect(finished(row(ending: ended(outcome: 'offered'))), isTrue);
      expect(finished(unloaded(), noInput: true), isTrue);
    });

    test('not without its own word since its work was over', () {
      expect(
        finished(row(ready: closedAt.subtract(const Duration(seconds: 1)))),
        isFalse,
      );
      expect(finished(AgentSession.fromJson(agentSessionJson())), isFalse);
    });

    test('not while its turn goes, anything runs under it, or it asks', () {
      for (final state in [
        'working',
        'backgroundJob',
        'runningSubagents',
        'waitingPermission',
        'launching',
      ]) {
        expect(finished(row(state: state)), isFalse, reason: state);
      }
      expect(
        finished(row(askedMidTurnSince: heardAt.toIso8601String())),
        isFalse,
      );
    });

    // Task 529: it says what it waits for as its turn ends.
    test('not while it says it waits, for the owner or its own', () {
      expect(finished(row(waitsFor: 'owner')), isFalse);
      expect(finished(row(waitsFor: 'own')), isFalse);
    });

    // The tracker's probe of 2026-11-27: the snapshot `ready_to_end` went
    // out in still had the row of the turn before.
    test('not while its row is of the turn before its word', () {
      expect(
        finished(row(heard: readyAt.subtract(const Duration(seconds: 4)))),
        isFalse,
      );
    });

    test('not with an open item, but for one the owner ends', () {
      expect(finished(row(), holds: true), isFalse);
      expect(
        finished(row(ending: ended(outcome: 'offered')), holds: true),
        isFalse,
      );
      expect(
        finished(row(ending: ended(outcome: 'asked')), holds: true),
        isTrue,
      );
    });

    test("words of the owner's in its prompt do not hide it, those of the "
        'window on their way into it do', () {
      expect(
        finished(row(), input: FakeSessionInput()..drafting = true),
        isTrue,
      );
      expect(finished(row(), input: FakeSessionInput(atWork: true)), isFalse);
    });

    test('where the bin of its row deletes it, a console or none', () {
      expect(finished(row(), noInput: true), isTrue);
      expect(finished(codex(thread: 't1'), noInput: true), isTrue);
      expect(
        finished(row(job: null), noInput: true),
        isFalse,
        reason: "Claude Code in a terminal is not its daemon's to delete",
      );
    });
  });

  group('SessionEnder', () {
    late List<AgentSession> rows;
    late Map<String, FakeSessionInput> inputs;
    late List<String> kept;
    late int told;
    late SessionEnder ender;
    Object? keepFails;

    setUp(() {
      rows = [row()];
      inputs = {'s1': FakeSessionInput(), 'u1': FakeSessionInput()};
      kept = [];
      told = 0;
      keepFails = null;
      ender = SessionEnder(
        rows: () => rows,
        inputOf: (row) => inputs[row.id],
        holds: (row) => false,
        tellKept: (row) async {
          kept.add(row.id);
          if (keepFails case final error?) throw error;
        },
      )..addListener(() => told++);
      addTearDown(ender.dispose);
    });

    // The owner's task 583: «предлагаю автоматически сессию не закрывать».
    test('ends nothing by itself, asked at every snapshot', () async {
      rows = [row(), unloaded()];
      for (var turn = 0; turn < 3; turn++) {
        ender.follow();
        await pumpEventQueue();
      }
      expect(rows.every(ender.of), isTrue);
      expect(inputs['s1']!.removed + inputs['u1']!.removed, 0);
      expect(inputs['s1']!.ended, 0);
      expect(kept, isEmpty);
    });

    test('«Keep» takes the question away before the helper hears, and a '
        'later end of the same session asks anew', () async {
      ender.keep(rows.single);
      expect(ender.of(rows.single), isFalse);
      expect(told, 1);
      await pumpEventQueue();
      ender
        ..keep(rows.single)
        ..follow();
      await pumpEventQueue();
      expect(kept, ['s1']);

      rows = [row(ending: ended(at: closedAt.add(const Duration(minutes: 1))))];
      ender.follow();
      expect(ender.of(rows.single), isTrue);
    });

    test(
      'a helper that did not hear is told again, the question away',
      () async {
        keepFails = StateError('no helper');
        ender.keep(rows.single);
        await pumpEventQueue();
        expect(ender.of(rows.single), isFalse);
        expect(ender.refusal(rows.single), isNull);

        keepFails = null;
        ender.follow();
        await pumpEventQueue();
        ender.follow();
        await pumpEventQueue();
        expect(kept, ['s1', 's1']);
      },
    );

    test('a helper that refuses brings the question back, with why, till it '
        'is answered again', () async {
      keepFails = const HelperProtocolException('unknown_request', 'What?');
      ender.keep(rows.single);
      await pumpEventQueue();
      expect(ender.of(rows.single), isTrue);
      expect(ender.refusal(rows.single)?.code, 'unknown_request');
      expect(told, 2);

      // Refused, it is not told again by itself.
      ender.follow();
      await pumpEventQueue();
      expect(kept, ['s1']);

      keepFails = null;
      ender.keep(rows.single);
      expect(ender.refusal(rows.single), isNull);
      await pumpEventQueue();
      expect(ender.of(rows.single), isFalse);
    });

    test(
      'a refused «Keep» that missed the helper first is told of too',
      () async {
        keepFails = StateError('no helper');
        ender.keep(rows.single);
        await pumpEventQueue();
        keepFails = const HelperProtocolException('unknown_request', 'What?');
        ender.follow();
        await pumpEventQueue();
        expect(ender.of(rows.single), isTrue);
        expect(ender.refusal(rows.single), isNotNull);
      },
    );

    test('a message of the owner to it keeps it, and a refusal of that is '
        'not told', () async {
      keepFails = const HelperProtocolException('unknown_request', 'What?');
      ownerSends.said(sentKeyOf(rows.single));
      expect(ender.of(rows.single), isFalse);
      await pumpEventQueue();
      expect(kept, ['s1']);
      expect(ender.of(rows.single), isFalse);
      expect(ender.refusal(rows.single), isNull);
    });

    test(
      "a Return of the owner's in its terminal keeps it, and no other",
      () async {
        ownerSends.said(sentKeyOfTerminal('ttys009'));
        expect(kept, isEmpty);
        ownerSends.said(sentKeyOfTerminal('ttys00s1'));
        await pumpEventQueue();
        expect(kept, ['s1']);
        expect(ender.of(rows.single), isFalse);
      },
    );

    test('a prompt of the window itself is no word of the owner', () {
      sentPrompts.add(
        sentKeyOf(rows.single),
        '[event 530-4] Saqlume: task 530 is closed.',
      );
      expect(kept, isEmpty);
      sentPrompts.add(sentKeyOf(rows.single), 'wait, one more thing');
      expect(kept, ['s1']);
      sentPrompts.forget(sentKeyOf(rows.single));
    });

    test("words not sent yet, in its console or in the Conversation's own "
        'prompt, are its draft', () {
      expect(ender.drafted(rows.single), isFalse);
      inputs['s1']!.drafting = true;
      expect(ender.drafted(rows.single), isTrue);
      inputs['s1']!.drafting = false;

      final key = promptDraftKey(rows.single);
      conversationPromptDrafts.put(key, PromptDraft.atEnd('and this'));
      addTearDown(() => conversationPromptDrafts.put(key, null));
      expect(ender.drafted(rows.single), isTrue);
      expect(ender.of(rows.single), isTrue, reason: 'the question stays');
    });

    // The review of task 583, round 1, finding 2, and round 2, finding 3.
    test("codex's line that reads as a list's entry, «1. …», is told apart "
        'from a draft', () {
      rows = [codex(thread: 'thread-1', tty: 'ttys001')];
      inputs['c1'] = FakeSessionInput();
      expect(ender.listed(rows.single), isFalse);
      inputs['c1']!.listOrMessage = true;
      expect(ender.listed(rows.single), isTrue);
      expect(ender.drafted(rows.single), isFalse);
    });
  });
}
