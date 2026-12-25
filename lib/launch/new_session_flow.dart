import '../app/formatting.dart';
import '../core/model/agent_session.dart';
import '../tracker/tracker_model.dart';
import 'launch_controller.dart';
import 'launch_login.dart';
import 'new_session_dialog.dart';
import 'new_session_rules.dart';

/// A launch the owner asked for: [folder] from the root.
final class NewSessionLaunch {
  const NewSessionLaunch({
    required this.folder,
    required this.login,
    required this.name,
    this.agent = AgentVendor.claude,
    this.sectionId,
    this.prompt,
    this.mode,
    this.model,
  });

  final String folder;

  /// Null for codex, which has no logins.
  final LaunchLogin? login;
  final String name;
  final AgentVendor agent;

  /// The owner's section the session goes into once the helper sees it: set
  /// only when the session starts in the section's own folder, the one the
  /// helper places a session in.
  final String? sectionId;

  /// The session's first message: set by a start from the tracker.
  final String? prompt;

  /// How the session works on its epic, as the owner chose it: null where
  /// the start had no mode to choose.
  final TrackerMode? mode;

  /// The model the session starts with: set by a periodic run's (task 84);
  /// null for the agent's own.
  final String? model;

  @override
  String toString() =>
      'NewSessionLaunch($folder, ${agent.name}, $login, $name'
      '${sectionId == null ? '' : ', $sectionId'}'
      '${prompt == null ? '' : ', with a prompt'}'
      '${mode == null ? '' : ', ${mode!.name}'}'
      '${model == null ? '' : ', $model'})';
}

/// From a press to a launch: the picker, unless the start names its folder
/// itself or names a project's folder, then the dialog, then [launch]. See section 2 of
/// `docs/records/2026-10-17-new-session-dialog-design.md`.
///
/// One at a time: a start while the picker or the dialog is open does
/// nothing. AppKit would put a second panel over the first, and the owner
/// would answer two questions about one press.
final class NewSessionFlow {
  NewSessionFlow({
    required this._launches,
    required this._chooseFolder,
    required this._ask,
    required this._rows,
    required this._launch,
    this._sessionBase = _noBase,
  });

  static Future<String?> _noBase(String folder) async => null;

  final LaunchController _launches;
  final FolderChooser _chooseFolder;
  final Future<NewSessionChoice?> Function(NewSessionAsk ask) _ask;

  /// The rows the panel shows now: the sessions of a folder are among them,
  /// and so are the launches the helper has not shown yet — their rows hold
  /// their names, and nothing here does. See section 3 of
  /// `docs/records/2026-10-18-launching-row-design.md`.
  final List<AgentSession> Function() _rows;
  final void Function(NewSessionLaunch launch) _launch;

  /// The name the project of a folder from the root gives its sessions
  /// (task 496), null where it gives none; never fails, and answers soon.
  final Future<String?> Function(String folder) _sessionBase;

  /// The picker or the dialog is open.
  bool get busy => _busy;
  var _busy = false;

  /// Asks the folder, the agent, the login and the name of a new session,
  /// and launches it. Nothing when the owner cancels either question, or
  /// while another start is still asking. A picker the host could not open
  /// is let through.
  Future<void> start(NewSessionStart start) async {
    if (_busy) return;
    _busy = true;
    try {
      await _run(start);
    } finally {
      _busy = false;
    }
  }

