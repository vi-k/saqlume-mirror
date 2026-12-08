import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_scale.dart';
import 'gait_motion.dart';
import 'hare_motion.dart';

/// Northern mammals drawn in the same map units as ForestModels.
abstract final class NorthernModels {
  static bool supports(Species species) => switch (species) {
    Species.polarBear ||
    Species.arcticFox ||
    Species.wolverine ||
    Species.mountainHare => true,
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
    double? hopPhase,
    double? gaitPhase,
    GaitFrame? gait,
  }) {
    assert(supports(species));
    final bear = species == Species.polarBear;
    final fox = species == Species.arcticFox;
    final wolverine = species == Species.wolverine;
    final hare = species == Species.mountainHare;
    final motion =
        hare && hopPhase != null && grazing == 0 && !swim && fall <= 0
        ? HareMotion.at(hopPhase)
        : null;
    if (motion != null) stride = 0;
    final young = (age < 1 ? .6 : 1.0) * animalModelScale(species);
    c.save();
    c.translate(x, y - fall);
    if (swim && fall <= 0) {
      c.clipRect(const Rect.fromLTRB(-30, -30, 30, 0));
      c.translate(0, (bear ? 3.0 : 1.9) * young);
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
    motion?.apply(c);
    if (swim || fall > 0) {
      grazing = 0;
      stride = 0;
    }
    if (hare) c.scale(1, 1 - grazing * .2);
    final coat = tint(
      wolverine
          ? 0xff514033
          : bear
          ? 0xffe9e4cf
          : 0xffe6e9e4,
    );
    final light = tint(wolverine ? 0xffc7ac78 : 0xfffaf6e6);
    final shade = tint(
      wolverine
          ? 0xff302b29
          : bear
          ? 0xffb8bbaa
          : 0xffaebec0,
    );
    final dark = tint(0xff30383b);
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

    final rear = bear
        ? -4.0
        : hare
        ? -2.1
        : -2.8;
    final front = bear
        ? 3.2
        : hare
        ? 1.8
        : 2.3;
    final walking =
        !hare && gaitPhase != null && grazing == 0 && !swim && fall <= 0;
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
              reach: bear ? .7 : .65,
              clearance: bear ? .5 : .6,
            );
        final root = hip + (far ? -.55 : 0.0);
        final top = bear ? -4.0 : -2.8;
        final half = bear
            ? .85
            : wolverine
            ? .7
            : .42;
        final reach = foot.swing * (bear ? .7 : .65);
        final lift = foot.lift * (bear ? .5 : .6);
        final sole = (far ? -.55 : 0.0) - lift;
        final toe = root + reach;
        // Elbow folds back; the hind knee points forward above a rear hock.
        final joint = root + (fore ? -.3 : .5) + reach * .3;
        final jointY = top * .48 - lift * .25;
        final ankle = toe - (fore ? .05 : .3);
        final color = far ? shade : coat;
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
        final paw = bear
            ? 1.1
            : wolverine
            ? .95
            : .65;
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
        ], color);
        return;
      }

      if (motion != null) {
        final hind = hip < 0;
        final shift = far ? -.5 : 0.0;
        final ground = far ? -.55 : 0.0;
        var reach = hind ? motion.hindReach : motion.foreReach;
        var lift = hind ? motion.hindLift : motion.foreLift;
        if (gait != null) {
          final planted = gait.foot(
            fore: !hind,
            far: far,
            rest: Offset(hip + shift, ground),
            lift: hind ? 1.5 : 1,
          );
          reach = planted.dx - hip - shift;
          lift = ground - planted.dy;
        }
        final foot = motion.toBody(hip + shift + reach, ground - lift);
        final root = Offset(hip + shift, -2.8);
        final color = far ? shade : coat;
        if (hind) {
          // The knee folds forward; the hock folds back above the long foot.
          final knee = Offset(
            root.dx + .8 + reach * .28,
            root.dy + .9 - lift * .15,
          );
          final hock = motion.toBody(
            hip + shift + reach - .65,
            ground - lift - .65,
          );
          poly([
            root.dx - .45,
            root.dy,
            knee.dx + .45,
            knee.dy - .15,
            hock.dx + .22,
            hock.dy,
            foot.dx + .15,
            foot.dy - .12,
            foot.dx - .3,
            foot.dy - .12,
            hock.dx - .3,
            hock.dy,
            knee.dx - .4,
            knee.dy + .45,
            root.dx - .65,
            root.dy + .3,
          ], color);
          final thigh = knee - root;
          final center = (root + knee) / 2;
          c.save();
          c.translate(center.dx, center.dy);
          c.rotate(thigh.direction);
          oval(0, 0, thigh.distance / 2 + .65, 1.05, shade);
          if (!far) {
            oval(-.12, -.1, thigh.distance / 2 + .53, .93, coat);
          }
          c.restore();
        } else {
          final elbow = Offset(root.dx - .25, (root.dy + foot.dy) / 2);
          poly([
            root.dx - .3,
            root.dy,
            root.dx + .35,
            root.dy,
            elbow.dx + .25,
            elbow.dy,
            foot.dx + .2,
            foot.dy - .15,
            foot.dx - .25,
            foot.dy - .15,
            elbow.dx - .3,
            elbow.dy,
          ], color);
        }
        // Transform the entire sole back, so body pitch cannot tilt contact.
        final heel = motion.toBody(
          hip + shift + reach - (hind ? .7 : .25),
          ground - lift,
        );
        final toe = motion.toBody(
          hip + shift + reach + (hind ? 1.05 : .5),
          ground - lift,
        );
        final upperToe = motion.toBody(
          hip + shift + reach + (hind ? .85 : .4),
          ground - lift - .35,
        );
        final upperHeel = motion.toBody(
          hip + shift + reach - (hind ? .6 : .25),
          ground - lift - .4,
        );
        poly([
          heel.dx,
          heel.dy,
          toe.dx,
          toe.dy,
          upperToe.dx,
          upperToe.dy,
          upperHeel.dx,
          upperHeel.dy,
        ], color);
        return;
      }

      final top = bear ? -4.0 : -2.8;
      final shift = far ? -.55 : 0.0;
      final ground =
          (far ? -.65 : 0.0) - (hare ? stride.clamp(0.0, 1.0) * .9 : 0.0);
      final swing =
          stride *
          phase *
          (bear
              ? .7
              : hare
              ? .85
              : .65);
      final half = bear
          ? .85
          : wolverine
          ? .7
          : .42;
      poly([
        hip + shift - half,
        top,
        hip + shift + half,
        top,
        hip + shift + half * .7 + swing * .4,
        -1.3,
        hip + shift + swing + half,
        ground - .2,
        hip + shift + swing - half,
        ground - .2,
        hip + shift - half * .6 + swing * .2,
        -1.2,
      ], far ? shade : coat);
      oval(
        hip + shift + swing + .25,
        ground - .25,
        bear
            ? 1.1
            : wolverine
            ? .95
            : hare
            ? .85
            : .65,
        .32,
        far ? shade : coat,
      );
    }

    leg(rear, true, 1);
    leg(front, true, -1);
    if (bear) {
      oval(-6.0, -4.4, .55, .55, shade);
    } else if (fox) {
      // A heavy brush, broad at the root and curled down behind the rump.
      fill(
        _path
          ..reset()
          ..moveTo(-2.8, -4.8)
          ..cubicTo(-5.4, -6.4, -7.8, -5.2, -8.4, -3.1)
          ..cubicTo(-8.9, -1.8, -8.3, -.8, -7.5, -.5)
          ..cubicTo(-5.4, -.3, -3.9, -1.8, -3.0, -3.1)
          ..close(),
        shade,
      );
      fill(
        _path
          ..reset()
          ..moveTo(-3.5, -4.7)
          ..cubicTo(-5.6, -5.5, -7.2, -4.5, -7.8, -2.6)
          ..lineTo(-7.5, -.5)
          ..cubicTo(-5.7, -.7, -4.0, -2.5, -3.5, -4.7)
          ..close(),
        light,
      );
    } else if (wolverine) {
      fill(
        _path
          ..reset()
          ..moveTo(-3.5, -4.8)
          ..cubicTo(-5.2, -5.5, -6.8, -4.1, -6.3, -1.8)
          ..lineTo(-5.3, -1.2)
          ..lineTo(-5.4, -2.6)
          ..lineTo(-3.5, -3.2)
          ..close(),
        shade,
      );
    } else {
      oval(-3.7, -2.4, .9, .85, light);
    }

    if (bear) {
      final angle = grazing * .75;
      final cosine = math.cos(angle), sine = math.sin(angle);
      double hx(double x, double y) => 2.4 + x * cosine - (y + 1.4) * sine;
      double hy(double x, double y) => -6.1 + x * sine + (y + 1.4) * cosine;
      // The back flows into the moving neck and head as one silhouette.
      final body = _path
        ..reset()
        ..moveTo(-5.9, -3.0)
        ..cubicTo(-7.0, -6.1, -5.1, -8.6, -2.7, -8.2)
        ..cubicTo(
          -.8,
          -8.0,
          hx(1.1, -3.1),
          hy(1.1, -3.1),
          hx(2.7, -3.3),
          hy(2.7, -3.3),
        )
        ..cubicTo(
          hx(4.2, -3.8),
          hy(4.2, -3.8),
          hx(5.2, -3.0),
          hy(5.2, -3.0),
          hx(5.7, -2.0),
          hy(5.7, -2.0),
        )
        ..lineTo(hx(7.5, -1.4), hy(7.5, -1.4))
        ..lineTo(hx(7.5, -.5), hy(7.5, -.5))
        ..lineTo(hx(5.7, -.1), hy(5.7, -.1))
        ..lineTo(hx(4.1, -.8), hy(4.1, -.8))
        ..cubicTo(hx(2.8, -.4), hy(2.8, -.4), 4.1, -3.1, 2.8, -2.8)
        ..cubicTo(.7, -2.0, -2.9, -1.9, -5.9, -3.0)
        ..close();
      fill(body, coat);
      c.save();
      c.clipPath(body);
      fill(
        _path
          ..reset()
          ..moveTo(-5.6, -6.4)
          ..cubicTo(-3.4, -8.4, -.3, -6.8, hx(3.3, -3.0), hy(3.3, -3.0))
          ..lineTo(hx(4.7, -2.5), hy(4.7, -2.5))
          ..cubicTo(hx(3.1, -2.2), hy(3.1, -2.2), 1.2, -5.8, -.3, -6.2)
          ..cubicTo(-1.5, -6.0, -3.4, -6.0, -5.6, -6.4)
          ..close(),
        light,
      );
      poly([-4.9, -3.7, -.7, -3.1, 2.8, -3.9, 2.3, -2.8, -3.9, -2.7], shade);
      c.restore();
    } else if (hare) {
      fill(
        _path
          ..reset()
          ..moveTo(-3.6, -1.5)
          ..cubicTo(
            -5.1,
            -4.8 - (motion?.arch ?? 0) * .35,
            -2.8,
            -7.3 - (motion?.arch ?? 0) * .5,
            -.9,
            -6.3,
          )
          ..cubicTo(.5, -5.8, 1.8, -5.1, 2.6, -3.7)
          ..lineTo(2.4, -1.5)
          ..cubicTo(.7, -.7, -2.1, -.7, -3.6, -1.5)
          ..close(),
        coat,
      );
      if (motion == null) {
        oval(-1.8, -3.0, 2.0, 1.9, shade);
        oval(-2.0, -3.3, 1.8, 1.8, coat);
      }
      poly([-3.3, -4.7, -2.4, -5.7, -1.2, -5.8, .7, -4.5, -.8, -4.8], light);
    } else {
      fill(
        _path
          ..reset()
          ..moveTo(-4.1, -2.5)
          ..cubicTo(-5.0, -5.2, -2.9, -6.9, -.8, -6.3)
          ..cubicTo(.7, -6.4, 2.8, -6.6, 3.6, -4.6)
          ..lineTo(3.2, -2.4)
          ..cubicTo(1.5, -1.3, -2.7, -1.4, -4.1, -2.5)
          ..close(),
        coat,
      );
      if (wolverine) {
        // The pale saddle splits into flank bands, leaving a dark back.
        fill(
          _path
            ..reset()
            ..moveTo(-3.9, -4.8)
            ..cubicTo(-3.2, -6.2, -1.5, -6.5, -.4, -6.0)
            ..lineTo(-1.1, -5.4)
            ..cubicTo(-2.6, -5.6, -3.1, -4.4, -2.8, -3.6)
            ..cubicTo(-1.0, -4.0, .9, -4.4, 2.9, -4.5)
            ..lineTo(3.3, -3.6)
            ..cubicTo(.9, -3.3, -1.0, -2.5, -3.4, -2.8)
            ..close(),
          light,
        );
        poly([-3.6, -4.8, -2.9, -5.3, -2.9, -3.7, -3.5, -3.1], coat);
      } else {
        poly([
          -3.7,
          -4.8,
          -2.5,
          -5.8,
          -.7,
          -5.9,
          2.5,
          -5.4,
          1.7,
          -4.7,
          -.9,
          -5.0,
        ], light);
        poly([-.8, -2.4, 1.9, -3.4, 3.0, -3.1, 2.5, -2.1, .3, -1.9], shade);
      }
    }
    leg(rear, false, hare ? 1 : -1);
    leg(front, false, hare ? -1 : 1);
    if (grazing > 0 && !bear) {
      oval(
        bear
            ? 2.4
            : hare
            ? 1.5
            : 2.5,
        bear
            ? -5.5
            : hare
            ? -4.1
            : -4.5,
        (bear ? 1.5 : 1) * grazing,
        (bear ? 1.7 : 1.1) * grazing,
        coat,
      );
    }

    c.save();
    c.translate(
      bear
          ? 2.4
          : hare
          ? 1.5
          : 2.5,
      bear
          ? -6.1
          : hare
          ? -4.1
          : -4.5,
    );
    c.rotate(
      grazing *
          (bear
              ? .75
              : hare
              ? .8
              : .95),
    );
    if (bear) {
      // Features follow the same pivot used by the continuous body contour.
      c.translate(0, 1.4);
      oval(3.0, -3.05, .62, .65, coat);
      oval(3.0, -3.1, .29, .32, shade);
      poly([5.1, -1.1, 7.3, -1.1, 7.4, -.5, 5.7, -.4], light);
      oval(7.35, -1.1, .35, .3, dark);
      oval(4.7, -2.0, .19, .2, dark);
      line([6.0, -.25, 6.8, -.25], shade, .17);
    } else if (hare) {
      // Long ears retain black tips even against a white winter coat.
      // Each root follows the lowered head while its ear stays raised.
      c.save();
      c.translate(0, -1.7);
      c.rotate(-grazing * .8);
      c.translate(0, 1.7);
      fill(
        _path
          ..reset()
          ..moveTo(-.5, -1.6)
          ..cubicTo(-1.8, -3.7, -2.0, -6.6, -1.1, -7.0)
          ..cubicTo(-.2, -6.7, .2, -3.5, .5, -1.8)
          ..close(),
        shade,
      );
      poly([-1.8, -5.5, -1.6, -6.5, -1.1, -7.0, -.5, -6.4, -.3, -5.4], dark);
      c.restore();
      c.save();
      c.translate(.8, -1.45);
      c.rotate(-grazing * .8);
      c.translate(-.8, 1.45);
      fill(
        _path
          ..reset()
          ..moveTo(.3, -1.6)
          ..cubicTo(.1, -4.1, .6, -7.7, 1.4, -7.7)
          ..cubicTo(2.4, -7.3, 1.8, -3.7, 1.3, -1.3)
          ..close(),
        coat,
      );
      poly([.7, -6.2, 1.0, -7.4, 1.4, -7.7, 1.9, -7.1, 1.9, -6.1], dark);
      line([.9, -3.3, 1.3, -5.7], shade, .36);
      c.restore();
      oval(.8, -1.1, 1.65, 1.65, coat);
      oval(2.1, -.4, .95, .75, light);
      oval(1.65, -1.45, .24, .26, dark);
      oval(2.9, -.55, .23, .18, shade);
      line([2.15, .1, 2.7, .1], shade, .15);
      if (grazing > 0) {
        poly([
          2.8,
          -.2,
          2.8 + grazing * .9,
          -.5,
          2.8 + grazing * .6,
          .2,
        ], tint(0xff798552));
      }
    } else if (fox) {
      oval(-.1, -2.0, .75, .95, shade);
      oval(1.6, -2.1, .7, 1.0, coat);
      oval(1.65, -2.15, .3, .55, shade);
      poly([
        -1.2,
        -.9,
        -.6,
        -2.0,
        1.6,
        -2.2,
        2.7,
        -1.3,
        4.3,
        -.4,
        3.3,
        .5,
        1.9,
        .7,
        1.0,
        1.5,
        -.2,
        1.0,
        -.9,
        1.3,
        -.7,
        .4,
        -1.5,
        .2,
      ], coat);
      poly([
        -.8,
        .1,
        .5,
        -.1,
        1.9,
        -.7,
        3.8,
        -.3,
        3.0,
        .5,
        1.5,
        .6,
        .8,
        1.2,
      ], light);
      oval(2.0, -1.0, .22, .23, dark);
      oval(4.05, -.35, .3, .23, dark);
      line([2.7, .3, 3.4, .2], shade, .17);
    } else {
      oval(-.25, -1.9, .7, .65, shade);
      oval(1.5, -1.9, .65, .7, coat);
      oval(1.5, -1.95, .3, .33, light);
      fill(
        _path
          ..reset()
          ..moveTo(-1.0, -.5)
          ..cubicTo(-.7, -2.0, .8, -2.3, 2.0, -1.7)
          ..lineTo(3.6, -.6)
          ..lineTo(3.9, .3)
          ..lineTo(2.6, .8)
          ..lineTo(1.2, .4)
          ..lineTo(.2, 1.2)
          ..lineTo(-.8, .7)
          ..close(),
        coat,
      );
      poly([
        -.6,
        -1.1,
        .6,
        -1.7,
        1.9,
        -1.3,
        2.6,
        -.7,
        1.1,
        -.8,
        .2,
        -.2,
      ], light);
      poly([2.5, -.5, 3.7, -.2, 3.9, .3, 2.6, .6, 2.0, .2], shade);
      oval(1.65, -.85, .23, .22, dark);
      oval(3.7, .05, .29, .25, dark);
    }
    c.restore();
    c.restore();
  }
}
