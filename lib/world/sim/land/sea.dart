import 'dart:math' as math;

import '../world_land.dart';
import '../world_random.dart';
import 'land_grid.dart';

/// Sinks the left and the right edge of a map of islands under the sea,
/// its coast wandering in and out in coves and headlands, so that no
/// stretch of it runs straight down the screen: from [islandSeaNarrowest]
/// to [islandSeaWidest] steps of `u` of a new map inside the shown
/// rectangle, but never less than a step, so that no cell crosses the edge
/// of the screen. On the smallest map it reaches in seven steps, not four,
/// as the coast keeps room for a whole turn either way. It only keeps the
/// land off the edges, so it is narrow.
///
/// Going down the screen, the coast runs slantwise from one turn to the
/// next, each turn some way in or out of the last: a step of `u` for every
/// row, so that it follows a side of the cells, now and then three steps,
/// so that it shelves. It turns every [_leastTurnCells] cells whatever the
/// map, so that it leaves the islands room on a narrow map, and stands
/// within a step for five rows only where it turns, never for longer. Its
/// chances come from a generator of its own, set from the state of
/// [LandGrid.random] without drawing from it, so the parts after keep their
/// chances.
///
/// Returns how far every cell lies inside the nearer side coast, in steps
/// of `u` along its row; at most zero under the side seas.
List<double> sideSeas(LandGrid g) {
  final coast = WorldRandom.fromState(g.random.state ^ _coastSalt);
  final narrowest = math.max(1.0, islandSeaNarrowest * g.presetScale);
  final leastTurn = _leastTurnOf(g.presetScale, islands: true);
  final reach = sideReach(
    g.ra,
    g.presetScale,
    widest: islandSeaWidest,
    narrowest: narrowest,
    islands: true,
  );
  final rows = [for (final i in g.all) g.v(i).round()];
  final top = rows.reduce(math.min);
  final count = rows.reduce(math.max) - top + 1;
  final inside = List.filled(g.cellCount, double.infinity);
  for (final side in const [-1, 1]) {
    final depth = _coastLine(coast, count, narrowest, reach, leastTurn);
    for (final i in g.all) {
      final gap = g.ra - depth[g.v(i).round() - top] - side * g.u(i);
      inside[i] = math.min(inside[i], gap);
      if (gap < 0) g.water[i] = Water.sea;
    }
  }
  return inside;
}

/// The most a sea along a side of the shown rectangle reaches in from the
/// edge, in steps across that side, on a map [scale] times a new one whose
/// rectangle is [half] steps from its middle to that side: [widest] steps
/// of a new map, less where the rectangle is narrow, but always room for
/// a whole turn of the coast either way of its middle. The least it
/// reaches is [narrowest], by default [sideSeaNarrowest] steps of a new
/// map. Around [islands] the coast turns every [_leastTurnCells] cells.
double sideReach(
  double half,
  double scale, {
  required double widest,
  double? narrowest,
  bool islands = false,
}) {
  narrowest ??= sideSeaNarrowest * scale;
  return math.max(
    narrowest + 2 * _leastTurnOf(scale, islands: islands),
    math.min(widest * scale, narrowest + _narrowWander * half),
  );
}

/// The least a coast along a side goes in or out between two turns, in
/// steps, on a map [scale] times a new one.
double _leastTurnOf(double scale, {bool islands = false}) =>
    islands ? _leastTurnCells : math.max(_leastTurnCells, _leastTurn * scale);

/// Sinks the top and the bottom edge of the map under the sea, as
/// [sideSeas] does the left and the right, so that islands stand clear of
/// every edge: from [endSeaNarrowest] steps of `v` to [widest] of a new map
/// inside the top or the bottom of the shown rectangle, and all the cells
/// past it, so that no land reaches the edge of the screen. As the coast
/// has room for a whole turn either way, it reaches in eight steps on the
/// smallest map too. Going across the screen, the coast runs slantwise, a
/// step of `v` for every step of `u`, so that it follows a side of the
/// cells and never lies along the screen.
///
/// Returns how far every cell lies inside the nearer coast at the top or
/// the bottom, in steps of `v` along its column; at most zero under these
/// seas.
List<double> endSeas(LandGrid g, {double widest = islandSeaWidest}) {
  final coast = WorldRandom.fromState(g.random.state ^ _endSalt);
  const narrowest = endSeaNarrowest;
  final leastTurn = _leastTurnOf(g.presetScale, islands: true);
  final reach = sideReach(
    g.rb,
    g.presetScale,
    widest: widest,
    narrowest: narrowest,
    islands: true,
  );
  final columns = [for (final i in g.all) g.u(i).round()];
  final left = columns.reduce(math.min);
  final count = columns.reduce(math.max) - left + 1;
  final inside = List.filled(g.cellCount, double.infinity);
  for (final side in const [-1, 1]) {
    final depth = _coastLine(
      coast,
      count,
      narrowest,
      reach,
      leastTurn,
      shelves: 0,
    );
    for (final i in g.all) {
      final gap = g.rb - depth[g.u(i).round() - left] - side * g.v(i);
      inside[i] = math.min(inside[i], gap);
      if (gap < 0) g.water[i] = Water.sea;
    }
  }
  return inside;
}

/// The least a sea along a side reaches in from the edge, in steps of `u`
/// of a new map, where [sideReach] is not told otherwise.
const sideSeaNarrowest = 2.0;

/// The least the sea at the top or the bottom reaches in from the top or
/// the bottom of the shown rectangle, in steps of `v` of any map: a cell
/// reaches a step of `v` either way of its middle, so the land stands a
/// step clear of the edge of the screen.
const endSeaNarrowest = 2.0;

