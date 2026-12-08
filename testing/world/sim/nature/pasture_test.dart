import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/forest.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/nature/nature_specs.dart';
import 'package:saqlume/world/sim/nature/pasture.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

typedef _Made = ({
  WorldLand land,
  StartConditions c,
  NatureMap map,
  Forest forest,
  Pasture pasture,
});

final _lands = <(Preset, int), WorldLand>{};

/// [p]'s land from [seed], its start forest and the pasture on them.
_Made _start(Preset p, int seed) {
  final c = StartConditions.of(p);
  final land = _lands[(p, seed)] ??= World.create(c, seed).land;
  final map = NatureMap(land);
  final forest = Forest.start(land, c, map, WorldRandom(seed * 7919 + 17));
  final pasture = Pasture.start(land, c, map, forest);
  return (land: land, c: c, map: map, forest: forest, pasture: pasture);
}

int _cells(_Made m) => m.land.size * m.land.size;

/// Fences every land cell within two steps of water, rock too, as the
/// sketch's `fenceWater` does, and finds the way to water again.
void _fenceAllWater(_Made m) {
  for (var i = 0; i < _cells(m); i++) {
    if (m.map.land[i] && m.map.waterSteps[i] <= 2) m.pasture.closed[i] = true;
  }
  m.pasture.findDrink();
}

/// The first open meadow off the shore and the sea, [steps] from the
/// nearest bank to drink at; null where there is none.
int? _meadowAt(_Made m, int steps) {
  final p = m.pasture;
  for (var i = 0; i < _cells(m); i++) {
    if (p.habitat[i] == Habitat.meadow &&
        !p.nearWater[i] &&
        !m.map.coast[i] &&
        !p.closed[i] &&
        p.drinkSteps[i] == steps) {
      return i;
    }
  }
  return null;
}

/// The cells round [i], corners too, off the map left out.
Iterable<int> _around(int i, int size) sync* {
  final x = i % size, y = i ~/ size;
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      if (dx == 0 && dy == 0) continue;
      final a = x + dx, b = y + dy;
      if (a >= 0 && b >= 0 && a < size && b < size) yield b * size + a;
    }
  }
}

/// Whether fresh water lies beside any cell of piece [id].
bool _freshBeside(_Made m, Pieces pieces, int id) {
  for (var i = 0; i < _cells(m); i++) {
    if (pieces.id[i] != id) continue;
    if (_around(i, m.land.size).any((j) => m.map.fresh[j])) return true;
  }
  return false;
}

/// Steppe seed with meadow both 8 and 20 steps from the water.
const _steppeSeed = 3;

