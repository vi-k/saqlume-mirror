import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../console/console_palette.dart';
import '../core/model/helper_numbers.dart';
import '../core/model/settings.dart';
import '../core/model/window_values.dart';
import '../l10n/app_localizations.dart';
import '../shared/button_shape.dart';
import '../shared/saqlume_rule.dart';
import '../shared/window_measure.dart';
import 'app_controller.dart';
import 'localization_delegates.dart';

/// A [MaterialApp] that speaks the language the owner chose, whatever it shows.
///
/// Written once and used by both windows. The panel and the compact panel differ
/// only in what they put inside; the part that watches the language for a change,
/// and the care that takes, is the same knowledge and lives here.
class LocalizedApp extends StatefulWidget {
  const LocalizedApp({
    super.key,
    required this.controller,
    required this.home,
    this.initialTheme,
    this.theme,
    this.darkTheme,
    this.values,
  });

  final AppController controller;

  /// The window's numbers and shortcuts, over all it shows; none, the
  /// defaults.
  final ValueListenable<WindowValues>? values;
  final Widget home;

  /// Optional window-specific sizing over the shared colour schemes.
  final ThemeData? theme;
  final ThemeData? darkTheme;

  /// What to paint in until the helper has said which theme the owner chose —
  /// nothing when there is no such memory, and then the machine's theme stands
  /// in. Both windows have one, and it is the same one: the host writes down
  /// what the panel settled on, and either window opening bright and turning
  /// dark a moment later is a flash at every launch.
  final AppTheme? initialTheme;

  @override
  State<LocalizedApp> createState() => _LocalizedAppState();
}

class _LocalizedAppState extends State<LocalizedApp> {
  late Locale _locale = widget.controller.resolvedLocale;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  late AppTheme _theme = _shownTheme;
  late Map<String, int>? _numbers = widget.controller.snapshot?.helperNumbers;

  /// The theme on screen: the owner's setting once the helper has said it, and
  /// until then whatever this window was told to open in.
  AppTheme get _shownTheme {
    final remembered = widget.initialTheme;
    if (remembered != null && widget.controller.snapshot == null) {
      return remembered;
    }
    return widget.controller.settings.theme;
  }

  /// Only the language, the theme and the numbers in the words rebuild this. The controller notifies on
  /// every snapshot — five seconds apart — and rebuilding the whole application
  /// for a changed memory reading would throw away the tree the pages below are
  /// already rebuilding for themselves.
  void _onChanged() {
    final next = widget.controller.resolvedLocale;
    final nextTheme = _shownTheme;
    final nextNumbers = widget.controller.snapshot?.helperNumbers ?? _numbers;
    if (next == _locale &&
        nextTheme == _theme &&
        mapEquals(nextNumbers, _numbers)) {
      return;
    }
    // A page below can notify while it is being built, and an ancestor cannot be
    // marked dirty during a descendant's build. The language cannot change under
    // a build that is already running, so it is taken on the next frame.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _locale = next;
            _theme = nextTheme;
            _numbers = nextNumbers;
          });
        }
      });
      return;
    }
    setState(() {
      _locale = next;
      _theme = nextTheme;
      _numbers = nextNumbers;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'saqlume',
      debugShowCheckedModeBanner: false,
      theme: widget.theme ?? saqlumeTheme,
      darkTheme: widget.darkTheme ?? saqlumeDarkTheme,
      themeMode: switch (_shownTheme) {
        AppTheme.system => ThemeMode.system,
        AppTheme.light => ThemeMode.light,
        AppTheme.dark => ThemeMode.dark,
      },
      locale: _locale,
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => _valued(
        HelperNumbers(said: _numbers, child: child ?? const SizedBox()),
      ),
      home: widget.home,
    );
  }

  /// [child] under the window's values, itself not built anew with them.
  Widget _valued(Widget child) => ValueListenableBuilder(
    valueListenable: _values,
    builder: (context, values, child) => WindowValuesScope(
      values: values,
      child: WindowMeasured(
        values: values,
        child: TooltipTheme(
          data: TooltipTheme.of(context)
              .copyWith(waitDuration: values.time(WindowNumber.tipWait)),
          child: child!,
        ),
      ),
    ),
    child: child,
  );

  late final ValueListenable<WindowValues> _values =
      widget.values ?? ValueNotifier(const WindowValues());
}

/// The two themes.
///
/// Which of them is used is the owner's setting, not the machine's mood: the
/// dashboard is judged against golden images, and a theme that followed the
/// machine would make those images say more about the machine than about the
/// code. The images pin the light one and say so.
final ThemeData saqlumeTheme = _theme(_lightScheme);
final ThemeData saqlumeDarkTheme = _theme(_darkScheme);

