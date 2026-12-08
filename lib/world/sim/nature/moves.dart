import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../world_random.dart';
import 'creature.dart';
import 'forest.dart';
import 'nature.dart';
import 'nature_map.dart';
import 'nature_tally.dart';
import 'pasture.dart';
import 'species.dart';
import 'trunks.dart';
import 'wildlife.dart';

/// One step of every animal, [dt] seconds: the sketch's `step` without the
/// fire.
///
/// Each animal, last to first, falls if it is dropping, thirsts, rests and
/// grazes, and when its rest is out chooses where to go; otherwise it walks
/// one leg along an axis toward its goal, walkers turning at the water.
/// Then hungry hunters catch prey next to them, and mothers lead their
/// young away from grown ones of their kind.
///
/// Prey and neighbours are found in a grid of 4 by 4 cells, not by going
/// over every animal.
void stepCreatures(Wildlife w, double dt, WorldRandom r) =>
    _Moves(w, r, grid: true).step(dt);

/// [stepCreatures] going over every animal for prey and neighbours, as the
/// sketch does, for the cases that check the grid finds the same: the same
/// animals, by the same distances, in the order of [Wildlife.all].
@visibleForTesting
void stepCreaturesOverAll(Wildlife w, double dt, WorldRandom r) =>
    _Moves(w, r, grid: false).step(dt);

/// Lets [total] animals of kind [s] drop from the air onto their places,
/// group by group, between [t0] and [t1] seconds from now; on [piece] of
/// the land only, where given; the sketch's `place`.
///
/// Places are where the land would hold them after long years: herds on
/// the best grass near water and apart from each other, hunters by their
/// prey and apart from others hunting the same (`settle`). A kind with no
/// ground of its own gets none.
void place(
  Wildlife w,
  Species s,
  int total,
  double t0,
  double t1,
  WorldRandom r, {
  int? piece,
}) => _Moves(w, r, grid: false).place(s, total, t0, t1, piece);

/// Lets [total] animals of kind [s] come over the edge of the map, group by
/// group, [delay] seconds from now and later, on [piece] of the land only,
/// where given; the sketch's `arrive`. Walkers step in from land on the
/// edge, those that go by sea from the sea. Returns how many came: 0 where
/// no way leads in.
int arrive(
  Wildlife w,
  Species s,
  int total,
  WorldRandom r, {
  double delay = 0,
  int? piece,
}) => _Moves(w, r, grid: false).arrive(s, total, delay, piece);

/// The leaders' half of the end of a year, the sketch's `year` from its
/// `regroup` to the count: each hunter that leads or lives alone moves its
/// place toward its prey, the hungry ones further, and a hungry pack of at
/// least three besides its leader splits, half of it going off to find
/// ground of its own; then every follower takes its leader's place.
/// Grazing herds find their grass as they go.
void followPrey(Wildlife w, WorldRandom r) =>
    _Moves(w, r, grid: true).followPrey();

/// Every animal of [w] standing, or going, inside a square round trunks
/// ([Trunks]) steps just out of it, and its goal with it: after trees came
/// up or animals were set down.
void keepOffTrunks(Wildlife w) {
  final trunks = _Trunks(w.forest, w.map.size);
  for (final a in w.all) {
    final clear = Trunks.clearance(a.species);
    final (x, y) = trunks.clearOf(a.x, a.y, clear);
    final (tx, ty) = trunks.clearOf(a.tx, a.ty, clear);
    a
      ..x = x
      ..y = y
      ..tx = tx
      ..ty = ty;
  }
}

/// ([x], [y]), or, where an animal of kind [s] keeps out of it, inside a
/// square round trunks of [w]'s forest ([Trunks]), the nearest place out
/// of it in the same cell.
(double, double) clearOfTrunks(Wildlife w, Species s, double x, double y) =>
    _Trunks(w.forest, w.map.size).clearOf(x, y, Trunks.clearance(s));

/// The nearest cell of kind [s]'s from ([x], [y]), at least [rmin] steps
/// away by land, with grass on it and off the ground of the others of the
/// kind but [a]'s groups; else any good cell of theirs; null where the
/// kind has no ground at all. The sketch's `nearGood`.
(int, int)? nearGood(
  Wildlife w,
  Species s,
  int x,
  int y,
  int rmin,
  Creature? a,
  WorldRandom r,
) => _Moves(w, r, grid: false)._nearGood(s, x, y, rmin, a);

/// About one catch a year makes a hunter hungry.
const _hungry = Nature.secondsPerYear * 1.0;

/// Three years of hunger kill.
const _starve = Nature.secondsPerYear * 3;

/// So much hunger of a pack makes it split at the end of the year.
const _splitHunger = Nature.secondsPerYear * 1.8;

/// How fast a hunter hungers, in seconds of hunger a second, with [food]
/// of its prey against the start ([Wildlife.foodRatio]). As in the sketch,
/// 0.15 at the start, falling to none at 1.18 and up to 1 with no prey;
/// but below the start it climbs as the square of the shortfall, not in
/// a line: a few in a hundred short of the start left a lone hunter that
/// catches once in a dozen years too little time to live on, and the
/// taiga's tiger starved half again as often as the jungle's
/// (`docs/records/2026-10-29-hunter-hunger-report.md`).
double _hungerRate(double food) =>
    food >= 1 ? 1 - 0.85 * food : 0.15 + 0.85 * (1 - food) * (1 - food);

/// A hunter that drinks keeps its place within so many steps of a bank:
/// further, the way to water and back eats the time it hunts in, and it
/// shuttles between the two, reaching neither its place nor its prey
/// (`docs/records/2026-10-27-world-nature-report.md`, «Охота в тайге»).
const _homeWater = 6;

/// How far from its place a hunter roams; further, it heads back.
const _hunterRange = 8;

/// How near prey at the water's edge must be for one lying in wait
/// ([Species.ambush]) to rush at it.
const _ambushDash = 6.0;

/// The steps from a bank of the water's edge, where one lying in wait
/// takes its prey.
const _ambushWater = 2;

/// How far along its bank one lying in wait looks for the cell nearest
/// its prey.
const _bankReach = 40;

/// Steps a cell costs on the way, as the sketch's `waterOnWay` counts it:
/// land nothing, water one, what no one crosses more than any animal swims.
const _blocked = 1 << 20;

/// What a cell is to an animal on its way.
const _land = 0, _water = 1, _wall = 2, _beyond = 3;

/// The eight ways round a cell, in the sketch's order.
const _eight = [
  (1, 0),
  (-1, 0),
  (0, 1),
  (0, -1),
  (1, 1),
  (-1, -1),
  (1, -1),
  (-1, 1),
];

/// The most cells an animal crossing to another piece, or leaving the map,
/// walks in one go.
const _run = 6;

/// A side of the grid's buckets, in cells.
const _bucket = 4;

final _ways = Expando<Uint8List>();
final _edges = Expando<List<int>>();

double _hypot(double dx, double dy) => math.sqrt(dx * dx + dy * dy);

/// JavaScript's `Math.round`: halves go up.
int _round(double v) => (v + 0.5).floor();

/// The sketch's animal half of a step, and its placing of animals, over one
/// world's [Wildlife].
final class _Moves {
  _Moves(this.w, this.r, {required bool grid})
    : map = w.map,
      pasture = w.pasture,
      _trunks = _Trunks(w.forest, w.map.size),
      size = w.map.size,
      _way = _ways[w.map] ??= _waysOf(w.map),
      _side = (w.map.size + _bucket - 1) ~/ _bucket {
    if (grid) {
      final cells = List.generate(_side * _side, (_) => <Creature>[]);
      for (final a in w.all) {
        cells[_key(a.x, a.y)].add(a);
      }
      _grid = cells;
    }
  }

  final Wildlife w;
  final WorldRandom r;
  final NatureMap map;
  final Pasture pasture;
  final _Trunks _trunks;
  final int size;
  final Uint8List _way;
  final int _side;

  /// The animals in each bucket of the grid, by where they stand now;
  /// null when every search goes over every animal.
  List<List<Creature>>? _grid;

  NatureTally get _tally => w.tally;

  /// How many of each kind, not leaving, stand on each cut-off piece of
  /// its land, by [_kindOn]; counted once a step, when a hunter first asks.
  Map<int, int>? _left;

  static int _kindOn(Species s, int piece) => s.index << 20 | piece;

  /// Whether hunters leave [o] be: its kind is down to its floor on the
  /// cut-off piece it stands on ([Wildlife.floorOf]). No newcomer reaches
  /// such land, and a hunter that ate the last of its prey there lost what
  /// it lived by and died out after it: the foxes of the archipelago after
  /// a plague (`docs/records/2026-10-30-fox-last-prey-report.md`). The last
  /// few keep to cover till they grow back; a fox lives on mice meanwhile.
  bool _spared(Creature o) {
    final c = w.pieceOf(o);
    if (c < 0 || _piecesOf(o.species).open[c]) return false;
    final left = _left ??= () {
      final n = <int, int>{};
      for (final a in w.all) {
        if (a.leaving) continue;
        final k = w.pieceOf(a);
        if (k < 0 || _piecesOf(a.species).open[k]) continue;
        final key = _kindOn(a.species, k);
        n[key] = (n[key] ?? 0) + 1;
      }
      return n;
    }();
    return (left[_kindOn(o.species, c)] ?? 0) <=
        w.floorOf(o.species, open: false);
  }

