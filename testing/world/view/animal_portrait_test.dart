@Tags(['macos'])
library;

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_portrait.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'every $brightness portrait fills its tile without painting outside it',
      (t) async {
        await t.runAsync(() async {
          for (final species in Species.values) {
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder)..translate(4, 4);
            AnimalPortrait(
              species,
              brightness,
            ).paint(canvas, const Size(36, 26));
            final picture = recorder.endRecording();
            final image = await picture.toImage(44, 34);
            final data = (await image.toByteData())!.buffer.asUint8List();
            var left = 44, right = -1, top = 34, bottom = -1;
            for (var y = 0; y < 34; y++) {
              for (var x = 0; x < 44; x++) {
                final i = (y * 44 + x) * 4;
                if (x < 4 || x >= 40 || y < 5 || y >= 29) {
                  expect(
                    data[i + 3],
                    0,
                    reason: '${species.name} outside tile ($x,$y)',
                  );
                }
                // The interior is opaque grass; different colours belong to the animal.
                if (x >= 6 &&
                    x < 38 &&
                    y >= 7 &&
                    y < 27 &&
                    data[i + 3] == 255 &&
                    (data[i] - 205).abs() +
                            (data[i + 1] - 217).abs() +
                            (data[i + 2] - 176).abs() >
                        15) {
                  if (x < left) left = x;
                  if (x > right) right = x;
                  if (y < top) top = y;
                  if (y > bottom) bottom = y;
                }
              }
            }
            expect(
              right - left + 1 >= 29 || bottom - top + 1 >= 18,
              isTrue,
              reason:
                  '${species.name} should fill the available width or height: '
                  '${right - left + 1} × ${bottom - top + 1}',
            );
            image.dispose();
            picture.dispose();
          }
        });
      },
    );
  }
  testWidgets('population portrait sheet', (t) async {
    final image = await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var theme = 0; theme < 2; theme++) {
        final brightness = Brightness.values[theme];
        canvas.drawRect(
          Rect.fromLTWH(theme * 432.0, 0, 432, 520),
          Paint()
            ..color = brightness == Brightness.dark
                ? const Color(0xff242424)
                : const Color(0xffeeeeee),
        );
        for (var i = 0; i < Species.values.length; i++) {
          canvas.save();
          canvas.translate(theme * 432.0 + (i % 6) * 72, (i ~/ 6) * 52.0);
          canvas.scale(2);
          AnimalPortrait(
            Species.values[i],
            brightness,
          ).paint(canvas, const Size(36, 26));
          canvas.restore();
        }
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(864, 520);
      picture.dispose();
      return image;
    });
    await expectLater(
      image!,
      matchesGoldenFile('../../../test/goldens/animal-portraits.png'),
    );
    image.dispose();
  });
}
