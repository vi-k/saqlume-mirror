import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/pending_picker.dart';

import '../../support/snapshot_fixtures.dart';

/// Who started a session, as it arrives from the helper.
void main() {
  test('a session a program started says so', () {
    final session = AgentSession.fromJson(
      agentSessionJson(startedBy: 'program'),
    );

    expect(session.startedBy, AgentSessionOrigin.program);
  });

  /// A helper from before the field simply does not send it, and everything it
  /// does send was the owner's own work by the only definition that build had.
  test('a helper that never heard of the field is read as the owner own', () {
    final payload = agentSessionJson()..remove('started_by');

    expect(AgentSession.fromJson(payload).startedBy, AgentSessionOrigin.owner);
  });

  /// The owner's compaction, as the helper sends it (task 318): when the
  /// one going on began, and the last that ended. A helper before it, and
  /// a span out of shape, say none.
  test('the owner compaction is read from the row', () {
    final compacting = AgentSession.fromJson({
      ...agentSessionJson(state: 'working'),
      'compacting_since': '2026-12-14T06:09:15.500Z',
      'agent_compacting_since': '2026-12-14T06:00:00Z',
      'last_compaction': {
        'started_at': '2026-12-14T05:00:00Z',
        'ended_at': '2026-12-14T05:00:40Z',
      },
    });
    expect(
      compacting.compactingSince,
      DateTime.utc(2026, 12, 14, 6, 9, 15, 500),
    );
    expect(compacting.agentCompactingSince, DateTime.utc(2026, 12, 14, 6));
    expect(
      compacting.lastCompaction,
      CompactionSpan(
        startedAt: DateTime.utc(2026, 12, 14, 5),
        endedAt: DateTime.utc(2026, 12, 14, 5, 0, 40),
      ),
    );
    final before = AgentSession.fromJson(agentSessionJson(state: 'working'));
    expect(before.compactingSince, isNull);
    expect(before.agentCompactingSince, isNull);
    expect(before.lastCompaction, isNull);
    expect(
      AgentSession.fromJson({
        ...agentSessionJson(state: 'working'),
        'last_compaction': {'started_at': '2026-12-14T05:00:00Z'},
      }).lastCompaction,
      isNull,
    );
    expect(compacting, isNot(before));
    expect(
      AgentSession.fromJson({
        ...agentSessionJson(state: 'working'),
        'agent_compacting_since': '2026-12-14T06:00:00Z',
      }),
      isNot(before),
    );
  });

  /// The question of permission the session waits on, as the helper sends
  /// it while it stands (the owner's task 195): its tool, what it does,
  /// when it asked. A question out of shape, and a helper before it, say
  /// none.
  test('the question of permission is read from the row', () {
    final asked = AgentSession.fromJson({
      ...agentSessionJson(state: 'waitingPermission'),
      'permission_ask': {
        'tool': 'Bash',
        'what': 'git push',
        'at': '2026-12-09T10:00:00.250Z',
      },
    });
    expect(
      asked.permissionAsk,
      PermissionAsk(
        tool: 'Bash',
        what: 'git push',
        at: DateTime.utc(2026, 12, 9, 10, 0, 0, 250),
      ),
    );
    expect(
      AgentSession.fromJson({
        ...agentSessionJson(state: 'waitingPermission'),
        'permission_ask': {'tool': 'mcp__x__y', 'at': '2026-12-09T10:00:00Z'},
      }).permissionAsk?.what,
      isNull,
    );
    for (final odd in [
      <String, Object?>{'tool': '', 'at': '2026-12-09T10:00:00Z'},
      <String, Object?>{'tool': 'Bash', 'at': 'yesterday'},
      <String, Object?>{'what': 'ls', 'at': '2026-12-09T10:00:00Z'},
      <String, Object?>{
        'tool': 'Bash',
        'what': 3,
        'at': '2026-12-09T10:00:00Z',
      },
    ]) {
      expect(
        AgentSession.fromJson({
          ...agentSessionJson(state: 'waitingPermission'),
          'permission_ask': odd,
        }).permissionAsk,
        isNull,
        reason: '$odd',
      );
    }
    expect(AgentSession.fromJson(agentSessionJson()).permissionAsk, isNull);
    expect(
      asked,
      isNot(
        AgentSession.fromJson(agentSessionJson(state: 'waitingPermission')),
      ),
    );
    expect(asked.unmeasured.permissionAsk, asked.permissionAsk);
  });

  /// While the guard holds the question, its number and the answers the
  /// window may give come with it; answers out of shape, or a number
  /// without them, leave the question only shown.
  test('the answers to the question of permission are read with it', () {
    Map<String, Object?> asked(Map<String, Object?> extra) => {
      ...agentSessionJson(state: 'waitingPermission'),
      'permission_ask': {
        'tool': 'Bash',
        'what': 'git add *',
        'at': '2026-12-09T10:00:00Z',
        ...extra,
      },
    };
    final offered = AgentSession.fromJson(
      asked({
        'id': 'p1',
        'session_id': 's1',
        'options': [
          {'kind': 'allow'},
          {'kind': 'rule', 'text': 'git add *'},
          {'kind': 'directory', 'text': '~/other'},
          {'kind': 'accept_edits'},
          {'kind': 'read', 'text': '//tmp/**'},
          {'kind': 'deny'},
        ],
      }),
    ).permissionAsk!;
    expect(offered.id, 'p1');
    expect(offered.sessionId, 's1');
    expect(offered.options, const [
      PermissionOption(PermissionOptionKind.allow),
      PermissionOption(PermissionOptionKind.rule, 'git add *'),
      PermissionOption(PermissionOptionKind.directory, '~/other'),
      PermissionOption(PermissionOptionKind.acceptEdits),
      PermissionOption(PermissionOptionKind.read, '//tmp/**'),
      PermissionOption(PermissionOptionKind.deny),
    ]);
    expect(
      offered.bare,
      PermissionAsk(tool: 'Bash', what: 'git add *', at: offered.at),
    );
    for (final odd in <Map<String, Object?>>[
      {'id': 'p1'},
      {
        'options': [
          {'kind': 'allow'},
          {'kind': 'deny'},
        ],
      },
      {
        'id': 'p1',
        'options': [
          {'kind': 'allow'},
          {'kind': 'deny'},
        ],
      },
      {
        'id': 'p1',
        'session_id': 's1',
        'options': [
          {'kind': 'allow'},
          {'kind': 'bypass'},
          {'kind': 'deny'},
        ],
      },
      {
        'id': 'p1',
        'options': [
          {'kind': 'allow'},
          {'kind': 'rule', 'text': 3},
          {'kind': 'deny'},
        ],
      },
      {
        'id': '',
        'options': [
          {'kind': 'allow'},
          {'kind': 'deny'},
        ],
      },
    ]) {
      final ask = AgentSession.fromJson(asked(odd)).permissionAsk;
      expect(ask?.tool, 'Bash', reason: '$odd');
      expect(ask?.id, isNull, reason: '$odd');
      expect(ask?.options, isNull, reason: '$odd');
    }
  });

  /// Whether the session is Saqlume's, as the helper decided it this cycle.
  /// A helper from before own sessions sends nothing, and nothing is decided
  /// either way.
  test('own is read from the row, and is nothing without it', () {
    expect(
      AgentSession.fromJson({...agentSessionJson(), 'own': true}).own,
      isTrue,
    );
    expect(
      AgentSession.fromJson({...agentSessionJson(), 'own': false}).own,
      isFalse,
    );
    expect(AgentSession.fromJson(agentSessionJson()).own, isNull);
  });

  /// The line a background Claude Code job writes about itself, cut to one
  /// line by the helper. A session without a job file sends nothing.
  test('what the job says it does is read, and is nothing without it', () {
    expect(
      AgentSession.fromJson(agentSessionJson(jobDetail: 'Rebasing onto main'))
          .jobDetail,
      'Rebasing onto main',
    );
    expect(AgentSession.fromJson(agentSessionJson()).jobDetail, isNull);
  });

  /// A picker no guard holds, read from the job's file (task 481); one of
  /// them not whole leaves none, as a picker with one is no picker.
  test('the questions its console asks are read, and none without them', () {
    AgentSession row(Object? questions) => AgentSession.fromJson({
      ...agentSessionJson(),
      'console_questions': ?questions,
    });
    final whole = {
      'question': 'Which colour?',
      'multi_select': false,
      'options': [
        {'label': 'Red', 'description': 'warm'},
      ],
    };

    expect(row([whole]).consoleQuestions, const [
      PickerQuestion(
        question: 'Which colour?',
        options: [PickerOption(label: 'Red', description: 'warm')],
      ),
    ]);
    expect(row([whole]), row([whole]));
    expect(row([whole]), isNot(row(null)));
    expect(row(null).consoleQuestions, isEmpty);
    expect(
      row([
        whole,
        {'question': 'Which?'},
      ]).consoleQuestions,
      isEmpty,
    );
  });

  /// What the session said about its work through `set_summary`; nothing
  /// from a session that never said, or a helper too old to keep it.
  test('its own summary is read, and is nothing without it', () {
    final session = AgentSession.fromJson({
      ...agentSessionJson(),
      'summary': {
        'now': 'пишу тест',
        'ask': 'добавь промпт',
        'ask_before': 'Сначала это.',
        'answers': [
          {'text': 'Добавил.', 'at': '2026-11-06T13:40:00.000Z'},
        ],
        'at': '2026-11-06T13:40:00.000Z',
        'ask_at': '2026-11-06T13:39:00.000Z',
      },
    });

    expect(
      session.summary,
      SessionSummary(
        now: 'пишу тест',
        ask: 'добавь промпт',
        askBefore: 'Сначала это.',
        answers: [
          SessionAnswer(
            text: 'Добавил.',
            at: DateTime.utc(2026, 11, 6, 13, 40),
          ),
        ],
        at: DateTime.utc(2026, 11, 6, 13, 40),
        askAt: DateTime.utc(2026, 11, 6, 13, 39),
      ),
    );
    expect(AgentSession.fromJson(agentSessionJson()).summary, isNull);
  });

  /// The ways the session offers the owner to go on: «можно предложить
  /// несколько вариантов» (the owner, 2026-11-12). None from a helper that
  /// keeps none.
  test(
    'the suggestions are read in their order, and are none without them',
    () {
      final session = AgentSession.fromJson({
        ...agentSessionJson(),
        'summary': {
          'now': 'жду',
          'suggestions': ['собери и покажи', 'прогони проверку'],
          'at': '2026-11-12T17:40:00.000Z',
          'suggestions_at': '2026-11-12T17:39:00.000Z',
        },
      });

      expect(
        session.summary,
        SessionSummary(
          now: 'жду',
          suggestions: const ['собери и покажи', 'прогони проверку'],
          at: DateTime.utc(2026, 11, 12, 17, 40),
          suggestionsAt: DateTime.utc(2026, 11, 12, 17, 39),
        ),
      );
      expect(
        session.summary,
        isNot(
          SessionSummary(
            now: 'жду',
            suggestions: const ['прогони проверку', 'собери и покажи'],
            at: DateTime.utc(2026, 11, 12, 17, 40),
            suggestionsAt: DateTime.utc(2026, 11, 12, 17, 39),
          ),
        ),
      );
      final without = AgentSession.fromJson({
        ...agentSessionJson(),
        'summary': {'now': 'жду', 'at': '2026-11-12T17:40:00.000Z'},
      });
      expect(without.summary!.suggestions, isEmpty);
      expect(without.summary!.recommended, isEmpty);
      expect(without.summary!.drafts, isEmpty);
    },
  );

  /// The session's word that it has wrapped up and may be ended, the
  /// window's cue to remove a lead it told to wrap up: «да, делай сигнал
  /// от сессии, и удаляй после него» (the owner, 2026-11-27).
  test('the word that the session may be ended is read, none without it', () {
    final session = AgentSession.fromJson({
      ...agentSessionJson(),
      'summary': {
        'now': 'убрал за собой',
        'at': '2026-11-27T03:40:00.000Z',
        'ready_to_end_at': '2026-11-27T03:39:00.000Z',
      },
    });
    expect(session.summary!.readyToEndAt, DateTime.utc(2026, 11, 27, 3, 39));
    final without = AgentSession.fromJson({
      ...agentSessionJson(),
      'summary': {'now': 'жду', 'at': '2026-11-27T03:40:00.000Z'},
    });
    expect(without.summary!.readyToEndAt, isNull);
  });

  /// «агент сам отмечает рекомендуемые» (the owner in TODO.md, 2026-11-13):
  /// the marks are read beside the ways, and they make a summary differ.
  test('the recommended ways are read beside the ways', () {
    final session = AgentSession.fromJson({
      ...agentSessionJson(),
      'summary': {
        'suggestions': ['собери и покажи', 'прогони проверку'],
        'recommended': ['прогони проверку'],
        'at': '2026-11-12T17:40:00.000Z',
      },
    });

    expect(session.summary!.recommended, ['прогони проверку']);
    expect(
      session.summary,
      isNot(
        SessionSummary(
          suggestions: const ['собери и покажи', 'прогони проверку'],
          at: DateTime.utc(2026, 11, 12, 17, 40),
        ),
      ),
    );
  });

  /// «промпт требует исправления пользователем» (the owner in TODO.md,
  /// 2026-11-13): the drafts are read beside the ways, and they make a
  /// summary differ.
  test('the draft ways are read beside the ways', () {
    final session = AgentSession.fromJson({
      ...agentSessionJson(),
      'summary': {
        'suggestions': ['влей', 'покажи ветку <имя>'],
        'drafts': ['покажи ветку <имя>'],
        'at': '2026-11-12T17:40:00.000Z',
      },
    });

    expect(session.summary!.drafts, ['покажи ветку <имя>']);
    expect(
      session.summary,
      isNot(
        SessionSummary(
          suggestions: const ['влей', 'покажи ветку <имя>'],
          at: DateTime.utc(2026, 11, 12, 17, 40),
        ),
      ),
    );
  });

  /// The helper keeps the messages before the latest apart by the record
  /// separator: «промпты между собой фоном не объединяй. пусть будет видно,
  /// что это разные промпты» (the owner, 2026-11-11). A book glued before
  /// that, by paragraphs, gives one.
  test('the messages before the latest are read one by one', () {
    SessionSummary before(String? text) =>
        SessionSummary(ask: 'последнее', askBefore: text, at: DateTime(2026));
    expect(before('первое\u001Eвторое\n\nабзац').asksBefore, [
      'первое',
      'второе\n\nабзац',
    ]);
    expect(before('…хвост\u001E\u001Eвторое').asksBefore, ['…хвост', 'второе']);
    expect(before('первое\n\nвторое').asksBefore, ['первое\n\nвторое']);
    expect(before(null).asksBefore, isEmpty);
  });

  /// Both halves ship in one bundle, so a word this build has never seen is a
  /// protocol fault rather than a session to guess about.
  test('a word from nowhere is refused rather than guessed at', () {
    expect(
      () => AgentSession.fromJson(agentSessionJson(startedBy: 'nobody')),
      throwsA(isA<FormatException>()),
    );
  });

  /// A session at work carries when the turn began, the mirror of the wait
  /// below. A helper from before the field sends nothing, and so does one that
  /// is not sure the session works at all.
  group('at work', () {
    test('the turn travels with its beginning', () {
      final session = AgentSession.fromJson(
        agentSessionJson(
          state: 'working',
          stateSource: 'hook',
          workingSince: '2026-08-24T07:40:00.000Z',
        ),
      );

      expect(session.workingSince, DateTime.utc(2026, 8, 24, 7, 40));
      expect(session.waitingSince, isNull);
    });

    test('a session the helper cannot vouch for has no turn', () {
      final session = AgentSession.fromJson(
        agentSessionJson(state: 'activeInferred', stateSource: 'process'),
      );

      expect(session.workingSince, isNull);
    });
  });

  /// A session that stopped and waits for the owner carries when it stopped and
  /// whether he has seen it. A helper from before the fields sends neither, and
  /// then there is nothing to say rather than something to guess.
  group('waiting for the owner', () {
    test('the episode travels with its beginning and its attention', () {
      final session = AgentSession.fromJson(
        agentSessionJson(
          state: 'waitingInput',
          waitingSince: '2026-08-24T08:30:00.000Z',
          attention: 'unseen',
        ),
      );

      expect(session.waitingSince, DateTime.utc(2026, 8, 24, 8, 30));
      expect(session.attention, SessionAttention.unseen);
    });

    test('a session that is not waiting has no episode', () {
      final session = AgentSession.fromJson(agentSessionJson());

      expect(session.waitingSince, isNull);
      expect(session.attention, isNull);
    });

    test('a word for attention this build has never seen is refused', () {
      expect(
        () => AgentSession.fromJson(
          agentSessionJson(state: 'waitingInput', attention: 'glimpsed'),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  /// A job the agent left behind holds the session after its turn ended. It
  /// carries when it began holding: the panel reads it as «how long», and the
  /// helper counts the same number to decide when the row asks for the owner.
  group('a job left behind', () {
    test('the episode travels with its beginning', () {
      final session = AgentSession.fromJson(
        agentSessionJson(
          state: 'backgroundJob',
          stateSource: 'agentFile',
          backgroundSince: '2026-08-24T08:20:00.000Z',
          attention: 'unseen',
        ),
      );

      expect(session.state, AgentSessionState.backgroundJob);
      expect(session.backgroundSince, DateTime.utc(2026, 8, 24, 8, 20));
      expect(session.attention, SessionAttention.unseen);
      expect(
        session.isWaitingForOwner,
        isFalse,
        reason: 'the panel asks about this one rather than claiming to know',
      );
    });

    test('a session holding none has no episode', () {
      expect(AgentSession.fromJson(agentSessionJson()).backgroundSince, isNull);
    });
  });

  /// The helper is registered out of the bundle and outlives the app that put
  /// it there, so a helper newer than the panel is a thing that happens on this
  /// machine. A word from one used to throw and take the whole snapshot with
  /// it — every row, every chart — over one field.
  test('a state from a later helper is read rather than refused', () {
    final session = AgentSession.fromJson(
      agentSessionJson(state: 'compacting'),
    );

    expect(session.state, AgentSessionState.unknown);
    expect(session.stateName, 'compacting', reason: 'shown as it came');
  });

  /// The terminal a session is shown in is named by its controlling tty, and
  /// that is all the helper says about windows: which window shows that tty is
  /// the host's to find out.
  group('the terminal it is shown in', () {
    test('travels as the tty name', () {
      expect(
        AgentSession.fromJson(agentSessionJson(tty: 'ttys041')).tty,
        'ttys041',
      );
    });

    test('is absent for a session without one, and for an older helper', () {
      expect(AgentSession.fromJson(agentSessionJson()).tty, isNull);
    });
  });

  /// Where the agent works, whole, with the home the helper already folded. A
  /// helper from before the field sends nothing, and the card then says what it
  /// always said — the last component.
  test('reads the whole directory when the helper sends one', () {
    final session = AgentSession.fromJson(
      agentSessionJson(cwd: '~/development/my/saqlume'),
    );

    expect(session.cwd, '~/development/my/saqlume');
    expect(session.cwdBasename, 'saqlume');
    expect(AgentSession.fromJson(agentSessionJson()).cwd, isNull);
  });

  /// A thread of codex's server no window shows is a row with no process.
  test('a codex thread with no window travels with its id and no pid', () {
    final session = AgentSession.fromJson(
      agentSessionJson(
        pid: null,
        threadId: '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10',
      ),
    );

    expect(session.threadId, '01a162a6-d728-7f31-9c1e-5b2a0d4e8f10');
    expect(session.pid, isNull);
    expect(AgentSession.fromJson(agentSessionJson()).threadId, isNull);
  });

  // Task 583: a session with no task offers its end, with no item.
  test('an end with no item is read of a session that offered it alone', () {
    const at = '2026-12-27T09:00:00.000Z';
    SessionEnding? read(Map<String, Object?> json) =>
        SessionEnding.fromJson({'at': at, ...json});

    final offered = read({'outcome': 'offered'})!;
    expect(offered.item, isNull);
    expect(offered.finishedNumber, isNull);
    expect(read({'outcome': 'done'}), isNull);
    expect(read({'outcome': 'done', 'number': 7}), isNull);

    const item = {
      'project': '/p',
      'kind': 'task',
      'number': 7,
      'title': 'Icons',
    };
    expect(read({'outcome': 'done', ...item})!.finishedNumber, 7);
    // The owner ends a lead whose epic is open: it finished nothing.
    final asked = read({'outcome': 'asked', ...item})!;
    expect(asked.asked, isTrue);
    expect(asked.finishedNumber, isNull);
  });
}
