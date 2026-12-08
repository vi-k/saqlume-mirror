@Tags(['macos'])
library;

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/view/person_gait.dart';
import 'package:saqlume/world/view/person_look.dart';
import 'package:saqlume/world/view/person_signs.dart';

void main() {
  testWidgets(
    'captured movement drives the same skeleton and climate clothing',
    (t) async {
      final image = await t.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)
          ..drawColor(const Color(0xffeee9da), BlendMode.src);
        for (var row = 0; row < 5; row++) {
          for (var col = 0; col < 12; col++) {
            final gait = PersonGait.captured(col / 12);
            final dir = row == 4 ? col % 4 : 0;
            final frame = gait.at(
              map: Offset.zero,
              ground: Offset.zero,
              seconds: col / 4,
              moving: row != 4,
              running: row == 2 || row == 3,
              dir: dir,
              child: row == 3,
            );
            canvas.save();
            canvas.translate(35 + col * 68.0, 115 + row * 135.0);
            canvas.scale(6);
            PersonSigns.paint(
              canvas,
              0,
              0,
              dir,
              child: row == 3,
              female: col.isOdd,
              stride: 0,
              brightness: Brightness.light,
              gait: frame,
              skeleton: row == 0,
              look: PersonLook.forPreset(
                [
                  Preset.tundra,
                  Preset.broadleaf,
                  Preset.jungle,
                  Preset.desert,
                ][col % 4],
                col,
              ),
            );
            canvas.restore();
          }
        }
        final picture = recorder.endRecording();
        final image = await picture.toImage(830, 680);
        picture.dispose();
        return image;
      });
      await expectLater(
        image!,
        matchesGoldenFile('../../../test/goldens/people-captured.png'),
      );
      image.dispose();
    },
  );
}
