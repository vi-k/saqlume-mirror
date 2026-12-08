import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/land_generator.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _new = WorldLand.newSize;

StartConditions _start(Preset preset, {Amount mountains = Amount.usual}) =>
    StartConditions(
      preset: preset,
      mountains: mountains,
      ores: StartConditions.of(preset).ores,
    );

WorldLand _land(
  StartConditions c,
  int seed, {
  int size = _new,
  double? shape,
}) => generateLand(
  c,
  WorldRandom(seed),
  size: size,
  aspect: shape ?? WorldLand.defaultAspect,
);

Iterable<int> _sides(int i, int n) sync* {
  final x = i % n;
  final y = i ~/ n;
  if (x > 0) yield i - 1;
  if (x < n - 1) yield i + 1;
  if (y > 0) yield i - n;
  if (y < n - 1) yield i + n;
}

bool _beside(WorldLand l, int i, bool Function(int) test) =>
    _sides(i, l.size).any(test);

/// Sizes of the lake piece each lake cell belongs to.
Map<int, int> _lakePieces(WorldLand l) {
  final piece = <int, int>{};
  for (var s = 0; s < l.size * l.size; s++) {
    if (l.water[s] != Water.lake || piece.containsKey(s)) continue;
    final cells = [s];
    final seen = {s};
    for (var k = 0; k < cells.length; k++) {
      for (final j in _sides(cells[k], l.size)) {
        if (l.water[j] == Water.lake && seen.add(j)) cells.add(j);
      }
    }
    for (final c in cells) {
      piece[c] = cells.length;
    }
  }
  return piece;
}

/// The pieces of the cells [inPiece] picks, joined side to side.
List<List<int>> _pieces(WorldLand l, bool Function(int) inPiece) {
  final seen = <int>{};
  final pieces = <List<int>>[];
  for (var s = 0; s < l.size * l.size; s++) {
    if (!inPiece(s) || !seen.add(s)) continue;
    final piece = [s];
    for (var k = 0; k < piece.length; k++) {
      for (final j in _sides(piece[k], l.size)) {
        if (inPiece(j) && seen.add(j)) piece.add(j);
      }
    }
    pieces.add(piece);
  }
  return pieces;
}

/// The largest lake piece that counts as small: 60 cells on a 104 map.
int _smallLake(WorldLand l) => (60 * l.size * l.size / (_new * _new)).round();

Iterable<(int, Deposit)> _deposits(WorldLand l) sync* {
  for (var i = 0; i < l.deposit.length; i++) {
    final d = l.deposit[i];
    if (d != null) yield (i, d);
  }
}

bool _stone(WorldLand l, int i) =>
    l.ground[i] == Ground.rock || l.ground[i] == Ground.mountain;

bool _dry(WorldLand l, int i) =>
    l.inside[i] &&
    l.water[i] == Water.none &&
    l.ground[i] != Ground.mountain &&
    l.ground[i] != Ground.earthHill;

