import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';

import '../support/snapshot_fixtures.dart';

/// A question codex asked the owner while its turn goes on calls from its
/// row as a wait does — the ringing robot in the colour of a call — though
/// the row works on; seen, it is the robot at work again (task 403).
void main() {
  AgentSession row({
    String? attention = 'unseen',
    String? startedBy,
    String? since = '2026-08-24T08:50:00.000Z',
  }) => AgentSession.fromJson(
    agentSessionJson(
      state: 'working',
      askedMidTurnSince: since,
      askedMidTurnText: 'Какой вид взять?',
      attention: attention,
      startedBy: startedBy,
    ),
  );

  test('the snapshot carries the question, and an older one none', () {
    final asking = row();
    expect(asking.askedMidTurnSince, DateTime.utc(2026, 8, 24, 8, 50));
    expect(asking.askedMidTurnText, 'Какой вид взять?');
    final older = AgentSession.fromJson(agentSessionJson(state: 'working'));
    expect(older.askedMidTurnSince, isNull);
    expect(older.askedMidTurnText, isNull);
    expect(asking == row(), isTrue);
    expect(asking == row(since: '2026-08-24T08:55:00.000Z'), isFalse);
  });

  test('the row calls while the question is unseen, and only then', () {
    expect(isCalling(row(), muted: const {}), isTrue);
    expect(isCalling(row(attention: 'seen'), muted: const {}), isFalse);
    expect(isCalling(row(), muted: {row().id}), isFalse);
    expect(isCalling(row(startedBy: 'program'), muted: const {}), isFalse);
    expect(
      isCalling(row(since: null), muted: const {}),
      isFalse,
      reason: 'work alone calls nobody',
    );
  });

  for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
    test('the asking row wears the ringing robot on '
        '${theme.brightness.name}', () {
      final asking = row();
      final calling = sessionMark(
        asking,
        theme,
        isMuted: false,
        unseen: isCalling(asking, muted: const {}),
      )!;
      expect(calling.sign, AgentSign.ringing);
      expect(calling.color, markCalling(theme.brightness));
      final seen = row(attention: 'seen');
      final working = sessionMark(
        seen,
        theme,
        isMuted: false,
        unseen: isCalling(seen, muted: const {}),
      )!;
      expect(working.sign, isNot(AgentSign.ringing));
      expect(working.color, markMoving(theme.brightness));
    });
  }
}
