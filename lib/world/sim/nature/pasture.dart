import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../preset.dart';
import '../start_conditions.dart';
import '../world_land.dart';
import 'forest.dart';
import 'nature_map.dart';
import 'nature_specs.dart';
import 'species.dart';

/// The ground the animals of a world live on: what each cell is to them,
/// how much grass it carries and how much is left, how hard it was grazed
/// this year, how far it is to water they can drink, and where people have
/// fenced them out.
///
/// Every list holds one entry per cell, in the order of [WorldLand]'s lists.
/// [grass], [graze] and [closed] are the pasture's own state. [habitat],
/// [nearWater] and [grassMax] are read off the land and the [Forest] by
/// [update], which runs once a year, after a fire and after people act,
/// not each time a tree changes: they are written with the pasture. The
/// way to water, [drinkSteps], is read off the land and [closed] by
/// [findDrink].
final class Pasture {
  Pasture._(this._ground, this._forest)
    : grass = Float64List(_ground.cells),
      grassMax = Float64List(_ground.cells),
      graze = Float64List(_ground.cells),
      _habitat = List.filled(_ground.cells, null),
      _nearWater = List.filled(_ground.cells, false),
      closed = List.filled(_ground.cells, false),
      _drinkSteps = Int32List(_ground.cells),
      _hunted = Float64List(_ground.cells);

  /// The pasture of the start: the ground read off [land], grown by the
  /// conditions [c], its nature [map] and the start [forest]; every cell
  /// carries all the grass it can.
  factory Pasture.start(
    WorldLand land,
    StartConditions c,
    NatureMap map,
    Forest forest,
  ) {
    final pasture = Pasture._(_Ground.of(land, c, map), forest)
      ..findDrink()
      ..update(forest);
    pasture.grass.setAll(0, pasture.grassMax);
    return pasture;
  }

  /// Reads a pasture written by [toJson] for the [land] grown by the
  /// conditions [c], with its nature [map] and the [forest] read with it;
  /// throws [FormatException] on a list of the wrong length, a cell off
  /// the map, or a number that is not finite.
  factory Pasture.fromJson(
    Map<String, Object?> json,
    WorldLand land,
    StartConditions c,
    NatureMap map,
    Forest forest,
  ) {
    final pasture = Pasture._(_Ground.of(land, c, map), forest);
    final cells = pasture._ground.cells;
    void doubles(String key, Float64List into) {
      final v = json[key]! as List<Object?>;
      if (v.length != cells) {
        throw FormatException('$key: not $cells cells', v.length);
      }
      for (var i = 0; i < cells; i++) {
        final x = into[i] = (v[i]! as num).toDouble();
        if (!x.isFinite) throw FormatException('$key: not finite', x);
      }
    }

    for (final v in json['closed']! as List<Object?>) {
      final i = v! as int;
      if (i < 0 || i >= cells) {
        throw FormatException('closed: cell off the map', i);
      }
      pasture.closed[i] = true;
    }
    pasture.findDrink();
    // The ground is read as written, not off the forest: a fire burns
    // trees between two readings of the ground, and a world written then
    // goes on with the ground it had.
    final kinds = json['habitat']! as List<Object?>;
    if (kinds.length != cells) {
      throw FormatException('habitat: not $cells cells', kinds.length);
    }
    for (var i = 0; i < cells; i++) {
      final h = kinds[i] == null
          ? null
          : Habitat.values.byName(kinds[i]! as String);
      pasture._habitat[i] = h;
      pasture._nearWater[i] = pasture._byWater(i, h);
    }
    doubles('grassMax', pasture.grassMax);
    doubles('grass', pasture.grass);
    doubles('graze', pasture.graze);
    // Written only once people hunted: cell and share by twos. What is not
    // a cell of the map or a share is let go, the rest of nature kept.
    if (json['hunted'] case final List<Object?> hunted) {
      for (var k = 0; k + 1 < hunted.length; k += 2) {
        final (i, h) = (hunted[k], hunted[k + 1]);
        if (i is! int || i < 0 || i >= cells || h is! num) continue;
        final v = h.toDouble();
        if (!v.isFinite || v <= 0) continue;
        if (pasture._hunted[i] == 0) pasture._huntedCells.add(i);
        pasture._hunted[i] = math.min(1, v);
      }
    }
    return pasture;
  }

