@Tags(['macos'])
library;

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/view/animal_extent.dart';
import 'package:saqlume/world/view/person_gait.dart';
import 'package:saqlume/world/view/person_look.dart';
import 'package:saqlume/world/view/person_signs.dart';

void main() {
  testWidgets('people of four climates, directions and ages', (t) async {
    final image = await t.runAsync(() async {
      final r = ui.PictureRecorder();
      final c = Canvas(r)..drawColor(const Color(0xffe8e3d2), BlendMode.src);
      for (var row = 0; row < 4; row++) {
        final preset = [
          Preset.tundra,
          Preset.broadleaf,
          Preset.jungle,
          Preset.desert,
        ][row];
        for (var col = 0; col < 12; col++) {
          final dir = col % 4;
          final child = col >= 8;
          final female = col >= 4 && col < 8;
          final gait = PersonGait(col / 12);
          final frame = gait.at(
            map: Offset.zero,
            ground: Offset.zero,
            seconds: 0,
            dir: dir,
            child: child,
            running: row.isOdd,
          );
          c.save();
          c.translate(40 + col * 64.0, 95 + row * 110.0);
          c.scale(5);
          PersonSigns.paint(
            c,
            0,
            0,
            dir,
            child: child,
            female: female,
            stride: 0,
            brightness: Brightness.light,
            gait: frame,
            look: PersonLook.forPreset(preset, col),
          );
          c.restore();
        }
      }
      final picture = r.endRecording();
      final image = await picture.toImage(800, 450);
      picture.dispose();
      return image;
    });
    await expectLater(
      image!,
      matchesGoldenFile('../../../test/goldens/people-climates.png'),
    );
    image.dispose();
  });

  testWidgets('walking and running cycles share one articulated skeleton', (
    t,
  ) async {
    final image = await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final c = Canvas(recorder)
        ..drawColor(const Color(0xffeee9da), BlendMode.src);
      for (var row = 0; row < 4; row++) {
        final running = row >= 2;
        final skeleton = row.isEven;
        final g = PersonGait();
        final cycle = running ? .78 : .54;
        for (var step = 0; step < 120; step++) {
          final map = Offset(step / 120 * cycle, 0);
          final frame = g.at(
            map: map,
            ground: Offset(map.dx * 12, map.dx * 6),
            seconds: step / 120,
            running: running,
          );
          if (step % 10 != 0) continue;
          c.save();
          c.translate(35 + step / 10 * 66, 115 + row * 145);
          c.scale(6);
          PersonSigns.paint(
            c,
            0,
            0,
            0,
            child: false,
            female: false,
            stride: 0,
            brightness: Brightness.light,
            gait: frame,
            skeleton: skeleton,
            look: PersonLook.forPreset(Preset.jungle, 4),
          );
          c.restore();
        }
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(800, 590);
      picture.dispose();
      return image;
    });
    await expectLater(
      image!,
      matchesGoldenFile('../../../test/goldens/people-cycles.png'),
    );
    image.dispose();
  });

  testWidgets('clothes and grounded poses stay inside person bounds', (
    t,
  ) async {
    await t.runAsync(() async {
      for (final child in [false, true]) {
        final bounds = AnimalExtent.person(child: child);
        for (final preset in [
          Preset.tundra,
          Preset.broadleaf,
          Preset.jungle,
          Preset.desert,
        ]) {
          for (var dir = 0; dir < 4; dir++) {
            final g = PersonGait();
            for (var i = 0; i < 20; i++) {
              final map =
                  const [
                    Offset(1, 0),
                    Offset(0, 1),
                    Offset(-1, 0),
                    Offset(0, -1),
                  ][dir] *
                  (i / 30);
              final frame = g.at(
                map: map,
                ground: Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6),
                seconds: i / 30,
                dir: dir,
                child: child,
                running: true,
              );
              final rec = ui.PictureRecorder();
              final c = Canvas(rec)
                ..translate(60, 100)
                ..scale(5);
              PersonSigns.paint(
                c,
                0,
                0,
                dir,
                child: child,
                female: i.isOdd,
                stride: 0,
                brightness: Brightness.light,
                look: PersonLook.forPreset(preset, i),
                gait: frame,
              );
              final p = rec.endRecording();
              final image = await p.toImage(120, 130);
              p.dispose();
              final data = (await image.toByteData())!;
              image.dispose();
              for (var y = 0; y < 130; y++) {
                for (var x = 0; x < 120; x++) {
                  if (data.getUint8((y * 120 + x) * 4 + 3) > 0) {
                    expect(
                      bounds
                          .inflate(.3)
                          .contains(Offset((x - 60) / 5, (y - 100) / 5)),
                      isTrue,
                      reason: '$preset $child $dir frame $i at $x,$y / $bounds',
                    );
                  }
                }
              }
            }
          }
        }
      }
    });
  });
}
