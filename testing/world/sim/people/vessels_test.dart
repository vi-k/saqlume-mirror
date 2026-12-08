import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/drink_map.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/person.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';

/// The world of seed 1 of the broadleaf, stepped to the tick its people
/// came on.
World _arrived() {
  final w = World.create(StartConditions.of(Preset.broadleaf), 1);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  while (w.people.tribe == null && w.year! <= People.arriveYear + 1) {
    w.step();
  }
  return w;
}

/// [w] read back from its JSON, as from disk.
World _read(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

/// The tribe of [w], four grown people standing at its camp, well and fed,
/// and a boar beside them, the only big game; the boar's id.
int _boarCase(World w) {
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
  _place(w, boar.id);
  return boar.id;
}

/// Puts the tribe of [w] and the boar [id] back at the camp, the first four
/// after the boar.
void _place(World w, int id) {
  final t = w.people.tribe!;
  final size = w.land.size;
  final x = t.camp % size + 0.5, y = t.camp ~/ size + 0.5;
  for (final (k, q) in t.people.indexed) {
    final px = x + (k % 3) * 0.2;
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
      ..prey = id;
  }
  final a = w.nature.wildlife.byId(id);
  if (a == null) return;
  a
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
}

/// Steps the people of [w] with the boar [id] put back each time, until the
/// boar is taken or [steps] are gone; the notes of the steps.
List<NatureNote> _hunt(World w, int id, {int steps = 400}) {
  final notes = <NatureNote>[];
  for (var k = 0; k < steps; k++) {
    w.people.wary.clear();
    _place(w, id);
    notes.addAll(w.people.step(w));
    if (w.nature.wildlife.byId(id) == null) break;
  }
  return notes;
}

Person _person({bool child = false}) => Person(
  id: 1,
  name: 'Ая',
  female: true,
  age: child ? 6 : 25,
  life: 50,
  x: 1,
  y: 1,
);

void main() {
  test('a tribe that knaps stone learns vessels at the count', () {
    final w = _arrived();
    final id = _boarCase(w);
    final t = w.people.tribe!;
    t.knowledge.add(const Known(Knowing.stone, year: 0));
    t.gutted = People.vesselNeed - 1;
    expect(t.knowsVessels, isFalse);
    final notes = _hunt(w, id);
    expect(w.nature.wildlife.byId(id), isNull, reason: 'the boar is taken');
    expect(t.knowsVessels, isTrue);
    expect(t.gutted, People.vesselNeed);
    expect([
      for (final n in notes)
        if (n.event == ChronicleEvent.learnedVessels) n,
    ], hasLength(1));
    expect(
      t.knowledge.entries.where((k) => k.what == Knowing.vessels),
      hasLength(1),
    );
  });

  test('game taken before stone does not count', () {
    final w = _arrived();
    final id = _boarCase(w);
    final t = w.people.tribe!;
    expect(t.knowsStone, isFalse);
    _hunt(w, id);
    expect(w.nature.wildlife.byId(id), isNull, reason: 'the boar is taken');
    expect(t.gutted, 0);
    expect(t.knowsVessels, isFalse);
  });

  test('vessels go three times as far', () {
    for (final child in [false, true]) {
      final p = _person(child: child);
      expect(Thirst.vessels, 3);
      expect(
        Thirst.limit(p, vessels: true),
        closeTo(3 * Thirst.limit(p), 1e-9),
        reason: child ? 'a child' : 'a grown one',
      );
    }
  });

  test('gutted and vessels read back', () {
    final w = _arrived();
    final t = w.people.tribe!;
    expect(t.toJson().containsKey('gutted'), isFalse);
    t
      ..gutted = 7
      ..knowledge.add(const Known(Knowing.stone, year: 3))
      ..knowledge.add(const Known(Knowing.vessels, year: 5));
    final back = _read(w).people.tribe!;
    expect(back.gutted, 7);
    expect(back.knowsStone, isTrue);
    expect(back.knowsVessels, isTrue);
    final json = jsonDecode(jsonEncode(t.toJson())) as Map<String, Object?>
      ..remove('gutted');
    expect(Tribe.fromJson(json).gutted, 0);
  });
}
