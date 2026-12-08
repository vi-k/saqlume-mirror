import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/shared/oklch.dart';

void main() {
  test('white, black and a grey come out as they went in', () {
    final white = toOklch(const Color(0xFFFFFFFF));
    expect(white.lightness, closeTo(1, 1e-4));
    expect(white.chroma, closeTo(0, 1e-4));
    expect(toOklch(const Color(0xFF000000)).lightness, closeTo(0, 1e-4));
    expect(toOklch(const Color(0xFF7A7A7A)).chroma, closeTo(0, 1e-4));
  });

  test('a colour goes there and back unchanged', () {
    for (final colour in const [
      Color(0xFFE8833A),
      Color(0xFF4C7FE8),
      Color(0xFF2BB5A8),
      Color(0xFF2A2A2A),
    ]) {
      final tone = toOklch(colour);
      expect(
        fromOklch(tone.lightness, tone.chroma, tone.hue).toARGB32(),
        colour.toARGB32(),
      );
    }
  });

  /// A teal as dark as a section's band holds less chroma than an orange:
  /// the colour keeps its lightness and hue and gives up chroma, where a
  /// clipped channel would turn the hue.
  test('a colour the screen cannot show gives up chroma, not hue', () {
    final teal = toOklch(const Color(0xFF2BB5A8)).hue;
    expect(inSrgb(0.42, 0.0874, teal), isFalse);
    final held = toOklch(fromOklch(0.42, 0.0874, teal));
    expect(held.lightness, closeTo(0.42, 0.003));
    expect(held.chroma, lessThan(0.0874));
    expect(((held.hue - teal + 3 * pi) % (2 * pi) - pi).abs(), lessThan(0.02));
  });
}
