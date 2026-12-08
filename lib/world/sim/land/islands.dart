import 'dart:math' as math;

import '../preset.dart';
import '../world_land.dart';
import 'land_grid.dart';
import 'sea.dart';

/// Lays the seas along every edge of a map of islands and grows the
/// islands of [water] out of the sea within them: first the side seas, as
/// [sideSeas] lays them, and the seas at the top and the bottom, as
/// [endSeas] lays them; then the [islands], a [cone] or not. The seas come
/// first, so that they never cut an island.
///
/// Returns the cells the islands took.
List<int> islandMap(LandGrid g, WaterSpec water, {required bool cone}) {
  final fromSides = sideSeas(g);
  final fromEnds = endSeas(g);
  final fromEdges = [
    for (var i = 0; i < g.cellCount; i++) math.min(fromSides[i], fromEnds[i]),
  ];
  final narrow = cone ? _narrowCone(g) : 0.0;
  if (narrow > 0) {
    // A compact cone needs only a thin protective sea. Blend away the
    // wandering side seas as the page narrows, before growing the island.
    for (final i in g.all) {
      final compact =
          math.min(g.ra - g.u(i).abs(), g.rb - g.v(i).abs()) -
          2 * g.presetScale;
      fromEdges[i] = fromEdges[i] * (1 - narrow) + compact * narrow;
      g.water[i] = fromEdges[i] < 0 ? Water.sea : Water.none;
    }
  }
  return islands(g, water, fromEdges, cone: cone);
}

// Full compact form at the narrowest page, unchanged at the usual aspect.
double _narrowCone(LandGrid g) =>
    ((WorldLand.defaultAspect - g.aspect) /
            (WorldLand.defaultAspect - WorldLand.minAspect))
        .clamp(0.0, 1.0);

/// Grows the islands of [water] out of the sea: as many as it counts, each
/// of a size within its bounds, together taking the share of the map it
/// leaves to land. Sea already laid stays sea.
///
/// Every island grows from a centre of its own, the highest ground first:
/// the height is ragged with two finer noises, over the raw height of a
/// [cone], more so where it is not. The land falls away from the island's
/// centre, as far as its size reaches, towards the rim of the shown
/// rectangle and before the seas laid along its edges, as far into the
/// land as [fromEdges] tells; a cone falls away from its centre most and
/// hardly towards the rim, so it stands round in a wide sea. The seas
/// along the edges are laid before, so they never cut an island,
/// and an island that meets them takes their wandering coast. All islands
/// grow at once, the larger reaching farther, and none comes within a
/// strait of another, so each stays one piece. The first island
/// is the largest, with room to stand on. A hole of sea inside an island
/// fills up while the island keeps within its bounds. Where the side of an
/// island runs straight down the screen, the sea cuts a cove into it, and
/// the islands grow back elsewhere what the coves take.
///
/// The raw height of the island cells becomes their height there, so the
/// land rises from its coasts. Returns the cells the islands took.
List<int> islands(
  LandGrid g,
  WaterSpec water,
  List<double> fromEdges, {
  required bool cone,
}) {
  final rank = _ranks(g, g.hv);
  final ragged = _ranks(g, g.n3);
  final fine = _ranks(g, g.n4);
  final rim = List.filled(g.cellCount, 0.0);
  final edge = List.filled(g.cellCount, 0.0);
  final height = List.filled(g.cellCount, 0.0);
  final shore = _edgeShore * g.presetScale;
  final narrow = cone ? _narrowCone(g) : 0.0;
  for (final i in g.all) {
    rim[i] = (math.pow(g.u(i) / g.ra, 2) + math.pow(g.v(i) / g.rb, 2))
        .toDouble();
    if (fromEdges[i] < shore) {
      edge[i] = _edgeFall * (1 - math.max(0, fromEdges[i]) / shore);
    }
    height[i] = cone
        ? rank[i] * (1 - _coneRagged) + (ragged[i] + fine[i]) / 2 * _coneRagged
        : rank[i] * 0.3 + ragged[i] * 0.35 + fine[i] * 0.35;
    if (narrow > 0) {
      final compact = (ragged[i] + fine[i]) * 0.08;
      height[i] = height[i] * (1 - narrow) + compact * narrow;
    }
  }
  final free = [
    for (final i in g.all)
      if (g.water[i] != Water.sea) i,
  ];
  final land = math.min(
    free.length,
    ((1 - water.seaShare) * g.all.length).round(),
  );
  final sizes = _islandSizes(g, water, land);
  final centres = _islandCentres(g, free, rim, sizes, cone: cone);
  if (narrow > 0) {
    // u spans sqrt(2) times a radius in grid cells. Leave room for the
    // small coastal noise and the sea; wider pages keep the preset's area.
    final fittingRadius =
        math.max(1.0, g.ra - 3 * g.presetScale) / math.sqrt(2);
    sizes[0] = math.min(
      sizes[0],
      (math.pi * fittingRadius * fittingRadius).round(),
    );
  }
  final radius = [
    for (final size in sizes.take(centres.length)) math.sqrt(size / math.pi),
  ];

  final strait = math.max(1, (_strait * g.presetScale).round());
  final fall = cone ? _coneEdgeFall : _fall;
  final centreFall = cone ? _coneCentreFall : _centreFall;
  double score(int c, int i) =>
      height[i] -
      fall * (rim[i] + edge[i]) -
      centreFall * g.distance(i, centres[c]) / radius[c];

  final most = water.islandCells.high > 0
      ? g.presetArea(water.islandCells.high)
      : land;

  final owner = List.filled(g.cellCount, -1);
  final cut = List.filled(g.cellCount, false);
  _grow(g, owner, cut, centres, sizes, score, strait, most);
  _fillHoles(g, owner, centres.length, most);
  // What the coves cut away the islands grow back elsewhere, a few times
  // over, so that they keep their sizes.
  final notchDepth = (_notchDepth * (1 - narrow)).round();
  for (var round = 0; round <= _regrowths; round++) {
    if (notchDepth == 0 ||
        !_notchStraightSides(
          g,
          owner,
          cut,
          centres.length,
          depth: notchDepth,
        )) {
      break;
    }
    if (round == _regrowths) break;
    _grow(g, owner, cut, centres, sizes, score, strait, most);
  }

  final took = <int>[];
  for (final i in g.all) {
    if (g.water[i] == Water.sea) continue;
    if (owner[i] < 0) {
      g.water[i] = Water.sea;
    } else {
      g.hv[i] = score(owner[i], i);
      took.add(i);
    }
  }
  return took;
}

