import 'dart:math' as math;
import 'dart:typed_data';

import '../nature/nature.dart';
import '../nature/nature_map.dart';
import '../nature/species.dart';
import '../world_land.dart';
import '../world_random.dart';
import 'food.dart';
import 'hunting.dart';
import 'knowledge.dart';
import 'names.dart';
import 'people_map.dart';
import 'person.dart';

/// The people living together on the land: who they are, the camp they
/// keep, when they came and what they know.
final class Tribe {
  Tribe({
    required this.people,
    required this.camp,
    required this.arrivedYear,
    required this.arrivedCount,
    this.id = 0,
    String? name,
    int? lastSplit,
    this.mustRest = 0,
    Knowledge? knowledge,
    this.moving = false,
    this.scoutRest = 0,
    this.sinceScout = 0,
    this.moveRest = 0,
    this.stoneTime = 0,
    this.gutted = 0,
    this.hides = 0,
    this.chill = 0,
    this.atCamp = 0,
    this.fireTime = 0,
    this.fireYear,
    this.taken = 0,
    this.lit = false,
    this.wellTime = 0,
    this.raftTime = 0,
    this.digAt,
    this.raftAt,
    this.goesOver = false,
    this.quarryTime = 0,
    this.stones = 0,
    this.stoneHouses = 0,
    this.stageSince = 0,
    List<int>? route,
    List<int>? lastCamps,
    Map<Species, double>? skill,
    List<({int fed, int steps})>? years,
  }) : name = name ?? tribeName(id),
       lastSplit = lastSplit ?? arrivedYear,
       knowledge = knowledge ?? Knowledge(),
       route = route ?? [],
       lastCamps = lastCamps ?? [],
       skill = skill ?? {},
       _years = years ?? [(fed: 0, steps: 0)];

