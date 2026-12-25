import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../app/dashboard_section.dart';
import '../changes/picture_view.dart';
import '../console/console_launch.dart';
import '../console/console_link.dart' show consoleLinkInTab;
import '../console/drawer_colour.dart';
import '../console/held_sends.dart' show heldSendDelay, heldSends;
import '../console/held_view.dart';
import '../console/offers_place.dart';
import '../console/session_heading.dart';
import '../console/shell_place.dart' show isTerminalId;
import '../core/model/conversation.dart' show HistoryFilter;
import '../core/model/protocol_values.dart';
import '../core/model/settings.dart';
import '../core/model/sign_style.dart';
import '../markdown/md_doc.dart';
import '../panel/block_arrangement.dart';
import '../panel/block_colour.dart';
import '../tracker/tracker_filter.dart'
    show TrackerEpicGroup, TrackerShelf, trackerPeriodsOf;
import '../tracker/tracker_model.dart'
    show
        TrackerDatePeriod,
        TrackerNumber,
        TrackerRef,
        TrackerRoutineKey,
        TrackerTypeKey,
        isChangesTab,
        isTrackerTab,
        trackerNewTabOf,
        trackerPageKey,
        trackerPageOf,
        trackerTabOf;
import '../tracker/tracker_session_offers.dart' show SessionOfferKey;
import 'kept_blocks.dart';
import 'panel_tab.dart';
import 'tab_blocks.dart';

/// A terminal of the window as the layout keeps it: its id, and the folder
/// its shell stood in last.
typedef KeptTerminal = ({String id, String folder});

/// A codex conversation the centre showed in a terminal opened for it: the
/// folder that terminal's shell stood in, and the thread. The next launch
/// opens it there again by `codex resume`, as it opens the console of
/// [WindowLayout.centreJob].
typedef KeptThread = ({String folder, String thread});

/// A task of To Do taken to a session's console ([WindowLayout.todoSent]):
/// the task's words and line, the session's id among the panel's rows and
/// its name then, none when the panel had no row for what the centre
/// showed, and when.
@immutable
final class TodoSent {
  const TodoSent({
    required this.words,
    this.line,
    this.session,
    this.name,
    required this.at,
  });

  /// The task's words where it was last found.
  final String words;

  /// The task's 0-based line in [TodoMarks.text], or null for a mark whose
  /// task is not there: gone, or read from a build that kept no lines.
  final int? line;

  /// The id of the session's row, `AgentSession.id`.
  final String? session;

  /// The name its row bore at the time.
  final String? name;

  final DateTime at;

  /// The same mark on the task of [words] at [line].
  TodoSent placed({required String words, int? line}) =>
      TodoSent(words: words, line: line, session: session, name: name, at: at);

  Map<String, Object?> toJson() => {
    'words': words,
    'line': ?line,
    'session': ?session,
    'name': ?name,
    'at': at.toUtc().toIso8601String(),
  };

