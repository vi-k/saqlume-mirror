import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../core/model/routine_task.dart';
import '../../l10n/app_localizations.dart';
import '../../todo/todo_book.dart';
import '../../todo/todo_row_parts.dart' show todoMarkWidth;
import '../../todo/todo_rows.dart' show TodoNote;
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_model.dart'
    show TrackerGitState, trackerNewTabPath, trackerTabOf, trackerTabPath;
import '../../tracker/tracker_pill.dart';
import '../../tracker/tracker_routine_words.dart';
import '../../tracker/tracker_row_parts.dart';
import '../../window/window_controller.dart';
import '../compact_block.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show markCalling, markMoving;

/// The periodic tasks of the project whose console the centre shows (task
/// 84), under In Progress in the To Do tab: each with its pill, its rule
/// and next time, and its last run; a press opens its tab, and the + of
/// its heading the tab of a new one (task 323). They come from
/// the helper's summary in the snapshot ([RoutineTaskSummary]), not the
/// tracker: the helper keeps the schedule of every project.
///
/// The tasks whose pill says paused stand under the others, under their
/// row «Paused · N», folded unless the owner unfolded them, as an epic's
/// closed tasks are: «периодические задачи на паузе пусть отдельной
/// сворачиваемой группой как закрытые в эпике» (the owner, task 325). The
/// one whose tab is on screen stands there folded too.
class TrackerRoutineBlock extends StatefulWidget {
  const TrackerRoutineBlock({
    super.key,
    required this.book,
    required this.tasks,
    this.awayHold,
    this.links,
    this.tracker,
    this.window,
    this.onCloseCard,
  });

  /// Says whose console the centre shows.
  final TodoBook book;

  /// The periodic tasks of every project, as the last snapshot says them.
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

  /// Closes the panel's card before the tab of a new periodic task opens.
  final VoidCallback? onCloseCard;

  @override
  State<TrackerRoutineBlock> createState() => _TrackerRoutineBlockState();
}