  static Uint8List _waysOf(NatureMap m) {
    final ways = Uint8List(m.size * m.size);
    for (var i = 0; i < ways.length; i++) {
      ways[i] = m.land[i]
          ? _land
          : !m.inside[i]
          ? _beyond
          : m.fresh[i] || m.sea[i]
          ? _water
          : _wall;
    }
    return ways;
  }

  double _between(double a, double b) => a + r.next() * (b - a);

  bool _inMap(int x, int y) => x >= 0 && y >= 0 && x < size && y < size;

  int _clamp(int v) => v < 0
      ? 0
      : v >= size
      ? size - 1
      : v;

  /// The cell at place ([x], [y]), held to the map.
  int _cellAt(double x, double y) =>
      _clamp(y.floor()) * size + _clamp(x.floor());

  bool _canStand(int x, int y) {
    if (!_inMap(x, y)) return false;
    final i = y * size + x;
    return map.land[i] && !pasture.closed[i];
  }

  /// Whether cell ([x], [y]) stops a walker: water and the mountains do;
  /// off the shown map only those not [leaving].
  bool _wet(int x, int y, bool leaving) {
    if (!_inMap(x, y)) return !leaving;
    return switch (_way[y * size + x]) {
      _land => false,
      _beyond => !leaving,
      _ => true,
    };
  }

  /// What crossing cell ([x], [y]) costs: see [_blocked].
  int _cost(int x, int y, bool leaving) {
    if (!_inMap(x, y)) return leaving ? 0 : _blocked;
    return switch (_way[y * size + x]) {
      _land => 0,
      _water => 1,
      _beyond => leaving ? 0 : _blocked,
      _ => _blocked,
    };
  }

  // --- the grid -----------------------------------------------------------

  int _key(double x, double y) =>
      (_clamp(y.floor()) ~/ _bucket) * _side + _clamp(x.floor()) ~/ _bucket;

  /// [a] has walked from ([ox], [oy]) to where it stands.
  void _moved(Creature a, double ox, double oy) {
    final grid = _grid;
    if (grid == null) return;
    final from = _key(ox, oy), to = _key(a.x, a.y);
    if (from == to) return;
    grid[from].remove(a);
    grid[to].add(a);
  }

  /// Calls [visit] on every animal nearer than [radius] to ([x], [y]): in
  /// the order of [Wildlife.all] without the grid, in no order with it.
  void _visit(
    double x,
    double y,
    double radius,
    void Function(Creature) visit,
  ) {
    final grid = _grid;
    if (grid == null) {
      for (final o in w.all) {
        if (_hypot(o.x - x, o.y - y) < radius) visit(o);
      }
      return;
    }
    final x0 = _clamp((x - radius).floor()) ~/ _bucket;
    final x1 = _clamp((x + radius).floor()) ~/ _bucket;
    final y0 = _clamp((y - radius).floor()) ~/ _bucket;
    final y1 = _clamp((y + radius).floor()) ~/ _bucket;
    for (var by = y0; by <= y1; by++) {
      for (var bx = x0; bx <= x1; bx++) {
        for (final o in grid[by * _side + bx]) {
          if (_hypot(o.x - x, o.y - y) < radius) visit(o);
        }
      }
    }
  }

  /// Every animal nearer than [radius] to ([x], [y]), in the order of
  /// [Wildlife.all].
  List<Creature> _near(double x, double y, double radius) {
    final out = <Creature>[];
    _visit(x, y, radius, out.add);
    if (_grid != null && out.length > 1) {
      out.sort((p, q) => p.id.compareTo(q.id));
    }
    return out;
  }

  /// Takes [a], at [k] in [Wildlife.all], out of the world: it went over
  /// the edge or was lost to the land.
  void _leaveAt(int k, Creature a) {
    w.all.removeAt(k);
    _grid?[_key(a.x, a.y)].remove(a);
    NatureTally.count(_tally.leftOverEdge, a.species);
    w.regroup();
    _changed();
  }

  /// Whether [a] stands off the shown map: gone over the edge.
  bool _out(Creature a) {
    final x = a.x.floor(), y = a.y.floor();
    return !_inMap(x, y) || _way[y * size + x] == _beyond;
  }

  // --- the step -----------------------------------------------------------

  void step(double dt) {
    final all = w.all;
    for (var k = all.length - 1; k >= 0; k--) {
      final a = all[k], s = a.species;
      a
        ..px = a.x
        ..py = a.y;
      if (a.feeding > 0 && !_canFeed(a)) a.feeding = 0;
      if (s.waterForager && (a.rest <= 0 || !_canFeed(a))) {
        a.waterForaging = null;
        a.feeding = 0;
      }
      if (a.rest <= 0 || a.feeding > 0 || !_canFeed(a)) a.mousing = null;
      if (a.gone) {
        _leaveAt(k, a);
        continue;
      }
      if (a.fall > 0) {
        a.fall = math.max(0, a.fall - 40 * dt);
        continue;
      }
      if (!a.hidden && !s.dry) a.thirst += dt;
      if (a.rest > 0) {
        a.feeding = math.max(0, a.feeding - math.min(dt, a.rest));
        if (s.waterForager) _forageWater(a, dt);
        if (a.mousing case final elapsed?) {
          a.mousing = math.min(Creature.mousingDuration, elapsed + dt);
        }
        a.rest -= dt;
        if (a.rest <= 0) {
          a.mousing = null;
          a.waterForaging = null;
          if (s.waterForager) a.feeding = 0;
        }
        if (!a.hidden && !s.hunter && s.browse > 0) {
          final i = _cellAt(a.x, a.y);
          final bite = 0.03 * s.look.len * dt;
          pasture.grass[i] = math.max(0, pasture.grass[i] - bite);
          pasture.graze[i] += s.browse * dt;
        }
        if (a.rest <= 0 && a.drop) {
          a
            ..drop = false
            ..hidden = false
            ..fall = 26
            ..rest = _between(1, 4);
        } else if (a.rest <= 0) {
          a.hidden = false;
          _choose(a);
          _fixPath(a);
        }
        continue;
      }
      // Its goal steps out of the room the trunks keep. It stands out of
      // it itself: trees come up only at the end of a year, which steps
      // every animal out ([keepOffTrunks]).
      final clear = Trunks.clearance(s);
      final (tx, ty) = _clearOf(a.tx, a.ty, clear);
      a
        ..tx = tx
        ..ty = ty;
      final dx = a.tx - a.x, dy = a.ty - a.y;
      var v =
          s.speed *
          (a.leaving
              ? 1.3
              : a.fleeing
              ? 2.2
              : a.scared > 0
              ? 1.5
              : a.hunting
              ? 1.8
              : a.crossing != null
              ? 1.3
              : 1) *
          dt;
      if (a.scared > 0) a.scared -= dt;
      // The marsh is crossed at half the pace, but by swimmers.
      if (s.swim == 0 && pasture.slow[_cellAt(a.x, a.y)]) v *= 0.5;
      final ox = a.x, oy = a.y;
      if (dx.abs() < 0.01 && dy.abs() < 0.01) {
        // One leaving does not stop to graze on its way out.
        a
          ..x = a.tx
          ..y = a.ty
          ..rest = a.hurry || a.leaving
              ? 0.05
              : s.hunter
              ? _between(1, 5)
              : _between(2, 9)
          ..hurry = false;
        _moved(a, ox, oy);
        if (a.leaving && _out(a)) _leaveAt(k, a);
        continue;
      }
      if (a.axis == StepAxis.x && dx.abs() < 0.01) {
        a.axis = StepAxis.y;
      } else if (a.axis == StepAxis.y && dy.abs() < 0.01) {
        a.axis = StepAxis.x;
      }
      if (s.swim == 0 &&
          !_swimsOver(a) &&
          !_wet(a.x.floor(), a.y.floor(), a.leaving)) {
        final nx = a.axis == StepAxis.x
            ? a.x + dx.sign * math.min(v, dx.abs())
            : a.x;
        final ny = a.axis == StepAxis.y
            ? a.y + dy.sign * math.min(v, dy.abs())
            : a.y;
        if (_wet(nx.floor(), ny.floor(), a.leaving)) {
          if (a.axis == StepAxis.x ? dy.abs() > 0.01 : dx.abs() > 0.01) {
            a.axis = a.axis.other;
          } else {
            a
              ..tx = a.x
              ..ty = a.y;
          }
          continue;
        }
      }
      if (!_roundTrunks(a, a.axis == StepAxis.x ? dx : dy, v, clear)) {
        if (a.axis == StepAxis.x) {
          a
            ..x += dx.sign * math.min(v, dx.abs())
            ..dir = dx > 0 ? 0 : 2;
        } else {
          a
            ..y += dy.sign * math.min(v, dy.abs())
            ..dir = dy > 0 ? 1 : 3;
        }
      }
      _moved(a, ox, oy);
      if (a.gone || a.leaving && _out(a)) _leaveAt(k, a);
    }
    _hunt(dt);
    _keepApart();
  }

  // --- the trunks ---------------------------------------------------------

  (double, double) _clearOf(double x, double y, double clear) =>
      _trunks.clearOf(x, y, clear);

