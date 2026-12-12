import 'tracker_filter.dart';
import 'tracker_model.dart';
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
  const TrackerEpicEntry(this.epic, {required this.folded});

  final TrackerItem epic;
  final bool folded;
}

/// A live task of the live [epic].
final class TrackerEpicTaskEntry extends TrackerRowEntry {
  const TrackerEpicTaskEntry(this.item, this.epic);

  final TrackerItem item;
  final TrackerItem epic;
}

/// An archived epic's heading, its archived tasks after it.
final class TrackerArchivedEpicEntry extends TrackerRowEntry {
  const TrackerArchivedEpicEntry(this.row);

  final TrackerArchiveRow row;
}

/// An archived task, in the section of its epic ([TrackerArchiveRow.epic]),
/// live or archived, or among the tasks in no epic.
final class TrackerArchivedTaskEntry extends TrackerRowEntry {
  const TrackerArchivedTaskEntry(this.row, {this.inEpic = false});

  final TrackerArchiveRow row;

  /// Whether it stands in its epic's section, not among the tasks in no
  /// epic: the sections stand among those by number (task 125).
  final bool inEpic;
}

/// The row in a live [epic]'s section that folds its closed tasks, done and
/// dropped, archived or not yet (task 168): «Closed · [count]», under its
/// tasks not closed, the closed ones after it only while [open]. Folded
/// unless the owner unfolded it: «архивные можно сделать дополнительной
/// свёрткой внутри эпика. так, чтобы видеть работающие задачи. по умолчанию
/// архивные свёрнуты» (the owner, 2026-12-07).
final class TrackerClosedFoldEntry extends TrackerRowEntry {
  const TrackerClosedFoldEntry(
    this.epic, {
    required this.count,
    required this.open,
  });

  final TrackerItem epic;

  /// How many closed tasks the row folds.
  final int count;
  final bool open;
}

/// The rows of [shelf]'s block of [list] (tasks 82, 125 and 168): the tasks
/// the block holds ([TrackerPlacing]) and [filter] shows, those in no epic
/// and the epics' sections standing each in the place of its number,
/// «эпики во всех блоках расположи наравне с задачами по номеру» (the
/// owner, 2026-12-05); in a section its tasks by number. A live epic
/// stands in the block of its own state ([trackerEpicShelf]) with all its
/// tasks, the archived ones of [archive] too; in the Backlog and In
/// progress its closed tasks stand after the others, folded under one row
/// ([TrackerClosedFoldEntry]) unless [closedOpen] holds its number. The
/// Deferred has no epic. The archive goes the greater number first, its
/// live tasks closed but not yet archived among the archived rows, an
/// archived epic with its archived tasks. An epic stands with no task
/// shown, unless [filter] narrows ([TrackerFilter.narrows]). A folded live
/// epic ([folded]) is its heading alone; an archived one does not fold.
/// Releases are not among the rows: their block has them.
List<TrackerRowEntry> trackerRowEntries({
  required TrackerList list,
  required List<TrackerArchiveRow> archive,
  required TrackerShelf shelf,
  required TrackerFilter filter,
  required Set<int> folded,
  Set<int> closedOpen = const {},
}) {
  final inArchive = shelf == TrackerShelf.archive;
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
  final live = {for (final epic in epics) epic.number};
  final archivedEpics = [
    if (inArchive)
      for (final row in archive)
        if (row.isEpic && !row.isRelease && !live.contains(row.number)) row,
  ];
  final inArchivedEpics = {for (final row in archivedEpics) row.number};
  // The archived tasks shown: by the folder of their live epic, null in
  // none, or by the number of their archived epic.
  final archived = <String?, List<TrackerArchiveRow>>{};
  final ofArchivedEpic = <int, List<TrackerArchiveRow>>{};
  for (final row in archive) {
    // A task the list still has stands as the list has it.
    if (row.isEpic || row.isRelease || liveTasks.contains(row.number)) {
      continue;
    }
    if (!placing.holdsArchived(shelf, row) || !filter.showsArchived(row)) {
      continue;
    }
    if (placing.epicOfArchived(row) case final epic?) {
      (archived[epic.folder] ??= []).add(row);
    } else if (inArchivedEpics.contains(row.epic)) {
      (ofArchivedEpic[row.epic!] ??= []).add(row);
    } else {
      (archived[null] ??= []).add(row);
    }
  }

  // By number, the greater first in the archive; one number two folders
  // carry, by folder.
  int byNumber(_Placed a, _Placed b) {
    final byNumber = inArchive
        ? b.number.compareTo(a.number)
        : a.number.compareTo(b.number);
    return byNumber != 0 ? byNumber : a.key.compareTo(b.key);
  }

  // The tasks of a section, or the loose ones, by number.
  List<_Placed> members(
    Iterable<TrackerItem> items,
    List<TrackerArchiveRow> rows,
    TrackerRowEntry Function(TrackerItem item) entry, {
    bool inEpic = true,
  }) => [
    for (final item in items)
      (number: item.number, key: item.folder, rows: [entry(item)]),
    for (final row in rows)
      (
        number: row.number,
        key: row.path,
        rows: [TrackerArchivedTaskEntry(row, inEpic: inEpic)],
      ),
  ]..sort(byNumber);

  // A live epic's rows under its heading: all by number in the archive;
  // elsewhere those not closed, then the fold of the closed ones.
  List<TrackerRowEntry> inside(
    TrackerItem epic,
    List<TrackerItem> items,
    List<TrackerArchiveRow> rows,
  ) {
    TrackerRowEntry entry(TrackerItem item) => TrackerEpicTaskEntry(item, epic);
    if (inArchive) {
      return [for (final placed in members(items, rows, entry)) ...placed.rows];
    }
    final closed = members(items.where(trackerTaskClosed), rows, entry);
    final open = closedOpen.contains(epic.number);
    return [
      for (final placed in members(
        items.where((item) => !trackerTaskClosed(item)),
        const [],
        entry,
      ))
        ...placed.rows,
      if (closed.isNotEmpty) ...[
        TrackerClosedFoldEntry(epic, count: closed.length, open: open),
        if (open)
          for (final placed in closed) ...placed.rows,
      ],
    ];
  }

  final narrows = filter.narrows;
  final places = <_Placed>[
    ...members(
      tasks[null] ?? const [],
      archived[null] ?? const [],
      TrackerLooseTaskEntry.new,
      inEpic: false,
    ),
    for (final epic in epics)
      if (trackerEpicShelf(epic) == shelf)
        if ((
              tasks[epic.folder] ?? const <TrackerItem>[],
              archived[epic.folder] ?? const <TrackerArchiveRow>[],
            )
            case (final items, final rows)
            when items.isNotEmpty || rows.isNotEmpty || !narrows)
          (
            number: epic.number,
            key: epic.folder,
            rows: [
              TrackerEpicEntry(epic, folded: folded.contains(epic.number)),
              if (!folded.contains(epic.number)) ...inside(epic, items, rows),
            ],
          ),
    for (final epic in archivedEpics)
      if (members(const [], ofArchivedEpic[epic.number] ?? const [], (item) {
            throw StateError('an archived epic has no live task');
          })
          case final rows when rows.isNotEmpty || !narrows)
        (
          number: epic.number,
          key: epic.path,
          rows: [
            TrackerArchivedEpicEntry(epic),
            for (final row in rows) ...row.rows,
          ],
        ),
  ]..sort(byNumber);
  return [for (final place in places) ...place.rows];
}

