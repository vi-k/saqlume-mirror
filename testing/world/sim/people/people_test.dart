import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/names.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// A broadleaf world of [seed] on a map [size] across, created and stepped
/// to the first tick of its life; its people [people] when given.
World _living(int seed, {People? people, int size = WorldLand.newSize}) {
  final w = World.create(
    StartConditions.of(Preset.broadleaf),
    seed,
    size: size,
  );
  if (people != null) w.people = people;
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  return w;
}

/// [w] stepped on until [lived] ticks of its life have gone by, life
/// beginning on tick [greenEnd].
void _until(World w, int greenEnd, int lived) {
  while (w.tick < greenEnd + lived) {
    w.step();
  }
}

/// [w] read back from its JSON, as from disk.
World _copy(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// The broadleaf world of seed 1 stepped to the tick its people came on:
/// the world, the tick its life began on, and the latest year of a tick
/// without them. Shared by the cases, each of which steps a copy.
final _arrival = () {
  final w = _living(1);
  final greenEnd = w.tick;
  var lastWithout = 0;
  while (w.people.tribe == null) {
    lastWithout = w.year!;
    w.step();
    if (w.year! > People.arriveYear + 1) break;
  }
  return (world: w, greenEnd: greenEnd, lastWithout: lastWithout);
}();

/// The largest piece of [m]'s land with a way to fresh water by [steps]
/// ([_drinkSteps]), the first of equals.
int _largestWatered(PeopleMap m, List<int> steps) {
  final watered = List.filled(m.pieces.cells.length, false);
  for (var i = 0; i < steps.length; i++) {
    if (m.walk[i] && steps[i] < NatureMap.unreached) {
      watered[m.pieces.id[i]] = true;
    }
  }
  var best = -1;
  for (var k = 0; k < watered.length; k++) {
    if (watered[k] && (best < 0 || m.pieces.cells[k] > m.pieces.cells[best])) {
      best = k;
    }
  }
  return best;
}

/// Steps over the people's own land from each cell to the nearest drinking
/// water, side to side: 0 on the water, 1 on its bank; counted here apart
/// from [PeopleMap], whose answer the cases check.
List<int> _drinkSteps(PeopleMap m, NatureMap n) {
  final steps = List.filled(n.size * n.size, NatureMap.unreached);
  final queue = <int>[];
  for (var i = 0; i < steps.length; i++) {
    if (n.drinkable[i]) {
      steps[i] = 0;
      queue.add(i);
    }
  }
  for (var h = 0; h < queue.length; h++) {
    final i = queue[h];
    final x = i % n.size, y = i ~/ n.size;
    for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
      final a = x + dx, b = y + dy;
      if (a < 0 || b < 0 || a >= n.size || b >= n.size) continue;
      final j = b * n.size + a;
      if (m.walk[j] && steps[j] > steps[i] + 1) {
        steps[j] = steps[i] + 1;
        queue.add(j);
      }
    }
  }
  return steps;
}

