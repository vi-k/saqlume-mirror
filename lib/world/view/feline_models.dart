import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_scale.dart';
import 'gait_motion.dart';

/// The selected fluid silhouettes, posed without changing simulation state.
abstract final class FelineModels {
  static bool supports(Species species) => switch (species) {
    Species.lynx ||
    Species.cheetah ||
    Species.tiger ||
    Species.lion ||
    Species.leopard ||
    Species.snowLeopard => true,
    _ => false,
  };
  static final _path = Path();
  static final _paint = Paint();
  static final _matrix = Float64List(16);

  static void draw(
    Canvas c,
    Species s,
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
    assert(supports(s));
    final lynx = s == Species.lynx,
        cheetah = s == Species.cheetah,
        tiger = s == Species.tiger,
        lion = s == Species.lion,
        snow = s == Species.snowLeopard;
    final coat = tint(
      lynx
          ? 0xffb49670
          : cheetah
          ? 0xffcca363
          : tiger
          ? 0xffce823a
          : lion
          ? 0xffc6a267
          : snow
          ? 0xffc3cbc9
          : 0xffc8a45f,
    );
    final pale = tint(snow ? 0xffeef0e9 : 0xffeee0bc);
    final shade = tint(
      tiger
          ? 0xff965332
          : lion
          ? 0xff947041
          : snow
          ? 0xff849490
          : 0xff8f713f,
    );
    final ink = tint(snow ? 0xff536360 : 0xff392e29);
    final young = (age < 1 ? .6 : 1.0) * animalModelScale(s);
    final paint = _paint
      ..isAntiAlias = true
      ..blendMode = BlendMode.srcOver;
    void fill(Path p, Color color) {
      c.drawPath(
        p,
        paint
          ..style = PaintingStyle.fill
          ..color = color,
      );
    }

    Path poly(List<double> a) {
      final p = _path
        ..reset()
        ..moveTo(a[0], a[1]);
      for (var i = 2; i < a.length; i += 2) {
        p.lineTo(a[i], a[i + 1]);
      }
      return p..close();
    }

    void pg(List<double> a, Color col) => fill(poly(a), col);
    void oval(double x, double y, double rx, double ry, Color col) {
      fill(
        _path
          ..reset()
          ..addOval(
            Rect.fromCenter(
              center: Offset(x, y),
              width: rx * 2,
              height: ry * 2,
            ),
          ),
        col,
      );
    }

    void stroke(Path p, Color col, double width) {
      c.drawPath(
        p,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = col,
      );
    }

    void line(List<double> a, Color col, double width) {
      final p = _path
        ..reset()
        ..moveTo(a[0], a[1]);
      for (var i = 2; i < a.length; i += 2) {
        p.lineTo(a[i], a[i + 1]);
      }
      stroke(p, col, width);
    }

    c.save();
    c.translate(x, y - fall);
    if (swim && fall <= 0) {
      c.clipRect(const Rect.fromLTRB(-30, -30, 30, 0));
      c.translate(0, 3 * young);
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
    if (cheetah) {
      c.scale(1.03, 1.18);
      gait = gait?.scaled(1.03, 1.18);
    }
    c.translate(0, -1.2);
    gait = gait?.translated(0, -1.2);
    if (swim || fall > 0) {
      grazing = 0;
      stride = 0;
    }
    final walking = gaitPhase != null && grazing == 0 && !swim && fall <= 0;
    void limb(double x, double y, double phase, {required bool far}) {
      c.save();
      c.translate(x, y);
      if (walking) {
        final fore = x > 0;
        final foot =
            GaitMotion.foot(s, gaitPhase, fore: fore, far: far, frame: gait).at(
              Offset(x, far ? (fore ? 0 : .2) : 1.2),
              reach: cheetah ? 1.1 : .9,
              clearance: .85,
            );
        final ground = far ? (fore ? 0.0 : .2) : 1.2;
        final length = ground - y;
        // Shear and shorten the existing contour about its fixed root. The
        // sole stays level, and the coat markings follow the same deformation.
        _matrix.fillRange(0, 16, 0);
        _matrix[0] = 1;
        _matrix[4] = foot.swing * (cheetah ? 1.1 : .9) / length;
        _matrix[5] = 1 - foot.lift * .85 / length;
        _matrix[10] = 1;
        _matrix[15] = 1;
        c.transform(_matrix);
      } else {
        c.rotate(stride * phase * .15);
      }
      c.translate(-x, -y);
    }

    // Low, fluid side profile: the torso flows into the shoulder and cheeks.
    if (lynx) {
      // The bobbed tail ends in a broad dark tip, never a leopard's long curl.
      stroke(
        (_path..reset())
          ..moveTo(-5.2, -4.9)
          ..quadraticBezierTo(-7.0, -5.1, -7.4, -3.5),
        coat,
        1.35,
      );
      line([-7.2, -4, -7.4, -3.5], ink, 1.2);
    } else {
      final tail = (_path..reset())
        ..moveTo(-5, -4.7)
        ..cubicTo(-8, -5.2, -10, -3.4, -10.4, -.9)
        ..cubicTo(-10.8, 1, -12, .8, -11.8, -.3);
      stroke(
        tail,
        coat,
        snow
            ? 1.65
            : cheetah
            ? .7
            : .85,
      );
      if (lion) oval(-11.8, -.3, .65, .85, ink);
      if (tiger || snow || cheetah) {
        line([-8.8, -3.9, -8.4, -3.2], ink, .35);
        line([-10, -2.3, -9.5, -2.0], ink, .35);
      }
    }
    // Far legs tuck under the body and do not share the near legs' silhouette.
    limb(-4.0, -4.5, 1, far: true);
    fill(
      (_path..reset())
        ..moveTo(-4.8, -4.6)
        ..cubicTo(-3, -4.5, -1.8, -3.2, -2.7, -2.3)
        ..lineTo(-3.6, -1)
        ..lineTo(-2.5, -.3)
        ..lineTo(-2.6, .2)
        ..lineTo(-4.3, .1)
        ..lineTo(-4.8, -1.1)
        ..lineTo(-3.7, -2.8)
        ..close(),
      shade,
    );
    c.restore();
    limb(3.0, -4.6, -1, far: true);
    fill(
      (_path..reset())
        ..moveTo(2.3, -4.6)
        ..lineTo(3.7, -4.6)
        ..lineTo(3.8, -1.5)
        ..lineTo(5.2, -.6)
        ..lineTo(5.1, .0)
        ..lineTo(3.4, .0)
        ..lineTo(2.4, -1.3)
        ..close(),
      shade,
    );
    c.restore();
    final arch = gait?.spineArch ?? 0;
    final body = (_path..reset())
      ..moveTo(-5.8, -3.6)
      ..cubicTo(-7.0, -5.5, -5.6, -7.7, -3.4, -7.0)
      ..cubicTo(-1, -6.1 - arch, .8, -7.4 - arch, 2.7, -7.1)
      ..cubicTo(4.6, -7.1, 5.5, -5.8, 5.2, -4.3)
      ..cubicTo(4.6, -2.6, 2.8, -2.5, .9, -3.5)
      ..cubicTo(-1.4, -4.2 - arch, -3.2, -2.5 - arch, -5.8, -3.6)
      ..close();
    fill(body, coat);
    c.save();
    c.clipPath(body);
    fill(
      (_path..reset())
        ..moveTo(-5.6, -3.8)
        ..cubicTo(-2.9, -3.1, -1.4, -4.7, .8, -4.4)
        ..cubicTo(2.5, -4.1, 3.4, -2.9, 5.1, -4)
        ..lineTo(5.4, -1.8)
        ..lineTo(-6, -2)
        ..close(),
      pale,
    );
    if (tiger) {
      for (final (x, z) in [
        (-5.1, .8),
        (-3.4, .4),
        (-1.6, -.6),
        (.2, -.4),
        (2, .5),
        (3.7, .1),
      ]) {
        fill(
          (_path..reset())
            ..moveTo(x - .3, -8)
            ..lineTo(x + .4, -7.5)
            ..cubicTo(x + .7, -6, x - .4, -5.8, x + z, -3.7)
            ..cubicTo(x - .6, -4.2, x - .8, -5.9, x - .3, -8)
            ..close(),
          ink,
        );
      }
    } else if (lynx || cheetah) {
      for (final (x, y) in [
        (-4.8, -5.9),
        (-3.1, -6.2),
        (-1.4, -5.7),
        (.4, -6.1),
        (2.2, -6.3),
        (3.8, -5.3),
        (-3.9, -4.5),
        (-2.1, -4.3),
        (.2, -4.9),
        (1.9, -4.4),
      ]) {
        oval(x, y, lynx ? .19 : .24, lynx ? .24 : .27, ink);
      }
    } else if (!lion) {
      for (final (x, y) in [
        (-4.5, -5.7),
        (-2.8, -5.7),
        (-1.0, -5.0),
        (.7, -5.7),
        (2.5, -5.3),
        (3.9, -4.7),
        (-3.6, -4.2),
      ]) {
        stroke(
          (_path..reset())
            ..moveTo(x - .2, y + .4)
            ..cubicTo(x - .9, y + .2, x - .6, y - .7, x + .1, y - .5),
          ink,
          .25,
        );
        stroke(
          (_path..reset())
            ..moveTo(x + .3, y - .3)
            ..quadraticBezierTo(x + .7, y + .2, x + .1, y + .4),
          ink,
          .23,
        );
      }
    }
    c.restore();
    // Large thigh, bent hock, then flat paw; a separate shoulder leads the foreleg.
    limb(-4.0, -4.5, -1, far: false);
    fill(
      (_path..reset())
        ..moveTo(-5.5, -4.5)
        ..cubicTo(-5.4, -6.6, -2.4, -5.9, -2.6, -4.2)
        ..cubicTo(-2.7, -3.1, -4.1, -2.3, -4.5, -1.6)
        ..lineTo(-3.8, .4)
        ..lineTo(-2.6, .6)
        ..quadraticBezierTo(-2.2, 1.1, -2.9, 1.2)
        ..lineTo(-4.8, 1.1)
        ..lineTo(-5.9, -1.7)
        ..lineTo(-4.7, -3.2)
        ..close(),
      coat,
    );
    if (tiger) {
      line([-5, -4.9, -3.6, -4.5], ink, .45);
    }
    c.restore();
    limb(2.8, -5, 1, far: false);
    fill(
      (_path..reset())
        ..moveTo(1.8, -5.8)
        ..cubicTo(4.0, -6.7, 4.7, -4.7, 3.6, -3.4)
        ..lineTo(3.1, -.3)
        ..lineTo(4.4, .4)
        ..quadraticBezierTo(4.9, 1.2, 4, 1.2)
        ..lineTo(2.3, 1.0)
        ..lineTo(1.9, -.2)
        ..lineTo(2.3, -3.2)
        ..close(),
      coat,
    );
    if (tiger) {
      line([2.2, -3.2, 3.5, -3], ink, .4);
    }
    c.restore();
    c.save();
    c.translate(4, -4.5);
    c.rotate(grazing * (lynx ? .95 : .65));
    c.translate(-4, 4.5);
    // Thick snow-leopard cheeks and a large rounded lion mane.
    if (lion && age >= 2) {
      fill(
        (_path..reset())
          ..moveTo(2.8, -6.4)
          ..cubicTo(1.9, -10.2, 6.6, -10.7, 7.8, -7.5)
          ..cubicTo(8.9, -5.1, 7, -2.0, 4.9, -2.3)
          ..lineTo(3.8, -1.5)
          ..lineTo(3.2, -3.1)
          ..cubicTo(1.4, -3.8, 2, -5.4, 2.8, -6.4)
          ..close(),
        tint(0xff775138),
      );
      oval(5.1, -6.3, 2.5, 3.0, shade);
    }
    if (lynx) {
      pg([3.5, -6.8, 3.7, -9.4, 5.1, -7.4], coat);
      line([3.7, -9.1, 3.65, -10.2], ink, .26);
    } else {
      oval(4.2, -7.1, .63, .72, coat);
      oval(4.2, -7.2, .3, .38, ink);
    }
    fill(
      (_path..reset())
        ..moveTo(3.6, -4.0)
        ..cubicTo(2.9, -5.6, 3.8, -7.6, 5.3, -7.3)
        ..cubicTo(6.7, -7.4, 7.1, -6.1, 7.6, -5.6)
        ..quadraticBezierTo(8.8, -5.2, 8.4, -4.5)
        ..cubicTo(7.6, -3.4, 5.1, -2.9, 3.6, -4)
        ..close(),
      coat,
    );
    fill(
      (_path..reset())
        ..moveTo(3.8, -4.3)
        ..cubicTo(5.2, -4.9, 5.5, -3.9, 6.5, -4.5)
        ..cubicTo(7.8, -5.3, 8.5, -4.8, 8.3, -4.2)
        ..cubicTo(6.7, -3.3, 4.7, -3.1, 3.8, -4.3)
        ..close(),
      pale,
    );
    if (lynx) {
      pg([5.4, -7.0, 6.2, -9.3, 6.9, -7.0], coat);
      line([6.2, -9, 6.4, -10.2], ink, .28);
      pg([
        3.8,
        -5.3,
        3.0,
        -4.5,
        3.5,
        -4.1,
        2.8,
        -3.6,
        4.3,
        -3,
        5.1,
        -3.5,
        4.5,
        -4.9,
      ], pale);
      line([3.5, -4.2, 4.1, -3.8], shade, .25);
    }
    if (cheetah) line([6.5, -5.7, 6.8, -4.5, 7.2, -4], ink, .3);
    oval(6.5, -5.8, .22, .2, ink);
    oval(8.2, -4.8, .3, .23, ink);
    line([7.2, -4.0, 7.9, -4.1], ink, .16);
    if (tiger) {
      pg([4.6, -7.1, 5.4, -6, 5.7, -6.9], ink);
      line([3.7, -5.3, 4.9, -4.9], ink, .4);
      line([4.0, -4.5, 4.7, -4.1], ink, .35);
    } else if (!lion) {
      oval(5, -6.3, .2, .18, ink);
      oval(4.4, -5.6, .19, .2, ink);
      oval(5.5, -5.4, .18, .18, ink);
    }
    c.restore();
    c.restore();
  }
}
