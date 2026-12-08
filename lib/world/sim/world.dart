import 'dart:developer' as developer;

import 'package:meta/meta.dart' show visibleForTesting;

import 'chronicle.dart';
import 'land_generator.dart';
import 'nature/nature.dart';
import 'nature/volcano.dart';
import 'people/people.dart';
import 'start_conditions.dart';
import 'world_land.dart';
import 'world_random.dart';

/// The stretch of the world's life a tick belongs to. Creation is the first
/// three; `life` goes on without end.
enum WorldPhase { rising, watering, greening, life }

/// The world: the generated land and the creation that plays out on it, one
/// tick at a time, then its [nature].
///
/// Creation raises the land out of the water, lets the water come cell by cell
/// and greens the ground; then the world is in [WorldPhase.life]: the animals
/// come, nature steps every [Nature.ticksPerStep] ticks and ends a year every
/// [ticksPerYear], and its [people] come once nature has settled
/// ([People.arriveYear]) and step after it. Everything the world is lies in
/// its [toJson], so one read back from disk goes on tick for tick as the one
/// that was written.
final class World {
  World._({
    required this.conditions,
    required this.seed,
    required WorldLand land,
    required WorldRandom generator,
    required this.chronicle,
    required this._nature,
    required int atTick,
    People? people,
    List<List<int>> holds = const [],
    int? watered,
    this.natureRegrown = false,
  }) : _land = land,
       _people = people ?? People.start(seed),
       _watered = watered ?? land.waterOrder.length,
       _random = generator,
       _tick = atTick,
       _holds = [for (final h in holds) List.unmodifiable(h)],
       _waterRank = _rankOf(land.waterOrder, land.size),
       _riseRank = _rankOf(land.riseOrder, land.size);

  /// Makes a new world from [c] and [seed] whose shown land has the shape
  /// [aspect], width over height (see [WorldLand.shownAspect]), on a map
  /// [size] cells across; creation starts at tick 0. Its nature is grown at
  /// once: the start forest stands as the land greens ([Nature.start]).
  factory World.create(
    StartConditions c,
    int seed, {
    double aspect = WorldLand.defaultAspect,
    int size = WorldLand.newSize,
  }) {
    final random = WorldRandom(seed);
    final land = generateLand(c, random, aspect: aspect, size: size);
    final chronicle = Chronicle()
      ..add(
        const ChronicleEntry(
          tick: 0,
          event: ChronicleEvent.emptyWater,
          args: {},
        ),
      );
    return World._(
      conditions: c,
      seed: seed,
      land: land,
      generator: random,
      chronicle: chronicle,
      nature: Nature.start(land, c, random),
      atTick: 0,
    );
  }

