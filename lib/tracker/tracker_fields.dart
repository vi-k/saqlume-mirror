/// The fields of a task's type (task 425): a type's file declares them, a
/// task's header keeps their values as `field.<key>: <value>` lines, and
/// the window reads each value as the helper's `TrackerTypeField.reading`
/// does, to show it in a row, a card and a tab and to order and filter a
/// block by a day. The design is
/// `docs/records/2026-12-22-type-fields-design.md`.
library;

// Characters as Swift counts them. The package comes with Flutter and is
// reached through the widgets library, which exports it whole.
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:intl/intl.dart';

import 'tracker_model.dart';

/// The kind of a field: a day, one of a list, several of a list or a line
/// of text.
enum TrackerFieldKind {
  date,
  choice,
  choices,
  text;

  /// The kind the summary names; none for a word this build does not know.
  static TrackerFieldKind? fromWire(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// An option of a `choice` or `choices` field: the [key] a header keeps,
/// the [name] the window shows.
typedef TrackerFieldOption = ({String key, String name});

/// The most characters a value of text holds, the helper's
/// `TrackerTypeField.longestText`.
const trackerFieldLongestText = 200;

/// A field a type declares, as the helper's summary says it: its [key],
/// its [name] as its file writes it, its [kind], the [options] of a choice
/// in their order, whether its value shows in a task's row ([row]) and
/// whether only the owner edits it ([owner]), and its [hint], the text
/// under its heading.
final class TrackerTypeFieldDecl {
  const TrackerTypeFieldDecl({
    required this.key,
    required this.name,
    required this.kind,
    this.options = const [],
    this.row = false,
    this.owner = false,
    this.hint = '',
  });

  /// None for a key of no key's shape, or a kind this build does not know.
  static TrackerTypeFieldDecl? fromJson(Map<String, Object?> json) {
    final key = json['key'];
    final kind = TrackerFieldKind.fromWire(json['kind']);
    if (key is! String || !_keyShape.hasMatch(key) || kind == null) {
      return null;
    }
    return TrackerTypeFieldDecl(
      key: key,
      name: switch (json['name']) {
        final String name when name.isNotEmpty => name,
        _ => key,
      },
      kind: kind,
      options: List.unmodifiable(<TrackerFieldOption>[
        for (final option in (json['options'] as List<Object?>? ?? const []))
          if (option case {'key': final String key}
              when _keyShape.hasMatch(key))
            (
              key: key,
              name: switch (option['name']) {
                final String name when name.isNotEmpty => name,
                _ => key,
              },
            ),
      ]),
      row: json['row'] == true,
      owner: json['owner'] == true,
      hint: json['hint'] as String? ?? '',
    );
  }

  final String key;
  final String name;
  final TrackerFieldKind kind;
  final List<TrackerFieldOption> options;
  final bool row;
  final bool owner;
  final String hint;

  /// The option of [word], whatever its case, as the helper finds it.
  TrackerFieldOption? option(String word) {
    final key = word.toLowerCase();
    for (final option in options) {
      if (option.key == key) return option;
    }
    return null;
  }
}

/// The shape of a field's and an option's key, the helper's.
final _keyShape = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');

/// The values a task's header or an archive's row has, by the key of their
/// field, as the list carries them: each a string as written, none that is
/// not.
Map<String, String> trackerFieldValues(Object? json) => switch (json) {
  final Map<String, Object?> values => Map.unmodifiable({
    for (final MapEntry(:key, :value) in values.entries)
      if (value is String) key: value,
  }),
  _ => const {},
};

/// A value of a field as the window reads it, as the helper's
/// `TrackerFieldReading` does: a [TrackerFieldDay], the keys chosen
/// ([TrackerFieldChosen]), a line of text ([TrackerFieldText]), or a value
/// that does not do for its field ([TrackerFieldBad]).
sealed class TrackerFieldReading {
  const TrackerFieldReading();
}

/// A day of the calendar, with no time and no zone: one day in any zone.
final class TrackerFieldDay extends TrackerFieldReading
    implements Comparable<TrackerFieldDay> {
  const TrackerFieldDay(this.year, this.month, this.day);

  /// The day the machine's clock says [moment] is on, in its zone.
  factory TrackerFieldDay.on(DateTime moment) =>
      TrackerFieldDay(moment.year, moment.month, moment.day);

  final int year;
  final int month;
  final int day;

  /// The number of the day counted from 1970-01-01, by the calendar alone.
  int get ordinal => _daysFromCivil(year, month, day);

  @override
  int compareTo(TrackerFieldDay other) => ordinal.compareTo(other.ordinal);

  @override
  bool operator ==(Object other) =>
      other is TrackerFieldDay &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => 'TrackerFieldDay($year-$month-$day)';
}

/// The options chosen, by key, in the order the field declares them: one
/// for a `choice`.
final class TrackerFieldChosen extends TrackerFieldReading {
  const TrackerFieldChosen(this.keys);

  final List<String> keys;

  @override
  bool operator ==(Object other) =>
      other is TrackerFieldChosen && _sameKeys(other.keys, keys);

  @override
  int get hashCode => Object.hashAll(keys);

  @override
  String toString() => 'TrackerFieldChosen($keys)';
}

bool _sameKeys(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

/// A line of text.
final class TrackerFieldText extends TrackerFieldReading {
  const TrackerFieldText(this.text);

  final String text;

  @override
  bool operator ==(Object other) =>
      other is TrackerFieldText && other.text == text;

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => 'TrackerFieldText($text)';
}

/// A value that does not do for its field, [raw] as written, and why
/// ([problem]): the code of the helper's `TrackerFieldProblem`,
/// `not_a_date`, `not_an_option`, `repeated`, `too_long` or `not_one_line`.
final class TrackerFieldBad extends TrackerFieldReading {
  const TrackerFieldBad(this.raw, this.problem);

  final String raw;
  final String problem;

  @override
  bool operator ==(Object other) =>
      other is TrackerFieldBad && other.raw == raw && other.problem == problem;

  @override
  int get hashCode => Object.hash(raw, problem);

  @override
  String toString() => 'TrackerFieldBad($raw, $problem)';
}

/// [raw], a value of [decl] as a header writes it, as the helper's
/// `TrackerTypeField.reading` reads it; none for an empty one.
TrackerFieldReading? trackerFieldReading(
  TrackerTypeFieldDecl decl,
  String raw,
) {
  if (_trimSpaces(raw).isEmpty) return null;
  switch (decl.kind) {
    case TrackerFieldKind.date:
      final day = _day(_trimSpaces(raw));
      return day ?? TrackerFieldBad(raw, 'not_a_date');
    case TrackerFieldKind.choice:
      final option = decl.option(_trimSpaces(raw));
      if (option == null) return TrackerFieldBad(raw, 'not_an_option');
      return TrackerFieldChosen([option.key]);
    case TrackerFieldKind.choices:
      final chosen = <String>{};
      for (final word in raw.split(',')) {
        final option = decl.option(_trimSpaces(word));
        if (option == null) return TrackerFieldBad(raw, 'not_an_option');
        if (!chosen.add(option.key)) return TrackerFieldBad(raw, 'repeated');
      }
      return TrackerFieldChosen([
        for (final option in decl.options)
          if (chosen.contains(option.key)) option.key,
      ]);
    case TrackerFieldKind.text:
      if (raw.runes.any(_breaksTheLine)) {
        return TrackerFieldBad(raw, 'not_one_line');
      }
      final line = _trimSpaces(raw);
      return line.characters.length <= trackerFieldLongestText
          ? TrackerFieldText(line)
          : TrackerFieldBad(raw, 'too_long');
  }
}

/// [reading], a value of [decl], in words: a day its weekday in [locale]
/// and its date, «ср 23.12», with its year when not [today]'s, «ср
/// 23.12.2027»; the names of the options chosen, a comma between; the
/// text; a value that does not do as written.
String trackerFieldShown(
  TrackerTypeFieldDecl decl,
  TrackerFieldReading reading, {
  required String locale,
  required DateTime today,
}) => switch (reading) {
  TrackerFieldDay(:final year, :final month, :final day) => [
    DateFormat.E(locale).format(DateTime(year, month, day)),
    ' ${_two(day)}.${_two(month)}',
    if (year != today.year) '.$year',
  ].join(),
  TrackerFieldChosen(:final keys) => [
    for (final key in keys)
      decl.options.where((option) => option.key == key).firstOrNull?.name ??
          key,
  ].join(', '),
  TrackerFieldText(:final text) => text,
  TrackerFieldBad(:final raw) => raw,
};

String _two(int number) => '$number'.padLeft(2, '0');

/// The fields a task of [type] has a value of among [values], in the order
/// its type declares them ([TrackerWorkflowRef.fieldsOf]), each with its
/// value read; [rowOnly], only those marked to show in its row. A value of
/// a field the type does not declare is not among them.
List<({TrackerTypeFieldDecl field, TrackerFieldReading reading})>
trackerFieldsWithValues(
  TrackerWorkflowRef? workflow,
  TrackerTypeKey? type,
  Map<String, String> values, {
  bool rowOnly = false,
}) {
  if (workflow == null || values.isEmpty) return const [];
  return [
    for (final field in workflow.fieldsOf(type))
      if (!rowOnly || field.row)
        if (values[field.key] case final raw?)
          if (trackerFieldReading(field, raw) case final reading?)
            (field: field, reading: reading),
  ];
}

/// Where a day stands from today, for the funnel's groups of a date field:
/// [before] today, [today], in the [week] of the next seven days (from
/// tomorrow to today and seven), [later], or [none] for no day.
enum TrackerDatePeriod {
  before,
  today,
  week,
  later,
  none;

  /// The period the layout names; none for a word this build does not
  /// know.
  static TrackerDatePeriod? fromWire(Object? name) {
    for (final period in values) {
      if (period.name == name) return period;
    }
    return null;
  }
}

/// The period of [reading] from [today], the machine's moment: the day it
/// is on in its zone, compared by the calendar. No day, a value that does
/// not do or one of another kind is [TrackerDatePeriod.none].
TrackerDatePeriod trackerDatePeriod(
  TrackerFieldReading? reading,
  DateTime today,
) {
  if (reading is! TrackerFieldDay) return TrackerDatePeriod.none;
  final days = reading.ordinal - TrackerFieldDay.on(today).ordinal;
  return switch (days) {
    < 0 => TrackerDatePeriod.before,
    0 => TrackerDatePeriod.today,
    <= 7 => TrackerDatePeriod.week,
    _ => TrackerDatePeriod.later,
  };
}

/// The date fields of a project's types, by key, as the order and the
/// funnel of a block take them: a key is one field across the types that
/// declare it a date.
final class TrackerDateFields {
  const TrackerDateFields._(this._workflow);

  /// The date fields of [workflow]'s types; none till the list is read, or
  /// from a helper of before the fields.
  factory TrackerDateFields.of(TrackerWorkflowRef? workflow) =>
      TrackerDateFields._(workflow);

  /// No date fields at all.
  static const none = TrackerDateFields._(null);

  final TrackerWorkflowRef? _workflow;

  /// The date fields of the [types] of a block's tasks, a task of none by
  /// the type it goes by ([TrackerWorkflowRef.typeOfTask]): a key once,
  /// named as the first type in the project's order that declares it a
  /// date names it, in that order.
  List<({String key, String name})> inBlock(Iterable<TrackerTypeKey?> types) {
    final workflow = _workflow;
    final all = workflow?.types;
    if (workflow == null || all == null) return const [];
    final present = {for (final type in types) ?workflow.typeOfTask(type)};
    final named = <String, String>{};
    for (final type in all) {
      if (!present.contains(type.key)) continue;
      for (final field in type.fields) {
        if (field.kind == TrackerFieldKind.date) {
          named.putIfAbsent(field.key, () => field.name);
        }
      }
    }
    return [
      for (final MapEntry(:key, :value) in named.entries)
        (key: key, name: value),
    ];
  }

  /// The name of the date field [key], as [inBlock] names it, whichever
  /// types the block has now; none when no type of the project declares it.
  String? nameOf(String key) {
    for (final type in _workflow?.types ?? const []) {
      for (final field in type.fields) {
        if (field.key == key && field.kind == TrackerFieldKind.date) {
          return field.name;
        }
      }
    }
    return null;
  }

  /// The day of [item]'s field [key]; none for an epic, a release or a
  /// routine, for a type that declares no date of the key, and for no
  /// value or one that does not do.
  TrackerFieldDay? dayOf(TrackerItem item, String key) =>
      item.isEpic || item.isRelease || item.isRoutine
      ? null
      : _day(item.type, item.fields, key);

  /// The day of archived [row]'s field [key], as [dayOf].
  TrackerFieldDay? dayOfArchived(TrackerArchiveRow row, String key) =>
      row.isEpic || row.isRelease || row.isRoutine
      ? null
      : _day(row.type, row.fields, key);

  TrackerFieldDay? _day(
    TrackerTypeKey? type,
    Map<String, String> values,
    String key,
  ) {
    final raw = values[key];
    final workflow = _workflow;
    if (raw == null || workflow == null) return null;
    for (final field in workflow.fieldsOf(type)) {
      if (field.key != key) continue;
      if (field.kind != TrackerFieldKind.date) return null;
      return switch (trackerFieldReading(field, raw)) {
        final TrackerFieldDay day => day,
        _ => null,
      };
    }
    return null;
  }
}

/// The day `YYYY-MM-DD` of [text] names, a day of the Gregorian calendar;
/// none for one of another shape or no such day (`2026-02-30`), as the
/// helper's `TrackerTypeField.isDay`.
TrackerFieldDay? _day(String text) {
  final units = text.codeUnits;
  if (units.length != 10 || units[4] != 0x2d || units[7] != 0x2d) return null;
  int? number(int from, int to) {
    var value = 0;
    for (var index = from; index < to; index++) {
      final digit = units[index] - 0x30;
      if (digit < 0 || digit > 9) return null;
      value = value * 10 + digit;
    }
    return value;
  }

  final year = number(0, 4);
  final month = number(5, 7);
  final day = number(8, 10);
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12) return null;
  final leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
  final days = const [
    31,
    28,
    31,
    30,
    31,
    30,
    31,
    31,
    30,
    31,
    30,
    31,
  ][month - 1];
  final most = month == 2 && leap ? 29 : days;
  return day >= 1 && day <= most ? TrackerFieldDay(year, month, day) : null;
}

/// The days from 1970-01-01 to [day] of [month] of [year], by the
/// proleptic Gregorian calendar (Howard Hinnant's `days_from_civil`).
int _daysFromCivil(int year, int month, int day) {
  final y = month <= 2 ? year - 1 : year;
  final era = (y >= 0 ? y : y - 399) ~/ 400;
  final yearOfEra = y - era * 400;
  final dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) ~/ 5 + day - 1;
  final dayOfEra =
      yearOfEra * 365 + yearOfEra ~/ 4 - yearOfEra ~/ 100 + dayOfYear;
  return era * 146097 + dayOfEra - 719468;
}

/// [text] without the spaces and tabs at its ends, as Swift's
/// `trimmingCharacters(in: .whitespaces)`: a line's ends, not its breaks.
String _trimSpaces(String text) {
  final runes = text.runes.toList();
  var from = 0;
  var to = runes.length;
  while (from < to && _isSpace(runes[from])) {
    from++;
  }
  while (to > from && _isSpace(runes[to - 1])) {
    to--;
  }
  return String.fromCharCodes(runes, from, to);
}

/// A space of Unicode's `Zs`, or a tab.
bool _isSpace(int rune) =>
    rune == 0x20 ||
    rune == 0x09 ||
    rune == 0xa0 ||
    rune == 0x1680 ||
    (rune >= 0x2000 && rune <= 0x200a) ||
    rune == 0x202f ||
    rune == 0x205f ||
    rune == 0x3000;

/// A control character, or a line or paragraph separator: none stands in
/// a line of text, as the helper's `breaksTheLine`.
bool _breaksTheLine(int rune) =>
    rune < 0x20 ||
    (rune >= 0x7f && rune <= 0x9f) ||
    rune == 0x2028 ||
    rune == 0x2029;
