import 'dart:math' as math;

import '../nature/forest.dart';
import '../world_random.dart';
import 'dwelling.dart';
import 'food.dart';
import 'people.dart';
import 'people_map.dart';
import 'person.dart';
import 'quarry.dart';
import 'settlement.dart';
import 'tribe.dart';

/// The building of dwellings by the tribe [t] at its camp on [m], in the
/// year [year] of the world, with the wood of [forest], into
/// [People.dwellings] of [people].
///
/// A grown one, rested and not hungry by [food], of a tribe that knows
/// dwellings ([Tribe.knowsShelter]) and stood at its camp
/// [People.shelterStay], builds while the tribe has fewer roofs than it
/// needs, [People.hutPeople] to each, and works on while fed; a gatherer
/// fed out there is called to it too ([sendFromField]), no more builders
/// going than the work wants. A hut
/// ([Frame.poles]) wants a tree or a bush, living or dead, within
/// [Feeding.reach] steps of the camp but not on it ([woodNear]), and
/// [People.hutHides] hides: its builders walk to it for poles,
/// [People.hutTrips] in all, and bring them home. Where no wood stands
/// near, a dwelling of bone ([Frame.bones]) wants [People.boneHides]
/// hides and [People.boneTrips] works of [People.boneWork] seconds at
/// the camp. The hides are paid when it is begun; a hut whose wood is
/// gone is finished in bone for the hides between, or waits. Trees are
/// not felled.
///
/// Roofs enough, a tribe that wants stone ([People.wantsStone]) by a
/// [quarry] builds a house of stone ([Frame.stone]) once it has
/// [People.houseStones] of it ([Tribe.stones]), paid when it is begun:
/// walls of [People.stoneTrips] works of [People.boneWork] seconds at the
/// camp. Where wood stands near, its roof is of poles
/// ([Dwelling.poleRoof]), fetched after the walls, [People.stoneRoofTrips]
/// loads; where none does, of [People.stoneHides] hides paid when it is
/// begun. Wood gone under a roof of poles, a hide roofs it in one more
/// work at the camp, or they wait. Standing, it takes the place of the
/// first dwelling of the tribe there not of stone, and goes to
/// [finished]. Draws on [WorldRandom] only for a builder's goal by the
/// wood.
final class Building {
  Building(
    this.t,
    this.m,
    this.forest,
    this.food,
    this.people, {
    this.year = 0,
    this.quarry,
  });

  final Tribe t;
  final PeopleMap m;
  final Forest forest;
  final Feeding? food;
  final People people;
  final int year;

  /// The quarry that serves the camp, if the tribe quarries by it.
  final Quarry? quarry;

  /// The houses of stone that came to stand by this building, in order.
  final finished = <Dwelling>[];

  /// The cell nearest to [camp] by the ways on [m] ([PeopleMap.waysTo]),
  /// within [Feeding.reach] steps, where a tree or a bush of any kind
  /// stands in [forest], or a dead one; null where none does. Not the
  /// camp itself: poles are fetched from round the camp, and a builder
  /// come to the camp is home with them ([arrive]).
  static int? woodNear(PeopleMap m, Forest forest, int camp) {
    final size = m.size, ways = m.waysTo(camp);
    final cx = camp % size, cy = camp ~/ size;
    int? best;
    var steps = Feeding.reach + 1;
    for (
      var y = math.max(0, cy - Feeding.reach);
      y <= math.min(size - 1, cy + Feeding.reach);
      y++
    ) {
      for (
        var x = math.max(0, cx - Feeding.reach);
        x <= math.min(size - 1, cx + Feeding.reach);
        x++
      ) {
        final i = y * size + x;
        if (i == camp || ways[i] >= steps) continue;
        if (forest.tree[i] == null && !(forest.dead[i] > 0)) continue;
        best = i;
        steps = ways[i];
      }
    }
    return best;
  }

  /// Sets [p] building, if they may, the tribe needs a roof it can build
  /// and the work wants hands ([_handsShort]): to the wood for poles, or
  /// at bone work at the camp. Whether [p] was set to it; nothing changes
  /// where not but the hides of a dwelling begun or turned to bone.
  bool send(Person p, WorldRandom r) {
    if (cellAt(p.x, p.y, m.size) != t.camp || !_may(p)) return false;
    final d = _work();
    if (d == null && _fence() == null) return false;
    if (!_handsShort(d, p)) return false;
    if (d == null) {
      p.goTo(woodNear(m, forest, t.camp)!, m.size, Task.build, r);
      return true;
    }
    if (d.frame == Frame.poles || _roofing(d)) {
      p.goTo(woodNear(m, forest, t.camp)!, m.size, Task.build, r);
    } else {
      p
        ..task = Task.build
        ..rest = People.boneWork
        ..tx = p.x
        ..ty = p.y;
    }
    return true;
  }