  /// Reads a world written by [toJson]. Bad input may throw any error.
  ///
  /// A world written without `holds` holds no land of people's ([holds]);
  /// of the lands it holds, one that names a cell off the map is left
  /// out, the others kept.
  /// A world written before nature has none: its nature is grown anew from
  /// the world's random, the start forest at once, and the animals come as
  /// the greening ends or, in a world already living, on the next step.
  /// A world whose nature cannot be read, written by another version of the
  /// game, is read the same way, keeping its land, its chronicle and its
  /// tick; its [natureRegrown] says so. Its volcano, asleep and cold,
  /// remembers what lava did to the land where the written one can say
  /// ([Volcano.remembered]).
  /// A world written without `watered` was watered by its land's water.
  /// A world written without `people` has had none come yet; they come by
  /// the rule of [People.arriveYear], at once if it is past their year. A
  /// world whose people cannot be read starts them anew, as if none had
  /// come, and keeps its nature. The food of its people is read at once,
  /// off the land as written ([People.foodOf]).
  factory World.fromJson(Map<String, Object?> json) {
    final conditions = StartConditions.fromJson(
      json['conditions']! as Map<String, Object?>,
    );
    final land = WorldLand.fromJson(json['land']! as Map<String, Object?>);
    final random = WorldRandom.fromState(json['random']! as int);
    final chronicle = Chronicle.fromJson(
      json['chronicle']! as Map<String, Object?>,
    );
    final seed = json['seed']! as int;
    final tick = json['tick']! as int;
    final holds = [
      for (final h in json['holds'] as List<Object?>? ?? const [])
        List<int>.from(h! as List<Object?>),
    ];
    final cells = land.size * land.size;
    Nature? nature;
    var regrown = false;
    Volcano? remembered;
    if (json['nature'] case final Object written) {
      try {
        nature = Nature.fromJson(
          written as Map<String, Object?>,
          land,
          conditions,
        );
        // Deliberately any error: a nature this build cannot read, whatever
        // way it fails (TypeError, ArgumentError, RangeError, StateError,
        // FormatException, ...), is grown anew rather than costing the
        // whole world.
        // ignore: avoid_catches_without_on_clauses
      } catch (_) {
        regrown = true;
        // The land read is the land the volcano changed: what it remembers
        // of it, where it can be read, goes on with the nature grown anew.
        try {
          final volcano = (written as Map<String, Object?>)['volcano'];
          if (volcano != null) {
            remembered = Volcano.remembered(
              volcano as Map<String, Object?>,
              land,
              conditions,
            );
          }
          // Deliberately any error, as above: then it remembers nothing.
          // ignore: avoid_catches_without_on_clauses
        } catch (_) {}
      }
    }
    People? people;
    if (json['people'] case final Object written) {
      try {
        people = People.fromJson(
          written as Map<String, Object?>,
          seed,
          cells: cells,
        );
        // Deliberately any error, as for nature: people this build cannot
        // read start anew rather than costing the world.
        // ignore: avoid_catches_without_on_clauses
      } catch (error, stack) {
        developer.log(
          'the people of the saved world could not be read and start anew',
          name: 'World',
          error: error,
          stackTrace: stack,
        );
      }
    }
    final world = World._(
      conditions: conditions,
      seed: seed,
      land: land,
      generator: random,
      chronicle: chronicle,
      nature:
          nature ?? Nature.start(land, conditions, random, volcano: remembered),
      atTick: tick,
      people: people,
      holds: [
        for (final h in holds)
          if (h.every((i) => i >= 0 && i < cells)) h,
      ],
      watered: json['watered'] as int?,
      natureRegrown: regrown,
    );
    // The food is read off the land it was written on. Read on the first
    // step, which may end the year and change the land first, a cell eaten
    // of other food would carry all of a food it grows more of with the
    // new year, where the live one keeps what it had.
    world.people.foodOf(world);
    return world;
  }

  static const ticksPerSecond = 120;
  static const ticksPerYear = 2000;
  static const riseTicks = 900;

  /// Ticks the water takes for each water cell on a map of
  /// [WorldLand.baseSize]. A larger map has about as many more water cells
  /// as it has more cells, so the water comes to its cells as many times
  /// faster, and the watering takes about as long as on the smaller map.
  static const ticksPerWaterTile = 5;
  static const greenTicks = 900;

  /// Share of the rising phase over which the cells start to rise, the peaks
  /// at its beginning and the lowest ground at its end; each cell takes the
  /// rest to rise.
  static const _riseSpread = 0.6;

  /// Share of the greening phase one cell takes to turn green.
  static const _greenSpan = 0.25;

  final StartConditions conditions;
  final int seed;
  final Chronicle chronicle;

  /// The land: the generated one, until the volcano changes it
  /// ([Volcano.takeLand]); then a new object, never the old one changed.
  WorldLand get land => _land;
  WorldLand _land;

  /// The forest, the grass and the animals of the land: a new object
  /// whenever the land changes ([Nature.reland]).
  Nature get nature => _nature;
  Nature _nature;

  /// The people of the world, and what outlives a tribe of them: one
  /// object for the world's whole life, from before the first come.
  People get people => _people;
  People _people;

  /// Puts [value] in place of the world's people: for tests, such as one
  /// that steps a world whose people never come ([People.start]).
  @visibleForTesting
  set people(People value) => _people = value;

  /// Whether this world was read from a save whose nature could not be
  /// read, and its nature was grown anew as for a world written before
  /// nature ([World.fromJson]). Not written: the world written next carries
  /// the new nature.
  final bool natureRegrown;

  final WorldRandom _random;
  final List<List<int>> _holds;

  /// How many cells the water came to at creation: the [WorldLand.waterOrder]
  /// of the land created. The watering and the ticks of life are counted by
  /// it, so a land changed later ([Volcano.takeLand]) moves neither the
  /// steps of nature nor the end of a year. Written with the world only
  /// once it differs from the land's.
  final int _watered;
  List<int> _waterRank;
  List<int> _riseRank;
  int _tick;
  int _revision = 0;