  /// Walks [a] round the trunks in its way, if any, on its leg along
  /// [Creature.axis], [d] still to go along it, [v] at most: up to the side
  /// of the square round them it meets, and once there aside along the
  /// other axis, past the nearer end of the square, after which it goes on.
  /// Only the trunks of the cell it stands on and of the one the leg ends
  /// in can be in the way: the squares stay inside their cells, and no leg
  /// is a cell long. Whether it met any: if not, it walks on as it would.
  bool _roundTrunks(Creature a, double d, double v, double clear) {
    final alongX = a.axis == StepAxis.x;
    final go = math.min(v, d.abs()), sign = d.sign;
    final at = alongX ? a.x : a.y, side = alongX ? a.y : a.x;
    final end = at + sign * go;
    // The square met: how far ahead its side is, where, and its ends
    // across the leg.
    var face = 0.0, near = double.infinity, lo = 0.0, hi = 0.0;
    final first = at.floor(), across = side.floor(), last = end.floor();
    // The cell it stands on, and the one the leg ends in.
    for (var cell = first; ; cell = last) {
      final boxes = alongX
          ? _trunks.boxes(cell, across, clear)
          : _trunks.boxes(across, cell, clear);
      for (var k = 0; k < boxes.length; k++) {
        final b = boxes[k];
        final l = across + (alongX ? b.y0 : b.x0);
        final h = across + (alongX ? b.y1 : b.x1);
        if (!(l < side && side < h)) continue;
        final f =
            cell +
            (alongX ? (sign > 0 ? b.x0 : b.x1) : (sign > 0 ? b.y0 : b.y1));
        final ahead = (f - at) * sign;
        if (ahead >= 0 && ahead < go && ahead < near) {
          near = ahead;
          face = f;
          lo = l;
          hi = h;
        }
      }
      if (cell == last) break;
    }
    if (near == double.infinity) return false;
    if (near > 0) {
      // Up to the side of the square.
      if (alongX) {
        a
          ..x = face
          ..dir = sign > 0 ? 0 : 2;
      } else {
        a
          ..y = face
          ..dir = sign > 0 ? 1 : 3;
      }
      return true;
    }
    // At its side: aside, toward the nearer end of the square; of two as
    // near, toward the goal.
    final goal = alongX ? a.ty : a.tx;
    final toLo = side - lo, toHi = hi - side;
    final up = toHi < toLo || toHi == toLo && goal > side;
    final to = up ? hi + _Trunks.past : lo - _Trunks.past;
    final step = side + (up ? 1 : -1) * math.min(v, (to - side).abs());
    if (alongX) {
      a
        ..y = step
        ..dir = up ? 1 : 3;
    } else {
      a
        ..x = step
        ..dir = up ? 0 : 2;
    }
    return true;
  }

  // --- the end of a year --------------------------------------------------

  void followPrey() {
    final leads = [
      for (final a in w.all)
        if (!a.leaving && !a.hidden && a.lead == null) a,
    ];
    for (final a in leads) {
      final s = a.species;
      if (!s.hunter) continue;
      final hungry = _packHunger(a) > _splitHunger;
      final pack = List.of(_followers(a));
      if (hungry && !s.solo && pack.length >= 3) {
        // Not enough for all: half the pack goes its own way.
        final part = pack.sublist(pack.length ~/ 2);
        final head = part.first;
        final home =
            _nearGood(s, head.x.floor(), head.y.floor(), 8, a) ?? head.home;
        for (final o in part) {
          o
            ..lead = identical(o, head) ? null : head
            ..home = home;
        }
        _groups = null;
        NatureTally.count(_tally.splits, s);
      } else {
        _trackPrey(a, hungry ? 15 : 6);
      }
    }
    for (final a in w.all) {
      if (a.lead case final lead?) a.home = lead.home;
    }
  }

  // --- choosing where to go -----------------------------------------------

  void _choose(Creature a) {
    final s = a.species;
    final cx = _clamp(a.x.floor()), cy = _clamp(a.y.floor());
    if (a.leaving) {
      _leave(a, cx, cy);
      return;
    }
    if (a.crossing case final c? when _crossOver(a, c, cx, cy)) return;
    if (s.solo && a.lead != null && a.age >= 1.5) {
      // The cub has grown and finds its own ground.
      a.lead = null;
      _groups = null;
      a.home = _nearGood(s, cx, cy, 5, a) ?? a.home;
    }
    final lead = a.lead;
    if (lead != null && !lead.leaving && lead.crossing == null) {
      // Stay with the group.
      a
        ..thirst = 0
        ..drinking = lead.drinking
        ..tx = lead.tx + (r.next() - 0.5) * 2.4
        ..ty = lead.ty + (r.next() - 0.5) * 2.4;
      if (!_canStand(a.tx.floor(), a.ty.floor())) {
        a
          ..tx = a.x
          ..ty = a.y;
      }
      a.axis = r.next() < 0.5 ? StepAxis.x : StepAxis.y;
      return;
    }
    if (lead != null) {
      // Its leader is leaving, or swimming over: it stays.
      a.lead = null;
      _groups = null;
    }
    a.drinking = false;
    if (a.thirstAt == 0) {
      a.thirstAt = _between(0.6, 1.0) * Nature.secondsPerYear;
    }
    if (a.thirst > a.thirstAt && !_trekking(a, cx, cy)) {
      _drink(a, cx, cy);
      return;
    }
    if (!s.hunter && s.browse > 0 && _graze(a, cx, cy)) return;
    _roam(a, cx, cy);
  }

  /// Whether [a], one lying in wait ([Species.ambush]), is on its way
  /// over the land to the water its prey drinks at: further from its place
  /// than it keeps to. Thirst does not turn it back to the water near it,
  /// as it turned the crocodile every year, which never got there
  /// (`docs/records/2026-10-31-crocodile-hunger-report.md`).
  bool _trekking(Creature a, int cx, int cy) {
    if (!a.species.ambush) return false;
    final (hx, hy) = a.home;
    return _hypot((cx - hx).toDouble(), (cy - hy).toDouble()) > _hunterRange;
  }

  /// Whether [a] is on the water leg of its [Creature.crossing]: it swims,
  /// whatever its kind's swim.
  bool _swimsOver(Creature a) {
    final c = a.crossing;
    if (c == null) return false;
    final (x, y) = c.to;
    return a.tx.floor() == x && a.ty.floor() == y;
  }

  /// [a], on cell ([cx], [cy]), on its way [c]: over its land down the
  /// side to side steps toward the shore it sets out from, and from there,
  /// or from the water, straight over to the cell it lands on, hurrying
  /// all the way. On the land of that cell's piece it is there: its home
  /// is where it stands, and one of a herd joins the first of its kind
  /// there that leads. Whether it is still on its way; one that lost it,
  /// off its land, stays where it is.
  bool _crossOver(Creature a, Crossing c, int cx, int cy) {
    final s = a.species;
    final id = map.piecesFor(s.swim).id;
    final (fx, fy) = c.from;
    final (lx, ly) = c.to;
    final i = cy * size + cx, landing = id[ly * size + lx];
    if (map.land[i] && id[i] == landing) {
      a
        ..crossing = null
        ..home = (cx, cy);
      if (!s.solo) {
        for (final o in w.all) {
          if (identical(o, a) ||
              o.species != s ||
              o.lead != null ||
              o.leaving ||
              o.crossing != null ||
              !_canStand(o.x.floor(), o.y.floor()) ||
              id[_cellAt(o.x, o.y)] != landing) {
            continue;
          }
          a.lead = o;
          _groups = null;
          break;
        }
      }
      return false;
    }
    if (!map.land[i] || (cx, cy) == (fx, fy)) {
      a
        ..tx = lx + 0.2 + r.next() * 0.6
        ..ty = ly + 0.2 + r.next() * 0.6
        ..axis = lx != cx ? StepAxis.x : StepAxis.y
        ..hurry = true;
      return true;
    }
    final steps = w.shoreSteps(s, c.from);
    if (steps[i] >= NatureMap.unreached) {
      a.crossing = null;
      return false;
    }
    var (ox, oy) = (0, 0);
    var best = steps[i];
    for (final (dx, dy) in _eight.take(4)) {
      final x = cx + dx, y = cy + dy;
      if (_inMap(x, y) && steps[y * size + x] < best) {
        best = steps[y * size + x];
        (ox, oy) = (dx, dy);
      }
    }
    final (bx, by) = _runDown(steps, cx + ox, cy + oy, ox, oy);
    a
      ..tx = bx + 0.2 + r.next() * 0.6
      ..ty = by + 0.2 + r.next() * 0.6
      ..axis = bx != cx ? StepAxis.x : StepAxis.y
      ..hurry = true;
    return true;
  }

  /// From cell ([x], [y]) on the same way ([ox], [oy]) while [steps] go
  /// down by one, [_run] cells in all at most: the cell it stops on.
  (int, int) _runDown(List<int> steps, int x, int y, int ox, int oy) {
    for (var n = 1; n < _run; n++) {
      final u = x + ox, v = y + oy;
      if (!_inMap(u, v) || steps[v * size + u] != steps[y * size + x] - 1) {
        break;
      }
      (x, y) = (u, v);
    }
    return (x, y);
  }

