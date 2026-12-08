import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_extent.dart';
import 'package:saqlume/world/view/animal_signs.dart';

/// Pixels to a unit of the land, and where the feet stand in the picture.
const _k = 6.0;
const _size = 288;
const _feet = Offset(144, 240);

/// The ink of [species], [young] or not, facing [dir], in every pose at
/// once, as a rectangle in the land's units about its feet; null if none.
Future<Rect?> _ink(Species species, bool young, int dir) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..translate(_feet.dx, _feet.dy)
    ..scale(_k);
  void paint({
    double grazing = 0,
    double stride = 0,
    bool swim = false,
    double? mousing,
  }) => AnimalSigns.paint(
    canvas,
    species,
    0,
    0,
    dir,
    Brightness.light,
    age: young ? 0.5 : 3,
    grazing: grazing,
    stride: stride,
    swim: swim,
    mousing: mousing,
  );
  for (var g = 0; g <= 10; g++) {
    for (var st = -4; st <= 4; st++) {
      paint(grazing: g / 10, stride: st / 4);
    }
  }
  if (species == Species.fox) {
    for (var phase = 0; phase <= 100; phase++) {
      paint(mousing: phase / 100);
    }
  }
  paint(swim: true);
  final picture = recorder.endRecording();
  final image = await picture.toImage(_size, _size);
  final bytes = (await image.toByteData())!.buffer.asUint8List();
  image.dispose();
  picture.dispose();
  var l = _size, t = _size, r = -1, b = -1;
  for (var y = 0; y < _size; y++) {
    for (var x = 0; x < _size; x++) {
      if (bytes[(y * _size + x) * 4 + 3] == 0) continue;
      if (x < l) l = x;
      if (x > r) r = x;
      if (y < t) t = y;
      if (y > b) b = y;
    }
  }
  if (r < 0) return null;
  // The picture must hold the whole animal, or the test proves nothing.
  expect(l > 0 && t > 0 && r < _size - 1 && b < _size - 1, isTrue);
  return Rect.fromLTRB(
    (l - _feet.dx) / _k,
    (t - _feet.dy) / _k,
    (r + 1 - _feet.dx) / _k,
    (b + 1 - _feet.dy) / _k,
  );
}

void main() {
  testWidgets('every animal is drawn within its extent, in every pose', (
    t,
  ) async {
    await t.runAsync(() async {
      for (final species in Species.values) {
        for (final young in const [false, true]) {
          final extent = AnimalExtent.of(species, young: young);
          for (var dir = 0; dir < 4; dir++) {
            final ink = await _ink(species, young, dir);
            expect(ink, isNotNull, reason: species.name);
            expect(
              extent.expandToInclude(ink!),
              extent,
              reason: '${species.name}${young ? ' young' : ''} facing $dir',
            );
          }
        }
      }
    });
  });

  test('an extent is never wider or taller than the whole box', () {
    // A swimmer's body may sink a little lower than the whole box reaches:
    // the extent holds it, only its size is bounded.
    for (final species in Species.values) {
      for (final young in const [false, true]) {
        final extent = AnimalExtent.of(species, young: young);
        expect(
          extent.width,
          lessThanOrEqualTo(AnimalExtent.whole.width),
          reason: species.name,
        );
        expect(
          extent.height,
          lessThanOrEqualTo(AnimalExtent.whole.height),
          reason: species.name,
        );
      }
    }
  });

  test('a small animal has a small extent', () {
    for (final species in const [Species.brownHare, Species.squirrel]) {
      final extent = AnimalExtent.of(species, young: false);
      expect(extent.width, lessThan(18), reason: species.name);
      expect(extent.height, lessThan(16), reason: species.name);
    }
  });
}
