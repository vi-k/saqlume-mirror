import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';

/// A session that ended its turn on the review the app runs (task 390) waits
/// for the review, not the owner: its state says the review goes on in the
/// colour of work, and its row wears the robot at work. Its mark column went
/// empty instead, whatever the agent's last word, the owner's of 2026-12-18:
/// «почему-то стали пропадать значки у некоторых сессий».
void main() {
  AgentSession row(AgentSessionState state, {String? failure}) => AgentSession(
    id: 's',
    vendor: AgentVendor.claude,
    state: state,
    stateName: state.name,
    cwdBasename: 'saqlume',
    reviewing: true,
    turnFailure: failure,
  );

  for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
    test('a row under review wears the robot at work on '
        '${theme.brightness.name}', () {
      for (final session in [
        row(AgentSessionState.waitingInput),
        row(AgentSessionState.waitingPermission),
        row(AgentSessionState.idleInferred),
        row(AgentSessionState.waitingInput, failure: 'rate_limit'),
      ]) {
        final reason = '${session.stateName} ${session.turnFailure}';
        expect(agentSessionShownState(session), AgentSessionState.working);
        final mark = sessionMark(
          session,
          theme,
          isMuted: false,
          unseen: isCalling(session, muted: const {}),
        );
        expect(mark, isNotNull, reason: reason);
        expect(mark!.sign, AgentSign.cup, reason: reason);
        expect(mark.color, markMoving(theme.brightness), reason: reason);
        expect(mark.accent, markLamp(theme.brightness), reason: reason);
        expect(mark.steam, markSteam(theme.brightness), reason: reason);

        // A row he stopped watching says so, under review or not.
        expect(
          sessionMark(session, theme, isMuted: true, unseen: false)!.sign,
          AgentSign.unwatched,
          reason: reason,
        );
      }
    });
  }
}
