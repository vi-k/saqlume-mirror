import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';

import '../app/app_controller.dart';
import '../app/formatting.dart' show formatHomePath;
import '../console/console_conductor.dart';
import '../console/shell_terminal.dart';
import '../core/model/agent_session.dart';
import '../launch/new_session_rules.dart';
import '../project/saqlume_folder.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_search.dart' show trackerArchiveMoment;
import '../tracker/tracker_task_view.dart'
    show trackerTabAnyItem, trackerTabItem;
import 'centre.dart';
import 'window_controller.dart';
import 'window_layout.dart';
import 'window_tracker_sessions.dart';

/// Keeps by each session's row the tracker's tasks and epics it holds
/// ([TrackerItem.session]), in the order taken
/// ([WindowLayout.withTasksHeld]): their tabs stand first, right of the
/// console, once the owner opens them; taken, an item opens none by itself
/// (task 576). A task let go leaves the row. Task 62 of the tracker; see
/// `docs/records/2026-12-02-task-tab-pinned-design.md`.
///
/// The centre follows the item it shows at its place ([trackerPlaceOf]):
/// taken, to the console of its holder; with no console of its in the
/// window, it stays (task 576). Let go, to the page of its project; moved
/// into an epic a session leads, to that session's console. A tab of an item
/// on its project's page leaves it once the item's place is a console,
/// read or not (task 623). Task 125, see
/// `docs/records/2026-12-05-tracker-tab-rework-design.md`, «Страница задачи».
///
/// It keeps current the trackers of the projects the window's live sessions
/// work in and of the tasks pinned, each once. Nothing before the first
/// snapshot;
/// told while a frame is built, after it, as the window's own following of
/// its consoles is: the layout's listeners rebuild.
final class TrackerHeldTabs {
  TrackerHeldTabs({
    required this.book,
    required this.window,
    required this.controller,
    required this.consoles,
    this.place,
  }) {
    book.addListener(_follow);
    controller.addListener(_follow);
    consoles.addListener(_follow);
    _tabs = window.watch((layout) => layout.fileTabs)..addListener(_tellHere);
    _follow();
  }

  late final ValueListenable<Map<String, FileTabs>> _tabs;

  final TrackerBook book;
  final WindowController window;
  final AppController controller;
  final ConsoleConductor consoles;

  /// Shows the [item] of [project] at its place in the centre, on its tab,
  /// as its link `#N` or `@key` does (`ConsoleLinks.trackerItem`). Not as a press
  /// on its row (`ConsoleLinks.pressItem`), which would show the session's
  /// Conversation first: the owner on the item would lose it (task 238,
  /// requirement 10).
  final void Function(String project, TrackerRef item)? place;

  /// The trackers this has started keeping current.
  final _watched = <String>{};

  /// Whether a following waits for the frame being built to end.
  var _waiting = false;

  /// Whether the centre is being sent after an item ([place]).
  var _placing = false;
  var _disposed = false;

