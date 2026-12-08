import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/land/woods.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

/// [p]'s land from seed 3, with its conditions and nature map.
({WorldLand land, StartConditions c, NatureMap map}) _world(Preset p) {
  final c = StartConditions.of(p);
  final land = World.create(c, 3).land;
  return (land: land, c: c, map: NatureMap(land));
}

/// FNV-1a of the trees of [tree], each written as `index:name;` in index
/// order: the same on every machine and every run.
int _fingerprint(List<Tree?> tree) {
  var h = 0x811c9dc5;
  final text = StringBuffer();
  for (var i = 0; i < tree.length; i++) {
    if (tree[i] != null) text.write('$i:${tree[i]!.name};');
  }
  for (final unit in text.toString().codeUnits) {
    h = ((h ^ unit) * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// The trees of seed 3 as creation grew them before [treeGround] was taken
/// out of [growWoods] (commit 79a62049): their fingerprint and count.
/// Steppe and tundra were refreshed for winding terraces on 2026-10-30.
const _treesBefore = {
  Preset.broadleaf: (0x5224af24, 3352),
  Preset.taiga: (0x1f9c656a, 4264),
  Preset.steppe: (0x36611a75, 369),
  Preset.desert: (0x483d843f, 252),
  Preset.tundra: (0xed5f48e9, 119),
};

/// The cells of [size] squared that share a side with [i], off the map
/// left out.
Iterable<int> _sides(int i, int size) sync* {
  final x = i % size, y = i ~/ size;
  if (x > 0) yield i - 1;
  if (x < size - 1) yield i + 1;
  if (y > 0) yield i - size;
  if (y < size - 1) yield i + size;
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

void main() {
  test('tree ground is where the creation grew trees', () {
    for (final MapEntry(key: p, value: (hash, count)) in _treesBefore.entries) {
      final (:land, :c, map: _) = _world(p);
      expect(
        (_fingerprint(land.tree), land.tree.where((t) => t != null).length),
        (hash, count),
        reason: '${p.name}: the woods moved',
      );
      final ground = treeGround(land, c);
      final mix = c.spec.treesOf(c.forest);
      final off = [
        for (var i = 0; i < land.tree.length; i++)
          if (mix.containsKey(land.tree[i]) && !ground[i]) i,
      ];
      expect(off, isEmpty, reason: '${p.name}: trees off the tree ground');
      expect(ground.where((g) => g).length, greaterThan(0), reason: p.name);
    }
  });

  test("the archipelago's walkers have one piece per island", () {
    final (:land, c: _, :map) = _world(Preset.archipelago);
    final size = land.size;
    final seen = List.filled(size * size, false);
    var islands = 0;
    for (var s = 0; s < size * size; s++) {
      if (seen[s] || !land.walkable(s)) continue;
      islands++;
      seen[s] = true;
      final queue = [s];
      for (var k = 0; k < queue.length; k++) {
        for (final j in _sides(queue[k], size)) {
          if (!seen[j] && land.walkable(j)) {
            seen[j] = true;
            queue.add(j);
          }
        }
      }
    }
    final pieces = map.piecesFor(0);
    expect(islands, greaterThan(1));
    expect(pieces.cells.length, islands);
    expect(pieces.open, everyElement(isFalse));
    expect(
      pieces.cells.fold(0, (a, b) => a + b),
      map.land.where((l) => l).length,
    );
    for (var i = 0; i < size * size; i++) {
      expect(pieces.id[i] >= 0, map.land[i], reason: 'cell $i');
    }
    final most = pieces.cells.reduce((a, b) => a > b ? a : b);
    expect(pieces.cells[pieces.largest], most);
    expect(pieces.cells.indexOf(most), pieces.largest);
  });

  test('swimmers join islands three cells apart', () {
    // Over 30 worlds the walkers have 6 to 14 pieces and the swimmers one
    // or two (2026-11-01): eight of them are enough to tell.
    final c = StartConditions.of(Preset.archipelago);
    for (var seed = 1; seed <= 8; seed++) {
      final m = NatureMap(World.create(c, seed).land);
      expect(
        m.piecesFor(3).cells.length,
        lessThan(m.piecesFor(0).cells.length),
        reason: 'seed $seed',
      );
    }
    final (land: _, c: _, :map) = _world(Preset.archipelago);
    final swimmers = map.piecesFor(3);
    expect(identical(map.piecesFor(3), swimmers), isTrue);

    final sea = map.piecesFor(Species.seaSwim);
    expect(sea.cells, [map.land.where((l) => l).length]);
    expect(sea.open, [true]);
    expect(sea.largest, 0);
    expect(sea.id, everyElement(0));
  });

  test('two valleys split by a ridge are two pieces for a swimmer', () {
    // A band two cells wide down the whole broadleaf map: a ridge, or a
    // lake for comparison.
    WorldLand banded(Water water) {
      final json = World.create(
        StartConditions.of(Preset.broadleaf),
        3,
      ).land.toJson();
      final size = json['size']! as int;
      final height = List<int>.of(json['height']! as List<int>);
      final waters = [for (final w in json['water']! as List) w as String];
      for (var y = 0; y < size; y++) {
        for (final x in [size ~/ 2, size ~/ 2 + 1]) {
          final i = y * size + x;
          height[i] = water == Water.none ? WorldLand.mountainFrom : 0;
          waters[i] = water.name;
        }
      }
      return WorldLand.fromJson({...json, 'height': height, 'water': waters});
    }

    /// Whether some row has the same piece just left and right of the band.
    bool joined(WorldLand land, int swim) {
      final pieces = NatureMap(land).piecesFor(swim);
      final size = land.size, x = size ~/ 2;
      for (var y = 0; y < size; y++) {
        final left = pieces.id[y * size + x - 1];
        if (left >= 0 && left == pieces.id[y * size + x + 2]) return true;
      }
      return false;
    }

    final ridge = banded(Water.none);
    expect(joined(ridge, 0), isFalse);
    expect(joined(ridge, 3), isFalse);
    final lake = banded(Water.lake);
    expect(joined(lake, 0), isFalse);
    expect(joined(lake, 3), isTrue);
  });

  test('the mainland is open', () {
    final (:land, c: _, :map) = _world(Preset.broadleaf);
    final pieces = map.piecesFor(0);
    expect(pieces.open[pieces.largest], isTrue);
    var onEdge = 0;
    for (var i = 0; i < land.size * land.size; i++) {
      if (!map.land[i]) {
        expect(map.edgeSteps[i], NatureMap.unreached, reason: 'cell $i');
      } else if (map.edge[i]) {
        expect(map.edgeSteps[i], 0, reason: 'cell $i');
        onEdge++;
      } else {
        expect(map.edgeSteps[i], greaterThan(0), reason: 'cell $i');
      }
    }
    expect(onEdge, greaterThan(0));
  });

  test('edge cells border the outside', () {
    for (final p in [Preset.broadleaf, Preset.archipelago]) {
      final (:land, c: _, :map) = _world(p);
      final size = land.size;
      var edges = 0;
      for (var i = 0; i < size * size; i++) {
        final border =
            land.inside[i] &&
            (_sides(i, size).length < 4 ||
                _sides(i, size).any((k) => !land.inside[k]));
        expect(map.edge[i], border, reason: '${p.name} cell $i');
        if (border) edges++;
      }
      expect(edges, greaterThan(0));
    }
  });

  test('steps to water are zero on water and one on the bank', () {
    for (final p in [Preset.broadleaf, Preset.archipelago, Preset.desert]) {
      final (:land, c: _, :map) = _world(p);
      final size = land.size;
      bool wet(int i) => map.fresh[i] || map.sea[i];
      var banks = 0;
      for (var i = 0; i < size * size; i++) {
        if (wet(i)) {
          expect(map.waterSteps[i], 0, reason: '${p.name} cell $i');
        } else if (_around(i, size).any(wet)) {
          expect(map.waterSteps[i], 1, reason: '${p.name} cell $i');
          if (map.land[i]) banks++;
        } else {
          expect(map.waterSteps[i], greaterThan(1), reason: '${p.name} $i');
        }
      }
      expect(banks, greaterThan(0), reason: p.name);
    }
  });

  test('a hot spring is fresh but not drinkable, and a marsh is land', () {
    var hot = 0, marsh = 0, coast = 0;
    for (final p in [
      Preset.volcanicIsland,
      Preset.marsh,
      Preset.broadleaf,
      Preset.archipelago,
    ]) {
      final (:land, c: _, :map) = _world(p);
      expect(map.size, land.size);
      for (var i = 0; i < land.size * land.size; i++) {
        final w = land.water[i];
        expect(map.land[i], land.walkable(i), reason: '${p.name} $i');
        expect(map.sea[i], w == Water.sea, reason: '${p.name} $i');
        expect(map.fresh[i], switch (w) {
          Water.lake ||
          Water.river ||
          Water.stream ||
          Water.spring ||
          Water.hotSpring => true,
          _ => false,
        }, reason: '${p.name} $i');
        expect(
          map.drinkable[i],
          map.fresh[i] && w != Water.hotSpring,
          reason: '${p.name} $i',
        );
        expect(
          map.coast[i],
          map.land[i] && _around(i, land.size).any((k) => map.sea[k]),
          reason: '${p.name} $i',
        );
        if (w == Water.hotSpring) hot++;
        if (w == Water.marsh && map.land[i]) marsh++;
        if (map.coast[i]) coast++;
      }
    }
    expect(hot, greaterThan(0));
    expect(marsh, greaterThan(0));
    expect(coast, greaterThan(0));
  });
}
