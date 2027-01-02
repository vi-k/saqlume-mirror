import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, mapEquals, setEquals;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../agents/desk/capture_book.dart';
import '../agents/desk/privacy_prompt.dart';
import '../agents/desk/run_book.dart';
import '../console/claude_theme.dart';
import '../console/console_launch.dart';
import '../console/console_link.dart' show homeAsTilde;
import '../console/terminal_row.dart';
import '../core/ipc/helper_client.dart';
import '../core/ipc/protocol_codec.dart';
import '../core/ipc/routine_calls.dart';
import '../core/made_up_history.dart';
import '../core/mcp/claude_mcp_registration.dart';
import '../core/model/adb_facts.dart';
import '../core/model/agent_session.dart';
import '../core/model/binding_challenge.dart';
import '../core/model/conversation.dart';
import '../core/model/device_lease.dart';
import '../core/model/device_row_kind.dart';
import '../core/model/diagnostics.dart';
import '../core/model/helper_numbers.dart';
import '../core/model/helper_setting.dart';
import '../core/model/history_page.dart';
import '../core/model/hook_state.dart';
import '../core/model/host_sample.dart';
import '../core/model/host_series.dart';
import '../core/model/incident.dart';
import '../core/model/ios_facts.dart';
import '../core/model/lid_display_state.dart';
import '../core/model/limit_call.dart';
import '../core/model/load_desk.dart';
import '../core/model/load_pause.dart';
import '../core/model/machine_load.dart';
import '../core/model/outside_queue.dart';
import '../core/model/own_rules.dart';
import '../core/model/pending_picker.dart';
import '../core/model/project_queue.dart';
import '../core/model/routine_event.dart';
import '../core/model/rule_catalogue.dart';
import '../core/model/setting_ask.dart';
import '../core/model/settings.dart';
import '../core/model/settings_problems.dart';
import '../core/model/snapshot.dart';
import '../core/model/stop.dart';
import '../core/model/telegram_channel_state.dart';
import '../core/model/uninstall_plan.dart';
import '../core/model/updates.dart';
import '../core/model/window_values.dart';
import '../core/native/native_control.dart';
import '../core/platform/linux_host.dart';
import '../core/platform/places.dart';
import '../core/platform/platform_keys.dart';
import '../core/platform/system_parts.dart';
import '../l10n/app_localizations.dart';
import '../launch/launching_row.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_review_bar.dart' show trackerReviewOutsWords;
import '../tracker/tracker_routine_words.dart' show routineOutcomeWords;
import 'conversation_reader.dart';
import 'dashboard_section.dart';
import 'fallback_agents.dart';
import 'formatting.dart';
import 'helper_absence_said.dart';
import 'load_desk_presses.dart';
import 'load_memory.dart';
import 'outside_queues.dart';
import 'phrases.dart';

/// Everything the windows read, and the only thing that talks to the helper.
///
/// It owns no monitoring and computes no state of its own: the snapshot is
/// whatever the helper last published, and every command is a helper request. A
/// failed command leaves the last snapshot alone — a dashboard that blanks out
/// because a button failed is less honest than one showing data it admits is
/// old.
/// Calls [tick] every [period] until the returned handle is called.
///
/// A function rather than a `Timer` so a case can hold the beat in its hand:
/// the thing being tested is what a beat does, not that `Timer` keeps time.
typedef Ticker = void Function() Function(
  Duration period,
  void Function() tick,
);

/// What a press on a project's queue could not do, and whose queue it is.
typedef QueueProblem = ({String project, String said});

/// What the session holding a phone was told when the owner took the phone
/// or asked for it back: the [notice] for the panel to type, and whose box
/// the helper left it in ([to]), for the panel to take it out of first with
/// `takeLeaseNotice`. No [to] from a helper that does not say; its
/// process, when the lease named one (task 179).
typedef LeaseTold = ({
  String notice,
  ({String vendor, String sessionId, TrackerProcess? process})? to,
});

/// What the helper's description of the rules goes by.
typedef _RuleSettings = ({
  Map<String, String> grades,
  Duration repeat,
  Duration lid,
  int charge,
  Map<String, int> numbers,
});

/// The beat the application keeps time by, for what it hands in by name.
const Ticker realTicker = _realTicker;

void Function() _realTicker(Duration period, void Function() tick) {
  final timer = Timer.periodic(period, (_) => tick());
  return timer.cancel;
}

final class AppController extends ChangeNotifier {
  factory AppController({
    required HelperClient client,
    NativeControl nativeControl = const NativeControl(),
    DateTime Function() clock = DateTime.now,
    Duration helperStartDeadline = const Duration(seconds: 15),
    Duration staleGrace = defaultStaleGrace,
    Duration chartSpan = const Duration(hours: 24),
    bool speaksToHost = true,
    Ticker ticker = _realTicker,
    Ticker? silenceBeat,
    String? appVersion,
    DashboardSection section = DashboardSection.overview,
    String? centreJob,
    String? centreProject,
    FallbackAgents? fallback,
    RunBook? runs,
    OutsideQueues? outside,
    CaptureBook? captures,
    PrivacyPromptBook? privacyPrompts,
    ClaudeMcpRegistration? claudeMcp,
    ClaudeThemeShelf? claudeThemes,
    Future<String?> Function()? findCodex,
    ValueListenable<WindowValues>? values,
    void Function(String line)? note,
  }) => AppController._(
    client,
    nativeControl,
    clock,
    helperStartDeadline,
    staleGrace,
    chartSpan,
    speaksToHost,
    ticker,
    silenceBeat,
    appVersion,
    section,
    isJobName(centreJob) ? centreJob : null,
    // A project's page only where nothing else of the centre was kept.
    !isJobName(centreJob) && centreProject != null && centreProject.isNotEmpty
        ? centreProject
        : null,
    fallback,
    runs,
    outside,
    captures,
    privacyPrompts,
    claudeMcp,
    claudeThemes,
    findCodex,
    values,
    note,
  );

  AppController._(
    this._client,
    this._native,
    this._clock,
    this._helperStartDeadline,
    this._staleGrace,
    this.chartSpan,
    this.speaksToHost,
    this._ticker,
    this._silenceBeatTicker,
    this.appVersion,
    this._section,
    this._centreJob,
    this._centreProject,
    this._fallback,
    this.runs,
    this.outside,
    this.captures,
    this.privacyPrompts,
    this._claudeMcp,
    this.claudeThemes,
    this._findCodex,
    this._values,
    this._note,
  ) {
    _glanceAsked = glanceSpan;
    _values?.addListener(_valuesChanged);
    _fallback?.addListener(_notify);
    outside?.addListener(_notify);
    // Only the window that reads the registration knows why no helper
    // answers; another one sharing the client would only say «lost».
    if (speaksToHost) _client.absence = _helperAbsence;
  }

  /// Why no helper answers, by the registration (task 429). «Lost» while a
  /// registration is under way: the helper is coming, and a refusal meanwhile
  /// is the old one, not «press Register».
  HelperAbsence _helperAbsence() {
    if (_registeringHelper) return HelperAbsence.lost;
    return switch (_helperRegistration) {
      NativeServiceStatus.notRegistered ||
      NativeServiceStatus.withdrawn => HelperAbsence.withdrawn,
      NativeServiceStatus.requiresApproval => HelperAbsence.awaitsApproval,
      NativeServiceStatus.notFound => HelperAbsence.missing,
      NativeServiceStatus.unknown => HelperAbsence.unreadable,
      NativeServiceStatus.enabled || null => HelperAbsence.lost,
    };
  }

  /// Which release this application is, when it could read its own bundle.
  ///
  /// Compared with what the helper says in the handshake, and nothing else: a
  /// helper of another release is one a reinstall left registered against a
  /// bundle that is gone.
  final String? appVersion;

  /// The commands agents asked the window to run, and nothing where the
  /// window runs none (the app's own tests). Told on every snapshot which
  /// sessions are still there and what the owner's setting is: see
  /// [RunBook.sessionsLeft] and [RunBook.followPolicy].
  final RunBook? runs;

  /// Asks the commands of the queues shown and not kept (task 604), and nothing
  /// where the window runs none.
  final OutsideQueues? outside;

  /// The pictures agents asked for under «ask», waiting for the owner on the
  /// same plaque as the runs, and nothing where the window takes none. Told
  /// on every snapshot as [runs] is: see [CaptureBook.sessionsLeft] and
  /// [CaptureBook.followPolicy].
  final CaptureBook? captures;

  /// The prompts macOS shows in Saqlume's name about a command, on the same
  /// plaque, ahead of what agents ask; nothing where the window hears of
  /// none. See [PrivacyPromptBook].
  final PrivacyPromptBook? privacyPrompts;

  /// What starts and ends a periodic run's session when the helper asks
  /// (task 84): the window sets it while it is up.
  RoutineCalls? routineCalls;

  /// Whether the terminal a run of a project's routine goes in, or went, is
  /// before the owner now (task 522): the window sets it while it is up.
  bool Function(String project, String routine, String run)? routineRunSeen;

  /// Saqlume's MCP server in Claude Code's own list, which only Claude Code
  /// writes; nothing where the window runs no `claude` (the app's tests).
  final ClaudeMcpRegistration? _claudeMcp;

  /// Where Codex's program is, looked for as a session would start it and as
  /// the settings say «not found» by; nothing where the window looks for
  /// none (the app's tests), and Codex then counts as there.
  final Future<String?> Function()? _findCodex;

  /// The window's numbers in force; the defaults where nobody hands them in.
  final ValueListenable<WindowValues>? _values;
  WindowValues get _inForce => _values?.value ?? const WindowValues();

  /// The window's log; nothing where nobody keeps one.
  final void Function(String line)? _note;

  /// The [glanceSpan] the side panels' series was last asked for.
  late Duration _glanceAsked;

  void _valuesChanged() {
    if (glanceSpan == _glanceAsked) return;
    _glanceAsked = glanceSpan;
    _notify();
    if (isConnected) unawaited(refreshGlanceSeries());
  }

  /// What the last look for Codex's program said; null until one has.
  bool? _codexFound;

  /// A look for Codex's program under way: one at a time.
  bool _lookingForCodex = false;

  /// Whether any answer about the hooks has come yet: a snapshot before it
  /// has nothing to say the banners by, and would take back those a window
  /// before a restart left in the centre.
  bool _hooksAnswered = false;

  /// Saqlume's theme of Claude Code, which removing saqlume takes away;
  /// none where the window writes none (the app's own tests).
  final ClaudeThemeShelf? claudeThemes;

  final HelperClient _client;

  /// The conversations read, asked of the helper for what is new.
  late final _conversations = ConversationReader(
    (payload) => _client.request<Map<String, Object?>>(
      type: 'describe_conversation',
      payload: payload,
    ),
  );
  final NativeControl _native;
  final DateTime Function() _clock;
  final Ticker _ticker;

  /// Beats while the data on screen is going stale, and only then.
  ///
  /// Nothing else in the window keeps time: every rebuild answers a snapshot,
  /// and a helper that went away publishes none. The age under the numbers
  /// froze at whatever it read when the socket broke, so a dashboard left open
  /// overnight greeted the morning with «just now» over the small hours.
  void Function()? _stopTicking;
  Duration? _tickingEvery;

  /// How long a registration is given to produce a helper that answers.
  ///
  /// Named here rather than written into the wait, the way the client's
  /// reconnection pause is: a case that drives the registration cycle would
  /// otherwise spend half a minute waiting for a helper it never intends to
  /// start.
  final Duration _helperStartDeadline;

  /// How long the helper may be away before the data on screen is called
  /// stale. See [isStale].
  static const defaultStaleGrace = Duration(seconds: 5);

  final Duration _staleGrace;

  /// When the connection last went down, while it stays down; nothing while
  /// the helper answers or before it ever has.
  DateTime? _lostAt;

  /// How long the helper may go without a snapshot before the panel says it
  /// is slow. The same minute the helper's own `helper_stalled` waits for, so
  /// the strip that says it now and the incident that says it afterwards
  /// agree on what a stall is.
  static const helperSlowAfter = Duration(minutes: 1);

  /// How often the silence is counted. A beat that comes much later than
  /// this was a sleep, or the window itself standing still, and counts as at
  /// most [_silenceBeatCap].
  static const _silenceBeat = Duration(seconds: 5);
  static const _silenceBeatCap = Duration(seconds: 15);

  /// What counts the silence, and nothing where nobody asked for it.
  ///
  /// Handed in rather than defaulted: it beats for as long as the helper is
  /// watching, healthy or not, and a widget case with a live periodic timer
  /// fails the binding's «no pending timers» check before its teardown can
  /// dispose the controller. The application hands in [realTicker]; a case
  /// about the strip hands in its own.
  final Ticker? _silenceBeatTicker;

  /// When the last snapshot arrived, by the window's clock.
  DateTime? _heardAt;

  /// How long the helper has said nothing, counted only while the Mac was
  /// awake: a lid shut for an hour is not an hour of silence, and the first
  /// look after it would otherwise say so until the next snapshot.
  Duration _silence = Duration.zero;
  DateTime? _silenceBeatAt;
  void Function()? _stopCountingSilence;

  /// Whether the snapshot in hand came over the connection that stands now.
  /// Subscribing brings none: the helper's next cycle does, and until then
  /// the rows stay as the lost connection left them. Taken down when the
  /// connection goes rather than when it comes back, because the first
  /// snapshot of a new one may be read before the word that it is up.
  bool _heardOverThisConnection = false;

  DashboardSection _section;

  /// Which section the dashboard window is showing.
  ///
  /// The window hands in the page it showed when it was last closed.
  ///
  /// Held here rather than in the page's state because it is no longer only the
  /// page that moves it: the compact panel asks for a section through the host,
  /// and the host has a controller to hand but no widget. Readable outward and
  /// movable only through [openSection], which knows what moving it entails.
  DashboardSection get section => _section;

  /// The project whose page the centre shows over [section], by its folder
  /// as the snapshot writes it; null while it shows anything else. A
  /// console, a terminal, a launch or a page asked for takes its place
  /// (task 41). A tracker item no session holds is a tab on that page (task
  /// 623).
  String? get centreProject => _centreProject;
  String? _centreProject;

  /// The centre shows the page of the project in [folder].
  void showProject(String folder) {
    if (folder == _centreProject &&
        _centreJob == null &&
        !_centreLaunches &&
        _centreTerminal == null) {
      return;
    }
    _centreProject = folder;
    _centreJob = null;
    _centreConsole = null;
    _centreLaunches = false;
    _centreTerminal = null;
    _notify();
  }

  /// The background job whose console the centre shows over [section]; null
  /// when the centre shows the page.
  ///
  /// Held here with the section for the same reason: a row on a side, a
  /// banner and the window's memory all move it, and the centre follows.
  String? get centreJob => _centreJob;
  String? _centreJob;

  /// What the console in the centre shows now: the job, or null once `←`
  /// took it to Claude Code's list, and the terminal its viewer runs on.
  /// Before the window has said, the job it was opened on; with a page in
  /// the centre, nothing.
  ///
  /// The side reads it for the row to stand on the ground of the one in
  /// front of the owner, and the title for the name.
  ({String? job, String? tty}) get centreConsole => _centreJob == null
      ? (job: null, tty: null)
      : _centreConsole ?? (job: _centreJob, tty: null);
  ({String? job, String? tty})? _centreConsole;

  /// Claude Code's own list of its background jobs, for the block of agents
  /// while no helper has said anything at all. Null where nothing asks it:
  /// in a case, and under the app's native tests.
  final FallbackAgents? _fallback;

  /// The rows the block of agents shows while there is no snapshot: Claude
  /// Code's background jobs, each with a folder and a word. Empty once there
  /// is one, which says all these say and more.
  List<AgentSession> get fallbackRows => _snapshot != null
      ? const []
      : [for (final agent in _fallback?.agents ?? const []) agent.asRow];

  /// The centre shows the console of [job], over the page it showed. A name
  /// of another shape is nothing: it came from a banner or a file, and no
  /// console is opened on it.
  void showConsole(String job) {
    if (!isJobName(job) || job == _centreJob) return;
    _centreJob = job;
    _centreProject = null;
    _centreConsole = null;
    _centreLaunches = false;
    _centreTerminal = null;
    _notify();
  }

  /// The window's terminal with no agent the centre shows, by its id; null
  /// while it shows a console or the page. See
  /// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
  String? get centreTerminal => _centreTerminal;
  String? _centreTerminal;

  /// The conversation the centre showed when a terminal took it: the
  /// terminal's end goes back to it. Null over a page or a launch.
  String? get terminalOver => _terminalOver;
  String? _terminalOver;

  /// The window's terminals with no agent, as their rows show them, in the
  /// order they were opened; none until the window says.
  List<TerminalRow> get terminalRows => _terminalRows;
  List<TerminalRow> _terminalRows = const [];

  /// Said by the window whenever its terminals change: opened, closed, gone
  /// to another folder, or running something else. Nothing when it is what
  /// the window said last.
  void reportTerminalRows(List<TerminalRow> rows) {
    if (listEquals(rows, _terminalRows)) return;
    _terminalRows = List.unmodifiable(rows);
    _notify();
  }

  /// The centre shows the terminal [id], over the section it showed.
  void showTerminal(String id) {
    if (id == _centreTerminal) return;
    if (_centreTerminal == null) {
      _terminalOver = _centreJob == null ? null : centreConsole.job;
    }
    _centreTerminal = id;
    _centreJob = null;
    _centreProject = null;
    _centreConsole = null;
    _centreLaunches = false;
    _notify();
  }

  /// The terminal [id] was closed: if the centre showed it, it shows what
  /// it showed before, the console of a conversation or the section. Returns
  /// that conversation's job, for its console to be shown again.
  String? terminalClosed(String id) {
    if (id != _centreTerminal) return null;
    _centreTerminal = null;
    _centreJob = _terminalOver;
    _terminalOver = null;
    _notify();
    return _centreJob;
  }

  /// A launch holds the centre, over the section it was made over, until it
  /// has a job.
  ///
  /// A launch has no job to hold by: the window's memory keeps the page
  /// under it, not the launch. Out of sight it lives on to its job, and its
  /// row leads back to it (task 278).
  bool get centreLaunches => _centreLaunches;
  var _centreLaunches = false;

  /// The centre holds a console: a job's or a launch.
  bool get centreHoldsConsole => _centreJob != null || _centreLaunches;

  /// What the centre showed when a launch took it, a conversation's console,
  /// a project's page or a terminal: «Close» under the launch goes back to it
  /// (task 289, the first review). All null over the section.
  ({String? job, String? project, String? terminal}) _launchedOver = (
    job: null,
    project: null,
    terminal: null,
  );

  /// The centre shows the console just launched, over the section it showed.
  /// A launch over a launch keeps what the first one covered.
  void showLaunching() {
    if (!_centreLaunches) {
      _launchedOver = (
        job: centreConsole.job ?? _centreJob,
        project: _centreProject,
        terminal: _centreTerminal,
      );
    }
    _centreJob = null;
    _centreProject = null;
    _centreConsole = null;
    _centreLaunches = true;
    _centreTerminal = null;
    _notify();
  }

  /// «Close» on a launch that failed or goes on: the centre shows what it
  /// showed before the launch, the console of a conversation, a page, a
  /// terminal still open, or the section.
  void closeLaunch() {
    if (!_centreLaunches) return;
    final (:job, :project, :terminal) = _launchedOver;
    _centreJob = job;
    _centreProject = project;
    _centreTerminal =
        terminal != null && _terminalRows.any((row) => row.id == terminal)
        ? terminal
        : null;
    _centreLaunches = false;
    _notify();
  }

  /// The window's launches the helper has not shown yet, as the window last
  /// told them. See `docs/records/2026-10-18-launching-row-design.md`.
  List<LaunchingSession> get launches => _launches;
  List<LaunchingSession> _launches = const [];
  String _launchHome = '';

  /// Said by the window whenever its consoles change: the launches among
  /// them, and the home their folders are written from. Nothing when it is
  /// what the window said last.
  void reportLaunches(List<LaunchingSession> launches, {required String home}) {
    if (home == _launchHome && listEquals(launches, _launches)) return;
    _launches = List.unmodifiable(launches);
    _launchHome = home;
    _notify();
  }

  /// The rows the block of agents stands: the helper's, then a row for each
  /// launch the helper shows no row of yet. A job «Удалить» is deleting, or
  /// deleted, has no row.
  ///
  /// The row of a codex conversation a window of codex shows stands no more
  /// once the window's does: the window's row says it carries the
  /// conversation, or stands on the terminal the window opened to resume it.
  /// The helper keeps the conversation's row a cycle or two longer. The
  /// owner's word of 2026-10-23, «можем сделать так, чтобы всегда был только
  /// один ряд?».
  ///
  /// A codex window's row whose launch the window could not name goes by
  /// the name it asked for, as a job whose name Claude Code lost does
  /// ([AgentSession.forgottenName]), until codex calls it by that name.
  List<AgentSession> get agentRows {
    final rows = _snapshot?.agentRows ?? const <AgentSession>[];
    final shown = _threadsInWindows(rows);
    final unloaded = {
      for (final row in rows)
        if (row.unloaded != null) ...[?row.jobId, ?row.threadId],
    };
    final unnamed = {
      for (final MapEntry(key: id, value: name) in _unnamedLaunches.entries)
        ?_terminalTtys[id]: name,
    };
    return withLaunching(
      [
        for (final row in rows)
          if (!_removedJobs.contains(row.jobId) &&
              !(row.vendor == AgentVendor.codex &&
                  _removedThreads.contains(row.threadId)) &&
              !(row.isThreadRow && shown.contains(row.threadId)))
            if (_asStopped(row, unloaded) case final kept?)
              _asMarked(
                _asSeen(
                  _underMovedLogin(switch (unnamed[kept.tty]) {
                    final name?
                        when kept.vendor == AgentVendor.codex &&
                            !kept.isThreadRow &&
                            kept.forgottenName == null &&
                            kept.name != name =>
                      kept.withForgottenName(name),
                    _ => kept,
                  }),
                ),
              ),
      ],
      _launches,
      home: _launchHome,
    );
  }

  /// The codex conversations a window of codex among [rows] shows: by its
  /// own word, or by the terminal resuming one it stands on.
  Set<String> _threadsInWindows(List<AgentSession> rows) {
    final windows = [
      for (final row in rows)
        if (row.vendor == AgentVendor.codex && row.pid != null) row,
    ];
    if (windows.isEmpty) return const {};
    final ttys = {for (final row in windows) ?row.tty};
    return {
      for (final row in windows) ?row.threadId,
      for (final MapEntry(key: id, value: thread) in _resumedThreads.entries)
        if (ttys.contains(_terminalTtys[id])) thread,
    };
  }

  /// The jobs [agentRows] leaves out: the owner's word of 2026-10-20, «после
  /// удаления ряд ещё висит какое-то время. хорошо бы его удалять сразу,
  /// а не ждать ответа helper». Each stays until a snapshot comes without
  /// its rows: the helper's own word that it is gone.
  final _removedJobs = <String>{};

  /// «Удалить» was confirmed on [job]: its rows go now, not when the helper
  /// next looks.
  void hideRemovedJob(String job) {
    if (_removedJobs.add(job)) _notify();
  }

  /// Claude Code did not delete [job] after all: its rows are back.
  void showUnremovedJob(String job) {
    if (_removedJobs.remove(job)) _notify();
  }

  /// The codex threads [agentRows] leaves out, as [_removedJobs] leaves out
  /// jobs: «Удалить» on a thread's row or on its window's, until a snapshot
  /// comes with no row of it. A window's process outlives its close by
  /// seconds and the helper sees it go a cycle later: the owner's word of
  /// 2026-10-28, «после удаления сессии codex, она ещё долго висит в панели».
  final _removedThreads = <String>{};

  /// «Удалить» was confirmed on [thread]: its row goes now.
  void hideRemovedThread(String thread) {
    if (_removedThreads.add(thread)) _notify();
  }

  /// Codex did not delete [thread] after all: its row is back.
  void showUnremovedThread(String thread) {
    if (_removedThreads.remove(thread)) _notify();
  }

  /// The terminals, by their tty, of codex windows «Удалить» is closing:
  /// from the stop it asks of the helper until codex has answered for the
  /// conversation. The window leaves such a terminal alone however codex
  /// ended — the stop's signal ends it with a status other than 0 — and the
  /// host closes it once the conversation is gone, after the tracker's tabs
  /// of its row went to their places (task 342).
  final _closingCodexWindows = <String>{};

  /// «Удалить» is closing the codex window on [tty].
  void holdCodexWindow(String tty) => _closingCodexWindows.add(tty);

  /// «Удалить» is done with the codex window on [tty], deleted or not.
  void letCodexWindowGo(String tty) => _closingCodexWindows.remove(tty);

  /// Whether «Удалить» is closing the codex window on [tty].
  bool holdsCodexWindow(String? tty) => _closingCodexWindows.contains(tty);

  /// The login each job's rows name while it is moved there, by the word a
  /// row says it in, null for the shared one: the owner's word of 2026-10-30,
  /// «я хочу сразу видеть результат». Each stays until a snapshot names the
  /// same login on every row of the job, or comes with no row of it.
  final _movedJobs = <String, String?>{};

  /// A login was picked for [job]: its rows name [slot] now, not when the
  /// helper next looks.
  void showMovedJob(String job, String? slot) {
    if (_movedJobs.containsKey(job) && _movedJobs[job] == slot) return;
    _movedJobs[job] = slot;
    _notify();
  }

  /// [job] was left under its login after all: its rows name it again.
  void forgetMovedJob(String job) {
    if (!_movedJobs.containsKey(job)) return;
    _movedJobs.remove(job);
    _notify();
  }

  AgentSession _underMovedLogin(AgentSession row) => switch (row.jobId) {
    final job?
        when _movedJobs.containsKey(job) &&
            _movedJobs[job] != row.accountSlot =>
      row.withAccountSlot(_movedJobs[job]),
    _ => row,
  };

  /// The sections rows stand in: the settings', and the sections launches
  /// are going into.
  Map<String, String> get placements => launchingPlacements(
    settings.sessionSections,
    _snapshot?.agentRows ?? const [],
    _launches,
  );

  /// The row of the launch the centre holds while it has no job: the row in
  /// front of the owner, until the job takes its place. A codex launch is
  /// in front while the centre shows its terminal, lit by its id before the
  /// terminal's tty is told: the owner's word of 2026-10-26, «выделяется
  /// не сразу».
  String? get centreLaunchRow => _centreLaunches
      ? shownLaunchRow(_launches)
      : shownLaunchRow([
          for (final launch in _launches)
            if (launch.vendor == AgentVendor.codex) launch,
        ]);

  /// Said by the window whenever the console in the centre changes what it
  /// shows. Nothing while a page is in the centre.
  void reportCentreConsole({String? job, String? tty}) {
    if (_centreJob == null) return;
    final told = (job: job, tty: tty);
    if (told == centreConsole) return;
    _centreConsole = told;
    _notify();
  }

  /// The terminals the app's own consoles run on, as the window last said;
  /// null before it has. The block of agents hatches a tab of conversations
  /// in any other terminal: another program's window.
  Set<String>? get consoleTerminals => _consoleTerminals;
  Set<String>? _consoleTerminals;

  /// Said by the window whenever its consoles change.
  void reportConsoleTerminals(Iterable<String> ttys) {
    final told = ttys.toSet();
    if (_consoleTerminals case final known? when setEquals(known, told)) {
      return;
    }
    _consoleTerminals = told;
    _notify();
  }

  /// Said by the window whenever a console or a terminal of its own gets its
  /// terminal or lets it go: the process each was opened with, by the
  /// terminal's name. What [snapshot] says of who is on them follows
  /// ([Snapshot.onTerminals]).
  void reportTtyLeaders(Map<String, int> leaders) {
    if (mapEquals(_ttyLeaders, leaders)) return;
    _ttyLeaders = Map.unmodifiable(leaders);
    final snapshot = _snapshotSent?.onTerminals(_ttyLeaders);
    if (identical(snapshot, _snapshot)) return;
    _snapshot = snapshot;
    _notify();
  }

  /// The terminals the window's own terminals run on — the section
  /// «Terminals», not the consoles — as the window last said; null before it
  /// has. An agent in one of them is the owner's to make Saqlume's
  /// (`whyNotOwn`).
  Set<String>? get windowTerminals => _windowTerminals;
  Set<String>? _windowTerminals;

  /// The terminal the centre's terminal runs on, when the centre shows one
  /// that has started its shell: the row of a codex running there stands on
  /// the ground of the owner's place, as a console's does. See
  /// `docs/records/2026-10-22-agent-window-leaves-design.md`.
  String? get centreTerminalTty => _terminalTtys[_centreTerminal];
  Map<String, String> _terminalTtys = const {};

  /// The terminal device each terminal of the window runs on, by its id.
  Map<String, String> get terminalTtys => _terminalTtys;

  /// Said by the window whenever its terminals change: the terminal each
  /// runs on, by its id, and the codex conversation each opened for one
  /// resumes, while codex is in it.
  ///
  /// [unnamed] is the name «New Session» asked for each codex it started and
  /// could not type, by the terminal's id: see [agentRows].
  void reportWindowTerminals(
    Map<String, String> ttys, {
    Map<String, String> resumed = const {},
    Map<String, String> unnamed = const {},
  }) {
    final told = ttys.values.toSet();
    if (_windowTerminals case final known?
        when setEquals(known, told) &&
            mapEquals(_terminalTtys, ttys) &&
            mapEquals(_resumedThreads, resumed) &&
            mapEquals(_unnamedLaunches, unnamed)) {
      return;
    }
    _windowTerminals = told;
    _terminalTtys = Map.unmodifiable(ttys);
    _resumedThreads = Map.unmodifiable(resumed);
    _unnamedLaunches = Map.unmodifiable(unnamed);
    _notify();
  }

  /// The names codex launches did not get, by the terminal's id: see
  /// [reportWindowTerminals].
  Map<String, String> _unnamedLaunches = const {};

  /// The codex conversation each of the window's terminals resumes, by the
  /// terminal's id: see [reportWindowTerminals].
  Map<String, String> _resumedThreads = const {};

  /// The row of the codex conversation the centre's terminal resumes, while
  /// no window of codex stands on that terminal: the conversation's own row
  /// is the one in front of the owner until its window's takes its place.
  /// The owner's word of 2026-10-23, «чтобы он сразу становился
  /// выделенным».
  String? get centreThreadRow {
    final thread = _resumedThreads[_centreTerminal];
    if (thread == null) return null;
    final rows = agentRows;
    final tty = centreTerminalTty;
    if (tty != null &&
        rows.any((row) => row.vendor == AgentVendor.codex && row.tty == tty)) {
      return null;
    }
    return rows
        .where((row) => row.isThreadRow && row.threadId == thread)
        .firstOrNull
        ?.id;
  }

  /// What the centre shows now, as `showsInCentre` of the agents block reads
  /// it: the console's job, the terminal it or the centre's terminal runs on,
  /// and the row of the launch or of the codex thread standing for it. One
  /// owner for the panel, the cards of the status line and the presses that
  /// end a session only in the centre, task 395.
  ({String? job, String? tty, String? row}) get centreShows {
    final console = centreConsole;
    return (
      job: console.job,
      tty: console.tty ?? centreTerminalTty,
      row: centreLaunchRow ?? centreThreadRow,
    );
  }

  /// Where in the section to put the owner, when the panel said. Read by the
  /// page that holds that place and cleared the moment it has shown it: an
  /// address is an instruction to scroll once, not a state to be in.
  DashboardAnchor? get anchor => _anchor;
  DashboardAnchor? _anchor;

  /// Said by the page that has just scrolled there. Quietly: the scrolling has
  /// happened, and a rebuild would only redo the work.
  void anchorShown() => _anchor = null;

  /// The incident the panel's row was pressed for, while the Alerts page has
  /// not yet brought it into sight: «при нажатии на происшествие переходи на
  /// соответствующее происшествие» (the owner, 2026-11-12). Given up as
  /// [anchor] is, by [incidentShown].
  String? get incidentAsked => _incidentAsked;
  String? _incidentAsked;

  /// Said by the Alerts page once it has scrolled to [incidentAsked].
  void incidentShown() => _incidentAsked = null;

  /// The folder and the session «New tag…» on the panel was pressed for:
  /// the card of his sections chooses that folder, and the section he names
  /// there takes the session. Nothing when the window was opened for anything
  /// else.
  ({String folder, String session})? get sectionAsk => _sectionAsk;
  ({String folder, String session})? _sectionAsk;

  /// How many times «New tag…» has been pressed: the card takes in each
  /// press once. The ask itself cannot tell two presses apart — the second for
  /// the same session is equal to the first.
  int get sectionAsks => _sectionAsks;
  var _sectionAsks = 0;

  /// How many times a page has been opened for something on it: an anchor,
  /// an incident, a session to put into a section. The centre shows the page
  /// for each, not a file over it, which would cover what was asked (task
  /// 77, review).
  int get pageAsks => _pageAsks;
  var _pageAsks = 0;

  /// Said by the card once the section is made, or once he chose another
  /// folder and the session can no longer go into it.
  void sectionAskTaken() {
    if (_sectionAsk == null) return;
    _sectionAsk = null;
    _notify();
  }

