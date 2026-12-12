import 'package:material_ui/material_ui.dart';

/// The shape of every button: a rectangle with its corners eased, never
/// Material's circle or pill. The theme gives it to all of Material's
/// buttons, so that a new one cannot come round: «все кнопки у нас
/// прямоугольные с закруглёнными углами» (the owner, 2026-12-12).
final OutlinedBorder buttonShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(6),
);

/// The corners of a small button, one that keeps to the height of a row or of
/// a heading: [buttonShape]'s would make it a pill again.
final BorderRadius smallButtonCorners = BorderRadius.circular(3);

/// The shape of a small [IconButton], with [smallButtonCorners].
final ButtonStyle smallIconButtonStyle = IconButton.styleFrom(
  shape: RoundedRectangleBorder(borderRadius: smallButtonCorners),
);
