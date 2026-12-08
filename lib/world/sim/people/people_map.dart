import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../nature/nature_map.dart';
import '../world_land.dart';
import 'ferry.dart';
import 'fords.dart';
import 'people.dart';

/// Two landings across a strait: [near] and [far], cells of [PeopleMap.walk].
typedef Shore = ({int near, int far});

/// The land of a world as people walk it: where their feet go, the pieces
/// it falls into for them, the way to the water and the ways to any cell,
/// where they come in from and the stone to hand on each cell.
///
/// People wade a stream of one cell, as animals do not: their land is the
/// animals' ([WorldLand.walkable]), the streams ([Water.stream]) off the
/// mountains and the fords ([fords]), narrow places of the rivers. Rivers
/// elsewhere, even one cell wide, lakes, the sea, springs and the
/// mountains stop them. They step side to side, as animals do.
///
/// Read off one land: a land changed by the volcano needs a new map. The
/// lists cannot be changed.
final class PeopleMap {
  /// Reads the people's map off [land], whose nature map is [nature], in
  /// a preset whose low land is [presetCold] cold ([Preset.cold]).
  PeopleMap(
    this.land,
    this.nature, {
    this.presetCold = 0,
    Iterable<Shore> crossings = const [],
  }) : size = land.size {
    final cells = size * size;
    final foot = [
      for (var i = 0; i < cells; i++)
        land.walkable(i) ||
            (land.inside[i] &&
                land.water[i] == Water.stream &&
                land.height[i] < WorldLand.mountainFrom),
    ];
    fords = fordsOf(land);
    // The water of a ready crossing is walked, so that the pieces and the
    // shores are read off the land as it is with the rafts tied.
    final floating = List.filled(cells, false);
    var k = 0;
    for (final c in crossings) {
      for (final i in Ferry.between(c.near, c.far, size)) {
        floating[i] = true;
        _raftOf[i] = k;
      }
      _rafted
        ..add(c.near * cells + k)
        ..add(c.far * cells + k);
      _landingCells
        ..add(c.near)
        ..add(c.far);
      k++;
    }
    afloat = List.unmodifiable(floating);
    walk = List.unmodifiable([
      for (var i = 0; i < cells; i++) foot[i] || fords[i] || floating[i],
    ]);
    pieces = _piecesOf(walk);
    shores = _shoresOf();
    drinkSteps = UnmodifiableListView(_drinkSteps());
    _stone = _stoneOf();
    cold = List.unmodifiable([
      for (var i = 0; i < cells; i++)
        land.inside[i] &&
                switch (land.water[i]) {
                  Water.none || Water.stream || Water.marsh => true,
                  _ => false,
                }
            ? coldAt(presetCold, land.height[i])
            : 0.0,
    ]);
  }

  final WorldLand land;
  final NatureMap nature;

  /// How cold the low land of the preset is ([Preset.cold]).
  final double presetCold;

  /// How much colder a cell is for each step of height: the highest
  /// mountain, at 7, is 0.3 colder than the low land.
  static const coldPerHeight = 0.3 / 7;

  /// How cold land at [height] is in a preset whose low land is
  /// [presetCold] cold: [coldPerHeight] colder for each step up, at most 1.
  static double coldAt(double presetCold, int height) =>
      math.min(1.0, presetCold + height * coldPerHeight);

  /// How cold each cell is, from 0 to 1: the preset's cold ([presetCold])
  /// and [coldPerHeight] for each step of height, at most 1; 0 on water
  /// people do not stand on and off the map.
  late final List<double> cold;

  /// Cells along each side of the map.
  final int size;

  /// Which cells are fords ([fordsOf]): a narrow place of a river that
  /// people wade. Read off the land, so a land the volcano changed needs a
  /// new map.
  late final List<bool> fords;

  /// The water of the ready crossings ([Ferry]): walked, but with no
  /// food nor pebbles on it, and stepped onto and off only at its landings
  /// ([passes]).
  late final List<bool> afloat;

  /// The crossing, by its place among those the map was read with, whose
  /// water each cell is; absent for one of no raft's water.
  final _raftOf = <int, int>{};

  /// Whether any crossing is ready: else [passes] is [walk].
  bool get rafted => _raftOf.isNotEmpty;

  /// The landings of the ready crossings, each as its cell times the cells
  /// of the map plus the place of its crossing.
  final _rafted = <int>{};

  /// The cells of [_rafted], without their crossings.
  final _landingCells = <int>{};

  /// Whether the cell [i] is a landing of a ready crossing: where one
  /// waits for its raft.
  bool landing(int i) => _landingCells.contains(i);

