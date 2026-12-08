import 'dart:math' as math;
import 'dart:ui' show Brightness;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/rendering.dart';

import '../sim/preset.dart';

/// How much the dark theme dims every colour of the map, so that the map
/// sits in a dark page without glaring.
const mapDarkShade = 0.78;

/// Draws one fully grown [tree] whose foot stands at [at], as the map draws
/// it in [brightness].
@visibleForTesting
void paintTreeSign(
  Canvas canvas,
  Tree tree,
  Offset at,
  Brightness brightness,
) => TreeSigns.of(brightness).paint(canvas, tree, at.dx, at.dy, 1);

/// The sign of every tree species on the map, as the catalogue of the
/// presets design describes it.
///
/// The groups part by shape first — cones, round crowns, palms, bushes,
/// tufts of stems, a column, umbrellas, roots — and the species of one
/// group by size and colour. A sign stands on its foot, at most 15 units
/// tall and 16 wide. Each model uses at most eight draw commands.
final class TreeSigns {
  TreeSigns._(this._f);

  /// Species with custom models, marked in the tree bench.
  static const redesigned = <Tree>{
    Tree.spruce,
    Tree.pine,
    Tree.larch,
    Tree.fir,
    Tree.birch,
    Tree.oak,
    Tree.beech,
    Tree.linden,
    Tree.alder,
    Tree.willow,
    Tree.wildApple,
    Tree.hazel,
    Tree.datePalm,
    Tree.coconutPalm,
    Tree.banana,
    Tree.mango,
    Tree.breadfruit,
    Tree.kapok,
    Tree.bamboo,
    Tree.acacia,
    Tree.baobab,
    Tree.olive,
    Tree.cypress,
    Tree.fig,
    Tree.wildGrape,
    Tree.reed,
    Tree.dwarfBirch,
    Tree.mangrove,
    Tree.shrub,
  };

  static final _light = TreeSigns._(1);
  static final _dark = TreeSigns._(mapDarkShade);

  /// The signs as drawn in [brightness].
  static TreeSigns of(Brightness brightness) => switch (brightness) {
    Brightness.light => _light,
    Brightness.dark => _dark,
  };

  /// How much the colours are dimmed: 1 in the light theme.
  final double _f;

  static final _fill = Paint();
  static final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  static final _path = Path();

  // The foot of the sign being drawn and its growth; a sign is drawn in
  // units of a grown tree, from its foot, up being negative.
  double _x = 0, _y = 0, _g = 1;

  static const _stem = 0xFF5B4632;

  /// The grey the ash of an eruption dusts a sign with.
  static const _ash = 0xFFB4B0A9;

  // How far the colours of the sign being drawn go toward [_ash].
  double _dust = 0;