/// How far in from either side of the shown rectangle a delta keeps its
/// mouths at most, in steps of `u` of a new map, as [sideReach] reaches:
/// the arms fan out on the coast within the screen.
const sideFringeWidest = 10.0;

/// The most a sea along an edge reaches in around islands, in steps of a
/// new map: there it only keeps the land off the edges.
const islandSeaWidest = 8.0;

/// The least a side sea reaches in around islands, in steps of `u` of a
/// new map: little, so that the coast of an island that meets it wanders
/// across the screen as widely as any.
const islandSeaNarrowest = 1.5;

/// The most a coast along a side wanders on a narrow map, against half the
/// width of the shown rectangle, so that the seas leave land between them.
const _narrowWander = 0.4;

/// The least a turn either way takes, in steps of a new map, in the room
/// [sideReach] keeps along a side off the islands: there it only measures
/// how far in from the sides a delta keeps. Around islands a turn takes
/// [_leastTurnCells] cells instead.
const _leastTurn = 4.0;

/// The least a side coast goes in or out between two turns on any map, in
/// cells: three steps, so it stands within a step for five rows only.
const _leastTurnCells = 3.0;

/// The most of the rows a stretch of a side coast shelves on, three steps
/// in a row instead of one; each stretch shelves on a share of its own up
/// to this.
const _shelves = 0.3;

/// Sets the generator of the side coasts apart from [LandGrid.random].
const _coastSalt = 0x5A11C0A5;

/// Sets the generator of the coasts at the top and the bottom apart from
/// [LandGrid.random] and from the side coasts.
const _endSalt = 0x0E5DC0A5;

/// How far a side coast lies inside the edge in each of [rows] rows, from
/// [narrowest] to [widest]: from a place drawn from [random] it runs to a
/// turn at least [leastTurn] away, a step for every row and now and then
/// three, then on to the next turn. The steps round a turn are single,
/// so it turns sharp, on one row. Each stretch shelves on a share of its
/// rows up to [shelves].
List<double> _coastLine(
  WorldRandom random,
  int rows,
  double narrowest,
  double widest,
  double leastTurn, {
  double shelves = _shelves,
}) {
  final line = <double>[];
  var at = narrowest + random.next() * (widest - narrowest);
  while (line.length < rows) {
    // The turn lies in, out, or either way, wherever there is room.
    final inward = math.max(0.0, at - leastTurn - narrowest);
    final outward = math.max(0.0, widest - (at + leastTurn));
    final double turn;
    if (inward + outward == 0) {
      turn = at - narrowest > widest - at ? narrowest : widest;
    } else {
      final pick = random.next() * (inward + outward);
      turn = pick < inward ? narrowest + pick : at + leastTurn + pick - inward;
    }
    final way = turn > at ? 1 : -1;
    final share = random.next() * shelves;
    var first = true;
    // Never past the turn, so the coast keeps within its bounds.
    while ((turn - at) * way >= 1 && line.length < rows) {
      line.add(at);
      final shelf = !first && (turn - at) * way >= 5 && random.next() < share;
      at += way * (shelf ? 3 : 1);
      first = false;
    }
  }
  return line;
}

/// Lays the sea along the top or the bottom edge of the map, the coast
/// wandering with the noise; returns the side of `v` it lies on, -1 above
/// or 1 below. The coast is never steeper than a side of the cells, a step
/// of `v` for a step of `u`, so it never runs straight down the screen:
/// where the noise climbs faster, the sea fills in below the steep stretch.
int edgeSea(LandGrid g) {
  final side = g.random.next() < 0.5 ? -1 : 1;
  final shallowest = 8 * g.presetScale;
  final wander = 12 * g.presetScale;
  final depth = _alongEdge(g, [
    for (final i in g.all) g.u(i),
  ], (u) => (u, side * g.rb));
  final columns = [for (final i in g.all) g.u(i).round()];
  final left = columns.reduce(math.min);
  final reach = [
    for (var u = left; u <= columns.reduce(math.max); u++)
      shallowest + wander * depth(u.toDouble()),
  ];
  for (var k = 1; k < reach.length; k++) {
    reach[k] = math.max(reach[k], reach[k - 1] - 1);
  }
  for (var k = reach.length - 2; k >= 0; k--) {
    reach[k] = math.max(reach[k], reach[k + 1] - 1);
  }
  for (final i in g.all) {
    if (side * g.v(i) > g.rb - reach[g.u(i).round() - left]) {
      g.water[i] = Water.sea;
    }
  }
  return side;
}

/// The noise along an edge of the map, 0 to 1 from its lowest to its
/// highest there: [at] places a coordinate along the edge, one of
/// [along], at `(u, v)`.
double Function(double) _alongEdge(
  LandGrid g,
  List<double> along,
  (double, double) Function(double) at,
) {
  double noise(double t) {
    final (u, v) = at(t);
    // Back from (u, v) to the grid: x = (u + v + n - 1) / 2.
    final x = (u + v + g.n - 1) / 2;
    final y = (v - u + g.n - 1) / 2;
    return g.patches.at(x / g.n, y / g.n);
  }

  final values = [for (final t in along) noise(t)];
  final low = values.reduce(math.min);
  final high = values.reduce(math.max);
  final span = high - low;
  return (t) => span > 0 ? (noise(t) - low) / span : 0.5;
}

/// Lays the sea flat at the bottom. It takes no place in the order the
/// water comes in: the sea is there from the start, and the land rises out
/// of it.
void flattenSea(LandGrid g) {
  for (final i in g.all) {
    if (g.water[i] == Water.sea) g.pour(i, Water.sea);
  }
}