  Future<void> _run(NewSessionStart start) async {
    // Asked while the picker is open: a login shell may take a moment.
    final found = _launches.agents();
    final home = _launches.home;
    final sample = switch (start) {
      NewSessionLike(:final sample) => sample,
      _ => null,
    };
    // A sample whose folder is gone starts as «+» over the agents does: a
    // launch there would end in the console's error. So does a tracker's.
    final tracker = switch (start) {
      NewSessionForTracker(:final folder) when _launches.folderExists(folder) =>
        start,
      _ => null,
    };
    final own = sample == null ? null : _sampleFolder(sample.cwd);
    // A heading's, a section's or a recent folder that is a project's is
    // the new session's: the owner on 2026-11-22, «если можем определить —
    // не показываем папку. если не можем — показываем». The dialog after
    // still names it.
    final project = switch (start) {
      NewSessionInFolder(:final folder) => switch (_onDisk(folder)) {
        final there? when _launches.isProject(there) => there,
        _ => null,
      },
      _ => null,
    };
    final folder =
        tracker?.folder ??
        own ??
        project ??
        await _chooseFolder(
          hidden: false,
          startingAt: switch (start) {
            NewSessionInFolder(:final folder) => _onDisk(folder) ?? home,
            _ => home,
          },
        );
    if (folder == null) return;
    // Asked beside the agents: Claude Code's file is read anew each time.
    final trust = _launches.claudeTrusts(folder);
    final base = tracker == null ? _sessionBase(folder) : null;
    final agents = await found;
    final memory = _launches.memory;
    final rows = _rows();
    final sessions = sessionsOfFolder(rows, folder, home: home);
    final shown = _launches.shownLogins;
    final List<LaunchLogin> logins;
    final LaunchLogin? preselected;
    if (sample != null && own != null && sample.vendor == AgentVendor.claude) {
      // The sample's login chosen, hidden or not: the sample is the owner's
      // word on it, and the row stays for another — the owner's word of
      // 2026-10-28, «при создании этой сессии не было выбора акаунта.
      // нужно!». A hidden one stands where the list has it. One no login on
      // the list goes by is none chosen: launched quietly under another, it
      // would not be the sample's.
      final sampled = loginOfRow(memory, sample);
      preselected = sampled;
      final offered = [
        for (final login in memory.logins)
          if (!login.hidden || login.key == sampled?.key) login,
      ];
      logins = offered.length > 1 || sampled == null ? offered : const [];
    } else {
      preselected = preselectedLogin(memory, folder, sessions);
      logins = shown.length > 1 ? shown : const [];
    }
    // The sample's agent, else the one launched last, while it is found.
    final agent = [
      ?sample?.vendor,
      memory.lastAgent,
    ].firstWhere(agents.contains, orElse: () => agents.first);
    final untrusted =
        agents.contains(AgentVendor.claude) && await trust == false;
    final choice = await _ask(
      NewSessionAsk(
        folder: formatHomePath(folder, home: home),
        agents: agents.length > 1 ? agents : const [],
        agent: agent,
        logins: logins,
        preselected: preselected,
        name: tracker == null
            ? defaultSessionName(folder, [
                for (final session in sessionsOfFolder(
                  rows,
                  folder,
                  home: home,
                  vendors: const {AgentVendor.claude, AgentVendor.codex},
                ))
                  ?session.name,
              ], base: await base)
            : sessionNameOf(tracker.name),
        subject: tracker?.title,
        mode: tracker?.mode,
        kind: tracker?.kind ?? TrackerCycleKind.task,
        untrusted: untrusted,
        // The home's trust Claude Code keeps for one session only: no
        // press makes it last.
        trust: untrusted && !await _launches.isHome(folder)
            ? () => _launches.trustClaude(folder)
            : null,
      ),
    );
    if (choice == null) return;
    final mode = tracker == null ? null : choice.mode ?? tracker.mode;
    if (tracker?.beforeLaunch case final before?) {
      if (!await before()) return;
    }
    // «Start» writes the mode, if it changed, and then starts: the session
    // reads it with its first call.
    if (tracker?.onChosen case final write?
        when mode != null && mode != tracker!.mode) {
      if (!await write(mode)) return;
    }
    _launch(
      NewSessionLaunch(
        folder: folder,
        login: choice.login,
        name: choice.name,
        agent: choice.agent,
        prompt: tracker?.prompt,
        mode: mode,
        sectionId: switch (start) {
          // A folder the owner went to in the picker is not the section's:
          // the helper would refuse, and the window would show an error.
          NewSessionInFolder(folder: final started, :final sectionId)
              when absoluteFolder(started, home: home) == folder =>
            sectionId,
          _ => null,
        },
      ),
    );
    tracker?.onLaunched?.call();
  }

  /// Where a session like one in [cwd] starts: the same folder in the main
  /// checkout when [cwd] is in a linked worktree, since a worktree is the
  /// sample's own copy and a new session does not belong in it — the
  /// owner's word of 2026-11-15, «при создании новой сессии по кнопке
  /// у сессии предлагай основную папку, а не worktree». The sample's own
  /// folder when the main checkout has none such, or outside a worktree;
  /// null when that one is gone too.
  String? _sampleFolder(String? cwd) {
    final folder = _onDisk(cwd);
    if (folder == null) return null;
    final main = _launches.mainFolderOf(folder);
    return main != null && _launches.folderExists(main) ? main : folder;
  }

  /// [cwd] from the root while it is on the disk, else null.
  String? _onDisk(String? cwd) {
    final folder = absoluteFolder(cwd, home: _launches.home);
    return folder != null && _launches.folderExists(folder) ? folder : null;
  }
}
