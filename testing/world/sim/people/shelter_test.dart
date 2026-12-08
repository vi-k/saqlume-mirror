import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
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

/// The living grown of the tribe of [w].
int _grown(World w) => w.people.tribe!.people.where((p) => !p.child).length;

/// The notes of the dwellings learnt in [notes].
int _learnt(List<NatureNote> notes) =>
    notes.where((n) => n.event == ChronicleEvent.learnedShelter).length;

void main() {
  test('a tribe at its camp gathers the cold of its cell, many or few', () {
    for (final preset in [Preset.tundra, Preset.jungle]) {
      final w = _arrived(preset);
      final t = w.people.tribe!;
      final cold = w.people.mapOf(w).cold[t.camp];
      expect(_grown(w), greaterThan(1));
      w.people.step(w);
      expect(
        t.chill,
        closeTo(math.max(cold, People.coldFloor) * Nature.stepSeconds, 1e-9),
        reason: preset.name,
      );
      expect(t.atCamp, closeTo(Nature.stepSeconds, 1e-9));
    }
    final young = _arrived(Preset.tundra);
    for (final p in young.people.tribe!.people) {
      p.age = 5;
    }
    young.people.step(young);
    expect(young.people.tribe!.chill, 0, reason: 'children alone gather none');
    final jungle = _arrived(Preset.jungle);
    final t = jungle.people.tribe!;
    expect(
      jungle.people.mapOf(jungle).cold[t.camp],
      lessThan(People.coldFloor),
      reason: 'the floor counts in the jungle',
    );
  });

  test('a tribe on the way gathers the cold of its camp, no time at it', () {
    for (final onRoute in [false, true]) {
      final w = _arrived();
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
      final cold = w.people.mapOf(w).cold[t.camp];
      w.people.step(w);
      expect(
        t.chill,
        closeTo(math.max(cold, People.coldFloor) * Nature.stepSeconds, 1e-9),
        reason: onRoute ? 'at a stage' : 'moving',
      );
      expect(t.atCamp, 0, reason: onRoute ? 'at a stage' : 'moving');
    }
  });

  test('a move of the camp starts the time at the camp anew', () {
    final w = _arrived();
    final t = w.people.tribe!
      ..chill = 7
      ..hides = 3
      ..atCamp = 9;
    t.moveCamp(t.camp + 1, w.land.size, w.people.random);
    expect(t.atCamp, 0);
    expect(t.chill, 7);
    expect(t.hides, 3);
  });

  test('a tribe in the cold with hides learns dwellings once', () {
    final w = _arrived();
    final t = w.people.tribe!
      ..chill = People.shelterNeed
      ..hides = People.shelterHides - 1;
    expect(_learnt(w.people.step(w)), 0, reason: 'too few hides');
    expect(t.knowsShelter, isFalse);
    _stand(w);
    t.hides = People.shelterHides;
    expect(_learnt(w.people.step(w)), 1);
    expect(t.knowsShelter, isTrue);
    expect(t.knowledge.entries.where((k) => k.what == Knowing.shelter), [
      isA<Known>().having((k) => k.year, 'year', w.year),
    ]);
    for (var k = 0; k < 5; k++) {
      _stand(w);
      expect(_learnt(w.people.step(w)), 0);
    }
  });

  test('the cold short of the need teaches nothing', () {
    final w = _arrived();
    final t = w.people.tribe!
      ..chill = 0
      ..hides = People.shelterHides;
    expect(_learnt(w.people.step(w)), 0);
    expect(t.knowsShelter, isFalse);
  });

  test('every big beast taken gives a hide, stone or none', () {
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
    expect(t.hides, 1);
    expect(t.gutted, 0, reason: 'no stone, no vessels counted');
  });

  test('learning dwellings draws nothing from the random', () {
    final a = _arrived();
    final b = _read(a);
    _stand(b);
    a.people.tribe!
      ..chill = People.shelterNeed
      ..hides = People.shelterHides;
    for (var k = 0; k < 3; k++) {
      a.people.step(a);
      b.people.step(b);
    }
    expect(a.people.tribe!.knowsShelter, isTrue);
    expect(b.people.tribe!.knowsShelter, isFalse);
    expect(a.people.random.state, b.people.random.state);
  });

  test('the cold, the hides and the time at the camp read back', () {
    final w = _arrived();
    final t = w.people.tribe!;
    expect(t.toJson().containsKey('hides'), isFalse);
    expect(t.toJson().containsKey('chill'), isFalse);
    expect(t.toJson().containsKey('atCamp'), isFalse);
    t
      ..hides = 12
      ..chill = 345.5
      ..atCamp = 6.25
      ..knowledge.add(const Known(Knowing.shelter, year: 9));
    final back = _read(w).people.tribe!;
    expect(back.hides, 12);
    expect(back.chill, 345.5);
    expect(back.atCamp, 6.25);
    expect(back.knowsShelter, isTrue);
    final json = jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>
      ..remove('hides')
      ..remove('chill')
      ..remove('atCamp');
    final old = Tribe.fromJson(json);
    expect(old.hides, 0);
    expect(old.chill, 0);
    expect(old.atCamp, 0);
  });
}