  /// One a build wrote, or null for what it did not. A build that kept the
  /// marks by their words ([words]) wrote neither words nor line.
  static TodoSent? fromJson(Object? value, {String? words}) {
    if (value is! Map) return null;
    final session = value['session'];
    final name = value['name'];
    final line = value['line'];
    final task = value['words'] is String ? value['words'] as String : words;
    if (task == null) return null;
    if (value['at'] case final String at) {
      if (DateTime.tryParse(at) case final moment?) {
        return TodoSent(
          words: task,
          line: line is int && line >= 0 ? line : null,
          session: session is String ? session : null,
          name: name is String ? name : null,
          at: moment,
        );
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is TodoSent &&
      other.words == words &&
      other.line == line &&
      other.session == session &&
      other.name == name &&
      other.at == at;

  @override
  int get hashCode => Object.hash(words, line, session, name, at);

  @override
  String toString() => 'TodoSent($words @$line, $session, $name, $at)';
}

/// The marks of one task file's tasks taken to a session
/// ([WindowLayout.todoSent]), and the text of the file their lines are lines
/// of: a change made while no view of the file is open is followed from it
/// when one opens.
@immutable
final class TodoMarks {
  const TodoMarks({this.text, this.marks = const []});

  /// The text of the file [marks] were last placed in, or null for marks
  /// read from a build that kept none.
  final String? text;

  final List<TodoSent> marks;

  Map<String, Object?> toJson() => {
    'text': ?text,
    'marks': [for (final mark in marks) mark.toJson()],
  };

  /// One a build wrote, or null for what it did not or one with no mark.
  static TodoMarks? fromJson(Object? value) {
    if (value is! Map || value['marks'] is! List) return null;
    final text = value['text'];
    final marks = [
      for (final mark in value['marks'] as List) ?TodoSent.fromJson(mark),
    ];
    if (marks.isEmpty) return null;
    return TodoMarks(
      text: text is String ? text : null,
      marks: List.unmodifiable(marks),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TodoMarks &&
      other.text == text &&
      listEquals(other.marks, marks);

  @override
  int get hashCode => Object.hash(text, Object.hashAll(marks));

  @override
  String toString() => 'TodoMarks($marks)';
}

/// The two sides of the window, either side of its centre: the agents' on
/// the left, and on the right the panel of tabs ([PanelTab]).
enum WindowSide { left, right }

/// Where the owner put the blocks of the window, how wide its sides are,
/// which tab the right panel shows and whether it is folded away at each
/// place of the centre, and what the centre showed last.
///
/// The right panel's blocks stand in its tabs ([tabs]), the owner's word of
/// 2026-11-06: one panel with tabs in place of the System's, the Project's
/// beside the console and the World's. A layout written before them is read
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
  /// A layout whose blocks are held as a stored one's are read: a block a
  /// side cannot hold, or one named twice, is dropped, one on the [left]
  /// stands in no tab, a tab that holds no blocks keeps none, and a block
  /// named nowhere stands last in its home tab ([PanelTab.homeOf]).
  factory WindowLayout({
    List<CompactBlockKind> left = const [],
    required List<CompactBlockChoice> chartRows,
    double leftWidth = defaultLeftWidth,
    double rightWidth = defaultRightWidth,
    DashboardSection centre = DashboardSection.overview,
    String? centreJob,
    String? centreTerminal,
    KeptThread? centreThread,
    String? centreItem,
    String? centreProject,
    List<KeptTerminal> terminals = const [],
    List<String> unmarkedLaunches = const [],
    bool arranged = false,
    bool signsMove = true,
    SignStyle signStyle = SignStyle.robots,
    Duration sendDelay = heldSendDelay,
    bool actionLog = true,
    String? codeEditor,
    String? consoleFont,
    int? consoleWeight,
    int? consoleBold,
    Map<String, String?> todoFiles = const {},
    bool doneOpenAtFirst = false,
    bool waitingOnlyAtFirst = false,
    KeptBlocks keptBlocks = const KeptBlocks(),
    Set<String> trackerAllReleases = const {},
    Set<String> trackerArchiveByNumber = const {},
    Map<String, String> trackerRowOrder = const {},
    Set<String> trackerRoutinePausedShown = const {},
    Set<String> trackerRoutineClosedShown = const {},
    Map<String, List<String>> todoFolded = const {},
    Map<String, Set<int>> trackerFolded = const {},
    Map<String, Set<int>> trackerClosedShown = const {},
    Map<String, Set<int>> trackerGroupsFolded = const {},
    Map<String, Map<int, HeldView>> trackerEpicViews = const {},
    Map<String, Set<TrackerTypeKey?>> trackerHiddenTypes = const {},
    Map<String, Map<String, Set<TrackerDatePeriod>>> trackerHiddenPeriods =
        const {},
    Map<String, TodoMarks> todoSent = const {},
    Map<PanelTab, List<CompactBlockKind>> tabs = initialTabBlocks,
    Map<String, TabMemory> tabMemory = const {},
    String place = noProjectPlace,
    String blocksPlace = noProjectPlace,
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
  }) {
    final blocks = arrangedBlocks(left, tabs.entries);
    return WindowLayout._(
      left: blocks.left,
      tabs: blocks.tabs,
      chartRows: chartRows,
      leftWidth: leftWidth,
      rightWidth: rightWidth,
      centre: centre,
      centreJob: centreJob,
      centreTerminal: centreTerminal,
      centreThread: centreThread,
      centreItem: centreJob == null && centreTerminal == null
          ? centreItem
          : null,
      centreProject:
          centreJob == null && centreTerminal == null && centreItem == null
          ? centreProject
          : null,
      terminals: terminals,
      unmarkedLaunches: unmarkedLaunches,
      arranged: arranged,
      signsMove: signsMove,
      signStyle: signStyle,
      sendDelay: sendDelay,
      actionLog: actionLog,
      codeEditor: codeEditor,
      consoleFont: consoleFont,
      consoleWeight: consoleWeight,
      consoleBold: consoleBold,
      todoFiles: todoFiles,
      doneOpenAtFirst: doneOpenAtFirst,
      waitingOnlyAtFirst: waitingOnlyAtFirst,
      keptBlocks: keptBlocks,
      trackerAllReleases: trackerAllReleases,
      trackerArchiveByNumber: trackerArchiveByNumber,
      trackerRowOrder: trackerRowOrder,
      trackerRoutinePausedShown: trackerRoutinePausedShown,
      trackerRoutineClosedShown: trackerRoutineClosedShown,
      todoFolded: todoFolded,
      trackerFolded: trackerFolded,
      trackerClosedShown: trackerClosedShown,
      trackerGroupsFolded: trackerGroupsFolded,
      trackerEpicViews: trackerEpicViews,
      trackerHiddenTypes: trackerHiddenTypes,
      trackerHiddenPeriods: trackerHiddenPeriods,
      todoSent: todoSent,
      tabMemory: tabMemory,
      place: place,
      blocksPlace: blocksPlace,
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
    );
  }

  const WindowLayout._({
    required this.left,
    required this.tabs,
    required this.chartRows,
    required this.leftWidth,
    required this.rightWidth,
    required this.centre,
    required this.centreJob,
    required this.centreTerminal,
    required this.centreThread,
    required this.centreItem,
    required this.centreProject,
    required this.terminals,
    required this.unmarkedLaunches,
    required this.arranged,
    required this.signsMove,
    required this.signStyle,
    required this.sendDelay,
    required this.actionLog,
    required this.codeEditor,
    required this.consoleFont,
    required this.consoleWeight,
    required this.consoleBold,
    required this.todoFiles,
    required this.doneOpenAtFirst,
    required this.waitingOnlyAtFirst,
    required this.keptBlocks,
    required this.trackerAllReleases,
    required this.trackerArchiveByNumber,
    required this.trackerRowOrder,
    required this.trackerRoutinePausedShown,
    required this.trackerRoutineClosedShown,
    required this.todoFolded,
    required this.trackerFolded,
    required this.trackerClosedShown,
    required this.trackerGroupsFolded,
    required this.trackerEpicViews,
    required this.trackerHiddenTypes,
    required this.trackerHiddenPeriods,
    required this.todoSent,
    required this.tabMemory,
    required this.place,
    required this.blocksPlace,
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
  });

  // The limits the spec sets. The centre's is what keeps eighty columns of a
  // console readable once the console moves into it.
  // The left's least was 220, then 260 by the owner's word of 2026-11-06,
  // «сделай у левой минимум 260», and 220 again by the owner's task of
  // 2026-11-11, «уменьши минимальную ширину панели агентов», after a look
  // at 200: «сделай 220 вместо 200».
  static const leftMinimum = 220.0;
  static const leftMaximum = 480.0;
  static const rightMinimum = 260.0;
  static const rightMaximum = 560.0;
  static const centreMinimum = 480.0;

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
  /// the sides nor their folds; 3 since task 326, whose builds put the
  /// periodic tasks over In progress. Read for that alone
  /// ([routineOverWorking]): a later build that adds a field leaves
  /// everything this one knows where it was.
  static const version = 3;

  /// The blocks a side can hold ([movableBlocks]).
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

  /// The tracker item whose page the centre showed last, by its tab's path
  /// ([trackerTabPath]); null when it showed anything else. Its page stands
  /// over [centre] as a console does (task 125, see
  /// `docs/records/2026-12-05-tracker-tab-rework-design.md`).
  final String? centreItem;

  /// The project whose page the centre showed last, by its folder as the
  /// snapshot writes it; null when it showed anything else. Its page stands
  /// over [centre] as an item's does (task 41).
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

  /// Whether the signs of a session's states are drawn as robots or as cups:
  /// «View → Signs». Robots until the owner chooses; like the widths it is
  /// not arranging.
  final SignStyle signStyle;

  /// How long the window holds what the owner sends from a Conversation
  /// before it goes ([heldSends]): «сразу, через 1, 2, 3 сек» (the owner's
  /// task 317). [heldSendDelay] until he chooses; [Duration.zero] sends at
  /// once. Like the widths it is not arranging.
  final Duration sendDelay;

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

  /// The task file of each project, by the project's folder. A null value is
  /// the owner's «no todo for this project», and is kept as such: a project
  /// missing from the map is one he was not asked about.
  final Map<String, String?> todoFiles;

  /// What [todoDoneOpen] and [trackerWaitingOnly] are in a project where the
  /// owner has not chosen: his one choice for the window of the builds
  /// before each project kept its own (task 521).
  final bool doneOpenAtFirst;
  final bool waitingOnlyAtFirst;

  /// The blocks as the owner left them in each project, and the tall ones.
  final KeptBlocks keptBlocks;

  /// Whether the Tasks block shows its done items under «Done (N)» at
  /// [blocksPlace]. Not a fold of [KeptBlocks]: this one starts folded.
  bool get todoDoneOpen => _here.doneOpen ?? doneOpenAtFirst;

  /// Whether the In progress block keeps only those waiting for the owner
  /// at [blocksPlace], «ждут меня», or shows all at work (task 82).
  bool get trackerWaitingOnly => _here.waitingOnly ?? waitingOnlyAtFirst;

  ProjectBlocks get _here => keptBlocks.at(blocksPlace);

  /// Whether the block of [kind] stands folded at [blocksPlace]. A block of
  /// a project stands as the owner left it there, or, not touched there, as
  /// by [shared], the helper's folds, which held it for every project before
  /// task 521; a block of the machine always by them.
  bool blockShut(CompactBlockKind kind, Iterable<String> shared) =>
      (blockOfProject(kind) ? _here.folded[kind] : null) ??
      blockFolded(shared, kind);

  /// The block over the whole height of [tab], or of the left side for
  /// null; none while it shows them all.
  CompactBlockKind? tallOn(PanelTab? tab) =>
      keptBlocks.tallOn(tab, blocksPlace);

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
  /// (task 325): folded unless here, as an epic's closed tasks are
  /// ([trackerClosedShown]): «периодические задачи на паузе пусть
  /// отдельной сворачиваемой группой как закрытые в эпике» (the owner).
  final Set<String> trackerRoutinePausedShown;

  /// The projects whose closed routines stand unfolded under their row
  /// «Closed · N» in the block «Routines», under «Paused · N» (task 426):
  /// folded unless here.
  final Set<String> trackerRoutineClosedShown;

  /// The words of the folded sections of each task file, by its path: the
  /// owner's word of 2026-10-31, «сделать разделы». A section renamed is
  /// open again.
  final Map<String, List<String>> todoFolded;

  /// The numbers of the folded epics of each block of a project's task
  /// tracker, by the block's key ([TrackerShelf.keyOf]) of the project's
  /// main checkout: an epic folded in the archive is open in the backlog.
  /// In progress keeps the Backlog's: an epic stands in one of them (task
  /// 168).
  final Map<String, Set<int>> trackerFolded;

  /// The numbers of the epics whose closed tasks the owner unfolded in
  /// their section, by the block's key as [trackerFolded]: folded unless
  /// here (task 168, «по умолчанию архивные свёрнуты», the owner).
  final Map<String, Set<int>> trackerClosedShown;

  /// The numbers of the epics whose open or put off tasks the owner folded
  /// in their section (task 245), by the block's key as [trackerFolded]
  /// and the group, `'<block>|open'` and `'<block>|deferred'`: shown
  /// unless here. The closed ones are [trackerClosedShown]'s.
  final Map<String, Set<int>> trackerGroupsFolded;

  /// How the tasks of each epic stand at the top of its page, as the owner
  /// left them with the button of the views ([HeldView], task 261): by the
  /// project's main checkout, then by the epic's number. The full view is
  /// not written, and an epic with none, a new one, opens in it, as a new
  /// session's Conversation does ([SessionPanes.heldView]).
  final Map<String, Map<int, HeldView>> trackerEpicViews;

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

  /// The tasks of each task file taken to a session's console, by the
  /// file's path, each mark at its task's line: the owner's word of
  /// 2026-11-03, «придумай способ помечать задачу ToDo после отправки
  /// агенту».
  final Map<String, TodoMarks> todoSent;

  /// The blocks of each tab of the right panel that holds blocks, top to
  /// bottom, the tabs in the order of [PanelTab.values]. A block stands in
  /// one of them or on the [left], never in two.
  final Map<PanelTab, List<CompactBlockKind>> tabs;

  /// The tab the right panel showed, and whether it was folded, at each
  /// place the centre has been: by the folder of the console's project,
  /// [worldPlace] for the World's page, [noProjectPlace] for a centre with
  /// no project. The owner's word of 2026-11-06: each project keeps its own.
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

  /// The blocks of [tab], top to bottom; none for a tab that holds none.
  List<CompactBlockKind> blocksOf(PanelTab tab) => tabs[tab] ?? const [];

  /// The tab [kind] stands in, or null for a block on the left or nowhere.
  PanelTab? tabOf(CompactBlockKind kind) {
    for (final MapEntry(key: tab, value: blocks) in tabs.entries) {
      if (blocks.contains(kind)) return tab;
    }
    return null;
  }

  /// What the right panel shows at [place]: Health, open, at a place never
  /// seen, the World on the World's page. A World remembered while [world]
  /// is false — no world exists — reads as Health, so the panel is never
  /// left empty. Under changes ([changesAt]) it is what their tab keeps,
  /// their list, open, before anything else was pressed there.
  TabMemory memoryAt({required bool world}) {
    final usual = changesAt != null ? PanelTab.changes : PanelTab.health;
    final kept = switch (changesAt) {
      (:final row, :final path) => fileTabs[row]?.panels[path],
      null => tabMemory[place],
    };
    final now =
        kept ??
        (
          tab: changesAt == null && place == worldPlace
              ? PanelTab.world
              : usual,
          folded: false,
        );
    if (now.tab == PanelTab.world && !world) {
      return (tab: usual, folded: now.folded);
    }
    return now;
  }

  /// The same layout with the centre at [place], its blocks those of
  /// [blocks]: [place] itself for null.
  WindowLayout atPlace(String place, {String? blocks}) =>
      place == this.place && (blocks ?? place) == blocksPlace
      ? this
      : copyWith(place: place, blocksPlace: blocks ?? place);

  /// The same layout with the centre on the tab of changes [at], or on none
  /// for null.
  WindowLayout atChanges(({String row, String path})? at) =>
      at == changesAt ? this : copyWith(changesAt: () => at);

  /// Whether the right panel is the list of the changes in the centre, seen
  /// or folded away: its width is [changesWidth] then.
  bool get listsChanges => memoryAt(world: true).tab == PanelTab.changes;

  /// Whether that list is on the screen.
  bool get showsChangesList => listsChanges && !rightShut;

  /// [tab] pressed at [place]: the tab shown, pressed again, folds the
  /// panel; any other, or one under a folded panel, opens it. The changes'
  /// tab is there only under changes, and changes nothing elsewhere.
  WindowLayout toggledTab(PanelTab tab, {required bool world}) {
    if (tab == PanelTab.changes && changesAt == null) return this;
    final now = memoryAt(world: world);
    return _remembered((tab: tab, folded: now.tab == tab && !now.folded));
  }

  /// [tab] open at [place], the panel unfolded: a block held over its button
  /// opens it, and folding the panel under the hand would drop the block.
  /// The same layout when it shows that already.
  WindowLayout shownTab(PanelTab tab) {
    if (tab == PanelTab.changes && changesAt == null) return this;
    final shown = (tab: tab, folded: false);
    return memoryAt(world: true) == shown ? this : _remembered(shown);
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
    ),
  );

  /// Carried by the mouse onto [tab]: over or under the block [beside], or
  /// last in the tab with none. The same layout back when that is where it
  /// stands already, when it is not a block a tab holds, or when [tab]
  /// holds no blocks.
  WindowLayout carriedToTab(
    CompactBlockKind kind,
    PanelTab tab, {
    CompactBlockKind? beside,
    bool before = false,
  }) {
    if (!movable.contains(kind) || !tab.holdsBlocks || kind == beside) {
      return this;
    }
    final carried = _carried(kind, beside);
    final tabs = {
      for (final MapEntry(key: other, value: blocks) in this.tabs.entries)
        other: _without(blocks, carried),
    };
    final into = tabs.putIfAbsent(tab, () => []);
    _put(into, carried, at: _landing(into, carried, beside, before: before));
    return _rearranged(_without(left, carried), tabs);
  }

  /// Carried by the mouse onto the left, under the agents: over or under the
  /// block [beside], or last there with none, and out of its tab. The same
  /// layout back when that is where it stands already, or when it is not a
  /// block a side holds.
  WindowLayout carriedToLeft(
    CompactBlockKind kind, {
    CompactBlockKind? beside,
    bool before = false,
  }) {
    if (!movable.contains(kind) || kind == beside) return this;
    final carried = _carried(kind, beside);
    final left = _without(this.left, carried);
    _put(left, carried, at: _landing(left, carried, beside, before: before));
    return _rearranged(left, {
      for (final MapEntry(key: tab, value: blocks) in tabs.entries)
        tab: _without(blocks, carried),
    });
  }

  /// What goes where [kind] is carried: it, and its partner with it, in the
  /// order the two stand in ([blockPartner]); it alone when it goes over or
  /// under its partner, which changes their order and nothing else.
  List<CompactBlockKind> _carried(
    CompactBlockKind kind,
    CompactBlockKind? beside,
  ) {
    final partner = blockPartner(kind);
    if (partner == null || partner == beside) return [kind];
    final side = [
      left,
      ...tabs.values,
    ].firstWhere((blocks) => blocks.contains(partner), orElse: () => const []);
    if (!side.contains(kind)) return [kind, partner];
    return side.indexOf(partner) < side.indexOf(kind)
        ? [partner, kind]
        : [kind, partner];
  }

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

  /// [carried] into [blocks] at [at].
  static void _put(
    List<CompactBlockKind> blocks,
    List<CompactBlockKind> carried, {
    required int at,
  }) => blocks.insertAll(at, carried);

  /// The blocks at [left] and in [tabs], the owner's arrangement; the same
  /// layout when they stand so already.
  WindowLayout _rearranged(
    List<CompactBlockKind> left,
    Map<PanelTab, List<CompactBlockKind>> tabs,
  ) {
    if (listEquals(left, this.left) &&
        tabs.length == this.tabs.length &&
        tabs.entries.every(
          (entry) => listEquals(entry.value, this.tabs[entry.key]),
        )) {
      return this;
    }
    final next = copyWith(left: left, tabs: tabs, arranged: true);
    return next.copyWith(keptBlocks: keptBlocks.standing(next.tabOf));
  }

  static List<CompactBlockKind> _without(
    List<CompactBlockKind> blocks,
    List<CompactBlockKind> carried,
  ) => [
    for (final block in blocks)
      if (!carried.contains(block)) block,
  ];

  /// Whether the right panel is folded where the centre is now: the fold
  /// of the tab remembered at [place] ([memoryAt]).
  bool get rightShut => memoryAt(world: true).folded;

  /// The widths [side] may have now: the list of the changes keeps its own
  /// ([changesWidth]).
  (double, double) limitsNow(WindowSide side) =>
      side == WindowSide.right && listsChanges
      ? (minChangesWidth, maxChangesWidth)
      : limitsOf(side);

  /// The width the owner gave what the right panel shows now.
  double get _rightNow => listsChanges ? changesWidth : rightWidth;

  /// The widths a side of the window may have.
  static (double, double) limitsOf(WindowSide side) => switch (side) {
    WindowSide.left => (leftMinimum, leftMaximum),
    WindowSide.right => (rightMinimum, rightMaximum),
  };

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
    final within = _within(width, minimum, maximum, room - centreMinimum);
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
  static double _byColumns(
    double width,
    double room,
    double minimum,
    double maximum,
    double column,
  ) {
    final most = math.min(maximum, room - centreMinimum);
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

  /// The centre shows [centre], or the console of [job] over it. Written
  /// out rather than copied: a page shown takes the console away, and
  /// [copyWith] keeps what it is not given.
  WindowLayout showing(
    DashboardSection centre, {
    String? job,
    String? terminal,
    String? item,
    String? project,
  }) => WindowLayout._(
    left: left,
    tabs: tabs,
    chartRows: chartRows,
    leftWidth: leftWidth,
    rightWidth: rightWidth,
    centre: centre,
    centreJob: isJobName(job) ? job : null,
    centreTerminal: job == null && terminals.any((kept) => kept.id == terminal)
        ? terminal
        : null,
    // A terminal that is none of [terminals] is codex's: what it resumes is
    // told by [withTerminals].
    centreThread:
        job == null &&
            terminal != null &&
            terminals.every((kept) => kept.id != terminal)
        ? centreThread
        : null,
    centreItem: job == null && terminal == null && item != null
        ? (trackerTabOf(item) == null ? null : item)
        : null,
    centreProject:
        job == null &&
            terminal == null &&
            item == null &&
            project != null &&
            project.isNotEmpty
        ? project
        : null,
    terminals: terminals,
    unmarkedLaunches: unmarkedLaunches,
    arranged: arranged,
    signsMove: signsMove,
    signStyle: signStyle,
    sendDelay: sendDelay,
    actionLog: actionLog,
    codeEditor: codeEditor,
    consoleFont: consoleFont,
    consoleWeight: consoleWeight,
    consoleBold: consoleBold,
    todoFiles: todoFiles,
    doneOpenAtFirst: doneOpenAtFirst,
    waitingOnlyAtFirst: waitingOnlyAtFirst,
    keptBlocks: keptBlocks,
    trackerAllReleases: trackerAllReleases,
    trackerArchiveByNumber: trackerArchiveByNumber,
    trackerRowOrder: trackerRowOrder,
    trackerRoutinePausedShown: trackerRoutinePausedShown,
    trackerRoutineClosedShown: trackerRoutineClosedShown,
    todoFolded: todoFolded,
    trackerFolded: trackerFolded,
    trackerClosedShown: trackerClosedShown,
    trackerGroupsFolded: trackerGroupsFolded,
    trackerEpicViews: trackerEpicViews,
    trackerHiddenTypes: trackerHiddenTypes,
    trackerHiddenPeriods: trackerHiddenPeriods,
    todoSent: todoSent,
    tabMemory: tabMemory,
    place: place,
    blocksPlace: blocksPlace,
    changesAt: changesAt,
    sessionHeading: sessionHeading,
    fileTabs: fileTabs,
    historyDrawer: historyDrawer,
    sessionPanes: sessionPanes,
    drawerColours: drawerColours,
    blockColours: blockColours,
    explorerOpen: explorerOpen,
    changesWidth: changesWidth,
    pictureView: pictureView,
  );

  /// The window's terminals as they are now; the centre's one stays only if
  /// it is still among them. [centreThread] is what the centre's terminal
  /// resumes, when it is one opened for codex.
  WindowLayout withTerminals(
    List<KeptTerminal> terminals, {
    KeptThread? centreThread,
  }) => WindowLayout._(
    left: left,
    tabs: tabs,
    chartRows: chartRows,
    leftWidth: leftWidth,
    rightWidth: rightWidth,
    centre: centre,
    centreJob: centreJob,
    centreTerminal: terminals.any((kept) => kept.id == centreTerminal)
        ? centreTerminal
        : null,
    centreThread: centreJob == null ? centreThread : null,
    centreItem: centreItem,
    centreProject: centreProject,
    terminals: List.unmodifiable(terminals),
    unmarkedLaunches: unmarkedLaunches,
    arranged: arranged,
    signsMove: signsMove,
    signStyle: signStyle,
    sendDelay: sendDelay,
    actionLog: actionLog,
    codeEditor: codeEditor,
    consoleFont: consoleFont,
    consoleWeight: consoleWeight,
    consoleBold: consoleBold,
    todoFiles: todoFiles,
    doneOpenAtFirst: doneOpenAtFirst,
    waitingOnlyAtFirst: waitingOnlyAtFirst,
    keptBlocks: keptBlocks,
    trackerAllReleases: trackerAllReleases,
    trackerArchiveByNumber: trackerArchiveByNumber,
    trackerRowOrder: trackerRowOrder,
    trackerRoutinePausedShown: trackerRoutinePausedShown,
    trackerRoutineClosedShown: trackerRoutineClosedShown,
    todoFolded: todoFolded,
    trackerFolded: trackerFolded,
    trackerClosedShown: trackerClosedShown,
    trackerGroupsFolded: trackerGroupsFolded,
    trackerEpicViews: trackerEpicViews,
    trackerHiddenTypes: trackerHiddenTypes,
    trackerHiddenPeriods: trackerHiddenPeriods,
    todoSent: todoSent,
    tabMemory: tabMemory,
    place: place,
    blocksPlace: blocksPlace,
    changesAt: changesAt,
    sessionHeading: sessionHeading,
    fileTabs: fileTabs,
    historyDrawer: historyDrawer,
    sessionPanes: sessionPanes,
    drawerColours: drawerColours,
    blockColours: blockColours,
    explorerOpen: explorerOpen,
    changesWidth: changesWidth,
    pictureView: pictureView,
  );

  WindowLayout withSignsMove(bool signsMove) => copyWith(signsMove: signsMove);

  WindowLayout withHistoryDrawer(HistoryDrawerPlace drawer) =>
      drawer == historyDrawer ? this : copyWith(historyDrawer: drawer);

  /// History of the row [key], or of the centre with no row's console for
  /// null: its tab shown or not and its filter as the row left them
  /// ([sessionPanes]). A row with none of its own has the filter History
  /// starts with: «новая сессия пусть берёт высоту и фильтр по умолчанию,
  /// а не последние» (the owner, 2026-11-17).
  HistoryDrawerPlace historyDrawerOf(String? key) {
    if (key == null) return historyDrawer;
    final own = sessionPanes[key];
    return HistoryDrawerPlace(
      filter: own?.historyFilter ?? HistoryFilter.all,
      full: own?.historyFull ?? false,
    );
  }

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
  WindowLayout withHistoryDrawerOf(String? key, HistoryDrawerPlace drawer) {
    if (key == null) return withHistoryDrawer(drawer);
    return _withPanes(
      key,
      SessionPanes(
        historyFilter: drawer.filter == HistoryFilter.all
            ? null
            : drawer.filter,
        historyFull: drawer.full,
        heldView: sessionPanes[key]?.heldView,
        offersOpen: sessionPanes[key]?.offersOpen ?? false,
        offersShown: sessionPanes[key]?.offersShown,
        offersChosen: sessionPanes[key]?.offersChosen,
        offersChosenStage: sessionPanes[key]?.offersChosenStage,
      ),
    );
  }

  /// How the tasks the session of the row [key] holds are drawn at the top
  /// of its Conversation, as the owner left it ([SessionPanes.heldView]);
  /// the full view for a row with none, a new session's: «вид 1.
  /// с остальным согласен» (the owner, 2026-12-09, task 237).
  HeldView heldViewOf(String key) =>
      sessionPanes[key]?.heldView ?? HeldView.full;

  /// [view] as the view of the tasks held by the row [key]; the full one
  /// written as none, as it is read, and a row at the defaults so not kept.
  WindowLayout withHeldViewOf(String key, HeldView view) {
    final panes = sessionPanes[key] ?? const SessionPanes();
    return _withPanes(
      key,
      SessionPanes(
        historyFilter: panes.historyFilter,
        historyFull: panes.historyFull,
        heldView: view == HeldView.full ? null : view,
        offersOpen: panes.offersOpen,
        offersShown: panes.offersShown,
        offersChosen: panes.offersChosen,
        offersChosenStage: panes.offersChosenStage,
      ),
    );
  }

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

  /// The longest [sendDelay] a stored layout is read with.
  static const sendDelayMost = Duration(seconds: 10);

  WindowLayout withSessionHeading(SessionHeading heading) =>
      copyWith(sessionHeading: heading);

  /// [font] as the consoles' family, or nothing for the default.
  WindowLayout withConsoleFont(String? font) => WindowLayout._(
    left: left,
    tabs: tabs,
    chartRows: chartRows,
    leftWidth: leftWidth,
    rightWidth: rightWidth,
    centre: centre,
    centreJob: centreJob,
    centreTerminal: centreTerminal,
    centreThread: centreThread,
    centreItem: centreItem,
    centreProject: centreProject,
    terminals: terminals,
    unmarkedLaunches: unmarkedLaunches,
    arranged: arranged,
    signsMove: signsMove,
    signStyle: signStyle,
    sendDelay: sendDelay,
    actionLog: actionLog,
    codeEditor: codeEditor,
    consoleFont: font,
    consoleWeight: consoleWeight,
    consoleBold: consoleBold,
    todoFiles: todoFiles,
    doneOpenAtFirst: doneOpenAtFirst,
    waitingOnlyAtFirst: waitingOnlyAtFirst,
    keptBlocks: keptBlocks,
    trackerAllReleases: trackerAllReleases,
    trackerArchiveByNumber: trackerArchiveByNumber,
    trackerRowOrder: trackerRowOrder,
    trackerRoutinePausedShown: trackerRoutinePausedShown,
    trackerRoutineClosedShown: trackerRoutineClosedShown,
    todoFolded: todoFolded,
    trackerFolded: trackerFolded,
    trackerClosedShown: trackerClosedShown,
    trackerGroupsFolded: trackerGroupsFolded,
    trackerEpicViews: trackerEpicViews,
    trackerHiddenTypes: trackerHiddenTypes,
    trackerHiddenPeriods: trackerHiddenPeriods,
    todoSent: todoSent,
    tabMemory: tabMemory,
    place: place,
    blocksPlace: blocksPlace,
    changesAt: changesAt,
    sessionHeading: sessionHeading,
    fileTabs: fileTabs,
    historyDrawer: historyDrawer,
    sessionPanes: sessionPanes,
    drawerColours: drawerColours,
    blockColours: blockColours,
    explorerOpen: explorerOpen,
    changesWidth: changesWidth,
    pictureView: pictureView,
  );

  /// [weight] as the consoles' text weight, or nothing for regular.
  WindowLayout withConsoleWeight(int? weight) => WindowLayout._(
    left: left,
    tabs: tabs,
    chartRows: chartRows,
    leftWidth: leftWidth,
    rightWidth: rightWidth,
    centre: centre,
    centreJob: centreJob,
    centreTerminal: centreTerminal,
    centreThread: centreThread,
    centreItem: centreItem,
    centreProject: centreProject,
    terminals: terminals,
    unmarkedLaunches: unmarkedLaunches,
    arranged: arranged,
    signsMove: signsMove,
    signStyle: signStyle,
    sendDelay: sendDelay,
    actionLog: actionLog,
    codeEditor: codeEditor,
    consoleFont: consoleFont,
    consoleWeight: weight,
    consoleBold: consoleBold,
    todoFiles: todoFiles,
    doneOpenAtFirst: doneOpenAtFirst,
    waitingOnlyAtFirst: waitingOnlyAtFirst,
    keptBlocks: keptBlocks,
    trackerAllReleases: trackerAllReleases,
    trackerArchiveByNumber: trackerArchiveByNumber,
    trackerRowOrder: trackerRowOrder,
    trackerRoutinePausedShown: trackerRoutinePausedShown,
    trackerRoutineClosedShown: trackerRoutineClosedShown,
    todoFolded: todoFolded,
    trackerFolded: trackerFolded,
    trackerClosedShown: trackerClosedShown,
    trackerGroupsFolded: trackerGroupsFolded,
    trackerEpicViews: trackerEpicViews,
    trackerHiddenTypes: trackerHiddenTypes,
    trackerHiddenPeriods: trackerHiddenPeriods,
    todoSent: todoSent,
    tabMemory: tabMemory,
    place: place,
    blocksPlace: blocksPlace,
    changesAt: changesAt,
    sessionHeading: sessionHeading,
    fileTabs: fileTabs,
    historyDrawer: historyDrawer,
    sessionPanes: sessionPanes,
    drawerColours: drawerColours,
    blockColours: blockColours,
    explorerOpen: explorerOpen,
    changesWidth: changesWidth,
    pictureView: pictureView,
  );

  /// [weight] as the consoles' bold weight, or nothing for three steps
  /// over their text weight.
  WindowLayout withConsoleBold(int? weight) => WindowLayout._(
    left: left,
    tabs: tabs,
    chartRows: chartRows,
    leftWidth: leftWidth,
    rightWidth: rightWidth,
    centre: centre,
    centreJob: centreJob,
    centreTerminal: centreTerminal,
    centreThread: centreThread,
    centreItem: centreItem,
    centreProject: centreProject,
    terminals: terminals,
    unmarkedLaunches: unmarkedLaunches,
    arranged: arranged,
    signsMove: signsMove,
    signStyle: signStyle,
    sendDelay: sendDelay,
    actionLog: actionLog,
    codeEditor: codeEditor,
    consoleFont: consoleFont,
    consoleWeight: consoleWeight,
    consoleBold: weight,
    todoFiles: todoFiles,
    doneOpenAtFirst: doneOpenAtFirst,
    waitingOnlyAtFirst: waitingOnlyAtFirst,
    keptBlocks: keptBlocks,
    trackerAllReleases: trackerAllReleases,
    trackerArchiveByNumber: trackerArchiveByNumber,
    trackerRowOrder: trackerRowOrder,
    trackerRoutinePausedShown: trackerRoutinePausedShown,
    trackerRoutineClosedShown: trackerRoutineClosedShown,
    todoFolded: todoFolded,
    trackerFolded: trackerFolded,
    trackerClosedShown: trackerClosedShown,
    trackerGroupsFolded: trackerGroupsFolded,
    trackerEpicViews: trackerEpicViews,
    trackerHiddenTypes: trackerHiddenTypes,
    trackerHiddenPeriods: trackerHiddenPeriods,
    todoSent: todoSent,
    tabMemory: tabMemory,
    place: place,
    blocksPlace: blocksPlace,
    changesAt: changesAt,
    sessionHeading: sessionHeading,
    fileTabs: fileTabs,
    historyDrawer: historyDrawer,
    sessionPanes: sessionPanes,
    drawerColours: drawerColours,
    blockColours: blockColours,
    explorerOpen: explorerOpen,
    changesWidth: changesWidth,
    pictureView: pictureView,
  );

  /// [id] remembered as the editor to open with, or nothing to be asked.
  WindowLayout withCodeEditor(String? id) => WindowLayout._(
    left: left,
    tabs: tabs,
    chartRows: chartRows,
    leftWidth: leftWidth,
    rightWidth: rightWidth,
    centre: centre,
    centreJob: centreJob,
    centreTerminal: centreTerminal,
    centreThread: centreThread,
    centreItem: centreItem,
    centreProject: centreProject,
    terminals: terminals,
    unmarkedLaunches: unmarkedLaunches,
    arranged: arranged,
    signsMove: signsMove,
    signStyle: signStyle,
    sendDelay: sendDelay,
    actionLog: actionLog,
    codeEditor: id,
    consoleFont: consoleFont,
    consoleWeight: consoleWeight,
    consoleBold: consoleBold,
    todoFiles: todoFiles,
    doneOpenAtFirst: doneOpenAtFirst,
    waitingOnlyAtFirst: waitingOnlyAtFirst,
    keptBlocks: keptBlocks,
    trackerAllReleases: trackerAllReleases,
    trackerArchiveByNumber: trackerArchiveByNumber,
    trackerRowOrder: trackerRowOrder,
    trackerRoutinePausedShown: trackerRoutinePausedShown,
    trackerRoutineClosedShown: trackerRoutineClosedShown,
    todoFolded: todoFolded,
    trackerFolded: trackerFolded,
    trackerClosedShown: trackerClosedShown,
    trackerGroupsFolded: trackerGroupsFolded,
    trackerEpicViews: trackerEpicViews,
    trackerHiddenTypes: trackerHiddenTypes,
    trackerHiddenPeriods: trackerHiddenPeriods,
    todoSent: todoSent,
    tabMemory: tabMemory,
    place: place,
    blocksPlace: blocksPlace,
    changesAt: changesAt,
    sessionHeading: sessionHeading,
    fileTabs: fileTabs,
    historyDrawer: historyDrawer,
    sessionPanes: sessionPanes,
    drawerColours: drawerColours,
    blockColours: blockColours,
    explorerOpen: explorerOpen,
    changesWidth: changesWidth,
    pictureView: pictureView,
  );

  /// [file] remembered as [project]'s task file; null is «no todo for this
  /// project», which is kept, not dropped.
  WindowLayout withTodoFile(String project, String? file) =>
      copyWith(todoFiles: Map.unmodifiable({...todoFiles, project: file}));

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

  WindowLayout withTodoDoneOpen(bool open) =>
      _withHere(_here.withDoneOpen(open));

  WindowLayout withTrackerWaitingOnly(bool only) =>
      _withHere(_here.withWaitingOnly(only));

  /// The project's block of [kind] folded or opened at [blocksPlace].
  WindowLayout withBlockShut(CompactBlockKind kind, {required bool shut}) =>
      _withHere(_here.withFolded(kind, folded: shut));

  WindowLayout _withHere(ProjectBlocks blocks) =>
      copyWith(keptBlocks: keptBlocks.withProject(blocksPlace, blocks));

  /// [kind] over the whole height of [tab], or of the left side for null;
  /// for no [kind], every block of it as the owner left them.
  WindowLayout withTall(PanelTab? tab, CompactBlockKind? kind) =>
      tallOn(tab) == kind
      ? this
      : copyWith(keptBlocks: keptBlocks.withTall(tab, blocksPlace, kind));

  /// The side [kind] stands on with no other block tall, which would leave
  /// [kind] its heading alone.
  WindowLayout withRoomFor(CompactBlockKind kind) {
    final tab = tabOf(kind);
    return tallOn(tab) == kind ? this : withTall(tab, null);
  }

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

  /// [project]'s closed routines [shown] under their row or folded
  /// ([trackerRoutineClosedShown]).
  WindowLayout withTrackerRoutineClosedShown(String project, bool shown) =>
      copyWith(
        trackerRoutineClosedShown: Set.unmodifiable({
          for (final kept in trackerRoutineClosedShown)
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

  /// [path] open beside the console of the row [key] and shown; a file open
  /// already keeps its place. An item the row's session holds whose tab was
  /// closed ([FileTabs.held]) opens among the held ones open, in their
  /// order, the others after the tabs there (task 238, requirement 2).
  WindowLayout withFileOpened(String key, String path) {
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
      ),
    );
  }

  /// The file [path] of the row [key] closed. Shown, it leaves the one on
  /// its left shown, the console when it was the first, or the first after
  /// the items held, which stand beside the console (task 507). An item the
  /// row's session holds stays held ([FileTabs.held]), its tab closed till it
  /// is opened again or let go: task 238, requirement 8, «Пока сессия держит
  /// пункт, закрытая вкладка сама не возвращается».
  WindowLayout withFileClosed(String key, String path) {
    final tabs = fileTabs[key];
    final at = tabs?.files.indexOf(path) ?? -1;
    if (tabs == null || at < 0) return this;
    final files = [...tabs.files]..removeAt(at);
    final held = tabs.held.contains(path);
    final shown = tabs.shown != path
        ? tabs.shown
        : at == 0 || (tabs.held.contains(files[at - 1]) && !held)
        ? null
        : files[at - 1];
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
  /// goes after them, open, those of one list in its order. One no longer
  /// held leaves the row: its tab goes, and the console is shown if it
  /// was. One in [unsure], whose holder the window cannot judge yet, stays
  /// as it is held, open or closed, unless another row holds it now. A tab
  /// closed while held does not come back here: task 238, requirement 8.
  /// One taken brings the tabs of
  /// its own page ([trackerPageKey]) beside it, and that page goes, and
  /// its tab leaves an epic's page it stood on: an item has one place. The
  /// tab shown stays shown. The same layout when nothing changes.
  ///
  /// Task 62 of the tracker: «если задач несколько, то все в порядке взятия
  /// в работу»; task 125, `docs/records/2026-12-05-tracker-tab-rework-design.md`,
  /// «Сессия берёт пункт» and «Сессия отпускает пункт».
  WindowLayout withTasksHeld(
    Map<String, List<String>> heldNow, {
    Set<String> unsure = const {},
  }) {
    final taken = {for (final paths in heldNow.values) ...paths};
    var layout = this;
    final fresh = <String>{};
    for (final key in {...fileTabs.keys, ...heldNow.keys}) {
      if (trackerPageOf(key) != null) continue;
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
      final come = [
        for (final path in held)
          if (!was.contains(path)) path,
      ];
      fresh.addAll(come);
      final pages = [
        for (final path in come) ?layout.fileTabs[trackerPageKey(path)],
      ];
      // The ones held open stand first, a tab closed while held staying
      // closed, and those new open.
      final files = <String>{
        for (final path in held)
          if (come.contains(path) || (tabs?.files.contains(path) ?? false))
            path,
        for (final path in [
          ...?tabs?.files,
          for (final page in pages) ...page.files,
        ])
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
                  for (final path in [
                    ...?tabs?.sources,
                    for (final page in pages) ...page.sources,
                  ])
                    if (!let.contains(path)) path,
                }),
                changes: Set.unmodifiable({
                  for (final path in [
                    ...?tabs?.changes,
                    for (final page in pages) ...page.changes,
                  ])
                    if (!let.contains(path)) path,
                }),
                places: Map.unmodifiable({
                  for (final MapEntry(:key, :value) in [
                    ...?tabs?.places.entries,
                    for (final page in pages) ...page.places.entries,
                  ])
                    if (!let.contains(key)) key: value,
                }),
                anchors: Map.unmodifiable({
                  for (final MapEntry(:key, :value) in [
                    ...?tabs?.anchors.entries,
                    for (final page in pages) ...page.anchors.entries,
                  ])
                    if (!let.contains(key)) key: value,
                }),
                panels: Map.unmodifiable({
                  for (final MapEntry(:key, :value) in [
                    ...?tabs?.panels.entries,
                    for (final page in pages) ...page.panels.entries,
                  ])
                    if (!let.contains(key)) key: value,
                }),
              ),
      );
    }
    for (final path in fresh) {
      layout = layout._withFileTabs(trackerPageKey(path), null);
      for (final key in layout.fileTabs.keys.toList()) {
        if (trackerPageOf(key) != null) {
          layout = layout.withFileClosed(key, path);
        }
      }
    }
    return layout;
  }

  /// The page of the tracker's item [path] closed, the tabs open on it
  /// with it: task 238, requirement 9. Which page the centre shows then is
  /// the window's to say.
  WindowLayout withItemPageClosed(String path) =>
      _withFileTabs(trackerPageKey(path), null);

  /// The tracker's tabs at the paths [moves] names, each from its old path
  /// to its new, in every row it is open in: a routine's from its number to
  /// its key (task 426). A tab at the new path already keeps its own.
  ///
  /// So does the item's own page, with the files open on it, and the centre
  /// that showed it (the first review of task 426, finding 6): a page at the
  /// old path would be one of an item gone, and close with its files.
  WindowLayout withTrackerTabsRenamed(Map<String, String> moves) {
    var next = this;
    for (final key in fileTabs.keys) {
      for (final MapEntry(key: from, value: to) in moves.entries) {
        next = next.withFileRenamed(key, from, to);
      }
    }
    for (final MapEntry(key: from, value: to) in moves.entries) {
      if (trackerTabOf(from) == null || trackerTabOf(to) == null) continue;
      final page = trackerPageKey(from), onto = trackerPageKey(to);
      if (next.fileTabs[page] case final tabs?) {
        next = next._withFileTabs(page, null);
        if (!next.fileTabs.containsKey(onto)) {
          next = next._withFileTabs(onto, tabs);
        }
      }
      if (next.centreItem == from) next = next.showing(next.centre, item: to);
    }
    return next;
  }

  /// The tracker's tab [path] moved from the row or page [from] to [to],
  /// last there, not shown: a task gone to another epic (task 125). The
  /// same layout when [from] has no such tab.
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
      ),
    );
  }

