import 'package:clock/clock.dart';

import 'tracker_filter.dart';
import 'tracker_model.dart';
import 'tracker_search.dart' show trackerArchiveMoment;
import 'tracker_stage_actions.dart' show trackerAcceptedLast;

/// One row of a block of the tracker (tasks 82 and 125): what [trackerRowEntries] lists,
/// in the order the rows stand.
sealed class TrackerRowEntry {
  const TrackerRowEntry();
}

/// A live task in no epic.
final class TrackerLooseTaskEntry extends TrackerRowEntry {
  const TrackerLooseTaskEntry(this.item);

  final TrackerItem item;
}

/// A live epic's heading; [folded], its tasks are not listed.
final class TrackerEpicEntry extends TrackerRowEntry {
  const TrackerEpicEntry(this.epic, {required this.folded, this.alone = false});

  final TrackerItem epic;
  final bool folded;

  /// Whether the heading stands alone, a row of no section that folds
  /// nothing: in the Archive by number, where its tasks stand apart from
  /// it (task 136).
  final bool alone;
}

/// A live task of the live [epic].
final class TrackerEpicTaskEntry extends TrackerRowEntry {
  const TrackerEpicTaskEntry(this.item, this.epic, {this.under});

  final TrackerItem item;
  final TrackerItem epic;

  /// The group whose row ([TrackerGroupFoldEntry]) stands over the task;
  /// none under a folded epic and in the Archive, which have no such rows.
  final TrackerEpicGroup? under;
}

/// An archived epic's heading, its archived tasks after it.
final class TrackerArchivedEpicEntry extends TrackerRowEntry {
  const TrackerArchivedEpicEntry(this.row, {this.alone = false});

  final TrackerArchiveRow row;

  /// Whether the heading stands alone, a row of no section, its tasks
  /// apart from it: in the Archive by number (task 136).
  final bool alone;
}

/// An archived task, in the section of its epic ([TrackerArchiveRow.epic]),
/// live or archived, or among the tasks in no epic.
final class TrackerArchivedTaskEntry extends TrackerRowEntry {
  const TrackerArchivedTaskEntry(this.row, {this.inEpic = false, this.under});

  final TrackerArchiveRow row;

  /// Whether it stands in its epic's section, not among the tasks in no
  /// epic: the sections stand among those by number (task 125).
  final bool inEpic;

  /// As [TrackerEpicTaskEntry.under].
  final TrackerEpicGroup? under;
}

/// The row in a live [epic]'s section that folds the tasks of its [group]
/// (tasks 168, 245 and 525): «In progress · [count]», «Pending · [count]» or
/// «Done · [count]» over them, the tasks after it only while [open]. Each is
/// folded unless the owner unfolded it: «внутри эпика по умолчанию все
/// разделы сделай свернутыми» (the owner, task 525).
final class TrackerGroupFoldEntry extends TrackerRowEntry {
  const TrackerGroupFoldEntry(
    this.epic,
    this.group, {
    required this.count,
    required this.open,
    this.found = false,
  });

  final TrackerItem epic;
  final TrackerEpicGroup group;

  /// How many tasks the row folds.
  final int count;
  final bool open;

  /// Whether its tasks are shown because the block looks for them
  /// ([TrackerFilter.finds], «waiting for me»), folded or not: the row folds
  /// nothing then, and the fold the window keeps stays as it was.
  final bool found;
}

/// What a block of the tracker folds (tasks 168 and 245): the live
/// [epics] folded to their heading, and in each epic's section its groups
/// ([TrackerEpicGroup]) unless [workingShown], [pendingShown] or
/// [closedShown] holds the epic's number.
final class TrackerEpicFolds {
  const TrackerEpicFolds({
    this.epics = const {},
    this.closedShown = const {},
    this.workingShown = const {},
    this.pendingShown = const {},
  }) : _none = false;

  /// Nothing folded, the groups neither.
  const TrackerEpicFolds.none()
    : epics = const {},
      closedShown = const {},
      workingShown = const {},
      pendingShown = const {},
      _none = true;

  final Set<int> epics;
  final Set<int> closedShown;
  final Set<int> workingShown;
  final Set<int> pendingShown;
  final bool _none;

  /// Whether [group] of the epic [epic]'s section is folded.
  bool folded(TrackerEpicGroup group, int epic) =>
      !_none &&
      switch (group) {
        TrackerEpicGroup.working => !workingShown.contains(epic),
        TrackerEpicGroup.pending => !pendingShown.contains(epic),
        TrackerEpicGroup.closed => !closedShown.contains(epic),
      };
}

