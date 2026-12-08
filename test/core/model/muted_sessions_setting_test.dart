import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// The sessions the owner told the panel to stop watching.
///
/// Carried in the settings because both windows have to agree on them, and
/// written by the helper rather than by a window — see the design — so this side
/// only has to read them and carry them back whole.
void main() {
  test('absent means nobody is muted', () {
    expect(Settings.fromJson(const {'sleep_mode': 'off'}).mutedSessions, isEmpty);
  });

  test('the identifiers travel as written and come back whole', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'muted_sessions': ['kj', 'a-session-from-a-later-build'],
    });

    expect(settings.mutedSessions, ['kj', 'a-session-from-a-later-build']);
    expect(
      Settings.fromJson(settings.toJson()).mutedSessions,
      settings.mutedSessions,
    );
  });

  test('anything that is not an identifier is dropped rather than guessed at', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'muted_sessions': ['kj', 42, null],
    });

    expect(settings.mutedSessions, ['kj']);
  });

  test('each silence reads the moment it began, and only a silence', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'muted_sessions': ['kj', 'old'],
      'muted_since': {
        'kj': '2026-10-24T01:00:00.000Z',
        'not-muted': '2026-10-24T01:00:00.000Z',
        'old': 'not a moment',
      },
    });

    expect(settings.mutedSince, {'kj': DateTime.utc(2026, 10, 24, 1)});
    expect(
      Settings.fromJson(const {
        'sleep_mode': 'off',
        'muted_sessions': ['kj'],
      }).mutedSince,
      isEmpty,
      reason: 'a helper from before the time was kept',
    );
    expect(
      settings.copyWith(telegramEnabled: true).mutedSince,
      settings.mutedSince,
    );
    expect(settings == settings.copyWith(mutedSince: const {}), isFalse);
  });

  test('the list rides copyWith and counts as identity', () {
    final settings = Settings.fromJson(const {'sleep_mode': 'off'})
        .copyWith(mutedSessions: const ['kj']);

    expect(settings.copyWith(telegramEnabled: true).mutedSessions, ['kj']);
    expect(settings == settings.copyWith(mutedSessions: const []), isFalse);
  });
}