  void _follow() {
    if (_disposed) return;
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_waiting) return;
      _waiting = true;
      scheduler
        ..addPostFrameCallback((_) {
          _waiting = false;
          _follow();
        })
        ..ensureVisualUpdate();
      return;
    }
    _tellHere();
    if (controller.snapshot == null) return;
    final rows = controller.agentRows;
    final terminals = consoles.shellTerminals;
    final heldBefore = [
      for (final tabs in window.layout.fileTabs.values) ...tabs.held,
    ];
    _watch(rows, heldBefore, {
      for (final panes in window.layout.sessionPanes.values)
        ...panes.leftProjects,
    });
    final now = trackerTasksHeld(
      lists: book.lists,
      heldBefore: heldBefore,
      hasTracker: book.hasFolder,
      holderOf: (holder) => trackerHolderTabs(holder, rows, terminals),
    );
    // A project's page holds only items at their place, and follows them
    // wherever they go; beside a console, only the tab held there does: a
    // tab like any, as of a task made there, stays.
    final shown = _shownItem();
    final follows =
        shown != null &&
        (isProjectPageKey(shown.key) ||
            _placeOf(shown.path) == shown.key ||
            _leftItsLead(shown.key, shown.path));
    final led = _besideLead();
    window.holdTrackerTabs(
      now.held,
      unsure: now.unsure,
      read: shown == null
          ? null
          : (
              key: shown.key,
              path: shown.path,
              stays: now.held.entries.any(
                (taken) =>
                    taken.value.contains(shown.path) &&
                    !_shows(taken.key, rows),
              ),
            ),
    );
    // Off a section's page the tab read leaves only for the console of the
    // session that took it ([WindowLayout.withTasksHeld]).
    final left =
        shown != null &&
        isPageTabsKey(shown.key) &&
        !(window.layout.fileTabs[shown.key]?.files.contains(shown.path) ??
            false);
    _keepClosed(rows, terminals);
    if (follows || left) _followShown(shown, rows);
    _followPlaces(rows, led);
    _seeEpics();
  }

  /// The centre goes to the place of the item [shown] in it, unless it is
  /// there or that place is none the centre goes to by itself ([_shows]).
  /// A task let go by the session that leads its epic keeps its place beside
  /// the console, and its tab, closed with the holding
  /// ([WindowLayout.withTasksHeld]), opens there again: the owner is reading
  /// it (the review of task 623).
  void _followShown(
    ({String key, String path}) shown,
    List<AgentSession> rows,
  ) {
    if (_placing) return;
    final to = _placeOf(shown.path);
    if (to == shown.key) {
      final open = window.layout.fileTabs[to]?.files.contains(shown.path);
      if (!(open ?? false)) window.openFileTab(to, shown.path);
      return;
    }
    if (!_shows(to, rows)) return;
    final item = trackerTabOf(shown.path)!;
    // Showing a console tells the conductor's listeners, this among them,
    // before the centre is there: once at a time (the review of task 125).
    _placing = true;
    try {
      place?.call(item.project, item.ref);
    } finally {
      _placing = false;
    }
  }

  /// [trackerPlaceOf] of the item whose tab is [path], as things stand now.
  String _placeOf(String path) => trackerPlaceOf(
    path,
    window.layout,
    book,
    home: consoles.home,
    away: _away(),
  );

  /// The sessions named as holders at the close of the items of a project,
  /// by its folder, with the list and the rows of its archive they are of:
  /// asked for at every word of the sessions, and changing seldom.
  final _closers =
      <
        String,
        ({TrackerList list, TrackerArchiveRows? archive, Set<String> closers})
      >{};

  /// Keeps by its row each project where a session closed an item, for what
  /// it closed before the window kept the projects it let go of: read after
  /// the next restart as well (the review of task 567).
  void _keepClosed(List<AgentSession> rows, Iterable<ShellTerminal> terminals) {
    final keys = <String, String?>{};
    final closed = <String, Set<String>>{};
    for (final list in book.lists) {
      final project = list.project;
      final archive = book.archive(project);
      var known = _closers[project];
      if (known == null ||
          !identical(known.list, list) ||
          !identical(known.archive, archive)) {
        known = _closers[project] = (
          list: list,
          archive: archive,
          closers: {
            for (final item in list.items)
              if (item.closed != null) ?item.heldBy,
            for (final row in archive?.rows ?? const <TrackerArchiveRow>[])
              ?row.heldBy,
          },
        );
      }
      for (final holder in known.closers) {
        final key = keys.putIfAbsent(
          holder,
          () => trackerHolderTabs(holder, rows, terminals)?.key,
        );
        if (key != null) (closed[key] ??= {}).add(project);
      }
    }
    window.keepLeftProjects(closed);
  }

  /// The rows that have left the window, as an item's place passes them by
  /// ([rowsAway], task 234).
  bool Function(String key) _away() =>
      rowsAway(controller, consoles, window.layout);

  /// The epic each task whose tab is open was last seen in, by the tab's
  /// path: whether a tab beside a console stood there as its epic's
  /// ([_leftItsLead]).
  var _epicsSeen = const <String, int?>{};

  /// Remembers the epic of each task whose tab is open, as [book] has it
  /// read; one not read keeps what was seen, and so does every one seen
  /// unless [again]: a tab opened is seen as the tabs change, a task moved
  /// only when followed.
  void _seeEpics({bool again = true}) {
    _epicsSeen = {
      for (final tabs in window.layout.fileTabs.values)
        for (final path in tabs.files)
          if (trackerTabOf(path) != null)
            if ((again || !_epicsSeen.containsKey(path)) &&
                trackerTabAnyItem(book, path) != null)
              path: trackerEpicOf(book, path)
            else if (_epicsSeen.containsKey(path))
              path: _epicsSeen[path],
    };
  }

  /// Whether the task's tab [path] beside the console of the row [key]
  /// stood there as a task of the epic the row leads, and the task has left
  /// that epic since: it goes to its place (the review of task 125).
  bool _leftItsLead(String key, String path) {
    if (isPageTabsKey(key)) return false;
    final tab = trackerTabOf(path);
    final before = _epicsSeen[path];
    if (tab == null || before == null) return false;
    if (trackerTabAnyItem(book, path) == null) return false;
    if (trackerEpicOf(book, path) == before) return false;
    final tabs = window.layout.fileTabs[key];
    return tabs != null &&
        !tabs.held.contains(path) &&
        tabs.held.contains(trackerTabPath(tab.project, TrackerNumber(before)));
  }

  /// The tabs that stand beside a console as tasks of an epic its row leads,
  /// each with the row's key and its path: the epic it was last seen in
  /// ([_epicsSeen]) is held there. Read before the holders of now are told.
  Set<(String, String)> _besideLead() => {
    for (final MapEntry(:key, value: tabs) in window.layout.fileTabs.entries)
      if (!isPageTabsKey(key))
        for (final path in tabs.files)
          if (!tabs.held.contains(path))
            if ((trackerTabOf(path), _epicsSeen[path])
                case ((:final project, ref: _), final epic?)
                when tabs.held.contains(
                  trackerTabPath(project, TrackerNumber(epic)),
                ))
              (key, path),
  };

  /// Whether the row [key], beside whose console the task's tab [path] stood
  /// for its epic ([_besideLead]), no longer leads the epic the task is in:
  /// the task left the epic, or the row let the epic go (the review of task
  /// 623).
  bool _ledNoMore(String key, String path) {
    if (trackerTabAnyItem(book, path) == null) return false;
    final epic = trackerEpicOf(book, path);
    if (epic == null) return true;
    final held = window.layout.fileTabs[key]?.held ?? const <String>[];
    return !held.contains(
      trackerTabPath(trackerTabOf(path)!.project, TrackerNumber(epic)),
    );
  }

  /// Whether the centre follows an item to [key] by itself: a project's page,
  /// or a row whose console is there to show. Not a codex conversation no
  /// terminal of the window runs: going there would resume it, a press's
  /// to start, not the window's (the review of task 125).
  bool _shows(String key, List<AgentSession> rows) {
    if (!key.startsWith('thread:')) return true;
    final thread = key.substring('thread:'.length);
    return consoles.shellTerminals.any(
      (terminal) => codexThreadOn(terminal, rows) == thread,
    );
  }

  /// The tracker's items the centre is at, for their rows' frame
  /// ([WindowController.trackerHere]), and the one it shows, which a fold
  /// keeps in sight ([WindowController.trackerShown], task 245).
  void _tellHere() {
    if (_disposed) return;
    _seeEpics(again: false);
    window.showTrackerHere(
      trackerItemsHere(
        window.layout,
        centreFilesKey(controller, consoles),
        epicOf: (path) => trackerEpicOf(book, path),
      ),
    );
    window.showTrackerShown(_shownItem()?.path);
  }

  /// The item the centre shows on its tab, and the key of the tabs it
  /// stands among, a page's or a console's. Null for anything else.
  ({String key, String path})? _shownItem() {
    final key = centreFilesKey(controller, consoles);
    if (key == null) return null;
    final shown = window.layout.fileTabs[key]?.shown;
    if (shown == null || trackerTabOf(shown) == null) return null;
    return (key: key, path: shown);
  }

  /// The items' tabs that stand elsewhere than their place ([_placeOf]): on a
  /// project's page once a session of the window took the item, or its epic
  /// (task 623), and beside the console of a row that led its epic, those of
  /// [led] ([_besideLead]), once the task left the epic or the row let it go
  /// ([_ledNoMore]). Such a tab closes, and opens none
  /// at the console: «пусть не открываются» (the owner, task 576). One whose
  /// place is the page of another folder of the tracker's goes there. The
  /// one the centre shows stays: the centre does not follow it by itself
  /// ([_shows]), or could not show its place ([_followShown]).
  void _followPlaces(List<AgentSession> rows, Set<(String, String)> led) {
    final layout = window.layout;
    final shown = _shownItem();
    for (final MapEntry(:key, value: tabs) in layout.fileTabs.entries) {
      final page = isProjectPageKey(key);
      for (final path in tabs.files) {
        if (trackerTabOf(path) == null) continue;
        if (!page && !(led.contains((key, path)) && _ledNoMore(key, path))) {
          continue;
        }
        if (shown?.key == key && shown?.path == path) continue;
        final to = _placeOf(path);
        if (to == key) continue;
        if (page && isProjectPageKey(to)) {
          window.moveTrackerTab(key, path, to);
        } else {
          window.closeFileTab(key, path);
        }
      }
    }
  }

  /// Starts keeping current the tracker of each project a session of [rows]
  /// works in, an unloaded one too, whose row counts what waits for the owner
  /// (task 643), of each task of [held], and of each of [left], where
  /// a session held an item once ([SessionPanes.leftProjects]): those with
  /// a tracker folder the helper may keep ([TrackerBook.canKeep]), each
  /// once, as the panel keeps the project it shows. Not by the
  /// snapshot's trackers: it names only those the window has asked of, and
  /// a session takes a task without the window.
  void _watch(
    List<AgentSession> rows,
    Iterable<String> held,
    Set<String> left,
  ) {
    final home = consoles.home;
    final folders = {
      for (final row in rows)
        ?absoluteFolder(row.project ?? row.cwd, home: home),
      for (final path in held) ?trackerTabOf(path)?.project,
      ...left,
    };
    for (final folder in folders) {
      if (_watched.contains(folder)) continue;
      if (!book.canKeep(folder) || !book.hasHome(folder)) continue;
      _watched.add(folder);
      unawaited(book.watch(folder));
    }
  }

  void dispose() {
    _disposed = true;
    book.removeListener(_follow);
    controller.removeListener(_follow);
    consoles.removeListener(_follow);
    _tabs.removeListener(_tellHere);
  }
}