  /// How fast eaten grass grows back, a share of what is missing a second:
  /// `1 / 0.012` seconds is about five years of [Forest]'s 17 seconds.
  static const _regrowth = 0.012;

  /// The most grass the wood carries, and sand; rock carries this share of
  /// the meadow's; burnt ground this share of its own.
  static const _woodGrass = 0.4;
  static const _sandGrass = 0.2;
  static const _rockShare = 0.3;
  static const _ashShare = 0.15;

  /// Within so many steps of the water a cell lies by the water.
  static const _shoreSteps = 2;

  /// Steps to a bank within which drinking kinds value the land whole;
  /// [_farSteps] further on it is worth [_farWorth], and no less.
  static const _drinkNear = 8;
  static const _farSteps = 12;
  static const _farWorth = 0.15;

  /// A grown tree with open land on at least so many of its eight sides
  /// stands at the edge of the wood.
  static const _edgeOpen = 3;

  /// A bare cell by the water is worth this share of the shore to the kinds
  /// that live on it; one with a tree, all of it.
  static const _bareShore = 0.4;

  /// What a hunt of people adds to the [hunted] of the land round it, and
  /// how far round, along each axis; the share of a cell's worth the
  /// hunted land takes from the kinds that do not hunt.
  static const _huntMark = 0.5, _huntRound = 3, _huntShy = 0.8;

  /// The seconds in which the hunted share of a cell falls to 1/e of what
  /// it was: eight years of the forest's seventeen seconds.
  static const _huntFades = 8 * 17.0;

  /// Below this the hunted share is gone.
  static const _huntGone = 1e-3;

  final _Ground _ground;
  Forest _forest;

  /// The grass on each cell, 0 to [grassMax].
  final Float64List grass;

  /// The most grass each cell carries; 0 off the land and on people's land.
  final Float64List grassMax;

  /// How hard grazers ate each cell this year: the forest's seedlings die
  /// by it ([Forest.year]); [year] clears it.
  final Float64List graze;

  final List<Habitat?> _habitat;

  /// What each cell is to the animals: [Habitat.meadow], [Habitat.edge],
  /// [Habitat.forest], [Habitat.grove], [Habitat.rock] or [Habitat.sand];
  /// null off the land and on people's land.
  late final List<Habitat?> habitat = UnmodifiableListView(_habitat);

  final List<bool> _nearWater;

  /// Whether each cell of [habitat] other than rock lies by the water,
  /// within two steps of it, fresh or sea; read with [habitat].
  late final List<bool> nearWater = UnmodifiableListView(_nearWater);

  /// Whether people fenced each cell: no animal enters or drinks there.
  /// After a change, [findDrink] finds the way to water anew.
  final List<bool> closed;

  final Int32List _drinkSteps;

  final Float64List _hunted;

  /// How hard people have hunted round each cell, 0 to 1: the kinds that do
  /// not hunt shy from it ([fit]), and it fades over the years ([regrow]).
  /// 0 everywhere until people hunt.
  late final List<double> hunted = UnmodifiableListView(_hunted);

  /// The cells [hunted] now, in no order: only they fade ([regrow]).
  final _huntedCells = <int>[];

  /// Whether any cell is [hunted] now.
  bool get _anyHunted => _huntedCells.isNotEmpty;

  /// People hunted at [cell]: the land within three cells of it along each
  /// axis is half as hunted again, up to whole. Both people's small game
  /// and their big game mark it so.
  void markHunted(int cell) {
    final n = _ground.map.size;
    final cx = cell % n, cy = cell ~/ n;
    for (
      var y = math.max(0, cy - _huntRound);
      y <= math.min(n - 1, cy + _huntRound);
      y++
    ) {
      for (
        var x = math.max(0, cx - _huntRound);
        x <= math.min(n - 1, cx + _huntRound);
        x++
      ) {
        final i = y * n + x;
        if (_hunted[i] == 0) _huntedCells.add(i);
        _hunted[i] = math.min(1, _hunted[i] + _huntMark);
      }
    }
  }

