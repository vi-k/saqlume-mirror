import 'package:material_ui/material_ui.dart';

/// The colour of a rule in saqlume: between the outline and its quieter
/// variant, seen on either ground. The theme gives it to every Divider that
/// names no colour of its own, the menus' rules among them.
Color saqlumeRule(ColorScheme scheme) =>
    Color.lerp(scheme.outlineVariant, scheme.outline, 0.5)!;
