import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// The programs the owner watches whatever they are doing.
///
/// Carried in the settings for the same reasons as the muted sessions beside
/// them: both windows have to agree, the helper is the one that writes them, and
/// this side carries them back whole rather than deciding what it understands.
void main() {
  test('absent means nothing is pinned', () {
    expect(
      Settings.fromJson(const {'sleep_mode': 'off'}).pinnedPrograms,
      isEmpty,
    );
  });

  /// A program is not an identifier: it is called what the machine calls it,
  /// spaces, brackets and all.
  test('the names travel as written and come back whole', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'pinned_programs': ['cmux', 'Google Chrome Helper (Renderer)'],
    });

    expect(settings.pinnedPrograms, [
      'cmux',
      'Google Chrome Helper (Renderer)',
    ]);
    expect(
      Settings.fromJson(settings.toJson()).pinnedPrograms,
      settings.pinnedPrograms,
    );
  });

  test('anything that is not a name is dropped rather than guessed at', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'pinned_programs': ['cmux', 42, null],
    });

    expect(settings.pinnedPrograms, ['cmux']);
  });

  /// The field that the review once caught missing from both of these: a
  /// setting the owner changed and one he did not have to read as the same
  /// settings.
  test('the list rides copyWith and counts as identity', () {
    final settings = Settings.fromJson(
      const {'sleep_mode': 'off'},
    ).copyWith(pinnedPrograms: const ['cmux']);

    expect(settings.copyWith(telegramEnabled: true).pinnedPrograms, ['cmux']);
    expect(settings == settings.copyWith(pinnedPrograms: const []), isFalse);
    expect(
      settings.hashCode == settings.copyWith(pinnedPrograms: const []).hashCode,
      isFalse,
    );
  });
}
