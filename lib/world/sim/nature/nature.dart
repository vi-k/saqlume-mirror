import 'dart:convert';
import 'dart:math' as math;

import '../chronicle.dart';
import '../start_conditions.dart';
import '../world_land.dart';
import '../world_random.dart';
import 'fire.dart';
import 'forest.dart';
import 'moves.dart';
import 'nature_map.dart';
import 'nature_tally.dart';
import 'pasture.dart';
import 'species.dart';
import 'volcano.dart';
import 'wildlife.dart';

/// A milestone of nature for the chronicle: the world writes it as a
/// [ChronicleEntry] of [event] with [args] on the tick it came.
abstract interface class NatureNote {
  ChronicleEvent get event;
  Map<String, String> get args;
}

/// What nature senses of the people living on its land: a hunter that
/// learnt to fear them keeps off them as it roams ([Wildlife.sense]).
abstract interface class PeopleSense {
  /// How uneasy an animal of kind [s] is at ([x], [y]) for the people near
  /// it: 0 where it does not fear them or none are near, more the nearer
  /// and the more of them; weighed against what draws it to a cell, as a
  /// grazer weighs its fear of hunters.
  double unease(Species s, double x, double y);
}

/// The first animals came ([Nature.arrive]).
final class ArrivalNote implements NatureNote {
  const ArrivalNote();

  @override
  ChronicleEvent get event => ChronicleEvent.animalsCame;

  @override
  Map<String, String> get args => const {};
}

/// A grove of the start forest is lost for good ([Forest.year]).
final class GroveNote implements NatureNote {
  const GroveNote({required this.wet});

  /// Whether the grove stood by the water ([Grove.wet]).
  final bool wet;

  @override
  ChronicleEvent get event => ChronicleEvent.groveLost;

  @override
  Map<String, String> get args => {'wet': wet ? 'yes' : 'no'};
}

/// A count of a year for the chronicle ([Nature.year]): [event] with
/// [args].
final class YearNote implements NatureNote {
  const YearNote(this.event, this.args);

  @override
  final ChronicleEvent event;

  @override
  final Map<String, String> args;

  @override
  String toString() => 'YearNote(${event.name}, $args)';
}

/// The nature of a world: its land as nature sees it, the forest, the
/// pasture and the animals, stepping together, with the fire and the
/// volcano.
///
/// Time goes in steps of [stepSeconds], [stepsPerYear] to a year, each
/// [ticksPerStep] of the world's ticks; at the end of each year comes
/// [year]. Everything the steps and the years read lies in [toJson], so
/// nature read back goes on tick for tick as the one that was written;
/// only the quiet [tally] starts anew, all but its year's counts.
final class Nature {
  Nature._(
    this.map,
    this.forest,
    this.pasture,
    this.wildlife,
    this.tally,
    this.fire,
    this.volcano,
    this._arrived,
  );

  /// The nature of the start on [land], grown by the conditions [c]: the
  /// map, two centuries of the start forest and its pasture, drawn from
  /// [random]; no animals yet. Its volcano is [volcano] where given: one
  /// that remembers what lava did to [land] ([Volcano.remembered]).
  factory Nature.start(
    WorldLand land,
    StartConditions c,
    WorldRandom random, {
    Volcano? volcano,
  }) {
    final map = NatureMap(land);
    final forest = Forest.start(land, c, map, random);
    final pasture = Pasture.start(land, c, map, forest);
    final tally = NatureTally();
    return Nature._(
      map,
      forest,
      pasture,
      Wildlife(map, pasture, forest, c, tally),
      tally,
      Fire(),
      volcano ?? Volcano.start(land, c),
      false,
    );
  }

  /// Reads the nature written by [toJson] for the [land] grown by the
  /// conditions [c]. Bad input may throw any error.
  factory Nature.fromJson(
    Map<String, Object?> json,
    WorldLand land,
    StartConditions c,
  ) => Nature._read(json, land, c, NatureTally());

