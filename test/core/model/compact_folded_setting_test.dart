import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// The parts of the panel the owner has folded away.
///
/// The twin of the muted sessions beside it, and carried the same way: both
/// windows read one answer, the helper does the writing, and this side only
/// reads the names and carries them back whole. What a name means is the
/// panel's business — see `PanelFold`.
void main() {
  test('absent means nothing is folded', () {
    expect(
      Settings.fromJson(const {'sleep_mode': 'off'}).compactFolded,
      isEmpty,
    );
  });

  test('the names travel as written and come back whole', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'compact_folded': ['agents_by_program', 'a_fold_from_a_later_build'],
    });

    expect(settings.compactFolded, [
      'agents_by_program',
      'a_fold_from_a_later_build',
    ]);
    expect(
      Settings.fromJson(settings.toJson()).compactFolded,
      settings.compactFolded,
    );
  });

  test('anything that is not a name is dropped rather than guessed at', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'compact_folded': ['charts', 7, null],
    });

    expect(settings.compactFolded, ['charts']);
  });

  test('the list rides copyWith and counts as identity', () {
    final settings = Settings.fromJson(
      const {'sleep_mode': 'off'},
    ).copyWith(compactFolded: const ['charts']);

    expect(settings.copyWith(telegramEnabled: true).compactFolded, ['charts']);
    expect(settings == settings.copyWith(compactFolded: const []), isFalse);
  });
}
