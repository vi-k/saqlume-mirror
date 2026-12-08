import 'dart:math' as math;

import '../preset.dart';
import '../world_land.dart';
import '../world_random.dart';

/// The map the land is grown on: its size, the shown rectangle, the noise
/// the land follows, the heights and the water as the parts of the generator
/// leave them, and the walks over the cells that the parts share.
///
/// Every part of the generator works on one grid and takes its chances from
/// the one [random], in the order the parts run.
final class LandGrid {
  /// Draws the noises from [random] in the order of the v4 sketch and sets
  /// out the map [n] cells across, showing a rectangle of shape [aspect].
  LandGrid(this.random, this.aspect, this.n)
    : cellCount = n * n,
      k = n / WorldLand.baseSize,
      sides = _sidesOf(n),
      ra = WorldLand.halfSizes(aspect, n).ra,
      rb = WorldLand.halfSizes(aspect, n).rb {
    // The same noises, drawn in the same order, as the v4 sketch.
    broad = LandNoise(random, 4);
    middle = LandNoise(random, 7);
    patches = LandNoise(random, 9);
    n3 = patches.cells(n);
    n4 = LandNoise(random, 11).cells(n);
    ridges = LandNoise(random, 3);
    for (var i = 0; i < cellCount; i++) {
      final u = this.u(i);
      final v = this.v(i);
      inside[i] = u.abs() <= shownRa && v.abs() <= shownRb;
      box[i] =
          u.abs() <= ra - far(0.7) &&
          v >= -(rb - far(1.6)) &&
          v <= rb - far(0.6);
      if (inside[i]) all.add(i);
    }
    for (final i in all) {
      edge[i] = sides[i].length < 4 || sides[i].any((k) => !inside[k]);
    }
  }

  /// The source of every chance in the land.
  final WorldRandom random;

  /// The shown rectangle's shape, width over height on screen.
  final double aspect;

  /// Cells along each side of the map, and all of them.
  final int n;

  /// All the cells of the map, [n] squared.
  final int cellCount;

  /// The map's size against [WorldLand.baseSize]: distances in the v4
  /// sketch grow by it, areas by its square.
  final double k;

  /// Neighbours of every cell that share a side with it.
  final List<List<int>> sides;

  /// Half sizes of the shown rectangle in `u = x - y` and
  /// `v = x + y - (n - 1)`.
  final double ra;

  /// See [ra].
  final double rb;

  /// How far in `u` the cells the screen shows reach from the middle: the
  /// shown rectangle and a margin round it.
  late final shownRa = ra + far(1.2);

  /// How far in `v` the cells the screen shows reach; see [shownRa].
  late final shownRb = rb + far(1.2);

  /// Cells the screen shows.
  late final inside = List.filled(cellCount, false);

  /// Where feet may go in the v4 sketch: the screen less a margin. Lakes
  /// stay within it.
  late final box = List.filled(cellCount, false);

  /// Raw height from the noise; only its order counts.
  late final hv = List.filled(cellCount, 0.0);

  /// 0 to 1: the rank of the height, lowered under water.
  late final elev = List.filled(cellCount, 0.0);

  /// Height of each cell in steps, 0 to 7.
  late final height = List.filled(cellCount, 0);

  /// Whether each cell is a mountain.
  late final mountain = List.filled(cellCount, false);

  /// The water on each cell.
  late final water = List.filled(cellCount, Water.none);

  /// Dry cells a river floods and leaves silt on.
  late final silt = List.filled(cellCount, false);

  /// The order the water comes in, as [order] fills it.
  final waterOrder = <int>[];
  late final _ordered = List.filled(cellCount, false);

  /// Inside cells in index order.
  final all = <int>[];

  /// Inside cells on the edge of the shown land: beside an outside cell or
  /// on the border of the grid. Water that runs off the land ends here.
  late final edge = List.filled(cellCount, false);

  /// Broad smooth noise, four bumps across the map: the lie of the land.
  late final LandNoise broad;

  /// Smooth noise, seven bumps across the map: hills on the land.
  late final LandNoise middle;

  /// Smooth noise, nine bumps across the map, of which [n3] is drawn: it
  /// shapes coasts and woods.
  late final LandNoise patches;

