import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/forest.dart';
import 'package:saqlume/world/sim/nature/moves.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/nature/volcano.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// [p] as it is, but without fire: no lightning muddies what people did.
StartConditions _calm(Preset p) =>
    StartConditions(preset: p, ores: StartConditions.of(p).ores, fire: false);

/// A world's nature living on, without lightning: [years] whole years of
/// steps, each with its end.
final class _Life {
  _Life(this.n, this.r);

  /// [p]'s nature from [seed] after [years] years of its first animals.
  factory _Life.of(Preset p, int seed, {int years = 1}) {
    final c = _calm(p);
    final land = World.create(c, seed).land;
    final n = Nature.start(land, c, WorldRandom(seed * 7919 + 17));
    final r = WorldRandom(seed + 101);
    n.arrive(r);
    return _Life(n, r)..live(years);
  }

  final Nature n;
  final WorldRandom r;
  int year = 1;

  int get size => n.map.size;

  /// [years] whole years, [each] after the end of every one.
  void live(int years, {void Function()? each}) {
    for (var k = 0; k < years; k++) {
      for (var s = 0; s < Nature.stepsPerYear; s++) {
        n.step(r);
      }
      n.year(year++, r);
      each?.call();
    }
  }

  /// How many of kind [s] there are, those leaving aside.
  int count(Species s) => n.wildlife.count(s);

  /// The cell [a] stands on; null off the map.
  int? cellOf(Creature a) {
    final x = a.x.floor(), y = a.y.floor();
    if (x < 0 || y < 0 || x >= size || y >= size) return null;
    return y * size + x;
  }
}

/// A round field by the water, as the sketch's `takeLand` chooses one: its
/// middle any cell of the main piece of land, not rock nor people's, one to
/// four steps from the water; its cells all within 4.6 of the middle.
({int middle, List<int> cells}) _field(Nature n, WorldRandom r) {
  final m = n.map, size = m.size, main = m.piecesFor(0);
  final middles = [
    for (var i = 0; i < size * size; i++)
      if (m.land[i] &&
          !n.pasture.rock[i] &&
          !n.forest.taken[i] &&
          main.id[i] == main.largest &&
          m.waterSteps[i] >= 1 &&
          m.waterSteps[i] <= 4)
        i,
  ];
  final c = middles[r.nextInt(middles.length)];
  final cx = c % size, cy = c ~/ size;
  final cells = [
    for (var dy = -5; dy <= 5; dy++)
      for (var dx = -5; dx <= 5; dx++)
        if (cx + dx >= 0 &&
            cy + dy >= 0 &&
            cx + dx < size &&
            cy + dy < size &&
            dx * dx + dy * dy <= 4.6 * 4.6)
          (cy + dy) * size + cx + dx,
  ];
  return (middle: c, cells: cells);
}

/// How many of [cells] stand wooded.
int _wooded(Nature n, Iterable<int> cells) =>
    cells.where(n.forest.wooded).length;

/// The share of the forest, in percent, on the land without rock that is
/// not in [out]: within [reach] cells each way of cell [around] where
/// given, else on the whole map.
double _shareOutside(Nature n, Set<int> out, {int? around, int reach = 0}) {
  final size = n.map.size;
  var land = 0, wood = 0;
  for (var i = 0; i < size * size; i++) {
    if (around != null &&
        ((i % size - around % size).abs() > reach ||
            (i ~/ size - around ~/ size).abs() > reach)) {
      continue;
    }
    if (!n.map.land[i] || n.pasture.rock[i] || out.contains(i)) continue;
    land++;
    if (n.forest.wooded(i)) wood++;
  }
  return 100 * wood / land;
}

/// The six presets the sketch fenced all the water of.
const _sketched = [
  Preset.broadleaf,
  Preset.taiga,
  Preset.steppe,
  Preset.desert,
  Preset.tundra,
  Preset.archipelago,
];

