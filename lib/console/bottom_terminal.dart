import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:xterm2/xterm.dart';

import '../core/model/window_values.dart';
import '../core/platform/host_commands.dart';
import 'console_palette.dart';
import 'console_pty.dart';
import 'console_session.dart';
import 'project_history.dart';
import 'routine_line.dart';
import 'shell_input.dart';
import 'shell_place.dart';
import 'terminal_screen.dart';

/// What a bottom terminal needs of the world beyond a console's.
final class ShellRuntime {
  const ShellRuntime({
    required this.shell,
    required this.root,
    required this.history,
    required this.environment,
    required this.children,
    this.standsIn = _nowhere,
    this.poll = const Duration(seconds: 2),
    this.startedAt,
  });

  static Future<String?> _nowhere(int pid) async => null;

  /// The owner's `$SHELL`, the system's default when it is not set
  /// (`HostCommands.shell`).
  final String shell;

  /// `Places.shellRoot`: the places live under its `shells/`, the jobs'
  /// histories under its `jobs/`.
  final String root;

  /// The projects' books, which every bottom terminal adds its shell's
  /// commands to.
  final HistoryBook history;

  /// `shellEnvironment(...)`: the shell's whole environment before its
  /// history's variable, built anew for every shell: `SAQLUME_RUN_BIN`
  /// comes once the helper has laid out its `saqlume-run`, which may be
  /// after the window started. A future where the path has to be waited
  /// for (`withSaqlumeRunBinKnown`).
  final FutureOr<Map<String, String>> Function() environment;

  /// `NativeControl.shellChildren`: what the shell under a pid runs, by name.
  final Future<List<String>?> Function(int pid) children;

  /// `NativeControl.shellFolder`: the folder the shell under a pid stands in.
  final Future<String?> Function(int pid) standsIn;

  /// How often a live shell is asked what it runs.
  final Duration poll;

  /// When the app started: a screen kept since was kept in this run, by a
  /// bottom terminal closed and opened again. Not known, every kept screen
  /// is the last run's.
  final DateTime? startedAt;
}

/// The faint first lines a bottom terminal can start under: [none] where
/// there is no history to give, [empty] while the job has no history of its
/// own, [kept] once it has. Each names the shortcut of the folder in the
/// Finder as well, where there is one; an empty line is not written.
typedef HistoryHints = ({String none, String empty, String kept});

sealed class BottomState {
  const BottomState();
}

/// Never started, or its shell exited: the next open starts a new one.
final class BottomIdle extends BottomState {
  const BottomIdle();
}

final class BottomStarting extends BottomState {
  const BottomStarting();
}

final class BottomLive extends BottomState {
  const BottomLive();
}

/// The shell did not start; the next open tries again.
final class BottomFailed extends BottomState {
  const BottomFailed();
}

/// The project's terminal under an agent's console: the owner's login shell
/// in the job's folder, on a pty of its own, with the folder's history.
///
/// It lives as long as its console: a shell that exits is started anew by the
/// next open, and one that runs a command holds the console against the
/// limit. What it runs is the kernel's answer, by name, asked every
/// [ShellRuntime.poll] and anew before anything that would end it.
///
/// A terminal of the window with no agent runs on the same engine, with a
/// history of its own ([own]) and [followsFolder]: see
/// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
final class BottomTerminal extends ChangeNotifier {
  BottomTerminal({
    required this.job,
    required ConsoleRuntime runtime,
    ShellHistory? own,
    this.followsFolder = false,
    this.journalWord = 'bottom',
    this.screenFile,
    this._asleep = false,
  }) : _runtime = runtime,
       _shells = runtime.shells,
       _own = own ?? jobShellHistory(runtime.shells.root, job) {
    terminal = Terminal(
      maxLines: runtime.values()[WindowNumber.scrollback],
      platform: HostCommands.current.terminalPlatform,
      onOutput: (data) {
        if (!(holdsKeys?.call(data) ?? false)) _send(data);
      },
      onResize: _resized,
      onColorQuery: _colourQuery,
      onColorSchemeQuery: _colourScheme,
      // As in the console: OSC 52 with `?` never reads the owner's clipboard
      // to whatever runs here.
      onClipboardQuery: (selector) => null,
      onPrivateOSC: _privateOsc,
      onSemanticPrompt: _prompted,
    );
  }

