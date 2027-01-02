import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app/app_controller.dart';
import '../app/dashboard_section.dart';
import '../console/console_conductor.dart';
import '../console/console_launch.dart';
import '../console/console_link.dart';
import '../console/console_session.dart' show ConsoleSession;
import '../console/conversation_prompt.dart' show wayBackToPrompt;
import '../console/held_sends.dart' show heldSends, pressTurn;
import '../console/job_login.dart';
import '../console/job_removal.dart';
import '../console/shell_terminal.dart';
import '../core/model/agent_session.dart' show AgentSession;
import '../core/native/native_control.dart';
import '../launch/launch_login.dart';
import '../launch/new_session_rules.dart';
import '../tracker/tracker_holding.dart';
import '../window/centre.dart' show codexRowOn;
import '../window/code_editors.dart';
import '../window/session_decisions.dart' show SessionDecision;

/// What a side of the window asks of whatever holds it.
///
/// Until the window there were two engines, and the panel asked the host to
/// tell the other one which section to open. One window has one engine: the
/// section is the controller's to open, the consoles are the conductor's, and
/// only what lies outside Flutter — a terminal's window — still goes to the
/// host. An interface rather than the class itself so a case can watch the
/// presses.
abstract interface class PanelHost {
  /// Opens a page in the centre, at this place in it when the block has one:
  /// the owner pressed what they were looking at, and the top of a long page
  /// is not it. [folder] and [session] say what «New tag…» on a session's
  /// row was pressed for, [incident] the incident a row of the Incidents
  /// block was.
  void openSection(
    DashboardSection section, {
    DashboardAnchor? anchor,
    String? folder,
    String? session,
    String? incident,
  });

  /// Brings the terminal window showing this tty forward. True when the host
  /// landed in its application at least.
  ///
  /// [job] is the job of Claude Code the row has, when it has one: the
  /// terminal a row names can have gone to another conversation since.
  /// [typing] is typed into a codex the window's own terminal shows, once
  /// its composer is on the screen: with no Enter, or sent when [send].
  /// [onDropped] is called once if [typing] never reaches the session: no
  /// console or terminal of the window types it, or the console gives it up.
  Future<bool> activateTerminal(
    String tty, {
    String? job,
    String? typing,
    bool send = false,
    void Function()? onDropped,
  });

  /// Whether a console of the app's runs on [tty] and shows another job
  /// than [job]: the terminal a row of [job] names went to that console while
  /// the helper was down. Such a row asks as one with no terminal does, see
  /// `asksBeforeShowing`.
  bool showsAnotherJob(String tty, String job);

  /// Opens a background job of Claude Code in the app's console, and types
  /// [typing] into it once its prompt is up: with no Enter, or sent when
  /// [send]. [onDropped] is called once if [typing] is never typed.
  Future<bool> openConsole(
    String jobId, {
    String? typing,
    bool send = false,
    void Function()? onDropped,
  });

  /// Closes the console when it shows this terminal. When it was the one in
  /// the centre, the centre shows the page of [project], a folder as the
  /// snapshot writes it, or the overview with none (task 299).
  Future<bool> closeConsole(String tty, {String? project});

  /// Closes the console that shows this job, when one does: the job works on
  /// with no terminal. True when one closed.
  Future<bool> closeConsoleShowing(String jobId);

  /// What the bottom terminal under the console on [tty] runs, asked now:
  /// what closing that console would end. Empty when nothing runs, or there
  /// is no such console.
  Future<List<String>> busyCommandsOn(String tty);

  /// What the bottom terminal under the console showing [jobId] runs, asked
  /// now: what «Сделать чужой» would end. Empty when nothing runs, or no
  /// console shows the job.
  Future<List<String>> busyCommandsShowing(String jobId);

  /// «Удалить» on a row of a job: Claude Code deletes the job, and stops it
  /// first when it is at work. When its console was the one in the centre,
  /// the centre goes back to what it showed before (task 637), and with
  /// nothing before it shows the page of [project], a folder as the snapshot
  /// writes it.
  Future<JobRemoval> removeJob(String jobId, {String? project});

  /// The window's trackers, for the questions that take a session away to
  /// name what it holds, and for «Удалить» to let that go (task 193); none
  /// where there are none.
  TrackerHolding? get trackerHolding;

  /// Whether [session] has finished, and the owner is asked in its
  /// Conversation whether to end it (`SessionEnder`, task 583): its row and
  /// its card say so.
  bool hasFinished(AgentSession session);

