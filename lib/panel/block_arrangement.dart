import '../app/dashboard_section.dart';
import '../core/model/settings.dart';
import '../core/platform/system_parts.dart';
import '../l10n/app_localizations.dart';
import 'blocks/agent_marks.dart';

/// Charts are content selected inside a row, independent of panel block order.
enum PanelChartKind {
  processor(DashboardAnchor.processor),
  memory(DashboardAnchor.memory),
  network(DashboardAnchor.network),
  swap(DashboardAnchor.swap),
  lid(DashboardAnchor.lid),
  thermal(DashboardAnchor.thermal);

  const PanelChartKind(this.anchor);
  final DashboardAnchor anchor;

  static PanelChartKind? named(String? id) {
    for (final kind in values) {
      if (kind.name == id) return kind;
    }
    return null;
  }

  /// Whether the window draws it on the system it answers: on Linux the
  /// helper does not read the lid yet (task 421). A layout keeps a hidden
  /// chart; it is drawn as none.
  bool get shown => switch (this) {
    lid => lidShown,
    processor || memory || network || swap || thermal => true,
  };

  /// The chart [id] names, if the window draws it here.
  static PanelChartKind? shownNamed(String? id) => switch (named(id)) {
    final kind? when kind.shown => kind,
    _ => null,
  };

  String label(AppLocalizations words) => switch (this) {
    PanelChartKind.processor => words.blockProcessor,
    PanelChartKind.memory => words.tileMemory,
    PanelChartKind.network => words.machineRowNetwork,
    PanelChartKind.swap => words.machineRowSwap,
    PanelChartKind.lid => words.machineRowLid,
    PanelChartKind.thermal => words.machineRowThermal,
  };
}

/// The parts of the panel the owner can fold away, by the name the settings
/// carry.
///
/// Milder than hiding a block: what is folded keeps its place and its heading,
/// says how many rows it is holding, and opens again on the same press. The
/// names travel through the helper, which stores them and reads none of them, so
/// they are written out here once rather than spelled at each press.
///
/// The folders of the agents block fold too, each under a name made of its path
/// — `agentsFolderFold` — which no list of kinds could hold.
///
/// The charts block's sizes were folds here too, `charts` and
/// `charts_clockless`, until it took one size by the owner's word of
/// 2026-11-06. Settings that still name them are left alone and read by no
/// one.
enum PanelFold {
  /// The sessions the owner told the panel to stop watching, hidden: folded,
  /// they leave the agents block whole, and open, each stands by its name in
  /// its own section. They are his own work and none of them is asking him for
  /// anything — which is what he said by muting them.
  ///
  /// The name is older than its meaning. Until 2026-10-12 they stood under a
  /// heading of their own and this folded the heading; a name renamed would
  /// read as the owner never having chosen anything.
  agentsNotWatched('agents_not_watched'),

  // `agents_at_work`, which put the sessions at work away on top of this one —
  // the third view of the agents block from 2026-10-14 — went with that view
  // on 2026-11-09, by the owner's word «убери третий вид». A panel that saved
  // it reads as one with [agentsNotWatched] alone.

  /// The sessions a program started rather than the owner. Nobody is waiting
  /// for him in them either.
  agentsByProgram('agents_by_program');

  const PanelFold(this.id);

  /// What the settings call it. Stable: a fold renamed would read as the owner
  /// never having folded anything.
  final String id;

  /// What the panel calls it, beside the arrow that folds it. One catalogue
  /// with the blocks below, because a second name for the same thing is a
  /// second thing to keep in step.
  String label(AppLocalizations words) => switch (this) {
    PanelFold.agentsNotWatched => words.compactFoldNotWatched,
    PanelFold.agentsByProgram => words.compactFoldByProgram,
  };
}

/// Whether the block of [kind] is a heading over sections of its own rather
/// than a block like the rest: the agents, first on the left, and the queues
/// of the project. It is carried nowhere, folds only by its sections, wears no
/// colour but theirs and is never the tall one of its side.
bool blockIsPinned(CompactBlockKind kind) =>
    kind == CompactBlockKind.agents || kind == CompactBlockKind.queues;

