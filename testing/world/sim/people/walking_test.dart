import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/walking.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _size = 24;

/// A meadow [_size] across at height 1, with [water] and [heights] laid on
/// it by cell.
WorldLand _land({
  Map<int, Water> water = const {},
  Map<int, int> heights = const {},
  int size = _size,
}) {
  final n = size * size;
  return WorldLand(
    size: size,
    inside: List.filled(n, true),
    height: [for (var i = 0; i < n; i++) heights[i] ?? 1],
    ground: List.filled(n, Ground.meadow),
    water: [for (var i = 0; i < n; i++) water[i] ?? Water.none],
    snow: List.filled(n, false),
    timber: List.filled(n, 0),
    fruit: List.filled(n, 0),
    grassMax: List.filled(n, 1),
    tree: List.filled(n, null),
    deposit: List.filled(n, null),
    riseOrder: const [],
    waterOrder: const [],
    greenStart: List.filled(n, 0),
  );
}

int _at(int x, int y) => y * _size + x;

/// A lake at the left, a one-cell stream down column 12, a river of two
/// cells down columns 20 and 21 (one cell would hold fords), and a wall of mountain in column 8 from row 5 to 16.
PeopleMap _map() {
  final water = <int, Water>{
    for (var y = 10; y <= 12; y++) _at(2, y): Water.lake,
    for (var y = 0; y < _size; y++) _at(12, y): Water.stream,
    for (var y = 0; y < _size; y++) ...{
      _at(20, y): Water.river,
      _at(21, y): Water.river,
    },
  };
  final heights = {for (var y = 5; y <= 16; y++) _at(8, y): 4};
  final land = _land(water: water, heights: heights);
  return PeopleMap(land, NatureMap(land));
}

Person _person(int id, double x, double y, {double age = 25}) => Person(
  id: id,
  name: 'P$id',
  female: id.isEven,
  age: age,
  life: 50,
  x: x,
  y: y,
);

Tribe _tribe(PeopleMap m, int camp, List<Person> people) => Tribe(
  people: people,
  camp: camp,
  arrivedYear: 20,
  arrivedCount: people.length,
);

final _dt = Nature.stepSeconds;

