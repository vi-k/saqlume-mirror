import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/fire.dart';
import 'package:saqlume/world/sim/nature/forest.dart';
import 'package:saqlume/world/sim/nature/moves.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_specs.dart';
import 'package:saqlume/world/sim/nature/nature_tally.dart';
import 'package:saqlume/world/sim/nature/pasture.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/nature/volcano.dart';
import 'package:saqlume/world/sim/nature/wildlife.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

final _lands = <(Preset, int), WorldLand>{};

/// [p] as it is, but without fire: no lightning strikes on its own, so a
/// case lights the one fire it looks at by hand.
StartConditions _calm(Preset p) =>
    StartConditions(preset: p, ores: StartConditions.of(p).ores, fire: false);

/// A world's nature stepping on as the world steps it: a year at the end
/// of every [Nature.stepsPerYear] steps.
final class _Life {
  _Life(this.n, this.r, this.land, this.c);

  /// [p]'s nature from [seed], without lightning, after a year of its
  /// first animals: they have landed and found their places.
  factory _Life.of(Preset p, int seed) {
    final c = _calm(p);
    final land = _lands[(p, seed)] ??= World.create(c, seed).land;
    final n = Nature.start(land, c, WorldRandom(seed * 7919 + 17));
    final r = WorldRandom(seed + 101);
    n.arrive(r);
    return _Life(n, r, land, c)..live(Nature.stepsPerYear);
  }

  final Nature n;
  final WorldRandom r;
  final WorldLand land;
  final StartConditions c;
  int steps = 0;
  int year = 1;

  Forest get forest => n.forest;
  Wildlife get wildlife => n.wildlife;

  /// One step, and the year's end when it is due; the fire's note when it
  /// went out on this step.
  FireNote? step() {
    final note = n.step(r).whereType<FireNote>().firstOrNull;
    if (++steps % Nature.stepsPerYear == 0) n.year(year++, r);
    return note;
  }

  void live(int steps) {
    for (var k = 0; k < steps; k++) {
      step();
    }
  }

  /// Steps until the fire goes out, [each] after every step; its note.
  FireNote burnOut({void Function()? each}) {
    for (var k = 0; k < 20 * Nature.stepsPerYear; k++) {
      final note = step();
      each?.call();
      if (n.fire.burning) continue;
      if (note != null) return note;
      fail('a fire of ${n.fire.burnt} trees went out untold');
    }
    fail('the fire never went out');
  }

  /// The grown trees standing now.
  int adults() {
    var n = 0;
    for (var i = 0; i < forest.tree.length; i++) {
      if (forest.adult(i)) n++;
    }
    return n;
  }
}

/// The cells burning now.
List<int> _burning(Forest f) => [
  for (var i = 0; i < f.burn.length; i++)
    if (f.burn[i] > 0) i,
];

/// The cell [a] stands on.
int _cell(Creature a, int size) => a.y.floor() * size + a.x.floor();