/// The name a whole block of [kind] is folded under in the settings, beside
/// the [PanelFold]s: `block:` and the kind's own name, which is as stable as
/// the arrangement that carries it. See `BlockFold`.
///
/// The main checkout's files stand folded until the owner opens them, as
/// they did as the second root of one tree: «основную ветку помести
/// свёрнутой наверх» (the owner, 2026-11-29). Nothing is folded until he
/// folds it in the settings, so theirs is kept under the name of its
/// opening: see [blockFolded] and [blockFoldsAsked].
String blockFold(CompactBlockKind kind) => switch (kind) {
  CompactBlockKind.mainFiles => 'block:${kind.name}.open',
  _ => 'block:${kind.name}',
};

/// Whether the block of [kind] stands folded, by [folded], the settings'
/// folds: see [blockFold].
bool blockFolded(Iterable<String> folded, CompactBlockKind kind) =>
    (folded.contains(blockFold(kind)) ||
        folded.contains(_blockFoldsBefore[kind])) !=
    _foldedFirst(kind);

/// The folds to ask of the helper for the block of [kind] to stand
/// [folded]: its own, see [blockFold], and the one a build before kept it
/// under, let go: kept, it would fold the block again.
List<({String name, bool folded})> blockFoldsAsked(
  CompactBlockKind kind, {
  required bool folded,
}) => [
  (name: blockFold(kind), folded: folded != _foldedFirst(kind)),
  if (_blockFoldsBefore[kind] case final before?) (name: before, folded: false),
];

/// The folds blocks were kept under by builds before their names changed:
/// the routines' was the periodic tasks' (task 393), the Backlog's was To
/// Do's (task 584). Read as the block's own, let go with it.
const _blockFoldsBefore = {
  CompactBlockKind.trackerRoutine: 'block:trackerPeriodic',
  CompactBlockKind.trackerBacklog: 'block:todo',
};

bool _foldedFirst(CompactBlockKind kind) => kind == CompactBlockKind.mainFiles;

/// Whether the block of [kind] is about the project in the centre, and so
/// stands folded or open as the owner left it in that project, wherever it
/// is carried; not the machine's, which stand the same whatever the centre
/// shows (task 521).
bool blockOfProject(CompactBlockKind kind) => switch (kind) {
  CompactBlockKind.trackerBacklog ||
  CompactBlockKind.worktrees ||
  CompactBlockKind.changes ||
  CompactBlockKind.git ||
  CompactBlockKind.files ||
  CompactBlockKind.openFiles ||
  CompactBlockKind.mainFiles ||
  CompactBlockKind.trackerWorking ||
  CompactBlockKind.trackerRoutineManual ||
  CompactBlockKind.trackerRoutineOnce ||
  CompactBlockKind.trackerRoutineEvent ||
  CompactBlockKind.trackerRoutine ||
  CompactBlockKind.trackerRoutineArchive ||
  CompactBlockKind.queues ||
  CompactBlockKind.trackerReleases ||
  CompactBlockKind.trackerDeferred ||
  CompactBlockKind.trackerArchive => true,
  CompactBlockKind.charts ||
  CompactBlockKind.charts1 ||
  CompactBlockKind.charts2 ||
  CompactBlockKind.charts3 ||
  CompactBlockKind.charts4 ||
  CompactBlockKind.charts5 ||
  CompactBlockKind.charts6 ||
  CompactBlockKind.agents ||
  CompactBlockKind.alerts ||
  CompactBlockKind.processes ||
  CompactBlockKind.devices ||
  CompactBlockKind.machineLoad ||
  CompactBlockKind.loadDesk ||
  CompactBlockKind.deviceQueues ||
  CompactBlockKind.outsideQueues => false,
};

/// The block that goes with [kind] wherever it is carried, the two always
/// side by side, in the order the owner puts them in: the files of the
/// main checkout and of the session's. The owner's word of 2026-11-30,
/// «при перемещении на другую вкладку любого из них перемещаются всегда
/// оба. но можно поменять порядок между ними». Null for a block alone.
CompactBlockKind? blockPartner(CompactBlockKind kind) => switch (kind) {
  CompactBlockKind.files => CompactBlockKind.mainFiles,
  CompactBlockKind.mainFiles => CompactBlockKind.files,
  _ => null,
};

