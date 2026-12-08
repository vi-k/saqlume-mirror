import '../preset.dart';
import '../start_conditions.dart';
import '../world_land.dart';
import '../world_random.dart';
import 'land_grid.dart';

/// The preset's deposits of the ores chosen in [c], as many of each entry of
/// its catalogue as its abundance says, each laid where its kind lies in
/// life (see [_places]). A meteorite falls once or twice whatever its
/// abundance says; a deposit that comes only with more mountains is laid
/// only then. Where a kind has fewer fitting cells than its count, as many
/// as fit are laid; no cell holds two deposits.
///
/// On a land of many islands no island holds every metal: an island with
/// room for all of them lacks one, and a metal lies only on the islands
/// that have it (see [_lacking]).
List<Deposit?> layOres(LandGrid g, StartConditions c, List<Ground> ground) {
  final deposit = List<Deposit?>.filled(g.cellCount, null);
  final desert = c.preset == Preset.desert;
  final water = c.spec.water.of(c.water);
  final pools = <DepositKind, List<int>>{};
  List<int> places(DepositKind kind) =>
      _places(g, ground, kind, desert, water.saltLakes, pools);
  final laid = [
    for (final d in c.spec.deposits)
      if (c.ores.contains(d.ore) &&
          (!d.withMountainsOnly || c.mountains == Amount.more))
        d,
  ];
  final lacking = water.islands.high > 1
      ? _lacking(g, laid, places)
      : const <Ore?>[];
  for (final d in laid) {
    final count = _isMeteorite(d)
        ? 1 + g.random.nextInt(2)
        : g.count(d.much.count);
    final pool = [
      for (final i in places(d.kind))
        if (deposit[i] == null && (lacking.isEmpty || lacking[i] != d.ore)) i,
    ];
    for (var k = 0; k < count && pool.isNotEmpty; k++) {
      final at = pool.removeAt(g.random.nextInt(pool.length));
      deposit[at] = Deposit(d.ore, d.kind);
    }
  }
  return deposit;
}

/// Whether [d] is a meteorite, which falls once or twice whatever its
/// abundance says.
bool _isMeteorite(DepositSpec d) => d.kind == DepositKind.meteorite;

/// The metals laid so that no island holds them all.
const _splitMetals = [Ore.copper, Ore.tin, Ore.iron, Ore.silver];

/// For every cell, the one of the [_splitMetals] its island lacks, so that
/// no island holds every metal of the deposits [laid]; null where the
/// island lacks none. The islands are the pieces of land, and the water on
/// it, that the sea parts; [places] gives the cells each kind of deposit
/// may lie on.
///
/// Only an island with room for every metal lacks one: the largest the
/// metal drawn first, the next the next, and so on round the metals again,
/// so that with as many such islands as metals each metal lacks somewhere.
/// An island passes over a metal whose other islands would be left with
/// fewer fitting cells than it may have deposits, and then over one they
/// would be left none for, so that every metal still lies somewhere; where
/// every metal would be left none, the island lacks nothing. The draws come
/// from a generator of their own, set from the state of [LandGrid.random]
/// without drawing from it, so the parts after keep their chances.
List<Ore?> _lacking(
  LandGrid g,
  List<DepositSpec> laid,
  List<int> Function(DepositKind) places,
) {
  final lacking = List<Ore?>.filled(g.cellCount, null);
  final metals = [
    for (final m in _splitMetals)
      if (laid.any((d) => d.ore == m)) m,
  ];
  final islands = _islands(g);
  if (metals.length < 2 || islands.length < 2) return lacking;
  final fits = {
    for (final m in metals)
      m: {
        for (final d in laid)
          if (d.ore == m) ...places(d.kind),
      },
  };
  final most = {
    for (final m in metals)
      m: laid
          .where((d) => d.ore == m)
          .fold(
            0,
            (sum, d) => sum + (_isMeteorite(d) ? 2 : g.countMost(d.much.count)),
          ),
  };
  final room = [
    for (final island in islands)
      {for (final m in metals) m: island.where(fits[m]!.contains).length},
  ];
  // The room each metal has on the islands that do not lack it.
  final kept = {
    for (final m in metals) m: room.fold(0, (sum, r) => sum + r[m]!),
  };
  final draw = WorldRandom.fromState(g.random.state ^ _metalSalt);
  for (var k = metals.length - 1; k > 0; k--) {
    final j = draw.nextInt(k + 1);
    final metal = metals[k];
    metals[k] = metals[j];
    metals[j] = metal;
  }
  var turn = 0;
  for (var k = 0; k < islands.length; k++) {
    if (metals.any((m) => room[k][m] == 0)) continue;
    final order = [
      for (var j = 0; j < metals.length; j++)
        metals[(turn + j) % metals.length],
    ];
    int left(Ore m) => kept[m]! - room[k][m]!;
    final lacks =
        order.where((m) => left(m) >= most[m]!).firstOrNull ??
        order.where((m) => left(m) > 0).firstOrNull;
    if (lacks == null) continue;
    turn++;
    kept[lacks] = left(lacks);
    for (final i in islands[k]) {
      lacking[i] = lacks;
    }
  }
  return lacking;
}

