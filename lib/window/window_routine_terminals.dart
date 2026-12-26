import 'dart:ui' show VoidCallback;

import 'package:flutter/foundation.dart' show Listenable;

import '../console/bottom_terminal.dart';
import '../console/console_conductor.dart';
import '../console/console_session.dart';
import '../console/routine_line.dart';
import '../console/routine_runs.dart';
import '../console/shell_terminal.dart';
import '../core/ipc/routine_calls.dart';
import '../core/model/routine_task.dart';
import '../panel/blocks/tracker_routine_block.dart';

/// Where the commands of routines go in the window's terminals (task 522):
/// the helper asks, the window picks a terminal, types the line of the run
/// there and remembers which it was. See «Окно: какой терминал» of
/// `docs/records/2026-12-26-manual-routine-design.md`.
final class WindowRoutineTerminals implements RoutineTerminals {
  WindowRoutineTerminals({
    required this._consoles,
    required this._centre,
    required this._projectShown,
    required this._show,
    required this._folderExists,
    required this._language,
  });

  final ConsoleConductor _consoles;

  /// The agent the centre shows: a console, or the terminal codex is in;
  /// neither over a page or a terminal of no agent.
  final ({ConsoleSession? console, ShellTerminal? codex}) Function() _centre;

  /// The project of the agent in the centre: the main checkout of its
  /// repository.
  final String? Function() _projectShown;

  /// Brings a terminal into the centre, out from under a tab, with the
  /// keys.
  final void Function(ShellSpot spot) _show;
  final bool Function(String folder) _folderExists;

  /// What the window speaks: `ru` or `en`, the words of the run's keeper.
  final String Function() _language;

  /// Types the line of [order]'s run into a terminal: null once it is
  /// there, or the word of why not.
  ///
  /// The owner's run goes under the project's Conversation in the centre
  /// when it is to go there and that terminal is free, and the terminal is
  /// shown. Any other goes to the terminal the routine had before, while it
  /// is free, else to a new one; one a session or a script asked for moves
  /// neither the centre nor the keys.
  Future<String?> start(RoutineTerminalOrder order) async {
    final folder = order.project;
    if (!folder.startsWith('/') || !_folderExists(folder)) return 'no_folder';
    final routine = (project: folder, key: order.routine);
    final byOwner = order.by == RoutineTrigger.owner;
    void type(BottomTerminal shell, void Function(String line) run) {
      final line = routineLine(
        keeper: order.keeper,
        language: _language(),
        address: order.address,
      );
      _consoles.routineRuns.begin(
        RoutineRunHere(
          routine: routine,
          run: order.run,
          line: line,
          title: order.title,
          shell: shell,
        ),
      );
      run(line);
    }

    if (byOwner && order.place == RoutinePlace.bottom) {
      if (_bottomOf(folder) case (:final shell, :final spot)?
          when await _free(shell) &&
              identical(_bottomOf(folder)?.shell, shell)) {
        type(shell, shell.runAtPrompt);
        _show(spot);
        return null;
      }
    }
    final terminal = await _ownOf(routine) ?? _consoles.openTerminal(folder);
    terminal
      ..routine = routine
      ..routineTitle = order.title.isEmpty ? null : order.title;
    if (byOwner) {
      type(terminal.shell, terminal.shell.runAtPrompt);
      _show(TerminalSpot(terminal, bottom: false));
    } else {
      type(terminal.shell, (line) => _consoles.runUnseen(terminal, line));
    }
    return null;
  }

  /// The run [order] names did not begin and will not.
  void end(RoutineTerminalEndOrder order) => _consoles.routineRuns.end((
    project: order.project,
    key: order.routine,
  ), order.run);

  @override
  VoidCallback? showing(String project, String routine) {
    final run = _consoles.routineRuns.of((project: project, key: routine));
    final shell = run != null && run.goes ? run.shell : null;
    if (shell == null || _consoles.spotOf(shell) == null) return null;
    // Asked again at the press: the shell may stand elsewhere by then.
    return () {
      if (_consoles.spotOf(shell) case final spot?) _show(spot);
    };
  }

  @override
  void addListener(VoidCallback listener) => _changes.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _changes.removeListener(listener);

  Listenable get _changes => _consoles.routineRuns;

  /// The bottom terminal of the Conversation in the centre, one of
  /// [project].
  ({BottomTerminal shell, ShellSpot spot})? _bottomOf(String project) {
    if (_projectShown() != project) return null;
    final (:console, :codex) = _centre();
    if (codex != null) {
      return (
        shell: _consoles.terminalBottomOf(codex),
        spot: TerminalSpot(codex, bottom: true),
      );
    }
    // A session not started yet has no terminal under it.
    if (console == null || console.job == null) return null;
    return (
      shell: _consoles.bottomOf(console),
      spot: ConsoleBottomSpot(console),
    );
  }

  /// A free terminal opened for [routine] before.
  Future<ShellTerminal?> _ownOf(RoutineRef routine) async {
    for (final terminal in _consoles.shellTerminals) {
      if (terminal.routine != routine || !await _free(terminal.shell)) {
        continue;
      }
      // Closed while its shell was asked.
      if (_consoles.shellTerminals.contains(terminal)) return terminal;
    }
    return null;
  }

  /// Whether a line may be typed into [shell]: another run may have taken it
  /// while it was asked.
  Future<bool> _free(BottomTerminal shell) async =>
      _consoles.routineRuns.goingIn(shell) == null &&
      await shell.isFree() &&
      _consoles.routineRuns.goingIn(shell) == null;
}
