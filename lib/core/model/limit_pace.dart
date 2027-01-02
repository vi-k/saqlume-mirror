import 'package:flutter/foundation.dart';

import 'rate_limits.dart';

/// Where a limit goes at the average pace of its window so far: «покажи,
/// когда кончится при таком расходе» is the owner's task 648, 2027-01-02.
@immutable
sealed class LimitPace {
  const LimitPace();
}

/// It runs out before its reset.
final class LimitRunsOut extends LimitPace {
  const LimitRunsOut({
    required this.at,
    required this.named,
    this.byDay = false,
  });

  /// The moment the pace gives.
  final DateTime at;

  /// The moment as it is said: of five hours to the nearest five minutes, of
  /// a week [at] itself, said by its day.
  final DateTime named;

  /// Whether only the day is said: a week's forecast is no nearer.
  final bool byDay;

  /// When it is said no more without a new number: a moment passed is no
  /// forecast.
  DateTime get goesAt => named.isBefore(at) ? named : at;

  @override
  bool operator ==(Object other) =>
      other is LimitRunsOut &&
      other.at == at &&
      other.named == named &&
      other.byDay == byDay;

  @override
  int get hashCode => Object.hash(at, named, byDay);
}

/// It lasts to its reset, [percent] of it used by then: never said as
/// «enough», as a rush of work is not seen ahead.
final class LimitLasts extends LimitPace {
  const LimitLasts(this.percent);

  final int percent;

  @override
  bool operator ==(Object other) =>
      other is LimitLasts && other.percent == percent;

  @override
  int get hashCode => percent.hashCode;
}

/// How long a window of [kind] is, and how much of it has to pass before its
/// pace says anything.
({Duration length, Duration quiet}) _sizeOf(RateLimitWindowKind kind) =>
    switch (kind) {
      RateLimitWindowKind.fiveHour => (
        length: const Duration(hours: 5),
        quiet: const Duration(hours: 1),
      ),
      RateLimitWindowKind.sevenDay => (
        length: const Duration(days: 7),
        quiet: const Duration(days: 1),
      ),
    };

/// The pace of [window], whose number was right at [readAt], as it stands at
/// [now]. None for a window not begun or begun lately, with nothing used or
/// nothing left, past its reset, or whose end was to come before [now] or
/// would be said as the reset itself.
LimitPace? limitPace(
  RateLimitWindow window,
  RateLimitWindowKind kind, {
  required DateTime readAt,
  required DateTime now,
}) {
  final reset = window.resetsAt;
  final said = window.usedPercentage.round();
  if (reset == null || said <= 0 || said >= 100) return null;
  if (!now.isBefore(reset) || !readAt.isBefore(reset)) return null;
  final size = _sizeOf(kind);
  final passed = readAt.difference(reset.subtract(size.length));
  if (passed < size.quiet) return null;
  final used = window.usedPercentage;
  final at = readAt.add(passed * ((100 - used) / used));
  if (!at.isBefore(reset)) {
    final percent = used * size.length.inSeconds / passed.inSeconds;
    return LimitLasts(percent.round().clamp(0, 99));
  }
  final LimitRunsOut out;
  switch (kind) {
    case RateLimitWindowKind.fiveHour:
      const step = Duration.millisecondsPerMinute * 5;
      final named = DateTime.fromMillisecondsSinceEpoch(
        (at.millisecondsSinceEpoch / step).round() * step,
        isUtc: at.isUtc,
      );
      if (!named.isBefore(reset)) return null;
      out = LimitRunsOut(at: at, named: named);
    case RateLimitWindowKind.sevenDay:
      if (_day(at) == _day(reset)) return null;
      out = LimitRunsOut(at: at, named: at, byDay: true);
  }
  return now.isBefore(out.goesAt) ? out : null;
}

(int, int, int) _day(DateTime moment) {
  final local = moment.toLocal();
  return (local.year, local.month, local.day);
}
