import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../console/console_launch.dart';
import '../../core/model/settings.dart';
import '../../core/model/window_values.dart';
import '../../core/platform/places.dart';
import 'consent.dart';
import 'owner_only.dart';
import 'run_journal.dart';
import 'run_log.dart';

/// Where an agent's runs are kept: beside the helper's own directories, in a
/// folder only the owner can open. The agent does not choose it.
String runsDirectoryPath({
  Map<String, String>? environment,
  PlacesSystem? system,
}) => Places.of(environment: environment, system: system).runs;

/// Starts a process. `Process.start` in the window, a double in the tests.
typedef RunSpawner = Future<Process> Function(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Map<String, String> environment,
});

/// The environment a run gets: the console's, with the `PATH` the owner's
/// login shell has.
///
/// Launched from the Dock, the application has the system's short `PATH`, and
/// a bare `node` the agent names is one the owner's shell finds — in
/// `/opt/homebrew/bin`, or wherever his profile puts it. The consoles do not
/// need this: their shell reads his profile itself. A run has no shell, so the
/// profile is asked once, and only its absolute folders are kept: `~/bin` and
/// a relative one mean nothing to a process started without a shell. A shell
/// that says nothing leaves the console's `PATH`.
///
/// The shell is asked as a terminal starts it ([askAsTerminal]), so the
/// folders `.zshrc` adds are there too.
Future<Map<String, String>> runEnvironment({
  required Map<String, String> console,
  required String shell,
  LoginShell ask = askLoginShell,
  Duration patience = const Duration(seconds: 5),
}) async {
  final said = await askAsTerminal(
    shell,
    value: r'"$PATH"',
    login: r'printf "%s\n" "$PATH"',
    patience: patience,
    ask: ask,
  );
  final folders = [
    for (final folder in (said ?? '').split(':'))
      if (folder.startsWith('/')) folder,
  ];
  return {...console, if (folders.isNotEmpty) 'PATH': folders.join(':')};
}

/// The window's spawner: the command with the environment it is given, and
/// nothing the application was started with.
///
/// A bare name — `node`, `flutter` — is looked up on the `PATH` of
/// [environment], not on the application's own: the test with a tool on no
/// other `PATH` holds it to that.
Future<Process> spawnRun(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Map<String, String> environment,
}) async => Process.start(
  await _onPathOf(
    executable,
    arguments,
    environment: environment,
    workingDirectory: workingDirectory,
  ),
  arguments,
  workingDirectory: workingDirectory,
  environment: environment,
  includeParentEnvironment: false,
);

/// Where the shell would find [executable]: the first file on the `PATH` of
/// [environment] that may be run, or [executable] itself when it holds a
/// slash. Throws the [ProcessException] `Process.start` would when there is
/// none.
///
/// `Process.start` no longer does this itself. Until Dart 3.14 the child set
/// its environment and then called `execvp`, which searched the `PATH` it had
/// been given; since then it is `posix_spawnp`, which searches the caller's —
/// the window's, launchd's, holding none of the tools the owner installed. And
/// a name missing from the given `PATH` but present on the window's would
/// have been found there, so this does not hand a bare name on.
///
/// As `execvp` reads it: an empty entry is the current folder, a relative one
/// is taken from [workingDirectory], and with no `PATH` at all the search is
/// `/usr/bin:/bin`.
Future<String> _onPathOf(
  String executable,
  List<String> arguments, {
  required Map<String, String> environment,
  required String workingDirectory,
}) async {
  if (executable.contains('/')) return executable;
  final path = environment['PATH'] ?? '/usr/bin:/bin';
  for (final entry in path.split(':')) {
    final folder = switch (entry) {
      '' => workingDirectory,
      _ when entry.startsWith('/') => entry,
      _ => '$workingDirectory/$entry',
    };
    final candidate = '$folder/$executable';
    final stat = await FileStat.stat(candidate);
    if (stat.type == FileSystemEntityType.file && stat.mode & 0x49 != 0) {
      return candidate;
    }
  }
  throw ProcessException(executable, arguments, 'No such file or directory', 2);
}

