@Tags(['macos'])
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_models.dart';
import 'package:saqlume/world/view/animal_signs.dart';

void main() {
  test('custom animals have their own models', () {
    for (final species in Species.values) {
      expect(AnimalModels.supports(species), isTrue, reason: species.name);
    }
  });
  for (final (name, speciesList) in [
    (
      'forest-animals',
      [Species.brownBear, Species.lynx, Species.beaver, Species.roeDeer],
    ),
    ('ungulate-animals', _ungulates),
    ('northern-animals', _northern),
    ('feline-animals', _felines),
    ('plains-animals', _plains),
    ('small-fauna-animals', _smallFauna),
    ('wetland-animals', _wetland),
    ('animal-models', [Species.redDeer, Species.boar, Species.wildHorse]),
    (
      'woodland-animals',
      [Species.wolf, Species.fox, Species.brownHare, Species.squirrel],
    ),
  ]) {
    testWidgets('$name directions and poses', (t) async {
      final spacious = name == 'plains-animals' || name == 'wetland-animals';
      final cell = spacious ? 120.0 : 80.0;
      final image = await t.runAsync(() async {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        c.drawColor(const Color(0xffcdd9b0), BlendMode.src);
        var row = 0;
        for (final species in speciesList) {
          for (var dir = 0; dir < 4; dir++) {
            for (var pose = 0; pose < 8; pose++) {
              c.save();
              c.translate(
                (spacious ? cell / 2 : 42) + pose * cell,
                cell - 15 + row * cell,
              );
              c.scale(3);
              AnimalSigns.paint(
                c,
                species,
                0,
                0,
                dir,
                pose == 7 ? Brightness.dark : Brightness.light,
                age: pose == 5 ? 0.5 : 3,
                grazing: pose == 1 ? 1 : 0,
                stride: pose == 2
                    ? 1
                    : pose == 3
                    ? -1
                    : 0,
                swim: pose == 4,
                fall: pose == 6 ? 3 : 0,
              );
              c.restore();
            }
            row++;
          }
        }
        final picture = rec.endRecording();
        final image = await picture.toImage(
          (8 * cell).round(),
          (row * cell).round(),
        );
        picture.dispose();
        return image;
      });
      await expectLater(image!, matchesGoldenFile('../../../test/goldens/$name.png'));
      image.dispose();
    });
  }

  testWidgets('animals share a readable size scale', (t) async {
    final image = await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(const Color(0xffcdd9b0), BlendMode.src);
      const species = [
        Species.brownBear,
        ..._felines,
        ..._northern,
        ..._ungulates,
        Species.wildHorse,
        Species.redDeer,
        Species.boar,
        Species.wolf,
        Species.roeDeer,
        Species.lynx,
        Species.fox,
        Species.beaver,
        Species.brownHare,
        Species.squirrel,
      ];
      for (var row = 0; row < 2; row++) {
        for (var i = 0; i < species.length; i++) {
          canvas.save();
          canvas.translate(40 + i * 80.0, 60 + row * 80.0);
          canvas.scale(3);
          AnimalSigns.paint(
            canvas,
            species[i],
            0,
            0,
            0,
            row == 0 ? Brightness.light : Brightness.dark,
            age: 3,
          );
          canvas.restore();
        }
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(species.length * 80, 160);
      picture.dispose();
      return image;
    });
    await expectLater(
      image!,
      matchesGoldenFile('../../../test/goldens/animal-size-lineup.png'),
    );
    image.dispose();
  });

  testWidgets('map silhouettes have readable relative sizes', (t) async {
    await t.runAsync(() async {
      Future<(int, int)> sizeOf(Species species) async {
        final pixels = await _modelPixels(species);
        var left = 256, right = -1, area = 0;
        for (var y = 0; y < 256; y++) {
          for (var x = 0; x < 256; x++) {
            if (pixels[(y * 256 + x) * 4 + 3] < 128) continue;
            if (x < left) left = x;
            if (x > right) right = x;
            area++;
          }
        }
        return (right - left + 1, area);
      }

      final bear = await sizeOf(Species.brownBear);
      final beaver = await sizeOf(Species.beaver);
      final hare = await sizeOf(Species.brownHare);
      final wolf = await sizeOf(Species.wolf);
      final fox = await sizeOf(Species.fox);
      final deer = await sizeOf(Species.redDeer);
      final roe = await sizeOf(Species.roeDeer);
      final polarBear = await sizeOf(Species.polarBear);
      final arcticFox = await sizeOf(Species.arcticFox);
      final wolverine = await sizeOf(Species.wolverine);
      final mountainHare = await sizeOf(Species.mountainHare);
      final felines = <Species, (int, int)>{
        for (final species in _felines) species: await sizeOf(species),
      };
      for (final species in _felines) {
        expect(
          felines[species]!.$1,
          greaterThanOrEqualTo(20),
          reason: '${species.name} stays readable',
        );
        expect(
          felines[species]!.$2,
          greaterThan(hare.$2),
          reason: '${species.name} has more visible area than a hare',
        );
      }
      for (final large in [Species.tiger, Species.lion]) {
        for (final small in [Species.leopard, Species.snowLeopard]) {
          expect(
            felines[large]!.$2,
            greaterThan(felines[small]!.$2 * 1.2),
            reason: '${large.name} is visibly larger than ${small.name}',
          );
        }
      }
      for (final species in [
        Species.elephant,
        Species.hippopotamus,
        Species.rhinoceros,
      ]) {
        final large = await sizeOf(species);
        expect(
          large.$2,
          greaterThan(bear.$2),
          reason: '${species.name} larger than bear',
        );
      }
      for (final species in [
        Species.rabbit,
        Species.tolaiHare,
        Species.capeHare,
        Species.marmot,
        Species.sable,
        Species.fennec,
      ]) {
        final small = await sizeOf(species);
        expect(
          small.$2,
          lessThan(bear.$2 / 2),
          reason: '${species.name} smaller than bear',
        );
        expect(
          small.$1,
          greaterThanOrEqualTo(20),
          reason: '${species.name} remains readable',
        );
      }
      expect(bear.$1, greaterThan(beaver.$1 * 1.5));
      expect(bear.$2, greaterThan(beaver.$2 * 3));
      expect(beaver.$1, greaterThan(hare.$1));
      expect(wolf.$2, greaterThan(fox.$2 * 1.4));
      expect(deer.$2, greaterThan(roe.$2 * 1.4));
      expect(polarBear.$2, greaterThan(arcticFox.$2 * 3));
      expect(wolverine.$2, greaterThan(arcticFox.$2));
      expect(polarBear.$2, greaterThan(wolverine.$2 * 1.5));
      expect(mountainHare.$1, greaterThanOrEqualTo(20));
      expect(
        hare.$1,
        greaterThanOrEqualTo(20),
        reason: 'small animals stay readable',
      );
    });
  });

  testWidgets('northern animals walk and the resting hare lowers its head', (
    t,
  ) async {
    await t.runAsync(() async {
      for (final species in _northern) {
        for (var dir = 0; dir < 4; dir++) {
          final forward = await _modelPixels(species, dir: dir, stride: 1);
          final back = await _modelPixels(species, dir: dir, stride: -1);
          expect(forward, isNot(orderedEquals(back)), reason: '$species $dir');
        }
      }
      final upright = await _modelPixels(Species.mountainHare);
      final eating = await _modelPixels(Species.mountainHare, grazing: 1);
      expect(eating, isNot(orderedEquals(upright)));
    });
  });

  testWidgets('feline animals walk in every direction', (t) async {
    await t.runAsync(() async {
      for (final species in _felines) {
        for (var dir = 0; dir < 4; dir++) {
          final forward = await _modelPixels(species, dir: dir, stride: 1);
          final back = await _modelPixels(species, dir: dir, stride: -1);
          expect(forward, isNot(orderedEquals(back)), reason: '$species $dir');
        }
      }
    });
  });

  testWidgets('all new species have locomotion and feeding poses', (t) async {
    await t.runAsync(() async {
      for (final species in [
        ..._plains,
        ..._smallFauna,
        ..._wetland,
        ..._felines,
      ]) {
        for (var dir = 0; dir < 4; dir++) {
          final rest = await _modelPixels(species, dir: dir);
          final eating = await _modelPixels(species, dir: dir, grazing: 1);
          final forward = await _modelPixels(species, dir: dir, stride: 1);
          final back = await _modelPixels(species, dir: dir, stride: -1);
          expect(
            eating,
            isNot(orderedEquals(rest)),
            reason: '$species feeds $dir',
          );
          expect(
            forward,
            isNot(orderedEquals(back)),
            reason: '$species walks $dir',
          );
        }
      }
    });
  });

  testWidgets('custom age and neutral swimming and falling poses', (t) async {
    await t.runAsync(() async {
      for (final species in _stateSpecies) {
        for (var dir = 0; dir < 4; dir++) {
          for (final age in [.5, 1.0, 3.0]) {
            for (final (swim, fall) in [
              (true, 0.0),
              (false, 3.0),
              (true, 3.0),
            ]) {
              final neutral = await _modelPixels(
                species,
                dir: dir,
                age: age,
                swim: swim,
                fall: fall,
              );
              final moving = await _modelPixels(
                species,
                dir: dir,
                age: age,
                swim: swim,
                fall: fall,
                grazing: 1,
                stride: -1,
              );
              expect(
                moving,
                orderedEquals(neutral),
                reason: '$species $dir $age $swim $fall',
              );
            }
          }
        }
      }
      for (final species in [
        Species.roeDeer,
        Species.sambar,
        Species.fallowDeer,
        Species.lion,
        ..._ungulates,
      ]) {
        final yearling = await _modelPixels(species, age: 1);
        final beforeAdultFeatures = await _modelPixels(species, age: 1.99);
        final adult = await _modelPixels(species, age: 2);
        expect(
          beforeAdultFeatures,
          orderedEquals(yearling),
          reason: species.name,
        );
        expect(adult, isNot(orderedEquals(yearling)), reason: species.name);
      }
    });
  });
}