  /// Smooth noise, three bumps across the map, whose middle values make
  /// the crests of ridges.
  late final LandNoise ridges;

  /// Smooth noise over the cells that shapes islands and woods.
  late final List<double> n3;

  /// Smooth noise over the cells that bends the way water takes.
  late final List<double> n4;

  /// The cell's place across the screen: `x - y`.
  double u(int i) => (i % n - i ~/ n).toDouble();

  /// The cell's place down the screen: `x + y - (n - 1)`.
  double v(int i) => (i % n + i ~/ n - (n - 1)).toDouble();

  /// The straight distance between cells [a] and [b], in cells.
  double distance(int a, int b) {
    final dx = a % n - b % n;
    final dy = a ~/ n - b ~/ n;
    return math.sqrt(dx * dx + dy * dy);
  }

  /// A distance or length of the v4 sketch, [cells] on its map, on this one.
  double far(double cells) => cells * k;

  /// [far] in whole cells.
  int len(int cells) => (cells * k).round();

  /// An area of the v4 sketch, [cells] on its map, in cells of this one.
  int area(int cells) => (cells * k * k).round();

  /// A count from [low] to [high] of the v4 sketch, both grown with the map
  /// by [scale]; draws one number, as the sketch did.
  int between(int low, int high, int Function(int) scale) {
    final from = scale(low);
    return from + random.nextInt(scale(high) - from + 1);
  }

  /// A preset's lengths, given for [WorldLand.newSize], on this map.
  double get presetScale => n / WorldLand.newSize;

  /// The inside of this map against the inside of a new map at 16:10: a
  /// preset's counts, given for that map, grow by it.
  double get landScale => all.length / _newInside;

  /// How many there are of something of which a new map at 16:10 has
  /// [span]: both ends grown by [landScale], rounded, and never below one
  /// where the span starts at one or more; draws one number.
  int count(Span span) {
    final low = _scaled(span.low);
    final high = math.max(low, _scaled(span.high));
    return low + random.nextInt(high - low + 1);
  }

  /// The most [count] gives for [span] on this map, drawing nothing.
  int countMost(Span span) => math.max(_scaled(span.low), _scaled(span.high));

  int _scaled(int count) =>
      count <= 0 ? 0 : math.max(1, (count * landScale).round());

  /// How many there are of something that belongs to one feature rather
  /// than to the land, such as the arms of one delta or the hot springs of
  /// one volcano: a number from [span] as it is, whatever the map; draws
  /// one number.
  int countOfOne(Span span) =>
      span.low + random.nextInt(span.high - span.low + 1);

  /// An area of a preset, [cells] on a new map, in cells of this one; at
  /// least one.
  int presetArea(int cells) =>
      math.max(1, (cells * presetScale * presetScale).round());

  /// A size from [span] cells on a new map, grown with this one as
  /// [presetArea] grows it; draws one number.
  int presetSize(Span span) {
    final low = presetArea(span.low);
    final high = math.max(low, presetArea(span.high));
    return low + random.nextInt(high - low + 1);
  }

  /// Inside cells of a new map at 16:10.
  static final int _newInside = () {
    const n = WorldLand.newSize;
    final (:ra, :rb) = WorldLand.halfSizes(WorldLand.defaultAspect, n);
    final rim = 1.2 * n / WorldLand.baseSize;
    var count = 0;
    for (var i = 0; i < n * n; i++) {
      final u = i % n - i ~/ n;
      final v = i % n + i ~/ n - (n - 1);
      if (u.abs() <= ra + rim && v.abs() <= rb + rim) count++;
    }
    return count;
  }();

  /// Whether [i] is on the screen and not a mountain.
  bool open(int i) => inside[i] && !mountain[i];

  /// [cells] sorted by raw height, lowest first.
  List<int> rank(Iterable<int> cells) => cells.toList()
    ..sort((a, b) {
      final byHeight = hv[a].compareTo(hv[b]);
      return byHeight != 0 ? byHeight : a.compareTo(b);
    });

  /// Whether [i] is open ground with no water on it.
  bool dry(int i) => open(i) && water[i] == Water.none;