  /// The tracker's tabs of the row [from] gone to the places [moves] names
  /// for them, by path, as [withTrackerTabMoved] moves one: last there, a
  /// tab there already not doubled. One whose place is its item's own page
  /// leaves only: that page's first tab is its own. The tab [shown], if it
  /// moved, is shown at its place, its own page on its own tab. Task 234:
  /// the tabs of a row that left the window, and the centre's with them,
  /// in one change.
  WindowLayout withTrackerTabsLeft(
    String from,
    Map<String, String> moves, {
    String? shown,
  }) {
    var layout = this;
    for (final MapEntry(key: path, value: to) in moves.entries) {
      layout = trackerPageOf(to) == path
          ? layout.withFileClosed(from, path)
          : layout.withTrackerTabMoved(from, path, to);
    }
    if (moves[shown] case final to? when shown != null) {
      layout = layout.withFileShown(
        to,
        trackerPageOf(to) == shown ? null : shown,
      );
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

  /// The section [words] of the task file [file] [folded] or open; a file
  /// with no folded section left is dropped.
  WindowLayout withTodoFolded(
    String file,
    String words, {
    required bool folded,
  }) {
    final kept = todoFolded[file] ?? const <String>[];
    if (folded == kept.contains(words)) return this;
    final now = [
      for (final other in kept)
        if (other != words) other,
      if (folded) words,
    ];
    return copyWith(
      todoFolded: Map.unmodifiable({
        for (final MapEntry(:key, :value) in todoFolded.entries)
          if (key != file) key: value,
        if (now.isNotEmpty) file: List<String>.unmodifiable(now),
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

  /// How the tasks of epic [epic] of the tracker of [project] stand at the
  /// top of its page ([trackerEpicViews]); the full view for one with none.
  HeldView trackerEpicViewOf(String project, int epic) =>
      trackerEpicViews[project]?[epic] ?? HeldView.full;

  /// [view] as the view of the tasks of epic [epic] of the tracker of
  /// [project]; the full one written as none, and a project with no epic
  /// left in another view dropped.
  WindowLayout withTrackerEpicView(String project, int epic, HeldView view) {
    if (trackerEpicViewOf(project, epic) == view) return this;
    final now = {
      for (final MapEntry(:key, :value)
          in (trackerEpicViews[project] ?? const <int, HeldView>{}).entries)
        if (key != epic) key: value,
      if (view != HeldView.full) epic: view,
    };
    return copyWith(
      trackerEpicViews: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerEpicViews.entries)
          if (key != project) key: value,
        if (now.isNotEmpty) project: Map<int, HeldView>.unmodifiable(now),
      }),
    );
  }

  /// The closed tasks of the epic [epic] of the block kept by [block]
  /// [shown] or folded ([trackerClosedShown]); a block with none shown left
  /// is dropped.
  WindowLayout withTrackerClosedShown(
    String block,
    int epic, {
    required bool shown,
  }) {
    final kept = trackerClosedShown[block] ?? const <int>{};
    if (shown == kept.contains(epic)) return this;
    final now = {...kept};
    if (shown) {
      now.add(epic);
    } else {
      now.remove(epic);
    }
    return copyWith(
      trackerClosedShown: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerClosedShown.entries)
          if (key != block) key: value,
        if (now.isNotEmpty) block: Set<int>.unmodifiable(now),
      }),
    );
  }

