import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/l10n/app_localizations_ru.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';

import '../support/snapshot_fixtures.dart';

/// A session that said it waits for something of its own (task 529) is at
/// work, whatever its state, and calls only past the limit it set.
void main() {
  AgentSession row(
    String state, {
    String whom = 'own',
    bool overdue = false,
    bool carried = false,
    String? attention,
    String? since = '2026-08-24T08:50:00.000Z',
    bool reviewing = false,
  }) => AgentSession.fromJson({
    ...agentSessionJson(
      state: state,
      attention: attention,
      waiting: {
        'for': whom,
        'what': 'Сборка',
        'since': ?since,
        if (overdue) 'overdue': true,
        if (carried) 'carried': true,
      },
    ),
    if (reviewing) 'reviewing': true,
  });

  test('its state says so, in the colour of work', () {
    final words = AppLocalizationsRu();
    for (final state in ['waitingInput', 'backgroundJob', 'runningSubagents']) {
      final session = row(state);
      expect(agentSessionStateLabel(words, session), 'ждёт своё');
      expect(agentSessionShownState(session), AgentSessionState.working);
      expect(session.isWaitingForOwner, isFalse);
      expect(isAtWork(session), isTrue);
      expect(isCalling(session, muted: const {}), isFalse);
    }
  });

  test('a wait for the owner, a carried one and one not whole leave the '
      'state as it is', () {
    for (final session in [
      row('waitingInput', whom: 'owner'),
      row('waitingInput', carried: true),
      row('waitingInput', since: null),
      row('waitingInput', whom: 'nobody'),
    ]) {
      expect(session.waitsOwn, isFalse);
      expect(session.isWaitingForOwner, isTrue);
    }
    expect(row('waitingInput') == row('waitingInput'), isTrue);
    expect(row('waitingInput') == row('waitingInput', overdue: true), isFalse);
    expect(row('waitingInput').seen().waiting, row('waitingInput').waiting);
  });

  for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
    test('its row wears the robot at work, and the ringing one past the limit '
        'on ${theme.brightness.name}', () {
      AgentMark mark(AgentSession session) => sessionMark(
        session,
        theme,
        isMuted: false,
        unseen: isCalling(session, muted: const {}),
      )!;
      expect(mark(row('waitingInput')).sign, AgentSign.cup);
      expect(mark(row('runningSubagents')).sign, AgentSign.cup);
      expect(mark(row('backgroundJob')).sign, AgentSign.windowed);
      for (final (state, sign) in [
        ('waitingInput', AgentSign.ringing),
        ('runningSubagents', AgentSign.ringing),
        ('backgroundJob', AgentSign.windowedRinging),
      ]) {
        final late = row(state, overdue: true, attention: 'unseen');
        expect(mark(late).sign, sign);
        final seen = row(state, overdue: true, attention: 'seen');
        expect(mark(seen).sign, isNot(sign));
      }
      // The review the app runs is what it waits for: it calls the same.
      expect(mark(row('waitingInput', reviewing: true)).sign, AgentSign.cup);
      for (final (attention, sign) in [
        ('unseen', AgentSign.ringing),
        ('seen', AgentSign.cup),
      ]) {
        final late = row(
          'waitingInput',
          reviewing: true,
          overdue: true,
          attention: attention,
        );
        expect(mark(late).sign, sign);
      }
    });
  }
}
