import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../app/dashboard_section.dart';
import '../app/formatting.dart' show formatHomePath;
import '../changes/picture_view.dart';
import '../console/console_launch.dart';
import '../console/drawer_colour.dart';
import '../console/held_sends.dart' show heldSendDelay, heldSends;
import '../console/offers_place.dart';
import '../console/routine_runs.dart' show RoutineRef;
import '../console/session_heading.dart';
import '../console/shell_place.dart' show isTerminalId;
import '../core/model/conversation.dart' show HistoryFilter;
import '../core/model/held_view.dart';
import '../core/model/project_queue.dart';
import '../core/model/protocol_values.dart';
import '../core/model/settings.dart';
import '../core/model/sign_style.dart';
import '../core/model/window_values.dart';
import '../markdown/md_doc.dart';
import '../panel/block_arrangement.dart';
import '../panel/block_colour.dart';
import '../panel/blocks/section_colours.dart';
import '../tracker/tracker_filter.dart'
    show TrackerEpicGroup, TrackerShelf, trackerPeriodsOf;
import '../tracker/tracker_model.dart'
    show TrackerDatePeriod, TrackerTypeKey, trackerNewTabOf, trackerTabOf;
import 'file_tabs.dart';
import 'guest_blocks.dart';
import 'history_drawer_place.dart';
import 'kept_blocks.dart';
import 'kept_queues.dart';
import 'own_panel.dart';
import 'panel_tab.dart';
import 'project_page_layout.dart';
import 'session_panes.dart';
import 'tab_blocks.dart';

export 'file_tabs.dart'
    show
        FileTabs,
        ItemRead,
        isFileTabsKey,
        isPagePlace,
        isPageTabsKey,
        isProjectPageKey,
        projectPageKey;
export 'history_drawer_place.dart';
export 'project_page_layout.dart';
export 'session_panes.dart' show SessionPanes;

/// A terminal of the window as the layout keeps it: its id, the folder its
/// shell stood in last, and the routine it was opened for.
typedef KeptTerminal = ({String id, String folder, RoutineRef? routine});

/// A codex conversation the centre showed in a terminal opened for it: the
/// folder that terminal's shell stood in, and the thread. The next launch
/// opens it there again by `codex resume`, as it opens the console of
/// [WindowLayout.centreJob].
typedef KeptThread = ({String folder, String thread});

/// The two sides of the window, either side of its centre: the agents' on
/// the left, and on the right the panel of tabs ([PanelTab]).
enum WindowSide { left, right }

/// Where the owner put the blocks of the window, how wide its sides are,
/// which tab the right panel shows and whether it is folded away at each
/// place of the centre, and what the centre showed last.
///
/// The right panel's blocks stand in its tabs ([tabs]), the owner's word of
/// 2026-11-06: one panel with tabs in place of the System's and the
/// Project's beside the console. A layout written before them is read
/// into the tabs once, and its sides, their hidden blocks and their folds
/// are written no more. See
/// `docs/records/2026-11-06-right-panel-tabs-design.md`.
///
/// The app's own rather than the helper's. The panel kept its arrangement in
/// the helper's settings because two engines needed one copy; there is one
/// engine now, and a window that has to wait for a socket before it knows its
/// own shape draws a wrong first frame every time the helper is late. See
/// section 2 of `docs/records/2026-10-16-saqlume-becomes-one-window-design.md`.
///
/// A value: every change makes a new one, so the controller can tell a change
/// from a repeat by comparing what each would write.
@immutable
final class WindowLayout {
  /// A layout whose blocks are held as a stored one's are read
  /// ([arrangedBlocks]): a block a side cannot hold, or one named twice on it,
  /// is dropped, a tab that holds no blocks keeps none, and a block named
  /// nowhere and not [off] stands last in its home tab ([PanelTab.homeOf]).
  factory WindowLayout({
    List<CompactBlockKind> left = const [],
    required List<CompactBlockChoice> chartRows,
    double leftWidth = defaultLeftWidth,
    double rightWidth = defaultRightWidth,
    DashboardSection centre = DashboardSection.overview,
    String? centreJob,
    String? centreTerminal,
    KeptThread? centreThread,
    String? centreProject,
    List<KeptTerminal> terminals = const [],
    List<String> unmarkedLaunches = const [],
    bool arranged = false,
    bool signsMove = true,
    bool reviewsShown = true,
    SignStyle signStyle = SignStyle.robots,
    Duration sendDelay = heldSendDelay,
    bool actionLog = true,
    String? codeEditor,
    String? consoleFont,
    int? consoleWeight,
    int? consoleBold,
    Map<String, String?> todoFiles = const {},
    bool waitingOnlyAtFirst = false,
    KeptBlocks keptBlocks = const KeptBlocks(),
    KeptQueues keptQueues = const KeptQueues(),
    Set<String> trackerAllReleases = const {},
    Set<String> trackerArchiveByNumber = const {},
    Map<String, String> trackerRowOrder = const {},
    Set<String> trackerRoutinePausedShown = const {},
    Map<String, Set<int>> trackerFolded = const {},
    Map<String, Set<int>> trackerGroupsShown = const {},
    Map<String, Set<int>> trackerEpicTalks = const {},
    Map<String, ProjectPageLayout> projectPages = const {},
    Map<String, Set<TrackerTypeKey?>> trackerHiddenTypes = const {},
    Map<String, Map<String, Set<TrackerDatePeriod>>> trackerHiddenPeriods =
        const {},
    Map<SidePanel, List<CompactBlockKind>> tabs = initialTabBlocks,
    Map<OwnPanel, PanelLook> own = const {},
    Map<SidePanel, PanelScope> scopes = const {},
    Set<CompactBlockKind> off = const {},
    Set<CompactBlockKind> notAtHome = const {},
    Map<String, TabMemory> tabMemory = const {},
    String place = noProjectPlace,
    String blocksPlace = noProjectPlace,
    Set<TabNeed> missing = const {},
    GuestUnder guestUnder = const {},
    ({String row, String path})? changesAt,
    SessionHeading? sessionHeading,
    Map<String, FileTabs> fileTabs = const {},
    HistoryDrawerPlace historyDrawer = const HistoryDrawerPlace(),
    Map<String, SessionPanes> sessionPanes = const {},
    Map<DrawerKind, DrawerColour> drawerColours = const {},
    Map<CompactBlockKind, DrawerColour> blockColours = const {},
    Map<String, List<String>> explorerOpen = const {},
    double changesWidth = defaultChangesWidth,
    PictureView pictureView = PictureView.diff,
    WindowValues values = const WindowValues(),
  }) {
    final blocks = arrangedBlocks(left, tabs.entries, off: off);
    return WindowLayout._(
      left: blocks.left,
      tabs: blocks.tabs,
      own: own,
      scopes: scopes,
      notAtHome: notAtHome,
      chartRows: chartRows,
      leftWidth: leftWidth,
      rightWidth: rightWidth,
      centre: centre,
      centreJob: centreJob,
      centreTerminal: centreTerminal,
      centreThread: centreThread,
      centreProject: centreJob == null && centreTerminal == null
          ? centreProject
          : null,
      terminals: terminals,
      unmarkedLaunches: unmarkedLaunches,
      arranged: arranged,
      signsMove: signsMove,
      reviewsShown: reviewsShown,
      signStyle: signStyle,
      sendDelay: sendDelay,
      actionLog: actionLog,
      codeEditor: codeEditor,
      consoleFont: consoleFont,
      consoleWeight: consoleWeight,
      consoleBold: consoleBold,
      todoFiles: todoFiles,
      waitingOnlyAtFirst: waitingOnlyAtFirst,
      keptBlocks: keptBlocks,
      keptQueues: keptQueues,
      trackerAllReleases: trackerAllReleases,
      trackerArchiveByNumber: trackerArchiveByNumber,
      trackerRowOrder: trackerRowOrder,
      trackerRoutinePausedShown: trackerRoutinePausedShown,
      trackerFolded: trackerFolded,
      trackerGroupsShown: trackerGroupsShown,
      trackerEpicTalks: trackerEpicTalks,
      projectPages: projectPages,
      trackerHiddenTypes: trackerHiddenTypes,
      trackerHiddenPeriods: trackerHiddenPeriods,
      tabMemory: tabMemory,
      place: place,
      blocksPlace: blocksPlace,
      missing: missing,
      guestUnder: guestUnder,
      changesAt: changesAt,
      sessionHeading: sessionHeading ?? SessionHeading.initial,
      fileTabs: fileTabs,
      historyDrawer: historyDrawer,
      sessionPanes: sessionPanes,
      drawerColours: drawerColours,
      blockColours: blockColours,
      explorerOpen: explorerOpen,
      changesWidth: changesWidth,
      pictureView: pictureView,
      settingsOwed: const {},
      values: values,
    );
  }

  // Not const: what the panels show is worked out once ([_shown]).
  WindowLayout._({
    required this.left,
    required this.tabs,
    required this.own,
    required this.scopes,
    required this.notAtHome,
    required this.chartRows,
    required this.leftWidth,
    required this.rightWidth,
    required this.centre,
    required this.centreJob,
    required this.centreTerminal,
    required this.centreThread,
    required this.centreProject,
    required this.terminals,
    required this.unmarkedLaunches,
    required this.arranged,
    required this.signsMove,
    required this.reviewsShown,
    required this.signStyle,
    required this.sendDelay,
    required this.actionLog,
    required this.codeEditor,
    required this.consoleFont,
    required this.consoleWeight,
    required this.consoleBold,
    required this.todoFiles,
    required this.waitingOnlyAtFirst,
    required this.keptBlocks,
    required this.keptQueues,
    required this.trackerAllReleases,
    required this.trackerArchiveByNumber,
    required this.trackerRowOrder,
    required this.trackerRoutinePausedShown,
    required this.trackerFolded,
    required this.trackerGroupsShown,
    required this.trackerEpicTalks,
    required this.projectPages,
    required this.trackerHiddenTypes,
    required this.trackerHiddenPeriods,
    required this.tabMemory,
    required this.place,
    required this.blocksPlace,
    required this.missing,
    required this.guestUnder,
    required this.changesAt,
    required this.sessionHeading,
    required this.fileTabs,
    required this.historyDrawer,
    required this.sessionPanes,
    required this.drawerColours,
    required this.blockColours,
    required this.explorerOpen,
    required this.changesWidth,
    required this.pictureView,
    required this.settingsOwed,
    required this.values,
  });

  /// What a divider takes from the row: its line alone. The owner's word of
  /// 2026-11-09, «можем разделитель сделать через Stack, чтобы он был сверху,
  /// но не отнимал место?»: three points of air beside the line made the
  /// left side look the wider and cut a block's lines short of the divider.
  static const dividerWidth = 1.0;

  /// How wide the pointer finds a divider: this wide, centred on its line,
  /// lying over the side and the centre rather than taking room from them.
  static const dividerGrip = 6.0;
  static const defaultLeftWidth = 300.0;
  static const defaultRightWidth = 300.0;

  /// What this build writes: 2 since the tabs, whose builds write neither
  /// the sides nor their folds; 3 since task 326; 4 since task 522, whose
  /// builds have a tab for the routines; 5 since task 547, whose builds have
  /// the runs in the Queues tab; 6 since task 662, whose builds put a block on
  /// several panels or on none. Read for these three alone ([blockOutOfTab],
  /// [arrangedOnce]): a later build that adds a field leaves everything this
  /// one knows where it was.
  static const version = 6;

  /// The blocks carried from panel to panel ([movableBlocks]).
  static final List<CompactBlockKind> movable = movableBlocks;

  /// The window before the owner or the panel's old arrangement said
  /// anything: nothing under the agents, every block in its home tab.
  static final initial = WindowLayout(chartRows: arrangedChartRows(null));

  /// The blocks under the agents on the left, top to bottom.
  final List<CompactBlockKind> left;

  /// The rows of the charts block, in the owner's order, hidden ones included.
  final List<CompactBlockChoice> chartRows;

  /// The heading over what each session says of its work, as the owner set
  /// it in the settings.
  final SessionHeading sessionHeading;

  final double leftWidth;
  final double rightWidth;

  /// The page the centre showed last, for the next launch. Under a console,
  /// the page it showed before it.
  final DashboardSection centre;

  /// The background job whose console the centre showed last; null when it
  /// showed a page. Always a job name of the right shape: the next launch
  /// opens a console on it, and nothing of another shape reaches a command
  /// line.
  final String? centreJob;

  /// The terminal of the window the centre showed last, by its id; null when
  /// it showed a page or a console. Always one of [terminals].
  final String? centreTerminal;

  /// The codex conversation the centre showed last in a terminal opened for
  /// codex; null when it showed anything else. Such a terminal is not one of
  /// [terminals]: an empty shell is not what the owner left there. The
  /// owner's word of 2026-10-23 on codex's windows at quit: «их можно
  /// безопасно закрыть и позже восстановить».
  final KeptThread? centreThread;

  /// The project whose page the centre showed last, by its folder as the
  /// snapshot writes it; null when it showed anything else. Its page stands
  /// over [centre] as a console does (task 41).
  final String? centreProject;

  /// The files open beside each row's console, by the row's key
  /// ([isFileTabsKey]), in the order they were opened, and which of them
  /// the centre shows: the owner's words of 2026-11-10, «у каждой сессии
  /// свои вкладки» and «остаются, восстанавливаются после перезапуска».
  final Map<String, FileTabs> fileTabs;

  /// The History drawer where the centre shows no row's console, and what
  /// every row shares of it: when the owner was last asked about it.
  /// Whether it is open over a row's console, its share and its filter are
  /// the row's, among [sessionPanes]; [historyDrawerOf] puts the two
  /// together.
  final HistoryDrawerPlace historyDrawer;

  /// The History drawer and the summary of each row, by the row's key
  /// ([isFileTabsKey]), as the owner left them there: the owner's word of
  /// 2026-11-17 (TODO.md), «состояние окон История и Сводка сохранять для
  /// каждой сессии отдельно», and the same day «высоту Истории и фильтр тоже
  /// храни для каждой сессии». A row with none has the drawer closed and
  /// the summary folded. They go with the row, as its files do.
  final Map<String, SessionPanes> sessionPanes;

  /// The colours the owner chose for the drawers' handles and lines from
  /// their menu, by drawer; a drawer missing wears its own default. One for
  /// the window, as the drawers are: «добавь контекстное меню для ручек.
  /// там выбор цвета из палитры» (TODO.md, the owner's, 2026-11-13).
  final Map<DrawerKind, DrawerColour> drawerColours;

  /// The colours the owner chose for the panels' blocks from their cards,
  /// by block; a block missing wears grey. «дать выбор цвета всем блокам
  /// в панелях, по умолчанию серый, и, как в беседе, возможность выбрать
  /// цвет сессии» (task 54, the owner, 2026-12-01).
  final Map<CompactBlockKind, DrawerColour> blockColours;

  /// The folders open in the Explorer, by the root they stand under, as
  /// paths from it; the root itself as the empty path. A root missing
  /// stands as the tree first shows it. See
  /// `docs/records/2026-11-29-explorer-design.md`.
  final Map<String, List<String>> explorerOpen;

  /// How wide the right panel stands while it lists the changes the centre
  /// shows, one for every tab of them (task 483; before it the list stood
  /// in the tab; the owner at the trial of task 452: «нужно дать
  /// возможность менять ширину панели с файлами»).
  final double changesWidth;

  /// How a changed picture is shown in such a tab, one for them all.
  final PictureView pictureView;

  static const defaultChangesWidth = 320.0;
  static const minChangesWidth = 200.0;
  static const maxChangesWidth = 1200.0;

  /// The window's terminals with no agent, in the order they were opened,
  /// each with the folder its shell stood in last: the next launch stands
  /// their rows again, and starts each shell there when it is shown. See
  /// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
  final List<KeptTerminal> terminals;

  /// The jobs the window launched whose mark as Saqlume's the helper has not
  /// taken yet, oldest first. Kept so a window that quits between a launch
  /// and its mark — a rebuild restarted it seconds after the owner pressed
  /// «New session» on 2026-10-30 — leaves the next one to mark it: that one
  /// opens the job's console as a job, not as a launch, and the session came
  /// up foreign.
  final List<String> unmarkedLaunches;

