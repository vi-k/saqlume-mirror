import 'dart:math' as math;

import '../preset.dart';
import '../start_conditions.dart';
import '../world_land.dart';
import 'land_grid.dart';

/// The tree on each cell, null where none stands, and whether each cell
/// carries berries.
typedef Woods = ({List<Tree?> tree, List<bool> berries});

/// Grows the preset's woods on the land, by the conditions [c], on the
/// cells [ground] leaves as meadow and on the marsh.
///
/// The forest takes the preset's share of the land without mountains, a
/// marsh counted as land: trees stand on its hummocks. Trees stand below
/// the tree line and the snow. In the desert they stand only round the
/// oases and the spring, in their sand too, and in the steppe only by the
/// water; there they spread out from it, the nearest first. Species that
/// stand by the water take the cells nearest it; the others lie in
/// patches: the forest is cut into areas grown from scattered seeds, and
/// each species takes whole areas until it has its share, spruce and fir
/// the highest areas first.
///
/// Scrub and reeds, where the preset has them, take their share of the
/// land beside the forest. Berries grow on the edge of the woods and under
/// trees that bear no fruit of their own; the tundra's over its open land.
/// Where the forest is set to nothing, no tree of the mix grows, but the
/// scrub, the reeds and the berries do.
///
/// The forest stands only on the cells [treeGround] gives for the land.
Woods growWoods(LandGrid g, StartConditions c, List<Ground> ground) {
  final spec = c.spec;
  final tree = List<Tree?>.filled(g.cellCount, null);
  final berries = List.filled(g.cellCount, false);
  final share = spec.forest.of(c.forest);

  final mix = spec.treesOf(c.forest);
  final near = _nearWater(g.n);
  final fromWater = _fromWater(g.n, g.inside, g.water);
  bool byWater(int i) => fromWater[i] >= 0 && fromWater[i] <= near;
  // Nothing grows on the snow.
  bool thawed(int i) => g.height[i] < spec.snowFrom;
  final stands = _stands(c, g.height, g.water, ground);
  final fromGrove = _fromGroves(c.preset, g.n, g.inside, g.water);
  final onGround = _treeGround(g.n, g.inside, stands, fromGrove);
  final eligible = [
    for (final i in g.all)
      if (onGround[i]) i,
  ];
  final land = g.all
      .where(
        (i) =>
            !g.mountain[i] &&
            (g.water[i] == Water.none || g.water[i] == Water.marsh),
      )
      .length;
  final want = share <= 0
      ? 0
      : math.min((share * land).round(), eligible.length);

  // The species of the water take the cells nearest it.
  bool waterside(Tree t) => t.byWater || spec.waterside.contains(t);
  final wet = {
    for (final e in mix.entries)
      if (waterside(e.key)) e.key: e.value,
  };
  final rest = {
    for (final e in mix.entries)
      if (!waterside(e.key)) e.key: e.value,
  };
  final wetWant = (want * wet.values.fold(0, (a, b) => a + b) / 100).round();
  final shore = ranked([
    for (final i in eligible)
      if (byWater(i)) i,
  ], (i) => -fromWater[i] - g.random.next() * _shoreJitter);
  final wetCells = shore.take(wetWant).toList();
  final quotas = _quotas(wet, wetCells.length);
  var k = 0;
  for (final MapEntry(key: t, value: count) in quotas.entries) {
    for (final i in wetCells.skip(k).take(count)) {
      tree[i] = t;
    }
    k += count;
  }

  // The rest of the forest lies where the patches of the noise are high;
  // groves spread out from their water, the nearest first.
  if (rest.isNotEmpty && want > wetCells.length) {
    final forest = ranked(
      [
        for (final i in eligible)
          if (tree[i] == null) i,
      ],
      fromGrove == null
          ? (i) => g.n3[i] * 0.6 + g.random.next() * 0.4
          : (i) => -fromGrove[i] - g.random.next() * _shoreJitter,
    ).take(want - wetCells.length);
    _patches(g, forest.toList()..sort(), rest, tree, spec.spruceFrom);
  }

  final dryLand = g.all.where((i) => g.water[i] == Water.none).length;
  bool open(int i) =>
      tree[i] == null && g.dry(i) && ground[i] == Ground.meadow && thawed(i);

  // Scrub away from the woods, in thickets.
  final scrub = ranked([
    for (final i in g.all)
      if (open(i)) i,
  ], (i) => (1 - g.n3[i]) * 0.5 + g.random.next() * 0.5);
  for (final i in scrub.take((spec.shrubLand * dryLand).round())) {
    tree[i] = Tree.shrub;
  }

  // Reeds on the edge of the water.
  final reeds = ranked([
    for (final i in g.all)
      if (tree[i] == null &&
          !g.mountain[i] &&
          thawed(i) &&
          byWater(i) &&
          (g.water[i] == Water.marsh ||
              (g.water[i] == Water.none && ground[i] != Ground.rock)))
        i,
  ], (i) => -fromWater[i] - g.random.next() * _shoreJitter);
  for (final i in reeds.take((spec.reedLand * dryLand).round())) {
    tree[i] = Tree.reed;
  }

  if (spec.berries > 0) {
    _berries(g, c, ground, tree, berries, stands, byWater);
  }
  return (tree: tree, berries: berries);
}