/// The group of [task] in its epic's section ([TrackerEpicGroup]). One not
/// begun that waits for the owner, for their answer ([trackerAsksOwner]) or
/// for them to go on with it ([trackerMayGoOn]), stands with those under
/// way, as the block In progress holds them all.
TrackerEpicGroup trackerEpicGroupOf(TrackerItem task) => trackerTaskClosed(task)
    ? TrackerEpicGroup.closed
    : trackerUnderWay(task) || trackerAsksOwner(task) || trackerMayGoOn(task)
    ? TrackerEpicGroup.working
    : TrackerEpicGroup.pending;

/// The rows under a live [epic]'s heading in a block other than the
/// archive (task 245), one layout for the Backlog and In progress: its
/// tasks [items] and [archived] by group ([TrackerEpicGroup]), under way,
/// pending, closed, in a group by number, those put off after the others;
/// over each group not empty the row that folds it
/// ([TrackerGroupFoldEntry]), under it its tasks while it is shown. A folded
/// group, and the epic folded in [folds], keep the tasks of [here] alone,
/// the ones whose tab is on screen: «можно показывать не все задачи
/// свёрнутого списка, а только этот открытый» (the owner); a folded epic has
/// no rows of the groups. [found], the tasks are those the block looks for,
/// and no group folds them away; the epic folded does. Each group stands by [byDay]
/// when given (task 425), else by number.
List<TrackerRowEntry> _epicInside({
  required TrackerItem epic,
  required List<TrackerItem> items,
  required List<TrackerArchiveRow> archived,
  required TrackerEpicFolds folds,
  required Set<int> here,
  required bool found,
  required _ByDay? byDay,
}) {
  bool open(TrackerEpicGroup group) =>
      found || !folds.folded(group, epic.number);
  final groups = {
    for (final group in TrackerEpicGroup.values) group: <_Placed>[],
  };
  final epicFolded = folds.epics.contains(epic.number);
  final putOff = <String>{};
  for (final item in items) {
    final group = trackerEpicGroupOf(item);
    if (item.status == TrackerStatus.deferred) putOff.add(item.folder);
    groups[group]!.add((
      number: item.number,
      key: item.folder,
      day: byDay?.ofItem(item),
      rows: [
        TrackerEpicTaskEntry(item, epic, under: epicFolded ? null : group),
      ],
    ));
  }
  for (final row in archived) {
    groups[TrackerEpicGroup.closed]!.add((
      number: row.number,
      key: row.path,
      day: byDay?.ofRow(row),
      rows: [
        TrackerArchivedTaskEntry(
          row,
          inEpic: true,
          under: epicFolded ? null : TrackerEpicGroup.closed,
        ),
      ],
    ));
  }
  final placedBy = byDay?.placed ?? _byNumber;
  int order(_Placed a, _Placed b) {
    final (x, y) = (putOff.contains(a.key), putOff.contains(b.key));
    return x == y ? placedBy(a, b) : (x ? 1 : -1);
  }

  return [
    for (final MapEntry(key: group, value: placed) in groups.entries)
      if (placed.isNotEmpty) ...[
        if (!epicFolded)
          TrackerGroupFoldEntry(
            epic,
            group,
            count: placed.length,
            open: open(group),
            found: found,
          ),
        for (final each in placed..sort(order))
          if (!epicFolded && open(group) || here.contains(each.number))
            ...each.rows,
      ],
  ];
}

/// The rows of the tasks of the live [epic] by group, wherever the epic
/// itself stands, on its own page (task 539): every live task of it in
/// [list] and its rows of [archive], as [trackerWorkingPlaces] lays an epic
/// in progress, no group folded.
List<TrackerRowEntry> trackerEpicEntries(
  TrackerList list,
  TrackerItem epic, {
  List<TrackerArchiveRow> archive = const [],
}) {
  final placing = TrackerPlacing.of(list);
  final live = {
    for (final item in list.items)
      if (item.isTask) item.number,
  };
  return _epicInside(
    epic: epic,
    items: [
      for (final item in list.items)
        if (placing.epicOf(item)?.folder == epic.folder) item,
    ],
    archived: [
      for (final row in archive)
        if (!live.contains(row.number) &&
            placing.epicOfArchived(row)?.folder == epic.folder)
          row,
    ],
    folds: const TrackerEpicFolds.none(),
    here: const {},
    found: false,
    byDay: null,
  );
}

/// The rows of the tasks of an epic of the archive, [rows] of its snapshot
/// (task 539).
List<TrackerRowEntry> trackerEpicSnapshotEntries(
  List<TrackerArchiveRow> rows,
) => [
  for (final row in rows)
    TrackerArchivedTaskEntry(row, inEpic: true, under: TrackerEpicGroup.closed),
];

