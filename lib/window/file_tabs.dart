import 'package:flutter/foundation.dart';

import '../app/dashboard_section.dart';
import '../app/formatting.dart' show formatHomePath;
import '../console/console_launch.dart';
import '../console/console_link.dart' show consoleLinkInTab;
import '../console/shell_place.dart' show isTerminalId;
import '../markdown/md_doc.dart';
import '../tracker/tracker_model.dart'
    show isChangesTab, isTrackerTab, trackerTabOf;
import 'panel_tab.dart';

/// The files open beside a row's console, in the order they were opened,
/// and the one the centre shows; null [shown] is the console.
@immutable
final class FileTabs {
  const FileTabs({
    required this.files,
    this.shown,
    this.held = const [],
    this.sources = const {},
    this.changes = const {},
    this.places = const {},
    this.anchors = const {},
    this.panels = const {},
    this.askedBy = const {},
  });

  /// The tabs open in their order, those of [held] open first, in its
  /// order ([heldOpen]).
  final List<String> files;
  final String? shown;

  /// The tracker's items the row's session holds, in the order it took them
  /// (`WindowLayout.withTasksHeld`), whether their tabs are open or not: an
  /// item taken opens none by itself (task 576), and here and not among
  /// [files] it stays so till the owner opens it, after a restart too (task
  /// 238, requirement 8). Those open stand first among [files], right of
  /// the console, as task 62 of the tracker put them.
  final List<String> held;

  /// The items of [held] whose tabs are open, in [held]'s order.
  List<String> get heldOpen => [
    for (final path in held)
      if (files.contains(path)) path,
  ];

  /// [files] in their order on the bar: the items held open, the tracker's
  /// other tabs, the files. The bar puts the epics held before the tasks
  /// held besides (`FileTabsBar.orderOf`), which only the tracker's list
  /// tells apart.
  List<String> get barOrder {
    final first = heldOpen;
    return [
      ...first,
      for (final path in files)
        if (isTrackerTab(path) && !first.contains(path)) path,
      for (final path in files)
        if (!isTrackerTab(path) && !first.contains(path)) path,
    ];
  }

  /// The files shown as [MdLook.source]; the others, and every tab new, as
  /// [MdLook.text].
  final Set<String> sources;

  /// The files shown as [MdLook.changes] while they have changes since
  /// their last commit; with none, as [sources] says. A file stays here
  /// when its changes go, committed, and is shown in them again when new
  /// ones come: the window writes no layout for what git does.
  final Set<String> changes;

  /// Where each file was read: the source offset at its top, which it opens
  /// at again, after a restart too (the owner's word of 2026-11-11: «да,
  /// помни через рестарт»).
  final Map<String, int> places;

  /// The place each html page was at in its address, `#…` and since task
  /// 406 its parameters `?…` before it ([isPagePlace]), which it opens at
  /// again after a restart with its [places] (task 394): a slide of a deck
  /// that goes by its anchor, a deck in its language. A link to a place in
  /// the file puts it here too.
  final Map<String, String> anchors;

  /// What the right panel showed while the centre was on each tab of
  /// changes ([isChangesTab]), and whether it was folded; none is the list
  /// of the changes, open. Read in place of `WindowLayout.tabMemory` there
  /// (`WindowLayout.memoryAt`), so that a look at the changes leaves the
  /// project's own panel as it was. See
  /// `docs/records/2026-12-25-changes-panel-design.md`.
  final Map<String, TabMemory> panels;

  /// The tracker's item each file was opened from, by its tab's path: from a
  /// link of its feed, its files or its pictures. A remark made on the file
  /// goes to that item's comment, not to the prompt (task 647). Kept here and
  /// not with what Esc goes back to, which a tab pinned forgets.
  final Map<String, String> askedBy;

  Map<String, Object?> toJson() => {
    'files': files,
    'shown': ?shown,
    if (held.isNotEmpty) 'held': held,
    if (sources.isNotEmpty) 'sources': [...sources],
    if (changes.isNotEmpty) 'changes': [...changes],
    if (places.isNotEmpty) 'places': places,
    if (anchors.isNotEmpty) 'anchors': anchors,
    if (panels.isNotEmpty)
      'panels': {
        for (final MapEntry(key: path, value: memory) in panels.entries)
          path: tabMemoryJson(memory),
      },
    if (askedBy.isNotEmpty) 'askedBy': askedBy,
  };

  @override
  bool operator ==(Object other) =>
      other is FileTabs &&
      other.shown == shown &&
      listEquals(other.files, files) &&
      listEquals(other.held, held) &&
      setEquals(other.sources, sources) &&
      setEquals(other.changes, changes) &&
      mapEquals(other.places, places) &&
      mapEquals(other.anchors, anchors) &&
      mapEquals(other.panels, panels) &&
      mapEquals(other.askedBy, askedBy);

