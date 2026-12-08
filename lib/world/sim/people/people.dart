import 'dart:developer';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../chronicle.dart';
import '../nature/creature.dart';
import '../nature/fire.dart';
import '../nature/forest.dart';
import '../nature/nature.dart';
import '../nature/nature_map.dart';
import '../nature/species.dart';
import '../preset.dart';
import '../world.dart';
import '../world_land.dart';
import '../world_random.dart';
import 'building.dart';
import 'digging.dart';
import 'drink_map.dart';
import 'dwelling.dart';
import 'ferry.dart';
import 'ferrying.dart';
import 'fog.dart';
import 'food.dart';
import 'hearth.dart';
import 'hunting.dart';
import 'knowledge.dart';
import 'life_tally.dart';
import 'names.dart';
import 'people_map.dart';
import 'person.dart';
import 'quarry.dart';
import 'quarrying.dart';
import 'rafting.dart';
import 'sent_knowledge.dart';
import 'settlement.dart';
import 'splitting.dart';
import 'tribe.dart';
import 'walking.dart';
import 'well.dart';

/// A milestone of people for the chronicle: the world writes it as a
/// [ChronicleEntry] of [event] with [args], as it writes nature's.
final class PeopleNote implements NatureNote {
  const PeopleNote(this.event, this.args);

  @override
  final ChronicleEvent event;

  @override
  final Map<String, String> args;

  @override
  String toString() => 'PeopleNote(${event.name}, $args)';
}

/// The people of a world: the tribe living on the land, if one does, and
/// what outlives it.
///
/// The first people come by themselves once nature has settled, in the
/// year [arriveYear] of the world's life; later ones only when brought
/// ([bring]), after a tribe died out. They come at the edge of the map
/// nearest fresh water ([PeopleMap.arrivalCell]).
///
/// People draw on a random of their own, [random], never on the world's:
/// a world goes on tick for tick the same whether its people came or not,
/// as far as its nature goes. Everything the people are lies in [toJson].
///
/// They are what nature senses of people ([PeopleSense]): a hunter of a
/// kind that learnt to fear them ([wary]) keeps off them as it roams.
final class People implements PeopleSense {
  People._({
    required this.random,
    required this.comings,
    required this.nextId,
    required this.nextTribe,
    List<Tribe>? tribes,
    Set<String>? gone,
    this.fog,
    this.never = false,
    this.splits = true,
    Map<String, Object?>? food,
    String? drink,
    Map<Species, Set<int>>? wary,
    List<Dwelling>? dwellings,
    List<Settlement>? settlements,
    List<Well>? wells,
    List<Quarry>? quarries,
    List<Ferry>? crossings,
    List<int>? worked,
  }) : tribes = tribes ?? [],
       wells = wells ?? [],
       quarries = quarries ?? [],
       crossings = crossings ?? [],
       worked = worked ?? [],
       dwellings = dwellings ?? [],
       settlements = settlements ?? [],
       gone = gone ?? {},
       _foodWritten = food,
       _drinkWritten = drink,
       wary = wary ?? {};

  /// The people of a world of [seed] that none have come to yet; their
  /// [random] starts from [seed], as it is when the first come.
  ///
  /// [never] is for tests only: people so started never come by
  /// themselves, so that a world can be stepped as it was before people
  /// were. It is not written: read back, they come as ever.
  ///
  /// [splits] false is for tests too, whose subject is not a split: no
  /// tribe of such people splits ([year]). It is not written either.
  factory People.start(int seed, {bool never = false, bool splits = true}) =>
      People._(
        random: WorldRandom(seed ^ _seedMix),
        comings: 0,
        nextId: 0,
        nextTribe: 0,
        never: never,
        splits: splits,
      );

  /// Reads people written by [toJson] for a world of [seed] whose map has
  /// [cells] cells. Bad input may throw any error, but for the fog: where
  /// people came and their fog is missing or unreadable it is made anew,
  /// all covered, and they look again. Without [cells] no fog is read, nor
  /// is the tribe's camp and its people's places checked against the map.
  /// A kind of animal not known now is let go of what hunters fear ([wary]),
  /// the rest kept. People written before the wait of a tribe that must
  /// move ([Tribe.mustRest]) and their first look ([_looked]) were written
  /// read as having neither: such a tribe looks for a camp at once, and the
  /// people look all around them. People written before they kept a list
  /// of tribes ([tribes]) read their one tribe as the first of the list,
  /// numbered `comings - 1` and named by its number ([tribeName]), as it
  /// would have been when it came, with the wait of the people as its own;
  /// the next tribe is numbered [comings]. [splits] is as in [People.start],
  /// for tests.
  factory People.fromJson(
    Map<String, Object?> json,
    int seed, {
    int? cells,
    bool splits = true,
  }) {
    final comings = json['comings']! as int;
    final size = cells == null ? null : math.sqrt(cells).round();
    final tribes = switch (json['tribes']) {
      final Object list => [
        for (final t in list as List<Object?>)
          Tribe.fromJson(t! as Map<String, Object?>, size: size),
      ],
      null => switch (json['tribe']) {
        // Written before the list: one tribe, the wait the people's.
        final Object t => [
          Tribe.fromJson({
            'id': comings - 1,
            'mustRest': ?json['mustRest'],
            ...t as Map<String, Object?>,
          }, size: size),
        ],
        null => <Tribe>[],
      },
    };
    Fog? fog;
    var fogRead = false;
    if (cells != null) {
      try {
        if (json['fog'] case final String written) {
          fog = Fog.fromJson(written, cells);
          fogRead = true;
        }
        // Deliberately any error: unreadable fog costs only the sight.
        // ignore: avoid_catches_without_on_clauses
      } catch (_) {}
      if (fog == null && comings > 0) fog = Fog.covered(cells);
    }
    final people = People._(
      random: switch (json['random']) {
        final Object state => WorldRandom.fromState(state as int),
        null => WorldRandom(seed ^ _seedMix),
      },
      comings: comings,
      nextId: json['nextId']! as int,
      nextTribe: json['nextTribe'] as int? ?? comings,
      tribes: tribes,
      gone: {
        for (final n in json['gone'] as List<Object?>? ?? const [])
          n! as String,
      },
      fog: fog,
      splits: splits,
      food: json['food'] as Map<String, Object?>?,
      drink: cells == null ? null : json['drink'] as String?,
      wary: {
        for (final MapEntry(:key, :value)
            in (json['wary'] as Map<String, Object?>? ?? const {}).entries)
          ?Species.values.asNameMap()[key]: {
            for (final c in value! as List<Object?>) c! as int,
          },
      },
    );
    if (json['sent'] case final List<Object?> sent) {
      people.sent = SentKnowledge.fromJson(sent);
    }
    for (final d in json['dwellings'] as List<Object?>? ?? const []) {
      if (Dwelling.fromJson(d! as Map<String, Object?>) case final read?) {
        people.dwellings.add(read);
      }
    }
    for (final s in json['settlements'] as List<Object?>? ?? const []) {
      people.settlements.add(Settlement.fromJson(s! as Map<String, Object?>));
    }
    for (final p in json['wells'] as List<Object?>? ?? const []) {
      if (Well.fromJson(p! as Map<String, Object?>) case final read?
          when read.cell >= 0 && (cells == null || read.cell < cells)) {
        people.wells.add(read);
      }
    }
    bool onMap(int c) => c >= 0 && (cells == null || c < cells);
    for (final c in json['crossings'] as List<Object?>? ?? const []) {
      if (Ferry.fromJson(c! as Map<String, Object?>) case final read?
          when onMap(read.near) &&
              onMap(read.far) &&
              (size == null || read.spans(size))) {
        people.crossings.add(read);
      }
    }
    for (final q in json['quarries'] as List<Object?>? ?? const []) {
      final read = Quarry.fromJson(q! as Map<String, Object?>);
      if (onMap(read.cell)) people.quarries.add(read);
    }
    for (final c in json['worked'] as List<Object?>? ?? const []) {
      if (onMap(c! as int)) people.worked.add(c);
    }
    // A fog made anew is looked at all around again.
    people._looked = fogRead && json['looked'] == true;
    return people;
  }

  /// How far apart fords stand along a river: one in each stretch of this
  /// many cells of the same river ([fordsOf]), before the fords that join
  /// the pieces a river cuts off. At 8 the people's land holds together in
  /// the delta and the dry subtropics (measured in `fords_test.dart`).
  static const fordEvery = 8;

  /// The year of the world's life the first people come in: nature has
  /// settled by then on every preset (measured in
  /// `tool/people_acceptance/arrive_year_probe_test.dart`).
  static const arriveYear = 20;

  /// What the world's seed is mixed with for the people's [random], so
  /// that it runs apart from the world's.
  static const _seedMix = 0x9E3779B9;

  /// How many come at once, at least and at most.
  static const _fewest = 6, _most = 8;

  /// The ages of the grown people who come, and of the children among
  /// them, in years; how many children come, at least and at most.
  static const _grownFrom = 16.0, _grownTo = 35.0;
  static const _childFrom = 3.0;
  static const _fewestChildren = 1, _mostChildren = 2;

  /// The years a person lives, at least and at most.
  static const _lifeFrom = 40.0, _lifeTo = 60.0;

  /// The odds that a child, and a grown person, dies of illness in a year:
  /// children die more often.
  static const childDeath = 0.03, grownDeath = 0.005;

  /// The share of fed steps over the last years ([Tribe.welfare]) at which
  /// a tribe by the water bears children; how many are born a year for
  /// each grown woman, one more at the odds of what is left over.
  static const plenty = 0.85, bornShare = 0.25;

  /// A second's odds that one standing in a burning cell or in lava dies,
  /// as an animal under the trees ([Fire.flee]).
  static const _burnDeath = 0.5;

  /// The most steps from the camp a new camp is looked for first, as far
  /// as people go for food.
  static const _moveNear = Feeding.reach;

  /// The seconds a tribe lives at a new camp, or the camp it came to,
  /// before it looks for another one for food: a year, to know the land
  /// round it.
  static const _settle = Nature.secondsPerYear * 1.0;

  /// How many years of the tribe's food the land round its camp is to
  /// hold for it to stay, and a new camp to hold for it to go there: a
  /// tribe with little more than a year's left round it goes hungry
  /// already, the land regrowing slower than it eats.
  static const _moveMargin = 1.5;

  /// How many years of the tribe's food the land its grown people walk to
  /// ([Tribe.foodWithin], [Feeding.homeRound] steps of the way) is to hold
  /// for it to stay where a roof of its own stands whole at its camp
  /// ([settledAt]): less than [_moveMargin], for a tribe at home eats its
  /// land down further before it leaves, and so lives at one camp long
  /// enough for the camp to become a settlement ([settleYears]).
  static const homeMargin = 0.5;

  /// The seconds a tribe that must move and found no camp to move to
  /// waits before it looks again: the whole land is searched for one.
  static const _mustAgain = Nature.secondsPerYear / 8;

  /// The seconds a tribe that stayed at its own roof ([homeMargin]) waits
  /// before it counts the land it walks again: the count reads the land
  /// [Feeding.homeRound] steps round, and the land is eaten slowly.
  static const _homeAgain = Nature.secondsPerYear / 8;

  /// The cells off the old camp, along the farther axis, from which a move
  /// along the same water goes to the chronicle ([_moveOn]).
  static const farMove = 10;

  /// The fewest people of a tribe that splits ([_split]): six leave it
  /// and more than six stay. Thirty by the probes of 2026-11-06, the
  /// owner's pick: the only value of those tried whose starved deaths per
  /// 100 person-years stayed within the tenth more over no splitting that
  /// the probe allowed, and the only one that also kept the branches
  /// apart in the owner's world. The probes, the first tribe's own
  /// survival and the other measures of the design are in
  /// `docs/records/2026-11-06-world-split-report.md`.
  static const splitFrom = 30;

  /// How many years of the tribe's food the land round its camp is to
  /// hold for it not to be crowded ([crowded]): more than [_moveMargin], so
  /// that a tribe splits before it moves for food, and before it hungers.
  static const crowdYears = 3.0;

  /// The fewest years after a tribe split, or parted from another, before
  /// it splits again.
  static const splitAgain = 20;

  /// The fewest people of a tribe that splits as it leaves its camp
  /// ([_moveOn]): a tribe so big starves on the way, gathering what it
  /// carries from the land it ate down. Forty-five by the probes of
  /// 2026-11-13 in the broadleaf, of 30, 45 and 60: see
  /// `docs/records/2026-11-13-world-kid-hunger-report.md`.
  static const moveSplitFrom = 45;

  /// The most tribes living at once: none splits while there are as many.
  static const tribesMost = 8;

  /// The cells of land a tribe needs ([landFeedsAnother]): none splits on
  /// a piece of land that holds a living tribe for every [landPerTribe]
  /// cells of it already, nor on one of fewer cells than twice as many.
  /// Without it the branches all stayed on the first tribe's island and
  /// filled it with four to five times the people one tribe kept, and they
  /// starved. Small islands, as the archipelago's, do not split. Hunger
  /// grows with the tribes on the land: 1600, the owner's pick over the
  /// 400 first chosen, which held no split back. In the probe of 24
  /// worlds each of desert, steppe and savanna, 800 years, starved deaths
  /// per 100 person-years in the steppe 0.051 against 0.094 at 400 and
  /// 0.029 with no splitting, at most 2.4 tribes against 5.8; the first
  /// tribe lived in as many worlds. See
  /// `docs/records/2026-11-06-world-hungry-path-report.md`.
  static const int landPerTribe = 1600;

  /// The cells of land a tribe needs for one to split off a big tribe as
  /// it leaves its camp ([_moveOn], [moveSplitFrom]): half [landPerTribe].
  /// A tribe leaving land eaten down splits where the land would hold no
  /// more tribes at the end of a year, but not where it holds as many at
  /// twice as close. Without it the islands filled with tribes: in the
  /// probe of 2026-11-13, 96 worlds of the archipelago split 400 times
  /// against none and starved 2.5 times as often; with it they did not
  /// split, and the broadleaf starved as without it.
  static const int moveLandPerTribe = landPerTribe ~/ 2;

  /// The most steps from the camp the nearest land not seen may lie for
  /// the tribe to look for food by what it saw: as far as a sated scout
  /// goes and comes back ([Feeding.scoutReach]). Past it, a tribe whose
  /// land runs low goes toward the land not seen ([_moveOn]).
  static const frontierFar = 2 * Feeding.reach;

  /// The most steps off the camp a move toward the land not seen goes: the
  /// movers eat on the way ([Feeding.after]).
  static const frontierMove = 3 * Feeding.reach;

  /// The fewest steps nearer the land not seen a move toward it brings
  /// the tribe.
  static const frontierGain = 5;

  /// The most seconds of being fed each carries on a move ([Feeding.provision]).
  static const _packMost = 4 * Nature.secondsPerYear;

  /// The seconds of being fed each of [t] takes for the way on [m] from
  /// its camp [from] to [to] ([Feeding.provision]): the way at a walk, and
  /// over the water of each raft on it the wait for the trips that take
  /// the tribe over ([ferryWait]); [_packMost] at the most.
  @visibleForTesting
  static double packFor(Tribe t, PeopleMap m, int from, int to) {
    final ways = m.waysTo(from);
    if (ways[to] >= NatureMap.unreached) return _packMost;
    var secs = ways[to] / Person.speed;
    if (m.rafted) {
      // Back down the way from [to]: a step at a time to a neighbour one
      // step nearer [from] that one walks on from, as the ways were read.
      final size = m.size, n = t.people.length;
      var i = to, water = 0;
      while (ways[i] > 0) {
        final x = i % size, near = ways[i] - 1;
        bool back(int c) => ways[c] == near && m.passes(c, i);
        final j = x > 0 && back(i - 1)
            ? i - 1
            : x < size - 1 && back(i + 1)
            ? i + 1
            : i >= size && back(i - size)
            ? i - size
            : i < size * (size - 1) && back(i + size)
            ? i + size
            : -1;
        if (j < 0) break;
        if (m.afloat[i]) water++;
        if (water > 0 && !m.afloat[j]) {
          secs += ferryWait(n, water);
          water = 0;
        }
        i = j;
      }
    }
    return math.min(secs, _packMost);
  }

  /// How many seconds longer than at a walk [n] people take over [water]
  /// cells of a raft's water, at the most: the raft comes for them from
  /// the other landing and takes them over [Ferry.seats] at a time, each
  /// trip there and back, a step more each way as the sketch goes by
  /// steps, and lying by the landing [Ferry.boardSeconds]. The ride saves
  /// the walk over the water but not a step at the landings: riders step
  /// onto and off the raft there (`testing/world/sim/people/ferry_test.dart`
  /// times the trips).
  @visibleForTesting
  static double ferryWait(int n, int water) {
    final trips = (n / Ferry.seats).ceil();
    final way = (water - Ferry.length) / Ferry.speed + Nature.stepSeconds;
    final over = trips * (2 * way + Ferry.boardSeconds);
    return math.max(0.0, over - water / Person.speed);
  }

  /// The fewest seconds a tribe stands at a stage of its [Tribe.route]
  /// before it goes on, and the most: it goes on between the two once
  /// each has food for the next leg ([Person.pack]), and at the most
  /// whether they have it or not.
  static const stageLeast = Nature.secondsPerYear / 8;
  static const stageMost = Nature.secondsPerYear / 2;

  /// The cells from [a] to [b] of a map [size] across, along the farther
  /// axis.
  static int _apart(int a, int b, int size) =>
      math.max((a % size - b % size).abs(), (a ~/ size - b ~/ size).abs());

  /// The people's own random. Nothing draws on it before the first come.
  final WorldRandom random;

  /// The tribes living on the land, in the order they came or parted;
  /// none before the first come and once every one died out.
  final List<Tribe> tribes;

  /// The first of [tribes]; null while none lives.
  Tribe? get tribe => tribes.firstOrNull;

  /// Makes [t] the one tribe living on the land, or leaves none where it
  /// is null: for tests.
  set tribe(Tribe? t) => tribes
    ..clear()
    ..addAll([?t]);

  /// The [Tribe.id] of the next tribe: ids grow over every tribe.
  int nextTribe;

  /// The names of the tribes that died, which no tribe after them is
  /// given ([nextName]), so that the chronicle tells of one tribe by each
  /// name. People written before they kept them read none.
  final Set<String> gone;

  /// The name of the tribe numbered [nextTribe]: [tribeName] of its
  /// number, none of the names of the tribes living, dying or dead
  /// ([gone]).
  String nextName() =>
      tribeName(nextTribe, taken: {for (final o in tribes) o.name, ...gone});

  /// How many times people came, by themselves or brought.
  int comings;

