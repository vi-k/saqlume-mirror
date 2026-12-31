import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

void main() {
  /// Two settings that differ are not equal — all of them, not eight of ten.
  /// Nobody compares settings today, and that is exactly why this is worth
  /// nailing down: the first `if (next == settings) return;` written in front of
  /// a write would have swallowed a change of theme and a change of the repeat
  /// interval without a trace.
  test('every field the owner can change is part of being equal', () {
    const base = Settings(sleepMode: SleepMode.agentsOnly);
    final different = <String, Settings>{
      'sleepMode': const Settings(sleepMode: SleepMode.always),
      'monitoringEnabled': const Settings(
        sleepMode: SleepMode.agentsOnly,
        monitoringEnabled: false,
      ),
      'telegramEnabled': const Settings(
        sleepMode: SleepMode.agentsOnly,
        telegramEnabled: true,
      ),
      'updateChecksEnabled': const Settings(
        sleepMode: SleepMode.agentsOnly,
        updateChecksEnabled: true,
      ),
      'goesOnAfterErrors': const Settings(
        sleepMode: SleepMode.agentsOnly,
        goesOnAfterErrors: false,
      ),
      'language': const Settings(
        sleepMode: SleepMode.agentsOnly,
        language: AppLanguage.ru,
      ),
      'theme': const Settings(
        sleepMode: SleepMode.agentsOnly,
        theme: AppTheme.dark,
      ),
      'telegramUpdateInterval': const Settings(
        sleepMode: SleepMode.agentsOnly,
        telegramUpdateInterval: Duration(hours: 1),
      ),
      'compactBlocks': const Settings(
        sleepMode: SleepMode.agentsOnly,
        compactBlocks: [],
      ),
      'mutedSessions': const Settings(
        sleepMode: SleepMode.agentsOnly,
        mutedSessions: ['session-1'],
      ),
      'ruleSensitivities': const Settings(
        sleepMode: SleepMode.agentsOnly,
        ruleSensitivities: {'host_cpu_sustained': 'high'},
      ),
    };

    for (final entry in different.entries) {
      expect(
        entry.value == base,
        isFalse,
        reason: '${entry.key} is not part of being equal',
      );
      expect(
        entry.value.hashCode == base.hashCode,
        isFalse,
        reason: '${entry.key} is not part of the hash',
      );
    }
    expect(base, const Settings(sleepMode: SleepMode.agentsOnly));
  });
}