  /// Calls [p], out gathering and fed, to the building as [send] would at
  /// the camp, where they stand: to the wood for poles, or home to a work
  /// at the camp, where [p] comes to it, and through the work at the camp,
  /// before they hunger ([Feeding.hungry]), walking along one axis at a
  /// time, as people do, at [Person.speed]. Whether [p] went; nothing changes where not but the
  /// hides of a dwelling begun or turned to bone.
  bool sendFromField(Person p, WorldRandom r) {
    if (p.task != Task.gather || !_may(p)) return false;
    final d = _work();
    if (d == null && _fence() == null) return false;
    if (!_handsShort(d, p)) return false;
    final poles = d == null || d.frame == Frame.poles || _roofing(d);
    final to = poles ? woodNear(m, forest, t.camp)! : t.camp;
    final dx = to % m.size + 0.5 - p.x, dy = to ~/ m.size + 0.5 - p.y;
    final walk =
        (dx.abs() + dy.abs()) / Person.speed + (poles ? 0 : People.boneWork);
    if (walk > Feeding.hungry - p.hunger) return false;
    p.goTo(to, m.size, Task.build, r);
    return true;
  }

  /// Whether grown [p] may build: of a tribe that knows dwellings, stands
  /// at its camp, not moving nor at a stage of its way, stood there
  /// [People.shelterStay], and [p] not hungry by [food].
  bool _may(Person p) =>
      !p.child &&
      t.knowsShelter &&
      !t.moving &&
      !t.onRoute &&
      t.atCamp >= People.shelterStay &&
      !(food?.isHungry(p) ?? false);

  /// [p], building, came where they went: at the wood they cut poles for
  /// the hut or the roof of the house of stone being built, or the fence,
  /// and carry them home; at the camp one still fed is set to the work
  /// where there is work, as [send] sets them to it, coming counting none
  /// ([worked]). Whether [p] goes on; where not, they rest at the camp.
  bool arrive(Person p, WorldRandom r) {
    final d = _unfinished();
    if (cellAt(p.x, p.y, m.size) != t.camp) {
      if (d != null && d.frame == Frame.poles) {
        _raise(d, People.hutTrips);
      } else if (d != null && _roofing(d)) {
        _raise(d, _stoneTrips(d));
        if (d.standing) _replace(d);
      } else if (_fence() case final s?) {
        s.fenceWork += 1;
      }
      p.goTo(t.camp, m.size, Task.build, r);
      return true;
    }
    return send(p, r);
  }

  /// [p], building at the camp, is done with a work of [People.boneWork]
  /// seconds: it is counted on the dwelling of bone or the walls of the
  /// house of stone being built there, a house come to stand taking its
  /// place ([_replace]), and one still fed works on where there is work,
  /// as [send] sets them to it. Whether [p] goes on; where not, they rest
  /// at the camp.
  bool worked(Person p, WorldRandom r) {
    final d = _unfinished();
    if (d != null && cellAt(p.x, p.y, m.size) == t.camp) {
      if (d.frame == Frame.bones) _raise(d, People.boneTrips);
      if (d.frame == Frame.stone && !_roofing(d)) {
        _raise(d, _stoneTrips(d));
        if (d.standing) _replace(d);
      }
    }
    return send(p, r);
  }

  /// Whether the work on [d], or on the fence ([_fence]) where [d] is
  /// null, wants more hands than the builders of the tribe ([Task.build])
  /// at it but [p]: fewer of them than the works left. On a work of poles
  /// (a hut, a roof of poles, the fence) only those on the way to the wood
  /// count, one going home with poles having brought them; at a work at
  /// the camp, on the walls of a house of stone too, all do.
  bool _handsShort(Dwelling? d, Person p) {
    final int left;
    final bool poles;
    if (d == null) {
      final s = _fence();
      if (s == null) return false;
      poles = true;
      left = (People.fenceNeed(s, m.size) - s.fenceWork - 1e-9).ceil();
    } else if (d.frame == Frame.stone) {
      poles = _roofing(d);
      final roof = d.poleRoof && !poles ? People.stoneRoofTrips : 0;
      left = ((1 - d.done) * _stoneTrips(d) - 1e-9).ceil() - roof;
    } else {
      poles = d.frame == Frame.poles;
      final trips = poles ? People.hutTrips : People.boneTrips;
      left = ((1 - d.done) * trips - 1e-9).ceil();
    }
    var hands = 0;
    for (final q in t.people) {
      if (identical(q, p) || q.task != Task.build) continue;
      if (poles && cellAt(q.tx, q.ty, m.size) == t.camp) continue;
      hands++;
    }
    return hands < left;
  }

