// The acceptance of the world's people (plan
// `docs/records/2026-11-03-world-people-plan.md`, task 10): on every
// preset, at less, usual and more water, the first tribe lives on. One
// file per preset, run one at a time before a merge, not in each check:
//
//   TZ=UTC flutter test -j 1 tool/people_acceptance
//
// Each file prints a row for each of its worlds, a table for each water,
// and the cost of a year with people against the same world without.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/chronicle.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/dwelling.dart';
import 'package:saqlume/world/sim/people/ferry.dart';
import 'package:saqlume/world/sim/people/knowledge.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/people/settlement.dart';
import 'package:saqlume/world/sim/people/tribe.dart';
import 'package:saqlume/world/sim/people/well.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

import '../nature_acceptance/acceptance.dart';

/// The seeds of the worlds of each water.
const peopleSeeds = [1, 2, 3, 4];

/// The years each world lives after its people came.
const peopleYears = 300;

/// The owner's bar (11:49): of the 12 worlds of a preset, the first tribe
/// lives to the end in at least [firstAliveAtLeast] of its preset; in a
/// world it lives in, it knows at least [knowsAtLeast] things; in more
/// than half of those
/// worlds there are more people at the end than came, and in more than
/// half the tribe knows stone ([Knowing.stone]; task 3 of the plan
/// `docs/records/2026-11-04-world-stone-plan.md`); the mean share of
/// the person-years that ended in thirst over the 12 worlds is at most
/// [thirstPer100] of its preset; and a year with people costs, on the same
/// seeds, at most [extraPer100AtMost] ms more than one without, per 100
/// living people (mean of the 12 worlds, every tribe).
///
/// The cost gate is [extraPer100AtMost] alone. The ratio and the ms of
/// [dearerAtMost] and [extraAtMost] are printed for information only, since
/// the tribe split: the cost of a split world grows with its people, not
/// with the ratio to a world without them.
///
/// Growth in more than half, not in every world, is the ruling of fix
/// round 1 of task 10 of the plan
/// `docs/records/2026-11-03-world-people-plan.md`: births follow welfare
/// over a line, so a tribe at the line may end where it began.
///
/// The files run one at a time (`flutter test -j 1`, fix round 2): files
/// run side by side load the machine, and the cost is judged in ms. The
/// world with people and its twin without live a year in turn, each year
/// timed apart ([runTwins]), so that a change of load falls on both. A
/// failure of the cost counts only if a lone rerun of that preset fails
/// it too.
const knowsAtLeast = 3;

/// Per preset, the first tribe lives in at least this many of the 12 worlds.
/// Set on the run of 2026-11-05 (`2026-11-05-thirst-accept-people-3.log`,
/// on the head rebased onto main, after main's hunger-on-the-way work),
/// at the owner's word of 2026-11-05 «Принять и показать»: the bar is the
/// measured count, at most 7. The earlier runs gave 141 of 180 before the
/// rebase; run 3 gives 149 of 180. The highlands and the tundra, then 4
/// and 6, rose to 7 on the run of 2026-11-06
/// (`2026-11-06-first-survive-accept-people.log`: 8 and 8, 152 of 180),
/// once a tribe went toward the land not seen only for no less food. It
/// is a ratchet against getting worse. The highlands fell to 6 with fire
/// (`2026-11-11-fire-step.log`, base 7, all presets 155 to 155): a tribe
/// of six or seven at the edge lived or died as the random numbers went
/// after fire came, a coin, not harm of fire; lowered to 6 at the owner's
/// word of 2026-11-11 «опускай храповик до 6».
const firstAliveAtLeast = <Preset, int>{
  Preset.archipelago: 7,
  Preset.highlands: 6,
  Preset.midlands: 7,
  Preset.taiga: 7,
  Preset.drySubtropics: 7,
  Preset.delta: 7,
  Preset.steppe: 7,
  Preset.marsh: 7,
  Preset.savanna: 7,
  Preset.broadleaf: 7,
  Preset.jungle: 7,
  Preset.lakeland: 7,
  Preset.volcanicIsland: 7,
  Preset.tundra: 7,
  Preset.desert: 7,
};

/// Per preset, the most deaths of thirst per 100 person-years, as the mean
/// share over its 12 worlds. Set on the run of 2026-11-05
/// (`2026-11-05-thirst-accept-people-3.log`, on the head rebased onto main,
/// after main's hunger-on-the-way work): the mean share of the preset times
/// 1.5, rounded up to a tenth, at least 0.1. The earlier runs: the first
/// log of that day had the shares 25 times too small (the factor was fixed
/// after it: each tick adds n / [World.ticksPerYear] years), and the second
/// was taken before the rebase.
const thirstPer100 = <Preset, double>{
  Preset.archipelago: 0.1,
  Preset.highlands: 0.1,
  Preset.midlands: 0.1,
  Preset.taiga: 0.1,
  Preset.drySubtropics: 0.2,
  Preset.delta: 0.5,
  Preset.steppe: 0.1,
  Preset.marsh: 0.1,
  Preset.savanna: 0.2,
  Preset.broadleaf: 0.1,
  Preset.jungle: 0.1,
  Preset.lakeland: 0.1,
  Preset.volcanicIsland: 0.1,
  Preset.tundra: 0.1,
  Preset.desert: 0.1,
};

/// The ratio and the ms a year with people may cost over one without, for
/// information only since the tribe split: they are printed, not gated.
const dearerAtMost = 1.25, extraAtMost = 4.0;

/// The most extra ms a year with people costs over one without, per 100
/// living people (mean over the measured years, every tribe), as the mean
/// of a preset's 12 worlds. Set on the no-split base run of 2026-11-06
/// (`2026-11-06-split-accept-people-base.log`, `tribesMost` 1): the worst
/// preset, drySubtropics, costs 35.9 ms per 100 people; times 1.25, rounded
/// up to 0.5 ms. The cost of a split world grows with its people, not with
/// the ratio to a world without them.
const extraPer100AtMost = 45.0;

