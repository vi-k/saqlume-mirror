import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:xterm2/xterm.dart' show TerminalStyle;

import '../core/model/agent_session.dart';
import '../core/model/routine_task.dart';
import '../core/model/window_values.dart';
import '../launch/new_session_rules.dart' show absoluteFolder;
import '../tracker/tracker_drafts.dart';
import '../tracker/tracker_task_view.dart' show trackerPasteFolder;
import 'bottom_terminal.dart';
import 'codex_draft.dart';
import 'console_launch.dart';
import 'console_metrics.dart';
import 'console_palette.dart';
import 'console_session.dart';
import 'held_sends.dart';
import 'job_removal.dart';
import 'picker_drafts.dart';
import 'project_history.dart';
import 'prompt_drafts.dart';
import 'routine_runs.dart';
import 'shell_place.dart';
import 'shell_terminal.dart';

/// Where a shell of the window stands, see [ConsoleConductor.spotOf].
sealed class ShellSpot {
  const ShellSpot();
}

/// The bottom terminal of [console].
final class ConsoleBottomSpot extends ShellSpot {
  const ConsoleBottomSpot(this.console);
  final ConsoleSession console;
}

/// [terminal] itself, or its [bottom] terminal, codex being in it.
final class TerminalSpot extends ShellSpot {
  const TerminalSpot(this.terminal, {required this.bottom});
  final ShellTerminal terminal;
  final bool bottom;
}

/// The window's consoles: which are there, which one the centre shows, and
/// how one is let go for the next.
///
/// Hidden consoles live on, so going back to one is instant. Up to the limit of
/// them, a closed one in the centre not counted: past that, the one shown
/// longest ago goes, unless it is held — a
/// command running in its bottom terminal — and when every one is held or
/// shown, one more is opened over the limit rather than none. A console is
/// let go the way the owner lets one go: Ctrl+Z, a second, SIGHUP, a second,
/// SIGKILL ([ConsoleSession.release]); the conversation goes on in the
/// background either way.
final class ConsoleConductor extends ChangeNotifier {
  ConsoleConductor({
    required this._runtime,
    this._keptOpen,
    this._settling = const Duration(seconds: 10),
    this._holds,
    this._centre = const Size(720, 600),
  }) {
    routineRuns.addListener(_routineRunsChanged);
    _keptOpen?.addListener(_keepWithin);
  }

  final ConsoleRuntime _runtime;

  /// How many consoles stay open, as the owner has it now
  /// ([WindowNumber.consolesKept]).
  final ValueListenable<int>? _keptOpen;
  int get _limit => _keptOpen?.value ?? WindowNumber.consolesKept.byDefault;

  /// The kind of the owner's shell, the one every bottom terminal starts.
  ShellKind get shellKind => shellKindOf(_runtime.shells.shell);

  /// The projects' books the bottom terminals add to, read by their list
  /// before any of them started.
  HistoryBook get history => _runtime.shells.history;

  /// ⌘J and «View → Terminal», set by the view of the shown console and
  /// taken back when it goes: the menu reaches the console through here.
  void Function()? bottomToggle;

  /// Opens the shown console's bottom terminal and gives it the keys, never
  /// closing it as [bottomToggle] may; set and taken back as that one is.
  /// The quit's plaque goes through it to a command running there.
  void Function()? bottomShow;

  /// Asks the main focus of the console shown in the centre — the keys back
  /// to the agent's own view, not to its bottom terminal — as
  /// [bottomToggle] is set: by the console's frame, and taken back when it
  /// goes. The window calls it when the panel folds away from «New task».
  void Function()? focusShown;

  /// How long a viewer just started is believed to show its job without the
  /// helper saying so. The helper finds a new viewer and what it shows within
  /// one round of its watch, four to five seconds measured 2026-10-16; until
  /// then a list row on its terminal is the helper not having caught up.
  final Duration _settling;

  /// Whether the console must not be let go; by default, while its bottom
  /// terminal runs a command, as it was last asked.
  final bool Function(ConsoleSession console)? _holds;

  Size _centre;

  /// The row of the session each console shows, by its id, as the last
  /// snapshot had it: what is sent from its Conversation goes by it.
  final _rowIds = Expando<String>();

  final _consoles = <ConsoleSession>[];

  /// The bottom terminal of each console that was asked for one.
  final _bottoms = <ConsoleSession, BottomTerminal>{};

  /// Bottom terminals let go whose shells are still on their way out.
  final _bottomsLeaving = <BottomTerminal>{};

  /// When each console was last shown, as a count of shows: the one with the
  /// least goes first.
  final _lastShown = <ConsoleSession, int>{};
  var _shows = 0;

  /// Consoles let go whose viewers are still on their way out: at quit they
  /// stop at the hang-up as well.
  final _leaving = <ConsoleSession>{};

  List<ConsoleSession> get consoles => List.unmodifiable(_consoles);

  /// The window's terminals with no agent, in the order they were opened.
  /// Not consoles: they take no room within the limit, and none is let go
  /// but by the owner or by its shell's own exit.
  List<ShellTerminal> get shellTerminals => List.unmodifiable(_terminals);
  final _terminals = <ShellTerminal>[];

  /// The terminals whose shells have lived: one whose shell exits after
  /// that is closed, as a tab of Terminal is. One the window remembered from
  /// its last run waits for its first show to start.
  final _terminalsLived = <ShellTerminal>{};

  /// Terminals closed whose shells are still on their way out.
  final _terminalsLeaving = <ShellTerminal>{};

