import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/drink_map.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/well.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The world of seed [seed] of [preset] stepped to the tick its people
/// came on, the tribe standing at its camp.
World _arrived([Preset preset = Preset.desert, int seed = 1]) {
  final w = World.create(
    StartConditions(preset: preset, ores: StartConditions.of(preset).ores),
    seed,
  );
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  _stand(w);
  return w;
}

/// The tribe of [w] at its camp, none moving, all well and fed.
void _stand(World w) {
  final t = w.people.tribe!;
  t
    ..moving = false
    ..route.clear()
    ..moveRest = 1e9;
  final size = w.land.size;
  for (final q in t.people) {
    _put(q, t.camp % size + 0.5, t.camp ~/ size + 0.5);
  }
}

/// [q] stands still at ([x], [y]), well and fed.
void _put(Person q, double x, double y) => q
  ..x = x
  ..y = y
  ..px = x
  ..py = y
  ..tx = x
  ..ty = y
  ..rest = 100
  ..hunger = 0
  ..thirst = 0
  ..sick = 0
  ..task = Task.rest;

/// [w] read back from its JSON, as from disk.
World _read(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// The tribe of [w] knows vessels: its diggers go as far as a pit may lie
/// ([People.wellReach]).
void _vessels(World w) =>
    w.people.tribe!.knowledge.add(Known(Knowing.vessels, year: w.year!));

/// The tribe of [w] knows stone.
void _stone(World w) =>
    w.people.tribe!.knowledge.add(Known(Knowing.stone, year: w.year!));

/// A cell of the camp's piece of [w], seen or not, whose steps to the
/// nearest drink are [steps].
int _dryAt(World w, int steps) {
  final t = w.people.tribe!;
  final m = w.people.mapOf(w), drink = w.people.drinkOf(w).steps;
  final piece = m.pieces.id[t.camp];
  for (var i = 0; i < drink.length; i++) {
    if (m.walk[i] && m.pieces.id[i] == piece && drink[i] == steps) return i;
  }
  throw StateError('no cell $steps steps from a drink');
}

/// The grown of the tribe of [w]: the first [far] stand at [cell], the
/// rest and the children at the camp.
void _standDry(World w, int cell, {int far = 1}) {
  _stand(w);
  final size = w.land.size;
  var n = 0;
  for (final q in w.people.tribe!.people) {
    if (q.child || n >= far) continue;
    _put(q, cell % size + 0.5, cell ~/ size + 0.5);
    n++;
  }
}

/// The notes of wells learnt in [notes].
List<NatureNote> _learnt(List<NatureNote> notes) => [
  for (final n in notes)
    if (n.event == ChronicleEvent.learnedWell) n,
];

/// The cells a tribe of [w] may dig a well on, by the rules of the
/// design, the pits of [w] aside: within [reach] ways of the camp, by
/// default as far as its digger works ([People.wellReach]).
List<int> _diggable(World w, {int? reach}) {
  final t = w.people.tribe!;
  final far = reach ?? People.wellReach(vessels: t.knowsVessels);
  final m = w.people.mapOf(w), ways = m.waysTo(t.camp);
  final drink = w.people.drinkOf(w).steps, land = w.land;
  final fog = w.people.fog!;
  return [
    for (var i = 0; i < ways.length; i++)
      if (ways[i] <= far &&
          m.walk[i] &&
          land.water[i] == Water.none &&
          Well.diggable(land.ground[i]) &&
          fog.isSeen(i) &&
          drink[i] > Tribe.campWater &&
          w.nature.forest.lava[i] <= 0)
        i,
  ];
}

/// The first world of [preset] from seed 1 on with somewhere to dig, its
/// tribe knowing vessels.
World _withSite([Preset preset = Preset.desert]) {
  for (var seed = 1; ; seed++) {
    final w = _arrived(preset, seed);
    _vessels(w);
    if (_diggable(w).isNotEmpty) return w;
  }
}

void _sites() {
  test('water under a cell: the same each time, by its height', () {
    for (var h = 0; h < Well.waterChance.length; h++) {
      var wet = 0;
      for (var i = 0; i < 10000; i++) {
        final a = Well.waterUnder(7, i, h);
        expect(Well.waterUnder(7, i, h), a);
        if (a) wet++;
      }
      expect(wet / 10000, closeTo(Well.waterChance[h], 0.03), reason: '$h');
    }
    var same = 0;
    for (var i = 0; i < 1000; i++) {
      if (Well.waterUnder(7, i, 2) == Well.waterUnder(8, i, 2)) same++;
    }
    expect(same, lessThan(700), reason: 'another world, other water');
    expect(Well.waterUnder(7, 3, 4), isFalse, reason: 'a mountain');
  });

  test('earth, sand, silt and ash are dug; rock and mountain not', () {
    expect(
      [
        for (final g in Ground.values)
          if (Well.diggable(g)) g,
      ],
      [Ground.meadow, Ground.sand, Ground.ash, Ground.silt],
    );
  });

  test('the site: the most food of the dry land near, the first of equals', () {
    final w = _withSite();
    final t = w.people.tribe!;
    final m = w.people.mapOf(w), food = w.people.foodOf(w)!;
    final state = w.people.random.state;
    final site = w.people.wellSite(w, t)!;
    expect(w.people.random.state, state, reason: 'nothing drawn');
    final cells = _diggable(w);
    expect(cells, contains(site));
    double at(int i) => t.foodAround(i, m, food, seen: w.people.fog!.isSeen);
    for (final c in cells) {
      expect(at(c), lessThanOrEqualTo(at(site)), reason: '$c');
      if (at(c) == at(site)) expect(c, greaterThanOrEqualTo(site));
    }
  });

  test('with no food anywhere, the first dry cell near', () {
    final w = _withSite();
    final food = w.people.foodOf(w)!;
    for (final f in Food.values) {
      for (var i = 0; i < w.land.size * w.land.size; i++) {
        food.take(f, i, double.infinity);
      }
    }
    expect(w.people.wellSite(w, w.people.tribe!), _diggable(w).first);
  });

  test('no site on a well, a dry pit or a pit another digs', () {
    final w = _withSite();
    final t = w.people.tribe!;
    final site = w.people.wellSite(w, t)!;
    for (final pit in [Pit.water, Pit.dry]) {
      w.people.wells
        ..clear()
        ..add(Well(cell: site, tribe: t.id, state: pit));
      expect(w.people.wellSite(w, t), isNot(site), reason: pit.name);
    }
    w.people.wells
      ..clear()
      ..add(Well(cell: site, tribe: 99, work: 3));
    expect(w.people.wellSite(w, t), site, reason: 'a pit left half dug');
    final other = Tribe(
      id: 99,
      people: [t.people.removeLast()],
      camp: t.camp,
      arrivedYear: w.year!,
      arrivedCount: 1,
    )..digAt = site;
    w.people.tribes.add(other);
    expect(w.people.wellSite(w, t), isNot(site), reason: 'another digs it');
  });

  test('a digger walks to the farthest pit, digs a shift and walks back '
      'before they must drink', () {
    for (final vessels in [false, true]) {
      final far = People.wellReach(vessels: vessels);
      final limit =
          Thirst.dryCells / Person.speed * (vessels ? Thirst.vessels : 1);
      // Out [ways] steps from a camp where they drink, a shift at the pit,
      // and the camp still the water they turn to ([DrinkMap.thirsty]).
      double need(int ways) =>
          ways / Person.speed +
          People.wellShift +
          (ways + Thirst.spare) / Person.speed;
      expect(need(far), lessThanOrEqualTo(limit), reason: '$vessels');
      if (far < Feeding.reach) {
        expect(need(far + 1), greaterThan(limit), reason: '$vessels');
      }
    }
    expect(People.wellReach(vessels: false), 3);
    expect(People.wellReach(vessels: true), Feeding.reach);
  });

  test('without vessels, no site farther than a digger works at', () {
    for (var seed = 1; seed <= 8; seed++) {
      final w = _arrived(Preset.desert, seed);
      final t = w.people.tribe!;
      expect(t.knowsVessels, isFalse);
      final fog = w.people.fog!.seen;
      fog.fillRange(0, fog.length, 1);
      final ways = w.people.mapOf(w).waysTo(t.camp);
      // As far as a digger without vessels works ([People.wellReach]).
      const near = 3;
      final cells = _diggable(w, reach: Feeding.reach);
      if (!cells.any((c) => ways[c] > near)) continue;
      // All land to dig near is dug dry: only the far is left.
      for (final c in cells) {
        if (ways[c] <= near) {
          w.people.wells.add(Well(cell: c, tribe: t.id, state: Pit.dry));
        }
      }
      expect(w.people.wellSite(w, t), isNull, reason: 'seed $seed');
      return;
    }
    fail('no world with land to dig only far');
  });

  test('no site where all dry land near is dug', () {
    final w = _withSite();
    final t = w.people.tribe!;
    for (final c in _diggable(w)) {
      w.people.wells.add(Well(cell: c, tribe: t.id, state: Pit.dry));
    }
    expect(w.people.wellSite(w, t), isNull);
  });

  test('the pits and the pit dug read back', () {
    final w = _arrived();
    final t = w.people.tribe!..digAt = 5;
    expect(w.people.toJson().containsKey('wells'), isFalse);
    w.people.wells.addAll([
      Well(cell: 5, tribe: t.id, work: 2.5),
      Well(cell: 6, tribe: 3, state: Pit.water, year: 40, work: 51),
      Well(cell: 7, tribe: 4, state: Pit.dry, year: 41, work: 34),
    ]);
    final back = _read(w).people;
    expect(back.tribe!.digAt, 5);
    expect(
      [for (final p in back.wells) p.toJson()],
      [for (final p in w.people.wells) p.toJson()],
    );
    expect(back.wellAt(6)!.state, Pit.water);
    expect(back.waterWells, [6]);
    final json = jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>
      ..remove('digAt');
    expect(Tribe.fromJson(json).digAt, isNull);
    expect(Well.fromJson({'cell': 1, 'tribe': 0, 'state': 'flooded'}), isNull);
  });
}

/// The tribe of [w], knowing stone and wells, at its camp.
Tribe _digger(World w) {
  _stone(w);
  final t = w.people.tribe!..knowledge.add(Known(Knowing.well, year: w.year!));
  _stand(w);
  return t;
}

/// The tribe of [w] digging at [site], a pit there with [work] in it.
Well _pit(World w, int site, {double work = 0}) {
  final t = _digger(w)..digAt = site;
  final pit = Well(cell: site, tribe: t.id, work: work);
  w.people.wells.add(pit);
  return pit;
}

/// The notes of [event] in [notes].
List<NatureNote> _of(ChronicleEvent event, List<NatureNote> notes) => [
  for (final n in notes)
    if (n.event == event) n,
];

void _digs() {
  test('a tribe knowing wells starts one once the need comes again', () {
    final w = _withSite();
    final t = _digger(w)..wellTime = People.wellAgain;
    w.people.step(w);
    final site = t.digAt;
    expect(_diggable(w), contains(site));
    expect(w.people.wellAt(site!)!.state, Pit.digging);
    expect(t.wellTime, 0);
  });

  test(
    'a tribe on its way starts none; one with nowhere to dig tries anew',
    () {
      final w = _withSite();
      final t = _digger(w)..wellTime = People.wellAgain;
      t.route.add(t.camp);
      w.people.step(w);
      expect(t.digAt, isNull);
      for (final c in _diggable(w)) {
        w.people.wells.add(Well(cell: c, tribe: t.id, state: Pit.dry));
      }
      _stand(w);
      t.wellTime = People.wellAgain;
      final pits = w.people.wells.length;
      w.people.step(w);
      expect(t.digAt, isNull);
      expect(t.wellTime, 0);
      expect(w.people.wells, hasLength(pits));
    },
  );

  test(
    'a grown one, fed, at the camp, goes to dig; a child or a fourth not',
    () {
      final w = _withSite();
      final site = _diggable(w).first;
      _pit(w, site);
      final t = w.people.tribe!;
      final digging = w.people.diggingOf(w, t);
      final r = w.people.random, state = r.state;
      final child = t.people.firstWhere((q) => q.child);
      expect(digging.send(child, r), isFalse);
      expect(r.state, state);
      final grown = t.people.where((q) => !q.child).toList();
      for (var k = 0; k < People.wellHands; k++) {
        expect(digging.send(grown[k], r), isTrue);
        expect(grown[k].task, Task.dig);
        expect(grown[k].pack, greaterThan(0), reason: 'food for the way');
        expect(cellAt(grown[k].tx, grown[k].ty, w.land.size), site);
      }
      final fourth = grown[People.wellHands];
      final before = r.state;
      expect(digging.send(fourth, r), isFalse);
      expect(r.state, before);
      t.moving = true;
      for (final q in grown) {
        q.task = Task.rest;
      }
      expect(digging.send(fourth, r), isFalse, reason: 'moving');
    },
  );

  test('a pit cut off from the camp or out of reach takes no digger', () {
    final w = _withSite();
    final t = w.people.tribe!;
    final ways = w.people.mapOf(w).waysTo(t.camp);
    final reach = People.wellReach(vessels: t.knowsVessels);
    // The land changed under the pit this step: _byWell has not yet let
    // it go, and the way to it is none or longer than a digger works at.
    for (final far in [
      ways.indexWhere((s) => s == NatureMap.unreached),
      ways.indexWhere((s) => s > reach && s < NatureMap.unreached),
    ]) {
      expect(far, isNonNegative);
      w.people.wells.clear();
      _pit(w, far);
      final digging = w.people.diggingOf(w, t);
      final r = w.people.random, state = r.state;
      final grown = t.people.firstWhere((q) => !q.child);
      expect(digging.send(grown, r), isFalse, reason: 'ways ${ways[far]}');
      expect(grown.pack, 0, reason: 'no food taken');
      expect(r.state, state);
    }
  });

  test('one rested at the camp digs before they build', () {
    final w = _withSite();
    final t = w.people.tribe!
      ..knowledge.add(Known(Knowing.shelter, year: w.year!))
      ..atCamp = People.shelterStay
      ..hides = 100
      ..scoutRest = 1e9;
    // Building would take them: a dwelling waits to be built.
    final probe = t.people.firstWhere((q) => !q.child);
    expect(w.people.buildingOf(w, t).send(probe, WorldRandom(1)), isTrue);
    _stand(w);
    _pit(w, _diggable(w).first);
    final q = t.people.firstWhere((q) => !q.child)..rest = 1e-6;
    w.people.step(w);
    expect(q.task, Task.dig);
  });

  test('at the pit a bout of work counts, and they stand at it', () {
    final w = _withSite();
    final site = _diggable(w).first;
    // Two bouts dig no pit.
    expect(People.wellWork(0), greaterThan(2 * People.wellBout));
    final pit = _pit(w, site);
    final t = w.people.tribe!;
    final q = t.people.firstWhere((q) => !q.child);
    final size = w.land.size;
    _put(q, site % size + 0.5, site ~/ size + 0.5);
    q.task = Task.dig;
    expect(w.people.diggingOf(w, t).arrive(q, w.people.random), isTrue);
    expect(pit.work, People.wellBout);
    expect(q.rest, People.wellBout);
    expect(q.task, Task.dig);
    expect(cellAt(q.tx, q.ty, size), site);
    q.hunger = Feeding.hungry + 1;
    q.pack = 1;
    expect(w.people.diggingOf(w, t).arrive(q, w.people.random), isTrue);
    expect(q.task, Task.dig, reason: 'food left in the pack');
    q.pack = 0;
    w.people.diggingOf(w, t).arrive(q, w.people.random);
    expect(q.task, Task.home, reason: 'hungry, nothing to eat');
  });

  test('dug to its depth, the pit finds water or none, told', () {
    for (final wet in [true, false]) {
      final w = _withSite();
      final size = w.land.size, height = w.land.height;
      final site = _diggable(w)
          .firstWhere((c) => Well.waterUnder(w.seed, c, height[c]) == wet);
      final pit = _pit(w, site, work: People.wellWork(height[site]) - 0.5);
      final t = w.people.tribe!;
      final q = t.people.firstWhere((q) => !q.child);
      _put(q, site % size + 0.5, site ~/ size + 0.5);
      q
        ..task = Task.dig
        ..rest = 0;
      final notes = w.people.step(w);
      expect(pit.state, wet ? Pit.water : Pit.dry, reason: '$wet');
      expect(pit.year, w.year);
      expect(t.digAt, isNull);
      expect(q.task, Task.home);
      expect(
        _of(wet ? ChronicleEvent.dugWell : ChronicleEvent.dryPit, notes),
        hasLength(1),
      );
    }
  });

  test('a camp gone far leaves its pit half dug; one never dug is gone', () {
    for (final work in [5.0, 0.0]) {
      final w = _withSite();
      final site = _diggable(w).first;
      final pit = _pit(w, site, work: work);
      final t = w.people.tribe!;
      final ways = w.people.mapOf(w).waysTo(site);
      final drinks = w.people.drinkOf(w).drinks;
      // A camp where people drink, so the tribe does not move on from it.
      t.camp = [
        for (var i = 0; i < ways.length; i++)
          if (drinks[i] &&
              ways[i] > Feeding.reach &&
              ways[i] < 4 * Feeding.reach)
            i,
      ].first;
      _stand(w);
      w.people.step(w);
      expect(t.digAt, isNull);
      if (work > 0) {
        expect(w.people.wells, [pit]);
        expect(pit.state, Pit.digging);
        expect(pit.work, work);
      } else {
        w.people.step(w);
        expect(w.people.wells, isEmpty, reason: 'no work, no pit');
      }
    }
  });

  test('a world read back amid the digging goes on as it would have', () {
    final w = _withSite();
    _pit(w, _diggable(w).first);
    for (final q in w.people.tribe!.people) {
      q.rest = 0.1;
    }
    for (var k = 0; k < 60; k++) {
      w.people.step(w);
    }
    expect(w.people.wells.single.work, greaterThan(0));
    final back = _read(w);
    for (var k = 0; k < 40; k++) {
      w.people.step(w);
      back.people.step(back);
    }
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
  });
}

/// A well with water the tribe of [w] dug at a site of it, its last bout
/// in [w]'s next step, where people drink read before: the site.
int _dugWet(World w) {
  final size = w.land.size, height = w.land.height;
  final site = _diggable(w)
      .firstWhere((c) => Well.waterUnder(w.seed, c, height[c]));
  _pit(w, site, work: People.wellWork(height[site]) - 0.5);
  final q = w.people.tribe!.people.firstWhere((q) => !q.child);
  _put(q, site % size + 0.5, site ~/ size + 0.5);
  q
    ..task = Task.dig
    ..rest = 0;
  w.people.step(w);
  expect(w.people.wellAt(site)!.state, Pit.water);
  return site;
}

void _drinksAt() {
  test('a well dug with water drinks at once, after the year and on new '
      'land', () {
    final w = _withSite();
    final site = _dugWet(w);
    expect(w.people.drinkOf(w).drinks[site], isTrue);
    expect(w.people.drinkOf(w).steps[site], 0);
    w.people.year(w, w.year!);
    expect(w.people.drinkOf(w).drinks[site], isTrue, reason: 'the year');
    w.people.reland(
      w.land,
      w.nature,
      w.nature.map,
      presetCold: w.conditions.preset.cold,
    );
    expect(w.people.drinkOf(w).drinks[site], isTrue, reason: 'new land');
  });

  test('a thirsty one by a well, the camp past their reach, goes to it '
      'and drinks there', () {
    final w = _withSite();
    final site = _dugWet(w);
    final size = w.land.size, m = w.people.mapOf(w);
    final by = [
      site - 1,
      site + 1,
      site - size,
      site + size,
    ].firstWhere((c) => m.walk[c]);
    final q = w.people.tribe!.people.firstWhere((q) => !q.child);
    _put(q, by % size + 0.5, by ~/ size + 0.5);
    q.thirst = Thirst.limit(q, vessels: w.people.tribe!.knowsVessels) - 4.5;
    w.people.step(w);
    expect(q.task, Task.drink);
    expect(cellAt(q.tx, q.ty, size), site);
    _put(q, site % size + 0.5, site ~/ size + 0.5);
    q.thirst = 10;
    w.people.step(w);
    expect(q.thirst, lessThanOrEqualTo(0));
  });

  test('a tribe camped at a well with no water else near lasts the years '
      'there', () {
    final w = _withSite();
    final site = _dugWet(w);
    final t = w.people.tribe!..camp = site;
    _stand(w);
    final died = w.people.lives.thirst;
    for (var k = 0; k < 3 * Nature.stepsPerYear; k++) {
      w.step();
    }
    expect(t.camp, site);
    expect(w.people.lives.thirst, died);
  });

  test('a tribe with vessels camps by a well, not on it', () {
    final w = _withSite();
    final before = w.people.drinkOf(w).steps;
    _dugWet(w);
    final drink = w.people.drinkOf(w).steps, m = w.people.mapOf(w);
    final t = w.people.tribe!
      ..knowledge.add(Known(Knowing.vessels, year: w.year!));
    final by = [
      for (var i = 0; i < drink.length; i++)
        if (m.walk[i] &&
            drink[i] > 0 &&
            drink[i] <= t.campSteps &&
            before[i] > t.campSteps)
          i,
    ].first;
    t.camp = by;
    _stand(w);
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      w.step();
    }
    expect(t.camp, by);
  });

  test('two camps by one well drink of the same water; by two wells apart '
      'or by a well and a river not', () {
    final w = _withSite();
    final site = _dugWet(w);
    final m = w.people.mapOf(w), size = m.size;
    const r = Tribe.campWater;
    final x = site % size, y = site ~/ size;
    final near = [
      for (var b = y - r; b <= y + r; b++)
        for (var a = x - r; a <= x + r; a++)
          if (a >= 0 && b >= 0 && a < size && b < size) b * size + a,
    ];
    final a = near.first, b = near.last;
    expect(m.sameWater(a, b, r), isFalse, reason: 'no water by the well');
    expect(w.people.sameWater(m, a, b), isTrue);
    expect(w.people.sameWater(m, b, a), isTrue);
    final far = site + 2 * r + 1;
    w.people.wells.add(
      Well(cell: far, tribe: w.people.tribe!.id, state: Pit.water),
    );
    expect(m.sameWater(site, far, r), isFalse);
    expect(w.people.sameWater(m, site, far), isFalse);
    final river = [
      for (var i = 0; i < size * size; i++)
        if (m.waters.id[i] >= 0) i,
    ].first;
    expect(w.people.sameWater(m, site, river), isFalse);
  });

  test('lava on a well and a pit: both gone in the step, the digging '
      'dropped, where people drink read anew, and the camp on it moves', () {
    final w = _withSite();
    final sites = _diggable(w);
    final site = _dugWet(w);
    final t = w.people.tribe!;
    final other = sites.firstWhere((c) => c != site);
    t.digAt = other;
    w.people.wells.add(Well(cell: other, tribe: t.id, work: 3));
    t.camp = site;
    _stand(w);
    final lava = w.nature.forest.lava;
    lava[site] = 1;
    lava[other] = 1;
    w.people.step(w);
    expect(w.people.wells, isEmpty);
    expect(t.digAt, isNull);
    expect(w.people.drinkOf(w).drinks[site], isFalse);
    for (var k = 0; k < Nature.stepsPerYear && t.camp == site; k++) {
      w.people.step(w);
    }
    expect(t.camp, isNot(site));
  });

  test('with no wells, where people drink is as read without them', () {
    final w = _arrived(Preset.midlands);
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      w.step();
    }
    expect(w.people.wells, isEmpty);
    final m = w.people.mapOf(w);
    expect(w.people.drinkOf(w).steps, DrinkMap.read(m, w.nature.forest).steps);
  });
}

