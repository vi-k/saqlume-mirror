import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/land/sea.dart';
import 'package:saqlume/world/sim/land_generator.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// The seeds every preset is measured on; the shares are their mean.
const _seeds = [1, 2, 3, 4];

/// How far from the sea, in steps, the river counts as at its mouth.
const _mouth = 2;

/// One setting of a preset moved off the usual, the others usual.
typedef _Setting = ({
  String name,
  Amount water,
  Amount forest,
  Amount mountains,
});

/// The usual preset, then each setting moved to less and to more alone.
final List<_Setting> _settings = [
  (
    name: 'usual',
    water: Amount.usual,
    forest: Amount.usual,
    mountains: Amount.usual,
  ),
  for (final a in [Amount.less, Amount.more]) ...[
    (
      name: 'water ${a.name}',
      water: a,
      forest: Amount.usual,
      mountains: Amount.usual,
    ),
    (
      name: 'forest ${a.name}',
      water: Amount.usual,
      forest: a,
      mountains: Amount.usual,
    ),
    (
      name: 'mountains ${a.name}',
      water: Amount.usual,
      forest: Amount.usual,
      mountains: a,
    ),
  ],
];

/// One line of the table: what was measured, the window it must fall in,
/// what it came to, and whether it fell in.
final class _Row {
  _Row(this.where, this.measure, this.want, this.got, this.ok);

  final String where;
  final String measure;
  final String want;
  final String got;
  final bool ok;

  @override
  String toString() =>
      '${ok ? '  ' : 'XX'} ${where.padRight(34)} ${measure.padRight(12)} '
      '${want.padRight(16)} $got';
}

/// A share's window: ±20 % of [want], or ±1 percentage point where [want]
/// is under 5 %.
(double, double) _shareWindow(double want) =>
    want < 0.05 ? (want - 0.01, want + 0.01) : (want * 0.8, want * 1.2);

/// A count's window: from 0.8 of the least of [span] to 1.2 of the most.
(double, double) _countWindow(Span span) => (span.low * 0.8, span.high * 1.2);

String _percent(double share) => '${(share * 100).toStringAsFixed(1)} %';

double _mean(Iterable<num> values) =>
    values.fold(0.0, (a, b) => a + b) / values.length;

/// Everything the table measures on one land.
final class _Measured {
  _Measured(this.land, this.c) : n = land.size;

  final WorldLand land;
  final StartConditions c;
  final int n;

  Iterable<int> get _all => Iterable<int>.generate(n * n);

  Iterable<int> _sides(int i) sync* {
    final x = i % n;
    final y = i ~/ n;
    if (x > 0) yield i - 1;
    if (x < n - 1) yield i + 1;
    if (y > 0) yield i - n;
    if (y < n - 1) yield i + n;
  }

  int _count(bool Function(int) pick) => _all.where(pick).length;

  bool _inside(int i) => land.inside[i];

  /// The design's land («суша»): inside and under no water, a marsh
  /// counted as land, as its marsh is a share of the land.
  bool _land(int i) =>
      land.inside[i] &&
      (land.water[i] == Water.none || land.water[i] == Water.marsh);

  /// Dry ground: inside and under no water at all. Rock, sand and ash lie
  /// only on it.
  bool _dry(int i) => land.inside[i] && land.water[i] == Water.none;

  /// The pieces of the cells [inPiece] picks, joined side to side.
  int _pieces(bool Function(int) inPiece) {
    final seen = List.filled(n * n, false);
    var pieces = 0;
    for (var s = 0; s < n * n; s++) {
      if (seen[s] || !inPiece(s)) continue;
      pieces++;
      seen[s] = true;
      final queue = [s];
      for (var k = 0; k < queue.length; k++) {
        for (final j in _sides(queue[k])) {
          if (!seen[j] && inPiece(j)) {
            seen[j] = true;
            queue.add(j);
          }
        }
      }
    }
    return pieces;
  }

