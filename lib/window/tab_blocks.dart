import '../panel/block_arrangement.dart';
import 'panel_tab.dart';

/// The blocks carried between the panels of the window, as
/// `WindowLayout.movable` keeps them. The agents are not among them: they are
/// the first thing on the left, always, and the left side stands always. Nor
/// are the project's queues ([projectQueues]). A stored layout that names a
/// block no longer among them — the Sleep line, which stood under the agents
/// until 2026-11-11 — loses the name on the next read, as it would any name it
/// does not know. The incidents are among them since that day: they stood over
/// the agents, carried nowhere, until the owner's word «происшествия из панели
/// агентов перенеси отдельным блоком в Здоровье. блок можно как и другие
/// переносить и разворачивать». See
/// `docs/records/2026-11-06-right-panel-tabs-design.md`.
final List<CompactBlockKind> movableBlocks = List.unmodifiable([
  for (final kind in CompactBlockKind.values)
    if (!kind.isChartRow && !blockIsPinned(kind)) kind,
]);

/// The block that is carried nowhere: the queues of the project, a heading over
/// a block for each. The owner's words of 2026-12-28 (task 598): «общие очереди
/// машины надо наверх», «очереди проекта сделать как сейчас агенты»,
/// «перемещать очереди на другую вкладку не надо». They are put on any panel,
/// and taken off one, by its menu (task 662, his answer of 2027-01-02). The
/// other blocks are carried over them and under: they stood the last on their
/// panel whatever it held until his word of 2027-01-02, «почему-то нельзя
/// перенести блок ниже очередей проекта».
const CompactBlockKind projectQueues = CompactBlockKind.queues;

/// The blocks a panel can hold, all the owner puts on one and takes off it by
/// its menu (task 662): [movableBlocks] and [projectQueues].
final List<CompactBlockKind> panelBlocks = List.unmodifiable([
  for (final kind in CompactBlockKind.values)
    if (kind == projectQueues || movableBlocks.contains(kind)) kind,
]);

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
    CompactBlockKind.trackerRoutineEvent,
    CompactBlockKind.trackerRoutineArchive,
  ],
  PanelTab.queues: [
    CompactBlockKind.machineLoad,
    CompactBlockKind.loadDesk,
    CompactBlockKind.deviceQueues,
    CompactBlockKind.outsideQueues,
    projectQueues,
  ],
};

/// The blocks under the agents on the left, and those of each panel of the
/// right side that holds blocks, the panels in the order of their column.
typedef TabBlocks = ({
  List<CompactBlockKind> left,
  Map<SidePanel, List<CompactBlockKind>> tabs,
});

/// [left] and [tabs] as a layout holds them ([tidyBlocks]), and every block
/// that stands on none of them and is not [off] put where a block new to this
/// build goes: in its home tab ([PanelTab.homeOf]), or by the block it belongs
/// with. A block may stand on any number of panels, or, once the owner took it
/// off the last, on none (task 662): [off] is what tells such a one from a new
/// one.
///
/// New blocks go last in their home tab, in the order of [initialTabBlocks] —
/// but over the Git block when it stands there, whose commits have no end, and
/// over the project's queues. The incidents and the open files go first in
/// theirs: what is open there is what the tab is looked at for. The main
/// checkout's files go over the session's ([blockPartner]), In progress and the
/// Releases over the Backlog, the Deferred under it and the Archive under the
/// Deferred, the routines by hand and of one run over the periodic ones, those
/// on events under them and the archive under those, the Load over the runs:
/// wherever those stand, in the home tab first ([_anchored]).
TabBlocks arrangedBlocks(
  Iterable<CompactBlockKind> left,
  Iterable<MapEntry<SidePanel, Iterable<CompactBlockKind>>> tabs, {
  Set<CompactBlockKind> off = const {},
}) {
  final sides = _sidesOf(left, tabs, of: panelBlocks);
  _putNew(sides.left, sides.tabs, off: off);
  return tidyBlocks(sides.left, sides.tabs);
}

/// [left] and [tabs] of a layout written while each block stood in one place,
/// before version 6, as [arrangedBlocks] holds them: a block named twice stands
/// where it is named first, the left before the tabs; the project's queues
/// stand in their own tab whatever it says. A layout that does not name the
/// Deferred, written before task 125, has its Releases and In progress put in
/// the order of that task over the Backlog, once, when the three stand on one
/// side ([_trackerInNewOrder]); and a pair written before it was one is brought
/// together across the sides.
TabBlocks arrangedOnce(
  Iterable<CompactBlockKind> left,
  Iterable<MapEntry<SidePanel, Iterable<CompactBlockKind>>> tabs,
) {
  final sides = _sidesOf(left, tabs, of: movableBlocks, once: true);
  final all = [sides.left, ...sides.tabs.values];
  if (!all.any((side) => side.contains(CompactBlockKind.trackerDeferred))) {
    _trackerInNewOrder(all);
  }
  _putNew(sides.left, sides.tabs, off: const {});
  _keepPairsTogether([sides.left, ...sides.tabs.values]);
  return tidyBlocks(sides.left, sides.tabs);
}

