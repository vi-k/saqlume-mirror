import '../panel/block_arrangement.dart';
import 'panel_tab.dart';

/// The blocks a side of the window can hold, as `WindowLayout.movable`
/// keeps them. The agents are not among them: they are the first thing on
/// the left, always, and the left side stands always. Nor are the project's
/// queues, the last thing in their tab ([lastInTab]). A stored layout that
/// names a block no longer among them — the Sleep line, which stood under
/// the agents until 2026-11-11 — loses the name on the next read, as it
/// would any name it does not know. The incidents are among them since
/// that day: they stood over the agents, carried nowhere, until the
/// owner's word «происшествия из панели агентов перенеси отдельным блоком
/// в Здоровье. блок можно как и другие переносить и разворачивать». See
/// `docs/records/2026-11-06-right-panel-tabs-design.md`.
final List<CompactBlockKind> movableBlocks = List.unmodifiable([
  for (final kind in CompactBlockKind.values)
    if (!kind.isChartRow && !blockIsPinned(kind)) kind,
]);

/// The block that stands under all the others of its home tab and is carried
/// nowhere: the queues of the project, a heading over a block for each. The
/// owner's words of 2026-12-28 (task 598): «общие очереди машины надо наверх»,
/// «очереди проекта сделать как сейчас агенты», «перемещать очереди на другую
/// вкладку не надо».
const CompactBlockKind lastInTab = CompactBlockKind.queues;

/// The blocks of each tab before the owner moves any: the machine's in
/// Health, the incidents first, the console's project's checkouts in Source
/// Control, its tasks in Tracker, its routines in Routines, its queues in
/// Queues, those of the machine over them.
const Map<PanelTab, List<CompactBlockKind>> initialTabBlocks = {
  PanelTab.health: [
    CompactBlockKind.alerts,
    CompactBlockKind.charts,
    CompactBlockKind.processes,
    CompactBlockKind.devices,
  ],
  PanelTab.explorer: [
    CompactBlockKind.openFiles,
    CompactBlockKind.mainFiles,
    CompactBlockKind.files,
  ],
  PanelTab.source: [
    CompactBlockKind.worktrees,
    CompactBlockKind.changes,
    CompactBlockKind.git,
  ],
  // «порядок блоков: Выпуски, В работе, Бэклог, Отложенные, Архив» (the
  // owner's task 125).
  PanelTab.tracker: [
    CompactBlockKind.trackerReleases,
    CompactBlockKind.trackerWorking,
    CompactBlockKind.trackerBacklog,
    CompactBlockKind.trackerDeferred,
    CompactBlockKind.trackerArchive,
  ],
  // «разовые выше периодических», «для закрытых отдельный блок - Архив» (the
  // owner's task 522).
  PanelTab.routines: [
    CompactBlockKind.trackerRoutineManual,
    CompactBlockKind.trackerRoutineOnce,
    CompactBlockKind.trackerRoutine,
    CompactBlockKind.trackerRoutineArchive,
  ],
  PanelTab.queues: [
    CompactBlockKind.machineLoad,
    CompactBlockKind.loadDesk,
    CompactBlockKind.deviceQueues,
    CompactBlockKind.outsideQueues,
    lastInTab,
  ],
};

/// The blocks under the agents on the left, and those of each tab that
/// holds blocks.
typedef TabBlocks = ({
  List<CompactBlockKind> left,
  Map<PanelTab, List<CompactBlockKind>> tabs,
});

