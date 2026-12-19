import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Locale;

import '../core/platform/host_commands.dart';
import '../core/platform/places.dart';
import '../core/platform/session_environment.dart';
import 'console_link.dart' show mainFolderOf;
import 'project_files.dart' show checkoutOf;
import 'saqlume_run_bin.dart';

/// A job name Claude Code gives a background conversation: eight hex digits,
/// as `claude agents` shows it and `claude attach` takes it.
///
/// The one word from the other side of a channel that reaches a command line
/// here, so its shape is checked before anything runs.
bool isJobName(String? text) => text != null && _jobName.hasMatch(text);

// `$` here is the end of the text and never a line's: a name with a newline
// after it is not a name.
final _jobName = RegExp(r'^[0-9a-f]{8}$');

/// A thread of codex's shared server, as `codex resume` takes it: a UUID in
/// lower case. It reaches a command line, so its shape is checked as a job
/// name's is.
bool isThreadId(String? text) => text != null && _threadId.hasMatch(text);

final _threadId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// The line a shell runs to open [thread] in codex's window: `codex resume`
/// with it, or null for a thread [isThreadId] refuses.
String? resumeThreadCommand(String thread) =>
    isThreadId(thread) ? 'codex resume $thread' : null;

/// `LANG` for the viewer: the system's language and region with UTF-8 when
/// this Mac has that locale, otherwise `en_US.UTF-8`.
///
/// Spelled the way a terminal of the system spells it: `ru_RU.UTF-8`. A pair
/// the system has no locale for — a language with another country's region —
/// is a name no program can load, and it gets the one every Mac has.
String consoleLanguage(
  Locale? locale, {
  bool Function(String name) localeExists = systemHasLocale,
}) {
  const fallback = 'en_US.UTF-8';
  final language = locale?.languageCode ?? '';
  final region = locale?.countryCode ?? '';
  if (language.isEmpty || region.isEmpty) return fallback;
  final name = '${language}_$region.UTF-8';
  return localeExists(name) ? name : fallback;
}

/// Whether the system has the locale [name] (`HostCommands.hasLocale`).
bool systemHasLocale(String name) => HostCommands.current.hasLocale(name);

/// The whole environment of the viewer, in this order: TERM, COLORTERM,
/// LANG, FORCE_HYPERLINK, HOME, USER, PATH, on Linux the login session's
/// variables ([session], from `loginSessionEnvironment`), and SSH_AUTH_SOCK
/// when the session has an ssh agent ([sshAgent], from [launchdSshAgent]).
/// Without the session's a viewer on Linux opens no browser to log in.
///
/// The variables a terminal of its own gives a program, and no others.
/// Saqlume started by an agent or from a terminal carries that agent's and
/// that terminal's — `CLAUDE_CODE_*`, `CLAUDECODE`, `CMUX*` — and handed on
/// they would tell Claude Code it runs inside another session.
///
/// `FORCE_HYPERLINK=1` says the terminal takes links, OSC 8. Claude Code
/// tells it by the name of a terminal it knows, and without one it spells a
/// link out as its text and the address in brackets.
Map<String, String> consoleEnvironment({
  required String home,
  required String user,
  required String path,
  required String language,
  String? sshAgent,
  Map<String, String> session = const {},
}) => {
  'TERM': 'xterm-256color',
  'COLORTERM': 'truecolor',
  'LANG': language,
  'FORCE_HYPERLINK': '1',
  'HOME': home,
  'USER': user,
  'PATH': path,
  ...withoutSshAgent(session),
  'SSH_AUTH_SOCK': ?sshAgent,
};

/// [session] without its ssh agent, which [sshAgent] of the environments
/// says on its own: the shell's may stand in for the session's.
Map<String, String> withoutSshAgent(Map<String, String> session) => {
  for (final MapEntry(:key, :value) in session.entries)
    if (key != 'SSH_AUTH_SOCK') key: value,
};

