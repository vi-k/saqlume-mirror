import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/shortcut.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';

/// The owner gives the window's actions shortcuts of their own (task 564): a
/// text with one of the defaults in it would go on naming a key that does
/// something else. Such a text is said through `withKeys` or takes the
/// shortcut as an argument.
void main() {
  tearDown(() => debugKeysSystem = null);

  for (final system in PlacesSystem.values) {
    test('no text names a default shortcut of the window: ${system.name}', () {
      debugKeysSystem = system;
      final defaults = [
        for (final action in WindowAction.values) action.byDefault.said,
      ];
      for (final language in ['en', 'ru']) {
        final arb = jsonDecode(
          File('lib/l10n/app_$language.arb').readAsStringSync(),
        ) as Map<String, Object?>;
        for (final MapEntry(:key, :value) in arb.entries) {
          if (key.startsWith('@') || value is! String) continue;
          for (final said in defaults) {
            // Not within another: «⇧⌘G» is no ⌘G, F1 no F12.
            final alone = RegExp(
              '(?<![⌃⌥⇧+])${RegExp.escape(said)}(?![0-9A-Za-z])',
            );
            expect(alone.hasMatch(value), isFalse, reason: '$key in $language');
          }
        }
      }
    });
  }
}
