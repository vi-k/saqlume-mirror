import 'dart:math' as math;

import '../nature/creature.dart';
import '../nature/nature.dart';
import '../nature/nature_map.dart';
import '../world_random.dart';
import 'building.dart';
import 'digging.dart';
import 'ferrying.dart';
import 'fog.dart';
import 'food.dart';
import 'people_map.dart';
import 'person.dart';
import 'quarrying.dart';
import 'rafting.dart';
import 'tribe.dart';

/// How far from the camp a gatherer goes, in cells along one axis, at
/// least and at most.
const _nearest = 4, _farthest = 5;

/// How often a goal for a trip is drawn before the person stays at camp.
const _tries = 16;

/// How many steps farther from the camp than the place a trip starts from
/// its goal may be, by the ways.
const _detour = _farthest + 2;

/// A step of [dt] seconds of the sketch for the people of [t] on [m], in
/// the order of their ids, drawing on [r] only.
///
/// They walk as animals do: a leg along one axis at a time, from the place
/// they stood at the start of the step ([Person.px], [Person.py]). A goal
/// far off, or one the straight way to is not open to, is walked by the
/// ways to it ([PeopleMap.waysTo]); a goal off their piece of land (across
/// a river) is given up. At the camp they rest, go out to gather, rest out
/// there and come back; a tribe that [Tribe.moving] walks to its new camp.
///
/// Under a [fog] they gather only on land seen, and a scout or two go out
/// when the tribe must look farther ([_needScout]): from the camp, or,
/// where they eat, a gatherer fed out there goes on.
///
/// With [food] they eat: the hungry go out for food ([Feeding.setOut]) and
/// eat where they come ([Feeding.arrive]); one come to drink goes on to
/// food near by when hungry ([Feeding.drank]), back to the camp otherwise,
/// and a mover who went round by water goes on to the new camp. The sick
/// stand where they are, and the hurt stay at the camp until they are
/// well. Who runs from fire or lava ([Task.flee]), or walks to a new camp
/// ([Task.move]), goes at once, rested or not, the sick too when they run,
/// and rests where they come.
///
/// Where [shun] is given, no trip and no scout goes to a cell it shuns:
/// one near an animal they know is too dangerous for one alone.
///
/// With [digging], one rested at the camp and not sent to scout may be
/// sent to dig a well ([Digging.send]), and a digger come where they went
/// works on or goes home ([Digging.arrive]). With [rafting], one not sent to
/// dig may be sent to tie a raft ([Rafting.send]), and a rafter come where
/// they went carries poles or lays a trip ([Rafting.arrive]). With
/// [quarrying], one not sent to dig or tie may be sent to quarry stone
/// ([Quarrying.send]), and a quarrier come where they went works on or goes
/// home ([Quarrying.arrive]). With [building], one not sent to dig, tie or
/// quarry may be sent to build a dwelling ([Building.send]), a builder
/// come where they went goes on ([Building.arrive]) or rests at the
/// camp, and one whose work at the camp is over works on or rests
/// ([Building.worked]). A gatherer fed out there, not sent to scout, may
/// be called to build ([Building.sendFromField]).
///
/// With [ferrying], who rides a raft stands on it and does not walk, and
/// one whose step leads off a landing onto the water of a raft, bringing
/// them nearer their goal, waits at the edge of the landing for it
/// ([Ferrying.wait]). Without, the water of a raft is walked as land.
void walkPeople(
  Tribe t,
  PeopleMap m,
  double dt,
  WorldRandom r, {
  Fog? fog,
  Feeding? food,
  bool Function(int cell)? shun,
  Building? building,
  Digging? digging,
  Rafting? rafting,
  Quarrying? quarrying,
  Ferrying? ferrying,
}) {
  double between(double a, double b) => a + r.next() * (b - a);
  final scouting = _Scouting(t, m, fog, food, shun);
  if (t.scoutRest > 0) t.scoutRest = math.max(0, t.scoutRest - dt);
  if (!t.people.any((q) => q.task == Task.scout)) t.sinceScout += dt;
  for (final p in t.people) {
    p
      ..px = p.x
      ..py = p.y;
    // The raft carries its riders.
    if (ferrying != null && ferrying.rides(p)) continue;
    // Who runs from fire or lava, or walks to a new camp, goes at once,
    // rested or not; who runs, sick or not.
    if (p.task == Task.flee || p.task == Task.move) p.rest = 0;
    if (p.sick > 0 && p.task != Task.flee) continue;
    if (p.rest > 0) {
      p.rest -= dt;
      if (p.rest <= 0 && p.task == Task.rest) {
        if (p.hurt > 0) {
          p.rest = p.hurt;
          continue;
        }
        if (food != null && food.setOut(p)) continue;
        // A well first: digging lasts while the camp does, and a desert
        // grown rarely rests there fed.
        if (!scouting.send(p, r) &&
            !(digging?.send(p, r) ?? false) &&
            !(rafting?.send(p, r) ?? false) &&
            !(quarrying?.send(p, r) ?? false) &&
            !(building?.send(p, r) ?? false)) {
          _goOut(p, t, m, r, fog, shun);
        }
      } else if (p.rest <= 0 &&
          p.task == Task.build &&
          building != null &&
          !building.worked(p, r)) {
        // A work at the camp is over, and no more is to be done.
        p
          ..task = Task.rest
          ..rest = between(1, 2);
      }
      continue;
    }
    _keepGoal(p, m);
    final dx = p.tx - p.x, dy = p.ty - p.y;
    if (dx.abs() < 0.01 && dy.abs() < 0.01) {
      p
        ..x = p.tx
        ..y = p.ty;
      switch (p.task) {
        case Task.gather || Task.scout || Task.hunt:
          if (food != null && food.arrive(p)) continue;
          // Fed out there, a gatherer may go on to look farther.
          if (food != null && p.task == Task.gather && scouting.send(p, r)) {
            continue;
          }
          // Fed out there, a gatherer may be called to the building.
          if (food != null &&
              p.task == Task.gather &&
              (building?.sendFromField(p, r) ?? false)) {
            continue;
          }
          p
            ..goTo(t.camp, m.size, Task.home, r)
            ..rest = between(1.5, 3);
        case Task.drink:
          if (food != null && food.drank(p)) continue;
          p.goTo(t.camp, m.size, Task.home, r);
        case Task.build:
          if (building != null && building.arrive(p, r)) continue;
          p
            ..task = Task.rest
            ..rest = between(1, 2);
        case Task.dig:
          if (digging != null && digging.arrive(p, r)) continue;
          p
            ..task = Task.rest
            ..rest = between(1, 2);
        case Task.raft:
          if (rafting != null && rafting.arrive(p, r)) continue;
          p.goTo(t.camp, m.size, Task.home, r);
        // With no quarrying this step, the quarry gone or stone wanted no
        // more, a quarrier goes home.
        case Task.quarry:
          if (quarrying != null && quarrying.arrive(p, r)) continue;
          p.goTo(t.camp, m.size, Task.home, r);
        // Gone round by water, a mover goes on to the new camp, where a
        // way leads to it.
        case Task.move
            when _cell(p.x, p.y, m.size) != t.camp &&
                m.pieces.id[t.camp] == m.pieces.id[_cell(p.x, p.y, m.size)]:
          p.goTo(t.camp, m.size, Task.move, r);
        default:
          p
            ..task = Task.rest
            ..rest = between(1, 2)
            ..fleeing = false;
      }
      continue;
    }
    _go(p, m, (p.fleeing ? Person.runFactor : 1) * Person.speed * dt, ferrying);
  }
  if (t.moving && t.people.every((p) => p.task != Task.move)) t.moving = false;
}