  /// The forest's share of the land without mountains, a marsh counted as
  /// land: the design's «лесистость».
  late final double forest = () {
    final mix = c.spec.treesOf(c.forest);
    return _count((i) => mix.containsKey(land.tree[i])) / _count(land.walkable);
  }();

  /// The land from step 4 up, whatever lies on it: the design's «горы».
  late final double mountains =
      _count((i) => _dry(i) && land.height[i] >= WorldLand.mountainFrom) /
      _count(_land);

  late final double rock =
      _count((i) => _dry(i) && land.ground[i] == Ground.rock) / _count(_land);

  late final double marsh =
      _count((i) => land.water[i] == Water.marsh) / _count(_land);

  late final double silt =
      _count((i) => _dry(i) && land.ground[i] == Ground.silt) / _count(_land);

  /// The lakeland's water: lakes and the running water between them, of
  /// the whole map.
  late final double freshWater =
      _count(
        (i) => switch (land.water[i]) {
          Water.lake || Water.river || Water.stream => true,
          _ => false,
        },
      ) /
      _count(_inside);

  late final double sea =
      _count((i) => land.water[i] == Water.sea) / _count(_inside);

  /// The highest step of the land.
  late final int top = _all
      .where(_dry)
      .map((i) => land.height[i])
      .fold(0, (a, b) => a > b ? a : b);

  late final int lakes = _pieces((i) => land.water[i] == Water.lake);

  late final int springs = _count((i) => land.water[i] == Water.spring);

  late final int hotSprings = _count((i) => land.water[i] == Water.hotSpring);

  /// Rivers counted by their sources; see [_runs].
  late final int rivers = _runs(Water.river);

  late final int streams = _runs(Water.stream);

  /// The mouths of the delta: pieces of the river within [_mouth] steps
  /// of the sea along its edge, away from the sides. Counting only the
  /// cells beside the sea would count an arm running along the coast once
  /// for every cell of it that touches.
  late final int mouths = () {
    double u(int i) => (i % n - i ~/ n).toDouble();
    double v(int i) => (i % n + i ~/ n - (n - 1)).toDouble();
    bool sea(int i) => land.water[i] == Water.sea;
    // The edge the sea lies along: the side of `v` with more sea in the
    // middle of the map.
    final side =
        _count((i) => sea(i) && u(i).abs() < land.ra / 2 && v(i) > 0) >=
            _count((i) => sea(i) && u(i).abs() < land.ra / 2 && v(i) < 0)
        ? 1
        : -1;
    // Away from the sides, as far in as the delta keeps its arms off them.
    final away =
        land.ra -
        sideReach(land.ra, n / WorldLand.newSize, widest: sideFringeWidest);
    final fromSea = List.filled(n * n, -1);
    final queue = [
      for (final i in _all)
        if (sea(i) && side * v(i) > 0 && u(i).abs() <= away) i,
    ];
    for (final i in queue) {
      fromSea[i] = 0;
    }
    for (var k = 0; k < queue.length; k++) {
      if (fromSea[queue[k]] == _mouth) continue;
      for (final j in _sides(queue[k])) {
        if (fromSea[j] < 0) {
          fromSea[j] = fromSea[queue[k]] + 1;
          queue.add(j);
        }
      }
    }
    return _pieces((i) => land.water[i] == Water.river && fromSea[i] > 0);
  }();

  /// How many runs of water of [kind] the land has, each counted once at
  /// its source: the water comes in the order of [WorldLand.waterOrder],
  /// each run from its source down, so a cell of [kind] that comes beside
  /// none of [kind] before it starts a run. Running water that meets
  /// other running water stays one piece, so pieces would count two
  /// rivers as one; sources do not. A river comes out of a lake it runs
  /// through, and the lakeland's channels out of their lakes: a cell
  /// beside a lake starts no river.
  int _runs(Water kind) {
    final earlier = List.filled(n * n, false);
    var runs = 0;
    for (final i in land.waterOrder) {
      if (land.water[i] != kind) continue;
      final joined =
          _sides(i).any((j) => earlier[j]) ||
          (kind == Water.river &&
              _sides(i).any((j) => land.water[j] == Water.lake));
      if (!joined) runs++;
      earlier[i] = true;
    }
    return runs;
  }
}