  /// The most [unmarkedLaunches] kept: a launch is marked within a second
  /// when the helper answers, so more than a few means none ever was.
  static const unmarkedLaunchesKept = 8;

  /// Whether the blocks were ever settled — by the owner, or by the one seed
  /// from the panel's old arrangement. Widths, folds and the centre leave it
  /// alone: a window resized before the helper answered is still owed its
  /// seed.
  final bool arranged;

  /// Whether the agents' signs move: «View → Animation», on until the owner
  /// turns it off (his word of 2026-10-24). Like the widths it is not
  /// arranging.
  final bool signsMove;

  /// Whether a link to a merge or pull request in a task's fields says how the
  /// request is (task 645). Off, no site is asked of one.
  final bool reviewsShown;

  /// Whether the signs of a session's states are drawn as robots or as cups:
  /// «View → Signs». Robots until the owner chooses; like the widths it is
  /// not arranging.
  final SignStyle signStyle;

  /// How long the window holds what the owner sends from a Conversation
  /// before it goes ([heldSends]): «сразу, через 1, 2, 3 сек» (the owner's
  /// task 317). [heldSendDelay] until he chooses; [Duration.zero] sends at
  /// once. Like the widths it is not arranging.
  final Duration sendDelay;

  /// The settings of the settings file the owner pressed here and the helper
  /// has not written there yet, by key: when, in milliseconds since the epoch
  /// (`WindowSettingsSync`, task 561). A press with no helper waits here for
  /// one, over a restart too.
  final Map<String, int> settingsOwed;

  /// The window's numbers and shortcuts as the settings file has them
  /// (task 564): nothing in the window changes one, so the copy only follows.
  final WindowValues values;

  /// Whether the window keeps the journal of the owner's actions
  /// (`ActionLog.enabled`, task 355): it does until he turns it off in
  /// Settings. Like the widths it is not arranging.
  final bool actionLog;

  /// The code editor the owner chose to open folders and files with, by the
  /// scheme it answers (`vscode`), when he ticked «Remember the choice» or
  /// picked it in Settings; nothing while he is asked each time. Kept when
  /// that editor is gone from the Mac: he is asked then, and gets it back if
  /// it comes back.
  final String? codeEditor;

  /// The family the consoles, the terminals and the markdown grid are drawn
  /// in, as the owner chose it in Settings; nothing for the default.
  final String? consoleFont;

  /// The weight the consoles' text is drawn in, 100 to 900, as the owner
  /// chose it in Settings; nothing for regular.
  final int? consoleWeight;

  /// The weight the consoles' bold text is drawn in, 100 to 900, as the
  /// owner chose it in Settings; nothing for three steps over
  /// [consoleWeight].
  final int? consoleBold;

  /// The task file the owner chose for each project, by the project's folder,
  /// in a build that kept tasks in files (0.5.0 and before), whose tasks a new
  /// tracker takes along ([TrackerStartOffer]). A null value is their «no todo
  /// for this project». Only read and kept: no build after chooses one.
  final Map<String, String?> todoFiles;

  /// What [trackerWaitingOnly] is in a project where the owner has not
  /// chosen: his one choice for the window of the builds before each project
  /// kept its own (task 521).
  final bool waitingOnlyAtFirst;

  /// The blocks as the owner left them in each project, and the tall ones.
  final KeptBlocks keptBlocks;

  /// What he left of the projects' queues on the Queues tab.
  final KeptQueues keptQueues;

  /// Whether the In progress block keeps only those waiting for the owner
  /// at [blocksPlace], «ждут меня», or shows all at work (task 82).
  bool get trackerWaitingOnly => _here.waitingOnly ?? waitingOnlyAtFirst;

  ProjectBlocks get _here => keptBlocks.at(blocksPlace);

  /// Whether the block of [kind] stands folded on [panel], the left side for
  /// null, at [blocksPlace]: each panel has folds of its own, by the owner's
  /// answer of 2027-01-02 (task 662), and a block of a project has them in each
  /// project. One nobody touched there stands as it did before, by [shared],
  /// the helper's folds, which held it on every panel.
  bool blockShut(
    CompactBlockKind kind,
    SidePanel? panel,
    Iterable<String> shared,
  ) =>
      keptBlocks.foldedOn(_foldPanel(kind, panel), blocksPlace, kind) ??
      blockFolded(shared, kind);

  /// The panel whose fold [kind] has on [panel]: a guest's is that of the tab it
  /// is a guest from, for it is the one block shown elsewhere.
  SidePanel? _foldPanel(CompactBlockKind kind, SidePanel? panel) =>
      panel == PanelTab.homeOf(kind) ? _guests[kind] ?? panel : panel;

  /// The block over the whole height of [tab], or of the left side for
  /// null; none while it shows them all.
  CompactBlockKind? tallOn(SidePanel? tab) =>
      switch (keptBlocks.tallOn(tab, blocksPlace)) {
        // The queues, tall in a layout written before task 598, are none now.
        final kind? when movable.contains(kind) => kind,
        _ => null,
      };

  /// The projects whose Releases block shows the closed releases too, under
  /// the open ones: «все» rather than «открытые» (task 82).
  final Set<String> trackerAllReleases;

  /// The projects, by their main checkout, whose Archive block stands its
  /// rows by number, each epic and task at its own (task 136, the owner's
  /// word of 2026-12-14 01:50): «по номеру: эпик отдельно, его задачи
  /// отдельно, ровно по своим номерам». The others stand them by the time
  /// they closed, the latest first, as the owner chose for the default.
  final Set<String> trackerArchiveByNumber;

  /// The date field each block of a project's tracker stands its rows by
  /// (task 425), by the block's key ([TrackerShelf.keyOf]) of the project's
  /// main checkout: the field's key, a key no type has now kept, for its
  /// field may come back. A block with none stands them by number, the
  /// Archive by [trackerArchiveByNumber].
  final Map<String, String> trackerRowOrder;

  /// The projects, by their main checkout, whose periodic tasks on pause
  /// stand unfolded under their row «Paused · N» in the block «Periodic»
  /// (task 325), and with `#once` after it, those of one run in theirs
  /// (task 522), with `#event`, those on events (task 383): folded unless here, as an epic's closed tasks are
  /// ([trackerGroupsShown]): «периодические задачи на паузе пусть
  /// отдельной сворачиваемой группой как закрытые в эпике» (the owner).
  final Set<String> trackerRoutinePausedShown;

  /// The numbers of the folded epics of each block of a project's task
  /// tracker, by the block's key ([TrackerShelf.keyOf]) of the project's
  /// main checkout: an epic folded in the archive is open in the backlog.
  /// In progress keeps the Backlog's: an epic stands in one of them (task
  /// 168).
  final Map<String, Set<int>> trackerFolded;

  /// The numbers of the epics whose groups of tasks the owner unfolded in
  /// their section, by [trackerGroupKey]: folded unless here, «внутри эпика
  /// по умолчанию все разделы сделай свернутыми» (the owner, task 525). The
  /// file calls them closed: only those were kept here before (task 168).
  final Map<String, Set<int>> trackerGroupsShown;

  /// The numbers of the epics whose page the owner left on its tab
  /// «Conversation» (task 539), by the project's main checkout. Its tab
  /// «Tasks» is the first and is not written. How the tasks stand there is
  /// the page of the project's to say ([projectPages]).
  final Map<String, Set<int>> trackerEpicTalks;

  /// How the owner left the page of each project (task 532): the tab shown
  /// and how «In progress» on it stands ([ProjectPageLayout]), by the
  /// project's folder, absolute. A page as it starts is not written.
  final Map<String, ProjectPageLayout> projectPages;

  /// The kinds of task each block of a project's tracker hides from its
  /// rows, by the block's key ([TrackerShelf.keyOf]) of the project's main
  /// checkout (tasks 76 and 125); null among them hides the tasks with no
  /// kind, «Без типа» of the block's filter (task 82).
  final Map<String, Set<TrackerTypeKey?>> trackerHiddenTypes;

  /// The periods each block of a project's tracker hides from its rows by a
  /// date field (task 425), by the block's key ([TrackerShelf.keyOf]) of the
  /// project's main checkout, then by the field's key: a key no type has now
  /// is kept, for its field may come back. The Archive has none
  /// ([trackerPeriodsOf]).
  final Map<String, Map<String, Set<TrackerDatePeriod>>> trackerHiddenPeriods;

  /// The blocks of each panel of the right side that holds blocks, top to
  /// bottom. A block stands on any number of panels, the [left] side among them,
  /// once on each; one the owner took off the last of them stands nowhere
  /// ([off]).
  ///
  /// The panels come in the order of their buttons (task 663), the same in every
  /// project by the owner's word of 2027-01-02, «порядок один»; only
  /// [withPanelMoved] changes it.
  ///
  /// As the owner arranged them, in every project; what the panels show is
  /// [blocksOf], which differs while some of them are [shut].
  final Map<SidePanel, List<CompactBlockKind>> tabs;

  /// The panels the owner made (task 663), all of them among [tabs].
  final Map<OwnPanel, PanelLook> own;

  /// Where each panel is seen; one not here, in every project ([scopeOf]).
  final Map<SidePanel, PanelScope> scopes;

  /// The blocks the owner took off their home tabs while they stood on panels
  /// shut there, which no change made elsewhere touches: guests in no project
  /// ([mayBeGuest]), or they would come straight back.
  final Set<CompactBlockKind> notAtHome;

  /// What the project the centre shows does not have, all of it for a centre
  /// with no project: the tabs that need it ([PanelTab.need]) hold no blocks
  /// and take none, and those carried to them from elsewhere are guests in
  /// their home tabs ([shownWithout], tasks 588, 591 and 593). The window's
  /// to say, as [place] is; never written.
  final Set<TabNeed> missing;

  /// Where the guests stand in their home tabs, for those the owner moved
  /// there or put a block beside.
  final GuestUnder guestUnder;

  /// The blocks the owner took off every panel: written, so that a later build
  /// tells them from the ones new to it.
  Set<CompactBlockKind> get off => {
    for (final kind in panelBlocks)
      if (!left.contains(kind) &&
          !tabs.values.any((blocks) => blocks.contains(kind)))
        kind,
  };

  TabBlocks get _stored => (left: left, tabs: tabs);

  PanelScope scopeOf(SidePanel panel) => scopes[panel] ?? PanelScope.all;

  /// The panels with a button while the centre is at [blocksPlace], in the order
  /// of [tabs]; the changes' tab, which comes and goes with them, is not among
  /// them. Never none: with the last of them deleted, or hidden from another
  /// project, Health stands in.
  late final List<SidePanel> panelsHere = switch ([
    for (final panel in tabs.keys)
      if (scopeOf(panel).shows(blocksPlace)) panel,
  ]) {
    [] => const [PanelTab.health],
    final seen => List.unmodifiable(seen),
  };

  /// The panels that hold no blocks now and take none: those not seen here, and
  /// the tabs that need what the project has not ([missing]).
  late final Set<SidePanel> shut = {
    for (final panel in tabs.keys)
      if (!panelsHere.contains(panel) || missing.contains(panel.need)) panel,
  };

  /// The blocks as the panels show them now.
  late final TabBlocks _shown = shut.isEmpty
      ? _stored
      : shownWithout(_stored, guestUnder, shut, notAtHome: notAtHome);

  /// The guests now, each with the panel it is a guest from ([guestsOf]).
  late final Map<CompactBlockKind, SidePanel> _guests = shut.isEmpty
      ? const {}
      : guestsOf(_stored, shut, notAtHome: notAtHome);

  /// Whether [kind] is a guest in its home tab in some project.
  bool _mayBeGuest(CompactBlockKind kind) => mayBeGuest(
    kind,
    _stored,
    shuts: (panel) => panel.need != null || scopes.containsKey(panel),
    notAtHome: notAtHome,
  );

  /// Whether blocks stand in [tab] now and may be carried onto it.
  bool takesBlocks(SidePanel tab) => tab.holdsBlocks && !shut.contains(tab);

  /// The tab the right panel showed, and whether it was folded, at each
  /// place the centre has been: by the folder of the console's project,
  /// [noProjectPlace] for a centre with no project. The owner's word of
  /// 2026-11-06: each project keeps its own.
  final Map<String, TabMemory> tabMemory;

  /// The place the centre is at now, whose [tabMemory] the window draws and
  /// a press changes. The window's to say; never written.
  final String place;

  /// The project whose blocks the panels draw as the owner left them there
  /// ([keptBlocks]): the main checkout of the [place]'s folder, so that a
  /// project's page opened on a worktree or a folder inside it shows them as
  /// its sessions do. The window's to say, as [place] is; never written.
  final String blocksPlace;

  /// The tab of changes the centre shows now, by the row it is open on, or
  /// null: while it is there, the right panel is that tab's
  /// ([FileTabs.panels]) and not the [place]'s. The window's to say, as
  /// [place] is; never written.
  final ({String row, String path})? changesAt;

  /// The blocks [tab] shows, top to bottom; none for a tab that holds none.
  List<CompactBlockKind> blocksOf(SidePanel tab) =>
      _shown.tabs[tab] ?? const [];

  /// The blocks [panel] shows, the left side for null.
  List<CompactBlockKind> blocksOn(SidePanel? panel) =>
      panel == null ? _shown.left : blocksOf(panel);

  /// Whether [kind] stands on [panel], the left side for null, as the panels
  /// show it now.
  bool standsOn(CompactBlockKind kind, SidePanel? panel) =>
      blocksOn(panel).contains(kind);

  /// Whether a place where [kind] stands is on show: its tab is the one open
  /// and the right side is not folded, or it stands on the left, which folds
  /// never. The block itself may be folded.
  bool placeShown(CompactBlockKind kind) =>
      standsOn(kind, null) || _standsInFront(kind);

  bool _standsInFront(CompactBlockKind kind) =>
      !rightShut && standsOn(kind, memoryHere.tab);

  /// The panel to show [kind] on, when a press elsewhere asks for the block, by
  /// what the owner accepted in task 662: the tab in front of him, the left
  /// side, which always is, the block's home tab, the first tab that has it.
  /// Null when it stands nowhere.
  ({SidePanel? panel})? panelToOpen(CompactBlockKind kind) {
    final open = memoryHere.tab;
    if (_standsInFront(kind)) return (panel: open);
    for (final panel in [null, PanelTab.homeOf(kind), ...panelsHere]) {
      if (standsOn(kind, panel)) return (panel: panel);
    }
    return null;
  }

  /// Whether [kind] stands on [panel], the left side for null, in some project:
  /// one that stands only in tabs that need something stands in its home tab
  /// where there is none of it ([mayBeGuest]).
  bool _stands(CompactBlockKind kind, SidePanel? panel) =>
      (panel == null ? left : tabs[panel] ?? const []).contains(kind) ||
      PanelTab.homeOf(kind) == panel && _mayBeGuest(kind);

  /// What the right panel shows at [place]: Health, open, at a place never
  /// seen. Under changes ([changesAt]) it is what their tab keeps, their
  /// list, open, before anything else was pressed there. The first of
  /// [panelsHere] in place of a panel that is not there any more, deleted or
  /// hidden; what was open stays remembered, for the day it comes back.
  TabMemory get memoryHere => switch (changesAt) {
    (:final row, :final path) => switch (fileTabs[row]?.panels[path]) {
      final kept? when kept.tab != PanelTab.changes => _seen(kept),
      final kept => kept ?? (tab: PanelTab.changes, folded: false),
    },
    null => _seen(tabMemory[place] ?? (tab: PanelTab.health, folded: false)),
  };

  TabMemory _seen(TabMemory kept) => panelsHere.contains(kept.tab)
      ? kept
      : (tab: panelsHere.first, folded: kept.folded);

  /// The same layout with the centre at [place], its blocks those of
  /// [blocks]: [place] itself for null; [missing], what it does not have.
  WindowLayout atPlace(
    String place, {
    String? blocks,
    Set<TabNeed> missing = const {},
  }) =>
      place == this.place &&
          (blocks ?? place) == blocksPlace &&
          setEquals(missing, this.missing)
      ? this
      : copyWith(place: place, blocksPlace: blocks ?? place, missing: missing);

