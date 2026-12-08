import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_motion.dart';
import 'animal_scale.dart';
import 'fox_mousing.dart';
import 'gait_motion.dart';
import 'hare_motion.dart';
import 'squirrel_motion.dart';

/// Small woodland silhouettes, shared by the map and the panel.
abstract final class WoodlandModels {
  static bool supports(Species species) => switch (species) {
    Species.wolf ||
    Species.fox ||
    Species.brownHare ||
    Species.squirrel => true,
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
    double? mousing,
    GaitFrame? gait,
  }) {
    final fox = species == Species.fox;
    final mouseHunt = fox && mousing != null && !swim && fall <= 0
        ? FoxMousing.at(mousing)
        : null;
    if (mouseHunt != null) {
      grazing = mouseHunt.meal * AnimalMotion.chew(mousing! * 2.4);
      stride = 0;
      gait = null;
    }
    final hare = species == Species.brownHare;
    final squirrel = species == Species.squirrel;
    final small = hare || squirrel;
    final squirrelMotion =
        squirrel && hopPhase != null && grazing == 0 && !swim && fall <= 0
        ? SquirrelMotion.at(hopPhase)
        : null;
    final motion =
        hare && hopPhase != null && grazing == 0 && !swim && fall <= 0
        ? HareMotion.at(hopPhase)
        : squirrelMotion?.body;
    if (motion != null) stride = 0;
    final young = (age < 1 ? .6 : 1.0) * animalModelScale(species);
    final swimming = swim && fall <= 0;
    c.save();
    c.translate(x, y - fall);
    if (swimming) {
      c.clipRect(const Rect.fromLTRB(-30, -30, 30, 0));
      c.translate(0, (small ? 1.8 : 3.2) * young);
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
    mouseHunt?.apply(c);
    if (swim || fall > 0) {
      grazing = 0;
      stride = 0;
    }
    // Feeding folds the hindquarters independently of the running pose.
    if (hare) c.scale(1, 1 - grazing * .2);
    if (squirrel) {
      c.translate(-1.6, 0);
      c.rotate(-grazing * .65);
      c.translate(1.6, 0);
    }
    final coat = tint(switch (species) {
      Species.wolf => 0xff93958b,
      Species.fox => 0xffc76931,
      Species.brownHare => 0xffa38a64,
      _ => 0xffb45d2c,
    });
    final light = tint(switch (species) {
      Species.wolf => 0xffdfdac7,
      Species.fox => 0xffeed8b1,
      Species.brownHare => 0xffd8c7a1,
      _ => 0xffe1b17b,
    });
    final dark = tint(switch (species) {
      Species.wolf => 0xff565e59,
      Species.fox => 0xff603d32,
      Species.brownHare => 0xff6b5943,
      _ => 0xff79442a,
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

    final walking =
        mouseHunt == null &&
        !small &&
        gaitPhase != null &&
        grazing == 0 &&
        !swim &&
        fall <= 0;
    void leg(double hip, bool far, double phase) {
      if (mouseHunt != null && (mouseHunt.lift != 0 || mouseHunt.pitch != 0)) {
        final fore = hip > 0;
        final root = Offset(hip + (far ? -.55 : 0), -3.8);
        final sole =
            (far ? -.55 : 0.0) -
            (fore ? mouseHunt.foreLift : mouseHunt.hindLift);
        final foot = mouseHunt.toBody(root.dx, sole);
        final joint = Offset(
          root.dx + (fore ? -.35 : .6),
          (root.dy + foot.dy) / 2,
        );
        poly([
          root.dx - .4,
          root.dy,
          root.dx + .45,
          root.dy,
          joint.dx + .3,
          joint.dy,
          foot.dx + .25,
          foot.dy - .15,
          foot.dx - .3,
          foot.dy - .15,
          joint.dx - .3,
          joint.dy,
        ], far ? dark : coat);
        final heel = mouseHunt.toBody(root.dx - .4, sole);
        final toe = mouseHunt.toBody(root.dx + .65, sole);
        final upperToe = mouseHunt.toBody(root.dx + .5, sole - .35);
        final upperHeel = mouseHunt.toBody(root.dx - .35, sole - .35);
        poly([
          heel.dx,
          heel.dy,
          toe.dx,
          toe.dy,
          upperToe.dx,
          upperToe.dy,
          upperHeel.dx,
          upperHeel.dy,
        ], dark);
        return;
      }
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
              reach: .85,
              clearance: .7,
            );
        final root = hip + (far ? -.55 : 0.0);
        final top = -3.8;
        final half = .45;
        final reach = foot.swing * (.85);
        final lift = foot.lift * (.7);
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
        final paw = .55;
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
        ], dark);
        return;
      }

      if (motion != null) {
        final hind = hip < 0;
        final footScale = squirrel ? .65 : 1.0;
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
        final root = Offset(hip + shift, -2.5);
        final color = far ? dark : coat;
        if (hind) {
          // The knee folds forward; the hock folds back above the foot.
          final knee = Offset(
            root.dx + .8 + reach * .28,
            root.dy + .9 - lift * .15,
          );
          final hock = motion.toBody(
            hip + shift + reach - .65 * footScale,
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
          oval(0, 0, thigh.distance / 2 + .65, squirrel ? .65 : .82, color);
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
          hip + shift + reach - (hind ? .7 : .25) * footScale,
          ground - lift,
        );
        final toe = motion.toBody(
          hip + shift + reach + (hind ? 1.05 : .5) * footScale,
          ground - lift,
        );
        final upperToe = motion.toBody(
          hip + shift + reach + (hind ? .85 : .4) * footScale,
          ground - lift - .35,
        );
        final upperHeel = motion.toBody(
          hip + shift + reach - (hind ? .6 : .25) * footScale,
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

      final top = small ? -2.5 : -3.8;
      final tuck = small ? stride.clamp(0.0, 1.0) * .8 : 0.0;
      final ground = (far ? -.55 : 0.0) - tuck;
      final hand = squirrel && hip > 0 ? grazing : 0.0;
      final swing = stride * phase * (small ? 1.1 : .8);
      final shift = far ? -.5 : 0.0;
      poly([
        hip + shift - .4,
        top,
        hip + shift + .5,
        top,
        hip + shift + swing * .4 + .25,
        top * .4,
        hip + shift + swing + .6,
        ground - hand * 3.2,
        hip + shift + swing - .4,
        ground - hand * 3.2,
        hip + shift - .25,
        top * .5,
      ], far ? dark : coat);
      if (!small) {
        poly([
          hip + shift + swing - .4,
          ground - .65,
          hip + shift + swing + .3,
          ground - .55,
          hip + shift + swing + .6,
          ground,
          hip + shift + swing - .4,
          ground,
        ], dark);
      }
    }

    final rear = small ? -1.6 : -3.1;
    final front = small ? 1.25 : 2.2;
    leg(rear, true, 1);
    leg(front, true, -1);

    // The tail is behind the body, broad enough to read at map scale.
    final tail = _path..reset();
    if (squirrelMotion != null) {
      // Keep the root inside the hip while the bushy tip swings behind it.
      c.save();
      c.translate(-2, -2.6);
      c.rotate(squirrelMotion.tailAngle);
      tail
        ..moveTo(.4, .55)
        ..cubicTo(-1.5, .8, -3.8, .35, -5.5, -.3)
        ..cubicTo(-6.6, -.7, -7.1, -1.5, -6.8, -2.0)
        ..cubicTo(-6.1, -1.55, -5.8, -2.7, -4.2, -2.2)
        ..cubicTo(-2.6, -1.75, -1.8, -.2, .3, -.5)
        ..close();
      fill(tail, coat);
      fill(
        _path
          ..reset()
          ..moveTo(-1.2, -.1)
          ..cubicTo(-2.9, -.35, -3.5, -1.8, -5.1, -1.8)
          ..cubicTo(-5.8, -1.8, -5.9, -1.2, -6.3, -1.3)
          ..cubicTo(-4.9, -.3, -3.0, .15, -1.2, -.1)
          ..close(),
        tint(0xffd98b43),
      );
      c.restore();
    } else if (squirrel) {
      tail
        ..moveTo(-1.6, -1.6)
        ..cubicTo(-6.7, -2.6, -6.8, -8.4, -4, -8.7)
        ..cubicTo(-1.4, -8.9, -1, -5.4, -2.6, -4.7)
        ..cubicTo(-3.5, -4.1, -3, -2.7, -1.3, -2.5)
        ..close();
      fill(tail, coat);
      poly([
        -4.3,
        -7.8,
        -3.1,
        -7.7,
        -2.5,
        -6.4,
        -3.7,
        -5.5,
        -4.6,
        -4.1,
        -4.7,
        -6,
      ], tint(0xffd98b43));
    } else if (hare) {
      oval(-3, -2.3, .75, .65, light);
    } else if (fox) {
      tail
        ..moveTo(-3.4, -4.7)
        ..cubicTo(-5.7, -4.2, -6.5, -2.5, -8, -3.7)
        ..cubicTo(-6, -.8, -4, -1.3, -3, -3.4)
        ..close();
      fill(tail, coat);
      poly([-8, -3.7, -6.6, -2.4, -5.8, -2.1, -6.3, -1.1, -7.4, -2], light);
    } else {
      tail
        ..moveTo(-3.4, -4.7)
        ..cubicTo(-5.4, -4.6, -4.9, -1.3, -6.2, .1)
        ..cubicTo(-4.8, .6, -3.7, -.8, -3.5, -2.2)
        ..lineTo(-3, -3.4)
        ..close();
      fill(tail, coat);
      c.save();
      c.clipPath(tail);
      poly([-5.8, -1.1, -4.6, -.8, -4.3, .3, -6.5, .4], dark);
      c.restore();
    }

    final body = _path..reset();
    if (small) {
      body
        ..moveTo(-2.8, -1.7)
        ..cubicTo(
          -3.8,
          -4.6 - (motion?.arch ?? 0) * .35,
          -1.5,
          -5.7 - (motion?.arch ?? 0) * .5,
          .1,
          -4.1,
        )
        ..cubicTo(.9, -3.5, 1.5, -4, 2, -3)
        ..lineTo(1.7, -1.7)
        ..cubicTo(.2, -1, -1.3, -1, -2.8, -1.7)
        ..close();
      fill(body, coat);
      if (motion == null) oval(-1.5, -2.4, 1.2, 1.4, coat);
      poly([-.1, -1.8, 1.6, -2.5, 1.4, -1.5, -.6, -1.1], light);
    } else {
      body
        ..moveTo(-4, -3.1)
        ..cubicTo(-4.8, -5.6, -2.2, -6.4, -.3, -5.6)
        ..lineTo(2.8, -5.9)
        ..lineTo(3.1, -3.2)
        ..cubicTo(1, -2.2, -1.8, -2.7, -4, -3.1)
        ..close();
      fill(body, coat);
      if (!fox) {
        c.save();
        c.clipPath(body);
        fill(
          _path
            ..reset()
            ..moveTo(-4.3, -5.7)
            ..cubicTo(-1.8, -6.4, .2, -5.5, 3.1, -6.1)
            ..lineTo(3.2, -3.3)
            ..cubicTo(2.0, -3.6, 1.8, -4.1, 1.1, -4.3)
            ..lineTo(.7, -4.0)
            ..lineTo(.1, -4.4)
            ..cubicTo(-1.1, -4.1, -2.7, -4.7, -4.3, -4.0)
            ..close(),
          dark,
        );
        c.restore();
      }
      poly([.3, -3.1, 2.9, -4.7, 3, -3.1, 1.4, -2.4], light);
    }
    leg(rear, false, small ? 1 : -1);
    leg(front, false, small ? -1 : 1);
    if (hare && motion == null) {
      // A hare's large folded hind leg, with a long foot below it.
      oval(-1.9, -2.2, 1.15, 1.35, coat);
      oval(
        -1.2 + stride * 1.1,
        -.25 - stride.clamp(0.0, 1.0) * .8,
        1.1,
        .3,
        dark,
      );
    }

    if (grazing > 0) {
      // A round shoulder overlaps both the stationary torso and rotated head.
      oval(
        small ? 1.3 : 2.3,
        small ? -3.2 : -4.7,
        (small ? .9 : 1.15) * grazing,
        (small ? 1.0 : 1.3) * grazing,
        coat,
      );
    }
    c.save();
    c.translate(small ? 1.3 : 2.3, small ? -3.2 : -4.7);
    c.rotate(
      (mouseHunt?.head ?? 0) +
          grazing *
              (hare
                  ? 1.0
                  : squirrel
                  ? .65
                  : .75),
    );
    if (small) {
      oval(.5, -.65, 1.45, 1.15, coat);
      poly([1.1, -1.2, 2.2, -.5, 2.1, .1, .6, .3, .3, -.3], light);
      if (hare) {
        // Ear roots follow the head; the ears stay raised while grazing.
        void ear(List<double> points, Color color, double x, double y) {
          c.save();
          if (grazing > 0) {
            c.translate(x, y);
            c.rotate(-grazing);
            c.translate(-x, -y);
          }
          poly(points, color);
          c.restore();
        }

        ear(
          [-.3, -1.1, -1.2, -4.7, -.65, -5.3, .25, -4.7, .6, -1.3],
          coat,
          .15,
          -1.2,
        );
        ear(
          [.55, -1.3, .6, -4.9, 1.2, -5.5, 1.7, -4.8, 1.3, -1],
          coat,
          .925,
          -1.15,
        );
        ear([-.85, -4.8, -.65, -5.3, .25, -4.7, .1, -4], dark, .15, -1.2);
        ear([.65, -4.7, 1.2, -5.5, 1.7, -4.8, 1.4, -4.1], dark, .925, -1.15);
      } else {
        poly([-.6, -1.2, -.5, -2.8, .5, -2, .5, -1.2], coat);
        poly([.7, -1.4, 1.1, -2.5, 1.5, -1.7], dark);
      }
      oval(1.1, -.9, .18, .18, dark);
      oval(2, -.35, .2, .2, dark);
      if (grazing > 0) {
        final bite = grazing * grazing;
        if (squirrel) {
          // Both forepaws cradle a cone directly beneath the incisors.
          oval(1.9, .18, .45 * bite, .65 * bite, tint(0xff89613b));
          c.save();
          c.translate(.1, .5);
          c.scale(bite);
          poly([-.4, .6, .05, -.1, 1.55, -.25, 1.7, .15, .3, .85], coat);
          c.restore();
          oval(2.15, .4, .28 * bite, .26 * bite, dark);
          oval(1.65, .5, .32 * bite, .28 * bite, coat);
        } else {
          poly([
            2,
            -.15,
            2 + .9 * bite,
            -.5,
            2 + .6 * bite,
            .15,
          ], tint(0xff798552));
        }
      }
    } else {
      poly([
        -.8,
        .7,
        -.3,
        -1.7,
        .8,
        -2.7,
        2.1,
        -2.5,
        2.8,
        -1.3,
        4.5,
        -.6,
        4.4,
        .2,
        2.9,
        .8,
        1.1,
        1.1,
      ], coat);
      if (fox) {
        poly([.2, .3, 1.7, -.4, 2.9, .2, 4.1, -.1, 3.8, .6, 1.2, 1.2], light);
      } else {
        poly([
          -.65,
          -.2,
          .15,
          -1.2,
          1.0,
          -.7,
          1.45,
          -1.15,
          2.4,
          -.7,
          3.6,
          -.2,
          4.4,
          -.1,
          4.4,
          .2,
          2.9,
          .8,
          1.1,
          1.1,
          -.7,
          .6,
        ], light);
        poly([
          .1,
          -1.7,
          .8,
          -2.7,
          2.1,
          -2.5,
          2.6,
          -1.5,
          1.7,
          -1.1,
          .9,
          -1.5,
        ], dark);
      }
      poly([.1, -1.7, -.3, -4, 1.2, -2.9, 1.3, -1.9], coat);
      poly([1.4, -2.2, 1.8, -4, 2.6, -2.6, 2.3, -1.6], coat);
      poly([.25, -2.4, .1, -3.3, .8, -2.8], dark);
      poly([1.8, -2.6, 1.9, -3.3, 2.25, -2.7], dark);
      if (mouseHunt != null && mouseHunt.meal > .5) {
        final bite = mouseHunt.meal;
        oval(4.3, .4, .5 * bite, .24 * bite, tint(0xff806b52));
        poly([4.5, .35, 5.3, .8, 5.2, .95, 4.4, .55], tint(0xff806b52));
      }
      oval(2.45, -1.2, .18, .18, dark);
      poly([3.9, -.65, 4.6, -.5, 4.4, .1, 3.9, .05], dark);
    }
    c.restore();
    c.restore();
  }
}