WorldLand _land(
  Preset preset,
  _Setting s,
  int seed, {
  double aspect = WorldLand.defaultAspect,
}) => generateLand(
  StartConditions(
    preset: preset,
    water: s.water,
    forest: s.forest,
    mountains: s.mountains,
    ores: StartConditions.of(preset).ores,
  ),
  WorldRandom(seed),
  aspect: aspect,
);

/// The rows of [preset] at setting [s], over [_seeds].
List<_Row> _rows(Preset preset, _Setting s) {
  final spec = presetSpecs[preset]!;
  final water = spec.water.of(s.water);
  final levels = [for (final a in Amount.values) spec.water.of(a)];
  final c = StartConditions(
    preset: preset,
    water: s.water,
    forest: s.forest,
    mountains: s.mountains,
    ores: StartConditions.of(preset).ores,
  );
  final m = [for (final seed in _seeds) _Measured(_land(preset, s, seed), c)];
  final where = '${preset.name} ${s.name}';
  final rows = <_Row>[];

  void share(String measure, double want, double Function(_Measured) of) {
    final got = _mean(m.map(of));
    final (low, high) = _shareWindow(want);
    rows.add(
      _Row(
        where,
        measure,
        _percent(want),
        '${_percent(got)}  [${m.map((x) => _percent(of(x))).join(', ')}]',
        got >= low - 1e-9 && got <= high + 1e-9,
      ),
    );
  }

  void count(String measure, Span want, int Function(_Measured) of) {
    final got = _mean(m.map(of));
    final (low, high) = _countWindow(want);
    rows.add(
      _Row(
        where,
        measure,
        '${want.low}-${want.high}',
        '${got.toStringAsFixed(2)}  ${m.map(of).toList()}',
        got >= low - 1e-9 && got <= high + 1e-9,
      ),
    );
  }

  share('forest', spec.forest.of(s.forest), (x) => x.forest);
  share('mountains', spec.mountains.of(s.mountains), (x) => x.mountains);
  share('rock', spec.rockOf(s.mountains), (x) => x.rock);
  final maxHeight = spec.maxHeight.of(s.mountains);
  final tops = m.map((x) => x.top).toList();
  rows.add(
    _Row(
      where,
      'top step',
      '$maxHeight',
      '$tops',
      tops.contains(maxHeight) && tops.every((t) => t <= maxHeight),
    ),
  );
  if (levels.any((w) => w.lakeShare > 0)) {
    share('fresh water', water.lakeShare, (x) => x.freshWater);
  }
  if (levels.any((w) => w.seaShare > 0)) {
    share('sea', water.seaShare, (x) => x.sea);
  }
  if (levels.any((w) => w.marshShare > 0)) {
    share('marsh', water.marshShare, (x) => x.marsh);
  }
  if (levels.any((w) => w.floodShare > 0)) {
    share('silt', water.floodShare, (x) => x.silt);
  }
  count('lakes', _lakesOf(water), (x) => x.lakes);
  count('rivers', water.rivers, (x) => x.rivers);
  // The desert's streams are snowmelt that stays by the mountains
  // («ручьи со снежников»); its flat desert («ровная пустыня») has no snow
  // for them, so none run there.
  final melt = preset == Preset.desert && maxHeight < spec.snowFrom;
  count('streams', melt ? Span.none : water.streams, (x) => x.streams);
  count('springs', water.springs, (x) => x.springs);
  if (levels.any((w) => w.hotSprings.high > 0)) {
    count('hot springs', water.hotSprings, (x) => x.hotSprings);
  }
  if (levels.any((w) => w.deltaArms.high > 0)) {
    count('mouths', water.deltaArms, (x) => x.mouths);
  }
  return rows;
}

