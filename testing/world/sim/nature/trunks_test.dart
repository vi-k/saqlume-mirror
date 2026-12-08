import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/nature/creature.dart';
import 'package:saqlume/world/sim/nature/nature.dart';
import 'package:saqlume/world/sim/nature/species.dart';
import 'package:saqlume/world/sim/nature/trunks.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/sim/start_conditions.dart';
import 'package:saqlume/world/sim/world.dart';
import 'package:saqlume/world/sim/world_random.dart';

/// [p]'s nature from [seed]: land, start forest and pasture, no animals.
Nature _start(Preset p, int seed) {
  final c = StartConditions.of(p);
  final land = World.create(c, seed).land;
  return Nature.start(land, c, WorldRandom(seed * 7919 + 17));
}

/// How far ([x], [y]) lies from the nearest trunk foot of [n]'s cell
/// ([cx], [cy]), in cells; infinity where no trunk stands there.
double _fromTrunk(Nature n, int cx, int cy, double x, double y) {
  final size = n.map.size;
  if (cx < 0 || cy < 0 || cx >= size || cy >= size) return double.infinity;
  final mask = n.forest.trunks(cy * size + cx);
  var least = double.infinity;
  for (var k = 0; k < Trunks.spots.length; k++) {
    if (mask & 1 << k == 0) continue;
    final s = Trunks.spots[k];
    least = math.min(least, _hypot(x - cx - s.x, y - cy - s.y));
  }
  return least;
}

/// How near the segment from ([ax], [ay]) to ([bx], [by]) passes a trunk
/// foot of [n]'s cells its ends stand on.
double _pathFromTrunk(Nature n, double ax, double ay, double bx, double by) {
  final size = n.map.size;
  var least = double.infinity;
  for (final (cx, cy) in {(ax.floor(), ay.floor()), (bx.floor(), by.floor())}) {
    if (cx < 0 || cy < 0 || cx >= size || cy >= size) continue;
    final mask = n.forest.trunks(cy * size + cx);
    for (var k = 0; k < Trunks.spots.length; k++) {
      if (mask & 1 << k == 0) continue;
      final s = Trunks.spots[k];
      final px = cx + s.x, py = cy + s.y;
      final dx = bx - ax, dy = by - ay;
      final l2 = dx * dx + dy * dy;
      final t = l2 == 0
          ? 0.0
          : (((px - ax) * dx + (py - ay) * dy) / l2).clamp(0.0, 1.0);
      least = math.min(least, _hypot(ax + t * dx - px, ay + t * dy - py));
    }
  }
  return least;
}

double _hypot(double x, double y) => math.sqrt(x * x + y * y);