void main() {
  test("meadow carries the preset's grass, the wood 0.4, sand 0.2", () {
    final seen = <Habitat>{};
    for (final p in [Preset.broadleaf, Preset.desert, Preset.highlands]) {
      final m = _start(p, 5);
      final grass = natureSpecs[p]!.grass;
      final pa = m.pasture;
      for (var i = 0; i < _cells(m); i++) {
        final h = pa.habitat[i];
        if (h == null || m.forest.ash[i] > 0) continue;
        seen.add(h);
        final want = switch (h) {
          Habitat.meadow => grass,
          Habitat.edge || Habitat.forest || Habitat.grove => 0.4,
          Habitat.sand => 0.2,
          Habitat.rock => 0.3 * grass,
          Habitat.shore || Habitat.coast => -1.0,
        };
        expect(pa.grassMax[i], closeTo(want, 1e-12), reason: '$p cell $i $h');
        expect(pa.grass[i], pa.grassMax[i], reason: '$p cell $i starts full');
      }
      for (var i = 0; i < _cells(m); i++) {
        if (!m.map.land[i]) {
          expect(pa.habitat[i], isNull);
          expect(pa.grassMax[i], 0);
        }
      }
    }
    expect(
      seen,
      containsAll([
        Habitat.meadow,
        Habitat.edge,
        Habitat.forest,
        Habitat.sand,
        Habitat.rock,
      ]),
    );
  });

  test('burnt ground carries 0.15 of its grass', () {
    final m = _start(Preset.broadleaf, 5);
    final grass = natureSpecs[Preset.broadleaf]!.grass;
    final meadow = [
      for (var i = 0; i < _cells(m); i++)
        if (m.pasture.habitat[i] == Habitat.meadow) i,
    ].take(20).toList();
    final wood = [
      for (var i = 0; i < _cells(m); i++)
        if (m.pasture.habitat[i] == Habitat.forest) i,
    ].take(20).toList();
    expect(meadow, hasLength(20));
    expect(wood, hasLength(20));
    for (final i in [...meadow, ...wood]) {
      m.forest.ash[i] = 3;
    }
    m.pasture.update(m.forest);
    for (final i in meadow) {
      expect(m.pasture.grassMax[i], closeTo(0.15 * grass, 1e-12));
    }
    for (final i in wood) {
      expect(m.pasture.grassMax[i], closeTo(0.15 * 0.4, 1e-12));
    }
  });

  test('drinking kinds value land far from water less and less', () {
    final m = _start(Preset.steppe, _steppeSeed);
    final full = Species.wildHorse.fit[Habitat.meadow]!;
    final near = _meadowAt(m, 8), far = _meadowAt(m, 20);
    expect(near, isNotNull, reason: 'a meadow 8 steps from water');
    expect(far, isNotNull, reason: 'a meadow 20 steps from water');
    expect(m.pasture.fit(Species.wildHorse, near!), full);
    expect(m.pasture.fit(Species.wildHorse, far!), closeTo(0.15 * full, 1e-12));
    // Between the two the land loses its worth step by step.
    final mid = _meadowAt(m, 14);
    if (mid != null) {
      expect(m.pasture.fit(Species.wildHorse, mid), closeTo(0.5 * full, 1e-12));
    }
    _fenceAllWater(m);
    expect(m.pasture.drinkSteps[near], NatureMap.unreached);
    expect(m.pasture.fit(Species.wildHorse, near), 0);
    expect(m.pasture.fit(Species.wildHorse, far), 0);
  });

  test('kinds that drink from their food do not care', () {
    final m = _start(Preset.steppe, _steppeSeed);
    final near = _meadowAt(m, 8)!;
    _fenceAllWater(m);
    expect(m.pasture.drinkSteps[near], NatureMap.unreached);
    expect(
      m.pasture.fit(Species.gazelle, near),
      Species.gazelle.fit[Habitat.meadow],
    );
    // The camel ranges far from the water but still has to reach it.
    expect(m.pasture.fit(Species.camel, near), 0);
  });

  test('fenced banks are no water', () {
    for (final p in [Preset.lakeland, Preset.broadleaf, Preset.delta]) {
      final m = _start(p, 5);
      expect(
        m.pasture.drinkSteps.where((d) => d == 1),
        isNotEmpty,
        reason: '$p has banks before the fence',
      );
      _fenceAllWater(m);
      expect(
        m.pasture.drinkSteps.every((d) => d == NatureMap.unreached),
        isTrue,
        reason: '$p: no way to water is left',
      );
      expect(m.pasture.roomLeft(Species.redDeer), isFalse, reason: '$p');
    }
  });

  test('grass grows back in about five years', () {
    final m = _start(Preset.broadleaf, 5);
    final pa = m.pasture;
    final i = [
      for (var j = 0; j < _cells(m); j++)
        if (pa.habitat[j] == Habitat.meadow) j,
    ].first;
    pa.grass[i] = 0;
    const dt = 17 / 80;
    // The sketch's rate, 0.012 a second of 17 a year, brings the grass a
    // year's 1 − e^(−0.2) at a time: five years make up 1 − e^(−1), three
    // times as long all but a twentieth.
    for (var s = 0; s < 5 * 80; s++) {
      pa.regrow(dt);
    }
    expect(pa.grass[i] / pa.grassMax[i], closeTo(0.64, 0.02));
    for (var s = 0; s < 10 * 80; s++) {
      pa.regrow(dt);
    }
    expect(pa.grass[i] / pa.grassMax[i], greaterThan(0.95));
    // Land with no grass grows none.
    for (var j = 0; j < _cells(m); j++) {
      if (!m.map.land[j]) expect(pa.grass[j], 0);
    }
  });

  test('kinds of the big islands find no land on the small ones', () {
    final m = _start(Preset.archipelago, 5);
    final pieces = m.map.piecesFor(0);
    var small = 0, big = 0;
    for (var i = 0; i < _cells(m); i++) {
      final id = pieces.id[i];
      if (id < 0) continue;
      final fox = m.pasture.fit(Species.fox, i);
      final boar = m.pasture.fit(Species.boar, i);
      if (id != pieces.largest) expect(fox, 0, reason: 'fox off the largest');
      if (pieces.cells[id] < 300) {
        small++;
        expect(boar, 0, reason: 'boar on an island of ${pieces.cells[id]}');
      } else if (boar > 0) {
        big++;
      }
    }
    expect(small, greaterThan(0));
    expect(big, greaterThan(0));
    expect(m.pasture.roomLeft(Species.fox), isTrue);
  });

  test('the marsh is meadow walked slowly', () {
    final m = _start(Preset.marsh, 5);
    var marsh = 0;
    for (var i = 0; i < _cells(m); i++) {
      final wet = m.map.land[i] && m.land.water[i] == Water.marsh;
      expect(m.pasture.slow[i], wet, reason: 'cell $i');
      if (wet && !m.forest.wooded(i)) {
        marsh++;
        expect(m.pasture.habitat[i], Habitat.meadow);
      }
    }
    expect(marsh, greaterThan(0));
  });

  test('the pasture reads back as written', () {
    final m = _start(Preset.steppe, _steppeSeed);
    final pa = m.pasture;
    for (var i = 0; i < _cells(m); i += 7) {
      pa.grass[i] *= 0.3;
      pa.graze[i] = 0.25 * (i % 5);
    }
    for (var i = 0; i < _cells(m); i++) {
      if (m.map.land[i] && m.map.waterSteps[i] <= 2 && i % 3 == 0) {
        pa.closed[i] = true;
      }
    }
    pa.findDrink();
    final json = jsonDecode(jsonEncode(pa.toJson())) as Map<String, Object?>;
    final back = Pasture.fromJson(json, m.land, m.c, m.map, m.forest);
    expect(back.grass, pa.grass);
    expect(back.graze, pa.graze);
    expect(back.closed, pa.closed);
    expect(back.grassMax, pa.grassMax);
    expect(back.habitat, pa.habitat);
    expect(back.nearWater, pa.nearWater);
    expect(back.drinkSteps, pa.drinkSteps);
    expect(
      () => Pasture.fromJson(
        {
          ...json,
          'grass': [0.0],
        },
        m.land,
        m.c,
        m.map,
        m.forest,
      ),
      throwsFormatException,
    );
    for (final key in ['grass', 'graze', 'grassMax']) {
      final v = List<Object?>.of(json[key]! as List<Object?>);
      v[v.length ~/ 2] = double.infinity;
      expect(
        () => Pasture.fromJson({...json, key: v}, m.land, m.c, m.map, m.forest),
        throwsFormatException,
        reason: '$key not finite',
      );
    }
  });

  test('the ground reads back as written, not as the forest stands', () {
    // A fire takes trees between two readings of the ground: a world
    // written then goes on with the ground it had.
    final m = _start(Preset.broadleaf, 5);
    final pa = m.pasture;
    final burnt = [
      for (var i = 0; i < _cells(m); i++)
        if (pa.habitat[i] == Habitat.forest) i,
    ].take(30).toList();
    expect(burnt, hasLength(30));
    final before = List.of(pa.grassMax), kinds = List.of(pa.habitat);
    for (final i in burnt) {
      m.forest.tree[i] = null;
      m.forest.age[i] = 0;
      m.forest.ash[i] = 3;
    }
    final json = jsonDecode(jsonEncode(pa.toJson())) as Map<String, Object?>;
    final back = Pasture.fromJson(json, m.land, m.c, m.map, m.forest);
    expect(back.grassMax, before);
    expect(back.habitat, kinds);
    expect(back.nearWater, pa.nearWater);
    // Read off the forest now, the ground would differ.
    back.update(m.forest);
    for (final i in burnt) {
      expect(back.habitat[i], isNot(Habitat.forest));
      expect(back.grassMax[i], isNot(before[i]));
    }
  });

  test('animals drink from the sea', () {
    final m = _start(Preset.archipelago, 5);
    final pieces = m.map.piecesFor(0);
    for (var i = 0; i < _cells(m); i++) {
      if (pieces.id[i] < 0) continue;
      expect(
        m.pasture.drinkSteps[i],
        lessThan(NatureMap.unreached),
        reason: 'cell $i of island ${pieces.id[i]}',
      );
    }
    // Islands with no fresh water beside any of their cells: only the sea.
    final seaOnly = [
      for (var id = 0; id < pieces.cells.length; id++)
        if (!_freshBeside(m, pieces, id)) id,
    ];
    expect(seaOnly, isNotEmpty);
    // A hot spring is no bank: whoever drinks there has other water beside.
    final hot = _start(Preset.volcanicIsland, 5);
    expect(hot.land.water, contains(Water.hotSpring));
    for (var i = 0; i < _cells(hot); i++) {
      if (hot.pasture.drinkSteps[i] != 1) continue;
      expect(
        _around(
          i,
          hot.land.size,
        ).any((j) => hot.map.drinkable[j] || hot.map.sea[j]),
        isTrue,
        reason: 'cell $i drinks with no bank beside',
      );
    }
  });

  test('a year clears the grazing', () {
    final m = _start(Preset.steppe, _steppeSeed);
    m.pasture.graze[10] = 2;
    m.pasture.year(m.forest);
    expect(m.pasture.graze.every((g) => g == 0), isTrue);
  });

  test('no grass grows on lava stone or under ashfall', () {
    final m = _start(Preset.broadleaf, 1);
    final meadow = [
      for (var i = 0; i < _cells(m); i++)
        if (m.pasture.habitat[i] == Habitat.meadow) i,
    ].take(10).toList();
    expect(meadow, hasLength(10));
    final was = {for (final i in meadow) i: m.pasture.grassMax[i]};
    for (final i in meadow.take(5)) {
      m.forest.coverWithLava(i, 3);
    }
    for (final i in meadow.skip(5)) {
      m.forest.dropAsh(i, 3);
    }
    m.pasture.update(m.forest);
    for (final i in meadow) {
      expect(was[i], greaterThan(0));
      expect(m.pasture.grassMax[i], 0, reason: 'cell $i');
    }
    for (final i in meadow) {
      m.forest.lava[i] = 0;
      m.forest.ashfall[i] = 0;
    }
    m.pasture.update(m.forest);
    for (final i in meadow) {
      expect(m.pasture.grassMax[i], was[i], reason: 'cell $i');
    }
  });
}
