import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/view/person_gait.dart';
import 'package:saqlume/world/view/person_pose.dart';

void main() {
  PersonPose pose(double phase, {bool run = false, int dir = 0}) =>
      PersonPose.fromFrame(
        PersonGait(phase).at(
          map: Offset.zero,
          ground: Offset.zero,
          seconds: 0,
          running: run,
          dir: dir,
        ),
        dir: dir,
      );

  test('limbs keep their spatial lengths throughout both cycles', () {
    for (final run in [false, true]) {
      for (var dir = 0; dir < 4; dir++) {
        for (var n = 0; n < 100; n++) {
          final p = pose(n / 100, run: run, dir: dir);
          for (final leg in p.legs) {
            expect(
              (leg.knee - leg.hip).length,
              closeTo(PersonPose.thigh, 1e-8),
            );
            expect(
              (leg.ankle - leg.knee).length,
              closeTo(PersonPose.shin, 1e-8),
            );
            expect(
              math.min(leg.heel.z, leg.toe.z),
              greaterThanOrEqualTo(-1e-8),
            );
          }
          for (final arm in p.arms) {
            expect(
              (arm.elbow - arm.shoulder).length,
              closeTo(PersonPose.upperArm, 1e-8),
            );
            expect(
              (arm.hand - arm.elbow).length,
              closeTo(PersonPose.forearm, 1e-8),
            );
          }
        }
      }
    }
  });

  test('the opposite hand accompanies the advancing leg', () {
    final p = pose(0);
    expect(p.legs[0].ankle.x, greaterThan(p.legs[1].ankle.x));
    expect(p.arms[0].hand.x, lessThan(p.arms[1].hand.x));
    final next = pose(.5);
    expect(next.arms[0].hand.x, greaterThan(next.arms[1].hand.x));
  });

  test('running folds the recovering knee more than walking', () {
    double bend(PersonLeg leg) {
      final a = leg.hip - leg.knee;
      final b = leg.ankle - leg.knee;
      return math.pi -
          math.acos((a.dot(b) / (a.length * b.length)).clamp(-1.0, 1.0));
    }

    final walk = [for (var n = 0; n < 100; n++) bend(pose(n / 100).legs[0])]
        .reduce(math.max);
    final run = [
      for (var n = 0; n < 100; n++) bend(pose(n / 100, run: true).legs[0]),
    ].reduce(math.max);
    expect(walk, inInclusiveRange(.7, 1.5));
    expect(run, greaterThan(walk + .3));
    expect(run, lessThan(2.4));
  });

  test('the skeleton rises in flight, including after reach constraints', () {
    expect(
      pose(.44, run: true).hips.z,
      greaterThan(pose(.19, run: true).hips.z + .3),
    );
  });

  test('single support shifts the pelvis towards the supporting leg', () {
    expect(pose(.31).hips.y, lessThan(0));
    expect(pose(.81).hips.y, greaterThan(0));
  });

  test('children share the cycle in their own scale', () {
    for (var n = 0; n < 100; n++) {
      final frame = PersonGait(n / 100).at(
        map: Offset.zero,
        ground: Offset.zero,
        seconds: 0,
        child: true,
        running: true,
      );
      final child = PersonPose.fromFrame(frame, child: true);
      final adult = pose(n / 100, run: true);
      expect((child.legs[0].knee - adult.legs[0].knee).length, lessThan(1e-8));
    }
  });

  test('a turn keeps the planted toes fixed on the ground', () {
    final gait = PersonGait(.3);
    final before = gait.at(map: Offset.zero, ground: Offset.zero, seconds: 0);
    final after = gait.at(
      map: Offset.zero,
      ground: Offset.zero,
      seconds: .01,
      dir: 1,
    );
    final a = PersonPose.fromFrame(before).legs[0].toe.project(0);
    final b = PersonPose.fromFrame(after, dir: 1).legs[0].toe.project(1);
    expect((a - b).distance, lessThan(1e-8));
  });

  test('turning the camera cannot change the underlying pose', () {
    final a = pose(.72);
    for (var dir = 1; dir < 4; dir++) {
      final b = pose(.72, dir: dir);
      expect((a.legs[0].knee - b.legs[0].knee).length, lessThan(1e-8));
      expect((a.arms[0].hand - b.arms[0].hand).length, lessThan(1e-8));
    }
  });
}
