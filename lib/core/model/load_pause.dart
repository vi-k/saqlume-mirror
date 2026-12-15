import 'package:flutter/foundation.dart' show listEquals;

import '../ipc/protocol_codec.dart';

/// What a run for while the owner is away does once the owner is back (task
/// 152): the `away_return` setting, and a periodic task's own `on_return`.
enum AwayReturn {
  /// On, as without the owner.
  goOn('go_on'),

  /// On, its processes giving way to the owner's.
  lower('lower'),

  /// It stands until the owner leaves.
  pause('pause'),

  /// The owner is asked; till they answer it goes on.
  ask('ask');

  const AwayReturn(this.wire);

  final String wire;

  /// None for no word and for one a newer build writes.
  static AwayReturn? fromWire(Object? value) =>
      values.where((way) => way.wire == value).firstOrNull;
}

/// What keeps a paused run from going on (task 152).
enum LoadPauseBy {
  /// The owner pressed «Pause the run».
  owner,
  hot,
  onBattery,

  /// The owner is back at the Mac, and the setting pauses the run.
  ownerBack;

  /// A reason a newer helper adds reads as the owner's: a row says of it only
  /// that the run is paused. None for `yield`, which is no reason but a place
  /// given up, and for what is no word.
  static LoadPauseBy? fromWire(Object? value) => switch (value) {
    'hot' => hot,
    'on_battery' => onBattery,
    'owner_back' => ownerBack,
    'yield' => null,
    String() => owner,
    _ => null,
  };

  /// The reasons of a wire's list, the one most plain to the owner first, as
  /// the helper's own order has it.
  static List<LoadPauseBy> listFromWire(Object? value) => switch (value) {
    final List<Object?> list => List.unmodifiable(
      {for (final item in list) ?fromWire(item)}.toList()
        ..sort((a, b) => a.index.compareTo(b.index)),
    ),
    _ => const [],
  };
}

/// Why the run of a periodic task stands, and since when.
final class PeriodicPause {
  const PeriodicPause({required this.by, required this.since});

  /// None for a field this build cannot read.
  static PeriodicPause? tryFromJson(Object? json) {
    if (json is! Map) return null;
    try {
      final map = objectMap(json);
      return PeriodicPause(
        by: LoadPauseBy.listFromWire(map['by']),
        since: requiredDateTime(map, 'since'),
      );
    } on FormatException {
      return null;
    }
  }

  final List<LoadPauseBy> by;
  final DateTime since;

  @override
  bool operator ==(Object other) =>
      other is PeriodicPause &&
      listEquals(other.by, by) &&
      other.since == since;

  @override
  int get hashCode => Object.hash(Object.hashAll(by), since);
}