/// Whether a tree of the forest can stand on each cell of [land] grown by
/// the conditions [c]: the cells [growWoods] plants the forest on, before it
/// takes its share of them.
///
/// That is inside, below the mountains, the preset's tree line and its
/// snow, on meadow or on the marsh, and in the desert on the sand too; in
/// the desert only on land joined to an oasis or a spring, in the steppe
/// only on land joined to any water but the sea. One entry per cell, in
/// the order of [WorldLand]'s lists.
List<bool> treeGround(WorldLand land, StartConditions c) => _treeGround(
  land.size,
  land.inside,
  _stands(c, land.height, land.water, land.ground),
  _fromGroves(c.preset, land.size, land.inside, land.water),
);

/// Whether a species of the water ([Tree.byWater] or the preset's
/// [PresetSpec.waterside]) stands on each cell of [land]: within so many
/// steps of any water, the marsh too, side to side over the inside, as
/// [growWoods] stands them. One entry per cell, in the order of
/// [WorldLand]'s lists.
List<bool> waterTreeGround(WorldLand land) {
  final near = _nearWater(land.size);
  final fromWater = _fromWater(land.size, land.inside, land.water);
  return [for (final s in fromWater) s >= 0 && s <= near];
}

/// The most steps from the water a species of the water stands on a map
/// [n] across: [_waterReach] cells of the v4 sketch, grown with the map.
int _nearWater(int n) => (_waterReach * (n / WorldLand.baseSize)).round();

/// Steps from every water but none, side to side over the [inside] of a
/// map [n] across; -1 where the walk does not reach.
List<int> _fromWater(int n, List<bool> inside, List<Water> water) {
  final steps = List.filled(n * n, -1);
  final queue = <int>[];
  for (var i = 0; i < n * n; i++) {
    if (inside[i] && water[i] != Water.none) {
      steps[i] = 0;
      queue.add(i);
    }
  }
  for (var k = 0; k < queue.length; k++) {
    final c = queue[k];
    final x = c % n, y = c ~/ n;
    for (final j in [
      if (x > 0) c - 1,
      if (x < n - 1) c + 1,
      if (y > 0) c - n,
      if (y < n - 1) c + n,
    ]) {
      if (steps[j] < 0 && inside[j]) {
        steps[j] = steps[c] + 1;
        queue.add(j);
      }
    }
  }
  return steps;
}

/// [treeGround] on a map [n] across: the inside cells where a tree
/// [stands] and, where [fromGrove] is given, that its walk reaches.
List<bool> _treeGround(
  int n,
  List<bool> inside,
  bool Function(int) stands,
  List<int>? fromGrove,
) => [
  for (var i = 0; i < n * n; i++)
    inside[i] && stands(i) && (fromGrove == null || fromGrove[i] >= 0),
];

