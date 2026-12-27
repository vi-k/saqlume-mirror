import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../changes/line_drafts.dart';
import '../../changes/lost_comments.dart';
import '../../console/console_file_menu.dart';
import '../../console/console_link.dart';
import '../../console/project_history.dart' show projectOf;
import '../../core/model/agent_session.dart';
import '../../l10n/app_localizations.dart';
import '../../project/git_watch.dart';
import '../../project/worktree_facts.dart';
import '../../project/worktree_list.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_model.dart' show trackerTabOf;
import '../../tracker/tracker_task_view.dart' show trackerTabItem;
import '../../window/shown_project.dart';
import '../../window/window_controller.dart';
import '../block_arrangement.dart' show CompactBlockKind;
import '../compact_block.dart';
import '../hover_card.dart';
import '../lazy_tail.dart';
import 'git_block.dart' show gitFolderOf;

/// How many changed paths are drawn at a time: the first ones at once, the
/// next ones as the list nears its end ([LazyTail]).
const changesPage = 50;

/// The changed paths of the checkout the session of the console in the
/// centre is in, every one of them: conflicts first, then the rest in git's
/// order. A press on a file a tab shows opens it in a tab of the window as
/// its changes against its last commit ([ConsoleLinks.openFromTree]), a
/// fleeting one as a press in the Files block does, a picture as itself;
/// one on anything else, or with no tab to take it, in the code editor. The
/// right button offers the file's menu ([ConsoleFileMenu]): its tab, the
/// code editor, the Finder. The owner on 2026-12-14: «Вкладка в виде
/// «Изменения», редактор в меню». A path gone has neither.
///
/// A block of its own rather than a part of the Git block: the owner's word
/// of 2026-11-09, «в панели Git вынеси изменения отдельным блоком. выводи
/// их без ограничений, но с ленивой подгрузкой». The checkout is the Git
/// block's ([gitFolderOf]), and so is the watch when the window hands one
/// over ([shared]).
class ChangesBlock extends StatefulWidget {
  const ChangesBlock({
    super.key,
    required this.shown,
    required this.sessions,
    required this.home,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onOpenInEditor,
    this.links,
    this.watch,
    this.shared,
    this.tracker,
    this.window,
  });

  /// Whose console is in the centre, and its folder and job.
  final ShownProject shown;

  /// The helper's rows: the one of the console's job says where its session
  /// works now.
  final List<AgentSession> sessions;

  /// The owner's home, what a session's folder given as `~/…` stands for.
  final String home;

  /// The panel's card beside a row, as the Git block's.
  final void Function(
    String? id,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;

  /// The id of the row whose card is open: that row stays lit.
  final String? cardFor;

  /// Git answered while a card of this block is open: draw it again.
  final VoidCallback? onCardChanged;

  /// A changed file in the code editor; null while the Mac has none.
  final void Function(String path)? onOpenInEditor;

  /// The window's links: a file's tab and its menu. None, a press opens
  /// the code editor and there is no menu.
  final ConsoleLinks? links;

  /// Makes the block's watch; the window's own by default, a double in the
  /// tests.
  final GitWatch Function()? watch;

  /// A watch the window owns and keeps, as [GitBlock.shared].
  final GitWatch? shared;

  /// The window's trackers and its tabs: a task the session of the console
  /// in the centre holds has what it changed on a tab of its own, and the
  /// block's first row opens it (task 452). Either none, there is no row.
  final TrackerBook? tracker;
  final WindowController? window;

  @override
  State<ChangesBlock> createState() => _ChangesBlockState();
}

class _ChangesBlockState extends State<ChangesBlock> {
  late final GitWatch _watch = widget.shared ?? (widget.watch ?? GitWatch.new)()
    ..addListener(_answered);

  late final ValueListenable<Object>? _tabs = widget.window?.watch(
    (layout) => layout.fileTabs,
  );

  /// How many of the paths are drawn: [changesPage] more each time the list
  /// nears its end.
  int _shown = changesPage;

  final _menu = ConsoleFileMenuController();

  /// The comments the owner never sent on what sessions of the project
  /// changed, whose changes are gone (task 453), and what they were asked by.
  List<LineDrafts> _lost = const [];
  String? _lostOf;
  List<String> _lostAt = const [];
  String? _folderAsked, _project;

