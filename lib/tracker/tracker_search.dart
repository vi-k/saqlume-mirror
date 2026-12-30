/// How the tracker's rows are searched and ordered, by the helper's rules:
/// those of the archive (`TrackerArchive.search`), which the filters of the
/// tracker's blocks search by too (task 82).
library;

import 'tracker_model.dart';

/// [rows] in the order the helper searches them (`TrackerArchive.search`):
/// the later closed first, by the moment, the greater number first between
/// two closed at one moment; those with no closing moment it reads last,
/// the greater number first.
List<TrackerArchiveRow> trackerArchiveNewestFirst(
  Iterable<TrackerArchiveRow> rows,
) {
  final dated = [
    for (final row in rows)
      (row: row, closed: trackerArchiveMoment(row.closed)),
  ];
  dated.sort((a, b) {
    final (x, y) = (a.closed, b.closed);
    if (x != null && y != null && !x.isAtSameMomentAs(y)) return y.compareTo(x);
    if (x != null && y == null) return -1;
    if (x == null && y != null) return 1;
    return b.row.number.compareTo(a.row.number);
  });
  return [for (final entry in dated) entry.row];
}

/// The moment of an index's stamp as the helper reads it (an
/// `ISO8601DateFormatter` of its own settings): `2026-11-30T14:02:11+05:00`
/// or `…Z`; null for any other.
DateTime? trackerArchiveMoment(String? stamp) {
  if (stamp == null || !_stamp.hasMatch(stamp)) return null;
  return DateTime.tryParse(stamp);
}

final _stamp = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:\d{2})$',
);

/// Where something found stands in a text, by its code units.
typedef TrackerFoundPlace = ({int start, int end});

/// What is typed into a search of the tracker, and what it finds, by the
/// helper's rule (`TrackerSearch`), held to it by one table of cases,
/// `protocol/fixtures/tracker-field-search.json` (task 492).
///
/// Nothing typed finds all. `#12` finds the number, and what has `#12` in a
/// field whose link writes its numbers so (task 638); `12` the number, and
/// what has 12 as a whole number in a field of text; other words find the
/// title or the words of a field that hold them, in any case.
final class TrackerSearch {
  factory TrackerSearch(String query) {
    final text = query.trim();
    final hash = text.startsWith('#');
    final digits = hash ? text.substring(1) : text;
    final number = _number.hasMatch(digits) ? int.tryParse(digits) : null;
    if (number == null) return TrackerSearch._(text.toLowerCase(), null, null);
    final whole = !digits.startsWith(RegExp('[+-]'));
    return TrackerSearch._(
      '',
      number,
      !whole
          ? null
          : hash
          ? RegExp('(?<![\\p{L}\\p{N}])$text(?![\\p{L}\\p{N}])', unicode: true)
          : RegExp('(?<![0-9]|[0-9][.:/-])$text(?![0-9]|[.:/-][0-9])'),
      hash: hash,
    );
  }

  const TrackerSearch._(
    this._needle,
    this._asked,
    this._inText, {
    this._hash = false,
  });

  /// The words typed in small letters; none for a number.
  final String _needle;
  final int? _asked;

  /// The number typed as it stands whole in a text: no digit beside it, nor
  /// one past a single `.`, `:`, `-` or `/`, so that 12 is not in
  /// `2026-12-28`, `12:30` or `1.12`. `#12` stands apart from letters too.
  final RegExp? _inText;

  /// Whether the number was typed as `#12`.
  final bool _hash;

  /// Whether the number typed is looked for in [field]: `12` in any of text,
  /// `#12` where a link writes its numbers so, elsewhere it is a task's.
  bool _looksIn(TrackerTypeFieldDecl field) =>
      field.kind == TrackerFieldKind.text &&
      (!_hash || field.links.any((link) => link.pattern == '#{n}'));

  /// Whether it finds the item of [number] and [title] with [values], the
  /// lines of its header, of the fields [declared]: a value of a field not
  /// declared is not looked at, as nothing shows it.
  bool finds({
    required int number,
    required String title,
    Map<String, String> values = const {},
    List<TrackerTypeFieldDecl> Function()? declared,
  }) {
    if (_asked case final asked?) {
      if (number == asked) return true;
      final inText = _inText;
      if (inText == null || values.isEmpty || declared == null) return false;
      return declared().any(
        (field) =>
            _looksIn(field) &&
            _words(
              field,
              values[field.key],
            ).any((word) => word.contains(inText)),
      );
    }
    if (title.toLowerCase().contains(_needle)) return true;
    if (values.isEmpty || declared == null) return false;
    return declared().any(
      (field) => _words(
        field,
        values[field.key],
      ).any((word) => word.toLowerCase().contains(_needle)),
    );
  }

  /// Whether the number typed is [number] itself.
  bool isNumber(int number) => _asked == number;

  /// Where the words typed stand in [title]: everywhere they do, one after
  /// another. A number typed is not looked for there.
  List<TrackerFoundPlace> inTitle(String title) => _places(title);

  /// Where what is typed stands in [shown], a value of [field] as a row
  /// draws it; [raw], as written, the value being one that does not do. A
  /// day is drawn in other words than it is searched by, and has none.
  List<TrackerFoundPlace> inField(
    TrackerTypeFieldDecl field,
    String shown, {
    bool raw = false,
  }) {
    if (_asked != null) {
      final inText = _inText;
      if (inText == null || !_looksIn(field)) return const [];
      return [
        for (final match in inText.allMatches(shown))
          (start: match.start, end: match.end),
      ];
    }
    if (field.kind == TrackerFieldKind.date && !raw) return const [];
    return _places(shown);
  }

  /// Small letters are as many as the text's: Dart makes one of each.
  List<TrackerFoundPlace> _places(String text) => _needle.isEmpty
      ? const []
      : [
          for (final match in _needle.allMatches(text.toLowerCase()))
            (start: match.start, end: match.end),
        ];

  /// The words of [value] of [field]: as written, and what the window shows
  /// in its place, the numbers of its addresses (task 638) and the names of
  /// the options it chose.
  static Iterable<String> _words(TrackerTypeFieldDecl field, String? value) {
    if (value == null) return const [];
    return [
      value,
      if (field.links.isNotEmpty) trackerFieldNumbered(field, value),
      if (trackerFieldReading(field, value) case TrackerFieldChosen(
        :final keys,
      ))
        for (final key in keys) ?field.option(key)?.name,
    ];
  }
}

/// A whole number as Swift's `Int(String)` reads one: a sign, then digits.
final _number = RegExp(r'^[+-]?[0-9]+$');
