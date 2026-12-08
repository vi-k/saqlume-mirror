import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

WorldLand _land() =>
    World.create(StartConditions.of(Preset.volcanicIsland), 3, size: 52).land;

void main() {
  test('a changed land is the old one but the cells named', () {
    final land = _land();
    final i = land.waterOrder.first;
    final j = land.riseOrder.firstWhere((c) => land.water[c] == Water.none);
    final next = land.changed(
      water: {i: Water.none},
      ground: {i: Ground.ash, j: Ground.rock},
    );
    expect(next.water[i], Water.none);
    expect(next.ground[i], Ground.ash);
    expect(next.ground[j], Ground.rock);
    for (var c = 0; c < land.size * land.size; c++) {
      if (c != i) expect(next.water[c], land.water[c]);
      if (c != i && c != j) expect(next.ground[c], land.ground[c]);
    }
    expect(next.inside, land.inside);
    expect(next.height, land.height);
    expect(next.snow, land.snow);
    expect(next.timber, land.timber);
    expect(next.fruit, land.fruit);
    expect(next.grassMax, land.grassMax);
    expect(next.tree, land.tree);
    expect(next.deposit, land.deposit);
    expect(next.greenStart, land.greenStart);
    expect(next.aspect, land.aspect);
    expect(next.size, land.size);
    expect(land.water[i], isNot(Water.none));
    expect(() => next.water.add(Water.none), throwsUnsupportedError);
    expect(() => next.waterOrder.add(1), throwsUnsupportedError);
    expect(() => next.riseOrder.add(1), throwsUnsupportedError);
  });

  test('water gone leaves the water order, water come joins it', () {
    final land = _land();
    final gone = land.waterOrder[1];
    final dry = land.riseOrder.firstWhere(
      (c) => land.water[c] == Water.none && !land.waterOrder.contains(c),
    );
    final other = land.riseOrder.lastWhere(
      (c) => land.water[c] == Water.none && c != dry,
    );
    final next = land.changed(
      water: {gone: Water.none, other: Water.lake, dry: Water.stream},
    );
    expect(next.waterOrder, isNot(contains(gone)));
    expect(
      next.waterOrder.take(land.waterOrder.length - 1),
      land.waterOrder.where((c) => c != gone),
    );
    final ends = next.waterOrder.sublist(land.waterOrder.length - 1);
    expect(ends, dry < other ? [dry, other] : [other, dry]);
    expect(next.riseOrder, land.riseOrder);
    // Changing again leaves a cell already in the order where it is.
    final again = next.changed(water: {dry: Water.lake});
    expect(again.waterOrder, next.waterOrder);
  });

  test('land out of the sea joins the rise order', () {
    final land = _land();
    final sea = [
      for (var c = 0; c < land.size * land.size; c++)
        if (land.inside[c] && land.water[c] == Water.sea) c,
    ];
    expect(sea, isNotEmpty);
    final next = land.changed(
      water: {sea.last: Water.none, sea.first: Water.none},
      ground: {sea.last: Ground.meadow, sea.first: Ground.meadow},
    );
    expect(next.riseOrder.take(land.riseOrder.length), land.riseOrder);
    expect(next.riseOrder.skip(land.riseOrder.length), [sea.first, sea.last]);
    expect(next.waterOrder, land.waterOrder);
    expect(next.water[sea.first], Water.none);
  });

  test('a changed land writes and reads as itself', () {
    final land = _land();
    final sea = land.water.indexOf(Water.sea);
    final next = land.changed(
      water: {land.waterOrder.first: Water.none, sea: Water.none},
      ground: {sea: Ground.meadow},
    );
    final back = WorldLand.fromJson(
      jsonDecode(jsonEncode(next.toJson())) as Map<String, Object?>,
    );
    expect(back.toJson(), next.toJson());
    expect(back.waterOrder, next.waterOrder);
    expect(back.riseOrder, next.riseOrder);
    expect(back.water, next.water);
    expect(back.ground, next.ground);
  });
}
