// The full acceptance of the world's nature: the sketch's runs as tests
// (spec `docs/records/2026-10-27-world-nature-design.md`, «Приёмка»).
// One file per preset, run together before a merge, not in each check:
//
//   TZ=UTC flutter test tool/nature_acceptance
//
// Each file prints the tables of its preset, as the sketch's
// `2026-10-26-nature-hold-v13b.out` has them, and the cost of a year.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/forest.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// Worlds of a preset the balance is judged on, and the years of each.
const balanceWorlds = 8, balanceYears = 500;

/// Worlds of a preset at "all less" and at "all more", and the worlds
/// they are judged on if those fail: drifts of 15 to 24 % in kinds of 10
/// to 20 are within the noise of two worlds (R39 in
/// `docs/records/2026-10-27-world-nature-report.md`).
const extremeWorlds = 2, extremeRerunWorlds = 6;

/// Worlds of a preset each return is tried on.
const returnWorlds = 4;

/// Worlds of a preset the abandoned field is tried on: four of them sway
/// with the fields they draw, the steppe's from 0.66 to 0.98 in blocks of
/// four over 30 worlds, though all 30 come to 0.82 (2026-10-30, with the
/// winding terraces of `320eb61a` and without, 0.82 alike).
const fieldWorlds = 8;

/// Worlds of a preset the fire is tried on, and how many of those it bit
/// may still stand short of their forest after 200 years. The desert's
/// oases burnt to the last tree once stood bare for good, 6 of 41 bitten
/// worlds over seeds 37 to 120
/// (`docs/records/2026-11-01-stuck-drinkers-report.md`), till their trees
/// sprouted from the stumps (`docs/records/2026-11-01-desert-fire-report.md`).
/// The one left is the highlands' seed 3: a spruce wood of a hundred cells
/// whose middle stands three to eight cells from a grown tree, so only the
/// rare far seeds sow it; it is back to 90 % after 250 years
/// (`docs/records/2026-11-01-spruce-burn-report.md`).
const fireWorlds = 8, fireNotBack = 1;

/// The year of a world's life a trouble comes in the return runs.
const troubleYear = 50;

/// One world's life for the acceptance: the share of the forest and the
/// number of each kind at the end of every year, and the quiet counters.
final class AcceptanceRun {
  AcceptanceRun._(this.world, this.kinds);

  /// The world that lived; it may live on.
  final World world;

  /// The preset's kinds, grazers first.
  final List<Species> kinds;

  /// The share of the forest, in percent, at the end of each year: year 1
  /// first.
  final List<double> forest = [];

  /// How many of each kind there were at the end of each year, those
  /// leaving aside: year 1 first.
  late final Map<Species, List<int>> counts = {for (final s in kinds) s: []};

  /// Hunters of each kind dead of hunger from year 2 on, as the sketch's
  /// hold run counts them.
  final Map<Species, int> starved = {};

  /// The trees of each species creation set, by part 1.
  final Map<Tree, int> partOneTrees = {};

  /// The trees of each species of nature's start forest.
  final Map<Tree, int> startTrees = {};

  /// The trees of each species at the end of the run.
  final Map<Tree, int> endTrees = {};

  /// The trees burnt in fire and lava by the end of each year
  /// (`NatureTally.burntTrees`): year 1 first.
  final List<int> burnt = [];

  /// The trees burnt after year [year], counted as [msPerYearAfter]
  /// counts the time: from the end of that year to the end of the run.
  int burntAfter(int year) =>
      burnt.isEmpty ? 0 : burnt.last - burnt[math.min(year, burnt.length) - 1];

  /// The time the years of life took, creation aside.
  Duration took = Duration.zero;

  /// The time each year of life took: year 1 first.
  final List<Duration> yearTook = [];

  StartConditions get conditions => world.conditions;
  Preset get preset => conditions.preset;

  /// The amount of water, forest and mountains, all one in [run].
  Amount get settings => conditions.forest;
  int get seed => world.seed;
  int get years => forest.length;

  /// The share of the forest at the end of year 2, the sketch's start.
  double get startShare => forest[1];

  /// The mean distance of the share of the forest from [startShare], in
  /// points, over the years from 2 on.
  double get forestDrift =>
      _mean([for (final f in forest.skip(1)) (f - startShare).abs()]);

  /// The largest distance of the share of the forest from [startShare].
  double get forestWorst =>
      forest.skip(1).map((f) => (f - startShare).abs()).fold(0.0, math.max);

  /// How many of kind [s] there were at the end of year 2, at least 1.
  int start(Species s) => math.max(1, counts[s]![1]);

  /// The mean distance of kind [s]'s number from [start], a share of it,
  /// over the years from 2 on.
  double drift(Species s) => _mean([
    for (final n in counts[s]!.skip(1)) (n - start(s)).abs() / start(s),
  ]);

  /// The years from 2 on with no animal of kind [s].
  int absent(Species s) => counts[s]!.skip(1).where((n) => n == 0).length;

  /// The milliseconds a year of life took, on average.
  double get msPerYear => took.inMicroseconds / 1000 / years;

  /// The milliseconds a year of life took, on average, over the years
  /// after [year].
  double msPerYearAfter(int year) {
    final after = yearTook.skip(year);
    return after.fold(0, (a, d) => a + d.inMicroseconds) /
        1000 /
        math.max(1, after.length);
  }
}

/// [p]'s world from [seed] at [settings] for water, forest and mountains
/// alike, but [water] for the water where given, with fire where [fire]
/// (else none but the volcano's), on a map of [aspect], living [years]
/// years as the game steps it. Its people come in their year
/// ([People.arriveYear]) only where [people]; else none ever do, and
/// nature lives as it did before there were people. [each] comes after
/// the end of every year, once the year is counted: a case brings its
/// trouble there. [tick] comes after every tick of life, its time counted
/// in the year's: it is to watch, and must be cheap.
AcceptanceRun run(
  Preset p,
  int seed, {
  Amount settings = Amount.usual,
  Amount? water,
  int years = balanceYears,
  bool fire = false,
  bool people = false,
  double aspect = WorldLand.defaultAspect,
  void Function(AcceptanceRun r, int year)? each,
  void Function(World w)? tick,
}) {
  final life = _Life(
    p,
    seed,
    settings: settings,
    water: water,
    fire: fire,
    people: people,
    aspect: aspect,
    tick: tick,
  );
  for (var y = 1; y <= years; y++) {
    life.year(y);
    each?.call(life.r, y);
  }
  return life.end();
}

