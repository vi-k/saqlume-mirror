import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/view/animal_pose.dart';

Creature animal([Species species = Species.redDeer]) =>
    Creature(id: 7, species: species, x: 4, y: 3, home: (4, 3));

void main() {
  test('resting grazer lowers its head even with motion disabled', () {
    final a = animal()..rest = 3;
    final before = a.toJson();
    for (final animate in [true, false]) {
      final pose = AnimalPose.of(a, 0.5, animate: animate);
      expect(pose.grazing, animate ? inInclusiveRange(.95, 1.0) : 1);
      expect(pose.stride, 0);
    }
    expect(a.toJson(), before);
  });
  test(
    'feeding repeats small bites on simulation time and freezes at speed',
    () {
      for (final species in [
        Species.squirrel,
        Species.beaver,
        Species.monkey,
      ]) {
        final a = animal(species)..rest = 3;
        final p = AnimalPose.of(a, 0, time: 1);
        final q = AnimalPose.of(a, 0, time: 1.125);
        expect(p.grazing, isNot(q.grazing));
        expect(AnimalPose.of(a, .9, time: 1).grazing, p.grazing);
        expect(AnimalPose.of(a, 0, time: 1.125, animate: false).grazing, 1);
      }
    },
  );
  test('walking legs follow time, and acceleration removes only gait', () {
    final a = animal()..px = 3.8;
    final p = AnimalPose.of(a, 0);
    final q = AnimalPose.of(a, 0.75);
    expect(p.stride, isNot(q.stride));
    expect(p.grazing, 0);
    expect(AnimalPose.of(a, 0.75, animate: false).stride, 0);
    expect(AnimalPose.of(a, 0.75).stride, q.stride);
  });
  test('diagonal movement keeps walking', () {
    final a = animal()
      ..px = 3.8
      ..py = 3.2;
    expect(AnimalPose.of(a, 0).stride, isNot(AnimalPose.of(a, 0.75).stride));
  });
  test('stationary and resting animals do not cycle their legs', () {
    final a = animal();
    expect(AnimalPose.of(a, 0.5).stride, 0);
    a
      ..rest = 2
      ..px = 3.99;
    expect(AnimalPose.of(a, 0.5).stride, 0);
  });
  test('falling, swimming, hidden and drinking animals do not graze', () {
    final a = animal()..rest = 2;
    expect(AnimalPose.of(a, 0.5, swim: true).grazing, 0);
    a.fall = 1;
    expect(AnimalPose.of(a, 0.5).grazing, 0);
    a
      ..fall = 0
      ..hidden = true;
    expect(AnimalPose.of(a, 0.5).grazing, 0);
    a
      ..hidden = false
      ..drinking = true;
    expect(AnimalPose.of(a, 0.5).grazing, 0);
  });
  test('a hunter eats only during its saved meal, even at high speed', () {
    final a = Creature.fromJson({
      ...animal(Species.wolf).toJson(),
      'feeding': 2.0,
      'rest': 2.0,
    });
    final before = a.toJson();
    final p = AnimalPose.of(a, 0, time: 1);
    expect(p.grazing, inInclusiveRange(.95, 1));
    expect(p.stride, 0);
    expect(AnimalPose.of(a, .9, time: 1).grazing, p.grazing);
    expect(AnimalPose.of(a, 0, time: 1.125).grazing, isNot(p.grazing));
    expect(AnimalPose.of(a, 0, animate: false).grazing, 1);
    expect(AnimalPose.of(a, 0, swim: true).grazing, 0);
    expect(a.toJson(), before);
    a.crossing = const Crossing(from: (4, 3), to: (8, 3), until: 10);
    expect(AnimalPose.of(a, 0).grazing, 0);
    a.crossing = null;
    a.fleeing = true;
    expect(AnimalPose.of(a, 0).grazing, 0);
    a
      ..fleeing = false
      ..rest = 0;
    expect(AnimalPose.of(a, 0).grazing, 0);
  });

  for (final species in [Species.seal, Species.walrus, Species.otter]) {
    test(
      '${species.name} eats only after a catch and freezes with the world',
      () {
        final a = animal(species)..rest = 4;
        expect(AnimalPose.of(a, 0).grazing, 0);
        a.feeding = 2;
        final before = a.toJson();
        final pose = AnimalPose.of(a, 0, time: 1);
        expect(pose.grazing, inInclusiveRange(.95, 1));
        expect(AnimalPose.of(a, .9, time: 1).grazing, pose.grazing);
        expect(AnimalPose.of(a, 0, time: 1.125).grazing, isNot(pose.grazing));
        expect(AnimalPose.of(a, 0, animate: false).grazing, 1);
        expect(AnimalPose.of(a, 0, swim: true).grazing, 0);
        expect(a.toJson(), before);
        a.crossing = const Crossing(from: (4, 3), to: (8, 3), until: 10);
        expect(AnimalPose.of(a, 0).grazing, 0);
        a.crossing = null;
        a.fleeing = true;
        expect(AnimalPose.of(a, 0).grazing, 0);
        a.fleeing = false;
        a.rest = 0;
        expect(AnimalPose.of(a, 0).grazing, 0);
      },
    );
  }

  test('a mouse hunt freezes with the world and stays grounded at speed', () {
    final a = Creature.fromJson({
      ...animal(Species.fox).toJson(),
      'mousing': .96,
      'rest': 3.0,
    });
    final before = a.toJson();
    final p = AnimalPose.of(a, 0);
    expect(p.mousing, closeTo(.4, 1e-10));
    expect(AnimalPose.of(a, 0).mousing, p.mousing);
    expect(AnimalPose.of(a, .5).mousing, greaterThan(p.mousing!));
    expect(AnimalPose.of(a, 0, animate: false).mousing, isNull);
    expect(AnimalPose.of(a, 0, swim: true).mousing, isNull);
    expect(a.toJson(), before);
    a.crossing = const Crossing(from: (4, 3), to: (8, 3), until: 10);
    expect(AnimalPose.of(a, 0).mousing, isNull);
    a.crossing = null;
    a.scared = 1;
    expect(AnimalPose.of(a, 0).mousing, isNull);
    a
      ..scared = 0
      ..mousing = 1.8;
    expect(AnimalPose.of(a, 0, animate: false).grazing, 1);
    a.mousing = 2.4;
    expect(AnimalPose.of(a, 0).mousing, isNull);
    expect(AnimalPose.of(a, 0).grazing, 0);
  });

  test('resting hunter keeps its head up', () {
    final a = animal(Species.wolf)..rest = 2;
    expect(AnimalPose.of(a, 0.5).grazing, 0);
  });
}
