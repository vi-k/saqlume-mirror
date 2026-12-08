import 'dart:math' as math;

import '../preset.dart';
import '../start_conditions.dart';
import '../world_land.dart';
import 'delta.dart';
import 'lakes.dart';
import 'land_grid.dart';
import 'springs.dart';

/// Pours the water of the conditions [c] over land already raised and
/// opened by passes, the sea already laid along the edge on [seaSide] of
/// `v` (-1 above, 1 below, 0 for none): lakes in the low ground, then
/// rivers, streams and springs, hot springs and a crater lake, the
/// floods' silt and the marsh, as many and as much of each as the
/// preset's water says. The order of the water, and the cells under it,
/// are set on [g].
///
/// Rivers run into the sea, another river or past the edge of the land,
/// through a lake on the way, as wide as the preset's water says; where
/// the sea lies along an edge they run into the sea or another river,
/// never past the edge. A delta splits into arms instead. Streams end in
/// any water or at the edge. A lake district joins its lakes by channels.
/// In the desert the streams are snowmelt that stays by the mountains, its
/// springs lie far from them, and its lakes are its oases. Snowmelt comes
/// from the preset's snow line up.
void pourWater(LandGrid g, StartConditions c, {int seaSide = 0}) {
  final water = c.spec.water.of(c.water);
  final desert = c.preset == Preset.desert;
  if (water.lakeShare > 0) {
    lakeDistrict(g, water);
  } else if (water.oases.high == 0) {
    _lakes(g, water);
  }
  if (water.deltaArms.high > 0) {
    delta(g, water, seaSide);
  } else {
    _rivers(g, g.count(water.rivers), water.riverWidth, toSea: seaSide != 0);
  }
  if (desert) {
    _melt(g, g.count(water.streams), c.spec.snowFrom);
    _desertSprings(g, g.count(water.springs));
  } else {
    _streams(
      g,
      g.count(water.streams),
      snowFrom: water.snowmelt ? c.spec.snowFrom : null,
    );
    _springs(g, g.count(water.springs));
  }
  if (water.oases.high > 0) oases(g, g.count(water.oases));
  if (water.hotSprings.high > 0) {
    hotSprings(g, g.countOfOne(water.hotSprings));
  }
  if (water.craterLake) craterLake(g);
  floodplain(g, water.floodShare);
  marshes(g, water.marshShare);
}

/// Where running water may end: the sea, a lake, a river or a stream, or
/// the edge of the land.
bool _out(LandGrid g, int c) =>
    g.edge[c] ||
    switch (g.water[c]) {
      Water.sea || Water.lake || Water.river || Water.stream => true,
      _ => false,
    };

/// Lakes in the low ground, as many as [water] has and each as large.
/// Lakes keep shore between them and off the sea.
void _lakes(LandGrid g, WaterSpec water) {
  final count = g.count(water.lakes);
  if (count == 0) return;
  final lakeOf = List.filled(g.cellCount, -1);
  final shore = g.len(2);
  // Seeds as far apart as room for all of them allows.
  final reach = math.max(
    shore + 1,
    math.min(g.len(6), (math.sqrt(g.all.length / count) / 2).floor()),
  );
  final fromSea = g.steps([
    for (final i in g.all)
      if (g.water[i] == Water.sea) i,
  ], (k) => g.inside[k]);
  bool offSea(int i) => fromSea[i] < 0 || fromSea[i] > shore;
  var made = 0;
  for (final s in g.rank(g.all)) {
    if (made == count) break;
    if (!g.dry(s) ||
        !g.box[s] ||
        !offSea(s) ||
        g.u(s).abs() >= g.ra - g.far(4) ||
        g.v(s).abs() >= g.rb - g.far(4) ||
        !g.clearAround(s, lakeOf, reach)) {
      continue;
    }
    final id = made++;
    final lake = g.flood(
      s,
      g.presetSize(water.lakeCells),
      (k) =>
          g.dry(k) &&
          g.box[k] &&
          offSea(k) &&
          g.clearAround(k, lakeOf, shore, except: id),
    );
    for (final i in lake) {
      lakeOf[i] = id;
      g.pour(i, Water.lake);
    }
    g.order(g.spread(s, Water.lake));
  }
}

