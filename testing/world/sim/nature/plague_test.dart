import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// [p]'s nature from [seed], a year after its first animals came.
Nature _living(Preset p, int seed) {
  final c = StartConditions(
    preset: p,
    ores: StartConditions.of(p).ores,
    fire: false,
  );
  final n = Nature.start(
    World.create(c, seed).land,
    c,
    WorldRandom(seed * 7919 + 17),
  );
  final r = WorldRandom(seed + 101);
  n.arrive(r);
  for (var s = 0; s < Nature.stepsPerYear; s++) {
    n.step(r);
  }
  n.year(1, r);
  return n;
}

/// How many animals of each kind [n] has, those leaving too.
Map<Species, int> _kinds(Nature n) {
  final of = <Species, int>{};
  for (final a in n.wildlife.all) {
    of[a.species] = (of[a.species] ?? 0) + 1;
  }
  return of;
}

void main() {
  for (final p in [Preset.broadleaf, Preset.taiga, Preset.savanna]) {
    test('a plague takes half of every kind on ${p.name}', () {
      final n = _living(p, 5);
      final before = _kinds(n);
      expect(before, isNotEmpty);
      final died = n.wildlife.plague(WorldRandom(9));
      final after = _kinds(n);
      expect(died, before.values.fold(0, (s, k) => s + k ~/ 2));
      for (final MapEntry(key: s, value: k) in before.entries) {
        // A lone animal lives on.
        expect(after[s] ?? 0, k - k ~/ 2, reason: s.name);
      }
      // The groups whose leader died follow another.
      final alive = n.wildlife.all.toSet();
      for (final a in n.wildlife.all) {
        expect(a.lead == null || alive.contains(a.lead), isTrue);
      }
    });
  }

  test('who dies of a plague is drawn from the random', () {
    List<int> survivors(int seed) {
      final n = _living(Preset.broadleaf, 5)
        ..wildlife.plague(WorldRandom(seed));
      return [for (final a in n.wildlife.all) a.id];
    }

    expect(survivors(9), survivors(9));
    expect(survivors(9), isNot(survivors(10)));
  });

  test('a plague on no animals takes none and draws nothing', () {
    final c = StartConditions.of(Preset.broadleaf);
    final n = Nature.start(World.create(c, 5).land, c, WorldRandom(1));
    final r = WorldRandom(9);
    expect(n.wildlife.plague(r), 0);
    expect(r.state, WorldRandom(9).state);
  });

  test('a field by the water is a round of land near the water', () {
    final n = _living(Preset.broadleaf, 5);
    final size = n.map.size;
    final field = n.fieldByWater(WorldRandom(3));
    expect(field, isNotEmpty);
    expect(field.toSet(), hasLength(field.length));
    // Its middle is the one cell whose row and column are both the middle
    // of the field's.
    int mid(Iterable<int> v) =>
        (v.reduce((a, b) => a < b ? a : b) +
            v.reduce((a, b) => a > b ? a : b)) ~/
        2;
    final cx = mid(field.map((i) => i % size));
    final cy = mid(field.map((i) => i ~/ size));
    final middle = cy * size + cx;
    expect(field, contains(middle));
    expect(n.map.land[middle], isTrue);
    expect(n.map.waterSteps[middle], inInclusiveRange(1, 4));
    for (final i in field) {
      final dx = i % size - cx, dy = i ~/ size - cy;
      expect(dx * dx + dy * dy, lessThanOrEqualTo(4.6 * 4.6));
    }
    expect(n.fieldByWater(WorldRandom(3)), field);
  });
}
