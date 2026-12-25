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
    show
        TrackerGitState,
        TrackerRoutineArchiveRow,
        TrackerRoutineKey,
        trackerNewTabPath,
        trackerTabOf,
        trackerTabPath;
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
  /// The key of the routine whose row is under the pointer.
  String? _lit;

  /// The key of the closed routine whose row is under the pointer.
  String? _litClosed;

  /// The projects whose tasks on pause are unfolded, which the group
  /// follows.
  late ValueListenable<Set<String>>? _pausedShown = _watchPausedShown();

  ValueListenable<Set<String>>? _watchPausedShown() =>
      widget.window?.watch((layout) => layout.trackerRoutinePausedShown);

  /// The projects whose closed routines are unfolded (task 426).
  late ValueListenable<Set<String>>? _closedShown = _watchClosedShown();

  ValueListenable<Set<String>>? _watchClosedShown() =>
      widget.window?.watch((layout) => layout.trackerRoutineClosedShown);

  @override
  void didUpdateWidget(TrackerRoutineBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.window, widget.window)) {
      _pausedShown = _watchPausedShown();
      _closedShown = _watchClosedShown();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.book,
      ?widget.tracker,
      ?_pausedShown,
      ?_closedShown,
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
      ]..sort((a, b) => a.task.key.compareTo(b.task.key));
      final paused = [
        for (final each in tasks)
          if (each.state == RoutineRowState.paused) each,
      ];
      final open = _pausedShown?.value.contains(main) ?? false;
      final here = _hereKey(main);
      // The routines' archive, by key, folded under its row (task 426).
      final closed = [...?tracker.list(project)?.routineArchive]
        ..sort((a, b) => a.key.compareTo(b.key));
      final closedOpen = _closedShown?.value.contains(main) ?? false;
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
        body: tasks.isEmpty && closed.isEmpty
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
                      if (open || each.task.key == here)
                        _row(context, words, main, each.task, each.state, now),
                  ],
                  if (closed.isNotEmpty) ...[
                    _fold(
                      context,
                      key: const Key('tracker-periodic-closed-fold'),
                      words: words.trackerRoutineClosedFold(closed.length),
                      open: closedOpen,
                      what: ActOf.closedRoutines,
                      onPressed: (window) => window
                          .setTrackerRoutineClosedShown(main, !closedOpen),
                    ),
                    for (final row in closed)
                      if (closedOpen || row.key == here)
                        _closedRow(context, main, row),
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
  /// them.
  Widget _pausedFold(
    BuildContext context,
    AppLocalizations words,
    String project,
    int count,
    bool open,
  ) => _fold(
    context,
    key: const Key('tracker-periodic-paused-fold'),
    words: words.trackerRoutinePausedFold(count),
    open: open,
    what: ActOf.paused,
    onPressed: (window) => window.setTrackerRoutinePausedShown(project, !open),
  );

  /// A row that folds a group of rows under it: its [words] and the fold
  /// mark at the right.
  Widget _fold(
    BuildContext context, {
    required Key key,
    required String words,
    required bool open,
    required ActOf what,
    required void Function(WindowController window) onPressed,
  }) {
    final theme = Theme.of(context);
    final quiet = trackerQuiet(theme, trackerHue(theme));
    final window = widget.window;
    return KeyedSubtree(
      key: key,
      child: PlainPress(
        act: Act(OwnerAction.trackerView, what: what, on: !open),
        onPressed: window == null ? null : () => onPressed(window),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: trackerWordsPadding(
                  context,
                  theme.textTheme.bodySmall,
                ),
                child: Text(
                  words,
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
      onEnter: (_) => setState(() => _litClosed = row.key),
      onExit: (_) {
        if (_litClosed == row.key) setState(() => _litClosed = null);
      },
      child: PlainPress(
        act: null,
        onPressed: open,
        child: DecoratedBox(
          decoration: trackerLitRow(theme, lit: _litClosed == row.key),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Padding(
              padding: trackerWordsPadding(context, title),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TrackerTypeMark(
                    type: null,
                    routine: trackerQuiet(theme, tint),
                    once: row.once,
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
            padding: const EdgeInsets.only(bottom: 2),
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
                    once: task.once,
                    style: title,
                  ),
                  Expanded(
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
                              key: Key('tracker-periodic-pill-${task.key}'),
                              words: pill,
                              colour: routinePillColour(theme, state),
                              // Neither waits for the owner's press (task 152).
                              outlined:
                                  state == RoutineRowState.paused ||
                                  state == RoutineRowState.standing ||
                                  state == RoutineRowState.awaitingAway,
                              onPlate: true,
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
                        Text(
                          key: Key('tracker-periodic-last-${task.key}'),
                          switch (last) {
                            final last? => routineRunWords(
                              words,
                              last,
                              now: now,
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