/// The sign before the name of a block that folds, as a folder's stands
/// before a section's: each block its own, by the owner's word of
/// 2026-11-09, «добавь блокам значки по примеру разделов агентов, только
/// каждому собственные». None for a block with no heading of that kind.
AgentSign? blockSign(CompactBlockKind kind) => switch (kind) {
  // The status bar's sign for what is open, since the incidents fold as a
  // block of Health (2026-11-11).
  CompactBlockKind.alerts => AgentSign.warning,
  CompactBlockKind.charts => AgentSign.chart,
  CompactBlockKind.processes => AgentSign.chip,
  CompactBlockKind.devices => AgentSign.phone,
  CompactBlockKind.trackerBacklog => AgentSign.checklist,
  CompactBlockKind.worktrees => AgentSign.tree,
  CompactBlockKind.changes => AgentSign.plusMinus,
  CompactBlockKind.git => AgentSign.branch,
  CompactBlockKind.files => AgentSign.folder,
  CompactBlockKind.openFiles => AgentSign.copy,
  CompactBlockKind.trackerWorking => AgentSign.play,
  CompactBlockKind.trackerReleases => AgentSign.tag,
  CompactBlockKind.trackerRoutineManual => AgentSign.person,
  CompactBlockKind.trackerRoutineOnce => AgentSign.alarm,
  CompactBlockKind.trackerRoutineEvent => AgentSign.bolt,
  CompactBlockKind.trackerRoutine => AgentSign.repeat,
  // The tick without the ring of the tasks' archive.
  CompactBlockKind.trackerRoutineArchive => AgentSign.tick,
  CompactBlockKind.trackerDeferred => AgentSign.pauseRing,
  CompactBlockKind.trackerArchive => AgentSign.tickRing,
  CompactBlockKind.mainFiles => AgentSign.folder,
  CompactBlockKind.loadDesk => AgentSign.gauge,
  CompactBlockKind.machineLoad => AgentSign.bars,
  CompactBlockKind.queues => AgentSign.queue,
  // The padlock a leased phone wears everywhere.
  CompactBlockKind.deviceQueues => AgentSign.padlockSolid,
  // The projects' queues' sign: it stands on no heading beside it.
  CompactBlockKind.outsideQueues => AgentSign.queue,
  _ => null,
};

/// Movable panel blocks. Chart row numbers are stable identities, not positions.
enum CompactBlockKind {
  /// Every chart row the owner has turned on, in one block.
  ///
  /// One block rather than six, by his word of 2026-09-22: six blocks of one
  /// chart each were six headings, six paddings and six places in his
  /// arrangement for one thing he thinks of as one thing. The rows below are
  /// its contents now — they keep their identities and their slots, and they
  /// are arranged in their own card of the settings rather than among the
  /// blocks.
  charts(DashboardSection.overview),
  charts1(),
  charts2(),
  charts3(),
  charts4(),
  charts5(),
  charts6(),
  agents(),
  alerts(DashboardSection.alerts),
  processes(),

  /// What adb sees. It has no page in the big window, so it names no section
  /// — what the row cannot say, its card says.
  devices(),

  /// The open items of the task file of the project whose console is shown.
  /// Last by declaration, which is where a new block starts in the panel
  /// until the owner moves it; no page in the big window either.
  trackerBacklog(),

  /// The worktrees of the same project, as `git worktree list` names them:
  /// first in the Source Control tab by default. See
  /// `docs/records/2026-11-05-worktrees-block-design.md`.
  worktrees(),

  /// The changed paths of the checkout the console's session is in, all of
  /// them: between the worktrees and the Git block by default. Out of the
  /// Git block by the owner's word of 2026-11-09, «в панели Git вынеси
  /// изменения отдельным блоком».
  changes(),

  /// The checkout the console's session is in, in depth: under the
  /// worktrees in the Source Control tab by default. See
  /// `docs/records/2026-11-06-git-block-design.md`.
  git(),

  /// The files of the checkout the console's session is in, as a tree: the
  /// Explorer tab's. See `docs/records/2026-11-29-explorer-design.md`.
  files(),

  /// The files open in tabs beside the console in the centre, as VS Code's
  /// Open Editors: first in the Explorer tab, by the owner's word of
  /// 2026-11-29, «добавь во вкладку файлов блок открытых файлов. первым
  /// блоком».
  openFiles(),

  /// The files of the project's main checkout, beside [files] while the
  /// session works in a worktree, and nothing while it works in the main
  /// checkout itself: the owner's word of 2026-11-30, «сделай основную ветку
  /// и текущую отдельными блоками». The two are a pair: see [blockPartner].
  mainFiles(),