  /// Steps over open land, corners too, from each cell to a bank animals
  /// can drink at: 1 on the bank; [NatureMap.unreached] off the land, on
  /// fenced land and where no way leads to water.
  late final List<int> drinkSteps = UnmodifiableListView(_drinkSteps);

  /// Whether each cell is marsh: meadow that animals other than swimmers
  /// cross at half their pace.
  List<bool> get slow => _ground.slow;

  /// Whether each cell is rock to the animals: bare rock, the low
  /// mountains and hills, and snow off the mountains. People take no rock
  /// for a field, and fence it without taking it.
  List<bool> get rock => _ground.rock;

  /// The grass on [cells] is gone at once: people took them, or gave
  /// them back bare to grow anew.
  void clearGrass(List<int> cells) {
    for (final i in cells) {
      grass[i] = 0;
    }
  }

  /// Reads each cell's [habitat], [nearWater] and [grassMax] off the land
  /// and the [forest] as it stands now, as the sketch's `updateGround`.
  ///
  /// Water carries no grass; people's land neither; rock carries 0.3 of the
  /// preset's meadow. Wooded land is the edge of the wood with open land on
  /// three of its sides, a grove where its tree bears fruit, the forest
  /// otherwise, and carries 0.4; sand 0.2; meadow the preset's grass. Ash
  /// leaves 0.15 of the grass of a cell, rock aside. Lava stone and the ash
  /// of an eruption leave none, rock too.
  void update(Forest forest) {
    _forest = forest;
    final g = _ground;
    final land = g.map.land;
    for (var i = 0; i < g.cells; i++) {
      _nearWater[i] = false;
      if (!land[i] || forest.taken[i]) {
        _habitat[i] = null;
        grassMax[i] = 0;
        continue;
      }
      if (g.rock[i]) {
        _habitat[i] = Habitat.rock;
        // Lava stone and an eruption's ash carry none, rock or not.
        grassMax[i] = forest.lava[i] > 0 || forest.ashfall[i] > 0
            ? 0
            : _rockShare * g.grass;
        continue;
      }
      if (forest.wooded(i)) {
        var open = 0;
        for (final j in g.around[i]) {
          if (land[j] && !forest.wooded(j)) open++;
        }
        _habitat[i] = forest.tree[i]!.kind == TreeKind.fruit
            ? Habitat.grove
            : open >= _edgeOpen
            ? Habitat.edge
            : Habitat.forest;
        grassMax[i] = _woodGrass;
      } else if (g.sand[i]) {
        _habitat[i] = Habitat.sand;
        grassMax[i] = _sandGrass;
      } else {
        _habitat[i] = Habitat.meadow;
        grassMax[i] = g.grass;
      }
      _nearWater[i] = _byWater(i, _habitat[i]);
      if (forest.ash[i] > 0) grassMax[i] *= _ashShare;
      if (forest.lava[i] > 0 || forest.ashfall[i] > 0) grassMax[i] = 0;
    }
  }

  /// Whether cell [i] of habitat [h] lies by the water: within two steps
  /// of it, the rock aside, as the sketch's `+shore`.
  bool _byWater(int i, Habitat? h) =>
      h != null &&
      h != Habitat.rock &&
      _ground.map.waterSteps[i] <= _shoreSteps;

  /// Eaten grass grows back toward [grassMax] by `0.012 · (max − grass)`
  /// a second, over [dt] seconds; grass over the most a cell carries now
  /// dies back the same way.
  ///
  /// The [hunted] land fades the while, to 1/e in eight years.
  void regrow(double dt) {
    for (var i = 0; i < _ground.cells; i++) {
      final most = grassMax[i];
      if (most != 0) grass[i] += _regrowth * (most - grass[i]) * dt;
    }
    if (!_anyHunted) return;
    final fade = math.exp(-dt / _huntFades);
    var kept = 0;
    for (final i in _huntedCells) {
      final next = _hunted[i] * fade;
      if (next < _huntGone) {
        _hunted[i] = 0;
      } else {
        _hunted[i] = next;
        _huntedCells[kept++] = i;
      }
    }
    _huntedCells.length = kept;
  }