/// The mean living people of [runs] over the measured years, per world.
double meanPeople(List<PeopleRun> runs) =>
    runs.fold(0.0, (a, r) => a + r.personYears) / (runs.length * peopleYears);

/// The extra ms a year costs per 100 living people, mean of [runs].
double extraPer100(List<PeopleRun> runs) {
  final ms = runs.fold(0.0, (a, r) => a + r.ms);
  final bare = runs.fold(0.0, (a, r) => a + r.bareMs);
  return 100 * ((ms - bare) / runs.length) / math.max(meanPeople(runs), 1e-9);
}

/// One world's people over [peopleYears] after they came, and the same
/// world's cost of a year without them.
final class PeopleRun {
  PeopleRun._(this.lived, this.water, this.bareMs, this.bareBurnt, this._watch);

  /// The world that lived, with people.
  final AcceptanceRun lived;

  /// The water of the world.
  final Amount water;

  /// The milliseconds a year took after the people came, on average, in
  /// the same world without people.
  final double bareMs;

  /// The trees burnt after the people came ([AcceptanceRun.burntAfter]) in
  /// the same world without people.
  final int bareBurnt;

  /// The trees burnt after the people came, in the world with them.
  int get burntAfter => lived.burntAfter(arrived);

  /// What was watched tick by tick.
  final _Watch _watch;

  World get world => lived.world;
  People get people => world.people;
  int get seed => lived.seed;

  /// The first tribe living at the end, if one does.
  Tribe? get tribe => people.tribe;

  /// Whether the first tribe lives to the end: none other came, and a
  /// tribe lives.
  bool get firstAlive => people.comings == 1 && people.tribes.isNotEmpty;

  /// How many came, how many live at the end in every tribe.
  int get came => _watch.came;
  int get living => people.tribes.fold(0, (n, t) => n + t.people.length);

  /// The year the tribe came in, and the year it died out in, if it did.
  int get arrived => _watch.arrived!;
  int? get diedIn => _watch.diedIn;

  /// What the tribe living at the end knows, by kind.
  List<Known> get knows => tribe?.knowledge.entries ?? const [];

  /// The people who died of thirst (`people.lives.thirst`).
  int get thirst => people.lives.thirst;

  /// The years the living people of every tribe lived, summed over the ticks.
  double get personYears => _watch.personYears;

  /// The tribes that split off from another, and the tribes living at the
  /// end.
  int get splits => people.nextTribe - people.comings;
  int get livingTribes => people.tribes.length;

  /// The people who starved, and per 100 person-years.
  int get starved => people.tally.starved;
  double get starvedRate => 100 * starved / math.max(personYears, 1e-9);

  /// The deaths of thirst per 100 person-years.
  double get thirstRate => 100 * thirst / math.max(personYears, 1e-9);

  /// The ticks the camp stood that far from water.
  int get dryTicks => _watch.dryTicks;

  /// The milliseconds a year took after the people came, on average.
  double get ms => lived.msPerYearAfter(arrived);

  /// [ms] over [bareMs].
  double get dearer => ms / bareMs;

  /// The most people the tribe ever had.
  int get most => _watch.most;

  /// The ticks the first tribe lived knowing dwellings
  /// ([Tribe.knowsShelter]), those of them it stood at its camp, neither
  /// moving nor on a route, and those it stood at a roof of its own,
  /// whole, there.
  int get knownTicks => _watch.knownTicks;
  int get campTicks => _watch.campTicks;
  int get roofTicks => _watch.roofTicks;

  /// The years from the coming of the tribe living at the end to the year
  /// it learnt to knap stone ([Knowing.stone]); null if it knows none.
  int? get stoneAfter => [
    for (final k in knows)
      if (k.what == Knowing.stone) k.year - arrived,
  ].firstOrNull;

  /// The years from the coming of the tribe living at the end to the year
  /// it learnt dwellings ([Knowing.shelter]); null if it knows none.
  int? get shelterAfter => [
    for (final k in knows)
      if (k.what == Knowing.shelter) k.year - arrived,
  ].firstOrNull;

  /// The years from the coming of the tribe living at the end to the year
  /// it learnt to make fire ([Knowing.fire]); null if it knows none.
  int? get fireAfter => [
    for (final k in knows)
      if (k.what == Knowing.fire) k.year - arrived,
  ].firstOrNull;

  /// The years from the coming of the tribe living at the end to the year
  /// it learnt to dig wells ([Knowing.well]); null if it knows none.
  int? get wellAfter => [
    for (final k in knows)
      if (k.what == Knowing.well) k.year - arrived,
  ].firstOrNull;

  /// The years from the coming of the tribe living at the end to the year
  /// it learnt to quarry stone ([Knowing.quarry]); null if it knows none.
  int? get quarryAfter => [
    for (final k in knows)
      if (k.what == Knowing.quarry) k.year - arrived,
  ].firstOrNull;

  /// The years from the coming of the tribe living at the end to the year
  /// it learnt to tie rafts ([Knowing.raft]); null if it knows none.
  int? get raftAfter => [
    for (final k in knows)
      if (k.what == Knowing.raft) k.year - arrived,
  ].firstOrNull;

  /// The crossings ready at the end ([People.crossings]), by the water they
  /// cross ([Ferry.kind]), and those tied in part.
  ({int river, int lake, int sea, int tying}) get crossings {
    var river = 0, lake = 0, sea = 0, tying = 0;
    for (final c in people.crossings) {
      if (!c.ready) {
        tying++;
        continue;
      }
      switch (c.kind(world.land)) {
        case Water.river:
          river++;
        case Water.lake:
          lake++;
        default:
          sea++;
      }
    }
    return (river: river, lake: lake, sea: sea, tying: tying);
  }

  /// The pieces of the land people walk without the crossings, fords and
  /// all ([PeopleMap.pieces] of a map with no crossings), that a living
  /// tribe camps on at the end.
  int get campPieces {
    final m = PeopleMap(
      world.land,
      world.nature.map,
      presetCold: world.conditions.preset.cold,
    );
    return {
      for (final t in people.tribes)
        if (t.people.isNotEmpty && m.pieces.id[t.camp] >= 0)
          m.pieces.id[t.camp],
    }.length;
  }

