import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/view/person_bench.dart';
import 'package:saqlume/world/view/person_gait.dart';
import 'package:saqlume/world/view/person_motion.dart';
import 'package:saqlume/world/view/person_motion_data.dart';
import 'package:saqlume/world/view/person_pose.dart';

void main() {
  test('world gait keeps support while the bench follows a gentle arc', () {
    final gait = PersonGait.world();
    var contacts = 0;
    for (var i = 0; i <= 360; i++) {
      final t = i / 60;
      final map = PersonBenchPainter.pathPoint(t * .5, 0);
      final frame = gait.at(
        map: map,
        ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
        seconds: t,
      );
      if (t > 4.1 && frame.feet.any((f) => f.planted)) contacts++;
    }
    expect(contacts, greaterThan(20));
  });

  test('world turns immediately while keeping the captured stride', () {
    for (final running in [false, true]) {
      for (final child in [false, true]) {
        for (final direction in [1, 2, 3]) {
          final gait = PersonGait.world(.3);
          final straight = PersonGait.captured(.3);
          final speed = running ? 1.1 : .5;
          for (var i = 0; i <= 120; i++) {
            final seconds = i / 60;
            final angle = i <= 60 ? 0.0 : direction * math.pi / 2;
            final map = i <= 60
                ? Offset(seconds * speed, 0)
                : Offset(
                    speed + math.cos(angle) * (seconds - 1) * speed,
                    math.sin(angle) * (seconds - 1) * speed,
                  );
            final frame = gait.at(
              map: map,
              ground: Offset.zero,
              seconds: seconds,
              dir: i <= 60 ? 0 : direction,
              running: running,
              child: child,
            );
            final reference = straight.at(
              map: Offset(seconds * speed, 0),
              ground: Offset.zero,
              seconds: seconds,
              running: running,
              child: child,
            );
            final motion = frame.motion!;
            expect(
              motion.heading,
              closeTo(angle > math.pi ? angle - 2 * math.pi : angle, 1e-8),
            );
            expect(
              motion.state,
              running ? PersonMotionState.run : PersonMotionState.walk,
            );
            expect(frame.phase, closeTo(reference.phase, 1e-8));
            for (final j in [0, 1, 2, 13, 14, 15, 16, 17, 18]) {
              final local = motion.joints[j].yaw(-motion.heading);
              expect(
                (local - reference.motion!.joints[j]).length,
                lessThan(1e-7),
                reason: 'The turn must not replace or restart the stride.',
              );
            }
          }
        }
      }
    }
  });

  test('turning in place steps instead of rotating a frozen pose', () {
    for (final dir in [1, 2, 3]) {
      for (final child in [false, true]) {
        for (final moving in [false, true]) {
          final gait = PersonGait.captured();
          final initial = gait
              .at(
                map: Offset.zero,
                ground: Offset.zero,
                seconds: 0,
                moving: moving,
                child: child,
              )
              .motion!;
          final lifts = [0.0, 0.0], articulation = [0.0, 0.0];
          final planted = [false, false];
          var sawTurn = false;
          PersonFrame? frame;
          for (var i = 1; i <= 180; i++) {
            frame = gait.at(
              map: Offset.zero,
              ground: Offset.zero,
              seconds: i / 60,
              dir: dir,
              moving: moving,
              child: child,
            );
            final motion = frame.motion!;
            final joints = motion.joints;
            sawTurn |= motion.state == PersonMotionState.turn;
            for (var side = 0; side < 2; side++) {
              final hip = 3 + side * 5, ankle = hip + 2;
              final before = initial.joints[ankle] - initial.joints[hip];
              final now = (joints[ankle] - joints[hip]).yaw(-motion.heading);
              articulation[side] = math.max(
                articulation[side],
                (now - before).length,
              );
              lifts[side] = math.max(
                lifts[side],
                math.min(joints[hip + 3].z, joints[hip + 4].z),
              );
              if (i > 30 && frame.feet[side].planted) planted[side] = true;
            }
          }
          expect(sawTurn, isTrue);
          for (var side = 0; side < 2; side++) {
            final reason = 'dir=$dir child=$child moving=$moving side=$side';
            expect(lifts[side], greaterThan(.06), reason: reason);
            expect(articulation[side], greaterThan(.25), reason: reason);
            expect(planted[side], isTrue, reason: reason);
          }
          final error =
              (frame!.motion!.heading - dir * math.pi / 2 + math.pi) %
                  (math.pi * 2) -
              math.pi;
          expect(error, closeTo(0, .02));
        }
      }
    }
  });

  test('a turn keeps its clock through repeats and accepts a later target', () {
    final gait = PersonGait.captured();
    PersonFrame at(double seconds, double heading) => gait.at(
      map: Offset.zero,
      ground: Offset.zero,
      seconds: seconds,
      moving: false,
      heading: heading,
    );
    at(0, 0);
    for (var i = 1; i <= 15; i++) {
      at(i / 60, math.pi / 2);
    }
    final paused = at(.25, math.pi / 2);
    expect(at(.25, math.pi / 2), same(paused));
    final redirected = at(.25, math.pi);
    expect(redirected.motion!.heading, paused.motion!.heading);
    for (var i = 16; i <= 180; i++) {
      at(i / 60, math.pi);
    }
    expect(at(3, math.pi).motion!.heading, closeTo(math.pi, .02));
    final reset = at(0, -math.pi / 2);
    expect(reset.motion!.state, PersonMotionState.idle);
    expect(reset.motion!.heading, -math.pi / 2);
  });

  test('children have shorter legs relative to their torso, not just size', () {
    PersonPose pose(bool child) => PersonPose.fromFrame(
      PersonGait.captured().at(
        map: Offset.zero,
        ground: Offset.zero,
        seconds: 0,
        moving: false,
        child: child,
      ),
    );
    final adult = pose(false), child = pose(true);
    double ratio(PersonPose p) {
      final leg = p.legs.first;
      return ((leg.knee - leg.hip).length + (leg.ankle - leg.knee).length) /
          (p.chest - p.hips).length;
    }

    expect(ratio(child), lessThan(ratio(adult) * .95));
    for (var side = 0; side < 2; side++) {
      final a = adult.arms[side], c = child.arms[side];
      expect(
        (c.elbow - c.shoulder).length,
        closeTo((a.elbow - a.shoulder).length, 1e-7),
      );
      expect(
        (c.hand - c.elbow).length,
        closeTo((a.hand - a.elbow).length, 1e-7),
      );
      expect(
        (c.elbow.y - c.shoulder.y).abs(),
        greaterThan((a.elbow.y - a.shoulder.y).abs()),
      );
    }
  });

  test('children take shorter cycles even after accounting for body size', () {
    int cycles(bool child) {
      final gait = PersonGait.captured(.25);
      var crossings = 0;
      double? previous;
      for (var i = 0; i <= 1200; i++) {
        final x = i / 120 * (child ? .65 : 1);
        final frame = gait.at(
          map: Offset(x, 0),
          ground: Offset(x * 12, x * 6),
          seconds: i / 60,
          child: child,
        );
        final pose = PersonPose.fromFrame(frame);
        final separation = pose.legs[0].ankle.x - pose.legs[1].ankle.x;
        if (previous != null && previous <= 0 && separation > 0) crossings++;
        previous = separation;
      }
      return crossings;
    }

    expect(cycles(true), greaterThan(cycles(false)));
  });

  test('captured toes point along the forward direction of travel', () {
    final frame = PersonGait.captured().at(
      map: Offset.zero,
      ground: Offset.zero,
      seconds: 0,
      moving: false,
    );
    final pose = PersonPose.fromFrame(frame);
    for (final leg in pose.legs) {
      expect(leg.toe.x - leg.heel.x, greaterThan(.5));
    }
  });

  test('feet stay continuous when support is acquired or released', () {
    for (final child in [false, true]) {
      for (final running in [false, true]) {
        final gait = PersonGait.captured();
        List<PersonJoint>? previous;
        var largest = 0.0;
        final size = child ? .65 : 1.0;
        for (var i = 0; i <= 600; i++) {
          final x = i / 60 * (running ? 1.1 : .5);
          final frame = gait.at(
            map: Offset(x, 0),
            ground: Offset(x * 12, x * 6),
            seconds: i / 60,
            child: child,
            running: running,
          );
          final pose = PersonPose.fromFrame(frame);
          final ankles = [
            for (final leg in pose.legs)
              leg.ankle * size + PersonJoint(x * math.sqrt(180), 0, 0),
          ];
          if (previous != null) {
            for (var side = 0; side < 2; side++) {
              largest = math.max(
                largest,
                (ankles[side] - previous[side]).length,
              );
            }
          }
          previous = ankles;
        }
        expect(
          largest,
          lessThan(running ? 1.3 : .7),
          reason: 'child=$child running=$running',
        );
      }
    }
  });
  test('knees and soles release support continuously on the bench path', () {
    for (final child in [false, true]) {
      for (final running in [false, true]) {
        for (final curved in [false, true]) {
          final maxima = <double>[];
          for (final hz in [60, 240]) {
            final gait = PersonGait.captured(.25);
            final size = child ? .65 : 1.0;
            List<PersonJoint>? previous;
            var maximum = 0.0;
            for (var i = 0; i <= hz * 15; i++) {
              final distance = i / hz * (running ? 1.1 : .5);
              final map = curved
                  ? PersonBenchPainter.pathPoint(distance, 0)
                  : Offset(distance, 0);
              final frame = gait.at(
                map: map,
                ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
                seconds: i / hz,
                child: child,
                running: running,
              );
              final root = PersonJoint(map.dx, map.dy, 0) * math.sqrt(180);
              final points = [
                for (final joint in frame.motion!.joints) joint * size + root,
              ];
              if (previous != null) {
                for (final j in [4, 5, 6, 7, 9, 10, 11, 12]) {
                  maximum = math.max(
                    maximum,
                    (points[j] - previous[j]).length * hz,
                  );
                }
              }
              previous = points;
            }
            maxima.add(maximum);
          }
          final reason = 'child=$child running=$running curved=$curved';
          // A position jump produces a speed proportional to the frame rate.
          expect(maxima[1], lessThan(maxima[0] * 1.6), reason: reason);
          expect(maxima[1], lessThan(running ? 100 : 65), reason: reason);
        }
      }
    }
  });

  test('direction changes keep knees continuous through contact release', () {
    for (final angle in [math.pi / 2, math.pi]) {
      for (final child in [false, true]) {
        final maxima = <double>[];
        for (final hz in [60, 240]) {
          final gait = PersonGait.captured(.65);
          final size = child ? .65 : 1.0;
          List<PersonJoint>? previous;
          var maximum = 0.0;
          for (var i = 0; i <= hz * 6; i++) {
            final seconds = i / hz;
            final map = seconds <= 2
                ? Offset(seconds * .5, 0)
                : Offset(
                    1 + (seconds - 2) * .5 * math.cos(angle),
                    (seconds - 2) * .5 * math.sin(angle),
                  );
            final frame = gait.at(
              map: map,
              ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
              seconds: seconds,
              child: child,
              dir: seconds <= 2 ? 0 : (angle / (math.pi / 2)).round(),
            );
            final root = PersonJoint(map.dx, map.dy, 0) * math.sqrt(180);
            final points = [
              for (final j in frame.motion!.joints) j * size + root,
            ];
            if (previous != null) {
              for (final j in [4, 5, 6, 7, 9, 10, 11, 12]) {
                maximum = math.max(
                  maximum,
                  (points[j] - previous[j]).length * hz,
                );
              }
            }
            previous = points;
          }
          maxima.add(maximum);
        }
        expect(
          maxima[1],
          lessThan(maxima[0] * 1.6),
          reason: 'angle=$angle child=$child',
        );
      }
    }
  });

  test('sharp World corners turn the body at once but never jump a foot', () {
    // The World walks a leg along one axis at a time: 90° corners, and 180°
    // where a goal is passed. The body faces each leg at once; the feet
    // must stay where they were, as an animal's do, and not jump with it.
    const legs = [
      (Offset(1, 0), 1.3),
      (Offset(0, 1), .9),
      (Offset(0, -1), .7),
      (Offset(-1, 0), 1.1),
      (Offset(1, 0), 1.2),
    ];
    Offset along(double d) {
      var at = Offset.zero;
      for (final (way, length) in legs) {
        if (d <= length) return at + way * d;
        at += way * length;
        d -= length;
      }
      return at;
    }

    final total = legs.fold(0.0, (s, l) => s + l.$2);
    for (final running in [false, true]) {
      for (final child in [false, true]) {
        final speed = running ? 1.1 : .5;
        final size = child ? .65 : 1.0;
        final maxima = <double>[];
        for (final hz in [30, 120]) {
          final gait = PersonGait.world(.4);
          List<PersonJoint>? previous;
          var maximum = 0.0;
          var turns = 0;
          double? heading;
          for (var i = 0; i * speed / hz <= total; i++) {
            final seconds = i / hz;
            final map = along(seconds * speed);
            final motion = gait
                .at(
                  map: map,
                  ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
                  seconds: seconds,
                  child: child,
                  running: running,
                )
                .motion!;
            if (heading != null &&
                ((motion.heading - heading + math.pi) % (2 * math.pi) - math.pi)
                        .abs() >
                    math.pi / 4) {
              turns++;
            }
            heading = motion.heading;
            final root = PersonJoint(map.dx, map.dy, 0) * math.sqrt(180);
            final points = [for (final j in motion.joints) j * size + root];
            if (previous != null) {
              for (final j in [5, 6, 7, 10, 11, 12]) {
                maximum = math.max(
                  maximum,
                  (points[j] - previous[j]).length * hz / math.sqrt(180),
                );
              }
            }
            previous = points;
          }
          expect(turns, 4, reason: 'every corner is turned at once');
          maxima.add(maximum);
        }
        final reason = 'running=$running child=$child $maxima';
        // A foot that jumps moves as fast as frames come.
        expect(maxima[1], lessThan(maxima[0] * 1.6), reason: reason);
        // The bench's own feet, without corners, peak at 1.6 and 2.5 cells/s.
        expect(maxima[0], lessThan(running ? 4.0 : 2.5), reason: reason);
      }
    }
  });

  test('a standing person turns their legs after a sharp turn', () {
    // Turned on the bench while standing, or stopped just past a corner of
    // the World: support never ends, and the legs must still follow.
    for (final child in [false, true]) {
      for (final stopped in [false, true]) {
        final gait = PersonGait.world(.2);
        PersonMotionFrame? motion;
        for (var i = 0; i <= 150; i++) {
          final seconds = i / 30;
          final walking = stopped && seconds <= 1.1;
          final map = !stopped
              ? Offset.zero
              : seconds <= 1
              ? Offset(seconds * .5, 0)
              : Offset(.5, (math.min(seconds, 1.1) - 1) * .5);
          motion = gait
              .at(
                map: map,
                ground: Offset.zero,
                seconds: seconds,
                child: child,
                moving: walking,
                heading: stopped ? null : (seconds < 1 ? 0 : math.pi / 2),
                dir: stopped ? (seconds <= 1 ? 0 : 1) : 0,
              )
              .motion!;
        }
        final hips = (motion!.joints[8] - motion.joints[3]).yaw(
          -motion.heading,
        );
        expect(
          hips.x.abs(),
          lessThan(hips.length * .15),
          reason: 'child=$child stopped=$stopped hips=${hips.x} ${hips.y}',
        );
      }
    }
  });

  test('the walk goes on from the stride the start ends on', () {
    // A World person starts from standing and walks on straight. Every
    // stride of the walk is a whole one: a walk taken up from its first
    // frame swings a foot a third of the way and puts it down behind again.
    for (final child in [false, true]) {
      for (final seed in [0.0, .3, .7]) {
        final gait = PersonGait.world(seed);
        final feet = [<double>[], <double>[]];
        final walking = <bool>[];
        for (var i = 0; i <= 30 * 6; i++) {
          final seconds = i / 30;
          final go = math.max(0.0, seconds - .5);
          final motion = gait
              .at(
                map: Offset(go * .5, 0),
                ground: Offset.zero,
                seconds: seconds,
                child: child,
                moving: seconds > .5,
                dir: 0,
              )
              .motion!;
          for (var side = 0; side < 2; side++) {
            feet[side].add(motion.joints[5 + side * 5].x - motion.joints[0].x);
          }
          walking.add(motion.state == PersonMotionState.walk);
        }
        // Forward swings of each foot against the body, begun in the walk.
        final swings = <double>[];
        for (final foot in feet) {
          var from = 0, forward = false;
          for (var i = 1; i < foot.length; i++) {
            final up = foot[i] > foot[i - 1];
            if (up == forward) continue;
            if (forward && walking[from]) swings.add(foot[i - 1] - foot[from]);
            forward = up;
            from = i - 1;
          }
        }
        final whole = swings.reduce(math.max);
        expect(
          swings.reduce(math.min),
          greaterThan(whole * .6),
          reason: 'child=$child seed=$seed swings $swings',
        );
      }
    }
  });

  test('a start keeps the foot on the ground where it stands', () {
    // The World point goes off at full pace at once, while the recorded
    // start shifts its weight almost on the spot for a third of a second.
    // Played by the clock, the start slid its feet a tenth of a cell.
    for (final child in [false, true]) {
      for (final seed in [0.0, .3, .7]) {
        final gait = PersonGait.world(seed);
        final size = child ? .65 : 1.0;
        final k = size / math.sqrt(180);
        List<PersonJoint>? last;
        // Slid in the start and in as long a stretch of the walk after it.
        var slid = 0.0, walked = 0.0;
        for (var i = 0; i <= 30 * 5; i++) {
          final seconds = i / 30;
          final x = math.max(0.0, seconds - .5) * .5;
          final motion = gait
              .at(
                map: Offset(x, 0),
                ground: Offset.zero,
                seconds: seconds,
                child: child,
                moving: seconds > .5,
                dir: 0,
              )
              .motion!;
          final feet = [
            for (final j in const [6, 7, 11, 12])
              PersonJoint(
                x + motion.joints[j].x * k,
                motion.joints[j].y * k,
                motion.joints[j].z,
              ),
          ];
          final start = seconds > .5 && seconds <= 1.8;
          final walk = seconds > 3.2 && seconds <= 4.5;
          if (last != null && (start || walk)) {
            for (var f = 0; f < 4; f++) {
              // A heel or toe on the ground, in both frames.
              if (feet[f].z < .12 && last[f].z < .12) {
                final d = math.sqrt(
                  math.pow(feet[f].x - last[f].x, 2) +
                      math.pow(feet[f].y - last[f].y, 2),
                );
                if (start) {
                  slid += d;
                } else {
                  walked += d;
                }
              }
            }
          }
          last = feet;
        }
        expect(
          slid,
          lessThan(walked + .04),
          reason: 'child=$child seed=$seed slid $slid walked $walked cells',
        );
      }
    }
  });

  test('a stop begun on the way slides less than one begun on arrival', () {
    // The World point stands at once where it comes, while the recorded
    // stop still goes a sixth of a cell on its feet: begun only then, the
    // stop slid them back under the standing body. Begun on the way, with
    // the way left, it goes as the point does; what is left is the step
    // that does not come down where the stop would put it.
    for (final child in [false, true]) {
      // The feet slid from .6 s before the point stands until the person
      // stands, with and without the way left known.
      double slid(bool known) {
        var sum = 0.0;
        for (var goal = 2.0; goal < 2.95; goal += .1) {
          final gait = PersonGait.world(.3);
          final size = child ? .65 : 1.0;
          final k = size / math.sqrt(180);
          final come = goal / .5;
          List<PersonJoint>? last;
          for (var i = 0; i <= 30 * (come + 2.5).ceil(); i++) {
            final seconds = i / 30;
            final x = math.min(goal, seconds * .5);
            final motion = gait
                .at(
                  map: Offset(x, 0),
                  ground: Offset.zero,
                  seconds: seconds,
                  child: child,
                  moving: x < goal,
                  dir: 0,
                  left: known ? goal - x : null,
                )
                .motion!;
            final feet = [
              for (final j in const [6, 7, 11, 12])
                PersonJoint(
                  x + motion.joints[j].x * k,
                  motion.joints[j].y * k,
                  motion.joints[j].z,
                ),
            ];
            if (last != null &&
                seconds > come - .6 &&
                motion.state != PersonMotionState.idle) {
              for (var f = 0; f < 4; f++) {
                // A heel or toe on the ground, in both frames.
                if (feet[f].z < .12 && last[f].z < .12) {
                  sum += math.sqrt(
                    math.pow(feet[f].x - last[f].x, 2) +
                        math.pow(feet[f].y - last[f].y, 2),
                  );
                }
              }
            }
            last = feet;
          }
        }
        return sum;
      }

      final early = slid(true), late = slid(false);
      expect(
        early,
        lessThan(late * .8),
        reason: 'child=$child on the way $early, on arrival $late cells',
      );
    }
  });

  test('a run stop begun on the way slides less than one begun on arrival', () {
    // The recorded run stop goes a quarter of a cell on its feet after
    // the point, running at full pace, stands at once on its goal.
    for (final child in [false, true]) {
      final early = _stopSlip(child: child, known: true, running: true);
      final late = _stopSlip(child: child, known: false, running: true);
      expect(
        early,
        lessThan(late * .6),
        reason: 'child=$child on the way $early, on arrival $late cells',
      );
    }
  });

  test('a stop soon after the start slides less than one begun on arrival', () {
    // A person setting off for a goal near by is still in the start, or
    // has hardly walked, when the way left grows shorter than the stop's.
    for (final child in [false, true]) {
      final early = _stopSlip(child: child, known: true, standing: true);
      final late = _stopSlip(child: child, known: false, standing: true);
      expect(
        early,
        lessThan(late * .7),
        reason: 'child=$child on the way $early, on arrival $late cells',
      );
    }
  });

  test('a stop settles into standing without sliding its feet', () {
    // The stop ended on whatever frame the standing take was on, and the
    // blend into it, with no support held, carried the feet along.
    for (final child in [false, true]) {
      final settle = _stopSlip(child: child, known: true, settling: true);
      expect(
        settle,
        lessThan(.3 * (child ? .65 : 1)),
        reason: 'child=$child slid $settle cells over ten stops',
      );
    }
  });

  test('a walking foot rolls onto its toe without dragging it', () {
    // Held at the heel it came down on, the foot turned about the heel as
    // the take rolled onto the toe, and the toe slid back along the ground.
    for (final child in [false, true]) {
      final slip = _walkSlip(child: child);
      // Held at the heel, 0.10 cells; on the end it stands on, 0.06–0.07.
      expect(slip, lessThan(.08), reason: 'child=$child slid $slip cells');
    }
  });

  test('a foot let go of in a corner steps round it, not along it', () {
    // Round a sharp corner the leg on the ground keeps its old facing. Its
    // support was let go once the body walked off across it, and the foot,
    // low on the ground still, dragged round as the leg turned back.
    for (final running in [false, true]) {
      for (final child in [false, true]) {
        final slip = _cornerSlip(child: child, running: running);
        // Dragged, 0.16 and 0.23 cells a corner, a child 0.09 and 0.13;
        // stepped round, 0.05 and 0.08, a child 0.05 and 0.04.
        expect(
          slip,
          lessThan(.1 * (child ? .65 : 1)),
          reason: 'running=$running child=$child slid $slip cells a corner',
        );
      }
    }
  });

  test('the walk takes up the start without a jump of the legs', () {
    // The walk was taken up at once from the frame nearest the start's
    // last: the leg in the air jumped up a third of a foot.
    for (final child in [false, true]) {
      final size = child ? .65 : 1.0;
      final k = size / math.sqrt(180);
      final gait = PersonGait.world(.3);
      final trail = <List<PersonJoint>>[];
      final states = <PersonMotionState>[];
      var jump = 0.0;
      for (var i = 0; i <= 30 * 3; i++) {
        final seconds = i / 30;
        final x = math.max(0.0, seconds - .5) * .5;
        final motion = gait
            .at(
              map: Offset(x, 0),
              ground: Offset.zero,
              seconds: seconds,
              child: child,
              moving: seconds > .5,
              left: 9 - x,
            )
            .motion!;
        final feet = [
          for (final j in const [6, 7, 11, 12])
            PersonJoint(
              x + motion.joints[j].x * k,
              motion.joints[j].y * k,
              motion.joints[j].z * k,
            ),
        ];
        trail.add(feet);
        states.add(motion.state);
      }
      // How sharply each foot changes its pace about the frame the walk
      // takes over: a jump is a change of pace in a frame.
      final n = states.indexOf(PersonMotionState.walk);
      expect(states[n - 1], PersonMotionState.start);
      for (final m in [n - 1, n]) {
        for (var f = 0; f < 4; f++) {
          final kick = trail[m + 1][f] - trail[m][f] * 2 + trail[m - 1][f];
          jump = math.max(jump, kick.length);
        }
      }
      // Taken up at once, 0.05–0.06 cells a frame per frame; through a
      // blend held on the feet, under 0.03.
      expect(jump, lessThan(.04), reason: 'child=$child jumped $jump cells');
    }
  });

  test('a standing person keeps their feet through a skipped second', () {
    // A reset set the standing take back to its plain clock and side: one
    // who came to stand mirrored changed feet when frames were missed.
    var most = 0.0;
    for (var goal = 2.0; goal < 2.95; goal += .1) {
      final come = goal / .5;
      final end = come + 2.1;
      List<PersonJoint> legs({required bool skip}) {
        final gait = PersonGait.world(.3);
        PersonMotionFrame? motion;
        for (var i = 0; i <= 30 * end; i++) {
          final seconds = i / 30;
          if (skip && seconds > come + 1.5 && seconds < end) continue;
          final x = math.min(goal, seconds * .5);
          motion = gait
              .at(
                map: Offset(x, 0),
                ground: Offset.zero,
                seconds: seconds,
                moving: x < goal,
                left: goal - x,
              )
              .motion!;
        }
        return [
          for (final j in const [5, 10]) motion!.joints[j],
        ];
      }

      final kept = legs(skip: false), skipped = legs(skip: true);
      for (var f = 0; f < 2; f++) {
        most = math.max(
          most,
          math.sqrt(
            math.pow(kept[f].x - skipped[f].x, 2) +
                math.pow(kept[f].y - skipped[f].y, 2),
          ),
        );
      }
    }
    // Changed feet put an ankle .42 off; the held support alone .24.
    expect(most, lessThan(.3), reason: 'ankles $most apart');
  });

  test('a change of pace goes on with the stride', () {
    // Breaking into a run on a straight and back to a walk: a loop taken
    // up from its first frame swings a foot part of the way and puts it
    // down again.
    for (final child in [false, true]) {
      for (final seed in [0.0, .3, .7]) {
        for (final swap in [2.0, 2.3, 2.6]) {
          final gait = PersonGait.world(seed);
          final feet = [<double>[], <double>[]];
          var x = 0.0;
          for (var i = 0; i <= 30 * 7; i++) {
            final seconds = i / 30;
            final running = seconds > swap && seconds <= swap + 2;
            if (i > 0) x += (running ? 1.1 : .5) / 30;
            final motion = gait
                .at(
                  map: Offset(x, 0),
                  ground: Offset.zero,
                  seconds: seconds,
                  child: child,
                  running: running,
                )
                .motion!;
            for (var side = 0; side < 2; side++) {
              feet[side].add(
                motion.joints[5 + side * 5].x - motion.joints[0].x,
              );
            }
          }
          // Whole forward swings of each foot against the body: the first
          // and the last may be cut by the ends of the track. A foot turns
          // back once it has gone .3 (a fiftieth of a cell) from its
          // furthest point: a hitch inside a swing is no new step.
          final swings = <double>[];
          var whole = 0.0;
          for (final foot in feet) {
            var from = 0, far = 0, forward = false;
            for (var i = 1; i < foot.length; i++) {
              if (forward ? foot[i] > foot[far] : foot[i] < foot[far]) {
                far = i;
              }
              if ((foot[i] - foot[far]).abs() < .3) continue;
              if (forward && from > 0) swings.add(foot[far] - foot[from]);
              forward = !forward;
              from = far;
              far = i;
            }
          }
          for (final s in swings) {
            whole = math.max(whole, s);
          }
          expect(
            swings.reduce(math.min),
            greaterThan(whole * .5),
            reason: 'child=$child seed=$seed swap=$swap swings $swings',
          );
        }
      }
    }
  });

  test('contact transitions preserve thigh and shin lengths', () {
    for (final child in [false, true]) {
      for (final running in [false, true]) {
        final gait = PersonGait.captured(.25);
        final data = running ? runMotion : walkMotion;
        final scale = child ? .9 : 1.0;
        final bounds = <(double, double)>[];
        for (final (a, b) in [(3, 4), (4, 5), (8, 9), (9, 10)]) {
          PersonJoint bone(List<double> row) => PersonJoint(
            row[b * 3] - row[a * 3],
            row[b * 3 + 1] - row[a * 3 + 1],
            row[b * 3 + 2] - row[a * 3 + 2],
          );
          var low = double.infinity, high = 0.0;
          for (var i = 0; i < data.length - 1; i++) {
            final start = bone(data[i]), end = bone(data[i + 1]);
            final delta = end - start;
            final t = delta.dot(delta) > 1e-12
                ? (-start.dot(delta) / delta.dot(delta)).clamp(0.0, 1.0)
                : 0.0;
            low = math.min(low, (start + delta * t).length);
            high = math.max(high, math.max(start.length, end.length));
          }
          bounds.add((low * scale, high * scale));
        }
        for (var i = 0; i <= 240 * 9; i++) {
          final seconds = i / 240;
          final map = PersonBenchPainter.pathPoint(
            seconds * (running ? 1.1 : .5),
            0,
          );
          final frame = gait.at(
            map: map,
            ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
            seconds: seconds,
            child: child,
            running: running,
          );
          final pose = PersonPose.fromFrame(frame);
          final current = [
            for (final leg in pose.legs) ...[
              (leg.knee - leg.hip).length,
              (leg.ankle - leg.knee).length,
            ],
          ];
          for (var bone = 0; bone < current.length; bone++) {
            // The source already varies slightly after loop seam correction.
            // Contact correction must not stretch it further.
            expect(
              current[bone],
              inInclusiveRange(bounds[bone].$1 - 1e-6, bounds[bone].$2 + 1e-6),
              reason: 'child=$child running=$running t=$seconds bone=$bone',
            );
          }
        }
      }
    }
  });

  test('standing has its own quiet movement after settling', () {
    final gait = PersonGait.captured();
    final heads = <PersonJoint>[];
    for (var i = 0; i <= 180; i++) {
      final frame = gait.at(
        map: Offset.zero,
        ground: Offset.zero,
        seconds: i / 60,
        moving: false,
      );
      if (i > 60) heads.add(PersonPose.fromFrame(frame).head);
    }
    expect(
      heads
          .map((p) => (p - heads.first).length)
          .reduce((a, b) => a > b ? a : b),
      greaterThan(.005),
    );
  });

  test(
    'stopping different walking phases reaches the same standing stance',
    () {
      PersonPose stop(double phase) {
        final gait = PersonGait.captured(phase);
        gait.at(map: Offset.zero, ground: Offset.zero, seconds: 0);
        var frame = gait.at(
          map: const Offset(.05, 0),
          ground: const Offset(.6, .3),
          seconds: .1,
        );
        for (var i = 1; i <= 180; i++) {
          frame = gait.at(
            map: const Offset(.05, 0),
            ground: const Offset(.6, .3),
            seconds: .1 + i / 60,
            moving: false,
          );
        }
        return PersonPose.fromFrame(frame);
      }

      final a = stop(.1), b = stop(.65);
      // The feet stay where the stop set them down, which differs a
      // little with the stride it came from: a third of a foot, not the
      // stride frozen in mid step.
      for (var i = 0; i < 2; i++) {
        expect((a.legs[i].ankle - b.legs[i].ankle).length, lessThan(.6));
      }
    },
  );

  test(
    'captured support stays fixed for adults and children walking or running',
    () {
      for (final child in [false, true]) {
        for (final running in [false, true]) {
          final gait = PersonGait.captured();
          PersonFrame? previous;
          var anchoredPairs = 0;
          for (var i = 0; i < 600; i++) {
            final map = Offset(i / 60 * (running ? 1.1 : .5), 0);
            final frame = gait.at(
              map: map,
              ground: Offset(map.dx * 12, map.dx * 6),
              seconds: i / 60,
              child: child,
              running: running,
            );
            final motion = frame.motion!;
            for (var foot = 0; foot < 2; foot++) {
              if (!motion.contacts[foot]) continue;
              final heel = motion.joints[6 + foot * 5];
              final toe = motion.joints[7 + foot * 5];
              final contact = motion.feet[foot];
              expect(
                math.min((heel - contact).length, (toe - contact).length),
                lessThan(1e-7),
                reason: 'drawn foot must meet its planted marker',
              );
            }
            if (previous != null) {
              for (var foot = 0; foot < 2; foot++) {
                if (previous.feet[foot].planted && frame.feet[foot].planted) {
                  // A foot rolling from heel to toe stands on its other end,
                  // and that one now stands where the support was.
                  final size = child ? .65 : 1.0;
                  final ends = [
                    for (final j in [6 + foot * 5, 7 + foot * 5])
                      frame.ground +
                          motion.joints[j].project(0) * size +
                          Offset(0, motion.joints[j].z * size),
                  ];
                  final was = previous.feet[foot].point;
                  expect(
                    [
                      (was - frame.feet[foot].point).distance,
                      for (final end in ends) (was - end).distance,
                    ].reduce(math.min),
                    lessThan(1e-6),
                  );
                  anchoredPairs++;
                }
              }
            }
            previous = frame;
          }
          expect(
            anchoredPairs,
            greaterThan(100),
            reason: 'child=$child running=$running',
          );
        }
      }
    },
  );

  test('turning is gradual and repeated frames do not advance it', () {
    final gait = PersonGait.captured();
    gait.at(map: Offset.zero, ground: Offset.zero, seconds: 0);
    final frame = gait.at(
      map: Offset.zero,
      ground: Offset.zero,
      seconds: 1 / 60,
      dir: 2,
    );
    expect(frame.motion!.heading.abs(), lessThan(.1));
    expect(
      gait.at(map: Offset.zero, ground: Offset.zero, seconds: 1 / 60, dir: 2),
      same(frame),
    );
    for (var i = 2; i <= 120; i++) {
      gait.at(map: Offset.zero, ground: Offset.zero, seconds: i / 60, dir: 2);
    }
    final end = gait.at(
      map: Offset.zero,
      ground: Offset.zero,
      seconds: 2,
      dir: 2,
    );
    expect(end.motion!.heading.abs(), closeTo(math.pi, 1e-8));
    final reset = gait.at(
      map: const Offset(10, 10),
      ground: const Offset(0, 120),
      seconds: 20,
      dir: 1,
    );
    expect(reset.motion!.heading, closeTo(math.pi / 2, 1e-8));
  });
}