ThemeData _theme(ColorScheme scheme) => ThemeData(
  colorScheme: scheme,
  visualDensity: VisualDensity.standard,
  // One rule for the whole window: a Divider that names no colour of its
  // own is the rule of the panel's menus, so a new menu cannot come with a
  // grey line of its own. The owner on 2026-11-30: «разделительную полосу в
  // меню файла не видно. обычно она у нас другого цвета. чтобы такое не
  // повторялось, сделай это единым решением для всего приложения».
  dividerTheme: DividerThemeData(
    color: saqlumeRule(scheme),
    thickness: 1,
    space: 9,
  ),
  textSelectionTheme: saqlumeTextSelection(scheme.brightness),
  // One shape for every button, as one rule for every Divider: [buttonShape].
  iconButtonTheme: IconButtonThemeData(style: _shaped),
  textButtonTheme: TextButtonThemeData(style: _shaped),
  filledButtonTheme: FilledButtonThemeData(style: _shaped),
  outlinedButtonTheme: OutlinedButtonThemeData(style: _shaped),
  elevatedButtonTheme: ElevatedButtonThemeData(style: _shaped),
  segmentedButtonTheme: SegmentedButtonThemeData(style: _shaped),
);

final ButtonStyle _shaped = ButtonStyle(
  shape: WidgetStatePropertyAll(buttonShape),
);

/// One selection for the whole window, the console's: every field and every
/// text that can be selected marks it in the colour the console, the
/// conversation and the Markdown grid select in. The owner on 2026-12-01,
/// task 50: «цвет выделения везде во всём приложении сделай одинаковым -
/// цвет как в консоли, беседе».
///
/// The cursor of a field in the window's own font keeps its shape, a thin
/// blinking line, in white: «в обычных немоноширинных полях форму оставь как
/// есть, но цвет сделай белый». White does not show on the light theme's
/// white fields, so there it is the light console's cursor, as the owner
/// agreed on 2026-12-02. A field on the console's grid draws the console's
/// own cursor instead (`ConsoleCaret`).
TextSelectionThemeData saqlumeTextSelection(Brightness brightness) =>
    TextSelectionThemeData(
      selectionColor: consoleTheme(brightness).selection,
      cursorColor: brightness == Brightness.dark
          ? const Color(0xFFFFFFFF)
          : consoleTheme(Brightness.light).cursor,
    );

/// The seed the light theme is grown from, and the hue saqlume is recognised by.
const _seed = Color(0xFF2F6F4E);

final ColorScheme _lightScheme = ColorScheme.fromSeed(seedColor: _seed);

/// The dark theme is written out rather than grown from the seed.
///
/// A seeded dark scheme is a *night* scheme: it puts the surface almost at black
/// and desaturates every accent, so the whole window reads as switched off. The
/// owner asked for what a modern terminal looks like instead — grey rather than
/// black, and accents that are actually coloured.
///
/// The numbers below are read off his own terminal rather than guessed at:
/// `#1E1E1E` for the ground, `#2D2D2D` for what is raised off it, white for
/// text and `#999999` for the second line of it, and for accents its blue
/// `#3F8FF7`, its yellow `#F7CE46` and its red. The green is saqlume's own hue
/// rather than the terminal's, brightened until it carries on grey: it is what
/// «calm» is drawn in on both charts.
final ColorScheme _darkScheme =
    ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.dark,
    ).copyWith(
      // The greys, from the ground up. Neutral on purpose: a tinted dark
      // surface is what makes a window look like a theme rather than like a
      // window.
      surface: const Color(0xFF1E1E1E),
      onSurface: const Color(0xFFF1F1F1),
      onSurfaceVariant: const Color(0xFF9A9A9A),
      surfaceContainerLowest: const Color(0xFF171717),
      surfaceContainerLow: const Color(0xFF242424),
      surfaceContainer: const Color(0xFF2A2A2A),
      surfaceContainerHigh: const Color(0xFF2F2F2F),
      surfaceContainerHighest: const Color(0xFF363636),
      surfaceDim: const Color(0xFF171717),
      surfaceBright: const Color(0xFF2D2D2D),
      outline: const Color(0xFF6E6E6E),
      outlineVariant: const Color(0xFF3A3A3A),
      // saqlume's green, bright enough to be a colour on grey.
      primary: const Color(0xFF3FC57E),
      onPrimary: const Color(0xFF00301C),
      primaryContainer: const Color(0xFF12513A),
      onPrimaryContainer: const Color(0xFF9FEFC4),
      // The terminal's own blue, which is what a selection looks like there.
      secondary: const Color(0xFF3F8FF7),
      onSecondary: const Color(0xFF00214A),
      secondaryContainer: const Color(0xFF1B3A63),
      onSecondaryContainer: const Color(0xFFCFE3FD),
      // Amber: an agent waiting for the owner is drawn in this, and it has
      // to be seen out of the corner of an eye.
      tertiary: const Color(0xFFF7CE46),
      onTertiary: const Color(0xFF3A2E00),
      tertiaryContainer: const Color(0xFF4A3C0A),
      onTertiaryContainer: const Color(0xFFFFE9A3),
      // Not the pale pink a seeded dark scheme gives: the owner read that as
      // no colour at all, and it is what a kill button and a critical
      // incident are drawn in.
      error: const Color(0xFFFF6156),
      onError: const Color(0xFF3F0A05),
      errorContainer: const Color(0xFF5C1A14),
      onErrorContainer: const Color(0xFFFFD6D1),
    );