  /// The [Person.id] of the next person: ids grow over every tribe.
  int nextId;

  /// What the people have seen of the land; null before the first come
  /// (the world is seen whole), then for good, through the death of a tribe
  /// and the coming of the next.
  Fog? fog;

  /// The cells seen since [takeSeen] last gave them.
  var _seen = <int>[];

  /// The cells newly seen since the last call, for the world to tell as one
  /// revision of its picture.
  List<int> takeSeen() {
    final cells = _seen;
    _seen = [];
    return cells;
  }

  /// Lifts the fog where each living person of [t] stands; where [moved],
  /// only where one came to a new cell this step, for one who stayed in
  /// theirs sees nothing new, but on the first look of these people,
  /// which may follow a fog made anew ([People.fromJson]).
  void _look(World w, Tribe t, {bool moved = false}) {
    final f = fog;
    if (f == null) return;
    final all = !moved || !_looked;
    _looked = true;
    for (final p in t.people) {
      if (!all && p.px.floor() == p.x.floor() && p.py.floor() == p.y.floor()) {
        continue;
      }
      _seen.addAll(f.look(w.land, p.x, p.y));
    }
  }

  /// Whether these people looked yet ([_look]); written once they did,
  /// and read back only with the fog they looked through.
  var _looked = false;

  /// The food of the land, from the first coming on; null before, and in a
  /// world read back until its first step ([foodOf]).
  FoodStock? get food => _food;
  FoodStock? _food;

  /// The food as written, read as soon as its world is ([World.fromJson]).
  Map<String, Object?>? _foodWritten;

  /// The food of [w]'s land: read as written, or found anew where none was
  /// written or it cannot be read. Null before the first come.
  FoodStock? foodOf(World w) {
    if (_food case final f?) return f;
    if (comings == 0) return null;
    final map = mapOf(w);
    if (_foodWritten case final written?) {
      _foodWritten = null;
      try {
        return _food = FoodStock.fromJson(written, map, w.nature);
        // Deliberately any error: unreadable food costs only the stock.
        // ignore: avoid_catches_without_on_clauses
      } catch (e) {
        log(
          'the food of the saved people could not be read: $e',
          name: 'World',
        );
      }
    }
    return _food = FoodStock.start(map, w.nature, random);
  }

  /// Where people drink, read off [_drinkMap] with the forest of the time;
  /// null before the first step needs it, and in a world read back until
  /// then ([drinkOf]).
  DrinkMap? _drink;

  /// The map [_drink] was read off.
  PeopleMap? _drinkMap;

  /// Where people drink as written, read on the first step with its world.
  String? _drinkWritten;

  /// Where people drink on [w]'s land: read as written, or found anew where
  /// none was written, it cannot be read, or it was read off another map.
  /// It is found anew each year and on new land, and written between.
  DrinkMap drinkOf(World w) {
    final map = mapOf(w);
    if (_drink case final d? when identical(_drinkMap, map)) return d;
    _drinkMap = map;
    if (_drinkWritten case final written?) {
      _drinkWritten = null;
      try {
        return _drink = DrinkMap.fromJson(written, map);
        // Deliberately any error: unreadable drinks cost only a look.
        // ignore: avoid_catches_without_on_clauses
      } catch (e) {
        log(
          'where the saved people drink could not be read: $e',
          name: 'World',
        );
      }
    }
    return _drink = _readDrink(map, w.nature.forest);
  }

  /// Where people drink on [m]'s land, with the trees of [forest] and the
  /// wells with water ([waterWells]).
  DrinkMap _readDrink(PeopleMap m, Forest forest) =>
      DrinkMap.read(m, forest, wells: waterWells);

  /// Where people drink is read anew when next asked ([drinkOf]): a well
  /// with water came or went.
  void _drinkAnew() {
    _drink = null;
    _drinkWritten = null;
  }

  /// What the people ate, and what it cost them; not written.
  final tally = FoodTally();

  /// What came of people and the big animals; not written.
  final hunts = HuntTally();

  /// What came of the lives of people; not written.
  final lives = LifeTally();

  /// Told of every move of the camp: from where to where, the food the
  /// tribe may eat round the old one and the food it eats in a year. For
  /// tests.
  @visibleForTesting
  void Function(int from, int to, double left, double need)? onMove;

  /// The pieces of land ([NatureMap.piecesFor] 0) on which each kind of
  /// hunter learnt to fear people: it was beaten off there, or people took
  /// one of it. The land remembers it, not the tribe: it outlives a tribe
  /// and keeps the next one safer.
  final Map<Species, Set<int>> wary;

  /// How near people make a hunter that fears them uneasy, in cells, and
  /// how uneasy, for each cell nearer than that, each person.
  static const _uneasyWithin = 4.0, _unease = 0.5;

  /// The nature map [unease] reads the pieces of land on: the one [senseOn]
  /// was last given.
  NatureMap? _senseMap;

  /// Nature's sense of these people on the land of [map]: themselves while
  /// some of a tribe live and some kind fears them ([wary]), null
  /// otherwise, when none keeps off them and nature goes as it did before
  /// people.
  PeopleSense? senseOn(NatureMap map) {
    _senseMap = map;
    return wary.isNotEmpty && tribes.any((t) => t.people.isNotEmpty)
        ? this
        : null;
  }

  /// How uneasy a hunter of [s] is at ([x], [y]): where its kind fears
  /// people on that piece of land ([wary]), half for each cell each person
  /// of every tribe is nearer than four; 0 elsewhere.
  @override
  double unease(Species s, double x, double y) {
    final map = _senseMap, pieces = wary[s];
    if (tribes.isEmpty || map == null || pieces == null) return 0;
    final size = map.size;
    final cx = x.floor(), cy = y.floor();
    if (cx < 0 || cy < 0 || cx >= size || cy >= size) return 0;
    if (!pieces.contains(map.piecesFor(0).id[cy * size + cx])) return 0;
    var f = 0.0;
    for (final t in tribes) {
      for (final p in t.people) {
        final d = math.sqrt((p.x - x) * (p.x - x) + (p.y - y) * (p.y - y));
        if (d < _uneasyWithin) f += (_uneasyWithin - d) * _unease;
      }
    }
    return f;
  }

  /// Told of every meal: for tests.
  @visibleForTesting
  void Function(Meal meal)? onMeal;

  /// Whether it is spring in [w]: the first quarter of its year.
  static bool _spring(World w) =>
      w.yearAt(w.tick - World.ticksPerYear ~/ 4) != w.year;

  Feeding _feeding(
    World w,
    Tribe t,
    FoodStock food, [
    Hunting? hunting,
    bool Function(int cell)? hot,
  ]) => Feeding(
    stock: food..spring = _spring(w),
    map: mapOf(w),
    nature: w.nature,
    tribe: t,
    fog: fog,
    random: random,
    year: w.year ?? 0,
    tally: tally,
    onMeal: onMeal,
    shun: hunting?.shuns,
    hot: hot,
    hunt: hunting?.setOut,
    drink: drinkOf(w),
    lives: lives,
    settled: settledAt(t),
  );

  Hunting _hunting(World w, Tribe t) => Hunting(
    tribe: t,
    map: mapOf(w),
    nature: w.nature,
    fog: fog,
    random: random,
    year: w.year ?? 0,
    wary: wary,
    tally: hunts,
    drink: drinkOf(w),
    sheltered: (i) => fencedAt(w, i),
  );

  /// Whether a fence shelters [cell] of [w]: it is fenced
  /// ([Pasture.closed]), or the camp of a settlement whose fence stands
  /// ([Settlement.fenced]), its hearth inside.
  bool fencedAt(World w, int cell) =>
      w.nature.pasture.closed[cell] ||
      settlements.any((s) => s.cell == cell && s.fenced.isNotEmpty);

  /// The living tribe [p] is of; the first where [p] is of none.
  Tribe _tribeOf(Person p) =>
      tribes.firstWhere((t) => t.people.contains(p), orElse: () => tribe!);

  /// [a] goes at [p] of a living tribe of [w] ([Hunting.fight]): for
  /// tests, which may decide whether they are [beaten] off.
  @visibleForTesting
  List<NatureNote> attack(World w, Person p, Creature a, {bool? beaten}) {
    final t = _tribeOf(p);
    final feeding = _feeding(w, t, foodOf(w)!);
    final hunting = _hunting(w, t)..fight(feeding, p, a, beaten: beaten);
    feeding.bury();
    return _byFence(w, t, hunting.lost);
  }

  /// [p] of a living tribe of [w] ate the sort [sort] of [f], and it was
  /// poison: for tests, which may decide whether they [dies].
  @visibleForTesting
  List<NatureNote> poison(World w, Person p, Food f, int sort, {bool? dies}) {
    final t = _tribeOf(p);
    final feeding = _feeding(w, t, foodOf(w)!)
      ..poison(p, f, sort, dies: dies)
      ..bury();
    return _told(w, t, feeding.after(0));
  }

  /// What [t], a tribe of [w], learnt for the first time: sent on to each
  /// other living tribe a way leads to ([PeopleMap.newsSteps]), to be
  /// there two years for each step of the way from now; and the chronicle's
  /// lines for it, for poison, a danger, a hunt, stone, vessels and
  /// dwellings. What
  /// is safe to eat has no line, but is sent. Nothing is drawn from
  /// [random].
  List<NatureNote> _told(World w, Tribe t, List<Known> learnt) {
    if (learnt.isEmpty) return const [];
    if (tribes.length > 1) {
      final steps = mapOf(w).newsSteps(t.camp);
      for (final o in tribes) {
        if (identical(o, t)) continue;
        final far = steps[o.camp];
        if (far >= NatureMap.unreached) continue;
        for (final k in learnt) {
          sent.send(o.id, (w.year ?? 0) + 2 * far, k);
        }
      }
    }
    final named = _named(t);
    return [for (final k in learnt) ?_note(k, named)];
  }

  /// The argument that names [t] in a chronicle line, when another tribe
  /// lives beside it: `{'tribe': name}`, else nothing, so the lines of a
  /// world of one tribe stay as they were. [t] counts as present, so the
  /// line of a tribe dying, written after it is gone, names it too.
  Map<String, String> _named(Tribe t) =>
      tribes.any((o) => !identical(o, t) && o.people.isNotEmpty)
      ? {'tribe': t.name}
      : const {};

  /// Knowledge on its way between tribes, not there yet.
  SentKnowledge sent = SentKnowledge();

  static PeopleNote? _note(Known k, Map<String, String> named) =>
      switch (k.what) {
        Knowing.poisonous => PeopleNote(ChronicleEvent.learnedPoison, {
          'name': k.by ?? '?',
          'she': '${k.she ?? false}',
          'food': k.food!.name,
          'sort': k.food!.sorts[k.sort!],
          ...named,
        }),
        Knowing.dangerous => PeopleNote(ChronicleEvent.learnedDanger, {
          'name': k.by ?? '?',
          'she': '${k.she ?? false}',
          'species': k.species!.name,
          ...named,
        }),
        Knowing.canHunt => PeopleNote(ChronicleEvent.firstHunt, {
          'name': k.by ?? '?',
          'others': '${k.others ?? 0}',
          'species': k.species!.name,
          ...named,
        }),
        Knowing.edible => null,
        Knowing.stone => PeopleNote(ChronicleEvent.learnedStone, named),
        Knowing.vessels => PeopleNote(ChronicleEvent.learnedVessels, named),
        Knowing.shelter => PeopleNote(ChronicleEvent.learnedShelter, named),
        Knowing.quarry => PeopleNote(ChronicleEvent.learnedQuarry, named),
        // Told with the kind that taught it, by [_byFence].
        Knowing.fence => null,
        // Told with the wildfire it was taken from, by [_byFire].
        Knowing.fire => null,
        Knowing.well => PeopleNote(ChronicleEvent.learnedWell, named),
        Knowing.raft => PeopleNote(ChronicleEvent.learnedRaft, named),
        // Found, not learnt: told by [_byOre], and sent to no one.
        Knowing.ore => null,
      };

  /// The seconds by stone ([Tribe.stoneTime]) at which a tribe knows
  /// stone ([Knowing.stone]): a grown person's second on rock counts
  /// whole, on pebbles a quarter ([PeopleMap.stoneAt]). Measured on the
  /// worlds of the people's acceptance, a camp by rock knows it 2 to 5
  /// years after the tribe came, and one by pebbles alone in 20 or so,
  /// most in 10 to 30.
  static const stoneNeed = 300.0;

  /// The grown of [t], living, by stone on [w]'s land for [dt] seconds:
  /// each adds the stone to hand where they stand ([PeopleMap.stoneAt]) to
  /// [Tribe.stoneTime]; once it comes to [stoneNeed] the tribe knows stone
  /// from the year of the world, told in the chronicle. The whole tribe
  /// learns it at once, from those who knapped it where it lies, with no
  /// news carried to the camp. Nothing is drawn from [random]: the people
  /// go on the same by stone and by none.
  List<NatureNote> _byStone(World w, Tribe t, double dt) {
    if (t.knowsStone) return const [];
    final m = mapOf(w), size = m.size;
    for (final p in t.people) {
      if (p.child) continue;
      t.stoneTime += m.stoneAt(cellAt(p.x, p.y, size)) * dt;
    }
    if (t.stoneTime < stoneNeed) return const [];
    final k = Known(Knowing.stone, year: w.year ?? 0);
    t.knowledge.add(k);
    return _told(w, t, [k]);
  }

  /// How many big beasts the party of a tribe that knaps stone takes
  /// ([Tribe.gutted]) before the tribe knows vessels ([Knowing.vessels]):
  /// the stomachs and bladders of so many show what they are good for.
  static const vesselNeed = 20;

  /// Once [Tribe.gutted] comes to [vesselNeed] the tribe knows vessels from
  /// the year of the world, told in the chronicle. The whole tribe learns
  /// it at once, with no one named. Nothing is drawn from [random].
  List<NatureNote> _byVessels(World w, Tribe t) {
    if (!t.knowsStone || t.knowsVessels || t.gutted < vesselNeed) {
      return const [];
    }
    final k = Known(Knowing.vessels, year: w.year ?? 0);
    t.knowledge.add(k);
    return _told(w, t, [k]);
  }

  /// The least cold a second at the camp counts for ([Tribe.chill]): even
  /// a warm land has cold nights.
  static const coldFloor = 0.1;

  /// The cold ([Tribe.chill]) a tribe lives through before it knows
  /// dwellings ([Knowing.shelter]).
  static const shelterNeed = 500.0;

  /// The hides ([Tribe.hides]) a tribe has before it knows dwellings.
  static const shelterHides = 3;

  /// The seconds a tribe stands at a camp ([Tribe.atCamp]) before it
  /// builds there.
  static const shelterStay = Nature.secondsPerYear / 4;

  /// [t], living on [w]'s land for [dt] seconds: with a grown one among
  /// it, [dt] weighed by the cold of its camp's cell ([PeopleMap.cold]),
  /// at least [coldFloor], is added to [Tribe.chill], at the camp or on
  /// the way to it, however many they are: a big tribe in a mild land does
  /// not learn before a small one in the cold, and one on the move in the
  /// cold freezes no less. At its camp, not walking to it or on a move by
  /// stages, the tribe stood there [dt] more ([Tribe.atCamp]); once the
  /// chill comes to [shelterNeed] there with [shelterHides] hides, the
  /// tribe knows dwellings from the year of the world, told in the
  /// chronicle. The whole tribe learns it at once, with no one named.
  /// Nothing is drawn from [random].
  List<NatureNote> _byShelter(World w, Tribe t, double dt) {
    if (t.people.isEmpty) return const [];
    if (!t.knowsShelter && t.people.any((p) => !p.child)) {
      t.chill += math.max(mapOf(w).cold[t.camp], coldFloor) * dt;
    }
    if (t.moving || t.onRoute) return const [];
    t.atCamp += dt;
    if (t.knowsShelter) return const [];
    if (t.chill < shelterNeed || t.hides < shelterHides) return const [];
    final k = Known(Knowing.shelter, year: w.year ?? 0);
    t.knowledge.add(k);
    return _told(w, t, [k]);
  }

  /// What the need of fire ([Tribe.fireTime]) weighs a second at even in
  /// a land with no cold: meat is cooked everywhere.
  static const fireWarm = 0.2;

  /// The need of fire ([Tribe.fireTime]) a tribe lives in before it makes
  /// fire ([Knowing.fire]).
  static const fireNeed = 200.0;

  /// The big beasts taken ([Tribe.taken]) whose bones and fat keep a
  /// hearth where no wood stands.
  static const fireBones = 3;

  /// How far, in cells along each axis, a grown one sees a wildfire or
  /// glowing lava that teaches fire ([sawFire]).
  static const fireSeen = 4;

  /// Whether there is fuel by the camp of [t] on [w]'s land: bones and fat
  /// enough ([fireBones]), or wood, a tree or a bush living or dead,
  /// within [Feeding.reach] steps ([Building.woodNear]). Never spent.
  bool fuelAt(World w, Tribe t) =>
      t.taken >= fireBones ||
      Building.woodNear(mapOf(w), w.nature.forest, t.camp) != null;

  /// Whether a grown one of [t], on a map [size] cells a side, stands
  /// within [fireSeen] cells along each axis of a cell [hot] says burns
  /// or glows.
  @visibleForTesting
  static bool sawFire(Tribe t, int size, bool Function(int cell) hot) {
    for (final p in t.people) {
      if (p.child) continue;
      final at = cellAt(p.x, p.y, size);
      final cx = at % size, cy = at ~/ size;
      for (
        var y = math.max(0, cy - fireSeen);
        y <= math.min(size - 1, cy + fireSeen);
        y++
      ) {
        for (
          var x = math.max(0, cx - fireSeen);
          x <= math.min(size - 1, cx + fireSeen);
          x++
        ) {
          if (hot(y * size + x)) return true;
        }
      }
    }
    return false;
  }