const _ungulates = [
  Species.bison,
  Species.moose,
  Species.aurochs,
  Species.reindeer,
];

const _northern = [
  Species.polarBear,
  Species.arcticFox,
  Species.wolverine,
  Species.mountainHare,
];

const _felines = [
  Species.tiger,
  Species.lion,
  Species.leopard,
  Species.snowLeopard,
  Species.lynx,
  Species.cheetah,
];

const _plains = [
  Species.muskOx,
  Species.saiga,
  Species.camel,
  Species.gazelle,
  Species.wildAss,
  Species.ibex,
  Species.mouflon,
  Species.sambar,
  Species.argali,
  Species.yak,
  Species.antelope,
  Species.zebra,
  Species.buffalo,
  Species.giraffe,
  Species.fallowDeer,
];
const _smallFauna = [
  Species.tolaiHare,
  Species.rabbit,
  Species.marmot,
  Species.corsac,
  Species.fennec,
  Species.jackal,
  Species.hyena,
  Species.monkey,
  Species.capeHare,
  Species.sable,
  Species.slothBear,
];
const _wetland = [
  Species.seal,
  Species.tapir,
  Species.elephant,
  Species.rhinoceros,
  Species.otter,
  Species.walrus,
  Species.warthog,
  Species.hippopotamus,
  Species.crocodile,
  Species.monitorLizard,
];
const _stateSpecies = Species.values;

Future<Uint8List> _modelPixels(
  Species species, {
  int dir = 0,
  double age = 3,
  bool swim = false,
  double fall = 0,
  double grazing = 0,
  double stride = 0,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..translate(128, 180)
    ..scale(4);
  AnimalModels.draw(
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
    tint: Color.new,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(256, 256);
  final data = await image.toByteData();
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}
