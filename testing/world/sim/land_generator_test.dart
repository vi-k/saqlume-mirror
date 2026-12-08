import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/land/islands.dart';
import 'package:saqlume/world/sim/land/land_grid.dart';
import 'package:saqlume/world/sim/land/relief.dart';
import 'package:saqlume/world/sim/land/sea.dart';
import 'package:saqlume/world/sim/land_generator.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The size of the map of the v4 sketch, which the tests of one size
/// pin.
const _base = WorldLand.baseSize;

/// The size of a new map.
const _new = WorldLand.newSize;

Iterable<int> _neighbours(int i, int n) sync* {
  final x = i % n;
  final y = i ~/ n;
  if (x > 0) yield i - 1;
  if (x < n - 1) yield i + 1;
  if (y > 0) yield i - n;
  if (y < n - 1) yield i + n;
}

/// Every cell of [land].
Iterable<int> _cells(WorldLand land) =>
    Iterable.generate(land.size * land.size);

/// The size of the largest patch of walkable cells joined side to side.
int largestWalkableArea(WorldLand land) {
  final n = land.size;
  final seen = List.filled(n * n, false);
  var best = 0;
  for (var s = 0; s < n * n; s++) {
    if (seen[s] || !land.walkable(s)) continue;
    seen[s] = true;
    final queue = [s];
    for (var k = 0; k < queue.length; k++) {
      for (final j in _neighbours(queue[k], n)) {
        if (!seen[j] && land.walkable(j)) {
          seen[j] = true;
          queue.add(j);
        }
      }
    }
    if (queue.length > best) best = queue.length;
  }
  return best;
}

/// The sizes of the pieces of cells [inPiece] picks, joined side to side,
/// largest first.
List<int> _pieces(WorldLand land, bool Function(int) inPiece) {
  final n = land.size;
  final seen = List.filled(n * n, false);
  final sizes = <int>[];
  for (var s = 0; s < n * n; s++) {
    if (seen[s] || !inPiece(s)) continue;
    seen[s] = true;
    final queue = [s];
    for (var k = 0; k < queue.length; k++) {
      for (final j in _neighbours(queue[k], n)) {
        if (!seen[j] && inPiece(j)) {
          seen[j] = true;
          queue.add(j);
        }
      }
    }
    sizes.add(queue.length);
  }
  return sizes..sort((a, b) => b.compareTo(a));
}

/// Steps from every cell of a map [n] across to the nearest cell [from]
/// picks, side to side.
List<int> _stepsFrom(int n, bool Function(int) from) {
  final steps = List.filled(n * n, -1);
  final queue = <int>[];
  for (var i = 0; i < n * n; i++) {
    if (from(i)) {
      steps[i] = 0;
      queue.add(i);
    }
  }
  for (var k = 0; k < queue.length; k++) {
    for (final j in _neighbours(queue[k], n)) {
      if (steps[j] < 0) {
        steps[j] = steps[queue[k]] + 1;
        queue.add(j);
      }
    }
  }
  return steps;
}

/// Steps from every inside cell to the edge of `inside`: a cell beside an
/// outside cell, or on the border of the grid, is one step away.
List<int> _stepsFromEdge(WorldLand land) {
  final n = land.size;
  final steps = List.filled(n * n, -1);
  final queue = <int>[];
  for (var i = 0; i < n * n; i++) {
    if (!land.inside[i]) continue;
    final x = i % n;
    final y = i ~/ n;
    final border = x == 0 || y == 0 || x == n - 1 || y == n - 1;
    if (border || _neighbours(i, n).any((j) => !land.inside[j])) {
      steps[i] = 1;
      queue.add(i);
    }
  }
  for (var k = 0; k < queue.length; k++) {
    for (final j in _neighbours(queue[k], n)) {
      if (land.inside[j] && steps[j] < 0) {
        steps[j] = steps[queue[k]] + 1;
        queue.add(j);
      }
    }
  }
  return steps;
}

/// The conditions of [preset] with every ore it has, at the given steps.
StartConditions _start(
  Preset preset, {
  Amount water = Amount.usual,
  Amount forest = Amount.usual,
  Amount mountains = Amount.usual,
  Set<Ore>? ores,
}) => StartConditions(
  preset: preset,
  water: water,
  forest: forest,
  mountains: mountains,
  ores: ores ?? StartConditions.of(preset).ores,
);

/// The broadleaf forest, the middle of the presets.
final _forest = StartConditions.of(Preset.broadleaf);

WorldLand _land(
  StartConditions c,
  int seed, {
  double aspect = WorldLand.defaultAspect,
  int size = _new,
}) => generateLand(c, WorldRandom(seed), aspect: aspect, size: size);

/// The cell's place across the screen, `x - y`.
int _u(int i, int n) => i % n - i ~/ n;

/// The cell's place down the screen, `x + y - (n - 1)`.
int _v(int i, int n) => i % n + i ~/ n - (n - 1);

/// Whether [i] is land: inside and under no water.
bool _dry(WorldLand land, int i) =>
    land.inside[i] && land.water[i] == Water.none;

/// The outermost land on [side] of `u`, -1 the left and 1 the right, in
/// every row of the screen that has land: its `u` by its `v`.
Map<int, int> _outermost(WorldLand land, int side) {
  final n = land.size;
  final outermost = <int, int>{};
  for (final i in _cells(land)) {
    if (!land.inside[i] || land.water[i] == Water.sea) continue;
    final u = _u(i, n);
    final v = _v(i, n);
    final was = outermost[v];
    outermost[v] = was == null || side * u > side * was ? u : was;
  }
  return outermost;
}