  /// [t], living on [w]'s land for [dt] seconds, where fire and lava are
  /// [hot]: a wildfire or lava its grown saw ([sawFire]) adds half of
  /// [fireNeed] to [Tribe.fireTime], once a year of the world, stone or
  /// none, fuel or none. At its camp with fuel ([fuelAt]), not walking to
  /// it nor on a move by stages, with a grown one among it, [dt] weighed
  /// by [fireWarm] and the cold of the camp's cell ([PeopleMap.cold]) is
  /// added, however many they are: a big tribe in a mild land does not
  /// learn before a small one in the cold. Once the need comes to
  /// [fireNeed] there, with stone, the tribe makes fire from the year of
  /// the world, told in the chronicle, taken from a wildfire if it saw
  /// one. Its hearth burns ([Tribe.lit]) while it stands at a camp with
  /// fuel, knowing stone, and may set the forest by it alight ([kindle]).
  /// The whole tribe learns it at once, with no one named. Nothing is drawn
  /// from [random] but by [kindle].
  List<NatureNote> _byFire(
    World w,
    Tribe t,
    double dt,
    bool Function(int cell)? hot,
  ) {
    if (t.people.isEmpty) return const [];
    final year = w.year ?? 0;
    if (!t.knowsFire &&
        hot != null &&
        t.fireYear != year &&
        sawFire(t, w.land.size, hot)) {
      t
        ..fireTime += fireNeed / 2
        ..fireYear = year;
    }
    final fuel = !t.moving && !t.onRoute && fuelAt(w, t);
    // Fire sent by another tribe before stone burns none: no fire without
    // stone.
    t.lit = fuel && t.knowsFire && t.knowsStone;
    kindle(w, t, dt);
    if (!fuel || t.knowsFire) return const [];
    if (t.people.any((p) => !p.child)) {
      t.fireTime += (fireWarm + mapOf(w).cold[t.camp]) * dt;
    }
    if (!t.knowsStone || t.fireTime < fireNeed) return const [];
    final k = Known(Knowing.fire, year: year);
    t
      ..knowledge.add(k)
      ..lit = true;
    // Sent to the other tribes as any knowledge, with a line of its own.
    _told(w, t, [k]);
    return [
      PeopleNote(ChronicleEvent.learnedFire, {
        'blaze': '${t.fireYear != null}',
        ..._named(t),
      }),
    ];
  }

  /// How many steps from the nearest drink ([DrinkMap.steps]) a grown one
  /// stands before their time counts as need of wells ([Tribe.wellTime]):
  /// farther than a camp with vessels stands from water
  /// ([Tribe.campWater]).
  static const wellDry = 4;

  /// The need of wells ([Tribe.wellTime]) a tribe lives in before it digs
  /// wells ([Knowing.well]).
  static const wellNeed = 200.0;

  /// [t], living on [w]'s land for [dt] seconds, not on its way to a camp:
  /// each of its grown standing farther than [wellDry] steps from the
  /// nearest drink adds [dt] to [Tribe.wellTime]. Once the need comes to
  /// [wellNeed], with stone and vessels, the tribe digs wells from the year
  /// of the world, told in the chronicle, and the need starts again from
  /// none: without vessels no pit lies where a digger works ([wellReach]).
  /// The whole tribe learns it at once. Nothing is drawn from [random].
  List<NatureNote> _byWell(World w, Tribe t, double dt) {
    if (t.digAt case final at?) {
      // Gone, dug, or left behind out of reach: the pit stays as it is.
      final pit = wellAt(at);
      if (pit == null ||
          pit.state != Pit.digging ||
          mapOf(w).waysTo(t.camp)[at] > wellReach(vessels: t.knowsVessels)) {
        t.digAt = null;
      }
    }
    if (t.people.isEmpty || t.moving || t.onRoute || t.digAt != null) {
      return const [];
    }
    final steps = drinkOf(w).steps, size = mapOf(w).size;
    for (final p in t.people) {
      if (!p.child && steps[cellAt(p.x, p.y, size)] > wellDry) {
        t.wellTime += dt;
      }
    }
    if (t.knowsWell) {
      if (t.wellTime < wellAgain) return const [];
      t.wellTime = 0;
      if (wellSite(w, t) case final site?) {
        t.digAt = site;
        if (wellAt(site) == null) wells.add(Well(cell: site, tribe: t.id));
      }
      return const [];
    }
    if (!t.knowsStone || !t.knowsVessels || t.wellTime < wellNeed) {
      return const [];
    }
    final k = Known(Knowing.well, year: w.year ?? 0);
    t
      ..knowledge.add(k)
      ..wellTime = 0;
    return _told(w, t, [k]);
  }

  /// How many cells of water a raft crosses at most.
  static const raftSpan = 2;

  /// How far, in cells along each axis, from a landing the wood for a raft
  /// may stand ([woodBy]).
  static const raftWood = 2;

  /// The need of rafts ([Tribe.raftTime]) a tribe lives in before it takes
  /// up its first raft; it knows rafts ([Knowing.raft]) once that is tied.
  /// Set on the probe of 2026-11-13, the 12 worlds of the archipelago's
  /// acceptance, 300 years: at 200 the living first tribes learnt rafts a
  /// median 142 years after they came, three of 11 never; at 100, 67
  /// years, two never. All the grown of a tribe together stood on such a
  /// landing 0.1 to 2.8 seconds in a year of 17, the mean over the 300
  /// years: of 17 to 58 landings on the camp's island, one or two lie in
  /// reach of the camp with wood by them.
  static const raftNeed = 100.0;

  /// The cell of a tree or a bush, living or dead, within [raftWood] cells
  /// along each axis of [cell] on [m], where people walk ([PeopleMap.walk]):
  /// the nearest by the larger of the two distances, the first of equals;
  /// null where none stands.
  static int? woodBy(PeopleMap m, Forest forest, int cell) {
    final size = m.size, cx = cell % size, cy = cell ~/ size;
    int? best;
    var near = raftWood + 1;
    for (
      var y = math.max(0, cy - raftWood);
      y <= math.min(size - 1, cy + raftWood);
      y++
    ) {
      for (
        var x = math.max(0, cx - raftWood);
        x <= math.min(size - 1, cx + raftWood);
        x++
      ) {
        final i = y * size + x, d = math.max((x - cx).abs(), (y - cy).abs());
        if (d >= near || !m.walk[i]) continue;
        if (forest.tree[i] == null && !(forest.dead[i] > 0)) continue;
        best = i;
        near = d;
      }
    }
    return best;
  }

  /// The need of rafts ([Tribe.raftTime]) a tribe that ties them lives in
  /// before it starts the next ([raftSite]).
  static const raftAgain = raftNeed / 2;

  /// The most of a tribe that tie a raft at once ([Rafting]).
  static const raftHands = 3;

  /// The trips with poles to the landing a raft takes ([Rafting]).
  static const raftTrips = 4;

  /// The seconds of food a rafter takes for work at the landing, more than
  /// for the way there and back ([Rafting.send]): two trips to the wood
  /// [raftWood] cells off and back, and the work of each ([boneWork]).
  static const raftShift = 2 * (4 * raftWood / Person.speed + boneWork);

  /// The tying of a raft by [t] of [w], fed as in a step: for tests.
  @visibleForTesting
  Rafting raftingOf(World w, Tribe t) =>
      Rafting(t, w, _feeding(w, t, foodOf(w)!), this);

  /// The shore [t] of [w] ties a raft over when it starts one: of
  /// [PeopleMap.shores], one whose near landing lies within [Feeding.reach]
  /// steps of the camp ([PeopleMap.waysTo]), with wood by it ([woodBy]),
  /// both landings seen, the far one on another piece than the camp. Not
  /// where a raft is ready already, nor one another living tribe ties; a
  /// raft forsaken half tied is taken up as it was. Of these the one with
  /// the most food round the far landing ([Tribe.foodAround]), the first of
  /// equals by near, then far; null where there is none. With [toEmpty],
  /// the sites whose far landing lies on an island ([PeopleMap.isles]) no
  /// new camp goes to ([_takenFor]) come first; where there is none, the
  /// choice is as without it. Nothing is drawn from [random].
  Shore? raftSite(World w, Tribe t, {bool toEmpty = false}) {
    final food = foodOf(w);
    if (food == null) return null;
    final m = mapOf(w), ways = m.waysTo(t.camp), home = m.pieces.id[t.camp];
    final seen = fog?.isSeen;
    final memo = Float64List(m.size * m.size)
      ..fillRange(0, m.size * m.size, double.nan);
    final taken = toEmpty ? _takenFor(m) : const <int>{};
    Shore? best;
    var most = double.negativeInfinity;
    Shore? bestEmpty;
    var mostEmpty = double.negativeInfinity;
    for (final s in m.shores) {
      if (ways[s.near] > Feeding.reach || !_siteFree(w, t, m, s, home)) {
        continue;
      }
      final here = t.foodAround(s.far, m, food, seen: seen, memo: memo);
      if (here > most) {
        best = s;
        most = here;
      }
      final isle = m.isles.id[s.far];
      if (toEmpty && isle >= 0 && !taken.contains(isle) && here > mostEmpty) {
        bestEmpty = s;
        mostEmpty = here;
      }
    }
    return bestEmpty ?? best;
  }

  /// Whether [t] of [w] may tie a raft over the shore [s] of [m], wherever
  /// its camp stands: the far landing on another piece than [home], both
  /// landings seen, wood by the near one ([woodBy]); no raft ready there,
  /// none another living tribe ties, and the strait not tied, nor being
  /// tied by another, from the other bank. A raft forsaken half tied is
  /// free.
  bool _siteFree(World w, Tribe t, PeopleMap m, Shore s, int home) {
    final seen = fog?.isSeen;
    if (m.pieces.id[s.far] == home ||
        (seen != null && !(seen(s.near) && seen(s.far))) ||
        woodBy(m, w.nature.forest, s.near) == null) {
      return false;
    }
    if (crossingAt(s.near) case final c? when c.ready || c.far != s.far) {
      return false;
    }
    bool tiedBy(int at) => tribes.any(
      (o) => !identical(o, t) && o.people.isNotEmpty && o.raftAt == at,
    );
    if (tiedBy(s.near)) return false;
    // The same strait tied from the other bank: one crossing is enough.
    if (crossingAt(s.far) case final back?
        when back.far == s.near && (back.ready || tiedBy(s.far))) {
      return false;
    }
    return true;
  }

  /// Whether [t], leaving its camp on [m] for food ([_moveOn]), may go to
  /// tie a raft away ([_landingCamp]): its people may split ([splits]), it
  /// holds no raft, knows stone, has seen land ([fog]), has [splitFrom]
  /// people or more, and its piece of land feeds no other tribe, neither by
  /// its cells ([cellsFeedAnother]) nor by an empty island ([emptyIsles]).
  /// Unlike [_raftWhenCrowded] it does not ask [tribesMost] or
  /// [splitAgain]: the raft is for the hungry, not only for a branch.
  bool _mayRaftAway(Tribe t, PeopleMap m) =>
      splits &&
      t.raftAt == null &&
      t.knowsStone &&
      fog != null &&
      t.people.length >= splitFrom &&
      !cellsFeedAnother(m, t.camp, tribes) &&
      (!islesFeed || emptyIsles(m, t.camp, tribes).isEmpty);

  /// The islands of [m] no new camp goes to: those [takenIsles] gives, and
  /// the island of the far landing of each crossing a living branch other
  /// than [but] ties to go over on ([Tribe.goesOver]): two branches sent to
  /// one island, the second found it taken once its raft was ready.
  Set<int> _takenFor(PeopleMap m, {Tribe? but}) {
    final taken = takenIsles(m, tribes);
    for (final o in tribes) {
      if (identical(o, but) || !o.goesOver || o.people.isEmpty) continue;
      if (o.raftAt case final at?) {
        if (crossingAt(at) case final c?) taken.add(m.isles.id[c.far]);
      }
    }
    return taken;
  }

  /// The raft site and the camp by it that [t] of [w], leaving its camp
  /// for food on land that feeds no other tribe ([_moveOn]), goes to: of
  /// the sites [_landingSites] gives, in its order, the first with a camp
  /// [Tribe.chooseCamp] finds within [Feeding.reach] steps of the near
  /// landing, cheapest from it first, more than [Tribe.foodRound] steps off
  /// the camp, as the usual move goes, and that [ok] takes. Null where
  /// there is none. Nothing is drawn from [random].
  ({Shore site, int camp})? _landingCamp(
    World w,
    Tribe t,
    PeopleMap m,
    FoodStock food,
    bool Function(int cell) ok,
    List<int> drink,
  ) {
    final ways = m.waysTo(t.camp);
    for (final s in _landingSites(w, t, m, food, drink)) {
      final camp = t.chooseCamp(
        m,
        seen: fog?.isSeen,
        from: s.near,
        far: Feeding.reach,
        drinkSteps: drink,
        ok: (i) => ways[i] > Tribe.foodRound && ok(i),
      );
      if (camp != null) return (site: s, camp: camp);
    }
    return null;
  }

  /// The raft sites [t] of [w] may go to tie away from its camp
  /// ([_landingCamp], [_raftBranch]), lazily: of the sites [_siteFree]
  /// takes, those whose near landing lies on the camp's piece, anywhere on
  /// it, and whose far landing lies on an island ([PeopleMap.isles]) no new
  /// camp goes to ([_takenFor]) and that holds a branch of the tribe: a
  /// camp on it where people drink, apart from the camp and the goal of
  /// every other living tribe ([_farFromOthers]) and, where [apartFrom] is
  /// given, [farMove] cells or more off it, with food round it
  /// ([Tribe.foodAround]) for a year of a third of the tribe, those who
  /// leave as it splits ([leavers]). By the food round the far landing,
  /// most first, the first of equals by near, then far ([PeopleMap.shores]).
  /// Nothing is drawn from [random].
  Iterable<Shore> _landingSites(
    World w,
    Tribe t,
    PeopleMap m,
    FoodStock food,
    List<int> drink, {
    int? apartFrom,
  }) sync* {
    final home = m.pieces.id[t.camp], ways = m.waysTo(t.camp);
    final seen = fog?.isSeen, taken = _takenFor(m);
    final memo = Float64List(m.size * m.size)
      ..fillRange(0, m.size * m.size, double.nan);
    final sites = <(Shore, double, int)>[];
    for (final s in m.shores) {
      final isle = m.isles.id[s.far];
      if (ways[s.near] >= NatureMap.unreached ||
          isle < 0 ||
          taken.contains(isle) ||
          !_siteFree(w, t, m, s, home)) {
        continue;
      }
      final here = t.foodAround(s.far, m, food, seen: seen, memo: memo);
      sites.add((s, here, sites.length));
    }
    sites.sort((a, b) {
      final by = b.$2.compareTo(a.$2);
      return by != 0 ? by : a.$3.compareTo(b.$3);
    });
    // An islet with no camp for a branch, once joined, would count as
    // empty for good ([emptyIsles]) and close this way to the tribe.
    final holds = <int, bool>{};
    final branch = t.people.length / 3 * Nature.secondsPerYear;
    bool holdsBranch(int at) => holds[m.isles.id[at]] ??=
        t.chooseCamp(
          m,
          seen: seen,
          from: at,
          drinkSteps: drink,
          ok: (i) =>
              m.isles.id[i] == m.isles.id[at] &&
              (apartFrom == null || _apart(i, apartFrom, m.size) >= farMove) &&
              _farFromOthers(t, i, m.size) &&
              t.foodAround(i, m, food, seen: seen, memo: memo) >= branch,
        ) !=
        null;
    for (final (s, _, _) in sites) {
      if (holdsBranch(s.far)) yield s;
    }
  }

  /// [t], living on [w]'s land for [dt] seconds, not on its way to a camp:
  /// each of its grown standing on a landing of the camp's piece, with wood
  /// by it ([woodBy]) and seen land of another piece across the strait
  /// ([PeopleMap.shores]), adds [dt] to [Tribe.raftTime]. Once the need
  /// comes to [raftNeed], with stone, the tribe that knows no rafts takes
  /// up its first ([_takeUpRaft]) and the need starts again from none; it
  /// knows rafts ([Knowing.raft]) only once that raft is ready, from the
  /// year of the world, told in the chronicle. A tribe that knows them
  /// takes up the next raft at [raftAgain], the need starting again from
  /// none whether it finds a site or not; one it ties it ties until it is
  /// tied, and lets go of it, the work staying in it, once the camp it
  /// stands at or goes to, the goal of its way ([Tribe.route]) where it is
  /// on one, lies too far from the landing, no wood stands by the landing,
  /// the raft is gone or the land joins its landings already. Nothing is
  /// drawn from [random].
  List<NatureNote> _byRaft(World w, Tribe t, double dt) {
    if (t.raftAt case final at?) {
      final c = crossingAt(at);
      final m = mapOf(w);
      // A tribe on its way to a camp by the landing ([_landingCamp]) keeps
      // the site past the stages that lie far from it.
      final goal = t.onRoute ? t.route.last : t.camp;
      if (c == null ||
          c.ready ||
          m.pieces.id[c.near] == m.pieces.id[c.far] ||
          m.waysTo(goal)[at] > Feeding.reach ||
          woodBy(m, w.nature.forest, at) == null) {
        t.raftAt = null;
      }
    }
    // A branch that let its site go stays where it is, as any tribe.
    if (t.raftAt == null) t.goesOver = false;
    final fog = this.fog;
    if (fog == null ||
        t.people.isEmpty ||
        t.moving ||
        t.onRoute ||
        t.raftAt != null) {
      return const [];
    }
    final m = mapOf(w), size = m.size, home = m.pieces.id[t.camp];
    for (final p in t.people) {
      if (p.child) continue;
      final near = cellAt(p.x, p.y, size);
      if (m.pieces.id[near] != home) continue;
      final facing = m
          .farFrom(near)
          .any((far) => m.pieces.id[far] != home && fog.isSeen(far));
      if (facing && woodBy(m, w.nature.forest, near) != null) t.raftTime += dt;
    }
    if (t.knowsRaft) {
      if (t.raftTime >= raftAgain) _takeUpRaft(w, t);
    } else if (t.knowsStone && t.raftTime >= raftNeed) {
      _takeUpRaft(w, t);
    }
    return const [];
  }

  /// [t] takes up a raft: the need starts again from none, and if
  /// [raftSite] finds a site, [Tribe.raftAt] is its near landing, on a
  /// crossing there already or a new [Ferry] of [t]. With [toEmpty], the
  /// site is looked for toward an empty island first ([raftSite]).
  void _takeUpRaft(World w, Tribe t, {bool toEmpty = false}) {
    t.raftTime = 0;
    if (raftSite(w, t, toEmpty: toEmpty) case final site?) _tieAt(t, site);
  }

  /// [t] takes up the raft site [site]: [Tribe.raftAt] is its near
  /// landing, on a crossing there already or a new [Ferry] of [t].
  void _tieAt(Tribe t, Shore site) {
    t.raftAt = site.near;
    if (crossingAt(site.near) case final c?) {
      c.tribe = t.id;
    } else {
      crossings.add(Ferry(near: site.near, far: site.far, tribe: t.id));
    }
  }

