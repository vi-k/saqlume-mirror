import '../core/model/protocol_values.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart';

/// The tabs of the window's right panel, top to bottom in the column of
/// buttons at its edge: the owner's word of 2026-11-06 on one panel with
/// tabs in place of the System's, the Project's and the World's. See
/// `docs/records/2026-11-06-right-panel-tabs-design.md`.
enum PanelTab {
  /// The machine's charts, processes and devices, first: the owner's task
  /// 29 of 2026-11-30, «вкладку Здоровье сделать первой».
  health,

  /// The files of the console's project, as VS Code's Explorer: the
  /// owner's task 22 of 2026-11-28. See
  /// `docs/records/2026-11-29-explorer-design.md`.
  explorer,
  source,
  todo,

  /// The routines of the console's project and those closed, a block for each
  /// kind: the owner's word of 2026-12-26, «сделай отдельную вкладку для
  /// сценариев» (task 522).
  routines,

  /// The world's chronicle, while a world exists: a tab of its own kind,
  /// which holds no blocks.
  world,

  /// The stretches, the files and the comments of the changes the centre
  /// shows, while it shows them (task 483): last, so that its button comes
  /// under the others and moves none. It holds no blocks either.
  changes;

  /// The key of the tab's item under «View → Panels», as the menu shows it:
  /// the host puts the items on these keys (`ViewMenu.tabs`), and the
  /// tab's button names it in its tooltip. A letter to remember the tab
  /// by, under ⌃⌘ so that no slip meets ⌘Q or ⌘W: the owner's word of
  /// 2026-11-06 «клавиши надо поменять. думаю, сделать буквенные», and of
  /// 2026-11-07 «ставь клавиши как рекомендуешь».
  ///
  /// On Linux Control-Shift with the F key of the tab's number, as
  /// `panelTabs` puts the items there: the owner's word of 2026-12-18,
  /// task 111, question 9 («Ctrl+Shift+F1…F5»).
  String get menuKey => keysAreLinux
      ? 'Ctrl+Shift+F${index + 1}'
      : switch (this) {
          explorer => '⌃⌘E',
          health => '⌃⌘H',
          source => '⌃⌘G',
          todo => '⌃⌘T',
          routines => '⌃⌘S',
          world => '⌃⌘W',
          // ⌃⌘D is the system's, for a word in the dictionary.
          changes => '⌃⌘C',
        };

  /// Whether blocks stand in the tab and may be carried onto it. The World
  /// and the changes hold none: a tab that goes with the world would have to
  /// save its blocks somewhere as it went.
  bool get holdsBlocks => this != world && this != changes;

  /// The tab a block stands in before the owner moves it, and where a
  /// layout written before the tabs puts it.
  static PanelTab homeOf(CompactBlockKind kind) => switch (kind) {
    CompactBlockKind.alerts ||
    CompactBlockKind.charts ||
    CompactBlockKind.processes ||
    CompactBlockKind.devices ||
    CompactBlockKind.loadDesk => health,
    CompactBlockKind.worktrees ||
    CompactBlockKind.changes ||
    CompactBlockKind.git => source,
    CompactBlockKind.todo ||
    CompactBlockKind.trackerWorking ||
    CompactBlockKind.trackerReleases ||
    CompactBlockKind.trackerDeferred ||
    CompactBlockKind.trackerArchive => todo,
    CompactBlockKind.trackerRoutineManual ||
    CompactBlockKind.trackerRoutineOnce ||
    CompactBlockKind.trackerRoutine ||
    CompactBlockKind.trackerRoutineArchive => routines,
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
typedef TabMemory = ({PanelTab tab, bool folded});

Map<String, Object?> tabMemoryJson(TabMemory memory) => {
  'tab': memory.tab.name,
  'folded': memory.folded,
};

/// The stored memory of the right panel; null for a tab this build does not
/// know.
TabMemory? tabMemoryFromJson(Object? value) {
  if (value is! Map) return null;
  final tab = enumFromWireName(value['tab'], PanelTab.values);
  return tab == null ? null : (tab: tab, folded: value['folded'] == true);
}

/// The place of the World's page, among the project folders that are the
/// other places: no folder is named so, every one starts with `/`.
const worldPlace = 'world';

/// The place of a centre with no project: the overview, the incidents, the
/// settings, a terminal with no agent. They share one memory.
const noProjectPlace = '';

/// The name of [tab]: in its button's tooltip, the panel's title, the
/// item of «View → Panels», and what the ⋯ of a block calls it.
String tabName(AppLocalizations words, PanelTab tab) => switch (tab) {
  PanelTab.explorer => words.tabExplorer,
  PanelTab.health => words.tabHealth,
  PanelTab.source => words.tabSourceControl,
  PanelTab.todo => words.tabTodo,
  PanelTab.routines => words.tabRoutines,
  PanelTab.world => words.tabWorld,
  PanelTab.changes => words.tabChanges,
};