/// [p]'s world from [seed] at [water], forest and mountains usual, with
/// fire where [fire], living [years] years as [run] lives it: with people,
/// watched by [tick], and its twin of the same seed without people. The
/// two live a year in turn, the one first that went second the year
/// before, and each year is timed apart: a change of load on the machine
/// falls on both alike, not on the cost of the people. With people first.
(AcceptanceRun, AcceptanceRun) runTwins(
  Preset p,
  int seed, {
  Amount? water,
  required int years,
  bool fire = false,
  void Function(World w)? tick,
}) {
  final lived = _Life(
    p,
    seed,
    water: water,
    fire: fire,
    people: true,
    tick: tick,
  );
  final bare = _Life(p, seed, water: water, fire: fire, people: false);
  for (var y = 1; y <= years; y++) {
    for (final l in y.isOdd ? [lived, bare] : [bare, lived]) {
      l.year(y);
    }
  }
  return (lived.end(), bare.end());
}

/// One world of [run], created and through part one, that lives on a year
/// at a time ([year]) until it [end]s.
final class _Life {
  _Life(
    Preset p,
    int seed, {
    Amount settings = Amount.usual,
    Amount? water,
    bool fire = false,
    bool people = false,
    double aspect = WorldLand.defaultAspect,
    this.tick,
  }) : w = World.create(
         StartConditions(
           preset: p,
           water: water ?? settings,
           forest: settings,
           mountains: settings,
           ores: StartConditions.of(p).ores,
           fire: fire,
         ),
         seed,
         aspect: aspect,
       ) {
    // The acceptance is a test, run by `flutter test`, outside test/.
    // ignore: invalid_use_of_visible_for_testing_member
    if (!people) w.people = People.start(seed, never: true);
    // The world's nature is read anew at each use: the volcano's new land
    // makes a new one ([World.nature]), and the old one steps no more.
    r = AcceptanceRun._(w, w.nature.wildlife.kinds);
    _countTrees(w.land.tree, r.partOneTrees);
    _countTrees(w.nature.forest.tree, r.startTrees);
    while (w.phase != WorldPhase.life) {
      w.step();
    }
  }

  final World w;
  late final AcceptanceRun r;
  final void Function(World w)? tick;
  final hungry = <Species, int>{};

  /// Year [y] of life, timed, and counted.
  void year(int y) {
    final clock = Stopwatch()..start();
    for (var t = 0; t < World.ticksPerYear; t++) {
      w.step();
      tick?.call(w);
    }
    r.yearTook.add(clock.elapsed);
    final n = w.nature;
    r.forest.add(n.forest.share());
    r.burnt.add(n.tally.burntTrees);
    for (final s in r.kinds) {
      r.counts[s]!.add(n.wildlife.count(s));
    }
    if (y == 1) hungry.addAll(n.tally.starved);
    // The counting is in the run's time, as ever, but not in the year's.
    r.took += clock.elapsed;
  }

  /// The run, counted at its end.
  AcceptanceRun end() {
    final n = w.nature;
    for (final MapEntry(:key, :value) in n.tally.starved.entries) {
      final since = value - (hungry[key] ?? 0);
      if (since > 0) r.starved[key] = since;
    }
    _countTrees(n.forest.tree, r.endTrees);
    return r;
  }
}

void _countTrees(List<Tree?> trees, Map<Tree, int> into) {
  for (final t in trees) {
    if (t != null) into[t] = (into[t] ?? 0) + 1;
  }
}

double _mean(Iterable<num> v) =>
    v.isEmpty ? 0 : v.fold<double>(0, (a, b) => a + b) / v.length;

/// The kinds of [runs] at least 10 at the start on average: the ones the
/// thresholds hold. Rarer ones are rare, with no threshold (owner 21:04).
List<Species> common(List<AcceptanceRun> runs) => [
  for (final s in runs.first.kinds)
    if (_mean([for (final r in runs) r.start(s)]) >= 10) s,
];

/// What [runs] break of the balance of the spec, «Приёмка»: the forest
/// off its start share by more than 3 points on average or 6 in the
/// worst world; a kind of at least 10 at the start absent more than 2
/// years in 500, starved more than once in 500 years or off its number of
/// year 2 by more than 15 %, on average. Runs shorter than 500 years are
/// held to the same thresholds, scaled to their years. [worstMost] is the
/// worst world's bar, 6 points but with people ([peopleForestWorst]).
List<String> balanceFailures(List<AcceptanceRun> runs, {double worstMost = 6}) {
  final scale = (runs.first.years - 1) / (balanceYears - 1);
  final fails = <String>[];
  final drift = _mean([for (final r in runs) r.forestDrift]);
  final worst = runs.map((r) => r.forestWorst).fold(0.0, math.max);
  if (drift > 3) fails.add('forest drift ${_f1(drift)} > 3 points');
  if (worst > worstMost) {
    fails.add('forest worst ${_f1(worst)} > ${_f1(worstMost)} points');
  }
  for (final s in common(runs)) {
    final absent = _mean([for (final r in runs) r.absent(s)]);
    final starved = _mean([for (final r in runs) r.starved[s] ?? 0]);
    final off = _mean([for (final r in runs) r.drift(s)]);
    if (absent > 2 * scale) {
      fails.add('${s.name} absent ${_f1(absent)} years');
    }
    if (starved > 1 * scale) {
      fails.add('${s.name} starved ${_f1(starved)}');
    }
    if (off > 0.15) fails.add('${s.name} drift ${(100 * off).round()} %');
  }
  return fails;
}

