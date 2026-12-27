import 'package:flutter/widgets.dart';

/// The numbers the helper lives by that the window says in its own words
/// (task 562), each with the key of its setting and the default: a helper from
/// before them sends none, and lives by these.
///
/// The helper's side is `SettingCatalog.saidByWindow`; one fixture holds the
/// two together.
enum HelperNumber {
  handoverMinutes('devices.handover_time', 5),
  lidReleaseCharge('sleep.lid_release_charge', 20),
  moreTimeMinutes('tracker.more_time', 30),
  routineIntervalMinutes('routines.min_interval', 5),
  routineLimitMinutes('routines.run_limit', 120),
  summaryKeptDays('sessions.summary_kept', 3),
  historyDays('history.days', 30),
  samplesHours('history.samples_hours', 24);

  const HelperNumber(this.key, this.byDefault);

  final String key;
  final int byDefault;

  /// The number in force of [said], the snapshot's `helper_values`.
  int of(Map<String, int>? said) => said?[key] ?? byDefault;

  static Map<String, int>? fromJson(Object? json) => switch (json) {
    final Map<String, Object?> values => {
      for (final MapEntry(:key, :value) in values.entries)
        if (value is int) key: value,
    },
    _ => null,
  };
}

/// The numbers over the whole window. With none above, as in a case of one
/// widget, they are the defaults.
class HelperNumbers extends InheritedWidget {
  const HelperNumbers({super.key, required this.said, required super.child});

  final Map<String, int>? said;

  static int of(BuildContext context, HelperNumber number) => number.of(
    context.dependOnInheritedWidgetOfExactType<HelperNumbers>()?.said,
  );

  @override
  bool updateShouldNotify(HelperNumbers old) => HelperNumber.values.any(
    (number) => number.of(said) != number.of(old.said),
  );
}