  /// The journal's name for it, its console's job.
  final String job;

  /// Whether the folder the shell stands in is asked with what it runs, and
  /// its commands go into the book of that folder rather than of the one it
  /// started in: a terminal named by where its shell is.
  final bool followsFolder;

  /// What its lines in the journal begin with.
  final String journalWord;

  /// The file its screen is kept in across the app's runs, when it keeps
  /// one: written a moment after the shell prints and as the app quits, read
  /// back above the first shell's prompt. The owner's word of 2026-10-22:
  /// «перезапуск окна потерял всё содержимое терминала».
  final String? screenFile;

  final ConsoleRuntime _runtime;
  final ShellRuntime _shells;
  final ShellHistory _own;

  late final Terminal terminal;

  /// Keep mouse selection local, but let applications receive the wheel:
  /// an alternate screen has no terminal scrollback to scroll instead.
  final controller = TerminalController(
    pointerInputs: const PointerInputs({PointerInput.scroll}),
  );

  BottomState get state => _state;
  BottomState _state = const BottomIdle();

  /// The folder its shell was started in; null before the first start.
  String? get folder => _folder;
  String? _folder;

  /// The folder the shell stands in, as the host last said when
  /// [followsFolder]; [folder] until it has said.
  String? get standsIn => _standsIn ?? _folder;
  String? _standsIn;

  /// The shell it starts, the owner's `$SHELL`: what a start that failed
  /// names.
  String get shell => _shells.shell;

  /// The owner's home, where a bare `cd` goes.
  String get home => _runtime.home;

  /// What the shell ran when it was last asked; empty at its prompt.
  List<String> get busy => _busy;
  List<String> _busy = const [];

  bool get isBusy => _busy.isNotEmpty;

  /// Whether its shell waits for the owner to come in before it starts: a
  /// terminal the window remembered from its last run, by the owner's word
  /// of 2026-10-22, «после перезапуска окна не запускать терминалы, пусть
  /// они висят в выгруженном состоянии до тех пор, пока пользователь
  /// не зайдёт в них». Coming in is showing it in the centre: [start] ends
  /// the wait.
  bool get asleep => _asleep;
  bool _asleep;

  /// Whether its screen holds something of the owner's that closing it
  /// loses: a command was run — its shell went from the line at the prompt
  /// to a command's output — or the screen of the last run was read back,
  /// or is there to be. A shell that marks nothing, another shell or one
  /// whose stubs did not take, cannot tell, and always does.
  bool get keepsOutput =>
      _ran ||
      _restored ||
      (_state is! BottomIdle && shellKindOf(shell) == ShellKind.other) ||
      (_folder == null && _keptBefore());
  var _ran = false;

  /// Whether the screen of the last run was read back into it.
  var _restored = false;

  bool _keptBefore() {
    final path = screenFile;
    if (path == null) return false;
    try {
      return File(path).lengthSync() > 0;
    } on FileSystemException {
      return false;
    }
  }

  /// The write of the screen a moment after the shell printed; see
  /// [keepScreen].
  Timer? _keeping;

  /// What the shell marked last; see [keepsOutput].
  TerminalSemanticPromptContent? _marked;

  /// The line the shell runs now, by its marks: from a command's start to
  /// its end, empty while the shell has not said which. A loop or a
  /// function of the shell's own has no child for the kernel to name, and
  /// this names it; see [readBusy].
  String? _running;

  /// When the live shell started; null before it has.
  DateTime? get openedAt => _openedAt;
  DateTime? _openedAt;

  /// When the command the shell runs now began, by its marks; null at its
  /// prompt, and with a shell that marks nothing.
  DateTime? get commandSince => _commandSince;
  DateTime? _commandSince;

  /// The command that ran last, by the marks of its start and end: what it
  /// was, as the shell said it — empty when it said nothing — its status
  /// when the shell marked one, and when it ended.
  ({String command, int? status, DateTime endedAt})? get lastCommand =>
      _lastCommand;
  ({String command, int? status, DateTime endedAt})? _lastCommand;

