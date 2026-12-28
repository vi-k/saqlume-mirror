import 'package:flutter/widgets.dart';
import 'package:xterm2/xterm.dart';

import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;

/// xterm2's own style at 13 points, the size the owner read in the probe and
/// kept: until the owner has another (`WindowNumber.consoleFontSize`).
const TerminalStyle consoleTextStyle = TerminalStyle(fontSize: 13);

/// The console's style in [font], the family the owner chose in Settings,
/// ahead of xterm2's own fonts, which stay behind it for what it lacks, and
/// in [weight], one of 100 to 900, bold in [bold]; the default family,
/// regular for no weight, and bold three steps over it for no bold; [size]
/// points, the settings file's (task 564).
TerminalStyle consoleTextStyleFor(
  String? font, {
  int? weight,
  int? bold,
  int? size,
}) =>
    consoleTextStyle.copyWith(
      fontSize: size?.toDouble(),
      fontFamily: font,
      fontWeight: weight == null ? null : FontWeight.values[weight ~/ 100 - 1],
      boldFontWeight: bold == null ? null : FontWeight.values[bold ~/ 100 - 1],
    );

/// The window theme's main colour (`colorScheme.primary` of `saqlumeTheme`
/// and `saqlumeDarkTheme`), written out: the colour of the markdown grid's
/// headings. Bold has no colour of its own, in the consoles or the grid (the
/// owner's word of 2026-11-11: «убери зеленый у жирного»).
Color consoleAccent(Brightness brightness) => switch (brightness) {
  Brightness.light => const Color(0xFF276A49),
  Brightness.dark => const Color(0xFF3FC57E),
};

/// The ground of the owner's words, Claude Code's own
/// (`userMessageBackground` of its dark and light themes).
Color promptGround(Brightness brightness) => switch (brightness) {
  Brightness.dark => const Color.fromARGB(255, 55, 55, 55),
  Brightness.light => const Color.fromARGB(255, 240, 240, 240),
};

/// The side panels' ground (`colorScheme.surface` of the window theme),
/// which the console's neighbours wear over and under it: the History
/// drawer, «фон истории сделай как у панелей» (the owner, 2026-11-12), and
/// the summary field, «цвет фона сводки - как у панелей» (2026-11-13).
Color panelGround(Brightness brightness) =>
    (brightness == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme)
        .colorScheme
        .surface;

/// The console's colours: the editor of VS Code's «2026 Dark» and «2026
/// Light» themes (`editor.foreground` and `editor.background` of
/// `theme-defaults/themes/2026-*.json`, VS Code 1.145), where the owner reads
/// Claude, with VS Code's own sixteen colours for each, which those themes
/// leave as they are. The selection is Claude Code's (2.1.322,
/// `selectionBg`), so that the cells of a table chosen, the terminal's own
/// selection and the Markdown grid's are the colour Claude Code selects in:
/// TODO.md, the owner's, «сделай цвет выделения таблиц таким же, как цвет
/// выделения в консоли». The owner's word of
/// 2026-11-11: white on `#171717` was too sharp to read, and VS Code's ground
/// is darker than its terminal's `#191A1B`. The search colours are xterm2's.
///
/// One constant per brightness, never a theme built anew: TerminalView tells
/// the program of a scheme change whenever its theme is another object.
TerminalTheme consoleTheme(Brightness brightness) => switch (brightness) {
  Brightness.light => _light,
  Brightness.dark => _dark,
};

// The sixteen are written out: VS Code keeps them in its code, not in the
// theme's file (`terminal.ansi*` defaults of its colour registry).
const _light = TerminalTheme(
  cursor: Color(0xFF202020),
  selection: Color(0xFFB4D5FF),
  foreground: Color(0xFF202020),
  background: Color(0xFFFFFFFF),
  black: Color(0xFF000000),
  red: Color(0xFFCD3131),
  green: Color(0xFF107C10),
  yellow: Color(0xFF949800),
  blue: Color(0xFF0451A5),
  magenta: Color(0xFFBC05BC),
  cyan: Color(0xFF0598BC),
  white: Color(0xFF555555),
  brightBlack: Color(0xFF666666),
  brightRed: Color(0xFFF14C4C),
  brightGreen: Color(0xFF14CE14),
  brightYellow: Color(0xFFB5BA00),
  brightBlue: Color(0xFF3B8EEA),
  brightMagenta: Color(0xFFD670D6),
  brightCyan: Color(0xFF29B8DB),
  brightWhite: Color(0xFFA5A5A5),
  searchHitBackground: Color(0XFFFFFF2B),
  searchHitBackgroundCurrent: Color(0XFF31FF26),
  searchHitForeground: Color(0XFF000000),
);

const _dark = TerminalTheme(
  cursor: Color(0xFFBBBEBF),
  selection: Color(0xFF264F78),
  foreground: Color(0xFFBBBEBF),
  background: Color(0xFF121314),
  black: Color(0xFF000000),
  red: Color(0xFFCD3131),
  green: Color(0xFF0DBC79),
  yellow: Color(0xFFE5E510),
  blue: Color(0xFF2472C8),
  magenta: Color(0xFFBC3FBC),
  cyan: Color(0xFF11A8CD),
  white: Color(0xFFE5E5E5),
  brightBlack: Color(0xFF666666),
  brightRed: Color(0xFFF14C4C),
  brightGreen: Color(0xFF23D18B),
  brightYellow: Color(0xFFF5F543),
  brightBlue: Color(0xFF3B8EEA),
  brightMagenta: Color(0xFFD670D6),
  brightCyan: Color(0xFF29B8DB),
  brightWhite: Color(0xFFE5E5E5),
  searchHitBackground: Color(0XFFFFFF2B),
  searchHitBackgroundCurrent: Color(0XFF31FF26),
  searchHitForeground: Color(0XFF000000),
);