/// Where the ssh agent listens, as launchd gives it to every app of the
/// session: `launchctl getenv SSH_AUTH_SOCK`, or null when launchd has none
/// or does not say within [patience].
///
/// A terminal of the system hands it to its shells, and without it `git push`
/// over ssh asks for the key's passphrase — in a console, of an agent that has
/// no one to answer. Asked of launchd rather than taken from this process: the
/// app may have been started by an agent, and none of its variables are
/// passed on. The owner's choice of 2026-10-21. On Linux the user's
/// services say it, as they say the session's other variables
/// (`loginSessionEnvironment`, task 111).
Future<String?> launchdSshAgent({
  Future<ProcessResult> Function(String executable, List<String> arguments)
      run =
      Process.run,
  Duration patience = const Duration(seconds: 2),
  PlacesSystem? system,
}) async {
  if ((system ?? PlacesSystem.current) == PlacesSystem.linux) {
    final session = await loginSessionEnvironment(
      system: PlacesSystem.linux,
      run: run,
      patience: patience,
    );
    return session['SSH_AUTH_SOCK'];
  }
  final ProcessResult result;
  try {
    result = await run('/bin/launchctl', [
      'getenv',
      'SSH_AUTH_SOCK',
    ]).timeout(patience);
  } on Exception {
    return null;
  }
  if (result.exitCode != 0) return null;
  final socket = '${result.stdout}'.trim();
  return socket.isEmpty ? null : socket;
}

/// The ssh agent the owner's shell sets up, asked as a terminal starts it
/// ([askAsTerminal]): `.zshrc` changes `SSH_AUTH_SOCK` for gpg-agent, a
/// YubiKey or Secretive, and a key behind such an agent works only with it.
///
/// The shell gets launchd's agent, [launchd] ([launchdSshAgent]), or none:
/// not the one of whoever started the window, which [parent], the window's
/// environment, may carry. A shell that says nothing, or nothing but an
/// empty name, leaves [launchd]. Task 88: a tracker's push logs in as the
/// owner's terminal would.
Future<String?> shellSshAgent({
  required String shell,
  required String? launchd,
  Map<String, String>? parent,
  Duration patience = const Duration(seconds: 5),
}) async {
  final environment = {
    for (final MapEntry(:key, :value)
        in (parent ?? Platform.environment).entries)
      if (key != 'SSH_AUTH_SOCK') key: value,
    'SSH_AUTH_SOCK': ?launchd,
  };
  final said = await askAsTerminal(
    shell,
    value: r'"$SSH_AUTH_SOCK"',
    login: r'printf "%s\n" "$SSH_AUTH_SOCK"',
    patience: patience,
    ask: (shell, arguments, {required patience}) => askLoginShell(
      shell,
      arguments,
      patience: patience,
      environment: environment,
    ),
  );
  return (said == null || said.isEmpty) ? launchd : said;
}

/// Answer of a login shell: its last line, or null when it said nothing
/// within [patience], failed or could not start. Kills it at [patience].
typedef LoginShell = Future<String?> Function(
  String shell,
  List<String> arguments, {
  required Duration patience,
});

/// Runs [shell] with [arguments] and gives its answer, as [LoginShell] says.
///
/// A profile can hang, so the shell is killed once [patience] is over, and
/// the patience covers reading its output too: something a profile starts
/// can hold the output open after the shell has ended. A profile can talk,
/// so only the last line counts, and only from a shell that ended well.
///
/// [environment], when given, is the shell's whole environment; else it gets
/// the window's.
Future<String?> askLoginShell(
  String shell,
  List<String> arguments, {
  required Duration patience,
  Map<String, String>? environment,
}) async {
  final clock = Stopwatch()..start();
  final Process process;
  try {
    process = await Process.start(
      shell,
      arguments,
      environment: environment,
      includeParentEnvironment: environment == null,
    );
  } on ProcessException {
    return null;
  }
  // Nothing is said to it, and what it says on stderr is its profile's. Both
  // are let go so a chatty profile cannot fill a pipe and stall.
  unawaited(process.stdin.close().onError((_, _) {}));
  unawaited(process.stderr.drain<void>().onError((_, _) {}));
  final said = process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .join()
      .onError((_, _) => '');
  final int code;
  try {
    code = await process.exitCode.timeout(patience);
  } on TimeoutException {
    process.kill();
    return null;
  }
  if (code != 0) return null;
  try {
    return _lastLine(await said.timeout(patience - clock.elapsed));
  } on TimeoutException {
    return null;
  }
}

