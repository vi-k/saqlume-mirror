import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/drink_map.dart';
import 'package:saqlume/world/sim/people/fog.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/life_tally.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/walking.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The world of [preset] and [seed], created and stepped to the tick its
/// people came on.
World _arrived(Preset preset, int seed) {
  final w = World.create(StartConditions.of(preset), seed);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  return w;
}

/// [w] read back from its JSON, as from disk.
World _copy(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// A [Feeding] of the tribe of [w] as its step makes one, telling [meals]
/// of each meal; the cells [hot] says burn or glow.
Feeding _feeding(
  World w,
  List<Meal> meals, {
  bool Function(int cell)? hot,
  FoodTally? tally,
  bool settled = false,
}) => Feeding(
  stock: w.people.foodOf(w)!,
  map: w.people.mapOf(w),
  nature: w.nature,
  tribe: w.people.tribe!,
  fog: w.people.fog,
  random: WorldRandom(1),
  year: w.year!,
  tally: tally ?? FoodTally(),
  onMeal: meals.add,
  hot: hot,
  settled: settled,
);

/// The cells within three steps of the camp of [w] with more food than
/// a hungry person eats, some of it of a food that may be poison; the
/// nearest first.
List<int> _fedCells(World w) {
  final m = w.people.mapOf(w), stock = w.people.foodOf(w)!;
  final ways = m.waysTo(w.people.tribe!.camp);
  double worth(int i) => Food.values.fold(
    0.0,
    (a, f) => a + (f.stocked ? stock.of(f, i) * f.worth : 0),
  );
  return [
    for (var i = 0; i < m.walk.length; i++)
      if (m.walk[i] &&
          ways[i] <= 3 &&
          Food.values.any((f) => f.poisonable && stock.of(f, i) > 0) &&
          worth(i) > Feeding.hungry)
        i,
  ]..sort((a, b) => ways[a].compareTo(ways[b]));
}

/// Puts [p] in cell [cell] of a map [size] across, come there this step
/// from the cell to its left, [hunger] hungry, at [task], going to [cell].
void _cameTo(Person p, int cell, int size, Task task, double hunger) => p
  ..x = cell % size + 0.5
  ..y = cell ~/ size + 0.5
  ..px = cell % size - 0.5
  ..py = cell ~/ size + 0.5
  ..tx = cell % size + 0.5
  ..ty = cell ~/ size + 0.5
  ..task = task
  ..hunger = hunger
  ..sick = 0
  ..hurt = 0
  ..rest = 0
  ..prey = null;

/// Lets a step of [w]'s nature pass, and the people's with it.
void _stepNature(World w) {
  for (var k = 0; k < Nature.ticksPerStep; k++) {
    w.step();
  }
}

void _years(World w, double years) {
  final until = w.tick + (years * World.ticksPerYear).round();
  while (w.tick < until) {
    w.step();
  }
}

/// What the people of a world of each preset ate in the five years after
/// they came, seed 1, usual water; and how many starved.
final _fiveYears = () {
  final out = <Preset, ({World world, Map<Food, double> eaten, int starved})>{};
  for (final p in Preset.values) {
    final w = _arrived(p, 1);
    expect(w.people.tribe, isNotNull, reason: '$p: no people came');
    _years(w, 5);
    out[p] = (
      world: w,
      eaten: Map.of(w.people.tally.eaten),
      starved: w.people.tally.starved,
    );
  }
  return out;
}();

double _share(Map<Food, double> eaten, Set<Food> foods) {
  final all = eaten.values.fold(0.0, (a, b) => a + b);
  final some = [for (final f in foods) eaten[f] ?? 0]
      .fold(0.0, (a, b) => a + b);
  return all == 0 ? 0 : some / all;
}

void main() {
  test('every preset feeds a tribe', () {
    for (final MapEntry(key: p, value: run) in _fiveYears.entries) {
      expect(run.starved, 0, reason: '$p: starved');
      final kinds = [
        for (final MapEntry(:key, :value) in run.eaten.entries)
          if (value > 0) key,
      ];
      expect(kinds.length, greaterThan(1), reason: '$p ate only $kinds');
    }
  });

  test(
    'the tundra eats fish and game, the desert hares, insects and roots',
    () {
      final tundra = _fiveYears[Preset.tundra]!.eaten;
      expect(
        _share(tundra, {Food.fish, Food.smallGame, Food.game}),
        greaterThan(0.5),
        reason: '$tundra',
      );
      // Over half on seed 1 alone: on seeds 1 to 10 the desert ate them
      // past half in three, and its hunters now take big game too.
      const dry = {Food.insects, Food.roots, Food.smallGame};
      final desert = _fiveYears[Preset.desert]!.eaten;
      expect(_share(desert, dry), greaterThan(1 / 3), reason: '$desert');
      expect(
        _share(desert, dry),
        greaterThan(2 * _share(tundra, dry)),
        reason: '$desert $tundra',
      );
    },
  );

  test('small game caught is gone from nature and the land is hunted', () {
    final hunted = [
      for (final MapEntry(key: p, value: run) in _fiveYears.entries)
        if ((run.eaten[Food.smallGame] ?? 0) > 0) p,
    ];
    expect(hunted, isNotEmpty);
    for (final p in hunted) {
      final pasture = _fiveYears[p]!.world.nature.pasture;
      expect(pasture.hunted.any((h) => h > 0), isTrue, reason: '$p');
    }
  });

  test('food taken grows back', () {
    final w = _arrived(Preset.broadleaf, 1);
    final food = w.people.food!;
    final camp = w.people.tribe!.camp;
    final size = w.land.size;
    // A cell near the camp with roots on it.
    var cell = -1;
    for (var d = 0; d < 10 && cell < 0; d++) {
      for (var i = 0; i < size * size; i++) {
        final dx = (i % size - camp % size).abs();
        final dy = (i ~/ size - camp ~/ size).abs();
        if (dx + dy == d && food.most(Food.roots, i) > 0) {
          cell = i;
          break;
        }
      }
    }
    expect(cell, isNot(-1));
    final most = {for (final f in Food.values) f: food.most(f, cell)};
    // Eggs come back with the year, not over it: they are left.
    for (final f in Food.values) {
      if (f == Food.eggs) continue;
      final had = food.of(f, cell);
      expect(food.take(f, cell, 1e9), had);
      expect(food.of(f, cell), 0);
    }
    expect(food.of(Food.roots, cell), 0);
    final perYear = Nature.stepsPerYear;
    for (var k = 0; k < perYear; k++) {
      food.regrow(Nature.stepSeconds);
    }
    expect(food.of(Food.roots, cell), greaterThan(0));
    expect(food.of(Food.roots, cell), lessThan(most[Food.roots]!));
    for (var k = 0; k < 2 * perYear; k++) {
      food.regrow(Nature.stepSeconds);
    }
    for (final f in Food.values) {
      if (f == Food.eggs) continue;
      expect(food.of(f, cell), most[f], reason: '$f');
    }
    // Nothing left to write but what differs from the most.
    final written = food.toJson()['eaten']! as Map<String, Object?>;
    expect(written, isEmpty);
  });

  test('a cell tells the share of its food left, and the eaten cells', () {
    final w = _arrived(Preset.broadleaf, 1);
    final food = w.people.food!;
    final size = w.land.size;
    // Two cells away from the camp's reach, each with roots and insects and
    // not eaten yet.
    final cells = [
      for (var i = 0; i < size * size; i++)
        if (food.most(Food.roots, i) > 0 &&
            food.most(Food.insects, i) > 0 &&
            !food.eatenCells.contains(i))
          i,
    ].take(2).toList();
    expect(cells, hasLength(2));
    final [a, b] = cells;
    expect(food.left(a), 1.0);
    // Worth by worth: the roots of a, all of them, out of its whole food.
    double whole(int i) => [
      for (final f in Food.values)
        if (f.stocked && f != Food.eggs) food.most(f, i) * f.worth,
    ].fold(0.0, (s, v) => s + v);
    final roots = food.most(Food.roots, a) * Food.roots.worth;
    food.take(Food.roots, a, 1e9);
    expect(food.left(a), closeTo(1 - roots / whole(a), 1e-9));
    for (final f in Food.values) {
      if (f.stocked && f != Food.eggs) food.take(f, b, 1e9);
    }
    expect(food.left(b), 0.0);
    expect(food.eatenCells, containsAllInOrder([a, b]));
    // Eggs come and go with the year: they count for nothing.
    food.take(Food.eggs, a, 1e9);
    expect(food.left(a), closeTo(1 - roots / whole(a), 1e-9));
    // Grown back whole, a cell is no longer eaten and has all of it.
    for (var k = 0; k < 3 * Nature.stepsPerYear; k++) {
      food.regrow(Nature.stepSeconds);
    }
    expect(food.left(a), 1.0);
    expect(food.eatenCells, isNot(contains(b)));
    // A cell that carries nothing has nothing missing.
    final sea = [
      for (var i = 0; i < size * size; i++)
        if (Food.values.every((f) => food.most(f, i) == 0)) i,
    ].first;
    expect(food.left(sea), 1.0);
  });

  test('the food eaten is written by name, and a food not known is let go', () {
    final w = _arrived(Preset.broadleaf, 1);
    final food = w.people.food!;
    final size = w.land.size;
    var cell = -1;
    for (var i = 0; i < size * size && cell < 0; i++) {
      if (food.most(Food.roots, i) > 0 && food.most(Food.insects, i) > 0) {
        cell = i;
      }
    }
    expect(cell, isNot(-1));
    final half = food.most(Food.roots, cell) / 2;
    food.take(Food.roots, cell, half);
    final json = jsonDecode(jsonEncode(food.toJson())) as Map<String, Object?>;
    expect(json['eaten'], {
      'roots': [cell, food.of(Food.roots, cell)],
    });
    // Foods in another order, and one this build does not know.
    json['eaten'] = {
      'manna': [cell, 0.5],
      ...json['eaten']! as Map<String, Object?>,
    };
    final back = FoodStock.fromJson(json, w.people.mapOf(w), w.nature);
    expect(back.of(Food.roots, cell), food.of(Food.roots, cell));
    expect(back.of(Food.insects, cell), food.most(Food.insects, cell));
    expect(jsonEncode(back.toJson()), jsonEncode(food.toJson()));
  });

  test('a world read back while its land burns goes on as the live one', () {
    final w = _arrived(Preset.broadleaf, 1);
    _years(w, 0.4);
    final food = w.people.food!;
    final forest = w.nature.forest;
    final size = w.land.size;
    final cells = size * size;
    final fruited = {
      for (var i = 0; i < cells; i++)
        if (food.of(Food.berries, i) > 0 || food.of(Food.fruit, i) > 0) i,
    };
    final ashBefore = {
      for (var i = 0; i < cells; i++)
        if (forest.ash[i] > 0) i,
    };
    w.lightFire();
    expect(w.nature.fire.burning, isTrue);
    // Read back as soon as the fire burnt a cell that bore berries or fruit.
    Set<int> burnt() => {
      for (var i = 0; i < cells; i++)
        if (w.nature.forest.ash[i] > 0 && !ashBefore.contains(i)) i,
    };
    while (w.nature.fire.burning && burnt().intersection(fruited).isEmpty) {
      for (var k = 0; k < Nature.ticksPerStep; k++) {
        w.step();
      }
    }
    expect(burnt().intersection(fruited), isNotEmpty);
    for (final i in burnt()) {
      expect(w.people.food!.of(Food.berries, i), 0, reason: 'cell $i');
      expect(w.people.food!.of(Food.fruit, i), 0, reason: 'cell $i');
    }
    final back = _copy(w);
    for (var s = 0; s < Nature.stepsPerYear; s++) {
      for (final x in [w, back]) {
        for (var k = 0; k < Nature.ticksPerStep; k++) {
          x.step();
        }
      }
      final live = w.people.foodOf(w)!, read = back.people.foodOf(back)!;
      for (final f in Food.values) {
        if (!f.stocked) continue;
        for (var i = 0; i < cells; i++) {
          if (live.of(f, i) != read.of(f, i)) {
            fail(
              'step $s: $f on cell $i: ${live.of(f, i)} live, '
              '${read.of(f, i)} read back',
            );
          }
        }
      }
    }
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
  });

  test('a world read back a step before its year ends goes on as the live '
      'one', () {
    // Jungle, seed 1: a cell eaten of other food carries all its mushrooms
    // there, and the year that begins grows more of them. Read with the
    // land of the new year, the cell would carry them all.
    final w = _arrived(Preset.jungle, 1);
    final year = w.year!;
    while (w.year! < year + 2) {
      _stepNature(w);
    }
    for (var s = 0; s < Nature.stepsPerYear - 1; s++) {
      _stepNature(w);
    }
    final back = _copy(w);
    for (var s = 0; s < 2; s++) {
      _stepNature(w);
      _stepNature(back);
    }
    expect(w.year, year + 3, reason: 'the year ended');
    expect(
      jsonEncode(back.people.foodOf(back)!.toJson()),
      jsonEncode(w.people.foodOf(w)!.toJson()),
    );
    expect(
      jsonEncode(back.toJson()) == jsonEncode(w.toJson()),
      isTrue,
      reason: 'the world read back as the live one',
    );
  });

  test('poison is learnt and then left alone', () {
    final w = _arrived(Preset.broadleaf, 1);
    final food = w.people.food!;
    for (final f in Food.values) {
      for (var s = 0; s < f.sorts.length; s++) {
        food.setPoisonous(f, s, poisonous: true);
      }
    }
    final meals = <({int tick, Food food, int sort, bool poisoned})>[];
    w.people.onMeal = (m) {
      if (m.food.poisonable) {
        meals.add((
          tick: w.tick,
          food: m.food,
          sort: m.sort,
          poisoned: m.poisoned,
        ));
      }
    };
    final knownAt = <(Food, int), int>{};
    for (var k = 0; k < 10 * World.ticksPerYear; k++) {
      w.step();
      final t = w.people.tribe;
      if (t == null) break;
      for (final e in t.knowledge.entries) {
        if (e.what != Knowing.poisonous) continue;
        knownAt.putIfAbsent((e.food!, e.sort!), () => w.tick);
      }
    }
    expect(meals.where((m) => m.poisoned), isNotEmpty);
    expect(knownAt, isNotEmpty);
    for (final MapEntry(key: (f, s), value: tick) in knownAt.entries) {
      final after = meals.where(
        (m) => m.food == f && m.sort == s && m.tick > tick,
      );
      expect(after, isEmpty, reason: '$f $s eaten after it was known');
    }
    // Each poison learnt is told once, by the one who fell ill.
    final told = [
      for (final e in w.chronicle.entries)
        if (e.event == ChronicleEvent.learnedPoison) e,
    ];
    expect(told, hasLength(knownAt.length));
    for (final e in told) {
      expect(e.args.keys, containsAll(['name', 'she', 'food', 'sort']));
      expect(e.args['she'], anyOf('true', 'false'));
      final f = Food.values.byName(e.args['food']!);
      expect(f.sorts, contains(e.args['sort']));
    }
  });

  test('knowledge travels to the camp with a witness', () {
    final w = _arrived(Preset.broadleaf, 1);
    _years(w, 0.5);
    final t = w.people.tribe!;
    final p = _alone(w);
    // A sort that is not poison in this world: only this case teaches it.
    final sort = _harmless(w, Food.berries);
    w.people.poison(w, p, Food.berries, sort, dies: false);
    expect(t.people, contains(p));
    expect(p.sick, greaterThan(0));
    bool knows() =>
        t.knowledge.knows(Knowing.poisonous, food: Food.berries, sort: sort);
    expect(knows(), isFalse);
    p
      ..hunger = 0
      ..goTo(t.camp, w.land.size, Task.home, w.people.random);
    var home = false;
    for (var k = 0; k < 2 * World.ticksPerYear && !knows(); k++) {
      w.step();
      final at = p.y.floor() * w.land.size + p.x.floor();
      if (at == t.camp) home = true;
    }
    expect(knows(), isTrue);
    expect(home, isTrue);
    final known = t.knowledge.entries.firstWhere(
      (k) =>
          k.what == Knowing.poisonous &&
          k.food == Food.berries &&
          k.sort == sort,
    );
    expect(known.by, p.name);
    expect(known.she, p.female);
    final told = w.chronicle.entries.lastWhere(
      (e) =>
          e.event == ChronicleEvent.learnedPoison &&
          e.args['sort'] == Food.berries.sorts[sort],
    );
    expect(told.args, {
      'name': p.name,
      'she': '${p.female}',
      'food': 'berries',
      'sort': Food.berries.sorts[sort],
    });
  });

  test('knowledge dies with all its witnesses', () {
    final w = _arrived(Preset.broadleaf, 1);
    _years(w, 0.5);
    final t = w.people.tribe!;
    final p = _alone(w);
    final sort = _harmless(w, Food.mushrooms);
    w.people.poison(w, p, Food.mushrooms, sort, dies: true);
    expect(t.people, isNot(contains(p)));
    // None saw it: no one carries it (what else they carry is their own).
    for (final q in t.people) {
      expect(
        q.news.where(
          (k) => k.same(Knowing.poisonous, food: Food.mushrooms, sort: sort),
        ),
        isEmpty,
        reason: q.name,
      );
    }
    _years(w, 2);
    expect(
      w.people.tribe!.knowledge.knows(
        Knowing.poisonous,
        food: Food.mushrooms,
        sort: sort,
      ),
      isFalse,
    );
    expect(
      w.chronicle.entries.where(
        (e) =>
            e.event == ChronicleEvent.learnedPoison &&
            e.args['sort'] == Food.mushrooms.sorts[sort],
      ),
      isEmpty,
    );
  });

  test('a sort eaten without harm is known as edible', () {
    final w = _arrived(Preset.broadleaf, 1);
    final food = w.people.food!;
    for (final f in Food.values) {
      for (var s = 0; s < f.sorts.length; s++) {
        food.setPoisonous(f, s, poisonous: false);
      }
    }
    _years(w, 5);
    final t = w.people.tribe!;
    final edible = [
      for (final k in t.knowledge.entries)
        if (k.what == Knowing.edible) (k.food, k.sort),
    ];
    expect(edible, isNotEmpty);
    expect(edible.toSet(), hasLength(edible.length));
    for (final (f, s) in edible) {
      expect(f!.poisonable, isTrue);
      expect(s, inInclusiveRange(0, f.sorts.length - 1));
    }
    expect(
      t.knowledge.entries.where((k) => k.what == Knowing.poisonous),
      isEmpty,
    );
  });

  test('the sorts of a world are its own and read back as written', () {
    final w = _arrived(Preset.broadleaf, 1);
    final food = w.people.food!;
    final poisonous = {
      for (final f in [Food.berries, Food.mushrooms])
        f: [
          for (var s = 0; s < f.sorts.length; s++)
            if (food.poisonous(f, s)) s,
        ],
    };
    expect(poisonous[Food.berries], hasLength(1));
    expect(poisonous[Food.mushrooms], hasLength(2));
    final size = w.land.size;
    final sorts = {
      for (var i = 0; i < size * size; i++) food.sortOf(Food.mushrooms, i),
    };
    expect(sorts, {0, 1, 2, 3, 4});
    _years(w, 1.3);
    final back = _copy(w);
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
    for (final x in [w, back]) {
      _years(x, 1);
    }
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
    final again = back.people.food!;
    for (var i = 0; i < size * size; i += 7) {
      expect(again.sortOf(Food.berries, i), food.sortOf(Food.berries, i));
    }
  });

  test('a thing known of a food reads back with its food', () {
    final k = Knowledge()
      ..add(
        const Known(
          Knowing.poisonous,
          food: Food.mushrooms,
          sort: 2,
          year: 23,
          by: 'Туня',
          she: true,
        ),
      );
    expect(k.knows(Knowing.poisonous, food: Food.mushrooms, sort: 2), isTrue);
    expect(k.knows(Knowing.poisonous, food: Food.berries, sort: 2), isFalse);
    expect(k.knows(Knowing.poisonous, sort: 2), isFalse);
    final back = Knowledge.fromJson(
      jsonDecode(jsonEncode(k.toJson())) as Map<String, Object?>,
    );
    expect(back.entries.single.food, Food.mushrooms);
    expect(back.entries.single.she, isTrue);
    // A thing known written before foods were reads as of no food.
    final old = Known.fromJson(const {
      'what': 'dangerous',
      'species': 'wolf',
      'year': 21,
    })!;
    expect(old.food, isNull);
    expect(old.she, isNull);
    // What is of a kind, an animal or a food not known now is let go, the
    // rest kept: of the tribe and of a person's news alike.
    final entries = [
      for (final e in [
        {'what': 'dangerous', 'species': 'wolf', 'year': 21},
        {'what': 'dangerous', 'species': 'dragon', 'year': 22},
        {'what': 'poisonous', 'food': 'manna', 'sort': 0, 'year': 23},
        {'what': 'dreamt', 'year': 24},
      ])
        e,
    ];
    final read = Knowledge.fromJson({'entries': entries});
    expect([for (final k in read.entries) k.year], [21]);
    final p = Person(
      id: 1,
      name: 'Ая',
      female: true,
      age: 20,
      life: 50,
      x: 1,
      y: 1,
    );
    final news = Person.fromJson(p.toJson()..['news'] = entries).news;
    expect([for (final k in news) k.year], [21]);
  });

  test('the food round the camp is what the seen land holds near it', () {
    final w = _arrived(Preset.broadleaf, 1);
    final t = w.people.tribe!;
    final m = w.people.mapOf(w);
    final food = w.people.food!;
    final fog = w.people.fog!;
    final size = w.land.size;
    var sum = 0.0;
    for (var i = 0; i < size * size; i++) {
      final dx = (i % size - t.camp % size).abs();
      final dy = (i ~/ size - t.camp ~/ size).abs();
      if (dx > 3 || dy > 3 || !fog.isSeen(i)) continue;
      if (!m.walk[i] || m.pieces.id[i] != m.pieces.id[t.camp]) continue;
      for (final f in Food.values) {
        sum += food.of(f, i) * f.worth;
      }
    }
    expect(sum, greaterThan(0));
    expect(t.foodAround(t.camp, m, food, seen: fog.isSeen), closeTo(sum, 1e-9));
    expect(Fog.sightAt(0), 3);
  });

  test('hunting drives the game away', () {
    final w = _arrived(Preset.broadleaf, 1);
    final pasture = w.nature.pasture;
    final camp = w.people.tribe!.camp;
    final size = w.land.size;
    final round = [
      for (var i = 0; i < size * size; i++)
        if ((i % size - camp % size).abs() <= 3 &&
            (i ~/ size - camp ~/ size).abs() <= 3)
          i,
    ];
    final grazers = [
      for (final s in Species.values)
        if (!s.hunter && round.any((i) => pasture.fit(s, i) > 0)) s,
    ];
    expect(grazers, isNotEmpty);
    double fitOf(Species s) =>
        [for (final i in round) pasture.fit(s, i)].fold(0.0, (a, b) => a + b);
    final before = {for (final s in grazers) s: fitOf(s)};
    final hunters = {
      for (final s in Species.values)
        if (s.hunter) s: fitOf(s),
    };
    expect(pasture.toJson().containsKey('hunted'), isFalse);
    for (var k = 0; k < 20; k++) {
      pasture.markHunted(camp);
    }
    for (final s in grazers) {
      expect(fitOf(s), lessThan(0.5 * before[s]!), reason: '$s');
    }
    for (final MapEntry(key: s, value: v) in hunters.entries) {
      expect(fitOf(s), v, reason: '$s hunts, and does not shy');
    }
    // The land hunted is written, and read back.
    final written = pasture.toJson();
    expect(written['hunted'], isNotNull);
    final back = _copy(w).nature.pasture;
    for (final i in round) {
      expect(back.hunted[i], pasture.hunted[i]);
    }
    for (var k = 0; k < 30 * Nature.stepsPerYear; k++) {
      pasture.regrow(Nature.stepSeconds);
    }
    for (final s in grazers) {
      expect(fitOf(s), lessThan(before[s]!), reason: '$s');
      expect(fitOf(s), greaterThan(0.97 * before[s]!), reason: '$s');
    }
  });

  test('a world whose land was never hunted fits as it did', () {
    final w = _arrived(Preset.broadleaf, 1);
    final pasture = w.nature.pasture;
    expect(pasture.hunted.every((h) => h == 0), isTrue);
    expect(pasture.toJson().containsKey('hunted'), isFalse);
  });

  test('a scout eats out there and goes past the gatherers; the far water '
      'is found', () {
    // Highlands, seed 3: the camp's stream is the only water seen, and the
    // next lies twelve steps off on the same land.
    final w = _arrived(Preset.highlands, 3);
    final m = w.people.mapOf(w);
    final size = m.size;
    final camp = w.people.tribe!.camp;
    final drink = w.nature.map.drinkable;
    final ways = m.waysTo(camp);
    List<int> sides(int i) => [
      if (i % size > 0) i - 1,
      if (i % size < size - 1) i + 1,
      if (i >= size) i - size,
      if (i < size * (size - 1)) i + size,
    ];
    int bank(int i) => [
      if (m.walk[i]) ways[i],
      for (final j in sides(i))
        if (m.walk[j]) ways[j],
    ].fold(1 << 30, (a, b) => a < b ? a : b);
    var near = -1;
    for (var i = 0; i < drink.length; i++) {
      if (drink[i] && (near < 0 || bank(i) < bank(near))) near = i;
    }
    final own = {near};
    for (final queue = [near]; queue.isNotEmpty;) {
      for (final j in sides(queue.removeLast())) {
        if (drink[j] && own.add(j)) queue.add(j);
      }
    }
    final other = [
      for (var i = 0; i < drink.length; i++)
        if (drink[i] && !own.contains(i)) i,
    ];
    final fog = w.people.fog!;
    expect(other.where(fog.isSeen), isEmpty);
    expect(other.map(bank).reduce((a, b) => a < b ? a : b), 12);
    // Step until the other water is seen, and see how far the scouts went
    // from the camp they went out of: farther than the gatherers go
    // ([Feeding.reach]). Six years, not three: a brown bear by the camp
    // kills one of them in the first year, and the tribe walks round it.
    // The tribe stays at its camp: as it may camp in a wood too, it would
    // move on at once to a camp that sees the far water, and no scout need
    // go past the gatherers.
    var farthest = 0;
    final camps = <int>{camp};
    final until = w.tick + 6 * World.ticksPerYear;
    while (w.tick < until && !other.any(fog.isSeen)) {
      w.people.tribe?.moveRest = Nature.secondsPerYear;
      w.step();
      final t = w.people.tribe;
      if (t == null) break;
      camps.add(t.camp);
      final now = w.people.mapOf(w).waysTo(t.camp);
      for (final q in t.people) {
        if (q.task != Task.scout) continue;
        final at = now[q.y.floor() * size + q.x.floor()];
        if (at < NatureMap.unreached && at > farthest) farthest = at;
      }
    }
    expect(
      other.where(fog.isSeen),
      isNotEmpty,
      reason: 'not found in six years',
    );
    expect(farthest, greaterThan(Feeding.reach));
    expect(camps, {camp});
  });

  test('a person read back keeps their sickness, prey and news', () {
    final p = Person(
      id: 3,
      name: 'Боя',
      female: true,
      age: 20,
      life: 50,
      x: 1.5,
      y: 2.5,
      sick: 1.25,
      prey: 77,
      task: Task.hunt,
    );
    p.news.add(
      const Known(
        Knowing.poisonous,
        food: Food.berries,
        sort: 0,
        year: 22,
        by: 'Боя',
        she: true,
      ),
    );
    final back = Person.fromJson(
      jsonDecode(jsonEncode(p.toJson())) as Map<String, Object?>,
    );
    expect(back.sick, 1.25);
    expect(back.prey, 77);
    expect(back.news.single.food, Food.berries);
    // A person written before had none of these.
    final old = p.toJson()
      ..remove('sick')
      ..remove('prey')
      ..remove('news');
    final plain = Person.fromJson(old);
    expect(plain.sick, 0);
    expect(plain.prey, isNull);
    expect(plain.news, isEmpty);
  });

  test('the worth of foods', () {
    for (final f in Food.values) {
      expect(f.worth, greaterThan(0), reason: '$f');
    }
    expect(
      [
        for (final f in Food.values)
          if (f.poisonable) f,
      ],
      [Food.berries, Food.mushrooms],
    );
    expect(Food.berries.sorts, hasLength(4));
    expect(Food.mushrooms.sorts, hasLength(5));
  });

  test('one who died of poison this step neither eats nor is poisoned '
      'again', () {
    final w = _arrived(Preset.broadleaf, 1);
    final size = w.land.size, stock = w.people.foodOf(w)!;
    final c = _fedCells(w).first;
    // All that may be poison on the cell is.
    for (final f in Food.values) {
      if (f.poisonable && stock.of(f, c) > 0) {
        stock.setPoisonous(f, stock.sortOf(f, c), poisonous: true);
      }
    }
    final grown = w.people.tribe!.people.where((q) => !q.child).toList();
    final p = grown[0], q = grown[1];
    final meals = <Meal>[], tally = FoodTally();
    // A hungry scout come to the cell, dead of poison earlier in the step.
    final f = _feeding(w, meals, tally: tally);
    _cameTo(p, c, size, Task.scout, 1.6 * Nature.secondsPerYear);
    f.poison(p, Food.berries, 0, dies: true);
    f.after(Nature.stepSeconds);
    expect(meals, isEmpty);
    expect(tally.poisoned, 1);
    expect(tally.diedOfPoison, 1);
    expect(w.people.tribe!.people, isNot(contains(p)));
    // One alive in their place eats there, and is poisoned.
    _cameTo(q, c, size, Task.scout, 1.6 * Nature.secondsPerYear);
    _feeding(w, meals, tally: tally).after(Nature.stepSeconds);
    expect(meals.where((m) => m.person == q && m.cell == c), isNotEmpty);
    expect(tally.poisoned, 2);
  });

  test('none eats in a burning or glowing cell: scout, gatherer nor mover', () {
    final w = _arrived(Preset.broadleaf, 1);
    final size = w.land.size;
    final cells = _fedCells(w).take(3).toList();
    expect(cells, hasLength(3));
    final grown = w.people.tribe!.people.where((q) => !q.child).toList();
    final who = grown.take(3).toList();
    void place() {
      _cameTo(who[0], cells[0], size, Task.scout, Feeding.hungry + 1);
      // Past [Feeding.desperate], on the way to food in the cell itself.
      _cameTo(who[1], cells[1], size, Task.gather, Feeding.desperate + 1);
      _cameTo(who[2], cells[2], size, Task.move, Feeding.hungry + 1);
    }

    final meals = <Meal>[];
    place();
    _feeding(w, meals, hot: cells.contains).after(Nature.stepSeconds);
    expect(meals.where((m) => cells.contains(m.cell)), isEmpty);
    // Cool, each eats in their cell.
    place();
    _feeding(w, meals, hot: (_) => false).after(Nature.stepSeconds);
    for (final (k, p) in who.indexed) {
      expect(
        meals.where((m) => m.person == p && m.cell == cells[k]),
        isNotEmpty,
        reason: p.task.name,
      );
    }
  });

  test('a hurt mover keeps on to the new camp, hungry or not', () {
    final w = _arrived(Preset.broadleaf, 1);
    final size = w.land.size;
    final c = _fedCells(w).first;
    final p = w.people.tribe!.people.firstWhere((q) => !q.child);
    // Nothing is eaten in the cell, for it glows; food lies round it.
    for (final hurt in [5.0, 0.0]) {
      _cameTo(p, c, size, Task.move, Feeding.hungry + 1);
      p
        ..hurt = hurt
        ..tx = 0.5
        ..ty = 0.5;
      _feeding(w, [], hot: (i) => i == c).after(Nature.stepSeconds);
      final kept = p.task == Task.move && p.tx == 0.5 && p.ty == 0.5;
      expect(kept, hurt > 0, reason: 'hurt $hurt');
    }
  });

  test('a hungry mover far from the new camp goes for food round them', () {
    final w = _arrived(Preset.broadleaf, 1);
    final size = w.land.size, m = w.people.mapOf(w), t = w.people.tribe!;
    final c = _fedCells(w).first;
    // A new camp so far that all round [c] lies past twice [Feeding.reach]
    // from it: before, none of it was food for one on the way.
    final piece = m.pieces.id[t.camp];
    bool far(int ways) => ways >= 2 * Feeding.reach + 7 && ways <= 24;
    final fromC = m.waysTo(c);
    final camp = [
      for (var i = 0; i < m.walk.length; i++)
        if (m.walk[i] && m.pieces.id[i] == piece && far(fromC[i])) i,
    ].firstWhere((i) => far(m.waysTo(i)[c]));
    t
      ..camp = camp
      ..moving = true;
    final p = t.people.firstWhere((q) => !q.child);
    for (final q in t.people) {
      if (q != p) q.task = Task.rest;
    }
    // Nothing is eaten in the cell, for it glows; food lies round it.
    _cameTo(p, c, size, Task.move, Feeding.hungry + 1);
    _feeding(w, [], hot: (i) => i == c).after(Nature.stepSeconds);
    expect(p.task, Task.gather);
    final gx = p.tx.floor(), gy = p.ty.floor();
    expect((gx - c % size).abs(), lessThanOrEqualTo(3));
    expect((gy - c ~/ size).abs(), lessThanOrEqualTo(3));
  });

  test('the one nearest starving takes food for the way first, a child '
      'sooner than one grown', () {
    final at = _arrived(Preset.broadleaf, 1);
    // The food round the camp lasts one taker only: the first takes it all.
    const all = 1e6;
    for (final (:childHunger, :grownHunger, :first) in [
      (childHunger: 10.0, grownHunger: 15.0, first: 'child'),
      (childHunger: 10.0, grownHunger: 25.0, first: 'grown'),
    ]) {
      final w = _copy(at);
      final people = w.people.tribe!.people;
      for (final p in people) {
        p
          ..pack = 0
          ..hunger = 0;
      }
      // Born last, as children are, and nearer starving than the rest.
      final child = people.last..age = 2;
      final grown = people[1]..hunger = grownHunger;
      child.hunger = childHunger;
      expect(people.first.child, isFalse);
      _feeding(w, []).provision(all);
      final taker = first == 'child' ? child : grown;
      expect(taker.pack, greaterThan(0), reason: '$first takes nothing');
      for (final p in people) {
        if (identical(p, taker)) continue;
        expect(p.pack, 0, reason: '${p.name} took before the $first');
      }
    }
  });

  test('one who comes to food in a glowing cell does not eat there', () {
    final w = _arrived(Preset.broadleaf, 1);
    final size = w.land.size;
    final c = _fedCells(w).first;
    final p = w.people.tribe!.people.firstWhere((q) => !q.child);
    final meals = <Meal>[];
    _cameTo(p, c, size, Task.gather, Feeding.hungry + 1);
    _feeding(w, meals, hot: (i) => i == c).arrive(p);
    expect(meals.where((m) => m.cell == c), isEmpty);
    _cameTo(p, c, size, Task.gather, Feeding.hungry + 1);
    _feeding(w, meals, hot: (_) => false).arrive(p);
    expect(meals.where((m) => m.cell == c), isNotEmpty);
  });

  test('small game leaving the map is not gone after', () {
    final w = _arrived(Preset.broadleaf, 1);
    final t = w.people.tribe!;
    final size = w.land.size;
    final p = t.people.firstWhere((q) => !q.child);
    final wild = w.nature.wildlife;
    final x = t.camp % size + 0.5, y = t.camp ~/ size + 0.5;
    final hare = Creature(
      id: wild.newId(),
      species: Species.rabbit,
      x: x + 1,
      y: y,
      home: ((x + 1).floor(), y.floor()),
      age: 2,
    );
    wild.add(hare);
    for (final leaving in [false, true]) {
      hare.leaving = leaving;
      _cameTo(p, t.camp, size, Task.rest, Feeding.hungry + 1);
      _feeding(w, []).setOut(p);
      expect(p.prey == hare.id, !leaving, reason: 'leaving $leaving');
    }
  });

  test('an animal a little off the map stands in the cell of its edge', () {
    const size = 104;
    expect(cellAt(size + 0.1, 5.5, size), 5 * size + size - 1);
    expect(cellAt(-0.1, 5.5, size), 5 * size);
    expect(cellAt(size + 0.1, size + 0.1, size), size * size - 1);
    expect(cellAt(-0.1, -0.1, size), 0);
    // A hunter after one there gives it up, and nothing reads past the
    // map.
    final w = _arrived(Preset.broadleaf, 1);
    final n = w.land.size;
    final p = w.people.tribe!.people.firstWhere((q) => !q.child);
    for (final (x, y) in [(n + 0.1, n - 0.5), (-0.1, 0.5)]) {
      final wild = w.nature.wildlife;
      final a = Creature(
        id: wild.newId(),
        species: Species.boar,
        x: x,
        y: y,
        home: (x.floor().clamp(0, n - 1), y.floor().clamp(0, n - 1)),
        age: 5,
      );
      wild.add(a);
      expect(cellAt(a.x, a.y, n), y.floor() * n + (x < 0 ? 0 : n - 1));
      p
        ..task = Task.hunt
        ..prey = a.id
        ..sick = 0
        ..rest = 0;
      _feeding(w, []).chase();
      expect(p.prey, isNull, reason: '($x, $y)');
    }
  });

  group('thirst', () {
    const dt = Nature.stepSeconds;

    test('one far from water past dryCells dies of thirst, a child sooner', () {
      // No water on the land, the camp in its far corner.
      final grown = _walker(1, _dryAt(25, 25));
      final child = _walker(2, _dryAt(25, 25), age: 6);
      final d = _Dry(camp: _dryAt(1, 1), people: [grown, child]);
      final died = <Person, int>{};
      for (var k = 1; k <= 200 && d.tribe.people.isNotEmpty; k++) {
        final before = [...d.tribe.people];
        d.step();
        for (final p in before) {
          if (!d.tribe.people.contains(p)) died[p] = k;
        }
      }
      // The step on which their thirst first is past their limit.
      int past(Person p) => (Thirst.limit(p) / dt).floor() + 1;
      expect(died[child], past(child));
      expect(died[grown], past(grown));
      expect(d.lives.thirst, 2);
      expect(d.tally.starved, 0);
    });

    test('a gatherer goes for food only with water in reach', () {
      // The camp on the lake's bank; food four and six steps east, on the
      // dry side: the six too far from water and camp.
      final camp = _dryAt(6, 15);
      final near = _dryAt(10, 15), far = _dryAt(12, 15);
      final p = _walker(1, camp)..hunger = Feeding.hungry + 1;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {_dryAt(5, 15)},
        food: {near, far},
      );
      expect(d.drink.steps[camp], 0);
      for (var k = 0; k < 3 * Nature.stepsPerYear; k++) {
        d.step();
        expect(_cellOf(p), isNot(far), reason: 'step $k');
      }
      expect(d.meals.where((m) => m.cell == near), isNotEmpty);
      expect(d.meals.where((m) => m.cell == far), isEmpty);
      expect(d.lives.thirst, 0);
      expect(d.tribe.people, contains(p));
    });

    test('one out at food, thirsty, turns to the nearer of camp and water '
        'and lives', () {
      // The camp three steps east of the lake's bank, of a tribe with
      // vessels that carries water there. One out east, the camp nearer;
      // one west of the lake, its bank nearer. Both as thirsty as the
      // longer time of vessels lets them.
      final camp = _dryAt(9, 15);
      final more =
          Thirst.limit(_walker(0, camp), vessels: true) -
          Thirst.limit(_walker(0, camp));
      final east = _walker(1, _dryAt(12, 15))
        ..task = Task.gather
        ..rest = 2
        ..thirst = 16 + more;
      final west = _walker(2, _dryAt(3, 15))
        ..task = Task.gather
        ..rest = 2
        ..thirst = 20 + more;
      final d = _Dry(
        camp: camp,
        people: [east, west],
        lakes: {_dryAt(5, 15)},
        food: {_dryAt(12, 15), _dryAt(3, 15)},
      );
      d.tribe.knowledge.add(const Known(Knowing.vessels, year: 0));
      final f = d.feeding();
      expect(f.thirsty(east), isTrue);
      expect(f.thirsty(west), isTrue);
      d.step();
      int goal(Person p) => p.ty.floor() * _drySize + p.tx.floor();
      expect(east.task, Task.home);
      expect(goal(east), camp);
      expect(east.rest, lessThanOrEqualTo(0));
      expect(west.task, Task.drink);
      expect(goal(west), d.drink.nearest(_dryAt(3, 15)));
      expect(west.rest, lessThanOrEqualTo(0));
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        d.step();
      }
      expect(d.lives.thirst, 0);
      expect(d.tribe.people, [east, west]);
    });

    test('a thirsty gatherer turns to the water they turned to last, and '
        'lives', () {
      // A gatherer out east to food, a step from a lake's bank, the camp
      // six steps on by another lake: past their water, two steps of it
      // left. The bank is the water they turned to last, but that is for
      // walkers to the camp; out at food, they drink there and live.
      final bank = _dryAt(13, 15), camp = _dryAt(20, 15);
      final food = _dryAt(17, 15);
      final p = _walker(1, _dryAt(14, 15))
        ..thirst = Thirst.limit(_walker(0, camp)) - 5
        ..lastWater = bank;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {_dryAt(12, 15), _dryAt(21, 15)},
        food: {food},
      );
      expect(d.drink.drinks[bank], isTrue);
      expect(d.drink.drinks[camp], isTrue);
      p.goTo(food, _drySize, Task.gather, d.random);
      expect(d.feeding().thirsty(p), isTrue);
      d.step();
      expect(p.task, Task.drink);
      expect(p.ty.floor() * _drySize + p.tx.floor(), bank);
      var drank = false;
      for (var k = 0; k < 400 && _cellOf(p) != camp; k++) {
        d.step();
        if (d.tribe.people.isEmpty) break;
        if (_cellOf(p) == bank) drank = true;
      }
      expect(drank, isTrue);
      expect(d.tribe.people, [p]);
      expect(_cellOf(p), camp);
      expect(d.lives.thirst, 0);
    });

    test('the water turned to last is forgotten out for food and when the '
        'camp moves', () {
      final camp = _dryAt(6, 15), bank = _dryAt(13, 15);
      final p = _walker(1, camp)
        ..hunger = Feeding.hungry + 1
        ..lastWater = bank;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {_dryAt(5, 15), _dryAt(12, 15)},
        food: {_dryAt(8, 15)},
      );
      expect(d.feeding().setOut(p), isTrue);
      expect(p.task, Task.gather);
      expect(p.lastWater, -1);
      p.lastWater = bank;
      d.tribe.moveCamp(_dryAt(14, 15), _drySize, d.random);
      expect(p.lastWater, -1);
    });

    /// Steps [d] until [p] is at [camp] or dead, or [steps] are gone;
    /// whether they never stood on [bank] after they left it twice.
    bool noShuttle(_Dry d, List<Person> people, int bank, int steps) {
      final left = {for (final p in people) p: 0};
      final on = {for (final p in people) p: _cellOf(p) == bank};
      var back = false;
      for (var k = 0; k < steps; k++) {
        d.step();
        for (final p in d.tribe.people) {
          final now = _cellOf(p) == bank;
          if (on[p]! && !now) left[p] = left[p]! + 1;
          if (now && left[p]! >= 2) back = true;
          on[p] = now;
        }
      }
      return !back;
    }

    test('one with the camp past their reach from water goes back to it '
        'once at most, then on', () {
      // On the lake's bank, the camp 19 cells east on another lake's
      // bank: dry all the way. They may turn back to the bank once, as
      // 'one turned back to water once does not turn back to it again'
      // shows, but not back and forth.
      final bank = _dryAt(2, 15), camp = _dryAt(21, 15);
      final p = _walker(1, bank)..pack = 100;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {_dryAt(1, 15), _dryAt(22, 15)},
      );
      expect(d.drink.drinks[bank], isTrue);
      expect(d.drink.drinks[camp], isTrue);
      p.goTo(camp, _drySize, Task.home, d.random);
      // 19 cells take some 180 steps; twice that and more.
      expect(noShuttle(d, [p], bank, 400), isTrue);
      // The 19 cells are past their limit: they die on the way.
      expect(d.tribe.people, isEmpty);
      expect(d.lives.thirst, 1);
    });

    test('a thirsty one with vessels walks on to the camp', () {
      // The same walk as above: dry all the way from the lake's bank to a
      // camp 19 cells east by water. Without vessels they die on it; with
      // them they reach it.
      final bank = _dryAt(2, 15), camp = _dryAt(21, 15);
      Person walk({required bool vessels}) {
        final p = _walker(1, bank)..pack = 100;
        final d = _Dry(
          camp: camp,
          people: [p],
          lakes: {_dryAt(1, 15), _dryAt(22, 15)},
        );
        if (vessels) {
          d.tribe.knowledge.add(const Known(Knowing.vessels, year: 0));
        }
        p.goTo(camp, _drySize, Task.home, d.random);
        for (var k = 0; k < 400 && _cellOf(p) != camp; k++) {
          d.step();
          if (d.tribe.people.isEmpty) break;
        }
        expect(d.lives.thirst, vessels ? 0 : 1);
        expect(d.tribe.people.isNotEmpty, vessels);
        return p;
      }

      walk(vessels: false);
      expect(_cellOf(walk(vessels: true)), camp);
    });

    test('one crosses a dry gap with a stop at water nearer the camp', () {
      // The lake's banks round (12, 13), the camp east of them on the
      // bank of another lake.
      final camp = _dryAt(19, 15);
      final p = _walker(1, _dryAt(4, 15))
        ..pack = 100
        ..thirst = 3;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {_dryAt(12, 13), _dryAt(20, 15)},
      );
      expect(d.drink.drinks[camp], isTrue);
      p.goTo(camp, _drySize, Task.home, d.random);
      expect(d.feeding().thirsty(p), isTrue);
      var drank = false;
      for (var k = 0; k < 400 && _cellOf(p) != camp; k++) {
        d.step();
        if (_cellOf(p) != camp && d.drink.drinks[_cellOf(p)]) drank = true;
      }
      expect(_cellOf(p), camp);
      expect(drank, isTrue);
      expect(d.tribe.people, [p]);
      expect(d.lives.thirst, 0);
    });

    test('movers across a long dry gap end the move, they do not shuttle', () {
      final bank = _dryAt(2, 15), to = _dryAt(21, 15);
      const n = 2;
      final people = [for (var i = 0; i < n; i++) _walker(i, bank)..pack = 100];
      // The new camp on the bank of another lake.
      final d = _Dry(
        camp: bank,
        people: [...people],
        lakes: {_dryAt(1, 15), _dryAt(22, 15)},
      );
      expect(d.drink.drinks[to], isTrue);
      d.tribe.moveCamp(to, _drySize, d.random);
      expect(noShuttle(d, people, bank, 400), isTrue);
      expect(d.tribe.moving, isFalse);
      for (final p in d.tribe.people) {
        expect(_cellOf(p), to, reason: p.name);
      }
      // 19 cells are past their limit: they die on the way.
      expect(d.lives.thirst, n);
    });

    test('a thirsty mover turns to water behind them that leads on, and '
        'lives', () {
      // The old camp on the bank of a lake, the new one seven steps east on
      // another's. A child gathers five steps south of the old camp,
      // thirsty when the tribe moves: the water nearest them lies off to
      // the south-west, far from the new camp, and the twelve steps
      // straight on are past their water. The old camp's bank, behind
      // them, leads on.
      final bank = _dryAt(5, 15), to = _dryAt(12, 15), off = _dryAt(5, 20);
      final p = _walker(1, off, age: 6)
        ..pack = 100
        ..thirst = 7;
      final d = _Dry(
        camp: bank,
        people: [p],
        lakes: {_dryAt(4, 15), _dryAt(13, 15), _dryAt(2, 22)},
      );
      expect(d.drink.drinks[bank], isTrue);
      expect(d.drink.drinks[to], isTrue);
      final near = d.drink.nearest(off);
      expect(d.drink.steps[off], lessThan(5));
      expect(d.map.waysTo(to)[near], greaterThan(d.map.waysTo(to)[off]));
      d.tribe.moveCamp(to, _drySize, d.random);
      expect(d.feeding().thirsty(p), isTrue);
      expect(
        p.thirst + d.map.waysTo(to)[off] / Person.speed,
        greaterThan(Thirst.limit(p)),
      );
      var drank = false;
      for (var k = 0; k < 400 && d.tribe.moving; k++) {
        d.step();
        final here = _cellOf(p);
        if (here != to && d.drink.drinks[here]) {
          drank = true;
          expect(d.map.waysTo(to)[here], lessThan(d.map.waysTo(to)[off]));
        }
      }
      expect(drank, isTrue);
      expect(d.tribe.people, [p]);
      expect(_cellOf(p), to);
      expect(d.lives.thirst, 0);
    });

    test('one turned back to water once does not turn back to it again', () {
      // Dry all the way from the lake's bank to a camp 19 cells east, past
      // their water even from the bank: thirsty on the way, they turn back
      // to it once, as nothing nearer lies in their reach, drink, and go
      // on; the second time it is the water they turned to last, and they
      // walk on.
      final bank = _dryAt(2, 15), camp = _dryAt(21, 15);
      final p = _walker(1, bank)..pack = 100;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {_dryAt(1, 15), _dryAt(22, 15)},
      );
      p.goTo(camp, _drySize, Task.home, d.random);
      var on = true, back = 0;
      for (var k = 0; k < 600 && d.tribe.people.isNotEmpty; k++) {
        d.step();
        final now = _cellOf(p) == bank;
        if (now && !on) {
          back++;
          expect(p.lastWater, bank);
          expect(Person.fromJson(p.toJson()).lastWater, bank);
        }
        on = now;
      }
      expect(back, 1);
      expect(d.tribe.people, isEmpty);
      expect(d.lives.thirst, 1);
    });

    /// Home 42 steps off, the walk east first: past their water from the
    /// start. Water lies south, nearer home, in their reach now, and a
    /// chain of lakes leads on from it; a lake by the way east is a dead
    /// end, from which home lies past their water and nothing leads on.
    _Dry farHome() {
      final camp = _dryAt(24, 25);
      final p = _walker(1, _dryAt(2, 5))..pack = 100;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {
          _dryAt(25, 25),
          _dryAt(2, 14),
          _dryAt(2, 24),
          _dryAt(12, 25),
          _dryAt(20, 26),
          _dryAt(9, 3),
        },
      );
      p.goTo(camp, _drySize, Task.home, d.random);
      return d;
    }

    test('one going home far past their water turns early to water that '
        'leads on, and lives', () {
      // Looking only once thirsty, they would come to the dead end and die.
      final d = farHome(), p = d.tribe.people.single;
      final start = _dryAt(2, 5), camp = d.tribe.camp;
      expect(d.drink.drinks[camp], isTrue);
      final ways = d.map.waysTo(camp);
      expect(
        (Thirst.limit(p) - p.thirst) * Person.speed - Thirst.spare,
        lessThan(ways[start]),
      );
      expect(d.feeding().thirsty(p), isFalse);
      d.step();
      // Turned at once, to water nearer home.
      expect(p.task, Task.drink);
      final to = p.ty.floor() * _drySize + p.tx.floor();
      expect(d.drink.drinks[to], isTrue);
      expect(ways[to], lessThan(ways[start]));
      expect(p.lookedFor, camp);
      expect(p.lastWater, to);
      final back = Person.fromJson(p.toJson());
      expect(back.lookedFor, camp);
      expect(back.lastWater, to);
      for (var k = 0; k < 800 && _cellOf(p) != camp; k++) {
        d.step();
        if (d.tribe.people.isEmpty) break;
      }
      expect(d.tribe.people, [p]);
      expect(_cellOf(p), camp);
      expect(d.lives.thirst, 0);
    });

    /// Home far south-east, the walk east first. In their reach at the
    /// start the bank of a lake south, which leads home best, and a lake
    /// ahead by the way, nearer home than they stand. The bank south, to
    /// which one with no water turned to last turns at once, is the water
    /// they turned to last.
    _Dry pastLast() {
      final start = _dryAt(3, 5), camp = _dryAt(25, 25);
      final lakes = {_dryAt(26, 25), _dryAt(3, 16), _dryAt(9, 6)};
      final first = _walker(1, start);
      final probe = _Dry(camp: camp, people: [first], lakes: lakes);
      first.goTo(camp, _drySize, Task.home, probe.random);
      probe.step();
      expect(first.task, Task.drink);
      final south = first.ty.floor() * _drySize + first.tx.floor();
      expect(south ~/ _drySize, greaterThan(14));
      final p = _walker(1, start)..lastWater = south;
      final d = _Dry(camp: camp, people: [p], lakes: lakes);
      p.goTo(camp, _drySize, Task.home, d.random);
      return d;
    }

    test('one who looked for water on the way and did not turn looks no '
        'more before they drink', () {
      // They look once and walk on, as the best in reach is the water
      // they turned to last. A few steps on the bank south is past their
      // reach and the lake ahead the best in it, but they look no more:
      // they walk on to it and drink there.
      final d = pastLast(), p = d.tribe.people.single, camp = d.tribe.camp;
      final row = _cellOf(p) ~/ _drySize;
      d.step();
      expect(p.lookedFor, camp);
      var k = 0;
      for (; k < 200 && !d.drink.drinks[_cellOf(p)]; k++) {
        expect(p.task, Task.home, reason: 'step $k');
        expect(cellAt(p.tx, p.ty, _drySize), camp, reason: 'step $k');
        expect(p.lookedFor, camp, reason: 'step $k');
        expect(d.feeding().thirsty(p), isFalse, reason: 'step $k');
        d.step();
      }
      // They drink at the lake ahead, on the row they walk.
      expect(d.drink.drinks[_cellOf(p)], isTrue);
      expect(_cellOf(p) ~/ _drySize, row);
      expect(p.thirst, lessThanOrEqualTo(0));
      expect(d.tribe.people, [p]);
    });

    test('one read back on the way, having looked for water, goes on the '
        'same', () {
      // The walk above, once straight through and once read back from its
      // JSON after they looked and walked on, the camp looked for and the
      // water turned to last both kept: step for step the same.
      const k = 4, n = 600;
      final through = pastLast(), read = pastLast();
      for (var s = 0; s < k; s++) {
        through.step();
        read.step();
      }
      final p = read.tribe.people.single;
      expect(p.task, Task.home);
      expect(p.lookedFor, read.tribe.camp);
      expect(p.lastWater, greaterThanOrEqualTo(0));
      final json = jsonEncode(read.tribe.toJson());
      expect(json, contains('"lookedFor"'));
      expect(json, contains('"lastWater"'));
      final back = Tribe.fromJson(
        jsonDecode(json) as Map<String, Object?>,
        size: _drySize,
      );
      expect(jsonEncode(back.toJson()), json);
      read.tribe.people
        ..clear()
        ..addAll(back.people);
      var drank = false;
      for (var s = k; s < n && through.tribe.people.isNotEmpty; s++) {
        through.step();
        read.step();
        expect(
          jsonEncode(read.tribe.toJson()),
          jsonEncode(through.tribe.toJson()),
          reason: 'step $s',
        );
        if (through.tribe.people.isNotEmpty &&
            through.drink.drinks[_cellOf(through.tribe.people.single)]) {
          drank = true;
        }
      }
      expect(drank, isTrue);
      expect(read.lives.thirst, through.lives.thirst);
    });

    test('water carried is kept where they drink', () {
      final bank = _dryAt(6, 15);
      final p = _walker(1, bank)..thirst = -10;
      final d = _Dry(camp: _dryAt(9, 15), people: [p], lakes: {_dryAt(5, 15)});
      expect(d.drink.drinks[bank], isTrue);
      d.feeding().after(dt);
      expect(p.thirst, closeTo(-10 + dt, 1e-9));
      d.feeding().drank(p);
      expect(p.thirst, closeTo(-10 + dt, 1e-9));
    });

    test('a mover goes round by the water and on to the camp', () {
      // dryCells + 4 cells along row 15 to a camp by a lake; half way, a
      // lake two steps off.
      final from = _dryAt(5, 15), to = _dryAt(5 + Thirst.dryCells + 4, 15);
      final people = [for (var i = 0; i < 3; i++) _walker(i, from)..pack = 100];
      final d = _Dry(
        camp: from,
        people: people,
        lakes: {_dryAt(13, 12), to + 1},
      );
      expect(d.drink.drinks[_dryAt(13, 13)], isTrue);
      expect(d.drink.drinks[to], isTrue);
      d.tribe.moveCamp(to, _drySize, d.random);
      // Those who drank on the way, not at the new camp.
      final drank = <Person>{};
      for (var k = 0; k < 4 * Nature.stepsPerYear && d.tribe.moving; k++) {
        d.step();
        for (final p in d.tribe.people) {
          final c = _cellOf(p);
          if (c != to && d.drink.drinks[c]) drank.add(p);
        }
      }
      expect(d.tribe.moving, isFalse);
      expect(d.lives.thirst, 0);
      expect(d.tribe.people, hasLength(people.length));
      for (final p in people) {
        expect(_cellOf(p), to, reason: p.name);
      }
      expect(drank, containsAll(people));
    });

    test('the thirsty hungry go for food only with water in reach', () {
      // On the way home, three steps east of the camp, food beside them:
      // too far from water until they drank.
      final camp = _dryAt(9, 15);
      final p = _walker(1, _dryAt(12, 15))
        ..hunger = Feeding.hungry - 0.01
        ..thirst = 14;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {_dryAt(5, 15)},
        food: {_dryAt(13, 15), _dryAt(14, 15)},
      );
      p.goTo(camp, _drySize, Task.home, d.random);
      bool? forFood;
      var turns = 0;
      for (var k = 0; k < 40; k++) {
        d.step();
        final now = switch (p.task) {
          Task.gather || Task.hunt => true,
          Task.drink || Task.home => false,
          _ => null,
        };
        if (now != null && forFood != null && now != forFood) turns++;
        forFood = now ?? forFood;
      }
      expect(turns, lessThanOrEqualTo(2));
      expect(d.lives.thirst, 0);
    });

    test('at the camp they drink, with vessels', () {
      // The camp three steps off the water: water is carried there.
      final camp = _dryAt(9, 15);
      final p = _walker(1, camp)..pack = 1000;
      final d = _Dry(camp: camp, people: [p], lakes: {_dryAt(5, 15)});
      d.tribe.knowledge.add(const Known(Knowing.vessels, year: 0));
      expect(d.drink.steps[camp], 3);
      for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
        d.feeding().after(dt);
        expect(p.thirst, lessThanOrEqualTo(dt), reason: 'step $k');
      }
      expect(d.tribe.people, contains(p));
    });

    test('without vessels no one drinks at a camp off the water', () {
      // The camp three steps off the water, and no vessels to carry water
      // there: one at the camp thirsts and goes to the water.
      final camp = _dryAt(9, 15);
      final p = _walker(1, camp)..pack = 1000;
      final d = _Dry(camp: camp, people: [p], lakes: {_dryAt(5, 15)});
      expect(d.tribe.knowsVessels, isFalse);
      expect(d.drink.steps[camp], 3);
      final f = d.feeding();
      expect(f.thirsty(p), isFalse);
      var k = 0;
      for (; k * dt < Thirst.limit(p) && !f.thirsty(p); k++) {
        f.after(dt);
        expect(_cellOf(p), camp);
        expect(p.thirst, closeTo((k + 1) * dt, 1e-9), reason: 'step $k');
      }
      // Thirsty sooner than a camp people drink at would let them be.
      expect(f.thirsty(p), isTrue);
      expect(p.thirst + Thirst.spare / Person.speed, lessThan(Thirst.limit(p)));
      f.after(dt);
      expect(p.thirst, closeTo((k + 1) * dt, 1e-9));
      expect(p.task, Task.drink);
      expect(d.drink.drinks[p.ty.floor() * _drySize + p.tx.floor()], isTrue);
    });

    test('without a drink map no one thirsts', () {
      final grown = _walker(1, _dryAt(25, 25))..pack = 100;
      final child = _walker(2, _dryAt(25, 25), age: 6)..pack = 100;
      final d = _Dry(camp: _dryAt(1, 1), people: [grown, child], drinks: false);
      for (var k = 0; k < 150; k++) {
        d.step();
      }
      // Long past the limit of both, none of them thirsts.
      expect(150 * dt, greaterThan(Thirst.limit(grown)));
      expect(grown.thirst, 0);
      expect(d.tribe.people, [grown, child]);
      expect(d.lives.thirst, 0);
    });
  });

  group('settled', () {
    // A meadow with no water on it but by the camp, which drinks set
    // aside where [drinks] is false: food only where put.
    final camp = _dryAt(2, 15);

    test('a settled grown person goes for food up to homeReach steps', () {
      expect(Feeding.homeReach, greaterThan(8));
      Person hungry() => _walker(1, camp)..hunger = Feeding.hungry + 1;
      final far = _dryAt(10, 15);
      for (final settled in [false, true]) {
        final p = hungry();
        final d = _Dry(camp: camp, people: [p], food: {far}, drinks: false);
        expect(d.feeding(settled: settled).setOut(p), settled);
        if (settled) expect(_dryAt(p.tx.floor(), p.ty.floor()), far);
      }
    });

    test('one settled out there looks on to twice homeReach; a child no '
        'farther than before', () {
      // 11 steps out, food only on a cell 13 steps from the camp.
      final out = _dryAt(13, 15), food = _dryAt(15, 15);
      for (final settled in [false, true]) {
        final p = _walker(1, out);
        final child = _walker(2, _dryAt(13, 16), age: 6);
        final d = _Dry(
          camp: camp,
          people: [p, child],
          food: {food},
          drinks: false,
        );
        _cameTo(child, _dryAt(13, 16), _drySize, Task.rest, Feeding.hungry + 1);
        expect(d.feeding(settled: settled).setOut(child), isFalse);
        _cameTo(p, out, _drySize, Task.gather, Feeding.hungry + 1);
        expect(d.feeding(settled: settled).arrive(p), settled);
      }
    });

    test('a settled hunter keeps after small game up to twice homeReach', () {
      for (final settled in [false, true]) {
        final p = _walker(1, _dryAt(12, 15));
        final d = _Dry(camp: camp, people: [p], drinks: false);
        final wild = d.nature.wildlife;
        // 14 steps of the way from the camp.
        final hare = Creature(
          id: wild.newId(),
          species: Species.rabbit,
          x: 16.5,
          y: 15.5,
          home: (16, 15),
          age: 2,
        );
        wild.add(hare);
        p
          ..task = Task.hunt
          ..prey = hare.id
          ..hunger = Feeding.hungry + 1;
        d.feeding(settled: settled).chase();
        expect(p.prey, settled ? hare.id : isNull, reason: 'settled $settled');
        if (settled) expect(p.tx, hare.x);
      }
    });

    test('a settled gatherer goes for no far food out of reach of water', () {
      // Water only by the camp: 8 steps out and 8 back is past what a
      // grown person walks without a drink.
      final p = _walker(1, camp)..hunger = Feeding.hungry + 1;
      final d = _Dry(
        camp: camp,
        people: [p],
        lakes: {_dryAt(1, 15)},
        food: {_dryAt(10, 15)},
      );
      expect(d.feeding(settled: true).setOut(p), isFalse);
    });

    test('foodWithin counts the land within steps of the way', () {
      // Food only on a cell 9 steps off (4 by 5) and one 10 off (5 by 5):
      // both past the square foodAround counts.
      final at9 = _dryAt(6, 20), at10 = _dryAt(7, 20);
      final d = _Dry(
        camp: camp,
        people: [_walker(1, camp)],
        food: {at9, at10},
        drinks: false,
      );
      double worth(int i) => d.stock.of(Food.berries, i) * Food.berries.worth;
      expect(worth(at9), greaterThan(0));
      final t = d.tribe;
      expect(t.foodAround(camp, d.map, d.stock), 0);
      expect(
        t.foodWithin(camp, d.map, d.stock, steps: 9),
        closeTo(worth(at9), 1e-9),
      );
      expect(
        t.foodWithin(camp, d.map, d.stock, steps: 10),
        closeTo(worth(at9) + worth(at10), 1e-9),
      );
      expect(
        t.foodWithin(camp, d.map, d.stock, steps: 10, seen: (i) => i != at9),
        closeTo(worth(at10), 1e-9),
      );
    });

    test('a settled tribe looks for land to scout by the land it walks', () {
      // No food round the camp, years of it 5 to 8 steps off.
      final d = _Dry(
        camp: camp,
        people: [_walker(1, camp), _walker(2, camp)],
        food: {for (var x = 7; x <= 10; x++) _dryAt(x, 15)},
        drinks: false,
      );
      final t = d.tribe;
      expect(t.foodAround(camp, d.map, d.stock), 0);
      expect(
        t.foodWithin(camp, d.map, d.stock, steps: Feeding.homeRound),
        greaterThan(t.people.length * 2 * Nature.secondsPerYear),
      );
      expect(d.feeding().lowOnFood(), isTrue);
      expect(d.feeding(settled: true).lowOnFood(), isFalse);
    });

    test('a settled grown person leaves the land near the camp to the '
        'children, till past desperate', () {
      // Berries 2 steps from the camp and 7 steps off.
      final near = _dryAt(4, 15), far = _dryAt(9, 15);
      for (final (settled, hunger, goal) in [
        (false, Feeding.hungry + 1, near),
        (true, Feeding.hungry + 1, far),
        (true, Feeding.desperate + 1, near),
      ]) {
        final p = _walker(1, camp)..hunger = hunger;
        final child = _walker(2, camp, age: 6);
        final d = _Dry(
          camp: camp,
          people: [p, child],
          food: {near, far},
          drinks: false,
        );
        expect(d.feeding(settled: settled).setOut(p), isTrue);
        expect(
          _dryAt(p.tx.floor(), p.ty.floor()),
          goal,
          reason: 'settled $settled, hunger $hunger',
        );
      }
    });

    test('a child of a settled tribe eats the land the grown leave it', () {
      // Berries 2 steps from the camp and 7 steps off: the grown one goes
      // first, the near cell is then the child's or no one's.
      final near = _dryAt(4, 15), far = _dryAt(9, 15);
      for (final settled in [false, true]) {
        final p = _walker(1, camp)..hunger = Feeding.hungry + 1;
        final child = _walker(2, camp, age: 6)..hunger = Feeding.hungry + 1;
        final d = _Dry(
          camp: camp,
          people: [p, child],
          food: {near, far},
          drinks: false,
        );
        final feeding = d.feeding(settled: settled);
        expect(feeding.setOut(p), isTrue);
        expect(feeding.setOut(child), settled, reason: 'settled $settled');
        if (settled) expect(_dryAt(child.tx.floor(), child.ty.floor()), near);
      }
    });

    test('a settled grown person looking on near by passes the land near '
        'the camp too', () {
      // 5 steps out, food 1 step back (4 from the camp) and 2 on (7 off).
      final out = _dryAt(7, 15), near = _dryAt(6, 15), far = _dryAt(9, 15);
      for (final settled in [false, true]) {
        final p = _walker(1, out);
        final child = _walker(2, camp, age: 6);
        final d = _Dry(
          camp: camp,
          people: [p, child],
          food: {near, far},
          drinks: false,
        );
        _cameTo(p, out, _drySize, Task.gather, Feeding.hungry + 1);
        expect(d.feeding(settled: settled).arrive(p), isTrue);
        expect(
          _dryAt(p.tx.floor(), p.ty.floor()),
          settled ? far : near,
          reason: 'settled $settled',
        );
      }
    });

    test('a settled tribe with no children leaves no land to them', () {
      final near = _dryAt(4, 15), far = _dryAt(9, 15);
      final p = _walker(1, camp)..hunger = Feeding.hungry + 1;
      final d = _Dry(camp: camp, people: [p], food: {near, far}, drinks: false);
      expect(d.feeding(settled: true).setOut(p), isTrue);
      expect(_dryAt(p.tx.floor(), p.ty.floor()), near);
    });

    test('a settled hunter still takes small game near the camp', () {
      final p = _walker(1, camp)..hunger = Feeding.hungry + 1;
      final d = _Dry(camp: camp, people: [p], drinks: false);
      final wild = d.nature.wildlife;
      final hare = Creature(
        id: wild.newId(),
        species: Species.rabbit,
        x: 4.5,
        y: 15.5,
        home: (4, 15),
        age: 2,
      );
      wild.add(hare);
      expect(d.feeding(settled: true).setOut(p), isTrue);
      expect(p.prey, hare.id);
    });

    test('one 15 steps out whose roof fell finds no food there and goes '
        'home', () {
      final out = _dryAt(17, 15);
      final p = _walker(1, out);
      final d = _Dry(
        camp: camp,
        people: [p],
        food: {_dryAt(18, 15)},
        drinks: false,
      );
      _cameTo(p, out, _drySize, Task.gather, Feeding.hungry + 1);
      expect(d.feeding().arrive(p), isFalse);
    });
  });
}

