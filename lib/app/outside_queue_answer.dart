import 'dart:convert';

import '../agents/desk/command_line.dart';

/// What the command of an outside queue printed, read (task 604). The format is
/// the user's to write a command for, and is told in `README.md`, «Queues kept
/// elsewhere»: a key this build does not know is passed over, and anything it
/// cannot read is an [OutsideShapeFault] that says where.
final class OutsideAnswer {
  const OutsideAnswer({
    this.places = const [],
    this.running = const [],
    this.waiting = const [],
    this.moreWaiting = false,
    this.inOrder = true,
    this.cut = false,
    this.unshownRunning = 0,
    this.unshownWaiting = 0,
  });

  /// Throws [OutsideShapeFault].
  factory OutsideAnswer.read(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (error) {
      final before = text.substring(
        0,
        (error.offset ?? 0).clamp(0, text.length),
      );
      throw OutsideShapeFault.notJson('\n'.allMatches(before).length + 1);
    }
    final whole = _object(json, '');
    if (whole[_mark] != version) {
      throw const OutsideShapeFault(_mark, OutsideNeed.version);
    }
    final places = _list(whole, 'places', '', optional: true);
    final running = _list(whole, 'running', '');
    final waiting = _list(whole, 'waiting', '');
    final goes = running.take(maximumJobs);
    final stands = waiting.take(maximumJobs - goes.length);
    return OutsideAnswer(
      places: [
        for (final (at, place) in places.take(maximumPlaces).indexed)
          _place(place, 'places[$at]'),
      ],
      running: [
        for (final (at, job) in goes.indexed) _job(job, 'running[$at]'),
      ],
      waiting: [
        for (final (at, job) in stands.indexed) _job(job, 'waiting[$at]'),
      ],
      moreWaiting: _flag(whole, 'more_waiting', '') ?? false,
      inOrder: _flag(whole, 'in_order', '') ?? true,
      cut:
          running.length + waiting.length > maximumJobs ||
          places.length > maximumPlaces,
      unshownRunning: running.length - goes.length,
      unshownWaiting: waiting.length - stands.length,
    );
  }

  static const version = 1;
  static const maximumJobs = 200;
  static const maximumPlaces = 32;
  static const maximumTitle = 500;
  static const _maximumName = 100;
  static const _mark = 'saqlume_queue';

  final List<OutsidePlace> places;
  final List<OutsideJob> running;

  /// In the order they will go, if [inOrder].
  final List<OutsideJob> waiting;

  /// Others may stand before those shown: the command does not know them all.
  final bool moreWaiting;

  /// The command promises the order of [waiting]: false where a later one may
  /// go first, as when it fits a place that came free and the first does not
  /// (task 607).
  final bool inOrder;

  /// Whether the place of one among [waiting] is its place in the queue.
  bool get numbered => inOrder && !moreWaiting;

  /// The command told of more than is shown.
  final bool cut;

  /// How many jobs told of are not among [running] and [waiting].
  final int unshownRunning;
  final int unshownWaiting;

  /// How many the command told of, shown or not.
  int get runningInAll => running.length + unshownRunning;
  int get waitingInAll => waiting.length + unshownWaiting;

  bool get empty => running.isEmpty && waiting.isEmpty && !moreWaiting;

  /// The places taken by something the command does not name.
  List<String> get takenUnnamed {
    final named = {for (final job in running) job.place};
    return [
      for (final place in places)
        if (place.busy && !named.contains(place.name)) place.name,
    ];
  }

  static OutsidePlace _place(Object? json, String path) {
    final map = _object(json, path);
    return OutsidePlace(
      name: _shown(_text(map, 'name', path), _maximumName),
      busy:
          _flag(map, 'busy', path) ??
          (throw OutsideShapeFault('$path.busy', OutsideNeed.flag)),
    );
  }

  static OutsideJob _job(Object? json, String path) {
    final map = _object(json, path);
    final place = _maybeText(map, 'place', path);
    return OutsideJob(
      id: _shown(_text(map, 'id', path), _maximumName),
      title: _shown(_text(map, 'title', path), maximumTitle),
      place: place == null ? null : _shown(place, _maximumName),
      anyPlace: map.containsKey('place') && place == null,
      sent: _time(map, 'sent', path),
      folder: _maybeText(map, 'folder', path),
      session: map['session'] == null
          ? null
          : _session(map['session'], '$path.session'),
    );
  }