  /// Whether the first tribe, living at the end, has a house of stone
  /// standing ([Frame.stone]).
  bool get firstStoneHouse {
    final t = people.tribe;
    return t != null &&
        people.dwellings.any(
          (d) => d.tribe == t.id && d.frame == Frame.stone && d.standing,
        );
  }

  /// The ores the first tribe, living at the end, found in the rock it
  /// quarried ([Knowing.ore]), salt aside.
  List<Ore> get ores => [
    for (final k in knows)
      if (k.what == Knowing.ore && k.ore != Ore.salt) ?k.ore,
  ];

  /// The most lines of the quarry's chronicle ([ChronicleEvent.learnedQuarry],
  /// [ChronicleEvent.builtStoneHouse], [ChronicleEvent.foundOre]) the world
  /// wrote in any hundred years.
  int get quarryLines {
    const kinds = {
      ChronicleEvent.learnedQuarry,
      ChronicleEvent.builtStoneHouse,
      ChronicleEvent.foundOre,
    };
    final ticks = [
      for (final e in world.chronicle.entries)
        if (kinds.contains(e.event)) e.tick,
    ];
    var most = 0;
    for (var a = 0, b = 0; b < ticks.length; b++) {
      while (ticks[b] - ticks[a] >= 100 * World.ticksPerYear) {
        a++;
      }
      most = math.max(most, b - a + 1);
    }
    return most;
  }

  /// Whether the first tribe, living at the end, has dug a well with
  /// water ([Pit.water]).
  bool get firstWell {
    final t = people.tribe;
    return t != null &&
        people.wells.any((p) => p.tribe == t.id && p.state == Pit.water);
  }

  /// The pits dug for wells at the end, of every tribe: wells with water,
  /// dry ones, those being dug and those left half dug, no living tribe
  /// digging them ([Tribe.digAt]).
  ({int water, int dry, int digging, int left}) get pits {
    var water = 0, dry = 0, digging = 0, left = 0;
    for (final p in people.wells) {
      switch (p.state) {
        case Pit.water:
          water++;
        case Pit.dry:
          dry++;
        case Pit.digging:
          if (people.tribes.any((t) => t.digAt == p.cell)) {
            digging++;
          } else {
            left++;
          }
      }
    }
    return (water: water, dry: dry, digging: digging, left: left);
  }

  /// The ticks the first tribe lived, and those of them it stood camped by
  /// a well with water and no other water near ([_Watch.tick]).
  int get livedTicks => _watch.livedTicks;
  int get wellTicks => _watch.wellTicks;

  /// Whether the first tribe, living at the end, makes fire taken from a
  /// wildfire it saw ([Tribe.fireYear]).
  bool get fireFromBlaze {
    final t = people.tribe;
    return t != null && t.knowsFire && t.fireYear != null;
  }

  /// Whether the first tribe, living at the end, has fuel by its camp
  /// ([People.fuelAt]).
  bool get fuelAtEnd {
    final t = people.tribe;
    return t != null && people.fuelAt(world, t);
  }

  /// The ticks the first tribe lived knowing fire, and those of them its
  /// hearth burnt ([Tribe.lit]).
  int get fireTicks => _watch.fireTicks;
  int get litTicks => _watch.litTicks;

  /// The dwellings standing at the end, of every tribe: huts, of bone,
  /// of stone, and those of them left.
  ({int huts, int bones, int stones, int left}) get dwellings {
    var huts = 0, bones = 0, stones = 0, left = 0;
    for (final d in people.dwellings) {
      if (!d.standing) continue;
      switch (d.frame) {
        case Frame.poles:
          huts++;
        case Frame.bones:
          bones++;
        case Frame.stone:
          stones++;
      }
      if (d.leftYear != null) left++;
    }
    return (huts: huts, bones: bones, stones: stones, left: left);
  }

  /// Whether a tree stands anywhere in the world at the end.
  bool get hasTrees => world.nature.forest.tree.any((t) => t != null);

  /// The settlements standing at the end, of every tribe.
  List<Settlement> get settlements => people.settlements;

  /// The settlements at the end whose tribe is gone.
  int get orphans => [
    for (final s in settlements)
      if (!people.tribes.any((t) => t.id == s.tribe)) s,
  ].length;

  /// The deaths of illness per 100 person-years.
  double get illRate => 100 * people.lives.ill / math.max(personYears, 1e-9);

  /// The cells people may walk at the end, and those of them with stone
  /// to hand on rock ([PeopleMap.rockStone]) and as pebbles.
  ({int walk, int rock, int pebbles}) get stoneLand {
    final m = people.mapOf(world);
    var walk = 0, rock = 0, pebbles = 0;
    for (var i = 0; i < m.walk.length; i++) {
      if (!m.walk[i]) continue;
      walk++;
      final v = m.stoneAt(i);
      if (v >= PeopleMap.rockStone) {
        rock++;
      } else if (v > 0) {
        pebbles++;
      }
    }
    return (walk: walk, rock: rock, pebbles: pebbles);
  }
}

/// Watches a world tick by tick for [PeopleRun].
final class _Watch {
  int? arrived, diedIn;
  var came = 0, most = 0, dryTicks = 0;
  var knownTicks = 0, campTicks = 0, roofTicks = 0;
  var fireTicks = 0, litTicks = 0;
  var livedTicks = 0, wellTicks = 0;
  var personYears = 0.0;

