import 'dart:math' as math;

import '../preset.dart';
import '../world_land.dart';
import 'land_grid.dart';
import 'sea.dart';

/// The cells beside [way] that make running water along it [width] cells
/// wide: rows across each step of the way, on its right first, then on
/// its left, and so on. Only open dry cells off the way are given.
List<int> widen(LandGrid g, List<int> way, int width) {
  if (width <= 1 || way.isEmpty) return const [];
  final n = g.n;
  final onWay = way.toSet();
  final taken = <int>{};
  final extra = <int>[];
  void across(int c, int step) {
    // The step in grid units, and its right hand: (dx, dy) -> (-dy, dx).
    final dx = step == 1 ? 1 : (step == -1 ? -1 : 0);
    final dy = step == n ? 1 : (step == -n ? -1 : 0);
    for (var j = 1; j < width; j++) {
      final side = j.isOdd ? 1 : -1;
      final far = (j + 1) ~/ 2;
      final x = c % n - dy * side * far;
      final y = c ~/ n + dx * side * far;
      if (x < 0 || y < 0 || x >= n || y >= n) continue;
      final k = y * n + x;
      if (onWay.contains(k) || !g.dry(k) || !taken.add(k)) continue;
      extra.add(k);
    }
  }

  for (var k = 0; k < way.length; k++) {
    if (k > 0) across(way[k], way[k] - way[k - 1]);
    if (k + 1 < way.length) across(way[k], way[k + 1] - way[k]);
  }
  return extra;
}

/// Lays a delta: one river [WaterSpec.riverWidth] cells wide comes in over
/// the edge across from the sea along the edge on [seaSide] of `v` (-1
/// above, 1 below) and splits halfway into as many arms as [water] counts,
/// fanned out to the sea. The arms keep a cell of dry ground between each
/// other beyond the fork, so each meets the sea in a mouth of its own.
/// The river and its arms keep off the sides of the screen,
/// [sideFringeWidest] in, so that the delta fans out on the screen.
void delta(LandGrid g, WaterSpec water, int seaSide) {
  final arms = g.countOfOne(water.deltaArms);
  final side = seaSide == 0 ? 1 : seaSide;
  // The delta lies this far either way of the middle at most.
  final within =
      g.ra - sideReach(g.ra, g.presetScale, widest: sideFringeWidest);
  bool onScreen(int c) => g.inside[c] && g.u(c).abs() < within;
  bool edgeSea(int c) =>
      g.water[c] == Water.sea && side * g.v(c) > 0 && onScreen(c);
  final entries = [
    for (final i in g.all)
      if (g.edge[i] &&
          g.water[i] == Water.none &&
          -side * g.v(i) > 0 &&
          g.u(i).abs() < g.ra / 3)
        i,
  ];
  if (entries.isEmpty) return;
  final entry = entries[g.random.nextInt(entries.length)];
  final way = g.path(
    [entry],
    edgeSea,
    (k) => onScreen(k) && (g.water[k] == Water.none || edgeSea(k)),
  );
  final dry = [
    for (final c in way)
      if (g.water[c] == Water.none) c,
  ];
  if (dry.isEmpty) return;
  final fork = dry[(dry.length * _fork).floor()];
  final main = dry.sublist(0, dry.indexOf(fork) + 1);
  final river = [...main, ...widen(g, main, water.riverWidth)];
  // The arms keep off the river and each other, but at the fork.
  final armOf = List.filled(g.cellCount, -1);
  for (final c in river) {
    _flow(g, c);
    armOf[c] = 0;
  }
  g.order(river);

  // More arms need longer to draw apart.
  final forkReach = math.max(1, ((_forkReach + arms) * g.presetScale).round());
  bool nearFork(int c) => g.distance(c, fork) <= forkReach;
  final from = [
    for (final c in river)
      if (nearFork(c)) c,
  ];
  // The arms run over open land and wear away what mountain stands in
  // their way, as the river does, though they go round it where they can.
  bool land(int k) => onScreen(k) && g.water[k] == Water.none;
  // The mouths are marked along the coast the arms can reach over land
  // from where they set out, fanned round the fork.
  final fromFork = g.steps(from, land);
  final coast = [
    for (final i in g.all)
      if (fromFork[i] >= 0 && g.sides[i].any(edgeSea)) i,
  ];
  if (coast.isEmpty) return;
  final reach = math.min(
    within - _armMargin * g.presetScale,
    math.max(arms * _armGap * g.presetScale / 2, (dry.length - main.length)),
  );
  final centre = g.u(fork).clamp(-within + reach, within - reach).toDouble();
  final hit = math.max(1, (_mouthReach * g.presetScale).round());
  // The middle arms first, then outwards in turn, so that the arms that
  // must bend round the others share the room on both sides.
  final order = List.generate(arms, (a) => a)
    ..sort((a, b) {
      final by = (2 * a - arms + 1).abs().compareTo((2 * b - arms + 1).abs());
      return by != 0 ? by : a.compareTo(b);
    });
  for (final a in order) {
    final target = arms == 1
        ? g.u(way.last)
        : centre - reach + 2 * reach * (a + 0.5) / arms;
    var mark = coast.first;
    for (final c in coast) {
      final by = (g.u(c) - target).abs().compareTo((g.u(mark) - target).abs());
      if (by < 0 || (by == 0 && c < mark)) mark = c;
    }
    bool mouth(int c) => edgeSea(c) && g.distance(c, mark) <= hit;
    final arm = g.path(
      from,
      mouth,
      (k) =>
          mouth(k) || (land(k) && (nearFork(k) || g.clearAround(k, armOf, 1))),
      // Each arm keeps near the straight line from the fork to its mark.
      toll: (k) =>
          _lineToll * _offLine(g, k, fork, mark) / g.presetScale +
          (g.mountain[k] ? _mountainToll : 0),
    );
    final cells = [
      for (final c in arm)
        if (g.water[c] == Water.none) c,
    ];
    for (final c in cells) {
      _flow(g, c);
      armOf[c] = a + 1;
    }
    g.order(cells);
  }
}

