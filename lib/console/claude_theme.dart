import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'console_palette.dart';

/// Saqlume's theme of Claude Code for one brightness: the colours the
/// sessions it starts are drawn in, and the ones History and the summary
/// field take from them, so that the two never part.
///
/// A theme of Claude Code (2.1.323) is a file `<config>/themes/<slug>.json`
/// with a `name`, a `base` and `overrides`, chosen as `custom:<slug>`. Saqlume
/// has one, [claudeThemeSlug], which [ClaudeThemeKeeper] rewrites in the
/// window's brightness: a session watches its theme's file and draws itself
/// anew a moment after it changes, its base too (measured 2026-11-13). The
/// base is the colour-blind one (the owner's choice of 2026-11-13): its
/// code and paths ([code]) are in a blue an override does not reach. What
/// the window shows the same way the theme sets it:
///
/// - `text`, the prompt and the bullet of an answer: the console's
///   foreground, the colour of the answer's own words;
/// - `inactive`, the grey lines ([inactive]): the quiet text of History and
///   the summary too, `rgb(110,110,110)` on the dark (the owner's word of
///   2026-11-13) and the base's own on the light;
/// - `userMessageBackground`, the ground of a prompt: [promptGround];
/// - `selectionBg`: the console's selection.
final class ClaudeTheme {
  const ClaudeTheme._(
    this.brightness, {
    required this.base,
    required this.inactive,
    required this.code,
  });

  final Brightness brightness;

  /// Claude Code's theme this one builds on.
  final String base;

  /// The grey of what is quiet: `inactive`.
  final Color inactive;

  /// The blue [base] draws code and paths in, which the theme cannot change.
  final Color code;

  /// The colour of a link: the terminal's own blue, as Claude Code draws a
  /// link (2.1.323, `lw`): chalk's `blue` under a base named `light…`,
  /// `blueBright` under any other, with no line under it — a custom theme
  /// is named by its base there. In the console the sixteen colours are
  /// [consoleTheme]'s.
  Color get link {
    final console = consoleTheme(brightness);
    return base.startsWith('light') ? console.blue : console.brightBlue;
  }

  /// The keys the theme sets over [base], each to the colour the window
  /// draws the same thing in.
  Map<String, Color> get overrides {
    final console = consoleTheme(brightness);
    return {
      'text': console.foreground,
      'inactive': inactive,
      'userMessageBackground': promptGround(brightness),
      'selectionBg': console.selection,
    };
  }

  /// The file's words, ending in a line break.
  String get json =>
      '${const JsonEncoder.withIndent('  ').convert({
        'name': 'Saqlume',
        'base': base,
        'overrides': {for (final MapEntry(:key, :value) in overrides.entries) key: claudeColour(value)},
      })}\n';
}

const _dark = ClaudeTheme._(
  Brightness.dark,
  base: 'dark-daltonized',
  inactive: Color.fromARGB(255, 110, 110, 110),
  code: Color.fromARGB(255, 153, 204, 255),
);

const _light = ClaudeTheme._(
  Brightness.light,
  base: 'light-daltonized',
  inactive: Color.fromARGB(255, 102, 102, 102),
  code: Color.fromARGB(255, 51, 102, 255),
);

/// Saqlume's theme of Claude Code for [brightness].
ClaudeTheme claudeTheme(Brightness brightness) => switch (brightness) {
  Brightness.dark => _dark,
  Brightness.light => _light,
};

/// [colour] as a theme of Claude Code writes one: `rgb(r,g,b)`, its alpha
/// left out.
String claudeColour(Color colour) {
  int channel(double value) => (value * 255).round();
  return 'rgb(${channel(colour.r)},${channel(colour.g)},${channel(colour.b)})';
}

/// Claude Code's configuration folder for [environment]: its
/// `CLAUDE_CONFIG_DIR` when that is a path, `<home>/.claude` otherwise.
String claudeConfigDir(
  Map<String, String> environment, {
  required String home,
}) {
  final set = environment['CLAUDE_CONFIG_DIR'];
  return set != null && set.startsWith('/') ? set : '$home/.claude';
}

/// The name of Saqlume's theme file without `.json`, one for both
/// brightnesses.
const claudeThemeSlug = 'saqlume';