void main() {
  test('the spots are where the map drew its trees', () {
    // The map's cell is 24 units across and 12 deep.
    const drawn = [(-4.5, -0.5), (4.0, 0.8), (0.0, 3.0)];
    for (var k = 0; k < drawn.length; k++) {
      final s = Trunks.spots[k];
      expect(s.across * 12, closeTo(drawn[k].$1, 1e-12));
      expect(s.deep * 6, closeTo(drawn[k].$2, 1e-12));
      // Across and deep turn into x and y of the map and back.
      expect(s.x - s.y, closeTo(s.across, 1e-12));
      expect(s.x + s.y - 1, closeTo(s.deep, 1e-12));
    }
  });

  test('a cell has as many trunks as the map draws', () {
    // Creation's own tree: a timber tree by its wood, reeds three, the
    // rest two; another species than creation's, two.
    expect(Trunks.of(Tree.oak, Tree.oak, 12, 4), Trunks.all);
    expect(Trunks.of(Tree.oak, Tree.oak, 8, 4), 7 & ~(1 << 1));
    expect(Trunks.of(Tree.oak, Tree.oak, 3, 5), 7 & ~(1 << 2));
    expect(Trunks.of(Tree.reed, Tree.reed, 0, 3), Trunks.all);
    expect(Trunks.of(Tree.hazel, Tree.hazel, 0, 3), 7 & ~1);
    expect(Trunks.of(Tree.shrub, Tree.shrub, 0, 3), 7 & ~1);
    expect(Trunks.of(Tree.dwarfBirch, Tree.dwarfBirch, 0, 3), 7 & ~1);
    expect(Trunks.of(Tree.oak, Tree.beech, 12, 3), 7 & ~1);
    expect(Trunks.of(Tree.oak, null, 0, 3), 7 & ~1);
  });

  test('the squares round the trunks stay in their cell and apart', () {
    for (final s in Species.values) {
      final clear = Trunks.clearance(s);
      expect(clear, inInclusiveRange(0.1, 0.22), reason: s.name);
      for (var mask = 1; mask <= Trunks.all; mask++) {
        final boxes = Trunks.boxes(mask, 5, 7, clear);
        for (final b in boxes) {
          expect(b.x0, greaterThan(5));
          expect(b.y0, greaterThan(7));
          expect(b.x1, lessThan(6));
          expect(b.y1, lessThan(8));
        }
        // Every trunk lies inside one, the disc round it as well.
        for (var k = 0; k < 3; k++) {
          if (mask & 1 << k == 0) continue;
          final x = 5 + Trunks.spots[k].x, y = 7 + Trunks.spots[k].y;
          expect(
            boxes.where(
              (b) =>
                  b.x0 <= x - clear &&
                  x + clear <= b.x1 &&
                  b.y0 <= y - clear &&
                  y + clear <= b.y1,
            ),
            hasLength(1),
          );
        }
        // Two leave room between them along one axis at least.
        for (var a = 0; a < boxes.length; a++) {
          for (var b = a + 1; b < boxes.length; b++) {
            final p = boxes[a], q = boxes[b];
            final gap = math.max(
              math.max(q.x0 - p.x1, p.x0 - q.x1),
              math.max(q.y0 - p.y1, p.y0 - q.y1),
            );
            expect(gap, greaterThanOrEqualTo(Trunks.room));
          }
        }
      }
    }
  });

  test('no animal walks into a trunk', () {
    for (final seed in [1, 2, 3]) {
      final n = _start(Preset.broadleaf, seed);
      final r = WorldRandom(seed + 101);
      n.arrive(r);
      final size = n.map.size;
      var seen = 0, near = 0;
      void look(String when) {
        for (final a in n.wildlife.all) {
          if (a.hidden) continue;
          seen++;
          final d = _fromTrunk(n, a.x.floor(), a.y.floor(), a.x, a.y);
          if (d < 0.5) near++;
          // An animal walks up to the side of the square round a trunk,
          // and the sum of its place may miss it by a last digit.
          expect(
            d,
            greaterThanOrEqualTo(Trunks.clearance(a.species) - 1e-9),
            reason:
                'seed $seed, $when: ${a.species.name} at '
                '(${a.x}, ${a.y}) of ${size}x$size',
          );
        }
      }

      look('on arrival');
      for (var step = 1; step <= 3 * Nature.stepsPerYear; step++) {
        n.step(r);
        if (step % Nature.stepsPerYear == 0) {
          n.year(step ~/ Nature.stepsPerYear, r);
        }
        look('step $step');
      }
      // They do walk among the trees.
      expect(seen, greaterThan(10000), reason: 'seed $seed');
      expect(near, greaterThan(seen ~/ 10), reason: 'seed $seed');
    }
  });

  test('an animal sent through the trunks walks round them', () {
    final n = _start(Preset.broadleaf, 3);
    final w = n.wildlife;
    final size = n.map.size;
    bool open(int x, int y) =>
        x >= 0 &&
        y >= 0 &&
        x < size &&
        y < size &&
        n.map.land[y * size + x] &&
        !n.pasture.closed[y * size + x];
    var legs = 0;
    for (final alongX in [true, false]) {
      // A cell of three trunks, open land three cells round it, and the
      // line through the foot of one of them.
      final i = [
        for (var i = 0; i < size * size; i++)
          if (n.forest.trunks(i) == Trunks.all &&
              [
                for (var d = -3; d <= 3; d++)
                  for (var e = -1; e <= 1; e++)
                    alongX
                        ? open(i % size + d, i ~/ size + e)
                        : open(i % size + e, i ~/ size + d),
              ].every((o) => o))
            i,
      ].first;
      final cx = i % size, cy = i ~/ size;
      final spot = Trunks.spots[alongX ? 0 : 1];
      final (x0, y0, x1, y1) = alongX
          ? (cx - 1.5, cy + spot.y, cx + 2.5, cy + spot.y)
          : (cx + spot.x, cy - 1.5, cx + spot.x, cy + 2.5);
      final deer = Creature(
        id: w.newId(),
        species: Species.redDeer,
        x: x0,
        y: y0,
        tx: x1,
        ty: y1,
        home: (cx, cy),
        age: 5,
        thirstAt: 100,
        axis: alongX ? StepAxis.x : StepAxis.y,
      );
      w.add(deer);
      final r = WorldRandom(7);
      final clear = Trunks.clearance(Species.redDeer);
      var steps = 0;
      while (deer.rest <= 0) {
        n.step(r);
        steps++;
        expect(steps, lessThan(80), reason: 'it gets there');
        expect(
          _pathFromTrunk(n, deer.px, deer.py, deer.x, deer.y),
          greaterThanOrEqualTo(clear - 1e-9),
          reason:
              'step $steps: (${deer.px}, ${deer.py}) to '
              '(${deer.x}, ${deer.y})',
        );
        if (alongX ? deer.y != y0 : deer.x != x0) legs++;
      }
      expect(deer.x, closeTo(x1, 1e-9));
      expect(deer.y, closeTo(y1, 1e-9));
      w.remove({deer});
    }
    // It did step aside on the way.
    expect(legs, greaterThan(0));
  });
}
