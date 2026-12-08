import 'dart:math' as math;

import 'person_gait.dart';
import 'person_rig.dart';

export 'person_rig.dart';

/// A single articulated pose shared by clothing and the inspection skeleton.
/// Phase landmarks follow Perry's walking cycle and Fukuchi's running curves;
/// this is an artistic approximation, not a motion-capture reconstruction.
final class PersonPose {
  const PersonPose(this.hips, this.chest, this.head, this.legs, this.arms);
  static const thigh = 3.1, shin = 3.1, upperArm = 1.8, forearm = 1.65;
  final PersonJoint hips, chest, head;
  final List<PersonLeg> legs;
  final List<PersonArm> arms;

  factory PersonPose.fromFrame(
    PersonFrame frame, {
    int dir = 0,
    bool child = false,
  }) {
    final motion = frame.motion;
    if (motion != null) {
      final joints = [
        for (final joint in motion.joints) joint.yaw(-dir * math.pi / 2),
      ];
      return PersonPose(
        joints[0],
        joints[1],
        joints[2],
        [
          for (final i in [3, 8])
            PersonLeg(
              joints[i],
              joints[i + 1],
              joints[i + 2],
              joints[i + 3],
              joints[i + 4],
            ),
        ],
        [
          for (final i in [13, 16])
            PersonArm(joints[i], joints[i + 1], joints[i + 2]),
        ],
      );
    }
    final size = child ? .65 : 1.0;
    final run = frame.runAmount;
    final active = frame.activity;
    final cycle = frame.phase * 2 * math.pi;
    final pelvisYaw = -.07 * math.cos(cycle) * active;
    final shoulderYaw = .10 * math.cos(cycle) * active;
    final lean = .02 + .12 * run * active;
    final feet = <(PersonJoint, PersonJoint, PersonJoint)>[];
    for (final foot in frame.feet) {
      final base = PersonJoint.ground((foot.point - frame.ground) / size, dir);
      final angle = foot.pitch;
      final heading = (foot.dir - dir) * math.pi / 2;
      final vector = PersonJoint(
        math.cos(angle),
        0,
        math.sin(angle),
      ).yaw(heading);
      // The heel remains fixed while the toes come down; the toe remains
      // fixed during heel rise. Neither end skates during its own support.
      final heel = angle >= 0
          ? base + PersonJoint(-.35, 0, foot.lift / size).yaw(heading)
          : base + PersonJoint(.65, 0, foot.lift / size).yaw(heading) - vector;
      final toe = heel + vector;
      final ankle = heel + vector * .35 + const PersonJoint(0, 0, .35);
      feet.add((heel, toe, ankle));
    }
    final offsets = [
      for (var i = 0; i < 2; i++)
        PersonJoint(0, (i == 0 ? -1 : 1) * .872, 0).yaw(pelvisYaw),
    ];
    var center = PersonJoint(
      .18 * run * active,
      -.10 * math.sin(cycle) * active,
      6.5 - .18 * active + frame.bodyLift / size,
    );
    // Contact constraints outrank a decorative bob. Keep both ankles reachable
    // during a turn without stretching either segment or moving a planted foot.
    for (var pass = 0; pass < 4; pass++) {
      for (var i = 0; i < 2; i++) {
        final delta = feet[i].$3 - (center + offsets[i]);
        final horizontal = math.sqrt(delta.x * delta.x + delta.y * delta.y);
        if (horizontal > 5.8) {
          final k = (horizontal - 5.8) / horizontal;
          center += PersonJoint(delta.x * k, delta.y * k, 0);
        }
      }
    }
    var height = center.z;
    for (var i = 0; i < 2; i++) {
      final delta = feet[i].$3 - (center + offsets[i]);
      final reach = math.sqrt(
        math.max(0, 6.19 * 6.19 - delta.x * delta.x - delta.y * delta.y),
      );
      height = math.min(height, feet[i].$3.z + reach);
    }
    center = PersonJoint(center.x, center.y, height);
    final chest =
        center + PersonJoint(2.8 * math.sin(lean), 0, 2.8 * math.cos(lean));
    final head = chest + const PersonJoint(.12, 0, 2.3);
    final legs = <PersonLeg>[];
    for (var i = 0; i < 2; i++) {
      final hip = center + offsets[i];
      final (heel, toe, ankle) = feet[i];
      final delta = ankle - hip;
      final axis = delta.unit;
      final forward = const PersonJoint(1, 0, 0).yaw(pelvisYaw);
      final bend = (forward - axis * forward.dot(axis)).unit;
      final knee =
          (hip + ankle) * .5 +
          bend * math.sqrt(math.max(0, thigh * thigh - delta.dot(delta) / 4));
      legs.add(PersonLeg(hip, knee, ankle, heel, toe));
    }
    final arms = <PersonArm>[];
    for (var i = 0; i < 2; i++) {
      final sign = i == 0 ? -1.0 : 1.0;
      final shoulder = chest + PersonJoint(0, sign * 1.4, 0).yaw(shoulderYaw);
      // The arm on the side of a leading foot swings back. The opposite hand
      // advances with that foot; running bends the elbow, not the arm length.
      final angle = sign * frame.armSwing * (.32 + .32 * run);
      final elbowFlexion = (.15 + run * 1.35) * active + .08;
      PersonJoint segment(double a, double length) => PersonJoint(
        math.sin(a) * length,
        0,
        -math.cos(a) * length,
      ).yaw(shoulderYaw);
      final elbow = shoulder + segment(angle, upperArm);
      final hand = elbow + segment(angle + elbowFlexion, forearm);
      arms.add(PersonArm(shoulder, elbow, hand));
    }
    return PersonPose(
      center,
      chest,
      head,
      List.unmodifiable(legs),
      List.unmodifiable(arms),
    );
  }
}
