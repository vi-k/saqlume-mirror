import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/model/protocol_values.dart';
import '../core/model/shortcut.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart';

/// What the project must have for a tab of the right panel to hold blocks
/// ([PanelTab.need]).
enum TabNeed {
  /// A tracker: the `.saqlume/tracker` folder.
  tracker,

  /// A routine, live or closed, or a tracker (task 616).
  routines,

  /// A git repository, over the project's folder or the session's.
  repository,
}

/// A panel of the window's right side with a button in the column at its edge:
/// one of the app's ([PanelTab]) or one of the owner's ([OwnPanel], task 663,
/// his word of 2026-12-28, «надо создавать/удалять/менять собственные панели»).
/// Where a panel may be the left side too, that is null.
sealed class SidePanel {
  /// What the settings call it: a tab by its name, his own by
  /// [OwnPanel.prefix] and eight digits.
  String get id;

  /// Whether blocks stand on it and may be carried onto it.
  bool get holdsBlocks;

  /// What it is all about: while the project has none, it holds no blocks and
  /// takes none. Null for one that needs nothing.
  TabNeed? get need;
}

/// A panel the owner made. Its name, its sign and where it is seen are the
/// layout's to say (`WindowLayout.own`): this is the key alone, random, so that
/// what some project still remembers of a deleted one is never a new one's.
@immutable
final class OwnPanel implements SidePanel {
  const OwnPanel(this.id);

  static const prefix = 'own:';

  factory OwnPanel.random() => OwnPanel(
    '$prefix${Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}',
  );

  /// The panel the settings call [id]; null for an id of another shape.
  static OwnPanel? named(Object? id) =>
      id is String && _shape.hasMatch(id) ? OwnPanel(id) : null;

  static final _shape = RegExp('^$prefix[0-9a-f]{8}\$');

  @override
  final String id;

  @override
  bool get holdsBlocks => true;

  @override
  TabNeed? get need => null;

  @override
  bool operator ==(Object other) => other is OwnPanel && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => id;
}

/// The tabs of the window's right panel, top to bottom in the column of
/// buttons at its edge till the owner moves them: the owner's word of 2026-11-06 on one panel with
/// tabs in place of one for each kind of page. See
/// `docs/records/2026-11-06-right-panel-tabs-design.md`.
enum PanelTab implements SidePanel {
  /// The machine's charts, processes and devices, first: the owner's task
  /// 29 of 2026-11-30, «вкладку Здоровье сделать первой».
  health,

  /// The files of the console's project, as VS Code's Explorer: the
  /// owner's task 22 of 2026-11-28. See
  /// `docs/records/2026-11-29-explorer-design.md`.
  explorer,
  source,
  tracker,

  /// The routines of the console's project and those closed, a block for each
  /// kind: the owner's word of 2026-12-26, «сделай отдельную вкладку для
  /// сценариев» (task 522).
  routines,

  /// The queues of the console's project (task 544), the owner's word of
  /// 2026-12-26: «со своей вкладкой, как у сценариев».
  queues,

  /// The stretches, the files and the comments of the changes the centre
  /// shows, while it shows them (task 483): last, so that its button comes
  /// under the others and moves none. It holds no blocks.
  changes;

  /// What opens or folds it, for the shortcut of its item under «View →
  /// Panels», which the tab's button names in its tooltip. By default a
  /// letter to remember the tab by, under ⌃⌘ so that no slip meets ⌘Q or ⌘W:
  /// the owner's word of 2026-11-06 «клавиши надо поменять. думаю, сделать
  /// буквенные», and of 2026-11-07 «ставь клавиши как рекомендуешь»; ⌃⌘Q is
  /// the system's, for the lock of the screen, and ⌃⌘D, for a word in the
  /// dictionary. On Linux Control-Shift with the F key of the tab's number:
  /// the owner's word of 2026-12-18, task 111, question 9
  /// («Ctrl+Shift+F1…F5»).
  WindowAction get action => switch (this) {
    health => WindowAction.health,
    explorer => WindowAction.explorer,
    source => WindowAction.source,
    tracker => WindowAction.tracker,
    routines => WindowAction.routines,
    queues => WindowAction.queues,
    changes => WindowAction.changes,
  };

  @override
  String get id => name;

  /// Whether blocks stand in the tab and may be carried onto it. The changes
  /// hold none: a tab that goes with them would have to save its blocks
  /// somewhere as it went.
  @override
  bool get holdsBlocks => this != changes;

