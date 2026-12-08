import 'dart:math' as math;

import '../preset.dart';
import '../world_land.dart';
import 'lakes.dart';
import 'land_grid.dart';

/// [count] hot springs on the upper slopes below the mountains, apart from
/// each other; on the plain where the land has no slopes.
void hotSprings(LandGrid g, int count) {
  if (count == 0) return;
  final reach = g.largestDry();
  var pool = [
    for (final i in g.all)
      if (reach[i] && g.box[i] && g.height[i] >= _slope) i,
  ];
  // Only a land with fewer than `count` such slopes falls back to the
  // plain; the volcano's cone has them in plenty.
  if (pool.length < count) {
    pool = [
      for (final i in g.all)
        if (reach[i]) i,
    ];
  }
  final springs = g.pickApart(pool, count, g.far(6));
  for (final i in springs) {
    g.pour(i, Water.hotSpring);
  }
  g.order(springs);
}

/// A lake in the crater at the top of the land: the highest cells round
/// the summit, its water standing a step below the lowest of its rim.
void craterLake(LandGrid g) {
  var summit = -1;
  for (final i in g.all) {
    if (g.water[i] != Water.none) continue;
    if (summit < 0 || g.hv[i] > g.hv[summit]) summit = i;
  }
  if (summit < 0) return;
  final want = g.presetSize(_craterCells);
  final taken = List.filled(g.cellCount, false);
  final lake = <int>[];
  final queue = CostQueue()..add(-g.hv[summit], summit);
  while (lake.length < want && !queue.isEmpty) {
    final (_, c) = queue.removeFirst();
    if (taken[c]) continue;
    taken[c] = true;
    lake.add(c);
    for (final k in g.sides[c]) {
      if (!taken[k] && g.inside[k] && g.water[k] == Water.none) {
        queue.add(-g.hv[k], k);
      }
    }
  }
  final rim = [
    for (final i in lake)
      for (final k in g.sides[i])
        if (!taken[k] && g.water[k] == Water.none) g.height[k],
  ];
  final level = rim.isEmpty ? 0 : math.max(0, rim.reduce(math.min) - 1);
  for (final i in lake) {
    g.mountain[i] = false;
    g.pour(i, Water.lake);
    g.height[i] = level;
  }
  g.order(lake);
}

/// [count] oases, each a small lake on the plain: the first by the
/// springs already there, the rest on the plain far from the mountains,
/// apart from the springs and each other.
void oases(LandGrid g, int count) {
  if (count == 0) return;
  final springs = [
    for (final i in g.all)
      if (g.water[i] == Water.spring) i,
  ];
  final apart = g.far(8);
  final seeds = <int>[
    for (final s in springs.take(count))
      ...g.rank(g.sides[s].where((k) => g.dry(k) && g.box[k])).take(1),
  ];
  if (seeds.length < count) {
    final fromMountains = g.fromMountains();
    final near = g.len(3);
    final reach = g.largestDry();
    bool plain(int i, int highest) =>
        reach[i] &&
        g.box[i] &&
        g.height[i] <= highest &&
        (fromMountains[i] < 0 || fromMountains[i] > near) &&
        [...springs, ...seeds].every((s) => g.distance(i, s) >= apart);
    var pool = [
      for (final i in g.all)
        if (plain(i, 1)) i,
    ];
    if (pool.length < count - seeds.length) {
      pool = [
        for (final i in g.all)
          if (plain(i, 3)) i,
      ];
    }
    seeds.addAll(g.pickApart(pool, count - seeds.length, apart));
  }
  final oasisOf = List.filled(g.cellCount, -1);
  for (var id = 0; id < seeds.length; id++) {
    final seed = seeds[id];
    if (!g.dry(seed)) continue;
    final lake = g.flood(
      seed,
      g.presetSize(_oasisCells),
      (k) => g.dry(k) && g.box[k] && g.clearAround(k, oasisOf, 1, except: id),
      round: lakeRound,
    );
    for (final i in lake) {
      oasisOf[i] = id;
      g.pour(i, Water.lake);
    }
    g.order(g.spread(seed, Water.lake));
  }
}

/// The lowest height step of the slopes hot springs rise on.
const _slope = 2;

/// The size of a crater lake, in cells of a new map.
const _craterCells = Span(6, 12);

/// The size of the lake of an oasis, in cells of a new map.
const _oasisCells = Span(4, 12);