  /// Reads a tribe written by [toJson]. Where [size] is given, the map's
  /// cells along a side, a camp off the map or a person standing off it
  /// throws a [FormatException]; one going off it, as a hunter after an
  /// animal a little off the map goes, goes to the cell of its edge
  /// instead. Bad input may throw any error. The skill at a kind of animal
  /// not known now is let go, the rest kept, and so is a camp left off
  /// the map ([lastCamps]). A stage of the [route] off the map throws, as
  /// the camp does. A tribe written before tribes had a number, a name, a
  /// year of division and a wait of their own reads as tribe 0, named
  /// [tribeName] of its number, divided last when it came and waiting
  /// none.
  factory Tribe.fromJson(Map<String, Object?> json, {int? size}) {
    final people = [
      for (final p in json['people']! as List<Object?>)
        Person.fromJson(p! as Map<String, Object?>),
    ];
    final camp = json['camp']! as int;
    final route = [
      ...(json['route'] as List<Object?>? ?? const []).cast<int>(),
    ];
    if (size != null) {
      if (camp < 0 || camp >= size * size) {
        throw FormatException('camp: off the map', camp);
      }
      for (final c in route) {
        if (c < 0 || c >= size * size) {
          throw FormatException('route: off the map', c);
        }
      }
      bool on(double v) => v.isFinite && v >= 0 && v < size;
      double onto(double v) => v < 0 ? 0.5 : (v >= size ? size - 0.5 : v);
      for (final p in people) {
        if (!on(p.x) || !on(p.y) || !p.tx.isFinite || !p.ty.isFinite) {
          throw FormatException('person ${p.id}: off the map', '${p.x} ${p.y}');
        }
        p
          ..tx = onto(p.tx)
          ..ty = onto(p.ty);
      }
    }
    final kinds = Species.values.asNameMap();
    final fed = json['fed'] as List<Object?>? ?? const [];
    return Tribe(
      people: people,
      camp: camp,
      arrivedYear: json['arrivedYear']! as int,
      arrivedCount: json['arrivedCount']! as int,
      id: json['id'] as int? ?? 0,
      name: json['name'] as String?,
      lastSplit: json['lastSplit'] as int?,
      mustRest: (json['mustRest'] as num?)?.toDouble() ?? 0,
      knowledge: Knowledge.fromJson(json['knowledge']! as Map<String, Object?>),
      moving: json['moving'] as bool? ?? false,
      scoutRest: (json['scoutRest'] as num?)?.toDouble() ?? 0,
      sinceScout: (json['sinceScout'] as num?)?.toDouble() ?? 0,
      moveRest: (json['moveRest'] as num?)?.toDouble() ?? 0,
      stoneTime: (json['stoneTime'] as num?)?.toDouble() ?? 0,
      gutted: (json['gutted'] as num?)?.toInt() ?? 0,
      hides: (json['hides'] as num?)?.toInt() ?? 0,
      chill: (json['chill'] as num?)?.toDouble() ?? 0,
      atCamp: (json['atCamp'] as num?)?.toDouble() ?? 0,
      fireTime: (json['fireTime'] as num?)?.toDouble() ?? 0,
      fireYear: json['fireYear'] as int?,
      taken: (json['taken'] as num?)?.toInt() ?? 0,
      lit: json['lit'] as bool? ?? false,
      wellTime: (json['wellTime'] as num?)?.toDouble() ?? 0,
      raftTime: (json['raftTime'] as num?)?.toDouble() ?? 0,
      digAt: switch (json['digAt']) {
        final int c when c >= 0 && (size == null || c < size * size) => c,
        _ => null,
      },
      raftAt: switch (json['raftAt']) {
        final int c when c >= 0 && (size == null || c < size * size) => c,
        _ => null,
      },
      goesOver: json['goesOver'] as bool? ?? false,
      quarryTime: (json['quarryTime'] as num?)?.toDouble() ?? 0,
      stones: (json['stones'] as num?)?.toInt() ?? 0,
      stoneHouses: (json['stoneHouses'] as num?)?.toInt() ?? 0,
      stageSince: (json['stageSince'] as num?)?.toDouble() ?? 0,
      route: route,
      lastCamps: [
        for (final c
            in (json['lastCamps'] as List<Object?>? ?? const []).cast<int>())
          if (c >= 0 && (size == null || c < size * size)) c,
      ],
      skill: {
        for (final MapEntry(:key, :value)
            in (json['skill'] as Map<String, Object?>? ?? const {}).entries)
          ?kinds[key]: (value! as num).toDouble(),
      },
      years: fed.length < 2
          ? null
          : [
              for (
                var k = 0;
                k + 1 < fed.length && k < 2 * _welfareYears;
                k += 2
              )
                (fed: fed[k]! as int, steps: fed[k + 1]! as int),
            ],
    );
  }

  /// The number of the tribe: tribes are numbered as they come or part
  /// from another, over the whole life of the world (`People.nextTribe`).
  final int id;

  /// The name of the tribe, as the chronicle tells it: [tribeName] of its
  /// [id] by default.
  final String name;

  /// The year of the world the tribe last divided in, or came in, if it
  /// never did.
  int lastSplit;

  /// The seconds a tribe that must move and found no camp to move to
  /// waits yet before it looks again (`People._mustAgain`); written while
  /// there are any.
  double mustRest;

  /// The living, in the order of [Person.id].
  final List<Person> people;

  /// The cell of the camp, by fresh water.
  int camp;

  /// The year of the world they came in.
  final int arrivedYear;

  /// How many came.
  final int arrivedCount;

  /// What the tribe knows; nothing when it comes.
  final Knowledge knowledge;

  /// Whether they are walking to a new camp ([moveCamp]); it ends when
  /// all have come.
  bool moving;

  /// Seconds before the tribe looks again for land to scout, after it
  /// found none left near enough.
  double scoutRest;

  /// Seconds since a scout last went out. Past [curiousAfter] the tribe
  /// sends one to look at the land beyond what it has seen, need or not:
  /// people are curious.
  double sinceScout;