/// The first sort of [f] that is not poison in [w].
int _harmless(World w, Food f) {
  final food = w.people.food!;
  for (var s = 0; s < f.sorts.length; s++) {
    if (!food.poisonous(f, s)) return s;
  }
  throw StateError('every sort of $f is poison');
}

/// A grown person of the tribe of [w] put far from the others, alone, on
/// land walked on, with a way to the camp.
Person _alone(World w) {
  final t = w.people.tribe!;
  final m = w.people.mapOf(w);
  final size = w.land.size;
  final p = t.people.firstWhere((q) => !q.child);
  final ways = m.waysTo(t.camp);
  var best = -1;
  for (var i = 0; i < size * size; i++) {
    if (!m.walk[i] || ways[i] > 30) continue;
    final x = i % size, y = i ~/ size;
    var far = true;
    for (final q in t.people) {
      if (q == p) continue;
      final d = [
        (q.x.floor() - x).abs(),
        (q.y.floor() - y).abs(),
      ].reduce((a, b) => a > b ? a : b);
      if (d <=
          Fog.sightAt(w.land.height[q.y.floor() * size + q.x.floor()]) + 2) {
        far = false;
        break;
      }
    }
    if (far && (best < 0 || ways[i] < ways[best])) best = i;
  }
  expect(best, isNot(-1), reason: 'no lone place');
  p
    ..x = best % size + 0.5
    ..y = best ~/ size + 0.5
    ..px = best % size + 0.5
    ..py = best ~/ size + 0.5
    ..tx = best % size + 0.5
    ..ty = best ~/ size + 0.5;
  return p;
}

