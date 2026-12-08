import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_scale.dart';
import 'gait_motion.dart';

/// River, marsh and coastal animals with species-specific colour and geometry.
abstract final class WetlandModels {
  static bool supports(Species species) => switch (species) {
    Species.seal ||
    Species.tapir ||
    Species.elephant ||
    Species.rhinoceros ||
    Species.otter ||
    Species.walrus ||
    Species.warthog ||
    Species.hippopotamus ||
    Species.crocodile ||
    Species.monitorLizard => true,
    _ => false,
  };

  static final _path = Path();
  static final _paint = Paint();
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
    final walkPhase = gaitPhase != null && grazing == 0 && !swim && fall <= 0
        ? gaitPhase
        : null;
    final elephant = species == Species.elephant;
    final rhino = species == Species.rhinoceros;
    final hippo = species == Species.hippopotamus;
    final tapir = species == Species.tapir;
    final warthog = species == Species.warthog;
    final otter = species == Species.otter;
    final walrus = species == Species.walrus;
    final seal = species == Species.seal;
    final croc = species == Species.crocodile;
    final reptile = croc || species == Species.monitorLizard;
    final flippers = seal || walrus;
    final (base, shadow, highlight) = switch (species) {
      Species.elephant => (0xff89877a, 0xff66695f, 0xffaaa798),
      Species.rhinoceros => (0xff8f9182, 0xff696f64, 0xffb1b09b),
      Species.hippopotamus => (0xff918486, 0xff6e626b, 0xffb5a09a),
      Species.tapir => (0xff444b48, 0xff303936, 0xffd3d0ba),
      Species.warthog => (0xff948471, 0xff62584c, 0xffb7a48b),
      Species.otter => (0xff77604b, 0xff524738, 0xffc6b294),
      Species.walrus => (0xffa38a77, 0xff766457, 0xffc7ad91),
      Species.seal => (0xff929f9b, 0xff647773, 0xffc8d0bd),
      Species.crocodile => (0xff727c51, 0xff4b593e, 0xffa5ac7c),
      _ => (0xff7d7957, 0xff51583e, 0xffb5ad7b),
    };
    final coat = tint(base), shade = tint(shadow), light = tint(highlight);
    final ivory = tint(0xffe4dcc0), ink = tint(0xff30372e);
    final young = (age < 1 ? .6 : 1.0) * animalModelScale(species);
    final paint = _paint
      ..isAntiAlias = true
      ..blendMode = BlendMode.srcOver;

    // One scratch path and paint serve all details.
    void fill(Color color) {
      c.drawPath(
        _path,
        paint
          ..style = PaintingStyle.fill
          ..color = color,
      );
    }

    void stroke(Color color, double width) {
      c.drawPath(
        _path,
        paint
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = width
          ..color = color,
      );
    }

    void oval(double x, double y, double rx, double ry, Color color) {
      _path
        ..reset()
        ..addOval(Rect.fromLTRB(x - rx, y - ry, x + rx, y + ry));
      fill(color);
    }

    void poly(List<double> points, Color color) {
      _path
        ..reset()
        ..moveTo(points[0], points[1]);
      for (var i = 2; i < points.length; i += 2) {
        _path.lineTo(points[i], points[i + 1]);
      }
      _path.close();
      fill(color);
    }

    void fish(double mouthX, double mouthY) {
      final size = grazing;
      _path
        ..reset()
        ..moveTo(mouthX - .65 * size, mouthY)
        ..quadraticBezierTo(
          mouthX + .1 * size,
          mouthY - .55 * size,
          mouthX + 1.05 * size,
          mouthY,
        )
        ..lineTo(mouthX + 1.5 * size, mouthY - .45 * size)
        ..lineTo(mouthX + 1.5 * size, mouthY + .45 * size)
        ..lineTo(mouthX + 1.05 * size, mouthY)
        ..quadraticBezierTo(
          mouthX + .1 * size,
          mouthY + .55 * size,
          mouthX - .65 * size,
          mouthY,
        )
        ..close();
      fill(light);
    }

    void line(
      double ax,
      double ay,
      double bx,
      double by,
      Color color,
      double width,
    ) {
      _path
        ..reset()
        ..moveTo(ax, ay)
        ..lineTo(bx, by);
      stroke(color, width);
    }