  /// What [t] of [w] found in the stone it broke from the cells [loads]:
  /// the ore of a vein there ([DepositKind.vein]) it did not know, known
  /// from this year and told in the chronicle; sent to no other tribe.
  /// Nothing is drawn from [random].
  List<NatureNote> _byOre(World w, Tribe t, List<int> loads) {
    final notes = <NatureNote>[];
    for (final cell in loads) {
      final d = w.land.deposit[cell];
      if (d == null || d.kind != DepositKind.vein) continue;
      final found = Known(Knowing.ore, ore: d.ore, year: w.year ?? 0);
      if (!t.knowledge.add(found)) continue;
      notes.add(
        PeopleNote(ChronicleEvent.foundOre, {'ore': d.ore.name, ..._named(t)}),
      );
    }
    return notes;
  }

  /// The need of a quarry ([Tribe.quarryTime]) a tribe lives in before it
  /// quarries stone ([Knowing.quarry]).
  static const quarryNeed = 10 * Nature.secondsPerYear;

  /// [t], living on [w]'s land for [dt] seconds at its camp, not on its
  /// way to it, with a roof of its own standing whole there
  /// ([settledAt]) and rock to break near ([quarryFor], [quarrySite]):
  /// [dt] goes to [Tribe.quarryTime]. Once the need comes to
  /// [quarryNeed], with stone and dwellings, the tribe quarries from the
  /// year of the world, told in the chronicle, and gathers the need no
  /// more. The whole tribe learns it at once. Nothing is drawn from
  /// [random].
  List<NatureNote> _byQuarry(World w, Tribe t, double dt) {
    if (t.knowsQuarry ||
        t.people.isEmpty ||
        t.moving ||
        t.onRoute ||
        !settledAt(t)) {
      return const [];
    }
    if (quarryFor(w, t) == null && quarrySite(w, t.camp) == null) {
      return const [];
    }
    t.quarryTime += dt;
    if (!t.knowsStone || !t.knowsShelter || t.quarryTime < quarryNeed) {
      return const [];
    }
    final k = Known(Knowing.quarry, year: w.year ?? 0);
    t
      ..knowledge.add(k)
      ..quarryTime = 0;
    return _told(w, t, [k]);
  }

  /// The need of wells ([Tribe.wellTime]) a tribe that digs them lives in
  /// before it starts the next ([wellSite]).
  static const wellAgain = wellNeed / 2;

  /// The seconds of a grown one's work a pit takes for each step of its
  /// depth ([wellWork]).
  static const wellStep = Nature.secondsPerYear / 4;

  /// The most of a tribe that dig its pit at once ([Digging]).
  static const wellHands = 3;

  /// The seconds a digger works at a time before they look round again:
  /// hungry, home; fed, on ([Digging.arrive]).
  static const wellBout = 2.0;

  /// The seconds of food a digger takes for work at the pit, more than for
  /// the way there and back ([Digging.send]).
  static const wellShift = 4 * wellBout;

  /// The most ways from its camp a tribe digs a pit at: within
  /// [Feeding.reach], and near enough that a grown one walks there, digs a
  /// shift ([wellShift]) and walks back before they must drink, the camp
  /// the water they turn to ([DrinkMap.thirsty]); farther with [vessels].
  /// Without them, a camp where people drink, no pit lies that near and
  /// farther than [Tribe.campWater] steps from a drink.
  static int wellReach({required bool vessels}) {
    final limit =
        Thirst.dryCells / Person.speed * (vessels ? Thirst.vessels : 1);
    final ways = ((limit - wellShift) * Person.speed - Thirst.spare) ~/ 2;
    return math.min(Feeding.reach, ways);
  }

  /// The work a pit on land [height] high takes: a step of [wellStep] for
  /// each step of height and one more.
  static double wellWork(int height) => (height + 1) * wellStep;

  /// The digging of a well by [t] of [w], fed as in a step: for tests.
  @visibleForTesting
  Digging diggingOf(World w, Tribe t) =>
      Digging(t, w, _feeding(w, t, foodOf(w)!), this);

  /// The cell [t] of [w] digs a well on when it starts one: earth, sand,
  /// silt or ash ([Well.diggable]) with no water on it, not burning nor
  /// under lava, seen through the fog, on the camp's piece within
  /// [wellReach] steps of the camp ([PeopleMap.waysTo]), and farther
  /// than [Tribe.campWater] steps from a drink, where no camp of a tribe
  /// with vessels stands now. Not a well nor a dry pit, nor a pit another
  /// living tribe digs; a pit left half dug may be taken up. Of these the
  /// one with the most food round it ([Tribe.foodAround]), the first of
  /// equals; null where there is none. Nothing is drawn from [random].
  int? wellSite(World w, Tribe t) {
    final food = foodOf(w);
    if (food == null) return null;
    final m = mapOf(w), size = m.size, ways = m.waysTo(t.camp);
    final drink = drinkOf(w).steps, land = w.land;
    final lava = w.nature.forest.lava, heat = w.nature.volcano.heat;
    final seen = fog?.isSeen;
    final memo = Float64List(size * size)
      ..fillRange(0, size * size, double.nan);
    final cx = t.camp % size, cy = t.camp ~/ size;
    final reach = wellReach(vessels: t.knowsVessels);
    int? best;
    var most = double.negativeInfinity;
    for (
      var y = math.max(0, cy - reach);
      y <= math.min(size - 1, cy + reach);
      y++
    ) {
      for (
        var x = math.max(0, cx - reach);
        x <= math.min(size - 1, cx + reach);
        x++
      ) {
        final i = y * size + x;
        if (ways[i] > reach ||
            !m.walk[i] ||
            land.water[i] != Water.none ||
            !Well.diggable(land.ground[i]) ||
            drink[i] <= Tribe.campWater ||
            lava[i] > 0 ||
            heat[i] > 0 ||
            (seen != null && !seen(i))) {
          continue;
        }
        if (wellAt(i) case final p?
            when p.state != Pit.digging ||
                tribes.any(
                  (o) =>
                      !identical(o, t) && o.people.isNotEmpty && o.digAt == i,
                )) {
          continue;
        }
        final here = t.foodAround(i, m, food, seen: seen, memo: memo);
        if (here > most) {
          best = i;
          most = here;
        }
      }
    }
    return best;
  }

  /// How far from its camp along each axis, in cells, a loss to an animal
  /// teaches a tribe to fence ([Knowing.fence]): the land it lives off.
  static const fenceReach = Feeding.reach;

  /// How far from its camp along each axis, in cells, its burning hearth
  /// keeps hunters off: the camp's cell and those beside it.
  static const fireReach = 1;

  /// The fires a year a burning hearth with grown trees within [fireReach]
  /// of its camp sets alight ([kindle]) where the land is driest
  /// ([hearthDry] 1). Set by the acceptance of 2026-11-11
  /// (`2026-11-11-fire-hearth-step.log`): at 0.01 the hearths' fires
  /// killed more people than all other fires.
  static const hearthFire = 0.005;

  /// How dry the land of each preset is to a hearth's fire, from 0 to 1:
  /// the dry grass and scrub lands most, the green forests and the desert,
  /// whose only wood is that of its oases, less, the wet and the cold
  /// least. Not lightning's (`NatureSpec.lightningYears`): it strikes the
  /// taiga more often than the savanna.
  static const hearthDry = <Preset, double>{
    Preset.steppe: 1,
    Preset.savanna: 1,
    Preset.drySubtropics: 1,
    Preset.desert: 0.3,
    Preset.highlands: 0.3,
    Preset.midlands: 0.3,
    Preset.broadleaf: 0.3,
    Preset.taiga: 0.3,
    Preset.volcanicIsland: 0.3,
    Preset.lakeland: 0.1,
    Preset.archipelago: 0.1,
    Preset.delta: 0.1,
    Preset.tundra: 0.1,
    Preset.marsh: 0.1,
    Preset.jungle: 0.1,
  };

  /// What the chance of a hearth's fire ([kindle]) is multiplied by: 1 in
  /// the game, and not written. For tests.
  @visibleForTesting
  double hearthScale = 1;

  /// The burning hearth of [t] ([Tribe.lit]) on [w]'s land, for [dt]
  /// seconds, may set a grown tree within [fireReach] of its camp alight:
  /// at [hearthFire] fires a year weighed by the dryness of the preset
  /// ([hearthDry]), a fire of nature ([FireCause.hearth]), the tree drawn
  /// among those there. The fire names the tribe as the chronicle does
  /// ([_named]): only while another tribe lives. Only in a world with
  /// fire, and while no fire burns: one fire is on the map at a time, as
  /// with lightning. A hearth that cannot set one alight draws nothing
  /// from [random].
  @visibleForTesting
  void kindle(World w, Tribe t, double dt) {
    if (!t.lit || !w.conditions.hasFire) return;
    final n = w.nature;
    if (n.fire.burning) return;
    final size = w.land.size, forest = n.forest;
    final cx = t.camp % size, cy = t.camp ~/ size;
    final trees = <int>[
      for (
        var y = math.max(0, cy - fireReach);
        y <= math.min(size - 1, cy + fireReach);
        y++
      )
        for (
          var x = math.max(0, cx - fireReach);
          x <= math.min(size - 1, cx + fireReach);
          x++
        )
          if (forest.adult(y * size + x)) y * size + x,
    ];
    if (trees.isEmpty) return;
    final chance =
        hearthFire *
        hearthDry[w.conditions.preset]! *
        hearthScale *
        dt /
        Nature.secondsPerYear;
    if (random.next() >= chance) return;
    n.fire.igniteAt(
      trees[random.nextInt(trees.length)],
      forest,
      n.wildlife,
      random,
      cause: FireCause.hearth,
      tribe: _named(t)['tribe'],
    );
  }

  /// The trips of poles a tribe carries ([Settlement.fenceWork]) for each
  /// cell of the edge of its settlement's fence.
  static const fenceTrips = 2;

  /// The trips of poles the fence of [s] wants on a map [size] cells a
  /// side: [fenceTrips] for each cell of its land not fenced yet with a
  /// side off the map, or on a cell that is neither its land nor its camp.
  /// Land grown past a standing fence wants poles for its own edge alone;
  /// a hole in the fence filled wants none.
  static int fenceNeed(Settlement s, int size) {
    final ring = {s.cell, ...s.land};
    final fenced = s.fenced.toSet();
    var edge = 0;
    for (final i in s.land) {
      if (fenced.contains(i)) continue;
      final x = i % size, y = i ~/ size;
      if (x == 0 ||
          y == 0 ||
          x == size - 1 ||
          y == size - 1 ||
          !ring.contains(i - 1) ||
          !ring.contains(i + 1) ||
          !ring.contains(i - size) ||
          !ring.contains(i + size)) {
        edge++;
      }
    }
    return fenceTrips * edge;
  }

  /// [s] of [w], its tribe at it: once the poles its fence wants are
  /// carried ([fenceNeed]), the land of it not fenced yet is closed to the
  /// animals ([Nature.fence]) and the poles are spent. Land taken after
  /// waits for the poles of its own edge.
  void _closeFence(World w, Settlement s) {
    if (s.land.length == s.fenced.length) return;
    final need = fenceNeed(s, w.land.size);
    if (s.fenceWork < need) return;
    final open = [
      for (final i in s.land)
        if (!s.fenced.contains(i)) i,
    ];
    w.nature.fence(open);
    s.fenced.addAll(open);
    s.fenceWork = math.max(0, s.fenceWork - need);
  }

  /// [t] of [w], that lost one to an animal of kind [lost] by its camp
  /// ([Hunting.lost]), knows to fence from the year of the world, told in
  /// the chronicle with the kind, where it did not and wood stands by its
  /// camp to fence with ([Building.woodNear]). The whole tribe learns it
  /// at once, with no one named. Nothing is drawn from [random].
  List<NatureNote> _byFence(World w, Tribe t, Species? lost) {
    if (lost == null || t.knowsFence || t.people.isEmpty) return const [];
    if (Building.woodNear(mapOf(w), w.nature.forest, t.camp) == null) {
      return const [];
    }
    final k = Known(Knowing.fence, year: w.year ?? 0);
    t.knowledge.add(k);
    // Sent to the other tribes as any knowledge, with no line of its own.
    _told(w, t, [k]);
    return [
      PeopleNote(ChronicleEvent.learnedFence, {
        'species': lost.name,
        ..._named(t),
      }),
    ];
  }

  /// The dwellings standing and being built, at camps lived at and left.
  final List<Dwelling> dwellings;

  /// The pits dug for wells: being dug or left half dug, wells with water
  /// and dry ones; one to a cell.
  final List<Well> wells;

  /// The pit on [cell], if one is dug there.
  Well? wellAt(int cell) => wells.where((p) => p.cell == cell).firstOrNull;

  /// The quarries on the rock by camps; one to a cell.
  final List<Quarry> quarries;

  /// The rafts tied, or half tied, across straits: ready ones join the
  /// land people walk ([PeopleMap.afloat]); one to a near landing.
  final List<Ferry> crossings;

  /// The crossing from the landing [near], if one is tied there.
  Ferry? crossingAt(int near) =>
      crossings.where((c) => c.near == near).firstOrNull;

  /// How many times the ready crossings changed: the map is read anew
  /// when it differs from the one the map was read at ([mapOf]).
  var _crossingsVersion = 0;
  var _mapCrossings = 0;

  /// The ready crossings changed (one came ready, went, or was added): the
  /// map is read anew when next asked ([mapOf]), and so is where people
  /// drink ([drinkOf]), which a world saved now must not write stale.
  void crossingsChanged() {
    _crossingsVersion++;
    _drinkAnew();
  }

  /// The cells of rock quarried out ([workOut]), first worked out first:
  /// no quarry is begun on them again.
  final List<int> worked;

  /// The quarry on [cell], if one is worked there.
  Quarry? quarryAt(int cell) =>
      quarries.where((q) => q.cell == cell).firstOrNull;

  /// The stone a cell gives before it is worked out ([workOut]).
  static const quarryDepth = 16.0;

  /// The seconds of a grown one's work a load of stone takes
  /// ([Quarry.work]).
  static const quarryWork = 8.0;

  /// The seconds a quarrier works at a time before they look round again:
  /// hungry, home; fed, on ([Quarrying.arrive]).
  static const quarryBout = 2.0;

  /// The seconds of food a quarrier takes for work at the quarry, more
  /// than for the way there and back ([Quarrying.send]).
  static const quarryShift = quarryWork;

  /// The most of a tribe that quarry at once ([Quarrying]).
  static const quarryHands = 3;

  /// The stone a load is ([Tribe.stones], [Quarry.taken]).
  static const stoneLoad = 1;

  /// The loads of stone a house of stone takes.
  static const houseStones = 8;

  /// Whether [t] wants stone: it quarries ([Tribe.knowsQuarry]), and at its
  /// camp its dwellings roof all of it ([hutPeople] to each), none being
  /// built, one of them not of stone.
  bool wantsStone(Tribe t) {
    if (!t.knowsQuarry) return false;
    final own = dwellingsAt(t.camp).where((d) => d.tribe == t.id).toList();
    return own.any((d) => d.frame != Frame.stone) &&
        own.every((d) => d.standing) &&
        own.length * hutPeople >= t.people.length;
  }

  /// The quarrying by [t] of [w] at [q], fed as in a step: for tests.
  @visibleForTesting
  Quarrying quarryingOf(World w, Tribe t, Quarry q) =>
      Quarrying(t, w, _feeding(w, t, foodOf(w)!), this, q);

  /// The cell of [m] a quarry on [cell] is worked from, for a camp the
  /// ways from which are [ways] ([PeopleMap.waysTo]): [cell] itself where
  /// people walk; beside a mountain, or rock too steep to stand on, the
  /// side neighbour people walk on with the fewest ways, the first of
  /// equals; null where none is.
  static int? quarryStand(PeopleMap m, int cell, List<int> ways) {
    if (m.walk[cell]) return cell;
    final size = m.size, x = cell % size, y = cell ~/ size;
    int? best;
    void side(int n) {
      if (m.walk[n] && (best == null || ways[n] < ways[best!])) best = n;
    }

    if (y > 0) side(cell - size);
    if (x > 0) side(cell - 1);
    if (x < size - 1) side(cell + 1);
    if (y < size - 1) side(cell + size);
    return best;
  }

  /// Whether stone may be broken on [i] of [w]: rock or a mountain
  /// ([Quarry.breakable]) with no water on it, not burning nor under lava,
  /// seen through the fog and not worked out ([worked]).
  bool _breakable(World w, int i) {
    final land = w.land;
    return Quarry.breakable(land.ground[i]) &&
        land.water[i] == Water.none &&
        w.nature.forest.lava[i] <= 0 &&
        w.nature.volcano.heat[i] <= 0 &&
        (fog?.isSeen(i) ?? true) &&
        !worked.contains(i);
  }

  /// Whether a vein ([DepositKind.vein]) lies in the ground of [i] of
  /// [w], of whatever ore: salt too.
  static bool _vein(World w, int i) =>
      w.land.deposit[i]?.kind == DepositKind.vein;

  /// The cell of [w] a quarry is begun on for the camp [camp]: rock to
  /// break ([_breakable]) with no quarry on it, worked from
  /// ([quarryStand]) within [Feeding.reach] ways of the camp, and so on
  /// its piece of land; a vein ([_vein]) before plain rock, then the
  /// nearest by those ways, the first of equals; null where there is
  /// none. Whether the tribe knows the ore of the vein does not matter.
  /// Nothing is drawn from [random].
  int? quarrySite(World w, int camp) {
    final m = mapOf(w), size = m.size, ways = m.waysTo(camp);
    final cx = camp % size, cy = camp ~/ size;
    // A mountain is worked from beside it: one cell beyond the reach.
    const reach = Feeding.reach + 1;
    int? best;
    var nearest = Feeding.reach + 1, vein = false;
    for (
      var y = math.max(0, cy - reach);
      y <= math.min(size - 1, cy + reach);
      y++
    ) {
      for (
        var x = math.max(0, cx - reach);
        x <= math.min(size - 1, cx + reach);
        x++
      ) {
        final i = y * size + x;
        if (!_breakable(w, i) || quarryAt(i) != null) continue;
        final stand = quarryStand(m, i, ways);
        if (stand == null || ways[stand] > Feeding.reach) continue;
        final v = _vein(w, i);
        if (vein && !v || v == vein && ways[stand] >= nearest) continue;
        best = i;
        nearest = ways[stand];
        vein = v;
      }
    }
    return best;
  }

