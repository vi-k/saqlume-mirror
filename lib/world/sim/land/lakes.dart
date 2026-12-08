import 'dart:math' as math;

import '../preset.dart';
import '../world_land.dart';
import 'land_grid.dart';

/// Lays a lake district: as many lakes as [water] counts, one of them
/// large and the rest smaller, together covering its share of the map;
/// islands left in the largest; and river channels joining the
/// lakes into a few systems.
///
/// Each lake rises from the lowest ground with room for it, the largest
/// first, and keeps a strip of shore from the sea and from the other
/// lakes. A channel runs from a lake to the nearest lake of another system
/// and never back into its own, so the systems stay trees of water with no
/// ring that shuts land in. Rivers laid after the lakes may still split the
/// land; only a walkable piece of 400 cells is kept whole.
void lakeDistrict(LandGrid g, WaterSpec water) {
  final count = g.count(water.lakes);
  if (count == 0) return;
  final cover = (water.lakeShare * g.all.length).round();
  final sizes = _lakeSizes(g, water.lakeCells, count, cover);
  final shore = math.max(1, (_shore * g.presetScale).round());
  final fromSea = g.steps([
    for (final i in g.all)
      if (g.water[i] == Water.sea) i,
  ], (k) => g.inside[k]);
  bool offSea(int i) => fromSea[i] < 0 || fromSea[i] > shore;
  bool roomy(int i) =>
      g.dry(i) &&
      g.box[i] &&
      offSea(i) &&
      g.u(i).abs() < g.ra - g.far(4) &&
      g.v(i).abs() < g.rb - g.far(4);

  final lakeOf = List.filled(g.cellCount, -1);
  final lakes = <List<int>>[];
  var fromLakes = List.filled(g.cellCount, -1);
  final low = g.rank(g.all);
  final islandFrom = g.presetArea(_islandLake);
  for (final size in sizes) {
    // Room for the whole lake around its seed, else for a part of it.
    final reach = shore + 1 + math.sqrt(size / math.pi).round();
    bool clear(int i, int r) => fromLakes[i] < 0 || fromLakes[i] > r;
    var seed = -1;
    for (final r in [reach, shore + 1]) {
      for (final s in low) {
        if (roomy(s) && clear(s, r)) {
          seed = s;
          break;
        }
      }
      if (seed >= 0) break;
    }
    if (seed < 0) break;
    final id = lakes.length;
    final body = g.flood(
      seed,
      size,
      (k) => g.dry(k) && g.box[k] && offSea(k) && clear(k, shore),
      round: lakeRound,
    );
    final island = body.length >= islandFrom
        ? _island(g, body, g.presetSize(_islandCells))
        : const <int>[];
    final lake = [
      for (final i in body)
        if (!island.contains(i)) i,
    ];
    for (final i in lake) {
      lakeOf[i] = id;
      g.pour(i, Water.lake);
    }
    lakes.add(lake);
    g.order(g.spread(seed, Water.lake));
    fromLakes = g.steps([for (final l in lakes) ...l], (_) => true);
  }
  _channels(g, lakes, lakeOf, (lakes.length / _lakesPerSystem).floor());
}

/// The sizes of [count] lakes of [cells] together [cover] cells, largest
/// first: the first large, the others sharing the rest by weights that
/// make most of them small.
List<int> _lakeSizes(LandGrid g, Span cells, int count, int cover) {
  final least = g.presetArea(cells.low);
  final most = g.presetArea(cells.high);
  final first = math.min(
    math.min(most, cover),
    g.presetSize(Span(_firstLake, cells.high)),
  );
  final weights = [
    for (var k = 1; k < count; k++) 0.05 + math.pow(g.random.next(), 2),
  ];
  return [first, ...shareOut(cover - first, weights, least, most)]
    ..sort((a, b) => b.compareTo(a));
}

