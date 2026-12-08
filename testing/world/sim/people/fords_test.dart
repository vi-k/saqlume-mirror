import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/land_generator.dart';
import 'package:saqlume/world/sim/nature/nature_map.dart';
import 'package:saqlume/world/sim/people/fords.dart';
import 'package:saqlume/world/sim/people/people.dart';
import 'package:saqlume/world/sim/people/people_map.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';
import 'package:saqlume/world/sim/world_random.dart';

const _size = 20;

/// A meadow [_size] across at height 1, with [water] and [heights] laid on
/// it by cell.
WorldLand _land({
  Map<int, Water> water = const {},
  Map<int, int> heights = const {},
}) {
  const n = _size * _size;
  return WorldLand(
    size: _size,
    inside: List.filled(n, true),
    height: [for (var i = 0; i < n; i++) heights[i] ?? 1],
    ground: List.filled(n, Ground.meadow),
    water: [for (var i = 0; i < n; i++) water[i] ?? Water.none],
    snow: List.filled(n, false),
    timber: List.filled(n, 0),
    fruit: List.filled(n, 0),
    grassMax: List.filled(n, 1),
    tree: List.filled(n, null),
    deposit: List.filled(n, null),
    riseOrder: const [],
    waterOrder: const [],
    greenStart: List.filled(n, 0),
  );
}

int _at(int x, int y) => y * _size + x;

PeopleMap _mapOf(WorldLand land) => PeopleMap(land, NatureMap(land));

List<int> _cellsOf(List<bool> fords) => [
  for (var i = 0; i < fords.length; i++)
    if (fords[i]) i,
];

