import 'dart:math' as math;

import '../preset.dart';
import '../start_conditions.dart';
import '../world_land.dart';
import 'land_grid.dart';
import 'woods.dart';

/// Rounds to three decimals, so the saved world stays short and reads back
/// to the same numbers.
double _short(double value) => (value * 1000).round() / 1000;

/// What dresses the ground: the tree species, wood and fruit on each cell,
/// and the most grass each cell can grow.
typedef Dressing = ({
  List<Tree?> tree,
  List<double> timber,
  List<double> fruit,
  List<double> grassMax,
});

/// Grows the preset's woods on [ground] by the conditions [c] (see
/// [growWoods]) and works out the wood, fruit and grass of each cell.
///
/// Wood and fruit go by the kind of the tree: a building tree gives 6 to
/// 12 of timber, a fruit tree 2 to 4 and 3 to 6 of fruit, a bush 3 to 6 of
/// fruit, reeds and brushwood 1 to 2 of timber. Berries bring 3 to 6 of
/// fruit to a cell whose tree bears none.
Dressing dress(LandGrid g, StartConditions c, List<Ground> ground) {
  final woods = growWoods(g, c, ground);
  final tree = woods.tree;
  final timber = List.filled(g.cellCount, 0.0);
  final fruit = List.filled(g.cellCount, 0.0);
  double between(double low, double high) =>
      _short(low + g.random.next() * (high - low));
  for (final i in g.all) {
    switch (tree[i]?.kind) {
      case null:
        break;
      case TreeKind.building:
        timber[i] = between(6, 12);
      case TreeKind.fruit:
        timber[i] = between(2, 4);
        fruit[i] = between(3, 6);
      case TreeKind.shrub:
        fruit[i] = between(3, 6);
      case TreeKind.reed || TreeKind.fuel:
        timber[i] = between(1, 2);
    }
    if (woods.berries[i]) fruit[i] = between(3, 6);
  }

  final grassMax = List.filled(g.cellCount, 0.0);
  final dry = c.preset == Preset.desert ? 0.2 : 1.0;
  for (final i in g.all) {
    final grass = switch (g.water[i]) {
      // Nothing grows on the mountains, bare ash and lava as they may be.
      Water.none when g.height[i] >= WorldLand.mountainFrom => 0.0,
      Water.none => switch (ground[i]) {
        Ground.mountain || Ground.earthHill => 0.0,
        Ground.rock => 0.3,
        Ground.sand => 0.15,
        // Bare ash below the cone: a few blades break through.
        Ground.ash => 0.1,
        // The silt the floods leave is the richest meadow.
        Ground.silt => 1.0,
        Ground.meadow => 1.0,
      },
      // Sedge and moss between the pools.
      Water.marsh => 0.6,
      _ => 0.0,
    };
    final shade = switch (tree[i]?.kind) {
      null => woods.berries[i] ? 0.5 : 1.0,
      TreeKind.building || TreeKind.fruit => 0.35,
      TreeKind.shrub || TreeKind.reed || TreeKind.fuel => 0.5,
    };
    grassMax[i] = _short(grass * shade * dry);
  }
  return (tree: tree, timber: timber, fruit: fruit, grassMax: grassMax);
}

/// Whether each cell is snow: dry land from the preset's snow line up.
List<bool> snowCells(LandGrid g, StartConditions c) => [
  for (var i = 0; i < g.cellCount; i++)
    g.inside[i] && g.water[i] == Water.none && g.height[i] >= c.spec.snowFrom,
];

/// The ground of every cell: mountains; silt where the rivers flood; and on
/// the rest of the land the preset's shares of ash, rock and sand, meadow
/// elsewhere. Water lies on a bed of sand, and a marsh on meadow.
///
/// Ash takes the highest of the land: on the volcanic island the slopes
/// of the cone below its snow, elsewhere the land below the mountains.
/// Rock takes the rest of the cone's slopes first, then the cells where
/// outcrops of a noise of its own rise highest, favouring step 3, the feet
/// of the mountains and, in the lakeland, its shores. Sand takes the shores
/// of the sea, the lakes and the rivers first, then the dunes where that
/// noise lies lowest.
List<Ground> layGround(LandGrid g, StartConditions c) {
  final spec = c.spec;
  final ground = List.filled(g.cellCount, Ground.meadow);
  var land = 0;
  for (final i in g.all) {
    switch (g.water[i]) {
      case Water.none:
        land++;
        if (g.mountain[i]) {
          ground[i] = Ground.mountain;
        } else if (g.silt[i]) {
          ground[i] = Ground.silt;
        }
      // A marsh is land too: the shares are of all of it.
      case Water.marsh:
        land++;
      case _:
        ground[i] = Ground.sand;
    }
  }
  List<int> free() => [
    for (final i in g.all)
      if (g.water[i] == Water.none && ground[i] == Ground.meadow) i,
  ];
  void lay(Ground kind, double share, List<int> ranked) {
    for (final i in ranked.take((share * land).round())) {
      ground[i] = kind;
    }
  }

  // Where the whole island is the cone, the bare ash and the lava lie on
  // its slopes above the woods, the ash nearest the top; the snow keeps
  // the peak. What does not fit there goes on below.
  final cone = spec.relief == Relief.cone;
  List<int> slopes() => [
    for (final i in g.all)
      if (cone && ground[i] == Ground.mountain && g.height[i] < spec.snowFrom)
        i,
  ];
  lay(Ground.ash, spec.ash, [
    ...g.rank(slopes()).reversed,
    ...g.rank(free()).reversed,
  ]);

  final stone = LandNoise(g.random, _stoneGrid).cells(g.n);
  bool beside(int i, bool Function(Water) water) =>
      g.sides[i].any((k) => water(g.water[k]));
  final shoreRock = c.preset == Preset.lakeland;
  double rockScore(int i) =>
      stone[i] +
      (g.height[i] >= 3 ? 0.4 : 0) +
      (g.sides[i].any((k) => g.mountain[k]) ? 0.3 : 0) +
      (shoreRock && beside(i, _still) ? 0.6 : 0) +
      g.random.next() * 0.3;
  lay(Ground.rock, spec.rockOf(c.mountains), [
    ...ranked(slopes(), rockScore),
    ...ranked(free(), rockScore),
  ]);
  lay(
    Ground.sand,
    spec.sand,
    ranked(
      free(),
      (i) =>
          (beside(i, _shore) ? 1 : 0) +
          (1 - stone[i]) * 0.9 +
          g.random.next() * 0.1,
    ),
  );
  return ground;
}

/// Bumps across the map of the noise rock and sand follow.
const _stoneGrid = 13;

/// Whether [w] is a lake or the sea.
bool _still(Water w) => w == Water.lake || w == Water.sea;

/// Whether [w] is water that leaves a sandy shore.
bool _shore(Water w) => _still(w) || w == Water.river;

/// As v4: green comes first to the water and last to the far dry hills.
List<double> greenStart(LandGrid g) {
  final fromWater = g.steps([
    for (final i in g.all)
      if (g.water[i] != Water.none) i,
  ], (k) => g.inside[k]);
  final start = List.filled(g.cellCount, 0.0);
  final far = g.len(14);
  for (final i in g.all) {
    final steps = fromWater[i] < 0 ? far : math.min(fromWater[i], far);
    start[i] = _short(steps / far * 0.65 + g.random.next() * 0.1);
  }
  return start;
}