  /// The cells each of the last [_changesKept] revisions changed the
  /// picture of, by [revision]; a revision missing here may have changed
  /// any. Not written: a world read back is drawn whole first.
  final _changes = <int, List<int>>{};

  /// How many revisions [_changes] keeps.
  static const _changesKept = 256;

  /// Ticks since creation began.
  int get tick => _tick;

  /// Grows whenever the picture of the land changes: on every tick of
  /// creation; in [WorldPhase.life] at the end of every year, on every step
  /// of nature while a fire burns or the volcano is active
  /// ([Volcano.active]), whenever people change the land
  /// ([Nature.peopleActs]) and whenever the volcano changes it
  /// ([Volcano.takeLand]). The animals walk on every step without it: they
  /// are drawn by [stepFraction]. It never goes down: as the land changes,
  /// the acts of people the old nature counted are kept in the world's own
  /// count, and the new nature counts its own from none.
  int get revision => _revision + nature.peopleActs;

  /// The cells whose picture changed after revision [since] up to
  /// [revision], so that a picture of the land drawn at [since] need draw
  /// only them anew; null when any cell may have changed: while the world
  /// is created, at the end of a year, when people act, and further back
  /// than the last [_changesKept] revisions, and when the land changes.
  /// Only the steps of a fire and of the volcano tell their cells.
  Iterable<int>? changedSince(int since) {
    if (since > revision) return null;
    final cells = <int>{};
    for (var r = since + 1; r <= revision; r++) {
      final changed = _changes[r];
      if (changed == null) return null;
      cells.addAll(changed);
    }
    return cells;
  }

  /// A new revision that changed only [cells].
  void _reviseCells(List<int> cells) {
    _revision++;
    final now = revision;
    _changes
      ..[now] = cells
      ..removeWhere((r, _) => r <= now - _changesKept);
  }

  /// How far the world has gone from the last step of nature to the next,
  /// 0 on the tick of a step and below 1; 0 while still creating.
  double get stepFraction => phase == WorldPhase.life
      ? (_tick - _greenEnd) % Nature.ticksPerStep / Nature.ticksPerStep
      : 0;

  /// The pace of the water on this map: [_waterCells] cells in every
  /// [_waterSpan] ticks. That is one cell in [ticksPerWaterTile] ticks on a
  /// map of [WorldLand.baseSize] and four in five on one of
  /// [WorldLand.newSize]. Whole numbers, so the water comes on the same tick
  /// on every machine.
  int get _waterCells => land.size * land.size;
  int get _waterSpan =>
      ticksPerWaterTile * WorldLand.baseSize * WorldLand.baseSize;

  /// The tick the last water cell comes: the first tick by which all of
  /// them have.
  int get _waterEnd =>
      riseTicks + (_watered * _waterSpan + _waterCells - 1) ~/ _waterCells;
  int get _greenEnd => _waterEnd + greenTicks;

  WorldPhase get phase {
    if (_tick < riseTicks) return WorldPhase.rising;
    if (_tick < _waterEnd) return WorldPhase.watering;
    if (_tick < _greenEnd) return WorldPhase.greening;
    return WorldPhase.life;
  }

  /// The year, counted from 1 when life begins; `null` while still creating.
  int? get year => yearAt(_tick);

  /// The year [tick] falls in, as [year] counts it; `null` for a tick of
  /// creation.
  int? yearAt(int tick) =>
      tick < _greenEnd ? null : (tick - _greenEnd) ~/ ticksPerYear + 1;

  /// How far cell [i] has risen out of the water, 0 to 1. The peaks come up
  /// first and the low ground last, as if the water fell away from the land.
  /// Cells that do not rise (the sea) stay at 0 until the phase is over;
  /// after it, every cell is 1.
  double risen(int i) {
    switch (phase) {
      case WorldPhase.rising:
        final rank = _riseRank[i];
        if (rank < 0) return 0;
        // riseOrder runs lowest first; the last of it starts first.
        final n = land.riseOrder.length;
        final start = _riseSpread * (n - 1 - rank) / n;
        return _unit((_tick / riseTicks - start) / (1 - _riseSpread));
      case WorldPhase.watering || WorldPhase.greening || WorldPhase.life:
        return 1;
    }
  }

