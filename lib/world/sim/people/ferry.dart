import '../world_land.dart';
import 'people.dart';
import 'person.dart';

/// A raft tied across a strait of the people's land: from the landing
/// [near] to the landing [far], 1 to `People.raftSpan` cells of water
/// between them in a straight line along an axis.
///
/// The work in it stays with it: a tribe that moves away leaves it half
/// tied, and any tribe that takes it up ties on from there. Once ready, it
/// is a ferry: it lies by one landing, takes up to [seats] people waiting
/// there in the order they came, and goes over with them at [speed]
/// (`Ferrying`). Its water is walked land on the people's map
/// (`PeopleMap.afloat`), so that the ways lead over it.
final class Ferry {
  Ferry({
    required this.near,
    required this.far,
    required this.tribe,
    this.work = 0,
    this.ready = false,
    this.year,
    this.at = 0,
    this.heading = 0,
    this.idle = 0,
    List<int>? riders,
    List<({int id, bool far})>? queue,
  }) : was = at,
       riders = riders ?? [],
       queue = queue ?? [];

  /// The most people a raft takes over at once.
  static const seats = 12;

  /// How long a raft is along the way over, in cells: shorter than a cell,
  /// so that over water one cell across it goes from bank to bank.
  static const length = 0.5;

  /// How far a raft goes in a second of the sketch, in cells: twice as far
  /// as a person walks. Slower, a tribe moving over waited for it at the
  /// landing for years and starved (owner's word of 2026-11-15, with
  /// [seats]: `2026-11-15-world-ferry-report.md`).
  static const speed = Person.speed * 2;

  /// How long a raft with people on it lies by a landing with no one more
  /// getting on before it goes over, in seconds of the sketch.
  static const boardSeconds = 0.5;

  /// The landing the tribe ties the raft from.
  final int near;

  /// The landing across the water.
  final int far;

  /// The id of the tribe that tied it last.
  int tribe;

  /// The trips with poles carried to [near] and worked there.
  int work;

  /// Whether it is tied and people cross by it.
  bool ready;

  /// The year of the world it was tied in; null while it is not.
  int? year;

  /// Where the raft is on its way over: 0 lying by [near], 1 by [far].
  double at;

  /// Where it was before the last step, for the picture to draw it between;
  /// not written.
  double was;

  /// Where it goes: 1 over to [far], -1 back to [near], 0 lying by a
  /// landing.
  int heading;

  /// Seconds it has lain by its landing since the last got on.
  double idle;

  /// Who rides it, by `Person.id`, in the order they got on: the place
  /// they stand on it ([seat]).
  final List<int> riders;

  /// Who waits at its landings, by `Person.id`, in the order they came,
  /// with whether at [far].
  final List<({int id, bool far})> queue;

  /// Whether it lies by [far]: by [near] otherwise.
  bool get byFar => at >= 0.5;

  /// The steps along x and along y of a map [size] across from [near]
  /// toward [far]: one of them 0, the other 1 or -1.
  (int, int) way(int size) =>
      ((far % size - near % size).sign, (far ~/ size - near ~/ size).sign);

  /// How far the raft goes from landing to landing on a map [size]
  /// across, in cells: from lying against the bank of [near] to lying
  /// against that of [far].
  double run(int size) =>
      (far % size - near % size).abs() +
      (far ~/ size - near ~/ size).abs() -
      1 -
      length;

  /// The middle of the raft on a map [size] across, in cells, at [at], or
  /// at [on] where given.
  (double, double) middle(int size, {double? on}) {
    final (dx, dy) = way(size);
    final along = 0.5 + length / 2 + (on ?? at) * run(size);
    return (near % size + 0.5 + dx * along, near ~/ size + 0.5 + dy * along);
  }

  /// Where the one in place [k] of [riders] stands on the raft on a map
  /// [size] across: rows of three across the way, the first in front.
  (double, double) seat(int k, int size) {
    final (dx, dy) = way(size);
    final (x, y) = middle(size);
    final front = heading == 0 ? (byFar ? -1 : 1) : heading;
    final along = (0.18 - k ~/ 3 * 0.12) * front;
    final across = (k % 3 - 1) * 0.14;
    return (x + dx * along - dy * across, y + dy * along + dx * across);
  }

  /// Where the one in place [k] of [riders] steps off at the landing the
  /// raft lies by, on a map [size] across: in it, by the water.
  (double, double) ashore(int k, int size) {
    final (dx, dy) = way(size);
    final landing = byFar ? far : near;
    final back = byFar ? 1 : -1;
    final across = (k % 3 - 1) * 0.2;
    final along = -back * (0.1 + k ~/ 3 * 0.1);
    return (
      landing % size + 0.5 + dx * along - dy * across,
      landing ~/ size + 0.5 + dy * along + dx * across,
    );
  }

  /// The cells of water between the landings of a map [size] across, from
  /// the one next to [near] to the one next to [far].
  List<int> water(int size) => between(near, far, size);

  /// The cells of water between the landings [near] and [far] of a map
  /// [size] across, from the one next to [near].
  static List<int> between(int near, int far, int size) {
    final nx = near % size, ny = near ~/ size;
    final fx = far % size, fy = far ~/ size;
    final dx = (fx - nx).sign, dy = (fy - ny).sign;
    final steps = (fx - nx).abs() + (fy - ny).abs();
    return [for (var k = 1; k < steps; k++) (ny + dy * k) * size + nx + dx * k];
  }

  /// Whether the landings lie on one axis of a map [size] across with 1 to
  /// `People.raftSpan` cells between them, as a tied one does.
  bool spans(int size) {
    final dx = (far % size - near % size).abs();
    final dy = (far ~/ size - near ~/ size).abs();
    final apart = dx + dy;
    return (dx == 0 || dy == 0) && apart >= 2 && apart <= People.raftSpan + 1;
  }

  /// What water it crosses, by the first cell of [water] on [land].
  Water kind(WorldLand land) => land.water[water(land.size).first];

  /// Reads a crossing written by [toJson]; null for one with no landing.
  /// One written before rafts went over lies by [near] with no one on it.
  static Ferry? fromJson(Map<String, Object?> json) {
    final near = json['near'], far = json['far'];
    if (near is! int || far is! int) return null;
    return Ferry(
      near: near,
      far: far,
      tribe: json['tribe'] as int? ?? 0,
      work: (json['work'] as num?)?.toInt() ?? 0,
      ready: json['ready'] as bool? ?? false,
      year: json['year'] as int?,
      at: ((json['at'] as num?)?.toDouble() ?? 0).clamp(0, 1),
      heading: (json['heading'] as int? ?? 0).sign,
      idle: (json['idle'] as num?)?.toDouble() ?? 0,
      riders: [
        for (final id in json['riders'] as List<Object?>? ?? const [])
          ?(id is int ? id : null),
      ],
      queue: [
        for (final e in json['queue'] as List<Object?>? ?? const [])
          if (e case [final int id, final bool far]) (id: id, far: far),
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'near': near,
    'far': far,
    'tribe': tribe,
    if (work > 0) 'work': work,
    if (ready) 'ready': true,
    'year': ?year,
    if (at > 0) 'at': at,
    if (heading != 0) 'heading': heading,
    if (idle > 0) 'idle': idle,
    if (riders.isNotEmpty) 'riders': riders,
    if (queue.isNotEmpty)
      'queue': [
        for (final q in queue) [q.id, q.far],
      ],
  };
}
