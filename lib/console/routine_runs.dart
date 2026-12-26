import 'package:flutter/foundation.dart';

import '../core/model/routine_task.dart';
import 'bottom_terminal.dart';

/// A routine of a project: a key is one's own only within its project.
typedef RoutineRef = ({String project, String key});

/// A run of [routine] whose line the window typed into [shell] (task 522).
final class RoutineRunHere {
  RoutineRunHere({
    required this.routine,
    required this.run,
    required this.line,
    required this._title,
    required this._shell,
  });

  final RoutineRef routine;

  /// `<key>-<count>`, as the helper calls it.
  final String run;

  /// The line typed, or waiting for the shell's prompt.
  final String line;

  /// What the routine is called, as the last snapshot says.
  String get title => _title;
  String _title;

  /// Its terminal; none once that is closed.
  BottomTerminal? get shell => _shell;
  BottomTerminal? _shell;

  /// Whether the run goes: from its line on till the helper says its end.
  bool get goes => !_over;
  var _over = false;

  /// A line its shell has not read yet is not to be.
  void _end() {
    _shell?.takeBack(line);
    _over = true;
  }

  /// Whether a snapshot has said the routine since.
  var _seen = false;
}

/// The runs of routines the window started in its terminals (task 522): the
/// last one of each routine, kept past its end for its banner.
///
/// Only the window knows where a run goes: it alone types the line, and the
/// pair ends with it, as its terminals do. A run goes on till the last end the
/// helper tells of its routine is this run's or a later one's, or the
/// routine is no more; the run the helper says goes now may lag the line.
final class RoutineRuns extends ChangeNotifier {
  final _runs = <RoutineRef, RoutineRunHere>{};

  /// The last run of [routine] here, gone or going.
  RoutineRunHere? of(RoutineRef routine) => _runs[routine];

  /// The run that goes in [shell]: the terminal is taken, even while its
  /// shell stands at the prompt, the run stopped by Ctrl-Z.
  RoutineRunHere? goingIn(BottomTerminal shell) => _runs.values
      .where((run) => run.goes && identical(run._shell, shell))
      .firstOrNull;

  /// [run]'s line goes to its terminal.
  void begin(RoutineRunHere run) {
    _runs[run.routine] = run;
    notifyListeners();
  }

  /// Run [run] of [routine] did not begin, and will not.
  void end(RoutineRef routine, String run) {
    final here = _runs[routine];
    if (here == null || here.run != run || here._over) return;
    here._end();
    notifyListeners();
  }

  /// [shell] is let go. Its run ends by itself, with its command.
  void shellGone(BottomTerminal shell) {
    var changed = false;
    for (final run in _runs.values) {
      if (!identical(run._shell, shell)) continue;
      run._shell = null;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// What the helper's snapshot says of the routines of every project.
  void follow(List<RoutineTaskSummary> tasks) {
    var changed = false;
    for (final here in _runs.values) {
      if (here._over) continue;
      final task = tasks
          .where(
            (task) =>
                task.key == here.routine.key &&
                task.project == here.routine.project,
          )
          .firstOrNull;
      if (task == null) {
        // Not said yet, or closed.
        if (!here._seen) continue;
        here._end();
        changed = true;
        continue;
      }
      here._seen = true;
      if (task.title.isNotEmpty && task.title != here._title) {
        here._title = task.title;
        changed = true;
      }
      if (task.last case final last? when _count(last.id) >= _count(here.run)) {
        here._end();
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// The count of [run], after its last dash.
  static int _count(String run) =>
      int.tryParse(run.substring(run.lastIndexOf('-') + 1)) ?? 0;
}