  /// Whether the water has come to cell [i]. Only water cells are ever wet,
  /// and none while the land rises. The sea stands from the start, so it is
  /// wet as soon as the rising is over; the rest of the water comes in the
  /// order of [WorldLand.waterOrder].
  bool wet(int i) {
    if (land.water[i] == Water.sea) return phase != WorldPhase.rising;
    final rank = _waterRank[i];
    if (rank < 0) return false;
    switch (phase) {
      case WorldPhase.rising:
        return false;
      case WorldPhase.watering:
        return rank < (_tick - riseTicks) * _waterCells ~/ _waterSpan;
      case WorldPhase.greening || WorldPhase.life:
        return true;
    }
  }

  /// How green cell [i] has turned, 0 to 1; 1 once the phase is over.
  double green(int i) {
    switch (phase) {
      case WorldPhase.rising || WorldPhase.watering:
        return 0;
      case WorldPhase.greening:
        final local = (_tick - _waterEnd) / greenTicks;
        return _unit((local - land.greenStart[i]) / _greenSpan);
      case WorldPhase.life:
        return 1;
    }
  }

  /// Lets one tick pass.
  void step() {
    final creating = phase != WorldPhase.life;
    _tick++;
    if (creating) _revision++;
    if (_tick == riseTicks) {
      _note(ChronicleEvent.landRose, const {});
    }
    if (_tick == _waterEnd) {
      _note(ChronicleEvent.waterCame, {
        'mode': conditions.spec.chronicleOf(
          conditions.water,
          conditions.mountains,
        ),
      });
    }
    if (_tick == _greenEnd) {
      _note(ChronicleEvent.landGreened, {
        'trees': _grewTrees ? 'some' : 'none',
      });
      if (!nature.arrived) _tell(nature.arrive(_random));
    } else if (_tick > _greenEnd &&
        (_tick - _greenEnd) % Nature.ticksPerStep == 0) {
      _stepNature();
    }
  }

  /// A step of nature, and the end of a year when one is due, each followed
  /// by the people's ([People.step], [People.year]). A world read back
  /// without nature brings its animals first.
  void _stepNature() {
    if (!nature.arrived) _tell(nature.arrive(_random));
    final burning = nature.fire.burning;
    final active = nature.volcano.active;
    nature.wildlife.sense = people.senseOn(nature.map);
    _tell(nature.step(_random));
    final lit = nature.fire.takeChanged();
    final lava = nature.volcano.takeChanged();
    if (burning || nature.fire.burning || active || nature.volcano.active) {
      _reviseCells(lava.isEmpty ? lit : [...lit, ...lava]);
    }
    _takeLand();
    final lived = _tick - _greenEnd;
    if (lived % ticksPerYear == 0) {
      final year = lived ~/ ticksPerYear;
      _tell(nature.year(year, _random));
      _tell(people.year(this, year));
      // The year changes the whole land, the fire it may light with it.
      nature.fire.takeChanged();
      _revision++;
      _takeLand();
    }
    _tell(people.step(this));
    _reviseSeen();
  }

  /// One revision of the cells the people saw since the last, if any.
  void _reviseSeen() {
    final seen = people.takeSeen();
    if (seen.isNotEmpty) _reviseCells(seen);
  }

  /// Goes on on the land the volcano changed, if it did
  /// ([Volcano.takeLand]): its nature read anew on it ([Nature.reland]),
  /// its people going on on it ([People.reland]), and the whole picture of
  /// the land drawn anew.
  void _takeLand() {
    final next = nature.volcano.takeLand();
    if (next == null) return;
    _revision += nature.peopleActs;
    final was = nature.map;
    _land = next;
    _nature = nature.reland(next);
    _tell(people.reland(next, nature, was, presetCold: conditions.preset.cold));
    _waterRank = _rankOf(next.waterOrder, next.size);
    _riseRank = _rankOf(next.riseOrder, next.size);
    _revision++;
  }

  /// Brings new people to the land after a tribe died out
  /// ([People.bring]): only in a living world, once the first came and
  /// while none live ([People.canBring]); a second press brings none, as
  /// the people brought by the first live. Returns whether people came;
  /// their coming is told in the chronicle.
  bool bringPeople() {
    if (phase != WorldPhase.life || !people.canBring) return false;
    final notes = people.bring(this);
    _tell(notes);
    _reviseSeen();
    return notes.isNotEmpty;
  }