  /// The terminal its shell runs on, a name like `ttys041`, once the host
  /// has said; null while no shell runs. What a session's row names, so the
  /// window knows the agent it runs for its own (`whyNotOwn`).
  String? get tty => _tty;
  String? _tty;

  /// The process [tty] was opened with, while it runs.
  int? get ttyLeader => _tty == null ? null : _pty?.pid;

  ConsolePty? _pty;
  StreamSubscription<String>? _output;
  Timer? _poll;
  var _asking = false;
  var _leaving = false;
  var _quitting = false;
  Future<void>? _releasing;
  var _disposed = false;

  /// What the live shell's stubs sign their reports with: sixteen random
  /// bytes in hexadecimal, new at every start. A program that prints the
  /// report's OSC without it, `cat` of a file holding one say, adds nothing
  /// to the project's book.
  String? _token;

  /// The line at the prompt as the live shell last reported it with
  /// [inputOsc]; null while it reports none: bash never does, fish when it
  /// is asked.
  String? _line;

  /// The live shell's kind, by [shell] at its start.
  ShellKind? _kind;

  /// See [followInput].
  var _following = false;

  /// See [runAtPrompt].
  String? _toRun;

  /// What [start] waits for before the shell runs, set before it: codex is
  /// to find its settings whole (task 624). There is no line to type into
  /// till then, so the command that waits ([runAtPrompt]) wipes none of the
  /// owner's.
  Future<void>? startsAfter;

  /// The answer to [_askedLine], while fish has not given it.
  Completer<String>? _lineAsked;

  static final _random = Random.secure();

  static String _newToken() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  /// The projects' books this terminal's shell adds to.
  HistoryBook get history => _shells.history;

  /// The shell waits at its prompt for a line: it marked its prompt's end
  /// and nothing has begun since, and it runs nothing. A shell that marks
  /// nothing, another shell or one whose stubs did not take, never is.
  bool get atPrompt =>
      _state is BottomLive &&
      !isBusy &&
      terminal.semanticPromptState.content ==
          TerminalSemanticPromptContent.input;

  /// What is typed at the prompt; null when the shell is not at it. The line
  /// the shell reports when it reports one: on the screen a right prompt
  /// and a suggestion stand after it in the same marked cells.
  String? get input => atPrompt ? _line ?? readShellInput(terminal) : null;

  /// Whether [command] can take the place of the line: one of several lines
  /// only when the shell takes a bracketed paste, or its first newline would
  /// run what is above it.
  bool canReplaceWith(String command) =>
      !command.contains('\n') || terminal.bracketedPasteMode;

  /// The line at the prompt cleared, Ctrl-E and Ctrl-U as zsh, bash and
  /// fish all take them, and [command] typed in its place; never a Return:
  /// the owner runs it. Nothing when [canReplaceWith] says no.
  void replaceInput(String command) {
    if (!canReplaceWith(command)) return;
    _send(
      command.contains('\n')
          ? '\x05\x15\x1b[200~$command\x1b[201~'
          : '\x05\x15$command',
    );
  }

  /// [command] run as the owner would run it, typed in place of the line
  /// with a Return: now when the shell waits at its prompt, else at the
  /// first prompt it marks. A shell that marks nothing is given it as it
  /// starts, to read when it is ready. A second one before the prompt takes
  /// the place of the first.
  ///
  /// The row of a codex conversation no window shows opens a terminal with
  /// `codex resume <id>`, see
  /// `docs/records/2026-10-22-codex-background-thread-design.md`.
  void runAtPrompt(String command) {
    if (command.contains('\n')) return;
    if (atPrompt || (_state is BottomLive && _kind == ShellKind.other)) {
      _send('\x05\x15$command\r');
      return;
    }
    _toRun = command;
  }

  /// Takes [command] back, given to [runAtPrompt] and still waiting for its
  /// prompt; a line typed already is the shell's.
  void takeBack(String command) {
    if (_toRun == command) _toRun = null;
  }