  /// The same layout with the centre on the tab of changes [at], or on none
  /// for null.
  WindowLayout atChanges(({String row, String path})? at) =>
      at == changesAt ? this : copyWith(changesAt: () => at);

  /// Whether the right panel is the list of the changes in the centre, seen
  /// or folded away: its width is [changesWidth] then.
  bool get listsChanges => memoryHere.tab == PanelTab.changes;

  /// Whether that list is on the screen.
  bool get showsChangesList => listsChanges && !rightShut;

  /// [tab] pressed at [place]: the tab shown, pressed again, folds the
  /// panel; any other, or one under a folded panel, opens it. The changes'
  /// tab is there only under changes, and changes nothing elsewhere.
  ///
  /// A tab the owner hid here comes back first: its key and its item of «View →
  /// Panels» are there all the time (task 663).
  WindowLayout toggledTab(SidePanel tab) {
    if (tab == PanelTab.changes) {
      if (changesAt == null) return this;
    } else if (!panelsHere.contains(tab)) {
      return tab is PanelTab
          ? withPanelShown(tab, shown: true).shownTab(tab)
          : this;
    }
    final now = memoryHere;
    return _remembered((tab: tab, folded: now.tab == tab && !now.folded));
  }

  /// [tab] open at [place], the panel unfolded: a block held over its button
  /// opens it, and folding the panel under the hand would drop the block.
  /// The same layout when it shows that already, and for a panel not seen here.
  WindowLayout shownTab(SidePanel tab) {
    if (tab == PanelTab.changes
        ? changesAt == null
        : !panelsHere.contains(tab)) {
      return this;
    }
    final shown = (tab: tab, folded: false);
    return memoryHere == shown ? this : _remembered(shown);
  }

  WindowLayout _remembered(TabMemory memory) {
    final at = changesAt;
    if (at == null) {
      return copyWith(
        tabMemory: Map.unmodifiable({...tabMemory, place: memory}),
      );
    }
    final tabs = fileTabs[at.row];
    if (tabs == null || !tabs.files.contains(at.path)) return this;
    return _withPanels(at.row, tabs, {...tabs.panels, at.path: memory});
  }

  WindowLayout _withPanels(
    String key,
    FileTabs tabs,
    Map<String, TabMemory> panels,
  ) => _withFileTabs(
    key,
    FileTabs(
      files: tabs.files,
      shown: tabs.shown,
      held: tabs.held,
      sources: tabs.sources,
      changes: tabs.changes,
      places: tabs.places,
      anchors: tabs.anchors,
      panels: Map.unmodifiable(panels),
      askedBy: tabs.askedBy,
    ),
  );

  /// [kind] taken from the panel [from] and put down on [to], the left side for
  /// null: over or under the block [beside], or last there with none. It leaves
  /// [from] alone; where it stood on [to] already it stands no more, and on any
  /// other panel it stays (task 662). Its fold goes with it. Put down on itself
  /// there, it takes that one's place.
  ///
  /// Its partner ([blockPartner]) goes too when it stands on either of the two,
  /// in the order the pair stands in on [from]; over or under its partner it
  /// changes their order.
  ///
  /// The same layout back when that is where it stands already, when it does not
  /// stand on [from], when it is not a block carried, or when [to] takes none
  /// ([takesBlocks]).
  WindowLayout carried(
    CompactBlockKind kind, {
    required SidePanel? from,
    required SidePanel? to,
    CompactBlockKind? beside,
    bool before = false,
  }) {
    if (!movable.contains(kind) ||
        to != null && !takesBlocks(to) ||
        kind == beside && from == to ||
        !standsOn(kind, from)) {
      return this;
    }
    final source = blocksOn(from);
    final target = blocksOn(to);
    final partner = blockPartner(kind);
    final group = switch (partner) {
      final partner?
          when source.contains(partner) || target.contains(partner) =>
        _pairOf(kind, partner, on: source, beside: beside, before: before),
      _ => [kind],
    };
    final into = _without(target, group);
    final int at;
    if (beside != null && group.contains(beside)) {
      // Where the partner stood, or [kind] itself on that panel, which this one
      // takes the place of, among the others.
      at = target
          .takeWhile((other) => other != beside)
          .where((other) => !group.contains(other))
          .length;
    } else {
      at = _landing(into, group, beside, before: before);
    }
    into.insertAll(at, group);
    final next = _withBlocks({
      if (from != to) from: _without(source, group),
      to: into,
    });
    if (identical(next, this) || from == to) return next;
    var folds = next.keptBlocks;
    for (final moved in group) {
      if (!source.contains(moved)) continue;
      folds = folds.withFoldCarried(
        moved,
        from: _foldPanel(moved, from),
        to: to,
        // A guest stays on the panel it is a guest from, and so do its folds.
        stays: from == PanelTab.homeOf(moved) && _guests.containsKey(moved),
      );
    }
    return next.copyWith(keptBlocks: folds);
  }

  /// [kind] of the panel [from] sent to [to] with no place on it pointed at:
  /// last there ([placeLast]).
  WindowLayout sent(
    CompactBlockKind kind, {
    required SidePanel? from,
    required SidePanel? to,
  }) {
    final there = blocksOn(to);
    return carried(
      kind,
      from: from,
      to: to,
      beside: placeLast(there) < there.length ? projectQueues : null,
      before: true,
    );
  }

  /// [kind] and its [partner] in the order they stand in [on], the main
  /// checkout's files over the session's when they do not both stand there; over
  /// or under the partner when it is put down [beside] it.
  static List<CompactBlockKind> _pairOf(
    CompactBlockKind kind,
    CompactBlockKind partner, {
    required List<CompactBlockKind> on,
    required CompactBlockKind? beside,
    required bool before,
  }) {
    final at = on.indexOf(partner);
    final first = beside == partner
        ? before
        : at < 0
        ? kind == CompactBlockKind.mainFiles
        : on.indexOf(kind) < at;
    return first ? [kind, partner] : [partner, kind];
  }

  /// [kind] put on [panel], the left side for null, by its menu (task 662), open
  /// in every project, where [withBlockPut] says; the block tall there gives its
  /// place up, which would leave [kind] its heading alone. The same layout when
  /// it stands there already or the panel takes no blocks.
  WindowLayout withBlockOn(SidePanel? panel, CompactBlockKind kind) {
    if (!panelBlocks.contains(kind) ||
        panel != null && !takesBlocks(panel) ||
        standsOn(kind, panel)) {
      return this;
    }
    final next = _withBlocks({
      panel: withBlockPut(
        blocksOn(panel),
        kind,
        home: panel == PanelTab.homeOf(kind),
      ),
    });
    return next
        .copyWith(
          keptBlocks: kind == projectQueues
              ? null
              : next.keptBlocks.withFoldCleared(panel, kind, folded: false),
          keptQueues: kind == projectQueues
              ? keptQueues.withoutFoldsOn(panel)
              : null,
        )
        .withTall(panel, null);
  }

  /// [kind] taken off [panel], the left side for null, and left on the others,
  /// those shut here too. Taken off its home tab it would come straight back
  /// from one of them as a guest, whether it was one before or stood there
  /// itself: it is [notAtHome] from then on.
  WindowLayout withBlockOff(SidePanel? panel, CompactBlockKind kind) {
    if (!standsOn(kind, panel)) return this;
    final guest = panel == PanelTab.homeOf(kind) && _guests.containsKey(kind);
    var next = _withBlocks({
      panel: _without(blocksOn(panel), [kind]),
    });
    if (panel == PanelTab.homeOf(kind) && next._guests.containsKey(kind)) {
      next = next.copyWith(notAtHome: {...next.notAtHome, kind})._settled();
    }
    // A guest's folds are those of the panel it still stands on.
    if (guest) return next;
    return kind == projectQueues
        ? next.copyWith(keptQueues: keptQueues.withoutFoldsOn(panel))
        : next.copyWith(
            keptBlocks: next.keptBlocks.withFoldCleared(panel, kind),
          );
  }

  /// [panel] of the owner's made, called and signed as [look] says: the last of
  /// the column, with no block, open where the centre is; seen in the project
  /// [onlyIn] alone, or in every one for null.
  WindowLayout withPanelMade(OwnPanel panel, PanelLook look, {String? onlyIn}) {
    if (own.containsKey(panel)) return this;
    return copyWith(
          tabs: {...tabs, panel: const []},
          own: Map.unmodifiable({...own, panel: look}),
          arranged: true,
        )
        ._scoped(
          panel,
          onlyIn == null
              ? PanelScope.all
              : PanelScope(everywhere: false, except: {onlyIn}),
        )
        .shownTab(panel);
  }

  WindowLayout withPanelLook(OwnPanel panel, PanelLook look) =>
      !own.containsKey(panel) || own[panel] == look
      ? this
      : copyWith(own: Map.unmodifiable({...own, panel: look}));

  /// Whether [panel] is the one seen where the centre is, which cannot be
  /// hidden there.
  bool isLastHere(SidePanel panel) =>
      panelsHere.length == 1 && panelsHere.first == panel;

  /// [panel] seen in the project of [blocksPlace] or hidden in it alone, its
  /// place in the column and its blocks kept. Hidden while it is open, it gives
  /// way to the one beside it ([_besideOpen]).
  WindowLayout withPanelShown(SidePanel panel, {required bool shown}) {
    if (!tabs.containsKey(panel) || !shown && isLastHere(panel)) return this;
    final next = shown ? this : _besideOpen(panel);
    return next._scoped(
      panel,
      scopeOf(panel).withShown(blocksPlace, shown: shown),
    );
  }

  /// [panel] seen in every project, those it was hidden in too, or hidden in all
  /// of them. The last one seen here stays: a project where it is the only one
  /// is left with Health ([panelsHere]).
  WindowLayout withPanelEverywhere(SidePanel panel, {required bool shown}) {
    if (!tabs.containsKey(panel) || !shown && isLastHere(panel)) return this;
    return (shown ? this : _besideOpen(panel))._scoped(
      panel,
      PanelScope(everywhere: shown),
    );
  }

  /// The button of [panel] put over that of [beside], or under it.
  WindowLayout withPanelMoved(
    SidePanel panel, {
    required SidePanel beside,
    required bool before,
  }) {
    if (panel == beside || !tabs.containsKey(panel)) return this;
    final order = [
      for (final other in tabs.keys)
        if (other != panel) other,
    ];
    final at = order.indexOf(beside);
    if (at < 0) return this;
    order.insert(before ? at : at + 1, panel);
    if (listEquals(order, [...tabs.keys])) return this;
    return copyWith(
      tabs: {for (final other in order) other: tabs[other]!},
      arranged: true,
    );
  }

  /// The blocks that stand on [panel] and nowhere else, which go to their home
  /// tabs when it is deleted.
  List<CompactBlockKind> blocksOnlyOn(OwnPanel panel) => [
    for (final kind in tabs[panel] ?? const <CompactBlockKind>[])
      if (!left.contains(kind) &&
          !tabs.entries.any(
            (entry) => entry.key != panel && entry.value.contains(kind),
          ))
        kind,
  ];

  /// [panel] deleted in every project, with all that was kept of it; its blocks
  /// that stand nowhere else ([blocksOnlyOn]) are on their home tabs, where a
  /// fresh layout has them.
  WindowLayout withPanelRemoved(OwnPanel panel) {
    if (!own.containsKey(panel)) return this;
    final rest = {
      for (final MapEntry(key: other, value: blocks) in tabs.entries)
        if (other != panel) other: [...blocks],
    };
    for (final kind in blocksOnlyOn(panel)) {
      final home = rest[PanelTab.homeOf(kind)]!;
      home.insert(freshPlace(home, kind), kind);
    }
    return _besideOpen(panel)
        .copyWith(
          tabs: rest,
          own: Map.unmodifiable({...own}..remove(panel)),
          keptBlocks: keptBlocks.withoutPanel(panel),
          keptQueues: keptQueues.withoutFoldsOn(panel),
          arranged: true,
        )
        ._scoped(panel, PanelScope.all);
  }

  /// [panel], about to go from here, with the one under it open in its place, or
  /// the one over it from the last; the same layout when it is not the open one
  /// or there is no other.
  WindowLayout _besideOpen(SidePanel panel) {
    final at = panelsHere.indexOf(panel);
    final now = memoryHere;
    if (now.tab != panel || at < 0 || panelsHere.length == 1) return this;
    final beside = at + 1 < panelsHere.length ? at + 1 : at - 1;
    return _remembered((tab: panelsHere[beside], folded: now.folded));
  }

  WindowLayout _scoped(SidePanel panel, PanelScope scope) => copyWith(
    scopes: Map.unmodifiable({
      for (final MapEntry(:key, :value) in scopes.entries)
        if (key != panel) key: value,
      if (scope != PanelScope.all) panel: scope,
    }),
  )._settled();

  /// Where [carried] goes into [blocks], from which it is taken already:
  /// over or under [beside], or last with none; never between a pair, which
  /// it goes over or under whole.
  static int _landing(
    List<CompactBlockKind> blocks,
    List<CompactBlockKind> carried,
    CompactBlockKind? beside, {
    required bool before,
  }) {
    final at = beside == null ? -1 : blocks.indexOf(beside);
    if (at < 0) return blocks.length;
    final partner = blockPartner(beside!);
    final there = partner == null || carried.contains(partner)
        ? -1
        : blocks.indexOf(partner);
    if (there >= 0 && there == at - 1 && before) return there;
    if (there >= 0 && there == at + 1 && !before) return there + 1;
    return before ? at : at + 1;
  }

  /// The blocks shown with those of [panels] in place of theirs, the left side
  /// by null.
  WindowLayout _withBlocks(Map<SidePanel?, List<CompactBlockKind>> panels) =>
      _rearranged(panels[null] ?? _shown.left, {
        for (final MapEntry(key: tab, value: blocks) in _shown.tabs.entries)
          tab: panels[tab] ?? blocks,
      });

  /// The blocks shown at [left] and in [tabs], the owner's arrangement; the
  /// same layout when they stand so already.
  WindowLayout _rearranged(
    List<CompactBlockKind> left,
    Map<SidePanel, List<CompactBlockKind>> tabs,
  ) {
    if (listEquals(left, this.left) &&
        tabs.length == _shown.tabs.length &&
        tabs.entries.every(
          (entry) => listEquals(entry.value, _shown.tabs[entry.key]),
        )) {
      return this;
    }
    final after = (left: left, tabs: tabs);
    final (:blocks, :under) = shut.isEmpty
        ? (blocks: after, under: guestUnder)
        : storedAfterCarry(
            _stored,
            shown: _shown,
            after: after,
            under: guestUnder,
            shut: shut,
            notAtHome: notAtHome,
            elsewhere: _mayBeGuest,
          );
    return _withStored(blocks, under: under);
  }

  /// The same with [blocks] stored, the guests at [under] there, and nothing
  /// kept of a block where it can stand no more.
  WindowLayout _withStored(TabBlocks blocks, {required GuestUnder under}) {
    return copyWith(
      left: blocks.left,
      tabs: blocks.tabs,
      guestUnder: under,
      arranged: true,
    )._settled();
  }

  /// The same with nothing kept of a block where it can stand no more.
  WindowLayout _settled() => copyWith(
    guestUnder: Map.unmodifiable({
      for (final MapEntry(key: guest, value: over) in guestUnder.entries)
        if (_mayBeGuest(guest)) guest: over,
    }),
    keptBlocks: keptBlocks.standing(_stands),
  );

  static List<CompactBlockKind> _without(
    List<CompactBlockKind> blocks,
    List<CompactBlockKind> carried,
  ) => [
    for (final block in blocks)
      if (!carried.contains(block)) block,
  ];

  /// Whether the right panel is folded where the centre is now: the fold
  /// of the tab remembered at [place] ([memoryHere]).
  bool get rightShut => memoryHere.folded;

  /// The widths [side] may have now: the list of the changes keeps its own
  /// ([changesWidth]).
  (double, double) limitsNow(WindowSide side) =>
      side == WindowSide.right && listsChanges
      ? (minChangesWidth, maxChangesWidth)
      : limitsOf(side);

  /// The width the owner gave what the right panel shows now.
  double get _rightNow => listsChanges ? changesWidth : rightWidth;

