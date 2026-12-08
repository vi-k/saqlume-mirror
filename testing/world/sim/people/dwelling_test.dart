import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/people/building.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/walking.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The world of seed 1 of the broadleaf at the tick its people came, the
/// tribe standing at its camp, well and fed, knowing dwellings, a season
/// there and with [hides] hides, unless not [knows]; no wood within [Feeding.reach] steps of
/// the camp but the tree [tree] steps off, where [tree] is given.
World _ready({int hides = 20, int? tree = 3, bool knows = true}) {
  final w = World.create(StartConditions.of(Preset.broadleaf), 1);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  final t = w.people.tribe!
    ..hides = hides
    ..atCamp = People.shelterStay;
  if (knows) t.knowledge.add(Known(Knowing.shelter, year: w.year!));
  _stand(w);
  final ways = w.people.mapOf(w).waysTo(t.camp);
  final forest = w.nature.forest;
  for (var i = 0; i < ways.length; i++) {
    if (ways[i] > Feeding.reach + 1) continue;
    forest
      ..tree[i] = null
      ..age[i] = 0
      ..dead[i] = 0;
  }
  if (tree != null) {
    final at = _wood(w);
    forest
      ..tree[at] = Tree.birch
      ..age[at] = 10;
  }
  return w;
}

/// The cell of [w] three steps from the camp, walked on, where the tree
/// of [_ready] stands.
int _wood(World w) {
  final m = w.people.mapOf(w);
  final ways = m.waysTo(w.people.tribe!.camp);
  return [
    for (var i = 0; i < ways.length; i++)
      if (ways[i] == 3 && m.walk[i]) i,
  ].first;
}

/// The tribe of [w] at its camp, none moving, all well and fed, resting.
void _stand(World w) {
  final t = w.people.tribe!
    ..moving = false
    ..route.clear()
    ..moveRest = 1e9;
  for (final q in t.people) {
    _at(q, t.camp, w.land.size);
    q
      ..rest = 100
      ..hunger = 0
      ..thirst = 0
      ..task = Task.rest;
  }
}

/// Puts [p] in the middle of [cell], their goal there.
void _at(Person p, int cell, int size) {
  final x = cell % size + 0.5, y = cell ~/ size + 0.5;
  p
    ..x = x
    ..y = y
    ..px = x
    ..py = y
    ..tx = x
    ..ty = y;
}

/// The first grown one of the tribe of [w].
Person _grown(World w) => w.people.tribe!.people.firstWhere((p) => !p.child);

/// The tribe of [w] made [n] grown people, all at the camp.
void _people(World w, int n) {
  final t = w.people.tribe!;
  final q = _grown(w);
  t.people
    ..clear()
    ..addAll([
      for (var k = 0; k < n; k++)
        Person(
          id: w.people.nextId++,
          name: 'Ая$k',
          female: k.isEven,
          age: 25,
          life: 60,
          x: q.x,
          y: q.y,
        ),
    ]);
  _stand(w);
}

/// A dwelling of the tribe of [w] at its camp, [frame] and [done].
Dwelling _dwelling(World w, {Frame frame = Frame.poles, double done = 1}) {
  final t = w.people.tribe!;
  final d = Dwelling(
    cell: t.camp,
    tribe: t.id,
    frame: frame,
    done: done,
    builtYear: w.year!,
  );
  w.people.dwellings.add(d);
  return d;
}

