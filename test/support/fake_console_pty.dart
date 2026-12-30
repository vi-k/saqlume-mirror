import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_pty2/flutter_pty2.dart';
import 'package:saqlume/console/bottom_terminal.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/console_pty.dart';
import 'package:saqlume/console/console_session.dart';
import 'package:saqlume/console/job_removal.dart';
import 'package:saqlume/console/project_history.dart';
import 'package:saqlume/console/saqlume_run_bin.dart';
import 'package:saqlume/console/sent_prompts.dart';
import 'package:saqlume/console/shell_place.dart';
import 'package:saqlume/core/model/window_values.dart';

/// A pty with no program behind it: what reaches it is kept, and what comes
/// out of it is only what a case says.
final class FakeConsolePty implements ConsolePty {
  FakeConsolePty({
    required this.pid,
    this.spawn,
    this.leavesOnWrite = const {},
    this.leavesOnSignal = const {},
  });

  @override
  final int pid;

  /// What the pty was made for, when the world made it.
  final ConsoleSpawn? spawn;

  /// What the viewer leaves on when it is written, as `claude attach` leaves
  /// on Ctrl+Z: e.g. `{'\x1a'}`.
  final Set<String> leavesOnWrite;

  /// What it leaves on when signalled: e.g. `{ConsoleSignal.hangUp}`.
  final Set<ConsoleSignal> leavesOnSignal;

  final List<String> written = [];

  /// What runs in the pty answering what is written, as codex runs its
  /// editor on Ctrl-G.
  void Function(String text)? onWrite;

  final List<ConsoleSignal> signals = [];
  final List<({int columns, int rows})> sizes = [];

  // Made on first use rather than with the pty: a case may build its world
  // outside `fakeAsync`, and a stream or a completer made outside the zone
  // delivers on the real event loop, which a fake clock never turns.
  late final _output = StreamController<String>();
  late final _exit = Completer<void>();
  var _hasExited = false;
  int? _exitCode;
  int? _exitSignal;

  @override
  Stream<String> get text => _output.stream;

  @override
  bool get hasExited => _hasExited;

  /// Whether a console still reads what the pty says.
  bool get isRead => _output.hasListener;

  @override
  Future<void> get exited => _exit.future;

  @override
  int? get exitCode => _exitCode;

  @override
  int? get exitSignal => _exitSignal;

  @override
  void write(String text) {
    if (_hasExited) return;
    written.add(text);
    onWrite?.call(text);
    if (leavesOnWrite.contains(text)) leave();
  }

  @override
  void resize(int columns, int rows) {
    if (_hasExited) return;
    sizes.add((columns: columns, rows: rows));
  }

  /// A signal asked for after the viewer left fails the case: the real pty
  /// drops it, but a console that asks has lost track of its viewer, and the
  /// pid it would aim at may be another process's by now.
  @override
  void signal(ConsoleSignal signal) {
    if (_hasExited) {
      throw StateError('$signal for pid $pid, which has exited');
    }
    signals.add(signal);
    if (leavesOnSignal.contains(signal)) leave();
  }

  /// Its own bytes, never a real program's.
  void say(String text) => _output.add(text);

  /// The viewer exits by itself: with [code], or by [signal] when one is
  /// named; a null [code] and no signal is an exit that could not be read.
  /// [endsOutput] false keeps the output going, as a service the program
  /// started can keep the pty open after it; [endOutput] ends it.
  void leave({int? code = 0, int? signal, bool endsOutput = true}) {
    if (_hasExited) return;
    _hasExited = true;
    _exitCode = signal == null ? code : null;
    _exitSignal = signal;
    _exit.complete();
    if (endsOutput) endOutput();
  }

  /// Ends the output of a pty that left with `endsOutput: false`.
  void endOutput() {
    if (_output.isClosed) return;
    unawaited(_output.close());
  }
}

/// Everything a console asks of the world, kept for the case to look at.
final class FakeConsoleWorld {
  FakeConsoleWorld({this.claude = '/Users/owner/.local/bin/claude'});

  /// Null when claude is not found.
  String? claude;

  /// `Pty.spawn` throws.
  bool spawnThrows = false;

  /// How long making a pty takes; nothing by default.
  Duration spawnTakes = Duration.zero;

  /// For the ptys made from now on.
  Set<String> leavesOnWrite = {};
  Set<ConsoleSignal> leavesOnSignal = {};

  /// Every spawn asked for, those that threw included.
  final List<ConsoleSpawn> spawns = [];
  final List<FakeConsolePty> ptys = [];
  final List<String> journal = [];

  /// The pids the host was asked the terminal of, in order.
  final List<int> askedTerminals = [];

  /// pid → `ttys…`; pid 4242 + n is the n-th pty made, on ttys010 + n.
  Map<int, String> ttys = {
    for (var n = 0; n < 32; n++)
      4242 + n: 'ttys${(10 + n).toString().padLeft(3, '0')}',
  };

  /// job → folder.
  Map<String, String> folders = {};

  Brightness brightness = Brightness.light;

  /// What a launch asks for its theme of Claude Code, when set; by default
  /// there is none to ask, and a launch wears the user's own.
  Future<String?> Function(Brightness brightness)? claudeTheme;

  /// What a launch waits for Saqlume's server in Claude Code's list by, when
  /// set.
  Future<void> Function()? claudeServer;

  /// job → what `claude rm` comes to; removed for a job not named.
  Map<String, JobRemoval> removals = {};

  /// The jobs `claude rm` was asked for, in order.
  final List<String> removed = [];

