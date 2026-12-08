import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/building.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/settlement.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';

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
    _put(q, x, y);
  }
}

/// [q] standing at ([x], [y]), resting, fed and well.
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

/// A grown [s] of [w] at ([x], [y]).
Creature _animal(World w, Species s, double x, double y) {
  final wild = w.nature.wildlife;
  final a = Creature(
    id: wild.newId(),
    species: s,
    x: x,
    y: y,
    home: (x.floor(), y.floor()),
    age: 5,
  );
  wild.add(a);
  return a;
}

/// A wolf of [w] kills a grown one of its tribe standing [dx] cells east of
/// the camp; the notes of it.
List<NatureNote> _lose(World w, {int dx = 0, bool beaten = false}) {
  final t = w.people.tribe!;
  final size = w.land.size;
  final x = t.camp % size + dx + 0.5, y = t.camp ~/ size + 0.5;
  final q = t.people.firstWhere((p) => !p.child);
  _put(q, x, y);
  final wolf = _animal(w, Species.wolf, x, y);
  return w.people.attack(w, q, wolf, beaten: beaten);
}

/// Every tree and dead trunk within [Feeding.reach] of the camp of [w] cut.
void _clearWood(World w) {
  final t = w.people.tribe!;
  final size = w.land.size, cx = t.camp % size, cy = t.camp ~/ size;
  final forest = w.nature.forest;
  for (var y = cy - Feeding.reach; y <= cy + Feeding.reach; y++) {
    for (var x = cx - Feeding.reach; x <= cx + Feeding.reach; x++) {
      if (x < 0 || y < 0 || x >= size || y >= size) continue;
      forest.tree[y * size + x] = null;
      forest.dead[y * size + x] = 0;
    }
  }
}

/// Makes the tribe of [w] [count] grown people, the first of it kept.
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

/// The tribe of [w], [count] strong, knowing dwellings and the fence, at
/// home in a settlement (the fence known where it [knows]) at its camp holding its land, under roofs enough,
/// long at the camp; the settlement.
Settlement _fencing(
  World w, {
  int count = 20,
  bool roofs = true,
  bool knows = true,
}) {
  final t = w.people.tribe!;
  _people(w, count);
  _stand(w);
  t.knowledge.add(Known(Knowing.shelter, year: w.year!));
  if (knows) t.knowledge.add(Known(Knowing.fence, year: w.year!));
  t.atCamp = People.shelterStay;
  if (roofs) {
    for (var k = 0; k * People.hutPeople < count; k++) {
      w.people.dwellings.add(
        Dwelling(
          cell: t.camp,
          tribe: t.id,
          frame: Frame.poles,
          done: 1,
          builtYear: w.year!,
        ),
      );
    }
  }
  final s = Settlement(
    cell: t.camp,
    tribe: t.id,
    name: t.name,
    founded: w.year!,
    lived: w.year!,
  );
  w.people.settlements.add(s);
  w.people.year(w, w.year!);
  _stand(w);
  t.atCamp = People.shelterStay;
  return s;
}

/// [steps] steps of [w]'s people, the tribe kept at its camp.
void _steps(World w, int steps, [void Function()? each]) {
  final t = w.people.tribe!;
  for (var k = 0; k < steps; k++) {
    t
      ..moving = false
      ..route.clear()
      ..moveRest = 1e9;
    w.people.step(w);
    each?.call();
  }
}

/// The cells of [w]'s land closed to the animals.
Set<int> _closed(World w) => {
  for (var i = 0; i < w.nature.pasture.closed.length; i++)
    if (w.nature.pasture.closed[i]) i,
};

