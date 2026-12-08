import '../world_land.dart';

/// The network of stream beds of a land: the cells of [Water.stream],
/// [Water.spring] and [Water.hotSpring], and the way the water of each
/// runs down to the nearest mouth, a cell with a side of sea or lake.
///
/// Built from the land as it was made, before anything buried a bed.
final class StreamBeds {
  StreamBeds._(this.cells, this._down);

  /// The network of the beds of [land].
  factory StreamBeds.of(WorldLand land) {
    final size = land.size;
    bool isBed(Water w) =>
        w == Water.stream || w == Water.spring || w == Water.hotSpring;
    List<int> sides(int i) {
      final x = i % size, y = i ~/ size;
      return [
        if (y > 0) i - size,
        if (x > 0) i - 1,
        if (x < size - 1) i + 1,
        if (y < size - 1) i + size,
      ];
    }

    final cells = <int>[
      for (var i = 0; i < size * size; i++)
        if (isBed(land.water[i])) i,
    ];
    final bed = {...cells};
    final dist = <int, int>{};
    final root = <int, int>{};
    var level = <int>[];
    for (final i in cells) {
      if (sides(
        i,
      ).any((n) => land.water[n] == Water.sea || land.water[n] == Water.lake)) {
        dist[i] = 0;
        root[i] = i;
        level.add(i);
      }
    }
    final down = <int, int>{for (final i in cells) i: -1};
    for (var d = 1; level.isNotEmpty; d++) {
      final next = <int>{};
      for (final c in level) {
        for (final n in sides(c)) {
          if (bed.contains(n) && !dist.containsKey(n)) next.add(n);
        }
      }
      for (final n in next) {
        dist[n] = d;
      }
      for (final n in next) {
        // The parent: the nearest mouth, the smaller index on a tie.
        int? best;
        for (final p in sides(n)) {
          if (dist[p] != d - 1) continue;
          if (best == null ||
              root[p]! < root[best]! ||
              (root[p] == root[best] && p < best)) {
            best = p;
          }
        }
        down[n] = best!;
        root[n] = root[best]!;
      }
      level = next.toList()..sort();
    }
    return StreamBeds._(List.unmodifiable(cells), down);
  }

  /// The bed cells, in order of index.
  final List<int> cells;

  final Map<int, int> _down;

  /// The next bed cell down toward the mouth from bed cell [i], or -1 at
  /// the mouth, and at a cell with no way to any mouth. [i] must be one of
  /// [cells].
  int downOf(int i) {
    final down = _down[i];
    assert(down != null, 'Cell $i is not a stream bed cell');
    return down!;
  }
}
