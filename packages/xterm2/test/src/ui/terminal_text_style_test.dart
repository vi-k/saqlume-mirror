import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/xterm.dart';

void main() {
  test('the weight is kept, compared and drawn, bold three steps heavier', () {
    const light = TerminalStyle(fontWeight: FontWeight.w300);

    expect(const TerminalStyle().fontWeight, FontWeight.normal);
    expect(light.toTextStyle().fontWeight, FontWeight.w300);
    expect(light.toTextStyle(bold: true).fontWeight, FontWeight.w600);
    expect(
      const TerminalStyle(fontWeight: FontWeight.w800)
          .toTextStyle(bold: true)
          .fontWeight,
      FontWeight.w900,
    );
    expect(const TerminalStyle().toTextStyle(bold: true).fontWeight,
        FontWeight.bold);
    expect(light, isNot(const TerminalStyle()));
    expect(light.hashCode, isNot(const TerminalStyle().hashCode));
    expect(light.copyWith(fontSize: 20).fontWeight, FontWeight.w300);
    expect(
      const TerminalStyle().copyWith(fontWeight: FontWeight.w500).fontWeight,
      FontWeight.w500,
    );
  });

  test('bold is drawn in the weight chosen for it, three steps up if none', () {
    const thin = TerminalStyle(fontWeight: FontWeight.w100);
    const chosen = TerminalStyle(
      fontWeight: FontWeight.w100,
      boldFontWeight: FontWeight.w800,
    );

    expect(thin.boldFontWeight, isNull);
    expect(thin.boldWeight, FontWeight.w400);
    expect(chosen.boldWeight, FontWeight.w800);
    expect(chosen.toTextStyle(bold: true).fontWeight, FontWeight.w800);
    expect(
      chosen.toTextStyle(bold: true).fontVariations,
      [const FontVariation.weight(800)],
    );
    expect(chosen.toTextStyle().fontWeight, FontWeight.w100);
    expect(chosen, isNot(thin));
    expect(chosen.hashCode, isNot(thin.hashCode));
    expect(chosen.copyWith(fontSize: 20).boldFontWeight, FontWeight.w800);
    expect(
      thin.copyWith(boldFontWeight: FontWeight.w600).boldWeight,
      FontWeight.w600,
    );
  });

  test('a variable font is set to the weight on its axis, bold too', () {
    // A variable font, as JetBrains Mono[wght].ttf is, takes its weight from
    // the wght axis: a weight alone draws its default face.
    const thin = TerminalStyle(fontWeight: FontWeight.w100);

    expect(thin.toTextStyle().fontVariations, [FontVariation.weight(100)]);
    expect(
      thin.toTextStyle(bold: true).fontVariations,
      [FontVariation.weight(400)],
    );
  });
}
