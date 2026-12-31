import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/l10n/app_localizations_ru.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';

import '../support/snapshot_fixtures.dart';

/// A session an error stopped that goes on by itself (task 642) is at work
/// meanwhile and does not call.
void main() {
  const said = {
    'limit': 'продолжит автоматически, когда сбросятся лимиты',
    'connection': 'продолжит автоматически, когда вернётся связь',
    'overload': 'продолжит автоматически, когда сервер освободится',
    'young_login': 'продолжит автоматически в течение минуты',
    'new_login': 'продолжит автоматически под новым входом',
    'a word of a newer helper': 'продолжит автоматически',
  };

  AgentSession row({String? why = 'limit'}) => AgentSession.fromJson({
    ...agentSessionJson(state: 'waitingInput', attention: 'unseen'),
    'turn_failure': 'rate_limit',
    if (why != null) 'resuming': {'episode': 'e1', 'why': why},
  });

  test('its state says after what, with no time', () {
    final words = AppLocalizationsRu();
    for (final MapEntry(key: why, value: text) in said.entries) {
      final session = row(why: why);
      expect(agentSessionStateLabel(words, session), text);
      expect(agentSessionShownState(session), AgentSessionState.working);
    }
  });

  test('it does not call, and calls again once it waits no more', () {
    final waits = row();
    expect(waits.isWaitingForOwner, isFalse);
    expect(isAtWork(waits), isTrue);
    expect(isCalling(waits, muted: const {}), isFalse);

    final over = row(why: null);
    expect(over == waits, isFalse);
    expect(over.isWaitingForOwner, isTrue);
    expect(isCalling(over, muted: const {}), isTrue);
    expect(waits.seen().resuming, waits.resuming);
  });

  test('its row wears the robot at work', () {
    for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
      AgentMark mark(AgentSession session) => sessionMark(
        session,
        theme,
        isMuted: false,
        unseen: isCalling(session, muted: const {}),
      )!;
      expect(mark(row()).sign, AgentSign.cup);
      expect(mark(row(why: null)).sign, AgentSign.failedRinging);
    }
  });

  test('an unloaded one says it and sleeps on', () {
    final session = UnloadedSession.fromJson({
      ...unloadedSessionJson(),
      'resuming': {'episode': 'e1', 'why': 'limit'},
    });
    final asleep = session.asRow;
    expect(agentSessionStateLabel(AppLocalizationsRu(), asleep), said['limit']);
    expect(asleep.goesOnUnasked, isFalse);
    expect(agentSessionShownState(asleep), AgentSessionState.unloaded);
    expect(session.withOwn(true).resuming, session.resuming);
    expect(session == UnloadedSession.fromJson(unloadedSessionJson()), isFalse);
  });

  test('a mark that is not whole is none', () {
    for (final mark in [
      'e1',
      {'episode': 'e1'},
      {'why': 'limit'},
      null,
    ]) {
      expect(SessionResuming.fromJson(mark), isNull);
    }
  });
}
