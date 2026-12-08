import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../nature/forest.dart';
import '../nature/nature_map.dart';
import '../world_land.dart';
import 'people.dart';
import 'people_map.dart';
import 'person.dart';

/// How long people go without a drink.
abstract final class Thirst {
  /// The most cells of dry land people walk from one place to drink to the
  /// next, for a grown person.
  static const int dryCells = 12;

  /// How many cells of forest, among a cell and the eight round it, give
  /// people something to drink there.
  static const int forestFrom = 3;

  /// The share of a grown person's time without a drink that a child has.
  static const double childShare = 0.75;

  /// The cells of dry land a person keeps over, out to water and back: the
  /// way round the land runs longer than the steps.
  static const int spare = 2;

  /// How many times as far people go with vessels of stomach and bladder.
  static const int vessels = 3;

  /// The most steps from one stage to the next on a way by stages, which a
  /// child can walk without a drink: [childShare] of [dryCells] (times
  /// [vessels] with them), less [spare]. Everyone goes by stages that long.
  static int legCells({bool vessels = false}) =>
      (dryCells * childShare * (vessels ? Thirst.vessels : 1)).floor() - spare;

  /// How long [p] goes without a drink, in the time it takes to walk
  /// [dryCells] cells: a child has [childShare] of it, and [vessels] times
  /// as much when the tribe has them.
  static double limit(Person p, {bool vessels = false}) =>
      dryCells /
      Person.speed *
      (p.child ? childShare : 1) *
      (vessels ? Thirst.vessels : 1);
}

/// Where people can drink, and the way to it.
///
/// People drink at fresh water and on its bank, on snow and beside it, and
/// in a wood: where [Thirst.forestFrom] cells of the cell and the eight
/// round it stand wooded, and at a well with water, on its cell alone. Read
/// off one [PeopleMap], one forest and the wells of the time; the lists
/// cannot be changed.
final class DrinkMap {
  /// Reads where people drink on [m]'s land, with the trees of [forest]
  /// and the cells of [wells] with water, those people walk on.
  factory DrinkMap.read(
    PeopleMap m,
    Forest forest, {
    Iterable<int> wells = const [],
  }) {
    final size = m.size, cells = size * size;
    final snow = m.land.snow;
    final wood = [for (var i = 0; i < cells; i++) forest.wooded(i)];
    final drinks = List<bool>.filled(cells, false);
    for (var i = 0; i < cells; i++) {
      if (!m.walk[i]) continue;
      final x = i % size, y = i ~/ size;
      if (m.drinkSteps[i] <= 1 ||
          snow[i] ||
          (x > 0 && snow[i - 1]) ||
          (x < size - 1 && snow[i + 1]) ||
          (y > 0 && snow[i - size]) ||
          (y < size - 1 && snow[i + size])) {
        drinks[i] = true;
        continue;
      }
      var trees = 0;
      for (var b = y - 1; b <= y + 1; b++) {
        if (b < 0 || b >= size) continue;
        for (var a = x - 1; a <= x + 1; a++) {
          if (a >= 0 && a < size && wood[b * size + a]) trees++;
        }
      }
      if (trees >= Thirst.forestFrom) drinks[i] = true;
    }
    for (final c in wells) {
      if (c >= 0 && c < cells && m.walk[c]) drinks[c] = true;
    }
    return DrinkMap._(m, drinks);
  }

  /// Reads a map written by [toJson] for [m]'s land. Bad input throws: a
  /// bit set past the last cell, or a drink on a cell people do not walk,
  /// which [DrinkMap.read] never finds.
  factory DrinkMap.fromJson(String json, PeopleMap m) {
    final cells = m.size * m.size;
    final bytes = base64Decode(json);
    if (bytes.length != (cells + 7) ~/ 8) {
      throw FormatException('drinks of ${bytes.length} bytes for $cells cells');
    }
    if (cells & 7 != 0 && bytes.last >> (cells & 7) != 0) {
      throw const FormatException('drinks past the last cell');
    }
    final drinks = [
      for (var i = 0; i < cells; i++) (bytes[i >> 3] >> (i & 7)) & 1 != 0,
    ];
    for (var i = 0; i < cells; i++) {
      if (drinks[i] && !m.walk[i]) {
        throw FormatException('a drink on cell $i, where no one walks');
      }
    }
    return DrinkMap._(m, drinks);
  }

  DrinkMap._(this._m, List<bool> drinks)
    : drinks = List.unmodifiable(drinks),
      steps = _stepsTo(_m, drinks);

  final PeopleMap _m;