/// Cells the heels and toes of a person slide on the ground, summed over
/// ten stops on goals 2.0–2.9 cells off along x: from .6 s before the
/// point stands, at 0.5 cells a second walking or 1.1 running, until the
/// person stands, with the way left told to the gait or not. [standing],
/// the person sets off after half a second's standing, to goals 0.3–0.6
/// cells off, or as much shorter as a child is. [settling], only for the
/// first half second the person stands, after the stop.
double _stopSlip({
  required bool child,
  required bool known,
  bool running = false,
  bool standing = false,
  bool settling = false,
}) {
  final speed = running ? 1.1 : .5;
  final off = standing ? .5 : 0.0;
  final size = child ? .65 : 1.0;
  var sum = 0.0;
  for (
    var goal = standing ? .3 * size : 2.0;
    goal < (standing ? .62 * size : 2.95);
    goal += standing ? .05 * size : .1
  ) {
    final gait = PersonGait.world(.3);
    final k = size / math.sqrt(180);
    final come = off + goal / speed;
    List<PersonJoint>? last;
    double? stood;
    for (var i = 0; i <= 30 * (come + 2.5).ceil(); i++) {
      final seconds = i / 30;
      double at(double seconds) =>
          math.min(goal, math.max(0.0, seconds - off) * speed);
      final x = at(seconds);
      // As the World has it: the point moved since the frame before.
      final moving = x != at(seconds - 1 / 30);
      final motion = gait
          .at(
            map: Offset(x, 0),
            ground: Offset.zero,
            seconds: seconds,
            child: child,
            moving: moving,
            // The World lets the runner go as they come to the goal.
            running: running && moving,
            dir: 0,
            left: known ? goal - x : null,
          )
          .motion!;
      final feet = [
        for (final j in const [6, 7, 11, 12])
          PersonJoint(
            x + motion.joints[j].x * k,
            motion.joints[j].y * k,
            motion.joints[j].z,
          ),
      ];
      final idle = motion.state == PersonMotionState.idle;
      if (idle && seconds > come) stood ??= seconds;
      if (last != null &&
          seconds > come - .6 &&
          (settling ? idle && seconds <= stood! + .5 : !idle)) {
        for (var f = 0; f < 4; f++) {
          // A heel or toe on the ground, in both frames.
          if (feet[f].z < .12 && last[f].z < .12) {
            sum += math.sqrt(
              math.pow(feet[f].x - last[f].x, 2) +
                  math.pow(feet[f].y - last[f].y, 2),
            );
          }
        }
      }
      last = feet;
    }
  }
  return sum;
}