/// [left] and [tabs] as a layout holds them: only blocks a side holds,
/// each once — on the left when it is named there, else in the first tab
/// that names it — the tabs that hold blocks in the order of
/// [PanelTab.values], and every block named nowhere last in its home tab
/// ([PanelTab.homeOf]), in the order of [initialTabBlocks] — but over the
/// Git block when it stands there: its commits have no end, and a block
/// under them is one the owner would never scroll to. So the Changes, new
/// to a layout written before them, come between the worktrees and the Git
/// block, as in a fresh layout. The incidents, new to every layout written
/// before 2026-11-11, come first in their tab, as in a fresh layout: what
/// is open there is what the tab is looked at for. So do the open files,
/// new to every layout written before 2026-11-29: first in the Explorer, by
/// the owner's word. A pair ([blockPartner]) stands side by side wherever
/// the first of it does: the main checkout's files, new to every layout
/// written before 2026-11-30, over the session's. The In progress block,
/// new to every layout written before 2026-12-04, stands over the tracker
/// block wherever it is: a short block under the long one would not be seen
/// till the tracker is scrolled through. The routines by hand and those of one
/// run, new to every layout written before task 522, stand over the periodic
/// ones wherever those are, their archive under them. The Load, new to every
/// layout written before task 606, stands over the runs wherever those are. The
/// Deferred and the Archive, new
/// to every layout written before task 125, stand under the Backlog (the
/// tracker block, [CompactBlockKind.trackerBacklog]) wherever it is; such a layout
/// also has its Releases and In progress put in the order of task 125 over
/// the Backlog, once, when the three stand on one side — the Deferred it
/// does not name is the sign of it ([_trackerInNewOrder]). The project's
/// queues stand last in their tab whatever a layout says ([lastInTab]). None
/// of the rest is to be changed in place.
TabBlocks arrangedBlocks(
  Iterable<CompactBlockKind> left,
  Iterable<MapEntry<PanelTab, Iterable<CompactBlockKind>>> tabs,
) {
  final placed = <CompactBlockKind>{};
  final under = [
    for (final kind in left)
      if (movableBlocks.contains(kind) && placed.add(kind)) kind,
  ];
  final into = <PanelTab, List<CompactBlockKind>>{};
  for (final MapEntry(key: tab, value: blocks) in tabs) {
    if (!tab.holdsBlocks) continue;
    final kept = into.putIfAbsent(tab, () => []);
    for (final kind in blocks) {
      if (movableBlocks.contains(kind) && placed.add(kind)) kept.add(kind);
    }
  }
  if (!placed.contains(CompactBlockKind.trackerDeferred)) {
    _trackerInNewOrder([under, ...into.values]);
  }
  for (final blocks in initialTabBlocks.values) {
    for (final kind in blocks) {
      if (kind == lastInTab || !placed.add(kind)) continue;
      // Under the Backlog, the Archive under the Deferred, wherever they
      // stand.
      final after = switch (kind) {
        CompactBlockKind.trackerDeferred => [CompactBlockKind.trackerBacklog],
        CompactBlockKind.trackerArchive => [
          CompactBlockKind.trackerDeferred,
          CompactBlockKind.trackerBacklog,
        ],
        CompactBlockKind.trackerRoutineArchive => [
          CompactBlockKind.trackerRoutine,
        ],
        _ => const <CompactBlockKind>[],
      };
      final atop = [
        for (final above in after)
          for (final side in [under, ...into.values])
            if (side.contains(above)) (side, above),
      ].firstOrNull;
      if (atop case (final side, final above)) {
        side.insert(side.indexOf(above) + 1, kind);
        continue;
      }
      // Over the session's files, wherever they stand; over the tracker
      // block, wherever it stands; the other routines over the periodic ones;
      // the load over the runs.
      final over = switch (kind) {
        CompactBlockKind.mainFiles => [CompactBlockKind.files],
        CompactBlockKind.trackerWorking ||
        CompactBlockKind.trackerReleases => [CompactBlockKind.trackerBacklog],
        CompactBlockKind.trackerRoutineManual ||
        CompactBlockKind.trackerRoutineOnce => [
          CompactBlockKind.trackerRoutine,
        ],
        CompactBlockKind.machineLoad => [CompactBlockKind.loadDesk],
        _ => const <CompactBlockKind>[],
      };
      final below = [
        for (final anchor in over)
          for (final side in [under, ...into.values])
            if (side.contains(anchor)) (side, anchor),
      ].firstOrNull;
      if (below case (final side, final anchor)) {
        side.insert(side.indexOf(anchor), kind);
        continue;
      }
      final home = into.putIfAbsent(PanelTab.homeOf(kind), () => []);
      if (kind == CompactBlockKind.alerts ||
          kind == CompactBlockKind.openFiles) {
        home.insert(0, kind);
        continue;
      }
      final git = home.indexOf(CompactBlockKind.git);
      home.insert(git < 0 ? home.length : git, kind);
    }
  }
  _keepPairsTogether([under, ...into.values]);
  into.putIfAbsent(PanelTab.homeOf(lastInTab), () => []).add(lastInTab);
  return (
    left: List.unmodifiable(under),
    tabs: Map.unmodifiable({
      for (final tab in PanelTab.values)
        if (tab.holdsBlocks)
          tab: List<CompactBlockKind>.unmodifiable(into[tab] ?? const []),
    }),
  );
}