  /// The widths a side of the window may have.
  (double, double) limitsOf(WindowSide side) => _limitsBy(values, side);

  /// The most is never under the least: the helper sends the two in step, but
  /// a kept layout is read before it speaks, and a window must start by any.
  static (double, double) _limitsBy(WindowValues values, WindowSide side) {
    final (least, most) = switch (side) {
      WindowSide.left => (WindowNumber.leftLeast, WindowNumber.leftMost),
      WindowSide.right => (WindowNumber.rightLeast, WindowNumber.rightMost),
    };
    return (
      values[least].toDouble(),
      math.max(values[least], values[most]).toDouble(),
    );
  }

  /// What the centre keeps while there is any room to keep it in.
  double get _centreLeast => values[WindowNumber.centreLeast].toDouble();

  /// The least of [number] in a window that has no room for it: a size the
  /// owner made larger than the default gives way down to the default.
  double _yielding(WindowNumber number) =>
      math.min(values[number], number.byDefault).toDouble();

  /// [values] as the file has them now, each side moved inside its limits.
  WindowLayout withValues(WindowValues values) => copyWith(
    values: values,
    leftWidth: _inside(leftWidth, values, WindowSide.left),
    rightWidth: _inside(rightWidth, values, WindowSide.right),
  );

  static double _inside(double width, WindowValues values, WindowSide side) {
    final (least, most) = _limitsBy(values, side);
    return width.clamp(least, most);
  }

  /// Read through the panel's own arrangement, so a row missing from [rows]
  /// comes back with its default rather than vanishing.
  WindowLayout withChartRows(List<CompactBlockChoice> rows) =>
      copyWith(chartRows: arrangedChartRows(rows), arranged: true);

  /// [side] at [width], inside the side's limits and the room the window has:
  /// the centre keeps its minimum while there is any room to keep it in. When
  /// there is none, the side keeps its own minimum and the centre gives way.
  ///
  /// Given [column], the width of one cell of the console's font, the side
  /// stops where the centre holds whole columns, by the owner's task of
  /// 2026-11-11: «можем сделать изменение ширины панелей кратным ширине
  /// символов в консоли?». A console fills the centre with no padding, and
  /// what was not a whole column stood empty at its right edge. Under
  /// changes the console lies at the width it has without them
  /// ([consoleWidth]), so their list goes by no columns, and the left by
  /// those the console has there.
  WindowLayout resized(
    WindowSide side,
    double width, {
    required double windowWidth,
    double? column,
  }) {
    final (minimum, maximum) = limitsNow(side);
    final drawn = fittedWidths(windowWidth);
    final other = side == WindowSide.left ? drawn.right : drawn.left;
    final room = windowWidth - _between - other;
    final within = _within(width, minimum, maximum, room - _centreLeast);
    final list = side == WindowSide.right && listsChanges;
    var next = within;
    if (column != null && column > 0 && !list) {
      final away = atChanges(null);
      final over = side == WindowSide.left
          ? windowWidth - away._between - away.fittedWidths(windowWidth).right
          : room;
      next = _byColumns(within, over, minimum, maximum, column);
    }
    if (side == WindowSide.left) return copyWith(leftWidth: next);
    return list ? copyWith(changesWidth: next) : copyWith(rightWidth: next);
  }

  /// [width] moved to the nearest whole point at which the [room] it shares
  /// with the centre leaves the centre whole [column]s and less than a point
  /// over: a side at a fraction of a point draws its divider's line blurred,
  /// and a point over is no column. [width] itself when no such point lies
  /// inside the side's limits and the centre's minimum.
  double _byColumns(
    double width,
    double room,
    double minimum,
    double maximum,
    double column,
  ) {
    final most = math.min(maximum, room - _centreLeast);
    final nearest = ((room - width) / column).round();
    for (final columns in [nearest, nearest - 1, nearest + 1]) {
      final side = (room - columns * column).floorToDouble();
      if (side >= minimum && side <= most) return side;
    }
    return width;
  }

  static double _within(
    double width,
    double minimum,
    double maximum,
    double room,
  ) => width
      .clamp(minimum, math.max(minimum, math.min(maximum, room)))
      .toDouble();

  /// The centre shows [centre], or the console of [job] over it. Every field
  /// of the centre is given: a page shown takes the console away, and
  /// [copyWith] keeps what it is not given.
  WindowLayout showing(
    DashboardSection centre, {
    String? job,
    String? terminal,
    String? project,
  }) => copyWith(
    centre: centre,
    centreJob: () => isJobName(job) ? job : null,
    centreTerminal: () =>
        job == null && terminals.any((kept) => kept.id == terminal)
        ? terminal
        : null,
    // A terminal that is none of [terminals] is codex's: what it resumes is
    // told by [withTerminals].
    centreThread: () =>
        job == null &&
            terminal != null &&
            terminals.every((kept) => kept.id != terminal)
        ? centreThread
        : null,
    centreProject: () =>
        job == null && terminal == null && project != null && project.isNotEmpty
        ? project
        : null,
  );

  /// The window's terminals as they are now; the centre's one stays only if
  /// it is still among them. [centreThread] is what the centre's terminal
  /// resumes, when it is one opened for codex.
  WindowLayout withTerminals(
    List<KeptTerminal> terminals, {
    KeptThread? centreThread,
  }) => copyWith(
    centreTerminal: () => terminals.any((kept) => kept.id == centreTerminal)
        ? centreTerminal
        : null,
    centreThread: () => centreJob == null ? centreThread : null,
    terminals: List.unmodifiable(terminals),
  );

  WindowLayout withSignsMove(bool signsMove) => copyWith(signsMove: signsMove);

  /// The same layout with the states of merge and pull requests shown or not.
  WindowLayout withReviewsShown(bool shown) => copyWith(reviewsShown: shown);

  WindowLayout withHistoryDrawer(HistoryDrawerPlace drawer) =>
      drawer == historyDrawer ? this : copyWith(historyDrawer: drawer);

  /// History of the row [key], or of the centre with no row's console for
  /// null: its tab shown or not and its filter as the row left them
  /// ([sessionPanes]). A row with none of its own has the filter History
  /// starts with: «новая сессия пусть берёт высоту и фильтр по умолчанию,
  /// а не последние» (the owner, 2026-11-17). One the owner never turned
  /// opens on what the setting says (task 565); the window holds the one in
  /// front of them as it opened: `WindowController.historyDrawerOf`.
  HistoryDrawerPlace historyDrawerOf(String? key) {
    if (key == null) return historyDrawer;
    final own = sessionPanes[key];
    return HistoryDrawerPlace(
      filter: own?.historyFilter ?? HistoryFilter.all,
      full: own?.historyFull ?? opensOnConversation,
    );
  }

  /// Whether a session the owner never turned opens on its Conversation.
  bool get opensOnConversation =>
      values.sessionOpening == SessionOpening.conversation;

  /// The panes of the row [from] — its History open or shut, its filter,
  /// its offers — as those of [to], one row by a key of another shape now:
  /// a codex window's terminal named by its conversation once the helper
  /// says it (task 384). Nothing where [from] has none, or [to] has its
  /// own.
  WindowLayout withPanesCarried(String from, String to) {
    final panes = sessionPanes[from];
    if (panes == null || from == to || sessionPanes.containsKey(to)) {
      return this;
    }
    return copyWith(
      sessionPanes: Map.unmodifiable({
        for (final MapEntry(:key, :value) in sessionPanes.entries)
          if (key != from) key: value,
        to: panes,
      }),
    );
  }

  /// [drawer] as History of the row [key], or of the centre with no row's
  /// console for null. Its tab shown and its filter are the row's; «Всё»
  /// written as none, as it is read, and a row at the defaults so not kept.
  /// Which tab is shown is the owner's word from the moment they turn it:
  /// [turned], or another than the setting gives. A filter alone is no word
  /// on it.
  WindowLayout withHistoryDrawerOf(
    String? key,
    HistoryDrawerPlace drawer, {
    bool turned = false,
  }) {
    if (key == null) return withHistoryDrawer(drawer);
    final said =
        turned ||
        sessionPanes[key]?.historyFull != null ||
        drawer.full != historyDrawerOf(key).full;
    return _withPanes(
      key,
      SessionPanes(
        historyFilter: drawer.filter == HistoryFilter.all
            ? null
            : drawer.filter,
        historyFull: said ? drawer.full : null,
        heldView: sessionPanes[key]?.heldView,
        headerLines: sessionPanes[key]?.headerLines,
        epicsShown: sessionPanes[key]?.epicsShown ?? const {},
        workingFolded: sessionPanes[key]?.workingFolded ?? const {},
        doneFolded: sessionPanes[key]?.doneFolded ?? false,
        leftProjects: sessionPanes[key]?.leftProjects ?? const {},
        offersOpen: sessionPanes[key]?.offersOpen ?? false,
        offersShown: sessionPanes[key]?.offersShown,
        offersChosen: sessionPanes[key]?.offersChosen,
        offersChosenStage: sessionPanes[key]?.offersChosenStage,
      ),
    );
  }

  /// How the tasks the session of the row [key] holds are drawn at the top
  /// of its Conversation, as the owner turned it ([SessionPanes.heldView]);
  /// none for a row they did not, a new session's.
  HeldView? heldViewOf(String key) => sessionPanes[key]?.heldView;

  /// [view] as the view of the tasks held by the row [key].
  WindowLayout withHeldViewOf(String key, HeldView view) {
    final panes = sessionPanes[key] ?? const SessionPanes();
    return _withPanes(
      key,
      SessionPanes(
        historyFilter: panes.historyFilter,
        historyFull: panes.historyFull,
        heldView: view,
        headerLines: panes.headerLines,
        epicsShown: panes.epicsShown,
        workingFolded: panes.workingFolded,
        doneFolded: panes.doneFolded,
        leftProjects: panes.leftProjects,
        offersOpen: panes.offersOpen,
        offersShown: panes.offersShown,
        offersChosen: panes.offersChosen,
        offersChosenStage: panes.offersChosenStage,
      ),
    );
  }

  /// The most the plates at the top of the Conversation of the row [key]
  /// take, in rows of the console's type, as the owner dragged the line
  /// under them ([SessionPanes.headerLines], task 629); none for a row
  /// where they did not.
  int? headerLinesOf(String key) => sessionPanes[key]?.headerLines;

  /// [lines] as that; none, as high as the plates need again.
  WindowLayout withHeaderLinesOf(String key, int? lines) => _withPanes(
    key,
    (sessionPanes[key] ?? const SessionPanes()).withHeaderLines(lines),
  );

  /// Whether [group] of the epic of [path] is open at the top of the
  /// Conversation of the row [key] ([SessionPanes.isEpicShown], task 567).
  bool isHeldEpicShown(String key, TrackerEpicGroup group, String path) =>
      (sessionPanes[key] ?? const SessionPanes()).isEpicShown(group, path);

  /// Whether what the session of the row [key] closed is folded at the foot
  /// of the board of its Conversation ([SessionPanes.doneFolded]).
  bool isHeldDoneFolded(String key) => sessionPanes[key]?.doneFolded ?? false;

  WindowLayout withHeldDoneFolded(String key, {required bool folded}) =>
      _withPanes(
        key,
        (sessionPanes[key] ?? const SessionPanes()).copyWith(
          doneFolded: folded,
        ),
      );

  /// [projects] kept as those where the session of the row [key] held or
  /// closed items ([SessionPanes.leftProjects]), beside those kept.
  WindowLayout withLeftProjects(String key, Set<String> projects) {
    final panes = sessionPanes[key] ?? const SessionPanes();
    if (panes.leftProjects.containsAll(projects)) return this;
    return _withPanes(
      key,
      panes.copyWith(
        leftProjects: Set.unmodifiable({...panes.leftProjects, ...projects}),
      ),
    );
  }

  WindowLayout withHeldEpicShown(
    String key,
    TrackerEpicGroup group,
    String path, {
    required bool shown,
  }) => _withPanes(
    key,
    (sessionPanes[key] ?? const SessionPanes()).withEpicShown(
      group,
      path,
      shown: shown,
    ),
  );

  /// How the offers under the prompt of the Conversation of the row [key]
  /// were left ([SessionPanes.offersOpen], [SessionPanes.offersShown], task
  /// 219, [SessionPanes.offersChosen], task 283): folded, the first tab,
  /// for a row with none, a new session's.
  OffersPlace offersOf(String key) => switch (sessionPanes[key]) {
    final panes? => OffersPlace(
      open: panes.offersOpen,
      shown: panes.offersShown,
      chosen: panes.offersChosen,
      chosenStage: panes.offersChosenStage,
    ),
    null => const OffersPlace(),
  };

  /// [place] as the offers of the row [key]; folded with no tab shown is
  /// as a row with none, not kept.
  WindowLayout withOffersOf(String key, OffersPlace place) {
    final panes = sessionPanes[key] ?? const SessionPanes();
    return _withPanes(
      key,
      SessionPanes(
        historyFilter: panes.historyFilter,
        historyFull: panes.historyFull,
        heldView: panes.heldView,
        headerLines: panes.headerLines,
        epicsShown: panes.epicsShown,
        workingFolded: panes.workingFolded,
        doneFolded: panes.doneFolded,
        leftProjects: panes.leftProjects,
        offersOpen: place.open,
        offersShown: place.shown,
        offersChosen: place.chosen,
        offersChosenStage: place.chosenStage,
      ),
    );
  }

  /// Only the panes of the rows [live] says are there; the same layout when
  /// none go.
  WindowLayout withSessionPanesKept(bool Function(String key) live) {
    if (sessionPanes.keys.every(live)) return this;
    return copyWith(
      sessionPanes: Map.unmodifiable({
        for (final MapEntry(:key, :value) in sessionPanes.entries)
          if (live(key)) key: value,
      }),
    );
  }

  WindowLayout _withPanes(String key, SessionPanes panes) {
    final kept = panes.isDefault ? null : panes;
    if (sessionPanes[key] == kept) return this;
    return copyWith(
      sessionPanes: Map.unmodifiable({
        for (final MapEntry(key: other, :value) in sessionPanes.entries)
          if (other != key) other: value,
        key: ?kept,
      }),
    );
  }

  WindowLayout withSignStyle(SignStyle style) => copyWith(signStyle: style);

  WindowLayout withSendDelay(Duration delay) => copyWith(sendDelay: delay);

  WindowLayout withActionLog(bool on) => copyWith(actionLog: on);

  /// The setting [key] pressed at [at], and later than the press before.
  WindowLayout owing(String key, DateTime at) => copyWith(
    settingsOwed: Map.unmodifiable({
      ...settingsOwed,
      key: math.max(at.millisecondsSinceEpoch, (settingsOwed[key] ?? -1) + 1),
    }),
  );

  /// What the helper wrote of [settingsOwed] taken off: [paid] is each press
  /// by its key and time, and one made since stays.
  WindowLayout paid(Map<String, int> paid) => copyWith(
    settingsOwed: Map.unmodifiable({
      for (final MapEntry(:key, value: at) in settingsOwed.entries)
        if (paid[key] != at) key: at,
    }),
  );

  /// The longest [sendDelay] a stored layout is read with.
  static const sendDelayMost = Duration(seconds: 10);

  WindowLayout withSessionHeading(SessionHeading heading) =>
      copyWith(sessionHeading: heading);

  /// [font] as the consoles' family, or nothing for the default.
  WindowLayout withConsoleFont(String? font) =>
      copyWith(consoleFont: () => font);

  /// [weight] as the consoles' text weight, or nothing for regular.
  WindowLayout withConsoleWeight(int? weight) =>
      copyWith(consoleWeight: () => weight);

  /// [weight] as the consoles' bold weight, or nothing for three steps
  /// over their text weight.
  WindowLayout withConsoleBold(int? weight) =>
      copyWith(consoleBold: () => weight);

  /// [id] remembered as the editor to open with, or nothing to be asked.
  WindowLayout withCodeEditor(String? id) => copyWith(codeEditor: () => id);

