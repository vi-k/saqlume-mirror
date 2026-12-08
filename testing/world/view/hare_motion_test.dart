@Tags(['macos'])
library;

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_bench_frame.dart';
import 'package:saqlume/world/view/animal_extent.dart';
import 'package:saqlume/world/view/animal_pose.dart';
import 'package:saqlume/world/view/animal_signs.dart';
import 'package:saqlume/world/view/hare_motion.dart';

void main() {
  test('support transfers from hind feet to fore feet and back', () {
    expect(HareMotion.at(.18).hindLift, 0);
    expect(HareMotion.at(.18).foreLift, greaterThan(0));
    expect(HareMotion.at(.36).hindLift, greaterThan(0));
    expect(HareMotion.at(.36).foreLift, greaterThan(0));
    expect(HareMotion.at(.52).foreLift, 0);
    expect(HareMotion.at(.52).hindLift, greaterThan(0));
    expect(
      HareMotion.at(.70).hindReach,
      greaterThan(HareMotion.at(.18).hindReach),
    );
    expect(HareMotion.at(.86).hindLift, 0);
    expect(HareMotion.at(.86).foreLift, greaterThan(0));
    expect(HareMotion.at(0).lift, HareMotion.at(1).lift);
    expect(HareMotion.at(0).stretch, HareMotion.at(1).stretch);
  });

  test(
    'full phase distinguishes equal sine poses and freezes with world time',
    () {
      final a = Creature(
        id: 0,
        species: Species.brownHare,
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

  testWidgets('hare half-bound phase sheet', (t) async {
    final image = await t.runAsync(() async {
      final r = ui.PictureRecorder();
      final c = Canvas(r)..drawColor(const Color(0xffcdd9b0), BlendMode.src);
      final species = Species.values.where(HareMotion.supports).toList();
      const phases = [0.0, .09, .18, .36, .52, .70, .86, .95];
      for (var i = 0; i < species.length; i++) {
        for (var view = 0; view < 2; view++) {
          for (var phase = 0; phase < phases.length; phase++) {
            c.save();
            c.translate(55 + phase * 120.0, 100 + (i * 2 + view) * 120.0);
            c.scale(6);
            AnimalSigns.paint(
              c,
              species[i],
              0,
              0,
              view == 0 ? 0 : 3,
              Brightness.light,
              age: 3,
              hopPhase: phases[phase],
            );
            c.restore();
          }
        }
      }
      final p = r.endRecording();
      final image = await p.toImage(960, 1200);
      p.dispose();
      return image;
    });
    await expectLater(image!, matchesGoldenFile('../../../test/goldens/hare-gait.png'));
    image.dispose();
  });

  testWidgets('all phases stay in culling bounds', (t) async {
    await t.runAsync(() async {
      for (final s in Species.values.where(
        (s) => HareMotion.supports(s) || s == Species.squirrel,
      )) {
        for (final age in [.5, 3.0]) {
          final extent = AnimalExtent.of(s, young: age < 1);
          for (var dir = 0; dir < 4; dir++) {
            for (var frame = 0; frame < 16; frame++) {
              final phase = frame / 16;
              final r = ui.PictureRecorder();
              final c = Canvas(r)
                ..translate(128, 192)
                ..scale(6);
              AnimalSigns.paint(
                c,
                s,
                0,
                0,
                dir,
                Brightness.light,
                age: age,
                hopPhase: phase,
              );
              final p = r.endRecording();
              final image = await p.toImage(256, 256);
              final pixels = (await image.toByteData())!.buffer.asUint8List();
              for (var y = 0; y < 256; y++) {
                for (var x = 0; x < 256; x++) {
                  if (pixels[(y * 256 + x) * 4 + 3] < 128) continue;
                  expect(
                    extent
                        .inflate(.2)
                        .contains(Offset((x - 128) / 6, (y - 192) / 6)),
                    isTrue,
                    reason: '$s age=$age dir=$dir phase=$phase ($x,$y) $extent',
                  );
                }
              }
              image.dispose();
              p.dispose();
            }
          }
        }
      }
    });
  });
}