  /// The key of [group]'s folds of the block kept by [block] in
  /// [trackerGroupsFolded]: `'<block>|open'` or `'<block>|deferred'`.
  static String trackerGroupKey(String block, TrackerEpicGroup group) =>
      '$block|${group.name}';

  /// The [group] of the epic [epic]'s tasks in the block kept by [block]
  /// [folded] or shown (task 245): the open and put off ones in
  /// [trackerGroupsFolded], a key with none folded left dropped; the
  /// closed ones in [trackerClosedShown] ([withTrackerClosedShown]), so
  /// that what the owner unfolded before stays.
  WindowLayout withTrackerGroupFolded(
    String block,
    TrackerEpicGroup group,
    int epic, {
    required bool folded,
  }) {
    if (group == TrackerEpicGroup.closed) {
      return withTrackerClosedShown(block, epic, shown: !folded);
    }
    final slot = trackerGroupKey(block, group);
    final kept = trackerGroupsFolded[slot] ?? const <int>{};
    if (folded == kept.contains(epic)) return this;
    final now = {...kept};
    if (folded) {
      now.add(epic);
    } else {
      now.remove(epic);
    }
    return copyWith(
      trackerGroupsFolded: Map.unmodifiable({
        for (final MapEntry(:key, :value) in trackerGroupsFolded.entries)
          if (key != slot) key: value,
        if (now.isNotEmpty) slot: Set<int>.unmodifiable(now),
      }),
    );
  }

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