  /// The bottom terminal of each terminal codex was in when the owner asked
  /// for one, as a console's: see [terminalBottomOf].
  final _terminalBottoms = <ShellTerminal, BottomTerminal>{};

  /// The terminals codex is in, as the window last said ([codexIn]).
  var _codexIn = <ShellTerminal>{};

  /// The terminals codex has left whose bottom shells run something: each
  /// goes once its command ends, unless codex is back first.
  final _bottomsAfterCodex = <ShellTerminal>{};

  /// The routines' runs in the terminals here (task 522): where each goes.
  final routineRuns = RoutineRuns();

  void _routineRunsChanged() {
    // One that held codex's bottom shell may have ended.
    for (final terminal in [..._bottomsAfterCodex]) {
      _settleBottom(terminal);
    }
    notifyListeners();
  }

  /// What the helper's snapshot says of the routines: which runs here are
  /// over, and what the terminals opened for routines are called.
  void followRoutines(List<RoutineTaskSummary> tasks) {
    var named = false;
    for (final terminal in _terminals) {
      final routine = terminal.routine;
      if (routine == null) continue;
      final title = tasks
          .where(
            (task) =>
                task.key == routine.key && task.project == routine.project,
          )
          .firstOrNull
          ?.title;
      if (title == null || title.isEmpty || title == terminal.routineTitle) {
        continue;
      }
      terminal.routineTitle = title;
      named = true;
    }
    routineRuns.follow(tasks);
    if (named) notifyListeners();
  }

  /// What [shell] runs, asked now: the routine whose run goes there, by its
  /// title and not by the keeper of the run, stopped by Ctrl-Z too.
  Future<List<String>> readBusyOf(BottomTerminal shell) async =>
      switch (routineRuns.goingIn(shell)) {
        final run? => [run.title],
        null => await shell.readBusy(),
      };

  /// What [shell] ran when it was last asked, as [readBusyOf] says it.
  List<String> busyOf(BottomTerminal shell) =>
      switch (routineRuns.goingIn(shell)) {
        final run? => [run.title],
        null => shell.busy,
      };

  /// Where [shell] stands: the bottom terminal of a console or of a terminal
  /// of the window, or that terminal itself; null once it is let go.
  ShellSpot? spotOf(BottomTerminal shell) {
    for (final MapEntry(key: console, value: bottom) in _bottoms.entries) {
      if (identical(bottom, shell)) return ConsoleBottomSpot(console);
    }
    for (final terminal in _terminals) {
      if (identical(terminal.shell, shell)) {
        return TerminalSpot(terminal, bottom: false);
      }
      if (identical(_terminalBottoms[terminal], shell)) {
        return TerminalSpot(terminal, bottom: true);
      }
    }
    return null;
  }

  /// What each terminal goes by, by id: the routine it was opened for, else
  /// the last part of its shell's folder, see [terminalNames].
  Map<String, String> get shellTerminalNames => terminalNames([
    for (final terminal in _terminals)
      if (terminal.routineTitle == null)
        (id: terminal.id, folder: terminal.folder),
  ], home: _runtime.home)..addAll(_routineNames);

  /// Two of one title are told apart as two of one folder are.
  Map<String, String> get _routineNames {
    final seen = <String, int>{};
    return {
      for (final terminal in _terminals)
        if (terminal.routineTitle case final title?)
          terminal.id: switch (seen[title] = (seen[title] ?? 0) + 1) {
            1 => title,
            final count => '$title $count',
          },
    };
  }

  /// The owner's home, which `~` in a folder stands for.
  String get home => _runtime.home;

  /// Codex's drafts kept over a quit: `<root>/codex-drafts/`.
  CodexDrafts get codexDrafts =>
      CodexDrafts('${_runtime.shells.root}/codex-drafts');

  /// The pickers' drafts kept over a restart: `<root>/picker-drafts/`.
  PickerDrafts get pickerDrafts =>
      PickerDrafts('${_runtime.shells.root}/picker-drafts');

  /// The tasks' tabs' drafts kept over a closed tab and a restart:
  /// `<root>/tracker-drafts/`, sweeping the pictures pasted for none.
  TrackerDrafts get trackerDrafts => TrackerDrafts(
    '${_runtime.shells.root}/tracker-drafts',
    pasteFolder: trackerPasteFolder(),
    values: _runtime.values,
  );

  /// History's prompts' drafts kept over a restart: `<root>/prompt-drafts/`.
  PromptDrafts get promptDrafts => PromptDrafts(
    '${_runtime.shells.root}/prompt-drafts',
    values: _runtime.values,
  );

  /// The folder each terminal's name begins with, by id, see
  /// [terminalFolderName].
  Map<String, String> get shellTerminalFolders => {
    for (final terminal in _terminals)
      terminal.id: terminalFolderName(terminal.folder, home: _runtime.home),
  };

  /// The terminal of [id], if it is still open.
  ShellTerminal? terminal(String id) =>
      _terminals.where((terminal) => terminal.id == id).firstOrNull;

  /// A new terminal in [folder], after the others; its shell starts when it
  /// is shown.
  ShellTerminal openTerminal(String folder) => _addTerminal(
    ShellTerminal.newId(_terminals.map((terminal) => terminal.id)),
    folder,
  );

  /// The terminals the window remembered from its last run, at its start:
  /// rows at once, asleep; shells once the owner comes in. An id said twice
  /// is taken once.
  void restoreTerminals(
    List<({String id, String folder, RoutineRef? routine})> kept,
  ) {
    for (final (:id, :folder, :routine) in kept) {
      if (!isTerminalId(id) || terminal(id) != null) continue;
      _addTerminal(id, folder, asleep: true).routine = routine;
    }
  }

