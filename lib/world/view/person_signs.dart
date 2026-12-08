import 'dart:math' as math;
import 'dart:ui' show Brightness;

import 'package:flutter/rendering.dart';

import 'animal_signs.dart';
import 'person_gait.dart';
import 'person_look.dart';
import 'person_pose.dart';

/// Articulated Stone Age figures, in the same map units as the animals.
/// The picture supplies grounded feet; the static fallback measures the
/// silhouette without owning an animation clock.
abstract final class PersonSigns {
  static const childScale = .65;
  static const rippleWidth = 7.0;
  static const rippleHeight = 2.0;
  static const wadingDepth = 5.8;

  static void paint(
    Canvas canvas,
    double cx,
    double cy,
    int dir, {
    required bool child,
    required bool female,
    required double stride,
    required Brightness brightness,
    bool fleeing = false,
    bool wading = false,
    bool carrying = false,
    PersonLook look = const PersonLook(),
    PersonFrame? gait,
    bool skeleton = false,
    int viewQuarterTurns = 0,
  }) {
    final k = child ? childScale : 1.0;
    final ring = Rect.fromCenter(
      center: Offset(cx, cy),
      width: rippleWidth * k,
      height: rippleHeight * k,
    );
    if (wading) AnimalSigns.rippleHalf(canvas, ring, _ripple, far: true);
    canvas.save();
    canvas.translate(cx, cy);
    if (wading) canvas.clipRect(Rect.fromLTRB(-16 * k, -20 * k, 16 * k, 0));
    canvas.scale(k);
    if (wading) canvas.translate(0, wadingDepth);
    _Figure(
      canvas,
      dir & 3,
      child,
      female,
      look,
      gait,
      stride,
      fleeing || (gait?.running ?? false),
      viewQuarterTurns,
    ).paint(skeleton: skeleton);
    if (carrying) _bundle(canvas, brightness);
    canvas.restore();
    if (wading) AnimalSigns.rippleHalf(canvas, ring, _ripple, far: false);
  }

  /// A bundle of poles carried on the shoulder, slanting across the
  /// back, in the figure's own units, the feet at 0.
  static void _bundle(Canvas canvas, Brightness brightness) {
    _poles.color = Color(
      brightness == Brightness.dark ? 0xFF5E4630 : 0xFF7A5A38,
    );
    for (var k = 0; k < 3; k++) {
      final o = k * .7;
      canvas.drawLine(Offset(-5, -13.5 + o), Offset(4.5, -4 + o), _poles);
    }
  }

  static final _poles = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = .7;

  static final _ripple = Paint()
    ..color = AnimalSigns.ripple
    ..style = PaintingStyle.stroke
    ..strokeWidth = .8;
}

final class _Figure {
  _Figure(
    this.c,
    this.dir,
    this.child,
    this.female,
    this.look,
    this.gait,
    this.stride,
    this.running,
    this.viewQuarterTurns,
  );
  final Canvas c;
  final int dir;
  final int viewQuarterTurns;
  final bool child, female, running;
  final PersonLook look;
  final PersonFrame? gait;
  final double stride;
  final fill = Paint();
  final line = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;
  double get size => child ? PersonSigns.childScale : 1;
  Offset get forward {
    final heading = gait?.motion?.heading;
    final vector = heading == null
        ? PersonGait.forward(dir + viewQuarterTurns)
        : const PersonJoint(
            1,
            0,
            0,
          ).yaw(heading + viewQuarterTurns * math.pi / 2).project(0);
    return vector / vector.distance;
  }

  Offset get side => gait?.motion == null
      ? PersonGait.across(dir + viewQuarterTurns)
      : const PersonJoint(0, 1, 0)
            .yaw(gait!.motion!.heading + viewQuarterTurns * math.pi / 2)
            .project(0);
  bool get cold => look.climate == PersonClimate.cold;
  bool get hot => look.climate == PersonClimate.hot;
  bool get dry => look.climate == PersonClimate.dry;
  late final PersonPose pose = PersonPose.fromFrame(
    gait ??
        PersonGait(.25 + math.asin(stride.clamp(-1.0, 1.0)) / (2 * math.pi)).at(
          map: Offset.zero,
          ground: Offset.zero,
          seconds: 0,
          dir: dir,
          child: child,
          moving: stride != 0,
          running: running,
        ),
    dir: dir,
    child: child,
  );
  Offset project(PersonJoint joint) => joint.project(dir + viewQuarterTurns);
  Offset get hips => project(pose.hips);
  Offset get chest => project(pose.chest);

  Color shade(Color color, double amount) => Color.lerp(
    color,
    amount < 0 ? const Color(0xff241d19) : const Color(0xfff1e1bd),
    amount.abs(),
  )!;
  void ellipse(Offset at, double width, double height, Color color) {
    fill.color = color;
    c.drawOval(Rect.fromCenter(center: at, width: width, height: height), fill);
  }

