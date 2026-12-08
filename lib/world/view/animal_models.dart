import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_motion.dart';
import 'animal_scale.dart';
import 'feline_models.dart';
import 'forest_models.dart';
import 'gait_motion.dart';
import 'hare_motion.dart';
import 'northern_models.dart';
import 'plains_models.dart';
import 'small_fauna_models.dart';
import 'ungulate_models.dart';
import 'wetland_models.dart';
import 'woodland_models.dart';

/// Species-specific silhouettes for the animals of the map and the panel.
abstract final class AnimalModels {
  static bool supports(Species s) =>
      s == Species.redDeer ||
      s == Species.boar ||
      s == Species.wildHorse ||
      WoodlandModels.supports(s) ||
      ForestModels.supports(s) ||
      UngulateModels.supports(s) ||
      NorthernModels.supports(s) ||
      FelineModels.supports(s) ||
      PlainsModels.supports(s) ||
      SmallFaunaModels.supports(s) ||
      WetlandModels.supports(s);
  static final _ink = Paint();
  static final _path = Path();
  static final _matrix = Float64List(16);

  static void draw(
    Canvas c,
    Species species,
    double x,
    double y,
    int dir, {
    required double age,
    required double fall,
    required bool swim,
    required double grazing,
    required double stride,
    double? hopPhase,
    double? gaitPhase,
    double? mousing,
    GaitFrame? gait,
    required Color Function(int argb) tint,
  }) {
    y -= gait?.bodyLift ?? 0;
    if (!swim &&
        fall <= 0 &&
        grazing == 0 &&
        !(hopPhase != null &&
            (HareMotion.supports(species) || species == Species.squirrel))) {
      y -=
          AnimalMotion.hopLift(species, stride) *
          (age < 1 ? .6 : 1.0) *
          animalModelScale(species);
    }
    if (WetlandModels.supports(species)) {
      WetlandModels.draw(
        c,
        species,
        x,
        y,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        gaitPhase: gaitPhase,
        gait: gait,
        tint: tint,
      );
      return;
    }
    if (SmallFaunaModels.supports(species)) {
      SmallFaunaModels.draw(
        c,
        species,
        x,
        y,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        gaitPhase: gaitPhase,
        gait: gait,
        hopPhase: hopPhase,
        tint: tint,
      );
      return;
    }
    if (PlainsModels.supports(species)) {
      PlainsModels.draw(
        c,
        species,
        x,
        y,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        gaitPhase: gaitPhase,
        gait: gait,
        tint: tint,
      );
      return;
    }
    if (FelineModels.supports(species)) {
      FelineModels.draw(
        c,
        species,
        x,
        y,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        gaitPhase: gaitPhase,
        gait: gait,
        tint: tint,
      );
      return;
    }
    if (NorthernModels.supports(species)) {
      NorthernModels.draw(
        c,
        species,
        x,
        y,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        gaitPhase: gaitPhase,
        gait: gait,
        hopPhase: hopPhase,
        tint: tint,
      );
      return;
    }
    if (UngulateModels.supports(species)) {
      UngulateModels.draw(
        c,
        species,
        x,
        y,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        gaitPhase: gaitPhase,
        gait: gait,
        tint: tint,
      );
      return;
    }
    if (ForestModels.supports(species)) {
      ForestModels.draw(
        c,
        species,
        x,
        y,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        gaitPhase: gaitPhase,
        gait: gait,
        tint: tint,
      );
      return;
    }
    if (WoodlandModels.supports(species)) {
      WoodlandModels.draw(
        c,
        species,
        x,
        y,
        dir,
        age: age,
        fall: fall,
        swim: swim,
        grazing: grazing,
        stride: stride,
        gaitPhase: gaitPhase,
        gait: gait,
        hopPhase: hopPhase,
        mousing: mousing,
        tint: tint,
      );
      return;
    }
    final young = (age < 1 ? 0.6 : 1.0) * animalModelScale(species);
    final swimming = swim && fall <= 0;
    final facing = dir & 3;
    final sign = facing == 1 || facing == 2 ? -1.0 : 1.0;
    final slope = facing < 2 ? 0.23 : -0.23;
    c.save();
    c.translate(x, y - fall);
    if (swimming) {
      c.clipRect(const Rect.fromLTRB(-30, -40, 30, 0));
      c.translate(0, (species == Species.boar ? 2.0 : 4.5) * young);
    }
    _matrix.fillRange(0, 16, 0);
    _matrix[0] = sign * young;
    _matrix[1] = slope * young;
    _matrix[5] = young;
    _matrix[10] = 1;
    _matrix[15] = 1;
    c.transform(_matrix);
    gait = gait?.scaled(young, young);
    gait = gait?.stretchBody(c);
    if (swimming || fall > 0) {
      grazing = 0;
      stride = 0;
      gaitPhase = null;
    }
    if (grazing > 0) gaitPhase = null;
    final boar = species == Species.boar;
    final horse = species == Species.wildHorse;
    // Lower the boar's body while its hooves stay on the ground.
    final lowered = boar && !swimming ? 1.1 : 0.0;
    c.translate(0, lowered);
    final coat = tint(
      boar
          ? 0xff62504a
          : horse
          ? 0xffa55f37
          : 0xffad7949,
    );
    final light = tint(
      boar
          ? 0xff8b7461
          : horse
          ? 0xffd69c63
          : 0xffd5ac70,
    );
    final dark = tint(
      boar
          ? 0xff3e3634
          : horse
          ? 0xff593b2f
          : 0xff755038,
    );
    final ink = _ink
      ..isAntiAlias = true
      ..blendMode = BlendMode.srcOver;
    void fill(Path p, Color color) {
      ink
        ..color = color
        ..style = PaintingStyle.fill;
      c.drawPath(p, ink);
    }

    void shape(List<Offset> points, Color color) {
      final p = _path
        ..reset()
        ..addPolygon(points, true);
      fill(p, color);
    }

    void poly(List<double> points, Color color) => shape([
      for (var i = 0; i < points.length; i += 2)
        Offset(points[i], points[i + 1]),
    ], color);
    void line(List<double> points, Color color, double width) {
      final p = _path
        ..reset()
        ..moveTo(points[0], points[1]);
      for (var i = 2; i < points.length; i += 2) {
        p.lineTo(points[i], points[i + 1]);
      }
      c.drawPath(
        p,
        ink
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      ink.style = PaintingStyle.fill;
    }

    void leg(double hip, double ground, bool far, double phase) {
      ground -= lowered;
      final top = boar ? -3.5 : -5.4;
      final step = gaitPhase == null
          ? null
          : GaitMotion.foot(
              species,
              gaitPhase,
              fore: hip > 0,
              far: far,
              frame: gait,
            ).at(
              Offset(hip + (far ? -.65 : 0), ground),
              reach: boar ? .45 : 1.15,
              clearance: boar ? .45 : .8,
            );
      final swing = (step?.swing ?? stride * phase) * (boar ? 0.45 : 1.15);
      ground -= (step?.lift ?? 0) * (boar ? .45 : .8);
      final shift = far ? -.65 : 0.0;
      poly([
        hip + shift - .5,
        top,
        hip + shift + .55,
        top + .15,
        hip + shift + .35 + swing * .35,
        top * .48,
        hip + shift + swing + .25,
        ground,
        hip + shift + swing - .4,
        ground,
        hip + shift - .25 + swing * .25,
        top * .47,
      ], far ? dark : coat);
      line(
        [hip + shift + swing - .35, ground, hip + shift + swing + .35, ground],
        dark,
        boar ? 0.55 : .5,
      );
    }

    leg(-3, -.7, true, 1);
    leg(2.2, -.7, true, -1);
    if (boar) {
      poly([
        -5,
        -3.5,
        -5.2,
        -5.2,
        -3.8,
        -6.9,
        -1.2,
        -7.4,
        1.4,
        -7,
        3.3,
        -5.8,
        3.7,
        -3.7,
        1.5,
        -2.6,
        -2.9,
        -2.8,
      ], coat);
      poly([
        -4.6,
        -5.4,
        -3.6,
        -6.7,
        -1.2,
        -7.1,
        1.6,
        -6.6,
        2.3,
        -5.7,
        -1.7,
        -5.8,
      ], light);
      line([-3.5, -6.8, -2.5, -7.5, -1, -7.6, .5, -7.3], dark, .5);
      line([-4.7, -4.2, -5.7, -4.1, -5.9, -4.8], dark, .45);
    } else {
      final angle = grazing * 1.85;
      final cosine = math.cos(angle), sine = math.sin(angle);
      double headX(double x, double y) => 2.1 + x * cosine - y * sine;
      double headY(double x, double y) => -6.8 + x * sine + y * cosine;
      // The shoulder has no separate front edge: it flows into the neck.
      final body = _path
        ..reset()
        ..moveTo(-4.9, -5.6)
        ..cubicTo(-5.5, -8.4, -2.8, -9, -.2, -8.3)
        ..cubicTo(
          1,
          -8,
          headX(.2, -5.2),
          headY(.2, -5.2),
          headX(1.1, -5.5),
          headY(1.1, -5.5),
        )
        ..lineTo(headX(2.5, -5.7), headY(2.5, -5.7))
        ..lineTo(headX(3.2, -4.5), headY(3.2, -4.5))
        ..cubicTo(headX(2.8, -3.4), headY(2.8, -3.4), 3.5, -4.8, 2.2, -5.1)
        ..cubicTo(1.3, -4.6, -1.6, -4.6, -3.1, -5.4)
        ..close();
      fill(body, coat);
      c.save();
      c.clipPath(body);
      fill(
        _path
          ..reset()
          ..moveTo(-4.5, -7.5)
          ..lineTo(-3.5, -8.2)
          ..lineTo(-1.6, -8.1)
          ..cubicTo(.5, -7.5, 1.5, -6.8, headX(2.1, -4.4), headY(2.1, -4.4))
          ..lineTo(headX(2.5, -4), headY(2.5, -4))
          ..cubicTo(headX(1.8, -2.8), headY(1.8, -2.8), 1.5, -6.5, -2, -7.2)
          ..close(),
        light,
      );
      if (horse) {
        fill(
          _path
            ..reset()
            ..moveTo(-.2, -8.3)
            ..cubicTo(
              1,
              -8,
              headX(.2, -5.2),
              headY(.2, -5.2),
              headX(1.1, -5.5),
              headY(1.1, -5.5),
            )
            ..lineTo(headX(1.8, -6.1), headY(1.8, -6.1))
            ..lineTo(headX(1.5, -4.8), headY(1.5, -4.8))
            ..cubicTo(headX(.6, -2.5), headY(.6, -2.5), 1, -7.8, -.2, -8.3)
            ..close(),
          dark,
        );
      }
      c.restore();
      if (horse) {
        final tail = _path
          ..reset()
          ..moveTo(-4.5, -7.5)
          ..cubicTo(-6, -7, -5.1, -3, -6.5, -2.1)
          ..lineTo(-5.2, -2.2)
          ..cubicTo(-4.1, -3.7, -4.6, -5.6, -3.9, -6.7)
          ..close();
        fill(tail, dark);
      } else {
        poly([-4.6, -6.4, -5.9, -5.7, -5.7, -4.9, -4.2, -5.5], light);
      }
    }
    leg(-3, 0, false, -1);
    leg(2.15, 0, false, 1);
    c.save();
    c.translate(2.1, boar ? -4.8 : -6.8);
    final neckAngle = grazing * (boar ? .85 : 1.85);
    c.rotate(neckAngle);
    if (boar) {
      poly([
        -.5,
        -1.3,
        1.2,
        -1.9,
        2.6,
        -.9,
        4.4,
        .1,
        4.5,
        1.1,
        3.2,
        1.6,
        1.3,
        1,
        .1,
        .4,
      ], coat);
      poly([3.6, .1, 4.8, .3, 4.8, 1.1, 3.7, 1.3], light);
      poly([.3, -1, 0, -3, 1.5, -2.4, 1.8, -1.1], dark);
      poly([2.3, 1, 2.8, .2, 3, .9], tint(0xffeee1bd));
      c.drawCircle(const Offset(2, -.7), .2, ink..color = tint(0xff241e1c));
    } else {
      poly([
        1.4,
        -5.7,
        2.6,
        -6.2,
        3.7,
        -5.6,
        4.8,
        -3.8,
        4.3,
        -3,
        3.2,
        -3.3,
        2.3,
        -4.6,
        1.3,
        -4.4,
      ], coat);
      poly([3.7, -4.3, 4.8, -3.8, 4.3, -3, 3.5, -3.4], horse ? dark : light);
      poly([1.4, -5.5, .6, -6.6, .5, -7.5, 1.6, -6.9, 2.1, -5.8], coat);
      poly([2.4, -6, 2.7, -7.7, 3.3, -7.1, 3, -5.8], light);
      c.drawCircle(const Offset(3, -5.35), .19, ink..color = tint(0xff30241c));
      if (!horse && age >= 2) {
        final horn = tint(0xff685744);
        line([1.6, -6.1, .8, -7.8, .3, -9.6, -.4, -10.4], horn, .35);
        line([.6, -8.6, -.6, -9.2, -1.1, -10], horn, .32);
        line([.15, -9.8, .5, -10.7], horn, .3);
        line([2.4, -6.2, 2.6, -8, 3.2, -9.7, 3, -10.5], horn, .35);
        line([2.8, -8.7, 4, -9.1, 4.5, -10], horn, .32);
      }
    }
    c.restore();
    c.restore();
  }
}