/// The bar of the worst world's forest with people, in points: people
/// keep the grazers off the camp and the land they hunt, and the grazers
/// eat the forest elsewhere the more. With the want of meat one world of
/// the archipelago went 6.0 points off, against 4.1 without people; the
/// owner set this bar 2026-11-04.
const peopleForestWorst = 7.0;

/// What [runs] with people break of the balance ([balanceFailures]): the
/// forest's thresholds, the worst world's at [peopleForestWorst], and of
/// the kinds only the years without
/// one, counted in a world only where its people took none of that kind
/// nor of its prey ([_untaken]): people may hunt a kind out, or the game
/// it lives on, as in life (plan
/// `docs/records/2026-11-03-world-people-plan.md`, task 10, fix round 1).
/// A kind's drift and its hunters' hunger print in the table and do not
/// gate.
List<String> peopleBalanceFailures(List<AcceptanceRun> runs) {
  final scale = (runs.first.years - 1) / (balanceYears - 1);
  return [
    for (final f in balanceFailures(runs, worstMost: peopleForestWorst))
      if (f.startsWith('forest ')) f,
    for (final s in common(runs))
      if (_mean([for (final r in runs) _untaken(r, s) ? r.absent(s) : 0])
          case final absent when absent > 2 * scale)
        '${s.name} absent ${_f1(absent)} years, '
            'neither it nor its prey taken by people',
  ];
}

/// Whether the people of [r]'s world took no animal of kind [s] and none
/// of what it hunts (`Species.prey`): a hunter whose game people hunted
/// may starve out of a world as in life (plan
/// `docs/records/2026-11-03-world-people-plan.md`, task 10, fix round 1),
/// and is not held to stay.
bool _untaken(AcceptanceRun r, Species s) {
  final taken = r.world.nature.tally.byPeople;
  return (taken[s] ?? 0) == 0 && s.prey.keys.every((q) => (taken[q] ?? 0) == 0);
}

/// The kinds of [runs] people took, with how many in all and in how many
/// worlds, the most first.
String takenTable(List<AcceptanceRun> runs) {
  final taken = <Species, int>{}, worlds = <Species, int>{};
  for (final r in runs) {
    for (final MapEntry(:key, :value)
        in r.world.nature.tally.byPeople.entries) {
      taken[key] = (taken[key] ?? 0) + value;
      worlds[key] = (worlds[key] ?? 0) + 1;
    }
  }
  final kinds = taken.keys.toList()
    ..sort((a, b) => taken[b]!.compareTo(taken[a]!));
  return 'taken by people: ${kinds.isEmpty ? 'none' : [for (final s in kinds) '${s.name} ${taken[s]} in ${worlds[s]}w'].join(', ')}';
}

/// The balance checks of a preset that print their figure but do not
/// gate, each by the start of its failure line ([balanceFailures]), the
/// settings it is so at (all of them if null) and the ruling in
/// `docs/records/2026-10-27-world-nature-report.md` that made it so.
const _notGates = <Preset, List<({String start, Amount? at, String why})>>{
  Preset.volcanicIsland: [
    (
      start: 'forest ',
      at: null,
      why:
          'R33: the volcano burns the forest whatever fire says, so the '
          'balance without lightning (R17) cannot hold it',
    ),
  ],
  Preset.highlands: [
    (
      start: 'forest ',
      at: Amount.more,
      why:
          'R45: with all more part 1 fills all the ground trees grow on, '
          'so the forest starts past what it holds and falls back to it',
    ),
    (
      start: 'yak drift ',
      at: Amount.more,
      why:
          'R46: as the forest falls back (R45) an open piece of some 65 '
          'cells comes to 40 cells of yak land and holds a herd of ten',
    ),
  ],
};

/// The ruling that makes [failure] of preset [p] at [settings] not a
/// gate; null if it gates.
String? notAGate(Preset p, Amount settings, String failure) {
  for (final n in _notGates[p] ?? const []) {
    if ((n.at ?? settings) == settings && failure.startsWith(n.start)) {
      return n.why;
    }
  }
  return null;
}

/// The failures of [runs] that gate ([balanceFailures] less [notAGate]).
List<String> balanceGates(List<AcceptanceRun> runs) => [
  for (final f in balanceFailures(runs))
    if (notAGate(runs.first.preset, runs.first.settings, f) == null) f,
];

/// Fails unless [runs] keep the balance ([balanceGates]); the table goes
/// with the failure. The failures that do not gate print with their
/// ruling.
void expectBalance(List<AcceptanceRun> runs) {
  final r = runs.first;
  for (final f in balanceFailures(runs)) {
    if (notAGate(r.preset, r.settings, f) case final why?) {
      // ignore: avoid_print
      print('not a gate: $f ($why)');
    }
  }
  expect(balanceGates(runs), isEmpty, reason: balanceTable(runs));
}

/// The fire the world of [c] lives with: the volcano's island burns
/// whatever the settings say, and has no lightning.
String _fireOf(StartConditions c) => c.spec.alwaysFire
    ? "the volcano's fires"
    : c.hasFire
    ? 'lightning'
    : 'no lightning';

