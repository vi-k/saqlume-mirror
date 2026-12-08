import 'package:flutter/foundation.dart';

import '../ipc/protocol_codec.dart';

/// The two windows of a Claude Code subscription that its status line reports.
enum RateLimitWindowKind {
  fiveHour('five_hour'),
  sevenDay('seven_day');

  const RateLimitWindowKind(this.wireName);

  /// The key the snapshot gives the window.
  final String wireName;
}

/// How much of a window is used and when it resets.
@immutable
final class RateLimitWindow {
  const RateLimitWindow({required this.usedPercentage, required this.resetsAt});

  /// Read from the entry's object under the window's key. Throws a
  /// [FormatException] when a number or the reset is missing or unreadable.
  factory RateLimitWindow.fromJson(Map<String, Object?> json) =>
      RateLimitWindow(
        usedPercentage: requiredDouble(json, 'used_percentage'),
        resetsAt: requiredDateTime(json, 'resets_at'),
      );

  /// How much of the window is used, 0 to 100.
  final double usedPercentage;

  /// When the window ends and a new one starts.
  final DateTime resetsAt;

  @override
  bool operator ==(Object other) =>
      other is RateLimitWindow &&
      other.usedPercentage == usedPercentage &&
      other.resetsAt == resetsAt;

  @override
  int get hashCode => Object.hash(usedPercentage, resetsAt);
}

/// The limits of one login. Sessions of the same account share them, so the
/// helper keeps them by login and not by session.
@immutable
final class LoginRateLimits {
  const LoginRateLimits({
    required this.accountSlot,
    required this.windows,
    required this.receivedAt,
  });

  /// The login's alias slot, or null for the shared login.
  final String? accountSlot;

  /// The windows the helper heard, each under its kind. A window the status
  /// line left out is missing, and so may both be.
  final Map<RateLimitWindowKind, RateLimitWindow> windows;

  /// When the login's windows last changed. A status line that only repeats
  /// them, as an idle session's does, leaves it where it was.
  final DateTime receivedAt;

  /// The entry, or nothing when it cannot be read.
  ///
  /// One login's limits this build cannot read are not drawn, and the
  /// snapshot they came in is read all the same. A window without its reset
  /// or its number is left out of the entry rather than the entry out of the
  /// snapshot: the other window is still true.
  static LoginRateLimits? tryFromJson(Object? json) {
    try {
      final map = objectMap(json);
      final slot = switch (map['account_slot']) {
        null => null,
        final String value => value,
        _ => throw invalidProtocolMessage(),
      };
      final windows = <RateLimitWindowKind, RateLimitWindow>{};
      for (final kind in RateLimitWindowKind.values) {
        final value = map[kind.wireName];
        if (value == null) continue;
        try {
          windows[kind] = RateLimitWindow.fromJson(objectMap(value));
        } on FormatException {
          continue;
        }
      }
      return LoginRateLimits(
        accountSlot: slot,
        windows: Map.unmodifiable(windows),
        receivedAt: requiredDateTime(map, 'received_at'),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LoginRateLimits &&
      other.accountSlot == accountSlot &&
      mapEquals(other.windows, windows) &&
      other.receivedAt == receivedAt;

  @override
  int get hashCode => Object.hash(
    accountSlot,
    receivedAt,
    Object.hashAllUnordered(
      windows.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}