/// Gives up the goal of [p] when it is not on the piece of land they
/// stand on, or lies on the water of a raft ([PeopleMap.afloat]): no place
/// to go to, but one to go over.
void _keepGoal(Person p, PeopleMap m) {
  final size = m.size;
  final gx = p.tx.floor(), gy = p.ty.floor();
  final here = _cell(p.x, p.y, size);
  if (gx >= 0 &&
      gy >= 0 &&
      gx < size &&
      gy < size &&
      m.walk[gy * size + gx] &&
      !m.afloat[gy * size + gx] &&
      m.pieces.id[gy * size + gx] == m.pieces.id[here]) {
    return;
  }
  p
    ..tx = p.x
    ..ty = p.y;
}

int _cell(double x, double y, int size) => y.floor() * size + x.floor();

/// Sets [p] out from the camp: an adult to a place four or five cells off,
/// a child to one near a grown person; stays at the camp a while where
/// none is open. A place the way to which goes round, across a river, say,
/// is not open: no more than [_detour] steps longer than the place [p]
/// goes from, by the ways from the camp.
void _goOut(
  Person p,
  Tribe t,
  PeopleMap m,
  WorldRandom r,
  Fog? fog,
  bool Function(int cell)? shun,
) {
  final size = m.size;
  final from = _outFrom(p, t, size);
  final fx = from % size, fy = from ~/ size;
  final piece = m.pieces.id[t.camp];
  final ways = m.waysTo(t.camp);
  for (var k = 0; k < _tries; k++) {
    final int dx, dy;
    if (p.child) {
      dx = r.nextInt(5) - 2;
      dy = r.nextInt(5) - 2;
    } else {
      final reach = _nearest + r.nextInt(_farthest - _nearest + 1);
      final along = r.nextInt(2);
      final across = r.nextInt(2);
      final far = r.nextInt(2) == 0 ? reach : -reach;
      final near = r.nextInt(3) - 1;
      if (along == 0) {
        dx = far;
        dy = near * across;
      } else {
        dx = near * across;
        dy = far;
      }
    }
    final x = fx + dx, y = fy + dy;
    if (x < 0 || y < 0 || x >= size || y >= size) continue;
    final cell = y * size + x;
    if (!m.walk[cell] || m.pieces.id[cell] != piece || cell == from) continue;
    if (m.afloat[cell]) continue;
    if (ways[cell] > ways[from] + _detour) continue;
    if (fog != null && !fog.isSeen(cell)) continue;
    if (shun != null && shun(cell)) continue;
    // Out for food, the water turned to on the way is forgotten.
    p
      ..lastWater = -1
      ..goTo(cell, size, Task.gather, r);
    return;
  }
  p.rest = 1 + r.next();
}