  /// Whether a command may be typed here (task 522): no shell runs, or it
  /// waits at its prompt with nothing typed and no other command to come.
  ///
  /// The shell says what is typed, not the screen: a right prompt stands in
  /// the same cells. zsh says its line with every redraw, so one that has
  /// said none since its prompt has none; fish is asked, and one that does
  /// not answer within a second is taken for busy; bash has no right prompt,
  /// and its line is read from the screen. Of another shell the window knows
  /// neither its line nor its command's end: once started, it is never free.
  ///
  /// What it runs is asked anew: the poll still names a command that ended
  /// a moment ago.
  Future<bool> isFree() async {
    if (_toRun != null || _leaving || _disposed) return false;
    switch (_state) {
      case BottomIdle() || BottomFailed():
        return true;
      case BottomStarting():
        return false;
      case BottomLive():
    }
    if (_kind == ShellKind.other) return false;
    final pty = _pty;
    if ((await readBusy()).isNotEmpty) return false;
    final asked = _kind == ShellKind.fish ? await _askedLine() : null;
    if (!identical(pty, _pty) || _toRun != null || !atPrompt) return false;
    final typed = switch (_kind) {
      ShellKind.zsh => _line ?? '',
      ShellKind.fish => asked,
      _ => readShellInput(terminal),
    };
    return typed != null && typed.isEmpty;
  }

  /// fish's line at its prompt now; null when it says none within a second.
  Future<String?> _askedLine() async {
    if (!atPrompt) return null;
    final asked = _lineAsked ??= Completer<String>();
    _pty?.write(askLineKey);
    final line = await asked.future
        .then<String?>((line) => line)
        .timeout(const Duration(seconds: 1), onTimeout: () => null);
    if (identical(asked, _lineAsked)) _lineAsked = null;
    // Not followed, it goes stale with the next key.
    if (!_following) _line = null;
    return line;
  }

  /// The command that waits for the prompt, once the shell is at it.
  void _runWaiting() {
    final toRun = _toRun;
    if (toRun == null || !atPrompt) return;
    _toRun = null;
    _send('\x05\x15$toRun\r');
  }

  /// Takes what the owner's keys, pastes and pointer send, and the
  /// terminal's own answers, before the shell: true when it keeps them, to
  /// send itself later ([type]). [ShellTerminal] keeps the keys pressed
  /// before its Return into codex's composer so. Null takes nothing.
  bool Function(String data)? holdsKeys;

  /// [data] as keys pressed in whatever the terminal runs now, codex's
  /// window for one: as it is, with no Return of its own. Nothing while no
  /// shell is live.
  void type(String data) {
    if (!_disposed) _pty?.write(data);
  }

  /// Which of [hints] a shell starting in [folder] is told:
  /// [HistoryHints.none] while the project's book is empty, else
  /// [HistoryHints.empty] while the job's own history, which ↑ goes through,
  /// is empty or not there, and [HistoryHints.kept] once it has commands.
  /// Another shell keeps neither, and Command-Up opens nothing there: it is
  /// told [HistoryHints.none].
  String _hintOf(String folder, HistoryHints hints) {
    final String? own;
    switch (shellKindOf(_shells.shell)) {
      case ShellKind.zsh:
        own = '${_own.directory}/.zsh_history';
      case ShellKind.bash:
        own = '${_own.directory}/.bash_history';
      case ShellKind.fish:
        own = switch (history.fishData) {
          final fish? => '$fish/${_own.fish}_history',
          null => null,
        };
      case ShellKind.other:
        return hints.none;
    }
    try {
      if (historyFrom(
        history.read(folder),
        folder,
        home: _runtime.home,
      ).isEmpty) {
        return hints.none;
      }
    } on FileSystemException {
      return hints.none;
    }
    try {
      if (own != null && File(own).lengthSync() > 0) return hints.kept;
    } on FileSystemException {
      // Not there yet: nothing of its own.
    }
    return hints.empty;
  }

