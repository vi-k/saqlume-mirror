import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/moves.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/nature/nature_specs.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

final _lands = <(Preset, int), WorldLand>{};

const _year = Nature.secondsPerYear;

/// [p]'s nature from [seed]: land, start forest and pasture, no animals.
Nature _start(Preset p, int seed) {
  final c = StartConditions.of(p);
  final land = _lands[(p, seed)] ??= World.create(c, seed).land;
  return Nature.start(land, c, WorldRandom(seed * 7919 + 17));
}

/// [_start] with its first animals.
({Nature n, WorldRandom r}) _populated(Preset p, int seed) {
  final n = _start(p, seed);
  final r = WorldRandom(seed + 101);
  n.arrive(r);
  return (n: n, r: r);
}

int _cell(Nature n, double x, double y) => y.floor() * n.map.size + x.floor();

/// Whether every cell of the [radius] square round [i] is land animals
/// may stand on.
bool _openRound(Nature n, int i, int radius) {
  final size = n.map.size, x = i % size, y = i ~/ size;
  for (var dy = -radius; dy <= radius; dy++) {
    for (var dx = -radius; dx <= radius; dx++) {
      final a = x + dx, b = y + dy;
      if (a < 0 || b < 0 || a >= size || b >= size) return false;
      final j = b * size + a;
      if (!n.map.land[j] || n.pasture.closed[j]) return false;
    }
  }
  return true;
}

/// A grown animal of kind [s] standing visible in the middle of cell [i].
Creature _put(Nature n, Species s, int i, {Creature? lead, double age = 5}) {
  final w = n.wildlife;
  final size = n.map.size;
  final x = i % size + 0.5, y = i ~/ size + 0.5;
  final a = Creature(
    id: w.newId(),
    species: s,
    x: x,
    y: y,
    home: (i % size, i ~/ size),
    age: age,
    life: s.life,
    lead: lead,
  );
  w.add(a);
  return a;
}

/// The way between cells [from] and [to] of [n], [p]'s nature from [seed].
typedef _Crossing = ({Nature n, Preset p, int seed, int from, int to});

/// A straight way across fresh water [least] to [most] cells wide, with
/// two cells of open land on each bank, on [p]'s land from [seed]: the
/// widest of them for a [most] of three or less, else the narrowest.
_Crossing? _crossing(Preset p, int seed, int least, int most) {
  final n = _start(p, seed);
  final size = n.map.size;
  bool open(int x, int y) =>
      x >= 0 &&
      y >= 0 &&
      x < size &&
      y < size &&
      n.map.land[y * size + x] &&
      !n.pasture.closed[y * size + x];
  _Crossing? found;
  var width = 0;
  for (final (dx, dy) in const [(1, 0), (0, 1)]) {
    for (var i = 0; i < size * size; i++) {
      final x = i % size, y = i ~/ size;
      if (!open(x, y) || !open(x - dx, y - dy)) continue;
      for (var w = 1; w <= most; w++) {
        final wx = x + dx * w, wy = y + dy * w;
        if (wx >= size || wy >= size || !n.map.fresh[wy * size + wx]) break;
        final ex = wx + dx, ey = wy + dy;
        if (w < least || !open(ex, ey) || !open(ex + dx, ey + dy)) continue;
        if (most > 3 && _leastWater(n, x, y, ex, ey) <= 3) continue;
        if (found == null || (most <= 3 ? w > width : w < width)) {
          width = w;
          found = (n: n, p: p, seed: seed, from: i, to: ey * size + ex);
        }
      }
    }
  }
  return found;
}

/// The fewest cells not land on a way along the axes from cell ([x0],
/// [y0]) to any cell within two of ([x1], [y1]), one axis and then the
/// other.
int _leastWater(Nature n, int x0, int y0, int x1, int y1) {
  final size = n.map.size;
  int wet(int x, int y) =>
      x < 0 || y < 0 || x >= size || y >= size || !n.map.land[y * size + x]
      ? 1
      : 0;
  var least = 1 << 30;
  for (var ty = y1 - 2; ty <= y1 + 2; ty++) {
    for (var tx = x1 - 2; tx <= x1 + 2; tx++) {
      var alongX = 0, alongY = 0;
      for (var x = x0; x != tx;) {
        x += (tx - x).sign;
        alongX += wet(x, y0);
      }
      for (var y = y0; y != ty;) {
        y += (ty - y).sign;
        alongX += wet(tx, y);
        alongY += wet(x0, y);
      }
      for (var x = x0; x != tx;) {
        x += (tx - x).sign;
        alongY += wet(x, ty);
      }
      least = math.min(least, math.min(alongX, alongY));
    }
  }
  return least;
}