  void tick(World w) {
    final people = w.people, t = people.tribe;
    final n = t?.people.length ?? 0;
    if (t != null && arrived == null) {
      arrived = t.arrivedYear;
      came = t.arrivedCount;
    }
    if (arrived != null && t == null && diedIn == null) diedIn = w.year;
    if (t != null && people.mapOf(w).drinkSteps[t.camp] > Tribe.campWater) {
      dryTicks++;
    }
    final all = people.tribes.fold(0, (a, x) => a + x.people.length);
    personYears += all / World.ticksPerYear;
    most = math.max(most, n);
    if (t != null) livedTicks++;
    // Camped by a well, as the design measures it: the nearest place to
    // drink ([People.drinkOf]) within [Tribe.campSteps] of the camp, and a
    // well with water that near, nearer than the water of the land.
    // The camp is the cell set, walked to or stood at: desert tribes are
    // on their way much of the time.
    if (t != null && people.wells.isNotEmpty) {
      final m = people.mapOf(w), size = m.size, camp = t.camp;
      final near = people.drinkOf(w).steps[camp];
      if (near <= t.campSteps &&
          people.wells.any((p) {
            final d =
                (p.cell % size - camp % size).abs() +
                (p.cell ~/ size - camp ~/ size).abs();
            return p.state == Pit.water &&
                d <= near &&
                d < m.drinkSteps[camp] - 1;
          })) {
        wellTicks++;
      }
    }
    if (t != null && t.knowsFire) {
      fireTicks++;
      if (t.lit) litTicks++;
    }
    if (t != null && t.knowsShelter) {
      knownTicks++;
      if (!t.moving && !t.onRoute) {
        campTicks++;
        if (people
            .dwellingsAt(t.camp)
            .any((d) => d.tribe == t.id && d.standing)) {
          roofTicks++;
        }
      }
    }
  }
}

/// [p]'s world from [seed] at [water], forest and mountains usual, with
/// lightning as the game has it, living until [peopleYears] after its
/// people came; and beside it, a year in turn ([runTwins]), the same world
/// without people, for the cost of a year.
PeopleRun peopleRun(Preset p, int seed, Amount water) {
  final watch = _Watch();
  final (lived, bare) = runTwins(
    p,
    seed,
    water: water,
    years: People.arriveYear + peopleYears,
    fire: true,
    tick: watch.tick,
  );
  expect(watch.arrived, isNotNull, reason: '${p.name} $seed: none came');
  return PeopleRun._(
    lived,
    water,
    bare.msPerYearAfter(watch.arrived!),
    bare.burntAfter(watch.arrived!),
    watch,
  );
}

String _f1(double v) => v.toStringAsFixed(1);

/// A row of one world: the tribe at the end, what it knows, how its people
/// died and were born, and the cost of a year.
String peopleRow(PeopleRun r) {
  final pp = r.people, food = pp.tally, hunts = pp.hunts, lives = pp.lives;
  final kinds = {
    for (final k in Knowing.values) k: r.knows.where((e) => e.what == k).length,
  };
  final killed = hunts.killed.values.fold(0, (a, b) => a + b);
  return 'seed ${r.seed} ${r.water.name.padRight(5)} '
      '${r.firstAlive ? 'lives' : 'DIED${r.diedIn == null ? '' : ' y${r.diedIn}'}'} '
      '${r.came}->${r.living} (first tribe most ${r.most}, '
      'splits ${r.splits}, tribes ${r.livingTribes}) '
      '| first tribe knows ${r.knows.length} '
      '(${[for (final k in Knowing.values) '${k.name} ${kinds[k]}'].join(', ')}) '
      '| born ${lives.born}, died: hunger ${food.starved} '
      '(${r.starvedRate.toStringAsFixed(2)} per 100 person-years), '
      'poison ${food.diedOfPoison}/${food.poisoned}, hunters $killed '
      '${hunts.killed.entries.map((e) => '${e.key.name}:${e.value}').join(' ')}, '
      'hunting ${hunts.diedHunting}, ill ${lives.ill}, old ${lives.old}, '
      'fire ${lives.burnt}, lost ${lives.lost}, thirst ${r.thirst} '
      '(${r.thirstRate.toStringAsFixed(2)} per 100 person-years, '
      'first tribe dry ticks ${r.dryTicks}) | moves ${lives.moves} '
      '(told ${lives.toldMoves}), '
      'big game ${hunts.won.values.fold(0, (a, b) => a + b)}/'
      '${hunts.tried.values.fold(0, (a, b) => a + b)}, '
      'of them hunters ${_hunters(hunts.won)}/${_hunters(hunts.tried)}, '
      'small ${food.caught} | stone '
      '${r.stoneAfter == null ? '-' : 'y+${r.stoneAfter}'} '
      '| fire ${r.fireAfter == null ? '-' : 'y+${r.fireAfter}'}'
      '${r.fireFromBlaze ? ' from a wildfire' : ''}, lit '
      '${r.litTicks}/${r.fireTicks} ticks, fuel at the end ${r.fuelAtEnd} '
      '| well ${r.wellAfter == null ? '-' : 'y+${r.wellAfter}'}, pits '
      '${r.pits.water}/${r.pits.dry}/${r.pits.digging}/${r.pits.left}, '
      'by a well ${r.wellTicks}/${r.livedTicks} ticks '
      '| quarry ${r.quarryAfter == null ? '-' : 'y+${r.quarryAfter}'}, '
      'quarries ${r.people.quarries.length}, worked out '
      '${r.people.worked.length}, ores '
      '${r.ores.isEmpty ? '-' : r.ores.map((o) => o.name).join(' ')} '
      '| raft ${r.raftAfter == null ? '-' : 'y+${r.raftAfter}'}, '
      'crossings river ${r.crossings.river} lake ${r.crossings.lake} '
      'sea ${r.crossings.sea} tying ${r.crossings.tying}, '
      'camps on ${r.campPieces} pieces '
      '| shelter ${r.shelterAfter == null ? '-' : 'y+${r.shelterAfter}'}, '
      'huts ${r.dwellings.huts}, bone ${r.dwellings.bones}, '
      'stone ${r.dwellings.stones}, left ${r.dwellings.left}, ill '
      '${r.illRate.toStringAsFixed(2)} per 100 person-years '
      '| ${_f1(r.ms)} ms/y vs ${_f1(r.bareMs)} '
      '(x${r.dearer.toStringAsFixed(2)})';
}

