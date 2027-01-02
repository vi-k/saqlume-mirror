import 'dart:async';
import 'dart:io' show Directory, File, Platform;
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm2/xterm.dart' show TerminalView;

import '../app/action_log.dart';
import '../app/app_controller.dart';
import '../app/app_dialog.dart';
import '../app/app_scope.dart' show AppScope, AppSelector;
import '../app/dashboard_section.dart';
import '../app/error_log.dart';
import '../app/formatting.dart';
import '../app/localized_app.dart';
import '../changes/changes_side.dart';
import '../console/bottom_memory.dart';
import '../console/busy_question.dart';
import '../console/codex_draft.dart';
import '../console/console_conductor.dart';
import '../console/console_font.dart';
import '../console/console_keys.dart';
import '../console/console_launch.dart';
import '../console/console_link.dart';
import '../console/console_metrics.dart';
import '../console/console_palette.dart';
import '../console/console_session.dart';
import '../console/conversation_prompt.dart'
    show
        carryLaunchPrompt,
        carryWokenSends,
        codexResumedOnTty,
        conversationPromptDrafts;
import '../console/held_sends.dart' show heldSends;
import '../console/other_copy.dart' show shellWord;
import '../console/picker_card.dart' show PickerCard;
import '../console/project_history.dart';
import '../console/prompt_pictures.dart';
import '../console/shell_terminal.dart';
import '../core/model/agent_session.dart';
import '../core/model/own_rules.dart';
import '../core/model/protocol_values.dart';
import '../core/model/settings.dart';
import '../core/model/shortcut.dart';
import '../core/model/sign_style.dart';
import '../core/model/snapshot.dart';
import '../core/model/window_values.dart';
import '../core/native/native_control.dart';
import '../core/platform/places.dart';
import '../core/platform/platform_keys.dart' show heldModifiers;
import '../l10n/app_localizations.dart';
import '../launch/launch_controller.dart';
import '../launch/launch_login.dart';
import '../launch/launching_row.dart';
import '../launch/limits_poller.dart';
import '../launch/new_session_dialog.dart';
import '../launch/new_session_flow.dart';
import '../launch/new_session_rules.dart';
import '../marks/mark_pictures.dart';
import '../panel/block_arrangement.dart';
import '../panel/block_carry.dart';
import '../panel/block_colour.dart';
import '../panel/block_menu.dart';
import '../panel/block_state.dart';
import '../panel/blocks/agent_marks.dart' show AgentMark, AgentSign;
import '../panel/blocks/agents_block.dart'
    show
        SessionHeldCards,
        isCalling,
        markLamp,
        markMoving,
        panelLabel,
        sessionMark,
        showsInCentre;
import '../panel/blocks/git_block.dart' show gitFolderOf, mainFilesBeside;
import '../panel/blocks/queues_block.dart' show commandsWaitingIn;
import '../panel/blocks/saqlume_git_note.dart';
import '../panel/blocks/session_sections.dart';
import '../panel/blocks/tracker_routine_block.dart'
    show routinesWaitingForOwner;
import '../panel/compact_block.dart' show panelSidePadding, quietedFurther;
import '../panel/compact_panel.dart';
import '../panel/panel_host.dart';
import '../project/git_presence.dart';
import '../project/git_watch.dart';
import '../project/review_states.dart';
import '../project/saqlume_folder.dart';
import '../project/watched_file.dart';
import '../shared/dialogs/show_session_dialog.dart';
import '../shared/open_menus.dart';
import '../shared/path_names.dart';
import '../shared/row_parts.dart' show BlockNote;
import '../shared/side_divider.dart';
import '../shared/window_measure.dart' show measuredTheme;
import '../tracker/tracker_book.dart';
import '../tracker/tracker_model.dart'
    show
        TrackerGitState,
        isChangesTab,
        isTrackerTab,
        trackerChangesTabOf,
        trackerTabOf;
import '../tracker/tracker_offers.dart'
    show TrackerImportRefused, trackerRefusalSaid;
import '../tracker/tracker_remove.dart';
import '../tracker/tracker_saving.dart';
import '../tracker/tracker_sessions.dart';
import '../tracker/tracker_task_view.dart';
import 'agent_versions.dart';
import 'centre.dart';
import 'code_editors.dart';
import 'consent_request.dart';
import 'console_width.dart';
import 'edit_menu.dart';
import 'file_drop.dart';
import 'file_tabs_bar.dart' show FileTabsBar;
import 'host_words.dart';
import 'lease_grant_teller.dart';
import 'linux_menu_bar.dart';
import 'linux_pages.dart';
import 'menu_model.dart';
import 'old_versions_strip.dart';
import 'own_panel.dart';
import 'panel_act.dart';
import 'panel_blocks_menu.dart';
import 'panel_tab.dart';
import 'quit_plaque.dart';
import 'rail_menu.dart';
import 'recent_stops.dart';
import 'routines_tab_offer.dart';
import 'run_session_teller.dart';
import 'session_decisions.dart';
import 'session_ender.dart';
import 'session_opening.dart';
import 'session_resumer.dart';
import 'shown_project.dart';
import 'sleeper_waker.dart';
import 'source_tab_offer.dart';
import 'status_bar.dart';
import 'stop_switcher.dart';
import 'tab_rail.dart';
import 'tracker_held_tabs.dart';
import 'tracker_tab_offer.dart';
import 'window_controller.dart';
import 'window_layout.dart';
import 'window_routine_sessions.dart';
import 'window_routine_terminals.dart';
import 'window_tracker_sessions.dart';

/// The app's one window: the agents and the blocks moved beside them on the
/// left, the other blocks on the right, and in the centre the page the owner
/// opened.
///
/// It owns what the floating panel and the dashboard each did for itself:
/// starting the controller, answering the host, remembering the theme. Two
/// sides of one controller must not start it twice, and must not tell the
/// host the theme twice.
class SaqlumeWindow extends StatefulWidget {
  const SaqlumeWindow({
    super.key,
    required this.controller,
    required this.window,
    required this.consoles,
    required this.links,
    required this.bottoms,
    required this.shownProject,
    required this.watchedFiles,
    required this.untrack,
    required this.launches,
    required this.chooseFolder,
    this.watchGit,
    this.watchRepository,
    this.native = const NativeControl(),
    this.builtAt,
    this.showBuildMoments = true,
    this.agentVersions,
    this.trackerSaving,
    this.limits,
    this.reviews,
  });

  final AppController controller;
  final WindowController window;

  /// The saving of the centre's project's tracker to its repository, on the
  /// status bar (task 88): told the project of the console the centre shows
  /// ([ShownProject.project]); none in the tests of the rest.
  final TrackerSaving? trackerSaving;

  /// Asks for the logins' limits, told here whether the window is in sight:
  /// none in the test host, which would start the owner's programs.
  final LimitsPoller? limits;

  /// The states of the merge and pull requests the tracker links to, told here
  /// whether the window is in sight, as [limits] are (task 645).
  final ReviewStates? reviews;

  /// The consoles of background jobs the centre shows: the window opens the
  /// one it showed last, and lets every one go at Cmd-Q.
  final ConsoleConductor consoles;
  final ConsoleLinks links;

  /// How each agent's bottom terminal was left, open and how high.
  final BottomMemory bottoms;

  /// The task files the consoles show, written at Cmd-Q.
  final ShownProject shownProject;
  final WatchedFiles watchedFiles;
  final SaqlumeFolderUntracker untrack;

  /// What a new session is launched with and remembered by, and how it
  /// asks for a folder.
  final LaunchController launches;
  final FolderChooser chooseFolder;

  /// Makes the window's own watch of the console's checkout, which the
  /// Source Control button counts the changes of; none, a real one.
  final GitWatch Function()? watchGit;

  /// Makes the window's word on whether the project is in a repository; none,
  /// a real one.
  final GitPresence Function()? watchRepository;
  final NativeControl native;

  /// When this build was made, for the About panel; null when nothing could
  /// say.
  final DateTime? builtAt;

  /// Whether the About panel is told when this build and its helper were
  /// made: a debug build's question, never a release's.
  final bool showBuildMoments;

  /// The unused old versions of Claude Code and Codex the Health tab
  /// offers to clear, and the bundle's script that clears them; none, no
  /// line.
  final AgentVersions? agentVersions;

  /// What Cmd-Q does with the keys: a field that sends its words as they
  /// leave it, the title of a tracker's item, sends them. Not a picker's card's:
  /// its draft keeps the field to give them back to after the restart,
  /// «курсор в консоли» (the owner, 2026-12-02).
  static void letTheKeysGoForQuit() {
    if (PickerCard.holdsKeys()) return;
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  State<SaqlumeWindow> createState() => _SaqlumeWindowState();
}

class _SaqlumeWindowState extends State<SaqlumeWindow> {
  /// The section every session stands in, which the Agents block tells and
  /// the line of state wears: see [SessionSections].
  final _sections = SessionSections();

  /// What the host tells the window: a section asked for by the menu bar,
  /// the «View» menu or a banner; a tab of the right panel to open or fold,
  /// by ⌃⌘H, ⌃⌘G, ⌃⌘T or ⌃⌘W of «View → Panels», told as `toggleTab`
  /// ([_toggleTab]); the terminal the owner is looking at, which the host
  /// watches and the window relays to the helper; a console to open or
  /// show, from a banner; a new session, from the «File» menu; and Cmd-Q,
  /// which waits for the consoles' viewers to be let go.
  static const _fromHost = MethodChannel('saqlume/window');

  late final WindowPanelHost _host = WindowPanelHost(
    widget.controller,
    widget.consoles,
    widget.native,
    _startNewSession,
    _openTerminal,
    const SystemLinkOpener(),
    () => widget.launches.shownLogins,
    _codeEditors,
    BookTrackerHolding(_tracker, rows: () => widget.controller.agentRows),
    _showLaunch,
    _rowLeaves,
    _ender.of,
    (folder) => widget.window.showFileTab(projectPageKey(folder), null),
    (project) => _showBefore(leaving: _centrePlace, project: project),
    _decisionsOf,
  );

  /// What the session of [row] waits for the owner's decision on, for its
  /// row and its card (task 643): from the lists the trackers' book has
  /// read, no feed asked for. A row with no key holds no tabs, and its
  /// Conversation lists no offers.
  List<SessionDecision> _decisionsOf(AgentSession row) {
    final rows = widget.controller.agentRows;
    final terminals = widget.consoles.shellTerminals;
    final key = rowTabsKey(row, rows, terminals);
    return sessionDecisions(
      row,
      key == null
          ? const []
          : sessionOffersOf(
              _tracker,
              key: key,
              held: widget.window.layout.fileTabs[key]?.held ?? const [],
              folder: absoluteFolder(row.cwd, home: widget.consoles.home),
              rows: rows,
              terminals: terminals,
            ),
    );
  }

  /// Follows the checkout of the console the centre shows, for the number on
  /// the Source Control button. The Git block keeps a watch of its own, for
  /// as long as it is built; this one runs while the window does.
  late final GitWatch _git = (widget.watchGit ?? GitWatch.new)();

  /// Whether the project or the folder its session works in is in a git
  /// repository: with none the Git tab holds no blocks (task 593).
  late final GitPresence _repository =
      (widget.watchRepository ?? GitPresence.new)()
        ..addListener(_repositoryMoved);

  /// Nothing outside git tells the watches of a repository made there; the
  /// blocks and the line with watches of their own hear it from
  /// [_repository] themselves.
  void _repositoryMoved() {
    _git.again();
    _followPlace();
  }

  /// The task trackers of the window's projects, which the
  /// panels' blocks show and the count of the tracker's tab is read from.
  late final TrackerBook _tracker = TrackerBook(
    widget.controller,
    drafts: widget.consoles.trackerDrafts,
    logins: () => widget.launches.shownLogins,
    chooseFile: (startingAt) =>
        widget.native.chooseCommandFile(startingAt: startingAt),
  );

  /// What starts and ends a periodic run's session for the helper (task
  /// 84), set on the controller while the window is up.
  late final WindowRoutineSessions _routineSessions = WindowRoutineSessions(
    launches: widget.launches,
    tracker: _tracker,
    rows: _rows,
    launch: launchUnasked,
    teller: RunSessionTeller(sessions: () => _tracker.sessions, wake: _wakeRun),
    resumer: SessionResumer(
      rows: () => widget.controller.agentRows,
      inputOf: _inputOf,
      wake: _wakeStopped,
      draftComes: _draftComes,
    ),
    terminals: _routineTerminals,
  );

  /// Where the commands of routines go in the terminals here (task 522).
  late final WindowRoutineTerminals _routineTerminals = WindowRoutineTerminals(
    consoles: widget.consoles,
    centre: () => (
      console: widget.controller.centreHoldsConsole
          ? widget.consoles.shown
          : null,
      codex: codexInCentre(widget.controller, widget.consoles),
    ),
    projectShown: () {
      final shown = widget.shownProject.project;
      if (shown == null) return null;
      // The tracker's project, as the block's.
      return _tracker.list(shown)?.project ?? projectOf(shown);
    },
    show: _showShell,
    folderExists: widget.launches.folderExists,
    language: () =>
        AppLocalizations.of(context)?.localeName.split('_').first == 'ru'
        ? 'ru'
        : 'en',
  );

  /// Whether the terminal run [run] of a routine goes in, or went, is before
  /// the owner now: in the active window's centre, under no tab. Its failure
  /// is seen there, and has no banner (task 522).
  bool _routineRunSeen(String project, String routine, String run) {
    // Resumed is the app at the front, on the Mac and on Linux alike.
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        !_windowInSight.value) {
      return false;
    }
    final here = widget.consoles.routineRuns.of((
      project: project,
      key: routine,
    ));
    final shell = here != null && here.run == run ? here.shell : null;
    if (shell == null) return false;
    final (:job, :bottom) = switch (widget.consoles.spotOf(shell)) {
      ConsoleBottomSpot(:final console)
          when widget.controller.centreHoldsConsole &&
              identical(widget.consoles.shown, console) =>
        (job: console.job, bottom: true),
      TerminalSpot(:final terminal, :final bottom)
          when widget.controller.centreTerminal == terminal.id =>
        (job: terminal.id, bottom: bottom),
      _ => (job: null, bottom: false),
    };
    if (job == null || (bottom && !widget.bottoms.of(job).open)) return false;
    final key = centreTabsKey(widget.controller, widget.consoles);
    return key == null || widget.window.layout.fileTabs[key]?.shown == null;
  }

  /// Claude Code's console on the job of [holder], brought up unseen if it
  /// is not there, and held ([RunSessionTeller]). Codex's terminal
  /// stays by itself.
  SleeperWake? _wakeRun(String holder) {
    final job = trackerHolderRows(
      holder,
      _rows(),
    ).where((row) => row.unloaded == null).firstOrNull?.jobId;
    return job == null ? null : _wakeJob(holder, job);
  }

  /// The console on [holder]'s [job], brought up unseen if it is not there,
  /// and held.
  SleeperWake? _wakeJob(String holder, String job) => wakeInConsoles(
    widget.consoles,
    TrackerOwed(holder: holder, serial: 0, jobId: job),
  ).wake;

  /// The session [holder] of the grey [row] brought back unseen, for a phone
  /// it queued for; nothing while its job is put under another login, which
  /// ends with its console brought up anyway.
  SleeperWake? _rouseSleeper(String holder, AgentSession row) {
    final unloaded = row.unloaded;
    final job = unloaded?.jobId;
    if (unloaded == null || job != null && _host.changesLogin(job)) return null;
    return wakeInConsoles(
      widget.consoles,
      TrackerOwed(
        holder: holder,
        serial: 0,
        jobId: job,
        threadId: unloaded.threadId,
        cwd: unloaded.cwd,
      ),
    ).wake;
  }

  /// The console of the session of [row] an error stopped (task 642),
  /// brought up unseen if it is not there. Not codex's in a terminal outside
  /// the window.
  SleeperWake? _wakeStopped(String holder, AgentSession row) {
    if (row.unloaded != null) return _rouseSleeper(holder, row);
    if (row.jobId case final job?) return _wakeJob(holder, job);
    if (!row.isThreadRow) return null;
    return wakeInConsoles(
      widget.consoles,
      TrackerOwed(
        holder: holder,
        serial: 0,
        threadId: row.threadId,
        cwd: row.cwd,
      ),
    ).wake;
  }

  /// The window's way into the session of [row].
  TrackerSessionInput? _inputOf(AgentSession row) => windowRowInput(
    row,
    widget.controller,
    widget.consoles,
    _host,
    widget.native,
  );

  /// The file tabs under a tracker folder the helper renamed, moved after it.
  late final TrackerTabsFollower _trackerTabs;

  /// Each session's current tasks pinned beside its console.
  late final TrackerHeldTabs _heldTabs;

  /// Tells a session whose turn is over that the phone it queued for is
  /// its now, till it is told or takes it.
  late final LeaseGrantTeller _grants = LeaseGrantTeller(
    sessions: () => _tracker.sessions,
    wake: _wakeJob,
    rouse: _rouseSleeper,
    take: widget.controller.grantNoticeTake,
    done: widget.controller.grantNoticeDone,
    giveBack: widget.controller.grantNoticeReturn,
  );

  /// Wakes the sleeping holders of tracker items, unseen, for the notes
  /// they are owed (task 277).
  late final SleeperWaker _sleepers = SleeperWaker(
    sessions: () => _tracker.sessions,
    rouse: (owed) => wakeInConsoles(widget.consoles, owed),
    take: widget.controller.trackerNotesTake,
    done: widget.controller.trackerNotesDone,
    giveBack: widget.controller.trackerNotesReturn,
  );

  /// Which sessions have finished, and the owner is asked whether to end them
  /// (tasks 530 and 583).
  late final SessionEnder _ender = SessionEnder(
    rows: () => widget.controller.agentRows,
    inputOf: _inputOf,
    holds: (row) => _host.trackerHolding?.heldBy(row).isNotEmpty ?? false,
    tellKept: (row) async {
      final session = row.vendor == AgentVendor.codex
          ? row.threadId ?? row.knownConversationId
          : row.knownConversationId;
      if (session != null) {
        await widget.controller.keepSession(row.vendor, session);
      }
    },
  )..addListener(widget.controller.readRowsAnew);

  /// The projects whose tracker the window has started keeping current, by
  /// [TrackerBook.watch], once each.
  final _trackersWatched = <String>{};

  /// The projects shown while they had no `.saqlume`.
  final _seenHomeless = <String>{};