/// A command an agent asks the window to run, as the helper hands it over.
final class RunAsk {
  const RunAsk({
    required this.sessionId,
    required this.sessionName,
    required this.sessionCwd,
    required this.argv,
    required this.cwd,
    required this.reason,
  });

  /// Reads the arguments of the window call `run`. Throws [FormatException]
  /// for anything else: the helper checked the shape already, so a call that
  /// does not read is two sides built apart, not an agent to argue with.
  factory RunAsk.fromCall(Map<String, Object?> arguments) {
    // Only the program may not be empty, as the helper has it: an empty
    // argument is a word a command may need, `git commit -m ''` for one.
    final argv = switch (arguments['argv']) {
      final List<Object?> words when words.isNotEmpty => [
        for (final (index, word) in words.indexed)
          if (word is String && (index > 0 || word.isNotEmpty))
            word
          else
            throw FormatException('a run with argv word $word'),
      ],
      final other => throw FormatException('a run with argv $other'),
    };
    final cwd = switch (arguments['cwd']) {
      final String path when path.startsWith('/') => path,
      final other => throw FormatException('a run with cwd $other'),
    };
    final reason = switch (arguments['reason']) {
      final String text => text,
      final other => throw FormatException('a run with reason $other'),
    };
    final session = switch (arguments['session']) {
      {'id': final String id} && final Map<String, Object?> map => (
        id: id,
        name: map['name'] is String ? map['name']! as String : null,
        cwd: map['cwd'] is String ? map['cwd']! as String : null,
      ),
      final other => throw FormatException('a run with session $other'),
    };
    return RunAsk(
      sessionId: session.id,
      sessionName: session.name,
      sessionCwd: session.cwd,
      argv: argv,
      cwd: cwd,
      reason: reason,
    );
  }

  /// The session's id as the snapshot carries it: `AgentSession.id`.
  final String sessionId;
  final String? sessionName;

  /// `~/…`, as the snapshot writes folders.
  final String? sessionCwd;
  final List<String> argv;

  /// Absolute.
  final String cwd;
  final String reason;
}

/// A run the window will not take, told to the agent by [code] — a word the
/// helper does not pass through, so the agent hears `request_failed`.
final class RunRefusal implements Exception {
  const RunRefusal._(this.code, this.reason);

  /// The session already has [RunBook.maxWaitingPerSession] runs waiting for
  /// the owner, or all sessions together [RunBook.maxWaiting], and this one
  /// is none of them.
  static const tooManyWaiting = RunRefusal._(
    'too_many_waiting',
    'as many runs already wait for the owner as may',
  );

  final String code;
  final String reason;

  @override
  String toString() => 'RunRefusal($code): $reason';
}

/// The commands agents ask the window to run: whether each may, starting the
/// ones that may, watching them to their end, and stopping them when asked.
///
/// Only the window starts them — never the helper. The helper is a daemon of
/// the system's, and what a command needs (the local network, the owner's
/// folders) macOS lends the application the owner opened.
///
/// An answer is never waited for here: an agent hears `awaiting_owner` at
/// once and asks again, because the helper gives the window five seconds and
/// the owner may be away for an hour. A run the owner allows starts by itself.
final class RunBook extends ChangeNotifier {
  RunBook({
    required this._journal,
    required this._consent,
    required this._spawn,
    required this._environment,
    DateTime Function()? now,
    void Function(String line)? note,
    this._values = WindowValues.defaults,
    this._drainPatience = const Duration(seconds: 2),
    this._logHead = RunLog.defaultHead,
    this._logTail = RunLog.defaultTail,
  }) : _now = now ?? DateTime.now,
       _note = note ?? _quiet {
    unawaited(
      _environment.then<void>(
        (_) => _environmentIn = true,
        onError: (Object _, StackTrace _) => _environmentIn = true,
      ),
    );
  }

  /// The window's numbers in force, asked each time.
  final WindowValues Function() _values;

  final RunJournal _journal;
  final Consent _consent;
  final RunSpawner _spawn;

  /// See [runEnvironment]: asked once at startup, and a run started before
  /// the answer is in waits for it.
  final Future<Map<String, String>> _environment;
  final DateTime Function() _now;

