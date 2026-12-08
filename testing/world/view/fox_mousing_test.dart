@Tags(['macos'])
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_bench_frame.dart';
import 'package:saqlume/world/view/animal_signs.dart';
import 'package:saqlume/world/view/fox_mousing.dart';

void main() {
  test(
    'mousing leaves support, lands forefeet first and eats only afterwards',
    () {
      final crouch = FoxMousing.at(.30);
      expect(crouch.lift, lessThan(0));
      expect(crouch.foreLift, 0);
      expect(crouch.hindLift, 0);
      for (final phase in [.38, .45]) {
        final flight = FoxMousing.at(phase);
        expect(flight.lift, greaterThan(0));
        expect(flight.foreLift, greaterThan(0));
        expect(flight.hindLift, greaterThan(0));
        expect(flight.meal, 0);
      }
      final landing = FoxMousing.at(.53);
      expect(landing.foreLift, 0);
      expect(landing.hindLift, greaterThan(0));
      expect(FoxMousing.at(.75).meal, 1);
      for (final phase in [0.0, 1.0]) {
        final still = FoxMousing.at(phase);
        expect(
          (still.lift, still.pitch, still.foreLift, still.hindLift, still.meal),
          (0, 0, 0, 0, 0),
        );
      }
    },
  );

  test('a planted paw stays on the same ground through crouch and landing', () {
    for (final phase in [.26, .30, .53, .55, .58]) {
      final motion = FoxMousing.at(phase);
      final foot = motion.toBody(2.2, 0);
      final x =
          foot.dx * math.cos(motion.pitch) - foot.dy * math.sin(motion.pitch);
      final y =
          foot.dx * math.sin(motion.pitch) +
          foot.dy * math.cos(motion.pitch) -
          motion.lift;
      expect(x, closeTo(2.2, 1e-10));
      expect(y, closeTo(0, 1e-10));
    }
  });

  test('the bench exposes mousing only during its feeding phase', () {
    expect(AnimalBenchFrame.at(2).mousing, isNull);
    expect(AnimalBenchFrame.at(9).mousing, isNull);
    expect(AnimalBenchFrame.at(10).mousing, 0);
    expect(AnimalBenchFrame.at(12).mousing, .5);
  });

  testWidgets('fox mousing phase sheet', (t) async {
    final image = await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..drawColor(const Color(0xffcdd9b0), BlendMode.src);
      const phases = [
        0.0,
        .12,
        .24,
        .30,
        .34,
        .38,
        .45,
        .53,
        .60,
        .74,
        .88,
        1.0,
      ];
      for (var row = 0; row < 8; row++) {
        for (var col = 0; col < phases.length; col++) {
          canvas.save();
          canvas.translate(48 + col * 96.0, 85 + row * 100.0);
          canvas.scale(7);
          AnimalSigns.paint(
            canvas,
            Species.fox,
            0,
            0,
            row % 4,
            Brightness.light,
            age: row < 4 ? 3 : .5,
            mousing: phases[col],
          );
          canvas.restore();
        }
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(1152, 800);
      picture.dispose();
      return image;
    });
    await expectLater(
      image!,
      matchesGoldenFile('../../../test/goldens/fox-mousing.png'),
    );
    image.dispose();
  });
}