/// The tracker's items the centre is at, the tabs of [key] in [layout]
/// over it: the items its session holds or leads, and the item of the tab
/// shown. Task 125: «задача становится выделенной в своём блоке»; on a
/// combined page «выделены и сессия, и задача».
///
/// A task of an epic among them ([epicOf]) is not, unless it is the item of
/// the tab shown: the epic's whole section wears the frame,
/// and the task the session works at in it only on its own tab — «хочу,
/// чтобы выделялся весь эпик целиком, а не только его шапка. текущую задачу
/// в эпике при этом не выделяй. выделяй только, если я на вкладке задачи»
/// (the owner, 2026-12-12, task 268).
Set<String> trackerItemsHere(
  WindowLayout layout,
  String? key, {
  int? Function(String path)? epicOf,
}) {
  if (key == null) return const {};
  final tabs = layout.fileTabs[key];
  final shown = switch (tabs?.shown) {
    final shown? when trackerTabOf(shown) != null => shown,
    _ => null,
  };
  final here = {...?tabs?.held, ?shown};
  bool inEpicHere(String path) {
    final epic = epicOf?.call(path);
    return epic != null &&
        here.contains(
          trackerTabPath(trackerTabOf(path)!.project, TrackerNumber(epic)),
        );
  }

  return {
    for (final path in here)
      if (path == shown || !inEpicHere(path)) path,
  };
}