  /// The console's journal, where what cannot be told to the agent is told.
  final void Function(String line) _note;

  /// How long the output may go on after the command has ended: a child it
  /// left behind can hold the pipes open for ever, and the run is over all
  /// the same.
  final Duration _drainPatience;

  /// The ceiling of one run's log: see [RunLog].
  final int _logHead;
  final int _logTail;

  static void _quiet(String _) {}

  final Map<String, Process> _processes = {};

  /// Runs between the owner's yes and their process: not waiting any more,
  /// not running yet. A stop of one waits for the start to finish.
  final Map<String, Future<RunRecord>> _starting = {};

  /// Starting runs stopped before their process was there: the start sees
  /// it and spawns nothing.
  final Set<String> _stoppedBeforeStart = {};

  /// Whether [_environment] has answered, so a start need not wait for it.
  bool _environmentIn = false;

  /// Starts and watches under way, each until it has ended however it
  /// ended: what [settled] waits for besides the journal.
  final Set<Future<void>> _working = {};

  final _random = math.Random.secure();
  bool _disposed = false;

  /// Newest first, as the journal keeps them.
  List<RunRecord> get records => _journal.records;

  /// The session of each run going now, by the run's own process.
  Map<int, String> get sessionsByPid => {
    for (final MapEntry(key: runId, value: process) in _processes.entries)
      process.pid: ?_journal.find(runId)?.sessionId,
  };

  /// The runs waiting for the owner, in the order they were asked.
  List<RunRecord> get pending => [
    for (final record in _journal.records.reversed)
      if (record.status == RunStatus.awaitingOwner &&
          !_starting.containsKey(record.runId))
        record,
  ];

  RunRecord? describe(String runId) => _journal.find(runId);

  /// How many runs one session may have waiting for the owner at once.
  ///
  /// An agent that asks again while the owner is away — after a timeout, a
  /// misread `awaiting_owner`, or in a loop — would otherwise pile up runs
  /// the journal may not push out, and one «allow» would start them all.
  /// Three leaves room for a session that genuinely needs a few commands.
  int get maxWaitingPerSession => _values()[WindowNumber.asksOfSession];

  /// How many runs all sessions together may have waiting for the owner.
  ///
  /// [maxWaitingPerSession] holds one session, but every new session brings
  /// three more, and the journal keeps waiting runs past its limit. Twelve is
  /// four sessions at their limit.
  int get maxWaiting => _values()[WindowNumber.asksOfAll];

  /// How long the same command asked again is the run already started, while
  /// that run lasts.
  ///
  /// The helper gives the window five seconds to answer a run, and a window
  /// that stalled past them answered `app_timeout` for a run it had started:
  /// the agent asked again and the command ran twice. Thirty seconds covers
  /// the stall and the agent's retry; past them, or once the first has ended,
  /// the same command is a run of its own. The owner's choice of 2026-10-21.
  static const sameRunWithin = Duration(seconds: 30);

  /// Throws [RunRefusal.tooManyWaiting] for one more different command from
  /// a session whose [maxWaitingPerSession] still wait, or for any new one once
  /// [maxWaiting] wait in all; the same command asked again while it
  /// waits is the run already waiting, and nothing new is written. So is one
  /// asked again within [sameRunWithin] of a run of it that still goes.
  Future<RunRecord> ask(RunAsk ask) async {
    if (_consent.answerFor(ask.sessionId) == null) {
      final allWaiting = pending;
      final waiting = [
        for (final record in allWaiting)
          if (record.sessionId == ask.sessionId) record,
      ];
      for (final record in waiting) {
        if (record.cwd == ask.cwd && listEquals(record.argv, ask.argv)) {
          return record;
        }
      }
      if (waiting.length >= maxWaitingPerSession ||
          allWaiting.length >= maxWaiting) {
        throw RunRefusal.tooManyWaiting;
      }
    }
    final askedAt = _now().toUtc();
    final runId = _newRunId(askedAt);
    final asked = RunRecord(
      runId: runId,
      sessionId: ask.sessionId,
      sessionName: ask.sessionName,
      sessionCwd: ask.sessionCwd,
      cwd: ask.cwd,
      argv: List.unmodifiable(ask.argv),
      reason: ask.reason,
      status: RunStatus.awaitingOwner,
      outputPath: '${_journal.directory.path}/$runId.log',
      askedAt: askedAt,
    );
    switch (_consent.answerFor(ask.sessionId)) {
      case null:
        await _keep(asked);
        return asked;
      case ConsentAnswer.deny:
        final denied = asked.copyWith(
          status: RunStatus.denied,
          endedAt: askedAt,
        );
        await _keep(denied);
        return denied;
      case ConsentAnswer.allow:
        final started = _startedAgain(ask, askedAt);
        if (started != null) return started;
        if (_environmentIn) return _start(asked);
        // The helper gives this answer five seconds, and the owner's login
        // shell may take as long to say his PATH. The run is allowed, so it is
        // told as running, and it starts — or fails to — once the PATH is in.
        final allowed = asked.copyWith(status: RunStatus.running);
        final kept = _keep(allowed);
        unawaited(_start(allowed));
        await kept;
        return allowed;
    }
  }