  /// What [session] waits for the owner's decision on (task 643): its row
  /// says how many, its card what.
  List<SessionDecision> decisionsOf(AgentSession session);

  /// «Выгрузить» on a row at work: Claude Code stops the job and keeps its
  /// conversation.
  Future<JobUnload> unloadJob(String jobId);

  /// «Удалить» on the row of a codex thread: codex deletes the thread for
  /// good. For the row of a codex window, [tty] is its terminal's: a
  /// terminal of the window opened for codex there closes once the thread
  /// is gone, and when it was the one in the centre, the centre goes back
  /// as from [removeJob]. Without [tty] it is the terminal just opened to
  /// resume the thread, if there is one.
  Future<JobRemoval> removeThread(
    String threadId, {
    String? project,
    String? tty,
  });

  /// «Удалить» on the row of a codex window with no conversation yet, once
  /// codex in it was stopped: the terminal of the window opened for codex on
  /// [tty] closes, and the centre that showed it goes back as from
  /// [removeThread].
  void closeCodexWindow(String tty, {String? project});

  /// The logins «Сменить вход» offers: the ones the new session dialog
  /// offers, hidden ones left out.
  List<LaunchLogin> get shownLogins;

  /// «Сменить вход» in the card of an unloaded row: the job is moved to
  /// [login] and left unloaded — it wakes under that login when the owner
  /// wakes it. The owner's word of 2026-10-28, «на выгруженной сессии пусть
  /// кнопка только меняет акаунт, но не запускает сессию».
  Future<JobLoginChange> moveJobUnder(String jobId, LaunchLogin login);

  /// «Перезапустить под другим входом» in the card of a row whose job has its
  /// process and whose turn is over: Claude Code unloads the job, it is moved
  /// to [login], and its console opens on it anew. A job Claude Code did not
  /// unload is left as it was; one unloaded is woken whatever came of the
  /// move.
  Future<JobLoginChange> restartJobUnder(String jobId, LaunchLogin login);

  /// «+»: a new session, from the picker or from a row like it. The window
  /// asks the folder, the login and the name.
  void newSession(NewSessionStart start);

  /// The button beside «+»: a terminal with no agent, in the folder the
  /// centre shows, shown in the centre.
  void newTerminal();

  /// A press on a terminal's row: it comes into the centre.
  void showTerminal(String id);

  /// What the shell of the terminal [id] runs, asked now: what closing it
  /// would end. Empty when nothing runs, or there is no such terminal.
  Future<List<String>> busyCommandsOfTerminal(String id);

  /// Whether the terminal [id] holds output of the owner's that closing it
  /// loses: anything was run in it, or it has the screen of the last run.
  bool terminalKeepsOutput(String id);

  /// «×» on a terminal's row: it goes, and its shell with it.
  void closeTerminal(String id);

  /// «New terminal from this folder» in a terminal's card: another terminal in the
  /// folder the shell of [id] stands in, shown in the centre.
  void newTerminalBeside(String id);

  /// «Show in Finder» in a terminal's card: the folder the shell of [id]
  /// stands in, in a window of the Finder.
  void revealTerminal(String id);

  /// The terminal on a section's heading: a terminal in [folder], absolute
  /// or from `~`, shown in the centre. A folder of another shape opens
  /// nothing.
  void newTerminalIn(String folder);

  /// «Show in Finder» in a session's card and on a section's heading:
  /// [folder], absolute or from `~`, in a window of the Finder.
  void revealFolder(String folder);

  /// A page of the web in the browser: a commit's page on GitHub, from its
  /// card in the Git block.
  void openAddress(Uri address);

  /// The code editors this Mac has and the one to open with: whether a
  /// session's card has the </> button, and what its tooltip names.
  CodeEditors get codeEditors;

  /// </> in a session's card: [folder], absolute or from `~`, in a code
  /// editor — the one the owner chose, or the one he picks now in a dialog
  /// over [context].
  Future<void> openInEditor(BuildContext context, String folder);

  /// A press on the row of a codex conversation no window shows: a new
  /// terminal in [folder], absolute or from `~`, running
  /// `codex resume <thread>`, shown in the centre. A thread of another shape
  /// opens nothing: it reaches a command line.
  void resumeThread(String folder, String thread);