void main() {
  test('taken land grows nothing and thickens nothing elsewhere', () {
    for (var seed = 1; seed <= 3; seed++) {
      final life = _Life.of(Preset.broadleaf, seed);
      final n = life.n;
      final (:middle, cells: field) = _field(n, life.r);
      final woodBefore = _wooded(n, field);
      final got = n.takeLand(field);
      expect(got, isNotEmpty, reason: 'seed $seed');
      expect(got.every(field.contains), isTrue, reason: 'seed $seed');
      expect(woodBefore, greaterThan(0), reason: 'seed $seed');
      final out = got.toSet();
      // Round the field, as far as the measure of its cells reaches, and
      // over the whole map.
      double near() =>
          _shareOutside(n, out, around: middle, reach: 5 + Forest.near);
      double all() => _shareOutside(n, out);
      final (nearStart, allStart) = (near(), all());
      void bare() {
        for (final i in got) {
          expect(n.forest.taken[i], isTrue, reason: 'seed $seed cell $i');
          expect(n.forest.tree[i], isNull, reason: 'seed $seed cell $i');
          expect(n.pasture.grass[i], 0, reason: 'seed $seed cell $i');
          expect(n.pasture.grassMax[i], 0, reason: 'seed $seed cell $i');
        }
      }

      bare();
      life.live(100, each: bare);
      final reason =
          'seed $seed: $woodBefore of ${got.length} cells were wood; round '
          'the field $nearStart% then ${near()}%, on the map $allStart% '
          'then ${all()}%';
      expect(near() - nearStart, lessThanOrEqualTo(3), reason: reason);
      expect(all() - allStart, lessThanOrEqualTo(3), reason: reason);
    }
  });

  test('land taken with no field keeps its roots', () {
    List<int> unrooted(Nature n) => [
      for (final c
          in n.forest.toJson()['unrooted'] as List<Object?>? ?? const [])
        c! as int,
    ];
    // Creation's shrubs and reeds hold their ground by the roots.
    final made = World.create(_calm(Preset.delta), 1).land.tree;
    final field = [
      for (var i = 0; i < made.length; i++)
        if (made[i]?.kind == TreeKind.shrub || made[i] == Tree.reed) i,
    ];
    final plough = _Life.of(Preset.delta, 1);
    final keep = _Life.of(Preset.delta, 1);
    final ploughed = plough.n.takeLand(field);
    final kept = keep.n.takeLand(field, field: false);
    expect(kept, ploughed);
    expect(kept, isNotEmpty);
    expect(unrooted(plough.n).where(field.contains), isNotEmpty);
    expect(unrooted(keep.n).where(field.contains), isEmpty);
    for (final i in kept) {
      expect(keep.n.forest.taken[i], isTrue);
      expect(keep.n.forest.tree[i], isNull);
      expect(keep.n.pasture.closed[i], isFalse, reason: 'animals walk it');
    }
  });

  test('a fence closes the land given and sends the animals off it', () {
    for (final p in [Preset.broadleaf, Preset.taiga, Preset.steppe]) {
      final life = _Life.of(p, 1);
      final n = life.n, closed = n.pasture.closed;
      final (middle: _, cells: field) = _field(n, life.r);
      final taken = n.takeLand(field, field: false);
      expect(taken, isNotEmpty, reason: p.name);
      // Animals standing on the land before it is fenced.
      final on = [
        for (final a in n.wildlife.all)
          if (life.cellOf(a) case final i? when taken.contains(i)) a,
      ];
      final acts = n.peopleActs;
      final fenced = n.fence(taken);
      expect(fenced.toSet(), taken.toSet(), reason: p.name);
      expect(n.peopleActs, acts + 1);
      for (var i = 0; i < closed.length; i++) {
        expect(closed[i], taken.contains(i), reason: '${p.name} cell $i');
      }
      for (final a in on) {
        expect(closed[life.cellOf(a)!], isFalse, reason: '${p.name} ${a.id}');
      }
      expect(n.fence(taken), isEmpty, reason: 'fenced already');
      expect(n.peopleActs, acts + 1);
      n.giveBack(taken);
      expect(closed.any((c) => c), isFalse, reason: p.name);
    }
  });

  test('an act that changes no land is not counted', () {
    // Each act people count makes the world's picture be drawn whole anew
    // ([World.revision]): one that took, fenced or gave back nothing must
    // not.
    final life = _Life.of(Preset.broadleaf, 1);
    final n = life.n;
    final (middle: _, cells: field) = _field(n, life.r);
    expect(n.takeLand(field), isNotEmpty);
    expect(n.fenceWater(2), isNotEmpty);
    final acts = n.peopleActs;
    final json = jsonEncode(n.toJson());
    expect(n.takeLand(field), isEmpty, reason: 'taken already');
    expect(n.takeLand(const []), isEmpty);
    expect(n.fenceWater(2), isEmpty, reason: 'fenced already');
    n.giveBack(const []);
    expect(n.peopleActs, acts);
    expect(jsonEncode(n.toJson()), json);
  });

  test('animals on fenced land step off it', () {
    for (final p in [
      Preset.broadleaf,
      Preset.taiga,
      Preset.tundra,
      Preset.archipelago,
    ]) {
      for (var seed = 1; seed <= 2; seed++) {
        final life = _Life.of(p, seed);
        final n = life.n, w = n.wildlife, m = n.map, size = life.size;
        final closed = n.pasture.closed;
        // Those standing where the fence goes, and where they stood.
        final on = {
          for (final a in w.all)
            if (life.cellOf(a) case final i?
                when m.land[i] && m.waterSteps[i] <= 2)
              a: i,
        };
        expect(on, isNotEmpty, reason: '${p.name} $seed');
        final fenced = n.fenceWater(2);
        expect(fenced, isNotEmpty, reason: '${p.name} $seed');
        expect(fenced.every((i) => closed[i]), isTrue);
        for (final i in fenced) {
          if (n.pasture.rock[i]) continue;
          expect(n.forest.taken[i], isTrue);
          expect(n.pasture.grass[i], 0, reason: '${p.name} $seed cell $i');
          expect(n.pasture.grassMax[i], 0, reason: '${p.name} $seed cell $i');
        }

        /// The open cells of the piece of cell [i] for kind [s], the
        /// squares of their distances from [i].
        Iterable<int> openOf(Species s, int i) sync* {
          final id = m.piecesFor(s.swim).id;
          for (var j = 0; j < size * size; j++) {
            if (m.land[j] && !closed[j] && id[j] == id[i]) {
              final dx = j % size - i % size, dy = j ~/ size - i ~/ size;
              yield dx * dx + dy * dy;
            }
          }
        }

        var moved = 0, stayed = 0;
        for (final MapEntry(key: a, value: was) in on.entries) {
          final i = life.cellOf(a)!;
          final why = '${p.name} $seed: ${a.species.name} ${a.id}';
          if (closed[i]) {
            // Only one whose whole piece is fenced stays on its cell.
            expect(openOf(a.species, was), isEmpty, reason: why);
            expect(i, was, reason: why);
            stayed++;
            continue;
          }
          if (i == was) continue;
          moved++;
          final id = m.piecesFor(a.species.swim).id;
          expect(m.land[i], isTrue, reason: why);
          expect(id[i], id[was], reason: '$why left its piece');
          final dx = i % size - was % size, dy = i ~/ size - was ~/ size;
          expect(
            openOf(a.species, was).every((d) => d >= dx * dx + dy * dy),
            isTrue,
            reason: '$why: a nearer open cell of its piece',
          );
          // In the middle of the cell, or just out of the room its
          // trunks keep.
          expect((
            a.x,
            a.y,
          ), clearOfTrunks(w, a.species, i % size + 0.5, i ~/ size + 0.5));
          expect((a.tx, a.ty), (a.x, a.y));
          expect((a.px, a.py), (a.x, a.y));
          expect(a.home, (i % size, i ~/ size));
        }
        for (final a in w.all) {
          final i = life.cellOf(a);
          if (i == null || !closed[i]) continue;
          expect(
            on.containsKey(a) && openOf(a.species, i).isEmpty,
            isTrue,
            reason: '${p.name} $seed: ${a.species.name} on a fenced cell',
          );
        }
        expect(moved, greaterThan(stayed), reason: '${p.name} $seed');
      }
    }
  });

  test('with all water fenced each drinker leaves when it thirsts', () {
    const stay = {Species.gazelle, Species.tolaiHare, Species.fennec};
    for (final p in _sketched) {
      for (var seed = 1; seed <= 3; seed++) {
        final life = _Life.of(p, seed, years: 50);
        final kinds = life.n.wildlife.kinds;
        final before = {for (final s in kinds) s: life.count(s)};
        life.n.fenceWater(2);
        life.live(1);
        final after = {for (final s in kinds) s: life.count(s)};
        final row = [
          for (final s in kinds) '${s.name} ${before[s]}→${after[s]}',
        ];
        // A herd or a pack thirsts when its lead does. One that drank just
        // before the fence thirsts again up to a year on, so a year leaves
        // a few who have not thirsted yet; none that has stays.
        final drinkers = before.entries
            .where((e) => !e.key.dry)
            .fold(0, (n, e) => n + e.value);
        final staying = [
          for (final a in life.n.wildlife.all)
            if (!a.leaving && !a.species.dry) a,
        ];
        expect(
          staying.length,
          lessThanOrEqualTo(drinkers ~/ 20),
          reason: '${p.name} $seed: $row',
        );
        for (final a in staying) {
          if (a.hidden) continue;
          final lead = a.lead ?? a;
          expect(
            lead.thirst,
            lessThan(lead.thirstAt),
            reason: '${p.name} $seed: ${a.species.name} ${a.id} thirsted',
          );
        }
        for (final s in kinds) {
          // Those that drink seldom still need a way to water.
          if (s.seldom) expect(after[s], 0, reason: '${p.name} $seed: $row');
          if (stay.contains(s) && before[s]! > 0) {
            expect(after[s], greaterThan(0), reason: '${p.name} $seed: $row');
          }
        }
      }
    }
  });

  test('abandoned land grows back', () {
    // Now and then a field comes back slowly: of the first 30 seeds, 2 and
    // 7 hold under 70 % of their wood after 200 years, the rest 84 % and
    // more.
    for (final seed in [1, 3, 5]) {
      final life = _Life.of(Preset.broadleaf, seed);
      final n = life.n;
      final field = n.takeLand(_field(n, life.r).cells);
      final wood = field.where((i) => n.forest.startWood[i]).length;
      expect(wood, greaterThan(field.length ~/ 4), reason: 'seed $seed');
      life.live(10);
      expect(_wooded(n, field), 0, reason: 'seed $seed');
      n.giveBack(field);
      for (final i in field) {
        expect(n.forest.taken[i], isFalse);
        expect(n.pasture.grass[i], 0);
        expect(n.pasture.grassMax[i], greaterThan(0));
      }
      life.live(200);
      expect(
        _wooded(n, field),
        greaterThanOrEqualTo(0.7 * wood),
        reason: 'seed $seed: of $wood cells of wood on the field',
      );
    }
  });

  test('a grove people took stands again when given back', () {
    final life = _Life.of(Preset.broadleaf, 1);
    final n = life.n;
    final grove = n.forest.groves.firstWhere(
      (g) =>
          g.state == GroveState.standing &&
          g.cells.every((i) => !n.pasture.rock[i]),
    );
    expect(n.takeLand(grove.cells), unorderedEquals(grove.cells));
    life.live(1);
    expect(grove.state, GroveState.taken);
    n.giveBack(grove.cells);
    expect(grove.state, GroveState.standing);
    expect(grove.cells.every((i) => !n.forest.taken[i]), isTrue);
  });

  test('opened water brings the mainland\'s animals back within 50 years', () {
    for (var seed = 1; seed <= 2; seed++) {
      final life = _Life.of(Preset.broadleaf, seed, years: 5);
      final kinds = [
        for (final s in life.n.wildlife.kinds)
          if (life.count(s) > 0) s,
      ];
      final fence = life.n.fenceWater(2);
      life.live(10);
      final gone = [
        for (final s in kinds)
          if (life.count(s) == 0) s,
      ];
      expect(gone, isNotEmpty, reason: 'seed $seed');
      life.n.giveBack(fence);
      for (final i in fence) {
        expect(life.n.pasture.closed[i], isFalse);
      }
      final back = <Species, int>{};
      for (var y = 1; y <= 50; y++) {
        life.live(1);
        for (final s in gone) {
          if (life.count(s) > 0) back[s] ??= y;
        }
      }
      expect(
        back.keys,
        unorderedEquals(gone),
        reason: 'seed $seed: back in years $back',
      );
    }
  });

  test('islanders driven off an island do not come back, nor crowd the '
      'next one', () {
    for (var seed = 1; seed <= 6; seed++) {
      final life = _Life.of(Preset.archipelago, seed, years: 5);
      final n = life.n, w = n.wildlife, m = n.map, size = life.size;
      final islands = m.piecesFor(0);
      // The island to fence: the one, the largest aside, with the most
      // drinkers on it; the next one: the island nearest it.
      final drinkers = <int, int>{};
      for (final a in w.all) {
        final i = life.cellOf(a);
        if (a.species.dry || i == null || !m.land[i]) continue;
        final c = islands.id[i];
        if (c != islands.largest) drinkers[c] = (drinkers[c] ?? 0) + 1;
      }
      final island =
          (drinkers.entries.toList()..sort(
                (a, b) =>
                    b.value != a.value ? b.value - a.value : a.key - b.key,
              ))
              .first
              .key;
      final cells = [
        for (var i = 0; i < size * size; i++)
          if (islands.id[i] == island) i,
      ];
      var next = -1, nearest = size * size * 2;
      for (var j = 0; j < size * size; j++) {
        final c = islands.id[j];
        if (c < 0 || c == island) continue;
        for (final i in cells) {
          final dx = i % size - j % size, dy = i ~/ size - j ~/ size;
          if (dx * dx + dy * dy < nearest) {
            nearest = dx * dx + dy * dy;
            next = c;
          }
        }
      }
      // The islanders: the kinds that do not swim, each island its own.
      final kinds = [
        for (final s in w.kinds)
          if (s.swim == 0) s,
      ];
      int on(Species s, int piece) => w.all
          .where((a) => a.species == s && !a.leaving && w.pieceOf(a) == piece)
          .length;
      double mean(List<int> v) => v.fold(0, (a, b) => a + b) / v.length;
      final before = {for (final s in kinds) s: <int>[]};
      life.live(
        10,
        each: () {
          for (final s in kinds) {
            before[s]!.add(on(s, next));
          }
        },
      );
      final driven = [
        for (final s in kinds)
          if (!s.dry && on(s, island) > 0) s,
      ];
      expect(driven, isNotEmpty, reason: 'seed $seed');
      // The islanders of the fenced island, by number: none of them may
      // stand on other land, now or later.
      final islanders = [
        for (final a in w.all)
          if (a.species.swim == 0 && w.pieceOf(a) == island) a.id,
      ];
      expect(islanders, isNotEmpty, reason: 'seed $seed');
      void stayHome(String when) {
        for (final id in islanders) {
          final a = w.byId(id);
          if (a == null) continue;
          final i = life.cellOf(a);
          if (i == null) continue;
          final c = islands.id[i];
          expect(
            c < 0 || c == island,
            isTrue,
            reason: 'seed $seed $when: ${a.species.name} $id on island $c',
          );
        }
      }

      final closed = n.fenceWater(2, among: cells);
      expect(closed, isNotEmpty);
      expect(closed.every((i) => islands.id[i] == island), isTrue);
      stayHome('at the fence');
      final after = {for (final s in kinds) s: <int>[]};
      life.live(
        50,
        each: () {
          for (final s in kinds) {
            after[s]!.add(on(s, next));
          }
        },
      );
      for (final a in w.all) {
        final i = life.cellOf(a);
        if (a.species.dry || i == null) continue;
        expect(
          islands.id[i],
          isNot(island),
          reason: 'seed $seed: a ${a.species.name} on the fenced island',
        );
      }
      for (final s in driven) {
        expect(on(s, island), 0, reason: 'seed $seed: ${s.name}');
      }
      stayHome('after 50 years');
      // On land no newcomer comes to, a kind at its floor stands at one to
      // three over it at the end of a year, fence or no fence: so the
      // next island is held to what it fed before the fence. Ten years at
      // a floor of ten wander by as much as 1.6 with no one coming over
      // (seed 4, mouflon: 10.1, then 11.4; seed 5, ibex: 9.4, then 11.0),
      // hence two more. The check by number above is the guard. A kind
      // that was missing there in some year of the ten comes back to
      // the island as to land it died out on (seed 5, rabbit: 0 for
      // seven years, then 3, 8, 13): it is held to what the island feeds
      // and the three over it.
      for (final s in kinds) {
        final was = mean(before[s]!);
        final now = mean(after[s]!.sublist(after[s]!.length - 10));
        final most = before[s]!.contains(0)
            ? math.max(was, w.capBy[s]?[next] ?? 0) + 3
            : was + 2.0;
        expect(
          now,
          lessThanOrEqualTo(most),
          reason:
              'seed $seed: ${s.name} on island $next, before the fence '
              '${before[s]}, the last ten years ${after[s]!.sublist(40)}, '
              'capacity ${w.capBy[s]?[next]}',
        );
      }
    }
  });

  test('land people take loses its lava and ashfall', () {
    final life = _Life.of(Preset.broadleaf, 1);
    final n = life.n;
    final (:middle, cells: field) = _field(n, life.r);
    final got = n.takeLand(field);
    expect(got.length, greaterThan(4));
    // Layers lie on a field's cells before it is taken: lay them on the
    // cells of a second field, then take that one.
    final other = [
      for (var i = 0; i < n.map.size * n.map.size; i++)
        if (n.map.land[i] && !n.pasture.rock[i] && !n.forest.taken[i]) i,
    ].take(12).toList();
    for (final i in other.take(6)) {
      n.forest.coverWithLava(i, 50);
    }
    for (final i in other.skip(6)) {
      n.forest.dropAsh(i, 50);
    }
    final taken = n.takeLand(other);
    expect(taken, hasLength(12));
    for (final i in taken) {
      expect(n.forest.lava[i], 0, reason: 'cell $i');
      expect(n.forest.ashfall[i], 0, reason: 'cell $i');
    }
    n.giveBack(taken);
    for (final i in taken) {
      expect(n.forest.lava[i], 0, reason: 'cell $i');
      expect(n.forest.ashfall[i], 0, reason: 'cell $i');
    }
  });

  test('land people take glows no more', () {
    final c = StartConditions.of(Preset.volcanicIsland);
    final land = World.create(c, 1).land;
    final n = Nature.start(land, c, WorldRandom(1 * 7919 + 17));
    final r = WorldRandom(1 + 101);
    n.arrive(r);
    final v = n.volcano, size = n.map.size;
    v.wake(n.wildlife, n.pasture, r, now: true);
    // On until the eruption is over, its fire out and its lava glowing.
    for (var k = 0; v.phase != VolcanoPhase.quiet || n.fire.burning; k++) {
      expect(k, lessThan(Nature.stepsPerYear), reason: 'it never slept');
      n.step(r);
    }
    v.takeChanged();
    List<int> hot(Volcano v) => [
      for (var i = 0; i < size * size; i++)
        if (v.heat[i] > 0) i,
    ];
    final was = hot(v);
    expect(was.length, greaterThan(4));
    // A field on half of it, a fence round the rest.
    final field = n.takeLand(was.sublist(0, was.length ~/ 2));
    expect(field, isNotEmpty);
    final fenced = n.fenceWater(1 << 20, among: was.sublist(was.length ~/ 2));
    expect(fenced, isNotEmpty);
    final taken = [
      for (final i in was)
        if (n.forest.taken[i]) i,
    ];
    expect(taken, containsAll(field));
    expect(taken.length, greaterThan(field.length), reason: 'none fenced');
    for (final i in taken) {
      expect(v.heat[i], 0, reason: 'cell $i');
    }
    // The painter draws them anew.
    expect(v.takeChanged(), containsAll(taken));
    // The rock people do not take glows on, and the volcano writes what
    // glows.
    final rock = [
      for (final i in was)
        if (!n.forest.taken[i]) i,
    ];
    expect(rock, isNotEmpty);
    expect(hot(v), rock);
    expect(v.active, isTrue);
    expect(Volcano.fromJson(v.toJson(), land, c).heat, v.heat);

    // Glowing on two cells people may take, with the animals fleeing it:
    // taking those, people take the last glow, and none flees any more.
    final json = n.toJson();
    final free = [
      for (var i = 0; i < size * size; i++)
        if (n.map.land[i] && !n.pasture.rock[i] && !n.forest.taken[i]) i,
    ].take(2).toList();
    json['volcano'] = {
      'heat': [
        for (final i in free) ...[i, 5.0],
      ],
    };
    final m = Nature.fromJson(json, land, c);
    expect(m.volcano.active, isTrue);
    for (final a in m.wildlife.all) {
      a.fleeing = true;
    }
    expect(m.takeLand(free), free);
    expect(m.volcano.heat.every((h) => h == 0), isTrue);
    expect(m.volcano.active, isFalse);
    expect(m.volcano.toJson(), isEmpty);
    expect(m.wildlife.all.where((a) => a.fleeing), isEmpty);
  });
}