/// [w] read back from its JSON, as from disk.
World _read(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

void main() {
  group('none is sent to build', () {
    final cases = <String, void Function(World w, Person p)>{
      'a child': (w, p) => p.age = 5,
      'the hungry': (w, p) => p.hunger = 1e9,
      // Made so by [_ready].
      'a tribe that does not know dwellings': (w, p) {},
      'a tribe moving': (w, p) => w.people.tribe!.moving = true,
      'a tribe at a stage': (w, p) => w.people.tribe!.route.add(0),
      'a tribe new at the camp': (w, p) =>
          w.people.tribe!.atCamp = People.shelterStay - 0.1,
      'a tribe all under roofs': (w, p) {
        final t = w.people.tribe!;
        for (var k = 0; k * People.hutPeople < t.people.length; k++) {
          _dwelling(w);
        }
      },
      'a tribe short of hides': (w, p) =>
          w.people.tribe!.hides = People.hutHides - 1,
    };
    for (final MapEntry(key: name, value: make) in cases.entries) {
      test(name, () {
        final w = _ready(knows: name != 'a tribe that does not know dwellings');
        final t = w.people.tribe!;
        final p = _grown(w);
        make(w, p);
        final before = w.people.random.state;
        expect(w.people.buildingOf(w, t).send(p, w.people.random), isFalse);
        expect(p.task, Task.rest);
        expect(w.people.random.state, before, reason: 'nothing drawn');
        if (name != 'a tribe all under roofs') {
          expect(w.people.dwellings, isEmpty);
        }
      });
    }
  });

  test('a builder goes for poles to the tree near the camp', () {
    final w = _ready();
    final t = w.people.tribe!;
    final size = w.land.size;
    final b = w.people.buildingOf(w, t);
    expect(
      Building.woodNear(w.people.mapOf(w), w.nature.forest, t.camp),
      _wood(w),
    );
    final p = _grown(w);
    expect(b.send(p, w.people.random), isTrue);
    expect(p.task, Task.build);
    expect(cellAt(p.tx, p.ty, size), _wood(w));
    expect(w.people.dwellings, hasLength(1));
    final d = w.people.dwellings.single;
    expect(d.cell, t.camp);
    expect(d.tribe, t.id);
    expect(d.frame, Frame.poles);
    expect(d.done, 0);
    expect(d.builtYear, w.year);
    expect(d.leftYear, isNull);
    expect(t.hides, 20 - People.hutHides);

    final q = t.people.where((q) => !q.child).elementAt(1);
    expect(b.send(q, w.people.random), isTrue);
    expect(w.people.dwellings, hasLength(1), reason: 'the same hut');
    expect(t.hides, 20 - People.hutHides, reason: 'paid once');
  });

  test('a tree on the camp itself is no wood to walk to for poles', () {
    final w = _ready(tree: null);
    final t = w.people.tribe!;
    final forest = w.nature.forest
      ..tree[t.camp] = Tree.birch
      ..age[t.camp] = 10;
    final m = w.people.mapOf(w);
    expect(Building.woodNear(m, forest, t.camp), isNull);
    final p = _grown(w);
    expect(w.people.buildingOf(w, t).send(p, w.people.random), isTrue);
    expect(w.people.dwellings.single.frame, Frame.bones);
  });

  test('poles brought home raise the hut, the fed going on for more', () {
    final w = _ready();
    final t = w.people.tribe!;
    final size = w.land.size;
    final b = w.people.buildingOf(w, t);
    final p = _grown(w);
    expect(b.send(p, w.people.random), isTrue);
    final d = w.people.dwellings.single;
    for (var k = 0; k < People.hutTrips; k++) {
      expect(d.standing, isFalse);
      _at(p, _wood(w), size);
      expect(b.arrive(p, w.people.random), isTrue);
      expect(d.done, closeTo((k + 1) / People.hutTrips, 1e-9));
      expect(p.task, Task.build);
      expect(cellAt(p.tx, p.ty, size), t.camp, reason: 'home with the poles');
      _at(p, t.camp, size);
      final on = b.arrive(p, w.people.random);
      if (k < People.hutTrips - 1) {
        expect(on, isTrue, reason: 'fed, back to the wood');
        expect(p.task, Task.build);
        expect(cellAt(p.tx, p.ty, size), _wood(w));
      }
    }
    expect(d.standing, isTrue);
    expect(d.done, 1);
  });

  test('a builder grown hungry on the way goes for food near by', () {
    final w = _ready();
    final t = w.people.tribe!;
    final b = w.people.buildingOf(w, t);
    final food = b.food!;
    final p = _grown(w);
    expect(b.send(p, w.people.random), isTrue);
    p.hunger = Feeding.hungry - 0.001;
    food.after(0.01);
    expect(food.isHungry(p), isTrue);
    expect(p.task, Task.gather, reason: 'the poles wait');
  });

  test('a hungry builder home with the poles rests', () {
    final w = _ready();
    final t = w.people.tribe!;
    final size = w.land.size;
    final b = w.people.buildingOf(w, t);
    final p = _grown(w);
    expect(b.send(p, w.people.random), isTrue);
    _at(p, _wood(w), size);
    expect(b.arrive(p, w.people.random), isTrue);
    _at(p, t.camp, size);
    p.hunger = 1e9;
    expect(b.arrive(p, w.people.random), isFalse);
  });

  test('with no wood near, the dwelling is of bone and built at the camp', () {
    final w = _ready(tree: null);
    final t = w.people.tribe!;
    final b = w.people.buildingOf(w, t);
    expect(
      Building.woodNear(w.people.mapOf(w), w.nature.forest, t.camp),
      isNull,
    );
    final p = _grown(w);
    final x = p.x, y = p.y;
    expect(b.send(p, w.people.random), isTrue);
    final d = w.people.dwellings.single;
    expect(d.frame, Frame.bones);
    expect(t.hides, 20 - People.boneHides);
    for (var k = 0; k < People.boneTrips; k++) {
      expect(p.task, Task.build);
      expect(p.rest, People.boneWork);
      expect((p.tx, p.ty), (x, y), reason: 'stays at the camp');
      final on = b.worked(p, w.people.random);
      expect(d.done, closeTo((k + 1) / People.boneTrips, 1e-9));
      if (k < People.boneTrips - 1) expect(on, isTrue, reason: 'fed, works on');
    }
    expect(d.standing, isTrue);
    p.hunger = 1e9;
    expect(b.worked(p, w.people.random), isFalse, reason: 'hungry, rests');
  });

  test('a builder come to the camp counts no work by coming', () {
    final w = _ready(tree: null);
    final t = w.people.tribe!;
    final b = w.people.buildingOf(w, t);
    final d = _dwelling(w, frame: Frame.bones, done: 0);
    final p = _grown(w)..task = Task.build;
    expect(b.arrive(p, w.people.random), isTrue);
    expect(d.done, 0, reason: 'no work by coming');
    expect(p.task, Task.build);
    expect(p.rest, People.boneWork, reason: 'fed, set to the work');
  });

  /// Steps [p] of the tribe of [w], set to the work at the camp by
  /// [Building.send], through [walkPeople] until the work is over: the
  /// done of [d] stays while they work and grows on the step it ends.
  void workThrough(World w, Person p, Dwelling d) {
    final t = w.people.tribe!;
    final b = w.people.buildingOf(w, t);
    final r = WorldRandom(3);
    final before = d.done;
    for (var k = 0; k < 1000 && p.rest > 0; k++) {
      expect(d.done, before, reason: 'not before the work is over');
      final last = p.rest <= Nature.stepSeconds;
      walkPeople(
        t,
        w.people.mapOf(w),
        Nature.stepSeconds,
        r,
        food: b.food,
        building: b,
      );
      if (last) {
        expect(
          d.done,
          closeTo(before + 1 / People.boneTrips, 1e-9),
          reason: 'on the step the work is over',
        );
        return;
      }
    }
    fail('the work never ended');
  }

  test('the work at the camp is counted when it is over', () {
    final w = _ready(tree: null);
    final t = w.people.tribe!;
    final p = _grown(w);
    expect(w.people.buildingOf(w, t).send(p, w.people.random), isTrue);
    workThrough(w, p, w.people.dwellings.single);
  });

  test('a builder read back mid-work finishes the work', () {
    final w = _ready(tree: null);
    final t = w.people.tribe!;
    final p = _grown(w);
    expect(w.people.buildingOf(w, t).send(p, w.people.random), isTrue);
    final back = _read(w);
    final q = back.people.tribe!.people.firstWhere((q) => q.id == p.id);
    expect(q.task, Task.build);
    expect(q.rest, People.boneWork);
    workThrough(back, q, back.people.dwellings.single);
  });

  test('a builder whose dwelling is gone counts no work', () {
    final w = _ready(tree: null);
    final t = w.people.tribe!;
    final b = w.people.buildingOf(w, t);
    final p = _grown(w);
    expect(b.send(p, w.people.random), isTrue);
    w.people.dwellings.clear();
    t.hides = 0;
    expect(b.worked(p, w.people.random), isFalse, reason: 'nothing to build');
    expect(w.people.dwellings, isEmpty);
  });

  test('a hut whose wood burnt is finished in bone if hides allow', () {
    for (final enough in [true, false]) {
      final w = _ready(hides: People.hutHides);
      final t = w.people.tribe!;
      final b = w.people.buildingOf(w, t);
      final p = _grown(w);
      expect(b.send(p, w.people.random), isTrue);
      expect(t.hides, 0);
      final wood = _wood(w);
      w.nature.forest
        ..tree[wood] = null
        ..age[wood] = 0;
      if (enough) t.hides = People.boneHides - People.hutHides;
      _stand(w);
      final d = w.people.dwellings.single;
      expect(b.send(p, w.people.random), enough);
      expect(d.frame, enough ? Frame.bones : Frame.poles);
      expect(t.hides, 0);
      if (enough) expect(p.rest, People.boneWork);
    }
  });

  group('hands', () {
    /// The first two grown ones of the tribe of [w].
    (Person, Person) two(World w) {
      final grown = w.people.tribe!.people.where((q) => !q.child).toList();
      return (grown[0], grown[1]);
    }

    /// [p] at work at the camp of [w], as [Building.send] sets them.
    void atWork(World w, Person p) {
      _at(p, w.people.tribe!.camp, w.land.size);
      p
        ..task = Task.build
        ..rest = People.boneWork;
    }

    test('no more builders go for poles than loads are left', () {
      final w = _ready();
      final t = w.people.tribe!;
      final b = w.people.buildingOf(w, t);
      final d = _dwelling(w, done: 0.5);
      final (p, q) = two(w);
      expect(b.send(p, w.people.random), isTrue);
      expect(cellAt(p.tx, p.ty, w.land.size), _wood(w));
      final before = w.people.random.state;
      expect(b.send(q, w.people.random), isFalse, reason: 'one load left');
      expect(q.task, Task.rest);
      expect(w.people.random.state, before, reason: 'nothing drawn');
      expect(d.done, 0.5);
    });

    test('a carrier home with poles is no hand for the hut', () {
      final w = _ready();
      final t = w.people.tribe!;
      final size = w.land.size;
      final b = w.people.buildingOf(w, t);
      _dwelling(w, done: 0.5);
      final (p, q) = two(w);
      _at(p, _wood(w), size);
      p
        ..task = Task.build
        ..tx = t.camp % size + 0.5
        ..ty = t.camp ~/ size + 0.5;
      expect(b.send(q, w.people.random), isTrue);
      expect(cellAt(q.tx, q.ty, size), _wood(w));
    });

    test('no more work at the camp than is left', () {
      final w = _ready(tree: null);
      final t = w.people.tribe!;
      final b = w.people.buildingOf(w, t);
      _dwelling(w, frame: Frame.bones, done: 2 / 3);
      final (p, q) = two(w);
      atWork(w, p);
      expect(b.send(q, w.people.random), isFalse, reason: 'one work left');
      expect(q.task, Task.rest);
    });

    test("the walls of a house of stone want only the walls' hands", () {
      final w = _ready();
      final t = w.people.tribe!;
      final b = w.people.buildingOf(w, t);
      const all = People.stoneTrips + People.stoneRoofTrips;
      final d = Dwelling(
        cell: t.camp,
        tribe: t.id,
        frame: Frame.stone,
        done: (People.stoneTrips - 1) / all,
        builtYear: w.year!,
        poleRoof: true,
      );
      w.people.dwellings.add(d);
      final (p, q) = two(w);
      atWork(w, p);
      expect(b.send(q, w.people.random), isFalse, reason: 'one wall work');
      expect(q.task, Task.rest);
    });
  });

  group('called from the field', () {
    /// The first grown one of the tribe of [w] out gathering and fed,
    /// come to a cell [ways] steps from the camp, the one of those nearest
    /// the tree of [_ready] where it stands.
    Person gatherer(World w, {int ways = 2}) {
      final t = w.people.tribe!;
      final size = w.land.size;
      final m = w.people.mapOf(w);
      final from = m.waysTo(t.camp);
      final wood = _wood(w);
      double off(int i) => math.sqrt(
        math.pow(i % size - wood % size, 2) +
            math.pow(i ~/ size - wood ~/ size, 2),
      );
      final cells = [
        for (var i = 0; i < from.length; i++)
          if (from[i] == ways && m.walk[i]) i,
      ]..sort((a, b) => off(a).compareTo(off(b)));
      final p = _grown(w);
      _at(p, cells.first, size);
      return p
        ..task = Task.gather
        ..rest = 0
        ..hunger = 0;
    }

    test('a fed gatherer goes for poles', () {
      final w = _ready();
      final t = w.people.tribe!;
      final p = gatherer(w);
      expect(
        w.people.buildingOf(w, t).sendFromField(p, w.people.random),
        isTrue,
      );
      expect(p.task, Task.build);
      expect(cellAt(p.tx, p.ty, w.land.size), _wood(w));
      expect(w.people.dwellings.single.frame, Frame.poles);
      expect(t.hides, 20 - People.hutHides);
    });

    test('with no wood near, a fed gatherer goes home to work', () {
      final w = _ready(tree: null);
      final t = w.people.tribe!;
      final size = w.land.size;
      final b = w.people.buildingOf(w, t);
      final p = gatherer(w, ways: 1);
      expect(b.sendFromField(p, w.people.random), isTrue);
      expect(p.task, Task.build);
      expect(cellAt(p.tx, p.ty, size), t.camp);
      final d = w.people.dwellings.single;
      expect(d.frame, Frame.bones);
      _at(p, t.camp, size);
      p.task = Task.build;
      expect(b.arrive(p, w.people.random), isTrue);
      expect(p.rest, People.boneWork, reason: 'at the work');
      expect(d.done, 0);
      expect(b.worked(p, w.people.random), isTrue);
      expect(d.done, closeTo(1 / People.boneTrips, 1e-9));
    });

    final refused = <String, (World, Person) Function()>{
      'a child': () {
        final w = _ready();
        return (w, gatherer(w)..age = 5);
      },
      'the hungry': () {
        final w = _ready();
        return (w, gatherer(w)..hunger = 1e9);
      },
      'a tribe that does not know dwellings': () {
        final w = _ready(knows: false);
        return (w, gatherer(w));
      },
      'a tribe moving': () {
        final w = _ready();
        w.people.tribe!.moving = true;
        return (w, gatherer(w));
      },
      'a tribe at a stage': () {
        final w = _ready();
        w.people.tribe!.route.add(0);
        return (w, gatherer(w));
      },
      'a tribe new at the camp': () {
        final w = _ready();
        w.people.tribe!.atCamp = People.shelterStay - 0.1;
        return (w, gatherer(w));
      },
      'a tribe all under roofs': () {
        final w = _ready();
        final t = w.people.tribe!;
        for (var k = 0; k * People.hutPeople < t.people.length; k++) {
          _dwelling(w);
        }
        return (w, gatherer(w));
      },
      'a tribe short of hides': () {
        final w = _ready();
        w.people.tribe!.hides = People.hutHides - 1;
        return (w, gatherer(w));
      },
      'the hands full': () {
        final w = _ready();
        final t = w.people.tribe!;
        final size = w.land.size;
        _dwelling(w, done: 0.5);
        final p = gatherer(w);
        final q = t.people.where((q) => !q.child).elementAt(1);
        q
          ..task = Task.build
          ..tx = _wood(w) % size + 0.5
          ..ty = _wood(w) ~/ size + 0.5;
        return (w, p);
      },
      'a hunter': () {
        final w = _ready();
        return (w, gatherer(w)..task = Task.hunt);
      },
      'one who would hunger before the wood': () {
        final w = _ready();
        return (w, gatherer(w)..hunger = Feeding.hungry - 0.5);
      },
      'one who would hunger before the work at the camp is done': () {
        final w = _ready(tree: null);
        return (w, gatherer(w, ways: 1)..hunger = Feeding.hungry - 1);
      },
    };
    for (final MapEntry(key: name, value: make) in refused.entries) {
      test('none called: $name', () {
        final (w, p) = make();
        final t = w.people.tribe!;
        final task = p.task, tx = p.tx, ty = p.ty;
        final before = w.people.random.state;
        expect(
          w.people.buildingOf(w, t).sendFromField(p, w.people.random),
          isFalse,
        );
        expect(p.task, task);
        expect((p.tx, p.ty), (tx, ty));
        expect(w.people.random.state, before, reason: 'nothing drawn');
      });
    }

    test('none called who would hunger walking the axes, not straight', () {
      final w = _ready(tree: null);
      final t = w.people.tribe!;
      final size = w.land.size;
      final m = w.people.mapOf(w);
      final cell = t.camp + 2 + 2 * size;
      expect(m.walk[cell], isTrue);
      final p = _grown(w);
      _at(p, cell, size);
      // Two cells across and two down: 2.83 cells straight, 4 by the axes
      // people walk one at a time.
      final straight = math.sqrt(8) / Person.speed + People.boneWork;
      final axes = 4 / Person.speed + People.boneWork;
      p
        ..task = Task.gather
        ..rest = 0
        ..hunger = Feeding.hungry - (straight + axes) / 2;
      final before = w.people.random.state;
      expect(
        w.people.buildingOf(w, t).sendFromField(p, w.people.random),
        isFalse,
      );
      expect(p.task, Task.gather);
      expect(w.people.random.state, before);
    });

    test('a gatherer fed out there is called through walkPeople', () {
      final w = _ready();
      final t = w.people.tribe!;
      final b = w.people.buildingOf(w, t);
      final p = gatherer(w);
      walkPeople(
        t,
        w.people.mapOf(w),
        Nature.stepSeconds,
        WorldRandom(5),
        food: b.food,
        building: b,
      );
      expect(p.task, Task.build);
      expect(cellAt(p.tx, p.ty, w.land.size), _wood(w));
    });
  });

  test('five live under one roof', () {
    final w = _ready();
    _people(w, 11);
    final t = w.people.tribe!;
    _dwelling(w);
    _dwelling(w);
    expect(w.people.housed(t), closeTo(10 / 11, 1e-9));
    _dwelling(w, done: 0.5);
    expect(w.people.housed(t), closeTo(10 / 11, 1e-9), reason: 'not standing');
    w.people.dwellings.last.done = 1;
    expect(w.people.housed(t), 1);
    expect(
      w.people.buildingOf(w, t).send(_grown(w), w.people.random),
      isFalse,
      reason: 'roofs for all',
    );
  });

  test('a camp left keeps its dwellings a while, for the tribe back', () {
    final w = _ready();
    final t = w.people.tribe!;
    final size = w.land.size;
    final home = t.camp;
    final half = _dwelling(w, done: 0.5);
    final whole = _dwelling(w);
    final away = [
      for (var i = 0; i < size * size; i++)
        if (w.people.mapOf(w).walk[i] && i != home) i,
    ].first;
    t.moveCamp(away, size, w.people.random);
    w.people.step(w);
    expect(half.leftYear, w.year);
    expect(whole.leftYear, w.year);
    expect(w.people.housed(t), 0, reason: 'away from its roofs');

    t.camp = home;
    _stand(w);
    t.atCamp = People.shelterStay;
    w.people.step(w);
    expect(half.leftYear, isNull, reason: 'back in time');
    expect(whole.leftYear, isNull);
    _stand(w);
    final p = _grown(w);
    expect(w.people.buildingOf(w, t).send(p, w.people.random), isTrue);
    expect(
      w.people.dwellings,
      hasLength(2),
      reason: 'the half one is built on',
    );

    half.leftYear = w.year! - People.hutYears;
    whole.leftYear = w.year! - People.hutYears + 1;
    w.people.year(w, w.year!);
    expect(w.people.dwellings, [same(whole)], reason: 'the old one is gone');
  });

  test('the dwellings of a tribe that died are left', () {
    final w = _ready();
    final t = w.people.tribe!;
    final d = _dwelling(w);
    t.people.clear();
    w.people.step(w);
    expect(w.people.tribes, isEmpty);
    expect(d.leftYear, w.year);
    expect(w.people.dwellings, [same(d)]);
  });

  test('lava takes a dwelling at once', () {
    final w = _ready();
    final t = w.people.tribe!;
    _dwelling(w);
    w.nature.forest.lava[t.camp] = 5;
    w.people.step(w);
    expect(w.people.dwellings, isEmpty);
  });

  test('dwellings read back', () {
    final w = _ready();
    final t = w.people.tribe!;
    _dwelling(w, done: 0.25);
    _dwelling(w, frame: Frame.bones).leftYear = w.year! - 3;
    final back = _read(w).people.dwellings;
    expect(
      [for (final d in back) d.toJson()],
      [for (final d in w.people.dwellings) d.toJson()],
    );
    expect(back.first.frame, Frame.poles);
    expect(back.first.done, 0.25);
    expect(back.last.frame, Frame.bones);
    expect(back.last.leftYear, w.year! - 3);
    expect(back.last.tribe, t.id);
    final json =
        jsonDecode(jsonEncode(w.people.toJson())) as Map<String, Object?>
          ..remove('dwellings');
    expect(People.fromJson(json, 1).dwellings, isEmpty);
    expect(Dwelling.fromJson({...back.first.toJson(), 'frame': 'ice'}), isNull);
  });

  test('a world written before dwellings reads with none', () {
    final file = File('testing/world/fixtures/world-52.json.gz');
    final w = World.fromJson(
      jsonDecode(utf8.decode(gzip.decode(file.readAsBytesSync())))
          as Map<String, Object?>,
    );
    expect(w.people.dwellings, isEmpty);
    for (final t in w.people.tribes) {
      expect(t.hides, 0);
      expect(t.chill, 0);
    }
  });
  test('a roof in the cold halves illness at most, and is all in the warm', () {
    expect(People.housedCure, 0.5);
    expect(
      People.illness(child: true, cold: 0.8, housed: 0),
      People.childDeath,
    );
    expect(People.illness(child: false, cold: 1, housed: 0), People.grownDeath);
    expect(
      People.illness(child: true, cold: 1, housed: 1),
      closeTo(People.childDeath / 2, 1e-12),
    );
    expect(
      People.illness(child: false, cold: 0.4, housed: 0.5),
      closeTo(People.grownDeath * (1 - 0.5 * 0.4 * 0.5), 1e-12),
    );
    expect(People.illness(child: true, cold: 0, housed: 1), People.childDeath);
  });

  test('a burning hearth spares illness, more in the cold', () {
    expect(People.fireCure, 0.4);
    expect(People.fireWarm, 0.2);
    for (final housed in [0.0, 0.5, 1.0]) {
      expect(
        People.illness(child: true, cold: 0.6, housed: housed, lit: false),
        People.illness(child: true, cold: 0.6, housed: housed),
      );
    }
    expect(
      People.illness(child: true, cold: 1, housed: 0, lit: true),
      closeTo(People.childDeath * 0.6, 1e-12),
    );
    expect(
      People.illness(child: false, cold: 0, housed: 0, lit: true),
      closeTo(People.grownDeath * (1 - 0.4 * 0.2 / 1.2), 1e-12),
    );
    expect(
      People.illness(child: true, cold: 1, housed: 1, lit: true),
      closeTo(People.childDeath * 0.5 * 0.6, 1e-12),
      reason: 'the roof and the hearth both',
    );
  });

  test('a tribe all under roofs bears more', () {
    expect(People.housedBorn, 1.25);
    expect(People.bornShareOf(1), People.bornShare * People.housedBorn);
    expect(People.bornShareOf(0.99), People.bornShare);
    expect(People.bornShareOf(0), People.bornShare);
  });

  test('children under roofs in the tundra fall ill less', () {
    final w = World.create(StartConditions.of(Preset.tundra), 1)
      ..people = People.start(1, splits: false);
    while (w.phase != WorldPhase.life) {
      w.step();
    }
    while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
      w.step();
    }
    final t = w.people.tribe!;
    final cold = w.people.mapOf(w).cold[t.camp];
    final size = w.land.size;
    final x = t.camp % size + 0.5, y = t.camp ~/ size + 0.5;
    // Boys only, so that none is born.
    t.people
      ..clear()
      ..addAll([
        for (var k = 0; k < 400; k++)
          Person(
            id: w.people.nextId++,
            name: 'Ой$k',
            female: false,
            age: 0,
            life: 60,
            x: x,
            y: y,
          ),
      ]);
    for (var k = 0; k < 400 ~/ People.hutPeople; k++) {
      w.people.dwellings.add(
        Dwelling(
          cell: t.camp,
          tribe: t.id,
          frame: Frame.bones,
          done: 1,
          builtYear: w.year!,
        ),
      );
    }
    expect(w.people.housed(t), 1);
    final lives = w.people.lives;
    final ill0 = lives.illChildren;
    for (var k = 0; k < 10; k++) {
      w.people.year(w, w.year! + k);
    }
    final rate = 1 - People.childDeath * (1 - People.housedCure * cold);
    expect(
      (lives.illChildren - ill0) / 400,
      closeTo(1 - math.pow(rate, 10), 0.05),
    );
  });

  test('children at a burning hearth in the tundra fall ill less', () {
    final w = World.create(StartConditions.of(Preset.tundra), 1)
      ..people = People.start(1, splits: false);
    while (w.phase != WorldPhase.life) {
      w.step();
    }
    while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
      w.step();
    }
    final t = w.people.tribe!..lit = true;
    final cold = w.people.mapOf(w).cold[t.camp];
    final size = w.land.size;
    final x = t.camp % size + 0.5, y = t.camp ~/ size + 0.5;
    // Boys only, so that none is born; no roof.
    t.people
      ..clear()
      ..addAll([
        for (var k = 0; k < 400; k++)
          Person(
            id: w.people.nextId++,
            name: 'Ой$k',
            female: false,
            age: 0,
            life: 60,
            x: x,
            y: y,
          ),
      ]);
    expect(w.people.housed(t), 0);
    final lives = w.people.lives;
    final ill0 = lives.illChildren;
    for (var k = 0; k < 10; k++) {
      t.lit = true;
      w.people.year(w, w.year! + k);
    }
    final rate =
        1 -
        People.childDeath *
            (1 -
                People.fireCure *
                    (People.fireWarm + cold) /
                    (People.fireWarm + 1));
    expect(
      (lives.illChildren - ill0) / 400,
      closeTo(1 - math.pow(rate, 10), 0.03),
    );
  });
}
