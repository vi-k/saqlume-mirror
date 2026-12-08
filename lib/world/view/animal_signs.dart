import 'dart:math' as math;
import 'dart:ui' show Brightness;

import 'package:flutter/rendering.dart';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_models.dart';
import 'animal_scale.dart';
import 'tree_signs.dart' show mapDarkShade;

/// Draws animals facing the four map axes. The custom models use
/// species-specific silhouettes for the full catalogue. The nature sketch's
/// primitives remain a fallback for future species without a custom model.
///
/// The sketch's cell is 16 wide and the map's 24, so every length of the
/// sketch is drawn [scale] times over: an animal stands on a cell of the
/// map as it stood on one of the sketch.
abstract final class AnimalSigns {
  /// How much larger than in the sketch an animal is drawn: the map's cell
  /// is 24 wide, the sketch's 16.
  static const scale = 24 / 16;

  /// The way along the map's +x, +y, -x and -y on the page, for
  /// [Creature.dir] 0 to 3.
  static const _axes = [
    (0.894, 0.447),
    (-0.894, 0.447),
    (-0.894, -0.447),
    (0.894, -0.447),
  ];

  static const _antler = 0xFFD9C9A2;
  static const _horn = 0xFFE8E0CC;

  /// The shadow of a falling animal on the ground.
  static const _shadow = Color(0x38000000);

  /// The ring of water round a swimming animal, and round the feet of a
  /// person wading (`PersonSigns`).
  static const ripple = Color(0x8CFFFFFF);

  /// Half of the ring of water in [oval]: the [far] half, behind the
  /// waterline, goes under the one in the water and the near half over it,
  /// so the ring goes round them.
  static void rippleHalf(
    Canvas canvas,
    Rect oval,
    Paint paint, {
    required bool far,
  }) => canvas.drawArc(oval, far ? math.pi : 0, math.pi, false, paint);

  /// How much a leaving animal shows through: it is going off the map.
  static const _leavingAlpha = 0.55;

  static final _fill = Paint();
  static final _line = Paint()..style = PaintingStyle.stroke;
  static final _path = Path();