/// Cells running water may spring from, [count] of them, at least [apart]
/// from each other: at the foot of the mountains, those [prefer] picks
/// first, else on the highest dry ground. With [far] they are the ones
/// farthest from where water leaves the land, or from the cells [leaves]
/// names where it is given.
///
/// Where the foot of the mountains has no room for all of them [apart],
/// the rest spring from the high ground; see [_pickFrom].
List<int> _sources(
  LandGrid g,
  int count,
  double apart, {
  bool far = false,
  bool Function(int)? prefer,
  bool Function(int)? leaves,
}) {
  if (count == 0) return const [];
  final fromOut = g.steps([
    for (final i in g.all)
      if ((leaves ?? (c) => _out(g, c))(i)) i,
  ], g.open);
  bool spring(int i) => g.dry(i) && !_out(g, i) && fromOut[i] > 0;
  List<int> farthest(List<int> pool) {
    if (!far) return pool;
    final sorted = pool.toList()
      ..sort((a, b) {
        final by = fromOut[b].compareTo(fromOut[a]);
        return by != 0 ? by : a.compareTo(b);
      });
    return sorted.take(math.max(count, (sorted.length * 0.3).ceil())).toList();
  }

  final feet = [
    for (final i in g.all)
      if (g.foot(i) && spring(i)) i,
  ];
  final high = g.rank([
    for (final i in g.all)
      if (g.box[i] && spring(i)) i,
  ]);
  final pools = [
    if (prefer != null) farthest(feet.where(prefer).toList()),
    farthest(feet),
    farthest(high.sublist(high.length - high.length ~/ 5)),
  ];
  final picked = _pickFrom(g, pools, count, apart);
  if (!far || leaves == null) return picked;
  // A mountain foot can be near the sea even when the route around its
  // ridge is long. Keep valid choices stable, but retry near-shore sources
  // using distance across the land rather than the walk around mountains.
  final direct = g.steps([
    for (final i in g.all)
      if (leaves(i)) i,
  ], (i) => g.inside[i]);
  final inland = direct.reduce(math.max) / 4;
  bool farInland(int i) => direct[i] >= inland;
  if (picked.every(farInland)) return picked;
  return _pickFrom(
    g,
    [
      for (final pool in pools) pool.where(farInland).toList(),
      high.where(farInland).toList(),
    ],
    count,
    apart,
  );
}

/// Up to [count] cells of [pools], at least [apart] from each other: from
/// the first pool while it has room, then from the next. Where none has
/// room for all of them, they draw closer, down to [_closest] of [apart].
List<int> _pickFrom(
  LandGrid g,
  List<List<int>> pools,
  int count,
  double apart,
) {
  final picked = <int>[];
  for (final spacing in [apart, apart * 0.75, apart * _closest]) {
    for (final pool in pools) {
      if (picked.length == count) return picked;
      picked.addAll(
        g.pickApart(
          [
            for (final i in pool)
              if (picked.every((p) => g.distance(i, p) >= spacing)) i,
          ],
          count - picked.length,
          spacing,
        ),
      );
    }
  }
  return picked;
}

/// How close, against their spacing, sources and springs draw where the
/// land has no room for all of them at it.
const _closest = 0.5;

/// Running water of [kind] from each of [sources] down the cheapest way to
/// where water may end, or to where [end] says it ends, [width] cells
/// wide.
void _run(
  LandGrid g,
  List<int> sources,
  Water kind, {
  bool Function(int)? end,
  int width = 1,
}) {
  for (final s in sources) {
    if (g.water[s] != Water.none) continue;
    final way = g.path(
      [s],
      end ?? (c) => _out(g, c),
      (k) => g.open(k) && (g.water[k] == Water.none || _out(g, k)),
    );
    final run = [
      for (final k in way)
        if (g.water[k] == Water.none) k,
      ...widen(g, way, width),
    ];
    for (final k in run) {
      g.pour(k, kind);
    }
    g.order(run);
  }
}

/// [count] rivers [width] cells wide from far inland down to the sea,
/// another river or the edge; a lake on the way they run through. Rivers
/// [toSea] spring far from the sea and end only in it or in another
/// river, which runs there too.
void _rivers(LandGrid g, int count, int width, {bool toSea = false}) {
  _run(
    g,
    _sources(
      g,
      count,
      g.far(12),
      far: true,
      leaves: toSea ? (c) => g.water[c] == Water.sea : null,
    ),
    Water.river,
    end: (c) =>
        (!toSea && g.edge[c]) ||
        g.water[c] == Water.sea ||
        g.water[c] == Water.river,
    width: width,
  );
}

/// [count] streams, one cell wide, from the foot of the mountains; when
/// they are snowmelt, from below the snow lying from step [snowFrom] up
/// first.
void _streams(LandGrid g, int count, {int? snowFrom}) {
  final fromSnow = snowFrom == null ? null : _fromSnow(g, snowFrom);
  _run(
    g,
    _sources(
      g,
      count,
      g.far(8),
      prefer: fromSnow == null
          ? null
          : (i) => fromSnow[i] >= 0 && fromSnow[i] <= g.len(3),
    ),
    Water.stream,
  );
}