/// Whether a tree of the forest of the conditions [c] stands on a cell, by
/// its [height], [water] and [ground] alone: below the mountains, the tree
/// line and the snow, on meadow, in the desert on sand too, or on a marsh.
bool Function(int) _stands(
  StartConditions c,
  List<int> height,
  List<Water> water,
  List<Ground> ground,
) {
  final spec = c.spec;
  final below = spec.treesBelow;
  // The palms of the oases stand in the sand round them.
  final onSand = c.preset == Preset.desert;
  // A cell of dry land or marsh is a mountain exactly from
  // [WorldLand.mountainFrom] up, while creation grows the woods and after.
  return (i) =>
      height[i] < WorldLand.mountainFrom &&
      (below == null || height[i] < below) &&
      // Nothing grows on the snow.
      height[i] < spec.snowFrom &&
      switch (water[i]) {
        Water.none =>
          ground[i] == Ground.meadow || (onSand && ground[i] == Ground.sand),
        Water.marsh => true,
        _ => false,
      };
}

/// Steps over the inside of a map [n] across from the water the trees of
/// [preset] stand round, side to side, -1 where the walk does not reach;
/// null where the preset's trees stand anywhere. See [_groves].
List<int>? _fromGroves(
  Preset preset,
  int n,
  List<bool> inside,
  List<Water> water,
) {
  final groves = _groves(preset);
  if (groves == null) return null;
  final steps = List.filled(n * n, -1);
  final queue = <int>[];
  for (var i = 0; i < n * n; i++) {
    if (inside[i] && groves(water[i])) {
      steps[i] = 0;
      queue.add(i);
    }
  }
  for (var k = 0; k < queue.length; k++) {
    final c = queue[k];
    final x = c % n, y = c ~/ n;
    for (final j in [
      if (x > 0) c - 1,
      if (x < n - 1) c + 1,
      if (y > 0) c - n,
      if (y < n - 1) c + n,
    ]) {
      if (steps[j] < 0 && inside[j]) {
        steps[j] = steps[c] + 1;
        queue.add(j);
      }
    }
  }
  return steps;
}

/// Marks the cells of the preset's berries in [berries]: as many as its
/// share of the forest, on the edge of the woods and under trees that bear
/// no fruit of their own, or as many as its share of the land on the open
/// land; the edge of the water first, as cloudberries by the bogs.
/// [stands] and [byWater] are the forest's own tests.
void _berries(
  LandGrid g,
  StartConditions c,
  List<Ground> ground,
  List<Tree?> tree,
  List<bool> berries,
  bool Function(int) stands,
  bool Function(int) byWater,
) {
  final spec = c.spec;
  bool bare(int i) => switch (tree[i]?.kind) {
    null || TreeKind.building || TreeKind.fuel => true,
    _ => false,
  };
  final List<int> pool;
  final int count;
  if (spec.berriesOnLand) {
    pool = [
      for (final i in g.all)
        if (bare(i) &&
            g.dry(i) &&
            ground[i] == Ground.meadow &&
            g.height[i] < spec.snowFrom)
          i,
    ];
    count = (spec.berries * g.all.where((i) => g.water[i] == Water.none).length)
        .round();
  } else {
    final mix = spec.treesOf(c.forest);
    bool wood(int i) => mix.containsKey(tree[i]);
    pool = [
      for (final i in g.all)
        if (bare(i) &&
            (wood(i) || (tree[i] == null && stands(i) && g.sides[i].any(wood))))
          i,
    ];
    count = (spec.berries * g.all.where(wood).length).round();
  }
  final picked = ranked(pool, (i) => g.random.next() + (byWater(i) ? 0.3 : 0));
  for (final i in picked.take(count)) {
    berries[i] = true;
  }
}

/// How far from the water a species of the water stands, in cells of the
/// v4 sketch's map.
const _waterReach = 2;

/// How many steps from the water count the same as one: the cells by the
/// water are taken in a ragged band rather than ring by ring.
const _shoreJitter = 1.5;

/// The size of a patch of one species, in cells of the v4 sketch's map.
const _patchCells = 15;

/// How much the noise slows a patch growing over a cell: the patches take
/// the shapes of the noise rather than of the grid.
const _patchBend = 3.0;

/// The water the trees of [preset] stand round, where they stand only
/// round water.
bool Function(Water)? _groves(Preset preset) => switch (preset) {
  Preset.desert => (w) => w == Water.lake || w == Water.spring,
  Preset.steppe => (w) => w != Water.none && w != Water.sea,
  _ => null,
};

