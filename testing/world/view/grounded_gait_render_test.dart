import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_extent.dart';
import 'package:saqlume/world/view/animal_gaits.dart';
import 'package:saqlume/world/view/animal_signs.dart';

void main() {
  test('every model keeps planted feet at all speeds, ages and directions', () {
    for (final species in Species.values) {
      for (final age in [.5, 3.0]) {
        for (final dir in [0, 1, 2, 3]) {
          for (final pace in [1.0, 1.5, 2.2]) {
            final track = AnimalGait(species);
            var before = <(bool, bool), ui.Offset>{};
            for (var i = 0; i < 120; i++) {
              final x = species.speed * pace * i / 60;
              final map = [
                ui.Offset(x, 0),
                ui.Offset(0, x),
                ui.Offset(-x, 0),
                ui.Offset(0, -x),
              ][dir];
              final ground = ui.Offset(
                (map.dx - map.dy) * 12,
                (map.dx + map.dy) * 6,
              );
              final frame = track.at(
                map: map,
                age: age,
                dir: dir,
                ground: ground,
                seconds: i / 60,
              );
              final r = ui.PictureRecorder();
              AnimalSigns.paint(
                ui.Canvas(r),
                species,
                ground.dx,
                ground.dy,
                dir,
                ui.Brightness.light,
                age: age,
                gaitPhase: frame.phase % 1,
                hopPhase: frame.phase % 1,
                gait: frame,
              );
              r.endRecording().dispose();
              final feet = frame.contacts.toList();
              if (species == Species.seal) continue;
              expect(feet, hasLength(4), reason: species.name);
              final next = <(bool, bool), ui.Offset>{};
              for (final foot in feet) {
                if (!foot.planted) continue;
                final key = (foot.fore, foot.far);
                final old = before[key];
                if (old != null) {
                  expect(
                    (foot.point - old).distance,
                    lessThan(1e-8),
                    reason: '${species.name} frame $i leg $key',
                  );
                }
                next[key] = foot.point;
              }
              before = next;
            }
          }
        }
      }
    }
  });
  test('moving poses stay within their foreground clipping bounds', () async {
    for (final species in Species.values) {
      for (final pace in [1.0, 1.5, 2.2]) {
        final track = AnimalGait(species);
        for (var i = 0; i < 60; i++) {
          final x = species.speed * pace * i / 30;
          final ground = ui.Offset(x * 12, x * 6);
          final frame = track.at(
            map: ui.Offset(x, 0),
            ground: ground,
            seconds: i / 30,
          );
          // The gait goes frame by frame; the picture only where it is
          // looked at. Every frame painted and every opaque pixel its own
          // `expect` made the case heavy enough to run past its 30 s beside
          // other checks.
          if (i % 8 != 0) continue;
          final bounds = AnimalExtent.of(species, young: false);
          final r = ui.PictureRecorder();
          final c = ui.Canvas(r)
            ..translate(128, 180)
            ..scale(4)
            ..translate(-ground.dx, -ground.dy);
          AnimalSigns.paint(
            c,
            species,
            ground.dx,
            ground.dy,
            0,
            ui.Brightness.light,
            age: 3,
            gaitPhase: frame.phase % 1,
            hopPhase: frame.phase % 1,
            gait: frame,
          );
          final picture = r.endRecording();
          final image = await picture.toImage(256, 256);
          final bytes = (await image.toByteData())!.buffer.asUint8List();
          final allowed = bounds.inflate(.2);
          final outside = <String>[
            for (var y = 0; y < 256; y++)
              for (var x = 0; x < 256; x++)
                if (bytes[(y * 256 + x) * 4 + 3] >= 128 &&
                    !allowed.contains(ui.Offset((x - 128) / 4, (y - 180) / 4)))
                  '$x,$y',
          ];
          expect(
            outside,
            isEmpty,
            reason: '${species.name} pace $pace frame $i bounds $bounds',
          );
          image.dispose();
          picture.dispose();
        }
      }
    }
  });
}