/// [count] springs on the low plain, apart from each other; where it has
/// no room for all of them, the rest on higher ground, and then closer.
void _springs(LandGrid g, int count) {
  if (count == 0) return;
  final reach = g.largestDry();
  final pools = [
    [
      for (final i in g.all)
        if (reach[i] && g.box[i] && g.height[i] <= 1) i,
    ],
    [
      for (final i in g.all)
        if (reach[i]) i,
    ],
  ];
  final springs = _pickFrom(g, pools, count, g.far(8));
  for (final i in springs) {
    g.pour(i, Water.spring);
  }
  g.order(springs);
}

/// Steps from every cell to the nearest mountain under snow, which lies
/// from step [snowFrom] up.
List<int> _fromSnow(LandGrid g, int snowFrom) => g.steps([
  for (var i = 0; i < g.cellCount; i++)
    if (g.mountain[i] && g.height[i] >= snowFrom) i,
], (_) => true);

/// Up to [count] streams of snowmelt along the foot of the mountains, never
/// more than three cells from them, below snow lying from step [snowFrom]
/// up. On a larger map the distances grow.
void _melt(LandGrid g, int count, int snowFrom) {
  final near = g.len(3);
  final fromMountains = g.fromMountains();
  final fromSnow = _fromSnow(g, snowFrom);
  bool foothill(int i) =>
      g.open(i) &&
      g.water[i] == Water.none &&
      fromMountains[i] >= 1 &&
      fromMountains[i] <= near;

  // Snowmelt only: no snow near a mountain foot, no stream.
  final feet = [
    for (final i in g.all)
      if (g.foot(i) && fromSnow[i] >= 0 && fromSnow[i] <= near) i,
  ];
  final apart = g.far(6);
  final melted = <int>[];
  for (var m = 0; m < count; m++) {
    final pool = [
      for (final i in feet)
        if (g.water[i] == Water.none &&
            melted.every((w) => g.distance(i, w) > apart))
          i,
    ];
    if (pool.isEmpty) break;
    final length = g.between(3, 7, g.len);
    var at = pool[g.random.nextInt(pool.length)];
    final stream = [at];
    g.pour(at, Water.stream);
    // Down along the foot, never beside its own earlier cells, so it
    // stays one cell wide.
    while (stream.length < length) {
      final from = at;
      final next = g.rank([
        for (final k in g.sides[from])
          if (foothill(k) &&
              g.sides[k].every((j) => j == from || g.water[j] != Water.stream))
            k,
      ]);
      if (next.isEmpty) break;
      at = next.first;
      stream.add(at);
      g.pour(at, Water.stream);
    }
    melted.addAll(stream);
    g.order(stream);
  }
}

/// [count] springs on the plain, as far from the mountains as the plain
/// goes where it has room for them, apart from each other.
void _desertSprings(LandGrid g, int count) {
  if (count == 0) return;
  final near = g.len(3);
  final fromMountains = g.fromMountains();
  final reach = g.largestDry();
  bool clear(int i) => fromMountains[i] < 0 || fromMountains[i] > near;
  bool plain(int i, int highest) =>
      reach[i] && g.box[i] && g.height[i] <= highest && clear(i);
  var pool = [
    for (final i in g.all)
      if (plain(i, 1)) i,
  ];
  if (pool.isEmpty) {
    pool = [
      for (final i in g.all)
        if (plain(i, 3)) i,
    ];
  }
  if (pool.isEmpty) {
    pool = [
      for (final i in g.all)
        if (g.dry(i)) i,
    ];
  }
  if (pool.isEmpty) return;
  // The springs lie in the farthest part of the plain from the mountains.
  final farthest = pool.map((i) => fromMountains[i]).reduce(math.max);
  final enough = math.max(g.len(4), (farthest * 0.7).ceil());
  final far = [
    for (final i in pool)
      if (fromMountains[i] < 0 || fromMountains[i] >= enough) i,
  ];
  final apart = g.far(8);
  final springs = g.pickApart(far.isEmpty ? pool : far, count, apart);
  if (springs.length < count) {
    // Too few far out: the rest anywhere on the plain, still apart.
    springs.addAll(
      g.pickApart(
        [
          for (final i in pool)
            if (springs.every((s) => g.distance(i, s) >= apart)) i,
        ],
        count - springs.length,
        apart,
      ),
    );
  }
  for (final i in springs) {
    g.pour(i, Water.spring);
  }
  g.order(springs);
}