  /// The tasks at work of the console's project and the epics and releases
  /// waiting at a gate, over the tracker block in the Tracker tab (task 82).
  /// See `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`.
  trackerWorking(),

  /// The periodic routines of the console's project, in the Routines tab (task
  /// 84; the other routines stand in blocks of their own since task 522). See
  /// `docs/records/2026-12-13-periodic-tasks-design.md`.
  trackerRoutine(),

  /// The releases of the console's project, open and, chosen, closed, first
  /// in the Tracker tab, over In progress (tasks 82 and 125).
  trackerReleases(),

  /// The deferred tasks of the console's project, under the Backlog in the
  /// Tracker tab (task 125). See
  /// `docs/records/2026-12-05-tracker-tab-rework-design.md`.
  trackerDeferred(),

  /// The closed tasks of the console's project, archived or not yet, under
  /// the Deferred in the Tracker tab (task 125).
  trackerArchive(),

  /// The heavy runs the helper's load desk hands places to, under the
  /// project's queues in the Queues tab (tasks 151 and 547): who holds a place, who waits, the hold
  /// and the stop. No page in the big window.
  loadDesk(),

  /// The routines of the console's project that run only when started, first
  /// in the Routines tab: the owner's word of 2026-12-26, «сделай отдельными
  /// блоками. у каждого блока своя кнопка +» (task 522). See
  /// `docs/records/2026-12-26-manual-routine-design.md`.
  trackerRoutineManual(),

  /// Its routines of one run, over the periodic ones (task 522).
  trackerRoutineOnce(),

  /// Its closed routines, last in the Routines tab (task 522).
  trackerRoutineArchive(),

  /// The queues of the console's project, first in the Queues tab (task 544).
  queues(),

  /// The phones, emulators and simulators somebody holds, each with who waits
  /// for it, last in the Queues tab (task 547).
  deviceQueues(),

  /// The queues other programs keep and saqlume shows by a command of the
  /// owner's (task 604), under the device queues.
  outsideQueues(),

  /// Everything in saqlume that loads this machine, first in the Queues tab
  /// (task 606). See `docs/records/2026-12-29-load-block-design.md`.
  machineLoad(),

  /// The routines of the console's project that run when something happens,
  /// under the periodic ones in the Routines tab (task 383). See
  /// `docs/records/2027-01-02-routine-events-design.md`.
  trackerRoutineEvent();

  const CompactBlockKind([this.section]);
  final DashboardSection? section;

  int? get chartRowNumber => switch (this) {
    charts1 => 1,
    charts2 => 2,
    charts3 => 3,
    charts4 => 4,
    charts5 => 5,
    charts6 => 6,
    _ => null,
  };

  /// Whether this is a row inside the charts block rather than a block of the
  /// panel. The two are arranged apart and drawn apart.
  bool get isChartRow => chartRowNumber != null;

  String label(AppLocalizations words) => switch (this) {
    CompactBlockKind.charts => words.blockCharts,
    CompactBlockKind.agents => words.sectionAgents,
    CompactBlockKind.alerts => words.sectionAlerts,
    CompactBlockKind.processes => words.blockProcesses,
    CompactBlockKind.devices => words.blockDevices,
    CompactBlockKind.trackerBacklog => words.trackerShelfBlock('backlog'),
    CompactBlockKind.worktrees => words.blockWorktrees,
    CompactBlockKind.changes => words.blockChanges,
    CompactBlockKind.git => words.blockGit,
    CompactBlockKind.files => words.blockFiles,
    CompactBlockKind.openFiles => words.blockOpenFiles,
    CompactBlockKind.trackerWorking => words.blockTrackerWorking,
    CompactBlockKind.trackerReleases => words.blockTrackerReleases,
    CompactBlockKind.trackerRoutineManual => words.trackerRoutineBlock(
      'manualAway',
    ),
    CompactBlockKind.trackerRoutineOnce => words.trackerRoutineBlock(
      'onceAway',
    ),
    CompactBlockKind.trackerRoutineEvent => words.trackerRoutineBlock(
      'eventAway',
    ),
    CompactBlockKind.trackerRoutine => words.trackerRoutineBlock(
      'periodicAway',
    ),
    CompactBlockKind.trackerRoutineArchive => words.trackerRoutineBlock(
      'archiveAway',
    ),
    CompactBlockKind.trackerDeferred => words.trackerShelfBlock('deferred'),
    CompactBlockKind.trackerArchive => words.trackerShelfBlock('archiveAway'),
    CompactBlockKind.mainFiles => words.blockMainFiles,
    CompactBlockKind.machineLoad => words.blockMachineLoad,
    CompactBlockKind.loadDesk => words.blockLoadDesk,
    CompactBlockKind.queues => words.blockQueues,
    CompactBlockKind.deviceQueues => words.blockDeviceQueues,
    CompactBlockKind.outsideQueues => words.blockOutsideQueues,
    _ => words.compactChartsRow(chartRowNumber!),
  };
}

