// A periodic task's rule as its form chooses it (task 84): an interval, or
// a time of day on some days or once a month, rather than its header's words
// typed by hand («всё остальное я должен в свободной форме писать?»,
// the owner at the trial).

import '../core/model/load_pause.dart';
import '../launch/launch_login.dart';

/// How a periodic task's rule runs it.
enum PeriodicRuleKind {
  /// Every so many minutes, hours or days: `every 30m`.
  every,

  /// At a time of day on some days of the week: `at 10:00 mon,wed`.
  at,

  /// At a time of day on a day of every month: `at 10:00 monthly 15` (task
  /// 335).
  month,
}

/// The unit of an interval, as its rule writes it.
enum PeriodicUnit {
  m,
  h,
  d;

  static PeriodicUnit? fromWire(String text) => switch (text) {
    'm' => m,
    'h' => h,
    'd' => d,
    _ => null,
  };
}

/// The days of the week as a rule names them, Monday first.
const periodicWeekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// The longest a month is: a month without the day chosen runs on its last.
const periodicMonthDays = 31;

/// The shortest month is so long: a day after it some month lacks.
const periodicShortMonthDays = 28;

/// The day of the month [text] names as a rule writes it, 1 to 31, none for
/// anything else, as the helper reads it.
int? periodicMonthDay(String text) {
  if (!RegExp(r'^\d{1,2}$').hasMatch(text)) return null;
  final day = int.parse(text);
  return day >= 1 && day <= periodicMonthDays ? day : null;
}

/// A rule in its parts.
final class PeriodicRuleChoice {
  const PeriodicRuleChoice({
    required this.kind,
    this.count = 30,
    this.unit = PeriodicUnit.m,
    this.hour = 9,
    this.minute = 0,
    this.days = const {...periodicWeekdays},
    this.monthDay = 1,
  });

  /// A new task's: every 30 minutes.
  static const fresh = PeriodicRuleChoice(kind: PeriodicRuleKind.every);

  final PeriodicRuleKind kind;
  final int count;
  final PeriodicUnit unit;
  final int hour;
  final int minute;

  /// The days a time of day runs on; all seven are every day.
  final Set<String> days;

  /// The day of the month a rule once a month runs on.
  final int monthDay;

  /// [rule] in its parts: a new task's for none, and none for a rule the
  /// form cannot show, which stays as it is written until the owner chooses
  /// another.
  static PeriodicRuleChoice? parse(String? rule) {
    final text = rule?.trim() ?? '';
    if (text.isEmpty) return fresh;
    final parts = text.split(RegExp(r'\s+'));
    switch (parts) {
      case ['every', final interval]:
        final match = RegExp(r'^(\d{1,4})([mhd])$').firstMatch(interval);
        final count = int.tryParse(match?.group(1) ?? '');
        final unit = PeriodicUnit.fromWire(match?.group(2) ?? '');
        if (count == null || count < 1 || unit == null) return null;
        return PeriodicRuleChoice(
          kind: PeriodicRuleKind.every,
          count: count,
          unit: unit,
        );
      case ['at', final time, ...final on]:
        final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(time);
        final hour = int.tryParse(match?.group(1) ?? '');
        final minute = int.tryParse(match?.group(2) ?? '');
        if (hour == null || minute == null || hour > 23 || minute > 59) {
          return null;
        }
        final at = PeriodicRuleChoice(
          kind: PeriodicRuleKind.at,
          hour: hour,
          minute: minute,
        );
        switch (on) {
          case ['monthly', final day]:
            final monthDay = periodicMonthDay(day);
            if (monthDay == null) return null;
            return at.copyWith(
              kind: PeriodicRuleKind.month,
              monthDay: monthDay,
            );
          case ['daily']:
            return at;
          case [final days]:
            final named = days.split(',');
            if (!named.every(periodicWeekdays.contains)) return null;
            return at.copyWith(days: {...named});
          default:
            return null;
        }
      default:
        return null;
    }
  }

  /// The rule its header writes. A time of day on no day is no rule the
  /// helper takes: [complete] says so.
  String get rule => switch (kind) {
    PeriodicRuleKind.every => 'every $count${unit.name}',
    PeriodicRuleKind.at when days.length == periodicWeekdays.length =>
      'at $time daily',
    PeriodicRuleKind.at =>
      'at $time ${periodicWeekdays.where(days.contains).join(',')}',
    PeriodicRuleKind.month => 'at $time monthly $monthDay',
  };

  /// The time of day as the rule writes it and the form shows it: `09:05`.
  String get time =>
      '${hour.toString().padLeft(2, '0')}:'
      '${minute.toString().padLeft(2, '0')}';

  /// Whether some months lack the day chosen: those run on their last.
  bool get shortMonths => monthDay > periodicShortMonthDays;

  /// Whether the choice makes a rule the helper takes: an interval of at
  /// least one, a time of day on at least one day.
  bool get complete => switch (kind) {
    PeriodicRuleKind.every => count >= 1,
    PeriodicRuleKind.at => days.isNotEmpty,
    PeriodicRuleKind.month => true,
  };

  PeriodicRuleChoice copyWith({
    PeriodicRuleKind? kind,
    int? count,
    PeriodicUnit? unit,
    int? hour,
    int? minute,
    Set<String>? days,
    int? monthDay,
  }) => PeriodicRuleChoice(
    kind: kind ?? this.kind,
    count: count ?? this.count,
    unit: unit ?? this.unit,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    days: days ?? this.days,
    monthDay: monthDay ?? this.monthDay,
  );
}

/// The limits the form offers, in minutes; none is the default, 2 hours.
const periodicLimitChoices = [15, 30, 60, 120, 240, 480, 1440];

/// The models the form offers Claude Code by their aliases, which its CLI
/// takes whatever model each stands for now; codex's are typed.
const periodicClaudeModels = ['opus', 'sonnet', 'haiku'];

/// What the settings' fields offer beside their own: the window's logins
/// and the panel that picks a command's file (task 84). None in a form
/// that has neither.
final class PeriodicChoices {
  const PeriodicChoices({
    this.logins = const [],
    this.chooseFile,
    this.startingAt,
    this.awayReturn = AwayReturn.lower,
  });

  /// The logins the new session dialog offers, the shared one among them.
  final List<LaunchLogin> logins;

  /// The panel of a command's file, open on [startingAt]; null: cancelled.
  final Future<String?> Function(String startingAt)? chooseFile;

  /// Where the panel of a command's file opens: the project's folder.
  final String? startingAt;

  /// The settings' way of a run once the owner is back, which a task with
  /// none of its own takes.
  final AwayReturn awayReturn;
}