/// The table of [runs], as the sketch's hold run prints it: the forest's
/// drift, then for each kind its number in year 2, its drift, the years
/// without it and the hunters dead of hunger, all on average over the
/// runs; then the cost of a year.
String balanceTable(List<AcceptanceRun> runs, {String? title}) {
  final first = runs.first;
  final c = first.conditions;
  final b = StringBuffer()
    ..writeln(
      '== ${first.preset.name}${title == null ? '' : ' $title'} '
      '(settings ${c.water.name}, ${_fireOf(c)}, '
      '${runs.length} worlds x ${first.years} years, '
      'seeds ${runs.map((r) => r.seed).join(',')})',
    )
    ..writeln(
      'runs ${runs.length} | forest start '
      '${_f1(_mean([for (final r in runs) r.startShare]))} %, '
      'drift mean ${_f1(_mean([for (final r in runs) r.forestDrift]))} pts, '
      'max ${_f1(runs.map((r) => r.forestWorst).fold(0.0, math.max))} pts',
    );
  final held = common(runs).toSet();
  for (final s in first.kinds) {
    final start = _mean([for (final r in runs) r.start(s)]);
    final drift = _mean([for (final r in runs) r.drift(s)]);
    final absent = _mean([for (final r in runs) r.absent(s)]);
    final starved = _mean([for (final r in runs) r.starved[s] ?? 0]);
    b.writeln(
      '  ${s.name.padRight(13)} start ${_f1(start).padLeft(5)}  '
      'drift ${(100 * drift).round().toString().padLeft(3)}%  '
      'absent ${_f1(absent).padLeft(5)}y  '
      'starved ${_f1(starved).padLeft(5)}'
      '${held.contains(s) ? '' : '  (rare)'}',
    );
  }
  b.writeln(
    'year ${_f1(_mean([for (final r in runs) r.msPerYear]))} ms on average, '
    'worlds ${runs.map((r) => _f1(r.msPerYear)).join(' ')}',
  );
  return b.toString();
}

/// The trees of [runs] by species: part 1 against nature's start forest
/// and the end of the run, on average. The owner asked of willow and
/// palms spreading at the start; this shows each species.
String treeTable(List<AcceptanceRun> runs) {
  final b = StringBuffer()
    ..writeln('trees: part 1 -> nature start -> year ${runs.first.years}');
  for (final t in Tree.values) {
    final had = [
      for (final r in runs) ...[r.partOneTrees, r.startTrees, r.endTrees],
    ].any((m) => m.containsKey(t));
    if (!had) continue;
    double of(Map<Tree, int> Function(AcceptanceRun) m) =>
        _mean([for (final r in runs) m(r)[t] ?? 0]);
    final one = of((r) => r.partOneTrees), start = of((r) => r.startTrees);
    b.writeln(
      '  ${t.name.padRight(16)} ${_f1(one).padLeft(7)} -> '
      '${_f1(start).padLeft(7)} -> ${_f1(of((r) => r.endTrees)).padLeft(7)}'
      '${one > 0 ? '  (start ${(100 * start / one).round()} % of part 1)' : ''}',
    );
  }
  return b.toString();
}

String _f1(double v) => v.toStringAsFixed(1);

// --- returns ----------------------------------------------------------------

/// A fire's bite and the forest's return in one world.
typedef FireReturn = ({
  int seed,
  double before,
  double lowest,
  int? back,
  int burnt,
  int lost,
  List<double> after,
});

/// [p]'s world from [seed] without lightning, whose forest one strike
/// lights at the end of [troubleYear]; it lives on 200 years. Returns the
/// share before, the lowest after, and the years after the strike the
/// forest first stood again at 90 % of the share before, once the fire
/// was out; null if it never did. With them the trees burnt, the groves
/// of the start forest lost for good since the strike, and the share
/// every 25 years after it.
FireReturn fireReturn(Preset p, int seed) {
  double? before, lowest;
  int? back;
  var burnt = 0, lostBefore = 0;
  final after = <double>[];
  final r = run(
    p,
    seed,
    years: troubleYear + 200,
    each: (r, y) {
      final n = r.world.nature;
      final share = r.forest.last;
      if (y == troubleYear) {
        before = share;
        lowest = share;
        burnt = n.tally.burntTrees;
        lostBefore = _lost(n.forest);
        n.strike(WorldRandom(seed + 7));
        return;
      }
      if (y < troubleYear) return;
      lowest = math.min(lowest!, share);
      if ((y - troubleYear) % 25 == 0) after.add(share);
      if (back == null && !n.fire.burning && share >= 0.9 * before!) {
        back = y - troubleYear;
      }
    },
  );
  final n = r.world.nature;
  return (
    seed: seed,
    before: before!,
    lowest: lowest!,
    back: back,
    burnt: n.tally.burntTrees - burnt,
    lost: _lost(n.forest) - lostBefore,
    after: after,
  );
}

int _lost(Forest f) => f.groves.where((g) => g.state == GroveState.lost).length;

/// Years after a plague a kind has to stand again at 85 % of its number.
const plagueYears = 30;

/// The same for a kind the plague left to die out wholly: it is waited for
/// 6 to 18 years before it comes back (`Wildlife.year`), so 18 more.
const plagueGoneYears = plagueYears + 18;

/// How long each kind took to come back after half the animals died.
typedef PlagueReturn = ({
  AcceptanceRun run,
  int seed,
  Map<Species, double> before,
  Map<Species, int> after,
  Map<Species, int?> back,
});

/// [p]'s world from [seed] without lightning, where at the end of
/// [troubleYear] each animal dies with odds of one half, as the sketch's
/// `plague`; it lives on [plagueGoneYears]. For each kind its mean number
/// over the five years before, its number just after, and the years until
/// it first stood again at 85 % of before; null if it did not.
PlagueReturn plagueReturn(Preset p, int seed) {
  final before = <Species, double>{}, after = <Species, int>{};
  final back = <Species, int?>{};
  final lived = run(
    p,
    seed,
    years: troubleYear + plagueGoneYears,
    each: (r, y) {
      final w = r.world.nature.wildlife;
      if (y == troubleYear) {
        for (final s in r.kinds) {
          before[s] = _mean(r.counts[s]!.sublist(y - 5, y));
          back[s] = null;
        }
        final odds = WorldRandom(seed + 11);
        final dead = Set<Creature>.identity();
        for (final a in w.all) {
          if (odds.next() < 0.5) dead.add(a);
        }
        w.remove(dead);
        for (final s in r.kinds) {
          after[s] = w.count(s);
        }
        return;
      }
      if (y < troubleYear) return;
      for (final s in r.kinds) {
        if (back[s] == null && r.counts[s]!.last >= 0.85 * before[s]!) {
          back[s] = y - troubleYear;
        }
      }
    },
  );
  return (run: lived, seed: seed, before: before, after: after, back: back);
}

