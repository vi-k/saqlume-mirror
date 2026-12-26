import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// The folders the owner pinned as sections of the agents block.
/// The helper writes them.
void main() {
  test('absent means nothing is pinned', () {
    expect(
      Settings.fromJson(const {'sleep_mode': 'off'}).pinnedFolders,
      isEmpty,
    );
  });

  test('the folders are read as written', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'pinned_folders': ['~/development/my/enarche', '/Volumes/x/app', 42],
    });

    expect(settings.pinnedFolders, [
      '~/development/my/enarche',
      '/Volumes/x/app',
    ]);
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
