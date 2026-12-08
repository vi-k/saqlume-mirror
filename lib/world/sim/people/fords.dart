import '../world_land.dart';
import 'people.dart';

/// Which cells of [land] are fords: shallow places where people wade a
/// river on foot, one place in each stretch of [every] cells.
///
/// A ford lies on a cell of river ([Water.river]) below the mountains with
/// land people walk (animals' land and the streams, [WorldLand.walkable]
/// and [Water.stream]) on both opposite sides, left and right or above and
/// below. Of these narrow cells those whose banks differ least in height
/// come first, the first of equals by the number of the cell; one is taken
/// when no ford taken before it on the same river is nearer than [every]
/// cells along either axis. A river is a body of river cells joined side to
/// side or corner to corner: a ford on one branch does not keep a ford off
/// the next. A ford makes no neighbour narrow.
///
/// Then a joining pass, unless [join] is false: every narrow cell left, the
/// banks differing least first, the first of equals by number, becomes a
/// ford if its two banks lie on different pieces of the land people walk
/// as it stands with the fords taken so far, and joins them. So a piece
/// cut off by a river gets a ford wherever a narrow place lets it, and
/// none more than that.
///
/// Read off the land alone, with no draw of chance: the same land gives the
/// same fords.
List<bool> fordsOf(
  WorldLand land, {
  int every = People.fordEvery,
  bool join = true,
}) {
  final size = land.size, cells = size * size;
  final inside = land.inside, height = land.height, water = land.water;
  bool foot(int i) =>
      land.walkable(i) ||
      (inside[i] &&
          water[i] == Water.stream &&
          height[i] < WorldLand.mountainFrom);
  final narrow = <(int, int)>[];
  for (var i = 0; i < cells; i++) {
    if (!inside[i] ||
        water[i] != Water.river ||
        height[i] >= WorldLand.mountainFrom) {
      continue;
    }
    final x = i % size, y = i ~/ size;
    int? gap;
    if (x > 0 && x < size - 1 && foot(i - 1) && foot(i + 1)) {
      gap = (height[i - 1] - height[i + 1]).abs();
    }
    if (y > 0 && y < size - 1 && foot(i - size) && foot(i + size)) {
      final across = (height[i - size] - height[i + size]).abs();
      if (gap == null || across < gap) gap = across;
    }
    if (gap != null) narrow.add((gap, i));
  }
  narrow.sort(
    (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
  );
  final body = _riverBodies(land);
  final fords = List.filled(cells, false);
  final taken = <int>[];
  for (final (_, i) in narrow) {
    final x = i % size, y = i ~/ size;
    final near = taken.any(
      (t) =>
          body[t] == body[i] &&
          (t % size - x).abs() < every &&
          (t ~/ size - y).abs() < every,
    );
    if (near) continue;
    fords[i] = true;
    taken.add(i);
  }
  if (join) _join(land, narrow, fords, foot);
  return List.unmodifiable(fords);
}

/// The body of river each cell of [Water.river] belongs to, the cells of a
/// body joined side to side or corner to corner; -1 off the rivers.
List<int> _riverBodies(WorldLand land) {
  final size = land.size, cells = size * size;
  bool river(int i) => land.inside[i] && land.water[i] == Water.river;
  final body = List.filled(cells, -1);
  var count = 0;
  for (var s = 0; s < cells; s++) {
    if (!river(s) || body[s] >= 0) continue;
    body[s] = count;
    final queue = [s];
    for (var h = 0; h < queue.length; h++) {
      final i = queue[h], x = i % size, y = i ~/ size;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || nx >= size || ny < 0 || ny >= size) continue;
          final j = ny * size + nx;
          if (river(j) && body[j] < 0) {
            body[j] = count;
            queue.add(j);
          }
        }
      }
    }
    count++;
  }
  return body;
}

/// Makes fords of the cells of [narrow] (gap and cell, best first) that join
/// two pieces of the land people walk, over [foot] and the [fords] already
/// taken; the pieces are kept by union-find as fords are added.
void _join(
  WorldLand land,
  List<(int, int)> narrow,
  List<bool> fords,
  bool Function(int) foot,
) {
  final size = land.size, cells = size * size;
  final parent = List.generate(cells, (i) => i);
  int find(int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  void union(int a, int b) => parent[find(a)] = find(b);
  bool walks(int i) => fords[i] || foot(i);
  for (var i = 0; i < cells; i++) {
    if (!walks(i)) continue;
    final x = i % size;
    if (x < size - 1 && walks(i + 1)) union(i, i + 1);
    if (i < cells - size && walks(i + size)) union(i, i + size);
  }
  for (final (_, i) in narrow) {
    if (fords[i]) continue;
    final x = i % size, y = i ~/ size;
    final pairs = [
      if (x > 0 && x < size - 1 && foot(i - 1) && foot(i + 1)) (i - 1, i + 1),
      if (y > 0 && y < size - 1 && foot(i - size) && foot(i + size))
        (i - size, i + size),
    ];
    if (pairs.every((p) => find(p.$1) == find(p.$2))) continue;
    fords[i] = true;
    for (final (a, b) in pairs) {
      union(i, a);
      union(i, b);
    }
  }
}