  /// Puts water of [kind] on cell [i] and lowers the cell under it.
  void pour(int i, Water kind) {
    water[i] = kind;
    switch (kind) {
      case Water.sea || Water.lake:
        height[i] = 0;
        elev[i] = 0;
      case Water.river || Water.stream:
        height[i] = math.min(height[i], 1);
        elev[i] = math.min(elev[i], 0.25);
      case Water.spring || Water.hotSpring || Water.marsh || Water.none:
        break;
    }
  }

  /// Adds [cells] to the order the water comes in, skipping cells already
  /// in it.
  void order(Iterable<int> cells) {
    for (final i in cells) {
      if (_ordered[i]) continue;
      _ordered[i] = true;
      waterOrder.add(i);
    }
  }

  /// Steps from [sources] to every cell, going side to side through cells
  /// [through] lets in; -1 where it does not reach.
  List<int> steps(Iterable<int> sources, bool Function(int) through) {
    final steps = List.filled(cellCount, -1);
    final queue = <int>[];
    for (final s in sources) {
      if (steps[s] >= 0) continue;
      steps[s] = 0;
      queue.add(s);
    }
    for (var k = 0; k < queue.length; k++) {
      for (final j in sides[queue[k]]) {
        if (steps[j] < 0 && through(j)) {
          steps[j] = steps[queue[k]] + 1;
          queue.add(j);
        }
      }
    }
    return steps;
  }

  /// Steps from the mountains to every cell; -1 everywhere on a land with
  /// none.
  List<int> fromMountains() => steps([
    for (var i = 0; i < cellCount; i++)
      if (mountain[i]) i,
  ], (_) => true);

  /// Cells of [kind] joined to [start], in the order water spreads through
  /// them from it.
  List<int> spread(int start, Water kind) {
    final away = steps([start], (j) => water[j] == kind);
    final cells = [
      for (var i = 0; i < cellCount; i++)
        if (away[i] >= 0) i,
    ];
    return cells..sort((a, b) {
      final bySteps = away[a].compareTo(away[b]);
      return bySteps != 0 ? bySteps : a.compareTo(b);
    });
  }

  /// Water rising from [seed]: it spills into the lowest cell on its rim
  /// that [allowed] lets in until it covers [want] cells. With [round] the
  /// distance from the seed, against the reach of [want] cells, counts as
  /// that much height, so the water keeps rounder than the valleys.
  ///
  /// The v4 sketch grew its lake with a height threshold and could loop
  /// forever on a rim with nothing low enough; spilling into the lowest rim
  /// cell always ends.
  List<int> flood(
    int seed,
    int want,
    bool Function(int) allowed, {
    double round = 0,
  }) {
    final reach = math.sqrt(want / math.pi) + 1;
    final taken = List.filled(cellCount, false);
    final body = [seed];
    taken[seed] = true;
    final rim = CostQueue();
    void around(int c) {
      for (final k in sides[c]) {
        if (taken[k] || !allowed(k)) continue;
        rim.add(
          round == 0 ? hv[k] : hv[k] + round * distance(seed, k) / reach,
          k,
        );
      }
    }

    around(seed);
    while (body.length < want && !rim.isEmpty) {
      final (_, c) = rim.removeFirst();
      if (taken[c]) continue;
      taken[c] = true;
      body.add(c);
      around(c);
    }
    return body;
  }

  /// The cheapest way from any of [from] to a cell [done] accepts, through
  /// cells [passable] lets in; empty if there is none. Climbing costs,
  /// noise bends the way, and running beside water costs more; so does
  /// entering a cell by what [toll] asks for it.
  List<int> path(
    Iterable<int> from,
    bool Function(int) done,
    bool Function(int) passable, {
    double Function(int)? toll,
  }) {
    final cost = List.filled(cellCount, double.infinity);
    final prev = List.filled(cellCount, -1);
    final queue = CostQueue();
    for (final f in from) {
      cost[f] = 0;
      queue.add(0, f);
    }
    while (!queue.isEmpty) {
      final (c0, c) = queue.removeFirst();
      if (c0 > cost[c]) continue;
      if (done(c)) {
        final way = <int>[];
        for (var p = c; p >= 0; p = prev[p]) {
          way.add(p);
        }
        return way.reversed.toList();
      }
      for (final k in sides[c]) {
        if (!passable(k)) continue;
        var next =
            cost[c] +
            1 +
            height[k] * 1.5 +
            n4[k] * 3 +
            (besideFlow(k) ? _besideFlowCost : 0);
        if (toll != null) next += toll(k);
        if (next < cost[k]) {
          cost[k] = next;
          prev[k] = c;
          queue.add(next, k);
        }
      }
    }
    return const [];
  }