/// Whether the tribe must send scouts out to see more of the land.
///
/// It must, when the land seen has no water to drink but the one the camp
/// stands by, or when under six in ten of the land round the camp is seen,
/// or, where it eats ([food]), when the seen land round the camp holds less
/// food than the tribe eats in two years ([Feeding.lowOnFood]); and when
/// no scout went out for [Tribe.curiousAfter], to look. This is the one
/// place for the conditions.
bool _needScout(Tribe t, PeopleMap m, Fog fog, Feeding? food) =>
    t.sinceScout >= Tribe.curiousAfter ||
    !_hasOtherWater(t, m, fog) ||
    _mostlyUnseen(t, m, fog) ||
    (food != null && food.lowOnFood());

/// How far from the camp the land must be seen, along each axis.
const _round = 8;

/// The least share of the walkable land round the camp that must be seen.
const _seenShare = 0.6;

bool _mostlyUnseen(Tribe t, PeopleMap m, Fog fog) {
  final size = m.size;
  final cx = t.camp % size, cy = t.camp ~/ size;
  var walk = 0, seen = 0;
  for (
    var j = math.max(0, cy - _round);
    j <= math.min(size - 1, cy + _round);
    j++
  ) {
    for (
      var i = math.max(0, cx - _round);
      i <= math.min(size - 1, cx + _round);
      i++
    ) {
      final cell = j * size + i;
      if (!m.walk[cell]) continue;
      walk++;
      if (fog.isSeen(cell)) seen++;
    }
  }
  return walk > 0 && seen < _seenShare * walk;
}

/// Whether a cell of water people drink has been seen that is not of the
/// water the camp stands by: the body of water (side to side) of the
/// drinking cell nearest the camp. With no way to any water, there is none.
bool _hasOtherWater(Tribe t, PeopleMap m, Fog fog) {
  final size = m.size;
  final drink = m.nature.drinkable;
  final near = <int>[];
  var from = -1;
  final ways = m.waysTo(t.camp);
  var best = NatureMap.unreached + 1;
  for (var i = 0; i < drink.length; i++) {
    if (!drink[i]) continue;
    // A water cell is not walked on: its steps are those of its banks.
    final d = _bankSteps(m, ways, i);
    if (d >= NatureMap.unreached) continue;
    if (d < best) {
      best = d;
      from = i;
    }
  }
  if (from < 0) return false;
  final own = <int>{from};
  near.add(from);
  for (var h = 0; h < near.length; h++) {
    final i = near[h];
    final x = i % size;
    for (final j in [
      if (x > 0) i - 1,
      if (x < size - 1) i + 1,
      if (i >= size) i - size,
      if (i < size * (size - 1)) i + size,
    ]) {
      if (drink[j] && own.add(j)) near.add(j);
    }
  }
  for (var i = 0; i < drink.length; i++) {
    if (drink[i] && fog.isSeen(i) && !own.contains(i)) return true;
  }
  return false;
}