  void openSection(
    DashboardSection value, {
    DashboardAnchor? anchor,
    String? folder,
    String? session,
    String? incident,
  }) {
    _section = value;
    _incidentAsked = value == DashboardSection.alerts ? incident : null;
    // A page asked for is the page: the console it was under stays where
    // the window keeps it, out of sight, and a launch is let go.
    _centreJob = null;
    _centreProject = null;
    _centreConsole = null;
    _centreLaunches = false;
    _centreTerminal = null;
    _anchor = anchor;
    // Every opening says what it is about, and one that says nothing of a
    // session is about none: an ask left over from an earlier press would put
    // a session he has forgotten into a section he makes for another reason.
    _sectionAsk = folder != null && session != null
        ? (folder: folder, session: session)
        : null;
    if (_sectionAsk != null) _sectionAsks += 1;
    if (anchor != null || _incidentAsked != null || _sectionAsk != null) {
      _pageAsks += 1;
    }
    // Alerts reads an answer rather than the snapshot stream, and nothing pushes
    // a new one. Opening it asks again, which costs one small query and is the
    // difference between what recovered a minute ago and what the app happened
    // to see when it connected.
    if (value == DashboardSection.alerts) unawaited(refreshIncidents());
    _notify();
  }

  /// Whether this controller talks to the AppKit host at all.
  ///
  /// One window owns the menus' words and the registration buttons; the other
  /// only reads. Two windows saying the same menu's words would fight over it
  /// and the winner would be whichever spoke last — a bug with no symptom except
  /// a menu that disagrees with itself.
  final bool speaksToHost;

  /// How much of the past the chart covers.
  ///
  /// A window rather than a constant, because the two windows ask different
  /// questions of the same route: the dashboard shows a day, and the compact
  /// panel — which is read at a glance while working — shows the last hour.
  final Duration chartSpan;

  /// How much of the past the side panels' charts cover: the last hour, what a
  /// glance is for, until the owner has it longer. The centre's overview keeps
  /// [chartSpan], a day.
  Duration get glanceSpan => _inForce.time(WindowNumber.chartsSpan);

  var _glanceSeries = HostSeries.empty;

  StreamSubscription<HelperConnectionState>? _stateSubscription;
  StreamSubscription<Snapshot>? _snapshotSubscription;

  var _connectionState = HelperConnectionState.reconnecting;
  Snapshot? _snapshot;

  /// [_snapshot] as the helper sent it: see [reportTtyLeaders].
  Snapshot? _snapshotSent;
  Map<String, int> _ttyLeaders = const {};
  var _history = HistoryPage.empty;
  var _hostSeries = HostSeries.empty;
  var _incidents = const <Incident>[];
  var _helperKnowsIncidents = true;
  var _helperKnowsRules = true;
  List<RuleDescription> _rules = const [];
  var _helperKnowsHooks = true;
  List<HookState> _hooks = const [];
  List<HookState> _hookFolders = const [];

  /// Where the helper published `saqlume-mcp`, from the same answer.
  McpServerPlace _mcpServerPlace = const McpServerUnsaid();
  var _helperKnowsAdb = true;
  AdbFacts _adb = AdbFacts.unknown;
  final Map<String, AdbPress> _adbUnderWay = {};
  final Map<String, ({String said, DeviceRowKind? row})> _adbProblems = {};
  var _helperKnowsIos = true;
  IosFacts _ios = IosFacts.unknown;
  var _helperKnowsHostSeries = true;
  final List<HostSample> _liveSamples = [];
  String? _operationError;

  /// Whether the sentence above belongs to something the owner asked for. It is
  /// the answer to his click, and the only place that answer is written: a
  /// refresh he never started may neither erase it nor talk over it.
  bool _errorHeAskedFor = false;

  /// Whether the sentence above is the helper going silent under a request
  /// ([HelperDisconnectedException]): its words say the window is connecting
  /// again, which stops being true once it has. See [_helperIsBack].
  bool _errorLostHelper = false;

  /// Whether the sentence above says the helper answers again and what the
  /// owner pressed while it was silent is still to be done. See
  /// [operationErrorHelperBack].
  bool _errorHelperBack = false;
  NativeServiceStatus? _helperRegistration;
  NativeServiceStatus? _loginItemRegistration;

  /// How many operations are in flight, not whether one is.
  ///
  /// A boolean here was wrong in a way nothing noticed while nothing read it:
  /// operations overlap — stopping and starting the helper breaks the connection
  /// and restores it, and both crossings set refreshes going — so the first one
  /// to finish declared the panel idle while the cycle that started it was still
  /// running.
  var _busyOperations = 0;
  var _registeringHelper = false;
  var _disposed = false;

  HelperConnectionState get connectionState => _connectionState;

  /// When the helper this window is talking to was built, when it says so.
  ///
  /// Read from the connection rather than from the file in the bundle: the
  /// helper is raised by a registration cycle the owner runs by hand, so the file
  /// answers which helper he *would* get and this answers which one he has.
  DateTime? get helperBuiltAt => _client.helperBuiltAt;
  String? get helperVersion => _client.helperVersion;
  bool get isConnected => _connectionState == HelperConnectionState.connected;
  Snapshot? get snapshot => _snapshot;
  HistoryPage get history => _history;

  /// Incidents from the last thirty days, newest first — the ones the snapshot
  /// no longer carries because they recovered.
  List<Incident> get pastIncidents => _incidents;
  String? get operationError => _operationError;

  /// Whether [operationError] is the helper back after it went silent under
  /// something the owner pressed: good news with a request in it, drawn in the
  /// colour of success rather than of an error. See [_helperIsBack].
  bool get operationErrorHelperBack => _errorHelperBack;
  NativeServiceStatus? get helperRegistration => _helperRegistration;

  /// Whether the owner took the helper off (task 430): while the
  /// registration says so, and on while a registration begun from there
  /// runs and after it failed, until the helper answers. On the Mac the
  /// cycle turns the registration over to `enabled` before the helper is
  /// up, and the notice with its button would go before anything came
  /// (review of the design, finding 5). Login Items end it: macOS holds
  /// the helper then, its own notice says so, and «Register» cannot help
  /// (round 2, finding 3).
  ///
  /// While it holds, the window does not call the silence a fault: no
  /// stale notice, no strip over the panel (finding 7).
  bool get helperHeldOff =>
      _helperRegistration == NativeServiceStatus.withdrawn ||
      (_leavingHeldOff &&
          _helperRegistration != NativeServiceStatus.requiresApproval);

  /// A registration was begun with the helper taken off, and no helper has
  /// answered since. See [helperHeldOff].
  var _leavingHeldOff = false;

  /// Whether the window that reads the registration has not read it yet:
  /// it says nothing of waiting meanwhile, since at a start with the helper
  /// taken off the first word would be «waiting» (round 2, finding 4).
  bool get registrationUnread => speaksToHost && !_registrationRead;
  var _registrationRead = false;
  NativeServiceStatus? get loginItemRegistration => _loginItemRegistration;
  bool get isBusy => _busyOperations > 0;

  /// The last known settings: the ones just sent while the helper has not
  /// published them back, and its last word otherwise. A switch stands where
  /// the owner put it from the press on, and goes back only when the helper
  /// refuses: his word of 2026-10-30, «сразу делать то, что ожидаем. и только
  /// потом подтверждать (или отвергать)» ([changeSetting]). So do the silences
  /// asked of rows ([setSessionTracking]), the folds of the panel
  /// ([setPanelFold]) and the sections and their order ([setSessionSection],
  /// [setSectionOrder]). Before the first snapshot there is nothing to know,
  /// so the defaults stated in the design stand in for them.
  Settings get settings {
    var sent =
        _snapshot?.settings ?? const Settings(sleepMode: SleepMode.agentsOnly);
    for (final asked in _settingsAsked.values) {
      sent = asked.laid(sent);
    }
    final folded = _foldsAsked.isEmpty
        ? sent
        : sent.copyWith(
            compactFolded: [
              for (final name in sent.compactFolded)
                if (_foldsAsked[name]?.folded != false) name,
              for (final MapEntry(
                    key: name,
                    value: (:folded, ask: _, answered: _),
                  )
                  in _foldsAsked.entries)
                if (folded && !sent.compactFolded.contains(name)) name,
            ],
          );
    final pinned = _devicePinsAsked.isEmpty
        ? folded
        : folded.copyWith(
            pinnedDevices: [
              for (final device in folded.pinnedDevices)
                if (_devicePinsAsked[device]?.pinned != false) device,
              for (final MapEntry(
                    key: device,
                    value: (:pinned, ask: _, answered: _),
                  )
                  in _devicePinsAsked.entries)
                if (pinned && !folded.pinnedDevices.contains(device)) device,
            ],
          );
    final kept = _folderPinsAsked.isEmpty
        ? pinned
        : pinned.copyWith(
            pinnedFolders: [
              for (final folder in pinned.pinnedFolders)
                if (_folderPinsAsked[folder]?.pinned != false) folder,
              for (final MapEntry(
                    key: folder,
                    value: (pinned: wanted, ask: _, answered: _),
                  )
                  in _folderPinsAsked.entries)
                if (wanted && !pinned.pinnedFolders.contains(folder)) folder,
            ],
          );
    final known = _withPlacesAsked(kept);
    if (_trackingAsked.isEmpty) return known;
    final since = Map.of(known.mutedSince);
    final mutedNow = [
      for (final id in known.mutedSessions)
        if (_trackingAsked[id]?.muted != false) id,
    ];
    for (final MapEntry(key: id, value: (:muted, :at))
        in _trackingAsked.entries) {
      if (!muted) {
        since.remove(id);
      } else if (!mutedNow.contains(id)) {
        mutedNow.add(id);
        since[id] = at;
      }
    }
    return known.copyWith(mutedSessions: mutedNow, mutedSince: since);
  }

  /// [settings] with the sections and the order asked of the helper and not
  /// shown yet laid on them, as the helper lays them: a session's section
  /// replaced or taken away, a run of sections stood where the first of them
  /// stood ([withSectionOrder]).
  Settings _withPlacesAsked(Settings settings) {
    if (_sectionsAsked.isEmpty &&
        _ordersAsked.isEmpty &&
        _agentSectionsAsked.isEmpty) {
      return settings;
    }
    final made = _agentSectionsAsked.isEmpty
        ? settings.agentSections
        : [
            for (final section in settings.agentSections)
              // Renamed in place, or gone.
              if (_agentSectionsAsked[section.id] case final asked?)
                ?asked.section
              else
                section,
            for (final (:section, ask: _, answered: _)
                in _agentSectionsAsked.values)
              if (section != null &&
                  !settings.agentSections.any((made) => made.id == section.id))
                section,
          ];
    final sections = {
      for (final MapEntry(key: session, value: section)
          in settings.sessionSections.entries)
        // A section deleted lets its sessions go, as the helper does.
        if (!_agentSectionsAsked.containsKey(section) ||
            _agentSectionsAsked[section]!.section != null)
          session: section,
    };
    for (final MapEntry(key: id, value: (:section, ask: _, answered: _))
        in _sectionsAsked.entries) {
      if (section == null) {
        sections.remove(id);
      } else {
        sections[id] = section;
      }
    }
    var order = settings.sectionOrder;
    for (final (:names, ask: _, answered: _) in _ordersAsked) {
      order = withSectionOrder(order, names);
    }
    return settings.copyWith(
      agentSections: made,
      sessionSections: sections,
      sectionOrder: order,
    );
  }

  /// What the helper says about the Telegram channel. Before the first snapshot
  /// an unconfigured channel stands in: claiming a token is stored on no
  /// evidence is the worse of the two wrong answers.
  TelegramChannelState get telegram =>
      _snapshot?.telegram ?? const TelegramChannelState();

  /// How old the data on screen is, or nothing when none has arrived.
  Duration? get snapshotAge {
    final snapshot = _snapshot;
    if (snapshot == null) return null;
    final age = _clock().difference(snapshot.capturedAt);
    return age.isNegative ? Duration.zero : age;
  }

  /// Whether the screen is showing data from a helper that is no longer
  /// answering.
  ///
  /// Not at the first moment it stops: on a loaded Mac a request waits its
  /// turn behind slower ones, the client gives up on it at half a minute and
  /// connects again a quarter of a second later. Said at once, the notice
  /// over the console and the faded panel blinked for that moment and shook
  /// the console's text with them (the owner, 2026-10-27). A helper that
  /// never answered at all has no such moment and is said at once.
  bool get isStale {
    if (isConnected || _snapshot == null || helperHeldOff) return false;
    final lostAt = _lostAt;
    return lostAt == null || _clock().difference(lostAt) >= _staleGrace;
  }

  /// How long the helper has sent no snapshot, once that is past
  /// [helperSlowAfter]; nothing while it keeps them coming.
  ///
  /// The connection alone does not say it. On 2026-11-04 the helper stood
  /// still for eleven minutes: its socket still took connections and answered
  /// the handshake, so the window reconnected each time a question timed out
  /// and sat there «connected» over rows that had stopped moving. With
  /// watching switched off the helper publishes nothing between changes, and
  /// then there is nothing to count.
  Duration? get helperSilence =>
      _silence >= helperSlowAfter && !helperHeldOff ? _silence : null;

  /// When the last snapshot arrived; nothing before the first.
  DateTime? get helperLastHeard => _heardAt;

  /// Host samples in order: the hour the helper had stored when the connection
  /// opened, followed by every sample published since.
  ///
  /// The two sources are kept in one list because the chart draws one line. A
  /// gap between them would be real — the helper was not running — and it shows
  /// as a gap rather than as an interpolation across it.
  /// How far back the helper keeps its measurements.
  Duration get _samplesKept =>
      Duration(hours: HelperNumber.samplesHours.of(snapshot?.helperNumbers));

  List<HostSample> get hostTrail {
    final oldest = _clock().toUtc().subtract(_samplesKept);
    final seen = <DateTime>{};
    final trail = <HostSample>[];
    for (final sample in [..._history.hostSamples, ..._liveSamples]) {
      if (sample.capturedAt.isBefore(oldest)) continue;
      if (!seen.add(sample.capturedAt)) continue;
      trail.add(sample);
    }
    trail.sort((left, right) => left.capturedAt.compareTo(right.capturedAt));
    return trail;
  }

  /// Whether both windows draw their charts from a day that never happened.
  ///
  /// The host keeps it in its defaults (`AppWindow.madeUpChartsKey`) and
  /// tells both engines. It is here rather than in a widget because both
  /// windows read it and neither owns it, and because the day it stands for is
  /// composed here beside the real one.
  bool get madeUpCharts => _madeUpCharts;
  bool _madeUpCharts = false;

  void showMadeUpCharts(bool on) {
    if (on == _madeUpCharts) return;
    _madeUpCharts = on;
    _notify();
  }

  /// The moment the charts are read against: the snapshot's own, so a duration
  /// on screen belongs to the data on screen. A made-up day does not come from
  /// the helper and is read against the clock when no snapshot has arrived —
  /// otherwise a panel asked to show one would answer «nothing measured yet».
  DateTime? get chartNow =>
      snapshot?.capturedAt ?? (_madeUpCharts ? _clock().toUtc() : null);

  /// The machine's last reading, for the numbers beside the charts; none
  /// where the charts are made up.
  HostSample? get chartReading => _madeUpCharts ? null : snapshot?.host;

  /// All the memory the chart is drawn against: the machine's, and the made-up
  /// machine's while nothing real is known.
  int get chartMemoryTotalBytes =>
      snapshot?.host.memoryTotalBytes ??
      (_madeUpCharts ? madeUpMemoryTotalBytes : 0);

  /// What the charts draw, and what the strip under them draws: the machine's
  /// own history, or the day that never happened.
  HostSeries get chartSeries {
    final now = chartNow;
    if (!_madeUpCharts || now == null) return processorSeries;
    return madeUpHostSeries(
      end: now,
      totalBytes: chartMemoryTotalBytes,
      span: chartSpan,
    );
  }

  List<Incident> get chartIncidents {
    final now = chartNow;
    if (!_madeUpCharts || now == null) return pastIncidents;
    return madeUpIncidents(end: now, span: chartSpan);
  }

  /// What the charts are drawn from, for a widget to compare rather than to
  /// draw: it is another value whenever [glanceSeries], [chartSeries] or
  /// their incidents may have changed.
  ///
  /// The series themselves are folded anew at every reading, and comparing
  /// them would fold the day once more for each word of the helper. Their
  /// stored answers are replaced, never changed in place, so they compare by
  /// identity; the samples published since come with a new [chartNow].
  Object get chartsDrawnFrom => (
    chartNow,
    _history,
    _hostSeries,
    _glanceSeries,
    _liveSamples.lastOrNull?.capturedAt,
    _incidents,
    _madeUpCharts,
    _helperKnowsHostSeries,
    loadBands,
    chartMemoryTotalBytes,
  );

  /// What the side panels' charts draw: the last [glanceSpan], or one made up.
  /// Of the same buckets as [chartSeries] when this controller already shows
  /// as much. It begins where the span does, measured there or not.
  HostSeries get glanceSeries => switch (chartNow) {
    final now? => _glanceBuckets.startingAt(now.subtract(glanceSpan)),
    null => _glanceBuckets,
  };

  HostSeries get _glanceBuckets {
    if (chartSpan == glanceSpan) return chartSeries;
    final now = chartNow;
    if (!_madeUpCharts || now == null) {
      return _seriesOver(_glanceSeries, glanceSpan);
    }
    return madeUpHostSeries(
      end: now,
      totalBytes: chartMemoryTotalBytes,
      span: glanceSpan,
    );
  }

  List<Incident> get glanceIncidents {
    if (chartSpan == glanceSpan) return chartIncidents;
    final now = chartNow;
    if (!_madeUpCharts || now == null) return pastIncidents;
    return madeUpIncidents(end: now, span: glanceSpan);
  }

  /// What the processor chart draws: the day the helper thinned into buckets,
  /// with every sample published since folded into the buckets it belongs to.
  ///
  /// The live samples win where the two overlap. They are the same measurements
  /// the helper stored, only newer than the last answer it gave.
  /// Network availability also retains the stored state: the live tail may
  /// begin after a failure or an unknown interval in the same bucket.
  HostSeries get processorSeries => _seriesOver(_hostSeries, chartSpan);

  /// The stored answer for [span] with every sample published since folded
  /// into the buckets it belongs to. See [processorSeries].
  HostSeries _seriesOver(HostSeries stored, Duration span) {
    final width = stored.bucketSeconds;
    if (stored.buckets.isEmpty && !_helperKnowsHostSeries) {
      // An older helper answers no series at all. The raw hour it does answer
      // is still a chart, and the card says how little it covers.
      return HostSeries(
        bucketSeconds: 5,
        buckets: hostTrail.map(HostSeriesBucket.ofSample).toList(),
      );
    }
    final byStart = <int, HostSeriesBucket>{
      for (final bucket in stored.buckets)
        bucket.start.millisecondsSinceEpoch: bucket,
    };
    for (final bucket in _bucketed(_liveSamples, width, byStart)) {
      byStart[bucket.start.millisecondsSinceEpoch] = bucket;
    }
    final floor = _windowFloor(width, span);
    final starts = [
      for (final start in byStart.keys)
        if (floor == null || start >= floor) start,
    ]..sort();
    return HostSeries(
      bucketSeconds: width,
      buckets: [for (final start in starts) byStart[start]!],
    );
  }

  /// The oldest bucket start the window still covers, or null while there is no
  /// moment to measure it from.
  ///
  /// The window slides; it does not grow. The series is asked for once, when
  /// the helper connects, and every sample published since is folded into it —
  /// so without a floor the oldest bucket stayed where the connection left it
  /// while the right edge followed the clock. An hour's chart drew an hour and
  /// forty after forty minutes of uptime, and the clock labels stepped from a
  /// quarter of an hour to half an hour to keep their count across a span that
  /// was no longer the one the heading promised.
  ///
  /// The bucket the edge falls inside is kept, the way the helper's own answer
  /// keeps the one the window starts in: dropped are those whose whole width is
  /// behind the edge.
  int? _windowFloor(int bucketSeconds, Duration span) {
    final now = chartNow;
    if (now == null) return null;
    final width = (bucketSeconds < 1 ? 1 : bucketSeconds) * 1000;
    // Nor past what the helper keeps: a chart drawn from an earlier answer
    // lets go of what is deleted.
    final kept = _samplesKept;
    final edge = now
        .toUtc()
        .subtract(span < kept ? span : kept)
        .millisecondsSinceEpoch;
    return edge - width + 1;
  }

  /// Live samples grouped the way the helper groups stored ones, so a bucket
  /// keeps its place under the chart when the answer behind it is replaced.
  static List<HostSeriesBucket> _bucketed(
    List<HostSample> samples,
    int bucketSeconds,
    Map<int, HostSeriesBucket> stored,
  ) {
    if (samples.isEmpty) return const [];
    final width = bucketSeconds < 1 ? 1 : bucketSeconds;
    final groups = <int, List<HostSample>>{};
    for (final sample in samples) {
      final index = sample.capturedAt.millisecondsSinceEpoch ~/ (width * 1000);
      groups.putIfAbsent(index, () => []).add(sample);
    }
    final indices = groups.keys.toList()..sort();
    return [
      for (final index in indices)
        () {
          final group = groups[index]!;
          final cpu = group.map((sample) => sample.cpuPercent);
          final memory = group.map((sample) => sample.memoryUsedBytes);
          final compressed = group.map(
            (sample) => sample.memoryCompressedBytes,
          );
          return HostSeriesBucket(
            start: DateTime.fromMillisecondsSinceEpoch(
              index * width * 1000,
              isUtc: true,
            ),
            sampleCount: group.length,
            cpuPercentAverage:
                cpu.reduce((left, right) => left + right) / group.length,
            cpuPercentPeak: cpu.reduce(
              (left, right) => left > right ? left : right,
            ),
            memoryUsedBytesAverage:
                memory.reduce((left, right) => left + right) ~/ group.length,
            memoryUsedBytesPeak: memory.reduce(
              (left, right) => left > right ? left : right,
            ),
            swapDeltaBytes: group
                .map((sample) => sample.swapDeltaBytes)
                .reduce((left, right) => left + right),
            // Folded like the memory in use, or the orange line stopped where
            // the helper's history ended and the live tail began.
            memoryCompressedBytesAverage:
                compressed.reduce((left, right) => left + right) ~/
                group.length,
            memoryCompressedBytesPeak: compressed.reduce(
              (left, right) => left > right ? left : right,
            ),
            // The worst the kernel felt inside the bucket, on the kernel's own
            // ladder — which is the order the enum is declared in and the order
            // the helper's SQL ranks by. Left out, every live bucket said
            // «unknown» and the memory chart was drawn calm from the end of the
            // last stored answer onwards: an incident open on the strip below a
            // chart that had gone quiet a quarter of an hour ago.
            memoryPressure: group
                .map((sample) => sample.memoryPressure)
                .reduce(
                  (left, right) => left.index > right.index ? left : right,
                ),
            // The machine's states, folded exactly as the helper's SQL folds
            // them: the worst heat inside the bucket, and either flag if it was
            // so at any point. Left out, this cost the same as the pressure
            // above and cost it again — the machine block drew nominal heat and
            // an open lid from the end of the stored history onwards, so an
            // afternoon the owner spent with the lid shut was drawn open
            // (2026-09-08). Every state a bucket carries has to be folded here;
            // the default of an omitted one is a claim, not a blank.
            thermalState: group
                .map((sample) => sample.thermalState)
                .reduce(
                  (left, right) => left.index > right.index ? left : right,
                ),
            lidHeld: group.any((sample) => sample.lidHeld),
            lidClosed: group.any((sample) => sample.lidClosed),
            lidDisplayState: LidDisplayState.fold([
              stored[index * width * 1000]?.lidDisplayState,
              ...group.map((sample) => sample.lidDisplayState),
            ]),
            hasNameService: aggregateNameService([
              if (stored[index * width * 1000] case final previous?)
                previous.hasNameService,
              ...group.map((sample) => sample.hasNameService),
            ]),
          );
        }(),
    ];
  }

  Future<void> start() async {
    _stateSubscription ??= _client.states.listen(_acceptConnectionState);
    _snapshotSubscription ??= _client.snapshots.listen(_acceptSnapshot);
    await refreshRegistrations();
    _registerIfTheMachineNeedsIt();
    if (speaksToHost) {
      // The tick outlives the launch, so the window has to ask what it is set
      // to rather than assume it is off. The panel asks its own host, before
      // its first frame; this window has no frame to be early for.
      showMadeUpCharts(
        await _native.madeUpCharts().catchError((Object _) => false),
      );
    }
    // Before the first snapshot: it is what takes back a banner whose wait is
    // over, and it can only take back what this window knows was said.
    if (speaksToHost) await _recallBanners();
    // Connecting is not awaited: the helper may be starting, stopped or waiting
    // for the owner's approval, and the client retries for as long as that
    // lasts. A window that waited for it would never open.
    unawaited(
      _client.connect().catchError((Object error) {
        _fail(error, asked: false);
      }),
    );
    _applyMenuWords();
    if (speaksToHost) {
      // The host may have said where the owner is looking before this engine
      // was listening; asked once, and told to the helper when it connects.
      unawaited(
        _native.ownerTerminal().then(reportOwnerTerminal).catchError((
          Object _,
        ) {
          // A host without the answer is a host without the watcher; nothing
          // here depends on it.
        }),
      );
    }
  }

  /// The terminal the owner is looking at — a name like `ttys041` — or none.
  ///
  /// The host says it as it changes; the helper is the one that knows which
  /// session is shown there, and it marks that session's wait as seen. Only the
  /// engine that speaks to the host relays it: the compact panel hears nothing
  /// from the host, and two engines relaying one fact would say it twice. The
  /// last value is said again after every reconnection, because a restarted
  /// helper has not been told.
  Future<void> reportOwnerTerminal(String? tty) async {
    if (!speaksToHost) return;
    _ownerTerminal = tty;
    if (!isConnected) return;
    await _tellOwnerTerminal(tty);
  }

  String? _ownerTerminal;

  Future<void> _tellOwnerTerminal(String? tty) => _client
      .request<Map<String, Object?>>(
        type: 'set_owner_terminal',
        payload: {'tty': tty},
      )
      .then((_) {})
      .catchError((Object _) {
        // Where he is looking is not an operation he asked for, so a refusal
        // is not his error to see: the panel marks the row either way.
      });

  void dismissError() {
    if (_operationError == null) return;
    _operationError = null;
    _errorHeAskedFor = false;
    _errorLostHelper = false;
    _errorHelperBack = false;
    _notify();
  }

  /// How far back a single history request can honestly reach.
  ///
  /// The helper answers a window with its oldest rows first, at most two
  /// thousand of them, and the route takes no cursor — so a wider window does
  /// not return more of the recent past, it returns the beginning of a day
  /// nobody asked about. An hour of five-second samples fits in one answer
  /// together with the agent samples and incidents that share its budget.
  static const historyWindow = Duration(hours: 1);

  /// How many points the processor chart asks for over a day: one every two
  /// minutes.
  ///
  /// The number decides which pauses are visible. A bucket is a gap only when
  /// it holds no samples at all, so five-minute buckets hid a helper that was
  /// down for three or six minutes — the pause fell between two buckets that
  /// were still neighbours. Two minutes is under the shortest outage worth
  /// seeing, and seven hundred rows still arrive in one answer.
  static const chartBuckets = 720;

  /// One bucket a minute, and never more buckets than the chart can draw.
  ///
  /// A day asks for the cap and gets two-minute buckets, which is what it always
  /// asked for. An hour asks for sixty, because 720 buckets over an hour would
  /// be one every five seconds — finer than the helper samples, and finer than
  /// anything a column this narrow could show.
  static int _bucketsFor(Duration span) =>
      span.inMinutes < chartBuckets ? span.inMinutes : chartBuckets;

  /// Asks for the incidents of the time the helper keeps them.
  ///
  /// They cannot be read out of `query_history`: that answer is ordered oldest
  /// first and capped at two thousand rows, which with several agents running
  /// is a quarter of an hour of measurements and no incidents at all.
  Future<void> refreshIncidents() async {
    final to = _clock().toUtc();
    final from = to.subtract(
      Duration(days: HelperNumber.historyDays.of(snapshot?.helperNumbers)),
    );
    try {
      final payload = await _client.request<Map<String, Object?>>(
        type: 'query_incidents',
        payload: {'from': _timestamp(from), 'to': _timestamp(to), 'limit': 200},
      );
      _incidents = requiredObjectList(
        payload,
        'incidents',
      ).map(Incident.fromJson).toList();
      _helperKnowsIncidents = true;
      _notify();
    } on HelperProtocolException catch (error) {
      if (error.code != 'unknown_request') {
        _fail(error, asked: false);
        return;
      }
      // An older helper cannot answer this. The page then shows what is open
      // now and says nothing it cannot know.
      _helperKnowsIncidents = false;
      _notify();
    } catch (error) {
      _fail(error, asked: false);
    }
  }

  /// A session's own conversation, by the key its row carries
  /// ([AgentSession.conversation]); null when the helper could not say — an
  /// older one does not know the question. The entries read before are
  /// kept, and the helper asked for the ones after them
  /// ([ConversationReader]).
  Future<List<ConversationEntry>?> conversation(String key) =>
      _conversations.read(key);

  /// Whether the helper can answer for incidents that already recovered.
  bool get knowsPastIncidents => _helperKnowsIncidents;

  /// The tracker of [project] (its main checkout), as the helper lists it.
  /// Refusals reach the caller as [HelperProtocolException].
  Future<Map<String, Object?>> trackerList(String project) =>
      _client.request<Map<String, Object?>>(
        type: 'tracker_list',
        payload: {'project': project},
      );

  /// Starts a run of [project]'s routine [key] now, as the owner's Run now
  /// (task 84). Refusals reach the caller as [HelperProtocolException]:
  /// `tracker_routine_running`, `tracker_routine_not_open`.
  Future<void> routineRun(String project, String key) =>
      _client.request<Map<String, Object?>>(
        type: 'routine_run',
        payload: {'project': project, 'routine': key},
      );

  /// Stops the review the app runs of [project]'s task [number], its
  /// program too, as the owner's Stop (task 390). Refusals reach the
  /// caller as [HelperProtocolException]: `tracker_stage_stale` for a
  /// review that goes no more.
  Future<void> reviewStop(String project, int number) =>
      _client.request<Map<String, Object?>>(
        type: 'review_stop',
        payload: {'project': project, 'number': number},
      );

  /// Begins again the review of [project]'s task [number] that waits or was
  /// stopped, as the owner's Try again (task 390). Refusals reach the
  /// caller as [HelperProtocolException]: `tracker_stage_stale` for one
  /// that waits or stands no more.
  Future<void> reviewAgain(String project, int number) =>
      _client.request<Map<String, Object?>>(
        type: 'review_again',
        payload: {'project': project, 'number': number},
      );

  /// Pauses the run [run] of [project]'s routine [routine], or lets it go
  /// on (task 152): shown at once ([routineTasks]), answered once its
  /// command stands. Refusals take the mark back and reach the caller:
  /// `cannot_pause` for a run that cannot stand, or is over.
  Future<void> routinePauseRun(
    String project,
    String routine,
    String run, {
    required bool paused,
  }) async {
    final key = _routineRunKey(project, routine, run);
    _routinePressesAnswered.remove(key)?.call();
    final asked = (paused: paused, at: _clock(), answered: false);
    _routinePausesAsked[key] = asked;
    _notify();
    try {
      await _client.request<Map<String, Object?>>(
        type: 'routine_pause_run',
        payload: {
          'project': project,
          'routine': routine,
          'run': run,
          'paused': paused,
        },
      );
    } catch (_) {
      if (identical(_routinePausesAsked[key], asked)) {
        _routinePausesAsked.remove(key);
        _notify();
      }
      rethrow;
    }
    // The snapshot that shows it may be in already, and the mark gone.
    if (!identical(_routinePausesAsked[key], asked)) return;
    _routinePausesAsked[key] = (paused: paused, at: asked.at, answered: true);
    _routinePressesAnswered.remove(key)?.call();
    _routinePressesAnswered[key] = _ticker(LoadDeskPresses.snapshotLimit, () {
      _routinePressesAnswered.remove(key)?.call();
      if (_routinePausesAsked[key]?.answered ?? false) {
        _routinePausesAsked.remove(key);
      }
      _notify();
    });
    _notify();
  }

  /// Marks the ends [ids] of [project]'s routine [key] announced, and every
  /// one up to [through]: the window showed their banner (task 84).
  Future<void> routineAnnounced(
    String project,
    String key,
    List<String> ids, {
    String? through,
  }) => _client.request<Map<String, Object?>>(
    type: 'routine_announced',
    payload: {
      'project': project,
      'routine': key,
      'ids': ids,
      'through': ?through,
    },
  );

  /// One task, epic, release or routine of [project]'s tracker as its
  /// folder holds it now.
  Future<Map<String, Object?>> trackerTask(String project, TrackerRef ref) =>
      _client.request<Map<String, Object?>>(
        type: 'tracker_task',
        payload: {'project': project, ...trackerRefPayload(ref)},
      );

  /// A page of [project]'s archive index: the rows from [cursor] (the
  /// `next` of the page before; none for the first) at [version], or the
  /// rows [query] finds, or the row of [number]. The answer says `stale`
  /// when the index is no longer at [version], with no rows.
  Future<Map<String, Object?>> trackerArchive(
    String project, {
    String? version,
    String? cursor,
    String? query,
    int? number,
  }) => _client.request<Map<String, Object?>>(
    type: 'tracker_archive',
    payload: {
      'project': project,
      'version': ?version,
      'cursor': ?cursor,
      'query': ?query,
      'number': ?number,
    },
  );

  /// The projects with a tracker the helper knows, as words name their
  /// tasks (task 527).
  Future<Map<String, Object?>> trackerDirectory() =>
      _client.request<Map<String, Object?>>(
        type: 'tracker_directory',
        payload: const {},
      );

