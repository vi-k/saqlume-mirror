// A periodic task's rule as its form chooses it (task 84): an interval, or
// a time of day on some days or once a month, rather than its header's words
// typed by hand («всё остальное я должен в свободной форме писать?»,
// the owner at the trial).

import '../core/model/load_pause.dart';
import '../core/model/routine_event.dart';
import '../core/model/routine_task.dart' show RoutineKind, routineManualRule;
import '../launch/launch_login.dart';

/// How a routine's rule runs it, in the order the form offers them: by hand,
/// then once (task 522).
enum RoutineRuleKind {
  /// Only when started: `manual` (task 522).
  manual,

  /// Once, at a moment: `once 2026-12-20 09:00` (task 393).
  once,

  /// Every so many minutes, hours or days: `every 30m`.
  every,

  /// At a time of day every day: `at 10:00 daily`, a choice of its own
  /// rather than all seven days marked (the owner at the trial of task 393:
  /// «если нужно каждый день можно вручную поставить все дни недели. но это
  /// странно»).
  daily,

  /// At a time of day on some days of the week: `at 10:00 mon,wed`.
  at,

  /// At a time of day on a day of every month: `at 10:00 monthly 15` (task
  /// 335).
  month,

  /// When something happens: `on low_power_mode:began` (task 383).
  event;

  /// What starts a routine of such a rule.
  RoutineKind get starts => switch (this) {
    manual => RoutineKind.manual,
    once => RoutineKind.once,
    every || daily || at || month => RoutineKind.periodic,
    event => RoutineKind.event,
  };
}

/// The unit of an interval, as its rule writes it.
enum RoutineUnit {
  m,
  h,
  d;

  static RoutineUnit? fromWire(String text) => switch (text) {
    'm' => m,
    'h' => h,
    'd' => d,
    _ => null,
  };
}

/// The days of the week as a rule names them, Monday first.
const routineWeekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// The days Days of the week starts with when chosen over all seven, which
/// are Every day's: Monday to Friday.
const routineWorkdays = {'mon', 'tue', 'wed', 'thu', 'fri'};

/// The longest a month is: a month without the day chosen runs on its last.
const routineMonthDays = 31;

/// The shortest month is so long: a day after it some month lacks.
const routineShortMonthDays = 28;

/// The day of the month [text] names as a rule writes it, 1 to 31, none for
/// anything else, as the helper reads it.
int? routineMonthDay(String text) {
  if (!RegExp(r'^\d{1,2}$').hasMatch(text)) return null;
  final day = int.parse(text);
  return day >= 1 && day <= routineMonthDays ? day : null;
}

/// A rule in its parts.
final class RoutineRuleChoice {
  const RoutineRuleChoice({
    required this.kind,
    this.count = 30,
    this.unit = RoutineUnit.m,
    this.hour = 9,
    this.minute = 0,
    this.days = const {...routineWeekdays},
    this.monthDay = 1,
    this.year = 2000,
    this.month = 1,
    this.day = 1,
    this.events = const [],
    this.apart,
  });

  /// A rule of one run whose moment is the first whole hour an hour or
  /// more after [now]: the form's choice when the owner picks One time.
  factory RoutineRuleChoice.onceAfter(DateTime now, {RoutineRuleChoice? from}) {
    final later = now.add(const Duration(hours: 1));
    final whole = DateTime(later.year, later.month, later.day, later.hour);
    final at = whole.isBefore(later)
        ? whole.add(const Duration(hours: 1))
        : whole;
    return (from ?? fresh).copyWith(
      kind: RoutineRuleKind.once,
      year: at.year,
      month: at.month,
      day: at.day,
      hour: at.hour,
      minute: at.minute,
    );
  }

  /// The ground of a kind chosen anew: every 30 minutes. A new routine's
  /// own is one run ([RoutineRuleChoice.onceAfter]; the owner at the trial
  /// of task 393: «по умолчанию пусть будет «Один раз»»).
  static const fresh = RoutineRuleChoice(kind: RoutineRuleKind.every);

  final RoutineRuleKind kind;
  final int count;
  final RoutineUnit unit;
  final int hour;
  final int minute;

  /// The days a time of day runs on; all seven are every day.
  final Set<String> days;

  /// The day of the month a rule once a month runs on.
  final int monthDay;

  /// The date a rule of one run runs on.
  final int year;
  final int month;
  final int day;

  /// The events a rule on events waits for (task 383).
  final List<RoutineEventChoice> events;

  /// The least between its runs as the rule writes it, `1h`; none as the
  /// settings say.
  final String? apart;

  /// The moment of a rule of one run as the Mac's clock reads it.
  DateTime get moment => DateTime(year, month, day, hour, minute);