class _TrackerRoutineBlockState extends State<TrackerRoutineBlock> {
  /// The row under the pointer, by number.
  int? _lit;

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
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.book,
      ?widget.tracker,
      ?_pausedShown,
      ?widget.window?.trackerShown,
    ]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.book.shownProject;
      final tracker = widget.tracker;
      final note = project == null
          ? words.todoBlockNoConsole
          : tracker == null || !tracker.connected
          ? words.todoTrackerNeedsHelper
          : !tracker.hasFolder(project)
          ? words.trackerWorkingNoTracker
          : null;
      if (note != null || project == null || tracker == null) {
        return CompactBlock.body(
          title: words.blockTrackerRoutine,
          body: TodoNote(note!),
        );
      }
      // The tracker's project: a worktree's console reads the main
      // checkout's tracker.
      final main = tracker.list(project)?.project ?? project;
      final now = clock.now();
      final tasks = [
        for (final task in widget.tasks)
          if (task.project == main)
            (
              task: task,
              state: RoutineRowState.of(
                task,
                now,
                waitsForOwner: (holder) =>
                    tracker.sessions?.console(holder)?.askingOwner ?? false,
              ),
            ),
      ]..sort((a, b) => a.task.number.compareTo(b.task.number));
      final paused = [
        for (final each in tasks)
          if (each.state == RoutineRowState.paused) each,
      ];
      final open = _pausedShown?.value.contains(main) ?? false;
      final here = _hereNumber(main);
      // A new periodic task is asked for in a tab, as a new task of the
      // Backlog is: only where tabs open, and only over a list read that
      // keeps its history (task 323).
      final tab = widget.links?.tab;
      final list = tracker.list(project);
      final asks =
          tab != null && list != null && list.git == TrackerGitState.ok;
      return CompactBlock.body(
        title: words.trackerRoutineBlock(tasks.length),
        titleAction: asks
            ? BlockAction.sign(
                key: const ValueKey('tracker-periodic-add'),
                sign: const AgentMark(AgentSign.plus, size: 12),
                tooltip: words.trackerAddRoutine,
                act: const Act(OwnerAction.itemNew, what: ActOf.routine),
                onPressed: () {
                  widget.onCloseCard?.call();
                  tab(
                    trackerNewTabPath(
                      main,
                      tracker.newDraftId(),
                      routine: true,
                    ),
                  );
                },
              )
            : null,
        body: tasks.isEmpty
            ? TodoNote(words.trackerRoutineNone)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final each in tasks)
                    if (each.state != RoutineRowState.paused)
                      _row(context, words, main, each.task, each.state, now),
                  if (paused.isNotEmpty) ...[
                    _pausedFold(context, words, main, paused.length, open),
                    for (final each in paused)
                      if (open || each.task.number == here)
                        _row(context, words, main, each.task, each.state, now),
                  ],
                ],
              ),
      );
    },
  );

  /// The number of [project]'s task whose tab is on screen, if any.
  int? _hereNumber(String project) =>
      switch (widget.window?.trackerShown.value) {
        final shown? => switch (trackerTabOf(shown)) {
          (project: final tab, :final number) when tab == project => number,
          _ => null,
        },
        null => null,
      };

  /// The row over the [count] tasks on pause, «Paused · N» and the fold
  /// mark at the right, as an epic's row over its closed tasks has them
  /// ([TrackerGroupFoldEntry]): a press anywhere on it folds or unfolds
  /// them.
  Widget _pausedFold(
    BuildContext context,
    AppLocalizations words,
    String project,
    int count,
    bool open,
  ) {
    final theme = Theme.of(context);
    final quiet = trackerQuiet(theme, trackerHue(theme));
    final window = widget.window;
    return KeyedSubtree(
      key: const Key('tracker-periodic-paused-fold'),
      child: PlainPress(
        act: Act(OwnerAction.trackerView, what: ActOf.paused, on: !open),
        onPressed: window == null
            ? null
            : () {
                SideLetGo.of(context);
                window.setTrackerRoutinePausedShown(project, !open);
              },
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
              width: todoMarkWidth,
              height: rowActionHeight,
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
    final pill = state == RoutineRowState.idle
        ? ''
        : words.trackerRoutinePill(state.name);
    final last = task.last;
    final open = widget.links?.pressItem;
    return MouseRegion(
      key: Key('tracker-periodic-${task.number}'),
      onEnter: (_) => setState(() => _lit = task.number),
      onExit: (_) {
        if (_lit == task.number) setState(() => _lit = null);
      },
      child: PlainPress(
        act: null,
        onPressed: open == null ? null : () => open(project, task.number),
        child: DecoratedBox(
          decoration: trackerLitRow(theme, lit: _lit == task.number),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Padding(
              padding: trackerWordsPadding(context, title),
              child: TrackerNumbered(
                number: task.number,
                style: title,
                tint: tint,
                routine: trackerRoutineColour(theme.brightness),
                once: task.once,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (pill.isEmpty)
                      TrackerLeadTitle(text: task.title, style: title)
                    else
                      TrackerFirstLineBeside(
                        text: task.title,
                        style: title,
                        besideWidth: trackerPillWidth(context, pill),
                        beside: TrackerPill(
                          key: Key('tracker-periodic-pill-${task.number}'),
                          words: pill,
                          colour: routinePillColour(theme, state),
                          // Neither waits for the owner's press (task 152).
                          outlined:
                              state == RoutineRowState.paused ||
                              state == RoutineRowState.standing ||
                              state == RoutineRowState.awaitingAway,
                        ),
                      ),
                    // The row's alarm clock stands in the column before the
                    // number; the rule's line goes without a sign (task 324).
                    Text(
                      routineRuleLine(
                        words,
                        task,
                        now: now,
                        awayHold: widget.awayHold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: quiet,
                    ),
                    // A session's edit waits for the owner (task 334): a
                    // press takes its feed to the edit's card.
                    if (task.editsOpen > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TrackerOffersPill(
                            key: Key('tracker-periodic-edits-${task.number}'),
                            count: task.editsOpen,
                            onPressed: open == null
                                ? null
                                : () {
                                    widget.tracker?.askOffers(
                                      trackerTabPath(project, task.number),
                                    );
                                    open(project, task.number);
                                  },
                          ),
                        ),
                      ),
                    Text(
                      key: Key('tracker-periodic-last-${task.number}'),
                      switch (last) {
                        final last? => routineRunWords(words, last, now: now),
                        // A routine of one run has no first of its runs:
                        // its one run (task 393).
                        null when task.once && task.atWork =>
                          task.paused == null
                              ? words.trackerRoutineOnceRunning
                              : words.trackerRoutineOnceRunPaused,
                        null when task.once => words.trackerRoutineOnceNotYet,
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
            ),
          ),
        ),
      ),
    );
  }
}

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
