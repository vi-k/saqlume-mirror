import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/land/sea.dart';
import 'package:saqlume/world/sim/land_generator.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _n = WorldLand.newSize;

/// The land of [preset] at water [water] on a new map at 16:10.
WorldLand _land(Preset preset, int seed, {Amount water = Amount.usual}) {
  final c = StartConditions.of(preset);
  return generateLand(
    StartConditions(preset: preset, water: water, ores: c.ores),
    WorldRandom(seed),
  );
}

Iterable<int> _sides(int i) sync* {
  final x = i % _n;
  final y = i ~/ _n;
  if (x > 0) yield i - 1;
  if (x < _n - 1) yield i + 1;
  if (y > 0) yield i - _n;
  if (y < _n - 1) yield i + _n;
}

/// The pieces of the cells [inPiece] picks, joined side to side, largest
/// first.
List<List<int>> _pieces(bool Function(int) inPiece) {
  final seen = List.filled(_n * _n, false);
  final pieces = <List<int>>[];
  for (var s = 0; s < _n * _n; s++) {
    if (seen[s] || !inPiece(s)) continue;
    seen[s] = true;
    final piece = [s];
    for (var k = 0; k < piece.length; k++) {
      for (final j in _sides(piece[k])) {
        if (!seen[j] && inPiece(j)) {
          seen[j] = true;
          piece.add(j);
        }
      }
    }
    pieces.add(piece);
  }
  return pieces..sort((a, b) => b.length.compareTo(a.length));
}

int _count(WorldLand land, bool Function(int) pick) =>
    Iterable<int>.generate(_n * _n).where(pick).length;

/// Cells inside that are land: no water on them, or marsh.
bool _onLand(WorldLand land, int i) =>
    land.inside[i] &&
    (land.water[i] == Water.none || land.water[i] == Water.marsh);

/// The cell's place across the screen, `x - y`.
int _u(int i) => i % _n - i ~/ _n;

/// The cell's place down the screen, `x + y - (n - 1)`.
int _v(int i) => i % _n + i ~/ _n - (_n - 1);

final _half = WorldLand.halfSizes(WorldLand.defaultAspect, _n);

/// The share of sea in the band along the top (-1) or bottom (1) edge of
/// the shown rectangle, in its middle half across.
double _seaAlong(WorldLand land, int side) {
  var cells = 0;
  var sea = 0;
  for (var i = 0; i < _n * _n; i++) {
    if (!land.inside[i] || _u(i).abs() > _half.ra / 2) continue;
    if (side * _v(i) < _half.rb - 4) continue;
    cells++;
    if (land.water[i] == Water.sea) sea++;
  }
  return sea / cells;
}

/// The side, -1 top or 1 bottom, of the sea along an edge; 0 for none.
int _seaSide(WorldLand land) {
  final top = _seaAlong(land, -1);
  final bottom = _seaAlong(land, 1);
  if (top >= 0.9 && bottom <= 0.1) return -1;
  if (bottom >= 0.9 && top <= 0.1) return 1;
  return 0;
}