  /// [Nature.fromJson] adding to [tally], whose year's counts it reads.
  factory Nature._read(
    Map<String, Object?> json,
    WorldLand land,
    StartConditions c,
    NatureTally tally,
  ) {
    Map<String, Object?> part(String key) => json[key]! as Map<String, Object?>;
    final map = NatureMap(land);
    final forest = Forest.fromJson(part('forest'), land, c, map);
    final pasture = Pasture.fromJson(part('pasture'), land, c, map, forest);
    // A world written before the year's counts were starts its year anew.
    if (json['year'] case final Map<String, Object?> year) {
      tally.thisYear.read(year);
    }
    return Nature._(
      map,
      forest,
      pasture,
      Wildlife.fromJson(part('wildlife'), map, pasture, forest, c, tally),
      tally,
      Fire.fromJson(part('fire')),
      // A world written before the volcano: it sleeps cold.
      Volcano.fromJson(
        json['volcano'] as Map<String, Object?>? ?? const {},
        land,
        c,
      ),
      json['arrived']! as bool,
    );
  }

  /// World ticks to one step of nature.
  static const ticksPerStep = 25;

  /// Steps of nature to a year: `World.ticksPerYear` over [ticksPerStep].
  static const stepsPerYear = 80;

  /// Seconds of the sketch to a year: the unit of the animals' time.
  static const secondsPerYear = 17.0;

  /// Seconds of the sketch in one step.
  static const stepSeconds = secondsPerYear / stepsPerYear;

  final NatureMap map;
  final Forest forest;
  final Pasture pasture;
  final Wildlife wildlife;

  /// The quiet counters of everything above.
  final NatureTally tally;

  /// The fire, lit by lightning at the end of a year ([year]), by
  /// [strike] or by the volcano's lava.
  final Fire fire;

  /// The volcano, read off the land. Only on a preset that always has
  /// fire does it ever wake ([year]); elsewhere it sleeps cold for good.
  final Volcano volcano;

  bool _arrived;

  /// Whether the first animals have come ([arrive]).
  bool get arrived => _arrived;

  int _peopleActs = 0;

  /// How many times people changed the land, by [takeLand], [fenceWater]
  /// or [giveBack], since this nature was made or read. An act that took,
  /// fenced or gave back no cell changed nothing and is not counted.
  int get peopleActs => _peopleActs;

  /// This nature on [land], a new land of the same world: written
  /// ([toJson]) and read back on [land] at once, as a world read from disk
  /// is ([Nature.fromJson]), so that everything read off the land is read
  /// off the new one, the ways to water ([Pasture.findDrink]) among it. It
  /// adds to the same [tally]; its [peopleActs] start anew from none, the
  /// world keeping the count ([World.revision]). Then the ground
  /// ([Pasture.update]) is read off [land], so that a world written right
  /// after is already of [land]. What the animals know by piece of land
  /// ([Wildlife.capBy], [Gone.pieces]) goes to the piece of [land] the
  /// same land is in, through the first cell of the old piece still on
  /// it; of two pieces made one, a kind living on either lives on it, and
  /// is due on it the sooner; a piece with none of its land left is
  /// forgotten. What the land feeds is not counted anew: the year counts
  /// it before it reads it ([Wildlife.capacities]). Draws nothing from any
  /// random. This nature is left as it was.
  Nature reland(WorldLand land) {
    // Through the text, as on disk: nothing of this nature is shared.
    final json = jsonDecode(jsonEncode(toJson())) as Map<String, Object?>;
    final next = Nature._read(json, land, wildlife.conditions, tally);
    next.pasture.update(next.forest);
    // The pieces of land are numbered anew on the new map: what the animals
    // know by piece goes to the piece the same land is now in.
    final was = wildlife, now = next.wildlife;
    for (final s in was.kinds) {
      final onto = piecesOnto(map, next.map, s.swim);
      if (was.capBy[s] case final by?) {
        final fed = now.capBy[s] = {};
        for (final MapEntry(key: c, value: k) in by.entries) {
          if (onto[c] case final p?) fed[p] = (fed[p] ?? 0) + k;
        }
      }
      final pieces = now.gone[s]!.pieces..clear();
      for (final MapEntry(key: c, value: due) in was.gone[s]!.pieces.entries) {
        final p = onto[c];
        if (p == null) continue;
        // Where the kind lives on one of the two it lives on the one
        // they make; else it is due on it the sooner.
        pieces[p] = !pieces.containsKey(p)
            ? due
            : switch ((pieces[p], due)) {
                (final a?, final b?) => math.min(a, b),
                _ => null,
              };
      }
    }
    return next;
  }