  /// The quarry that serves the camp of [t] of [w]: of [quarries] worked
  /// from within [Feeding.reach] ways of it, the nearest, the first of
  /// equals by cell. With none, and [make], a new one is begun on the site
  /// ([quarrySite]), if there is one; else null. Nothing is drawn from
  /// [random].
  Quarry? quarryFor(World w, Tribe t, {bool make = false}) {
    final m = mapOf(w), ways = m.waysTo(t.camp);
    Quarry? best;
    var nearest = Feeding.reach + 1;
    for (final q in quarries) {
      final stand = quarryStand(m, q.cell, ways);
      if (stand == null) continue;
      final far = ways[stand];
      if (far < nearest ||
          far == nearest && best != null && q.cell < best.cell) {
        best = q;
        nearest = far;
      }
    }
    if (best != null || !make) return best;
    final site = quarrySite(w, t.camp);
    if (site == null) return null;
    final q = Quarry(cell: site);
    quarries.add(q);
    return q;
  }

  /// [q] of [w] worked out, quarried for the camp [camp]: its cell goes to
  /// [worked], and the quarry goes on to the rock beside it, side by side,
  /// to break ([_breakable]) and with no quarry on it, worked from within
  /// [Feeding.reach] ways of the camp; a vein ([_vein]) before plain rock,
  /// then the nearest, the first of equals, with nothing taken yet. With
  /// no such rock the quarry is gone, and the camp begins another where it
  /// needs stone ([quarryFor]).
  void workOut(World w, Quarry q, int camp) {
    final m = mapOf(w), size = m.size, ways = m.waysTo(camp);
    final from = q.cell, x = from % size, y = from ~/ size;
    worked.add(from);
    int? best;
    var nearest = Feeding.reach + 1, vein = false;
    for (final n in [
      if (y > 0) from - size,
      if (x > 0) from - 1,
      if (x < size - 1) from + 1,
      if (y < size - 1) from + size,
    ]) {
      if (!_breakable(w, n) || quarryAt(n) != null) continue;
      final stand = quarryStand(m, n, ways);
      if (stand == null || ways[stand] > Feeding.reach) continue;
      final v = _vein(w, n);
      if (vein && !v || v == vein && ways[stand] >= nearest) continue;
      best = n;
      nearest = ways[stand];
      vein = v;
    }
    if (best == null) {
      quarries.remove(q);
      return;
    }
    q
      ..cell = best
      ..taken = 0
      ..work = 0;
  }

  /// Whether a camp at [a] and one at [b] of [m] drink of the same water:
  /// of one water within [Tribe.campWater] cells of both along each axis
  /// ([PeopleMap.sameWater]), or of one well with water as near both.
  bool sameWater(PeopleMap m, int a, int b) =>
      m.sameWater(a, b, Tribe.campWater) ||
      waterWells.any(
        (c) =>
            _apart(a, c, m.size) <= Tribe.campWater &&
            _apart(b, c, m.size) <= Tribe.campWater,
      );

  /// The cells of the wells with water ([Pit.water]).
  Iterable<int> get waterWells => [
    for (final p in wells)
      if (p.state == Pit.water) p.cell,
  ];

  /// The dwellings at [cell].
  Iterable<Dwelling> dwellingsAt(int cell) =>
      dwellings.where((d) => d.cell == cell);

  /// The hearth on [cell], with the tribe whose camp it is: at the camp
  /// of a living tribe, burning while its hearth burns ([Tribe.lit]), cold
  /// where it makes fire but the hearth is out, none where it makes no
  /// fire, a burning one first of tribes camped together; else cold on the
  /// camp of a settlement ([Settlement.cell]) and where dwellings stand
  /// with no camp; else none.
  (Hearth, Tribe?) hearthAt(int cell) {
    Tribe? here;
    for (final t in tribes) {
      if (t.camp != cell) continue;
      if (t.lit) return (Hearth.lit, t);
      if (here == null || t.knowsFire && !here.knowsFire) here = t;
    }
    if (here != null) return (here.knowsFire ? Hearth.cold : Hearth.none, here);
    if (settlements.any((s) => s.cell == cell) ||
        dwellingsAt(cell).isNotEmpty) {
      return (Hearth.cold, null);
    }
    return (Hearth.none, null);
  }

  /// Whether [t] is settled: a roof of its own stands whole at its camp.
  /// A settled tribe goes farther for food ([Feeding.homeReach]) and
  /// stays while the land it walks holds [homeMargin] years ([_moveOn]).
  bool settledAt(Tribe t) =>
      dwellingsAt(t.camp).any((d) => d.tribe == t.id && d.standing);

  /// The share of [t] under a roof: [hutPeople] to each dwelling of its
  /// own standing at its camp, at most all.
  double housed(Tribe t) {
    if (t.people.isEmpty) return 0;
    final roofs = dwellingsAt(t.camp)
        .where((d) => d.tribe == t.id && d.standing && d.leftYear == null)
        .length;
    return math.min(1, roofs * hutPeople / t.people.length);
  }

  /// How many people one dwelling roofs.
  static const hutPeople = 5;

  /// How much of the illness of a year a roof spares in the bitterest
  /// cold, all of a tribe under roofs: in a warm land, none.
  static const housedCure = 0.5;

  /// How many times the births of a tribe all under roofs are of one
  /// not.
  static const housedBorn = 1.25;

  /// How much of the illness of a year a burning hearth ([Tribe.lit])
  /// spares in the bitterest cold; in a land with no cold, the share
  /// [fireWarm] weighs of it ([illness]).
  static const fireCure = 0.4;

  /// The chance a [child] or a grown one falls ill to death in a year, of
  /// a tribe [housed] so much ([People.housed]) at a camp so [cold]
  /// ([PeopleMap.cold]), by a hearth that burns if [lit] ([fireCure]).
  static double illness({
    required bool child,
    required double cold,
    required double housed,
    bool lit = false,
  }) =>
      (child ? childDeath : grownDeath) *
      (1 - housedCure * cold * housed) *
      (lit ? 1 - fireCure * (fireWarm + cold) / (fireWarm + 1) : 1);

  /// The share of its grown women a tribe [housed] so much bears in a
  /// year: more all under roofs.
  static double bornShareOf(double housed) =>
      housed >= 1 ? bornShare * housedBorn : bornShare;

  /// The hides a hut ([Frame.poles]) takes, and a dwelling of bone
  /// ([Frame.bones]).
  static const hutHides = 1, boneHides = 2;

  /// How many loads of poles a hut takes, and how many works a dwelling
  /// of bone.
  static const hutTrips = 2, boneTrips = 3;

  /// The seconds of one work on a dwelling of bone.
  static const boneWork = 1.0;

  /// The years a dwelling stands after its tribe left it or died.
  static const hutYears = 20;

  /// The years a house of stone stands after its tribe left it or died.
  static const stoneYears = 200;

  /// The hides a house of stone takes for its roof where no wood stands
  /// near its camp.
  static const stoneHides = 1;

  /// How many works at the camp the walls of a house of stone take.
  static const stoneTrips = 4;

  /// How many loads of poles the roof of a house of stone takes where
  /// wood stands near ([Dwelling.poleRoof]): as many as a hut.
  static const stoneRoofTrips = hutTrips;

  /// The years a dwelling of [frame] stands left: [stoneYears] of stone,
  /// [hutYears] else.
  static int leftYears(Frame frame) =>
      frame == Frame.stone ? stoneYears : hutYears;

  /// The settlements, lived in and left, of the tribes living.
  final List<Settlement> settlements;

  /// The settlement whose camp or land [cell] is, if any.
  Settlement? settlementOn(int cell) => settlements
      .where((s) => s.cell == cell || s.land.contains(cell))
      .firstOrNull;

  /// The settlement grown from the camp at [cell], if any.
  Settlement? settlementAt(int cell) =>
      settlements.where((s) => s.cell == cell).firstOrNull;

  /// The years a tribe lives at a camp in its dwellings before the camp is
  /// a settlement ([Dwelling.lived]).
  static const settleYears = 5;

  /// How many living a cell of a settlement's land is for, and the most
  /// cells it holds.
  static const settlePeople = 5, settleMost = 9;

  /// The years a settlement no one lived in stands before it is given
  /// back to nature.
  static const abandonYears = 30;

  /// How many steps nearer a camp with the tribe's dwellings standing
  /// counts when it chooses a camp, and its settlement.
  static const hutWeight = 4, settleWeight = 8;

  /// The cells of land [s] holds on [w] for [living] people: those it has,
  /// and more round its camp to one for each [settlePeople] living, at
  /// most [settleMost]; the nearest by the ways from the camp first
  /// ([PeopleMap.waysTo]), of equals the first cell. Only land people walk
  /// that is not water, rock, held by people already ([Forest.taken]) nor
  /// a place they drink ([DrinkMap.drinks]), and no wooded cell beside a
  /// place they drink in a wood: its trees cut, the wood there would
  /// thin below [Thirst.forestFrom]. A settlement cuts no one off the
  /// water.
  List<int> landOf(World w, Settlement s, int living) {
    final want = math.min(settleMost, (living / settlePeople).ceil());
    final have = [...s.land];
    if (have.length >= want) return have;
    final m = mapOf(w), ways = m.waysTo(s.cell), size = m.size;
    final forest = w.nature.forest;
    final rock = w.nature.pasture.rock, taken = forest.taken;
    final drinks = drinkOf(w).drinks, water = w.land.water;
    bool byWoodDrink(int i) {
      if (!forest.wooded(i)) return false;
      final x = i % size, y = i ~/ size;
      for (var b = math.max(0, y - 1); b <= math.min(size - 1, y + 1); b++) {
        for (var a = math.max(0, x - 1); a <= math.min(size - 1, x + 1); a++) {
          final j = b * size + a;
          if (drinks[j] && m.drinkSteps[j] > 1) return true;
        }
      }
      return false;
    }

    final free = [
      for (var i = 0; i < ways.length; i++)
        if (m.walk[i] &&
            ways[i] < NatureMap.unreached &&
            water[i] == Water.none &&
            !rock[i] &&
            !taken[i] &&
            !drinks[i] &&
            !byWoodDrink(i))
          i,
    ]..sort((a, b) => ways[a] != ways[b] ? ways[a] - ways[b] : a - b);
    return [...have, ...free.take(want - have.length)];
  }

  /// How many steps nearer each cell counts for [t] choosing a camp
  /// ([Tribe.chooseCamp]): its own settlement [settleWeight], a camp with
  /// a dwelling of its own standing whole there, lived in or left,
  /// [hutWeight], any other none.
  int Function(int cell) homePull(Tribe t) {
    final homes = <int, int>{
      for (final d in dwellings)
        if (d.tribe == t.id && d.standing) d.cell: hutWeight,
      for (final s in settlements)
        if (s.tribe == t.id) s.cell: settleWeight,
    };
    return homes.isEmpty ? (_) => 0 : (i) => homes[i] ?? 0;
  }

  /// The settlements at the end of the year [now] of [w]: one whose tribe
  /// stands at it takes the land it wants ([landOf]); one no one lived in
  /// for [abandonYears] gives its land back to nature, told in the
  /// chronicle.
  List<NatureNote> _keepSettlements(World w, int now) {
    if (settlements.isEmpty) return const [];
    final notes = <NatureNote>[];
    for (final s in [...settlements]) {
      if (now - s.lived >= abandonYears) {
        notes.add(_empty(w, s));
        continue;
      }
      final t = tribes.where((t) => t.id == s.tribe).firstOrNull;
      if (t == null || t.camp != s.cell) continue;
      final want = landOf(w, s, t.people.length);
      if (want.length == s.land.length) continue;
      s.land.addAll(
        w.nature.takeLand(want.sublist(s.land.length), field: false),
      );
    }
    return notes;
  }

  /// The settlements of the tribes gone given back, told in [notes].
  void _emptyOrphans(World w, List<NatureNote> notes) {
    for (final s in [...settlements]) {
      if (!tribes.any((t) => t.id == s.tribe && t.people.isNotEmpty)) {
        notes.add(_empty(w, s));
      }
    }
  }

  /// [s] given up: its land is nature's again ([Nature.giveBack]).
  NatureNote _empty(World w, Settlement s) {
    settlements.remove(s);
    w.nature.giveBack([
      for (final i in s.land)
        if (w.nature.forest.taken[i]) i,
    ]);
    return PeopleNote(ChronicleEvent.settlementEmptied, {'tribe': s.name});
  }

  /// [t], at its camp for [dt] seconds, not walking to it nor on a move by
  /// stages: each dwelling of its own standing whole there gathers [dt]
  /// ([Dwelling.lived]), the settlement there was lived in this year
  /// ([Settlement.lived]), and once the eldest of them gathered
  /// [settleYears] years the camp, no settlement yet, becomes one, told in
  /// the chronicle. Nothing is drawn from [random].
  List<NatureNote> _bySettling(World w, Tribe t, double dt) {
    if (t.people.isEmpty || t.moving || t.onRoute) return const [];
    final year = w.year ?? 0;
    var most = 0.0;
    for (final d in dwellingsAt(t.camp)) {
      if (d.tribe != t.id || !d.standing) continue;
      d.lived += dt;
      most = math.max(most, d.lived);
    }
    if (settlementAt(t.camp) case final s?) {
      if (s.tribe == t.id) {
        s.lived = year;
        _closeFence(w, s);
      }
      return const [];
    }
    if (most < settleYears * Nature.secondsPerYear) return const [];
    settlements.add(
      Settlement(
        cell: t.camp,
        tribe: t.id,
        name: t.name,
        founded: year,
        lived: year,
      ),
    );
    return [PeopleNote(ChronicleEvent.settled, _named(t))];
  }

  /// The building of dwellings by [t] of [w], fed by [food]: for tests.
  @visibleForTesting
  Building buildingOf(World w, Tribe t, [Feeding? food]) => Building(
    t,
    mapOf(w),
    w.nature.forest,
    food ?? _feeding(w, t, foodOf(w)!),
    this,
    year: w.year ?? 0,
    quarry: quarryFor(w, t),
  );

  /// Keeps [dwellings] with [w]: one under lava or water is gone at once;
  /// one whose tribe died or lives at another camp is left in this year,
  /// and one its tribe stands at again is lived in again.
  void _keepDwellings(World w) {
    if (dwellings.isEmpty) return;
    final m = mapOf(w);
    final lava = w.nature.forest.lava, heat = w.nature.volcano.heat;
    dwellings.removeWhere(
      (d) => !m.walk[d.cell] || lava[d.cell] > 0 || heat[d.cell] > 0,
    );
    for (final d in dwellings) {
      final t = tribes.where((t) => t.id == d.tribe).firstOrNull;
      if (t == null || t.people.isEmpty || t.camp != d.cell) {
        d.leftYear ??= w.year ?? 0;
      } else if (!t.moving && !t.onRoute) {
        d.leftYear = null;
      }
    }
  }

  /// Keeps [wells] with [w]: a well or a pit under lava or water, or in
  /// the glow of lava, is gone at once, and a tribe digging it digs no
  /// more; where a well with water went, people drink as read anew. A pit
  /// begun and never dug, no living tribe digging it, is no pit: a tribe
  /// that starts one just before it moves on leaves no hole.
  void _keepWells(World w) {
    if (wells.isEmpty) return;
    final m = mapOf(w);
    final lava = w.nature.forest.lava, heat = w.nature.volcano.heat;
    var dried = false;
    wells.removeWhere((p) {
      final c = p.cell;
      if (p.state == Pit.digging &&
          p.work <= 0 &&
          !tribes.any((t) => t.people.isNotEmpty && t.digAt == c)) {
        return true;
      }
      if (m.walk[c] && lava[c] <= 0 && heat[c] <= 0) return false;
      if (p.state == Pit.water) dried = true;
      for (final t in tribes) {
        if (t.digAt == c) t.digAt = null;
      }
      return true;
    });
    if (dried) _drinkAnew();
  }

  /// Keeps [crossings] with [w]: a crossing whose landing or water is under
  /// lava, in the glow of lava, no longer water of its sort or a landing
  /// people cannot stand on is gone at once, and a tribe tying it ties no
  /// more. Who rode its raft steps off onto the landing nearer it, or onto
  /// the other where lava or heat is on that one. Where
  /// one ready went the map is read anew, and people standing on its water
  /// step to the land near or are lost ([_standOn]). A crossing
  /// begun and not worked on, no living tribe tying it, is none.
  void _keepCrossings(World w, List<NatureNote> notes) {
    if (crossings.isEmpty) return;
    final m = mapOf(w), land = w.land, size = m.size;
    final lava = w.nature.forest.lava, heat = w.nature.volcano.heat;
    bool bad(int c) => lava[c] > 0 || heat[c] > 0;
    var undone = false;
    crossings.removeWhere((c) {
      var keep = m.walk[c.near] && m.walk[c.far] && !bad(c.near) && !bad(c.far);
      for (final i in Ferry.between(c.near, c.far, size)) {
        keep =
            keep &&
            !bad(i) &&
            land.inside[i] &&
            land.height[i] < WorldLand.mountainFrom &&
            (land.water[i] == Water.river ||
                land.water[i] == Water.lake ||
                land.water[i] == Water.sea);
      }
      if (keep &&
          !c.ready &&
          c.work <= 0 &&
          !tribes.any((t) => t.people.isNotEmpty && t.raftAt == c.near)) {
        keep = false;
      }
      if (keep) return false;
      if (c.ready) undone = true;
      if (c.riders.isNotEmpty) {
        final byId = {
          for (final t in tribes)
            for (final p in t.people) p.id: p,
        };
        // The landing nearer the raft, unless lava or heat is on it.
        final nearer = c.at < 0.5 ? c.near : c.far;
        final other = nearer == c.near ? c.far : c.near;
        // Gone, the raft lies by it for them to step off in their places.
        c.at = (m.walk[nearer] && !bad(nearer) ? nearer : other) == c.far
            ? 1
            : 0;
        for (var k = 0; k < c.riders.length; k++) {
          final (x, y) = c.ashore(k, size);
          byId[c.riders[k]]
            ?..x = x
            ..y = y
            ..px = x
            ..py = y
            ..tx = x
            ..ty = y;
        }
      }
      for (final t in tribes) {
        if (t.raftAt == c.near) t.raftAt = null;
      }
      return true;
    });
    if (!undone) return;
    crossingsChanged();
    final now = mapOf(w);
    for (final t in tribes) {
      _standOn(land, now, t);
    }
    _ifGone(notes);
  }

  /// Keeps [quarries] and [worked] with [w]: a quarry on rock gone under
  /// water or lava, burning, or rock no more, is gone at once, and its
  /// quarriers go home when they come where it was worked from
  /// ([Quarrying.arrive], [walkPeople]); worked rock under water or rock
  /// no more is no longer drawn as worked.
  void _keepQuarries(World w) {
    if (quarries.isEmpty && worked.isEmpty) return;
    final land = w.land;
    final lava = w.nature.forest.lava, heat = w.nature.volcano.heat;
    quarries.removeWhere(
      (q) =>
          !Quarry.breakable(land.ground[q.cell]) ||
          land.water[q.cell] != Water.none ||
          lava[q.cell] > 0 ||
          heat[q.cell] > 0,
    );
    worked.removeWhere(
      (i) => !Quarry.breakable(land.ground[i]) || land.water[i] != Water.none,
    );
  }