  void _prompted(TerminalSemanticPromptState state) {
    final started =
        state.content == TerminalSemanticPromptContent.output &&
        _marked == TerminalSemanticPromptContent.input;
    if (started) {
      _ran = true;
      _running = _line ?? '';
      _commandSince = _runtime.clock();
      // The line went with Return: zsh says the next one only when it
      // redraws it, and the prompt after this command has none to say.
      _line = null;
      _marked = state.content;
      notifyListeners();
      return;
    }
    if (state.content != TerminalSemanticPromptContent.output) {
      // Its end is the next prompt: every shell marks one after the
      // command's status.
      if (_commandSince != null) {
        _lastCommand = (
          command: _running ?? '',
          status: state.lastCommandExitCode,
          endedAt: _runtime.clock(),
        );
        _commandSince = null;
        _running = null;
        _marked = state.content;
        notifyListeners();
        return;
      }
      _running = null;
    }
    _marked = state.content;
    if (state.content == TerminalSemanticPromptContent.input) _runWaiting();
  }

  /// The folder the shell's prompt stands in, as its stub says it; the
  /// host's poll would name it up to two seconds later.
  void _toldFolder(List<String> args) {
    if (args.length != 2 || args[0] != _token) return;
    // zsh says it once a prompt, before it draws it, and its line only when
    // it redraws one: the line of the prompt before, left by Ctrl-C, is
    // not this one's. The prompt's marks would not do: a redraw of the same
    // prompt has them too.
    if (_kind == ShellKind.zsh) _line = null;
    if (!followsFolder) return;
    final String there;
    try {
      there = utf8.decode(base64.decode(args[1]));
    } on FormatException {
      return;
    }
    if (!there.startsWith('/') || there == standsIn) return;
    _standsIn = there;
    notifyListeners();
  }

  /// A command the shell kept, reported by its stub: into the book of the
  /// project its folder is in, when it is signed by this shell's token — for
  /// a shell that follows its folder, the folder the stub says the command
  /// was given in, and the last one the host named when it says none. The
  /// line at the prompt, so signed, is kept as the input; a `;` in it split
  /// it into more arguments.
  void _privateOsc(String code, List<String> args) {
    if (code == inputOsc && args.length >= 2 && args[0] == _token) {
      final line = _line = args.skip(1).join(';');
      if (_lineAsked case final asked? when !asked.isCompleted) {
        asked.complete(line);
      }
      return;
    }
    if (code == folderOsc) return _toldFolder(args);
    if (code != historyOsc || args.length < 2 || args.length > 3) return;
    final token = _token;
    if (token == null || args[0] != token) return;
    final String command;
    String? givenIn;
    try {
      command = utf8.decode(base64.decode(args[1]));
      if (args.length == 3) givenIn = utf8.decode(base64.decode(args[2]));
    } on FormatException {
      return;
    }
    // The host's folder is polled, and lags a `cd` by up to a poll.
    final folder = followsFolder
        ? (givenIn != null && givenIn.startsWith('/') ? givenIn : standsIn)
        : _folder;
    if (folder == null) return;
    if (command.isEmpty) return;
    // zsh and fish say what they run as it starts; bash at the next prompt,
    // when it has ended.
    if (_running?.isEmpty ?? false) _running = command;
    if (_lastCommand case (command: '', :final status, :final endedAt)
        when _running == null) {
      _lastCommand = (command: command, status: status, endedAt: endedAt);
      notifyListeners();
    }
    if (isRoutineLine(command)) return;
    final home = _runtime.home;
    try {
      if (!leavesItsFolder(command, folder, home: home)) {
        history.record(folder, command);
      }
      // A `cd` goes into the book of the project it leads to as well, by the
      // owner's word of 2026-10-22: «и тогда можно будет сохранять её в двух
      // местах». Read from there, it leads there from any of its folders.
      if (leadingCd(command, folder, home: home)?.to case final to?
          when projectOf(to) != projectOf(folder) &&
              Directory(to).existsSync()) {
        history.record(folder, command, into: to);
      }
    } on FileSystemException catch (error) {
      // A book that cannot be written loses this command, not the terminal.
      // The line names the book, never the command.
      final why = [
        error.message,
        ?error.path,
        ?error.osError?.message,
      ].join(' ');
      _runtime.note(
        '$journalWord $job: a command was not kept in the history: $why',
      );
    }
  }