  /// A press on the row [id] of a launch of the window's with no job yet:
  /// its console comes back into the centre, where claude may be asking the
  /// owner something (task 278). A row the window no longer launches opens
  /// nothing.
  void showLaunch(String id);

  /// The page of the project in [folder] in the centre, on a tab of its own,
  /// the last of them shown: over whatever file or tracker's item its tabs
  /// had shown (task 623). A press on the project's row, and what stands in
  /// for a console the owner stops watching (task 299), or for one deleted
  /// with nothing to go back to (task 637).
  void showProject(String folder);
}

/// The window's own: pages by the controller, consoles by the conductor, a
/// new session by the window, the rest by the host.
final class WindowPanelHost implements PanelHost {
  WindowPanelHost(
    this._controller,
    this._consoles, [
    this._native = const NativeControl(),
    this._newSession = _startsNothing,
    this._newTerminal = _opensNothing,
    this._opener = const SystemLinkOpener(),
    this._logins = _noLogins,
    this._codeEditors,
    this._trackerHolding,
    this._showLaunch = _showsNoLaunch,
    this._rowLeft = _takesNoTabs,
    this._hasFinished = _unfinished,
    this._showOwnTab = _keepsTab,
    this._goBack,
    this._decisionsOf = _nothingToDecide,
  ]);

  final AppController _controller;
  final ConsoleConductor _consoles;
  final NativeControl _native;
  final void Function(NewSessionStart start) _newSession;
  final void Function() _newTerminal;
  final LinkOpener _opener;
  final List<LaunchLogin> Function() _logins;
  final CodeEditors? _codeEditors;
  final TrackerHolding? _trackerHolding;
  final void Function(String id) _showLaunch;

  /// Told the key of a row whose job or thread was deleted, as the window
  /// keys the tabs beside its console: its tracker's tabs go to their
  /// places, and the centre on one with it (task 234). Says whether the
  /// centre went.
  final bool Function(String key) _rowLeft;

  final bool Function(AgentSession session) _hasFinished;

  static bool _unfinished(AgentSession session) => false;

  final List<SessionDecision> Function(AgentSession session) _decisionsOf;

  static List<SessionDecision> _nothingToDecide(AgentSession session) =>
      const [];

  /// Told the folder of a project whose page is to show a tab of its own
  /// ([showProject]): the tabs are the window's layout's.
  final void Function(String folder) _showOwnTab;

  static void _keepsTab(String folder) {}

  /// Told that the session the centre shows was deleted, and its project:
  /// the centre goes back by the window's stack of Control-Tab, or to the
  /// project's page with nothing there (task 637). Without a window, the
  /// page at once.
  final void Function(String? project)? _goBack;

  /// The centre leaves the session deleted in it: see [_goBack].
  void _leaveDeleted(String? project) {
    if (_goBack case final goBack?) {
      goBack(project);
    } else if (project != null) {
      showProject(project);
    } else {
      _controller.openSection(DashboardSection.overview);
    }
  }

  /// The tab first: the page would be seen on the item otherwise, and
  /// Control-Tab would count it.
  @override
  void showProject(String folder) {
    _showOwnTab(folder);
    _controller.showProject(folder);
  }

  @override
  bool hasFinished(AgentSession session) => _hasFinished(session);

  @override
  List<SessionDecision> decisionsOf(AgentSession session) =>
      _decisionsOf(session);

  @override
  void showLaunch(String id) => _showLaunch(id);

  @override
  TrackerHolding? get trackerHolding => _trackerHolding;

  @override
  CodeEditors get codeEditors => _codeEditors ?? CodeEditors.none;

  @override
  Future<void> openInEditor(BuildContext context, String folder) async {
    final path = absoluteFolder(folder, home: _consoles.home);
    if (path != null) await codeEditors.open(context, path);
  }

  @override
  void newSession(NewSessionStart start) => _newSession(start);

  @override
  void newTerminal() => _newTerminal();

  @override
  void showTerminal(String id) {
    if (_consoles.terminal(id) != null) _controller.showTerminal(id);
  }

  @override
  Future<List<String>> busyCommandsOfTerminal(String id) async =>
      switch (_consoles.terminal(id)?.shell) {
        final shell? => await _consoles.readBusyOf(shell),
        null => const [],
      };

  @override
  bool terminalKeepsOutput(String id) =>
      _consoles.terminal(id)?.shell.keepsOutput ?? false;

