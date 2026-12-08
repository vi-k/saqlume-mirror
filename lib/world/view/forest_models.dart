import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_scale.dart';
import 'gait_motion.dart';

/// Bear, beaver and roe deer in the same map units as WoodlandModels.
abstract final class ForestModels {
  static bool supports(Species species) => switch (species) {
    Species.brownBear || Species.beaver || Species.roeDeer => true,
    _ => false,
  };

  static final _path = Path();
  static final _ink = Paint();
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
    required Color Function(int argb) tint,
    double? gaitPhase,
    GaitFrame? gait,
  }) {
    assert(supports(species));
    final bear = species == Species.brownBear;
    final beaver = species == Species.beaver;
    final roe = species == Species.roeDeer;
    final young = (age < 1 ? .6 : 1.0) * animalModelScale(species);
    final swimming = swim && fall <= 0;
    c.save();
    c.translate(x, y - fall);
    if (swimming) {
      c.clipRect(const Rect.fromLTRB(-30, -30, 30, 0));
      c.translate(
        0,
        (beaver
                ? 1.7
                : roe
                ? 4.2
                : 3.1) *
            young,
      );
    }
    final facing = dir & 3;
    _matrix.fillRange(0, 16, 0);
    _matrix[0] = (facing == 1 || facing == 2 ? -1 : 1) * young;
    _matrix[1] = (facing < 2 ? .23 : -.23) * young;
    _matrix[5] = young;
    _matrix[10] = 1;
    _matrix[15] = 1;
    c.transform(_matrix);
    gait = gait?.scaled(young, young);
    gait = gait?.stretchBody(c);
    if (swim || fall > 0) {
      grazing = 0;
      stride = 0;
    }
    final coat = tint(switch (species) {
      Species.brownBear => 0xff795439,
      Species.beaver => 0xff805936,
      _ => 0xffb57b43,
    });
    final light = tint(switch (species) {
      Species.brownBear => 0xffaa8053,
      Species.beaver => 0xffb78b55,
      _ => 0xffe6c38b,
    });
    final dark = tint(switch (species) {
      Species.brownBear => 0xff443126,
      Species.beaver => 0xff4c392b,
      _ => 0xff654831,
    });
    final ink = _ink
      ..isAntiAlias = true
      ..blendMode = BlendMode.srcOver;
    void fill(Path path, Color color) {
      ink
        ..color = color
        ..style = PaintingStyle.fill;
      c.drawPath(path, ink);
    }

    void poly(List<double> points, Color color) {
      final path = _path
        ..reset()
        ..moveTo(points[0], points[1]);
      for (var i = 2; i < points.length; i += 2) {
        path.lineTo(points[i], points[i + 1]);
      }
      fill(path..close(), color);
    }

    void oval(double x, double y, double rx, double ry, Color color) {
      fill(
        _path
          ..reset()
          ..addOval(Rect.fromLTRB(x - rx, y - ry, x + rx, y + ry)),
        color,
      );
    }

    void line(List<double> points, Color color, double width) {
      final path = _path
        ..reset()
        ..moveTo(points[0], points[1]);
      for (var i = 2; i < points.length; i += 2) {
        path.lineTo(points[i], points[i + 1]);
      }
      c.drawPath(
        path,
        ink
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      ink.style = PaintingStyle.fill;
    }

    final rear = beaver
        ? -2.3
        : bear
        ? -3.7
        : -2.8;
    final front = beaver
        ? 1.7
        : bear
        ? 2.8
        : 2.0;
    final walking = gaitPhase != null && grazing == 0 && !swim && fall <= 0;
    void leg(double hip, bool far, double phase) {
      if (walking) {
        final fore = hip > 0;
        final foot =
            GaitMotion.foot(
              species,
              gaitPhase,
              fore: fore,
              far: far,
              frame: gait,
            ).at(
              Offset(hip + (far ? -.55 : 0), far ? -.55 : 0),
              reach: roe
                  ? 1
                  : beaver
                  ? .4
                  : .7,
              clearance: roe
                  ? .85
                  : beaver
                  ? .4
                  : .5,
            );
        final root = hip + (far ? -.55 : 0.0);
        final top = roe
            ? -5.2
            : beaver
            ? -1.9
            : -3.8;
        final half = roe
            ? .3
            : bear
            ? .85
            : .5;
        final reach =
            foot.swing *
            (roe
                ? 1.0
                : beaver
                ? .4
                : .7);
        final lift =
            foot.lift *
            (roe
                ? .85
                : beaver
                ? .4
                : .5);
        final sole = (far ? -.55 : 0.0) - lift;
        final toe = root + reach;
        // Elbow folds back; the hind knee points forward above a rear hock.
        final joint = root + (fore ? -.3 : .5) + reach * .3;
        final jointY = top * .48 - lift * .25;
        final ankle = toe - (fore ? .05 : .3);
        final color = far ? dark : coat;
        poly([
          root - half,
          top,
          root + half,
          top,
          joint + half * .7,
          jointY,
          ankle + half * .5,
          sole - .45,
          toe + half * .6,
          sole - .2,
          toe - half * .6,
          sole - .2,
          ankle - half * .5,
          sole - .45,
          joint - half * .7,
          jointY,
        ], color);
        final paw = roe
            ? .35
            : bear
            ? 1.0
            : .8;
        poly([
          toe - paw * .65,
          sole - .35,
          toe + paw * .55,
          sole - .35,
          toe + paw,
          sole - .15,
          toe + paw,
          sole,
          toe - paw * .65,
          sole,
        ], roe ? dark : color);
        return;
      }

      var top = roe
          ? -5.2
          : beaver
          ? -1.9
          : -3.8;
      var ground = far ? -.55 : 0.0;
      final held = beaver && hip > 0 ? grazing : 0.0;
      top -= held * 3.4;
      ground = ground * (1 - held) - 4.2 * held;
      final swing =
          stride *
          phase *
          (roe
              ? 1.0
              : beaver
              ? .35
              : .7);
      final shift = far ? -.55 : 0.0;
      final half = roe
          ? .3
          : bear
          ? .85
          : .5;
      poly([
        hip + shift - half,
        top,
        hip + shift + half,
        top,
        hip + shift + half * .7 + swing * .4,
        top * .4 * (1 - held) + (-4.1) * held,
        hip + shift + swing + half,
        ground,
        hip + shift + swing - half,
        ground,
        hip + shift - half * .7 + swing * .2,
        top * .45 * (1 - held) + (-4.1) * held,
      ], far ? dark : coat);
      if (roe) {
        line(
          [
            hip + shift + swing - .25,
            ground,
            hip + shift + swing + .35,
            ground,
          ],
          dark,
          .45,
        );
      } else {
        oval(
          hip + shift + swing + .25,
          ground - .2,
          bear
              ? 1.0
              : beaver
              ? .85
              : .7,
          .35,
          far ? dark : coat,
        );
      }
    }

    leg(rear, true, 1);
    leg(front, true, -1);
    if (beaver) {
      // A broad paddle, attached behind the rump and lying along the ground.
      fill(
        _path
          ..reset()
          ..moveTo(-2.9, -2.4)
          ..cubicTo(-4.6, -2.8, -7.9, -2.6, -8.1, -1.5)
          ..cubicTo(-8.3, -.2, -5.3, .15, -3.1, -1)
          ..close(),
        dark,
      );
      line([-7.2, -1.6, -4.5, -1.5], coat, .28);
    } else if (bear) {
      oval(-5.2, -4.4, .55, .55, coat);
    }

    final body = _path..reset();
    if (bear) {
      body
        ..moveTo(-5.3, -3.1)
        ..cubicTo(-6.4, -7, -3.7, -8.3, -.9, -7.5)
        ..cubicTo(.5, -10.1, 3.2, -9.2, 3.9, -6.5)
        ..lineTo(4, -3.3)
        ..cubicTo(1.9, -2, -2.9, -1.9, -5.3, -3.1)
        ..close();
      fill(body, coat);
      fill(
        _path
          ..reset()
          ..moveTo(-4.5, -6.6)
          ..cubicTo(-2.4, -7.6, -.6, -6.3, .4, -7.8)
          ..cubicTo(1.4, -8.7, 2.6, -8.1, 3, -7)
          ..cubicTo(.7, -6.4, -2.6, -5.6, -4.5, -6.6)
          ..close(),
        light,
      );
    } else if (beaver) {
      body
        ..moveTo(-3.7, -1.4)
        ..cubicTo(
          -5.3,
          -3.7,
          -3.2,
          -5.8 - 1.6 * grazing,
          -.8,
          -5 - 2.8 * grazing,
        )
        ..cubicTo(
          1.4,
          -4.8 - 2.6 * grazing,
          2.6,
          -3.4 - 2.4 * grazing,
          2.7 - 1.5 * grazing,
          -2 - 1.6 * grazing,
        )
        ..cubicTo(1.2, -.6, -1.4, -.6, -3.7, -1.4)
        ..close();
      fill(body, coat);
      oval(-2.1, -2.3, 1.4, 1.2, coat);
      poly([-3.1, -4.1, -1.7, -4.7, .2, -4.1, 1.1, -3.2, -.8, -3.7], light);
    } else {
      body
        ..moveTo(-3.9, roe ? -4.8 : -3.2)
        ..cubicTo(-4.6, -7.1, -2.4, -7.8, -.5, -6.8)
        ..lineTo(2.5, roe ? -7 : -6.6)
        ..lineTo(2.8, roe ? -5.1 : -3.5)
        ..cubicTo(
          .9,
          roe ? -4.2 : -2.8,
          -1.9,
          roe ? -4.5 : -2.5,
          -3.9,
          roe ? -4.8 : -3.2,
        )
        ..close();
      fill(body, coat);
      oval(-3.4, -5.2, .65, 1.0, light);
    }
    leg(rear, false, -1);
    leg(front, false, 1);

    c.save();
    c.translate(
      beaver
          ? 1.6 - .7 * grazing
          : bear
          ? 3.1
          : 2.0,
      beaver
          ? -3 - 3 * grazing
          : bear
          ? -6.2
          : roe
          ? -6.5
          : -5.5,
    );
    final angle =
        grazing *
        (roe
            ? 1.85
            : beaver
            ? .05
            : .9);
    c.rotate(angle);
    if (roe) {
      final ca = math.cos(angle), sa = math.sin(angle);
      Offset anchor(double x, double y) =>
          Offset(x * ca + y * sa, -x * sa + y * ca);
      final back = anchor(-.7 - 1.2 * grazing, .8 - 1.2 * grazing);
      final crest = anchor(-.05 + grazing, -2.2 + 2 * grazing);
      final front = anchor(.7, .5 + grazing);
      fill(
        _path
          ..reset()
          ..moveTo(back.dx, back.dy)
          ..cubicTo(crest.dx, crest.dy, .4, -4.5, 1.1, -4.9)
          ..lineTo(2.1, -4.9)
          ..lineTo(2.4, -3.9)
          ..quadraticBezierTo(1.2, -1.8, front.dx, front.dy)
          ..close(),
        coat,
      );
      c.save();
      c.clipPath(_path);
      final bibRoot = anchor(.5, -.4);
      final bibEnd = anchor(.9, -.2);
      fill(
        _path
          ..reset()
          ..moveTo(bibRoot.dx, bibRoot.dy)
          ..quadraticBezierTo(1.3, -3.1, 1.9, -4)
          ..quadraticBezierTo(1.6, -2.1, bibEnd.dx, bibEnd.dy)
          ..close(),
        light,
      );
      c.restore();
      poly([
        1.1,
        -4.9,
        2.2,
        -5.5,
        3.1,
        -4.9,
        4.1,
        -3.6,
        3.8,
        -3,
        2.8,
        -3.3,
        1.4,
        -4,
      ], coat);
      poly([1.3, -4.6, -.25, -5.3, -.6, -6.4, .65, -6, 1.7, -5], coat);
      poly([2.1, -5, 2.6, -6.7, 3.2, -6.4, 2.9, -5.2], light);
      if (age >= 2) {
        final antler = tint(0xffd2bd91);
        line([1.4, -5.3, 1.1, -6.8, .9, -7.8], antler, .3);
        line([1.1, -6.7, .35, -7.1], antler, .25);
        line([2, -5.5, 2.1, -7, 2.45, -8], antler, .3);
        line([2.15, -7.1, 2.85, -7.4], antler, .25);
      }
      oval(2.8, -4.6, .17, .17, dark);
      oval(3.85, -3.4, .25, .22, dark);
    } else {
      oval(.7, -.15, bear ? 1.9 : 1.45, bear ? 1.6 : 1.2, coat);
      oval(bear ? 2.2 : 1.6, .45, bear ? 1.35 : 1.0, .65, light);
      oval(
        bear ? -.2 : .0,
        bear ? -1.6 : -1.2,
        bear ? .65 : .45,
        bear ? .7 : .45,
        coat,
      );
      oval(
        bear ? 1.3 : 1.1,
        bear ? -1.65 : -1.3,
        bear ? .6 : .4,
        bear ? .65 : .4,
        coat,
      );
      oval(bear ? -.2 : .0, bear ? -1.6 : -1.2, .28, .3, dark);
      oval(bear ? 1.5 : 1.3, -.6, .2, .2, dark);
      oval(bear ? 3.2 : 2.45, .2, .35, .3, dark);
      if (beaver) {
        poly([1.9, .8, 2.45, .8, 2.4, 1.35, 1.95, 1.3], light);
      }
    }
    c.restore();
    if (beaver && grazing > 0) {
      final g = grazing;
      line([1.6, -4.1 * g, 3.1, -4.8 * g], tint(0xff947044), .55 * g);
      line([2.1, -4.35 * g, 2.6, -3.9 * g], light, .18 * g);
      oval(1.9, -4.2 * g, .4, .32, coat);
      oval(2.55, -4.5 * g, .38, .3, coat);
    }
    c.restore();
  }
}