  /// Whether people drink on each cell.
  final List<bool> drinks;

  /// Steps over [PeopleMap.walk], side to side, from each cell to the
  /// nearest cell of [drinks]: 0 on it, [NatureMap.unreached] where no way
  /// leads.
  final List<int> steps;

  /// The cell of [drinks] the [steps] from [from] lead to, going each time
  /// to the first neighbour one step nearer, in the order left, right, up,
  /// down; -1 where no way leads from [from].
  int nearest(int from) {
    if (steps[from] >= NatureMap.unreached) return -1;
    final size = _m.size;
    var at = from;
    while (steps[at] > 0) {
      final x = at % size, want = steps[at] - 1;
      if (x > 0 && steps[at - 1] == want) {
        at -= 1;
      } else if (x < size - 1 && steps[at + 1] == want) {
        at += 1;
      } else if (at >= size && steps[at - size] == want) {
        at -= size;
      } else {
        at += size;
      }
    }
    return at;
  }

  /// Whether [p] must go to drink now: their thirst and the walk to the
  /// nearer of water ([nearest]) and the camp, [waysToCamp] steps from each
  /// cell, with [Thirst.spare] cells over, come to their [Thirst.limit]
  /// (with [vessels], the longer one). Null [waysToCamp] where the camp is
  /// no place to drink: then the walk is to water alone.
  bool thirsty(Person p, List<int>? waysToCamp, {bool vessels = false}) {
    final here = p.y.floor() * _m.size + p.x.floor();
    final s = waysToCamp == null
        ? steps[here]
        : math.min(steps[here], waysToCamp[here]);
    return p.thirst + (s + Thirst.spare) / Person.speed >=
        Thirst.limit(p, vessels: vessels);
  }

  /// 1 on each cell a way from [from] leads to over [PeopleMap.walk], side
  /// to side, on which no stretch without a cell of [drinks] is longer than
  /// [dry] steps; 0 on the rest. [from] counts as a place to drink. The
  /// library no longer calls it; it stays as a test oracle for ways by
  /// stages.
  Uint8List watered(int from, {int dry = Thirst.dryCells}) {
    final size = _m.size, walk = _m.walk;
    final cells = size * size;
    const none = 1 << 30;
    // The fewest dry steps with which each cell is reached so far.
    final label = Int32List(cells)..fillRange(0, cells, none);
    final queue = ListQueue<int>();
    label[from] = 0;
    queue.add(from);
    while (queue.isNotEmpty) {
      final i = queue.removeFirst();
      final x = i % size;
      void reach(int j) {
        if (!walk[j]) return;
        final next = drinks[j] ? 0 : label[i] + 1;
        if (next > dry || next >= label[j]) return;
        label[j] = next;
        queue.add(j);
      }

      if (x > 0) reach(i - 1);
      if (x < size - 1) reach(i + 1);
      if (i >= size) reach(i - size);
      if (i < size * (size - 1)) reach(i + size);
    }
    final reached = Uint8List(cells);
    for (var i = 0; i < cells; i++) {
      if (label[i] != none) reached[i] = 1;
    }
    return reached;
  }

  /// Whether people drink on cell [i] and a camp can stand there: the water
  /// of the cell is none or marsh, as [drinks] alone allows a river cell.
  bool camps(int i) {
    final water = _m.land.water[i];
    return drinks[i] && (water == Water.none || water == Water.marsh);
  }

  /// How many ways by stages [legs] keeps: two for each of the most tribes
  /// ([People.tribesMost]), the ways of its legs and of the legs without
  /// vessels. A tribe that finds no camp to move to asks again from the
  /// same camp half a year on: counted anew, the ways cost it about as
  /// much as the rest of the choice (probe of 2026-11-07).
  static const legsKept = 2 * People.tribesMost;

  /// The ways [legs] keeps, the latest asked for last.
  final _legs = <Legs>[];

  /// How many ways by stages [legs] counted rather than found kept.
  @visibleForTesting
  int get legsCounted => _legsCounted;
  var _legsCounted = 0;

