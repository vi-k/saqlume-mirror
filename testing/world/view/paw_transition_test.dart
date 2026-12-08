import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_signs.dart';

Future<Uint8List> _pose(Species species, double feeding, int dir) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..translate(192, 224)
    ..scale(16);
  AnimalSigns.paint(
    canvas,
    species,
    0,
    0,
    dir,
    ui.Brightness.light,
    age: 3,
    grazing: feeding,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(384, 256);
  picture.dispose();
  final bytes = (await image.toByteData())!.buffer.asUint8List();
  image.dispose();
  return bytes;
}

void main() {
  // The far hands cross their elbows at the first two thresholds; the
  // monkey's near hand crosses at the third. Exercise the actual renderer.
  for (final (species, threshold) in [
    (Species.marmot, .9 / (.35 * 2.7)),
    (Species.monkey, .8 / (.35 * 5.5)),
    (Species.monkey, 1.4 / (.35 * 5.9)),
  ]) {
    for (final dir in [0, 1, 2, 3]) {
      test(
        '${species.name} hand crosses elbow continuously at $threshold dir $dir',
        () async {
          final before = await _pose(species, threshold - 1e-7, dir);
          final after = await _pose(species, threshold + 1e-7, dir);
          var changedCoverage = 0;
          for (var i = 3; i < before.length; i += 4) {
            changedCoverage += (before[i] - after[i]).abs();
          }
          // Float32 edge rasterization still changes tiny fractions of a
          // pixel. The smaller, mostly hidden marmot hand has a tighter budget.
          // The old contour jumps by 0.63–1.16 pixels for the marmot and
          // 66–78 pixels for the monkey at this same 16x magnification.
          expect(
            changedCoverage / 255,
            lessThan(species == Species.marmot ? .5 : 2),
          );
        },
      );
    }
  }
}
