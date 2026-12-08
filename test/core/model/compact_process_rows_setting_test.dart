import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// How long the owner asked the panel's list of processes to be.
///
/// Read here rather than chosen: the helper composes that list, because it is
/// the only side that sees every process, and it bounds what it stores. This
/// side carries the number and draws that many rows.
void main() {
  test('absent means the length he had before there was a choice', () {
    expect(
      Settings.fromJson(const {'sleep_mode': 'off'}).compactProcessRows,
      defaultCompactProcessRows,
    );
    expect(defaultCompactProcessRows, 5);
  });

  test('the number travels as written and comes back whole', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'compact_process_rows': 10,
    });

    expect(settings.compactProcessRows, 10);
    expect(Settings.fromJson(settings.toJson()).compactProcessRows, 10);
  });

  /// The helper is the side that bounds this, and it does: a length that
  /// arrives here unusable is a helper of another build or a file written by
  /// hand, and the answer for both is the number he had before.
  test('anything that is not a length reads as the default', () {
    for (final bad in <Object?>[0, -3, '7', 7.5, null]) {
      expect(
        Settings.fromJson({'sleep_mode': 'off', 'compact_process_rows': bad})
            .compactProcessRows,
        defaultCompactProcessRows,
        reason: '$bad is not a length',
      );
    }
  });

  test('the number rides copyWith and counts as identity', () {
    final settings = Settings.fromJson(const {'sleep_mode': 'off'})
        .copyWith(compactProcessRows: 7);

    expect(settings.copyWith(telegramEnabled: true).compactProcessRows, 7);
    expect(settings == settings.copyWith(compactProcessRows: 10), isFalse);
  });
}