  // --- debug controls -------------------------------------------------------
  //
  // The sketch's test tools, for the debug controls of the world's page. The
  // game has none of them for the player; nothing in the world's own life
  // calls them. Each draws what it draws from the world's random and writes
  // no line of its own into the chronicle: a fire tells its line as it goes
  // out, as one lit by lightning does, and the volcano woken its smoke, as
  // when lightning wakes it.

  /// The land people hold by [takeField] and [fenceWater], the cells of
  /// each act in the order taken, the last act last; [leave] gives the last
  /// back. Written with the world, and only while not empty.
  List<List<int>> get holds => List.unmodifiable(_holds);

  /// Lightning strikes a grown tree now, as at the end of a year
  /// ([Nature.strike]): nothing happens while a fire is on or where no
  /// grown tree stands. Only a living world burns.
  void lightFire() {
    if (phase != WorldPhase.life) return;
    final was = nature.fire.burning;
    nature.strike(_random);
    final lit = nature.fire.takeChanged();
    if (!was && nature.fire.burning) _reviseCells(lit);
  }

  /// The volcano wakes now, as lightning wakes it at the end of a year
  /// ([Nature.year]), but erupts on the next step of nature, with no
  /// precursor ([Volcano.wake]); its smoke is told in the chronicle at
  /// once. Nothing happens while it is awake, nor on a preset that does not
  /// always have fire, where the volcano never wakes. Only a living world
  /// erupts.
  void erupt() {
    if (phase != WorldPhase.life || !conditions.spec.alwaysFire) return;
    final v = nature.volcano;
    _tell([?v.wake(nature.wildlife, nature.pasture, _random, now: true)]);
  }

  /// A plague takes half of every kind of animal (`Wildlife.plague`).
  /// Returns how many died. Only in a living world, as the tools below.
  int plague() =>
      phase == WorldPhase.life ? nature.wildlife.plague(_random) : 0;

  /// People take a round field by the water ([Nature.fieldByWater],
  /// [Nature.takeLand]) and hold it. Returns the cells taken; nothing is
  /// held where none were.
  List<int> takeField() {
    if (phase != WorldPhase.life) return const [];
    final cells = nature.takeLand(nature.fieldByWater(_random));
    if (cells.isNotEmpty) _holds.add(cells);
    return cells;
  }

  /// People fence all the water two steps wide, as the sketch's
  /// `fenceWater` ([Nature.fenceWater]), and hold it. Returns the cells
  /// fenced; nothing is held where none were.
  List<int> fenceWater() {
    if (phase != WorldPhase.life) return const [];
    final cells = nature.fenceWater(2);
    if (cells.isNotEmpty) _holds.add(cells);
    return cells;
  }

  /// People leave the last land they took, as the sketch's `leaveLand`
  /// ([Nature.giveBack]). Returns the cells given back; none while people
  /// hold nothing.
  List<int> leave() {
    if (phase != WorldPhase.life || _holds.isEmpty) return const [];
    final cells = _holds.removeLast();
    nature.giveBack(cells);
    return cells;
  }

  /// Writes [notes] into the chronicle on this tick.
  void _tell(List<NatureNote> notes) {
    for (final n in notes) {
      _note(n.event, n.args);
    }
  }

  Map<String, Object?> toJson() => {
    'conditions': conditions.toJson(),
    'seed': seed,
    'land': land.toJson(),
    'random': _random.state,
    'chronicle': chronicle.toJson(),
    'tick': _tick,
    'nature': nature.toJson(),
    if (_holds.isNotEmpty) 'holds': [for (final h in _holds) List.of(h)],
    if (_watered != land.waterOrder.length) 'watered': _watered,
    if (people.comings > 0 || people.fog != null) 'people': people.toJson(),
  };

  /// Whether any tree grew: a tree of the preset's mix at its forest
  /// setting stands on the land. Scrub and reeds are not trees.
  bool get _grewTrees {
    final mix = conditions.spec.treesOf(conditions.forest);
    return land.tree.any(mix.containsKey);
  }

  void _note(ChronicleEvent event, Map<String, String> args) =>
      chronicle.add(ChronicleEntry(tick: _tick, event: event, args: args));

  static double _unit(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

  /// For each cell of a map [size] cells across its place in [order], or -1
  /// when it is not in it.
  static List<int> _rankOf(List<int> order, int size) {
    final rank = List<int>.filled(size * size, -1);
    for (var k = 0; k < order.length; k++) {
      rank[order[k]] = k;
    }
    return rank;
  }
}