/// What [shell] prints for [value], asked as a terminal starts it:
/// interactive and login, so that `.zshrc` is read. nvm, fvm and often
/// Homebrew's own line live there, and a login shell alone never reads it.
///
/// Whatever `.zshrc` prints comes before the answer, and the mark tells the
/// answer from it. A shell that gives no marked answer — hung on `.zshrc`,
/// printing after the answer, failing — is asked [login] as a plain login
/// shell instead.
///
/// [value] is a shell word: `"$PATH"`, `"$(command -v codex)"`.
Future<String?> askAsTerminal(
  String shell, {
  required String value,
  required String login,
  required Duration patience,
  LoginShell ask = askLoginShell,
}) async {
  final interactive = await ask(shell, [
    '-i',
    '-l',
    '-c',
    'printf "%s%s\\n" $_answerMark $value',
  ], patience: patience);
  if (interactive != null && interactive.startsWith(_answerMark)) {
    return interactive.substring(_answerMark.length);
  }
  return ask(shell, ['-l', '-c', login], patience: patience);
}

const _answerMark = 'saqlume-answer:';

/// The last line of [text] with anything on it, without the spaces and tabs
/// around it; null when there is none.
String? _lastLine(String text) {
  final lines = text.split(_newline).where((line) => line.isNotEmpty).toList();
  if (lines.isEmpty) return null;
  return lines.last.replaceAll(_edgeSpaces, '');
}

final _newline = RegExp(r'[\n\v\f\r\u0085  ]');
final _edgeSpaces = RegExp(r'^[\t\p{Zs}]+|[\t\p{Zs}]+$', unicode: true);

/// Where an agent's program is, Claude Code's by default: the installer's
/// link in `~/.local/bin`, which is the one Claude Code's supervisor was
/// started from, and otherwise whatever the owner's login shell finds by
/// that name. Codex is looked for the same way: Homebrew puts it on the
/// login shell's `PATH`, and the window offers it only when found.
final class AgentLocator {
  AgentLocator({
    required this._home,
    required this._shell,
    this.program = 'claude',
    this._ask = askLoginShell,
    this._isExecutable = isExecutableFile,
    this._patience = const Duration(seconds: 5),
  });

  /// The program's name: a plain word, which the shell is asked about.
  final String program;
  final String _home;
  final String _shell;
  final LoginShell _ask;
  final bool Function(String path) _isExecutable;
  final Duration _patience;
  String? _found;

  /// `~/.local/bin/<program>` when it is executable, checked anew every
  /// time; otherwise what `command -v <program>` names in the owner's shell
  /// asked as a terminal ([askAsTerminal]), kept while it stays executable
  /// and asked again once it does not.
  Future<String?> find() async {
    final link = '$_home/.local/bin/$program';
    if (_isExecutable(link)) return link;
    final kept = _found;
    if (kept != null && _isExecutable(kept)) return kept;
    _found = null;
    final said = await askAsTerminal(
      _shell,
      value: '"\$(command -v $program)"',
      login: 'command -v $program',
      patience: _patience,
      ask: _ask,
    );
    // An alias or a function is a word, not a program this side can start.
    if (said == null || !said.startsWith('/') || !_isExecutable(said)) {
      return null;
    }
    return _found = said;
  }

  /// The shell named in the journal line when [find] found nothing.
  String get shell => _shell;
}

/// A regular file with an execute bit, through any links on the way: the
/// installer's `claude` is a link to the version it unpacked.
bool isExecutableFile(String path) {
  final stat = FileStat.statSync(path);
  // 0x49 is 0o111: executable by anyone at all.
  return stat.type == FileSystemEntityType.file && (stat.mode & 0x49) != 0;
}

