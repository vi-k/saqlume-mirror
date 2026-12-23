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
  /// [FormatException] when the number is missing or anything is unreadable.
  factory RateLimitWindow.fromJson(Map<String, Object?> json) =>
      RateLimitWindow(
        usedPercentage: requiredDouble(json, 'used_percentage'),
        resetsAt: _optionalDateTime(json, 'resets_at'),
      );

  /// How much of the window is used, 0 to 100.
  final double usedPercentage;

  /// When the window ends and a new one starts; null for one not begun,
  /// which the login's next request starts.
  final DateTime? resetsAt;

  @override
  bool operator ==(Object other) =>
      other is RateLimitWindow &&
      other.usedPercentage == usedPercentage &&
      other.resetsAt == resetsAt;

  @override
  int get hashCode => Object.hash(usedPercentage, resetsAt);
}

DateTime? _optionalDateTime(Map<String, Object?> json, String key) =>
    json[key] == null ? null : requiredDateTime(json, key);

/// The week's limit of one model, on top of the login's own.
@immutable
final class ModelLimit {
  const ModelLimit({required this.name, required this.limit});

  /// The model as the server names it, «Fable».
  final String name;
  final RateLimitWindow limit;

  @override
  bool operator ==(Object other) =>
      other is ModelLimit && other.name == name && other.limit == limit;

  @override
  int get hashCode => Object.hash(name, limit);
}

/// What a login has left to pay with past its limits.
@immutable
final class CreditBalance {
  const CreditBalance({this.amount, this.currency, this.unlimited = false});

  final double? amount;

  /// The ISO code of a sum of money; null for credits counted by the piece.
  final String? currency;
  final bool unlimited;

  @override
  bool operator ==(Object other) =>
      other is CreditBalance &&
      other.amount == amount &&
      other.currency == currency &&
      other.unlimited == unlimited;

  @override
  int get hashCode => Object.hash(amount, currency, unlimited);
}

/// What only a poll says of a login (task 385): no session's status line has
/// it.
@immutable
final class PolledLimits {
  const PolledLimits({
    required this.at,
    this.models = const [],
    this.credits,
    this.resetCredits,
  });

  /// Throws a [FormatException] without its moment; anything else it cannot
  /// read is left out.
  factory PolledLimits.fromJson(Map<String, Object?> json) => PolledLimits(
    at: requiredDateTime(json, 'at'),
    models: List.unmodifiable([
      if (json['models'] case final List<Object?> models)
        for (final model in models)
          if (model case {'name': final String name})
            if (_readable(() => RateLimitWindow.fromJson(objectMap(model)))
                case final limit?)
              ModelLimit(name: name, limit: limit),
    ]),
    credits: switch (json['credits']) {
      {'unlimited': true} => const CreditBalance(unlimited: true),
      {'amount': final num amount, 'currency': final String currency} =>
        CreditBalance(amount: amount.toDouble(), currency: currency),
      {'amount': final num amount} => CreditBalance(amount: amount.toDouble()),
      _ => null,
    },
    resetCredits: switch (json['reset_credits']) {
      final int count => count,
      _ => null,
    },
  );

  /// When the poll was asked.
  final DateTime at;
  final List<ModelLimit> models;
  final CreditBalance? credits;

  /// How many times codex lets the owner start a window over.
  final int? resetCredits;

  @override
  bool operator ==(Object other) =>
      other is PolledLimits &&
      other.at == at &&
      listEquals(other.models, models) &&
      other.credits == credits &&
      other.resetCredits == resetCredits;

  @override
  int get hashCode =>
      Object.hash(at, Object.hashAll(models), credits, resetCredits);
}

T? _readable<T>(T Function() read) {
  try {
    return read();
  } on FormatException {
    return null;
  }
}

/// The limits of one login. Sessions of the same account share them, so the
/// helper keeps them by login and not by session.
@immutable
final class LoginRateLimits {
  const LoginRateLimits({
    required this.accountSlot,
    required this.windows,
    required this.receivedAt,
    DateTime? checkedAt,
    this.polled,
  }) : checkedAt = checkedAt ?? receivedAt;

  /// The login's alias slot, or null for the shared login.
  final String? accountSlot;

  /// The windows the helper heard, each under its kind. A window the status
  /// line left out is missing, and so may both be.
  final Map<RateLimitWindowKind, RateLimitWindow> windows;

  /// When the login's windows last changed. A status line that only repeats
  /// them, as an idle session's does, leaves it where it was.
  final DateTime receivedAt;

  /// When the windows were last known to be right: a poll's answer or a
  /// session's own new one, the same numbers or not. A helper from before
  /// polls does not say it, and [receivedAt] stands for it.
  final DateTime checkedAt;

  /// What the last poll said besides the windows; null without one.
  final PolledLimits? polled;

  /// The entry, or nothing when it cannot be read.
  ///
  /// One login's limits this build cannot read are not drawn, and the
  /// snapshot they came in is read all the same. A window without its
  /// number is left out of the entry rather than the entry out of the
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
        checkedAt: _readable<DateTime?>(
          () => _optionalDateTime(map, 'checked_at'),
        ),
        polled: map['polled'] == null
            ? null
            : _readable(() => PolledLimits.fromJson(objectMap(map['polled']))),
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
      other.receivedAt == receivedAt &&
      other.checkedAt == checkedAt &&
      other.polled == polled;

  @override
  int get hashCode => Object.hash(
    accountSlot,
    receivedAt,
    checkedAt,
    polled,
    Object.hashAllUnordered(
      windows.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}