/// The hunts of [counts] (won or tried) after hunters ([Species.hunter]).
int _hunters(Map<Species, int> counts) => [
  for (final MapEntry(:key, :value) in counts.entries)
    if (key.hunter) value,
].fold(0, (a, b) => a + b);

/// The median of [v], which is not empty: of an even number, the lower of
/// the middle two.
int _median(List<int> v) => (v.toList()..sort())[(v.length - 1) ~/ 2];

/// The share of the land people walk with rock to hand below which a
/// preset has little stone, named so in [stoneLine]: of the 15, only the
/// delta, with no rock at all (2026-11-04); the next, the marsh and the
/// steppe, have 3 %. Its tribes learn stone by pebbles alone, and the
/// bar is the same for it.
const littleRock = 0.01;

/// The stone of [runs]: in how many of the worlds the first tribe lives in
/// it knows stone and how many years after it came it learnt it, and how
/// much of the land people walk has stone to hand, all worlds together.
String stoneLine(List<PeopleRun> runs) {
  final alive = runs.where((r) => r.firstAlive).toList();
  final after = [for (final r in alive) ?r.stoneAfter];
  var walk = 0, rock = 0, pebbles = 0;
  for (final r in runs) {
    final l = r.stoneLand;
    walk += l.walk;
    rock += l.rock;
    pebbles += l.pebbles;
  }
  String pc(int n) => (100 * n / math.max(walk, 1)).toStringAsFixed(1);
  return 'stone: known in ${after.length} of ${alive.length} living'
      '${after.isEmpty ? '' : ', median ${_median(after)} y after coming '
                '(${after.join(' ')})'}'
      '; walk land with rock ${pc(rock)} %, pebbles ${pc(pebbles)} %'
      '${rock < littleRock * walk ? '; LITTLE STONE: rock under 1 %' : ''}';
}

/// The dwellings of [runs]: in how many of the worlds the first tribe
/// lives in it knows dwellings and how many years after it came it learnt
/// them, the dwellings standing at the end, and the deaths of illness per
/// 100 person-years, all worlds together.
String shelterLine(List<PeopleRun> runs) {
  final alive = runs.where((r) => r.firstAlive).toList();
  final after = [for (final r in alive) ?r.shelterAfter];
  var huts = 0, bones = 0, stones = 0, left = 0, ill = 0, years = 0.0;
  for (final r in runs) {
    final d = r.dwellings;
    huts += d.huts;
    bones += d.bones;
    stones += d.stones;
    left += d.left;
    ill += r.people.lives.ill;
    years += r.personYears;
  }
  return 'shelter: known in ${after.length} of ${alive.length} living'
      '${after.isEmpty ? '' : ', median ${_median(after)} y after coming '
                '(${after.join(' ')})'}'
      '; standing at the end huts $huts, bone $bones, stone $stones, '
      'left $left; ill $ill, '
      '${(100 * ill / math.max(years, 1e-9)).toStringAsFixed(3)} per 100 '
      'person-years';
}

/// The fire of [runs]: in how many of the worlds the first tribe lives in
/// it makes fire, of them with fuel by the camp at the end, and how many
/// years after it came it learnt it; how many took it from a wildfire; in
/// how many of those that know both fire came before dwellings; the share
/// of the time knowing fire the hearth burnt; and the deaths of illness
/// and the births per 100 person-years, all worlds together.
String fireLine(List<PeopleRun> runs) {
  final alive = runs.where((r) => r.firstAlive).toList();
  final after = [for (final r in alive) ?r.fireAfter];
  final fuelled = alive.where((r) => r.fuelAtEnd).toList();
  final known = fuelled.where((r) => r.fireAfter != null).length;
  final blaze = alive.where((r) => r.fireFromBlaze).length;
  final both = [
    for (final r in alive)
      if (r.fireAfter case final f?)
        if (r.shelterAfter case final s?) (f, s),
  ];
  final first = both.where((b) => b.$1 < b.$2).length;
  var ill = 0, born = 0, years = 0.0, fire = 0, lit = 0;
  for (final r in runs) {
    ill += r.people.lives.ill;
    born += r.people.lives.born;
    years += r.personYears;
    fire += r.fireTicks;
    lit += r.litTicks;
  }
  String per100(int n) => (100 * n / math.max(years, 1e-9)).toStringAsFixed(3);
  return 'fire: known in ${after.length} of ${alive.length} living, '
      '$known of ${fuelled.length} with fuel at the end'
      '${after.isEmpty ? '' : ', median ${_median(after)} y after coming '
                '(${after.join(' ')})'}'
      '; from a wildfire $blaze; before dwellings in $first of '
      '${both.length} knowing both; lit '
      '${(100 * lit / math.max(fire, 1)).toStringAsFixed(1)} % of the time '
      'known; ill $ill, ${per100(ill)} per 100 person-years; born $born, '
      '${per100(born)} per 100 person-years';
}

/// The wells of [runs]: in how many of the worlds the first tribe lives
/// in it digs wells, and how many years after it came it learnt it; in
/// how many it has a well with water; the pits of every tribe at the end,
/// all worlds together: wells, dry, being dug and left; and the share of
/// the first tribe's time it stood camped by a well.
String wellLine(List<PeopleRun> runs) {
  final alive = runs.where((r) => r.firstAlive).toList();
  final after = [for (final r in alive) ?r.wellAfter];
  final watered = alive.where((r) => r.firstWell).length;
  var water = 0, dry = 0, digging = 0, left = 0, by = 0, lived = 0;
  for (final r in runs) {
    final p = r.pits;
    water += p.water;
    dry += p.dry;
    digging += p.digging;
    left += p.left;
    by += r.wellTicks;
    lived += r.livedTicks;
  }
  return 'well: known in ${after.length} of ${alive.length} living'
      '${after.isEmpty ? '' : ', median ${_median(after)} y after coming '
                '(${after.join(' ')})'}'
      '; a well with water in $watered; pits: water $water, dry $dry, '
      'digging $digging, left $left; camped by a well '
      '${(100 * by / math.max(lived, 1)).toStringAsFixed(1)} % of the time';
}