  /// Seconds without a scout out after which the tribe sends one to look:
  /// two years.
  static const curiousAfter = 2 * Nature.secondsPerYear;

  /// Seconds before the tribe looks again for a new camp, after it found
  /// none it would move to.
  double moveRest;

  /// The stages ahead on a move by stages, the last one its goal: places
  /// to drink no more than a leg apart (`Thirst.legCells`). The camp is
  /// the stage the tribe walks to or stands at. Empty when the camp is the
  /// goal, as on a move of one leg.
  final List<int> route;

  /// Whether the tribe is on a move by stages, with stages ahead.
  bool get onRoute => route.isNotEmpty;

  /// The seconds the tribe has stood at the stage it came to on its
  /// [route]: it goes on once each has food for the next leg and it stood
  /// a while, or it stood long.
  double stageSince;

  /// The camps the tribe left, the latest last, no more than [campsKept]:
  /// a move back to one of them is no news ([leftCamp]). None when it
  /// comes, and in a tribe written before they were kept.
  final List<int> lastCamps;

  /// How many of the camps the tribe left [lastCamps] keeps.
  static const campsKept = 8;

  /// Keeps [cell], the camp the tribe leaves, in [lastCamps], letting go
  /// the one left longest ago past [campsKept].
  void leftCamp(int cell) {
    lastCamps.add(cell);
    if (lastCamps.length > campsKept) lastCamps.removeAt(0);
  }

  /// The seconds the grown of the tribe lived by stone, each second
  /// weighed by the stone to hand where they stood
  /// ([PeopleMap.stoneAt]): once it comes to `People.stoneNeed` the tribe
  /// knows stone ([knowsStone]), and it is counted no more. Nothing when
  /// it comes, and in a tribe written before it was counted.
  double stoneTime;

  /// Whether the tribe knaps stone ([Knowing.stone]).
  bool get knowsStone => knowledge.knows(Knowing.stone);

  /// How many big beasts the party took while the tribe knapped stone
  /// ([knowsStone]) and made no vessels yet: once it comes to
  /// `People.vesselNeed` the tribe knows vessels ([knowsVessels]), and
  /// it is counted no more. Nothing before stone, and in a tribe written
  /// before it was counted.
  int gutted;

  /// Whether the tribe makes vessels of stomachs and bladders
  /// ([Knowing.vessels]).
  bool get knowsVessels => knowledge.knows(Knowing.vessels);

  /// The hides of the big beasts the party took since the tribe came,
  /// less those that went on dwellings. Nothing in a tribe written before
  /// they were kept, and in one that split off.
  int hides;

  /// The cold the tribe lived in: each second with a grown one among it,
  /// at its camp or on the way to it, weighed by the cold of the camp's
  /// cell ([PeopleMap.cold]), at least `People.coldFloor`. Once it comes
  /// to `People.shelterNeed`, with hides enough, the tribe knows dwellings
  /// ([knowsShelter]), and it is counted no more. Nothing in a tribe written before it was counted,
  /// and in one that split off.
  double chill;

  /// The seconds the tribe stood at its camp since it last moved: not
  /// walking to it and not on a move by stages.
  double atCamp;

  /// The need of fire the tribe lived in: each second at its camp with
  /// fuel by it and a grown one among it, weighed by the cold of the
  /// camp's cell ([PeopleMap.cold]) and `People.fireWarm` more, and half
  /// of `People.fireNeed` for each year it saw a wildfire. Once it comes
  /// to `People.fireNeed`, with stone, the tribe makes fire ([knowsFire]),
  /// and it is counted no more. Nothing in a tribe written before it was
  /// counted, and in one that split off.
  double fireTime;

  /// The year of the world the tribe last saw a wildfire or glowing lava
  /// before it made fire, which counts once a year ([fireTime]); null if
  /// it never did. None in one that split off.
  int? fireYear;