  /// Whether they never come by themselves ([People.start]).
  final bool never;

  /// Whether a tribe of them may split ([People.start]).
  final bool splits;

  /// Whether an island with no tribe on it lets a tribe split
  /// ([emptyIsles]). Always so in the game; a test sets it false to run a
  /// world as it ran before islands fed branches. It is not written.
  bool islesFeed = true;

  /// Whether people may be brought ([bring]): the first came, and none
  /// live now.
  bool get canBring => tribes.isEmpty && comings > 0;

  /// The map of [_mapLand], read once for each land.
  PeopleMap? _map;
  WorldLand? _mapLand;

  /// The people's map of [w]'s land, read anew when the land changed.
  PeopleMap mapOf(World w) {
    if (_map case final m?
        when identical(_mapLand, w.land) &&
            _mapCrossings == _crossingsVersion) {
      return m;
    }
    return _readMap(w.land, w.nature.map, w.conditions.preset.cold);
  }

  /// The map of [land] and [nature], with the ready crossings, kept as
  /// the map of the people.
  PeopleMap _readMap(WorldLand land, NatureMap nature, double presetCold) {
    _mapLand = land;
    _mapCrossings = _crossingsVersion;
    return _map = PeopleMap(
      land,
      nature,
      presetCold: presetCold,
      crossings: [
        for (final c in crossings)
          if (c.ready) (near: c.near, far: c.far),
      ],
    );
  }

  /// A step of the people of [w], after the step of its nature: a tribe
  /// whose last one died is gone; a well under lava is gone
  /// ([_keepWells]); the food of the land follows what nature did to it
  /// ([FoodStock.follow]); each living tribe in turn hunts, keeps
  /// off the animals it knows too dangerous, runs from fire and lava
  /// ([_flee]), moves its camp in time ([_moveOn]), walks, strikes at big
  /// game and is gone at by hunters ([Hunting]), eats and hungers, and
  /// tells at the camp what it saw; the food grows back; each tribe learns
  /// by the stone it lives by ([_byStone]) and the cold of its camp
  /// ([_byShelter]); and the first people come in
  /// their year. The milestones go to the chronicle, the death of a tribe
  /// among them on the step its last one dies.
  List<NatureNote> step(World w) {
    final notes = <NatureNote>[];
    _ifGone(notes);
    _emptyOrphans(w, notes);
    _keepDwellings(w);
    _keepWells(w);
    _keepCrossings(w, notes);
    _keepQuarries(w);
    final food = foodOf(w)?..follow(mapOf(w), w.nature);
    if (tribes.isNotEmpty) {
      const dt = Nature.stepSeconds;
      final hot = _hot(w);
      final ferrying = Ferrying(crossings, mapOf(w).size);
      // A tribe that parts as it leaves ([_moveOn]) adds one: it walks
      // and eats from the next step.
      for (final t in [...tribes]) {
        _live(w, t, food!, hot, notes, ferrying);
      }
      if (ferrying.rafts.isNotEmpty) {
        // Asked only of a raft with people on it or waiting.
        Map<int, Person>? byId;
        ferrying.step(
          (id) => (byId ??= {
            for (final t in tribes)
              for (final p in t.people) p.id: p,
          })[id],
          dt,
        );
      }
      food!.regrow(dt);
      // The first look of these people, if this is it, is all round each
      // tribe.
      final looked = _looked;
      for (final t in tribes) {
        // The dead of the step are buried: only the living learn by stone.
        notes.addAll(_byStone(w, t, dt));
        notes.addAll(_byShelter(w, t, dt));
        notes.addAll(_byFire(w, t, dt, hot));
        notes.addAll(_byWell(w, t, dt));
        notes.addAll(_byRaft(w, t, dt));
        notes.addAll(_byQuarry(w, t, dt));
        notes.addAll(_bySettling(w, t, dt));
        _look(w, t, moved: looked);
      }
      _ifGone(notes);
      _emptyOrphans(w, notes);
      return notes;
    }
    // With no one left a raft on its way still comes to its landing, empty,
    // and lies there: not drawn on the way between two steps for good.
    if (crossings.any((c) => c.ready)) {
      Ferrying(crossings, mapOf(w).size).step((_) => null, Nature.stepSeconds);
    }
    food?.regrow(Nature.stepSeconds);
    if (comings == 0 && !never && (w.year ?? 0) >= arriveYear) {
      return [...notes, ..._come(w, ChronicleEvent.peopleCame)];
    }
    return notes;
  }

  /// A step of the living tribe [t] of [w] on [food], fire and lava [hot]
  /// where they are, telling its milestones in [notes]: it hunts, keeps off
  /// the animals it knows too dangerous, runs from fire and lava, moves its
  /// camp in time, walks, strikes at big game and is gone at by hunters,
  /// eats and hungers, and tells at the camp what it saw. Who goes over
  /// water waits for and rides the rafts of [ferrying].
  void _live(
    World w,
    Tribe t,
    FoodStock food,
    bool Function(int cell)? hot,
    List<NatureNote> notes,
    Ferrying ferrying,
  ) {
    const dt = Nature.stepSeconds;
    final hunting = _hunting(w, t);
    final feeding = _feeding(w, t, food, hunting, hot)..chase();
    hunting.keepAway(feeding);
    _flee(w, t, feeding, hot, dt);
    notes.addAll(_moveOn(w, t, feeding, hunting, hot));
    final digging = t.knowsWell ? Digging(t, w, feeding, this) : null;
    final rafting = t.raftAt == null ? null : Rafting(t, w, feeding, this);
    final quarry = wantsStone(t) ? quarryFor(w, t, make: true) : null;
    final quarrying = quarry == null
        ? null
        : Quarrying(t, w, feeding, this, quarry);
    final building = t.knowsShelter
        ? Building(
            t,
            mapOf(w),
            w.nature.forest,
            feeding,
            this,
            year: w.year ?? 0,
            quarry: quarry,
          )
        : null;
    walkPeople(
      t,
      mapOf(w),
      dt,
      random,
      fog: fog,
      food: feeding,
      shun: hot == null ? hunting.shuns : (i) => hot(i) || hunting.shuns(i),
      building: building,
      digging: digging,
      rafting: rafting,
      quarrying: quarrying,
      ferrying: ferrying,
    );
    hunting.step(feeding, dt);
    notes.addAll(_byOre(w, t, quarrying?.loads ?? const []));
    for (final _ in building?.finished ?? const <Dwelling>[]) {
      if (++t.stoneHouses == 1) {
        notes.add(PeopleNote(ChronicleEvent.builtStoneHouse, _named(t)));
      }
    }
    for (final pit in digging?.finished ?? const <Well>[]) {
      if (pit.state == Pit.water) _drinkAnew();
      notes.add(
        PeopleNote(
          pit.state == Pit.water
              ? ChronicleEvent.dugWell
              : ChronicleEvent.dryPit,
          _named(t),
        ),
      );
    }
    for (final c in rafting?.finished ?? const <Ferry>[]) {
      crossingsChanged();
      if (t.knowsRaft) {
        notes.add(
          PeopleNote(ChronicleEvent.tiedRaft, {
            'water': c.kind(w.land).name,
            ..._named(t),
          }),
        );
      } else {
        // The first raft ready: the tribe knows rafts from now.
        final k = Known(Knowing.raft, year: w.year ?? 0);
        t.knowledge.add(k);
        notes.addAll(_told(w, t, [k]));
      }
      if (t.goesOver) {
        t.goesOver = false;
        notes.addAll(_goOver(w, t, c, feeding, hunting, hot));
      }
    }
    notes.addAll(_byFence(w, t, hunting.lost));
    notes.addAll(_byVessels(w, t));
    notes.addAll(_told(w, t, feeding.after(dt)));
    // Fed: none of the tribe goes starving.
    if (t.people.isNotEmpty) {
      t.countStep(fed: t.people.every((p) => p.hunger <= Feeding.desperate));
    }
  }

  /// Each tribe whose last one died is gone, told in [notes].
  void _ifGone(List<NatureNote> notes) {
    for (final t in [...tribes]) {
      if (t.people.isNotEmpty) continue;
      tribes.remove(t);
      gone.add(t.name);
      notes.add(
        PeopleNote(ChronicleEvent.tribeDied, {
          'year': '${t.arrivedYear}',
          ..._named(t),
        }),
      );
    }
  }

  /// Whether a cell of [w] burns or its lava glows; null while no fire
  /// burns and the volcano sleeps cold, when none does.
  static bool Function(int cell)? _hot(World w) {
    final n = w.nature;
    if (!n.fire.burning && !n.volcano.active) return null;
    final burn = n.forest.burn, heat = n.volcano.heat;
    return (i) => burn[i] > 0 || heat[i] > 0;
  }

  /// The people of [t] in fire or lava ([hot]) and near it: one standing
  /// in it may die, at [_burnDeath] a second; one who notices it near, or
  /// runs already, runs from it as the animals do ([Fire.fleeTarget]), to
  /// land of their piece that does not burn: where it can, to land from
  /// which their thirst still takes them to water ([keepsWater]). Once no
  /// fire burns and no lava glows, those who ran go home.
  void _flee(
    World w,
    Tribe t,
    Feeding f,
    bool Function(int cell)? hot,
    double dt,
  ) {
    if (hot == null) {
      for (final p in t.people) {
        if (!p.fleeing) continue;
        p.fleeing = false;
        if (p.task == Task.flee) f.home(p);
      }
      return;
    }
    final m = mapOf(w), size = m.size, drink = drinkOf(w);
    for (final p in t.people) {
      if (f.isDead(p)) continue;
      final here = p.y.floor() * size + p.x.floor();
      if (hot(here) && random.next() < _burnDeath * dt) {
        if (f.die(p)) {
          lives.burnt++;
          if (w.nature.forest.burn[here] == 0) {
            lives.burntByLava++;
          } else if (w.nature.fire.cause == FireCause.hearth) {
            lives.burntByHearth++;
          }
        }
        continue;
      }
      // One on a raft rides it over and runs, if they must, from the
      // landing: the water of a raft is of no island, and a way to run
      // chosen over the whole piece could lead back over the raft.
      if (m.afloat[here]) continue;
      // To land of their island, not over a raft: none waits for it by
      // the fire.
      final piece = m.pieces.id[here], isle = m.isles.id[here];
      final to = Fire.fleeTarget(
        p.x,
        p.y,
        size,
        hot,
        (i) =>
            m.walk[i] &&
            !m.afloat[i] &&
            (isle >= 0 ? m.isles.id[i] == isle : m.pieces.id[i] == piece) &&
            !hot(i),
        random,
        fleeing: p.fleeing,
        dt: dt,
        keep: keepsWater(p, drink, size, vessels: t.knowsVessels),
      );
      if (to == null) continue;
      p
        ..tx = to.x
        ..ty = to.y
        ..axis = to.axis
        ..task = Task.flee
        ..fleeing = true
        ..rest = 0
        ..prey = null;
    }
  }

  /// Whether [p], running from where they stand, still reaches water from
  /// a cell of land [size] cells across: their thirst leaves them the way
  /// to it, straight, and on from it to the nearest place to drink
  /// ([DrinkMap.steps]) with [Thirst.spare] over, as [DrinkMap.thirsty]
  /// counts it; [vessels] where their tribe has them.
  @visibleForTesting
  static bool Function(int cell) keepsWater(
    Person p,
    DrinkMap drink,
    int size, {
    required bool vessels,
  }) {
    final reach =
        (Thirst.limit(p, vessels: vessels) - p.thirst) * Person.speed -
        Thirst.spare;
    return (i) {
      final dx = i % size + 0.5 - p.x, dy = i ~/ size + 0.5 - p.y;
      return math.sqrt(dx * dx + dy * dy) + drink.steps[i] < reach;
    };
  }

  /// Moves the camp of [t] in time, while the old one still feeds the tribe:
  /// when the food it may eat round the camp ([Tribe.foodAround], seen, not by
  /// an animal it keeps off) is less than it eats in [_moveMargin] years and,
  /// at a camp where a roof of its own stands whole ([settledAt]), the land
  /// within [Feeding.homeRound] steps of the way ([Tribe.foodWithin]) holds
  /// less than [homeMargin] years; staying so, it counts again in [_homeAgain].
  /// Where the land not seen nearest the camp lies more than [frontierFar]
  /// steps off on its piece, past where scouts go, the tribe goes toward it
  /// first: to the camp of seen land within [frontierMove] steps, kept off by
  /// no animal, with no less food round it than is left here, nearest the land
  /// not seen and at least [frontierGain] steps nearer it than this one, the
  /// cheapest of equals ([Tribe.chooseCamp]). Else, where it may tie a raft
  /// away ([_mayRaftAway]), to a camp by a landing toward an empty island
  /// that would feed it as the next camp would, taking up that raft site
  /// ([_landingCamp]). Else, to a camp of seen land at
  /// least [Tribe.foodRound] + 1 steps off and kept off by no animal: the
  /// nearest with that much food, within [_moveNear] steps first and then
  /// anywhere; else the one with the most food, if it has twice what is left
  /// here. Each of these camps lies at the end of a way by stages
  /// ([DrinkMap.legs], legs of [Thirst.legCells]). At once, wherever there is
  /// one, when the camp stands farther from the place people drink than
  /// [Tribe.campSteps] or its lava glows: by stages first, of land seen and
  /// then of any; then by any way, for standing without water is worse; in land
  /// not seen if none is seen.
  ///
  /// The tribe goes to the camp by stages ([Tribe.route]), one leg at a
  /// time, and stands at each stage a while ([_atStage]); to a camp no way
  /// by stages leads to it goes straight. Those who go carry food for the
  /// first leg ([Feeding.provision]). At a stage the tribe looks for no
  /// other camp unless it must move at once: then it chooses anew. A
  /// tribe looks for food only once it lived [_settle] at its camp; where
  /// there is none to move to, it looks again in half a year, or in
  /// [_mustAgain] where it must move or stands at its own roof. Those
  /// running from fire or lava run on.
  ///
  /// The move goes to the chronicle once, when the camp is chosen: where
  /// the tribe must move, or where the new camp, against the old one and
  /// each of [Tribe.lastCamps], drinks of other water
  /// ([sameWater]) or lies [farMove] cells or more off along an
  /// axis: a short move along the same river or shore, or one back to land
  /// the tribe camped on lately, is not told. The old camp goes to
  /// [Tribe.lastCamps], and so does a stage the tribe chooses anew from;
  /// the stages it only passes do not.
  ///
  /// Tribes camp apart: no camp is chosen nearer than [farMove] cells to
  /// the camp or the goal of another living tribe ([_farFromOthers]). Where
  /// the tribe must move, only the choices by stages keep to it; the choices
  /// by any way do not.
  ///
  /// A tribe of [moveSplitFrom] or more splits as it leaves, before it
  /// takes food for the way: a third ([leavers]) go to a camp of their own
  /// apart from where it goes ([_part]), however lately it split and
  /// whether its land feeds another tribe as a year ends; not where its
  /// land feeds no other at [moveLandPerTribe] cells a tribe
  /// ([cellsFeedAnother]) and has no island with no tribe on it, the one
  /// it goes to not counted ([emptyIsles]); nor while people may not split
  /// ([People.start]), while [tribesMost] tribes live or while any of it
  /// runs from fire or lava, nor where no six would leave and six stay or
  /// there is no place to go. Where only such an island lets it split, the
  /// branch goes to that island. Whole, such a tribe starved on the way: in
  /// the probe of 2026-11-13 in the broadleaf, one of 60 or more on the
  /// move starved twelve to fifty times as often as any other.
  ///
  /// A tribe tying a raft ([Tribe.raftAt]) keeps to its camp, unless it
  /// must move, while the food round it holds a year of the tribe's, not
  /// [_moveMargin] years; the work stays in the raft where it goes.
  List<NatureNote> _moveOn(
    World w,
    Tribe t,
    Feeding f,
    Hunting h,
    bool Function(int cell)? hot,
  ) {
    const dt = Nature.stepSeconds;
    if (t.moveRest > 0) t.moveRest = math.max(0, t.moveRest - dt);
    if (t.mustRest > 0) t.mustRest = math.max(0, t.mustRest - dt);
    if (t.moving || t.people.isEmpty) return const [];
    final m = mapOf(w), food = f.stock, camp = t.camp;
    final heat = w.nature.volcano.heat;
    final drinks = drinkOf(w), drink = drinks.steps;
    final must = !m.walk[camp] || drink[camp] > t.campSteps || heat[camp] > 0;
    if (t.onRoute) {
      if (!must) {
        _atStage(w, t, f, m);
        return const [];
      }
      // The water left the stage, or its lava glows: the way is chosen
      // anew.
      t
        ..route.clear()
        ..stageSince = 0;
    }
    if (must ? t.mustRest > 0 : t.moveRest > 0) return const [];
    // The ways by stages from the camp: read once, when first asked.
    Legs? stages, nearStages;
    Legs legs() => stages ??= drinks.legs(
      camp,
      leg: Thirst.legCells(vessels: t.knowsVessels),
      near: Thirst.legCells(),
    );
    // The ways by the legs people walk without vessels: with vessels a
    // tribe still goes by them where they lead, for a long leg is longer
    // than a child lives on what the tribe carries.
    Legs nearLegs() => nearStages ??= t.knowsVessels
        ? drinks.legs(camp, leg: Thirst.legCells())
        : legs();
    bool reach(int i) => legs().reaches(i);
    final fog = this.fog;
    bool open(int i) => (fog == null || fog.isSeen(i)) && !h.shuns(i);
    // The food of each cell, kept once counted while a camp is chosen.
    Float64List? memo;
    Float64List kept() =>
        memo ??= Float64List(m.size * m.size)
          ..fillRange(0, m.size * m.size, double.nan);
    double fed(int i, {bool keep = true}) =>
        t.foodAround(i, m, food, seen: open, memo: keep ? kept() : null);
    final need = t.people.length * Nature.secondsPerYear * _moveMargin;
    // A tribe tying a raft keeps to its camp on food for a year.
    final keep = t.raftAt != null && !must
        ? t.people.length * Nature.secondsPerYear
        : need;
    // Whether the camp has enough is all that is asked where it need not
    // move: the count stops there.
    final left = must
        ? fed(camp, keep: false)
        : t.foodAround(camp, m, food, seen: open, enough: keep);
    if (!must && left >= keep) return const [];
    final home = settledAt(t);
    if (!must && home) {
      // At home the tribe counts the land its grown people walk to for
      // food, not the square round the camp.
      final homeNeed = need * homeMargin / _moveMargin;
      if (t.foodWithin(
            camp,
            m,
            food,
            steps: Feeding.homeRound,
            seen: open,
            enough: homeNeed,
          ) >=
          homeNeed) {
        t.moveRest = _homeAgain;
        return const [];
      }
    }
    bool safe(int i) => (hot == null || !hot(i)) && !h.shuns(i);
    int? to;
    // The raft site the tribe goes to tie by its new camp, if it goes for
    // one ([_landingCamp]).
    Shore? site;
    bool safeReach(int i) => safe(i) && reach(i);
    // The camps by stages keep [farMove] off the other tribes' camps.
    bool apartReach(int i) => safeReach(i) && _farFromOthers(t, i, m.size);
    if (must) {
      // By stages first, apart from the other tribes; then by any way,
      // near them if need be: standing without water is worse.
      to =
          t.chooseCamp(
            m,
            seen: fog?.isSeen,
            ok: apartReach,
            drinkSteps: drink,
          ) ??
          t.chooseCamp(m, ok: apartReach, drinkSteps: drink) ??
          t.chooseCamp(m, seen: fog?.isSeen, ok: safe, drinkSteps: drink) ??
          t.chooseCamp(m, ok: safe, drinkSteps: drink);
    } else {
      // Toward the land not seen, where scouts do not reach it; else the
      // nearest that feeds the tribe a year, near first; else the one with
      // the most food, if it has twice what is left here.
      // A camp toward the land not seen with less food than is left here
      // starved the tribe on the way there: in the probe of 2026-11-06
      // three in four of those starved in the tundra, and with this the
      // first tribe lived in 16 worlds of 24 in tundra and highlands
      // against 10.
      if (fog != null) {
        to = _towardUnseen(
          t,
          m,
          fog,
          h,
          (i) => apartReach(i) && fed(i) >= left,
          drink,
        );
      }
      // On land that feeds no other tribe, a hungry tribe goes to a camp
      // by a landing toward an empty island and ties a raft there: in the
      // owner's world of 2026-11-14 the only tribe walked from camp to
      // camp on its island nine years in ten, and in 200 years it tied
      // none.
      if (to == null && _mayRaftAway(t, m)) {
        if (_landingCamp(
              w,
              t,
              m,
              food,
              (i) => apartReach(i) && fed(i) >= need,
              drink,
            )
            case final l?) {
          to = l.camp;
          site = l.site;
        }
      }
      final pull = homePull(t);
      for (final far in const [_moveNear, NatureMap.unreached - 1]) {
        to ??= t.chooseCamp(
          m,
          seen: fog?.isSeen,
          away: Tribe.foodRound + 1,
          far: far,
          drinkSteps: drink,
          pull: pull,
          ok: (i) => apartReach(i) && fed(i) >= need,
        );
      }
      if (to == null) {
        var most = 2 * left;
        t.chooseCamp(
          m,
          seen: fog?.isSeen,
          away: Tribe.foodRound + 1,
          drinkSteps: drink,
          ok: (i) {
            if (!apartReach(i)) return false;
            final f = fed(i);
            if (f > most) {
              most = f;
              to = i;
            }
            return false;
          },
        );
      }
    }
    final next = to;
    if (next == null || next == camp) {
      if (must) {
        t.mustRest = _mustAgain;
      } else {
        // At home the tribe stayed down to [homeMargin]: it has not the
        // half year in hand to wait.
        t.moveRest = home ? _mustAgain : Nature.secondsPerYear / 2;
      }
      return const [];
    }
    if (site != null) {
      t.raftTime = 0;
      _tieAt(t, site);
    }
    // A big tribe parts as it leaves: whole, it starved on the way.
    final ready =
        splits &&
        tribes.length < tribesMost &&
        t.people.length >= moveSplitFrom &&
        !t.people.any((p) => p.fleeing);
    // Where the cells feed no other tribe, an empty island may.
    final byCells =
        ready && cellsFeedAnother(m, camp, tribes, perTribe: moveLandPerTribe);
    // The island the tribe itself goes to is not empty: it is taken.
    final isles = ready && !byCells && islesFeed
        ? (emptyIsles(m, camp, tribes).toSet()..remove(m.isles.id[next]))
        : null;
    final going = byCells || (isles != null && isles.isNotEmpty)
        // One burnt in this step is buried only as it ends ([_flee]).
        ? leavers(t, dead: f.isDead)
        : const <Person>[];
    final parted = going.isEmpty
        ? const <NatureNote>[]
        : _part(
            w,
            t,
            going,
            food,
            h,
            hot,
            goal: next,
            onto: byCells ? null : (i) => isles!.contains(m.isles.id[i]),
          );
    onMove?.call(camp, next, left, need);
    // By stages where a way of them leads; straight where none does.
    final route = !reach(next)
        ? const <int>[]
        : nearLegs().reaches(next)
        ? nearLegs().route(next)
        : legs().route(next);
    final first = route.isEmpty ? next : route.first;
    f.provision(packFor(t, m, camp, first), keep: (p) => p.fleeing);
    t
      ..route.clear()
      ..route.addAll(route.skip(1))
      ..stageSince = 0;
    _walkTo(w, t, m, first);
    lives.moves++;
    final back = [
      camp,
      ...t.lastCamps,
    ].any((c) => sameWater(m, c, next) && _apart(c, next, m.size) < farMove);
    t.leftCamp(camp);
    if (!must && back) return parted;
    lives.toldMoves++;
    return [...parted, PeopleNote(ChronicleEvent.tribeMoved, _named(t))];
  }

