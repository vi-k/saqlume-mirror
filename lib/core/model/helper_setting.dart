import 'load_pause.dart';
import 'rule_catalogue.dart';
import 'settings.dart';

/// A setting the helper keeps and the window changes: its key in the
/// helper's catalogue, how a value of it is written there, and where it
/// stands in [Settings] (task 559).
///
/// The keys and the words are checked against the helper's by
/// `protocol/fixtures/requests/change_setting.jsonl`.
final class HelperSetting<T extends Object> {
  const HelperSetting._(this.key, this._wire, this._laid);

  final String key;
  final Object Function(T value) _wire;
  final Settings Function(Settings settings, T value) _laid;

  /// [value] as `change_setting` carries it.
  Object wire(T value) => _wire(value);

  /// [settings] with this one at [value].
  Settings laid(Settings settings, T value) => _laid(settings, value);

  static final sleepMode = HelperSetting<SleepMode>._(
    'sleep.prevent',
    sleepModeWireName,
    (settings, value) => settings.copyWith(sleepMode: value),
  );

  static final lidHold = HelperSetting<bool>._(
    'sleep.with_lid_closed',
    _itself,
    (settings, value) => settings.copyWith(lidHoldEnabled: value),
  );

  static final lidHoldTimeLimit = HelperSetting<Duration>._(
    'sleep.lid_limit',
    _minutes,
    (settings, value) => settings.copyWith(lidHoldTimeLimit: value),
  );

  static final awayReturn = HelperSetting<AwayReturn>._(
    'runs.when_owner_returns',
    (value) => value.wire,
    (settings, value) => settings.copyWith(awayReturn: value),
  );

  static final telegram = HelperSetting<bool>._(
    'telegram.on',
    _itself,
    (settings, value) => settings.copyWith(telegramEnabled: value),
  );

  static final telegramRepeat = HelperSetting<Duration>._(
    'telegram.repeat_every',
    _minutes,
    (settings, value) => settings.copyWith(telegramUpdateInterval: value),
  );

  static final updateChecks = HelperSetting<bool>._(
    'updates.check',
    _itself,
    (settings, value) => settings.copyWith(updateChecksEnabled: value),
  );

  static final goesOnAfterErrors = HelperSetting<bool>._(
    'sessions.go_on_after_errors',
    _itself,
    (settings, value) => settings.copyWith(goesOnAfterErrors: value),
  );

  static final language = HelperSetting<AppLanguage>._(
    'app.language',
    _name,
    (settings, value) => settings.copyWith(language: value),
  );

  static final theme = HelperSetting<AppTheme>._(
    'app.theme',
    _name,
    (settings, value) => settings.copyWith(theme: value),
  );

  static final processRows = HelperSetting<int>._(
    'processes.rows',
    _itself,
    (settings, value) => settings.copyWith(compactProcessRows: value),
  );

  static final agentRuns = HelperSetting<AgentRunPolicy>._(
    'agents.run_commands',
    _name,
    (settings, value) => settings.copyWith(agentRunPolicy: value),
  );

  static final agentPictures = HelperSetting<AgentRunPolicy>._(
    'agents.take_pictures',
    _name,
    (settings, value) => settings.copyWith(agentCapturePolicy: value),
  );

  static final deferTasks = HelperSetting<TrackerDeferPolicy>._(
    'agents.defer_tasks',
    _name,
    (settings, value) => settings.copyWith(deferPolicy: value),
  );

  static final monitoring = HelperSetting<bool>._(
    'agents.watch',
    _itself,
    (settings, value) => settings.copyWith(monitoringEnabled: value),
  );

  static final consentArmDelay = HelperSetting<Duration>._(
    'consent.arm_delay',
    (value) => value.inMilliseconds,
    (settings, value) => settings.copyWith(consentArmDelay: value),
  );

  /// How readily the rule [ruleId] raises an alert.
  static HelperSetting<RuleSensitivity> incident(String ruleId) =>
      HelperSetting._(
        incidentKey(ruleId),
        sensitivityWireName,
        (settings, value) => settings.withRuleSensitivity(ruleId, value),
      );

  static String incidentKey(String ruleId) => 'incidents.$ruleId';

  static Object _itself(Object value) => value;
  static Object _name(Enum value) => value.name;
  static Object _minutes(Duration value) => value.inMinutes;
}
