import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/forest.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/nature/nature_tally.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

typedef _Made = ({
  WorldLand land,
  StartConditions c,
  NatureMap map,
  Forest forest,
  WorldRandom random,
});

final _lands = <(Preset, int), WorldLand>{};

/// [p]'s land from [seed] and the start forest grown on it, with the random
/// that grew it, ready to go on.
_Made _start(Preset p, int seed) {
  final c = StartConditions.of(p);
  final land = _lands[(p, seed)] ??= World.create(c, seed).land;
  final map = NatureMap(land);
  final random = WorldRandom(seed * 7919 + 17);
  final forest = Forest.start(land, c, map, random);
  return (land: land, c: c, map: map, forest: forest, random: random);
}

/// Land without rock: the land the share of the forest is counted on.
bool _soil(_Made m, int i) =>
    m.map.land[i] && m.land.ground[i] != Ground.rock && !m.land.snow[i];

/// The share of the forest creation grew, in percent: trees of the mix to
/// the land without rock.
double _creationShare(_Made m) {
  final mix = m.c.spec.treesOf(m.c.forest);
  var soil = 0, wood = 0;
  for (var i = 0; i < m.land.size * m.land.size; i++) {
    if (!_soil(m, i)) continue;
    soil++;
    if (mix.containsKey(m.land.tree[i])) wood++;
  }
  return 100 * wood / soil;
}

/// The cells round [i], corners too, off the map left out.
Iterable<int> _around(int i, int size) sync* {
  final x = i % size, y = i ~/ size;
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      if (dx == 0 && dy == 0) continue;
      final a = x + dx, b = y + dy;
      if (a >= 0 && b >= 0 && a < size && b < size) yield b * size + a;
    }
  }
}

double _distance(int a, int b, int size) {
  final dx = a % size - b % size, dy = a ~/ size - b ~/ size;
  return math.sqrt(dx * dx + dy * dy);
}

/// The cases clear or watch the [_ring] round a grove.
const _ring = 12;

/// The grove farthest from the wood of the start beyond its [_ring]: the
/// bits of start wood just by a grove are cleared with it.
Grove _loneGrove(Forest forest, int size) {
  Grove? best;
  var bestFar = -1.0;
  for (final g in forest.groves) {
    var far = double.infinity;
    for (var j = 0; j < size * size; j++) {
      if (!forest.startWood[j]) continue;
      final d = g.cells.map((i) => _distance(i, j, size)).reduce(math.min);
      if (d > _ring) far = math.min(far, d);
    }
    if (far > bestFar) {
      bestFar = far;
      best = g;
    }
  }
  return best!;
}

/// A desert with two oases far apart: seed 11 of the plan has a single
/// grove, and no forest at other waters to watch.
const _desertSeed = 4;

/// Lives [years] of [forest]; returns the groves lost in the last.
List<Grove> _years(
  Forest forest,
  WorldRandom r,
  int years, [
  NatureTally? tally,
]) {
  final graze = Float64List(forest.tree.length);
  final t = tally ?? NatureTally();
  var lost = const <Grove>[];
  for (var y = 0; y < years; y++) {
    lost = forest.year(r, graze, t);
  }
  return lost;
}

