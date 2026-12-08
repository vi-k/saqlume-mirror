import 'dart:math' as math;

import 'land/cover.dart';
import 'land/deposits.dart';
import 'land/islands.dart';
import 'land/land_grid.dart';
import 'land/relief.dart';
import 'land/sea.dart';
import 'land/water.dart';
import 'preset.dart';
import 'start_conditions.dart';
import 'world_land.dart';
import 'world_random.dart';

/// Grows the land of a new world from [conditions], taking every chance from
/// [random].
///
/// A preset sets everything: smooth noise in the shape of its relief gives
/// a height to every cell, its share of the land becomes mountains, and its
/// water finds the cheapest way down. Island presets rise as islands out
/// of a sea that takes every edge of the map. Every other land runs past
/// the edges of the screen, its rivers off the map; only where the preset
/// has a sea along an edge does the sea take the top or the bottom edge.
/// Trees, ground, snow and ores dress the land afterwards, each by the
/// preset's numbers. The settings of [conditions] move those numbers within
/// the preset.
///
/// The shown rectangle takes the shape [aspect], width over height on
/// screen, as [WorldLand.shownAspect] holds and rounds it.
///
/// The map is [size] cells across. The noise is laid over the whole map
/// whatever its size, so a larger map is the same kind of land at a finer
/// grain. The preset's counts are for a new map at 16:10 and grow with the
/// inside of the map; its sizes grow with the square of the size.
WorldLand generateLand(
  StartConditions conditions,
  WorldRandom random, {
  double aspect = WorldLand.defaultAspect,
  int size = WorldLand.newSize,
}) {
  final spec = conditions.spec;
  final water = spec.water.of(conditions.water);
  final relief = conditions.mountains == Amount.more
      ? spec.moreRelief ?? spec.relief
      : spec.relief;
  final g = LandGrid(random, WorldLand.shownAspect(aspect), size);

  shape(
    g,
    relief,
    winding:
        conditions.preset == Preset.steppe ||
        conditions.preset == Preset.tundra,
  );
  final seaSide = water.seaEdge ? edgeSea(g) : 0;
  // Islands rise out of the sea along every edge; every other land runs
  // past the edges of the screen.
  if (water.islands.high > 0) {
    islandMap(g, water, cone: relief == Relief.cone);
  }
  // A ridge on the flat land stands on the edge away from the sea.
  final ridgeSide = seaSide == 0 ? -1 : -seaSide;
  final land = [
    for (final i in g.all)
      if (g.water[i] == Water.none) i,
  ];
  // Mountains are a share of the land left dry, and the lakes still to
  // come take a share of the map.
  final lakes = water.lakeShare * g.all.length;
  raise(
    g,
    land,
    mountains: land.isEmpty
        ? 0
        : spec.mountains.of(conditions.mountains) *
              math.max(0, land.length - lakes) /
              land.length,
    maxHeight: spec.maxHeight.of(conditions.mountains),
    relief: relief,
    ridgeSide: ridgeSide,
  );
  flattenSea(g);
  passes(g);
  pourWater(g, conditions, seaSide: seaSide);
  // Water ending on a mountain range may wall off land: open passes
  // again. Not in the desert, where its snowmelt must stay by the
  // mountains it came from.
  if (conditions.preset != Preset.desert) passes(g);

  final ground = layGround(g, conditions);
  final dressing = dress(g, conditions, ground);
  final snow = snowCells(g, conditions);
  final rise = riseOrder(g);

  return WorldLand(
    inside: g.inside,
    height: g.height,
    ground: ground,
    water: g.water,
    snow: snow,
    tree: dressing.tree,
    timber: dressing.timber,
    fruit: dressing.fruit,
    grassMax: dressing.grassMax,
    deposit: layOres(g, conditions, ground),
    riseOrder: rise,
    waterOrder: g.waterOrder,
    greenStart: greenStart(g),
    aspect: g.aspect,
    size: size,
  );
}