  ShellTerminal _addTerminal(String id, String folder, {bool asleep = false}) {
    final terminal = ShellTerminal(
      id: id,
      startsIn: folder,
      runtime: _runtime,
      asleep: asleep,
    );
    _terminals.add(terminal);
    terminal.shell.addListener(() => _terminalChanged(terminal));
    _runtime.note('terminal $id: added');
    notifyListeners();
    return terminal;
  }

  void _terminalChanged(ShellTerminal terminal) {
    if (!_terminals.contains(terminal)) return;
    switch (terminal.shell.state) {
      case BottomLive():
        _terminalsLived.add(terminal);
      case BottomIdle() when _terminalsLived.contains(terminal):
        // `exit`: the terminal goes with its shell.
        closeTerminal(terminal.id);
        return;
      case BottomIdle() || BottomStarting() || BottomFailed():
        break;
    }
    notifyListeners();
  }

  /// «×» on a terminal's row, or its shell's exit: the row goes now, the
  /// shell is let go in its own time.
  void closeTerminal(String id) {
    final terminal = this.terminal(id);
    if (terminal == null) return;
    _terminals.remove(terminal);
    _terminalsLived.remove(terminal);
    _terminalsLeaving.add(terminal);
    _runtime.note('terminal $id: closed');
    // A task waiting in codex's composer for its Return goes with it.
    terminal.dropTask();
    routineRuns.shellGone(terminal.shell);
    unawaited(
      terminal.shell.release().whenComplete(() {
        _terminalsLeaving.remove(terminal);
        terminal.dispose();
      }),
    );
    // Its bottom terminal goes with it, as a console's does.
    _letBottomGo(terminal);
    notifyListeners();
  }

  void _letBottomGo(ShellTerminal terminal) {
    _bottomsAfterCodex.remove(terminal);
    final bottom = _terminalBottoms.remove(terminal);
    if (bottom == null) return;
    routineRuns.shellGone(bottom);
    _bottomsLeaving.add(bottom);
    unawaited(
      bottom.release().whenComplete(() {
        _bottomsLeaving.remove(bottom);
        bottom.dispose();
      }),
    );
  }

  /// The terminals codex is in now, said by the window at every change of
  /// its rows. A terminal codex has left lets its bottom shell go: at once
  /// when the shell runs nothing, else once its command ends, the terminal
  /// showing it meanwhile ([bottomOutlivesCodex]). Codex back first keeps
  /// it. By the owner's word of 2026-10-30, «делай первый»: no shell lives
  /// on unseen. Its history and its screen stay for the next one.
  void codexIn(Set<ShellTerminal> terminals) {
    final left = _codexIn.difference(terminals);
    _codexIn = {...terminals};
    _bottomsAfterCodex.removeAll(terminals);
    var changed = false;
    for (final terminal in left) {
      final bottom = _terminalBottoms[terminal];
      if (bottom == null) continue;
      _bottomsAfterCodex.add(terminal);
      changed = true;
      // What it runs, asked now: the last round's answer may be old.
      unawaited(
        bottom.readBusy().whenComplete(() {
          if (_settleBottom(terminal)) notifyListeners();
        }),
      );
    }
    if (changed) notifyListeners();
  }

  /// Whether codex is in [terminal], as the window last said ([codexIn]).
  bool hasCodex(ShellTerminal terminal) => _codexIn.contains(terminal);

  /// Whether [terminal]'s bottom shell runs a command codex left it with: the
  /// terminal shows it until it ends.
  bool bottomOutlivesCodex(ShellTerminal terminal) =>
      _bottomsAfterCodex.contains(terminal);

  /// Lets [terminal]'s bottom shell go if codex left it and it runs nothing;
  /// whether it went.
  bool _settleBottom(ShellTerminal terminal) {
    if (!_bottomsAfterCodex.contains(terminal)) return false;
    final bottom = _terminalBottoms[terminal];
    if (bottom != null &&
        bottom.state is BottomLive &&
        (bottom.isBusy ||
            bottom.commandSince != null ||
            routineRuns.goingIn(bottom) != null)) {
      return false;
    }
    _runtime.note('terminal ${terminal.id}: bottom let go after codex');
    _letBottomGo(terminal);
    return true;
  }

  /// The console in the centre; null when the centre shows a page.
  ConsoleSession? get shown => _shown;
  ConsoleSession? _shown;

  /// The centre's size from its last layout, and the [style] its consoles
  /// are drawn in; new consoles start at the grid the two make.
  ///
  /// A centre laid out with no room — the window being made, a page that
  /// hides it — says nothing of the room a console will have, and is not
  /// taken.
  void reportCentre(Size size, {TerminalStyle style = consoleTextStyle}) {
    _style = style;
    if (size.isEmpty) return;
    _centre = size;
  }

  TerminalStyle _style = consoleTextStyle;

  /// The console whose viewer runs on [tty]. Only one with a viewer there: a
  /// viewer that has left gave its terminal back, and the next terminal by
  /// that name is someone else's.
  ConsoleSession? consoleOf(String tty) {
    for (final console in _consoles) {
      if (console.tty == tty && _isAlive(console)) return console;
    }
    return null;
  }

  /// The console that shows [job], a live one before one that closed or
  /// failed on it.
  ConsoleSession? consoleShowing(String job) =>
      _first((console) => console.showing == job);

  ConsoleSession? _openedOn(String job) =>
      _first((console) => console.job == job);

