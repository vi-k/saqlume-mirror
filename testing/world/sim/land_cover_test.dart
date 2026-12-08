import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/land_generator.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _new = WorldLand.newSize;

/// The conditions of [preset] with every ore it has, at the given steps.
StartConditions _start(
  Preset preset, {
  Amount water = Amount.usual,
  Amount forest = Amount.usual,
  Amount mountains = Amount.usual,
}) => StartConditions(
  preset: preset,
  water: water,
  forest: forest,
  mountains: mountains,
  ores: StartConditions.of(preset).ores,
);

WorldLand _land(StartConditions c, int seed, {int size = _new}) =>
    generateLand(c, WorldRandom(seed), size: size);

/// Every cell of [land].
Iterable<int> _cells(WorldLand land) =>
    Iterable.generate(land.size * land.size);

Iterable<int> _neighbours(int i, int n) sync* {
  final x = i % n;
  final y = i ~/ n;
  if (x > 0) yield i - 1;
  if (x < n - 1) yield i + 1;
  if (y > 0) yield i - n;
  if (y < n - 1) yield i + n;
}

/// Steps from every cell to the nearest cell under any water, side to side.
List<int> _stepsFromWater(WorldLand land) {
  final n = land.size;
  final steps = List.filled(n * n, -1);
  final queue = <int>[];
  for (final i in _cells(land)) {
    if (land.inside[i] && land.water[i] != Water.none) {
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

/// Land: inside and under no water. The shares of rock, sand and ash are
/// of it.
bool _dry(WorldLand land, int i) =>
    land.inside[i] && land.water[i] == Water.none;

/// The cells of the preset's forest: those whose tree is of its mix.
List<int> _forest(WorldLand land, Map<Tree, int> mix) => [
  for (final i in _cells(land))
    if (mix.containsKey(land.tree[i])) i,
];

/// The forest's share of the land without mountains, a marsh counted as
/// land: the design's «лесистость».
double _forestShare(WorldLand land, Map<Tree, int> mix) =>
    _forest(land, mix).length / _cells(land).where(land.walkable).length;

/// Whether cell [i] carries berries: fruit that no tree of its own bears.
bool _berries(WorldLand land, int i) {
  final kind = land.tree[i]?.kind;
  return land.fruit[i] > 0 && kind != TreeKind.fruit && kind != TreeKind.shrub;
}

double _mean(Iterable<double> values) =>
    values.reduce((a, b) => a + b) / values.length;

void main() {
  test('solid forest is solid', () {
    for (final (preset, forest) in [
      (Preset.taiga, Amount.more),
      (Preset.jungle, Amount.usual),
    ]) {
      final mix = presetSpecs[preset]!.treesOf(forest);
      for (var seed = 1; seed <= 3; seed++) {
        final land = _land(_start(preset, forest: forest), seed);
        expect(
          _forestShare(land, mix),
          greaterThanOrEqualTo(0.9),
          reason: '$preset $forest $seed',
        );
      }
    }
  });

  test("trees grow in the preset's mix", () {
    for (final preset in Preset.values) {
      final spec = presetSpecs[preset]!;
      for (final forest in Amount.values) {
        if (spec.forest.of(forest) == 0) continue;
        final mix = spec.treesOf(forest);
        final shares = {for (final t in mix.keys) t: <double>[]};
        for (var seed = 1; seed <= 3; seed++) {
          final land = _land(_start(preset, forest: forest), seed);
          final trees = [for (final i in _forest(land, mix)) land.tree[i]!];
          expect(trees, isNotEmpty, reason: '$preset $forest $seed');
          for (final t in mix.keys) {
            shares[t]!.add(trees.where((x) => x == t).length / trees.length);
          }
        }
        for (final MapEntry(key: t, value: percent) in mix.entries) {
          expect(
            _mean(shares[t]!),
            closeTo(percent / 100, 0.08),
            reason: '$preset $forest $t ${shares[t]}',
          );
        }
      }
    }
  });

  test('species stand in patches, not scattered like salt', () {
    for (final preset in [
      Preset.taiga,
      Preset.jungle,
      Preset.midlands,
      Preset.broadleaf,
      Preset.lakeland,
      Preset.archipelago,
    ]) {
      final mix = presetSpecs[preset]!.trees;
      for (var seed = 1; seed <= 3; seed++) {
        final land = _land(StartConditions.of(preset), seed);
        var pairs = 0;
        var same = 0;
        for (final i in _forest(land, mix)) {
          for (final j in _neighbours(i, land.size)) {
            if (j < i || !mix.containsKey(land.tree[j])) continue;
            pairs++;
            if (land.tree[j] == land.tree[i]) same++;
          }
        }
        expect(same / pairs, greaterThan(0.6), reason: '$preset $seed');
      }
    }
  });

  test('spruce and fir stand highest', () {
    for (final preset in [Preset.taiga, Preset.highlands, Preset.midlands]) {
      final mix = presetSpecs[preset]!.trees;
      bool high(Tree? t) => t == Tree.spruce || t == Tree.fir;
      for (var seed = 1; seed <= 3; seed++) {
        final land = _land(StartConditions.of(preset), seed);
        final forest = _forest(land, mix);
        double height(bool Function(int) pick) =>
            _mean([for (final i in forest.where(pick)) land.height[i] * 1.0]);
        expect(
          height((i) => high(land.tree[i])),
          greaterThan(height((i) => !high(land.tree[i]))),
          reason: '$preset $seed',
        );
      }
    }
  });

  test('the spruce of the midlands stands above step 3 first', () {
    final mix = presetSpecs[Preset.midlands]!.trees;
    bool high(Tree? t) => t == Tree.spruce || t == Tree.fir;
    for (var seed = 1; seed <= 3; seed++) {
      final land = _land(StartConditions.of(Preset.midlands), seed);
      final forest = _forest(land, mix);
      final above = forest.where((i) => land.height[i] >= 3).length;
      final quota = forest.where((i) => high(land.tree[i])).length;
      final standing = forest
          .where((i) => land.height[i] >= 3 && high(land.tree[i]))
          .length;
      expect(
        standing,
        greaterThanOrEqualTo(0.9 * (above < quota ? above : quota)),
        reason: 'seed $seed: $standing of $quota above, forest $above',
      );
    }
  });

  test('the least forest keeps the scrub, the reeds and the berries', () {
    for (final preset in [Preset.desert, Preset.steppe, Preset.tundra]) {
      final spec = presetSpecs[preset]!;
      expect(spec.forest.less, 0, reason: '$preset');
      final mix = spec.treesOf(Amount.less);
      final scrub = <double>[], berries = <double>[];
      for (var seed = 1; seed <= 3; seed++) {
        final land = _land(_start(preset, forest: Amount.less), seed);
        expect(_forest(land, mix), isEmpty, reason: '$preset $seed');
        final dry = _cells(land).where((i) => _dry(land, i)).length;
        scrub.add(
          _cells(land).where((i) => land.tree[i] == Tree.shrub).length / dry,
        );
        berries.add(_cells(land).where((i) => _berries(land, i)).length / dry);
      }
      expect(
        _mean(scrub),
        inInclusiveRange(spec.shrubLand * 0.8, spec.shrubLand * 1.2),
        reason: '$preset scrub $scrub',
      );
      if (spec.berriesOnLand) {
        expect(
          _mean(berries),
          inInclusiveRange(spec.berries * 0.8, spec.berries * 1.2),
          reason: '$preset berries $berries',
        );
      }
    }
  });

  test('water trees stand by the water', () {
    const waterTrees = {
      Tree.willow,
      Tree.coconutPalm,
      Tree.mangrove,
      Tree.reed,
    };
    for (final preset in Preset.values) {
      for (final forest in Amount.values) {
        for (final (size, seeds) in [
          (_new, [1, 2, 3]),
          (WorldLand.baseSize, [1]),
        ]) {
          // Two cells of the v4 sketch's map.
          final reach = 2 * size ~/ WorldLand.baseSize;
          for (final seed in seeds) {
            final land = _land(
              _start(preset, forest: forest),
              seed,
              size: size,
            );
            final fromWater = _stepsFromWater(land);
            for (final i in _cells(land)) {
              if (!waterTrees.contains(land.tree[i])) continue;
              expect(
                fromWater[i],
                inInclusiveRange(0, reach),
                reason: '$preset $forest $size $seed $i ${land.tree[i]}',
              );
            }
          }
        }
      }
    }
  });

  test('no trees above the tree line', () {
    for (final preset in [Preset.highlands, Preset.volcanicIsland]) {
      final below = presetSpecs[preset]!.treesBelow!;
      for (final forest in Amount.values) {
        for (final mountains in Amount.values) {
          for (var seed = 1; seed <= 3; seed++) {
            final land = _land(
              _start(preset, forest: forest, mountains: mountains),
              seed,
            );
            for (final i in _cells(land)) {
              if (land.tree[i] == null) continue;
              expect(
                land.height[i],
                lessThan(below),
                reason: '$preset $forest $mountains $seed $i',
              );
            }
          }
        }
      }
    }
  });

  test('nothing grows on the snow', () {
    for (final preset in Preset.values) {
      for (var seed = 1; seed <= 3; seed++) {
        final land = _land(_start(preset, forest: Amount.more), seed);
        for (final i in _cells(land)) {
          if (!land.snow[i]) continue;
          final why = '$preset $seed $i';
          expect(land.tree[i], isNull, reason: why);
          expect(land.fruit[i], 0, reason: why);
        }
      }
    }
  });

  test('berries cover their share', () {
    for (final preset in Preset.values) {
      final spec = presetSpecs[preset]!;
      if (spec.berries == 0) continue;
      final shares = <double>[];
      for (var seed = 1; seed <= 3; seed++) {
        final land = _land(StartConditions.of(preset), seed);
        final berries = _cells(land).where((i) => _berries(land, i)).length;
        final of = spec.berriesOnLand
            ? _cells(land).where((i) => _dry(land, i)).length
            : _forest(land, spec.trees).length;
        shares.add(berries / of);
      }
      expect(
        _mean(shares),
        inInclusiveRange(spec.berries * 0.8, spec.berries * 1.2),
        reason: '$preset $shares',
      );
    }
  });

  test('rock, sand and ash take their share', () {
    for (final preset in Preset.values) {
      final spec = presetSpecs[preset]!;
      for (final mountains in [Amount.usual, Amount.more]) {
        if (mountains == Amount.more && spec.moreRock == null) continue;
        final want = {
          Ground.rock: spec.rockOf(mountains),
          Ground.sand: spec.sand,
          Ground.ash: spec.ash,
        };
        final shares = {for (final g in want.keys) g: <double>[]};
        for (var seed = 1; seed <= 3; seed++) {
          final land = _land(_start(preset, mountains: mountains), seed);
          final dry = _cells(land).where((i) => _dry(land, i)).toList();
          // The shares are of all the land, the marshes with it.
          final all = _cells(land)
              .where((i) => _dry(land, i) || land.water[i] == Water.marsh)
              .length;
          for (final g in want.keys) {
            final count = dry.where((i) => land.ground[i] == g).length;
            shares[g]!.add(count / all);
          }
        }
        for (final MapEntry(key: g, value: share) in want.entries) {
          expect(
            _mean(shares[g]!),
            inInclusiveRange(share * 0.8, share * 1.2),
            reason: '$preset $mountains $g ${shares[g]}',
          );
        }
      }
    }
  });

  test('the forest setting changes the mix where the design says so', () {
    bool has(WorldLand land, Tree t) => land.tree.contains(t);
    for (var seed = 1; seed <= 3; seed++) {
      expect(has(_land(_start(Preset.tundra), seed), Tree.larch), isFalse);
      expect(
        has(
          _land(_start(Preset.tundra, forest: Amount.more), seed),
          Tree.larch,
        ),
        isTrue,
        reason: '$seed',
      );
      expect(
        has(
          _land(_start(Preset.delta, forest: Amount.less), seed),
          Tree.datePalm,
        ),
        isFalse,
        reason: '$seed',
      );
    }
  });

  test('the marsh stands trees on its hummocks and grass on its wet', () {
    for (var seed = 1; seed <= 3; seed++) {
      final land = _land(StartConditions.of(Preset.marsh), seed);
      final marsh = [
        for (final i in _cells(land))
          if (land.inside[i] && land.water[i] == Water.marsh) i,
      ];
      expect(marsh, isNotEmpty);
      expect(marsh.every(land.walkable), isTrue);
      expect(marsh.where((i) => land.tree[i] != null), isNotEmpty);
      expect(marsh.every((i) => land.grassMax[i] > 0), isTrue);
    }
  });

  test('wood and fruit follow the kind of tree', () {
    for (final preset in Preset.values) {
      final land = _land(StartConditions.of(preset), 1);
      for (final i in _cells(land)) {
        final timber = land.timber[i];
        final fruit = land.fruit[i];
        final why = '$preset $i ${land.tree[i]}';
        final berries = _berries(land, i);
        if (berries) expect(fruit, inInclusiveRange(3, 6), reason: why);
        switch (land.tree[i]?.kind) {
          case null:
            expect(timber, 0, reason: why);
            if (!berries) expect(fruit, 0, reason: why);
          case TreeKind.building:
            expect(timber, inInclusiveRange(6, 12), reason: why);
          case TreeKind.fruit:
            expect(timber, inInclusiveRange(2, 4), reason: why);
            expect(fruit, inInclusiveRange(3, 6), reason: why);
          case TreeKind.shrub:
            expect(timber, 0, reason: why);
            expect(fruit, inInclusiveRange(3, 6), reason: why);
          case TreeKind.reed || TreeKind.fuel:
            expect(timber, inInclusiveRange(1, 2), reason: why);
        }
      }
    }
  });

  test('the forest setting leaves the relief, the water and the ground', () {
    for (final preset in Preset.values) {
      final usual = _land(_start(preset), 2);
      for (final forest in [Amount.less, Amount.more]) {
        final other = _land(_start(preset, forest: forest), 2);
        final why = '$preset $forest';
        expect(other.height, usual.height, reason: why);
        expect(other.water, usual.water, reason: why);
        expect(other.ground, usual.ground, reason: why);
      }
    }
  });
}