int _byNumber(_Placed a, _Placed b) {
  final byNumber = a.number.compareTo(b.number);
  return byNumber != 0 ? byNumber : a.key.compareTo(b.key);
}

/// The order a block of the tracker stands its rows in (tasks 136 and
/// 425): [byNumber], the Backlog's and the Deferred's default; in the
/// Archive [byClosed], by the time they closed, the latest first, its
/// default the owner chose, and [byNumber] there the greater first, each
/// epic and task at its own; or by the day of a date field of the block's
/// types ([TrackerRowOrderByDay]).
sealed class TrackerRowOrder {
  const TrackerRowOrder();

  static const byNumber = TrackerRowOrderByNumber._();
  static const byClosed = TrackerRowOrderByClosed._();

  /// The word the menu of the order and the action log name it by.
  TrackerRowOrderWord get word;
}

/// What a [TrackerRowOrder] is by.
enum TrackerRowOrderWord { number, closed, day }

/// By number.
final class TrackerRowOrderByNumber extends TrackerRowOrder {
  const TrackerRowOrderByNumber._();

  @override
  TrackerRowOrderWord get word => TrackerRowOrderWord.number;
}

/// By the time closed: the Archive's alone.
final class TrackerRowOrderByClosed extends TrackerRowOrder {
  const TrackerRowOrderByClosed._();

  @override
  TrackerRowOrderWord get word => TrackerRowOrderWord.closed;
}

/// By the day of the date field [key] (task 425): the days from today on
/// first, the nearest first, then the days gone, the freshest first, then
/// the tasks of no day of it, a value that does not do among them, by
/// number. An epic stands by the earliest day to come of its live tasks
/// in the block, else by the freshest gone; its tasks by the same order.
final class TrackerRowOrderByDay extends TrackerRowOrder {
  const TrackerRowOrderByDay(this.key);

  final String key;

  @override
  TrackerRowOrderWord get word => TrackerRowOrderWord.day;

  @override
  bool operator ==(Object other) =>
      other is TrackerRowOrderByDay && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// How a block stands its rows by a day ([TrackerRowOrderByDay]): the days
/// of its field [key] by [dates], from [today], the ordinal of the day the
/// machine is on; ties and the tasks of no day by number, the greater first
/// in the Archive ([down]).
final class _ByDay {
  _ByDay(this.key, this.dates, this.today, {required this.down});

  final String key;
  final TrackerDateFields dates;
  final int today;
  final bool down;

  TrackerFieldDay? ofItem(TrackerItem item) => dates.dayOf(item, key);
  TrackerFieldDay? ofRow(TrackerArchiveRow row) =>
      dates.dayOfArchived(row, key);

  /// The day an epic of [days], those of its live tasks, stands by: the
  /// earliest from today on, else the freshest gone; none without one.
  TrackerFieldDay? ofEpic(Iterable<TrackerFieldDay?> days) {
    TrackerFieldDay? coming;
    TrackerFieldDay? gone;
    for (final day in days) {
      if (day == null) continue;
      if (day.ordinal >= today) {
        if (coming == null || day.ordinal < coming.ordinal) coming = day;
      } else if (gone == null || day.ordinal > gone.ordinal) {
        gone = day;
      }
    }
    return coming ?? gone;
  }

  /// [a] and [b] by their days alone: 0 for two of one day, and two of
  /// none.
  int days(TrackerFieldDay? a, TrackerFieldDay? b) {
    int rank(TrackerFieldDay? day) => switch (day) {
      null => 2,
      _ when day.ordinal >= today => 0,
      _ => 1,
    };
    final (x, y) = (rank(a), rank(b));
    if (x != y) return x.compareTo(y);
    if (a == null || b == null) return 0;
    final by = a.ordinal.compareTo(b.ordinal);
    return x == 0 ? by : -by;
  }

  int placed(_Placed a, _Placed b) {
    final byDay = days(a.day, b.day);
    if (byDay != 0) return byDay;
    return down ? -_byNumber(a, b) : _byNumber(a, b);
  }