/// How many of [total] cells each species of [mix] takes: its share, the
/// cells left by rounding down going to the largest remainders.
Map<Tree, int> _quotas(Map<Tree, int> mix, int total) {
  final sum = mix.values.fold(0, (a, b) => a + b);
  if (sum == 0) return const {};
  final quotas = {for (final e in mix.entries) e.key: e.value * total ~/ sum};
  var left = total - quotas.values.fold(0, (a, b) => a + b);
  final byRemainder = mix.keys.toList()
    ..sort((a, b) {
      final ra = mix[a]! * total % sum;
      final rb = mix[b]! * total % sum;
      return ra != rb ? rb.compareTo(ra) : a.index.compareTo(b.index);
    });
  for (final t in byRemainder) {
    if (left == 0) break;
    quotas[t] = quotas[t]! + 1;
    left--;
  }
  return quotas;
}

/// Gives the [forest] cells, in index order, the species of [mix] in
/// patches: areas grow from scattered seeds over the whole map, and each
/// species takes the forest of whole areas until it has its share. Spruce
/// and fir take the highest areas first, and where [spruceFrom] is given,
/// every forest cell at or above that step before any lower one; the
/// others take areas in a random order.
void _patches(
  LandGrid g,
  List<int> forest,
  Map<Tree, int> mix,
  List<Tree?> tree,
  int? spruceFrom,
) {
  if (forest.isEmpty) return;
  final count = math.max(1, (forest.length / g.area(_patchCells)).round());
  final pool = forest.toList();
  final seeds = <int>[];
  for (var k = 0; k < count && k < pool.length; k++) {
    final pick = k + g.random.nextInt(pool.length - k);
    final seed = pool[pick];
    pool[pick] = pool[k];
    pool[k] = seed;
    seeds.add(seed);
  }

  final area = List.filled(g.cellCount, -1);
  final cost = List.filled(g.cellCount, double.infinity);
  final queue = CostQueue();
  for (var id = 0; id < seeds.length; id++) {
    area[seeds[id]] = id;
    cost[seeds[id]] = 0;
    queue.add(0, seeds[id]);
  }
  while (!queue.isEmpty) {
    final (c0, c) = queue.removeFirst();
    if (c0 > cost[c]) continue;
    for (final k in g.sides[c]) {
      if (!g.inside[k]) continue;
      final next = c0 + 1 + _patchBend * g.n4[k];
      if (next < cost[k]) {
        cost[k] = next;
        area[k] = area[c];
        queue.add(next, k);
      }
    }
  }

  final cells = [for (final _ in seeds) <int>[]];
  for (final i in forest) {
    cells[area[i]].add(i);
  }
  for (final list in cells) {
    list.sort((a, b) {
      final byCost = cost[a].compareTo(cost[b]);
      return byCost != 0 ? byCost : a.compareTo(b);
    });
  }
  final height = [
    for (final list in cells)
      list.isEmpty
          ? -1.0
          : list.fold(0, (s, i) => s + g.height[i]) / list.length,
  ];
  final highest = List.generate(seeds.length, (id) => id)
    ..sort((a, b) {
      final byHeight = height[b].compareTo(height[a]);
      return byHeight != 0 ? byHeight : a.compareTo(b);
    });
  final shuffled = List.generate(seeds.length, (id) => id);
  for (var k = shuffled.length - 1; k > 0; k--) {
    final j = g.random.nextInt(k + 1);
    final id = shuffled[k];
    shuffled[k] = shuffled[j];
    shuffled[j] = id;
  }

  // Gives [t] up to [count] free cells that pass [only], the areas in
  // [order] and each area from its seed out; returns how many are left.
  int take(List<int> order, Tree t, int count, [bool Function(int)? only]) {
    var left = count;
    for (final id in order) {
      for (final i in cells[id]) {
        if (left == 0) return 0;
        if (tree[i] == null && (only == null || only(i))) {
          tree[i] = t;
          left--;
        }
      }
    }
    return left;
  }

  final quotas = _quotas(mix, forest.length);
  for (final MapEntry(key: t, value: n) in quotas.entries) {
    if (!_highest.contains(t)) continue;
    final left = spruceFrom == null
        ? n
        : take(highest, t, n, (i) => g.height[i] >= spruceFrom);
    take(highest, t, left);
  }
  for (final MapEntry(key: t, value: n) in quotas.entries) {
    if (!_highest.contains(t)) take(shuffled, t, n);
  }
}

/// Species that take the highest of the forest first.
const _highest = {Tree.spruce, Tree.fir};