  static OutsideSession _session(Object? json, String path) {
    final map = _object(json, path);
    final name = _maybeText(map, 'name', path);
    return OutsideSession(
      agent: _text(map, 'agent', path),
      id: _text(map, 'id', path),
      name: name == null ? null : _shown(name, _maximumName),
    );
  }

  static Map<String, Object?> _object(Object? json, String path) =>
      json is Map<String, Object?>
      ? json
      : throw OutsideShapeFault(path, OutsideNeed.object);

  static List<Object?> _list(
    Map<String, Object?> map,
    String key,
    String path, {
    bool optional = false,
  }) => switch (map[key]) {
    final List<Object?> list => list,
    null when optional => const [],
    _ => throw OutsideShapeFault(_at(path, key), OutsideNeed.list),
  };

  static String _text(Map<String, Object?> map, String key, String path) =>
      _maybeText(map, key, path) ??
      (throw OutsideShapeFault(_at(path, key), OutsideNeed.text));

  static String? _maybeText(
    Map<String, Object?> map,
    String key,
    String path,
  ) => switch (map[key]) {
    null => null,
    final String text when text.trim().isNotEmpty => text,
    _ => throw OutsideShapeFault(_at(path, key), OutsideNeed.text),
  };

  static bool? _flag(Map<String, Object?> map, String key, String path) =>
      switch (map[key]) {
        null => null,
        final bool flag => flag,
        _ => throw OutsideShapeFault(_at(path, key), OutsideNeed.flag),
      };

  /// With its zone: without one it would be read as this computer's, and the
  /// queue may stand on another.
  static DateTime? _time(Map<String, Object?> map, String key, String path) {
    final said = map[key];
    if (said == null) return null;
    final time = said is String ? DateTime.tryParse(said) : null;
    if (time == null || !time.isUtc) {
      throw OutsideShapeFault(_at(path, key), OutsideNeed.time);
    }
    return time;
  }

  static String _at(String path, String key) =>
      path.isEmpty ? key : '$path.$key';

  static String _shown(String text, int most) {
    final runes = text.trim().runes;
    return visibleText(
      runes.length > most
          ? '${String.fromCharCodes(runes.take(most))}…'
          : text.trim(),
    );
  }
}

/// A machine, a stand or whatever takes one job at a time.
final class OutsidePlace {
  const OutsidePlace({required this.name, required this.busy});

  final String name;
  final bool busy;
}

final class OutsideJob {
  const OutsideJob({
    required this.id,
    required this.title,
    this.place,
    this.anyPlace = false,
    this.sent,
    this.folder,
    this.session,
  });

  final String id;
  final String title;

  /// Where it goes, or the place a waiting one asked for.
  final String? place;

  /// It is known to have asked for none; false with no [place] is not known.
  final bool anyPlace;
  final DateTime? sent;

  /// Where whoever sent it works, as the command wrote it.
  final String? folder;
  final OutsideSession? session;
}

final class OutsideSession {
  const OutsideSession({required this.agent, required this.id, this.name});

  /// `claude`, `codex`: as the command wrote it.
  final String agent;
  final String id;

  /// Its name when the job was sent.
  final String? name;
}

/// What stands where an [OutsideShapeFault] points.
enum OutsideNeed { json, version, object, list, text, flag, time }

/// The answer is not in the shape asked for.
final class OutsideShapeFault implements Exception {
  const OutsideShapeFault(this.path, this.need) : line = null;
  const OutsideShapeFault.notJson(int this.line)
    : path = '',
      need = OutsideNeed.json;

  /// `running[2].title`; empty for the whole answer.
  final String path;
  final OutsideNeed need;

  /// Of what is not JSON at all, from one.
  final int? line;

  @override
  bool operator ==(Object other) =>
      other is OutsideShapeFault &&
      other.path == path &&
      other.need == need &&
      other.line == line;

  @override
  int get hashCode => Object.hash(path, need, line);

  @override
  String toString() => 'OutsideShapeFault($path, ${need.name}, $line)';
}
