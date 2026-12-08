/// How the tracker's rows are searched and ordered, by the helper's rules:
/// the archive's search (`TrackerArchive.search`), which the tracker
/// block's filter searches by too (task 82).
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

/// The rows of [newestFirst] that [query] finds, in their order, by the
/// helper's rule (`TrackerArchive.search`): nothing typed finds them all; a
/// number, `12` or `#12`, finds its row; other words find the titles that
/// hold them, whatever the letters' case.
List<TrackerArchiveRow> trackerArchiveFound(
  List<TrackerArchiveRow> newestFirst,
  String query,
) => trackerFound(
  newestFirst,
  query,
  numberOf: (row) => row.number,
  titleOf: (row) => row.title,
);

/// The [rows] that [query] finds, in their order, by the rule of
/// [trackerArchiveFound]; the helper searches the deferred tasks by it too
/// (task 76).
List<T> trackerFound<T>(
  List<T> rows,
  String query, {
  required int Function(T row) numberOf,
  required String Function(T row) titleOf,
}) {
  final text = query.trim();
  if (text.isEmpty) return rows;
  final digits = text.startsWith('#') ? text.substring(1) : text;
  final number = _number.hasMatch(digits) ? int.tryParse(digits) : null;
  if (number != null) {
    return [
      for (final row in rows)
        if (numberOf(row) == number) row,
    ];
  }
  final needle = text.toLowerCase();
  return [
    for (final row in rows)
      if (titleOf(row).toLowerCase().contains(needle)) row,
  ];
}

/// A whole number as Swift's `Int(String)` reads one: a sign, then digits.
final _number = RegExp(r'^[+-]?[0-9]+$');