  /// Whether one walks from the cell [a] to its neighbour [b]: onto and off
  /// the water of a raft ([afloat]) only at its landings, along it only on
  /// the water of one raft; as [walk] tells elsewhere.
  bool passes(int a, int b) {
    if (!walk[b]) return false;
    final from = afloat[a], to = afloat[b];
    if (!from && !to) return true;
    final cells = size * size;
    if (from && to) return _raftOf[a] == _raftOf[b];
    return to
        ? _rafted.contains(a * cells + _raftOf[b]!)
        : _rafted.contains(b * cells + _raftOf[a]!);
  }

  /// Where people can stand and walk, the [fords] and the [afloat] water too.
  late final List<bool> walk;

  /// The pieces [walk] falls into, side to side; an [Pieces.open] piece has
  /// a cell on the edge of the map ([NatureMap.edge]).
  late final Pieces pieces;

  /// The islands: the pieces [walk] falls into without the [afloat] water,
  /// where people stand and walk with the [fords] but with no raft. Each
  /// lies whole in one of the [pieces], and where no crossing is ready the
  /// islands are the pieces.
  late final Pieces isles = _piecesOf([
    for (var i = 0; i < walk.length; i++) walk[i] && !afloat[i],
  ]);

  /// The shores a raft could join, read off [walk] as it is: pairs of
  /// landings on different [pieces] with 1 to [People.raftSpan] cells of
  /// water ([Water.river], [Water.lake] or [Water.sea], inside the map and
  /// below the mountains) between them in a straight line along an axis,
  /// none of them walked. Pieces joined by a ford have none between them.
  /// Both ways, by ascending [Shore.near], then [Shore.far].
  late final List<Shore> shores;

  /// The landings across the water from [near], ascending; none where [near]
  /// is no [Shore.near].
  List<int> farFrom(int near) => _landings[near] ?? const [];

  final _landings = <int, List<int>>{};

  List<Shore> _shoresOf() {
    final shores = <Shore>[];
    final water = land.water, id = pieces.id;
    bool wet(int j) =>
        land.inside[j] &&
        land.height[j] < WorldLand.mountainFrom &&
        (water[j] == Water.river ||
            water[j] == Water.lake ||
            water[j] == Water.sea);
    for (var near = 0; near < walk.length; near++) {
      // No landing lies on the water of a raft.
      if (!walk[near] || afloat[near]) continue;
      final x = near % size, y = near ~/ size;
      // Ascending cells: up, left, right, down.
      for (final (dx, dy) in const [(0, -1), (-1, 0), (1, 0), (0, 1)]) {
        for (var k = 1; k <= People.raftSpan + 1; k++) {
          final cx = x + dx * k, cy = y + dy * k;
          if (cx < 0 || cy < 0 || cx >= size || cy >= size) break;
          final c = cy * size + cx;
          if (walk[c]) {
            if (k > 1 && !afloat[c] && id[c] != id[near]) {
              shores.add((near: near, far: c));
              (_landings[near] ??= []).add(c);
            }
            break;
          }
          if (!wet(c)) break;
        }
      }
    }
    return List.unmodifiable(shores);
  }

  /// Steps over [walk], side to side, from each cell to the nearest water
  /// people drink ([NatureMap.drinkable]): 0 on the water, a stream they
  /// stand in too, 1 on its bank; [NatureMap.unreached] where no way leads
  /// to it.
  late final List<int> drinkSteps;

  /// The stone to hand on rock ([Ground.rock]) and on land people walk
  /// beside rock or a mountain ([Ground.mountain]): full.
  static const rockStone = 1.0;

  /// The stone to hand as pebbles: in a stream ([Water.stream]), on land
  /// people walk beside a river or a stream, and on sand beside the sea; a
  /// quarter of [rockStone].
  static const pebbleStone = 0.25;

  /// How much stone lies to hand on [cell]: [rockStone], [pebbleStone] or
  /// none, side to side for what lies beside it; 0 off the map and off its
  /// inside ([WorldLand.inside]).
  double stoneAt(int cell) =>
      cell < 0 || cell >= _stone.length ? 0 : _stone[cell];

  late final Float64List _stone;

