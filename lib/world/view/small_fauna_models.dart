import 'dart:typed_data';
import 'dart:ui';

import '../sim/nature/species.dart';
import 'animal_gaits.dart';
import 'animal_scale.dart';
import 'gait_motion.dart';
import 'hare_motion.dart';

/// Small mammals with articulated, species-specific silhouettes.
abstract final class SmallFaunaModels {
  static bool supports(Species species) => switch (species) {
    Species.tolaiHare ||
    Species.rabbit ||
    Species.marmot ||
    Species.corsac ||
    Species.fennec ||
    Species.jackal ||
    Species.hyena ||
    Species.monkey ||
    Species.capeHare ||
    Species.sable ||
    Species.slothBear => true,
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
    double? hopPhase,
    double? gaitPhase,
    GaitFrame? gait,
  }) {
    assert(supports(species));
    // Local proportions keep rodents smaller than the uncompressed bear.
    final localScale = switch (species) {
      Species.tolaiHare || Species.capeHare || Species.rabbit => .8,
      Species.marmot || Species.sable => .75,
      Species.monkey => .9,
      _ => 1.0,
    };
    final scale = (age < 1 ? .6 : 1.0) * animalModelScale(species) * localScale;
    _paint
      ..isAntiAlias = true
      ..blendMode = BlendMode.srcOver;
    final (coatCode, shadeCode, paleCode) = switch (species) {
      Species.tolaiHare => (0xffa6997c, 0xff756b56, 0xffded5bd),
      Species.capeHare => (0xffa58a62, 0xff786047, 0xffe4d4b7),
      Species.rabbit => (0xffa99886, 0xff776a5c, 0xffe6ddce),
      Species.marmot => (0xff9a805e, 0xff705b44, 0xffc9b58d),
      Species.corsac => (0xffb8a384, 0xff86735c, 0xffe3d9bd),
      Species.fennec => (0xffd0b68b, 0xffa28a65, 0xffeee1c5),
      Species.jackal => (0xffae885b, 0xff7c644b, 0xffd9c49b),
      Species.hyena => (0xffa39373, 0xff77694f, 0xffc6b89a),
      Species.monkey => (0xff91806a, 0xff625747, 0xffc5ae91),
      Species.sable => (0xff554839, 0xff372f28, 0xffc6a66b),
      _ => (0xff413e38, 0xff2e2d29, 0xffd6cdb3),
    };
    final coat = tint(coatCode), shade = tint(shadeCode), pale = tint(paleCode);
    final ink = tint(0xff302c26);
    c.save();
    c.translate(x, y - fall);
    if (swim && fall <= 0) {
      c.clipRect(const Rect.fromLTRB(-30, -30, 30, 0));
      c.translate(0, 3 * scale);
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
    c.translate(0, -1.2);
    gait = gait?.translated(0, -1.2);
    if (swim || fall > 0) {
      grazing = 0;
      stride = 0;
    }
    final walkPhase = gaitPhase != null && grazing == 0 && !swim && fall <= 0
        ? gaitPhase
        : null;
    switch (species) {
      case Species.tolaiHare || Species.capeHare || Species.rabbit:
        _hare(
          c,
          species,
          coat,
          shade,
          pale,
          ink,
          tint(0xff6f8249),
          stride,
          grazing,
          hopPhase != null &&
                  HareMotion.supports(species) &&
                  !swim &&
                  fall <= 0 &&
                  grazing == 0
              ? HareMotion.at(hopPhase)
              : null,
          gait,
        );
      case Species.corsac || Species.fennec || Species.jackal || Species.hyena:
        _canid(
          c,
          species,
          coat,
          shade,
          pale,
          ink,
          stride,
          grazing,
          walkPhase,
          gait,
        );
      case Species.marmot:
        _marmot(
          c,
          coat,
          shade,
          pale,
          ink,
          tint(0xff6f8249),
          stride,
          grazing,
          walkPhase,
          gait,
        );
      case Species.monkey:
        _monkey(
          c,
          coat,
          shade,
          pale,
          ink,
          tint(0xffc48543),
          stride,
          grazing,
          walkPhase,
          gait,
        );
      case Species.sable:
        _sable(c, coat, shade, pale, ink, stride, grazing, walkPhase, gait);
      case Species.slothBear:
        _bear(c, coat, shade, pale, ink, stride, grazing, walkPhase, gait);
      default:
        break;
    }
    c.restore();
  }

  static Path _start(double x, double y) => _path
    ..reset()
    ..moveTo(x, y);

  static void _fill(Canvas c, Color color) {
    c.drawPath(
      _path,
      _paint
        ..style = PaintingStyle.fill
        ..color = color,
    );
  }

  static void _stroke(Canvas c, Color color, double width) {
    c.drawPath(
      _path,
      _paint
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = width
        ..color = color,
    );
  }

  static void _oval(
    Canvas c,
    double x,
    double y,
    double rx,
    double ry,
    Color color,
  ) {
    _path
      ..reset()
      ..addOval(Rect.fromLTRB(x - rx, y - ry, x + rx, y + ry));
    _fill(c, color);
  }

  // Each joint owns its transform; hopping species pair their limbs.
  static void _pivot(Canvas c, double x, double y, double angle) {
    c.save();
    c.translate(x, y);
    c.rotate(angle);
    c.translate(-x, -y);
  }

  static void _leg(
    Canvas c,
    double x,
    double top,
    double foot,
    double width,
    double bend,
    double phase,
    Color color, {
    double tuck = 0,
    double reach = 0,
    double grip = 0,
    GaitFoot? gait,
  }) {
    if (gait != null) {
      gait = gait.at(
        Offset(x + bend + reach, foot - tuck),
        reach: 1.1,
        clearance: .7,
      );
      // The hip stays attached; only the returning paw clears the ground.
      reach += gait.swing * 1.1;
      tuck += gait.lift * .7;
      phase = 0;
    }
    foot -= tuck;
    bend += reach;
    _pivot(c, x, top, phase * .22);
    final jointY = -1 - tuck * .65;
    void raised() {
      // A hand above its elbow needs a rounded returning forearm, without
      // a closed perimeter whose edges would cross at the wrist.
      _start(x, top)
        ..quadraticBezierTo(
          x - width * .6,
          top * .5 - tuck * .3,
          x + bend,
          jointY,
        )
        ..lineTo(x + bend + .15, foot + .25);
      _stroke(c, color, width * .8);
      _oval(c, x + bend + .15, foot + .25, width * .45, .3, color);
    }

    void lowered(Color ink) {
      // Walk the perimeter: outside edge, heel, toes, inside edge.
      _start(x - width * .5, top)
        ..quadraticBezierTo(
          x - width,
          top * .5 - tuck * .3,
          x + bend - width * .4,
          jointY,
        )
        ..lineTo(x + bend - width * .4, foot + .55)
        ..lineTo(x + bend + 1.25 - grip * .9, foot + .55)
        ..quadraticBezierTo(
          x + bend + 1.3 - grip * .9,
          foot + .1,
          x + bend + width * .35,
          foot,
        )
        ..lineTo(x + bend + width * .4, jointY)
        ..quadraticBezierTo(
          x - width * .2,
          top * .5 - tuck * .3,
          x + width * .5,
          top,
        )
        ..close();
      _fill(c, ink);
    }

    final gap = foot - jointY;
    final t = (1 - gap / .4).clamp(0.0, 1.0);
    final coverage = (t * t * (3 - 2 * t) * 255).round();
    if (coverage == 255) {
      raised();
    } else if (coverage == 0) {
      lowered(color);
    } else {
      final blend = coverage / 255;
      // Both silhouettes are valid below the elbow. Blend their coverage
      // before the threshold; above it only the non-crossing arm remains.
      // Add the weighted silhouettes in an isolated layer so overlapping
      // pixels stay opaque and the body underneath is not added twice.
      c.saveLayer(null, Paint());
      lowered(color.withValues(alpha: color.a * (1 - blend)));
      c.saveLayer(
        null,
        Paint()
          ..color = Color.fromARGB(coverage, 255, 255, 255)
          ..blendMode = BlendMode.plus,
      );
      raised();
      c.restore();
      c.restore();
    }
    c.restore();
  }

  static void _ear(
    Canvas c,
    double x,
    double y,
    double lean,
    double height,
    double width,
    Color color,
  ) {
    _start(x - width * .5, y)
      ..cubicTo(
        x - width,
        y - height * .4,
        x + lean - width * .5,
        y - height,
        x + lean,
        y - height,
      )
      ..cubicTo(
        x + lean + width * .6,
        y - height * .95,
        x + width,
        y - height * .3,
        x + width * .5,
        y,
      )
      ..close();
    _fill(c, color);
  }

  // The paired hind feet share a phase. Ground-space endpoints keep contact
  // while the hips follow the lifted, pitched and stretched torso.
  static void _hareLeg(
    Canvas c,
    HareMotion motion,
    double hipX,
    double ground,
    bool hind,
    Color color,
    GaitFrame? gait,
    bool far,
  ) {
    final hip = Offset(hipX, hind ? -3.4 : -3.6);
    // This model's hind hip sits farther back than the shared pose's hip.
    // Extend its sweep so recovery brings the hind feet past fore support.
    final reach = hind ? motion.hindReach * 1.7 : motion.foreReach;
    final lift = hind ? motion.hindLift : motion.foreLift;
    final planted = gait?.foot(
      fore: !hind,
      far: far,
      rest: Offset(hipX, ground),
      lift: hind ? 1.5 : 1,
    );
    final footX = planted?.dx ?? hipX + reach;
    final footY = planted?.dy ?? ground - lift;
    final heel = motion.toBody(footX, footY);
    final toe = motion.toBody(footX + (hind ? 2.1 : .7), footY);
    // A forward knee folds the hind leg under the belly on recovery;
    // the fore elbow folds back, giving the two limbs distinct silhouettes.
    final knee = Offset(
      hip.dx + (heel.dx - hip.dx) * .48 + (hind ? 1.1 : -.45),
      hip.dy + (heel.dy - hip.dy) * .48,
    );
    _start(hip.dx, hip.dy).lineTo(knee.dx, knee.dy);
    _stroke(c, color, hind ? 1.65 : .7);
    _start(knee.dx, knee.dy).lineTo(heel.dx, heel.dy);
    _stroke(c, color, hind ? .85 : .55);
    _start(heel.dx, heel.dy).lineTo(toe.dx, toe.dy);
    _stroke(c, color, hind ? .6 : .45);
  }

  static void _hare(
    Canvas c,
    Species s,
    Color coat,
    Color shade,
    Color pale,
    Color ink,
    Color food,
    double stride,
    double feed,
    HareMotion? motion,
    GaitFrame? gait,
  ) {
    final rabbit = s == Species.rabbit;
    final cape = s == Species.capeHare;
    final length = rabbit ? .78 : 1.0;
    // Compact rabbit versus a high-rumped, long-footed running hare.
    c.save();
    c.scale(length, (rabbit ? .82 : 1) * (1 - feed * .2));
    gait = gait?.scaled(length, (rabbit ? .82 : 1) * (1 - feed * .2));
    motion?.apply(c);
    final arch = motion?.arch ?? 0;
    final tuck = motion == null ? stride.clamp(0.0, 1.0) * .9 : 0.0;
    _oval(c, -4.4, -3.2, .9, .85, pale);
    if (motion == null) {
      _leg(c, -2.9, -3.6, -.1, 1.2, 1.1, stride, shade, tuck: tuck);
      _leg(c, 2, -3.6, -.1, .65, .5, -stride, shade, tuck: tuck);
    } else {
      _hareLeg(c, motion, -2.9, -.1, true, shade, gait, true);
      _hareLeg(c, motion, 2, -.1, false, shade, gait, true);
    }
    _start(-4.5, -2)
      ..cubicTo(-5.1, -4.4, -3.8, -6.8 - arch, -1.7, -6.5 - arch)
      ..cubicTo(.1, -6.4 - arch, .4, -4.5, 2.6, -4.6)
      ..quadraticBezierTo(4, -3.8, 3, -2.1)
      ..cubicTo(.6, -1.6, -2.3, -1.2, -4.5, -2)
      ..close();
    _fill(c, coat);
    _start(-2.7, -2.2)
      ..quadraticBezierTo(.5, -2.8, 2.8, -2.3)
      ..quadraticBezierTo(.3, -1.3, -2.7, -2.2)
      ..close();
    _fill(c, pale);
    if (motion == null) {
      _pivot(c, -2.7, -3.4, stride * .22);
      c.translate(0, -tuck);
      _start(-4, -3.9)
        ..cubicTo(-2.9, -5.5, -.7, -4.4, -1.4, -2.8)
        ..lineTo(-2.6, -.6)
        ..lineTo(-.5, -.1)
        ..quadraticBezierTo(.3, .5, -.7, .6)
        ..lineTo(-3.4, .4)
        ..quadraticBezierTo(-4.7, -1.7, -4, -3.9)
        ..close();
      _fill(c, coat);
      c.restore();
      _leg(c, 1.7, -3.6, .2, .8, .3, -stride, coat, tuck: tuck);
    } else {
      _hareLeg(c, motion, -2.7, .2, true, coat, gait, false);
      _hareLeg(c, motion, 1.7, .2, false, coat, gait, false);
    }
    if (feed > 0) _oval(c, 2, -3.6, .9 * feed, 1 * feed, coat);
    _pivot(c, 2, -3.6, feed * .85);
    final ears = rabbit
        ? 2.8
        : cape
        ? 4.8
        : 4.1;
    // Keep the ears raised around roots that move with the lowered head.
    _pivot(c, 2, -5.4, -feed * .85);
    _ear(c, 2, -5.4, -1.15, ears * .92, .9, shade);
    c.restore();
    _pivot(c, 3, -5.3, -feed * .85);
    _ear(c, 3, -5.3, -.15, ears, 1.05, coat);
    _ear(c, 3, -5.6, -.15, ears - .6, .42, cape ? ink : pale);
    c.restore();
    _start(1.2, -3.5)
      ..cubicTo(1, -5.4, 2.5, -6.2, 3.6, -5.4)
      ..quadraticBezierTo(4, -4.7, 5, -4.3)
      ..quadraticBezierTo(5.1, -3.4, 3.8, -3.1)
      ..quadraticBezierTo(2.2, -2.6, 1.2, -3.5)
      ..close();
    _fill(c, coat);
    _oval(c, 4, -3.65, .7, .38, pale);
    _oval(c, 3.55, -4.65, .24, .27, ink);
    _oval(c, 4.8, -4, .18, .18, ink);
    if (feed > 0) {
      _start(4.8, -3.85)
        ..lineTo(4.8 + feed * .9, -4.15)
        ..lineTo(4.8 + feed * .6, -3.55)
        ..close();
      _fill(c, food);
    }
    c.restore();
    c.restore();
  }

  static void _canid(
    Canvas c,
    Species s,
    Color coat,
    Color shade,
    Color pale,
    Color ink,
    double stride,
    double feed,
    double? gaitPhase,
    GaitFrame? gait,
  ) {
    GaitFoot? step(bool fore, bool far) => gaitPhase == null
        ? null
        : GaitMotion.foot(s, gaitPhase, fore: fore, far: far, frame: gait);

    final hyena = s == Species.hyena;
    final jackal = s == Species.jackal;
    final fennec = s == Species.fennec;
    final size = hyena
        ? 1.0
        : jackal
        ? .86
        : fennec
        ? .61
        : .69;
    c.save();
    c.scale(size);
    gait = gait?.scaled(size, size);
    // The fox brush is a closed taper, not a stroked rope.
    _start(-4.7, -4.4)
      ..cubicTo(-7.6, -4.6, -7.3, -1.9, -10, -1)
      ..cubicTo(-8.3, .5, -5.1, -1.2, -4.7, -3.1)
      ..close();
    if (hyena) {
      _start(-5.1, -4.5).quadraticBezierTo(-6.8, -3.8, -7, -1.5);
      _stroke(c, shade, 1.1);
      _oval(c, -7, -1.4, .65, .85, ink);
    } else {
      _fill(c, coat);
      _start(-8, -1.6)
        ..quadraticBezierTo(-9, -.5, -10, -1)
        ..quadraticBezierTo(-8.9, -1.8, -8.4, -2.7)
        ..close();
      _fill(c, jackal ? ink : pale);
    }
    _leg(c, -3.4, -4.6, -.2, 1.1, -.7, stride, shade, gait: step(false, true));
    _leg(c, 3.1, -5.4, -.2, 1.0, .3, -stride, shade, gait: step(true, true));
    _start(-5.4, -3.7)
      ..cubicTo(-6, -5.8, -4.5, -6.6, -2.6, -6.2)
      ..cubicTo(
        -.3,
        hyena ? -6.7 : -5.9,
        1.5,
        hyena ? -8.5 : -6.8,
        3.4,
        hyena ? -8 : -6.5,
      )
      ..cubicTo(5, -6.7, 4.8, -3.2, 2.7, -2.8)
      ..quadraticBezierTo(.3, -3.9, -2.3, -3)
      ..quadraticBezierTo(-4.6, -2.1, -5.4, -3.7)
      ..close();
    _fill(c, coat);
    if (jackal) {
      _start(-4.7, -5.8)
        ..cubicTo(-2, -6.1, .5, -6.5, 2.9, -6.2)
        ..lineTo(2, -4.8)
        ..lineTo(.8, -4.5)
        ..lineTo(-.2, -4.8)
        ..quadraticBezierTo(-3, -3.8, -4.7, -5.8)
        ..close();
      _fill(c, ink);
    } else if (hyena) {
      _start(-3.8, -6)
        ..lineTo(-2.6, -7)
        ..lineTo(-2.1, -6.7)
        ..lineTo(-.8, -8)
        ..lineTo(-.3, -7.5)
        ..lineTo(1.3, -9)
        ..lineTo(1.9, -8.5)
        ..lineTo(3.3, -8.8)
        ..lineTo(3.7, -7.4)
        ..quadraticBezierTo(0, -6.9, -3.8, -6)
        ..close();
      _fill(c, shade);
      for (final (x, y) in const [
        (-3.7, -4.8),
        (-2.2, -4.0),
        (-.9, -5.4),
        (.5, -4.3),
        (1.8, -6.2),
        (2.6, -4.5),
      ]) {
        _oval(c, x, y, .35, .43, shade);
      }
    } else {
      _start(-2, -3.4)
        ..quadraticBezierTo(1, -4, 3.4, -4.5)
        ..lineTo(3, -2.8)
        ..quadraticBezierTo(.5, -3.7, -2, -3.4)
        ..close();
      _fill(c, pale);
    }
    _leg(
      c,
      -3.8,
      -4.4,
      .4,
      hyena ? 1.6 : 1.25,
      -.7,
      -stride,
      coat,
      gait: step(false, false),
    );
    _leg(
      c,
      2.8,
      -5.3,
      .4,
      hyena ? 1.5 : 1,
      .1,
      stride,
      coat,
      gait: step(true, false),
    );
    if (feed > 0) _oval(c, 3.5, -5.3, 1.1 * feed, 1.2 * feed, coat);
    _pivot(c, 3.5, -5.3, feed * .85);
    if (hyena) {
      _ear(c, 4, -7.3, -.3, 1.6, 1.2, shade);
      _ear(c, 5.5, -7.1, .3, 1.8, 1.25, coat);
    } else {
      final ear = fennec
          ? 4.5
          : jackal
          ? 2.6
          : 3.0;
      _ear(c, 3.8, -6.7, -.8, ear * .88, 1.45, shade);
      _ear(c, 5.2, -6.6, .4, ear, fennec ? 2.05 : 1.45, coat);
      _ear(c, 5.2, -6.9, .4, ear - .6, fennec ? 1.1 : .65, pale);
    }
    _start(3.1, -4.6)
      ..cubicTo(2.9, -7.1, 5.6, -8, 6.5, -6.2)
      ..lineTo(hyena ? 8.5 : 8.8, -5)
      ..quadraticBezierTo(8.7, -4.2, 7.2, -4.1)
      ..quadraticBezierTo(4.5, -2.9, 3.1, -4.6)
      ..close();
    _fill(c, coat);
    _start(3.5, -4.7)
      ..quadraticBezierTo(5.2, -5.1, 6.1, -4.4)
      ..lineTo(8.4, -4.8)
      ..quadraticBezierTo(6, -3.4, 4.2, -3.7)
      ..close();
    _fill(c, pale);
    _oval(c, 6, -5.7, .23, .24, ink);
    _oval(c, 8.45, -4.9, .32, .25, ink);
    c.restore();
    c.restore();
  }

  static void _marmot(
    Canvas c,
    Color coat,
    Color shade,
    Color pale,
    Color ink,
    Color food,
    double stride,
    double feed,
    double? gaitPhase,
    GaitFrame? gait,
  ) {
    GaitFoot? step(bool fore, bool far) => gaitPhase == null
        ? null
        : GaitMotion.foot(
            Species.marmot,
            gaitPhase,
            fore: fore,
            far: far,
            frame: gait,
          );

    _pivot(c, -2.7, 0, -feed * .65);
    _start(-3.1, -2).quadraticBezierTo(-5.6, -.7, -5.7, -1.7);
    _stroke(c, shade, 1.1);
    _leg(c, -2.7, -2.3, -.1, 1, .5, stride, shade, gait: step(false, true));
    _leg(
      c,
      1.7,
      -2.6,
      -.1,
      .9,
      .5,
      -stride * (1 - feed),
      shade,
      tuck: feed * 2.7,
      grip: feed,
      reach: feed * 1.8,
      gait: step(true, true),
    );
    _start(-3.9, -1.5)
      ..cubicTo(-5.3, -4.3, -2.8, -6.3, -.7, -5.7)
      ..cubicTo(1.7, -5.6, 3.5, -3.8, 2.7, -1.8)
      ..quadraticBezierTo(.3, -.3, -3.9, -1.5)
      ..close();
    _fill(c, coat);
    _start(-2.4, -4.7).quadraticBezierTo(-.5, -5.6, 1, -3.9);
    _stroke(c, pale, .45);
    _leg(c, -2.9, -2.5, .3, 1.5, .5, -stride, coat, gait: step(false, false));
    _leg(
      c,
      1.8,
      -2.7,
      .3,
      1,
      .4,
      stride * (1 - feed),
      coat,
      tuck: feed * 3.1,
      grip: feed,
      reach: feed * 1.6,
      gait: step(true, false),
    );
    if (feed > 0) _oval(c, 1.6, -3.2, .9 * feed, 1 * feed, coat);
    _pivot(c, 1.6, -3.2, feed * .35);
    _oval(c, 1.9, -4.5, .55, .6, shade);
    _start(1.1, -2.4)
      ..cubicTo(.6, -4.1, 2.6, -5.4, 3.4, -4)
      ..quadraticBezierTo(4.8, -3.8, 4.6, -2.9)
      ..quadraticBezierTo(3, -1.7, 1.1, -2.4)
      ..close();
    _fill(c, coat);
    _oval(c, 3.8, -2.95, .75, .5, pale);
    _oval(c, 3.05, -3.75, .23, .23, ink);
    _oval(c, 4.4, -3.2, .24, .2, ink);
    if (feed > 0) {
      _start(4, -2.7)
        ..lineTo(4 + feed * .5, -3.5)
        ..lineTo(4 + feed * .2, -2.5)
        ..lineTo(4 - feed * .55, -3.3)
        ..close();
      _fill(c, food);
      _oval(c, 3.8, -2.6, .35 * feed, .27 * feed, coat);
    }
    c.restore();
    c.restore();
  }

  static void _sable(
    Canvas c,
    Color coat,
    Color shade,
    Color pale,
    Color ink,
    double stride,
    double feed,
    double? gaitPhase,
    GaitFrame? gait,
  ) {
    GaitFoot? step(bool fore, bool far) => gaitPhase == null
        ? null
        : GaitMotion.foot(
            Species.sable,
            gaitPhase,
            fore: fore,
            far: far,
            frame: gait,
          );

    _start(-3.8, -3)
      ..cubicTo(-6, -4.7, -7.7, -2.8, -8, -1.2)
      ..cubicTo(-5.4, -.9, -4.6, -1.5, -3.8, -3)
      ..close();
    _fill(c, shade);
    _leg(c, -2.7, -2.4, -.1, .8, -.5, stride, shade, gait: step(false, true));
    _leg(c, 2.3, -2.7, -.1, .65, .4, -stride, shade, gait: step(true, true));
    final arch = gait?.spineArch ?? 0;
    _start(-4.1, -2.5)
      ..cubicTo(-4.7, -4.9, -1.5, -4.6 - arch, .3, -4.2 - arch)
      ..cubicTo(2.3, -4.2, 3.1, -5.6, 4, -4.4)
      ..cubicTo(4.2, -2.4, 2.1, -1.8, .4, -2.4)
      ..quadraticBezierTo(-2.2, -1.6 - arch, -4.1, -2.5)
      ..close();
    _fill(c, coat);
    _leg(c, -2.9, -2.6, .3, .95, -.4, -stride, coat, gait: step(false, false));
    _leg(c, 2, -2.8, .3, .8, .4, stride, coat, gait: step(true, false));
    if (feed > 0) _oval(c, 2.9, -3.6, 1.1 * feed, 1.2 * feed, coat);
    _pivot(c, 2.9, -3.6, feed * .9);
    _ear(c, 3, -4.7, -.1, 1.1, .85, pale);
    _ear(c, 4.3, -4.7, .1, 1.15, .8, coat);
    _start(2.5, -3.7)
      ..cubicTo(2.8, -5.4, 4.7, -5.5, 5.2, -4.4)
      ..lineTo(6, -3.8)
      ..quadraticBezierTo(5.8, -2.9, 4.4, -3)
      ..lineTo(3.2, -2.1)
      ..lineTo(2.5, -3.7)
      ..close();
    _fill(c, coat);
    _start(2.9, -3.5)
      ..quadraticBezierTo(4, -3.1, 4.8, -3.3)
      ..lineTo(3.6, -1.7)
      ..lineTo(2.6, -2.6)
      ..close();
    _fill(c, pale);
    _oval(c, 4.7, -4.3, .2, .21, ink);
    _oval(c, 5.8, -3.8, .22, .18, ink);
    c.restore();
  }

  static void _monkey(
    Canvas c,
    Color coat,
    Color shade,
    Color pale,
    Color ink,
    Color food,
    double stride,
    double feed,
    double? gaitPhase,
    GaitFrame? gait,
  ) {
    GaitFoot? step(bool fore, bool far) => gaitPhase == null
        ? null
        : GaitMotion.foot(
            Species.monkey,
            gaitPhase,
            fore: fore,
            far: far,
            frame: gait,
          );

    c.save();
    c.scale(1, 1 - feed * .12);
    gait = gait?.scaled(1, 1 - feed * .12);
    // An arched back, long hanging forearms and a thin upswept tail.
    _start(-3, -4.7)
      ..cubicTo(-6.1, -4.4, -5.7, -.2, -8, -.8)
      ..cubicTo(-9.8, -1.3, -9.1, -4, -8.2, -4.4);
    _stroke(c, coat, .75);
    _leg(c, -2.4, -4.1, -.2, 1.1, -.6, stride, shade, gait: step(false, true));
    _leg(
      c,
      2,
      -5.6,
      -.2,
      .85,
      1,
      -stride * (1 - feed),
      shade,
      tuck: feed * 5.5,
      grip: feed,
      reach: feed * 1.4,
      gait: step(true, true),
    );
    _start(-3.5, -3.8)
      ..cubicTo(-4.1, -6.1, -.8, -7.8, 1.4, -7.1)
      ..cubicTo(3.4, -6.7, 3.6, -4.6, 1.7, -3.6)
      ..quadraticBezierTo(-.3, -2.7, -3.5, -3.8)
      ..close();
    _fill(c, coat);
    _start(-.6, -3.6)
      ..quadraticBezierTo(1.6, -5.2, 2.7, -5.9)
      ..quadraticBezierTo(2.8, -3.3, -.6, -3.6)
      ..close();
    _fill(c, pale);
    _leg(c, -2.5, -4.3, .4, 1.4, -.7, -stride, coat, gait: step(false, false));
    _leg(
      c,
      1.9,
      -5.9,
      .4,
      1.0,
      1.15,
      stride * (1 - feed),
      coat,
      tuck: feed * 5.9,
      grip: feed,
      reach: feed * 1.25,
      gait: step(true, false),
    );
    if (feed > 0) _oval(c, 2, -5.8, 1.1 * feed, 1.2 * feed, coat);
    _pivot(c, 2, -5.8, feed * .18);
    _oval(c, 2.4, -7.7, 1.8, 1.9, coat);
    _oval(c, 1.4, -7.4, .65, .75, shade);
    _start(2.6, -8.7)
      ..quadraticBezierTo(4.3, -8.5, 4.1, -7.1)
      ..lineTo(5, -6.6)
      ..quadraticBezierTo(4.9, -5.5, 3.4, -5.8)
      ..quadraticBezierTo(2.3, -6.5, 2.6, -8.7)
      ..close();
    _fill(c, pale);
    _oval(c, 3.7, -7.5, .23, .24, ink);
    _start(4.3, -6.5).lineTo(4.7, -6.5);
    _stroke(c, ink, .2);
    if (feed > 0) {
      _oval(c, 4.5, -6.1, .43 * feed, .45 * feed, food);
      _oval(c, 4.25, -5.8, .34 * feed, .28 * feed, coat);
      _oval(c, 4.8, -5.85, .27 * feed, .25 * feed, shade);
    }
    c.restore();
    c.restore();
  }

  static void _bear(
    Canvas c,
    Color coat,
    Color shade,
    Color pale,
    Color ink,
    double stride,
    double feed,
    double? gaitPhase,
    GaitFrame? gait,
  ) {
    GaitFoot? step(bool fore, bool far) => gaitPhase == null
        ? null
        : GaitMotion.foot(
            Species.slothBear,
            gaitPhase,
            fore: fore,
            far: far,
            frame: gait,
          );

    _oval(c, -6.6, -4.4, .65, .6, coat);
    _leg(c, -4.9, -4.6, -.2, 2.1, -.2, stride, shade, gait: step(false, true));
    _leg(c, 3.8, -5.6, -.2, 2.1, .4, -stride, shade, gait: step(true, true));
    _start(-6.9, -3.9)
      ..cubicTo(-7.9, -7.7, -4.3, -9, -1.8, -8)
      ..cubicTo(.5, -8.5, 3, -9.4, 5, -7.3)
      ..lineTo(5.5, -5.5)
      ..lineTo(5.1, -3.6)
      ..lineTo(4.4, -4)
      ..lineTo(4.1, -2.6)
      ..lineTo(3.4, -3.1)
      ..lineTo(2.8, -2.4)
      ..quadraticBezierTo(.1, -3.2, -2.7, -2.7)
      ..lineTo(-3.5, -2.1)
      ..lineTo(-4.2, -2.7)
      ..lineTo(-5.1, -2.2)
      ..lineTo(-5.6, -3)
      ..lineTo(-6.5, -2.7)
      ..close();
    _fill(c, coat);
    _leg(c, -4.9, -4.8, .5, 2.6, -.4, -stride, coat, gait: step(false, false));
    _leg(c, 3.3, -5.6, .5, 2.5, .5, stride, coat, gait: step(true, false));
    // Short, pale claws are visible even against the dark shaggy feet.
    for (final (joint, top, phase, toe) in [
      (-4.9, -4.8, -stride, -5.1),
      (3.3, -5.6, stride, 3.8),
    ]) {
      final gait = step(joint > 0, false)?.at(
        Offset(joint + (joint > 0 ? .5 : -.4), .5),
        reach: 1.1,
        clearance: .7,
      );
      _pivot(c, joint, top, gait == null ? phase * .22 : 0);
      if (gait != null) c.translate(gait.swing * 1.1, -gait.lift * .7);
      for (var i = 0; i < 2; i++) {
        final x = toe + i * .45;
        _start(x, .75).lineTo(x + .65, 1.1);
        _stroke(c, pale, .2);
      }
      c.restore();
    }
    if (feed > 0) _oval(c, 4, -5.4, 1.1 * feed, 1.2 * feed, coat);
    _pivot(c, 4, -5.4, feed * .75);
    _ear(c, 4.5, -7.5, -.3, 1.2, 1.25, shade);
    _ear(c, 6.1, -7.4, .1, 1.3, 1.2, coat);
    _start(3, -5.6)
      ..cubicTo(3, -8.9, 6.9, -8.9, 7.4, -6.7)
      ..quadraticBezierTo(8, -6.1, 9.6, -5.8)
      ..lineTo(9.5, -4.6)
      ..lineTo(7.4, -4.1)
      ..lineTo(6.7, -3)
      ..lineTo(6.2, -3.6)
      ..lineTo(5.3, -2.5)
      ..lineTo(4.8, -3.3)
      ..lineTo(3.8, -3)
      ..close();
    _fill(c, coat);
    _start(3.9, -4.8)
      ..lineTo(5.1, -4)
      ..lineTo(6.7, -4.6)
      ..lineTo(5.3, -2.7)
      ..close();
    _fill(c, pale);
    _start(7.1, -6.2)
      ..quadraticBezierTo(8.4, -6.1, 9.6, -5.8)
      ..lineTo(9.5, -4.7)
      ..quadraticBezierTo(7.2, -4.3, 7.1, -6.2)
      ..close();
    _fill(c, pale);
    _oval(c, 9.4, -5.6, .45, .32, ink);
    _oval(c, 6.65, -6.55, .22, .23, pale);
    c.restore();
  }
}
