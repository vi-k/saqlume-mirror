import '../world.dart';
import '../world_random.dart';
import 'food.dart';
import 'people.dart';
import 'person.dart';
import 'tribe.dart';
import 'well.dart';

/// The digging of a well by the tribe [t] of [w], at the pit its
/// [Tribe.digAt] points to, among [People.wells] of [people].
///
/// A grown one, rested at the camp and not hungry by [food], of a tribe
/// at its camp and not on its way, walks to the pit while fewer than
/// [People.wellHands] dig, with food for the way there and back and
/// [People.wellShift] at the pit ([Feeding.provision]), and works there
/// [People.wellBout] seconds at a time, the work counted as each bout
/// begins ([Well.work]); hungry with nothing left to eat, they go home.
/// Dug to its depth ([People.wellWork]), the pit finds water or none, as
/// the land holds it ([Well.waterUnder]): a well, or a dry pit, kept in
/// [finished] for the step to tell. Draws on [WorldRandom] only for a
/// digger's goal.
final class Digging {
  Digging(this.t, this.w, this.food, this.people);

  final Tribe t;
  final World w;
  final Feeding? food;
  final People people;

  /// The pits dug to their depth by this digging, in the order dug.
  final finished = <Well>[];

  int get _size => w.land.size;

  /// Sets [p] digging, if they may and the tribe digs a pit: off to it.
  /// Whether [p] was set to it; nothing changes where not.
  bool send(Person p, WorldRandom r) {
    final at = t.digAt;
    if (at == null ||
        p.child ||
        t.moving ||
        t.onRoute ||
        cellAt(p.x, p.y, _size) != t.camp ||
        (food?.isHungry(p) ?? false)) {
      return false;
    }
    var digging = 0;
    for (final q in t.people) {
      if (q.task == Task.dig) digging++;
    }
    if (digging >= People.wellHands) return false;
    // The land changed under the pit this step and the tribe has not yet
    // let it go: no way to it, or one longer than a digger works at.
    final ways = people.mapOf(w).waysTo(t.camp)[at];
    if (ways > People.wellReach(vessels: t.knowsVessels)) return false;
    // Food for the way there and back and a shift at the pit: the pit
    // may lie farther than one goes fed.
    final way = ways / Person.speed;
    food?.provision(2 * way + People.wellShift, keep: (q) => !identical(q, p));
    p.goTo(at, _size, Task.dig, r);
    return true;
  }

  /// [p], digging, came where they went: at the pit the tribe digs they
  /// work a bout there, or, the pit dug or they hungry, go home; anywhere
  /// else they go home. Whether [p] goes on; it always does.
  bool arrive(Person p, WorldRandom r) {
    final at = t.digAt;
    final pit = at == null ? null : people.wellAt(at);
    if (pit == null ||
        pit.state != Pit.digging ||
        cellAt(p.x, p.y, _size) != at ||
        (p.pack <= 0 && (food?.isHungry(p) ?? false))) {
      p.goTo(t.camp, _size, Task.home, r);
      return true;
    }
    pit
      ..work += People.wellBout
      ..tribe = t.id;
    final height = w.land.height[pit.cell];
    if (pit.work + 1e-9 >= People.wellWork(height)) {
      pit
        ..state = Well.waterUnder(w.seed, pit.cell, height)
            ? Pit.water
            : Pit.dry
        ..year = w.year ?? 0;
      t.digAt = null;
      finished.add(pit);
      p.goTo(t.camp, _size, Task.home, r);
      return true;
    }
    p
      ..rest = People.wellBout
      ..tx = p.x
      ..ty = p.y;
    return true;
  }
}
