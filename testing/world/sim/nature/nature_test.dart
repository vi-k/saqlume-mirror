import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/fire.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/volcano.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// [c]'s world from [seed], [years] years into its life; one to which
/// people never come where [never].
World _lived(StartConditions c, int seed, int years, {bool never = false}) {
  final w = World.create(c, seed);
  if (never) w.people = People.start(seed, never: true);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  for (var i = 0; i < years * World.ticksPerYear; i++) {
    w.step();
  }
  return w;
}

/// The volcanic island as it is: its lightning wakes the volcano.
final _island = StartConditions.of(Preset.volcanicIsland);

/// A seed of the island whose lightning wakes the volcano, and the years
/// in which it does and the eruption is told.
const _wakeSeed = 1, _wakeYears = 2000;

/// The FNV-1a hash of [text]'s UTF-8 bytes, 32 bits.
int _hash(String text) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(text)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// The events of [w]'s chronicle.
List<ChronicleEvent> _events(World w) => [
  for (final e in w.chronicle.entries) e.event,
];

void main() {
  test('the same seed grows the same nature', () {
    final c = StartConditions.of(Preset.taiga);
    final a = _lived(c, 4, 20);
    final b = _lived(c, 4, 20);
    expect(a.year, 21);
    expect(a.nature.wildlife.all, isNotEmpty);
    expect(a.nature.forest.share(), greaterThan(0));
    expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
  });

  test('nature read back is the nature that was written', () {
    final w = _lived(StartConditions.of(Preset.steppe), 2, 3);
    final json = jsonDecode(jsonEncode(w.nature.toJson()));
    final back = Nature.fromJson(
      json as Map<String, Object?>,
      w.land,
      w.conditions,
    );
    expect(back.arrived, isTrue);
    expect(jsonEncode(back.toJson()), jsonEncode(w.nature.toJson()));
  });

  test('the animals came is told only where some came', () {
    final c = StartConditions.of(Preset.broadleaf);
    final land = World.create(c, 3, size: WorldLand.baseSize).land;
    final some = Nature.start(land, c, WorldRandom(1));
    expect(some.arrive(WorldRandom(2)), [isA<ArrivalNote>()]);
    expect(some.wildlife.all, isNotEmpty);

    // All of it sea: no land to feed a single animal.
    final json = land.toJson();
    final sea = WorldLand.fromJson({
      ...json,
      'water': [for (final _ in json['water']! as List) 'sea'],
    });
    final none = Nature.start(sea, c, WorldRandom(1));
    expect(none.arrive(WorldRandom(2)), isEmpty);
    expect(none.wildlife.all, isEmpty);
    expect(none.arrived, isTrue);
  });

  test('a year tells of the groves it lost', () {
    // Every tree of the start forest felled by hand: no living tree is left
    // to sow the groves, and the next year loses each of them.
    final w = _lived(StartConditions.of(Preset.broadleaf), 3, 0);
    final n = w.nature;
    expect(n.forest.groves, isNotEmpty);
    for (var i = 0; i < n.forest.tree.length; i++) {
      n.forest.tree[i] = null;
      n.forest.age[i] = 0;
    }
    final notes = n.year(1, WorldRandom(1));
    final groves = notes.whereType<GroveNote>().toList();
    expect(groves, hasLength(n.forest.groves.length));
    expect(
      [for (final g in groves) g.wet],
      [for (final g in n.forest.groves) g.wet],
    );
  });

  test("a year tells of its counts, as many as the sketch's, then forgets "
      'them', () {
    final n = _lived(StartConditions.of(Preset.taiga), 4, 0).nature;
    final [a, b, ...] = n.wildlife.kinds;
    final y = n.tally.thisYear..clear();
    y.sick
      ..[a] = Nature.toldDeaths
      ..[b] = Nature.toldDeaths - 1;
    y.starved[b] = Nature.toldDeaths;
    y.leftForWater[b] = 1;
    y.leftForLand[a] = 2;
    y.sickTrees = Nature.toldSickTrees;
    List<List<Object>> told(int year) => [
      for (final note in n.yearNotes(year)) [note.event, note.args],
    ];
    expect(told(7), [
      [
        ChronicleEvent.crowded,
        {'species': a.name, 'count': '3'},
      ],
      [
        ChronicleEvent.forestThick,
        {'trees': '40'},
      ],
      [
        ChronicleEvent.leftForWater,
        {'species': b.name, 'count': '1'},
      ],
      [
        ChronicleEvent.leftForLand,
        {'species': a.name, 'count': '2'},
      ],
      [
        ChronicleEvent.starved,
        {'species': b.name, 'count': '3'},
      ],
    ]);
    expect(told(8), isEmpty);

    // Fewer than the sketch told of: nothing.
    y.sick[a] = Nature.toldDeaths - 1;
    y.sickTrees = Nature.toldSickTrees - 1;
    expect(told(9), isEmpty);

    // Every hundredth year, the forest and the animals.
    expect(told(200), [
      [
        ChronicleEvent.century,
        {
          'forest': '${n.forest.share().round()}',
          'animals': '${n.wildlife.all.length}',
        },
      ],
    ]);
  });

  test("the year's counts are read back, and missing in an old world", () {
    final w = _lived(StartConditions.of(Preset.steppe), 2, 1);
    final s = w.nature.wildlife.kinds.first;
    w.nature.tally.thisYear
      ..sick[s] = 4
      ..sickTrees = 12;
    final json =
        jsonDecode(jsonEncode(w.nature.toJson())) as Map<String, Object?>;
    final back = Nature.fromJson(json, w.land, w.conditions);
    expect(back.tally.thisYear.sick, {s: 4});
    expect(back.tally.thisYear.sickTrees, 12);
    expect(jsonEncode(back.toJson()), jsonEncode(w.nature.toJson()));

    final old = Nature.fromJson(
      {...json}..remove('year'),
      w.land,
      w.conditions,
    );
    expect(old.tally.thisYear.sick, isEmpty);
    expect(old.tally.thisYear.sickTrees, 0);
  });

  test('the volcano wakes where lightning would strike', () {
    final w = _lived(_island, _wakeSeed, _wakeYears);
    final events = _events(w);
    expect(events, contains(ChronicleEvent.volcanoSmoke));
    expect(events, contains(ChronicleEvent.volcanoErupted));
    expect(events, contains(ChronicleEvent.ashFell));
    // Lightning lights no fire there; a hearth of its people may.
    expect([
      for (final e in w.chronicle.entries)
        if (e.event == ChronicleEvent.forestFire && e.args['cause'] != 'hearth')
          e.args,
    ], isEmpty);
  });

  test('other presets go on as before', () {
    // The hashes of the worlds of these seeds, 600 years into their life,
    // as the code before the volcano wrote them, chronicle and all, taken
    // again when only a grown tree's place went to a young one and again
    // when a she came to open land of only hes, when a fleeing animal
    // turned aside from water, when one leaving walked out side to side
    // with no rest on the way, when the thirsty went round a spur of rock,
    // when the crocodile came to wait at the water, when newcomers kept
    // off a cell of the edge they could not walk out of and when a hunter
    // going back to its place kept off a corner it could not walk to. The
    // jungle's seed
    // is the one whose lightning lights the forest early, in year 7, so
    // that ways of the animals changed later leave the fire in. People
    // never come to them: the hash is of a world before people were.
    const before = {
      Preset.taiga: (seed: 1, hash: 0x7df65fcb),
      Preset.jungle: (seed: 1, hash: 0xe24fff32),
    };
    for (final MapEntry(key: preset, value: (:seed, :hash)) in before.entries) {
      final w = _lived(StartConditions.of(preset), seed, 600, never: true);
      final json = w.toJson();
      expect(
        _events(w),
        contains(ChronicleEvent.forestFire),
        reason: '${preset.name}: lightning struck',
      );
      expect(
        (json['nature']! as Map<String, Object?>).containsKey('volcano'),
        isFalse,
        reason: preset.name,
      );
      // Meal and mouse-hunt times are new presentation state. Every pre-existing field,
      // including positions, hunger, the random state and chronicle, must
      // still match the old world after 600 years.
      final nature = json['nature']! as Map<String, Object?>;
      final wildlife = nature['wildlife']! as Map<String, Object?>;
      for (final animal in wildlife['all']! as List<Object?>) {
        (animal! as Map<String, Object?>)
          ..remove('feeding')
          ..remove('mousing');
      }
      expect(_hash(jsonEncode(json)), hash, reason: preset.name);
    }

    // Lands with no crater lake, the steppe with no mountains at all:
    // their volcano sleeps, read off the land, and writes nothing.
    for (final preset in [Preset.steppe, Preset.desert]) {
      final c = StartConditions.of(preset);
      final land = World.create(c, 1, size: WorldLand.baseSize).land;
      final n = Nature.start(land, c, WorldRandom(1));
      expect(n.volcano.phase, VolcanoPhase.quiet, reason: preset.name);
      expect(n.volcano.active, isFalse, reason: preset.name);
      final json = n.toJson();
      expect(json.containsKey('volcano'), isFalse, reason: preset.name);
      final back = Nature.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, Object?>,
        land,
        c,
      );
      expect(jsonEncode(back.toJson()), jsonEncode(json), reason: preset.name);
    }
  });

  test('nature relanded onto the same land writes as itself', () {
    final w = _lived(StartConditions.of(Preset.taiga), 4, 3);
    final n = w.nature;
    final back = n.reland(w.land);
    expect(back, isNot(same(n)));
    expect(back.tally, same(n.tally));
    expect(jsonEncode(back.toJson()), jsonEncode(n.toJson()));
  });

  test('nature relanded onto a dried stream drinks elsewhere', () {
    final w = _lived(StartConditions.of(Preset.taiga), 4, 3);
    final dried = [
      for (var i = 0; i < w.land.water.length; i++)
        if (w.land.inside[i] && w.land.water[i] == Water.stream) i,
    ];
    expect(dried, isNotEmpty, reason: 'the land has streams');
    final land = w.land.changed(water: {for (final i in dried) i: Water.none});
    final n = w.nature.reland(land);
    final map = n.map, n0 = map.size;
    for (final i in dried) {
      expect(w.nature.map.drinkable[i], isTrue, reason: 'stream $i');
      expect(map.drinkable[i], isFalse, reason: 'dry $i');
      expect(map.land[i], isTrue, reason: 'land $i');
    }
    bool byWater(int i) {
      final x = i % n0, y = i ~/ n0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final u = x + dx, v = y + dy;
          if (u < 0 || v < 0 || u >= n0 || v >= n0) continue;
          final j = v * n0 + u;
          if (map.drinkable[j] || map.sea[j]) return true;
        }
      }
      return false;
    }

    // Those that go to drink on a step, not with their group, nor still
    // drinking from before.
    final r = WorldRandom(7);
    var drank = 0;
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      final was = {
        for (final a in n.wildlife.all)
          if (a.drinking) a.id,
      };
      n.step(r);
      for (final a in n.wildlife.all) {
        if (!a.drinking || a.lead != null || was.contains(a.id)) continue;
        final i = a.y.floor() * n0 + a.x.floor();
        if (!map.land[i]) continue;
        drank++;
        expect(byWater(i), isTrue, reason: 'it drinks from water there is');
      }
    }
    n.year(4, r);
    expect(drank, greaterThan(0));
    expect(n.wildlife.all, isNotEmpty);
  });

  test('nature relanded onto fewer pieces of land reads on', () {
    final w = _lived(StartConditions.of(Preset.archipelago), 1, 2);
    final n = w.nature;
    // All the sea filled: the islands are one land.
    final land = w.land.changed(
      water: {
        for (var i = 0; i < w.land.water.length; i++)
          if (w.land.inside[i] && w.land.water[i] == Water.sea) i: Water.none,
      },
      ground: {
        for (var i = 0; i < w.land.water.length; i++)
          if (w.land.inside[i] && w.land.water[i] == Water.sea) i: Ground.sand,
      },
    );
    final after = n.reland(land);
    var fewer = 0;
    for (final s in n.wildlife.kinds) {
      final was = n.map.piecesFor(s.swim).cells.length;
      final now = after.map.piecesFor(s.swim).cells.length;
      if (now >= was) continue;
      fewer++;
      // A kind that lived on the last piece of the islands, now gone.
      n.wildlife.gone[s]!.pieces[was - 1] = 3;
    }
    expect(fewer, greaterThan(0), reason: 'some kind has fewer pieces');
    void piecesOnTheMap(Nature n) {
      for (final s in n.wildlife.kinds) {
        final count = n.map.piecesFor(s.swim).cells.length;
        bool on(int c) => c >= 0 && c < count;
        expect(
          n.wildlife.capBy[s]?.keys ?? const <int>[],
          everyElement(predicate(on)),
          reason: s.name,
        );
        expect(
          n.wildlife.gone[s]!.pieces.keys,
          everyElement(predicate(on)),
          reason: s.name,
        );
      }
    }

    final read = n.reland(land);
    piecesOnTheMap(read);
    piecesOnTheMap(
      Nature.fromJson(
        jsonDecode(jsonEncode(n.toJson())) as Map<String, Object?>,
        land,
        w.conditions,
      ),
    );
    final r = WorldRandom(3);
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      read.step(r);
    }
    read.year(3, r);
    piecesOnTheMap(read);
    expect(read.wildlife.all, isNotEmpty);
  });

  test('nature relanded keeps the pieces of land its kinds knew', () {
    final w = _lived(StartConditions.of(Preset.archipelago), 1, 2);
    final n = w.nature, size = w.land.size;
    final s = n.wildlife.kinds.firstWhere(
      (s) => n.map.piecesFor(s.swim).cells.length >= 4,
    );
    final old = n.map.piecesFor(s.swim);
    final count = old.cells.length;
    // Cells of each piece, in the order of the map.
    final cellsOf = [for (var k = 0; k < count; k++) <int>[]];
    for (var i = 0; i < old.id.length; i++) {
      if (old.id[i] >= 0) cellsOf[old.id[i]].add(i);
    }
    // An islet in the middle of the numbers joined to a piece before it
    // by a causeway over the sea, a row then a column.
    const islet = 2;
    final from = cellsOf[islet].first, to = cellsOf[0].first;
    final causeway = <int>{};
    var x = from % size, y = from ~/ size;
    while (x != to % size) {
      x += x < to % size ? 1 : -1;
      causeway.add(y * size + x);
    }
    while (y != to ~/ size) {
      y += y < to ~/ size ? 1 : -1;
      causeway.add(y * size + x);
    }
    final filled = [
      for (final i in causeway)
        if (w.land.water[i] == Water.sea) i,
    ];
    final land = w.land.changed(
      water: {for (final i in filled) i: Water.none},
      ground: {for (final i in filled) i: Ground.sand},
    );
    // The kind lived on the islet and on the piece after it: it is
    // waited for on the one, and lives on the other.
    final last = count - 1;
    n.wildlife.gone[s]!.pieces
      ..clear()
      ..[islet] = 30
      ..[0] = null
      ..[last] = 40
      ..[islet + 1] = 50;
    final after = n.reland(land);
    final now = after.map.piecesFor(s.swim);
    int newOf(int c) => now.id[cellsOf[c].first];
    expect(newOf(islet), newOf(0), reason: 'the islet joined piece 0');
    expect(now.cells.length, lessThan(count));
    final shifted = [
      for (var c = islet + 1; c < count; c++)
        if (newOf(c) != c) c,
    ];
    expect(shifted, isNotEmpty, reason: 'pieces after the islet renumbered');
    final pieces = after.wildlife.gone[s]!.pieces;
    expect(pieces, {
      newOf(0): null,
      newOf(last): 40,
      newOf(islet + 1): 50,
    }, reason: 'the same land, the islet one with piece 0');
    for (final c in after.wildlife.capBy[s]!.keys) {
      expect(c, inInclusiveRange(0, now.cells.length - 1));
    }
  });

  test('an old volcano fire still tells its own line', () {
    // A world of the island written before the volcano woke: the fire its
    // lightning lit was the volcano's, and nothing else was written of it.
    final w = _lived(_island, 2, 1);
    final n = w.nature;
    expect(_events(w), isNot(contains(ChronicleEvent.volcanoSmoke)));
    n.fire.strike(
      n.forest,
      n.wildlife,
      WorldRandom(1),
      cause: FireCause.volcano,
    );
    expect(n.fire.burning, isTrue);
    final json = jsonDecode(jsonEncode(n.toJson())) as Map<String, Object?>;
    expect(json.containsKey('volcano'), isFalse);
    expect((json['fire']! as Map<String, Object?>)['cause'], 'volcano');

    final old = Nature.fromJson(json, w.land, w.conditions);
    expect(old.fire.burning, isTrue);
    final r = WorldRandom(2);
    final notes = <NatureNote>[];
    for (var k = 0; old.fire.burning; k++) {
      expect(k, lessThan(Nature.stepsPerYear * 4), reason: 'the fire burns on');
      notes.addAll(old.step(r));
    }
    final fires = notes.whereType<FireNote>().toList();
    expect(fires, hasLength(1));
    expect(fires.single.cause, FireCause.volcano);
    expect(fires.single.trees, greaterThan(0));
    expect(notes.whereType<EruptionNote>(), isEmpty);
    expect(old.volcano.phase, VolcanoPhase.quiet);
  });
}
