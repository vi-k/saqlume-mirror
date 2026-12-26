import '../app/formatting.dart';
import '../core/model/agent_session.dart';
import '../tracker/tracker_model.dart';
import 'launch_login.dart';
import 'launch_memory.dart';

/// Where the owner asked for a new session.
sealed class NewSessionStart {
  const NewSessionStart();
}

/// «+» over the agents and «File → New Session…»: the picker at the home.
final class NewSessionAtHome extends NewSessionStart {
  const NewSessionAtHome();
}

/// «+» on a folder's heading or a section of the owner's, and a recent
/// folder of the «File» menu: the picker at [folder], written as rows
/// write it (`~/…`) or from the root. [sectionId]: the owner's section the
/// new session goes into once the helper sees it.
///
/// When [folder] is a project's ([isProjectFolder]), it is the new
/// session's with no picker. The owner on 2026-11-22 (TODO.md): «при
/// создании сессии из раздела, если это папка проекта, не предлагать выбор
/// папки», «если можем определить — не показываем папку. если не можем —
/// показываем», and of the «File» menu's recent folders, «хочу и в меню
/// Файл».
final class NewSessionInFolder extends NewSessionStart {
  const NewSessionInFolder(this.folder, {this.sectionId});
  final String folder;
  final String? sectionId;
}

/// «+» on a session working in a folder other than its heading's: no
/// picker, [sample]'s folder, agent and login.
final class NewSessionLike extends NewSessionStart {
  const NewSessionLike(this.sample);
  final AgentSession sample;
}

/// Whether [folder], from the root, is a project's own folder, as what
/// [exists] finds in it says: the root of a version control checkout, a
/// git worktree's among them, a task tracker's (`.tracker`), or a
/// language's build file. Never the root or [home], nor a folder above it:
/// they hold projects. `AGENTS.md` and `CLAUDE.md` say nothing: they are
/// put in a folder of projects too, for all of them.
bool isProjectFolder(
  String folder, {
  required String home,
  required bool Function(String path) exists,
}) {
  if (folder == '/' || folder == home || home.startsWith('$folder/')) {
    return false;
  }
  return _projectMarks.any((mark) => exists('$folder/$mark'));
}

const _projectMarks = [
  '.git',
  '.hg',
  '.jj',
  '.svn',
  '.tracker',
  'pubspec.yaml',
  'package.json',
  'Cargo.toml',
  'go.mod',
  'pyproject.toml',
  'setup.py',
  'Package.swift',
  'Gemfile',
  'pom.xml',
  'build.gradle',
  'build.gradle.kts',
  'settings.gradle',
  'settings.gradle.kts',
  'composer.json',
  'mix.exs',
  'deno.json',
  'CMakeLists.txt',
  'Makefile',
];

/// ▶ on a tracker release, epic or task, in the project of its tracker: no picker,
/// [folder] from the root is where it starts. The dialog starts with [name],
/// shows [title] as what the session is for, and sends [prompt] as the
/// session's first message. [mode] is the item's mode now, the one the
/// dialog offers first and lets the owner change; [kind] tells the dialog's
/// heading (a release's, an epic's or a task's).
///
/// A [folder] no longer on the disk starts as «+» over the agents does: the
/// picker at the home, and a session with no prompt and no mode, the tracker
/// it names being elsewhere.
final class NewSessionForTracker extends NewSessionStart {
  const NewSessionForTracker({
    required this.folder,
    required this.name,
    required this.prompt,
    required this.title,
    required this.mode,
    this.kind = TrackerCycleKind.task,
    this.onChosen,
    this.beforeLaunch,
    this.onLaunched,
  });

  final String folder;
  final String name;
  final String prompt;
  final String title;
  final TrackerMode mode;
  final TrackerCycleKind kind;

  /// Writes the mode the owner chose into the item, called once «Start» is
  /// pressed with a mode other than [mode] and before the session starts:
  /// the session reads it with its first call. False when the helper
  /// refused it, and nothing starts.
  final Future<bool> Function(TrackerMode mode)? onChosen;

  /// Called once «Start» is pressed, before the mode is written and the
  /// session starts: a deferred task goes back into the plan here, for no
  /// session takes a deferred one (task 157). False when the helper refused
  /// it, and nothing starts.
  final Future<bool> Function()? beforeLaunch;

  /// Called once the session is launched, not when the owner cancels or
  /// the mode is refused: the item's ▶ starts no second one meanwhile.
  final void Function()? onLaunched;
}

