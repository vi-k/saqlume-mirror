import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'tracker_model.dart';
import 'tracker_search.dart';

/// A block of the tracker's tab that stands tasks by shelf (task 125):
/// «Бэклог», «Отложенные», «Архив», and «В работе», whose filter is by the
/// date fields alone (task 448); which one holds a task, [TrackerPlacing]
/// says ([TrackerPlacing.holds]). Each has its own filter and order.
enum TrackerShelf {
  backlog,
  deferred,
  archive,

  /// In progress. [TrackerPlacing.shelfOf] never names it, it says none: a
  /// task may stand there and in another block at once.
  working;

  /// The key [project]'s filter of this block is kept by, in the window's
  /// layout and in the book: the backlog keeps the project's own, which the
  /// one tracker block kept before task 125.
  String keyOf(String project) => this == backlog ? project : '$project@$name';
}

/// The block a task in no live epic stands in by its status (task 125):
/// «Бэклог» the open and the waiting ones, «Отложенные» the deferred ones,
/// «Архив» the closed ones; none for one at work, on review or returned:
/// «работающие это уже не бэклог» (the owner, task 125), they stand in
/// «В работе».
TrackerShelf? _shelfByStatus(TrackerItem item) => switch (item.status) {
  TrackerStatus.working ||
  TrackerStatus.review ||
  TrackerStatus.returned => null,
  TrackerStatus.deferred => TrackerShelf.deferred,
  TrackerStatus.done || TrackerStatus.dropped => TrackerShelf.archive,
  // A waiting task is not at work: it stands with the open ones, its stage
  // strip saying how far it got (task 135).
  TrackerStatus.open || TrackerStatus.waiting || null => TrackerShelf.backlog,
};

/// The block a live [epic] stands in by its own state, whatever its tasks
/// (task 168, «эпик располагается в блоках только по своему статусу, а не
/// по статусу задач», the owner): closed, the Archive; led by a session, or
/// waiting for the owner, at a gate or for their answer to a question
/// ([TrackerItem.openQuestions], whoever leads it: task 454), none — In
/// progress; otherwise the Backlog. In progress counts among those waiting
/// each epic `trackerWaitsForOwner` names: what makes one wait there stands
/// it there here.
TrackerShelf? trackerEpicShelf(TrackerItem epic) {
  if (epic.closed != null) return TrackerShelf.archive;
  if (epic.session != null ||
      epic.atGate != null ||
      epic.openQuestions.isNotEmpty) {
    return null;
  }
  return TrackerShelf.backlog;
}

/// Whether a live thing of the list waits for the owner, as In progress
/// tells it (`trackerWaitsForOwner`): it holds such a task whatever block
/// its status names.
typedef TrackerWaits = bool Function(TrackerItem item);

/// Whether [task] is under way: at work, on review or returned.
bool trackerUnderWay(TrackerItem task) => switch (task.status) {
  TrackerStatus.working ||
  TrackerStatus.review ||
  TrackerStatus.returned => true,
  _ => false,
};

/// Whether [task] is closed: done or dropped.
bool trackerTaskClosed(TrackerItem task) =>
    task.status == TrackerStatus.done || task.status == TrackerStatus.dropped;

/// The groups the tasks of an epic's section stand in, in this order, each
/// folding under a row of its own (task 245), folded at first: «сделать
/// отдельные разделы для В работе и для Открытых. итого три раздела: В
/// работе, В ожидании (или Ждут), Выполненные» and «внутри эпика по
/// умолчанию все разделы сделай свернутыми» (the owner, task 525).
enum TrackerEpicGroup {
  /// Under way ([trackerUnderWay]): at work, on review or returned; and one
  /// not begun that waits for the owner, as the block In progress holds it.
  working(TrackerStatus.working),

  /// Not begun: open, waiting for another, put off.
  pending(TrackerStatus.open),

  /// Done or dropped, live or archived: «Done».
  closed(TrackerStatus.done);

  const TrackerEpicGroup(this.says);

  /// The status the group's row says of a task under it, whose pill would
  /// only repeat it (task 525); any other keeps its pill.
  final TrackerStatus says;
}

/// Where the blocks of the tracker's tab stand the things of a list (task
/// 168): an epic by its own state ([trackerEpicShelf]), every task of a
/// live epic with it, whatever its status, «все задачи эпика, вне
/// зависимости от состояния, идут за эпиком»; a task in no live epic by its
/// status. A task under way of an epic in the Backlog stands there under
/// its epic and, apart from it, in In progress too ([apart]): «задача
/// работает вне эпика, она отделяется от эпика и уходит в блок "В работе"
/// отдельно без эпика» (the owner). An archived task of a live epic stands
/// with it, an archived one of any other in the Archive. A closed task of a
/// live epic not closed stands in the Archive too, apart from its epic, and
/// stays in its section ([apartInArchive], task 136).
final class TrackerPlacing {
  TrackerPlacing.of(TrackerList list, {this._waits}) : _epics = _epicsOf(list);