  /// What task [number] of [project]'s tracker changed: the stretches of
  /// its work between rounds of review and the owner's returns (task 452);
  /// with [renames], the files that changed their names too, which a helper
  /// before task 382 refuses. With [kept] it is what the helper knew last,
  /// told at once, or `kept` false.
  Future<Map<String, Object?>> taskChanges(
    String project,
    int number, {
    bool renames = false,
    bool kept = false,
  }) => _client.request<Map<String, Object?>>(
    type: 'describe_task_changes',
    payload: {
      'project': project,
      'number': number,
      if (renames) 'renames': true,
      if (kept) 'kept': true,
    },
  );

  /// What the session [key] (`AgentSession.changesKey`) changed: the
  /// stretches of its work between the owner's messages (task 453), as
  /// [taskChanges] says a task's.
  Future<Map<String, Object?>> sessionChanges(
    String key, {
    bool renames = false,
    bool kept = false,
  }) => _client.request<Map<String, Object?>>(
    type: 'describe_task_changes',
    payload: {
      'session': key,
      if (renames) 'renames': true,
      if (kept) 'kept': true,
    },
  );

  /// [keepChangeTexts] with what is kept of session [key] under the name
  /// [record].
  Future<void> keepSessionTexts(
    String key,
    String record,
    List<String> blobs,
  ) => _client.request<Map<String, Object?>>(
    type: 'keep_change_texts',
    payload: {'session': key, 'record': record, 'blobs': blobs},
  );

  /// [taskChangesFiles] of session [key], from what is kept of it under the
  /// name [record].
  Future<Map<String, Object?>> sessionChangesFiles(
    String key, {
    String? record,
    ({int from, int? to})? between,
    int offset = 0,
  }) => _client.request<Map<String, Object?>>(
    type: 'task_changes_files',
    payload: {
      'session': key,
      'record': ?record,
      ..._changedBetween(between, offset),
    },
  );

  /// The owner's comments sent on what is kept of session [key] under the
  /// name [record] (task 453): `line_comments`.
  Future<Map<String, Object?>> sessionComments(String key, String record) =>
      _client.request<Map<String, Object?>>(
        type: 'session_comments',
        payload: {'session': key, 'record': record},
      );

  /// Sends the owner's [packet] of comments on what is kept of session [key]
  /// under the name [record], for the session in [process]. With [typed] the
  /// window has a console to type it into, and is answered the `text` and
  /// the `word` it says that by ([trackerEventsSeen]); else the helper
  /// leaves the session a note at once.
  Future<Map<String, Object?>> sendSessionComments(
    String key,
    String record,
    Map<String, Object?> packet, {
    required bool typed,
    TrackerProcess? process,
  }) => _client.request<Map<String, Object?>>(
    type: 'session_comments_send',
    payload: {
      'session': key,
      'record': record,
      'typed': typed,
      'packet': packet,
      'process': ?process?.toJson(),
    },
  );

  /// Closes the owner's comment [comment] of [sessionComments], or opens it
  /// again.
  Future<void> closeSessionComment(
    String key,
    String record,
    int comment, {
    required bool closed,
  }) => _client.request<Map<String, Object?>>(
    type: 'session_comment_closed',
    payload: {
      'session': key,
      'record': record,
      'comment': comment,
      'closed': closed,
    },
  );

  static Map<String, Object?> _changedBetween(
    ({int from, int? to})? between,
    int offset,
  ) => {
    if (between == null)
      'uncommitted': true
    else ...{
      'from': between.from,
      'to': between.to,
    },
    'offset': offset,
  };

  /// Keeps the texts [blobs] with the changes of task [number] of
  /// [project]: the owner's comments stand on them (task 382).
  Future<void> keepChangeTexts(
    String project,
    int number,
    List<String> blobs,
  ) => _client.request<Map<String, Object?>>(
    type: 'keep_change_texts',
    payload: {'project': project, 'number': number, 'blobs': blobs},
  );

  /// The files a part of task [number]'s work changed, [between] two of its
  /// boundaries or the uncommitted ones, from the place [offset] in the
  /// list; `next` is where the rest begins.
  Future<Map<String, Object?>> taskChangesFiles(
    String project,
    int number, {
    ({int from, int? to})? between,
    int offset = 0,
  }) => _client.request<Map<String, Object?>>(
    type: 'task_changes_files',
    payload: {
      'project': project,
      'number': number,
      ..._changedBetween(between, offset),
    },
  );

  /// An archived task or epic of [project]'s tracker, as its snapshot in
  /// the helper's cache holds it, with its row of the index; a snapshot
  /// whose commit is gone answers `lost` with the row alone.
  Future<Map<String, Object?>> trackerArchivedTask(
    String project,
    int number,
  ) => _client.request<Map<String, Object?>>(
    type: 'tracker_archived_task',
    payload: {'project': project, 'number': number},
  );

  /// A closed routine of [project]'s tracker, as its snapshot holds it, with
  /// its row of the routines' archive and its runs (task 426).
  Future<Map<String, Object?>> trackerArchivedRoutine(
    String project,
    String key,
  ) => _client.request<Map<String, Object?>>(
    type: 'tracker_archived_routine',
    payload: {'project': project, 'routine': key},
  );

  /// Makes one change to [project]'s tracker; answers with the list as it
  /// stands after it, the number a new task, epic or release got (`made`),
  /// the numbers the change sent into the archive (`archived`) and the
  /// events the window is to print into their holders' consoles
  /// (`events`). [typing] is the session whose console the window is to
  /// type the owner's words of the change into; a helper that knows another
  /// one to hear them leaves it a note and names it (`recipient`).
  /// [typingProcess] is that console's process, when known: another process
  /// under the same id may hold the item (task 179).
  Future<Map<String, Object?>> trackerChange(
    String project,
    Map<String, Object?> change, {
    String? typing,
    TrackerProcess? typingProcess,
  }) => _client.request<Map<String, Object?>>(
    type: 'tracker_change',
    payload: {
      'project': project,
      'change': change,
      'typing': ?typing,
      if (typing != null) 'typing_process': ?typingProcess?.toJson(),
    },
  );

  /// Looks at the workflow files or changes one by [action] of
  /// `tracker_workflow`: the owner's own and the standard, and with
  /// [project] (its main checkout) the project's copy; [scope] (`user` or
  /// `project`) says which `replace_with_standard` writes over. Answers the
  /// files as they are after it, and the one to open (`path`). [fields]
  /// carry the rest of the action: a press on a stage's notes, `stage`,
  /// `task`, `at` and `text` (task 103); a new type, `name`, `base`,
  /// `sign`, `colour` and `icon`, and a type's look, `key`, `sign`,
  /// `colour` and `icon` (task 424), whose answer names the type's `key`
  /// too. Refusals reach the caller as [HelperProtocolException].
  Future<Map<String, Object?>> trackerWorkflow(
    String action, {
    String? project,
    String? scope,
    Map<String, Object?> fields = const {},
  }) => _client.request<Map<String, Object?>>(
    type: 'tracker_workflow',
    payload: {
      'project': ?project,
      'action': action,
      'scope': ?scope,
      ...fields,
    },
  );

  /// The analytics of [project]'s tracker over a period, [ask] the rest of
  /// the payload (`days` or `since`): `tracker_analytics` (task 269).
  /// Refusals reach the caller as [HelperProtocolException].
  Future<Map<String, Object?>> trackerAnalytics(
    String project,
    Map<String, Object?> ask,
  ) => _client.request<Map<String, Object?>>(
    type: 'tracker_analytics',
    payload: {'project': project, ...ask},
  );

  /// Tells the helper the window printed the events [ids] of [project]'s
  /// tracker into their holders' consoles: it leaves them no note.
  Future<void> trackerEventsSeen(String project, List<String> ids) =>
      _client.request<Map<String, Object?>>(
        type: 'tracker_events_seen',
        payload: {'project': project, 'ids': ids},
      );

  /// Tells the helper the window did not get the events or words [ids] of
  /// [project]'s tracker to their holders: it leaves them as notes now
  /// (tasks 178 and 180).
  Future<void> trackerEventsMissed(String project, List<String> ids) =>
      _client.request<Map<String, Object?>>(
        type: 'tracker_events_missed',
        payload: {'project': project, 'ids': ids},
      );

  /// Tells the helper the window keeps the events or words [ids] of
  /// [project]'s tracker waiting for a console that asks the owner
  /// something where its prompt was: it holds their notes a whole patience
  /// more (task 411). The ids it no longer holds, told as notes already,
  /// it answers gone: the window types none of them (codex review of task
  /// 411, round 1, finding 3).
  Future<Set<String>> trackerEventsWait(
    String project,
    List<String> ids,
  ) async {
    final answer = await _client.request<Map<String, Object?>>(
      type: 'tracker_events_wait',
      payload: {'project': project, 'ids': ids},
    );
    return switch (answer['gone']) {
      final List<Object?> gone => {...gone.whereType<String>()},
      _ => const {},
    };
  }

  /// Marks the lead of epic [number] of [project]'s tracker as ending and
  /// asks it to wrap up (`tracker_end_session`, task 530). Whether anything
  /// changed; refusals reach the caller as [HelperProtocolException].
  Future<bool> trackerEndSession(String project, int number) async {
    final answer = await _client.request<Map<String, Object?>>(
      type: 'tracker_end_session',
      payload: {'project': project, 'number': number, 'action': 'ask'},
    );
    return answer['changed'] == true;
  }

  /// Has the panel read its rows anew, though nothing came from the helper:
  /// the owner kept a session that had finished (task 583), and its row and
  /// card say so no more.
  void readRowsAnew() => notifyListeners();

  /// Keeps the session [session] of [vendor], which is ending
  /// (`keep_session`, task 583): the helper takes its mark away, and does not
  /// ask of it again till the owner writes to it. Refusals reach the caller as
  /// [HelperProtocolException], one from an older helper among them.
  Future<void> keepSession(AgentVendor vendor, String session) async {
    await _client.request<Map<String, Object?>>(
      type: 'keep_session',
      payload: {'vendor': agentVendorToJson(vendor), 'session': session},
    );
  }

  /// Borrows every note of the tracker's box of the sleeping [holder]
  /// (`claude <id>`, `codex <thread>`), the window having woken it to type
  /// them in: `tracker_notes_take` (task 277). The helper keeps them aside
  /// till [trackerNotesDone] or [trackerNotesReturn] names them, and puts
  /// them back into the box itself after two minutes. None when the box is
  /// empty. Refusals reach the caller as [HelperProtocolException].
  Future<List<TrackerNote>> trackerNotesTake(String holder) async {
    final answer = await _client.request<Map<String, Object?>>(
      type: 'tracker_notes_take',
      payload: {'holder': holder},
    );
    return switch (answer['notes']) {
      final List<Object?> notes => [
        for (final note in notes)
          if (note case {'id': final String id, 'text': final String text}
              when id.isNotEmpty && text.isNotEmpty)
            (id: id, text: text),
      ],
      _ => const [],
    };
  }

  /// Tells the helper the notes [ids] it lent by [trackerNotesTake] went
  /// into [holder]'s prompt with Enter: `tracker_notes_done` (task 277).
  /// It lets them go. Refusals reach the caller as
  /// [HelperProtocolException].
  Future<void> trackerNotesDone(String holder, List<String> ids) =>
      _client.request<Map<String, Object?>>(
        type: 'tracker_notes_done',
        payload: {'holder': holder, 'ids': ids},
      );

  /// Gives the notes [ids] lent by [trackerNotesTake] back into [holder]'s
  /// box, as they were, waking it as before: its console dropped them, or
  /// the window went first. `tracker_notes_return` (task 277). Refusals
  /// reach the caller as [HelperProtocolException].
  Future<void> trackerNotesReturn(String holder, List<String> ids) =>
      _client.request<Map<String, Object?>>(
        type: 'tracker_notes_return',
        payload: {'holder': holder, 'ids': ids},
      );

  /// What the rules are and what each is running at.
  ///
  /// The helper is asked rather than told: it owns the facts, this side owns the
  /// sentences. An older helper cannot answer, and that is not an error worth
  /// showing — the section simply says it cannot be configured from here.
  Future<void> refreshRules() async {
    final at = _rulesAskedAt = _ruleSettings;
    try {
      final payload = await _client.request<Map<String, Object?>>(
        type: 'describe_rules',
        payload: const {},
      );
      _rules = requiredObjectList(
        payload,
        'rules',
      ).map(RuleDescription.fromJson).toList();
      _rulesAt = at;
      _helperKnowsRules = true;
      _notify();
    } on HelperProtocolException catch (error) {
      if (error.code != 'unknown_request') {
        _fail(error, asked: false);
        return;
      }
      _helperKnowsRules = false;
      _notify();
    } catch (error) {
      _fail(error, asked: false);
    }
  }

  /// The settings the helper's description of the rules depends on: the
  /// sensitivities, how often Telegram repeats an alert, how long a shut lid
  /// is held, the charge it is let go at and the owner's own numbers. None
  /// before the first snapshot.
  _RuleSettings? get _ruleSettings => switch (_snapshot?.settings) {
    final settings? => (
      grades: settings.ruleSensitivities,
      repeat: settings.telegramUpdateInterval,
      lid: settings.lidHoldTimeLimit,
      charge: HelperNumber.lidReleaseCharge.of(_snapshot?.helperNumbers),
      numbers: HelperNumber.ofRules(_snapshot?.helperNumbers),
    ),
    null => null,
  };

  /// [_ruleSettings] as they were when the rules at hand were asked for, and
  /// when they were last asked for at all.
  _RuleSettings? _rulesAt;
  _RuleSettings? _rulesAskedAt;

  /// Asks for the rules again once the settings they go by are others,
  /// whoever changed them: an incident would be explained by the old numbers.
  void _followRuleSettings() {
    final now = _ruleSettings;
    if (now == null) return;
    // Asked for before there was a snapshot to compare with.
    _rulesAt ??= now;
    final asked = _rulesAskedAt ??= now;
    if (asked.repeat == now.repeat &&
        asked.lid == now.lid &&
        asked.charge == now.charge &&
        mapEquals(asked.numbers, now.numbers) &&
        mapEquals(asked.grades, now.grades)) {
      return;
    }
    if (_helperKnowsRules) unawaited(refreshRules());
  }

  /// The rules as the helper last described them, each running at the
  /// sensitivity it has now, asked or in force, though the helper has not
  /// described it so yet. Its thresholds stay the ones the helper gave: the
  /// numbers are the helper's to say. A grade chosen takes the owner's own
  /// numbers back at once, too.
  List<RuleDescription> get rules {
    final described = _rulesAt?.grades ?? const {};
    final grades = settings.ruleSensitivities;
    RuleDescription graded(RuleDescription rule) =>
        grades[rule.id] == described[rule.id]
        ? rule
        : switch (grades[rule.id]) {
            // At its default the setting is not carried.
            null => rule.runningAt(RuleSensitivity.medium),
            final name => switch (sensitivityFromWire(name)) {
              final value? => rule.runningAt(value),
              null => rule,
            },
          };
    return List.unmodifiable([
      for (final rule in _rules)
        if (rule.ownNumbers && !_hasOwnNumbers(rule.id))
          graded(rule).withoutOwnNumbers
        else
          graded(rule),
    ]);
  }

  /// The kinds of events a routine may wait for that never come as things
  /// stand, and why: as the helper tells it of a routine's own
  /// (`RoutineTaskSummary.deaf`), for its form to say before one is made (task
  /// 383).
  Map<String, RoutineDeafness> get deafEvents {
    if (!settings.monitoringEnabled) {
      return {
        for (final kind in routineEventKinds.keys)
          kind: RoutineDeafness.monitoring,
      };
    }
    final off = {
      for (final rule in rules)
        if (rule.sensitivity == RuleSensitivity.off) rule.id,
    };
    final disk = HelperNumber.ofRules(
      _snapshot?.helperNumbers,
      'low_disk_space',
    );
    // Its four numbers, by GiB and by percent: nought is none.
    if (disk.length == 4 && disk.values.every((number) => number == 0)) {
      off.add('low_disk_space');
    }
    return {
      for (final kind in routineEventKinds.keys)
        if (!ruleShown(kind))
          kind: RoutineDeafness.notHere
        else if (off.contains(kind))
          kind: RoutineDeafness.off,
    };
  }

  /// Whether the owner's numbers of [ruleId] still stand, though the helper
  /// has not described the rule without them yet.
  bool _hasOwnNumbers(String ruleId) =>
      _settingsAsked[HelperSetting.incidentKey(ruleId)]?.dropsNumbersOf ==
          null &&
      HelperNumber.ofRules(_snapshot?.helperNumbers, ruleId).isNotEmpty;

  /// Chooses the grade [value] for [ruleId], which takes the owner's own
  /// numbers of it back, or with [keepNumbers] turns it on with them.
  Future<bool> gradeRule(
    String ruleId,
    RuleSensitivity value, {
    bool keepNumbers = false,
  }) => _changeSetting(
    HelperSetting.incident(ruleId),
    value,
    keepNumbers: keepNumbers,
    dropsNumbersOf: keepNumbers || value == RuleSensitivity.off ? null : ruleId,
  );

  /// Where the chart turns orange and red: the load rule's own thresholds at
  /// the setting it runs at, or the rule's medium band until the helper has
  /// said.
  LoadBands get loadBands => LoadBands.of(_rules) ?? LoadBands.fallback;

  /// Whether the helper can say what its rules are.
  bool get knowsRules => _helperKnowsRules;

  /// Asks for [chartSpan] of host history thinned into buckets.
  ///
  /// A helper from before this route answers `unknown_request`. That is not an
  /// error worth showing: the chart falls back to the hour `query_history` can
  /// hold, and it names the span it actually got either way.
  Future<void> refreshHostSeries() async {
    final series = await _askHostSeries(chartSpan);
    if (series == null) return;
    _hostSeries = series;
    _notify();
  }

  /// Asks for [glanceSpan] the same way, for the side panels. Nothing to ask
  /// when [chartSpan] is as much already.
  Future<void> refreshGlanceSeries() async {
    if (chartSpan == glanceSpan) return;
    final span = glanceSpan;
    _glanceAskedAt = _clock();
    final series = await _askHostSeries(span);
    // The span may have changed meanwhile: its own answer is on its way.
    if (series == null || span != glanceSpan) return;
    _glanceSeries = series;
    _notify();
  }

  /// When [glanceSpan] was last asked for.
  DateTime? _glanceAskedAt;

  /// Asks for a span longer than a day again once an hour: [_liveSamples]
  /// hold a day and more, and a window open longer would have a hole between
  /// them and what the helper answered days ago (task 565).
  void _keepGlanceWhole() {
    final asked = _glanceAskedAt;
    if (asked == null || glanceSpan <= const Duration(hours: 24)) return;
    if (_clock().difference(asked) < const Duration(hours: 1)) return;
    _note?.call('charts: asked again for ${glanceSpan.inHours} hours');
    unawaited(refreshGlanceSeries());
  }

  /// One answer of `query_host_series`, or nothing when there is none to
  /// keep. A helper from before the route is remembered as such and the chart
  /// falls back to the hour `query_history` holds.
  Future<HostSeries?> _askHostSeries(Duration span) async {
    final to = _clock().toUtc();
    final from = to.subtract(span);
    try {
      final payload = await _client.request<Map<String, Object?>>(
        type: 'query_host_series',
        payload: {
          'from': _timestamp(from),
          'to': _timestamp(to),
          'buckets': _bucketsFor(span),
        },
      );
      _helperKnowsHostSeries = true;
      return HostSeries.fromJson(payload);
    } on HelperProtocolException catch (error) {
      if (error.code != 'unknown_request') {
        _fail(error, asked: false);
        return null;
      }
      _helperKnowsHostSeries = false;
      _notify();
      return null;
    } catch (error) {
      _fail(error, asked: false);
      return null;
    }
  }

  Future<void> refreshHistory() async {
    final to = _clock().toUtc();
    final from = to.subtract(historyWindow);
    final page = await _attempt(
      asked: false,
      () async => HistoryPage.fromJson(
        await _client.request<Map<String, Object?>>(
          type: 'query_history',
          payload: {
            'from': _timestamp(from),
            'to': _timestamp(to),
            // The helper reads two thousand rows and then shares that budget
            // between the three lists. Asking for exactly that many is what
            // keeps it from dropping rows it has already read.
            'limit': 2000,
          },
        ),
      ),
    );
    if (page == null) return;
    _history = page;
    _notify();
  }

  /// Changes one setting of the helper's.
  ///
  /// The windows show it from the press on ([settings]), laid over the
  /// helper's last word, so that another setting changed meanwhile, by the
  /// other window, a session or a hand in the file, shows too. A refusal takes
  /// it back, unless the same setting was pressed again since. Answers whether
  /// it is written.
  Future<bool> changeSetting<T extends Object>(
    HelperSetting<T> setting,
    T value,
  ) => _changeSetting(setting, value);