  /// To the nearest edge by land, or, for those that cross the sea, by
  /// land and water ([NatureMap.seaEdgeSteps]); on the edge, out. By land
  /// it goes side to side ([NatureMap.sideEdgeSteps]), as it steps, down
  /// the steps a few cells at a go, as one crossing to another piece; it
  /// rests no more than one in haste ([step]). Resting after each cell as
  /// one that grazes, and stepping over corners, a leave took years.
  void _leave(Creature a, int cx, int cy) {
    final i = _cellAt(a.x, a.y);
    final e = map.edgeSteps[i];
    final side = map.sideEdgeSteps;
    if (side[i] > 0 && side[i] < NatureMap.unreached) {
      // Side to side: steps over corners send it back and forth, two cells
      // of walking to a step.
      var (ox, oy) = (0, 0);
      var best = side[i];
      for (final (dx, dy) in _eight.take(4)) {
        final x = cx + dx, y = cy + dy;
        if (_inMap(x, y) && side[y * size + x] < best) {
          best = side[y * size + x];
          (ox, oy) = (dx, dy);
        }
      }
      final (bx, by) = _runDown(side, cx + ox, cy + oy, ox, oy);
      a
        ..tx = bx + 0.2 + r.next() * 0.6
        ..ty = by + 0.2 + r.next() * 0.6
        ..axis = ox != 0 ? StepAxis.x : StepAxis.y;
      return;
    }
    if (e > 0 && e < NatureMap.unreached) {
      // Joined to the edge only at a corner.
      var bx = cx, by = cy;
      for (final (dx, dy) in _eight) {
        final x = cx + dx, y = cy + dy;
        if (!_inMap(x, y)) continue;
        final j = y * size + x;
        if (map.land[j] && map.edgeSteps[j] < map.edgeSteps[by * size + bx]) {
          bx = x;
          by = y;
        }
      }
      a
        ..tx = bx + 0.2 + r.next() * 0.6
        ..ty = by + 0.2 + r.next() * 0.6
        ..axis = bx != cx ? StepAxis.x : StepAxis.y;
      return;
    }
    if (e == NatureMap.unreached && a.species.swim < Species.seaSwim) {
      // No way out by land: it is lost to the land all the same.
      a.gone = true;
      return;
    }
    var (ox, oy) = (0, 0);
    if (map.edge[i]) {
      // Out over a side with nothing shown beyond it.
      for (final (dx, dy) in _eight.take(4)) {
        final x = cx + dx, y = cy + dy;
        if (!_inMap(x, y) || _way[y * size + x] == _beyond) {
          (ox, oy) = (dx, dy);
          break;
        }
      }
    } else {
      // Those that go by sea head for the nearest side of the map, by land
      // and water round the mountains: one side to side step at a time,
      // to the first of the cells nearer the edge.
      final sea = map.seaEdgeSteps;
      var best = sea[i];
      for (final (dx, dy) in _eight.take(4)) {
        final x = cx + dx, y = cy + dy;
        if (_inMap(x, y) && sea[y * size + x] < best) {
          best = sea[y * size + x];
          (ox, oy) = (dx, dy);
        }
      }
      if (best == NatureMap.unreached) {
        // Shut in by the mountains: lost to the land all the same.
        a.gone = true;
        return;
      }
    }
    final (bx, by) = map.edge[i]
        ? (cx + ox, cy + oy)
        : _runDown(map.seaEdgeSteps, cx + ox, cy + oy, ox, oy);
    a
      ..tx = bx + 0.5 + (r.next() - 0.5) * 0.6
      ..ty = by + 0.5 + (r.next() - 0.5) * 0.6
      ..axis = bx != cx ? StepAxis.x : StepAxis.y;
  }

  /// Thirsty: down toward the nearest water, a few steps at a time; on the
  /// bank, or in the water but a hot spring, it drinks.
  void _drink(Creature a, int cx, int cy) {
    final drink = pasture.drinkSteps;
    final i = cy * size + cx;
    if (map.land[i] && drink[i] >= NatureMap.unreached || _shutIn(a, cx, cy)) {
      // No bank left to reach, or no step to take toward one: it goes off
      // to look for water beyond the edge, its group with it.
      for (final o in [a, ..._followers(a)]) {
        if (o.leaving) continue;
        o.leaving = true;
        NatureTally.count(_tally.leftForWater, o.species);
        NatureTally.count(_tally.thisYear.leftForWater, o.species);
      }
      return;
    }
    // In the water, or on its bank, it drinks; but never from a hot
    // spring, which a swimmer may stand in (R11 in
    // `docs/records/2026-10-27-world-nature-report.md`).
    final hot = map.fresh[i] && !map.drinkable[i];
    if (!map.land[i] && !hot || drink[i] <= 1) {
      a
        ..thirst = 0
        ..thirstAt = _between(0.6, 1.0) * Nature.secondsPerYear
        ..drinking = true
        ..rest = _between(2, 4)
        ..tx = a.x
        ..ty = a.y;
      return;
    }
    final way = [(cx, cy)];
    for (var k = 0; k < 4 && drink[way.last.$2 * size + way.last.$1] > 1; k++) {
      final (x, y) = way.last;
      var nx = x, ny = y;
      for (final (dx, dy) in _eight) {
        final u = x + dx, v = y + dy;
        if (!_inMap(u, v)) continue;
        final j = v * size + u;
        if (map.land[j] &&
            !pasture.closed[j] &&
            drink[j] < drink[ny * size + nx]) {
          nx = u;
          ny = v;
        }
      }
      if (nx == x && ny == y) break;
      way.add((nx, ny));
    }
    // The furthest of those steps it walks to along its axes. By a spur of
    // the mountains the way down bends, and both corners between it and
    // a step further on can fall on the rock: the walk was called off, and
    // the next choice went for water again, so the animal stood thirsty on
    // its cell for good, neither hunting nor grazing. A crocodile of the
    // jungle stood so 20 years, until it starved, and its young with it
    // (`docs/records/2026-10-31-crocodile-hunger-report.md`).
    var (x, y) = way.first;
    for (final (u, v) in way.reversed) {
      if (_reach(a, u + 0.5, v + 0.5) != null) {
        (x, y) = (u, v);
        break;
      }
    }
    a
      ..tx = x + 0.2 + r.next() * 0.6
      ..ty = y + 0.2 + r.next() * 0.6
      ..axis = r.next() < 0.5 ? StepAxis.x : StepAxis.y;
  }

  /// Whether [a], on cell ([cx], [cy]) of the land off the bank, can step
  /// to none of the cells on its four sides: the way to the water goes by
  /// a corner between two cells of rock, which it never passes. One that
  /// came in there, by the edge of the map, stood in it thirsty for good
  /// (`docs/records/2026-11-01-stuck-drinkers-report.md`).
  bool _shutIn(Creature a, int cx, int cy) {
    final i = cy * size + cx;
    if (!map.land[i] || pasture.drinkSteps[i] <= 1) return false;
    for (final (dx, dy) in _eight.take(4)) {
      if (_reach(a, cx + dx + 0.5, cy + dy + 0.5) != null) return false;
    }
    return true;
  }

  /// A grazing herd has no fixed place: it walks on to the most and the
  /// juiciest grass in sight, keeping a slowly turning heading, so over the
  /// years it wanders the land instead of circling one meadow. It keeps off
  /// the hunters it sees. Whether it found where to go.
  bool _graze(Creature a, int cx, int cy) {
    final s = a.species;
    final hunters = [
      for (final q in _near(cx.toDouble(), cy.toDouble(), 9))
        if (q.species.prey.containsKey(s) && !q.hidden) q,
    ];
    double fear(int x, int y) {
      var f = 0.0;
      for (final q in hunters) {
        f += math.max(0, 5 - _hypot(q.x - x, q.y - y)) * 0.12;
      }
      return f;
    }

    var head = a.head ?? r.next() * math.pi * 2;
    head += (r.next() - 0.5) * 0.5;
    // The edge of the land or water ahead turns it round.
    if (!_canStand(
      _round(cx + math.cos(head) * 3),
      _round(cy + math.sin(head) * 3),
    )) {
      head += math.pi * (0.5 + r.next());
    }
    a.head = head;
    final hx = math.cos(head), hy = math.sin(head);
    (int, int)? best;
    var bv = -1.0;
    for (var dy = -3; dy <= 3; dy++) {
      for (var dx = -3; dx <= 3; dx++) {
        final x = cx + dx, y = cy + dy;
        if (!_canStand(x, y) || _reach(a, x + 0.5, y + 0.5) == null) continue;
        final i = y * size + x;
        final v =
            pasture.fit(s, i) *
                pasture.grass[i] *
                (pasture.drinkSteps[i] <= 3 ? 1.25 : 1) +
            0.06 * (dx * hx + dy * hy) +
            r.next() * 0.1 -
            fear(x, y);
        if (v > bv) {
          bv = v;
          best = (x, y);
        }
      }
    }
    if (best == null) return false;
    a
      ..tx = best.$1 + 0.15 + r.next() * 0.7
      ..ty = best.$2 + 0.15 + r.next() * 0.7
      ..home = best
      ..axis = r.next() < 0.5 ? StepAxis.x : StepAxis.y;
    return true;
  }