  /// The works a house of stone [d] takes in all: its walls, and the
  /// loads of poles of its roof where it is roofed with them.
  static int _stoneTrips(Dwelling d) =>
      People.stoneTrips + (d.poleRoof ? People.stoneRoofTrips : 0);

  /// Whether [d] is a house of stone with its walls up and a roof of poles
  /// still to fetch.
  static bool _roofing(Dwelling d) =>
      d.frame == Frame.stone &&
      d.poleRoof &&
      d.done > People.stoneTrips / _stoneTrips(d) - 1e-9;

  /// The settlement of the tribe at its camp whose fence wants poles, where
  /// the tribe knows the fence ([Tribe.knowsFence]) and wood stands near
  /// ([woodNear]); null where there is none to fence.
  Settlement? _fence() {
    if (!t.knowsFence) return null;
    final s = people.settlementAt(t.camp);
    if (s == null || s.tribe != t.id) return null;
    if (s.fenceWork >= People.fenceNeed(s, m.size)) return null;
    if (woodNear(m, forest, t.camp) == null) return null;
    return s;
  }

  /// The dwelling of the tribe at its camp not yet standing, if any.
  Dwelling? _unfinished() {
    for (final d in people.dwellingsAt(t.camp)) {
      if (d.tribe == t.id && !d.standing) return d;
    }
    return null;
  }

  /// The dwelling to work on: the unfinished one, in bone if its wood is
  /// gone and the hides allow, a house of stone roofed with a hide if the
  /// wood for its roof is gone and the hides allow, or a new one where the
  /// tribe needs a roof and has the hides; null where there is none to
  /// build.
  Dwelling? _work() {
    if (_unfinished() case final d?) {
      if (d.frame == Frame.stone) {
        if (!_roofing(d) || woodNear(m, forest, t.camp) != null) return d;
        if (t.hides < People.stoneHides) return null;
        t.hides -= People.stoneHides;
        // One work at the camp is left: the hide laid over the walls.
        return d
          ..poleRoof = false
          ..done = 1 - 1 / People.stoneTrips;
      }
      if (d.frame != Frame.poles || woodNear(m, forest, t.camp) != null) {
        return d;
      }
      const more = People.boneHides - People.hutHides;
      if (t.hides < more) return null;
      t.hides -= more;
      return d..frame = Frame.bones;
    }
    final own = people.dwellingsAt(t.camp).where((d) => d.tribe == t.id);
    if (own.length * People.hutPeople >= t.people.length) return _stone();
    final frame = woodNear(m, forest, t.camp) == null
        ? Frame.bones
        : Frame.poles;
    final cost = frame == Frame.poles ? People.hutHides : People.boneHides;
    if (t.hides < cost) return null;
    t.hides -= cost;
    final d = Dwelling(
      cell: t.camp,
      tribe: t.id,
      frame: frame,
      builtYear: year,
    );
    people.dwellings.add(d);
    return d;
  }

  /// A house of stone begun, where the tribe wants stone by a [quarry]
  /// and has the stone for it, and the hides for its roof where no wood
  /// stands near to roof it with poles, paid; else null.
  Dwelling? _stone() {
    if (quarry == null ||
        !people.wantsStone(t) ||
        t.stones < People.houseStones) {
      return null;
    }
    final poles = woodNear(m, forest, t.camp) != null;
    if (!poles && t.hides < People.stoneHides) return null;
    t.stones -= People.houseStones;
    if (!poles) t.hides -= People.stoneHides;
    final d = Dwelling(
      cell: t.camp,
      tribe: t.id,
      frame: Frame.stone,
      builtYear: year,
      poleRoof: poles,
    );
    people.dwellings.add(d);
    return d;
  }

  /// [house], of stone, come to stand: the first dwelling of the tribe at
  /// its camp not of stone gives it its place, and the years lived in it
  /// ([Dwelling.lived]), so the camp comes no later to a settlement.
  void _replace(Dwelling house) {
    final old = people
        .dwellingsAt(t.camp)
        .where((d) => d.tribe == t.id && d.standing && d.frame != Frame.stone)
        .firstOrNull;
    if (old != null) {
      people.dwellings.remove(old);
      if (old.lived > house.lived) house.lived = old.lived;
    }
    finished.add(house);
  }

  /// One more of [trips] works on [d]; whole at the last.
  static void _raise(Dwelling d, int trips) {
    d.done += 1 / trips;
    // Six sixths may sum short of one.
    if (d.done > 1 - 1e-9) d.done = 1;
  }
}