  /// [job] among [unmarkedLaunches] until its mark is taken, or out of them
  /// once it is. The oldest go first past [unmarkedLaunchesKept].
  WindowLayout withUnmarkedLaunch(String job, {required bool unmarked}) {
    if (unmarked == unmarkedLaunches.contains(job)) return this;
    final rest = [
      for (final kept in unmarkedLaunches)
        if (kept != job) kept,
    ];
    if (unmarked) rest.add(job);
    final kept = rest.length > unmarkedLaunchesKept
        ? rest.sublist(rest.length - unmarkedLaunchesKept)
        : rest;
    return copyWith(unmarkedLaunches: List.unmodifiable(kept));
  }

  WindowLayout withTrackerWaitingOnly(bool only) =>
      _withHere(_here.withWaitingOnly(only));

  /// The block of [kind] folded or opened on [panel], the left side for null: at
  /// [blocksPlace] for a block of a project, everywhere for one of the machine.
  WindowLayout withBlockShut(
    CompactBlockKind kind,
    SidePanel? panel, {
    required bool shut,
  }) => copyWith(
    keptBlocks: keptBlocks.withFolded(
      _foldPanel(kind, panel),
      blocksPlace,
      kind,
      folded: shut,
    ),
  );

  WindowLayout _withHere(ProjectBlocks blocks) =>
      copyWith(keptBlocks: keptBlocks.withProject(blocksPlace, blocks));

  /// [kind] over the whole height of [tab], or of the left side for null;
  /// for no [kind], every block of it as the owner left them.
  WindowLayout withTall(SidePanel? tab, CompactBlockKind? kind) =>
      tallOn(tab) == kind
      ? this
      : copyWith(keptBlocks: keptBlocks.withTall(tab, blocksPlace, kind));

  /// The queues of [project] folded on [panel], the left side for null: as
  /// guests, those of the tab they are guests from, as [blockShut] has it.
  Set<String> queuesFoldedOn(String? project, SidePanel? panel) =>
      keptQueues.at(project).foldedOn(_foldPanel(projectQueues, panel));

  /// The queue [name] of [project] folded, or opened, on [panel], the left side
  /// for null ([queuesFoldedOn]).
  WindowLayout withQueueFolded(
    String project,
    String name, {
    required SidePanel? panel,
    required bool folded,
  }) => _withQueues(
    project,
    keptQueues
        .at(project)
        .withFolded(
          name,
          panel: _foldPanel(projectQueues, panel),
          folded: folded,
        ),
  );

  /// The queue [name] of [project] in [hue], or grey again for none.
  WindowLayout withQueueColour(String project, String name, SectionHue? hue) =>
      _withQueues(project, keptQueues.at(project).withColour(name, hue));

  WindowLayout withKeptQueues(KeptQueues queues) =>
      copyWith(keptQueues: queues);

  /// The queues of [project] in [order].
  WindowLayout withQueueOrder(String project, List<String> order) =>
      _withQueues(project, keptQueues.at(project).withOrder(order));

  WindowLayout _withQueues(String project, ProjectQueues queues) =>
      copyWith(keptQueues: keptQueues.withProject(project, queues));

  /// The same layout when [queues] has none new to a kept order: see
  /// [KeptQueues.seeing].
  WindowLayout seeingQueues(List<ProjectQueue> queues) {
    final next = keptQueues.seeing(queues);
    return identical(next, keptQueues) ? this : copyWith(keptQueues: next);
  }

  /// [panel], the left side for null, with no block but [kind] tall, which
  /// would leave [kind] its heading alone.
  WindowLayout withRoomFor(CompactBlockKind kind, SidePanel? panel) =>
      tallOn(panel) == kind ? this : withTall(panel, null);

  /// [project]'s Archive block standing its rows by number, or by the time
  /// they closed ([trackerArchiveByNumber]).
  WindowLayout withTrackerArchiveByNumber(String project, bool byNumber) =>
      copyWith(
        trackerArchiveByNumber: Set.unmodifiable({
          for (final kept in trackerArchiveByNumber)
            if (kept != project) kept,
          if (byNumber) project,
        }),
      );

  /// The block of the tracker kept by [block] ([TrackerShelf.keyOf])
  /// standing its rows by the date field [field], or by number with none
  /// ([trackerRowOrder], task 425).
  WindowLayout withTrackerRowOrder(String block, String? field) => copyWith(
    trackerRowOrder: Map.unmodifiable({
      for (final MapEntry(:key, :value) in trackerRowOrder.entries)
        if (key != block) key: value,
      block: ?field,
    }),
  );

  /// [project]'s periodic tasks on pause [shown] under their row or folded
  /// ([trackerRoutinePausedShown]).
  WindowLayout withTrackerRoutinePausedShown(String project, bool shown) =>
      copyWith(
        trackerRoutinePausedShown: Set.unmodifiable({
          for (final kept in trackerRoutinePausedShown)
            if (kept != project) kept,
          if (shown) project,
        }),
      );

  /// [project]'s Releases block showing the closed releases too, or not.
  WindowLayout withTrackerAllReleases(String project, bool all) => copyWith(
    trackerAllReleases: Set.unmodifiable({
      for (final kept in trackerAllReleases)
        if (kept != project) kept,
      if (all) project,
    }),
  );

  /// The folders [open] under the Explorer's [root], as paths from it.
  WindowLayout withExplorerOpen(String root, Set<String> open) {
    final sorted = [...open]..sort();
    if (listEquals(explorerOpen[root], sorted)) return this;
    return copyWith(
      explorerOpen: Map.unmodifiable({
        for (final MapEntry(:key, :value) in explorerOpen.entries)
          if (key != root) key: value,
        root: List<String>.unmodifiable(sorted),
      }),
    );
  }

  /// [colour] for [kind]'s handle and line, or none for its default.
  WindowLayout withDrawerColour(DrawerKind kind, DrawerColour? colour) =>
      copyWith(
        drawerColours: Map.unmodifiable({
          for (final MapEntry(:key, :value) in drawerColours.entries)
            if (key != kind) key: value,
          kind: ?colour,
        }),
      );

  /// [colour] for the block of [kind], or none for its grey.
  WindowLayout withBlockColour(CompactBlockKind kind, DrawerColour? colour) =>
      copyWith(
        blockColours: Map.unmodifiable({
          for (final MapEntry(:key, :value) in blockColours.entries)
            if (key != kind) key: value,
          kind: ?colour,
        }),
      );

  WindowLayout withBlockColours(Map<CompactBlockKind, DrawerColour> colours) =>
      copyWith(blockColours: colours);

  /// [path] open beside the console of the row [key] and shown; a file open
  /// already keeps its place. An item the row's session holds whose tab was
  /// closed ([FileTabs.held]) opens among the held ones open, in their
  /// order, the others after the tabs there (task 238, requirement 2).
  WindowLayout withFileOpened(String key, String path, {String? from}) {
    final tabs = fileTabs[key];
    final files = tabs?.files ?? const <String>[];
    final held = tabs?.held ?? const <String>[];
    final at = held.contains(path)
        ? held.takeWhile((other) => other != path).where(files.contains).length
        : files.length;
    return _withFileTabs(
      key,
      FileTabs(
        files: files.contains(path)
            ? files
            : List.unmodifiable([...files]..insert(at, path)),
        shown: path,
        held: fileTabs[key]?.held ?? const [],
        sources: fileTabs[key]?.sources ?? const {},
        changes: fileTabs[key]?.changes ?? const {},
        places: fileTabs[key]?.places ?? const {},
        anchors: fileTabs[key]?.anchors ?? const {},
        panels: fileTabs[key]?.panels ?? const {},
        askedBy: Map.unmodifiable({
          for (final MapEntry(key: other, :value)
              in (tabs?.askedBy ?? const <String, String>{}).entries)
            if (other != path) other: value,
          path: ?from,
        }),
      ),
    );
  }

  /// The tab of changes [path] open beside the console of the row [key], as
  /// [withFileOpened] opens it, with their list in the right panel whatever
  /// it showed over them before: the owner asked for the changes, not for
  /// the tab they are in.
  WindowLayout withChangesOpened(String key, String path) {
    final opened = withFileOpened(key, path);
    final tabs = opened.fileTabs[key];
    if (tabs == null || !tabs.panels.containsKey(path)) return opened;
    return opened._withPanels(key, tabs, {...tabs.panels}..remove(path));
  }

  /// The file [path] of the row [key] shown, or its console for null; a
  /// file not open there changes nothing.
  WindowLayout withFileShown(String key, String? path) {
    final tabs = fileTabs[key];
    if (tabs == null || tabs.shown == path) return this;
    if (path != null && !tabs.files.contains(path)) return this;
    return _withFileTabs(
      key,
      FileTabs(
        files: tabs.files,
        shown: path,
        held: tabs.held,
        sources: tabs.sources,
        changes: tabs.changes,
        places: tabs.places,
        anchors: tabs.anchors,
        panels: tabs.panels,
        askedBy: tabs.askedBy,
      ),
    );
  }

  /// The file [path] of the row [key] shown as [look]; a file not open
  /// there changes nothing. A tab opens as [MdLook.text]. [MdLook.changes]
  /// keeps the look the file had under it ([FileTabs.sources]), shown when
  /// the changes go; another look takes the file out of
  /// [FileTabs.changes].
  WindowLayout withFileLook(String key, String path, MdLook look) {
    final tabs = fileTabs[key];
    if (tabs == null || !tabs.files.contains(path)) return this;
    final changes = look == MdLook.changes;
    final source = switch (look) {
      MdLook.source => true,
      MdLook.text => false,
      MdLook.changes => tabs.sources.contains(path),
    };
    if (tabs.sources.contains(path) == source &&
        tabs.changes.contains(path) == changes) {
      return this;
    }
    return _withFileTabs(
      key,
      FileTabs(
        files: tabs.files,
        shown: tabs.shown,
        held: tabs.held,
        sources: Set.unmodifiable({
          for (final other in tabs.sources)
            if (other != path) other,
          if (source) path,
        }),
        changes: Set.unmodifiable({
          for (final other in tabs.changes)
            if (other != path) other,
          if (changes) path,
        }),
        places: tabs.places,
        anchors: tabs.anchors,
        panels: tabs.panels,
        askedBy: tabs.askedBy,
      ),
    );
  }

  /// The file [path] of the row [key] read from [place], the source offset
  /// at its top, or an html page's scroll in points, at its [anchor] (task
  /// 394); a file not open there changes nothing.
  WindowLayout withFilePlace(
    String key,
    String path,
    int place, {
    String? anchor,
  }) {
    final tabs = fileTabs[key];
    if (tabs == null || !tabs.files.contains(path) || place < 0) return this;
    // A place in the page's address, as its script gives it; `''` is none.
    if (anchor != null && !isPagePlace(anchor)) anchor = null;
    if (tabs.places[path] == place && tabs.anchors[path] == anchor) {
      return this;
    }
    return _withFileTabs(
      key,
      FileTabs(
        files: tabs.files,
        shown: tabs.shown,
        held: tabs.held,
        sources: tabs.sources,
        changes: tabs.changes,
        places: Map.unmodifiable({...tabs.places, path: place}),
        anchors: Map.unmodifiable({
          for (final MapEntry(key: other, :value) in tabs.anchors.entries)
            if (other != path) other: value,
          path: ?anchor,
        }),
        panels: tabs.panels,
        askedBy: tabs.askedBy,
      ),
    );
  }

  /// The file [path] of the row [key] carried to [to] among its files, as
  /// they stand once it is taken out; past the last it goes last. A file not
  /// open there, or one let go where it stood, changes nothing. The owner's
  /// word of 2026-11-12: «сделать перенос вкладов файлов». A task held
  /// ([FileTabs.held]) stays where it is, and no tab goes among those open
  /// ([FileTabs.heldOpen]).
  WindowLayout withFileMoved(String key, String path, int to) {
    final tabs = fileTabs[key];
    final at = tabs?.files.indexOf(path) ?? -1;
    if (tabs == null || at < 0 || tabs.held.contains(path)) return this;
    final files = [...tabs.files]..removeAt(at);
    final place = to.clamp(tabs.heldOpen.length, files.length);
    if (place == at) return this;
    files.insert(place, path);
    return _withFileTabs(
      key,
      FileTabs(
        files: List.unmodifiable(files),
        shown: tabs.shown,
        held: tabs.held,
        sources: tabs.sources,
        changes: tabs.changes,
        places: tabs.places,
        anchors: tabs.anchors,
        panels: tabs.panels,
        askedBy: tabs.askedBy,
      ),
    );
  }

  /// The file [from] of the row [key] at its new path [to], in its place,
  /// with its look and the place it was read at: its folder was renamed. A
  /// file not open there changes nothing. One open at [to] already keeps
  /// its own place, look and read place, and [from] closes, the tab at [to]
  /// shown if [from] was.
  ///
  /// Not [same], [to] is another file a passing tab goes on to: where
  /// [from] was read stays behind, and so does the look of
  /// [MdLook.changes], as only a press in the Changes
  /// block gives it (the owner on 2026-12-14: «Обычный: «Изменения» ставит
  /// только блок «Изменения»»).
  WindowLayout withFileRenamed(
    String key,
    String from,
    String to, {
    bool same = true,
  }) {
    final tabs = fileTabs[key];
    if (tabs == null || from == to || !tabs.files.contains(from)) return this;
    if (tabs.files.contains(to)) {
      final closed = withFileClosed(key, from);
      return tabs.shown == from ? closed.withFileShown(key, to) : closed;
    }
    return _withFileTabs(
      key,
      FileTabs(
        files: List.unmodifiable([
          for (final path in tabs.files) path == from ? to : path,
        ]),
        shown: tabs.shown == from ? to : tabs.shown,
        held: List.unmodifiable([
          for (final path in tabs.held) path == from ? to : path,
        ]),
        sources: Set.unmodifiable({
          for (final path in tabs.sources) path == from ? to : path,
        }),
        changes: Set.unmodifiable({
          for (final path in tabs.changes)
            if (path != from) path else if (same) to,
        }),
        places: Map.unmodifiable({
          for (final MapEntry(key: path, :value) in tabs.places.entries)
            if (path != from) path: value else if (same) to: value,
        }),
        anchors: Map.unmodifiable({
          for (final MapEntry(key: path, :value) in tabs.anchors.entries)
            if (path != from) path: value else if (same) to: value,
        }),
        panels: Map.unmodifiable({
          for (final MapEntry(key: path, :value) in tabs.panels.entries)
            if (path != from) path: value else if (same) to: value,
        }),
        askedBy: Map.unmodifiable({
          for (final MapEntry(key: path, :value) in tabs.askedBy.entries)
            if (path != from) path: value else if (same) to: value,
        }),
      ),
    );
  }

  /// The file [path] of the row [key] closed. Shown, it leaves the one on
  /// its left on the bar shown ([FileTabs.barOrder], as its cross does: the
  /// review of task 623), the console when it was the first, or the first
  /// after the items held, which stand beside the console (task 507). An
  /// item the row's session holds stays held ([FileTabs.held]), its tab
  /// closed till it is opened again or let go: task 238, requirement 8, «Пока
  /// сессия держит пункт, закрытая вкладка сама не возвращается».
  WindowLayout withFileClosed(String key, String path) {
    final tabs = fileTabs[key];
    final at = tabs?.files.indexOf(path) ?? -1;
    if (tabs == null || at < 0) return this;
    final files = [...tabs.files]..removeAt(at);
    final held = tabs.held.contains(path);
    final order = tabs.barOrder;
    final place = order.indexOf(path);
    final shown = tabs.shown != path
        ? tabs.shown
        : place == 0 || (tabs.held.contains(order[place - 1]) && !held)
        ? null
        : order[place - 1];
    return _withFileTabs(
      key,
      files.isEmpty && tabs.held.isEmpty
          ? null
          : FileTabs(
              files: List.unmodifiable(files),
              shown: shown,
              held: tabs.held,
              sources: Set.unmodifiable({
                for (final other in tabs.sources)
                  if (other != path) other,
              }),
              changes: Set.unmodifiable({
                for (final other in tabs.changes)
                  if (other != path) other,
              }),
              places: Map.unmodifiable({
                for (final MapEntry(key: other, :value) in tabs.places.entries)
                  if (other != path) other: value,
              }),
              anchors: Map.unmodifiable({
                for (final MapEntry(key: other, :value) in tabs.anchors.entries)
                  if (other != path) other: value,
              }),
              panels: Map.unmodifiable({
                for (final MapEntry(key: other, :value) in tabs.panels.entries)
                  if (other != path) other: value,
              }),
              askedBy: Map.unmodifiable({
                for (final MapEntry(key: other, :value) in tabs.askedBy.entries)
                  if (other != path) other: value,
              }),
            ),
    );
  }