  /// `$SHELL -l` in [folder] at [columns]×[rows]. A shell starting or live
  /// is left as it is. Without [folder] the job's own is asked first, and
  /// home is the last resort: a console shown at the app's start knows its
  /// folder only a moment after its first frame, and a shell started at home
  /// would keep the project's commands in home's history.
  ///
  /// One of [hints] goes on the first line, faint, above the shell's first
  /// prompt: what ↑ and Command-Up give there, see [_hintOf]. Above it the
  /// screen kept in [screenFile], at the first start, and under that,
  /// faint, what [restored] says of the moment it was kept, and of whether
  /// that was in this run of the app ([ShellRuntime.startedAt]).
  Future<void> start({
    String? folder,
    required int columns,
    required int rows,
    HistoryHints? hints,
    String Function(DateTime kept, {required bool thisRun})? restored,
  }) async {
    if (_leaving || _disposed) return;
    if (_state case BottomStarting() || BottomLive()) return;
    final again = _folder != null;
    _asleep = false;
    _state = const BottomStarting();
    notifyListeners();
    if (startsAfter case final before?) {
      startsAfter = null;
      terminal.resize(columns, rows);
      await before;
      // The view may have been laid out anew meanwhile.
      columns = terminal.viewWidth;
      rows = terminal.viewHeight;
    }
    final there = folder ?? await _runtime.folderOf(job) ?? _runtime.home;
    // Let go while the folder was asked: nothing was started.
    if (_leaving || _disposed) return;
    _folder = there;
    _standsIn = null;
    // A new shell on a terminal as new: the last one's screen and modes go.
    if (again) terminal.write('\x1bc');
    _line = null;
    terminal.resize(columns, rows);
    if (!again) _restore(restored);
    // Ended by a new line: zsh puts no `%` before a prompt at its first
    // column.
    if (hints != null) {
      _hints = {hints.none, hints.empty, hints.kept}..remove('');
      final hint = _hintOf(there, hints);
      if (hint.isNotEmpty) terminal.write('\x1b[2m$hint\x1b[0m\r\n');
    }
    final ConsolePty pty;
    final int spawnedColumns;
    final int spawnedRows;
    try {
      final asked = _shells.environment();
      final base = asked is Future<Map<String, String>> ? await asked : asked;
      // Let go while the environment was waited for: nothing was started.
      if (_leaving || _disposed) return;
      final place = prepareShellPlace(
        root: _shells.root,
        folder: there,
        kind: _kind = shellKindOf(_shells.shell),
      );
      final spawn = shellSpawn(
        shell: _shells.shell,
        place: place,
        own: _own,
        token: _token = _newToken(),
        home: _runtime.home,
        base: base,
        columns: terminal.viewWidth,
        rows: terminal.viewHeight,
      );
      spawnedColumns = spawn.columns;
      spawnedRows = spawn.rows;
      pty = await _runtime.spawn(spawn);
    } catch (error) {
      // A place that cannot be written, or a shell that does not start.
      _runtime.note('$journalWord $job: failed: ${spawnFailure(error)}');
      if (_disposed) return;
      _state = const BottomFailed();
      notifyListeners();
      return;
    }
    _pty = pty;
    // Read to the end even once nothing draws it, as a console's viewer.
    _output = pty.text.listen(_disposed ? (_) {} : _print);
    unawaited(pty.exited.then((_) => _exited(pty)));
    if (_leaving || _disposed) {
      unawaited(_releasing ??= _letGo(pty));
      return;
    }
    if (terminal.viewWidth != spawnedColumns ||
        terminal.viewHeight != spawnedRows) {
      pty.resize(terminal.viewWidth, terminal.viewHeight);
    }
    _state = const BottomLive();
    _openedAt = _runtime.clock();
    _commandSince = null;
    _runtime.note('$journalWord $job: opened');
    _poll = Timer.periodic(_shells.poll, (_) => unawaited(_ask(pty)));
    final toRun = _toRun;
    if (toRun != null && _kind == ShellKind.other) {
      _toRun = null;
      _send('$toRun\r');
    }
    notifyListeners();
  }