/// The pieces of the land, and the water on it, that the sea parts,
/// largest first; ties by their first cells, each the lowest of its own.
List<List<int>> _islands(LandGrid g) {
  final islands = <List<int>>[];
  final seen = List.filled(g.cellCount, false);
  for (final s in g.all) {
    if (seen[s] || g.water[s] == Water.sea) continue;
    seen[s] = true;
    final island = [s];
    for (var k = 0; k < island.length; k++) {
      for (final j in g.sides[island[k]]) {
        if (!seen[j] && g.inside[j] && g.water[j] != Water.sea) {
          seen[j] = true;
          island.add(j);
        }
      }
    }
    islands.add(island);
  }
  return islands..sort((a, b) {
    final by = b.length.compareTo(a.length);
    return by != 0 ? by : a.first.compareTo(b.first);
  });
}

/// Sets the generator that shares the metals out among the islands apart
/// from [LandGrid.random].
const _metalSalt = 0x3E7A1500;

/// The biggest lake piece, in cells on a new map, that counts as a small
/// shallow lake whose bed and shore hold bog ore.
const _smallLake = 60;

/// The cells, in index order, where a deposit of [kind] may lie, kept in
/// [cache] once found:
///
/// - vein: rock or mountain;
/// - outcrop: rock, mountain, or dry ground beside a mountain;
/// - bog: marsh, or dry ground beside a lake piece of at most [_smallLake]
///   cells (grown with the map's area);
/// - placer: a river or stream cell, or dry ground beside one;
/// - ironSand: sand beside the sea;
/// - laterite: dry meadow;
/// - meteorite: any dry open cell;
/// - pan: dry ground beside the sea, beside a lake where the lakes are
///   [saltLakes], and in the desert any sand.
List<int> _places(
  LandGrid g,
  List<Ground> ground,
  DepositKind kind,
  bool desert,
  bool saltLakes,
  Map<DepositKind, List<int>> cache,
) {
  final cached = cache[kind];
  if (cached != null) return cached;
  bool stone(int i) =>
      g.inside[i] &&
      g.water[i] == Water.none &&
      (ground[i] == Ground.rock || ground[i] == Ground.mountain);
  bool beside(int i, bool Function(int) test) => g.sides[i].any(test);
  bool running(int i) =>
      g.water[i] == Water.river || g.water[i] == Water.stream;
  final small = g.presetArea(_smallLake);
  final smallLake = kind == DepositKind.bog ? _smallLakes(g, small) : null;
  bool fits(int i) => switch (kind) {
    DepositKind.vein => stone(i),
    DepositKind.outcrop =>
      stone(i) || (g.dry(i) && beside(i, (j) => ground[j] == Ground.mountain)),
    DepositKind.bog =>
      g.water[i] == Water.marsh || (g.dry(i) && beside(i, smallLake!.contains)),
    DepositKind.placer => running(i) || (g.dry(i) && beside(i, running)),
    DepositKind.ironSand =>
      g.dry(i) &&
          ground[i] == Ground.sand &&
          beside(i, (j) => g.water[j] == Water.sea),
    DepositKind.laterite => g.dry(i) && ground[i] == Ground.meadow,
    DepositKind.meteorite => g.dry(i),
    DepositKind.pan =>
      g.dry(i) &&
          (beside(
                i,
                (j) =>
                    g.water[j] == Water.sea ||
                    (saltLakes && g.water[j] == Water.lake),
              ) ||
              (desert && ground[i] == Ground.sand)),
  };
  return cache[kind] = [
    for (final i in g.all)
      if (fits(i)) i,
  ];
}

/// The cells of lake pieces of at most [most] cells.
Set<int> _smallLakes(LandGrid g, int most) {
  final small = <int>{};
  final seen = <int>{};
  for (final s in g.all) {
    if (g.water[s] != Water.lake || !seen.add(s)) continue;
    final piece = [s];
    for (var k = 0; k < piece.length; k++) {
      for (final j in g.sides[piece[k]]) {
        if (g.water[j] == Water.lake && seen.add(j)) piece.add(j);
      }
    }
    if (piece.length <= most) small.addAll(piece);
  }
  return small;
}
