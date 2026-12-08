import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/fire.dart';
import 'package:saqlume/world/sim/nature/forest.dart';
import 'package:saqlume/world/sim/nature/moves.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/stream_beds.dart';
import 'package:saqlume/world/sim/nature/volcano.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

StartConditions _island(Amount water) {
  final c = StartConditions.of(Preset.volcanicIsland);
  return StartConditions(preset: c.preset, water: water, ores: c.ores);
}

/// Every world the cases run over: both water levels, seeds 1 to 10.
void _eachWorld(
  void Function(WorldLand land, bool lake, int seed, Amount water) body,
) {
  for (final water in [Amount.usual, Amount.less]) {
    final c = _island(water);
    final lake = c.spec.water.of(c.water).craterLake;
    for (var seed = 1; seed <= 10; seed++) {
      body(World.create(c, seed).land, lake, seed, water);
    }
  }
}

/// The path of a tongue from [from]: the cells it passes, and the cell it
/// stopped at, water that stops lava ([stopsLava]), or null at a dip.
({List<int> cells, int? next}) _tongue(
  WorldLand land,
  int from,
  int seed,
  Set<int> crater,
) {
  final steps = descent(land, crater);
  final r = WorldRandom(seed);
  final cells = [from];
  while (true) {
    final next = downhill(land, steps, cells.last, r, crater: crater);
    if (next == null || stopsLava(land.water[next])) {
      return (cells: cells, next: next);
    }
    cells.add(next);
  }
}

/// The crater cells lava keeps out of, and the rim it starts from.
(Set<int>, List<int>) _crater(WorldLand land, bool lake) {
  final cells = craterOf(land, lake: lake);
  final rim = craterRim(land, cells);
  return (craterCore(cells, rim), rim);
}

/// A live volcanic island stepping as nature will step it: the nature of
/// [_Isle.of] and its volcano, each step in the order of [Nature.step]
/// (the fire, the volcano, the grass, the animals), the note of the fire
/// the lava lit going to the volcano, and a year at the end of every
/// [Nature.stepsPerYear] steps.
final class _Isle {
  _Isle(this.n, this.v, this.r, this.land);

  /// The island of [seed] and [water], after a year of its first animals,
  /// or of none where not [animals].
  factory _Isle.of(
    int seed, {
    Amount water = Amount.usual,
    bool animals = true,
  }) {
    final c = _island(water);
    final land = _lands[(water, seed)] ??= World.create(c, seed).land;
    final n = Nature.start(land, c, WorldRandom(seed * 7919 + 17));
    final r = WorldRandom(seed + 101);
    if (animals) n.arrive(r);
    final isle = _Isle(n, Volcano.start(land, c), r, land);
    for (var k = 0; k < Nature.stepsPerYear; k++) {
      isle.step();
    }
    return isle;
  }

  final Nature n;
  final Volcano v;
  final WorldRandom r;
  final WorldLand land;
  int steps = 0;
  int year = 1;

  Forest get forest => n.forest;

  /// Every note told so far.
  final notes = <NatureNote>[];

  /// One step, [between] the fire's and the volcano's; and the year's end
  /// when it is due, unless not [years]. The notes of the step.
  List<NatureNote> step({bool years = true, void Function()? between}) {
    final dt = Nature.stepSeconds;
    final fire = n.fire.step(n.forest, n.pasture, n.wildlife, dt, r);
    final got = <NatureNote>[];
    if (fire != null && fire.cause == FireCause.volcano && v.awaitsFire) {
      v.takeFire(fire);
    } else if (fire != null) {
      got.add(fire);
    }
    between?.call();
    got.addAll(v.step(n.forest, n.pasture, n.wildlife, n.fire, dt, r));
    n.pasture.regrow(dt);
    stepCreatures(n.wildlife, dt, r);
    if (++steps % Nature.stepsPerYear == 0 && years) _year();
    notes.addAll(got);
    return got;
  }

  /// The end of a year as [Nature.year] has it, but for lightning: on the
  /// island that always has fire it would light the volcano's old fires,
  /// and these cases look at the volcano's own.
  void _year() {
    final y = year++;
    n.forest.year(r, n.pasture.graze, n.tally);
    n.pasture.year(n.forest);
    n.wildlife.year(y, r);
    keepOffTrunks(n.wildlife);
    n.yearNotes(y);
  }

  /// The volcano wakes at once and erupts; steps until it sleeps again.
  void erupt({bool years = true, void Function()? between}) {
    expect(v.wake(n.wildlife, n.pasture, r, now: true), isNotNull);
    for (var k = 0; v.phase != VolcanoPhase.quiet; k++) {
      expect(k, lessThan(20 * Nature.stepsPerYear), reason: 'it never slept');
      step(years: years, between: between);
    }
  }
}

final _lands = <(Amount, int), WorldLand>{};

/// The island of [seed] and [water] living, a few ticks into its life.
World _living(int seed, {Amount water = Amount.usual}) {
  final w = World.create(_island(water), seed);
  while (w.phase != WorldPhase.life) {
    w.step();
  }
  for (var k = 0; k < 7; k++) {
    w.step();
  }
  return w;
}

/// [w] erupts at once and goes on until its volcano sleeps and no fire
/// burns; [each] after every tick.
void _eruptOut(World w, {void Function()? each}) {
  w.erupt();
  for (
    var k = 0;
    w.nature.volcano.phase != VolcanoPhase.quiet || w.nature.fire.burning;
    k++
  ) {
    expect(k, lessThan(3 * World.ticksPerYear), reason: 'it never slept');
    w.step();
    each?.call();
  }
}

/// The bed cells of [beds] under stone in [w], or held by people there
/// ([Pasture.closed], [Forest.taken]): no water comes to either.
Set<int> _buried(World w, StreamBeds beds) => {
  for (final i in beds.cells)
    if (w.nature.forest.lava[i] > 0 || _held(w, i)) i,
};

/// Whether people hold cell [i] of [w].
bool _held(World w, int i) =>
    w.nature.pasture.closed[i] || w.nature.forest.taken[i];

/// The water the volcano of [w] remembers, cell by cell.
Map<int, String> _remembered(World w) {
  final was = w.nature.volcano.toJson()['was'] as List<Object?>? ?? const [];
  return {
    for (var k = 0; k < was.length; k += 2)
      was[k]! as int: was[k + 1]! as String,
  };
}

/// Checks that the land of [w] is [first], the land it was made with, but
/// for its beds as the stone on them leaves them: a buried cell no water,
/// every other bed cell its first water, the stream running on under the
/// stone; the land lava built at the sea meadow, no water or a stream
/// running on over it where no stone, glow or people are; and nothing else
/// changed. The volcano remembers the first water of each buried cell.
/// Returns how many cells of the beds are buried.
int _expectBeds(World w, WorldLand first, StreamBeds beds, String reason) {
  final land = w.land, n = land.size, f = w.nature.forest;
  final buried = _buried(w, beds);
  final bed = beds.cells.toSet();
  for (final i in beds.cells) {
    final want = buried.contains(i) ? Water.none : first.water[i];
    expect(land.water[i], want, reason: '$reason: bed cell $i');
    expect(land.ground[i], first.ground[i], reason: '$reason: bed cell $i');
  }
  final risen = _risen(first, land);
  for (var i = 0; i < n * n; i++) {
    if (bed.contains(i) || land.water[i] == first.water[i]) continue;
    final why = '$reason: cell $i';
    expect(risen, contains(i), reason: '$why changed');
    if (land.water[i] == Water.stream) {
      expect(f.lava[i], 0, reason: why);
      expect(w.nature.volcano.heat[i], 0, reason: why);
      expect(_held(w, i), isFalse, reason: why);
    } else {
      expect(land.water[i], Water.none, reason: why);
    }
    expect(land.ground[i], Ground.meadow, reason: why);
  }
  expect(_remembered(w), {
    for (final i in buried) i: first.water[i].name,
  }, reason: reason);
  return buried.length;
}