  /// A run of [ask]'s command from its session in its folder asked within
  /// [sameRunWithin] before [askedAt] that still goes, or null.
  ///
  /// Only under an answer of allow, where the helper's timeout can follow a
  /// start: under «ask» the window answers at once, and a run still going
  /// after a refusal says nothing of what was asked now.
  RunRecord? _startedAgain(RunAsk ask, DateTime askedAt) {
    final since = askedAt.subtract(sameRunWithin);
    for (final record in _journal.records) {
      if (record.status == RunStatus.running &&
          record.askedAt.isAfter(since) &&
          record.sessionId == ask.sessionId &&
          record.cwd == ask.cwd &&
          listEquals(record.argv, ask.argv)) {
        return record;
      }
    }
    return null;
  }

  /// The owner's answer for [sessionId]: every run it waits with is started
  /// or denied, and its next ones are not asked about while the session
  /// lasts. The setting is not touched: «for all sessions» is the plaque's to
  /// write.
  Future<void> settle(String sessionId, {required bool allow}) async {
    _consent.answer(sessionId, allow: allow);
    await _decide([
      for (final record in pending)
        if (record.sessionId == sessionId) record,
    ], allow: allow);
  }

  /// The owner's setting, as the snapshot carries it: under «always allow»
  /// or «always deny» every run still waiting is started or denied, whoever
  /// asked. The setting is his word for these too, whether he ticked it on
  /// the plaque or chose it on the settings page, and a plaque left asking
  /// after it would ask what he has answered.
  ///
  /// No session is answered by it: the setting is not an answer to each, and
  /// back under «ask» they are asked again. Told on every snapshot, so a
  /// window that opened under the setting settles what it finds as well.
  Future<void> followPolicy(AgentRunPolicy policy) async {
    final allow = switch (policy) {
      AgentRunPolicy.ask => null,
      AgentRunPolicy.allow => true,
      AgentRunPolicy.deny => false,
    };
    if (allow == null) return;
    final waiting = pending;
    if (waiting.isEmpty) return;
    await _decide(waiting, allow: allow);
  }

  Future<void> _decide(List<RunRecord> waiting, {required bool allow}) async {
    if (allow) {
      // All marked as starting before any of them is waited for, so a second
      // answer arriving meanwhile finds nothing left to start.
      final starts = [for (final record in waiting) _start(record)];
      for (final start in starts) {
        await start;
      }
    } else {
      // All written before any of them is waited for, so a stop arriving
      // meanwhile finds them denied rather than being written over.
      final endedAt = _now().toUtc();
      final denials = [
        for (final record in waiting)
          _keep(record.copyWith(status: RunStatus.denied, endedAt: endedAt)),
      ];
      for (final denial in denials) {
        await denial;
      }
    }
  }