  /// How many big beasts the party took since the tribe came: their bones
  /// and fat burn where no wood stands (`People.fireBones`). None are
  /// spent. Nothing in a tribe written before they were counted, and in
  /// one that split off.
  int taken;

  /// Whether the tribe's hearth burns: it makes fire ([knowsFire]) and
  /// stands at its camp, not walking to it nor on a move by stages, with
  /// fuel by it (`People.fuelAt`). Set by the people's step; out as the
  /// camp moves ([moveCamp]).
  bool lit;

  /// Whether the tribe makes fire ([Knowing.fire]).
  bool get knowsFire => knowledge.knows(Knowing.fire);

  /// The need of wells the tribe lived in: each second each grown one
  /// stood farther than `People.wellDry` steps from a drink while the
  /// tribe was not on its way. Once it comes to `People.wellNeed`, with
  /// stone, the tribe digs wells ([knowsWell]), and it starts again from
  /// none in the year wells are known, learnt or told. Nothing in a tribe
  /// written before it was counted, and in one that split off.
  double wellTime;

  /// Whether the tribe digs wells ([Knowing.well]).
  bool get knowsWell => knowledge.knows(Knowing.well);

  /// The need of rafts the tribe lived in: each second each grown one
  /// stood on a shore with wood by it (`People.woodBy`) facing seen land of
  /// another piece across a strait (`PeopleMap.shores`) while the tribe was
  /// not on its way. Once it comes to `People.raftNeed`, with stone, the
  /// tribe takes up its first raft and the need starts again from none; it
  /// knows rafts ([knowsRaft]) once that raft is ready, and it starts again
  /// from none in the year rafts are told; once known, the need keeps
  /// accruing up to `People.raftAgain`, and then a site is chosen. Nothing
  /// in a tribe written before it was counted, and in one that split off.
  double raftTime;

  /// Whether the tribe ties rafts ([Knowing.raft]).
  bool get knowsRaft => knowledge.knows(Knowing.raft);

  /// The cell of the pit the tribe digs for a well (`People.wells`); null
  /// while it digs none. None in a tribe that split off.
  int? digAt;

  /// The near landing of the crossing the tribe ties (`People.crossings`);
  /// null while it ties none. None in a tribe that split off, but a branch
  /// sent to tie a raft (`People._raftBranch`).
  int? raftAt;

  /// Whether the tribe goes over the strait once the raft it ties
  /// ([raftAt]) is ready: a branch sent to a landing to tie a raft toward
  /// an empty island (`People._raftBranch`). False once it lets the site
  /// go or the raft is ready; false in a tribe written before it was kept.
  bool goesOver;

  /// The need of a quarry the tribe lived in: the seconds it stood at its
  /// camp, not on its way, with a roof of its own whole there and rock to
  /// break near. Once it comes to `People.quarryNeed`, with stone and
  /// dwellings, the tribe quarries ([knowsQuarry]); none is counted from
  /// the year it is known, learnt or told. Nothing in a tribe written
  /// before it was counted, and in one that split off.
  double quarryTime;

  /// The loads of stone the tribe broke at a quarry and carried to its
  /// camp, not yet built into a house. Nothing in a tribe written before
  /// they were kept, and in one that split off.
  int stones;

  /// The houses of stone the tribe built. Nothing in a tribe written
  /// before they were counted, and in one that split off.
  int stoneHouses;

  /// Whether the tribe quarries stone ([Knowing.quarry]).
  bool get knowsQuarry => knowledge.knows(Knowing.quarry);

  /// Whether the tribe builds dwellings ([Knowing.shelter]).
  bool get knowsShelter => knowledge.knows(Knowing.shelter);

  /// Whether the tribe fences its settlements ([Knowing.fence]).
  bool get knowsFence => knowledge.knows(Knowing.fence);

  /// How many years [welfare] looks back over, this one among them.
  static const _welfareYears = 3;

