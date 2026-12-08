import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';

void main() {
  test('every preset has a spec', () {
    expect(presetSpecs.keys.toSet(), Preset.values.toSet());
  });

  test('tree mixes add up to a hundred', () {
    for (final s in presetSpecs.values) {
      for (final a in Amount.values) {
        expect(s.treesOf(a).values.fold(0, (a, b) => a + b), 100);
        expect(s.treesOf(a).keys, containsAll(s.waterside));
      }
    }
  });

  test('settings move a preset within its bounds', () {
    for (final s in presetSpecs.values) {
      expect(s.forest.less, lessThanOrEqualTo(s.forest.usual));
      expect(s.forest.usual, lessThanOrEqualTo(s.forest.more));
      expect(s.mountains.less, lessThanOrEqualTo(s.mountains.usual));
      expect(s.mountains.usual, lessThanOrEqualTo(s.mountains.more));
      expect(s.maxHeight.more, inInclusiveRange(0, 7));
      expect(s.snowFrom, inInclusiveRange(0, 8));
    }
  });

  test('the taiga is spruce, pine, larch and birch', () {
    expect(presetSpecs[Preset.taiga]!.trees, {
      Tree.spruce: 45,
      Tree.pine: 30,
      Tree.larch: 15,
      Tree.birch: 10,
    });
    expect(presetSpecs[Preset.taiga]!.forest.usual, 0.9);
  });

  test('the delta has no ore unless its mountains are more', () {
    expect(
      presetSpecs[Preset.delta]!.deposits.where(
        (d) => !d.withMountainsOnly && d.ore != Ore.salt,
      ),
      isEmpty,
    );
  });

  test('the tree catalogue has twenty-nine kinds', () {
    expect(Tree.values, hasLength(29));
    expect(Tree.shrub.kind, TreeKind.shrub);
    expect(Tree.shrub.growYears, 3);
    expect(Tree.oak.growYears, 60);
  });

  test('ore order keeps the old three first', () {
    expect(Ore.values.take(3), [Ore.copper, Ore.tin, Ore.iron]);
    expect(Ore.values, hasLength(9));
  });

  test('abundance counts follow the plan', () {
    expect(Abundance.rare.count.low, 1);
    expect(Abundance.rare.count.high, 3);
    expect(Abundance.medium.count.low, 4);
    expect(Abundance.many.count.high, 14);
  });

  test('levels pick by amount', () {
    const l = Levels<int>(1, 2, 3);
    expect([for (final a in Amount.values) l.of(a)], [1, 2, 3]);
  });

  test('spec numbers from the design', () {
    final lake = presetSpecs[Preset.lakeland]!;
    expect(lake.water.usual.lakeShare, 0.30);
    expect(lake.water.usual.lakes.low, 25);
    final high = presetSpecs[Preset.highlands]!;
    expect(high.mountains.usual, 0.45);
    expect(high.treesBelow, 3);
    expect(presetSpecs[Preset.tundra]!.snowFrom, 3);
    expect(presetSpecs[Preset.steppe]!.snowFrom, 8);
    expect(presetSpecs[Preset.volcanicIsland]!.alwaysFire, isTrue);
    expect(presetSpecs[Preset.delta]!.water.usual.riverWidth, 3);
    expect(presetSpecs[Preset.jungle]!.water.usual.riverWidth, 2);
  });

  test('a setting changes only its own level', () {
    final w = presetSpecs[Preset.taiga]!.water;
    expect(w.less.rivers.high, lessThan(w.more.rivers.low));
  });
}
