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

/// The row in a live [epic]'s section that folds the tasks of its [group]
/// (tasks 168 and 245): «Open · [count]», «Put off · [count]» or «Closed ·
/// [count]» over them, the tasks after it only while [open]. The closed
/// ones are folded unless the owner unfolded them: «архивные можно сделать
/// дополнительной свёрткой внутри эпика. так, чтобы видеть работающие
/// задачи. по умолчанию архивные свёрнуты» (the owner, 2026-12-07); the
/// others shown unless folded: «сделать возможность сворачивать открытые
/// и отложенные задачи как сейчас закрытые. но по умолчанию они раскрыты»
/// (the owner, task 245).
final class TrackerGroupFoldEntry extends TrackerRowEntry {
  const TrackerGroupFoldEntry(
    this.epic,
    this.group, {
    required this.count,
    required this.open,
  });

  final TrackerItem epic;
  final TrackerEpicGroup group;

  /// How many tasks the row folds.
  final int count;
  final bool open;
}

/// What a block of the tracker folds (tasks 168 and 245): the live
/// [epics] folded to their heading, and in each epic's section its groups
/// ([TrackerEpicGroup]): the closed tasks folded unless [closedShown]
/// holds the epic's number, the open and put off ones shown unless
/// [openFolded] or [deferredFolded] does.
final class TrackerEpicFolds {
  const TrackerEpicFolds({
    this.epics = const {},
    this.closedShown = const {},
    this.openFolded = const {},
    this.deferredFolded = const {},
  });

  final Set<int> epics;
  final Set<int> closedShown;
  final Set<int> openFolded;
  final Set<int> deferredFolded;

  /// Whether [group] of the epic [epic]'s section is folded.
  bool folded(TrackerEpicGroup group, int epic) => switch (group) {
    TrackerEpicGroup.open => openFolded.contains(epic),
    TrackerEpicGroup.deferred => deferredFolded.contains(epic),
    TrackerEpicGroup.closed => !closedShown.contains(epic),
  };
}

/// The rows under a live [epic]'s heading in a block other than the
/// archive (task 245), one layout for the Backlog and In progress: its
/// tasks [items] and [archived] by group ([TrackerEpicGroup]), open, put
/// off, closed, in a group by number; over each group not empty the row
/// that folds it ([TrackerGroupFoldEntry]), under it its tasks while it is
/// shown. A folded group, and the epic folded in [folds], keep the tasks
/// of [here] alone, the ones whose tab is on screen: «можно показывать
/// не все задачи свёрнутого списка, а только этот открытый» (the owner);
/// a folded epic has no rows of the groups.
List<TrackerRowEntry> trackerEpicInside({
  required TrackerItem epic,
  required List<TrackerItem> items,
  List<TrackerArchiveRow> archived = const [],
  required TrackerEpicFolds folds,
  Set<int> here = const {},
}) {
  final groups = {
    for (final group in TrackerEpicGroup.values) group: <_Placed>[],
  };
  for (final item in items) {
    groups[trackerEpicGroupOf(item)]!.add((
      number: item.number,
      key: item.folder,
      rows: [TrackerEpicTaskEntry(item, epic)],
    ));
  }
  for (final row in archived) {
    groups[TrackerEpicGroup.closed]!.add((
      number: row.number,
      key: row.path,
      rows: [TrackerArchivedTaskEntry(row, inEpic: true)],
    ));
  }
  final epicFolded = folds.epics.contains(epic.number);
  return [
    for (final MapEntry(key: group, value: placed) in groups.entries)
      if (placed.isNotEmpty) ...[
        if (!epicFolded)
          TrackerGroupFoldEntry(
            epic,
            group,
            count: placed.length,
            open: !folds.folded(group, epic.number),
          ),
        for (final each in placed..sort(_byNumber))
          if (!epicFolded && !folds.folded(group, epic.number) ||
              here.contains(each.number))
            ...each.rows,
      ],
  ];
}

int _byNumber(_Placed a, _Placed b) {
  final byNumber = a.number.compareTo(b.number);
  return byNumber != 0 ? byNumber : a.key.compareTo(b.key);
}

