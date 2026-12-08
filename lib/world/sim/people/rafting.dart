import '../world.dart';
import '../world_random.dart';
import 'ferry.dart';
import 'food.dart';
import 'people.dart';
import 'person.dart';
import 'tribe.dart';

/// The tying of a raft by the tribe [t] of [w], at the landing its
/// [Tribe.raftAt] points to, among [People.crossings] of [people].
///
/// A grown one, rested at the camp and not hungry by [food], of a tribe at
/// its camp and not on its way, walks to the wood by the landing
/// ([People.woodBy]) while fewer than [People.raftHands] tie, with food for
/// the way there and back and [People.raftShift] ([Feeding.provision]),
/// takes poles and carries them to the landing, where they work [People.boneWork]
/// seconds, the trip counted as they come ([Ferry.work]); then back to the
/// wood for more. Hungry with nothing left to eat, they go home. Once
/// [People.raftTrips] trips are in, the raft is tied: ready, kept in
/// [finished] for the step to tell. Draws on [WorldRandom] only for a
/// rafter's goal.
final class Rafting {
  Rafting(this.t, this.w, this.food, this.people);

  final Tribe t;
  final World w;
  final Feeding? food;
  final People people;

  /// The crossings tied by this rafting, in the order tied.
  final finished = <Ferry>[];

  int get _size => w.land.size;

  /// The crossing the tribe ties now; null where it ties none, or the one
  /// it tied is ready or gone.
  Ferry? _work() {
    final at = t.raftAt;
    final c = at == null ? null : people.crossingAt(at);
    return c == null || c.ready ? null : c;
  }

  /// Sets [p] tying, if they may and the tribe ties a raft: off to the
  /// wood by the landing. Whether [p] was set to it; nothing changes where
  /// not.
  bool send(Person p, WorldRandom r) {
    final c = _work();
    if (c == null ||
        p.child ||
        t.moving ||
        t.onRoute ||
        cellAt(p.x, p.y, _size) != t.camp ||
        (food?.isHungry(p) ?? false)) {
      return false;
    }
    var tying = 0;
    for (final q in t.people) {
      if (q.task == Task.raft) tying++;
    }
    if (tying >= People.raftHands) return false;
    final wood = People.woodBy(people.mapOf(w), w.nature.forest, c.near);
    // The land changed under the landing this step and the tribe has not
    // yet let it go: no way to it, or one longer than a rafter works at.
    if (wood == null ||
        people.mapOf(w).waysTo(t.camp)[c.near] > Feeding.reach) {
      return false;
    }
    // Food for the way there and back and a shift of trips by the wood:
    // the landing lies within [Feeding.reach], but a hungry rafter would
    // drop the poles for food after a step.
    final ways = people.mapOf(w).waysTo(t.camp)[c.near];
    food?.provision(
      2 * ways / Person.speed + People.raftShift,
      keep: (q) => !identical(q, p),
    );
    p.goTo(wood, _size, Task.raft, r);
    return true;
  }

  /// [p], tying, came where they went: at the wood they take poles to the
  /// landing; at the landing they lay a trip and work there a while, then
  /// turn back to the wood, or, the raft tied or they hungry, go home;
  /// from any cell but the landing they go to the landing. Whether [p] goes
  /// on; it always does.
  bool arrive(Person p, WorldRandom r) {
    final c = _work();
    if (c == null || (p.pack <= 0 && (food?.isHungry(p) ?? false))) {
      p.goTo(t.camp, _size, Task.home, r);
      return true;
    }
    if (cellAt(p.x, p.y, _size) != c.near) {
      p.goTo(c.near, _size, Task.raft, r);
      return true;
    }
    c
      ..work += 1
      ..tribe = t.id;
    if (c.work >= People.raftTrips) {
      c
        ..ready = true
        ..year = w.year ?? 0;
      t.raftAt = null;
      finished.add(c);
      p.goTo(t.camp, _size, Task.home, r);
      return true;
    }
    // Back for more after the work: the goal waits for the rest to end.
    final wood = People.woodBy(people.mapOf(w), w.nature.forest, c.near);
    if (wood == null) {
      p.goTo(t.camp, _size, Task.home, r);
      return true;
    }
    p
      ..rest = People.boneWork
      ..tx = wood % _size + 0.5
      ..ty = wood ~/ _size + 0.5;
    return true;
  }
}
