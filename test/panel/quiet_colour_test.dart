import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/panel/compact_block.dart';

/// What «quieter» has to be worth in both themes.
///
/// The panel says three things with a quiet colour: the title of a block, the
/// value at the end of a row, and the name of a session nothing moves in. All
/// three used the colour scheme's own token for it, and in the dark theme that
/// token is nearly as bright as the text beside it — the owner could not see
/// that anything was dimmed at all. These numbers are why the colour is mixed
/// toward the background instead, and they are here so that a change of theme
/// cannot quietly flatten it again.
void main() {
  /// How far apart the quiet colour and the normal one have to stand. The
  /// scheme's token stood 1.83 away in the light theme and 1.32 in the dark,
  /// and both read as «the same colour» to the owner.
  const leastDifference = 2.5;

  /// And how far the quiet colour has to stand from what it is drawn on, so
  /// that quieter never becomes unreadable.
  const leastAgainstBackground = 3.0;

  /// The mark of a sleeping row is held to the same shape of promise and to
  /// lower numbers, on purpose. It is one 14-point glyph rather than a line of
  /// text, and it is meant to sit under its own row: the owner asked for it to
  /// read as quieter than the name beside it (2026-09-09), and it cannot be
  /// both quieter than a colour already halfway to the background and as far
  /// from that background as the text is. Measured on this build: 1.93 from
  /// the name and 1.70 from the background in the light theme, 2.16 and 2.16
  /// in the dark one the owner works in.
  const leastMarkDifference = 1.8;
  const leastMarkAgainstBackground = 1.5;

  for (final theme in {'light': saqlumeTheme, 'dark': saqlumeDarkTheme}.entries) {
    test('a quiet colour reads as quieter in the ${theme.key} theme', () {
      final normal = theme.value.textTheme.bodySmall!;
      final quiet = quieted(theme.value, normal)!;

      expect(
        _contrast(quiet.color!, normal.color!),
        greaterThan(leastDifference),
        reason: 'quiet and normal read as one colour',
      );
      expect(
        _contrast(quiet.color!, theme.value.colorScheme.surface),
        greaterThan(leastAgainstBackground),
        reason: 'quiet has become unreadable',
      );
    });

    test('a sleeping row\'s mark is quieter than its own name '
        'in the ${theme.key} theme', () {
      final normal = theme.value.textTheme.bodySmall!;
      final name = quieted(theme.value, normal)!;
      final mark = quietedFurther(theme.value, normal)!;

      expect(
        _contrast(mark.color!, name.color!),
        greaterThan(leastMarkDifference),
        reason: 'the mark and the name it stands beside read as one colour',
      );
      expect(
        _contrast(mark.color!, theme.value.colorScheme.surface),
        greaterThan(leastMarkAgainstBackground),
        reason: 'the mark has gone from quiet to absent',
      );
    });
  }
}

/// The WCAG contrast ratio between two opaque colours: how many times more
/// light one reflects than the other, on a scale where 1 is «the same colour».
double _contrast(Color first, Color second) {
  final a = _luminance(first);
  final b = _luminance(second);
  return (max(a, b) + 0.05) / (min(a, b) + 0.05);
}

double _luminance(Color colour) =>
    0.2126 * _linear(colour.r) +
    0.7152 * _linear(colour.g) +
    0.0722 * _linear(colour.b);

double _linear(double channel) => channel <= 0.03928
    ? channel / 12.92
    : pow((channel + 0.055) / 1.055, 2.4).toDouble();