  /// The fed steps and all the steps of each of the last years, this one
  /// first: [countStep] counts this one, [newYear] begins the next.
  final List<({int fed, int steps})> _years;

  /// The share of the steps of the last three years, this one among them,
  /// on which the tribe was fed ([countStep]): none of it went starving.
  /// 1 before any is counted.
  double get welfare {
    var fed = 0, steps = 0;
    for (final y in _years) {
      fed += y.fed;
      steps += y.steps;
    }
    return steps == 0 ? 1 : fed / steps;
  }

  /// Counts a step of this year, one on which the tribe was [fed] or not.
  void countStep({required bool fed}) {
    final y = _years.first;
    _years[0] = (fed: y.fed + (fed ? 1 : 0), steps: y.steps + 1);
  }

  /// A new year begins for [welfare]: the oldest of the three is let go.
  void newYear() {
    _years.insert(0, (fed: 0, steps: 0));
    if (_years.length > _welfareYears) _years.removeLast();
  }

  /// How well the tribe hunts each kind of animal, beyond [skillAt]'s 1 of
  /// a kind never hunted: it grows with each animal of the kind it took.
  final Map<Species, double> skill;

  /// How well the tribe hunts [s]: 1 until it took one.
  double skillAt(Species s) => skill[s] ?? 1;

  /// How much each grown person of the tribe counts against the danger of
  /// [s], in a hunt of it and in keeping off it: its skill ([skillAt]),
  /// times [Hunting.stoneStrength] where the tribe knaps stone.
  double strengthAt(Species s) =>
      skillAt(s) * (knowsStone ? Hunting.stoneStrength : 1);

  /// How far round a cell, along each axis, [foodAround] counts.
  static const foodRound = 3;

  /// The food on the land within [foodRound] cells of [cell] along each
  /// axis, on its piece of [m] and [seen] where given, in seconds of being
  /// fed ([Food.worth]): what the tribe may eat of [food] there, the sorts
  /// it knows for poison left out.
  ///
  /// Where [memo] is given, a list of the map's cells all NaN at first,
  /// the food of each cell is kept there once counted, for the next call
  /// with the same land, food and [seen]: many cells round one another are
  /// asked of when a camp is chosen.
  ///
  /// Where [enough] is given, the count stops once it comes to that much,
  /// and that or more is returned: all that is asked is whether there is
  /// so much.
  double foodAround(
    int cell,
    PeopleMap m,
    FoodStock food, {
    bool Function(int cell)? seen,
    Float64List? memo,
    double enough = double.infinity,
  }) {
    final size = m.size;
    final cx = cell % size, cy = cell ~/ size;
    final piece = m.pieces.id[cell];
    final poison = knownPoison();
    var sum = 0.0;
    for (
      var y = math.max(0, cy - foodRound);
      y <= math.min(size - 1, cy + foodRound);
      y++
    ) {
      for (
        var x = math.max(0, cx - foodRound);
        x <= math.min(size - 1, cx + foodRound);
        x++
      ) {
        final i = y * size + x;
        if (!m.walk[i] || m.pieces.id[i] != piece) continue;
        if (memo != null && !memo[i].isNaN) {
          sum += memo[i];
          continue;
        }
        final here = seen == null || seen(i) ? _foodOn(i, food, poison) : 0.0;
        memo?[i] = here;
        sum += here;
        if (sum >= enough) return sum;
      }
    }
    return sum;
  }