  /// The number on [to] of each piece of land of [from], for animals that
  /// swim [swim] cells ([NatureMap.piecesFor]): the piece its first cell
  /// still on the land of [to] is in. A piece with no cell left on the
  /// land is missing.
  static Map<int, int> piecesOnto(NatureMap from, NatureMap to, int swim) {
    final old = from.piecesFor(swim), now = to.piecesFor(swim);
    final onto = <int, int>{};
    for (var i = 0; i < old.id.length; i++) {
      final c = old.id[i];
      if (c < 0 || onto.containsKey(c) || !to.land[i] || now.id[i] < 0) {
        continue;
      }
      onto[c] = now.id[i];
    }
    return onto;
  }

  /// One step, as the sketch's `step`: the fire burns on and the animals
  /// near it flee, the volcano steps ([Volcano.step]), eaten grass grows
  /// back, then the animals step; last, where the lava came to the bed of a
  /// stream, the volcano makes the land anew ([Volcano.settle]). Returns the
  /// fire's note ([FireNote]) on the step it goes out, then the volcano's.
  /// A fire the volcano's lava lit tells nothing of its own: its count goes
  /// to the eruption ([Volcano.takeFire]).
  List<NatureNote> step(WorldRandom random) {
    var note = fire.step(forest, pasture, wildlife, stepSeconds, random);
    // Before the volcano's step: there it lets go of a fire it awaits that
    // went out with no note.
    if (note != null && note.cause == FireCause.volcano && volcano.awaitsFire) {
      volcano.takeFire(note);
      note = null;
    }
    final told = volcano.step(
      forest,
      pasture,
      wildlife,
      fire,
      stepSeconds,
      random,
    );
    pasture.regrow(stepSeconds);
    stepCreatures(wildlife, stepSeconds, random);
    volcano.settle(forest, pasture, wildlife);
    return [?note, ...told];
  }

  /// Lightning strikes a grown tree now ([Fire.strike]): nothing happens
  /// while a fire is on. A debug control and the cases call it to light
  /// the fire they look at; the end of a year strikes by itself ([year]).
  void strike(WorldRandom random) => fire.strike(forest, wildlife, random);

  /// The first animals come: they drop from the air onto their places,
  /// as many as the land holds ([Wildlife.populate]), none inside the room
  /// a trunk keeps ([keepOffTrunks]). Returns the
  /// chronicle's line of it, unless the land holds none.
  List<NatureNote> arrive(WorldRandom random) {
    wildlife.populate(random);
    keepOffTrunks(wildlife);
    _arrived = true;
    return [if (wildlife.all.isNotEmpty) const ArrivalNote()];
  }

  /// People take [cells] for a field, as the sketch's `takeLand` without
  /// choosing the place: the caller gives it. Cells off the land, rock and
  /// land people already hold are left out. Trees, dead trunks, ash, lava
  /// and its glow ([Volcano.retake]) and grass on the rest are gone;
  /// nothing grows there any more, and the forest's measure leaves them
  /// out, so no other place thickens for them ([Forest.retake]), and the
  /// roots of creation's scrub, reeds and short-lived or shore trees there
  /// die; the grazers' land shrinks by them alone. Not a [field], such as
  /// the land of a settlement, kills no roots: the forest comes back when
  /// it is given back, as round fenced water ([fenceWater]).
  /// Animals still walk over the field. Returns the cells taken, in the
  /// order given.
  List<int> takeLand(List<int> cells, {bool field = true}) {
    final rock = pasture.rock;
    final got = <int>{};
    for (final i in cells) {
      if (!map.land[i] || rock[i] || forest.taken[i]) continue;
      got.add(i);
    }
    if (got.isEmpty) return const [];
    final taken = List.of(got);
    _peopleActs++;
    forest.retake(taken, field: field);
    volcano.retake(taken, wildlife, fire);
    pasture
      ..clearGrass(taken)
      ..update(forest);
    return List.unmodifiable(taken);
  }