const _drySize = 30;

int _dryAt(int x, int y) => y * _drySize + x;

int _cellOf(Person p) => p.y.floor() * _drySize + p.x.floor();

/// A grown person, or one of [age], standing in the middle of [cell].
Person _walker(int id, int cell, {double age = 25}) => Person(
  id: id,
  name: 'P$id',
  female: id.isEven,
  age: age,
  life: 60,
  x: cell % _drySize + 0.5,
  y: cell ~/ _drySize + 0.5,
);

/// A tribe of [people] camped on [camp] of a meadow [_drySize] across,
/// without trees, a lake on each of [lakes] and food only on [food]:
/// berries of no poison, enough for years. A [step] is a step of the
/// people as the world makes it, but for hunts: they walk, eat, hunger and,
/// where they [drinks] by [drink], thirst.
final class _Dry {
  factory _Dry({
    required int camp,
    required List<Person> people,
    Set<int> lakes = const {},
    Set<int> food = const {},
    bool drinks = true,
  }) {
    const n = _drySize * _drySize;
    final land = WorldLand(
      size: _drySize,
      inside: List.filled(n, true),
      height: List.filled(n, 1),
      ground: List.filled(n, Ground.meadow),
      water: [
        for (var i = 0; i < n; i++) lakes.contains(i) ? Water.lake : Water.none,
      ],
      snow: List.filled(n, false),
      timber: List.filled(n, 0),
      fruit: [for (var i = 0; i < n; i++) food.contains(i) ? 200 : 0],
      grassMax: List.filled(n, 1),
      tree: List.filled(n, null),
      deposit: List.filled(n, null),
      riseOrder: const [],
      waterOrder: const [],
      greenStart: List.filled(n, 0),
    );
    final nature = Nature.start(
      land,
      StartConditions.of(Preset.broadleaf),
      WorldRandom(1),
    );
    final forest = nature.forest;
    for (var i = 0; i < n; i++) {
      forest.tree[i] = null;
      forest.age[i] = 0;
    }
    final map = PeopleMap(land, nature.map);
    final stock = FoodStock.start(map, nature, WorldRandom(2));
    for (final f in [Food.berries, Food.mushrooms]) {
      for (var s = 0; s < f.sorts.length; s++) {
        stock.setPoisonous(f, s, poisonous: false);
      }
    }
    for (var i = 0; i < n; i++) {
      for (final f in Food.values) {
        if (!f.stocked || (food.contains(i) && f == Food.berries)) continue;
        stock.take(f, i, double.infinity);
      }
    }
    return _Dry._(
      map,
      nature,
      stock,
      DrinkMap.read(map, forest),
      Tribe(
        people: people,
        camp: camp,
        arrivedYear: 0,
        arrivedCount: people.length,
      ),
      drinks: drinks,
    );
  }

  _Dry._(
    this.map,
    this.nature,
    this.stock,
    this.drink,
    this.tribe, {
    required this.drinks,
  });

  final PeopleMap map;
  final Nature nature;
  final FoodStock stock;
  final DrinkMap drink;
  final Tribe tribe;
  final bool drinks;
  final random = WorldRandom(3);
  final tally = FoodTally();
  final lives = LifeTally();
  final meals = <Meal>[];

  Feeding feeding({bool settled = false}) => Feeding(
    stock: stock,
    map: map,
    nature: nature,
    tribe: tribe,
    fog: null,
    random: random,
    year: 0,
    tally: tally,
    onMeal: meals.add,
    drink: drinks ? drink : null,
    lives: lives,
    settled: settled,
  );

  void step() {
    final f = feeding();
    walkPeople(tribe, map, Nature.stepSeconds, random, food: f);
    f.after(Nature.stepSeconds);
  }
}
