import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/fire.dart';
import 'package:saqlume/world/sim/nature/forest.dart';
import 'package:saqlume/world/sim/nature/moves.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/nature_tally.dart';
import 'package:saqlume/world/sim/nature/pasture.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/nature/wildlife.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

final _lands = <StartConditions, WorldLand>{};

/// [c]'s nature from [seed]: land, start forest and pasture, no animals.
Nature _start(StartConditions c, int seed) {
  final land = _lands[c] ??= World.create(c, seed).land;
  return Nature.start(land, c, WorldRandom(seed * 7919 + 17));
}

/// [p]'s nature from [seed] with its first animals, and the random they
/// were drawn from.
({Nature n, WorldRandom r}) _arrived(Preset p, int seed) {
  final n = _start(StartConditions.of(p), seed);
  final r = WorldRandom(seed + 101);
  n.arrive(r);
  return (n: n, r: r);
}

/// JavaScript's `Math.round`, as the sketch counts.
int _round(double v) => (v + 0.5).floor();

/// The ends of the years [from] to [to] of [n], without the animals' steps
/// unless [steps]; [each] hears the notes of every year.
void _years(
  Nature n,
  WorldRandom r,
  int from,
  int to, {
  bool steps = false,
  void Function(int year, List<WildlifeNote> notes)? each,
}) {
  for (var y = from; y <= to; y++) {
    if (steps) {
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        n.step(r);
      }
    }
    final notes = n.year(y, r).whereType<WildlifeNote>().toList();
    each?.call(y, notes);
  }
}

/// The animals of kind [s], those leaving aside.
List<Creature> _of(Wildlife w, Species s) => [
  for (final a in w.all)
    if (a.species == s && !a.leaving) a,
];

/// Takes every animal of kind [s] out of the world.
void _removeAll(Wildlife w, Species s) => w.remove({
  for (final a in w.all)
    if (a.species == s) a,
});

/// A copy of [a] under a new number, following [a]'s leader or [a].
Creature _twin(Wildlife w, Creature a, {double? age, double? life}) {
  final b = Creature(
    id: w.newId(),
    species: a.species,
    x: a.x,
    y: a.y,
    home: a.home,
    age: age ?? a.age,
    life: life ?? a.life,
    lead: a.lead ?? a,
    female: !a.female,
  );
  w.add(b);
  return b;
}

/// Every number the animals keep between years, for a check that none is
/// NaN or infinite.
Iterable<double> _numbers(Wildlife w) sync* {
  for (final by in w.capBy.values) {
    yield* by.values;
  }
  yield* w.foodRatio.values;
  for (final v in w.per.values) {
    if (v != null) yield v;
  }
  for (final a in w.all) {
    yield* [a.x, a.y, a.tx, a.ty, a.age, a.life, a.hunger, a.thirst, a.rest];
  }
}

/// Everything of [n] that goes on from year to year, as JSON.
String _state(Nature n, WorldRandom r) => jsonEncode({
  'forest': n.forest.toJson(),
  'pasture': n.pasture.toJson(),
  'wildlife': n.wildlife.toJson(),
  'random': r.state,
});