const compactBlockOrder = CompactBlockKind.values;

CompactChartChoice? defaultCharts(CompactBlockKind kind) => switch (kind) {
  CompactBlockKind.charts1 => const CompactChartChoice(
    left: 'processor',
    right: 'memory',
  ),
  CompactBlockKind.charts2 => const CompactChartChoice(
    left: 'network',
    right: 'swap',
  ),
  CompactBlockKind.charts3 => const CompactChartChoice(
    left: 'lid',
    right: 'thermal',
  ),
  CompactBlockKind.charts4 ||
  CompactBlockKind.charts5 ||
  CompactBlockKind.charts6 => const CompactChartChoice(),
  _ => null,
};

CompactBlockKind? _kindNamed(String id) => compactBlockNamed(id);

/// The block named [name] in the settings, under its name or one a build
/// before wrote: the routines were the periodic tasks (task 393), the Backlog
/// was To Do (task 584). Null for a name this build does not know.
CompactBlockKind? compactBlockNamed(Object? name) {
  for (final kind in compactBlockOrder) {
    if (kind.name == name) return kind;
  }
  return _blocksNamedBefore[name];
}

/// The names of blocks a build before wrote, read as the blocks they are
/// now: see [compactBlockNamed].
const _blocksNamedBefore = {
  'trackerPeriodic': CompactBlockKind.trackerRoutine,
  'todo': CompactBlockKind.trackerBacklog,
};

// Retired chart blocks are replaced by the six new rows on first read. They
// must not return as unknown blocks on the next settings write.
const _retiredBlocks = {
  'overview',
  'machine',
  'processor',
  'memory',
  'network',
  'swap',
  'lid',
  'thermal',
};

/// [to] is the final index supplied by ReorderableListView.onReorderItem.
List<CompactBlockChoice> moveCompactBlock(
  List<CompactBlockChoice> rows,
  int from,
  int to,
) {
  final result = [...rows];
  result.insert(to, result.removeAt(from));
  return result;
}

sealed class BlockPlacement {
  const BlockPlacement();
}

/// Above everything the owner arranged. Several of them keep the order they are
/// declared in.
final class PanelTop extends BlockPlacement {
  const PanelTop();
}

/// Under everything he arranged.
final class PanelBottom extends BlockPlacement {
  const PanelBottom();
}

/// Directly above [anchor] — and not shown at all when [anchor] is not.
///
/// A block that names another has nothing to say without it: it is placed by
/// where that one stands, and with that one gone there is no such place. This
/// governs the block's *default* placement only. A block the owner has named in
/// his own list is his to show, anchor or no anchor.
final class AboveBlock extends BlockPlacement {
  const AboveBlock(this.anchor);

  final CompactBlockKind anchor;
}

/// Directly under [anchor], and gone with it — the twin of [AboveBlock].
final class BelowBlock extends BlockPlacement {
  const BelowBlock(this.anchor);

  final CompactBlockKind anchor;
}

BlockPlacement declaredPlacement(CompactBlockKind kind) => switch (kind) {
  // The agents' last line, by the owner's word of 2026-10-19: «блок Сон
  // сделай привязанным к блоку Агентов». It stood above everything before.
  CompactBlockKind.charts => const AboveBlock(CompactBlockKind.agents),
  // Not a place in the panel: a chart row is drawn inside the charts block
  // wherever that stands. It is where the row lands in the owner's list, which
  // is what keeps the six of them together in the card that arranges them.
  CompactBlockKind.charts1 ||
  CompactBlockKind.charts2 ||
  CompactBlockKind.charts3 ||
  CompactBlockKind.charts4 ||
  CompactBlockKind.charts5 ||
  CompactBlockKind.charts6 => const AboveBlock(CompactBlockKind.charts),
  _ => const PanelBottom(),
};

