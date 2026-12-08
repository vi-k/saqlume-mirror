import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';

/// What the owner asked the dark theme to be, held to it.
///
/// A dark scheme grown from a seed is a *night* scheme: the surface goes almost
/// to black and every accent is desaturated, and the whole window reads as
/// switched off. He asked for what a modern terminal looks like instead, and
/// «grey, with accents that are actually coloured» is a claim that can be
/// checked — which is the point of the two cases below. Written down because the
/// tidy-looking edit is to fold both themes back into one `fromSeed` call, and
/// nothing else here would notice.
void main() {
  final dark = saqlumeDarkTheme.colorScheme;

  double saturation(Color colour) => HSLColor.fromColor(colour).saturation;
  double lightness(Color colour) => HSLColor.fromColor(colour).lightness;

  test('the dark ground is a neutral grey, not a shade of night', () {
    // Neutral: the three channels are equal, so the ground has no hue of its
    // own to fight the accents drawn on it.
    expect(dark.surface.r, dark.surface.g);
    expect(dark.surface.g, dark.surface.b);

    // Grey rather than black, and dark rather than mid: the terminals this
    // follows sit here.
    expect(lightness(dark.surface), greaterThan(0.08));
    expect(lightness(dark.surface), lessThan(0.20));

    // What is raised off the ground is lighter than it, in order.
    expect(
      [
        lightness(dark.surfaceContainerLowest),
        lightness(dark.surface),
        lightness(dark.surfaceContainerLow),
        lightness(dark.surfaceContainer),
        lightness(dark.surfaceContainerHigh),
        lightness(dark.surfaceContainerHighest),
      ],
      [
        lightness(dark.surfaceContainerLowest),
        lightness(dark.surface),
        lightness(dark.surfaceContainerLow),
        lightness(dark.surfaceContainer),
        lightness(dark.surfaceContainerHigh),
        lightness(dark.surfaceContainerHighest),
      ]..sort(),
    );
  });

  test('the dark accents are colours, not washed-out ones', () {
    final accents = {
      'primary': dark.primary,
      'secondary': dark.secondary,
      'tertiary': dark.tertiary,
      'error': dark.error,
    };
    for (final entry in accents.entries) {
      expect(
        saturation(entry.value),
        greaterThan(0.5),
        reason: '${entry.key} is too grey to read as a colour',
      );
      // And bright enough to carry on the grey above: a saturated colour at a
      // tenth of the lightness is still invisible there.
      expect(
        lightness(entry.value),
        greaterThan(0.35),
        reason: '${entry.key} is too dark for the ground it is drawn on',
      );
    }
  });

  test('the light theme is still the one grown from the seed', () {
    expect(saqlumeTheme.colorScheme.brightness, Brightness.light);
    expect(saqlumeDarkTheme.colorScheme.brightness, Brightness.dark);
  });

  // «цвет выделения везде во всём приложении сделай одинаковым - цвет как
  // в консоли, беседе» and «в обычных немоноширинных полях форму оставь как
  // есть, но цвет сделай белый» (the owner, 2026-12-01, task 50); on the
  // light theme the light console's cursor (2026-12-02).
  for (final (name, theme, selection, cursor) in [
    ('dark', saqlumeDarkTheme, 0xFF264F78, 0xFFFFFFFF),
    ('light', saqlumeTheme, 0xFFB4D5FF, 0xFF202020),
  ]) {
    testWidgets('a field of the $name theme selects in the console colour', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Material(child: TextField(autofocus: true)),
        ),
      );
      // A field paints its selection only while it has the focus.
      await tester.pump();
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.selectionColor, Color(selection));
      expect(field.cursorColor, Color(cursor));
      // The shape stays: a thin line that blinks.
      expect(field.cursorWidth, 2);
      expect(field.showCursor, isTrue);
    });
  }
}
