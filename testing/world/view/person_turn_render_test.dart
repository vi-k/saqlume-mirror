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
  testWidgets('captured quarter and half turns step through distinct poses', (
    t,
  ) async {
    final image = await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..drawColor(const Color(0xffeee9da), BlendMode.src);
      for (var row = 0; row < 8; row++) {
        final group = row ~/ 2;
        final dir = [1, 3, 2, 2][group];
        final child = group == 3;
        for (var col = 0; col < 8; col++) {
          final gait = PersonGait.captured();
          var frame = gait.at(
            map: Offset.zero,
            ground: Offset.zero,
            seconds: 0,
            moving: false,
            child: child,
          );
          for (var i = 1; i <= col * 16; i++) {
            frame = gait.at(
              map: Offset.zero,
              ground: Offset.zero,
              seconds: i / 60,
              moving: false,
              child: child,
              dir: dir,
            );
          }
          canvas.save();
          canvas.translate(45 + col * 100.0, 110 + row * 120.0);
          canvas.scale(6);
          canvas.drawLine(
            const Offset(-5, 0),
            const Offset(5, 0),
            Paint()
              ..color = const Color(0xffa0a095)
              ..strokeWidth = .1,
          );
          PersonSigns.paint(
            canvas,
            0,
            0,
            dir,
            child: child,
            female: false,
            stride: 0,
            brightness: Brightness.light,
            gait: frame,
            skeleton: row.isEven,
            look: PersonLook.forPreset(Preset.broadleaf, 3),
          );
          canvas.restore();
        }
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(800, 970);
      picture.dispose();
      return image;
    });
    await expectLater(
      image!,
      matchesGoldenFile('../../../test/goldens/people-turns.png'),
    );
    image.dispose();
  });
}
