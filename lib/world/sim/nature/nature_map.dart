import '../world_land.dart';
import 'species.dart';

/// The land of a world as its nature sees it, fixed for the world's life:
/// where the land, the water and the edge of the map are, how many steps
/// each cell is from the water and from the edge, and the pieces the land
/// falls into for animals that swim so far.
///
/// Every list holds one entry per cell, [size] squared of them, in the order
/// of [WorldLand]'s lists. The lists cannot be changed.
final class NatureMap {
  /// Reads the nature map off [land].
  NatureMap(WorldLand land) : size = land.size {
    final cells = size * size;
    final isLand = [for (var i = 0; i < cells; i++) land.walkable(i)];
    final isSea = [
      for (var i = 0; i < cells; i++)
        land.inside[i] && land.water[i] == Water.sea,
    ];
    final isFresh = [
      for (var i = 0; i < cells; i++)
        land.inside[i] &&
            switch (land.water[i]) {
              Water.lake ||
              Water.river ||
              Water.stream ||
              Water.spring ||
              Water.hotSpring => true,
              Water.none || Water.sea || Water.marsh => false,
            },
    ];
    final isEdge = [
      for (var i = 0; i < cells; i++)
        land.inside[i] &&
            (_sides(i).length < 4 || _sides(i).any((k) => !land.inside[k])),
    ];
    this.land = List.unmodifiable(isLand);
    inside = List.unmodifiable(land.inside);
    sea = List.unmodifiable(isSea);
    fresh = List.unmodifiable(isFresh);
    river = List.unmodifiable([
      for (var i = 0; i < cells; i++)
        land.inside[i] && land.water[i] == Water.river,
    ]);
    drinkable = List.unmodifiable([
      for (var i = 0; i < cells; i++)
        isFresh[i] && land.water[i] != Water.hotSpring,
    ]);
    coast = List.unmodifiable([
      for (var i = 0; i < cells; i++)
        isLand[i] && _around(i).any((k) => isSea[k]),
    ]);
    edge = List.unmodifiable(isEdge);
    waterSteps = List.unmodifiable(
      _steps([
        for (var i = 0; i < cells; i++)
          if (isFresh[i] || isSea[i]) i,
      ], (_) => true),
    );
    edgeSteps = List.unmodifiable(
      _steps([
        for (var i = 0; i < cells; i++)
          if (isLand[i] && isEdge[i]) i,
      ], (k) => isLand[k]),
    );
    sideEdgeSteps = List.unmodifiable(
      _steps(
        [
          for (var i = 0; i < cells; i++)
            if (isLand[i] && isEdge[i]) i,
        ],
        (k) => isLand[k],
        sides: true,
      ),
    );
    bool open(int k) => isLand[k] || isFresh[k] || isSea[k];
    seaEdgeSteps = List.unmodifiable(
      _steps(
        [
          for (var i = 0; i < cells; i++)
            if (isEdge[i] && open(i)) i,
        ],
        (k) => land.inside[k] && open(k),
        sides: true,
      ),
    );
  }

  /// The steps of [waterSteps] and [edgeSteps] to a cell they never reach,
  /// as the sketch has them: more than any map is across, so that "within
  /// so many steps" is never true of it.
  static const unreached = 999;

  /// Cells along each side of the map.
  final int size;

  /// Where feet can stand: [WorldLand.walkable], the marsh among it.
  late final List<bool> land;

  /// The cells the screen shows, [WorldLand.inside]: off them lies the
  /// land beyond the edge, where animals leave to.
  late final List<bool> inside;

  /// Fresh water: lakes, rivers, streams, springs and hot springs. The
  /// marsh is land, not water.
  late final List<bool> fresh;

  /// The sea.
  late final List<bool> sea;

  /// Rivers, streams aside: what the crocodile is counted by.
  late final List<bool> river;

  /// The fresh water animals drink: [fresh] but the hot springs. They
  /// drink the sea too, as in the sketch (R11 in
  /// `docs/records/2026-10-27-world-nature-report.md`).
  late final List<bool> drinkable;

  /// Land beside the sea, corners too.
  late final List<bool> coast;

  /// The edge of the map, where animals come from and go to: inside cells
  /// with a side on a cell outside or off the map, land or not.
  late final List<bool> edge;

  /// Steps to the nearest water, fresh or sea, corners too and through
  /// anything: 0 on the water, 1 on the bank; [unreached] on a map with no
  /// water.
  late final List<int> waterSteps;

  /// Steps over the land, corners too, to the nearest land on the [edge]:
  /// 0 there, [unreached] off the land and on land cut off from the edge.
  late final List<int> edgeSteps;

  /// Steps over the land, side to side, to the nearest land on the [edge],
  /// as [edgeSteps] without the corners: the way out of those leaving by
  /// land, who step along a side at a time. [unreached] also on land
  /// joined to the edge only at a corner.
  late final List<int> sideEdgeSteps;