  /// Looks for [_lost] anew when the project shown or its sessions are
  /// others: what a session changed goes with its conversation.
  void _lookForLost() {
    final folder = _watch.folder;
    if (folder != _folderAsked) {
      _folderAsked = folder;
      _project = folder == null ? null : projectOf(folder);
    }
    final sessions = [
      for (final session in widget.sessions) ?session.changesKey,
    ]..sort();
    if (_project == _lostOf && listEquals(sessions, _lostAt)) return;
    if (_project != _lostOf) _lost = const [];
    _lostOf = _project;
    _lostAt = sessions;
    unawaited(_askLost());
  }

  Future<void> _askLost() async {
    final project = _lostOf;
    final lost = project == null
        ? const <LineDrafts>[]
        : await widget.tracker?.lostComments(project) ?? const <LineDrafts>[];
    if (!mounted || project != _lostOf) return;
    if (lost.isEmpty && _lost.isEmpty) return;
    setState(() => _lost = lost);
  }

  Future<void> _showLost() async {
    if (await showLostComments(context, _lost)) await _askLost();
  }

  void _answered() {
    if (widget.cardFor?.startsWith('changes:') == true) {
      widget.onCardChanged?.call();
    }
  }

  @override
  void dispose() {
    _watch.removeListener(_answered);
    if (widget.shared == null) _watch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.shown,
      _watch,
      ?_tabs,
      ?widget.tracker,
      ?widget.links?.openFilesChanged,
    ]),
    builder: (context, _) {
      // Told while building, as the Git block is: see [GitWatch.follow].
      _watch.follow(gitFolderOf(widget.shown, widget.sessions, widget.home));
      _lookForLost();
      return _block(context);
    },
  );

  Widget _block(BuildContext context) {
    final block = _rows(context);
    final links = widget.links;
    return links == null
        ? block
        : ConsoleFileMenu(links: links, controller: _menu, child: block);
  }

  Widget _rows(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = quietIn(theme, theme.textTheme.bodySmall, null);
    final tasks = [
      ..._taskRows(words, quiet),
      ..._sessionRows(words, quiet),
      ..._lostRows(words, quiet),
    ];
    CompactBlock says(String empty) => CompactBlock(
      title: words.blockChanges,
      empty: empty,
      rows: tasks,
      tail: tasks.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
              child: Text(empty, style: quiet),
            ),
    );
    final folder = _watch.folder;
    if (folder == null) return says(words.blockNoConsole);
    final checkout = _watch.checkout;
    if (checkout == null) {
      return says(words.worktreesNotGit(_name(folder)));
    }
    if (!_watch.gitFound) return says(words.worktreeCardNoGit);
    final status = _watch.facts.status;
    if (status == null) return says(words.worktreeCardAsking);
    if (status.isEmpty) return says(words.gitBlockClean);
    final flagged = loudIn(
      theme,
      theme.textTheme.bodySmall,
      null,
    )?.copyWith(color: flaggedColour(theme));
    // Conflicts first: they stop the work. The rest in git's order.
    final ordered = [
      ...status.where((entry) => entry.conflicted),
      ...status.where((entry) => !entry.conflicted),
    ];
    return CompactBlock(
      title: words.blockChanges,
      empty: '',
      titleAction: Text(
        '${status.length}',
        key: const ValueKey('changes-count'),
        style: quieted(theme, theme.textTheme.labelSmall),
      ),
      rows: [
        ...tasks,
        for (final entry in ordered.take(_shown))
          _pathRow(checkout, entry, quiet, flagged),
      ],
      // In the rows' window, which is what scrolls them.
      tail: ordered.length <= _shown
          ? null
          : LazyTail(
              length: _shown,
              onNear: () => setState(() => _shown += changesPage),
            ),
    );
  }

  /// The tasks the session of the console in the centre holds, each with
  /// the way to all it changed: not what its folder has uncommitted now, as
  /// the rows under it.
  List<CompactRow> _taskRows(AppLocalizations words, TextStyle? quiet) {
    final open = widget.links?.taskChanges;
    if (open == null || widget.tracker == null) return const [];
    return [
      for (final path in widget.links?.openFiles?.call()?.held ?? const [])
        if ((trackerTabOf(path), trackerTabItem(widget.tracker, path))
            case ((:final project, :final ref), final item?)
            when item.isTask && ref.number != null)
          CompactRow(
            key: ValueKey('changes-task-${ref.number}'),
            label: words.changesOfTask(ref.number!),
            hint: words.changesButtonTip,
            mark: Icon(
              Icons.difference_outlined,
              size: 13,
              color: quiet?.color,
            ),
            onTap: acted(
              Act(
                OwnerAction.itemOpen,
                place: CompactBlockKind.changes,
                what: ActOf.changes,
                item: ref.number,
              ),
              () => open(project, ref.number!),
            ),
          ),
    ];
  }

  /// The way to all the session of the console in the centre changed (task
  /// 453), whether it holds a task or not.
  List<CompactRow> _sessionRows(AppLocalizations words, TextStyle? quiet) {
    final open = widget.links?.sessionChanges;
    final session = widget.links?.centreSession?.call();
    if (open == null || session == null) return const [];
    return [
      CompactRow(
        key: const ValueKey('changes-session'),
        label: words.changesOfSession,
        hint: words.changesOfSessionTip,
        mark: Icon(Icons.difference_outlined, size: 13, color: quiet?.color),
        onTap: acted(
          const Act(
            OwnerAction.itemOpen,
            place: CompactBlockKind.changes,
            what: ActOf.changes,
          ),
          () => open(session),
        ),
      ),
    ];
  }

  /// The way to the comments never sent whose changes are gone ([_lost]).
  List<CompactRow> _lostRows(AppLocalizations words, TextStyle? quiet) {
    var count = 0;
    for (final drafts in _lost) {
      count += drafts.written.length;
    }
    if (count == 0) return const [];
    return [
      CompactRow(
        key: const ValueKey('changes-lost-comments'),
        label: words.lineCommentsLost(count),
        hint: words.lineCommentsLostTip,
        mark: Icon(Icons.mode_comment_outlined, size: 13, color: quiet?.color),
        onTap: acted(
          const Act(
            OwnerAction.itemOpen,
            place: CompactBlockKind.changes,
            what: ActOf.lineComments,
          ),
          _showLost,
        ),
      ),
    ];
  }

  CompactRow _pathRow(
    Worktree checkout,
    StatusEntry entry,
    TextStyle? quiet,
    TextStyle? flagged,
  ) {
    final path = entry.path;
    final name = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    final cut = name.lastIndexOf('/');
    final edit = widget.onOpenInEditor;
    final links = widget.links;
    final file = '${checkout.path}/$name';
    final folder = path.endsWith('/');
    final VoidCallback? open = entry.gone
        ? null
        : links != null && !folder && consoleLinkInTab(file)
        ? () => unawaited(links.openFromTree(file, keep: false, changes: true))
        : edit == null
        ? null
        : () => edit(file);
    final id = 'changes:path:$path';
    final hover = widget.onHover;
    return CompactRow(
      key: ValueKey('changes-path-$path'),
      label: path,
      loudPart: TextRange(start: cut + 1, end: path.length),
      mark: Text(entry.sign, style: entry.conflicted ? flagged : quiet),
      dimmed: entry.gone,
      lit: widget.cardFor == id,
      onTap: acted(
        Act(OwnerAction.fileOpen, place: CompactBlockKind.changes, file: path),
        open,
      ),
      onSecondaryTap: links == null || entry.gone
          ? null
          : (position) => _menu.offer(file, position),
      onHover: hover == null
          ? null
          : (inside, row) => hover(
              inside ? id : null,
              row,
              inside ? (context) => _PathCard(entry: entry) : null,
              null,
            ),
    );
  }
}