  /// The window hears of it from the conductor, and the centre goes back to
  /// what it showed before the terminal. Codex in it is closed by the owner
  /// with it.
  @override
  void closeTerminal(String id) {
    if (_consoles.terminal(id) case final terminal?) {
      unawaited(
        _controller.endSessionWait(codexRowOn(terminal, _controller.agentRows)),
      );
    }
    _consoles.closeTerminal(id);
  }

  @override
  void newTerminalBeside(String id) {
    final terminal = _consoles.terminal(id);
    if (terminal == null) return;
    _controller.showTerminal(_consoles.openTerminal(terminal.folder).id);
  }

  @override
  void newTerminalIn(String folder) {
    final path = absoluteFolder(folder, home: _consoles.home);
    if (path == null) return;
    _controller.showTerminal(_consoles.openTerminal(path).id);
  }

  @override
  void revealTerminal(String id) {
    final terminal = _consoles.terminal(id);
    if (terminal == null) return;
    unawaited(_opener.open(Uri.directory(terminal.folder)));
  }

  @override
  void revealFolder(String folder) {
    final path = absoluteFolder(folder, home: _consoles.home);
    if (path != null) unawaited(_opener.open(Uri.directory(path)));
  }

  @override
  void openAddress(Uri address) => unawaited(_opener.open(address));

  /// The window that opens takes the conversation from its row: the helper
  /// gives a window the thread it resumes. The window marks it Saqlume's once
  /// its row comes ([ShellTerminal.resuming]), and closes it once codex
  /// leaves ([ShellTerminal.forCodex]).
  ///
  /// The row stays until the helper sees the window, a cycle or two: a press
  /// in between shows the terminal already resuming the thread rather than
  /// opening one more. So does a press once it has: the row of the same
  /// conversation in another program's terminal comes here too
  /// ([resumesInOwnTerminal]).
  @override
  void resumeThread(String folder, String thread) {
    final resuming = _resuming(thread);
    if (resuming != null) return _controller.showTerminal(resuming.id);
    final path = absoluteFolder(folder, home: _consoles.home);
    final command = resumeThreadCommand(thread);
    if (path == null || command == null) return;
    final terminal = _consoles.openTerminal(path)
      ..resuming = thread
      ..resumed = thread
      ..forCodex = true;
    terminal.shell.runAtPrompt(command);
    _controller.showTerminal(terminal.id);
  }

  /// The terminal opened to resume [thread], while codex is in it.
  ShellTerminal? _resuming(String thread) => _consoles.shellTerminals
      .where(
        (terminal) =>
            terminal.resuming == thread ||
            (terminal.forCodex && terminal.resumed == thread),
      )
      .firstOrNull;

  @override
  void openSection(
    DashboardSection section, {
    DashboardAnchor? anchor,
    String? folder,
    String? session,
    String? incident,
  }) => _controller.openSection(
    section,
    anchor: anchor,
    folder: folder,
    session: session,
    incident: incident,
  );