  /// What a dry step beside running water adds: more than any step into
  /// water can cost (1 + 1 * 1.5 + 3), so new water falls into old water
  /// instead of running alongside it two cells wide.
  static const _besideFlowCost = 6.0;

  /// Whether [i] is dry ground beside a river or a stream.
  bool besideFlow(int i) =>
      water[i] == Water.none &&
      sides[i].any((k) => water[k] == Water.river || water[k] == Water.stream);

  /// Open dry cells beside a mountain: where water comes down.
  bool foot(int i) =>
      open(i) &&
      box[i] &&
      water[i] == Water.none &&
      sides[i].any((k) => mountain[k]);

  /// Members of the largest patch of open dry cells joined side to side.
  List<bool> largestDry() {
    final seen = List.filled(cellCount, false);
    var best = const <int>[];
    for (final s in all) {
      if (seen[s] || !dry(s)) continue;
      seen[s] = true;
      final patch = [s];
      for (var k = 0; k < patch.length; k++) {
        for (final j in sides[patch[k]]) {
          if (!seen[j] && dry(j)) {
            seen[j] = true;
            patch.add(j);
          }
        }
      }
      if (patch.length > best.length) best = patch;
    }
    final member = List.filled(cellCount, false);
    for (final i in best) {
      member[i] = true;
    }
    return member;
  }

  /// Picks up to [count] cells from [pool], each at least [apart] from the
  /// ones picked before.
  List<int> pickApart(List<int> pool, int count, double apart) {
    final picked = <int>[];
    while (picked.length < count) {
      final left = [
        for (final i in pool)
          if (picked.every((p) => distance(i, p) >= apart)) i,
      ];
      if (left.isEmpty) break;
      picked.add(left[random.nextInt(left.length)]);
    }
    return picked;
  }

  /// Whether no cell within [reach] cells of [i], counting corners, has an
  /// id in [idOf] other than [except]; -1 in [idOf] is no id.
  bool clearAround(int i, List<int> idOf, int reach, {int except = -1}) {
    final x = i % n;
    final y = i ~/ n;
    for (var dy = -reach; dy <= reach; dy++) {
      for (var dx = -reach; dx <= reach; dx++) {
        final cx = x + dx;
        final cy = y + dy;
        if (cx < 0 || cy < 0 || cx >= n || cy >= n) continue;
        final id = idOf[cy * n + cx];
        if (id >= 0 && id != except) return false;
      }
    }
    return true;
  }
}

/// Neighbours of every cell that share a side with it, for each map size
/// asked for so far.
final Map<int, List<List<int>>> _sidesOfSize = {};

/// The cells beside each cell of a map [n] across, side to side, cached by
/// [n].
List<List<int>> _sidesOf(int n) =>
    _sidesOfSize[n] ??= List.generate(n * n, (i) {
      final x = i % n;
      final y = i ~/ n;
      return List<int>.unmodifiable([
        if (x > 0) i - 1,
        if (x < n - 1) i + 1,
        if (y > 0) i - n,
        if (y < n - 1) i + n,
      ]);
    }, growable: false);

/// [total] shared by [weights], each share kept from [least] to [most];
/// what one cannot hold goes to the others.
List<int> shareOut(int total, List<double> weights, int least, int most) {
  final sizes = List.filled(weights.length, 0);
  final fixed = List.filled(weights.length, false);
  var left = total;
  for (var round = 0; round <= weights.length; round++) {
    final open = [
      for (var k = 0; k < sizes.length; k++)
        if (!fixed[k]) k,
    ];
    if (open.isEmpty) break;
    final weight = open.fold(0.0, (sum, k) => sum + weights[k]);
    var settled = false;
    for (final k in open) {
      final want = (left * weights[k] / weight).round();
      if (want > most || want < least) {
        sizes[k] = want > most ? most : least;
        fixed[k] = true;
        left -= sizes[k];
        settled = true;
      }
    }
    if (!settled) {
      for (final k in open) {
        sizes[k] = (left * weights[k] / weight).round();
      }
      break;
    }
  }
  return sizes;
}

