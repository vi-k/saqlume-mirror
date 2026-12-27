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

  /// The earlier closed first, the last at the foot: «надо, чтобы наверху были
  /// первые выполненные, внизу - последние» (the owner, 2026-12-27); of one
  /// moment the earlier close, then the lesser number; those that say no
  /// moment before all. The Archive's order turned over.
  static int earliestFirst(TrackerDone a, TrackerDone b) {
    final (x, y) = (a.closed, b.closed);
    if (x != null && y != null) {
      if (!x.isAtSameMomentAs(y)) return x.compareTo(y);
      if ((a._closeOrder, b._closeOrder) case (final p?, final q?)
          when p != q) {
        return p.compareTo(q);
      }
    } else if (x != null) {
      return 1;
    } else if (y != null) {
      return -1;
    }
    final byNumber = a.item.number.compareTo(b.item.number);
    return byNumber != 0 ? byNumber : a.item.folder.compareTo(b.item.folder);
  }
}

/// How long what is done stays at the foot of the tab «In progress»
/// ([trackerDoneLately]): a day, so that yesterday evening's is still there
/// in the morning (task 532). The heading there says it in words
/// (`projectPageDone`).
const trackerDoneKept = Duration(hours: 24);

/// What closed less than [kept] before [now], the earliest first; whenever it
/// did, with none:
/// the tasks done and the epics closed of [list] and [archive]. Not a task
/// dropped, a release or a periodic task; not a task whose epic stands in
/// progress, whose section has it, nor one whose epic is here itself. The
/// list wins over the archive, which may lag behind it: a task taken back
/// goes at once.
///
/// For the top of a session's Conversation (task 567): what [mine] says the
/// session of a holder at the close held, and [shown], the folders of the
/// epics whose sections stand there, in place of all those in progress.
List<TrackerDone> trackerDoneLately(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  DateTime now, {
  Duration? kept = trackerDoneKept,
  bool Function(String holder)? mine,
  Set<String>? shown,
}) {
  bool lately(TrackerDone done) => switch ((kept, done.closed)) {
    (null, _) => true,
    (final kept?, final closed?) => now.difference(closed) < kept,
    (_, null) => false,
  };
  final placing = TrackerPlacing.of(list);
  bool stands(TrackerItem? epic) =>
      epic != null &&
      (shown?.contains(epic.folder) ?? trackerEpicShelf(epic) == null);
  bool held(String? holder) => mine == null || holder != null && mine(holder);
  final listed = {for (final item in list.items) item.number};
  final rows = [
    for (final row in archive)
      if (!row.isRelease && !row.isRoutine && !listed.contains(row.number)) row,
  ];
  final epics = [
    for (final item in list.items)
      if (item.isEpic && item.closed != null && held(item.heldBy))
        TrackerDone.live(item),
    for (final row in rows)
      if (row.isEpic && held(row.heldBy)) TrackerDone.archived(row),
  ].where(lately).toList();
  final here = {for (final epic in epics) epic.item.number};
  return [
    ...epics,
    ...[
      for (final item in list.items)
        if (item.isTask &&
            item.status == TrackerStatus.done &&
            held(item.heldBy) &&
            !here.contains(item.epic) &&
            !stands(placing.epicOf(item)))
          TrackerDone.live(item),
      for (final row in rows)
        if (!row.isEpic &&
            row.status == TrackerStatus.done &&
            held(row.heldBy) &&
            !here.contains(row.epic) &&
            !stands(placing.epicOfArchived(row)))
          TrackerDone.archived(row),
    ].where(lately),
  ]..sort(TrackerDone.earliestFirst);
}

/// When [done], as [trackerDoneLately] said it at [now] with [kept], reads
/// otherwise:
/// the first of it goes, which is the one closed first, or midnight makes
/// today's yesterday's. Null with nothing done.
DateTime? trackerDoneTurns(
  List<TrackerDone> done,
  DateTime now, {
  Duration? kept = trackerDoneKept,
}) {
  if (done.isEmpty) return null;
  final local = now.toLocal();
  var turns = DateTime(local.year, local.month, local.day + 1);
  for (final each in kept == null ? const <TrackerDone>[] : done) {
    final goes = each.closed?.add(kept!);
    if (goes != null && goes.isBefore(turns)) turns = goes;
  }
  return turns;
}
