import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/row_parts.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_filter.dart';
import '../../tracker/tracker_filter_menu.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_row_entries.dart';
import '../../tracker/tracker_rows.dart';
import '../../tracker/tracker_sessions.dart' show trackerHeardLive;
import '../../window/shown_project.dart';
import '../../window/window_controller.dart';
import '../block_arrangement.dart';
import '../block_fold.dart' show BlockFold, BlockTab;
import '../block_menu.dart';
import '../compact_block.dart';
import 'agent_marks.dart';
import 'tracker_block_search.dart';
import 'tracker_new_hidden.dart';

/// The tasks at work of the project whose console the centre shows, beside
/// the tracker block (task 82, «Блок „В работе“» of
/// `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`): those
/// at work, waiting for the owner and returned, a task of an epic in its
/// epic's section, the epics and releases waiting at a gate and the epics
/// asking the owner, those waiting first ([trackerWorkingPlaces]); the heading counts
/// [trackerWorkingItems]. The
/// person in the heading keeps only those waiting, one choice for the
/// window ([WindowLayout.trackerWaitingOnly]); the heading counts them all
/// and, never cut, how many wait. Where its tasks have a date field, it has
/// the order's button and the funnel of the periods of the Backlog (task
/// 448), its choice its own ([TrackerShelf.working]); the funnel says how
/// many tasks it hides, and the cross beside it shows them again. Its rows are the tracker block's: their
/// cards and presses work as there.
class TrackerWorkingBlock extends StatefulWidget {
  const TrackerWorkingBlock({
    super.key,
    required this.shown,
    required this.window,
    this.links,
    this.tracker,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  /// Says whose console the centre shows, and takes a task's ▶ there.
  final ShownProject shown;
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

  /// The periods each block's filter hides and the date field it stands by
  /// (task 448), which the heading and the words of an empty block follow.
  late ValueListenable<Object> _byDay = _watchByDay();

  ValueListenable<Object> _watchByDay() => widget.window.watch(
    (layout) => (layout.trackerHiddenPeriods, layout.trackerRowOrder),
  );

  /// The task just added that the funnel hides, said under the heading.
  final _newHidden = TrackerNewHidden();

  /// The magnifier and the line it opens (task 596).
  late final _search = TrackerBlockSearch(TrackerShelf.working, setState);

  @override
  void didUpdateWidget(TrackerWorkingBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.window, widget.window)) {
      _waitingOnly = _watchWaitingOnly();
      _byDay = _watchByDay();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.shown,
      _waitingOnly,
      _byDay,
      ?widget.tracker,
    ]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.shown.project;
      final tracker = widget.tracker;
      // As the tracker block says it: no console, no helper, no tracker.
      final note = project == null
          ? words.blockNoConsole
          : tracker == null || !tracker.connected
          ? words.trackerNeedsHelper
          : !tracker.hasFolder(project)
          ? words.trackerWorkingNoTracker
          : null;
      if (note != null || project == null || tracker == null) {
        return CompactBlock.body(
          title: words.blockTrackerWorking,
          body: BlockNote(note!),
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
    final main = list?.project ?? project;
    final archive = tracker.archive(main)?.rows ?? const <TrackerArchiveRow>[];
    final filter = list == null
        ? const TrackerFilter()
        : trackerFilterOf(
            widget.window.layout,
            tracker,
            list,
            shelf: TrackerShelf.working,
            words: words,
          );
    // Places, not the count: a led epic with no task stands here though the
    // heading counts no epic but one waiting for the owner (task 168).
    bool nothing(TrackerFilter filter) =>
        list != null &&
        trackerWorkingPlaces(
          list,
          waitingOnly: only,
          heardLive: heardLive,
          archive: archive,
          filter: filter,
        ).isEmpty;
    final none = nothing(filter);
    final newHidden = list == null
        ? null
        : _newHidden.of(tracker, list, TrackerShelf.working, filter);
    // The cross and «Show»: the order and the person are not the funnel's.
    void showAll() {
      widget.window.setTrackerFilterUsual(TrackerShelf.working.keyOf(main));
      _search.close(tracker, main);
    }

    final fold = BlockFold.take(context);
    final searches = list != null && list.git == TrackerGitState.ok;
    // A new task is asked for in a tab, so only where tabs open.
    final tab = widget.links?.tab;
    final block = CompactBlock.body(
      title: all == null
          ? words.blockTrackerWorking
          : words.trackerWorkingBlock(all.length),
      // «· ждут M», never cut: the count gives way.
      titleEnd: waiting > 0 ? words.trackerWorkingWaiting(waiting) : null,
      titleAction: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (list != null)
            ..._filterActions(
              words,
              list,
              archive,
              filter,
              heardLive,
              searches: searches,
              fold: fold,
              showAll: showAll,
            ),
          BlockAction.sign(
            key: const Key('tracker-working-waiting'),
            sign: AgentMark(
              AgentSign.person,
              size: 12,
              color: only ? theme.colorScheme.primary : null,
            ),
            tooltip: only
                ? words.trackerWorkingShowAll
                : words.trackerWorkingShowWaiting,
            toggle: (name: words.trackerWorkingShowWaiting, on: only),
            act: Act(
              OwnerAction.trackerView,
              what: ActOf.waitingOnly,
              on: !only,
            ),
            onPressed: () => widget.window.setTrackerWaitingOnly(!only),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (newHidden != null)
            TrackerNewHiddenLine(
              shelf: TrackerShelf.working,
              number: newHidden,
              onShow: () {
                showAll();
                // «Show» promises the task, and a new one waits for nobody:
                // the person would hide it still.
                widget.window.setTrackerWaitingOnly(false);
              },
            ),
          if (searches && _search.shown(tracker, main, fold))
            _search.line(context, words, tracker, main),
          // Keyed: the lines over them come and go, the rows stay.
          KeyedSubtree(
            key: const Key('tracker-working-rows'),
            child: none
                ? BlockNote(
                    filter.narrows && !nothing(const TrackerFilter())
                        ? words.trackerAllHidden
                        : only
                        ? words.trackerWorkingNoneWaiting
                        : words.trackerWorkingNone,
                  )
                : TrackerRows(
                    project: project,
                    book: tracker,
                    window: widget.window,
                    view: TrackerRowsView.working,
                    // An epic here is led or waits for the owner, and its tasks
                    // stand with it (task 168): the new one stays in this block, and the rows
                    // bring it into view, or the block says its funnel hides it.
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
                    onSend: widget.shown.send,
                    // At its place in the centre: the console of the session at
                    // work on it (task 125), its Conversation first (task 238).
                    onOpen: (number) => widget.links?.pressNumber(
                      list?.project ?? project,
                      number,
                    ),
                    onHover: widget.onHover,
                    cardFor: widget.cardFor,
                    onCardChanged: widget.onCardChanged,
                    onOpenItem: widget.links?.trackerNumber,
                    onAddress: switch (widget.links) {
                      final links? => (address) => unawaited(
                        links.open('$address'),
                      ),
                      null => null,
                    },
                    onCloseCard: widget.onCloseCard,
                  ),
          ),
        ],
      ),
    );
    final links = widget.links;
    if (links == null || BlockMenuSlot.take(context) == null) return block;
    return BlockMenuSlot(
      button: BlockMenuButton(
        kind: CompactBlockKind.trackerWorking,
        panel: BlockTab.of(context),
        window: widget.window,
      ),
      carried: BlockMenuSlot.carriedOf(context),
      child: block,
    );
  }

  /// The order's button and the funnel (task 448), each only where a task of
  /// the block has a date field, or while the owner's choice stands, to be
  /// taken back, the magnifier (task 596), and the cross while the funnel
  /// hides. Words typed only light the magnifier: a narrow panel has no room
  /// for a number or a cross of theirs, and the search line has its own. So
  /// the funnel's number is of what it hides alone.
  List<Widget> _filterActions(
    AppLocalizations words,
    TrackerList list,
    List<TrackerArchiveRow> archive,
    TrackerFilter filter,
    bool Function(TrackerItem item) heardLive, {
    required bool searches,
    required BlockFold? fold,
    required VoidCallback showAll,
  }) {
    const shelf = TrackerShelf.working;
    final tracker = widget.tracker!;
    bool waits(TrackerItem item) =>
        trackerWaitsForOwner(item, list.workflow, heardLive: heardLive(item));
    final funnel = filter.withoutWords;
    return [
      if (TrackerRowOrderButton.shows(
        widget.window.layout,
        list,
        archive,
        shelf,
        waits: waits,
      ))
        TrackerRowOrderButton(
          list: list,
          archive: archive,
          shelf: shelf,
          window: widget.window,
          waits: waits,
          onOpen: widget.onCloseCard,
        ),
      if (TrackerFilterMenu.showsInProgress(
        list,
        archive,
        filter,
        waits: waits,
      ))
        TrackerFilterMenu(
          list: list,
          archive: archive,
          shelf: shelf,
          filter: filter,
          window: widget.window,
          book: tracker,
          waits: waits,
          hidden: trackerHiddenCount(
            list,
            archive,
            shelf,
            funnel,
            waits: waits,
          ),
          onOpen: widget.onCloseCard,
        ),
      if (searches)
        _search.sign(
          words,
          tracker,
          list.project,
          fold,
          colour: filter.searches
              ? Theme.of(context).colorScheme.primary
              : null,
        ),
      if (!funnel.usual)
        BlockAction.sign(
          key: ValueKey(shelf.keyOf('tracker-filter-reset')),
          sign: const AgentMark(AgentSign.cross, size: 10),
          tooltip: words.trackerFilterReset,
          act: const Act(
            OwnerAction.trackerView,
            what: ActOf.allTasks,
            place: shelf,
          ),
          onPressed: showAll,
        ),
    ];
  }
}