  @override
  int get hashCode => Object.hash(
    shown,
    Object.hashAll(files),
    Object.hashAll(held),
    Object.hashAllUnordered(sources),
    Object.hashAllUnordered(changes),
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in places.entries) (key, value),
    ]),
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in anchors.entries) (key, value),
    ]),
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in panels.entries) (key, value),
    ]),
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in askedBy.entries) (key, value),
    ]),
  );

  @override
  String toString() =>
      'FileTabs($files, shown: $shown, held: $held, sources: $sources, '
      'changes: $changes, places: $places, anchors: $anchors, '
      'panels: $panels, askedBy: $askedBy)';
}

/// Whether [key] names a row whose console can have files beside it:
/// `job:` and a job of Claude's, `thread:` and a conversation of codex's,
/// `terminal:` and a terminal of the window, each of its own shape; or a
/// page of the centre with files over it, `page:` and its section's name
/// (task 77).
bool isFileTabsKey(String key) {
  final colon = key.indexOf(':');
  if (colon < 0) return false;
  final id = key.substring(colon + 1);
  return switch (key.substring(0, colon)) {
    'job' => isJobName(id),
    'thread' => isThreadId(id),
    'terminal' => isTerminalId(id),
    'page' => DashboardSection.values.any((section) => section.name == id),
    // A project's page (task 41), by its folder.
    'project-page' => id.isNotEmpty,
    _ => false,
  };
}

/// The tracker's item the centre shows on a tab: the [key] of the tabs it
/// stands among and its [path]. It [stays] there when a session takes it whose
/// console the window has not to show (task 576).
typedef ItemRead = ({String key, String path, bool stays});

/// Whether [key], of [isFileTabsKey]'s shape, is a page's of the centre, a
/// section's or a project's, with no console under its tabs.
bool isPageTabsKey(String key) =>
    key.startsWith('page:') || isProjectPageKey(key);

/// Whether [key] is a project's page's ([projectPageKey]).
bool isProjectPageKey(String key) => key.startsWith('project-page:');

/// The key the files open over the page of the project in [folder] go by,
/// as [isFileTabsKey] reads it: `project-page:<folder>` (task 41).
String projectPageKey(String folder) => 'project-page:$folder';

/// A tab of the tracker's archive or deferred tasks, as the builds before
/// task 82 opened them.
bool _goneTrackerTab(String path) =>
    path.startsWith('tracker-archive:') || path.startsWith('tracker-deferred:');

/// The stored tabs this build can read: a key of [isFileTabsKey]'s shape,
/// absolute paths of markdown files and pictures ([consoleLinkInTab]),
/// and tracker tasks ([trackerTabOf]) each said once, the shown one among
/// them, the tasks held ([FileTabs.held]), open among them and first or
/// closed (task 238); a row left with no file and nothing held is dropped.
Map<String, FileTabs> fileTabsFromJson(Object? value) {
  final read = <String, FileTabs>{};
  if (value is! Map) return const {};
  for (final MapEntry(:key, value: stored) in value.entries) {
    if (key is! String || !isFileTabsKey(key) || stored is! Map) continue;
    if (_fileTabsOf(stored) case final tabs?) read[key] = tabs;
  }
  return Map.unmodifiable(read);
}