/// [text] as a session's name: its runs of blanks and line breaks one space,
/// none at its edges, so that [isSessionName] takes it unless it is empty.
String sessionNameOf(String text) => text
    .replaceAll(RegExp(r'[\p{Cc}\p{Cf}\u2028\u2029\s]+', unicode: true), ' ')
    .trim();

/// [cwd] as a path from the root, the helper's `~` read as [home]; null for
/// a folder in no shape a launch can start in.
String? absoluteFolder(String? cwd, {required String home}) {
  if (cwd == null) return null;
  if (cwd == '~') return home;
  if (cwd.startsWith('~/')) return '$home${cwd.substring(1)}';
  return cwd.startsWith('/') ? cwd : null;
}

/// The sessions of [folder], a path from the root: the rows of [vendors],
/// Claude Code's alone unless said, that the owner started, viewers left
/// out, working in [folder] or inside it. A new session's name is not one
/// of theirs whatever its agent; its login is Claude Code's only.
///
/// A conversation kept without a process counts: it is in the panel, with
/// its name and its login. A program's session does not: its login and its
/// name are no example for the owner's.
List<AgentSession> sessionsOfFolder(
  List<AgentSession> rows,
  String folder, {
  required String home,
  Set<AgentVendor> vendors = const {AgentVendor.claude},
}) => [
  for (final row in rows)
    if (vendors.contains(row.vendor) &&
        row.viewer == null &&
        row.startedBy == AgentSessionOrigin.owner &&
        _within(absoluteFolder(row.cwd, home: home), folder))
      row,
];

/// Whether [path] is [folder] or lies inside it: `saqlume` holds
/// `saqlume/native` and not `saqlume-old`.
bool _within(String? path, String folder) {
  if (path == null) return false;
  if (path == folder) return true;
  return path.startsWith(folder.endsWith('/') ? folder : '$folder/');
}

/// The login of the list [row] signs in with: the one with its word
/// (`accountSlot`), hidden too, and the shared one for a row without a
/// word. Null for a word the list does not have.
LaunchLogin? loginOfRow(LaunchMemory memory, AgentSession row) {
  final word = row.accountSlot;
  for (final login in memory.logins) {
    if (word == null ? login.isShared : login.word == word) return login;
  }
  return null;
}

/// The login a new session in [folder] (from the root) starts with chosen,
/// [sessions] being the folder's ([sessionsOfFolder]); null: none, and the
/// owner chooses.
///
/// With one login shown there is nothing to choose, and it is the one.
/// Otherwise the one login the sessions use, while it is shown: two logins
/// among them, a hidden one or a word the list does not have choose none.
/// A folder without sessions starts under the login it was last launched
/// with, while that one is shown.
LaunchLogin? preselectedLogin(
  LaunchMemory memory,
  String folder,
  List<AgentSession> sessions,
) {
  final shown = [
    for (final login in memory.logins)
      if (!login.hidden) login,
  ];
  if (shown.length == 1) return shown.single;
  if (sessions.isNotEmpty) {
    // A word the list does not have is a login of its own here, and null
    // stands for it: it makes the logins more than one, and is never chosen.
    final used = {for (final session in sessions) loginOfRow(memory, session)};
    final login = used.length == 1 ? used.single : null;
    return login != null && !login.hidden ? login : null;
  }
  for (final launch in memory.launches) {
    if (launch.folder != folder) continue;
    for (final login in shown) {
      if (login.key == launch.login) return login;
    }
    return null;
  }
  return null;
}

/// The name a new session in [folder] starts with: [base], the project's own
/// name for its sessions (task 496), else the folder's last part (`/` for the
/// root), or with `-2`, `-3`, … after it, the first of them no
/// name of [taken] is, letter for letter.
String defaultSessionName(
  String folder,
  Iterable<String> taken, {
  String? base,
}) {
  final first = base ?? _lastPart(folder);
  final names = taken.toSet();
  if (!names.contains(first)) return first;
  for (var number = 2; ; number++) {
    final name = '$first-$number';
    if (!names.contains(name)) return name;
  }
}

/// Where «Add login…» opens the picker: the deepest folder the folders of
/// [logins] lie in, hidden ones too; the shared login has none. The [home]
/// when no login has a folder, or when that folder is not the home or
/// inside it.
String loginStartFolder(List<LaunchLogin> logins, {required String home}) {
  List<String>? shared;
  for (final login in logins) {
    final directory = login.directory;
    if (directory == null) continue;
    final parts = _parts(directory);
    if (parts.isEmpty) continue;
    final parent = parts.sublist(0, parts.length - 1);
    if (shared == null) {
      shared = parent;
      continue;
    }
    var same = 0;
    while (same < shared.length &&
        same < parent.length &&
        shared[same] == parent[same]) {
      same++;
    }
    shared = shared.sublist(0, same);
  }
  if (shared == null) return home;
  final folder = '/${shared.join('/')}';
  final root = '/${_parts(home).join('/')}';
  if (folder == root || root == '/' || folder.startsWith('$root/')) {
    return folder;
  }
  return home;
}