/// [left] and [tabs] with what holds on every panel: only blocks a panel can
/// hold, each once on it; a pair ([blockPartner]) side by side; the tabs that
/// hold blocks, all of them ([panelsInOrder]). Nothing is put on a panel here: a
/// block that stands nowhere was taken off by the owner.
TabBlocks tidyBlocks(
  Iterable<CompactBlockKind> left,
  Map<SidePanel, Iterable<CompactBlockKind>> tabs,
) {
  List<CompactBlockKind> tidy(Iterable<CompactBlockKind> blocks) {
    final side = [
      for (final kind in {...blocks})
        if (panelBlocks.contains(kind)) kind,
    ];
    _keepPairsTogether([side]);
    return List.unmodifiable(side);
  }

  return (
    left: tidy(left),
    tabs: Map.unmodifiable({
      for (final panel in panelsInOrder(tabs.keys))
        panel: tidy(tabs[panel] ?? const []),
    }),
  );
}

/// [panels] in their order, which is that of the buttons (task 663), those that
/// hold blocks, with every tab among them: one that is not, new to this build,
/// goes under the nearest of those before it in [PanelTab.values], or first with
/// none.
List<SidePanel> panelsInOrder(Iterable<SidePanel> panels) {
  final order = [
    for (final panel in {...panels})
      if (panel.holdsBlocks) panel,
  ];
  for (final tab in PanelTab.values) {
    if (!tab.holdsBlocks || order.contains(tab)) continue;
    final over = PanelTab.values
        .take(tab.index)
        .toList()
        .reversed
        .where(order.contains)
        .firstOrNull;
    order.insert(over == null ? 0 : order.indexOf(over) + 1, tab);
  }
  return order;
}

/// The stored sides as lists to change, a tab said twice read as one list, with
/// only the blocks [of], each once on a side, or once on all of them.
TabBlocks _sidesOf(
  Iterable<CompactBlockKind> leftward,
  Iterable<MapEntry<SidePanel, Iterable<CompactBlockKind>>> panels, {
  required List<CompactBlockKind> of,
  bool once = false,
}) {
  final placed = <CompactBlockKind>{};
  void add(List<CompactBlockKind> side, Iterable<CompactBlockKind> blocks) {
    for (final kind in blocks) {
      if (!of.contains(kind)) continue;
      if (once ? placed.add(kind) : !side.contains(kind)) side.add(kind);
    }
  }

  final left = <CompactBlockKind>[];
  add(left, leftward);
  final tabs = [...panels];
  // Every tab from the start: one that gets its first block later would come
  // last.
  final into = <SidePanel, List<CompactBlockKind>>{
    for (final panel in panelsInOrder(tabs.map((entry) => entry.key)))
      panel: [],
  };
  for (final MapEntry(key: panel, value: blocks) in tabs) {
    if (into[panel] case final side?) add(side, blocks);
  }
  return (left: left, tabs: into);
}

/// Every block on no side and not [off] put where a new one goes: see
/// [arrangedBlocks].
void _putNew(
  List<CompactBlockKind> left,
  Map<SidePanel, List<CompactBlockKind>> tabs, {
  required Set<CompactBlockKind> off,
}) {
  final placed = {...off, ...left, for (final side in tabs.values) ...side};
  for (final kind in initialTabBlocks.values.expand((blocks) => blocks)) {
    if (!placed.add(kind) || _anchored(kind, left, tabs)) continue;
    final home = tabs.putIfAbsent(PanelTab.homeOf(kind), () => []);
    if (kind == CompactBlockKind.alerts || kind == CompactBlockKind.openFiles) {
      home.insert(0, kind);
      continue;
    }
    final endless = kind == projectQueues
        ? -1
        : home.indexWhere(
            (block) => block == CompactBlockKind.git || block == projectQueues,
          );
    home.insert(endless < 0 ? home.length : endless, kind);
  }
}

