import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_models.dart';
import 'package:saqlume/world/view/animal_pose.dart';

Future<Uint8List> pixels(
  Species s, {
  double stride = 0,
  bool swim = false,
  double fall = 0,
  double age = 3,
}) async {
  final r = ui.PictureRecorder();
  final c = Canvas(r)
    ..translate(128, 160)
    ..scale(8);
  AnimalModels.draw(
    c,
    s,
    0,
    0,
    0,
    age: age,
    fall: fall,
    swim: swim,
    grazing: 0,
    stride: stride,
    tint: Color.new,
  );
  final p = r.endRecording();
  final i = await p.toImage(256, 256);
  final d = (await i.toByteData())!.buffer.asUint8List();
  i.dispose();
  p.dispose();
  return d;
}

int bottom(Uint8List p) {
  for (var y = 255; y >= 0; y--) {
    for (var x = 0; x < 256; x++) {
      if (p[(y * 256 + x) * 4 + 3] > 127) return y;
    }
  }
  return -1;
}

void main() {
  const hoppers = [
    Species.brownHare,
    Species.mountainHare,
    Species.tolaiHare,
    Species.capeHare,
    Species.rabbit,
    Species.squirrel,
  ];
  testWidgets('hares, rabbit and squirrel leave the ground together', (
    t,
  ) async {
    await t.runAsync(() async {
      for (final s in hoppers) {
        for (final age in [.5, 3.0]) {
          final rest = await pixels(s, age: age),
              flight = await pixels(s, stride: 1, age: age);
          expect(
            bottom(flight),
            lessThan(bottom(rest) - 2),
            reason: '$s age $age',
          );
        }
      }
    });
  });
  testWidgets('water, falling and fast playback suppress hops', (t) async {
    await t.runAsync(() async {
      for (final s in hoppers) {
        for (final (swim, fall) in [(true, 0.0), (false, 3.0), (true, 3.0)]) {
          expect(
            await pixels(s, stride: 1, swim: swim, fall: fall),
            orderedEquals(await pixels(s, swim: swim, fall: fall)),
            reason: '$s $swim $fall',
          );
        }
        final a = Creature(id: 1, species: s, x: 3, y: 3, home: (3, 3))..px = 2;
        final pose = AnimalPose.of(a, .5, animate: false, time: .125);
        expect(
          await pixels(s, stride: pose.stride),
          orderedEquals(await pixels(s)),
        );
      }
    });
  });
}
