import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/fire.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/food.dart';
import 'package:saqlume/world/sim/people/hearth.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/settlement.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The world of seed 1 of [preset], with fire where [fire], stepped to the
/// tick its people came on, the tribe standing at its camp.
World _arrived([Preset preset = Preset.broadleaf, bool fire = true]) {
  final w = World.create(
    StartConditions(
      preset: preset,
      ores: StartConditions.of(preset).ores,
      fire: fire,
    ),
    1,
  );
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

/// [w] read back from its JSON, as from disk.
World _read(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// No wood, living or dead, within [Feeding.reach] cells of the camp of
/// the tribe of [w], nor on it.
void _fell(World w) {
  final t = w.people.tribe!;
  final size = w.land.size, forest = w.nature.forest;
  final cx = t.camp % size, cy = t.camp ~/ size;
  const r = Feeding.reach + 1;
  for (var y = cy - r; y <= cy + r; y++) {
    for (var x = cx - r; x <= cx + r; x++) {
      if (x < 0 || y < 0 || x >= size || y >= size) continue;
      forest.burnDown(y * size + x, 3);
    }
  }
}

/// The notes of fire learnt in [notes].
List<NatureNote> _learnt(List<NatureNote> notes) => [
  for (final n in notes)
    if (n.event == ChronicleEvent.learnedFire) n,
];

/// The tribe of [w] knows stone.
void _stone(World w) =>
    w.people.tribe!.knowledge.add(Known(Knowing.stone, year: w.year!));

/// [q] stands still at ([x], [y]), well and fed.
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

/// The tribe of [w] at its camp, knowing stone and fire, its hearth
/// burning.
Tribe _lit(World w) {
  _stone(w);
  final t = w.people.tribe!..knowledge.add(Known(Knowing.fire, year: w.year!));
  _stand(w);
  t.lit = true;
  return t;
}

/// The cells within [People.fireReach] of the camp of the tribe of [w]
/// with a grown tree.
List<int> _byHearth(World w) {
  final t = w.people.tribe!;
  final size = w.land.size, forest = w.nature.forest;
  final cx = t.camp % size, cy = t.camp ~/ size;
  return [
    for (var y = cy - People.fireReach; y <= cy + People.fireReach; y++)
      for (var x = cx - People.fireReach; x <= cx + People.fireReach; x++)
        if (x >= 0 &&
            y >= 0 &&
            x < size &&
            y < size &&
            forest.adult(y * size + x))
          y * size + x,
  ];
}

/// The cells of the forest of [w] that burn.
List<int> _burning(World w) {
  final burn = w.nature.forest.burn;
  return [
    for (var i = 0; i < burn.length; i++)
      if (burn[i] > 0) i,
  ];
}

/// A grown animal of kind [s] added to the wildlife of [w] at ([x], [y]).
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

/// The tribe of [w] one grown person, held at [cell] for two years
/// beside a leopard held 0.8 cells east, the tribe knowing stone, and
/// fire where [fire], its hearth burning from the first step; how many
/// times the leopard went at them.
int _attacks(World w, int cell, {bool fire = true}) {
  final t = w.people.tribe!;
  _stone(w);
  if (fire) {
    t
      ..knowledge.add(Known(Knowing.fire, year: w.year!))
      ..lit = true;
  }
  t.people.removeRange(1, t.people.length);
  final q = t.people.single;
  final size = w.land.size;
  final x = cell % size + 0.5, y = cell ~/ size + 0.5;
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
    t
      ..moving = false
      ..route.clear()
      ..moveRest = 1e9;
    w.people.step(w);
    if (t.people.isEmpty) break;
  }
  return w.people.hunts.attacks - before;
}

/// One step east or west of the camp of the tribe of [w], toward the
/// middle of the map.
int _inward(World w) =>
    w.people.tribe!.camp % w.land.size < w.land.size ~/ 2 ? 1 : -1;

void main() {
  test('a tribe at its camp with fuel gathers the need, many or few', () {
    for (final preset in [Preset.tundra, Preset.jungle]) {
      final w = _arrived(preset);
      // Bones enough: the tundra of seed 1 has no wood by the camp.
      final t = w.people.tribe!..taken = People.fireBones;
      final cold = w.people.mapOf(w).cold[t.camp];
      expect(t.people.where((p) => !p.child).length, greaterThan(1));
      expect(w.people.fuelAt(w, t), isTrue, reason: preset.name);
      w.people.step(w);
      expect(
        t.fireTime,
        closeTo((People.fireWarm + cold) * Nature.stepSeconds, 1e-9),
        reason: preset.name,
      );
    }
    final young = _arrived(Preset.tundra);
    for (final p in young.people.tribe!.people) {
      p.age = 5;
    }
    young.people.step(young);
    expect(young.people.tribe!.fireTime, 0, reason: 'children alone');
    final bare = _arrived(Preset.tundra);
    _fell(bare);
    expect(bare.people.fuelAt(bare, bare.people.tribe!), isFalse);
    bare.people.step(bare);
    expect(bare.people.tribe!.fireTime, 0, reason: 'no fuel');
  });

  test('a tribe on the way or at a stage gathers no need', () {
    for (final onRoute in [false, true]) {
      final w = _arrived();
      final t = w.people.tribe!;
      if (onRoute) {
        t.route.add(t.camp);
      } else {
        final ways = w.people.mapOf(w).waysTo(t.camp);
        final far = [
          for (var i = 0; i < ways.length; i++)
            if (ways[i] >= 5 && ways[i] <= 10) i,
        ].first;
        t.moveCamp(far, w.land.size, w.people.random);
      }
      w.people.step(w);
      expect(t.fireTime, 0, reason: onRoute ? 'at a stage' : 'moving');
    }
  });

  test('a fire seen near is a fire within fireSeen cells of a grown one', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final size = w.land.size;
    final x = t.camp % size, y = t.camp ~/ size;
    bool at(int dx) => People.sawFire(t, size, (i) => i == y * size + x + dx);
    expect(at(People.fireSeen), isTrue);
    expect(at(People.fireSeen + 1), isFalse);
    for (final p in t.people) {
      p.age = 5;
    }
    expect(at(0), isFalse, reason: 'children do not count');
  });

  test('a fire seen gives half the need once a year, stone or none', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final size = w.land.size, forest = w.nature.forest;
    final near = [
      for (var i = 0; i < forest.tree.length; i++)
        if (forest.adult(i) &&
            (i % size - t.camp % size).abs() <= 2 &&
            (i ~/ size - t.camp ~/ size).abs() <= 2)
          i,
    ];
    expect(near, isNotEmpty);
    w.nature.fire.igniteAt(
      near.first,
      forest,
      w.nature.wildlife,
      WorldRandom(1),
      cause: FireCause.lightning,
    );
    expect(w.nature.fire.burning, isTrue);
    final before = t.fireTime;
    w.people.step(w);
    final once = t.fireTime - before;
    expect(once, greaterThanOrEqualTo(People.fireNeed / 2));
    expect(t.fireYear, w.year);
    expect(t.knowsFire, isFalse, reason: 'no stone');
    _stand(w);
    final again = t.fireTime;
    w.people.step(w);
    expect(
      t.fireTime - again,
      lessThan(People.fireNeed / 2),
      reason: 'once a year',
    );
  });

  test('fire comes once, with stone, fuel and the need', () {
    final w = _arrived();
    final t = w.people.tribe!..fireTime = People.fireNeed;
    expect(_learnt(w.people.step(w)), isEmpty, reason: 'no stone');
    expect(t.knowsFire, isFalse);
    _stand(w);
    _stone(w);
    final notes = _learnt(w.people.step(w));
    expect(notes, hasLength(1));
    expect(notes.single.args['blaze'], 'false');
    expect(t.knowsFire, isTrue);
    expect(t.knowledge.entries.where((k) => k.what == Knowing.fire), [
      isA<Known>().having((k) => k.year, 'year', w.year),
    ]);
    for (var k = 0; k < 5; k++) {
      _stand(w);
      expect(_learnt(w.people.step(w)), isEmpty);
    }
  });

  test('fire taken from a wildfire says so', () {
    final w = _arrived();
    _stone(w);
    w.people.tribe!
      ..fireTime = People.fireNeed
      ..fireYear = w.year! - 3;
    final notes = _learnt(w.people.step(w));
    expect(notes.single.args['blaze'], 'true');
  });

  test('no fire without fuel, with stone and the need', () {
    final w = _arrived();
    _stone(w);
    _fell(w);
    final t = w.people.tribe!..fireTime = People.fireNeed;
    expect(_learnt(w.people.step(w)), isEmpty);
    expect(t.knowsFire, isFalse);
  });

  test('bones are fuel where no wood stands', () {
    final w = _arrived();
    _fell(w);
    final t = w.people.tribe!..taken = People.fireBones - 1;
    expect(w.people.fuelAt(w, t), isFalse);
    t.taken = People.fireBones;
    expect(w.people.fuelAt(w, t), isTrue);
  });

  test('the hearth burns at the camp with fuel, out of it on the way', () {
    final w = _arrived();
    final t = w.people.tribe!;
    _stone(w);
    w.people.step(w);
    expect(t.lit, isFalse, reason: 'no fire known');
    t.knowledge.add(Known(Knowing.fire, year: w.year!));
    _stand(w);
    w.people.step(w);
    expect(t.lit, isTrue);
    t.route.add(t.camp);
    w.people.step(w);
    expect(t.lit, isFalse, reason: 'at a stage');
    _stand(w);
    w.people.step(w);
    expect(t.lit, isTrue);
    t.moveCamp(t.camp + 1, w.land.size, w.people.random);
    expect(t.lit, isFalse, reason: 'out as the camp moves');
    final bare = _arrived();
    _stone(bare);
    bare.people.tribe!.knowledge.add(Known(Knowing.fire, year: bare.year!));
    _fell(bare);
    bare.people.step(bare);
    expect(
      bare.people.tribe!.lit,
      isFalse,
      reason: 'fire known, as sent, but no fuel',
    );
  });

  test('fire sent to a tribe without stone burns no hearth', () {
    final w = _arrived();
    final t = w.people.tribe!;
    // Sent by another tribe ([SentKnowledge]) before the stone was.
    t.knowledge.add(Known(Knowing.fire, year: w.year!));
    w.people.step(w);
    expect(t.knowsStone, isFalse);
    expect(w.people.fuelAt(w, t), isTrue);
    expect(t.lit, isFalse, reason: 'no fire without stone');
    expect(w.people.hearthAt(t.camp).$1, Hearth.cold);
    _stone(w);
    _stand(w);
    w.people.step(w);
    expect(t.lit, isTrue, reason: 'the stone came');
  });

  test('every big beast taken counts for the bones, stone or none', () {
    final w = _arrived();
    final t = w.people.tribe!;
    while (t.people.length < 4) {
      final q = t.people.first;
      t.people.add(
        Person(
          id: w.people.nextId++,
          name: 'Ая${t.people.length}',
          female: t.people.length.isEven,
          age: 25,
          life: 50,
          x: q.x,
          y: q.y,
        ),
      );
    }
    t.people.removeRange(4, t.people.length);
    expect(t.knowsStone, isFalse);
    final wild = w.nature.wildlife;
    final boar = Creature(
      id: wild.newId(),
      species: Species.boar,
      x: 0,
      y: 0,
      home: (0, 0),
      age: 5,
    );
    wild.add(boar);
    wild.remove({
      for (final a in wild.all)
        if (!identical(a, boar) && (a.species.hunter || a.species.meat > 1)) a,
    });
    final size = w.land.size;
    final x = t.camp % size + 0.5, y = t.camp ~/ size + 0.5;
    for (var k = 0; k < 400 && wild.byId(boar.id) != null; k++) {
      w.people.wary.clear();
      for (final (i, q) in t.people.indexed) {
        final px = x + (i % 3) * 0.2;
        q
          ..x = px
          ..y = y
          ..px = px
          ..py = y
          ..tx = px
          ..ty = y
          ..rest = 100
          ..hunger = 0
          ..thirst = 0
          ..sick = 0
          ..hurt = 0
          ..task = Task.hunt
          ..prey = boar.id;
      }
      boar
        ..x = x + 0.3
        ..y = y
        ..px = x + 0.3
        ..py = y
        ..tx = x + 0.3
        ..ty = y
        ..rest = 100
        ..hidden = false
        ..leaving = false
        ..scared = 0;
      w.people.step(w);
    }
    expect(wild.byId(boar.id), isNull, reason: 'the boar is taken');
    expect(t.taken, 1);
  });

  test('learning fire draws nothing from the random', () {
    final a = _arrived();
    final b = _read(a);
    _stand(b);
    _stone(a);
    _stone(b);
    // No grown tree by the camp: the hearth, once it burns, has none to
    // set alight, and draws nothing for it ([People.kindle]).
    for (final w in [a, b]) {
      for (final i in _byHearth(w)) {
        w.nature.forest.burnDown(i, 3);
      }
    }
    a.people.tribe!.fireTime = People.fireNeed;
    for (var k = 0; k < 3; k++) {
      a.people.step(a);
      b.people.step(b);
    }
    expect(a.people.tribe!.knowsFire, isTrue);
    expect(b.people.tribe!.knowsFire, isFalse);
    expect(a.people.random.state, b.people.random.state);
  });

  test('the need, the wildfire, the bones and the hearth read back', () {
    final w = _arrived();
    final t = w.people.tribe!;
    for (final key in ['fireTime', 'fireYear', 'taken', 'lit']) {
      expect(t.toJson().containsKey(key), isFalse, reason: key);
    }
    t
      ..fireTime = 123.5
      ..fireYear = 77
      ..taken = 6
      ..lit = true
      ..knowledge.add(const Known(Knowing.fire, year: 9));
    final back = _read(w).people.tribe!;
    expect(back.fireTime, 123.5);
    expect(back.fireYear, 77);
    expect(back.taken, 6);
    expect(back.lit, isTrue);
    expect(back.knowsFire, isTrue);
    final json = jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>
      ..remove('fireTime')
      ..remove('fireYear')
      ..remove('taken')
      ..remove('lit');
    final old = Tribe.fromJson(json);
    expect(old.fireTime, 0);
    expect(old.fireYear, isNull);
    expect(old.taken, 0);
    expect(old.lit, isFalse);
  });

  test('who dies in a fire of a hearth is counted by the hearth', () {
    for (final cause in [FireCause.hearth, FireCause.lightning]) {
      final w = _arrived();
      final t = w.people.tribe!;
      final size = w.land.size, forest = w.nature.forest;
      final tree = [
        for (var i = 0; i < forest.tree.length; i++)
          if (forest.adult(i) &&
              (i % size - t.camp % size).abs() <= 2 &&
              (i ~/ size - t.camp ~/ size).abs() <= 2)
            i,
      ].first;
      w.nature.fire.igniteAt(
        tree,
        forest,
        w.nature.wildlife,
        WorldRandom(1),
        cause: cause,
        tribe: cause == FireCause.hearth ? t.name : null,
      );
      // The tree burns on while only the people step: each step all stand
      // in it.
      for (var k = 0; k < 20 && w.people.tribe != null; k++) {
        for (final q in w.people.tribe!.people) {
          _put(q, tree % size + 0.5, tree ~/ size + 0.5);
        }
        w.people.step(w);
      }
      final lives = w.people.lives;
      expect(lives.burnt, greaterThan(0), reason: cause.name);
      expect(
        lives.burntByHearth,
        cause == FireCause.hearth ? lives.burnt : 0,
        reason: cause.name,
      );
    }
  });

  test('a death by the camp is counted at the camp', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final size = w.land.size, step = _inward(w);
    final cx = t.camp % size, cy = t.camp ~/ size;
    final hunts = w.people.hunts;
    void kill(int cells, {required bool lit}) {
      t.lit = lit;
      final q = t.people.firstWhere((p) => !p.child);
      final x = cx + cells * step + 0.5, y = cy + 0.5;
      _put(q, x, y);
      w.people.attack(w, q, _animal(w, Species.wolf, x, y), beaten: false);
    }

    kill(0, lit: false);
    expect((hunts.killedAtCamp, hunts.killedAtLit), (1, 0));
    kill(People.fireReach, lit: true);
    expect((hunts.killedAtCamp, hunts.killedAtLit), (2, 1));
    kill(People.fireReach + 1, lit: true);
    expect((hunts.killedAtCamp, hunts.killedAtLit), (2, 1));
  });

  group('a burning hearth keeps the hunters off', () {
    test('no hunter goes at a person by a burning hearth', () {
      for (final cells in [0, People.fireReach]) {
        final w = _arrived();
        final t = w.people.tribe!;
        final at = t.camp + cells * _inward(w);
        expect(_attacks(w, at), 0, reason: '$cells cells off');
        expect(t.lit, isTrue);
        expect(w.people.hunts.turnedByFire, greaterThan(1));
        expect(w.people.wary, isEmpty, reason: 'fire drives, not teaches');
      }
    });

    test('a cold hearth wards no one', () {
      final w = _arrived();
      expect(_attacks(w, w.people.tribe!.camp, fire: false), isNonZero);
      expect(w.people.hunts.turnedByFire, 0);
    });

    test('two cells from the hearth the hunter goes at them as before', () {
      final w = _arrived();
      final t = w.people.tribe!;
      final at = t.camp + (People.fireReach + 1) * _inward(w);
      expect(_attacks(w, at), isNonZero);
      expect(t.lit, isTrue);
    });

    test('a hearth left behind wards no one', () {
      final w = _arrived();
      final t = w.people.tribe!;
      final old = t.camp;
      t
        ..knowledge.add(Known(Knowing.fire, year: w.year!))
        ..lit = true
        ..moveCamp(old + 3 * _inward(w), w.land.size, w.people.random);
      // The fire stays at the old camp: none burns at the new one yet.
      expect(t.lit, isFalse);
      expect(_attacks(w, old), isNonZero);
      // The tribe lights its own at the new camp, which wards it.
      expect(t.camp, isNot(old));
      expect(t.lit, isTrue);
    });

    test('a fence counts what it turns away before fire', () {
      final w = _arrived();
      final t = w.people.tribe!;
      w.nature.pasture.closed[t.camp] = true;
      expect(_attacks(w, t.camp), 0);
      expect(t.lit, isTrue);
      expect(w.people.hunts.turnedAway, greaterThan(1));
      expect(w.people.hunts.turnedByFire, 0);
    });
  });

  test('the hearth on a cell: burning, cold or none', () {
    final w = _arrived();
    final t = w.people.tribe!;
    final camp = t.camp;
    expect(w.people.hearthAt(camp), (Hearth.none, t), reason: 'no fire');
    t.knowledge.add(Known(Knowing.fire, year: w.year!));
    expect(w.people.hearthAt(camp), (Hearth.cold, t), reason: 'not lit');
    t.lit = true;
    expect(w.people.hearthAt(camp), (Hearth.lit, t));
    final other = camp + 2;
    expect(w.people.hearthAt(other), (Hearth.none, null));
    w.people.settlements.add(
      Settlement(cell: other, tribe: 9, name: 'Ку', founded: 1, lived: 1)
        ..land.add(other + 1),
    );
    expect(w.people.hearthAt(other), (Hearth.cold, null), reason: 'empty');
    expect(w.people.hearthAt(other + 1), (Hearth.none, null), reason: 'land');
    final left = camp + 4;
    w.people.dwellings.add(
      Dwelling(
        cell: left,
        tribe: 9,
        frame: Frame.poles,
        done: 1,
        builtYear: 1,
        leftYear: 2,
      ),
    );
    expect(w.people.hearthAt(left), (Hearth.cold, null), reason: 'left');
    w.people.dwellings.add(
      Dwelling(
        cell: camp,
        tribe: 9,
        frame: Frame.poles,
        done: 1,
        builtYear: 1,
        leftYear: 2,
      ),
    );
    expect(w.people.hearthAt(camp), (
      Hearth.lit,
      t,
    ), reason: 'a camp over what was left');
  });

  group('a burning hearth may set the forest alight', () {
    test('a burning hearth by a grown tree sets the forest alight', () {
      final w = _arrived();
      _stone(w);
      final t = w.people.tribe!
        ..knowledge.add(Known(Knowing.fire, year: w.year!));
      _stand(w);
      final by = _byHearth(w);
      expect(by, isNotEmpty);
      // A chance of more than one a step.
      w.people.hearthScale = 1e9;
      w.people.step(w);
      expect(t.lit, isTrue);
      final fire = w.nature.fire;
      expect(fire.burning, isTrue);
      expect(fire.cause, FireCause.hearth);
      expect(fire.tribe, isNull, reason: 'the only tribe is not named');
      expect(_burning(w), hasLength(1));
      expect(by, contains(_burning(w).single));
    });

    test('a hearth fire names its tribe only beside another', () {
      final w = _arrived();
      final t = _lit(w);
      w.people
        ..hearthScale = 1e9
        ..kindle(w, t, Nature.stepSeconds);
      expect(w.nature.fire.cause, FireCause.hearth);
      expect(w.nature.fire.tribe, isNull);
      final two = _arrived();
      final first = _lit(two);
      two.people.tribes.add(
        Tribe(
          id: two.people.nextTribe++,
          people: [
            Person.fromJson({
              ...first.people.first.toJson(),
              'id': two.people.nextId++,
            }),
          ],
          camp: first.camp,
          arrivedYear: two.year!,
          arrivedCount: 1,
        ),
      );
      two.people
        ..hearthScale = 1e9
        ..kindle(two, first, Nature.stepSeconds);
      expect(two.nature.fire.cause, FireCause.hearth);
      expect(two.nature.fire.tribe, first.name);
    });

    test('a hearth that may set the forest alight draws for it', () {
      final w = _arrived();
      final t = _lit(w);
      expect(_byHearth(w), isNotEmpty);
      w.people.hearthScale = 0;
      final state = w.people.random.state;
      w.people.kindle(w, t, Nature.stepSeconds);
      expect(w.people.random.state, isNot(state));
      expect(w.nature.fire.burning, isFalse);
    });

    test('no hearth fire without a grown tree by the camp', () {
      final w = _arrived();
      final t = _lit(w);
      for (final i in _byHearth(w)) {
        w.nature.forest.burnDown(i, 3);
      }
      expect(_byHearth(w), isEmpty);
      w.people.hearthScale = 1e9;
      final state = w.people.random.state;
      w.people.kindle(w, t, Nature.stepSeconds);
      expect(w.people.random.state, state);
      expect(w.nature.fire.burning, isFalse);
    });

    test('no hearth fire in a world without fire', () {
      final w = _arrived(Preset.broadleaf, false);
      expect(w.conditions.hasFire, isFalse);
      final t = _lit(w);
      expect(_byHearth(w), isNotEmpty);
      w.people.hearthScale = 1e9;
      final state = w.people.random.state;
      w.people.kindle(w, t, Nature.stepSeconds);
      expect(w.people.random.state, state);
      expect(w.nature.fire.burning, isFalse);
    });

    test('a cold hearth sets nothing alight', () {
      final w = _arrived();
      final t = _lit(w)..lit = false;
      expect(_byHearth(w), isNotEmpty);
      w.people.hearthScale = 1e9;
      final state = w.people.random.state;
      w.people.kindle(w, t, Nature.stepSeconds);
      expect(w.people.random.state, state);
      expect(w.nature.fire.burning, isFalse);
      // Nor does one that knows no fire, nor one on the way, step by step.
      final unknown = _arrived();
      _stone(unknown);
      unknown.people
        ..hearthScale = 1e9
        ..step(unknown);
      expect(unknown.people.tribe!.lit, isFalse);
      expect(unknown.nature.fire.burning, isFalse);
      final away = _arrived();
      _lit(away).route.add(away.people.tribe!.camp);
      away.people
        ..hearthScale = 1e9
        ..step(away);
      expect(away.people.tribe!.lit, isFalse);
      expect(away.nature.fire.burning, isFalse);
    });

    test('no hearth fire while a fire burns', () {
      final w = _arrived();
      final t = _lit(w);
      final by = _byHearth(w);
      w.nature.fire.igniteAt(
        by.first,
        w.nature.forest,
        w.nature.wildlife,
        WorldRandom(1),
        cause: FireCause.lightning,
      );
      w.people.hearthScale = 1e9;
      final state = w.people.random.state;
      w.people.kindle(w, t, Nature.stepSeconds);
      expect(w.people.random.state, state);
      expect(w.nature.fire.cause, FireCause.lightning);
      expect(_burning(w), [by.first]);
    });

    test('every preset has its dryness', () {
      for (final p in Preset.values) {
        expect(People.hearthDry[p], inInclusiveRange(0, 1), reason: p.name);
      }
    });
  });
}