  /// What every `claude rm` and `codex delete` waits for before it answers,
  /// when set: a viewer, or codex in its terminal, may end meanwhile.
  Future<void>? removalGate;

  /// job → what `claude stop` comes to; unloaded for a job not named.
  Map<String, JobUnload> unloads = {};

  /// The jobs `claude stop` was asked for, in order.
  final List<String> unloaded = [];

  /// thread → what `codex delete` comes to; deleted for a thread not named.
  Map<String, JobRemoval> threadRemovals = {};

  /// The threads `codex delete` was asked for, in order.
  final List<String> removedThreads = [];

  /// What every answer about a job's folder waits for, when set: a job's
  /// state read a while after its console is shown.
  Future<void>? folderGate;

  /// pid → the programs a bottom terminal's shell runs, as the host names
  /// them; a pid not named is a shell at its prompt.
  Map<int, List<String>> children = {};

  /// The owner's `$SHELL`, as the bottom terminals start it.
  String shell = '/bin/zsh';

  /// The pids the host was asked the children of, in order.
  final List<int> askedChildren = [];

  /// The pids whose children the host never answers.
  Set<int> silentChildren = {};

  /// pid → the folder a terminal's shell stands in, as the host reads it; a
  /// pid not named is one the host cannot name.
  Map<int, String> shellFolders = {};

  /// pid → the first argument of a console's viewer, as the host reads it;
  /// a pid not named is `claude attach` still on its job.
  Map<int, String?> viewerWords = {};

  /// The pids the host was asked the first argument of, in order.
  final List<int> askedViewers = [];

  /// The owner's home the consoles are told: a path no file is under,
  /// unless a case that reads Claude Code's files gives one of its own.
  String home = '/Users/owner';

  /// How often the consoles ask it; never by default, so a widget case is
  /// left no timer of theirs.
  Duration? viewerPoll;

  /// Where the bottom terminals keep their places: under the system's
  /// temporary directory, made by the first shell that starts. A case that
  /// starts one takes it away with [cleanUp].
  late final String shellRoot =
      '${Directory.systemTemp.path}/saqlume_fake_shells_${pid}_${_worlds++}';

  static var _worlds = 0;

  /// When the app the consoles made from now on started
  /// ([ShellRuntime.startedAt]); not known by default.
  DateTime? shellsStartedAt;

  /// Where the consoles tell the prompts they send ([ConsoleRuntime.sent]):
  /// a book of their own by default, none for the window's own.
  SentPrompts? sent = SentPrompts();

  /// The window's numbers the consoles go by ([ConsoleRuntime.values]).
  WindowValues values = const WindowValues();

  void cleanUp() {
    final root = Directory(shellRoot);
    if (root.existsSync()) root.deleteSync(recursive: true);
  }

  ConsoleRuntime runtime({DateTime Function()? clock}) => ConsoleRuntime(
    spawn: _spawn,
    claude: () async => claude,
    claudeShell: '/bin/zsh',
    terminalOf: (pid) async {
      askedTerminals.add(pid);
      return ttys[pid];
    },
    viewerWord: (pid) async {
      askedViewers.add(pid);
      return viewerWords.containsKey(pid) ? viewerWords[pid] : 'attach';
    },
    folderOf: (job) async {
      if (folderGate case final gate?) await gate;
      return folders[job];
    },
    note: journal.add,
    home: home,
    environment: const {'TERM': 'xterm-256color', 'HOME': '/Users/owner'},
    brightness: () => brightness,
    remove: (job) async {
      removed.add(job);
      if (removalGate case final gate?) await gate;
      return removals[job] ?? const JobRemoved();
    },
    unload: (job) async {
      unloaded.add(job);
      return unloads[job] ?? const JobUnloaded();
    },
    claudeTheme: claudeTheme,
    claudeServer: claudeServer,
    removeThread: (thread) async {
      removedThreads.add(thread);
      if (removalGate case final gate?) await gate;
      return threadRemovals[thread] ?? const JobRemoved();
    },
    sent: sent,
    shells: ShellRuntime(
      shell: shell,
      root: shellRoot,
      history: HistoryBook(root: shellRoot, values: () => values),
      environment: () => withSaqlumeRunBinKnown(
        () => shellEnvironment(
          home: '/Users/owner',
          user: 'owner',
          shell: '/bin/zsh',
          path: '/usr/bin:/bin',
          language: 'en_US.UTF-8',
          temporary: '/var/folders/xy/T/',
          runBin: saqlumeRunBin(home),
        ),
      ),
      children: (pid) async {
        askedChildren.add(pid);
        if (silentChildren.contains(pid)) {
          return Completer<List<String>?>().future;
        }
        return children[pid] ?? const [];
      },
      standsIn: (pid) async => shellFolders[pid],
      startedAt: shellsStartedAt,
    ),
    viewerPoll: viewerPoll,
    clock: clock ?? DateTime.now,
    values: () => values,
  );

  Future<ConsolePty> _spawn(ConsoleSpawn spawn) async {
    spawns.add(spawn);
    if (spawnTakes > Duration.zero) await Future<void>.delayed(spawnTakes);
    if (spawnThrows) throw const PtySpawnException('forkpty failed');
    final pty = FakeConsolePty(
      pid: 4242 + ptys.length,
      spawn: spawn,
      leavesOnWrite: {...leavesOnWrite},
      leavesOnSignal: {...leavesOnSignal},
    );
    ptys.add(pty);
    return pty;
  }
}
