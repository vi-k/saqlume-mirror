import 'package:material_ui/material_ui.dart';

import '../app/localized_app.dart';
import '../shared/button_shape.dart';

/// Desktop controls share the panel's colours, with their own type and spacing.
final dashboardLightTheme = _desktopTheme(saqlumeTheme);
final dashboardDarkTheme = _desktopTheme(saqlumeDarkTheme);

ThemeData _desktopTheme(ThemeData base) {
  final text = base.textTheme.copyWith(
    headlineSmall: base.textTheme.headlineSmall?.copyWith(
      fontSize: 18,
      height: 1.25,
      fontWeight: FontWeight.w600,
    ),
    titleLarge: base.textTheme.titleLarge?.copyWith(fontSize: 16, height: 1.3),
    titleMedium: base.textTheme.titleMedium?.copyWith(
      fontSize: 14,
      height: 1.3,
      fontWeight: FontWeight.w600,
    ),
    titleSmall: base.textTheme.titleSmall?.copyWith(fontSize: 13, height: 1.3),
    bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: 13, height: 1.35),
    bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 13, height: 1.35),
    bodySmall: base.textTheme.bodySmall?.copyWith(fontSize: 12, height: 1.3),
    labelLarge: base.textTheme.labelLarge?.copyWith(fontSize: 12, height: 1.25),
    labelMedium: base.textTheme.labelMedium?.copyWith(fontSize: 11),
    labelSmall: base.textTheme.labelSmall?.copyWith(fontSize: 10),
  );
  final button = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(48, 30)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    textStyle: WidgetStatePropertyAll(text.labelLarge),
    shape: WidgetStatePropertyAll(buttonShape),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  return base.copyWith(
    textTheme: text,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    iconTheme: base.iconTheme.copyWith(size: 18),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button),
    textButtonTheme: TextButtonThemeData(style: button),
    elevatedButtonTheme: ElevatedButtonThemeData(style: button),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(buttonShape),
        minimumSize: const WidgetStatePropertyAll(Size.square(28)),
        iconSize: const WidgetStatePropertyAll(18),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
    ),
    listTileTheme: ListTileThemeData(
      dense: true,
      minTileHeight: 36,
      minVerticalPadding: 4,
      horizontalTitleGap: 8,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      titleTextStyle: text.bodyMedium,
      subtitleTextStyle: text.bodySmall,
    ),
    switchTheme: const SwitchThemeData(
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
    ),
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
  );
}