/// The most rows one after another over which [coast], a place across the
/// screen by row, stays within a step of `u` either way: within two from
/// its least to its most.
int _longestStraight(Map<int, int> coast) {
  final rows = coast.keys.toList()..sort();
  var longest = 0;
  for (var a = 0; a < rows.length; a++) {
    var low = coast[rows[a]]!;
    var high = low;
    var b = a;
    while (b + 1 < rows.length && rows[b + 1] == rows[b] + 1) {
      final u = coast[rows[b + 1]]!;
      if (math.max(high, u) - math.min(low, u) > 2) break;
      low = math.min(low, u);
      high = math.max(high, u);
      b++;
    }
    longest = math.max(longest, b - a + 1);
  }
  return longest;
}

/// A world of an island preset: [preset] at [water], on a map [size]
/// across in the shape [aspect], from [seed].
typedef _IslandSetting = ({
  Preset preset,
  Amount water,
  int size,
  double aspect,
  int seed,
});

/// Every world the tests of the islands' edges go through: both island
/// presets at every water, on a new map and on one of the v4 sketch, in
/// the usual, the narrowest and the widest shape, from seeds 1 to 3.
final _islandSettings = <_IslandSetting>[
  for (final preset in [Preset.archipelago, Preset.volcanicIsland])
    for (final water in Amount.values)
      for (final size in [_new, _base])
        for (final aspect in [1.6, WorldLand.minAspect, WorldLand.maxAspect])
          for (var seed = 1; seed <= 3; seed++)
            (
              preset: preset,
              water: water,
              size: size,
              aspect: aspect,
              seed: seed,
            ),
];

/// The worlds of [_islandSettings], each with what to call it.
final _islandWorlds = [
  for (final s in _islandSettings)
    (
      land: _land(
        _start(s.preset, water: s.water),
        s.seed,
        aspect: s.aspect,
        size: s.size,
      ),
      why: '${s.preset} ${s.water} ${s.size} ${s.aspect} ${s.seed}',
    ),
];

/// The most a sea along the top or the bottom edge reaches in from that
/// edge, in steps of `v` of a new map: from 8 to 20 as the noise along
/// the edge goes.
const _edgeSeaDeepest = 20;

/// [cells] of the v4 sketch's map on a map [size] across.
int _len(int cells, int size) => (cells * size / _base).round();

/// Straight borders between the same two dry heights, along either grid
/// axis. Water and a change of either height end a run.
({int longest, int longEdges}) _straightTerraces(WorldLand land) {
  final n = land.size;
  var longest = 0;
  var longEdges = 0;
  void line(int start, int step, int across) {
    var run = 0;
    (int, int)? previous;
    void finish() {
      longest = math.max(longest, run);
      if (run >= 8) longEdges += run;
      run = 0;
    }

    for (var j = 0; j < n; j++) {
      final i = start + j * step;
      final k = i + across;
      final border =
          _dry(land, i) && _dry(land, k) && land.height[i] != land.height[k];
      final pair = border ? (land.height[i], land.height[k]) : null;
      if (pair == null || pair != previous) finish();
      if (pair != null) run++;
      previous = pair;
    }
    finish();
  }

  for (var j = 0; j < n - 1; j++) {
    line(j, n, 1);
    line(j * n, 1, n);
  }
  return (longest: longest, longEdges: longEdges);
}

