import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/forest.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/drink_map.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _size = 24;

int _at(int x, int y) => y * _size + x;

/// A meadow [size] across at height 1, with [water], [heights] and [snow]
/// laid on it by cell.
WorldLand _land({
  Map<int, Water> water = const {},
  Map<int, int> heights = const {},
  Set<int> snow = const {},
  int Function(int i)? height,
  int size = _size,
}) {
  final n = size * size;
  return WorldLand(
    size: size,
    inside: List.filled(n, true),
    height: [for (var i = 0; i < n; i++) heights[i] ?? height?.call(i) ?? 1],
    ground: List.filled(n, Ground.meadow),
    water: [for (var i = 0; i < n; i++) water[i] ?? Water.none],
    snow: [for (var i = 0; i < n; i++) snow.contains(i)],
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

/// The forest of [land] with [wooded] cells grown into trees and no others.
Forest _forest(WorldLand land, Set<int> wooded) {
  final c = StartConditions.of(Preset.broadleaf);
  final forest = Forest.start(land, c, NatureMap(land), WorldRandom(1));
  final tree = c.spec.treesOf(c.forest).keys.first;
  for (var i = 0; i < land.size * land.size; i++) {
    forest.tree[i] = null;
    forest.age[i] = 0;
  }
  for (final i in wooded) {
    forest.tree[i] = tree;
    forest.age[i] = tree.growYears.toDouble();
  }
  return forest;
}

DrinkMap _drinks(WorldLand land, [Set<int> wooded = const {}]) =>
    DrinkMap.read(PeopleMap(land, NatureMap(land)), _forest(land, wooded));

/// A corridor along row 10 between mountains, a river above it at each of
/// [springs]' columns, so that each such column drinks.
DrinkMap _corridor(List<int> springs) {
  final land = _land(
    height: (i) => i ~/ _size == 10 ? 1 : 4,
    water: {for (final x in springs) _at(x, 9): Water.river},
  );
  return _drinks(land);
}

/// Steps counted here, apart from [DrinkMap], from the cells it drinks on.
List<int> _bfs(PeopleMap m, List<bool> drinks) {
  final size = m.size;
  final steps = List.filled(size * size, NatureMap.unreached);
  final queue = Queue<int>();
  for (var i = 0; i < steps.length; i++) {
    if (drinks[i]) {
      steps[i] = 0;
      queue.add(i);
    }
  }
  while (queue.isNotEmpty) {
    final i = queue.removeFirst();
    final x = i % size, y = i ~/ size;
    for (final (dx, dy) in const [(-1, 0), (1, 0), (0, -1), (0, 1)]) {
      final a = x + dx, b = y + dy;
      if (a < 0 || b < 0 || a >= size || b >= size) continue;
      final j = b * size + a;
      if (m.walk[j] && steps[j] > steps[i] + 1) {
        steps[j] = steps[i] + 1;
        queue.add(j);
      }
    }
  }
  return steps;
}

void main() {
  test('they drink on fresh water, beside it, on snow and beside it, and in '
      'a wood of forestFrom', () {
    final land = _land(
      water: {
        for (var y = 0; y < 8; y++) _at(5, y): Water.river,
        _at(15, 10): Water.stream,
      },
      snow: {_at(20, 20)},
    );
    final wooded = {
      _at(10, 3), _at(11, 3), // two: too few
      _at(10, 10), _at(11, 10), _at(12, 10), // three
    };
    final d = _drinks(land, wooded);
    expect(d.drinks[_at(5, 8)], isTrue, reason: 'bank of the river');
    expect(d.drinks[_at(4, 5)], isTrue, reason: 'bank of the river');
    expect(d.drinks[_at(3, 5)], isFalse, reason: 'two steps from the river');
    expect(d.drinks[_at(15, 10)], isTrue, reason: 'in the stream');
    expect(d.drinks[_at(14, 10)], isTrue, reason: 'bank of the stream');
    expect(d.drinks[_at(13, 10)], isFalse, reason: 'two steps from it');
    expect(d.drinks[_at(20, 20)], isTrue, reason: 'on snow');
    expect(d.drinks[_at(21, 20)], isTrue, reason: 'beside snow');
    expect(d.drinks[_at(21, 21)], isFalse, reason: 'snow only on a diagonal');
    expect(d.drinks[_at(22, 20)], isFalse, reason: 'two steps from snow');
    expect(Thirst.forestFrom, 3);
    expect(d.drinks[_at(11, 3)], isFalse, reason: 'forestFrom - 1 wooded');
    expect(d.drinks[_at(11, 4)], isFalse, reason: 'forestFrom - 1 wooded');
    expect(d.drinks[_at(11, 10)], isTrue, reason: 'forestFrom wooded');
    expect(d.drinks[_at(11, 11)], isTrue, reason: 'forestFrom wooded');
    expect(d.drinks[_at(8, 12)], isFalse, reason: 'dry and bare');
    expect(() => d.drinks[0] = true, throwsUnsupportedError);
  });

  test('on a real world they drink where the water is and steps are the '
      'nearest', () {
    final w = World.create(StartConditions.of(Preset.broadleaf), 1);
    final m = PeopleMap(w.land, NatureMap(w.land));
    final forest = Forest.start(
      w.land,
      StartConditions.of(Preset.broadleaf),
      m.nature,
      WorldRandom(1),
    );
    final d = DrinkMap.read(m, forest);
    final size = m.size;
    var any = false;
    for (var i = 0; i < size * size; i++) {
      if (!m.walk[i]) {
        expect(d.drinks[i], isFalse);
        continue;
      }
      if (m.drinkSteps[i] <= 1) expect(d.drinks[i], isTrue);
      any = any || d.drinks[i];
    }
    expect(any, isTrue);
    expect(d.steps, _bfs(m, d.drinks));
  });

  test('steps lead down to the nearest drink', () {
    final land = _land(
      water: {for (var y = 0; y < 12; y++) _at(5, y): Water.river},
      heights: {_at(19, 3): 4, _at(21, 3): 4, _at(20, 2): 4, _at(20, 4): 4},
    );
    final m = PeopleMap(land, NatureMap(land));
    final d = DrinkMap.read(m, _forest(land, const {}));
    expect(d.steps, _bfs(m, d.drinks));
    for (var i = 0; i < _size * _size; i++) {
      if (!m.walk[i]) continue;
      final to = d.nearest(i);
      if (d.steps[i] == NatureMap.unreached) {
        expect(to, -1, reason: 'cell $i');
        continue;
      }
      expect(to, greaterThanOrEqualTo(0), reason: 'cell $i');
      expect(d.drinks[to], isTrue, reason: 'cell $i');
      expect(d.steps[to], 0, reason: 'cell $i');
    }
    final far = _at(15, 20);
    expect(d.steps[far], greaterThan(8));
    expect(d.steps[_at(20, 3)], NatureMap.unreached, reason: 'walled in');
    expect(d.nearest(_at(20, 3)), -1);
    expect(d.nearest(_at(19, 3)), -1, reason: 'a mountain');
    expect(d.steps[_at(4, 5)], 0);
    expect(d.nearest(_at(4, 5)), _at(4, 5));
    expect(d.nearest(_at(2, 5)), _at(4, 5), reason: 'first of the way down');
    expect(() => d.steps[0] = 1, throwsUnsupportedError);
  });

  test('watered reaches across dry land of dry cells and no farther', () {
    // Drinks at columns 0, 6 and 12; five dry cells between each pair.
    final joined = _corridor([0, 6, 12]);
    final a = joined.watered(_at(0, 10), dry: 5);
    for (var x = 0; x <= 12; x++) {
      expect(a[_at(x, 10)], 1, reason: 'column $x');
    }
    expect(a[_at(13, 10)], 1, reason: 'five dry cells beyond 12');
    expect(a[_at(17, 10)], 1);
    expect(a[_at(18, 10)], 0, reason: 'a sixth dry cell');
    expect(a[_at(0, 9)], 0, reason: 'the river');
    expect(a[_at(3, 3)], 0, reason: 'a mountain');

    // Six dry cells between columns 0 and 7.
    final cut = _corridor([0, 7]);
    final b = cut.watered(_at(0, 10), dry: 5);
    expect(b[_at(5, 10)], 1);
    expect(b[_at(6, 10)], 0);
    expect(b[_at(7, 10)], 0, reason: 'a drink, but out of reach');
    expect(b[_at(10, 10)], 0);
    expect(cut.watered(_at(0, 10), dry: 6)[_at(10, 10)], 1);
    final all = cut.watered(_at(0, 10));
    expect(all[_at(19, 10)], 1, reason: 'twelve dry cells past column 7');
    expect(all[_at(20, 10)], 0, reason: 'a thirteenth');
  });

  test('watered goes round along the water when the straight way is dry', () {
    // Two cells wide: a river of one cell would hold fords.
    final land = _land(
      water: {
        for (var x = 0; x < _size; x++) ...{
          _at(x, 10): Water.river,
          _at(x, 11): Water.river,
        },
      },
    );
    final d = _drinks(land);
    final from = _at(2, 9);
    final w = d.watered(from, dry: 7);
    expect(w[from], 1);
    expect(w[_at(20, 9)], 1, reason: 'along the bank');
    expect(w[_at(20, 2)], 1, reason: 'seven dry cells beyond the bank');
    expect(w[_at(20, 1)], 0, reason: 'eight');
    expect(w[_at(2, 2)], 1, reason: 'seven dry cells straight up');
    expect(w[_at(2, 1)], 0, reason: 'eight');
    expect(w[_at(10, 2)], 1, reason: 'bank, then seven up');
    expect(w[_at(10, 12)], 0, reason: 'across the river');
  });

  test('at the edge of the map a wood counts only the cells on it', () {
    const last = _size - 1;
    final d = _drinks(_land(), {
      // A corner of forestFrom: the corner and its two neighbours.
      _at(0, 0), _at(1, 0), _at(0, 1),
      // Two at the opposite corner: too few.
      _at(last, last), _at(last - 1, last),
      // A column along the right edge, one cell before the left edge's
      // cells by number: they are no neighbours of the left edge.
      _at(last, 9), _at(last, 10), _at(last, 11),
    });
    expect(Thirst.forestFrom, 3);
    expect(d.drinks[_at(0, 0)], isTrue, reason: 'a wooded corner');
    expect(d.drinks[_at(last, last)], isFalse, reason: 'forestFrom - 1');
    expect(d.drinks[_at(last, 10)], isTrue, reason: 'on the right edge');
    expect(d.drinks[_at(0, 10)], isFalse, reason: 'no wood across the map');
    expect(d.drinks[_at(0, 11)], isFalse, reason: 'no wood across the map');
  });

  test('a well drinks in dry land, the cells round it do not', () {
    final land = _land(heights: {_at(3, 3): 4});
    final m = PeopleMap(land, NatureMap(land));
    final well = _at(12, 12), high = _at(3, 3);
    expect(m.walk[high], isFalse, reason: 'the mountain cell');
    final forest = _forest(land, const {});
    final dry = DrinkMap.read(m, forest);
    expect(dry.drinks.where((d) => d), isEmpty, reason: 'dry land');
    final d = DrinkMap.read(m, forest, wells: [well, high]);
    expect(d.drinks[well], isTrue);
    expect(d.steps[well], 0);
    expect(d.drinks[well + 1], isFalse);
    expect(d.steps[well + 1], 1);
    expect(d.steps[well + _size], 1);
    expect(d.drinks[high], isFalse);
    expect(
      [
        for (var i = 0; i < _size * _size; i++)
          if (d.drinks[i]) i,
      ],
      [well],
    );
    final back = DrinkMap.fromJson(d.toJson(), m);
    expect(back.drinks, d.drinks);
    expect(back.steps, d.steps);
  });

  test('a drink map read back is the same', () {
    final land = _land(
      water: {for (var y = 0; y < 12; y++) _at(5, y): Water.river},
      snow: {_at(20, 20)},
    );
    final m = PeopleMap(land, NatureMap(land));
    final d = DrinkMap.read(
      m,
      _forest(land, {_at(10, 10), _at(11, 10), _at(12, 10)}),
    );
    final back = DrinkMap.fromJson(d.toJson(), m);
    expect(back.drinks, d.drinks);
    expect(back.steps, d.steps);
    expect(() => DrinkMap.fromJson('AAAA', m), throwsFormatException);
  });

  test('a drink map with a drink where no one walks or past the last cell '
      'is not read', () {
    // Five across: 25 cells in four bytes, seven bits past the last cell.
    final small = _land(water: {12: Water.river}, size: 5);
    final s = PeopleMap(small, NatureMap(small));
    final fine = base64Decode(DrinkMap.read(s, _forest(small, {})).toJson());
    expect(fine, hasLength(4));
    expect(DrinkMap.fromJson(base64Encode(fine), s).drinks, hasLength(25));
    final past = Uint8List.fromList(fine)..[3] |= 1 << 1;
    expect(
      () => DrinkMap.fromJson(base64Encode(past), s),
      throwsFormatException,
    );
    final land = _land(water: {_at(8, 8): Water.lake});
    final m = PeopleMap(land, NatureMap(land));
    expect(m.walk[_at(8, 8)], isFalse, reason: 'no one walks on the lake');
    final bytes = base64Decode(DrinkMap.read(m, _forest(land, {})).toJson());
    final i = _at(8, 8);
    expect(DrinkMap.fromJson(base64Encode(bytes), m).drinks[i], isFalse);
    bytes[i >> 3] |= 1 << (i & 7);
    expect(
      () => DrinkMap.fromJson(base64Encode(bytes), m),
      throwsFormatException,
    );
  });

  test('a thirst lasts dryCells of walking, three quarters for a child', () {
    Person p(double age) =>
        Person(id: 1, name: 'P', female: false, age: age, life: 50, x: 0, y: 0);
    expect(Thirst.limit(p(25)), Thirst.dryCells / Person.speed);
    expect(
      Thirst.limit(p(5)),
      Thirst.dryCells / Person.speed * Thirst.childShare,
    );
    expect(Thirst.spare, 2);
  });

  test('legs go stage to stage no longer than a leg', () {
    final d = _corridor([0, 6, 12, 18]);
    final legs = d.legs(_at(0, 10), leg: 7);
    final to = _at(18, 10);
    expect(legs.reaches(to), isTrue);
    final route = legs.route(to);
    expect(route.last, to);
    expect(route, [_at(6, 10), _at(12, 10), _at(18, 10)]);
    var at = _at(0, 10);
    for (final stage in route) {
      expect(d.camps(stage), isTrue);
      expect((stage % _size - at % _size).abs(), lessThanOrEqualTo(7));
      at = stage;
    }
  });

  test('no route across a gap longer than a leg', () {
    final d = _corridor([0, 10]);
    final legs = d.legs(_at(0, 10), leg: 7);
    expect(legs.reaches(_at(6, 10)), isTrue);
    expect(legs.reaches(_at(7, 10)), isFalse);
    expect(legs.reaches(_at(10, 10)), isFalse, reason: 'a drink, out of reach');
    expect(legs.route(_at(10, 10)), isEmpty);
    expect(legs.route(_at(7, 10)), isEmpty);
  });

  test('a near goal is one leg', () {
    final d = _corridor([0]);
    final legs = d.legs(_at(0, 10), leg: 7);
    expect(legs.route(_at(5, 10)), [_at(5, 10)]);
    expect(legs.route(_at(0, 10)), isEmpty, reason: 'already there');
  });

  test('a long leg goes only across dry land', () {
    // Places to drink at 3 and 6 steps, then none for 13 steps: with a leg
    // of 25 the way stops within a near leg of 7 where it can, and goes
    // farther only to cross the dry land, to the first place past it.
    final d = _corridor([0, 3, 6, 19, 23]);
    final legs = d.legs(_at(0, 10), leg: 25, near: 7);
    expect(legs.route(_at(23, 10)), [_at(6, 10), _at(19, 10), _at(23, 10)]);
    expect(legs.route(_at(5, 10)), [_at(5, 10)]);
    // Without [near] the leg is the whole of it.
    final long = d.legs(_at(0, 10), leg: 25);
    expect(long.route(_at(23, 10)), [_at(23, 10)]);
  });

  test('the legs last asked for are kept, not counted anew', () {
    final d = _corridor([0, 6, 12, 18]);
    final from = _at(0, 10);
    final legs = d.legs(from, leg: 7);
    expect(d.legsCounted, 1);
    expect(d.legs(from, leg: 7), same(legs));
    expect(d.legs(from, leg: 7, near: 7), same(legs), reason: 'near as leg');
    expect(d.legs(from, leg: 25, near: 7), isNot(same(legs)));
    expect(d.legsCounted, 2);
    // Others fill the rest of what is kept; one more lets the first go.
    for (var k = 0; k < DrinkMap.legsKept - 2; k++) {
      d.legs(_at(k % 19, 10), leg: 8 + k);
    }
    expect(d.legsCounted, DrinkMap.legsKept);
    expect(d.legs(from, leg: 7), same(legs), reason: 'asked last, kept');
    d.legs(_at(1, 10), leg: 99);
    expect(d.legs(from, leg: 25, near: 7).route(_at(18, 10)), [
      _at(6, 10),
      _at(12, 10),
      _at(18, 10),
    ]);
    expect(d.legsCounted, DrinkMap.legsKept + 2, reason: 'counted again');
  });

  test('a river cell is no stage', () {
    final land = _land(
      height: (i) => i ~/ _size == 10 ? 1 : 4,
      water: {_at(8, 10): Water.stream, _at(0, 9): Water.river},
    );
    final d = _drinks(land);
    expect(d.drinks[_at(8, 10)], isTrue);
    expect(d.camps(_at(8, 10)), isFalse);
    expect(d.camps(_at(7, 10)), isTrue, reason: 'the bank');
    final legs = d.legs(_at(0, 10), leg: 7);
    expect(legs.route(_at(9, 10)), [_at(7, 10), _at(9, 10)]);
    expect(legs.route(_at(8, 10)), [_at(7, 10), _at(8, 10)]);
    expect(legs.reaches(_at(8, 10)), isTrue);
  });

  test('legs are the same each time', () {
    final d = _corridor([0, 6, 12, 18]);
    final a = d.legs(_at(0, 10), leg: 7).route(_at(18, 10));
    final b = d.legs(_at(0, 10), leg: 7).route(_at(18, 10));
    expect(a, b);
    expect(a, isNotEmpty);
  });

  test('a leg is the longest stage a child walks, more with vessels', () {
    expect(Thirst.legCells(), 7);
    expect(Thirst.legCells(vessels: true), 25);
  });

  test('every route over an open field is a valid walk by stages', () {
    final rivers = [
      _at(3, 3), _at(10, 5), _at(15, 12), _at(6, 14), _at(12, 16), //
      _at(18, 4), _at(8, 9), _at(9, 9), _at(2, 18), _at(14, 8),
    ];
    final land = _land(water: {for (final r in rivers) r: Water.river});
    final m = PeopleMap(land, NatureMap(land));
    final d = DrinkMap.read(m, _forest(land, const {}));
    final from = _at(2, 3);
    expect(d.camps(from), isTrue);
    final legs = d.legs(from, leg: 7);
    var reached = 0;
    for (var i = 0; i < _size * _size; i++) {
      if (!legs.reaches(i) || i == from) continue;
      reached++;
      final route = legs.route(i);
      expect(route, isNotEmpty, reason: 'cell $i');
      expect(route.last, i, reason: 'cell $i');
      for (final stage in route.take(route.length - 1)) {
        expect(d.camps(stage), isTrue, reason: 'cell $i via $stage');
      }
      var at = from;
      for (final stage in route) {
        final steps = _bfs(m, [
          for (var j = 0; j < m.walk.length; j++) j == at,
        ]);
        expect(steps[stage], lessThanOrEqualTo(7), reason: 'cell $i');
        at = stage;
      }
    }
    expect(reached, greaterThan(100));
  });
}