void main() {
  test('the lake district is a third water in many lakes', () {
    for (var seed = 1; seed <= 3; seed++) {
      final land = _land(Preset.lakeland, seed);
      bool fresh(int i) => switch (land.water[i]) {
        Water.lake || Water.river || Water.stream => true,
        _ => false,
      };
      final inside = _count(land, (i) => land.inside[i]);
      final share = _count(land, fresh) / inside;
      final lakes = _pieces((i) => land.water[i] == Water.lake);
      final systems = _pieces(fresh);
      final why =
          '$seed: water $share, ${lakes.length} lakes of '
          '${lakes.map((l) => l.length).toList()}, ${systems.length} systems';
      expect(share, inInclusiveRange(0.24, 0.36), reason: why);
      expect(lakes.length, inInclusiveRange(20, 48), reason: why);
      expect(lakes.first.length, greaterThan(150), reason: why);
      expect(systems.length, lessThan(lakes.length / 3), reason: why);
      // Islands on the big lakes: dry ground with lake all round.
      final islands = _pieces((i) => land.inside[i] && !fresh(i)).where(
        (piece) => piece.every(
          (i) => _sides(i)
              .every((j) => piece.contains(j) || land.water[j] == Water.lake),
        ),
      );
      expect(islands, isNotEmpty, reason: why);
    }
  });

  test('marshes take their share and stay walkable', () {
    final spec = presetSpecs[Preset.marsh]!;
    for (final water in Amount.values) {
      final want = spec.water.of(water).marshShare;
      for (var seed = 1; seed <= 3; seed++) {
        final land = _land(Preset.marsh, seed, water: water);
        final share =
            _count(land, (i) => land.water[i] == Water.marsh) /
            _count(land, (i) => _onLand(land, i));
        final walk = _pieces(land.walkable).first.length;
        final why = '$water $seed: marsh $share of $want, walk $walk';
        expect(share, inInclusiveRange(want * 0.8, want * 1.2), reason: why);
        expect(walk, greaterThanOrEqualTo(400), reason: why);
      }
    }
  });

  test('a wide river is wide', () {
    for (var seed = 1; seed <= 3; seed++) {
      final land = _land(Preset.jungle, seed);
      bool river(int i) => land.water[i] == Water.river;
      final rivers = [
        for (var i = 0; i < _n * _n; i++)
          if (river(i)) i,
      ];
      // A cell is in a wide river when it is a corner of a two by two
      // block of river: across the flow, the river goes on beside it.
      bool block(int i) =>
          i % _n < _n - 1 &&
          i ~/ _n < _n - 1 &&
          river(i) &&
          river(i + 1) &&
          river(i + _n) &&
          river(i + _n + 1);
      final wide = {
        for (var i = 0; i < _n * _n; i++)
          if (block(i)) ...[i, i + 1, i + _n, i + _n + 1],
      };
      final why = '$seed: ${wide.length} of ${rivers.length}';
      expect(rivers, isNotEmpty, reason: why);
      expect(wide.length, greaterThanOrEqualTo(rivers.length / 2), reason: why);
    }
  });

  test('the delta splits into arms towards the sea', () {
    for (var seed = 1; seed <= 3; seed++) {
      final land = _land(Preset.delta, seed);
      final side = _seaSide(land);
      expect(side, isNot(0), reason: '$seed');
      // The river comes in over the edge across from the sea.
      expect(
        [
          for (var i = 0; i < _n * _n; i++)
            if (land.water[i] == Water.river &&
                -side * _v(i) >= _half.rb - 2 &&
                _sides(i).any((j) => !land.inside[j]))
              i,
        ],
        isNotEmpty,
        reason: '$seed',
      );
      bool edgeSea(int i) =>
          land.water[i] == Water.sea &&
          side * _v(i) > 0 &&
          _u(i).abs() <=
              _half.ra - sideReach(_half.ra, 1, widest: sideFringeWidest);
      final mouths = _pieces(
        (i) => land.water[i] == Water.river && _sides(i).any(edgeSea),
      );
      final silt =
          _count(
            land,
            (i) => land.ground[i] == Ground.silt && _onLand(land, i),
          ) /
          _count(land, (i) => _onLand(land, i));
      final why = '$seed: ${mouths.length} mouths, silt $silt';
      expect(mouths.length, inInclusiveRange(4, 6), reason: why);
      expect(silt, inInclusiveRange(0.08, 0.12), reason: why);
    }
  });

  test('the volcano has hot springs and a crater lake', () {
    for (var seed = 1; seed <= 3; seed++) {
      final land = _land(Preset.volcanicIsland, seed);
      final hot = _count(land, (i) => land.water[i] == Water.hotSpring);
      final top = [
        for (var i = 0; i < _n * _n; i++)
          if (_onLand(land, i)) land.height[i],
      ].reduce((a, b) => a > b ? a : b);
      final summit = [
        for (var i = 0; i < _n * _n; i++)
          if (_onLand(land, i) && land.height[i] == top) i,
      ];
      final lakes = _pieces((i) => land.water[i] == Water.lake);
      final why = '$seed: $hot hot springs, lakes ${lakes.length}';
      expect(hot, inInclusiveRange(2, 3), reason: why);
      expect(lakes, hasLength(1), reason: why);
      // By the summit: every cell of the lake within three steps of it,
      // corners counting.
      for (final i in lakes.single) {
        expect(
          summit.any((s) => (_u(s) - _u(i)).abs() + (_v(s) - _v(i)).abs() <= 6),
          isTrue,
          reason: '$why $i',
        );
      }
      final dry = _land(Preset.volcanicIsland, seed, water: Amount.less);
      expect(dry.water.contains(Water.lake), isFalse, reason: why);
    }
  });

  test('the desert has no oases at less water, one or two at usual, three '
      'at more', () {
    for (var seed = 1; seed <= 3; seed++) {
      for (final water in Amount.values) {
        final land = _land(Preset.desert, seed, water: water);
        final oases = _pieces((i) => land.water[i] == Water.lake);
        final springs = _count(land, (i) => land.water[i] == Water.spring);
        final why =
            '$water $seed: oases ${oases.map((o) => o.length).toList()}, '
            '$springs springs';
        expect(land.water.contains(Water.river), isFalse, reason: why);
        switch (water) {
          case Amount.less:
            expect(oases, isEmpty, reason: why);
          case Amount.usual:
            expect(oases.length, inInclusiveRange(1, 2), reason: why);
            expect(springs, 1, reason: why);
          case Amount.more:
            expect(oases, hasLength(3), reason: why);
            expect(springs, 3, reason: why);
        }
        for (final oasis in oases) {
          expect(oasis.length, inInclusiveRange(4, 12), reason: why);
        }
      }
    }
  });

  test('the rivers of a land by the sea run into it', () {
    // «2 медленные реки к морю»: every piece of river reaches the sea, on
    // its own or through the lakes and rivers it runs into. The delta's
    // arms run there too.
    for (final preset in [Preset.tundra, Preset.drySubtropics, Preset.delta]) {
      for (final water in Amount.values) {
        final spec = presetSpecs[preset]!.water.of(water);
        if (!spec.seaEdge || spec.rivers.high == 0) continue;
        for (var seed = 1; seed <= 10; seed++) {
          final land = _land(preset, seed, water: water);
          bool flowing(int i) =>
              land.water[i] == Water.river || land.water[i] == Water.lake;
          final toSea = List.filled(_n * _n, false);
          for (final piece in _pieces(flowing)) {
            final reaches = piece.any(
              (i) => _sides(i).any((j) => land.water[j] == Water.sea),
            );
            for (final i in piece) {
              toSea[i] = reaches;
            }
          }
          final rivers = _pieces((i) => land.water[i] == Water.river);
          final why = '$preset $water $seed';
          expect(rivers, isNotEmpty, reason: why);
          expect(
            [
              for (final r in rivers)
                if (!toSea[r.first]) r.length,
            ],
            isEmpty,
            reason: '$why: pieces of river off the sea',
          );
        }
      }
    }
  });

  test('the rivers of a land by the sea spring far from it', () {
    // They run to the sea from far off, not first away from it and then
    // back around. Their sources lie at the foot of the mountains, which
    // may stand anywhere, so far is a quarter of the way across: rivers
    // sprung far from every edge alike came as close as a twelfth.
    for (final preset in [Preset.tundra, Preset.drySubtropics]) {
      for (final water in Amount.values) {
        final spec = presetSpecs[preset]!.water.of(water);
        if (!spec.seaEdge || spec.rivers.high == 0) continue;
        for (var seed = 1; seed <= 10; seed++) {
          final land = _land(preset, seed, water: water);
          final fromSea = List.filled(_n * _n, -1);
          final queue = [
            for (var i = 0; i < _n * _n; i++)
              if (land.water[i] == Water.sea) i,
          ];
          for (final i in queue) {
            fromSea[i] = 0;
          }
          for (var k = 0; k < queue.length; k++) {
            for (final j in _sides(queue[k])) {
              if (fromSea[j] >= 0 || !land.inside[j]) continue;
              fromSea[j] = fromSea[queue[k]] + 1;
              queue.add(j);
            }
          }
          final farthest = fromSea.reduce((a, b) => a > b ? a : b);
          final why = '$preset $water $seed';
          // A river and the lakes it runs through are one water.
          for (final water in _pieces(
            (i) => land.water[i] == Water.river || land.water[i] == Water.lake,
          )) {
            if (!water.any((i) => land.water[i] == Water.river)) continue;
            final source = [
              for (final i in water)
                if (land.water[i] == Water.river) fromSea[i],
            ].reduce((a, b) => a > b ? a : b);
            expect(source, greaterThanOrEqualTo(farthest / 4), reason: why);
          }
        }
      }
    }
  });

  test('the sea lies along one edge where the preset says', () {
    for (final preset in [Preset.tundra, Preset.drySubtropics, Preset.delta]) {
      for (var seed = 1; seed <= 3; seed++) {
        expect(
          _seaSide(_land(preset, seed)),
          isNot(0),
          reason: '$preset $seed',
        );
      }
    }
    // The tundra with less water has no sea along an edge.
    for (var seed = 1; seed <= 3; seed++) {
      final land = _land(Preset.tundra, seed, water: Amount.less);
      expect(_seaAlong(land, -1), lessThan(0.5), reason: '$seed');
      expect(_seaAlong(land, 1), lessThan(0.5), reason: '$seed');
    }
  });
}