void main() {
  test('the start forest matches the preset', () {
    for (final p in Preset.values) {
      for (final seed in [3, 5, 7]) {
        final m = _start(p, seed);
        final f = m.forest;
        var wild = 0, wood = 0;
        for (var i = 0; i < m.land.size * m.land.size; i++) {
          if (!f.wild[i]) continue;
          wild++;
          if (f.wooded(i)) wood++;
        }
        final creation = _creationShare(m);
        final reason =
            '$p seed $seed: ${f.share()} against $creation, '
            'wooded $wood of $wild wild cells';
        expect(f.share() - creation, lessThanOrEqualTo(2), reason: reason);
        // Where creation put trees on nearly all the forest's wild ground,
        // more than a forest with gaps holds, the forest only has to fill
        // it as thick as it can stand. The volcano's gaps are the most:
        // seeds 3, 5 and 7 hold 81.0 to 85.8 % of its wild ground, the
        // lakeland 83.0 to 83.2 %, the taiga and the jungle 89.4 to 91.3 %.
        if (creation - f.share() > 2) {
          expect(wood / wild, greaterThanOrEqualTo(0.8), reason: reason);
        }
      }
    }
  });

  test('the start forest has gaps, dead trunks and young growth', () {
    final m = _start(Preset.broadleaf, 3);
    final f = m.forest;
    final size = m.land.size;
    var gaps = 0, dead = 0, young = 0;
    for (var i = 0; i < size * size; i++) {
      if (f.dead[i] > 0) dead++;
      final t = f.tree[i];
      if (t != null && f.age[i] < t.growYears) young++;
      if (f.wild[i] &&
          !f.wooded(i) &&
          _around(i, size).where(f.startWood.elementAt).length >= 6) {
        gaps++;
      }
    }
    expect(gaps, greaterThan(0), reason: 'gaps in the groves');
    expect(dead, greaterThan(0), reason: 'dead trunks');
    expect(young, greaterThan(0), reason: 'young growth');
    expect(f.groves, isNotEmpty);
    for (final g in f.groves) {
      expect(g.cells.length, greaterThanOrEqualTo(6));
      expect(g.state, GroveState.standing);
    }
  });

  test('left alone the forest holds its share for 300 years', () {
    for (final p in [Preset.broadleaf, Preset.taiga]) {
      final m = _start(p, 3);
      final before = m.forest.share();
      _years(m.forest, m.random, 300);
      expect(
        (m.forest.share() - before).abs(),
        lessThanOrEqualTo(3),
        reason: '$p: $before, after 300 years ${m.forest.share()}',
      );
    }
  });

  test('a burnt grove does not thicken the forest elsewhere', () {
    final m = _start(Preset.desert, _desertSeed);
    final f = m.forest;
    final size = m.land.size;
    final grove = _loneGrove(f, size);
    for (final i in grove.cells) {
      f.tree[i] = null;
      f.age[i] = 0;
      f.dead[i] = 0;
      f.ash[i] = 3;
    }
    bool elsewhere(int j) =>
        grove.cells.every((i) => _distance(i, j, size) > _ring);
    int woodElsewhere() => [
      for (var j = 0; j < size * size; j++)
        if (elsewhere(j) && f.wooded(j)) j,
    ].length;
    final before = woodElsewhere();
    expect(before, greaterThan(0));
    _years(f, m.random, 100);
    expect(
      woodElsewhere(),
      lessThanOrEqualTo(before * 1.1),
      reason: 'before $before',
    );
  });

  test('a grove nothing can sow is lost for good', () {
    final m = _start(Preset.desert, _desertSeed);
    final f = m.forest;
    final size = m.land.size;
    final grove = _loneGrove(f, size);
    for (var j = 0; j < size * size; j++) {
      if (grove.cells.any((i) => _distance(i, j, size) <= _ring)) {
        f.tree[j] = null;
        f.age[j] = 0;
      }
    }
    expect(_years(f, m.random, 1), contains(grove));
    expect(grove.state, GroveState.lost);
    expect(_years(f, m.random, 1), isEmpty, reason: 'a grove is lost once');
    _years(f, m.random, 99);
    expect(grove.cells.where((i) => f.tree[i] != null), isEmpty);
  });

  test('a desert grove burnt to the last comes back from its stumps', () {
    // Burnt whole, an oasis far from any other wood had nothing to sow it,
    // and the desert's forest stood short of its share for good
    // (`docs/records/2026-11-01-desert-fire-report.md`): the date palm, the
    // acacia and the fig sprout again from their stumps.
    final m = _start(Preset.desert, _desertSeed);
    final f = m.forest;
    final size = m.land.size;
    final grove = _loneGrove(f, size);
    final burnt = <int, Tree>{};
    for (var j = 0; j < size * size; j++) {
      if (!grove.cells.any((i) => _distance(i, j, size) <= _ring)) continue;
      final t = f.tree[j];
      if (t == null) continue;
      if (grove.cells.contains(j)) {
        burnt[j] = t;
        f.burnDown(j, 3);
      } else {
        f.tree[j] = null;
        f.age[j] = 0;
      }
    }
    expect(burnt.values.toSet(), isNot(contains(Tree.shrub)));
    expect(burnt, isNotEmpty);
    _years(f, m.random, 20);
    expect(grove.state, GroveState.standing);
    final back = burnt.keys.where((i) => f.tree[i] == burnt[i]);
    expect(back.length, greaterThanOrEqualTo(burnt.length * 0.9));
    // A stump holds its cell until the tree on it grows up; a sprout that
    // died young leaves one waiting a few more years.
    final stumps = [...?(f.toJson()['stump'] as List?)?.whereType<int>()];
    expect(burnt.keys, containsAll(stumps));
    expect(stumps.length, lessThanOrEqualTo(burnt.length * 0.1));
  });

  test('a burnt date palm sprouts again on its cell once the ash is gone', () {
    // No tree is left round it to sow the cell: what comes back comes from
    // the stump.
    final m = _start(Preset.desert, _desertSeed);
    final f = m.forest, size = m.land.size;
    final i = [
      for (var j = 0; j < size * size; j++)
        if (f.tree[j] == Tree.datePalm) j,
    ].first;
    for (var j = 0; j < size * size; j++) {
      if (j != i && _distance(i, j, size) <= _ring) {
        f.tree[j] = null;
        f.age[j] = 0;
      }
    }
    f.burnDown(i, 3);
    _years(f, m.random, 2);
    expect(f.tree[i], isNull, reason: 'ash still lies');
    _years(f, m.random, 30);
    expect(f.tree[i], Tree.datePalm);
  });

  test('a young tree under a closed canopy takes the place of a grown one '
      'dying there, not of a young one', () {
    // The design: «if the dead grown tree has four grown neighbours and
    // more (of eight), with the odds neighbours / 8 a young tree of their
    // kind takes the place». A young one that dies leaves its cell to the
    // seeds.
    final m = _start(Preset.broadleaf, 3);
    final f = m.forest;
    final size = m.land.size;
    final graze = Float64List(size * size);
    var grownTaken = 0, youngDied = 0;
    for (var y = 0; y < 60; y++) {
      // The trees under a closed canopy as the year begins, and whether
      // each is grown once the year has aged it.
      final under = [
        for (var i = 0; i < size * size; i++)
          if (f.tree[i] != null && _around(i, size).where(f.adult).length >= 4)
            (i, f.age[i] + 1 >= f.tree[i]!.growYears, f.age[i]),
      ];
      f.year(m.random, graze, NatureTally());
      for (final (i, grown, age) in under) {
        // Younger than a year on: it died, and one took its place.
        final taken = f.tree[i] != null && f.age[i] < age;
        if (grown) {
          if (taken) grownTaken++;
        } else {
          if (f.tree[i] == null || taken) youngDied++;
          expect(taken, isFalse, reason: 'year $y: cell $i, aged $age');
        }
      }
    }
    expect(youngDied, greaterThan(0), reason: 'no young tree died');
    expect(grownTaken, greaterThan(0), reason: 'no grown one was replaced');
  });

  test('grazed seedlings die', () {
    final m = _start(Preset.broadleaf, 3);
    final f = m.forest;
    final size = m.land.size;
    final graze = Float64List(size * size);
    final seedlings = <int>[];
    for (var i = 0; i < size * size && seedlings.length < 100; i++) {
      if (!f.wild[i] || f.tree[i] != null) continue;
      // Fewer than four trees round it: no young tree under a canopy can
      // take its place.
      if (_around(i, size).where((j) => f.tree[j] != null).length > 3) {
        continue;
      }
      seedlings.add(i);
    }
    expect(seedlings, hasLength(100));
    for (final i in seedlings) {
      f.tree[i] = Tree.oak;
      f.age[i] = 0.5;
      graze[i] = 3;
    }
    f.year(m.random, graze, NatureTally());
    for (final i in seedlings) {
      // A seed may fall on the cell in the same year, at age 0.
      expect(
        f.tree[i] == null || f.age[i] == 0,
        isTrue,
        reason: 'cell $i: ${f.tree[i]} aged ${f.age[i]}',
      );
    }
  });

  test('seeds of waterside species take only by the water', () {
    final m = _start(Preset.broadleaf, 3);
    final size = m.land.size;
    // Steps side to side over the inside from any water, as creation
    // stands its waterside species: within 2 cells of the v4 sketch.
    final steps = List.filled(size * size, -1);
    final queue = <int>[];
    for (var i = 0; i < size * size; i++) {
      if (m.land.inside[i] && m.land.water[i] != Water.none) {
        steps[i] = 0;
        queue.add(i);
      }
    }
    for (var k = 0; k < queue.length; k++) {
      final c = queue[k], x = c % size, y = c ~/ size;
      for (final j in [
        if (x > 0) c - 1,
        if (x < size - 1) c + 1,
        if (y > 0) c - size,
        if (y < size - 1) c + size,
      ]) {
        if (steps[j] < 0 && m.land.inside[j]) {
          steps[j] = steps[c] + 1;
          queue.add(j);
        }
      }
    }
    final reach = (2 * (size / WorldLand.baseSize)).round();
    bool waterside(Tree t) => t.byWater || m.c.spec.waterside.contains(t);

    _years(m.forest, m.random, 200);
    var seen = 0;
    for (var i = 0; i < size * size; i++) {
      final t = m.forest.tree[i];
      if (t == null || !waterside(t)) continue;
      seen++;
      expect(steps[i], inInclusiveRange(0, reach), reason: '$t on $i');
    }
    expect(seen, greaterThan(0), reason: 'the alders live on');
  });

  test('a grove people took is taken, not lost, and stands again when '
      'given back', () {
    final m = _start(Preset.broadleaf, 3);
    final f = m.forest;
    final grove = f.groves.first;
    f.retake(grove.cells);
    for (final i in grove.cells) {
      expect(f.tree[i], isNull);
      expect(f.taken[i], isTrue);
    }
    expect(_years(f, m.random, 1), isNot(contains(grove)));
    expect(grove.state, GroveState.taken);
    f.giveBack(grove.cells);
    expect(grove.state, GroveState.standing);
    expect(grove.cells.where((i) => f.taken[i]), isEmpty);
  });

  test('the forest reads back as written', () {
    final m = _start(Preset.broadleaf, 3);
    final f = m.forest;
    _years(f, m.random, 5);
    f.retake(f.groves.last.cells);
    _years(f, m.random, 1);
    final json = jsonDecode(jsonEncode(f.toJson())) as Map<String, Object?>;
    final read = Forest.fromJson(json, m.land, m.c, m.map);
    final r1 = WorldRandom.fromState(m.random.state);
    final r2 = WorldRandom.fromState(m.random.state);
    _years(f, r1, 50);
    _years(read, r2, 50);
    expect(read.tree, f.tree);
    expect(read.age, f.age);
    expect(read.dead, f.dead);
    expect(read.taken, f.taken);
    expect(
      [for (final g in read.groves) g.state],
      [for (final g in f.groves) g.state],
    );
    expect(r1.state, r2.state);
  });

  test('a cell held by its roots takes no other species', () {
    // Scrub and reeds, the trees of the shore and the short-lived ones.
    bool rooted(Tree t) =>
        t.kind == TreeKind.shrub ||
        t.kind == TreeKind.reed ||
        t.byWater ||
        t.lifeYears <= 40;
    for (final p in [Preset.delta, Preset.jungle, Preset.archipelago]) {
      final m = _start(p, 2);
      final size = m.land.size;
      final held = [
        for (var i = 0; i < size * size; i++)
          if (m.land.tree[i] case final t? when rooted(t)) i,
      ];
      expect(held, isNotEmpty, reason: p.name);
      void check(String when) {
        for (final i in held) {
          final t = m.forest.tree[i];
          if (t == null) continue;
          expect(t, m.land.tree[i], reason: '${p.name} cell $i $when');
        }
      }

      check('at the start');
      for (var y = 1; y <= 4; y++) {
        _years(m.forest, m.random, 25);
        check('in year ${25 * y}');
      }
    }
  });

  test('a cell whose roots burnt or were taken is any species\'', () {
    bool rooted(Tree t) =>
        t.kind == TreeKind.shrub ||
        t.kind == TreeKind.reed ||
        t.byWater ||
        t.lifeYears <= 40;
    for (final p in [Preset.delta, Preset.jungle, Preset.archipelago]) {
      final m = _start(p, 2);
      final f = m.forest, size = m.land.size;
      final held = [
        for (var i = 0; i < size * size; i++)
          if (m.land.tree[i] case final t? when rooted(t)) i,
      ];
      final half = held.length ~/ 2;
      final burnt = held.sublist(0, half), taken = held.sublist(half);
      for (final i in burnt) {
        f.burnDown(i, 3);
      }
      f
        ..retake(taken)
        ..giveBack(taken);
      _years(f, m.random, 100);
      for (final (name, cells) in [('burnt', burnt), ('taken', taken)]) {
        final other = cells.where(
          (i) => f.tree[i] != null && f.tree[i] != m.land.tree[i],
        );
        expect(other, isNotEmpty, reason: '${p.name}: no other on $name');
      }
    }
  });

  test('reeds burnt to the last do not sprout again', () {
    // The delta's reeds stand off the mix's ground: none but a reed takes
    // their cells, so what comes back can only sprout or be sown.
    final m = _start(Preset.delta, 1);
    final f = m.forest, size = m.land.size;
    final reeds = [
      for (var i = 0; i < size * size; i++)
        if (m.land.tree[i] == Tree.reed || f.tree[i] == Tree.reed) i,
    ];
    expect(reeds, isNotEmpty);
    for (final i in reeds) {
      f.burnDown(i, 3);
    }
    _years(f, m.random, 20);
    expect(f.tree.where((t) => t == Tree.reed), isEmpty);
  });

  test('a fence leaves the roots by the water alive', () {
    final m = _start(Preset.delta, 1);
    final f = m.forest, size = m.land.size;
    final reeds = [
      for (var i = 0; i < size * size; i++)
        if (m.land.tree[i] == Tree.reed || f.tree[i] == Tree.reed) i,
    ];
    f
      ..retake(reeds, field: false)
      ..giveBack(reeds);
    _years(f, m.random, 20);
    expect(f.tree.where((t) => t == Tree.reed), isNotEmpty);
    expect(f.toJson().containsKey('unrooted'), isFalse);
  });

  test('dead roots read back, and a forest written before has none', () {
    final m = _start(Preset.delta, 3);
    final f = m.forest;
    final size = m.land.size;
    final held = [
      for (var i = 0; i < size * size; i++)
        if (m.land.tree[i] case final t? when t.byWater) i,
    ];
    expect(held, isNotEmpty);
    for (final i in held) {
      f.burnDown(i, 3);
    }
    Map<String, Object?> written() =>
        jsonDecode(jsonEncode(f.toJson())) as Map<String, Object?>;
    expect(written()['unrooted'], held);
    final read = Forest.fromJson(written(), m.land, m.c, m.map);
    expect(jsonEncode(read.toJson()), jsonEncode(f.toJson()));
    final old = Forest.fromJson(
      written()..remove('unrooted'),
      m.land,
      m.c,
      m.map,
    );
    expect(old.toJson().containsKey('unrooted'), isFalse);
  });

  test('stumps read back, and a forest written before has none', () {
    final m = _start(Preset.desert, _desertSeed);
    final f = m.forest;
    final size = m.land.size;
    final palms = [
      for (var i = 0; i < size * size; i++)
        if (f.tree[i] == Tree.datePalm) i,
    ].take(5).toList();
    expect(palms, hasLength(5));
    for (final i in palms) {
      f.burnDown(i, 3);
    }
    Map<String, Object?> written() =>
        jsonDecode(jsonEncode(f.toJson())) as Map<String, Object?>;
    expect(written()['stump'], [
      for (final i in palms) ...[i, 'datePalm'],
    ]);
    final read = Forest.fromJson(written(), m.land, m.c, m.map);
    expect(jsonEncode(read.toJson()), jsonEncode(f.toJson()));
    final r1 = WorldRandom.fromState(m.random.state);
    final r2 = WorldRandom.fromState(m.random.state);
    _years(f, r1, 10);
    _years(read, r2, 10);
    expect(jsonEncode(read.toJson()), jsonEncode(f.toJson()));
    final old = Forest.fromJson(
      jsonDecode(jsonEncode(f.toJson())) as Map<String, Object?>
        ..remove('stump'),
      m.land,
      m.c,
      m.map,
    );
    expect(old.toJson().containsKey('stump'), isFalse);
  });

  test('a forest of rooted cells reads back as written', () {
    final m = _start(Preset.delta, 3);
    final f = m.forest;
    _years(f, m.random, 7);
    final json = jsonDecode(jsonEncode(f.toJson())) as Map<String, Object?>;
    final read = Forest.fromJson(json, m.land, m.c, m.map);
    final r1 = WorldRandom.fromState(m.random.state);
    final r2 = WorldRandom.fromState(m.random.state);
    _years(f, r1, 60);
    _years(read, r2, 60);
    expect(jsonEncode(read.toJson()), jsonEncode(f.toJson()));
    expect(r1.state, r2.state);
  });

  test('a forest written wrong is refused, not misread', () {
    final m = _start(Preset.broadleaf, 3);
    final f = m.forest;
    _years(f, m.random, 2);
    f.retake(f.groves.last.cells);
    final cells = m.land.size * m.land.size;
    Map<String, Object?> written() =>
        jsonDecode(jsonEncode(f.toJson())) as Map<String, Object?>;
    final dead = [
      for (var i = 0; i < cells; i++)
        if (f.dead[i] > 0) i,
    ];
    expect(dead.length, greaterThan(1));
    final cases = <String, Map<String, Object?>>{
      'an odd sparse list': written()..['dead'] = [dead.first],
      'a sparse cell off the map': written()..['ash'] = [cells, 2.0],
      'a sparse cell below the map': written()..['burn'] = [-1, 1.0],
      'a sparse cell twice': written()
        ..['dead'] = [dead.first, 1.0, dead.first, 2.0],
      'sparse cells out of order': written()
        ..['dead'] = [dead[1], 1.0, dead[0], 2.0],
      'a mark off the map': written()..['taken'] = [cells],
      'a mark below the map': written()..['startWood'] = [-1],
      'a mark twice': written()..['taken'] = [5, 5],
      'dead roots off the map': written()..['unrooted'] = [cells],
      'a stump off the map': written()..['stump'] = [cells, 'datePalm'],
      'a stump of no species': written()..['stump'] = [0, 'oak tree'],
      'too few trees': written()..['tree'] = const <Object?>[],
      'a sparse number not finite': written()
        ..['dead'] = [dead.first, double.nan],
      'an age not finite': written()
        ..['age'] = [
          double.infinity,
          ...(written()['age']! as List<Object?>).skip(1),
        ],
      'a grove cell off the map': written()
        ..['groves'] = [
          {
            'cells': [0, cells],
            'wet': false,
            'state': 'standing',
          },
        ],
      'a grove cell below the map': written()
        ..['groves'] = [
          {
            'cells': [-1],
            'wet': true,
            'state': 'lost',
          },
        ],
    };
    for (final MapEntry(key: name, value: json) in cases.entries) {
      expect(
        () => Forest.fromJson(json, m.land, m.c, m.map),
        throwsFormatException,
        reason: name,
      );
    }
  });

  test("part 1's scrub and reeds stand in the start forest and live on", () {
    for (final size in [WorldLand.baseSize, WorldLand.newSize]) {
      for (final p in [
        Preset.steppe,
        Preset.desert,
        Preset.delta,
        Preset.marsh,
      ]) {
        final c = StartConditions.of(p);
        final w = World.create(c, 1, size: size);
        final land = w.land, f = w.nature.forest;
        final mix = c.spec.treesOf(c.forest);
        final cells = [
          for (var i = 0; i < size * size; i++)
            if (land.tree[i] case final t?
                when !mix.containsKey(t) &&
                    (t.kind == TreeKind.shrub || t.kind == TreeKind.reed))
              i,
        ];
        int same() => cells.where((i) => f.tree[i] == land.tree[i]).length;
        expect(cells, isNotEmpty, reason: '$p $size: part 1 drew none');
        expect(
          same() / cells.length,
          greaterThanOrEqualTo(0.7),
          reason: '$p $size: ${same()} of ${cells.length} after the start',
        );
        _years(f, WorldRandom(7), 500);
        expect(
          same() / cells.length,
          greaterThanOrEqualTo(0.6),
          reason: '$p $size: ${same()} of ${cells.length} after 500 years',
        );
      }
    }
    // Scrub of the mix, the trees of the shore and the short-lived trees
    // hold their ground too.
    for (final size in [WorldLand.baseSize, WorldLand.newSize]) {
      for (final (p, t) in [
        (Preset.archipelago, Tree.shrub),
        (Preset.archipelago, Tree.coconutPalm),
        (Preset.lakeland, Tree.willow),
        (Preset.jungle, Tree.banana),
      ]) {
        final w = World.create(StartConditions.of(p), 1, size: size);
        final land = w.land, f = w.nature.forest;
        final made = [
          for (var i = 0; i < size * size; i++)
            if (land.tree[i] == t) i,
        ];
        final kept = made.where((i) => f.tree[i] == t).length;
        expect(made, isNotEmpty, reason: '$p $size: part 1 drew no $t');
        expect(
          kept / made.length,
          greaterThanOrEqualTo(0.5),
          reason: '$p $size: $t on $kept of ${made.length} cells',
        );
      }
    }
  });

  group('lava and ashfall', () {
    /// [n] cells with a grown tree and at least four grown neighbours, so a
    /// seed has a chance to fall on them once they are bare.
    List<int> inWood(_Made m, int n) {
      final size = m.land.size;
      final f = m.forest;
      return [
        for (var i = 0; i < size * size; i++)
          if (f.wooded(i) && _around(i, size).where(f.wooded).length >= 4) i,
      ].take(n).toList();
    }

    test('coverWithLava takes the tree and keeps seeds off until the stone '
        'is gone', () {
      final m = _start(Preset.broadleaf, 1);
      final f = m.forest;
      final cells = inWood(m, 20);
      expect(cells, hasLength(20));
      for (final i in cells) {
        f.ash[i] = 2;
        f.coverWithLava(i, 3);
        expect(f.tree[i], isNull);
        expect(f.age[i], 0);
        expect(f.dead[i], 0);
        expect(f.ash[i], 0);
        expect(f.lava[i], 3);
      }
      for (var y = 1; y <= 3; y++) {
        _years(f, m.random, 1);
        for (final i in cells) {
          expect(f.lava[i], 3 - y, reason: 'cell $i year $y');
          if (f.lava[i] > 0) {
            expect(f.tree[i], isNull, reason: 'cell $i year $y');
          }
        }
      }
    });

    test('dropAsh kills the young and spares the grown', () {
      final m = _start(Preset.broadleaf, 1);
      final f = m.forest;
      final cells = inWood(m, 20);
      final young = cells.take(10).toList(), grown = cells.skip(10).toList();
      for (final i in young) {
        f.age[i] = f.tree[i]!.growYears * Forest.woodedFrom * 0.5;
      }
      final stand = {for (final i in grown) i: f.tree[i]};
      for (final i in cells) {
        f.dropAsh(i, 3);
        f.dropAsh(i, 2);
        expect(f.ashfall[i], 3, reason: 'the longer layer stays');
      }
      for (final i in young) {
        expect(f.tree[i], isNull, reason: 'young $i');
        expect(f.age[i], 0);
      }
      for (final i in grown) {
        expect(f.tree[i], stand[i], reason: 'grown $i');
      }
      // Bare ground under the ash gets no seedling while it lies.
      for (final i in grown) {
        f.tree[i] = null;
        f.age[i] = 0;
      }
      for (var y = 1; y <= 3; y++) {
        _years(f, m.random, 1);
        for (final i in cells) {
          expect(f.ashfall[i], 3 - y, reason: 'cell $i year $y');
          if (f.ashfall[i] > 0) {
            expect(f.tree[i], isNull, reason: 'cell $i year $y');
          }
        }
      }
    });

    test('a forest without lava or ashfall writes as before', () {
      final m = _start(Preset.broadleaf, 1);
      final f = m.forest;
      final plain = f.toJson();
      expect(plain.containsKey('lava'), isFalse);
      expect(plain.containsKey('ashfall'), isFalse);
      final cells = inWood(m, 3);
      f.coverWithLava(cells[0], 4);
      f.dropAsh(cells[1], 2.5);
      f.dropAsh(cells[2], 1);
      final json = jsonDecode(jsonEncode(f.toJson())) as Map<String, Object?>;
      expect(json.containsKey('lava'), isTrue);
      expect(json.containsKey('ashfall'), isTrue);
      final back = Forest.fromJson(json, m.land, m.c, m.map);
      expect(back.lava, f.lava);
      expect(back.ashfall, f.ashfall);
      expect(back.lava[cells[0]], 4);
      expect(back.ashfall[cells[1]], 2.5);
      // A forest written without them reads with none.
      final old = Forest.fromJson({...plain}, m.land, m.c, m.map);
      expect(old.lava.every((y) => y == 0), isTrue);
      expect(old.ashfall.every((y) => y == 0), isTrue);
    });
  });
}