  /// A console's terminal is the app's own: its console comes into the
  /// centre, and no other application is asked to find the tab.
  ///
  /// A row with a [job] is not taken to a console showing another one. While
  /// the helper is down its terminal is the last snapshot's, and a viewer that
  /// left gave it back to the next console: the row's own conversation opens
  /// instead, as a press on a row with no terminal does.
  ///
  /// [typing] reaches the session on every one of these ways but the other
  /// application's: a console types it as [openConsole] does. A row the
  /// owner watches in a console names that console's terminal, and the
  /// holder's notice of 2026-11-06 reached nobody while this way dropped it.
  @override
  Future<bool> activateTerminal(
    String tty, {
    String? job,
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async {
    if (job != null && showsAnotherJob(tty, job)) {
      return openConsole(job, typing: typing, send: send, onDropped: onDropped);
    }
    if (showConsoleOn(tty, typing: typing, send: send, onDropped: onDropped) ||
        showTerminalOn(tty, typing: typing, send: send, onDropped: onDropped)) {
      return true;
    }
    // Another application's terminal is raised and typed into by nobody.
    if (typing != null) onDropped?.call();
    return _native.activateTerminal(tty);
  }

  @override
  bool showsAnotherJob(String tty, String job) {
    final console = _consoles.consoleOf(tty);
    return console != null && console.showing != job;
  }

  /// Shows the window's terminal whose shell runs on [tty], when one does:
  /// a session started there, a window of codex say, is in no other
  /// application. True when one did.
  ///
  /// [typing] goes in only where codex shows its composer: a key typed into
  /// one of its lists chooses, and the `n` of `/rename` closes codex on its
  /// folder screen ([showsCodexComposer]). With [send] it goes as a task of
  /// the tracker does, pasted and sent ([ShellTerminal.sendTask]).
  /// [onDropped] is called if [typing] went nowhere.
  bool showTerminalOn(
    String tty, {
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) {
    final terminal = _consoles.shellTerminals
        .where((terminal) => terminal.shell.tty == tty)
        .firstOrNull;
    if (terminal == null) return false;
    _controller.showTerminal(terminal.id);
    if (typing != null && send) {
      if (!terminal.sendTask(typing)) onDropped?.call();
    } else if (typing != null && showsCodexComposer(terminal.shell.terminal)) {
      terminal.shell.type(typing);
    } else if (typing != null) {
      onDropped?.call();
    }
    return true;
  }

  /// Shows the console whose viewer runs on [tty], when one does; true when
  /// one did. The host asks it of a banner and of a terminal it raises.
  /// [typing] and [send] go to the console as in [openConsole].
  bool showConsoleOn(
    String tty, {
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) {
    final console = _consoles.consoleOf(tty);
    // Only a console with a job has a terminal: a launch asks the host none.
    final job = console?.job;
    if (console == null || job == null) return false;
    _controller.showConsole(job);
    _consoles.show(console);
    if (typing != null) _type(console, job, typing, send, onDropped);
    return true;
  }

  /// [typing] into [console], showing [job]. What is only put into the input
  /// line, the card's `/rename`, tells nobody where it went: given to a
  /// session still coming up, it comes back into the Conversation's prompt
  /// if it never goes, or is taken back (task 572). Of a session up it goes
  /// or not as ever.
  void _type(
    ConsoleSession console,
    String job,
    String typing,
    bool send,
    void Function()? onDropped,
  ) {
    final of = _controller.agentRows
        .where((row) => row.jobId == job)
        .firstOrNull;
    final row = !send && console.queues ? of : null;
    final turn = pressTurn();
    void back({required bool refused}) {
      onDropped?.call();
      if (row != null) wayBackToPrompt(row, typing, refused: refused);
    }

    console.type(
      typing,
      send: send,
      onDropped: () => back(refused: true),
      onTakenBack: () => back(refused: false),
      turn: turn,
      // Put in while a prompt is held still, pressed before it or after, it
      // would stand in the line that one is typed into, and have it refused
      // (the review of task 572, round 2, finding 4).
      holds: () =>
          _compacts(job) ||
          of != null && heldSends.heldBefore(of.id, send ? turn : null),
    );
  }

  /// Whether the session of [job] is in the owner's compaction now: its
  /// agent drops what is typed meanwhile.
  bool _compacts(String job) => _controller.agentRows.any(
    (row) => row.jobId == job && row.compactingSince != null,
  );

  /// The console showing the job, or a new one on it, in the centre. A name
  /// of another shape opens nothing: it reaches a command line.
  ///
  /// Here and in [showConsoleOn] the centre hears of the console before the
  /// conductor shows it. The other way round, a centre that held a terminal
  /// or a page and was asked anything in between hid the console the moment
  /// it came up, and the owner got «Overview»: his word of 2026-10-24,
  /// «активная сессия - codex. я нажимаю на сессию development и получаю
  /// Обзор».
  @override
  Future<bool> openConsole(
    String jobId, {
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async {
    if (!isJobName(jobId)) {
      if (typing != null) onDropped?.call();
      return false;
    }
    _controller.showConsole(jobId);
    final console = _consoles.open(jobId);
    if (typing != null) _type(console, jobId, typing, send, onDropped);
    return true;
  }

  /// «Не отслеживать»: the console on [tty] goes; when it was the one in the
  /// centre, the centre shows the page of the session's [project], and the
  /// overview when it has none. The page under the console is not what the
  /// owner was looking at; the session's project is (task 299: «показывать
  /// страницу проекта, когда я перевожу сессию в неотслеживаемые»).
  @override
  Future<bool> closeConsole(String tty, {String? project}) async {
    final wasShown = await _consoles.close(tty);
    if (wasShown) {
      if (project != null) {
        showProject(project);
      } else {
        _controller.openSection(DashboardSection.overview);
      }
    }
    return wasShown;
  }

  /// «Сделать чужой»: a job that is no longer Saqlume's is not shown by
  /// Saqlume's terminal. The console goes as «Не отслеживать» takes it.
  @override
  Future<bool> closeConsoleShowing(String jobId) async {
    final tty = _consoles.consoleShowing(jobId)?.tty;
    return tty != null && await closeConsole(tty);
  }

  @override
  Future<List<String>> busyCommandsOn(String tty) async {
    final console = _consoles.consoleOf(tty);
    if (console == null) return const [];
    final bottom = _consoles.existingBottomOf(console);
    return bottom == null ? const [] : await _consoles.readBusyOf(bottom);
  }

  @override
  Future<List<String>> busyCommandsShowing(String jobId) async {
    final tty = _consoles.consoleShowing(jobId)?.tty;
    return tty == null ? const [] : await busyCommandsOn(tty);
  }

  /// When the centre shows the job's console, a console on a job that is
  /// gone can only say it is closed, and the centre goes back to what it
  /// showed before the session: «и при закрытии сессии тоже хочу
  /// возвращаться назад по стеку Ctrl-Tab» (task 637, over task 342's page
  /// of the project). With nothing to go back to it shows the page of the
  /// session's [project], and the overview when it has none. A tracker's tab
  /// of it shown goes to its place instead, and the centre with it
  /// ([_rowLeft], task 234).
  ///
  /// The row goes as the removal starts, as «Удалить» takes it, and comes
  /// back when Claude Code did not delete the job: a lead the window ends
  /// has left the window while its viewer ends, and an item's place passes
  /// it by (task 234, requirement 4).
  ///
  /// The viewer may end before Claude Code says the job is gone: the window
  /// asks [removingIn] then, to go the same way.
  @override
  Future<JobRemoval> removeJob(String jobId, {String? project}) async {
    _controller.hideRemovedJob(jobId);
    _removed.add(jobId);
    if (project != null) _removingIn[jobId] = project;
    JobRemoval? removal;
    try {
      removal = await _consoles.remove(jobId);
    } finally {
      if (removal is! JobRemoved) {
        _controller.showUnremovedJob(jobId);
        _removed.remove(jobId);
      }
      if (project != null) _removingIn.remove(jobId);
    }
    if (removal is JobRemoved &&
        !_rowLeft('job:$jobId') &&
        _consoles.shown?.showing == jobId) {
      _leaveDeleted(project);
    }
    return removal;
  }

  /// The project of each job [removeJob] is deleting, told with it.
  final _removingIn = <String, String>{};

  /// The project of [jobId] while [removeJob] deletes the job; null when it
  /// deletes none, or was told no project. The window asks it when the
  /// console in the centre ends before Claude Code has answered, for the
  /// page to show with nothing to go back to.
  String? removingIn(String jobId) => _removingIn[jobId];

  /// The jobs [removeJob] deleted or is deleting, till the app quits.
  final _removed = <String>{};

  /// Whether [removeJob] deleted [jobId] or is deleting it: the centre does
  /// not go back to it, though its console may stand while the terminal
  /// under it runs a command (the review of task 637).
  bool hasRemoved(String jobId) => _removed.contains(jobId);

  /// The centre stays as it is: the conversation is kept, and a console on
  /// it can bring it back.
  @override
  Future<JobUnload> unloadJob(String jobId) {
    unawaited(
      _controller.endSessionWait(
        _controller.agentRows.where((row) => row.jobId == jobId).firstOrNull,
      ),
    );
    return _consoles.unload(jobId);
  }

  /// The thread's tracker tabs go to their places once it is deleted
  /// ([_rowLeft], task 234), and the centre on one with it. Then the
  /// terminal of the window codex ran in on [tty] closes: the stop of
  /// «Удалить» ends codex by a signal, and a codex ended so leaves its
  /// terminal standing, a bare shell among «Terminals» (task 342). The
  /// window keeps its hands off it meanwhile
  /// ([AppController.holdCodexWindow]). When the centre still showed it, the
  /// centre goes back as from a job deleted ([removeJob]).
  ///
  /// With no [tty] the row is the conversation's own, and the terminal
  /// opened from it may already resume it, a cycle or two before the helper
  /// sees the window (the review of task 583, finding 3): it closes the
  /// same, and is held here while codex deletes.
  @override
  Future<JobRemoval> removeThread(
    String threadId, {
    String? project,
    String? tty,
  }) async {
    final held = tty == null ? _resuming(threadId)?.shell.tty : null;
    if (held != null) _controller.holdCodexWindow(held);
    final JobRemoval removal;
    try {
      removal = await _consoles.removeThread(threadId);
    } finally {
      if (held != null) _controller.letCodexWindowGo(held);
    }
    if (removal is! JobRemoved) return removal;
    final left = _rowLeft('thread:$threadId');
    final terminal = tty == null ? _resuming(threadId) : _codexOn(tty);
    if (terminal != null) _closeCodex(terminal, project: project, left: left);
    return removal;
  }

  @override
  void closeCodexWindow(String tty, {String? project}) {
    if (_codexOn(tty) case final terminal?) {
      _closeCodex(terminal, project: project);
    }
  }

  /// The terminal opened for codex on [tty].
  ShellTerminal? _codexOn(String tty) => _consoles.shellTerminals
      .where((terminal) => terminal.forCodex && terminal.shell.tty == tty)
      .firstOrNull;

  /// Closes the [terminal] of a codex deleted; the centre on it goes back,
  /// unless it [left] with a tracker's tab.
  void _closeCodex(
    ShellTerminal terminal, {
    String? project,
    bool left = false,
  }) {
    if (!left && _controller.centreTerminal == terminal.id) {
      _leaveDeleted(project);
    }
    _consoles.closeTerminal(terminal.id);
  }

  @override
  List<LaunchLogin> get shownLogins => _logins();

  /// Only the file: a press on the row later opens the console as ever,
  /// and `claude attach` hands the job the login the file then names.
  @override
  Future<JobLoginChange> moveJobUnder(String jobId, LaunchLogin login) =>
      _oneAtATime(
        jobId,
        () =>
            changeJobLogin(jobId, storage: login.storage, home: _consoles.home),
      );

  /// The jobs a login is being put in place for ([moveJobUnder],
  /// [restartJobUnder]).
  final _changingLogin = <String>{};

  /// Whether a login is being put in place for [jobId]: a console brought up
  /// on it meanwhile would start it under the old one.
  bool changesLogin(String jobId) => _changingLogin.contains(jobId);

  /// [change] for [jobId], unless another is still under way for it: then
  /// nothing is done, [JobLoginTrouble.changing]. A second pick while the
  /// first restarted the job wrote the file again and attached its console a
  /// second time (`docs/backlog.md`, «Вход»).
  Future<JobLoginChange> _oneAtATime(
    String jobId,
    Future<JobLoginChange> Function() change,
  ) async {
    if (!_changingLogin.add(jobId)) {
      return const JobLoginNotChanged(JobLoginTrouble.changing);
    }
    try {
      return await change();
    } finally {
      _changingLogin.remove(jobId);
    }
  }

  /// Not unloaded while the job's file says a turn goes. The file is
  /// written only once Claude Code has let the job go: `claude
  /// stop` returns after the daemon's last write of it, and an unloaded job
  /// is written by no one (probe of 2026-10-28 on 2.1.312). A console on the
  /// job is attached anew rather than shown: its `claude attach` ended with
  /// the process.
  @override
  Future<JobLoginChange> restartJobUnder(String jobId, LaunchLogin login) =>
      _oneAtATime(jobId, () => _restartUnder(jobId, login));

  Future<JobLoginChange> _restartUnder(String jobId, LaunchLogin login) async {
    if (!isJobName(jobId)) {
      return const JobLoginNotChanged(JobLoginTrouble.notAJob);
    }
    // Claude Code's own word, the freshest there is: the panel's row may be
    // a few seconds behind a turn the owner started elsewhere.
    if (await jobTurnGoes(jobId, home: _consoles.home)) {
      return const JobLoginNotChanged(JobLoginTrouble.atWork);
    }
    if (await _consoles.unload(jobId) is! JobUnloaded) {
      return const JobLoginNotChanged(JobLoginTrouble.notUnloaded);
    }
    final change = await changeJobLogin(
      jobId,
      storage: login.storage,
      home: _consoles.home,
    );
    // Woken either way: the press unloaded it, and a conversation the owner
    // was in is not left without its process for a login that did not take.
    _controller.showConsole(jobId);
    _consoles.reattach(jobId);
    return change;
  }
}

/// A side with no window around it, a case's, asks nothing.
void _startsNothing(NewSessionStart start) {}

void _opensNothing() {}

void _showsNoLaunch(String id) {}

bool _takesNoTabs(String key) => false;

List<LaunchLogin> _noLogins() => const [];