/// The sketch's way to choose a field: a round of cells within 4.6 of a
/// middle on the main piece of land, not rock nor people's, one to four
/// steps from the water.
List<int> _field(World w, WorldRandom random) {
  final n = w.nature, m = n.map, size = m.size, main = m.piecesFor(0);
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
  if (middles.isEmpty) return const [];
  final c = middles[random.nextInt(middles.length)];
  final cx = c % size, cy = c ~/ size;
  return [
    for (var dy = -5; dy <= 5; dy++)
      for (var dx = -5; dx <= 5; dx++)
        if (cx + dx >= 0 &&
            cy + dy >= 0 &&
            cx + dx < size &&
            cy + dy < size &&
            dx * dx + dy * dy <= 4.6 * 4.6)
          (cy + dy) * size + cx + dx,
  ];
}

/// An abandoned field in one world: of the cells taken, those wooded at
/// the start ([FieldReturn.wood], what the sketch measured against) and
/// when people took them ([FieldReturn.held]), how many stood wooded
/// again by years after the field was left, and the first year after it
/// was left that the volcano's lava, ash or fire lay on a tenth of it and
/// more ([FieldReturn.struck]), if one did.
typedef FieldReturn = ({
  int seed,
  int cells,
  int wood,
  int held,
  Map<int, int> after,
  int? struck,
});

/// Years after the field is left that [fieldReturn] counts wood at.
const fieldYears = [10, 20, 50, 100, 150, 200];

/// [p]'s world from [seed] without lightning, where people take three
/// fields at the end of [troubleYear] and leave them 50 years later, as
/// the sketch's `abandon` run; it lives on 200 years after.
FieldReturn fieldReturn(Preset p, int seed) {
  final cells = <int>[];
  var wood = 0, held = 0;
  int? struck;
  final after = <int, int>{};
  const left = troubleYear + 50;
  run(
    p,
    seed,
    years: left + 200,
    each: (r, y) {
      final n = r.world.nature;
      if (y == troubleYear) {
        final random = WorldRandom(seed + 13);
        for (var k = 0; k < 3; k++) {
          final field = _field(r.world, random);
          held += field.where(n.forest.wooded).length;
          cells.addAll(n.takeLand(field));
        }
        wood = cells.where((i) => n.forest.startWood[i]).length;
      } else if (y == left) {
        n.giveBack(cells);
      } else if (fieldYears.contains(y - left)) {
        after[y - left] = cells.where(n.forest.wooded).length;
      }
      // With no lightning, all fire is the volcano's.
      final f = n.forest;
      if (y > left && struck == null) {
        final hit = cells.where(
          (i) => f.lava[i] > 0 || f.ashfall[i] > 0 || f.ash[i] > 0,
        );
        if (hit.length * 10 >= cells.length) struck = y - left;
      }
    },
  );
  return (
    seed: seed,
    cells: cells.length,
    wood: wood,
    held: held,
    after: after,
    struck: struck,
  );
}

/// All water fenced and opened again in one world: the kinds before the
/// fence, a year after it, when it opened, and the years after it opened
/// each kind that had gone came back.
typedef WaterReturn = ({
  int seed,
  Map<Species, int> before,
  Map<Species, int> fenced,
  Map<Species, int> opened,
  Map<Species, int?> back,
  Set<Species> mainland,
});

/// [p]'s world from [seed] without lightning, where people fence all the
/// water two steps wide at the end of [troubleYear] and open it ten years
/// later, as the sketch's `abandon` run with `MODE=fence`; it lives on 50
/// years after. [WaterReturn.mainland] are the kinds the world did not
/// find lost for good, with no way in from the edge: the ones that may
/// come back.
WaterReturn waterReturn(Preset p, int seed) {
  final before = <Species, int>{},
      fenced = <Species, int>{},
      opened = <Species, int>{};
  final back = <Species, int?>{};
  final mainland = <Species>{};
  var fence = const <int>[];
  const open = troubleYear + 10;
  final lived = run(
    p,
    seed,
    years: open + 50,
    each: (r, y) {
      final n = r.world.nature;
      int count(Species s) => r.counts[s]!.last;
      if (y == troubleYear) {
        for (final s in r.kinds) {
          before[s] = count(s);
        }
        fence = n.fenceWater(2);
      } else if (y == troubleYear + 1) {
        for (final s in r.kinds) {
          fenced[s] = count(s);
        }
      } else if (y == open) {
        for (final s in r.kinds) {
          opened[s] = count(s);
        }
        n.giveBack(fence);
      } else if (y > open) {
        for (final s in r.kinds) {
          if (opened[s] == 0 &&
              before[s]! > 0 &&
              back[s] == null &&
              count(s) > 0) {
            back[s] = y - open;
          }
        }
      }
    },
  );
  // A kind is lost for good when newcomers found no way in from the edge
  // ([Gone.lost]): the islanders of the archipelago.
  final gone = lived.world.nature.wildlife.gone;
  mainland.addAll([
    for (final s in lived.kinds)
      if (!gone[s]!.lost) s,
  ]);
  // A hunter whose every prey here is lost for good finds its land feeds
  // none, so no newcomers of it are sent at all: the islanders' fox.
  for (var changed = true; changed;) {
    changed = false;
    for (final s in lived.kinds) {
      if (!s.hunter || !mainland.contains(s)) continue;
      final prey = [
        for (final q in s.prey.keys)
          if (lived.kinds.contains(q)) q,
      ];
      if (prey.isNotEmpty && !prey.any(mainland.contains)) {
        mainland.remove(s);
        changed = true;
      }
    }
  }
  return (
    seed: seed,
    before: before,
    fenced: fenced,
    opened: opened,
    back: back,
    mainland: mainland,
  );
}

/// A far grove burnt in one world: the wood more than 12 cells from it,
/// on average over the ten years before the burning and the last ten of
/// the hundred after, and whether the grove, if lost, stayed bare.
typedef GroveBurn = ({
  int seed,
  double before,
  double after,
  double unburnt,
  GroveState state,
  int regrown,
});