  /// Finds [drinkSteps] anew, as the sketch's `drinkDist`: from the open
  /// land beside a bank, over open land, corners too.
  ///
  /// Animals drink fresh water and the sea alike, as in the sketch: the
  /// archipelago has no fresh water, and its animals live by the sea. No
  /// one drinks a hot spring.
  void findDrink() {
    final g = _ground;
    final land = g.map.land, bank = g.bank;
    _drinkSteps.fillRange(0, g.cells, NatureMap.unreached);
    final queue = <int>[];
    for (var i = 0; i < g.cells; i++) {
      if (!land[i] || closed[i]) continue;
      if (g.around[i].any((j) => bank[j])) {
        _drinkSteps[i] = 1;
        queue.add(i);
      }
    }
    for (var h = 0; h < queue.length; h++) {
      final i = queue[h];
      for (final j in g.around[i]) {
        if (land[j] && !closed[j] && _drinkSteps[j] > _drinkSteps[i] + 1) {
          _drinkSteps[j] = _drinkSteps[i] + 1;
          queue.add(j);
        }
      }
    }
  }

  /// How well cell [i] suits kind [s], 0 for none, as the sketch's `fitOf`.
  ///
  /// The kind's table of fitting ground is the preset's, [g] where given,
  /// else the world's grazer or hunter of [s], else [Species.fit]; so are
  /// the pieces of land it is kept to ([Grazer.island], [Grazer.largest],
  /// [Hunter.largest]), measured on [p] or the land joined side to side.
  /// By the water the shore counts for what it is worth, bare at 0.4; by
  /// the sea the coast. Kinds that drink value the land less and less past
  /// eight steps from a bank, down to 0.15 at twenty, and not at all
  /// without a way to water; kinds that drink from their food do not care,
  /// but those that only drink seldom still need a way. Land that people
  /// hunt ([hunted]) is worth less to the kinds that do not hunt, by up to
  /// 0.8 of it; never hunted, it is worth exactly what it was.
  double fit(Species s, int i, {Grazer? g, Pieces? p}) {
    final v = _fitOf(s, i, g: g, p: p);
    final h = _hunted[i];
    if (h == 0 || s.hunter) return v;
    return v * (1 - _huntShy * h);
  }

  double _fitOf(Species s, int i, {Grazer? g, Pieces? p}) {
    if (!_ground.map.land[i] || closed[i]) return 0;
    final kind = g == null
        ? _kindOf(s)
        : _Kind.of(s, g.fit, g.island, g.largest);
    if (kind.largest || kind.island != null) {
      final pieces = p ?? _ground.map.piecesFor(0);
      final piece = pieces.id[i];
      if (kind.largest && piece != pieces.largest) return 0;
      if (kind.island != null && pieces.cells[piece] < kind.island!) return 0;
    }
    final table = kind.fit;
    final h = _habitat[i];
    var v = h == null ? 0.0 : table[h] ?? 0.0;
    final shore = table[Habitat.shore];
    if (_nearWater[i] && shore != null) {
      v = math.max(v, shore * (_forest.tree[i] != null ? 1 : _bareShore));
    }
    final coast = table[Habitat.coast];
    if (coast != null && _ground.map.coast[i]) v = math.max(v, coast);
    if (!s.dry) return v * waterNear(i);
    return s.seldom && _drinkSteps[i] >= NatureMap.unreached ? 0 : v;
  }

  /// What the land of cell [i] is worth to a kind that drinks, by the way
  /// to water: whole within eight steps, then less and less to 0.15 at
  /// twenty and on; 0 without a way.
  double waterNear(int i) {
    final d = _drinkSteps[i];
    if (d >= NatureMap.unreached) return 0;
    if (d <= _drinkNear) return 1;
    return math.max(_farWorth, 1 - (d - _drinkNear) / _farSteps);
  }

  /// Whether any cell of the map is still ground kind [s] can live on.
  bool roomLeft(Species s) {
    for (var i = 0; i < _ground.cells; i++) {
      if (fit(s, i) > 0) return true;
    }
    return false;
  }

  /// A year is over: the forest has read the grazing ([Forest.year]), so
  /// it starts anew, and the ground is read off the [forest] as it now
  /// stands.
  void year(Forest forest) {
    graze.fillRange(0, graze.length, 0);
    update(forest);
  }

