import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_link.dart';
import '../../console/project_history.dart';
import '../../l10n/app_localizations.dart';
import '../../project/git_ignore_offers.dart';
import '../../project/git_watch.dart';
import '../../shared/row_parts.dart';
import '../../shared/window_measure.dart';
import '../../tracker/todo_file.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_filter.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_rows.dart';
import '../../tracker/tracker_start_offer.dart';
import '../../window/shown_project.dart';
import '../../window/window_controller.dart';
import '../block_arrangement.dart';
import '../block_menu.dart';
import '../compact_block.dart';
import '../git_ignore_line.dart';
import 'tracker_routine_block.dart' show RoutineTerminals;
import 'tracker_shelf_block.dart';

/// What the blocks of the project shown read and change: which project it is,
/// the layout, what opens a file or a tab, and the project's tracker.
typedef TrackerBlockSources = ({
  ShownProject shown,
  WindowController window,

  /// Whether git keeps `.tracker` ([GitIgnoreLine]).
  GitIgnoreOffers ignore,
  ConsoleLinks? links,

  /// The window's watch of the console's checkout, which the Git block
  /// shares; null where there is none.
  GitWatch? git,

  /// Tells that a repository was made or taken away there ([GitPresence]);
  /// null where nothing watches for one.
  Listenable? repository,

  /// The window's task trackers; null where there are none.
  TrackerBook? tracker,

  /// The window's terminals the routines' commands go in (task 522).
  RoutineTerminals? routineTerminals,
});

/// The Backlog of the tracker of the project whose console is in the centre
/// ([ShownProject.project]): its open tasks, counted in the heading
/// ([TrackerShelfBlock]). On the heading stand the switch that shows the
/// closed tasks or hides them, with their count, and «+», which opens the
/// field of a new task; «New epic» is in the block's ⋯. While git neither
/// keeps nor ignores `.tracker`, the offer to put it in `.gitignore` stands
/// over the rows ([GitIgnoreLine]).
///
/// A project with no tracker is offered one ([TrackerStartOffer]), and where
/// none may be kept the block says why. With no session's console in the
/// centre it says so in one line.
class TrackerBacklogBlock extends StatefulWidget {
  const TrackerBacklogBlock({
    super.key,
    required this.shown,
    required this.window,
    required this.ignore,
    this.links,
    this.tracker,
    this.findImport = findTodoImport,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  final ShownProject shown;
  final WindowController window;
  final GitIgnoreOffers ignore;

  /// What opens a row's tab; none, no such items.
  final ConsoleLinks? links;

  /// The window's task trackers.
  final TrackerBook? tracker;

  /// Finds the file whose tasks a new tracker takes ([TrackerStartOffer]).
  final TodoImportFinder findImport;

  /// The panel's card beside a tracker task's row ([TrackerRows.onHover]).
  final void Function(
    String? id,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;

  /// The id of the row whose card is open ([TrackerRows.cardFor]).
  final String? cardFor;

  /// The tracker changed while a card of its rows is open: draw it again.
  final VoidCallback? onCardChanged;

  /// Closes the card ([TrackerRows.onCloseCard]).
  final VoidCallback? onCloseCard;

  @override
  State<TrackerBacklogBlock> createState() => _TrackerBacklogBlockState();
}

class _TrackerBacklogBlockState extends State<TrackerBacklogBlock> {
  /// Why the last start of a tracker, for the project it names, did not go
  /// all the way: shown over the block until the next start. The import is
  /// not atomic, so after a refusal part of the tasks may be in the tracker;
  /// nothing is retried.
  ({String project, String text})? _refusal;

  /// «Untrack» was pressed and git has not answered yet: a second press
  /// waits for it.
  var _untracking = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.shown,
      widget.ignore,
      ?widget.tracker,
    ]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.shown.project;
      final tracker = widget.tracker;
      if (project != null && tracker != null && tracker.hasFolder(project)) {
        return _trackerBlock(context, project, tracker);
      }
      return CompactBlock.body(
        title: words.trackerShelfBlock(TrackerShelf.backlog.name),
        body: project == null
            ? BlockNote(words.blockNoConsole)
            : tracker == null
            ? BlockNote(words.trackerNeedsHelper)
            : !tracker.canKeep(project)
            ? BlockNote(
                projectOf(project) == '/'
                    ? words.trackerNotAtRoot
                    : words.trackerNotAtHome,
              )
            : _offer(context, project, tracker),
      );
    },
  );

