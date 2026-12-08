import 'preset.dart';
import 'start_conditions.dart';

/// What dry ground a cell is. Written to disk by case name.
enum Ground {
  meadow,
  sand,
  rock,
  mountain,

  /// A mountain with no stone in it. No land is laid with it any more:
  /// the case stays so that its name still reads.
  earthHill,

  /// Volcanic ash.
  ash,

  /// Silt left by a river.
  silt,
}

/// What water stands on a cell. Written to disk by case name.
enum Water {
  none,
  sea,
  lake,
  river,
  stream,
  spring,

  /// Wet ground that feet can cross.
  marsh,

  /// A spring of hot water.
  hotSpring,
}

/// Ore hidden under a cell and the way it lies there. Written to disk as
/// `"<ore>.<kind>"`.
final class Deposit {
  const Deposit(this.ore, this.kind);

  /// Reads a deposit written by [toJson]; throws on a name it does not know.
  factory Deposit.fromJson(String text) {
    final parts = text.split('.');
    if (parts.length != 2) throw FormatException('not a deposit', text);
    return Deposit(
      Ore.values.byName(parts[0]),
      DepositKind.values.byName(parts[1]),
    );
  }

  /// The ore in the ground.
  final Ore ore;

  /// How the ore lies.
  final DepositKind kind;

  /// The deposit as written to disk.
  String toJson() => '${ore.name}.${kind.name}';

  @override
  bool operator ==(Object other) =>
      other is Deposit && other.ore == ore && other.kind == kind;

  @override
  int get hashCode => Object.hash(ore, kind);

  @override
  String toString() => toJson();
}

/// The land of a world: what lies on each cell of the map, and the order in
/// which creation shows it.
///
/// Every list holds one entry per cell, [size] squared of them, the cell at
/// `(x, y)` at index `y * size + x`. Cells outside [inside] are never shown
/// and hold nothing. A cell under water keeps [Ground.sand] as its bed, a
/// marsh [Ground.meadow]. The lists cannot be changed.
final class WorldLand {
  WorldLand({
    required List<bool> inside,
    required List<int> height,
    required List<Ground> ground,
    required List<Water> water,
    required List<bool> snow,
    required List<double> timber,
    required List<double> fruit,
    required List<double> grassMax,
    required List<Tree?> tree,
    required List<Deposit?> deposit,
    required List<int> riseOrder,
    required List<int> waterOrder,
    required List<double> greenStart,
    double aspect = defaultAspect,
    this.size = baseSize,
  }) : aspect = shownAspect(aspect),
       inside = _cells(inside, 'inside', size),
       height = _cells(height, 'height', size),
       ground = _cells(ground, 'ground', size),
       water = _cells(water, 'water', size),
       snow = _cells(snow, 'snow', size),
       timber = _cells(timber, 'timber', size),
       fruit = _cells(fruit, 'fruit', size),
       grassMax = _cells(grassMax, 'grassMax', size),
       tree = _cells(tree, 'tree', size),
       deposit = _cells(deposit, 'deposit', size),
       riseOrder = List.unmodifiable(riseOrder),
       waterOrder = List.unmodifiable(waterOrder),
       greenStart = _cells(greenStart, 'greenStart', size);

  /// Reads land written by [toJson].
  factory WorldLand.fromJson(Map<String, Object?> json) {
    List<Object?> list(String key) => json[key]! as List<Object?>;
    List<double> doubles(String key) => [
      for (final v in list(key)) (v! as num).toDouble(),
    ];
    List<int> ints(String key) => [for (final v in list(key)) v! as int];
    List<bool> bools(String key) => [for (final v in list(key)) v! as bool];

    return WorldLand(
      inside: bools('inside'),
      height: ints('height'),
      ground: [
        for (final v in list('ground')) Ground.values.byName(v! as String),
      ],
      water: [for (final v in list('water')) Water.values.byName(v! as String)],
      snow: bools('snow'),
      timber: doubles('timber'),
      fruit: doubles('fruit'),
      grassMax: doubles('grassMax'),
      tree: [
        for (final v in list('tree'))
          v == null ? null : Tree.values.byName(v as String),
      ],
      deposit: [
        for (final v in list('deposit'))
          v == null ? null : Deposit.fromJson(v as String),
      ],
      riseOrder: ints('riseOrder'),
      waterOrder: ints('waterOrder'),
      greenStart: doubles('greenStart'),
      // Worlds written before the shape followed the page are all 16:10.
      aspect: (json['aspect'] as num?)?.toDouble() ?? defaultAspect,
      // Worlds written before the size could change are all 52 across.
      size: json['size'] as int? ?? baseSize,
    );
  }

  /// Cells along each side of the map of the v4 sketch, and of every world
  /// written before the size could change. The generator's distances and
  /// counts are set for it and scale with a land's [size] against it.
  static const baseSize = 52;

  /// Cells along each side of the map of a new world: twice [baseSize], so
  /// that the same page shows everything half as large and four times the
  /// land.
  static const newSize = 104;

  /// The shape of the shown rectangle when none is given: 16:10.
  static const defaultAspect = 1.6;

  /// The narrowest and the widest shape a new world takes; a page beyond
  /// them shows the map with margins.
  static const minAspect = 0.6;
  static const maxAspect = 3.0;

  /// The [height] from which land is mountain, whatever lies on it: stone,
  /// earth or, on the volcano's cone, ash and lava.
  static const mountainFrom = 4;

  /// [ra] and [rb] together on a land of [baseSize], the same for every
  /// shape: `22 + 27.5`, as in the 16:10 rectangle of the v4 sketch. A land
  /// of another size scales it with its size.
  static const _halfSum = 49.5;

