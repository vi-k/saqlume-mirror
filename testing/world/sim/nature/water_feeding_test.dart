import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/moves.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _bank = 3 * 7 + 3;

({Nature nature, Creature animal, WorldRandom random}) _scene(
  Species species, {
  Water? water,
}) {
  final waters = List.filled(49, Water.none);
  waters[_bank + 1] =
      water ?? (species == Species.otter ? Water.river : Water.sea);
  final land = WorldLand(
    size: 7,
    inside: List.filled(49, true),
    height: List.filled(49, 1),
    ground: List.filled(49, Ground.meadow),
    water: waters,
    snow: List.filled(49, false),
    timber: List.filled(49, 0),
    fruit: List.filled(49, 0),
    grassMax: List.filled(49, 1),
    tree: List.filled(49, null),
    deposit: List.filled(49, null),
    riseOrder: const [],
    waterOrder: const [],
    greenStart: List.filled(49, 0),
  );
  final n = Nature.start(
    land,
    StartConditions.of(Preset.lakeland),
    WorldRandom(1),
  );
  final a = Creature(
    id: 1,
    species: species,
    x: 3.5,
    y: 3.5,
    home: (3, 3),
    age: 3,
    rest: 8,
  );
  n.wildlife.add(a);
  return (nature: n, animal: a, random: WorldRandom(7));
}

void main() {
  for (final species in [Species.seal, Species.walrus, Species.otter]) {
    test('${species.name} catches once and eats within a natural rest', () {
      final (:nature, :animal, :random) = _scene(species);
      final before = random.state;
      stepCreatures(nature.wildlife, .5, random);
      expect(animal.feeding, 0, reason: 'still searching');
      expect(animal.toJson()['waterForaging'], .5);
      stepCreatures(nature.wildlife, .5, random);
      expect(animal.feeding, 2, reason: 'caught food');
      stepCreatures(nature.wildlife, 2, random);
      expect(animal.feeding, 0);
      expect(animal.toJson()['waterForaging'], 3);
      stepCreatures(nature.wildlife, 1, random);
      expect(
        animal.feeding,
        0,
        reason: 'no repeated meal during the same rest',
      );
      expect(animal.rest, 4);
      expect((animal.x, animal.y, animal.tx, animal.ty), (3.5, 3.5, 3.5, 3.5));
      expect(animal.hunger, 0);
      expect(random.state, before, reason: 'no new random draws');
    });
    test(
      '${species.name} handles a step across the catch and a whole meal',
      () {
        final (:nature, :animal, :random) = _scene(species);
        stepCreatures(nature.wildlife, 1.5, random);
        expect(animal.feeding, 1.5);
        stepCreatures(nature.wildlife, 2, random);
        expect(animal.feeding, 0);
        expect(animal.toJson()['waterForaging'], 3);
      },
    );
    for (final elapsed in [.5, 1.5]) {
      test(
        '${species.name} fencing cancels aquatic food while paused at $elapsed',
        () {
          final (:nature, :animal, :random) = _scene(species);
          stepCreatures(nature.wildlife, elapsed, random);
          expect(animal.toJson()['waterForaging'], elapsed);
          final rest = animal.rest, rng = random.state;
          nature.fenceWater(2);
          // No simulation step: the owner can fence the bank while paused.
          expect(animal.toJson()['waterForaging'], isNull);
          expect(animal.feeding, 0);
          expect(animal.rest, rest);
          expect(random.state, rng);
        },
      );
    }
    for (final interruption in [
      'fleeing',
      'scared',
      'drinking',
      'crossing',
      'hidden',
      'drop',
      'fall',
      'leaving',
      'moving',
      'closed',
      'closed water',
      'inland',
      'swimming',
    ]) {
      test('${species.name} cancels a meal when $interruption', () {
        final (:nature, :animal, :random) = _scene(species);
        stepCreatures(nature.wildlife, 1, random);
        expect(animal.feeding, 2);
        switch (interruption) {
          case 'fleeing':
            animal.fleeing = true;
          case 'scared':
            animal.scared = 1;
          case 'drinking':
            animal.drinking = true;
          case 'crossing':
            animal.crossing = const Crossing(
              from: (3, 3),
              to: (5, 3),
              until: 10,
            );
          case 'hidden':
            animal.hidden = true;
          case 'drop':
            animal.drop = true;
          case 'fall':
            animal.fall = 10;
          case 'leaving':
            animal.leaving = true;
          case 'moving':
            animal.rest = 0;
          case 'closed':
            nature.pasture.closed[_bank] = true;
          case 'closed water':
            nature.pasture.closed[_bank + 1] = true;
          case 'inland':
            animal.x = 1.5;
          case 'swimming':
            animal.x = 4.5;
        }
        stepCreatures(nature.wildlife, .1, random);
        expect(animal.feeding, 0);
        expect(animal.toJson()['waterForaging'], isNull);
      });
    }
  }
  for (final (species, water) in [
    (Species.seal, Water.lake),
    (Species.walrus, Water.river),
    (Species.otter, Water.sea),
    (Species.otter, Water.hotSpring),
    (Species.otter, Water.none),
    (Species.beaver, Water.river),
  ]) {
    test('${species.name} does not catch aquatic food by ${water.name}', () {
      final (:nature, :animal, :random) = _scene(species, water: water);
      stepCreatures(nature.wildlife, 2, random);
      expect(animal.feeding, 0);
      expect(animal.toJson()['waterForaging'], isNull);
    });
  }
  test('a short rest does not start fishing or get extended', () {
    final (:nature, :animal, :random) = _scene(Species.otter);
    animal.rest = 2.5;
    stepCreatures(nature.wildlife, .5, random);
    expect(animal.rest, 2);
    expect(animal.feeding, 0);
    expect(animal.toJson()['waterForaging'], isNull);
  });
  test(
    'a saved search resumes at the catch and a finished one stays finished',
    () {
      for (final elapsed in [.75, 3.0]) {
        final (:nature, :animal, :random) = _scene(Species.otter);
        final old = animal.toJson()..remove('waterForaging');
        expect(Creature.fromJson(old).toJson()['waterForaging'], isNull);
        final copy = Creature.fromJson({...old, 'waterForaging': elapsed});
        nature.wildlife.all
          ..clear()
          ..add(copy);
        expect(copy.toJson()['waterForaging'], elapsed);
        stepCreatures(nature.wildlife, .25, random);
        expect(copy.feeding, elapsed < 1 ? 2 : 0);
      }
    },
  );
}
