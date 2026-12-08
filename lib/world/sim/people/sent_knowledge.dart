import 'knowledge.dart';

/// What one tribe learnt and has sent on to another, not yet there: the
/// news of it on its way between the camps. Kept in the order it was sent.
final class SentKnowledge {
  SentKnowledge();

  /// Reads a queue written by [toJson]. A thing known that [Known.fromJson]
  /// lets go of is let go of here too.
  factory SentKnowledge.fromJson(List<Object?> json) {
    final s = SentKnowledge();
    for (final e in json) {
      final m = e! as Map<String, Object?>;
      if (Known.fromJson(m['known']! as Map<String, Object?>)
          case final known?) {
        s._queue.add((
          to: m['to']! as int,
          year: m['year']! as int,
          known: known,
        ));
      }
    }
    return s;
  }

  final List<({int to, int year, Known known})> _queue = [];

  /// Whether nothing is on its way.
  bool get isEmpty => _queue.isEmpty;

  /// How many things are on their way.
  int get length => _queue.length;

  /// Sends [k] to the tribe numbered [to], to be there in [year].
  void send(int to, int year, Known k) =>
      _queue.add((to: to, year: year, known: k));

  /// Sends all that is on its way to the tribe numbered [from] to the tribe
  /// numbered [to] as well, to be there in the same year: [to] parted
  /// from [from] before it came. Each goes just after the one it copies.
  void copyFor(int from, int to) {
    final was = [..._queue];
    _queue.clear();
    for (final e in was) {
      _queue.add(e);
      if (e.to == from) _queue.add((to: to, year: e.year, known: e.known));
    }
  }

  /// Takes what is there by [year], in the order it was sent: the tribe it
  /// is for ([to], a [Tribe.id]) and what it is.
  List<({int to, Known known})> due(int year) {
    final out = <({int to, Known known})>[];
    _queue.removeWhere((e) {
      if (e.year > year) return false;
      out.add((to: e.to, known: e.known));
      return true;
    });
    return out;
  }

  /// What is on its way, as `to`, `year` and the thing `known`.
  List<Object?> toJson() => [
    for (final e in _queue)
      {'to': e.to, 'year': e.year, 'known': e.known.toJson()},
  ];
}
