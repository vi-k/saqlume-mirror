import 'package:flutter/foundation.dart';

import 'settings.dart';

/// A change of a setting under the owner's lock that waits for their press
/// (task 560): a session asked for it, or a line of `settings.conf` says it.
/// Nothing has changed yet.
@immutable
final class SettingAsk {
  const SettingAsk({
    required this.id,
    required this.change,
    required this.askedAt,
    this.sessionId,
    this.sessionName,
    this.sessionCwd,
    this.why,
  });

  /// What the answer goes back under.
  final String id;
  final LockedChange change;
  final DateTime askedAt;

  /// The row of the session that asks; none for a line of the file.
  final String? sessionId;
  final String? sessionName;
  final String? sessionCwd;

  /// The session's reason.
  final String? why;

  /// Null for a setting or a value this build does not know: there would be
  /// nothing true to say on the plaque.
  static SettingAsk? tryFromJson(Object? json) {
    if (json is! Map) return null;
    String? read(String key) => switch (json[key]) {
      final String value when value.isNotEmpty => value,
      _ => null,
    };
    final id = read('id');
    final at = DateTime.tryParse(read('at') ?? '');
    final change = LockedChange._fromWire(
      json['key'],
      json['now'],
      json['asked'],
    );
    final session = read('session_id');
    if (id == null || at == null || change == null) return null;
    if (json['by'] != (session == null ? 'file' : 'session')) return null;
    return SettingAsk(
      id: id,
      change: change,
      askedAt: at,
      sessionId: session,
      sessionName: read('session_name'),
      sessionCwd: read('session_cwd'),
      why: read('why'),
    );
  }
}

/// A setting under the owner's lock with the value in force and the one asked.
@immutable
sealed class LockedChange {
  const LockedChange();

  static LockedChange? _fromWire(Object? key, Object? now, Object? asked) {
    if (key == 'agents.run_commands' || key == 'agents.take_pictures') {
      final policies = AgentRunPolicy.values.asNameMap();
      return switch ((policies[now], policies[asked])) {
        (final now?, final asked?) =>
          key == 'agents.run_commands'
              ? AgentRunsChange(now, asked)
              : AgentPicturesChange(now, asked),
        _ => null,
      };
    }
    if (key == 'agents.defer_tasks') {
      final policies = TrackerDeferPolicy.values.asNameMap();
      return switch ((policies[now], policies[asked])) {
        (final now?, final asked?) => DeferPolicyChange(now, asked),
        _ => null,
      };
    }
    return switch ((key, now, asked)) {
      ('agents.watch', final bool now, final bool asked) => MonitoringChange(
        now,
        asked,
      ),
      ('consent.arm_delay', final int now, final int asked) => ArmDelayChange(
        Duration(milliseconds: now),
        Duration(milliseconds: asked),
      ),
      _ => null,
    };
  }
}

final class AgentRunsChange extends LockedChange {
  const AgentRunsChange(this.now, this.asked);

  final AgentRunPolicy now;
  final AgentRunPolicy asked;

  @override
  String toString() => 'runs $now $asked';
}

final class AgentPicturesChange extends LockedChange {
  const AgentPicturesChange(this.now, this.asked);

  final AgentRunPolicy now;
  final AgentRunPolicy asked;

  @override
  String toString() => 'pictures $now $asked';
}

final class DeferPolicyChange extends LockedChange {
  const DeferPolicyChange(this.now, this.asked);

  final TrackerDeferPolicy now;
  final TrackerDeferPolicy asked;

  @override
  String toString() => 'deferring $now $asked';
}

final class MonitoringChange extends LockedChange {
  const MonitoringChange(this.now, this.asked);

  final bool now;
  final bool asked;

  @override
  String toString() => 'monitoring $now $asked';
}

final class ArmDelayChange extends LockedChange {
  const ArmDelayChange(this.now, this.asked);

  final Duration now;
  final Duration asked;

  @override
  String toString() => 'delay $now $asked';
}