/// What `theme` of Claude Code's settings says to choose Saqlume's theme.
const claudeThemeSelector = 'custom:$claudeThemeSlug';

/// Where Saqlume's theme lies under Claude Code's [configDir].
String claudeThemePath(String configDir) =>
    '$configDir/themes/$claudeThemeSlug.json';

/// Puts [brightness]'s theme into [claudeThemePath], the folder made when
/// missing, and says whether the file holds its words now. A file that
/// already does is left untouched; another is written beside itself and
/// renamed over, so Claude Code never reads half of one. At once, not in the
/// background: a small file, and two writes never cross. What fails is
/// [note]d, and nothing is thrown.
bool writeClaudeTheme(
  String configDir,
  Brightness brightness, {
  required void Function(String line) note,
}) {
  try {
    final file = File(claudeThemePath(configDir));
    final words = claudeTheme(brightness).json;
    if (file.existsSync() && file.readAsStringSync() == words) return true;
    file.parent.createSync(recursive: true);
    File('${file.path}.saqlume-$pid')
      ..writeAsStringSync(words, flush: true)
      ..renameSync(file.path);
    return true;
  } on Exception catch (error) {
    note('console: Claude Code theme not written in $configDir: $error');
    return false;
  }
}

/// Keeps Saqlume's theme of Claude Code in the window's brightness, so that
/// the sessions wearing it turn light and dark with the window (the owner's
/// word of 2026-11-13: «Пусть идущие сессии меняют тему вместе с окном»).
///
/// A launch puts the file in place ([install]); after that every change of
/// the brightness rewrites it ([follow]): the window's own setting, which
/// the app tells it of, and the system's, which it hears itself while it is
/// [observe]d. Before any launch it writes nothing: a user who never started
/// a session from the window gets no file.
final class ClaudeThemeKeeper with WidgetsBindingObserver {
  ClaudeThemeKeeper({
    required this.configDir,
    required this.brightness,
    required this.note,
  });

  /// Claude Code's configuration folder: [claudeConfigDir].
  final String configDir;

  /// The brightness the window is painted in now.
  final Brightness Function() brightness;

  final void Function(String line) note;

  /// The brightness the file was last written in by this keeper.
  Brightness? _written;

  /// Before a launch: the file in [shown], the window's brightness, and the
  /// theme the session is to ask for; null, the user's own theme, when the
  /// file could not be written.
  String? install(Brightness shown) {
    if (!writeClaudeTheme(configDir, shown, note: note)) return null;
    _written = shown;
    return claudeThemeSelector;
  }

  /// The window's brightness may have changed: the file a launch put in
  /// place is written in it, and a file that is not there stays away.
  void follow() {
    final now = brightness();
    if (now == _written) return;
    if (!File(claudeThemePath(configDir)).existsSync()) return;
    if (writeClaudeTheme(configDir, now, note: note)) _written = now;
  }

  /// Hears the system's brightness from now on, for a window that follows
  /// it.
  void observe() => WidgetsBinding.instance.addObserver(this);

  @override
  void didChangePlatformBrightness() => follow();
}

/// Where Saqlume keeps its themes of Claude Code, for removing saqlume: the
/// removal dialog names [present], and the removal takes them away (the
/// owner's word of 2026-11-13: «Сделай, чтобы удаление Saqlume убирало её
/// темы»). The user's own themes beside them stay.
final class ClaudeThemeShelf {
  const ClaudeThemeShelf(this.configDir, {required this.home});

  /// Claude Code's configuration folder: [claudeConfigDir].
  final String configDir;

  /// The owner's home, which [shown] writes as `~`.
  final String home;

  /// The file of Saqlume's theme, when it is on the disk now.
  List<String> get present => [
    if (File(claudeThemePath(configDir)).existsSync())
      claudeThemePath(configDir),
  ];

  /// [path] as the dialog writes it: under `~` when it is in [home].
  String shown(String path) => home.isNotEmpty && path.startsWith('$home/')
      ? '~${path.substring(home.length)}'
      : path;

  /// Takes [present] away and says the files still there. At once, not in
  /// the background: a small file, and the removal waits for it.
  List<String> remove() {
    final left = <String>[];
    for (final path in present) {
      try {
        File(path).deleteSync();
      } on FileSystemException {
        left.add(path);
      }
    }
    return left;
  }
}
