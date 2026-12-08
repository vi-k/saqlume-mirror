import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

const _size = 16;

/// A meadow [_size] across at height 1, with [ground], [water] and
/// [heights] laid on it by cell, and [outside] cells not shown.
WorldLand _land({
  Map<int, Ground> ground = const {},
  Map<int, Water> water = const {},
  Map<int, int> heights = const {},
  Set<int> outside = const {},
}) {
  const n = _size * _size;
  return WorldLand(
    size: _size,
    inside: [for (var i = 0; i < n; i++) !outside.contains(i)],
    height: [for (var i = 0; i < n; i++) heights[i] ?? 1],
    ground: [for (var i = 0; i < n; i++) ground[i] ?? Ground.meadow],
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

/// The broadleaf world of seed 1, a small one, at the tick its people
/// came. Shared by the cases, each of which reads a copy.
final _arrival = () {
  final w = World.create(
    StartConditions.of(Preset.broadleaf),
    1,
    size: WorldLand.baseSize,
  );
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  return w;
}();

/// [w] read back from its JSON, as from disk, with the ground of [cells]
/// laid as [ground]: the land changed under the same nature and people.
World _read(World w, {Iterable<int> cells = const [], Ground? ground}) {
  final json = jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>;
  final laid = (json['land']! as Map<String, Object?>)['ground']! as List;
  for (final i in cells) {
    laid[i] = ground!.name;
  }
  return World.fromJson(json);
}

/// The cells of [w] its people walk on.
List<int> _walked(World w) {
  final walk = w.people.mapOf(w).walk;
  return [
    for (var i = 0; i < walk.length; i++)
      if (walk[i]) i,
  ];
}

/// [w] read back with all the land its people walk on laid as [ground].
World _laid(World w, Ground ground) =>
    _read(w, cells: _walked(w), ground: ground);

/// One step of nature and of the people of [w].
void _step(World w) {
  for (var k = 0; k < Nature.ticksPerStep; k++) {
    w.step();
  }
}

/// The notes in [notes] of the tribe learning stone.
List<NatureNote> _stone(List<NatureNote> notes) => [
  for (final n in notes)
    if (n.event == ChronicleEvent.learnedStone) n,
];

void main() {
  test('rock and the land beside rock or a mountain are full stone; a '
      'stream, its banks and sand by the sea are pebbles; the rest none', () {
    final land = _land(
      ground: {
        _at(2, 2): Ground.rock,
        _at(2, 8): Ground.mountain,
        _at(13, 13): Ground.sand,
        _at(5, 12): Ground.sand,
        _at(9, 12): Ground.rock,
      },
      heights: {_at(2, 8): 5},
      water: {
        for (var y = 0; y < 5; y++) _at(9, y): Water.stream,
        for (var y = 6; y < 10; y++) _at(13, y): Water.river,
        _at(14, 13): Water.sea,
        _at(15, 13): Water.sea,
        _at(5, 13): Water.lake,
        _at(10, 12): Water.stream,
      },
      outside: {_at(0, 15)},
    );
    final m = PeopleMap(land, NatureMap(land));
    expect(PeopleMap.rockStone, 1.0);
    expect(PeopleMap.pebbleStone, 0.25);
    final cases = <(String, int, double)>[
      ('rock', _at(2, 2), 1.0),
      ('beside rock', _at(3, 2), 1.0),
      ('beside rock, above', _at(2, 1), 1.0),
      ('aslant of rock', _at(3, 3), 0),
      ('beside a mountain', _at(3, 8), 1.0),
      ('under a mountain', _at(2, 9), 1.0),
      ('a mountain, not walked on', _at(2, 8), 0),
      ('a stream', _at(9, 2), 0.25),
      ('beside a stream', _at(10, 2), 0.25),
      ('beside a river', _at(12, 7), 0.25),
      ('a river, not walked on', _at(13, 7), 0),
      ('sand by the sea', _at(13, 13), 0.25),
      ('the sea', _at(14, 13), 0),
      ('sand by a lake', _at(5, 12), 0),
      ('rock beside a stream', _at(9, 12), 1.0),
      ('meadow far from both', _at(6, 6), 0),
      ('off the inside', _at(0, 15), 0),
    ];
    for (final (name, cell, stone) in cases) {
      expect(m.stoneAt(cell), stone, reason: name);
    }
    expect(m.stoneAt(-1), 0, reason: 'off the map');
    expect(m.stoneAt(_size * _size), 0, reason: 'off the map');
  });

  test('rock at one edge of the map is not beside the other edge of the next '
      'or the last row', () {
    final land = _land(
      ground: {_at(_size - 1, 3): Ground.rock, _at(0, 6): Ground.rock},
      water: {_at(_size - 1, 9): Water.stream, _at(0, 12): Water.stream},
    );
    final m = PeopleMap(land, NatureMap(land));
    expect(m.stoneAt(_at(_size - 1, 3)), PeopleMap.rockStone);
    expect(m.stoneAt(_at(_size - 2, 3)), PeopleMap.rockStone);
    expect(m.stoneAt(_at(0, 4)), 0, reason: 'the cell after the rock');
    expect(m.stoneAt(_at(_size - 1, 5)), 0, reason: 'the cell before rock');
    expect(m.stoneAt(_at(0, 10)), 0, reason: 'the cell after a stream');
    expect(m.stoneAt(_at(_size - 1, 11)), 0, reason: 'the cell before one');
  });

  test('the stone of the cells follows the land when it changes', () {
    final w = _read(_arrival);
    final m = w.people.mapOf(w);
    final size = w.land.size;
    final cell = _walked(w).firstWhere((i) {
      final x = i % size;
      return m.stoneAt(i) == 0 &&
          x > 0 &&
          x < size - 1 &&
          m.walk[i + 1] &&
          m.stoneAt(i + 1) == 0 &&
          w.nature.volcano.heat[i] == 0;
    });
    expect(m.stoneAt(cell + 1), 0);
    w.nature.volcano.landChanged(w.land.changed(ground: {cell: Ground.rock}));
    _step(w);
    final now = w.people.mapOf(w);
    expect(now, isNot(same(m)));
    expect(now.stoneAt(cell), PeopleMap.rockStone);
    expect(now.stoneAt(cell + 1), PeopleMap.rockStone);
  });

  test('a grown person by full stone adds their seconds to the tribe; a '
      'child and one who died on the step add none', () {
    final w = _laid(_arrival, Ground.rock);
    final m = w.people.mapOf(w);
    final t = w.people.tribe!;
    expect(t.stoneTime, 0);
    final grown = t.people.firstWhere((p) => !p.child);
    final child = t.people.firstWhere((p) => p.child);
    final doomed = t.people.lastWhere((p) => !p.child);
    expect(doomed, isNot(same(grown)));
    t.people
      ..clear()
      ..addAll([grown, child, doomed]);
    // Starved far past bearing: they die on the first step.
    doomed.hunger = 1e6;
    const steps = 20;
    for (var k = 0; k < steps; k++) {
      final cell = grown.y.floor() * m.size + grown.x.floor();
      expect(m.stoneAt(cell), PeopleMap.rockStone);
      w.people.step(w);
      expect(t.people, isNot(contains(doomed)));
    }
    expect(t.people, [grown, child]);
    expect(t.stoneTime, closeTo(steps * Nature.stepSeconds, 1e-9));
    expect(t.knowsStone, isFalse);
  });

  test('the tribe learns stone once, at People.stoneNeed, told once', () {
    final w = _laid(_arrival, Ground.rock);
    final t = w.people.tribe!;
    t.stoneTime = People.stoneNeed - Nature.stepSeconds / 2;
    expect(t.knowsStone, isFalse);
    final notes = _stone(w.people.step(w));
    expect(t.stoneTime, greaterThanOrEqualTo(People.stoneNeed));
    expect(notes, hasLength(1));
    expect(notes.single.args, isEmpty);
    expect(t.knowsStone, isTrue);
    final known = [
      for (final k in t.knowledge.entries)
        if (k.what == Knowing.stone) k,
    ];
    expect(known, hasLength(1));
    expect(known.single.year, w.year);
    expect(known.single.species, isNull);
    expect(known.single.food, isNull);
    expect(known.single.by, isNull);
    for (var k = 0; k < 20; k++) {
      expect(_stone(w.people.step(w)), isEmpty);
    }
    expect(
      [for (final k in t.knowledge.entries) k.what]
          .where((k) => k == Knowing.stone),
      hasLength(1),
    );
  });

  test('stone draws nothing from the random: by stone and by none the '
      'people go on the same', () {
    final rock = _laid(_arrival, Ground.rock);
    final none = _laid(_arrival, Ground.meadow);
    for (var k = 0; k < 40; k++) {
      rock.people.step(rock);
      none.people.step(none);
    }
    final a = rock.people.tribe!, b = none.people.tribe!;
    expect(a.stoneTime, greaterThan(b.stoneTime));
    expect(a.stoneTime, lessThan(People.stoneNeed));
    expect(rock.people.random.state, none.people.random.state);
    expect(
      jsonEncode([for (final p in a.people) p.toJson()]),
      jsonEncode([for (final p in b.people) p.toJson()]),
    );
  });

  test('the time by stone and the stone known read back as written; a '
      'tribe written before reads with none', () {
    final t = Tribe(
      people: [],
      camp: 3,
      arrivedYear: 20,
      arrivedCount: 0,
      stoneTime: 12.5,
    )..knowledge.add(const Known(Knowing.stone, year: 24));
    Tribe back(Map<String, Object?> json) =>
        Tribe.fromJson(jsonDecode(jsonEncode(json)) as Map<String, Object?>);
    final read = back(t.toJson());
    expect(read.stoneTime, 12.5);
    expect(read.knowsStone, isTrue);
    expect(read.knowledge.entries.single.year, 24);
    expect(jsonEncode(read.toJson()), jsonEncode(t.toJson()));

    final fresh = Tribe(people: [], camp: 3, arrivedYear: 20, arrivedCount: 0);
    expect(fresh.toJson().containsKey('stoneTime'), isFalse);
    final old = back(t.toJson()..remove('stoneTime'));
    expect(old.stoneTime, 0);
  });

  test('a world read back after the tribe learnt stone keeps it and does '
      'not tell it again', () {
    final w = _read(_arrival);
    // Enough already: the next step of the people learns it, wherever
    // they stand.
    w.people.tribe!.stoneTime = People.stoneNeed;
    _step(w);
    List<ChronicleEntry> told(World w) => [
      for (final e in w.chronicle.entries)
        if (e.event == ChronicleEvent.learnedStone) e,
    ];
    expect(told(w), hasLength(1));
    expect(w.people.tribe!.knowsStone, isTrue);
    final back = _read(w);
    expect(back.people.tribe!.knowsStone, isTrue);
    expect(back.people.tribe!.stoneTime, w.people.tribe!.stoneTime);
    for (var k = 0; k < 10; k++) {
      _step(back);
    }
    expect(told(back), hasLength(1));
  });

  test('a tribe brought after one died out knows no stone and counts from '
      'nothing', () {
    final w = _read(_arrival);
    final first = w.people.tribe!
      ..stoneTime = 40
      ..knowledge.add(const Known(Knowing.stone, year: 21));
    first.people.clear();
    w.people.step(w);
    expect(w.people.tribe, isNull);
    expect(w.bringPeople(), isTrue);
    final next = w.people.tribe!;
    expect(next, isNot(same(first)));
    expect(next.stoneTime, 0);
    expect(next.knowsStone, isFalse);
  });
}
