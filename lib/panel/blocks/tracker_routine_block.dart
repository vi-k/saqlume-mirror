import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../core/model/routine_task.dart';
import '../../core/model/window_values.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/row_parts.dart';
import '../../shared/window_measure.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_item_block.dart' show routineBlockOf;
import '../../tracker/tracker_model.dart'
    show
        TrackerGitState,
        TrackerRoutineArchiveRow,
        TrackerRoutineKey,
        trackerNewTabPath,
        trackerTabOf,
        trackerTabPath;
import '../../tracker/tracker_offers.dart' show trackerRefusalSaid;
import '../../tracker/tracker_pill.dart';
import '../../tracker/tracker_routine_words.dart';
import '../../tracker/tracker_row_parts.dart';
import '../../window/shown_project.dart';
import '../../window/window_controller.dart';
import '../block_arrangement.dart' show CompactBlockKind;
import '../block_fold.dart' show BlockTab;
import '../compact_block.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show markCalling, markMoving;

/// The window's terminals the commands of routines go in (task 522); tells
/// when what it says changes.
abstract interface class RoutineTerminals implements Listenable {
  /// Shows the terminal the run of [project]'s [routine] goes in; null while
  /// none of the window's has it.
  VoidCallback? showing(String project, String routine);
}

/// The routines of one [kind] of the project whose console the centre shows
/// (task 84; a block for each kind since task 522): each with its pill, its
/// rule and next time, and its last run; a press opens its tab, and the + of
/// its heading the tab of a new one of the same kind (task 323). They come
/// from the helper's summary in the snapshot ([RoutineTaskSummary]), not the
/// tracker: the helper keeps the schedule of every project.
///
/// Those whose pill says paused stand under the others, under their row
/// «Paused · N», folded unless the owner unfolded them, as an epic's closed
/// tasks are: «периодические задачи на паузе пусть отдельной сворачиваемой
/// группой как закрытые в эпике» (the owner, task 325). The one whose tab is
/// on screen stands there folded too. The closed stand in a block of their
/// own ([TrackerRoutineArchiveBlock]).
class TrackerRoutineBlock extends StatefulWidget {
  const TrackerRoutineBlock({
    super.key,
    required this.kind,
    required this.shown,
    required this.tasks,
    this.awayHold,
    this.links,
    this.tracker,
    this.window,
    this.onCloseCard,
    this.terminals,
  });

  /// What starts the routines of the block.
  final RoutineKind kind;

  /// Says whose console the centre shows.
  final ShownProject shown;

  /// The routines of every project, of any kind, as the last snapshot says them.
  final List<RoutineTaskSummary> tasks;

  /// Why runs for while the owner is away do not go though he is: `on
  /// battery`, `hot` (task 152); the snapshot's presence.
  final String? awayHold;

  /// Opens a row's tab beside the console.
  final ConsoleLinks? links;

  /// The trackers: which project the console's folder is, and whether a
  /// session waits for the owner; none without a helper.
  final TrackerBook? tracker;

  /// Keeps whether the tasks on pause are unfolded
  /// ([WindowLayout.trackerRoutinePausedShown]) and says whose tab is on
  /// screen; none, and they stand folded.
  final WindowController? window;

  /// Closes the panel's card before the tab of a new routine opens.
  final VoidCallback? onCloseCard;

  /// The window's terminals the runs go in (task 522); none without them.
  final RoutineTerminals? terminals;

  @override
  State<TrackerRoutineBlock> createState() => _TrackerRoutineBlockState();
}

class _TrackerRoutineBlockState extends State<TrackerRoutineBlock> {
  /// The key of the routine whose row is under the pointer.
  String? _lit;

  /// The runs asked for by ▶ and not yet in the helper's summary, by their
  /// routine: its row says RUNNING at once (task 522).
  final Map<_RoutineId, _RunAsked> _asked = {};

  /// Why the helper refused ▶, by the routine: its row says it till the next
  /// press or the next word of it.
  final Map<_RoutineId, String> _refused = {};

  /// How long a row says RUNNING on the press alone.
  static const _askedFor = Duration(seconds: 10);

  /// The projects whose tasks on pause are unfolded, which the group
  /// follows.
  late ValueListenable<Set<String>>? _pausedShown = _watchPausedShown();

  ValueListenable<Set<String>>? _watchPausedShown() =>
      widget.window?.watch((layout) => layout.trackerRoutinePausedShown);