/// Grows the islands in [owner], -1 for the sea, from [centres], or from
/// their coasts where they have grown already, to [sizes], keeping off
/// the sea laid before and the cells [cut] away. A centre cut away seeds
/// nothing, so a cut never grows back. Each takes its best cell by [score]
/// in turn with the others, so the larger, reaching farther, keeps its
/// room, and none comes within [strait] cells of another.
///
/// What an island hemmed in by the others and the sea cannot take, the
/// islands with room grow on into, each to at most [most] cells, so that
/// together they keep the land they were given; [sizes] keep what each
/// was given then.
void _grow(
  LandGrid g,
  List<int> owner,
  List<bool> cut,
  List<int> centres,
  List<int> sizes,
  double Function(int island, int cell) score,
  int strait,
  int most,
) {
  final grown = List.filled(centres.length, 0);
  bool open(int j) =>
      owner[j] < 0 && g.inside[j] && g.water[j] != Water.sea && !cut[j];
  for (var round = 0; round <= _handOns; round++) {
    grown.fillRange(0, grown.length, 0);
    for (final i in g.all) {
      if (owner[i] >= 0) grown[owner[i]]++;
    }
    final queue = CostQueue();
    for (var c = 0; c < centres.length; c++) {
      if (grown[c] == 0 && open(centres[c])) {
        queue.add(-score(c, centres[c]), c * g.cellCount + centres[c]);
      }
    }
    for (final i in g.all) {
      final c = owner[i];
      if (c < 0) continue;
      for (final j in g.sides[i]) {
        if (open(j)) queue.add(-score(c, j), c * g.cellCount + j);
      }
    }
    while (!queue.isEmpty) {
      final (_, item) = queue.removeFirst();
      final c = item ~/ g.cellCount;
      final i = item % g.cellCount;
      if (owner[i] >= 0 || grown[c] >= sizes[c]) continue;
      if (!g.clearAround(i, owner, strait, except: c)) continue;
      owner[i] = c;
      grown[c]++;
      for (final j in g.sides[i]) {
        if (open(j)) queue.add(-score(c, j), c * g.cellCount + j);
      }
    }
    // The hemmed in hand on what they lack to those that grew to their
    // size, as long as these have room left under [most].
    var lack = 0;
    for (var c = 0; c < centres.length; c++) {
      if (grown[c] < sizes[c]) lack += sizes[c] - grown[c];
    }
    final roomy = [
      for (var c = 0; c < centres.length; c++)
        if (grown[c] >= sizes[c] && sizes[c] < most) c,
    ];
    if (lack == 0 || roomy.isEmpty || round == _handOns) break;
    for (var c = 0; c < centres.length; c++) {
      sizes[c] = math.min(sizes[c], grown[c]);
    }
    final share = (lack / roomy.length).ceil();
    for (final c in roomy) {
      final more = math.min(share, math.min(lack, most - sizes[c]));
      sizes[c] += more;
      lack -= more;
    }
  }
}