  /// Which tasks In progress holds besides those at work ([holds]); none
  /// when not said.
  final TrackerWaits? _waits;

  /// The live epics by number: two folders may carry one.
  final Map<int, List<TrackerItem>> _epics;

  static Map<int, List<TrackerItem>> _epicsOf(TrackerList list) {
    final epics = <int, List<TrackerItem>>{};
    for (final item in list.items) {
      if (item.isEpic) (epics[item.number] ??= []).add(item);
    }
    return epics;
  }

  /// The live epic [task] is in: of an epic number two folders carry, the
  /// one whose folder holds it; none for a task in no epic, in one the list
  /// lacks, or outside each folder of its number.
  TrackerItem? epicOf(TrackerItem task) {
    if (!task.isTask) return null;
    final epics = _epics[task.epic];
    if (epics == null) return null;
    if (epics.length == 1 && !epics.single.duplicate) return epics.single;
    for (final epic in epics) {
      if (task.folder.startsWith('${epic.folder}/')) return epic;
    }
    return null;
  }

  /// The live epic of the archived task [row]: of an epic number two
  /// folders carry, the one whose folder its path was in, else the first.
  TrackerItem? epicOfArchived(TrackerArchiveRow row) {
    if (row.isEpic || row.isRelease) return null;
    final epics = _epics[row.epic];
    if (epics == null) return null;
    for (final epic in epics) {
      if (row.path.startsWith('${epic.folder}/')) return epic;
    }
    return epics.first;
  }

  /// The block [item] stands in: an epic by its state, a task with its
  /// live epic, else by its status; none is In progress. A release stands
  /// in none of these blocks, nor does a periodic task: none too.
  TrackerShelf? shelfOf(TrackerItem item) {
    if (item.isRelease || item.isRoutine) return null;
    if (item.isEpic) return trackerEpicShelf(item);
    final epic = epicOf(item);
    return epic == null ? _shelfByStatus(item) : trackerEpicShelf(epic);
  }

  /// The block the archived task [row] stands in: with its live epic,
  /// else the Archive. None is In progress.
  TrackerShelf? shelfOfArchived(TrackerArchiveRow row) {
    final epic = epicOfArchived(row);
    return epic == null ? TrackerShelf.archive : trackerEpicShelf(epic);
  }

  /// Whether [task] stands in In progress apart from its epic as well: it
  /// is under way and its live epic stands in the Backlog (task 168).
  bool apart(TrackerItem task) {
    if (!trackerUnderWay(task)) return false;
    final epic = epicOf(task);
    return epic != null && trackerEpicShelf(epic) == TrackerShelf.backlog;
  }

  /// Whether the Archive holds the closed live [task] apart from its live
  /// epic, which is not closed and keeps it in its section too (task 136,
  /// the owner's words: «если эпик ещё не закрыт, задачи самостоятельно без
  /// эпика»; «в разделе эпика остаются под „Закрыто“»).
  bool apartInArchive(TrackerItem task) {
    if (!trackerTaskClosed(task)) return false;
    final epic = epicOf(task);
    return epic != null && trackerEpicShelf(epic) != TrackerShelf.archive;
  }

  /// Whether the Archive holds the archived task [row] apart from its live
  /// epic not closed, as [apartInArchive] a live one.
  bool apartInArchiveRow(TrackerArchiveRow row) {
    final epic = epicOfArchived(row);
    return epic != null && trackerEpicShelf(epic) != TrackerShelf.archive;
  }

  /// Whether In progress holds the live task [item]: with its epic there,
  /// apart from its epic, or by its status in no epic.
  bool atWork(TrackerItem item) =>
      item.isTask && (shelfOf(item) == null || apart(item));

  /// Whether [shelf]'s block holds the live task [item]: the Archive
  /// holds a closed one of a live epic not closed too ([apartInArchive]),
  /// In progress one waiting for the owner too.
  bool holds(TrackerShelf shelf, TrackerItem item) =>
      item.isTask &&
      switch (shelf) {
        TrackerShelf.working => atWork(item) || (_waits?.call(item) ?? false),
        TrackerShelf.archive => shelfOf(item) == shelf || apartInArchive(item),
        TrackerShelf.backlog || TrackerShelf.deferred => shelfOf(item) == shelf,
      };

