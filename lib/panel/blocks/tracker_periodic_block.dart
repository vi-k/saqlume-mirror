import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../console/console_link.dart';
import '../../core/model/periodic_task.dart';
import '../../l10n/app_localizations.dart';
import '../../todo/todo_book.dart';
import '../../todo/todo_rows.dart' show TodoNote;
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_periodic_words.dart';
import '../../tracker/tracker_pill.dart';
import '../../tracker/tracker_row_parts.dart';
import '../compact_block.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show markCalling, markMoving;

/// The periodic tasks of the project whose console the centre shows (task
/// 84), under In Progress in the To Do tab: each with its pill, its rule
/// and next time, and its last run; a press opens its tab. They come from
/// the helper's summary in the snapshot ([PeriodicTaskSummary]), not the
/// tracker: the helper keeps the schedule of every project.
class TrackerPeriodicBlock extends StatefulWidget {
  const TrackerPeriodicBlock({
    super.key,
    required this.book,
    required this.tasks,
    this.links,
    this.tracker,
  });

  /// Says whose console the centre shows.
  final TodoBook book;

  /// The periodic tasks of every project, as the last snapshot says them.
  final List<PeriodicTaskSummary> tasks;

  /// Opens a row's tab beside the console.
  final ConsoleLinks? links;

  /// The trackers: which project the console's folder is, and whether a
  /// session waits for the owner; none without a helper.
  final TrackerBook? tracker;

  @override
  State<TrackerPeriodicBlock> createState() => _TrackerPeriodicBlockState();
}

class _TrackerPeriodicBlockState extends State<TrackerPeriodicBlock> {
  /// The row under the pointer, by number.
  int? _lit;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.book, ?widget.tracker]),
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
          title: words.blockTrackerPeriodic,
          body: TodoNote(note!),
        );
      }
      // The tracker's project: a worktree's console reads the main
      // checkout's tracker.
      final main = tracker.list(project)?.project ?? project;
      final tasks = [
        for (final task in widget.tasks)
          if (task.project == main) task,
      ]..sort((a, b) => a.number.compareTo(b.number));
      return CompactBlock.body(
        title: words.trackerPeriodicBlock(tasks.length),
        body: tasks.isEmpty
            ? TodoNote(words.trackerPeriodicNone)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final task in tasks)
                    _row(context, words, tracker, main, task),
                ],
              ),
      );
    },
  );

  Widget _row(
    BuildContext context,
    AppLocalizations words,
    TrackerBook tracker,
    String project,
    PeriodicTaskSummary task,
  ) {
    final theme = Theme.of(context);
    final now = clock.now();
    final state = PeriodicRowState.of(
      task,
      now,
      waitsForOwner: (holder) =>
          tracker.sessions?.console(holder)?.askingOwner ?? false,
    );
    final tint = trackerHue(theme);
    final title = trackerName(theme, tint);
    final quiet = smaller(
      theme,
      theme.textTheme.bodySmall,
    )?.copyWith(color: trackerQuiet(theme, tint));
    final pill = state == PeriodicRowState.idle
        ? ''
        : words.trackerPeriodicPill(state.name);
    final last = task.last;
    final open = widget.links?.pressItem;
    return MouseRegion(
      key: Key('tracker-periodic-${task.number}'),
      onEnter: (_) => setState(() => _lit = task.number),
      onExit: (_) {
        if (_lit == task.number) setState(() => _lit = null);
      },
      child: PlainPress(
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
                          colour: periodicPillColour(theme, state),
                          outlined: state == PeriodicRowState.paused,
                        ),
                      ),
                    Row(
                      children: [
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 4),
                          child: AgentMark(
                            AgentSign.repeat,
                            size: (quiet?.fontSize ?? 11) * 0.9,
                            color: quiet?.color,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            periodicRuleLine(words, task, now: now),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: quiet,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      switch (last) {
                        final last? => periodicRunWords(words, last, now: now),
                        // The first run going is no run «not yet» (the
                        // owner's word, 2026-12-14).
                        null when task.atWork => words.trackerPeriodicFirstRun,
                        null => words.trackerPeriodicNoRuns,
                      },
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: quiet,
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
Color periodicPillColour(ThemeData theme, PeriodicRowState state) =>
    switch (state) {
      PeriodicRowState.running => markMoving(theme.brightness),
      PeriodicRowState.waitingForYou ||
      PeriodicRowState.conditionMet => markCalling(theme.brightness),
      PeriodicRowState.commandChanged ||
      PeriodicRowState.overdue => theme.colorScheme.error,
      PeriodicRowState.paused ||
      PeriodicRowState.idle => theme.colorScheme.onSurfaceVariant,
    };