/// The id of the row of [job], the background job a launch started, once
/// the helper shows it; null before. A viewer showing the job is not it.
String? launchedRow(List<AgentSession> rows, String job) {
  for (final row in rows) {
    if (row.jobId == job && row.viewer == null) return row.id;
  }
  return null;
}

/// The id of the row of codex's window on [tty], the terminal a codex
/// launch started in, once the helper shows it; null before. A row of a
/// conversation on the same terminal is not it, nor is one of [gone], the
/// codex windows that were on the terminal by that name before.
String? launchedCodexRow(
  List<AgentSession> rows,
  String tty, {
  Set<String> gone = const {},
}) {
  for (final row in rows) {
    if (row.vendor == AgentVendor.codex &&
        row.tty == tty &&
        !row.isThreadRow &&
        !gone.contains(row.id)) {
      return row.id;
    }
  }
  return null;
}

/// The items of «File → New Session in Folder», in [folders]' order: a
/// folder by its name, and by its path from `~` where another folder of
/// the list has the same name.
List<({String path, String title})> recentFolderTitles(
  List<String> folders, {
  required String home,
}) {
  final named = <String, int>{};
  for (final folder in folders) {
    named.update(_lastPart(folder), (count) => count + 1, ifAbsent: () => 1);
  }
  return [
    for (final folder in folders)
      (
        path: folder,
        title: named[_lastPart(folder)]! > 1
            ? formatHomePath(folder, home: home)
            : _lastPart(folder),
      ),
  ];
}

/// The name of a session started on the task or epic [number] of the
/// project in [folder]: the project's folder and the number, as `saqlume#12`.
/// «сессиям, работающим над задачей и эпиком давай название
/// имя_проекта#n» (the owner, 2026-11-29); the item's title before. The
/// helper names it since task 496 (`TrackerItem.sessionName`): this is for
/// one from before.
String trackerSessionName(String folder, int number) =>
    '${_lastPart(folder)}#$number';

String _lastPart(String folder) => _parts(folder).lastOrNull ?? '/';

List<String> _parts(String path) =>
    path.split('/').where((part) => part.isNotEmpty).toList();

/// The logins «Сменить вход» offers in [session]'s card, of the [shown]
/// ones, in their order: every one but the login the conversation goes on
/// with now. None for any row but a conversation of Claude Code with a job
/// that is Saqlume's, unloaded or with its process — the owner's words of
/// 2026-10-23, «только своих сессий. чужие не трогаем», and of 2026-10-28,
/// «надо сделать переключение акаунта для ожидающей сессии». Whether the
/// button takes a press now is [switchesLoginNow]'s.
///
/// The login it goes on with is told by the word, as the row says it: the
/// helper names it from the job's own file. A login with no word but the
/// shared one is not offered: the row could not say it after.
List<LaunchLogin> loginsToSwitchTo(
  AgentSession session,
  List<LaunchLogin> shown,
) {
  if (session.vendor != AgentVendor.claude ||
      session.jobId == null ||
      session.own != true ||
      session.viewer != null) {
    return const [];
  }
  return [
    for (final login in shown)
      if ((login.isShared || login.word != null) &&
          login.word != session.accountSlot)
        login,
  ];
}

/// Whether «Сменить вход» on [session]'s row takes a press now: an unloaded
/// conversation is woken under the login, and one with its process is
/// unloaded first — only while it waits for the owner. At work the button
/// stays and is dead: the owner's word of 2026-10-28, «у работающих кнопка
/// неактивная». A permission asked mid-turn wears the waiting sign, and its
/// button takes a press too: the owner's choice of 2026-10-30, after a
/// question, since the restart cuts that turn off ([cutsTurnToSwitchLogin]).
bool switchesLoginNow(AgentSession session) =>
    session.unloaded != null ||
    switch (session.state) {
      AgentSessionState.waitingInput ||
      AgentSessionState.idleInferred ||
      AgentSessionState.waitingPermission => true,
      _ => false,
    };

/// Whether moving [session] to another login now cuts a turn off: one with
/// its process that asks a permission mid-turn. The owner is asked first.
bool cutsTurnToSwitchLogin(AgentSession session) =>
    session.unloaded == null &&
    session.state == AgentSessionState.waitingPermission;