  /// Whether [shelf]'s block holds the archived task [row]: the Archive
  /// holds one of a live epic not closed too ([apartInArchiveRow]), In
  /// progress those of its epics.
  bool holdsArchived(TrackerShelf shelf, TrackerArchiveRow row) =>
      !row.isEpic &&
      !row.isRelease &&
      switch (shelf) {
        TrackerShelf.working => shelfOfArchived(row) == null,
        TrackerShelf.archive =>
          shelfOfArchived(row) == shelf || apartInArchiveRow(row),
        TrackerShelf.backlog ||
        TrackerShelf.deferred => shelfOfArchived(row) == shelf,
      };
}

/// What a block of the tracker shows of its tasks (tasks 82 and 125): every
/// kind but [hiddenTypes] (null is «Без типа»), the tasks with any of
/// [tags] or every task when none is ticked, and those [search] finds by the
/// archive's rule ([TrackerSearch]), the fields [workflow] declares looked
/// at too (task 492), and those whose day of each date field
/// of [hiddenPeriods] falls in none of the periods it hides (task 425): the
/// days of [dates], from [today], the machine's moment when null; the
/// groups of two fields hide together, as kinds and tags do. Which tasks
/// the block holds is its shelf's ([TrackerShelf]).
@immutable
final class TrackerFilter {
  const TrackerFilter({
    this.hiddenTypes = const {},
    this.tags = const {},
    this.search = '',
    this.hiddenPeriods = const {},
    this.dates = TrackerDateFields.none,
    this.workflow,
    this.today,
    this.releaseName,
  });

  final Set<TrackerTypeKey?> hiddenTypes;
  final Set<String> tags;
  final String search;

  /// The periods each date field hides, by the field's key.
  final Map<String, Set<TrackerDatePeriod>> hiddenPeriods;

  /// The date fields the block's tasks have their days by.
  final TrackerDateFields dates;

  /// The project's order of work, whose types declare the fields the words
  /// are looked for in; none, the titles alone.
  final TrackerWorkflowRef? workflow;

  /// The moment the periods are counted from; the machine's when null.
  final DateTime? today;

  /// The name a release's row says, which the words typed look for: one
  /// with no title is titled by the helper after its folder, and the row
  /// says «Release 9» (`trackerReleaseName`). None, the title.
  final String Function(TrackerItem release)? releaseName;

  /// Whether it hides nothing: every kind, no tag and no words.
  bool get usual => !narrows;

  /// Whether it hides a task: a kind hidden, a tag ticked, words typed or a
  /// period hidden. An epic left with none of its tasks shown goes then,
  /// unless it is found itself ([findsEpic], [trackerRowEntries]).
  bool get narrows =>
      hiddenTypes.isNotEmpty ||
      tags.isNotEmpty ||
      searches ||
      hiddenPeriods.values.any((periods) => periods.isNotEmpty);

  /// Whether it looks for tasks, by words typed or a tag ticked: what it
  /// finds shows in an epic's folded sections too (task 525). A kind or a
  /// period hidden looks for none and opens no section.
  bool get finds => tags.isNotEmpty || searches;

  /// Whether words are typed.
  bool get searches => search.trim().isNotEmpty;

  /// The same choice with no words typed: what the funnel alone hides.
  TrackerFilter get withoutWords => TrackerFilter(
    hiddenTypes: hiddenTypes,
    tags: tags,
    hiddenPeriods: hiddenPeriods,
    dates: dates,
    workflow: workflow,
    today: today,
    releaseName: releaseName,
  );

  /// Whether a live task [item] is shown.
  bool shows(TrackerItem item) =>
      _passes(item.number, item.title, item.type, item.tags, item.fields) &&
      _inPeriods((key) => dates.dayOf(item, key));

  /// Whether an archived task's [row] is shown.
  bool showsArchived(TrackerArchiveRow row) =>
      _passes(row.number, row.title, row.type, row.tags, row.fields) &&
      _inPeriods((key) => dates.dayOfArchived(row, key));

  /// Whether an epic of [number] and [title] with [fields] stands though none
  /// of its tasks is shown: the words typed find it itself, by its number,
  /// its title or a field of its own (task 492). A tag ticked, a kind or a
  /// period hidden is about tasks, and leaves it to them.
  bool findsEpic(int number, String title, Map<String, String> fields) =>
      searches &&
      tags.isEmpty &&
      hiddenTypes.isEmpty &&
      _periods.isEmpty &&
      _wordsFind(number, title, fields);

