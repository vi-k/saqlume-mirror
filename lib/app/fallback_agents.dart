import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../console/console_launch.dart';
import '../core/model/agent_session.dart';
import '../core/platform/places.dart';

/// One background job from `claude agents --json --all`, as the block of
/// agents shows it while no helper has said anything at all.
///
/// Read without `waitingFor`: that is the conversation's own text, and the
/// app reads no conversation. The terminal sessions and the signs the helper
/// works out are not in Claude Code's list either; a name, a folder and a
/// word are.
@immutable
final class FallbackAgent {
  const FallbackAgent({
    required this.job,
    required this.folder,
    this.name,
    required this.state,
  });

  /// The job's directory, the name `claude attach` takes. Always of the
  /// right shape: a press puts it on a command line.
  final String job;

  /// Where the conversation works, with the owner's home written `~`, as the
  /// helper writes a session's.
  final String folder;
  final String? name;

  /// Claude Code's word about the turn, as it spelled it: `working`,
  /// `blocked`, `done`, `failed`. Empty when what it spelled is not a word.
  final String state;

  /// The row it stands as in the block of agents: a job and a folder, and no
  /// terminal, so a press opens its console. The state is one this build has
  /// no case for, so the mark column claims nothing the helper did not say;
  /// the word is the block's to give.
  AgentSession get asRow => AgentSession(
    id: 'fallback-claude-$job',
    vendor: AgentVendor.claude,
    state: AgentSessionState.unknown,
    stateName: state,
    cwdBasename:
        folder.split('/').where((part) => part.isNotEmpty).lastOrNull ?? folder,
    cwd: folder,
    name: name,
    jobId: job,
  );

  @override
  bool operator ==(Object other) =>
      other is FallbackAgent &&
      other.job == job &&
      other.folder == folder &&
      other.name == name &&
      other.state == state;

  @override
  int get hashCode => Object.hash(job, folder, name, state);
}

/// The background jobs in [json], the output of `claude agents --json
/// --all`: entries of kind `background` with a job id of the right shape,
/// and of each only `cwd`, `id`, `name` and `state`. Anything else, and
/// anything unreadable, is dropped — the output is another program's, and
/// the id reaches a command line.
List<FallbackAgent> parseFallbackAgents(String json, {required String home}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return const [];
  }
  if (decoded is! List) return const [];
  return [for (final entry in decoded) ?_fallbackAgent(entry, home: home)];
}

FallbackAgent? _fallbackAgent(Object? entry, {required String home}) {
  if (entry is! Map) return null;
  // An interactive session is a terminal's, and its row is the helper's to
  // draw: the list stands in only for what has no terminal.
  if (entry['kind'] != 'background') return null;
  final id = entry['id'];
  if (id is! String || !isJobName(id)) return null;
  final folder = _folderOf(entry['cwd'], home: home);
  if (folder == null) return null;
  final name = entry['name'];
  final state = entry['state'];
  return FallbackAgent(
    job: id,
    folder: folder,
    name: name is String && name.isNotEmpty && !_control.hasMatch(name)
        ? name
        : null,
    state: state is String && _stateWord.hasMatch(state) ? state : '',
  );
}

/// A control character, which no name or folder the panel draws may carry.
final _control = RegExp(r'[\x00-\x1f\x7f]');

/// What Claude Code's words about a turn look like; nothing else is kept.
final _stateWord = RegExp(r'^[a-z_]{1,32}$');

/// An absolute folder, or one already under `~`, the home written `~`.
String? _folderOf(Object? cwd, {required String home}) {
  if (cwd is! String ||
      cwd.isEmpty ||
      cwd.length > 4096 ||
      _control.hasMatch(cwd)) {
    return null;
  }
  if (home.isNotEmpty && (cwd == home || cwd.startsWith('$home/'))) {
    return '~${cwd.substring(home.length)}';
  }
  if (cwd == '~' || cwd.startsWith('~/') || cwd.startsWith('/')) return cwd;
  return null;
}