  /// Draws a [species] animal whose feet stand at `(cx, cy)` of the map's
  /// own units, facing [dir] (0 along x, 1 along y, 2 back along x, 3 back
  /// along y), in [brightness].
  ///
  /// One under a year old is drawn at 0.6 of the size; antlers grow from
  /// two years of [age]. One still [fall] units up in the air hangs that
  /// high over its shadow; one that [swim]s shows its back and head in a
  /// ring of water; one [leaving] the map is drawn faint.
  /// [grazing] lowers the head from 0 to 1; [stride] swings opposing legs
  /// between -1 and 1. [hopPhase] supplies a full 0..1 cycle for hopping species.
  /// [gaitPhase] supplies stance and recovery timing for the other species.
  /// [mousing] supplies a single 0..1 mouse hunt for the red fox.
  /// Swimming and falling animals keep a neutral pose.
  static void paint(
    Canvas canvas,
    Species species,
    double cx,
    double cy,
    int dir,
    Brightness brightness, {
    double age = 1,
    double fall = 0,
    bool swim = false,
    double grazing = 0,
    double stride = 0,
    double? hopPhase,
    double? gaitPhase,
    double? mousing,
    GaitFrame? gait,
    bool leaving = false,
  }) {
    final dim = brightness == Brightness.dark ? mapDarkShade : 1.0;
    final alpha = leaving ? _leavingAlpha : 1.0;
    if (species != Species.fox || swim || fall > 0) mousing = null;
    if (fall > 0 || mousing != null) {
      final len =
          species.look.len *
          (age < 1 ? 0.6 : 1.0) *
          scale *
          animalModelScale(species);
      _fill.color = _shadow;
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, cy), width: len, height: len * 0.5),
        _fill,
      );
    }
    Color tint(int argb) => _shade(argb, dim).withValues(alpha: alpha);
    if (AnimalModels.supports(species)) {
      final swimming = swim && fall <= 0;
      final ring = Rect.fromCenter(
        center: Offset(cx, cy),
        width: 12 * animalModelScale(species),
        height: 4 * animalModelScale(species),
      );
      void ripples({required bool far}) {
        _line
          ..blendMode = BlendMode.srcOver
          ..color = ripple.withValues(
            alpha: ripple.a * tint(species.look.color).a,
          )
          ..strokeWidth = 0.9
          ..strokeCap = StrokeCap.butt;
        rippleHalf(canvas, ring, _line, far: far);
      }

      if (swimming) ripples(far: true);
      AnimalModels.draw(
        canvas,
        species,
        cx,
        cy,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        hopPhase: hopPhase,
        gaitPhase: gaitPhase,
        mousing: mousing,
        gait: gait,
        tint: tint,
      );
      if (swimming) ripples(far: false);
      return;
    }
    if (swim || fall > 0) {
      grazing = 0;
      stride = 0;
    }
    const k = scale;
    final look = species.look;
    final sc = age < 1 ? 0.6 : 1.0;
    final len = look.len * sc * k;
    final h = look.h * sc * k;
    final leg = look.leg * sc * k;
    final (ux, uy) = _axes[dir & 3];
    final (vx, vy) = _axes[(dir + 1) & 3];
    final away = uy < 0;
    final y = cy - fall;
    _fill.blendMode = BlendMode.srcOver;
    _line.blendMode = BlendMode.srcOver;

    final swimming = swim && fall <= 0;
    final l = len * 0.4;
    final bx = ux * l;
    final by = uy * l;
    final bodyY = swimming ? y - h * 0.3 : y - leg - h * 0.4;
    final body = tint(look.color);
    if (swimming) {
      _line
        ..color = ripple.withValues(alpha: ripple.a * body.a)
        ..strokeWidth = 0.6 * k
        ..strokeCap = StrokeCap.butt;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, y),
          width: len * 1.4,
          height: len * 0.6,
        ),
        _line,
      );
    } else {
      _path.reset();
      for (final f in const [0.75, -0.75]) {
        for (final side in const [1, -1]) {
          final lx = cx + bx * f + vx * 0.45 * sc * k * side;
          final ly = by * f + vy * 0.45 * sc * k * side;
          _path
            ..moveTo(lx, bodyY + ly)
            ..lineTo(
              lx + ux * stride * leg * 0.35 * side * f.sign,
              y + ly + uy * stride * leg * 0.35 * side * f.sign,
            );
        }
      }
      _line
        ..color = body
        ..strokeWidth = math.max(0.6, 0.5 * sc) * k
        ..strokeCap = StrokeCap.butt;
      canvas.drawPath(_path, _line);
    }

    final hx = cx + bx * 1.45;
    final hy =
        (bodyY + by * 1.45 - h * 0.4) * (1 - grazing) +
        (y + by * 1.45 - h * 0.15) * grazing;
    final hr = math.max(0.7 * k, h * 0.38);
    void head() {
      if (grazing > 0) {
        _line
          ..color = body
          ..strokeWidth = h * 0.55
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(cx + bx, bodyY + by), Offset(hx, hy), _line);
      }
      _fill.color = body;
      canvas.drawCircle(Offset(hx, hy), hr, _fill);
      final int? tips;
      _path.reset();
      if (look.antler && age >= 2) {
        tips = _antler;
        _path
          ..moveTo(hx - vx * 0.4 * k, hy - 0.5 * k)
          ..lineTo(hx - (vx * 1.3 + ux * 0.5) * k, hy - 2.6 * k)
          ..moveTo(hx + vx * 0.4 * k, hy - 0.5 * k)
          ..lineTo(hx + (vx * 1.3 - ux * 0.5) * k, hy - 2.4 * k);
      } else if (look.horns) {
        tips = _horn;
        _path
          ..moveTo(hx - vx * 0.7 * k, hy - 0.4 * k)
          ..lineTo(hx - vx * 1.4 * k, hy - 1.6 * k)
          ..moveTo(hx + vx * 0.7 * k, hy - 0.4 * k)
          ..lineTo(hx + vx * 1.4 * k, hy - 1.6 * k);
      } else {
        tips = null;
      }
      if (tips != null) {
        _line
          ..color = tint(tips)
          ..strokeWidth = 0.6 * k
          ..strokeCap = StrokeCap.butt;
        canvas.drawPath(_path, _line);
      }
    }

    void trunk() {
      _line
        ..color = body
        ..strokeWidth = h
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(cx - bx, bodyY - by),
        Offset(cx + bx, bodyY + by),
        _line,
      );
      if (look.tail) {
        _line
          ..strokeWidth = 0.9 * sc * k
          ..strokeCap = StrokeCap.butt;
        canvas.drawLine(
          Offset(cx - bx * 1.5, bodyY - by * 1.5),
          Offset(
            cx - bx * 1.5 - ux * 1.6 * sc * k,
            bodyY - by * 1.5 - uy * 1.6 * sc * k + h * 0.6,
          ),
          _line,
        );
      }
    }

    // Walking away, the head is behind the body; coming, in front of it.
    if (away) {
      head();
      trunk();
    } else {
      trunk();
      head();
    }
  }

  static Color _shade(int argb, double f) {
    if (f == 1) return Color(argb);
    int c(int shift) => math.min(255, (((argb >> shift) & 0xFF) * f).round());
    return Color(0xFF000000 | c(16) << 16 | c(8) << 8 | c(0));
  }
}