void main() {
  test('each deposit lies where its kind belongs', () {
    for (final preset in Preset.values) {
      for (var seed = 1; seed <= 3; seed++) {
        final l = _land(_start(preset, mountains: Amount.more), seed);
        final pieces = _lakePieces(l);
        final small = _smallLake(l);
        bool smallLake(int j) =>
            l.water[j] == Water.lake && pieces[j]! <= small;
        bool river(int j) =>
            l.water[j] == Water.river || l.water[j] == Water.stream;
        final why = '$preset $seed';
        for (final (i, d) in _deposits(l)) {
          final ok = switch (d.kind) {
            DepositKind.vein => _stone(l, i),
            DepositKind.outcrop =>
              _stone(l, i) ||
                  _beside(l, i, (j) => l.ground[j] == Ground.mountain),
            DepositKind.bog =>
              l.water[i] == Water.marsh ||
                  (_dry(l, i) && _beside(l, i, smallLake)),
            DepositKind.placer =>
              river(i) || (_dry(l, i) && _beside(l, i, river)),
            DepositKind.ironSand =>
              l.ground[i] == Ground.sand &&
                  _beside(l, i, (j) => l.water[j] == Water.sea),
            DepositKind.laterite => l.ground[i] == Ground.meadow && _dry(l, i),
            DepositKind.meteorite => _dry(l, i),
            DepositKind.pan =>
              _beside(
                    l,
                    i,
                    (j) => l.water[j] == Water.lake || l.water[j] == Water.sea,
                  ) ||
                  (preset == Preset.desert && l.ground[i] == Ground.sand),
          };
          expect(ok, isTrue, reason: '$why ${d.ore} ${d.kind} at $i');
        }
      }
    }
  });

  test('salt lies by a lake only where the lakes are salt', () {
    for (final preset in Preset.values) {
      final spec = presetSpecs[preset]!;
      if (!spec.deposits.any((d) => d.kind == DepositKind.pan)) continue;
      for (final water in Amount.values) {
        final salt = spec.water.of(water).saltLakes;
        for (var seed = 1; seed <= 3; seed++) {
          final l = _land(
            StartConditions(
              preset: preset,
              water: water,
              ores: StartConditions.of(preset).ores,
            ),
            seed,
          );
          for (final (i, d) in _deposits(l)) {
            if (d.kind != DepositKind.pan) continue;
            final ok =
                _beside(l, i, (j) => l.water[j] == Water.sea) ||
                (preset == Preset.desert && l.ground[i] == Ground.sand) ||
                (salt && _beside(l, i, (j) => l.water[j] == Water.lake));
            expect(ok, isTrue, reason: '$preset $water $seed pan at $i');
          }
        }
      }
    }
  });

  test('no island of the archipelago holds every metal', () {
    // «У каждого острова своё — медь, олово, железо и серебро разложены
    // так, что ни на одном нет всего»; each of them still lies somewhere.
    const metals = {Ore.copper, Ore.tin, Ore.iron, Ore.silver};
    for (final (size, waters, seeds) in [
      (_new, Amount.values, 10),
      (52, [Amount.usual], 1),
    ]) {
      for (final water in waters) {
        for (var seed = 1; seed <= seeds; seed++) {
          final l = _land(
            StartConditions(
              preset: Preset.archipelago,
              water: water,
              ores: StartConditions.of(Preset.archipelago).ores,
            ),
            seed,
            size: size,
          );
          final why = '$size $water $seed';
          final islands = _pieces(
            l,
            (i) => l.inside[i] && l.water[i] != Water.sea,
          );
          expect(islands.length, greaterThan(1), reason: why);
          for (final island in islands) {
            final held = {
              for (final i in island)
                if (metals.contains(l.deposit[i]?.ore)) l.deposit[i]!.ore,
            };
            expect(
              held.containsAll(metals),
              isFalse,
              reason: '$why: an island of ${island.length} cells holds $held',
            );
          }
          expect(
            {for (final (_, d) in _deposits(l)) d.ore}.containsAll(metals),
            isTrue,
            reason: '$why: every metal lies somewhere',
          );
        }
      }
    }
  });

  test('abundance sets the count', () {
    for (final preset in Preset.values) {
      final spec = presetSpecs[preset]!;
      for (final mountains in [Amount.usual, Amount.more]) {
        for (var seed = 1; seed <= 3; seed++) {
          final l = _land(_start(preset, mountains: mountains), seed);
          for (final d in spec.deposits) {
            if (d.withMountainsOnly && mountains != Amount.more) continue;
            final n = [
              for (final (_, x) in _deposits(l))
                if (x.ore == d.ore && x.kind == d.kind) x,
            ].length;
            final span = d.kind == DepositKind.meteorite
                ? const Span(1, 2)
                : d.much.count;
            expect(
              n,
              inInclusiveRange(span.low, span.high),
              reason: '$preset $mountains $seed ${d.ore} ${d.kind} got $n',
            );
          }
        }
      }
    }
  });

  test('counts scale with the map and nothing throws', () {
    for (final preset in Preset.values) {
      final c = _start(preset, mountains: Amount.more);
      for (final (size, shape) in [(52, 1.6), (104, 0.6), (156, 1.6)]) {
        final l = _land(c, 1, size: size, shape: shape);
        final total = _deposits(l).length;
        expect(total, greaterThan(0), reason: '$preset $size $shape');
        final cells = _deposits(l).map((e) => e.$1).toSet();
        expect(cells.length, total);
      }
    }
  });

  test('no chosen ore, no deposit', () {
    for (final preset in Preset.values) {
      final c = StartConditions(preset: preset, ores: const {});
      final l = _land(c, 1);
      expect(_deposits(l), isEmpty, reason: '$preset');
    }
  });

  test('the delta has ore only with more mountains', () {
    final spec = presetSpecs[Preset.delta]!;
    final gated = {
      for (final d in spec.deposits)
        if (d.withMountainsOnly) (d.ore, d.kind),
    };
    expect(gated, isNotEmpty);
    for (final m in Amount.values) {
      final l = _land(_start(Preset.delta, mountains: m), 1);
      final laid = {for (final (_, d) in _deposits(l)) (d.ore, d.kind)};
      for (final g in gated) {
        expect(laid.contains(g), m == Amount.more, reason: '$m $g');
      }
    }
  });
}