  /// A run still waiting is withdrawn; a running one is sent `SIGTERM` and is
  /// `stopped` from now on, whatever its exit says. Null for a run nobody
  /// knows.
  Future<RunRecord?> stop(String runId) async {
    final starting = _starting[runId];
    if (starting != null) {
      // Still waiting for the PATH, or for its folder and log: it is not
      // started at all, rather than started and sent SIGTERM at once.
      _stoppedBeforeStart.add(runId);
      await starting;
    }
    final record = _journal.find(runId);
    if (record == null) return null;
    switch (record.status) {
      case RunStatus.awaitingOwner:
        final withdrawn = record.copyWith(
          status: RunStatus.withdrawn,
          endedAt: _now().toUtc(),
          message: 'Stopped before the owner answered.',
        );
        await _keep(withdrawn);
        return withdrawn;
      case RunStatus.running:
        _processes[runId]?.kill();
        final stopped = record.copyWith(status: RunStatus.stopped);
        await _keep(stopped);
        return stopped;
      default:
        return record;
    }
  }

  /// Withdraws what the sessions no longer in [liveSessionIds] wait with, and
  /// forgets their answers: nobody is left to tell, and a session that comes
  /// back is a new one to ask about.
  void sessionsLeft(Set<String> liveSessionIds) {
    final gone = [
      for (final record in pending)
        if (!liveSessionIds.contains(record.sessionId)) record,
    ];
    final endedAt = _now().toUtc();
    for (final record in gone) {
      unawaited(
        _keep(
          record.copyWith(
            status: RunStatus.withdrawn,
            endedAt: endedAt,
            message: 'The session ended before the owner answered.',
          ),
        ),
      );
    }
    final forgotten = [
      for (final sessionId in _consent.answered)
        if (!liveSessionIds.contains(sessionId)) sessionId,
    ];
    forgotten.forEach(_consent.forget);
  }

  /// Told at once: the run has left [pending] the moment it is marked as
  /// starting, and its first write may wait seconds for the PATH. A plaque
  /// left up meanwhile would take a second answer for a session already
  /// answered.
  ///
  /// The record says `running` from this moment, before the first await. An
  /// agent that asks about the run hears `awaiting_owner` as «tell the owner
  /// and wait», and the owner has answered. Nor is the journal left saying
  /// so: a window that quit between the answer and the spawn would find the
  /// run withdrawn «before the owner answered». As `running` it is `lost`,
  /// which is the safe word for a command that may or may not have started.
  Future<RunRecord> _start(RunRecord record) {
    final marked = record.status == RunStatus.running
        ? record
        : record.copyWith(status: RunStatus.running);
    if (!identical(marked, record)) unawaited(_keep(marked));
    final starting = _launch(marked);
    _track(starting);
    _starting[record.runId] = starting;
    _tell();
    return starting.whenComplete(() {
      _starting.remove(record.runId);
      _stoppedBeforeStart.remove(record.runId);
      _tell();
    });
  }