/// The Releases and In progress put over the Backlog in the order of task
/// 125, «Выпуски, В работе, Бэклог», on the side of [sides] that holds all
/// three; nothing where they stand apart, which the owner chose.
void _trackerInNewOrder(List<List<CompactBlockKind>> sides) {
  const over = [
    CompactBlockKind.trackerReleases,
    CompactBlockKind.trackerWorking,
  ];
  for (final side in sides) {
    if (!side.contains(CompactBlockKind.trackerBacklog) ||
        !over.every(side.contains)) {
      continue;
    }
    side.removeWhere(over.contains);
    side.insertAll(side.indexOf(CompactBlockKind.trackerBacklog), over);
    return;
  }
}

/// [tabs] of a layout written before [moved] had a new home with it out of
/// [home], its tab till then: once ([WindowLayout.fromJson]). On the left or in
/// any other tab it was put by the owner and stays.
Iterable<MapEntry<PanelTab, Iterable<CompactBlockKind>>> blockOutOfTab(
  Iterable<MapEntry<PanelTab, Iterable<CompactBlockKind>>> tabs,
  CompactBlockKind moved, {
  required PanelTab home,
}) => [
  for (final MapEntry(key: tab, value: blocks) in tabs)
    MapEntry(tab, [
      for (final kind in blocks)
        if (tab != home || kind != moved) kind,
    ]),
];

/// Each pair of [blockPartner] in [sides] side by side: the second of it,
/// wherever it stands, taken to the first, on the side of it it stood on.
/// A pair parted only in a layout written before it was one.
void _keepPairsTogether(List<List<CompactBlockKind>> sides) {
  final done = <CompactBlockKind>{};
  for (final side in sides) {
    for (final kind in [...side]) {
      final partner = blockPartner(kind);
      if (partner == null || !done.add(kind) || !done.add(partner)) continue;
      final at = side.indexOf(kind);
      final there = side.indexOf(partner);
      if (there >= 0 && (there - at).abs() == 1) continue;
      final from = sides.firstWhere((other) => other.contains(partner));
      from.remove(partner);
      final first = side.indexOf(kind);
      // Over it when it stood over it on the same side, else under it.
      final over = identical(from, side) && there >= 0 && there < at;
      side.insert(over ? first : first + 1, partner);
    }
  }
}

/// [sides], blocks of a layout written before the tabs top to bottom, each
/// in its home tab ([PanelTab.homeOf]) in the order it stood; the [hidden]
/// ones after the shown, as there is no hiding now. See «Перенос раскладки
/// владельца» in `docs/records/2026-11-06-right-panel-tabs-design.md`.
Map<PanelTab, List<CompactBlockKind>> spreadOverTabs(
  List<CompactBlockKind> sides, {
  required Set<CompactBlockKind> hidden,
}) {
  final tabs = <PanelTab, List<CompactBlockKind>>{};
  for (final hiddenOnes in [false, true]) {
    for (final kind in sides) {
      if (hidden.contains(kind) == hiddenOnes) {
        tabs.putIfAbsent(PanelTab.homeOf(kind), () => []).add(kind);
      }
    }
  }
  return tabs;
}

/// The tabs as a build wrote them, a tab or a block this build does not
/// know dropped; null for a layout written before them, or one whose tabs
/// this build can read none of. A tab said twice has its blocks read as one
/// list ([arrangedBlocks]).
Iterable<MapEntry<PanelTab, Iterable<CompactBlockKind>>>? tabsFromJson(
  Object? stored,
) {
  if (stored is! List) return null;
  final tabs = [
    for (final entry in stored)
      if (entry case {'id': final Object? id, 'blocks': final List names})
        if (panelTabNamed(id) case final tab? when tab.holdsBlocks)
          MapEntry(tab, [for (final name in names) ?movableNamed(name)]),
  ];
  return tabs.isEmpty ? null : tabs;
}

/// The block a side holds named [name], or null for any other name.
CompactBlockKind? movableNamed(Object? name) =>
    switch (compactBlockNamed(name)) {
      final kind? when movableBlocks.contains(kind) => kind,
      _ => null,
    };