/// [p]'s world from [seed] without lightning, where at the end of
/// [troubleYear] the grove farthest from any other start wood burns down
/// by hand, as a fire burns a cell down ([Forest.burnDown]); it lives on
/// 100 years.
/// [GroveBurn.unburnt] is the wood elsewhere at the end of the same world
/// where the grove does not burn; without [burn], this world itself. Null
/// for a world with no wood elsewhere to watch.
GroveBurn? groveBurn(Preset p, int seed, {bool burn = true}) {
  // The grove is held by its place among the groves: the volcano's new
  // land reads the forest anew ([World.nature]), its groves new objects.
  int? at;
  final before = <int>[], after = <int>[];
  int elsewhere(Forest f, int size) => [
    for (var j = 0; j < size * size; j++)
      if (f.wooded(j) &&
          f.groves[at!].cells.every((i) => _distance(i, j, size) > 12))
        j,
  ].length;
  final r = run(
    p,
    seed,
    years: troubleYear + 100,
    each: (r, y) {
      final f = r.world.nature.forest, size = r.world.land.size;
      if (y == 1) {
        final lone = _loneGrove(f, size);
        if (lone != null) at = f.groves.indexOf(lone);
      }
      if (at == null) return;
      final grove = f.groves[at!];
      if (y > troubleYear - 10 && y <= troubleYear) {
        before.add(elsewhere(f, size));
      }
      if (y > troubleYear + 90) after.add(elsewhere(f, size));
      if (y != troubleYear || !burn) return;
      for (final i in grove.cells) {
        f.burnDown(i, 3);
      }
    },
  );
  final k = at;
  if (k == null || before.every((v) => v == 0)) return null;
  final f = r.world.nature.forest, g = f.groves[k];
  return (
    seed: seed,
    before: _mean(before),
    after: _mean(after),
    unburnt: burn ? groveBurn(p, seed, burn: false)!.after : _mean(after),
    state: g.state,
    regrown: g.cells.where((i) => f.tree[i] != null).length,
  );
}

double _distance(int a, int b, int size) {
  final dx = a % size - b % size, dy = a ~/ size - b ~/ size;
  return math.sqrt(dx * dx + dy * dy);
}

/// The grove farthest from any other wood of the start; null without one.
Grove? _loneGrove(Forest forest, int size) {
  Grove? best;
  var bestFar = -1.0;
  for (final g in forest.groves) {
    final own = g.cells.toSet();
    var far = double.infinity;
    for (var j = 0; j < size * size; j++) {
      if (!forest.startWood[j] || own.contains(j)) continue;
      for (final i in g.cells) {
        far = math.min(far, _distance(i, j, size));
      }
    }
    if (far > bestFar) {
      bestFar = far;
      best = g;
    }
  }
  return best;
}

// --- the cases of a preset ---------------------------------------------------

String _seconds(Stopwatch w) => '${(w.elapsedMilliseconds / 1000).round()} s';