void main() {
  test('a tribe that loses one to an animal by its camp learns to fence', () {
    final w = _arrived();
    final t = w.people.tribe!;
    expect(t.knowsFence, isFalse);
    final notes = _lose(w);
    expect(t.knowsFence, isTrue);
    final told = [
      for (final n in notes)
        if (n.event == ChronicleEvent.learnedFence) n,
    ];
    expect(told, hasLength(1));
    expect(told.single.args['species'], 'wolf');
  });

  test('a loss farther than the reach of the camp teaches nothing', () {
    final w = _arrived();
    _lose(w, dx: People.fenceReach + 1);
    expect(w.people.tribe!.knowsFence, isFalse);
  });

  test('a loss at the reach of the camp teaches the fence', () {
    final w = _arrived();
    _lose(w, dx: People.fenceReach);
    expect(w.people.tribe!.knowsFence, isTrue);
  });

  test('a loss beaten off teaches nothing', () {
    final w = _arrived();
    _lose(w, beaten: true);
    expect(w.people.tribe!.knowsFence, isFalse);
  });

  test('with no wood by the camp no fence is learnt', () {
    final w = _arrived();
    _clearWood(w);
    _lose(w);
    expect(w.people.tribe!.knowsFence, isFalse);
  });

  test('the fence is known by name after reading back', () {
    final w = _arrived();
    _lose(w);
    expect(_read(w).people.tribe!.knowsFence, isTrue);
  });

  test('learning the fence draws nothing from the random', () {
    final near = _arrived(), far = _arrived();
    _lose(near);
    _lose(far, dx: People.fenceReach + 1);
    expect(near.people.tribe!.knowsFence, isTrue);
    expect(far.people.tribe!.knowsFence, isFalse);
    expect(near.people.random.state, far.people.random.state);
  });

  test('a knowing tribe at its settlement carries poles for its fence', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w);
    expect(s.land, isNotEmpty);
    final size = w.land.size;
    final wood = Building.woodNear(w.people.mapOf(w), w.nature.forest, t.camp);
    expect(wood, isNotNull);
    final b = w.people.buildingOf(w, t);
    final p = t.people.firstWhere((q) => !q.child);
    final dwellings = w.people.dwellings.length;
    expect(b.send(p, w.people.random), isTrue);
    expect(p.task, Task.build);
    expect(p.ty.floor() * size + p.tx.floor(), wood);
    expect(w.people.dwellings, hasLength(dwellings), reason: 'roofs enough');
    _put(p, wood! % size + 0.5, wood ~/ size + 0.5);
    expect(b.arrive(p, w.people.random), isTrue);
    expect(s.fenceWork, 1);
    expect(p.ty.floor() * size + p.tx.floor(), t.camp, reason: 'home');
  });

  test('dwellings are built before the fence', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w, roofs: false);
    t.hides = 20;
    final size = w.land.size;
    final b = w.people.buildingOf(w, t);
    final p = t.people.firstWhere((q) => !q.child);
    expect(b.send(p, w.people.random), isTrue);
    final d = w.people.dwellingsAt(t.camp).single;
    final wood = p.ty.floor() * size + p.tx.floor();
    _put(p, wood % size + 0.5, wood ~/ size + 0.5);
    expect(b.arrive(p, w.people.random), isTrue);
    expect(d.done, greaterThan(0));
    expect(s.fenceWork, 0, reason: 'poles went to a roof first');
  });

  test('a fence wants no more hands than works left', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w);
    s.fenceWork = People.fenceNeed(s, w.land.size) - 1.0;
    final b = w.people.buildingOf(w, t);
    final grown = t.people.where((q) => !q.child).toList();
    expect(b.send(grown[0], w.people.random), isTrue);
    expect(grown[0].task, Task.build);
    expect(b.send(grown[1], w.people.random), isFalse, reason: 'one left');
    expect(grown[1].task, Task.rest);
  });

  test('a fence wanting no more poles sends no one', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w);
    s.fenceWork = People.fenceNeed(s, w.land.size).toDouble();
    final p = t.people.firstWhere((q) => !q.child);
    expect(w.people.buildingOf(w, t).send(p, w.people.random), isFalse);
  });

  test('a tribe not knowing the fence carries no poles for it', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w, knows: false);
    final p = t.people.firstWhere((q) => !q.child);
    expect(w.people.buildingOf(w, t).send(p, w.people.random), isFalse);
    expect(s.fenceWork, 0);
  });

  test('a fence carried whole closes the land of the settlement', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w);
    final size = w.land.size;
    expect(_closed(w), isEmpty);
    s.fenceWork = People.fenceNeed(s, size).toDouble();
    _steps(w, 1);
    expect(_closed(w), s.land.toSet());
    expect(s.fenced.toSet(), s.land.toSet());
    expect(w.nature.pasture.closed[t.camp], isFalse);
  });

  test('a fence short of its poles closes nothing', () {
    final w = _arrived();
    final s = _fencing(w);
    s.fenceWork = People.fenceNeed(s, w.land.size) - 1;
    final work = s.fenceWork;
    final wood = w.nature.forest;
    // No more poles come: the wood is gone.
    _clearWood(w);
    expect(Building.woodNear(w.people.mapOf(w), wood, s.cell), isNull);
    _steps(w, 1);
    expect(s.fenceWork, work);
    expect(_closed(w), isEmpty);
    expect(s.fenced, isEmpty);
  });

  test('the fence wants poles for each cell of its edge', () {
    final w = _arrived();
    final s = _fencing(w);
    final size = w.land.size;
    final ring = {s.cell, ...s.land};
    final edge = s.land.where((i) {
      final x = i % size, y = i ~/ size;
      return [
        if (x > 0) i - 1 else -1,
        if (x < size - 1) i + 1 else -1,
        if (y > 0) i - size else -1,
        if (y < size - 1) i + size else -1,
      ].any((j) => j < 0 || !ring.contains(j));
    }).length;
    expect(People.fenceNeed(s, size), People.fenceTrips * edge);
  });

  test('land grown after the fence stands open until its poles are '
      'carried', () {
    final w = _arrived();
    final s = _fencing(w, count: 10);
    final size = w.land.size;
    s.fenceWork = People.fenceNeed(s, size).toDouble();
    _steps(w, 1);
    final first = s.land.toSet();
    expect(_closed(w), first);
    _people(w, 45);
    w.people.year(w, w.year!);
    expect(s.land.length, greaterThan(first.length));
    _clearWood(w);
    _steps(w, 1);
    expect(_closed(w), first, reason: 'the new land waits for its poles');
    s.fenceWork = People.fenceNeed(s, size).toDouble();
    _steps(w, 1);
    expect(_closed(w), s.land.toSet());
  });

  test('land grown past a standing fence wants poles for its own edge, '
      'even where the edge keeps its length', () {
    // The ring of eight round a camp at (10, 10) and one cell more above:
    // the cell under it goes inside, the new one comes to the edge, and
    // the edge has eight cells as before.
    const size = 64;
    int at(int x, int y) => y * size + x;
    final ring = [
      for (var y = 9; y <= 11; y++)
        for (var x = 9; x <= 11; x++)
          if (x != 10 || y != 10) at(x, y),
    ];
    final s = Settlement(
      cell: at(10, 10),
      tribe: 0,
      name: 'a',
      founded: 0,
      lived: 0,
      land: [...ring, at(10, 8)],
      fenced: ring,
    );
    expect(People.fenceNeed(s, size), People.fenceTrips);
    // A hole filled in the fenced land has no edge: it wants none.
    final round = [
      for (var y = 29; y <= 31; y++)
        for (var x = 29; x <= 31; x++)
          if (x != 30 || y != 30) at(x, y),
    ];
    final hole = Settlement(
      cell: at(10, 10),
      tribe: 0,
      name: 'b',
      founded: 0,
      lived: 0,
      land: [...ring, ...round, at(30, 30)],
      fenced: [...ring, ...round],
    );
    expect(People.fenceNeed(hole, size), 0);
  });

  test('a fence closed spends the poles carried for it', () {
    final w = _arrived();
    final s = _fencing(w);
    s.fenceWork = People.fenceNeed(s, w.land.size).toDouble();
    _steps(w, 1);
    expect(_closed(w), s.land.toSet());
    expect(s.fenceWork, 0);
    expect(People.fenceNeed(s, w.land.size), 0);
  });

  test('a settlement given back opens its fence', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w);
    s.fenceWork = People.fenceNeed(s, w.land.size).toDouble();
    _steps(w, 1);
    final land = [...s.land];
    expect(_closed(w), land.toSet());
    t.camp = land.first;
    s.lived = w.year! - People.abandonYears;
    w.people.year(w, w.year!);
    expect(w.people.settlements, isEmpty);
    expect(_closed(w), isEmpty);
  });

  test('with the wood gone the fence waits', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w);
    final b = w.people.buildingOf(w, t);
    final p = t.people.firstWhere((q) => !q.child);
    expect(b.send(p, w.people.random), isTrue);
    // The wood burnt while they went for it.
    _clearWood(w);
    final size = w.land.size;
    final at = p.ty.floor() * size + p.tx.floor();
    _put(p, at % size + 0.5, at ~/ size + 0.5);
    b.arrive(p, w.people.random);
    expect(s.fenceWork, 0);
    final q = t.people.where((q) => !q.child).elementAt(1);
    expect(b.send(q, w.people.random), isFalse);
    _steps(w, Nature.stepsPerYear ~/ 4);
    expect(s.fenceWork, 0);
    expect(_closed(w), isEmpty);
  });

  test('a fence half carried reads back and goes on the same', () {
    final w = _arrived();
    final s = _fencing(w);
    _steps(w, 20);
    s.fenceWork = 3;
    final r = _read(w);
    final rs = r.people.settlementAt(s.cell)!;
    expect(rs.fenceWork, 3);
    _steps(w, 30);
    _steps(r, 30);
    expect(rs.fenceWork, s.fenceWork);
    expect(rs.fenced, s.fenced);
    final a = w.people.tribe!.people, b = r.people.tribe!.people;
    expect([for (final q in b) (q.x, q.y)], [for (final q in a) (q.x, q.y)]);
  });

  test('a fence carried reads back closed', () {
    final w = _arrived();
    final s = _fencing(w);
    s.fenceWork = People.fenceNeed(s, w.land.size).toDouble();
    _steps(w, 1);
    final r = _read(w);
    expect(r.people.settlementAt(s.cell)!.fenced, s.fenced);
    expect(_closed(r), _closed(w));
  });

  test('a world written before fences reads its settlements unfenced', () {
    final s = Settlement.fromJson({
      'cell': 3,
      'tribe': 1,
      'name': 'Аба',
      'founded': 10,
      'lived': 12,
      'land': [4, 5],
    });
    expect(s.fenceWork, 0);
    expect(s.fenced, isEmpty);
    expect(s.toJson().keys, isNot(contains('fenceWork')));
    expect(s.toJson().keys, isNot(contains('fenced')));
  });

  group('a fence keeps the hunters off', () {
    /// [w], the fence of its settlement [s] carried whole or not
    /// ([built]), its tribe one grown person held at [cell] for two years
    /// beside a leopard held 0.8 cells east; how many times it went at
    /// them.
    int attacks(
      World w,
      Settlement s,
      int Function(Settlement) cell, {
      bool built = true,
    }) {
      final t = w.people.tribe!;
      final size = w.land.size;
      if (built) {
        s.fenceWork = People.fenceNeed(s, size).toDouble();
        _steps(w, 1);
        expect(s.fenced, isNotEmpty);
      }
      _people(w, 1);
      final q = t.people.single;
      final at = cell(s);
      final x = at % size + 0.5, y = at ~/ size + 0.5;
      final leopard = _animal(w, Species.leopard, x + 0.8, y);
      final wild = w.nature.wildlife;
      final before = w.people.hunts.attacks;
      for (var k = 0; k < 2 * Nature.stepsPerYear; k++) {
        _put(q, x, y);
        leopard
          ..x = x + 0.8
          ..y = y
          ..px = x + 0.8
          ..py = y
          ..tx = x + 0.8
          ..ty = y
          ..rest = 100
          ..hidden = false
          ..leaving = false
          ..scared = 0;
        wild.remove({
          for (final a in wild.all)
            if (a.species.hunter && !identical(a, leopard)) a,
        });
        w.people.wary.clear();
        _steps(w, 1);
        if (t.people.isEmpty) break;
      }
      return w.people.hunts.attacks - before;
    }

    test('no hunter goes at a person inside a fence', () {
      final w = _arrived();
      final s = _fencing(w);
      expect(attacks(w, s, (s) => s.land.first), 0);
    });

    test('the attacks a fence turns away are counted', () {
      // About as many as the hunter makes at a person standing outside:
      // the measure of what the fence does, where no one inside dies.
      final w = _arrived();
      final s = _fencing(w);
      expect(attacks(w, s, (s) => s.land.first), 0);
      expect(w.people.hunts.turnedAway, greaterThan(1));
      final open = _arrived();
      final o = _fencing(open);
      o.fenceWork = People.fenceNeed(o, open.land.size) - 1.0;
      expect(attacks(open, o, (s) => s.land.first, built: false), isNonZero);
      expect(open.people.hunts.turnedAway, 0);
    });

    test('the hearth of a fenced settlement is inside', () {
      final w = _arrived();
      final s = _fencing(w);
      expect(attacks(w, s, (s) => s.cell), 0);
    });

    test('an unfinished fence shelters no one', () {
      final w = _arrived();
      final s = _fencing(w);
      s.fenceWork = People.fenceNeed(s, w.land.size) - 1.0;
      expect(attacks(w, s, (s) => s.land.first, built: false), greaterThan(0));
      expect(s.fenced, isEmpty);
    });

    test('outside the fence the hunter goes at them as before', () {
      final w = _arrived();
      final s = _fencing(w);
      final size = w.land.size;
      final ring = {s.cell, ...s.land};
      int outside(Settlement s) {
        for (final i in s.land) {
          for (final j in [i - 1, i + 1, i - size, i + size]) {
            if (!ring.contains(j) && w.people.mapOf(w).walk[j]) return j;
          }
        }
        throw StateError('no open cell beside the land');
      }

      expect(attacks(w, s, outside), greaterThan(0));
    });
  });

  test('a death inside a fence is counted inside', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final s = _fencing(w);
    s.fenceWork = People.fenceNeed(s, w.land.size).toDouble();
    _steps(w, 1);
    final size = w.land.size;
    final q = t.people.firstWhere((p) => !p.child);
    for (final (cell, inside) in [(s.land.first, 1), (s.cell, 2)]) {
      final x = cell % size + 0.5, y = cell ~/ size + 0.5;
      _put(q, x, y);
      w.people.attack(w, q, _animal(w, Species.wolf, x, y), beaten: true);
      final p = t.people.firstWhere((p) => !p.child);
      _put(p, x, y);
      w.people.attack(w, p, _animal(w, Species.wolf, x, y), beaten: false);
      expect(w.people.hunts.killedInside, inside, reason: 'cell $cell');
    }
  });
}
