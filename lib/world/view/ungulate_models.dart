import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_scale.dart';
import 'gait_motion.dart';

/// Large grazers with species-specific silhouettes.
abstract final class UngulateModels {
  static bool supports(Species species) => switch (species) {
    Species.bison ||
    Species.moose ||
    Species.aurochs ||
    Species.reindeer => true,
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
    double? gaitPhase,
    GaitFrame? gait,
    required Color Function(int argb) tint,
  }) {
    assert(supports(species));
    final bison = species == Species.bison;
    final moose = species == Species.moose;
    final ox = species == Species.aurochs;
    final bovine = bison || ox;
    final young = (age < 1 ? .6 : 1.0) * animalModelScale(species);
    final swimming = swim && fall <= 0;
    c.save();
    c.translate(x, y - fall);
    if (swimming) {
      c.clipRect(const Rect.fromLTRB(-30, -30, 30, 0));
      c.translate(
        0,
        (moose
                ? 6
                : bovine
                ? 3.8
                : 4.1) *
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
    final coat = tint(
      bison
          ? 0xff725038
          : moose
          ? 0xff79604a
          : ox
          ? 0xff403b34
          : 0xff887966,
    );
    final dark = tint(
      bison
          ? 0xff3f2d24
          : moose
          ? 0xff483b30
          : ox
          ? 0xff262724
          : 0xff50493f,
    );
    final light = tint(
      bison
          ? 0xffa08460
          : moose
          ? 0xffb29a76
          : ox
          ? 0xffb6a488
          : 0xffd3cbb5,
    );
    final horn = tint(bovine ? 0xffc6b798 : 0xffc7b58c);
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

    final rear = bovine ? -3.9 : -3.0;
    final front = bovine ? 2.7 : 2.2;
    final belly = moose
        ? -7.4
        : bovine
        ? -4.2
        : -4.9;
    void leg(double hip, bool far, double phase) {
      final shift = far ? -.65 : 0.0;
      final foot = gaitPhase != null && grazing == 0 && !swim && fall <= 0
          ? GaitMotion.foot(
              species,
              gaitPhase,
              fore: hip == front,
              far: far,
              frame: gait,
            ).at(
              Offset(hip + shift, (far ? -.65 : 0) - .25),
              reach: bovine ? .55 : .8,
              clearance: (bovine ? .75 : 1.1) * .7,
            )
          : null;
      // Preserve the legacy stride pose when no walking phase is supplied.
      final step = hip == front ? stride * (.65 + .35 * stride.abs()) : stride;
      final swing = (foot?.swing ?? step * phase) * (bovine ? .55 : .8);
      final lift = foot != null
          ? foot.lift * (bovine ? .75 : 1.1)
          : math.max(0, step * phase) *
                (hip == front ? 1 - stride.abs() : stride.abs());
      // The hoof stroke's lower edge sits on the ground during stance.
      final ground = (far ? -.65 : 0.0) - lift * .7 - (foot != null ? .25 : 0);
      final half = bovine ? .65 : .37;
      poly([
        hip + shift - half,
        belly,
        hip + shift + half,
        belly,
        hip + shift + .3 + swing * .35,
        belly * .45,
        hip + shift + half * .65 + swing,
        ground,
        hip + shift - half * .7 + swing,
        ground,
        hip + shift - .3 + swing * .2,
        belly * .44,
      ], far ? dark : coat);
      line(
        [hip + shift + swing - .35, ground, hip + shift + swing + .4, ground],
        dark,
        .5,
      );
    }

    leg(rear, true, 1);
    leg(front, true, -1);
    if (bovine) {
      line([-5, -6.4, -6, -4.4, -6.1, -2.4], coat, .45);
      oval(-6.1, -2.3, .4, .65, dark);
    } else {
      poly([
        -3.7,
        belly - 1.2,
        -4.8,
        belly - .5,
        -4.3,
        belly + .2,
        -3.4,
        belly - .1,
      ], light);
    }
    final pivotY = moose
        ? -8.6
        : ox
        ? -7.3
        : bison
        ? -6.4
        : -6.1;
    // The head descends, but the flexible neck stays rooted in the shoulder.
    final drop = moose
        ? 2.5
        : ox
        ? 3.4
        : bison
        ? 2.7
        : .7;
    final angle =
        grazing *
        (bison
            ? .95
            : ox
            ? 1.5
            : 1.9);
    final descent = grazing * drop;
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    final pivotX = bovine ? 3.0 : 2.1;
    // The same head transform supplies both edges of the continuous neck.
    double headX(double x, double y) => pivotX + x * cosine - y * sine;
    double headY(double x, double y) =>
        pivotY + descent + x * sine + y * cosine;
    final body = _path..reset();
    if (bison) {
      body
        ..moveTo(-5.4, -4.1)
        ..cubicTo(-6.4, -7.9, -3.8, -9, -1.9, -8.4)
        ..cubicTo(-.4, -12.7, 2.5, -12.2, 3.2, -10)
        ..cubicTo(
          4,
          -8.5,
          headX(-1, -3),
          headY(-1, -3),
          headX(.8, -2.8),
          headY(.8, -2.8),
        )
        ..lineTo(headX(1.6, 1.2), headY(1.6, 1.2))
        ..cubicTo(headX(0, .7), headY(0, .7), 3.8, -2.9, 2.8, -2.9)
        ..cubicTo(.4, -3.2, -3.4, -2.9, -5.4, -4.1)
        ..close();
    } else {
      final top = moose
          ? -10.8
          : ox
          ? -9.5
          : -8.1;
      body
        ..moveTo(-4.7, belly - .1)
        ..cubicTo(-5.7, top, -3.1, top - .5, -.5, top + .3)
        ..cubicTo(1, top + .3, 1.6, top - .4, 2.2, top)
        ..cubicTo(
          3,
          top + .5,
          headX(bovine ? -1 : .2, bovine ? -3 : -5.5),
          headY(bovine ? -1 : .2, bovine ? -3 : -5.5),
          headX(bovine ? .8 : 1.6, bovine ? -2.8 : -5.5),
          headY(bovine ? .8 : 1.6, bovine ? -2.8 : -5.5),
        )
        ..lineTo(
          headX(bovine ? 1.6 : 2.1, bovine ? 1.2 : -3.6),
          headY(bovine ? 1.6 : 2.1, bovine ? 1.2 : -3.6),
        )
        ..cubicTo(
          headX(bovine ? -.3 : 1.8, bovine ? .8 : -2),
          headY(bovine ? -.3 : 1.8, bovine ? .8 : -2),
          3.6,
          belly - .1,
          2.6,
          belly + .4,
        )
        ..cubicTo(.7, belly + 1, -2.5, belly + .7, -4.7, belly - .1)
        ..close();
    }
    fill(body, coat);
    // Coat layers cannot protrude past the shared body-and-neck silhouette.
    c.save();
    c.clipPath(body);
    if (bison) {
      // The forequarter coat follows the same shoulder-to-head contour.
      fill(
        _path
          ..reset()
          ..moveTo(-.3, -10.8)
          ..cubicTo(1.2, -11.6, 2.5, -12.2, 3.2, -10)
          ..cubicTo(
            4,
            -8.5,
            headX(-1, -3),
            headY(-1, -3),
            headX(.8, -2.8),
            headY(.8, -2.8),
          )
          ..lineTo(headX(1.6, 1.2), headY(1.6, 1.2))
          ..cubicTo(headX(0, .7), headY(0, .7), 3.8, -2.9, 2.8, -2.9)
          ..lineTo(2.1, -3.3)
          ..lineTo(1.3, -3)
          ..lineTo(-.1, -4.3)
          ..close(),
        dark,
      );
    } else if (!moose && !ox) {
      // The pale throat widens into the chest, with no independent patch.
      fill(
        _path
          ..reset()
          ..moveTo(-2.8, -5.1)
          ..cubicTo(-.8, -4.8, 1.3, -5, 2, -5.5)
          ..cubicTo(
            2.8,
            -6.2,
            headX(.9, -3.2),
            headY(.9, -3.2),
            headX(1.5, -4.6),
            headY(1.5, -4.6),
          )
          ..lineTo(headX(2.1, -3.6), headY(2.1, -3.6))
          ..cubicTo(
            headX(1.8, -2),
            headY(1.8, -2),
            3.6,
            belly - .1,
            2.6,
            belly + .4,
          )
          ..cubicTo(.7, belly + 1, -.8, -4.1, -2.8, -5.1)
          ..close(),
        light,
      );
    }
    c.restore();
    leg(rear, false, -1);
    leg(front, false, 1);

    c.save();
    c.translate(bovine ? 3.0 : 2.1, pivotY + descent);
    c.rotate(angle);
    if (bovine) {
      poly([
        -1,
        -1.7,
        .2,
        -3.1,
        1.9,
        -2.8,
        3,
        -1.7,
        3.6,
        .1,
        3.3,
        1.6,
        1.6,
        1.9,
        .2,
        .5,
        -.6,
        .8,
      ], bison ? dark : coat);
      oval(3.1, 1.0, 1.0, .7, light);
      oval(3.65, .9, .25, .19, dark);
      if (bison) {
        poly([.3, 1, 1.4, 1.5, 1.5, 3, .7, 2.4, .1, 2.7, -.3, 1.1], dark);
      }
      poly([.1, -1.8, -1.6, -2.1, -1.9, -2.8, -.5, -2.8, .7, -2.2], coat);
      poly([2, -2, 3.4, -2.8, 4, -2.4, 2.8, -1.6], coat);
      if (age >= 2) {
        if (bison) {
          poly([.2, -2.3, -.9, -3, -1, -4.7, -.4, -3.7, .8, -3], horn);
          poly([1.9, -2.6, 3, -3.5, 3.3, -4.9, 3.7, -3.4, 2.8, -2.1], horn);
        } else {
          fill(
            _path
              ..reset()
              ..moveTo(.6, -2.8)
              ..cubicTo(-1, -3, -3.5, -4, -3.2, -6.1)
              ..cubicTo(-2.8, -4.4, -.8, -4.1, 1, -3.6)
              ..close(),
            horn,
          );
          fill(
            _path
              ..reset()
              ..moveTo(1.9, -3)
              ..cubicTo(4, -3.4, 6, -4.4, 5.6, -6.3)
              ..cubicTo(6.9, -4.5, 5.3, -2.9, 2.4, -2.3)
              ..close(),
            horn,
          );
        }
      }
      oval(2, -1.2, .19, .19, tint(0xff181b19));
    } else {
      poly([
        1,
        -5.3,
        2.3,
        -6.2,
        3.4,
        -5.5,
        4.7,
        -3.7,
        4.6,
        -2.6,
        3.3,
        -2.6,
        2.3,
        -4,
        1.1,
        -4.2,
      ], coat);
      if (moose) {
        // Overhanging upper lip and throat bell distinguish the moose.
        oval(4.1, -3.15, 1.05, .85, light);
        poly([1.8, -3.8, 2.5, -3.2, 2.1, -1.4, 1.6, -2], dark);
      } else {
        poly([3.5, -3.8, 4.7, -3.7, 4.6, -2.6, 3.8, -2.8], light);
      }
      poly([1.2, -5, -.6, -5.7, -1, -6.8, .3, -6.3, 1.7, -5.4], coat);
      poly([2.2, -5.5, 3.2, -7, 3.9, -6.8, 3.4, -5.8, 2.8, -5.2], coat);
      if (age >= 2) {
        if (moose) {
          line([1.3, -5.9, .2, -7, -1.4, -7.3], horn, .5);
          poly([
            -.5,
            -6.9,
            -2.1,
            -7,
            -3.3,
            -7.8,
            -3.7,
            -9.3,
            -2.8,
            -8.6,
            -2.5,
            -10,
            -1.8,
            -8.8,
            -1.3,
            -9.8,
            -.9,
            -8.3,
            -.2,
            -8.7,
            .1,
            -7.6,
          ], horn);
          line([2.3, -6, 3.3, -7, 4.8, -7.6], horn, .5);
          poly([
            3.7,
            -7.1,
            4,
            -8.5,
            4.6,
            -8.1,
            5,
            -9.5,
            5.5,
            -8.5,
            6.3,
            -9.5,
            6.2,
            -8.1,
            7,
            -8.6,
            6.6,
            -7.3,
            5,
            -6.7,
          ], horn);
        } else {
          line([1.2, -5.9, .1, -7.5, -.6, -9.4, -.4, -10.7], horn, .35);
          line([-.4, -8.7, -1.8, -9.4, -2.2, -10.2], horn, .3);
          line([-.5, -9.7, .5, -10.3, .8, -11.1], horn, .28);
          line([2, -6, 2.7, -8, 3.7, -9.3, 3.9, -10.9], horn, .35);
          line([3.5, -9, 4.9, -9.4, 5.4, -10.2], horn, .28);
          line([2.7, -8, 1.8, -8.6, 1.4, -9.5], horn, .28);
          line([1.1, -6, 2, -6.9, 3.3, -7.2], horn, .3);
        }
      }
      oval(3, -5, .18, .18, tint(0xff211f1b));
      oval(4.6, -3.1, .24, .2, dark);
    }
    c.restore();
    c.restore();
  }
}
