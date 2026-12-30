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

/// How a number of a `text` field's value opens (task 492): `{n}` of
/// [pattern] is its digits, the rest its letters as they stand, and they
/// take the place of each `{n}` of [address], a page of the web.
typedef TrackerFieldLink = ({String pattern, String address});

/// The most characters a value of text holds, the helper's
/// `TrackerTypeField.longestText`.
const trackerFieldLongestText = 200;

/// A field a type declares, as the helper's summary says it: its [key],
/// its [name] as its file writes it, its [kind], the [options] of a choice
/// in their order, the [links] of a text's numbers, whether its value shows
/// on a task's tab and in its row ([important]) and whether only the owner
/// edits it ([owner]), and its [hint], the text under its heading.
final class TrackerTypeFieldDecl {
  const TrackerTypeFieldDecl({
    required this.key,
    required this.name,
    required this.kind,
    this.options = const [],
    this.links = const [],
    this.important = false,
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
      links: List.unmodifiable(<TrackerFieldLink>[
        for (final link in (json['links'] as List<Object?>? ?? const []))
          if (link
              case {
                'pattern': final String pattern,
                'address': final String address,
              }
              when pattern.split(_linkNumber).length == 2)
            (pattern: pattern, address: address),
      ]),
      important: json['important'] == true,
      owner: json['owner'] == true,
      hint: json['hint'] as String? ?? '',
    );
  }

  final String key;
  final String name;
  final TrackerFieldKind kind;
  final List<TrackerFieldOption> options;