/// The one place of the tracker's item whose tab is [path] (task 125): the
/// key of the row whose console holds its tab ([FileTabs.held]); for a task
/// of an epic, the row leading the epic; otherwise the page of its project
/// ([projectPageKey]), whose row in the Agents block says which project it
/// is: «предлагаю выделять "Проект"... открывать все такие безхозные задачи
/// и эпики сразу в проекте» (the owner, 2026-12-29, task 623). The project
/// is the tracker's own folder, written as the helper writes a session's
/// ([formatHomePath], [home]). A task gone to the archive keeps its epic's
/// place ([trackerEpicOf]).
///
/// A row [away] says has left the window is no place: its session holds
/// the item no longer for the window, and a press or a link `#N` goes where
/// the item stands without it (task 234, requirement 4).
String trackerPlaceOf(
  String path,
  WindowLayout layout,
  TrackerBook? book, {
  required String home,
  bool Function(String key)? away,
}) {
  if (_heldAt(path, layout, away) case final key?) return key;
  final project = trackerTabOf(path)!.project;
  if (trackerEpicOf(book, path) case final epic?) {
    final lead = trackerTabPath(project, TrackerNumber(epic));
    if (_heldAt(lead, layout, away) case final key?) return key;
  }
  return projectPageKey(formatHomePath(project, home: home));
}