    c.save();
    c.translate(x, y - fall);
    if (swim && fall <= 0) {
      c.clipRect(const Rect.fromLTRB(-30, -40, 30, 0));
      c.translate(
        0,
        (elephant
                ? 5
                : rhino || hippo
                ? 3.5
                : reptile
                ? 1.2
                : 2.0) *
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
      stride = 0;
      grazing = 0;
    }

    // A phocid advances by axial undulation, not four supporting feet.
    if (seal && walkPhase != null) stride = math.sin(walkPhase * 2 * math.pi);
    // A high-walking crocodile carries its belly clear of the ground.
    final bodyRise = croc && walkPhase != null ? .65 : 0.0;
    if (bodyRise > 0) c.translate(0, -bodyRise);

    // True seals cannot bring their hind flippers under the pelvis. Lengthen
    // against the ground, then contract; zero stride preserves the rest shape.
    if (seal) c.scale(1 + .075 * stride, 1 - .09 * stride);

    // Local proportions keep the megafauna larger than bears without a giant
    // real-world size ratio. Reptile length includes a strongly tapered tail.
    final (rear, front, shoulder, width) = switch (species) {
      Species.elephant => (-5.8, 4.4, -7.0, 2.0),
      Species.rhinoceros => (-5.6, 3.6, -4.9, 1.65),
      Species.hippopotamus => (-5.5, 3.7, -3.6, 1.65),
      Species.tapir => (-3.7, 2.5, -4.2, .95),
      Species.warthog => (-3.4, 2.4, -4.1, .65),
      Species.otter => (-3.0, 2.8, -2.1, .65),
      Species.walrus => (-6.2, 3.8, -2.5, 1.3),
      Species.seal => (-4.8, 2.6, -1.8, .8),
      Species.crocodile => (-3.0, 3.4, -2.4, .8),
      _ => (-2.5, 2.1, -2.5, .55),
    };

    void limb(double at, bool far, bool fore) {
      final phase = seal
          ? (fore ? -stride : stride * .12)
          : (fore == far ? -1.0 : 1.0) * stride;
      final top = shoulder + (far ? -.35 : 0);
      c.save();
      c.translate(at, top);
      if (walkPhase != null && !seal) {
        // Hippos retain diagonal pairs even at low speed (Hutchinson &
        // Pringle, 2024). The other quadrupeds use the species walk profile.
        final step =
            GaitMotion.foot(
              species,
              walkPhase,
              fore: gait != null
                  ? fore
                  : hippo
                  ? false
                  : fore,
              far: gait != null
                  ? far
                  : hippo
                  ? fore != far
                  : far,
              frame: gait,
            ).at(
              Offset(at, (far ? -.6 : 0) + bodyRise),
              reach: elephant
                  ? 1
                  : reptile
                  ? .8
                  : 1.1,
              clearance: elephant || flippers ? .55 : .7,
            );
        final dx =
            step.swing *
            (elephant
                ? 1.0
                : reptile
                ? .8
                : 1.1);
        final ground = -top + (far ? -.6 : 0) + bodyRise;
        final sole = ground - step.lift * (elephant || flippers ? .55 : .7);
        final col = far ? shade : coat;
        if (walrus) {
          // Both pairs support the crawl. The hind paddle folds forwards
          // beneath the pelvis instead of being dragged like a seal's fan.
          final toe = dx + (fore ? 1.0 : .5);
          _path
            ..reset()
            ..moveTo(-width * .65, -.4)
            ..quadraticBezierTo(width * .8, -.6, width * .6, .5)
            ..lineTo(toe + .6, sole - .65)
            ..quadraticBezierTo(toe + 1.4, sole - .4, toe + 1, sole)
            ..lineTo(toe - 1, sole)
            ..quadraticBezierTo(toe - 1.5, sole - .2, dx - .7, sole - .7)
            ..quadraticBezierTo(-width, .7, -width * .65, -.4)
            ..close();
          fill(col);
        } else if (reptile) {
          final elbow = (fore ? 1.0 : -1.0) * (croc ? .65 : 1.5);
          final kneeX = elbow + dx * .4;
          _path
            ..reset()
            ..moveTo(-.65, -.4)
            ..quadraticBezierTo(kneeX, .1, kneeX + .35, ground * .5)
            ..lineTo(dx + .35, sole - .45)
            ..lineTo(dx + 1.35, sole - .35)
            ..lineTo(dx + 1.5, sole)
            ..lineTo(dx - .5, sole)
            ..quadraticBezierTo(dx - .85, sole - .3, kneeX - .35, ground * .5)
            ..lineTo(-.8, .5)
            ..close();
          fill(col);
          line(dx + .4, sole - .25, dx + .6, sole, light, .16);
        } else {
          final bend = elephant || hippo
              ? 0.0
              : fore
              ? -.35
              : .65;
          final knee = bend + dx * .4;
          _path
            ..reset()
            ..moveTo(-width, -.7)
            ..cubicTo(-width * .8, -1.5, width, -1.1, width, .1)
            ..lineTo(width * .65 + knee, ground * .56)
            ..lineTo(width * .65 + dx, sole - .6)
            ..quadraticBezierTo(
              width + .55 + dx,
              sole - .4,
              width + .35 + dx,
              sole,
            )
            ..lineTo(-width * .7 + dx, sole)
            ..lineTo(-width * .8 + knee, ground * .52)
            ..close();
          fill(col);
          line(
            -width * .55 + dx,
            sole - .15,
            width * .75 + dx,
            sole - .15,
            far ? shade : light,
            elephant ? .4 : .25,
          );
        }
        c.restore();
        return;
      }
      final angle =
          phase *
          (flippers
              ? .28
              : reptile
              ? .27
              : elephant
              ? .11
              : .2);
      // Slow elephant steps keep the sole at ground level, without body lift.
      if (elephant) {
        c.translate(0, (-top + (far ? -.6 : 0)) * (1 - math.cos(angle)));
      }
      c.rotate(angle);
      final col = far ? shade : coat;
      if (flippers) {
        // The rear pair fans outward; front flippers are long tapered paddles.
        _path
          ..reset()
          ..moveTo(-width, -.5);
        if (fore) {
          _path
            ..cubicTo(1, -.8, 1.7, .7, 2.4, 1.5)
            ..quadraticBezierTo(3.3, 2.6, 1.8, 2.3)
            ..cubicTo(.4, 2, -.8, .8, -width, -.5);
        } else {
          // Walruses turn the hind flippers beneath the pelvis for support.
          // Seals retain the trailing fan throughout the crawl.
          if (walrus) c.rotate(-.32 * stride);
          _path
            ..cubicTo(-1.6, -.1, -3.6, .2, -3.6, 1.4)
            ..lineTo(-2.1, 1.25)
            ..lineTo(-2.6, 2)
            ..quadraticBezierTo(-.4, 2.1, width, .2);
        }
        _path.close();
        fill(col);
      } else if (reptile) {
        // Sideways elbow, folded wrist, then a low spread of three toes.
        final elbow = fore ? 1.5 : -1.5;
        _path
          ..reset()
          ..moveTo(-.65, -.4)
          ..quadraticBezierTo(elbow, -.1, elbow * 1.3, 1.3)
          ..lineTo(elbow * .4, 2.4)
          ..lineTo(elbow * .4 + 1.3, 2.55)
          ..lineTo(elbow * .4 + 1.5, 2.95)
          ..lineTo(elbow * .4 - .5, 2.9)
          ..quadraticBezierTo(elbow * .4 - 1, 2.5, elbow * .8, 1.4)
          ..lineTo(-.8, .5)
          ..close();
        fill(col);
        line(elbow * .4 + .4, 2.65, elbow * .4 + .6, 2.95, light, .16);
      } else {
        final ground = -top + (far ? -.6 : 0);
        final bend = elephant || hippo
            ? 0.0
            : fore
            ? -.35
            : .65;
        _path
          ..reset()
          ..moveTo(-width, -.7)
          ..cubicTo(-width * .8, -1.5, width, -1.1, width, .1)
          ..lineTo(width * .65 + bend, ground * .56)
          ..lineTo(width * .65, ground - .6)
          ..quadraticBezierTo(width + .55, ground - .4, width + .35, ground)
          ..lineTo(-width * .7, ground)
          ..lineTo(-width * .8 + bend, ground * .52)
          ..close();
        fill(col);
        line(
          -width * .55,
          ground - .15,
          width * .75,
          ground - .15,
          far ? shade : light,
          elephant ? .4 : .25,
        );
      }
      c.restore();
    }

    // Tails lie behind the body, and never rotate around the feeding pivot.
    if (otter) {
      _path
        ..reset()
        ..moveTo(-3.6, -3.1)
        ..cubicTo(-6.4, -2.8, -7.2, -.4, -10, -.8)
        ..cubicTo(-8.4, .9, -5.1, -.1, -3.1, -1.4)
        ..close();
      fill(coat);
    } else if (reptile) {
      _path
        ..reset()
        ..moveTo(-3.6, -3.4)
        ..cubicTo(-6.6, -3.5, -8.2, -.1, croc ? -12 : -9.5, -.9)
        ..cubicTo(-8.1, 1.5, -5.3, -1.2, -2.8, -1.3)
        ..close();
      fill(coat);
      _path
        ..reset()
        ..moveTo(-3.9, -2.9)
        ..quadraticBezierTo(-7, -.6, croc ? -10.3 : -8.2, -.65);
      stroke(shade, croc ? .55 : .3);
    } else if (!flippers) {
      _path
        ..reset()
        ..moveTo(rear - 1, shoulder - 1.2);
      if (warthog) {
        _path.cubicTo(-5.4, -6, -6.2, -8.3, -5.5, -9.4);
      } else {
        _path.quadraticBezierTo(rear - 2, shoulder, rear - 1.8, shoulder + 2.4);
      }
      stroke(shade, elephant ? .5 : .35);
      if (warthog) oval(-5.5, -9.35, .4, .65, shade);
      if (elephant) oval(rear - 1.8, shoulder + 2.4, .4, .7, shade);
    }
    limb(rear, true, false);
    limb(front, true, true);

    final (hx, hy, feed) = switch (species) {
      Species.elephant => (4.6, -9.0, 0.0),
      Species.rhinoceros => (4.2, -6.5, .65),
      Species.hippopotamus => (4.4, -4.6, .5),
      Species.tapir => (2.7, -5.5, .85),
      Species.warthog => (2.5, -4.8, .8),
      Species.otter => (3.1, -3.2, .08),
      Species.walrus => (4.1, -5.0, .08),
      Species.seal => (3.5, -4.8, -.06),
      Species.crocodile => (4.2, -2.8, .06),
      _ => (2.6, -3.7, .1),
    };
    final angle = grazing * feed;
    final lowersHead = rhino || hippo || tapir || warthog;
    final drop = lowersHead ? grazing * (hippo ? .6 : .9) : 0.0;
    if (lowersHead && grazing > 0) {
      // A deforming neck overlaps both the stationary shoulder and the moving
      // cheek. Rotating the isolated head leaves a notch at the neck root.
      final cosine = math.cos(angle), sine = math.sin(angle);
      final radius = hippo ? 1.5 : 1.2;
      final upperX = hx + .3 * cosine + radius * sine;
      final upperY = hy + drop + .3 * sine - radius * cosine;
      final lowerX = hx + .3 * cosine - radius * sine;
      final lowerY = hy + drop + .3 * sine + radius * cosine;
      _path
        ..reset()
        ..moveTo(hx - 1.6, hy - radius)
        ..quadraticBezierTo(hx - .4, hy - radius, upperX, upperY)
        ..lineTo(lowerX, lowerY)
        ..quadraticBezierTo(hx - .8, hy + radius, hx - 1.6, hy + .5)
        ..close();
      fill(coat);
    }

    _path.reset();
    switch (species) {
      case Species.elephant:
        _path
          ..moveTo(-8.1, -5.7)
          ..cubicTo(-9.1, -10.2, -6.4, -13.1, -2.6, -12.4)
          ..cubicTo(.1, -11.7, 2.6, -12.2, 5.4, -10.8)
          ..cubicTo(7.2, -9, 5.9, -5.3, 3.3, -4.5)
          ..cubicTo(.4, -3.6, -5.9, -3.8, -8.1, -5.7);
      case Species.rhinoceros:
        _path
          ..moveTo(-7.8, -3.9)
          ..cubicTo(-9, -7, -7.2, -9.4, -3.6, -9)
          ..cubicTo(-.7, -8.7, .6, -11, 3.8, -9.3)
          ..cubicTo(6, -8.1, 6.7, -4.2, 4, -3.3)
          ..cubicTo(.7, -2.1, -5, -2.1, -7.8, -3.9);
      case Species.hippopotamus:
        _path
          ..moveTo(-8, -3.2)
          ..cubicTo(-9.8, -6.3, -7, -9.2, -3.1, -8.9)
          ..cubicTo(1.3, -9.1, 5.6, -7.8, 6.2, -5)
          ..cubicTo(7, -1.7, 2.6, -1.2, -1.5, -1.5)
          ..cubicTo(-4.3, -1.4, -6.9, -1.8, -8, -3.2);
      case Species.tapir:
        _path
          ..moveTo(-5.3, -3.6)
          ..cubicTo(-6.2, -6.7, -3.9, -9, -1.8, -8.2)
          ..cubicTo(.7, -7.7, 2.7, -7.7, 4, -6.3)
          ..cubicTo(5, -4.7, 3.7, -2.7, 1.8, -2.5)
          ..cubicTo(-.4, -2.4, -3.3, -2.7, -5.3, -3.6);
      case Species.warthog:
        _path
          ..moveTo(-4.9, -3.8)
          ..cubicTo(-5.6, -6.8, -3.6, -7.5, -.8, -7.2)
          ..cubicTo(1.7, -7.2, 3.8, -6.4, 4.2, -4.6)
          ..cubicTo(4.1, -2.8, 1.9, -2.8, .3, -3.1)
          ..quadraticBezierTo(-3.4, -2.5, -4.9, -3.8);
      case Species.otter:
        _path
          ..moveTo(-4.6, -2.1)
          ..cubicTo(-5.5, -4.1, -3.6, -5.3, -1.8, -4.4)
          ..cubicTo(.1, -3.5 - (gait?.spineArch ?? 0), 1.6, -5.1, 3.3, -4.4)
          ..cubicTo(4.8, -3.8, 4.5, -2.1, 3, -1.5)
          ..cubicTo(.8, -.7, -.8, -2.2 - (gait?.spineArch ?? 0), -2.2, -1.5)
          ..quadraticBezierTo(-3.7, -.8, -4.6, -2.1);
      case Species.walrus:
        _path
          ..moveTo(-7, -1.8)
          ..cubicTo(-8.7, -3.3, -5.3, -5.5, -3.5, -6.3)
          ..cubicTo(-.5, -8.1, 4.3, -9.2, 5.8, -6)
          ..cubicTo(7.5, -3.2, 4.9, -.8, 1.9, -.7)
          ..cubicTo(-1.4, -.4, -4.3, -.9, -7, -1.8);
      case Species.seal:
        _path
          ..moveTo(-5.7, -1.8)
          ..cubicTo(
            -3.8,
            -3.1 - .35 * stride,
            -2.5,
            -5.4 - .55 * stride,
            .4,
            -5.2,
          )
          ..cubicTo(2.6, -5.6, 3.1, -6.7, 4.2, -6.6)
          ..cubicTo(6.4, -6.5, 5.7, -3.5, 4.5, -2.4)
          ..cubicTo(2.4, -.5, -.3, -.5, -2.1, -.9)
          ..quadraticBezierTo(-4.5, -.9, -5.7, -1.8);
      case Species.crocodile:
        _path
          ..moveTo(-4.8, -2.1)
          ..cubicTo(-4.3, -4.5, -.8, -4.9, 2, -4)
          ..cubicTo(3.9, -3.7, 5.2, -3.8, 5.8, -2.5)
          ..cubicTo(4.4, -1.1, 1.1, -1.2, -.2, -1.5)
          ..quadraticBezierTo(-3.4, -.7, -4.8, -2.1);
      case Species.monitorLizard:
        _path
          ..moveTo(-3.6, -2)
          ..cubicTo(-4.4, -3.3, -2.7, -4.9, -.7, -4.1)
          ..cubicTo(1, -3.4, 1.8, -4.1, 3, -4.6)
          ..lineTo(4.1, -3.4)
          ..cubicTo(3, -2.3, 1, -1.2, -.5, -1.7)
          ..quadraticBezierTo(-2.2, -1.1, -3.6, -2);
      default:
        break;
    }
    _path.close();
    fill(coat);
    // Pigmentation stays inside the torso.
    c.save();
    c.clipPath(_path);
    if (tapir) {
      _path
        ..reset()
        ..moveTo(-3.3, -9)
        ..quadraticBezierTo(-2.5, -4.7, -3.7, -2)
        ..lineTo(1.8, -1.8)
        ..quadraticBezierTo(.7, -5.4, 1.7, -8.4)
        ..close();
      fill(light);
    } else if (reptile) {
      line(-3.5, -2.1, 4, -2.4, light, .5);
      for (var i = 0; i < 6; i++) {
        final sx = -3.7 + i * 1.35;
        if (croc) {
          _path
            ..reset()
            ..moveTo(sx, -4.3)
            ..lineTo(sx + .35, -3.4)
            ..lineTo(sx + 1, -3.7)
            ..lineTo(sx + .65, -4.6)
            ..close();
          fill(shade);
        } else {
          oval(sx, -3.2, .24, .18, light);
          oval(sx + .4, -2.5, .18, .15, light);
        }
      }
    } else {
      _path
        ..reset()
        ..moveTo(rear - 1, shoulder - 1.5)
        ..quadraticBezierTo(-1, shoulder - 3.4, front + .6, shoulder - 1.7);
      stroke(light, elephant || hippo ? .75 : .45);
      if (seal) {
        for (var i = 0; i < 5; i++) {
          oval(-3 + i * 1.4, -2.5 - (i % 2) * .8, .32, .22, shade);
        }
      }
    }
    c.restore();
    if (warthog) {
      _path
        ..reset()
        ..moveTo(-4.3, -6.6)
        ..cubicTo(-2.8, -8.6, 1.3, -7.6, 2.7, -6.9);
      stroke(shade, .75);
    }
    if (rhino) {
      _path
        ..reset()
        ..moveTo(2.4, -9)
        ..quadraticBezierTo(1.4, -6.7, 2.3, -3.2);
      stroke(shade, .35);
    }
    limb(rear, false, false);
    limb(front, false, true);

    c.save();
    c.translate(hx, hy + drop);
    c.rotate(angle);
    // Feeding moves the food-handling anatomy, not a shared grazing bow.
    switch (species) {
      case Species.elephant:
        oval(1.4, -1.2, 2.7, 3.2, coat);
        _path
          ..reset()
          ..moveTo(2.4, -2.7)
          ..cubicTo(
            5.2,
            -2.3,
            4.4 + 1.2 * grazing,
            1.7 + .1 * grazing,
            4.6 + 1.4 * grazing,
            4.4 - .8 * grazing,
          )
          ..cubicTo(
            4.7 + 2.3 * grazing,
            6.4 + .4 * grazing,
            6.1 - 4.1 * grazing,
            6.1 - .1 * grazing,
            6.4 - 3.6 * grazing,
            4.7 - 3.5 * grazing,
          )
          ..quadraticBezierTo(
            7.3 - 4.1 * grazing,
            7.5 - 7.1 * grazing,
            4.6 - grazing,
            7.2 - 5.9 * grazing,
          )
          ..cubicTo(
            2.7 + .3 * grazing,
            7 - 3 * grazing,
            2.8 + 2.5 * grazing,
            3.5 + .5 * grazing,
            2.7 + 1.9 * grazing,
            1 + 1.5 * grazing,
          )
          ..cubicTo(
            2.7 + 1.3 * grazing,
            1 + .1 * grazing,
            2.7 + .3 * grazing,
            1 - 2 * grazing,
            2.7 - .3 * grazing,
            1 - 3.7 * grazing,
          )
          ..close();
        fill(coat);
        _path
          ..reset()
          ..moveTo(2.5, .6)
          ..quadraticBezierTo(5, 3.3, 6.7, .9)
          ..quadraticBezierTo(5.4, 4.9, 2.4, 1.7)
          ..close();
        fill(ivory);
        _path
          ..reset()
          ..moveTo(.8, -2.5)
          ..cubicTo(-2.6, -5, -4, -1.5, -2.3, 1.3)
          ..quadraticBezierTo(-1.1, 3.7, .5, 1.8)
          ..quadraticBezierTo(1.5, -.2, .8, -2.5)
          ..close();
        fill(shade);
        _path
          ..reset()
          ..moveTo(-.2, -2)
          ..quadraticBezierTo(-2.7, -2.5, -1.6, .9);
        stroke(light, .4);
        oval(2.6, -1.3, .23, .2, ink);
      case Species.rhinoceros:
        _path
          ..reset()
          ..moveTo(-.7, -1.9)
          ..cubicTo(1.5, -3, 2.5, -.6, 4.1, -.1)
          ..quadraticBezierTo(7.3, -.1, 6.7, 1.5)
          ..quadraticBezierTo(5.5, 3.1, 2.5, 2.1)
          ..lineTo(-.7, .8)
          ..close();
        fill(coat);
        poly(const [4.1, .2, 5.8, -3.7, 5.6, -.6, 6.3, .6], ivory);
        poly(const [2.6, -.5, 3.4, -2.1, 3.7, -.1], light);
        _path
          ..reset()
          ..moveTo(.1, -1.5)
          ..quadraticBezierTo(-1.2, -4.6, .4, -4)
          ..quadraticBezierTo(1.9, -3.5, 1.1, -1.6)
          ..close();
        fill(shade);
        oval(2.5, -.9, .23, .2, ink);
        oval(6.15, .85, .28, .2, shade);
        line(3.6, 1.7, 5.9, 1.6, shade, .22);
      case Species.hippopotamus:
        _path
          ..reset()
          ..moveTo(-1.2, -.9)
          ..cubicTo(-.8, -3.3, 1.8, -3, 2.7, -1.7)
          ..cubicTo(5.2, -2.2, 7, -.3, 6.1, 1.6)
          ..cubicTo(5.5, 3.1, 1.3, 3.1, -.1, 1.6)
          ..close();
        fill(coat);
        oval(3.9, .6, 2.6, 1.65, light);
        oval(.1, -2.7, .6, .65, coat);
        oval(.15, -2.8, .27, .33, shade);
        oval(1.65, -1.8, .65, .5, coat);
        oval(1.8, -1.9, .22, .18, ink);
        oval(5.4, -.05, .4, .24, shade);
        line(2, 1.6, 5.8, 1.3, shade, .25);
      case Species.tapir:
        _path
          ..reset()
          ..moveTo(-.9, -1.4)
          ..cubicTo(.7, -2.5, 2, -1.1, 2.8, -.2)
          ..cubicTo(4.3, .3, 4.8, 1.7, 3.8, 2.6)
          ..quadraticBezierTo(3.2, 3, 3.3, 2)
          ..lineTo(2.7, 1.2)
          ..quadraticBezierTo(.4, 1.9, -.8, .4)
          ..close();
        fill(coat);
        oval(-.3, -2, .65, .95, light);
        oval(-.25, -2, .4, .65, shade);
        oval(1.55, -.7, .2, .18, ink);
        line(1.3, .9, 2.9, 1.1, shade, .22);
      case Species.warthog:
        _path
          ..reset()
          ..moveTo(-.6, -1.3)
          ..quadraticBezierTo(1.1, -2.3, 2.3, -.7)
          ..lineTo(4.9, .4)
          ..quadraticBezierTo(5.5, 1.7, 4.3, 2)
          ..lineTo(1.7, 1.5)
          ..quadraticBezierTo(-.4, 1.7, -.6, -1.3)
          ..close();
        fill(coat);
        oval(4.6, 1, .8, .7, light);
        poly(const [-.4, -1.3, -.9, -3.4, .7, -2.8, 1, -1.3], coat);
        oval(1.6, .1, .7, .45, shade);
        _path
          ..reset()
          ..moveTo(2.4, 1.2)
          ..quadraticBezierTo(3.8, .6, 3.8, -1.5)
          ..quadraticBezierTo(4.7, .8, 2.8, 1.8)
          ..close();
        fill(ivory);
        _path
          ..reset()
          ..moveTo(1.8, 1.1)
          ..quadraticBezierTo(1.4, .2, 1.9, -.5)
          ..lineTo(2.4, 1.1)
          ..close();
        fill(ivory);
        oval(1.4, -.9, .2, .18, ink);
        oval(4.95, .8, .18, .25, shade);
      case Species.otter:
        _path
          ..reset()
          ..moveTo(-.9, -.5)
          ..cubicTo(-.4, -2.2, 1.5, -2, 2.2, -1)
          ..quadraticBezierTo(3.8, -.7, 3.4, .2)
          ..quadraticBezierTo(2.3, 1.6, .3, 1)
          ..close();
        fill(coat);
        oval(1.9, .35 + .2 * grazing, 1.4, .65 + .2 * grazing, light);
        if (grazing > 0) {
          fish(3, .65);
          line(1.7, .65, 3.2, .55, ink, .35 * grazing);
        }
        oval(.1, -1.45, .43, .45, shade);
        oval(1.9, -.85, .21, .18, ink);
        oval(3.2, -.05, .3, .22, ink);
        line(2.5, .3, 3.9, .6, light, .14);
        line(2.4, .5, 3.7, 1, light, .14);
      case Species.walrus:
        _path
          ..reset()
          ..moveTo(-1.3, .2)
          ..cubicTo(-1.9, -2.2, -.1, -3.7, 1.8, -2.8)
          ..cubicTo(3.3, -2.4, 3.5, .3, 2.4, 1.2)
          ..quadraticBezierTo(.5, 2.3, -1.3, .2)
          ..close();
        fill(coat);
        oval(
          1.1,
          .05 + .15 * grazing,
          1.6 - .2 * grazing,
          1.0 + .2 * grazing,
          light,
        );
        if (grazing > 0) {
          oval(1.5, .65, .45 * grazing, .32 * grazing, ink);
        }
        // Two separate downward tusks remain readable at map scale.
        _path
          ..reset()
          ..moveTo(.3, .5)
          ..lineTo(1.1, .5)
          ..quadraticBezierTo(1.6, 3.1, .3, 4)
          ..quadraticBezierTo(.7, 2.2, .3, .5)
          ..close();
        fill(ivory);
        _path
          ..reset()
          ..moveTo(2, .3)
          ..lineTo(2.7, .3)
          ..quadraticBezierTo(3.4, 2.6, 2.3, 3.7)
          ..quadraticBezierTo(2.6, 2, 2, .3)
          ..close();
        fill(ivory);
        oval(1.6, -.3, .42, .26, shade);
        oval(.4, -1.6, .21, .19, ink);
        oval(2.25, -1.4, .19, .18, ink);
        line(.6, .1, -.8, .35, shade, .18);
        line(1.9, 0, 3.2, .5, shade, .18);
      case Species.seal:
        _path
          ..reset()
          ..moveTo(-.9, -.3)
          ..cubicTo(-1.4, -2.2, .6, -3.1, 1.7, -1.9)
          ..quadraticBezierTo(3.5, -1.6, 3, -.5)
          ..quadraticBezierTo(1.6, .9, -.2, 1)
          ..close();
        fill(coat);
        oval(2, -.6 + .18 * grazing, 1, .65 + .16 * grazing, light);
        if (grazing > 0) {
          fish(2.8, .1);
          line(1.6, -.05, 2.9, -.2, ink, .35 * grazing);
        }
        oval(1.25, -1.6, .24, .23, ink);
        oval(2.85, -.9, .26, .18, ink);
        line(2.1, -.4, 3.6, -.15, shade, .16);
        line(2, -.2, 3.3, .55, shade, .16);
      case Species.crocodile:
        _path
          ..reset()
          ..moveTo(-1, -.7)
          ..quadraticBezierTo(.2, -2.1, 1.6, -1.1)
          ..lineTo(5.8, -.45)
          ..quadraticBezierTo(6.8, -.15, 6.2, .7)
          ..lineTo(1.5, 1)
          ..quadraticBezierTo(-.3, 1.4, -1, -.7)
          ..close();
        fill(coat);
        _path
          ..reset()
          ..moveTo(.9, .6)
          ..lineTo(6.2, .35)
          ..lineTo(5.9, .9 + .4 * grazing)
          ..lineTo(1.6, 1.05 + .15 * grazing)
          ..close();
        fill(light);
        oval(.9, -1.2, .7, .55, coat);
        oval(1.1, -1.35, .24, .16, ink);
        oval(5.7, -.2, .25, .15, shade);
        line(1.8, .35, 6.1, .2 + .22 * grazing, shade, .2 + .28 * grazing);
      case Species.monitorLizard:
        _path
          ..reset()
          ..moveTo(-.8, .7)
          ..cubicTo(-.4, -.6, .3, -1.5, 1.3, -1.2)
          ..lineTo(3.7, -.5)
          ..quadraticBezierTo(4.3, -.1, 3.7, .4)
          ..lineTo(1.3, .7)
          ..lineTo(.1, 1.4)
          ..close();
        fill(coat);
        line(.5, 1.05, 3.7, .35 + .3 * grazing, light, .35 + .2 * grazing);
        if (grazing > 0) {
          line(1.3, .55, 3.7, .25, ink, .22 * grazing);
        }
        oval(1.5, -.65, .22, .17, ink);
        oval(3.35, -.25, .15, .12, shade);
      default:
        break;
    }
    c.restore();
    c.restore();
  }
}
