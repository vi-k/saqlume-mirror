import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../console/console_link.dart';
import '../../console/project_history.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';
import '../../project/git_watch.dart';
import '../../todo/todo_book.dart';
import '../../todo/todo_ignore.dart';
import '../../todo/todo_pane.dart';
import '../../todo/todo_rows.dart';
import '../../todo/todo_text.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_filter.dart';
import '../../tracker/tracker_import.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_offers.dart' show trackerRefusalReason;
import '../../tracker/tracker_rows.dart';
import '../../window/window_controller.dart';
import '../block_arrangement.dart';
import '../block_fold.dart';
import '../block_menu.dart';
import '../compact_block.dart';
import 'tracker_routine_block.dart' show RoutineTerminals;
import 'tracker_shelf_block.dart';

/// What the To Do block reads and changes: the window's task files, the
/// layout that names each project's, the host's panels that choose one, and
/// what opens a file or shows it in the Finder.
typedef TodoBlockSources = ({
  TodoBook book,
  WindowController window,
  TodoChooser choose,
  ConsoleLinks? links,

  /// The window's watch of the console's checkout, which the Git block
  /// shares; null where there is none.
  GitWatch? git,

  /// The window's task trackers; null where there are none.
  TrackerBook? tracker,

  /// The window's terminals the routines' commands go in (task 522).
  RoutineTerminals? routineTerminals,
});

/// The node of «New task» of the To Do block under it, or of the offer of
/// files while that stands in its place. The window gives its own around
/// the right panel, so that ⌃⌘T, opening the To Do tab, hands the field or
/// the offer the keys; elsewhere the rows keep one of their own.
class TodoNewTaskFocus extends InheritedWidget {
  const TodoNewTaskFocus({super.key, required this.node, required super.child});

  final FocusNode node;

  static FocusNode? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TodoNewTaskFocus>()?.node;

  @override
  bool updateShouldNotify(TodoNewTaskFocus oldWidget) => node != oldWidget.node;
}

/// The tasks of the project whose console is in the centre
/// ([TodoBook.shownProject]), with the project's name and the count of its
/// open tasks in the heading; the triangle of a row sends its task to that
/// session ([TodoBook.shownSend]).
///
/// One block in whichever panel it stands, the console's by default: the
/// owner's word of 2026-11-02 made the console's To Do a panel of blocks, and
/// what its strip held came here. The rows are the tasks, one line each, and
/// «New task» under them ([TodoRows]); a box ticks or opens its task in the
/// book's document, which every view of the file follows. In a conflict the
/// choice of the file's text or the owner's stands over the rows
/// ([TodoConflictBar]); while the file is read nothing stands under the
/// heading. With no session's console in the centre, and for a project the
/// owner declined, the block says so in one line; a project not asked yet,
/// one whose file is gone or not UTF-8, and one whose file is being changed
/// get the offer of its files ([TodoProjectOffer]). Over the body stands what
/// a move to `TODO.md` that did not go all the way left to say
/// ([TodoMoveNoteLine]), and, while git neither keeps nor ignores the file,
/// the offer to put it in `.gitignore` ([TodoIgnoreLine]).
///
/// The block's ⋯ holds, under the panel's own items, what is given of
/// «Change file…», «Add to .gitignore», «Move to TODO.md», «Open in editor»,
/// «Show in Finder» and «Don't keep tasks in this project».
///
/// A project with a task tracker — a `.tracker` folder in its main checkout,
/// worktrees sharing it — shows the tracker instead ([TrackerRows]) under
/// «Tracker», its open tasks counted in the heading; the file, if one is
/// chosen, waits. On the heading stand the switch that shows the closed
/// tasks or hides them, with their count, and «+», which opens the field of
/// a new task; «New epic» is in the block's ⋯. While the helper is away the
/// block says the tracker needs it, and its ⋯ shows the tracker's folder in
/// the Finder.
class TodoBlock extends StatefulWidget {
  const TodoBlock({
    super.key,
    required this.book,
    required this.window,
    required this.choose,
    this.links,
    this.sessions,
    this.tracker,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  final TodoBook book;
  final WindowController window;

  /// The panels «Choose file…» and «Create…» of the offer ask.
  final TodoChooser choose;

  /// What opens the file and shows it in the Finder; none, no such items.
  final ConsoleLinks? links;

  /// The sessions the rows' tasks go to and went to ([TodoRows.sessions]).
  final TodoSessions? sessions;

  /// The window's task trackers, which a project with a `.tracker` folder
  /// shows in place of its file; none, every project shows its file.
  final TrackerBook? tracker;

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
  State<TodoBlock> createState() => _TodoBlockState();
}

class _TodoBlockState extends State<TodoBlock> {
  /// «Change file…» was pressed for this project: the offer stands over the
  /// file already chosen until the owner chooses again.
  String? _changing;

  /// Why the last start of a tracker, for the project it names, did not go
  /// all the way: the helper's refusal, shown over the block until the next
  /// start. The import is not atomic, so after a refusal part of the tasks
  /// may be in the tracker; nothing is retried.
  ({String project, String text})? _refusal;

  /// A tracker is being made: a second press waits for it.
  var _starting = false;

  /// What [todoCanMove] said as the ⋯ last opened.
  var _movable = false;

  /// The window's files of To Do: the block is built again when they change,
  /// not on every fold and drag of the window.
  late ValueListenable<Map<String, String?>> _files = _watchFiles();

  ValueListenable<Map<String, String?>> _watchFiles() =>
      widget.window.watch((layout) => layout.todoFiles);

  /// The project whose move note ([TodoBook.moveNote]) the block drew last:
  /// the owner has seen it once the block stops drawing it — another tab,
  /// the panel folded, the block carried or another project in the centre —
  /// as he had when the console's panel was hidden. Not on a build again.
  String? _noteDrawn;

  @override
  void didUpdateWidget(TodoBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.window, widget.window)) {
      _files = _watchFiles();
    }
  }