/// The blocks of the panel in the owner's order, chart rows left out: those are
/// the charts block's contents rather than blocks of their own.
///
/// Visibility is independent of the placement anchor: hiding agents does not
/// hide the charts. Missing rows first receive their declared position.
List<CompactBlockChoice> arrangedBlockRows(List<CompactBlockChoice>? chosen) =>
    [
      for (final row in arrangedRows(chosen))
        if (!_kindNamed(row.id)!.isChartRow) row,
    ];

/// The rows of the charts block in the owner's order, the hidden ones included:
/// the card that arranges them shows every row there is, and the block draws the
/// ones he turned on.
List<CompactBlockChoice> arrangedChartRows(List<CompactBlockChoice>? chosen) =>
    [
      for (final row in arrangedRows(chosen))
        if (_kindNamed(row.id)!.isChartRow) row,
    ];

/// The two arrangements written back as one setting: his blocks in the order he
/// put them, then the rows of the charts block in theirs.
///
/// Two lists on one field, because they are edited in two cards and read by two
/// readers. Keeping each in its own run is what lets one be reordered without
/// arithmetic about the other, and the panel reads the blocks in order whatever
/// follows them.
List<CompactBlockChoice> withArrangement({
  required List<CompactBlockChoice> blocks,
  required List<CompactBlockChoice> chartRows,
}) => [...blocks, ...chartRows];

List<CompactBlockKind> placeUnnamed(
  List<CompactBlockKind> standing,
  Iterable<CompactBlockKind> unnamed, {
  required bool dropWhenAnchorMissing,
  BlockPlacement Function(CompactBlockKind) placementOf = declaredPlacement,
}) {
  final placed = [...standing];
  final anchored = <CompactBlockKind>[];
  var top = 0;
  for (final kind in unnamed) {
    switch (placementOf(kind)) {
      case PanelTop():
        placed.insert(top++, kind);
      case PanelBottom():
        placed.add(kind);
      case AboveBlock() || BelowBlock():
        anchored.add(kind);
    }
  }
  // In passes, because one anchored block may hang off another. Stopping when a
  // pass places nothing leaves exactly the blocks whose anchors are not there.
  for (var moved = true; moved && anchored.isNotEmpty;) {
    moved = false;
    for (final kind in [...anchored]) {
      final placement = placementOf(kind);
      final anchor = switch (placement) {
        AboveBlock(:final anchor) || BelowBlock(:final anchor) => anchor,
        _ => null,
      };
      final at = anchor == null ? -1 : placed.indexOf(anchor);
      if (at < 0) continue;
      placed.insert(placement is AboveBlock ? at : at + 1, kind);
      anchored.remove(kind);
      moved = true;
    }
  }
  if (!dropWhenAnchorMissing) placed.addAll(anchored);
  return placed;
}

/// Every known block, including hidden rows, in the owner's order. Defaults
/// fill only absent blocks/slots; explicit empty slots survive every read.
List<CompactBlockChoice> arrangedRows(List<CompactBlockChoice>? chosen) {
  final choices = <CompactBlockKind, CompactBlockChoice>{};
  for (final row in chosen ?? const <CompactBlockChoice>[]) {
    final kind = _kindNamed(row.id);
    if (kind != null) choices.putIfAbsent(kind, () => row);
  }
  final order = placeUnnamed(
    choices.keys.toList(),
    compactBlockOrder.where((kind) => !choices.containsKey(kind)),
    dropWhenAnchorMissing: false,
  );
  return [
    for (final kind in order)
      CompactBlockChoice(
        id: kind.name,
        shown: choices[kind]?.shown ?? (kind.chartRowNumber ?? 0) <= 3,
        charts: choices[kind]?.charts ?? defaultCharts(kind),
      ),
  ];
}

/// Preserve unknown blocks and chart names, but retire the replaced chart IDs.
List<CompactBlockChoice> writtenArrangement(
  List<CompactBlockChoice>? chosen,
  List<CompactBlockChoice> rows,
) => [
  ...rows,
  for (final block in chosen ?? const <CompactBlockChoice>[])
    if (_kindNamed(block.id) == null && !_retiredBlocks.contains(block.id))
      block,
];