  /// The marks of the tasks of [file] taken to a session ([todoSent]),
  /// [sent] in place of those it had; a file with none left is dropped.
  WindowLayout withTodoSent(String file, TodoMarks sent) => copyWith(
    todoSent: Map.unmodifiable({
      for (final MapEntry(:key, :value) in todoSent.entries)
        if (key != file) key: value,
      if (sent.marks.isNotEmpty)
        file: TodoMarks(text: sent.text, marks: List.unmodifiable(sent.marks)),
    }),
  );

  /// The dividers and the column of tab buttons: what stands in the row
  /// beside the areas.
  double get _between =>
      dividerWidth + (rightShut ? 0 : dividerWidth) + tabRailWidth;

  /// The narrowest the window may be: every visible area at its minimum,
  /// and the column of tab buttons.
  double minimumWindowWidth() =>
      centreMinimum +
      _between +
      leftMinimum +
      (rightShut ? 0 : limitsNow(WindowSide.right).$1);

  /// The widths the sides are drawn at in a window this wide. The owner's
  /// widths while they fit; when they do not, the right gives way first,
  /// down to its minimum, then the left. A window narrower than the minimum
  /// — a frame restored on a smaller screen — draws them both at their
  /// minimums and leaves the centre what is left.
  ({double left, double right}) fittedWidths(double windowWidth) {
    var left = leftWidth;
    var right = rightShut ? 0.0 : _rightNow;
    var short = left + right + _between + centreMinimum - windowWidth;
    if (short > 0 && !rightShut) {
      final given = math.min(short, right - limitsNow(WindowSide.right).$1);
      right -= given;
      short -= given;
    }
    if (short > 0) {
      left -= math.min(short, left - leftMinimum);
    }
    return (left: left, right: right);
  }