  /// [console]'s bottom terminal, made at the first ask; it starts its shell
  /// only when the owner opens it. A job's keeps its screen beside its
  /// history, as a terminal of the window does (the owner's word of
  /// 2026-10-28: «я хочу после рестарта видеть то, что было в консоли»).
  BottomTerminal bottomOf(ConsoleSession console) =>
      _bottoms[console] ??= BottomTerminal(
        job: console.job ?? console.name,
        runtime: _runtime,
        screenFile: switch (console.job) {
          final job? =>
            '${jobShellHistory(_runtime.shells.root, job).directory}'
                '/screen.ans',
          null => null,
        },
      );

  /// [console]'s bottom terminal if it was ever asked for.
  BottomTerminal? existingBottomOf(ConsoleSession console) => _bottoms[console];

  /// The bottom terminal of [terminal] while codex is in it, as a console's
  /// ([bottomOf]): codex has what Claude Code has, by the owner's word of
  /// 2026-10-30, «заметил, что там и нижнего терминала нет. надо!». Its
  /// history and screen are under the terminal's folder; it goes with the
  /// terminal, or with codex leaving it ([codexIn]).
  BottomTerminal terminalBottomOf(ShellTerminal terminal) {
    if (_terminalBottoms[terminal] case final bottom?) return bottom;
    final own = terminalBottomHistory(_runtime.shells.root, terminal.id);
    final bottom = _terminalBottoms[terminal] = BottomTerminal(
      job: terminal.id,
      runtime: _runtime,
      own: own,
      screenFile: '${own.directory}/screen.ans',
    );
    // Codex gone, the shell goes once its command ends.
    bottom.addListener(() {
      if (_settleBottom(terminal)) notifyListeners();
    });
    return bottom;
  }

  /// [terminal]'s bottom terminal if it was ever asked for.
  BottomTerminal? existingTerminalBottomOf(ShellTerminal terminal) =>
      _terminalBottoms[terminal];

  /// The consoles whose bottom terminals run something, each asked now, with
  /// what they run: what Cmd-Q names before it lets them go. [within] bounds
  /// each shell's answer: one the host has not answered by then is left out.
  Future<List<({ConsoleSession console, List<String> programs})>> busyBottoms({
    Duration? within,
  }) async {
    final asked = [
      for (final console in _consoles)
        if (_bottoms[console] case final bottom?
            when bottom.state is BottomLive)
          (
            console: console,
            // A shell the host does not answer for [within] is not named.
            programs: within == null
                ? readBusyOf(bottom)
                : readBusyOf(bottom)
                      .timeout(within, onTimeout: () => const <String>[]),
          ),
    ];
    final found = <({ConsoleSession console, List<String> programs})>[];
    for (final (:console, :programs) in asked) {
      final names = await programs;
      if (names.isNotEmpty) found.add((console: console, programs: names));
    }
    return found;
  }

  /// The terminals whose shells run something, each asked now, with what
  /// they run: what Cmd-Q names with [busyBottoms]. [bottom]: in its bottom
  /// terminal rather than its own shell, where the quit's plaque goes to.
  Future<List<({ShellTerminal terminal, List<String> programs, bool bottom})>>
  busyTerminals({Duration? within}) async {
    final asked = [
      for (final terminal in _terminals)
        // Its own shell, then its bottom terminal's under the same name.
        for (final shell in [terminal.shell, ?_terminalBottoms[terminal]])
          if (shell.state is BottomLive)
            (
              terminal: terminal,
              bottom: !identical(shell, terminal.shell),
              programs: within == null
                  ? readBusyOf(shell)
                  : readBusyOf(shell)
                        .timeout(within, onTimeout: () => const <String>[]),
            ),
    ];
    final found =
        <({ShellTerminal terminal, List<String> programs, bool bottom})>[];
    for (final (:terminal, :programs, :bottom) in asked) {
      final names = await programs;
      if (names.isNotEmpty) {
        found.add((terminal: terminal, programs: names, bottom: bottom));
      }
    }
    return found;
  }

  ConsoleSession? _first(bool Function(ConsoleSession console) test) {
    ConsoleSession? gone;
    for (final console in _consoles) {
      if (!test(console)) continue;
      if (_isAlive(console)) return console;
      gone ??= console;
    }
    return gone;
  }

  /// A press on [job]'s row or banner: shows the console showing it; during
  /// settling only shows; restarts the one opened on it and moved away or
  /// closed or failed; otherwise starts a new one, letting go of the least
  /// recently shown that is neither held nor shown when there are as many live ones as the limit.
  ///
  /// The job a console was opened on is still there only while the viewer
  /// settles. Past that, a press that reaches the console's own job says it
  /// is not: the helper would have said the console shows it. The owner went
  /// to another conversation with `←`, and on 2026-10-16 answered «Чинить» to
  /// its being started again instead of only raised.
  ConsoleSession open(String job) {
    final there = consoleShowing(job) ?? _openedOn(job);
    if (there == null) {
      // A job of the wrong shape never starts: its placeholder takes no room.
      if (isJobName(job)) _makeRoom();
      final console = _make(job);
      _consoles.add(console);
      show(console);
      return console;
    }
    if (_isAlive(there) && (there.showing == job || _settles(there))) {
      show(there);
      return there;
    }
    return reconnect(there);
  }

  /// A console on [job] attached anew and shown: the one opened on it,
  /// replaced in its place, or a new one. Where [open] would show a console
  /// that looks alive, this one does not trust it: the job's process was
  /// just let go, and its `claude attach` may not have ended yet.
  ConsoleSession reattach(String job) {
    final there = _openedOn(job);
    return there == null ? open(job) : reconnect(there);
  }