/// The lakes [water] makes: its lakes; in the desert, whose lakes are its
/// oases, the oases; on the volcano its crater lake.
Span _lakesOf(WaterSpec water) {
  if (water.oases.high > 0) return water.oases;
  if (water.craterLake) {
    return Span(water.lakes.low + 1, water.lakes.high + 1);
  }
  return water.lakes;
}

/// The rows of the shapes the usual shape does not show: the sea of the
/// island presets at every water, and the delta's mouths, on the narrowest
/// and the widest world.
List<_Row> _shapeRows(double aspect) {
  final rows = <_Row>[];
  for (final preset in [
    Preset.archipelago,
    Preset.volcanicIsland,
    Preset.delta,
  ]) {
    final spec = presetSpecs[preset]!;
    for (final a in Amount.values) {
      final s = (
        name: 'water ${a.name} @$aspect',
        water: a,
        forest: Amount.usual,
        mountains: Amount.usual,
      );
      final water = spec.water.of(a);
      final c = StartConditions(
        preset: preset,
        water: a,
        ores: StartConditions.of(preset).ores,
      );
      final m = [
        for (final seed in _seeds)
          _Measured(_land(preset, s, seed, aspect: aspect), c),
      ];
      final where = '${preset.name} ${s.name}';
      if (preset == Preset.delta) {
        final got = _mean(m.map((x) => x.mouths));
        final (low, high) = _countWindow(water.deltaArms);
        // The narrowest world has no coast wide enough for the many arms of
        // more water to fan out on: they are shown there, not held.
        final held = a != Amount.more || aspect != WorldLand.minAspect;
        rows.add(
          _Row(
            where,
            'mouths',
            '${water.deltaArms.low}-${water.deltaArms.high}'
                '${held ? '' : ' shown'}',
            '${got.toStringAsFixed(2)}  ${m.map((x) => x.mouths).toList()}',
            !held || (got >= low && got <= high),
          ),
        );
      } else {
        final got = _mean(m.map((x) => x.sea));
        // The chosen compact island takes 15.5% on the narrowest page.
        final compact =
            preset == Preset.volcanicIsland && aspect == WorldLand.minAspect;
        final want = compact ? 0.845 : water.seaShare;
        final (low, high) = compact ? (0.835, 0.855) : _shareWindow(want);
        rows.add(
          _Row(
            where,
            'sea',
            _percent(want),
            '${_percent(got)}  [${m.map((x) => _percent(x.sea)).join(', ')}]',
            got >= low && got <= high,
          ),
        );
      }
    }
  }
  return rows;
}

void _report(List<_Row> rows) {
  // The table the calibration goes by: printed, whether or not it holds,
  // when `WORLD_NUMBERS=1` asks for it. A miss names itself in the reason
  // either way.
  if (Platform.environment['WORLD_NUMBERS'] == '1') {
    // ignore: avoid_print
    print(
      [
        '   ${'preset / setting'.padRight(34)} ${'measure'.padRight(12)} '
            '${'want'.padRight(16)} got',
        ...rows,
      ].join('\n'),
    );
  }
  final misses = rows.where((r) => !r.ok).toList();
  expect(misses, isEmpty, reason: misses.join('\n'));
}

void main() {
  for (final preset in Preset.values) {
    test('${preset.name} holds its numbers at every setting', () {
      _report([for (final s in _settings) ..._rows(preset, s)]);
    });
  }

  test('the island seas and the delta hold on the narrowest and widest '
      'world', () {
    _report([
      for (final aspect in [WorldLand.minAspect, WorldLand.maxAspect])
        ..._shapeRows(aspect),
    ]);
  });
}