  @override
  void dispose() {
    _noteSeen();
    super.dispose();
  }

  /// «Untrack» was pressed and git has not answered yet: a second press
  /// waits for it.
  var _untracking = false;

  /// Forgets the note drawn, in a microtask: the book's listeners are not
  /// told while the tree is built or taken down.
  void _noteSeen() {
    final seen = _noteDrawn;
    if (seen == null) return;
    _noteDrawn = null;
    final book = widget.book;
    scheduleMicrotask(() => book.forgetMoveNote(seen));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.book,
      widget.book.ignore,
      _files,
      ?widget.tracker,
    ]),
    builder: (context, _) {
      final project = widget.book.shownProject;
      final tracker = widget.tracker;
      if (project != null && tracker != null && tracker.hasFolder(project)) {
        return _trackerBlock(context, project, tracker);
      }
      final path = project == null ? null : _files.value[project];
      if (project == null || path == null) {
        return _block(context, project, null, null);
      }
      final document = widget.book.open(path);
      return ListenableBuilder(
        listenable: document,
        builder: (context, _) => _block(context, project, path, document),
      );
    },
  );

  /// Makes [project]'s tracker, and with [todo], the text of its task file,
  /// copies the file's open tasks into it ([trackerImportFromTodo]). The
  /// file is not changed. Once the folder is made the block shows the
  /// tracker; a refusal stays over it as a line.
  Future<void> _startTracker(String project, {String? todo}) async {
    final tracker = widget.tracker;
    if (tracker == null || _starting) return;
    final words = AppLocalizations.of(context)!;
    String why(Object error) => trackerRefusalReason(words, error);
    _starting = true;
    setState(() => _refusal = null);
    String? refused;
    try {
      await tracker.change(project, const TrackerCreate());
      if (todo != null) {
        final import = trackerImportFromTodo(todo);
        if (import.epics.isNotEmpty || import.tasks.isNotEmpty) {
          try {
            // A part of the press that made the tracker.
            await tracker.change(project, import, pressed: false);
          } on Object catch (error) {
            refused = words.todoTrackerImportFailed(why(error));
          }
        }
      }
    } on Object catch (error) {
      refused = words.todoTrackerStartFailed(why(error));
    } finally {
      _starting = false;
    }
    if (refused != null && mounted) {
      setState(() => _refusal = (project: project, text: refused!));
    }
  }

  /// [_startTracker] with the tasks of the file at [path], read from the
  /// disk, or with none when there is no file.
  Future<void> _startTrackerFrom(String project, String? path) async {
    if (path == null) return _startTracker(project);
    final words = AppLocalizations.of(context)!;
    try {
      final todo = await File(path).readAsString();
      if (mounted) await _startTracker(project, todo: todo);
    } on FileSystemException {
      // A file that is not UTF-8 too: dart:io says a decode failure so.
      if (!mounted) return;
      setState(
        () => _refusal = (
          project: project,
          text: words.todoTrackerStartFailed(words.todoTrackerFileUnread),
        ),
      );
    }
  }

  /// The line of a refusal to start [project]'s tracker, if there is one.
  Widget _refusalLine(BuildContext context, String? project) {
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

  /// The ⋯ item that starts a tracker for [project], moving the open tasks of
  /// [todo] into it when there is a file; asked of the helper, so not
  /// pressable while it is away.
  Widget _trackerItem(
    BuildContext context,
    AppLocalizations words,
    String project,
    TrackerBook tracker, {
    String? todo,
  }) => MenuItemButton(
    key: Key(todo == null ? 'todo-start-tracker' : 'todo-move-to-tracker'),
    style: panelMenuItemStyle(Theme.of(context)),
    overflowAxis: inCardOverflow,
    onPressed: tracker.connected
        ? () => unawaited(_startTracker(project, todo: todo))
        : null,
    child: Text(todo == null ? words.todoTrackerStart : words.todoTrackerMove),
  );

  /// The block of [project] and its [document] at [path], when it has one.
  Widget _block(
    BuildContext context,
    String? project,
    String? path,
    TodoDocument? document,
  ) {
    final words = AppLocalizations.of(context)!;
    final name = project == null ? null : todoBaseName(project);
    final state = document?.state;
    final items = switch (state) {
      TodoReady() || TodoConflict() => todoItems(document!.text),
      _ => null,
    };
    // By the project's console the name is the console's to say: see
    // [BlockNamesProject].
    final named = BlockNamesProject.of(context);
    final title = switch ((name, items)) {
      (null, _) => words.blockTodo,
      (_, null) when !named => words.blockTodo,
      (_, final items?) when !named => words.todoBlockOpen(
        items.where((item) => !item.done).length,
      ),
      (final name?, null) => words.todoBlockProject(name),
      (final name?, final items?) => words.todoBlockProjectOpen(
        name,
        items.where((item) => !item.done).length,
      ),
    };
    final body = _body(context, words, project, document, items);
    final noted = project != null && widget.book.moveNote(project) != null;
    final ignore = widget.book.ignore;
    final untracked =
        path != null && state is TodoReady && ignore.untracked(path);
    final offered = untracked && ignore.offers(path);
    if (_noteDrawn != project) _noteSeen();
    if (noted) _noteDrawn = project;
    final block = CompactBlock.body(
      title: title,
      // One column with or without the note: the rows keep their place in
      // the tree, and with it what is typed in them and the keys.
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (noted) ...[
            TodoMoveNoteLine(book: widget.book, project: project),
            const SizedBox(height: 4),
          ],
          if (offered) ...[
            TodoIgnoreLine(ignore: ignore, path: path),
            const SizedBox(height: 4),
          ],
          _refusalLine(context, project),
          KeyedSubtree(key: const ValueKey('todo-block-body'), child: body),
        ],
      ),
    );
    // The panel's ⋯ with the file's items over its places, where it gives
    // the block a ⋯ at all. A project declined has «Change file…» alone:
    // the offer comes back by it, as ⌘8 brought it back on the strip.
    final declined =
        project != null &&
        path == null &&
        widget.window.layout.todoFiles.containsKey(project);
    if (BlockMenuSlot.take(context) == null ||
        project == null ||
        (path == null && !declined)) {
      return block;
    }
    return BlockMenuSlot(
      button: BlockMenuButton(
        kind: CompactBlockKind.todo,
        window: widget.window,
        extra: path == null
            ? [
                _changeFile(context, words, project),
                if (widget.tracker case final tracker?
                    when tracker.canKeep(project))
                  _trackerItem(context, words, project, tracker),
              ]
            : _fileItems(context, words, project, path, document, untracked),
        onOpen: () {
          final movable =
              path != null &&
              document?.state is TodoReady &&
              todoCanMove(widget.book, widget.window, project, path);
          if (movable != _movable) setState(() => _movable = movable);
        },
      ),
      carried: BlockMenuSlot.carriedOf(context),
      child: block,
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
    _noteSeen();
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

    final ignore = widget.book.ignore;
    final ignored = '${projectOf(project)}/.tracker';
    final offered = ignore.offers(ignored);
    final block = TrackerShelfBlock(
      shelf: TrackerShelf.backlog,
      project: project,
      book: widget.book,
      tracker: tracker,
      window: widget.window,
      links: widget.links,
      lines: [
        if (offered) ...[
          TodoIgnoreLine(ignore: ignore, path: ignored),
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
        kind: CompactBlockKind.todo,
        window: widget.window,
        extra: [
          if (tab != null) ...[
            MenuItemButton(
              key: const Key('todo-new-epic'),
              style: panelMenuItemStyle(Theme.of(context)),
              overflowAxis: inCardOverflow,
              onPressed: acted(
                const Act(OwnerAction.itemNew, what: ActOf.epic),
                asks ? openNewEpic : null,
              ),
              child: Text(words.todoTrackerNewEpic),
            ),
          ],
          if (ignore.untracked(ignored))
            MenuItemButton(
              key: const Key('todo-ignore-file'),
              style: panelMenuItemStyle(Theme.of(context)),
              overflowAxis: inCardOverflow,
              onPressed: acted(
                const Act(OwnerAction.trackerPress, what: ActOf.ignore),
                () => unawaited(ignore.add(ignored)),
              ),
              child: Text(words.todoIgnoreAdd),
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
  /// project's git and puts it in its `.gitignore` ([TodoIgnore.untrack]).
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
        TodoNote(words.trackerInProjectGit),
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
      done = await widget.book.ignore.untrack(projectOf(project));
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

  /// «Change file…»: the offer over the file chosen, or over the owner's
  /// «no tasks here».
  Widget _changeFile(
    BuildContext context,
    AppLocalizations words,
    String project,
  ) => MenuItemButton(
    key: const Key('todo-change-file'),
    style: panelMenuItemStyle(Theme.of(context)),
    overflowAxis: inCardOverflow,
    onPressed: acted(
      const Act(OwnerAction.todoPress, what: ActOf.changeFile),
      () => setState(() => _changing = project),
    ),
    child: Text(words.todoChangeFile),
  );

  /// What the console's strip offered of [project]'s file at [path].
  List<Widget> _fileItems(
    BuildContext context,
    AppLocalizations words,
    String project,
    String path,
    TodoDocument? document,
    bool untracked,
  ) {
    final links = widget.links;
    final items = <(Key, Act?, VoidCallback?, String)>[
      if (untracked)
        (
          const Key('todo-ignore-file'),
          const Act(OwnerAction.trackerPress, what: ActOf.ignore),
          () => unawaited(widget.book.ignore.add(path)),
          words.todoIgnoreAdd,
        ),
      if (widget.tracker case final tracker?
          when document?.state is TodoReady && tracker.canKeep(project))
        (
          const Key('todo-move-to-tracker'),
          null,
          tracker.connected
              ? () => unawaited(_startTracker(project, todo: document!.text))
              : null,
          words.todoTrackerMove,
        ),
      if (_movable)
        (
          const Key('todo-move-to-todo-md'),
          const Act(OwnerAction.todoPress, what: ActOf.moveFile),
          () => unawaited(_move(project, path)),
          words.todoMoveToTodoFile,
        ),
      if (links != null) ...[
        (
          const Key('todo-open-in-editor'),
          Act(OwnerAction.fileEdit, file: path),
          () => unawaited(_openFile(links, document, path)),
          words.todoOpenInEditor,
        ),
        (
          const Key('todo-reveal'),
          Act(OwnerAction.fileReveal, file: path),
          () => unawaited(links.revealFile(path)),
          (keysAreLinux
              ? words.todoRevealInFinderLinux
              : words.todoRevealInFinder),
        ),
      ],
      (
        const Key('todo-decline'),
        const Act(OwnerAction.todoPress, what: ActOf.decline),
        () {
          setState(() => _changing = null);
          widget.window.setTodoFile(project, null);
        },
        words.todoNoTasksHere,
      ),
    ];
    final style = panelMenuItemStyle(Theme.of(context));
    return [
      _changeFile(context, words, project),
      for (final (key, act, onPressed, says) in items)
        MenuItemButton(
          key: key,
          style: style,
          overflowAxis: inCardOverflow,
          onPressed: acted(act, onPressed),
          child: Text(says),
        ),
    ];
  }

  Future<void> _move(String project, String from) async {
    await moveTodoFile(widget.book, widget.window, project, from);
  }

  /// The file in the owner's editor, [document]'s pending edit written
  /// first: the editor shows what the rows show.
  Future<void> _openFile(
    ConsoleLinks links,
    TodoDocument? document,
    String path,
  ) async {
    await document?.flush();
    await links.openFile(path);
  }

  Widget _body(
    BuildContext context,
    AppLocalizations words,
    String? project,
    TodoDocument? document,
    List<TodoItem>? items,
  ) {
    if (project == null) return TodoNote(words.todoBlockNoConsole);
    final files = widget.window.layout.todoFiles;
    if (_changing != project &&
        files.containsKey(project) &&
        files[project] == null) {
      return TodoNote(words.todoBlockDeclined(todoBaseName(project)));
    }
    final offer = switch (document?.state) {
      _ when _changing == project => (notice: null),
      null => (notice: null),
      TodoMissing() => (notice: words.todoFileMissing(document!.path)),
      TodoNotUtf8() => (
        notice: words.todoNotUtf8(todoBaseName(document!.path)),
      ),
      _ => null,
    };
    if (offer != null) {
      final offered = TodoProjectOffer(
        // Keyed by the change too: «Change file…» over the offer under a
        // notice looks for the files again.
        key: ValueKey((project, _changing == project)),
        book: widget.book,
        window: widget.window,
        project: project,
        choose: widget.choose,
        notice: offer.notice,
        compact: true,
        onChosen: (_) {
          if (mounted && _changing != null) setState(() => _changing = null);
        },
        onStartTracker: switch (widget.tracker) {
          final tracker? when tracker.canKeep(project) => (path) => unawaited(
            _startTrackerFrom(project, path),
          ),
          _ => null,
        },
        // Only over a file the project has: over «no tasks here» there is
        // nothing to go back to but the note, and Close says that.
        onCancel: _changing == project && files[project] != null
            ? () => setState(() => _changing = null)
            : null,
      );
      // Where «New task» would stand: the window's node of the keys goes to
      // the offer meanwhile, so that ⌃⌘T hands it them.
      final keys = TodoNewTaskFocus.of(context);
      return keys == null ? offered : Focus(focusNode: keys, child: offered);
    }
    if (document == null || items == null) return const SizedBox.shrink();
    final rows = TodoRows(
      document: document,
      window: widget.window,
      newFocus: TodoNewTaskFocus.of(context),
      conflictLine: false,
      onSend: widget.book.shownSend,
      sessions: widget.sessions,
    );
    final name = todoBaseName(document.path);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (document.writeFailure case final why?)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              words.todoWriteFailed(name, why),
              key: const Key('todo-write-failed'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        if (looksLikeTodoTxt(document.text))
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              words.todoTodoTxt(name),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (document.state is TodoConflict) ...[
          TodoConflictBar(document: document),
          const SizedBox(height: 4),
        ],
        rows,
      ],
    );
  }
}

/// The offer over the tasks while git neither keeps nor ignores the file at
/// [path]: its name, and buttons that put it in `.gitignore`
/// ([TodoIgnore.add]) and take the offer away ([TodoIgnore.dismiss]). After
/// a write that failed it says so in place of the offer.
class TodoIgnoreLine extends StatelessWidget {
  const TodoIgnoreLine({super.key, required this.ignore, required this.path});

  final TodoIgnore ignore;
  final String path;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final text = Theme.of(context).textTheme;
    final name = todoBaseName(path);
    final button = TextButton.styleFrom(
      textStyle: text.bodySmall,
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: Size.zero,
    );
    return Column(
      key: const Key('todo-ignore-offer'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ignore.failed(path)
              ? words.todoIgnoreFailed(name)
              : words.todoIgnoreOffer(name),
          style: text.bodySmall,
        ),
        Wrap(
          spacing: 4,
          children: [
            TextButton(
              key: const Key('todo-ignore-add'),
              style: button,
              onPressed: acted(
                const Act(OwnerAction.trackerPress, what: ActOf.ignore),
                () => unawaited(ignore.add(path)),
              ),
              child: Text(words.todoIgnoreAdd),
            ),
            TextButton(
              key: const Key('todo-ignore-dismiss'),
              style: button,
              onPressed: acted(
                const Act(OwnerAction.trackerPress, what: ActOf.dismiss),
                () => ignore.dismiss(path),
              ),
              child: Text(words.todoIgnoreDismiss),
            ),
          ],
        ),
      ],
    );
  }
}

/// Asks the owner, then deletes [project]'s tracker: its folder goes to the
/// Trash ([TrackerBook.remove]). «Tools → Delete the Tracker of …» of the
/// menu bar, for a tracker made by mistake (2026-11-20); in the backlog's ⋯
/// till «"Удалить трекер" перенеси в Инструменты» (the owner, task 125).
/// What went wrong, in the owner's words; none when it went or the owner
/// cancelled.
Future<String?> askToRemoveTracker(
  BuildContext context,
  String project,
  TrackerBook tracker,
) async {
  final words = AppLocalizations.of(context)!;
  final name = todoBaseName(projectOf(project));
  final removes = await showAppDialog<bool>(
    dialog: ActOf.removeTracker,
    context: context,
    builder: (context) => AppDialog(
      title: words.todoTrackerRemoveTitle(name),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const Key('todo-remove-tracker-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.todoTrackerRemoveConfirm),
        ),
      ],
      children: [Text(words.todoTrackerRemoveBody)],
    ),
  );
  if (removes != true) return null;
  try {
    await tracker.remove(project);
    return null;
  } on Object catch (error) {
    final why = switch (error) {
      PlatformException(:final message?) => message,
      _ => '$error',
    };
    return words.todoTrackerRemoveFailed(why);
  }
}
