import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// The folders the owner pinned as sections of the agents block.
///
/// Carried whole, like the pinned devices: the helper writes them, and the
/// window that sends the settings back on `update_settings` would otherwise
/// send them back empty and take every pin away.
void main() {
  test('absent means nothing is pinned', () {
    expect(
      Settings.fromJson(const {'sleep_mode': 'off'}).pinnedFolders,
      isEmpty,
    );
  });

  test('the folders travel as written and come back whole', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'pinned_folders': ['~/development/my/enarche', '/Volumes/x/app', 42],
    });

    expect(settings.pinnedFolders, [
      '~/development/my/enarche',
      '/Volumes/x/app',
    ]);
    expect(
      Settings.fromJson(settings.toJson()).pinnedFolders,
      settings.pinnedFolders,
    );
  });

  test('the list rides copyWith and counts as identity', () {
    final settings = Settings.fromJson(const {'sleep_mode': 'off'})
        .copyWith(pinnedFolders: const ['~/development/my/enarche']);

    expect(settings.copyWith(telegramEnabled: true).pinnedFolders, [
      '~/development/my/enarche',
    ]);
    expect(settings == settings.copyWith(pinnedFolders: const []), isFalse);
    expect(
      settings.hashCode == settings.copyWith(pinnedFolders: const []).hashCode,
      isFalse,
    );
  });
}