/// Whether an animal of kind [s] on [c]'s near bank, following a leader
/// of its kind that rests on the far bank, gets across within 300 steps
/// of a fresh nature of [c]'s world; a walker never stands in the water
/// on the way.
bool _follow(_Crossing c, Species s) {
  final n = _start(c.p, c.seed);
  final lead = _put(n, s, c.to)..rest = 1e6;
  final a = _put(n, s, c.from, lead: lead)..rest = 0.01;
  final r = WorldRandom(5);
  final size = n.map.size;
  final (tx, ty) = (c.to % size, c.to ~/ size);
  for (var step = 0; step < 300; step++) {
    n.step(r);
    final i = _cell(n, a.x, a.y);
    if (s.swim == 0) expect(n.map.land[i], isTrue);
    if ((a.x.floor() - tx).abs() <= 1 && (a.y.floor() - ty).abs() <= 1) {
      return true;
    }
  }
  return false;
}

/// The land cells of [n] on the edge of the map with no land on any of
/// their four sides: a walker, a side at a time, never leaves one.
List<int> _shut(Nature n) {
  final m = n.map, size = m.size;
  bool land(int x, int y) =>
      x >= 0 && y >= 0 && x < size && y < size && m.land[y * size + x];
  return [
    for (var i = 0; i < size * size; i++)
      if (m.land[i] &&
          m.edge[i] &&
          !land(i % size + 1, i ~/ size) &&
          !land(i % size - 1, i ~/ size) &&
          !land(i % size, i ~/ size + 1) &&
          !land(i % size, i ~/ size - 1))
        i,
  ];
}