/// The quarries of [runs]: in how many of the worlds the first tribe
/// lives in it quarries stone, and how many years after it came it learnt
/// it; in how many of those it has a house of stone at the end; in how
/// many it found an ore, and which; the quarries and the cells worked out
/// at the end, all worlds together; and the most lines of the quarry's
/// chronicle a world wrote in a hundred years.
String quarryLine(List<PeopleRun> runs) {
  final alive = runs.where((r) => r.firstAlive).toList();
  final after = [for (final r in alive) ?r.quarryAfter];
  final housed = alive
      .where((r) => r.quarryAfter != null && r.firstStoneHouse)
      .length;
  final found = alive.where((r) => r.ores.isNotEmpty).toList();
  final ores = {for (final r in found) ...r.ores.map((o) => o.name)};
  var quarries = 0, worked = 0, lines = 0;
  for (final r in runs) {
    quarries += r.people.quarries.length;
    worked += r.people.worked.length;
    lines = math.max(lines, r.quarryLines);
  }
  return 'quarry: known in ${after.length} of ${alive.length} living'
      '${after.isEmpty ? '' : ', median ${_median(after)} y after coming '
                '(${after.join(' ')})'}'
      '; a house of stone at the end in $housed of ${after.length} knowing'
      '; an ore found in ${found.length}'
      '${ores.isEmpty ? '' : ' (${ores.join(' ')})'}'
      '; quarries $quarries, worked out $worked; chronicle lines at most '
      '$lines in a hundred years';
}

/// The rafts of [runs]: in how many of the worlds the first tribe lives
/// in it ties rafts and how many years after it came it learnt it, the
/// median over the living worlds counting one that never learnt as
/// later than any; the crossings ready at the end by water, all worlds
/// together, and over the rivers of each world the median and the most;
/// and in how many worlds the living tribes camp on more than one piece
/// of the land without the crossings ([PeopleRun.campPieces]).
String raftLine(List<PeopleRun> runs) {
  final alive = runs.where((r) => r.firstAlive).toList();
  final after = [for (final r in alive) ?r.raftAfter];
  // Never is later than any year: past the years the world lives.
  final all = [for (final r in alive) r.raftAfter ?? peopleYears + 1];
  var river = 0, lake = 0, sea = 0, tying = 0;
  for (final r in runs) {
    final c = r.crossings;
    river += c.river;
    lake += c.lake;
    sea += c.sea;
    tying += c.tying;
  }
  final rivers = [for (final r in runs) r.crossings.river];
  final pieces = [for (final r in runs) r.campPieces];
  final median = all.isEmpty ? null : _median(all);
  return 'raft: known in ${after.length} of ${alive.length} living'
      '${after.isEmpty ? '' : ', median of knowing ${_median(after)} y after '
                'coming (${after.join(' ')})'}'
      '${median == null ? '' : '; median of living '
                '${median > peopleYears ? 'never' : '$median y'}'}'
      '; crossings ready: river $river, lake $lake, sea $sea; tying $tying'
      '; river crossings a world median ${_median(rivers)}, most '
      '${rivers.fold(0, math.max)}; camps on more than one piece in '
      '${pieces.where((n) => n > 1).length} of ${runs.length} worlds '
      '(${pieces.join(' ')})';
}

/// The settlements of [runs]: in how many of the worlds with trees the
/// first tribe lives in a settlement stands at the end, how many stand in
/// all and how many of them their tribe lives in, the most land one holds,
/// those whose tribe is gone, and how many years after the coming they
/// were founded.
String settlementLine(List<PeopleRun> runs) {
  final alive = runs.where((r) => r.firstAlive && r.hasTrees).toList();
  final settled = alive.where((r) => r.settlements.isNotEmpty).length;
  final after = <int>[];
  var all = 0, home = 0, most = 0, orphans = 0;
  for (final r in runs) {
    for (final s in r.settlements) {
      all++;
      if (r.people.tribes.any((t) => t.id == s.tribe && t.camp == s.cell)) {
        home++;
      }
      most = math.max(most, s.land.length);
      after.add(s.founded - r.arrived);
    }
    orphans += r.orphans;
  }
  return 'settlement: standing in $settled of ${alive.length} living with '
      'trees; $all in all, $home lived in at the end; most land $most '
      '(at most ${People.settleMost}); $orphans of gone tribes'
      '${after.isEmpty ? '' : '; founded median ${_median(after)} y after '
                'coming (${after.join(' ')})'}';
}

/// The time at the camp of [runs], all worlds together: of the ticks the
/// first tribe lived knowing dwellings, the share it stood at its camp,
/// and the share it stood at a roof of its own there.
String campLine(List<PeopleRun> runs) {
  var known = 0, camp = 0, roof = 0;
  for (final r in runs) {
    known += r.knownTicks;
    camp += r.campTicks;
    roof += r.roofTicks;
  }
  String share(int n) =>
      known == 0 ? '-' : (100 * n / known).toStringAsFixed(1);
  return 'camp: after dwellings, first tribe at camp ${share(camp)}% of '
      '$known ticks, at its own roof ${share(roof)}%';
}

/// The fences of [runs]: in how many worlds the first tribe living at the
/// end knows them, the fenced settlements standing at the end and their
/// fenced cells, the people hunters killed, all of them and those inside
/// a fence ([HuntTally.killedInside]), and the attacks fences turned away
/// ([HuntTally.turnedAway]), as many as were to be expected.
String fenceLine(List<PeopleRun> runs) {
  final alive = runs.where((r) => r.firstAlive).toList();
  final known = alive.where((r) => r.tribe?.knowsFence ?? false).length;
  var fences = 0, cells = 0, killed = 0, inside = 0, away = 0.0;
  for (final r in runs) {
    for (final s in r.settlements) {
      if (s.fenced.isEmpty) continue;
      fences++;
      cells += s.fenced.length;
    }
    final h = r.people.hunts;
    killed += h.killed.values.fold(0, (a, b) => a + b);
    inside += h.killedInside;
    away += h.turnedAway;
  }
  return 'fence: known in $known of ${alive.length} living; fences standing '
      '$fences (cells $cells); killed by hunters $killed, inside fences '
      '$inside; attacks turned away by fences ${away.toStringAsFixed(1)}';
}

