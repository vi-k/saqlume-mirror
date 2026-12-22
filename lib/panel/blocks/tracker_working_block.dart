import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../l10n/app_localizations.dart';
import '../../todo/todo_book.dart';
import '../../todo/todo_rows.dart' show TodoNote;
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_row_entries.dart';
import '../../tracker/tracker_rows.dart';
import '../../tracker/tracker_sessions.dart' show trackerHeardLive;
import '../../tracker/tracker_type_dialog.dart';
import '../../tracker/tracker_workflow_view.dart';
import '../../window/window_controller.dart';
import '../block_arrangement.dart';
import '../block_menu.dart';
import '../compact_block.dart';
import 'agent_marks.dart';

/// The tasks at work of the project whose console the centre shows, beside
/// the tracker block (task 82, «Блок „В работе“» of
/// `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`): those
/// at work, waiting for the owner and returned, a task of an epic in its
/// epic's section, and the epics and releases waiting at a gate, those
/// waiting first ([trackerWorkingPlaces]); the heading counts
/// [trackerWorkingItems]. The
/// person in the heading keeps only those waiting, one choice for the
/// window ([WindowLayout.trackerWaitingOnly]); the heading counts them all
/// and, never cut, how many wait. Its rows are the tracker block's: their
/// cards and presses work as there.
class TrackerWorkingBlock extends StatefulWidget {
  const TrackerWorkingBlock({
    super.key,
    required this.book,
    required this.window,
    this.links,
    this.tracker,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  /// Says whose console the centre shows, and takes a task's ▶ there.
  final TodoBook book;
  final WindowController window;

  /// Opens a row's tab beside the console.
  final ConsoleLinks? links;

  /// The trackers; none without a helper.
  final TrackerBook? tracker;

  /// As the tracker block's: see [TrackerRows.onHover].
  final void Function(
    String? id,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;
  final String? cardFor;
  final VoidCallback? onCardChanged;
  final VoidCallback? onCloseCard;

  @override
  State<TrackerWorkingBlock> createState() => _TrackerWorkingBlockState();
}

class _TrackerWorkingBlockState extends State<TrackerWorkingBlock> {
  /// The window's choice of all or those waiting: the block is built again
  /// when it changes, not on every fold and drag of the window.
  late ValueListenable<bool> _waitingOnly = _watchWaitingOnly();

  ValueListenable<bool> _watchWaitingOnly() =>
      widget.window.watch((layout) => layout.trackerWaitingOnly);

  @override
  void didUpdateWidget(TrackerWorkingBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.window, widget.window)) {
      _waitingOnly = _watchWaitingOnly();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.book, _waitingOnly, ?widget.tracker]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.book.shownProject;
      final tracker = widget.tracker;
      // As the tracker block says it: no console, no helper, no tracker.
      final note = project == null
          ? words.todoBlockNoConsole
          : tracker == null || !tracker.connected
          ? words.todoTrackerNeedsHelper
          : !tracker.hasFolder(project)
          ? words.trackerWorkingNoTracker
          : null;
      if (note != null || project == null || tracker == null) {
        return CompactBlock.body(
          title: words.blockTrackerWorking,
          body: TodoNote(note!),
        );
      }
      return _block(context, words, project, tracker);
    },
  );