/// The key of the row whose console holds the tab [path] ([FileTabs.held]),
/// one [away] says has left passed by; null when none does.
String? _heldAt(
  String path,
  WindowLayout layout,
  bool Function(String key)? away,
) {
  for (final MapEntry(:key, :value) in layout.fileTabs.entries) {
    if (value.held.contains(path) && !(away?.call(key) ?? false)) {
      return key;
    }
  }
  return null;
}

/// Where the tab [path] of a new item ([trackerNewTabOf]) goes when the row
/// it was written beside leaves the window (task 234, requirement 1): a
/// task of an epic, the epic its draft names now, to the row leading it, as
/// a task of it goes ([trackerPlaceOf]); the rest, to the page of the
/// project ([projectPageKey]).
String trackerNewPlaceOf(
  String path,
  WindowLayout layout,
  TrackerBook? book, {
  required String home,
  bool Function(String key)? away,
}) {
  final made = trackerNewTabOf(path)!;
  final epic = switch (book?.newDraft(path)) {
    final draft? => draft.epic,
    null => made.epic,
  };
  if (!made.isEpic && epic != null) {
    final lead = trackerTabPath(made.project, TrackerNumber(epic));
    if (_heldAt(lead, layout, away) case final key?) return key;
  }
  return projectPageKey(formatHomePath(made.project, home: home));
}

/// The tracker's tabs open beside the console of the row [key] that leaves
/// the window, each with the key of the place it goes to (task 234,
/// requirement 1): an item's at its place, a new item's as
/// [trackerNewPlaceOf] says, both counted without that row and the rows
/// [away] says have left. A task the row's session holds stays, as the
/// session letting it go takes it (requirement 5), unless it is the tab
/// [shown] in the centre: the centre goes to its place on it, as it follows
/// a task let go ([TrackerHeldTabs]). Nothing for a page, which is no row.
Map<String, String> trackerTabsLeaving(
  WindowLayout layout,
  String key,
  TrackerBook? book, {
  required String home,
  bool Function(String key)? away,
  String? shown,
}) {
  final tabs = layout.fileTabs[key];
  if (tabs == null || isPageTabsKey(key)) return const {};
  bool gone(String other) => other == key || (away?.call(other) ?? false);
  return {
    for (final path in tabs.files)
      if (trackerTabOf(path) != null &&
          (!tabs.held.contains(path) || path == shown))
        path: trackerPlaceOf(path, layout, book, home: home, away: gone)
      else if (trackerNewTabOf(path) != null)
        path: trackerNewPlaceOf(path, layout, book, home: home, away: gone),
  };
}

/// The number of the epic the task whose tab is [path] is in, live or gone
/// to the archive (the review of task 125); null for an epic, a release, a
/// task of no epic and one [book] has read nothing of.
int? trackerEpicOf(TrackerBook? book, String path) {
  if (trackerTabItem(book, path) case final item?) {
    return item.isEpic || item.isRelease ? null : item.epic;
  }
  final number = trackerTabOf(path)?.ref.number;
  final project = trackerTabOf(path)?.project;
  if (number == null || project == null || book == null) return null;
  return switch (book.archived(project, number)) {
    final row? when !row.isEpic && !row.isRelease => row.epic,
    _ => null,
  };
}