/// Up to [size] cells of [lake], on its highest ground away from its
/// shore and off its first cell, to be left dry as an island; none if
/// leaving them would part the lake.
List<int> _island(LandGrid g, List<int> lake, int size) {
  final inLake = List.filled(g.cellCount, false);
  for (final i in lake) {
    inLake[i] = true;
  }
  final fromShore = g.steps([
    for (final i in lake)
      for (final k in g.sides[i])
        if (!inLake[k]) k,
  ], (k) => inLake[k]);
  bool deep(int i) =>
      inLake[i] && i != lake.first && fromShore[i] > _islandShore;
  final pool = lake.where(deep).toList();
  if (pool.isEmpty) return const [];
  var top = pool.first;
  for (final i in pool) {
    if (g.hv[i] > g.hv[top] || (g.hv[i] == g.hv[top] && i < top)) top = i;
  }
  final taken = List.filled(g.cellCount, false);
  final island = <int>[];
  final queue = CostQueue()..add(-g.hv[top], top);
  while (island.length < size && !queue.isEmpty) {
    final (_, c) = queue.removeFirst();
    if (taken[c]) continue;
    taken[c] = true;
    island.add(c);
    for (final k in g.sides[c]) {
      if (!taken[k] && deep(k)) queue.add(-g.hv[k], k);
    }
  }
  // The water left round the island must stay one lake.
  final round = g.steps([lake.first], (k) => inLake[k] && !taken[k]);
  final joined = lake.where((i) => round[i] >= 0).length;
  return joined == lake.length - island.length ? island : const [];
}

/// Joins the [lakes] by river channels until no more than [systems]
/// systems of water are left, if they can be joined so: a channel runs
/// from a lake, over dry ground off the sea and the edge, to the nearest
/// lake of another system. [lakeOf] holds the lake of every cell, -1 for
/// none.
void _channels(
  LandGrid g,
  List<List<int>> lakes,
  List<int> lakeOf,
  int systems,
) {
  final systemOf = [for (var k = 0; k < lakes.length; k++) k];
  int find(int k) {
    var r = k;
    while (systemOf[r] != r) {
      r = systemOf[r];
    }
    return r;
  }

  bool nearOut(int i) =>
      g.edge[i] || g.sides[i].any((k) => g.water[k] == Water.sea);
  var left = lakes.length;
  for (var k = 0; k < lakes.length && left > systems; k++) {
    final own = find(k);
    bool other(int c) => lakeOf[c] >= 0 && find(lakeOf[c]) != own;
    final way = g.path(
      lakes[k],
      other,
      (c) => other(c) || (g.dry(c) && g.box[c] && !nearOut(c)),
    );
    if (way.isEmpty) continue;
    final channel = [
      for (final c in way)
        if (g.water[c] == Water.none) c,
    ];
    for (final c in channel) {
      g.pour(c, Water.river);
    }
    g.order(channel);
    systemOf[find(lakeOf[way.last])] = own;
    left--;
  }
}

/// Lays marsh on [share] of the land: the low ground by the water, the
/// lowest first, spreading from the shores of the sea, the lakes and the
/// running water over dry ground that no river has silted.
void marshes(LandGrid g, double share) {
  if (share <= 0) return;
  final land = g.all.where((i) => g.water[i] == Water.none).length;
  final want = (share * land).round();
  bool wet(int k) => switch (g.water[k]) {
    Water.sea || Water.lake || Water.river || Water.stream => true,
    _ => false,
  };
  bool open(int k) => g.dry(k) && !g.silt[k];
  final taken = List.filled(g.cellCount, false);
  final queue = CostQueue();
  for (final i in g.all) {
    if (open(i) && g.sides[i].any(wet)) queue.add(g.hv[i], i);
  }
  final marsh = <int>[];
  while (marsh.length < want && !queue.isEmpty) {
    final (_, c) = queue.removeFirst();
    if (taken[c]) continue;
    taken[c] = true;
    marsh.add(c);
    for (final k in g.sides[c]) {
      if (!taken[k] && open(k)) queue.add(g.hv[k], k);
    }
  }
  for (final i in marsh) {
    g.pour(i, Water.marsh);
  }
  g.order(marsh);
}

/// How round a lake keeps against the lie of the land: see
/// `LandGrid.flood`.
const lakeRound = 0.12;

/// The narrowest shore between two lakes, or a lake and the sea, in cells
/// of a new map.
const _shore = 2;

/// The least cells of a new map the first, largest lake of a district
/// takes.
const _firstLake = 200;

/// How many lakes a district has to a system of water joined by channels,
/// at the most.
const _lakesPerSystem = 5;

/// The least cells of a new map of a lake that has an island.
const _islandLake = 100;

/// The size of an island in a lake, in cells of a new map.
const _islandCells = Span(4, 12);

/// How many cells of water at least lie between an island and the shore
/// of its lake.
const _islandShore = 2;