/// [cells] by [score], highest first, ties by cell index; [score] is asked
/// once for each cell, in the order of [cells].
List<int> ranked(List<int> cells, double Function(int) score) {
  final scores = [for (final i in cells) score(i)];
  final order = List.generate(cells.length, (k) => k)
    ..sort((a, b) {
      final byScore = scores[b].compareTo(scores[a]);
      return byScore != 0 ? byScore : cells[a].compareTo(cells[b]);
    });
  return [for (final k in order) cells[k]];
}

/// Smooth value noise over a `grid` by `grid` lattice of random numbers.
final class LandNoise {
  /// A noise over a lattice of [_grid] cells a side, its values drawn from
  /// [random].
  LandNoise(WorldRandom random, this._grid)
    : _values = List.generate(
        (_grid + 1) * (_grid + 1),
        (_) => random.next(),
        growable: false,
      );

  final int _grid;
  final List<double> _values;

  /// The noise at `(x, y)`, both in `[0, 1]`.
  double at(double x, double y) {
    final gx = x.clamp(0.0, 0.9999) * _grid;
    final gy = y.clamp(0.0, 0.9999) * _grid;
    final ix = gx.floor();
    final iy = gy.floor();
    var tx = gx - ix;
    var ty = gy - iy;
    tx = tx * tx * (3 - 2 * tx);
    ty = ty * ty * (3 - 2 * ty);
    final s = _grid + 1;
    final a = _values[iy * s + ix];
    final b = _values[iy * s + ix + 1];
    final c = _values[(iy + 1) * s + ix];
    final d = _values[(iy + 1) * s + ix + 1];
    return a + (b - a) * tx + (c - a) * ty + (a - b - c + d) * tx * ty;
  }

  /// The noise at every cell of a map [n] cells across.
  List<double> cells(int n) => List.generate(
    n * n,
    (i) => at((i % n) / n, (i ~/ n) / n),
    growable: false,
  );
}

/// A binary heap of cells by cost, the cheapest first; equal costs go by
/// cell index, so the order never depends on how the heap was filled.
final class CostQueue {
  final _costs = <double>[];
  final _cells = <int>[];

  /// Whether no cell is waiting.
  bool get isEmpty => _cells.isEmpty;

  /// Adds [cell] with [cost].
  void add(double cost, int cell) {
    _costs.add(cost);
    _cells.add(cell);
    var k = _cells.length - 1;
    while (k > 0) {
      final parent = (k - 1) >> 1;
      if (!_before(k, parent)) break;
      _swap(k, parent);
      k = parent;
    }
  }

  /// Takes the cheapest cell out; returns its cost and the cell.
  (double, int) removeFirst() {
    final top = (_costs[0], _cells[0]);
    final lastCost = _costs.removeLast();
    final lastCell = _cells.removeLast();
    if (_cells.isNotEmpty) {
      _costs[0] = lastCost;
      _cells[0] = lastCell;
      var k = 0;
      while (true) {
        final left = 2 * k + 1;
        if (left >= _cells.length) break;
        var child = left;
        if (left + 1 < _cells.length && _before(left + 1, left)) {
          child = left + 1;
        }
        if (!_before(child, k)) break;
        _swap(k, child);
        k = child;
      }
    }
    return top;
  }

  bool _before(int a, int b) =>
      _costs[a] < _costs[b] ||
      (_costs[a] == _costs[b] && _cells[a] < _cells[b]);

  void _swap(int a, int b) {
    final cost = _costs[a];
    _costs[a] = _costs[b];
    _costs[b] = cost;
    final cell = _cells[a];
    _cells[a] = _cells[b];
    _cells[b] = cell;
  }
}