/// Cells the heels and toes of a person slide on the ground within 0.6 s
/// of a corner, three cells along x and then along y, a corner on average
/// over six people.
double _cornerSlip({required bool child, required bool running}) {
  final size = child ? .65 : 1.0;
  final k = size / math.sqrt(180);
  final low = .12 * (child ? .9 : 1);
  final speed = running ? 1.1 : .5;
  final at = 3 / speed;
  Offset path(double t) {
    final s = t * speed;
    return s <= 3 ? Offset(s, 0) : Offset(3, s - 3);
  }

  const seeds = [0.0, .13, .3, .47, .71, .88];
  var sum = 0.0;
  for (final seed in seeds) {
    final gait = PersonGait.world(seed);
    List<PersonJoint>? last;
    for (var i = 0; i <= 30 * (at + .6); i++) {
      final seconds = i / 30;
      final map = path(seconds);
      final ahead = path(seconds + .05);
      final motion = gait
          .at(
            map: map,
            ground: Offset.zero,
            seconds: seconds,
            child: child,
            running: running,
            dir: ahead.dy > 0 ? 1 : 0,
            left: 99,
          )
          .motion!;
      final feet = [
        for (final j in const [6, 7, 11, 12])
          PersonJoint(
            map.dx + motion.joints[j].x * k,
            map.dy + motion.joints[j].y * k,
            motion.joints[j].z,
          ),
      ];
      if (last != null && (seconds - at).abs() <= .6) {
        for (var f = 0; f < 4; f++) {
          if (feet[f].z < low && last[f].z < low) {
            sum += math.sqrt(
              math.pow(feet[f].x - last[f].x, 2) +
                  math.pow(feet[f].y - last[f].y, 2),
            );
          }
        }
      }
      last = feet;
    }
  }
  return sum / seeds.length;
}