/// The stand-in list of [system]: on Linux none (task 111, design §3).
/// There the helper shows the window its own rows alone (`outward()`), and
/// `claude agents --all` would bring back the other jobs past it.
FallbackAgents? fallbackAgentsOn(
  PlacesSystem system, {
  required Future<String?> Function() ask,
  required String home,
}) => switch (system) {
  PlacesSystem.linux => null,
  PlacesSystem.macos => FallbackAgents(ask: ask, home: home),
};

/// Claude Code's own list of its background jobs, for the block of agents
/// while the window has no snapshot at all and the helper does not answer: a
/// cold start without the helper otherwise shows no rows.
///
/// Asked every [_every] while [resume]d, and only then. Stops for good at the
/// first snapshot: the helper says all this says and more, and once it has
/// spoken, its last rows outlive it.
final class FallbackAgents extends ChangeNotifier {
  FallbackAgents({
    required this._ask,
    required this._home,
    this._every = const Duration(seconds: 5),
  });

  /// `claude agents --json --all`, or nothing when it could not be asked.
  final Future<String?> Function() _ask;
  final String _home;
  final Duration _every;

  /// The jobs Claude Code named last: empty before it has, and for good once
  /// the helper has spoken.
  List<FallbackAgent> get agents => _agents;
  List<FallbackAgent> _agents = const [];

  /// Whether the first snapshot has come, and nothing will be asked again.
  bool get isRetired => _retired;
  var _retired = false;

  Timer? _beat;
  var _asking = false;
  var _disposed = false;

  /// The helper does not answer: ask now, and every [_every] after.
  void resume() {
    if (_retired || _disposed || _beat != null) return;
    _beat = Timer.periodic(_every, (_) => unawaited(_askOnce()));
    unawaited(_askOnce());
  }

  /// The helper answers, with no snapshot yet: nothing more is asked, and the
  /// rows stay until the snapshot takes their place.
  void pause() {
    _beat?.cancel();
    _beat = null;
  }

  /// The first snapshot: never ask again, and stand in for nothing.
  void retire() {
    if (_retired) return;
    _retired = true;
    pause();
    if (_agents.isEmpty) return;
    _agents = const [];
    notifyListeners();
  }

  Future<void> _askOnce() async {
    // One question at a time: an answer slower than the beat must not leave
    // two `claude` processes reading the same files.
    if (_asking) return;
    _asking = true;
    try {
      final answer = await _ask();
      if (_retired || _disposed || answer == null) return;
      final agents = parseFallbackAgents(answer, home: _home);
      if (listEquals(agents, _agents)) return;
      _agents = agents;
      notifyListeners();
    } on Object {
      // Asked again on the next beat; the rows already shown stay, as a
      // snapshot's do when the helper goes.
    } finally {
      _asking = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    pause();
    super.dispose();
  }
}

/// Runs `claude agents --json --all` the way a console runs `claude attach`:
/// by its full path, in the owner's home, with the environment a terminal of
/// their own would give it, and no shell in between.
///
/// Its output, or nothing when there is no `claude`, it could not start, it
/// failed, or it took longer than [patience]. It reads only files and needs
/// no terminal: 0.16 s, measured for the design.
Future<String?> askClaudeAgents({
  required Future<String?> Function() claude,
  required Map<String, String> environment,
  required String home,
  Duration patience = const Duration(seconds: 5),
}) async {
  final executable = await claude();
  if (executable == null) return null;
  final Process process;
  try {
    process = await Process.start(
      executable,
      const ['agents', '--json', '--all'],
      workingDirectory: home,
      environment: environment,
      includeParentEnvironment: false,
    );
  } on ProcessException {
    return null;
  }
  unawaited(process.stdin.close());
  unawaited(process.stderr.drain<void>());
  final output = process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  try {
    final code = await process.exitCode.timeout(patience);
    final text = await output;
    return code == 0 ? text : null;
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    return null;
  }
}