/// Puts [kind], new to a layout, by the block it belongs with, and says whether
/// there was one: in its home tab when that block stands there, else on the
/// left, else in the first tab that holds it.
bool _anchored(
  CompactBlockKind kind,
  List<CompactBlockKind> left,
  Map<SidePanel, List<CompactBlockKind>> tabs,
) {
  final (:under, :over) = switch (kind) {
    CompactBlockKind.trackerDeferred => (
      under: [CompactBlockKind.trackerBacklog],
      over: const <CompactBlockKind>[],
    ),
    CompactBlockKind.trackerArchive => (
      under: [
        CompactBlockKind.trackerDeferred,
        CompactBlockKind.trackerBacklog,
      ],
      over: const <CompactBlockKind>[],
    ),
    CompactBlockKind.trackerRoutineEvent => (
      under: [CompactBlockKind.trackerRoutine],
      over: const <CompactBlockKind>[],
    ),
    CompactBlockKind.trackerRoutineArchive => (
      under: [
        CompactBlockKind.trackerRoutineEvent,
        CompactBlockKind.trackerRoutine,
      ],
      over: const <CompactBlockKind>[],
    ),
    CompactBlockKind.mainFiles => (
      under: const <CompactBlockKind>[],
      over: [CompactBlockKind.files],
    ),
    CompactBlockKind.trackerWorking || CompactBlockKind.trackerReleases => (
      under: const <CompactBlockKind>[],
      over: [CompactBlockKind.trackerBacklog],
    ),
    CompactBlockKind.trackerRoutineManual ||
    CompactBlockKind.trackerRoutineOnce => (
      under: const <CompactBlockKind>[],
      over: [CompactBlockKind.trackerRoutine],
    ),
    CompactBlockKind.machineLoad => (
      under: const <CompactBlockKind>[],
      over: [CompactBlockKind.loadDesk],
    ),
    _ => (under: const <CompactBlockKind>[], over: const <CompactBlockKind>[]),
  };
  final sides = [?tabs[PanelTab.homeOf(kind)], left, ...tabs.values];
  for (final (anchors, after) in [(under, 1), (over, 0)]) {
    for (final anchor in anchors) {
      for (final side in sides) {
        final at = side.indexOf(anchor);
        if (at < 0) continue;
        side.insert(at + after, kind);
        return true;
      }
    }
  }
  return false;
}

/// Where [kind] goes on [home], its home tab, which does not hold it: under the
/// last of the blocks that come before it in a fresh layout
/// ([initialTabBlocks]), first with none of them there.
int freshPlace(List<CompactBlockKind> home, CompactBlockKind kind) {
  final fresh = initialTabBlocks[PanelTab.homeOf(kind)] ?? const [];
  final before = fresh.take(fresh.indexOf(kind).clamp(0, fresh.length));
  return home.lastIndexWhere(before.contains) + 1;
}

/// [blocks] with [kind], not among them, put on that panel by its menu: beside
/// its partner, the main checkout's files over the session's; else where a
/// fresh layout has it on its [home] tab; else last ([placeLast]).
List<CompactBlockKind> withBlockPut(
  List<CompactBlockKind> blocks,
  CompactBlockKind kind, {
  required bool home,
}) {
  final partner = blockPartner(kind);
  final beside = partner == null ? -1 : blocks.indexOf(partner);
  final at = kind == projectQueues
      ? blocks.length
      : beside >= 0
      ? (kind == CompactBlockKind.mainFiles ? beside : beside + 1)
      : home
      ? freshPlace(blocks, kind)
      : placeLast(blocks);
  return [...blocks]..insert(at, kind);
}

/// Where a block goes last on a panel of [blocks] when the owner did not point
/// at a place: over the project's queues when they end it, as on a fresh Queues
/// tab; under whatever he put under them.
int placeLast(List<CompactBlockKind> blocks) =>
    blocks.isNotEmpty && blocks.last == projectQueues
    ? blocks.length - 1
    : blocks.length;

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
Iterable<MapEntry<SidePanel, Iterable<CompactBlockKind>>> blockOutOfTab(
  Iterable<MapEntry<SidePanel, Iterable<CompactBlockKind>>> tabs,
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
/// wherever on them it stands, taken to the first, on the side of it it stood
/// on. A block whose partner is on none of them stays alone.
void _keepPairsTogether(List<List<CompactBlockKind>> sides) {
  final done = <CompactBlockKind>{};
  for (final side in sides) {
    for (final kind in [...side]) {
      final partner = blockPartner(kind);
      if (partner == null || !done.add(kind) || !done.add(partner)) continue;
      final at = side.indexOf(kind);
      final there = side.indexOf(partner);
      if (there >= 0 && (there - at).abs() == 1) continue;
      final from = sides.where((other) => other.contains(partner)).firstOrNull;
      if (from == null) continue;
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

/// The block a panel can hold named [name], or null for any other name.
CompactBlockKind? panelBlockNamed(Object? name) =>
    switch (compactBlockNamed(name)) {
      final kind? when panelBlocks.contains(kind) => kind,
      _ => null,
    };

/// The block carried between the panels named [name], or null for any other
/// name.
CompactBlockKind? movableNamed(Object? name) =>
    switch (compactBlockNamed(name)) {
      final kind? when movableBlocks.contains(kind) => kind,
      _ => null,
    };
