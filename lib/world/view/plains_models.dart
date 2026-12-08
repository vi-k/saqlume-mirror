import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_scale.dart';
import 'gait_motion.dart';

/// Plains herbivores with species-specific geometry.
abstract final class PlainsModels {
  static bool supports(Species species) => switch (species) {
    Species.muskOx ||
    Species.saiga ||
    Species.camel ||
    Species.gazelle ||
    Species.wildAss ||
    Species.ibex ||
    Species.mouflon ||
    Species.sambar ||
    Species.argali ||
    Species.yak ||
    Species.antelope ||
    Species.zebra ||
    Species.buffalo ||
    Species.giraffe ||
    Species.fallowDeer => true,
    _ => false,
  };

  static final _path = Path();
  static final _torso = Path();
  static final _neck = Path();
  static final _bodyPattern = Path()..fillType = PathFillType.evenOdd;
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
    double? gaitPhase,
    GaitFrame? gait,
    required Color Function(int argb) tint,
  }) {
    assert(supports(species));
    final ox = species == Species.muskOx;
    final yak = species == Species.yak;
    final buffalo = species == Species.buffalo;
    final heavy = ox || yak || buffalo;
    final camel = species == Species.camel;
    final giraffe = species == Species.giraffe;
    final zebra = species == Species.zebra;
    final ass = species == Species.wildAss;
    final equine = zebra || ass;
    final saiga = species == Species.saiga;
    final gazelle = species == Species.gazelle;
    final antelope = species == Species.antelope;
    final ibex = species == Species.ibex;
    final argali = species == Species.argali;
    final mouflon = species == Species.mouflon;
    final sheep = argali || mouflon;
    final fallow = species == Species.fallowDeer;
    final sambar = species == Species.sambar;
    final deer = fallow || sambar;
    final wool = ox || yak;
    final coat = tint(switch (species) {
      Species.muskOx => 0xff58483c,
      Species.yak => 0xff493d36,
      Species.buffalo => 0xff625f54,
      Species.camel => 0xffb49a72,
      Species.saiga => 0xffc7b18a,
      Species.gazelle => 0xffbd986a,
      Species.antelope => 0xffa18c64,
      Species.wildAss => 0xffa69f89,
      Species.zebra => 0xffdedbd0,
      Species.ibex => 0xff998875,
      Species.mouflon => 0xff936b50,
      Species.argali => 0xffa0957d,
      Species.sambar => 0xff766452,
      Species.fallowDeer => 0xffae855e,
      Species.giraffe => 0xffc7ae78,
      _ => 0xffa18c64,
    });
    final shade = tint(heavy ? 0xff39352f : 0xff766650);
    final pale = tint(heavy ? 0xffa99d81 : 0xffdfd3b7);
    final ink = tint(0xff39372f);
    final horn = tint(0xff8b8067);
    final patch = tint(0xff8c6745);
    final scale = (age < 1 ? .6 : 1.0) * animalModelScale(species);
    final paint = _paint
      ..isAntiAlias = true
      ..blendMode = BlendMode.srcOver;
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
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..strokeWidth = width
          ..color = color,
      );
    }

    void oval(double cx, double cy, double rx, double ry, Color color) {
      _path
        ..reset()
        ..addOval(Rect.fromLTRB(cx - rx, cy - ry, cx + rx, cy + ry));
      fill(color);
    }

    void line(
      double x1,
      double y1,
      double x2,
      double y2,
      Color color,
      double width,
    ) {
      _path
        ..reset()
        ..moveTo(x1, y1)
        ..lineTo(x2, y2);
      stroke(color, width);
    }

    c.save();
    c.translate(x, y - fall);
    if (swim && fall <= 0) {
      c.clipRect(const Rect.fromLTRB(-40, -50, 40, 0));
      c.translate(
        0,
        (giraffe
                ? 7
                : heavy
                ? 3
                : 4.5) *
            scale,
      );
    }
    final facing = dir & 3;
    _matrix.fillRange(0, 16, 0);
    _matrix[0] = (facing == 1 || facing == 2 ? -1 : 1) * scale;
    _matrix[1] = (facing < 2 ? .23 : -.23) * scale;
    _matrix[5] = scale;
    _matrix[10] = 1;
    _matrix[15] = 1;
    c.transform(_matrix);
    gait = gait?.scaled(scale, scale);
    gait = gait?.stretchBody(c);
    if (swim || fall > 0) {
      stride = 0;
      grazing = 0;
    }
    // Dimensions describe actual anatomy, before the shared map scale.
    final rear = camel
        ? -7.0
        : heavy
        ? -6.5
        : giraffe
        ? -5.4
        : -4.5;
    final front = camel
        ? 4.8
        : heavy
        ? 4.2
        : giraffe
        ? 3.2
        : 2.7;
    final hip = giraffe
        ? -9.0
        : camel
        ? -7.5
        : heavy
        ? -4.5
        : -5.5;
    final top = giraffe
        ? -12.0
        : camel
        ? -11.0
        : heavy
        ? -9.0
        : gazelle
        ? -8.0
        : -8.8;
    final belly = heavy
        ? -3.5
        : giraffe
        ? -8.2
        : camel
        ? -6.4
        : -4.9;

    void leg(double root, bool hind, bool far, double phase) {
      c.save();
      c.translate(root + (far ? -.65 : 0), hip);
      if (gaitPhase != null && grazing == 0 && !swim && fall <= 0) {
        final foot =
            GaitMotion.foot(
              species,
              gaitPhase,
              fore: !hind,
              far: far,
              frame: gait,
            ).at(
              Offset(
                root + (far ? -.65 : 0),
                -(far ? .55 : 0) - (camel ? .325 : .25),
              ),
              reach: heavy
                  ? .65
                  : camel || giraffe
                  ? 1.1
                  : .9,
              clearance: heavy ? .55 : .85,
            );
        final reach = heavy
            ? .65
            : camel || giraffe
            ? 1.1
            : .9;
        final lift = foot.lift * (heavy ? .55 : .85);
        final toe = foot.swing * reach;
        // Keep the hip fixed and the sole parallel to the ground. Bending
        // the lower leg lifts the hoof without rotating it through the soil.
        final length = -hip - (far ? .55 : 0) - (camel ? .325 : .25) - lift;
        final width = heavy
            ? .8
            : gazelle
            ? .36
            : .5;
        final knee = (hind ? -1.0 : .22) + toe * .4;
        _path
          ..reset()
          ..moveTo(-width, -.7)
          ..cubicTo(
            width + .8,
            -.9,
            width + .5,
            length * .3,
            knee + width,
            length * .48,
          )
          ..lineTo(knee + width * .5, length * .62)
          ..lineTo(toe + width * .55, length - .55)
          ..lineTo(toe + width + .55, length - .15)
          ..lineTo(toe + width + .45, length + .2)
          ..lineTo(toe - width * .7, length + .2)
          ..lineTo(toe - width, length - .6)
          ..lineTo(knee - width * .6, length * .55)
          ..quadraticBezierTo(-width - .9, length * .2, -width, -.7)
          ..close();
        fill(far ? shade : coat);
        line(
          toe - width * .6,
          length,
          toe + width + .4,
          length,
          ink,
          camel ? .65 : .5,
        );
        if (zebra) {
          line(-width, length * .34, width, length * .39, ink, .38);
          line(
            knee - width * .6,
            length * .56,
            knee + width * .5,
            length * .59,
            ink,
            .35,
          );
        }
        c.restore();
        return;
      }
      final step = camel || giraffe || hind
          ? stride
          : stride * (.65 + .35 * stride.abs());
      c.rotate(step * phase * (heavy ? .12 : .2));
      final lift =
          math.max(0, step * phase) *
          (camel || giraffe
              ? 1
              : hind
              ? stride.abs()
              : 1 - stride.abs());
      final length = -hip - (far ? .55 : 0) - lift * .6;
      final width = heavy
          ? .8
          : gazelle
          ? .36
          : .5;
      final knee = hind ? -1.0 : .22;
      _path
        ..reset()
        ..moveTo(-width, -.7)
        ..cubicTo(
          width + .8,
          -.9,
          width + .5,
          length * .3,
          knee + width,
          length * .48,
        )
        ..lineTo(knee + width * .5, length * .62)
        ..lineTo(width * .55, length - .55)
        ..lineTo(width + .55, length - .15)
        ..lineTo(width + .45, length + .2)
        ..lineTo(-width * .7, length + .2)
        ..lineTo(-width, length - .6)
        ..lineTo(knee - width * .6, length * .55)
        ..quadraticBezierTo(-width - .9, length * .2, -width, -.7)
        ..close();
      fill(far ? shade : coat);
      line(-width * .6, length, width + .4, length, ink, camel ? .65 : .5);
      if (zebra) {
        line(-width, length * .34, width, length * .39, ink, .38);
        line(
          knee - width * .6,
          length * .56,
          knee + width * .5,
          length * .59,
          ink,
          .35,
        );
      }
      c.restore();
    }

    // Giraffes browse high foliage; other species reach ground vegetation.
    // The head moves, while the broad neck root remains inside the shoulder.
    final angle =
        grazing *
        (heavy
            ? 1
            : giraffe
            ? -.12
            : 1.65);
    final descent =
        grazing *
        (heavy
            ? 2.2
            : camel
            ? .4
            : 0);
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    double rootX(double x, double y) => x * cosine + (y - descent) * sine;
    double rootY(double x, double y) => -x * sine + (y - descent) * cosine;
    final neck = giraffe
        ? 10.0
        : camel
        ? 5.5
        : equine
        ? 4.7
        : deer
        ? 4.4
        : heavy
        ? 1.5
        : 3.1;
    final hx = giraffe
        ? 4.0
        : camel
        ? 4.7
        : heavy
        ? 2.6
        : 2.7;
    final hy = -neck;
    double headX(double x, double y) => front - .6 + x * cosine - y * sine;
    double headY(double x, double y) =>
        hip - .8 + descent + x * sine + y * cosine;
    // The withers belong to the body. Their tangent flows into the nape,
    // rather than leaving a vertical chest behind a separately rotating neck.
    final shoulderX = heavy ? 1.0 : front - (camel ? 1.8 : 1.5);
    final shoulderY =
        top +
        (heavy
            ? -1.2
            : camel
            ? .5
            : -.2);

    void neckContour(Path path) {
      path
        ..cubicTo(
          shoulderX + 1.5,
          shoulderY,
          headX(hx - 2.3, hy - .3),
          headY(hx - 2.3, hy - .3),
          headX(hx - .7, hy - .6),
          headY(hx - .7, hy - .6),
        )
        ..lineTo(headX(hx + .6, hy + .3), headY(hx + .6, hy + .3))
        ..cubicTo(
          headX(hx - .4, hy + 2.2),
          headY(hx - .4, hy + 2.2),
          front + 1.4,
          belly + .2,
          front - .2,
          belly + .2,
        );
    }

    _neck
      ..reset()
      ..moveTo(shoulderX, shoulderY);
    neckContour(_neck);
    _neck.close();

    // A thin tail ends in a tuft; yak hair hangs as a full plume.
    _path
      ..reset()
      ..moveTo(rear + .2, top + 1.1)
      ..cubicTo(rear - 1.9, top + 1.3, rear - 1, -3.5, rear - 2, -2.6);
    stroke(wool ? shade : coat, yak ? 1.4 : .55);
    if (equine || buffalo || giraffe || yak) {
      _path
        ..reset()
        ..moveTo(rear - 1.8, -4.1)
        ..quadraticBezierTo(rear - 3, -2.8, rear - 2.2, -1.7)
        ..quadraticBezierTo(rear - .5, -2.7, rear - 1.8, -4.1)
        ..close();
      fill(ink);
    }
    leg(rear + 1.5, true, true, 1);
    leg(front - .2, false, true, camel || giraffe ? 1 : -1);

    _path
      ..reset()
      ..moveTo(rear, belly - .5)
      ..cubicTo(rear - 1.1, top + 1, rear - .4, top - .6, rear + 2, top);
    if (camel) {
      // Bactrian saddle: two distinct soft peaks and a deep middle notch.
      _path
        ..cubicTo(-4.7, -11.3, -5.4, -15.4, -3.7, -14.6)
        ..cubicTo(-2.5, -14.2, -2.6, -11.1, -.9, -11.5)
        ..cubicTo(.2, -11.8, .1, -15.6, 1.7, -14.7)
        ..cubicTo(3, -14, 2.5, -11.1, shoulderX, shoulderY);
    } else if (heavy) {
      _path.cubicTo(-2, top - .3, -.7, top - 1.5, shoulderX, shoulderY);
    } else {
      _path.cubicTo(
        -1.6,
        top + .6,
        shoulderX - 1,
        shoulderY,
        shoulderX,
        shoulderY,
      );
    }
    neckContour(_path);
    _path
      ..cubicTo(1, belly + 1, -1, belly + .3, -2.5, belly + .1)
      ..quadraticBezierTo(rear + .4, belly + 1, rear, belly - .5)
      ..close();
    fill(coat);
    _torso
      ..reset()
      ..addPath(_path, Offset.zero);
    c.save();
    c.clipPath(_torso);
    // Soft belly light follows the tuck instead of outlining the whole body.
    _path
      ..reset()
      ..moveTo(rear, belly - .3)
      ..cubicTo(-2, belly - .2, 0, belly - 1.4, front + 1, belly - .6)
      ..lineTo(front + 1, 1)
      ..lineTo(rear, 1)
      ..close();
    fill(heavy ? shade : pale);
    if (zebra) {
      c.save();
      _bodyPattern
        ..reset()
        ..addPath(_torso, Offset.zero)
        ..addPath(_neck, Offset.zero);
      c.clipPath(_bodyPattern);
      for (var i = 0; i < 7; i++) {
        final px = rear + .5 + i * 1.15;
        _path
          ..reset()
          ..moveTo(px, top - .7)
          ..cubicTo(px - 1.1, top + 1, px + 1, belly - 1.5, px - .6, belly + .7)
          ..lineTo(px + .15, belly + .7)
          ..cubicTo(px + 1.5, belly - 1.2, px - .1, top + 1, px + .65, top - .7)
          ..close();
        fill(ink);
      }
      c.restore();
    } else if (giraffe) {
      for (var i = 0; i < 6; i++) {
        final px = rear + .5 + (i % 3) * 2.5;
        final py = top + .6 + (i ~/ 3) * 2.1;
        _path
          ..reset()
          ..moveTo(px, py)
          ..lineTo(px + 1.4, py - .2)
          ..lineTo(px + 1.8, py + 1)
          ..lineTo(px + .9, py + 1.6)
          ..lineTo(px - .3, py + 1)
          ..close();
        fill(patch);
      }
    } else if (fallow) {
      for (var i = 0; i < 9; i++) {
        oval(-3.6 + (i % 5) * 1.4, -7.5 + (i ~/ 5) * 1.25, .25, .2, pale);
      }
    } else if (mouflon) {
      _path
        ..reset()
        ..moveTo(-2.8, -8.1)
        ..lineTo(-.5, -7.6)
        ..lineTo(-.8, -5.9)
        ..quadraticBezierTo(-2, -5.3, -2.8, -6.2)
        ..close();
      fill(pale);
    } else if (gazelle || antelope) {
      _path
        ..reset()
        ..moveTo(rear, belly - .65)
        ..quadraticBezierTo(-1, belly - .1, front, belly - 1)
        ..lineTo(front, belly - .5)
        ..quadraticBezierTo(-1, belly + .6, rear, belly)
        ..close();
      fill(shade);
    }
    c.restore();
    leg(rear + 1, true, false, -1);
    leg(front - .4, false, false, camel || giraffe ? -1 : 1);
    if (wool) {
      c.save();
      _path
        ..reset()
        ..addPath(_torso, Offset.zero)
        ..addRect(Rect.fromLTRB(rear - 1, belly, front + 1, 1));
      c.clipPath(_path);
      // The broken hem conceals short upper legs, but leaves hooves visible.
      _path
        ..reset()
        ..moveTo(rear - .2, top + 2)
        ..cubicTo(-3.7, top + 2.5, .2, top + .3, front + .3, top + 1.5)
        ..lineTo(front + .6, -1.7)
        ..lineTo(front - .4, -2.3)
        ..lineTo(front - 1, -1.1)
        ..lineTo(1.5, -2)
        ..lineTo(.7, -1.1)
        ..lineTo(-.2, -1.9)
        ..lineTo(-1.7, -1.3)
        ..lineTo(-2.6, -2)
        ..lineTo(-4, -1.2)
        ..lineTo(-4.6, -2.2)
        ..lineTo(rear - .4, -1.6)
        ..close();
      fill(coat);
      _path
        ..reset()
        ..moveTo(rear + 1, top + 1.3)
        ..cubicTo(-3.8, top - .2, -1, top + .7, 1.2, top + .5);
      stroke(ox ? pale : shade, ox ? 1.4 : .8);
      c.restore();
    }

    c.save();
    c.clipPath(_torso);
    c.translate(front - .6, hip - .8 + descent);
    c.rotate(angle);
    if (equine || giraffe) {
      _path
        ..reset()
        ..moveTo(
          rootX(shoulderX - front + .6, shoulderY - hip + .8),
          rootY(shoulderX - front + .6, shoulderY - hip + .8),
        )
        ..cubicTo(
          rootX(shoulderX + 1.5 - front + .6, shoulderY - hip + .8),
          rootY(shoulderX + 1.5 - front + .6, shoulderY - hip + .8),
          hx - 2.3,
          hy - .3,
          hx - .7,
          hy - .6,
        );
      stroke(shade, giraffe ? .8 : 1.2);
    }
    if (giraffe) {
      for (var i = 0; i < 5; i++) {
        final py = -.7 - i * 1.9;
        final px = .65 + i * .55;
        _path
          ..reset()
          ..moveTo(px - .4, py)
          ..lineTo(px + .7, py - .2)
          ..lineTo(px + .9, py - 1.3)
          ..lineTo(px, py - 1.4)
          ..close();
        fill(patch);
      }
    }
    if (sambar || ibex || camel) {
      _path
        ..reset()
        ..moveTo(rootX(1.2, -.6), rootY(1.2, -.6))
        ..lineTo(rootX(2.1, -.8), rootY(2.1, -.8))
        ..lineTo(rootX(1.1, 1.8), rootY(1.1, 1.8))
        ..lineTo(rootX(.5, .6), rootY(.5, .6))
        ..close();
      fill(shade);
    }
    if (zebra) {
      // Bands follow cross-sections of the deforming neck, meeting the body
      // pattern at the shoulder instead of crossing it as a rigid overlay.
      Offset cubic(Offset a, Offset b, Offset d, Offset e, double t) {
        final u = 1 - t;
        return a * (u * u * u) +
            b * (3 * u * u * t) +
            d * (3 * u * t * t) +
            e * (t * t * t);
      }

      Offset fixed(double x, double y) => Offset(
        rootX(x - front + .6, y - hip + .8),
        rootY(x - front + .6, y - hip + .8),
      );
      Offset upper(double t) => cubic(
        fixed(shoulderX, shoulderY),
        fixed(shoulderX + 1.5, shoulderY),
        Offset(hx - 2.3, hy - .3),
        Offset(hx - .7, hy - .6),
        t,
      );
      Offset lower(double t) => cubic(
        fixed(front - .2, belly + .2),
        fixed(front + 1.4, belly + .2),
        Offset(hx - .4, hy + 2.2),
        Offset(hx + .6, hy + .3),
        t,
      );
      for (var i = 0; i < 4; i++) {
        final t = .08 + i * .22;
        final a = upper(t);
        final b = upper(t + .08);
        final d = lower(t + .08);
        final e = lower(t);
        _path
          ..reset()
          ..moveTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy)
          ..lineTo(d.dx, d.dy)
          ..lineTo(e.dx, e.dy)
          ..close();
        fill(ink);
      }
    }
    c.restore();
    c.save();
    c.translate(front - .6, hip - .8 + descent);
    c.rotate(angle);
    // Ears remain part of the head pose, including long upright donkey ears.
    final ear = ass
        ? 2.8
        : deer
        ? 1.6
        : 1.1;
    _path
      ..reset()
      ..moveTo(hx - .5, hy)
      ..quadraticBezierTo(hx - 2.2, hy - ear, hx - 1.2, hy - ear - .3)
      ..quadraticBezierTo(hx - .3, hy - ear, hx + .1, hy - .1)
      ..close();
    fill(shade);
    _path
      ..reset()
      ..moveTo(hx + .2, hy - .2)
      ..quadraticBezierTo(hx + .1, hy - ear - 1, hx + .8, hy - ear - .7)
      ..quadraticBezierTo(hx + 1.3, hy - ear + .2, hx + .8, hy)
      ..close();
    fill(coat);
    final muzzle = equine
        ? 2.9
        : camel
        ? 3.0
        : saiga
        ? 2.8
        : heavy
        ? 2.0
        : 2.2;
    _path
      ..reset()
      ..moveTo(hx - .7, hy + .4)
      ..cubicTo(hx - 1, hy - 1.2, hx + .6, hy - 1.5, hx + 1.2, hy - .6);
    if (saiga) {
      _path
        ..cubicTo(hx + 2.6, hy - .5, hx + 3.3, hy + 1, hx + 2.7, hy + 1.9)
        ..quadraticBezierTo(hx + 1.8, hy + 2.3, hx + 1.8, hy + 1.2);
    } else {
      _path
        ..lineTo(hx + muzzle, hy + .6)
        ..quadraticBezierTo(
          hx + muzzle + .2,
          hy + 1.5,
          hx + muzzle - .7,
          hy + 1.6,
        );
    }
    _path
      ..cubicTo(hx + .7, hy + 1.6, hx - .8, hy + 1.8, hx - .7, hy + .4)
      ..close();
    fill(coat);
    if (equine || heavy || saiga) {
      oval(
        hx + muzzle - .4,
        hy + 1.05,
        saiga ? .65 : .7,
        .45,
        equine ? pale : shade,
      );
    }
    if (gazelle) {
      line(hx + .3, hy - .6, hx + 1.8, hy + .9, pale, .6);
      line(hx + .5, hy - .2, hx + 1.5, hy + .9, shade, .3);
    }
    oval(hx + .9, hy - .15, .19, .18, ink);
    oval(hx + muzzle - .1, hy + .85, .15, .13, ink);
    if (giraffe && grazing > 0) {
      // A small leaf meets the lips, growing continuously with the pose.
      final tipX = hx + muzzle;
      final tipY = hy + 1;
      _path
        ..reset()
        ..moveTo(tipX, tipY)
        ..quadraticBezierTo(
          tipX + grazing,
          tipY - 1.2 * grazing,
          tipX + 2 * grazing,
          tipY - grazing,
        )
        ..quadraticBezierTo(
          tipX + 1.4 * grazing,
          tipY + .5 * grazing,
          tipX,
          tipY,
        )
        ..close();
      fill(tint(0xff64834b));
    }
    if (age >= 1) {
      if (sheep) {
        // A broad open curl, with a visible inner face rather than a disk.
        final radius = argali ? 2.25 : 1.65;
        for (var side = 0; side < 2; side++) {
          final dx = side == 0 ? -.55 : .15;
          _path
            ..reset()
            ..moveTo(hx + dx + .4, hy - .5)
            ..cubicTo(
              hx + dx + .8,
              hy - radius - 1.3,
              hx + dx - radius - 1,
              hy - radius - 1,
              hx + dx - radius,
              hy + .2,
            )
            ..cubicTo(
              hx + dx - radius + .5,
              hy + 1.9,
              hx + dx + 1,
              hy + 1.5,
              hx + dx + .4,
              hy + .1,
            );
          stroke(side == 0 ? shade : horn, argali ? 1.05 : .8);
        }
      } else if (heavy) {
        for (final sign in const [-1.0, 1.0]) {
          _path
            ..reset()
            ..moveTo(hx, hy - .7)
            ..cubicTo(
              hx + sign * 1.7,
              hy + (buffalo ? .4 : .7),
              hx + sign * 3.2,
              hy + .9,
              hx + sign * 3,
              hy - 1.9,
            );
          stroke(horn, buffalo ? .95 : .65);
        }
        if (buffalo || ox) {
          oval(hx, hy - .7, 1, .45, horn);
        }
      } else if (ibex) {
        for (final dx in const [-.5, .4]) {
          _path
            ..reset()
            ..moveTo(hx + dx, hy - .7)
            ..cubicTo(
              hx + dx + .4,
              hy - 4.7,
              hx + dx - 2.6,
              hy - 6.2,
              hx + dx - 3.1,
              hy - 4.7,
            );
          stroke(horn, .72);
          for (var i = 0; i < 3; i++) {
            line(
              hx + dx - .1 - i * .35,
              hy - 2 - i * .8,
              hx + dx + .35 - i * .35,
              hy - 2.2 - i * .8,
              shade,
              .2,
            );
          }
        }
      } else if (deer && age >= 2) {
        for (final dx in const [-.7, .6]) {
          _path
            ..reset()
            ..moveTo(hx + dx, hy - .7)
            ..quadraticBezierTo(
              hx + dx - .4,
              hy - 3.4,
              hx + dx - 1.8,
              hy - 4.5,
            );
          stroke(horn, .45);
          line(hx + dx - .3, hy - 2.4, hx + dx + 1, hy - 3.8, horn, .35);
          line(hx + dx - .9, hy - 3.5, hx + dx - .5, hy - 4.8, horn, .3);
          if (fallow) {
            _path
              ..reset()
              ..moveTo(hx + dx - .6, hy - 2.9)
              ..lineTo(hx + dx - 2.7, hy - 4.2)
              ..lineTo(hx + dx - 2.1, hy - 4.2)
              ..lineTo(hx + dx - 2, hy - 5.1)
              ..lineTo(hx + dx - 1.4, hy - 4.6)
              ..lineTo(hx + dx - .9, hy - 5.2)
              ..lineTo(hx + dx - .5, hy - 4.2)
              ..lineTo(hx + dx + .2, hy - 4.4)
              ..close();
            fill(horn);
          }
        }
      } else if (saiga || gazelle || antelope) {
        for (final dx in const [-.5, .5]) {
          _path
            ..reset()
            ..moveTo(hx + dx, hy - .7)
            ..cubicTo(
              hx + dx - .5,
              hy - 2,
              hx + dx - 1,
              hy - 3.3,
              hx + dx + (gazelle ? .25 : -.7),
              hy - (antelope ? 5.0 : 3.7),
            );
          stroke(saiga ? pale : shade, saiga ? .45 : .5);
        }
      } else if (giraffe) {
        for (final dx in const [-.4, .7]) {
          line(hx + dx, hy - .7, hx + dx - .15, hy - 2, coat, .45);
          oval(hx + dx - .15, hy - 2, .3, .25, shade);
        }
      }
    }
    c.restore();
    c.restore();
  }
}
