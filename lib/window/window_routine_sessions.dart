import '../core/ipc/routine_calls.dart';
import '../core/model/agent_session.dart';
import '../launch/launch_controller.dart';
import '../launch/launch_login.dart';
import '../launch/launch_memory.dart';
import '../launch/new_session_flow.dart';
import '../launch/new_session_rules.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_model.dart';
import 'run_session_teller.dart';
import 'session_resumer.dart';
import 'window_routine_terminals.dart';

/// The window's answers to the helper's calls of a periodic run (task 84):
/// its session started as ▶ starts one, past the dialog and out of sight
/// ([launch] is `launchUnasked` of the window), told to go on after the
/// Mac's sleep ([RunSessionTeller], task 399), and ended by the session
/// alone ([TrackerBook.endRunSession]). See «Запуск сессией агента» of
/// `docs/records/2026-12-13-periodic-tasks-design.md`.
final class WindowRoutineSessions implements RoutineCalls {
  WindowRoutineSessions({
    required this._launches,
    required this._tracker,
    required this._rows,
    required this._launch,
    required this._teller,
    required this._resumer,
    required this._terminals,
  });

  final LaunchController _launches;
  final TrackerBook _tracker;

  /// The rows the panel shows now: the sessions of the project's folder,
  /// whose login a run's session starts under when it names none.
  final List<AgentSession> Function() _rows;
  final void Function(NewSessionLaunch launch) _launch;

  final RunSessionTeller _teller;
  final SessionResumer _resumer;

  /// Where the runs of commands go that the owner wants in a terminal.
  final WindowRoutineTerminals _terminals;

  @override
  Future<String?> launch(RoutineLaunchOrder order) async {
    final folder = order.project;
    if (!folder.startsWith('/') || !_launches.folderExists(folder)) {
      return 'no_folder';
    }
    if (!(await _launches.agents()).contains(order.agent)) return 'no_agent';
    LaunchLogin? login;
    if (order.agent == AgentVendor.claude) {
      // In a folder it does not trust `claude --bg` asks whether to trust it
      // before the session starts (Claude Code 2.1.341 and later; before
      // it, the session started and would not wake once unloaded), and a
      // periodic run has no one to answer; the home it does not start in.
      if (await _launches.isHome(folder) ||
          await _launches.claudeTrusts(folder) == false) {
        return 'folder_not_trusted';
      }
      login = routineLogin(
        _launches.memory,
        folder,
        order.login,
        sessionsOfFolder(_rows(), folder, home: _launches.home),
        home: _launches.home,
      );
    }
    _launch(
      NewSessionLaunch(
        folder: folder,
        login: login,
        name: order.name,
        agent: order.agent,
        prompt: order.prompt,
        model: order.model,
      ),
    );
    return null;
  }

  @override
  bool end(RoutineEndOrder order) =>
      _tracker.endRunSession(order.holder, switch (order.process) {
        (:final pid, :final startTime) => TrackerProcess(
          pid: pid,
          startTime: startTime,
        ),
        null => null,
      }, idle: order.idle);

  @override
  Future<bool> say(RoutineSayOrder order) => _teller.say(order);

  @override
  Future<bool> tell(SessionSayOrder order) => _teller.tell(order);

  @override
  Future<bool> goOn(SessionGoOnOrder order) => _resumer.goOn(order);

  @override
  Future<String?> terminal(RoutineTerminalOrder order) =>
      _terminals.start(order);

  @override
  void terminalEnd(RoutineTerminalEndOrder order) => _terminals.end(order);
}

/// The login a periodic run's Claude Code session in [folder] starts
/// under: the shared one for [routineSharedLogin]; the one whose folder
/// [typed] names, `~` for the home, as the owner keeps it, or that folder
/// itself when the list has it not.
///
/// With none typed, the one a new session there is offered first
/// ([preselectedLogin]). The dialog of a new session asks when the sessions
/// there sign in with several, and a run has no one to ask (task 366): it
/// takes the login the owner launched with there last, else the one of the
/// latest of [sessions], each while it is shown; then the shared one while
/// it is shown, else the first shown.
LaunchLogin routineLogin(
  LaunchMemory memory,
  String folder,
  String? typed,
  List<AgentSession> sessions, {
  required String home,
}) {
  if (typed?.trim() == routineSharedLogin) return LaunchLogin.shared;
  if (typed != null && typed.trim().isNotEmpty) {
    var path = typed.trim();
    if (path == '~') {
      path = home;
    } else if (path.startsWith('~/')) {
      path = '$home${path.substring(1)}';
    }
    while (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    for (final login in memory.logins) {
      if (login.directory == path) return login;
    }
    return LaunchLogin(directory: path);
  }
  final shown = [
    for (final login in memory.logins)
      if (!login.hidden) login,
  ];
  return preselectedLogin(memory, folder, sessions) ??
      _lastLaunched(memory, folder, shown) ??
      _latestSessions(memory, sessions) ??
      shown.where((login) => login.isShared).firstOrNull ??
      shown.firstOrNull ??
      LaunchLogin.shared;
}

/// The login of the owner's last launch of Claude Code in [folder], while
/// it is among the [shown].
LaunchLogin? _lastLaunched(
  LaunchMemory memory,
  String folder,
  List<LaunchLogin> shown,
) {
  final last = memory.launches
      .where((launch) => launch.folder == folder)
      .firstOrNull
      ?.login;
  return shown.where((login) => login.key == last).firstOrNull;
}

/// The login of the latest of [sessions] whose login is shown.
LaunchLogin? _latestSessions(LaunchMemory memory, List<AgentSession> sessions) {
  LaunchLogin? latest;
  DateTime? at;
  for (final session in sessions) {
    final login = loginOfRow(memory, session);
    if (login == null || login.hidden) continue;
    final heard = _lastHeard(session);
    if (latest == null ||
        (heard != null && (at == null || heard.isAfter(at)))) {
      latest = login;
      at = heard;
    }
  }
  return latest;
}

/// When [session] last said anything: unloaded, its last word is the file
/// it was unloaded with.
DateTime? _lastHeard(AgentSession session) =>
    session.unloaded?.unloadedAt ??
    session.lastHookEventAt ??
    session.startedAt;
