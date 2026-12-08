import 'dart:math' as math;
import 'dart:typed_data';

import '../sim/world_land.dart';

/// A mountain's four shared corners and its gently raised centre.
///
/// Directions name the corners on screen: north is grid `(x, y)`, east
/// `(x + 1, y)`, south `(x + 1, y + 1)` and west `(x, y + 1)`.
final class MountainPatch {
  MountainPatch._(this.north, this.east, this.south, this.west, this.center)
    : highest = math.max(
        center,
        math.max(math.max(north, east), math.max(south, west)),
      );

  final double north;
  final double east;
  final double south;
  final double west;
  final double center;
  final double highest;
}

/// Shared mountain geometry computed once when recording a land picture.
///
/// Mountain membership follows the land; elevations follow the current
/// displayed [heights]. Neither input is retained or changed. Lookups return
/// the same immutable patch without allocating or recalculating geometry.
final class MountainSurface {
  /// [rise], when supplied, eases shared vertices in by the least progress
  /// of their incident mountains, clamped to 0–1. [heights] already includes
  /// each cell's rise; this extra envelope prevents a new patch from popping
  /// up to a neighbour's height. Boundary plateau heights are reached when
  /// all incident mountains have finished rising.
  MountainSurface(WorldLand land, Float64List heights, {Float64List? rise})
    : _patches = List<MountainPatch?>.filled(land.size * land.size, null) {
    final n = land.size;
    final stride = n + 1;
    final vertices = Float64List(stride * stride);
    bool mountain(int i) =>
        land.inside[i] &&
        land.water[i] == Water.none &&
        land.height[i] >= WorldLand.mountainFrom;

    for (var vy = 0; vy <= n; vy++) {
      for (var vx = 0; vx <= n; vx++) {
        var sum = 0.0;
        var count = 0;
        var progress = 1.0;
        double? boundary;
        for (var y = vy - 1; y <= vy; y++) {
          for (var x = vx - 1; x <= vx; x++) {
            if (x < 0 || y < 0 || x >= n || y >= n) continue;
            final i = y * n + x;
            if (!land.inside[i]) continue;
            final h = heights[i];
            sum += h;
            count++;
            if (!mountain(i)) {
              boundary = boundary == null ? h : math.max(boundary, h);
            } else if (rise != null) {
              progress = math.min(progress, rise[i].clamp(0.0, 1.0));
            }
          }
        }
        vertices[vy * stride + vx] =
            (boundary ?? (count == 0 ? 0 : sum / count)) * progress;
      }
    }

    for (var i = 0; i < _patches.length; i++) {
      if (!mountain(i)) continue;
      final vertex = (i ~/ n) * stride + i % n;
      final north = vertices[vertex];
      final east = vertices[vertex + 1];
      final south = vertices[vertex + stride + 1];
      final west = vertices[vertex + stride];
      final center =
          heights[i] * 0.35 + (north + east + south + west) / 4 * 0.65;
      _patches[i] = MountainPatch._(north, east, south, west, center);
    }
  }

  final List<MountainPatch?> _patches;

  /// The recorded patch, or null for water, low ground and outside cells.
  MountainPatch? operator [](int cell) => _patches[cell];
}