/// The rows of [shelf]'s block of [list] (tasks 82, 125 and 168): the tasks
/// the block holds ([TrackerPlacing]) and [filter] shows, those in no epic
/// and the epics' sections standing each in the place of its number,
/// «эпики во всех блоках расположи наравне с задачами по номеру» (the
/// owner, 2026-12-05); in a section its tasks by number. A live epic
/// stands in the block of its own state ([trackerEpicShelf]) with all its
/// tasks, the archived ones of [archive] too; in the Backlog its tasks
/// stand by group, each folding under a row of its own
/// ([trackerEpicInside], [folds]). The Deferred has no epic. The archive
/// goes the greater number first, its live tasks closed but not yet
/// archived among the archived rows, an archived epic with its archived
/// tasks, no group in a section. An epic stands with no task shown, unless
/// [filter] narrows ([TrackerFilter.narrows]). A folded live epic is its
/// heading and the tasks of [here] alone, those whose tab is on screen; an
/// archived one does not fold. Releases are not among the rows: their
/// block has them.
List<TrackerRowEntry> trackerRowEntries({
  required TrackerList list,
  required List<TrackerArchiveRow> archive,
  required TrackerShelf shelf,
  required TrackerFilter filter,
  TrackerEpicFolds folds = const TrackerEpicFolds(),
  Set<int> here = const {},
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

  // A live epic's rows under its heading: all by number in the archive,
  // those of [here] alone while it is folded; elsewhere by group.
  List<TrackerRowEntry> inside(
    TrackerItem epic,
    List<TrackerItem> items,
    List<TrackerArchiveRow> rows,
  ) {
    if (!inArchive) {
      return trackerEpicInside(
        epic: epic,
        items: items,
        archived: rows,
        folds: folds,
        here: here,
      );
    }
    final folded = folds.epics.contains(epic.number);
    return [
      for (final placed in members(
        items,
        rows,
        (item) => TrackerEpicTaskEntry(item, epic),
      ))
        if (!folded || here.contains(placed.number)) ...placed.rows,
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
              TrackerEpicEntry(epic, folded: folds.epics.contains(epic.number)),
              ...inside(epic, items, rows),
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
/// release at a gate, [entries] empty; or an epic's section, its heading
/// [item], under it [entries], the rows of its tasks by group as the
/// Backlog lays them ([trackerEpicInside], task 245).
typedef TrackerWorkingPlace = ({
  TrackerItem item,
  List<TrackerRowEntry> entries,
});

/// The places of the In progress block (tasks 82 and 168; sections since
/// 2026-12-06): what [trackerWorkingItems] lists, a task of an epic of the
/// block standing in that epic's section, and each epic of the block
/// ([trackerEpicShelf]) standing, with its tasks or none. A task under way
/// of an epic in the Backlog stands here alone ([TrackerPlacing.apart]).
/// The places waiting for the owner ([trackerWaitsForOwner]) go first, a
/// section waiting with its epic or any task of its; then the rest, each
/// part by number; in a section its tasks by group, folded as [folds]
/// says, the tasks of [here] under a fold ([trackerEpicInside]).
/// [waitingOnly] keeps those waiting, a section only with its epic or a
/// task of its waiting, and no closed task. The closed ones of a section
/// are its closed live tasks and the archived ones of [archive].
List<TrackerWorkingPlace> trackerWorkingPlaces(
  TrackerList list, {
  required bool waitingOnly,
  bool Function(TrackerItem item)? heardLive,
  List<TrackerArchiveRow> archive = const [],
  TrackerEpicFolds folds = const TrackerEpicFolds(),
  Set<int> here = const {},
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
  final archived = <String, List<TrackerArchiveRow>>{};
  final places = <({TrackerWorkingPlace place, bool waits})>[];
  for (final item in shown) {
    if (item.isEpic) continue;
    final epic = item.isRelease ? null : sectionOf(item);
    if (epic == null) {
      places.add((place: (item: item, entries: const []), waits: waits(item)));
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
      (archived[epic.folder] ??= []).add(row);
    }
  }
  for (final epic in epics.values) {
    final tasks = inSection[epic.folder] ?? const <TrackerItem>[];
    final waiting = waits(epic) || tasks.any(waits);
    if (waitingOnly && !waiting) continue;
    places.add((
      place: (
        item: epic,
        entries: trackerEpicInside(
          epic: epic,
          items: tasks,
          archived: archived[epic.folder] ?? const [],
          folds: folds,
          here: here,
        ),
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
