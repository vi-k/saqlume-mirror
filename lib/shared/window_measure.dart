import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/model/window_values.dart';
import 'scrolled_rows.dart';

/// How large the words and signs of the window are drawn and how much air
/// stands between its rows (task 565): from the owner's font size and
/// density. At 13 points and the usual density every number is the one the
/// code names.
@immutable
final class WindowMeasure {
  const WindowMeasure({
    this.scale = 1,
    this.density = WindowDensity.byDefault,
    this.system,
  });

  /// The owner's font size against the 13 points the window is drawn for.
  final double scale;
  final WindowDensity density;

  /// The scale the computer sets for text, under the window's; null with no
  /// [WindowMeasured] above.
  final TextScaler? system;

  static WindowMeasure of(BuildContext context) =>
      _MeasureScope.of(context)?.measure ?? const WindowMeasure();

  /// [points] of the window's own drawing, such as the height of a line or
  /// the side of a sign, at the owner's font size: whole, so that no line
  /// falls between two pixels.
  double call(double points) =>
      scale == 1 ? points : (points * scale).roundToDouble();

  /// The air of a row over its words and under them. The roomy one is on
  /// both sides: all of it under them, the frame of the row chosen stood
  /// against their top.
  double get rowAirAbove => density == WindowDensity.roomy ? 2 : 0;
  double get rowAirBelow => _by(0, 2, 4);

  /// How far the frame of the row chosen stops short of the row's bottom:
  /// with no air under the words it would touch their tails.
  double get hereLift => density == WindowDensity.tight ? 0 : 1;

  /// The room between two groups of rows, its line within.
  double get groupGap => _by(5, 9, 13);

  /// The room [points] between two blocks or sections.
  double gap(double points) => (points * _by(0.5, 1, 1.7)).roundToDouble();

  /// How tall a line of the lists of the settings and of a project's page is.
  double get listLine => call(_by(28, 36, 44));

  /// The inner room [points] of the cards of the pages.
  double card(double points) => (points * _by(0.7, 1, 1.3)).roundToDouble();

  double _by(double tight, double usual, double roomy) => switch (density) {
    WindowDensity.tight => tight,
    WindowDensity.usual => usual,
    WindowDensity.roomy => roomy,
  };

  @override
  bool operator ==(Object other) =>
      other is WindowMeasure &&
      other.scale == scale &&
      other.density == density &&
      other.system == system;

  @override
  int get hashCode => Object.hash(scale, density, system);
}

class _MeasureScope extends InheritedWidget {
  const _MeasureScope({
    required this.measure,
    this.around,
    required super.child,
  });

  final WindowMeasure measure;

  /// Of contents, what stands around them: the window's own measure and the
  /// scale of its text.
  final (WindowMeasure, TextScaler)? around;

  static _MeasureScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MeasureScope>();

  @override
  bool updateShouldNotify(_MeasureScope old) =>
      old.measure != measure || old.around != around;
}

/// [child] drawn by the font size and density of [values]: the whole window,
/// with all that opens over it.
class WindowMeasured extends StatefulWidget {
  const WindowMeasured({super.key, required this.values, required this.child});

  final WindowValues values;
  final Widget child;

  @override
  State<WindowMeasured> createState() => _WindowMeasuredState();
}

class _WindowMeasuredState extends State<WindowMeasured> {
  /// The rows are of another height with the next frame: every list goes on
  /// from the row it stood at.
  @override
  void didUpdateWidget(WindowMeasured old) {
    super.didUpdateWidget(old);
    const number = WindowNumber.fontSize;
    if (old.values[number] == widget.values[number] &&
        old.values.density == widget.values.density) {
      return;
    }
    final places = ScrolledRows.under(
      context as Element,
      // The contents are drawn as before, and follow their own end.
      skips: (widget) => widget is _MeasureScope && widget.around != null,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => places.putBack());
  }

  @override
  Widget build(BuildContext context) {
    const number = WindowNumber.fontSize;
    final WindowMeasured(:values, :child) = widget;
    final size = values[number];
    final media = MediaQuery.of(context);
    final theme = Theme.of(context);
    final scale = size / number.byDefault;
    final plain = size == number.byDefault;
    final measure = WindowMeasure(
      scale: scale,
      density: values.density,
      system: media.textScaler,
    );
    return _MeasureScope(
      measure: measure,
      child: MediaQuery(
        data: plain
            ? media
            : media.copyWith(
                textScaler: _WindowScaler(media.textScaler, scale),
              ),
        // In the theme rather than in an IconTheme here: a Theme below would
        // put its own over it.
        child: Theme(
          data: theme.copyWith(
            iconTheme: plain
                ? null
                : theme.iconTheme.copyWith(applyTextScaling: true),
            listTileTheme: theme.listTileTheme.minTileHeight == null
                ? null
                : theme.listTileTheme.copyWith(minTileHeight: measure.listLine),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// [theme], one put under [WindowMeasured] in the place of its own, with the
/// icons growing by the window's font size as they do around it.
ThemeData measuredTheme(BuildContext context, ThemeData theme) {
  final scales = Theme.of(context).iconTheme.applyTextScaling;
  if (scales == theme.iconTheme.applyTextScaling) return theme;
  return theme.copyWith(
    iconTheme: theme.iconTheme.copyWith(applyTextScaling: scales),
  );
}

/// [child] as large as the computer has text, whatever the window's font size
/// and density: the console, the Conversation, the pages of tasks and
/// Markdown, which go by the console's font. A dialog over them is the
/// window's again, and a menu, which stands where its button does, is so by
/// [WindowSized].
class ContentMeasured extends StatelessWidget {
  const ContentMeasured({super.key, this.contents = true, required this.child});

  /// Whether [child] is of the contents now: the centre shows a page of the
  /// window's own where a console stood, at one place in the tree.
  final bool contents;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = _MeasureScope.of(context);
    final measure = scope?.measure ?? const WindowMeasure();
    final media = MediaQuery.of(context);
    final system = contents ? measure.system : null;
    return _MeasureScope(
      measure: contents ? WindowMeasure(system: measure.system) : measure,
      around: contents
          ? scope?.around ?? (measure, media.textScaler)
          : scope?.around,
      child: MediaQuery(
        data: system == null ? media : media.copyWith(textScaler: system),
        child: child,
      ),
    );
  }
}

/// [child], an item of a menu opened from [ContentMeasured], in the window's
/// font size and density. Anywhere else it is as it is.
class WindowSized extends StatelessWidget {
  const WindowSized({super.key, required this.child});

  /// [items] of one menu, each of the window's size.
  static List<Widget> all(List<Widget> items) => [
    for (final item in items) WindowSized(child: item),
  ];

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final around = _MeasureScope.of(context)?.around;
    if (around == null) return child;
    final (measure, scaler) = around;
    return _MeasureScope(
      measure: measure,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: scaler),
        child: child,
      ),
    );
  }
}

/// The computer's scale of text over the window's own. The smallest words of
/// the window, ten points and under, are not drawn smaller, and none that was
/// larger goes under ten.
final class _WindowScaler extends TextScaler {
  const _WindowScaler(this.system, this.scaling);

  final TextScaler system;
  final double scaling;

  static const _least = 10.0;

  @override
  double scale(double fontSize) =>
      system.scale(math.max(fontSize * scaling, math.min(fontSize, _least)));

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => system.textScaleFactor * scaling;

  @override
  bool operator ==(Object other) =>
      other is _WindowScaler &&
      other.system == system &&
      other.scaling == scaling;

  @override
  int get hashCode => Object.hash(system, scaling);
}