  /// A sleeping job of Claude Code's brought back unseen, for the notes the
  /// tracker owes its session (task 277): a console on [job] started as
  /// [open] starts one, at the grid of the centre's last layout, but not
  /// shown, and the centre left as it is. The live console showing [job]
  /// is taken as it is; one opened on it that closed or failed is attached
  /// anew in its place, shown only if it was. Held from now on — the limit
  /// does not let it go for another ([_makeRoom]) — until [letWakeGo].
  ConsoleSession wake(String job) {
    final there = consoleShowing(job);
    final ConsoleSession console;
    if (there != null && _isAlive(there)) {
      console = there;
    } else if (there ?? _openedOn(job) case final dead? when !_isAlive(dead)) {
      console = _replace(dead, show: false);
    } else {
      // A job of the wrong shape never starts: its placeholder takes no
      // room.
      if (isJobName(job)) _makeRoom();
      console = _make(job);
      _consoles.add(console);
      _runtime.note('console ${console.name}: woken unseen');
      notifyListeners();
    }
    _waking.add(console);
    return console;
  }

  /// The consoles [wake] brought up that are held still.
  final _waking = <ConsoleSession>{};

  /// [console], brought up by [wake], is held no longer: it goes within
  /// the limit as any other, first of all if it was never shown.
  void letWakeGo(ConsoleSession console) => _waking.remove(console);

  /// A sleeping codex conversation brought back unseen, for the notes the
  /// tracker owes its session (task 277): a terminal in [folder], absolute
  /// or from `~`, opened for codex as a press on the conversation's row
  /// opens one (`WindowPanelHost.resumeThread`), its shell started at the
  /// centre's grid with nothing shown and the keys left where they are,
  /// and `codex resume <thread>` run at its first prompt. The terminal
  /// already resuming [thread] is taken as it is, and the one where that
  /// failed and nothing ran since runs it again: a wake tried every minute
  /// leaves one terminal, not one a minute. A line typed there is the
  /// owner's, and such a terminal is left alone. Null for a folder or a
  /// thread of another shape.
  ShellTerminal? wakeTerminal(String folder, String thread) {
    final resuming = _terminals
        .where(
          (terminal) =>
              terminal.resuming == thread ||
              (terminal.forCodex && terminal.resumed == thread),
        )
        .firstOrNull;
    if (resuming != null) return resuming;
    final path = absoluteFolder(folder, home: _runtime.home);
    final command = resumeThreadCommand(thread);
    if (path == null || command == null) return null;
    final failed = _terminals
        .where(
          (terminal) =>
              terminal.failedResume?.thread == thread &&
              (terminal.shell.input?.isEmpty ?? false) &&
              terminal.shell.lastCommand?.endedAt ==
                  terminal.failedResume?.endedAt,
        )
        .firstOrNull;
    final terminal = (failed ?? openTerminal(path))
      ..resuming = thread
      ..resumed = thread
      ..forCodex = true;
    terminal.shell.runAtPrompt(command);
    if (failed != null) {
      _runtime.note('terminal ${terminal.id}: resumes again');
      notifyListeners();
      return terminal;
    }
    _runtime.note('terminal ${terminal.id}: woken unseen');
    _startUnseen(terminal);
    return terminal;
  }

  /// A new terminal in [folder] that runs [command] at its first prompt,
  /// its shell started out of sight: a periodic run's codex (task 84), as
  /// [wakeTerminal] wakes a thread. Where [after] is given, the shell starts
  /// once it is over ([BottomTerminal.startsAfter]).
  ShellTerminal openUnseen(
    String folder,
    String command, {
    Future<void>? after,
  }) {
    final terminal = openTerminal(folder)..shell.startsAfter = after;
    _runtime.note('terminal ${terminal.id}: opened unseen');
    runUnseen(terminal, command);
    return terminal;
  }

  /// [command] run in [terminal] with the centre and the keys left where
  /// they are: at its prompt, or at the first one of a shell started for it,
  /// as a terminal remembered from the window's last run has none.
  void runUnseen(ShellTerminal terminal, String command) {
    terminal.shell.runAtPrompt(command);
    if (terminal.shell.state case BottomIdle() || BottomFailed()) {
      _startUnseen(terminal);
    }
  }

  void _startUnseen(ShellTerminal terminal) {
    final grid = consoleGrid(_centre, style: _style);
    unawaited(
      terminal.shell.start(
        folder: terminal.startsIn,
        columns: grid.columns,
        rows: grid.rows,
      ),
    );
  }

  /// A new console launching [request], made room for and shown; out of
  /// sight when not [shown], the centre left as it is (a periodic run's,
  /// task 84).
  ConsoleSession launch(LaunchRequest request, {bool shown = true}) {
    _makeRoom();
    final console = _started(
      ConsoleSession.launch(launch: request, runtime: _runtime),
    );
    _consoles.add(console);
    if (shown) {
      show(console);
    } else {
      _runtime.note('console ${console.name}: launched unseen');
      notifyListeners();
    }
    return console;
  }

  /// The centre shows [console]; it is the most recently shown from now on.
  void show(ConsoleSession console) {
    if (!_consoles.contains(console)) return;
    _lastShown[console] = ++_shows;
    final before = _shown;
    if (!identical(before, console)) {
      if (before != null) _runtime.note('console ${before.name}: hidden');
      _runtime.note('console ${console.name}: shown');
      _shown = console;
    }
    _dropClosedOutOfSight();
    notifyListeners();
  }