/// The tabs one row of [fileTabsFromJson] keeps; null with no file and
/// nothing held.
FileTabs? _fileTabsOf(Map<Object?, Object?> stored) {
  final files = <String>[];
  final said = stored['shown'];
  // The archive's and the deferred tasks' tabs gave way to the tracker
  // block (task 82): one shown gives way to the tab before it, none
  // before it to the one after it.
  final gone = said is String && _goneTrackerTab(said);
  String? instead;
  var passed = false;
  // A new tracker item's tab (`tracker-new:`) stays: its draft waits on
  // the disk over the quit (task 336), and the window lets go of one
  // that waits for none (`withNewItemTabsKept`).
  if (stored['files'] case final List paths) {
    for (final path in paths) {
      if (gone && path == said) {
        passed = true;
        instead ??= files.lastOrNull;
        continue;
      }
      if (path is String &&
          (path.startsWith('/') && consoleLinkInTab(path) ||
              isTrackerTab(path)) &&
          !files.contains(path)) {
        files.add(path);
        if (passed) instead ??= path;
      }
    }
  }
  final shown = gone ? instead : said;
  // Only a task's tab is held, open or closed (task 238), and those held
  // open stand first.
  final held = <String>{
    if (stored['held'] case final List paths)
      for (final path in paths)
        if (path is String && trackerTabOf(path) != null) path,
  };
  if (files.isEmpty && held.isEmpty) return null;
  return FileTabs(
    files: List.unmodifiable([
      for (final path in held)
        if (files.contains(path)) path,
      for (final path in files)
        if (!held.contains(path)) path,
    ]),
    shown: shown is String && files.contains(shown) ? shown : null,
    held: List.unmodifiable(held),
    // The builds of 2026-11-10 wrote the tabs shown as text under
    // `texts`, when a tab opened as its source; they are let go, and every
    // tab is text, as one opens now.
    sources: Set.unmodifiable({
      if (stored['sources'] case final List sources)
        for (final source in sources)
          if (source is String && files.contains(source)) source,
    }),
    // Written since task 27; a build before it lets it go.
    changes: Set.unmodifiable({
      if (stored['changes'] case final List changes)
        for (final path in changes)
          if (path is String && files.contains(path)) path,
    }),
    places: Map.unmodifiable({
      if (stored['places'] case final Map places)
        for (final MapEntry(key: path, value: place) in places.entries)
          if (path is String &&
              files.contains(path) &&
              place is int &&
              place >= 0)
            path: place,
    }),
    // Written since task 394; a build before it lets it go.
    anchors: Map.unmodifiable({
      if (stored['anchors'] case final Map anchors)
        for (final MapEntry(key: path, value: anchor) in anchors.entries)
          if (path is String &&
              files.contains(path) &&
              anchor is String &&
              isPagePlace(anchor))
            path: anchor,
    }),
    // Written since task 483; a build before it lets it go.
    panels: Map.unmodifiable({
      if (stored['panels'] case final Map panels)
        for (final MapEntry(key: path, value: memory) in panels.entries)
          if (path is String && files.contains(path) && isChangesTab(path))
            path: ?tabMemoryFromJson(memory),
    }),
    // Written since task 647; a build before it lets it go.
    askedBy: Map.unmodifiable({
      if (stored['askedBy'] case final Map askedBy)
        for (final MapEntry(key: path, value: item) in askedBy.entries)
          if (path is String &&
              files.contains(path) &&
              item is String &&
              trackerTabOf(item) != null)
            path: item,
    }),
  );
}

/// [tabs] with the pages an item of the tracker had of its own before task
/// 623, stored under `tracker-page:<project>#<N>` in [stored]: each is now a
/// tab of the page of its project ([projectPageKey]), the item and then what
/// was open on its page after the tabs already there, each once. A file keeps
/// the look and the place it had on the project's page; the tab [centre]
/// showed, its own page's, for the owner read it there. [centre] is the item
/// whose page stood in the centre, by its tab's path, and its project's page
/// shows what that page did; another page leaves shown what was.
Map<String, FileTabs> withItemPages(
  Map<String, FileTabs> tabs,
  Object? stored, {
  required String home,
  String? centre,
}) {
  const page = 'tracker-page:';
  final pages = <String, FileTabs>{
    if (stored is Map)
      for (final MapEntry(:key, :value) in stored.entries)
        if (key is String && key.startsWith(page) && value is Map)
          if ('tracker:${key.substring(page.length)}' case final item
              when trackerTabOf(item) != null)
            item: ?_fileTabsOf(value),
  };
  if (centre != null) {
    pages.putIfAbsent(centre, () => const FileTabs(files: []));
  }
  if (pages.isEmpty) return tabs;
  final next = {...tabs};
  for (final MapEntry(key: item, value: own) in pages.entries) {
    final project = trackerTabOf(item)!.project;
    final key = projectPageKey(formatHomePath(project, home: home));
    final there = next[key] ?? const FileTabs(files: []);
    final shown = item == centre ? own.shown ?? item : null;
    bool taken(String path) => path == shown || !there.files.contains(path);
    Map<String, T> joined<T>(Map<String, T> of, Map<String, T> on) =>
        Map.unmodifiable({
          for (final MapEntry(key: path, :value) in of.entries)
            if (path != shown || !own.files.contains(path)) path: value,
          for (final MapEntry(key: path, :value) in on.entries)
            if (taken(path)) path: value,
        });
    Set<String> looked(Set<String> of, Set<String> on) => Set.unmodifiable({
      for (final path in of)
        if (path != shown || !own.files.contains(path)) path,
      for (final path in on)
        if (taken(path)) path,
    });
    next[key] = FileTabs(
      files: List.unmodifiable({...there.files, item, ...own.files}),
      shown: shown ?? there.shown,
      held: there.held,
      sources: looked(there.sources, own.sources),
      changes: looked(there.changes, own.changes),
      places: joined(there.places, own.places),
      anchors: joined(there.anchors, own.anchors),
      panels: joined(there.panels, own.panels),
      askedBy: joined(there.askedBy, own.askedBy),
    );
  }
  return Map.unmodifiable(next);
}

/// Whether [place] is a place in an html page's address, as its tab keeps
/// it ([FileTabs.anchors]): its parameters and its section, `?…#…`, either
/// alone, as `location.search + location.hash` gives them. A section alone
/// was all it kept before task 406, and is one still; a build before that
/// task reads one with parameters as none, and opens the page at its top.
bool isPagePlace(String place) =>
    place.length > 1 && (place.startsWith('?') || place.startsWith('#'));