/// The bottom terminal's colours: the console's on a ground darker than the
/// console's, so the project's shell reads as a part of the window of its
/// own — VS Code's panel (`panel.background`) in the light, a step under the
/// editor's `#121314` in the dark, where VS Code's panel is lighter. One
/// constant per brightness, as [consoleTheme].
TerminalTheme bottomTheme(Brightness brightness) => switch (brightness) {
  Brightness.light => _bottomLight,
  Brightness.dark => _bottomDark,
};

const _bottomLight = TerminalTheme(
  cursor: Color(0xFF202020),
  selection: Color(0xFFB4D5FF),
  foreground: Color(0xFF202020),
  background: Color(0xFFFAFAFD),
  black: Color(0xFF000000),
  red: Color(0xFFCD3131),
  green: Color(0xFF107C10),
  yellow: Color(0xFF949800),
  blue: Color(0xFF0451A5),
  magenta: Color(0xFFBC05BC),
  cyan: Color(0xFF0598BC),
  white: Color(0xFF555555),
  brightBlack: Color(0xFF666666),
  brightRed: Color(0xFFF14C4C),
  brightGreen: Color(0xFF14CE14),
  brightYellow: Color(0xFFB5BA00),
  brightBlue: Color(0xFF3B8EEA),
  brightMagenta: Color(0xFFD670D6),
  brightCyan: Color(0xFF29B8DB),
  brightWhite: Color(0xFFA5A5A5),
  searchHitBackground: Color(0XFFFFFF2B),
  searchHitBackgroundCurrent: Color(0XFF31FF26),
  searchHitForeground: Color(0XFF000000),
);

const _bottomDark = TerminalTheme(
  cursor: Color(0xFFBBBEBF),
  selection: Color(0xFF264F78),
  foreground: Color(0xFFBBBEBF),
  background: Color(0xFF0B0C0D),
  black: Color(0xFF000000),
  red: Color(0xFFCD3131),
  green: Color(0xFF0DBC79),
  yellow: Color(0xFFE5E510),
  blue: Color(0xFF2472C8),
  magenta: Color(0xFFBC3FBC),
  cyan: Color(0xFF11A8CD),
  white: Color(0xFFE5E5E5),
  brightBlack: Color(0xFF666666),
  brightRed: Color(0xFFF14C4C),
  brightGreen: Color(0xFF23D18B),
  brightYellow: Color(0xFFF5F543),
  brightBlue: Color(0xFF3B8EEA),
  brightMagenta: Color(0xFFD670D6),
  brightCyan: Color(0xFF29B8DB),
  brightWhite: Color(0xFFE5E5E5),
  searchHitBackground: Color(0XFFFFFF2B),
  searchHitBackgroundCurrent: Color(0XFF31FF26),
  searchHitForeground: Color(0XFF000000),
);

/// The strip over the bottom terminal: its fill, the line above it and its
/// words.
typedef BottomStripColours = ({Color fill, Color above, Color words});

BottomStripColours bottomStripColours(Brightness brightness) =>
    switch (brightness) {
      Brightness.light => (
        fill: const Color(0xFFE6E6E8),
        above: const Color(0xFFCFCFD2),
        words: const Color(0xFF555555),
      ),
      Brightness.dark => (
        fill: const Color(0xFF2A2A2A),
        above: const Color(0xFF3A3A3A),
        words: const Color(0xFFBBBBBB),
      ),
    };

/// The answer to a colour query — OSC 4 for the palette, 10–19 for the
/// dynamic colours — from [theme], as 24-bit RGB; null for one it has no
/// colour for.
///
/// The console answers these itself rather than leaving them to
/// TerminalView, which answers only while it is on screen: a console started
/// hidden has no view, and Claude Code asks for the ground as it starts. The
/// answers are the view's own.
int? consoleColorQuery(TerminalTheme theme, int code, int? index) {
  if (code == 4) {
    if (index == null || index < 0 || index > 255) return null;
    return consolePaletteColour(theme, index);
  }
  final colour = switch (code) {
    10 || 13 || 15 || 19 => theme.foreground,
    11 || 14 || 16 => theme.background,
    12 || 18 => theme.cursor,
    17 => theme.selection,
    _ => null,
  };
  if (colour == null) return null;
  return colour.toARGB32() & 0xFFFFFF;
}

/// Colour [index] of xterm's 256, as 24-bit RGB: the theme's sixteen, the
/// 6×6×6 cube and the 24 greys, as xterm2's palette builds them.
int consolePaletteColour(TerminalTheme theme, int index) {
  if (index < 16) {
    final colour = [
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
    ][index];
    return colour.toARGB32() & 0xFFFFFF;
  }
  if (index < 232) {
    int level(int step) => step == 0 ? 0 : 55 + 40 * step;
    final cube = index - 16;
    return level(cube ~/ 36) << 16 |
        level(cube ~/ 6 % 6) << 8 |
        level(cube % 6);
  }
  final grey = 8 + 10 * (index - 232);
  return grey << 16 | grey << 8 | grey;
}

/// The answer to `CSI ?996n`, and what TerminalView reports on a theme change
/// to a program that asked with `?2031h`.
TerminalColorScheme consoleColorScheme(Brightness brightness) =>
    switch (brightness) {
      Brightness.light => TerminalColorScheme.light,
      Brightness.dark => TerminalColorScheme.dark,
    };