  @override
  void didUpdateWidget(TrackerRoutineBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.window, widget.window)) {
      _pausedShown = _watchPausedShown();
    }
    if (!identical(oldWidget.tasks, widget.tasks)) _hear(oldWidget.tasks);
  }

  @override
  void dispose() {
    for (final asked in _asked.values) {
      asked.timer.cancel();
    }
    super.dispose();
  }

  /// Takes the helper's new word of the routines: a run asked for that began,
  /// or ended already, needs the press no more, and a refusal goes with any
  /// change of its routine.
  void _hear(List<RoutineTaskSummary> before) {
    if (_asked.isEmpty && _refused.isEmpty) return;
    final said = {for (final task in before) _idOf(task): _wordOf(task)};
    for (final task in widget.tasks) {
      final id = _idOf(task);
      if (_asked[id] case final asked?
          when task.running || task.last?.id != asked.last) {
        _forget(id);
      }
      if (said[id] != _wordOf(task)) _refused.remove(id);
    }
  }

  void _forget(_RoutineId id) => _asked.remove(id)?.timer.cancel();

  static _RoutineId _idOf(RoutineTaskSummary task) =>
      (project: task.project, key: task.key);

  /// What a row says of [task]: a change of it is a new word.
  static Object _wordOf(RoutineTaskSummary task) => (
    task.status,
    task.phase,
    task.run,
    task.last?.id,
    task.rule,
    task.inTerminal,
    task.commandChanged,
  );

  /// ▶: starts a run of [task] now. The row says RUNNING before the helper
  /// does; a refusal takes that back and stands in the row.
  Future<void> _run(TrackerBook tracker, RoutineTaskSummary task) async {
    final id = _idOf(task);
    if (_asked.containsKey(id)) return;
    setState(() {
      _refused.remove(id);
      _asked[id] = (
        last: task.last?.id,
        timer: Timer(_askedFor, () => setState(() => _forget(id))),
      );
    });
    try {
      await tracker.runRoutine(task.project, task.key);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _forget(id);
        _refused[id] = trackerRefusalSaid(AppLocalizations.of(context), error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.shown,
      ?widget.tracker,
      ?_pausedShown,
      ?widget.window?.trackerShown,
      ?widget.terminals,
    ]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.shown.project;
      final tracker = widget.tracker;
      final kind = widget.kind;
      final name = _blockName(context, kind.name, routineBlockOf(kind));
      final note = _noRows(words, project, tracker);
      if (note != null || project == null || tracker == null) {
        return CompactBlock.body(
          title: words.trackerRoutineBlock(name),
          body: BlockNote(note!),
        );
      }
      // The tracker's project: a worktree's console reads the main
      // checkout's tracker.
      final main = tracker.list(project)?.project ?? project;
      final now = clock.now();
      final values = WindowValues.of(context);
      final tasks = [
        for (final task in widget.tasks)
          if (task.project == main && task.kind == kind)
            (
              task: task,
              state: _asked.containsKey(_idOf(task))
                  ? RoutineRowState.running
                  : routineStateOf(tracker, task, now, values),
            ),
      ]..sort((a, b) => a.task.key.compareTo(b.task.key));
      final paused = [
        for (final each in tasks)
          if (each.state == RoutineRowState.paused) each,
      ];
      final folds = switch (kind) {
        RoutineKind.once || RoutineKind.event => '$main#${kind.name}',
        RoutineKind.manual || RoutineKind.periodic => main,
      };
      final open = _pausedShown?.value.contains(folds) ?? false;
      final here = _hereKey(main);
      // A new routine is asked for in a tab, as a new task of the
      // Backlog is: only where tabs open, and only over a list read that
      // keeps its history (task 323).
      final tab = widget.links?.tab;
      final list = tracker.list(project);
      final asks =
          tab != null && list != null && list.git == TrackerGitState.ok;
      return CompactBlock.body(
        title: words.trackerRoutineBlockCount(name, tasks.length),
        titleAction: asks
            ? BlockAction.sign(
                key: ValueKey('tracker-routine-add-${kind.name}'),
                sign: const AgentMark(AgentSign.plus, size: 12),
                tooltip: words.trackerAddRoutine,
                act: const Act(OwnerAction.itemNew, what: ActOf.routine),
                onPressed: () {
                  widget.onCloseCard?.call();
                  tab(
                    trackerNewTabPath(
                      main,
                      tracker.newDraftId(),
                      routine: kind,
                    ),
                  );
                },
              )
            : null,
        body: tasks.isEmpty
            ? BlockNote(words.trackerRoutineNone)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final each in tasks)
                    if (each.state != RoutineRowState.paused)
                      _row(context, words, main, each.task, each.state, now),
                  if (paused.isNotEmpty) ...[
                    _pausedFold(context, words, folds, paused.length, open),
                    for (final each in paused)
                      if (open || each.task.key == here)
                        _row(context, words, main, each.task, each.state, now),
                  ],
                ],
              ),
      );
    },
  );

  /// The key of [project]'s routine whose tab is on screen, if any.
  String? _hereKey(String project) =>
      switch (widget.window?.trackerShown.value) {
        final shown? => switch (trackerTabOf(shown)) {
          (project: final tab, ref: TrackerRoutineKey(:final value))
              when tab == project =>
            value,
          _ => null,
        },
        null => null,
      };

  /// The row over the [count] tasks on pause, «Paused · N» and the fold
  /// mark at the right, as an epic's row over its closed tasks has them
  /// ([TrackerGroupFoldEntry]): a press anywhere on it folds or unfolds
  /// them, kept under [folds].
  Widget _pausedFold(
    BuildContext context,
    AppLocalizations words,
    String folds,
    int count,
    bool open,
  ) {
    final theme = Theme.of(context);
    final quiet = trackerQuiet(theme, trackerHue(theme));
    final window = widget.window;
    return KeyedSubtree(
      key: Key('tracker-routine-paused-${widget.kind.name}'),
      child: PlainPress(
        act: Act(OwnerAction.trackerView, what: ActOf.paused, on: !open),
        onPressed: window == null
            ? null
            : () => window.setTrackerRoutinePausedShown(folds, !open),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: trackerWordsPadding(
                  context,
                  theme.textTheme.bodySmall,
                ),
                child: Text(
                  words.trackerRoutinePausedFold(count),
                  style: smaller(
                    theme,
                    theme.textTheme.bodySmall,
                  )?.copyWith(color: quiet),
                ),
              ),
            ),
            SizedBox(
              width: WindowMeasure.of(context)(rowMarkWidth),
              height: WindowMeasure.of(context)(rowActionHeight),
              child: Center(
                child: BlockFoldMark(
                  folded: !open,
                  color: quiet,
                  centred: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The button at the right of [task]'s title (task 522): ▶ runs it now,
  /// always there while it can; a run in a terminal has that terminal's sign,
  /// which shows it. None while a run goes elsewhere, for a command that waits
  /// for Allow, and for a routine of one run, which a press by accident would
  /// use up.
  Widget? _action(AppLocalizations words, RoutineTaskSummary task) {
    final tracker = widget.tracker;
    if (tracker == null) return null;
    if (task.running) {
      final show = widget.terminals?.showing(task.project, task.key);
      return show != null
          ? RowAction.sign(
              key: Key('tracker-periodic-terminal-${task.key}'),
              sign: const AgentMark(AgentSign.shell),
              tooltip: words.trackerRoutineShowTerminal,
              act: const Act(OwnerAction.terminalOpen, place: ActOf.routine),
              onPressed: show,
            )
          : null;
    }
    if (task.once || task.commandChanged || _asked.containsKey(_idOf(task))) {
      return null;
    }
    return RowAction.sign(
      key: Key('tracker-periodic-run-${task.key}'),
      sign: const AgentMark(AgentSign.play),
      tooltip: words.trackerRoutineRunNow,
      // The book writes the press into the journal, as the tab's button.
      act: null,
      onPressed: () => unawaited(_run(tracker, task)),
    );
  }

  Widget _row(
    BuildContext context,
    AppLocalizations words,
    String project,
    RoutineTaskSummary task,
    RoutineRowState state,
    DateTime now,
  ) {
    final theme = Theme.of(context);
    final tint = trackerHue(theme);
    final title = trackerName(theme, tint);
    final quiet = smaller(
      theme,
      theme.textTheme.bodySmall,
    )?.copyWith(color: trackerQuiet(theme, tint));
    final pill = routinePillWords(words, state);
    final action = _action(words, task);
    final refused = _refused[_idOf(task)];
    // A closed or a paused one waits for nothing.
    final troubles = task.status == RoutineStatus.open
        ? routineTroubles(words, task)
        : const <({String text, bool bad})>[];
    final last = task.last;
    final press = widget.links?.pressItem;
    final ref = TrackerRoutineKey(task.key);
    final open = press == null ? null : () => press(project, ref);
    return MouseRegion(
      key: Key('tracker-periodic-${task.key}'),
      onEnter: (_) => setState(() => _lit = task.key),
      onExit: (_) {
        if (_lit == task.key) setState(() => _lit = null);
      },
      child: PlainPress(
        act: null,
        onPressed: open,
        child: DecoratedBox(
          decoration: trackerLitRow(theme, lit: _lit == task.key),
          child: Padding(
            padding: EdgeInsets.only(
              top: WindowMeasure.of(context).rowAirAbove,
              bottom: WindowMeasure.of(context).rowAirBelow,
            ),
            child: Padding(
              padding: trackerWordsPadding(context, title),
              // No number before the title: its key opens the rule's line
              // (task 426, the owner's choice B).
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TrackerTypeMark(
                    key: ValueKey('tracker-type-@${task.key}'),
                    type: null,
                    routine: trackerRoutineColour(theme.brightness),
                    routineKind: task.kind,
                    style: title,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (pill.isEmpty && action == null)
                          TrackerLeadTitle(text: task.title, style: title)
                        else
                          TrackerFirstLineBeside(
                            text: task.title,
                            style: title,
                            besideWidth:
                                (pill.isEmpty
                                    ? 0
                                    : trackerPillWidth(context, pill)) +
                                (action == null
                                    ? 0
                                    : WindowMeasure.of(context)(_actionWidth)),
                            beside: Row(
                              children: [
                                if (pill.isNotEmpty)
                                  Flexible(
                                    child: routinePill(
                                      theme,
                                      words,
                                      state,
                                      key: Key(
                                        'tracker-periodic-pill-${task.key}',
                                      ),
                                    ),
                                  ),
                                ?action,
                              ],
                            ),
                          ),
                        // The row's alarm clock stands in the column before the
                        // title; the rule's line goes without a sign (task 324)
                        // and opens with the routine's key (task 426).
                        _RuleLine(
                          routineKey: task.key,
                          parts: routineRuleParts(
                            words,
                            task,
                            now: now,
                            awayHold: widget.awayHold,
                          ),
                          style: quiet,
                        ),
                        for (final (index, trouble) in troubles.indexed)
                          Text(
                            key: Key(
                              'tracker-periodic-trouble-${task.key}-$index',
                            ),
                            trouble.text,
                            style: trouble.bad
                                ? quiet?.copyWith(
                                    color: theme.colorScheme.error,
                                  )
                                : quiet,
                          ),
                        // A session's edit waits for the owner (task 334): a
                        // press takes its feed to the edit's card.
                        if (task.editsOpen > 0)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TrackerOffersPill(
                                key: Key('tracker-periodic-edits-${task.key}'),
                                count: task.editsOpen,
                                onPressed: open == null
                                    ? null
                                    : () {
                                        widget.tracker?.askOffers(
                                          trackerTabPath(project, ref),
                                        );
                                        open();
                                      },
                              ),
                            ),
                          ),
                        if (refused != null)
                          Text(
                            key: Key('tracker-periodic-refused-${task.key}'),
                            refused,
                            style: quiet?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          )
                        else
                          Text(
                            key: Key('tracker-periodic-last-${task.key}'),
                            switch (last) {
                              final last? => routineRunWords(
                                words,
                                last,
                                now: now,
                                manual: task.manual,
                              ),
                              // A routine of one run has no first of its runs:
                              // its one run (task 393).
                              null when task.once && task.atWork =>
                                task.paused == null
                                    ? words.trackerRoutineOnceRunning
                                    : words.trackerRoutineOnceRunPaused,
                              null when task.once =>
                                words.trackerRoutineOnceNotYet,
                              // The first run going is no run «not yet» (the
                              // owner's word, 2026-12-14).
                              null when task.atWork =>
                                task.paused == null
                                    ? words.trackerRoutineFirstRun
                                    : words.trackerRoutineFirstRunPaused,
                              null => words.trackerRoutineNoRuns,
                            },
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            // A run that found something is red, as an agent
                            // calling (task 152, scene 5).
                            style: last?.outcome == RoutineOutcome.found
                                ? quiet?.copyWith(
                                    color: markCalling(theme.brightness),
                                  )
                                : quiet,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The closed routines of the project whose console the centre shows, by
/// their key, from the archive of its tracker (task 426), in a block of their
/// own (task 522): «для закрытых отдельный блок - Архив» (the owner). A press
/// opens one's tab, read only.
class TrackerRoutineArchiveBlock extends StatefulWidget {
  const TrackerRoutineArchiveBlock({
    super.key,
    required this.shown,
    this.links,
    this.tracker,
  });

  /// Says whose console the centre shows.
  final ShownProject shown;

  /// Opens a row's tab beside the console.
  final ConsoleLinks? links;

  /// The trackers, whose lists hold the archive; none without a helper.
  final TrackerBook? tracker;

  @override
  State<TrackerRoutineArchiveBlock> createState() =>
      _TrackerRoutineArchiveBlockState();
}

class _TrackerRoutineArchiveBlockState
    extends State<TrackerRoutineArchiveBlock> {
  /// The key of the routine whose row is under the pointer.
  String? _lit;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.shown, ?widget.tracker]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.shown.project;
      final tracker = widget.tracker;
      final name = _blockName(
        context,
        'archive',
        CompactBlockKind.trackerRoutineArchive,
      );
      final note = _noRows(words, project, tracker);
      if (note != null || project == null || tracker == null) {
        return CompactBlock.body(
          title: words.trackerRoutineBlock(name),
          body: BlockNote(note!),
        );
      }
      final list = tracker.list(project);
      final closed = [...?list?.routineArchive]
        ..sort((a, b) => a.key.compareTo(b.key));
      return CompactBlock.body(
        title: words.trackerRoutineBlockCount(name, closed.length),
        body: closed.isEmpty
            ? BlockNote(words.trackerRoutineArchiveNone)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in closed)
                    _closedRow(context, list?.project ?? project, row),
                ],
              ),
      );
    },
  );

  /// A closed routine's row: its title, and its key quiet under it — a
  /// closed one has no rule's line; a press opens its tab, read only (task
  /// 426).
  Widget _closedRow(
    BuildContext context,
    String project,
    TrackerRoutineArchiveRow row,
  ) {
    final theme = Theme.of(context);
    final tint = trackerHue(theme);
    final title = trackerName(theme, tint);
    final quiet = smaller(
      theme,
      theme.textTheme.bodySmall,
    )?.copyWith(color: trackerQuiet(theme, tint));
    final press = widget.links?.pressItem;
    final open = press == null
        ? null
        : () => press(project, TrackerRoutineKey(row.key));
    return MouseRegion(
      key: Key('tracker-periodic-closed-${row.key}'),
      onEnter: (_) => setState(() => _lit = row.key),
      onExit: (_) {
        if (_lit == row.key) setState(() => _lit = null);
      },
      child: PlainPress(
        act: null,
        onPressed: open,
        child: DecoratedBox(
          decoration: trackerLitRow(theme, lit: _lit == row.key),
          child: Padding(
            padding: EdgeInsets.only(
              top: WindowMeasure.of(context).rowAirAbove,
              bottom: WindowMeasure.of(context).rowAirBelow,
            ),
            child: Padding(
              padding: trackerWordsPadding(context, title),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TrackerTypeMark(
                    type: null,
                    routine: trackerQuiet(theme, tint),
                    routineKind: row.kind,
                    style: title,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TrackerLeadTitle(
                          text: row.title,
                          style: title?.copyWith(
                            color: trackerQuiet(theme, tint),
                          ),
                        ),
                        Text(
                          '@${row.key}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: quiet,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The words of a block of routines, [name] in its own tab and with `Away`
/// elsewhere (`trackerRoutineBlock`).
String _blockName(BuildContext context, String name, CompactBlockKind block) =>
    BlockTab.isHome(context, block) ? name : '${name}Away';

/// Why a block of routines has no rows to show, or null when it may. The
/// project needs no tracker for them (task 616).
String? _noRows(AppLocalizations words, String? project, TrackerBook? tracker) {
  if (project == null) return words.blockNoConsole;
  if (tracker == null || !tracker.connected) {
    return words.routinesNeedHelper;
  }
  return tracker.hasFolder(project) || tracker.hasRoutines(project)
      ? null
      : words.trackerRoutineNone;
}

/// What the row of [task] says at [now], and with it its tab and its plate
/// over a Conversation, whether its session waits for the owner by [tracker]'s
/// word of the sessions.
RoutineRowState routineStateOf(
  TrackerBook tracker,
  RoutineTaskSummary task,
  DateTime now, [
  WindowValues values = const WindowValues(),
]) => RoutineRowState.of(
  task,
  now,
  values: values,
  waitsForOwner: (holder) =>
      tracker.sessions?.console(holder)?.askingOwner ?? false,
);

/// How many of [tasks] in the tracker of [project], a console's folder, stand
/// till the owner presses something: the number on the button of the Routines
/// tab (task 522). One paused or going counts too when its command waits for
/// their Allow or a session's edit for their answer, though its row says the
/// pause or the run.
int routinesWaitingForOwner(
  TrackerBook tracker,
  Iterable<RoutineTaskSummary> tasks,
  String? project,
) {
  if (project == null || !tracker.hasHome(project)) return 0;
  final main = tracker.list(project)?.project ?? project;
  final now = clock.now();
  return tasks
      .where(
        (task) =>
            task.project == main &&
            (task.commandChanged ||
                task.editsOpen > 0 ||
                routineStateOf(tracker, task, now) ==
                    RoutineRowState.waitingForYou),
      )
      .length;
}

/// How wide a row's button is ([RowAction]).
const _actionWidth = 22.0;

/// A routine of any project, by its key there.
typedef _RoutineId = ({String project, String key});

/// A run asked for: the routine's last run as it was, and when to stop
/// waiting for the helper's word.
typedef _RunAsked = ({String? last, Timer timer});

/// The words of a periodic task's pill in [state], in capitals; empty for one
/// that only waits for its time, which has no pill.
String routinePillWords(AppLocalizations words, RoutineRowState state) =>
    state == RoutineRowState.idle ? '' : words.trackerRoutinePill(state.name);

/// The pill of a periodic task in [state], one in its row, its tab and on its
/// plate over a Conversation (task 613); [flush] where a stage stands in a
/// line ([TrackerPill.flush]).
TrackerPill routinePill(
  ThemeData theme,
  AppLocalizations words,
  RoutineRowState state, {
  Key? key,
  bool flush = false,
}) => TrackerPill(
  key: key,
  words: routinePillWords(words, state),
  colour: routinePillColour(theme, state),
  // None of these waits for the owner's press (task 152).
  outlined:
      state == RoutineRowState.paused ||
      state == RoutineRowState.standing ||
      state == RoutineRowState.awaitingAway,
  onPlate: true,
  flush: flush,
);

/// The colour of a periodic task's pill: a run going as a session at
/// work, waiting for the owner and the condition met as a session calling,
/// a changed command and an overdue one as an error, a pause quiet.
Color routinePillColour(ThemeData theme, RoutineRowState state) =>
    switch (state) {
      RoutineRowState.running => markMoving(theme.brightness),
      RoutineRowState.waitingForYou ||
      RoutineRowState.conditionMet => markCalling(theme.brightness),
      RoutineRowState.commandChanged ||
      RoutineRowState.overdue => theme.colorScheme.error,
      RoutineRowState.standing ||
      RoutineRowState.paused ||
      RoutineRowState.awaitingAway ||
      RoutineRowState.idle => theme.colorScheme.onSurfaceVariant,
    };

/// The quiet line of a routine's row: `@key · rule`, cut by «…» where the
/// row is narrow, and what stands after the rule whole — why its run
/// stands, when its next is (tasks 152, 335 and 426). One line.
class _RuleLine extends StatelessWidget {
  const _RuleLine({
    required this.routineKey,
    required this.parts,
    required this.style,
  });

  final String routineKey;
  final ({String rule, String? tail}) parts;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final head = Text(
      '@$routineKey · ${parts.rule}',
      key: Key('tracker-periodic-rule-$routineKey'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      // As wide as its words: cut by «…», it leaves no gap before the tail.
      textWidthBasis: TextWidthBasis.longestLine,
      style: style,
    );
    final tail = parts.tail;
    if (tail == null) return head;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          Flexible(child: head),
          // Never wider than the row: a tail that cannot fit is cut too.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth),
            child: Text(
              ' · $tail',
              key: Key('tracker-periodic-rule-tail-$routineKey'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}
