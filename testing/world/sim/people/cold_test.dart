import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

const _size = 8;

/// A meadow [_size] across, each cell at the height [heights] gives it
/// (1 by default), with [water] laid on it by cell.
WorldLand _land({
  Map<int, int> heights = const {},
  Map<int, Water> water = const {},
}) {
  const n = _size * _size;
  return WorldLand(
    size: _size,
    inside: List.filled(n, true),
    height: [for (var i = 0; i < n; i++) heights[i] ?? 1],
    ground: List.filled(n, Ground.meadow),
    water: [for (var i = 0; i < n; i++) water[i] ?? Water.none],
    snow: List.filled(n, false),
    timber: List.filled(n, 0),
    fruit: List.filled(n, 0),
    grassMax: List.filled(n, 1),
    tree: List.filled(n, null),
    deposit: List.filled(n, null),
    riseOrder: const [],
    waterOrder: const [],
    greenStart: List.filled(n, 0),
  );
}

void main() {
  test('each preset has the cold of the design', () {
    const want = {
      Preset.tundra: 1.0,
      Preset.taiga: 0.8,
      Preset.highlands: 0.5,
      Preset.broadleaf: 0.4,
      Preset.lakeland: 0.4,
      Preset.marsh: 0.4,
      Preset.midlands: 0.4,
      Preset.steppe: 0.3,
      Preset.desert: 0.1,
      Preset.drySubtropics: 0.1,
      Preset.delta: 0.1,
      Preset.archipelago: 0.1,
      Preset.volcanicIsland: 0.1,
      Preset.savanna: 0.05,
      Preset.jungle: 0.0,
    };
    expect(want.keys.toSet(), Preset.values.toSet());
    for (final MapEntry(key: p, value: c) in want.entries) {
      expect(p.cold, c, reason: p.name);
    }
  });

  test('a cell is as cold as its preset and its height, water not', () {
    final land = _land(heights: {1: 0, 2: 3, 3: 7}, water: {4: Water.lake});
    final m = PeopleMap(land, NatureMap(land), presetCold: 0.4);
    expect(m.cold[1], 0.4);
    expect(m.cold[2], closeTo(0.4 + 3 * PeopleMap.coldPerHeight, 1e-12));
    expect(m.cold[3], closeTo(0.7, 1e-12));
    expect(m.cold[4], 0);
    expect(PeopleMap(land, NatureMap(land)).cold[1], 0);

    final top = PeopleMap(land, NatureMap(land), presetCold: 1);
    expect(top.cold[3], 1.0);
    expect(top.cold[0], 1.0);
  });

  test('the people of a taiga world read the taiga cold', () {
    final w = World.create(
      StartConditions.of(Preset.taiga),
      1,
      size: WorldLand.baseSize,
    );
    final m = w.people.mapOf(w);
    final land = w.land;
    var lands = 0;
    for (var i = 0; i < land.size * land.size; i++) {
      if (!land.inside[i] || land.water[i] != Water.none) continue;
      lands++;
      expect(
        m.cold[i],
        closeTo(
          math.min(1, 0.8 + land.height[i] * PeopleMap.coldPerHeight),
          1e-12,
        ),
      );
    }
    expect(lands, greaterThan(0));
  });

  test('land the volcano changes before the people come keeps its cold', () {
    final w = World.create(
      StartConditions.of(Preset.taiga),
      1,
      size: WorldLand.baseSize,
    );
    while (w.phase != WorldPhase.life) {
      w.step();
    }
    expect(w.people.tribes, isEmpty);
    w.nature.volcano.landChanged(w.land.changed());
    for (var k = 0; k < Nature.ticksPerStep; k++) {
      w.step();
    }
    expect(w.nature.volcano.takeLand(), isNull, reason: 'the land is taken');
    final m = w.people.mapOf(w);
    final land = w.land;
    var lands = 0;
    for (var i = 0; i < land.size * land.size; i++) {
      if (!land.inside[i] || land.water[i] != Water.none) continue;
      lands++;
      expect(
        m.cold[i],
        closeTo(
          math.min(1, 0.8 + land.height[i] * PeopleMap.coldPerHeight),
          1e-12,
        ),
        reason: 'cell $i',
      );
    }
    expect(lands, greaterThan(0));
  });
}
