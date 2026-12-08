import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

int _apart(int a, int b, int size) =>
    math.max((a % size - b % size).abs(), (a ~/ size - b ~/ size).abs());

/// The world of [preset] and [seed] once its people came and lived a year
/// at the camp they came to.
World _settled(Preset preset, int seed) {
  final w = World.create(StartConditions.of(preset), seed);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
    _step(w);
    final t = w.people.tribe!;
    if (!t.moving && t.moveRest > Nature.secondsPerYear / 2) break;
  }
  return w;
}

void _step(World w) {
  for (var k = 0; k < Nature.ticksPerStep; k++) {
    w.step();
  }
}

World _copy(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// [w] settled, and beside its tribe a second one, the people of which live
/// long, at a camp by the water no nearer than [People.farMove].
World _twoTribes() {
  final w = _settled(Preset.broadleaf, 3);
  final people = w.people, first = people.tribe!;
  final m = people.mapOf(w), size = m.size;
  final camp = first.chooseCamp(
    m,
    drinkSteps: people.drinkOf(w).steps,
    ok: (i) => _apart(i, first.camp, size) >= People.farMove,
  )!;
  final x = camp % size + 0.5, y = camp ~/ size + 0.5;
  people.tribes.add(
    Tribe(
      id: people.nextTribe++,
      people: [
        for (var k = 0; k < 6; k++)
          Person(
            id: people.nextId++,
            name: 'Second $k',
            female: k.isEven,
            age: k < 4 ? 20.0 + k : 8,
            life: 500,
            x: x,
            y: y,
          ),
      ],
      camp: camp,
      arrivedYear: w.year!,
      arrivedCount: 6,
    ),
  );
  return w;
}

/// [w] stepped until the year [year] begins.
void _until(World w, int year) {
  while (w.year! < year) {
    _step(w);
  }
}

/// The first tribe of [w] learns stone now: the year of it.
int _learnStone(World w) {
  final a = w.people.tribes.first;
  expect(a.knowsStone, isFalse);
  a.stoneTime = People.stoneNeed;
  final year = w.year!;
  _step(w);
  expect(w.year, year, reason: 'learnt in one year');
  expect(a.knowsStone, isTrue);
  return year;
}

/// What is on its way to the tribe numbered [to]: of a kind [what] of
/// knowing, if one is named.
List<Object?> _onWayTo(World w, int to, [String? what]) => [
  for (final e in w.people.sent.toJson())
    if ((e! as Map<String, Object?>)['to'] == to &&
        (what == null ||
            ((e as Map<String, Object?>)['known']! as Map)['what'] == what))
      e,
];

int _stones(Tribe t) =>
    t.knowledge.entries.where((k) => k.what == Knowing.stone).length;

WorldLand _land(
  int size, {
  Map<int, Water> water = const {},
  Map<int, int> heights = const {},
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

void main() {
  test('news steps go by land at one and by water at three', () {
    const size = 24;
    int at(int x, int y) => y * size + x;
    final land = _land(
      size,
      // A strip of lake two cells wide, down columns 10 and 11.
      water: {
        for (var y = 0; y < size; y++) ...{
          at(10, y): Water.lake,
          at(11, y): Water.lake,
        },
      },
      // A cell in the corner shut in by mountain.
      heights: {
        at(21, 21): 1,
        at(20, 21): 4,
        at(22, 21): 4,
        at(21, 20): 4,
        at(21, 22): 4,
      },
    );
    final m = PeopleMap(land, NatureMap(land));
    final steps = m.newsSteps(at(2, 5));
    expect(steps[at(2, 5)], 0);
    // By land alone: one a cell, side to side.
    expect(steps[at(9, 5)], 7);
    expect(steps[at(5, 9)], 3 + 4);
    // Over the water: 3 a cell of it, 6 more than the land would cost.
    expect(steps[at(11, 5)], steps[at(9, 5)] + 6);
    expect(steps[at(12, 5)], steps[at(9, 5)] + 6 + 1);
    expect(steps[at(15, 8)], 7 + 6 + 4 + 3);
    expect(steps[at(21, 21)], NatureMap.unreached);
  });

  test('knowledge reaches another tribe two years a step later', () {
    final w = _twoTribes();
    final a = w.people.tribes.first, b = w.people.tribes.last;
    final s = w.people.mapOf(w).newsSteps(a.camp)[b.camp];
    expect(s, lessThan(NatureMap.unreached));
    final y = _learnStone(w);
    expect(_onWayTo(w, b.id, 'stone'), isNotEmpty);
    expect(b.knowsStone, isFalse);
    _until(w, y + 2 * s - 1);
    expect(b.knowsStone, isFalse, reason: 'year ${w.year}');
    _until(w, y + 2 * s);
    expect(b.knowsStone, isTrue, reason: 'year ${w.year}');
    final known = b.knowledge.entries.singleWhere(
      (k) => k.what == Knowing.stone,
    );
    expect(known.year, y);
    expect(_onWayTo(w, b.id, 'stone'), isEmpty);
  });

  test('known knowledge does not come twice', () {
    final w = _twoTribes();
    final a = w.people.tribes.first, b = w.people.tribes.last;
    final s = w.people.mapOf(w).newsSteps(a.camp)[b.camp];
    final y = _learnStone(w);
    // B finds stone out by itself before the news is there.
    b.stoneTime = People.stoneNeed;
    _step(w);
    expect(b.knowsStone, isTrue);
    expect(_stones(b), 1);
    _until(w, y + 2 * s - 1);
    expect(_stones(b), 1);
    _until(w, y + 2 * s);
    expect(_stones(b), 1);
    // What B found out is not sent on to A, who knew it first.
    expect(_stones(a), 1);
  });

  test('no way, no knowledge', () {
    final w = _twoTribes();
    final a = w.people.tribes.first, b = w.people.tribes.last;
    final m = w.people.mapOf(w);
    // A camp where no feet and no boat go: on the mountains.
    b.camp = [
      for (var i = 0; i < w.land.size * w.land.size; i++)
        if (!m.walk[i] && w.land.inside[i] && w.land.water[i] == Water.none) i,
    ].first;
    expect(m.newsSteps(a.camp)[b.camp], NatureMap.unreached);
    // A tribe learns, at once and before either moves, of a poison.
    final food = Food.values.firstWhere((f) => f.poisonable);
    final p = a.people.first;
    p.x = a.camp % w.land.size + 0.5;
    p.y = a.camp ~/ w.land.size + 0.5;
    final notes = w.people.poison(w, p, food, 0, dies: false);
    expect(notes, isNotEmpty);
    expect(a.knowledge.knows(Knowing.poisonous, food: food, sort: 0), isTrue);
    expect(_onWayTo(w, b.id), isEmpty);
  });

  test('a dead tribe gets nothing', () {
    final w = _twoTribes();
    final a = w.people.tribes.first, b = w.people.tribes.last;
    final s = w.people.mapOf(w).newsSteps(a.camp)[b.camp];
    final y = _learnStone(w);
    expect(_onWayTo(w, b.id, 'stone'), isNotEmpty);
    b.people.clear();
    _until(w, y + 2 * s + 1);
    expect(w.people.tribes, [a]);
    expect(_onWayTo(w, b.id, 'stone'), isEmpty);
    expect(_stones(b), 0);
  });

  test('knowledge on the way is kept on read back', () {
    final w = _twoTribes();
    final a = w.people.tribes.first, b = w.people.tribes.last;
    final s = w.people.mapOf(w).newsSteps(a.camp)[b.camp];
    final y = _learnStone(w);
    _until(w, y + s);
    final read = _copy(w);
    expect(read.people.sent.isEmpty, isFalse);
    expect(
      jsonEncode(read.people.sent.toJson()),
      jsonEncode(w.people.sent.toJson()),
    );
    _until(w, y + 2 * s);
    _until(read, y + 2 * s);
    expect(read.people.tribes.last.knowsStone, isTrue);
    expect(b.knowsStone, isTrue);
    expect(jsonEncode(read.people.toJson()), jsonEncode(w.people.toJson()));
  });
}