void main() {
  test('people arrive by themselves in the year People.arriveYear', () {
    final (:world, greenEnd: _, :lastWithout) = _arrival;
    final tribe = world.people.tribe;
    expect(tribe, isNotNull);
    expect(world.year, People.arriveYear);
    expect(lastWithout, People.arriveYear - 1);
    final people = tribe!.people;
    expect(people.length, inInclusiveRange(6, 8));
    expect(people.any((p) => p.female), isTrue);
    expect(people.any((p) => !p.female), isTrue);
    expect(people.any((p) => p.age < 16), isTrue);
    expect(people.where((p) => p.age >= 16), isNotEmpty);
    for (final p in people) {
      expect(p.life, inInclusiveRange(40, 60), reason: p.name);
      expect(p.age, lessThan(36), reason: p.name);
      expect(p.name, isNotEmpty);
    }
    expect({for (final p in people) p.name}, hasLength(people.length));
    final ids = [for (final p in people) p.id];
    expect(ids, [...ids]..sort());
    expect(tribe.arrivedYear, People.arriveYear);
    expect(tribe.arrivedCount, people.length);
    expect(tribe.knowledge.entries, isEmpty);
    expect(world.people.comings, 1);
    expect(world.people.canBring, isFalse);

    final came = world.chronicle.entries
        .where((e) => e.event == ChronicleEvent.peopleCame)
        .toList();
    expect(came, hasLength(1));
    expect(came.single.args, {'count': '${people.length}'});
    expect(came.single.tick, world.tick);
  });

  test('they come in at the edge of their land nearest fresh water', () {
    final w = _arrival.world;
    final m = PeopleMap(w.land, w.nature.map);
    final n = w.nature.map;
    final steps = _drinkSteps(m, n);
    final piece = _largestWatered(m, steps);
    var best = NatureMap.unreached;
    for (var i = 0; i < steps.length; i++) {
      if (m.walk[i] &&
          m.pieces.id[i] == piece &&
          n.edge[i] &&
          steps[i] < best) {
        best = steps[i];
      }
    }
    expect(best, lessThan(NatureMap.unreached));
    for (final p in w.people.tribe!.people) {
      final cell = p.y.floor() * w.land.size + p.x.floor();
      expect(m.walk[cell], isTrue, reason: p.name);
      expect(n.edge[cell], isTrue, reason: p.name);
      expect(steps[cell], best, reason: p.name);
      expect(cell, m.arrivalCell(), reason: p.name);
      expect((p.px, p.py, p.tx, p.ty), (p.x, p.y, p.x, p.y), reason: p.name);
    }
    // The camp stands on the bank of the water they came for.
    expect(m.walk[w.people.tribe!.camp], isTrue);
    expect(steps[w.people.tribe!.camp], lessThanOrEqualTo(1));
  });

  test('they come in on the largest land with fresh water, not on a corner '
      'a river cuts off', () {
    // The owner's tundra world of 2026-11-04 had its people come in on 192
    // cells a river cut off from 3256, and they never left them.
    for (final preset in Preset.values) {
      for (var seed = 1; seed <= 3; seed++) {
        final w = World.create(
          StartConditions.of(preset),
          seed,
          size: WorldLand.baseSize,
        );
        final m = PeopleMap(w.land, w.nature.map);
        final steps = _drinkSteps(m, w.nature.map);
        final cell = m.arrivalCell();
        final why = '${preset.name} $seed';
        expect(cell, greaterThanOrEqualTo(0), reason: why);
        expect(
          m.pieces.cells[m.pieces.id[cell]],
          m.pieces.cells[_largestWatered(m, steps)],
          reason: why,
        );
      }
    }
  });

  test('an island with no way from the edge to fresh water gets its people '
      'on the bank of its largest land with fresh water', () {
    final w = World.create(
      StartConditions.of(Preset.archipelago),
      1,
      size: WorldLand.baseSize,
    );
    final m = PeopleMap(w.land, w.nature.map);
    final n = w.nature.map;
    final steps = _drinkSteps(m, n);
    final cell = m.arrivalCell();
    expect(cell, greaterThanOrEqualTo(0));
    expect(m.walk[cell], isTrue);
    final edgeWays = [
      for (var i = 0; i < steps.length; i++)
        if (m.walk[i] && n.edge[i] && steps[i] < NatureMap.unreached) i,
    ];
    if (edgeWays.isEmpty) {
      expect(steps[cell], lessThanOrEqualTo(1));
      final piece = m.pieces.id[cell];
      for (var k = 0; k < m.pieces.cells.length; k++) {
        final wet = [
          for (var i = 0; i < steps.length; i++)
            if (m.pieces.id[i] == k && steps[i] <= 1) i,
        ];
        if (wet.isEmpty) continue;
        expect(
          m.pieces.cells[k],
          lessThanOrEqualTo(m.pieces.cells[piece]),
          reason: 'piece $k',
        );
      }
    } else {
      expect(n.edge[cell], isTrue);
    }
  });

  test('nature runs tick for tick as before until they come', () {
    final (:world, :greenEnd, lastWithout: _) = _arrival;
    final without = _living(1, people: People.start(1, never: true));
    expect(without.tick, greenEnd);
    final lived = People.arriveYear * World.ticksPerYear - 1;
    _until(without, greenEnd, lived);
    final withPeople = _copy(world);
    _until(withPeople, greenEnd, lived);
    expect(without.people.tribe, isNull);
    expect(withPeople.people.tribe, isNotNull);
    expect(
      jsonEncode(withPeople.nature.toJson()),
      jsonEncode(without.nature.toJson()),
    );
    expect(withPeople.toJson()['random'], without.toJson()['random']);
    expect(without.toJson().containsKey('people'), isFalse);
    expect(withPeople.toJson().containsKey('people'), isTrue);
  });

  test('the people of a world keep a camp by the water and walk on land', () {
    final w = _copy(_arrival.world);
    final m = w.people.mapOf(w);
    final tribe = w.people.tribe!;
    final camp = tribe.camp;
    expect(m.walk[camp], isTrue);
    expect(w.land.water[camp] == Water.none, isTrue);
    expect(m.drinkSteps[camp], inInclusiveRange(1, Tribe.campWater));
    final start = [for (final p in tribe.people) (p.x, p.y)];
    for (var k = 0; k < 5 * World.ticksPerYear; k++) {
      w.step();
      for (final p in w.people.tribe!.people) {
        expect(m.walk[p.y.floor() * w.land.size + p.x.floor()], isTrue);
      }
    }
    expect(w.people.tribe!.camp, camp);
    final now = [for (final p in w.people.tribe!.people) (p.x, p.y)];
    expect(now, isNot(start));
  });

  test('a world read back goes on the same', () {
    final (:world, :greenEnd, lastWithout: _) = _arrival;
    final w = _copy(world);
    // Between two steps of nature, so the read world takes up mid-step.
    _until(w, greenEnd, (People.arriveYear + 1) * World.ticksPerYear + 13);
    expect(w.year, People.arriveYear + 2);
    // The wood at the camp burns down in the middle of the year.
    final forest = w.nature.forest, size = w.land.size;
    final camp = w.people.tribe!.camp;
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        final i = camp + dy * size + dx;
        if (i < 0 || i >= size * size) continue;
        forest.tree[i] = null;
        forest.age[i] = 0;
      }
    }
    final back = _copy(w);
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
    expect(back.people.toJson()['drink'], isA<String>());
    for (final x in [w, back]) {
      _until(x, greenEnd, (People.arriveYear + 3) * World.ticksPerYear + 13);
    }
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
    expect(back.people.tribe!.people, hasLength(w.people.tribe!.people.length));
  });

  test('an old world without drink reads and nobody thirsts at once', () {
    final json = jsonDecode(
      utf8.decode(
        gzip.decode(
          File('testing/world/fixtures/world-52.json.gz').readAsBytesSync(),
        ),
      ),
    ) as Map<String, Object?>;
    final w = World.fromJson(json);
    expect((json['people'] as Map<String, Object?>?)?['drink'], isNull);
    final drink = w.people.drinkOf(w);
    expect(drink.steps, hasLength(w.land.size * w.land.size));
    expect(w.people.drinkOf(w), same(drink));
    for (var k = 0; k < 80; k++) {
      w.step();
    }
    expect(w.people.drinkOf(w).steps, hasLength(w.land.size * w.land.size));
    expect(w.people.lives.thirst, 0);
  });

  test('bringing people works only when none live', () {
    // None came yet.
    final young = _living(2, size: WorldLand.baseSize);
    expect(young.people.canBring, isFalse);
    expect(young.bringPeople(), isFalse);
    expect(young.people.tribe, isNull);

    final w = _copy(_arrival.world);
    expect(w.bringPeople(), isFalse, reason: 'the tribe lives');
    final first = w.people.tribe!;
    final lastId = first.people.last.id;
    first.people.clear();
    // The step after the last one died finds the tribe gone.
    do {
      w.step();
    } while (w.stepFraction != 0);
    expect(w.people.tribe, isNull);
    expect(w.people.canBring, isTrue);
    final before = w.chronicle.entries.length;
    expect(w.bringPeople(), isTrue);
    final tribe = w.people.tribe!;
    expect(tribe.people.length, inInclusiveRange(6, 8));
    expect(tribe.people.first.id, greaterThan(lastId));
    expect(tribe.knowledge.entries, isEmpty);
    expect(w.people.comings, 2);
    final told = w.chronicle.entries.sublist(before);
    expect(told, hasLength(1));
    expect(told.single.event, ChronicleEvent.newPeopleCame);
    expect(told.single.args, {'count': '${tribe.people.length}'});
    expect(w.bringPeople(), isFalse, reason: 'the second press in a row');
    expect(w.chronicle.entries, hasLength(before + 1));
    expect(w.people.tribe, same(tribe));
  });

  test('the tribe learns a thing once, in the order it learns', () {
    final k = Knowledge();
    expect(k.knows(Knowing.dangerous, species: Species.wolf), isFalse);
    expect(
      k.add(
        const Known(
          Knowing.dangerous,
          species: Species.wolf,
          year: 3,
          by: 'Ая',
        ),
      ),
      isTrue,
    );
    expect(k.add(const Known(Knowing.poisonous, sort: 2, year: 4)), isTrue);
    expect(
      k.add(const Known(Knowing.dangerous, species: Species.wolf, year: 9)),
      isFalse,
    );
    expect(k.knows(Knowing.dangerous, species: Species.wolf), isTrue);
    expect(k.knows(Knowing.canHunt, species: Species.wolf), isFalse);
    expect(k.knows(Knowing.poisonous, sort: 2), isTrue);
    expect(k.knows(Knowing.poisonous, sort: 1), isFalse);
    final back = Knowledge.fromJson(
      jsonDecode(jsonEncode(k.toJson())) as Map<String, Object?>,
    );
    expect([for (final e in back.entries) e.year], [3, 4]);
    expect(back.entries.first.by, 'Ая');
    expect(back.entries.last.species, isNull);
    expect(jsonEncode(back.toJson()), jsonEncode(k.toJson()));
  });

  test('names are Russian, of two or three syllables', () {
    final r = WorldRandom(7);
    final vowels = RegExp('[аеёиоуыэюя]', caseSensitive: false);
    for (var k = 0; k < 200; k++) {
      final female = k.isEven;
      final name = personName(r, female: female);
      expect(name, matches(RegExp(r'^[А-ЯЁ][а-яё]+$')), reason: name);
      expect(
        vowels.allMatches(name).length,
        inInclusiveRange(2, 3),
        reason: name,
      );
    }
    final taken = <String>{};
    for (var k = 0; k < 40; k++) {
      taken.add(personName(r, female: true, taken: taken));
    }
    expect(taken, hasLength(40));
  });

  test('a person and a tribe read back as written', () {
    final w = _arrival.world;
    final p = w.people;
    final json = jsonDecode(jsonEncode(p.toJson())) as Map<String, Object?>;
    final back = People.fromJson(json, 1, cells: w.land.size * w.land.size);
    expect(jsonEncode(back.toJson()), jsonEncode(p.toJson()));
    expect(back.random.state, p.random.state);
  });
}