  /// Hunters, and grazers that do not graze: a mother leads her young away
  /// from a grown one of her kind, a hungry hunter runs at its prey, and
  /// the rest keep to their home ground.
  void _roam(Creature a, int cx, int cy) {
    final s = a.species;
    a.hunting = false;
    final rivals = s.hunter ? _wary(a) : const <Creature>[];
    final reach = s.ground != 0 ? s.ground.toDouble() : 6.0;
    if (rivals.isNotEmpty && a.female && _hasYoung(a)) {
      for (final near in rivals) {
        if (_hypot(near.x - a.x, near.y - a.y) >= 3) continue;
        final d = math.max(0.1, _hypot(a.x - near.x, a.y - near.y));
        final tx = a.x + (a.x - near.x) / d * 4;
        final ty = a.y + (a.y - near.y) / d * 4;
        if (_canStand(tx.floor(), ty.floor())) {
          a
            ..tx = tx
            ..ty = ty
            ..hurry = true
            ..scared = 2
            ..home = (tx.floor(), ty.floor())
            ..axis = (tx - a.x).abs() > (ty - a.y).abs()
                ? StepAxis.x
                : StepAxis.y;
          return;
        }
        break;
      }
    }
    if (s.hunter && _packHunger(a) > _hungry) {
      final o = s.ambush
          ? _preyFor(a, atWater: true, within: _ambushDash)
          : _preyFor(a);
      final dash = s.ambush
          ? _ambushDash
          : s.forage || s.mice
          ? 5
          : 14;
      if (o != null &&
          _hypot(o.x - a.x, o.y - a.y) < dash &&
          _reach(a, o.x, o.y) != null) {
        a
          ..tx = o.x + (r.next() - 0.5) * 0.4
          ..ty = o.y + (r.next() - 0.5) * 0.4
          ..hurry = true
          ..hunting = true
          ..home = (o.x.floor(), o.y.floor())
          ..axis = r.next() < 0.5 ? StepAxis.x : StepAxis.y;
        return;
      }
    }
    if (s.hunter && r.next() < 0.3) _trackPrey(a, 3);
    // However it got its place, by the first drop, a split, a flight or
    // a chase, a hunter keeps it by water.
    if (s.hunter) a.home = _byWater(s, a.home);
    // Far from its place: head straight back to it, by a cell it can step
    // to. The cell nearest its place can be a corner it never reaches,
    // past rock and the edge of the map, and the walk there was called off
    // at every choice: a crocodile on its way to its bank stood so 18
    // years, thirsty, until it starved
    // (`docs/records/2026-11-01-croc-corner-report.md`).
    final range = s.hunter ? _hunterRange : 4;
    final (hx, hy) = a.home;
    (int, int)? best;
    if (_hypot((cx - hx).toDouble(), (cy - hy).toDouble()) > range) {
      var bd = 1e9;
      for (final (dx, dy) in _eight) {
        final x = cx + dx, y = cy + dy;
        if (!_canStand(x, y)) continue;
        final d =
            _hypot((x - hx).toDouble(), (y - hy).toDouble()) + r.next() * 0.5;
        if (d < bd && _reach(a, x + 0.5, y + 0.5) != null) {
          bd = d;
          best = (x, y);
        }
      }
      a.hurry = true;
      if (best != null) {
        a
          ..tx = best.$1 + 0.15 + r.next() * 0.7
          ..ty = best.$2 + 0.15 + r.next() * 0.7
          ..axis = r.next() < 0.5 ? StepAxis.x : StepAxis.y;
        return;
      }
    }
    // People it learnt to fear it keeps off as it keeps off its rivals;
    // without them nothing is taken off, and nothing more drawn. Feared
    // all round, it goes the least bad way rather than stand among them.
    final people = w.sense;
    var bv = -1.0, least = double.negativeInfinity;
    var feared = false;
    (int, int)? leastBad;
    for (final (dx, dy) in _eight) {
      final x = cx + dx, y = cy + dy;
      if (!_canStand(x, y)) continue;
      final i = y * size + x;
      var v =
          pasture.fit(s, i) * (s.hunter ? 1 : 0.4 + pasture.grass[i]) +
          r.next() * (s.hunter ? 0.9 : 0.35) -
          (rivals.isNotEmpty
              ? _unease(rivals, reach, x.toDouble(), y.toDouble())
              : 0);
      if (people != null) {
        final u = people.unease(s, x + 0.5, y + 0.5);
        if (u > 0) feared = true;
        v -= u;
      }
      final hd = _hypot((x - hx).toDouble(), (y - hy).toDouble());
      if (hd > range) v -= 0.12 * hd; // keep a home range
      if (v > bv) {
        bv = v;
        best = (x, y);
      }
      if (v > least) {
        least = v;
        leastBad = (x, y);
      }
    }
    if (feared) best ??= leastBad;
    if (best != null) {
      a
        ..tx = best.$1 + 0.15 + r.next() * 0.7
        ..ty = best.$2 + 0.15 + r.next() * 0.7;
    }
    a.axis = r.next() < 0.5 ? StepAxis.x : StepAxis.y;
  }

  // --- groups and kin -----------------------------------------------------

  /// The animals of each kind in the order of [Wildlife.all]; read off
  /// it when first asked after an animal came or went. Without the grid
  /// every search goes over every animal instead, so that the cases which
  /// check the grid check these too.
  Map<Species, List<Creature>>? _kinds;

  /// The followers of each leader in the order of [Wildlife.all]; read off
  /// it when first asked after a leader changed. Not kept without the
  /// grid, as [_kinds].
  Map<Creature, List<Creature>>? _groups;

  /// Animals came or went, and groups with them.
  void _changed() {
    _kinds = null;
    _groups = null;
  }

  /// The animals of kind [s], in the order of [Wildlife.all].
  List<Creature> _ofKind(Species s) {
    if (_grid == null) {
      return [
        for (final o in w.all)
          if (o.species == s) o,
      ];
    }
    final kinds = _kinds ??= () {
      final kinds = <Species, List<Creature>>{};
      for (final o in w.all) {
        (kinds[o.species] ??= []).add(o);
      }
      return kinds;
    }();
    return kinds[s] ?? const [];
  }

  /// The animals whose leader is [a], in the order of [Wildlife.all].
  List<Creature> _followers(Creature a) {
    if (_grid == null) {
      return [
        for (final o in w.all)
          if (identical(o.lead, a)) o,
      ];
    }
    final groups = _groups ??= () {
      final groups = HashMap<Creature, List<Creature>>.identity();
      for (final o in w.all) {
        if (o.lead case final lead?) (groups[lead] ??= []).add(o);
      }
      return groups;
    }();
    return groups[a] ?? const [];
  }

  bool _hasYoung(Creature a) => _followers(a).isNotEmpty;

  /// The hungriest of [a]'s group: the pack hunts when its leader or one of
  /// it is hungry.
  double _packHunger(Creature a) {
    var h = math.max(0.0, a.hunger);
    for (final o in _followers(a)) {
      h = math.max(h, o.hunger);
    }
    return h;
  }

  /// The places of the groups of kind [s] other than [a]'s: families of
  /// beavers, packs and lone hunters each hold their own ground.
  List<(int, int)> _homesOf(Species s, Creature? a) => [
    for (final o in _ofKind(s))
      if (!identical(o, a) && !o.leaving && o.lead == null) o.home,
  ];

  /// Whether ([x], [y]) is off the ground of every other group of kind [s].
  bool _freeGround(Species s, List<(int, int)> homes, double x, double y) {
    if (s.ground == 0) return true;
    for (final (hx, hy) in homes) {
      if (_hypot(hx - x, hy - y) < s.ground) return false;
    }
    return true;
  }

  /// The grown ones of its kind a lone hunter keeps apart from: grown males
  /// keep off each other, and a bear or a lynx mother keeps her young off
  /// every grown one of her kind (male bears kill cubs). A vixen does not:
  /// the dog fox brings food to her and the cubs.
  List<Creature> _wary(Creature a) {
    final s = a.species;
    if (!s.solo || a.age < 1.5 || a.lead != null) return const [];
    final young = _hasYoung(a);
    if (young && !s.apart) return const [];
    return [
      for (final o in _ofKind(s))
        if (!identical(o, a) &&
            !o.hidden &&
            !o.leaving &&
            o.age >= 1.5 &&
            !identical(o.lead, a) &&
            (young || !a.female && !o.female))
          o,
    ];
  }

  /// How uneasy ([x], [y]) is with [rivals] nearer than [reach].
  double _unease(List<Creature> rivals, double reach, double x, double y) {
    var f = 0.0;
    for (final o in rivals) {
      f += math.max(0, reach - _hypot(o.x - x, o.y - y)) * 0.25;
    }
    return f;
  }

  // --- the way ------------------------------------------------------------

  /// The water on the way from cell ([x0], [y0]) to cell ([x1], [y1]), the
  /// [first] leg along that axis and then the other; counting stops once
  /// it passes [most].
  int _wetOnWay(
    int x0,
    int y0,
    int x1,
    int y1,
    StepAxis first,
    bool leaving,
    int most,
  ) {
    var x = x0, y = y0, n = 0;
    for (final k in [first, first.other]) {
      if (k == StepAxis.x) {
        final dx = (x1 - x).sign;
        while (x != x1 && n <= most) {
          x += dx;
          n += _cost(x, y, leaving);
        }
      } else {
        final dy = (y1 - y).sign;
        while (y != y1 && n <= most) {
          y += dy;
          n += _cost(x, y, leaving);
        }
      }
    }
    return n;
  }

  /// The axis to set out along toward ([tx], [ty]) so as to cross no more
  /// water than [a] swims: its own first; null where neither will do.
  StepAxis? _reach(Creature a, double tx, double ty) {
    final x0 = a.x.floor(), y0 = a.y.floor();
    final x1 = tx.floor(), y1 = ty.floor();
    // Over the water only on the way it was set: to the cell it lands on.
    final most = (x1, y1) == a.crossing?.to
        ? math.max(a.species.swim, Wildlife.crossWater)
        : a.species.swim;
    for (final k in [a.axis, a.axis.other]) {
      if (_wetOnWay(x0, y0, x1, y1, k, a.leaving, most) <= most) return k;
    }
    return null;
  }