  /// Whether an epic or a release waiting for the owner itself stands in In
  /// progress though none of its tasks is shown: a period hidden is about
  /// tasks and leaves it (task 448), words typed look for it as for any
  /// other (task 596).
  bool showsWaiting(TrackerItem item) =>
      !searches ||
      _wordsFind(
        item.number,
        item.isRelease ? releaseName?.call(item) ?? item.title : item.title,
        item.fields,
      );

  /// Whether the words typed find the epic or the release of [number] and
  /// [title] with [fields].
  bool _wordsFind(int number, String title, Map<String, String> fields) =>
      TrackerSearch(search).finds(
        number: number,
        title: title,
        values: fields,
        declared: () => workflow?.epicFields ?? const [],
      );

  /// Whether the days [dayOf] gives by each field fall in no period hidden.
  bool _inPeriods(TrackerFieldDay? Function(String key) dayOf) {
    if (hiddenPeriods.isEmpty) return true;
    final now = today ?? clock.now();
    for (final MapEntry(:key, value: hidden) in hiddenPeriods.entries) {
      if (hidden.isEmpty) continue;
      if (hidden.contains(trackerDatePeriod(dayOf(key), now))) return false;
    }
    return true;
  }

  /// [hiddenPeriods] without a field that hides none.
  Map<String, Set<TrackerDatePeriod>> get _periods => {
    for (final MapEntry(:key, :value) in hiddenPeriods.entries)
      if (value.isNotEmpty) key: value,
  };

  bool _passes(
    int number,
    String title,
    TrackerTypeKey? type,
    List<String> tags,
    Map<String, String> fields,
  ) {
    if (hiddenTypes.contains(type)) return false;
    if (this.tags.isNotEmpty) {
      final ticked = {for (final tag in this.tags) tag.toLowerCase()};
      if (!tags.any((tag) => ticked.contains(tag.toLowerCase()))) return false;
    }
    return TrackerSearch(search).finds(
      number: number,
      title: title,
      values: fields,
      declared: () => workflow?.fieldsOf(type) ?? const [],
    );
  }

  /// The owner's choice alone: [dates], [workflow] and [today] are what it
  /// reads the fields by, which a list read again or a new day changes, and
  /// [releaseName] the words of the window's language.
  @override
  bool operator ==(Object other) {
    if (other is! TrackerFilter ||
        !setEquals(hiddenTypes, other.hiddenTypes) ||
        !setEquals(tags, other.tags) ||
        search != other.search) {
      return false;
    }
    final (mine, theirs) = (_periods, other._periods);
    return mine.length == theirs.length &&
        mine.entries.every(
          (entry) => setEquals(entry.value, theirs[entry.key]),
        );
  }

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(hiddenTypes),
    Object.hashAllUnordered(tags),
    search,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in _periods.entries)
        Object.hash(key, Object.hashAllUnordered(value)),
    ]),
  );
}

/// The tasks [shelf]'s block of [list] holds ([TrackerPlacing]): the live
/// ones, then, with [archived], the archived ones of [archive] the list
/// does not have live, each as its kind, its tags and whether [filter]
/// shows it, and its day by a date field's key as [filter]'s [dates] read
/// it. The headings count the live ones and the Archive's archived ones;
/// the funnel's menus offer what any of them carries. [waits] says which
/// tasks In progress holds as waiting for the owner; the other blocks need
/// none.
Iterable<
  ({
    TrackerTypeKey? type,
    List<String> tags,
    bool shown,
    TrackerFieldDay? Function(String key) day,
  })
>
_held(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  TrackerShelf shelf,
  TrackerFilter filter, {
  required bool archived,
  TrackerWaits? waits,
}) sync* {
  final placing = TrackerPlacing.of(list, waits: waits);
  final live = <int>{};
  for (final item in list.items) {
    if (item.isEpic || item.isRelease) continue;
    live.add(item.number);
    if (placing.holds(shelf, item)) {
      yield (
        type: item.type,
        tags: item.tags,
        shown: filter.shows(item),
        day: (key) => filter.dates.dayOf(item, key),
      );
    }
  }
  if (!archived) return;
  for (final row in archive) {
    if (live.contains(row.number) || !placing.holdsArchived(shelf, row)) {
      continue;
    }
    yield (
      type: row.type,
      tags: row.tags,
      shown: filter.showsArchived(row),
      day: (key) => filter.dates.dayOfArchived(row, key),
    );
  }
}

