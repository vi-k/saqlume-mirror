import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';

/// The broadleaf forest without lightning: only the debug tools light it.
const _calm = StartConditions(preset: Preset.broadleaf, ores: {}, fire: false);

/// A calm broadleaf world from [seed], a year into its life.
World _living([int seed = 1]) {
  final w = World.create(_calm, seed);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  return _on(w, World.ticksPerYear);
}

/// [w] stepped [ticks] ticks on.
World _on(World w, int ticks) {
  for (var i = 0; i < ticks; i++) {
    w.step();
  }
  return w;
}

/// [w] written and read back.
World _readBack(World w) =>
    World.fromJson(jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>);

void main() {
  test('a fire lit by hand burns as one lit by lightning', () {
    final w = _living();
    final before = w.revision;
    w.lightFire();
    expect(w.nature.fire.burning, isTrue);
    expect(w.revision, greaterThan(before));
    // Lit again while it burns, nothing changes.
    final json = jsonEncode(w.toJson());
    w.lightFire();
    expect(jsonEncode(w.toJson()), json);
  });

  test('a fire lit by hand is written and read back mid-burn', () {
    final w = _living()..lightFire();
    _on(w, 3 * Nature.ticksPerStep);
    expect(w.nature.fire.burning, isTrue);
    final back = _readBack(w);
    expect(back.nature.fire.burning, isTrue);
    for (var k = 0; k < 40; k++) {
      _on(w, Nature.ticksPerStep);
      _on(back, Nature.ticksPerStep);
      expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()), reason: '$k');
    }
    // It goes out with the chronicle's line of a fire, as lightning's does.
    while (w.nature.fire.burning) {
      _on(w, Nature.ticksPerStep);
    }
    final line = w.chronicle.latest(1).single;
    expect(line.event.name, 'forestFire');
    expect(line.args['cause'], 'lightning');
  });

  test('no fire is lit before the world lives', () {
    final w = World.create(_calm, 1)..lightFire();
    expect(w.nature.fire.burning, isFalse);
  });

  test('no tool touches a world before it lives', () {
    final w = World.create(_calm, 1);
    expect(w.phase, isNot(WorldPhase.life));
    final before = jsonEncode(w.toJson());
    expect(w.plague(), 0);
    expect(w.takeField(), isEmpty);
    expect(w.fenceWater(), isEmpty);
    expect(w.leave(), isEmpty);
    expect(w.holds, isEmpty);
    expect(jsonEncode(w.toJson()), before);
  });

  test('a plague takes half the animals and writes no line', () {
    final w = _living();
    final lines = w.chronicle.toJson();
    final before = w.nature.wildlife.all.length;
    final died = w.plague();
    expect(died, greaterThan(0));
    expect(w.nature.wildlife.all.length, before - died);
    expect(died, lessThanOrEqualTo(before ~/ 2));
    expect(w.chronicle.toJson(), lines);
  });

  test('people leave the land they took last first', () {
    final w = _living();
    final lines = w.chronicle.toJson();
    expect(w.holds, isEmpty);
    expect(w.leave(), isEmpty);

    final field = w.takeField();
    expect(field, isNotEmpty);
    expect(field.every((i) => w.nature.forest.taken[i]), isTrue);
    final fence = w.fenceWater();
    expect(fence, isNotEmpty);
    expect(fence.every((i) => w.nature.pasture.closed[i]), isTrue);
    expect(w.holds, [field, fence]);

    expect(w.leave(), fence);
    expect(fence.any((i) => w.nature.pasture.closed[i]), isFalse);
    expect(w.holds, [field]);
    // The field stays taken but where the fence held it too: giving the
    // fence back gives all of it back, as the sketch's `leaveLand` did.
    final fenced = fence.toSet();
    expect(field.where((i) => !fenced.contains(i)), isNotEmpty);
    expect(
      field.where((i) => !fenced.contains(i) && !w.nature.forest.taken[i]),
      isEmpty,
    );

    expect(w.leave(), field);
    expect(field.any((i) => w.nature.forest.taken[i]), isFalse);
    expect(w.holds, isEmpty);
    expect(w.chronicle.toJson(), lines);
  });

  test('what people hold is written and read back', () {
    final w = _living()
      ..takeField()
      ..fenceWater();
    final back = _readBack(w);
    expect(back.holds, w.holds);
    expect(jsonEncode(back.toJson()), jsonEncode(w.toJson()));
    expect(back.leave(), w.holds.last);
  });

  test('a world holding nothing writes no holds and reads without', () {
    final w = _living();
    final json = w.toJson();
    expect(json.containsKey('holds'), isFalse);
    // A world saved before the debug tools reads as holding nothing.
    final back = World.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    expect(back.holds, isEmpty);
    w
      ..takeField()
      ..leave();
    expect(w.toJson().containsKey('holds'), isFalse);
  });
}