  /// Steps over land and water, side to side, to the nearest cell on the
  /// [edge] that is not a mountain: 0 there, [unreached] on the mountains
  /// and where they shut the way. The way out of those that cross the sea
  /// ([Species.seaSwim]).
  late final List<int> seaEdgeSteps;

  final _pieces = <int, Pieces>{};

  /// The pieces the land falls into for animals that swim [swim] cells:
  /// land joined side to side, or across at most [swim] cells of water,
  /// fresh or sea, in a straight line; mountains and the map beyond the
  /// screen are swum over by none. One piece over the whole map for those
  /// that cross the sea ([Species.seaSwim] and more). The same object for
  /// the same [swim].
  Pieces piecesFor(int swim) => _pieces[swim] ??= _piecesFor(swim);

  Pieces _piecesFor(int swim) {
    final cells = size * size;
    if (swim >= Species.seaSwim) {
      return Pieces._(
        id: List.filled(cells, 0),
        open: const [true],
        cells: [land.where((l) => l).length],
      );
    }
    final id = List.filled(cells, -1);
    final open = <bool>[];
    final count = <int>[];
    const directions = [(1, 0), (-1, 0), (0, 1), (0, -1)];
    for (var s = 0; s < cells; s++) {
      if (!land[s] || id[s] >= 0) continue;
      final piece = open.length;
      id[s] = piece;
      final queue = [s];
      var onEdge = false;
      for (var h = 0; h < queue.length; h++) {
        final j = queue[h];
        if (edge[j]) onEdge = true;
        final x = j % size, y = j ~/ size;
        for (final (dx, dy) in directions) {
          for (var k = 1; k <= swim + 1; k++) {
            final a = x + dx * k, b = y + dy * k;
            if (a < 0 || b < 0 || a >= size || b >= size) break;
            final t = b * size + a;
            if (!land[t]) {
              // Only water is swum over: a ridge parts two valleys.
              if (fresh[t] || sea[t]) continue;
              break;
            }
            if (id[t] < 0) {
              id[t] = piece;
              queue.add(t);
            }
            break;
          }
        }
      }
      open.add(onEdge);
      count.add(queue.length);
    }
    return Pieces._(id: id, open: open, cells: count);
  }

  /// The cells beside [i], side to side; off the map left out.
  List<int> _sides(int i) {
    final x = i % size, y = i ~/ size;
    return [
      if (x > 0) i - 1,
      if (x < size - 1) i + 1,
      if (y > 0) i - size,
      if (y < size - 1) i + size,
    ];
  }

  /// The cells round [i], corners too; off the map left out.
  List<int> _around(int i) {
    final x = i % size, y = i ~/ size;
    return [
      for (final (dx, dy) in _eight)
        if (x + dx >= 0 && y + dy >= 0 && x + dx < size && y + dy < size)
          (y + dy) * size + x + dx,
    ];
  }

  /// Steps from [sources] to every cell, corners too or, where [sides],
  /// side to side only, through cells [through] lets in; [unreached] where
  /// the walk does not come.
  List<int> _steps(
    List<int> sources,
    bool Function(int) through, {
    bool sides = false,
  }) {
    final steps = List.filled(size * size, unreached);
    for (final s in sources) {
      steps[s] = 0;
    }
    final queue = List.of(sources);
    for (var h = 0; h < queue.length; h++) {
      final i = queue[h];
      for (final j in sides ? _sides(i) : _around(i)) {
        if (through(j) && steps[j] > steps[i] + 1) {
          steps[j] = steps[i] + 1;
          queue.add(j);
        }
      }
    }
    return steps;
  }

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

/// The pieces the land falls into for animals that swim so far: each feeds
/// its own animals, and only an [open] piece, one with land on the edge of
/// the map, takes newcomers. Pieces are numbered in the order of their
/// first cell.
final class Pieces {
  Pieces._({
    required List<int> id,
    required List<bool> open,
    required List<int> cells,
  }) : id = List.unmodifiable(id),
       open = List.unmodifiable(open),
       cells = List.unmodifiable(cells),
       largest = _largest(cells);

  /// Pieces counted over another walk than the animals', as people count
  /// theirs: the piece [id] of each cell, -1 off it, and of each piece
  /// whether it is [open] and how many [cells] it has.
  factory Pieces.of({
    required List<int> id,
    required List<bool> open,
    required List<int> cells,
  }) => Pieces._(id: id, open: open, cells: cells);

  /// The piece of each cell; -1 off the land. For the animals that cross
  /// the sea every cell, water too, is in piece 0.
  final List<int> id;

  /// Whether each piece has land on the edge of the map.
  final List<bool> open;

  /// How many land cells each piece has.
  final List<int> cells;

  /// The piece with the most cells, the first of equals; -1 on a map with
  /// no land, but for the animals that cross the sea piece 0 there too,
  /// of no cells.
  final int largest;

  static int _largest(List<int> cells) {
    var best = -1;
    for (var k = 0; k < cells.length; k++) {
      if (best < 0 || cells[k] > cells[best]) best = k;
    }
    return best;
  }
}