  Future<bool> _changeSetting<T extends Object>(
    HelperSetting<T> setting,
    T value, {
    bool keepNumbers = false,
    String? dropsNumbersOf,
  }) {
    final asked = _SettingAsked(
      laid: (settings) => setting.laid(settings, value),
      after: _settingsAsked[setting.key],
      dropsNumbersOf: dropsNumbersOf,
    );
    _settingsAsked[setting.key] = asked;
    _notify();
    return _command(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'change_setting',
          payload: {
            'key': setting.key,
            'value': setting.wire(value),
            if (keepNumbers) 'keep_numbers': true,
          },
        );
        asked.answered = true;
      } catch (_) {
        // Before the refusal is put in words, so they are in the language
        // back on screen.
        asked.answered = true;
        if (_settingsAsked[setting.key] == asked) {
          _settingsAsked.remove(setting.key);
        }
        rethrow;
      }
    });
  }

  /// The changes of the settings under the owner's lock that wait for their
  /// press, without those just answered.
  List<SettingAsk> get settingAsks => [
    for (final ask in _snapshot?.settingAsks ?? const <SettingAsk>[])
      if (!_settingAsksAnswered.containsKey(ask.id)) ask,
  ];

  /// How many more wait than the snapshot carries.
  int get settingAsksMore => _snapshot?.settingAsksMore ?? 0;

  /// The owner's answer to the ask [id]: the setting changes, or stays as it
  /// is. The plaque goes at the press; a refusal brings it back.
  Future<bool> answerSettingAsk(String id, {required bool change}) {
    _settingAsksAnswered[id] = false;
    _notify();
    return _command(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'answer_setting_ask',
          payload: {'id': id, 'change': change},
        );
        _settingAsksAnswered[id] = true;
      } catch (_) {
        _settingAsksAnswered.remove(id);
        rethrow;
      }
    });
  }

  /// The asks the owner has answered, until a snapshot says what came of it:
  /// whether the helper has taken the answer. The same line written into the
  /// file again is an ask under the same id, and shows again.
  final _settingAsksAnswered = <String, bool>{};

  /// The settings asked of the helper and not shown yet, by key: the last ask
  /// of each.
  final _settingsAsked = <String, _SettingAsked>{};

  /// Takes away what [snapshot], the helper's word now, answers: it has
  /// written the setting and says what it has, or says the same already. An
  /// earlier ask of the same setting still on its way says nothing of the
  /// later one.
  void _settleSettingsAsked(Snapshot snapshot) => _settingsAsked.removeWhere(
    (_, asked) =>
        asked.answered ||
        (asked.after?.answered ?? true) &&
            asked.laid(snapshot.settings) == snapshot.settings &&
            (asked.dropsNumbersOf == null ||
                HelperNumber.ofRules(
                  snapshot.helperNumbers,
                  asked.dropsNumbersOf,
                ).isEmpty),
  );

  /// One click to the window the work is going on in.
  ///
  /// Its own terminal when it has one; the terminal it was started from when it
  /// has not. A session started by another session gets no terminal of its own —
  /// measured 2026-09-09 — and its work happens in the tab of the one that
  /// started it, which is where the owner asked to be taken (his word, the same
  /// day). Which terminal that is the helper says; this side only chooses
  /// between the two names it is given.
  ///
  /// The host finds the window by that name, or it does not — no terminal this
  /// build can talk to, a closed tab — and then nothing happens at all. The
  /// dashboard used to open in its place as the nearest thing to what was asked
  /// for; the owner had it taken out 2026-09-12, first for the sessions with no
  /// terminal to reach and then for every other refusal: a window he did not
  /// press for is worse than a press that does nothing. What came of the press
  /// is written to the system log by the host, which is where a click that did
  /// nothing is told apart from a click that never arrived.
  Future<void> activateSession(AgentSession session) async {
    if (session.reachableTty case final tty?) {
      // The channel that finds windows is served on the dashboard's engine
      // only. Asked from the panel's, it answers `MissingPluginException`; the
      // panel has its own way to the host, and this is the guard every other
      // call from here already carries.
      if (!speaksToHost) return;
      // The answer is the host's business: nothing here acts on it, and a
      // channel that is not there must not throw out of a press.
      await _native.activateTerminal(tty).catchError((Object _) => false);
    }
  }

  /// Whether macOS lets Saqlume record the screen: what the capture card
  /// says. A host that cannot say is a no, which only offers the button.
  Future<bool> screenRecordingAllowed() async {
    if (!speaksToHost) return false;
    return _native.screenRecordingAllowed().onError((_, _) => false);
  }

  /// Puts Saqlume in macOS's list of apps that may record the screen and opens
  /// that pane of System Settings, where the owner turns it on.
  Future<void> askForScreenRecording() async {
    if (!speaksToHost) return;
    // A channel that is not there must not throw out of a press.
    await _native.askForScreenRecording().onError((_, _) {});
  }

  /// The owner's answers to [picker], one a question in its order, null
  /// for a question left unanswered: Saqlume's picker guard hands them to
  /// Claude Code as the picker's own, leaving that question out. `false`
  /// when the picker no longer waits — the terminal answered first, the turn
  /// ended; null when the answers did not reach it — no helper, or the
  /// helper refused them — and the window says so.
  Future<bool?> answerPicker(PendingPicker picker, List<String?> answers) =>
      _attempt<bool>(() async {
        final payload = await _client.request<Map<String, Object?>>(
          type: 'answer_picker',
          payload: {
            'vendor': 'claude',
            'session_id': picker.sessionId,
            'id': picker.id,
            'answers': answers,
          },
        );
        return payload['taken'] == true;
      });

  /// The owner's Esc on [picker]'s card: Saqlume's picker guard takes the
  /// question back from the session as Esc in the terminal does, the turn
  /// stopped. `false` when the picker no longer waits — the terminal or
  /// the turn's end was first; null when the Esc did not reach it — no
  /// helper, or one that does not know it — and the card says so. The
  /// owner's task 209: Esc in the picker «снимает вопрос в самой сессии».
  Future<bool?> declinePicker(PendingPicker picker) => _attempt<bool>(() async {
    final payload = await _client.request<Map<String, Object?>>(
      type: 'decline_picker',
      payload: {
        'vendor': 'claude',
        'session_id': picker.sessionId,
        'id': picker.id,
      },
    );
    return payload['taken'] == true;
  });

  /// The owner's answer to the question of permission [ask], the one at
  /// [option] among its answers: Saqlume's permission guard hands it to
  /// Claude Code as the hook's decision. `false` when the question no
  /// longer waits — the terminal answered first — or the helper did not
  /// offer it; null when the answer did not reach it — no helper, or the
  /// helper refused it — and the window says so. The owner's word on the
  /// trial of task 195: «список с ответом из Беседы, как у пикера».
  Future<bool?> answerPermission(PermissionAsk ask, int option) async {
    final (id, session) = (ask.id, ask.sessionId);
    if (id == null || session == null) return false;
    return _attempt<bool>(() async {
      final payload = await _client.request<Map<String, Object?>>(
        type: 'answer_permission',
        payload: {
          'vendor': 'claude',
          'session_id': session,
          'id': id,
          'option': option,
        },
      );
      return payload['taken'] == true;
    });
  }

  /// The owner has seen that this session is waiting for him.
  ///
  /// A row he clicked in the second the agent answered is not an error on either
  /// side: the helper says nothing changed, and nothing did.
  ///
  /// The row is seen from the press on ([agentRows]), and the robot of the
  /// status bar stops calling for it, until a snapshot says the same; a
  /// refusal takes it back.
  ///
  /// The press is on the episode the row shows, named by its beginning: a
  /// session that has gone on to another — its turn ended on the question,
  /// codex asked again after one he saw — calls for the new one (task 403).
  Future<void> acknowledgeSession(String sessionId) {
    final row = _snapshot?.agents
        .where((row) => row.id == sessionId)
        .firstOrNull;
    final since = row == null ? null : _episodeSince(row);
    final key = _seenKey(sessionId, since);
    _seenAsked.add(key);
    _announceWaitingNow();
    _notify();
    return _attempt(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'acknowledge_session',
          payload: {
            'session_id': sessionId,
            if (since != null) 'since': _timestamp(since),
          },
        );
      } catch (_) {
        // Taken back before the refusal is put in words, as a silence is.
        _seenAsked.remove(key);
        _announceWaitingNow();
        rethrow;
      }
    });
  }

  /// When the episode [row] calls for began, as the helper weighs a press
  /// on it: the wait, the limit it overran, the job holding it, or codex's
  /// question.
  static DateTime? _episodeSince(AgentSession row) => row.isWaitingForOwner
      ? row.waitingSince
      : row.isWaitOverdue
      ? row.waiting!.since
      : row.jobHeldSince ?? row.askedMidTurnSince;

  /// The name of a session's episode among those he pressed «Видел» on.
  static String _seenKey(String id, DateTime? since) =>
      '$id@${since?.toIso8601String() ?? ''}';

  /// Whether the owner pressed «Видел» on the episode [row] shows.
  bool _seenPressed(AgentSession row) =>
      _seenAsked.contains(_seenKey(row.id, _episodeSince(row)));

  /// The processes a stop was confirmed on, by [TopConsumer.identity]: each
  /// leaves the list at once, until a snapshot comes without it or the stop
  /// does not go clean. The owner's word of 2026-10-30, «сразу делать то,
  /// что ожидаем».
  final _stoppedProcesses = <String, TopConsumer>{};

  /// The processes the panel lists: the helper's, less those a stop was
  /// confirmed on, with the pins pressed and not yet shown ([setProcessPin])
  /// worn and placed as the helper places them — group by group, each
  /// by load — and cut to a shorter length asked ([changeSetting]) as the
  /// helper cuts: by rows ([TopConsumer.rowKey]), so many pinned rows and so
  /// many busy ones, and every orphan.
  List<TopConsumer> get topConsumers {
    final placed = _placedConsumers;
    final rows = processRowsAsked ? settings.compactProcessRows : null;
    if (rows == null) return placed;
    return _cutToRows(placed, rows).kept;
  }

  /// How many pinned rows did not fit the room the list has: the helper's
  /// count, and those a shorter length asked cuts away.
  int get pinnedHidden {
    final helpers = _snapshot?.pinnedHidden ?? 0;
    final rows = processRowsAsked ? settings.compactProcessRows : null;
    if (rows == null) return helpers;
    return helpers + _cutToRows(_placedConsumers, rows).pinnedCut;
  }

  /// [placed] cut to [rows] rows of pins and [rows] busy rows, every orphan
  /// kept, and how many pinned rows the cut took away.
  static ({List<TopConsumer> kept, int pinnedCut}) _cutToRows(
    List<TopConsumer> placed,
    int rows,
  ) {
    final kept = <TopConsumer>[];
    final pinnedRows = <String>{};
    final busyRows = <String>{};
    final cutPinned = <String>{};
    for (final consumer in placed) {
      final key = consumer.rowKey;
      // A pinned orphan stays with the pins, where the owner asked to see it.
      final room = consumer.pinned
          ? pinnedRows
          : consumer.orphaned
          ? null
          : busyRows;
      if (room == null || room.contains(key)) {
        kept.add(consumer);
      } else if (room.length < rows) {
        room.add(key);
        kept.add(consumer);
      } else if (consumer.pinned) {
        cutPinned.add(key);
      }
    }
    return (kept: kept, pinnedCut: cutPinned.length);
  }

  /// [topConsumers] before a length asked cuts it.
  List<TopConsumer> get _placedConsumers {
    final helpers = _snapshot?.topConsumers ?? const <TopConsumer>[];
    final consumers = _stoppedProcesses.isEmpty
        ? helpers
        : [
            for (final consumer in helpers)
              if (!_stoppedProcesses.containsKey(consumer.identity)) consumer,
          ];
    if (_pinsAsked.isEmpty) return consumers;
    final worn = [
      for (final consumer in consumers)
        switch (_pinsAsked[consumer.programName]) {
          (:final pinned, ask: _, answered: _) when consumer.pinned != pinned =>
            consumer.withPinned(pinned),
          _ => consumer,
        },
    ];
    final places = {
      for (final (place, consumer) in worn.indexed) consumer: place,
    };
    return worn..sort(
      (a, b) => a.group != b.group
          ? a.group.index.compareTo(b.group.index)
          : a.cpuCores != b.cpuCores
          ? b.cpuCores.compareTo(a.cpuCores)
          : places[a]!.compareTo(places[b]!),
    );
  }

  /// The pinned programs with no process running: the helper's, and a pinned
  /// one whose last process a stop was confirmed on, as the helper will say
  /// once it is gone.
  List<String> get pinnedNotRunning {
    final helpers = _snapshot?.pinnedNotRunning ?? const <String>[];
    // A pin let go takes its line away at once.
    final named = _pinsAsked.isEmpty
        ? helpers
        : [
            for (final program in helpers)
              if (_pinsAsked[program]?.pinned != false) program,
          ];
    if (_stoppedProcesses.isEmpty) return named;
    final running = {for (final consumer in topConsumers) consumer.programName};
    final gone = {
      for (final process in _stoppedProcesses.values)
        if (process.pinned && !running.contains(process.programName))
          process.programName,
    };
    return [...named, ...gone.where((name) => !named.contains(name))];
  }

  /// A stop the owner confirmed on [process]: its row goes now.
  void showStoppedProcess(TopConsumer process) {
    final identity = process.identity;
    if (identity == null) return;
    _stoppedProcesses[identity] = process;
    _notify();
  }

  /// The stop on [process] did not go clean: its row comes back.
  void forgetStoppedProcess(TopConsumer process) {
    if (_stoppedProcesses.remove(process.identity) == null) return;
    _notify();
  }

  /// The sessions a stop or an unload was confirmed on, and when: each row
  /// stands as it will once its process is gone, until a snapshot comes
  /// without the process or the stop does not go clean. See [showStopped].
  final _stopped = <String, DateTime>{};

  /// A stop the owner confirmed on [sessionId]: its row goes now, or stands
  /// as its conversation unloaded, rather than when the helper next looks.
  void showStopped(String sessionId) {
    _stopped[sessionId] = _clock();
    _notify();
  }

  /// The stop on [sessionId] did not go clean: its row comes back as the
  /// helper sends it.
  void forgetStopped(String sessionId) {
    if (_stopped.remove(sessionId) == null) return;
    _notify();
  }

  /// [row] as a confirmed stop leaves it: its conversation unloaded, or
  /// nothing — nothing too when the helper already sends the conversation
  /// unloaded ([unloaded], by job and thread) beside the process it keeps a
  /// cycle longer.
  AgentSession? _asStopped(AgentSession row, Set<String> unloaded) {
    final at = _stopped[row.id];
    if (at == null || row.unloaded != null) return row;
    if (unloaded.contains(row.jobId) || unloaded.contains(row.threadId)) {
      return null;
    }
    return row.stoppedAt(at);
  }

  /// The episodes the owner said he has seen and the helper still sends
  /// unseen, by [_seenKey]: see [acknowledgeSession].
  final _seenAsked = <String>{};

  /// [row] as the owner left it: seen, if he pressed «Видел» on it and the
  /// helper has not said so yet.
  AgentSession _asMarked(AgentSession row) => switch (_ownAsked[row.id]) {
    final own? when row.own != own => row.withOwn(own),
    _ => row,
  };

  AgentSession _asSeen(AgentSession row) =>
      row.attention == SessionAttention.unseen && _seenPressed(row)
      ? row.seen()
      : row;

  /// The owner stops watching this session, or watches it again.
  ///
  /// Asked of the helper rather than written into the settings from here: the
  /// compact panel is where he does this, and a second window sending settings
  /// whole would race the first for every other field in them.
  ///
  /// The row shows it from the press on ([settings]), until a snapshot says
  /// the same; a refusal takes it back.
  Future<void> setSessionTracking(String sessionId, {required bool muted}) {
    final asked = (muted: muted, at: _clock());
    _trackingAsked[sessionId] = asked;
    _announceWaitingNow();
    _notify();
    return _attempt(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_session_tracking',
          payload: {'session_id': sessionId, 'muted': muted},
        );
      } catch (_) {
        // Taken back before the refusal is put in words, as a switch is. A
        // later press on the same row owns the row instead.
        if (identical(_trackingAsked[sessionId], asked)) {
          _trackingAsked.remove(sessionId);
          _announceWaitingNow();
        }
        rethrow;
      }
    });
  }

  /// The silences asked of rows the helper has not shown yet, by session:
  /// whether it is to be silenced, and when it was asked.
  final _trackingAsked = <String, ({bool muted, DateTime at})>{};

  /// Makes a session Saqlume's, or no longer: by its id when the owner
  /// presses its row, by its job when the window has just launched it and
  /// has no row yet. A job's mark the helper keeps until the job's row comes.
  /// `false` when the helper refused it, or was not there to ask.
  ///
  /// With [banner] false a refusal says nothing on screen and a success
  /// clears nothing: the window's retry of a mark already refused once.
  ///
  /// The [row] pressed, when there is one, wears the mark from the press on
  /// ([agentRows]) until a snapshot says the same; a refusal takes it back.
  Future<bool> setSessionOwn({
    String? sessionId,
    String? jobId,
    String? row,
    required bool own,
    bool banner = true,
  }) async {
    assert((sessionId == null) != (jobId == null), 'one of the two, not both');
    if (row != null) {
      _ownAsked[row] = own;
      _notify();
    }
    Future<void> mark() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_session_own',
          payload: {'session_id': ?sessionId, 'job_id': ?jobId, 'own': own},
        );
      } catch (_) {
        // Taken back before the refusal is put in words, as a silence is.
        if (row != null && _ownAsked[row] == own) _ownAsked.remove(row);
        rethrow;
      }
    }

    if (banner) return _command(mark);
    try {
      await mark();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The marks asked of rows the helper has not shown yet, by row: whether
  /// it is to be Saqlume's. See [setSessionOwn].
  final _ownAsked = <String, bool>{};

  /// The owner pins a program to the top of the list of processes, or lets it
  /// go. Written by the helper, like the muting above: the panel is where he
  /// pins, and a window sending the whole settings object back would race it.
  ///
  /// The list wears it from the press on ([topConsumers]), until the helper
  /// shows it; a refusal takes it back. The helper composes the list again
  /// on a pin rather than waiting for the next measurement, so the first
  /// snapshot after the answer is its word, as for [setPanelFold].
  Future<void> setProcessPin(String programName, {required bool pinned}) {
    final asked = (pinned: pinned, ask: ++_pinAsks, answered: false);
    _pinsAsked[programName] = asked;
    _notify();
    return _attempt(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_process_pin',
          payload: {'program_name': programName, 'pinned': pinned},
        );
        if (_pinsAsked[programName] == asked) {
          _pinsAsked[programName] = (
            pinned: pinned,
            ask: asked.ask,
            answered: true,
          );
        }
      } catch (_) {
        // Taken back before the refusal is put in words. A later press on
        // the same program owns it instead.
        if (_pinsAsked[programName] == asked) _pinsAsked.remove(programName);
        rethrow;
      }
    });
  }

  /// The pins pressed the helper has not shown yet, by program: whether it is
  /// to be pinned, which ask it was, and whether the helper has answered it.
  final _pinsAsked = <String, ({bool pinned, int ask, bool answered})>{};
  var _pinAsks = 0;

  /// The owner pins an emulator to the Devices block, by its AVD's name, so
  /// that its row stays once it is closed, or lets it go. Its own route, by
  /// the fold's reason, and shown from the press on ([settings]) the same way;
  /// a refusal takes it back.
  Future<void> setDevicePin(String device, {required bool pinned}) {
    final asked = (pinned: pinned, ask: ++_devicePinAsks, answered: false);
    _devicePinsAsked[device] = asked;
    _notify();
    return _attempt(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_device_pin',
          payload: {'device': device, 'pinned': pinned},
        );
        if (_devicePinsAsked[device] == asked) {
          _devicePinsAsked[device] = (
            pinned: pinned,
            ask: asked.ask,
            answered: true,
          );
        }
      } catch (_) {
        if (_devicePinsAsked[device] == asked) _devicePinsAsked.remove(device);
        rethrow;
      }
    });
  }

  /// The device pins pressed the helper has not shown yet: see [_pinsAsked].
  final _devicePinsAsked = <String, ({bool pinned, int ask, bool answered})>{};
  var _devicePinAsks = 0;

  /// The owner pins a folder of his sessions as a section of the agents
  /// block, so that its heading stays with one session in it or none, or
  /// lets it go. Its own route, by the fold's reason, and shown from the
  /// press on ([settings]) the same way; a refusal takes it back.
  Future<void> setFolderPin(String folder, {required bool pinned}) {
    final asked = (pinned: pinned, ask: ++_folderPinAsks, answered: false);
    _folderPinsAsked[folder] = asked;
    _notify();
    return _attempt(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_folder_pin',
          payload: {'folder': folder, 'pinned': pinned},
        );
        if (_folderPinsAsked[folder] == asked) {
          _folderPinsAsked[folder] = (
            pinned: pinned,
            ask: asked.ask,
            answered: true,
          );
        }
      } catch (_) {
        if (_folderPinsAsked[folder] == asked) _folderPinsAsked.remove(folder);
        rethrow;
      }
    });
  }

  /// The folder pins pressed the helper has not shown yet: see [_pinsAsked].
  final _folderPinsAsked = <String, ({bool pinned, int ask, bool answered})>{};
  var _folderPinAsks = 0;

  /// The owner folds a run of panel rows away, or opens it again.
  ///
  /// Its own route, like the three above: the panel is where he folds, and a
  /// window sending the whole settings object back would race the other one.
  /// What the name means is the panel's — see `PanelFold`.
  ///
  /// The panel shows it from the press on ([settings]), until a snapshot says
  /// the same; a refusal takes it back. Asked at once, before the first
  /// await: two folds asked one after the other change the panel in the same
  /// frame, and reach the helper in the order they were asked.
  Future<void> setPanelFold(String name, {required bool folded}) {
    final asked = (folded: folded, ask: ++_foldAsks, answered: false);
    _foldsAsked[name] = asked;
    _notify();
    return _attempt(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_panel_fold',
          payload: {'name': name, 'folded': folded},
        );
        // The helper republishes as soon as it has written: the first
        // snapshot after the answer is its word.
        if (_foldsAsked[name] == asked) {
          _foldsAsked[name] = (folded: folded, ask: asked.ask, answered: true);
        }
      } catch (_) {
        // Taken back before the refusal is put in words. A later press on
        // the same fold owns it instead.
        if (_foldsAsked[name] == asked) _foldsAsked.remove(name);
        rethrow;
      }
    });
  }

  /// The folds asked of the panel the helper has not shown yet, by name:
  /// whether it is to be folded, which ask it was, and whether the helper has
  /// answered it.
  final _foldsAsked = <String, ({bool folded, int ask, bool answered})>{};
  var _foldAsks = 0;

  /// The owner makes a section of his own inside a folder of his sessions, or
  /// renames one. The [id] is given by the big window that makes it, and the
  /// [folder] is the one the section lives in for good.
  ///
  /// The owner's sections, their places and their order travel on their own
  /// routes, like a fold, and the whole settings object never carries them:
  /// the helper keeps them through a whole write.
  ///
  /// The section stands as asked from the press on ([settings]), until the
  /// helper shows it; a refusal takes it back. The helper writes the settings
  /// and publishes them before it answers, as for [setPanelFold].
  ///
  /// A section made for a session ([taking]) holds that session from the
  /// press too, and the session is asked into it once the section is made: a
  /// session asked first would be refused a section the helper has not got.
  Future<bool> setAgentSection(
    String id, {
    required String folder,
    required String name,
    String? taking,
  }) async {
    final placed = taking == null
        ? null
        : (section: id, ask: ++_placeAsks, answered: false);
    if (taking != null) _sectionsAsked[taking] = placed!;
    final made = await _changeAgentSection(
      id,
      AgentSectionChoice(id: id, folder: folder, name: name),
    );
    if (taking == null || _sectionsAsked[taking] != placed) return made;
    if (made) {
      await setSessionSection(taking, id);
    } else {
      _sectionsAsked.remove(taking);
      _notify();
    }
    return made;
  }

  /// The section goes, and its sessions stand in their folder again — from
  /// the press, as [setAgentSection] makes one.
  Future<bool> deleteAgentSection(String id) => _changeAgentSection(id, null);

  Future<bool> _changeAgentSection(String id, AgentSectionChoice? section) {
    final asked = (section: section, ask: ++_agentSectionAsks, answered: false);
    _agentSectionsAsked[id] = asked;
    _notify();
    return _command(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_agent_section',
          payload: section == null
              ? {'id': id, 'name': null}
              : {'id': id, 'folder': section.folder, 'name': section.name},
        );
        if (_agentSectionsAsked[id] == asked) {
          _agentSectionsAsked[id] = (
            section: section,
            ask: asked.ask,
            answered: true,
          );
        }
      } catch (_) {
        // Taken back before the refusal is put in words. A later press on the
        // same section owns it instead.
        if (_agentSectionsAsked[id] == asked) _agentSectionsAsked.remove(id);
        rethrow;
      }
    });
  }

  /// The owner's sections asked of the helper and not shown yet, by id: the
  /// section as asked, `null` for one deleted, which ask it was, and whether
  /// the helper has answered it.
  final _agentSectionsAsked =
      <String, ({AgentSectionChoice? section, int ask, bool answered})>{};
  var _agentSectionAsks = 0;

  /// The owner moves a session into a section of its folder, or out of the
  /// one it is in with a [sectionId] of `null`. The helper refuses a section
  /// of another folder, so a `false` here is the panel having drawn the menu
  /// from a world that has moved on.
  ///
  /// The row stands in it from the press on ([settings]), until the helper
  /// shows it; a refusal takes it back. The helper writes the settings and
  /// publishes them at once, so the first snapshot after the answer is its
  /// word, as for [setPanelFold].
  Future<bool> setSessionSection(String sessionId, String? sectionId) {
    final asked = (section: sectionId, ask: ++_placeAsks, answered: false);
    _sectionsAsked[sessionId] = asked;
    _notify();
    return _command(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_session_section',
          payload: {'session_id': sessionId, 'section_id': sectionId},
        );
        if (_sectionsAsked[sessionId] == asked) {
          _sectionsAsked[sessionId] = (
            section: sectionId,
            ask: asked.ask,
            answered: true,
          );
        }
      } catch (_) {
        // Taken back before the refusal is put in words. A later move of the
        // same row owns it instead.
        if (_sectionsAsked[sessionId] == asked) {
          _sectionsAsked.remove(sessionId);
        }
        rethrow;
      }
    });
  }

  /// The sections asked for rows the helper has not shown yet, by session:
  /// which section, `null` for none, which ask it was, and whether the helper
  /// has answered it.
  final _sectionsAsked =
      <String, ({String? section, int ask, bool answered})>{};

  /// The owner's order for a run of neighbouring sections, by the names their
  /// folds are stored by — the whole run, so the helper puts it where the
  /// first of them stood.
  ///
  /// The sections stand in it from the press on ([settings]), as
  /// [setSessionSection] does.
  Future<void> setSectionOrder(List<String> names) {
    final asked = (names: names, ask: ++_placeAsks, answered: false);
    _ordersAsked.add(asked);
    _notify();
    return _attempt(() async {
      try {
        await _client.request<Map<String, Object?>>(
          type: 'set_section_order',
          payload: {'names': names},
        );
        final at = _ordersAsked.indexWhere((order) => order.ask == asked.ask);
        if (at >= 0) {
          _ordersAsked[at] = (names: names, ask: asked.ask, answered: true);
        }
      } catch (_) {
        _ordersAsked.removeWhere((order) => order.ask == asked.ask);
        rethrow;
      }
    });
  }

  /// The orders asked of the helper and not shown yet, in the order they were
  /// asked: each is laid on the one before.
  final _ordersAsked = <({List<String> names, int ask, bool answered})>[];
  var _placeAsks = 0;

  /// The owner's colour for a section, a key of the panel's set; a [colour]
  /// of `null` takes his pick away, and whether the helper took it. [path] is
  /// the folder of a section that is one: its name has only the hash of it, and
  /// the settings file calls it by the folder (task 565).
  Future<bool> setSectionColour(String name, String? colour, {String? path}) =>
      _command(() async {
        await _client.request<Map<String, Object?>>(
          type: 'set_section_colour',
          payload: {'name': name, 'colour': colour, 'path': ?path},
        );
      });

  /// Whether the length of the list of processes the panel shows is still on
  /// its way: the list under the pointer is not the one the owner asked for,
  /// so it is not held yet. A shorter list is cut at once ([topConsumers]);
  /// the rows of a longer one are the helper's to send.
  bool get processRowsAsked =>
      _settingsAsked.containsKey(HelperSetting.processRows.key);

  /// Writes the vendor's hook, and for Claude its MCP server too.
  ///
  /// What stands afterwards is the helper's to say, so the row cannot be drawn
  /// ahead of it; it says the press is under way instead
  /// ([isInstallingHook]), from the press until the last answer.
  ///
  /// With [folder], the hooks of that folder of settings alone (task 590),
  /// one the helper named itself.
  Future<void> installHook(AgentVendor vendor, {String? folder}) =>
      _changeHook((vendor: vendor, folder: folder), installing: true, () async {
        await _client.request<Map<String, Object?>>(
          type: 'install_hook',
          payload: {'vendor': agentVendorToJson(vendor), 'folder': ?folder},
        );
        // The button he just pressed is drawn from this answer, so it is asked
        // again before he can wonder whether the press did anything.
        await refreshHooks();
        // The helper put the server beside every other hook; Claude's it only
        // reads, and the window asks Claude Code to add it. Only where nothing
        // of that name stands: one that is not ours is the owner's.
        // By the path the helper names; with none published, no server, as
        // the helper puts none beside another vendor's hook (task 455).
        if (vendor == AgentVendor.claude &&
            _serverOf(vendor, folder: folder) == McpServerState.missing &&
            _mcpServerPlace is! McpServerUnpublished) {
          await _changeClaudeServer(adding: true, folder: folder);
        }
      });

  /// Takes the vendor's hook out, said under way as [installHook] is
  /// ([isRemovingHook]).
  Future<void> removeHook(AgentVendor vendor, {String? folder}) => _changeHook(
    (vendor: vendor, folder: folder),
    installing: false,
    () async {
      await _client.request<Map<String, Object?>>(
        type: 'remove_hook',
        payload: {'vendor': agentVendorToJson(vendor), 'folder': ?folder},
      );
      await refreshHooks();
      if (vendor == AgentVendor.claude &&
          _serverOf(vendor, folder: folder) == McpServerState.installed) {
        await _changeClaudeServer(adding: false, folder: folder);
      }
    },
  );

  /// Offers hooks for [folder] no more: the owner's × on its row. The row
  /// goes with the press; the settings keep theirs, where hooks can still be
  /// installed.
  Future<void> declineHookFolder(HookState folder) => _attempt(() async {
    _hookFoldersDeclined.add(folder.place);
    _notify();
    try {
      await _settleHookFolder(folder.place, as: 'declined');
      await refreshHooks();
    } finally {
      _hookFoldersDeclined.remove(folder.place);
      _notify();
    }
  });

  /// The folders whose × the helper has not answered yet.
  final _hookFoldersDeclined = <HookPlace>{};

  Future<void> _settleHookFolder(HookPlace place, {required String as}) =>
      _client.request<Map<String, Object?>>(
        type: 'settle_hook_folder',
        payload: {
          'vendor': agentVendorToJson(place.vendor),
          'folder': place.folder,
          'as': as,
        },
      );

  Future<void> _changeHook(
    HookPlace place,
    Future<void> Function() change, {
    required bool installing,
  }) async {
    final pressed = (installing: installing, ask: ++_hookAsks);
    _hookPresses[place] = pressed;
    try {
      await _attempt(change);
    } finally {
      if (_hookPresses[place] == pressed) {
        _hookPresses.remove(place);
        _notify();
      }
    }
  }

  /// The hooks being installed or removed, by place: which, and which ask
  /// it was.
  final _hookPresses = <HookPlace, ({bool installing, int ask})>{};
  var _hookAsks = 0;

  /// Whether the vendor's hook is being installed or repaired, until every
  /// answer it waits on is in.
  bool isInstallingHook(AgentVendor vendor, {String? folder}) =>
      _hookPresses[(vendor: vendor, folder: folder)]?.installing ?? false;

  /// Whether the vendor's hook is being taken out.
  bool isRemovingHook(AgentVendor vendor, {String? folder}) =>
      _hookPresses[(vendor: vendor, folder: folder)]?.installing == false;

  /// Adds Saqlume's MCP server to Claude Code where the helper asks for it: a
  /// new installation whose Claude Code has not had it yet (task 624), so
  /// that the first session can already say what saqlume does.
  ///
  /// Called at a connection to the helper and before each launch of a session
  /// of Claude Code, which may have been installed after saqlume. One that
  /// comes while another goes waits for the same one. A refusal is nobody's
  /// press and is not shown: the row in the settings says the server is not
  /// there, and the next call tries again.
  ///
  /// Waits for [hooksComing] first: before it nothing says whether the
  /// server is owed.
  Future<void> addPendingClaudeServer() async {
    if (_claudeMcp != null) {
      if (hooksComing case final coming?) {
        await coming;
        if (_disposed) return;
      }
    }
    await _addPendingClaudeServer();
  }

  /// The helper's first word of the hooks, while it is still to come; null
  /// once it has, and where none is to be waited for.
  ///
  /// The helper answers of the hooks only once its first start has put them
  /// in, Codex's server of MCP among them, and a session may be launched
  /// before that: it would go without the server it was owed. A launch waits
  /// for the word, no longer than [hooksWordLimit] and once for a window's
  /// life.
  Future<void>? get hooksComing =>
      speaksToHost && !helperHeldOff && !_hooksWord.isCompleted
      ? _hooksWord.future.timeout(hooksWordLimit, onTimeout: _hooksHeard)
      : null;

  /// How long a launch waits for the helper's first word of the hooks.
  static const hooksWordLimit = Duration(seconds: 10);

  /// Done at the first word of the hooks, or once a launch waited for it in
  /// vain.
  final _hooksWord = Completer<void>();

  void _hooksHeard() {
    if (!_hooksWord.isCompleted) _hooksWord.complete();
  }

  Future<void> _addPendingClaudeServer() {
    if (_addingClaudeServer case final going?) return going;
    if (!speaksToHost ||
        _claudeMcp == null ||
        !_claudeServerPending ||
        _mcpServerPlace is McpServerUnpublished ||
        _hookPresses.containsKey((vendor: AgentVendor.claude, folder: null))) {
      return Future.value();
    }
    return _addingClaudeServer = _addClaudeServerUnasked().whenComplete(
      () => _addingClaudeServer = null,
    );
  }

  Future<void>? _addingClaudeServer;

  /// Whether the helper asked for it in its last word of the hooks.
  var _claudeServerPending = false;

  Future<void> _addClaudeServerUnasked() async {
    try {
      await _changeClaudeServer(adding: true);
    } on _ClaudeMcpFailed {
      // The next launch tries again.
    }
  }

  McpServerState? _serverOf(AgentVendor vendor, {String? folder}) =>
      [..._hooks, ..._hookFolders]
          .where((hook) => hook.place == (vendor: vendor, folder: folder))
          .firstOrNull
          ?.mcp;

  Future<void> _changeClaudeServer({
    required bool adding,
    String? folder,
  }) async {
    final registration = _claudeMcp;
    if (registration == null) return;
    final outcome = adding
        ? await registration.install(
            at: switch (_mcpServerPlace) {
              McpServerAt(:final path) => path,
              _ => null,
            },
            folder: folder,
          )
        : await registration.remove(folder: folder);
    // The row says what Claude's file says now, whatever Claude answered.
    await refreshHooks();
    if (outcome is! McpDone) throw _ClaudeMcpFailed(outcome, adding: adding);
  }

  /// One press for every hook that needs one.
  ///
  /// Installing on behalf of one hook republishes the bridge and writes every
  /// standing configuration again, so the first hook asked is usually the
  /// last. The answer after each press says who still needs one, and no hook
  /// is asked twice: a press that could not help it the first time will not
  /// help it the second.
  Future<void> repairHooks() async {
    final asked = <HookPlace>{};
    while (true) {
      final next = hooksAwaitingRepair
          .where((place) => !asked.contains(place))
          .firstOrNull;
      if (next == null) return;
      asked.add(next);
      await installHook(next.vendor, folder: next.folder);
    }
  }

  /// What stands in each vendor's hook configuration.
  ///
  /// Asked rather than streamed, for the same reason the rule catalogue is: it
  /// changes when the owner changes it, and answering costs the helper four
  /// files and the fingerprint of a seven-megabyte bridge. An older helper does
  /// not know the route, and that is not an error worth showing — the section
  /// then offers what it always offered, both words at once.
  Future<void> refreshHooks() async {
    try {
      final payload = await _client.request<Map<String, Object?>>(
        type: 'describe_hooks',
        payload: const {},
      );
      _hooks = HookState.listFromJson(payload);
      _hookFolders = HookState.foldersFromJson(payload);
      _mcpServerPlace = McpServerPlace.fromJson(payload);
      _claudeServerPending = payload['claude_server_pending'] == true;
      _helperKnowsHooks = true;
      _hooksAnswered = true;
      _hooksHeard();
      _hookStampWhenAsked = _snapshot?.hookConfigurationStamp;
      _announceHooks();
      _notify();
      if (_codexAwaitsShowing) _lookForCodex();
    } on HelperProtocolException catch (error) {
      // A refusal is a word too: there is nothing more to wait for.
      _hooksHeard();
      if (error.code != 'unknown_request') {
        _fail(error, asked: false);
        return;
      }
      _helperKnowsHooks = false;
      _notify();
    } catch (error) {
      _fail(error, asked: false);
    }
  }

  /// When the devices block last asked what is plugged into this Mac.
  ///
  /// Asked at a frame rather than by a clock, and that is the whole trick: a
  /// hidden window is served no frames, so a panel the owner has shut stops
  /// asking by itself.
  ///
  /// One moment for both halves of the block: adb and `usbmuxd` are two
  /// daemons, but they answer one list, and a second clock would only let the
  /// two halves of one row's neighbourhood arrive a second and a half apart. And
  /// one for the block on either side of the window (task 662).
  DateTime? _devicesAskedAt;

  /// Whether an ask waits for its frame: one at a time, so a window hidden
  /// for an hour does not ask twelve hundred times at once when it is shown.
  var _devicesAskComing = false;

  /// Asks the helper about the phones again, at most every three seconds, if the
  /// side that wants them still is [shown] at the frame.
  void keepDevicesFresh({required bool Function() shown}) {
    // Not before the helper is talking to us. The panel's first frame is drawn
    // while the socket is still being opened, and an ask made there fails with
    // «the helper disconnected» — which the block then showed as «no adb
    // server» for the three seconds until the next ask was allowed. Measured
    // 2026-09-22 while writing the case for the card.
    if (_snapshot == null || _devicesAskComing) return;
    // Nor while it is gone: the ask fails at once, and its «repeat the
    // action» stood in the banner for good once «Remove saqlume» had taken
    // the helper away (task 114). The connection's return asks again.
    if (!isConnected) return;
    final asked = _devicesAskedAt;
    if (asked != null &&
        clock.now().difference(asked) < const Duration(seconds: 3)) {
      return;
    }
    _devicesAskComing = true;
    // At the start of a frame, which this asks for: not from inside the
    // controller's notification, which may come during a build, and not at
    // all while the window is served no frames.
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _devicesAskComing = false;
      if (!shown()) return;
      _devicesAskedAt = clock.now();
      unawaited(refreshAdb());
      unawaited(refreshIos());
    });
  }

  /// What the adb server sees.
  ///
  /// Asked while the devices block is on screen and never otherwise: adb is not
  /// a measurement of the machine, and a shut panel has no business touching a
  /// foreign daemon. An older helper does not know the route, and that is not
  /// an error worth showing — the block then says nothing at all.
  Future<void> refreshAdb() async {
    try {
      _takeAdb(
        AdbFacts.fromJson(
          await _client.request<Map<String, Object?>>(
            type: 'describe_adb',
            payload: const {},
          ),
        ),
      );
      _helperKnowsAdb = true;
      _notify();
    } on HelperProtocolException catch (error) {
      if (error.code != 'unknown_request') {
        _fail(error, asked: false);
        return;
      }
      _helperKnowsAdb = false;
      _notify();
    } catch (error) {
      _fail(error, asked: false);
    }
  }

  /// Takes a new answer about adb, and with it the sentences whose rows it no
  /// longer has.
  ///
  /// A sentence answers a press on a row and lives as long as that row does.
  /// By the owner's word of 2026-09-25, asked of a refusal on an address that
  /// stayed under the cable the phone had just been plugged into: «нужна ли она
  /// вообще после того, как я спешно подключился по кабелю?». The phone was
  /// there; the press it answered was on a row that was not.
  void _takeAdb(AdbFacts facts) {
    _adb = facts;
    _adbProblems.removeWhere((key, problem) => !_stillShown(key, problem.row));
    _endEmulatorWaitsListed();
  }

  /// The same for the iOS half, whose one press — forgetting — has a sentence
  /// to lose too: an iPhone that attaches while its refusal stands has no
  /// forget button left for the sentence to be about.
  void _takeIos(IosFacts facts) {
    _ios = facts;
    _adbProblems.removeWhere((key, problem) => !_stillShown(key, problem.row));
    _endSimulatorWaitsBooted();
  }

  /// Whether the row a press on [key] was made on is still on the list as the
  /// same kind of row. Told by kind as well as by name: the phone the server
  /// lists at a remembered address goes by that address too, and a refusal
  /// kept under it would say, beside a live phone, that nothing answers there.
  /// A press on no row — the server's — is under nothing that could go.
  bool _stillShown(String key, DeviceRowKind? row) =>
      row == null || _rowOf(key) == row;

  /// Which kind of row goes by [key] in either half of the block, or among
  /// the leases. None of them can claim another's: an iPhone's row and a
  /// lease's go by prefixed names.
  DeviceRowKind? _rowOf(String key) =>
      _ios.rowOf(key) ??
      _adb.rowOf(key) ??
      ([
            ...?_snapshot?.deviceLeases.keys,
            ...?_snapshot?.deviceQueues.keys,
          ].any((device) => leasedRowKey(device) == key)
          ? DeviceRowKind.leased
          : null);

  /// What is plugged into this Mac on the iOS side.
  ///
  /// Asked beside [refreshAdb] and on the same terms: while the devices block is
  /// on screen and never otherwise. A question only — `usbmuxd` belongs to macOS
  /// and is always running, so there is no server to raise and no state of one
  /// to report; nothing attached and no daemon to ask look the same from here,
  /// and both mean the block says nothing about iOS.
  Future<void> refreshIos() async {
    try {
      _takeIos(
        IosFacts.fromJson(
          await _client.request<Map<String, Object?>>(
            type: 'describe_ios',
            payload: const {},
          ),
        ),
      );
      _helperKnowsIos = true;
      _notify();
    } on HelperProtocolException catch (error) {
      if (error.code != 'unknown_request') {
        _fail(error, asked: false);
        return;
      }
      _helperKnowsIos = false;
      _notify();
    } catch (error) {
      _fail(error, asked: false);
    }
  }

  /// Whether the helper can say anything about adb at all.
  bool get knowsAdb => _helperKnowsAdb;

  /// Whether the helper knows the iOS route. False between an app update and
  /// the helper catching up, and then the block shows the adb half alone.
  bool get knowsIos => _helperKnowsIos;

  AdbFacts get adb => _adb;

  IosFacts get ios => _ios;

  /// The presses whose answer has not come back yet, by the row they were made
  /// on. `host:connect` can sit for twelve seconds, and a button that stays
  /// pressable for that long gets pressed five times.
  AdbPress? adbUnderWay(String key) => _adbUnderWay[key];

  /// All of [adbUnderWay] at once, as it stands now, those of the device
  /// queues among them, whose lease rests in the devices block too: what both
  /// blocks are built again for.
  Map<String, AdbPress> get adbPressesUnderWay => Map.of(_adbUnderWay);

  /// The phone each lease press was last made about, by the name the press
  /// waits under: several rows may be one phone's.
  final Map<String, String> _leasePressedOn = {};

  /// Whether a press on the lease of [device] is on its way, from whichever
  /// row or block, or the device is being turned off: its lease then ends by
  /// itself, and the helper refuses any other press on it.
  bool leasePressUnderWay(String device) =>
      snapshot?.deviceShutdowns[device] == false ||
      _leasePressedOn.entries.any(
        (pressed) =>
            pressed.value == device &&
            switch (_adbUnderWay[pressed.key]) {
              AdbPress.takeLease ||
              AdbPress.releaseLease ||
              AdbPress.handOverLease ||
              AdbPress.shutDown => true,
              _ => false,
            },
      );

  /// The press made on [device] in the block of the device queues whose answer
  /// has not come back yet.
  AdbPress? deviceQueuePress(String device) =>
      _adbUnderWay[deviceQueueKey(device)];

  /// What a phone was called when its lease was last pressed in the block of
  /// the device queues: a refusal may outlive the lease that said the name.
  final Map<String, String> _deviceQueueNames = {};

  /// What the last press on each phone in the block of the device queues could
  /// not do, by the phone, with the name it went by then. It stands until it is
  /// read or the phone is pressed there again: a release done and not written
  /// down is said with the lease gone already.
  Map<String, ({String name, String said})> get deviceQueueProblems =>
      Map.unmodifiable({
        for (final MapEntry(:key, :value) in _adbProblems.entries)
          if (key.startsWith(deviceQueuePrefix))
            if (key.substring(deviceQueuePrefix.length) case final device)
              device: (
                name: _deviceQueueNames[device] ?? device,
                said: value.said,
              ),
      });

  /// Whether the block of the device queues has anything to show: a phone
  /// somebody holds or waits for, or a refusal of a press made there.
  bool get deviceQueuesShown =>
      (_snapshot?.deviceLeases.isNotEmpty ?? false) ||
      (_snapshot?.deviceQueues.isNotEmpty ?? false) ||
      _adbProblems.keys.any((key) => key.startsWith(deviceQueuePrefix));

  Future<bool> connectDeviceOverWifi(String serial, {int port = 5555}) =>
      _adbCommand(serial, AdbPress.toWifi, {
        'serial': serial,
        'port': port,
      }, 'connect_device_over_wifi');

  Future<bool> connectDeviceAtAddress(String address) => _adbCommand(
    address,
    AdbPress.connectAgain,
    {'address': address},
    'connect_device_at_address',
  );

  /// Takes a remembered address out of the block for good.
  ///
  /// Touches no adb server: what it undoes is a row in the helper's database,
  /// which is why the button beside it stands even when no server is running.
  Future<bool> forgetDeviceAddress(String address) => _adbCommand(
    address,
    AdbPress.forget,
    {'address': address},
    'forget_adb_address',
  );

  /// Takes a remembered iPhone out of the block for good, by the owner's word
  /// of 2026-09-25.
  ///
  /// The same press as [forgetDeviceAddress], and it touches even less: no
  /// daemon at all, only what the helper keeps of the phone. Its answers stand
  /// with the adb ones, under the name the iPhone's row goes by — the block
  /// draws both halves and has one place for what a press could not do.
  Future<bool> forgetIosDevice(String udid) => _adbCommand(
    iosRowKey(udid),
    AdbPress.forget,
    {'udid': udid},
    'forget_ios_device',
    ios: true,
  );

  /// Does to an iPhone what Xcode does before a build, when Flutter would
  /// refuse it over Developer Mode — by the owner's word of 2026-09-26.
  ///
  /// On 2026-09-26 Flutter refused a phone whose Developer Mode was on, because
  /// CoreDevice had not loaded what it keeps about the phone; `devicectl
  /// device info details` loaded it in three seconds and the next build went
  /// through. This is that command, and the first press that reaches an
  /// iPhone itself. Its answers stand with the others under the phone's row.
  Future<bool> prepareIosDevice(String udid) => _adbCommand(
    iosRowKey(udid),
    AdbPress.prepare,
    {'udid': udid},
    'prepare_ios_device',
    ios: true,
  );

  /// Pairs an iPhone with Xcode, when Flutter would refuse it as unpaired —
  /// by the owner's word of 2026-10-05, «а как спарить? из приложения не
  /// можем это сделать?».
  ///
  /// `devicectl manage pair`, the second press that reaches an iPhone itself
  /// and the only one that can make the phone ask whether to trust this Mac.
  /// A phone that already trusts it is paired without a word, in 0.27 s when
  /// measured.
  Future<bool> pairIosDevice(String udid) => _adbCommand(
    iosRowKey(udid),
    AdbPress.pair,
    {'udid': udid},
    'pair_ios_device',
    ios: true,
  );

  Future<bool> disconnectDevice(String address) => _adbCommand(
    address,
    AdbPress.disconnect,
    {'address': address},
    'disconnect_device',
  );

  Future<bool> startAdbServer() =>
      _adbCommand('server', AdbPress.startServer, const {}, 'start_adb_server');

  /// Takes a free phone for the owner, for the helper's four hours: agents
  /// are then told it is held, as by any session. By the phone's own name —
  /// `ro.serialno` or the UDID, the key its lease is kept under — which the
  /// helper finds by any of the names it goes by; [row] is the name the
  /// press waits under, the one the row's other presses use.
  ///
  /// See `docs/records/2026-11-04-device-lease-design.md`, «Панель».
  Future<bool> setDeviceLease(String device, {required String row}) async =>
      await _leaseCommand(
        device,
        row,
        AdbPress.takeLease,
        'set_device_lease',
      ) !=
      null;

  /// Ends the lease on a phone, whoever holds it: the owner's hand, and the
  /// phone goes to the next in its queue.
  Future<bool> dropDeviceLease(String device, {required String row}) async =>
      await _leaseCommand(
        device,
        row,
        AdbPress.releaseLease,
        'drop_device_lease',
      ) !=
      null;

  /// «Take now»: the phone a session holds is the owner's now, past the
  /// queue, and the session is told. What it was told comes back, for the
  /// panel to type into it; nothing when nobody was told or the press was
  /// refused. See `docs/records/2026-11-06-lease-handover-design.md`.
  Future<LeaseTold?> seizeDeviceLease(
    String device, {
    required String row,
  }) async => _told(
    await _leaseCommand(device, row, AdbPress.takeLease, 'seize_device_lease'),
  );

  /// The two asks to hand a phone over: the session holding the phone
  /// is asked to finish within the helper's grace, after which the phone
  /// goes [to] the owner or to the next in line. What the session was told
  /// comes back, as from [seizeDeviceLease].
  Future<LeaseTold?> handOverDeviceLease(
    String device, {
    required String row,
    required HandoverTarget to,
  }) async => _told(
    await _leaseCommand(
      device,
      row,
      AdbPress.handOverLease,
      'hand_over_device_lease',
      extra: {'to': to.name},
    ),
  );

  /// Turns the simulator or the emulator [device] off, past its holder, whose
  /// lease ends and who is told: what it was told comes back, as from
  /// [seizeDeviceLease]. [lease] is the one the owner was asked about; the
  /// helper refuses once another stands there. The answer comes as the device
  /// begins to turn off, and how it goes is the snapshot's
  /// ([AppSnapshot.deviceShutdowns]).
  Future<LeaseTold?> shutDownDevice(
    String device, {
    required String row,
    required DeviceLease? lease,
  }) async => _told(
    await _leaseCommand(
      device,
      row,
      AdbPress.shutDown,
      'shut_down_device',
      extra: {'lease': lease?.takenAt},
    ),
  );

  /// Stops the command of a routine's run with all it started, by the key of
  /// its row in the load block.
  Future<void> stopRoutineRun({
    required String project,
    required String run,
    required String row,
  }) async {
    if (_adbProblems.remove(row) != null) _notify();
    try {
      await _client.request<Map<String, Object?>>(
        type: 'stop_routine_run',
        payload: {'project': project, 'run': run},
      );
    } catch (error) {
      final words = lookupAppLocalizations(resolvedLocale);
      _adbProblems[row] = (
        said: switch (error) {
          HelperProtocolException(code: 'unknown_load_run') =>
            words.failureRoutineRunGone,
          HelperProtocolException(code: 'owner_only') =>
            words.failureLeaseOwnerOnly,
          _ => _describe(error),
        },
        row: null,
      );
      _notify();
    }
  }

  /// Borrows the note that the phone [device], given from the queue, is the
  /// session's [sessionId] of [vendor] (`claude`, `codex`) now, for the
  /// window to type into its console: `grant_notice_take` (task 468). The
  /// helper keeps it aside till [grantNoticeDone] or [grantNoticeReturn]
  /// names it, answering `lent` meanwhile, and puts it back into the box
  /// itself after two minutes. [process] is the session's, of its row (task
  /// 179). With [again], the session was unloaded since it had the note: one
  /// gone is written anew while the phone is still its to take (task 480).
  /// Refusals reach the caller as [HelperProtocolException].
  Future<({TrackerNote? note, bool lent})> grantNoticeTake(
    String device, {
    required String vendor,
    required String sessionId,
    TrackerProcess? process,
    bool again = false,
  }) async {
    final answer = await _client.request<Map<String, Object?>>(
      type: 'grant_notice_take',
      payload: {
        'device': device,
        'vendor': vendor,
        'session_id': sessionId,
        'process': ?process?.toJson(),
        if (again) 'again': true,
      },
    );
    return (
      note: switch (answer['notice']) {
        {'id': final String id, 'text': final String text}
            when id.isNotEmpty && text.isNotEmpty =>
          (id: id, text: text),
        _ => null,
      },
      lent: answer['lent'] == true,
    );
  }

  /// Tells the helper the note [id] lent by [grantNoticeTake] went with
  /// Enter: `grant_notice_done`. It lets it go. Refusals reach the caller as
  /// [HelperProtocolException].
  Future<void> grantNoticeDone(String id) =>
      _client.request<Map<String, Object?>>(
        type: 'grant_notice_done',
        payload: {'id': id},
      );

  /// Tells the helper the window ends the session [sessionId] of [vendor]
  /// for good: `leave_device_queues`. Its places in the queues for phones
  /// go, and the phones given to it that it has not taken: asleep, it would
  /// keep them (task 480). A helper that does not answer keeps them; the
  /// session is woken for one then, as any asleep.
  Future<void> leaveDeviceQueues({
    required String vendor,
    required String sessionId,
    TrackerProcess? process,
  }) async {
    try {
      await _client.request<Map<String, Object?>>(
        type: 'leave_device_queues',
        payload: {
          'vendor': vendor,
          'session_id': sessionId,
          'process': ?process?.toJson(),
        },
      );
    } on Object {
      // As said.
    }
  }

  /// Tells the helper that the owner stopped, unloaded or closed the session
  /// of [row]: `end_session_wait`. One an error stopped does not go on by
  /// itself any more (task 642). Said of every one: the helper may have
  /// heard of an error the row does not show yet. A refusal is let be.
  Future<void> endSessionWait(AgentSession? row) async {
    if (row == null) return;
    // Of a row shown unloaded from the press on ([showStopped]) too.
    final id =
        row.conversationId ?? row.unloaded?.conversationId ?? row.threadId;
    if (id == null) return;
    try {
      await _client.request<Map<String, Object?>>(
        type: 'end_session_wait',
        payload: {'vendor': row.vendor.name, 'session_id': id},
      );
    } on Object {
      // As said.
    }
  }

  /// Gives the note [id] lent by [grantNoticeTake] back into the session's
  /// box, as it was: `grant_notice_return`. Refusals reach the caller as
  /// [HelperProtocolException].
  Future<void> grantNoticeReturn(String id) =>
      _client.request<Map<String, Object?>>(
        type: 'grant_notice_return',
        payload: {'id': id},
      );

  /// The note about the phone [device] that the helper left for the session
  /// [sessionId] of [vendor] (`claude`, `codex`) — the owner took the phone
  /// it held or wants it back — taken out of the
  /// session's box for the window to type into its console, so that it does
  /// not come twice. Nothing when no such note is in the box any more (the
  /// session's own call took it, or the lease moved on), or the helper did
  /// not answer: the note, if any, stays in the box. With [back], the note
  /// taken, the console did not take the words after all, and the note goes
  /// back into the box. Tasks 45 and 48 of the tracker. [process] is the
  /// session's, of its row or as the helper named it: another process under
  /// the same id has notes of its own (task 179).
  Future<String?> takeLeaseNotice(
    String device, {
    required String vendor,
    required String sessionId,
    TrackerProcess? process,
    String? back,
  }) async {
    try {
      return _notice(
        await _client.request<Map<String, Object?>>(
          type: 'take_lease_notice',
          payload: {
            'device': device,
            'vendor': vendor,
            'session_id': sessionId,
            'process': ?process?.toJson(),
            'back': ?back,
          },
        ),
      );
    } catch (_) {
      // A refusal or a silence leaves the note in the box, which is the
      // word the session gets without the window.
      return null;
    }
  }

  static LeaseTold? _told(Map<String, Object?>? answer) {
    final notice = _notice(answer);
    if (notice == null) return null;
    return (
      notice: notice,
      to: switch ((answer?['notice_vendor'], answer?['notice_session_id'])) {
        (final String vendor, final String sessionId) => (
          vendor: vendor,
          sessionId: sessionId,
          process: TrackerProcess.fromJson(answer?['notice_process']),
        ),
        _ => null,
      },
    );
  }

  static String? _notice(Map<String, Object?>? answer) =>
      switch (answer?['notice']) {
        final String notice when notice.isNotEmpty => notice,
        _ => null,
      };

  /// A press on a phone's lease, from the turning to the lease as the panel
  /// then shows it, and its refusal under the phone's row.
  ///
  /// Not [_adbCommand]: a lease is a row in the helper's own database and
  /// asks neither adb nor `usbmuxd` anything, so neither list is asked again
  /// afterwards — the helper publishes a snapshot with the lease as it now
  /// stands. Until that snapshot is in, the press stays under way: the answer
  /// alone leaves the row's lock as it was, and a button pressable again under
  /// an unchanged lock is pressed twice. The refusal, and the word when the
  /// phone was taken a moment before, stand under [row], where the row's other
  /// presses put theirs.
  ///
  /// The helper's answer, or nothing when the press was refused.
  Future<Map<String, Object?>?> _leaseCommand(
    String device,
    String row,
    AdbPress press,
    String type, {
    Map<String, Object?> extra = const {},
  }) async {
    _adbUnderWay[row] = press;
    _leasePressedOn[row] = device;
    if (row == deviceQueueKey(device)) {
      _deviceQueueNames[device] =
          _snapshot?.deviceLeases[device]?.title ?? device;
    }
    final kind = _rowOf(row);
    _adbProblems.remove(row);
    _notify();
    try {
      final answer = await _client.request<Map<String, Object?>>(
        type: type,
        payload: {'device': device, ...extra},
      );
      // A session took the phone between the snapshot the card was drawn
      // from and the press: the helper does not take it from the session,
      // and says who has it.
      final held = answer['result'] == 'held';
      if (held) {
        _adbProblems[row] = (said: _heldBy(answer['holder']), row: kind);
      } else if (answer['saved'] == false) {
        // Done, and not written down: the panel shows the lease as decided,
        // and only a restart of the helper would forget it.
        _adbProblems[row] = (
          said: lookupAppLocalizations(resolvedLocale).failureLeaseNotSaved,
          row: kind,
        );
      }
      // Nothing changed — a phone someone else holds, the owner's own lease
      // that a waiting session keeps at its end (`kept`), or a release of a
      // lease there was not (`drop_device_lease` names the device only when
      // it dropped one) — so nothing will be published about it: the press
      // stands again now, as after a refusal. With monitoring off there is no
      // cycle to publish anything else either.
      final changed = switch (type) {
        'set_device_lease' => !held && answer['result'] != 'kept',
        'seize_device_lease' || 'shut_down_device' => true,
        _ => answer['device'] != null,
      };
      if (changed) {
        _waitForLeaseSnapshot(row);
      } else {
        _adbUnderWay.remove(row);
      }
      _notify();
      return answer;
    } catch (error) {
      if (_stillShown(row, kind)) {
        _adbProblems[row] = (
          said: switch (error) {
            // Gone by itself while he was asked about it.
            HelperProtocolException(code: 'no_such_device')
                when press == AdbPress.shutDown =>
              lookupAppLocalizations(resolvedLocale).shutDownGone,
            _ => _describeLease(error, _loadRowNames[row] ?? device),
          },
          row: kind,
        );
      }
      _adbUnderWay.remove(row);
      _notify();
      return null;
    }
  }

  /// The lease presses answered and waiting for the snapshot that shows what
  /// they did, by the name each waits under, each with the way to stop its
  /// limit: see [_leaseCommand].
  final Map<String, void Function()> _leasePressesAnswered = {};

  /// The longest an answered lease press waits for its snapshot. The helper
  /// publishes one as soon as the lease changes, so this is only for a
  /// snapshot that never comes — a helper that went away between the answer
  /// and the publishing: the button must not stay resting for good.
  static const leaseSnapshotLimit = Duration(seconds: 5);

  void _waitForLeaseSnapshot(String row) {
    _leasePressesAnswered.remove(row)?.call();
    _leasePressesAnswered[row] = _ticker(
      leaseSnapshotLimit,
      () => _endLeaseWait(row),
    );
  }

  void _endLeaseWait(String row) {
    _leasePressesAnswered.remove(row)?.call();
    if (_adbUnderWay.remove(row) != null) _notify();
  }

  void _endLeaseWaits() {
    for (final stop in _leasePressesAnswered.values) {
      stop();
    }
    _leasePressesAnswered.keys.forEach(_adbUnderWay.remove);
    _leasePressesAnswered.clear();
  }

  // --- The load desk (task 151) ---------------------------------------------

  /// How often the runs' time moves on screen with no new snapshot (R14).
  static const loadDeskBeatPeriod = Duration(seconds: 30);

  /// The owner's presses on the runs' desk.
  late final _loadPresses = _pressesOn(
    () => _snapshot?.loadDesk,
    describe: _describeLoad,
  );

  /// The owner's presses on a desk, a project's queue's with its [queue].
  LoadDeskPresses _pressesOn(
    LoadDesk? Function() shown, {
    required String Function(Object error) describe,
    Map<String, Object?>? queue,
  }) => LoadDeskPresses(
    shown: shown,
    ask: (type, payload) => _client.request<Map<String, Object?>>(
      type: type,
      payload: {...payload, 'queue': ?queue},
    ),
    changed: _notify,
    after: _ticker,
    words: () => lookupAppLocalizations(resolvedLocale),
    describe: describe,
  );

  /// By a periodic task's run ([_routineRunKey]), the pause pressed in its
  /// tab or the going on (task 152), and when: laid over its summary until a
  /// snapshot shows it.
  final Map<String, ({bool paused, DateTime at, bool answered})>
  _routinePausesAsked = {};

  static String _routineRunKey(String project, String routine, String run) =>
      '${trackerTabPath(project, TrackerRoutineKey(routine))}@$run';

  /// The answered pauses of [_routinePausesAsked] waiting for their snapshot,
  /// by key, each with the way to stop its limit.
  final Map<String, void Function()> _routinePressesAnswered = {};

  var _loadDeskBeat = 0;
  void Function()? _stopLoadDeskBeat;

  /// The runs' desk as the screen shows it, with the owner's presses laid
  /// over it ([LoadDeskPresses.desk]). Null when the helper keeps no desk.
  LoadDesk? get loadDesk => _loadPresses.desk;

  /// The periodic tasks as the screen shows them: the snapshot's, with the
  /// owner's presses on their runs laid over them.
  List<RoutineTaskSummary> get routineTasks {
    final tasks = _snapshot?.routineTasks ?? const [];
    if (_routinePausesAsked.isEmpty) return tasks;
    return [for (final task in tasks) _withPausePressed(task)];
  }

  RoutineTaskSummary _withPausePressed(RoutineTaskSummary task) {
    final run = task.run;
    if (run == null) return task;
    final asked =
        _routinePausesAsked[_routineRunKey(task.project, task.key, run)];
    if (asked == null || _routinePauseShown(task, paused: asked.paused)) {
      return task;
    }
    final since = task.paused?.since ?? asked.at;
    if (asked.paused) {
      return task.withPaused(
        RoutinePause(
          by: [LoadPauseBy.owner, ...?task.paused?.by],
          since: since,
        ),
      );
    }
    // One let go on under the desk's queue waits for a place first.
    final queued =
        _snapshot?.loadDesk?.standing.any(
          (standing) =>
              standing.routine?.run == run &&
              standing.routine?.project == task.project,
        ) ??
        false;
    return task.withPaused(
      queued ? RoutinePause(by: const [], since: since) : null,
    );
  }

  /// Whether [task] says its run is [paused] by the owner, or let go on: with
  /// no reason left it waits at most for a place.
  static bool _routinePauseShown(
    RoutineTaskSummary task, {
    required bool paused,
  }) => paused
      ? task.paused?.by.contains(LoadPauseBy.owner) ?? false
      : task.paused?.by.isEmpty ?? true;

  /// See [LoadDeskPresses.underWay].
  bool loadPressUnderWay(String key) => _loadPresses.underWay(key);

  /// See [LoadDeskPresses.problems].
  Map<String, String> get loadDeskProblems => _loadPresses.problems;

  /// Moves every [loadDeskBeatPeriod] while runs hold or wait, so that the
  /// block their time is drawn in is drawn again with no new snapshot.
  int get loadDeskBeat => _loadDeskBeat;

  void dismissLoadProblem(String key) => _loadPresses.dismissProblem(key);

  Future<void> setLoadHold(bool held) => _loadPresses.setHold(held);

  Future<void> stopLoadRun(String token, {required bool kill}) =>
      _loadPresses.stop(token, kill: kill);

  Future<void> pauseLoadRun(String token, {required bool paused}) =>
      _loadPresses.pause(token, paused: paused);

  Future<void> moveLoadRun(String token, {required bool up}) =>
      _loadPresses.move(token, up: up);

  /// Takes off the pauses pressed in a task's tab that [tasks] show, or whose
  /// run is gone.
  void _acceptRoutinePauses(List<RoutineTaskSummary> tasks) {
    _routinePausesAsked.removeWhere((key, asked) {
      final task = tasks
          .where(
            (task) => switch (task.run) {
              final run? => _routineRunKey(task.project, task.key, run) == key,
              null => false,
            },
          )
          .firstOrNull;
      final done =
          task == null || _routinePauseShown(task, paused: asked.paused);
      if (done) _routinePressesAnswered.remove(key)?.call();
      return done;
    });
  }

  /// Takes off the presses the desks of [snapshot] show, and keeps the beat
  /// while anybody holds or waits on one of them.
  void _acceptLoadDesks(Snapshot snapshot) {
    _loadPresses.accept(snapshot.loadDesk);
    final queues = {
      for (final queue in snapshot.queues ?? const <ProjectQueue>[])
        queue.id: queue.desk,
    };
    _queuePresses.removeWhere((id, presses) {
      presses.accept(queues[id]);
      if (queues.containsKey(id)) return false;
      presses.dispose();
      return true;
    });
    _proposalsAnswered.removeWhere(
      (id) => !snapshot.queueProposals.any((asked) => asked.id == id),
    );
    // A session's run past the queue has its time on its row too (task 150).
    final moving = [?snapshot.loadDesk, ...queues.values].any(
      (desk) =>
          desk.holders.isNotEmpty ||
          desk.waiting.isNotEmpty ||
          desk.standing.isNotEmpty ||
          desk.bypassing > 0,
    );
    if (moving && _stopLoadDeskBeat == null) {
      _stopLoadDeskBeat = _ticker(loadDeskBeatPeriod, () {
        _loadDeskBeat += 1;
        _notify();
      });
    } else if (!moving) {
      _stopLoadDeskBeat?.call();
      _stopLoadDeskBeat = null;
    }
  }

  void _endLoadWaits() {
    _loadPresses.dispose();
    for (final presses in _queuePresses.values) {
      presses.dispose();
    }
    for (final stop in _routinePressesAnswered.values) {
      stop();
    }
    _routinePressesAnswered.clear();
    _stopLoadDeskBeat?.call();
    _stopLoadDeskBeat = null;
  }

  // --- The projects' queues (task 544) --------------------------------------

  /// The owner's presses on each queue, by [ProjectQueue.id].
  final Map<String, LoadDeskPresses> _queuePresses = {};

  /// The queues whose removal waits for its answer, by id.
  final Set<String> _queuesLeaving = {};

  /// The proposals the owner has answered, until a snapshot without them; a
  /// refusal brings one back.
  final Set<String> _proposalsAnswered = {};

  /// What a removal could not do, by the queue's id, and what an answer could
  /// not, by the proposal's. It stands until the owner takes it away or
  /// presses the same again: «no longer stands» comes as the proposal goes,
  /// and one that only went would read as allowed.
  final Map<String, QueueProblem> _queueProblems = {};

  /// The queues as the screen shows them, the owner's presses laid over
  /// their desks; null from a helper that shows none.
  List<ProjectQueue>? get projectQueues => switch (_snapshot?.queues) {
    final queues? => [
      for (final queue in queues)
        switch (_queuePresses[queue.id]?.desk) {
          final desk? => queue.withDesk(desk),
          null => queue,
        },
    ],
    null => null,
  };

  /// What sessions ask about queues, the oldest first.
  List<QueueProposal> get queueProposals =>
      _snapshot?.queueProposals ?? const [];

  /// The queues shown and not kept, as the owner allowed them.
  List<OutsideQueue> get outsideQueues => _snapshot?.outsideQueues ?? const [];

  /// Whether the block of those queues has anything to show: one allowed, one
  /// asked for, or what a press on either could not do.
  bool get outsideQueuesShown =>
      outsideQueues.isNotEmpty ||
      queueProposals.any((asked) => asked.ofOutside) ||
      _queueProblems.values.any((problem) => problem.project.isEmpty);

  /// Has queue [name] shown no more.
  Future<void> removeOutsideQueue(String name) async {
    final id = queueId('', name);
    if (!_queuesLeaving.add(id)) return;
    _queueProblems.remove(id);
    _notify();
    try {
      await _client.request<Map<String, Object?>>(
        type: 'remove_outside_queue',
        payload: {'name': name},
      );
    } catch (error) {
      _queueProblems[id] = (project: '', said: _describeQueue(error, name));
    }
    _queuesLeaving.remove(id);
    _notify();
  }

  Map<String, QueueProblem> get queueProblems =>
      Map.unmodifiable(_queueProblems);

  /// The owner's presses on [queue]'s desk.
  LoadDeskPresses queuePresses(ProjectQueue queue) =>
      _queuePresses[queue.id] ??= _pressesOn(
        () => _snapshot?.queues
            ?.where((each) => each.id == queue.id)
            .firstOrNull
            ?.desk,
        describe: (error) => _describeQueue(error, queue.name),
        queue: {'project': queue.project, 'name': queue.name},
      );

  bool queueLeaving(String id) => _queuesLeaving.contains(id);
  bool queueProposalAnswered(String id) => _proposalsAnswered.contains(id);

  void dismissQueueProblem(String id) {
    if (_queueProblems.remove(id) != null) _notify();
  }

  /// Takes [queue] away; only an empty one goes.
  Future<void> removeQueue(ProjectQueue queue) async {
    if (!_queuesLeaving.add(queue.id)) return;
    _queueProblems.remove(queue.id);
    _notify();
    try {
      await _client.request<Map<String, Object?>>(
        type: 'remove_queue',
        payload: {'project': queue.project, 'name': queue.name},
      );
    } catch (error) {
      _queueProblems[queue.id] = (
        project: queue.project,
        said: _describeQueue(error, queue.name),
      );
    }
    _queuesLeaving.remove(queue.id);
    _notify();
  }

  /// The owner's answer to what a session asks about a queue.
  Future<void> answerQueueProposal(
    QueueProposal proposal, {
    required bool allow,
  }) async {
    final id = proposal.id;
    if (!_proposalsAnswered.add(id)) return;
    _queueProblems.remove(id);
    _notify();
    try {
      await _client.request<Map<String, Object?>>(
        type: 'answer_queue_proposal',
        payload: {'id': id, 'allow': allow},
      );
      // The snapshot without it may be in already.
      if (!queueProposals.any((asked) => asked.id == id)) {
        _proposalsAnswered.remove(id);
      }
    } catch (error) {
      _proposalsAnswered.remove(id);
      _queueProblems[id] = (
        project: proposal.project,
        said: _describeQueue(error, proposal.name),
      );
    }
    _notify();
  }

  /// A queue's refusals in the owner's words: it holds commands, not runs.
  String _describeQueue(Object error, String queue) {
    final words = lookupAppLocalizations(resolvedLocale);
    final branch = landingBranch(queue);
    return switch (error) {
      HelperProtocolException(:final code) => switch (code) {
        'unknown_load_run' => words.failureQueueCommandEnded,
        // Of the landings, whichever branch's queue it was pressed on.
        'queue_busy' when branch != null => words.failureLandingsBusy,
        'queue_proposal_gone' when branch != null =>
          words.failureLandingsProposalGone,
        'queue_not_written' when branch != null =>
          words.failureLandingsNotWritten,
        'queue_unknown' when branch != null => words.failureQueueUnknown(
          branch,
        ),
        'queue_busy' => words.failureQueueBusy(queue),
        'queue_unknown' => words.failureQueueUnknown(queue),
        'queue_proposal_gone' => words.failureQueueProposalGone(queue),
        'queue_not_written' => words.failureQueueNotWritten(queue),
        _ => _describeLoad(error),
      },
      _ => _describe(error),
    };
  }

  /// The desk's refusals in the owner's words; the rest as [_describe] says
  /// them.
  String _describeLoad(Object error) {
    final words = lookupAppLocalizations(resolvedLocale);
    return switch (error) {
      HelperProtocolException(:final code) => switch (code) {
        'owner_only' => words.failureLoadOwnerOnly,
        // The helper is up and its desk is not, yet.
        'runtime_stage_unavailable' => words.failureRuntimeUnavailable,
        'unknown_load_run' => words.failureLoadRunEnded,
        'cannot_pause' => words.failureLoadCannotPause,
        _ => _describe(error),
      },
      _ => _describe(error),
    };
  }

  /// Brings the window of the emulator running [avd] forward, or starts it
  /// when none runs — the press on an emulator's card, by the owner's word of
  /// 2026-11-05: «нужна кнопка, чтобы показать окно эмулятора». See
  /// `docs/records/2026-11-05-emulator-window-design.md`.
  ///
  /// The window does it, not the helper: only the application pressed can
  /// hand another one the front, and an emulator the helper started would
  /// raise adb's server where macOS keeps it off the local network. [row] is
  /// the name the press waits under and its refusal stands under, as for the
  /// lease.
  ///
  /// An emulator started stays under way until adb lists it, at most
  /// [WindowNumber.deviceStartWait]: it takes most of a minute to boot, and a button
  /// pressable meanwhile would start a second one.
  Future<bool> showEmulator(String avd, {required String row}) async {
    final running = _adb.devices.any((device) => device.avdName == avd);
    _adbUnderWay[row] = running
        ? AdbPress.showEmulator
        : AdbPress.startEmulator;
    final kind = _rowOf(row);
    _adbProblems.remove(row);
    _notify();
    final outcome = await _native.showEmulator(avd);
    if (_disposed) return false;
    if (outcome == 'started') {
      _adbUnderWay[row] = AdbPress.startEmulator;
      _emulatorsStarting.remove(row)?.stop();
      final wait = _inForce.time(WindowNumber.deviceStartWait);
      _emulatorsStarting[row] = (
        avd: avd,
        stop: _ticker(wait, () => _endEmulatorWait(row, wait)),
      );
      _notify();
      return true;
    }
    _adbUnderWay.remove(row);
    final words = lookupAppLocalizations(resolvedLocale);
    final said = switch (outcome) {
      'shown' => null,
      'no_window' => words.failureEmulatorNoWindow,
      'no_emulator' => words.failureEmulatorNoSdk,
      'failed' => words.failureEmulatorNotStarted,
      _ => words.failureEmulatorRefused,
    };
    if (said != null && _stillShown(row, kind)) {
      _adbProblems[row] = (said: said, row: kind);
    }
    _notify();
    return said == null;
  }

  /// The emulators started from the panel and not yet listed by adb, by the
  /// name the press waits under, each with its AVD and the way to stop its
  /// limit. One that never comes must not leave the button resting for good.
  final Map<String, ({String avd, void Function() stop})> _emulatorsStarting =
      {};

  /// The limit ran out with no emulator of that AVD in adb's list: the press
  /// stands again, and the row says so.
  void _endEmulatorWait(String row, Duration waited) {
    final starting = _emulatorsStarting.remove(row);
    if (starting == null) return;
    starting.stop();
    _adbUnderWay.remove(row);
    final kind = _rowOf(row);
    if (_stillShown(row, kind)) {
      _adbProblems[row] = (
        said: lookupAppLocalizations(resolvedLocale)
            .failureEmulatorSlow(waited.inSeconds),
        row: kind,
      );
    }
    _notify();
  }

  /// Ends the wait of every started emulator adb now lists.
  void _endEmulatorWaitsListed() {
    if (_emulatorsStarting.isEmpty) return;
    final listed = {for (final device in _adb.devices) ?device.avdName};
    _emulatorsStarting.removeWhere((row, starting) {
      if (!listed.contains(starting.avd)) return false;
      starting.stop();
      _adbUnderWay.remove(row);
      return true;
    });
  }

  void _endEmulatorWaits() {
    for (final starting in _emulatorsStarting.values) {
      starting.stop();
    }
    _emulatorsStarting.keys.forEach(_adbUnderWay.remove);
    _emulatorsStarting.clear();
    for (final starting in _simulatorsStarting.values) {
      starting.stop();
    }
    _simulatorsStarting.keys.forEach(_adbUnderWay.remove);
    _simulatorsStarting.clear();
  }

  /// Brings the booted simulator [udid] forward in Simulator, or boots it
  /// and opens it there — the press on a simulator's row or card, the
  /// twin of [showEmulator]. See
  /// `docs/records/2026-11-06-simulator-lease-design.md`.
  ///
  /// A simulator booted stays under way until the helper lists it booted,
  /// at most [WindowNumber.deviceStartWait].
  Future<bool> showSimulator(String udid, {required String row}) async {
    final booted = _ios.simulators.any(
      (simulator) => simulator.udid == udid && simulator.booted,
    );
    _adbUnderWay[row] = booted
        ? AdbPress.showSimulator
        : AdbPress.startSimulator;
    final kind = _rowOf(row);
    _adbProblems.remove(row);
    _notify();
    final outcome = await _native.showSimulator(udid);
    if (_disposed) return false;
    if (outcome == 'started') {
      _adbUnderWay[row] = AdbPress.startSimulator;
      _simulatorsStarting.remove(row)?.stop();
      final wait = _inForce.time(WindowNumber.deviceStartWait);
      _simulatorsStarting[row] = (
        udid: udid,
        stop: _ticker(wait, () => _endSimulatorWait(row, wait)),
      );
      _notify();
      return true;
    }
    _adbUnderWay.remove(row);
    // Shown: it is up, whatever the helper has listed yet, and a start that
    // waited for the list waits no more.
    if (outcome == 'shown') _simulatorsStarting.remove(row)?.stop();
    final words = lookupAppLocalizations(resolvedLocale);
    final said = switch (outcome) {
      'shown' => null,
      'no_simulator' => words.failureSimulatorNoXcode,
      'failed' => words.failureSimulatorNotStarted,
      _ => words.failureSimulatorRefused,
    };
    if (said != null && _stillShown(row, kind)) {
      _adbProblems[row] = (said: said, row: kind);
    }
    _notify();
    return said == null;
  }

  /// The simulators booted from the panel and not yet listed booted, by the
  /// name the press waits under: see [_emulatorsStarting].
  final Map<String, ({String udid, void Function() stop})> _simulatorsStarting =
      {};

  /// The limit ran out with the simulator still listed as stopped.
  void _endSimulatorWait(String row, Duration waited) {
    final starting = _simulatorsStarting.remove(row);
    if (starting == null) return;
    starting.stop();
    _adbUnderWay.remove(row);
    final kind = _rowOf(row);
    if (_stillShown(row, kind)) {
      _adbProblems[row] = (
        said: lookupAppLocalizations(resolvedLocale)
            .failureSimulatorSlow(waited.inSeconds),
        row: kind,
      );
    }
    _notify();
  }

  /// Ends the wait of every started simulator the helper now lists booted.
  void _endSimulatorWaitsBooted() {
    if (_simulatorsStarting.isEmpty) return;
    final booted = {
      for (final simulator in _ios.simulators)
        if (simulator.booted) simulator.udid,
    };
    _simulatorsStarting.removeWhere((row, starting) {
      if (!booted.contains(starting.udid)) return false;
      starting.stop();
      _adbUnderWay.remove(row);
      return true;
    });
  }

  /// Who holds a phone the owner could not take, from the helper's answer.
  String _heldBy(Object? holder) {
    final words = lookupAppLocalizations(resolvedLocale);
    LeaseHolderView? view;
    if (holder is Map<String, Object?>) {
      try {
        view = LeaseHolderView.fromJson(holder);
      } on FormatException {
        view = null;
      }
    }
    return switch (view) {
      final SessionHolder session => words.leaseAlreadyHeld(
        leaseHolderName(words, session),
      ),
      OwnerHolder() => words.leaseHeldByYou,
      null => words.leaseAlreadyHeldBySomeone,
    };
  }

  /// A refusal of a lease press, in the owner's words. The lease routes'
  /// codes are said here, beside [_describe] rather than in it: the phone a
  /// refusal names is the one pressed, which only this press knows.
  /// `protocol/fixtures/device-lease-owner-failures.json` lists every code the
  /// owner's two routes can send.
  String _describeLease(Object error, String device) {
    final words = lookupAppLocalizations(resolvedLocale);
    return switch (error) {
      HelperProtocolException(:final code) => switch (code) {
        'no_such_device' => words.failureLeaseNoSuchDevice(device),
        'owner_only' => words.failureLeaseOwnerOnly,
        'lease_changed' => words.failureLeaseChanged(device),
        'device_shutting_down' => words.failureDeviceShuttingDown(device),
        // The helper is up and its lease desk is not, yet: the same as a
        // helper not ready to answer at all.
        'runtime_stage_unavailable' => words.failureRuntimeUnavailable,
        _ => _describe(error),
      },
      _ => _describe(error),
    };
  }

  /// What the last press on each row could not do, in the owner's language,
  /// by the key its press went by: a serial, an address, `server`, or the
  /// name of an iPhone's row — see [forgetIosDevice].
  ///
  /// Kept here rather than sent to the banner, because the panel has no banner:
  /// only the dashboard reads [operationError], and a press in the panel that
  /// answered nothing is exactly how this work first went wrong — the owner
  /// pressed, his phone moved, and nothing on screen said whether it had
  /// worked.
  ///
  /// One per row rather than one for the block, by the owner's word of
  /// 2026-09-24 — «если я одновременно буду искать два телефона, то ошибка
  /// последнего затирает ошибку первого». A press on a row clears that row's
  /// sentence and no other; [dismissAdbProblem] clears one by hand; and a
  /// sentence goes by itself once its row has — see [_takeAdb].
  Map<String, String> get adbProblems => Map.unmodifiable({
    for (final MapEntry(:key, :value) in _adbProblems.entries)
      if (!key.startsWith(deviceQueuePrefix) && !key.startsWith(loadRowPrefix))
        key: value.said,
  });

  /// What the presses in the load block could not do, by the key of the row,
  /// with the name it went by then: a refusal may outlive its row.
  Map<String, ({String name, String said})> get loadRowProblems =>
      Map.unmodifiable({
        for (final MapEntry(:key, :value) in _adbProblems.entries)
          if (key.startsWith(loadRowPrefix))
            key: (name: _loadRowNames[key] ?? '', said: value.said),
      });

  final Map<String, String> _loadRowNames = {};

  /// What the row [row] of the load block is called as the owner presses on
  /// it, for what the press may fail to do: see [loadRowProblems].
  void nameLoadRow(String row, String name) => _loadRowNames[row] = name;

  /// Which rows of the load block stand open and which sessions are quiet: for
  /// as long as the window lives, wherever the block is carried.
  final LoadMemory loadMemory = LoadMemory();

  /// Whether a stop was confirmed on every process of [group], and it is not
  /// gone yet.
  bool isLoadStopping(MachineLoadGroup group) =>
      group.processes.isNotEmpty &&
      group.processes.every(
        (process) => _stoppedProcesses.containsKey(processIdentity(process)),
      );

  /// Takes the sentence under one row away once the owner has read it.
  ///
  /// By his word of 2026-09-24. Until then the sentence stood until the next
  /// press, and a press is the one thing a sentence saying the phone is away
  /// asks him not to make. Nothing is sent anywhere: the sentence is the
  /// panel's, not adb's.
  void dismissAdbProblem(String key) {
    if (_adbProblems.remove(key) != null) _notify();
  }

  /// One press in the devices block, from the turning to its answer.
  ///
  /// [ios] for a press on an iPhone's row, whose list is the other half of the
  /// block and is the one asked again once the answer is in.
  Future<bool> _adbCommand(
    String key,
    AdbPress press,
    Map<String, Object?> payload,
    String type, {
    bool ios = false,
  }) async {
    _adbUnderWay[key] = press;
    // Asked before the press, from the list it was made on: the row can leave
    // the list while the press waits — the owner plugging the cable in, say —
    // and its answer has to know what it was said about.
    final row = _rowOf(key);
    _adbProblems.remove(key);
    _notify();
    try {
      final answer = await _client.request<Map<String, Object?>>(
        type: type,
        payload: payload,
      );
      // `start_adb_server` answers with the whole picture, so the block is
      // redrawn from the press itself rather than from the next ask.
      if (answer.containsKey('server')) {
        _takeAdb(AdbFacts.fromJson(answer));
        _helperKnowsAdb = true;
      }
      return true;
    } catch (error) {
      // Not said at all about a row that went while the press waited: the
      // next answer about adb would take it away anyway.
      if (_stillShown(key, row)) {
        _adbProblems[key] = (said: _describe(error), row: row);
      }
      return false;
    } finally {
      _adbUnderWay.remove(key);
      _notify();
      // The row he pressed is drawn from what the server sees, so it is asked
      // again before he can wonder whether the press did anything.
      if (ios) {
        await refreshIos();
      } else if (type != 'start_adb_server') {
        await refreshAdb();
      }
    }
  }

  /// Whether the helper can say what state a hook is in.
  bool get knowsHooks => _helperKnowsHooks;

  List<HookState> get hooks => _hooks;

  /// The agents' folders of settings of their own the helper has seen a
  /// session of the owner's run with, and what stands in them (task 590).
  List<HookState> get hookFolders => _hookFolders;

  /// Those with no hooks of saqlume's whose × nobody pressed: a row each
  /// among the panel's alerts.
  List<HookState> get hookFoldersOffered => [
    for (final folder in _hookFolders)
      if (folder.offersFolder && !_hookFoldersDeclined.contains(folder.place))
        folder,
  ];

  /// The vendors whose hook stands in the configuration and will not run
  /// until the agent has shown it to the owner — Codex's `/hooks`.
  ///
  /// Read from the same answer the banner is said from, so the banner and the
  /// row with what is open cannot disagree about which hook it is.
  ///
  /// Codex's only while Codex is seen on this machine ([_codexThere]): the
  /// first launch writes its hook where there is no Codex, and the alert
  /// stood there for good, with nothing to do about it (task 432).
  List<AgentVendor> get unshownHooks => [
    for (final hook in _hooks)
      if (hook.reasons.contains(HookRepairReason.hooksNotTrusted) &&
          (hook.vendor != AgentVendor.codex || _codexThere == true))
        hook.vendor,
  ];

  /// Whether Codex's hook stands unshown, whatever is known of Codex.
  bool get _codexAwaitsShowing => _hooks.any(
    (hook) =>
        hook.vendor == AgentVendor.codex &&
        hook.reasons.contains(HookRepairReason.hooksNotTrusted),
  );

  /// Whether Codex is on this machine: true when its program was found or
  /// a row of it is in the panel — a grey one too, as a closed window's
  /// conversation stays until it is deleted; false when the last look found
  /// nothing and no row is there; null until the first look has answered.
  bool? get _codexThere {
    if (_findCodex == null || _codexRowsShown) return true;
    return _codexFound;
  }

  /// Whether the last snapshot has a row of Codex: its sessions, the
  /// conversations its server let go, and the tabs that show one.
  bool get _codexRowsShown =>
      _snapshot?.agentRows.any((row) => row.vendor == AgentVendor.codex) ??
      false;

  /// Looks for Codex's program, unless a look is under way; what it says
  /// goes into the banners and the alert at once.
  void _lookForCodex() {
    final find = _findCodex;
    if (find == null || _lookingForCodex || _disposed) return;
    _lookingForCodex = true;
    unawaited(
      find().then((path) => path != null, onError: (Object _) => false).then((
        found,
      ) {
        _lookingForCodex = false;
        if (_disposed) return;
        _codexFound = found;
        _announceHooks();
        _notify();
      }),
    );
  }

  /// The places whose hooks a press here would repair.
  ///
  /// Trust alone is not that: Codex records it on its own screen, and it has
  /// a row and a banner of its own. Everything else a standing hook can be
  /// told is lifted by writing it again — the same line the settings page
  /// draws its buttons by.
  List<HookPlace> get hooksAwaitingRepair => [
    for (final hook in [..._hooks, ..._hookFolders])
      if (hook.state == HookInstallationState.needsRepair &&
          hook.linkedTo == null &&
          (hook.reasons.isEmpty ||
              hook.reasons.any(
                (reason) => reason != HookRepairReason.hooksNotTrusted,
              )))
        hook.place,
  ];

  Future<bool> setTelegramToken(String token) => _command(() async {
    await _client.request<Map<String, Object?>>(
      type: 'set_telegram_token',
      payload: {'token': token},
    );
  });

  Future<BindingChallenge?> beginBinding() => _attempt(
    () async => BindingChallenge.fromJson(
      await _client.request<Map<String, Object?>>(
        type: 'begin_binding',
        payload: const {},
      ),
    ),
  );

  /// The sessions whose stop is under way, from the first press to the last
  /// dialog closing.
  final Set<String> _stopping = {};

  /// Whether this session already has a stop running.
  ///
  /// The press is answered by a round trip to the helper and the helper waits
  /// ten seconds between its signals, so the screen stands still exactly when a
  /// hand reaches for the button again. A second flow would ask for a second
  /// challenge — one issued against the tree as it stood before the first kill.
  bool isStopping(String sessionId) => _stopping.contains(sessionId);

  /// Claims the stop for this session, answering false when one is already
  /// running. The press that claims it is the one that runs the flow.
  bool claimStop(String sessionId) {
    if (!_stopping.add(sessionId)) return false;
    _notify();
    return true;
  }

  void releaseStop(String sessionId) {
    if (!_stopping.remove(sessionId)) return;
    _notify();
  }

  Future<StopChallenge?> prepareStop(String sessionId) => _attempt(
    () async => StopChallenge.fromJson(
      await _client.request<Map<String, Object?>>(
        type: 'prepare_stop',
        payload: {'session_id': sessionId},
      ),
    ),
  );

  /// One process of the owner's own, named by the pair that says which process
  /// it is. The helper decides whether that pair is still something it may
  /// signal; this side only says which row was pressed.
  Future<StopChallenge?> prepareProcessStop({
    required int pid,
    required DateTime startedAt,
  }) => _attempt(
    () async => StopChallenge.fromJson(
      await _client.request<Map<String, Object?>>(
        type: 'prepare_process_stop',
        payload: {
          'pid': pid,
          'started_at': startedAt.toUtc().toIso8601String(),
        },
      ),
    ),
  );

  /// Every process of a gathered row, each by its pair, in one stop. One
  /// stop rather than one each: the helper answers the window's requests in
  /// turn, and three stops of a ten-second wait held the line for thirty.
  Future<StopChallenge?> prepareProcessesStop(
    List<({int pid, DateTime startedAt})> processes,
  ) => _attempt(
    () async => StopChallenge.fromJson(
      await _client.request<Map<String, Object?>>(
        type: 'prepare_processes_stop',
        payload: {
          'processes': [
            for (final process in processes)
              {
                'pid': process.pid,
                'started_at': process.startedAt.toUtc().toIso8601String(),
              },
          ],
        },
      ),
    ),
  );

  /// Which processes of a question the owner is reading still run.
  ///
  /// Asked every second while the question is up, so it is not an operation:
  /// it neither marks the window busy nor speaks of an error. A check that
  /// fails leaves the question as it was, and the press checks everything
  /// again anyway.
  Future<StopCheck?> checkStop(String challengeId) async {
    try {
      return StopCheck.fromJson(
        await _client.request<Map<String, Object?>>(
          type: 'check_stop',
          payload: {'challenge_id': challengeId},
        ),
      );
    } on Object {
      return null;
    }
  }

  Future<StopResult?> confirmStop(String challengeId) => _attempt(
    () async => StopResult.fromJson(
      await _client.request<Map<String, Object?>>(
        type: 'confirm_stop',
        payload: {'challenge_id': challengeId},
      ),
    ),
  );

  Future<StopChallenge?> prepareForceStop(String previousResultId) => _attempt(
    () async => StopChallenge.fromJson(
      await _client.request<Map<String, Object?>>(
        type: 'prepare_force_stop',
        payload: {'previous_result_id': previousResultId},
      ),
    ),
  );

  Future<DiagnosticManifest?> previewDiagnostics() => _attempt(
    () async => DiagnosticManifest.fromJson(
      await _client.request<Map<String, Object?>>(
        type: 'preview_diagnostics',
        payload: const {},
      ),
    ),
  );

  /// Exports what the owner approved, named by the hash of that exact manifest.
  /// Returns the file name the helper wrote.
  Future<String?> exportDiagnostics({
    required String manifestHash,
    required String destinationPath,
  }) => _attempt(() async {
    final payload = await _client.request<Map<String, Object?>>(
      type: 'export_diagnostics',
      payload: {
        'manifest_hash': manifestHash,
        'destination_path': destinationPath,
      },
    );
    return payload['filename'] as String? ?? '';
  });

  /// What the helper knows of new releases; null until it says.
  Updates? get updates => _snapshot?.updates;

  /// Whether the window asks if new releases are to be looked for. From the
  /// press on it does not, unless the helper refuses the answer.
  bool get asksAboutUpdates => !_updatesAnswered && (updates?.ask ?? false);
  bool _updatesAnswered = false;

  /// The new release to tell of over the consoles: none once its line is put
  /// away.
  NewRelease? get releaseTold => switch (updates?.newer) {
    final newer? when !newer.dismissed && newer.version != _releasePutAway =>
      newer,
    _ => null,
  };
  String? _releasePutAway;

  /// Asks GitHub now, whatever the setting says: the press is the
  /// permission. What it found comes with the snapshot. Null when the helper
  /// failed, which the notice over the consoles tells.
  Future<UpdateLook?> checkForUpdates() => _attempt(() async {
    try {
      final answer = await _client.request<Map<String, Object?>>(
        type: 'check_for_updates',
        payload: const {},
      );
      return answer['state'] == 'unavailable'
          ? UpdateLook.nowhere
          : UpdateLook.answered;
    } on HelperProtocolException catch (refusal) {
      return UpdateLook.ofRefusal(refusal.code) ?? (throw refusal);
    }
  });

  /// The owner's answer to whether new releases are to be looked for.
  Future<void> answerUpdateChecks({required bool on}) async {
    _updatesAnswered = true;
    final written = await _command(
      () => _client.request<Map<String, Object?>>(
        type: 'answer_update_checks',
        payload: {'on': on},
      ),
    );
    if (written) return;
    _updatesAnswered = false;
    _notify();
  }

  /// Puts away the line about the release [version].
  Future<void> dismissRelease(String version) async {
    _releasePutAway = version;
    final written = await _command(
      () => _client.request<Map<String, Object?>>(
        type: 'dismiss_release',
        payload: {'version': version},
      ),
    );
    if (written || _releasePutAway != version) return;
    _releasePutAway = null;
    _notify();
  }

  Future<UninstallPlan?> prepareUninstall() => _attempt(
    () async => UninstallPlan.fromJson(
      await _client.request<Map<String, Object?>>(
        type: 'prepare_uninstall',
        payload: const {},
      ),
    ),
  );

  Future<bool> removeIntegrations() => _command(() async {
    _telegramLeft = null;
    _claudeServerLeft = false;
    _hooksLeft = const [];
    final said = await _client.request<Map<String, Object?>>(
      type: 'remove_integrations',
      payload: const {},
    );
    if (said['telegram_left'] case final String left) _telegramLeft = left;
    _hooksLeft = HelperLeftovers.foldersFromJson(said);
    // Linux: `saqlume-helper uninstall` does it, with or without a window.
    if (NativeControl.linux == null) await _removeClaudeServerForGood();
  });

  /// Has Claude Code forget Saqlume's MCP server as Saqlume leaves the Mac:
  /// the helper only reads Claude's file (task 471). While the helper is up,
  /// for the file is judged by its answer. One that stays stops nothing: the
  /// removal goes on and says it ([helperLeftovers]).
  Future<void> _removeClaudeServerForGood() async {
    final registration = _claudeMcp;
    if (registration == null) return;
    await refreshHooks();
    final folders = _claudeFoldersWithServer;
    final usual = _serverOf(AgentVendor.claude) == McpServerState.installed;
    if (folders.isEmpty && !usual) return;
    for (final folder in folders) {
      await registration.remove(folder: folder.folder);
    }
    if (usual) await registration.remove();
    await refreshHooks();
    _claudeServerLeft =
        _serverOf(AgentVendor.claude) == McpServerState.installed ||
        _claudeFoldersWithServer.isNotEmpty;
  }

  /// The folders of settings of their own whose Claude Code lists our server.
  List<HookState> get _claudeFoldersWithServer => [
    for (final folder in _hookFolders)
      if (folder.vendor == AgentVendor.claude &&
          folder.mcp == McpServerState.installed)
        folder,
  ];

  /// Whether Claude Code still lists the server after [removeIntegrations].
  bool _claudeServerLeft = false;

  /// What of Telegram [removeIntegrations] said is left: the token's store
  /// was locked or out of reach. The uninstall after it reads the channel
  /// already off and says nothing of it (review of task 111, finding 4).
  String? _telegramLeft;

  /// The folders of settings [removeIntegrations] could not clear of hooks.
  List<String> _hooksLeft = const [];

  /// Asks the helper to stop. The answer arrives before the process is gone, so
  /// the caller has to watch the socket rather than believe this reply.
  Future<bool> shutdownHelper() => _command(() async {
    await _client.request<Map<String, Object?>>(
      type: 'shutdown',
      payload: const {},
    );
  });

  Future<void> refreshRegistrations() => _attempt(asked: false, () async {
    // A window that owns no buttons has nothing to do with what the system
    // thinks is registered, and asking would only raise an error it cannot act
    // on.
    if (!speaksToHost) return;
    try {
      final helper = await _native.helperStatus();
      final loginItem = await _native.mainAppLoginStatus();
      _helperRegistration = helper;
      _loginItemRegistration = loginItem;
    } finally {
      _registrationRead = true;
    }
  });

  /// Registers the helper, and first clears whatever would refuse the
  /// registration.
  ///
  /// Three things have to happen and only the last one used to. Ad-hoc signing
  /// ties the launch constraint to the file's hash, so a rebuilt helper is a
  /// different program to the system and the standing record refuses it. That
  /// record survives a job launchd has already given up on, so it has to be
  /// removed; and a live job survives the removal, so it has to stop first.
  ///
  /// This does not make the cycle unnecessary — without a Developer ID it is
  /// needed after every rebuild that relinks the helper. It makes it stop being
  /// something to remember, and stop needing a terminal.
  /// Whether the registration cycle is running.
  ///
  /// Told apart from [isBusy], which every operation sets: this is the one that
  /// can take half a minute, because it waits to find out whether the helper
  /// actually came up, and it is the one worth showing progress for.
  bool get isRegisteringHelper => _registeringHelper;

  /// Whether the registration has already been issued without being asked in
  /// this run. Once, whatever happens next: a cycle that failed will fail again
  /// on the next reconnection, and a person watching a window try the same
  /// thing every few seconds has been given a fault, not a convenience.
  var _registeredUnasked = false;

  /// Registers the helper without being asked, when the machine plainly needs
  /// it, by the owner's word of 2026-09-08: «можно и без него автоматически
  /// цикл регистрации helper».
  ///
  /// Two cases and only two.
  ///
  /// **Nothing is registered** — a first install. The person who just opened
  /// saqlume has no reason to know that a background item is what makes it
  /// work, and the README asking him to find it in Settings is a step that can
  /// be taken for him.
  ///
  /// **The helper answering is another release** — a reinstall. The launch
  /// record still points at the bundle that was replaced, and without a
  /// Developer ID the constraint is tied to the file's hash, so the helper that
  /// comes up is the one from before or none at all. The versions say it: one
  /// number for the application and the helper both, because they ship in one
  /// bundle.
  ///
  /// What it does **not** do is act on `requiresApproval`. macOS is holding the
  /// item and waiting for the person; issuing the registration again cannot
  /// move that, and the window already says in words what will. Nor does it act
  /// on the build moment, which on the owner's own machine differs almost
  /// always and would mean a cycle after every rebuild he did not ask for.
  ///
  /// Nor on a helper the owner took off with «Unregister helper»
  /// ([helperHeldOff]): a first start, another release and another window
  /// all leave it off until he registers it (the owner's word of
  /// 2026-12-22, task 430). Such a helper has no stale record to replace,
  /// which is what the reinstall case is for.
  ///
  /// Only the window that owns registration does this: the panel reads.
  void _registerIfTheMachineNeedsIt() {
    if (!speaksToHost || _registeredUnasked || _registeringHelper) return;
    // Taken off by the owner: kept off over a first start, another release
    // and another window alike, until he registers it (task 430).
    if (helperHeldOff) return;
    final registration = _helperRegistration;
    final nothingRegistered =
        registration == NativeServiceStatus.notRegistered ||
        registration == NativeServiceStatus.notFound;
    final ours = appVersion;
    final theirs = helperVersion;
    final anotherRelease = ours != null && theirs != null && ours != theirs;
    // Linux: the helper was installed by another build of the window, moved
    // or built elsewhere, and would refuse the owner's commands from this
    // one (`install --window`, task 111).
    final anotherWindow = !_native.helperKnowsThisWindow;
    if (!nothingRegistered && !anotherRelease && !anotherWindow) return;
    _registeredUnasked = true;
    unawaited(registerHelper());
  }

  Future<void> registerHelper() => _attempt(_registerMarked);

  /// Registers the helper the owner took off, for the removal that goes
  /// through it (task 429): the cycle of «Зарегистрировать helper», with its
  /// outcome. False, and the refusal over the window, when no helper answers
  /// after it — macOS waits for Login Items, the helper did not start, or the
  /// registration was refused — so that the removal stops before its first
  /// step, having taken nothing away.
  Future<bool> registerHelperToUninstall() async {
    final answered = await _attempt(() async {
      await _registerMarked();
      // Login Items: the cycle returns, and nothing will start the helper
      // until the owner allows it.
      if (!isConnected) {
        throw HelperDisconnectedException(why: _helperAbsence());
      }
      return true;
    });
    return answered ?? false;
  }

  Future<void> _registerMarked() async {
    if (helperHeldOff) _leavingHeldOff = true;
    _registeringHelper = true;
    _notify();
    try {
      await _runRegistrationCycle();
    } finally {
      _registeringHelper = false;
      _notify();
    }
  }

  Future<void> _runRegistrationCycle() async {
    // Linux: `install` over the running service puts the new program in
    // place and restarts it, taking nothing away; `uninstall` would take the
    // hooks, the Telegram token and the MCP entry with it (task 111).
    if (NativeControl.linux != null) {
      _helperRegistration = await _native.registerHelper();
      _refuseAMissingHelper();
      if (await _waitForHelperToAnswer()) return;
      throw const HelperDidNotStart();
    }
    // Two passes, and the reason is a race rather than a superstition.
    // Unregistering returns before the system has actually invalidated the
    // launch record: measured once, the invalidation landed ten seconds later.
    // A registration issued in the meantime finds the record still there and
    // reuses it — checksum of the previous binary and all — so the helper is
    // refused by its own launch constraint. The failed attempt takes long
    // enough for the invalidation to land, which is why a second pass finds a
    // clean record and succeeds.
    //
    // Judged by outcome rather than by pausing a guessed number of seconds: the
    // thing worth knowing is whether the helper came up, and that is a fact the
    // panel can check.
    for (var attempt = 0; attempt < 2; attempt++) {
      await _stopHelperIfRunning();
      // Not guarded: registering over a record that is still there recreates
      // exactly the state this exists to clear.
      _helperRegistration = await _native.unregisterHelper();
      _helperRegistration = await _native.registerHelper();
      _refuseAMissingHelper();
      // The system took the record and is waiting for the owner to allow it in
      // Login Items. Nothing in this cycle brings the helper up until he does:
      // a second pass would spend another deadline waiting for a program the
      // system will not start, and end by advising him to press the button
      // again — the one thing that cannot help. What does help is already on
      // the screen, in the panel's own words, because the registration state
      // says it.
      if (_helperRegistration == NativeServiceStatus.requiresApproval) return;
      if (await _waitForHelperToAnswer()) return;
    }
    throw const HelperDidNotStart();
  }

  /// A bundle without the helper: nothing was registered, and waiting for a
  /// program that is not there ends in «did not start, register again»,
  /// which cannot help (review of task 429, finding 1).
  void _refuseAMissingHelper() {
    if (_helperRegistration == NativeServiceStatus.notFound) {
      throw const HelperDisconnectedException(why: HelperAbsence.missing);
    }
  }

  Future<void> _stopHelperIfRunning() async {
    if (!isConnected) return;
    try {
      await _client.request<Map<String, Object?>>(
        type: 'shutdown',
        payload: const {},
      );
    } on HelperProtocolException {
      // Asking politely is the courtesy, not the mechanism. A helper too old to
      // know this route is exactly the one this cycle exists to replace, and
      // unregistering signals the job anyway — which is how it ended before this
      // step existed at all.
      return;
    } on HelperDisconnectedException {
      // It answers the shutdown and then goes, and the two are close enough
      // together that the socket sometimes breaks first. A helper that left is
      // what this step was asking for, not a reason to stop the cycle and tell
      // the owner the helper disconnected.
      return;
    }
    // The answer arrives before the process is gone, so the socket going quiet
    // is the evidence, not the reply.
    await waitForHelperToStop();
  }

  /// Whether the helper came up, waited for rather than assumed.
  ///
  /// A registration that succeeded says the record was written, not that the
  /// program behind it was allowed to run — which is the whole failure this
  /// exists to notice.
  Future<bool> _waitForHelperToAnswer() async {
    if (isConnected) return true;
    final answered = Completer<bool>();
    void watch() {
      if (isConnected && !answered.isCompleted) answered.complete(true);
    }

    addListener(watch);
    try {
      return await answered.future.timeout(
        _helperStartDeadline,
        onTimeout: () => false,
      );
    } finally {
      removeListener(watch);
    }
  }

  /// Waits for the socket to go quiet, which is the only evidence that the
  /// helper actually left. It gives up after a while rather than waiting for
  /// good: whatever comes next reports the refusal if the helper is somehow
  /// still there.
  /// Answers whether the socket actually went quiet: giving up is news the
  /// caller has to act on, not a step that silently counts as done.
  Future<bool> waitForHelperToStop() async {
    if (!isConnected) return true;
    final stopped = Completer<void>();
    void watch() {
      if (!isConnected && !stopped.isCompleted) stopped.complete();
    }

    addListener(watch);
    try {
      await stopped.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () {},
      );
    } finally {
      removeListener(watch);
    }
    return !isConnected;
  }

  /// «Unregister helper»: taken off, and kept off over the window's next
  /// starts until the owner registers it (task 430).
  Future<bool> unregisterHelper() => _command(() async {
    _leavingHeldOff = false;
    _helperRegistration = await _native.withdrawHelper();
  });

  /// The helper's part of removing Saqlume: on Linux the hooks, the MCP
  /// entry and the Telegram token go with the service (task 415).
  Future<bool> removeHelper() => _command(() async {
    _helperRegistration = await _native.removeHelper();
  });

  /// What the removal left, with how to take it away. On the Mac, Claude's
  /// MCP server ([removeIntegrations]); on Linux, what the last
  /// [removeHelper] could not take away, and the Telegram token's word from
  /// [removeIntegrations] when the uninstall had none.
  HelperLeftovers? get helperLeftovers {
    if (NativeControl.linux == null) {
      return _claudeServerLeft || _hooksLeft.isNotEmpty
          ? HelperLeftovers(claudeServer: _claudeServerLeft, hooks: _hooksLeft)
          : null;
    }
    final left = _native.helperLeftovers;
    final telegram = left?.telegram ?? _telegramLeft;
    if (left == null && telegram == null && _hooksLeft.isEmpty) return null;
    return HelperLeftovers(
      telegram: telegram,
      claudeServer: left?.claudeServer ?? false,
      hooks: left == null || left.hooks.isEmpty ? _hooksLeft : left.hooks,
    );
  }

  /// What macOS answers may be its own — approval in Login Items — so the
  /// line is not drawn ahead of it; the button says it is under way instead
  /// ([isChangingLoginItem]).
  Future<void> setLoginItemEnabled(bool enabled) async {
    _changingLoginItem += 1;
    try {
      await _attempt(() async {
        _loginItemRegistration = await _native.setMainAppLoginEnabled(enabled);
      });
    } finally {
      _changingLoginItem -= 1;
      _notify();
    }
  }

  var _changingLoginItem = 0;

  /// Whether opening at login is being changed and macOS has not answered.
  bool get isChangingLoginItem => _changingLoginItem > 0;

  Future<void> showLoginItemsSettings() =>
      _attempt(_native.showLoginItemsSettings);

  /// Whether saqlume is being removed. It takes seconds, over which the owner
  /// may leave the settings and come back: a second removal would talk to a
  /// helper the first one is taking down.
  bool get isUninstalling => _uninstalling;
  var _uninstalling = false;

  /// Runs [removal], or a part of it, as the one under way.
  Future<void> whileUninstalling(Future<void> Function() removal) async {
    _uninstalling = true;
    _notify();
    try {
      await removal();
    } finally {
      _uninstalling = false;
      _notify();
    }
  }

  /// What a removal would take from this Mac; none when the host refused.
  Future<Removal?> describeRemoval() => _attempt(_native.describeRemoval);

  /// What the window lets go of before the data directory goes: whatever of
  /// it writes there. Set by the window as it comes up.
  Future<void> Function()? _letGoOfLocalData;

  /// What the window takes back when the data stayed after it let go.
  void Function()? _localDataKept;

  /// Answers «Quit» to the window's question of quitting, when one still
  /// waits from before: the quit it belongs to would hold up the next one.
  /// Set by the window as it comes up.
  void Function()? answerQuitQuestion;

  /// The windows whose typed text would be lost if saqlume quit now, by name:
  /// a removal says them before the owner agrees, for its quit asks nothing.
  /// Set by the window as it comes up.
  Future<List<String>> Function()? unsentTexts;

  /// [letGo] is what the window does before its data goes to the Trash,
  /// [kept] what it does when the data stayed all the same.
  void beforeLocalDataGoes(
    Future<void> Function() letGo, {
    void Function()? kept,
  }) {
    _letGoOfLocalData = letGo;
    _localDataKept = kept;
  }

  /// The data directory to the Trash, and the app quits: the window first
  /// lets go of its terminals and its journal, which write there, and once the
  /// data is gone nothing is left to come back to. False, with the app
  /// staying, when the host refused to move the data: before the window lets
  /// go when it can tell, a folder on another file system than the Trash
  /// (task 431), and the window writing its drafts again when it could not.
  ///
  /// The owner's word of 2026-11-01: the terminals close first, then the
  /// window.
  Future<bool> trashLocalDataAndQuit({List<String> extra = const []}) async {
    if (await takeLocalData(extra: extra) == null) return false;
    await _attempt(_native.quit);
    return true;
  }

  /// The data directory to the Trash, the window letting go of it first, as
  /// [trashLocalDataAndQuit] does without the quit. What stayed of the
  /// folders beside it, or null when the data itself did. The host refuses
  /// while the helper is still answering: this comes after a shutdown.
  /// [extra]: the helper's data folders its plan named, on Linux (task 431).
  Future<List<String>?> takeLocalData({List<String> extra = const []}) async {
    if (!await _command(() => _native.checkLocalData(extra: extra))) {
      return null;
    }
    await _letGoOfLocalData?.call();
    final stayed = await _attempt(() => _native.trashLocalData(extra: extra));
    if (stayed == null) _localDataKept?.call();
    return stayed;
  }

  /// The app itself to the Trash. False when it stayed, which the removal's
  /// own window says rather than the page's banner: the app quits next.
  Future<bool> trashApp() async {
    try {
      await _native.trashApp();
      return true;
    } on Exception {
      return false;
    }
  }

  /// The quit that ends a removal: the owner has said yes to it already, and
  /// a «Cancel» would leave an app running that is in the Trash.
  Future<void> quitAfterRemoval() async {
    answerQuitQuestion?.call();
    await _attempt(() => _native.quit(asked: true));
  }

  @override
  void dispose() {
    // The widget lifecycle gives `dispose` no way to say «not yet», so this one
    // starts the closing and lets it finish on its own. Whoever can wait calls
    // [close] instead, and is handed this same closing.
    _closing ??= _release();
    super.dispose();
  }

  /// Closes everything the controller owns, and answers when it is closed.
  ///
  /// [dispose] cannot answer that: it returns `void` because `ChangeNotifier`
  /// says so, and what it starts — cancelling two subscriptions and unwinding
  /// the client's connection, its reconnection loop and every request still in
  /// flight — is asynchronous to the last step. Dropped into the void, that
  /// work outlives whoever started it: the case that ends here goes on to kill
  /// the helper and delete the temporary home the loop is still reconnecting
  /// to, and a scope nobody waits for is how a test process comes to hang with
  /// nothing left to run.
  ///
  /// Idempotent, and safe after [dispose]: the second caller is handed the
  /// closing that is already under way.
  ///
  /// **Not for a `testWidgets` teardown.** That runs on a fake clock, and a
  /// real future awaited there is never completed by anything: the case stops
  /// where it is, the whole suite stops with it, and what is left behind is a
  /// `flutter_tester` with nothing to run. Waiting is for whoever has a real
  /// event loop — the cases in `test_integration/`, which go on to kill the
  /// helper and delete the home this is still unwinding from.
  Future<void> close() {
    final closing = _closing;
    if (closing != null) return closing;
    dispose();
    return _closing!;
  }

  /// What closing actually is: two subscriptions and the client, whose own
  /// unwinding covers the connection, the reconnection loop and every request
  /// still in flight.
  Future<void> _release() {
    _disposed = true;
    _stopTicking?.call();
    _stopTicking = null;
    _stopCountingSilence?.call();
    _stopCountingSilence = null;
    _endLeaseWaits();
    _endEmulatorWaits();
    _endLoadWaits();
    _fallback?.removeListener(_notify);
    _fallback?.dispose();
    outside?.removeListener(_notify);
    outside?.dispose();
    _values?.removeListener(_valuesChanged);
    final cancellations = [
      ?_stateSubscription?.cancel(),
      ?_snapshotSubscription?.cancel(),
    ];
    _stateSubscription = null;
    _snapshotSubscription = null;
    return Future.wait<void>([...cancellations, _client.disconnect()]);
  }

  /// The closing, once it has been started. Held so a second caller waits for
  /// the first one's rather than starting another.
  Future<void>? _closing;

  /// Cancelling the subscriptions does not unwind a request already in flight,
  /// and its answer still runs through the same code that tells the widgets to
  /// rebuild. A window closed while the app was asking the helper something
  /// therefore reported into a notifier that no longer exists.
  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  void _acceptConnectionState(HelperConnectionState state) {
    final wasConnected = isConnected;
    _connectionState = state;
    if (state == HelperConnectionState.connected) {
      _lostAt = null;
      _leavingHeldOff = false;
    } else {
      if (wasConnected) _lostAt = _clock();
      _heardOverThisConnection = false;
    }
    if (!wasConnected && state == HelperConnectionState.connected) {
      _helperIsBack();
      // The handshake has just said which release is answering, and that is the
      // one thing that tells a reinstall apart from an ordinary launch.
      _registerIfTheMachineNeedsIt();
      // The chart covers a day and the sections below it cover an hour. Both
      // answers are one query each, and one connection is when to ask.
      // The side panels' hour first, then the centre's day: two small
      // queries, and the day answered last is the one the overview reads.
      unawaited(refreshGlanceSeries());
      unawaited(refreshHostSeries());
      unawaited(refreshIncidents());
      unawaited(refreshHistory());
      // The chart colours its height by the load rule's thresholds, so the
      // catalogue is asked for here and not only when the settings open.
      unawaited(refreshRules());
      // The owner restarts the helper from the settings page itself, and the
      // helper he restarts may be the first one that can answer for hooks at
      // all. Asked only when the page opened, the row would keep offering both
      // buttons until he left the page and came back.
      unawaited(refreshHooks().then((_) => addPendingClaudeServer()));
      if (_ownerTerminal case final tty?) {
        unawaited(_tellOwnerTerminal(tty));
      }
    }
    if (wasConnected != (state == HelperConnectionState.connected)) {
      // Either way across the line. macOS holding the helper under Login Items
      // looks exactly like a helper that crashed — the socket stops answering
      // for both — and only the registration tells them apart. Asked once at
      // start-up, it went on answering "enabled" for as long as the window
      // stayed open, and closing the panel changed nothing: it is ordered out,
      // not rebuilt. Asked only on the way down, the warning then outlived the
      // condition and contradicted the live dashboard under it.
      unawaited(refreshRegistrations());
    }
    if (state == HelperConnectionState.incompatible) {
      // The versions themselves reach whoever was waiting on a request; the
      // stream carries only the fact, so this says only what the fact means.
      _operationError = lookupAppLocalizations(resolvedLocale)
          .failureIncompatibleProtocol;
      _errorLostHelper = false;
      _errorHelperBack = false;
    }
    _followFallback();
    _applyMenuWords();
    _watchStaleness();
    _notify();
  }

  /// Claude Code is asked only while nothing at all has come from the helper
  /// and it does not answer. A helper that answers is about to publish; the
  /// first snapshot ends the asking for good.
  void _followFallback() {
    final fallback = _fallback;
    if (fallback == null) return;
    if (_snapshot != null) {
      fallback.retire();
    } else if (isConnected) {
      fallback.pause();
    } else {
      fallback.resume();
    }
  }

  /// The pulse follows the sentence it drives: seconds while the age is counted
  /// in seconds, and coarser once minutes and hours are what it says. A window
  /// nobody closed must not spend the night rebuilding itself once a second to
  /// redraw a number that changes hourly.
  Duration get _stalePulse {
    final age = snapshotAge ?? Duration.zero;
    if (age.inMinutes < 1) return const Duration(seconds: 1);
    if (age.inHours < 1) return const Duration(seconds: 30);
    return const Duration(minutes: 5);
  }

  void _watchStaleness() {
    if (isConnected || _snapshot == null) {
      _stopTicking?.call();
      _stopTicking = null;
      _tickingEvery = null;
      return;
    }
    // Within the grace the beat is what says it is over.
    final wanted = isStale ? _stalePulse : const Duration(seconds: 1);
    if (_tickingEvery == wanted) return;
    _stopTicking?.call();
    _tickingEvery = wanted;
    _stopTicking = _ticker(wanted, () {
      _notify();
      _watchStaleness();
    });
  }

  /// Starts the silence over, and keeps counting it while there is something
  /// to wait for: a helper that publishes on every cycle.
  void _heardFromHelper(Snapshot snapshot) {
    _heardAt = _clock();
    _heardOverThisConnection = true;
    _silence = Duration.zero;
    _silenceBeatAt = _heardAt;
    final beat = _silenceBeatTicker;
    if (beat == null || !snapshot.settings.monitoringEnabled) {
      _stopCountingSilence?.call();
      _stopCountingSilence = null;
    } else {
      _stopCountingSilence ??= beat(_silenceBeat, _countSilence);
    }
  }

  void _countSilence() {
    final now = _clock();
    final last = _silenceBeatAt ?? now;
    _silenceBeatAt = now;
    var gap = now.difference(last);
    if (gap.isNegative) gap = Duration.zero;
    if (gap > _silenceBeatCap) gap = _silenceBeatCap;
    final before = helperSilence;
    _silence += gap;
    final after = helperSilence;
    // Said in minutes: a rebuild every beat would redraw the same words.
    if ((before == null) != (after == null) ||
        (after != null && before!.inMinutes != after.inMinutes)) {
      _notify();
    }
  }

  void _acceptSnapshot(Snapshot sent) {
    final snapshot = sent.onTerminals(_ttyLeaders);
    _settleSettingsAsked(snapshot);
    _settingAsksAnswered.removeWhere(
      (id, taken) => taken || !snapshot.settingAsks.any((ask) => ask.id == id),
    );
    final departed = _snapshot?.incidents
        .map((incident) => incident.id)
        .toSet()
        .difference(snapshot.incidents.map((incident) => incident.id).toSet());
    if (departed != null && departed.isNotEmpty) {
      // An incident leaves the snapshot when it recovers, and the incident page
      // is the only place it exists afterwards. Without asking again it would
      // just vanish off the page while the owner was looking at it.
      unawaited(refreshIncidents());
    }
    // What stands in the hook configurations is asked for, not streamed, and
    // until now it was asked for only at a connection, at the opening of the
    // page, and after a button here. An application left up for a week meets
    // none of those, so a hook that stopped running in the meantime went
    // unsaid — and the banner about one already said stayed up after the owner
    // had gone and fixed it.
    if (_helperKnowsHooks &&
        snapshot.hookConfigurationStamp != _hookStampWhenAsked) {
      _hookStampWhenAsked = snapshot.hookConfigurationStamp;
      unawaited(refreshHooks());
    }
    final codexRowsBefore = _codexRowsShown;
    _snapshotSent = sent;
    _snapshot = snapshot;
    _followRuleSettings();
    if (_codexRowsShown != codexRowsBefore) {
      if (_hooksAnswered) _announceHooks();
      // The rows held it, and the program was never looked for: the last of
      // them gone, the look says whether Codex is still here.
      if (!_codexRowsShown && _codexAwaitsShowing) _lookForCodex();
    }
    lidPresentOnLinux = snapshot.sleep.lidPresent;
    // Published after the lease changed, or with the next cycle: either way
    // the lease on those rows is drawn as it now stands, so their presses
    // stand again.
    if (_leasePressesAnswered.isNotEmpty) _endLeaseWaits();
    _acceptLoadDesks(snapshot);
    outside?.follow(snapshot.outsideQueues);
    _acceptRoutinePauses(snapshot.routineTasks);
    _heardFromHelper(snapshot);
    if (_sectionsAsked.isNotEmpty) {
      // Answered: the helper says the same, or has written it and says what
      // it has now.
      final sections = snapshot.settings.sessionSections;
      _sectionsAsked.removeWhere(
        (id, asked) => asked.answered || sections[id] == asked.section,
      );
    }
    if (_ordersAsked.isNotEmpty) {
      // Answered: written, or the order already stands so. An order not yet
      // answered stays whole, and so does every one asked after it: each is
      // laid on the one before.
      final order = snapshot.settings.sectionOrder;
      final kept = _ordersAsked.indexWhere(
        (asked) =>
            !asked.answered &&
            !listEquals(withSectionOrder(order, asked.names), order),
      );
      if (kept < 0) {
        _ordersAsked.clear();
      } else {
        _ordersAsked.removeRange(0, kept);
      }
    }
    if (_pinsAsked.isNotEmpty) {
      // Answered: every row of the program and its line say the same, or the
      // helper has written it and says what it has now.
      _pinsAsked.removeWhere(
        (program, asked) =>
            asked.answered ||
            (snapshot.topConsumers.every(
                  (consumer) =>
                      consumer.programName != program ||
                      consumer.pinned == asked.pinned,
                ) &&
                (asked.pinned || !snapshot.pinnedNotRunning.contains(program))),
      );
    }
    if (_agentSectionsAsked.isNotEmpty) {
      // Answered: the helper says the same, or has written it and says what
      // it has now.
      final made = {
        for (final section in snapshot.settings.agentSections)
          section.id: section,
      };
      _agentSectionsAsked.removeWhere(
        (id, asked) =>
            asked.answered ||
            switch (asked.section) {
              null => !made.containsKey(id),
              final section => made[id] == section,
            },
      );
    }
    if (_foldsAsked.isNotEmpty) {
      // Answered: the helper says the same, or has written it and says what
      // it has now.
      final folded = snapshot.settings.compactFolded.toSet();
      _foldsAsked.removeWhere(
        (name, asked) =>
            asked.answered || folded.contains(name) == asked.folded,
      );
    }
    if (_devicePinsAsked.isNotEmpty) {
      // Answered, by the rule of the folds.
      final pinned = snapshot.settings.pinnedDevices.toSet();
      _devicePinsAsked.removeWhere(
        (device, asked) =>
            asked.answered || pinned.contains(device) == asked.pinned,
      );
    }
    if (_folderPinsAsked.isNotEmpty) {
      // Answered, by the rule of the folds.
      final pinned = snapshot.settings.pinnedFolders.toSet();
      _folderPinsAsked.removeWhere(
        (folder, asked) =>
            asked.answered || pinned.contains(folder) == asked.pinned,
      );
    }
    if (_trackingAsked.isNotEmpty) {
      // Answered: the helper says the same, or the row is gone.
      final muted = snapshot.settings.mutedSessions.toSet();
      final rows = {for (final row in snapshot.agentRows) row.id};
      _trackingAsked.removeWhere(
        (id, asked) => !rows.contains(id) || muted.contains(id) == asked.muted,
      );
    }
    if (_stoppedProcesses.isNotEmpty) {
      // Answered: the process is gone from the snapshot.
      final listed = {
        for (final consumer in snapshot.topConsumers) consumer.identity,
        for (final group in [...?snapshot.machineLoad?.groups])
          for (final process in group.processes) processIdentity(process),
      };
      _stoppedProcesses.removeWhere(
        (identity, _) => !listed.contains(identity),
      );
    }
    if (_stopped.isNotEmpty) {
      // Answered: the process is gone from the snapshot.
      final live = {
        for (final row in snapshot.agentRows)
          if (row.unloaded == null) row.id,
      };
      _stopped.removeWhere((id, _) => !live.contains(id));
    }
    if (_ownAsked.isNotEmpty) {
      // Answered: the helper says the same, or the row is gone.
      final marks = {for (final row in snapshot.agentRows) row.id: row.own};
      _ownAsked.removeWhere(
        (row, own) => !marks.containsKey(row) || marks[row] == own,
      );
    }
    if (_seenAsked.isNotEmpty) {
      // Answered: the row is no longer unseen, or it is gone.
      final unseen = {
        for (final row in snapshot.agentRows)
          if (row.attention == SessionAttention.unseen)
            _seenKey(row.id, _episodeSince(row)),
      };
      _seenAsked.retainWhere(unseen.contains);
    }
    if (_removedJobs.isNotEmpty) {
      final sent = {for (final row in snapshot.agentRows) row.jobId};
      _removedJobs.retainWhere(sent.contains);
    }
    if (_removedThreads.isNotEmpty) {
      final sent = {
        for (final row in snapshot.agentRows)
          if (row.vendor == AgentVendor.codex) row.threadId,
      };
      _removedThreads.retainWhere(sent.contains);
    }
    if (_movedJobs.isNotEmpty) {
      // Still waited for: a job some row of which names another login.
      final waited = {
        for (final row in snapshot.agentRows)
          if (row.jobId case final job?
              when _movedJobs.containsKey(job) &&
                  _movedJobs[job] != row.accountSlot)
            job,
      };
      _movedJobs.removeWhere((job, _) => !waited.contains(job));
    }
    // `AgentSession.id` is the id the helper sends the window as a caller's
    // `session.id`; the rows with no process of their own cannot be callers.
    // A full list may have left out a session that waits: nobody is taken
    // for gone on it.
    if (snapshot.agents.length < Snapshot.agentLimit) {
      final live = {for (final agent in snapshot.agents) agent.id};
      runs?.sessionsLeft(live);
      captures?.sessionsLeft(live);
    }
    // Here rather than where the window writes the setting: the settings page
    // writes it too, and the snapshot is where either is first heard of.
    unawaited(runs?.followPolicy(snapshot.settings.agentRunPolicy));
    captures?.followPolicy(snapshot.settings.agentCapturePolicy);
    _announceWaiting(snapshot);
    _announceRoutine(snapshot);
    _announceLimits(snapshot);
    _announceSettings(snapshot.settingsProblems);
    _liveSamples.add(snapshot.host);
    if (_liveSamples.length > _liveSampleCapacity) {
      _liveSamples.removeRange(0, _liveSamples.length - _liveSampleCapacity);
    }
    _keepGlanceWhole();
    _followFallback();
    _applyMenuWords();
    _notify();
  }

  /// Runs a command whose only news is whether it worked. `_attempt` reports a
  /// refusal by returning null, which a `Future<void>` cannot carry — and a
  /// caller with nothing to check ends up announcing work that never happened.
  Future<bool> _command(Future<void> Function() operation) async =>
      await _attempt<bool>(() async {
        await operation();
        return true;
      }) ??
      false;

  /// [asked] tells whose news this is. A command the owner started owns the
  /// banner: it clears on success and is written on refusal. A refresh that ran
  /// by itself — on a connection, on opening a page — may only speak into an
  /// empty banner and may only clear what another refresh put there.
  Future<T?> _attempt<T>(
    Future<T> Function() operation, {
    bool asked = true,
  }) async {
    _busyOperations += 1;
    _notify();
    try {
      final value = await operation();
      if (asked || !_errorHeAskedFor) {
        _operationError = null;
        _errorHeAskedFor = false;
        _errorLostHelper = false;
        _errorHelperBack = false;
      }
      return value;
    } catch (error) {
      _fail(error, asked: asked);
      return null;
    } finally {
      _busyOperations -= 1;
      _notify();
    }
  }

  /// What the helper answering again does to a sentence saying it went
  /// silent. «Helper не ответил, окно подключается к нему заново» stood on
  /// 2026-11-18 minutes after the reconnection was over: an answer to the
  /// owner's own press, which nothing but his next press or «Скрыть» takes
  /// away. Said for his press, it now says the helper is back and that what
  /// he pressed is still to be done, in the colour of success (his word of
  /// 2026-11-18: «делай А и цвет поменяй на успех»). Said for a refresh he
  /// never asked for, it goes: there is nothing for him to repeat.
  void _helperIsBack() {
    if (!_errorLostHelper) return;
    _errorLostHelper = false;
    if (_errorHeAskedFor) {
      _operationError = lookupAppLocalizations(resolvedLocale).noticeHelperBack;
      _errorHelperBack = true;
    } else {
      _operationError = null;
    }
  }

  void _fail(Object error, {bool asked = true}) {
    if (!asked && _errorHeAskedFor) return;
    _operationError = _describe(error);
    _errorHeAskedFor = asked;
    _errorLostHelper = error is HelperDisconnectedException;
    _errorHelperBack = false;
    _notify();
  }

  /// What the machine's state says at a glance: its light by the incidents
  /// open, without the hooks waiting for the owner, which are the
  /// agents' business rather than the machine's. A block chosen to wear the
  /// machine's colour wears it (`machineHue`).
  ///
  /// Unmeasured, too, while the helper is silent ([helperSilence]) and after
  /// a reconnection until its first snapshot: the incidents in hand are then
  /// those of a moment gone by, and a block green over them would call
  /// healthy a machine nobody is watching (the review of task 54 by codex,
  /// 2026-12-03).
  StatusAppearance get machineAppearance {
    if (helperSilence != null || !_heardOverThisConnection) {
      return StatusAppearance.disconnected;
    }
    return _incidentsAppearance;
  }

  /// The machine's light by the incidents in the snapshot in hand.
  ///
  /// A connected helper that has not published anything yet is not called
  /// healthy: nothing has been measured, and claiming health for an unmeasured
  /// machine is the one answer that cannot be corrected later.
  StatusAppearance get _incidentsAppearance {
    final snapshot = _snapshot;
    if (!isConnected || snapshot == null) return StatusAppearance.disconnected;
    if (!snapshot.settings.monitoringEnabled) {
      return StatusAppearance.disconnected;
    }
    if (snapshot.incidents.any((incident) => incident.severity.isCritical)) {
      return StatusAppearance.critical;
    }
    if (snapshot.incidents.isNotEmpty) return StatusAppearance.warning;
    return StatusAppearance.healthy;
  }

  /// What the robot of the status bar says the owner's agents are doing.
  ///
  /// His own work only, by the rule the banners keep: a session a program
  /// started or one he stopped watching is a light he can do nothing about.
  /// Nothing at all while the helper is not connected — with no helper to
  /// say, a robot at work would be a guess.
  StatusAgents get statusAgents {
    final own = _ownForStatus();
    for (final agents in const [
      StatusAgents.calling,
      StatusAgents.waiting,
      StatusAgents.working,
    ]) {
      if (own.any((session) => _showsStatus(session, agents))) return agents;
    }
    return StatusAgents.none;
  }

  /// The id of the session that has shown [statusAgents] the longest: the
  /// first of those the robot stands for to have come to that state. The
  /// status bar's robot opens it, «при нажатии на агента переходить
  /// в первую сессию, которая показала этот знак» (the owner, 2026-11-11).
  /// Null while the robot rests.
  String? get statusAgentsSession {
    final agents = statusAgents;
    if (agents == StatusAgents.none) return null;
    DateTime? since(AgentSession session) => switch (agents) {
      // A question codex asked mid-turn calls from its asking (task 403).
      // One waiting past the limit it set, from its limit (task 529).
      StatusAgents.calling || StatusAgents.waiting =>
        (session.isWaitOverdue ? session.waiting!.until : null) ??
            session.waitingSince ??
            session.jobHeldSince ??
            session.askedMidTurnSince ??
            session.stateSince,
      _ =>
        session.workingSince ?? session.backgroundSince ?? session.stateSince,
    };
    final showing = [
      for (final (at, session) in _ownForStatus().indexed)
        if (_showsStatus(session, agents)) (at, since(session), session),
    ];
    // The earliest first; one the helper gives no time for after every
    // timed one, in the helper's order among themselves.
    showing.sort((a, b) {
      final (aAt, aSince, _) = a;
      final (bAt, bSince, _) = b;
      if (aSince != null && bSince != null && aSince != bSince) {
        return aSince.compareTo(bSince);
      }
      if ((aSince == null) != (bSince == null)) return aSince == null ? 1 : -1;
      return aAt.compareTo(bAt);
    });
    return showing.firstOrNull?.$3.id;
  }

  /// The owner's own sessions the robot of the status bar speaks of: none
  /// while the helper is not connected — with no helper to say, a robot at
  /// work would be a guess.
  List<AgentSession> _ownForStatus() {
    final snapshot = _snapshot;
    if (snapshot == null ||
        _incidentsAppearance == StatusAppearance.disconnected) {
      return const [];
    }
    // What the owner asked of a row counts from the press, as on the row.
    final muted = settings.mutedSessions.toSet();
    return [
      for (final session in snapshot.agents)
        if (session.startedBy == AgentSessionOrigin.owner &&
            !muted.contains(session.id) &&
            !_stopped.containsKey(session.id))
          _asSeen(session),
    ];
  }

  /// Whether [session] is one the robot shows [agents] for.
  static bool _showsStatus(AgentSession session, StatusAgents agents) =>
      switch (agents) {
        // Calling exactly while a row calls (`isCalling` in the panel):
        // waiting for him or holding a job past the helper's patience, and
        // not yet seen. One rule for the row, the rings and the banner — the
        // owner met them apart on 2026-10-28, the rings on for a job its row
        // had stopped calling.
        StatusAgents.calling =>
          (session.isWaitingForOwner ||
                  session.state == AgentSessionState.backgroundJob ||
                  session.askedMidTurnSince != null ||
                  session.isWaitOverdue) &&
              session.attention == SessionAttention.unseen,
        StatusAgents.waiting => session.isWaitingForOwner,
        // The states the panel draws the robot at work for; a job holding a
        // session is work too, as the panel's robot in its window says. So
        // is a turn ended on the review the app runs (task 390), whatever
        // the agent's last word: its row wears the robot at work. And one
        // waiting for something of its own (task 529), or to go on by itself
        // (task 642).
        StatusAgents.working =>
          session.goesOnUnasked ||
              switch (session.state) {
                AgentSessionState.working ||
                AgentSessionState.runningSubagents ||
                AgentSessionState.activeInferred ||
                AgentSessionState.backgroundJob => true,
                _ => false,
              },
        StatusAgents.none => false,
      };

  /// The episodes of waiting the owner has been told about, as `id@since`.
  ///
  /// One banner per episode, however many snapshots repeat it. An episode
  /// leaves the set when it is no longer unseen — he saw it, walked into its
  /// window, answered the agent, or stopped watching the session — and its
  /// banner is taken back with it. A session that stops again is told about
  /// again: that is a new episode, and he asked to hear of each.
  final Set<String> _announcedEpisodes = {};

  /// The kind of API error each episode's banner said ended its turn. The
  /// file's `idle` may be read a cycle before the `StopFailure` that names
  /// it: the same episode, said again quietly with its kind (the codex
  /// review of task 130, 2026-12-06).
  final Map<String, String?> _episodeFailures = {};

  /// The question each asking episode's banner says: a new question under
  /// the same episode is said again quietly with its words (task 403).
  final Map<String, String?> _episodeQuestions = {};

  /// The banners a window before this one left in the notification centre,
  /// taken as said by this one: the centre keeps them across launches, and the
  /// sets of what was said live in one window. Without this a banner posted
  /// before a restart stayed until the owner cleared it by hand — the owner's
  /// question in TODO.md, 2026-11-13, «можем удалять системные уведомления об
  /// ожидании, когда я зашёл в сессию или когда ожидание ушло?», and the
  /// centre held one from 06:16 at 14:22 that day. A wait still on is then
  /// not said a second time, with its sound, on every launch.
  ///
  /// A centre that does not answer within two seconds costs only this.
  Future<void> _recallBanners() async {
    final ids = await _native
        .deliveredNotifications()
        .timeout(const Duration(seconds: 2))
        .catchError((Object _) => const <String>[]);
    for (final id in ids) {
      // A tracker's stop is `tracker:<project>#<N>@<wait>`; an episode is
      // `id@since`; the hooks' banners are named without one.
      if (id.startsWith(_stopPrefix)) {
        _announcedStops.add(id);
        continue;
      }
      if (id.startsWith(_settingsPrefix)) {
        _shownSettings.add(id);
        continue;
      }
      if (id.startsWith(_limitPrefix) || id.startsWith(_limitResetPrefix)) {
        _shownLimits.add(id);
        continue;
      }
      if (id.startsWith(_routinePrefix)) {
        _announcedRoutine.add(id);
        // Else a question the run asks no more stays in the centre: only
        // [_standingAsks] are taken back (task 112).
        if (id.contains(_askMark)) _standingAsks.add(id);
        continue;
      }
      // A review nobody is left to run is `review:<tab>@<run>@<since>`: no
      // session's episode, which the first look at the waits would take
      // back and [announceStuckReviews] say again with its sound (task 112).
      if (id.startsWith(_reviewPrefix)) {
        final run = id.lastIndexOf('@');
        final tab = run <= 0 ? -1 : id.lastIndexOf('@', run - 1);
        final task = tab < 0
            ? null
            : trackerTabOf(id.substring(_reviewPrefix.length, tab));
        if (task != null) {
          _stuckReviews.putIfAbsent(task.project, () => {}).add(id);
        }
        continue;
      }
      (id.contains('@') ? _announcedEpisodes : _announcedHooks).add(id);
    }
  }

  /// The stops at a stage's time said out loud (task 72), by
  /// `tracker:<project>#<N>@<wait>`: one banner per wait.
  final Set<String> _announcedStops = {};

  /// The stops whose banner this window took back: the owner answered the
  /// wait, and a task let go and taken again at it is no new one (the codex
  /// review of task 72, round 2). Kept while the task's list still shows
  /// the stop: a tracker deleted and made anew counts its waits again (the
  /// codex review of task 72, round 3).
  final Set<String> _answeredStops = {};

  static const _stopPrefix = 'tracker:';

  /// Says out loud each task of [lists] whose stage's time ran out (task
  /// 72), once per wait, and takes back the banner of one whose wait is
  /// over. Such a task's session works on and does not wait, so no banner
  /// of the sessions calls the owner; a stop for rounds or a session's own
  /// call ends its turn, and its session's banner says it. A press opens
  /// the task. A banner of a project [lists] does not name stays: the
  /// window does not know it now.
  void announceStageStops(Iterable<TrackerList> lists) {
    if (!speaksToHost || _disposed || !isConnected) return;
    final words = lookupAppLocalizations(resolvedLocale);
    final projects = <String>{};
    final stopped = <String, (TrackerList, TrackerItem)>{};
    final standing = <String>{};
    for (final list in lists) {
      projects.add(list.project);
      for (final item in list.items) {
        if (item.limits?.over != null && item.waitSince != null) {
          standing.add(
            '${trackerTabPath(list.project, item.ref)}@${item.waitSince}',
          );
        }
        if (!item.timeRanOut) continue;
        final id =
            '${trackerTabPath(list.project, item.ref)}@${item.waitSince}';
        stopped[id] = (list, item);
      }
    }
    _answeredStops.removeWhere((id) {
      if (standing.contains(id)) return false;
      final project = trackerTabOf(id.substring(0, id.lastIndexOf('@')))
          ?.project;
      return project != null && projects.contains(project);
    });
    for (final id in _announcedStops.toList()) {
      if (stopped.containsKey(id)) continue;
      // The wait goes after the last `@`: a project's path may hold one
      // (the codex review of task 72, finding 8).
      final project = trackerTabOf(id.substring(0, id.lastIndexOf('@')))
          ?.project;
      if (project != null && !projects.contains(project)) continue;
      _announcedStops.remove(id);
      _answeredStops.add(id);
      unawaited(_native.withdrawNotification(id).catchError((Object _) {}));
    }
    for (final MapEntry(key: id, value: (list, item)) in stopped.entries) {
      if (_answeredStops.contains(id)) continue;
      if (!_announcedStops.add(id)) continue;
      final limits = item.limits!;
      final stage = list.workflow
          ?.cycleOf(item)
          ?.where((mark) => mark.id == limits.stage)
          .firstOrNull;
      final limit = stage?.limit;
      unawaited(
        _native
            .postNotification(
              id: id,
              title: '#${item.number} ${item.title}',
              body: words.trackerLimitTimeLine(
                stage?.name ?? limits.stage,
                formatDuration(words, limits.worked),
                formatDuration(
                  words,
                  limit == null ? limits.worked : limit + limits.extraTime,
                ),
              ),
              item: trackerTabPath(list.project, item.ref),
            )
            .catchError((Object _) {
              // The next change of the list tries again.
              _announcedStops.remove(id);
            }),
      );
    }
  }

  /// The reviews of [project]'s tasks nobody is left to run said out loud
  /// (task 390), by `review:<tab>@<run>@<since>`: one banner while it does
  /// not begin again by itself, taken back once it begins, ends or is
  /// stopped. One that goes on by itself at a known time says nothing, nor
  /// does one that goes: «Баннер владельцу — когда сам повтор не наступит»
  /// (the design of task 390). A press opens the task's tab.
  void announceStuckReviews(String project, Iterable<TrackerItem> items) {
    if (!speaksToHost || _disposed) return;
    final words = lookupAppLocalizations(resolvedLocale);
    final told = _stuckReviews.putIfAbsent(project, () => {});
    final stuck = <String>{};
    for (final item in items) {
      final run = item.reviewRun;
      if (run == null || !run.stuck) continue;
      final tab = trackerTabPath(project, item.ref);
      final id =
          '$_reviewPrefix$tab@${run.id}@${run.since.millisecondsSinceEpoch}';
      stuck.add(id);
      if (!told.add(id)) continue;
      unawaited(
        _native
            .postNotification(
              id: id,
              title: '#${item.number} ${item.title}',
              body: words.trackerReviewNobodyBanner(
                trackerReviewOutsWords(words, run),
              ),
              item: tab,
            )
            .catchError((Object _) {
              // The next list tries again.
              told.remove(id);
            }),
      );
    }
    for (final id in told.difference(stuck).toList()) {
      told.remove(id);
      unawaited(_native.withdrawNotification(id).catchError((Object _) {}));
    }
  }

  /// The banners [announceStuckReviews] keeps up, by project.
  final Map<String, Set<String>> _stuckReviews = {};

  static const _reviewPrefix = 'review:';

  /// The periodic tasks said out loud (task 84): an end by
  /// `periodic:<tab>@<run>`, an overdue one by `periodic:<tab>@late <next>`,
  /// `<tab>` the task's tab ([trackerTabPath]). One banner each.
  final Set<String> _announcedRoutine = {};

  static const _routinePrefix = 'periodic:';

  /// Says out loud what [snapshot]'s periodic tasks have not said (task
  /// 84): per task one banner, its most important end not announced —
  /// found, then stopped, then failed, as the helper chose it — with how
  /// many others there are, and then marks them all announced
  /// ([routineAnnounced]); and a task overdue half an hour. A press opens
  /// the task's tab, its project in the window or not. An overdue banner is
  /// taken back once the task is overdue no more. A run that asks what to do
  /// now that the owner is back (task 152) is said with its answers for
  /// buttons, and taken back once it asks no more; asking again, the Mac off
  /// its battery or the pause let go, it is said no second time until the
  /// owner was away. «Nothing»
  /// and missed times say nothing. See «Окно» of
  /// `docs/records/2026-12-13-periodic-tasks-design.md`.
  void _announceRoutine(Snapshot snapshot) {
    if (!speaksToHost || _disposed || !isConnected) return;
    final words = lookupAppLocalizations(resolvedLocale);
    final now = _clock();
    final standing = <String>{};
    final going = <String>{};
    final away = snapshot.presence?.away ?? false;
    for (final task in snapshot.routineTasks) {
      final tab = trackerTabPath(task.project, TrackerRoutineKey(task.key));
      final title = '@${task.key} ${task.title}';
      void post(String id, String body, {void Function()? then}) => unawaited(
        _native
            .postNotification(id: id, title: title, body: body, item: tab)
            .then((_) => then?.call())
            .catchError((Object _) {
              // The next snapshot tries again.
              _announcedRoutine.remove(id);
            }),
      );
      if (task.unannounced case final end?) {
        final id = '$_routinePrefix$tab@${end.id}';
        if (_announcedRoutine.add(id)) {
          final others = task.unannouncedOthers;
          // A failure in the terminal on the screen is seen there. That end
          // alone is told of: another may wait behind it.
          if (end.outcome == RoutineOutcome.failed &&
              (routineRunSeen?.call(task.project, task.key, end.id) ?? false)) {
            unawaited(
              routineAnnounced(task.project, task.key, [end.id]).catchError((
                Object _,
              ) {
                // The next snapshot tries again.
                _announcedRoutine.remove(id);
              }),
            );
          } else {
            post(
              id,
              [
                routineOutcomeWords(words, end),
                if (others > 0) words.trackerRoutineAndOthers(others),
              ].join(' '),
              then: () => unawaited(
                routineAnnounced(task.project, task.key, [
                  end.id,
                ], through: task.unannouncedThrough).catchError((Object _) {}),
              ),
            );
          }
        }
      }
      if (task.run case final run?) {
        going.add('$_routinePrefix$tab$_askMark$run');
      }
      if (task.run case final run? when task.asks) {
        final id = '$_routinePrefix$tab$_askMark$run';
        standing.add(id);
        if (_announcedRoutine.add(id)) {
          _standingAsks.add(id);
          // Under the desk's queue its work began with its place.
          final holder = snapshot.loadDesk?.holders
              .where(
                (holder) =>
                    holder.routine?.run == run &&
                    holder.routine?.project == task.project,
              )
              .firstOrNull;
          final since = holder?.heldSince ?? holder?.since;
          unawaited(
            _native
                .postNotification(
                  id: id,
                  title: words.routineAsksTitle,
                  body: since == null
                      ? words.routineAsks(task.key, task.title)
                      : words.routineAsksSince(
                          task.key,
                          task.title,
                          formatDuration(words, now.difference(since)),
                        ),
                  item: tab,
                  buttons: [
                    for (final way in [AwayReturn.lower, AwayReturn.pause])
                      (id: way.wire, title: words.awayReturnName(way.wire)),
                  ],
                )
                .catchError((Object _) {
                  _announcedRoutine.remove(id);
                }),
          );
        }
      }
      final since = task.overdueSince(now, _inForce);
      if (since == null ||
          now.difference(since) < _inForce.time(WindowNumber.overdueAlert)) {
        continue;
      }
      final id = '$_routinePrefix$tab@late ${since.toIso8601String()}';
      standing.add(id);
      if (_announcedRoutine.add(id)) {
        post(
          id,
          words.trackerRoutineOverdueSince(
            formatTimeNear(words, since, now: now),
          ),
        );
      }
    }
    for (final id in _announcedRoutine.toList()) {
      final asks = id.contains(_askMark);
      if (!id.contains('@late ') && !asks) continue;
      if (standing.contains(id)) continue;
      if (!asks || away || !going.contains(id)) _announcedRoutine.remove(id);
      if (asks && !_standingAsks.remove(id)) continue;
      unawaited(_native.withdrawNotification(id).catchError((Object _) {}));
    }
  }

  /// The banners about limits this window has shown or found in the centre
  /// (task 446).
  final Set<String> _shownLimits = {};

  /// The calls being shown, by the helper's id: the next snapshot comes
  /// before the helper has heard that the banner is up.
  final Set<String> _limitsInHand = {};

  static const _limitPrefix = 'limit:';
  static const _limitResetPrefix = 'limit-reset:';

  /// Shows what [snapshot] has to tell about the limits of Claude and codex
  /// (task 446), and says to the helper that it was shown: the helper keeps
  /// that, so neither a restart of the window nor one of the helper calls a
  /// second time. A warning is taken back once its limit has reset or it
  /// stands no more; a reset stays for the owner to put away.
  void _announceLimits(Snapshot snapshot) {
    if (!speaksToHost || _disposed || !isConnected) return;
    final standing = {
      for (final call in snapshot.limitCalls) _limitBanner(call),
    };
    for (final id in _shownLimits.toList()) {
      if (!id.startsWith(_limitPrefix) || standing.contains(id)) continue;
      _shownLimits.remove(id);
      unawaited(_native.withdrawNotification(id).catchError((Object _) {}));
    }
    for (final call in snapshot.limitCalls) {
      if (call.announced || !_limitsInHand.add(call.id)) continue;
      unawaited(
        _showLimitCall(call).whenComplete(() => _limitsInHand.remove(call.id)),
      );
    }
  }

  static String _limitBanner(LimitCall call) =>
      '${call.kind == LimitCallKind.reset ? _limitResetPrefix : _limitPrefix}'
      '${call.id}';

  /// A banner or an answer that did not go through is tried again with the
  /// next snapshot, which has the call still.
  Future<void> _showLimitCall(LimitCall call) async {
    final id = _limitBanner(call);
    try {
      final show = call.quiet
          ? (await _native.deliveredNotifications().timeout(
              const Duration(seconds: 2),
            )).contains(id)
          : !_shownLimits.contains(id);
      if (show) {
        final words = lookupAppLocalizations(resolvedLocale);
        await _native.postNotification(
          id: id,
          title: limitCallTitle(words, call),
          body: limitCallBody(words, call, now: _clock()),
          // What a reset was about has left the incidents.
          section: call.kind == LimitCallKind.reset
              ? null
              : DashboardSection.alerts.name,
          quiet: call.quiet,
        );
      }
      _shownLimits.add(id);
      await _client.request<Map<String, Object?>>(
        type: 'limit_calls_announced',
        payload: {
          'ids': [call.id],
        },
      );
    } on Object catch (_) {}
  }

  /// The banners about the settings file, as [_shownLimits], and the mistakes
  /// being told (task 558).
  final Set<String> _shownSettings = {};
  final Set<String> _settingsInHand = {};

  static const _settingsPrefix = 'settings:';

  /// Tells the owner once what is wrong in their settings file, and takes the
  /// banner back when it is put right or something else is wrong.
  void _announceSettings(SettingsProblems? problems) {
    if (!speaksToHost || _disposed || !isConnected) return;
    final standing = problems == null ? null : '$_settingsPrefix${problems.id}';
    for (final id in _shownSettings.toList()) {
      if (id == standing) continue;
      _shownSettings.remove(id);
      unawaited(_native.withdrawNotification(id).catchError((Object _) {}));
    }
    if (problems == null || problems.announced) return;
    if (!_settingsInHand.add(problems.id)) return;
    unawaited(
      _showSettingsProblems(problems)
          .whenComplete(() => _settingsInHand.remove(problems.id)),
    );
  }

  /// What did not go through is tried again with the next snapshot.
  Future<void> _showSettingsProblems(SettingsProblems problems) async {
    final id = '$_settingsPrefix${problems.id}';
    try {
      if (!_shownSettings.contains(id)) {
        final words = lookupAppLocalizations(resolvedLocale);
        await _native.postNotification(
          id: id,
          title: problems.title(words),
          body: problems.body(words),
        );
      }
      _shownSettings.add(id);
      await _client.request<Map<String, Object?>>(
        type: 'settings_problems_announced',
        payload: {'id': problems.id},
      );
    } on Object catch (_) {}
  }

  /// Between the task's tab and the run's id in the banner of a run that
  /// asks.
  static const _askMark = '@back ';

  /// The banners of runs that ask still to be taken back: [_announcedRoutine]
  /// keeps one till the owner leaves, so that a return asks once.
  final Set<String> _standingAsks = {};

  /// The owner's press on [button] of the banner [id]: an answer to a run that
  /// asks what to do now that they are back (task 152). One that did not reach
  /// the helper is asked again with the next snapshot, if the run asks still;
  /// the centre took the banner away with the press.
  Future<void> pressBannerButton(String id, String button) async {
    final mark = id.lastIndexOf(_askMark);
    if (!id.startsWith(_routinePrefix) || mark < 0) return;
    final tab = trackerTabOf(id.substring(_routinePrefix.length, mark));
    final answer = AwayReturn.fromWire(button);
    if (tab == null || answer == null) return;
    try {
      await _client.request<Map<String, Object?>>(
        type: 'routine_return_answer',
        payload: {
          'project': tab.project,
          ...trackerRefPayload(tab.ref),
          'run': id.substring(mark + _askMark.length),
          'answer': answer.wire,
        },
      );
    } on Object catch (_) {
      _announcedRoutine.remove(id);
    }
  }

  /// The hooks already said out loud, so a second answer does not say them
  /// twice. Keyed by vendor: one banner each, because one is one thing to fix.
  final Set<String> _announcedHooks = {};

  /// The configuration stamp the standing hook answer was taken at, so a
  /// snapshot that says nothing moved costs nothing.
  String? _hookStampWhenAsked;

  /// The episodes of a job holding a session that the helper says have held
  /// long enough to call him out loud, and that he has not seen.
  ///
  /// The row calls first, after ten minutes away; the banner follows at half
  /// an hour if the row is still calling. Once he has seen it — pressed, or
  /// walked into its terminal — neither calls again: the owner's word of
  /// 2026-10-28, «пусть больше не зовёт через 10 минут», which takes back the
  /// banner of 2026-09-13 that came «even when the window with the session is
  /// open».
  Map<String, AgentSession> _callingJobs(Snapshot snapshot) {
    final muted = settings.mutedSessions.toSet();
    final calling = <String, AgentSession>{};
    for (final session in snapshot.agents) {
      final since = session.jobHeldSince;
      if (since == null || !session.jobAsksOutLoud) continue;
      if (session.attention != SessionAttention.unseen) continue;
      if (_seenPressed(session)) continue;
      if (muted.contains(session.id)) continue;
      if (session.startedBy != AgentSessionOrigin.owner) continue;
      calling['${session.id}@${since.toIso8601String()}'] = session;
    }
    return calling;
  }

  Map<String, AgentSession> _unseenWaiting(Snapshot snapshot) {
    final muted = settings.mutedSessions.toSet();
    final unseen = <String, AgentSession>{};
    for (final session in snapshot.agents) {
      final since = session.waitingSince;
      if (since == null || !session.isWaitingForOwner) continue;
      if (session.attention != SessionAttention.unseen) continue;
      if (_seenPressed(session)) continue;
      if (muted.contains(session.id)) continue;
      if (session.startedBy != AgentSessionOrigin.owner) continue;
      unseen['${session.id}@${since.toIso8601String()}'] = session;
    }
    return unseen;
  }

  /// The questions an agent asked the owner while its work goes on that he
  /// has not seen — codex mid-turn (task 403), Claude Code at its turn's end
  /// with work out (task 434): a banner each, as for a wait, under the
  /// episode's beginning. A second question while the first still calls is
  /// the same episode, and its words take the banner's place quietly.
  Map<String, AgentSession> _askingMidTurn(Snapshot snapshot) {
    final muted = settings.mutedSessions.toSet();
    final asking = <String, AgentSession>{};
    for (final session in snapshot.agents) {
      final since = session.askedMidTurnSince;
      if (since == null || session.isWaitingForOwner) continue;
      if (session.attention != SessionAttention.unseen) continue;
      if (_seenPressed(session)) continue;
      if (muted.contains(session.id)) continue;
      if (session.startedBy != AgentSessionOrigin.owner) continue;
      asking['${session.id}@${since.toIso8601String()}'] = session;
    }
    return asking;
  }

  /// The sessions waiting for something of their own past the limit they set
  /// (task 529) that he has not seen, under the wait's beginning.
  Map<String, AgentSession> _overdueWaits(Snapshot snapshot) {
    final muted = settings.mutedSessions.toSet();
    return {
      for (final session in snapshot.agents)
        if (session.isWaitOverdue &&
            session.attention == SessionAttention.unseen &&
            !_seenPressed(session) &&
            !muted.contains(session.id) &&
            session.startedBy == AgentSessionOrigin.owner)
          '${session.id}@${session.waiting!.since.toIso8601String()}': session,
    };
  }

  /// The sessions the result of their review does not reach (task 632), a job
  /// going on under them or not: one banner, which says why, in the place of
  /// any other of theirs. Whatever the owner saw of the session before is no
  /// answer to it: the draft that stands in the way is a visit of theirs.
  Map<String, AgentSession> _unheardReviews(Snapshot snapshot) {
    final muted = settings.mutedSessions.toSet();
    return {
      for (final session in snapshot.agents)
        if (session.reviewUnheard &&
            !muted.contains(session.id) &&
            session.startedBy == AgentSessionOrigin.owner)
          '${session.id}@unheard': session,
    };
  }

  /// The episodes of waits carried through a turn the owner did not start:
  /// the turn may end in the same wait, so its banner stays and is not said
  /// again (task 529). Not one the owner no longer watches.
  Set<String> _carriedWaits(Snapshot snapshot) {
    final muted = settings.mutedSessions.toSet();
    return {
      for (final session in snapshot.agents)
        if (session.waiting case SessionWaiting(carried: true, :final since)
            when !muted.contains(session.id))
          '${session.id}@${since.toIso8601String()}',
    };
  }

  /// The banners as the owner's presses leave them: «Видел» and «Не
  /// отслеживать» take a banner back at the press, and a refusal calls again.
  void _announceWaitingNow() {
    if (_snapshot case final snapshot?) _announceWaiting(snapshot);
  }

  /// Seen and silenced are read as the owner left them ([_seenAsked],
  /// [settings]) rather than as the snapshot has them, so a snapshot the
  /// helper made before his press does not call again.
  void _announceWaiting(Snapshot snapshot) {
    // The helper confirms waiting before publishing it. Only one engine owns
    // banners; no second delay belongs in this presentation layer.
    if (!speaksToHost || _disposed || !isConnected) return;
    // Five kinds of episode, one queue of banners: a session is waiting,
    // held, asking mid-turn, past its limit or deaf to its review, one at a
    // time, so their keys cannot collide.
    final unseen = {
      ...{
        ..._unseenWaiting(snapshot),
        ..._callingJobs(snapshot),
        ..._askingMidTurn(snapshot),
        ..._overdueWaits(snapshot),
      }..removeWhere((_, session) => session.reviewUnheard),
      ..._unheardReviews(snapshot),
    };
    final standing = {...unseen.keys, ..._carriedWaits(snapshot)};
    for (final episode in _announcedEpisodes.difference(standing)) {
      unawaited(
        _native.withdrawNotification(episode).catchError((Object _) {}),
      );
    }
    _announcedEpisodes.retainAll(standing);
    _episodeFailures.removeWhere((episode, _) => !standing.contains(episode));
    _episodeQuestions.removeWhere((episode, _) => !standing.contains(episode));
    final words = lookupAppLocalizations(resolvedLocale);
    for (final entry in unseen.entries) {
      final episode = entry.key;
      final session = entry.value;
      final failure = session.isWaitingForOwner ? session.turnFailure : null;
      // A question's banner says the last question asked: a new one under
      // the same episode changes its words. A session's own word of what it
      // waits for is one too (task 529), with work out or none.
      final asked = session.isWaitingForOwner
          ? session.waiting?.what
          : session.jobHeldSince != null
          ? null
          : session.askedMidTurnText;
      final told = !_announcedEpisodes.add(episode);
      if (told &&
          (failure == null || _episodeFailures[episode] == failure) &&
          (asked == null || _episodeQuestions[episode] == asked)) {
        continue;
      }
      _episodeFailures[episode] = failure;
      _episodeQuestions[episode] = asked;
      final toConsole = opensInOwnConsole(session, _consoleTerminals);
      final toTerminal = resumesInOwnTerminal(session, _windowTerminals);
      // Its own words for a job: the panel does not know that the agent is
      // waiting for him, only how long the job has been holding the session.
      final body = switch (session.jobHeldSince) {
        _ when session.reviewUnheard => words.trackerReviewUnheardBanner,
        final since? when !session.isWaitingForOwner => words.agentJobHoldsFor(
          formatDuration(words, snapshot.capturedAt.difference(since)),
        ),
        // The agent asked while its work goes on: the question is the
        // banner's words, the owner's pick (task 403) — codex mid-turn, or
        // Claude Code at its turn's end with work out (task 434). A question
        // with no words says what a wait says.
        _
            when session.askedMidTurnSince != null &&
                !session.isWaitingForOwner =>
          asked == null || asked.trim().isEmpty
              ? words.agentWaitsForYou
              : words.agentAsksMidTurn(asked),
        _ when session.isWaitOverdue => words.agentWaitsLonger(
          session.waiting!.what ?? words.agentStateWaitsOwn,
        ),
        // A turn an API error ended says what ended it: the owner's move
        // after a limit is not the one after a question. So does one Claude
        // Code or another session cut (task 189).
        _ => switch (session.turnFailure) {
          final failure? => turnEndBanner(words, failure),
          null when asked != null => words.agentAsksMidTurn(asked),
          null => words.agentWaitsForYou,
        },
      };
      unawaited(
        _native
            .postNotification(
              id: episode,
              title: session.name ?? session.cwdBasename,
              body: body,
              // A job of Saqlume's another terminal watches opens in the
              // app's console, as a press on its row does: Saqlume's terminal
              // shows Saqlume's sessions only, by the owner's words of
              // 2026-10-20.
              tty: toConsole || toTerminal ? null : session.reachableTty,
              // A press on the banner goes where a press on the row goes: the
              // job opens in the app's console when no terminal shows it. A
              // banner is only ever for the owner's own work, so that is the
              // row's own test, `hasNoConsole`. Without the job the press
              // opened the dashboard — their word of 2026-10-16, «нажатие
              // уведомления открыло окно, а не консоль».
              job: session.reachableTty == null || toConsole
                  ? session.jobId
                  : null,
              // A codex thread no window shows has neither: the window does
              // with its row what a press on it does, `codex resume`. So
              // does an own one another program's terminal shows, which a
              // press continues in a terminal of the window.
              session: session.isThreadRow || toTerminal ? session.id : null,
              quiet: told,
            )
            .catchError((Object _) {
              // A later snapshot can retry if the host refused the banner.
              if (!told) _announcedEpisodes.remove(episode);
              _episodeFailures.remove(episode);
              _episodeQuestions.remove(episode);
            }),
      );
    }
  }

  /// What the answer about hooks asks of the owner, said once out loud.
  ///
  /// A hook the agent has not been shown stands in the configuration, counts
  /// as enabled, and never runs, and the row that says so is on a page the
  /// owner has no reason to open — least of all on the day he installs, which
  /// is the day it is true. There is no terminal to send him to: the screen
  /// that lifts this is the agent's own. A click opens where a press on the
  /// panel's row does, the hooks card of the settings — the owner's word in
  /// TODO.md, 2026-11-13: the banner about repair «не открыло настройки с
  /// хуками».
  ///
  /// Hooks that need a press are said the same way, by the owner's word of
  /// 2026-10-01, and once for all of them: one press repairs the bridge for
  /// every agent, so one banner names them all.
  void _announceHooks() {
    if (!speaksToHost || _disposed || !isConnected) return;
    final words = lookupAppLocalizations(resolvedLocale);
    final awaitingRepair = hooksAwaitingRepair;
    final said = <String, ({String title, String body})>{
      for (final vendor in unshownHooks)
        'hook-not-shown:${vendor.name}': (
          title: vendorLabel(words, vendor),
          body: words.hookNotShownBanner,
        ),
      if (awaitingRepair.isNotEmpty)
        'hooks-need-repair': (
          title: [
            for (final vendor in {
              for (final hook in awaitingRepair) hook.vendor,
            })
              vendorLabel(words, vendor),
          ].join(', '),
          body: words.hooksNeedRepairBanner,
        ),
      // Once for a folder, whichever window and helper: the helper keeps
      // that it was told. The banner stays in the centre till it is settled.
      for (final folder in hookFoldersOffered)
        if (!folder.told || _announcedHooks.contains(_folderBanner(folder)))
          _folderBanner(folder): (
            title: vendorLabel(words, folder.vendor),
            body: words.hookFolderBanner(_homeShort(folder.folder!)),
          ),
    };
    // A banner about Codex's hook a window before a restart left in the
    // centre stands as it is until the look for Codex has answered: taken
    // back now, it would be said again, with its sound, the moment the look
    // found Codex.
    const codexBanner = 'hook-not-shown:codex';
    if (_codexThere == null &&
        _codexAwaitsShowing &&
        _announcedHooks.contains(codexBanner)) {
      said[codexBanner] = (
        title: vendorLabel(words, AgentVendor.codex),
        body: words.hookNotShownBanner,
      );
    }
    for (final announced in _announcedHooks.difference(said.keys.toSet())) {
      unawaited(
        _native.withdrawNotification(announced).catchError((Object _) {}),
      );
    }
    _announcedHooks.retainAll(said.keys);
    for (final entry in said.entries) {
      if (!_announcedHooks.add(entry.key)) continue;
      unawaited(
        _native
            .postNotification(
              id: entry.key,
              title: entry.value.title,
              body: entry.value.body,
              section: DashboardSection.settings.name,
              anchor: DashboardAnchor.hooks.name,
            )
            .then((_) => _toldHookFolder(entry.key))
            .catchError((Object _) {
              // The next answer can say it again if the host refused it.
              _announcedHooks.remove(entry.key);
            }),
      );
    }
  }

  static String _folderBanner(HookState folder) =>
      'hook-folder:${folder.vendor.name}:${folder.folder}';

  /// Has the helper keep that the banner [id] was shown, if it was about a
  /// folder. A refusal says nothing: the banner may come once more.
  Future<void> _toldHookFolder(String id) async {
    final folder = _hookFolders
        .where((folder) => _folderBanner(folder) == id)
        .firstOrNull;
    if (folder == null) return;
    try {
      await _settleHookFolder(folder.place, as: 'told');
    } catch (_) {}
  }

  static String _homeShort(String path) =>
      formatHomePath(path, home: Platform.environment['HOME'] ?? '');

  /// Linux names the file manager where the Mac names the Finder.
  static bool get _onLinux => PlacesSystem.current == PlacesSystem.linux;

  /// Says the menu bar's words in the language the window speaks, once at
  /// start and again on a change of language.
  void _applyMenuWords() {
    if (!speaksToHost) return;
    final locale = resolvedLocale;
    if (locale == _menuWordsLocale) return;
    // Written down as asked, so that a refusal of an older ask does not wipe
    // out a newer one.
    final ask = ++_menuWordsAsks;
    _menuWordsLocale = locale;
    final words = lookupAppLocalizations(locale);
    unawaited(
      _native
          .setMenuWords(
            quit: words.menuQuit,
            view: ViewMenuLabels(
              overview: words.sectionOverview,
              alerts: words.sectionAlerts,
              health: words.tabHealth,
              preferences: words.menuSettings,
              file: words.menuFile,
              newSession: words.menuNewSession,
              newSessionInFolder: words.menuNewSessionInFolder,
              terminal: words.viewTerminal,
              history: words.viewHistory,
              newTerminal: words.menuNewTerminal,
              animation: words.viewAnimation,
              signs: words.viewSigns,
              robots: words.viewRobots,
              cups: words.viewCups,
              openInEditor: words.menuOpenInEditor,
              revealInFinder: _onLinux
                  ? words.menuRevealInFileManager
                  : words.menuRevealInFinder,
              explorer: words.tabExplorer,
              source: words.tabSourceControl,
              tracker: words.tabTracker,
              routines: words.tabRoutines,
              queues: words.tabQueues,
              changesTab: words.tabChanges,
              panels: words.viewPanels,
              tools: words.menuTools,
              agentVersions: words.menuAgentVersions,
              removeTracker: words.trackerRemove,
              saveLog: words.menuSaveLog,
              revealLog: _onLinux
                  ? words.menuRevealLogInFileManager
                  : words.menuRevealLog,
              logNotSaved: words.menuLogNotSaved,
            ),
            menuBar: MenuBarWords(
              about: words.menuBarAbout,
              services: words.menuBarServices,
              hide: words.menuBarHide,
              hideOthers: words.menuBarHideOthers,
              showAll: words.menuBarShowAll,
              edit: words.menuBarEdit,
              undo: words.menuBarUndo,
              redo: words.menuBarRedo,
              cut: words.menuBarCut,
              copy: words.menuBarCopy,
              paste: words.menuBarPaste,
              selectAll: words.menuBarSelectAll,
              findMenu: words.menuBarFindMenu,
              find: words.menuBarFind,
              findNext: words.menuBarFindNext,
              findPrevious: words.menuBarFindPrevious,
              view: words.menuBarView,
              window: words.menuBarWindow,
              close: words.menuBarClose,
              minimize: words.menuBarMinimize,
              zoom: words.menuBarZoom,
              bringAllToFront: words.menuBarBringAllToFront,
              help: words.menuBarHelp,
            ),
          )
          .catchError((Object _) {
            // A refusal must not take the window down with it. Not said is
            // not written down: the channel is served a moment after the
            // window opens — the host retries for exactly that reason — and a
            // first attempt that fell into that gap used to count as done,
            // leaving the menus in English with nothing left to correct them.
            if (ask != _menuWordsAsks) return;
            _menuWordsLocale = null;
          }),
    );
  }

  /// The language the menus were last told their words in.
  Locale? _menuWordsLocale;

  /// How many times the menu bar has been asked, so that a refusal of an
  /// older ask does not wipe out a newer one.
  int _menuWordsAsks = 0;

  /// Which language the interface speaks right now.
  ///
  /// `system` is resolved here rather than asked of the helper: the panel is the
  /// thing standing in front of the owner, and the helper resolves its own for
  /// Telegram. Both read the same preference from the same system, so a route
  /// asking one to tell the other would only add a way for them to disagree.
  Locale get resolvedLocale => switch (settings.language) {
    AppLanguage.en => const Locale('en'),
    AppLanguage.ru => const Locale('ru'),
    AppLanguage.system => _systemLocale(),
  };

  /// Matched on the language subtag alone: `ru-RU`, `ru-KZ` and `ru` are one
  /// language here, and a region we have no words for is not a reason to answer
  /// in English.
  static Locale _systemLocale() {
    // The binding's dispatcher rather than the global one: a widget test drives
    // the binding, and reading past it would make the case say nothing about
    // what the running application does.
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    // The primary preference first, then the rest of the list: an owner whose
    // first language we have no words for and whose second we do should be read
    // in his second, not in the English we fall back to when nothing matches.
    for (final locale in [dispatcher.locale, ...dispatcher.locales]) {
      if (locale.languageCode == 'ru') return const Locale('ru');
      if (locale.languageCode == 'en') return const Locale('en');
    }
    return const Locale('en');
  }

  /// What a failure says to the owner.
  ///
  /// The helper answers with a code beside its sentence, and the code is what
  /// this side can say in the owner's language. A code this build has never
  /// heard of falls back to the helper's own prose — English, and not ideal,
  /// but the alternative is a failure the owner cannot read at all.
  ///
  /// Every code the helper can send has a word here now. It did not, and the
  /// owner met that the first time anything went wrong in a language other than
  /// English: he registered the helper and read an English sentence about it.
  /// The list is closed on the helper's side, so it can be walked; what cannot
  /// be walked is a build newer than this one, and that is what the fallback is
  /// for.
  String _describe(Object error) {
    final words = lookupAppLocalizations(resolvedLocale);
    return switch (error) {
      HelperProtocolException(:final code, :final message) => switch (code) {
        'release_feed_url_invalid' => words.failureReleaseFeedUrlInvalid,
        'release_version_invalid' => words.failureReleaseVersionInvalid,
        // The router sends this both for a failure that names itself and for
        // anything it could not name at all, so one sentence covers both.
        'request_failed' => words.failureRequestFailed,
        'incompatible_protocol' => words.failureIncompatibleProtocol,
        // Almost always a helper older than the app rather than a broken
        // request, so the sentence says what to do about that.
        'invalid_request' => words.failureInvalidRequest,
        'runtime_unavailable' => words.failureRuntimeUnavailable,
        'setting_ask_gone' => words.failureSettingAskGone,
        'snapshot_unavailable' => words.failureSnapshotUnavailable,
        'snapshot_too_large' => words.failureSnapshotTooLarge,
        // The words adb said cannot travel over the wire — a route failure's
        // sentence has to be a literal no payload can reach — so each code is
        // said here instead, and adb's own sentence stays in the system log.
        'adb_no_server' => words.failureAdbNoServer,
        'adb_not_on_usb' => words.failureAdbNotOnUsb,
        'adb_device_gone' => words.failureAdbDeviceGone,
        'adb_tcpip_rejected' => words.failureAdbTcpipRejected,
        'adb_address_unknown' => words.failureAdbAddressUnknown,
        'adb_phone_unreachable' => words.failureAdbPhoneUnreachable,
        'adb_another_network' =>
          keysAreLinux
              ? words.failureAdbAnotherNetworkLinux
              : words.failureAdbAnotherNetwork,
        'adb_wifi_silent' => words.failureAdbWifiSilent,
        'adb_port_closed' => words.failureAdbPortClosed,
        'adb_refused' => words.failureAdbRefused,
        'adb_policy_blocked' =>
          keysAreLinux
              ? words.failureAdbPolicyBlockedLinux
              : words.failureAdbPolicyBlocked,
        'adb_timed_out' => words.failureAdbTimedOut,
        'adb_malformed_answer' => words.failureAdbMalformedAnswer,
        'adb_binary_not_found' => words.failureAdbBinaryNotFound,
        'adb_launch_failed' => words.failureAdbLaunchFailed,
        // Xcode's words go to the system log for the same reason.
        'xcode_unavailable' => words.failureXcodeUnavailable,
        'xcode_timed_out' => words.failureXcodeTimedOut,
        'xcode_refused' => words.failureXcodeRefused,
        'xcode_pair_timed_out' => words.failureXcodePairTimedOut,
        'xcode_pair_refused' => words.failureXcodePairRefused,
        // A move or a section the panel drew from a snapshot the helper has
        // since moved past: said here, because what to tell the owner depends
        // on which of them it was.
        'agent_section_unknown' => words.failureAgentSectionUnknown,
        'agent_section_in_another_folder' =>
          words.failureAgentSectionInAnotherFolder,
        'agent_session_unknown' => words.failureAgentSessionUnknown,
        'agent_sections_full' => words.failureAgentSectionsFull,
        'settings_too_large' => words.failureSettingsTooLarge,
        'setting_not_written' => words.failureSettingNotWritten,
        'setting_file_busy' => words.failureSettingFileBusy,
        // Linux: KWallet locked or missing; the token's routes say so rather
        // than the generic failure (task 109).
        'secret_store_locked' => words.failureSecretStoreLocked,
        'secret_store_unavailable' => words.failureSecretStoreUnavailable,
        _ => message,
      },
      // The socket went before the answer came. Said in the owner's language:
      // its English sentence is for the log, and on 2026-09-24 it stood under
      // a phone in a Russian panel. By why: a helper the owner took off is not
      // back in a few seconds (task 429).
      HelperDisconnectedException(:final why) => helperAbsenceSaid(words, why),
      // Linux: the helper's program did not finish a command. Its sentence is
      // English for the log; `install` under «Зарегистрировать helper» or the
      // removal gets what to do (task 429).
      HelperCommandFailed(command: 'install', :final reason) =>
        words.failureHelperInstallFailed(reason ?? '—'),
      // Stopped halfway, the service already off: the next removal would not
      // find the installation, so the owner is told where it stayed (task
      // 431).
      HelperCommandFailed(command: 'uninstall', :final reason, :final path?) =>
        words.failureHelperUninstallFailedAt(
          reason ?? '—',
          homeAsTilde(path, NativeControl.linux?.environment['HOME'] ?? ''),
        ),
      LocalDataNotTrashed(:final paths) => words.failureTrashFailedAt(
        paths
            .map(
              (path) => homeAsTilde(
                path,
                NativeControl.linux?.environment['HOME'] ?? '',
              ),
            )
            .join(', '),
      ),
      HelperCommandFailed(:final command, :final reason) =>
        words.failureHelperCommandFailed(command, reason ?? '—'),
      // The host says what it could not do in the language it was written in;
      // the words belong here, because the panel is what knows the owner's.
      // Its own sentence is kept as the last resort for a code from a build
      // this one has never met.
      PlatformException(:final message, :final code) => switch (code) {
        'registration_failed' => words.failureRegistrationFailed,
        'unregistration_failed' => words.failureUnregistrationFailed,
        'helper_still_running' => words.failureHelperStillRunning,
        'trash_failed' => words.failureTrashFailed,
        'bad_arguments' => words.failureNativeBadArguments,
        _ => message ?? code,
      },
      // Not a code from anywhere: this side raises it when the registration was
      // written and the program still did not come up. Its own sentence stays
      // in English for the log; what the owner is shown is his.
      HelperDidNotStart() => words.failureHelperDidNotStart,
      _ClaudeMcpFailed(:final outcome, :final adding) => switch (outcome) {
        McpRefused(:final said) when adding => words.failureClaudeMcpAddRefused(
          said,
        ),
        McpRefused(:final said) => words.failureClaudeMcpRemoveRefused(said),
        McpNoClaude() => words.failureClaudeMcpNoClaude,
        McpNotStarted() => words.failureClaudeMcpNotStarted,
        McpNoAnswer() || McpDone() => words.failureClaudeMcpNoAnswer,
      },
      _ => '$error',
    };
  }

  static String _timestamp(DateTime value) => value.toUtc().toIso8601String();

  /// A day of samples two seconds apart, the closest the owner may ask of the
  /// helper, is 43 200; this holds over a day of them and still cannot grow without bound while the window stays open.
  static const _liveSampleCapacity = 50000;
}

/// A `claude mcp` that did not do what the press asked.
final class _ClaudeMcpFailed implements Exception {
  const _ClaudeMcpFailed(this.outcome, {required this.adding});

  final McpOutcome outcome;
  final bool adding;

  @override
  String toString() => 'claude mcp ${adding ? 'add-json' : 'remove'}: $outcome';
}

/// A setting asked of the helper ([AppController.changeSetting]).
final class _SettingAsked {
  _SettingAsked({required this.laid, required this.after, this.dropsNumbersOf});

  /// The settings with what was asked laid on them.
  final Settings Function(Settings settings) laid;

  /// The ask of the same setting before this one.
  final _SettingAsked? after;

  /// The rule whose numbers of the owner's own it takes back.
  final String? dropsNumbersOf;

  /// Whether the helper has answered it, be it with a refusal.
  bool answered = false;
}