/// How many times the islands hemmed in hand on the land they lack.
const _handOns = 4;

/// Cuts a cove into every stretch of the left or the right side of an
/// island in [owner], one of [count], that stands within a step of `u`
/// for more than [_straightest] rows, so that no coast of an island runs
/// straight down the screen. A cove is a notch [depth] steps deep under the
/// stretch, its sides slanting a step for every row; what a notch cuts off
/// the island goes under the sea too. Marks in [cut] what goes, and tells
/// whether anything did.
bool _notchStraightSides(
  LandGrid g,
  List<int> owner,
  List<bool> cut,
  int count, {
  int depth = _notchDepth,
}) {
  var any = false;
  for (var c = 0; c < count; c++) {
    for (var notches = 0; notches < _mostNotches; notches++) {
      final notch = _straightSide(g, owner, c);
      if (notch == null) break;
      any = true;
      final (:side, :row, :floor) = notch;
      for (final i in g.all) {
        if (owner[i] != c) continue;
        final away = (g.v(i).round() - row).abs();
        if (away <= depth && side * g.u(i) > floor - depth + away) {
          owner[i] = -1;
          cut[i] = true;
        }
      }
      _keepLargestPiece(g, owner, cut, c);
    }
  }
  return any;
}

/// The middle row, the side of `u` and the innermost place of the first
/// stretch of the side of island [c] in [owner] that stands within a step
/// for more than [_straightest] rows; null when there is none.
({int side, int row, int floor})? _straightSide(
  LandGrid g,
  List<int> owner,
  int c,
) {
  for (final side in const [-1, 1]) {
    final outermost = <int, int>{};
    for (final i in g.all) {
      if (owner[i] != c) continue;
      final row = g.v(i).round();
      final at = side * g.u(i).round();
      outermost[row] = math.max(outermost[row] ?? at, at);
    }
    final rows = outermost.keys.toList()..sort();
    for (var a = 0; a < rows.length; a++) {
      var low = outermost[rows[a]]!;
      var high = low;
      var b = a;
      while (b + 1 < rows.length && rows[b + 1] == rows[b] + 1) {
        final at = outermost[rows[b + 1]]!;
        if (math.max(high, at) - math.min(low, at) > 2) break;
        low = math.min(low, at);
        high = math.max(high, at);
        b++;
      }
      if (b - a + 1 > _straightest) {
        return (side: side, row: rows[(a + b) ~/ 2], floor: low);
      }
    }
  }
  return null;
}

/// Puts every piece of island [c] in [owner] but its largest under the
/// sea, marking it in [cut].
void _keepLargestPiece(LandGrid g, List<int> owner, List<bool> cut, int c) {
  final seen = List.filled(g.cellCount, false);
  var largest = const <int>[];
  final pieces = <List<int>>[];
  for (final s in g.all) {
    if (owner[s] != c || seen[s]) continue;
    seen[s] = true;
    final piece = [s];
    for (var k = 0; k < piece.length; k++) {
      for (final j in g.sides[piece[k]]) {
        if (owner[j] == c && !seen[j]) {
          seen[j] = true;
          piece.add(j);
        }
      }
    }
    pieces.add(piece);
    if (piece.length > largest.length) largest = piece;
  }
  for (final piece in pieces) {
    if (identical(piece, largest)) continue;
    for (final i in piece) {
      owner[i] = -1;
      cut[i] = true;
    }
  }
}

/// The most rows a side of an island stands within a step of `u` for.
const _straightest = 6;

/// How deep, in steps of `u`, a notch cuts into a straight side.
const _notchDepth = 3;

/// How many times the islands grow back what the coves cut away.
const _regrowths = 3;

/// The most notches one island takes at a time.
const _mostNotches = 64;

/// Fills every hole of sea that the open sea cannot reach and one island
/// alone closes in, giving it to that island in [owner], unless that takes
/// the island past [most] cells: then the hole stays a lagoon. Sea closed
/// in by two of the [count] islands stays too, or it would join them.
void _fillHoles(LandGrid g, List<int> owner, int count, int most) {
  final grown = List.filled(count, 0);
  for (final i in g.all) {
    if (owner[i] >= 0) grown[owner[i]]++;
  }
  final open = g.steps([
    for (final i in g.all)
      if (g.edge[i] && owner[i] < 0) i,
  ], (k) => g.inside[k] && owner[k] < 0);
  final seen = List.filled(g.cellCount, false);
  for (final s in g.all) {
    if (owner[s] >= 0 || open[s] >= 0 || seen[s]) continue;
    seen[s] = true;
    final hole = [s];
    final around = <int>{};
    for (var k = 0; k < hole.length; k++) {
      for (final j in g.sides[hole[k]]) {
        if (owner[j] >= 0) {
          around.add(owner[j]);
        } else if (!seen[j] && g.inside[j]) {
          seen[j] = true;
          hole.add(j);
        }
      }
    }
    if (around.length != 1) continue;
    final c = around.single;
    if (grown[c] + hole.length > most) continue;
    grown[c] += hole.length;
    for (final i in hole) {
      owner[i] = c;
    }
  }
}