/// Every case of the acceptance for preset [p]: the balance without
/// lightning on [balanceWorlds] worlds (R17 in
/// `docs/records/2026-10-27-world-nature-report.md`: the
/// sketch's hold runs had none), the
/// same with lightning for the record, all settings less and all more,
/// and the returns after a fire, a plague, an abandoned field and fenced
/// water; in the desert, the burnt far grove too. Each case prints its
/// table. The volcano's island burns in every case, lightning or none
/// ([PresetSpec.alwaysFire]): its balance runs with its fires, and its
/// run with lightning repeats it.
void acceptPreset(Preset p) {
  final seeds = [for (var s = 1; s <= balanceWorlds; s++) s];
  final name = p.name;
  // The fires of the returns, lightning off: none, but on the volcano's
  // island its own.
  final fires = StartConditions.of(p).spec.alwaysFire
      ? "the volcano's fires on"
      : 'no lightning';

  test('$name holds its balance for $balanceYears years', () {
    final clock = Stopwatch()..start();
    final runs = [for (var s = 1; s <= balanceWorlds; s++) run(p, s)];
    // ignore: avoid_print
    print('${balanceTable(runs)}${treeTable(runs)}took ${_seconds(clock)}\n');
    expectBalance(runs);
  }, timeout: Timeout.none);

  // On the narrowest map the volcano's island is a smaller, round one
  // (`docs/records/2026-10-30-volcano-b-report.md`): 15.5 % of the map
  // against 35 %, with narrow shores between the cone and the sea. There
  // a fire the lava lit burnt a whole herd of boars that could not run
  // straight from it into the water, until animals ran along the shore.
  if (p == Preset.volcanicIsland) {
    test('$name holds its balance on the narrowest map', () {
      final clock = Stopwatch()..start();
      final runs = [
        for (var s = 1; s <= balanceWorlds; s++)
          run(p, s, aspect: WorldLand.minAspect),
      ];
      // ignore: avoid_print
      print(
        '${balanceTable(runs, title: 'narrowest map')}${treeTable(runs)}'
        'took ${_seconds(clock)}\n',
      );
      expectBalance(runs);
    }, timeout: Timeout.none);
  }

  // The balance again, with people: they come in their year and live on
  // to the end. Their hunting may thin a kind or hunt it out; only the
  // forest's thresholds and the kinds they never took gate
  // ([peopleBalanceFailures]).
  test('$name holds its balance with people for $balanceYears years', () {
    final clock = Stopwatch()..start();
    final runs = [
      for (var s = 1; s <= balanceWorlds; s++) run(p, s, people: true),
    ];
    final fails = peopleBalanceFailures(runs);
    final gates = [
      for (final f in fails)
        if (notAGate(p, Amount.usual, f) == null) f,
    ];
    // ignore: avoid_print
    print(
      '${balanceTable(runs, title: 'with people')}${takenTable(runs)}\n'
      'people at the end ${runs.map((r) => r.world.people.tribe?.people.length ?? 0).join(' ')}'
      ' | not gates: ${[for (final f in balanceFailures(runs))
        if (!fails.contains(f)) f, for (final f in fails)
        if (!gates.contains(f)) f].join('; ')}\n'
      'took ${_seconds(clock)}\n',
    );
    // People came in every world: else the case judges nature alone.
    expect([
      for (final r in runs) r.world.people.comings,
    ], everyElement(greaterThan(0)));
    expect(gates, isEmpty, reason: balanceTable(runs, title: 'with people'));
  }, timeout: Timeout.none);

  test('$name with lightning, for the record', () {
    final runs = [for (final s in seeds) run(p, s, fire: true)];
    final fails = balanceFailures(runs);
    // ignore: avoid_print
    print(
      '${balanceTable(runs, title: 'with lightning')}'
      'burnt trees ${runs.map((r) => r.world.nature.tally.burntTrees).join(' ')}'
      ' | not a gate: ${fails.isEmpty ? 'would pass' : fails.join('; ')}\n',
    );
  }, timeout: Timeout.none);

  for (final a in [Amount.less, Amount.more]) {
    test('$name holds its balance with all ${a.name}', () {
      final runs = [
        for (var s = 1; s <= extremeWorlds; s++) run(p, s, settings: a),
      ];
      // ignore: avoid_print
      print(balanceTable(runs, title: 'all ${a.name}'));
      if (balanceGates(runs).isNotEmpty) {
        // ignore: avoid_print
        print(
          'fails on $extremeWorlds worlds: ${balanceGates(runs).join('; ')}',
        );
        runs.addAll([
          for (var s = extremeWorlds + 1; s <= extremeRerunWorlds; s++)
            run(p, s, settings: a),
        ]);
        // ignore: avoid_print
        print(balanceTable(runs, title: 'all ${a.name}, rerun (R39)'));
      }
      expectBalance(runs);
    }, timeout: Timeout.none);
  }

  test('$name: the forest comes back after a fire', () {
    final got = [for (final s in seeds.take(fireWorlds)) fireReturn(p, s)];
    // A world tells of the return only if the fire bit: it burnt 10 trees
    // and more, the bar the chronicle once told a fire from (C2 of
    // `docs/records/2026-10-28-world-chronicle-report.md`). A strike
    // that burnt a few trees proves nothing, and on a sparse forest the
    // share falls below 90 % of its own, fire or none.
    bool bit(FireReturn g) => g.burnt >= 10;
    final rows = [
      for (final g in got)
        'seed ${g.seed}: ${_f1(g.before)} % -> lowest ${_f1(g.lowest)} %, '
            'back to 90 % in ${g.back ?? '>200'} years; ${g.burnt} trees '
            'burnt, ${g.lost} groves lost; every 25 years '
            '${g.after.map(_f1).join(' ')}${bit(g) ? '' : ' (did not bite)'}',
    ].join('\n');
    // ignore: avoid_print
    print('== $name fire at year $troubleYear, $fires\n$rows\n');
    expect(got.where(bit), isNotEmpty, reason: 'no fire bit\n$rows');
    expect(
      got.where((g) => bit(g) && g.back == null).length,
      lessThanOrEqualTo(fireNotBack),
      reason: rows,
    );
  }, timeout: Timeout.none);

  test('$name: the animals come back after a plague', () {
    final got = [for (final s in seeds.take(returnWorlds)) plagueReturn(p, s)];
    // The kinds of at least 10 at the start, as the balance has them.
    final held = common([for (final g in got) g.run]);
    // A kind that died out after the plague is waited for before it comes
    // back, so it has 18 years more: on the archipelago, seed 3, the foxes
    // ate the last rabbits of their island, were gone 13 years after the
    // plague and stood again at 33 (2026-10-30, once a kind came back to
    // a cut-off island it had lived on).
    bool died(PlagueReturn g, Species s) =>
        g.run.counts[s]!.sublist(troubleYear).contains(0);
    int most(PlagueReturn g, Species s) =>
        died(g, s) ? plagueGoneYears : plagueYears;
    final rows = [
      for (final g in got)
        'seed ${g.seed}: ${[for (final MapEntry(:key, :value) in g.before.entries) '${key.name} ${_f1(value)}->${g.after[key]} back ${g.back[key] ?? '>$plagueGoneYears'}${died(g, key) ? ' (died out)' : ''}'].join(', ')}',
      for (final g in got)
        for (final s in held)
          if ((g.back[s] ?? plagueGoneYears + 1) > most(g, s))
            'seed ${g.seed} ${s.name} from year ${troubleYear - 5}: '
                '${g.run.counts[s]!.sublist(troubleYear - 6).join(' ')}',
    ].join('\n');
    // ignore: avoid_print
    print(
      '== $name plague at year $troubleYear; held: '
      '${held.map((s) => s.name).join(', ')}\n$rows\n',
    );
    for (final g in got) {
      for (final s in held) {
        expect(
          g.back[s],
          allOf(isNotNull, lessThanOrEqualTo(most(g, s))),
          reason: '${s.name}\n$rows',
        );
      }
    }
  }, timeout: Timeout.none);

  test('$name: an abandoned field grows back', () {
    final got = [for (final s in seeds.take(fieldWorlds)) fieldReturn(p, s)];
    final rows = [
      for (final g in got)
        'seed ${g.seed}: ${g.cells} cells, ${g.wood} wooded at the start, '
            '${g.held} when taken; '
            'after ${g.after.entries.map((e) => '${e.key}y ${e.value}').join(', ')}'
            '${g.struck == null ? '' : '; the volcano struck it ${g.struck}y after'}',
    ].join('\n');
    // ignore: avoid_print
    print(
      '== $name three fields taken at $troubleYear, left 50 years on\n$rows\n',
    );
    // R35 in `docs/records/2026-10-27-world-nature-report.md`: in the
    // desert a field over a lone grove by the water has no seed left to sow
    // it, the «lost grove» rule; the sketch fails the same way (seeds
    // 301-308).
    final gate = p != Preset.desert;
    // The design's 70 % is of the fields together; one world alone strays
    // further, from 0.67 to 1.03 over 12 worlds of the highlands, the mean
    // 0.91 alike before and after the hunters' hunger of
    // `docs/records/2026-10-29-hunter-hunger-report.md` (H3). A world
    // under 60 % is a field that does not grow back.
    //
    // A field the volcano struck after it was left is judged by its last
    // count before the blow: the fire burnt the wood the field had grown
    // back, a trouble of its own. On the volcanic island every field is
    // struck in its 200 years (seed 1: 118 of 125 by 100 years, 38 after
    // an eruption 116 years after; 2026-10-30, once the ash cloud of
    // `74b15b81` moved the eruptions). An earlier count asks more of the
    // field, not less; one struck before 50 years is not judged.
    int at(FieldReturn g) => g.struck == null
        ? 200
        : fieldYears.lastWhere((y) => y < g.struck!, orElse: () => 0);
    final judged = [
      for (final g in got)
        if (g.wood >= 10 && at(g) >= 50) g,
    ];
    for (final g in got.where((g) => g.struck != null)) {
      // ignore: avoid_print
      print(
        'seed ${g.seed}: the volcano struck the field ${g.struck} years '
        'after it was left; '
        '${at(g) >= 50 ? 'judged at ${at(g)} years' : 'not judged'}',
      );
    }
    if (gate && judged.isNotEmpty) {
      expect(
        _mean([for (final g in judged) g.after[at(g)]! / g.wood]),
        greaterThanOrEqualTo(0.7),
        reason: rows,
      );
    }
    // A world alone is judged by the better of its last two counts: a
    // sparse field sways by a few cells as its old trees die (the
    // highlands, seed 1: firs on 26 of 39 cells at 150 years, 18 at 200,
    // once a young tree took only a grown one's place). A field of fewer
    // than 40 wooded cells sways more and is held to half: the archipelago,
    // seed 2, 34 cells, swayed from 15 at 150 years to 29 at 200, and to 18
    // once the animals' dice fell otherwise (2026-10-30).
    int best(FieldReturn g) =>
        at(g) == 200 ? math.max(g.after[150]!, g.after[200]!) : g.after[at(g)]!;
    for (final g in judged) {
      final wooded = best(g);
      if (gate) {
        final floor = g.wood < 40 ? 0.5 : 0.6;
        expect(wooded, greaterThanOrEqualTo(floor * g.wood), reason: rows);
      } else if (wooded < 0.7 * g.wood) {
        // ignore: avoid_print
        print(
          'not a gate: seed ${g.seed} $wooded of ${g.wood} wooded '
          'after ${at(g)} years < 70 % (R35: a lone grove under a field has '
          'no seed source; the sketch fails it too)',
        );
      }
    }
  }, timeout: Timeout.none);

  test('$name: fenced water drives the drinkers off, opened brings them '
      'back', () {
    final got = [for (final s in seeds.take(returnWorlds)) waterReturn(p, s)];
    final rows = [
      for (final g in got)
        'seed ${g.seed}: ${[for (final s in g.before.keys) '${s.name} ${g.before[s]}->${g.fenced[s]}->${g.opened[s]} back ${g.back[s] ?? (g.before[s]! > 0 && g.opened[s] == 0 ? '>50' : '-')}${g.mainland.contains(s) ? '' : ' (no way in)'}'].join(', ')}',
    ].join('\n');
    // ignore: avoid_print
    print(
      '== $name all water fenced at $troubleYear, opened at ${troubleYear + 10}\n$rows\n',
    );
    for (final g in got) {
      for (final s in g.before.keys) {
        // Those that drink seldom still need a way to water.
        if (!s.dry || s.seldom) {
          expect(g.fenced[s], 0, reason: '${s.name} stays\n$rows');
        }
        if (s == Species.gazelle && g.before[s]! > 0) {
          expect(g.fenced[s], greaterThan(0), reason: 'gazelle\n$rows');
        }
        if (g.mainland.contains(s) && g.before[s]! > 0 && g.opened[s] == 0) {
          expect(g.back[s], isNotNull, reason: '${s.name} back\n$rows');
        }
      }
    }
  }, timeout: Timeout.none);

  if (p == Preset.desert) {
    test('desert: a burnt far grove thickens no forest at other waters', () {
      final got = [for (final s in seeds) ?groveBurn(p, s)];
      final rows = [
        for (final g in got)
          'seed ${g.seed}: wood elsewhere ${_f1(g.before)} -> ${_f1(g.after)} '
              '(${_f1(100 * (g.after - g.before) / g.before)} %), unburnt '
              '${_f1(g.unburnt)} (burning adds '
              '${_f1(100 * (g.after - g.unburnt) / g.before)} %), grove '
              '${g.state.name}, ${g.regrown} trees on it',
      ].join('\n');
      // What the burning adds is against the same world unburnt: the wood
      // by the other waters drifts by itself, from -4.8 to +6.4 cells in
      // a hundred years over 16 worlds, and in one of them gained 2.2 cells
      // of 17.6 alike burnt and not
      // (`docs/records/2026-10-29-hunter-hunger-report.md`, H3).
      final change = [
        for (final g in got) 100 * (g.after - g.unburnt) / g.before,
      ];
      // ignore: avoid_print
      print(
        '== desert lone grove burnt at $troubleYear, 100 years on\n$rows\n'
        'burning adds on average ${_f1(_mean(change))} %, at worst '
        '${_f1(change.fold(-100.0, math.max))} %\n',
      );
      expect(got, isNotEmpty);
      expect(_mean(change), lessThanOrEqualTo(5), reason: rows);
      // The worst world is judged where the wood elsewhere is 30 cells or
      // more: under it the two runs part by two or three cells, a tenth
      // and more of such wood, whether the grove burnt or not. Over it the
      // drift above still parts them by up to 6.4 cells, 12 % of 54 (seed
      // 4 once a young tree took only a grown one's place: 11.6 %).
      for (final g in got) {
        if (g.before < 30) continue;
        expect(
          100 * (g.after - g.unburnt) / g.before,
          lessThanOrEqualTo(12),
          reason: rows,
        );
      }
      for (final g in got) {
        if (g.state == GroveState.lost) expect(g.regrown, 0, reason: rows);
      }
    }, timeout: Timeout.none);
  }
}
