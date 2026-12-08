import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../world_land.dart';

/// The fog over a world: which cells people have seen.
///
/// It falls the moment the first people come and only lifts, where they
/// look ([look]); a cell seen stays seen for good, through the death of
/// the tribe that saw it.
final class Fog {
  /// Fog over [cells] cells, none seen.
  Fog.covered(int cells) : seen = Uint8List(cells);

  /// Reads fog of [cells] cells written by [toJson]. Bad input throws.
  factory Fog.fromJson(String json, int cells) {
    final bytes = base64Decode(json);
    if (bytes.length != (cells + 7) ~/ 8) {
      throw FormatException('fog of ${bytes.length} bytes for $cells cells');
    }
    final fog = Fog.covered(cells);
    for (var i = 0; i < cells; i++) {
      fog.seen[i] = (bytes[i >> 3] >> (i & 7)) & 1;
    }
    return fog;
  }

  /// 1 for each cell seen, 0 for each still under the fog.
  final Uint8List seen;

  /// Whether cell [i] has been seen.
  bool isSeen(int i) => seen[i] != 0;

  /// How far a person sees from a cell of [height]: three cells and a
  /// cell more for each of the height.
  static int sightAt(int height) => 3 + height;

  /// Lifts the fog from a person standing at ([x], [y]) of [land]: the
  /// cells within [sightAt] their cell's height along both axes, over water
  /// as well, and no farther than the map's [WorldLand.inside]. Returns the
  /// cells newly seen, in the order of their index.
  List<int> look(WorldLand land, double x, double y) {
    final size = land.size;
    final cx = x.floor(), cy = y.floor();
    if (cx < 0 || cy < 0 || cx >= size || cy >= size) return const [];
    final sight = sightAt(land.height[cy * size + cx]);
    final fresh = <int>[];
    for (
      var j = math.max(0, cy - sight);
      j <= math.min(size - 1, cy + sight);
      j++
    ) {
      for (
        var i = math.max(0, cx - sight);
        i <= math.min(size - 1, cx + sight);
        i++
      ) {
        final cell = j * size + i;
        if (seen[cell] != 0 || !land.inside[cell]) continue;
        seen[cell] = 1;
        fresh.add(cell);
      }
    }
    return fresh;
  }

  /// The fog as base64 of the cells' bits, the first cell the lowest bit of
  /// the first byte.
  String toJson() {
    final bytes = Uint8List((seen.length + 7) ~/ 8);
    for (var i = 0; i < seen.length; i++) {
      if (seen[i] != 0) bytes[i >> 3] |= 1 << (i & 7);
    }
    return base64Encode(bytes);
  }
}
