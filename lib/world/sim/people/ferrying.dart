import 'ferry.dart';
import 'person.dart';

/// The ready rafts of the people ([Ferry]) for one step: who waits at
/// their landings, who rides them, and how each goes over.
///
/// A person whose step leads off a landing onto the water of a ready
/// raft does not step onto it: they stand at the edge of the landing and
/// wait ([wait]). At the end of the step ([step]) a raft lying by a
/// landing takes on those waiting there in the order they came, up to
/// [Ferry.seats]; it goes over once full, or once [Ferry.boardSeconds]
/// passed with no one more getting on; an empty raft goes to the other
/// landing where someone waits there. Its riders stand on it, in their
/// places ([Ferry.seat]), and do not walk; at the other landing they step
/// off ([Ferry.ashore]) and walk on to where they were going.
final class Ferrying {
  /// The rafts of [crossings] that are ready, on a map [size] across.
  Ferrying(Iterable<Ferry> crossings, this.size)
    : rafts = [
        for (final c in crossings)
          if (c.ready) c,
      ] {
    final cells = size * size;
    for (final c in rafts) {
      final water = c.water(size);
      _boards[c.near * cells + water.first] = (c, false);
      _boards[c.far * cells + water.last] = (c, true);
      _riding.addAll(c.riders);
      for (final q in c.queue) {
        _queued[q.id] = (c, q.far);
      }
    }
  }

  final int size;

  /// The ready rafts.
  final List<Ferry> rafts;

  final _boards = <int, (Ferry, bool)>{};
  final _riding = <int>{};
  final _queued = <int, (Ferry, bool)>{};
  final _came = <Ferry, List<({int id, bool far})>>{};

  /// Whether [p] rides a raft.
  bool rides(Person p) => _riding.contains(p.id);

  /// The raft, and whether at its far landing, that one steps onto from
  /// the landing [from] to its first cell of water [to]; null where no
  /// ready raft lies across there, as from beside its water.
  (Ferry, bool)? boards(int from, int to) => _boards[from * size * size + to];

  /// Whether [p] waited at the landing of [raft], its far one when [far],
  /// at the end of the last step, and so is in its queue.
  bool queued(Ferry raft, Person p, {required bool far}) =>
      _queued[p.id] == (raft, far);

  /// [p] waits at the landing of [raft], its far one when [far].
  void wait(Ferry raft, Person p, {required bool far}) =>
      (_came[raft] ??= []).add((id: p.id, far: far));

  /// The end of a step of [dt] seconds for every raft, its people found by
  /// [person], null for one not living. Those who waited in the step keep
  /// their place in the queue, those new come after them, and those who
  /// did not wait leave it; then each raft takes on, goes over or puts
  /// ashore, as [Ferrying] tells.
  void step(Person? Function(int id) person, double dt) {
    for (final c in rafts) {
      c.was = c.at;
      final came = _came[c] ?? const [];
      final waiting = {for (final q in came) q.id: q.far};
      c.queue.retainWhere((q) => waiting[q.id] == q.far);
      final queued = {for (final q in c.queue) q.id};
      for (final q in came) {
        if (queued.add(q.id)) c.queue.add(q);
      }
      c.riders.retainWhere((id) => person(id) != null);
      if (c.heading == 0) {
        _lie(c, person, dt);
      } else {
        _go(c, person, dt);
      }
    }
  }

  /// [c] lying by its landing for [dt] seconds: takes on, and goes over
  /// when full or when no one more got on for [Ferry.boardSeconds]; an
  /// empty raft goes to the other landing where someone waits there.
  void _lie(Ferry c, Person? Function(int id) person, double dt) {
    final side = c.byFar;
    var took = false;
    for (var k = 0; k < c.queue.length && c.riders.length < Ferry.seats;) {
      final q = c.queue[k];
      final p = person(q.id);
      if (q.far != side || p == null) {
        k++;
        continue;
      }
      c.queue.removeAt(k);
      c.riders.add(q.id);
      took = true;
    }
    c.idle = took || c.riders.isEmpty ? 0 : c.idle + dt;
    _place(c, person);
    final toward = side ? -1 : 1;
    if (c.riders.isNotEmpty) {
      if (c.riders.length >= Ferry.seats || c.idle >= Ferry.boardSeconds) {
        c.heading = toward;
      }
    } else if (c.queue.any((q) => q.far != side)) {
      c.heading = toward;
    }
  }

  /// [c] going over for [dt] seconds, its riders on it; at the landing it
  /// comes to it lies by it, and its riders step off.
  void _go(Ferry c, Person? Function(int id) person, double dt) {
    final run = c.run(size);
    c.at = (c.at + c.heading * Ferry.speed * dt / run).clamp(0.0, 1.0);
    _place(c, person);
    if (c.at > 0 && c.at < 1) return;
    c
      ..heading = 0
      ..idle = 0;
    for (var k = 0; k < c.riders.length; k++) {
      final p = person(c.riders[k]);
      if (p == null) continue;
      final (x, y) = c.ashore(k, size);
      p
        ..x = x
        ..y = y;
      _riding.remove(p.id);
    }
    c.riders.clear();
  }

  /// Sets the riders of [c] in their places on it, facing the way it goes
  /// or would go.
  void _place(Ferry c, Person? Function(int id) person) {
    final (dx, dy) = c.way(size);
    final front = c.heading == 0 ? (c.byFar ? -1 : 1) : c.heading;
    final dir = dx != 0 ? (dx * front > 0 ? 0 : 2) : (dy * front > 0 ? 1 : 3);
    for (var k = 0; k < c.riders.length; k++) {
      final p = person(c.riders[k]);
      if (p == null) continue;
      final (x, y) = c.seat(k, size);
      p
        ..x = x
        ..y = y
        ..dir = dir;
      _riding.add(p.id);
    }
  }
}