  int dated(_Dated a, _Dated b) {
    final byDay = days(a.day, b.day);
    return byDay != 0 ? byDay : _byNumberDown(a, b);
  }
}

/// [order] by a day for [list]'s block, from [today]; none for another
/// order.
_ByDay? _byDayOf(
  TrackerRowOrder? order,
  TrackerList list,
  DateTime? today, {
  required bool down,
}) => switch (order) {
  TrackerRowOrderByDay(:final key) => _ByDay(
    key,
    TrackerDateFields.of(list.workflow),
    TrackerFieldDay.on(today ?? clock.now()).ordinal,
    down: down,
  ),
  _ => null,
};

/// The rows of [shelf]'s block of [list] (tasks 82, 125 and 168): the tasks
/// the block holds ([TrackerPlacing]) and [filter] shows, those in no epic
/// and the epics' sections standing each in the place of its number,
/// «эпики во всех блоках расположи наравне с задачами по номеру» (the
/// owner, 2026-12-05); in a section its tasks by number. A live epic
/// stands in the block of its own state ([trackerEpicShelf]) with all its
/// tasks, the archived ones of [archive] too; in the Backlog its tasks
/// stand by group, each folding under a row of its own
/// ([_epicInside], [folds]). The Deferred has no epic. The Archive
/// stands its rows as [order] says ([_archiveEntries]), by the time closed
/// with none; the other blocks by number with none, or by a day of
/// [order] from [today], the machine's moment ([TrackerRowOrderByDay]). An
/// epic stands with no task shown, unless [filter] narrows
/// ([TrackerFilter.narrows]) and does not find the epic itself
/// ([TrackerFilter.findsEpic]). A
/// folded live epic is its heading and the tasks of [here] alone, those
/// whose tab is on screen. Releases are not among the rows: their block has
/// them.
List<TrackerRowEntry> trackerRowEntries({
  required TrackerList list,
  required List<TrackerArchiveRow> archive,
  required TrackerShelf shelf,
  required TrackerFilter filter,
  TrackerEpicFolds folds = const TrackerEpicFolds(),
  Set<int> here = const {},
  TrackerRowOrder? order,
  DateTime? today,
}) {
  if (shelf == TrackerShelf.archive) {
    return _archiveEntries(
      list: list,
      archive: archive,
      filter: filter,
      folds: folds,
      here: here,
      order: order ?? TrackerRowOrder.byClosed,
      byDay: _byDayOf(order, list, today, down: true),
    );
  }
  final byDay = _byDayOf(order, list, today, down: false);
  final placing = TrackerPlacing.of(list);
  // The tasks shown, by the folder of their live epic; null in none.
  final tasks = <String?, List<TrackerItem>>{};
  final epics = <TrackerItem>[];
  final liveTasks = <int>{};
  for (final item in list.items) {
    if (item.isRelease) continue;
    if (item.isEpic) {
      epics.add(item);
      continue;
    }
    liveTasks.add(item.number);
    if (placing.holds(shelf, item) && filter.shows(item)) {
      (tasks[placing.epicOf(item)?.folder] ??= []).add(item);
    }
  }
  // The archived tasks shown: by the folder of their live epic, null in
  // none.
  final archived = <String?, List<TrackerArchiveRow>>{};
  for (final row in archive) {
    // A task the list still has stands as the list has it.
    if (row.isEpic || row.isRelease || liveTasks.contains(row.number)) {
      continue;
    }
    if (!placing.holdsArchived(shelf, row) || !filter.showsArchived(row)) {
      continue;
    }
    (archived[placing.epicOfArchived(row)?.folder] ??= []).add(row);
  }

  // The tasks in no epic, by number.
  final loose = <_Placed>[
    for (final item in tasks[null] ?? const <TrackerItem>[])
      (
        number: item.number,
        key: item.folder,
        day: byDay?.ofItem(item),
        rows: [TrackerLooseTaskEntry(item)],
      ),
    for (final row in archived[null] ?? const <TrackerArchiveRow>[])
      (
        number: row.number,
        key: row.path,
        day: byDay?.ofRow(row),
        rows: [TrackerArchivedTaskEntry(row)],
      ),
  ];
  final narrows = filter.narrows;
  final places = <_Placed>[
    ...loose,
    for (final epic in epics)
      if (trackerEpicShelf(epic) == shelf)
        if ((
              tasks[epic.folder] ?? const <TrackerItem>[],
              archived[epic.folder] ?? const <TrackerArchiveRow>[],
            )
            case (final items, final rows)
            when items.isNotEmpty ||
                rows.isNotEmpty ||
                !narrows ||
                filter.findsEpic(epic.number, epic.title, epic.fields))
          (
            number: epic.number,
            key: epic.folder,
            // By its live tasks alone: «архивные задачи эпика не считаются».
            day: byDay?.ofEpic(items.map(byDay.ofItem)),
            rows: [
              TrackerEpicEntry(epic, folded: folds.epics.contains(epic.number)),
              ..._epicInside(
                epic: epic,
                items: items,
                archived: rows,
                folds: folds,
                here: here,
                found: filter.finds,
                byDay: byDay,
              ),
            ],
          ),
  ]..sort(byDay?.placed ?? _byNumber);
  return [for (final place in places) ...place.rows];
}

/// A task in no epic or an epic's section in its place: its number, the
/// folder that tells two of one number apart, its day when the block stands
/// by one, and its rows.
typedef _Placed = ({
  int number,
  String key,
  TrackerFieldDay? day,
  List<TrackerRowEntry> rows,
});

/// A row of the Archive, or an epic's section there, with what its place
/// is by: its number, the folder that tells two of one number apart, the
/// moment it closed and its place among the closes of that moment
/// ([TrackerItem.closeOrder]), and its day when the Archive stands by one.
typedef _Dated = ({
  int number,
  String key,
  DateTime? closed,
  int? closeOrder,
  TrackerFieldDay? day,
  List<TrackerRowEntry> rows,
});

/// The greater number first; one number two folders carry, by folder.
int _byNumberDown(_Dated a, _Dated b) {
  final byNumber = b.number.compareTo(a.number);
  return byNumber != 0 ? byNumber : a.key.compareTo(b.key);
}

/// The later closed first (task 136); of one moment, the later close first
/// where both know their place among its closes, else the greater number
/// first; those that never said when they closed last, the greater number
/// first.
int _byClosedDown(_Dated a, _Dated b) {
  final (x, y) = (a.closed, b.closed);
  if (x != null && y != null) {
    if (!x.isAtSameMomentAs(y)) return y.compareTo(x);
    if ((a.closeOrder, b.closeOrder) case (final p?, final q?) when p != q) {
      return q.compareTo(p);
    }
  } else if (x != null) {
    return -1;
  } else if (y != null) {
    return 1;
  }
  return _byNumberDown(a, b);
}

/// The rows of the Archive block (tasks 125, 168 and 136): the closed tasks
/// it holds ([TrackerPlacing]) and [filter] shows, live or archived, the
/// closed epics, live or archived, and the closed tasks of a live epic not
/// closed, which stand here apart from it ([TrackerPlacing.apartInArchive])
/// as tasks in no epic. A task the list still has stands as the list has
/// it.
///
/// By [TrackerRowOrder.byClosed], each task in no epic and each closed
/// epic's section stands by the moment it closed, the latest first, a
/// section's tasks under its heading so too ([_byClosedDown]); a folded
/// live epic keeps the tasks of [here] alone. By [TrackerRowOrder.byNumber]
/// there are no sections: «по номеру: эпик отдельно, его задачи отдельно,
/// ровно по своим номерам» (the owner, 2026-12-14 01:50), each epic's
/// heading, which does not fold, and each task at its own number, the
/// greater first. By a day ([byDay], task 425) there are none either: each
/// task at its own day, a live epic's heading by its live tasks', an
/// archived epic's, whose tasks are all archived, with those of no day. An
/// epic stands with no task shown, unless [filter] narrows.
List<TrackerRowEntry> _archiveEntries({
  required TrackerList list,
  required List<TrackerArchiveRow> archive,
  required TrackerFilter filter,
  required TrackerEpicFolds folds,
  required Set<int> here,
  required TrackerRowOrder order,
  required _ByDay? byDay,
}) {
  const shelf = TrackerShelf.archive;
  final byTime = order == TrackerRowOrder.byClosed;
  final placing = TrackerPlacing.of(list);
  final liveEpics = <int>{};
  final closedEpics = <TrackerItem>[];
  final liveTasks = <int>{};
  for (final item in list.items) {
    if (item.isRelease) continue;
    if (item.isEpic) {
      liveEpics.add(item.number);
      if (trackerEpicShelf(item) == shelf) closedEpics.add(item);
    } else {
      liveTasks.add(item.number);
    }
  }
  final archivedEpics = [
    for (final row in archive)
      if (row.isEpic && !row.isRelease && !liveEpics.contains(row.number)) row,
  ];
  final ofArchivedEpics = {for (final row in archivedEpics) row.number};

  _Dated dated(
    int number,
    String key,
    String? closed,
    int? closeOrder,
    TrackerRowEntry entry, {
    TrackerFieldDay? day,
  }) => (
    number: number,
    key: key,
    closed: trackerArchiveMoment(closed),
    closeOrder: closeOrder,
    day: day,
    rows: [entry],
  );

  // The tasks shown: those in no section, and those of a closed epic's
  // section by the live epic's folder or the archived epic's number.
  final loose = <_Dated>[];
  final ofLive = <String, List<_Dated>>{};
  final ofArchived = <int, List<_Dated>>{};
  for (final item in list.items) {
    if (item.isEpic || item.isRelease) continue;
    if (!placing.holds(shelf, item) || !filter.shows(item)) continue;
    final epic = switch (placing.epicOf(item)) {
      final epic? when trackerEpicShelf(epic) == shelf => epic,
      _ => null,
    };
    final place = dated(
      item.number,
      item.folder,
      item.closed,
      item.closeOrder,
      epic != null && byTime
          ? TrackerEpicTaskEntry(item, epic)
          : TrackerLooseTaskEntry(item),
      day: byDay?.ofItem(item),
    );
    if (epic != null) {
      (ofLive[epic.folder] ??= []).add(place);
    } else {
      loose.add(place);
    }
  }
  for (final row in archive) {
    if (row.isEpic || row.isRelease || liveTasks.contains(row.number)) {
      continue;
    }
    if (!placing.holdsArchived(shelf, row) || !filter.showsArchived(row)) {
      continue;
    }
    final live = placing.epicOfArchived(row);
    final epic = live != null && trackerEpicShelf(live) == shelf ? live : null;
    final ofLiveEpic = epic != null;
    final ofArchivedEpic = live == null && ofArchivedEpics.contains(row.epic);
    final place = dated(
      row.number,
      row.path,
      row.closed,
      row.closeOrder,
      TrackerArchivedTaskEntry(
        row,
        inEpic: byTime && (ofLiveEpic || ofArchivedEpic),
      ),
      day: byDay?.ofRow(row),
    );
    if (epic != null) {
      (ofLive[epic.folder] ??= []).add(place);
    } else if (ofArchivedEpic) {
      (ofArchived[row.epic!] ??= []).add(place);
    } else {
      loose.add(place);
    }
  }

  final narrows = filter.narrows;
  final places = <_Dated>[...loose];
  for (final epic in closedEpics) {
    final members = ofLive[epic.folder] ?? const <_Dated>[];
    if (members.isEmpty &&
        narrows &&
        !filter.findsEpic(epic.number, epic.title, epic.fields)) {
      continue;
    }
    final folded = byTime && folds.epics.contains(epic.number);
    places.add(
      dated(
        epic.number,
        epic.folder,
        epic.closed,
        epic.closeOrder,
        TrackerEpicEntry(epic, folded: folded, alone: !byTime),
        // By its live tasks alone, those of the list.
        day: byDay?.ofEpic([
          for (final item in list.items)
            if (!item.isEpic && placing.epicOf(item) == epic)
              byDay.ofItem(item),
        ]),
      ),
    );
    if (byTime) {
      places.last.rows.addAll([
        for (final member in [...members]..sort(_byClosedDown))
          if (!folded || here.contains(member.number)) ...member.rows,
      ]);
    } else {
      places.addAll(members);
    }
  }
  for (final epic in archivedEpics) {
    final members = ofArchived[epic.number] ?? const <_Dated>[];
    if (members.isEmpty &&
        narrows &&
        !filter.findsEpic(epic.number, epic.title, epic.fields)) {
      continue;
    }
    places.add(
      dated(
        epic.number,
        epic.path,
        epic.closed,
        epic.closeOrder,
        TrackerArchivedEpicEntry(epic, alone: !byTime),
      ),
    );
    if (byTime) {
      places.last.rows.addAll([
        for (final member in [...members]..sort(_byClosedDown)) ...member.rows,
      ]);
    } else {
      places.addAll(members);
    }
  }
  places.sort(byDay?.dated ?? (byTime ? _byClosedDown : _byNumberDown));
  return [for (final place in places) ...place.rows];
}

/// Whether [item] waits for the owner (task 82): a task on review they have
/// not accepted on its last stage while the session that heard it lives —
/// «waits for you» on its pill, [trackerAcceptedLast] — an open epic or
/// release at a gate of its cycle, any gate, a task whose wait on others
/// ended with no epic's lead alive to hear it ([trackerMayGoOn], task 135),
/// or one whose session asks what they have to answer ([trackerAsksOwner],
/// task 267).
bool trackerWaitsForOwner(
  TrackerItem item,
  TrackerWorkflowRef? workflow, {
  bool heardLive = true,
}) {
  if (trackerAsksOwner(item)) return true;
  if (item.isEpic || item.isRelease) {
    return item.atGate != null && item.closed == null;
  }
  if (trackerMayGoOn(item)) return true;
  // A task whose stage's time ran out calls the owner while at work (task
  // 72).
  if (item.timeRanOut) return true;
  return item.status == TrackerStatus.review &&
      !trackerAcceptedLast(item, workflow, heardLive: heardLive);
}

/// Whether [item] is a live task or epic with a question the owner has to
/// answer ([TrackerItem.openQuestions], task 267): it goes no further till
/// they do. One put off or closed asks nothing.
bool trackerAsksOwner(TrackerItem item) =>
    item.openQuestions.isNotEmpty &&
    (item.isEpic
        ? item.closed == null
        : item.status != TrackerStatus.deferred &&
              item.status != TrackerStatus.done &&
              item.status != TrackerStatus.dropped);

/// Whether [item] is a task whose wait on others ended with nobody to hear
/// it (`woke`, task 135): open, nobody holds it, the owner may hand it to a
/// session. Its pill says «may go on» in the In progress block.
bool trackerMayGoOn(TrackerItem item) =>
    item.woke != null &&
    item.status == TrackerStatus.open &&
    item.session == null &&
    !item.isEpic &&
    !item.isRelease;

/// What the In progress block holds and its heading counts (tasks 82 and
/// 168, «Блок „В работе“» of
/// `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`), its
/// rows laid out by [trackerWorkingPlaces]: every live task of an epic
/// that stands there ([trackerEpicShelf]: led by a session, at a gate or
/// asking the owner), whatever its status; the tasks at work, on review and
/// returned in no such epic, apart from their epic of the Backlog
/// ([TrackerPlacing.apart]); a task the owner may go on with
/// ([trackerMayGoOn]); the epics and releases waiting at a gate, and the
/// epics asking the owner. Those waiting for the owner
/// ([trackerWaitsForOwner]) first, then the rest, each part by number. The
/// list cannot say since when one waits: `wait_since` counts the waits.
/// [waitingOnly], only those waiting. No filter is asked: the heading
/// counts the tasks the block's own hides too ([trackerWorkingPlaces]), and
/// the tracker block's is not this block's. [heardLive] says whether
/// the session that heard the owner accept a task lives; so taken without
/// it.
List<TrackerItem> trackerWorkingItems(
  TrackerList list, {
  required bool waitingOnly,
  bool Function(TrackerItem item)? heardLive,
}) {
  final placing = TrackerPlacing.of(list);
  final waiting = <TrackerItem>[];
  final rest = <TrackerItem>[];
  for (final item in list.items) {
    final waits = trackerWaitsForOwner(
      item,
      list.workflow,
      heardLive: heardLive?.call(item) ?? true,
    );
    if (waits) {
      waiting.add(item);
    } else if (!waitingOnly && placing.atWork(item)) {
      rest.add(item);
    }
  }
  int byNumber(TrackerItem a, TrackerItem b) => a.number.compareTo(b.number);
  return [...waiting..sort(byNumber), ...rest..sort(byNumber)];
}

/// One place of the In progress block: a task in no epic of the block or a
/// release at a gate, [entries] empty; or an epic's section, its heading
/// [item], under it [entries], the rows of its tasks by group as the
/// Backlog lays them ([_epicInside], task 245).
typedef TrackerWorkingPlace = ({
  TrackerItem item,
  List<TrackerRowEntry> entries,
});

/// The places of what a session holds, [held] of [list], for the top of its
/// Conversation (task 567): an epic with every task of it, whoever holds each; a task of an epic
/// among them in its section alone, one of another epic or of none alone.
List<TrackerWorkingPlace> trackerSessionPlaces(
  TrackerList list,
  Iterable<TrackerItem> held, {
  List<TrackerArchiveRow> archive = const [],
}) {
  final placing = TrackerPlacing.of(list);
  final epics = {
    for (final item in held)
      if (item.isEpic) item.folder,
  };
  return [
    for (final item in held)
      if (item.isEpic)
        (item: item, entries: trackerEpicEntries(list, item, archive: archive))
      else if (!item.isTask || !epics.contains(placing.epicOf(item)?.folder))
        (item: item, entries: const <TrackerRowEntry>[]),
  ];
}

/// The places of the In progress block (tasks 82 and 168; sections since
/// 2026-12-06): what [trackerWorkingItems] lists, a task of an epic of the
/// block standing in that epic's section, and each epic of the block
/// ([trackerEpicShelf]) standing, with its tasks or none. A task under way
/// of an epic in the Backlog stands here alone ([TrackerPlacing.apart]).
/// The places waiting for the owner ([trackerWaitsForOwner]) go first, a
/// section waiting with its epic or any task of its shown; then the rest,
/// each part by number. By a day of [order] from [today], the machine's
/// moment when null, all stand together, those waiting not first: «Нет: все
/// вместе, только по дню» (the owner, task 448); a section by the days of
/// its live tasks shown, a release with those of no day. In a section its
/// tasks by group, folded as [folds] says, the tasks of [here] under a fold
/// ([_epicInside]).
/// [waitingOnly] keeps those waiting, a section only with its epic or a
/// task of its waiting, and no closed task. [filter] hides a task waiting as
/// any other, «Да, как любую другую задачу» (the owner, task 448), and a
/// release only by the words typed; an epic left with no task while it
/// narrows goes, unless it is found itself ([TrackerFilter.findsEpic]) or
/// waits itself and the words do not leave it out
/// ([TrackerFilter.showsWaiting], task 596). The closed ones of a section are its closed live tasks and the
/// archived ones of [archive].
List<TrackerWorkingPlace> trackerWorkingPlaces(
  TrackerList list, {
  required bool waitingOnly,
  bool Function(TrackerItem item)? heardLive,
  List<TrackerArchiveRow> archive = const [],
  TrackerEpicFolds folds = const TrackerEpicFolds(),
  Set<int> here = const {},
  TrackerFilter filter = const TrackerFilter(),
  TrackerRowOrder? order,
  DateTime? today,
}) {
  final byDay = _byDayOf(order, list, today, down: false);
  bool waits(TrackerItem item) => trackerWaitsForOwner(
    item,
    list.workflow,
    heardLive: heardLive?.call(item) ?? true,
  );
  final placing = TrackerPlacing.of(list);
  final shown = trackerWorkingItems(
    list,
    waitingOnly: waitingOnly,
    heardLive: heardLive,
  );
  // The epics of the block, by folder.
  final epics = {
    for (final item in list.items)
      if (item.isEpic && trackerEpicShelf(item) == null) item.folder: item,
  };
  // The epic of the block whose section a task of [shown] stands in.
  TrackerItem? sectionOf(TrackerItem task) => switch (placing.epicOf(task)) {
    final epic? when epics.containsKey(epic.folder) => epic,
    _ => null,
  };
  final inSection = <String, List<TrackerItem>>{};
  final archived = <String, List<TrackerArchiveRow>>{};
  final places =
      <({TrackerWorkingPlace place, bool waits, TrackerFieldDay? day})>[];
  for (final item in shown) {
    if (item.isEpic) continue;
    if (item.isRelease ? !filter.showsWaiting(item) : !filter.shows(item)) {
      continue;
    }
    final epic = item.isRelease ? null : sectionOf(item);
    if (epic == null) {
      places.add((
        place: (item: item, entries: const []),
        waits: waits(item),
        day: byDay?.ofItem(item),
      ));
    } else {
      (inSection[epic.folder] ??= []).add(item);
    }
  }
  if (!waitingOnly) {
    final liveTasks = {
      for (final item in list.items)
        if (!item.isEpic && !item.isRelease) item.number,
    };
    for (final row in archive) {
      if (row.isEpic || row.isRelease || liveTasks.contains(row.number)) {
        continue;
      }
      if (!filter.showsArchived(row)) continue;
      final epic = placing.epicOfArchived(row);
      if (epic == null || !epics.containsKey(epic.folder)) continue;
      (archived[epic.folder] ??= []).add(row);
    }
  }
  for (final epic in epics.values) {
    final tasks = inSection[epic.folder] ?? const <TrackerItem>[];
    final closed = archived[epic.folder] ?? const <TrackerArchiveRow>[];
    final itself = waits(epic);
    final waiting = itself || tasks.any(waits);
    if (waitingOnly && !waiting) continue;
    if (filter.narrows &&
        !(itself && filter.showsWaiting(epic)) &&
        tasks.isEmpty &&
        closed.isEmpty &&
        !filter.findsEpic(epic.number, epic.title, epic.fields)) {
      continue;
    }
    places.add((
      place: (
        item: epic,
        entries: _epicInside(
          epic: epic,
          items: tasks,
          archived: closed,
          folds: folds,
          here: here,
          found: waitingOnly || filter.finds,
          byDay: byDay,
        ),
      ),
      waits: waiting,
      day: byDay?.ofEpic(tasks.map(byDay.ofItem)),
    ));
  }
  places.sort((a, b) {
    if (byDay != null) {
      final days = byDay.days(a.day, b.day);
      if (days != 0) return days;
    } else if (a.waits != b.waits) {
      return a.waits ? -1 : 1;
    }
    final byNumber = a.place.item.number.compareTo(b.place.item.number);
    return byNumber != 0
        ? byNumber
        : a.place.item.folder.compareTo(b.place.item.folder);
  });
  return [for (final each in places) each.place];
}