void main() {
  test('walk holds a one-cell stream and not a river, lake, sea, spring or '
      'mountain', () {
    final water = <int, Water>{
      1: Water.stream,
      2: Water.river,
      3: Water.lake,
      4: Water.sea,
      5: Water.spring,
      6: Water.marsh,
      7: Water.hotSpring,
      8: Water.stream,
    };
    final land = _land(size: 4, water: water, heights: {0: 4, 8: 4, 9: 3});
    final m = PeopleMap(land, NatureMap(land));
    expect(m.walk[1], isTrue, reason: 'stream');
    expect(m.walk[2], isFalse, reason: 'river of one cell');
    expect(m.walk[3], isFalse, reason: 'lake');
    expect(m.walk[4], isFalse, reason: 'sea');
    expect(m.walk[5], isFalse, reason: 'spring');
    expect(m.walk[6], isTrue, reason: 'marsh');
    expect(m.walk[7], isFalse, reason: 'hot spring');
    expect(m.walk[0], isFalse, reason: 'height 4');
    expect(m.walk[8], isFalse, reason: 'stream at height 4');
    expect(m.walk[9], isTrue, reason: 'height 3');
    expect(m.walk[10], isTrue, reason: 'meadow');
  });

  test('sameWater tells two lakes apart and one river along', () {
    // Two lakes of a cell, far apart, and a river down column 20.
    final water = <int, Water>{
      _at(2, 3): Water.lake,
      _at(2, 18): Water.lake,
      for (var y = 0; y < _size; y++) _at(20, y): Water.river,
    };
    final land = _land(water: water);
    final m = PeopleMap(land, NatureMap(land));
    expect(m.sameWater(_at(4, 3), _at(4, 18), 3), isFalse, reason: 'lakes');
    expect(m.sameWater(_at(4, 3), _at(3, 4), 3), isTrue, reason: 'one lake');
    expect(m.sameWater(_at(18, 1), _at(18, 22), 3), isTrue, reason: 'river');
    expect(m.sameWater(_at(4, 3), _at(18, 3), 3), isFalse, reason: 'apart');
    // Water out of the round is not drunk of.
    expect(m.sameWater(_at(6, 3), _at(2, 4), 3), isFalse, reason: 'far');
  });

  test('waysTo counts steps over walk and keeps the last eight maps', () {
    final land = _land(
      size: 6,
      water: {14: Water.lake},
      heights: {7: 4, 13: 4},
    );
    final m = PeopleMap(land, NatureMap(land));
    final ways = m.waysTo(0);
    expect(ways[0], 0);
    expect(ways[1], 1);
    expect(ways[6], 1);
    // The mountain at 7 stands in the way: 0 -> 1 -> 2 -> 8 is 3 steps.
    expect(ways[7], NatureMap.unreached);
    expect(ways[8], 3);
    expect(ways[35], 10);
    // A target that is not walked on: the ways end beside it.
    final lake = m.waysTo(14);
    expect(lake[14], 0);
    expect(lake[15], 1);
    expect(lake[13], NatureMap.unreached);
    expect(() => ways[0] = 5, throwsUnsupportedError);

    // 0 and 14 are asked for; more fill all that are kept.
    final others = [
      for (var c = 1; c < 36; c++)
        if (c != 14) c,
    ];
    final fill = others.take(PeopleMap.waysKept - 2).toList();
    final next = others[PeopleMap.waysKept - 2];
    for (final c in fill) {
      m.waysTo(c);
    }
    expect(m.waysKeptFor, [0, 14, ...fill]);
    // A hit moves to the end; nothing is evicted.
    m.waysTo(0);
    expect(m.waysKeptFor, [14, ...fill, 0]);
    // One distinct target more evicts the one asked for longest ago.
    m.waysTo(next);
    expect(m.waysKeptFor, [...fill, 0, next]);
    // Evicted, it is counted again with the same values.
    expect(m.waysTo(14)[15], 1);
    expect(m.waysKeptFor, [...fill.skip(1), 0, next, 14]);
  });

  test('people wade a one-cell stream but not a river', () {
    final m = _map();
    final over = _person(1, 10.5, 20.5)
      ..goTo(_at(14, 20), _size, Task.move, WorldRandom(3));
    final beyond = _person(2, 18.5, 20.5)
      ..goTo(_at(22, 20), _size, Task.move, WorldRandom(3));
    expect(m.pieces.id[_at(14, 20)], m.pieces.id[_at(10, 20)]);
    expect(m.pieces.id[_at(22, 20)], isNot(m.pieces.id[_at(18, 20)]));
    final t = _tribe(m, _at(10, 20), [over, beyond]);
    final r = WorldRandom(1);
    var crossed = false, arrived = false;
    for (var k = 0; k < 400; k++) {
      walkPeople(t, m, _dt, r);
      if (over.x > 12 && over.x < 13) crossed = true;
      if (over.x.floor() == 14 && over.y.floor() == 20) arrived = true;
      expect(beyond.x, lessThan(20), reason: 'step $k');
    }
    expect(crossed, isTrue);
    expect(arrived, isTrue);
    // The goal over the river was given up at once.
    expect(beyond.tx, lessThan(20));
  });

  test('a tribe that moves its camp goes round a mountain and ends moving', () {
    final m = _map();
    final from = _at(5, 11);
    final people = [for (var i = 0; i < 4; i++) _person(i, 5.5, 11.5)];
    final t = _tribe(m, from, people);
    final r = WorldRandom(2);
    t.moveCamp(_at(10, 11), _size, r);
    expect(t.moving, isTrue);
    var steps = 0;
    while (t.moving && steps++ < 2000) {
      walkPeople(t, m, _dt, r);
      for (final p in people) {
        expect(m.walk[p.y.floor() * _size + p.x.floor()], isTrue);
      }
    }
    expect(t.moving, isFalse);
    for (final p in people) {
      expect(p.x.floor(), 10);
      expect(p.y.floor(), 11);
    }
  });

  test('they walk calmly', () {
    final m = _map();
    final camp = _at(5, 14);
    final people = [for (var i = 0; i < 5; i++) _person(i, 5.5, 14.5)];
    final t = _tribe(m, camp, people);
    final r = WorldRandom(4);
    var moved = 0.0, seconds = 0.0;
    for (var k = 0; k < 20 * Nature.stepsPerYear; k++) {
      walkPeople(t, m, _dt, r);
      seconds += _dt * people.length;
      for (final p in people) {
        final d = (p.x - p.px).abs() + (p.y - p.py).abs();
        expect(d, lessThanOrEqualTo(Person.speed * _dt + 1e-9));
        moved += d;
      }
    }
    expect(moved / seconds, lessThanOrEqualTo(Person.speed));
    expect(moved / seconds, greaterThan(0.1));

    // Running they go faster, up to 2.2 times as fast.
    final runner = _person(9, 13.5, 2.5)
      ..fleeing = true
      ..goTo(_at(13, 22), _size, Task.move, r);
    final lone = _tribe(m, _at(13, 2), [runner]);
    var fastest = 0.0;
    for (var k = 0; k < 200; k++) {
      walkPeople(lone, m, _dt, r);
      final d = (runner.x - runner.px).abs() + (runner.y - runner.py).abs();
      expect(
        d,
        lessThanOrEqualTo(Person.speed * Person.runFactor * _dt + 1e-9),
      );
      if (d > fastest) fastest = d;
    }
    expect(fastest, greaterThan(Person.speed * _dt * 2));
  });

  test('they go out and come back to the camp', () {
    final m = _map();
    final camp = _at(5, 14);
    final adults = [for (var i = 0; i < 4; i++) _person(i, 5.5, 14.5)];
    final child = _person(7, 5.5, 14.5, age: 6);
    final t = _tribe(m, camp, [...adults, child]);
    final r = WorldRandom(5);
    final trips = {for (final p in adults) p.id: 0};
    final out = {for (final p in adults) p.id: false};
    int far(Person p) => (p.x.floor() - 5).abs() > (p.y.floor() - 14).abs()
        ? (p.x.floor() - 5).abs()
        : (p.y.floor() - 14).abs();
    // At 0.5 cells a second and 17 seconds to the year a trip of four
    // cells and back takes more than a year: twenty years of trips.
    for (var k = 0; k < 20 * Nature.stepsPerYear; k++) {
      walkPeople(t, m, _dt, r);
      for (final p in adults) {
        if (far(p) > 3) out[p.id] = true;
        if (out[p.id]! && far(p) <= 1) {
          out[p.id] = false;
          trips[p.id] = trips[p.id]! + 1;
        }
      }
    }
    for (final p in adults) {
      expect(trips[p.id], greaterThanOrEqualTo(10), reason: p.name);
    }
    expect(t.camp, camp);
  });

  test('one come to drink goes back to the camp, a mover on to it', () {
    final m = _map();
    final camp = _at(5, 14);
    // At the lake's bank, and short of the new camp.
    final drinker = _person(1, 3.5, 11.5)..task = Task.drink;
    final mover = _person(2, 6.5, 3.5)..task = Task.move;
    // Across the river from the camp: no way leads there, they rest.
    final across = _person(3, 22.5, 3.5)..task = Task.move;
    final t = _tribe(m, camp, [drinker, mover, across]);
    walkPeople(t, m, _dt, WorldRandom(7));
    expect(drinker.task, Task.home);
    expect(drinker.ty.floor() * _size + drinker.tx.floor(), camp);
    expect(mover.task, Task.move);
    expect(mover.ty.floor() * _size + mover.tx.floor(), camp);
    expect(across.task, Task.rest);
  });

  test('the camp stands by drinking water', () {
    final m = _map();
    // From the middle of the land between the lake and the wall.
    for (final from in [_at(5, 3), _at(5, 11), _at(6, 20), _at(10, 14)]) {
      final t = _tribe(m, from, [_person(1, 5.5, 3.5)]);
      final camp = t.chooseCamp(m)!;
      final water = m.land.water[camp];
      expect(m.walk[camp], isTrue);
      expect(water == Water.none || water == Water.marsh, isTrue);
      expect(m.drinkSteps[camp], inInclusiveRange(1, Tribe.campWater));
      expect(m.pieces.id[camp], m.pieces.id[from]);
    }
    // Where a bank is a step away, the camp is on it.
    final t = _tribe(m, _at(5, 11), [_person(1, 5.5, 11.5)]);
    expect(m.drinkSteps[t.chooseCamp(m)!], 1);
    // Seen cells only.
    final seen = _tribe(m, _at(5, 11), [_person(1, 5.5, 11.5)]);
    final camp = seen.chooseCamp(m, seen: (i) => i % _size >= 14);
    expect(camp! % _size, greaterThanOrEqualTo(14));
    expect(m.drinkSteps[camp], inInclusiveRange(1, Tribe.campWater));
    // Nothing seen: no camp.
    expect(seen.chooseCamp(m, seen: (_) => false), isNull);
  });

  test('a pull counts a camp so many steps nearer', () {
    final m = _map();
    final from = _at(5, 11);
    final t = _tribe(m, from, [_person(1, 5.5, 11.5)]);
    final base = t.chooseCamp(m)!;
    final ways = m.waysTo(from);
    int cost(int i) => ways[i] + 2 * math.max(0, m.drinkSteps[i] - 1);
    final dear = [
      for (var i = 0; i < ways.length; i++)
        if (i != base &&
            t.chooseCamp(m, ok: (c) => c == i) == i &&
            cost(i) == cost(base) + 3)
          i,
    ].first;
    expect(t.chooseCamp(m, pull: (i) => i == dear ? 4 : 0), dear);
    expect(t.chooseCamp(m, pull: (i) => i == dear ? 2 : 0), base);
    // A pull asks no less of the camp.
    expect(
      t.chooseCamp(m, pull: (i) => i == dear ? 99 : 0, ok: (i) => i != dear),
      base,
    );
  });

  test('they never walk into water, mountains or out of the map', () {
    final m = _map();
    final r = WorldRandom(6);
    // Camps at the corner of the map and by the wall, where a draw easily
    // lands outside or on the mountain.
    for (final (cx, cy) in [(0, 0), (7, 10), (23, 23), (13, 4)]) {
      final people = [
        for (var i = 0; i < 5; i++)
          _person(i, cx + 0.5, cy + 0.5, age: i * 7.0),
      ];
      final t = _tribe(m, _at(cx, cy), people);
      for (var k = 0; k < 10 * Nature.stepsPerYear; k++) {
        walkPeople(t, m, _dt, r);
        for (final p in people) {
          expect(p.x, inInclusiveRange(0, _size - 1e-9));
          expect(p.y, inInclusiveRange(0, _size - 1e-9));
          expect(
            m.walk[p.y.floor() * _size + p.x.floor()],
            isTrue,
            reason: '${p.name} at (${p.x}, ${p.y}) in step $k',
          );
        }
      }
    }
  });
}