/// How far cell [i] lies from the straight line between cells [a] and
/// [b], in cells.
double _offLine(LandGrid g, int i, int a, int b) {
  final n = g.n;
  final ax = (a % n).toDouble(), ay = (a ~/ n).toDouble();
  final dx = b % n - ax, dy = b ~/ n - ay;
  final px = i % n - ax, py = i ~/ n - ay;
  final length = dx * dx + dy * dy;
  final t = length == 0 ? 0.0 : ((px * dx + py * dy) / length).clamp(0.0, 1.0);
  final ox = px - t * dx, oy = py - t * dy;
  return math.sqrt(ox * ox + oy * oy);
}

/// Puts river on [c], wearing away any mountain under it.
void _flow(LandGrid g, int c) {
  g.mountain[c] = false;
  g.pour(c, Water.river);
}

/// Silts [share] of the land by the rivers: the low dry ground nearest
/// them, as their floods leave it.
void floodplain(LandGrid g, double share) {
  if (share <= 0) return;
  final land = g.all.where((i) => g.water[i] == Water.none).length;
  final want = (share * land).round();
  final fromRiver = g.steps([
    for (final i in g.all)
      if (g.water[i] == Water.river) i,
  ], g.dry);
  final queue = CostQueue();
  for (final i in g.all) {
    if (g.dry(i) && fromRiver[i] == 1) queue.add(_cost(g, i, 1), i);
  }
  var silted = 0;
  while (silted < want && !queue.isEmpty) {
    final (_, c) = queue.removeFirst();
    if (g.silt[c]) continue;
    g.silt[c] = true;
    silted++;
    for (final k in g.sides[c]) {
      if (!g.silt[k] && g.dry(k) && fromRiver[k] > 0) {
        queue.add(_cost(g, k, fromRiver[k]), k);
      }
    }
  }
}

/// How hard a flood reaches cell [i], [steps] from the river: farther and
/// higher is harder.
double _cost(LandGrid g, int i, int steps) =>
    steps / g.presetScale + _siltHeight * g.hv[i];

/// How far along the way from the edge to the sea the delta forks.
const _fork = 0.45;

/// How close to the fork, in cells of a new map, the arms may touch, less
/// one for every arm.
const _forkReach = 2;

/// How far in, in steps of `u` of a new map, the outer mouths keep from
/// either bound the delta lies within ([sideFringeWidest] in from the
/// edge).
const _armMargin = 6;

/// The room each arm takes along the coast, in steps of `u` of a new map.
const _armGap = 10;

/// How near its mark on the coast, in cells of a new map, an arm meets the
/// sea.
const _mouthReach = 3;

/// What a step over a mountain costs an arm, beyond the step itself.
const _mountainToll = 2.0;

/// What a step off its straight line costs an arm, for every cell (of a
/// new map) it lies off the line.
const _lineToll = 0.5;

/// How many steps away from the river a rise of the whole raw height
/// counts as, for a flood.
const _siltHeight = 4.0;
