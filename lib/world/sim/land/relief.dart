import 'dart:math' as math;

import '../preset.dart';
import '../world_land.dart';
import 'land_grid.dart';

/// Gives every cell of [g] its raw height, [LandGrid.hv], in the shape of
/// [relief]. Only the order of the heights counts. [winding] bends the
/// noise's coordinates so broad terraces have fewer long straight edges.
void shape(LandGrid g, Relief relief, {bool winding = false}) {
  final n = g.n;
  final centre = (n - 1) / 2;
  final farthest = math.sqrt(2) * centre;
  for (var i = 0; i < g.cellCount; i++) {
    final ox = (i % n) / n;
    final oy = (i ~/ n) / n;
    // Reuse the existing noise without drawing new random numbers. The
    // two directions sample it differently, so they do not move together.
    final x = ox + (winding ? (g.patches.at(oy, ox) - 0.5) * 0.16 : 0.0);
    final y = oy + (winding ? (g.patches.at(1 - ox, oy) - 0.5) * 0.16 : 0.0);
    double crest(double x, double y) => 1 - (g.ridges.at(x, y) * 2 - 1).abs();
    double rounded() => g.middle.at(x, y) * 0.5 + g.broad.at(x, y) * 0.5;
    g.hv[i] = switch (relief) {
      Relief.ridges =>
        g.middle.at(x, y) * 0.35 +
            g.broad.at(x, y) * 0.3 +
            math.pow(crest(x, y), 2) * 0.55,
      // A crest not squared falls away slowly on either side.
      Relief.gentleRidges =>
        g.middle.at(x, y) * 0.3 + g.broad.at(x, y) * 0.35 + crest(x, y) * 0.45,
      // The noise stretched three times along the world's x.
      Relief.axisRidges =>
        g.middle.at(x / 3, y) * 0.35 +
            g.broad.at(x / 3, y) * 0.3 +
            math.pow(crest(x / 3, y), 2) * 0.55,
      // The finer noise leads, so the highest ground is several knolls.
      Relief.hills =>
        g.patches.at(x, y) * 0.5 +
            g.middle.at(x, y) * 0.3 +
            g.broad.at(x, y) * 0.2,
      Relief.outcrops || Relief.flat => rounded(),
      Relief.cone =>
        (1 -
                    math.sqrt(
                          math.pow(i % n - centre, 2) +
                              math.pow(i ~/ n - centre, 2),
                        ) /
                        farthest) *
                0.8 +
            g.middle.at(x, y) * 0.2,
    };
  }
}

/// Gives [cells] heights by the rank of their raw height. A share
/// [mountains] of them becomes mountains of steps 4 to [maxHeight] in the
/// shape of [relief]; the rest is plain of steps 0 to 3, or to [maxHeight]
/// when that is lower, in which case there are no mountains.
///
/// Mountains of [Relief.outcrops] stand in small patches; those of
/// [Relief.flat] in a ridge along the edge on the side [ridgeSide] of `v`,
/// -1 above and 1 below; the others on the highest ground.
void raise(
  LandGrid g,
  List<int> cells, {
  required double mountains,
  required int maxHeight,
  required Relief relief,
  int ridgeSide = -1,
}) {
  if (cells.isEmpty) return;
  final sorted = g.rank(cells);
  for (var k = 0; k < sorted.length; k++) {
    g.elev[sorted[k]] = sorted.length > 1 ? k / (sorted.length - 1) : 0.0;
  }
  final want = maxHeight >= WorldLand.mountainFrom
      ? (mountains * cells.length).round()
      : 0;
  final peak = switch (relief) {
    Relief.outcrops => _outcrops(g, sorted, want),
    Relief.flat => _edgeRidge(g, cells, want, ridgeSide),
    _ => sorted.sublist(sorted.length - want),
  };
  for (final i in peak) {
    g.mountain[i] = true;
  }

  // Mountains from [WorldLand.mountainFrom] up to the highest step, by their
  // rank among mountains; the plain by its rank among the plain, up to the
  // step just below the mountains. (The 3 in `step * top / 3` below is the
  // four steps of the plain, not the mountain line.)
  final top = math.min(WorldLand.mountainFrom - 1, maxHeight);
  final peaks = g.rank(peak);
  for (var k = 0; k < peaks.length; k++) {
    final r = k / peaks.length;
    final steps = maxHeight - WorldLand.mountainFrom + 1;
    g.height[peaks[k]] = math.min(
      maxHeight,
      WorldLand.mountainFrom + (r * steps).floor(),
    );
  }
  final plain = [
    for (final i in sorted)
      if (!g.mountain[i]) i,
  ];
  for (var k = 0; k < plain.length; k++) {
    final r = plain.length > 1 ? k / (plain.length - 1) : 0.0;
    final step = r < 0.3
        ? 0
        : r < 0.55
        ? 1
        : r < 0.8
        ? 2
        : 3;
    g.height[plain[k]] = (step * top / 3).round();
  }
}