  /// How wide the centre is drawn in a window [windowWidth] wide: what the
  /// sides, the dividers and the column of tab buttons leave it
  /// ([fittedWidths]).
  double centreWidth(double windowWidth) {
    final width = math.max(windowWidth, minimumWindowWidth());
    final drawn = fittedWidths(width);
    return width - drawn.left - drawn.right - _between;
  }

  /// How wide the centre of a window [windowWidth] wide is once it leaves
  /// the changes it shows, as wide as it is with none: the console under
  /// them lies at this width, or its program would draw its whole screen
  /// anew at each look at them and each way back.
  double consoleWidth(double windowWidth) =>
      atChanges(null).centreWidth(windowWidth);

  /// How much narrower the centre of a window [windowWidth] wide grows as a
  /// world is created: the World's tab opens where the centre is
  /// ([shownTab]), and the panel with it if it was folded, the window
  /// widened to its least if it must be. A new world takes the shape of the
  /// page left it, not of the page its form was on (owner, 2026-11-04: his
  /// world of 1.29 ran past the page).
  double newWorldNarrows(double windowWidth) {
    final after = shownTab(PanelTab.world);
    final widened = math.max(windowWidth, after.minimumWindowWidth());
    return centreWidth(windowWidth) - after.centreWidth(widened);
  }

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
      CompactBlockKind.trackerRoutine.name,
      CompactBlockKind.trackerDeferred.name,
      CompactBlockKind.trackerArchive.name,
    };
    final rows = [
      for (final row in arrangedBlockRows(compactBlocks))
        if (movable.contains(CompactBlockKind.values.byName(row.id)) &&
            (named.contains(row.id) || !overTracker.contains(row.id)))
          row,
    ];
    return copyWith(
      left: const [],
      tabs: spreadOverTabs(
        [for (final row in rows) CompactBlockKind.values.byName(row.id)],
        hidden: {
          for (final row in rows)
            if (!row.shown) CompactBlockKind.values.byName(row.id),
        },
      ),
      chartRows: arrangedChartRows(compactBlocks),
      arranged: true,
    );
  }

  /// Given [left] or [tabs], the blocks are held as [WindowLayout.new]
  /// holds them ([arrangedBlocks]); given neither, they are kept as they
  /// are.
  WindowLayout copyWith({
    List<CompactBlockKind>? left,
    Map<PanelTab, List<CompactBlockKind>>? tabs,
    List<CompactBlockChoice>? chartRows,
    double? leftWidth,
    double? rightWidth,
    DashboardSection? centre,
    List<String>? unmarkedLaunches,
    bool? arranged,
    bool? signsMove,
    SignStyle? signStyle,
    Duration? sendDelay,
    bool? actionLog,
    Map<String, String?>? todoFiles,
    KeptBlocks? keptBlocks,
    Set<String>? trackerAllReleases,
    Set<String>? trackerArchiveByNumber,
    Map<String, String>? trackerRowOrder,
    Set<String>? trackerRoutinePausedShown,
    Set<String>? trackerRoutineClosedShown,
    Map<String, List<String>>? todoFolded,
    Map<String, Set<int>>? trackerFolded,
    Map<String, Set<int>>? trackerClosedShown,
    Map<String, Set<int>>? trackerGroupsFolded,
    Map<String, Map<int, HeldView>>? trackerEpicViews,
    Map<String, Set<TrackerTypeKey?>>? trackerHiddenTypes,
    Map<String, Map<String, Set<TrackerDatePeriod>>>? trackerHiddenPeriods,
    Map<String, TodoMarks>? todoSent,
    Map<String, TabMemory>? tabMemory,
    String? place,
    String? blocksPlace,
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
  }) {
    final blocks = left == null && tabs == null
        ? (left: this.left, tabs: this.tabs)
        : arrangedBlocks(left ?? this.left, (tabs ?? this.tabs).entries);
    return WindowLayout._(
      left: blocks.left,
      tabs: blocks.tabs,
      chartRows: chartRows ?? this.chartRows,
      leftWidth: leftWidth ?? this.leftWidth,
      rightWidth: rightWidth ?? this.rightWidth,
      centre: centre ?? this.centre,
      centreJob: centreJob,
      centreTerminal: centreTerminal,
      centreThread: centreThread,
      centreItem: centreItem,
      centreProject: centreProject,
      terminals: terminals,
      unmarkedLaunches: unmarkedLaunches ?? this.unmarkedLaunches,
      arranged: arranged ?? this.arranged,
      signsMove: signsMove ?? this.signsMove,
      signStyle: signStyle ?? this.signStyle,
      sendDelay: sendDelay ?? this.sendDelay,
      actionLog: actionLog ?? this.actionLog,
      codeEditor: codeEditor,
      consoleFont: consoleFont,
      consoleWeight: consoleWeight,
      consoleBold: consoleBold,
      todoFiles: todoFiles ?? this.todoFiles,
      doneOpenAtFirst: doneOpenAtFirst,
      waitingOnlyAtFirst: waitingOnlyAtFirst,
      keptBlocks: keptBlocks ?? this.keptBlocks,
      trackerAllReleases: trackerAllReleases ?? this.trackerAllReleases,
      trackerArchiveByNumber:
          trackerArchiveByNumber ?? this.trackerArchiveByNumber,
      trackerRowOrder: trackerRowOrder ?? this.trackerRowOrder,
      trackerRoutinePausedShown:
          trackerRoutinePausedShown ?? this.trackerRoutinePausedShown,
      trackerRoutineClosedShown:
          trackerRoutineClosedShown ?? this.trackerRoutineClosedShown,
      todoFolded: todoFolded ?? this.todoFolded,
      trackerFolded: trackerFolded ?? this.trackerFolded,
      trackerClosedShown: trackerClosedShown ?? this.trackerClosedShown,
      trackerGroupsFolded: trackerGroupsFolded ?? this.trackerGroupsFolded,
      trackerEpicViews: trackerEpicViews ?? this.trackerEpicViews,
      trackerHiddenTypes: trackerHiddenTypes ?? this.trackerHiddenTypes,
      trackerHiddenPeriods: trackerHiddenPeriods ?? this.trackerHiddenPeriods,
      todoSent: todoSent ?? this.todoSent,
      tabMemory: tabMemory ?? this.tabMemory,
      place: place ?? this.place,
      blocksPlace: blocksPlace ?? this.blocksPlace,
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
    );
  }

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
    'centre_item': ?centreItem,
    'centre_project': ?centreProject,
    if (terminals.isNotEmpty)
      'terminals': [
        for (final kept in terminals) {'id': kept.id, 'folder': kept.folder},
      ],
    if (unmarkedLaunches.isNotEmpty) 'unmarked_launches': unmarkedLaunches,
    'arranged': arranged,
    'signs_move': signsMove,
    'sign_style': signStyle.name,
    'send_delay_ms': sendDelay.inMilliseconds,
    'action_log': actionLog,
    'session_heading': sessionHeading.toJson(),
    'code_editor': ?codeEditor,
    'console_font': ?consoleFont,
    'console_weight': ?consoleWeight,
    'console_bold': ?consoleBold,
    // Null values are written: they are the owner's «no todo here».
    'todo_files': todoFiles,
    'todo_done_open': doneOpenAtFirst,
    if (waitingOnlyAtFirst) 'tracker_waiting_only': true,
    'kept_blocks': keptBlocks.toJson(),
    if (trackerAllReleases.isNotEmpty)
      'tracker_all_releases': [...trackerAllReleases]..sort(),
    if (trackerArchiveByNumber.isNotEmpty)
      'tracker_archive_by_number': [...trackerArchiveByNumber]..sort(),
    if (trackerRowOrder.isNotEmpty) 'tracker_row_order': trackerRowOrder,
    if (trackerRoutinePausedShown.isNotEmpty)
      'tracker_routine_paused_shown': [...trackerRoutinePausedShown]..sort(),
    if (trackerRoutineClosedShown.isNotEmpty)
      'tracker_routine_closed_shown': [...trackerRoutineClosedShown]..sort(),
    if (todoFolded.isNotEmpty) 'todo_folded': todoFolded,
    if (trackerFolded.isNotEmpty)
      'tracker_folded': {
        for (final MapEntry(key: project, value: epics)
            in trackerFolded.entries)
          project: [...epics]..sort(),
      },
    if (trackerClosedShown.isNotEmpty)
      'tracker_closed_shown': {
        for (final MapEntry(key: block, value: epics)
            in trackerClosedShown.entries)
          block: [...epics]..sort(),
      },
    if (trackerGroupsFolded.isNotEmpty)
      'tracker_groups_folded': {
        for (final MapEntry(key: group, value: epics)
            in trackerGroupsFolded.entries)
          group: [...epics]..sort(),
      },
    if (trackerEpicViews.isNotEmpty)
      'tracker_epic_views': {
        for (final MapEntry(key: project, value: epics)
            in trackerEpicViews.entries)
          project: {
            for (final MapEntry(key: epic, value: view) in epics.entries)
              '$epic': view.name,
          },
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
          row: {
            'files': tabs.files,
            'shown': ?tabs.shown,
            if (tabs.held.isNotEmpty) 'held': tabs.held,
            if (tabs.sources.isNotEmpty) 'sources': [...tabs.sources],
            if (tabs.changes.isNotEmpty) 'changes': [...tabs.changes],
            if (tabs.places.isNotEmpty) 'places': tabs.places,
            if (tabs.anchors.isNotEmpty) 'anchors': tabs.anchors,
            if (tabs.panels.isNotEmpty)
              'panels': {
                for (final MapEntry(key: path, value: memory)
                    in tabs.panels.entries)
                  path: _tabMemoryJson(memory),
              },
          },
      },
    // Under a name of its own: the builds before 2026-11-06 wrote
    // `todo_sent`, the marks by their words, which is still read.
    if (todoSent.isNotEmpty)
      'todo_marks': {
        for (final MapEntry(key: file, value: marks) in todoSent.entries)
          file: marks.toJson(),
      },
    // A list rather than a map, so that the tabs keep an order of their own
    // once there are more of them. Its presence says the sides of before
    // have been read into it.
    'tabs': [
      for (final MapEntry(key: tab, value: blocks) in tabs.entries)
        {
          'id': tab.name,
          'blocks': [for (final kind in blocks) kind.name],
        },
    ],
    // Written empty too: its presence says the old fold, `right_folded`, has
    // been read into it.
    'tab_memory': {
      for (final MapEntry(key: place, value: memory) in tabMemory.entries)
        place: _tabMemoryJson(memory),
    },
  };

  String encode() => jsonEncode(toJson());

  /// What the memory held, or nothing when it held nothing this build can
  /// read. Never throws: a window that cannot come up because of what it wrote
  /// last time has no way to be told otherwise.
  static WindowLayout? decode(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      return fromJson(jsonDecode(text));
    } on FormatException {
      return null;
    }
  }

  /// As much of a stored layout as this build understands. Names it does not
  /// know and names said twice are dropped; a block the stored layout does not
  /// mention — new in this build — goes last in its home tab.
  ///
  /// A layout written before the tabs, or with no tab this build can read,
  /// has its sides spread over them ([spreadOverTabs]), and its right
  /// side's fold read as the fold of the centre with no project. Those keys
  /// are read for that alone, and never written again; what a build before
  /// kept of the World's panel, its folds and its width, and of the
  /// console's panel, its width, is not read.
  static WindowLayout? fromJson(Object? value) {
    if (value is! Map) return null;
    final placed = <CompactBlockKind>{};
    List<CompactBlockKind> blocks(Object? names) {
      final found = <CompactBlockKind>[];
      if (names is! List) return found;
      for (final name in names) {
        final kind = movableNamed(name);
        if (kind != null && placed.add(kind)) found.add(kind);
      }
      return found;
    }

    var left = blocks(value['left']);
    var tabs = tabsFromJson(value['tabs']);
    // Written before task 326: the periodic tasks right under In progress
    // are where task 84 put them, not the owner, and go over it, once.
    if (tabs != null &&
        switch (value['version']) {
          final int written => written < 3,
          _ => true,
        }) {
      left = routineOverWorking(left);
      tabs = [
        for (final MapEntry(key: tab, value: blocks) in tabs)
          MapEntry(tab, routineOverWorking(blocks)),
      ];
    }
    if (tabs == null) {
      final right = blocks(value['right']);
      final console = blocks(value['console']);
      // Written before the console had a panel: the tasks go to it from
      // wherever they stood, by the owner's word of 2026-11-02, «по
      // умолчанию пусть там будет только один блок ToDo»; and from it to
      // their tab.
      if (value['console'] is! List) {
        left.remove(CompactBlockKind.todo);
        right.remove(CompactBlockKind.todo);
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
        if (_tabMemoryFromJson(memory) case final read?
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
          terminals.add((id: id, folder: folder));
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
    final arranged = arrangedBlocks(left, tabs);
    return WindowLayout._(
      left: arranged.left,
      tabs: arranged.tabs,
      tabMemory: Map.unmodifiable(tabMemory),
      place: noProjectPlace,
      blocksPlace: noProjectPlace,
      changesAt: null,
      sessionHeading: SessionHeading.fromJson(value['session_heading']),
      fileTabs: _fileTabsFromJson(value['file_tabs']),
      historyDrawer: HistoryDrawerPlace.fromJson(value['history_drawer']),
      sessionPanes: _sessionPanesFromJson(value['session_panes']),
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
      leftWidth: _width(value['left_width'], defaultLeftWidth, WindowSide.left),
      rightWidth: _width(
        value['right_width'],
        defaultRightWidth,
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
      // An item's page under nothing else; a path of another shape is
      // someone else's file.
      centreItem: switch (value['centre_item']) {
        final String item
            when centreJob == null &&
                storedTerminal == null &&
                centreThread == null &&
                trackerTabOf(item) != null =>
          item,
        _ => null,
      },
      // A project's page under nothing else, an item's page included.
      centreProject: switch ((value['centre_project'], value['centre_item'])) {
        (final String folder, final item)
            when folder.isNotEmpty &&
                centreJob == null &&
                storedTerminal == null &&
                centreThread == null &&
                (item is! String || trackerTabOf(item) == null) =>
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
      doneOpenAtFirst: value['todo_done_open'] == true,
      waitingOnlyAtFirst: value['tracker_waiting_only'] == true,
      keptBlocks: KeptBlocks.fromJson(value['kept_blocks']),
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
      trackerRoutineClosedShown: Set.unmodifiable({
        if (value['tracker_routine_closed_shown'] case final List stored)
          ...stored.whereType<String>(),
      }),
      todoFolded: Map.unmodifiable({
        if (value['todo_folded'] case final Map stored)
          for (final MapEntry(key: file, value: words) in stored.entries)
            if (file is String && words is List)
              if ([...words.whereType<String>()] case final kept
                  when kept.isNotEmpty)
                file: List<String>.unmodifiable(kept),
      }),
      trackerFolded: Map.unmodifiable({
        if (value['tracker_folded'] case final Map stored)
          for (final MapEntry(key: project, value: epics) in stored.entries)
            if (project is String && epics is List)
              if ({...epics.whereType<int>()} case final kept
                  when kept.isNotEmpty)
                project: Set<int>.unmodifiable(kept),
      }),
      trackerClosedShown: Map.unmodifiable({
        if (value['tracker_closed_shown'] case final Map stored)
          for (final MapEntry(key: block, value: epics) in stored.entries)
            if (block is String && epics is List)
              if ({...epics.whereType<int>()} case final kept
                  when kept.isNotEmpty)
                block: Set<int>.unmodifiable(kept),
      }),
      trackerGroupsFolded: Map.unmodifiable({
        if (value['tracker_groups_folded'] case final Map stored)
          for (final MapEntry(key: group, value: epics) in stored.entries)
            if (group is String && epics is List)
              if ({...epics.whereType<int>()} case final kept
                  when kept.isNotEmpty)
                group: Set<int>.unmodifiable(kept),
      }),
      // A view this build does not know, or the full one, is none.
      trackerEpicViews: Map.unmodifiable({
        if (value['tracker_epic_views'] case final Map stored)
          for (final MapEntry(key: project, value: epics) in stored.entries)
            if (project is String && epics is Map)
              if (<int, HeldView>{
                    for (final MapEntry(key: epic, value: view)
                        in epics.entries)
                      if ((
                            epic is String ? int.tryParse(epic) : null,
                            HeldView.values
                                .where((known) => known.name == view)
                                .firstOrNull,
                          )
                          case (final number?, final known?)
                          when known != HeldView.full)
                        number: known,
                  }
                  case final kept when kept.isNotEmpty)
                project: Map<int, HeldView>.unmodifiable(kept),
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
      todoSent: Map.unmodifiable({
        if (value['todo_sent'] case final Map stored)
          for (final MapEntry(key: file, value: tasks) in stored.entries)
            if (file is String && tasks is Map)
              if ([
                    for (final MapEntry(key: words, value: sent)
                        in tasks.entries)
                      if (words is String)
                        ?TodoSent.fromJson(sent, words: words),
                  ]
                  case final kept when kept.isNotEmpty)
                file: TodoMarks(marks: List.unmodifiable(kept)),
        if (value['todo_marks'] case final Map stored)
          for (final MapEntry(key: file, value: marks) in stored.entries)
            if (file is String) file: ?TodoMarks.fromJson(marks),
      }),
    );
  }

  /// A stored width within [side]'s limits.
  static double _width(Object? stored, double fallback, WindowSide side) {
    if (stored is! num || !stored.isFinite) return fallback;
    final (minimum, maximum) = limitsOf(side);
    return stored.toDouble().clamp(minimum, maximum);
  }
}

/// How History of the agents' consoles was left: its tab shown or not, and
/// its filter. One for every session ([WindowLayout.historyDrawerOf]).
/// History stood as a drawer under the console as well, open or not and at
/// its share of the height, «иметь перед собой одновременно всегда готовую
/// сводку и часть консоли» (the owner, 2026-11-12), until «убери Беседу
/// из Консоли» (2026-12-04): what a build before it wrote of the drawer
/// is read as nothing. It kept when the owner was last told what History
/// is, and whether to tell again, till «Беседу хранить всегда на диске»
/// (the owner's task 296, 2026-12-13) took the telling away: what a build
/// before it wrote of that is read as nothing too.
@immutable
final class HistoryDrawerPlace {
  const HistoryDrawerPlace({
    this.filter = HistoryFilter.all,
    this.full = false,
  });

  /// Which entries its page shows, chosen in the row of filters in its
  /// header or in its menu.
  final HistoryFilter filter;

  /// Whether History's tab is shown, over the whole agent, its console
  /// under it unseen: «беседу сделать отдельной вкладкой наравне
  /// с Консолью» (the owner's task 74, 2026-12-03). ⌘Y and «View →
  /// Conversation» turn it on and off; a file shown over it keeps it, to
  /// come back to.
  final bool full;

  HistoryDrawerPlace copyWith({HistoryFilter? filter, bool? full}) =>
      HistoryDrawerPlace(
        filter: filter ?? this.filter,
        full: full ?? this.full,
      );

  Map<String, Object?> toJson() => {
    if (filter != HistoryFilter.all) 'filter': filter.name,
    if (full) 'full': true,
  };

  /// What was written, or History as it starts. «Сводка» written as its
  /// filter, before 2026-11-28, is «Всё».
  static HistoryDrawerPlace fromJson(Object? value) {
    if (value is! Map) return const HistoryDrawerPlace();
    return HistoryDrawerPlace(
      filter: HistoryFilter.fromName(value['filter']),
      full: value['full'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HistoryDrawerPlace &&
      other.filter == filter &&
      other.full == full;

  @override
  int get hashCode => Object.hash(filter, full);

  @override
  String toString() => 'HistoryDrawerPlace(filter: $filter, full: $full)';
}

/// History of one row as the owner left it ([WindowLayout.sessionPanes]):
/// its tab shown or not, and its filter. A filter of none is the one
/// History starts with. A build before «убери Беседу из Консоли» (the
/// owner, 2026-12-04) kept the drawer under the console here as well, open
/// or not, its share, its lines, the summary alone and put away from over
/// the whole agent: read as nothing.
///
/// And how the tasks the row's session holds are drawn at the top of its
/// Conversation ([heldView], task 237): as the tab and the filter, kept for
/// the row, over a restart too. None is the full view, which a new session
/// starts with: «вид 1. с остальным согласен» (the owner, 2026-12-09); a
/// row in it is not written, and `held_view: 'full'` reads as it.
///
/// And how the offers under its Conversation's prompt were left
/// ([offersOpen], [offersShown], task 219): open or folded, and the offer
/// whose tab was shown. A new session's are folded, and so is a layout
/// written before them. And the offer the owner chose, gone for a moment
/// while another stands in for it, with its stage ([offersChosen],
/// [offersChosenStage], task 283).
@immutable
final class SessionPanes {
  const SessionPanes({
    this.historyFilter,
    this.historyFull = false,
    this.heldView,
    this.offersOpen = false,
    this.offersShown,
    this.offersChosen,
    this.offersChosenStage,
  });

  final HistoryFilter? historyFilter;

  /// History's tab shown ([HistoryDrawerPlace.full]).
  final bool historyFull;

  /// The view of the tasks held at the top of the Conversation
  /// ([WindowLayout.heldViewOf]); none, or [HeldView.full], the full one.
  final HeldView? heldView;

  /// Whether the offers under the Conversation's prompt are open
  /// ([WindowLayout.offersOf]).
  final bool offersOpen;

  /// The offer whose tab they showed; none, the first.
  final SessionOfferKey? offersShown;

  /// The offer the owner chose, gone from the list while [offersShown]
  /// stands in for it ([OffersPlace.chosen]), and the stage of an
  /// acceptance chosen ([OffersPlace.chosenStage]).
  final SessionOfferKey? offersChosen;
  final String? offersChosenStage;

  /// As a row with none of its own: nothing worth keeping.
  bool get isDefault =>
      historyFilter == null &&
      !historyFull &&
      (heldView == null || heldView == HeldView.full) &&
      !offersOpen &&
      offersShown == null &&
      offersChosen == null &&
      offersChosenStage == null;

  SessionPanes copyWith({
    HistoryFilter? historyFilter,
    bool? historyFull,
    HeldView? heldView,
  }) => SessionPanes(
    historyFilter: historyFilter ?? this.historyFilter,
    historyFull: historyFull ?? this.historyFull,
    heldView: heldView ?? this.heldView,
    offersOpen: offersOpen,
    offersShown: offersShown,
    offersChosen: offersChosen,
    offersChosenStage: offersChosenStage,
  );

  Map<String, Object?> toJson() => {
    'history_filter': ?historyFilter?.name,
    if (historyFull) 'history_full': true,
    if (heldView case final view? when view != HeldView.full)
      'held_view': view.name,
    if (offersOpen) 'offers_open': true,
    if (offersShown case final shown?)
      'offers_shown': {
        'project': shown.project,
        ..._offerItemJson(shown.item),
        'offer': shown.offer,
      },
    if (offersChosen case final chosen?)
      'offers_chosen': {
        'project': chosen.project,
        ..._offerItemJson(chosen.item),
        'offer': chosen.offer,
        'stage': ?offersChosenStage,
      },
  };

  /// An offer's item as the file writes it: `item`, a number, or a
  /// routine's `routine`, its key (task 426).
  static Map<String, Object> _offerItemJson(TrackerRef item) => switch (item) {
    TrackerNumber(:final value) => {'item': value},
    TrackerRoutineKey(:final value) => {'routine': value},
  };

  static SessionOfferKey? _offerKeyOf(Object? value) => switch (value) {
    {
      'project': final String project,
      'routine': final String key,
      'offer': final int offer,
    } =>
      (project: project, item: TrackerRoutineKey(key), offer: offer),
    {
      'project': final String project,
      'item': final int item,
      'offer': final int offer,
    } =>
      (project: project, item: TrackerNumber(item), offer: offer),
    _ => null,
  };

  /// What was written; a filter or a view this build does not know is
  /// none: «Сводка», of a build before 2026-11-28, too.
  static SessionPanes fromJson(Map<Object?, Object?> value) {
    final filter = value['history_filter'];
    final view = value['held_view'];
    return SessionPanes(
      historyFilter: HistoryFilter.values
          .where((known) => known.name == filter)
          .firstOrNull,
      historyFull: value['history_full'] == true,
      heldView: HeldView.values
          .where((known) => known.name == view)
          .firstOrNull,
      offersOpen: value['offers_open'] == true,
      offersShown: _offerKeyOf(value['offers_shown']),
      offersChosen: _offerKeyOf(value['offers_chosen']),
      offersChosenStage: switch (value['offers_chosen']) {
        {'stage': final String stage} => stage,
        _ => null,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SessionPanes &&
      other.historyFilter == historyFilter &&
      other.historyFull == historyFull &&
      other.heldView == heldView &&
      other.offersOpen == offersOpen &&
      other.offersShown == offersShown &&
      other.offersChosen == offersChosen &&
      other.offersChosenStage == offersChosenStage;

  @override
  int get hashCode => Object.hash(
    historyFilter,
    historyFull,
    heldView,
    offersOpen,
    offersShown,
    offersChosen,
    offersChosenStage,
  );

  @override
  String toString() =>
      'SessionPanes(history: $historyFilter, full: $historyFull, '
      'held: $heldView, offers open: $offersOpen, shown: $offersShown, '
      'chosen: $offersChosen $offersChosenStage)';
}

/// The stored panes this build can read: a key of [isFileTabsKey]'s shape;
/// a row left as one with none is dropped.
Map<String, SessionPanes> _sessionPanesFromJson(Object? value) {
  if (value is! Map) return const {};
  return Map.unmodifiable({
    for (final MapEntry(:key, value: stored) in value.entries)
      if (key is String && isFileTabsKey(key) && stored is Map)
        if (SessionPanes.fromJson(stored) case final panes
            when !panes.isDefault)
          key: panes,
  });
}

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
  });

  /// The tabs open in their order, those of [held] open first, in its
  /// order ([heldOpen]).
  final List<String> files;
  final String? shown;

  /// The tracker's items the row's session holds, in the order it took them
  /// ([WindowLayout.withTasksHeld]), whether their tabs are open or not: an
  /// item here and not among [files] had its tab closed, and it stays
  /// closed while the session holds the item, after a restart too (task
  /// 238, requirement 8). Those open stand first among [files], right of
  /// the console, as task 62 of the tracker put them: «показывать её
  /// вкладкой на ряду с консолью, сразу справа от неё».
  final List<String> held;

  /// The items of [held] whose tabs are open, in [held]'s order.
  List<String> get heldOpen => [
    for (final path in held)
      if (files.contains(path)) path,
  ];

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
  /// of the changes, open. Read in place of [WindowLayout.tabMemory] there
  /// ([WindowLayout.memoryAt]), so that a look at the changes leaves the
  /// project's own panel as it was. See
  /// `docs/records/2026-12-25-changes-panel-design.md`.
  final Map<String, TabMemory> panels;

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
      mapEquals(other.panels, panels);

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
  );

  @override
  String toString() =>
      'FileTabs($files, shown: $shown, held: $held, sources: $sources, '
      'changes: $changes, places: $places, anchors: $anchors, '
      'panels: $panels)';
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
    // A tracker item's page (task 125).
    'tracker-page' => trackerPageOf(key) != null,
    // A project's page (task 41), by its folder.
    'project-page' => id.isNotEmpty,
    _ => false,
  };
}

/// The key the files open over the page of the project in [folder] go by,
/// as [isFileTabsKey] reads it: `project-page:<folder>` (task 41).
String projectPageKey(String folder) => 'project-page:$folder';

Map<String, List<String>> _explorerOpenFromJson(Object? value) {
  if (value is! Map) return const {};
  return Map.unmodifiable({
    for (final MapEntry(:key, :value) in value.entries)
      if (key is String && key.startsWith('/') && value is List)
        key: List<String>.unmodifiable(value.whereType<String>()),
  });
}

Map<String, Object?> _tabMemoryJson(TabMemory memory) => {
  'tab': memory.tab.name,
  'folded': memory.folded,
};

/// The stored memory of the right panel; null for a tab this build does not
/// know.
TabMemory? _tabMemoryFromJson(Object? value) {
  if (value is! Map) return null;
  final tab = enumFromWireName(value['tab'], PanelTab.values);
  return tab == null ? null : (tab: tab, folded: value['folded'] == true);
}

/// A tab of the tracker's archive or deferred tasks, as the builds before
/// task 82 opened them.
bool _goneTrackerTab(String path) =>
    path.startsWith('tracker-archive:') || path.startsWith('tracker-deferred:');

/// The stored tabs this build can read: a key of [isFileTabsKey]'s shape,
/// absolute paths of markdown files and pictures ([consoleLinkInTab]),
/// and tracker tasks ([trackerTabOf]) each said once, the shown one among
/// them, the tasks held ([FileTabs.held]), open among them and first or
/// closed (task 238); a row left with no file and nothing held is dropped.
Map<String, FileTabs> _fileTabsFromJson(Object? value) {
  final read = <String, FileTabs>{};
  if (value is! Map) return const {};
  for (final MapEntry(:key, value: stored) in value.entries) {
    if (key is! String || !isFileTabsKey(key) || stored is! Map) continue;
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
    if (files.isEmpty && held.isEmpty) continue;
    read[key] = FileTabs(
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
              path: ?_tabMemoryFromJson(memory),
      }),
    );
  }
  return Map.unmodifiable(read);
}

/// Whether [place] is a place in an html page's address, as its tab keeps
/// it ([FileTabs.anchors]): its parameters and its section, `?…#…`, either
/// alone, as `location.search + location.hash` gives them. A section alone
/// was all it kept before task 406, and is one still; a build before that
/// task reads one with parameters as none, and opens the page at its top.
bool isPagePlace(String place) =>
    place.length > 1 && (place.startsWith('?') || place.startsWith('#'));

/// The shape of a key of a type's field (task 425), the helper's.
final _fieldKey = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');