/// A task in no epic or an epic's section in its place: its number, the
/// folder that tells two of one number apart, and its rows.
typedef _Placed = ({int number, String key, List<TrackerRowEntry> rows});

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
/// that stands there ([trackerEpicShelf]: led by a session or at a gate),
/// whatever its status; the tasks at work, on review and returned in no
/// such epic, apart from their epic of the Backlog ([TrackerPlacing.apart]);
/// a task the owner may go on with ([trackerMayGoOn]); and the epics and
/// releases waiting at a gate. Those waiting for the owner
/// ([trackerWaitsForOwner]) first, then the rest, each part by number. The
/// list cannot say since when one waits: `wait_since` counts the waits.
/// [waitingOnly], only those waiting. The tracker block's filter is not
/// this block's: a kind hidden there stands here. [heardLive] says whether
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
/// release at a gate, [tasks] and [closed] empty; or an epic's section, its
/// heading [item], under it [tasks], its tasks the block shows not closed,
/// and [closed], its closed ones, live or archived, by number, which the
/// block folds under one row ([TrackerClosedFoldEntry]).
typedef TrackerWorkingPlace = ({
  TrackerItem item,
  List<TrackerItem> tasks,
  List<TrackerRowEntry> closed,
});

/// The places of the In progress block (tasks 82 and 168; sections since
/// 2026-12-06): what [trackerWorkingItems] lists, a task of an epic of the
/// block standing in that epic's section, and each epic of the block
/// ([trackerEpicShelf]) standing, with its tasks or none. A task under way
/// of an epic in the Backlog stands here alone ([TrackerPlacing.apart]).
/// The places waiting for the owner ([trackerWaitsForOwner]) go first, a
/// section waiting with its epic or any task of its; then the rest, each
/// part by number; in a section its tasks as [trackerWorkingItems] has
/// them. [waitingOnly] keeps those waiting, a section only with its epic or
/// a task of its waiting, and no closed task. The closed ones of a section
/// are its closed live tasks and the archived ones of [archive].
List<TrackerWorkingPlace> trackerWorkingPlaces(
  TrackerList list, {
  required bool waitingOnly,
  bool Function(TrackerItem item)? heardLive,
  List<TrackerArchiveRow> archive = const [],
}) {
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
  final closed = <String, List<({int number, TrackerRowEntry entry})>>{};
  final places = <({TrackerWorkingPlace place, bool waits})>[];
  for (final item in shown) {
    if (item.isEpic) continue;
    final epic = item.isRelease ? null : sectionOf(item);
    if (epic == null) {
      places.add((
        place: (item: item, tasks: const [], closed: const []),
        waits: waits(item),
      ));
    } else if (trackerTaskClosed(item)) {
      (closed[epic.folder] ??= []).add((
        number: item.number,
        entry: TrackerEpicTaskEntry(item, epic),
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
      final epic = placing.epicOfArchived(row);
      if (epic == null || !epics.containsKey(epic.folder)) continue;
      (closed[epic.folder] ??= []).add((
        number: row.number,
        entry: TrackerArchivedTaskEntry(row, inEpic: true),
      ));
    }
  }
  for (final epic in epics.values) {
    final tasks = inSection[epic.folder] ?? const <TrackerItem>[];
    final waiting = waits(epic) || tasks.any(waits);
    if (waitingOnly && !waiting) continue;
    final folded = [...?closed[epic.folder]]
      ..sort((a, b) => a.number.compareTo(b.number));
    places.add((
      place: (
        item: epic,
        tasks: tasks,
        closed: [for (final each in folded) each.entry],
      ),
      waits: waiting,
    ));
  }
  places.sort((a, b) {
    if (a.waits != b.waits) return a.waits ? -1 : 1;
    final byNumber = a.place.item.number.compareTo(b.place.item.number);
    return byNumber != 0
        ? byNumber
        : a.place.item.folder.compareTo(b.place.item.folder);
  });
  return [for (final each in places) each.place];
}