  void stroke(Offset a, Offset b, double width, Color color) {
    line
      ..color = color
      ..strokeWidth = width;
    c.drawLine(a, b, line);
  }

  void shape(List<Offset> points, Color color) {
    final p = Path()..moveTo(points.first.dx, points.first.dy);
    for (final v in points.skip(1)) {
      p.lineTo(v.dx, v.dy);
    }
    p.close();
    fill.color = color;
    c.drawPath(p, fill);
  }

  void paint({bool skeleton = false}) {
    if (skeleton) {
      paintSkeleton();
      return;
    }
    final near = side.dy > 0 ? 1 : 0;
    final far = 1 - near;
    ellipse(const Offset(0, .3), 4.6, 1.2, const Color(0x220f1b10));
    if (cold) {
      shape([
        chest + const Offset(-2, -.8),
        chest + const Offset(1.9, -.8),
        hips + const Offset(2.1, 1.4),
        hips + const Offset(-2.0, 1.3),
      ], shade(look.hide, -.25));
    }
    if (female && look.hairStyle != 1 && !cold && !dry) {
      ellipse(chest + const Offset(0, -.8), 2.4, 3.2, look.hair);
    }
    arm(far, true);
    leg(far, true);
    leg(near, false);
    body();
    arm(near, false);
    head();
  }

  void leg(int i, bool far) {
    final leg = pose.legs[i];
    final hip = project(leg.hip);
    final knee = project(leg.knee);
    final foot = project(leg.ankle);
    final covered = cold || dry;
    final color = covered ? shade(look.hide, -.2) : look.skin;
    final base = far ? shade(color, -.25) : color;
    stroke(hip, knee, covered ? 1.45 : 1.12, shade(base, -.2));
    stroke(knee, foot, covered ? 1.2 : .88, shade(base, -.2));
    stroke(hip + const Offset(-.12, 0), knee, covered ? 1.05 : .8, base);
    stroke(knee, foot, covered ? .9 : .62, base);
    final shoe = cold || dry ? shade(look.hide, -.45) : shade(look.skin, -.1);
    stroke(
      project(leg.heel),
      project(leg.toe),
      cold ? .82 : .6,
      far ? shade(shoe, -.15) : shoe,
    );
    if (cold) stroke(foot + const Offset(0, -1.25), foot, 1.1, shoe);
  }

  void body() {
    final shoulders = pose.arms.map((arm) => project(arm.shoulder)).toList()
      ..sort((a, b) => a.dx.compareTo(b.dx));
    final left = shoulders.first + const Offset(-.25, -.35);
    final right = shoulders.last + const Offset(.25, -.35);
    final waist = hips + const Offset(0, -.6);
    final bottom = hips + Offset(0, female ? 1.55 : .9);
    shape([
      left,
      right,
      waist + const Offset(1.1, 0),
      hips + const Offset(1.25, .4),
      hips + const Offset(-1.25, .4),
      waist + const Offset(-1.05, 0),
    ], look.skin);
    if (hot) {
      shape([
        hips + const Offset(-1.4, -.5),
        hips + const Offset(1.35, -.5),
        bottom + const Offset(1.55, 0),
        bottom + const Offset(.35, .45),
        bottom + const Offset(-1.5, .05),
      ], look.hide);
      if (female || child) {
        shape([
          left,
          chest + const Offset(.5, -.55),
          hips + const Offset(1.2, -.4),
          hips + const Offset(-1.15, -.4),
        ], look.hide);
      } else {
        stroke(
          left + const Offset(.35, .1),
          hips + const Offset(.9, -.4),
          .55,
          look.hide,
        );
      }
    } else {
      final width = cold ? 2.0 : (female ? 1.65 : 1.55);
      shape([
        left + const Offset(-.1, -.1),
        right + const Offset(.1, -.1),
        bottom + Offset(width, 0),
        bottom + const Offset(.3, .3),
        bottom + Offset(-width, 0),
      ], look.hide);
      shape([
        left,
        chest + const Offset(-.2, -.7),
        bottom + const Offset(.2, .15),
        bottom + Offset(-width, 0),
      ], shade(look.hide, -.12));
      stroke(
        right + const Offset(-.3, .5),
        bottom + Offset(width - .3, -.2),
        .22,
        shade(look.hide, .2),
      );
      if (cold) {
        stroke(left, right, .85, shade(look.hide, .35));
        stroke(
          bottom + Offset(-width, -.15),
          bottom + Offset(width, -.15),
          .65,
          shade(look.hide, .3),
        );
      }
    }
    stroke(
      hips + const Offset(-1.35, -.55),
      hips + const Offset(1.35, -.55),
      cold ? .48 : .32,
      shade(look.hide, -.5),
    );
    stroke(
      hips + const Offset(.55, -.5),
      hips + const Offset(.7, .6),
      .22,
      shade(look.hide, -.5),
    );
    if (!child) {
      ellipse(hips + const Offset(1.3, .1), .85, 1.1, shade(look.hide, -.3));
    }
  }

