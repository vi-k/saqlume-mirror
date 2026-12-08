import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/view/person_gait.dart';

void main() {
  const ways = [Offset(1, 0), Offset(0, 1), Offset(-1, 0), Offset(0, -1)];
  Offset project(Offset p) => Offset((p.dx - p.dy) * 12, (p.dx + p.dy) * 6);
  PersonFrame sample(
    PersonGait g,
    double t,
    double distance, {
    int dir = 0,
    bool running = false,
    bool child = false,
    bool moving = true,
  }) {
    final p = ways[dir] * distance;
    return g.at(
      map: p,
      ground: project(p),
      seconds: t,
      dir: dir,
      child: child,
      running: running,
      moving: moving,
    );
  }

  for (var dir = 0; dir < 4; dir++) {
    for (final running in [false, true]) {
      test('planted feet stay on the ground: direction $dir, run $running', () {
        final g = PersonGait();
        PersonFrame? previous;
        var held = 0, lifted = 0, airborne = 0;
        for (var i = 0; i < 480; i++) {
          final t = i / 60;
          final f = sample(
            g,
            t,
            t * (running ? 1.1 : .5),
            dir: dir,
            running: running,
          );
          if (f.feet.every((foot) => !foot.planted)) airborne++;
          for (var side = 0; side < 2; side++) {
            final foot = f.feet[side];
            if (foot.lift > .1) lifted++;
            if (previous != null &&
                foot.planted &&
                previous.feet[side].planted) {
              expect(
                (foot.point - previous.feet[side].point).distance,
                lessThan(1e-8),
              );
              held++;
            }
            expect((foot.point - f.ground).distance, lessThan(8));
          }
          previous = f;
        }
        expect(held, greaterThan(100));
        expect(lifted, greaterThan(50));
        expect(airborne, running ? greaterThan(10) : 0);
      });
    }
  }

  test('the same distance advances the same walking phase', () {
    double phase(double speed) {
      final g = PersonGait();
      var f = sample(g, 0, 0);
      for (var i = 1; i <= 120; i++) {
        f = sample(g, i / 120 / speed, i / 120);
      }
      return f.phase;
    }

    expect(phase(.3), closeTo(phase(.7), 1e-8));
  });

  test('repeating a frame does not move it', () {
    final g = PersonGait();
    sample(g, 0, 0);
    final f = sample(g, .1, .05);
    expect(identical(sample(g, .1, .05), f), isTrue);
    final frozen = sample(g, .2, .05);
    expect(frozen.phase, f.phase);
    expect(frozen.feet.map((p) => p.point), f.feet.map((p) => p.point));
  });

  test('a stop lands the swinging foot without moving the planted one', () {
    final g = PersonGait();
    PersonFrame f = sample(g, 0, 0);
    for (var i = 1; i <= 30; i++) {
      f = sample(g, i / 60, i / 120);
    }
    final planted = {
      for (var i = 0; i < 2; i++)
        if (f.feet[i].planted) i: f.feet[i].point,
    };
    expect(planted, isNotEmpty);
    for (var i = 1; i <= 60; i++) {
      f = sample(g, .5 + i / 60, .25, moving: false);
      for (final entry in planted.entries) {
        expect(f.feet[entry.key].point, entry.value);
      }
    }
    expect(f.feet.every((p) => p.planted), isTrue);
    expect(f.bodyLift.abs(), lessThan(.01));
    expect(f.armSwing.abs(), lessThan(.01));
  });

  test('turning preserves the foot already in support', () {
    final g = PersonGait();
    sample(g, 0, 0);
    final before = sample(g, .1, .05);
    final after = g.at(
      map: const Offset(.05, .005),
      ground: project(const Offset(.05, .005)),
      seconds: .11,
      dir: 1,
    );
    for (var i = 0; i < 2; i++) {
      if (before.feet[i].planted && after.feet[i].planted) {
        expect(after.feet[i].point, before.feet[i].point);
      }
    }
  });

  test('a teleport resets contacts near the new ground', () {
    final g = PersonGait();
    sample(g, 0, 0);
    sample(g, .1, .05);
    final f = sample(g, .2, 30);
    for (final foot in f.feet) {
      expect((foot.point - f.ground).distance, lessThan(8));
    }
  });
  test('resuming a short stop keeps an unfinished recovery airborne', () {
    final g = PersonGait();
    var f = sample(g, 0, 0);
    var i = 0;
    do {
      i++;
      f = sample(g, i / 60, i / 120);
    } while (i < 120 && !f.feet.any((foot) => !foot.planted && foot.lift > .3));
    final stopped = sample(g, (i + 1) / 60, i / 120, moving: false);
    final side = stopped.feet.indexWhere((f) => !f.planted && f.lift > .1);
    expect(side, greaterThanOrEqualTo(0));
    f = sample(g, (i + 2) / 60, i / 120 + .005);
    expect(f.feet[side].planted, isFalse);
    expect(f.feet[side].lift, closeTo(stopped.feet[side].lift, .05));
    expect(
      (f.feet[side].point - stopped.feet[side].point).distance,
      lessThan(.1),
    );
  });

  test('running compresses in support and rises into flight', () {
    final support = PersonGait(.19)
        .at(map: Offset.zero, ground: Offset.zero, seconds: 0, running: true);
    final flight = PersonGait(.44)
        .at(map: Offset.zero, ground: Offset.zero, seconds: 0, running: true);
    expect(support.feet.any((f) => f.planted), isTrue);
    expect(flight.feet.every((f) => !f.planted), isTrue);
    expect(flight.bodyLift, greaterThan(support.bodyLift + .3));
  });

  for (final running in [false, true]) {
    test(
      'changing run=$running during recovery keeps the current foot height',
      () {
        final g = PersonGait();
        var f = sample(g, 0, 0, running: running);
        var n = 0;
        do {
          n++;
          f = sample(g, n / 60, n / 120, running: running);
        } while (!f.feet.any((foot) => !foot.planted && foot.lift > .5));
        final after = sample(g, n / 60, n / 120, running: !running);
        for (var side = 0; side < 2; side++) {
          expect(after.feet[side].lift, closeTo(f.feet[side].lift, 1e-8));
          expect(after.feet[side].point, f.feet[side].point);
        }
        expect(after.bodyLift, closeTo(f.bodyLift, 1e-8));
      },
    );
  }
}