  /// [rule] in its parts: a new task's for none, and none for a rule the
  /// form cannot show, which stays as it is written until the owner chooses
  /// another.
  static RoutineRuleChoice? parse(String? rule) {
    final text = rule?.trim() ?? '';
    if (text.isEmpty) return fresh;
    final parts = text.split(RegExp(r'\s+'));
    switch (parts) {
      case [routineManualRule]:
        return fresh.copyWith(kind: RoutineRuleKind.manual);
      case ['on', ...final said]:
        String? apart;
        var named = said;
        if (said case [...final before, 'apart', final interval]) {
          if (!RegExp(r'^[1-9]\d{0,3}[mhd]$').hasMatch(interval)) return null;
          apart = interval;
          named = before;
        }
        final events = [
          for (final word in named) RoutineEventChoice.parse(word),
        ];
        if (events.isEmpty || events.contains(null)) return null;
        return RoutineRuleChoice(
          kind: RoutineRuleKind.event,
          events: [...events.nonNulls],
          apart: apart,
        );
      case ['every', final interval]:
        final match = RegExp(r'^(\d{1,4})([mhd])$').firstMatch(interval);
        final count = int.tryParse(match?.group(1) ?? '');
        final unit = RoutineUnit.fromWire(match?.group(2) ?? '');
        if (count == null || count < 1 || unit == null) return null;
        return RoutineRuleChoice(
          kind: RoutineRuleKind.every,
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
        final at = RoutineRuleChoice(
          kind: RoutineRuleKind.at,
          hour: hour,
          minute: minute,
        );
        switch (on) {
          case ['monthly', final day]:
            final monthDay = routineMonthDay(day);
            if (monthDay == null) return null;
            return at.copyWith(kind: RoutineRuleKind.month, monthDay: monthDay);
          case ['daily']:
            return at.copyWith(kind: RoutineRuleKind.daily);
          case [final days]:
            final named = days.split(',');
            if (!named.every(routineWeekdays.contains)) return null;
            return at.copyWith(days: {...named});
          default:
            return null;
        }
      case ['once', final date, final time]:
        final day = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date);
        final clock = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(time);
        if (day == null || clock == null) return null;
        final (y, mo, d) = (
          int.parse(day[1]!),
          int.parse(day[2]!),
          int.parse(day[3]!),
        );
        final (h, mi) = (int.parse(clock[1]!), int.parse(clock[2]!));
        // A date the calendar has, as the helper reads it.
        final real = DateTime.utc(y, mo, d);
        if (real.year != y || real.month != mo || real.day != d) return null;
        if (h > 23 || mi > 59) return null;
        return RoutineRuleChoice(
          kind: RoutineRuleKind.once,
          year: y,
          month: mo,
          day: d,
          hour: h,
          minute: mi,
        );
      default:
        return null;
    }
  }

  /// The rule its header writes. A time of day on no day is no rule the
  /// helper takes: [complete] says so.
  String get rule => switch (kind) {
    RoutineRuleKind.manual => routineManualRule,
    RoutineRuleKind.every => 'every $count${unit.name}',
    RoutineRuleKind.daily => 'at $time daily',
    RoutineRuleKind.at when days.length == routineWeekdays.length =>
      'at $time daily',
    RoutineRuleKind.at =>
      'at $time ${routineWeekdays.where(days.contains).join(',')}',
    RoutineRuleKind.month => 'at $time monthly $monthDay',
    RoutineRuleKind.once => 'once $date $time',
    RoutineRuleKind.event => [
      'on',
      for (final event in events) event.word,
      if (apart case final apart?) 'apart $apart',
    ].join(' '),
  };

  /// The date of a rule of one run as the rule writes it: `2026-12-20`.
  String get date =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';

  /// The time of day as the rule writes it and the form shows it: `09:05`.
  String get time =>
      '${hour.toString().padLeft(2, '0')}:'
      '${minute.toString().padLeft(2, '0')}';

  /// Whether some months lack the day chosen: those run on their last.
  bool get shortMonths => monthDay > routineShortMonthDays;

  /// Whether the choice makes a rule the helper takes: an interval of at
  /// least one, a time of day on at least one day.
  bool get complete => switch (kind) {
    RoutineRuleKind.every => count >= 1,
    RoutineRuleKind.at => days.isNotEmpty,
    RoutineRuleKind.event =>
      events.isNotEmpty && events.every((event) => event.moments.isNotEmpty),
    RoutineRuleKind.manual ||
    RoutineRuleKind.daily ||
    RoutineRuleKind.month ||
    RoutineRuleKind.once => true,
  };

  RoutineRuleChoice copyWith({
    RoutineRuleKind? kind,
    int? count,
    RoutineUnit? unit,
    int? hour,
    int? minute,
    Set<String>? days,
    int? monthDay,
    int? year,
    int? month,
    int? day,
    List<RoutineEventChoice>? events,
    String? Function()? apart,
  }) => RoutineRuleChoice(
    kind: kind ?? this.kind,
    count: count ?? this.count,
    unit: unit ?? this.unit,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    days: days ?? this.days,
    monthDay: monthDay ?? this.monthDay,
    year: year ?? this.year,
    month: month ?? this.month,
    day: day ?? this.day,
    events: events ?? this.events,
    apart: apart == null ? this.apart : apart(),
  );
}

/// The limits the form offers, in minutes; none is the default.
const routineLimitChoices = [15, 30, 60, 120, 240, 480, 1440];

/// The models the form offers Claude Code by their aliases, which its CLI
/// takes whatever model each stands for now; codex's are typed.
const routineClaudeModels = ['opus', 'sonnet', 'haiku'];

/// What the settings' fields offer beside their own: the window's logins
/// and the panel that picks a command's file (task 84). None in a form
/// that has neither.
final class RoutineChoices {
  const RoutineChoices({
    this.logins = const [],
    this.chooseFile,
    this.startingAt,
    this.awayReturn = AwayReturn.lower,
    this.deaf = const {},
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

  /// The kinds of events that never come as things stand, and why (task 383).
  final Map<String, RoutineDeafness> deaf;
}