  /// What the tab is all about: while the project has none, the tab holds no
  /// blocks and takes none (tasks 588, 591 and 593). Null for a tab that
  /// needs nothing.
  @override
  TabNeed? get need => switch (this) {
    tracker => TabNeed.tracker,
    routines => TabNeed.routines,
    source => TabNeed.repository,
    health || explorer || queues || changes => null,
  };

  /// The tab a block stands in before the owner moves it, and where a
  /// layout written before the tabs puts it.
  static PanelTab homeOf(CompactBlockKind kind) => switch (kind) {
    CompactBlockKind.alerts ||
    CompactBlockKind.charts ||
    CompactBlockKind.processes ||
    CompactBlockKind.devices => health,
    CompactBlockKind.worktrees ||
    CompactBlockKind.changes ||
    CompactBlockKind.git => source,
    CompactBlockKind.trackerBacklog ||
    CompactBlockKind.trackerWorking ||
    CompactBlockKind.trackerReleases ||
    CompactBlockKind.trackerDeferred ||
    CompactBlockKind.trackerArchive => tracker,
    CompactBlockKind.trackerRoutineManual ||
    CompactBlockKind.trackerRoutineOnce ||
    CompactBlockKind.trackerRoutine ||
    CompactBlockKind.trackerRoutineEvent ||
    CompactBlockKind.trackerRoutineArchive => routines,
    CompactBlockKind.queues ||
    CompactBlockKind.machineLoad ||
    CompactBlockKind.loadDesk ||
    CompactBlockKind.deviceQueues ||
    CompactBlockKind.outsideQueues => queues,
    CompactBlockKind.files ||
    CompactBlockKind.openFiles ||
    CompactBlockKind.mainFiles => explorer,
    _ => health,
  };
}

/// How wide the column of tab buttons at the window's right edge stands, at
/// every width of the window: the layout counts it into the row, and
/// `TabRail` draws it this wide.
const double tabRailWidth = 36;

/// What the right panel showed at one place of the centre: its tab, and
/// whether the panel was folded away.
typedef TabMemory = ({SidePanel tab, bool folded});

Map<String, Object?> tabMemoryJson(TabMemory memory) => {
  'tab': memory.tab.id,
  'folded': memory.folded,
};

/// The tab named [name] in the settings, under its name or one a build
/// before wrote: the Tracker was To Do (task 584). Null for a name this
/// build does not know.
PanelTab? panelTabNamed(Object? name) =>
    name == 'todo' ? PanelTab.tracker : enumFromWireName(name, PanelTab.values);

/// What a panel is called in what the window writes ([SidePanel.id]), the left
/// side, null, by `left`.
String panelId(SidePanel? panel) => panel?.id ?? _leftId;

const _leftId = 'left';

/// The panel of the right side the settings call [id]; null for one this build
/// does not know. One of the owner's may be deleted since.
SidePanel? sidePanelNamed(Object? id) =>
    OwnPanel.named(id) ?? panelTabNamed(id);

/// The panel [panelId] calls [id]; null for one this build does not know.
({SidePanel? panel})? panelOfId(Object? id) {
  if (id == _leftId) return (panel: null);
  final panel = sidePanelNamed(id);
  return panel == null ? null : (panel: panel);
}

/// The stored memory of the right panel; null for a tab this build does not
/// know.
TabMemory? tabMemoryFromJson(Object? value) {
  if (value is! Map) return null;
  final tab = sidePanelNamed(value['tab']);
  return tab == null ? null : (tab: tab, folded: value['folded'] == true);
}

/// The place of a centre with no project, among the project folders that are
/// the other places: the overview, the incidents, the settings, a terminal
/// with no agent. They share one memory.
const noProjectPlace = '';

/// The name of [tab]: in its button's tooltip, the panel's title, the
/// item of «View → Panels», and what the ⋯ of a block calls it.
String tabName(AppLocalizations words, PanelTab tab) => switch (tab) {
  PanelTab.explorer => words.tabExplorer,
  PanelTab.health => words.tabHealth,
  PanelTab.source => words.tabSourceControl,
  PanelTab.tracker => words.tabTracker,
  PanelTab.routines => words.tabRoutines,
  PanelTab.queues => words.tabQueues,
  PanelTab.changes => words.tabChanges,
};