  void _print(String text) {
    terminal.write(text);
    if (screenFile == null || _keeping != null) return;
    _keeping = Timer(const Duration(seconds: 2), () {
      _keeping = null;
      keepScreen();
    });
  }

  void _restore(String Function(DateTime kept, {required bool thisRun})? says) {
    final path = screenFile;
    if (path == null) return;
    final String text;
    final DateTime kept;
    try {
      final file = File(path);
      text = file.readAsStringSync();
      kept = file.lastModifiedSync();
    } on FileSystemException {
      return;
    }
    if (text.isEmpty) return;
    _restored = true;
    terminal.write(text);
    if (says != null) {
      final started = _shells.startedAt;
      final line = _restoredLine = says(
        kept,
        thisRun: started != null && !kept.isBefore(started),
      );
      terminal.write('\x1b[2m$line\x1b[0m\r\n');
    }
  }

  /// The hints a start may write, and the line under the screen read back:
  /// Saqlume's, not the shell's, and [keepScreen] leaves them out — the
  /// hints always, the line when nothing came after it. Kept, they stacked
  /// up a pair a run: «можем подсказки не сохранять, чтобы
  /// не накапливались?».
  Set<String> _hints = const {};
  String? _restoredLine;

  bool _leaves(String line, {required bool last}) =>
      _hints.contains(line) || (last && line == _restoredLine);

  /// The text of its scrollback's lines, worked out once for every
  /// [keepScreen].
  final _screenCache = ScreenCache();