void main() {
  test(
    'steppe and tundra terraces bend before becoming long straight walls',
    () {
      var longEdges = 0;
      var longest = 0;
      for (final preset in [Preset.steppe, Preset.tundra]) {
        for (var seed = 1; seed <= 3; seed++) {
          final edges = _straightTerraces(
            _land(StartConditions.of(preset), seed),
          );
          longEdges += edges.longEdges;
          longest = math.max(longest, edges.longest);
        }
      }
      // The former smooth field gave 589 cells in long runs, up to 23 in
      // one line. The chosen trial gave 282, up to 14: leave room
      // for small changes to water without accepting the straight walls.
      expect(longEdges, lessThanOrEqualTo(330));
      expect(longest, lessThanOrEqualTo(16));
    },
  );

  test('winding plains keep water, room and their height at every setting', () {
    for (final preset in [Preset.steppe, Preset.tundra]) {
      for (final size in [_base, _new]) {
        for (final aspect in [0.6, 1.6, 3.0]) {
          for (final mountains in Amount.values) {
            for (final water in Amount.values) {
              for (var seed = 1; seed <= 3; seed++) {
                final c = _start(preset, mountains: mountains, water: water);
                final land = _land(c, seed, size: size, aspect: aspect);
                final why = '$preset $size $aspect $mountains $water $seed';
                expect(
                  land.height.reduce(math.max),
                  lessThanOrEqualTo(c.spec.maxHeight.of(mountains)),
                  reason: why,
                );
                expect(
                  largestWalkableArea(land),
                  greaterThanOrEqualTo(size == _base ? 100 : 400),
                  reason: why,
                );
                expect(
                  land.water.any((w) => w != Water.none),
                  isTrue,
                  reason: why,
                );
                final json = jsonEncode(land.toJson());
                expect(
                  jsonEncode(
                    _land(c, seed, size: size, aspect: aspect).toJson(),
                  ),
                  json,
                  reason: 'repeat $why',
                );
                expect(
                  jsonEncode(WorldLand.fromJson(land.toJson()).toJson()),
                  json,
                  reason: 'save $why',
                );
              }
            }
          }
        }
      }
    }
  });

  test('a narrow volcanic island is round and fits inside its sea', () {
    for (final size in [_base, _new]) {
      for (final water in Amount.values) {
        for (final mountains in Amount.values) {
          for (var seed = 1; seed <= 6; seed++) {
            final land = _land(
              _start(Preset.volcanicIsland, water: water, mountains: mountains),
              seed,
              aspect: 0.6,
              size: size,
            );
            final cells = _cells(land)
                .where((i) => land.inside[i] && land.water[i] != Water.sea)
                .toList();
            final why = '$size $water $mountains $seed';
            final share = cells.length / land.inside.where((v) => v).length;
            expect(share, inInclusiveRange(0.14, 0.17), reason: why);
            expect(
              _pieces(land, cells.toSet().contains),
              hasLength(1),
              reason: why,
            );
            final u = cells.map((i) => _u(i, size));
            final v = cells.map((i) => _v(i, size));
            final shape =
                2 *
                (u.reduce(math.max) - u.reduce(math.min) + 1) /
                (v.reduce(math.max) - v.reduce(math.min) + 1);
            expect(shape, inInclusiveRange(1.4, 2.6), reason: why);
            for (final i in cells) {
              expect(
                _u(i, size).abs(),
                lessThanOrEqualTo(land.ra - 1.5 * size / _new),
                reason: why,
              );
              expect(
                _v(i, size).abs(),
                lessThanOrEqualTo(land.rb - 1),
                reason: why,
              );
            }
          }
        }
      }
    }
  });

  test('the volcano has no abrupt shape switch at the usual aspect', () {
    for (var seed = 1; seed <= 6; seed++) {
      final c = StartConditions.of(Preset.volcanicIsland);
      final narrow = _land(c, seed, aspect: 1.59);
      final usual = _land(c, seed, aspect: 1.6);
      final old = _cells(usual)
          .where((i) => usual.inside[i] && usual.water[i] != Water.sea)
          .toSet();
      final next = _cells(narrow)
          .where((i) => narrow.inside[i] && narrow.water[i] != Water.sea)
          .toSet();
      expect(
        old.difference(next).length + next.difference(old).length,
        lessThan(old.length * 0.08),
        reason: 'seed $seed',
      );
    }
  });

  test(
    'the small compact volcano stays whole through intermediate aspects',
    () {
      for (var seed = 1; seed <= 6; seed++) {
        var previous = 0;
        for (final aspect in [0.6, 0.8, 1.0, 1.2, 1.4, 1.59, 1.6]) {
          final land = _land(
            StartConditions.of(Preset.volcanicIsland),
            seed,
            aspect: aspect,
            size: _base,
          );
          final cells = _cells(land)
              .where((i) => land.inside[i] && land.water[i] != Water.sea)
              .toSet();
          final why = '$seed $aspect';
          expect(_pieces(land, cells.contains), hasLength(1), reason: why);
          expect(
            cells.length,
            greaterThanOrEqualTo(previous * 0.95),
            reason: why,
          );
          expect(
            largestWalkableArea(land),
            greaterThan(cells.length * 0.2),
            reason: why,
          );
          for (final i in cells) {
            expect(
              _u(i, _base).abs(),
              lessThanOrEqualTo(land.ra - 0.75),
              reason: why,
            );
            expect(
              _v(i, _base).abs(),
              lessThanOrEqualTo(land.rb - 1),
              reason: why,
            );
          }
          previous = cells.length;
        }
      }
    },
  );

  test('every preset leaves room to stand at every shape', () {
    for (final preset in Preset.values) {
      for (final aspect in [WorldLand.minAspect, 1.6, WorldLand.maxAspect]) {
        for (var seed = 1; seed <= 3; seed++) {
          final land = _land(StartConditions.of(preset), seed, aspect: aspect);
          final why = '$preset $aspect $seed';
          expect(
            largestWalkableArea(land),
            greaterThanOrEqualTo(400),
            reason: why,
          );
          expect(land.water.any((w) => w != Water.none), isTrue, reason: why);
        }
      }
    }
  });

  test('islands and lakes leave room to stand at every water', () {
    for (final preset in [
      Preset.archipelago,
      Preset.volcanicIsland,
      Preset.lakeland,
    ]) {
      for (final water in Amount.values) {
        for (final aspect in [WorldLand.minAspect, 1.6, WorldLand.maxAspect]) {
          for (var seed = 1; seed <= 20; seed++) {
            final land = _land(
              _start(preset, water: water),
              seed,
              aspect: aspect,
            );
            expect(
              largestWalkableArea(land),
              greaterThanOrEqualTo(400),
              reason: '$preset $water $aspect $seed',
            );
          }
        }
      }
    }
  });

  test("the archipelago has as many islands as its water says", () {
    final spec = presetSpecs[Preset.archipelago]!;
    for (final water in Amount.values) {
      final islands = spec.water.of(water).islands;
      final most = spec.water.of(water).islandCells.high;
      for (var seed = 1; seed <= 5; seed++) {
        final land = _land(_start(Preset.archipelago, water: water), seed);
        final pieces = _pieces(
          land,
          (i) => land.inside[i] && land.water[i] != Water.sea,
        );
        final why = '$water $seed: $pieces';
        expect(
          pieces.length,
          inInclusiveRange(islands.low, islands.high),
          reason: why,
        );
        expect(pieces.first, lessThanOrEqualTo(most), reason: why);
      }
    }
  });

  test('every preset makes land at its extremes', () {
    for (final preset in Preset.values) {
      for (final a in [Amount.less, Amount.more]) {
        final land = _land(
          _start(preset, water: a, forest: a, mountains: a),
          1,
        );
        expect(
          _cells(land).where((i) => _dry(land, i)),
          isNotEmpty,
          reason: '$preset $a',
        );
      }
    }
  });

  test('the land runs past the left and the right edge', () {
    // Every world but the islands: no sea at the side of the screen,
    // `|u| = ra`, nor in the margin past it that the screen cuts off. A
    // cell reaches a step of `u` either way of its middle, so one past
    // `ra - 1` shows on the edge. Only a sea along the top or the bottom
    // edge reaches the sides, and only as deep as it lies along that
    // edge.
    final bad = <String>[];
    for (final preset in Preset.values) {
      final spec = presetSpecs[preset]!;
      for (final water in Amount.values) {
        final w = spec.water.of(water);
        if (w.islands.high > 0) continue;
        for (final size in [_new, _base]) {
          final deepest = _edgeSeaDeepest * size / _new;
          for (final aspect in [
            1.6,
            WorldLand.minAspect,
            WorldLand.maxAspect,
          ]) {
            for (var seed = 1; seed <= 3; seed++) {
              final land = _land(
                _start(preset, water: water),
                seed,
                aspect: aspect,
                size: size,
              );
              final n = land.size;
              final side = [
                for (final i in _cells(land))
                  if (land.inside[i] &&
                      land.water[i] == Water.sea &&
                      _u(i, n).abs() > land.ra - 1 &&
                      !(w.seaEdge && _v(i, n).abs() > land.rb - deepest))
                    '(${_u(i, n)}, ${_v(i, n)})',
              ];
              if (side.isNotEmpty) {
                bad.add(
                  '$preset $water $size $aspect $seed: ${side.length} '
                  'cells, ${side.take(3).join(' ')}',
                );
              }
            }
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('no land of the islands reaches the left or right edge', () {
    for (final (:land, :why) in _islandWorlds) {
      // The preset's lengths are given for a new map.
      final k = land.size / _new;
      for (final i in _cells(land)) {
        if (!land.inside[i] || _u(i, land.size).abs() <= land.ra - 1.5 * k) {
          continue;
        }
        expect(land.water[i], Water.sea, reason: '$why $i');
      }
    }
  });

  test('island coasts turn around their chosen shape', () {
    // The islands alone have seas at the sides; every other land runs past
    // them.
    for (final preset in [Preset.archipelago, Preset.volcanicIsland]) {
      for (final aspect in [1.6, WorldLand.minAspect, WorldLand.maxAspect]) {
        for (var seed = 1; seed <= 3; seed++) {
          final land = _land(StartConditions.of(preset), seed, aspect: aspect);
          for (final side in [-1, 1]) {
            final coast = _outermost(land, side);
            final why = '$preset $aspect $seed ${side < 0 ? 'left' : 'right'}';
            // A coast stands within a step of `u` only where it turns: round
            // the tip of a headland or the bottom of a cove the outermost
            // cell goes a step out, a step out again and back, five rows.
            // An island's own coast may stand for one more before the sea
            // cuts a notch in it. Six rows are three cells of the screen's
            // height; the coast cut straight down stood for 25 to 83.
            // A raster circle naturally keeps near its tangent for longer;
            // the compact cone no longer cuts artificial coves into it.
            final compact = preset == Preset.volcanicIsland && aspect < 1.6;
            final longest = compact ? (coast.length * 2 / 3).ceil() : 6;
            expect(
              _longestStraight(coast),
              lessThanOrEqualTo(longest),
              reason: why,
            );
            // And it wanders across the screen as it goes down, at least
            // three cells.
            final us = coast.values;
            expect(
              us.reduce(math.max) - us.reduce(math.min),
              greaterThanOrEqualTo(6),
              reason: why,
            );
          }
        }
      }
    }
  });

  test('no island touches the top or the bottom edge', () {
    // The edge of the screen at the top and the bottom is that of the shown
    // rectangle, `|v| = rb`, as it is `|u| = ra` at the sides; the cells
    // past it are cut off by the screen. A cell reaches a step of `v`
    // either way of its middle, so one past `rb - 1` shows on the edge.
    for (final (:land, :why) in _islandWorlds) {
      final n = land.size;
      for (final i in _cells(land)) {
        if (!land.inside[i] || _v(i, n).abs() <= land.rb - 1) continue;
        expect(
          land.water[i],
          Water.sea,
          reason: '$why (${_u(i, n)}, ${_v(i, n)})',
        );
      }
    }
  });

  test('the islands are laid as they were before the lands ran past the '
      'page', () {
    // Prints of whole island lands, taken before the side seas left the
    // other lands and unchanged by that: a change to how the islands are
    // laid must mean it, and take new prints. The order the water comes
    // in is left out: it is not how the islands lie. To take new prints,
    // print `fingerprint(...)` in hex for each row below and paste the
    // values into the table. The archipelago's were taken again when its
    // metals were shared out among its islands: only its deposits moved.
    // The volcano's were taken again when its island grew round in a wide
    // sea (2026-10-28); the narrow cone became compact on 2026-10-30.
    int fingerprint(WorldLand land) {
      var h = 0x811C9DC5;
      final json = land.toJson()..remove('waterOrder');
      for (final b in utf8.encode(jsonEncode(json))) {
        h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF;
      }
      return h;
    }

    for (final (preset, water, size, aspect, seed, want) in [
      (Preset.archipelago, Amount.less, _base, 1.6, 1, 0x9ebc1745),
      (Preset.archipelago, Amount.usual, _new, 0.6, 2, 0x0c262f60),
      (Preset.archipelago, Amount.more, _new, 3.0, 3, 0x6125c9d6),
      (Preset.volcanicIsland, Amount.less, _base, 1.6, 1, 0x0fef734e),
      (Preset.volcanicIsland, Amount.usual, _new, 0.6, 2, 0xf9fe86a3),
      (Preset.volcanicIsland, Amount.more, _new, 3.0, 3, 0x86363e09),
    ]) {
      final c = StartConditions(
        preset: preset,
        water: water,
        ores: StartConditions.of(preset).ores,
      );
      expect(
        fingerprint(_land(c, seed, aspect: aspect, size: size)),
        want,
        reason: '${preset.name} ${water.name} $size $aspect $seed',
      );
    }
  });

  test('the side seas never cut an island', () {
    // The seas along the edges are laid before the islands grow, so none
    // of the land the islands take goes under them afterwards.
    for (final s in _islandSettings) {
      final spec = presetSpecs[s.preset]!;
      final g = LandGrid(
        WorldRandom(s.seed),
        WorldLand.shownAspect(s.aspect),
        s.size,
      );
      shape(g, spec.relief);
      final took = islandMap(
        g,
        spec.water.of(s.water),
        cone: spec.relief == Relief.cone,
      );
      final why = '${s.preset} ${s.water} ${s.size} ${s.aspect} ${s.seed}';
      expect(took, isNotEmpty, reason: why);
      expect(
        [
          for (final i in took)
            if (g.water[i] == Water.sea) i,
        ],
        isEmpty,
        reason: why,
      );
    }
    // A side sea that cut an island would leave its coast standing
    // straight down the screen, on a map of any size.
    for (final (index, (:land, :why)) in _islandWorlds.indexed) {
      for (final side in [-1, 1]) {
        final coast = _outermost(land, side);
        final compact =
            _islandSettings[index].preset == Preset.volcanicIsland &&
            land.aspect < 1.6;
        final longest = compact ? (coast.length * 2 / 3).ceil() : 6;
        expect(
          _longestStraight(coast),
          lessThanOrEqualTo(longest),
          reason: '$why $side',
        );
      }
    }
  });

  test('the side seas round islands keep near the edge, their own for '
      'every seed', () {
    // The islands alone have seas at the sides.
    final coasts = <String>{};
    for (final size in [_new, _base]) {
      // Eight steps of a new map; on the smallest map seven, as the coast
      // keeps room for a whole turn either way.
      final widest = size == _new ? 8 : 7;
      for (final aspect in [1.6, WorldLand.minAspect, WorldLand.maxAspect]) {
        for (var seed = 1; seed <= 3; seed++) {
          final g = LandGrid(WorldRandom(seed), aspect, size);
          sideSeas(g);
          final why = '$size $aspect $seed';
          final innermost = <int, int>{};
          for (final i in g.all) {
            if (g.water[i] != Water.sea) continue;
            final u = g.u(i).round();
            expect(u.abs(), greaterThan(g.ra - widest), reason: '$why $i');
            final v = g.v(i).round();
            if (u < 0) innermost[v] = math.max(innermost[v] ?? u, u);
          }
          // The sea takes the outermost cell of every row.
          final rows = {for (final i in g.all) g.v(i).round()}.toList()..sort();
          expect(innermost.keys.toSet(), rows.toSet(), reason: why);
          coasts.add(
            '$size $aspect ${[for (final v in rows) innermost[v]].join(',')}',
          );
        }
      }
    }
    // Every seed draws a coast of its own.
    expect(coasts, hasLength(2 * 3 * 3));
  });

  test("every desert stream starts below the snow of its high ridges", () {
    for (final mountains in [Amount.usual, Amount.more]) {
      for (final seed in [1, 2, 3]) {
        final land = _land(_start(Preset.desert, mountains: mountains), seed);
        final n = land.size;
        final fromSnow = _stepsFrom(n, (i) => land.snow[i]);
        bool stream(int i) => land.water[i] == Water.stream;
        final why = '$mountains $seed';
        expect(_cells(land).where(stream), isNotEmpty, reason: why);
        // Each stream, a piece of stream cells, has its head by the snow.
        final seen = List.filled(n * n, false);
        for (final s in _cells(land)) {
          if (seen[s] || !stream(s)) continue;
          seen[s] = true;
          final piece = [s];
          for (var k = 0; k < piece.length; k++) {
            for (final j in _neighbours(piece[k], n)) {
              if (!seen[j] && stream(j)) {
                seen[j] = true;
                piece.add(j);
              }
            }
          }
          expect(
            piece.any((i) => fromSnow[i] >= 0 && fromSnow[i] <= _len(3, n)),
            isTrue,
            reason: '$why $s',
          );
        }
      }
    }
  });

  test('snowmelt comes from below the snow', () {
    for (final (preset, mountains) in [
      (Preset.highlands, Amount.usual),
      (Preset.desert, Amount.more),
    ]) {
      final from = presetSpecs[preset]!.snowFrom;
      for (final seed in [1, 2]) {
        final land = _land(_start(preset, mountains: mountains), seed);
        final n = land.size;
        final fromSnow = _stepsFrom(
          n,
          (i) => land.ground[i] == Ground.mountain && land.height[i] >= from,
        );
        final streams = [
          for (final i in _cells(land))
            if (land.water[i] == Water.stream) i,
        ];
        final why = '$preset $seed';
        expect(streams, isNotEmpty, reason: why);
        expect(
          streams.any((i) => fromSnow[i] >= 0 && fromSnow[i] <= _len(3, n)),
          isTrue,
          reason: why,
        );
      }
    }
  });

  test('island coasts do not follow the screen', () {
    for (final preset in [Preset.archipelago, Preset.volcanicIsland]) {
      for (var seed = 1; seed <= 4; seed++) {
        final land = _land(StartConditions.of(preset), seed);
        final n = land.size;
        final fromEdge = _stepsFromEdge(land);
        final ring = _len(4, n);
        final coast = [
          for (final i in _cells(land))
            if (land.inside[i] &&
                land.water[i] != Water.sea &&
                _neighbours(i, n).any((j) => land.water[j] == Water.sea))
              i,
        ];
        final onTheLine = coast.where((i) => fromEdge[i] == ring + 1).length;
        expect(coast, isNotEmpty);
        expect(
          onTheLine,
          lessThan(coast.length * 0.2),
          reason: '$preset $seed: $onTheLine of ${coast.length}',
        );
      }
    }
  });

  test('mountains take their share', () {
    for (final preset in Preset.values) {
      final want = presetSpecs[preset]!.mountains.usual;
      for (final seed in [1, 2]) {
        final land = _land(StartConditions.of(preset), seed);
        // The share is of the land, and a marsh is land.
        final ground = _cells(land)
            .where((i) => _dry(land, i) || land.water[i] == Water.marsh)
            .toList();
        final mountains = ground
            .where((i) => land.height[i] >= WorldLand.mountainFrom)
            .length;
        final share = mountains / ground.length;
        final why = '$preset $seed: $share of $want';
        if (want == 0) {
          expect(mountains, 0, reason: why);
        } else {
          expect(share, inInclusiveRange(want * 0.5, want * 1.5), reason: why);
        }
      }
    }
  });

  test("snow lies from the preset's snow line", () {
    for (final preset in Preset.values) {
      final from = presetSpecs[preset]!.snowFrom;
      for (final a in Amount.values) {
        final land = _land(_start(preset, mountains: a), 1);
        for (final i in _cells(land)) {
          expect(
            land.snow[i],
            _dry(land, i) && land.height[i] >= from,
            reason: '$preset $a $i',
          );
        }
      }
    }
  });

  test('the same seed and conditions give the same land', () {
    for (final preset in Preset.values) {
      for (final aspect in [0.6, 1.6, 3.0]) {
        expect(
          jsonEncode(_land(StartConditions.of(preset), 5, aspect: aspect)),
          jsonEncode(_land(StartConditions.of(preset), 5, aspect: aspect)),
          reason: '$preset $aspect',
        );
      }
    }
  });

  test('a preset has only the water it names', () {
    for (final preset in Preset.values) {
      for (final a in Amount.values) {
        final w = presetSpecs[preset]!.water.of(a);
        final land = _land(_start(preset, water: a), 2);
        final why = '$preset $a';
        bool none(Water kind) => !land.water.contains(kind);
        if (w.rivers.high == 0) expect(none(Water.river), isTrue, reason: why);
        if (w.lakes.high == 0 &&
            w.lakeShare == 0 &&
            w.oases.high == 0 &&
            !w.craterLake) {
          expect(none(Water.lake), isTrue, reason: why);
        }
        if (w.marshShare == 0) expect(none(Water.marsh), isTrue, reason: why);
        if (w.hotSprings.high == 0) {
          expect(none(Water.hotSpring), isTrue, reason: why);
        }
        if (w.streams.high == 0) {
          expect(none(Water.stream), isTrue, reason: why);
        }
        if (w.springs.high == 0) {
          expect(none(Water.spring), isTrue, reason: why);
        }
      }
    }
  });

  test('a desert has one spring off the mountains', () {
    for (final size in [_base, _new]) {
      for (final seed in [1, 2]) {
        final land = _land(StartConditions.of(Preset.desert), seed, size: size);
        final fromMountains = _stepsFrom(
          size,
          (i) => land.ground[i] == Ground.mountain,
        );
        final springs = [
          for (final i in _cells(land))
            if (land.water[i] == Water.spring) i,
        ];
        final near = _len(3, size);
        expect(springs, hasLength(1), reason: '$size $seed');
        expect(fromMountains[springs.single], greaterThan(near));
        expect(land.grassMax.every((g) => g <= 0.2), isTrue);
        for (final i in _cells(land)) {
          if (land.water[i] == Water.stream) {
            expect(
              fromMountains[i],
              lessThanOrEqualTo(near),
              reason: '$size $seed $i',
            );
          }
        }
      }
    }
  });

  test('rivers run off the land into the sea or past the edge', () {
    for (final aspect in [WorldLand.minAspect, 1.6, WorldLand.maxAspect]) {
      for (var seed = 1; seed <= 10; seed++) {
        final land = _land(_forest, seed, aspect: aspect);
        final n = land.size;
        final fromEdge = _stepsFromEdge(land);
        expect(
          [
            for (final i in _cells(land))
              if (land.water[i] == Water.river &&
                  (fromEdge[i] == 1 ||
                      _neighbours(i, n).any((j) => land.water[j] == Water.sea)))
                i,
          ],
          isNotEmpty,
          reason: '$aspect $seed',
        );
      }
    }
  });

  test('a preset without trees at its least grows none', () {
    for (final preset in Preset.values) {
      final spec = presetSpecs[preset]!;
      if (spec.forest.less > 0) continue;
      final mix = spec.treesOf(Amount.less);
      final land = _land(_start(preset, forest: Amount.less), 4);
      // Scrub, reeds and berries are not trees: they stay.
      expect(land.tree.any(mix.containsKey), isFalse, reason: '$preset');
    }
  });

  test("trees are the preset's own and stand below its tree line", () {
    for (final preset in Preset.values) {
      final spec = presetSpecs[preset]!;
      final own = {
        ...spec.trees.keys,
        if (spec.shrubLand > 0) Tree.shrub,
        if (spec.reedLand > 0) Tree.reed,
      };
      final land = _land(StartConditions.of(preset), 1);
      for (final i in _cells(land)) {
        final tree = land.tree[i];
        if (tree == null) continue;
        expect(own, contains(tree), reason: '$preset $i');
        if (spec.treesBelow case final below?) {
          expect(land.height[i], lessThan(below), reason: '$preset $i');
        }
      }
    }
  });

  test('a tree stands where there is timber, and a fruit tree where fruit', () {
    for (final preset in Preset.values) {
      final land = _land(StartConditions.of(preset), 4);
      for (final i in _cells(land)) {
        final kind = land.tree[i]?.kind;
        // A bush gives fruit and no wood.
        final wood = kind != null && kind != TreeKind.shrub;
        expect(land.timber[i] > 0, wood, reason: '$preset $i');
        if (kind == TreeKind.fruit || kind == TreeKind.shrub) {
          expect(land.fruit[i], greaterThan(0), reason: '$preset $i');
        }
      }
    }
  });

  test('the delta has no stone', () {
    final land = _land(StartConditions.of(Preset.delta), 1);
    expect(land.ground, isNot(contains(Ground.rock)));
    expect(land.ground, isNot(contains(Ground.mountain)));
  });

  test('only the chosen ores lie, as veins under rock', () {
    for (final size in [_base, _new]) {
      for (final seed in [1, 2]) {
        final land = _land(
          _start(Preset.broadleaf, ores: {Ore.copper}),
          seed,
          size: size,
        );
        expect(land.deposit.where((d) => d?.ore == Ore.copper), isNotEmpty);
        for (final i in _cells(land)) {
          final d = land.deposit[i];
          if (d == null) continue;
          expect(d, Deposit(Ore.copper, DepositKind.vein));
          expect(land.ground[i], anyOf(Ground.rock, Ground.mountain));
        }
      }
    }
    final none = _land(_start(Preset.highlands, ores: const {}), 1);
    expect(none.deposit.every((d) => d == null), isTrue);
    expect(
      Deposit(Ore.tin, DepositKind.vein),
      isNot(Deposit(Ore.tin, DepositKind.bog)),
    );
  });

  test('a meteorite falls once or twice whatever its abundance', () {
    for (var seed = 1; seed <= 4; seed++) {
      final land = _land(_start(Preset.tundra, ores: {Ore.iron}), seed);
      final iron = land.deposit.where((d) => d?.ore == Ore.iron).length;
      // A rare bog and a meteorite: 1–3 and 1–2.
      expect(iron, inInclusiveRange(2, 5), reason: '$seed');
    }
  });

  test('the creation order covers the land and the water once', () {
    // The sea is there from the start, the land rising out of it, so the
    // water comes to every water cell but the sea's.
    for (final preset in Preset.values) {
      for (final size in [_base, _new]) {
        final land = _land(StartConditions.of(preset), 1, size: size);
        final why = '$preset $size';
        final wet = [
          for (final i in _cells(land))
            if (land.water[i] != Water.none && land.water[i] != Water.sea) i,
        ];
        expect(land.waterOrder.toSet(), wet.toSet(), reason: why);
        expect(land.waterOrder, hasLength(wet.length), reason: why);
        final risen = [
          for (final i in _cells(land))
            if (land.inside[i] && land.water[i] != Water.sea) i,
        ];
        expect(land.riseOrder.toSet(), risen.toSet(), reason: why);
        expect(land.riseOrder, hasLength(risen.length), reason: why);
        for (var k = 1; k < land.riseOrder.length; k++) {
          expect(
            land.height[land.riseOrder[k]],
            greaterThanOrEqualTo(land.height[land.riseOrder[k - 1]]),
            reason: '$why $k',
          );
        }
        expect(
          land.greenStart.every((g) => g >= 0 && g <= 0.75),
          isTrue,
          reason: why,
        );
      }
    }
  });

  test('a new land is twice the v4 sketch across', () {
    final land = generateLand(_forest, WorldRandom(5));
    expect(land.size, _new);
    expect(land.inside, hasLength(_new * _new));
    expect(land.toJson(), _land(_forest, 5).toJson());
  });

  test('the 16:10 shape is the land made without a shape', () {
    for (final size in [_base, _new]) {
      for (final preset in [Preset.broadleaf, Preset.archipelago]) {
        final c = StartConditions.of(preset);
        expect(
          _land(c, 5, aspect: 1.6, size: size).toJson(),
          generateLand(c, WorldRandom(5), size: size).toJson(),
          reason: '$size $preset',
        );
      }
    }
  });

  test('the shown land takes the shape it is given', () {
    for (final size in [_base, _new]) {
      for (final aspect in [1.0, 2.5]) {
        final land = _land(_forest, 5, aspect: aspect, size: size);
        expect(land.aspect, aspect);
        final (:ra, :rb) = WorldLand.halfSizes(aspect, size);
        // The rim of cells drawn beyond the rectangle, as wide on the page
        // whatever the size.
        final rim = 1.2 * size / _base;
        for (final i in _cells(land)) {
          final u = _u(i, size);
          final v = _v(i, size);
          expect(
            land.inside[i],
            u.abs() <= ra + rim && v.abs() <= rb + rim,
            reason: '$size $aspect $i',
          );
        }
      }
    }
  });

  test('a shape beyond the bounds makes the land of the bound', () {
    for (final (beyond, bound) in [
      (0.1, WorldLand.minAspect),
      (10.0, WorldLand.maxAspect),
    ]) {
      expect(
        _land(_forest, 5, aspect: beyond, size: _base).toJson(),
        _land(_forest, 5, aspect: bound, size: _base).toJson(),
        reason: '$beyond',
      );
    }
  });

  test('16:10 is 22 by 27.5, and the half sizes give the shape back', () {
    expect(WorldLand.halfSizes(1.6, _base), (ra: 22.0, rb: 27.5));
    expect(WorldLand.halfSizes(1.6, _new), (ra: 44.0, rb: 55.0));
    for (final (size, sum) in [(_base, 49.5), (_new, 99.0)]) {
      for (final aspect in [0.6, 0.75, 1.0, 1.23, 2.0, 2.5, 3.0]) {
        final (:ra, :rb) = WorldLand.halfSizes(aspect, size);
        expect(2 * ra / rb, closeTo(aspect, 1e-12), reason: '$aspect');
        expect(ra + rb, closeTo(sum, 1e-12), reason: '$aspect');
      }
    }
    expect(WorldLand.shownAspect(1.234), 1.23);
    expect(WorldLand.shownAspect(1.236), 1.24);
    expect(WorldLand.shownAspect(0.1), WorldLand.minAspect);
    expect(WorldLand.shownAspect(double.infinity), WorldLand.maxAspect);
    expect(WorldLand.halfSizes(1.234, _base), WorldLand.halfSizes(1.23, _base));
  });

  test('land survives JSON', () {
    for (final size in [_base, _new]) {
      for (final preset in Preset.values) {
        final c = StartConditions.of(preset);
        final json = _land(c, 6, aspect: 2.37, size: size).toJson();
        expect(json['aspect'], 2.37);
        expect(json['size'], size);
        final back = WorldLand.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>,
        );
        expect(back.size, size);
        expect(back.toJson(), json, reason: '$size $preset');
      }
    }
  });

  test('a deposit is written as ore dot kind, and an unknown one throws', () {
    final json = _land(_forest, 4, size: _base).toJson();
    final written = (json['deposit']! as List<Object?>).whereType<String>();
    expect(written, isNotEmpty);
    final kinds = DepositKind.values.map((k) => k.name).toSet();
    expect(written.every((d) => kinds.contains(d.split('.').last)), isTrue);
    (json['deposit']! as List<Object?>)[0] = 'tin.nonsense';
    expect(() => WorldLand.fromJson(json), throwsA(anything));
    (json['deposit']! as List<Object?>)[0] = 'tin';
    expect(() => WorldLand.fromJson(json), throwsA(anything));
  });

  test('a marsh cell is walkable', () {
    final land = _land(_forest, 4, size: _base);
    final dry = _cells(land).firstWhere(land.walkable);
    final json = land.toJson();
    (json['water']! as List<Object?>)[dry] = 'marsh';
    final marsh = WorldLand.fromJson(json);
    expect(marsh.water[dry], Water.marsh);
    expect(marsh.walkable(dry), isTrue);
    (json['water']! as List<Object?>)[dry] = 'hotSpring';
    expect(WorldLand.fromJson(json).walkable(dry), isFalse);
  });

  test('land written before the shape was kept reads as 16:10', () {
    final json = _land(_forest, 6, size: _base).toJson()..remove('aspect');
    final back = WorldLand.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    expect(back.aspect, 1.6);
    expect((back.ra, back.rb), (22.0, 27.5));
  });

  test('land written before the size could change reads as 52 across', () {
    final made = _land(_forest, 6, size: _base).toJson();
    final json = Map.of(made)
      ..remove('aspect')
      ..remove('size');
    final back = WorldLand.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    expect(back.size, WorldLand.baseSize);
    expect((back.ra, back.rb), (22.0, 27.5));
    expect(back.toJson(), made);
  });

  test('land of the wrong number of cells for its size is refused', () {
    final json = _land(_forest, 6, size: _base).toJson()..['size'] = _new;
    expect(
      () => WorldLand.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, Object?>,
      ),
      throwsArgumentError,
    );
  });
}