  Float64List _stoneOf() {
    final stone = Float64List(size * size);
    final inside = land.inside, ground = land.ground, water = land.water;
    bool rocky(int j) =>
        inside[j] && (ground[j] == Ground.rock || ground[j] == Ground.mountain);
    bool running(int j) =>
        inside[j] && (water[j] == Water.river || water[j] == Water.stream);
    bool sea(int j) => inside[j] && water[j] == Water.sea;
    for (var i = 0; i < stone.length; i++) {
      if (!inside[i] || afloat[i]) continue;
      final x = i % size;
      bool beside(bool Function(int j) what) =>
          (x > 0 && what(i - 1)) ||
          (x < size - 1 && what(i + 1)) ||
          (i >= size && what(i - size)) ||
          (i < size * (size - 1) && what(i + size));
      if (ground[i] == Ground.rock || (walk[i] && beside(rocky))) {
        stone[i] = rockStone;
      } else if (water[i] == Water.stream ||
          (walk[i] &&
              (beside(running) || (ground[i] == Ground.sand && beside(sea))))) {
        stone[i] = pebbleStone;
      }
    }
    return stone;
  }

  /// The bodies of the water people drink ([NatureMap.drinkable]), side
  /// to side: the piece [Pieces.id] of each cell of it, -1 off it. Read
  /// when first asked for.
  late final Pieces waters = _piecesOf(nature.drinkable);

  /// Whether cells [a] and [b] drink of the same water: some body of
  /// [waters] is within [round] cells of both, along each axis, as all the
  /// water within [round] steps of a cell is.
  bool sameWater(int a, int b, int round) {
    final near = _watersNear(a, round);
    return _watersNear(b, round).any(near.contains);
  }

  Set<int> _watersNear(int cell, int r) {
    final cx = cell % size, cy = cell ~/ size, id = waters.id;
    return {
      for (var y = math.max(0, cy - r); y <= math.min(size - 1, cy + r); y++)
        for (var x = math.max(0, cx - r); x <= math.min(size - 1, cx + r); x++)
          if (id[y * size + x] >= 0) id[y * size + x],
    };
  }

  /// How many maps of [waysTo] are kept: four for each of the most
  /// tribes ([People.tribesMost]), eight at least. Each tribe asks for the
  /// map to its camp every step, and its walkers for those to their
  /// goals: with eight kept, eight tribes pushed each other's camp maps
  /// out and counted them anew 33 to 183 times a year.
  static const waysKept = 4 * People.tribesMost > 8 ? 4 * People.tribesMost : 8;

  /// The maps [waysTo] keeps, the latest asked for last.
  final _ways = <(int, Uint16List)>[];

  /// The cells [waysTo] keeps a map of, the longest ago asked for first.
  @visibleForTesting
  List<int> get waysKeptFor => [for (final (at, _) in _ways) at];

  /// How many maps [waysTo] counted rather than found kept.
  @visibleForTesting
  int get waysCounted => _waysCounted;
  var _waysCounted = 0;

  /// Steps over [walk], side to side, from each cell to [cell]: 0 there,
  /// [NatureMap.unreached] where no way leads. [cell] itself need not be
  /// walked on: the way to the water ends beside it. The last [waysKept]
  /// maps asked for are kept.
  List<int> waysTo(int cell) {
    for (var k = _ways.length - 1; k >= 0; k--) {
      final (at, steps) = _ways[k];
      if (at != cell) continue;
      if (k != _ways.length - 1) _ways.add(_ways.removeAt(k));
      return steps.asUnmodifiableView();
    }
    _waysCounted++;
    final steps = _stepsFrom([cell]);
    _ways.add((cell, steps));
    if (_ways.length > waysKept) _ways.removeAt(0);
    return steps.asUnmodifiableView();
  }

  /// The cell people come in at, on the largest piece of [walk] that has a
  /// way to the water people drink, the first of equals: its cell on the
  /// edge of the map fewest [drinkSteps] from the water, the first of
  /// equals; where no way leads from its edge to the water, its first cell
  /// on the bank; never a ford, they come in on dry land. -1 on land with no
  /// water people drink. A piece a river cuts off is not taken for the whole
  /// land because it lies first.
  int arrivalCell() => _arrival;

  late final int _arrival = _findArrival();

  int _findArrival() {
    final watered = List.filled(pieces.cells.length, false);
    for (var i = 0; i < walk.length; i++) {
      if (walk[i] && drinkSteps[i] < NatureMap.unreached) {
        watered[pieces.id[i]] = true;
      }
    }
    var piece = -1;
    for (var k = 0; k < watered.length; k++) {
      if (watered[k] && (piece < 0 || pieces.cells[k] > pieces.cells[piece])) {
        piece = k;
      }
    }
    if (piece < 0) return -1;
    final edge = nature.edge;
    var best = -1, bank = -1;
    for (var i = 0; i < walk.length; i++) {
      if (pieces.id[i] != piece) continue;
      // They come in on dry land, not wading a ford or afloat on a raft.
      if (fords[i] || afloat[i]) continue;
      if (bank < 0 && drinkSteps[i] <= 1) bank = i;
      if (edge[i] &&
          drinkSteps[i] < NatureMap.unreached &&
          (best < 0 || drinkSteps[i] < drinkSteps[best])) {
        best = i;
      }
    }
    return best >= 0 ? best : bank;
  }