  /// Keeps the tracker of the project shown current. After the frame if one
  /// is being built, as [_followPlace] does.
  void _watchTracker() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _watchTracker();
      });
      return;
    }
    final project = widget.shownProject.project;
    if (project == null) return;
    if (!_tracker.hasHome(project)) {
      _seenHomeless.add(project);
      return;
    }
    // Its saving followed a folder that was not there, and heard nothing.
    if (_seenHomeless.remove(project)) {
      unawaited(widget.trackerSaving?.refresh(project));
    }
    if (_trackersWatched.add(project)) unawaited(_tracker.watch(project));
  }

  /// Control-Tab's order of what the centre has shown: see [RecentStops].
  final _recent = RecentStops();

  /// Control-Tab where the keys are, and in a console, which asks for it by
  /// [TurnCentreIntent] rather than sending the key to its program.
  late final _turn = CallbackAction<TurnCentreIntent>(
    onInvoke: (intent) {
      _turnCentre(back: intent.back);
      return null;
    },
  );

  /// The code editors of the Mac, asked for once the window is up and again
  /// at each press; the one remembered is the layout's.
  late final _codeEditors = CodeEditors.native(widget.window, widget.native)
    ..refresh()
    ..addListener(_tellFolderMenu);

  /// A Cmd-click on a text file in a console opens it with [_codeEditors].
  late final _consoleEditor = CodeEditorForConsole(
    _codeEditors,
    isText: widget.native.isTextFile,
    context: () => mounted ? context : null,
  );

  /// «+» on a side and the «File» menu both start here: one flow, so a
  /// second press while the picker is open finds it taken.
  late final _flow = NewSessionFlow(
    launches: widget.launches,
    chooseFolder: widget.chooseFolder,
    ask: (ask) => showNewSessionDialog(context, ask),
    rows: _rows,
    launch: _launch,
    sessionBase: _tracker.sessionBaseOf,
  );

  /// The owner's sections launches go into: by the request of a launch with
  /// no job yet, the same one «Ещё раз» launches again, then by the job it
  /// found, until the helper shows its row.
  final _launchSections = Map<LaunchRequest, String>.identity();
  final _jobSections = <String, String>{};

  /// The sections asked for a job's row and not yet in the settings: the
  /// row stands there meanwhile. Gone once the settings place it, or once
  /// the helper refused.
  final _sentSections = <String, String>{};

  /// The jobs of the window's launches made Saqlume's, or being made so: a
  /// refused mark leaves, and the next report asks again.
  final _markedOwn = <String>{};

  /// The jobs whose mark the helper refused at least once: the banner said
  /// so, and the tries after it go to the journal only.
  final _markRefused = <String>{};

  /// For each console on a job: the job it shows and the snapshot it first
  /// showed it under. A snapshot from before is no word on the job: the
  /// question that made it Saqlume's opens the console before the helper's
  /// next look.
  final _shownUnder = <ConsoleSession, (String, Snapshot?)>{};

  /// The jobs whose console the window is closing.
  final _closingForeign = <String>{};

  /// The id each launch's row goes by, for the life of its console.
  final _launchIds = Expando<String>();
  var _launchCount = 0;

  /// The launches whose job's row a snapshot has shown: the helper's from
  /// then on.
  final _seenLaunches = Expando<bool>();

  /// Whether the window is in the owner's sight, as the host says: asked
  /// once at start, told on every change after. In sight until it says
  /// otherwise. The limits are asked for only while it is ([LimitsPoller]).
  final _windowInSight = ValueNotifier<bool>(true);

  /// What the recent folders were last made of: the launches remembered and
  /// the rows' folders and starts. The disk is asked about them on a change
  /// only, not at every snapshot.
  List<Object?>? _recentFrom;

  /// The recent folders as the host was last told them; null when the host
  /// did not take them. None until there are some.
  List<({String path, String title})>? _toldRecent = const [];

  /// What the host has been told, so it is told again only on a change: the
  /// controller notifies on every snapshot, five seconds apart.
  AppTheme? _toldTheme;
  String? _toldTitle;
  Size? _toldMinimum;

  /// What «View → Terminal» was last said to be; null before the first word
  /// and after a host that did not take it.
  bool? _toldTerminalMenu;

  /// «File → Open in Code Editor» and «Show in Finder» as the host was last
  /// told them; null when it did not take them.
  ({bool editor, bool finder})? _toldFolderMenu;

  /// «Tools → Delete the Tracker of …» as the host was last told it: its
  /// title, or none for unavailable. Unset till told, and when it did not
  /// take it.
  ({String? title})? _toldTrackerMenu;

  /// What «View → Animation» was last said to be, the same way.
  Map<WindowAction, Shortcut?>? _toldKeys;
  bool? _toldSignMotion;

  /// What «View → Signs» was last said to be, the same way.
  SignStyle? _toldSignStyle;

  /// Whether «View → Panels → Changes» was told to be available last.
  bool? _toldChangesMenu;

  /// What [_tellPanelsMenu] said last.
  List<MenuPanel>? _toldPanelsMenu;

  /// The About panel's lines as the host was last told them; null when the
  /// host did not take them, so the next change tells them again. None
  /// until there is something to say.
  List<String>? _toldAbout = const [];

  /// The mirror as the host was last told it; null when the host did not
  /// take it, so the next change tells it whole.
  List<String>? _toldTtys = const [];
  String? _toldShown;
  var _toldWindowTerminals = 0;

  /// Linux: whether the window has the keys, as the runner says it.
  var _focused = false;
  List<String> _toldWindowTtys = const [];

  /// The snapshot the consoles were last told of: the controller notifies
  /// for much else.
  Snapshot? _followed;

  /// The rows of unloaded conversations [_followed] listed, and the rows of
  /// codex threads holding their sends until their windows' rows come: the
  /// sends held for one go on in the row of the process that wakes it (task
  /// 408).
  List<AgentSession> _unloadedRows = const [];

  /// The consent plaque as the host was last told it, for its panel in a
  /// corner of the screen. None until there is one: the host has nothing to
  /// take down at launch.
  ConsentPanelText? _toldPlaque;

  /// False when the host did not take the last plaque, so the next look
  /// tells it again whatever it is.
  var _plaqueTold = true;

  /// True while [initState] runs: what [_followConsoles] hears meanwhile
  /// waits for the end of the first frame, whether the window is built in a
  /// frame, as in the cases, or before any, as at a real start.
  var _starting = true;

  @override
  void initState() {
    super.initState();
    actionLog.scene = _scene;
    // The window's terminals as it left them: rows now, shells when shown.
    // Before anything is heard: the console of the centre opening tells the
    // layout what terminals there are, and there were none yet.
    widget.consoles.restoreTerminals(widget.window.layout.terminals);
    // The tab of a new tracker item comes back with the draft the quit
    // wrote (task 336); one that waits for none goes, as it went before.
    widget.window.keepNewItemTabs((path) => _tracker.newDraft(path) != null);
    // A routine the helper moved apart takes its tabs to its key (task 426).
    _tracker.onRoutinesMoved = widget.window.renameTrackerTabs;
    conversationPromptDrafts.disk = widget.consoles.promptDrafts;
    widget.links.editor = _consoleEditor;
    _trackerTabs = TrackerTabsFollower(
      book: _tracker,
      window: widget.window,
      onFilesMoved: conversationPromptDrafts.moveMarked,
    );
    // Before anyone looks for a row on a console's terminal, the tabs too.
    widget.consoles.addListener(_reportTtyLeaders);
    _heldTabs = TrackerHeldTabs(
      book: _tracker,
      window: widget.window,
      controller: widget.controller,
      consoles: widget.consoles,
      // The centre follows the item it shows to its place (task 125): on
      // its tab, as its link `#N` shows it. Not as a press does
      // ([ConsoleLinks.pressItem]): the centre would go to the session's
      // Conversation, and the owner reading the item would lose it (task
      // 238, requirement 10).
      place: (project, number) =>
          widget.links.followItem?.call(project, number),
    );
    // ▶ of the tracker's rows, and the owner's words typed to its sessions.
    _tracker.sessions = windowTrackerSessions(
      widget.controller,
      widget.consoles,
      _host,
      widget.native,
      openRow: _openSessionRow,
      showConversation: _showConversationOf,
    );
    widget.controller.addListener(_followController);
    _paintTerminals();
    widget.window.addListener(_followWindow);
    widget.consoles.addListener(_followConsoles);
    widget.shownProject.addListener(_followPlace);
    widget.shownProject.addListener(_followCheckout);
    _followCheckout();
    widget.shownProject.addListener(_watchTracker);
    widget.shownProject.addListener(_tellTrackerMenu);
    widget.shownProject.addListener(_showSaving);
    _showSaving();
    _tracker
      ..addListener(_tellTrackerMenu)
      // A tracker made or removed: its tab holds blocks, or none.
      ..addListener(_followPlace)
      // A session made the first routine of the project shown.
      ..addListener(_watchTracker)
      ..addListener(_announceStageStops)
      ..addListener(_keepStops)
      ..addListener(_ender.follow);
    _watchTracker();
    widget.launches.addListener(_tellRecentFolders);
    widget.controller.runs?.addListener(_tellConsentPlaque);
    widget.controller.beforeLocalDataGoes(
      _letGoBeforeDataGoes,
      // The Trash did not take the data after the window let go: the quit
      // keeps the drafts again, the folder being where it was (task 431).
      kept: () {
        _dataGoes = false;
        widget.controller.outside?.resume();
      },
    );
    widget.controller
      ..answerQuitQuestion = (() => _quitAsking.answer(true))
      ..unsentTexts = _unsentTexts;
    widget.controller.captures?.addListener(_tellConsentPlaque);
    widget.controller.privacyPrompts?.addListener(_tellConsentPlaque);
    widget.controller
      ..routineCalls = _routineSessions
      ..routineRunSeen = _routineRunSeen;
    _windowInSight.addListener(_tellInSight);
    _fromHost.setMethodCallHandler(_answerTheHost);
    // After the handler, so a change told meanwhile is heard: the answer is
    // as new as any word the host sent before it.
    unawaited(
      widget.native.windowInSight().then((shown) {
        if (mounted) _windowInSight.value = shown;
      }, onError: (Object _) {}),
    );
    if (NativeControl.linux != null) {
      unawaited(
        widget.native.windowFocused().then((focused) {
          if (!mounted) return;
          _focused = focused;
          _tellTerminals();
        }, onError: (Object _) {}),
      );
    }
    HardwareKeyboard.instance.addHandler(_watchKeys);
    FocusManager.instance.addEarlyKeyEventHandler(_keysFirst);
    // The console the centre showed when the window was last closed, before
    // the first frame: `main` handed it in only when its job is still there.
    if (widget.controller.centreJob case final job?) widget.consoles.open(job);
    // The terminal in the centre comes back there, over the page under it.
    if (widget.window.layout.centreTerminal case final id?
        when widget.controller.centreJob == null) {
      widget.controller.showTerminal(id);
    }
    // The codex conversation the centre showed comes back by `codex resume`
    // in a terminal opened for it.
    if (widget.window.layout.centreThread case (:final folder, :final thread)
        when widget.controller.centreJob == null) {
      _host.resumeThread(folder, thread);
    }
    unawaited(widget.controller.start());
    _followController();
    _followWindow();
    _followConsoles();
    _starting = false;
  }

  /// Tells the tracker's saving the project of the console the centre
  /// shows, whose item the status bar shows.
  void _tellInSight() {
    _tellOutside();
    widget.limits?.visible = _windowInSight.value;
    widget.reviews?.inSight = _windowInSight.value;
    NativeControl.linux?.consentBanner.inSight = _windowInSight.value;
  }

  /// The queues of other programs are asked about only while the owner can see
  /// where their block stands (task 604).
  void _tellOutside() => widget.controller.outside?.watch(
    place: widget.window.layout.placeShown(CompactBlockKind.outsideQueues),
    window: _windowInSight.value,
  );

  void _showSaving() => widget.trackerSaving?.show(widget.shownProject.project);

  @override
  void dispose() {
    // Not a newer window's.
    if (actionLog.scene == _scene) actionLog.scene = null;
    _sections.dispose();
    _sleepers.close();
    _grants.close();
    _codexWatch?.cancel();
    for (final drawing in _draftsDrawing.values) {
      drawing.cancel();
    }
    _fromHost.setMethodCallHandler(null);
    HardwareKeyboard.instance.removeHandler(_watchKeys);
    FocusManager.instance.removeEarlyKeyEventHandler(_keysFirst);
    _switcherDue?.cancel();
    widget.controller.removeListener(_followController);
    widget.window.removeListener(_followWindow);
    widget.consoles
      ..removeListener(_reportTtyLeaders)
      ..removeListener(_followConsoles);
    widget.shownProject.removeListener(_followPlace);
    widget.shownProject.removeListener(_followCheckout);
    widget.shownProject.removeListener(_watchTracker);
    widget.shownProject.removeListener(_tellTrackerMenu);
    widget.shownProject.removeListener(_showSaving);
    _tracker
      ..removeListener(_tellTrackerMenu)
      ..removeListener(_followPlace)
      ..removeListener(_watchTracker)
      ..removeListener(_announceStageStops)
      ..removeListener(_keepStops)
      ..removeListener(_ender.follow);
    _ender.dispose();
    _trackerTabs.dispose();
    _heldTabs.dispose();
    _tracker.dispose();
    _git.dispose();
    _repository.dispose();
    widget.launches.removeListener(_tellRecentFolders);
    if (identical(widget.links.editor, _consoleEditor)) {
      widget.links.editor = null;
    }
    _codeEditors.dispose();
    _windowInSight.dispose();
    _quitPlacesWatch?.cancel();
    // A window gone answers its question: the quit is not left waiting.
    _quitAsking
      ..answer(false)
      ..dispose();
    widget.controller.runs?.removeListener(_tellConsentPlaque);
    widget.controller.captures?.removeListener(_tellConsentPlaque);
    widget.controller.privacyPrompts?.removeListener(_tellConsentPlaque);
    if (identical(widget.controller.routineCalls, _routineSessions)) {
      widget.controller
        ..routineCalls = null
        ..routineRunSeen = null;
    }
    super.dispose();
  }

  /// The colour of the Agents block's section of terminals, as the
  /// settings hold it, told to what wears it: see
  /// [SessionSections.terminals].
  void _paintTerminals() => _sections.paintTerminals(
    terminalsPaint(widget.controller.settings.sectionColours),
  );

  void _followController() {
    // The session's folder may have moved with the helper's answer.
    _followCheckout();
    // A page can notify while it is being built, and the layout must not be
    // changed under a build that is running: the change waits for the frame
    // to end, as the language does in `LocalizedApp`.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _followController();
      });
      return;
    }
    final controller = widget.controller;
    _reportTtyLeaders();
    _paintTerminals();
    _ender.follow();
    // Once the centre has settled: a press shows the place, then its tab
    // (the review of task 293).
    _noteSoon();
    _keepStops();
    // A page in the centre: the console it showed goes out of sight, and one
    // whose viewer has left goes for good. A launch lives on to its job.
    if (!controller.centreHoldsConsole && widget.consoles.shown != null) {
      widget.consoles.hide();
    }
    // The helper alone reads what a viewer shows; each new snapshot is
    // passed on, and no snapshot keeps what the consoles knew.
    final snapshot = controller.snapshot;
    if (snapshot != null && !identical(snapshot, _followed)) {
      _followed = snapshot;
      final again = carryWokenSends(_unloadedRows, snapshot.agentRows);
      _unloadedRows = [
        for (final row in snapshot.agentRows)
          if (row.unloaded != null) row,
        ...again,
      ];
      widget.consoles
        ..follow(snapshot.agentRows)
        ..followRoutines(snapshot.routineTasks);
      unawaited(_grants.follow(snapshot.deviceLeases, snapshot.agentRows));
      _sleepers.follow(snapshot.trackerOwed);
      _placeLaunched();
      _watchCodex();
      _tellCodexIn();
    }
    _keepFileTabs();
    _reportLaunches();
    _tellRecentFolders();
    _reportCentre();
    _tellTerminals();
    _tellTerminalMenu();
    _tellFolderMenu();
    _reportShellTerminals();
    final job = controller.centreJob;
    widget.window.showCentre(
      controller.section,
      job: job == null ? null : controller.centreConsole.job ?? job,
      terminal: controller.centreTerminal,
      project: controller.centreProject,
    );
    _retitle();
    _tellAbout();
    _tellConsentPlaque();
    _followPlace();
    if (controller.snapshot == null) return;
    // The panel's old arrangement, the first time the window is opened: the
    // controller of the layout knows whether it has already been arranged.
    widget.window.seedFrom(controller.settings);
    widget.window.seeQueues(controller.projectQueues);
    _rememberTheme(controller.settings.theme);
  }

  /// Whose the window's terminals are, before a row is looked for on any.
  /// Not under a build that is running: [_followConsoles] waits for its end.
  void _reportTtyLeaders() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      return;
    }
    widget.controller.reportTtyLeaders(widget.consoles.ttyLeaders);
  }

  void _followConsoles() {
    _ender.follow();
    if (_starting ||
        SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted) _followConsoles();
        })
        ..ensureVisualUpdate();
      return;
    }
    _reportTtyLeaders();
    // The job a launch found: the centre holds its console from now on, and
    // the layout remembers it.
    if (widget.controller.centreLaunches) {
      if (widget.consoles.shown?.job case final job?) {
        widget.controller.showConsole(job);
      }
    }
    // The console in the centre closed, its viewer gone to Claude Code's
    // list or ended: the centre shows what it showed before, as for codex.
    // On a tracker's tab of a row that has left, the centre goes with the
    // tab to its place (task 234): the viewer of a job «Удалить» deletes
    // may end before Claude Code says it did. One «Удалить» is deleting
    // leaves the page of its project with nothing before it, as the answer
    // would (task 637).
    if (widget.consoles.takeShownLeft() &&
        widget.controller.centreHoldsConsole) {
      final job = widget.controller.centreJob;
      final key = job == null ? null : 'job:$job';
      if (key == null ||
          !rowsAway(widget.controller, widget.consoles, widget.window.layout)(
            key,
          ) ||
          !_rowLeaves(key)) {
        final removing = [
          widget.controller.centreConsole.job,
          job,
        ].nonNulls.map(_host.removingIn).nonNulls.firstOrNull;
        _showBefore(
          leaving: job == null ? null : ConsoleStop(job),
          project: removing,
        );
      }
    }
    _letCodexGo();
    _watchCodex();
    _tellCodexIn();
    // The terminal in the centre closed, by its «×» or its shell's `exit`:
    // the centre goes back to what it showed before it, and by the stack
    // when that was a session deleted since (the review of task 637).
    if (widget.controller.centreTerminal case final id?
        when widget.consoles.terminal(id) == null) {
      final over = widget.controller.terminalOver;
      if (over != null && _host.hasRemoved(over)) {
        _showBefore(leaving: TerminalStop(id));
      } else if (widget.controller.terminalClosed(id) case final job?) {
        widget.consoles.open(job);
      }
    }
    _reportShellTerminals();
    _placeLaunched();
    _reportLaunches();
    _reportCentre();
    _tellTerminals();
    _tellTerminalMenu();
    _tellFolderMenu();
    _retitle();
    _followPlace();
    _keepStops();
  }

  /// Points the window's watch at the checkout of the console's session,
  /// where the Git block looks: [gitFolderOf]. [GitWatch.follow] reads files
  /// and tells no one, so it is safe while a frame is built.
  void _followCheckout() => _git.follow(_sessionFolder());

  /// Where the console's session works now.
  String? _sessionFolder() => gitFolderOf(
    widget.shownProject,
    widget.controller.agentRows,
    Platform.environment['HOME'] ?? '',
  );

  /// What the buttons of the column count: the changes of the console's
  /// checkout, the open tasks of its project, its routines that wait for the
  /// owner and the commands that wait in its queues.
  Widget _rail(Widget Function(Map<PanelTab, int> counts) build) =>
      ListenableBuilder(
        listenable: Listenable.merge([_git, _tracker, widget.shownProject]),
        builder: (context, _) {
          final project = widget.shownProject.project;
          return AppScope.over(
            widget.controller,
            builder: (context) => AppSelector(
              select: (controller) => (
                routines: routinesWaitingForOwner(
                  _tracker,
                  controller.routineTasks,
                  project,
                ),
                queues: commandsWaitingIn(
                  controller.projectQueues,
                  widget.shownProject.queueProject,
                ),
              ),
              builder: (context, waiting) => build({
                PanelTab.source: _git.facts.status?.length ?? 0,
                PanelTab.tracker: project != null && _tracker.hasFolder(project)
                    ? _tracker.list(project)?.openCount() ?? 0
                    : 0,
                PanelTab.routines: waiting.routines,
                PanelTab.queues: waiting.queues,
              }),
            ),
          );
        },
      );

  /// Each place of the centre keeps the right panel's tab and fold apart:
  /// the project of the console shown, or a centre with none. The layout is
  /// told where the centre is; the project comes from the [ShownProject], which
  /// the console tells after its frame. The owner's word of 2026-11-06,
  /// «вкладку теперь надо будет хранить отдельно для каждого проекта […]».
  void _followPlace() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _followPlace();
      });
      return;
    }
    final project = widget.shownProject.project;
    final place = project ?? noProjectPlace;
    _repository.follow({?project, ?_sessionFolder()});
    widget.window.showPlace(
      place,
      blocks: _blocksPlaceOf(place),
      missing: {
        if (project == null || !_tracker.hasFolder(place)) ...[
          TabNeed.tracker,
          if (project == null || !_tracker.hasRoutines(place)) TabNeed.routines,
        ],
        if (!_repository.found) TabNeed.repository,
      },
      changes: _shownChanges(),
    );
  }

  /// The project whose blocks stand in the panels at [place]
  /// ([WindowLayout.blocksPlace]): a console names its project's main
  /// checkout, a project's page the folder it was opened on, which may be a
  /// worktree or a folder inside one. The disk is asked once for a folder.
  String _blocksPlaceOf(String place) {
    if (!place.startsWith('/')) return place;
    if (_blocksPlace case (final of, final blocks) when of == place) {
      return blocks;
    }
    final blocks = projectOf(place);
    _blocksPlace = (place, blocks);
    return blocks;
  }

  (String, String)? _blocksPlace;

  /// The tab of changes the centre shows, for the right panel to list them
  /// (task 483); null while it shows anything else.
  ({String row, String path})? _shownChanges() {
    final row = centreFilesKey(widget.controller, widget.consoles);
    final path = widget.window.layout.fileTabs[row]?.shown;
    return row == null || path == null || !isChangesTab(path)
        ? null
        : (row: row, path: path);
  }

  /// What the centre shows, as Control-Tab counts it: a console, a
  /// terminal, a project's page or a section's page (task 166), on the tab
  /// of it shown (task 293). A launch is no stop.
  CentreStop? get _centreStop {
    final place = _centrePlace;
    // The key by the place the controller names, not by the console the
    // conductor shows: on the way from one console to another the
    // controller names the new one first, and the tab of the old one went
    // to the new (the review of task 293).
    return place?.withTab(_tabShown(place));
  }

  /// The place the centre shows, on its own tab; none over a launch.
  CentreStop? get _centrePlace {
    final controller = widget.controller;
    if (controller.centreTerminal case final id?) return TerminalStop(id);
    if (controller.centreJob case final job?) return ConsoleStop(job);
    if (controller.centreLaunches) return null;
    if (controller.centreProject case final folder?) {
      return ProjectStop(folder);
    }
    return SectionStop(controller.section);
  }

  /// The tab shown over [place], as [CentreStop.tab] names it: the file or
  /// the item shown, the Conversation over the whole console
  /// ([HistoryDrawerPlace.full]), or the place's own.
  String? _tabShown(CentreStop place) {
    final layout = widget.window.layout;
    final key = _tabsKeyOf(place);
    if (layout.fileTabs[key]?.shown case final path?) return path;
    if (place case ProjectStop(:final folder)) {
      return projectTabShown(layout, _tracker, _wholeOf(folder)).stop;
    }
    return _talks(place) && widget.window.historyDrawerOf(key).full
        ? conversationTab
        : null;
  }

  /// The folder of a project's page, absolute, as the layout keeps the page
  /// by and the tracker's book knows the project.
  String? _wholeOf(String folder) =>
      absoluteFolder(folder, home: widget.launches.home);

  /// Whether the page of the project in [folder] has tabs of its own: its
  /// tracker's (task 532).
  bool _hasProjectTabs(String folder) => switch (_wholeOf(folder)) {
    final whole? => _tracker.hasFolder(whole),
    null => false,
  };

  /// Whether [place] has a Conversation's tab, as its bar draws one: while
  /// the helper lists the session of a conversation's console, or codex in
  /// a terminal (the review of task 293).
  bool _talks(CentreStop place) => _rowIn(place) != null;

  /// The session [place] shows, as the helper lists it; none on a page.
  AgentSession? _rowIn(CentreStop place) {
    final rows = widget.controller.agentRows;
    return switch (place) {
      ConsoleStop(:final job) => switch (widget.consoles.consoles
          .where((console) => console.job == job)
          .firstOrNull) {
        final console? => consoleRow(console, rows),
        null => null,
      },
      TerminalStop(:final id) => switch (widget.consoles.terminal(id)) {
        final terminal? => codexRowOn(terminal, rows),
        null => null,
      },
      _ => null,
    };
  }

  /// What the centre shows, for the journal of the owner's actions
  /// ([ActionLog.scene]): what was open as they pressed. Through a round of
  /// Control-Tab it is what the round began from.
  ActScene? _scene() => _switchFrom ?? _sceneNow();

  ActScene _sceneNow() {
    final place = _centrePlace;
    if (place == null) return const ActScene(centre: ActOf.launch);
    final path = widget.window.layout.fileTabs[_tabsKeyOf(place)]?.shown;
    final centre = switch (place) {
      ConsoleStop() => ActOf.console,
      TerminalStop() => ActOf.terminal,
      ProjectStop() => ActOf.project,
      SectionStop(:final section) => section as Enum,
    };
    final opened = path == null ? null : trackerTabOf(path);
    return ActScene(
      centre: centre,
      row:
          _rowIn(place)?.id ??
          // Not seen by the helper yet, by what the window knows it.
          switch (place) {
            ConsoleStop(:final job) => job,
            TerminalStop(:final id) => id,
            _ => null,
          },
      item:
          opened?.ref.number ??
          (path == null ? null : trackerChangesTabOf(path)?.number),
      tab: path == null
          ? _ownTabAct(_tabShown(place))
          : opened != null
          ? ActOf.item
          : isChangesTab(path)
          ? ActOf.changes
          : isTrackerTab(path)
          ? ActOf.newItem
          : ActOf.file,
      file: path != null && !isTrackerTab(path) ? path : null,
    );
  }

  /// What the tab [stop] is for the journal, when it is one of its place's
  /// own ([CentreStop.tab]): the Conversation, or a project's page's.
  static ActOf? _ownTabAct(String? stop) => switch (stop) {
    null => null,
    conversationTab => ActOf.conversation,
    _ => switch (ProjectPageTab.ofStop(stop)) {
      ProjectPageTab.working => ActOf.working,
      ProjectPageTab.analytics => ActOf.analytics,
      ProjectPageTab.project || null => null,
    },
  };

  /// [_sceneNow] as the round of Control-Tab in hand began; none with no
  /// round.
  ActScene? _switchFrom;

  /// One line of the journal for a whole round of Control-Tab, once it has
  /// ended on another page: where to, and in its scene where from. None for a
  /// round that came back to where it began.
  void _tellSwitch(CentreStop? before) {
    final to = _centreStop;
    if (_switchFrom != null && to != null && to != before) {
      final path = to.tab;
      final row = _rowIn(to);
      act(
        Act(
          OwnerAction.centreSwitch,
          by: ActBy.key,
          what: switch (to) {
            ConsoleStop() => ActOf.console,
            TerminalStop() => ActOf.terminal,
            ProjectStop() => ActOf.project,
            SectionStop(:final section) => section,
          },
          to: path == null
              ? null
              : _ownTabAct(path) ??
                    (isChangesTab(path)
                        ? ActOf.changes
                        : isTrackerTab(path)
                        ? ActOf.item
                        : ActOf.file),
          session: row,
          row: switch (to) {
            ConsoleStop(:final job) => job,
            TerminalStop(:final id) => id,
            _ => null,
          },
          item: path == null
              ? null
              : trackerTabOf(path)?.ref.number ??
                    trackerChangesTabOf(path)?.number,
        ),
      );
    }
    _switchFrom = null;
    _switchBefore = null;
  }

  /// The stop the round of Control-Tab in hand began from.
  CentreStop? _switchBefore;

  /// The key the tabs of [place] go by, as [centreFilesKey] has it while the
  /// centre shows it: a terminal with codex in it by its conversation.
  String _tabsKeyOf(CentreStop place) => switch (place) {
    ConsoleStop(:final job) => 'job:$job',
    TerminalStop(:final id) => switch (widget.consoles.terminal(id)) {
      final terminal? => switch (codexThreadOn(
        terminal,
        widget.controller.agentRows,
      )) {
        final thread? => 'thread:$thread',
        null => 'terminal:$id',
      },
      null => 'terminal:$id',
    },
    ProjectStop(:final folder) => projectPageKey(folder),
    SectionStop(:final section) => pageFilesKey(section),
  };

  /// The stops of [place], one on each of its tabs in the bar's order: its
  /// own, the Conversation where it has one, those of a project's page, the
  /// items' and the files'
  /// ([FileTabsBar.orderOf]). «Ctrl-Tab должен включать в себя все
  /// открываемые вкладки» (the owner, task 293).
  List<CentreStop> _tabsOf(CentreStop place) {
    final key = _tabsKeyOf(place);
    final tabs = widget.window.layout.fileTabs[key];
    return [
      place,
      if (_talks(place)) place.withTab(conversationTab),
      if (place case ProjectStop(:final folder) when _hasProjectTabs(folder))
        for (final tab in ProjectPageTab.values)
          if (tab.stop case final stop?) place.withTab(stop),
      if (tabs != null)
        for (final path in FileTabsBar.orderOf(tabs, _tracker))
          place.withTab(path),
    ];
  }

  /// The stop last told to [_recent] as shown.
  CentreStop? _noted;

  /// The pages the centre has shown in this run, each on its own tab,
  /// while they are still there: what makes a page a place Control-Tab
  /// goes to, with all its tabs, whichever of them was shown (task 293).
  final _pagesShown = <CentreStop>{};

  /// A tab shown is a stop shown (task 293), once the centre has settled:
  /// a place shown comes before its tab, which a press sets after it; and
  /// a tab closed shows its neighbour, or the Conversation, in a second
  /// change, and the tab between them was never seen (the review of task
  /// 293). A tab set on another place, as [_showStop] sets one before it
  /// shows the place, is none.
  void _noteSoon() {
    if (_noteDue) return;
    _noteDue = true;
    scheduleMicrotask(() {
      _noteDue = false;
      if (mounted && _centreStop != _noted) _noteShown();
    });
  }

  /// Whether [_noteSoon] waits.
  var _noteDue = false;

  /// The centre's stop is the latest, and a page it shows is open.
  void _noteShown() {
    final stop = _centreStop;
    _noted = stop;
    _recent.shown(stop);
    if (stop case final page?
        when page is! ConsoleStop && page is! TerminalStop) {
      _pagesShown.add(page.place);
    }
  }

  /// What Control-Tab goes through: the conversations the window has a
  /// console on and its terminals, codex's among them, in the order they
  /// were opened, then the pages the centre has shown that are still there
  /// (task 166), each place on every tab it has open ([_tabsOf], task 293).
  /// A page is open once shown.
  ///
  /// A session the owner does not watch is passed by, its console or the
  /// terminal it runs in: his word of 2026-10-27, «Ctrl-Tab пусть
  /// не переключает на неотслеживаемую сессию». A terminal opened for a
  /// codex conversation is asked by the conversation too: until the helper
  /// sees codex in it and hands the silence on, the silence stands on the
  /// conversation's own row, which has no terminal.
  List<CentreStop> get _openStops => _stops(watchedOnly: true);

  /// What the window still has, whether the owner watches it or not: what
  /// [_keepStops] keeps the stack to. A session he stops watching for a
  /// while is passed by and keeps its place; only what closes loses it
  /// (the second review of task 166).
  List<CentreStop> get _standingStops => _stops(watchedOnly: false);

  List<CentreStop> _stops({required bool watchedOnly}) {
    final snapshot = widget.controller.snapshot;
    final muted = watchedOnly
        ? widget.controller.settings.mutedSessions.toSet()
        : const <String>{};
    final unwatched = [
      for (final row in snapshot?.agentRows ?? const <AgentSession>[])
        if (muted.contains(row.id)) row,
    ];
    bool watched(ShellTerminal terminal) => !unwatched.any(
      (row) =>
          (row.tty != null && row.tty == terminal.shell.tty) ||
          (row.threadId != null && row.threadId == terminal.resumed),
    );
    return [
      for (final console in widget.consoles.consoles)
        if (console.job case final job?
            when !unwatched.any((row) => row.jobId == job))
          ..._tabsOf(ConsoleStop(job)),
      for (final terminal in widget.consoles.shellTerminals)
        if (watched(terminal)) ..._tabsOf(TerminalStop(terminal.id)),
      for (final page in _pagesShown)
        if (_placeOpen(page)) ..._tabsOf(page),
    ];
  }

  /// One press of Control-Tab, [back] with Shift: the centre shows the stop
  /// at once, as a press on its row would.
  ///
  /// The first press of a round sets [_switcherWait] going: Control held
  /// past it shows the whole round ([StopSwitcher]); a quick Control-Tab
  /// there and back does not flash it.
  ///
  /// A menu open over the window goes first: it is of what the centre leaves
  /// ([closeOpenMenus]).
  void _turnCentre({required bool back}) {
    closeOpenMenus(context);
    final first = !_recent.turning;
    if (first) {
      _switchFrom = _sceneNow();
      _switchBefore = _centreStop;
      _restopUnturned();
    }
    if (_recent.step(
          open: _openStops,
          standing: _standingStops,
          current: _centreStop,
          back: back,
        )
        case final stop?) {
      _showStop(stop);
    }
    if (first && _recent.turning) {
      _switcherDue?.cancel();
      _switcherDue = Timer(_switcherWait, () {
        if (mounted &&
            _recent.turning &&
            HardwareKeyboard.instance.isControlPressed) {
          setState(() => _switcherShown = true);
        }
      });
    } else if (_switcherShown) {
      setState(() {});
    }
    if (!_recent.turning) _tellSwitch(_switchBefore);
  }

  /// How long Control is held after the first Control-Tab before the list
  /// of the round shows: long enough for a quick Control-Tab there and back
  /// not to flash it, short enough not to be waited for. A constant of the
  /// window, as ⌘Tab's own pause is the system's: macOS gives no setting for
  /// it to read.
  static const _switcherWait = Duration(milliseconds: 200);

  /// The list of the round coming once [_switcherWait] is out.
  Timer? _switcherDue;

  /// Whether [StopSwitcher] stands over the window.
  var _switcherShown = false;

  /// The list of the round goes, or does not come.
  void _endSwitcher() {
    _switcherDue?.cancel();
    _switcherDue = null;
    if (_switcherShown && mounted) setState(() => _switcherShown = false);
  }

  /// Control-Tab's stack kept to what the window still has, as soon as
  /// something closes or a session takes a task: [RecentStops.keep].
  /// The list, if it stands, shows the round as it is now.
  void _keepStops() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _keepStops();
      });
      return;
    }
    // A page that went — its item taken by a session, its project's
    // folder gone — is open again only once the centre shows it again.
    _pagesShown.removeWhere((page) => !_placeOpen(page));
    if (_recent.keep(
          _standingStops,
          walked: _openStops,
          current: _centreStop,
        ) &&
        _switcherShown &&
        mounted) {
      setState(() {});
    }
  }

  /// A press on a row of the list, [stop] its stop: it is shown, and the
  /// round ends with it the latest, as Control let go there would. A stop
  /// closed under the pointer is shown no more, and the row that took its
  /// place is not pressed for it: each row is keyed by its stop
  /// ([SwitcherRow.stop]).
  void _pickStop(Object stop) {
    if (stop is! CentreStop ||
        !(_recent.round?.contains(stop) ?? false) ||
        !_openStops.contains(stop)) {
      return;
    }
    _showStop(stop);
    _recent.settle(stop);
    _endSwitcher();
    _tellSwitch(_switchBefore);
  }

  /// The rows of [StopSwitcher], one for each stop of the round in hand,
  /// each in the sign and colour the panel gives it: «задачи небесными,
  /// сессии своим цветом, значок реальный из панели» (the owner, task 166).
  /// [context] is under the window's [SessionSectionsScope] and the sides'
  /// theme, where the panel's rows take theirs.
  List<SwitcherRow> _switcherRows(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final controller = widget.controller;
    final rows = controller.agentRows;
    final muted = SessionSectionsScope.mutedOf(context);
    // The colour of a mark that asks nothing, as the tracker's rows
    // draw a session's.
    final still = quietedFurther(theme, theme.textTheme.bodySmall)?.color;
    String? lastPart(String? path) =>
        switch (path?.split('/').where((part) => part.isNotEmpty).lastOrNull) {
          final part? when part != '~' => part,
          _ => null,
        };
    // The tab as its bar names it (task 293): a console's own as «Console»,
    // a page itself by none, its name being the page's.
    String? tabName(CentreStop stop) => switch (stop.tab) {
      null when stop is ConsoleStop || stop is TerminalStop =>
        words.fileTabConsole,
      null => null,
      conversationTab => words.viewHistory,
      final tab when tab == ProjectPageTab.working.stop =>
        words.blockTrackerWorking,
      final tab when tab == ProjectPageTab.analytics.stop =>
        words.projectPageAnalytics,
      final path when isTrackerTab(path) => trackerTabLabel(
        words,
        _tracker,
        path,
      ),
      final path => path.split('/').last,
    };
    SwitcherRow row(CentreStop stop) {
      switch (stop) {
        // The session's mark as its row in the Agents block draws it, its
        // name in the colour of the section it stands in there.
        case ConsoleStop(:final job):
          final console = widget.consoles.consoles
              .where((console) => console.job == job)
              .firstOrNull;
          final agent = rows.where((row) => row.jobId == job).firstOrNull;
          return (
            stop: stop,
            sign:
                switch (agent) {
                  final agent? => sessionMark(
                    agent,
                    theme,
                    isMuted: muted.contains(agent.id),
                    unseen: isCalling(agent, muted: muted),
                    still: still,
                    mutedAccent: still,
                  ),
                  null => null,
                } ??
                AgentMark(AgentSign.cup, color: still),
            name: console == null
                ? (agent == null ? job : panelLabel(agent))
                : consoleAgentName(console, rows),
            colour: sessionNameColour(context, agent?.id),
            tab: tabName(stop),
            where: lastPart(agent?.cwd ?? console?.folder),
          );
        // As the terminal's row draws it: lit while its shell runs
        // something, quiet at the prompt; its name in the colour of the
        // terminals' section.
        case TerminalStop(:final id):
          final terminal = controller.terminalRows
              .where((row) => row.id == id)
              .firstOrNull;
          return (
            stop: stop,
            sign: terminal?.running != null
                ? AgentMark(
                    AgentSign.shellLit,
                    color: markMoving(brightness),
                    accent: markLamp(brightness),
                  )
                : AgentMark(AgentSign.shell, color: still),
            name:
                widget.consoles.shellTerminalNames[id] ?? terminal?.name ?? id,
            colour: SessionSectionsScope.terminalsOf(context).words(brightness),
            tab: tabName(stop),
            where: terminal?.facts?.project ?? lastPart(terminal?.folder),
          );
        // The sign of a folder's section, as its heading has it, and the
        // folder's name (task 41).
        case ProjectStop(:final folder):
          return (
            stop: stop,
            sign: AgentMark(AgentSign.folder, color: still),
            name: lastPart(folder) ?? folder,
            colour: null,
            tab: tabName(stop),
            where: null,
          );
        case SectionStop(:final section):
          return (
            stop: stop,
            sign: AgentMark(switch (section) {
              DashboardSection.overview => AgentSign.chart,
              DashboardSection.alerts => AgentSign.warning,
              DashboardSection.settings => AgentSign.sliders,
            }, color: still),
            name: section.label(words),
            colour: null,
            tab: tabName(stop),
            where: null,
          );
      }
    }

    return [
      for (final stop in _recent.round ?? const <CentreStop>[]) row(stop),
    ];
  }

  /// The centre shows [stop], as a press on its row would, on its tab: set
  /// in the layout first, for the place to come up on it (task 293). Not
  /// [onItsTab], the place on the tab it shows.
  void _showStop(CentreStop stop, {bool onItsTab = true}) {
    if (onItsTab) _showTab(stop);
    switch (stop) {
      case ConsoleStop(:final job):
        unawaited(_host.openConsole(job));
      case TerminalStop(:final id):
        _host.showTerminal(id);
      // The page on the stop's tab: not as a press on its row, which shows
      // a tab of its own ([PanelHost.showProject]).
      case ProjectStop(:final folder):
        widget.controller.showProject(folder);
      // On the stop's tab, a file open over it too: not as ⌘1 to ⌘3, which
      // show the page itself.
      case SectionStop(:final section):
        widget.controller.openSection(section);
    }
  }

  /// [stop]'s tab shown over its place in the layout: a file's or an
  /// item's, the Conversation over the whole console, or the place's own,
  /// as a press on that tab shows it.
  void _showTab(CentreStop stop) {
    final window = widget.window;
    final key = _tabsKeyOf(stop.place);
    final tab = stop.tab;
    // A file's tab leaves the Conversation under it as a press on the tab
    // does, to come back to when it closes (the review of task 293).
    if (_talks(stop.place) && (tab == null || tab == conversationTab)) {
      final drawer = window.historyDrawerOf(key);
      final full = tab == conversationTab;
      if (drawer.full != full) {
        window.setHistoryDrawerOf(key, drawer.copyWith(full: full));
      }
    }
    final own = ProjectPageTab.ofStop(tab);
    // With no tracker the page has its first tab alone, and the one the
    // owner left waits for it ([projectTabShown]).
    if (stop case ProjectStop(:final folder)
        when own != null && _hasProjectTabs(folder)) {
      window.changeProjectPage(
        _wholeOf(folder)!,
        (page) => page.copyWith(tab: own),
      );
    }
    final path = tab == conversationTab || own != null ? null : tab;
    if (window.layout.fileTabs[key]?.shown != path) {
      window.showFileTab(key, path);
    }
  }

  /// ⌘1, ⌘2 or ⌘3, or their items in the «View» menu. From a console or a
  /// terminal: [section]'s page, the centre remembering what it showed.
  /// Over [section]'s own page: back to what it remembered, while that is
  /// still open. Anything else opens the page, as a banner would. The
  /// owner's word of 2026-10-28, «нажатие ⌘1, ⌘2, ⌘3 запоминало текущую
  /// сессию и при повторном нажатии возвращало к ней». The button at the end
  /// of a session's heading comes here too, with the card it is about
  /// ([anchor]), so that ⌘, goes back from it.
  ///
  /// The page itself every time, a file open over it kept as its tab
  /// ([_pageItself]): over that file the key shows the page, and only the
  /// next goes back. An open menu goes, as for Control-Tab.
  void _pagePressed(DashboardSection section, {DashboardAnchor? anchor}) {
    closeOpenMenus(context);
    final controller = widget.controller;
    final fileOver =
        widget.window.layout.fileTabs[pageFilesKey(section)]?.shown != null;
    if (_centrePlace case final here?
        when here is ConsoleStop || here is TerminalStop) {
      _underPage = here;
    } else if (controller.section == section &&
        !controller.centreLaunches &&
        !fileOver &&
        _underPage != null &&
        _placeOpen(_underPage!)) {
      _showStop(_underPage!, onItsTab: false);
      return;
    }
    _pageItself(section);
    controller.openSection(section, anchor: anchor);
  }

  /// [section]'s page shown itself, not a file open over it, which stays
  /// its tab: a page asked for from the menu bar, ⌘, and ⌘1 to ⌘3, and a
  /// banner. «⌘, пусть всегда сначала
  /// показывает сами Настройки» (the owner, task 77, 2026-12-04). A press on
  /// a page inside the window leaves its file shown, as a row leaves its own.
  void _pageItself(DashboardSection section) {
    final key = pageFilesKey(section);
    if (widget.window.layout.fileTabs[key]?.shown != null) {
      widget.window.showFileTab(key, null);
    }
  }

  /// The place the centre showed when [_pagePressed] last took it to a
  /// page: the session, back on whichever tab it shows by then, a tab it
  /// showed closed meanwhile or not (the review of task 293).
  CentreStop? _underPage;

  /// Whether the window still has [stop]'s place: a console on its job,
  /// watched or not, the terminal, a project's folder, or a section.
  bool _placeOpen(CentreStop stop) => switch (stop) {
    ConsoleStop(:final job) => widget.consoles.consoles.any(
      (console) => console.job == job,
    ),
    TerminalStop(:final id) => widget.consoles.terminal(id) != null,
    // While its folder is there to start a session in.
    ProjectStop(:final folder) => switch (absoluteFolder(
      folder,
      home: widget.launches.home,
    )) {
      final path? => Directory(path).existsSync(),
      null => false,
    },
    SectionStop() => true,
  };

  /// The stops of the sessions the owner never turned, on the tab each opens
  /// on now: the setting may have changed since they were shown, and going
  /// back to one is no press on the tab it stood on (task 565).
  void _restopUnturned() {
    for (final stop in _recent.order) {
      if (stop.tab != null && stop.tab != conversationTab) continue;
      if (!_talks(stop.place)) continue;
      final key = _tabsKeyOf(stop.place);
      if (widget.window.hasTurned(key)) continue;
      final full = widget.window.historyDrawerOf(key).full;
      _recent.moved(stop, stop.withTab(full ? conversationTab : null));
    }
  }

  /// The session in the centre ended, [leaving] its stop: the centre shows
  /// the latest stop of Control-Tab's of another place that is still open,
  /// the page of [project] when there is none, «Overview» with no project.
  /// «при закрытии сессии открывай окно из стека, а не Обзор, как сейчас»
  /// (the owner, task 166, 2026-12-07); of a session deleted too, «и при
  /// закрытии сессии тоже хочу возвращаться назад по стеку Ctrl-Tab» (task
  /// 637). A tab the session left behind ([_leftBehind]) is no other place.
  void _showBefore({CentreStop? leaving, String? project}) {
    final behind = {..._leftBehind};
    _leftBehind.clear();
    final before = _stopBefore(
      _openStops,
      but: (stop) =>
          leaving != null && stop.samePlace(leaving) || behind.contains(stop),
    );
    if (before != null) {
      _showStop(before);
    } else if (project != null) {
      _host.showProject(project);
    } else {
      widget.controller.openSection(DashboardSection.overview);
    }
  }

  /// The latest stop of Control-Tab's among [open], [but] those it names and
  /// a session deleted: its console stands while the terminal under it runs
  /// a command, and Control-Tab alone leads to it.
  CentreStop? _stopBefore(
    List<CentreStop> open, {
    required bool Function(CentreStop stop) but,
  }) {
    _restopUnturned();
    return _recent.order
        .where((stop) => !but(stop) && !_deleted(stop) && open.contains(stop))
        .firstOrNull;
  }

  /// Whether [stop] is of a session «Удалить» took.
  bool _deleted(CentreStop stop) =>
      stop is ConsoleStop && _host.hasRemoved(stop.job);

  /// The stops of the tabs [_rowLeaves] took from a session gone to their
  /// places, never shown there: they keep its turn in Control-Tab's order
  /// (task 234), and the centre leaving that session does not go back to
  /// them ([_showBefore]).
  final _leftBehind = <CentreStop>{};

  /// Where the centre goes from the item's tab [path] of the row [key] as
  /// the owner closes it: the stop shown before it, on any tab of any place
  /// (task 637: «я хочу вернуть обратно, откуда открыл»). A session the
  /// owner does not watch too, which Control-Tab passes by: the tab may have
  /// been opened from it. Null when the centre shows another tab, or has
  /// shown nothing else that is still there.
  CentreWayBack? _wayBack(String key, String path) {
    final here = _centreStop;
    if (here == null || here.tab != path || _tabsKeyOf(here.place) != key) {
      return null;
    }
    final before = _stopBefore(_standingStops, but: (stop) => stop == here);
    return before == null
        ? null
        : (here: before.samePlace(here), show: () => _showStop(before));
  }

  /// The window's watch over the keys, before whoever has them: Control let
  /// go ends a round of Control-Tab, and what the centre shows then is the
  /// latest. That it only watches: the key goes on, and what a watch of
  /// [HardwareKeyboard] answers does not keep a key from the one holding the
  /// keys anyway — see [_keysFirst].
  bool _watchKeys(KeyEvent event) {
    if (_recent.turning && !HardwareKeyboard.instance.isControlPressed) {
      _recent.settle(_centreStop);
      _endSwitcher();
      _tellSwitch(_switchBefore);
    }
    return false;
  }

  /// The keys the window takes before whoever holds them, as the focus
  /// manager's first handler: what it answers [KeyEventResult.handled] goes
  /// to no one else. The watch of [HardwareKeyboard] said it had the list's
  /// arrows and Esc, and the terminal in the centre had them typed all the
  /// same (the review of task 166).
  ///
  /// The list up: the arrows walk it, where macOS lets Control-↑ and
  /// Control-↓ through (by default they are Mission Control's), and Esc ends
  /// the round where it began.
  ///
  /// Control-Tab with no one in the window holding the keys — over a page,
  /// where nothing took them, only the route's scope has them — is the
  /// window's: the [Shortcuts] of the window, under that scope, never hears
  /// it. A page is a stop of Control-Tab since task 166, and a round must
  /// go on from one. A console, a field or a dialog holding the keys hears
  /// it as before.
  KeyEventResult _keysFirst(KeyEvent event) {
    if (NativeControl.linux case final linux?) {
      if (_menuKeys(event, linux.menu) case final taken?) return taken;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (_switcherShown) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowUp:
          _turnCentre(back: true);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowDown:
          _turnCentre(back: false);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.escape:
          final began = _recent.cancel();
          _endSwitcher();
          if (began != null && _standingStops.contains(began)) {
            _showStop(began);
          }
          // Called off: back where it began, and no line of it.
          _switchFrom = _switchBefore = null;
          return KeyEventResult.handled;
      }
    }
    final keyboard = HardwareKeyboard.instance;
    if (event.logicalKey != LogicalKeyboardKey.tab ||
        !keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        !_keysUnheld) {
      return KeyEventResult.ignored;
    }
    _turnCentre(back: keyboard.isShiftPressed);
    return KeyEventResult.handled;
  }

  /// Linux: a key of the window's menu bar, its item's, wherever the keys
  /// are — a console, a page, a field (task 111, design §4). The Mac's menu
  /// bar takes them before Flutter hears them; here the window does, before
  /// whoever holds them, and the terminal never gets them. Its repeats and
  /// its release go nowhere either.
  KeyEventResult? _menuKeys(KeyEvent event, HostMenuState menu) {
    if (event is KeyUpEvent) {
      return _menuTook.remove(event.physicalKey)
          ? KeyEventResult.handled
          : null;
    }
    if (event is KeyRepeatEvent) {
      return _menuTook.contains(event.physicalKey)
          ? KeyEventResult.handled
          : null;
    }
    // F3 and Shift-F3 are a terminal's program's while it has the keys: mc
    // and htop live on the F keys (review of task 111, finding 6). The
    // console's find field is no terminal, and finds on with them.
    if (!heldModifiers().control && _terminalHasKeys) return null;
    final command = menuCommandFor(
      linuxMenus(
        menu,
        widget.window.layout.values,
        versionsScript: _versionsScript,
      ),
      event,
      HardwareKeyboard.instance,
    );
    if (command == null) return null;
    // A terminal with the keys shows its own folder, the one its shell
    // stands in, as on the Mac: codex in it may work in another (task 595).
    if (command.method == 'revealFolder' && _terminalHasKeys) return null;
    _menuTook.add(event.physicalKey);
    _menuCommand(command);
    return KeyEventResult.handled;
  }

  /// The keys whose press [_menuKeys] took, for their release.
  final _menuTook = <PhysicalKeyboardKey>{};

  /// The script «Tools → Claude and Codex Versions…» runs, when the build
  /// has it.
  late final String? _versionsScript = () {
    final script = Places.current.versionsScript();
    return File(script).existsSync() ? script : null;
  }();

  /// An item of the window's menu bar on Linux: what the Mac's host sends
  /// for it, taken the same way, or what the Mac's host does itself.
  void _menuCommand(MenuCommand command) {
    final linux = NativeControl.linux;
    switch (command.method) {
      case MenuCommand.quit:
        unawaited(widget.native.quit());
      case MenuCommand.about:
        act(
          const Act(
            OwnerAction.menuPress,
            by: ActBy.menu,
            what: HostMenuItem.about,
          ),
        );
        showAboutDialog(
          context: context,
          applicationName: 'saqlume',
          children: [
            for (final line in linux?.menu.about ?? const <String>[])
              Text(line),
          ],
        );
      case MenuCommand.saveLog:
        act(
          const Act(
            OwnerAction.menuPress,
            by: ActBy.menu,
            what: HostMenuItem.saveLog,
          ),
        );
        unawaited(_saveLog());
      case MenuCommand.revealLog:
        act(
          const Act(
            OwnerAction.menuPress,
            by: ActBy.menu,
            what: HostMenuItem.revealLog,
          ),
        );
        unawaited(
          linux?.openFolder(errorLogPath(Platform.environment['HOME'] ?? '')),
        );
      default:
        unawaited(
          _answerTheHost(MethodCall(command.method, command.arguments)),
        );
    }
  }

  /// «Help → Save Log…» on Linux: the owner chooses where, the journal is
  /// written there, and the file manager shows it, as on the Mac.
  Future<void> _saveLog() async {
    final linux = NativeControl.linux;
    final save = linux?.saveLog;
    if (linux == null || save == null) return;
    final home = Platform.environment['HOME'] ?? '/';
    final now = clock.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name =
        'saqlume-log-${now.year}-${two(now.month)}-${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}.jsonl.gz';
    final String? path;
    try {
      path = await widget.native.chooseNewFile(startingAt: home, name: name);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
    if (path == null) return;
    try {
      await save(File(path));
    } on Exception catch (error) {
      if (!mounted) return;
      final words = AppLocalizations.of(context)!;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('${words.menuLogNotSaved}: $error')),
      );
      return;
    }
    await linux.selectInFinder(path);
  }

  /// Whether a terminal holds the keys: a console's or a shell's.
  bool get _terminalHasKeys =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<TerminalView>() !=
      null;

  /// Whether no one in the window holds the keys: none at all, or only the
  /// scope of the window's route, over everything in it.
  bool get _keysUnheld {
    final keys = FocusManager.instance.primaryFocus;
    return keys == null || keys == FocusScope.of(context);
  }

  /// The rows on the left, the window's launches among them.
  List<AgentSession> _rows() => widget.controller.snapshot == null
      ? [...widget.controller.fallbackRows, ...widget.controller.agentRows]
      : widget.controller.agentRows;

  /// A picker the host could not open is a press that did nothing: there is
  /// no page left to say it on. Any other failure is a bug, and goes on to
  /// Flutter's report.
  void _startNewSession(NewSessionStart start) => unawaited(
    _flow
        .start(start)
        .catchError(
          (Object _) {},
          test: (error) =>
              error is PlatformException || error is MissingPluginException,
        ),
  );

  /// The owner's choice, remembered and launched in a console of the centre.
  void _launch(NewSessionLaunch launch) {
    final login = launch.login;
    if (launch.agent == AgentVendor.codex || login == null) {
      return _launchCodex(launch);
    }
    widget.launches.remember(launch.folder, login);
    final request = LaunchRequest(
      folder: launch.folder,
      storage: login.storage,
      name: launch.name,
      prompt: launch.prompt,
    );
    if (launch.sectionId case final section?) {
      _launchSections[request] = section;
    }
    // The centre is the launch's before its console is: the console tells
    // of itself as it opens, and a centre that held none yet would put it
    // out of sight.
    widget.controller.showLaunching();
    widget.consoles.launch(request);
  }

  /// [launch] started past the dialog and out of sight, the centre left as
  /// it is: a periodic run's session the helper asked for (task 84), its
  /// row in the panel the way back to it. Nothing is remembered of it: the
  /// owner chose none of it. Claude Code's console launches unseen; codex
  /// runs in a terminal whose shell starts unseen, as a thread woken for
  /// its notes, and is named and told its prompt as at [_launchCodex].
  void launchUnasked(NewSessionLaunch launch) {
    if (launch.agent == AgentVendor.codex) {
      final command = [
        'codex',
        if (launch.model case final model?) ...['-m', shellWord(model)],
      ].join(' ');
      widget.consoles.openUnseen(
          launch.folder,
          command,
          after: widget.controller.hooksComing,
        )
        ..launching = CodexLaunch(
          name: launch.name,
          at: clock.now(),
          patience: _codexPatience,
          prompt: launch.prompt,
        )
        ..forCodex = true;
      _watchCodex();
      return;
    }
    widget.consoles.launch(
      LaunchRequest(
        folder: launch.folder,
        storage: (launch.login ?? LaunchLogin.shared).storage,
        name: launch.name,
        prompt: launch.prompt,
        model: launch.model,
      ),
      shown: false,
    );
  }

  /// A press on the row [id] of a launch with no job yet: its console in the
  /// centre again, the centre the launch's before the console shows, as at
  /// [_launch]. A launch out of sight lives on to its job, and this is the
  /// way back to it (task 278). A codex launch's is its terminal.
  void _showLaunch(String id) {
    for (final console in widget.consoles.consoles) {
      if (_launchIds[console] != id || !console.isLaunching) continue;
      if (console.isCancelled) continue;
      widget.controller.showLaunching();
      widget.consoles.show(console);
      return;
    }
    for (final terminal in widget.consoles.shellTerminals) {
      if (terminal.launching == null || terminal.launchId != id) continue;
      return widget.controller.showTerminal(terminal.id);
    }
  }

  /// Codex has no background of its own: its window starts in a terminal of
  /// the window, in the centre, as a press on a conversation's row resumes
  /// one. The terminal remembers the launch until [_settleCodexLaunches] has
  /// marked its row Saqlume's and named its conversation.
  ///
  /// On a new installation the helper may still be putting its server of MCP
  /// into Codex's settings, which Codex reads as it starts: the shell starts
  /// once that is done ([AppController.hooksComing]).
  void _launchCodex(NewSessionLaunch launch) {
    widget.launches.rememberCodex(launch.folder);
    final terminal = widget.consoles.openTerminal(launch.folder)
      ..launching = CodexLaunch(
        name: launch.name,
        at: clock.now(),
        patience: _codexPatience,
        sectionId: launch.sectionId,
        prompt: launch.prompt,
      )
      ..forCodex = true;
    terminal.shell
      ..startsAfter = widget.controller.hooksComing
      ..runAtPrompt('codex');
    widget.controller.showTerminal(terminal.id);
    _watchCodex();
  }

  /// Looks at the codex terminals while any is: codex draws its composer
  /// and its list of agents with no word to the helper, and a snapshot need
  /// not follow either. A codex the owner started by hand in a terminal is
  /// one too: its composer is looked at for [_noteCodexDrafts].
  Timer? _codexWatch;

  void _watchCodex() {
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    final watched = widget.consoles.shellTerminals.any(
      (terminal) =>
          terminal.launching != null ||
          terminal.forCodex ||
          codexThreadOn(terminal, rows) != null,
    );
    if (!watched) {
      _codexWatch?.cancel();
      _codexWatch = null;
    } else {
      _codexWatch ??= Timer.periodic(_codexLook, (_) {
        _letCodexGo();
        // Settles the codex launches too, and says those the helper shows
        // no row of yet.
        _reportLaunches();
        // A terminal's tty comes as its shell starts, with no word of the
        // consoles': the row of codex's window is lit by it.
        _reportShellTerminals();
        _giveCodexDrafts();
        _noteCodexDrafts();
        _watchCodex();
      });
    }
  }

  /// Codex leaving a terminal opened for it closes the terminal, and the
  /// centre that showed it shows what it showed before ([_showBefore]),
  /// «Overview» when nothing: the owner's word of 2026-10-22, «закрываем
  /// терминал. убираем выделение ряда и показываем Обзор», and of task 166,
  /// «при закрытии сессии открывай окно из стека». It
  /// leaves by its end with status 0 — Ctrl-C, `/quit` — or by `←`, which
  /// draws its list of agents over the conversation in the same process
  /// ([showsCodexAgentList]); the conversation goes on in codex's server
  /// either way. A codex that ended with another status, a start that
  /// failed, leaves its words on the screen, and the terminal goes back to
  /// «Terminals». See
  /// `docs/records/2026-10-22-agent-window-leaves-design.md`.
  void _letCodexGo() {
    for (final terminal in [...widget.consoles.shellTerminals]) {
      if (!terminal.forCodex) continue;
      // «Удалить» closes it itself once codex has deleted the conversation,
      // the row's tracker tabs gone to their places first (task 342).
      if (widget.controller.holdsCodexWindow(terminal.shell.tty)) continue;
      final shell = terminal.shell;
      final last = shell.commandSince == null ? shell.lastCommand : null;
      // The end of an attempt before this one, which has not begun yet.
      final ended = last?.endedAt == terminal.failedResume?.endedAt
          ? null
          : last;
      final listed = showsCodexAgentList(shell.terminal);
      if (ended == null && !listed) continue;
      if (!listed && ended != null && ended.status != 0) {
        final thread = terminal.resuming ?? terminal.resumed;
        terminal
          ..failedResume = thread == null
              ? null
              : (thread: thread, endedAt: ended.endedAt)
          ..forCodex = false
          ..resuming = null
          ..resumed = null
          ..threadSeen = null;
        continue;
      }
      if (widget.controller.centreTerminal == terminal.id) {
        _showBefore(leaving: TerminalStop(terminal.id));
      }
      unawaited(
        widget.native.consoleNote('terminal ${terminal.id}: codex left'),
      );
      widget.consoles.closeTerminal(terminal.id);
    }
  }

  static const _codexLook = Duration(milliseconds: 500);

  /// How long a codex launch waits for its composer: a codex that showed
  /// none by then, gone or held at a screen of its own, is the owner's to
  /// name, and anything typed later could land in a line the owner has
  /// begun. Its row is waited for while codex goes ([ShellTerminal.late]).
  Duration get _codexPatience =>
      widget.window.layout.values.time(WindowNumber.codexPromptWait);

  /// Between codex reading `/rename <name>` ([codexComposerReads]) and its
  /// Return: codex takes keys that come faster than a hand as a paste, and a
  /// Return within 120 ms of one as a new line of it
  /// (`PASTE_ENTER_SUPPRESS_WINDOW` in
  /// `codex-rs/tui/src/bottom_pane/paste_burst.rs`). Counted from the
  /// typing, it ran out while a codex just started had read nothing yet.
  static const _renamePause = Duration(milliseconds: 500);

  /// A codex the window launched: named by `/rename <name>` typed into its
  /// window as soon as it shows its composer ([showsCodexComposer]), and,
  /// once its window's row comes on the terminal's tty, marked Saqlume's and
  /// put in its section at once, as a console's job is ([_markLaunchesOwn]).
  /// The owner's choice of 2026-10-22: codex has no flag for a name. Its
  /// conversation needs no id for it: codex saves a new one on its name
  /// before the first turn
  /// (`codex-rs/thread-store/src/local/update_thread_metadata.rs`).
  ///
  /// The name waits for no row: a codex just started loads the processor,
  /// and its row reads at work for seconds — the owner's word of 2026-10-26,
  /// «много времени проходят до переименования». Only a turn its hooks say
  /// is going holds it.
  ///
  /// The line is cleared first (Ctrl-U): typed after a line of the owner's,
  /// the Return would send the owner's words to the model with ours.
  void _settleCodexLaunches() {
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    final now = clock.now();
    final terminals = widget.consoles.shellTerminals;
    for (final terminal in terminals) {
      if (terminal.late case final late?) {
        if (_codexEnded(terminal)) {
          terminal.late = null;
        } else if (rows.where(terminal.holdsCodex).firstOrNull
            case final row?) {
          terminal.late = null;
          _meetCodexRow(terminal, late, row);
        }
      }
      final launch = terminal.launching;
      if (launch == null) continue;
      final row = rows.where(terminal.holdsCodex).firstOrNull;
      // Another codex, run by hand where the launch's ended, is not its row.
      if (row != null && !_codexEnded(terminal)) {
        _meetCodexRow(terminal, launch, row);
      }
      if (now.difference(launch.at) > launch.patience) {
        terminal.launching = null;
        _putPrompt(terminal, launch);
        if (!launch.named) terminal.unnamed = launch.name;
        if (!launch.marked) terminal.late = launch;
        unawaited(
          widget.native.consoleNote(
            launch.named
                ? 'codex launch with no row: ${terminal.id}'
                : 'codex launch not named: ${terminal.id}',
          ),
        );
        _reportShellTerminals();
        continue;
      }
      final screen = terminal.shell.terminal;
      if (!launch.typed &&
          !_turnGoing.contains(row?.state) &&
          showsCodexComposer(screen)) {
        launch.typed = true;
        terminal.shell.type('\x15/rename ${launch.name}');
      } else if (launch.typed && !launch.named) {
        // The Return waits for codex to have read the name, and then for
        // a pause: see [codexComposerReads] and [_renamePause].
        if (!codexComposerReads(screen, '/rename ${launch.name}')) {
          launch.read = null;
        } else if (launch.read case final read?
            when now.difference(read) >= _renamePause) {
          launch.named = true;
          terminal.shell.type('\r');
          unawaited(
            widget.native.consoleNote(
              'terminal ${terminal.id}: codex named after '
              '${now.difference(launch.at).inMilliseconds} ms',
            ),
          );
        } else {
          launch.read ??= now;
        }
      }
      // The first message follows the name: sent where the composer is
      // empty and no turn is going, never before `/rename` was typed and
      // never into a line of the owner's.
      if (launch.named &&
          launch.prompt != null &&
          !launch.prompted &&
          !_turnGoing.contains(row?.state) &&
          !_codexEnded(terminal) &&
          showsCodexComposer(screen) &&
          !showsCodexDraft(screen) &&
          terminal.sendTask(launch.prompt!)) {
        launch.prompted = true;
      }
      if (launch.named &&
          launch.marked &&
          (launch.prompt == null || launch.prompted)) {
        terminal.launching = null;
      }
    }
  }

  /// The helper's row [row] of the codex [launch] started in [terminal] has
  /// come: it is Saqlume's, goes into the launch's section, and takes what
  /// was written in the launch's Conversation. Once a launch.
  void _meetCodexRow(
    ShellTerminal terminal,
    CodexLaunch launch,
    AgentSession row,
  ) {
    if (launch.marked) return;
    launch.marked = true;
    carryLaunchPrompt(terminal.launchId, row);
    if (row.own != true) {
      unawaited(widget.controller.setSessionOwn(sessionId: row.id, own: true));
    }
    if (launch.sectionId case final section?) {
      unawaited(widget.controller.setSessionSection(row.id, section));
    }
  }

  /// A launch that outlived [_codexPatience] with its first message unsent:
  /// put into codex's composer with no Return, for the owner to send, when
  /// the name went and the composer is empty. Nothing otherwise: an unnamed
  /// codex may hold a line the owner has begun. A prompt not put sounds the
  /// alert and goes to the app's log.
  void _putPrompt(ShellTerminal terminal, CodexLaunch launch) {
    final prompt = launch.prompt;
    if (prompt == null || launch.prompted) return;
    final screen = terminal.shell.terminal;
    final reason = !launch.named
        ? 'the name was not sent'
        : _codexEnded(terminal)
        ? 'codex is gone'
        : showsCodexDraft(screen)
        ? 'the composer holds a line'
        : null;
    if (reason == null && terminal.putTask(prompt)) {
      launch.prompted = true;
      return;
    }
    // The new session has no task: the owner hears it, as a word of the
    // tracker's not typed (`TrackerSessions.missed`).
    unawaited(SystemSound.play(SystemSoundType.alert));
    unawaited(
      widget.native.consoleNote(
        'codex prompt not put: ${reason ?? 'no composer shown'} '
        '(terminal ${terminal.id})',
      ),
    );
  }

  /// Codex, started by the launch, has ended in [terminal]: the shell is
  /// at its prompt, and what is typed now goes to it, not to codex.
  bool _codexEnded(ShellTerminal terminal) =>
      !terminal.forCodex ||
      (terminal.shell.commandSince == null &&
          terminal.shell.lastCommand != null);

  /// The states in which codex's hooks say a turn is going: the owner's line
  /// sent, which a name typed now would follow into codex's queue.
  static const _turnGoing = {
    AgentSessionState.working,
    AgentSessionState.waitingPermission,
    AgentSessionState.runningSubagents,
  };

  /// A conversation resumed in a terminal of the window gets back the draft
  /// its composer held when the app last quit ([CodexDrafts]), in a terminal
  /// opened for it or by a `codex resume` the owner typed: typed in by
  /// Ctrl-G as soon as codex shows its composer, whatever its row says:
  /// codex opens its editor at work too, and a codex just resumed loads the
  /// processor long enough for its row to read at work for seconds — the
  /// owner's word of 2026-10-23, «прошло несколько секунд от момента
  /// появления сессии. это слишком долго». Codex lets Ctrl-G pass for up to
  /// a second after it shows its composer, and under a list: typed again
  /// every tenth of a second ([giveCodexDraft]) for [_givePatience] — «в
  /// большинстве случаев быстро, но иногда секунда/две где-то проходит», by
  /// a retry every two seconds. The draft stays kept until codex has taken
  /// it.
  void _giveCodexDrafts() {
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    final terminals = widget.consoles.shellTerminals;
    final live = {for (final terminal in terminals) terminal.id};
    _draftsGiven.removeWhere((id, _) => !live.contains(id));
    _draftsSettled.removeWhere((id, _) => !live.contains(id));
    final drafts = widget.consoles.codexDrafts;
    for (final terminal in terminals) {
      final thread = codexThreadOn(terminal, rows);
      if (thread == null || _draftsGiven[terminal.id] == thread) continue;
      final text = drafts.of(thread);
      if (text != null && !showsCodexComposer(terminal.shell.terminal)) {
        continue;
      }
      _draftsGiven[terminal.id] = thread;
      // Told by the stub as the shell starts, so asked only once codex is
      // up: a `codex` of the owner's own would open the owner's editor.
      if (text == null || !codexDraftReachable(terminal.directory)) {
        _draftsSettled[terminal.id] = thread;
        continue;
      }
      unawaited(_giveCodexDraft(terminal, thread, text));
    }
  }

  Future<void> _giveCodexDraft(
    ShellTerminal terminal,
    String thread,
    String text,
  ) async {
    final given = await giveCodexDraft(terminal.directory, text, (keys) {
      if (mounted && widget.consoles.shellTerminals.contains(terminal)) {
        terminal.shell.type(keys);
      }
    }, within: _givePatience);
    // Not taken, it stays kept for the next resume.
    if (given) widget.consoles.codexDrafts.drop(thread);
    // Codex draws it once its editor has ended.
    _draftsDrawing[terminal.id]?.cancel();
    if (!mounted) return;
    _draftsDrawing[terminal.id] = Timer(
      _draftDrawn,
      () => _draftsSettled[terminal.id] = thread,
    );
    unawaited(
      widget.native.consoleNote(
        'terminal ${terminal.id}: codex draft ${given ? 'given back' : 'not taken'}',
      ),
    );
  }

  /// Whether codex's composer held words the last time it showed, by
  /// terminal id: a list over the composer — an approval, a question,
  /// `/model` — hides it, and keeps it as it was, as no key reaches it. Cmd-Q
  /// warns of a draft under such a list, which Ctrl-G cannot take.
  void _noteCodexDrafts() {
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    final terminals = widget.consoles.shellTerminals;
    final live = {for (final terminal in terminals) terminal.id};
    _draftsShown.removeWhere((id, _) => !live.contains(id));
    for (final terminal in terminals) {
      if (codexThreadOn(terminal, rows) == null) continue;
      final screen = terminal.shell.terminal;
      if (!showsCodexComposer(screen)) continue;
      _draftsShown[terminal.id] = showsCodexDraft(screen);
    }
  }

  final _draftsShown = <String, bool>{};

  /// The conversation whose kept draft is in codex's composer, on its way
  /// there, or will not be this time, by terminal id: a codex the owner
  /// resumes in the same terminal later may show another.
  final _draftsGiven = <String, String>{};

  /// Those of [_draftsGiven] whose draft is in the composer for all to see,
  /// or will not be this time.
  final _draftsSettled = <String, String>{};
  final _draftsDrawing = <String, Timer>{};
  static const _draftDrawn = Duration(milliseconds: 500);

  /// Whether a terminal of the window's on the codex conversation of [row]
  /// is still to get its kept draft back ([_giveCodexDrafts]): words typed
  /// for a session that goes on would mix with it (task 642).
  bool _draftComes(AgentSession row) {
    final thread = row.vendor == AgentVendor.codex
        ? row.threadId ?? row.conversationId
        : null;
    if (thread == null) return false;
    final rows = widget.controller.agentRows;
    return widget.consoles.shellTerminals.any((terminal) {
      final shown = codexThreadOn(terminal, rows);
      if (shown?.toLowerCase() != thread.toLowerCase()) return false;
      return _draftsGiven[terminal.id] == shown
          ? _draftsSettled[terminal.id] != shown
          : widget.consoles.codexDrafts.of(shown!) != null;
    });
  }

  /// How long Ctrl-G is typed for a draft given back before it is left
  /// kept: codex lets it pass while a list is over its composer.
  static const _givePatience = Duration(seconds: 10);

  /// The drafts Cmd-Q took from codex's windows, by conversation, kept once
  /// the quit goes on ([_keepQuitDrafts]): taken at the question, and taken
  /// anew at the plaque's «Выйти». A quit the owner cancels keeps none: the
  /// windows still hold them.
  var _quitDrafts = <String, String>{};

  /// What Cmd-Q's question found, for the plaque the host asks for next.
  QuitAsk? _quitAsked;

  /// The quit's question while it waits for the owner, over the centre.
  final _quitAsking = QuitAsking();

  /// Asks the places anew while the plaque waits: a command the owner went
  /// to end leaves it.
  Timer? _quitPlacesWatch;
  static const _quitPlacesEvery = Duration(seconds: 2);
  var _refreshingQuitPlaces = false;

  /// Where the bottom terminals and the window's terminals run something,
  /// each asked now. A second for each shell's answer: one the host does not
  /// answer for by then is not named. A terminal codex runs in is named by
  /// codex's row, and one whose conversation codex's server keeps is not
  /// named at all ([terminalBusy]).
  Future<List<QuitPlace>> _busyPlaces() async {
    const within = Duration(seconds: 1);
    final (busy, terminals) = await (
      widget.consoles.busyBottoms(within: within),
      widget.consoles.busyTerminals(within: within),
    ).wait;
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    final names = widget.consoles.shellTerminalNames;
    return [
      for (final (:console, :programs) in busy)
        ConsoleBottomPlace(
          name: consoleAgentName(console, rows),
          programs: programs,
          console: console,
        ),
      for (final (:terminal, :programs, :bottom) in terminals)
        if (terminalBusy(terminal, programs, rows: rows, names: names)
            case (:final agent, programs: final named) when named.isNotEmpty)
          TerminalPlace(
            name: agent,
            programs: named,
            id: terminal.id,
            bottom: bottom,
          ),
    ];
  }

  Future<void> _refreshQuitPlaces() async {
    if (_refreshingQuitPlaces || _quitAsking.ask == null) return;
    _refreshingQuitPlaces = true;
    try {
      final places = await _busyPlaces();
      if (mounted) _quitAsking.update(places);
    } finally {
      _refreshingQuitPlaces = false;
    }
  }

  /// A press on a place of the quit's plaque: the centre shows its console
  /// or terminal, a file over it put aside, and the keys go to the terminal
  /// the command runs in — the bottom one opened when it is there.
  void _goToQuitPlace(QuitPlace place) {
    switch (place) {
      case ConsoleBottomPlace(:final console):
        _showShell(ConsoleBottomSpot(console));
      case TerminalPlace(:final id, :final bottom):
        if (widget.consoles.terminal(id) case final terminal?) {
          _showShell(TerminalSpot(terminal, bottom: bottom));
        }
    }
  }

  /// The centre shows the shell at [spot], a tab over it put aside, and the
  /// keys go there, its bottom terminal opened when it is one.
  void _showShell(ShellSpot spot) {
    final consoles = widget.consoles;
    final bottom = switch (spot) {
      ConsoleBottomSpot(:final console) => () {
        final job = console.job;
        if (job == null || !consoles.consoles.contains(console)) return null;
        widget.controller.showConsole(job);
        consoles.show(console);
        return true;
      }(),
      TerminalSpot(:final terminal, :final bottom) => () {
        if (consoles.terminal(terminal.id) == null) return null;
        widget.controller.showTerminal(terminal.id);
        return bottom;
      }(),
    };
    if (bottom == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (centreTabsKey(widget.controller, consoles) case final key?
          when widget.window.layout.fileTabs[key]?.shown != null) {
        widget.window.showFileTab(key, null);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        (bottom ? consoles.bottomShow : consoles.focusShown)?.call();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
    // The centre may show it already, and the helper's call, unlike a press,
    // draws nothing.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Cmd-Q, before the question: the draft of every codex window of the
  /// window whose conversation codex's server keeps, asked of codex by
  /// Ctrl-G ([takeCodexDraft]). No other key is typed: codex passes Ctrl-G
  /// by while a list or a window is open, and Esc, which would close one,
  /// refuses an approval, stops the turn on a question, quits codex on its
  /// folder screen, and in the codex of another version does what no screen
  /// promises — the owner's word of 2026-10-28, «если есть сомнения, лучше
  /// не делать».
  /// [kept]: the drafts codex handed over, empty ones too, by conversation.
  /// [lost]: the windows that showed words in their composer and did not
  /// hand them over, by name — a `codex` of the owner's own, a window started
  /// before this build, one with a list open over its composer or one whose
  /// composer a window hides ([_noteCodexDrafts]) — for the question to warn
  /// of. A window whose kept draft is on its way back keeps that one.
  Future<({Map<String, String> kept, List<String> lost})> _takeCodexDrafts(
    List<AgentSession> rows,
  ) async {
    final names = widget.consoles.shellTerminalNames;
    final kept = <String, String>{};
    final lost = <String>[];
    Future<void> take(ShellTerminal terminal, String thread) async {
      final directory = terminal.directory;
      final screen = terminal.shell.terminal;
      final name = codexWindowName(terminal, rows, names: names);
      if (!codexDraftGiven(directory)) return;
      if (!showsCodexComposer(screen)) {
        if (_draftsShown[terminal.id] ?? false) lost.add(name);
        return;
      }
      final text = codexDraftReachable(directory)
          ? await takeCodexDraft(
              directory,
              terminal.shell.type,
              within: _draftPatience,
            )
          : null;
      if (text != null) {
        kept[thread] = text;
      } else if (showsCodexDraft(screen)) {
        lost.add(name);
      }
    }

    await [
      for (final terminal in widget.consoles.shellTerminals)
        if (codexThreadOn(terminal, rows) case final thread?)
          take(terminal, thread),
    ].wait;
    return (kept: kept, lost: lost);
  }

  /// What a quit would lose, for the removal's window to say: the quit that
  /// ends a removal takes the drafts itself and asks nothing (the review of
  /// task 640, finding 1).
  Future<List<String>> _unsentTexts() async {
    if (!mounted) return const [];
    final drafts = await _takeCodexDrafts(
      widget.controller.snapshot?.agentRows ?? const [],
    );
    return drafts.lost;
  }

  /// How long Cmd-Q waits for codex to hand its draft over: codex opens its
  /// editor on its next frame, and the host waits three seconds in all.
  static const _draftPatience = Duration(milliseconds: 1500);

  /// The quit goes on: the drafts Cmd-Q took are kept, an empty one
  /// forgetting the conversation's last.
  void _keepQuitDrafts() {
    final drafts = widget.consoles.codexDrafts;
    for (final MapEntry(key: thread, value: text) in _quitDrafts.entries) {
      drafts.keep(thread, text);
    }
    _quitDrafts = {};
  }

  /// A launch from a section of the owner's goes into it once: when its
  /// console has found the job and the snapshot has the job's row. A launch
  /// let go with no job places nothing, and nor does a restart of the app
  /// before the row came.
  void _placeLaunched() {
    _takeClosedLaunches();
    _settleSent();
    if (_launchSections.isEmpty && _jobSections.isEmpty) return;
    final consoles = widget.consoles.consoles;
    for (final MapEntry(key: request, value: section) in [
      ..._launchSections.entries,
    ]) {
      final console = consoles
          .where((console) => identical(console.launch, request))
          .firstOrNull;
      if (console == null) {
        _launchSections.remove(request);
      } else if (console.job case final job?) {
        _launchSections.remove(request);
        _jobSections[job] = section;
      }
    }
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    for (final MapEntry(key: job, value: section) in [
      ..._jobSections.entries,
    ]) {
      final id = launchedRow(rows, job);
      if (id == null) continue;
      _jobSections.remove(job);
      _sentSections[job] = section;
      unawaited(
        widget.controller.setSessionSection(id, section).then((placed) {
          if (placed || !mounted) return;
          if (_sentSections[job] == section) _sentSections.remove(job);
          _reportLaunches();
        }),
      );
    }
  }

  /// A section asked for is the settings' to say once they say it: from
  /// then on the row stands where they put it, wherever the owner moves it.
  void _settleSent() {
    if (_sentSections.isEmpty) return;
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    final placed = widget.controller.settings.sessionSections;
    _sentSections.removeWhere((job, section) {
      final id = launchedRow(rows, job);
      return id != null && placed[id] == section;
    });
  }

  /// The launches among the consoles, for the side to stand each in its
  /// place before the helper shows it: a launch that failed, or whose
  /// console is going, has no row. See
  /// `docs/records/2026-10-18-launching-row-design.md`.
  void _reportLaunches() {
    _takeClosedLaunches();
    final shown = widget.consoles.shown;
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    for (final console in widget.consoles.consoles) {
      final id = switch (console.job) {
        final job? => launchedRow(rows, job),
        null => null,
      };
      if (id == null) continue;
      // What the owner wrote in the launch's Conversation goes on in its
      // row (task 384).
      if (_seenLaunches[console] != true) {
        if (_launchIds[console] case final launch?) {
          carryLaunchPrompt(launch, rows.firstWhere((row) => row.id == id));
        }
      }
      _seenLaunches[console] = true;
    }
    _markLaunchesOwn();
    _markResumedOwn();
    _settleCodexLaunches();
    _openings.follow(
      shown: centreTabsKey(widget.controller, widget.consoles),
      consoles: widget.consoles,
      rows: widget.controller.agentRows,
    );
    _carryCodexPanes();
    _closeForeignConsoles();
    widget.controller.reportLaunches([
      for (final console in widget.consoles.consoles)
        if (console.launch case final request?
            when !console.isLeaving &&
                !console.isCancelled &&
                (console.state is ConsoleStarting ||
                    console.state is ConsoleLive))
          LaunchingSession(
            id: _launchIds[console] ??= 'launch:${++_launchCount}',
            folder: request.folder,
            name: request.name,
            storage: request.storage,
            job: console.job,
            sectionId: _sectionGoing(request, console.job),
            shown: identical(console, shown),
            seen: _seenLaunches[console] ?? false,
            startedAt: console.startedAt,
          ),
      // A codex launch until the helper's row of its window comes: see
      // [LaunchingSession]. The centre showing its terminal lights it by
      // the tty.
      for (final terminal in widget.consoles.shellTerminals)
        if (terminal.launching case final launch?)
          LaunchingSession(
            id: terminal.launchId,
            folder: terminal.folder,
            name: launch.name,
            vendor: AgentVendor.codex,
            tty: terminal.shell.tty,
            sectionId: launch.sectionId,
            shown: widget.controller.centreTerminal == terminal.id,
            seen: launch.marked,
            startedAt: launch.at,
          ),
    ], home: widget.launches.home);
  }

  /// What each session opens on, its Conversation or its console.
  late final _openings = SessionOpenings(
    window: widget.window,
    note: (line) => unawaited(widget.native.consoleNote(line)),
  );

  /// A codex window's History, open as it ran in its terminal, stays open
  /// once the helper names its conversation: the centre's key for it goes
  /// from its terminal's to its thread's ([centreTabsKey]), and the new key
  /// had none of the panes the owner opened (task 384).
  void _carryCodexPanes() {
    final rows = widget.controller.agentRows;
    for (final terminal in widget.consoles.shellTerminals) {
      if (codexThreadOn(terminal, rows) case final thread?) {
        widget.window.carryPanes('terminal:${terminal.id}', 'thread:$thread');
      }
    }
  }

  /// A launch closed with «Закрыть» whose `claude --bg` had started its job
  /// all the same: the job is Saqlume's, and goes into the section asked
  /// for, as a launch's job does; no console opens on it (task 289).
  void _takeClosedLaunches() {
    for (final (request, job) in widget.consoles.takeClosedLaunches()) {
      widget.window.keepUnmarkedLaunch(job, unmarked: true);
      if (_launchSections.remove(request) case final section?) {
        _jobSections[job] = section;
      }
    }
  }

  /// A session the window launched is Saqlume's from the moment its console
  /// reads its job, before the helper shows a row for it: the agent may ask
  /// Saqlume something in its first turn. A console the owner opened on a job
  /// already running is not a launch, and marks nothing.
  ///
  /// A refusal puts up one banner per job, and every refusal is a line in
  /// the journal: the next report asks again, and a banner on each would
  /// cover everything else. The owner's choice of 2026-10-21.
  ///
  /// The job is in the layout until the helper takes the mark: a window that
  /// quits first leaves it to the next, which marks it with the launches it
  /// has. Nothing is asked while the helper is away — the question could
  /// only fail, and said «the helper did not answer» over a launch the
  /// connection coming back marks anyway (2026-10-30).
  void _markLaunchesOwn() {
    for (final console in widget.consoles.consoles) {
      if (console.launch == null) continue;
      if (console.job case final job? when !_markedOwn.contains(job)) {
        widget.window.keepUnmarkedLaunch(job, unmarked: true);
      }
    }
    if (!widget.controller.isConnected) return;
    for (final job in widget.window.layout.unmarkedLaunches) {
      if (!_markedOwn.add(job)) continue;
      final asking = widget.controller.setSessionOwn(
        jobId: job,
        own: true,
        banner: !_markRefused.contains(job),
      );
      unawaited(
        asking.then((marked) {
          if (marked) {
            if (mounted) widget.window.keepUnmarkedLaunch(job, unmarked: false);
            return;
          }
          _markedOwn.remove(job);
          _markRefused.add(job);
          unawaited(widget.native.consoleNote('launch mark refused: $job'));
        }),
      );
    }
  }

  /// A codex window the owner opened from its conversation's row is
  /// Saqlume's at once: the press was his word for it, as for a launch. Its
  /// row is codex's on the terminal's tty. Asked once: the terminal forgets
  /// the conversation then, so a codex started there later is the owner's
  /// to mark, and a refusal is the banner's to say.
  void _markResumedOwn() {
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    for (final terminal in widget.consoles.shellTerminals) {
      if (terminal.resuming == null) continue;
      final row = rows.where(terminal.holdsCodex).firstOrNull;
      if (row == null) continue;
      terminal.resuming = null;
      if (row.own == true) continue;
      unawaited(widget.controller.setSessionOwn(sessionId: row.id, own: true));
    }
  }

  /// Saqlume's terminal shows Saqlume's sessions only: a console on a job
  /// that a snapshot taken after it opened calls foreign closes, and the job
  /// works on with no terminal; a press on its row asks again. The owner's
  /// choice of 2026-10-20, for «сессия my сейчас с нарушением: фоновая,
  /// открывается здесь, но не своя». A launch is left alone while it shows
  /// its own job: it is Saqlume's by being launched here, and
  /// [_markLaunchesOwn] gives it its mark. Another conversation picked there
  /// after `←` is a console's job like any. See
  /// `docs/records/2026-10-20-own-means-our-terminal-design.md`.
  ///
  /// Nor does a console whose bottom terminal runs a command close: nobody
  /// pressed anything to be asked, and closing would end it. The next
  /// snapshot tries again, and the console goes once the command has ended.
  void _closeForeignConsoles() {
    final consoles = widget.consoles.consoles;
    _shownUnder.removeWhere((console, _) => !consoles.contains(console));
    final snapshot = widget.controller.snapshot;
    final rows = widget.controller.agentRows;
    for (final console in consoles) {
      final job = console.showing;
      final alive = switch (console.state) {
        ConsoleStarting() || ConsoleLive() => true,
        _ => false,
      };
      final itsLaunch =
          console.launch != null && (console.job == null || job == console.job);
      if (itsLaunch || job == null || !alive) {
        _shownUnder.remove(console);
        continue;
      }
      final under = _shownUnder[console];
      if (under == null || under.$1 != job) {
        _shownUnder[console] = (job, snapshot);
        continue;
      }
      if (identical(under.$2, snapshot)) continue;
      final row = rows.where((row) => row.jobId == job).firstOrNull;
      if (row?.own != false || !_closingForeign.add(job)) continue;
      unawaited(_closeForeign(job));
    }
  }

  Future<void> _closeForeign(String job) async {
    try {
      if ((await _host.busyCommandsShowing(job)).isEmpty) {
        await _host.closeConsoleShowing(job);
      }
    } on Object catch (_) {
      // The console stays; the next snapshot asks again.
    } finally {
      _closingForeign.remove(job);
    }
  }

  /// The section of the owner's a launch is going into, while it is.
  String? _sectionGoing(LaunchRequest request, String? job) =>
      _launchSections[request] ??
      (job == null ? null : _jobSections[job] ?? _sentSections[job]);

  /// The «File» menu's recent folders, told on a change only.
  void _tellRecentFolders() {
    final launches = widget.launches;
    final from = <Object?>[
      launches.memory.launches,
      widget.window.layout.values[WindowNumber.recentLaunches],
    ];
    final made = _recentFrom;
    if (made != null && listEquals(made, from)) return;
    _recentFrom = from;
    final folders = recentFolderTitles(
      launches.recentFolders(),
      home: launches.home,
    );
    final told = _toldRecent;
    if (told != null && listEquals(told, folders)) return;
    _toldRecent = folders;
    unawaited(
      widget.native.setRecentFolders(folders).catchError((Object _) {
        if (identical(_toldRecent, folders)) _toldRecent = null;
      }),
    );
  }

  /// What the console in the centre shows, for the side's ground and the
  /// title. Only while the centre holds a console and the conductor shows
  /// one: a console shown under a page is about to be hidden.
  void _reportCentre() {
    final shown = widget.consoles.shown;
    if (widget.controller.centreJob == null || shown == null) return;
    widget.controller.reportCentreConsole(job: shown.showing, tty: shown.tty);
  }

  /// Whether codex in [terminal] has left the conversation [thread] at work
  /// by `/new`: its window is among [rows] and names none, and the
  /// conversation goes on in a row of its own (task 450). A press on that
  /// row, and words for it, are not for this terminal.
  static bool _wentOnWithout(
    ShellTerminal terminal,
    String thread,
    List<AgentSession> rows,
  ) =>
      rows.any(terminal.holdsCodex) &&
      rows.any(
        (row) =>
            row.vendor == AgentVendor.codex &&
            row.isThreadRow &&
            row.threadId == thread,
      );

  /// The window's terminals with no agent: their rows for the side, the list
  /// for the window's memory, and the terminals they run on for whose
  /// sessions may be made Saqlume's, each said on a change only.
  ///
  /// A terminal codex runs in has no row of its own: the row of codex's
  /// window stands for it, from its opening for codex until codex leaves,
  /// and while the helper sees a codex window on its tty. The owner's
  /// choice of 2026-10-22. See
  /// `docs/records/2026-10-22-agent-window-leaves-design.md`.
  void _reportShellTerminals() {
    final terminals = widget.consoles.shellTerminals;
    // The conversation of each codex, as the helper names it: it stands
    // while the helper has lost the window's row for a while
    // ([ShellTerminal.threadSeen]).
    final seen = widget.controller.snapshot?.agentRows ?? const [];
    for (final terminal in terminals) {
      if (!terminal.forCodex) continue;
      if (codexWindowThread(terminal, seen) case final thread?) {
        terminal.threadSeen = thread;
        if (terminal.resumed != thread) terminal.resumed = null;
      } else if (terminal.threadSeen case final left?
          when _wentOnWithout(terminal, left, seen)) {
        terminal
          ..resumed = null
          ..threadSeen = null;
      }
    }
    final names = widget.consoles.shellTerminalNames;
    final folders = widget.consoles.shellTerminalFolders;
    widget.controller.reportTerminalRows([
      for (final terminal in terminals)
        if (!runsCodex(terminal, seen))
          (
            id: terminal.id,
            name: names[terminal.id] ?? terminal.id,
            folder: folders[terminal.id] ?? terminal.folder,
            running: switch (widget.consoles.busyOf(terminal.shell)) {
              [] => null,
              final programs => programs.join(', '),
            },
            asleep: terminal.shell.asleep,
            facts: terminal.facts,
          ),
    ]);
    // One opened for codex comes back as the conversation it showed, not
    // as an empty shell: the conversation goes on on codex's server.
    final centre = terminals
        .where((terminal) => terminal.id == widget.controller.centreTerminal)
        .firstOrNull;
    widget.window.keepTerminals(
      [
        for (final terminal in terminals)
          if (!terminal.forCodex)
            (
              id: terminal.id,
              folder: terminal.folder,
              routine: terminal.routine,
            ),
      ],
      centreThread: centre != null && centre.forCodex
          ? switch (codexThreadOn(
              centre,
              widget.controller.snapshot?.agentRows ?? const [],
            )) {
              final thread? => (folder: centre.folder, thread: thread),
              null => null,
            }
          : null,
    );
    // A name codex has taken is no longer the card's to offer.
    final rows = widget.controller.snapshot?.agentRows ?? const [];
    for (final terminal in terminals) {
      final name = terminal.unnamed;
      if (name == null) continue;
      if (!terminal.forCodex ||
          rows.any(
            (row) =>
                row.vendor == AgentVendor.codex &&
                row.tty == terminal.shell.tty &&
                row.name == name,
          )) {
        terminal.unnamed = null;
      }
    }
    // Only till the helper names a conversation of its window: after
    // `/new` the thread it resumed is no longer the one it shows (the third
    // review of task 408).
    codexResumedOnTty = {
      for (final terminal in terminals)
        if (terminal.forCodex &&
            terminal.resumed != null &&
            terminal.threadSeen == null)
          ?terminal.shell.tty: terminal.resumed!,
    };
    widget.controller.reportWindowTerminals(
      {for (final terminal in terminals) terminal.id: ?terminal.shell.tty},
      resumed: {
        for (final terminal in terminals)
          if (terminal.forCodex) terminal.id: ?terminal.resumed,
      },
      unnamed: {
        for (final terminal in terminals) terminal.id: ?terminal.unnamed,
      },
    );
  }

  /// ⌘T, «File → New Terminal» and the button beside «+»: a terminal at
  /// home, and the centre shows it. At home whatever the centre shows, by the
  /// owner's word of 2026-10-22: «терминал начал с папки saqlume. сделай
  /// с папки ~».
  void _openTerminal() {
    final terminal = widget.consoles.openTerminal(widget.launches.home);
    widget.controller.showTerminal(terminal.id);
  }

  /// A tool of «Tools»: [script] run in a new terminal at home, the centre
  /// showing it. The script asks its own questions there and the shell stays
  /// when it ends, its report on the screen: the owner's word of 2026-11-09
  /// «вполне допустимо запускать прям в терминале».
  void _runTool(String script) {
    final terminal = widget.consoles.openTerminal(widget.launches.home);
    // Done, the terminal goes with its shell (the owner, 2026-11-09: «нужно
    // автоматическое закрытие терминала после выполнения команды»), once a
    // key is pressed after the report («надо сделать паузу, чтобы можно было
    // прочитать»); a script that failed leaves it open on what it said.
    // It speaks the window's language, Russian or English.
    final lang = Localizations.localeOf(context).languageCode == 'ru'
        ? 'ru'
        : 'en';
    terminal.shell.runAtPrompt(
      '${_shellQuoted(script)} --pause --lang=$lang && exit',
    );
    widget.controller.showTerminal(terminal.id);
    // What the owner deletes there leaves the Health tab's line soon.
    widget.agentVersions?.lookSoon();
  }

  /// The Health tab's line of unused old versions, while there are any.
  Widget? _oldVersions() {
    final versions = widget.agentVersions;
    if (versions == null) return null;
    return ListenableBuilder(
      listenable: versions,
      builder: (context, _) => versions.free.isEmpty
          ? const SizedBox.shrink()
          : OldVersionsStrip(
              free: versions.free,
              onPress: () => _runTool(versions.script),
            ),
    );
  }

  /// What is said over the blocks of [tab], one of those of `.saqlume`.
  Widget _saidOver(PanelTab tab) => ListenableBuilder(
    listenable: Listenable.merge([
      _tracker,
      _git,
      widget.shownProject,
      widget.controller,
    ]),
    builder: (context, _) {
      final project = widget.shownProject.project;
      if (project == null) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final note in [
            if (tab != PanelTab.queues) ?_importRefused(context, project, tab),
            ?_saqlumeInGit(context, project, tab),
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(
                panelSidePadding,
                10,
                panelSidePadding,
                0,
              ),
              child: note,
            ),
        ],
      );
    },
  );

  /// On the Tracker or the Routines, that not every task of the file came
  /// over into the tracker just made, when the Backlog does not say it there:
  /// it is on another tab, or stands folded, and a folded block has no lines
  /// (the review of task 588's design). Under the button that made the tracker
  /// the words would be gone with it ([TrackerTabOffer]).
  Widget? _importRefused(BuildContext context, String project, PanelTab tab) {
    final layout = widget.window.layout;
    final refused = layout.missing.contains(TabNeed.tracker)
        ? null
        : _tracker.problem(project);
    if (refused is! TrackerImportRefused || _backlogOpen(layout, tab)) {
      return null;
    }
    final theme = Theme.of(context);
    return Text(
      trackerRefusalSaid(AppLocalizations.of(context), refused),
      key: const Key('tracker-tab-import-refused'),
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.error,
      ),
    );
  }

  /// That the git of [project] holds its `.saqlume`, with the button that
  /// takes it out, or sees it and would take it. The first the Backlog says in
  /// place of its rows, where it is.
  Widget? _saqlumeInGit(BuildContext context, String project, PanelTab tab) {
    final list = _tracker.list(project);
    if (list == null) return null;
    if (list.git == TrackerGitState.inProjectGit) {
      final layout = widget.window.layout;
      return !layout.missing.contains(TabNeed.tracker) &&
              _backlogOpen(layout, tab)
          ? null
          : SaqlumeUntrackNote(
              project: project,
              tracker: _tracker,
              untrack: widget.untrack,
            );
    }
    return list.isSeenByGit
        ? BlockNote(AppLocalizations.of(context)!.saqlumeSeenByGit)
        : null;
  }

  /// Whether the Backlog shows its rows on [tab], as the panel draws it
  /// there: a block named tall that has nothing to show now takes no room
  /// ([tallShown]).
  bool _backlogOpen(WindowLayout layout, PanelTab tab) {
    const backlog = CompactBlockKind.trackerBacklog;
    final blocks = layout.blocksOf(tab);
    if (!blocks.contains(backlog)) return false;
    final mainBeside =
        blocks.contains(CompactBlockKind.mainFiles) &&
        mainFilesBeside(_git, widget.shownProject, widget.controller);
    final tall = tallShown(
      layout.tallOn(tab),
      blocks,
      shows: (kind) =>
          blockShows(widget.controller, kind, mainBeside: mainBeside),
    );
    return tall != null
        ? tall == backlog
        : !blockLeftFolded(widget.controller, widget.window, backlog, tab);
  }

  final _fileTabsWatch = FileTabsWatch();

  /// The files open beside the consoles of rows that are gone go with them,
  /// and so do their History drawers and summaries
  /// ([WindowLayout.sessionPanes]); before the helper's first list nothing is
  /// known gone, and nothing goes.
  /// A row is gone once the lists have missed it for [fileTabsPatience]
  /// ([FileTabsWatch]). The row the centre shows keeps its files whatever
  /// the list says.
  ///
  /// A row gone takes its tracker's tabs nowhere: they go to their places
  /// first ([_rowLeaves], task 234), and the centre on one of them with
  /// it, rather than keeping the row.
  void _keepFileTabs() {
    final controller = widget.controller;
    final snapshot = controller.snapshot;
    if (snapshot == null || _leavingRow) return;
    final shown = centreTabsKey(controller, widget.consoles);
    final layout = widget.window.layout;
    final away = rowsAway(controller, widget.consoles, layout);
    final onTracker =
        shown != null && isTrackerTab(layout.fileTabs[shown]?.shown ?? '');
    final gone = _fileTabsWatch.gone(
      {...layout.fileTabs.keys, ...layout.sessionPanes.keys},
      live: (key) => key == shown && !onTracker || !away(key),
      at: snapshot.capturedAt,
    );
    if (gone.isEmpty) return;
    // Showing the place of a tab tells the controller, whose listeners
    // come back here: once at a time.
    _leavingRow = true;
    try {
      for (final key in gone) {
        _rowLeaves(key);
      }
    } finally {
      _leavingRow = false;
    }
    widget.window.keepFileTabs((key) => !gone.contains(key));
  }

  /// Whether [_keepFileTabs] is sending the tabs of rows gone to their
  /// places.
  var _leavingRow = false;

  /// The row [key] has left the window (task 234): «Удалить» deleted its
  /// job or thread, a lead that wrapped up was ended, or the helper's lists
  /// missed it for [fileTabsPatience]. Its tracker's tabs go to their
  /// places, counted without it ([trackerTabsLeaving]), rather than with
  /// it; the one the centre shows, the centre with it, on it, in the same
  /// change of the layout, the field typed in focused again
  /// ([TrackerBook.refocus]). One whose place the centre cannot show by
  /// itself, a codex conversation no terminal runs, goes to the page of its
  /// project. Control-Tab's stop of each is at its new place, a page among
  /// them (requirement 7). A tab shown with no place elsewhere, a task's
  /// changes, takes the centre nowhere. Says whether the centre went with a
  /// tab.
  bool _rowLeaves(String key) {
    _leftBehind.clear();
    final controller = widget.controller;
    final layout = widget.window.layout;
    final tabs = layout.fileTabs[key];
    if (tabs == null || isPageTabsKey(key)) return false;
    // By the place the controller names: the console of a job deleted may
    // have gone from the conductor already.
    final here = switch (_centrePlace) {
      final ConsoleStop place => _tabsKeyOf(place),
      final TerminalStop place => _tabsKeyOf(place),
      _ => null,
    };
    final read = here == key ? tabs.shown : null;
    final home = widget.consoles.home;
    final moves = {
      ...trackerTabsLeaving(
        layout,
        key,
        _tracker,
        home: home,
        away: rowsAway(controller, widget.consoles, layout),
        shown: read,
      ),
    };
    if (moves.isEmpty) return false;
    final shown = moves.containsKey(read) ? read : null;
    if (shown != null && _stopAt(moves[shown]!, shown) == null) {
      bool all(String _) => true;
      moves[shown] = trackerTabOf(shown) != null
          ? trackerPlaceOf(shown, layout, _tracker, home: home, away: all)
          : trackerNewPlaceOf(shown, layout, _tracker, home: home, away: all);
    }
    for (final MapEntry(key: path, value: to) in moves.entries) {
      final there = _stopAt(to, path);
      if (there == null) continue;
      if (there is! ConsoleStop && there is! TerminalStop) {
        _pagesShown.add(there.place);
      }
      if (path != shown && !_recent.order.contains(there)) {
        _leftBehind.add(there);
      }
      if (_stopAt(key, path) case final from?) _recent.moved(from, there);
    }
    if (shown == null) {
      widget.window.leaveTrackerTabs(key, moves);
      return false;
    }
    final stop = _stopAt(moves[shown]!, shown)!;
    _tracker.refocus(shown);
    final section = controller.section;
    widget.window.leaveTrackerTabs(
      key,
      moves,
      shown: shown,
      centre: switch (stop) {
        ConsoleStop(:final job) => (
          section: section,
          job: job,
          terminal: null,
          project: null,
        ),
        TerminalStop(:final id) => (
          section: section,
          job: null,
          terminal: id,
          project: null,
        ),
        ProjectStop(:final folder) => (
          section: section,
          job: null,
          terminal: null,
          project: folder,
        ),
        SectionStop() => null,
      },
    );
    _showStop(stop);
    return true;
  }

  /// Control-Tab's stop of the tab [path] at the place [key]: beside a
  /// session's console or a terminal, or on a project's page; none for a codex conversation no
  /// terminal of the window runs, nor for a section's page.
  CentreStop? _stopAt(String key, String path) {
    final colon = key.indexOf(':');
    if (colon < 0) return null;
    final id = key.substring(colon + 1);
    final rows = widget.controller.agentRows;
    return switch (key.substring(0, colon)) {
      'job' => ConsoleStop(id, tab: path),
      'terminal' => TerminalStop(id, tab: path),
      'thread' => switch (widget.consoles.shellTerminals
          .where((terminal) => codexThreadOn(terminal, rows) == id)
          .firstOrNull) {
        final terminal? => TerminalStop(terminal.id, tab: path),
        null => null,
      },
      'project-page' => ProjectStop(id, tab: path),
      _ => null,
    };
  }

  /// Whether a tab, a file's or a tracker item's, stands over the console or
  /// the terminal in the centre.
  bool get _tabOverCentre {
    final key = centreTabsKey(widget.controller, widget.consoles);
    return widget.window.layout.fileTabs[key]?.shown != null;
  }

  /// The host's mirror, told on a change only: the conductor tells of every
  /// turn of every console.
  void _tellTerminals() {
    final terminals = widget.consoles.terminals;
    widget.controller.reportConsoleTerminals(terminals.ttys);
    final windowTerminals = widget.consoles.shellTerminals.length;
    final windowTtys = [
      for (final terminal in widget.consoles.shellTerminals)
        ?terminal.shell.tty,
    ];
    // A terminal of the window in the centre is shown as a console is: a
    // codex in it waits for the owner on its tty, and the host takes the
    // shown tty for his. Told only a console, the owner sitting in that
    // codex was in no terminal, and its wait went on calling him. Under a
    // file's tab he sees neither: a wait there calls him as from any other
    // place (task 18).
    final shown = _tabOverCentre
        ? null
        : switch (widget.controller.centreTerminal) {
            final id? => widget.consoles.terminal(id)?.shell.tty,
            null => terminals.shown,
          };
    _tellOwnerTerminal(shown);
    final told = _toldTtys;
    if (told != null &&
        listEquals(told, terminals.ttys) &&
        shown == _toldShown &&
        windowTerminals == _toldWindowTerminals &&
        listEquals(windowTtys, _toldWindowTtys)) {
      return;
    }
    _toldTtys = terminals.ttys;
    _toldShown = shown;
    _toldWindowTerminals = windowTerminals;
    _toldWindowTtys = windowTtys;
    unawaited(
      widget.native
          .tellConsoleTerminals(
            ttys: terminals.ttys,
            shown: shown,
            windowTerminals: windowTerminals,
            windowTtys: windowTtys,
          )
          .catchError((Object _) => _toldTtys = null),
    );
  }

  /// Linux: where the owner looks, said by the window itself, the host
  /// naming no terminal there (design §5): [shown] while the window has
  /// the keys. A change goes to the helper as the Mac host's
  /// `ownerTerminalChanged` does.
  void _tellOwnerTerminal(String? shown) {
    final host = NativeControl.linux;
    if (host == null) return;
    final looking = _focused ? shown : null;
    if (looking == host.ownerTerminal) return;
    host.ownerTerminal = looking;
    unawaited(widget.controller.reportOwnerTerminal(looking));
  }

  /// The terminals codex is in, for their bottom shells: one codex left
  /// lets its shell go. Not before the helper has said anything, its rows
  /// being what names a codex typed in a terminal.
  void _tellCodexIn() {
    if (widget.controller.snapshot == null) return;
    final rows = widget.controller.agentRows;
    widget.consoles.codexIn({
      for (final terminal in widget.consoles.shellTerminals)
        if (runsCodex(terminal, rows)) terminal,
    });
  }

  /// «View → Terminal» and ⌘J: available while the centre shows a console
  /// with a job, or a terminal with codex in it or with the bottom shell
  /// codex left running, told on a change only.
  void _tellTerminalMenu() {
    final available =
        codexInCentre(widget.controller, widget.consoles) != null ||
        bottomOutlivesCodexInCentre(widget.controller, widget.consoles) ||
        widget.controller.centreHoldsConsole &&
            widget.consoles.shown?.job != null;
    if (available == _toldTerminalMenu) return;
    _toldTerminalMenu = available;
    unawaited(
      widget.native.setTerminalMenuAvailable(available).catchError((Object _) {
        if (_toldTerminalMenu == available) _toldTerminalMenu = null;
      }),
    );
  }

  /// «View → Panels → Changes»: available while the centre shows changes, as
  /// the tab's button is there. Told on a change only.
  void _tellChangesMenu() {
    final available = widget.window.layout.changesAt != null;
    if (available == _toldChangesMenu) return;
    _toldChangesMenu = available;
    unawaited(
      widget.native.setChangesMenu(available: available).onError((_, _) {
        if (_toldChangesMenu == available) _toldChangesMenu = null;
      }),
    );
  }

  /// «View → Panels»: the panels of the column and the app's own hidden here,
  /// which their items bring back, in the order of the column (task 663). Told on
  /// a change only.
  void _tellPanelsMenu() {
    final layout = widget.window.layout;
    final panels = <MenuPanel>[
      for (final panel in layout.tabs.keys)
        if (panel is PanelTab || layout.panelsHere.contains(panel))
          (
            id: panel.id,
            title: layout.own[panel]?.name,
            symbol: layout.own[panel]?.sign.symbol,
          ),
      (id: PanelTab.changes.id, title: null, symbol: null),
    ];
    if (listEquals(panels, _toldPanelsMenu)) return;
    _toldPanelsMenu = panels;
    unawaited(
      widget.native.setMenuPanels(panels).onError((_, _) {
        if (identical(_toldPanelsMenu, panels)) _toldPanelsMenu = null;
      }),
    );
  }

  /// The folder of what the centre shows (task 595): the project's whose
  /// page it is, or the session's — its row's, as the card's buttons have it,
  /// or the console's own while the row has none. Nothing over another page
  /// or a terminal with no agent.
  ///
  /// The row is found as the card finds whether it is in the centre
  /// ([showsInCentre]): the card names ⌘O and ⌥⌘R by it.
  String? get _centreFolder {
    final controller = widget.controller;
    if (centreProjectShown(controller, widget.consoles) case final folder?) {
      return folder;
    }
    final centre = controller.centreShows;
    final row =
        sessionInCentre(controller, widget.consoles) ??
        controller.agentRows
            .where(
              (row) => showsInCentre(
                row,
                job: centre.job,
                row: centre.row,
                tty: centre.tty,
              ),
            )
            .firstOrNull;
    if (row?.cwd case final folder?) return folder;
    if (!controller.centreHoldsConsole) return null;
    final console = widget.consoles.shown;
    return console?.folder ?? console?.launch?.folder;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The item's words follow the window's language too.
    _tellTrackerMenu();
  }

  /// The project the window shows, when it has a tracker «Tools → Delete
  /// the Tracker of …» can delete: the Tracker tab's ([ShownProject.project]).
  String? get _trackerProject {
    final project = widget.shownProject.project;
    if (project == null) return null;
    return _tracker.hasFolder(project) ? project : null;
  }

  /// The banners of the tasks whose stage's time ran out (task 72).
  void _announceStageStops() =>
      widget.controller.announceStageStops(_tracker.lists);

  /// «Tools → Delete the Tracker of …», naming the project shown, or
  /// unavailable: told on a change only. Out of the backlog's ⋯: «"Удалить
  /// трекер" перенеси в Инструменты» (the owner, task 125).
  void _tellTrackerMenu() {
    if (!mounted) return;
    final project = _trackerProject;
    final told = (
      title: project == null
          ? null
          : AppLocalizations.of(context)!
                .menuRemoveTrackerOf(pathBaseName(projectOf(project))),
    );
    if (told == _toldTrackerMenu) return;
    _toldTrackerMenu = told;
    unawaited(
      widget.native.setTrackerMenu(told.title).catchError((Object _) {
        if (_toldTrackerMenu == told) _toldTrackerMenu = null;
      }),
    );
  }

  /// Asks the owner and deletes the tracker of the project shown; what
  /// went wrong in a dialog of its own.
  Future<void> _removeTracker() async {
    final project = _trackerProject;
    if (project == null) return;
    final failed = await askToRemoveTracker(context, project, _tracker);
    if (failed == null || !mounted) return;
    final words = AppLocalizations.of(context)!;
    await showAppDialog<void>(
      dialog: ActOf.removeTrackerFailed,
      context: context,
      builder: (context) => AppDialog(
        title: words.trackerRemove,
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(words.stopClose),
          ),
        ],
        children: [Text(failed)],
      ),
    );
  }

  /// «File → Open in Code Editor» (⌘O) and «Show in Finder» (⌥⌘R):
  /// available while what the centre shows has a folder ([_centreFolder]),
  /// the first only while the Mac has an editor. Told on a change only.
  void _tellFolderMenu() {
    final folder = _centreFolder != null;
    final told = (
      editor: folder && _codeEditors.installed.isNotEmpty,
      finder: folder,
    );
    if (told == _toldFolderMenu) return;
    _toldFolderMenu = told;
    unawaited(
      widget.native
          .setFolderMenu(editor: told.editor, finder: told.finder)
          .catchError((Object _) {
            if (_toldFolderMenu == told) _toldFolderMenu = null;
          }),
    );
  }

  /// The product's name in the letters the app is named in, and what the
  /// centre shows. A title the host could not set is not asked again every
  /// five seconds: the next change asks anew.
  void _retitle() {
    final controller = widget.controller;
    final words = lookupAppLocalizations(controller.resolvedLocale);
    final title = centreTitle(
      controller,
      widget.consoles,
      words,
      layout: widget.window.layout,
      tracker: _tracker,
    );
    if (title == _toldTitle) return;
    _toldTitle = title;
    unawaited(widget.native.setWindowTitle(title).catchError((Object _) {}));
  }

  /// When this build and the helper on the other end were made, under the
  /// version in the About panel. A debug build's question only: whether what
  /// is on the screen carries the change just made. A release tells nothing,
  /// and AppKit's panel names its version by itself. The helper's moment
  /// comes with the handshake and the words with the language, so the lines
  /// are told on a change.
  void _tellAbout() {
    if (!widget.showBuildMoments) return;
    final words = lookupAppLocalizations(widget.controller.resolvedLocale);
    final lines = [
      if (widget.builtAt case final made?)
        words.aboutBuiltAt(formatDayAndTime(words, made)),
      if (widget.controller.helperBuiltAt case final made?)
        words.aboutHelperBuiltAt(formatDayAndTime(words, made)),
    ];
    final told = _toldAbout;
    if (told != null && listEquals(told, lines)) return;
    _toldAbout = lines;
    unawaited(
      widget.native.setAboutLines(lines).catchError((Object _) {
        if (identical(_toldAbout, lines)) _toldAbout = null;
      }),
    );
  }

  /// The plaque, for the panel the host shows in a corner of the screen
  /// while the window is hidden: the same request the centre's plaque shows,
  /// in the same words. Told on a change only — the runs and the language —
  /// and null once no request waits.
  void _tellConsentPlaque() {
    if (widget.controller.runs == null) return;
    final words = lookupAppLocalizations(widget.controller.resolvedLocale);
    final plaque = consentRequestOf(
      widget.controller,
    )?.panelText(words, armDelay: widget.controller.settings.consentArmDelay);
    if (_plaqueTold && plaque == _toldPlaque) return;
    _toldPlaque = plaque;
    _plaqueTold = true;
    unawaited(
      widget.native.setConsentPlaque(plaque).catchError((Object _) {
        if (_toldPlaque == plaque) _plaqueTold = false;
      }),
    );
  }

  void _rememberTheme(AppTheme theme) {
    if (theme == _toldTheme) return;
    // Counted as told while the call is on its way, so two notifications in
    // one beat do not tell it twice; a host that refused has not been told,
    // and the next snapshot tells it again. Left as told, the next launch
    // would open in the old theme with nothing left to say otherwise.
    _toldTheme = theme;
    unawaited(
      widget.native.rememberTheme(theme).catchError((Object _) {
        if (_toldTheme == theme) _toldTheme = null;
      }),
    );
  }

  void _followWindow() {
    // A tab of changes shown or left is a change of the layout alone; told,
    // the layout calls here again.
    _followPlace();
    _noteSoon();
    _keepStops();
    // A tab put over the centre's terminal, or taken off it.
    _tellTerminals();
    // A tracker's item shown on the page of its project (task 623).
    _retitle();
    _tellKeys();
    // How many of them is the settings file's to say.
    _tellRecentFolders();
    _tellSignMotion();
    _tellSignStyle();
    _tellChangesMenu();
    _tellPanelsMenu();
    _tellOutside();
    // The book holds the sends after a change for as long as the owner
    // chose (task 317).
    heldSends.delay = widget.window.layout.sendDelay;
    actionLog.enabled = widget.window.layout.actionLog;
    final layout = widget.window.layout;
    final minimum = Size(
      layout.minimumWindowWidth(),
      layout.values[WindowNumber.heightLeast].toDouble(),
    );
    if (minimum == _toldMinimum) return;
    _toldMinimum = minimum;
    unawaited(
      widget.native.setMinimumWindowSize(minimum).catchError((Object _) {}),
    );
  }

  /// The shortcuts of the menu bar's items: the host's own are the defaults,
  /// and the settings file may say others (task 564).
  void _tellKeys() {
    final values = widget.window.layout.values;
    final keys = {
      for (final action in WindowAction.values) action: values.keys(action),
    };
    if (mapEquals(keys, _toldKeys)) return;
    _toldKeys = keys;
    unawaited(
      widget.native.setMenuKeys(keys).catchError((Object _) {
        if (identical(_toldKeys, keys)) _toldKeys = null;
      }),
    );
  }

  /// «View → Animation»'s tick: the host ticks it until told otherwise, so a
  /// layout that stilled the signs says so at start.
  void _tellSignMotion() {
    final on = widget.window.layout.signsMove;
    if (on == _toldSignMotion) return;
    _toldSignMotion = on;
    unawaited(
      widget.native.setSignMotionMenu(on).catchError((Object _) {
        if (_toldSignMotion == on) _toldSignMotion = null;
      }),
    );
  }

  /// «View → Signs»' tick: the host ticks robots until told otherwise, so a
  /// layout that chose cups says so at start.
  void _tellSignStyle() {
    final style = widget.window.layout.signStyle;
    if (style == _toldSignStyle) return;
    _toldSignStyle = style;
    unawaited(
      widget.native.setSignStyleMenu(style).catchError((Object _) {
        if (_toldSignStyle == style) _toldSignStyle = null;
      }),
    );
  }

  /// ⌃⌘H, ⌃⌘E, ⌃⌘G, ⌃⌘T, ⌃⌘S or ⌃⌘C of «View → Panels», or [tab]'s
  /// button in the column: [tab] opened with the panel unfolded, or the panel
  /// folded if it is the one open.
  /// The changes' is nothing while the centre shows none. The keys stay where
  /// they are: opening the tracker's tab opens no new task, which is the
  /// block's «+» («при переключении на вкладку трекера всегда открывается
  /// новая задача», task 67 of the tracker).
  void _toggleTab(SidePanel tab) => widget.window.toggleTab(tab);

  /// The divider of [side] let go: one line of the journal for the whole
  /// drag.
  void _resized(WindowSide side) {
    act(Act(OwnerAction.panelResize, by: ActBy.drag, what: side));
    widget.window.resizeEnded();
  }

  /// Whether the quit under way is in the journal already: asked about first,
  /// it is told at the question.
  var _quitTold = false;

  void _tellQuit() {
    if (_quitTold) return;
    _quitTold = true;
    act(const Act(OwnerAction.quit));
  }

  /// Set once the owner has sent the app's data to the Trash: the quit that
  /// follows writes nothing there.
  var _dataGoes = false;

  /// What writes into the app's data stops before the data goes: the
  /// terminals close, keeping no screen, and the journal is written no more.
  Future<void> _letGoBeforeDataGoes() async {
    _dataGoes = true;
    await (
      widget.consoles.letGoBeforeDataGoes(),
      _within(actionLog.stop()),
      _stopOutside(),
    ).wait;
  }

  /// The commands of the queues of other programs, with all they started: they
  /// would go on after the app.
  Future<void> _stopOutside() async => widget.controller.outside?.stop();

  /// The journal's last lines, written in milliseconds: waited for a second
  /// and no more, so that a disk that hangs holds up nothing else the quit
  /// writes.
  static Future<void> _within(Future<void> written) =>
      written.timeout(const Duration(seconds: 1), onTimeout: () {});

  Future<Object?> _answerTheHost(MethodCall call) async {
    // Cmd-Q, or the window going by a script: what the Conversation holds a
    // few seconds is back where it was sent from, sent no more — the
    // prompts in their fields or drafts, the picker's card live, the offer
    // in its block. First, before the question of quitting: none goes while
    // it stands, and a quit called off finds them waiting for the next Enter
    // (the design of task 258).
    if (call.method == 'quitQuestion' || call.method == 'beforeQuit') {
      heldSends.returnAll();
    }
    // Linux: a request's banner stays on the screen until it is taken away,
    // and nobody would be left to answer a press on it (task 573).
    final banner = NativeControl.linux?.consentBanner;
    if (call.method == 'beforeQuit') banner?.tell(null);
    // Cmd-Q, with nothing to say: the host waits for the answer, at most
    // three seconds, before the app goes. What cannot be written now is
    // lost, and the quit goes on all the same.
    if (call.method == 'beforeQuit' && _dataGoes) {
      // The data went to the Trash: no screen or draft is kept, or
      // the folder would come back with them.
      if (banner != null) await _within(banner.settled);
      return null;
    }
    if (call.method == 'beforeQuit') {
      _tellQuit();
      _keepQuitDrafts();
      // History's prompts' drafts go to the disk now, not as each letter is
      // typed: «можно не сохранять на каждой правке, а только при выходе?»
      // (the owner's task 119, 2026-12-05). Once more as the consoles let
      // go: a prompt one never typed comes back into its draft then, at
      // once (the review of task 119, finding 2).
      final prompts = widget.consoles.promptDrafts;
      conversationPromptDrafts.saveTo(prompts);
      // What a task's tab left unsent waits on the disk, nothing goes:
      // «недописанное само не уходит: ни при уходе с вкладки, ни по ⌘Q»
      // (the owner's task 209), where «отправляй» (2026-11-20) sent it.
      // A new task, epic or periodic task not made waits so too, consoles
      // or none: the host asks nothing without them and comes straight here
      // (the owner's task 336).
      _tracker.saveDrafts();
      // The keys leave the field that has them, which sends its words (the
      // owner's word of 2026-11-01, «сохраняй сразу при выходе»). The focus
      // moves in a microtask, and the words go after it.
      SaqlumeWindow.letTheKeysGoForQuit();
      await Future<void>.value();
      await Future<void>.value();
      final released = (widget.consoles.releaseAll(), _stopOutside()).wait;
      conversationPromptDrafts.saveTo(prompts);
      await (
        released,
        _within(actionLog.flush()),
        // The html tabs' pages close their profile, its cookies and storage
        // written (task 410); nothing runs on the Mac.
        LinuxPages.shared.quit(),
        banner == null ? Future<void>.value() : _within(banner.settled),
      ).wait;
      // And a prompt a shell gave back later, if the host waits for it.
      conversationPromptDrafts.saveTo(prompts);
      // The pictures of History's prompts no draft holds now, a day old
      // (task 282).
      promptPicturesIn(promptPasteFolder(prompts))
          .sweep(conversationPromptDrafts, prompts);
      MarkPictures(placeMarksFolder(prompts.directory)).sweep({
        ...conversationPromptDrafts.cleanPictures,
        ...prompts.cleanPictures,
        ..._tracker.cleanPictures,
      }, prompts.values().time(WindowNumber.picturesKept));
      return null;
    }
    // Cmd-Q, before that: what the bottom terminals run, asked anew, as the
    // question the host shows. A second for the answer: a shell the host
    // does not answer for by then is not named. Codex's windows hand over
    // their drafts meanwhile, and one that does not is named too.
    if (call.method == 'quitQuestion') {
      // Anew for each: the one before was called off.
      _quitTold = false;
      _tellQuit();
      final (places, drafts) = await (
        _busyPlaces(),
        _takeCodexDrafts(widget.controller.snapshot?.agentRows ?? const []),
      ).wait;
      if (!mounted) return null;
      final words = AppLocalizations.of(context)!;
      // A new tracker item written and not made is not named: it waits on
      // the disk with its tab, as a task's comment does (the owner's task
      // 336, after task 209).
      final unsent = drafts.lost;
      _quitDrafts = drafts.kept;
      _quitAsked = QuitAsk(places: places, unsent: unsent);
      return quitQuestion(words, [
        for (final place in places)
          for (final program in place.programs)
            (agent: place.name, program: program),
      ], unsent: unsent);
    }
    // Cmd-Q, once the question above has something to ask: the plaque over
    // the centre, answered when the owner chooses. The window stays his
    // meanwhile; see [QuitPlaque].
    if (call.method == 'quitAsk') {
      final ask = _quitAsked;
      if (ask == null || !mounted) return false;
      _quitPlacesWatch?.cancel();
      _quitPlacesWatch = Timer.periodic(_quitPlacesEvery, (_) {
        unawaited(_refreshQuitPlaces());
      });
      final quit = await _quitAsking.open(ask);
      _quitPlacesWatch?.cancel();
      _quitPlacesWatch = null;
      _quitAsked = null;
      // The window was the owner's while the plaque waited: what he typed
      // into codex meanwhile is taken anew. A window that does not hand its
      // draft over now keeps the one taken at the question.
      if (quit && mounted) {
        final (:kept, lost: _) = await _takeCodexDrafts(
          widget.controller.snapshot?.agentRows ?? const [],
        );
        _quitDrafts = {..._quitDrafts, ...kept};
      }
      return quit;
    }
    // ⌘T and «File → New Terminal».
    if (call.method == 'newTerminal') {
      act(const Act(OwnerAction.terminalNew, by: ActBy.menu));
      _openTerminal();
      return null;
    }
    final arguments = call.arguments;
    // «Tools → Claude and Codex Versions…» says the bundle's script.
    if (call.method == 'agentVersions') {
      final script = arguments is Map ? arguments['script'] : null;
      if (script is String && script.isNotEmpty) {
        act(
          const Act(
            OwnerAction.menuPress,
            by: ActBy.menu,
            what: ActOf.agentVersions,
          ),
        );
        _runTool(script);
      }
      return null;
    }
    // «File → New Session…» says nothing more; a recent folder of the menu
    // says its path.
    if (call.method == 'newSession') {
      final folder = arguments is Map ? arguments['folder'] : null;
      act(
        Act(
          OwnerAction.sessionNew,
          by: ActBy.menu,
          what: folder is String ? ActOf.recentFolder : null,
        ),
      );
      _startNewSession(
        folder is String
            ? NewSessionInFolder(folder)
            : const NewSessionAtHome(),
      );
      return null;
    }
    if (arguments is! Map) return null;
    // Files dragged from the Finder and let go over the window.
    if (call.method == 'dropFiles') {
      final paths = arguments['paths'];
      final x = arguments['x'];
      final y = arguments['y'];
      if (paths is List && x is num && y is num) {
        FileDrop.drop([
          for (final path in paths)
            if (path is String) path,
        ], Offset(x.toDouble(), y.toDouble()));
      }
      return null;
    }
    switch (call.method) {
      case 'openSection':
        // A section or a place this build has no case for is nothing rather
        // than a crash: the host and this side are versioned together, but
        // they are not the same program.
        final section = enumFromWireName(
          arguments['section'],
          DashboardSection.values,
        );
        final anchor = enumFromWireName(
          arguments['anchor'],
          DashboardAnchor.values,
        );
        final folder = arguments['folder'];
        final session = arguments['session'];
        // ⌘, as well as ⌘1–⌘3: the owner's word of 2026-11-01, «кнопка
        // Cmd+, пусть возвращает обратно в сессию при повторном нажатии как
        // Cmd+1/2/3».
        final byMenu = arguments['by'] == 'viewMenu';
        if (section != null) {
          act(
            Act(
              OwnerAction.pageOpen,
              by: byMenu ? ActBy.menu : ActBy.banner,
              what: section,
              to: anchor,
            ),
          );
        }
        if (section != null && byMenu) {
          _pagePressed(section);
        } else if (section != null) {
          _pageItself(section);
          widget.controller.openSection(
            section,
            anchor: anchor,
            folder: folder is String ? folder : null,
            session: session is String ? session : null,
          );
        }
      case 'toggleTab':
        // A tab this build lacks changes nothing, nor does a panel of the
        // owner's deleted or hidden since the menu was told of it.
        final tab = sidePanelNamed(arguments['tab']);
        final layout = widget.window.layout;
        if (tab is PanelTab || layout.panelsHere.contains(tab)) {
          final memory = layout.memoryHere;
          act(
            Act(
              OwnerAction.panelTabPress,
              by: ActBy.menu,
              what: panelAct(tab),
              on: memory.folded || memory.tab != tab,
            ),
          );
          _toggleTab(tab!);
        }
      case 'toggleSignMotion':
        act(
          Act(
            OwnerAction.settingChange,
            by: ActBy.menu,
            what: ActOf.signMotion,
            on: !widget.window.layout.signsMove,
          ),
        );
        widget.window.toggleSignMotion();
      case 'setSignStyle':
        // A word this build lacks changes nothing.
        final style = enumFromWireName(arguments['style'], SignStyle.values);
        if (style != null) {
          act(
            Act(
              OwnerAction.settingChange,
              by: ActBy.menu,
              what: ActOf.signStyle,
              to: style,
            ),
          );
          widget.window.setSignStyle(style);
        }
      case 'edit':
        // «Edit» in the menu bar: see [editFromMenu].
        final action = arguments['action'];
        if (action is String) {
          if (EditCommand.values.asNameMap()[action] case final command?) {
            act(Act(OwnerAction.editCommand, by: ActBy.menu, what: command));
          }
          editFromMenu(action);
        }
      case 'openInEditor':
        // «File → Open in Code Editor», ⌘O: the folder of the session or of
        // the project in the centre, as </> in its card or on its page opens
        // it.
        if (_centreFolder case final folder?) {
          act(const Act(OwnerAction.folderEdit, by: ActBy.menu));
          unawaited(_host.openInEditor(context, folder));
        }
      case 'removeTracker':
        // «Tools → Delete the Tracker of …».
        act(
          const Act(
            OwnerAction.trackerPress,
            by: ActBy.menu,
            what: ActOf.removeTracker,
          ),
        );
        unawaited(_removeTracker());
      case 'revealFolder':
        // «File → Show in Finder», ⌥⌘R where no terminal took the keys.
        if (_centreFolder case final folder?) {
          act(const Act(OwnerAction.folderReveal, by: ActBy.menu));
          _host.revealFolder(folder);
        }
      case 'toggleHistory':
        // «View → Conversation», ⌘Y: History's tab shown, and the console's
        // from it (the owner's task 74, 2026-12-03); over a file shown,
        // History's, as a press on its tab does. Each session's its own.
        // ⌥⌘Y showed and put away History's drawer under the console, and
        // ⌘Y turned it between there and over the whole console, till «убери
        // Беседу из Консоли» (the owner, 2026-12-04).
        final key = centreTabsKey(widget.controller, widget.consoles);
        final drawer = widget.window.historyDrawerOf(key);
        final file = key == null
            ? null
            : widget.window.layout.fileTabs[key]?.shown;
        final full = file != null || !drawer.full;
        act(Act(OwnerAction.conversationToggle, by: ActBy.menu, on: full));
        widget.window.setHistoryDrawerOf(
          key,
          drawer.copyWith(full: full),
          turned: true,
        );
        if (key != null && file != null) {
          widget.window.showFileTab(key, null);
        }
      case 'toggleBottomTerminal':
        // «View → Terminal», ⌘J: the shown console's view has the toggle,
        // and over a page there is none.
        widget.consoles.bottomToggle?.call();
      case 'windowInSight':
        if (arguments['shown'] case final bool shown) {
          _windowInSight.value = shown;
        }
      case 'windowResized':
        // Linux: the runner's word of the size, kept for the next launch;
        // the Mac keeps its own frame.
        if ((arguments['width'], arguments['height']) case (
          final num width,
          final num height,
        )) {
          unawaited(
            NativeControl.linux?.rememberWindowSize(
              width.toDouble(),
              height.toDouble(),
              maximized: arguments['maximized'] == true,
            ),
          );
        }
      case 'windowFocus':
        // Linux: the window took the keys or lost them.
        if (arguments['focused'] case final bool focused) {
          _focused = focused;
          _tellTerminals();
        }
      case 'ownerTerminalChanged':
        final tty = arguments['tty'];
        await widget.controller.reportOwnerTerminal(tty is String ? tty : null);
      case 'openConsole':
        // A banner of a job no terminal shows. The job came back through the
        // notification centre, and the host checks its shape too.
        final job = arguments['job'];
        if (job is! String) return false;
        // A foreign one opens as a press on its row opens it, once the owner
        // has said it may become Saqlume's, and closes again if the helper
        // refuses the mark. The banner is taken at once: the host waits for
        // no answer, and the question waits for the owner.
        final row = widget.controller.agentRows
            .where((row) => row.jobId == job)
            .firstOrNull;
        act(Act(OwnerAction.sessionOpen, by: ActBy.banner, session: row));
        // A row still naming a terminal gone to another job's console has
        // none, and asks as one with none does.
        final terminalGone =
            row != null && terminalGoneTo(row, _host.showsAnotherJob);
        if (row != null && asksBeforeShowing(row, terminalGone: terminalGone)) {
          unawaited(
            adoptSession(
              context,
              widget.controller,
              row,
              show: () => _host.openConsole(job),
              takeBack: () => _host.closeConsoleShowing(job),
              showsAnotherJob: _host.showsAnotherJob,
            ),
          );
          return true;
        }
        return _host.openConsole(job);
      case 'showConsole':
        // A banner of a session in a console, or the host raising the
        // owner's terminal again: its console comes into the centre. A codex
        // in a terminal of the window brings that terminal.
        // The session itself, not a file over it: the owner asked for it by
        // name, and the host takes him for there (the second review of task
        // 18), as a banner shows a page itself (task 77).
        final tty = arguments['tty'];
        act(
          Act(
            OwnerAction.sessionOpen,
            by: ActBy.banner,
            session: tty is! String
                ? null
                : widget.controller.agentRows
                      .where((row) => row.tty == tty)
                      .firstOrNull,
          ),
        );
        if (tty is! String ||
            !(_host.showConsoleOn(tty) || _host.showTerminalOn(tty))) {
          return false;
        }
        final key = centreTabsKey(widget.controller, widget.consoles);
        if (key != null && widget.window.layout.fileTabs[key]?.shown != null) {
          widget.window.showFileTab(key, null);
        }
        return true;
      case 'openSession':
        // A banner of a codex thread no window shows: what a press on its
        // row does, asking first when it is foreign.
        final session = arguments['session'];
        act(
          Act(
            OwnerAction.sessionOpen,
            by: ActBy.banner,
            row: session is String ? session : null,
          ),
        );
        return _openSessionRow(session);
      case 'openItem':
        // A banner of a tracker's task (task 72): what a press on its row
        // does, the holding session's Conversation first (task 238,
        // requirement 11). A path of another shape is nothing.
        final item = arguments['item'];
        if (item is String) {
          if (trackerTabOf(item) case (:final project, :final ref)) {
            widget.links.pressItem?.call(project, ref, by: ActBy.banner);
          }
        }
      case 'keyboardLayouts':
        // Plasma switched its layout or changed the list (task 410): the
        // html tab's page types in it.
        LinuxPages.shared.keyboardChanged(arguments);
      case 'bannerPressed':
        // A press on a banner in Plasma's centre (task 112): the runner
        // names it by the server's number. Its places are tried in the
        // Mac's host's order, a call answering false passing on to the next;
        // true has the runner raise the window with the press's token. A
        // button leaves the window where it is.
        final number = arguments['id'];
        final action = arguments['action'];
        final press = number is int && action is String
            ? NativeControl.linux?.banners.pressed(number, action)
            : null;
        if (press == null) return false;
        if (press.button case final button?) {
          await _answerTheHost(
            MethodCall('pressBannerButton', {'id': press.id, 'button': button}),
          );
          return false;
        }
        for (final (method, place) in press.places) {
          if (await _answerTheHost(MethodCall(method, place)) != false) break;
        }
        return true;
      case 'bannerClosed':
        // The server closed a banner: pressed, cleared or taken away.
        final number = arguments['id'];
        if (number is int) NativeControl.linux?.banners.closed(number);
      case 'pressBannerButton':
        // A button of a banner, which leaves the window where it is (task
        // 152).
        final id = arguments['id'];
        final button = arguments['button'];
        if (id is String && button is String) {
          act(const Act(OwnerAction.bannerPress, by: ActBy.banner));
          unawaited(widget.controller.pressBannerButton(id, button));
        }
      case 'answerConsent':
        // A button of the panel in the corner of the screen, which the host
        // shows for the plaque while the window is hidden. Answered as the
        // plaque's own buttons answer; a session no longer waiting is not.
        // A host before «Allow this session» sends no `forSession`.
        final sessionId = arguments['sessionId'];
        final allow = arguments['allow'];
        final remember = arguments['remember'];
        final forSession = arguments['forSession'] ?? false;
        if (sessionId is String &&
            allow is bool &&
            remember is bool &&
            forSession is bool) {
          answerConsent(
            widget.controller,
            sessionId,
            allow: allow,
            remember: remember,
            forSession: forSession,
            by: ActBy.banner,
          );
        }
      case 'openConsentSession':
        // A press on that panel outside its tick and buttons: the host has
        // shown the window, and the session opens as from the plaque.
        final sessionId = arguments['sessionId'];
        if (sessionId is String) {
          openConsentSession(
            widget.controller,
            _host,
            sessionId,
            by: ActBy.banner,
          );
        }
      case 'windowState':
        // The window went into the Dock, to the full screen or out of sight,
        // or came back: the host's word alone, for AppKit's own buttons and
        // keys do it.
        final state = enumFromWireName(arguments['state'], WindowChange.values);
        if (state != null) act(Act(OwnerAction.windowState, what: state));
      case 'menuPress':
        // An item of the menu bar the host answers by itself.
        final item = enumFromWireName(arguments['item'], HostMenuItem.values);
        if (item != null) {
          act(Act(OwnerAction.menuPress, by: ActBy.menu, what: item));
        }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // The sides keep the panel's small type; the centre has the dashboard's.
    final sides = measuredTheme(
      context,
      Theme.of(context).brightness == Brightness.dark
          ? saqlumeDarkTheme
          : saqlumeTheme,
    );
    // Control-Tab wherever the keys are; a console asks for it itself.
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.tab, control: true):
            TurnCentreIntent(back: false),
        SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true):
            TurnCentreIntent(back: true),
      },
      child: Actions(
        actions: {TurnCentreIntent: _turn},
        child: SessionSectionsScope(
          notifier: _sections,
          // The consoles' font as chosen in Settings, for every console,
          // terminal and markdown grid below.
          child: ListenableBuilder(
            listenable: widget.window,
            builder: (context, child) => ConsoleFont(
              style: consoleTextStyleFor(
                widget.window.layout.consoleFont,
                weight: widget.window.layout.consoleWeight,
                bold: widget.window.layout.consoleBold,
                size: widget.window.layout.values[WindowNumber.consoleFontSize],
              ),
              child: child!,
            ),
            // The list of Control-Tab's round over everything, while
            // Control is held ([StopSwitcher]).
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (NativeControl.linux case final linux?)
                  Column(
                    children: [
                      Theme(
                        data: sides,
                        child: LinuxMenuBar(
                          menu: linux.menu,
                          onCommand: _menuCommand,
                          versionsScript: _versionsScript,
                        ),
                      ),
                      Expanded(child: _scaffold(context, sides)),
                    ],
                  )
                else
                  _scaffold(context, sides),
                if (_switcherShown)
                  Theme(
                    data: sides,
                    child: Builder(
                      builder: (context) => StopSwitcher(
                        rows: _switcherRows(context),
                        at: _recent.at,
                        onPick: _pickStop,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The row [key] on its Conversation, as a press on its tab puts it: a
  /// holder's ▶ shows its session there (task 157).
  void _showConversationOf(String key) {
    widget.window.setHistoryDrawerOf(
      key,
      widget.window.historyDrawerOf(key).copyWith(full: true),
      turned: true,
    );
    widget.window.showFileTab(key, null);
  }

  /// What a press on the row of the session [id] does, asking first when it
  /// is foreign; the overview when the panel has no such row. Says whether
  /// the row was there.
  bool _openSessionRow(Object? id) {
    final row = widget.controller.agentRows
        .where((row) => row.id == id)
        .firstOrNull;
    if (row == null) {
      widget.controller.openSection(DashboardSection.overview);
      return false;
    }
    unawaited(
      openSession(
        _host,
        row,
        consoleTerminals: widget.controller.consoleTerminals,
        windowTerminals: widget.controller.windowTerminals,
        adopt: (row, {show, takeBack}) => adoptSession(
          context,
          widget.controller,
          row,
          show: show,
          takeBack: takeBack,
          showsAnotherJob: _host.showsAnotherJob,
        ),
      ),
    );
    return true;
  }

  Widget _scaffold(BuildContext context, ThemeData sides) {
    return Scaffold(
      body: Column(
        children: [
          Expanded(child: _areas(sides)),
          // Under every area, the panels' and the tab buttons' too, in the
          // panels' theme: see [WindowStatusBar].
          Theme(
            data: sides,
            // The card over the session's name on the line is its row's,
            // buttons and all, made here as the panel makes them: «сделай
            // так же, как с трекером» (the owner's task 74, 2026-12-04).
            child: SessionHeldCards(
              controller: widget.controller,
              host: _host,
              child: WindowStatusBar(
                controller: widget.controller,
                conductor: widget.consoles,
                window: widget.window,
                onSession: _openSessionRow,
                onPage: (section) {
                  _pageItself(section);
                  widget.controller.openSection(section);
                },
                saving: widget.trackerSaving,
                repository: _repository,
                // The line over it is the panels' dividers' own, as a
                // [VerticalDivider] draws it in the window's theme: «полосу
                // разделитель сделай цветом как разделитель у панели» (the
                // owner, 2026-11-11).
                rule:
                    DividerTheme.of(context).color ??
                    Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The window's areas side by side: the Agents panel, the centre, the
  /// right panel and the column of tab buttons, with the dividers between.
  Widget _areas(ThemeData sides) {
    return ListenableBuilder(
      listenable: widget.window,
      builder: (context, centre) => LayoutBuilder(
        builder: (context, constraints) {
          final layout = widget.window.layout;
          final memory = layout.memoryHere;
          // Never narrower than the areas need. The host keeps the window
          // at least this wide, but not for the frames before it has: a
          // frame restored from a wider screen, a side unfolded at the edge
          // of one. There the row is laid out at its minimum and clipped,
          // rather than overflowing.
          final width = math.max(
            constraints.maxWidth,
            layout.leastDrawnWidth(),
          );
          final widths = layout.fittedWidths(width);
          Widget side(WindowSide which, double drawn, Widget child) => SizedBox(
            key: Key('window-${which.name}'),
            width: drawn,
            child: Theme(data: sides, child: child),
          );
          final row = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widths.left > 0) ...[
                side(
                  WindowSide.left,
                  widths.left,
                  _menuOver(null, _blocks(WindowSide.left, layout)),
                ),
                const _DividerLine(key: Key('divider-left-line')),
              ],
              Expanded(
                key: const Key('window-centre'),
                child: ConsoleWidth(
                  width: layout.changesAt == null
                      ? null
                      : layout.consoleWidth(width),
                  child: centre!,
                ),
              ),
              if (widths.right > 0) ...[
                const _DividerLine(key: Key('divider-right-line')),
                side(
                  WindowSide.right,
                  widths.right,
                  _menuOver(
                    memory.tab,
                    enabled: layout.takesBlocks(memory.tab),
                    _rightPanel(layout, memory.tab),
                  ),
                ),
              ],
              // At the window's right edge always, the panel folded or
              // not, as VS Code's.
              Theme(
                data: sides,
                child: _rail(
                  (counts) => RailMenu(
                    window: widget.window,
                    builder: (onMenu) => TabRail(
                      counts: counts,
                      tabs: [
                        ...layout.panelsHere,
                        if (layout.changesAt != null) PanelTab.changes,
                      ],
                      own: layout.own,
                      onMenu: onMenu,
                      onMove: widget.window.movePanel,
                      open: memory.folded ? null : memory.tab,
                      // As its key does, keys and all.
                      onPress: _toggleTab,
                      panelColour: sides.colorScheme.surface,
                      // Last in the tab, the tab opened. Not the one it
                      // stands in: a button says «to that tab», and there it
                      // is already.
                      onDropBlock: (carried, tab) => widget.window.sendBlock(
                        carried.kind,
                        from: carried.from,
                        to: tab,
                      ),
                      takesBlock: (carried, tab) {
                        final now = widget.window.layout;
                        return carried.from != tab &&
                            !identical(
                              now.sent(
                                carried.kind,
                                from: carried.from,
                                to: tab,
                              ),
                              now,
                            );
                      },
                      shut: layout.shut,
                      // Opened, never folded: folding the panel under the hand
                      // would leave the block nowhere to go.
                      onSpring: widget.window.openTab,
                    ),
                  ),
                ),
              ),
            ],
          );
          // The grips lie over the lines, half on either neighbour: the row
          // gives a divider its line and nothing more.
          Widget grip(double line, Widget divider) => Positioned(
            left:
                line +
                (WindowLayout.dividerWidth - WindowLayout.dividerGrip) / 2,
            top: 0,
            bottom: 0,
            width: WindowLayout.dividerGrip,
            child: divider,
          );
          // One cell of the consoles' font: a divider stops where the
          // centre holds whole columns of it.
          final column = consoleCell(style: ConsoleFont.of(context)).width;
          final gripped = Stack(
            fit: StackFit.expand,
            children: [
              row,
              if (widths.left > 0)
                grip(
                  widths.left,
                  SideDivider(
                    key: const Key('divider-left'),
                    width: widths.left,
                    widensRightward: true,
                    onResize: (drawn) => widget.window.resize(
                      WindowSide.left,
                      drawn,
                      windowWidth: width,
                      column: column,
                    ),
                    onEnd: () => _resized(WindowSide.left),
                  ),
                ),
              if (widths.right > 0)
                grip(
                  width -
                      tabRailWidth -
                      widths.right -
                      WindowLayout.dividerWidth,
                  SideDivider(
                    key: const Key('divider-right'),
                    width: widths.right,
                    widensRightward: false,
                    onResize: (drawn) => widget.window.resize(
                      WindowSide.right,
                      drawn,
                      windowWidth: width,
                      column: column,
                    ),
                    onEnd: () => _resized(WindowSide.right),
                  ),
                ),
            ],
          );
          return width == constraints.maxWidth
              ? gripped
              : ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: width,
                    maxWidth: width,
                    child: gripped,
                  ),
                );
        },
      ),
      // Built once, outside the builder: a divider dragged notifies on every
      // move of the pointer, and the Overview folds up to a day of samples
      // each time it is built. The centre listens to what it shows itself.
      child: _withBlockColours(
        CentrePages(
          controller: widget.controller,
          window: widget.window,
          conductor: widget.consoles,
          links: widget.links,
          bottoms: widget.bottoms,
          shownProject: widget.shownProject,
          watchedFiles: widget.watchedFiles,
          tracker: _tracker,
          launches: widget.launches,
          chooseFolder: widget.chooseFolder,
          host: _host,
          windowInSight: _windowInSight,
          quitAsking: _quitAsking,
          onQuitGo: _goToQuitPlace,
          ender: _ender,
          wayBack: _wayBack,
        ),
      ),
    );
  }

  /// The menu of the blocks over the panel [tab], the left side for null.
  Widget _menuOver(SidePanel? tab, Widget child, {bool enabled = true}) =>
      PanelBlocksMenu(
        panel: tab,
        window: widget.window,
        enabled: enabled,
        idle: (kind) => !blockShows(
          widget.controller,
          kind,
          mainBeside:
              kind == CompactBlockKind.mainFiles &&
              mainFilesBeside(_git, widget.shownProject, widget.controller),
        ),
        idleTold: Listenable.merge([
          widget.controller,
          widget.shownProject,
          _git,
        ]),
        child: child,
      );

  /// The right panel with [tab] open: its title first, over what stands above
  /// the blocks.
  Widget _rightPanel(WindowLayout layout, SidePanel tab) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PanelTitle(
        name: panelName(AppLocalizations.of(context)!, tab, layout.own),
        menu: layout.takesBlocks(tab),
      ),
      if (tab == PanelTab.health)
        if (_oldVersions() case final strip?) NoPanelMenu(child: strip),
      if (tab case final PanelTab tab
          when tab == PanelTab.tracker ||
              tab == PanelTab.routines ||
              tab == PanelTab.queues)
        NoPanelMenu(child: _saidOver(tab)),
      Expanded(
        child: switch (tab) {
          PanelTab.changes => _changesList(),
          PanelTab.source when !layout.takesBlocks(PanelTab.source) =>
            SourceTabOffer(
              shown: widget.shownProject,
              controller: widget.controller,
              tracker: _tracker,
              repository: _repository,
            ),
          PanelTab.routines when !layout.takesBlocks(PanelTab.routines) =>
            RoutinesTabOffer(
              shown: widget.shownProject,
              tracker: _tracker,
              links: widget.links,
            ),
          _ when !layout.takesBlocks(tab) => TrackerTabOffer(
            shown: widget.shownProject,
            window: widget.window,
            tracker: _tracker,
          ),
          _ => _blocks(WindowSide.right, layout, tab: tab),
        },
      ),
    ],
  );

  /// The blocks' colours over [centre] too: a tracker item's tab, and the
  /// lines of its page, wear the colour of the block the item stands in
  /// (task 238, requirement 12). The centre is not built again for a change
  /// of them; what wears them asks, as in the panels ([_blocks]).
  Widget _withBlockColours(Widget centre) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.window,
      widget.controller,
      widget.consoles,
    ]),
    builder: (context, centre) => BlockColoursScope(
      chosen: widget.window.layout.blockColours,
      onChoose: widget.window.setBlockColour,
      session: sessionInCentre(widget.controller, widget.consoles)?.id,
      machine: machineHue(widget.controller.machineAppearance),
      child: centre!,
    ),
    child: centre,
  );

  /// The list of the changes the centre shows (task 483), on the centre's
  /// own books. A session's comments get another book as its changes are
  /// begun anew: the centre is asked again whenever the changes tell.
  Widget _changesList() {
    final shown = widget.links.changesShown?.call();
    if (shown == null) return const SizedBox.shrink();
    return ListenableBuilder(
      key: ObjectKey(shown.book),
      // The tracker names the stages of the stretches.
      listenable: Listenable.merge([
        shown.book,
        _tracker,
        widget.links.openFilesChanged,
      ]),
      builder: (context, _) {
        final now = widget.links.changesShown?.call();
        return now == null || !identical(now.book, shown.book)
            ? const SizedBox.shrink()
            : ChangesSide(
                book: now.book,
                comments: now.comments,
                stageName: now.stageName,
                onTask: now.onTask,
              );
      },
    );
  }

  /// The blocks of [side]: on the right, those of the open [tab].
  Widget _blocks(WindowSide side, WindowLayout layout, {SidePanel? tab}) {
    final blocks = layout.blocksOn(tab);
    final panel = CompactPanel(
      key: ValueKey(side),
      controller: widget.controller,
      host: _host,
      blocks: [
        // Always first on the left and nowhere else: hiding the agents is
        // folding the side they are on.
        if (side == WindowSide.left) CompactBlockKind.agents,
        ...blocks,
      ],
      chartRows: layout.chartRows,
      // The agents get none whatever this says: `CompactPanel` leaves them
      // out.
      blockMenu: (kind, {extra = const []}) => BlockMenuButton(
        kind: kind,
        panel: tab,
        window: widget.window,
        extra: extra,
      ),
      // Either side takes a block carried from either: the owner's word of
      // 2026-11-01, «перенос блоков панели мышкой». The right one puts it in
      // the tab it shows.
      carry: BlockCarry(
        onDrop: (carried, at) => widget.window.carryBlock(
          carried.kind,
          from: carried.from,
          to: tab,
          beside: at.beside,
          before: at.before,
        ),
        fits: (carried, at) {
          final now = widget.window.layout;
          final put = now.carried(
            carried.kind,
            from: carried.from,
            to: tab,
            beside: at.beside,
            before: at.before,
          );
          return !identical(put, now);
        },
      ),
      side: side,
      tab: tab,
      sources: (
        shown: widget.shownProject,
        window: widget.window,
        untrack: widget.untrack,
        links: widget.links,
        git: _git,
        repository: _repository,
        tracker: _tracker,
        routineTerminals: _routineTerminals,
      ),
    );
    // The blocks' colours, the session whose colour a block may wear: the
    // one the centre shows, as the status bar names it, and the machine's
    // colour by the incidents open. The panel is not built again for a
    // change of any; what wears them asks.
    return ListenableBuilder(
      listenable: Listenable.merge([widget.controller, widget.consoles]),
      builder: (context, panel) => BlockColoursScope(
        chosen: layout.blockColours,
        onChoose: widget.window.setBlockColour,
        session: sessionInCentre(widget.controller, widget.consoles)?.id,
        machine: machineHue(widget.controller.machineAppearance),
        child: panel!,
      ),
      child: panel,
    );
  }
}

/// What a divider draws in the row: its line, the whole of its width there.
/// The [SideDivider] the pointer takes lies over it.
class _DividerLine extends StatelessWidget {
  const _DividerLine({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: WindowLayout.dividerWidth,
    // The quieter line it always had, not the rule of the theme's menus.
    child: VerticalDivider(
      width: WindowLayout.dividerWidth,
      color: Theme.of(context).colorScheme.outlineVariant,
    ),
  );
}

/// [word] as one word for a POSIX shell: in single quotes, a quote inside it
/// closed, escaped and opened again. A bundle's path may hold a space.
String _shellQuoted(String word) => "'${word.replaceAll("'", r"'\''")}'";