  /// The offer of a tracker for [project], over it why the last start was
  /// refused.
  Widget _offer(
    BuildContext context,
    String project,
    TrackerBook tracker,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      _refusalLine(context, project),
      TrackerStartOffer(
        key: ValueKey(project),
        project: project,
        tracker: tracker,
        chosen: widget.window.layout.todoFiles,
        find: widget.findImport,
        onRefused: (text) {
          if (!mounted) return false;
          // Another project's console is shown by now.
          if (text != null && widget.shown.project != project) return false;
          setState(
            () =>
                _refusal = text == null ? null : (project: project, text: text),
          );
          return true;
        },
        builder: (context, start) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (start.missing case final missing?) BlockNote(missing),
            BlockNote(start.says),
            Padding(
              // The words of the button start where the note's do.
              padding: EdgeInsets.only(
                left:
                    WindowMeasure.of(context)(rowMarkWidth) +
                    rowMarkGap -
                    _buttonRoom,
              ),
              child: TextButton(
                key: const Key('tracker-start'),
                style: TextButton.styleFrom(
                  textStyle: Theme.of(context).textTheme.bodySmall,
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: _buttonRoom),
                  minimumSize: Size.zero,
                ),
                onPressed: start.onPressed,
                child: Text(start.label),
              ),
            ),
            if (start.why case final why?) BlockNote(why),
          ],
        ),
      ),
    ],
  );

  static const double _buttonRoom = 6;

  /// The line of a refusal to start [project]'s tracker, if there is one.
  Widget _refusalLine(BuildContext context, String project) {
    final refusal = _refusal;
    if (refusal == null || refusal.project != project) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        refusal.text,
        key: const Key('tracker-start-refused'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
      ),
    );
  }

  /// The block of [project], which keeps its tasks in a tracker: the
  /// Backlog of the tracker's tab ([TrackerShelfBlock], task 125), or while
  /// the helper is away a line that it needs it. A tracker that cannot keep
  /// its history says why instead of its rows: git missing, or the
  /// project's git tracking `.tracker`, with a button that untracks it.
  /// «New epic» of the ⋯ opens the tab of a new epic, and the ⋯ holds what
  /// the tracker as a whole has: its folder in the Finder, its workflow, its
  /// removal.
  Widget _trackerBlock(
    BuildContext context,
    String project,
    TrackerBook tracker,
  ) {
    final words = AppLocalizations.of(context)!;
    final list = tracker.list(project);
    final main = list?.project ?? project;
    final tab = widget.links?.tab;
    final asks =
        tab != null &&
        tracker.connected &&
        list != null &&
        list.git == TrackerGitState.ok;
    void openNewEpic() {
      widget.onCloseCard?.call();
      tracker.setTags(project, const {});
      tab?.call(trackerNewTabPath(main, tracker.newDraftId(), isEpic: true));
    }

    final ignore = widget.ignore;
    final ignored = '${projectOf(project)}/.tracker';
    final offered = ignore.offers(ignored);
    final block = TrackerShelfBlock(
      shelf: TrackerShelf.backlog,
      project: project,
      shown: widget.shown,
      tracker: tracker,
      window: widget.window,
      links: widget.links,
      lines: [
        if (offered) ...[
          GitIgnoreLine(ignore: ignore, path: ignored),
          const SizedBox(height: 4),
        ],
        _refusalLine(context, project),
      ],
      instead: tracker.connected && list?.git == TrackerGitState.inProjectGit
          ? _inProjectGit(context, words, project, tracker)
          : null,
      onHover: widget.onHover,
      cardFor: widget.cardFor,
      onCardChanged: widget.onCardChanged,
      onCloseCard: widget.onCloseCard,
    );
    if (BlockMenuSlot.take(context) == null) return block;
    return BlockMenuSlot(
      button: BlockMenuButton(
        kind: CompactBlockKind.trackerBacklog,
        window: widget.window,
        extra: [
          if (tab != null) ...[
            MenuItemButton(
              key: const Key('backlog-new-epic'),
              style: panelMenuItemStyle(Theme.of(context)),
              overflowAxis: inCardOverflow,
              onPressed: acted(
                const Act(OwnerAction.itemNew, what: ActOf.epic),
                asks ? openNewEpic : null,
              ),
              child: Text(words.trackerNewEpic),
            ),
          ],
          if (ignore.untracked(ignored))
            MenuItemButton(
              key: const Key('git-ignore-file'),
              style: panelMenuItemStyle(Theme.of(context)),
              overflowAxis: inCardOverflow,
              onPressed: acted(
                const Act(OwnerAction.trackerPress, what: ActOf.ignore),
                () => unawaited(ignore.add(ignored)),
              ),
              child: Text(words.gitIgnoreAdd),
            ),
          // No «Show in Finder»: «убери из меню бэклога "Показать в Finder"»;
          // the project's workflow is In progress's: «"Порядок работы
          // проекта" перенеси в блок "В работе"»; and deleting the tracker is
          // «Tools»'s, «"Удалить трекер" перенеси в Инструменты» (the owner,
          // task 125). See [askToRemoveTracker].
        ],
      ),
      carried: BlockMenuSlot.carriedOf(context),
      child: block,
    );
  }

  /// Instead of the rows of a tracker the project's git tracks: why its
  /// history cannot be kept, and «Untrack», which takes `.tracker` off the
  /// project's git and puts it in its `.gitignore` ([GitIgnoreOffers.untrack]).
  /// The helper reads the git again with the list; one it refused stays a
  /// line over the block.
  Widget _inProjectGit(
    BuildContext context,
    AppLocalizations words,
    String project,
    TrackerBook tracker,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        BlockNote(words.trackerInProjectGit),
        TextButton(
          key: const Key('tracker-untrack'),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            textStyle: theme.textTheme.bodySmall,
          ),
          onPressed: acted(
            const Act(OwnerAction.trackerPress, what: ActOf.untrack),
            () => unawaited(_untrack(project, tracker)),
          ),
          child: Text(words.trackerUntrack),
        ),
      ],
    );
  }

  Future<void> _untrack(String project, TrackerBook tracker) async {
    if (_untracking) return;
    final words = AppLocalizations.of(context)!;
    setState(() => _refusal = null);
    _untracking = true;
    final bool done;
    try {
      done = await widget.ignore.untrack(projectOf(project));
    } finally {
      _untracking = false;
    }
    if (!mounted) return;
    if (done) {
      unawaited(tracker.watch(project));
    } else {
      setState(
        () => _refusal = (project: project, text: words.trackerUntrackFailed),
      );
    }
  }
}
