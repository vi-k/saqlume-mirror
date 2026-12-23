import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/search_field.dart';
import '../../todo/todo_book.dart';
import '../../todo/todo_rows.dart' show TodoNote;
import '../../todo/todo_text.dart' show todoBaseName;
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_filter.dart';
import '../../tracker/tracker_filter_menu.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_rows.dart';
import '../../window/window_controller.dart';
import '../block_fold.dart' show BlockNamesProject;
import '../compact_block.dart';
import 'agent_marks.dart';

/// A block of the tracker's tab of the project whose console the centre
/// shows: the Backlog, the Deferred or the Archive ([shelf]) (task 125, «Блоки
/// вкладки» of `docs/records/2026-12-05-tracker-tab-rework-design.md`). Its
/// heading names it and counts its tasks; the funnel ticks what its rows
/// show ([TrackerFilterMenu]), the magnifier opens the search line under
/// the heading, and while the filter hides tasks the heading says how many
/// and its cross shows them all again and empties the search. «+» of the
/// Backlog opens the tab of a new open task, of the Deferred one of a new
/// deferred task; the Archive has none. A task just added that the filter
/// hides is said under the heading of the block that holds it.
///
/// [lines] stand over the rows; [instead] stands in their place, the
/// tracker not being one the rows can show.
class TrackerShelfBlock extends StatefulWidget {
  const TrackerShelfBlock({
    super.key,
    required this.shelf,
    required this.project,
    required this.book,
    required this.tracker,
    required this.window,
    this.links,
    this.lines = const [],
    this.instead,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  final TrackerShelf shelf;

  /// The folder of the console the centre shows: the project or one of its
  /// worktrees.
  final String project;

  /// Takes a task's ▶ to the console the centre shows.
  final TodoBook book;
  final TrackerBook tracker;
  final WindowController window;

  /// Opens a row's tab, and the tab of a new task.
  final ConsoleLinks? links;

  final List<Widget> lines;
  final Widget? instead;

  /// As the rows': see [TrackerRows.onHover].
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
  State<TrackerShelfBlock> createState() => _TrackerShelfBlockState();
}

class _TrackerShelfBlockState extends State<TrackerShelfBlock> {
  /// The kinds each block's filter hides, which its funnel and the count of
  /// its heading follow.
  late ValueListenable<Map<String, Set<TrackerTypeKey?>>> _hiddenTypes =
      _watchHiddenTypes();

  ValueListenable<Map<String, Set<TrackerTypeKey?>>> _watchHiddenTypes() =>
      widget.window.watch((layout) => layout.trackerHiddenTypes);

  /// The periods of the date fields each block's filter hides and the date
  /// field each block stands by (task 425), which its funnel, its order's
  /// button and the count of its heading follow.
  late ValueListenable<
    ({
      Map<String, Map<String, Set<TrackerDatePeriod>>> periods,
      Map<String, String> order,
    })
  >
  _byDay = _watchByDay();

  ValueListenable<
    ({
      Map<String, Map<String, Set<TrackerDatePeriod>>> periods,
      Map<String, String> order,
    })
  >
  _watchByDay() => widget.window.watch(
    (layout) =>
        (periods: layout.trackerHiddenPeriods, order: layout.trackerRowOrder),
  );

  /// The projects whose Archive stands by number (task 136), which the
  /// order's button follows.
  late ValueListenable<Set<String>> _archiveByNumber = _watchArchiveByNumber();

  ValueListenable<Set<String>> _watchArchiveByNumber() =>
      widget.window.watch((layout) => layout.trackerArchiveByNumber);

  /// The tracker, by its main copy, whose search line the magnifier opened:
  /// the line takes the keys as it opens. The line stands too while the
  /// block's search keeps words, which outlive the block
  /// ([TrackerBook.search]).
  String? _searching;

  /// The task the window just added ([TrackerBook.justAdded]) and the
  /// filter that hid it when the block first said so ([_hiddenNew]).
  ({int number, TrackerFilter filter})? _newHiddenUnder;

  TrackerShelf get _shelf => widget.shelf;

  /// [base] as a key of this block's: the Backlog keeps the keys the one
  /// tracker block had ([TrackerShelf.keyOf]).
  String _key(String base) => _shelf.keyOf(base);

  @override
  void didUpdateWidget(TrackerShelfBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.window, widget.window)) {
      _hiddenTypes = _watchHiddenTypes();
      _byDay = _watchByDay();
      _archiveByNumber = _watchArchiveByNumber();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.tracker,
      _hiddenTypes,
      _byDay,
      _archiveByNumber,
    ]),
    builder: (context, _) => _block(context),
  );

  /// The number of the task the window just added ([TrackerBook.justAdded])
  /// while [filter] hides it in this block, the one that holds it
  /// ([TrackerPlacing]):
  /// the block says so under its heading (task 82). A change of the filter
  /// that still hides it takes the line away, and the book forgets the
  /// task; one that shows it leaves it to the rows, which scroll to it.
  int? _hiddenNew(
    TrackerBook tracker,
    String main,
    TrackerList list,
    TrackerFilter filter,
  ) {
    final number = tracker.justAdded(main);
    if (number == null) return null;
    final item = list.items.where((item) => item.number == number).firstOrNull;
    if (item == null ||
        !TrackerPlacing.of(list).holds(_shelf, item) ||
        filter.shows(item)) {
      return null;
    }
    final seen = _newHiddenUnder;
    if (seen != null && seen.number == number && seen.filter != filter) {
      // Not in the middle of a build: the book tells its listeners.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => tracker.dropJustAdded(main, number),
      );
      return null;
    }
    _newHiddenUnder = (number: number, filter: filter);
    return number;
  }

  /// «#N is hidden by the filter» and «Show», which shows every task again
  /// ([onShow]): the rows then scroll to the task.
  Widget _hiddenNewLine(
    BuildContext context,
    AppLocalizations words,
    int number, {
    required VoidCallback onShow,
  }) {
    final text = Theme.of(context).textTheme;
    return Padding(
      key: ValueKey(_key('tracker-new-hidden')),
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(words.trackerNewHidden(number), style: text.bodySmall),
          TextButton(
            key: ValueKey(_key('tracker-new-show')),
            style: TextButton.styleFrom(
              textStyle: text.bodySmall,
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: Size.zero,
            ),
            onPressed: acted(
              const Act(OwnerAction.trackerView, what: ActOf.showNew),
              onShow,
            ),
            child: Text(words.trackerNewShow),
          ),
        ],
      ),
    );
  }

  Widget _block(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final project = widget.project;
    final tracker = widget.tracker;
    final name = todoBaseName(project);
    final list = tracker.list(project);
    final main = list?.project ?? project;
    final archive = tracker.archive(main)?.rows ?? const <TrackerArchiveRow>[];
    final count = list == null
        ? null
        : trackerShelfCount(list, archive, _shelf);
    final shelf = _shelf.name;
    // «Бэклог · N», with the «·» every block of the panel has.
    final named = switch ((BlockNamesProject.of(context), count)) {
      (false, null) => words.trackerShelfBlock(shelf),
      (false, final count?) => words.trackerShelfBlockCount(shelf, count),
      (true, null) => words.trackerShelfBlockProject(shelf, name),
      (true, final count?) => words.trackerShelfBlockProjectCount(
        shelf,
        name,
        count,
      ),
    };
    final filter = list == null
        ? null
        : trackerFilterOf(widget.window.layout, tracker, list, shelf: _shelf);
    final hidden = list == null
        ? 0
        : trackerHiddenCount(list, archive, _shelf, filter!);
    final hiddenNew = list == null
        ? null
        : _hiddenNew(tracker, main, list, filter!);
    // «· скрыто M»: the tasks the filter keeps out of sight. Never cut: the
    // name gives way.
    final hiddenEnd = hidden > 0 ? words.trackerBlockHidden(hidden) : null;
    final rowsShown =
        widget.instead == null &&
        tracker.connected &&
        list != null &&
        list.git == TrackerGitState.ok;
    // A new task is asked for in a tab, so only where tabs open, and only
    // while the rows stand over a list that keeps its history.
    final tab = widget.links?.tab;
    final asks = tab != null && rowsShown;
    void openNew({int? epic}) {
      widget.onCloseCard?.call();
      // The rows show the whole block again: a new task carries no tag, and
      // rows narrowed to one would not show it.
      tracker.setTags(project, const {}, shelf: _shelf);
      final path = trackerNewTabPath(main, tracker.newDraftId(), epic: epic);
      if (_shelf == TrackerShelf.deferred) {
        // «+ в отложенных создаёт отложенную» (the owner's task 125).
        tracker.keepNewDraft(path, title: '', body: '', deferred: true);
      }
      tab?.call(path);
    }

    final searching =
        rowsShown &&
        (_searching == main || tracker.search(main, shelf: _shelf).isNotEmpty);
    void closeSearch() {
      tracker.setSearch(main, '', shelf: _shelf);
      setState(() => _searching = null);
    }

    // The cross and «Show» of a hidden new task: every kind, no tag, no
    // words.
    void showAll() {
      widget.window.setTrackerFilterUsual(_shelf.keyOf(main));
      tracker.setTags(main, const {}, shelf: _shelf);
      closeSearch();
    }

    final actions = [
      if (rowsShown) ...[
        if (TrackerRowOrderButton.shows(
          widget.window.layout,
          list,
          archive,
          _shelf,
        ))
          TrackerRowOrderButton(
            list: list,
            archive: archive,
            shelf: _shelf,
            window: widget.window,
            onOpen: widget.onCloseCard,
          ),
        TrackerFilterMenu(
          list: list,
          archive: archive,
          shelf: _shelf,
          filter: filter!,
          window: widget.window,
          book: tracker,
          onOpen: widget.onCloseCard,
        ),
        BlockAction.sign(
          key: ValueKey(_key('tracker-search')),
          sign: const AgentMark(AgentSign.magnifier, size: 12),
          tooltip: words.trackerSearchTip,
          act: Act(OwnerAction.searchToggle, what: _shelf, on: !searching),
          onPressed: searching
              ? closeSearch
              : () => setState(() => _searching = main),
        ),
        if (!filter.usual)
          BlockAction.sign(
            key: ValueKey(_key('tracker-filter-reset')),
            sign: const AgentMark(AgentSign.cross, size: 10),
            tooltip: words.trackerFilterReset,
            act: Act(
              OwnerAction.trackerView,
              what: ActOf.allTasks,
              place: _shelf,
            ),
            onPressed: showAll,
          ),
      ],
      if (asks && _shelf != TrackerShelf.archive)
        BlockAction.sign(
          key: ValueKey(_key('tracker-add')),
          sign: const AgentMark(AgentSign.plus, size: 12),
          // A project that offers no type of task makes none: its tab says
          // which file to mend in place of «Create» (task 424).
          tooltip: trackerDefaultType(list) == null
              ? words.trackerNewNoType
              : words.trackerAddTask,
          act: Act(OwnerAction.itemNew, what: ActOf.task, place: _shelf),
          onPressed: openNew,
        ),
    ];
    return CompactBlock.body(
      title: named,
      titleEnd: hiddenEnd,
      titleAction: actions.isEmpty
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: actions),
      // The tracker's rows are built as they show ([TrackerRows]): a
      // thousand archived tasks build the few in view (task 82).
      lazy: true,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ...widget.lines,
          if (hiddenNew != null)
            _hiddenNewLine(context, words, hiddenNew, onShow: showAll),
          if (searching)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SearchField(
                key: ValueKey(_key('tracker-search-$main')),
                name: _key('tracker-search'),
                style: Theme.of(context).textTheme.bodySmall,
                hint: words.trackerSearchHint,
                initial: tracker.search(main, shelf: _shelf),
                // Opened by the magnifier it takes the keys; built again
                // over words searched before, it waits for a press.
                takesKeys: _searching == main,
                onChanged: (typed) =>
                    tracker.setSearch(main, typed, shelf: _shelf),
                onClose: closeSearch,
              ),
            ),
          KeyedSubtree(
            key: ValueKey(
              _shelf == TrackerShelf.backlog
                  ? 'todo-block-tracker'
                  : 'tracker-block-${_shelf.name}',
            ),
            child:
                widget.instead ??
                (!tracker.connected
                    ? TodoNote(words.todoTrackerNeedsHelper)
                    : list?.git == TrackerGitState.missing
                    ? TodoNote(
                        keysAreLinux
                            ? words.trackerGitMissingLinux
                            : words.trackerGitMissing,
                      )
                    : list?.git == TrackerGitState.inProjectGit
                    ? TodoNote(words.trackerInProjectGit)
                    : TrackerRows(
                        project: project,
                        book: tracker,
                        window: widget.window,
                        view: TrackerRowsView.of(_shelf),
                        onAdd: tab == null || _shelf != TrackerShelf.backlog
                            ? null
                            : (epic) => openNew(epic: epic),
                        // «To the current session» of a task's ▶: the
                        // console the centre shows, as To Do's ▶ takes it
                        // there.
                        onSend: widget.book.shownSend,
                        // At its place in the centre: beside the console
                        // holding it, on its epic's page or on its own
                        // (task 125); the holding session's Conversation
                        // first (task 238).
                        onOpen: (number) =>
                            widget.links?.pressNumber(main, number),
                        onHover: widget.onHover,
                        cardFor: widget.cardFor,
                        onCardChanged: widget.onCardChanged,
                        onOpenItem: widget.links?.trackerNumber,
                        onCloseCard: widget.onCloseCard,
                      )),
          ),
        ],
      ),
    );
  }
}

