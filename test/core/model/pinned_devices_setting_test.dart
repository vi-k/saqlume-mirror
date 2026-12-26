import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// The emulators the owner pinned to the Devices block.
/// The helper writes them.
void main() {
  test('absent means nothing is pinned', () {
    expect(
      Settings.fromJson(const {'sleep_mode': 'off'}).pinnedDevices,
      isEmpty,
    );
  });

  test('the names are read as written', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'pinned_devices': ['Pixel_4', 'Medium_Phone_API_36.1', 42],
    });

    expect(settings.pinnedDevices, ['Pixel_4', 'Medium_Phone_API_36.1']);
  });

  test('the list rides copyWith and counts as identity', () {
    final settings = Settings.fromJson(const {'sleep_mode': 'off'})
        .copyWith(pinnedDevices: const ['Pixel_4']);

    expect(settings.copyWith(telegramEnabled: true).pinnedDevices, ['Pixel_4']);
    expect(settings == settings.copyWith(pinnedDevices: const []), isFalse);
    expect(
      settings.hashCode == settings.copyWith(pinnedDevices: const []).hashCode,
      isFalse,
    );
  });
}
