@Tags(['macos'])
library;

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_signs.dart';

void main() {
  testWidgets('polar bear neck stays joined through feeding and walking', (
    t,
  ) async {
    final image = await t.runAsync(() async {
      final r = ui.PictureRecorder();
      final c = Canvas(r)..drawColor(const Color(0xffcdd9b0), BlendMode.src);
      for (var dir = 0; dir < 4; dir++) {
        for (var pose = 0; pose < 6; pose++) {
          c.save();
          c.translate(120 + pose * 230.0, 130 + dir * 160.0);
          c.scale(9);
          AnimalSigns.paint(
            c,
            Species.polarBear,
            0,
            0,
            dir,
            Brightness.light,
            age: 3,
            grazing: pose < 5 ? pose / 4 : 0,
            gaitPhase: pose == 5 ? .875 : null,
          );
          c.restore();
        }
      }
      final p = r.endRecording();
      final image = await p.toImage(1380, 640);
      p.dispose();
      return image;
    });
    await expectLater(
      image!,
      matchesGoldenFile('../../../test/goldens/polar-bear-neck.png'),
    );
    image.dispose();
  });
}