  /// Of a `text` field alone; none from a helper of before task 492.
  final List<TrackerFieldLink> links;
  final bool important;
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

/// What stands for a number's digits in a [TrackerFieldLink].
const _linkNumber = '{n}';

/// The parts of [text], a value of [decl], that open a page of the web, in
/// their order, each from [start] to [end] of it and its [address]: the
/// numbers [TrackerTypeFieldDecl.links] name, and whole addresses,
/// `https://…`, which need no word of the type's. A part stands apart: at
/// the text's start or after a space, a comma or an opening bracket, and up
/// to its end, a space or a mark, so that `api!3362` is no `!3362`; of two
/// that begin at one place the longer. An address runs up to a space, or to
/// a comma or a `;` another part begins right after, as in
/// `https://…/2409,api!3362`. Only text has any.
List<({int start, int end, Uri address})> trackerFieldLinks(
  TrackerTypeFieldDecl decl,
  String text,
) {
  if (decl.kind != TrackerFieldKind.text) return const [];
  final found = <({int start, int end, Uri address})>[];
  var at = 0;
  while (at < text.length) {
    if (at > 0 && !_beforeLink.hasMatch(text[at - 1])) {
      at++;
      continue;
    }
    if (_linkAt(decl, text, at) case (:final end, :final address)?) {
      found.add((start: at, end: end, address: address));
      at = end;
    } else {
      at++;
    }
  }
  return found;
}

/// [text], a value of [decl], with each address one of its links makes said
/// by that link's pattern (task 638): `https://…/merge_requests/2522` is
/// `!2522`. A longer address, as of a comment there, and one whose number
/// would open another page stay whole. The helper's
/// `TrackerTypeField.numbered`.
String trackerFieldNumbered(TrackerTypeFieldDecl decl, String text) {
  if (decl.links.isEmpty || !text.contains('://')) return text;
  final shown = StringBuffer();
  var from = 0;
  for (final (:start, :end, :address) in trackerFieldLinks(decl, text)) {
    final number = _numberOf(decl, text.substring(start, end), address);
    if (number == null) continue;
    shown
      ..write(text.substring(from, start))
      ..write(number);
    from = end;
  }
  shown.write(text.substring(from));
  return '$shown';
}

/// The number that opens [page], the whole address [written], by the first
/// link of [decl] that makes it; none when no link does.
String? _numberOf(TrackerTypeFieldDecl decl, String written, Uri page) {
  for (final (:pattern, :address) in decl.links) {
    final before = address.indexOf(_linkNumber);
    if (before < 0 || !written.startsWith(address.substring(0, before))) {
      continue;
    }
    final digits = _digits.matchAsPrefix(written, before)?[0];
    if (digits == null || address.replaceAll(_linkNumber, digits) != written) {
      continue;
    }
    final number = pattern.replaceAll(_linkNumber, digits);
    if (_linkAt(decl, number, 0) case (:final end, address: final opened)?
        when end == number.length && opened == page) {
      return number;
    }
  }
  return null;
}

/// The longest part of [text] that begins at [at] and opens a page, as
/// [trackerFieldLinks] says.
({int end, Uri address})? _linkAt(
  TrackerTypeFieldDecl decl,
  String text,
  int at,
) {
  ({int end, Uri address})? best;
  void offer(int end, String address) {
    if (end <= (best?.end ?? at)) return;
    if (_webPage(address) case final page?) best = (end: end, address: page);
  }

  if (_wholeAddress.matchAsPrefix(text, at) case final match?) {
    var end = match.end;
    for (final mark in _betweenLinks.allMatches(match[0]!)) {
      final next = at + mark.end;
      if (_wholeAddress.matchAsPrefix(text, next) != null ||
          _numberAt(decl, text, next).isNotEmpty) {
        end = at + mark.start;
        break;
      }
    }
    final address = _withoutMarks(text.substring(at, end));
    offer(at + address.length, address);
  }
  for (final (:end, :address) in _numberAt(decl, text, at)) {
    offer(end, address);
  }
  return best;
}

/// The numbers [decl] names that begin at [at] of [text], each to its end.
List<({int end, String address})> _numberAt(
  TrackerTypeFieldDecl decl,
  String text,
  int at,
) {
  final found = <({int end, String address})>[];
  for (final (:pattern, :address) in decl.links) {
    final number = pattern.indexOf(_linkNumber);
    final before = pattern.substring(0, number);
    final after = pattern.substring(number + _linkNumber.length);
    if (!text.startsWith(before, at)) continue;
    final digits = _digits.matchAsPrefix(text, at + before.length)?[0];
    if (digits == null) continue;
    final rest = at + before.length + digits.length;
    if (!text.startsWith(after, rest)) continue;
    final end = rest + after.length;
    if (end < text.length && !_afterLink.hasMatch(text[end])) continue;
    found.add((end: end, address: address.replaceAll(_linkNumber, digits)));
  }
  return found;
}

final _digits = RegExp('[0-9]+');
final _beforeLink = RegExp(r"""[\s,;(\[{<«„“"']""");
final _afterLink = RegExp(r"""[\s,;.:!?)\]}>»“”"']""");
final _wholeAddress = RegExp(r'https?://\S+', caseSensitive: false);

/// What may stand between two parts with no space.
final _betweenLinks = RegExp('[,;]');

/// [address] without the marks after it that are the text's, not its own:
/// a sentence's, and a closing bracket with none to pair it inside, as a
/// link of the Conversation ends (`https://…/Foo_(bar)` keeps its own).
String _withoutMarks(String address) {
  var end = address.length;
  while (end > 0) {
    final last = address[end - 1];
    final pair = _brackets[last];
    if (pair != null) {
      final kept = address.substring(0, end);
      if (last.allMatches(kept).length <= pair.allMatches(kept).length) break;
    } else if (!_marks.contains(last)) {
      break;
    }
    end--;
  }
  return address.substring(0, end);
}

const _marks = ',;.:!?>»“”"\'';
const _brackets = {')': '(', ']': '[', '}': '{'};

/// [address] as a page of the web, `http` or `https` with a host; none for
/// any other: a file of the project's says it, and a press opens it.
Uri? _webPage(String address) {
  final page = Uri.tryParse(address);
  if (page == null || page.host.isEmpty) return null;
  return page.isScheme('http') || page.isScheme('https') ? page : null;
}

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
/// text, its addresses as numbers ([trackerFieldNumbered]); a value that
/// does not do as written.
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
  TrackerFieldText(:final text) => trackerFieldNumbered(decl, text),
  TrackerFieldBad(:final raw) => raw,
};

/// The words of a field's value as a line says them, and the [field], by
/// which its numbers open pages ([trackerFieldLinks]); none for a value that
/// does not do for its field, which opens nothing.
typedef TrackerFieldWords = ({TrackerTypeFieldDecl? field, String text});

String _two(int number) => '$number'.padLeft(2, '0');

/// The fields a task of [type] has a value of among [values], in the order
/// its type declares them ([TrackerWorkflowRef.fieldsOf]), or, with [epic],
/// an epic ([TrackerWorkflowRef.epicFields]), each with its value read;
/// [importantOnly], only the important ones, which its tab and its row show.
/// A value of a field that is not declared is not among them.
List<({TrackerTypeFieldDecl field, TrackerFieldReading reading})>
trackerFieldsWithValues(
  TrackerWorkflowRef? workflow,
  TrackerTypeKey? type,
  Map<String, String> values, {
  bool importantOnly = false,
  bool epic = false,
}) {
  if (workflow == null || values.isEmpty) return const [];
  return [
    for (final field in epic ? workflow.epicFields : workflow.fieldsOf(type))
      if (!importantOnly || field.important)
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
