import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_bench_frame.dart';
import 'package:saqlume/world/view/animal_pose.dart';
import 'package:saqlume/world/view/gait_motion.dart';

void main() {
  test(
    'lateral couplets bring same-side contacts close without locking feet',
    () {
      for (final s in [Species.camel, Species.giraffe, Species.hyena]) {
        expect(GaitMotion.foot(s, .12, fore: true, far: false).swing, 1);
        expect(
          GaitMotion.foot(s, .12, fore: false, far: false).swing,
          lessThan(1),
        );
      }
    },
  );
  test(
    'all species freeze with time and disable movement outside normal playback',
    () {
      for (final species in Species.values) {
        final a = Creature(id: 0, species: species, x: 1, y: 0, home: (0, 0))
          ..px = 0;
        final p = AnimalPose.of(a, 0, time: .12);
        expect(p.gaitPhase, isNotNull);
        expect(AnimalPose.of(a, .8, time: .12).gaitPhase, p.gaitPhase);
        expect(AnimalBenchFrame.at(.12).gaitPhase, p.gaitPhase);
        expect(
          AnimalPose.of(a, 0, time: .12, animate: false).gaitPhase,
          isNull,
        );
        expect(AnimalPose.of(a, 0, time: .12, swim: true).gaitPhase, isNull);
        a.rest = 1;
        expect(AnimalPose.of(a, 0, time: .12).gaitPhase, isNull);
        a.rest = 0;
        a.px = a.x;
        expect(AnimalPose.of(a, 0, time: .12).gaitPhase, isNull);
      }
      expect(AnimalBenchFrame.at(8).gaitPhase, isNull);
      expect(AnimalBenchFrame.at(12).gaitPhase, isNull);
    },
  );
  test(
    'a walking foot stays grounded during stance and lifts for recovery',
    () {
      final front = GaitMotion.foot(
        Species.wildHorse,
        0,
        fore: false,
        far: false,
      );
      final back = GaitMotion.foot(
        Species.wildHorse,
        .7,
        fore: false,
        far: false,
      );
      final air = GaitMotion.foot(
        Species.wildHorse,
        .875,
        fore: false,
        far: false,
      );
      expect(front.swing, 1);
      expect(front.lift, 0);
      expect(back.swing, lessThan(front.swing));
      expect(back.lift, 0);
      expect(air.lift, greaterThan(.8));
      expect(
        GaitMotion.foot(Species.wildHorse, 1, fore: false, far: false).swing,
        front.swing,
      );
    },
  );
  test(
    'ordinary walk has four distinct footfalls and never loses all support',
    () {
      for (var i = 0; i < 100; i++) {
        final feet = [
          for (final fore in [false, true])
            for (final far in [false, true])
              GaitMotion.foot(Species.wildHorse, i / 100, fore: fore, far: far),
        ];
        expect(feet.where((f) => f.lift == 0).length, greaterThanOrEqualTo(3));
      }
      for (final (phase, fore, far) in [
        (0.0, false, false),
        (.25, true, false),
        (.5, false, true),
        (.75, true, true),
      ]) {
        expect(
          GaitMotion.foot(Species.wildHorse, phase, fore: fore, far: far).swing,
          1,
        );
      }
    },
  );
  test(
    'primate diagonal sequence differs from the ordinary lateral sequence',
    () {
      expect(
        GaitMotion.foot(Species.monkey, .25, fore: true, far: true).swing,
        1,
      );
      expect(
        GaitMotion.foot(Species.monkey, .75, fore: true, far: false).swing,
        1,
      );
    },
  );
}