  /// The ways by stages from [from] over [PeopleMap.walk], side to side:
  /// from one cell where [camps] to the next no more than [leg] steps along
  /// the way, and no more than [near] steps where the way has such a cell
  /// that near ([Legs.route]). [from] counts as a stage whether it is one
  /// or not. Cells are visited in the order left, right, up, down, so the
  /// ways are the same each time. A way never doubles back past a cell
  /// found earlier, so an out-and-back detour to a place to drink is not
  /// taken. The last [legsKept] asked for are kept: the same [Legs] comes
  /// back for the same [from], [leg] and [near].
  Legs legs(int from, {required int leg, int? near}) {
    final short = math.min(near ?? leg, leg);
    for (var k = _legs.length - 1; k >= 0; k--) {
      final l = _legs[k];
      if (l.from != from || l.leg != leg || l.near != short) continue;
      if (k != _legs.length - 1) _legs.add(_legs.removeAt(k));
      return l;
    }
    _legsCounted++;
    final counted = _countLegs(from, leg, short);
    _legs.add(counted);
    if (_legs.length > legsKept) _legs.removeAt(0);
    return counted;
  }

  Legs _countLegs(int from, int leg, int near) {
    final size = _m.size, walk = _m.walk;
    final cells = size * size;
    const none = 1 << 30;
    // The fewest steps off a stage with which each cell is reached so far.
    final label = Int32List(cells)..fillRange(0, cells, none);
    final parent = Int32List(cells)..fillRange(0, cells, -1);
    // When each cell was first reached: a parent is always older than its
    // child, so the parents never lead round in a ring.
    final found = Int32List(cells)..fillRange(0, cells, none);
    var count = 0;
    found[from] = count++;
    final queue = ListQueue<int>();
    label[from] = 0;
    queue.add(from);
    while (queue.isNotEmpty) {
      final i = queue.removeFirst();
      final x = i % size;
      void reach(int j) {
        if (!walk[j]) return;
        final next = camps(j) ? 0 : label[i] + 1;
        if (next > leg - 1 || next >= label[j] || found[i] > found[j]) return;
        label[j] = next;
        if (found[j] == none) found[j] = count++;
        parent[j] = i;
        queue.add(j);
      }

      if (x > 0) reach(i - 1);
      if (x < size - 1) reach(i + 1);
      if (i >= size) reach(i - size);
      if (i < size * (size - 1)) reach(i + size);
    }
    final reached = Uint8List(cells);
    for (var i = 0; i < cells; i++) {
      if (label[i] != none) reached[i] = 1;
    }
    return Legs._(from, leg, near, parent, reached, camps);
  }

  /// The map as base64 of the cells' bits, the first cell the lowest bit of
  /// the first byte.
  String toJson() {
    final bytes = Uint8List((drinks.length + 7) ~/ 8);
    for (var i = 0; i < drinks.length; i++) {
      if (drinks[i]) bytes[i >> 3] |= 1 << (i & 7);
    }
    return base64Encode(bytes);
  }

  /// Steps over the walk of [m], side to side, from each cell to the
  /// nearest cell of [drinks].
  static List<int> _stepsTo(PeopleMap m, List<bool> drinks) => m.waysFrom([
    for (var i = 0; i < drinks.length; i++)
      if (drinks[i]) i,
  ]);
}

/// The ways by stages from one cell, read off by [DrinkMap.legs].
final class Legs {
  Legs._(
    this.from,
    this.leg,
    this.near,
    this._parent,
    this._reached,
    this._camps,
  );

  /// The cell the ways lead from.
  final int from;

  /// The most steps from one stage to the next.
  final int leg;

  /// The most steps from one stage to the next where the way has a place
  /// to drink that near: a longer leg goes only across dry land.
  final int near;

  final Int32List _parent;
  final Uint8List _reached;
  final bool Function(int) _camps;

  /// Whether a way by stages leads to cell [i].
  bool reaches(int i) => _reached[i] != 0;

  /// The stages from [from] to [to], [from] left out and [to] last: from
  /// each stage the farthest cell along the way where a camp can stand (or
  /// [to]) no more than [near] steps on; where there is none, the nearest
  /// one past them, no more than [leg] steps on. Empty where no way leads
  /// to [to], and at [from] itself.
  List<int> route(int to) {
    if (to == from || !reaches(to)) return const [];
    final way = <int>[];
    for (var at = to; at != from; at = _parent[at]) {
      way.add(at);
    }
    way.add(from);
    final path = way.reversed.toList(growable: false);
    final last = path.length - 1;
    final stages = <int>[];
    var at = 0;
    while (at < last) {
      bool stage(int k) => k == last || _camps(path[k]);
      var next = -1;
      for (var k = math.min(at + near, last); k > at; k--) {
        if (stage(k)) {
          next = k;
          break;
        }
      }
      for (
        var k = at + near + 1;
        next < 0 && k <= math.min(at + leg, last);
        k++
      ) {
        if (stage(k)) next = k;
      }
      if (next < 0) return const [];
      stages.add(path[next]);
      at = next;
    }
    return List.unmodifiable(stages);
  }
}