/// The steps from the camp to the nearest walked cell beside water cell
/// [i], by [ways]; the water cell's own if it is walked on (a stream).
int _bankSteps(PeopleMap m, List<int> ways, int i) {
  final size = m.size;
  final x = i % size;
  var best = m.walk[i] ? ways[i] : NatureMap.unreached;
  for (final j in [
    if (x > 0) i - 1,
    if (x < size - 1) i + 1,
    if (i >= size) i - size,
    if (i < size * (size - 1)) i + size,
  ]) {
    if (m.walk[j] && ways[j] < best) best = ways[j];
  }
  return best;
}

/// The scouts of one step: decides once, when first asked, whether the
/// tribe needs them, and sends them.
final class _Scouting {
  _Scouting(this.t, this.m, this.fog, this.food, this.shun);

  final Tribe t;
  final PeopleMap m;
  final Fog? fog;
  final Feeding? food;
  final bool Function(int cell)? shun;

  bool? _needed;
  int _target = -1;

  /// Sends [p], whose rest is over or who gathered, to scout if the tribe
  /// needs it and none is out, with a second adult who is resting at the
  /// camp now and then; none who is hungry ([Feeding.isHungry]). Where
  /// they eat, a scout goes no farther than hunger lets them
  /// ([Feeding.scoutReach]); where no unseen land is near enough, the tribe
  /// does not look again for a year ([Tribe.scoutRest]). Returns whether
  /// [p] went.
  bool send(Person p, WorldRandom r) {
    final fog = this.fog;
    final food = this.food;
    if (fog == null || p.child) return false;
    if (food != null && food.isHungry(p)) return false;
    if (t.scoutRest > 0) return false;
    if (t.people.any((q) => q.task == Task.scout)) return false;
    if (t.moving || t.onRoute) return false;
    final needed = _needed ??= _needScout(t, m, fog, food);
    if (!needed) return false;
    if (_target < 0) {
      _target = _nearestUnseen(
        fog,
        food?.scoutReach(p) ?? NatureMap.unreached - 1,
      );
      if (_target < 0) {
        _needed = false;
        t.scoutRest = Nature.secondsPerYear;
        return false;
      }
    }
    p.goTo(_target, m.size, Task.scout, r);
    t.sinceScout = 0;
    if (r.nextInt(2) == 1) {
      for (final q in t.people) {
        if (q == p || q.child || q.task != Task.rest || q.rest <= 0) continue;
        if (food != null && food.isHungry(q)) continue;
        q
          ..rest = 0
          ..goTo(_target, m.size, Task.scout, r);
        break;
      }
    }
    return true;
  }

  /// The nearest cell by the ways from the camp that is walked on, on the
  /// camp's piece, unseen, not shunned ([shun]) and no more than [far]
  /// steps off; the first of equals; -1 where none.
  int _nearestUnseen(Fog fog, int far) {
    final ways = m.waysTo(t.camp);
    final piece = m.pieces.id[t.camp];
    var best = -1;
    for (var i = 0; i < ways.length; i++) {
      if (!m.walk[i] || fog.isSeen(i) || m.pieces.id[i] != piece) continue;
      if (ways[i] > far) continue;
      if (best >= 0 && ways[i] >= ways[best]) continue;
      if (shun case final s? when s(i)) continue;
      best = i;
    }
    return best;
  }
}

/// The cell a trip of [p] is measured from: the camp for an adult, a
/// grown person's place for a child.
int _outFrom(Person p, Tribe t, int size) {
  if (p.child) {
    for (final q in t.people) {
      if (!q.child) return _cell(q.x, q.y, size);
    }
  }
  return t.camp;
}