/// The folder a background job's conversation runs in, from
/// `~/.claude/jobs/<job>/state.json`: its `worktreePath` while that folder is
/// there, its `cwd` otherwise; null when the file is missing, larger than
/// 256 KiB, not an object, or neither is a path from the root.
///
/// A job that entered a worktree keeps `cwd` at the checkout it started in
/// (Claude Code 2.1.318), and writes its files in the worktree: a record it
/// named by a path from there did not open from the checkout (`8bbd5761`,
/// the owner, 2026-11-04).
///
/// A job that went into a worktree by `cd`, not by EnterWorktree, has no
/// `worktreePath` at all, and its folder is the worktree of its repository
/// that the last record of its transcript names ([liveWorktree]): a folder
/// it wrote from there, `bench-out/worktree-stage4-2/…`, did not open from
/// the checkout, and a file it named opened the checkout's older copy. «если
/// сессия работает в worktree, то файлы в первую очередь смотреть надо
/// в ней … а вот если нет в worktree, то в основной» (the owner, 2026-11-13).
///
/// Read for `worktreePath`, `cwd`, `resumeSessionId` and `sessionId` and
/// nothing else: the rest of the file is the conversation's own words.
Future<String?> jobFolder(String job, {required String home}) async {
  if (!isJobName(job)) return null;
  final file = File(jobStatePath(job, home));
  try {
    if (await file.length() > jobStateLimit) return null;
    final object = jsonDecode(await file.readAsString());
    if (object case {'worktreePath': final String worktree}
        when worktree.startsWith('/') && await Directory(worktree).exists()) {
      return worktree;
    }
    if (object case {'cwd': final String cwd} when cwd.startsWith('/')) {
      final session = switch (object) {
        {'resumeSessionId': final String id} => id,
        {'sessionId': final String id} => id,
        _ => null,
      };
      if (session == null || !_conversationId.hasMatch(session)) return cwd;
      final transcript = await transcriptOf(session, cwd: cwd, home: home);
      if (transcript == null) return cwd;
      return await liveWorktree(transcript, checkout: cwd) ?? cwd;
    }
    return null;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

// A conversation's UUID, as Claude Code names its transcript: it goes into a
// path, so its shape is checked.
final _conversationId = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// The folder under `~/.claude/projects` that keeps the transcripts of a
/// conversation working in [cwd]: every character but an ASCII letter or
/// digit made `-`, as `ClaudeJobReader.projectFolder` has it.
String claudeProjectFolder(String cwd) =>
    cwd.replaceAll(RegExp('[^A-Za-z0-9]'), '-');

/// The transcript of the conversation [session], a UUID: under the folder
/// of `~/.claude/projects` named after [cwd], else under whichever folder
/// there holds it, the newest when several do; null when none does.
///
/// Claude Code moves the transcript of a conversation that went into a
/// worktree under the worktree's folder, and `cwd` of state.json stays at
/// the checkout: a file of the worktree then did not open from the console
/// (`hisbible`, the owner, 2026-11-15). The folder found is kept for as long
/// as the transcript is there: a console asks every second.
Future<String?> transcriptOf(
  String session, {
  required String cwd,
  required String home,
}) async {
  final name = '$session.jsonl';
  final projects = '$home/.claude/projects';
  final own = '$projects/${claudeProjectFolder(cwd)}/$name';
  if (await File(own).exists()) return own;
  final known = _transcripts['$projects $session'];
  if (known != null && await File(known).exists()) return known;
  String? newest;
  DateTime? newestAt;
  try {
    await for (final folder in Directory(projects).list(followLinks: false)) {
      if (folder is! Directory) continue;
      final file = File('${folder.path}/$name');
      final DateTime at;
      try {
        at = await file.lastModified();
      } on FileSystemException {
        continue;
      }
      if (newestAt == null || at.isAfter(newestAt)) {
        newest = file.path;
        newestAt = at;
      }
    }
  } on FileSystemException {
    return null;
  }
  if (newest == null) {
    _transcripts.remove('$projects $session');
  } else {
    _transcripts['$projects $session'] = newest;
  }
  return newest;
}

final _transcripts = <String, String>{};

/// The linked worktree of [checkout]'s repository the conversation of
/// [transcript] works in now: the one the `cwd` of its last record is in.
/// Null when that `cwd` is in [checkout] itself, in another repository, or
/// not found in the last [reach] bytes.
///
/// Claude Code writes the `cwd` of every record as `cd` in its shell left
/// it, and keeps `cwd` of state.json where the job started. Only the last
/// lines are read, and of them only a record's own `cwd`: the rest is the
/// conversation's own words.
Future<String?> liveWorktree(
  String transcript, {
  required String checkout,
  int reach = 512 * 1024,
}) async {
  final cwd = await _lastCwd(transcript, reach);
  if (cwd == null) return null;
  bool exists(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
  String? read(String path) {
    try {
      return File(path).readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  final worktree = checkoutOf(cwd, exists: exists);
  final main = checkoutOf(checkout, exists: exists);
  if (worktree == null || main == null || worktree == main) return null;
  final mainOfWorktree = mainFolderOf(worktree, exists: exists, read: read);
  return mainOfWorktree == main ? worktree : null;
}

/// The `cwd` of the last record of [transcript] within [reach] bytes of its
/// end. A console asks every second, so the last 64 KiB are read first, the
/// whole [reach] only when they hold no such record, and an answer is kept
/// for as long as the transcript is as long as it was.
Future<String?> _lastCwd(String transcript, int reach) async {
  final RandomAccessFile file;
  try {
    file = await File(transcript).open();
  } on FileSystemException {
    return null;
  }
  try {
    final length = await file.length();
    final key = '$reach $transcript';
    if (_lastCwds[key] case (final known, final cwd) when known == length) {
      return cwd;
    }
    String? cwd;
    for (final size in {math.min(_firstReach, reach), reach}) {
      final from = length > size ? length - size : 0;
      await file.setPosition(from);
      cwd = _lastCwdIn(await file.read(length - from), cut: from > 0);
      if (cwd != null || from == 0) break;
    }
    if (_lastCwds.length >= 64) _lastCwds.clear();
    _lastCwds[key] = (length, cwd);
    return cwd;
  } on FileSystemException {
    return null;
  } finally {
    await file.close();
  }
}

const _firstReach = 64 * 1024;
final _lastCwds = <String, (int, String?)>{};

/// The `cwd` of the last whole record in [bytes]; the first line is no
/// record when the bytes were [cut] out of a longer file.
String? _lastCwdIn(List<int> bytes, {required bool cut}) {
  final lines = utf8.decode(bytes, allowMalformed: true).split('\n');
  if (cut) lines.removeAt(0);
  for (final line in lines.reversed) {
    // Inside a string of a record a quote is `\"`, so `"cwd":"` is a key.
    if (!line.contains('"cwd":"')) continue;
    final Object? record;
    try {
      record = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (record case {'cwd': final String cwd} when cwd.startsWith('/')) {
      return cwd;
    }
  }
  return null;
}

/// Whether Claude Code says in [job]'s state.json that a turn goes: its
/// `state` is `working`, unless its `tempo` is `idle` and its `inFlight`
/// says outright that no work is out. Claude Code 2.1.316 leaves `working`
/// so in the file of a job whose turn has ended (`899affea`, 2026-11-01),
/// and the helper shows that row waiting on the owner; a turn going is
/// `active`. False for a file that is missing, larger than 256 KiB, or not
/// an object. Read for `state`, `tempo` and `inFlight` and nothing else.
Future<bool> jobTurnGoes(String job, {required String home}) async {
  if (!isJobName(job)) return false;
  final file = File(jobStatePath(job, home));
  try {
    if (await file.length() > jobStateLimit) return false;
    final object = jsonDecode(await file.readAsString());
    if (object is! Map<String, Object?> || object['state'] != 'working') {
      return false;
    }
    return object['tempo'] != 'idle' || !_nothingOut(object['inFlight']);
  } on FileSystemException {
    return false;
  } on FormatException {
    return false;
  }
}

/// Whether a job's `inFlight` says no work is out: its `kinds` an empty
/// list, and `tasks`, `queued` and `drainableMonitors` nought or not there,
/// as the helper's `ClaudeJob.nothingOut` reads it. Anything else is work
/// this cannot rule out.
bool _nothingOut(Object? out) =>
    out is Map<String, Object?> &&
    out['kinds'] is List<Object?> &&
    (out['kinds'] as List<Object?>).isEmpty &&
    [
      'tasks',
      'queued',
      'drainableMonitors',
    ].every((key) => !out.containsKey(key) || out[key] == 0);

/// Whether Claude Code still keeps [job]: its state.json is there.
bool jobStateExists(String job, {required String home}) =>
    isJobName(job) && File(jobStatePath(job, home)).existsSync();

/// The largest state.json this side reads: the file holds the conversation's
/// own words, and one larger than this is not a job's as Claude Code writes
/// it.
const jobStateLimit = 256 * 1024;

/// `<home>/.claude/jobs/<job>/state.json`. Only for a name [isJobName] takes.
String jobStatePath(String job, String home) =>
    '$home/.claude/jobs/$job/state.json';

/// What a console starts: one program on a pty of its own, and nothing
/// through a shell.
final class ConsoleSpawn {
  const ConsoleSpawn({
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
    required this.environment,
    required this.columns,
    required this.rows,
  });
  final String executable;
  final List<String> arguments;
  final String workingDirectory;
  final Map<String, String> environment;
  final int columns;
  final int rows;
}

/// `<claude> attach <job>` in [home]; throws ArgumentError for a job name of
/// the wrong shape, so no command line is ever built from one.
ConsoleSpawn attachSpawn({
  required String claude,
  required String job,
  required String home,
  required Map<String, String> environment,
  required int columns,
  required int rows,
}) {
  if (!isJobName(job)) {
    throw ArgumentError.value(job, 'job', 'not the name of a background job');
  }
  return ConsoleSpawn(
    executable: claude,
    arguments: List.unmodifiable(['attach', job]),
    workingDirectory: home,
    environment: Map.unmodifiable(environment),
    columns: columns,
    rows: rows,
  );
}

/// Whether [text] can name a session on `claude`'s command line: not
/// empty, no spaces at its edges, and no control character or line break,
/// the characters a login's word may not hold either.
bool isSessionName(String text) =>
    text.isNotEmpty && text.trim() == text && !text.contains(_unnameable);

final _unnameable = RegExp(r'[\p{Cc}\p{Cf}\u2028\u2029]', unicode: true);

/// Where, under which login and by which name a session is launched:
/// [storage] is `CLAUDE_SECURESTORAGE_CONFIG_DIR`, a path or empty for the
/// shared login; [name] is `--name=`, and null launches without one.
/// [prompt] is the session's first message, null for none.
final class LaunchRequest {
  const LaunchRequest({
    required this.folder,
    required this.storage,
    this.name,
    this.prompt,
    this.model,
  });

  final String folder;
  final String storage;
  final String? name;
  final String? prompt;

  /// `--model`; null for Claude Code's own (a periodic run's, task 84).
  final String? model;

  @override
  bool operator ==(Object other) =>
      other is LaunchRequest &&
      other.folder == folder &&
      other.storage == storage &&
      other.name == name &&
      other.prompt == prompt &&
      other.model == model;

  @override
  int get hashCode => Object.hash(folder, storage, name, prompt, model);

  @override
  String toString() =>
      'LaunchRequest($folder, ${storage.isEmpty ? 'shared' : storage}'
      '${name == null ? '' : ', $name'}'
      '${model == null ? '' : ', $model'}'
      '${prompt == null ? '' : ', with a prompt'})';
}

/// `claude --bg` in [request]'s folder, `--name=<name>` after it when the
/// request has a name, `--settings` when there is a [theme] or a [runBin]
/// (`saqlumeRunBin`): the theme as `theme` and the path as
/// `env.SAQLUME_RUN_BIN` of one JSON object, either left out when not there,
/// and `--model <model>` when the request names one. The environment is
/// [environment] without `SAQLUME_RUN_BIN`, plus the login's variable, empty
/// for the shared login. Throws ArgumentError for a folder or storage that is
/// not an absolute path (storage may be empty) and for a name [isSessionName]
/// refuses.
///
/// The name is one argument after `=`: one starting with `-` is no flag.
/// A prompt is the last argument, one piece after `--`, so a line break,
/// quotes or a leading `-` in it stay its text.
///
/// The login's variable is set even when empty, so a login the app itself
/// was started under does not reach the launch.
///
/// `SAQLUME_RUN_BIN` goes by the settings and never by the environment:
/// Claude Code puts `env` of its settings in this job's process alone, and
/// the flag lies in the job's `respawnFlags`, so it lives through a respawn.
/// A `claude --bg` that starts the shared daemon hands the daemon its
/// environment, and the daemon every job of its own, of the window or not
/// (decision of task 149, р1.8).
ConsoleSpawn launchSpawn({
  required String claude,
  required LaunchRequest request,
  required Map<String, String> environment,
  required int columns,
  required int rows,
  String? theme,
  String? runBin,
}) {
  if (!request.folder.startsWith('/')) {
    throw ArgumentError.value(request.folder, 'folder', 'not a path');
  }
  final storage = request.storage;
  if (storage.isNotEmpty && !storage.startsWith('/')) {
    throw ArgumentError.value(storage, 'storage', 'not a path');
  }
  final name = request.name;
  if (name != null && !isSessionName(name)) {
    throw ArgumentError.value(name, 'name', 'not a session name');
  }
  final settings = {
    'theme': ?theme,
    if (runBin != null) 'env': {saqlumeRunBinVariable: runBin},
  };
  return ConsoleSpawn(
    executable: claude,
    arguments: List.unmodifiable([
      '--bg',
      if (name != null) '--name=$name',
      if (settings.isNotEmpty) ...['--settings', jsonEncode(settings)],
      if (request.model case final model?) ...['--model', model],
      if (request.prompt case final prompt?) ...['--', prompt],
    ]),
    workingDirectory: request.folder,
    environment: Map.unmodifiable({
      for (final MapEntry(:key, :value) in environment.entries)
        if (key != saqlumeRunBinVariable) key: value,
      'CLAUDE_SECURESTORAGE_CONFIG_DIR': storage,
    }),
    columns: columns,
    rows: rows,
  );
}