  Uint16List _drinkSteps() => _stepsFrom([
    for (var i = 0; i < walk.length; i++)
      if (nature.drinkable[i]) i,
  ]);

  /// Steps over [walk], side to side, from each cell to the nearest of
  /// [cells]: 0 on them, [NatureMap.unreached] where no way leads. Not
  /// kept, as [waysTo] keeps its maps.
  List<int> waysFrom(List<int> cells) => _stepsFrom(cells).asUnmodifiableView();

  /// Steps over [walk], side to side, from [sources] to every cell, onto
  /// the water of a raft only from its landings ([passes]).
  Uint16List _stepsFrom(List<int> sources) {
    final steps = Uint16List(size * size)..fillRange(0, size * size, _far);
    final queue = Int32List(size * size);
    var tail = 0;
    for (final s in sources) {
      steps[s] = 0;
      queue[tail++] = s;
    }
    // With no raft ready every step on the walk passes.
    final rafted = this.rafted;
    for (var head = 0; head < tail; head++) {
      final i = queue[head];
      final x = i % size, next = steps[i] + 1;
      // Off land onto land: no landing to ask.
      final bare = !afloat[i];
      void reach(int j) {
        if (walk[j] &&
            steps[j] > next &&
            (!rafted || bare && !afloat[j] || passes(i, j))) {
          steps[j] = next;
          queue[tail++] = j;
        }
      }

      if (x > 0) reach(i - 1);
      if (x < size - 1) reach(i + 1);
      if (i >= size) reach(i - size);
      if (i < size * (size - 1)) reach(i + size);
    }
    return steps;
  }

  /// The price of the way for news from [from] to each cell: a step onto a
  /// cell people walk costs 1, onto water they do not walk ([Water]) 3, and
  /// no other cell can be crossed. [NatureMap.unreached] where no way leads.
  /// Side to side, a cell's neighbours taken left, right, up, down.
  Int32List newsSteps(int from) {
    final cells = size * size;
    final cost = Int32List(cells)..fillRange(0, cells, _far);
    final water = land.water;
    int price(int j) => walk[j]
        ? 1
        : water[j] != Water.none
        ? 3
        : 0;
    // Buckets by price: a price is only ever 1 or 3 more than the last.
    final buckets = <List<int>>[
      [from],
    ];
    cost[from] = 0;
    for (var d = 0; d < buckets.length; d++) {
      for (var h = 0; h < buckets[d].length; h++) {
        final i = buckets[d][h];
        if (cost[i] != d) continue;
        final x = i % size;
        void reach(int j) {
          final p = price(j), next = d + p;
          if (p == 0 || next >= _far || cost[j] <= next) return;
          cost[j] = next;
          while (buckets.length <= next) {
            buckets.add([]);
          }
          buckets[next].add(j);
        }

        if (x > 0) reach(i - 1);
        if (x < size - 1) reach(i + 1);
        if (i >= size) reach(i - size);
        if (i < size * (size - 1)) reach(i + size);
      }
    }
    return cost;
  }

  static const _far = NatureMap.unreached;

  /// The pieces of [walk], side to side, numbered by their first cell.
  Pieces _piecesOf(List<bool> walk) {
    final id = List.filled(size * size, -1);
    final open = <bool>[];
    final count = <int>[];
    final edge = nature.edge;
    for (var s = 0; s < walk.length; s++) {
      if (!walk[s] || id[s] >= 0) continue;
      final piece = open.length;
      id[s] = piece;
      final queue = [s];
      var onEdge = false;
      for (var h = 0; h < queue.length; h++) {
        final i = queue[h];
        if (edge[i]) onEdge = true;
        final x = i % size;
        for (final j in [
          if (x > 0) i - 1,
          if (x < size - 1) i + 1,
          if (i >= size) i - size,
          if (i < size * (size - 1)) i + size,
        ]) {
          if (walk[j] && id[j] < 0) {
            id[j] = piece;
            queue.add(j);
          }
        }
      }
      open.add(onEdge);
      count.add(queue.length);
    }
    return Pieces.of(id: id, open: open, cells: count);
  }
}