/// The hearths of [runs] against hunters: the people hunters killed, all
/// of them, those by the camp of their tribe ([HuntTally.killedAtCamp])
/// and of those, while its hearth burned ([HuntTally.killedAtLit]); and
/// the attacks burning hearths turned away ([HuntTally.turnedByFire]), as
/// many as were to be expected.
String hearthLine(List<PeopleRun> runs) {
  var killed = 0, atCamp = 0, atLit = 0, away = 0.0;
  for (final r in runs) {
    final h = r.people.hunts;
    killed += h.killed.values.fold(0, (a, b) => a + b);
    atCamp += h.killedAtCamp;
    atLit += h.killedAtLit;
    away += h.turnedByFire;
  }
  return 'hearth: killed by hunters $killed, by the camp $atCamp, by a '
      'burning hearth $atLit; attacks turned away by fire '
      '${away.toStringAsFixed(1)}';
}

/// The wildfires of [runs] after the people came: the trees burnt with
/// people ([PeopleRun.burntAfter]), of them those in fires a hearth set
/// alight (`NatureTally.hearthTrees`) and how many such fires there were,
/// against the trees burnt in the same worlds without people
/// ([PeopleRun.bareBurnt]); trees lava ran over count on both sides. And
/// the people who died in fire or lava, apart: in a hearth's fire, in
/// other fires and in lava where nothing burnt, each also in a hundred
/// person-years.
String wildfireLine(List<PeopleRun> runs) {
  var after = 0, hearth = 0, fires = 0, bare = 0, burnt = 0, byHearth = 0;
  var byLava = 0;
  var years = 0.0;
  for (final r in runs) {
    final t = r.world.nature.tally, lives = r.people.lives;
    after += r.burntAfter;
    hearth += t.hearthTrees;
    fires += t.hearthFires;
    bare += r.bareBurnt;
    burnt += lives.burnt;
    byHearth += lives.burntByHearth;
    byLava += lives.burntByLava;
    years += r.personYears;
  }
  final others = burnt - byHearth - byLava;
  String rate(int n) => (100 * n / math.max(years, 1e-9)).toStringAsFixed(4);
  return 'wildfire: trees burnt after people came $after with people '
      '($hearth by hearths, in $fires hearth fires), $bare without; people '
      'burnt $burnt: $byHearth by hearths, $others by other fires, $byLava '
      'by lava; per 100 person-years ${rate(byHearth)}, ${rate(others)}, '
      '${rate(byLava)}';
}

/// The hunts of [runs], all worlds together: of big game, of the hunters
/// among it by kind, and the people the hunters killed.
String huntLine(List<PeopleRun> runs) {
  final tried = <Species, int>{}, won = <Species, int>{};
  var attacks = 0, beatenOff = 0, killed = 0;
  for (final r in runs) {
    final h = r.people.hunts;
    for (final MapEntry(:key, :value) in h.tried.entries) {
      tried[key] = (tried[key] ?? 0) + value;
    }
    for (final MapEntry(:key, :value) in h.won.entries) {
      won[key] = (won[key] ?? 0) + value;
    }
    attacks += h.attacks;
    beatenOff += h.beatenOff;
    killed += h.killed.values.fold(0, (a, b) => a + b);
  }
  final hunters = [
    for (final s in tried.keys)
      if (s.hunter) '${s.name} ${won[s] ?? 0}/${tried[s]}',
  ];
  return 'hunts: big game ${won.values.fold(0, (a, b) => a + b)}/'
      '${tried.values.fold(0, (a, b) => a + b)}, of them hunters '
      '${_hunters(won)}/${_hunters(tried)}'
      '${hunters.isEmpty ? '' : ' (${hunters.join(', ')})'}; '
      'hunters went at people $attacks times, beaten off $beatenOff, '
      'killed $killed';
}

/// The dead of [runs], all worlds together, and those of hunger among
/// them.
String hungerLine(List<PeopleRun> runs) {
  var dead = 0, starved = 0, people = 0, years = 0.0;
  for (final r in runs) {
    years += r.personYears;
    final food = r.people.tally, lives = r.people.lives;
    final hunts = r.people.hunts;
    starved += food.starved;
    dead +=
        food.starved +
        food.diedOfPoison +
        hunts.killed.values.fold<int>(0, (a, b) => a + b) +
        hunts.diedHunting +
        lives.ill +
        lives.old +
        lives.burnt +
        lives.lost;
    people += r.came + lives.born;
  }
  return 'hunger: $starved of $dead dead '
      '(${(100 * starved / math.max(dead, 1)).toStringAsFixed(1)} %), '
      'of $people people, ${(100 * starved / math.max(years, 1e-9)).toStringAsFixed(3)} '
      'starved per 100 person-years over ${years.round()} '
      '(${(100 * starved / math.max(people, 1)).toStringAsFixed(1)} %); '
      'by world ${runs.map((r) => r.people.tally.starved).join(' ')}';
}

/// The share each food fed the people of [runs], all worlds together.
String foodShares(List<PeopleRun> runs) {
  final eaten = <String, double>{};
  for (final r in runs) {
    for (final MapEntry(:key, :value) in r.people.tally.eaten.entries) {
      eaten[key.name] = (eaten[key.name] ?? 0) + value;
    }
  }
  final all = eaten.values.fold(0.0, (a, b) => a + b);
  final names = eaten.keys.toList()
    ..sort((a, b) => eaten[b]!.compareTo(eaten[a]!));
  return 'food: ${[for (final n in names) '$n ${(100 * eaten[n]! / math.max(all, 1)).round()} %'].join(', ')}';
}

/// The worlds of [runs] the first tribe lives in to the end but has no
/// more people in than came.
List<PeopleRun> notGrown(List<PeopleRun> runs) => [
  for (final r in runs)
    if (r.firstAlive && r.living <= r.came) r,
];

