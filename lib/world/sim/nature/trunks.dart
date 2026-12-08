import 'dart:math' as math;

import '../preset.dart';
import 'species.dart';

/// A place in a cell where a tree stands: its foot, from the middle of the
/// cell, [across] the picture of the map, along `x - y`, and [deep] into
/// it, along `x + y`, in cells.
final class TreeSpot {
  const TreeSpot(this.across, this.deep);

  final double across, deep;

  /// Where the spot lies in its cell along x and along y, from the cell's
  /// corner, in cells.
  double get x => 0.5 + (across + deep) / 2;
  double get y => 0.5 + (deep - across) / 2;
}

/// A square a walking animal keeps out of: round the trunks of a cell, from
/// [x0] to [x1] along x and [y0] to [y1] along y, in cells of the map.
typedef TrunkBox = ({double x0, double y0, double x1, double y1});

/// Where the trees of a cell stand, as the map draws them and as the
/// animals walk round them.
///
/// Animals walk along the axes, so a trunk keeps clear the square round
/// its foot as wide on each side as [clearance]: the trunk's half width
/// and the animal's. Squares of one cell that overlap make one larger
/// square, so an animal goes round them all at once and never between two
/// that leave it no room. Every square stays inside its cell: no spot
/// stands nearer than 0.25 to a side, and no clearance is that wide.
abstract final class Trunks {
  /// The spots of a cell, from its back to its front. The map draws a cell
  /// 24 units across and 12 deep, and its trees at (-4.5, -0.5), (4, 0.8)
  /// and (0, 3) from the middle: here in cells, which give those back
  /// exactly.
  static const spots = [
    TreeSpot(-4.5 / 12, -0.5 / 6),
    TreeSpot(4 / 12, 0.8 / 6),
    TreeSpot(0, 3 / 6),
  ];

  /// Every spot of a cell, as the bits of [of].
  static const all = 7;

  /// The spots where trees stand on cell [i], as bits by their index into
  /// [spots]: where nature's [standing] tree is of the species creation set
  /// there, [made], as many trees as creation drew — a timber tree by the
  /// [timber] it gave, reeds three, the rest two — and elsewhere two. Two
  /// leave out the spot [i] modulo 3, another from cell to cell.
  static int of(Tree standing, Tree? made, double timber, int i) {
    final count = standing == made
        ? switch (standing.kind) {
            TreeKind.building => math.min(3, (timber / 4).ceil()),
            TreeKind.fruit || TreeKind.shrub || TreeKind.fuel => 2,
            TreeKind.reed => 3,
          }
        : 2;
    return count < 3 ? all & ~(1 << i % 3) : all;
  }

  /// How far round a trunk's foot an animal of kind [s] keeps, in cells,
  /// along each axis: half the widest trunk the map draws, an oak's 1.8
  /// units of a cell's 13.4 along an axis, about [_trunk]; and half the
  /// animal's body, its height `h` in the sketch's units of a cell's 8.94
  /// along an axis, `h` times [_body]. A red deer keeps 0.18, a hare 0.13,
  /// a wolf 0.17; no animal more than [_most]: so the square round the
  /// tree at the back of a cell stays apart from the two in front of it,
  /// and an animal of the largest kinds still passes it.
  static double clearance(Species s) =>
      math.min(_most, _trunk + _body * s.look.h);

  static const _trunk = 0.07, _body = 0.056, _most = 0.22;

  /// The least room, in cells, left between two squares of a cell.
  static const room = 0.01;

  /// [boxes] of cell (0, 0), as [boxes] gives them, kept for each [clear]
  /// asked: the same squares of any cell, moved by its place.
  static List<TrunkBox> shape(int mask, double clear) =>
      (_shapes[clear] ??= List.unmodifiable([
        for (var m = 0; m <= all; m++)
          List<TrunkBox>.unmodifiable(boxes(m, 0, 0, clear)),
      ]))[mask];

  static final _shapes = <double, List<List<TrunkBox>>>{};

  /// The squares an animal that keeps [clear] round each trunk keeps out
  /// of on cell (`cx`, `cy`), whose trunks stand on the spots [mask]: one
  /// for each spot, those that overlap or leave less than [room] between
  /// them joined into one; at most three.
  static List<TrunkBox> boxes(int mask, int cx, int cy, double clear) {
    final out = <TrunkBox>[];
    for (var k = 0; k < spots.length; k++) {
      if (mask & 1 << k == 0) continue;
      final s = spots[k];
      var box = (
        x0: cx + s.x - clear,
        y0: cy + s.y - clear,
        x1: cx + s.x + clear,
        y1: cy + s.y + clear,
      );
      // Join every square it overlaps, again until none does.
      for (var j = 0; j < out.length;) {
        final o = out[j];
        if (o.x0 < box.x1 + room &&
            box.x0 < o.x1 + room &&
            o.y0 < box.y1 + room &&
            box.y0 < o.y1 + room) {
          box = (
            x0: math.min(o.x0, box.x0),
            y0: math.min(o.y0, box.y0),
            x1: math.max(o.x1, box.x1),
            y1: math.max(o.y1, box.y1),
          );
          out.removeAt(j);
          j = 0;
        } else {
          j++;
        }
      }
      out.add(box);
    }
    return out;
  }
}
