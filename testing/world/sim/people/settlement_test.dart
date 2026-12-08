import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/people/drink_map.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/settlement.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

/// The world of seed 1 of [preset], stepped to the tick its people came
/// on, the tribe standing at its camp.
World _arrived([Preset preset = Preset.broadleaf]) {
  final w = World.create(StartConditions.of(preset), 1);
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
  final x = t.camp % size + 0.5, y = t.camp ~/ size + 0.5;
  for (final q in t.people) {
    q
      ..x = x
      ..y = y
      ..px = x
      ..py = y
      ..tx = x
      ..ty = y
      ..rest = 100
      ..hunger = 0
      ..thirst = 0
      ..task = Task.rest;
  }
}

/// A dwelling of the tribe of [w] at its camp, [done] built.
Dwelling _hut(World w, {double done = 1, int? tribe}) {
  final t = w.people.tribe!;
  final d = Dwelling(
    cell: t.camp,
    tribe: tribe ?? t.id,
    frame: Frame.poles,
    done: done,
    builtYear: w.year!,
  );
  w.people.dwellings.add(d);
  return d;
}

/// [w] read back from its JSON, as from disk.
World _read(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// The settlements founded in [notes].
int _founded(List<NatureNote> notes) =>
    notes.where((n) => n.event == ChronicleEvent.settled).length;

/// The seconds of life in dwellings that found a settlement.
const _need = People.settleYears * Nature.secondsPerYear;

void main() {
  test('a standing dwelling gathers the time its tribe stands at its camp', () {
    final w = _arrived();
    final whole = _hut(w),
        half = _hut(w, done: 0.5),
        other = _hut(w, tribe: 99);
    w.people.step(w);
    expect(whole.lived, closeTo(Nature.stepSeconds, 1e-9));
    expect(half.lived, 0, reason: 'not built');
    expect(other.lived, 0, reason: 'another tribe');
    for (final onRoute in [false, true]) {
      _stand(w);
      final t = w.people.tribe!;
      if (onRoute) {
        t.route.add(t.camp);
      } else {
        // A camp some steps off, so the tribe walks the whole step.
        final ways = w.people.mapOf(w).waysTo(t.camp);
        final far = [
          for (var i = 0; i < ways.length; i++)
            if (ways[i] >= 5 && ways[i] <= 10) i,
        ].first;
        t.moveCamp(far, w.land.size, w.people.random);
      }
      final there = _hut(w);
      w.people.step(w);
      expect(t.moving || t.onRoute, isTrue);
      expect(there.lived, 0, reason: onRoute ? 'at a stage' : 'moving');
    }
  });

  test('a tribe long in its dwellings founds a settlement once', () {
    final w = _arrived();
    final t = w.people.tribe!;
    _hut(w).lived = _need - Nature.stepSeconds / 2;
    _hut(w).lived = 3;
    expect(_founded(w.people.step(w)), 1);
    expect(w.people.settlements, [
      isA<Settlement>()
          .having((s) => s.cell, 'cell', t.camp)
          .having((s) => s.tribe, 'tribe', t.id)
          .having((s) => s.name, 'name', t.name)
          .having((s) => s.founded, 'founded', w.year)
          .having((s) => s.lived, 'lived', w.year)
          .having((s) => s.land, 'land', isEmpty),
    ]);
    expect(w.people.settlementAt(t.camp), same(w.people.settlements.single));
    expect(w.people.settlementAt(t.camp + 1), isNull);
    for (var k = 0; k < 5; k++) {
      _stand(w);
      expect(_founded(w.people.step(w)), 0);
    }
    expect(w.people.settlements, hasLength(1));
  });

  test('time short of the need founds nothing', () {
    final w = _arrived();
    _hut(w).lived = _need / 2;
    expect(_founded(w.people.step(w)), 0);
    expect(w.people.settlements, isEmpty);
  });

  test('founding a settlement draws nothing from the random', () {
    final a = _arrived();
    final b = _read(a);
    _stand(b);
    _hut(a).lived = _need;
    for (var k = 0; k < 3; k++) {
      a.people.step(a);
      b.people.step(b);
    }
    expect(a.people.settlements, hasLength(1));
    expect(b.people.settlements, isEmpty);
    expect(a.people.random.state, b.people.random.state);
  });

  test('settlements and the time in dwellings read back', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final d = _hut(w)..lived = 12.5;
    expect(d.toJson().containsKey('lived'), isTrue);
    expect(_hut(w, done: 0.5).toJson().containsKey('lived'), isFalse);
    expect(w.people.toJson().containsKey('settlements'), isFalse);
    w.people.settlements.add(
      Settlement(
        cell: t.camp,
        tribe: t.id,
        name: t.name,
        founded: 30,
        lived: 41,
        land: [t.camp + 1, t.camp + 2],
      ),
    );
    final back = _read(w).people;
    expect(back.dwellings.first.lived, 12.5);
    expect(back.dwellings.last.lived, 0);
    final s = back.settlements.single;
    expect(
      (s.cell, s.tribe, s.name, s.founded, s.lived),
      (t.camp, t.id, t.name, 30, 41),
    );
    expect(s.land, [t.camp + 1, t.camp + 2]);
    final old = Dwelling.fromJson(d.toJson()..remove('lived'))!;
    expect(old.lived, 0);
  });

  test('a settlement takes a cell for each five living, no more than '
      'the most', () {
    for (final (count, want) in [(12, 3), (60, People.settleMost)]) {
      final w = _arrived();
      final t = w.people.tribe!;
      _people(w, count);
      final s = _settle(w);
      _year(w);
      final m = w.people.mapOf(w);
      final drinks = w.people.drinkOf(w).drinks;
      final ways = m.waysTo(t.camp);
      expect(s.land, hasLength(want), reason: '$count living');
      final n = w.nature;
      for (final i in s.land) {
        expect(w.land.water[i], Water.none, reason: 'cell $i');
        expect(n.pasture.rock[i], isFalse, reason: 'cell $i');
        expect(drinks[i], isFalse, reason: 'cell $i: people drink there');
        expect(n.forest.taken[i], isTrue, reason: 'cell $i');
        expect(n.forest.tree[i], isNull, reason: 'cell $i');
        expect(n.pasture.grass[i], 0, reason: 'cell $i');
        expect(n.pasture.closed[i], isFalse, reason: 'cell $i');
      }
      // The nearest first: no free cell nearer than the farthest taken.
      final far = s.land.map((i) => ways[i]).reduce((a, b) => a > b ? a : b);
      for (var i = 0; i < ways.length; i++) {
        if (ways[i] >= far || s.land.contains(i)) continue;
        final size = m.size, x = i % size, y = i ~/ size;
        final byWoodDrink =
            n.forest.wooded(i) &&
            [
              for (var b = y - 1; b <= y + 1; b++)
                for (var a = x - 1; a <= x + 1; a++)
                  if (a >= 0 && a < size && b >= 0 && b < size) b * size + a,
            ].any((j) => drinks[j] && m.drinkSteps[j] > 1);
        final free =
            m.walk[i] &&
            w.land.water[i] == Water.none &&
            !n.pasture.rock[i] &&
            !drinks[i] &&
            !byWoodDrink;
        expect(free, isFalse, reason: 'cell $i nearer, left free');
      }
      final again = [...s.land];
      _year(w);
      expect(s.land, again, reason: 'taken once');
    }
  });

  test('a settlement keeps the woods people drink in', () {
    // People drink in a wood where three cells of nine stand wooded: a
    // wooded cell taken beside such a place would leave it dry. A tribe of
    // 45, nine cells of land, in the jungle and on the volcanic island.
    for (final preset in [Preset.jungle, Preset.volcanicIsland]) {
      final w = _arrived(preset);
      _people(w, 45);
      final before = [...w.people.drinkOf(w).drinks];
      final s = _settle(w);
      _year(w);
      expect(s.land, hasLength(People.settleMost), reason: preset.name);
      final after = DrinkMap.read(w.people.mapOf(w), w.nature.forest).drinks;
      for (var i = 0; i < before.length; i++) {
        if (before[i]) {
          expect(after[i], isTrue, reason: '${preset.name}: cell $i dry');
        }
      }
    }
  });

  test('a settlement takes no land taken already', () {
    final w = _arrived();
    final t = w.people.tribe!;
    _people(w, 40);
    final ways = w.people.mapOf(w).waysTo(t.camp);
    final drinks = w.people.drinkOf(w).drinks;
    final near = [
      for (var i = 0; i < ways.length; i++)
        if (ways[i] >= 1 &&
            ways[i] <= 4 &&
            !drinks[i] &&
            w.land.water[i] == Water.none)
          i,
    ];
    final other = w.nature.takeLand([near.first], field: false);
    expect(other, [near.first]);
    final s = _settle(w);
    _year(w);
    expect(s.land, isNot(contains(near.first)));
    s.lived = w.year! - People.abandonYears;
    t.camp = near.last;
    _year(w);
    expect(w.nature.forest.taken[near.first], isTrue, reason: 'not its own');
  });

  test('a settlement not lived in for the years left is given back', () {
    for (final left in [People.abandonYears - 1, People.abandonYears]) {
      final w = _arrived();
      final t = w.people.tribe!;
      _people(w, 20);
      final s = _settle(w);
      _year(w);
      final land = [...s.land];
      expect(land, isNotEmpty);
      // The tribe away at another camp.
      t.camp = land.first;
      s.lived = w.year! - left;
      final notes = _year(w);
      final gone = left >= People.abandonYears;
      expect(w.people.settlements, gone ? isEmpty : [same(s)]);
      expect(
        notes.where((n) => n.event == ChronicleEvent.settlementEmptied),
        hasLength(gone ? 1 : 0),
      );
      for (final i in land) {
        expect(w.nature.forest.taken[i], !gone, reason: 'cell $i');
      }
    }
  });

  test('a settlement of a tribe gone is given back in the step it dies', () {
    final w = _arrived();
    final t = w.people.tribe!;
    _people(w, 20);
    final s = _settle(w);
    _year(w);
    final land = [...s.land];
    t.people.clear();
    final notes = w.people.step(w);
    expect(w.people.settlements, isEmpty);
    expect(
      notes.where((n) => n.event == ChronicleEvent.settlementEmptied),
      hasLength(1),
    );
    for (final i in land) {
      expect(w.nature.forest.taken[i], isFalse, reason: 'cell $i');
    }
  });

  test('a tribe back in its empty settlement lives in it again', () {
    final w = _arrived();
    final t = w.people.tribe!;
    _people(w, 20);
    final s = _settle(w);
    _year(w);
    final land = [...s.land];
    s.lived = w.year! - People.abandonYears + 1;
    _stand(w);
    w.people.step(w);
    expect(s.lived, w.year, reason: 'lived in again');
    _year(w);
    expect(w.people.settlements, [same(s)]);
    expect(s.land.take(land.length), land, reason: 'its land kept');
    expect(s.land.toSet(), hasLength(s.land.length), reason: 'none twice');
    expect(t.camp, s.cell);
  });

  test('land the volcano took from a settlement is given back whole', () {
    final w = _arrived();
    _people(w, 20);
    final s = _settle(w);
    _year(w);
    final lost = s.land.first;
    // The volcano's new land: the cell under water.
    w.nature.volcano.landChanged(_flooded(w.land, lost));
    for (var k = 0; k < Nature.ticksPerStep; k++) {
      w.step();
    }
    expect(w.nature.volcano.takeLand(), isNull, reason: 'the land is taken');
    expect(w.land.water[lost], isNot(Water.none));
    final land = [...s.land];
    s.lived = w.year! - People.abandonYears;
    w.people.tribe!.camp = land.last;
    expect(() => _year(w), returnsNormally);
    expect(w.people.settlements, isEmpty);
    for (final i in land) {
      expect(w.nature.forest.taken[i], isFalse, reason: 'cell $i');
    }
  });

  test("a tribe's homes pull it, its settlement more than its dwellings", () {
    final w = _arrived();
    final t = w.people.tribe!;
    final home = t.camp, hut = t.camp + 1, other = t.camp + 2;
    _settle(w);
    w.people.dwellings
      ..add(
        Dwelling(
          cell: hut,
          tribe: t.id,
          frame: Frame.bones,
          done: 1,
          builtYear: 1,
          leftYear: 2,
        ),
      )
      ..add(
        Dwelling(
          cell: other,
          tribe: t.id,
          frame: Frame.poles,
          done: 0.5,
          builtYear: 1,
        ),
      );
    w.people.settlements.add(
      Settlement(cell: other, tribe: 99, name: 'Чужие', founded: 1, lived: 1),
    );
    final pull = w.people.homePull(t);
    expect(pull(home), People.settleWeight);
    expect(pull(hut), People.hutWeight, reason: 'left, standing');
    expect(pull(other), 0, reason: 'unbuilt, and not its settlement');
    expect(pull(t.camp + 3), 0);
  });
}

/// The tribe of [w] grown or cut to [count] living.
void _people(World w, int count) {
  final t = w.people.tribe!;
  while (t.people.length < count) {
    final q = t.people.first;
    t.people.add(
      Person(
        id: w.people.nextId++,
        name: 'Ая${t.people.length}',
        female: t.people.length.isEven,
        age: 25,
        life: 60,
        x: q.x,
        y: q.y,
      ),
    );
  }
  t.people.removeRange(count, t.people.length);
}

/// A settlement founded at the camp of [w]'s tribe this year.
Settlement _settle(World w) {
  final t = w.people.tribe!;
  final s = Settlement(
    cell: t.camp,
    tribe: t.id,
    name: t.name,
    founded: w.year!,
    lived: w.year!,
  );
  w.people.settlements.add(s);
  return s;
}

/// The end of [w]'s year for its people, the tribe kept from splitting.
List<NatureNote> _year(World w) => w.people.year(w, w.year!);

/// [land] with [cell] a lake.
WorldLand _flooded(WorldLand land, int cell) {
  final json = land.toJson();
  final water = [...json['water']! as List<Object?>];
  water[cell] = Water.lake.name;
  return WorldLand.fromJson({...json, 'water': water});
}