/// The tasks the window's sessions hold now, as
/// [WindowLayout.withTasksHeld] takes them: each item of [lists] with a
/// holder under the key [holderOf] names for it, epics first, then by
/// number; a holder whose rows have no console in the window
/// ([trackerHolderTabs]) has its tasks pinned nowhere. [unsure] has the
/// tasks whose holder has no row, as after `/clear` before the helper names
/// the new conversation, and those of [heldBefore] whose tracker has no list
/// read yet while its folder is there ([hasTracker]).
({Map<String, List<String>> held, Set<String> unsure}) trackerTasksHeld({
  required Iterable<TrackerList> lists,
  required Iterable<String> heldBefore,
  required bool Function(String project) hasTracker,
  required ({String? key})? Function(String holder) holderOf,
}) {
  final byRow = <String, List<({TrackerItem item, String path})>>{};
  final read = <String>{};
  final unsure = <String>{};
  for (final list in lists) {
    read.add(list.project);
    // A routine's run is held too: its session keeps the routine's tab.
    for (final item in [...list.items, ...list.routines]) {
      final holder = item.session;
      if (holder == null) continue;
      final path = trackerTabPath(list.project, item.ref);
      switch (holderOf(holder)) {
        case (key: final key?):
          (byRow[key] ??= []).add((item: item, path: path));
        case (key: null):
          break;
        case null:
          unsure.add(path);
      }
    }
  }
  for (final path in heldBefore) {
    if (trackerTabOf(path) case final task?
        when !read.contains(task.project) && hasTracker(task.project)) {
      unsure.add(path);
    }
  }
  return (
    held: {
      for (final MapEntry(:key, value: tasks) in byRow.entries)
        key: [for (final task in tasks..sort(_epicsFirst)) task.path],
    },
    unsure: unsure,
  );
}

/// A task a session held when it closed (task 182): its [project] and
/// [number], the number of the [epic] it is in, whether it is [done] or
/// dropped, its [title], when it [closed] and the [order] of its close in
/// its tracker ([TrackerItem.closeOrder]); [row], its row of the archive,
/// or null for a task closed and not archived yet, whose live [folder]
/// (absolute) it has.
typedef TrackerClosedTask = ({
  String project,
  int number,
  int? epic,
  bool done,
  String title,
  String? closed,
  int? order,
  TrackerArchiveRow? row,
  String? folder,
});

/// A task or an epic a session let go of and does not hold again (task
/// 182): its [project] and [number]; its live [folder] (absolute) while it
/// is in its list, else its [row] of the archive, another session having
/// closed it, or nobody.
typedef TrackerLetGoTask = ({
  String project,
  int number,
  String? folder,
  TrackerArchiveRow? row,
});

/// The tasks the session that [holds] a holder held before and holds no
/// longer (task 182). [closed], the tasks it held when they closed, done
/// or dropped: the rows of each list's archive ([archive]) and the tasks
/// of [lists] closed and not archived yet, by their holder at the close,
/// the earliest closed first (an undated one last); of two closed in one
/// second, as the stamps name it, of one tracker the earlier closed first
/// ([TrackerItem.closeOrder]), of two trackers or without it by number. A
/// task it let go of and another session closed is not among them:
/// «Задачу, которую сессия отпустила, а закрыла другая, не показывать»
/// (the owner's task 182). [letGo], the tasks and epics it let go of and
/// does not hold again, whose folders are where a file it named alone may
/// lie: those of the lists, closed by another too, by number; then those
/// of the archives, the latest closed first (the first review of task
/// 182, finding 2: an archived one lost its folder).
({List<TrackerClosedTask> closed, List<TrackerLetGoTask> letGo})
trackerTasksHeldBefore({
  required Iterable<TrackerList> lists,
  required TrackerArchiveRows? Function(String project) archive,
  required bool Function(String holder) holds,
}) {
  // A holder is asked of once: a session closes many tasks.
  final asked = <String, bool>{};
  bool mine(String? holder) =>
      holder != null && (asked[holder] ??= holds(holder));
  final closed = <TrackerClosedTask>[];
  final letGo = <TrackerLetGoTask>[];
  final archivedLetGo = <TrackerClosedTask>[];
  for (final list in lists) {
    final project = list.project;
    final live = <int>{};
    for (final item in list.items) {
      live.add(item.number);
      if (item.isRelease || item.duplicate) continue;
      final status = item.status;
      final shut =
          status == TrackerStatus.done || status == TrackerStatus.dropped;
      final folder = trackerPathOf(project, item.folder);
      if (shut && !item.isEpic && mine(item.heldBy)) {
        closed.add((
          project: project,
          number: item.number,
          epic: item.epic,
          done: status == TrackerStatus.done,
          title: item.title,
          closed: item.closed,
          order: item.closeOrder,
          row: null,
          folder: folder,
        ));
      } else if (!mine(shut ? item.heldBy : item.session) &&
          item.heldBefore.any(mine)) {
        letGo.add((
          project: project,
          number: item.number,
          folder: folder,
          row: null,
        ));
      }
    }
    for (final row in archive(project)?.rows ?? const <TrackerArchiveRow>[]) {
      if (live.contains(row.number) || row.isRelease) continue;
      // None for an epic's row.
      final status = row.status;
      final task = (
        project: project,
        number: row.number,
        epic: row.epic,
        done: status == TrackerStatus.done,
        title: row.title,
        closed: row.closed,
        order: row.closeOrder,
        row: row,
        folder: null,
      );
      if (status != null && mine(row.heldBy)) {
        closed.add(task);
      } else if (!mine(row.heldBy) && row.heldBefore.any(mine)) {
        archivedLetGo.add(task);
      }
    }
  }
  _byClose(closed);
  _byClose(archivedLetGo);
  letGo
    ..sort((a, b) {
      final byNumber = a.number.compareTo(b.number);
      return byNumber != 0 ? byNumber : a.project.compareTo(b.project);
    })
    ..addAll([
      for (final task in archivedLetGo.reversed)
        (
          project: task.project,
          number: task.number,
          folder: null,
          row: task.row,
        ),
    ]);
  return (closed: closed, letGo: letGo);
}