/// One leg of [p]'s way, [v] cells long. With [ferrying], a leg off a
/// landing onto the water of a raft ([Ferrying.boards]) that brings [p]
/// nearer the goal, the far landing fewer ways from it than the one they
/// stand on, ends at the edge of the landing, and [p] waits for the raft.
void _go(Person p, PeopleMap m, double v, [Ferrying? ferrying]) {
  final size = m.size;
  final here = _cell(p.x, p.y, size);
  final gx = p.tx.floor(), gy = p.ty.floor();
  var ax = p.tx, ay = p.ty;
  final x0 = p.x.floor(), y0 = p.y.floor();
  final StepAxis? open = _clear(m, x0, y0, gx, gy, p.axis)
      ? p.axis
      : _clear(m, x0, y0, gx, gy, p.axis.other)
      ? p.axis.other
      : null;
  if (open != null) {
    p.axis = open;
  } else {
    // The straight way is shut: the neighbour nearer the goal by the ways.
    final ways = m.waysTo(gy * size + gx);
    final x = here % size;
    var best = here;
    for (final j in [
      if (here >= size) here - size,
      if (x > 0) here - 1,
      if (x < size - 1) here + 1,
      if (here < size * (size - 1)) here + size,
    ]) {
      if (m.passes(here, j) && ways[j] < ways[best]) best = j;
    }
    if (best == here) {
      p
        ..tx = p.x
        ..ty = p.y;
      return;
    }
    ax = best % size + 0.5;
    ay = best ~/ size + 0.5;
  }
  var dx = ax - p.x, dy = ay - p.y;
  if (p.axis == StepAxis.x && dx.abs() < 0.01) {
    p.axis = StepAxis.y;
  } else if (p.axis == StepAxis.y && dy.abs() < 0.01) {
    p.axis = StepAxis.x;
  }
  if (p.axis == StepAxis.x) {
    dx = dx.sign * math.min(v, dx.abs());
    p.dir = dx >= 0 ? 0 : 2;
    if (_waits(p, m, here, _cell(p.x + dx, p.y, size), ferrying)) {
      p.x = dx >= 0 ? x0 + 1 - _edge : x0 + _edge;
      return;
    }
    p.x += dx;
  } else {
    dy = dy.sign * math.min(v, dy.abs());
    p.dir = dy >= 0 ? 1 : 3;
    if (_waits(p, m, here, _cell(p.x, p.y + dy, size), ferrying)) {
      p.y = dy >= 0 ? y0 + 1 - _edge : y0 + _edge;
      return;
    }
    p.y += dy;
  }
}

/// How far inside the landing one waiting for a raft stands from its
/// edge, in cells.
const _edge = 0.04;

/// Whether [p], stepping from [here] to [next] on [m], waits for a raft
/// of [ferrying] there: [next] its first water off the landing [here],
/// and the landing over it fewer ways from the goal of [p] than [here],
/// or [p] in its queue there already ([Ferrying.queued]). Then they wait
/// ([Ferrying.wait]).
bool _waits(Person p, PeopleMap m, int here, int next, Ferrying? ferrying) {
  if (ferrying == null || next == here || !m.afloat[next] || m.afloat[here]) {
    return false;
  }
  final boards = ferrying.boards(here, next);
  // A raft tied in this step is a ferry from the next: till then, one
  // stands at its landing.
  if (boards == null) return true;
  final (raft, far) = boards;
  if (!ferrying.queued(raft, p, far: far)) {
    final ways = m.waysTo(_cell(p.tx, p.ty, m.size));
    if (ways[far ? raft.near : raft.far] >= ways[here]) return false;
  }
  ferrying.wait(raft, p, far: far);
  return true;
}

/// Whether every cell on the way from ([x0], [y0]) to ([x1], [y1]), along
/// [first] and then the other axis, is walked on, each step as
/// [PeopleMap.passes] lets it.
bool _clear(PeopleMap m, int x0, int y0, int x1, int y1, StepAxis first) {
  var x = x0, y = y0;
  for (var leg = 0; leg < 2; leg++) {
    final k = leg == 0 ? first : first.other;
    if (k == StepAxis.x) {
      final dx = (x1 - x).sign;
      while (x != x1) {
        x += dx;
        if (!m.passes(y * m.size + x - dx, y * m.size + x)) return false;
      }
    } else {
      final dy = (y1 - y).sign;
      while (y != y1) {
        y += dy;
        if (!m.passes((y - dy) * m.size + x, y * m.size + x)) return false;
      }
    }
  }
  return true;
}