void main() {
  test('the first animals come as many as the land holds', () {
    var total = 0;
    for (final p in Preset.values) {
      final (:n, r: _) = _arrived(p, 3);
      final w = n.wildlife;
      for (final s in [...w.grazers, ...w.hunters]) {
        final hunter = w.hunterOf(s) != null;
        final (lo, hi) = hunter ? (0.7, 0.9) : (0.8, 1.0);
        var least = 0, most = 0;
        for (final k in w.capBy[s]!.values) {
          least += _round(k * lo);
          most += _round(k * hi);
        }
        final got = w.count(s);
        total += got;
        expect(
          got,
          inInclusiveRange(least, most),
          reason: '${p.name} ${s.name}: ${w.capBy[s]}',
        );
      }
    }
    expect(total, greaterThan(15 * 100));
  });

  test('the floor holds on cut-off land', () {
    final (:n, r: _) = _arrived(Preset.archipelago, 3);
    final w = n.wildlife;
    final cells = n.map.size * n.map.size;
    var held = 0;
    for (final s in w.grazers) {
      if (w.grazerOf(s)!.dens == null) continue;
      final pieces = n.map.piecesFor(s.swim);
      final area = <int, double>{};
      for (var i = 0; i < cells; i++) {
        final c = pieces.id[i];
        if (c >= 0) area[c] = (area[c] ?? 0) + n.pasture.fit(s, i);
      }
      for (final MapEntry(key: c, value: a) in area.entries) {
        if (pieces.open[c] || a < Wildlife.floorLand) continue;
        expect(
          w.capBy[s]![c],
          greaterThanOrEqualTo(math.max(10, 2 * s.group.$1)),
          reason: '${s.name} on piece $c of $a cells',
        );
        held++;
      }
    }
    expect(held, greaterThan(5));
    final fox = n.map.piecesFor(0).largest;
    expect(w.capBy[Species.fox]![fox], greaterThanOrEqualTo(10));
    expect(w.count(Species.fox), greaterThanOrEqualTo(7));

    final (n: island, r: _) = _arrived(Preset.volcanicIsland, 3);
    final lizards = island.wildlife.capBy[Species.monitorLizard]!;
    expect(island.map.piecesFor(Species.monitorLizard.swim).open, [false]);
    expect(lizards[0], greaterThanOrEqualTo(10));
    expect(
      island.wildlife.count(Species.monitorLizard),
      greaterThanOrEqualTo(7),
    );
  });

  test('a bank kind holds the floor on a piece of a whole bank share', () {
    // Of cut-off land no preset gives a bank kind a whole share (the most,
    // 0.1, on the lakeland of seed 1); the open floor lifts the walruses
    // of the tundra and the hippos of the savanna.
    var lifted = 0;
    for (final p in [Preset.tundra, Preset.savanna, Preset.lakeland]) {
      final (:n, r: _) = _arrived(p, 3);
      final w = n.wildlife;
      for (final s in w.grazers) {
        if (w.grazerOf(s)!.dens != null) continue;
        final pieces = n.map.piecesFor(s.swim);
        for (final MapEntry(key: c, value: k) in w.capBy[s]!.entries) {
          if (k < 1) continue;
          final floor = w.floorOf(s, open: pieces.open[c]);
          expect(k, greaterThanOrEqualTo(floor), reason: '${s.name} on $c');
          if (k == floor) lifted++;
        }
      }
    }
    expect(lifted, greaterThanOrEqualTo(2));
  });

  test('on cut-off land hunters live only on the largest piece', () {
    // R34 and R42 of `docs/records/2026-10-27-world-nature-report.md`:
    // the islets of the delta fed ten lions and ten jackals each, then two
    // or three, which died out there for good; grazers keep their floor on
    // them.
    final (:n, r: _) = _arrived(Preset.delta, 1);
    final w = n.wildlife;
    final cells = n.map.size * n.map.size;
    var islets = 0, grazed = 0;
    for (final s in w.hunters) {
      final pieces = n.map.piecesFor(s.swim);
      for (final MapEntry(key: c, value: k) in w.capBy[s]!.entries) {
        if (pieces.open[c] || c == pieces.largest) continue;
        if (pieces.cells[c] < Wildlife.floorLand) continue;
        islets++;
        expect(
          k,
          0,
          reason: '${s.name} on piece $c of ${pieces.cells[c]} cells',
        );
      }
    }
    for (final s in w.grazers) {
      if (w.grazerOf(s)!.dens == null) continue;
      final pieces = n.map.piecesFor(s.swim);
      final area = <int, double>{};
      for (var i = 0; i < cells; i++) {
        final c = pieces.id[i];
        if (c >= 0) area[c] = (area[c] ?? 0) + n.pasture.fit(s, i);
      }
      for (final MapEntry(key: c, value: a) in area.entries) {
        if (pieces.open[c] || c == pieces.largest) continue;
        if (a < Wildlife.floorLand) continue;
        expect(w.capBy[s]![c], greaterThanOrEqualTo(w.floorOf(s, open: false)));
        grazed++;
      }
    }
    for (final a in w.all) {
      if (!a.species.hunter) continue;
      final pieces = n.map.piecesFor(a.species.swim);
      final c = w.pieceOf(a);
      expect(
        pieces.open[c] || c == pieces.largest,
        isTrue,
        reason: 'a ${a.species.name} on piece $c',
      );
    }
    expect(islets, greaterThan(2));
    expect(grazed, greaterThan(2));
  });

  test('rare mainland hunters get no floor', () {
    final (:n, r: _) = _arrived(Preset.steppe, 3);
    final w = n.wildlife;
    expect(w.count(Species.cheetah), greaterThan(0));
    expect(n.map.piecesFor(Species.cheetah.swim).open, everyElement(isTrue));
    // Fewer and fewer saigas, their main prey, until they feed less than
    // one: from half a cheetah on the floor would hold on cut-off land.
    final saiga = _of(w, Species.saiga);
    double? under;
    for (final a in saiga.reversed) {
      w.remove({a});
      final k = w.capacities()[Species.cheetah]!;
      if (k < 1) {
        under = k;
        break;
      }
    }
    expect(under, inExclusiveRange(0.5, 1));
  });

  test('hunters follow their prey of the last five years', () {
    final (:n, r: _) = _arrived(Preset.broadleaf, 3);
    final w = n.wildlife;
    final counts = {for (final s in w.grazers) s: w.count(s)};
    w.history.clear();
    final now = w.capacities()[Species.wolf]!;
    expect(now, greaterThan(1));
    // Five years of twice the prey of now, after two years of a hundred
    // times it that are too long ago: the wolves follow (1 + 5 * 2) / 6 of
    // the prey of now.
    w.history
      ..addAll([
        for (var y = 0; y < 2; y++)
          {
            for (final MapEntry(:key, :value) in counts.entries)
              key: 100 * value,
          },
      ])
      ..addAll([
        for (var y = 0; y < Wildlife.historyYears; y++)
          {for (final MapEntry(:key, :value) in counts.entries) key: 2 * value},
      ]);
    expect(w.capacities()[Species.wolf], closeTo(now * 11 / 6, 1e-9));
  });

  test('a herd larger than 1.3 of its size splits', () {
    final (:n, :r) = _arrived(Preset.broadleaf, 3);
    final w = n.wildlife;
    const s = Species.redDeer;
    final lead = _of(w, s).firstWhere((a) => a.lead == null);
    w.remove({
      for (final a in _of(w, s))
        if (!identical(a, lead) && !identical(a.lead, lead)) a,
    });
    // Past 1.3 of the largest herd of 12, under what the land feeds.
    while (_of(w, s).length < 17) {
      _twin(w, lead, age: 4);
    }
    final herd = _of(w, s);
    expect(w.capacities()[s], greaterThan(17));
    w.year(1, r);
    final members = [
      for (final a in w.all)
        if (identical(a, lead) || identical(a.lead, lead)) a,
    ];
    expect(members.length, lessThanOrEqualTo(12 * 1.3));
    final heads = [
      for (final a in herd)
        if (!identical(a, lead) && a.lead == null) a,
    ];
    expect(heads, hasLength(1));
    final split = [
      for (final a in herd)
        if (identical(a, heads.single) || identical(a.lead, heads.single)) a,
    ];
    // The leader keeps the first half of its followers, rounded up.
    expect(split, hasLength(8));
    for (final a in herd) {
      expect(w.all, contains(a));
    }
  });

  test('too many sicken, the oldest and youngest first', () {
    final (:n, :r) = _arrived(Preset.broadleaf, 3);
    final w = n.wildlife;
    const s = Species.redDeer;
    final piece = w.pieceOf(_of(w, s).first);
    w.remove({
      for (final a in _of(w, s))
        if (w.pieceOf(a) != piece) a,
    });
    final k = w.capacities()[s]!;
    final first = _of(w, s);
    for (var j = 0; _of(w, s).length < (2 * k).round(); j++) {
      // Ages from newborn to old, none past its life within the year.
      _twin(w, first[j % first.length], age: (j * 2.3) % 17, life: 30);
    }
    final before = _of(w, s);
    final nc = before.length;
    w.year(1, r);
    final kc = w.capBy[s]![piece]!;
    expect(nc, greaterThan(kc * 1.3));
    final died = [
      for (final a in before)
        if (!w.all.contains(a)) a,
    ];
    final lived = [
      for (final a in before)
        if (w.all.contains(a)) a,
    ];
    final extra = math.min(nc - 2, ((nc - kc) * 0.5).ceil());
    expect(died, hasLength(extra));
    expect(n.tally.sick[s], extra);
    // Farthest from the middle of life first, give or take a little.
    double off(Creature a) => (a.age - s.life / 2).abs();
    final leastDead = died.map(off).reduce(math.min);
    final mostAlive = lived.map(off).reduce(math.max);
    expect(leastDead, greaterThanOrEqualTo(mostAlive - 0.5));
  });

  test('animals off the land as the year ends are not thinned', () {
    final (:n, :r) = _arrived(Preset.broadleaf, 3);
    final w = n.wildlife;
    const s = Species.redDeer;
    final size = n.map.size;
    final sea = n.map.land.indexOf(false);
    expect(sea, isNot(-1), reason: 'the map needs a water cell');
    final (x, y) = (sea % size, sea ~/ size);
    final first = _of(w, s).first;
    final swimming = [
      for (var j = 0; j < 8; j++) _twin(w, first, age: 3, life: 30),
    ];
    // Each its own leader, so that no herd split sends one home to land.
    for (final a in swimming) {
      a
        ..x = x + 0.5
        ..y = y + 0.5
        ..home = (x, y)
        ..lead = null;
      expect(w.pieceOf(a), -1);
    }
    w.year(1, r);
    for (final a in swimming) {
      expect(w.all, contains(a));
    }
    expect(n.tally.sick[s], isNull);
  });

  test('a lost kind comes back from beyond the edge in 6 to 18 years', () {
    for (final seed in [1, 2, 3]) {
      final n = _start(StartConditions.of(Preset.broadleaf), 3);
      final r = WorldRandom(seed);
      n.arrive(r);
      final w = n.wildlife;
      _removeAll(w, Species.roeDeer);
      int? came;
      _years(
        n,
        r,
        1,
        25,
        each: (y, _) {
          if (came == null && w.count(Species.roeDeer) > 0) came = y;
        },
      );
      // Missed at the end of year 1, back 6 to 18 years later.
      expect(came, isNotNull, reason: 'seed $seed');
      expect(came! - 1, inInclusiveRange(6, 18), reason: 'seed $seed');
      expect(w.count(Species.roeDeer), greaterThanOrEqualTo(2));
    }
  });

  test('the chronicle hears of a kind the year its last went', () {
    const s = Species.seal;
    var (:n, :r) = _arrived(Preset.tundra, 3);
    var w = n.wildlife;
    expect(w.count(s), greaterThan(0));
    _removeAll(w, s);
    final cells = n.map.size * n.map.size;
    void fence(bool closed) {
      for (var i = 0; i < cells; i++) {
        if (n.map.coast[i]) n.pasture.closed[i] = closed;
      }
      n.pasture.findDrink();
    }

    fence(true);
    final heard = <(int, WildlifeNote)>[];
    void hear(int y, List<WildlifeNote> notes) {
      for (final note in notes) {
        if (note.species == s) heard.add((y, note));
      }
    }

    _years(n, r, 1, 25, each: hear);
    expect(w.capBy[s]!.values.fold(0.0, (a, b) => a + b), 0);
    expect(heard, [(1, const WildlifeNote.gone(s))]);
    fence(false);
    int? came;
    _years(
      n,
      r,
      26,
      50,
      each: (y, notes) {
        hear(y, notes);
        if (came == null && w.count(s) > 0) came = y;
      },
    );
    expect(came, isNotNull);
    expect(heard, [
      (1, const WildlifeNote.gone(s)),
      (came!, const WildlifeNote.back(s)),
    ]);

    // Back soon: the chronicle hears of it all the same, once each.
    (:n, :r) = _arrived(Preset.tundra, 3);
    w = n.wildlife;
    _removeAll(w, s);
    w.gone[s]!.back = 10;
    heard.clear();
    _years(n, r, 1, 9, each: hear);
    expect(w.count(s), 0);
    came = null;
    _years(
      n,
      r,
      10,
      30,
      each: (y, notes) {
        hear(y, notes);
        if (came == null && w.count(s) > 0) came = y;
      },
    );
    expect(came, isNotNull);
    expect(heard, [
      (1, const WildlifeNote.gone(s)),
      (came!, const WildlifeNote.back(s)),
    ]);
  });

  test('newcomers of a kind that never lived here make it one that did', () {
    // They come at the end of a year, after the count: dead before the
    // next, they would leave the kind one the chronicle never hears of.
    const s = Species.seal;
    final (:n, :r) = _arrived(Preset.tundra, 3);
    final w = n.wildlife;
    _removeAll(w, s);
    // As if the first animals had brought no seal at all.
    w.gone[s] = Gone();
    int? came;
    final heard = <(int, WildlifeNote)>[];
    for (var y = 1; y <= 30 && came == null; y++) {
      for (final note in n.year(y, r).whereType<WildlifeNote>()) {
        if (note.species == s) heard.add((y, note));
      }
      if (w.count(s) > 0) came = y;
    }
    expect(came, isNotNull);
    expect(heard, isEmpty, reason: 'never told gone, so never told back');
    expect(w.gone[s]!.seen, isTrue);
    // All of them die before the next count: the chronicle hears of it.
    _removeAll(w, s);
    final notes = n.year(came! + 1, r).whereType<WildlifeNote>();
    expect(notes.where((note) => note.species == s), [
      const WildlifeNote.gone(s),
    ]);
  });

  test('a kind with no way from the edge never comes back', () {
    final (:n, :r) = _arrived(Preset.archipelago, 3);
    final w = n.wildlife;
    expect(w.count(Species.fox), greaterThan(0));
    _removeAll(w, Species.fox);
    final heard = <WildlifeNote>[];
    // Told once that it is gone, once that it never comes back.
    _years(n, r, 1, 25, each: (_, notes) => heard.addAll(notes));
    expect(heard.where((note) => note.species == Species.fox), [
      const WildlifeNote.gone(Species.fox),
      const WildlifeNote.neverBack(Species.fox),
    ]);
    expect(w.count(Species.fox), 0);
  });

  test('a kind gone from a cut-off piece it lived on swims back there', () {
    // Archipelago seed 3: rabbits on island 0, cut off, with no fox.
    const s = Species.rabbit, c = 0;
    var (:n, :r) = _arrived(Preset.archipelago, 3);
    final m = n.map, p = m.piecesFor(s.swim);
    expect(p.open[c], isFalse);
    expect(s.swim, 0, reason: 'a kind that swims no water');
    bool there(Creature a) =>
        a.species == s && p.id[a.y.floor() * m.size + a.x.floor()] == c;
    _years(n, r, 1, 2);
    expect(n.wildlife.all.where(there), isNotEmpty);
    n.wildlife.remove({...n.wildlife.all.where(there)});
    expect(n.wildlife.count(s), greaterThan(0), reason: 'they live elsewhere');
    final swam = <int>{}, seen = <int>{};
    int? set, came;
    var wet = false, read = false, mixed = false;
    for (var y = 3; y <= 3 + 18 + Wildlife.crossYears && came == null; y++) {
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        n.step(r);
        for (final a in n.wildlife.all) {
          if (a.crossing == null || a.species != s) continue;
          if (!m.land[a.y.floor() * m.size + a.x.floor()]) wet = true;
        }
      }
      for (final a in n.wildlife.all.where(there)) {
        came ??= y;
        seen.add(a.id);
      }
      n.year(y, r);
      final going = [
        for (final a in n.wildlife.all)
          if (a.species == s && a.crossing != null) a,
      ];
      if (going.isNotEmpty && set == null) {
        set = y;
        // Of those that stay where the group sets out from, two at least,
        // none of them leaving; nor any of the group.
        final (fx, fy) = going.first.crossing!.from;
        final from = p.id[fy * m.size + fx];
        final stay = n.wildlife.all.where(
          (a) =>
              a.species == s &&
              a.crossing == null &&
              !a.leaving &&
              p.id[a.y.floor() * m.size + a.x.floor()] == from,
        );
        expect(stay.length, greaterThanOrEqualTo(2));
        expect(going.where((a) => a.leaving), isEmpty);
        // Both sexes set out where both are grown within reach of the shore.
        final steps = n.wildlife.shoreSteps(s, (fx, fy));
        final reach = (s.speed * 1.3 * Nature.secondsPerYear * 2).floor();
        mixed =
            {
              for (final a in [...stay, ...going])
                if (a.age >= 1 &&
                    a.life - a.age >= Wildlife.crossLife &&
                    steps[a.y.floor() * m.size + a.x.floor()] <= reach)
                  a.female,
            }.length ==
            2;
        expect(going.map((a) => a.female).toSet().length, mixed ? 2 : 1);
      }
      for (final a in going) {
        swam.add(a.id);
        final (tx, ty) = a.crossing!.to;
        expect(p.id[ty * m.size + tx], c);
      }
      if (set != null && !read) {
        // Read back on their way.
        final before = jsonEncode(n.wildlife.toJson());
        n = Nature.fromJson(
          jsonDecode(jsonEncode(n.toJson())) as Map<String, Object?>,
          _lands[StartConditions.of(Preset.archipelago)]!,
          n.wildlife.conditions,
        );
        r = WorldRandom.fromState(r.state);
        expect(jsonEncode(n.wildlife.toJson()), before);
        read = true;
      }
    }
    // 6 to 18 years after the year their last there went, the third, a
    // group sets out and swims over within its years.
    expect(set, inInclusiveRange(3 + 6, 3 + 18));
    expect(came, inInclusiveRange(set! + 1, set + Wildlife.crossYears));
    expect(wet, isTrue, reason: 'they crossed the water');
    expect(seen, isNotEmpty);
    expect(swam.containsAll(seen), isTrue, reason: 'none dropped from the air');
    final group = n.wildlife.all.where((a) => swam.contains(a.id)).toList();
    expect(group, isNotEmpty);
    // Seed 3 sends three males: the grown females of island 1 have less
    // than two years left. Rabbits, a herd kind, breed all the same.
    expect(mixed, isFalse);
  });

  test(
    'a group that would swim over all of one sex takes one of the other',
    () {
      // Archipelago seed 3, as above: rabbits gone from island 0 swim back
      // there. Of the grown ones in reach of the shore the nearest set out;
      // all of one sex, the last of them gives way to the nearest of the
      // other.
      const s = Species.rabbit, c = 0;
      ({Nature n, WorldRandom r, bool Function(Creature) there}) start() {
        final (:n, :r) = _arrived(Preset.archipelago, 3);
        final m = n.map, p = m.piecesFor(s.swim);
        bool there(Creature a) =>
            a.species == s && p.id[a.y.floor() * m.size + a.x.floor()] == c;
        _years(n, r, 1, 2);
        n.wildlife.remove({...n.wildlife.all.where(there)});
        return (n: n, r: r, there: there);
      }

      List<Creature> going(Nature n) => [
        for (final a in n.wildlife.all)
          if (a.species == s && a.crossing != null) a,
      ];

      // The year a group sets out, and the cell it sets out from.
      var (:n, :r, there: _) = start();
      int? set;
      (int, int)? from;
      for (var y = 3; y <= 3 + 18 && set == null; y++) {
        _years(n, r, y, y, steps: true);
        final g = going(n);
        if (g.isNotEmpty) (set, from) = (y, g.first.crossing!.from);
      }
      expect(set, isNotNull);
      final (fx, fy) = from!;

      // That year again, but the grown ones in reach are all males but the
      // one farthest from the shore.
      (:n, :r, there: _) = start();
      _years(n, r, 3, set! - 1, steps: true);
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        n.step(r);
      }
      final m = n.map, p = m.piecesFor(s.swim);
      final steps = n.wildlife.shoreSteps(s, (fx, fy));
      final reach = (s.speed * 1.3 * Nature.secondsPerYear * 2).floor();
      int to(Creature a) => steps[a.y.floor() * m.size + a.x.floor()];
      final fit = [
        for (final a in n.wildlife.all)
          if (a.species == s &&
              !a.leaving &&
              p.id[a.y.floor() * m.size + a.x.floor()] ==
                  p.id[fy * m.size + fx] &&
              a.age >= 1 &&
              a.life - a.age >= Wildlife.crossLife + 1 &&
              to(a) <= reach)
            a,
      ]..sort((a, b) => to(a).compareTo(to(b)));
      expect(fit.length, greaterThanOrEqualTo(3));
      for (final a in fit) {
        a.female = false;
      }
      final she = fit.last..female = true;
      n.year(set, r);
      final g = going(n);
      expect(g, isNotEmpty);
      expect(g.where((a) => a.female), [she]);
      expect(g.where((a) => !a.female), isNotEmpty);
    },
  );

  test('the floor of a cut-off piece falls off by a little a cell', () {
    // Archipelago seed 3: each island feeds at least ten rabbits. Fencing
    // its fit cells one by one takes the floor away a cell at a time, not
    // all at once at forty cells; at twenty-five, as in a bad stretch of
    // a small wooded island, it still feeds a pair.
    const s = Species.rabbit;
    final (:n, r: _) = _arrived(Preset.archipelago, 3);
    final w = n.wildlife, m = n.map, p = m.piecesFor(s.swim);
    w.capacities();
    final c = [
      for (final MapEntry(:key, :value) in w.capBy[s]!.entries)
        if (!p.open[key] && value >= 10) key,
    ].first;
    final cells = [
      for (var i = 0; i < m.size * m.size; i++)
        if (p.id[i] == c && n.pasture.fit(s, i) > 0) i,
    ];
    var last = w.capBy[s]![c]!, fell = 0.0;
    var below = false;
    double? bad;
    for (final i in cells) {
      n.pasture.closed[i] = true;
      w.capacities();
      final now = w.capBy[s]![c] ?? 0;
      fell = math.max(fell, last - now);
      last = now;
      final fit = cells.fold(0.0, (v, j) => v + n.pasture.fit(s, j));
      if (fit <= 25) bad ??= now;
      if (fit < Wildlife.floorFrom) {
        // Under twenty cells no floor: as many as the land feeds alone.
        below = true;
        expect(now, lessThan(1));
      }
    }
    expect(below, isTrue);
    expect(last, 0);
    expect(bad, greaterThanOrEqualTo(2));
    // A cell is worth half of one of the floor's ten at most.
    expect(fell, lessThanOrEqualTo(0.5 + 1e-9));
  });

  test('a cut-off kind gone from the world comes back onto its island', () {
    // Archipelago seed 3: the foxes live on island 5 alone, cut off, so no
    // newcomer comes over the edge for them.
    const s = Species.fox;
    var (:n, :r) = _arrived(Preset.archipelago, 3);
    _years(n, r, 1, 1);
    final w = n.wildlife;
    _removeAll(w, s);
    _years(n, r, 2, 3);
    expect(w.gone[s]!.pieces, {5: null});
    // Read back with what it remembers of its island.
    n = Nature.fromJson(
      jsonDecode(jsonEncode(n.toJson())) as Map<String, Object?>,
      _lands[StartConditions.of(Preset.archipelago)]!,
      w.conditions,
    );
    r = WorldRandom.fromState(r.state);
    final heard = <(int, WildlifeNote)>[];
    _years(
      n,
      r,
      4,
      25,
      each: (y, notes) {
        for (final note in notes) {
          if (note.species == s) heard.add((y, note));
        }
      },
    );
    final p = n.map.piecesFor(s.swim);
    final back = n.wildlife.all.where((a) => a.species == s).toList();
    expect(back, isNotEmpty);
    expect(back.map((a) => a.female).toSet(), {true, false});
    expect(
      back.map((a) => p.id[a.y.floor() * n.map.size + a.x.floor()]).toSet(),
      {5},
    );
    expect(heard.single.$2, const WildlifeNote.back(s));
    expect(heard.single.$1, inInclusiveRange(2 + 6, 2 + 18));
  });

  test('a cut-off lone kind left with no female gets her back', () {
    // A plague left three males of the monitor lizards on the volcanic
    // island, seed 4: no young came, they aged 20 years and more, and the
    // kind stood again only at 48
    // (`docs/records/2026-10-31-lone-males-report.md`).
    const s = Species.monitorLizard;
    final (:n, :r) = _arrived(Preset.volcanicIsland, 3);
    _years(n, r, 1, 1);
    final w = n.wildlife;
    expect(n.map.piecesFor(s.swim).open, [false]);
    final shes = _of(w, s).where((a) => a.female).toSet();
    expect(shes, isNotEmpty);
    w.remove(shes);
    final males = _of(w, s);
    expect(males, isNotEmpty);
    int? sheBack;
    _years(
      n,
      r,
      2,
      21,
      each: (y, _) {
        if (sheBack == null && _of(w, s).any((a) => a.female)) sheBack = y;
      },
    );
    expect(sheBack, inInclusiveRange(2 + 6, 2 + 18));
    // The males still alive got their mates, not a new kind of their own.
    expect(_of(w, s).where(males.contains), isNotEmpty);
  });

  test('a kind that never lived here and finds no way in is not told', () {
    final (:n, :r) = _arrived(Preset.archipelago, 3);
    final w = n.wildlife;
    _removeAll(w, Species.fox);
    // As if the first animals had brought no fox at all.
    w.gone[Species.fox] = Gone();
    final heard = <WildlifeNote>[];
    _years(n, r, 1, 25, each: (_, notes) => heard.addAll(notes));
    expect(heard.where((note) => note.species == Species.fox), isEmpty);
    expect(w.gone[Species.fox]!.lost, isTrue);
    expect(w.count(Species.fox), 0);
  });

  test('whether a missing kind lived here is read back', () {
    for (final seen in [false, true]) {
      final (:n, :r) = _arrived(Preset.archipelago, 3);
      final w = n.wildlife;
      _removeAll(w, Species.fox);
      w.gone[Species.fox] = Gone(seen: seen);
      _years(n, r, 1, 2);
      final back = Nature.fromJson(
        jsonDecode(jsonEncode(n.toJson())) as Map<String, Object?>,
        _lands[StartConditions.of(Preset.archipelago)]!,
        w.conditions,
      );
      final r2 = WorldRandom.fromState(r.state);
      expect(back.wildlife.gone[Species.fox]!.seen, seen);
      // No way leads in: of a fox that lived here the chronicle hears it
      // never comes back, of one that never did nothing.
      bool fox(WildlifeNote note) => note.species == Species.fox;
      final heard = <WildlifeNote>[], heardBack = <WildlifeNote>[];
      for (var y = 3; y <= 25; y++) {
        heard.addAll(n.year(y, r).whereType<WildlifeNote>().where(fox));
        heardBack.addAll(back.year(y, r2).whereType<WildlifeNote>().where(fox));
      }
      expect(heardBack, heard, reason: 'seen: $seen');
      expect(heard, seen ? [WildlifeNote.neverBack(Species.fox)] : isEmpty);
    }
  });

  test('the chronicle hears nothing of a kind that never lived here', () {
    final worlds = [
      for (final p in Preset.values)
        (
          StartConditions(
            preset: p,
            water: Amount.less,
            forest: Amount.less,
            mountains: Amount.less,
            ores: const {},
          ),
          3,
        ),
      for (final seed in [1, 2, 3, 4, 5])
        (StartConditions.of(Preset.tundra), seed),
    ];
    final never = <String>[];
    for (final (c, seed) in worlds) {
      final land = World.create(c, seed).land;
      final n = Nature.start(land, c, WorldRandom(seed * 7919 + 17));
      final r = WorldRandom(seed + 101);
      n.arrive(r);
      final w = n.wildlife;
      final lived = <Species>{};
      void look() => lived.addAll([
        for (final s in w.kinds)
          if (w.count(s) > 0) s,
      ]);
      final heard = <WildlifeNote>[];
      look();
      for (var y = 1; y <= 30; y++) {
        heard.addAll(n.year(y, r).whereType<WildlifeNote>());
        look();
      }
      final where = '${c.preset.name} seed $seed';
      for (final s in w.kinds) {
        if (lived.contains(s)) continue;
        never.add('$where ${s.name}');
        expect(
          heard.where((note) => note.species == s),
          isEmpty,
          reason: '$where: ${s.name} never lived here',
        );
      }
    }
    // The case means something only if some kind never came.
    expect(never, isNotEmpty);
  });

  test('a kind with no land of its own is simply absent', () {
    // The sparse tundra has no sea: no seal, walrus or polar bear.
    var absent = 0;
    for (final p in Preset.values) {
      final c = StartConditions(
        preset: p,
        water: Amount.less,
        forest: Amount.less,
        mountains: Amount.less,
        ores: const {},
      );
      final n = _start(c, 3);
      final r = WorldRandom(11);
      n.arrive(r);
      final w = n.wildlife;
      final none = [
        for (final s in [...w.grazers, ...w.hunters])
          if (w.capBy[s]!.values.every((k) => k == 0)) s,
      ];
      absent += none.length;
      _years(n, r, 1, 50, steps: true);
      expect(() => jsonEncode(w.toJson()), returnsNormally, reason: p.name);
      expect(_numbers(w).every((v) => v.isFinite), isTrue, reason: p.name);
      for (final s in none) {
        expect(w.count(s), 0, reason: '${p.name} ${s.name}');
      }
    }
    expect(absent, greaterThanOrEqualTo(3));
  });

  test('on cut-off land the lone kinds keep both sexes', () {
    // Without the island's rules two of these four die out within the 200
    // years, all male. With them a year now and then still finds the
    // island's she-foxes all young: one year in about 4000.
    for (final seed in [3, 4, 5, 6]) {
      final n = _start(StartConditions.of(Preset.archipelago), 3);
      final r = WorldRandom(seed + 101);
      n.arrive(r);
      final w = n.wildlife;
      var years = 0;
      final without = <String>[];
      _years(
        n,
        r,
        1,
        200,
        steps: true,
        each: (y, _) {
          final foxes = _of(w, Species.fox);
          if (foxes.isEmpty) return;
          years++;
          if (!foxes.any((a) => a.female && a.age >= 2)) {
            without.add('year $y: ${foxes.length} foxes');
          }
        },
      );
      expect(years, 200, reason: 'seed $seed');
      expect(
        without.length,
        lessThanOrEqualTo(1),
        reason: 'seed $seed: $without',
      );
    }
  });

  test('a she comes over the edge to open land of only hes', () {
    // Not thin, such land got no newcomer: on the tundra with less of all,
    // seed 1, the foxes aged out all male and were gone 14 years.
    var came = 0;
    for (var seed = 1; seed <= 20; seed++) {
      final (:n, r: _) = _arrived(Preset.tundra, 3);
      final w = n.wildlife;
      final foxes = _of(w, Species.arcticFox);
      for (final a in foxes) {
        a.female = false;
      }
      final k = w.capacities()[Species.arcticFox]!;
      expect(foxes.length, greaterThanOrEqualTo(k * 0.6), reason: '$k');
      w.year(1, WorldRandom(seed));
      if (_of(w, Species.arcticFox).any((a) => a.female)) came++;
    }
    // A newcomer comes at 0.3 a year.
    expect(came, inInclusiveRange(2, 12));
  });

  test('the animals read back go on as the ones that were written', () {
    final (:n, :r) = _arrived(Preset.broadleaf, 3);
    _years(n, r, 1, 5, steps: true);
    final land = _lands[StartConditions.of(Preset.broadleaf)]!;
    final c = n.wildlife.conditions;
    final json = jsonDecode(_state(n, r)) as Map<String, Object?>;
    final forest = Forest.fromJson(
      json['forest']! as Map<String, Object?>,
      land,
      c,
      n.map,
    );
    final pasture = Pasture.fromJson(
      json['pasture']! as Map<String, Object?>,
      land,
      c,
      n.map,
      forest,
    );
    final tally = NatureTally();
    final w = Wildlife.fromJson(
      json['wildlife']! as Map<String, Object?>,
      n.map,
      pasture,
      forest,
      c,
      tally,
    );
    final r2 = WorldRandom.fromState(json['random']! as int);
    String state() => jsonEncode({
      'forest': forest.toJson(),
      'pasture': pasture.toJson(),
      'wildlife': w.toJson(),
      'random': r2.state,
    });
    expect(state(), _state(n, r));
    // The copy steps as Nature does, lightning and fire too.
    final fire = Fire();
    for (var y = 6; y <= 10; y++) {
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        n.step(r);
        fire.step(forest, pasture, w, Nature.stepSeconds, r2);
        pasture.regrow(Nature.stepSeconds);
        stepCreatures(w, Nature.stepSeconds, r2);
      }
      n.year(y, r);
      forest.year(r2, pasture.graze, tally);
      pasture.year(forest);
      w.year(y, r2);
      keepOffTrunks(w);
      if (Fire.lightning(y, w.spec, c.hasFire, r2)) fire.strike(forest, w, r2);
      expect(state(), _state(n, r), reason: 'year $y');
    }
  });
}