/// The sizes of the islands of [water], largest first, together [land]
/// cells: as many as it counts, each within its bounds of cells. The first
/// leaves room to stand on whatever the mountains; one island, without
/// bounds, takes all the land.
List<int> _islandSizes(LandGrid g, WaterSpec water, int land) {
  final count = math.max(1, g.count(water.islands));
  final bounded = water.islandCells.high > 0;
  final least = bounded ? g.presetArea(water.islandCells.low) : 1;
  final most = bounded ? g.presetArea(water.islandCells.high) : land;
  final first = math.min(
    math.min(most, land),
    math.max((_firstIsland * g.landScale).round(), g.presetArea(_firstIsland)),
  );
  if (count == 1) return [math.min(most, land)];
  // The rest share what the first leaves, each by a weight of its own,
  // kept within the bounds; what one cannot hold goes to those that can.
  final weights = [for (var k = 1; k < count; k++) 0.5 + g.random.next()];
  final sizes = shareOut(land - first, weights, least, most);
  return [first, ...sizes..sort((a, b) => b.compareTo(a))];
}

/// Centres for the islands of [sizes], the first one's first: apart from
/// each other, away from the rim of the shown rectangle; a [cone] stands
/// alone on the highest of its ground.
List<int> _islandCentres(
  LandGrid g,
  List<int> free,
  List<double> rim,
  List<int> sizes, {
  required bool cone,
}) {
  if (cone) {
    final fall = _coneFall;
    var best = free.first;
    for (final i in free) {
      final by = g.hv[i] - fall * rim[i];
      final top = g.hv[best] - fall * rim[best];
      if (by > top || (by == top && i < best)) best = i;
    }
    return [best];
  }
  final pool = [
    for (final i in free)
      if (rim[i] < _centreRim) i,
  ];
  final middle = [
    for (final i in pool)
      if (rim[i] < _centreRim / 3) i,
  ];
  final first = (middle.isEmpty
      ? pool
      : middle)[g.random.nextInt(middle.isEmpty ? pool.length : middle.length)];
  final firstReach = math.sqrt(sizes.first / math.pi);
  var apart = math.sqrt(free.length / sizes.length);
  while (true) {
    final rest = g.pickApart(
      [
        for (final i in pool)
          if (g.distance(i, first) >= firstReach + apart / 2) i,
      ],
      sizes.length - 1,
      apart,
    );
    if (rest.length == sizes.length - 1 || apart < 2) {
      return [first, ...rest];
    }
    apart *= 0.85;
  }
}

/// The rank of every inside cell by [height], 0 for the lowest to 1 for
/// the highest; ties go by index.
List<double> _ranks(LandGrid g, List<double> height) {
  final sorted = g.all.toList()
    ..sort((a, b) {
      final by = height[a].compareTo(height[b]);
      return by != 0 ? by : a.compareTo(b);
    });
  final rank = List.filled(g.cellCount, 0.0);
  for (var k = 0; k < sorted.length; k++) {
    rank[sorted[k]] = k / math.max(1, sorted.length - 1);
  }
  return rank;
}

/// How far the land of the islands falls towards the rim of the shown
/// rectangle against the rank of its height.
const _fall = 0.5;

/// How far the land of an island falls from its centre to the reach of
/// its size against the rank of its height.
const _centreFall = 0.35;

/// How far, in cells of a new map, the land of the islands falls away
/// before the seas along the edges.
const _edgeShore = 8.0;

/// How far the land of the islands falls towards the seas along the
/// edges, by the time it reaches them, as a share of the fall to the rim.
const _edgeFall = 1.0;

/// The narrowest strait between islands, in cells of a new map.
const _strait = 2;

/// The least cells of a new map at 16:10 the first island takes.
const _firstIsland = 700;

/// How far from the middle island centres stand: within this of the
/// ellipse of the shown rectangle, squared.
const _centreRim = 0.7;

/// How far the land of a cone falls towards the rim, where its centre
/// stands.
const _coneFall = 0.9;

/// How far the land of a cone falls towards the rim as it grows: little,
/// so that its coast keeps off the rectangle's shape.
const _coneEdgeFall = 0.05;

/// How far the land of a cone falls from its centre to the reach of its
/// size: more than another island's, so that it grows round.
const _coneCentreFall = 1.0;

/// The share of the two finer noises in the height of a cone, so that its
/// coast runs in coves and headlands.
const _coneRagged = 0.45;