  /// The food on the land no more than [steps] steps of the way from
  /// [cell] ([PeopleMap.waysTo]), [seen] where given, counted as
  /// [foodAround] counts it: the land a tribe walks to for food, not a
  /// square round it. Where [enough] is given, the count stops once it
  /// comes to that much.
  double foodWithin(
    int cell,
    PeopleMap m,
    FoodStock food, {
    required int steps,
    bool Function(int cell)? seen,
    double enough = double.infinity,
  }) {
    final size = m.size;
    final cx = cell % size, cy = cell ~/ size;
    final ways = m.waysTo(cell);
    final poison = knownPoison();
    var sum = 0.0;
    for (
      var y = math.max(0, cy - steps);
      y <= math.min(size - 1, cy + steps);
      y++
    ) {
      for (
        var x = math.max(0, cx - steps);
        x <= math.min(size - 1, cx + steps);
        x++
      ) {
        final i = y * size + x;
        if (!m.walk[i] || ways[i] > steps) continue;
        if (seen != null && !seen(i)) continue;
        sum += _foodOn(i, food, poison);
        if (sum >= enough) return sum;
      }
    }
    return sum;
  }

  /// The food on cell [i] the tribe may eat, in seconds of being fed: of
  /// [food], the sorts in [poison] left out.
  static double _foodOn(int i, FoodStock food, Map<Food, Set<int>> poison) {
    var here = 0.0;
    for (final f in Food.values) {
      if (!f.stocked) continue;
      if (poison[f] case final sorts?
          when sorts.isNotEmpty && sorts.contains(food.sortOf(f, i))) {
        continue;
      }
      here += food.of(f, i) * f.worth;
    }
    return here;
  }

  /// The sorts the tribe knows for poison, of each food that has sorts:
  /// read anew when it learnt something.
  Map<Food, Set<int>> knownPoison() {
    final known = knowledge.entries.length;
    if (_poison case final p? when _poisonAt == known) return p;
    _poisonAt = known;
    return _poison = {
      for (final f in Food.values)
        if (f.poisonable)
          f: {
            for (final k in knowledge.entries)
              if (k.what == Knowing.poisonous && k.food == f) k.sort!,
          },
    };
  }

  Map<Food, Set<int>>? _poison;
  var _poisonAt = -1;

  /// How many steps from drinking water a camp may stand, for a tribe
  /// that carries water there in vessels ([campSteps]).
  static const campWater = 3;

  /// How many steps from the place people drink this tribe's camp may
  /// stand: [campWater] with vessels ([knowsVessels]) to carry water in;
  /// none without, so the camp stands where people drink.
  int get campSteps => knowsVessels ? campWater : 0;

  /// Whether people drink at the camp, [drinks] telling the cells they
  /// drink on: with vessels water is carried there; without, only where
  /// the camp stands on such a cell.
  bool drinksAtCamp(List<bool> drinks) => knowsVessels || drinks[camp];

  /// Weighs a step from the water against a step from the current place
  /// when a camp is chosen: the bank is worth two steps' walk.
  static const _waterWeight = 2;

