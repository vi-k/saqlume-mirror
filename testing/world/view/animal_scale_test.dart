@Tags(['macos'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_signs.dart';

const _groups = <String, List<Species>>{
  'predators': [
    Species.wolf,
    Species.lynx,
    Species.fox,
    Species.arcticFox,
    Species.corsac,
    Species.fennec,
    Species.jackal,
    Species.hyena,
    Species.wolverine,
    Species.sable,
    Species.tiger,
    Species.lion,
    Species.leopard,
    Species.snowLeopard,
    Species.cheetah,
    Species.brownBear,
    Species.polarBear,
    Species.slothBear,
  ],
  'ungulates': [
    Species.moose,
    Species.redDeer,
    Species.reindeer,
    Species.fallowDeer,
    Species.roeDeer,
    Species.sambar,
    Species.wildHorse,
    Species.wildAss,
    Species.zebra,
    Species.camel,
    Species.bison,
    Species.aurochs,
    Species.buffalo,
    Species.yak,
    Species.muskOx,
    Species.antelope,
    Species.gazelle,
    Species.saiga,
    Species.argali,
    Species.mouflon,
    Species.ibex,
    Species.boar,
    Species.warthog,
    Species.tapir,
  ],
  'largest': [
    Species.elephant,
    Species.rhinoceros,
    Species.hippopotamus,
    Species.giraffe,
    Species.camel,
    Species.moose,
  ],
  'small-water': [
    Species.brownHare,
    Species.mountainHare,
    Species.tolaiHare,
    Species.capeHare,
    Species.rabbit,
    Species.squirrel,
    Species.beaver,
    Species.marmot,
    Species.monkey,
    Species.seal,
    Species.walrus,
    Species.otter,
    Species.crocodile,
    Species.monitorLizard,
    Species.fox,
    Species.wolf,
  ],
};

Future<({Rect box, int ink})> _measure(Species species) async {
  const size = 256, scale = 6.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..translate(128, 220)
    ..scale(scale);
  AnimalSigns.paint(canvas, species, 0, 0, 0, Brightness.light, age: 3);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final bytes = (await image.toByteData())!.buffer.asUint8List();
  image.dispose();
  picture.dispose();
  var left = size, top = size, right = -1, bottom = -1, ink = 0;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      if (bytes[(y * size + x) * 4 + 3] == 0) continue;
      ink++;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
    }
  }
  expect(
    left > 0 && top > 0 && right < size - 1 && bottom < size - 1,
    isTrue,
    reason: '${species.name} must fit the measuring canvas',
  );
  return (
    box: Rect.fromLTRB(
      left / scale,
      top / scale,
      (right + 1) / scale,
      (bottom + 1) / scale,
    ),
    ink: ink,
  );
}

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
    await (FontLoader('SizeLabels')
          ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync()))))
        .load();
  });

  test('the comparison sheets cover every species', () {
    expect(_groups.values.expand((g) => g).toSet(), Species.values.toSet());
  });

  testWidgets('relative sizes use the drawn animals, not just scale factors', (
    t,
  ) async {
    await t.runAsync(() async {
      final sizes = <Species, ({Rect box, int ink})>{};
      for (final s in Species.values) {
        sizes[s] = await _measure(s);
        final z = sizes[s]!;
        // Kept in the test log so the calibration can be checked numerically.
        debugPrint(
          'SIZE ${s.name} ${z.box.width.toStringAsFixed(2)} '
          '${z.box.height.toStringAsFixed(2)} ${z.ink}',
        );
      }
      double width(Species s) => sizes[s]!.box.width;
      double height(Species s) => sizes[s]!.box.height;
      int ink(Species s) => sizes[s]!.ink;
      expect(width(Species.lynx), lessThan(width(Species.wolf) * .9));
      expect(height(Species.lynx), lessThan(height(Species.wolf) * .9));
      expect(ink(Species.fox), lessThan(ink(Species.wolf) * .8));
      expect(ink(Species.fennec), lessThan(ink(Species.fox) * .7));
      expect(ink(Species.corsac), lessThan(ink(Species.fox)));
      expect(ink(Species.wolverine), lessThan(ink(Species.wolf)));
      expect(ink(Species.elephant), greaterThan(ink(Species.brownBear) * 2));
      expect(
        ink(Species.rhinoceros),
        greaterThan(ink(Species.brownBear) * 1.5),
      );
      expect(
        ink(Species.hippopotamus),
        greaterThan(ink(Species.brownBear) * 1.5),
      );
      for (final s in Species.values.where((s) => s != Species.giraffe)) {
        expect(height(Species.giraffe), greaterThan(height(s)), reason: s.name);
      }
      expect(height(Species.moose), greaterThan(height(Species.redDeer)));
      expect(ink(Species.roeDeer), lessThan(ink(Species.redDeer) * .7));
      expect(ink(Species.muskOx), lessThan(ink(Species.bison)));
      expect(ink(Species.mouflon), lessThan(ink(Species.argali)));
      expect(ink(Species.walrus), greaterThan(ink(Species.seal) * 1.5));
      expect(
        width(Species.monitorLizard),
        lessThan(width(Species.crocodile) * .7),
      );
      for (final s in [
        Species.brownHare,
        Species.mountainHare,
        Species.tolaiHare,
        Species.capeHare,
        Species.rabbit,
      ]) {
        // Ears add height without making a hare's body large.
        expect(width(s), lessThan(width(Species.wolf) * .6), reason: s.name);
        expect(ink(s), lessThan(ink(Species.wolf) * .7), reason: s.name);
      }
    });
  });

  for (final MapEntry(key: group, value: species) in _groups.entries) {
    testWidgets('animal sizes $group share one ground scale', (t) async {
      final image = await t.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)
          ..drawColor(const Color(0xffcdd9b0), BlendMode.src);
        final words = lookupAppLocalizations(const Locale('ru'));
        for (var i = 0; i < species.length; i++) {
          final x = (i % 6) * 190.0, y = (i ~/ 6) * 220.0;
          canvas.drawLine(
            Offset(x + 10, y + 184),
            Offset(x + 180, y + 184),
            Paint()
              ..color = const Color(0xffa3b18b)
              ..strokeWidth = 1,
          );
          canvas.save();
          canvas.translate(x + 95, y + 184);
          canvas.scale(5);
          AnimalSigns.paint(
            canvas,
            species[i],
            0,
            0,
            0,
            Brightness.light,
            age: 3,
          );
          canvas.restore();
          final label = TextPainter(
            text: TextSpan(
              text: words.worldSpeciesMany(species[i].name),
              style: const TextStyle(
                fontFamily: 'SizeLabels',
                fontSize: 13,
                color: Color(0xff26351e),
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          label.paint(canvas, Offset(x + (190 - label.width) / 2, y + 198));
          label.dispose();
        }
        final picture = recorder.endRecording();
        final image = await picture.toImage(
          1140,
          ((species.length + 5) ~/ 6) * 220,
        );
        picture.dispose();
        return image;
      });
      await expectLater(
        image!,
        matchesGoldenFile('../../../test/goldens/animal-sizes-$group.png'),
      );
      image.dispose();
    });
  }
}
