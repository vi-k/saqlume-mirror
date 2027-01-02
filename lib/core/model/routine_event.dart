/// The events a routine may wait for (task 383): a kind and the moments it
/// has, as `protocol/fixtures/routine-events.json` lists them for both sides.
library;

import 'package:flutter/foundation.dart' show setEquals;

/// What happened with the thing an event is of.
enum RoutineMoment {
  /// It began.
  began,

  /// A warning became critical.
  worse,

  /// It is over.
  ended,

  /// It was over by the time it was noticed: its kind has this one alone.
  happened;

  static RoutineMoment? fromWire(Object? value) =>
      values.where((moment) => moment.name == value).firstOrNull;
}

const _graded = [RoutineMoment.began, RoutineMoment.worse, RoutineMoment.ended];
const _lasting = [RoutineMoment.began, RoutineMoment.ended];
const _past = [RoutineMoment.happened];

/// The kinds and the moments each has, in the order the form offers them.
const routineEventKinds = <String, List<RoutineMoment>>{
  'low_disk_space': _graded,
  'low_power_mode': _lasting,
  'battery_low': _graded,
  'limit_low': _graded,
  'memory_pressure': _graded,
  'swap_growth': _graded,
  'thermal_pressure': _graded,
  'host_cpu_sustained': _lasting,
  'network_gone': _lasting,
  'forgotten_descendant': _lasting,
  'stuck_process': _lasting,
  'suspected_agent_loop': _lasting,
  'identical_descendants': _lasting,
  'process_burst': _lasting,
  'pty_pool_low': _graded,
  'lid_hold_ending': _graded,
  'lid_hold_at_risk': _past,
  'lid_hold_broken': _past,
  'helper_stalled': _past,
};

/// Why a kind of event never comes as things stand.
enum RoutineDeafness {
  /// Its rule is off in the settings, or every number of it is nought.
  off,

  /// This computer has no such thing: no lid, no low power mode.
  notHere('not_here'),

  /// saqlume watches nothing now.
  monitoring;

  const RoutineDeafness([this._wire]);

  final String? _wire;

  static RoutineDeafness? fromWire(Object? value) =>
      values.where((why) => (why._wire ?? why.name) == value).firstOrNull;
}

/// An event a run was started by, as its line of the history names it.
final class RoutineRunEvent {
  const RoutineRunEvent(this.kind, this.moment, this.at);

  /// Null for a moment this build does not know, or one without a time.
  static RoutineRunEvent? tryFromJson(Object? json) {
    if (json case {
      'kind': final String kind,
      'moment': final moment,
      'at': final String at,
    }) {
      final what = RoutineMoment.fromWire(moment);
      final when = DateTime.tryParse(at);
      if (what != null && when != null) {
        return RoutineRunEvent(kind, what, when);
      }
    }
    return null;
  }

  final String kind;
  final RoutineMoment moment;
  final DateTime at;

  @override
  bool operator ==(Object other) =>
      other is RoutineRunEvent &&
      other.kind == kind &&
      other.moment == moment &&
      other.at == at;

  @override
  int get hashCode => Object.hash(kind, moment, at);
}

/// A kind of event with the moments of it a routine waits for.
final class RoutineEventChoice {
  const RoutineEventChoice(this.kind, this.moments);

  final String kind;
  final Set<RoutineMoment> moments;

  /// [word] of a rule, `low_power_mode:began,ended`; null for a kind or a
  /// moment this build does not know.
  static RoutineEventChoice? parse(String word) {
    final parts = word.split(':');
    if (parts.length != 2) return null;
    final has = routineEventKinds[parts.first];
    if (has == null) return null;
    final moments = <RoutineMoment>{};
    for (final name in parts.last.split(',')) {
      final moment = RoutineMoment.fromWire(name);
      if (moment == null || !has.contains(moment)) return null;
      moments.add(moment);
    }
    return RoutineEventChoice(parts.first, moments);
  }

  /// The word as the rule writes it, the moments in their order.
  String get word =>
      '$kind:${[for (final moment in RoutineMoment.values)
        if (moments.contains(moment)) moment.name].join(',')}';

  @override
  bool operator ==(Object other) =>
      other is RoutineEventChoice &&
      other.kind == kind &&
      setEquals(other.moments, moments);

  @override
  int get hashCode => Object.hash(kind, Object.hashAllUnordered(moments));
}