/// Cells the heels and toes of a person walking on at 0.5 cells a second
/// slide on the ground over two seconds, after three to set off.
double _walkSlip({required bool child}) {
  final size = child ? .65 : 1.0;
  final k = size / math.sqrt(180);
  final low = .12 * (child ? .9 : 1);
  final gait = PersonGait.world(.3);
  List<PersonJoint>? last;
  var sum = 0.0;
  for (var i = 0; i <= 30 * 5; i++) {
    final seconds = i / 30;
    final x = seconds * .5;
    final motion = gait
        .at(
          map: Offset(x, 0),
          ground: Offset.zero,
          seconds: seconds,
          child: child,
          moving: i > 0,
        )
        .motion!;
    final feet = [
      for (final j in const [6, 7, 11, 12])
        PersonJoint(
          x + motion.joints[j].x * k,
          motion.joints[j].y * k,
          motion.joints[j].z,
        ),
    ];
    if (last != null && seconds > 3) {
      for (var f = 0; f < 4; f++) {
        if (feet[f].z < low && last[f].z < low) {
          sum += math.sqrt(
            math.pow(feet[f].x - last[f].x, 2) +
                math.pow(feet[f].y - last[f].y, 2),
          );
        }
      }
    }
    last = feet;
  }
  return sum;
}
