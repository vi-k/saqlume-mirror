import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_models.dart';
import 'package:saqlume/world/view/plains_models.dart';
import 'package:saqlume/world/view/ungulate_models.dart';

const _size = 320;

Future<Uint8List> _render(
  Species species,
  int dir,
  double age,
  double grazing, {
  bool swim = false,
  double fall = 0,
  double stride = 0,
}) async {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)
    ..translate(160, 250)
    ..scale(8.0);
  final draw = PlainsModels.supports(species)
      ? PlainsModels.draw
      : UngulateModels.supports(species)
      ? UngulateModels.draw
      : AnimalModels.draw;
  draw(
    canvas,
    species,
    0,
    0,
    dir,
    age: age,
    fall: fall,
    swim: swim,
    grazing: grazing,
    stride: stride,
    tint: (argb) => Color(argb),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(_size, _size);
  final bytes = (await image.toByteData())!.buffer.asUint8List();
  image.dispose();
  picture.dispose();
  return bytes;
}

// Flood-fill actual ink: a detached head is a substantial second island.
// Tiny antialiased horn tips are allowed, but not a head or neck fragment.
List<int> _islands(Uint8List bytes) {
  final seen = Uint8List(_size * _size);
  final areas = <int>[];
  for (var start = 0; start < seen.length; start++) {
    if (seen[start] != 0 || bytes[start * 4 + 3] < 64) continue;
    final queue = <int>[start];
    seen[start] = 1;
    for (var i = 0; i < queue.length; i++) {
      final pixel = queue[i];
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final x = pixel % _size + dx;
          final y = pixel ~/ _size + dy;
          if (x < 0 || x >= _size || y < 0 || y >= _size) continue;
          final next = y * _size + x;
          if (seen[next] != 0 || bytes[next * 4 + 3] < 64) continue;
          seen[next] = 1;
          queue.add(next);
        }
      }
    }
    areas.add(queue.length);
  }
  areas.sort((a, b) => b.compareTo(a));
  return areas;
}

void main() {
  final species = Species.values.where(
    (s) =>
        PlainsModels.supports(s) ||
        UngulateModels.supports(s) ||
        [Species.redDeer, Species.wildHorse, Species.roeDeer].contains(s),
  );
  testWidgets('feeding keeps head and shoulder in one substantial ink island', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (final animal in species) {
        for (var dir = 0; dir < 4; dir++) {
          for (final age in [0.5, 3.0]) {
            for (final grazing in [0.0, .25, .5, .75, .94, 1.0]) {
              final islands = _islands(
                await _render(animal, dir, age, grazing),
              );
              expect(islands, isNotEmpty);
              if (islands.length > 1) {
                expect(
                  islands[1],
                  lessThan(islands.first * .025),
                  reason:
                      '${animal.name} dir=$dir age=$age grazing=$grazing islands=$islands',
                );
              }
            }
          }
        }
      }
    });
  });
  testWidgets('water and falling suppress feeding and walking', (tester) async {
    await tester.runAsync(() async {
      for (final animal in species) {
        for (final swim in [false, true]) {
          final fall = swim ? 0.0 : 4.0;
          expect(
            await _render(animal, 0, 3, 1, swim: swim, fall: fall, stride: 1),
            await _render(animal, 0, 3, 0, swim: swim, fall: fall),
            reason: animal.name,
          );
        }
      }
    });
  });
}