  /// The centre shows a page.
  void hide() {
    final before = _shown;
    if (before == null) return;
    _runtime.note('console ${before.name}: hidden');
    _shown = null;
    _dropClosedOutOfSight();
    notifyListeners();
  }

  /// «Не отслеживать»: lets the console on [tty] go. True when it was shown.
  ///
  /// The answer does not wait for the viewer to leave: the console is gone
  /// from the window at once, and its viewer takes its own two seconds.
  Future<bool> close(String tty) async {
    final console = consoleOf(tty);
    if (console == null) return false;
    final wasShown = identical(console, _shown);
    _letGo(console);
    _runtime.note('console $tty: closed');
    notifyListeners();
    return wasShown;
  }

  /// «Удалить» on a row: Claude Code deletes [job], and stops it first when
  /// it is at work.
  ///
  /// A console on it is left as it is: a viewer on a job at work loses it to
  /// Claude Code, as it does to `claude stop`.
  Future<JobRemoval> remove(String job) async {
    final removal = await _runtime.remove(job);
    _runtime.note(
      'job $job: rm → ${switch (removal) {
        JobRemoved() => 'removed',
        JobNotRemoved(:final said) => 'not removed${_heard(said)}',
        JobRemovalFailed(:final trouble) => trouble.name,
      }}',
    );
    return removal;
  }

  /// «Удалить» on the row of a codex thread no window shows: codex deletes
  /// [thread] for good.
  Future<JobRemoval> removeThread(String thread) async {
    final remove = _runtime.removeThread;
    final removal = remove == null
        ? const JobRemovalFailed(JobRemovalTrouble.notStarted)
        : await remove(thread);
    _runtime.note(
      'thread $thread: delete → ${switch (removal) {
        JobRemoved() => 'deleted',
        JobNotRemoved(:final said) => 'not deleted${_heard(said)}',
        JobRemovalFailed(:final trouble) => trouble.name,
      }}',
    );
    return removal;
  }

  /// «Выгрузить» on a row at work: Claude Code stops [job] and keeps its
  /// conversation. A console on it is left as it is, as for [remove]: its
  /// viewer ends, and «Подключиться снова» brings the conversation back.
  Future<JobUnload> unload(String job) async {
    final unload = await _runtime.unload(job);
    _runtime.note(
      'job $job: stop → ${switch (unload) {
        JobUnloaded() => 'unloaded',
        JobNotUnloaded(:final said) => 'not unloaded${_heard(said)}',
        JobUnloadFailed(:final trouble) => trouble.name,
      }}',
    );
    return unload;
  }

  /// What the agent said when it refused, for the journal: on the one line
  /// of the note, after a colon, and cut at [_heardLength]. Its words are
  /// shown in the dialog and kept nowhere else: three refusals of
  /// `codex delete` on 2026-10-28 left only «not deleted» behind, and why
  /// could not be told after.
  static String _heard(String said) {
    final line = said.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (line.isEmpty) return '';
    return line.length <= _heardLength
        ? ': $line'
        : ': ${line.substring(0, _heardLength)}…';
  }

  static const _heardLength = 500;

  /// «Подключиться снова» / «Ещё раз»: a new console on the same job in the
  /// same place, shown. A console with no job is a launch, and launches its
  /// request again.
  ///
  /// The bottom terminal goes over to the new console as it is: the
  /// conversation is the same, and so is the owner's work in its shell.
  ConsoleSession reconnect(ConsoleSession console) =>
      _replace(console, show: true);

  /// A new console on [console]'s job, or its launch again, in its place,
  /// the bottom terminal going over to it; shown when [show], else shown only
  /// if [console] was.
  ConsoleSession _replace(ConsoleSession console, {required bool show}) {
    final place = _consoles.indexOf(console);
    final wasShown = identical(console, _shown);
    final job = console.job;
    final fresh = _started(
      job != null
          ? ConsoleSession(job: job, runtime: _runtime)
          : ConsoleSession.launch(launch: console.launch!, runtime: _runtime),
    );
    if (place < 0) {
      _makeRoom();
      _consoles.add(fresh);
    } else {
      final bottom = _bottoms.remove(console);
      if (bottom != null) _bottoms[fresh] = bottom;
      _letGo(console);
      _consoles.insert(place, fresh);
    }
    if (show || wasShown) {
      this.show(fresh);
    } else {
      notifyListeners();
    }
    return fresh;
  }

  /// Every console whose viewer left — went to Claude Code's list (`←`) or
  /// ended (Ctrl-C, `claude stop`) — closes, as codex's terminal does: the
  /// owner's word of 2026-10-22, «и в claude (переделываем), и в codex
  /// закрываем терминал. убираем выделение ряда и показываем Обзор». The
  /// centre that showed it hears of it by [takeShownLeft]. See
  /// `docs/records/2026-10-22-agent-window-leaves-design.md`.
  ///
  /// A console whose bottom terminal runs a command stays: closing it would
  /// end the owner's work. One gone to the list is put back on its job in
  /// its place, as before (`2026-10-21-a-console-stays-on-its-session-design.md`); an ended one stays as its
  /// placeholder, and a press on its row reconnects it.
  void _letViewersGo() {
    for (final console in [..._consoles]) {
      if (console.isLeaving) continue;
      final listed = console.leftForList && console.job != null;
      if (!listed && console.state is! ConsoleClosed) continue;
      if (_holds?.call(console) ?? _heldByItsBottom(console)) {
        if (!listed) continue;
        _runtime.note('console ${console.name}: back from the list');
        _replace(console, show: false);
        continue;
      }
      _runtime.note(
        'console ${console.name}: ${listed ? 'left for the list' : 'ended'}',
      );
      if (identical(console, _shown)) _shownLeft = true;
      _letGo(console);
    }
  }

  /// «Закрыть» under a viewer that failed ([ConsoleAttachFailed]): the
  /// console goes as an ended one does, and the centre that showed it
  /// shows «Overview» ([takeShownLeft]). One whose bottom terminal runs a
  /// command stays, as an ended one does, until the centre shows another.
  void dismiss(ConsoleSession console) {
    if (!_consoles.contains(console)) return;
    _runtime.note('console ${console.name}: dismissed');
    final wasShown = identical(console, _shown);
    if (wasShown) _shownLeft = true;
    if (_holds?.call(console) ?? _heldByItsBottom(console)) {
      if (wasShown) hide();
      return;
    }
    _letGo(console);
    notifyListeners();
  }

  /// Whether the console the centre showed was let go since the last ask,
  /// its viewer having left ([_letViewersGo]): the centre shows «Overview»
  /// then. Asking clears it.
  bool takeShownLeft() {
    final left = _shownLeft;
    _shownLeft = false;
    return left;
  }

  var _shownLeft = false;

  /// «Закрыть» under a launch that goes on ([ConsoleSession.cancel]): it
  /// is hung up and read to its end, and goes then as an ended console
  /// does. A job it said it started all the same waits in
  /// [takeClosedLaunches] (task 289).
  void closeLaunch(ConsoleSession console) {
    if (!_consoles.contains(console) || !console.isLaunching) return;
    console.cancel();
  }

  /// The launches closed with [closeLaunch] that had started their jobs,
  /// each with its job, since the last ask: the window marks each job
  /// Saqlume's and places it, as it does a launch's job. Asking clears it.
  List<(LaunchRequest, String)> takeClosedLaunches() {
    if (_closedLaunches.isEmpty) return const [];
    final taken = List.of(_closedLaunches);
    _closedLaunches.clear();
    return taken;
  }

  final _closedLaunches = <(LaunchRequest, String)>[];

  /// After every snapshot: a row on a console's tty with a job → it shows that
  /// job; a viewer row on it → the list, but only after settling; no row or
  /// no snapshot → keeps what it knew.
  ///
  /// The helper alone reads what a viewer shows, from Claude Code's own
  /// files; a console without it keeps the last job it was told of, and its
  /// links are read from that job's folder.
  void follow(List<AgentSession>? rows) {
    if (rows == null) return;
    // The first of a job's rows, as its Conversation is drawn by.
    final rowOf = {for (final row in rows.reversed) ?row.jobId: row.id};
    for (final console in _consoles) {
      _rowIds[console] = rowOf[console.showing ?? console.job];
    }
    for (final console in [..._consoles]) {
      final tty = console.tty;
      if (tty == null || !_isAlive(console)) continue;
      AgentSession? viewer;
      String? job;
      for (final row in rows) {
        if (row.tty != tty) continue;
        if (row.state == AgentSessionState.viewer) {
          viewer = row;
        } else if (isJobName(row.jobId)) {
          job = row.jobId;
        }
      }
      if (job != null) {
        console.follow(job);
      } else if (viewer != null && !_settles(console)) {
        console.follow(null);
      }
    }
  }

  /// Cmd-Q: Ctrl+Z to every live console at once, then SIGHUP to the rest,
  /// and SIGHUP to every bottom terminal's shell and every terminal's.
  ///
  /// Done within about a second, whatever the number. The consoles stay
  /// where they are, so the window does not change in its last second, and
  /// those let go before keep their own steps but stop at the hang-up too.
  Future<void> releaseAll() async {
    // A task waiting in codex's composer for its Return will not have it:
    // its senders hear so before the app goes.
    for (final terminal in _terminals) {
      terminal.dropTask();
    }
    await Future.wait([
      for (final console in [..._consoles, ..._leaving])
        console.release(quitting: true),
      for (final bottom in [
        ..._bottoms.values,
        ..._terminalBottoms.values,
        ..._bottomsLeaving,
      ])
        bottom.release(quitting: true),
      for (final terminal in [..._terminals, ..._terminalsLeaving])
        terminal.shell.release(quitting: true),
    ]);
  }

  /// The app's data is about to go to the Trash: every console, bottom
  /// terminal and terminal let go as the owner closing it lets it go, Ctrl+Z
  /// or SIGHUP and SIGKILL after [ConsoleRuntime.patience], and no screen
  /// kept. Answers once every one has ended.
  Future<void> letGoBeforeDataGoes() async {
    for (final terminal in _terminals) {
      terminal.dropTask();
    }
    await Future.wait([
      for (final console in [..._consoles, ..._leaving]) console.release(),
      for (final bottom in [
        ..._bottoms.values,
        ..._terminalBottoms.values,
        ..._bottomsLeaving,
      ])
        bottom.release(),
      for (final terminal in [..._terminals, ..._terminalsLeaving])
        terminal.shell.release(),
    ]);
  }

  /// The process each terminal of the window's own was opened with, by the
  /// terminal's name (`AppController.reportTtyLeaders`).
  Map<String, int> get ttyLeaders => {
    for (final console in _consoles)
      if ((console.tty, console.ttyLeader) case (final tty?, final leader?))
        tty: leader,
    for (final ShellTerminal(:shell) in _terminals)
      if ((shell.tty, shell.ttyLeader) case (final tty?, final leader?))
        tty: leader,
  };

  /// For the host's mirror.
  ({List<String> ttys, String? shown}) get terminals {
    final shown = _shown;
    return (
      ttys: [
        for (final console in _consoles)
          if (console.tty case final tty? when _isAlive(console)) tty,
      ],
      shown: shown != null && _isAlive(shown) ? shown.tty : null,
    );
  }

  ConsoleSession _make(String job) =>
      _started(ConsoleSession(job: job, runtime: _runtime));

  /// [console] heard and started at the centre's grid.
  ConsoleSession _started(ConsoleSession console) {
    console.addListener(_changed);
    final grid = consoleGrid(_centre, style: _style);
    unawaited(console.start(columns: grid.columns, rows: grid.rows));
    return console;
  }

  /// Room for one more within [_limit] live consoles. When there is none to
  /// let go, the limit is passed this once.
  void _makeRoom() => _letOldestGo(within: _limit - 1);

  /// Lets go at once of what a smaller [_limit] leaves over. What is held
  /// stays, and goes when the next console opens.
  void _keepWithin() {
    final before = _consoles.length;
    _letOldestGo(within: _limit);
    if (_consoles.length != before) notifyListeners();
  }

  /// Leaves no more than [within] live consoles by letting go of the ones
  /// shown longest ago that are neither shown, nor held, nor keep words of
  /// the owner's that have not gone, nor a launch with no job yet, nor
  /// brought up by [wake] and held by it still. A closed or failed one is a
  /// placeholder that goes by itself once out of sight, and keeps no live
  /// console from staying.
  void _letOldestGo({required int within}) {
    while (_consoles.where(_isAlive).length > within) {
      ConsoleSession? oldest;
      for (final console in _consoles) {
        if (!_isAlive(console) || identical(console, _shown)) continue;
        // A launch is not a viewer to open again: let go, its job would be
        // foreign (task 278).
        if (console.isLaunching) continue;
        if (_waking.contains(console)) continue;
        // What the owner sent it while its session comes up, or while it
        // asks a question, would go nowhere (tasks 572 and 565); so would
        // what its Conversation counts down, or keeps for a compaction.
        if (console.holdsUnsent) continue;
        if (_rowIds[console] case final row?
            when heldSends.holds(row) || heldSends.onTheWay(row).isNotEmpty) {
          continue;
        }
        if (_holds?.call(console) ?? _heldByItsBottom(console)) continue;
        if (oldest == null ||
            (_lastShown[console] ?? 0) < (_lastShown[oldest] ?? 0)) {
          oldest = console;
        }
      }
      if (oldest == null) return;
      _runtime.note('console ${oldest.name}: over the $_limit kept open');
      _letGo(oldest);
    }
  }

  /// Out of the window at once; the viewer leaves in its own time, and the
  /// console is disposed once it has been let go.
  ///
  /// The centre hears of it at once and drops its view with the next frame.
  /// A view that outlives the console by that frame only takes its listeners
  /// off it, which a disposed notifier allows.
  void _letGo(ConsoleSession console) {
    if ((console.isCancelled, console.launch, console.job) case (
      true,
      final request?,
      final job?,
    )) {
      _closedLaunches.add((request, job));
    }
    _consoles.remove(console);
    _lastShown.remove(console);
    _waking.remove(console);
    console.removeListener(_changed);
    if (identical(console, _shown)) _shown = null;
    _leaving.add(console);
    unawaited(
      console.release().whenComplete(() {
        _leaving.remove(console);
        console.dispose();
      }),
    );
    // Its shell lives as long as the console does.
    final bottom = _bottoms.remove(console);
    if (bottom == null) return;
    routineRuns.shellGone(bottom);
    _bottomsLeaving.add(bottom);
    unawaited(
      bottom.release().whenComplete(() {
        _bottomsLeaving.remove(bottom);
        bottom.dispose();
      }),
    );
  }

  bool _heldByItsBottom(ConsoleSession console) => switch (_bottoms[console]) {
    final bottom? => bottom.isBusy || routineRuns.goingIn(bottom) != null,
    null => false,
  };

  /// A console whose viewer left by itself or never started stays as its
  /// placeholder while the centre shows it, and goes once it shows another.
  /// A held one stays: its shell runs a command, and a press on its row
  /// reconnects it with the shell as it is.
  ///
  /// A launch with no job yet lives on out of sight until it ends: its
  /// `claude --bg` may have started the job already, and only the launch
  /// reads which, for the window to mark it Saqlume's and place it (task
  /// 278). Its row in the panel leads back to it. One that ends with no job
  /// goes as a placeholder does.
  void _dropClosedOutOfSight() {
    for (final console in [..._consoles]) {
      if (identical(console, _shown)) continue;
      if (!_isAlive(console)) {
        if (_holds?.call(console) ?? _heldByItsBottom(console)) continue;
        _letGo(console);
      }
    }
  }

  void _changed() {
    _letViewersGo();
    _dropClosedOutOfSight();
    notifyListeners();
  }

  bool _settles(ConsoleSession console) {
    final started = console.startedAt;
    if (started == null) return true;
    return _runtime.clock().difference(started) < _settling;
  }

  static bool _isAlive(ConsoleSession console) => switch (console.state) {
    ConsoleStarting() || ConsoleLive() => true,
    ConsoleClosed() ||
    ConsoleFailed() ||
    ConsoleLaunchFailed() ||
    ConsoleAttachFailed() => false,
  };

  @override
  void dispose() {
    _keptOpen?.removeListener(_keepWithin);
    for (final console in _consoles) {
      console.removeListener(_changed);
    }
    for (final terminal in _terminals) {
      terminal.dispose();
      _terminalBottoms[terminal]?.dispose();
    }
    routineRuns.dispose();
    super.dispose();
  }
}
