import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:xterm2/xterm.dart';

/// Every colour question a program can ask: the 256 of the palette, then the
/// dynamic ones.
final _questions = [
  for (var index = 0; index < 256; index++) '\x1b]4;$index;?\x1b\\',
  for (var code = 10; code <= 19; code++) '\x1b]$code;?\x1b\\',
];

void main() {
  // The selection is Claude Code's own (2.1.322, `selectionBg`): TODO.md,
  // the owner's, «сделай цвет выделения таблиц таким же, как цвет
  // выделения в консоли».
  test("a console wears the editor of VS Code's 2026 themes", () {
    final light = consoleTheme(Brightness.light);
    final dark = consoleTheme(Brightness.dark);

    expect(
      (light.foreground, light.background, light.cursor, light.selection),
      (
        const Color(0xFF202020),
        const Color(0xFFFFFFFF),
        const Color(0xFF202020),
        const Color(0xFFB4D5FF),
      ),
    );
    expect(
      (dark.foreground, dark.background, dark.cursor, dark.selection),
      (
        const Color(0xFFBBBEBF),
        const Color(0xFF121314),
        const Color(0xFFBBBEBF),
        const Color(0xFF264F78),
      ),
    );
  });

  test('a chosen font leads the console, the default fonts behind it', () {
    expect(consoleTextStyleFor(null), consoleTextStyle);
    final chosen = consoleTextStyleFor('JetBrains Mono');
    expect(chosen.fontFamily, 'JetBrains Mono');
    expect(chosen.fontSize, consoleTextStyle.fontSize);
    expect(chosen.height, consoleTextStyle.height);
    expect(chosen.fontFamilyFallback, consoleTextStyle.fontFamilyFallback);
  });

  test('a chosen weight is the console text weight, regular for none', () {
    expect(consoleTextStyleFor(null, weight: 300).fontWeight, FontWeight.w300);
    expect(
      consoleTextStyleFor('JetBrains Mono', weight: 700).fontWeight,
      FontWeight.w700,
    );
    expect(consoleTextStyleFor('JetBrains Mono').fontWeight, FontWeight.normal);
  });

  test('a chosen bold weight draws bold, three steps up for none', () {
    expect(
      consoleTextStyleFor(null, weight: 100, bold: 800).boldWeight,
      FontWeight.w800,
    );
    expect(consoleTextStyleFor(null, weight: 100).boldFontWeight, isNull);
    expect(consoleTextStyleFor(null, weight: 100).boldWeight, FontWeight.w400);
  });

  test("bold has no colour of its own; the accent is the window theme's "
      'main colour', () {
    // The owner's word of 2026-11-11, after a green and then a dimmer green
    // bold: «убери зеленый у жирного».
    for (final (brightness, theme) in [
      (Brightness.dark, saqlumeDarkTheme),
      (Brightness.light, saqlumeTheme),
    ]) {
      expect(
        consoleAccent(brightness),
        theme.colorScheme.primary,
        reason: '$brightness',
      );
      expect(consoleTheme(brightness).bold, isNull, reason: '$brightness');
      expect(bottomTheme(brightness).bold, isNull, reason: '$brightness');
    }
  });

  test('the bottom terminal is the console on a darker ground', () {
    expect(bottomTheme(Brightness.light).background, const Color(0xFFFAFAFD));
    expect(bottomTheme(Brightness.dark).background, const Color(0xFF0B0C0D));
    for (final brightness in Brightness.values) {
      final bottom = bottomTheme(brightness);
      final console = consoleTheme(brightness);
      expect(identical(bottom, bottomTheme(brightness)), isTrue);
      expect(
        (
          bottom.foreground,
          bottom.cursor,
          bottom.selection,
          bottom.red,
          bottom.brightWhite,
          bottom.searchHitForeground,
        ),
        (
          console.foreground,
          console.cursor,
          console.selection,
          console.red,
          console.brightWhite,
          console.searchHitForeground,
        ),
        reason: '$brightness',
      );
    }
  });

  test("the sixteen colours are VS Code's, the search ones xterm2's", () {
    const vsCode = {
      Brightness.light: [
        Color(0xFF000000),
        Color(0xFFCD3131),
        Color(0xFF107C10),
        Color(0xFF949800),
        Color(0xFF0451A5),
        Color(0xFFBC05BC),
        Color(0xFF0598BC),
        Color(0xFF555555),
        Color(0xFF666666),
        Color(0xFFF14C4C),
        Color(0xFF14CE14),
        Color(0xFFB5BA00),
        Color(0xFF3B8EEA),
        Color(0xFFD670D6),
        Color(0xFF29B8DB),
        Color(0xFFA5A5A5),
      ],
      Brightness.dark: [
        Color(0xFF000000),
        Color(0xFFCD3131),
        Color(0xFF0DBC79),
        Color(0xFFE5E510),
        Color(0xFF2472C8),
        Color(0xFFBC3FBC),
        Color(0xFF11A8CD),
        Color(0xFFE5E5E5),
        Color(0xFF666666),
        Color(0xFFF14C4C),
        Color(0xFF23D18B),
        Color(0xFFF5F543),
        Color(0xFF3B8EEA),
        Color(0xFFD670D6),
        Color(0xFF29B8DB),
        Color(0xFFE5E5E5),
      ],
    };
    const own = TerminalThemes.defaultTheme;
    for (final brightness in Brightness.values) {
      for (final theme in [consoleTheme(brightness), bottomTheme(brightness)]) {
        expect(
          [
            theme.black,
            theme.red,
            theme.green,
            theme.yellow,
            theme.blue,
            theme.magenta,
            theme.cyan,
            theme.white,
            theme.brightBlack,
            theme.brightRed,
            theme.brightGreen,
            theme.brightYellow,
            theme.brightBlue,
            theme.brightMagenta,
            theme.brightCyan,
            theme.brightWhite,
          ],
          vsCode[brightness],
          reason: '$brightness',
        );
        expect(
          [
            theme.searchHitBackground,
            theme.searchHitBackgroundCurrent,
            theme.searchHitForeground,
          ],
          [
            own.searchHitBackground,
            own.searchHitBackgroundCurrent,
            own.searchHitForeground,
          ],
          reason: '$brightness',
        );
      }
    }
  });

  test('a brightness has one theme, the same every time it is asked', () {
    // TerminalView tells the program of a scheme change whenever its theme is
    // another object (F4), so a theme built anew on every build would tell it
    // on every build.
    for (final brightness in Brightness.values) {
      expect(
        identical(consoleTheme(brightness), consoleTheme(brightness)),
        isTrue,
      );
    }
    expect(
      identical(consoleTheme(Brightness.light), consoleTheme(Brightness.dark)),
      isFalse,
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('a console with no view answers colour questions as its view '
        'would, $brightness', (tester) async {
      final theme = consoleTheme(brightness);
      final heard = <String>[];
      final viewed = Terminal(onOutput: heard.add);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TerminalView(viewed, theme: theme),
        ),
      );
      final answered = <String>[];
      final unviewed = Terminal(
        onOutput: answered.add,
        onColorQuery: (code, index) => consoleColorQuery(theme, code, index),
        onColorSchemeQuery: () => consoleColorScheme(brightness),
      );

      for (final question in [..._questions, '\x1b[?996n']) {
        viewed.write(question);
        unviewed.write(question);
      }

      expect(answered, hasLength(_questions.length + 1));
      expect(answered, heard);
    });
  }

  test('a colour it has no answer for is not answered', () {
    final theme = consoleTheme(Brightness.light);

    expect(consoleColorQuery(theme, 4, 256), isNull);
    expect(consoleColorQuery(theme, 4, null), isNull);
    expect(consoleColorQuery(theme, 5, 0), isNull);
    expect(consoleColorQuery(theme, 20, null), isNull);
  });
}