  /// Only the tabs of new tracker items (`trackerNewTabPath`) [kept] says
  /// are there, the others closed ([withFileClosed]); the same layout when
  /// none go. As the window starts: a tab comes back with its draft
  /// (task 336), one whose draft is gone goes.
  WindowLayout withNewItemTabsKept(bool Function(String path) kept) {
    var layout = this;
    for (final MapEntry(:key, value: tabs) in fileTabs.entries) {
      for (final path in tabs.files) {
        if (trackerNewTabOf(path) != null && !kept(path)) {
          layout = layout.withFileClosed(key, path);
        }
      }
    }
    return layout;
  }

  /// Only the tabs of the rows [live] says are there; the same layout when
  /// none go.
  WindowLayout withFileTabsKept(bool Function(String key) live) {
    if (fileTabs.keys.every(live)) return this;
    return copyWith(
      fileTabs: Map.unmodifiable({
        for (final MapEntry(:key, :value) in fileTabs.entries)
          if (live(key)) key: value,
      }),
    );
  }

  /// The tracker's tasks each row's session holds now, [heldNow] by the
  /// row's key, pinned beside its console ([FileTabs.held]) in the order
  /// taken: one held before stays where it stands, open or closed, one new
  /// goes after them, those of one list in its order. One new opens no tab
  /// of its own: «сейчас когда сессия береёт эпик/задачи, их вкладки
  /// открываются. пусть не открываются» (the owner, 2026-12-27, task 576).
  /// What was open stays open: its tab beside this console, held by another
  /// row, and the tab [read] on a page. One no longer held leaves the row: its
  /// tab goes, and the console is shown if it was. One in [unsure], whose
  /// holder the window cannot judge yet, stays as it is held, open or closed,
  /// unless another row holds it now. A tab closed while held does not come
  /// back here: task 238, requirement 8.
  ///
  /// The tab [read] on a project's or a section's page leaves it once taken,
  /// the centre going with it; the files read there stay. One not read opens
  /// none at the console, and leaves a project's page by the window's word
  /// (`TrackerHeldTabs`, task 623). A tab [read] that [ItemRead.stays] is not
  /// taken off its page. The tab shown stays shown. The same layout when
  /// nothing changes.
  ///
  /// Task 62 of the tracker: «если задач несколько, то все в порядке взятия
  /// в работу»; task 125, `docs/records/2026-12-05-tracker-tab-rework-design.md`,
  /// «Сессия берёт пункт» and «Сессия отпускает пункт».
  WindowLayout withTasksHeld(
    Map<String, List<String>> heldNow, {
    Set<String> unsure = const {},
    ItemRead? read,
  }) {
    final taken = {for (final paths in heldNow.values) ...paths};
    final leaves = read != null && !read.stays && isPageTabsKey(read.key)
        ? read
        : null;
    // The items open now where a session taking them brings them from, read
    // before any row changes: the order of the rows is no matter.
    final open = {
      ?leaves?.path,
      for (final tabs in fileTabs.values)
        for (final path in tabs.files)
          if (tabs.held.contains(path)) path,
    };
    var layout = this;
    final fresh = <String>{};
    for (final key in {...fileTabs.keys, ...heldNow.keys}) {
      final tabs = layout.fileTabs[key];
      final was = tabs?.held ?? const <String>[];
      final now = heldNow[key] ?? const <String>[];
      final held = <String>{
        for (final path in was)
          if (now.contains(path) ||
              unsure.contains(path) && !taken.contains(path))
            path,
        ...now,
      }.toList();
      if (listEquals(held, was)) continue;
      final let = {
        for (final path in was)
          if (!held.contains(path)) path,
      };
      // What it closed there stands on its board after a restart too.
      layout = layout.withLeftProjects(key, {
        for (final path in let) ?trackerTabOf(path)?.project,
      });
      final come = [
        for (final path in held)
          if (!was.contains(path)) path,
      ];
      fresh.addAll(come);
      // The ones held open stand first, a tab closed while held staying
      // closed, and of those new the ones open already.
      final files = <String>{
        for (final path in held)
          if (come.contains(path) && open.contains(path) ||
              (tabs?.files.contains(path) ?? false))
            path,
        for (final path in tabs?.files ?? const <String>[])
          if (!let.contains(path)) path,
      };
      final shown = tabs?.shown;
      layout = layout._withFileTabs(
        key,
        files.isEmpty && held.isEmpty
            ? null
            : FileTabs(
                files: List.unmodifiable(files),
                shown: let.contains(shown) ? null : shown,
                held: List.unmodifiable(held),
                sources: Set.unmodifiable({
                  for (final path in tabs?.sources ?? const <String>{})
                    if (!let.contains(path)) path,
                }),
                changes: Set.unmodifiable({
                  for (final path in tabs?.changes ?? const <String>{})
                    if (!let.contains(path)) path,
                }),
                places: Map.unmodifiable({
                  if (tabs != null)
                    for (final MapEntry(:key, :value) in tabs.places.entries)
                      if (!let.contains(key)) key: value,
                }),
                anchors: Map.unmodifiable({
                  if (tabs != null)
                    for (final MapEntry(:key, :value) in tabs.anchors.entries)
                      if (!let.contains(key)) key: value,
                }),
                panels: Map.unmodifiable({
                  if (tabs != null)
                    for (final MapEntry(:key, :value) in tabs.panels.entries)
                      if (!let.contains(key)) key: value,
                }),
                askedBy: tabs?.askedBy ?? const {},
              ),
      );
    }
    return leaves != null && fresh.contains(leaves.path)
        ? layout.withFileClosed(leaves.key, leaves.path)
        : layout;
  }

  /// The tracker's tabs at the paths [moves] names, each from its old path
  /// to its new, in every row it is open in: a routine's from its number to
  /// its key (task 426). A tab at the new path already keeps its own. The
  /// files opened from one are opened from its new path
  /// ([FileTabs.askedBy]).
  WindowLayout withTrackerTabsRenamed(Map<String, String> moves) {
    var next = this;
    for (final MapEntry(:key, value: tabs) in fileTabs.entries) {
      if (tabs.askedBy.values.any(moves.containsKey)) {
        next = next._withFileTabs(
          key,
          FileTabs(
            files: tabs.files,
            shown: tabs.shown,
            held: tabs.held,
            sources: tabs.sources,
            changes: tabs.changes,
            places: tabs.places,
            anchors: tabs.anchors,
            panels: tabs.panels,
            askedBy: Map.unmodifiable({
              for (final MapEntry(key: path, value: item)
                  in tabs.askedBy.entries)
                path: moves[item] ?? item,
            }),
          ),
        );
      }
      for (final MapEntry(key: from, value: to) in moves.entries) {
        next = next.withFileRenamed(key, from, to);
      }
    }
    return next;
  }

  /// The tracker's tab [path] moved from the row or page [from] to [to],
  /// last there, not shown. The same layout when [from] has no such tab.
  WindowLayout withTrackerTabMoved(String from, String path, String to) {
    if (!(fileTabs[from]?.files.contains(path) ?? false)) return this;
    final layout = withFileClosed(from, path);
    final tabs = layout.fileTabs[to];
    if (tabs?.files.contains(path) ?? false) return layout;
    return layout._withFileTabs(
      to,
      FileTabs(
        files: List.unmodifiable([...?tabs?.files, path]),
        shown: tabs?.shown,
        held: tabs?.held ?? const [],
        sources: tabs?.sources ?? const {},
        changes: tabs?.changes ?? const {},
        places: tabs?.places ?? const {},
        anchors: tabs?.anchors ?? const {},
        panels: tabs?.panels ?? const {},
        askedBy: tabs?.askedBy ?? const {},
      ),
    );
  }

  /// The tracker's tabs of the row [from] gone to the places [moves] names
  /// for them, by path, as [withTrackerTabMoved] moves one: last there, a
  /// tab there already not doubled. The tab [shown], if it moved, is shown at
  /// its place. Task 234:
  /// the tabs of a row that left the window, and the centre's with them,
  /// in one change.
  WindowLayout withTrackerTabsLeft(
    String from,
    Map<String, String> moves, {
    String? shown,
  }) {
    var layout = this;
    for (final MapEntry(key: path, value: to) in moves.entries) {
      layout = layout.withTrackerTabMoved(from, path, to);
    }
    if (moves[shown] case final to? when shown != null) {
      layout = layout.withFileShown(to, shown);
    }
    return layout;
  }

  WindowLayout _withFileTabs(String key, FileTabs? tabs) {
    if (fileTabs[key] == tabs) return this;
    return copyWith(
      fileTabs: Map.unmodifiable({
        for (final MapEntry(key: other, :value) in fileTabs.entries)
          if (other != key) other: value,
        key: ?tabs,
      }),
    );
  }