  /// A round field by the water, as the sketch's `takeLand` chooses one
  /// for [takeLand]: its middle drawn from [random] among the cells of the
  /// largest piece of land, not rock nor people's, one to four steps from
  /// the water; the field all the cells of the map within 4.6 of the
  /// middle, row by row. Empty, drawing nothing, where no cell will do.
  List<int> fieldByWater(WorldRandom random) {
    final size = map.size, main = map.piecesFor(0);
    final rock = pasture.rock, taken = forest.taken, steps = map.waterSteps;
    final middles = [
      for (var i = 0; i < size * size; i++)
        if (map.land[i] &&
            !rock[i] &&
            !taken[i] &&
            main.id[i] == main.largest &&
            steps[i] >= 1 &&
            steps[i] <= 4)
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

  /// People fence every cell of land within [width] steps of the water,
  /// fresh or sea, that is not fenced yet, among [among] where given, else
  /// over the whole map; as the sketch's `fenceWater`, which fences two
  /// steps. No animal enters or drinks there ([Pasture.closed]); people
  /// take all of it but the rock, as [takeLand] does. The ways to water
  /// are found anew, and every animal on the fenced land steps to the
  /// nearest open cell of its own piece of land, staying put only where
  /// all of that piece is fenced ([Wildlife.stepOffClosed]). Returns the
  /// cells fenced, in the order of the map, or of [among].
  List<int> fenceWater(int width, {List<int>? among}) {
    final steps = map.waterSteps;
    return _fence([
      for (final i in among ?? Iterable.generate(steps.length))
        if (steps[i] <= width) i,
    ]);
  }

  /// People fence [cells], as the land of a settlement: those of the land
  /// not fenced yet are closed to the animals, as by [fenceWater]. Returns
  /// the cells fenced, in the order given.
  List<int> fence(List<int> cells) => _fence(cells);

  /// [fenceWater] and [fence]: [cells] of the land not fenced yet closed
  /// and taken but the rock, the ways to water found anew and the animals
  /// stepped off.
  List<int> _fence(Iterable<int> cells) {
    final rock = pasture.rock, closed = pasture.closed;
    final got = <int>[], taken = <int>[];
    for (final i in cells) {
      if (!map.land[i] || closed[i]) continue;
      closed[i] = true;
      got.add(i);
      if (!rock[i]) taken.add(i);
    }
    if (got.isEmpty) return const [];
    _peopleActs++;
    // A fence ploughs nothing: the roots by the water live on.
    forest.retake(taken, field: false);
    volcano.retake(taken, wildlife, fire);
    pasture
      ..clearGrass(taken)
      ..findDrink();
    wildlife.stepOffClosed();
    pasture.update(forest);
    return List.unmodifiable(got);
  }

  /// People give [cells] back, a field or fenced water alike, as the
  /// sketch's `leaveLand` for those cells: they are nature's again, open
  /// to the animals, and count in the forest's measure; a grove people
  /// took stands again ([Forest.giveBack]). Grass grows back on them from
  /// none, the forest seeds them from the trees round them, and the ways
  /// to water are found anew.
  ///
  /// Nature keeps no list of what people took, as the sketch's `holds`
  /// did: giving back a fence gives back every cell of it, a field people
  /// took inside it as well.
  void giveBack(List<int> cells) {
    if (cells.isEmpty) return;
    _peopleActs++;
    for (final i in cells) {
      pasture.closed[i] = false;
    }
    forest.giveBack(cells);
    keepOffTrunks(wildlife);
    pasture
      ..clearGrass(cells)
      ..findDrink()
      ..update(forest);
  }

  /// The end of [year]: the trees grow, age and seed, their seedlings dying
  /// where the grazers ate, and the ground is read off the forest anew;
  /// then the animals' year ([Wildlife.year]). Last, where the world has
  /// fire, lightning may strike ([Fire.lightning]); on a preset that always
  /// has fire the volcano wakes instead ([Volcano.wake]), and no lightning
  /// strikes there. Animals the year set down, or round which trees came
  /// up, step out of the room the trunks keep ([keepOffTrunks]). Where the
  /// stone on the bed of a stream is gone, the stream comes back
  /// ([Volcano.year]). Returns the year's milestones for the chronicle: the
  /// groves lost ([GroveNote]), then the animals' ([WildlifeNote]), then the
  /// year's counts ([yearNotes]), then the volcano's smoke ([SmokeNote])
  /// where it woke; a fire tells its own when it goes out ([step]), and the
  /// eruption its own.
  List<NatureNote> year(int year, WorldRandom random) {
    final lost = forest.year(random, pasture.graze, tally);
    pasture.year(forest);
    final notes = wildlife.year(year, random);
    keepOffTrunks(wildlife);
    final c = wildlife.conditions;
    SmokeNote? smoke;
    if (Fire.lightning(year, wildlife.spec, c.hasFire, random)) {
      if (c.spec.alwaysFire) {
        smoke = volcano.wake(wildlife, pasture, random);
      } else {
        fire.strike(forest, wildlife, random);
      }
    }
    // Last, so that the animals the year set down step off a pond too.
    volcano.year(forest, pasture, wildlife);
    return [
      for (final g in lost) GroveNote(wet: g.wet),
      ...notes,
      ...yearNotes(year),
      ?smoke,
    ];
  }

  /// Of a kind, the fewest that died of crowding, or starved, in a year
  /// for the chronicle to tell of it, as in the sketch.
  static const toldDeaths = 3;

  /// The fewest trees dried in a year that tell of a too thick forest, as
  /// in the sketch.
  static const toldSickTrees = 40;

  /// The chronicle's counts of [year], kind by kind in the order of
  /// [Wildlife.kinds], as the sketch's end of a year wrote them: the kinds
  /// [toldDeaths] or more of which died of crowding, a too thick forest,
  /// the kinds that went off to look for water or ground, the hunters
  /// [toldDeaths] or more of which starved; and every hundredth year the
  /// share of the forest and the animals. The counts start anew for the
  /// next year.
  List<YearNote> yearNotes(int year) {
    final y = tally.thisYear, kinds = wildlife.kinds;
    List<YearNote> each(
      ChronicleEvent event,
      Map<Species, int> counts, [
      int least = 1,
    ]) => [
      for (final s in kinds)
        if ((counts[s] ?? 0) >= least)
          YearNote(event, {'species': s.name, 'count': '${counts[s]}'}),
    ];
    final notes = [
      ...each(ChronicleEvent.crowded, y.sick, toldDeaths),
      if (y.sickTrees >= toldSickTrees)
        YearNote(ChronicleEvent.forestThick, {'trees': '${y.sickTrees}'}),
      ...each(ChronicleEvent.leftForWater, y.leftForWater),
      ...each(ChronicleEvent.leftForLand, y.leftForLand),
      ...each(ChronicleEvent.starved, y.starved, toldDeaths),
      if (year % 100 == 0)
        YearNote(ChronicleEvent.century, {
          'forest': '${forest.share().round()}',
          'animals': '${wildlife.all.length}',
        }),
    ];
    y.clear();
    return notes;
  }

  /// Everything the steps and the years read: the forest, the pasture, the
  /// animals, the fire, the volcano where it has anything to write
  /// ([Volcano.toJson]), whether the first animals came and the year's
  /// counts for the chronicle ([NatureTally.thisYear]) where there are
  /// any. The [map] is read
  /// off the land anew, and the rest of the [tally] is not written.
  Map<String, Object?> toJson() => {
    'forest': forest.toJson(),
    'pasture': pasture.toJson(),
    'wildlife': wildlife.toJson(),
    'fire': fire.toJson(),
    if (volcano.toJson() case final v when v.isNotEmpty) 'volcano': v,
    'arrived': _arrived,
    if (!tally.thisYear.isEmpty) 'year': tally.thisYear.toJson(),
  };
}
