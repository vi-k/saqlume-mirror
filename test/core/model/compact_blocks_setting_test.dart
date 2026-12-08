import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// What the owner made of the compact panel: which blocks it shows and in what
/// order.
///
/// The same four claims the Swift side makes about the same field. Two readers
/// of one wire format that were only checked on one side is how a setting comes
/// back different from how it was sent.
void main() {
  test('chart slots survive the shared wire fixture round trip', () {
    final fixture = jsonDecode(
      File('protocol/fixtures/compact-chart-rows.json').readAsStringSync(),
    );
    final settings = Settings.fromJson({
      'sleep_mode': 'off',
      'compact_blocks': fixture,
    });
    expect(settings.toJson()['compact_blocks'], fixture);
    final different = Settings.fromJson({
      'sleep_mode': 'off',
      'compact_blocks': [
        {
          'id': 'charts1',
          'shown': true,
          'charts': {'left': 'memory', 'right': 'memory'},
        },
      ],
    });
    final original = Settings.fromJson({
      'sleep_mode': 'off',
      'compact_blocks': [
        {
          'id': 'charts1',
          'shown': true,
          'charts': {'left': 'processor', 'right': 'memory'},
        },
      ],
    });
    expect(different, isNot(original));
  });

  test('absent means never chosen and empty means hide everything', () {
    final neverChose = Settings.fromJson(const {'sleep_mode': 'off'});
    expect(neverChose.compactBlocks, isNull);

    final hidEverything = Settings.fromJson(const {
      'sleep_mode': 'off',
      'compact_blocks': <Object?>[],
    });
    expect(hidEverything.compactBlocks, isEmpty);
  });

  test('a block this build cannot name survives the round trip', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'compact_blocks': [
        {'id': 'agents', 'shown': true},
        {'id': 'a_block_from_a_later_build', 'shown': false},
        {'id': 'overview', 'shown': true},
      ],
    });

    // The order is the setting, so it is asserted as an order.
    expect(settings.compactBlocks?.map((block) => block.id), [
      'agents',
      'a_block_from_a_later_build',
      'overview',
    ]);
    expect(settings.compactBlocks?.map((block) => block.shown), [
      true,
      false,
      true,
    ]);

    expect(
      Settings.fromJson(settings.toJson()).compactBlocks,
      settings.compactBlocks,
    );
  });

  test('a malformed entry is dropped rather than guessed at', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'compact_blocks': [
        {'id': 'agents', 'shown': true},
        {'id': 42, 'shown': true},
        {'shown': true},
        'agents',
      ],
    });

    // Kept as a choice the owner made, not thrown out with the whole snapshot:
    // one unreadable entry is not a reason to lose the arrangement.
    expect(settings.compactBlocks?.map((block) => block.id), ['agents']);
  });

  test('the arrangement rides copyWith and counts as identity', () {
    const chosen = [
      CompactBlockChoice(id: 'agents', shown: true),
      CompactBlockChoice(id: 'overview', shown: false),
    ];
    final settings = Settings.fromJson(const {'sleep_mode': 'off'})
        .copyWith(compactBlocks: chosen);

    expect(settings.compactBlocks, chosen);
    expect(settings.copyWith(telegramEnabled: true).compactBlocks, chosen);
    // Two settings that differ only here are two different settings: the panel
    // is redrawn off this comparison.
    expect(settings == settings.copyWith(compactBlocks: const []), isFalse);
  });
}
