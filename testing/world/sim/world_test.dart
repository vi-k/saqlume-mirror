import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/land_generator.dart';
import 'package:saqlume/world/sim/nature/fire.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/nature/stream_beds.dart';
import 'package:saqlume/world/sim/nature/volcano.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The broadleaf forest, the middle of the presets.
final _forest = StartConditions.of(Preset.broadleaf);

/// The broadleaf forest without lightning: nothing but time changes it.
const _calm = StartConditions(preset: Preset.broadleaf, ores: {}, fire: false);

/// The volcanic island as it is.
final _island = StartConditions.of(Preset.volcanicIsland);

/// A seed of the island whose lava lights the forest.
const _eruptSeed = 1;

/// [w] stepped to the end of its creation.
World _grown(World w) {
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  return w;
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

/// The cells whose first water the volcano of [w] remembers, to the name
/// of that water.
Map<int, String> _remembered(World w) {
  final was = w.nature.volcano.toJson()['was'] as List<Object?>? ?? const [];
  return {
    for (var k = 0; k < was.length; k += 2)
      was[k]! as int: was[k + 1]! as String,
  };
}

/// The first island of [seeds], 1 to 10 unless given, whose lava,
/// erupting a few ticks into its life, buries a stream, stepped until its
/// volcano remembers a bed it buried while [until] holds; [before] acts on
/// it as life begins.
World _buriedIsland({
  bool Function(World w)? until,
  void Function(World w)? before,
  List<int> seeds = const [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
}) {
  for (final seed in seeds) {
    final w = _on(_grown(World.create(_island, seed)), 7);
    before?.call(w);
    w.erupt();
    bool done() => _remembered(w).isNotEmpty && (until?.call(w) ?? true);
    while (!done() &&
        (w.nature.volcano.phase != VolcanoPhase.quiet ||
            w.nature.fire.burning)) {
      w.step();
    }
    if (done()) return w;
  }
  fail('no eruption buried a stream');
}

/// Something of the animals and the grass that changes on every step of
/// nature and between them stands still.
double _pulse(World w) {
  var sum = 0.0;
  for (final a in w.nature.wildlife.all) {
    sum += a.x + 7 * a.y + a.thirst + a.rest;
  }
  for (final g in w.nature.pasture.grass) {
    sum += g;
  }
  return sum;
}

/// The years of all the trees: they change only at the end of a year
/// while no fire burns.
double _ages(World w) => w.nature.forest.age.fold(0.0, (a, b) => a + b);

/// How many water cells have come [ticks] into the watering of a map
/// [size] across: one in five ticks on the v4 sketch's map, four times as
/// fast on one twice as wide.
int _arrived(int ticks, int size) =>
    ticks * size * size ~/ (World.ticksPerWaterTile * 52 * 52);

void main() {
  test('creation runs rising, watering, greening, life', () {
    final w = World.create(_forest, 3);
    final seen = <WorldPhase>{w.phase};
    while (w.phase != WorldPhase.life) {
      w.step();
      seen.add(w.phase);
    }
    expect(seen, WorldPhase.values.toSet());
    expect(w.chronicle.entries.map((e) => e.event), [
      ChronicleEvent.emptyWater,
      ChronicleEvent.landRose,
      ChronicleEvent.waterCame,
      ChronicleEvent.landGreened,
      ChronicleEvent.animalsCame,
    ]);
    expect(w.year, 1);
  });

  test('genesis takes as long as its parts', () {
    final w = World.create(_forest, 3, size: 52);
    expect(w.year, isNull);
    var ticks = 0;
    while (w.phase != WorldPhase.life) {
      w.step();
      ticks++;
    }
    expect(
      ticks,
      World.riseTicks +
          w.land.waterOrder.length * World.ticksPerWaterTile +
          World.greenTicks,
    );
  });

  test('the water of a map twice as wide comes four cells in five ticks', () {
    final w = World.create(_forest, 3);
    expect(w.land.size, WorldLand.newSize);
    var ticks = 0;
    while (w.phase != WorldPhase.life) {
      w.step();
      ticks++;
    }
    final cells = w.land.waterOrder.length;
    // The first tick by which every water cell has come.
    final watering = (cells * 5 + 3) ~/ 4;
    expect(_arrived(watering, WorldLand.newSize), greaterThanOrEqualTo(cells));
    expect(_arrived(watering - 1, WorldLand.newSize), lessThan(cells));
    expect(ticks, World.riseTicks + watering + World.greenTicks);
  });

  test('a world read back goes on as the one that was written', () {
    for (final size in [52, WorldLand.newSize]) {
      final a = World.create(_forest, 9, size: size);
      for (var i = 0; i < 1500; i++) {
        a.step();
      }
      final b = World.fromJson(
        jsonDecode(jsonEncode(a.toJson())) as Map<String, Object?>,
      );
      expect(b.land.size, size);
      for (var i = 0; i < 1500; i++) {
        a.step();
        b.step();
      }
      expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()), reason: '$size');

      // On through the end of creation and two years of life.
      while (a.phase != WorldPhase.life) {
        a.step();
        b.step();
      }
      for (var i = 0; i < 4000; i++) {
        a.step();
        b.step();
      }
      expect(a.nature.wildlife.all, isNotEmpty, reason: '$size');
      expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()), reason: '$size');

      // Written in life, with the animals on their way.
      _on(a, 13);
      final c = _readBack(a);
      for (var i = 0; i < 2000; i++) {
        a.step();
        c.step();
      }
      expect(
        jsonEncode(c.toJson()),
        jsonEncode(a.toJson()),
        reason: '$size in life',
      );
    }
  });

  test('a world saved during a meal resumes the same meal and simulation', () {
    final original = _grown(World.create(_calm, 9, size: 52));
    final hunter =
        original.nature.wildlife.all.firstWhere((a) => a.species.hunter)
          ..hidden = false
          ..drop = false
          ..fall = 0
          ..rest = 3
          ..feeding = 1.25;
    final restored = _readBack(original);
    final copy = restored.nature.wildlife.all.singleWhere(
      (a) => a.id == hunter.id,
    );
    expect(copy.feeding, 1.25);
    _on(original, World.ticksPerSecond);
    _on(restored, World.ticksPerSecond);
    expect(copy.feeding, greaterThan(0));
    expect(copy.feeding, lessThan(1.25));
    expect(jsonEncode(restored.toJson()), jsonEncode(original.toJson()));
  });

  test(
    'healthy foxes show mousing in an ordinary world without staged hunger',
    () {
      final world = _grown(World.create(_calm, 9, size: 52));
      var seen = false;
      for (var tick = 0; tick < World.ticksPerYear * 8; tick++) {
        world.step();
        for (final a in world.nature.wildlife.all) {
          if (a.species == Species.fox &&
              a.mousing != null &&
              a.mousing! < 2.4 &&
              a.hunger == 0) {
            seen = true;
            expect(a.rest, greaterThan(0));
            expect(a.hidden || a.drop || a.drinking || a.fleeing, isFalse);
          }
        }
      }
      expect(seen, isTrue);
    },
  );

  test('a world saved during mousing resumes the same hunt', () {
    final original = _grown(World.create(_calm, 9, size: 52));
    final fox =
        original.nature.wildlife.all.firstWhere((a) => a.species == Species.fox)
          ..hidden = false
          ..drop = false
          ..fall = 0
          ..rest = 3
          ..feeding = 0
          ..mousing = .8;
    final restored = _readBack(original);
    final copy = restored.nature.wildlife.all.singleWhere(
      (a) => a.id == fox.id,
    );
    expect(copy.mousing, .8);
    _on(original, World.ticksPerSecond);
    _on(restored, World.ticksPerSecond);
    expect(copy.mousing, greaterThan(.8));
    expect(copy.mousing, lessThan(2.4));
    expect(jsonEncode(restored.toJson()), jsonEncode(original.toJson()));
  });

  for (final (species, preset) in [
    (Species.otter, Preset.lakeland),
    (Species.seal, Preset.tundra),
    (Species.walrus, Preset.tundra),
  ]) {
    test(
      '${species.name} finds aquatic food naturally and resumes both phases',
      () {
        final original = _grown(World.create(StartConditions.of(preset), 1));
        final saved = <String>{};
        for (
          var tick = 0;
          tick < World.ticksPerYear * 8 && saved.length < 2;
          tick++
        ) {
          original.step();
          for (final a in original.nature.wildlife.all) {
            if (a.species != species) continue;
            final search = a.toJson()['waterForaging'] as num?;
            if (search == null) continue;
            final phase = a.feeding > 0
                ? 'meal'
                : search < 1
                ? 'search'
                : null;
            if (phase == null || !saved.add(phase)) continue;
            expect(a.hidden || a.drop || a.drinking || a.fleeing, isFalse);
            expect(a.rest, greaterThan(0));
            final copy = _readBack(original);
            final restored = copy.nature.wildlife.all.singleWhere(
              (o) => o.id == a.id,
            );
            expect(restored.toJson()['waterForaging'], search);
            expect(restored.feeding, a.feeding);
            _on(original, World.ticksPerSecond);
            _on(copy, World.ticksPerSecond);
            expect(jsonEncode(copy.toJson()), jsonEncode(original.toJson()));
            break;
          }
        }
        expect(saved, {'search', 'meal'});
      },
    );
  }

  test('a world read back keeps the shape it was created with', () {
    final a = World.create(_forest, 9, aspect: 2.5);
    expect(a.land.aspect, 2.5);
    final b = World.fromJson(
      jsonDecode(jsonEncode(a.toJson())) as Map<String, Object?>,
    );
    expect(b.land.aspect, 2.5);
    expect((b.land.ra, b.land.rb), (a.land.ra, a.land.rb));
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
  });

  test('a world written without a shape reads as 16:10', () {
    final json = jsonDecode(
      jsonEncode(World.create(_forest, 9, size: 52)),
    ) as Map<String, Object?>;
    (json['land']! as Map<String, Object?>).remove('aspect');
    final w = World.fromJson(json);
    expect(w.land.aspect, 1.6);
    expect((w.land.ra, w.land.rb), (22.0, 27.5));
  });

  test('a world written without a size reads as 52 and goes on', () {
    final a = World.create(_forest, 9, size: 52);
    for (var i = 0; i < 1500; i++) {
      a.step();
    }
    final json = jsonDecode(jsonEncode(a.toJson())) as Map<String, Object?>;
    (json['land']! as Map<String, Object?>)
      ..remove('aspect')
      ..remove('size');
    final b = World.fromJson(json);
    expect(b.land.size, 52);
    for (var i = 0; i < 1500; i++) {
      a.step();
      b.step();
    }
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
  });

  test('nothing is wet before its turn', () {
    for (final size in [52, WorldLand.newSize]) {
      final w = World.create(_forest, 3, size: size);
      final order = w.land.waterOrder;
      while (w.phase != WorldPhase.watering) {
        w.step();
      }
      for (var n = 0; n < 40 && w.phase == WorldPhase.watering; n++) {
        final arrived = _arrived(w.tick - World.riseTicks, size);
        if (size == 52) {
          expect(
            arrived,
            (w.tick - World.riseTicks) ~/ World.ticksPerWaterTile,
          );
        }
        for (var k = 0; k < order.length; k++) {
          expect(w.wet(order[k]), k < arrived, reason: '$size cell rank $k');
        }
        for (var s = 0; s < 7; s++) {
          w.step();
        }
      }
    }
  });

  test('the sea is wet from the end of the rising on', () {
    final w = World.create(StartConditions.of(Preset.archipelago), 3);
    final land = w.land;
    final sea = [
      for (var i = 0; i < land.water.length; i++)
        if (land.inside[i] && land.water[i] == Water.sea) i,
    ];
    expect(sea, isNotEmpty);
    w.step();
    expect(sea.any(w.wet), isFalse, reason: 'rising');
    while (w.phase == WorldPhase.rising) {
      w.step();
    }
    for (final phase in WorldPhase.values.skip(1)) {
      while (w.phase != phase) {
        w.step();
      }
      expect(sea.every(w.wet), isTrue, reason: phase.name);
    }
    final dry = [
      for (var i = 0; i < land.water.length; i++)
        if (land.inside[i] && land.water[i] == Water.none) i,
    ];
    expect(dry.any(w.wet), isFalse, reason: 'dry land');
  });

  test('revision grows in creation, every year and while fire burns', () {
    final w = World.create(_calm, 3);
    var last = w.revision;
    while (w.phase != WorldPhase.life) {
      w.step();
      expect(w.revision, greaterThan(last));
      last = w.revision;
    }
    // A year of quiet steps: the picture of the land stands still until
    // the year ends.
    for (var i = 1; i < World.ticksPerYear; i++) {
      w.step();
      expect(w.revision, last, reason: 'tick $i of the year');
    }
    w.step();
    expect(w.revision, greaterThan(last), reason: 'the end of the year');
    last = w.revision;

    // People change the land.
    final cell = w.nature.map.land.indexWhere(
      (land) => land,
      w.land.size * w.land.size ~/ 2,
    );
    w.nature.takeLand([cell]);
    expect(w.revision, greaterThan(last), reason: 'land taken');
    last = w.revision;
    w.nature.giveBack([cell]);
    expect(w.revision, greaterThan(last), reason: 'land given back');
    last = w.revision;
    w.nature.fenceWater(1);
    expect(w.revision, greaterThan(last), reason: 'water fenced');
    last = w.revision;

    // A fire: every step while it burns.
    w.nature.strike(WorldRandom(1));
    expect(w.nature.fire.burning, isTrue);
    var steps = 0;
    while (w.nature.fire.burning) {
      _on(w, Nature.ticksPerStep);
      expect(w.revision, greaterThan(last), reason: 'step $steps of the fire');
      last = w.revision;
      steps++;
    }
    expect(steps, greaterThan(1));
  });

  test('a step of a fire tells the cells it lit and burnt out, '
      'nothing else does', () {
    final w = World.create(_forest, 3);
    final start = w.revision;
    w.step();
    expect(w.changedSince(start), isNull, reason: 'creation');
    _grown(w);
    // Up to the tick before the year ends: no new revision at all.
    _on(w, World.ticksPerYear - 1);
    final quiet = w.revision;
    expect(w.changedSince(quiet), isEmpty);
    w.step();
    expect(w.changedSince(quiet), isNull, reason: 'the end of the year');

    w.lightFire();
    expect(w.nature.fire.burning, isTrue);
    final lit = w.revision;
    final first = w.changedSince(lit - 1)!.toList();
    expect(first, hasLength(1), reason: 'the tree the lightning struck');
    expect(w.nature.forest.burn[first.single], greaterThan(0));
    final f = w.nature.forest;
    var steps = 0;
    while (w.nature.fire.burning && steps < 40) {
      final burnBefore = List.of(f.burn);
      final treeBefore = List.of(f.tree);
      final before = w.revision;
      _on(w, Nature.ticksPerStep);
      final told = w.changedSince(before)!.toSet();
      final changed = {
        for (var i = 0; i < f.burn.length; i++)
          if ((burnBefore[i] > 0) != (f.burn[i] > 0) ||
              treeBefore[i] != f.tree[i])
            i,
      };
      expect(told, changed, reason: 'step $steps of the fire');
      steps++;
    }
    expect(steps, greaterThan(1));
    expect(w.changedSince(lit - 1), isNotNull, reason: 'all the fire');

    final cell = w.land.inside.indexWhere((inside) => inside);
    final taken = w.revision;
    w.nature.takeLand([cell]);
    expect(w.changedSince(taken), isNull, reason: 'people took land');
    expect(_readBack(w).changedSince(w.revision - 1), isNull);
  });

  test("a world's revision only grows when its land changes", () {
    final w = _on(_grown(World.create(_calm, 3)), Nature.ticksPerStep);
    expect(w.takeField(), isNotEmpty);
    expect(w.nature.peopleActs, greaterThan(0));
    final before = w.revision;
    final drawn = w.changedSince(before);
    expect(drawn, isEmpty);
    final cell = w.land.ground.indexWhere((g) => g == Ground.meadow);
    final next = w.land.changed(ground: {cell: Ground.sand});
    final old = w.nature;
    old.volcano.landChanged(next);
    _on(w, Nature.ticksPerStep);
    expect(w.land, same(next));
    expect(w.nature, isNot(same(old)));
    expect(w.nature.peopleActs, 0);
    expect(w.revision, greaterThan(before));
    expect(w.changedSince(before), isNull, reason: 'the land changed');
    final after = w.revision;
    _on(w, Nature.ticksPerStep);
    expect(w.revision, greaterThanOrEqualTo(after));
    expect(w.changedSince(after), isEmpty);
    expect(w.nature.volcano.takeLand(), isNull);
    expect(jsonEncode(_readBack(w).toJson()), jsonEncode(w.toJson()));
  });

  test('a world whose land changed keeps the ticks its years end on', () {
    World lived() => _on(
      _grown(World.create(_calm, 3)),
      World.ticksPerYear + 5 * Nature.ticksPerStep,
    );
    final a = lived(), plain = lived();
    final streams = [
      for (var i = 0; i < a.land.water.length; i++)
        if (a.land.inside[i] && a.land.water[i] == Water.stream) i,
    ];
    expect(streams, isNotEmpty, reason: 'the land has streams');
    a.nature.volcano.landChanged(
      a.land.changed(water: {for (final i in streams) i: Water.none}),
    );
    _on(a, Nature.ticksPerStep);
    _on(plain, Nature.ticksPerStep);
    final watered = plain.land.waterOrder.length;
    expect(a.land.waterOrder.length, lessThan(watered));
    expect(a.toJson()['watered'], watered);
    expect(plain.toJson().containsKey('watered'), isFalse);

    // Written and read back, it goes on as the one that was not, over the
    // end of a year, which comes on the tick of the land that never changed.
    final b = _readBack(a);
    final year = a.year!;
    var ended = 0;
    for (var t = 0; t < World.ticksPerYear; t++) {
      for (final w in [a, b, plain]) {
        w.step();
      }
      expect(a.year, plain.year, reason: 'tick ${a.tick}');
      expect(a.stepFraction, plain.stepFraction, reason: 'tick ${a.tick}');
      if (ended == 0 && a.year != year) ended = a.tick;
    }
    expect(ended, greaterThan(0));
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
  });

  test('a world written while a stream runs under stone goes on as the one '
      'that was not', () {
    // In the eruption, its tongues running on past a bed they buried.
    final a = _buriedIsland(
      until: (w) => w.nature.volcano.toJson().containsKey('tongues'),
    );
    expect(_remembered(a), isNotEmpty, reason: 'seed ${a.seed}: none buried');
    final first = jsonEncode(a.toJson());
    var b = _readBack(a);
    expect(jsonEncode(b.toJson()), first);
    for (var i = 0; i < 3000; i++) {
      a.step();
      b.step();
    }
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));

    // In a year at whose end a stream comes back: written while the stone
    // still lies on its bed, each year on until one does.
    for (var k = 0; ; k++) {
      expect(k, lessThan(20), reason: 'no stream came back');
      final under = _remembered(a).toString();
      expect(_remembered(a), isNotEmpty, reason: 'year $k');
      b = _readBack(a);
      for (var i = 0; i < World.ticksPerYear; i++) {
        a.step();
        b.step();
      }
      expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()), reason: '$k');
      if (_remembered(a).toString() != under) break;
    }
  });

  group('a world whose nature cannot be read', () {
    /// The island of [_buriedIsland] whose lava buried a bed and built
    /// land into the sea, written with its nature broken.
    late final World a = _buriedIsland(
      until: (w) => w.nature.volcano.toJson().containsKey('risen'),
    );
    Map<String, Object?> broken() {
      final json = jsonDecode(jsonEncode(a.toJson())) as Map<String, Object?>;
      (json['nature']! as Map<String, Object?>).remove('arrived');
      return json;
    }

    test('keeps what its volcano remembers of the land', () {
      final volcano = a.nature.volcano.toJson();
      expect(volcano['was'], isNotEmpty, reason: 'seed ${a.seed}');
      expect(volcano['risen'], isNotEmpty, reason: 'seed ${a.seed}');

      final b = World.fromJson(broken());
      expect(b.natureRegrown, isTrue);
      final read = b.nature.volcano.toJson();
      expect(read['was'], volcano['was']);
      expect(read['risen'], volcano['risen']);
      expect(b.nature.volcano.crater, a.nature.volcano.crater);
      expect(jsonEncode(_readBack(b).toJson()), jsonEncode(b.toJson()));
    });

    test('whose volcano cannot be read either remembers nothing', () {
      final json = broken();
      final nature = json['nature']! as Map<String, Object?>;
      (nature['volcano']! as Map<String, Object?>)['was'] = 'beds';

      final b = World.fromJson(json);
      expect(b.natureRegrown, isTrue);
      expect(b.nature.volcano.toJson().containsKey('was'), isFalse);
      expect(b.nature.volcano.toJson().containsKey('risen'), isFalse);
    });
  });

  test('a fence by a stream lava buries stays and the world goes on', () {
    late List<int> fenced;
    late WorldLand first;
    // Seed 8: lava buries a stream by its fence.
    final w = _buriedIsland(
      seeds: const [8],
      before: (w) {
        first = w.land;
        fenced = w.fenceWater();
      },
    );
    // On until the eruption is over.
    while (w.nature.volcano.phase != VolcanoPhase.quiet ||
        w.nature.fire.burning) {
      w.step();
    }
    expect(fenced, isNotEmpty);
    final closed = w.nature.pasture.closed;
    final fence = fenced.toSet();
    List<int> closedCells() => [
      for (var i = 0; i < closed.length; i++)
        if (w.nature.pasture.closed[i]) i,
    ];
    expect(closedCells().toSet(), fence);
    // No water floods the fence: what of it is not a bed keeps its water.
    final beds = StreamBeds.of(first).cells.toSet();
    for (final i in fence) {
      if (beds.contains(i)) continue;
      expect(w.land.water[i], first.water[i], reason: 'fenced cell $i');
    }
    // The ways to water are found anew: a bank is by water to drink.
    final map = w.nature.map, n = map.size;
    final steps = w.nature.pasture.drinkSteps;
    for (var i = 0; i < steps.length; i++) {
      if (steps[i] != 1) continue;
      final x = i % n, y = i ~/ n;
      var by = false;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final a = x + dx, b = y + dy;
          if (a < 0 || b < 0 || a >= n || b >= n) continue;
          final j = b * n + a;
          if (map.drinkable[j] || map.sea[j]) by = true;
        }
      }
      expect(by, isTrue, reason: 'cell $i drinks no water');
    }
    _on(w, World.ticksPerYear);
    expect(closedCells().toSet(), fence);
    expect(jsonEncode(_readBack(w).toJson()), jsonEncode(w.toJson()));
  });

  test('creation shows the start forest', () {
    final w = World.create(_forest, 3);
    final random = WorldRandom(3);
    final land = generateLand(_forest, random);
    final start = Nature.start(land, _forest, random);
    expect(
      jsonEncode(w.nature.forest.toJson()),
      jsonEncode(start.forest.toJson()),
    );
    expect(w.nature.wildlife.all, isEmpty);

    final f = w.nature.forest;
    var kept = 0, died = 0, grew = 0;
    for (var i = 0; i < f.tree.length; i++) {
      final was = w.land.tree[i], now = f.tree[i];
      if (was == now) {
        if (was != null) kept++;
        continue;
      }
      if (now == null) {
        died++;
        continue;
      }
      // A tree creation did not set stands only where the forest may.
      expect(f.wild[i], isTrue, reason: 'cell $i');
      grew++;
    }
    // Two centuries left gaps and dead trunks and grew young trees, but
    // most of creation's forest still stands.
    expect(died, greaterThan(0));
    expect(grew, greaterThan(0));
    expect(f.dead.any((d) => d > 0), isTrue);
    expect(kept, greaterThan(died));
  });

  test('animals come on the first tick of life', () {
    final w = World.create(_forest, 3);
    while (w.phase != WorldPhase.life) {
      expect(w.nature.wildlife.all, isEmpty, reason: 'tick ${w.tick}');
      w.step();
    }
    expect(w.nature.wildlife.all, isNotEmpty);
    expect(w.chronicle.entries.last.event, ChronicleEvent.animalsCame);
    expect(w.chronicle.entries.last.tick, w.tick);
    expect(w.stepFraction, 0);
    _on(w, 3 * World.ticksPerYear);
    expect(
      w.chronicle.entries.where((e) => e.event == ChronicleEvent.animalsCame),
      hasLength(1),
    );
  });

  test('nature steps every 25 ticks and a year every 2000', () {
    expect(Nature.ticksPerStep * Nature.stepsPerYear, World.ticksPerYear);
    final w = _grown(World.create(_calm, 4));
    final life = w.tick;
    var pulse = _pulse(w), ages = _ages(w);
    final steps = <int>[], years = <int>[];
    for (var i = 0; i < 2 * World.ticksPerYear + 60; i++) {
      w.step();
      final since = w.tick - life;
      expect(
        w.stepFraction,
        since % Nature.ticksPerStep / Nature.ticksPerStep,
        reason: 'tick $since',
      );
      final p = _pulse(w), a = _ages(w);
      if (p != pulse) steps.add(since);
      if (a != ages) years.add(since);
      pulse = p;
      ages = a;
    }
    expect(steps, [
      for (
        var t = Nature.ticksPerStep;
        t <= 2 * World.ticksPerYear + 60;
        t += Nature.ticksPerStep
      )
        t,
    ]);
    expect(years, [World.ticksPerYear, 2 * World.ticksPerYear]);
    expect(w.year, 3);
  });

  test('a world written mid-fire goes on as the one that was written', () {
    final a = _on(_grown(World.create(_forest, 5)), World.ticksPerYear + 7);
    a.nature.strike(WorldRandom(1));
    final fire = a.nature.fire;
    expect(fire.burning, isTrue);
    final whole = fire.left;
    while (fire.left > whole ~/ 2) {
      a.step();
      expect(fire.burning, isTrue);
    }
    _on(a, 11);
    expect(fire.burning, isTrue);
    expect(a.nature.forest.burn.any((b) => b > 0), isTrue);

    final b = _readBack(a);
    expect(b.nature.fire.burning, isTrue);
    for (var i = 0; i < World.ticksPerYear; i++) {
      a.step();
      b.step();
    }
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
    expect(
      a.chronicle.entries.where((e) => e.event == ChronicleEvent.forestFire),
      hasLength(1),
    );
  });

  test('a world written mid-eruption goes on as the one that was not', () {
    final a = _on(_grown(World.create(_island, _eruptSeed)), 7);
    final v = a.nature.volcano, fire = a.nature.fire;
    expect(v.phase, VolcanoPhase.quiet);
    a.erupt();
    // On to a step where the tongues still run, their lava glows and the
    // fire it lit burns.
    bool mid() =>
        v.phase == VolcanoPhase.erupting &&
        v.toJson().containsKey('tongues') &&
        v.heat.any((h) => h > 0) &&
        v.awaitsFire &&
        fire.burning &&
        fire.cause == FireCause.volcano;
    for (var k = 0; !mid(); k++) {
      expect(k, lessThan(World.ticksPerYear), reason: 'no such step');
      a.step();
    }

    final b = _readBack(a);
    expect(b.nature.volcano.toJson(), v.toJson());
    expect(b.nature.volcano.awaitsFire, isTrue);
    for (var i = 0; i < 3 * World.ticksPerYear; i++) {
      a.step();
      b.step();
    }
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
    final events = [for (final e in a.chronicle.entries) e.event];
    expect(events, contains(ChronicleEvent.volcanoErupted));
    expect(events, isNot(contains(ChronicleEvent.forestFire)));
    // Smoke, eruption, ash: the ash the eruption held told right after it,
    // on the same tick, by the world read back as well.
    final volcano = [
      for (final e in b.chronicle.entries)
        if (e.event == ChronicleEvent.volcanoSmoke ||
            e.event == ChronicleEvent.volcanoErupted ||
            e.event == ChronicleEvent.ashFell)
          e,
    ];
    expect(
      [for (final e in volcano) e.event],
      [
        ChronicleEvent.volcanoSmoke,
        ChronicleEvent.volcanoErupted,
        ChronicleEvent.ashFell,
      ],
    );
    expect(volcano[2].tick, volcano[1].tick);
    final told = b.chronicle.entries;
    expect(told.indexOf(volcano[2]), told.indexOf(volcano[1]) + 1);
  });

  test('a world written while its ash cloud spreads goes on as the one '
      'that was not', () {
    final a = _on(_grown(World.create(_island, _eruptSeed)), 7);
    final v = a.nature.volcano, f = a.nature.forest;
    a.erupt();
    // On to a step half way out: some of the band ashed, the rest to come.
    for (var k = 0; !(v.ashSpreads && v.ashFront >= v.ashReach / 2); k++) {
      expect(k, lessThan(World.ticksPerYear), reason: 'no such step');
      a.step();
    }
    expect(f.ashfall.any((y) => y > 0), isTrue);
    final json = v.toJson();
    expect(json['ashWay'], isA<double>());
    expect(json['ashFront'], greaterThan(0));

    final b = _readBack(a);
    final w = b.nature.volcano;
    expect(w.toJson(), json);
    expect(w.ashSpreads, isTrue);
    expect(w.ashWay, v.ashWay);
    expect(w.ashFront, v.ashFront);
    expect(w.ashReach, v.ashReach);
    // Tick for tick: the rest of the cloud, the eruption and the cooling.
    for (var i = 0; i < 3 * World.ticksPerYear; i++) {
      a.step();
      b.step();
      if (i % Nature.ticksPerStep == 0) {
        expect(w.ashFront, v.ashFront, reason: 'tick $i');
        expect(
          b.nature.forest.ashfall,
          a.nature.forest.ashfall,
          reason: 'tick $i',
        );
      }
    }
    expect(v.ashSpreads, isFalse);
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
    final events = [
      for (final e in b.chronicle.entries)
        if (e.event == ChronicleEvent.volcanoErupted ||
            e.event == ChronicleEvent.ashFell)
          e.event,
    ];
    expect(events, [ChronicleEvent.volcanoErupted, ChronicleEvent.ashFell]);
  });

  test('a world written mid-eruption before the ash cloud reads as one '
      'whose ash fell', () {
    // An eruption written before the cloud spread: no cloud keys, its ash
    // already lay on the band. Nothing more falls, and it goes on.
    final a = _on(_grown(World.create(_island, _eruptSeed)), 7);
    // The nature is read anew where lava builds land: asked each time.
    Volcano v() => a.nature.volcano;
    a.erupt();
    for (var k = 0; !v().ashSpreads || v().ashFront < 3; k++) {
      expect(k, lessThan(World.ticksPerYear), reason: 'no such step');
      a.step();
    }
    final json = a.toJson();
    final nature = (json['nature']! as Map).cast<String, Object?>();
    final volcano = (nature['volcano']! as Map).cast<String, Object?>()
      ..remove('ashWay')
      ..remove('ashFront');
    nature['volcano'] = volcano;
    json['nature'] = nature;
    final b = World.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, Object?>,
    );
    Volcano w() => b.nature.volcano;
    expect(w().phase, VolcanoPhase.erupting);
    expect(w().ashSpreads, isFalse);
    expect(w().ashWay, isNull);
    final ashed = [...b.nature.forest.ashfall];
    for (var k = 0; w().phase != VolcanoPhase.quiet; k++) {
      expect(k, lessThan(World.ticksPerYear), reason: 'it never slept');
      b.step();
    }
    expect(w().phase, VolcanoPhase.quiet);
    for (var i = 0; i < ashed.length; i++) {
      if (ashed[i] == 0) {
        expect(b.nature.forest.ashfall[i], 0, reason: 'cell $i');
      }
    }
    expect(
      [for (final e in b.chronicle.entries) e.event],
      containsAllInOrder([
        ChronicleEvent.volcanoErupted,
        ChronicleEvent.ashFell,
      ]),
    );
  });

  test('a world written mid-precursor goes on as the one that was not', () {
    final a = _on(_grown(World.create(_island, _eruptSeed)), 7);
    final v = a.nature.volcano;
    // Woken with its precursor, as lightning wakes it at the end of a year;
    // the smoke goes untold here.
    expect(
      v.wake(a.nature.wildlife, a.nature.pasture, WorldRandom(3)),
      isNotNull,
    );
    _on(a, World.ticksPerYear ~/ 2);
    expect(v.phase, VolcanoPhase.smoking);
    expect(v.toJson()['smoke'], greaterThan(0));

    final b = _readBack(a);
    expect(b.nature.volcano.toJson(), v.toJson());
    // The rest of the precursor, the eruption and the cooling.
    for (var i = 0; i < 3 * World.ticksPerYear; i++) {
      a.step();
      b.step();
    }
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
    final events = [for (final e in a.chronicle.entries) e.event];
    expect(events, contains(ChronicleEvent.volcanoErupted));
    expect(events, contains(ChronicleEvent.ashFell));
  });

  test('a world written while its lava cools goes on as the one that was '
      'not', () {
    final a = _on(_grown(World.create(_island, _eruptSeed)), 7);
    // The nature is read anew where lava builds land: asked each time.
    Volcano v() => a.nature.volcano;
    a.erupt();
    // On to a step after the eruption, its lava still aglow.
    for (
      var k = 0;
      v().phase != VolcanoPhase.quiet || a.nature.fire.burning;
      k++
    ) {
      expect(k, lessThan(World.ticksPerYear), reason: 'it never slept');
      a.step();
    }
    expect(v().active, isTrue);

    final b = _readBack(a);
    expect(b.nature.volcano.toJson(), v().toJson());
    expect(b.nature.volcano.active, isTrue);
    // The lava glows a year at most.
    for (var i = 0; i < World.ticksPerYear + Nature.ticksPerStep; i++) {
      a.step();
      b.step();
    }
    expect(v().active, isFalse);
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
  });

  test('erupt starts the precursor at once', () {
    // Not before life.
    final young = World.create(_island, _eruptSeed);
    final asMade = jsonEncode(young.toJson());
    young.erupt();
    expect(jsonEncode(young.toJson()), asMade);

    final w = _on(_grown(World.create(_island, _eruptSeed)), 7);
    final life = w.tick - 7;
    // The nature is read anew where lava builds land: asked each time.
    Volcano v() => w.nature.volcano;
    expect(v().phase, VolcanoPhase.quiet);
    final told = w.chronicle.entries.length;
    w.erupt();
    expect(
      [for (final e in w.chronicle.entries.skip(told)) (e.tick, e.event)],
      [(w.tick, ChronicleEvent.volcanoSmoke)],
    );
    expect(v().phase, VolcanoPhase.smoking);

    // Awake, it does not wake again.
    final awake = jsonEncode(w.toJson());
    w.erupt();
    expect(jsonEncode(w.toJson()), awake);

    // It erupts on the next step of nature, and the step tells the cells
    // its lava came to.
    final revision = w.revision;
    while (v().phase == VolcanoPhase.smoking) {
      w.step();
      expect(w.tick - life, lessThanOrEqualTo(Nature.ticksPerStep));
    }
    expect(w.tick - life, Nature.ticksPerStep);
    expect(v().phase, VolcanoPhase.erupting);
    // Its cloud of ash starts out, and the ash is told only after the
    // eruption.
    expect(w.chronicle.entries.last.event, ChronicleEvent.volcanoSmoke);
    expect(v().ashSpreads, isTrue);
    var f = w.nature.forest;
    // The case reads the cells told since [revision]: no step up to here
    // may change the land, which tells none ([World.changedSince]).
    final lavaTold = w.changedSince(revision);
    expect(
      lavaTold,
      isNotNull,
      reason: 'the land changed as the eruption began',
    );
    final lava = lavaTold!.toSet();
    for (var i = 0; i < f.lava.length; i++) {
      if (f.lava[i] > 0) expect(lava, contains(i), reason: 'lava $i');
    }
    // The steps the cloud spreads on tell the cells its ash settles on.
    while (v().ashSpreads) {
      _on(w, Nature.ticksPerStep);
    }
    f = w.nature.forest;
    final ashTold = w.changedSince(revision);
    expect(ashTold, isNotNull, reason: 'the land changed as the ash spread');
    final ash = ashTold!.toSet();
    expect(f.ashfall.any((a) => a > 0), isTrue);
    for (var i = 0; i < f.ashfall.length; i++) {
      if (f.ashfall[i] > 0) expect(ash, contains(i), reason: 'ash $i');
    }
    // While the lava glows, each step tells its cells, up to the end of
    // the year, which changes the whole land.
    var steps = 0;
    while (v().active &&
        w.tick - life < World.ticksPerYear - Nature.ticksPerStep) {
      final before = w.revision, land = w.land;
      _on(w, Nature.ticksPerStep);
      // A step on which lava built land draws the whole land anew.
      if (identical(w.land, land)) {
        expect(w.changedSince(before), isNotNull, reason: 'step $steps');
      }
      expect(w.revision, greaterThan(before), reason: 'step $steps');
      steps++;
    }
    expect(steps, greaterThan(1));

    // Elsewhere there is no volcano to wake.
    final taiga = _on(
      _grown(World.create(StartConditions.of(Preset.taiga), 3)),
      7,
    );
    final quiet = jsonEncode(taiga.toJson());
    taiga.erupt();
    expect(jsonEncode(taiga.toJson()), quiet);
    expect(taiga.nature.volcano.phase, VolcanoPhase.quiet);
  });

  test('a world without nature reads back and grows it', () {
    // Written in life by part 1: no nature at all.
    final old = _on(_grown(World.create(_forest, 9)), 3010);
    final json = jsonDecode(jsonEncode(old.toJson())) as Map<String, Object?>
      ..remove('nature');
    final b = World.fromJson(json);
    final random = WorldRandom.fromState(json['random']! as int);
    final start = Nature.start(b.land, _forest, random);
    expect(
      jsonEncode(b.nature.forest.toJson()),
      jsonEncode(start.forest.toJson()),
    );
    expect(b.nature.wildlife.all, isEmpty);

    // The animals come on the next step.
    final told = b.chronicle.entries.length;
    while (b.stepFraction != 0) {
      expect(b.nature.wildlife.all, isEmpty, reason: 'tick ${b.tick}');
      b.step();
    }
    expect(b.nature.wildlife.all, isNotEmpty);
    expect(b.chronicle.entries.skip(told).map((e) => (e.tick, e.event)), [
      (b.tick, ChronicleEvent.animalsCame),
    ]);

    // Grown anew the same each time it is read.
    final c = World.fromJson(json);
    _on(c, b.tick - c.tick);
    _on(b, World.ticksPerYear);
    _on(c, World.ticksPerYear);
    expect(jsonEncode(c.toJson()), jsonEncode(b.toJson()));

    // Written in creation: the animals come as the greening ends.
    final young = jsonDecode(
      jsonEncode(_on(World.create(_forest, 9), 1500).toJson()),
    ) as Map<String, Object?>..remove('nature');
    final d = World.fromJson(young);
    while (d.phase != WorldPhase.life) {
      expect(d.nature.wildlife.all, isEmpty, reason: 'tick ${d.tick}');
      d.step();
    }
    expect(d.nature.wildlife.all, isNotEmpty);
    expect(d.chronicle.entries.last.event, ChronicleEvent.animalsCame);
  });

  test('a world of the old size lives too', () {
    final big = _grown(World.create(_forest, 9));
    final w = _grown(World.create(_forest, 9, size: 52));
    final first = w.nature.wildlife.all.length;
    expect(first, greaterThan(0));
    expect(first, lessThan(big.nature.wildlife.all.length / 2));
    _on(w, 50 * World.ticksPerYear);
    expect(w.year, 51);
    expect(w.nature.wildlife.all, isNotEmpty);
    expect(w.nature.forest.share(), greaterThan(0));
    expect(() => jsonEncode(w.toJson()), returnsNormally);
  });

  test('the peaks rise first and the low ground last', () {
    final w = World.create(_forest, 3);
    final order = w.land.riseOrder;
    final lowest = order.first;
    final highest = order.last;
    expect(w.land.height[highest], greaterThan(w.land.height[lowest]));
    w.step();
    expect(w.risen(lowest), 0, reason: 'the start of the rising');
    while (w.tick < World.riseTicks ~/ 2) {
      w.step();
    }
    expect(w.risen(highest), greaterThan(w.risen(lowest)));
    expect(w.risen(highest), greaterThan(0));
  });

  test('cells are shown whole once their phase is over', () {
    final w = World.create(_forest, 3);
    while (w.phase != WorldPhase.life) {
      w.step();
    }
    for (final i in w.land.riseOrder) {
      expect(w.risen(i), 1);
      expect(w.green(i), 1);
    }
    for (final i in w.land.waterOrder) {
      expect(w.wet(i), isTrue);
    }
  });

  test("the chronicle tells of the preset's water and trees", () {
    for (final preset in Preset.values) {
      for (final a in Amount.values) {
        final c = StartConditions(
          preset: preset,
          water: a,
          forest: a,
          mountains: a,
          ores: const {},
        );
        final w = _grown(World.create(c, 2, size: 52));
        final args = {for (final e in w.chronicle.entries) e.event: e.args};
        final spec = presetSpecs[preset]!;
        final why = '$preset $a';
        expect(args[ChronicleEvent.waterCame], {
          'mode': spec.chronicleOf(a, a),
        }, reason: why);
        // Scrub and reeds are not trees.
        final grew = w.land.tree.any(spec.treesOf(a).containsKey);
        expect(args[ChronicleEvent.landGreened], {
          'trees': grew ? 'some' : 'none',
        }, reason: why);
        if (spec.forest.of(a) == 0) expect(grew, isFalse, reason: why);
      }
    }
  });

  test(
    'a land without mountains does not tell of rivers or streams from them',
    () {
      for (final preset in Preset.values) {
        final spec = presetSpecs[preset]!;
        for (final water in Amount.values) {
          for (final mountains in Amount.values) {
            if (spec.mountains.of(mountains) > 0) continue;
            final c = StartConditions(
              preset: preset,
              water: water,
              mountains: mountains,
              ores: const {},
            );
            final w = _grown(World.create(c, 2, size: 52));
            final mode = w.chronicle.entries
                .singleWhere((e) => e.event == ChronicleEvent.waterCame)
                .args['mode'];
            final why = '$preset water $water mountains $mountains';
            expect(mode, isNot(anyOf('rivers', 'streams')), reason: why);
            final of = spec.water.of(water);
            if (of.chronicle == 'rivers') {
              expect(
                mode,
                of.seaEdge ? 'riversToSea' : 'riversToEdge',
                reason: why,
              );
            }
          }
        }
      }
    },
  );
}