/// How many tasks [shelf]'s block of [list] holds, whatever its filter
/// hides: the heading's count. The live ones ([TrackerPlacing]); the
/// Archive counts its archived ones of [archive] too, each number once, and
/// the closed ones of a live epic not closed, which stand in it apart from
/// their epic (task 136).
int trackerShelfCount(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  TrackerShelf shelf,
) => _held(
  list,
  archive,
  shelf,
  const TrackerFilter(),
  archived: shelf == TrackerShelf.archive,
).length;

/// How many tasks of [shelf]'s block [filter] keeps out of sight: «· скрыто
/// M» in the block's heading, by the funnel in In progress, of those
/// [trackerShelfCount] counts. Epics and releases are not counted.
int trackerHiddenCount(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  TrackerShelf shelf,
  TrackerFilter filter, {
  TrackerWaits? waits,
}) => _held(
  list,
  archive,
  shelf,
  filter,
  archived: shelf == TrackerShelf.archive,
  waits: waits,
).where((task) => !task.shown).length;

/// The tags of the tasks of [shelf]'s block in [list] and [archive], each
/// with how many tasks carry it: the more carried first, then by name,
/// whatever its case. A tag is counted once a task, whatever its case,
/// under the spelling first met.
List<(String, int)> trackerTagCounts(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  TrackerShelf shelf,
) {
  final counts = <String, int>{};
  final spelling = <String, String>{};
  for (final (:tags, type: _, shown: _, day: _) in _held(
    list,
    archive,
    shelf,
    const TrackerFilter(),
    archived: true,
  )) {
    for (final key in {for (final tag in tags) tag.toLowerCase()}) {
      counts[key] = (counts[key] ?? 0) + 1;
    }
    for (final tag in tags) {
      spelling.putIfAbsent(tag.toLowerCase(), () => tag);
    }
  }
  final sorted = [
    for (final MapEntry(:key, :value) in counts.entries)
      (spelling[key]!, value),
  ];
  sorted.sort((a, b) {
    final byCount = b.$2.compareTo(a.$2);
    return byCount != 0
        ? byCount
        : a.$1.toLowerCase().compareTo(b.$1.toLowerCase());
  });
  return sorted;
}

/// How many tasks of [shelf]'s block in [list] and [archive] each period
/// of the date field [key] holds, as [dates] read their days from [today],
/// the machine's moment when null (task 425): the funnel's count of each
/// period, over the tasks its tags are counted over ([trackerTagCounts]),
/// whatever the filter hides. A task of a type with no such field, with no
/// value or one that does not do is «Без даты», as the filter hides it.
Map<TrackerDatePeriod, int> trackerPeriodCounts(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  TrackerShelf shelf,
  String key, {
  required TrackerDateFields dates,
  DateTime? today,
  TrackerWaits? waits,
}) {
  final now = today ?? clock.now();
  final counts = {for (final period in TrackerDatePeriod.values) period: 0};
  for (final (:day, type: _, tags: _, shown: _) in _held(
    list,
    archive,
    shelf,
    TrackerFilter(dates: dates),
    archived: true,
    waits: waits,
  )) {
    final period = trackerDatePeriod(day(key), now);
    counts[period] = counts[period]! + 1;
  }
  return counts;
}

/// Whether a task with no kind stands in [shelf]'s block of [list] and
/// [archive]: «Без типа» stands in the funnel's menu only then (task 82),
/// the tasks made before the kinds.
bool trackerTypelessAmong(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  TrackerShelf shelf,
) => _held(
  list,
  archive,
  shelf,
  const TrackerFilter(),
  archived: true,
).any((task) => task.type == null);

/// The types of the tasks [shelf]'s block of [list] and [archive] holds,
/// whatever its filter hides: the block's date fields are theirs (task 425,
/// [TrackerDateFields.inBlock]).
Set<TrackerTypeKey?> trackerTypesAmong(
  TrackerList list,
  List<TrackerArchiveRow> archive,
  TrackerShelf shelf, {
  TrackerWaits? waits,
}) => {
  for (final task in _held(
    list,
    archive,
    shelf,
    const TrackerFilter(),
    archived: true,
    waits: waits,
  ))
    task.type,
};

/// The periods [shelf]'s block of [project] hides by each date field, of
/// those [hidden] keeps by block ([WindowLayout.trackerHiddenPeriods]):
/// none in the Archive, which has no group of periods (task 425): «там почти
/// всё "раньше"».
Map<String, Set<TrackerDatePeriod>> trackerPeriodsOf(
  Map<String, Map<String, Set<TrackerDatePeriod>>> hidden,
  String project,
  TrackerShelf shelf,
) => shelf == TrackerShelf.archive
    ? const {}
    : hidden[shelf.keyOf(project)] ?? const {};