  /// Its screen into [screenFile] now, without the prompt its shell waits
  /// at: the next shell draws its own. Nothing before its first shell
  /// started, which would write the kept screen over with an empty one, and
  /// nothing once the owner let it go, but as the app quits.
  void keepScreen() {
    final path = screenFile;
    if (path == null || _disposed || _folder == null) return;
    if (_leaving && !_quitting) return;
    final atPrompt =
        !isBusy &&
        terminal.semanticPromptState.content !=
            TerminalSemanticPromptContent.output;
    final text = terminalScreen(
      terminal,
      end: atPrompt ? lastPromptLine(terminal) : null,
      leaves: _leaves,
      cache: _screenCache,
    );
    try {
      final file = File('$path.new')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text, flush: true);
      file.renameSync(path);
    } on FileSystemException {
      // A screen that cannot be written is lost with the run, not the
      // terminal.
    }
  }

  /// What the shell runs now, asked at once; empty when no shell is live.
  /// The kernel's names, or, when the shell runs a command of its own that
  /// has no child, that command's first word — the shell's name while it has
  /// not said which.
  Future<List<String>> readBusy() async {
    final pty = _pty;
    if (pty == null || _state is! BottomLive) return const [];
    await _ask(pty, now: true);
    if (_busy.isNotEmpty) return _busy;
    if (_running case final running?) {
      final word = running.trim().split(RegExp(r'\s+')).first;
      return [if (word.isEmpty) shell.split('/').last else word];
    }
    return const [];
  }

  /// The host's answer for [pty], dropped once another shell or none is
  /// there. A poll does not ask over one still waiting for its answer.
  Future<void> _ask(ConsolePty pty, {bool now = false}) async {
    if (_asking && !now) return;
    _asking = true;
    final List<String>? names;
    String? there;
    String? tty;
    try {
      names = await _shells.children(pty.pid);
      if (followsFolder) there = await _shells.standsIn(pty.pid);
      // Asked until the host names it: the shell leads its session only
      // once it has started.
      if (_tty == null) tty = await _runtime.terminalOf(pty.pid);
    } finally {
      _asking = false;
    }
    if (_disposed || !identical(pty, _pty) || pty.hasExited) return;
    final busy = List<String>.unmodifiable(names ?? const <String>[]);
    // A folder the host could not name keeps the last one it did.
    final moved = there != null && there != standsIn;
    final named = tty != null && _tty == null;
    if (listEquals(busy, _busy) && !moved && !named) return;
    _busy = busy;
    if (moved) _standsIn = there;
    if (named) _tty = tty;
    // The prompt may have come while the last answer still named a command
    // of the shell's startup files.
    _runWaiting();
    notifyListeners();
  }

  void _exited(ConsolePty pty) {
    if (!identical(pty, _pty)) return;
    _poll?.cancel();
    _poll = null;
    _pty = null;
    _tty = null;
    _busy = const [];
    if (_disposed || _leaving) return;
    _runtime.note('$journalWord $job: exited');
    _state = const BottomIdle();
    notifyListeners();
  }

  /// Ends the live shell so that a new one can start: SIGHUP, after
  /// [ConsoleRuntime.patience] SIGKILL, and the terminal goes idle as on any
  /// exit, ready for [start]. Unlike [release] the terminal is not let go.
  /// «Перезапустить оболочку» in its handle's menu (the owner's word of
  /// 2026-11-13, «добавь пункты как рекомендуешь»).
  Future<void> hangUp() async {
    final pty = _pty;
    if (pty == null || pty.hasExited || _leaving) return;
    _runtime.note('$journalWord $job: hung up');
    pty.signal(ConsoleSignal.hangUp);
    if (await _endsWithin(pty)) return;
    if (!pty.hasExited) pty.signal(ConsoleSignal.kill);
  }

  /// SIGHUP, after [ConsoleRuntime.patience] SIGKILL; when [quitting], returns
  /// right after SIGHUP. Asked again, it is the same letting go, and one
  /// under way asked again when [quitting] stops at its SIGHUP too.
  Future<void> release({bool quitting = false}) {
    _leaving = true;
    if (quitting) _quitting = true;
    _keeping?.cancel();
    _keeping = null;
    if (quitting) keepScreen();
    _poll?.cancel();
    _poll = null;
    final pty = _pty;
    // Still making the pty: start() lets the shell go the moment it is there.
    if (pty == null) return Future.value();
    return _releasing ??= _letGo(pty);
  }

  Future<void> _letGo(ConsolePty pty) async {
    if (pty.hasExited) return;
    pty.signal(ConsoleSignal.hangUp);
    if (_quitting) return _released('hang-up');
    if (await _endsWithin(pty) || _quitting) return _released('hang-up');
    // Never by the pid of a shell that has exited: the number may be another
    // process's by now.
    if (!pty.hasExited) pty.signal(ConsoleSignal.kill);
    _released('kill');
  }

  Future<bool> _endsWithin(ConsolePty pty) {
    if (pty.hasExited) return Future.value(true);
    return pty.exited
        .then((_) => true)
        .timeout(_runtime.patience, onTimeout: () => false);
  }

  void _released(String how) =>
      _runtime.note('$journalWord $job: released by $how');

  /// Whether the line at the prompt is followed: then a shell that does not
  /// report it by itself, fish, is asked for it now and after every key the
  /// owner sends it. The list under Command-Up follows it while it is open.
  void followInput(bool on) {
    _following = on;
    if (on) {
      _askLine();
    } else if (_kind == ShellKind.fish) {
      // Unasked, the last answer goes stale with the next key.
      _line = null;
    }
  }

  void _askLine() {
    if (_kind == ShellKind.fish && atPrompt) _pty?.write(askLineKey);
  }

  void _send(String data) {
    _pty?.write(data);
    if (!_following) return;
    // After a line that runs, the question would be its command's to read.
    if (data.contains('\r') || data.contains('\n')) {
      if (_kind == ShellKind.fish) _line = null;
      return;
    }
    _askLine();
  }

  void _resized(int columns, int rows, int pixelWidth, int pixelHeight) {
    _screenCache.clear();
    _pty?.resize(columns, rows);
  }

  int? _colourQuery(int code, int? index) =>
      consoleColorQuery(bottomTheme(_runtime.brightness()), code, index);

  TerminalColorScheme _colourScheme() =>
      consoleColorScheme(_runtime.brightness());

  /// Once the shell has been let go.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _poll?.cancel();
    _keeping?.cancel();
    unawaited(_output?.cancel());
    controller.dispose();
    terminal.dispose();
    super.dispose();
  }
}
