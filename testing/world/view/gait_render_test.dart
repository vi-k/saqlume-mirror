@Tags(['macos'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_extent.dart';
import 'package:saqlume/world/view/animal_signs.dart';

void main() {
  setUpAll(() async {
    var dir = File(Platform.resolvedExecutable).parent;
    File? font;
    while (dir.path != dir.parent.path) {
      final candidate = File('${dir.path}/material_fonts/Roboto-Regular.ttf');
      if (candidate.existsSync()) {
        font = candidate;
        break;
      }
      dir = dir.parent;
    }
    if (font == null) throw StateError('Flutter SDK Material fonts not found');
    final bytes = font.readAsBytesSync();
    await (FontLoader(
      'GaitLabels',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });
  for (var group = 0; group < 10; group++) {
    testWidgets('walking phase sheet $group', (t) async {
      final image = await t.runAsync(() async {
        final r = ui.PictureRecorder();
        final c = Canvas(r)..drawColor(const Color(0xffcdd9b0), BlendMode.src);
        for (var row = 0; row < 6; row++) {
          final species = Species.values[group * 6 + row];
          for (var view = 0; view < 2; view++) {
            final y = 125 + (row * 2 + view) * 145.0;
            final label = TextPainter(
              text: TextSpan(
                text: species.name,
                style: const TextStyle(
                  fontFamily: 'GaitLabels',
                  color: Color(0xff26351e),
                  fontSize: 12,
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            label.paint(c, Offset(6, y - 45));
            label.dispose();
            for (var frame = 0; frame < 8; frame++) {
              final x = 195 + frame * 155.0;
              final phase = frame / 8;
              c.save();
              c.translate(x, y);
              c.scale(4);
              AnimalSigns.paint(
                c,
                species,
                0,
                0,
                view == 0 ? 0 : 3,
                Brightness.light,
                age: 3,
                gaitPhase: phase,
                hopPhase: phase,
              );
              c.restore();
              AnimalSigns.paint(
                c,
                species,
                x,
                y + 15,
                view == 0 ? 0 : 3,
                Brightness.light,
                age: 3,
                gaitPhase: phase,
                hopPhase: phase,
              );
            }
          }
        }
        final p = r.endRecording();
        final image = await p.toImage(1390, 1740);
        p.dispose();
        return image;
      });
      await expectLater(
        image!,
        matchesGoldenFile('../../../test/goldens/animal-gaits-$group.png'),
      );
      image.dispose();
    });
  }

  testWidgets('all phases stay in culling bounds', (t) async {
    await t.runAsync(() async {
      for (final s in Species.values) {
        for (final age in [.5, 3.0]) {
          final extent = AnimalExtent.of(s, young: age < 1);
          for (var dir = 0; dir < 4; dir++) {
            for (var frame = 0; frame < 8; frame++) {
              final phase = frame / 8;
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
                gaitPhase: phase,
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