void main() {
  const dt = Nature.stepSeconds;

  test('a fire eats about 18 percent of the grown forest', () {
    // Now and then a fire goes out at its first trees: seeds 1, 4 and 9 of
    // the first 20. These five burn their way.
    for (final seed in [2, 3, 5, 6, 7]) {
      final life = _Life.of(Preset.broadleaf, seed);
      final adults = life.adults();
      final tally = life.n.tally;
      life.n.strike(life.r);
      expect(life.n.fire.burning, isTrue, reason: 'seed $seed');
      final note = life.burnOut();
      expect(
        note.trees / adults,
        inInclusiveRange(0.15, 0.20),
        reason: 'seed $seed: ${note.trees} of $adults grown trees burnt',
      );
      expect(life.n.fire.burning, isFalse);
      expect(tally.burntTrees, note.trees);
      expect(tally.burntAnimals, note.animals);
      expect(_burning(life.forest), isEmpty);
    }
  });

  test('each tree burns for a tenth of a year', () {
    for (var seed = 1; seed <= 2; seed++) {
      final life = _Life.of(Preset.broadleaf, seed);
      final size = life.land.size;
      final first = <int, double>{};
      final seen = <int, int>{};
      final out = <int, int>{};
      void look() {
        for (final i in _burning(life.forest)) {
          first.putIfAbsent(i, () => life.forest.burn[i]);
          seen[i] = (seen[i] ?? 0) + 1;
        }
      }

      life.n.strike(life.r);
      look();
      life.burnOut(
        each: () {
          look();
          for (final i in seen.keys) {
            if (life.forest.burn[i] <= 0) out.putIfAbsent(i, () => seen[i]!);
          }
        },
      );
      expect(first, isNotEmpty);
      for (final MapEntry(key: i, value: burn) in first.entries) {
        final at = '(${i % size}, ${i ~/ size})';
        expect(burn, inInclusiveRange(1.5 - dt, 2.5), reason: at);
        // Seen burning after so many steps: its whole burning, give or
        // take the step it caught fire on.
        expect(out[i]! * dt, inInclusiveRange(1.5 - dt, 2.5 + dt), reason: at);
        expect(life.forest.tree[i], isNull, reason: at);
      }
      final mean =
          [for (final s in out.values) s * dt].reduce((a, b) => a + b) /
          out.length;
      expect(mean / Nature.secondsPerYear, closeTo(0.1, 0.03));
    }
  });

  test('burnt ground stays burnt two to four years, cell by cell', () {
    final life = _Life.of(Preset.broadleaf, 2);
    final burnt = <int>{};
    life.n.strike(life.r);
    burnt.addAll(_burning(life.forest));
    // Without a year's end: every tree that burnt has burnt in the same
    // year.
    for (var k = 0; life.n.fire.burning; k++) {
      expect(k, lessThan(20 * Nature.stepsPerYear));
      life.n.step(life.r);
      burnt.addAll(_burning(life.forest));
    }
    final f = life.forest, p = life.n.pasture;
    final grass = natureSpecs[Preset.broadleaf]!.grass;

    /// The grass a burnt cell keeps: 0.15 of its own, meadow or sand.
    double ashGrass(int i) =>
        0.15 * (p.habitat[i] == Habitat.sand ? 0.2 : grass);
    expect(burnt.length, greaterThan(50));
    // The years of each cell's ash: two, three or four, each as often.
    final years = {for (final i in burnt) i: f.ash[i]};
    for (final i in burnt) {
      expect(years[i], isIn(const [2.0, 3.0, 4.0]));
      expect(f.tree[i], isNull);
      expect(p.grassMax[i], closeTo(ashGrass(i), 1e-9), reason: 'cell $i');
    }
    for (final a in const [2.0, 3.0, 4.0]) {
      expect(
        years.values.where((v) => v == a).length,
        greaterThan(burnt.length / 4),
        reason: '$a years',
      );
    }
    for (var y = 1; y <= Fire.ashMost; y++) {
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        life.n.step(life.r);
      }
      life.n.year(y, life.r);
      for (final i in burnt) {
        if (y < years[i]!) {
          expect(f.ash[i], greaterThan(0), reason: 'year $y');
          expect(f.tree[i], isNull, reason: 'year $y: nothing grows on ash');
          expect(p.grassMax[i], closeTo(ashGrass(i), 1e-9), reason: '$i');
        } else {
          expect(f.ash[i], 0, reason: 'year $y');
        }
      }
    }
    var meadow = 0;
    for (final i in burnt) {
      if (f.tree[i] == null && p.grassMax[i] == grass) meadow++;
    }
    expect(meadow, greaterThan(burnt.length ~/ 2), reason: 'the grass is back');
  });

  test('animals flee the smoke and some die in the flames', () {
    var died = 0, fled = 0;
    // Animal-steps in the fire, and deaths of those, of climbers and not.
    final caught = <bool, int>{}, lost = <bool, int>{};
    for (var seed = 1; seed <= 5; seed++) {
      final life = _Life.of(Preset.broadleaf, seed);
      final size = life.land.size;
      final f = life.forest;
      final inForest = [
        for (final a in life.wildlife.all)
          if (!a.hidden && f.wooded(_cell(a, size))) a,
      ].length;
      life.n.strike(life.r);
      // Steps in a row each animal has stood in the fire, and on which
      // burning cell.
      final inFire = <Creature, int>{};
      final onCell = <Creature, ({int cell, int steps})>{};
      final note = life.burnOut(
        each: () {
          final alive = {...life.wildlife.all};
          for (final a in inFire.keys) {
            if (!alive.contains(a)) {
              lost.update(a.species.trees, (v) => v + 1, ifAbsent: () => 1);
            }
          }
          inFire.removeWhere((a, _) => !alive.contains(a));
          for (final a in alive) {
            if (a.fleeing) fled++;
            final cell = _cell(a, size);
            if (a.hidden || !(f.burn[cell] > 0)) {
              inFire.remove(a);
              onCell.remove(a);
              continue;
            }
            inFire[a] = (inFire[a] ?? 0) + 1;
            final was = onCell[a];
            final steps = was?.cell == cell ? was!.steps + 1 : 1;
            onCell[a] = (cell: cell, steps: steps);
            caught.update(a.species.trees, (v) => v + 1, ifAbsent: () => 1);
            // The living do not stay in the flames: they are off a burning
            // cell within the longest a tree burns, give or take its steps.
            expect(
              steps * dt,
              lessThanOrEqualTo(2.5 + 2 * dt),
              reason: 'seed $seed: ${a.species.name} stays in the fire',
            );
            // In a row they may run longer, through a fire that keeps
            // catching the trees ahead of them, but not much: 2.76 at
            // most on these five fires.
            expect(
              inFire[a]! * dt,
              lessThanOrEqualTo(3.5),
              reason: 'seed $seed: ${a.species.name} runs in the fire',
            );
          }
        },
      );
      died += note.animals;
      expect(
        note.animals,
        lessThanOrEqualTo(inForest / 3),
        reason: 'seed $seed: ${note.animals} died of $inForest in the forest',
      );
      for (final a in life.wildlife.all) {
        expect(a.fleeing, isFalse, reason: 'the fire is out');
        expect(f.burn[_cell(a, size)], 0);
      }
    }
    expect(died, greaterThan(0), reason: 'some die in the flames');
    expect(fled, greaterThan(0), reason: 'some flee the smoke');
    // Of those standing in the fire a step, the squirrels die more often.
    final climbers = (lost[true] ?? 0) / caught[true]!;
    final walkers = (lost[false] ?? 0) / caught[false]!;
    expect(climbers, greaterThan(walkers), reason: '$lost of $caught');
  });

  test('an animal with water straight ahead runs along the shore', () {
    // On the narrowest volcanic island a herd stood on a strip of shore,
    // the fire on one side and the sea on the other, and burnt where it
    // stood: the way straight from the flames ran into the water.
    final life = _Life.of(Preset.volcanicIsland, 3);
    final n = life.land.size, land = life.wildlife.map.land;
    final closed = life.n.pasture.closed;
    bool stand(int x, int y) =>
        x >= 0 &&
        y >= 0 &&
        x < n &&
        y < n &&
        land[y * n + x] &&
        !closed[y * n + x];
    // A cell with the fire east of it, water four cells west of it, and
    // dry land four cells north or south of it.
    final at = [
      for (var y = 0; y < n; y++)
        for (var x = 1; x < n - 1; x++)
          if (stand(x, y) &&
              stand(x + 1, y) &&
              !stand(x - 4, y) &&
              x - 4 >= 0 &&
              !land[y * n + x - 4] &&
              (stand(x, y - 4) || stand(x, y + 4)))
            (x, y),
    ].first;
    final (x, y) = at;
    final a = life.wildlife.all.firstWhere((a) => !a.hidden)
      ..x = x + 0.5
      ..y = y + 0.5
      ..fleeing = true;
    final fire = y * n + x + 1;
    Fire.flee(
      life.wildlife,
      life.n.pasture,
      dt,
      life.r,
      danger: (i) => i == fire,
      kill: (_) => fail('none dies out of the fire'),
    );
    expect(stand(a.tx.floor(), a.ty.floor()), isTrue, reason: 'on dry land');
    // It runs four cells, not back towards the fire.
    expect(a.tx, lessThanOrEqualTo(a.x + 1e-9));
    expect(
      (a.tx - a.x) * (a.tx - a.x) + (a.ty - a.y) * (a.ty - a.y),
      closeTo(16, 1e-6),
    );
    expect(a.home, (a.tx.floor(), a.ty.floor()));
  });

  test('the forest comes back after a fire', () {
    // Seeds whose fire burns its way, as above.
    for (final seed in [2, 3, 5]) {
      final life = _Life.of(Preset.broadleaf, seed);
      final start = life.forest.share();
      life.n.strike(life.r);
      life.burnOut();
      final burnt = life.forest.share();
      expect(burnt, lessThan(start * 0.9), reason: 'seed $seed: the fire bit');
      life.live(200 * Nature.stepsPerYear);
      expect(
        life.forest.share(),
        greaterThanOrEqualTo(start * 0.9),
        reason:
            'seed $seed: from $start to $burnt, after 200 years '
            '${life.forest.share()}',
      );
    }
  });

  test('no fire without fire', () {
    for (final p in Preset.values) {
      final spec = natureSpecs[p]!;
      final c = _calm(p);
      final r = WorldRandom(p.index + 1);
      var strikes = 0;
      for (var y = 1; y <= 2000; y++) {
        if (Fire.lightning(y, spec, c.hasFire, r)) strikes++;
      }
      if (c.hasFire) {
        // The volcano gives fire whatever the choice.
        expect(p, Preset.volcanicIsland);
        expect(strikes, greaterThan(0), reason: p.name);
      } else {
        expect(strikes, 0, reason: p.name);
        expect(r.state, WorldRandom(p.index + 1).state, reason: p.name);
      }
    }
  });

  test("the end of a year asks the world's fire", () {
    // The steppe, lightning in 150 years on average: with fire the years
    // come to a strike; without, as many years strike nothing.
    final c = StartConditions.of(Preset.steppe);
    final land = World.create(c, 3).land;
    Nature start(StartConditions c) =>
        Nature.start(land, c, WorldRandom(3 * 7919 + 17))
          ..arrive(WorldRandom(5));
    final fire = start(c);
    final r = WorldRandom(104);
    var y = 1;
    while (!fire.fire.burning) {
      expect(y, lessThan(1500), reason: 'no lightning in $y years');
      fire.year(y++, r);
    }
    final calm = start(_calm(Preset.steppe));
    final q = WorldRandom(104);
    for (var k = 1; k < y; k++) {
      calm.year(k, q);
      expect(calm.fire.burning, isFalse, reason: 'year $k');
    }
  });

  test('lightning strikes about once in its years where there is fire', () {
    for (final p in [Preset.taiga, Preset.broadleaf, Preset.desert]) {
      final spec = natureSpecs[p]!;
      final r = WorldRandom(p.index + 7);
      var strikes = 0;
      const years = 30000;
      for (var y = 1; y <= years; y++) {
        if (Fire.lightning(y, spec, true, r)) strikes++;
      }
      expect(
        strikes,
        closeTo(years / spec.lightningYears, years / spec.lightningYears / 4),
        reason: p.name,
      );
    }
  });

  test('the end of a year strikes when lightning falls', () {
    // Taiga with fire: a fire in 150 years on average.
    final c = StartConditions.of(Preset.taiga);
    final land = World.create(c, 3).land;
    final n = Nature.start(land, c, WorldRandom(3 * 7919 + 17));
    final r = WorldRandom(104);
    n.arrive(r);
    var y = 1;
    while (!n.fire.burning) {
      expect(y, lessThan(1500), reason: 'no lightning in $y years');
      n.year(y++, r);
    }
    expect(_burning(n.forest), hasLength(1));
  });

  test('every fire is told as it goes out, however small', () {
    for (var seed = 1; seed <= 4; seed++) {
      for (final left in [0, 1, 8]) {
        final life = _Life.of(Preset.broadleaf, seed);
        final fire = life.n.fire;
        life.n.strike(life.r);
        // Lit, it may set at most so many more alight.
        fire.left = left;
        FireNote? note;
        for (var k = 0; fire.burning; k++) {
          expect(k, lessThan(20 * Nature.stepsPerYear));
          note = life.step() ?? note;
        }
        expect(fire.burnt, inInclusiveRange(1, left + 1));
        expect(note, FireNote(fire.burnt, fire.killed), reason: '$seed');
      }
    }
  });

  test("the volcano's fires are the volcano's, lightning's lightning's", () {
    final c = StartConditions.of(Preset.volcanicIsland);
    final land = World.create(c, 3).land;
    final n = Nature.start(land, c, WorldRandom(3 * 7919 + 17));
    final r = WorldRandom(104);
    n.arrive(r);
    // The island's lightning lights no fire: it wakes the volcano.
    var y = 1;
    while (n.volcano.phase == VolcanoPhase.quiet) {
      expect(y, lessThan(2000), reason: 'no lightning in $y years');
      n.year(y++, r);
    }
    expect(n.fire.burning, isFalse);
    // A fire of the volcano's, as its lava lights one, here lit by hand.
    n.fire.strike(n.forest, n.wildlife, r, cause: FireCause.volcano);
    expect(n.fire.burning, isTrue);
    expect(n.fire.cause, FireCause.volcano);
    // Written and read back mid-burn, the fire stays the volcano's.
    final json = jsonDecode(jsonEncode(n.fire.toJson())) as Map;
    expect(json['cause'], 'volcano');
    expect(
      Fire.fromJson(json.cast<String, Object?>()).cause,
      FireCause.volcano,
    );
    FireNote? note;
    for (var k = 0; note == null; k++) {
      expect(k, lessThan(20 * Nature.stepsPerYear));
      note = n.step(r).whereType<FireNote>().firstOrNull;
    }
    expect(note.cause, FireCause.volcano);
    expect(note.args['cause'], 'volcano');

    // Lit by hand, even there, it is lightning's, and written as before
    // fires had causes.
    n.strike(r);
    expect(n.fire.burning, isTrue);
    expect(n.fire.cause, FireCause.lightning);
    final lit = n.fire.toJson();
    expect(lit.containsKey('cause'), isFalse);
    expect(Fire.fromJson(lit).cause, FireCause.lightning);
  });

  test('a lightning fire draws as before', () {
    // Taken on seed 1 before the flight from the flames was shared with
    // the volcano's lava (.git/wip/2026-10-29-fire-before.json), again
    // when only a grown tree's place went to a young one and again when
    // a fleeing animal turned aside from water: the cells whose ash came
    // up, step by step, each step's in the order of the map, folded into
    // a hash, with their count, the first and the last.
    const before = {
      Preset.taiga: (
        cells: 622,
        first: 10252,
        last: 7875,
        hash: 0xbba5252e,
        burnt: 622,
        killed: 24,
      ),
      Preset.broadleaf: (
        cells: 513,
        first: 6481,
        last: 5658,
        hash: 0x16ff1679,
        burnt: 513,
        killed: 6,
      ),
    };
    for (final MapEntry(key: p, value: was) in before.entries) {
      // As the record was taken: [_Life.of] of seed 1, but its steps drawn
      // from a random of 101.
      final c = _calm(p);
      final land = _lands[(p, 1)] ??= World.create(c, 1).land;
      final n = Nature.start(land, c, WorldRandom(1 * 7919 + 17));
      final r = WorldRandom(101);
      n.arrive(r);
      final life = _Life(n, r, land, c)..live(Nature.stepsPerYear);
      final f = life.forest;
      final seen = <int>{};
      final cells = <int>[];
      life.n.strike(life.r);
      final note = life.burnOut(
        each: () {
          for (var i = 0; i < f.ash.length; i++) {
            if (f.ash[i] > 0 && seen.add(i)) cells.add(i);
          }
        },
      );
      var hash = 0;
      for (final i in cells) {
        hash = (hash * 31 + i) & 0xFFFFFFFF;
      }
      expect(
        (
          cells: cells.length,
          first: cells.first,
          last: cells.last,
          hash: hash,
          burnt: note.trees,
          killed: note.animals,
        ),
        was,
        reason: p.name,
      );
    }
  });

  test('igniteAt lights the tree it is given', () {
    final life = _Life.of(Preset.broadleaf, 3);
    final f = life.forest, fire = life.n.fire;
    final grown = [
      for (var i = 0; i < f.tree.length; i++)
        if (f.adult(i)) i,
    ];
    final young = [
      for (var i = 0; i < f.tree.length; i++)
        if (f.tree[i] != null && !f.adult(i)) i,
    ];
    final at = grown[grown.length ~/ 2];
    // No grown tree there, no fire.
    fire.igniteAt(
      young.first,
      f,
      life.wildlife,
      life.r,
      cause: FireCause.volcano,
    );
    expect(fire.burning, isFalse);
    fire.igniteAt(at, f, life.wildlife, life.r, cause: FireCause.volcano);
    expect(fire.burning, isTrue);
    expect(fire.cause, FireCause.volcano);
    expect(_burning(f), [at]);
    // It is to eat the share of the grown trees, the first among them.
    expect(fire.left, (grown.length * Fire.share + 0.5).floor() - 1);
    // While it burns another is not lit, and nothing is drawn.
    final state = life.r.state;
    fire.igniteAt(
      grown.first,
      f,
      life.wildlife,
      life.r,
      cause: FireCause.lightning,
    );
    expect(_burning(f), [at]);
    expect(fire.cause, FireCause.volcano);
    expect(life.r.state, state);
    final note = life.burnOut();
    expect(note.cause, FireCause.volcano);
    expect(note.trees, greaterThan(1));
  });

  test("a hearth's fire is the hearth's and names its tribe", () {
    final life = _Life.of(Preset.broadleaf, 3);
    final f = life.forest, fire = life.n.fire, tally = life.wildlife.tally;
    final at = [
      for (var i = 0; i < f.tree.length; i++)
        if (f.adult(i)) i,
    ].first;
    final trees = tally.burntTrees;
    fire.igniteAt(
      at,
      f,
      life.wildlife,
      life.r,
      cause: FireCause.hearth,
      tribe: 'Ая',
    );
    expect(fire.cause, FireCause.hearth);
    expect(fire.tribe, 'Ая');
    expect(tally.hearthFires, 1);
    // Written and read back mid-burn, it stays the hearth's and the tribe's.
    final json = jsonDecode(jsonEncode(fire.toJson())) as Map;
    expect(json['cause'], 'hearth');
    expect(json['tribe'], 'Ая');
    final read = Fire.fromJson(json.cast<String, Object?>());
    expect(read.cause, FireCause.hearth);
    expect(read.tribe, 'Ая');
    final note = life.burnOut();
    expect(note.cause, FireCause.hearth);
    expect(note.tribe, 'Ая');
    expect(note.args['cause'], 'hearth');
    expect(note.args['tribe'], 'Ая');
    expect(tally.hearthTrees, note.trees);
    expect(tally.burntTrees - trees, note.trees);

    // A fire of lightning after it names no tribe, writes none and counts
    // nothing to the hearths.
    life.n.strike(life.r);
    expect(fire.burning, isTrue);
    expect(fire.tribe, isNull);
    expect(fire.toJson().containsKey('tribe'), isFalse);
    final lit = life.burnOut();
    expect(lit.tribe, isNull);
    expect(lit.args.containsKey('tribe'), isFalse);
    expect(tally.hearthTrees, note.trees);
    expect(tally.hearthFires, 1);
  });

  test('a fire written before tribes were names none', () {
    final fire = Fire.fromJson({
      'left': 3,
      'burnt': 1,
      'killed': 0,
      'burning': true,
      'cause': 'volcano',
    });
    expect(fire.cause, FireCause.volcano);
    expect(fire.tribe, isNull);
  });

  test('a fire written mid-way burns on as the one that was written', () {
    final life = _Life.of(Preset.broadleaf, 4);
    life.n.strike(life.r);
    // Until the first trees burnt out and animals flee.
    for (
      var k = 0;
      life.n.fire.burnt == 0 || !life.wildlife.all.any((a) => a.fleeing);
      k++
    ) {
      expect(k, lessThan(40));
      life.step();
    }
    expect(life.n.fire.burning, isTrue);
    expect(life.n.fire.burnt, greaterThan(0));
    expect(life.wildlife.all.any((a) => a.fleeing), isTrue);

    final n = life.n;
    final json = jsonDecode(
      jsonEncode({
        'forest': n.forest.toJson(),
        'pasture': n.pasture.toJson(),
        'wildlife': n.wildlife.toJson(),
        'fire': n.fire.toJson(),
      }),
    ) as Map<String, Object?>;
    Map<String, Object?> part(String key) => json[key]! as Map<String, Object?>;
    final forest = Forest.fromJson(part('forest'), life.land, life.c, n.map);
    final pasture = Pasture.fromJson(
      part('pasture'),
      life.land,
      life.c,
      n.map,
      forest,
    );
    final tally = NatureTally();
    final wildlife = Wildlife.fromJson(
      part('wildlife'),
      n.map,
      pasture,
      forest,
      life.c,
      tally,
    );
    final fire = Fire.fromJson(part('fire'));
    final r = WorldRandom.fromState(life.r.state);

    String state(Forest f, Pasture p, Wildlife w, Fire fire, WorldRandom r) =>
        jsonEncode({
          'forest': f.toJson(),
          'pasture': p.toJson(),
          'wildlife': w.toJson(),
          'fire': fire.toJson(),
          'random': r.state,
        });

    // Both step as Nature.step does: the fire, the grass, the animals.
    FireNote? stepCopy() {
      final note = fire.step(forest, pasture, wildlife, dt, r);
      pasture.regrow(dt);
      stepCreatures(wildlife, dt, r);
      return note;
    }

    FireNote? a, b;
    for (var k = 0; a == null; k++) {
      expect(k, lessThan(20 * Nature.stepsPerYear));
      a = n.step(life.r).whereType<FireNote>().firstOrNull;
      b = stepCopy();
      expect(
        state(forest, pasture, wildlife, fire, r),
        state(n.forest, n.pasture, n.wildlife, n.fire, life.r),
        reason: 'step $k',
      );
    }
    expect(b, a);
    expect(fire.burning, isFalse);
  });

  test('animals flee fire tick for tick as before', () {
    // Taken before the flight from danger was shared with people
    // ([Fire.fleeTarget]): the place, goal and flight of every animal,
    // step by step through a lightning fire and through an eruption,
    // folded into an FNV-1a hash, with the steps.
    const before = {
      (Preset.broadleaf, 'fire'): (steps: 40, hash: 0x16f72c13),
      (Preset.taiga, 'fire'): (steps: 33, hash: 0xd95c5875),
      (Preset.volcanicIsland, 'lava'): (steps: 119, hash: 0xcf2456f2),
    };
    final got = <(Preset, String), ({int steps, int hash})>{};
    for (final (p, what) in before.keys) {
      final life = _Life.of(p, 1);
      if (what == 'fire') {
        life.n.strike(life.r);
      } else {
        life.n.volcano.wake(life.wildlife, life.n.pasture, life.r, now: true);
      }
      var hash = 0x811C9DC5, steps = 0, fled = 0;
      void fold(int v) {
        for (var k = 0; k < 4; k++) {
          hash = ((hash ^ ((v >> (8 * k)) & 0xFF)) * 0x01000193) & 0xFFFFFFFF;
        }
      }

      bool on() => life.n.fire.burning || life.n.volcano.active;
      do {
        life.step();
        steps++;
        for (final a in life.wildlife.all) {
          for (final v in [a.x, a.y, a.tx, a.ty]) {
            fold((v * 1e6).round());
          }
          fold(a.fleeing ? 1 : 0);
          if (a.fleeing) fled++;
        }
      } while (on() && steps < 20 * Nature.stepsPerYear);
      expect(fled, greaterThan(0), reason: '$p: none fled');
      got[(p, what)] = (steps: steps, hash: hash);
    }
    expect(got, before);
  });

  test('fleeTarget runs from danger to open land, and is still where none '
      'is near', () {
    const size = 20;
    // A burning cell two to the west of a fleeing one.
    bool danger(int i) => i == 10 * size + 8;
    final r = WorldRandom(5);
    final to = Fire.fleeTarget(
      10.5,
      10.5,
      size,
      danger,
      (_) => true,
      r,
      fleeing: true,
      dt: dt,
    )!;
    expect(to.x, closeTo(14.5, 1e-9));
    expect(to.y, closeTo(10.5, 1e-9));
    expect(to.axis, StepAxis.x);
    // Water straight ahead: aside, as near to straight as it can.
    final aside = Fire.fleeTarget(
      10.5,
      10.5,
      size,
      danger,
      (i) => i % size < 14,
      r,
      fleeing: true,
      dt: dt,
    )!;
    // Half aside: four cells off at 45 degrees.
    expect(aside.x, closeTo(10.5 + 4 * math.sqrt1_2, 1e-9));
    expect((aside.y - 10.5).abs(), closeTo(4 * math.sqrt1_2, 1e-9));
    // None near: nothing, and nothing drawn.
    final state = r.state;
    expect(
      Fire.fleeTarget(
        1.5,
        1.5,
        size,
        danger,
        (_) => true,
        r,
        fleeing: false,
        dt: dt,
      ),
      isNull,
    );
    expect(r.state, state);
    // Shut in all round: nowhere.
    expect(
      Fire.fleeTarget(
        10.5,
        10.5,
        size,
        danger,
        (_) => false,
        r,
        fleeing: true,
        dt: dt,
      ),
      isNull,
    );
  });

  test('fleeTarget runs first where it keeps, else where it is open', () {
    const size = 20;
    bool danger(int i) => i == 10 * size + 8;
    final r = WorldRandom(5);
    // Straight on it would not keep: half aside, though straight is open.
    final kept = Fire.fleeTarget(
      10.5,
      10.5,
      size,
      danger,
      (_) => true,
      r,
      fleeing: true,
      dt: dt,
      keep: (i) => i % size < 14,
    )!;
    expect(kept.x, closeTo(10.5 + 4 * math.sqrt1_2, 1e-9));
    expect((kept.y - 10.5).abs(), closeTo(4 * math.sqrt1_2, 1e-9));
    // Nowhere it keeps: straight on, as without it.
    final open = Fire.fleeTarget(
      10.5,
      10.5,
      size,
      danger,
      (_) => true,
      r,
      fleeing: true,
      dt: dt,
      keep: (_) => false,
    )!;
    expect(open.x, closeTo(14.5, 1e-9));
    expect(open.y, closeTo(10.5, 1e-9));
    // Kept but shut straight on: aside, where it is open too.
    final shut = Fire.fleeTarget(
      10.5,
      10.5,
      size,
      danger,
      (i) => i != 10 * size + 14,
      r,
      fleeing: true,
      dt: dt,
      keep: (_) => true,
    )!;
    expect(shut.x, closeTo(10.5 + 4 * math.sqrt1_2, 1e-9));
    expect((shut.y - 10.5).abs(), closeTo(4 * math.sqrt1_2, 1e-9));
    // The same draws with it as without it.
    final a = WorldRandom(9), b = WorldRandom(9);
    Fire.fleeTarget(
      10.5,
      10.5,
      size,
      danger,
      (_) => true,
      a,
      fleeing: false,
      dt: dt,
    );
    Fire.fleeTarget(
      10.5,
      10.5,
      size,
      danger,
      (_) => true,
      b,
      fleeing: false,
      dt: dt,
      keep: (i) => i % size < 14,
    );
    expect(b.state, a.state);
  });
}