/// The Deferred or the Archive of the tracker's tab as a block of the panel
/// ([CompactBlockKind.trackerDeferred], [CompactBlockKind.trackerArchive]):
/// with no console, no helper or no tracker it says so as In progress does;
/// otherwise [TrackerShelfBlock].
class TrackerShelfPanelBlock extends StatelessWidget {
  const TrackerShelfPanelBlock({
    super.key,
    required this.shelf,
    required this.book,
    required this.window,
    this.links,
    this.tracker,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  final TrackerShelf shelf;

  /// Says whose console the centre shows, and takes a task's ▶ there.
  final TodoBook book;
  final WindowController window;
  final ConsoleLinks? links;

  /// The trackers; none without a helper.
  final TrackerBook? tracker;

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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([book, ?tracker]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = book.shownProject;
      final tracker = this.tracker;
      // As In progress says it: no console, no helper, no tracker.
      final note = project == null
          ? words.todoBlockNoConsole
          : tracker == null || !tracker.connected
          ? words.todoTrackerNeedsHelper
          : !tracker.hasFolder(project)
          ? words.trackerWorkingNoTracker
          : null;
      if (note != null || project == null || tracker == null) {
        return CompactBlock.body(
          title: words.trackerShelfBlock(shelf.name),
          body: TodoNote(note!),
        );
      }
      return TrackerShelfBlock(
        shelf: shelf,
        project: project,
        book: book,
        tracker: tracker,
        window: window,
        links: links,
        onHover: onHover,
        cardFor: cardFor,
        onCardChanged: onCardChanged,
        onCloseCard: onCloseCard,
      );
    },
  );
}