  /// Draws [tree] with its foot at `(x, y)`, grown to [grow] of its size,
  /// its colours gone [dust] of the way to the grey of the ash of an
  /// eruption.
  void paint(
    Canvas canvas,
    Tree tree,
    double x,
    double y,
    double grow, {
    double dust = 0,
  }) {
    _x = x;
    _y = y;
    _g = grow;
    _dust = dust;
    switch (tree) {
      case Tree.spruce:
        _trunk(canvas, 0xFF76583F, 0.85, -13);
        for (var i = 0; i < 5; i++) {
          final b = -1.0 - i * 2.4;
          final w = 4.4 - i * 0.8;
          _begin(0, b - 4);
          _cubic(-w * 0.3, b - 2.2, -w * 0.55, b - 0.8, -w, b);
          _curve(-w * 0.1, b + 0.65, w * 0.93, b - 0.3);
          _cubic(w * 0.5, b - 1, w * 0.3, b - 2.2, 0, b - 4);
          _fillPath(canvas, i.isEven ? 0xFF345D43 : 0xFF4D7550, close: true);
        }
      case Tree.pine:
        _begin(0, 0);
        _to(0.4, -6);
        _to(-0.3, -12);
        _stroke(canvas, 0xFF8B6548, 1.1, _path);
        _begin(0.3, -6);
        _to(-2.8, -9);
        _to(-4, -10);
        _stroke(canvas, 0xFF8B6548, 0.65, _path);
        _begin(0.2, -8);
        _to(3, -11);
        _stroke(canvas, 0xFF8B6548, 0.6, _path);
        _crown(canvas, 0xFF355B40, 2, -10.5, 3.2, 1.4, 0);
        _crown(canvas, 0xFF50744B, -2.5, -10, 3, 1.5, 1);
        _crown(canvas, 0xFF6D8A55, -0.7, -13, 3.1, 1.6, 2);
        _crown(canvas, 0xFF82995F, -1.6, -13.7, 1.8, 0.7, 3);
      case Tree.larch:
        _begin(0, 0);
        _to(-0.2, -6);
        _to(0.2, -12.5);
        _stroke(canvas, 0xFF7A6040, 0.7, _path);
        _begin(-3.1, -3.1);
        _to(-0.1, -4.8);
        _to(3.2, -3.5);
        _move(-2.3, -6.5);
        _to(0, -7.8);
        _to(2.1, -6.7);
        _move(-1.2, -9.5);
        _to(0.1, -10.4);
        _to(1.4, -9.6);
        _stroke(canvas, 0xFF7A6040, 0.4, _path);
        _crown(canvas, 0xFF92994F, 1.8, -3.5, 1.8, 0.8, 0);
        _crown(canvas, 0xFFB6BA68, -1.8, -3.8, 1.8, 0.9, 1);
        _crown(canvas, 0xFF92994F, 1.1, -6.9, 1.4, 0.8, 2);
        _crown(canvas, 0xFFC9C77A, -1.2, -7.1, 1.5, 1, 1);
        _crown(canvas, 0xFFB6BA68, 0, -9.9, 1.5, 1, 0);
        _crown(canvas, 0xFFC9C77A, 0.1, -11.8, 0.7, 1, 2);
      case Tree.fir:
        _trunk(canvas, 0xFF65513D, 0.65, -13.7);
        for (var i = 0; i < 5; i++) {
          final b = -0.7 - i * 2.4;
          final w = 2.3 - i * 0.4;
          _begin(0.1, b - 3.7);
          _cubic(-w * 0.3, b - 2.5, -w * 0.55, b - 0.6, -w, b);
          _to(-w * 0.4, b - 0.25);
          _curve(0.1, b + 0.45, w * 0.95, b - 0.15);
          _to(w * 0.65, b - 0.65);
          _cubic(w * 0.55, b - 1.4, w * 0.25, b - 2.8, 0.1, b - 3.7);
          _fillPath(canvas, i.isEven ? 0xFF1E4034 : 0xFF2C5140, close: true);
        }
        _begin(0.1, -13.9);
        _curve(-0.2, -11.1, -0.9, -9.7);
        _curve(-0.1, -10.2, 0.25, -11.2);
        _fillPath(canvas, 0xFF42634A, close: true);
      case Tree.cypress:
        _trunk(canvas, 0xFF716246, 0.8, -9);
        _begin(-1.1, -1);
        _cubic(-2.7, -4.4, -1.8, -10.3, 0.1, -13.6);
        _cubic(1.4, -10.5, 2.6, -5.6, 1.3, -1);
        _curve(0, -0.4, -1.1, -1);
        _fillPath(canvas, 0xFF2A4935, close: true);
        _begin(0.1, -13.6);
        _cubic(-1.5, -9.8, -2, -4.1, -0.7, -1.5);
        _curve(0.2, -4.6, 0, -7.2);
        _curve(-0.3, -10.3, 0.1, -13.6);
        _fillPath(canvas, 0xFF4A6942, close: true);
      case Tree.birch:
        _begin(0, 0);
        _to(-0.2, -6);
        _to(0.4, -12);
        _stroke(canvas, 0xFFEEE9D5, 1.1, _path);
        _begin(0, -5);
        _to(-2.3, -9);
        _stroke(canvas, 0xFFD8DCC4, 0.5, _path);
        _crown(canvas, 0xFF739348, 1.6, -8.5, 2.3, 3.9, 0);
        _crown(canvas, 0xFFA0B965, -1.4, -9.2, 2.2, 3.4, 1);
        _crown(canvas, 0xFFB1C679, -0.2, -12.2, 2.2, 2.2, 2);
        _begin(-0.2, -6);
        _to(0.4, -10);
        _stroke(canvas, 0xFFDCDCC0, 0.4, _path);
        _begin(-0.55, -2);
        _to(0.3, -2.15);
        _stroke(canvas, 0xFF5C6250, 0.4, _path);
        _begin(0, -3.9);
        _to(0.45, -4);
        _stroke(canvas, 0xFF5C6250, 0.35, _path);
      case Tree.oak:
        _begin(0, 0);
        _to(-0.2, -4.5);
        _to(0.5, -7);
        _stroke(canvas, 0xFF71543D, 1.8, _path);
        _begin(-0.1, -3.3);
        _to(-2.6, -6.4);
        _stroke(canvas, 0xFF71543D, 0.8, _path);
        _begin(0, -4);
        _to(3, -7);
        _stroke(canvas, 0xFF71543D, 0.9, _path);
        _crown(canvas, 0xFF395E3C, 2.4, -7.3, 3.4, 2.8, 0);
        _crown(canvas, 0xFF527546, -3, -7.8, 3.2, 2.4, 1);
        _crown(canvas, 0xFF62834C, -0.5, -10, 3.8, 3, 2);
        _crown(canvas, 0xFF7D975B, -1.7, -11.2, 2.6, 1.4, 3);
      case Tree.beech:
        _begin(0, 0);
        _to(-0.2, -5);
        _to(0.3, -11.5);
        _stroke(canvas, 0xFF8A8478, 1.1, _path);
        _begin(-0.1, -4.5);
        _to(-1.9, -7.5);
        _move(0, -6);
        _to(1.7, -9);
        _stroke(canvas, 0xFF8A8478, 0.55, _path);
        _crown(canvas, 0xFF385F38, 1.1, -8.2, 2.1, 3.4, 0);
        _crown(canvas, 0xFF4B7F44, -1.1, -8.8, 2.2, 3.5, 1);
        _crown(canvas, 0xFF5E9452, 0.1, -11.6, 2.3, 2.8, 2);
        _crown(canvas, 0xFF80A665, -0.8, -12.2, 1.3, 1.6, 3);
      case Tree.linden:
        _trunk(canvas, _stem, 1.1, -7.5);
        _begin(-2, -6);
        _to(0, -3.6);
        _to(2.1, -6.3);
        _stroke(canvas, _stem, 0.6, _path);
        _crown(canvas, 0xFF587E3D, 1.5, -6.8, 2.5, 2.5, 0);
        _crown(canvas, 0xFF74A84C, -1.5, -7, 2.5, 2.7, 1);
        _crown(canvas, 0xFF83B459, 0, -9, 2.9, 2.5, 2);
        _crown(canvas, 0xFFA0C875, -1.2, -9.5, 1.7, 1.4, 3);
      case Tree.alder:
        _begin(0, 0);
        _to(-0.2, -3.2);
        _to(0.5, -6.1);
        _stroke(canvas, _stem, 0.9, _path);
        _begin(-0.1, -2.5);
        _to(-1.4, -4.5);
        _move(0, -3.1);
        _to(1.6, -4.3);
        _stroke(canvas, _stem, 0.45, _path);
        _crown(canvas, 0xFF294735, 1.1, -4.7, 1.6, 1.7, 0);
        _crown(canvas, 0xFF33553A, -1, -5, 1.7, 2, 1);
        _crown(canvas, 0xFF4B7046, 0.1, -6.5, 1.9, 1.6, 2);
        _crown(canvas, 0xFF658353, -0.7, -6.8, 1.1, 0.8, 3);
      case Tree.willow:
        _begin(0, 0);
        _curve(-0.7, -3.8, 0.2, -7.8);
        _stroke(canvas, 0xFF776347, 1.2, _path);
        _begin(-0.2, -4.5);
        _curve(-1.5, -8.1, -3, -7);
        _move(0, -5.3);
        _curve(1.8, -8.7, 3.1, -6.9);
        _stroke(canvas, 0xFF776347, 0.6, _path);
        _crown(canvas, 0xFF6E8C4B, 2.9, -5, 1.5, 3.7, 0);
        _crown(canvas, 0xFF8AA658, -2.8, -5.2, 1.6, 4, 1);
        _crown(canvas, 0xFF8AA658, 1.2, -5.6, 1.3, 3.6, 2);
        _crown(canvas, 0xFFA6C46A, -1.4, -5.9, 1.2, 3.5, 0);
        _crown(canvas, 0xFFA6C46A, 0, -8.5, 3.2, 2.1, 2);
        _crown(canvas, 0xFFBDD585, -1.2, -9.1, 1.8, 1.1, 3);
      case Tree.wildApple:
        _begin(0, 0);
        _to(-0.3, -3.6);
        _to(1, -7.8);
        _move(-0.2, -3.5);
        _to(-2.7, -6.3);
        _stroke(canvas, 0xFF76543B, 1.1, _path);
        _crown(canvas, 0xFF3D6A3F, 2, -6.7, 2.5, 2.7, 0);
        _crown(canvas, 0xFF5B9148, -1.9, -7, 2.8, 2.6, 1);
        _crown(canvas, 0xFF75A451, 0.1, -9.3, 2.8, 2.1, 2);
        _crown(canvas, 0xFF96B86B, -1.1, -9.9, 1.5, 1, 3);
        _dots(canvas, 0xFFC85735, const [
          (2.8, -6.9),
          (-2.3, -6.8),
          (0.5, -9),
        ], r: 0.65);
        _dots(canvas, 0xFFEAA05B, const [(2.6, -7.1), (-2.5, -7)], r: 0.2);
      case Tree.hazel:
        _begin(-1.4, 0);
        _to(-2.3, -3.7);
        _move(0, 0);
        _to(0.4, -4.9);
        _move(1.3, 0);
        _to(2.8, -3.9);
        _stroke(canvas, 0xFF7B6040, 0.6, _path);
        _crown(canvas, 0xFF466B3C, 2, -2.5, 2.7, 2.1, 0);
        _crown(canvas, 0xFF678B43, -2, -2.5, 2.8, 2, 1);
        _crown(canvas, 0xFF809F50, 0, -3.9, 2.7, 1.9, 2);
        _crown(canvas, 0xFF9BB56A, -0.9, -4.7, 1.5, 0.9, 3);
        _dots(canvas, 0xFFB18A4D, const [
          (-1.6, -2),
          (-0.8, -2.2),
          (2.4, -2.8),
        ], r: 0.45);
      case Tree.datePalm:
        _begin(-0.8, 0);
        _to(0.8, 0);
        _to(0.5, -10);
        _to(-0.4, -10);
        _fillPath(canvas, 0xFF8B6943, close: true);
        _begin(-0.6, -2);
        _to(0.6, -2.3);
        _move(-0.6, -4);
        _to(0.6, -4.3);
        _move(-0.5, -6.2);
        _to(0.5, -6.5);
        _stroke(canvas, 0xFFB3935C, 0.45, _path);
        _path.reset();
        for (final (tx, ty) in const [
          (-5.0, -7.4),
          (5.0, -7.7),
          (3.9, -11.9),
        ]) {
          _palmLeaf(0, -10, tx, ty, 0.8);
        }
        _fillPath(canvas, 0xFF486E3C);
        _path.reset();
        for (final (tx, ty) in const [
          (-4.3, -11.5),
          (-1.9, -13.4),
          (1.3, -13.6),
        ]) {
          _palmLeaf(0, -10, tx, ty, 0.8);
        }
        _fillPath(canvas, 0xFF7C994C);
        _oval(canvas, 0xFFB87D36, -0.9, -8.7, 0.7, 1.2);
        _oval(canvas, 0xFFD8A44B, 0.9, -8.9, 0.65, 1);
      case Tree.coconutPalm:
        _begin(-0.7, 0);
        _cubic(1.4, -4.2, 2.2, -7.3, 1.6, -10.4);
        _to(2.5, -10.4);
        _cubic(3.1, -6.8, 1.8, -2.6, 0.6, 0);
        _fillPath(canvas, 0xFF8C7654, close: true);
        _begin(0.8, -1.4);
        _curve(2.5, -6.5, 2, -9.8);
        _stroke(canvas, 0xFFC0AB7A, 0.35, _path);
        _path.reset();
        for (final (tx, ty) in const [
          (-3.6, -7.7),
          (7.1, -7.8),
          (6.4, -11.7),
        ]) {
          _palmLeaf(2, -10.4, tx, ty, 0.9);
        }
        _fillPath(canvas, 0xFF3D763E);
        _path.reset();
        for (final (tx, ty) in const [
          (-3.0, -11.8),
          (0.7, -13.7),
          (3.9, -13.1),
        ]) {
          _palmLeaf(2, -10.4, tx, ty, 0.85);
        }
        _fillPath(canvas, 0xFF79A352);
        _dots(canvas, 0xFF705038, const [
          (1, -9.5),
          (2.1, -9.8),
          (3, -9.4),
        ], r: 0.65);
        _dots(canvas, 0xFFA1844D, const [(0.8, -9.7), (2.8, -9.6)], r: 0.25);
      case Tree.banana:
        _begin(-0.7, 0);
        _to(0.8, 0);
        _to(0.3, -5.6);
        _to(-0.3, -5.6);
        _fillPath(canvas, 0xFF8EAA54, close: true);
        _path.reset();
        _leaf(0, -4.5, -5, -6.4, 1.5);
        _leaf(0, -4.5, 4.9, -6.6, 1.6);
        _fillPath(canvas, 0xFF3C8142);
        _path.reset();
        _leaf(0, -4.5, -2.8, -9.7, 1.65);
        _leaf(0, -4.5, 2, -10.1, 1.6);
        _fillPath(canvas, 0xFF77AE4A);
        _begin(-4.2, -6.2);
        _to(0, -4.5);
        _to(1.7, -9.2);
        _move(0, -4.5);
        _to(-2.5, -8.9);
        _stroke(canvas, 0xFFAFCA70, 0.25, _path);
        _begin(0.6, -4.3);
        _curve(2.5, -3.7, 1.1, -2.5);
        _move(0.7, -4.2);
        _curve(1.8, -3.4, 0.6, -2.6);
        _stroke(canvas, 0xFFE0BF4C, 0.65, _path);
      case Tree.mango:
        _begin(0, 0);
        _to(0.3, -4.2);
        _to(-1.3, -7.2);
        _move(0.2, -3.8);
        _to(2.6, -6.6);
        _stroke(canvas, 0xFF72543C, 1.3, _path);
        _crown(canvas, 0xFF294F36, 2.3, -6.7, 2.9, 3.4, 0);
        _crown(canvas, 0xFF386C3D, -2.2, -7.3, 3, 3, 1);
        _crown(canvas, 0xFF528249, 0, -9.5, 3.1, 2.8, 2);
        _crown(canvas, 0xFF719957, -1.1, -10.6, 1.7, 1.2, 3);
        _oval(canvas, 0xFFD59340, 2.5, -6.9, 0.55, 0.9);
        _oval(canvas, 0xFFE5B956, -2.7, -7.2, 0.5, 0.8);
      case Tree.breadfruit:
        _begin(0, 0);
        _to(0.3, -5);
        _to(-2.8, -8);
        _move(0.2, -4.5);
        _to(3.2, -8.1);
        _move(0.3, -5);
        _to(0, -10.9);
        _stroke(canvas, 0xFF7D6547, 1.1, _path);
        _crown(canvas, 0xFF315E39, 1.9, -7.5, 3.5, 2.8, 0);
        _crown(canvas, 0xFF4F8544, -1.9, -8.7, 3.1, 3.1, 1);
        _path.reset();
        _leaf(-1, -7.5, -4.9, -9.2, 1.3);
        _leaf(-0.7, -8.2, -1.9, -12.5, 1.4);
        _leaf(0.5, -7.7, 3.6, -11.7, 1.6);
        _fillPath(canvas, 0xFF75A357);
        _begin(-3.9, -9);
        _to(-1, -7.5);
        _move(-0.7, -8.2);
        _to(-1.7, -11.7);
        _move(0.5, -7.7);
        _to(3, -11);
        _stroke(canvas, 0xFF9DBC73, 0.25, _path);
        _dots(canvas, 0xFFADC066, const [(1.4, -6.8), (-2.4, -6.9)], r: 0.85);
      case Tree.kapok:
        _begin(-1.6, 0);
        _to(1.5, 0);
        _to(0.6, -3);
        _to(0.5, -11.6);
        _to(-0.5, -11.6);
        _to(-0.7, -3);
        _fillPath(canvas, 0xFF8E8068, close: true);
        _begin(-0.2, -10.2);
        _to(-3.8, -12);
        _move(0, -9.8);
        _to(3.8, -11.9);
        _stroke(canvas, 0xFF8E8068, 0.7, _path);
        _crown(canvas, 0xFF305B3C, 2.8, -12.3, 3.1, 1.7, 0);
        _crown(canvas, 0xFF497B45, -2.6, -12.5, 3.2, 1.7, 1);
        _crown(canvas, 0xFF67934F, -0.3, -13.2, 3.8, 1.4, 2);
        _crown(canvas, 0xFF88AA64, -1.6, -13.8, 1.9, 0.65, 3);
      case Tree.bamboo:
        _begin(-1.7, 0);
        _to(-2.3, -11.5);
        _move(0, 0);
        _to(-0.3, -13.4);
        _move(1.6, 0);
        _to(2.4, -11.9);
        _stroke(canvas, 0xFF76984E, 0.9, _path);
        _begin(-1.9, -3.4);
        _to(-1.5, -3.4);
        _move(-2.1, -6.5);
        _to(-1.7, -6.5);
        _move(-0.4, -4);
        _to(0.2, -4);
        _move(-0.4, -8);
        _to(0.1, -8);
        _move(1.6, -3.7);
        _to(2.2, -3.7);
        _move(1.9, -7.7);
        _to(2.5, -7.7);
        _stroke(canvas, 0xFFBDCB7B, 0.35, _path);
        _path.reset();
        _leaf(-2.2, -9.6, -4.5, -10.9, 0.65);
        _leaf(-0.3, -11.9, -2.2, -13.8, 0.6);
        _leaf(2.3, -10, 4.8, -11.3, 0.65);
        _leaf(1.9, -7, 3.9, -8, 0.6);
        _fillPath(canvas, 0xFF51793E);
        _path.reset();
        _leaf(-2.2, -9.6, -0.5, -10.6, 0.55);
        _leaf(-0.3, -11.9, 1.8, -13.2, 0.65);
        _leaf(2.3, -10, 3.4, -12.6, 0.55);
        _fillPath(canvas, 0xFF96B65C);
      case Tree.acacia:
        _begin(0, 0);
        _to(-0.4, -3.4);
        _to(-3.5, -6.1);
        _move(-0.3, -3.3);
        _to(2.6, -5.8);
        _to(4.3, -6.4);
        _stroke(canvas, 0xFF75603F, 0.95, _path);
        _crown(canvas, 0xFF606E3D, 2.8, -6.9, 3.1, 1.2, 0);
        _crown(canvas, 0xFF849447, -2.6, -7, 3.2, 1.35, 1);
        _crown(canvas, 0xFFA2AA5C, -0.5, -7.7, 3.7, 1.15, 2);
        _crown(canvas, 0xFFB7BC76, -1.9, -8.1, 1.9, 0.55, 3);
      case Tree.baobab:
        _begin(-2.4, 0);
        _cubic(-2.1, -2.5, -2.7, -4.6, -1.3, -7.4);
        _to(1.1, -7.4);
        _cubic(2.4, -4.6, 2.3, -2.2, 2.5, 0);
        _fillPath(canvas, 0xFF8E7765, close: true);
        _begin(-1.6, -0.2);
        _cubic(-1.4, -3.2, -2, -4.2, -0.8, -7.2);
        _to(0, -7.2);
        _curve(-0.7, -3.5, -0.5, -0.2);
        _fillPath(canvas, 0xFFB39A7C, close: true);
        _begin(-0.8, -6.8);
        _to(-3.6, -9.3);
        _move(0, -7);
        _to(-0.3, -10.7);
        _move(0.8, -6.8);
        _to(3.3, -9.5);
        _stroke(canvas, 0xFF8E7765, 0.85, _path);
        _crown(canvas, 0xFF4F653B, 3, -9.7, 1.7, 1.4, 0);
        _crown(canvas, 0xFF708344, -3.3, -9.6, 1.8, 1.3, 1);
        _crown(canvas, 0xFF91A35B, -0.4, -10.9, 2, 1.5, 2);
        _oval(canvas, 0xFFAC925C, 2.8, -8.1, 0.4, 0.65);
      case Tree.olive:
        _begin(-0.5, 0);
        _curve(1.1, -2.2, -0.6, -4.2);
        _curve(-1, -5.6, -2.4, -6.5);
        _move(-0.4, -3.6);
        _curve(2.2, -4.3, 2.7, -6.7);
        _stroke(canvas, 0xFF786B53, 1.2, _path);
        _crown(canvas, 0xFF768773, 2.1, -6.7, 2.8, 2.2, 0);
        _crown(canvas, 0xFF97A88A, -2, -7.2, 2.8, 2.3, 1);
        _crown(canvas, 0xFFB5BE9E, 0, -8.5, 2.9, 1.7, 2);
        _crown(canvas, 0xFFCED1AF, -1, -9, 1.4, 0.7, 3);
        _dots(canvas, 0xFF53634B, const [
          (2.6, -6.5),
          (-2.5, -6.7),
          (0.3, -8.3),
        ], r: 0.32);
      case Tree.fig:
        _begin(0, 0);
        _to(-0.2, -2.6);
        _to(-2.9, -5.1);
        _move(-0.2, -2.6);
        _to(2.8, -4.9);
        _stroke(canvas, 0xFF8B785B, 1.2, _path);
        _crown(canvas, 0xFF3F673E, 2.7, -5, 2.8, 2.2, 0);
        _crown(canvas, 0xFF5E8A45, -2.7, -5.3, 2.9, 2.2, 1);
        _crown(canvas, 0xFF83A755, -0.2, -6.9, 3.2, 2.3, 2);
        _crown(canvas, 0xFFA0B870, -1.4, -7.5, 1.7, 1, 3);
        _dots(canvas, 0xFF73516B, const [
          (-2.8, -4.9),
          (2.5, -4.7),
          (0.5, -6.3),
        ], r: 0.55);
      case Tree.wildGrape:
        _begin(0, 0);
        _to(0.2, -8.1);
        _move(0.1, -5.8);
        _to(-2, -8.5);
        _move(0.1, -4.6);
        _to(2.7, -7.2);
        _stroke(canvas, 0xFF7C6B51, 0.75, _path);
        _begin(-1.2, 0);
        _cubic(2.4, -2.4, -2.7, -4.3, -0.8, -6.2);
        _curve(2.1, -7.6, 0.7, -9);
        _stroke(canvas, 0xFF6D8545, 0.55, _path);
        _path.reset();
        _leaf(-0.7, -2.7, -3.5, -3.8, 1.3);
        _leaf(0.2, -5.2, 3.5, -6.5, 1.4);
        _fillPath(canvas, 0xFF51783D);
        _path.reset();
        _leaf(-0.8, -6.3, -3.3, -8.3, 1.3);
        _leaf(0.3, -7.8, 2.4, -9.3, 1.1);
        _fillPath(canvas, 0xFF91AA55);
        _dots(canvas, 0xFF67506D, const [
          (1.6, -4.8),
          (2.6, -4.8),
          (2.1, -3.9),
          (2, -3.1),
        ], r: 0.55);
        _dots(canvas, 0xFF9B7A8E, const [(1.4, -5), (2.4, -5)], r: 0.2);
      case Tree.reed:
        _begin(-0.8, 0);
        _curve(-2.1, -3.3, -2.3, -7.1);
        _move(0, 0);
        _to(-0.6, -8.6);
        _move(0.6, 0);
        _curve(1.7, -4, 1.5, -9);
        _move(1.4, 0);
        _to(3, -6.7);
        _stroke(canvas, 0xFF8D9852, 0.45, _path);
        _path.reset();
        _leaf(0, -1.2, -3.9, -5.7, 0.5);
        _leaf(0.7, -1.3, 3.8, -5.6, 0.5);
        _leaf(0.3, -2.5, -1.8, -7, 0.5);
        _fillPath(canvas, 0xFFB1B468);
        _oval(canvas, 0xFF76593B, -0.6, -8.1, 0.45, 1.05);
        _oval(canvas, 0xFF94724A, 1.5, -8.6, 0.45, 0.95);
      case Tree.dwarfBirch:
        _begin(-3.7, -0.1);
        _curve(-1.1, -1.8, 0, -0.3);
        _curve(2, -1.8, 4, -0.2);
        _move(-1.8, -0.4);
        _to(-2.4, -2.5);
        _move(0.3, -0.4);
        _to(0.6, -3.2);
        _move(2.3, -0.4);
        _to(3, -2.5);
        _stroke(canvas, 0xFF8B5B42, 0.55, _path);
        _crown(canvas, 0xFF73753E, 2.8, -1.5, 1.7, 1.2, 0);
        _crown(canvas, 0xFF96904D, -2.4, -1.6, 1.9, 1.2, 1);
        _crown(canvas, 0xFFB0AA60, 0.1, -2.2, 2.2, 1.4, 2);
        _crown(canvas, 0xFFC2B978, -0.7, -2.7, 1.1, 0.6, 3);
      case Tree.mangrove:
        _begin(0, -5.2);
        _curve(-3.1, -4.5, -4.1, 0);
        _move(0, -5.2);
        _curve(-0.7, -2.8, -1.3, 0);
        _move(0.2, -5.2);
        _curve(1, -2.8, 1.4, 0);
        _move(0.2, -5.2);
        _curve(3.2, -4.5, 4.1, 0);
        _stroke(canvas, 0xFF786B4D, 0.8, _path);
        _begin(-2, -1.7);
        _to(-1, -3.8);
        _move(2.3, -2);
        _to(1.3, -4.1);
        _stroke(canvas, 0xFFA28E61, 0.35, _path);
        _crown(canvas, 0xFF285644, 2.2, -6.7, 2.5, 2.1, 0);
        _crown(canvas, 0xFF3D7954, -2.1, -7, 2.6, 2.3, 1);
        _crown(canvas, 0xFF65935F, -0.1, -8.4, 2.9, 1.9, 2);
        _crown(canvas, 0xFF8BA675, -1.2, -9, 1.5, 0.8, 3);
      case Tree.shrub:
        _begin(-1.2, 0);
        _to(-2.3, -2.8);
        _move(0, 0);
        _to(0.2, -3.9);
        _move(1.1, 0);
        _to(2.7, -2.5);
        _stroke(canvas, 0xFF7B6B48, 0.5, _path);
        _crown(canvas, 0xFF53643B, 2, -1.9, 1.9, 1.6, 0);
        _crown(canvas, 0xFF758448, -1.8, -2, 2.1, 1.7, 1);
        _crown(canvas, 0xFF96A05A, 0.1, -3.1, 2.3, 1.7, 2);
        _dots(canvas, 0xFF555274, const [
          (-1.8, -2.3),
          (1.9, -1.7),
          (0.4, -3.4),
        ], r: 0.45);
    }
  }