  /// The shape a world takes for a page of [aspect], width over height:
  /// held between [minAspect] and [maxAspect] and rounded to two decimals,
  /// so that a world read back from disk derives the very same half sizes.
  static double shownAspect(double aspect) => _hundredths(aspect) / 100;

  /// Half sizes of the shown rectangle of [aspect] on a land [size] cells
  /// across, in `u = x - y` and `v = x + y - (size - 1)`, counted between
  /// cell centres: `(22, 27.5)` for 16:10 at [baseSize], twice that at
  /// [newSize]. On screen the rectangle is `2 * ra / rb` times as wide as it
  /// is tall.
  static ({double ra, double rb}) halfSizes(double aspect, int size) {
    // In hundredths, so that 16:10 comes out as exactly 22 and 27.5.
    final h = _hundredths(aspect);
    final sum = _halfSum * size / baseSize;
    return (ra: sum * h / (200 + h), rb: sum * 200 / (200 + h));
  }

  static int _hundredths(double aspect) => aspect.isNaN
      ? (defaultAspect * 100).round()
      : (aspect.clamp(minAspect, maxAspect) * 100).round();

  /// The shown rectangle's width over its height on screen, as the page was
  /// when the world was created; see [shownAspect].
  final double aspect;

  /// Cells along each side of the map: [baseSize] for worlds written before
  /// the size could change, [newSize] for a new one.
  final int size;

  /// Half the shown rectangle's size in `u = x - y`; see [halfSizes].
  double get ra => halfSizes(aspect, size).ra;

  /// Half the shown rectangle's size in `v = x + y - (size - 1)`; see
  /// [halfSizes].
  double get rb => halfSizes(aspect, size).rb;

  /// Cells the screen shows: a rectangle cut out of the isometric diamond.
  final List<bool> inside;

  /// How high the cell stands, 0 to 7; mountains are 4 and up.
  final List<int> height;

  final List<Ground> ground;
  final List<Water> water;
  final List<bool> snow;

  /// Wood for building that stands on the cell, 0 to 12.
  final List<double> timber;

  /// Fruit the cell bears, 0 to 6: fruit trees and berry bushes.
  final List<double> fruit;

  /// The most grass the cell can carry, 0 to 1.
  final List<double> grassMax;

  /// The species of the tree on the cell; null where there is none, and on
  /// a berry bush without a tree.
  final List<Tree?> tree;

  /// Ore hidden under the cell; never drawn.
  final List<Deposit?> deposit;

  /// Cells that rise out of the water at creation, lowest first: every inside
  /// cell but the sea, the beds of lakes and rivers among them.
  final List<int> riseOrder;

  /// Water cells in the order the water comes to them; each one once. The
  /// sea is not among them: it is there from the start, and the whole of it
  /// is wet once the land has risen.
  final List<int> waterOrder;

  /// When in the greening a cell starts to turn green, 0 to 0.75 of the
  /// phase; cells by the water go first.
  final List<double> greenStart;

  /// Whether feet can stand on the cell: inside, below the mountains, not
  /// water (a marsh is crossed on foot).
  bool walkable(int i) =>
      inside[i] &&
      (water[i] == Water.none || water[i] == Water.marsh) &&
      height[i] < mountainFrom;

  /// A new land that is this one with the water and the ground of the named
  /// cells (index to what it becomes) changed; this land stays as it was.
  /// Heights stay: the sea and the land that rises out of it are both 0.
  ///
  /// [waterOrder] follows the water: a cell that stops being water leaves
  /// it, a cell that becomes water other than sea joins its end, in index
  /// order. A cell that was sea and is not any more joins the end of
  /// [riseOrder], in index order.
  WorldLand changed({
    Map<int, Water> water = const {},
    Map<int, Ground> ground = const {},
  }) {
    final newWater = [...this.water];
    for (final e in water.entries) {
      newWater[e.key] = e.value;
    }
    final newGround = [...this.ground];
    for (final e in ground.entries) {
      newGround[e.key] = e.value;
    }
    bool wet(Water w) => w != Water.none && w != Water.sea;
    final order = [
      for (final c in waterOrder)
        if (wet(newWater[c])) c,
    ];
    final inOrder = order.toSet();
    final risen = <int>[];
    for (final c in water.keys.toList()..sort()) {
      if (wet(newWater[c]) && inOrder.add(c)) order.add(c);
      if (this.water[c] == Water.sea && newWater[c] != Water.sea) {
        risen.add(c);
      }
    }
    return WorldLand(
      inside: inside,
      height: height,
      ground: newGround,
      water: newWater,
      snow: snow,
      timber: timber,
      fruit: fruit,
      grassMax: grassMax,
      tree: tree,
      deposit: deposit,
      riseOrder: [...riseOrder, ...risen],
      waterOrder: order,
      greenStart: greenStart,
      aspect: aspect,
      size: size,
    );
  }

  Map<String, Object?> toJson() => {
    'inside': inside,
    'height': height,
    'ground': [for (final g in ground) g.name],
    'water': [for (final w in water) w.name],
    'snow': snow,
    'timber': timber,
    'fruit': fruit,
    'grassMax': grassMax,
    'tree': [for (final t in tree) t?.name],
    'deposit': [for (final d in deposit) d?.toJson()],
    'riseOrder': riseOrder,
    'waterOrder': waterOrder,
    'greenStart': greenStart,
    'aspect': aspect,
    'size': size,
  };

  static List<T> _cells<T>(List<T> cells, String name, int size) {
    if (size < 1 || cells.length != size * size) {
      throw ArgumentError.value(cells.length, name, 'not ${size * size} cells');
    }
    return List.unmodifiable(cells);
  }
}
