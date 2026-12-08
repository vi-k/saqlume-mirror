import 'package:flutter/widgets.dart';

const _kDefaultFontSize = 13.0;

const _kDefaultHeight = 1.2;

const _kDefaultFontFamily = 'monospace';

const _kDefaultFontFamilyFallback = [
  'SF Mono',
  'Menlo',
  'Monaco',
  'Cascadia Mono',
  'Consolas',
  'Liberation Mono',
  'DejaVu Sans Mono',
  'Courier New',
  'Noto Sans Mono CJK SC',
  'Noto Sans Mono CJK TC',
  'Noto Sans Mono CJK KR',
  'Noto Sans Mono CJK JP',
  'Noto Sans Mono CJK HK',
  'Apple Color Emoji',
  'Segoe UI Emoji',
  'Noto Color Emoji',
  'Segoe UI Symbol',
  'Symbols Nerd Font Mono',
  'Symbols Nerd Font',
  'Noto Sans Symbols 2',
  'Noto Sans Symbols',
  'monospace',
  'sans-serif',
];

// Saqlume: F5 — fonts that carry as text the symbols Unicode also gives an
// emoji form, ⏺ among them: Apple Color Emoji, earlier in the list, would
// otherwise draw such a symbol as a colour square wider than its cell.
const _kTextSymbolFonts = ['Apple Symbols', 'STIX Two Math'];

const _kTerminalFontFeatures = [
  FontFeature.disable('calt'),
  FontFeature.disable('clig'),
  FontFeature.disable('dlig'),
  FontFeature.disable('hlig'),
  FontFeature.disable('kern'),
  FontFeature.disable('liga'),
];

class TerminalStyle {
  const TerminalStyle({
    this.fontSize = _kDefaultFontSize,
    this.height = _kDefaultHeight,
    this.fontFamily = _kDefaultFontFamily,
    this.fontFamilyFallback = _kDefaultFontFamilyFallback,
    this.drawBoldTextWithBrightColors = true,
    this.fontWeight = FontWeight.normal,
    this.boldFontWeight,
  });

  factory TerminalStyle.fromTextStyle(TextStyle textStyle) {
    return TerminalStyle(
      fontSize: textStyle.fontSize ?? _kDefaultFontSize,
      height: textStyle.height ?? _kDefaultHeight,
      fontFamily: textStyle.fontFamily ??
          textStyle.fontFamilyFallback?.first ??
          _kDefaultFontFamily,
      fontFamilyFallback:
          textStyle.fontFamilyFallback ?? _kDefaultFontFamilyFallback,
      drawBoldTextWithBrightColors: true,
      fontWeight: textStyle.fontWeight ?? FontWeight.normal,
    );
  }

  final double fontSize;

  final double height;

  final String fontFamily;

  final List<String> fontFamilyFallback;

  final bool drawBoldTextWithBrightColors;

  /// The weight of plain text; bold text is drawn [boldWeight].
  final FontWeight fontWeight;

  /// The weight chosen for bold text; null for three steps over
  /// [fontWeight], see [boldWeight].
  final FontWeight? boldFontWeight;

  /// [boldFontWeight], or three steps heavier than [fontWeight], as bold is
  /// to regular, and never past the heaviest.
  FontWeight get boldWeight =>
      boldFontWeight ??
      FontWeight.values[(fontWeight.value ~/ 100 + 2).clamp(0, 8)];

  /// [fontFamilyFallback] for a symbol drawn in its text form: the fonts that
  /// carry such symbols as text come before Apple Color Emoji.
  List<String> get textPresentationFallback {
    final emoji = fontFamilyFallback.indexOf('Apple Color Emoji');
    if (emoji < 0) return fontFamilyFallback;
    return [
      ...fontFamilyFallback.take(emoji),
      for (final font in _kTextSymbolFonts)
        if (!fontFamilyFallback.contains(font)) font,
      ...fontFamilyFallback.skip(emoji),
    ];
  }

  /// A [TextStyle] for one cell. [textPresentation] asks for the symbol fonts
  /// before the colour emoji, see [textPresentationFallback].
  TextStyle toTextStyle({
    Color? color,
    Color? backgroundColor,
    Color? decorationColor,
    bool bold = false,
    bool italic = false,
    bool underline = false,
    bool doubleUnderline = false,
    TextDecorationStyle decorationStyle = TextDecorationStyle.solid,
    bool strikethrough = false,
    bool overline = false,
    bool textPresentation = false,
  }) {
    final decorations = [
      if (underline || doubleUnderline) TextDecoration.underline,
      if (strikethrough) TextDecoration.lineThrough,
      if (overline) TextDecoration.overline,
    ];
    final decoration = switch (decorations.isEmpty) {
      true => TextDecoration.none,
      false => TextDecoration.combine(decorations),
    };
    final effectiveDecorationStyle = switch (doubleUnderline) {
      true => TextDecorationStyle.double,
      false => decorationStyle,
    };

    final weight = bold ? boldWeight : fontWeight;
    return TextStyle(
      fontSize: fontSize,
      height: height,
      fontFamily: fontFamily,
      fontFamilyFallback: switch (textPresentation) {
        true => textPresentationFallback,
        false => fontFamilyFallback,
      },
      color: color,
      backgroundColor: backgroundColor,
      fontWeight: weight,
      // A variable font, as JetBrains Mono[wght].ttf is, takes its weight
      // from the wght axis: a weight alone draws its default face.
      fontVariations: [FontVariation.weight(weight.value.toDouble())],
      fontStyle: switch (italic) {
        true => FontStyle.italic,
        false => FontStyle.normal,
      },
      decoration: decoration,
      decorationStyle: effectiveDecorationStyle,
      decorationColor: decorationColor,
      fontFeatures: _kTerminalFontFeatures,
    );
  }

  TerminalStyle copyWith({
    double? fontSize,
    double? height,
    String? fontFamily,
    List<String>? fontFamilyFallback,
    bool? drawBoldTextWithBrightColors,
    FontWeight? fontWeight,
    FontWeight? boldFontWeight,
  }) {
    return TerminalStyle(
      fontSize: fontSize ?? this.fontSize,
      height: height ?? this.height,
      fontFamily: fontFamily ?? this.fontFamily,
      fontFamilyFallback: fontFamilyFallback ?? this.fontFamilyFallback,
      drawBoldTextWithBrightColors:
          drawBoldTextWithBrightColors ?? this.drawBoldTextWithBrightColors,
      fontWeight: fontWeight ?? this.fontWeight,
      boldFontWeight: boldFontWeight ?? this.boldFontWeight,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! TerminalStyle) return false;
    if (fontSize != other.fontSize ||
        height != other.height ||
        fontFamily != other.fontFamily ||
        drawBoldTextWithBrightColors != other.drawBoldTextWithBrightColors ||
        fontWeight != other.fontWeight ||
        boldFontWeight != other.boldFontWeight ||
        fontFamilyFallback.length != other.fontFamilyFallback.length) {
      return false;
    }
    for (var index = 0; index < fontFamilyFallback.length; index++) {
      if (fontFamilyFallback[index] != other.fontFamilyFallback[index]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        fontSize,
        height,
        fontFamily,
        drawBoldTextWithBrightColors,
        fontWeight,
        boldFontWeight,
        Object.hashAll(fontFamilyFallback),
      );
}