  void arm(int i, bool far) {
    final arm = pose.arms[i];
    final shoulder = project(arm.shoulder);
    final elbow = project(arm.elbow);
    final hand = project(arm.hand);
    final sleeve = cold || dry;
    final color = far ? shade(look.skin, -.25) : look.skin;
    final cloth = far ? shade(look.hide, -.3) : look.hide;
    stroke(shoulder, elbow, sleeve ? 1.45 : .96, sleeve ? cloth : color);
    stroke(elbow, hand, sleeve ? 1.12 : .74, sleeve ? cloth : color);
    if (!hot && !sleeve) {
      stroke(shoulder, Offset.lerp(shoulder, elbow, .55)!, 1.3, cloth);
    }
    ellipse(hand, .65, .85, color);
    if (cold) {
      stroke(Offset.lerp(elbow, hand, .8)!, hand, 1.05, shade(cloth, .3));
    }
  }

  void paintSkeleton() {
    const trunk = Color(0xff534a40);
    stroke(hips, chest, .32, trunk);
    stroke(chest, project(pose.head), .25, trunk);
    line.color = trunk;
    c.drawCircle(project(pose.head), 1.15, line);
    for (var i = 0; i < 2; i++) {
      final color = i == 0 ? const Color(0xffc36528) : const Color(0xff286c91);
      final leg = pose.legs[i];
      final arm = pose.arms[i];
      final joints = [
        leg.hip,
        leg.knee,
        leg.ankle,
        arm.shoulder,
        arm.elbow,
        arm.hand,
      ];
      for (final (a, b) in [
        (pose.hips, leg.hip),
        (leg.hip, leg.knee),
        (leg.knee, leg.ankle),
        (leg.heel, leg.toe),
        (leg.ankle, leg.heel),
        (pose.chest, arm.shoulder),
        (arm.shoulder, arm.elbow),
        (arm.elbow, arm.hand),
      ]) {
        stroke(project(a), project(b), .28, color);
      }
      for (final joint in joints) {
        ellipse(project(joint), .55, .55, color);
      }
    }
  }

  void head() {
    final at = project(pose.head);
    final face = at + forward * .25;
    final towards = gait?.motion == null
        ? ((dir + viewQuarterTurns) & 3) < 2
        : forward.dy > 0;
    stroke(
      chest + const Offset(0, -.6),
      at + const Offset(0, .8),
      .85,
      look.skin,
    );
    if (cold) {
      ellipse(at + const Offset(0, .05), 3.7, 3.65, shade(look.hide, -.2));
    }
    if (dry) {
      shape([
        at + const Offset(-1.55, -.9),
        at + const Offset(1.55, -.9),
        chest + const Offset(1.55, 1.3),
        chest + const Offset(-1.55, .8),
      ], shade(look.hide, .2));
    }
    ellipse(at, child ? 2.55 : 2.35, child ? 2.85 : 2.7, look.hair);
    if (towards) {
      ellipse(face + const Offset(0, .3), child ? 2.05 : 1.9, 2.15, look.skin);
      ellipse(
        face + forward * .9 + const Offset(0, .25),
        .5,
        .45,
        shade(look.skin, .12),
      );
      ellipse(
        face + forward * .55 + const Offset(0, -.15),
        .18,
        .16,
        shade(look.hair, -.3),
      );
      if (!female && !child && look.hairStyle == 2) {
        ellipse(face + const Offset(0, 1.0), 1.3, .65, look.hair);
      }
    }
    if (cold) {
      if (towards) {
        stroke(
          at + const Offset(-1.35, -.65),
          at + const Offset(-1.25, 1.2),
          .55,
          shade(look.hide, .4),
        );
        stroke(
          at + const Offset(1.35, -.65),
          at + const Offset(1.25, 1.2),
          .55,
          shade(look.hide, .4),
        );
        stroke(
          at + const Offset(-1.2, -.85),
          at + const Offset(1.2, -.85),
          .65,
          shade(look.hide, .4),
        );
      } else {
        ellipse(at, 3.2, 3.05, look.hide);
      }
    } else if (dry) {
      stroke(
        at + const Offset(-1.4, -.65),
        at + const Offset(1.4, -.65),
        .85,
        look.hide,
      );
      stroke(
        at + const Offset(-1.35, -.5),
        at + const Offset(-1.4, 2),
        .65,
        look.hide,
      );
    } else {
      ellipse(at + const Offset(0, -.8), 2.35, 1.0, look.hair);
      if (look.hairStyle == 1 || female) {
        ellipse(at - forward * 1.2 + const Offset(0, -.3), .9, 1.1, look.hair);
        if (female && look.hairStyle == 0) {
          stroke(at - forward * 1.2, chest - forward * .8, .75, look.hair);
        }
      }
    }
  }
}