  Widget _block(
    BuildContext context,
    AppLocalizations words,
    String project,
    TrackerBook tracker,
  ) {
    final list = tracker.list(project);
    final only = _waitingOnly.value;
    bool heardLive(TrackerItem item) =>
        trackerHeardLive(item, tracker.sessions);
    final all = list == null
        ? null
        : trackerWorkingItems(list, waitingOnly: false, heardLive: heardLive);
    final waiting = list == null
        ? 0
        : trackerWorkingItems(
            list,
            waitingOnly: true,
            heardLive: heardLive,
          ).length;
    final theme = Theme.of(context);
    // Places, not the count: a led epic with no task stands here though the
    // heading counts no epic but one at a gate (task 168).
    final none =
        list != null &&
        trackerWorkingPlaces(
          list,
          waitingOnly: only,
          heardLive: heardLive,
        ).isEmpty;
    // A new task is asked for in a tab, so only where tabs open.
    final tab = widget.links?.tab;
    final block = CompactBlock.body(
      title: all == null
          ? words.blockTrackerWorking
          : words.trackerWorkingBlock(all.length),
      // «· ждут M», never cut: the count gives way.
      titleEnd: waiting > 0 ? words.trackerWorkingWaiting(waiting) : null,
      titleAction: BlockAction.sign(
        key: const Key('tracker-working-waiting'),
        sign: AgentMark(
          AgentSign.person,
          size: 12,
          color: only ? theme.colorScheme.primary : null,
        ),
        tooltip: only
            ? words.trackerWorkingShowAll
            : words.trackerWorkingShowWaiting,
        act: Act(OwnerAction.trackerView, what: ActOf.waitingOnly, on: !only),
        onPressed: () => widget.window.setTrackerWaitingOnly(!only),
      ),
      body: none
          ? TodoNote(
              only ? words.trackerWorkingNoneWaiting : words.trackerWorkingNone,
            )
          : TrackerRows(
              project: project,
              book: tracker,
              window: widget.window,
              view: TrackerRowsView.working,
              // An epic here is led or at a gate, and its tasks stand with
              // it (task 168): the new one stays in this block, which has
              // no filter, and the rows bring it into view.
              onAdd: tab == null
                  ? null
                  : (epic) {
                      widget.onCloseCard?.call();
                      tab(
                        trackerNewTabPath(
                          list?.project ?? project,
                          tracker.newDraftId(),
                          epic: epic,
                        ),
                      );
                    },
              onSend: widget.book.shownSend,
              // At its place in the centre: the console of the session at
              // work on it (task 125), its Conversation first (task 238).
              onOpen: (number) =>
                  widget.links?.pressNumber(list?.project ?? project, number),
              onHover: widget.onHover,
              cardFor: widget.cardFor,
              onCardChanged: widget.onCardChanged,
              onOpenItem: widget.links?.trackerNumber,
              onCloseCard: widget.onCloseCard,
            ),
    );
    final links = widget.links;
    if (links == null || BlockMenuSlot.take(context) == null) return block;
    return BlockMenuSlot(
      button: BlockMenuButton(
        kind: CompactBlockKind.trackerWorking,
        window: widget.window,
        extra: [
          // The project's copy of the workflow, or the shared one: «⋯ блока
          // трекера» of `docs/records/2026-11-30-tracker-stages-design.md`,
          // in In progress since «"Порядок работы проекта" перенеси в блок
          // "В работе"» (the owner, task 125).
          MenuItemButton(
            key: const Key('todo-tracker-workflow'),
            style: panelMenuItemStyle(theme),
            overflowAxis: inCardOverflow,
            onPressed: acted(
              const Act(OwnerAction.workflowPress, what: ActOf.open),
              tracker.connected
                  ? () {
                      widget.onCloseCard?.call();
                      unawaited(
                        showTrackerWorkflowDialog(
                          context,
                          call: (action, {scope}) =>
                              tracker.workflow(project, action, scope: scope),
                          viewFile: links.viewFile,
                          editFile: links.editFile,
                          // The owner's file or the language, and the
                          // project's own file, which its tracker's revision
                          // moves with.
                          changes: tracker,
                          mark: () => (
                            tracker.workflowMark,
                            tracker.list(project)?.revision,
                          ),
                        ),
                      );
                    }
                  : null,
            ),
            child: Text(words.todoTrackerWorkflow),
          ),
          // A type of task of the project's own (task 424): a project with
          // no type at all has it too, so its first type is made here.
          MenuItemButton(
            key: const Key('todo-tracker-new-type'),
            style: panelMenuItemStyle(theme),
            overflowAxis: inCardOverflow,
            onPressed: acted(
              const Act(OwnerAction.workflowPress, what: ActOf.newType),
              tracker.connected
                  ? () {
                      widget.onCloseCard?.call();
                      unawaited(
                        showTrackerNewTypeDialog(
                          context,
                          workflow: tracker.list(project)?.workflow,
                          access: TrackerTypeAccess.of(
                            tracker,
                            project,
                            editFile: links.editFile,
                          ),
                        ),
                      );
                    }
                  : null,
            ),
            child: Text(words.trackerTypeNewMenu),
          ),
        ],
      ),
      carried: BlockMenuSlot.carriedOf(context),
      child: block,
    );
  }
}