  double _px(double dx) => _x + dx * _g;
  double _py(double dy) => _y + dy * _g;

  Color _color(int argb) {
    int c(int shift) {
      var v = ((argb >> shift) & 0xFF).toDouble();
      if (_dust > 0) v += (((_ash >> shift) & 0xFF) - v) * _dust;
      return math.min(255, (v * _f).round());
    }

    return Color(0xFF000000 | c(16) << 16 | c(8) << 8 | c(0));
  }

  /// Starts the shared path anew at `(dx, dy)` from the foot.
  Path _begin(double dx, double dy) => _path
    ..reset()
    ..moveTo(_px(dx), _py(dy));

  void _move(double dx, double dy) => _path.moveTo(_px(dx), _py(dy));

  void _to(double dx, double dy) => _path.lineTo(_px(dx), _py(dy));

  void _curve(double cx, double cy, double dx, double dy) =>
      _path.quadraticBezierTo(_px(cx), _py(cy), _px(dx), _py(dy));

  void _cubic(double ax, double ay, double bx, double by, double x, double y) =>
      _path.cubicTo(_px(ax), _py(ay), _px(bx), _py(by), _px(x), _py(y));

  // Normalized outlines shared by all trees: no trigonometry or temporary
  // point lists while recording a forest or its animal-occlusion mask.
  static final _crownPoints = [
    for (var seed = 0; seed < 4; seed++)
      [
        for (var i = 0; i < 10; i++)
          Offset(
            math.cos(i * math.pi / 5) *
                (1 + 0.12 * math.sin(i * 2.7 + seed * 1.8)),
            math.sin(i * math.pi / 5) *
                (1 + 0.12 * math.sin(i * 2.7 + seed * 1.8)),
          ),
      ],
  ];