  /// A way that crosses more water than the animal swims is not taken.
  void _fixPath(Creature a) {
    if (a.tx == a.x && a.ty == a.y) return;
    final k = _reach(a, a.tx, a.ty);
    if (k != null) {
      a.axis = k;
    } else {
      a
        ..tx = a.x
        ..ty = a.y
        ..hurry = false;
    }
  }

  // --- hunting ------------------------------------------------------------

  /// Whether [q] is a hunter that goes after prey on its own or leads
  /// others to it: those count as rivals for the prey near them.
  bool _rival(Creature q, Creature a) =>
      !identical(q, a) &&
      q.species.hunter &&
      !q.hidden &&
      !q.leaving &&
      q.lead == null;

  /// The prey worth going for: the main prey counts most, so a far herd of
  /// deer beats a beaver next door; prey that other hunters already work
  /// counts less, and a lone hunter keeps off another's ground.
  ///
  /// The best is the one of the least score, the first of equals in the
  /// order of [Wildlife.all]. With the grid the search goes out ring by
  /// ring of buckets and stops where no prey further on can score less.
  /// [atWater] counts only prey at the water's edge, come to drink, and
  /// [within] only prey nearer than so many cells: a far antelope would
  /// beat a hare close by, and one lying in wait rushes at neither.
  Creature? _preyFor(
    Creature a, {
    bool atWater = false,
    double within = double.infinity,
  }) {
    final s = a.species;
    final homes = s.ground != 0 ? _homesOf(s, a) : const <(int, int)>[];
    final kin = _wary(a);
    final grid = _grid;
    Creature? best;
    var bs = 1e9;

    void consider(Creature o) {
      final value = s.prey[o.species];
      if (value == null || o.hidden || o.leaving || _spared(o)) return;
      if (atWater && pasture.drinkSteps[_cellAt(o.x, o.y)] > _ambushWater) {
        return;
      }
      final d = _hypot(o.x - a.x, o.y - a.y);
      if (d >= within) return;
      final base = (d + 2) / value;
      if (base > bs) return;
      final sc =
          base +
          6 * _crowd(a, o) +
          (_freeGround(s, homes, o.x, o.y) ? 0 : 12) +
          (kin.isNotEmpty
              ? 4 *
                    _unease(
                      kin,
                      s.ground != 0 ? s.ground.toDouble() : 6,
                      o.x,
                      o.y,
                    )
              : 0);
      if (sc < bs || sc == bs && best != null && o.id < best!.id) {
        if (_reach(a, o.x, o.y) == null) return; // prey over wide water
        bs = sc;
        best = o;
      }
    }

    if (grid == null || _out(a)) {
      for (final o in w.all) {
        consider(o);
      }
      return best;
    }
    var most = 0.0;
    for (final v in s.prey.values) {
      most = math.max(most, v);
    }
    final bx = _clamp(a.x.floor()) ~/ _bucket;
    final by = _clamp(a.y.floor()) ~/ _bucket;
    for (var ring = 0; ring < _side; ring++) {
      // Nothing in this ring stands nearer than this.
      final nearest = math.max(0, (ring - 1) * _bucket).toDouble();
      if ((nearest + 2) / most > bs) break;
      for (var y = by - ring; y <= by + ring; y++) {
        if (y < 0 || y >= _side) continue;
        final edge = y == by - ring || y == by + ring;
        for (var x = bx - ring; x <= bx + ring; x += edge ? 1 : 2 * ring) {
          if (x >= 0 && x < _side) {
            for (final o in grid[y * _side + x]) {
              consider(o);
            }
          }
          if (ring == 0) break;
        }
      }
    }
    return best;
  }

  /// How many hunters other than [a] that hunt [o]'s kind stand nearer
  /// than 6 cells to it.
  int _crowd(Creature a, Creature o) {
    var n = 0;
    final grid = _grid;
    if (grid == null) {
      for (final q in w.all) {
        if (_rival(q, a) &&
            q.species.prey.containsKey(o.species) &&
            _hypot(q.x - o.x, q.y - o.y) < 6) {
          n++;
        }
      }
      return n;
    }
    _visit(o.x, o.y, 6, (q) {
      if (_rival(q, a) && q.species.prey.containsKey(o.species)) n++;
    });
    return n;
  }

  /// A hunter's place follows its prey, but no further from water than
  /// [_byWater] lets it; one lying in wait goes along its bank instead.
  void _trackPrey(Creature a, double step) {
    final o = _preyFor(a);
    if (o == null) return;
    if (a.species.ambush) {
      // To where its prey comes to the water, or else nearest the prey.
      final s = a.species;
      final t = _preyFor(a, atWater: true) ?? o;
      final (:on, :nearest) = _alongBank(
        _byWater(s, a.home),
        t.x,
        t.y,
        step.round(),
      );
      final (bx, by) = nearest;
      if (_packHunger(a) > _hungry &&
          _hypot(bx + 0.5 - t.x, by + 0.5 - t.y) > _ambushDash) {
        // Its bank does not come near: hungry, it goes over the land to
        // the water its prey drinks at.
        a.home = _byWater(s, (_clamp(t.x.floor()), _clamp(t.y.floor())));
      } else {
        a.home = on;
      }
      return;
    }
    final (hx, hy) = a.home;
    final bd = _hypot(o.x - hx, o.y - hy);
    if (bd > 3) {
      final k = math.min(1, step / bd);
      a.home = _byWater(a.species, (
        _round(hx + (o.x - hx) * k),
        _round(hy + (o.y - hy) * k),
      ));
    }
  }

  /// The cell of the bank within [_bankReach] cells of walking along it
  /// from the bank cell [home] that lies [nearest] ([tx], [ty]), and the
  /// cell [on] the way to it [steps] cells from [home]; both [home] off a
  /// bank. The place of one lying in wait follows its prey to where it
  /// drinks so, and never leaves the water. A crocodile whose place went
  /// straight after a herd, over the dry land, never got there, for thirst
  /// sent it back to the water near it every year, and starved
  /// (`docs/records/2026-10-31-crocodile-hunger-report.md`).
  ({(int, int) on, (int, int) nearest}) _alongBank(
    (int, int) home,
    double tx,
    double ty,
    int steps,
  ) {
    final (hx, hy) = home;
    final drink = pasture.drinkSteps;
    if (!_inMap(hx, hy) || drink[hy * size + hx] > 1) {
      return (on: home, nearest: home);
    }
    final start = hy * size + hx;
    final from = HashMap<int, int>()..[start] = start;
    final queue = [start];
    final dist = [0];
    var best = start;
    var bd = _hypot(hx + 0.5 - tx, hy + 0.5 - ty);
    for (var h = 0; h < queue.length; h++) {
      final i = queue[h];
      final x = i % size, y = i ~/ size;
      final d = _hypot(x + 0.5 - tx, y + 0.5 - ty);
      if (d < bd) {
        bd = d;
        best = i;
      }
      if (dist[h] >= _bankReach) continue;
      for (final (dx, dy) in _eight) {
        final u = x + dx, v = y + dy;
        final j = v * size + u;
        if (!_canStand(u, v) || drink[j] > 1 || from.containsKey(j)) continue;
        from[j] = i;
        queue.add(j);
        dist.add(dist[h] + 1);
      }
    }
    final way = [best];
    while (way.last != start) {
      way.add(from[way.last]!);
    }
    // The way runs back from the best cell to home: [steps] from its end.
    final at = way[math.max(0, way.length - 1 - steps)];
    return (on: (at % size, at ~/ size), nearest: (best % size, best ~/ size));
  }

  /// [home], or, for a hunter of kind [s] that drinks, where [home] lies
  /// more than [_homeWater] steps from a bank, the cell that far from one
  /// on the way down to the nearest bank from it; for one lying in wait
  /// ([Species.ambush]) the bank itself.
  (int, int) _byWater(Species s, (int, int) home) {
    final (hx, hy) = home;
    if (!s.hunter || s.dry || !_inMap(hx, hy)) return home;
    final drink = pasture.drinkSteps;
    final most = s.ambush ? 1 : _homeWater;
    var x = hx, y = hy;
    while (true) {
      final d = drink[y * size + x];
      if (d <= most || d >= NatureMap.unreached) return (x, y);
      var nx = x, ny = y;
      for (final (dx, dy) in _eight) {
        final u = x + dx, v = y + dy;
        if (!_inMap(u, v)) continue;
        if (drink[v * size + u] < drink[ny * size + nx]) {
          nx = u;
          ny = v;
        }
      }
      if (nx == x && ny == y) return (x, y);
      x = nx;
      y = ny;
    }
  }