  /// A step of [t] standing at a stage of its [Tribe.route], on [m]: it
  /// stood there [Tribe.stageSince] seconds, and each, but those running
  /// from fire or lava, takes food for the next leg ([Feeding.provision])
  /// from the land round it. The tribe goes on to the next stage once all
  /// have it, none runs from fire or lava, and it stood [stageLeast]; or
  /// once it stood [stageMost], those who run left to come after.
  ///
  /// Where people drink is read anew each year, and the land may change
  /// under the way: where the next stage is no place to drink any more
  /// ([DrinkMap.camps]; the goal, farther from the water than
  /// [Tribe.campSteps]) or lies farther than a leg off, the tribe does not
  /// go on. It leaves the way and chooses anew from this stage, where it
  /// drinks, on the next step.
  void _atStage(World w, Tribe t, Feeding f, PeopleMap m) {
    t.stageSince += Nature.stepSeconds;
    final next = t.route.first;
    final ways = m.waysTo(t.camp)[next];
    final want = packFor(t, m, t.camp, next);
    f.provision(want, keep: (p) => p.fleeing);
    final ready = t.people.every((p) => !p.fleeing && p.pack + 1e-9 >= want);
    if (t.stageSince < (ready ? stageLeast : stageMost)) return;
    final drinks = drinkOf(w);
    final watered = t.route.length > 1
        ? drinks.camps(next)
        : m.walk[next] && drinks.steps[next] <= t.campSteps;
    if (!watered || ways > Thirst.legCells(vessels: t.knowsVessels)) {
      t
        ..route.clear()
        ..stageSince = 0
        ..moveRest = 0;
      return;
    }
    t
      ..route.removeAt(0)
      ..stageSince = 0;
    _walkTo(w, t, m, next);
  }

  /// Sets [t] walking to [cell] on [m], its new camp or the next stage on
  /// the way to it, but those running from fire or lava: it lives there
  /// [_settle] before it looks for another. A camp in land the tribe has
  /// not seen it looks round at once, as it goes.
  void _walkTo(World w, Tribe t, PeopleMap m, int cell) {
    t
      ..moveCamp(cell, m.size, random, keep: (p) => p.fleeing)
      ..moveRest = _settle;
    if (fog case final f? when !f.isSeen(cell)) {
      _seen.addAll(f.look(w.land, cell % m.size + 0.5, cell ~/ m.size + 0.5));
    }
  }

  /// Whether a camp at [cell] of a map [size] across lies [farMove] cells
  /// or more, along the farther axis, off the camp and off the goal of the
  /// way ([Tribe.route]) of every other living tribe. Tribes camp apart.
  bool _farFromOthers(Tribe t, int cell, int size) {
    for (final o in tribes) {
      if (identical(o, t) || o.people.isEmpty) continue;
      if (_apart(cell, o.camp, size) < farMove) return false;
      if (o.onRoute && _apart(cell, o.route.last, size) < farMove) {
        return false;
      }
    }
    return true;
  }

  /// The camp [_moveOn] moves [t] to toward the land it has not seen
  /// under [fog]; null where that land is near enough for scouts
  /// ([frontierFar]), where there is none on the camp's piece, or where no
  /// camp brings the tribe [frontierGain] steps nearer it. [safe] tells
  /// the camps the tribe may go to, by stages and apart from other tribes;
  /// land [h] shuns is not counted as land to see.
  int? _towardUnseen(
    Tribe t,
    PeopleMap m,
    Fog fog,
    Hunting h,
    bool Function(int cell) safe,
    List<int> drink,
  ) {
    final camp = t.camp, piece = m.pieces.id[camp];
    final unseen = [
      for (var i = 0; i < m.walk.length; i++)
        if (m.walk[i] &&
            !fog.isSeen(i) &&
            m.pieces.id[i] == piece &&
            !h.shuns(i))
          i,
    ];
    if (unseen.isEmpty) return null;
    final steps = m.waysFrom(unseen);
    if (steps[camp] <= frontierFar) return null;
    var least = steps[camp] - frontierGain + 1;
    int? to;
    t.chooseCamp(
      m,
      seen: fog.isSeen,
      far: frontierMove,
      drinkSteps: drink,
      ok: (i) {
        if (safe(i) && steps[i] < least) {
          least = steps[i];
          to = i;
        }
        return false;
      },
    );
    return to;
  }

  /// The end of [year] for the people of [w], after nature's: the food of
  /// the land is read anew for the year that begins; the living grow a
  /// year older, and those past their [Person.life] die, as do some of
  /// illness, children more often ([childDeath], [grownDeath]); a tribe
  /// fed on [plenty] of the steps of its last three years ([Tribe.welfare])
  /// at a camp by the water ([Tribe.campSteps]) bears children,
  /// [bornShare] a year for each grown woman; none is born while the tribe
  /// is between stages ([Tribe.onRoute]); on the last leg, [_bear] may bear
  /// one with the mother on the way. Each living tribe lives its year in
  /// turn, and then may split ([_split]); a tribe that parted from it this
  /// year lives its first year with the next. The death of a tribe and a
  /// split go to the chronicle.
  List<NatureNote> year(World w, int year) {
    final now = w.year ?? year;
    dwellings.removeWhere(
      (d) => d.leftYear != null && now - d.leftYear! >= leftYears(d.frame),
    );
    foodOf(w)?.year(mapOf(w), w.nature);
    // Where people drink is read anew each year, while a tribe lives.
    if (tribes.isNotEmpty) {
      _drinkWritten = null;
      _drink = _readDrink(_drinkMap = mapOf(w), w.nature.forest);
    }
    final notes = <NatureNote>[..._keepSettlements(w, now)];
    // What was sent is there when its year comes, before any dies; to a
    // tribe that died on the way it is not. It is not sent on.
    for (final (:to, :known) in sent.due(w.year ?? year + 1)) {
      final t = tribes.where((t) => t.id == to).firstOrNull;
      if (t == null) continue;
      // Wells told start the need of the first well afresh, as if learnt.
      if (known.what == Knowing.well && !t.knowsWell) t.wellTime = 0;
      // Rafts told end the need of them, as if learnt.
      if (known.what == Knowing.raft && !t.knowsRaft) t.raftTime = 0;
      // A quarry told ends the need of it, as if learnt.
      if (known.what == Knowing.quarry) t.quarryTime = 0;
      t.knowledge.add(known);
    }
    for (final t in [...tribes]) {
      _liveYear(w, t);
      notes.addAll(_split(w, t));
    }
    _ifGone(notes);
    return notes;
  }

  /// [t], a living tribe of [w] that does not split by the usual rule at
  /// the end of a year ([_split]), its land feeding no other tribe or no
  /// branch finding a camp on an empty island ([_part]): if it holds no raft, knows stone, has seen
  /// land ([fog]), has [splitFrom] people or more and is crowded
  /// ([crowded]), it ties a raft toward an empty island. A site by its camp
  /// toward one ([raftSite]) it takes up itself ([_takeUpRaft]); where
  /// there is none, a branch goes to a landing toward one
  /// ([_raftBranch]); where no branch goes, it takes up any site by its
  /// camp by the usual rule ([raftSite]). Nothing is changed where neither
  /// is found, and nothing is drawn from [random] but by those who leave.
  List<NatureNote> _raftWhenCrowded(World w, Tribe t) {
    final fog = this.fog;
    if (t.raftAt != null ||
        !t.knowsStone ||
        fog == null ||
        t.people.length < splitFrom) {
      return const [];
    }
    final m = mapOf(w);
    final food = foodOf(w)!..spring = _spring(w);
    final h = _hunting(w, t);
    bool open(int i) => fog.isSeen(i) && !h.shuns(i);
    if (!crowded(t, m, food, open)) return const [];
    final site = raftSite(w, t, toEmpty: true);
    final isle = site == null ? -1 : m.isles.id[site.far];
    if (isle >= 0 && !_takenFor(m).contains(isle)) {
      _takeUpRaft(w, t, toEmpty: true);
      return const [];
    }
    // In the owner's world of 2026-11-15 three settled tribes stood 23 to
    // 40 steps off the nearest landing toward an empty island, and in 300
    // years none left its camp: six islands of eight were never set foot
    // on.
    final parted = _raftBranch(w, t, m, food, h);
    if (parted.isEmpty && site != null) _takeUpRaft(w, t, toEmpty: true);
    return parted;
  }

  /// A branch of [t], a crowded tribe of [w] on [m] ([_raftWhenCrowded]),
  /// goes to tie a raft toward an empty island: those who leave
  /// ([leavers]) go as a new tribe ([_part]) to a camp within
  /// [Feeding.reach] steps of the near landing of a site [_landingSites]
  /// gives, the first in its order with such a camp; the branch takes up
  /// that site ([Tribe.raftAt]) and goes over once its raft is ready
  /// ([Tribe.goesOver], [_goOver]). The split goes to the chronicle. None
  /// leaves where no six would leave and six stay, or where no site has
  /// such a camp.
  List<NatureNote> _raftBranch(
    World w,
    Tribe t,
    PeopleMap m,
    FoodStock food,
    Hunting h,
  ) {
    final going = leavers(t);
    if (going.isEmpty) return const [];
    final drink = drinkOf(w).steps, hot = _hot(w);
    for (final s in _landingSites(w, t, m, food, drink, apartFrom: t.camp)) {
      final ways = m.waysTo(s.near);
      final parted = _part(
        w,
        t,
        going,
        food,
        h,
        hot,
        onto: (i) => ways[i] <= Feeding.reach,
      );
      if (parted.isEmpty) continue;
      final branch = tribes.last
        ..raftTime = 0
        ..goesOver = true;
      _tieAt(branch, s);
      return parted;
    }
    return const [];
  }

  /// [t] of [w], a branch whose raft [c] is ready ([Tribe.goesOver]), goes
  /// over: to the camp [Tribe.chooseCamp] takes first, cheapest from the
  /// far landing, on the island of it ([PeopleMap.isles]), where no other
  /// living tribe camps or goes ([takenIsles]); one of the land seen a way
  /// by stages leads to, that does not burn ([hot]), that no animal the
  /// tribe keeps off ([h]) is near, apart from the other tribes
  /// ([_farFromOthers]), and round which the food it may eat
  /// ([Tribe.foodAround]) feeds it a year. It goes by stages as a tribe
  /// that moves its camp ([_moveOn]), with food for the first leg from
  /// [f] ([Feeding.provision]), and the crossing goes to the chronicle. It
  /// stays where there is no such camp. The crossing is told, not the move
  /// ([ChronicleEvent.tribeMoved], [onMove]).
  List<NatureNote> _goOver(
    World w,
    Tribe t,
    Ferry c,
    Feeding f,
    Hunting h,
    bool Function(int cell)? hot,
  ) {
    final m = mapOf(w), isle = m.isles.id[c.far], camp = t.camp;
    if (isle < 0 || _takenFor(m, but: t).contains(isle)) return const [];
    final drinks = drinkOf(w), drink = drinks.steps, fog = this.fog;
    final legs = drinks.legs(
      camp,
      leg: Thirst.legCells(vessels: t.knowsVessels),
      near: Thirst.legCells(),
    );
    final near = t.knowsVessels
        ? drinks.legs(camp, leg: Thirst.legCells())
        : legs;
    bool open(int i) => (fog == null || fog.isSeen(i)) && !h.shuns(i);
    final memo = Float64List(m.size * m.size)
      ..fillRange(0, m.size * m.size, double.nan);
    final need = t.people.length * Nature.secondsPerYear;
    final to = t.chooseCamp(
      m,
      seen: fog?.isSeen,
      from: c.far,
      drinkSteps: drink,
      ok: (i) =>
          m.isles.id[i] == isle &&
          legs.reaches(i) &&
          (hot == null || !hot(i)) &&
          !h.shuns(i) &&
          _farFromOthers(t, i, m.size) &&
          t.foodAround(i, m, f.stock, seen: open, memo: memo, enough: need) >=
              need,
    );
    if (to == null) return const [];
    final route = near.reaches(to) ? near.route(to) : legs.route(to);
    final first = route.first;
    f.provision(packFor(t, m, camp, first), keep: (p) => p.fleeing);
    t
      ..route.clear()
      ..route.addAll(route.skip(1))
      ..stageSince = 0;
    _walkTo(w, t, m, first);
    lives.moves++;
    t.leftCamp(camp);
    return [PeopleNote(ChronicleEvent.crossedRaft, _named(t))];
  }