  /// The epic [epic] of the tracker of [project] [folded] or open; a project
  /// with no folded epic left is dropped.
  WindowLayout withTrackerFolded(
    String project,
    int epic, {
    required bool folded,
  }) {
    final kept = trackerFolded[project] ?? const <int>{};
    if (folded == kept.contains(epic)) return this;
    final now = {...kept};
    if (folded) {
      now.add(epic);
    } else {
      now.remove(epic);
    }
    return copyWith(
      trackerFolded: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerFolded.entries)
          if (key != project) key: value,
        if (now.isNotEmpty) project: Set<int>.unmodifiable(now),
      }),
    );
  }

  /// Whether the page of epic [epic] of the tracker of [project] was left on
  /// its tab «Conversation» ([trackerEpicTalks]).
  bool trackerEpicTalkOf(String project, int epic) =>
      trackerEpicTalks[project]?.contains(epic) ?? false;

  /// The page of epic [epic] of the tracker of [project] left on
  /// «Conversation», or on «Tasks»; a project with no epic left on the first
  /// is dropped.
  WindowLayout withTrackerEpicTalk(
    String project,
    int epic, {
    required bool talk,
  }) {
    if (trackerEpicTalkOf(project, epic) == talk) return this;
    final now = {
      for (final number in trackerEpicTalks[project] ?? const <int>{})
        if (number != epic) number,
      if (talk) epic,
    };
    return copyWith(
      trackerEpicTalks: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerEpicTalks.entries)
          if (key != project) key: value,
        if (now.isNotEmpty) project: Set<int>.unmodifiable(now),
      }),
    );
  }

  /// How the page of the project in [folder] was left ([projectPages]).
  ProjectPageLayout projectPageOf(String folder) =>
      projectPages[folder] ?? const ProjectPageLayout();

  /// [page] as the page of the project in [folder]; one as it starts is
  /// dropped.
  WindowLayout withProjectPage(String folder, ProjectPageLayout page) {
    if (projectPageOf(folder) == page) return this;
    return copyWith(
      projectPages: Map.unmodifiable({
        for (final MapEntry(:key, :value) in projectPages.entries)
          if (key != folder) key: value,
        if (!page.isDefault) folder: page,
      }),
    );
  }

  /// The tasks of the epic [epic] in the group kept by [slot]
  /// ([trackerGroupKey]) [shown] or folded ([trackerGroupsShown]); a slot
  /// with none shown left is dropped.
  WindowLayout withTrackerGroupShown(
    String slot,
    int epic, {
    required bool shown,
  }) {
    final kept = trackerGroupsShown[slot] ?? const <int>{};
    if (shown == kept.contains(epic)) return this;
    final now = {...kept};
    if (shown) {
      now.add(epic);
    } else {
      now.remove(epic);
    }
    return copyWith(
      trackerGroupsShown: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerGroupsShown.entries)
          if (key != slot) key: value,
        if (now.isNotEmpty) slot: Set<int>.unmodifiable(now),
      }),
    );
  }

  /// The key of [group] of the block kept by [block] in
  /// [trackerGroupsShown]: `'<block>|working'`, `'<block>|pending'`; the
  /// closed ones by [block] alone, as before the groups.
  static String trackerGroupKey(String block, TrackerEpicGroup group) =>
      group == TrackerEpicGroup.closed ? block : '$block|${group.name}';

  /// The [group] of the epic [epic]'s tasks in the block kept by [block]
  /// [folded] or shown ([withTrackerGroupShown], task 245).
  WindowLayout withTrackerGroupFolded(
    String block,
    TrackerEpicGroup group,
    int epic, {
    required bool folded,
  }) => withTrackerGroupShown(
    trackerGroupKey(block, group),
    epic,
    shown: !folded,
  );

  /// The tasks of kind [type] in the tracker of [project] [hidden] from the
  /// panel or shown; a project that hides none is dropped.
  WindowLayout withTrackerTypeHidden(
    String project,
    TrackerTypeKey? type, {
    required bool hidden,
  }) {
    final kept = trackerHiddenTypes[project] ?? const <TrackerTypeKey?>{};
    if (hidden == kept.contains(type)) return this;
    final now = {...kept};
    if (hidden) {
      now.add(type);
    } else {
      now.remove(type);
    }
    return copyWith(
      trackerHiddenTypes: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerHiddenTypes.entries)
          if (key != project) key: value,
        if (now.isNotEmpty) project: Set<TrackerTypeKey?>.unmodifiable(now),
      }),
    );
  }

  /// The tasks of [block] ([TrackerShelf.keyOf]) whose day of the date
  /// field [field] falls in [period] [hidden] from the panel or shown
  /// ([trackerHiddenPeriods], task 425); a field that hides none is
  /// dropped, and a block with none left.
  WindowLayout withTrackerPeriodHidden(
    String block,
    String field,
    TrackerDatePeriod period, {
    required bool hidden,
  }) {
    final fields = trackerHiddenPeriods[block] ?? const {};
    final kept = fields[field] ?? const <TrackerDatePeriod>{};
    if (hidden == kept.contains(period)) return this;
    final now = {...kept};
    if (hidden) {
      now.add(period);
    } else {
      now.remove(period);
    }
    final next = <String, Set<TrackerDatePeriod>>{
      for (final MapEntry(:key, :value) in fields.entries)
        if (key != field) key: value,
      if (now.isNotEmpty) field: Set<TrackerDatePeriod>.unmodifiable(now),
    };
    return copyWith(
      trackerHiddenPeriods: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerHiddenPeriods.entries)
          if (key != block) key: value,
        if (next.isNotEmpty)
          block: Map<String, Set<TrackerDatePeriod>>.unmodifiable(next),
      }),
    );
  }

  /// The block of the tracker kept by [block] ([TrackerShelf.keyOf]) with
  /// every kind and every period shown (tasks 82, 125 and 425): the cross of
  /// its heading.
  WindowLayout withTrackerFilterUsual(String block) {
    if (!trackerHiddenTypes.containsKey(block) &&
        !trackerHiddenPeriods.containsKey(block)) {
      return this;
    }
    return copyWith(
      trackerHiddenTypes: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerHiddenTypes.entries)
          if (key != block) key: value,
      }),
      trackerHiddenPeriods: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerHiddenPeriods.entries)
          if (key != block) key: value,
      }),
    );
  }

  /// The dividers and the column of tab buttons: what stands in the row
  /// beside the areas.
  double get _between =>
      dividerWidth + (rightShut ? 0 : dividerWidth) + tabRailWidth;

  /// The narrowest the window may be: every visible area at its minimum,
  /// and the column of tab buttons. The host asks no more of a screen than
  /// it has.
  double minimumWindowWidth() =>
      _centreLeast +
      _between +
      limitsOf(WindowSide.left).$1 +
      (rightShut ? 0 : limitsNow(WindowSide.right).$1);

  /// The narrowest the areas are laid out at, in a window that has no room
  /// for [minimumWindowWidth].
  double leastDrawnWidth() =>
      _yielding(WindowNumber.centreLeast) +
      _between +
      _yielding(WindowNumber.leftLeast) +
      (rightShut ? 0 : _rightYielding);

  double get _rightYielding => listsChanges
      ? limitsNow(WindowSide.right).$1
      : _yielding(WindowNumber.rightLeast);

  /// The widths the sides are drawn at in a window this wide. The owner's
  /// widths while they fit; when they do not, the right gives way first,
  /// down to its minimum, then the left. A window narrower than the minimum
  /// — a frame restored on a smaller screen, minimums larger than the screen
  /// — takes them, in the same order, down to where the defaults have them,
  /// and leaves the centre what is left.
  ({double left, double right}) fittedWidths(double windowWidth) {
    var left = leftWidth;
    var right = rightShut ? 0.0 : _rightNow;
    var short = left + right + _between + _centreLeast - windowWidth;
    if (short > 0 && !rightShut) {
      final given = math.min(short, right - limitsNow(WindowSide.right).$1);
      right -= given;
      short -= given;
    }
    if (short > 0) {
      final given = math.min(short, left - limitsOf(WindowSide.left).$1);
      left -= given;
      short -= given;
    }
    if (short > 0 && !rightShut) {
      final given = math.min(short, right - _rightYielding);
      right -= given;
      short -= given;
    }
    if (short > 0) {
      left -= math.min(short, left - _yielding(WindowNumber.leftLeast));
    }
    return (left: left, right: right);
  }

  /// How wide the centre is drawn in a window [windowWidth] wide: what the
  /// sides, the dividers and the column of tab buttons leave it
  /// ([fittedWidths]).
  double centreWidth(double windowWidth) {
    final width = math.max(windowWidth, leastDrawnWidth());
    final drawn = fittedWidths(width);
    return width - drawn.left - drawn.right - _between;
  }

  /// How wide the centre of a window [windowWidth] wide is once it leaves
  /// the changes it shows, as wide as it is with none: the console under
  /// them lies at this width, or its program would draw its whole screen
  /// anew at each look at them and each way back.
  double consoleWidth(double windowWidth) =>
      atChanges(null).centreWidth(windowWidth);

  /// The panel's old arrangement, taken over once: every block it had in
  /// its order, each in its home tab, the hidden ones last there as there is
  /// no hiding now; and its chart rows. The agents' own switch is not
  /// carried: the agents are not hidden in the window, and folding the left
  /// side for them would take the window's main list away on the owner's
  /// first launch of it.
  ///
  /// Nothing to take over is a settled layout too, or the next snapshot
  /// would be asked again forever.
  WindowLayout seeded(List<CompactBlockChoice>? compactBlocks) {
    if (compactBlocks == null) return copyWith(arranged: true);
    // The blocks of the tracker but its own, which no panel named, stand
    // where a layout written before them puts them ([arrangedBlocks]):
    // around the tracker's, not last in enum order.
    final named = {
      for (final block in compactBlocks)
        compactBlockNamed(block.id)?.name ?? block.id,
    };
    final overTracker = {
      CompactBlockKind.trackerWorking.name,
      CompactBlockKind.trackerReleases.name,
      CompactBlockKind.trackerRoutineManual.name,
      CompactBlockKind.trackerRoutineOnce.name,
      CompactBlockKind.trackerRoutine.name,
      CompactBlockKind.trackerRoutineEvent.name,
      CompactBlockKind.trackerRoutineArchive.name,
      CompactBlockKind.trackerDeferred.name,
      CompactBlockKind.trackerArchive.name,
    };
    final rows = [
      for (final row in arrangedBlockRows(compactBlocks))
        if (movable.contains(CompactBlockKind.values.byName(row.id)) &&
            (named.contains(row.id) || !overTracker.contains(row.id)))
          row,
    ];
    final blocks = arrangedOnce(
      const [],
      spreadOverTabs(
        [for (final row in rows) CompactBlockKind.values.byName(row.id)],
        hidden: {
          for (final row in rows)
            if (!row.shown) CompactBlockKind.values.byName(row.id),
        },
      ).entries,
    );
    return copyWith(
      left: blocks.left,
      tabs: blocks.tabs,
      chartRows: arrangedChartRows(compactBlocks),
      arranged: true,
    );
  }

  /// Given [left] or [tabs], the blocks are held as every panel holds them
  /// ([tidyBlocks]), and one that stands nowhere stays away; given neither, they
  /// are kept as they are. A field that may be null is given as a function, whose null takes
  /// it away; what the centre shows goes by [showing] and [withTerminals],
  /// which hold its fields together.
  WindowLayout copyWith({
    List<CompactBlockKind>? left,
    Map<SidePanel, List<CompactBlockKind>>? tabs,
    Map<OwnPanel, PanelLook>? own,
    Map<SidePanel, PanelScope>? scopes,
    Set<CompactBlockKind>? notAtHome,
    List<CompactBlockChoice>? chartRows,
    double? leftWidth,
    double? rightWidth,
    DashboardSection? centre,
    String? Function()? centreJob,
    String? Function()? centreTerminal,
    KeptThread? Function()? centreThread,
    String? Function()? centreProject,
    List<KeptTerminal>? terminals,
    List<String>? unmarkedLaunches,
    bool? arranged,
    bool? signsMove,
    bool? reviewsShown,
    SignStyle? signStyle,
    Duration? sendDelay,
    bool? actionLog,
    String? Function()? codeEditor,
    String? Function()? consoleFont,
    int? Function()? consoleWeight,
    int? Function()? consoleBold,
    Map<String, String?>? todoFiles,
    KeptBlocks? keptBlocks,
    KeptQueues? keptQueues,
    Set<String>? trackerAllReleases,
    Set<String>? trackerArchiveByNumber,
    Map<String, String>? trackerRowOrder,
    Set<String>? trackerRoutinePausedShown,
    Map<String, Set<int>>? trackerFolded,
    Map<String, Set<int>>? trackerGroupsShown,
    Map<String, Set<int>>? trackerEpicTalks,
    Map<String, ProjectPageLayout>? projectPages,
    Map<String, Set<TrackerTypeKey?>>? trackerHiddenTypes,
    Map<String, Map<String, Set<TrackerDatePeriod>>>? trackerHiddenPeriods,
    Map<String, TabMemory>? tabMemory,
    String? place,
    String? blocksPlace,
    Set<TabNeed>? missing,
    GuestUnder? guestUnder,
    ({String row, String path})? Function()? changesAt,
    SessionHeading? sessionHeading,
    Map<String, FileTabs>? fileTabs,
    HistoryDrawerPlace? historyDrawer,
    Map<String, SessionPanes>? sessionPanes,
    Map<DrawerKind, DrawerColour>? drawerColours,
    Map<CompactBlockKind, DrawerColour>? blockColours,
    Map<String, List<String>>? explorerOpen,
    double? changesWidth,
    PictureView? pictureView,
    Map<String, int>? settingsOwed,
    WindowValues? values,
  }) {
    final blocks = left == null && tabs == null
        ? (left: this.left, tabs: this.tabs)
        : tidyBlocks(left ?? this.left, tabs ?? this.tabs);
    return WindowLayout._(
      left: blocks.left,
      tabs: blocks.tabs,
      own: own ?? this.own,
      scopes: scopes ?? this.scopes,
      notAtHome: _awayFromHome(notAtHome ?? this.notAtHome, blocks),
      chartRows: chartRows ?? this.chartRows,
      leftWidth: leftWidth ?? this.leftWidth,
      rightWidth: rightWidth ?? this.rightWidth,
      centre: centre ?? this.centre,
      centreJob: centreJob == null ? this.centreJob : centreJob(),
      centreTerminal: centreTerminal == null
          ? this.centreTerminal
          : centreTerminal(),
      centreThread: centreThread == null ? this.centreThread : centreThread(),
      centreProject: centreProject == null
          ? this.centreProject
          : centreProject(),
      terminals: terminals ?? this.terminals,
      unmarkedLaunches: unmarkedLaunches ?? this.unmarkedLaunches,
      arranged: arranged ?? this.arranged,
      signsMove: signsMove ?? this.signsMove,
      reviewsShown: reviewsShown ?? this.reviewsShown,
      signStyle: signStyle ?? this.signStyle,
      sendDelay: sendDelay ?? this.sendDelay,
      actionLog: actionLog ?? this.actionLog,
      codeEditor: codeEditor == null ? this.codeEditor : codeEditor(),
      consoleFont: consoleFont == null ? this.consoleFont : consoleFont(),
      consoleWeight: consoleWeight == null
          ? this.consoleWeight
          : consoleWeight(),
      consoleBold: consoleBold == null ? this.consoleBold : consoleBold(),
      todoFiles: todoFiles ?? this.todoFiles,
      waitingOnlyAtFirst: waitingOnlyAtFirst,
      keptBlocks: keptBlocks ?? this.keptBlocks,
      keptQueues: keptQueues ?? this.keptQueues,
      trackerAllReleases: trackerAllReleases ?? this.trackerAllReleases,
      trackerArchiveByNumber:
          trackerArchiveByNumber ?? this.trackerArchiveByNumber,
      trackerRowOrder: trackerRowOrder ?? this.trackerRowOrder,
      trackerRoutinePausedShown:
          trackerRoutinePausedShown ?? this.trackerRoutinePausedShown,
      trackerFolded: trackerFolded ?? this.trackerFolded,
      trackerGroupsShown: trackerGroupsShown ?? this.trackerGroupsShown,
      trackerEpicTalks: trackerEpicTalks ?? this.trackerEpicTalks,
      projectPages: projectPages ?? this.projectPages,
      trackerHiddenTypes: trackerHiddenTypes ?? this.trackerHiddenTypes,
      trackerHiddenPeriods: trackerHiddenPeriods ?? this.trackerHiddenPeriods,
      tabMemory: tabMemory ?? this.tabMemory,
      place: place ?? this.place,
      blocksPlace: blocksPlace ?? this.blocksPlace,
      missing: missing ?? this.missing,
      guestUnder: guestUnder ?? this.guestUnder,
      changesAt: changesAt == null ? this.changesAt : changesAt(),
      sessionHeading: sessionHeading ?? this.sessionHeading,
      fileTabs: fileTabs ?? this.fileTabs,
      historyDrawer: historyDrawer ?? this.historyDrawer,
      sessionPanes: sessionPanes ?? this.sessionPanes,
      drawerColours: drawerColours ?? this.drawerColours,
      blockColours: blockColours ?? this.blockColours,
      explorerOpen: explorerOpen ?? this.explorerOpen,
      changesWidth: changesWidth ?? this.changesWidth,
      pictureView: pictureView ?? this.pictureView,
      settingsOwed: settingsOwed ?? this.settingsOwed,
      values: values ?? this.values,
    );
  }

  /// Of [kinds], those still on some panel and not on their home tab, where the
  /// owner put them back otherwise.
  static Set<CompactBlockKind> _awayFromHome(
    Set<CompactBlockKind> kinds,
    TabBlocks blocks,
  ) => kinds.isEmpty
      ? kinds
      : Set.unmodifiable({
          for (final kind in kinds)
            if (!(blocks.tabs[PanelTab.homeOf(kind)]?.contains(kind) ??
                    false) &&
                (blocks.left.contains(kind) ||
                    blocks.tabs.values.any((side) => side.contains(kind))))
              kind,
        });

  Map<String, Object?> toJson() => {
    'version': version,
    'left': [for (final kind in left) kind.name],
    'chart_rows': [for (final row in chartRows) row.toJson()],
    'left_width': leftWidth,
    'right_width': rightWidth,
    'centre': centre.name,
    'centre_job': ?centreJob,
    'centre_terminal': ?centreTerminal,
    if (centreThread case (:final folder, :final thread))
      'centre_thread': {'folder': folder, 'thread': thread},
    'centre_project': ?centreProject,
    if (terminals.isNotEmpty)
      'terminals': [
        for (final kept in terminals)
          {
            'id': kept.id,
            'folder': kept.folder,
            if (kept.routine case final routine?) ...{
              'routine_project': routine.project,
              'routine': routine.key,
            },
          },
      ],
    if (unmarkedLaunches.isNotEmpty) 'unmarked_launches': unmarkedLaunches,
    'arranged': arranged,
    'signs_move': signsMove,
    'reviews_shown': reviewsShown,
    'sign_style': signStyle.name,
    'send_delay_ms': sendDelay.inMilliseconds,
    'action_log': actionLog,
    if (settingsOwed.isNotEmpty) 'settings_owed': settingsOwed,
    if (!values.isEmpty) 'window_values': values.toJson(),
    'session_heading': sessionHeading.toJson(),
    'code_editor': ?codeEditor,
    'console_font': ?consoleFont,
    'console_weight': ?consoleWeight,
    'console_bold': ?consoleBold,
    // Null values are written: they are the owner's «no todo here».
    'todo_files': todoFiles,
    if (waitingOnlyAtFirst) 'tracker_waiting_only': true,
    'kept_blocks': keptBlocks.toJson(),
    if (keptQueues.projects.isNotEmpty) 'queues': keptQueues.toJson(),
    // Null values are written: they are the first of their tabs.
    if (guestUnder.isNotEmpty)
      'guest_under': {
        for (final MapEntry(key: guest, value: over) in guestUnder.entries)
          guest.name: over?.name,
      },
    if (trackerAllReleases.isNotEmpty)
      'tracker_all_releases': [...trackerAllReleases]..sort(),
    if (trackerArchiveByNumber.isNotEmpty)
      'tracker_archive_by_number': [...trackerArchiveByNumber]..sort(),
    if (trackerRowOrder.isNotEmpty) 'tracker_row_order': trackerRowOrder,
    if (trackerRoutinePausedShown.isNotEmpty)
      'tracker_routine_paused_shown': [...trackerRoutinePausedShown]..sort(),
    if (trackerFolded.isNotEmpty)
      'tracker_folded': {
        for (final MapEntry(key: project, value: epics)
            in trackerFolded.entries)
          project: [...epics]..sort(),
      },
    if (trackerGroupsShown.isNotEmpty)
      'tracker_closed_shown': {
        for (final MapEntry(key: block, value: epics)
            in trackerGroupsShown.entries)
          block: [...epics]..sort(),
      },
    if (trackerEpicTalks.isNotEmpty)
      'tracker_epic_talks': {
        for (final MapEntry(key: project, value: epics)
            in trackerEpicTalks.entries)
          project: [...epics]..sort(),
      },
    if (projectPages.isNotEmpty)
      'project_pages': {
        for (final MapEntry(key: project, value: page) in projectPages.entries)
          project: page.toJson(),
      },
    if (trackerHiddenPeriods.isNotEmpty)
      'tracker_hidden_periods': {
        for (final MapEntry(key: block, value: fields)
            in trackerHiddenPeriods.entries)
          block: {
            for (final MapEntry(key: field, value: periods) in fields.entries)
              field: [
                for (final period in TrackerDatePeriod.values)
                  if (periods.contains(period)) period.name,
              ],
          },
      },
    if (trackerHiddenTypes.isNotEmpty)
      'tracker_hidden_types': {
        for (final MapEntry(key: project, value: types)
            in trackerHiddenTypes.entries)
          project: [
            // The standard ones in their order, as before task 424, then a
            // project's own by their keys.
            for (final type in TrackerTypeKey.standard)
              if (types.contains(type)) type.key,
            ...[
              for (final type in types)
                if (type != null && !TrackerTypeKey.standard.contains(type))
                  type.key,
            ]..sort(),
            if (types.contains(null)) 'none',
          ],
      },
    'history_drawer': historyDrawer.toJson(),
    if (sessionPanes.isNotEmpty)
      'session_panes': {
        for (final MapEntry(key: row, value: panes) in sessionPanes.entries)
          row: panes.toJson(),
      },
    if (drawerColours.isNotEmpty)
      'drawer_colours': drawerColoursToJson(drawerColours),
    if (blockColours.isNotEmpty)
      'block_colours': blockColoursToJson(blockColours),
    if (explorerOpen.isNotEmpty) 'explorer_open': explorerOpen,
    if (changesWidth != defaultChangesWidth) 'changes_width': changesWidth,
    if (pictureView != PictureView.diff) 'picture_view': pictureView.name,
    if (fileTabs.isNotEmpty)
      'file_tabs': {
        for (final MapEntry(key: row, value: tabs) in fileTabs.entries)
          row: tabs.toJson(),
      },
    // A list rather than a map, for the order of the buttons. Its presence says the sides of before
    // have been read into it.
    'tabs': panelsToJson(tabs, own: own, scopes: scopes),
    'off': [for (final kind in off) kind.name],
    if (notAtHome.isNotEmpty)
      'not_at_home': [for (final kind in notAtHome) kind.name],
    // Written empty too: its presence says the old fold, `right_folded`, has
    // been read into it.
    'tab_memory': {
      for (final MapEntry(key: place, value: memory) in tabMemory.entries)
        place: tabMemoryJson(memory),
    },
  };

  String encode() => jsonEncode(toJson());

  /// What the memory held, or nothing when it held nothing this build can
  /// read. Never throws: a window that cannot come up because of what it wrote
  /// last time has no way to be told otherwise. A folder in it is written from
  /// [home] ([withItemPages]).
  static WindowLayout? decode(String? text, {String home = ''}) {
    if (text == null || text.isEmpty) return null;
    try {
      return fromJson(jsonDecode(text), home: home);
    } on FormatException {
      return null;
    }
  }

  /// As much of a stored layout as this build understands. Names it does not
  /// know and names said twice on a panel are dropped; a block the stored layout
  /// does not mention — new in this build — goes last in its home tab. One it
  /// says the owner took off every panel stays off them.
  ///
  /// A layout written before the tabs, or with no tab this build can read,
  /// has its sides spread over them ([spreadOverTabs]), and its right
  /// side's fold read as the fold of the centre with no project. Those keys
  /// are read for that alone, and never written again; what a build before
  /// kept of the console's panel, its width, is not read. A page or a tab
  /// this build has not — the World's, which left for an app of its own (task
  /// 557) — reads as Overview and as Health.
  static WindowLayout? fromJson(Object? value, {String home = ''}) {
    if (value is! Map) return null;
    final placed = <CompactBlockKind>{};
    List<CompactBlockKind> blocks(Object? names) {
      final found = <CompactBlockKind>[];
      if (names is! List) return found;
      for (final name in names) {
        final kind = panelBlockNamed(name);
        if (kind != null && placed.add(kind)) found.add(kind);
      }
      return found;
    }

    final left = blocks(value['left']);
    final panels = panelsFromJson(value['tabs']);
    Iterable<MapEntry<SidePanel, Iterable<CompactBlockKind>>>? tabs =
        panels?.blocks;
    final written = switch (value['version']) {
      final int said => said,
      _ => 0,
    };
    // Written before task 522: the routines in Tracker go to their own tab,
    // once, by the owner's «сделай отдельную вкладку для сценариев».
    if (tabs != null && written < 4) {
      tabs = blockOutOfTab(
        tabs,
        CompactBlockKind.trackerRoutine,
        home: PanelTab.tracker,
      );
    }
    // Before task 547: the runs in Health go to the Queues tab, once, by the
    // owner's «Переезжает на вкладку «Очереди»».
    if (tabs != null && written < 5) {
      tabs = blockOutOfTab(
        tabs,
        CompactBlockKind.loadDesk,
        home: PanelTab.health,
      );
    }
    final tabbed = tabs != null;
    if (tabs == null) {
      final right = blocks(value['right']);
      final console = blocks(value['console']);
      // Written before the console had a panel: the tasks go to it from
      // wherever they stood, by the owner's word of 2026-11-02, «по
      // умолчанию пусть там будет только один блок ToDo»; and from it to
      // their tab.
      if (value['console'] is! List) {
        left.remove(CompactBlockKind.trackerBacklog);
        right.remove(CompactBlockKind.trackerBacklog);
      }
      final hidden = <CompactBlockKind>{
        if (value['hidden'] case final List names)
          for (final name in names) ?movableNamed(name),
      };
      // A block hidden on the left goes to its tab as one hidden on the
      // right does, as there is no hiding now.
      tabs = spreadOverTabs([
        ...left,
        ...right,
        ...console,
      ], hidden: hidden).entries;
      left.removeWhere(hidden.contains);
    }
    final tabMemory = <String, TabMemory>{};
    if (value['tab_memory'] case final Map stored) {
      for (final MapEntry(key: place, value: memory) in stored.entries) {
        // The changes' tab is no project's: it is kept with the changes.
        if (tabMemoryFromJson(memory) case final read?
            when place is String && read.tab != PanelTab.changes) {
          tabMemory[place] = read;
        }
      }
    } else if (value['right_folded'] == true) {
      // Written before the memory: the right side's one fold is the fold of
      // the centre with no project.
      tabMemory[noProjectPlace] = (tab: PanelTab.health, folded: true);
    }
    final rows = value['chart_rows'];
    // A job of another shape is a file someone else wrote: it opens nothing,
    // and the centre comes up on the overview rather than on a page that was
    // only ever under it.
    final storedJob = value['centre_job'];
    final centreJob = storedJob is String && isJobName(storedJob)
        ? storedJob
        : null;
    // A terminal of another shape, or one said twice, is dropped: its id
    // names a directory of the app's.
    final terminals = <KeptTerminal>[];
    if (value['terminals'] case final List stored) {
      for (final entry in stored) {
        if (entry case {'id': final String id, 'folder': final String folder}
            when isTerminalId(id) &&
                folder.startsWith('/') &&
                !terminals.any((kept) => kept.id == id)) {
          terminals.add((
            id: id,
            folder: folder,
            routine: switch (entry) {
              {
                'routine_project': final String project,
                'routine': final String key,
              }
                  when project.startsWith('/') && key.isNotEmpty =>
                (project: project, key: key),
              _ => null,
            },
          ));
        }
      }
    }
    // A job of another shape reaches no command line, as the centre's does
    // not; one said twice is said once.
    final unmarkedLaunches = <String>[];
    if (value['unmarked_launches'] case final List stored) {
      for (final job in stored) {
        if (job is String &&
            isJobName(job) &&
            !unmarkedLaunches.contains(job)) {
          unmarkedLaunches.add(job);
        }
      }
    }
    final storedTerminal = value['centre_terminal'];
    // A thread of another shape reaches no command line.
    final centreThread = switch (value['centre_thread']) {
      {'folder': final String folder, 'thread': final String thread}
          when centreJob == null &&
              storedTerminal == null &&
              folder.startsWith('/') &&
              isThreadId(thread) =>
        (folder: folder, thread: thread),
      _ => null,
    };
    final overSection =
        centreJob == null && storedTerminal == null && centreThread == null;
    // The item whose own page a build before task 623 showed; the page of
    // its project is in the centre now, on the item's tab.
    final centreItem = switch (value['centre_item']) {
      final String item when overSection && trackerTabOf(item) != null => item,
      _ => null,
    };
    final arranged = written < 6 || !tabbed
        ? arrangedOnce(left, tabs)
        : arrangedBlocks(
            left,
            tabs,
            off: {
              if (value['off'] case final List names)
                for (final name in names) ?panelBlockNamed(name),
            },
          );
    final values =
        WindowValues.fromJson(value['window_values']) ?? const WindowValues();
    return WindowLayout._(
      values: values,
      left: arranged.left,
      tabs: arranged.tabs,
      own: panels?.own ?? const {},
      scopes: panels?.scopes ?? const {},
      notAtHome: _awayFromHome({
        if (value['not_at_home'] case final List names)
          for (final name in names) ?panelBlockNamed(name),
      }, arranged),
      tabMemory: Map.unmodifiable(tabMemory),
      place: noProjectPlace,
      blocksPlace: noProjectPlace,
      missing: const {},
      guestUnder: guestUnderFromJson(value['guest_under']),
      changesAt: null,
      sessionHeading: SessionHeading.fromJson(value['session_heading']),
      fileTabs: withItemPages(
        fileTabsFromJson(value['file_tabs']),
        value['file_tabs'],
        home: home,
        centre: centreItem,
      ),
      historyDrawer: HistoryDrawerPlace.fromJson(value['history_drawer']),
      sessionPanes: sessionPanesFromJson(value['session_panes']),
      drawerColours: drawerColoursFromJson(value['drawer_colours']),
      blockColours: blockColoursFromJson(value['block_colours']),
      explorerOpen: _explorerOpenFromJson(value['explorer_open']),
      changesWidth: switch (value['changes_width']) {
        final num width when width.isFinite => width.toDouble().clamp(
          minChangesWidth,
          maxChangesWidth,
        ),
        _ => defaultChangesWidth,
      },
      pictureView: PictureView.values.firstWhere(
        (view) => view.name == value['picture_view'],
        orElse: () => PictureView.diff,
      ),
      chartRows: arrangedChartRows([
        if (rows is List)
          for (final row in rows) ?CompactBlockChoice.fromJson(row),
      ]),
      leftWidth: _width(
        value['left_width'],
        defaultLeftWidth,
        values,
        WindowSide.left,
      ),
      rightWidth: _width(
        value['right_width'],
        defaultRightWidth,
        values,
        WindowSide.right,
      ),
      centre: storedJob != null && centreJob == null
          ? DashboardSection.overview
          : enumFromWireName(value['centre'], DashboardSection.values) ??
                DashboardSection.overview,
      centreJob: centreJob,
      centreTerminal:
          centreJob == null &&
              terminals.any((kept) => kept.id == storedTerminal)
          ? storedTerminal as String
          : null,
      centreThread: centreThread,
      // A project's page under nothing else.
      centreProject: switch ((centreItem, value['centre_project'])) {
        (final item?, _) => formatHomePath(
          trackerTabOf(item)!.project,
          home: home,
        ),
        (_, final String folder) when folder.isNotEmpty && overSection =>
          folder,
        _ => null,
      },
      terminals: List.unmodifiable(terminals),
      unmarkedLaunches: List.unmodifiable(
        unmarkedLaunches.length > unmarkedLaunchesKept
            ? unmarkedLaunches.sublist(
                unmarkedLaunches.length - unmarkedLaunchesKept,
              )
            : unmarkedLaunches,
      ),
      arranged: value['arranged'] == true,
      // A layout of before the item moves them.
      signsMove: value['signs_move'] != false,
      reviewsShown: value['reviews_shown'] != false,
      // A layout of before the choice, or of a word this build lacks, reads as
      // robots.
      signStyle:
          enumFromWireName(value['sign_style'], SignStyle.values) ??
          SignStyle.robots,
      // A layout of before the choice, or a time past [sendDelayMost],
      // holds as long as before it.
      sendDelay: switch (value['send_delay_ms']) {
        final int ms when ms >= 0 && ms <= sendDelayMost.inMilliseconds =>
          Duration(milliseconds: ms),
        _ => heldSendDelay,
      },
      // A layout of before the journal keeps it.
      actionLog: value['action_log'] != false,
      settingsOwed: Map.unmodifiable({
        if (value['settings_owed'] case final Map stored)
          for (final MapEntry(:key, value: at) in stored.entries)
            if (key is String && at is int && at >= 0) key: at,
      }),
      codeEditor: switch (value['code_editor']) {
        final String id when id.isNotEmpty => id,
        _ => null,
      },
      consoleFont: switch (value['console_font']) {
        final String font when font.isNotEmpty => font,
        _ => null,
      },
      consoleWeight: switch (value['console_weight']) {
        final int weight
            when weight >= 100 && weight <= 900 && weight % 100 == 0 =>
          weight,
        _ => null,
      },
      consoleBold: switch (value['console_bold']) {
        final int weight
            when weight >= 100 && weight <= 900 && weight % 100 == 0 =>
          weight,
        _ => null,
      },
      todoFiles: Map.unmodifiable({
        if (value['todo_files'] case final Map stored)
          for (final MapEntry(key: project, value: file) in stored.entries)
            if (project is String && (file == null || file is String))
              project: file as String?,
      }),
      waitingOnlyAtFirst: value['tracker_waiting_only'] == true,
      keptBlocks: KeptBlocks.fromJson(value['kept_blocks']),
      keptQueues: KeptQueues.fromJson(value['queues']),
      trackerAllReleases: Set.unmodifiable({
        if (value['tracker_all_releases'] case final List stored)
          ...stored.whereType<String>(),
      }),
      trackerArchiveByNumber: Set.unmodifiable({
        if (value['tracker_archive_by_number'] case final List stored)
          ...stored.whereType<String>(),
      }),
      // A field's key of no key's shape is not read.
      trackerRowOrder: Map.unmodifiable({
        if (value['tracker_row_order'] case final Map stored)
          for (final MapEntry(key: block, value: field) in stored.entries)
            if (block is String && field is String && _fieldKey.hasMatch(field))
              block: field,
      }),
      trackerRoutinePausedShown: Set.unmodifiable({
        // `tracker_periodic_paused_shown`: kept by a build before task 393.
        if (value['tracker_routine_paused_shown'] ??
                value['tracker_periodic_paused_shown']
            case final List stored)
          ...stored.whereType<String>(),
      }),
      trackerFolded: Map.unmodifiable({
        if (value['tracker_folded'] case final Map stored)
          for (final MapEntry(key: project, value: epics) in stored.entries)
            if (project is String && epics is List)
              if ({...epics.whereType<int>()} case final kept
                  when kept.isNotEmpty)
                project: Set<int>.unmodifiable(kept),
      }),
      trackerGroupsShown: Map.unmodifiable({
        if (value['tracker_closed_shown'] case final Map stored)
          for (final MapEntry(key: block, value: epics) in stored.entries)
            if (block is String && epics is List)
              if ({...epics.whereType<int>()} case final kept
                  when kept.isNotEmpty)
                block: Set<int>.unmodifiable(kept),
      }),
      trackerEpicTalks: Map.unmodifiable({
        if (value['tracker_epic_talks'] case final Map stored)
          for (final MapEntry(key: project, value: epics) in stored.entries)
            if (project is String && epics is List)
              if ({...epics.whereType<int>()} case final kept
                  when kept.isNotEmpty)
                project: Set<int>.unmodifiable(kept),
      }),
      projectPages: Map.unmodifiable({
        if (value['project_pages'] case final Map stored)
          for (final MapEntry(key: project, value: page) in stored.entries)
            if (project is String)
              if (ProjectPageLayout.fromJson(page) case final kept
                  when !kept.isDefault)
                project: kept,
      }),
      // A kind of no key's shape is not read; `none` is the tasks with no
      // kind. A key of a type the project has not now is kept, for its type
      // may come back (task 424).
      // A period of a word this build does not know, or a field's key of
      // no key's shape, is not read.
      trackerHiddenPeriods: Map.unmodifiable({
        if (value['tracker_hidden_periods'] case final Map stored)
          for (final MapEntry(key: block, value: fields) in stored.entries)
            if (block is String && fields is Map)
              if (<String, Set<TrackerDatePeriod>>{
                    for (final MapEntry(key: field, value: periods)
                        in fields.entries)
                      if (field is String &&
                          _fieldKey.hasMatch(field) &&
                          periods is List)
                        if ({
                              for (final name in periods)
                                ?TrackerDatePeriod.fromWire(name),
                            }
                            case final kept when kept.isNotEmpty)
                          field: Set<TrackerDatePeriod>.unmodifiable(kept),
                  }
                  case final kept when kept.isNotEmpty)
                block: Map<String, Set<TrackerDatePeriod>>.unmodifiable(kept),
      }),
      trackerHiddenTypes: Map.unmodifiable({
        if (value['tracker_hidden_types'] case final Map stored)
          for (final MapEntry(key: project, value: types) in stored.entries)
            if (project is String && types is List)
              if (<TrackerTypeKey?>{
                    for (final name in types)
                      if (name == 'none')
                        null
                      else
                        ?TrackerTypeKey.fromWire(name),
                  }
                  case final kept when kept.isNotEmpty)
                project: Set<TrackerTypeKey?>.unmodifiable(kept),
      }),
    );
  }

  /// A stored width within [side]'s limits.
  static double _width(
    Object? stored,
    double fallback,
    WindowValues values,
    WindowSide side,
  ) => _inside(
    stored is num && stored.isFinite ? stored.toDouble() : fallback,
    values,
    side,
  );
}

Map<String, List<String>> _explorerOpenFromJson(Object? value) {
  if (value is! Map) return const {};
  return Map.unmodifiable({
    for (final MapEntry(:key, :value) in value.entries)
      if (key is String && key.startsWith('/') && value is List)
        key: List<String>.unmodifiable(value.whereType<String>()),
  });
}

/// The shape of a key of a type's field (task 425), the helper's.
final _fieldKey = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');