/// The sides of cell [i] on a map [n] cells across.
List<int> _sides4(int i, int n) => [
  if (i % n > 0) i - 1,
  if (i % n < n - 1) i + 1,
  if (i >= n) i - n,
  if (i < n * (n - 1)) i + n,
];

/// The cells of [after] that are land where [before] has sea.
Set<int> _risen(WorldLand before, WorldLand after) => {
  for (var i = 0; i < before.water.length; i++)
    if (before.water[i] == Water.sea && after.water[i] != Water.sea) i,
};

/// Whether every cell of [land] within two steps by the sides of [i] is on
/// the map and inside: [i] is not in the two rings of the edge.
bool _offEdge(WorldLand land, int i) {
  final n = land.size, x = i % n, y = i ~/ n;
  for (var dy = -2; dy <= 2; dy++) {
    for (var dx = -2; dx <= 2; dx++) {
      if (dx.abs() + dy.abs() > 2) continue;
      final a = x + dx, b = y + dy;
      if (a < 0 || b < 0 || a >= n || b >= n || !land.inside[b * n + a]) {
        return false;
      }
    }
  }
  return true;
}

/// The tongues of the volcano of [w], head and length.
List<(int, int)> _tongues(World w) => [
  for (final t
      in w.nature.volcano.toJson()['tongues'] as List<Object?>? ?? const [])
    ((t! as List<Object?>)[0]! as int, (t as List<Object?>)[1]! as int),
];

/// The tongues of [before] that stood on the tick that left [after]: those
/// no tongue of [after] goes on from, a cell further and on a side.
List<(int, int)> _stood(
  List<(int, int)> before,
  List<(int, int)> after,
  int n,
) {
  if (after.length == before.length &&
      [for (var k = 0; k < after.length; k++) after[k] == before[k]]
          .every((same) => same)) {
    return const [];
  }
  final stood = <(int, int)>[];
  var k = 0;
  for (final (head, length) in before) {
    if (k < after.length) {
      final (h, l) = after[k];
      final side = (h % n - head % n).abs() + (h ~/ n - head ~/ n).abs() == 1;
      if (l == length + 1 && side) {
        k++;
        continue;
      }
    }
    stood.add((head, length));
  }
  return stood;
}

/// Steps by the sides from cell [a] to cell [b] on a map [n] across.
int _steps(int n, int a, int b) =>
    (a % n - b % n).abs() + (a ~/ n - b ~/ n).abs();

/// Why [fan] is not the fan of a delta from [entry] on the land [before]
/// it rose, as [Volcano] lays one; null where it is. Every cell is sea in
/// the two rings of the edge, within two steps of [entry] and of the land,
/// and hangs on a side of the land or of a nearer cell of the fan; and the
/// fan takes such cells nearest [entry] first, the smaller index on a tie,
/// so none it could take comes before one it took.
String? _fanFault(WorldLand before, int entry, Set<int> fan) {
  final n = before.size;
  int from(int i) => _steps(n, entry, i);
  bool old(int j) => before.inside[j] && before.water[j] != Water.sea;
  List<int> within(int i, int reach) => [
    for (var dy = -reach; dy <= reach; dy++)
      for (var dx = -reach; dx <= reach; dx++)
        if (dx.abs() + dy.abs() <= reach &&
            i % n + dx >= 0 &&
            i % n + dx < n &&
            i ~/ n + dy >= 0 &&
            i ~/ n + dy < n)
          i + dy * n + dx,
  ];
  if (!fan.contains(entry)) return 'entry $entry not in it';
  for (final i in fan) {
    if (from(i) > 2) return '$i ${from(i)} steps from entry $entry';
  }
  final could = [
    for (final i in within(entry, 2))
      if (before.water[i] == Water.sea &&
          _offEdge(before, i) &&
          within(i, 2).any(old))
        i,
  ]..sort((a, b) => from(a) != from(b) ? from(a) - from(b) : a - b);
  for (final i in fan) {
    if (!could.contains(i)) return '$i not a cell the fan may take';
  }
  var passed = false;
  for (final i in could) {
    final hangs =
        i == entry ||
        [
          i - 1,
          i + 1,
          i - n,
          i + n,
        ].any((j) => old(j) || (fan.contains(j) && from(j) < from(i)));
    if (fan.contains(i)) {
      if (!hangs) return '$i hangs on nothing';
      if (passed) return '$i taken after a cell passed over';
    } else if (hangs) {
      passed = true;
    }
  }
  return null;
}

/// The cell [a] stands on.
int _cell(Creature a, int size) => a.y.floor() * size + a.x.floor();