void main() {
  test('a river of one cell has a few fords, each between two banks', () {
    final land = _land(
      water: {for (var y = 0; y < _size; y++) _at(10, y): Water.river},
    );
    final map = _mapOf(land);
    // One in eight: two or three along the twenty cells.
    expect(_cellsOf(fordsOf(land, every: 8)).length, inInclusiveRange(2, 3));
    final fords = _cellsOf(map.fords);
    expect(fords, isNotEmpty);
    for (final f in fords) {
      expect(land.water[f], Water.river);
      final x = f % _size, y = f ~/ _size;
      final across =
          (land.walkable(f - 1) && land.walkable(f + 1)) ||
          (y > 0 &&
              y < _size - 1 &&
              land.walkable(f - _size) &&
              land.walkable(f + _size));
      expect(across, isTrue, reason: 'ford at $x,$y');
      expect(map.walk[f], isTrue);
    }
    for (var a = 0; a < fords.length; a++) {
      for (var b = a + 1; b < fords.length; b++) {
        final dx = (fords[a] % _size - fords[b] % _size).abs();
        final dy = (fords[a] ~/ _size - fords[b] ~/ _size).abs();
        expect(dx > dy ? dx : dy, greaterThanOrEqualTo(People.fordEvery));
      }
    }
    expect(map.pieces.cells, hasLength(1));
  });

  test('of two narrow cells within reach the ford takes the level banks', () {
    // Two cells of one river, joined corner to corner; the banks of the
    // first stand two steps apart both ways, those of the second level.
    final land = _land(
      water: {_at(10, 5): Water.river, _at(11, 6): Water.river},
      heights: {_at(9, 5): 3, _at(10, 4): 3},
    );
    expect(_cellsOf(fordsOf(land, every: 8)), [_at(11, 6)]);
  });

  test('of two equally level narrow cells the ford takes the lower number', () {
    final land = _land(
      water: {_at(10, 5): Water.river, _at(11, 6): Water.river},
    );
    expect(_cellsOf(fordsOf(land, every: 8)), [_at(10, 5)]);
  });

  test('no ford on a wide river, in the mountains, a lake, the sea or a '
      'stream', () {
    final wide = _land(
      water: {
        for (var y = 0; y < _size; y++) ...{
          _at(9, y): Water.river,
          _at(10, y): Water.river,
        },
      },
    );
    expect(_cellsOf(fordsOf(wide)), isEmpty);
    final high = _land(
      water: {for (var y = 0; y < _size; y++) _at(10, y): Water.river},
      heights: {for (var y = 0; y < _size; y++) _at(10, y): 4},
    );
    expect(_cellsOf(fordsOf(high)), isEmpty);
    for (final w in [Water.lake, Water.sea, Water.stream]) {
      final land = _land(
        water: {for (var y = 0; y < _size; y++) _at(10, y): w},
      );
      expect(_cellsOf(fordsOf(land)), isEmpty, reason: '$w');
    }
  });

  test('fordsOf gives the same fords twice', () {
    final land = _land(
      water: {for (var y = 0; y < _size; y++) _at(10, y): Water.river},
    );
    expect(fordsOf(land), fordsOf(land));
  });

  test('fords on one river do not keep fords off another', () {
    final land = _land(
      water: {
        for (var y = 0; y < _size; y++) ...{
          _at(5, y): Water.river,
          _at(14, y): Water.river,
        },
      },
    );
    final one = _land(
      water: {for (var y = 0; y < _size; y++) _at(5, y): Water.river},
    );
    expect(
      _cellsOf(fordsOf(land, every: 8)).length,
      2 * _cellsOf(fordsOf(one, every: 8)).length,
    );
  });

  test('a piece a river cuts off gets a ford however near the others', () {
    // A river down column 10 and a lake along row 10 on its left: the left
    // bank falls into two pieces. One ford in each stretch of twenty joins
    // the upper one; the joining pass adds one for the lower, and no more.
    final land = _land(
      water: {
        for (var y = 0; y < _size; y++) _at(10, y): Water.river,
        for (var x = 0; x < 10; x++) _at(x, 10): Water.lake,
      },
    );
    expect(_cellsOf(fordsOf(land, every: 20, join: false)), hasLength(1));
    expect(_cellsOf(fordsOf(land, every: 20)), hasLength(2));
    expect(_mapOf(land).pieces.cells, hasLength(1));
  });

  for (final preset in [Preset.delta, Preset.drySubtropics]) {
    test('${preset.name}: fords leave the people one land', () {
      var worst = 1.0;
      for (var seed = 1; seed <= 12; seed++) {
        final land = generateLand(
          StartConditions.of(preset),
          WorldRandom(seed),
        );
        final map = _mapOf(land);
        final total = map.pieces.cells.fold(0, (a, b) => a + b);
        final share = map.pieces.cells[map.pieces.largest] / total;
        if (share < worst) worst = share;
        expect(share, greaterThanOrEqualTo(0.95), reason: 'seed $seed');
      }
      // ignore: avoid_print
      print('${preset.name}: worst share $worst');
    });
  }

  test('the people come in on dry land, not in a ford', () {
    // A river down column 10: its ford of lowest number is on the top row,
    // on the edge of the map, where the water is nearest.
    final land = _land(
      water: {for (var y = 0; y < _size; y++) _at(10, y): Water.river},
    );
    final map = _mapOf(land);
    expect(map.fords[_at(10, 0)], isTrue);
    final arrival = map.arrivalCell();
    expect(arrival, isNot(-1));
    expect(map.fords[arrival], isFalse);
    expect(land.water[arrival], Water.none);
  });

  test('an old saved world reads and has fords', () {
    final json = jsonDecode(
      utf8.decode(
        gzip.decode(
          File('testing/world/fixtures/world-52.json.gz').readAsBytesSync(),
        ),
      ),
    ) as Map<String, Object?>;
    final w = World.fromJson(json);
    final map = w.people.mapOf(w);
    final fords = _cellsOf(map.fords);
    expect(fords, isNotEmpty);
    for (final f in fords) {
      expect(w.land.water[f], Water.river, reason: 'ford $f');
      expect(map.walk[f], isTrue);
    }
  });
}
