import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';

/// Task 130: a row waiting after a turn an API error ended wears its own
/// robots, in red with the eyes crossed out — calling while unseen, waiting
/// once seen — by the owner's pick of 2026-12-06. A wait after a turn that
/// ended as turns do keeps the robots it had.
void main() {
  AgentSession row(AgentSessionState state, {String? failure}) => AgentSession(
    id: 's',
    vendor: AgentVendor.claude,
    state: state,
    stateName: state.name,
    cwdBasename: 'saqlume',
    turnFailure: failure,
  );

  for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
    test('a failed turn wears the red robots on ${theme.brightness.name}', () {
      final failed = row(AgentSessionState.waitingInput, failure: 'rate_limit');
      final calling = sessionMark(
        failed,
        theme,
        isMuted: false,
        unseen: true,
      )!;
      expect(calling.sign, AgentSign.failedRinging);
      expect(calling.color, theme.colorScheme.error);
      expect(calling.color, markFailed(theme.colorScheme));
      expect(calling.accent, markFailedRings(theme.colorScheme));

      final seen = sessionMark(failed, theme, isMuted: false, unseen: false)!;
      expect(seen.sign, AgentSign.failed);
      expect(seen.color, markFailedSeen(theme.colorScheme));
      expect(seen.color, isNot(calling.color), reason: 'a step quieter');

      // A row he stopped watching says it as any other does.
      expect(
        sessionMark(failed, theme, isMuted: true, unseen: false)!.sign,
        AgentSign.unwatched,
      );
      // An ordinary wait keeps its robots.
      final waiting = row(AgentSessionState.waitingInput);
      expect(
        sessionMark(waiting, theme, isMuted: false, unseen: true)!.sign,
        AgentSign.ringing,
      );
      expect(
        sessionMark(waiting, theme, isMuted: false, unseen: false)!.sign,
        AgentSign.waiting,
      );
    });

    // Task 189: a turn Claude Code cut itself wears them too; another
    // session's stop was meant, and keeps the robots of a wait.
    test('a turn Claude Code cut wears the red robots, another session\'s '
        'stop does not, on ${theme.brightness.name}', () {
      for (final kind in ['interrupt.permission_denied', 'interrupt.other']) {
        final cut = row(AgentSessionState.waitingInput, failure: kind);
        expect(
          sessionMark(cut, theme, isMuted: false, unseen: true)!.sign,
          AgentSign.failedRinging,
          reason: kind,
        );
        expect(
          sessionMark(cut, theme, isMuted: false, unseen: false)!.sign,
          AgentSign.failed,
          reason: kind,
        );
      }
      final stopped = row(
        AgentSessionState.waitingInput,
        failure: 'interrupt.session',
      );
      expect(
        sessionMark(stopped, theme, isMuted: false, unseen: true)!.sign,
        AgentSign.ringing,
      );
      expect(
        sessionMark(stopped, theme, isMuted: false, unseen: false)!.sign,
        AgentSign.waiting,
      );
    });
  }
}