  void _crown(
    Canvas canvas,
    int argb,
    double x,
    double y,
    double rx,
    double ry,
    int shape,
  ) {
    final points = _crownPoints[shape];
    _begin(
      x + (points.last.dx + points.first.dx) * rx / 2,
      y + (points.last.dy + points.first.dy) * ry / 2,
    );
    for (var i = 0; i < points.length; i++) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      _curve(
        x + a.dx * rx,
        y + a.dy * ry,
        x + (a.dx + b.dx) * rx / 2,
        y + (a.dy + b.dy) * ry / 2,
      );
    }
    _fillPath(canvas, argb, close: true);
  }

  Rect _box(double dx, double dy, double rx, double ry) =>
      Rect.fromLTRB(_px(dx - rx), _py(dy - ry), _px(dx + rx), _py(dy + ry));

  /// Adds to the path a leaf from `(bx, by)` to its tip `(tx, ty)`, [w]
  /// wide at its middle.
  void _leaf(double bx, double by, double tx, double ty, double w) {
    final mx = (bx + tx) / 2;
    final my = (by + ty) / 2;
    final len = math.sqrt((tx - bx) * (tx - bx) + (ty - by) * (ty - by));
    final nx = -(ty - by) / len * w;
    final ny = (tx - bx) / len * w;
    _move(bx, by);
    _curve(mx + nx, my + ny, tx, ty);
    _curve(mx - nx, my - ny, bx, by);
  }

  void _fillPath(Canvas canvas, int argb, {bool close = false}) {
    if (close) _path.close();
    _fill.color = _color(argb);
    canvas.drawPath(_path, _fill);
  }

  void _stroke(Canvas canvas, int argb, double width, Path path) {
    _line
      ..color = _color(argb)
      ..strokeWidth = width * _g;
    canvas.drawPath(path, _line);
  }

  /// A straight trunk from the foot up to [top].
  void _trunk(Canvas canvas, int argb, double width, double top) {
    _line
      ..color = _color(argb)
      ..strokeWidth = width * _g;
    canvas.drawLine(Offset(_px(0), _py(0)), Offset(_px(0), _py(top)), _line);
  }

  void _oval(
    Canvas canvas,
    int argb,
    double dx,
    double dy,
    double rx,
    double ry,
  ) {
    _fill.color = _color(argb);
    canvas.drawOval(_box(dx, dy, rx, ry), _fill);
  }

  /// Round dots of radius [r] at [at], in one command.
  void _dots(
    Canvas canvas,
    int argb,
    List<(double, double)> at, {
    double r = 0.9,
  }) {
    _path.reset();
    for (final (dx, dy) in at) {
      _path.addOval(_box(dx, dy, r, r));
    }
    _fillPath(canvas, argb);
  }

  /// Adds one broad arched frond to the shared path, leaving the next
  /// frond free to join the same fill command.
  void _palmLeaf(double bx, double by, double tx, double ty, double width) {
    final mx = (bx + tx) / 2;
    final cy = math.min(by, ty) - 1.2;
    _move(bx, by);
    _curve(mx, cy - width, tx, ty);
    _curve(mx, cy + width, bx, by);
  }
}
