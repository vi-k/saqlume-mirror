import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';

StartConditions _roundTrip(StartConditions c) => StartConditions.fromJson(
  jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>,
);

void main() {
  test('start conditions survive JSON', () {
    for (final preset in Preset.values) {
      final all = StartConditions.of(preset);
      expect(_roundTrip(all), all, reason: '$preset');
      for (final a in Amount.values) {
        final c = StartConditions(
          preset: preset,
          water: a,
          forest: Amount.values[(a.index + 1) % 3],
          mountains: Amount.values[(a.index + 2) % 3],
          ores: {all.ores.first},
          fire: a != Amount.more,
        );
        expect(_roundTrip(c), c, reason: '$preset $a');
        expect(c.toJson()['preset'], preset.name);
      }
    }
  });

  test('a preset starts with every ore it has, usual settings and fire', () {
    for (final preset in Preset.values) {
      final c = StartConditions.of(preset);
      expect(c.ores, {for (final d in c.spec.deposits) d.ore});
      expect(c.water, Amount.usual);
      expect(c.forest, Amount.usual);
      expect(c.mountains, Amount.usual);
      expect(c.fire, isTrue);
      expect(c.spec, same(presetSpecs[preset]));
    }
  });

  test('the ores of a preset and of a file cannot be changed', () {
    // The conditions are a key of equality: ores changed after the fact
    // would change their hash under a map that holds them.
    final c = StartConditions.of(Preset.taiga);
    expect(() => c.ores.add(Ore.gold), throwsUnsupportedError);
    expect(() => _roundTrip(c).ores.clear(), throwsUnsupportedError);
  });

  test('a world from before the presets is refused', () {
    final old = {
      'climate': 'temperate',
      'water': 'rivers',
      'trees': 'medium',
      'ores': ['copper', 'tin', 'iron'],
      'stone': true,
      'fire': true,
    };
    expect(() => StartConditions.fromJson(old), throwsA(anything));
    final json = StartConditions.of(Preset.taiga).toJson()..remove('preset');
    expect(() => StartConditions.fromJson(json), throwsA(anything));
  });

  test('the volcano always has fire', () {
    final volcano = StartConditions.of(Preset.volcanicIsland);
    expect(volcano.hasFire, isTrue);
    expect(
      StartConditions(
        preset: Preset.volcanicIsland,
        ores: volcano.ores,
        fire: false,
      ).hasFire,
      isTrue,
    );
    final forest = StartConditions.of(Preset.broadleaf);
    expect(forest.hasFire, isTrue);
    expect(
      StartConditions(
        preset: Preset.broadleaf,
        ores: forest.ores,
        fire: false,
      ).hasFire,
      isFalse,
    );
  });
}