  /// Hungry hunters catch prey right next to them; the catch feeds as many
  /// of the group as it has meat, the hungriest first. Long hunger kills.
  void _hunt(double dt) {
    final gone = HashSet<Creature>.identity();
    for (final a in w.all) {
      final s = a.species;
      if (!s.hunter || a.hidden || a.leaving) continue;
      a.hunger = math.max(0, a.hunger + dt * _hungerRate(w.foodRatio[s] ?? 1));
      final i = _cellAt(a.x, a.y);
      final h = pasture.habitat[i];
      if (s.mice) {
        // Mice and voles, too small to show: most in the grass, fewer in
        // the wood; in fruit groves it eats apples and nuts as well.
        final f = switch (h) {
          Habitat.meadow || Habitat.edge => 1.3,
          Habitat.grove => 1.2,
          Habitat.forest || Habitat.sand => 0.8,
          Habitat.rock => 0.3,
          _ => 0.0,
        };
        a.hunger = math.max(0, a.hunger - dt * f);
        if (s == Species.fox) {
          if (f <= 0 || !_canFeed(a) || a.feeding > 0) {
            a.mousing = null;
          } else if (a.mousing == null && a.rest >= Creature.mousingDuration) {
            a.mousing = 0;
          }
        }
      }
      if (s.forage) {
        // Fruit, nuts and roots in the wood; berries on the tundra.
        final f = switch (h) {
          Habitat.grove => 3.0,
          Habitat.forest || Habitat.edge => 1.5,
          Habitat.meadow when w.berriesOnLand => 1.2,
          _ => 0.0,
        };
        a.hunger = math.max(0, a.hunger - dt * f);
      }
      if (s.scavenger) {
        // Carrion, eggs and fish on the shore, and carrion inland: of all
        // hunters it finds the most outside the hunt.
        final f = h == null
            ? 0.0
            : pasture.nearWater[i] || map.coast[i]
            ? 3.5
            : 1.3;
        a.hunger = math.max(0, a.hunger - dt * f);
      }
      if (a.hunger > _starve) {
        gone.add(a);
        NatureTally.count(_tally.starved, s);
        NatureTally.count(_tally.thisYear.starved, s);
        continue;
      }
      // The pack hunts with its leader.
      if (a.lead != null || _packHunger(a) < _hungry) continue;
      if (!s.stalk) {
        // Prey sees the hunter coming and shies away; a stalker it does
        // not see.
        for (final o in _near(a.x, a.y, 2)) {
          if (!s.prey.containsKey(o.species) ||
              o.hidden ||
              o.leaving ||
              o.fleeing ||
              r.next() >= 0.8 * dt) {
            continue;
          }
          final d = math.max(0.1, _hypot(o.x - a.x, o.y - a.y));
          final tx = o.x + (o.x - a.x) / d * 3;
          final ty = o.y + (o.y - a.y) / d * 3;
          if (_canStand(tx.floor(), ty.floor())) {
            o
              ..tx = tx
              ..ty = ty
              ..rest = 0
              ..hurry = true
              ..scared = 1.5
              ..axis = (o.x - a.x).abs() > (o.y - a.y).abs()
                  ? StepAxis.x
                  : StepAxis.y;
            _fixPath(o);
          }
        }
      }
      // The nearest, the first in id of equals.
      Creature? nearest;
      var pd = 1.3;
      _visit(a.x, a.y, 1.3, (o) {
        if (!s.prey.containsKey(o.species) ||
            o.hidden ||
            o.leaving ||
            gone.contains(o) ||
            _spared(o)) {
          return;
        }
        final d = _hypot(o.x - a.x, o.y - a.y);
        if (d < pd || d == pd && o.id < nearest!.id) {
          pd = d;
          nearest = o;
        }
      });
      final prey = nearest;
      if (prey == null || r.next() > 1.5 * dt) continue;
      gone.add(prey);
      final c = w.pieceOf(prey);
      final key = _kindOn(prey.species, c);
      if (_left?[key] case final n?) _left![key] = n - 1;
      NatureTally.count(_tally.kills, s);
      final group = [a, ..._followers(a)]
        ..sort((p, q) {
          final c = q.hunger.compareTo(p.hunger);
          return c != 0 ? c : p.id.compareTo(q.id);
        });
      for (var k = 0; k < prey.species.meat && k < group.length; k++) {
        final fed = group[k]..hunger = 0;
        fed.mousing = null;
        if (_canFeed(fed)) fed.feeding = 2;
      }
    }
    if (gone.isEmpty) return;
    final grid = _grid;
    if (grid != null) {
      for (final o in gone) {
        grid[_key(o.x, o.y)].remove(o);
      }
    }
    w.remove(gone);
    _changed();
  }

  /// One unpictured fish or shellfish catch within an existing rest. These
  /// species' food supply is already represented by their suitable banks;
  /// the scene neither consumes random numbers nor changes population balance.
  void _forageWater(Creature a, double dt) {
    if (!_canFeed(a) || !_aquaticBank(a)) {
      a.waterForaging = null;
      a.feeding = 0;
      return;
    }
    final elapsed = a.waterForaging;
    if (elapsed == null && a.rest < Creature.waterForagingDuration) return;
    final before = elapsed ?? 0;
    final after = math.min(
      Creature.waterForagingDuration,
      before + math.min(dt, a.rest),
    );
    if (before < Creature.waterSearchDuration &&
        after >= Creature.waterSearchDuration) {
      a.feeding = Creature.waterForagingDuration - after;
    }
    a.waterForaging = after;
  }

  bool _aquaticBank(Creature a) {
    final x = a.x.floor(), y = a.y.floor();
    if (!_inMap(x, y)) return false;
    final i = y * size + x;
    if (!map.land[i] || pasture.closed[i]) return false;
    final water = a.species == Species.otter ? map.drinkable : map.sea;
    for (final (dx, dy) in _eight) {
      final u = x + dx, v = y + dy;
      if (!_inMap(u, v)) continue;
      final j = v * size + u;
      if (water[j] && !pasture.closed[j]) return true;
    }
    return false;
  }

  /// A meal never delays escape, a crossing, a drink or arrival.
  bool _canFeed(Creature a) =>
      !a.hidden &&
      !a.drop &&
      a.fall <= 0 &&
      !a.leaving &&
      !a.gone &&
      !a.fleeing &&
      a.scared <= 0 &&
      !a.drinking &&
      a.crossing == null;

  /// A mother sees a grown one of her kind coming and leads her young away
  /// at once.
  void _keepApart() {
    for (final a in w.all) {
      final s = a.species;
      if (!s.apart || !a.female || a.hidden || a.leaving || a.scared > 0) {
        continue;
      }
      final young = _followers(a);
      if (young.isEmpty) continue;
      Creature? near;
      for (final o in _wary(a)) {
        if (_hypot(o.x - a.x, o.y - a.y) < 4) {
          near = o;
          break;
        }
      }
      if (near == null) continue;
      final d = math.max(0.1, _hypot(a.x - near.x, a.y - near.y));
      for (final reach in const [6, 4, 2]) {
        final tx = a.x + (a.x - near.x) / d * reach;
        final ty = a.y + (a.y - near.y) / d * reach;
        // Not over more water than she swims, a mountain or off the map.
        if (!_canStand(tx.floor(), ty.floor()) || _reach(a, tx, ty) == null) {
          continue;
        }
        for (final o in [a, ...young]) {
          o
            ..tx = tx + (identical(o, a) ? 0 : r.next() - 0.5)
            ..ty = ty + (identical(o, a) ? 0 : r.next() - 0.5);
          if (!_canStand(o.tx.floor(), o.ty.floor())) {
            o
              ..tx = tx
              ..ty = ty;
          }
          o
            ..rest = 0
            ..hurry = true
            ..scared = 2
            ..axis = (tx - o.x).abs() > (ty - o.y).abs()
                ? StepAxis.x
                : StepAxis.y;
        }
        // Each sets out along an axis that keeps to that; a young one with
        // none, its goal a little off hers, stays where it is.
        for (final o in [a, ...young]) {
          _fixPath(o);
        }
        a.home = (tx.floor(), ty.floor());
        break;
      }
    }
  }

  // --- placing ------------------------------------------------------------

  Pieces _piecesOf(Species s) => map.piecesFor(s.swim);

  /// The nearest cell of kind [s]'s from ([x], [y]), at least [rmin] steps
  /// away by land, with grass on it and off the ground of others of the
  /// kind but [a]'s; else any good cell of theirs ([_goodCell]).
  (int, int)? _nearGood(Species s, int x, int y, int rmin, Creature? a) {
    final homes = _homesOf(s, a);
    final start = _clamp(y) * size + _clamp(x);
    final dist = Int32List(size * size)..fillRange(0, size * size, -1);
    dist[start] = 0;
    final queue = [start];
    for (var h = 0; h < queue.length; h++) {
      final i = queue[h], d = dist[i];
      final cx = i % size, cy = i ~/ size;
      if (d >= rmin &&
          pasture.fit(s, i) >= 0.6 &&
          pasture.grass[i] >= pasture.grassMax[i] * 0.5 &&
          _freeGround(s, homes, cx.toDouble(), cy.toDouble())) {
        return (cx, cy);
      }
      for (final (dx, dy) in _eight) {
        final u = cx + dx, v = cy + dy;
        if (!_inMap(u, v)) continue;
        final j = v * size + u;
        if (map.land[j] && dist[j] < 0) {
          dist[j] = d + 1;
          queue.add(j);
        }
      }
    }
    return _goodCell(s, null);
  }