void main() {
  test('the crater is at the summit', () {
    _eachWorld((land, lake, seed, water) {
      final crater = craterOf(land, lake: lake);
      final reason = 'seed $seed, water ${water.name}';
      expect(crater, isNotEmpty, reason: reason);
      if (lake) {
        expect(
          crater.every((i) => land.water[i] == Water.lake),
          isTrue,
          reason: reason,
        );
      } else {
        final top = [
          for (var i = 0; i < land.size * land.size; i++)
            if (land.inside[i] && land.water[i] == Water.none) land.height[i],
        ].reduce((a, b) => a > b ? a : b);
        expect(
          crater.every((i) => land.height[i] == top),
          isTrue,
          reason: reason,
        );
      }
    });
  });

  test('both water levels of the island differ in the crater lake', () {
    final lakes = {
      for (final w in [Amount.usual, Amount.less])
        w: _island(w).spec.water.of(w).craterLake,
    };
    expect(lakes[Amount.less], isFalse);
  });

  test('every world has an outlet', () {
    _eachWorld((land, lake, seed, water) {
      final (crater, rim) = _crater(land, lake);
      final out = outlets(rim, descent(land, crater));
      // ignore: avoid_print
      print('outlets seed $seed ${water.name}: ${out.length} of ${rim.length}');
      expect(out, isNotEmpty, reason: 'seed $seed, water ${water.name}');
    });
  });

  test('a tongue from the rim runs down into the forest', () {
    _eachWorld((land, lake, seed, water) {
      final (crater, rim) = _crater(land, lake);
      final out = outlets(rim, descent(land, crater));
      for (final from in out) {
        final t = _tongue(land, from, seed, crater);
        expect(
          t.cells.any((i) => land.height[i] < WorldLand.mountainFrom),
          isTrue,
          reason:
              'seed $seed, water ${water.name}, outlet $from '
              '(height ${land.height[from]}), path ${t.cells.length} cells '
              'ending at height ${land.height[t.cells.last]}',
        );
      }
    });
  });

  test('a tongue never climbs and never loops', () {
    _eachWorld((land, lake, seed, water) {
      final (crater, rim) = _crater(land, lake);
      final steps = descent(land, crater);
      for (final from in outlets(rim, steps)) {
        final t = _tongue(land, from, seed, crater);
        final path = [...t.cells, ?t.next];
        for (var k = 1; k < path.length; k++) {
          final a = path[k - 1];
          final b = path[k];
          expect(
            land.height[b] <= land.height[a],
            isTrue,
            reason: 'seed $seed',
          );
          expect(steps[b] < steps[a], isTrue, reason: 'seed $seed');
          expect(crater.contains(b), isFalse, reason: 'seed $seed');
        }
      }
    });
  });

  test('a tongue stops at water', () {
    _eachWorld((land, lake, seed, water) {
      final (crater, rim) = _crater(land, lake);
      final out = outlets(rim, descent(land, crater));
      for (final from in out) {
        final t = _tongue(land, from, seed, crater);
        expect(t.cells.every((i) => !stopsLava(land.water[i])), isTrue);
        final next = t.next;
        if (next != null) expect(stopsLava(land.water[next]), isTrue);
      }
    });
  });

  test('a tongue can cross a stream cell', () {
    var crossed = 0;
    _eachWorld((land, lake, seed, water) {
      final (crater, rim) = _crater(land, lake);
      final out = outlets(rim, descent(land, crater));
      for (final from in out) {
        final t = _tongue(land, from, seed, crater);
        if (t.cells.any((i) => land.water[i] == Water.stream)) crossed++;
      }
    });
    expect(crossed, greaterThan(0));
  });

  test('a tongue down a stream floods banks off its way on, no higher '
      'than the lava', () {
    var flooded = 0;
    _eachWorld((land, lake, seed, water) {
      final (crater, rim) = _crater(land, lake);
      final steps = descent(land, crater);
      final n = land.size;
      for (final from in outlets(rim, steps)) {
        final t = _tongue(land, from, seed, crater).cells;
        for (var k = 1; k < t.length; k++) {
          final at = t[k];
          if (land.water[at] == Water.none) continue;
          for (final j in banks(land, steps, t[k - 1], at, crater: crater)) {
            final reason = 'seed $seed, water ${water.name}, bank $j of $at';
            final dx = (j % n - at % n).abs(), dy = (j ~/ n - at ~/ n).abs();
            expect(dx + dy, 1, reason: reason);
            expect(land.inside[j], isTrue, reason: reason);
            expect(land.water[j], Water.none, reason: reason);
            expect(crater.contains(j), isFalse, reason: reason);
            expect(
              land.height[j] <= land.height[t[k - 1]],
              isTrue,
              reason: reason,
            );
            expect(t.skip(k + 1).contains(j), isFalse, reason: reason);
            flooded++;
          }
        }
      }
    });
    expect(flooded, greaterThan(0), reason: 'no tongue had a bank to flood');
  });

  test('the descent is the fewest steps by a way that never climbs', () {
    _eachWorld((land, lake, seed, water) {
      final (core, _) = _crater(land, lake);
      final got = descent(land, core);
      final n = land.size;
      bool open(int i) =>
          land.inside[i] &&
          !core.contains(i) &&
          (land.water[i] == Water.sea || !stopsLava(land.water[i]));
      Iterable<int> sides(int i) sync* {
        final x = i % n;
        final y = i ~/ n;
        if (x > 0) yield i - 1;
        if (x < n - 1) yield i + 1;
        if (y > 0) yield i - n;
        if (y < n - 1) yield i + n;
      }

      // Brute force: relax every cell from its sides until nothing changes.
      final want = List.filled(n * n, unreachable);
      for (var i = 0; i < n * n; i++) {
        if (land.inside[i] && land.water[i] == Water.sea) want[i] = 0;
      }
      var changed = true;
      while (changed) {
        changed = false;
        for (var i = 0; i < n * n; i++) {
          if (!open(i) || land.water[i] == Water.sea) continue;
          for (final j in sides(i)) {
            if (land.height[j] <= land.height[i] &&
                want[j] != unreachable &&
                want[j] + 1 < want[i]) {
              want[i] = want[j] + 1;
              changed = true;
            }
          }
        }
      }
      final reason = 'seed $seed, water ${water.name}';
      for (var i = 0; i < n * n; i++) {
        expect(got[i], want[i], reason: '$reason, cell $i');
        if (land.inside[i] &&
            (core.contains(i) ||
                (land.water[i] != Water.sea && stopsLava(land.water[i])))) {
          expect(got[i], unreachable, reason: '$reason, blocked cell $i');
        }
        if (got[i] != unreachable && land.water[i] != Water.sea) {
          expect(
            sides(i).any(
              (j) => got[j] == got[i] - 1 && land.height[j] <= land.height[i],
            ),
            isTrue,
            reason: '$reason, cell $i has no side one step nearer',
          );
        }
        // A pit, lower than every side, has no way out that never climbs.
        if (land.inside[i] &&
            land.water[i] != Water.sea &&
            sides(i).every((j) => land.height[j] > land.height[i])) {
          expect(got[i], unreachable, reason: '$reason, pit $i');
        }
      }
    });
  });

  group('the volcano', () {
    test('wake smokes and tells it', () {
      var up = 0;
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 3; seed++) {
          final isle = _Isle.of(seed, water: water);
          final w = isle.n.wildlife, size = isle.land.size;
          final high = [
            for (final a in w.all)
              if (!a.hidden &&
                  isle.land.height[_cell(a, size)] ==
                      WorldLand.mountainFrom - 1)
                a,
          ];
          up += high.length;
          final note = isle.v.wake(w, isle.n.pasture, isle.r);
          expect(note, isA<SmokeNote>());
          expect(note!.event, ChronicleEvent.volcanoSmoke);
          expect(isle.v.phase, VolcanoPhase.smoking);
          // Awake, it wakes no more and draws nothing.
          final state = isle.r.state;
          expect(isle.v.wake(w, isle.n.pasture, isle.r), isNull);
          expect(isle.v.wake(w, isle.n.pasture, isle.r, now: true), isNull);
          expect(isle.r.state, state);
          // Those on the highest step they walk on go down: off it within
          // a year's steps, 49 at most on these islands.
          final off = <Creature>{};
          for (var k = 0; k < Nature.stepsPerYear; k++) {
            isle.step();
            final alive = w.all.toSet();
            for (final a in high) {
              if (!alive.contains(a) ||
                  isle.land.height[_cell(a, size)] <
                      WorldLand.mountainFrom - 1) {
                off.add(a);
              }
            }
          }
          expect(
            off.length,
            high.length,
            reason: 'seed $seed, water ${water.name}',
          );
        }
      }
      expect(up, greaterThan(0), reason: 'no animal stood up there');
    });

    test('the eruption comes after one to two years', () {
      for (var seed = 1; seed <= 3; seed++) {
        final isle = _Isle.of(seed);
        isle.v.wake(isle.n.wildlife, isle.n.pasture, isle.r);
        var steps = 0;
        while (isle.v.phase == VolcanoPhase.smoking) {
          isle.step();
          steps++;
        }
        expect(isle.v.phase, VolcanoPhase.erupting);
        expect(
          steps,
          inInclusiveRange(Nature.stepsPerYear, 2 * Nature.stepsPerYear),
          reason: 'seed $seed',
        );
        // Woken at once, it erupts on the next step.
        final now = _Isle.of(seed);
        now.v.wake(now.n.wildlife, now.n.pasture, now.r, now: true);
        expect(now.v.phase, VolcanoPhase.smoking);
        now.step();
        expect(now.v.phase, VolcanoPhase.erupting);
      }
    });

    test('lava runs, burns the forest and is told once', () {
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 3; seed++) {
          final reason = 'seed $seed, water ${water.name}';
          final isle = _Isle.of(seed, water: water);
          final f = isle.forest, v = isle.v, size = isle.land.size;
          final tally = isle.n.tally;
          final burnt = tally.burntTrees, died = tally.burntAnimals;
          // The cells lava came to on the volcano's last step that had a
          // tree as it stepped.
          var lavaTrees = 0;
          Float64List? heat;
          List<bool>? tree;
          void count() {
            if (heat == null) return;
            for (var i = 0; i < size * size; i++) {
              if (v.heat[i] > 0 && !(heat![i] > 0) && tree![i]) lavaTrees++;
            }
          }

          isle.erupt(
            between: () {
              count();
              heat = Float64List.fromList(v.heat);
              tree = [for (final t in f.tree) t != null];
            },
          );
          count();
          final notes = isle.notes;
          final note = notes.whereType<EruptionNote>().single;
          expect(notes.whereType<AshNote>(), hasLength(1), reason: reason);
          expect(notes.whereType<FireNote>(), isEmpty, reason: reason);
          // The ash fell as its cloud spread, but is told right after the
          // eruption, on the step the volcano sleeps again: the last of all.
          expect(notes.skip(notes.length - 2), [
            same(note),
            isA<AshNote>(),
          ], reason: reason);
          final lava = [
            for (var i = 0; i < size * size; i++)
              if (v.heat[i] > 0) i,
          ];
          expect(
            lava.any((i) => isle.land.height[i] < WorldLand.mountainFrom),
            isTrue,
            reason: '$reason: the lava stayed on the cone',
          );
          for (final i in lava) {
            expect(f.lava[i], inInclusiveRange(8, 15), reason: reason);
            expect(f.tree[i], isNull, reason: reason);
            expect(isle.n.pasture.grassMax[i], 0, reason: reason);
            expect(isle.n.pasture.grass[i], 0, reason: '$reason: cell $i');
          }
          expect(v.takeChanged().toSet().containsAll(lava), isTrue);
          // The trees under the lava and in its fire, the only fire there
          // was; the trees and animals as the quiet counts have them.
          expect(note.trees, lavaTrees + isle.n.fire.burnt, reason: reason);
          expect(note.trees, tally.burntTrees - burnt, reason: reason);
          expect(note.animals, tally.burntAnimals - died, reason: reason);
          expect(note.trees, greaterThan(0), reason: reason);
          expect(isle.n.fire.burning, isFalse, reason: reason);
          expect(v.awaitsFire, isFalse, reason: reason);
          expect(v.active, isTrue, reason: '$reason: the lava glows on');
        }
      }
    });

    test('lava running down a stream lies on its banks', () {
      var flooded = 0;
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 5; seed++) {
          final reason = 'seed $seed, water ${water.name}';
          final isle = _Isle.of(seed, water: water, animals: false);
          final land = isle.land, n = land.size, v = isle.v;
          final lake = _island(water).spec.water.of(water).craterLake;
          final (core, _) = _crater(land, lake);
          final steps = descent(land, core);
          List<List<int>> heads() => [
            for (final t in v.toJson()['tongues'] as List<Object?>? ?? [])
              (t! as List<Object?>).cast<int>(),
          ];
          var before = <List<int>>[];
          // The banks of the water cells a tongue came to on the last step,
          // to be lava now.
          var due = <int>[];
          isle.erupt(
            between: () {
              for (final j in due) {
                expect(v.heat[j], greaterThan(0), reason: '$reason, bank $j');
              }
              due = [];
              final now = heads();
              for (final [head, length] in now) {
                if (land.water[head] == Water.none) continue;
                for (final [was, wasLength] in before) {
                  final dx = (was % n - head % n).abs();
                  final dy = (was ~/ n - head ~/ n).abs();
                  if (wasLength != length - 1 || dx + dy != 1) continue;
                  final b = banks(land, steps, was, head, crater: core);
                  due.addAll(b);
                  flooded += b.length;
                }
              }
              before = now;
            },
          );
          for (final j in due) {
            expect(v.heat[j], greaterThan(0), reason: '$reason, bank $j');
          }
        }
      }
      expect(flooded, greaterThan(0), reason: 'no tongue ran down a stream');
    });

    test('an eruption by no grown tree is told with no trees', () {
      for (var seed = 1; seed <= 3; seed++) {
        final isle = _Isle.of(seed, animals: false);
        final f = isle.forest;
        for (var i = 0; i < f.tree.length; i++) {
          f.tree[i] = null;
          f.age[i] = 0;
        }
        var lit = false;
        isle.erupt(between: () => lit |= isle.n.fire.burning);
        expect(lit || isle.n.fire.burning, isFalse, reason: 'seed $seed');
        final note = isle.notes.whereType<EruptionNote>().single;
        expect((note.trees, note.animals), (0, 0), reason: 'seed $seed');
        expect(isle.v.phase, VolcanoPhase.quiet);
        expect(f.lava.any((y) => y > 0), isTrue, reason: 'no lava ran');
      }
    });

    test('ashfall spares the grown trees', () {
      // The band's ash lies on the bare cone, where no tree grows, as well
      // as on the forest below it: grown and young trees are set on the
      // cone, every other cell, as the volcano is about to erupt.
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 3; seed++) {
          final reason = 'seed $seed, water ${water.name}';
          final isle = _Isle.of(seed, water: water);
          final f = isle.forest, land = isle.land, n = land.size;
          final lake = _island(water).spec.water.of(water).craterLake;
          final crater = craterOf(land, lake: lake).toSet();
          const tree = Tree.pine;
          List<bool>? grown, young;
          // No year's end: the trees neither grow nor die of age meanwhile.
          isle.erupt(
            years: false,
            between: () {
              if (grown != null) return;
              for (var i = 0; i < n * n; i++) {
                if (!land.inside[i] ||
                    land.water[i] != Water.none ||
                    land.height[i] < WorldLand.mountainFrom ||
                    crater.contains(i)) {
                  continue;
                }
                f.tree[i] = tree;
                f.age[i] = i.isEven ? tree.growYears + 1.0 : 1.0;
              }
              grown = [for (var i = 0; i < n * n; i++) f.adult(i)];
              young = [
                for (var i = 0; i < n * n; i++)
                  f.tree[i] != null &&
                      f.age[i] < f.tree[i]!.growYears * Forest.woodedFrom,
              ];
            },
          );
          final band = [
            for (var i = 0; i < n * n; i++)
              if (f.ashfall[i] > 0) i,
          ];
          var before = 0, after = 0, lost = 0, seedlings = 0;
          for (final i in band) {
            if (grown![i]) before++;
            if (f.adult(i)) after++;
            // Under the lava, or burnt by its fire.
            if (grown![i] && (f.lava[i] > 0 || f.ash[i] > 0)) lost++;
            if (young![i]) {
              seedlings++;
              expect(f.tree[i], isNull, reason: '$reason: young tree $i');
            }
            // The grass is gone and grows no more, rock and all.
            expect(isle.n.pasture.grassMax[i], 0, reason: '$reason: $i');
            expect(isle.n.pasture.grass[i], 0, reason: '$reason: $i');
          }
          expect(before, greaterThan(0), reason: reason);
          expect(seedlings, greaterThan(0), reason: reason);
          expect(after, greaterThan(0), reason: reason);
          expect(after, before - lost, reason: reason);
        }
      }
    });

    test('the ash spreads from the crater as a cloud, the nearer cells '
        'first, over the whole band', () {
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 3; seed++) {
          final reason = 'seed $seed, water ${water.name}';
          final isle = _Isle.of(seed, water: water);
          final f = isle.forest, v = isle.v, land = isle.land;
          final n = land.size;
          expect(f.ashfall.every((a) => a == 0), isTrue, reason: reason);
          expect(v.ashSpreads, isFalse, reason: reason);
          expect(v.ashWay, isNull, reason: reason);
          v.wake(isle.n.wildlife, isle.n.pasture, isle.r, now: true);
          // The step each cell's ash fell on, and the steps the cloud
          // spread on.
          final fell = <int, int>{};
          var spread = 0, steps = 0;
          double? way;
          var front = 0.0;
          for (; v.phase != VolcanoPhase.quiet; steps++) {
            expect(steps, lessThan(4 * Nature.stepsPerYear), reason: reason);
            final told = isle.step(years: false);
            if (v.ashSpreads) {
              spread++;
              way ??= v.ashWay;
              expect(v.ashWay, way, reason: reason);
              expect(v.ashFront, greaterThanOrEqualTo(front), reason: reason);
              front = v.ashFront;
              expect(told, isEmpty, reason: '$reason: told while it spreads');
            }
            for (var i = 0; i < n * n; i++) {
              if (f.ashfall[i] > 0) fell.putIfAbsent(i, () => steps);
            }
          }
          expect(way, isNotNull, reason: reason);
          // The cloud took 5 to 9 seconds of play to reach the farthest
          // cell of the band.
          expect(
            spread * Nature.stepSeconds,
            inInclusiveRange(5, 9),
            reason: '$reason: $spread steps',
          );
          // The cells nearer the crater were ashed first: every cell ashed
          // on a step lies nearer than every cell ashed after it.
          final (:x, :y) = v.middle;
          double away(int i) =>
              math.sqrt(math.pow(i % n - x, 2) + math.pow(i ~/ n - y, 2));
          final last = fell.values.reduce(math.max);
          final first = fell.values.reduce(math.min);
          expect(last - first, greaterThan(10), reason: reason);
          for (var s = first; s < last; s++) {
            final now = [
              for (final MapEntry(:key, :value) in fell.entries)
                if (value <= s) away(key),
            ];
            final later = [
              for (final MapEntry(:key, :value) in fell.entries)
                if (value > s) away(key),
            ];
            if (now.isEmpty || later.isEmpty) continue;
            expect(
              now.reduce(math.max),
              lessThanOrEqualTo(later.reduce(math.min)),
              reason: '$reason: step $s',
            );
          }
          // The band is the one a whole drop would cover: the dry land
          // within a third of the way round of the cloud's way.
          final band = {
            for (var i = 0; i < n * n; i++)
              if (land.inside[i] &&
                  land.water[i] == Water.none &&
                  (away(i) == 0 ||
                      ((math.atan2(i ~/ n - y, i % n - x) - way! + math.pi) %
                                      (2 * math.pi) -
                                  math.pi)
                              .abs() <=
                          math.pi / 3))
                i,
          };
          expect(fell.keys.toSet(), band, reason: reason);
          for (final i in band) {
            expect(
              f.ashfall[i],
              inInclusiveRange(Volcano.ashfallLeast, Volcano.ashfallMost),
              reason: '$reason: cell $i',
            );
          }
          expect(v.ashSpreads, isFalse, reason: reason);
          expect(v.ashWay, isNull, reason: reason);
          // Told on the last step, smoke, eruption, ash.
          expect(isle.notes.whereType<EruptionNote>(), hasLength(1));
          expect(isle.notes.last, isA<AshNote>(), reason: reason);
        }
      }
    });

    test('the eruption waits for its cloud to settle', () {
      // An eruption read back with its tongues stood and no fire awaited,
      // its cloud just out of the crater: it is told only when the last of
      // the band is ashed.
      final isle = _Isle.of(2, animals: false);
      final f = isle.forest, n = isle.n, land = isle.land;
      final v = Volcano.fromJson(
        const {
          'phase': 'erupting',
          'lavaIn': 0.4,
          'ashToTell': true,
          'ashWay': 1.0,
          'ashFront': 0.0,
        },
        land,
        _island(Amount.usual),
      );
      expect(v.phase, VolcanoPhase.erupting);
      expect(v.ashSpreads, isTrue);
      expect(v.ashWay, 1.0);
      expect(v.ashFront, 0.0);
      final reach = v.ashReach;
      expect(reach, greaterThan(20));
      var steps = 0;
      List<NatureNote> told;
      do {
        expect(steps, lessThan(Nature.stepsPerYear));
        told = v.step(
          f,
          n.pasture,
          n.wildlife,
          n.fire,
          Nature.stepSeconds,
          isle.r,
        );
        steps++;
      } while (told.isEmpty);
      expect(told, [const EruptionNote(0, 0), isA<AshNote>()]);
      // The cloud reached the farthest cell of the band on that step.
      expect(steps, (reach / (Volcano.ashSpeed * Nature.stepSeconds)).ceil());
      expect(v.phase, VolcanoPhase.quiet);
      expect(v.ashSpreads, isFalse);
      expect(f.ashfall.where((a) => a > 0), isNotEmpty);
    });

    test('a cloud of ash outside an eruption does not read', () {
      // Only an eruption spreads its cloud; one written in any other phase
      // would hang over the land for good.
      final land = _Isle.of(2, animals: false).land;
      for (final phase in ['quiet', 'smoking']) {
        expect(
          () => Volcano.fromJson(
            {'phase': phase, 'ashWay': 1.0, 'ashFront': 3.0},
            land,
            _island(Amount.usual),
          ),
          throwsFormatException,
          reason: phase,
        );
      }
    });

    test('an eruption written before the cloud reads as one whose ash '
        'fell', () {
      // A save of an eruption from before the cloud: its ash fell all at
      // once as it began, and nothing more falls.
      final isle = _Isle.of(2, animals: false);
      final f = isle.forest, n = isle.n;
      final v = Volcano.fromJson(
        const {'phase': 'erupting', 'lavaIn': 0.4, 'ashToTell': true},
        isle.land,
        _island(Amount.usual),
      );
      expect(v.ashSpreads, isFalse);
      expect(v.ashWay, isNull);
      expect(v.ashReach, 0);
      final state = isle.r.state;
      final told = v.step(
        f,
        n.pasture,
        n.wildlife,
        n.fire,
        Nature.stepSeconds,
        isle.r,
      );
      expect(told, [const EruptionNote(0, 0), isA<AshNote>()]);
      expect(isle.r.state, state);
      expect(f.ashfall.every((a) => a == 0), isTrue);
      expect(v.toJson(), isEmpty);
    });

    test('no young tree takes the place of one dying under the ash', () {
      // Old trees set on every cell of the band the forest may stand on,
      // right after the eruption: they die over the years the ash lies,
      // under a closed canopy, where young trees would wait for the light.
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 3; seed++) {
          final reason = 'seed $seed, water ${water.name}';
          final isle = _Isle.of(seed, water: water);
          final f = isle.forest, n = isle.n;
          isle.erupt(years: false);
          const tree = Tree.breadfruit;
          final band = [
            for (var i = 0; i < f.tree.length; i++)
              if (f.ashfall[i] > 0 && f.lava[i] <= 0 && f.wild[i]) i,
          ];
          expect(band, isNotEmpty, reason: reason);
          for (final i in band) {
            f.tree[i] = tree;
            f.age[i] = tree.lifeYears * 1.3;
            f.dead[i] = 0;
            f.ash[i] = 0;
          }
          var died = 0;
          // Ash lies two years at least: the first year's end.
          f.year(isle.r, n.pasture.graze, n.tally);
          for (final i in band) {
            if (f.ashfall[i] <= 0) continue;
            final t = f.tree[i];
            if (t == null || f.age[i] < t.growYears) died++;
            expect(
              t == null || f.age[i] >= t.growYears,
              isTrue,
              reason: '$reason: a young ${t?.name} at $i under the ash',
            );
          }
          expect(died, greaterThan(0), reason: '$reason: no tree died');
        }
      }
    });

    test('an animal by the hot lava runs from it, and one on it may die', () {
      for (var seed = 1; seed <= 3; seed++) {
        final reason = 'seed $seed';
        final isle = _Isle.of(seed);
        isle.erupt();
        final v = isle.v, n = isle.n, size = isle.land.size;
        expect(v.active, isTrue, reason: '$reason: the lava glows');
        final hot = [
          for (var i = 0; i < size * size; i++)
            if (v.heat[i] > 0) i,
        ];
        double near(double x, double y) => hot
            .map(
              (i) => math.sqrt(
                math.pow(i % size + 0.5 - x, 2) +
                    math.pow(i ~/ size + 0.5 - y, 2),
              ),
            )
            .reduce(math.min);
        // Where an animal on cell [i] runs: four cells away from the hot
        // lava within four each way, as [Fire.flee] has it.
        int away(int i) {
          final x = i % size, y = i ~/ size;
          var fx = 0.0, fy = 0.0;
          for (final h in hot) {
            final dx = h % size - x, dy = h ~/ size - y;
            if (dx.abs() > 4 || dy.abs() > 4) continue;
            final d = math.max(1.0, math.sqrt(dx * dx + dy * dy));
            fx -= dx / d;
            fy -= dy / d;
          }
          final d = math.sqrt(fx * fx + fy * fy);
          final tx = (x + 0.5 + fx / d * 4).floor();
          final ty = (y + 0.5 + fy / d * 4).floor();
          return ty * size + tx;
        }

        bool open(int i) => n.map.land[i] && !n.pasture.closed[i];
        // A land cell two cells off the lava, with land to run to.
        final by = [
          for (var i = 0; i < size * size; i++)
            if (open(i) &&
                !(v.heat[i] > 0) &&
                (near(i % size + 0.5, i ~/ size + 0.5) - 2).abs() < 0.01 &&
                open(away(i)))
              i,
        ].first;
        final animals = n.wildlife.all.where((a) => !a.hidden).take(2);
        final runner = animals.first, stander = animals.last;
        void put(Creature a, int i) => a
          ..x = a.tx = a.px = i % size + 0.5
          ..y = a.ty = a.py = i ~/ size + 0.5
          ..fleeing = false;
        put(runner, by);
        put(stander, hot.first);
        final died = n.tally.burntAnimals;
        final r = WorldRandom(seed);
        // Stepped until the one runs and the other is gone, well before
        // the lava cools and the animals flee no more.
        for (
          var k = 0;
          !runner.fleeing || n.wildlife.all.contains(stander);
          k++
        ) {
          expect(k, lessThan(Nature.stepsPerYear ~/ 2), reason: reason);
          expect(v.active, isTrue, reason: reason);
          v.step(
            n.forest,
            n.pasture,
            n.wildlife,
            n.fire,
            Nature.stepSeconds,
            r,
          );
        }
        expect(runner.fleeing, isTrue, reason: reason);
        expect(near(runner.tx, runner.ty), greaterThan(2), reason: reason);
        expect(n.wildlife.all, isNot(contains(stander)), reason: reason);
        expect(n.tally.burntAnimals, greaterThan(died), reason: reason);
      }
    });

    test('the stone greens again', () {
      // Counted over the seeds: one island may have four stone cells only.
      var stones = 0, greened = 0;
      for (var seed = 1; seed <= 3; seed++) {
        final isle = _Isle.of(seed);
        final f = isle.forest;
        isle.erupt();
        // The stone below the mountains where the forest may stand.
        final stone = [
          for (var i = 0; i < f.tree.length; i++)
            if (f.lava[i] > 0 &&
                isle.land.height[i] < WorldLand.mountainFrom &&
                f.wild[i])
              i,
        ];
        expect(stone, isNotEmpty, reason: 'seed $seed');
        // The most years the stone lies, and thirty more.
        for (var k = 0; k < (15 + 30) * Nature.stepsPerYear; k++) {
          isle.step();
        }
        expect(f.lava.every((y) => y == 0), isTrue, reason: 'seed $seed');
        stones += stone.length;
        greened += stone.where((i) => f.tree[i] != null).length;
      }
      expect(
        greened,
        greaterThanOrEqualTo(stones / 3),
        reason: '$greened of $stones',
      );
    });

    test('a volcano without anything to tell writes nothing', () {
      for (final water in [Amount.usual, Amount.less]) {
        final c = _island(water);
        final land = _lands[(water, 1)] ??= World.create(c, 1).land;
        final v = Volcano.start(land, c);
        expect(v.toJson(), isEmpty);
        expect(v.crater, isNotEmpty);
        final read = Volcano.fromJson(const {}, land, c);
        expect(read.phase, VolcanoPhase.quiet);
        expect(read.active, isFalse);
        expect(read.awaitsFire, isFalse);
        expect(read.heat.every((h) => h == 0), isTrue);
        expect(read.crater, v.crater);
        expect(read.toJson(), isEmpty);
      }
    });

    test('the volcano draws nothing while quiet', () {
      final isle = _Isle.of(2);
      final n = isle.n;
      final r = WorldRandom(7);
      for (var k = 0; k < Nature.stepsPerYear; k++) {
        final notes = isle.v.step(
          n.forest,
          n.pasture,
          n.wildlife,
          n.fire,
          Nature.stepSeconds,
          r,
        );
        expect(notes, isEmpty);
      }
      expect(r.state, WorldRandom(7).state);
      expect(isle.v.active, isFalse);
    });

    test('a volcano read back mid-eruption writes the same', () {
      final isle = _Isle.of(2);
      isle.v.wake(isle.n.wildlife, isle.n.pasture, isle.r, now: true);
      // Until its tongues run and the fire they lit burns.
      for (var k = 0; !isle.v.awaitsFire; k++) {
        expect(k, lessThan(Nature.stepsPerYear));
        isle.step();
      }
      final json = isle.v.toJson();
      expect(json['phase'], 'erupting');
      expect(json['tongues'], isNotEmpty);
      expect(json['heat'], isNotEmpty);
      expect(json['lit'], isTrue);
      expect(json['ashToTell'], isTrue);
      final read = Volcano.fromJson(
        (jsonDecode(jsonEncode(json)) as Map).cast<String, Object?>(),
        isle.land,
        _island(Amount.usual),
      );
      expect(jsonEncode(read.toJson()), jsonEncode(json));
      expect(read.awaitsFire, isTrue);
      expect(read.active, isTrue);
      expect(read.heat, isle.v.heat);
    });
  });
  group('lava and the streams', () {
    test('a tongue buries the stream it runs down', () {
      final got = <String, int>{};
      var under = 0;
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 10; seed++) {
          final reason = 'seed $seed, water ${water.name}';
          final w = _living(seed, water: water);
          final first = w.land, beds = StreamBeds.of(first);
          var land = w.land;
          _eruptOut(
            w,
            each: () {
              if (identical(w.land, land)) return;
              land = w.land;
              _expectBeds(w, first, beds, reason);
              // Lava laid on a bed lies on land.
              for (final i in beds.cells) {
                if (w.nature.volcano.heat[i] > 0) {
                  expect(w.land.water[i], Water.none, reason: '$reason: $i');
                }
              }
            },
          );
          // Below a buried cell the stream runs on.
          final stone = _buried(w, beds);
          for (final i in stone) {
            final d = beds.downOf(i);
            if (d < 0 || stone.contains(d)) continue;
            expect(w.land.water[d], first.water[d], reason: '$reason: $d');
            under++;
          }
          got['${water.name} $seed'] = _expectBeds(w, first, beds, reason);
        }
      }
      // Over every world above the beds are as the stone leaves them; these
      // worlds show it by name, so a change in the ways of the tongues fails
      // here.
      expect(
        got['usual 7'],
        greaterThan(0),
        reason: 'usual water, seed 7: its tongue buries a stream',
      );
      expect(
        got['less 6'],
        greaterThan(0),
        reason: 'less water, seed 6: its tongue buries a stream',
      );
      expect(under, greaterThan(0), reason: 'no stream ran on under stone');
    });

    test('the stream comes back when its stone is gone', () {
      var back = 0;
      for (var seed = 1; seed <= 10 && back < 2; seed++) {
        final reason = 'seed $seed';
        final w = _living(seed);
        final first = w.land, beds = StreamBeds.of(first);
        _eruptOut(w);
        if (_buried(w, beds).isEmpty) continue;
        expect(_remembered(w), isNotEmpty, reason: reason);
        var land = w.land, year = w.year;
        for (var k = 0; _remembered(w).isNotEmpty; k++) {
          expect(k, lessThan(40 * World.ticksPerYear), reason: reason);
          w.step();
          if (!identical(w.land, land) || w.year != year) {
            _expectBeds(w, first, beds, '$reason, year ${w.year}');
            land = w.land;
            year = w.year;
          }
        }
        expect(_buried(w, beds), isEmpty, reason: reason);
        // As it was made, but for the land lava built at the sea, dry or a
        // stream running on over it to the sea.
        final risen = _risen(first, w.land);
        expect(w.land.water, [
          for (var i = 0; i < first.water.length; i++)
            risen.contains(i)
                ? (w.land.water[i] == Water.stream ? Water.stream : Water.none)
                : first.water[i],
        ], reason: reason);
        expect(w.nature.volcano.toJson().containsKey('was'), isFalse);
        back++;
      }
      expect(back, 2, reason: 'too few streams buried');
    });

    test('a bed buried twice remembers its first water', () {
      var twice = 0;
      // Less water too: a fan at a stream's mouth makes the way down it
      // longer, so a second tongue seldom takes it again.
      for (final (water, seed) in [
        for (final water in [Amount.usual, Amount.less])
          for (var seed = 1; seed <= 30; seed++) (water, seed),
      ]) {
        if (twice > 0) break;
        final reason = 'seed $seed, water ${water.name}';
        final w = _living(seed, water: water);
        final first = w.land, beds = StreamBeds.of(first);
        _eruptOut(w);
        if (_buried(w, beds).isEmpty) continue;
        // Once its lava is cold, it erupts again while the stone lies.
        for (var k = 0; w.nature.volcano.active; k++) {
          expect(k, lessThan(2 * World.ticksPerYear), reason: reason);
          w.step();
        }
        if (w.nature.volcano.phase != VolcanoPhase.quiet) continue;
        final under = _buried(w, beds);
        if (under.isEmpty) continue;
        final again = <int>{};
        _eruptOut(
          w,
          each: () {
            for (final i in under) {
              if (w.nature.volcano.heat[i] > 0) again.add(i);
            }
          },
        );
        twice += again.length;
        _expectBeds(w, first, beds, reason);
        final was = _remembered(w);
        for (final i in again) {
          expect(was[i], first.water[i].name, reason: '$reason: cell $i');
        }
      }
      expect(twice, greaterThan(0), reason: 'no bed was buried twice');
    });

    test('an old volcano save reads with no beds buried', () {
      for (var seed = 1; seed <= 10; seed++) {
        final w = _living(seed);
        final c = w.conditions, first = w.land;
        w.erupt();
        for (
          var k = 0;
          !_remembered(w).isNotEmpty &&
              w.nature.volcano.phase != VolcanoPhase.quiet;
          k++
        ) {
          w.step();
        }
        if (_remembered(w).isEmpty) continue;
        final json = (jsonDecode(jsonEncode(w.nature.volcano.toJson())) as Map)
            .cast<String, Object?>();
        expect(json['was'], isNotEmpty);
        json.remove('was');
        // As the volcano of a world written before lava buried beds: on the
        // land as it was made.
        final read = Volcano.fromJson(json, first, c);
        expect(jsonEncode(read.toJson()), jsonEncode(json));
        expect(read.crater, w.nature.volcano.crater);
        final n = w.nature;
        read.year(n.forest, n.pasture, n.wildlife);
        expect(read.takeLand(), isNull);
        return;
      }
      fail('no tongue buried a stream');
    });

    test('a bed people fence stays dry while they hold it', () {
      // Usual water, seed 7: its tongue buries a stream.
      final w = _living(7);
      final first = w.land, beds = StreamBeds.of(first);
      _eruptOut(w);
      expect(_buried(w, beds), isNotEmpty, reason: 'seed 7 buries no stream');
      final fenced = w.fenceWater().toSet();
      final held = [
        for (final i in beds.cells)
          if (fenced.contains(i)) i,
      ];
      expect(held, isNotEmpty, reason: 'the fence holds no bed');
      // The fence took the stone off the beds it holds; the rest goes in
      // its years. Until it is all gone, and a year's end after.
      var land = w.land, year = w.year;
      int? bare;
      for (var k = 0; bare == null || w.year! <= bare; k++) {
        expect(k, lessThan(20 * World.ticksPerYear), reason: 'stone stays');
        w.step();
        for (final i in held) {
          expect(w.land.water[i], Water.none, reason: 'tick $k: bed cell $i');
        }
        if (identical(w.land, land) && w.year == year) continue;
        for (final h in w.holds) {
          for (final i in h) {
            expect(w.land.water[i], Water.none, reason: 'tick $k: held $i');
          }
        }
        _expectBeds(w, first, beds, 'tick $k');
        land = w.land;
        year = w.year;
        if (bare == null &&
            beds.cells.every((i) => w.nature.forest.lava[i] == 0)) {
          bare = w.year;
        }
      }
      // Given back: the stream comes back at the next year's end.
      expect(w.leave(), fenced.toList());
      year = w.year;
      while (w.year == year) {
        w.step();
      }
      _expectBeds(w, first, beds, 'given back');
      expect(_buried(w, beds), isEmpty);
      expect(_remembered(w), isEmpty);
    });

    test('a buried bed people take for a field stays dry while they hold '
        'it', () {
      // Usual water, seed 7: its tongue buries a stream.
      final w = _living(7);
      final first = w.land, beds = StreamBeds.of(first);
      _eruptOut(w);
      final under = [
        for (final i in beds.cells)
          if (w.nature.forest.lava[i] > 0) i,
      ];
      expect(under, isNotEmpty, reason: 'seed 7 buries no stream');
      // The field takes the stone off the bed, all the stone there is.
      final taken = w.nature.takeLand(under);
      expect(taken, under);
      expect(beds.cells.every((i) => w.nature.forest.lava[i] == 0), isTrue);
      // A world read back while people hold the bed goes on as this one.
      final b = World.fromJson(
        jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>,
      );
      for (var y = 0; y < 2; y++) {
        final year = w.year;
        while (w.year == year) {
          w.step();
          for (final i in taken) {
            expect(w.land.water[i], Water.none, reason: 'year $y: $i');
          }
        }
        _expectBeds(w, first, beds, 'held, year $y');
        if (y == 0) {
          while (b.tick < w.tick) {
            b.step();
          }
          expect(jsonEncode(b.toJson()), jsonEncode(w.toJson()));
        }
      }
      // Given back: the stream comes back at the next year's end.
      w.nature.giveBack(taken);
      final year = w.year;
      while (w.year == year) {
        w.step();
      }
      _expectBeds(w, first, beds, 'given back');
      expect(_buried(w, beds), isEmpty);
      expect(_remembered(w), isEmpty);
      for (final i in taken) {
        expect(w.land.water[i], first.water[i], reason: 'bed cell $i');
      }
    });
  });
  group('lava at the sea', () {
    test('a tongue at the sea builds 4 to 8 cells of land', () {
      var tongues = 0, cells = 0, alone = 0;
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 5; seed++) {
          final reason = 'seed $seed, water ${water.name}';
          final w = _living(seed, water: water);
          final n = w.land.size;
          var land = w.land, heads = _tongues(w), added = 0;
          _eruptOut(
            w,
            each: () {
              final before = land, now = w.land, was = heads;
              land = now;
              heads = _tongues(w);
              final risen = _risen(before, now);
              final why = '$reason, tick ${w.tick}';
              // The tongues that stood on this tick with land risen beside
              // their head: each came to the sea and built its fan, its
              // entry one of those cells. One that stood at the edge, or at
              // the sea a fan of this tick took, built none.
              final entries = [
                for (final (head, _) in _stood(was, heads, n))
                  if ([
                        head - 1,
                        head + 1,
                        head - n,
                        head + n,
                      ].where(risen.contains).toList()
                      case final sides when sides.isNotEmpty)
                    sides,
              ];
              expect(
                risen.length,
                inInclusiveRange(4 * entries.length, 8 * entries.length),
                reason: '$why: ${entries.length} tongues at the sea',
              );
              tongues += entries.length;
              cells += risen.length;
              added += risen.length;
              if (risen.isEmpty) return;
              // Kept to be told while the eruption lasts; it may end on the
              // tick its last tongue came to the sea.
              if (w.nature.volcano.phase != VolcanoPhase.quiet) {
                expect(
                  w.nature.volcano.toJson()['landAdded'],
                  added,
                  reason: why,
                );
              }
              if (entries.length == 1) {
                // One fan: from one of the cells by the head, as the rules
                // lay it.
                alone++;
                final faults = [
                  for (final e in entries.single) _fanFault(before, e, risen),
                ];
                expect(faults, contains(isNull), reason: '$why: $faults');
              } else {
                // Several: each cell within two steps of an entry.
                for (final i in risen) {
                  expect(
                    entries.expand((e) => e).any((e) => _steps(n, e, i) <= 2),
                    isTrue,
                    reason: '$why: $i off every entry',
                  );
                }
              }
              for (final i in risen) {
                expect(now.water[i], Water.none, reason: '$why: $i');
                expect(now.ground[i], Ground.meadow, reason: '$why: $i');
                expect(now.height[i], 0, reason: '$why: $i');
                expect(w.nature.forest.lava[i], greaterThan(0), reason: why);
                expect(w.nature.volcano.heat[i], greaterThan(0), reason: why);
              }
            },
          );
          expect(
            w.nature.volcano.toJson().containsKey('landAdded'),
            isFalse,
            reason: '$reason: told and forgotten',
          );
        }
      }
      expect(tongues, greaterThan(0), reason: 'no tongue came to the sea');
      expect(alone, greaterThan(0), reason: 'no fan stood alone');
      expect(cells, inInclusiveRange(4 * tongues, 8 * tongues));
    });

    test('new land stays', () {
      var worlds = 0;
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 5; seed++) {
          final reason = 'seed $seed, water ${water.name}';
          final w = _living(seed, water: water);
          final first = w.land;
          _eruptOut(w);
          final risen = _risen(first, w.land);
          if (risen.isEmpty) continue;
          worlds++;
          for (var k = 0; k < 300 * World.ticksPerYear; k++) {
            w.step();
          }
          final f = w.nature.forest, p = w.nature.pasture;
          var green = 0;
          for (final i in risen) {
            expect(
              w.land.water[i],
              anyOf(Water.none, Water.stream),
              reason: '$reason: $i',
            );
            expect(w.land.ground[i], Ground.meadow, reason: '$reason: $i');
            expect(w.land.height[i], 0, reason: '$reason: $i');
            if (f.lava[i] > 0 || f.ashfall[i] > 0) continue;
            // Land people hold, of a settlement or a fence, grows nothing
            // on any ground.
            if (f.taken[i]) continue;
            // A stream running on over it to the sea.
            if (w.land.water[i] == Water.stream) continue;
            // Past its stone, a meadow or a wood like any other.
            expect(
              p.grassMax[i] > 0 || f.tree[i] != null,
              isTrue,
              reason: '$reason: $i bare',
            );
            green++;
          }
          expect(green, greaterThan(0), reason: '$reason: still stone');
        }
      }
      expect(worlds, greaterThan(0), reason: 'no world grew land');
    });

    test('a stream whose mouth new land covers runs on over it to the sea, '
        'once its stone is gone', () {
      var ran = 0;
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 10; seed++) {
          final w = _living(seed, water: water);
          final first = w.land, n = first.size, beds = StreamBeds.of(first);
          _eruptOut(w);
          bool seaBy(WorldLand land, int i) =>
              _sides4(i, n).any((j) => land.water[j] == Water.sea);
          final covered = [
            for (final i in beds.cells)
              if (seaBy(first, i) && !seaBy(w.land, i)) i,
          ];
          if (covered.isEmpty) continue;
          final risen = _risen(first, w.land);
          // Past the stone and the glow of the new land, and a year's end.
          for (
            var k = 0;
            risen.any(
              (i) =>
                  w.nature.forest.lava[i] > 0 || w.nature.volcano.heat[i] > 0,
            );
            k++
          ) {
            expect(k, lessThan(20 * World.ticksPerYear), reason: 'stone');
            w.step();
          }
          final year = w.year;
          while (w.year == year) {
            w.step();
          }
          final reason = 'seed $seed, water ${water.name}, year ${w.year}';
          final land = w.land;
          final runs = <int>{};
          for (final m in covered) {
            if (land.water[m] != first.water[m]) continue; // buried or dry
            // The fewest steps over the new land to a cell by the sea.
            final far = <int, int>{m: 0};
            var level = [m];
            int? least;
            for (var d = 1; level.isNotEmpty && least == null; d++) {
              final next = <int>[];
              for (final c in level) {
                for (final j in _sides4(c, n)) {
                  if (risen.contains(j) && !far.containsKey(j)) {
                    far[j] = d;
                    next.add(j);
                    if (seaBy(land, j)) least = d;
                  }
                }
              }
              level = next;
            }
            expect(least, isNotNull, reason: '$reason: mouth $m shut in');
            // The stream runs on from the mouth by such a way.
            var at = m;
            final way = <int>[];
            while (!seaBy(land, at)) {
              final on = [
                for (final j in _sides4(at, n))
                  if (risen.contains(j) &&
                      !way.contains(j) &&
                      land.water[j] == Water.stream &&
                      far[j] == (at == m ? 1 : far[at]! + 1))
                    j,
              ];
              expect(on, hasLength(1), reason: '$reason: mouth $m at $at');
              at = on.single;
              way.add(at);
            }
            expect(way, hasLength(least), reason: '$reason: mouth $m');
            runs.addAll(way);
            ran++;
          }
          // No other stream on the new land, and its ground still meadow.
          for (final i in risen) {
            expect(
              land.water[i],
              runs.contains(i) ? Water.stream : Water.none,
              reason: '$reason: $i',
            );
            expect(land.ground[i], Ground.meadow, reason: '$reason: $i');
          }
          // A world read back goes on tick for tick.
          final b = World.fromJson(
            jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>,
          );
          for (var i = 0; i < World.ticksPerYear + 1; i++) {
            w.step();
            b.step();
          }
          expect(
            jsonEncode(b.toJson()),
            jsonEncode(w.toJson()),
            reason: reason,
          );
        }
      }
      expect(ran, greaterThan(0), reason: 'no new land covered a mouth');
    });

    test('a world written right after new land goes on as the one that '
        'was not', () {
      for (final water in [Amount.usual, Amount.less]) {
        for (var seed = 1; seed <= 5; seed++) {
          final a = _living(seed, water: water);
          a.erupt();
          var land = a.land;
          var grew = false;
          for (
            var k = 0;
            a.nature.volcano.phase != VolcanoPhase.quiet && !grew;
            k++
          ) {
            expect(k, lessThan(3 * World.ticksPerYear));
            a.step();
            grew = _risen(land, a.land).isNotEmpty;
            land = a.land;
          }
          if (!grew) continue;
          final reason = 'seed $seed, water ${water.name}, tick ${a.tick}';
          final b = World.fromJson(
            jsonDecode(jsonEncode(a.toJson())) as Map<String, Object?>,
          );
          expect(jsonEncode(b.toJson()), jsonEncode(a.toJson()));
          for (var i = 0; i < 2 * World.ticksPerYear; i++) {
            a.step();
            b.step();
          }
          expect(
            jsonEncode(b.toJson()),
            jsonEncode(a.toJson()),
            reason: reason,
          );
          return;
        }
      }
      fail('no tongue came to the sea');
    });
  });
}