  /// [t], a living tribe of [w], splits at the end of a year where it is
  /// grown and crowded ([crowded]): those who leave it ([leavers]) go to
  /// a camp of their own as a new tribe ([_part]), and the rest stay at
  /// the camp. The split goes to the chronicle. A big tribe also splits as
  /// it leaves its camp ([_moveOn], [moveSplitFrom]).
  ///
  /// It does not split while people may not split ([People.start]), while
  /// [tribesMost] tribes live, while it is on its way to a camp, while any
  /// of it runs from fire or lava, where it must move ([_moveOn]), within
  /// [splitAgain] years of its last split ([Tribe.lastSplit]), where its
  /// piece of land feeds no more tribes than live on it
  /// ([cellsFeedAnother]) and has no island with no tribe on it
  /// ([emptyIsles]), where no six would leave and six stay, or where there
  /// is no place to go. Where only such an island lets it split, the
  /// branch goes to that island. Where neither feeds another, or no branch
  /// finds a camp on such an island, it does not split so but may tie a
  /// raft ([_raftWhenCrowded]): take up a site by its camp, or send a
  /// branch to a landing to tie one ([_raftBranch]).
  ///
  /// Food counts as it does in spring, when the year ends, eggs and all,
  /// however the last step left it. A tribe that does not split draws
  /// nothing from [random] and changes nothing but the raft it may take up;
  /// only those who leave draw on it as they set out. The raft is taken up
  /// after the early returns of the split ([splits], [tribesMost],
  /// [splitAgain], the camp's water), on purpose: a tribe that may not
  /// split may not start one either.
  List<NatureNote> _split(World w, Tribe t) {
    if (!splits || tribes.length >= tribesMost) return const [];
    if (t.moving || t.onRoute || t.people.any((p) => p.fleeing)) {
      return const [];
    }
    final now = w.year ?? 0;
    if (now - t.lastSplit < splitAgain) return const [];
    final m = mapOf(w), camp = t.camp;
    final drinks = drinkOf(w), drink = drinks.steps;
    final heat = w.nature.volcano.heat;
    if (!m.walk[camp] || drink[camp] > t.campSteps || heat[camp] > 0) {
      return const [];
    }
    final byCells = cellsFeedAnother(m, camp, tribes);
    final isles = byCells || !islesFeed ? null : emptyIsles(m, camp, tribes);
    if (!byCells && (isles == null || isles.isEmpty)) {
      return _raftWhenCrowded(w, t);
    }
    final food = foodOf(w)!..spring = _spring(w);
    final h = _hunting(w, t), fog = this.fog;
    bool open(int i) => (fog == null || fog.isSeen(i)) && !h.shuns(i);
    if (!crowded(t, m, food, open)) return const [];
    final going = leavers(t);
    if (going.isEmpty) return const [];
    final parted = _part(
      w,
      t,
      going,
      food,
      h,
      _hot(w),
      onto: byCells ? null : (i) => isles!.contains(m.isles.id[i]),
    );
    // No camp on the empty islands (too small, or too near the camp for
    // a branch): the tribe may still tie a raft toward another piece.
    return parted.isEmpty && !byCells ? _raftWhenCrowded(w, t) : parted;
  }

  /// [going], of the living tribe [t] of [w], leave it: they go by stages
  /// ([DrinkMap.legs]) to a camp of their own as a new tribe, the rest
  /// stay with [t]. The split goes to the chronicle. No one leaves where
  /// there is no place to go.
  ///
  /// The place is the camp [Tribe.chooseCamp] takes first of the land seen
  /// a way by stages leads to, that does not burn ([hot]), that no animal
  /// the tribe keeps off ([h]) is near, and round which the food of [food]
  /// it may eat ([Tribe.foodAround]) feeds those who leave a year; that
  /// lies [farMove] cells or more off the camp, off [goal], where [t] goes,
  /// off each of [Tribe.lastCamps] and off the camp and the goal of every
  /// other living tribe ([_farFromOthers]). Where [onto] is given, the camp
  /// is on a cell it takes: the empty island ([emptyIsles]) that alone lets
  /// the tribe split.
  ///
  /// The new tribe is numbered [nextTribe] and named [nextName]. It knows
  /// what [t] knows and is as skilled, knaps stone and guts beasts as far as
  /// [t] did, and came and last split this year, as [t] last split; what is
  /// on its way to [t] is on its way to it too ([SentKnowledge.copyFor]). It
  /// takes food for the first leg ([Feeding.provision]) and goes, as a tribe
  /// that moves its camp ([_moveOn]).
  List<NatureNote> _part(
    World w,
    Tribe t,
    List<Person> going,
    FoodStock food,
    Hunting h,
    bool Function(int cell)? hot, {
    int? goal,
    bool Function(int cell)? onto,
  }) {
    final now = w.year ?? 0;
    final m = mapOf(w), camp = t.camp;
    final drinks = drinkOf(w), drink = drinks.steps;
    final fog = this.fog;
    bool open(int i) => (fog == null || fog.isSeen(i)) && !h.shuns(i);
    final legs = drinks.legs(
      camp,
      leg: Thirst.legCells(vessels: t.knowsVessels),
      near: Thirst.legCells(),
    );
    final near = t.knowsVessels
        ? drinks.legs(camp, leg: Thirst.legCells())
        : legs;
    final memo = Float64List(m.size * m.size)
      ..fillRange(0, m.size * m.size, double.nan);
    final need = going.length * Nature.secondsPerYear;
    final to = t.chooseCamp(
      m,
      seen: fog?.isSeen,
      drinkSteps: drink,
      ok: (i) =>
          (onto == null || onto(i)) &&
          [
            camp,
            ?goal,
            ...t.lastCamps,
          ].every((c) => _apart(i, c, m.size) >= farMove) &&
          _farFromOthers(t, i, m.size) &&
          legs.reaches(i) &&
          (hot == null || !hot(i)) &&
          !h.shuns(i) &&
          t.foodAround(i, m, food, seen: open, memo: memo, enough: need) >=
              need,
    );
    if (to == null) return const [];
    final route = near.reaches(to) ? near.route(to) : legs.route(to);
    final branch = Tribe(
      id: nextTribe,
      name: nextName(),
      people: going,
      camp: camp,
      arrivedYear: now,
      arrivedCount: going.length,
      lastSplit: now,
      knowledge: t.knowledge.copy(),
      skill: {...t.skill},
      stoneTime: t.stoneTime,
      gutted: t.gutted,
    );
    nextTribe++;
    t
      ..lastSplit = now
      ..people.removeWhere(going.toSet().contains);
    tribes.add(branch);
    sent.copyFor(t.id, branch.id);
    final first = route.first;
    _feeding(
      w,
      branch,
      food,
    ).provision(packFor(branch, m, camp, first), keep: (p) => p.fleeing);
    branch
      ..route.addAll(route.skip(1))
      ..stageSince = 0;
    _walkTo(w, branch, m, first);
    lives.splits++;
    return [
      PeopleNote(ChronicleEvent.tribeSplit, {
        'tribe': t.name,
        'count': '${going.length}',
        'newTribe': branch.name,
      }),
    ];
  }

  /// The end of a year for the living tribe [t] of [w] ([year]): its
  /// people age and fall ill ([illness]), less under roofs in the cold
  /// and by a burning hearth, and its women bear ([bornShareOf]), more all
  /// under roofs.
  void _liveYear(World w, Tribe t) {
    final r = random;
    final dead = <Person>{};
    final m = mapOf(w);
    final housed = this.housed(t);
    final cold = m.cold[t.camp];
    for (final p in t.people) {
      p.age += 1;
      if (p.age >= p.life) {
        dead.add(p);
        lives.old++;
      } else if (r.next() <
          illness(child: p.child, cold: cold, housed: housed, lit: t.lit)) {
        dead.add(p);
        lives.ill++;
        if (p.child) lives.illChildren++;
      }
    }
    t.people.removeWhere(dead.contains);
    if (t.people.isNotEmpty &&
        !t.onRoute &&
        t.welfare >= plenty &&
        drinkOf(w).steps[t.camp] <= t.campSteps) {
      final women = t.people.where((p) => p.female && !p.child).length;
      _bear(t, (women * bornShareOf(housed) + r.next()).floor(), m);
    }
    t.newYear();
  }

  /// [count] children are born to [t], at its camp on [m]; while the tribe
  /// walks to a new camp ([Tribe.moving]), in the cell of a grown woman on the
  /// way there, not on a raft, the first, the next and so on, and they walk on
  /// with her, carrying half the food she carries ([Person.pack]). A child
  /// takes no name of the living, nor of one the news the living carry home was
  /// first seen by ([Known.by]): the bearer tells the news of one dead since as
  /// their own, and a child of the dead one's name would pass for them alive.
  void _bear(Tribe t, int count, PeopleMap m) {
    final r = random;
    double between(double a, double b) => a + r.next() * (b - a);
    final names = {
      for (final p in t.people) ...[p.name, for (final k in p.news) ?k.by],
    };
    final mothers = [
      if (t.moving)
        for (final p in t.people)
          // One on a raft bears no child on its water.
          if (p.female &&
              !p.child &&
              p.task == Task.move &&
              !m.afloat[p.y.floor() * m.size + p.x.floor()])
            p,
    ];
    for (var k = 0; k < count; k++) {
      final female = r.next() < 0.5;
      final life = between(_lifeFrom, _lifeTo);
      final name = personName(r, female: female, taken: names);
      names.add(name);
      final mother = mothers.isEmpty ? null : mothers[k % mothers.length];
      final at = mother == null
          ? t.camp
          : mother.y.floor() * m.size + mother.x.floor();
      final child = Person(
        id: nextId++,
        name: name,
        female: female,
        age: 0,
        life: life,
        x: at % m.size + between(0.2, 0.8),
        y: at ~/ m.size + between(0.2, 0.8),
        dir: r.nextInt(4),
      );
      if (mother != null) {
        // A walker eats only what they carry: the mother shares hers.
        child
          ..pack = mother.pack / 2
          ..goTo(t.camp, m.size, Task.move, r);
        mother.pack -= child.pack;
      }
      t.people.add(child);
      lives.born++;
    }
  }

  /// The people go on on [land], the land the volcano changed, and its
  /// nature [nature], read anew ([Nature.reland]) from the nature of the
  /// map [was], in a preset whose low land is [presetCold] cold
  /// ([Preset.cold]): the tribe, its camp and what it knows, the fog and
  /// the food of the land are kept. What hunters fear by piece of land
  /// ([wary]) goes to the piece the same land is in now; a piece with none
  /// of its land left is forgotten. One standing where people cannot
  /// stand any more steps to the nearest cell they can, within two, of the
  /// piece of land of their own tribe's camp if any such is that near, and
  /// looks round there ([_look] sees no new cell of one who did not walk),
  /// or is lost. A camp whose water is gone, or in lava, moves on the next
  /// step ([_moveOn]). The death of a tribe goes to the chronicle.
  List<NatureNote> reland(
    WorldLand land,
    Nature nature,
    NatureMap was, {
    required double presetCold,
  }) {
    if (wary.isNotEmpty) {
      final onto = Nature.piecesOnto(was, nature.map, 0);
      for (final s in [...wary.keys]) {
        final now = {for (final c in wary[s]!) ?onto[c]};
        if (now.isEmpty) {
          wary.remove(s);
        } else {
          wary[s] = now;
        }
      }
    }
    _senseMap = nature.map;
    final m = _readMap(land, nature.map, presetCold);
    final notes = <NatureNote>[];
    if (tribes.isEmpty) return notes;
    _drinkWritten = null;
    _drink = _readDrink(_drinkMap = m, nature.forest);
    for (final t in tribes) {
      _standOn(land, m, t);
    }
    _ifGone(notes);
    return notes;
  }

  /// The people of [t] go on on [land], read as [m] ([reland]): each
  /// standing where people cannot stand steps near, or is lost.
  void _standOn(WorldLand land, PeopleMap m, Tribe t) {
    final size = m.size;
    final lost = <Person>{};
    final home = m.walk[t.camp] ? m.pieces.id[t.camp] : -1;
    for (final p in t.people) {
      final x = p.x.floor(), y = p.y.floor();
      if (m.walk[y * size + x]) continue;
      var to = home < 0 ? -1 : _standNear(m, x, y, piece: home);
      if (to < 0) to = _standNear(m, x, y);
      if (to < 0) {
        lost.add(p);
        continue;
      }
      p
        ..x = to % size + 0.5
        ..y = to ~/ size + 0.5
        ..px = p.x
        ..py = p.y
        ..tx = p.x
        ..ty = p.y;
      if (fog case final f?) _seen.addAll(f.look(land, p.x, p.y));
    }
    lives.lost += lost.length;
    t.people.removeWhere(lost.contains);
  }

  /// The cell of [m] people stand on nearest ([x], [y]), within two along
  /// each axis, on [piece] of land if one is given; the first of equals; -1
  /// where none is.
  static int _standNear(PeopleMap m, int x, int y, {int? piece}) {
    final size = m.size;
    for (var d = 1; d <= 2; d++) {
      for (var j = y - d; j <= y + d; j++) {
        for (var i = x - d; i <= x + d; i++) {
          if (i < 0 || j < 0 || i >= size || j >= size) continue;
          if (math.max((i - x).abs(), (j - y).abs()) != d) continue;
          final c = j * size + i;
          if (m.walk[c] && (piece == null || m.pieces.id[c] == piece)) {
            return c;
          }
        }
      }
    }
    return -1;
  }

  /// Brings new people to [w] once a tribe died out ([canBring]); nothing
  /// otherwise, nor on land with no water people drink. They know nothing
  /// of what the people before them knew.
  List<NatureNote> bring(World w) =>
      canBring ? _come(w, ChronicleEvent.newPeopleCame) : const [];

  /// The cell people come in at from [edge], the cell on the edge of [map]
  /// nearest the water: [edge] itself where a way by stages leads from it
  /// to a place to drink in [drinks]; else the place to drink fewest ways
  /// from it, the first of equals, so that none dies of thirst on the walk
  /// in; [edge] where no way leads to one. Nothing is drawn.
  static int _comeIn(PeopleMap map, DrinkMap drinks, int edge) {
    final legs = drinks.legs(edge, leg: Thirst.legCells());
    final n = drinks.drinks.length;
    for (var i = 0; i < n; i++) {
      if (drinks.camps(i) && legs.reaches(i)) return edge;
    }
    final ways = map.waysTo(edge);
    var best = edge;
    for (var i = 0; i < n; i++) {
      if (drinks.camps(i) &&
          ways[i] < NatureMap.unreached &&
          (best == edge || ways[i] < ways[best])) {
        best = i;
      }
    }
    return best;
  }

  /// A new tribe comes to [w] at [PeopleMap.arrivalCell], told as [event];
  /// none where no cell is. Where no way by stages ([DrinkMap.legs]) leads
  /// from that cell to a place to drink ([DrinkMap.camps]), they come in
  /// at the place to drink fewest ways from it instead ([_comeIn]). Their
  /// first camp is the one [Tribe.chooseCamp] takes of the land seen to
  /// which a way by stages leads from the cell they came in at; where none
  /// is seen, the nearest such, seen or not, for people coming to a land
  /// look for water first; where none is, the cell itself. A camp farther
  /// than a leg they walk to by stages.
  List<NatureNote> _come(World w, ChronicleEvent event) {
    final map = mapOf(w);
    final edge = map.arrivalCell();
    if (edge < 0) return const [];
    final drinks = _readDrink(map, w.nature.forest);
    final cell = _comeIn(map, drinks, edge);
    final r = random;
    double between(double a, double b) => a + r.next() * (b - a);
    final count = _fewest + r.nextInt(_most - _fewest + 1);
    final children =
        _fewestChildren + r.nextInt(_mostChildren - _fewestChildren + 1);
    final grown = count - children;
    final names = <String>{};
    final x0 = (cell % map.size).toDouble(), y0 = (cell ~/ map.size).toDouble();
    final people = <Person>[];
    for (var k = 0; k < count; k++) {
      // The first two grown are a woman and a man, so both come.
      final female = k == 0 || (k != 1 && r.next() < 0.5);
      final age = k < grown
          ? between(_grownFrom, _grownTo)
          : between(_childFrom, Person.childUntil);
      final life = between(_lifeFrom, _lifeTo);
      final name = personName(r, female: female, taken: names);
      names.add(name);
      people.add(
        Person(
          id: nextId++,
          name: name,
          female: female,
          age: age,
          life: life,
          // Inside the cell they come in at, not on its border.
          x: x0 + between(0.2, 0.8),
          y: y0 + between(0.2, 0.8),
          dir: r.nextInt(4),
          axis: StepAxis.x,
        ),
      );
    }
    final t = Tribe(
      people: people,
      camp: cell,
      arrivedYear: w.year!,
      arrivedCount: count,
      id: nextTribe,
      name: nextName(),
    );
    nextTribe++;
    final f = fog ??= Fog.covered(map.size * map.size);
    // The world's food and poison are drawn when the first come, after
    // the people themselves.
    if (_food == null && _foodWritten == null) {
      _food = FoodStock.start(map, w.nature, r);
    }
    tribes.add(t);
    _drinkWritten = null;
    _drink = drinks;
    _drinkMap = map;
    _look(w, t);
    final legs = drinks.legs(cell, leg: Thirst.legCells());
    final camp =
        t.chooseCamp(
          map,
          seen: f.isSeen,
          drinkSteps: drinks.steps,
          ok: legs.reaches,
        ) ??
        t.chooseCamp(map, drinkSteps: drinks.steps, ok: legs.reaches) ??
        cell;
    final route = legs.route(camp);
    if (route.length > 1) {
      t.route.addAll(route.skip(1));
      _walkTo(w, t, map, route.first);
    } else {
      t
        ..camp = camp
        ..moveRest = _settle;
    }
    comings++;
    return [
      PeopleNote(event, {'count': '$count'}),
    ];
  }

  Map<String, Object?> toJson() => {
    'random': random.state,
    'comings': comings,
    'nextId': nextId,
    'nextTribe': nextTribe,
    if (!sent.isEmpty) 'sent': sent.toJson(),
    if (fog case final f?) 'fog': f.toJson(),
    'food': ?(_food?.toJson() ?? _foodWritten),
    if (tribes.isNotEmpty) 'drink': ?(_drink?.toJson() ?? _drinkWritten),
    if (tribes.isNotEmpty) 'tribes': [for (final t in tribes) t.toJson()],
    if (dwellings.isNotEmpty)
      'dwellings': [for (final d in dwellings) d.toJson()],
    if (settlements.isNotEmpty)
      'settlements': [for (final s in settlements) s.toJson()],
    if (wells.isNotEmpty) 'wells': [for (final p in wells) p.toJson()],
    if (quarries.isNotEmpty) 'quarries': [for (final q in quarries) q.toJson()],
    if (crossings.isNotEmpty)
      'crossings': [for (final c in crossings) c.toJson()],
    if (worked.isNotEmpty) 'worked': [...worked],
    if (gone.isNotEmpty) 'gone': [...gone]..sort(),
    if (_looked) 'looked': true,
    if (wary.isNotEmpty)
      'wary': {
        for (final s in Species.values)
          if (wary[s] case final pieces? when pieces.isNotEmpty)
            s.name: [...pieces]..sort(),
      },
  };
}