  /// A random cell of kind [s]'s, on [piece] where given, off the ground
  /// of the others of its kind if it can be; null where the kind has no
  /// ground at all.
  (int, int)? _goodCell(Species s, int? piece) {
    final homes = _homesOf(s, null);
    final pieces = _piecesOf(s);
    final cells = size * size;
    for (var t = 0; t < 1200; t++) {
      final i = (r.next() * cells).floor();
      if (pasture.fit(s, i) >= (t < 1000 ? 0.6 : 0.01) &&
          (piece == null || pieces.id[i] == piece) &&
          (t >= 600 ||
              _freeGround(
                s,
                homes,
                (i % size).toDouble(),
                (i ~/ size).toDouble(),
              ))) {
        return (i % size, i ~/ size);
      }
    }
    // The sketch fell back on the middle of the map, water or not; the
    // first cell of theirs will do, and none where they have none.
    for (var i = 0; i < cells; i++) {
      if (pasture.fit(s, i) > 0 && (piece == null || pieces.id[i] == piece)) {
        return (i % size, i ~/ size);
      }
    }
    return null;
  }

  /// Where newcomers of kind [s] step in: land on the edge of the map, on
  /// [piece] where given; the sea for those that go by sea.
  (int, int)? _edgeCell(Species s, int? piece) {
    final bySea = s.swim >= Species.seaSwim;
    final pieces = _piecesOf(s);
    final edges = _edges[map] ??= [
      for (var i = 0; i < size * size; i++)
        if (map.edge[i]) i,
    ];
    if (edges.isEmpty) return null;
    for (var t = 0; t < 400; t++) {
      final i = edges[(r.next() * edges.length).floor()];
      if (piece != null && !bySea && pieces.id[i] != piece) continue;
      if (map.land[i] || bySea && map.sea[i]) return (i % size, i ~/ size);
    }
    return null;
  }

  /// Where a group of newcomers of kind [s] steps in ([_edgeCell]) and the
  /// place it heads for ([_nearGood]), on land it can walk to that place
  /// over. Tried again where the place lies on other land: the search for
  /// it goes by the corners too, and a walker, a side at a time, never
  /// leaves a cell of the edge shut on its four sides. Newcomers stepped
  /// in there and stood in it for good, thirsty
  /// (`docs/records/2026-11-01-stuck-drinkers-report.md`).
  ({(int, int) at, (int, int) home})? _wayIn(Species s, int? piece) {
    final pieces = _piecesOf(s);
    for (var t = 0; t < 8; t++) {
      final e = _edgeCell(s, piece);
      if (e == null) return null;
      final (ex, ey) = e;
      final home = _nearGood(s, ex, ey, 3, null);
      if (home == null) return null;
      final (hx, hy) = home;
      if (s.swim >= Species.seaSwim ||
          pieces.id[ey * size + ex] == pieces.id[hy * size + hx]) {
        return (at: e, home: home);
      }
    }
    return null;
  }

  /// Where a group of the first animals settles: as the land would hold
  /// them after long years, not at random. Herds take the best grass near
  /// water and spread over it; hunters settle by their prey, apart from
  /// others that hunt the same.
  (int, int)? _settle(Species s, double spacing, int? piece) {
    final pieces = _piecesOf(s);
    final homes = _homesOf(s, null);
    final placed = [
      for (final o in w.all)
        if (!o.leaving) o,
    ];
    final cells = size * size;
    (int, int)? best;
    var bv = -1.0;
    for (var t = 0; t < 120; t++) {
      final i = (r.next() * cells).floor();
      final x = i % size, y = i ~/ size;
      final fit = pasture.fit(s, i);
      if (fit < 0.6 ||
          piece != null && pieces.id[i] != piece ||
          !_freeGround(s, homes, x.toDouble(), y.toDouble())) {
        continue;
      }
      var nearest = 1e9;
      for (final (hx, hy) in homes) {
        nearest = math.min(
          nearest,
          _hypot((hx - x).toDouble(), (hy - y).toDouble()),
        );
      }
      final apart = math.min(1, nearest / spacing);
      double v;
      if (!s.hunter) {
        final drink = pasture.drinkSteps[i];
        v =
            fit *
            (s.browse > 0 ? pasture.grassMax[i] : 1) *
            (drink <= 3
                ? 1.25
                : drink > 8
                ? 0.6
                : 1) *
            apart;
      } else {
        var food = 0.0, crowd = 0;
        for (final o in placed) {
          final d = _hypot(o.x - x, o.y - y);
          final value = s.prey[o.species];
          if (value != null && d < 10) {
            food += value * o.species.meat / (1 + d / 3);
          }
          if (o.species != s &&
              o.species.hunter &&
              o.lead == null &&
              d < 8 &&
              s.prey.keys.any(o.species.prey.containsKey)) {
            crowd++;
          }
        }
        // Those that feed outside the hunt need less prey round them.
        final fed = s.mice || s.forage || s.scavenger ? 1 + food / 4 : food;
        v = fit * fed * apart / (1 + crowd);
      }
      v *= 0.85 + r.next() * 0.3;
      if (v > bv) {
        bv = v;
        best = (x, y);
      }
    }
    return best ?? _goodCell(s, piece);
  }

  /// A group's size: one between the smallest and the largest group, the
  /// largest as often as the rest.
  int _groupSize(Species s, int total) {
    final (g0, g1) = s.group;
    return math.min(total, _round(_between(g0.toDouble(), g1 + 0.49)));
  }

  void place(Species s, int total, double t0, double t1, int? piece) {
    final pieces = _piecesOf(s);
    final (g0, g1) = s.group;
    var good = 0;
    for (var i = 0; i < size * size; i++) {
      if (map.land[i] &&
          pasture.fit(s, i) >= 0.6 &&
          (piece == null || pieces.id[i] == piece)) {
        good++;
      }
    }
    final spacing = math.max(
      3.0,
      math.sqrt(good / math.max(1, total / ((g0 + g1) / 2))) * 0.8,
    );
    while (total > 0) {
      final n = _groupSize(s, total);
      total -= n;
      final home = _settle(s, spacing, piece);
      if (home == null) return;
      final (hx, hy) = home;
      Creature? lead;
      final wait = _between(t0, t1);
      for (var k = 0; k < n; k++) {
        var x = hx + 0.5, y = hy + 0.5;
        for (var t = 0; t < 8; t++) {
          final px = hx + r.next() * 3 - 1, py = hy + r.next() * 3 - 1;
          if (_canStand(px.floor(), py.floor())) {
            x = px;
            y = py;
            break;
          }
        }
        final a = Creature(
          id: w.newId(),
          species: s,
          x: x,
          y: y,
          home: home,
          rest: wait + k * 0.12 + 0.01,
          age: _between(1, s.life * 0.6),
          life: s.life * _between(0.75, 1.2),
          lead: lead,
          dir: (r.next() * 4).floor(),
          hidden: true,
          drop: true,
          female: r.next() < 0.5,
        );
        lead ??= a;
        w.add(a);
        _changed();
      }
    }
  }

  int arrive(Species s, int total, double delay, int? piece) {
    var nth = 0;
    while (total > 0) {
      final n = _groupSize(s, total);
      total -= n;
      final way = _wayIn(s, piece);
      if (way == null) return nth;
      final (at: (ex, ey), :home) = way;
      final (hx, hy) = home;
      Creature? lead;
      final wait = delay + r.next() * Nature.secondsPerYear * 0.5;
      for (var k = 0; k < n; k++) {
        final a = Creature(
          id: w.newId(),
          species: s,
          x: ex + r.next() * 0.6,
          y: ey + r.next() * 0.6,
          tx: hx + r.next() * 2 - 1,
          ty: hy + r.next() * 2 - 1,
          home: home,
          rest: wait + k * 0.6,
          age: _between(1, s.life * 0.6),
          life: s.life * _between(0.75, 1.2),
          lead: lead,
          hidden: true,
          female: r.next() < 0.5,
        );
        // Lone ones come as she and he, so they can breed.
        if (s.solo) a.female = nth.isEven;
        nth++;
        lead ??= a;
        w.add(a);
        _changed();
      }
    }
    return nth;
  }
}

/// The trunks of a world's [forest], [size] cells across, as a walking
/// animal goes round them: the squares of [Trunks.boxes].
final class _Trunks {
  _Trunks(this.forest, this.size);

  final Forest forest;
  final int size;

  /// How far past the side of a square round trunks a place pushed out of
  /// it lies: less than half the [Trunks.room] left between two.
  static const past = 0.004;

  /// The squares round the trunks on cell ([cx], [cy]) an animal that keeps
  /// [clear] round them stays out of, from the cell's corner
  /// ([Trunks.shape]); none off the map.
  List<TrunkBox> boxes(int cx, int cy, double clear) {
    if (cx < 0 || cy < 0 || cx >= size || cy >= size) return const [];
    final spots = forest.trunks(cy * size + cx);
    return spots == 0 ? const [] : Trunks.shape(spots, clear);
  }

  /// ([x], [y]), or, inside a square round trunks, the nearest place out
  /// of it: just past its nearest side, in the same cell.
  (double, double) clearOf(double x, double y, double clear) {
    final cx = x.floor(), cy = y.floor();
    for (final b in boxes(cx, cy, clear)) {
      final x0 = cx + b.x0, x1 = cx + b.x1, y0 = cy + b.y0, y1 = cy + b.y1;
      if (!(x0 < x && x < x1 && y0 < y && y < y1)) continue;
      final left = x - x0, right = x1 - x;
      final up = y - y0, down = y1 - y;
      final near = math.min(math.min(left, right), math.min(up, down));
      if (near == left) return (x0 - past, y);
      if (near == right) return (x1 + past, y);
      if (near == up) return (x, y0 - past);
      return (x, y1 + past);
    }
    return (x, y);
  }
}