/// About [want] cells of [sorted], lowest first, in patches of 3 to 12
/// cells of a new map, each on high ground apart from the others.
List<int> _outcrops(LandGrid g, List<int> sorted, int want) {
  final peak = <int>[];
  if (want == 0) return peak;
  final patchOf = List.filled(g.cellCount, -1);
  final among = List.filled(g.cellCount, false);
  for (final i in sorted) {
    among[i] = true;
  }
  // Patches rise from the upper half of the land.
  final high = sorted.sublist(sorted.length ~/ 2);
  final apart = math.max(1, (3 * g.presetScale).round());
  while (peak.length < want) {
    final room = [
      for (final i in high)
        if (patchOf[i] < 0 && g.clearAround(i, patchOf, apart)) i,
    ];
    if (room.isEmpty) break;
    final id = peak.length;
    final seed = room[g.random.nextInt(room.length)];
    final size = math.min(want - peak.length, g.presetSize(const Span(3, 12)));
    // The patch grows to its highest neighbours.
    final queue = CostQueue()..add(-g.hv[seed], seed);
    var grown = 0;
    while (grown < size && !queue.isEmpty) {
      final (_, c) = queue.removeFirst();
      if (patchOf[c] >= 0) continue;
      patchOf[c] = id;
      peak.add(c);
      grown++;
      for (final k in g.sides[c]) {
        if (among[k] && patchOf[k] < 0) queue.add(-g.hv[k], k);
      }
    }
  }
  return peak;
}

/// [want] of [cells] along the edge on [side] of `v`, the ridge's foot
/// bent by the raw height.
List<int> _edgeRidge(LandGrid g, List<int> cells, int want, int side) {
  double score(int i) => side * g.v(i) / g.rb + g.hv[i] * 0.3;
  final byScore = cells.toList()
    ..sort((a, b) {
      final by = score(b).compareTo(score(a));
      return by != 0 ? by : a.compareTo(b);
    });
  return byScore.take(want).toList();
}

/// Keeps every land in one piece: wherever mountains wall off dry ground of
/// 20 cells or more (of the v4 sketch's map; see `LandGrid.area`) from the
/// largest dry piece of the same land, the cheapest way over them becomes a
/// pass of height 3. Marsh counts as dry ground. Smaller pockets in the
/// rock stay as they are; lands the sea parts are kept apart.
void passes(LandGrid g) {
  final pocket = g.area(20);
  // The lands the sea parts, each with its own largest piece.
  final landOf = List.filled(g.cellCount, -1);
  var lands = 0;
  for (final s in g.all) {
    if (landOf[s] >= 0 || g.water[s] == Water.sea) continue;
    landOf[s] = lands;
    final queue = [s];
    for (var k = 0; k < queue.length; k++) {
      for (final j in g.sides[queue[k]]) {
        if (landOf[j] < 0 && g.inside[j] && g.water[j] != Water.sea) {
          landOf[j] = lands;
          queue.add(j);
        }
      }
    }
    lands++;
  }
  // Marsh is walked across, so it joins the dry ground it lies in.
  bool stand(int i) =>
      g.open(i) && (g.water[i] == Water.none || g.water[i] == Water.marsh);
  while (true) {
    final pieceOf = List.filled(g.cellCount, -1);
    final sizes = <int>[];
    final main = List.filled(lands, -1);
    for (final s in g.all) {
      if (pieceOf[s] >= 0 || !stand(s)) continue;
      final piece = sizes.length;
      pieceOf[s] = piece;
      final queue = [s];
      for (var k = 0; k < queue.length; k++) {
        for (final j in g.sides[queue[k]]) {
          if (pieceOf[j] < 0 && stand(j)) {
            pieceOf[j] = piece;
            queue.add(j);
          }
        }
      }
      sizes.add(queue.length);
      final land = landOf[s];
      if (main[land] < 0 || queue.length > sizes[main[land]]) {
        main[land] = piece;
      }
    }
    bool isMain(int p) => main[landOf[p]] == pieceOf[p];
    bool cutOff(int i) =>
        pieceOf[i] >= 0 && !isMain(i) && sizes[pieceOf[i]] >= pocket;
    if (!g.all.any(cutOff)) return;
    final way = g.path(
      [
        for (final i in g.all)
          if (pieceOf[i] >= 0 && isMain(i)) i,
      ],
      cutOff,
      (k) => g.mountain[k] || cutOff(k),
    );
    if (way.isEmpty) return;
    for (final k in way) {
      if (!g.mountain[k]) continue;
      g.mountain[k] = false;
      g.height[k] = WorldLand.mountainFrom - 1;
      g.elev[k] = 0.85;
    }
  }
}

/// The cells that are not sea, lowest first: by height, then by elevation,
/// then by index.
List<int> riseOrder(LandGrid g) {
  int byRise(int a, int b) {
    final byHeight = g.height[a].compareTo(g.height[b]);
    if (byHeight != 0) return byHeight;
    final byElev = g.elev[a].compareTo(g.elev[b]);
    if (byElev != 0) return byElev;
    return a.compareTo(b);
  }

  return [
    for (final i in g.all)
      if (g.water[i] != Water.sea) i,
  ]..sort(byRise);
}
