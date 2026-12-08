import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/stream_beds.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_land.dart';

const _size = 7;
int _at(int x, int y) => y * _size + x;

/// A 7 by 7 land with the sea at (0, 3) and a bed of six cells along row 3
/// from a spring at (6, 3) to the mouth at (1, 3); with a [tributary] a
/// stream cell at (4, 2) runs into the third cell, at (4, 3).
WorldLand _line({bool tributary = true}) {
  final water = List.filled(_size * _size, Water.none);
  water[_at(0, 3)] = Water.sea;
  for (var x = 1; x <= 5; x++) {
    water[_at(x, 3)] = Water.stream;
  }
  water[_at(6, 3)] = Water.spring;
  if (tributary) water[_at(4, 2)] = Water.stream;
  const n = _size * _size;
  return WorldLand(
    size: _size,
    inside: List.filled(n, true),
    height: List.filled(n, 1),
    ground: List.filled(n, Ground.meadow),
    water: water,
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

/// Like [_line] but with the sea at both (0, 3) and (4, 3) and a stream at
/// (1, 3), (2, 3) and (3, 3): the middle cell is one step from two mouths.
WorldLand _between() {
  final base = _line(tributary: false);
  final water = base.water.toList();
  for (var x = 1; x <= 6; x++) {
    water[_at(x, 3)] = Water.none;
  }
  water[_at(4, 3)] = Water.sea;
  for (var x = 1; x <= 3; x++) {
    water[_at(x, 3)] = Water.stream;
  }
  return WorldLand(
    size: _size,
    inside: base.inside,
    height: base.height,
    ground: base.ground,
    water: water,
    snow: base.snow,
    timber: base.timber,
    fruit: base.fruit,
    grassMax: base.grassMax,
    tree: base.tree,
    deposit: base.deposit,
    riseOrder: const [],
    waterOrder: const [],
    greenStart: base.greenStart,
  );
}

// The line from the spring: the n-th cell, counting from 1.
int _nth(int n) => _at(7 - n, 3);

void main() {
  void eachIsland(void Function(WorldLand land) body) {
    for (final water in [Amount.usual, Amount.less]) {
      final c = StartConditions.of(Preset.volcanicIsland);
      final conditions = StartConditions(
        preset: c.preset,
        water: water,
        ores: c.ores,
      );
      for (var seed = 1; seed <= 3; seed++) {
        body(World.create(conditions, seed).land);
      }
    }
  }

  test('every bed cell flows to a mouth', () {
    void check(WorldLand land) {
      final beds = StreamBeds.of(land);
      expect(beds.cells, isNotEmpty);
      for (final start in beds.cells) {
        var i = start;
        var steps = 0;
        while (beds.downOf(i) != -1) {
          i = beds.downOf(i);
          expect(++steps, lessThanOrEqualTo(beds.cells.length));
        }
        final x = i % land.size, y = i ~/ land.size;
        var wet = false;
        for (final (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= land.size || ny >= land.size) continue;
          final w = land.water[ny * land.size + nx];
          if (w == Water.sea || w == Water.lake) wet = true;
        }
        // Without a side of sea or lake the cell has no path to a mouth:
        // no cell joined to it by bed touches the sea or a lake.
        if (!wet) {
          final seen = {i}, queue = [i];
          for (var q = 0; q < queue.length; q++) {
            final c = queue[q];
            final cx = c % land.size, cy = c ~/ land.size;
            for (final (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
              final nx = cx + dx, ny = cy + dy;
              if (nx < 0 || ny < 0 || nx >= land.size || ny >= land.size) {
                continue;
              }
              final n = ny * land.size + nx;
              final w = land.water[n];
              expect(w == Water.sea || w == Water.lake, isFalse);
              if (beds.cells.contains(n) && seen.add(n)) queue.add(n);
            }
          }
        }
      }
    }

    check(_line());
    eachIsland(check);
  });

  test('a hand made line is traced from the spring to the sea', () {
    final beds = StreamBeds.of(_line());
    for (var n = 1; n < 6; n++) {
      expect(beds.downOf(_nth(n)), _nth(n + 1));
    }
    expect(beds.downOf(_nth(6)), -1);
    expect(beds.downOf(_at(4, 2)), _nth(3));
  });

  test('a cell as far from two mouths flows to the smaller one', () {
    final beds = StreamBeds.of(_between());
    expect(beds.downOf(_at(1, 3)), -1);
    expect(beds.downOf(_at(3, 3)), -1);
    expect(beds.downOf(_at(2, 3)), _at(1, 3));
  });
}
