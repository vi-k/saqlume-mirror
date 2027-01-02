import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/helper_setting.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/rule_catalogue.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/window/window_settings.dart';

import '../../support/snapshot_fixtures.dart';

/// The keys and the words the window writes a setting by are the helper's: its
/// tests put the same lines through its catalogue (task 559).
void main() {
  final fixture = [
    for (final line in File(
      'protocol/fixtures/requests/change_setting.jsonl',
    ).readAsLinesSync())
      if ((jsonDecode(line) as Map)['payload']
          case {'key': final String key, 'value': final Object value} &&
              final Map payload
          // A rule turned on with the owner's numbers: the test of its row.
          when WindowSetting.named(key) == null &&
              !payload.containsKey('keep_numbers'))
        (key, value),
  ];

  (String, Object) sent<T extends Object>(HelperSetting<T> setting, T value) =>
      (setting.key, setting.wire(value));

  test('every setting is written as the helper reads it', () {
    final rules = {
      for (final (key, _) in fixture)
        if (key.startsWith('incidents.')) key.substring('incidents.'.length),
    };
    expect(rules, hasLength(19));
    expect({
      for (final mode in SleepMode.values) sent(HelperSetting.sleepMode, mode),
      sent(HelperSetting.lidHold, true),
      sent(HelperSetting.lidHoldTimeLimit, const Duration(hours: 1)),
      for (final way in AwayReturn.values) sent(HelperSetting.awayReturn, way),
      sent(HelperSetting.telegram, true),
      sent(HelperSetting.telegramRepeat, const Duration(minutes: 5)),
      sent(HelperSetting.updateChecks, true),
      sent(HelperSetting.goesOnAfterErrors, false),
      for (final language in AppLanguage.values)
        sent(HelperSetting.language, language),
      for (final theme in AppTheme.values) sent(HelperSetting.theme, theme),
      sent(HelperSetting.processRows, 7),
      for (final policy in TrackerDeferPolicy.values)
        sent(HelperSetting.deferTasks, policy),
      for (final policy in AgentRunPolicy.values) ...[
        sent(HelperSetting.agentRuns, policy),
        sent(HelperSetting.agentPictures, policy),
      ],
      sent(HelperSetting.monitoring, false),
      sent(HelperSetting.consentArmDelay, const Duration(milliseconds: 1200)),
      for (final grade in RuleSensitivity.values)
        sent(HelperSetting.incident('host_cpu_sustained'), grade),
      for (final rule in rules)
        sent(HelperSetting.incident(rule), RuleSensitivity.off),
    }, fixture.toSet());
  });

  /// Laid on the snapshot's, a setting is what the helper says of it once it
  /// is written.
  test('each is laid where the snapshot has it', () {
    Settings said(Map<String, Object?> json) => Settings.fromJson(json);
    final plain = said(settingsJson());
    for (final (laid, json) in [
      (
        HelperSetting.sleepMode.laid(plain, SleepMode.always),
        settingsJson(sleepMode: 'always'),
      ),
      (
        HelperSetting.lidHold.laid(plain, true),
        settingsJson(lidHoldEnabled: true),
      ),
      (
        HelperSetting.lidHoldTimeLimit.laid(plain, Duration.zero),
        settingsJson(lidHoldTimeLimitSeconds: 0),
      ),
      (
        HelperSetting.awayReturn.laid(plain, AwayReturn.pause),
        settingsJson(awayReturn: 'pause'),
      ),
      (
        HelperSetting.telegram.laid(plain, true),
        settingsJson(telegramEnabled: true),
      ),
      (
        HelperSetting.telegramRepeat.laid(plain, const Duration(minutes: 5)),
        settingsJson(telegramUpdateSeconds: 300),
      ),
      (
        HelperSetting.updateChecks.laid(plain, true),
        settingsJson()..['update_checks_enabled'] = true,
      ),
      (
        HelperSetting.goesOnAfterErrors.laid(plain, false),
        settingsJson()..['goes_on_after_errors'] = false,
      ),
      (
        HelperSetting.language.laid(plain, AppLanguage.ru),
        settingsJson(language: 'ru'),
      ),
      (
        HelperSetting.theme.laid(plain, AppTheme.dark),
        settingsJson(theme: 'dark'),
      ),
      (
        HelperSetting.processRows.laid(plain, 7),
        settingsJson(compactProcessRows: 7),
      ),
      (
        HelperSetting.agentRuns.laid(plain, AgentRunPolicy.deny),
        settingsJson(agentRunPolicy: 'deny'),
      ),
      (
        HelperSetting.agentPictures.laid(plain, AgentRunPolicy.deny),
        settingsJson(agentCapturePolicy: 'deny'),
      ),
      (
        HelperSetting.deferTasks.laid(plain, TrackerDeferPolicy.order),
        settingsJson(deferPolicy: 'order'),
      ),
      (
        HelperSetting.monitoring.laid(plain, false),
        settingsJson()..['monitoring_enabled'] = false,
      ),
      (
        HelperSetting.consentArmDelay.laid(plain, const Duration(seconds: 1)),
        settingsJson(consentArmMilliseconds: 1000),
      ),
      (
        HelperSetting.incident('swap_growth').laid(plain, RuleSensitivity.off),
        settingsJson()..['rule_sensitivities'] = {'swap_growth': 'off'},
      ),
    ]) {
      expect(laid, isNot(plain), reason: '$json');
      expect(laid, said(json), reason: '$json');
    }
  });
}
