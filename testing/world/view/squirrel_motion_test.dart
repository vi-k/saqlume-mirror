@Tags(['macos'])
library;

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_bench_frame.dart';
import 'package:saqlume/world/view/animal_pose.dart';
import 'package:saqlume/world/view/animal_signs.dart';
import 'package:saqlume/world/view/squirrel_motion.dart';

void main() {
  test('support transfers from hind feet to fore feet and back', () {
    expect(SquirrelMotion.at(.18).body.hindLift, 0);
    expect(SquirrelMotion.at(.18).body.foreLift, greaterThan(0));
    expect(SquirrelMotion.at(.36).body.hindLift, greaterThan(0));
    expect(SquirrelMotion.at(.36).body.foreLift, greaterThan(0));
    expect(SquirrelMotion.at(.52).body.foreLift, 0);
    expect(SquirrelMotion.at(.52).body.hindLift, greaterThan(0));
    expect(
      SquirrelMotion.at(.70).body.hindReach,
      greaterThan(SquirrelMotion.at(.18).body.hindReach),
    );
    expect(SquirrelMotion.at(.86).body.hindLift, 0);
    expect(SquirrelMotion.at(.86).body.foreLift, greaterThan(0));
    expect(
      SquirrelMotion.at(.18).tailAngle,
      isNot(SquirrelMotion.at(.52).tailAngle),
    );
    expect(SquirrelMotion.at(0).tailAngle, SquirrelMotion.at(1).tailAngle);
    expect(SquirrelMotion.at(0).body.lift, SquirrelMotion.at(1).body.lift);
    expect(
      SquirrelMotion.at(0).body.stretch,
      SquirrelMotion.at(1).body.stretch,
    );
  });

  test(
    'full phase distinguishes equal sine poses and freezes with world time',
    () {
      final a = Creature(
        id: 0,
        species: Species.squirrel,
        x: 1,
        y: 0,
        home: (0, 0),
      )..px = 0;
      final up = AnimalPose.of(a, 0, time: .0625);
      final down = AnimalPose.of(a, 0, time: .1875);
      expect(up.stride, closeTo(down.stride, 1e-12));
      expect(up.hopPhase, isNot(down.hopPhase));
      expect(AnimalPose.of(a, .8, time: .0625).hopPhase, up.hopPhase);
      expect(AnimalPose.of(a, 0, time: .0625, animate: false).hopPhase, isNull);
      expect(AnimalPose.of(a, 0, time: .0625, swim: true).hopPhase, isNull);
      a.rest = 1;
      expect(AnimalPose.of(a, 0, time: .0625).hopPhase, isNull);
      expect(AnimalBenchFrame.at(.0625).hopPhase, up.hopPhase);
      expect(AnimalBenchFrame.at(8).hopPhase, isNull);
      expect(AnimalBenchFrame.at(12).hopPhase, isNull);
    },
  );

  testWidgets('squirrel bound phase sheet', (t) async {
    final image = await t.runAsync(() async {
      final r = ui.PictureRecorder();
      final c = Canvas(r)..drawColor(const Color(0xffcdd9b0), BlendMode.src);
      final species = [Species.squirrel];
      const phases = [0.0, .09, .18, .36, .52, .70, .86, .95];
      for (var i = 0; i < species.length; i++) {
        for (var view = 0; view < 4; view++) {
          for (var phase = 0; phase < phases.length; phase++) {
            c.save();
            c.translate(80 + phase * 140.0, 100 + (i * 2 + view) * 120.0);
            c.scale(6);
            AnimalSigns.paint(
              c,
              species[i],
              0,
              0,
              view,
              Brightness.light,
              age: 3,
              hopPhase: phases[phase],
            );
            c.restore();
            AnimalSigns.paint(
              c,
              Species.squirrel,
              80 + phase * 140.0,
              116 + view * 120.0,
              view,
              Brightness.light,
              age: 3,
              hopPhase: phases[phase],
            );
          }
        }
      }
      final p = r.endRecording();
      final image = await p.toImage(1120, 480);
      p.dispose();
      return image;
    });
    await expectLater(
      image!,
      matchesGoldenFile('../../../test/goldens/squirrel-gait.png'),
    );
    image.dispose();
  });
}