/// Sorts [tasks] by their close, the earliest first, an undated one last.
/// Of one moment, as the helper's stamps name it to the second: by
/// project, whose closes of one second no stamp orders; in one, by the
/// order of their closes, one without it (closed before the key) after,
/// then by number.
void _byClose(List<TrackerClosedTask> tasks) {
  // The helper's stamps of a close, ISO 8601 with their offset.
  final moments = {
    for (final task in tasks) task: trackerArchiveMoment(task.closed),
  };
  tasks.sort((a, b) {
    final (at, bt) = (moments[a], moments[b]);
    if (at != null && bt != null && at != bt) return at.compareTo(bt);
    if ((at == null) != (bt == null)) return at == null ? 1 : -1;
    final byProject = a.project.compareTo(b.project);
    if (byProject != 0) return byProject;
    if ((a.order == null) != (b.order == null)) return a.order == null ? 1 : -1;
    if ((a.order, b.order) case (final ao?, final bo?) when ao != bo) {
      return ao.compareTo(bo);
    }
    return a.number.compareTo(b.number);
  });
}

int _epicsFirst(
  ({TrackerItem item, String path}) a,
  ({TrackerItem item, String path}) b,
) {
  if (a.item.isEpic != b.item.isEpic) return a.item.isEpic ? -1 : 1;
  final byNumber = a.item.number.compareTo(b.item.number);
  return byNumber != 0 ? byNumber : a.path.compareTo(b.path);
}

/// Where the tabs of the tasks [holder] holds go: under the key of its row's
/// tabs ([rowTabsKey]), a process's row before an unloaded conversation's;
/// with no key when none of its rows has one, as a `claude` run in a
/// terminal of the owner's own, the task then taken outside the window; null
/// when no row of [rows] is its, which the window cannot judge.
({String? key})? trackerHolderTabs(
  String holder,
  List<AgentSession> rows,
  Iterable<ShellTerminal> terminals,
) {
  final own = trackerHolderRows(holder, rows).toList();
  if (own.isEmpty) return null;
  for (final row in [
    ...own.where((row) => row.unloaded == null),
    ...own.where((row) => row.unloaded != null),
  ]) {
    if (rowTabsKey(row, rows, terminals) case final key?) return (key: key);
  }
  return (key: null);
}

/// The key of the row whose console [row] is, as the centre keys the files
/// beside it ([centreTabsKey]): a job's of Claude Code, a conversation's of
/// codex's server, or, for a codex window whose conversation lives in it
/// alone, the terminal of [terminals] it runs in; null for a row whose
/// console cannot be in the window: a `claude` that is no job, or a codex
/// with no conversation on codex's server outside the window's terminals.
/// A job's or a thread's key comes whether or not its console is open: its
/// tabs wait for it.
String? rowTabsKey(
  AgentSession row,
  List<AgentSession> rows,
  Iterable<ShellTerminal> terminals,
) {
  if (row.jobId case final job?) return 'job:$job';
  if (row.vendor != AgentVendor.codex) return null;
  if (row.threadId case final thread?) return 'thread:$thread';
  for (final terminal in terminals) {
    if (codexRowOn(terminal, rows)?.id == row.id &&
        codexThreadOn(terminal, rows) == null) {
      return 'terminal:${terminal.id}';
    }
  }
  return null;
}