void main() {
  _sites();
  _digs();
  _drinksAt();

  test('a grown one far from a drink adds the step to the need', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final far = _dryAt(w, People.wellDry + 1);
    _standDry(w, far);
    w.people.step(w);
    expect(t.wellTime, closeTo(Nature.stepSeconds, 1e-9));
    _standDry(w, far, far: 2);
    w.people.step(w);
    expect(t.wellTime, closeTo(3 * Nature.stepSeconds, 1e-9));
  });

  test('no need by a drink, of a child, or on the way', () {
    final w = _arrived();
    final t = w.people.tribe!;
    _standDry(w, _dryAt(w, People.wellDry));
    w.people.step(w);
    expect(t.wellTime, 0, reason: 'no farther than wellDry');
    final far = _dryAt(w, People.wellDry + 2);
    _stand(w);
    final size = w.land.size;
    for (final q in t.people.where((q) => q.child)) {
      _put(q, far % size + 0.5, far ~/ size + 0.5);
    }
    w.people.step(w);
    expect(t.wellTime, 0, reason: 'a child');
    _standDry(w, far);
    // On the way to the camp: the tribe moves while one walks to it.
    t.moving = true;
    for (final q in t.people) {
      if (cellAt(q.x, q.y, size) != far) continue;
      q
        ..task = Task.move
        ..tx = t.camp % size + 0.5
        ..ty = t.camp ~/ size + 0.5;
    }
    w.people.step(w);
    expect(t.moving, isTrue);
    expect(t.wellTime, 0, reason: 'moving');
    _standDry(w, far);
    t.route.add(t.camp);
    w.people.step(w);
    expect(t.wellTime, 0, reason: 'on a route');
  });

  test('wells come once, with stone, vessels and the need', () {
    final w = _arrived();
    final t = w.people.tribe!..wellTime = People.wellNeed;
    _stand(w);
    expect(_learnt(w.people.step(w)), isEmpty, reason: 'no stone');
    expect(t.knowsWell, isFalse);
    _stand(w);
    _stone(w);
    // Without vessels no pit lies where a digger works
    // ([People.wellReach]): nothing to learn it for.
    expect(_learnt(w.people.step(w)), isEmpty, reason: 'no vessels');
    expect(t.knowsWell, isFalse);
    _stand(w);
    _vessels(w);
    final notes = _learnt(w.people.step(w));
    expect(notes, hasLength(1));
    expect(t.knowsWell, isTrue);
    expect(t.wellTime, 0);
    expect(t.knowledge.entries.where((k) => k.what == Knowing.well), [
      isA<Known>().having((k) => k.year, 'year', w.year),
    ]);
    t.wellTime = People.wellNeed;
    for (var k = 0; k < 3; k++) {
      _stand(w);
      expect(_learnt(w.people.step(w)), isEmpty);
    }
  });

  test('wells sent by another tribe clear the need that year', () {
    final w = _arrived();
    final t = w.people.tribe!..wellTime = 50;
    w.people.sent.send(t.id, w.year!, Known(Knowing.well, year: w.year!));
    w.people.year(w, w.year!);
    expect(t.knowsWell, isTrue);
    expect(t.wellTime, 0);
    t.wellTime = 30;
    w.people.sent.send(t.id, w.year!, Known(Knowing.well, year: w.year!));
    w.people.year(w, w.year!);
    expect(t.wellTime, 30, reason: 'known before');
  });

  test('the need and the knowing draw nothing', () {
    final a = _arrived(), b = _arrived();
    _stone(a);
    _stone(b);
    _vessels(a);
    _vessels(b);
    a.people.tribe!.wellTime = People.wellNeed;
    for (var k = 0; k < 3; k++) {
      a.people.step(a);
      b.people.step(b);
    }
    expect(a.people.tribe!.knowsWell, isTrue);
    expect(b.people.tribe!.knowsWell, isFalse);
    expect(a.people.random.state, b.people.random.state);
  });

  test('the need and the knowing read back', () {
    final w = _arrived();
    final t = w.people.tribe!;
    expect(t.toJson().containsKey('wellTime'), isFalse);
    t
      ..wellTime = 12.5
      ..knowledge.add(const Known(Knowing.well, year: 9));
    final back = _read(w).people.tribe!;
    expect(back.wellTime, 12.5);
    expect(back.knowsWell, isTrue);
    final json = jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>
      ..remove('wellTime');
    expect(Tribe.fromJson(json).wellTime, 0);
  });
}
