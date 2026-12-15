import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/settings.dart';

/// What the owner lets an agent do through the window: have it drawn into a
/// file, and run a command as the application.
///
/// Both are the same three answers. The helper refuses a capture on «never»
/// before the window hears of it, and the window asks for the rest beside the
/// plaque, because the answers live there.
void main() {
  test('the way of a return is read softly and written back (task 152)', () {
    Settings read(Object? way) =>
        Settings.fromJson({'sleep_mode': 'off', 'away_return': ?way});
    expect(read(null).awayReturn, AwayReturn.lower);
    expect(read('a_later_build').awayReturn, AwayReturn.lower);
    final chosen = read('go_on');
    expect(chosen.awayReturn, AwayReturn.goOn);
    expect(chosen.toJson()['away_return'], 'go_on');
    expect(chosen == chosen.copyWith(awayReturn: AwayReturn.ask), isFalse);
  });

  test('both policies are read as the helper writes them', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'agent_capture_policy': 'allow',
      'agent_run_policy': 'deny',
    });

    expect(settings.agentCapturePolicy, AgentRunPolicy.allow);
    expect(settings.agentRunPolicy, AgentRunPolicy.deny);
  });

  /// A helper older than these fields says nothing about them, and the answer
  /// is the question, for captures and for runs.
  test('no key means ask', () {
    final settings = Settings.fromJson(const {'sleep_mode': 'off'});

    expect(settings.agentCapturePolicy, AgentRunPolicy.ask);
    expect(settings.agentRunPolicy, AgentRunPolicy.ask);
    expect(
      const Settings(sleepMode: SleepMode.off).agentCapturePolicy,
      AgentRunPolicy.ask,
    );
  });

  /// The old switch on was the default as often as the owner's choice: it
  /// becomes the question, never a quiet «allow».
  test('an old on switch becomes ask', () {
    expect(
      Settings.fromJson(const {
        'sleep_mode': 'off',
        'agent_captures_enabled': true,
      }).agentCapturePolicy,
      AgentRunPolicy.ask,
    );
  });

  test('an old off switch becomes deny', () {
    expect(
      Settings.fromJson(const {
        'sleep_mode': 'off',
        'agent_captures_enabled': false,
      }).agentCapturePolicy,
      AgentRunPolicy.deny,
    );
  });

  test('the policy wins over the old switch', () {
    expect(
      Settings.fromJson(const {
        'sleep_mode': 'off',
        'agent_captures_enabled': true,
        'agent_capture_policy': 'deny',
      }).agentCapturePolicy,
      AgentRunPolicy.deny,
    );
  });

  /// A word from a newer helper is not a reason to lose the snapshot, and the
  /// reading that lends nothing without him is the one that asks.
  test('a policy this build cannot name reads as asking', () {
    for (final unknown in <Object?>['sometimes', 'ALLOW', 1, true]) {
      expect(
        Settings.fromJson({
          'sleep_mode': 'off',
          'agent_run_policy': unknown,
          'agent_capture_policy': unknown,
        }).agentRunPolicy,
        AgentRunPolicy.ask,
        reason: '$unknown is not a policy',
      );
      expect(
        Settings.fromJson({
          'sleep_mode': 'off',
          'agent_capture_policy': unknown,
        }).agentCapturePolicy,
        AgentRunPolicy.ask,
        reason: '$unknown is not a policy',
      );
    }
  });

  test(
    'both travel back whole, without the old switch, and count as identity',
    () {
      const settings = Settings(
        sleepMode: SleepMode.off,
        agentCapturePolicy: AgentRunPolicy.deny,
        agentRunPolicy: AgentRunPolicy.allow,
      );

      final written = settings.toJson();
      expect(written['agent_capture_policy'], 'deny');
      expect(written.containsKey('agent_captures_enabled'), isFalse);
      expect(written['agent_run_policy'], 'allow');
      expect(Settings.fromJson(written), settings);
      expect(
        settings == settings.copyWith(agentCapturePolicy: AgentRunPolicy.ask),
        isFalse,
      );
      expect(
        settings == settings.copyWith(agentRunPolicy: AgentRunPolicy.deny),
        isFalse,
      );
    },
  );

  /// The list of the owner's sessions is the helper's to write: the window
  /// neither reads it into its settings nor sends it back.
  test('own sessions do not travel back', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'own_sessions': [
        {'key': 'job:0123abcd', 'seen_at': '2033-05-18T03:33:20.000Z'},
      ],
    });

    expect(settings.toJson().containsKey('own_sessions'), isFalse);
  });
}
