import '../world.dart';
import '../world_random.dart';
import 'food.dart';
import 'people.dart';
import 'person.dart';
import 'quarry.dart';
import 'tribe.dart';

/// The quarrying of stone by the tribe [t] of [w] at the quarry [q] that
/// serves its camp, among [People.quarries] of [people].
///
/// A grown one, rested at the camp and not hungry by [food], of a tribe
/// at its camp long enough ([People.shelterStay]) and not on its way,
/// walks to where the quarry is worked from ([People.quarryStand]) while
/// fewer than [People.quarryHands] quarry and the stone they bring would
/// not pass [People.houseStones], with food for the way there and back
/// and [People.quarryShift] there ([Feeding.provision]), and works there
/// [People.quarryBout] seconds at a time, the work counted as each bout
/// begins ([Quarry.work]). Each [People.quarryWork] of it is a load
/// ([People.stoneLoad]) for the tribe ([Tribe.stones]), its cell kept in
/// [loads] for the step to look at; the last load of a cell works it out
/// ([People.workOut]). Hungry with nothing left to eat, or the stone
/// enough, they go home. Draws on [WorldRandom] only for a quarrier's
/// goal.
final class Quarrying {
  Quarrying(this.t, this.w, this.food, this.people, this.q);

  final Tribe t;
  final World w;
  final Feeding? food;
  final People people;
  final Quarry q;

  /// The cells a load of stone was broken from by this quarrying, one for
  /// each load, in the order broken: the cell of the quarry then, before a
  /// last load of it moved the quarry on ([People.workOut]).
  final loads = <int>[];

  int get _size => w.land.size;

  /// The cell [q] is worked from for the camp; null where it is worked
  /// from nowhere.
  int? get _stand {
    final m = people.mapOf(w);
    return People.quarryStand(m, q.cell, m.waysTo(t.camp));
  }

  /// Sets [p] quarrying, if they may and more stone is wanted: off to the
  /// quarry. Not once [q] is gone or stone is wanted no more
  /// ([People.wantsStone]), as when a house of stone was begun in this
  /// step. Whether [p] was set to it; nothing changes where not.
  bool send(Person p, WorldRandom r) {
    if (p.child ||
        t.moving ||
        t.onRoute ||
        t.atCamp < People.shelterStay ||
        cellAt(p.x, p.y, _size) != t.camp ||
        (food?.isHungry(p) ?? false)) {
      return false;
    }
    var quarrying = 0;
    for (final o in t.people) {
      if (o.task == Task.quarry) quarrying++;
    }
    if (quarrying >= People.quarryHands ||
        t.stones + quarrying * People.stoneLoad >= People.houseStones ||
        !people.quarries.contains(q) ||
        !people.wantsStone(t)) {
      return false;
    }
    final stand = _stand;
    if (stand == null) return false;
    final ways = people.mapOf(w).waysTo(t.camp)[stand];
    if (ways > Feeding.reach) return false;
    // Food for the way there and back and a shift at the quarry.
    final way = ways / Person.speed;
    food?.provision(
      2 * way + People.quarryShift,
      keep: (o) => !identical(o, p),
    );
    p.goTo(stand, _size, Task.quarry, r);
    return true;
  }

  /// [p], quarrying, came where they went: where [q] is worked from they
  /// work a bout there, a load of stone going to the tribe at each
  /// [People.quarryWork]; the quarry gone, the stone enough or they hungry
  /// with nothing to eat, they go home; anywhere else they go home.
  /// Whether [p] goes on; it always does.
  bool arrive(Person p, WorldRandom r) {
    if (!people.quarries.contains(q) ||
        cellAt(p.x, p.y, _size) != _stand ||
        t.stones >= People.houseStones ||
        (p.pack <= 0 && (food?.isHungry(p) ?? false))) {
      p.goTo(t.camp, _size, Task.home, r);
      return true;
    }
    q.work += People.quarryBout;
    if (q.work + 1e-9 >= People.quarryWork) {
      q
        ..work = 0
        ..taken += People.stoneLoad;
      t.stones += People.stoneLoad;
      loads.add(q.cell);
      if (q.taken + 1e-9 >= People.quarryDepth) people.workOut(w, q, t.camp);
      if (t.stones >= People.houseStones) {
        p.goTo(t.camp, _size, Task.home, r);
        return true;
      }
    }
    p
      ..rest = People.quarryBout
      ..tx = p.x
      ..ty = p.y;
    return true;
  }
}
