import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_session_offers.dart';
import 'package:saqlume/window/session_decisions.dart';

import '../support/snapshot_fixtures.dart';

/// Task 643: what a session waits for the owner's decision on, which its row
/// in the Agents block counts.
void main() {
  const at = '2026-12-31T10:00:00.000Z';
  const question = {
    'question': 'Which one?',
    'options': [
      {'label': 'One'},
      {'label': 'Two'},
    ],
  };
  const picker = {
    'id': 'p1',
    'session_id': 's1',
    'since': at,
    'questions': [question],
  };
  const permission = {'tool': 'Bash', 'at': at};

  AgentSession session({
    String state = 'waitingInput',
    String? startedBy,
    bool? own,
    String? askingSince,
    String? askedMidTurnSince,
    Map<String, Object?> more = const {},
  }) => AgentSession.fromJson({
    ...agentSessionJson(
      vendor: 'claude',
      state: state,
      startedBy: startedBy,
      own: own,
      askingSince: askingSince,
      askedMidTurnSince: askedMidTurnSince,
    ),
    ...more,
  });

  const asked = SessionDecision(SessionDecisionKind.asked);
  const allows = SessionDecision(SessionDecisionKind.permission);

  test('a session that waits for a prompt alone waits for no decision', () {
    expect(sessionOwnQuestion(session()), isNull);
    expect(sessionOwnQuestion(session(state: 'working')), isNull);
  });

  test('each way the agent asks is its question', () {
    expect(sessionOwnQuestion(session(askingSince: at)), asked);
    expect(
      sessionOwnQuestion(session(state: 'working', askedMidTurnSince: at)),
      asked,
    );
    expect(
      sessionOwnQuestion(
        session(
          more: const {
            'console_questions': [question],
          },
        ),
      ),
      asked,
    );
    expect(sessionOwnQuestion(session(more: const {'picker': picker})), asked);
  });

  test('a permission is named one, by the state or by what is asked', () {
    expect(sessionOwnQuestion(session(state: 'waitingPermission')), allows);
    expect(
      sessionOwnQuestion(
        session(askingSince: at, more: const {'permission_ask': permission}),
      ),
      allows,
    );
  });

  test('a picker comes as a permission does, and is a question', () {
    for (final more in [
      const {'picker': picker},
      const {
        'console_questions': [question],
      },
    ]) {
      expect(
        sessionOwnQuestion(
          session(state: 'waitingPermission', askingSince: at, more: more),
        ),
        asked,
      );
    }
  });

  test("codex's question stays one after a message that did not answer it", () {
    final row = AgentSession.fromJson({
      ...agentSessionJson(state: 'working', threadId: 't'),
      'codex_questions': [
        {
          ...picker,
          'names': ['which'],
        },
      ],
    });
    expect(row.askedMidTurnSince, isNull);
    expect(row.codexQuestions, hasLength(1), reason: 'the fixture reads');
    expect(sessionOwnQuestion(row), asked);
  });

  test("the owner's in another app's terminal asks them; one under a program "
      'asks the program', () {
    expect(sessionOwnQuestion(session(own: false, askingSince: at)), asked);
    expect(
      sessionOwnQuestion(
        session(startedBy: 'program', own: true, askingSince: at),
      ),
      isNull,
    );
  });

  test("its question first, then the tracker's, each of its kind; one under "
      'a program has the latter', () {
    SessionOffer offer(SessionOfferKind kind, int number, TrackerRef item) =>
        SessionOffer(
          project: '/p',
          item: item,
          itemTitle: 'Item',
          offer: number,
          kind: kind,
        );
    const item = TrackerNumber(642);
    const routine = TrackerRoutineKey('nightly');
    final offers = [
      offer(SessionOfferKind.question, 1, item),
      offer(SessionOfferKind.finding, 2, item),
      offer(SessionOfferKind.acceptance, 0, item),
      offer(SessionOfferKind.edit, 1, routine),
    ];
    const listed = [
      SessionDecision(SessionDecisionKind.question, item),
      SessionDecision(SessionDecisionKind.finding, item),
      SessionDecision(SessionDecisionKind.acceptance, item),
      SessionDecision(SessionDecisionKind.edit, routine),
    ];
    expect(sessionDecisions(session(askingSince: at), offers), [
      asked,
      ...listed,
    ]);
    expect(
      sessionDecisions(session(startedBy: 'program', askingSince: at), offers),
      listed,
    );
  });
}