/// The last part of [path]: the name a checkout goes by.
String _name(String path) {
  final parts = path.split('/').where((part) => part.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// What git did to a path, by one of its letters.
String? _changeWord(AppLocalizations words, String letter) => switch (letter) {
  'M' => words.gitChangeModified,
  'A' => words.gitChangeAdded,
  'D' => words.gitChangeDeleted,
  'R' => words.gitChangeRenamed,
  'C' => words.gitChangeCopied,
  'T' => words.gitChangeTypeChanged,
  _ => null,
};

/// One changed path: whole, what git did to it in the index and in the
/// folder, and where a rename came from.
class _PathCard extends StatelessWidget {
  const _PathCard({required this.entry});

  final StatusEntry entry;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    final index = _changeWord(words, entry.index);
    final folder = _changeWord(words, entry.folder);
    return HoverCardSurface(
      children: [
        Text(entry.path, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        if (entry.conflicted)
          Text(
            words.gitCardConflicted,
            style: plain?.copyWith(color: cardLabelColour(theme)),
          )
        else if (entry.untracked)
          Text(words.gitCardUntracked, style: plain)
        else ...[
          if (index != null) Text(words.gitCardIndex(index), style: plain),
          if (folder != null) Text(words.gitCardFolder(folder), style: plain),
        ],
        if (entry.from case final from?)
          Text(words.gitCardFrom(from), style: quiet),
        if (entry.gone) Text(words.gitCardGone, style: quiet),
      ],
    );
  }
}
