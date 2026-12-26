import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_search.dart' show trackerArchiveMoment;

/// A task done or an epic closed, as the tab «In progress» of a project's
/// page stands it (task 532): still in the list, or a row of the archive.
final class TrackerDone {
  TrackerDone.live(this.item)
    : row = null,
      closed = trackerArchiveMoment(item.closed),
      _closeOrder = item.closeOrder;

  TrackerDone.archived(TrackerArchiveRow this.row)
    : item = row.toItem(),
      closed = trackerArchiveMoment(row.closed),
      _closeOrder = row.closeOrder;

  final TrackerItem item;

  /// The row of the archive; null for an item the list still has.
  final TrackerArchiveRow? row;

  /// When it closed; null for a stamp that says no moment.
  final DateTime? closed;

  final int? _closeOrder;

  /// The later closed first; of one moment the later close, then the greater
  /// number; those that say no moment last. The order of the Archive.
  static int latestFirst(TrackerDone a, TrackerDone b) {
    final (x, y) = (a.closed, b.closed);
    if (x != null && y != null) {
      if (!x.isAtSameMomentAs(y)) return y.compareTo(x);
      if ((a._closeOrder, b._closeOrder) case (final p?, final q?)
          when p != q) {
        return q.compareTo(p);
      }
    } else if (x != null) {
      return -1;
    } else if (y != null) {
      return 1;
    }
    final byNumber = b.item.number.compareTo(a.item.number);
    return byNumber != 0 ? byNumber : a.item.folder.compareTo(b.item.folder);
  }
}

/// How long what is done stays at the foot of the tab «In progress»
/// ([trackerDoneLately]): a day, so that yesterday evening's is still there
/// in the morning (task 532). The heading there says it in words
/// (`projectPageDone`).
const trackerDoneKept = Duration(hours: 24);

/// What closed less than [trackerDoneKept] before [now], the latest first:
/// the tasks done and the epics closed of [list] and [archive]. Not a task
/// dropped, a release or a periodic task; not a task whose epic stands in
/// progress, whose section has it, nor one whose epic is here itself. The
/// list wins over the archive, which may lag behind it: a task taken back
/// goes at once.
List<TrackerDone> trackerDoneLately(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  DateTime now,
) {
  bool lately(TrackerDone done) => switch (done.closed) {
    final closed? => now.difference(closed) < trackerDoneKept,
    null => false,
  };
  final placing = TrackerPlacing.of(list);
  bool stands(TrackerItem? epic) =>
      epic != null && trackerEpicShelf(epic) == null;
  final listed = {for (final item in list.items) item.number};
  final rows = [
    for (final row in archive)
      if (!row.isRelease && !row.isRoutine && !listed.contains(row.number)) row,
  ];
  final epics = [
    for (final item in list.items)
      if (item.isEpic && item.closed != null) TrackerDone.live(item),
    for (final row in rows)
      if (row.isEpic) TrackerDone.archived(row),
  ].where(lately).toList();
  final here = {for (final epic in epics) epic.item.number};
  return [
    ...epics,
    ...[
      for (final item in list.items)
        if (item.isTask &&
            item.status == TrackerStatus.done &&
            !here.contains(item.epic) &&
            !stands(placing.epicOf(item)))
          TrackerDone.live(item),
      for (final row in rows)
        if (!row.isEpic &&
            row.status == TrackerStatus.done &&
            !here.contains(row.epic) &&
            !stands(placing.epicOfArchived(row)))
          TrackerDone.archived(row),
    ].where(lately),
  ]..sort(TrackerDone.latestFirst);
}

/// When [done], as [trackerDoneLately] said it at [now], reads otherwise:
/// the first of it goes, which is the one closed first, or midnight makes
/// today's yesterday's. Null with nothing done.
DateTime? trackerDoneTurns(List<TrackerDone> done, DateTime now) {
  if (done.isEmpty) return null;
  final local = now.toLocal();
  var turns = DateTime(local.year, local.month, local.day + 1);
  for (final each in done) {
    final goes = each.closed?.add(trackerDoneKept);
    if (goes != null && goes.isBefore(turns)) turns = goes;
  }
  return turns;
}