/// The mean over [runs] of the deaths of thirst per 100 person-years.
double thirstShare(List<PeopleRun> runs) =>
    runs.fold(0.0, (a, r) => a + r.thirstRate) / runs.length;

/// The value of [p] in [map] named [name], or an error naming the preset.
T _of<T>(Map<Preset, T> map, String name, Preset p) =>
    map[p] ?? (throw StateError('no $name for ${p.name}'));

/// What [runs] of a preset break of the owner's bar.
List<String> peopleFailures(Preset p, List<PeopleRun> runs) {
  final fails = <String>[];
  final alive = runs.where((r) => r.firstAlive).toList();
  if (alive.length < _of(firstAliveAtLeast, 'firstAliveAtLeast', p)) {
    fails.add('first tribe lives in ${alive.length} of ${runs.length}');
  }
  final grown = alive.length - notGrown(runs).length;
  if (2 * grown <= alive.length) {
    fails.add('grew in $grown of ${alive.length} living');
  }
  for (final r in alive) {
    if (r.knows.length < knowsAtLeast) {
      fails.add('seed ${r.seed} ${r.water.name}: knows ${r.knows.length}');
    }
  }
  final knowing = alive.where((r) => r.stoneAfter != null).length;
  if (alive.isNotEmpty && 2 * knowing <= alive.length) {
    fails.add('stone known in $knowing of ${alive.length} living');
  }
  for (final r in runs) {
    final most = r.settlements.fold(0, (m, s) => math.max(m, s.land.length));
    if (most > People.settleMost) {
      fails.add('seed ${r.seed} ${r.water.name}: settlement land $most');
    }
    if (r.orphans > 0) {
      fails.add(
        'seed ${r.seed} ${r.water.name}: ${r.orphans} settlements '
        'of gone tribes',
      );
    }
  }
  final inside = runs.fold(0, (n, r) => n + r.people.hunts.killedInside);
  if (inside > 0) fails.add('$inside killed by hunters inside a fence');
  final lit = runs.fold(0, (n, r) => n + r.people.hunts.killedAtLit);
  if (lit > 0) fails.add('$lit killed by hunters by a burning hearth');
  final rate = thirstShare(runs);
  if (rate > _of(thirstPer100, 'thirstPer100', p)) {
    fails.add('thirst ${rate.toStringAsFixed(3)} per 100 person-years');
  }
  final ms = runs.fold(0.0, (a, r) => a + r.ms);
  final bare = runs.fold(0.0, (a, r) => a + r.bareMs);
  final extra = (ms - bare) / runs.length;
  final per100 = extraPer100(runs);
  if (per100 > extraPer100AtMost) {
    fails.add(
      'a year costs +${per100.toStringAsFixed(2)} ms per 100 people '
      '(x${(ms / bare).toStringAsFixed(2)}, +${extra.toStringAsFixed(2)} ms)',
    );
  }
  return fails;
}

/// The acceptance of the people of preset [p]: its 12 worlds, then the
/// owner's bar on them all.
void acceptPeople(Preset p) {
  test('${p.name}: the first tribe lives on, at every water', () {
    final clock = Stopwatch()..start();
    final runs = <PeopleRun>[];
    final b = StringBuffer();
    for (final water in Amount.values) {
      final these = [for (final seed in peopleSeeds) peopleRun(p, seed, water)];
      runs.addAll(these);
      final rows = these.map(peopleRow).join('\n');
      // ignore: avoid_print
      print('== ${p.name} people, water ${water.name}\n$rows\n');
      b.writeln(rows);
    }
    final fails = peopleFailures(p, runs);
    final ms = runs.fold(0.0, (a, r) => a + r.ms);
    final bare = runs.fold(0.0, (a, r) => a + r.bareMs);
    final alive = runs.where((r) => r.firstAlive).toList();
    final summary =
        '== ${p.name} people: first tribe lives in ${alive.length}/'
        '${runs.length}; people at the end ${runs.map((r) => r.living).join(' ')}'
        ' (came ${runs.map((r) => r.came).join(' ')}); knows '
        '${runs.map((r) => r.knows.length).join(' ')}; thirst '
        '${runs.map((r) => r.thirst).join(' ')}; splits ${runs.fold(0, (a, r) => a + r.splits)}, '
        'living tribes ${runs.map((r) => r.livingTribes).join(' ')}; (mean share '
        '${thirstShare(runs).toStringAsFixed(3)} per 100 person-years); a year '
        '${_f1(ms / runs.length)} ms vs ${_f1(bare / runs.length)} without '
        '(x${(ms / bare).toStringAsFixed(2)}, '
        '+${((ms - bare) / runs.length).toStringAsFixed(2)} ms, '
        '+${extraPer100(runs).toStringAsFixed(2)} ms per 100 people of '
        '${meanPeople(runs).toStringAsFixed(1)}, worst world '
        'x${runs.map((r) => r.dearer).fold(0.0, math.max).toStringAsFixed(2)})'
        '\n${stoneLine(runs)}\n${fireLine(runs)}\n${wellLine(runs)}\n${quarryLine(runs)}\n${raftLine(runs)}\n${shelterLine(runs)}\n${settlementLine(runs)}\n${campLine(runs)}\n${foodShares(runs)}\n${huntLine(runs)}\n${fenceLine(runs)}\n${hearthLine(runs)}\n${wildfireLine(runs)}\n'
        '${hungerLine(runs)}\n'
        'not grown: ${[for (final r in notGrown(runs)) '${p.name} ${r.water.name} seed ${r.seed}: ${r.came}->${r.living}'].join('; ')}\n'
        '${fails.isEmpty ? 'passes' : 'FAILS: ${fails.join('; ')}'}\n'
        'took ${(clock.elapsedMilliseconds / 1000).round()} s\n';
    // ignore: avoid_print
    print(summary);
    expect(fails, isEmpty, reason: '$b$summary');
  }, timeout: Timeout.none);
}