  /// Keeps [work] in [_working] until it ends. Its failure is still its
  /// caller's to hear: only a quiet copy is kept here.
  void _track(Future<Object?> work) {
    final quiet = work.then<void>((_) {}, onError: (Object _) {});
    _working.add(quiet);
    unawaited(quiet.whenComplete(() => _working.remove(quiet)));
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  Future<RunRecord> _launch(RunRecord record) async {
    Future<RunRecord> failed(String why) async {
      final failure = record.copyWith(
        status: RunStatus.spawnFailed,
        endedAt: _now().toUtc(),
        message: why,
      );
      await _keep(failure);
      return failure;
    }

    final command = record.argv.first;
    final bool folderThere;
    try {
      folderThere = await Directory(record.cwd).exists();
    } on FileSystemException catch (error) {
      return failed(
        'The folder ${record.cwd} cannot be read: ${error.message}',
      );
    }
    if (!folderThere) return failed('There is no folder ${record.cwd}.');
    final RunLog log;
    try {
      log = await _openLog(record.outputPath);
    } on Object catch (error) {
      return failed('The output cannot be written: $error');
    }
    final environment = await _environment;
    if (_stoppedBeforeStart.contains(record.runId)) {
      await log.close();
      final stopped = record.copyWith(
        status: RunStatus.stopped,
        endedAt: _now().toUtc(),
        message: 'Stopped before it started.',
      );
      await _keep(stopped);
      return stopped;
    }
    final Process process;
    try {
      process = await _spawn(
        command,
        record.argv.sublist(1),
        workingDirectory: record.cwd,
        environment: environment,
      );
    } on ProcessException catch (error) {
      await log.close();
      return failed('$command did not start: ${error.message}');
    } on Object catch (error) {
      await log.close();
      return failed('$command did not start: $error');
    }
    // Nothing is ever written to it, and a command that reads its input would
    // otherwise wait for the owner to type into a pipe nobody can see.
    unawaited(process.stdin.close().onError((_, _) {}));
    _processes[record.runId] = process;
    // Not pushed out of the journal while it lives, even once it is stopped.
    _journal.hold(record.runId);
    final running = record.copyWith(
      status: RunStatus.running,
      startedAt: _now().toUtc(),
    );
    final kept = _keep(running);
    final watching = _watch(record.runId, process, log);
    _track(watching);
    unawaited(watching);
    await kept;
    return running;
  }

  /// Made empty and the owner's alone before a byte of output lands in it.
  Future<RunLog> _openLog(String path) async {
    await keepOwnerOnlyDirectory(_journal.directory);
    await File(path).writeAsBytes(const [], flush: true);
    await keepOwnerOnly(ownerOnlyFileMode, path);
    return RunLog.open(path, head: _logHead, tail: _logTail, note: _note);
  }

  /// Both streams into the one log as they come, and the end into the
  /// journal. A run stopped stays `stopped`: the exit only adds its code.
  Future<void> _watch(String runId, Process process, RunLog log) async {
    final subscriptions = <StreamSubscription<List<int>>>[];
    final drained = <Future<void>>[];
    for (final stream in [process.stdout, process.stderr]) {
      final done = Completer<void>();
      subscriptions.add(
        stream.listen(
          log.add,
          onError: (Object _) {},
          onDone: done.complete,
          cancelOnError: false,
        ),
      );
      drained.add(done.future);
    }
    final code = await process.exitCode;
    try {
      await Future.wait(drained).timeout(_drainPatience);
    } on TimeoutException {
      for (final subscription in subscriptions) {
        unawaited(subscription.cancel());
      }
    }
    await log.close();
    _processes.remove(runId);
    _journal.release(runId);
    final current = _journal.find(runId);
    if (current == null) return;
    await _keep(
      current.copyWith(
        status: current.status == RunStatus.stopped
            ? RunStatus.stopped
            : RunStatus.exited,
        exitCode: code,
        endedAt: _now().toUtc(),
      ),
    );
  }

  /// Into the journal, and told to whoever listens. A journal that cannot be
  /// written is said in the console: the run is told as it is all the same.
  Future<void> _keep(RunRecord record) async {
    final written = _journal.put(record);
    _tell();
    try {
      await written;
    } on Object catch (error) {
      _note('agent runs: the journal was not written: $error');
    }
  }

  /// `run-20261019T110000123Z-1a2b3c4d`: the moment, for a reader of the
  /// folder, and a random tail, so two runs in one millisecond are two. The
  /// shape is the one the helper checks every identifier by.
  String _newRunId(DateTime at) {
    String pad(int value, int width) => value.toString().padLeft(width, '0');
    final stamp =
        '${pad(at.year, 4)}${pad(at.month, 2)}${pad(at.day, 2)}'
        'T${pad(at.hour, 2)}${pad(at.minute, 2)}${pad(at.second, 2)}'
        '${pad(at.millisecond, 3)}Z';
    while (true) {
      final tail = _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
      final id = 'run-$stamp-$tail';
      if (_journal.find(id) == null) return id;
    }
  }

  /// Completes once nothing the book has begun is under way: no start, no
  /// watch of a process, no write of the journal.
  ///
  /// A start runs `chmod` and the command, a run's end writes the journal
  /// with `chmod`, and none of it is awaited by whoever asked: the owner's
  /// policy, a session that left. Whoever is about to end the process — a
  /// test file, above all — waits for this first: a process killed in the
  /// middle of a `fork` leaves the child waiting for ever for a word from it.
  /// A run whose command does not end keeps this from completing.
  Future<void> get settled async {
    do {
      while (_working.isNotEmpty) {
        await Future.wait([..._working]);
      }
      await _journal.settled;
    } while (_working.isNotEmpty);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