  Map<String, Object?> toJson() => {
    'grass': List.of(grass),
    'graze': List.of(graze),
    'grassMax': List.of(grassMax),
    'habitat': [for (final h in _habitat) h?.name],
    'closed': [
      for (var i = 0; i < _ground.cells; i++)
        if (closed[i]) i,
    ],
    if (_anyHunted)
      'hunted': [
        for (var i = 0; i < _ground.cells; i++)
          if (_hunted[i] != 0) ...[i, _hunted[i]],
      ],
  };

  final _kinds = <Species, _Kind>{};

  _Kind _kindOf(Species s) => _kinds[s] ??= switch ((
    _ground.spec.grazers[s],
    _ground.spec.hunters[s],
  )) {
    (final g?, _) => _Kind.of(s, g.fit, g.island, g.largest),
    (_, final h?) => _Kind.of(s, h.fit, null, h.largest),
    _ => _Kind.of(s, null, null, false),
  };
}

/// What a preset makes of a kind's ground: its table of fitting ground and
/// the pieces of land it is kept to.
final class _Kind {
  const _Kind(this.fit, this.island, this.largest);

  factory _Kind.of(
    Species s,
    Map<Habitat, double>? fit,
    int? island,
    bool largest,
  ) => _Kind(fit ?? s.fit, island, largest);

  final Map<Habitat, double> fit;
  final int? island;
  final bool largest;
}

/// What the pasture of one world stands on, fixed for the world's life and
/// read off its land: the same for a pasture made and one read back.
final class _Ground {
  _Ground._({
    required this.map,
    required this.spec,
    required this.rock,
    required this.sand,
    required this.slow,
    required this.bank,
    required this.around,
  }) : cells = map.size * map.size,
       grass = spec.grass;

  factory _Ground.of(WorldLand land, StartConditions c, NatureMap map) {
    final cells = map.size * map.size;
    final n = map.size;
    return _Ground._(
      map: map,
      spec: natureSpecs[c.preset]!,
      // Bare rock, and snow off the mountains, is rock to the animals; silt
      // and ash are meadow.
      rock: List.unmodifiable([
        for (var i = 0; i < cells; i++)
          land.snow[i] ||
              switch (land.ground[i]) {
                Ground.rock || Ground.mountain || Ground.earthHill => true,
                Ground.meadow ||
                Ground.sand ||
                Ground.ash ||
                Ground.silt => false,
              },
      ]),
      sand: List.unmodifiable([
        for (var i = 0; i < cells; i++) land.ground[i] == Ground.sand,
      ]),
      slow: List.unmodifiable([
        for (var i = 0; i < cells; i++)
          map.land[i] && land.water[i] == Water.marsh,
      ]),
      bank: List.unmodifiable([
        for (var i = 0; i < cells; i++) map.drinkable[i] || map.sea[i],
      ]),
      around: List.unmodifiable([
        for (var i = 0; i < cells; i++)
          List<int>.unmodifiable([
            for (final (dx, dy) in _eight)
              if (i % n + dx >= 0 &&
                  i ~/ n + dy >= 0 &&
                  i % n + dx < n &&
                  i ~/ n + dy < n)
                (i ~/ n + dy) * n + i % n + dx,
          ]),
      ]),
    );
  }

  final NatureMap map;
  final NatureSpec spec;
  final int cells;

  /// The most grass a meadow of the preset grows.
  final double grass;

  /// Whether each cell is rock to the animals.
  final List<bool> rock;

  /// Whether each cell is sand.
  final List<bool> sand;

  /// See [Pasture.slow].
  final List<bool> slow;

  /// The water animals drink at: [NatureMap.drinkable] and the sea.
  final List<bool> bank;

  /// The cells round each cell, corners too, in the sketch's order.
  final List<List<int>> around;

  /// The eight ways round a cell, in the sketch's order.
  static const _eight = [
    (1, 0),
    (-1, 0),
    (0, 1),
    (0, -1),
    (1, 1),
    (-1, -1),
    (1, -1),
    (-1, 1),
  ];
}