  /// The cell for a camp: land of [PeopleMap.walk] that is not water, at
  /// most [campSteps] steps from the place people drink, on the piece of
  /// [from] (the camp by default), and [seen] where given; no fewer than
  /// [away] and no more than [far] steps from [from]; and that [ok] takes,
  /// where given. The least of the steps from [from] plus twice the steps
  /// from the water beyond the bank; the first of equals. Null where there
  /// is none.
  ///
  /// The steps from the water are [drinkSteps] where given, the steps to
  /// any place people drink. By default they are [PeopleMap.drinkSteps]
  /// less one: the steps to the bank, where people drink as on the water.
  ///
  /// [ok] is asked only of the cells the rest takes, the cheapest first,
  /// until it takes one: it may be dear.
  ///
  /// [pull], where given, counts a cell so many steps nearer, as a home
  /// of the tribe's (`People.homePull`), at least none; it asks nothing
  /// less of the cell.
  int? chooseCamp(
    PeopleMap m, {
    bool Function(int cell)? seen,
    int? from,
    int away = 0,
    int far = NatureMap.unreached - 1,
    bool Function(int cell)? ok,
    List<int>? drinkSteps,
    int Function(int cell)? pull,
  }) {
    final drink = drinkSteps, toWater = m.drinkSteps, most = campSteps;
    final ways = m.waysTo(from ?? camp);
    // The cells and their costs: the steps from [from] plus twice the
    // steps from the place people drink.
    final cells = <int>[], costs = <int>[];
    var dearest = 0;
    for (var i = 0; i < ways.length; i++) {
      if (!m.walk[i] || ways[i] >= NatureMap.unreached) continue;
      if (ways[i] < away || ways[i] > far) continue;
      final water = m.land.water[i];
      if (water != Water.none && water != Water.marsh) continue;
      final d = drink != null ? drink[i] : math.max(0, toWater[i] - 1);
      if (d > most || (seen != null && !seen(i))) continue;
      final cost = math.max(
        0,
        ways[i] + _waterWeight * d - (pull == null ? 0 : pull(i)),
      );
      cells.add(i);
      costs.add(cost);
      if (cost > dearest) dearest = cost;
    }
    // By cost, then by cell: the cells come by cell, and a counting sort
    // keeps that order among equals.
    final starts = Int32List(dearest + 2);
    for (final c in costs) {
      starts[c + 1]++;
    }
    for (var c = 1; c < starts.length; c++) {
      starts[c] += starts[c - 1];
    }
    final order = Int32List(cells.length);
    for (var k = 0; k < cells.length; k++) {
      order[starts[costs[k]]++] = cells[k];
    }
    for (final i in order) {
      if (ok == null || ok(i)) return i;
    }
    return null;
  }

  /// Sets the whole tribe walking to a new camp at [cell], but those
  /// [keep] keeps at what they are at. The water anyone turned to on the
  /// way to the camp before ([Person.lastWater]) is forgotten.
  void moveCamp(
    int cell,
    int size,
    WorldRandom r, {
    bool Function(Person p)? keep,
  }) {
    camp = cell;
    moving = true;
    atCamp = 0;
    lit = false;
    for (final p in people) {
      p.lastWater = -1;
      if (keep != null && keep(p)) continue;
      p
        ..rest = 0
        ..prey = null
        ..goTo(cell, size, Task.move, r);
    }
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'lastSplit': lastSplit,
    if (mustRest > 0) 'mustRest': mustRest,
    'people': [for (final p in people) p.toJson()],
    'camp': camp,
    'arrivedYear': arrivedYear,
    'arrivedCount': arrivedCount,
    'knowledge': knowledge.toJson(),
    'moving': moving,
    if (scoutRest > 0) 'scoutRest': scoutRest,
    if (sinceScout > 0) 'sinceScout': sinceScout,
    if (moveRest > 0) 'moveRest': moveRest,
    if (stoneTime > 0) 'stoneTime': stoneTime,
    if (gutted > 0) 'gutted': gutted,
    if (hides > 0) 'hides': hides,
    if (chill > 0) 'chill': chill,
    if (atCamp > 0) 'atCamp': atCamp,
    if (fireTime > 0) 'fireTime': fireTime,
    'fireYear': ?fireYear,
    if (taken > 0) 'taken': taken,
    if (lit) 'lit': lit,
    if (wellTime > 0) 'wellTime': wellTime,
    if (raftTime > 0) 'raftTime': raftTime,
    'digAt': ?digAt,
    'raftAt': ?raftAt,
    if (goesOver) 'goesOver': goesOver,
    if (quarryTime > 0) 'quarryTime': quarryTime,
    if (stones > 0) 'stones': stones,
    if (stoneHouses > 0) 'stoneHouses': stoneHouses,
    if (lastCamps.isNotEmpty) 'lastCamps': [...lastCamps],
    if (route.isNotEmpty) 'route': [...route],
    if (stageSince > 0) 'stageSince': stageSince,
    'fed': [
      for (final y in _years) ...[y.fed, y.steps],
    ],
    if (skill.isNotEmpty)
      'skill': {for (final s in Species.values) s.name: ?skill[s]},
  };
}