void main() {
  test('the first animals drop onto land', () {
    final (:n, r: _) = _populated(Preset.broadleaf, 3);
    final w = n.wildlife;
    final spec = natureSpecs[Preset.broadleaf]!;
    for (final s in [...spec.grazers.keys, ...spec.hunters.keys]) {
      expect(w.all.where((a) => a.species == s), isNotEmpty, reason: '$s');
    }
    for (final a in w.all) {
      final i = _cell(n, a.x, a.y);
      expect(n.map.land[i], isTrue, reason: '${a.species} ${a.id} on $i');
      expect(a.drop, isTrue);
      expect(a.hidden, isTrue);
    }
    // Their places are far from random: hunters by their prey, herds on
    // their own ground.
    for (final a in w.all) {
      expect(
        n.pasture.fit(a.species, a.home.$2 * n.map.size + a.home.$1),
        greaterThan(0),
        reason: '${a.species} ${a.id}',
      );
    }
  });

  test('newcomers step in only where they can walk to their place', () {
    // The savanna of seed 1 has a cell on the edge of the map shut on its
    // four sides and open only at a corner: walking a side at a time,
    // newcomers who stepped in there stood in it for good, thirsty
    // (`docs/records/2026-11-01-stuck-drinkers-report.md`).
    final n = _start(Preset.savanna, 1);
    final m = n.map, size = m.size;
    final shut = _shut(n);
    expect(shut, isNotEmpty);
    final w = n.wildlife, r = WorldRandom(3);
    for (final s in [Species.zebra, Species.elephant, Species.lion]) {
      final pieces = m.piecesFor(s.swim);
      expect(arrive(w, s, 4000, r), greaterThan(0), reason: '$s');
      for (final a in w.all) {
        final i = _cell(n, a.x, a.y);
        expect(shut, isNot(contains(i)), reason: '${a.species} ${a.id}');
        expect(
          pieces.id[a.home.$2 * size + a.home.$1],
          pieces.id[i],
          reason: '${a.species} ${a.id}',
        );
      }
    }
  });

  test('a thirsty animal shut in on the edge goes off to look for water', () {
    // One already there, as in a world written before newcomers kept off
    // such a cell, stood in it thirsty for good.
    final n = _start(Preset.savanna, 1);
    final elephant = _put(n, Species.elephant, _shut(n).first)
      ..thirst = 2 * _year
      ..thirstAt = _year;
    final r = WorldRandom(3);
    for (
      var step = 0;
      step < 300 && n.wildlife.all.contains(elephant);
      step++
    ) {
      n.step(r);
    }
    expect(n.wildlife.all, isNot(contains(elephant)));
    expect(n.tally.leftForWater[Species.elephant], 1);
  });

  test('a hunter far from its place does not stand in a corner', () {
    // On the savanna of seed 2 the cell (75, 85) lies on the edge of the
    // map, with rock to its west: the cell nearest a place far to the west
    // is the corner (74, 86), which a walker, a side at a time, never
    // reaches. A crocodile on its way to its bank stood there 18 years,
    // thirsty, until it starved
    // (`docs/records/2026-11-01-croc-corner-report.md`).
    final n = _start(Preset.savanna, 2);
    final size = n.map.size;
    int at(int x, int y) => y * size + x;
    expect(n.map.land[at(75, 85)], isTrue);
    expect(n.map.land[at(74, 85)], isFalse);
    expect(n.map.inside[at(75, 86)], isFalse);
    expect(n.map.land[at(74, 86)], isTrue);
    final croc = _put(n, Species.crocodile, at(75, 85))..home = (48, 82);
    final r = WorldRandom(3);
    for (
      var step = 0;
      step < 200 && _cell(n, croc.x, croc.y) == at(75, 85);
      step++
    ) {
      n.step(r);
    }
    expect(_cell(n, croc.x, croc.y), isNot(at(75, 85)));
  });

  test('herds stay together', () {
    final (:n, :r) = _populated(Preset.broadleaf, 3);
    final w = n.wildlife;
    var checked = 0, near = 0;
    // The step each animal was last run at by a hunter.
    final chased = <int, int>{};
    for (var step = 0; step < 2000; step++) {
      n.step(r);
      for (final q in w.all) {
        if (!q.hunting) continue;
        for (final a in w.all) {
          if (math.sqrt(math.pow(q.x - a.x, 2) + math.pow(q.y - a.y, 2)) < 4) {
            chased[a.id] = step;
          }
        }
      }
      for (final a in w.all) {
        final lead = a.lead;
        if (lead == null || a.species.hunter || a.leaving) continue;
        // One a hunter ran at fled away from its herd, as it should, and
        // takes a while to come back.
        if (step - (chased[a.id] ?? -1000) < 40) continue;
        final d = math.sqrt(
          math.pow(a.x - lead.x, 2) + math.pow(a.y - lead.y, 2),
        );
        // The sketch's herds string out now and then: a follower rests
        // while its leader walks on twice. Most of the time they keep
        // within 4 cells, and none ever strays but from a hunter.
        expect(d, lessThan(12), reason: '${a.species} at $step');
        if (d <= 4) near++;
        checked++;
      }
    }
    expect(checked, greaterThan(1000));
    expect(near / checked, greaterThan(0.95));
  });

  test('animals walk along the axes', () {
    final (:n, :r) = _populated(Preset.broadleaf, 3);
    final w = n.wildlife;
    var moved = 0;
    for (var step = 0; step < 300; step++) {
      n.step(r);
      for (final a in w.all) {
        final dx = (a.x - a.px).abs(), dy = (a.y - a.py).abs();
        // Arriving, an animal settles on its very target: a hundredth of
        // a cell at most, the sketch's "there".
        expect(
          math.min(dx, dy),
          lessThanOrEqualTo(0.01),
          reason: '${a.species} ${a.id} at $step: $dx, $dy',
        );
        if (dx + dy > 0.01) moved++;
      }
    }
    expect(moved, greaterThan(10000));
  });

  test('walkers do not cross water, swimmers cross a river', () {
    final (:n, :r) = _populated(Preset.broadleaf, 3);
    final w = n.wildlife;
    var hares = 0, swimming = 0;
    for (var step = 0; step < 2000; step++) {
      n.step(r);
      for (final a in w.all) {
        if (a.species.swim > 0) {
          if (!n.map.land[_cell(n, a.x, a.y)]) swimming++;
          continue;
        }
        expect(
          n.map.land[_cell(n, a.x, a.y)],
          isTrue,
          reason: '${a.species} ${a.id} at $step',
        );
        if (a.species == Species.brownHare) hares++;
      }
    }
    expect(hares, greaterThan(10000));
    expect(swimming, greaterThan(0));

    // A deer follows its leader resting across the water: over the widest
    // river of at most three cells it swims, over a lake wider than that
    // it does not set out; a hare stops on the bank.
    final narrow = _crossing(Preset.broadleaf, 3, 1, 3);
    expect(narrow, isNotNull, reason: 'no narrow river on seed 3');
    expect(_follow(narrow!, Species.redDeer), isTrue);
    expect(_follow(narrow, Species.brownHare), isFalse);
    final wide = _crossing(Preset.broadleaf, 3, 4, 12);
    expect(wide, isNotNull, reason: 'no wide water on seed 3');
    expect(_follow(wide!, Species.redDeer), isFalse);
  });

  test('the thirsty go down to drink', () {
    final n = _start(Preset.broadleaf, 3);
    final cells = n.map.size * n.map.size;
    final at = [
      for (var i = 0; i < cells; i++)
        if (n.pasture.drinkSteps[i] == 4 && _openRound(n, i, 1)) i,
    ].first;
    final roe = _put(n, Species.roeDeer, at)
      ..thirst = 2 * _year
      ..thirstAt = 0.6 * _year;
    final r = WorldRandom(9);
    var drank = false;
    for (var step = 0; step < 100 && !drank; step++) {
      n.step(r);
      if (roe.drinking) {
        drank = true;
        expect(
          n.pasture.drinkSteps[_cell(n, roe.x, roe.y)],
          lessThanOrEqualTo(1),
        );
        expect(roe.thirst, lessThan(_year * 0.1));
      }
    }
    expect(drank, isTrue);
  });

  test('the thirsty go round a spur of rock on their way to water', () {
    // A cell from which the way down to water bends round a spur: of the
    // first four steps down it, the fourth is walked to by neither corner
    // of the axes, both over the rock, but the first by one.
    const eight = [
      (1, 0),
      (-1, 0),
      (0, 1),
      (0, -1),
      (1, 1),
      (-1, -1),
      (1, -1),
      (-1, 1),
    ];
    final n = _start(Preset.jungle, 1);
    final size = n.map.size, drink = n.pasture.drinkSteps;
    bool rock(int x, int y) {
      final j = y * size + x;
      return !n.map.land[j] && !n.map.fresh[j] && !n.map.sea[j];
    }

    bool walks(int x0, int y0, int x1, int y1) {
      bool along(bool xFirst) {
        var x = x0, y = y0;
        for (final first in [xFirst, !xFirst]) {
          while (first ? x != x1 : y != y1) {
            if (first) {
              x += (x1 - x).sign;
            } else {
              y += (y1 - y).sign;
            }
            if (rock(x, y)) return false;
          }
        }
        return true;
      }

      return along(true) || along(false);
    }

    int? spur;
    for (var i = 0; i < size * size && spur == null; i++) {
      if (!n.map.land[i] || n.pasture.closed[i]) continue;
      if (drink[i] < 5 || drink[i] > 8) continue;
      final way = [(i % size, i ~/ size)];
      for (var k = 0; k < 4; k++) {
        final (x, y) = way.last;
        var (nx, ny) = (x, y);
        for (final (dx, dy) in eight) {
          final u = x + dx, v = y + dy;
          if (u < 0 || v < 0 || u >= size || v >= size) continue;
          final j = v * size + u;
          if (n.map.land[j] &&
              !n.pasture.closed[j] &&
              drink[j] < drink[ny * size + nx]) {
            (nx, ny) = (u, v);
          }
        }
        way.add((nx, ny));
      }
      final (x0, y0) = way.first;
      final (x1, y1) = way[1];
      final (x4, y4) = way[4];
      if (!walks(x0, y0, x4, y4) && walks(x0, y0, x1, y1)) spur = i;
    }
    expect(spur, isNotNull, reason: 'no spur on seed 1');
    final roe = _put(n, Species.roeDeer, spur!)
      ..thirst = 2 * _year
      ..thirstAt = 0.6 * _year
      ..rest = 0.01;
    final r = WorldRandom(9);
    var drank = false;
    for (var step = 0; step < 6 * Nature.stepsPerYear && !drank; step++) {
      n.step(r);
      drank = roe.drinking;
    }
    expect(drank, isTrue);
    expect(drink[_cell(n, roe.x, roe.y)], lessThanOrEqualTo(1));
  });

  test('a swimmer in a hot spring does not drink from it', () {
    final n = _start(Preset.volcanicIsland, 5);
    final cells = n.map.size * n.map.size;
    final spring = [
      for (var i = 0; i < cells; i++)
        if (n.map.fresh[i] && !n.map.drinkable[i]) i,
    ];
    expect(spring, isNotEmpty, reason: 'no hot spring on seed 5');
    final deer = _put(n, Species.redDeer, spring.first)
      ..thirst = 2 * _year
      ..thirstAt = 0.6 * _year
      ..rest = 0.01;
    expect(deer.species.swim, greaterThan(0));
    n.step(WorldRandom(9));
    expect(_cell(n, deer.x, deer.y), spring.first);
    expect(deer.drinking, isFalse);
    expect(deer.thirst, greaterThan(_year));
  });

  test('a hungry hunter catches prey next to it', () {
    final n = _start(Preset.broadleaf, 3);
    final cells = n.map.size * n.map.size;
    final at = [
      for (var i = 0; i < cells; i++)
        if (_openRound(n, i, 4)) i,
    ].first;
    final wolf = _put(n, Species.wolf, at)..hunger = 2 * _year;
    final roe = _put(n, Species.roeDeer, at + 1);
    final r = WorldRandom(11);
    for (var step = 0; step < 50 && n.wildlife.all.contains(roe); step++) {
      n.step(r);
    }
    expect(n.wildlife.all, isNot(contains(roe)));
    expect(n.wildlife.all, contains(wolf));
    expect(wolf.hunger, lessThan(_year * 0.1));
    expect(n.tally.kills[Species.wolf], 1);
    expect(wolf.toJson()['feeding'], 2.0);
    wolf.rest = 2;
    final position = (wolf.x, wolf.y);
    stepCreatures(n.wildlife, .5, r);
    expect((wolf.x, wolf.y), position);
    expect(wolf.toJson()['feeding'], 1.5);
    stepCreatures(n.wildlife, 1.5, r);
    expect(wolf.toJson()['feeding'] ?? 0, 0);
  });

  test('a crocodile waits at the water for prey to come to drink', () {
    // A crocodile that went after herds over the dry land starved on its
    // way (`docs/records/2026-10-31-crocodile-hunger-report.md`): it takes
    // only those at the water's edge.
    final n = _start(Preset.jungle, 1);
    final size = n.map.size, drink = n.pasture.drinkSteps;
    bool open(int i) => n.map.land[i] && !n.pasture.closed[i];
    // A bank cell with open land three cells on along x: the far cell on
    // the dry land, or on the bank too.
    int? find(bool Function(int) far) {
      for (var i = 0; i < size * size; i++) {
        if (i % size + 3 >= size || drink[i] > 1) continue;
        if (![for (var k = 0; k <= 3; k++) i + k].every(open)) continue;
        if (far(drink[i + 3])) return i;
      }
      return null;
    }

    final dry = find((d) => d >= 3)!, bank = find((d) => d <= 1)!;
    for (final (at, caught) in [(dry, false), (bank, true)]) {
      final m = _start(Preset.jungle, 1);
      final croc = _put(m, Species.crocodile, at)..hunger = 2 * _year;
      final antelope = _put(m, Species.antelope, at + 3)
        ..rest = 1e9
        ..thirstAt = 1e9;
      final r = WorldRandom(11);
      var hunted = false;
      for (
        var step = 0;
        step < 300 && m.wildlife.all.contains(antelope);
        step++
      ) {
        m.step(r);
        hunted |= croc.hunting;
      }
      expect(m.wildlife.all.contains(antelope), !caught, reason: '$caught');
      expect(hunted, caught, reason: '$caught');
    }
  });

  test('a hunter leaves the last few of its prey on its island be', () {
    // No newcomer reaches a cut-off island: a fox that ate its last
    // rabbits there lost what it lived by
    // (`docs/records/2026-10-30-fox-last-prey-report.md`).
    final n = _start(Preset.archipelago, 3);
    final pieces = n.map.piecesFor(Species.fox.swim);
    final isle = pieces.largest;
    expect(pieces.open[isle], isFalse);
    final cells = [
      for (var i = 0; i < n.map.size * n.map.size; i++)
        if (pieces.id[i] == isle && _openRound(n, i, 4)) i,
    ];
    final at = cells.first;
    final fox = _put(n, Species.fox, at)..hunger = 2 * _year;
    final rabbit = _put(n, Species.rabbit, at + 1);
    final r = WorldRandom(11);
    for (var step = 0; step < 50; step++) {
      n.step(r);
    }
    expect(n.wildlife.all, contains(rabbit));
    expect(n.tally.kills[Species.fox], isNull);

    // Ten more on the island: the fox hunts again.
    for (final i in cells.reversed.take(10)) {
      _put(n, Species.rabbit, i);
    }
    for (
      var step = 0;
      step < 50 && n.tally.kills[Species.fox] == null;
      step++
    ) {
      n.step(r);
    }
    expect(n.tally.kills[Species.fox], 1);
    expect(fox.hunger, lessThan(_year * 0.1));
  });

  test('a pack hunts when one of it is hungry and feeds the hungriest', () {
    final n = _start(Preset.broadleaf, 3);
    final cells = n.map.size * n.map.size;
    final at = [
      for (var i = 0; i < cells; i++)
        if (_openRound(n, i, 4)) i,
    ].first;
    // A sated leader; a roe deer feeds two of the pack.
    final lead = _put(n, Species.wolf, at)..hunger = 0.2 * _year;
    final starving = _put(n, Species.wolf, at, lead: lead)
      ..hunger = 2.5 * _year;
    final hungry = _put(n, Species.wolf, at, lead: lead)..hunger = 1.5 * _year;
    final fed = _put(n, Species.wolf, at, lead: lead)..hunger = 0.5 * _year;
    final roe = _put(n, Species.roeDeer, at + 1);
    expect(Species.roeDeer.meat, 2);
    final r = WorldRandom(11);
    for (var step = 0; step < 50 && n.wildlife.all.contains(roe); step++) {
      n.step(r);
    }
    expect(n.wildlife.all, isNot(contains(roe)));
    expect(n.tally.kills[Species.wolf], 1);
    expect(starving.hunger, lessThan(_year * 0.1));
    expect(hungry.hunger, lessThan(_year * 0.1));
    expect(lead.hunger, greaterThan(_year * 0.2));
    expect(fed.hunger, greaterThan(_year * 0.5));
    expect(starving.toJson()['feeding'], 2.0);
    expect(hungry.toJson()['feeding'], 2.0);
    expect(lead.toJson()['feeding'] ?? 0, 0);
    expect(fed.toJson()['feeding'] ?? 0, 0);
  });

  test(
    'a saved meal resumes its remaining time and old animals do not eat',
    () {
      final n = _start(Preset.broadleaf, 3);
      final at = [
        for (var i = 0; i < n.map.size * n.map.size; i++)
          if (_openRound(n, i, 4)) i,
      ].first;
      final source = _put(n, Species.wolf, at)..rest = 3;
      final old = source.toJson()..remove('feeding');
      expect(Creature.fromJson(old).toJson()['feeding'] ?? 0, 0);
      final written = {...old, 'feeding': 1.25};
      final restored = Creature.fromJson(
        jsonDecode(jsonEncode(written)) as Map<String, Object?>,
      );
      expect(restored.toJson()['feeding'], 1.25);
      n.wildlife.all
        ..clear()
        ..add(restored);
      stepCreatures(n.wildlife, .25, WorldRandom(17));
      expect(restored.toJson()['feeding'], 1);
      expect((restored.x, restored.y), (source.x, source.y));
    },
  );

  test('a meal waits for a natural rest without changing the route', () {
    final n = _start(Preset.broadleaf, 3);
    final at = [
      for (var i = 0; i < n.map.size * n.map.size; i++)
        if (_openRound(n, i, 4)) i,
    ].first;
    final source = _put(n, Species.wolf, at);
    final a = Creature.fromJson({...source.toJson(), 'feeding': 2.0})
      ..tx = source.x + 2;
    n.wildlife.all
      ..clear()
      ..add(a);
    final goal = (a.tx, a.ty);
    stepCreatures(n.wildlife, .1, WorldRandom(17));
    expect(a.x, greaterThan(source.x));
    expect((a.tx, a.ty), goal);
    expect(a.toJson()['feeding'], 2);
    a.rest = .25;
    stepCreatures(n.wildlife, .1, WorldRandom(17));
    expect(a.toJson()['feeding'], 1.9);
  });

  for (final interruption in ['flight', 'fear', 'leaving', 'drink']) {
    test('$interruption interrupts a meal', () {
      final n = _start(Preset.broadleaf, 3);
      final at = [
        for (var i = 0; i < n.map.size * n.map.size; i++)
          if (_openRound(n, i, 4)) i,
      ].first;
      final source = _put(n, Species.wolf, at)..rest = 2;
      final a = Creature.fromJson({...source.toJson(), 'feeding': 2.0});
      expect(a.toJson()['feeding'], 2.0);
      n.wildlife.all
        ..clear()
        ..add(a);
      switch (interruption) {
        case 'flight':
          a.fleeing = true;
        case 'fear':
          a.scared = 1;
        case 'leaving':
          a.leaving = true;
        case 'drink':
          a.drinking = true;
      }
      stepCreatures(n.wildlife, .1, WorldRandom(17));
      expect(a.toJson()['feeding'] ?? 0, 0);
    });
  }

  test('fox mousing uses a natural rest and leaves hunger and route alone', () {
    final n = _start(Preset.broadleaf, 3);
    final at = n.pasture.habitat.indexOf(Habitat.meadow);
    expect(at, greaterThanOrEqualTo(0));
    final fox = _put(n, Species.fox, at)..rest = 4;
    final r = WorldRandom(17);
    final point = (fox.x, fox.y, fox.tx, fox.ty);
    stepCreatures(n.wildlife, .1, r);
    expect(fox.toJson()['mousing'], 0);
    expect(fox.rest, closeTo(3.9, 1e-10));
    expect(fox.hunger, 0);
    stepCreatures(n.wildlife, .6, r);
    expect(fox.toJson()['mousing'], closeTo(.6, 1e-10));
    expect((fox.x, fox.y, fox.tx, fox.ty), point);
    stepCreatures(n.wildlife, 1.9, r);
    final completed = fox.toJson()['mousing'];
    expect(completed, closeTo(2.4, 1e-10));
    stepCreatures(n.wildlife, .1, r);
    expect(fox.toJson()['mousing'], completed);
    expect(n.tally.kills[Species.fox] ?? 0, 0);
    fox
      ..rest = 0
      ..tx = fox.x + 1;
    stepCreatures(n.wildlife, .1, r);
    expect(fox.toJson()['mousing'], isNull);
  });

  test(
    'mousing requires food and enough rest and keeps other species alone',
    () {
      for (final kind in ['short', 'no food', 'wolf', 'meal']) {
        final n = _start(Preset.broadleaf, 3);
        final at = n.pasture.habitat.indexOf(
          kind == 'no food' ? null : Habitat.meadow,
        );
        expect(at, greaterThanOrEqualTo(0));
        final a = _put(n, kind == 'wolf' ? Species.wolf : Species.fox, at)
          ..rest = kind == 'short' ? 1 : 4
          ..feeding = kind == 'meal' ? 2 : 0;
        stepCreatures(n.wildlife, .1, WorldRandom(17));
        expect(a.toJson()['mousing'], isNull, reason: kind);
      }
    },
  );

  test('a saved mousing scene resumes and an old fox has none', () {
    final n = _start(Preset.broadleaf, 3);
    final source = _put(
      n,
      Species.fox,
      n.pasture.habitat.indexOf(Habitat.meadow),
    )..rest = 3;
    final old = source.toJson();
    expect(Creature.fromJson(old).toJson()['mousing'], isNull);
    final a = Creature.fromJson({...old, 'mousing': .8});
    expect(a.toJson()['mousing'], .8);
    n.wildlife.all
      ..clear()
      ..add(a);
    stepCreatures(n.wildlife, .1, WorldRandom(17));
    expect(a.toJson()['mousing'], closeTo(.9, 1e-10));
  });

  for (final interruption in ['fear', 'drink', 'crossing', 'meal']) {
    test('$interruption cancels mousing immediately', () {
      final n = _start(Preset.broadleaf, 3);
      final source = _put(
        n,
        Species.fox,
        n.pasture.habitat.indexOf(Habitat.meadow),
      )..rest = 4;
      final a = Creature.fromJson({...source.toJson(), 'mousing': .8});
      expect(a.toJson()['mousing'], .8);
      n.wildlife.all
        ..clear()
        ..add(a);
      switch (interruption) {
        case 'fear':
          a.scared = 1;
        case 'drink':
          a.drinking = true;
        case 'crossing':
          a.crossing = Crossing(from: a.home, to: a.home, until: 10);
        case 'meal':
          a.feeding = 2;
      }
      stepCreatures(n.wildlife, .1, WorldRandom(17));
      expect(a.toJson()['mousing'], isNull);
    });
  }

  test('a she-bear leads her cubs away from a grown bear', () {
    final n = _start(Preset.broadleaf, 3);
    final size = n.map.size;
    final cells = size * size;
    final at = [
      for (var i = 0; i < cells; i++)
        if (_openRound(n, i, 9)) i,
    ].first;
    final she = _put(n, Species.brownBear, at)..female = true;
    final cub = _put(n, Species.brownBear, at, lead: she, age: 0.5);
    final he = _put(n, Species.brownBear, at + 3)..female = false;
    double from(double x, double y) =>
        math.sqrt(math.pow(x - he.x, 2) + math.pow(y - he.y, 2));
    expect(from(she.x, she.y), 3);
    final r = WorldRandom(13);
    for (var step = 0; step < 10; step++) {
      n.step(r);
    }
    // She hurries off with the cub at once, to six cells off him: on open
    // ground 1.1 cells in the ten steps, less the steps round the trunks
    // in her way.
    expect(from(she.x, she.y), greaterThan(3.6));
    expect(from(she.tx, she.ty), greaterThan(7));
    expect(from(cub.tx, cub.ty), greaterThan(6));
  });

  test('a she-bear does not lead her cubs off over a wide water', () {
    // On the bank of a water four or five cells wide, more than a bear
    // swims, the grown bear on the land behind her: six cells away from
    // him is the far bank, over the water.
    final c = _crossing(Preset.broadleaf, 2, 4, 5);
    expect(c, isNotNull, reason: 'no such water on seed 2');
    final n = c!.n;
    final size = n.map.size;
    final (x0, y0) = (c.from % size, c.from ~/ size);
    final (x1, y1) = (c.to % size, c.to ~/ size);
    final (dx, dy) = ((x1 - x0).sign, (y1 - y0).sign);
    final she = _put(n, Species.brownBear, c.from)..female = true;
    final cub = _put(n, Species.brownBear, c.from, lead: she, age: 0.5);
    _put(n, Species.brownBear, c.from - (dy * size + dx)).female = false;
    // How far along the crossing a point lies: past the water at the far
    // bank's distance.
    double along(double x, double y) =>
        (x - x0 - 0.5) * dx + (y - y0 - 0.5) * dy;
    final far = (x1 - x0) * dx + (y1 - y0) * dy;
    n.step(WorldRandom(13));
    for (final a in [she, cub]) {
      expect(along(a.tx, a.ty), lessThan(far - 0.5));
    }
  });

  test('animals do not run about', () {
    final (:n, :r) = _populated(Preset.broadleaf, 3);
    final w = n.wildlife;
    final dt = Nature.stepSeconds;
    final walked = <Species, double>{}, seconds = <Species, double>{};
    for (var step = 0; step < 2000; step++) {
      final calm = {
        for (final a in w.all)
          if (!a.species.hunter &&
              !a.hidden &&
              a.scared <= 0 &&
              !a.leaving &&
              !a.fleeing &&
              a.thirst <= a.thirstAt)
            a,
      };
      n.step(r);
      for (final a in w.all) {
        if (!calm.contains(a) || a.scared > 0) continue;
        final d = (a.x - a.px).abs() + (a.y - a.py).abs();
        expect(
          d,
          lessThanOrEqualTo(a.species.speed * dt + 0.0101),
          reason: '${a.species} ${a.id} at $step',
        );
        walked[a.species] = (walked[a.species] ?? 0) + d;
        seconds[a.species] = (seconds[a.species] ?? 0) + dt;
      }
    }
    expect(walked, isNotEmpty);
    for (final s in walked.keys) {
      expect(
        walked[s]! / seconds[s]!,
        lessThanOrEqualTo(s.speed),
        reason: '$s',
      );
    }
  });

  test('the grid finds what a search of every animal finds', () {
    final a = _populated(Preset.broadleaf, 3);
    final b = _populated(Preset.broadleaf, 3);
    String state(Nature n, WorldRandom r) => jsonEncode({
      'all': [for (final c in n.wildlife.all) c.toJson()],
      'random': r.state,
    });
    expect(state(b.n, b.r), state(a.n, a.r));
    final dt = Nature.stepSeconds;
    var kills = 0;
    for (var step = 0; step < 800; step++) {
      a.n.step(a.r);
      b.n.pasture.regrow(dt);
      stepCreaturesOverAll(b.n.wildlife, dt, b.r);
      if (step % 50 == 49) {
        expect(state(b.n, b.r), state(a.n, a.r), reason: 'step $step');
      }
    }
    for (final k in a.n.tally.kills.values) {
      kills += k;
    }
    // The case means something only if hunters met prey.
    expect(kills, greaterThan(0));
  });

  test('animals read back as written', () {
    final (:n, :r) = _populated(Preset.broadleaf, 3);
    for (var step = 0; step < 150; step++) {
      n.step(r);
    }
    final w = n.wildlife;
    expect(w.all.where((a) => a.lead != null), isNotEmpty);
    final json = jsonDecode(
      jsonEncode([for (final a in w.all) a.toJson()]),
    ) as List<Object?>;
    final back = Creature.readAll(json);
    expect(
      jsonEncode([for (final a in back) a.toJson()]),
      jsonEncode([for (final a in w.all) a.toJson()]),
    );
    for (var k = 0; k < back.length; k++) {
      expect(back[k].lead?.id, w.all[k].lead?.id);
      if (back[k].lead case final lead?) expect(back, contains(lead));
    }
    expect(
      () => Creature.readAll([
        {...w.all.first.toJson(), 'leadId': 1 << 40},
      ]),
      throwsFormatException,
    );
  });

  test('a leaving animal walks out over the edge', () {
    final n = _start(Preset.broadleaf, 3);
    final size = n.map.size;
    final cells = size * size;
    final at = [
      for (var i = 0; i < cells; i++)
        if (_openRound(n, i, 1) && n.map.edgeSteps[i] == 6) i,
    ].first;
    final hare = _put(n, Species.brownHare, at)..leaving = true;
    final r = WorldRandom(3);
    for (var step = 0; step < 300 && n.wildlife.all.contains(hare); step++) {
      n.step(r);
      if (n.wildlife.all.contains(hare)) {
        expect(n.map.land[_cell(n, hare.x, hare.y)], isTrue);
      }
    }
    expect(n.wildlife.all, isNot(contains(hare)));
    expect(n.tally.leftOverEdge[Species.brownHare], 1);
  });

  test('a leaving animal walks to the edge with no rest on the way', () {
    // It used to rest two to nine seconds after each cell, as one that
    // grazes, and to step over corners: a leave took years. Now it walks
    // side to side, a few cells at a go, at its leaving pace.
    final n = _start(Preset.broadleaf, 3);
    final size = n.map.size;
    final cells = size * size;
    const far = 12;
    final at = [
      for (var i = 0; i < cells; i++)
        if (_openRound(n, i, 1) && n.map.sideEdgeSteps[i] == far) i,
    ].first;
    final hare = _put(n, Species.brownHare, at)..leaving = true;
    final r = WorldRandom(3);
    final dt = Nature.secondsPerYear / Nature.stepsPerYear;
    final walk = (far + 1) / (Species.brownHare.speed * 1.3 * dt);
    var steps = 0;
    for (; steps < 1000 && n.wildlife.all.contains(hare); steps++) {
      n.step(r);
      expect(hare.rest, lessThanOrEqualTo(0.05 + 1e-9));
    }
    expect(n.wildlife.all, isNot(contains(hare)));
    expect(steps, lessThan(walk * 1.5));
  });

  test('a seal leaving by sea goes round a rock in its way', () {
    // On the archipelago of seed 6 a seal on land with no way out by land
    // headed for the nearest side of the map one cell at a time; a rock
    // was that cell, its way was turned down, and it stood there for good.
    final n = _start(Preset.archipelago, 6);
    final size = n.map.size, cells = size * size;
    bool rock(int x, int y) {
      final j = y * size + x;
      return !n.map.land[j] && !n.map.fresh[j] && !n.map.sea[j];
    }

    // The cell next to [i] toward the nearest side of the map is a rock.
    bool pastRock(int i) {
      final x = i % size, y = i ~/ size;
      final d = [x, size - 1 - x, y, size - 1 - y];
      final (dx, dy) = [
        (-1, 0),
        (1, 0),
        (0, -1),
        (0, 1),
      ][d.indexOf(d.reduce(math.min))];
      return rock(x + dx, y + dy);
    }

    // Land cut off from the edge whose nearest side lies past a rock.
    final at = [
      for (var i = 0; i < cells; i++)
        if (n.map.land[i] &&
            !n.pasture.closed[i] &&
            n.map.edgeSteps[i] == NatureMap.unreached &&
            !n.map.edge[i] &&
            pastRock(i))
          i,
    ].first;
    final seal = _put(n, Species.seal, at)..leaving = true;
    final r = WorldRandom(6);
    for (
      var step = 0;
      step < 20 * Nature.stepsPerYear && n.wildlife.all.contains(seal);
      step++
    ) {
      n.step(r);
    }
    expect(n.wildlife.all, isNot(contains(seal)), reason: 'it left');
    expect(n.tally.leftOverEdge[Species.seal], 1);
  });

  test('a year of nature grows the forest and clears the grazing', () {
    final (:n, :r) = _populated(Preset.broadleaf, 3);
    for (var step = 0; step < Nature.stepsPerYear; step++) {
      n.step(r);
    }
    expect(n.pasture.graze.any((g) => g > 0), isTrue);
    final f = n.forest;
    final kinds = [...f.tree], ages = [...f.age];
    n.year(1, r);
    expect(n.pasture.graze.every((g) => g == 0), isTrue);
    // The trees that stood grew a year older, and seeds took root.
    var older = 0, sown = 0;
    for (var i = 0; i < kinds.length; i++) {
      if (kinds[i] != null &&
          f.tree[i] == kinds[i] &&
          f.age[i] == ages[i] + 1) {
        older++;
      }
      if (kinds[i] == null && f.tree[i] != null && f.age[i] == 0) sown++;
    }
    expect(older, greaterThan(kinds.where((k) => k != null).length * 0.9));
    expect(sown, greaterThan(0));
  });
}
