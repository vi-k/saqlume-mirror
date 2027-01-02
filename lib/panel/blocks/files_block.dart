import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../console/console_file_menu.dart';
import '../../console/console_link.dart';
import '../../console/dragged_files.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/window_values.dart';
import '../../core/native/native_control.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';
import '../../project/file_tree.dart';
import '../../project/git_watch.dart';
import '../../project/tree_files.dart';
import '../../project/tree_search.dart';
import '../../project/worktree_facts.dart';
import '../../shared/button_shape.dart';
import '../../shared/search_field.dart';
import '../../shared/window_measure.dart';
import '../../window/shown_project.dart';
import '../../window/window_controller.dart';
import '../block_arrangement.dart' show CompactBlockKind;
import '../block_fold.dart' show BlockFold;
import '../block_menu.dart';
import '../compact_block.dart';
import '../lazy_tail.dart';
import 'agent_marks.dart';
import 'git_block.dart' show gitFolderOf;

/// The files of the project of the console in the centre, as a tree: the
/// Explorer tab's block, VS Code's Explorer the model. The owner's task 22
/// of 2026-11-28, «сделать панель Explorer для файлов в папке проекта,
/// похожую на vscode. чтобы можно было файлы открывать по тем же
/// принципам, как это делается в консоли и беседе». See
/// `docs/records/2026-11-29-explorer-design.md`.
///
/// Its root is the checkout the console's session works in, as the Git
/// block's ([gitFolderOf]); or, made [main], the project's main checkout,
/// beside a worktree only: «хотелось бы иметь возможность смотреть файлы и в
/// основной копии» (the owner, 2026-11-29), and on 2026-11-30, «сделай
/// основную ветку и текущую отдельными блоками … если сессия в основной
/// ветке, то первый блок прятать». The heading says the checkout's folder,
/// `saqlume` or `lease-model`, and the first row its branch, in a line of
/// its own as a branch's name can be long: the root's own row went.
///
/// A press on a file opens it as a Command-click in the console does, in a
/// fleeting tab a next press takes the place of; a double click keeps it.
/// The right button offers the console's menu of a file.
class FilesBlock extends StatefulWidget {
  const FilesBlock({
    super.key,
    required this.shown,
    required this.sessions,
    required this.home,
    required this.window,
    this.links,
    this.shared,
    this.watch,
    this.tree,
    this.doubleClick,
    this.files,
    this.beep,
    this.everyFile,
    this.main = false,
  });

  /// Whether the block shows the project's main checkout, beside the
  /// worktree the session works in, rather than the session's checkout;
  /// nothing while the session works in the main checkout itself.
  final bool main;

  /// Whose console is in the centre, and its folder and job.
  final ShownProject shown;

  /// The helper's rows: the one of the console's job says where its session
  /// works now.
  final List<AgentSession> sessions;

  /// The owner's home, what a session's folder given as `~/…` stands for.
  final String home;

  /// The window's layout, which remembers the folders open.
  final WindowController window;

  /// What opens a file as the console does, and the tabs of the centre;
  /// none, and nothing opens.
  final ConsoleLinks? links;

  /// The window's watch of the console's checkout, as the Git block's.
  final GitWatch? shared;

  /// Makes a watch: the main checkout's, and the checkout's without
  /// [shared]; the window's own by default, a double in the tests.
  final GitWatch Function()? watch;

  /// Makes the tree, told where its open folders change; the disk's by
  /// default, a double in the tests.
  final FileTree Function(void Function(String root, Set<String> open) told)?
  tree;

  /// How soon a second press is a double click: the Mac's setting by
  /// default.
  final Future<Duration?> Function()? doubleClick;

  /// What makes, renames, moves and deletes the tree's files: the disk's
  /// by default, a double in the tests.
  final TreeFiles? files;

  /// Says that a name or a move was refused: the system's beep by default.
  final void Function()? beep;

  /// Every file of a root, for the filter: the disk's by default, a double
  /// in the tests.
  final EveryFile? everyFile;

  @override
  State<FilesBlock> createState() => _FilesBlockState();
}

class _FilesBlockState extends State<FilesBlock> {
  late final FileTree _tree = (widget.tree ?? _diskTree)(_told)
    ..addListener(_changed);
  late final GitWatch _git = widget.shared ?? (widget.watch ?? GitWatch.new)();

  /// The main checkout's watch, in the [FilesBlock.main] block while the
  /// session works in a worktree.
  GitWatch? _mainGit;

  /// The checkout the tree shows: of [_git] or [_mainGit].
  GitWatch? get _shownGit => widget.main ? _mainGit : _git;

  late final ValueListenable<Object> _tabs = widget.window.watch(
    (layout) => layout.fileTabs,
  )..addListener(_changed);

  final _menu = ConsoleFileMenuController();
  final _hereKey = GlobalKey(debugLabel: 'files-here');

  /// How many rows of the tree are drawn: [WindowNumber.treeRows] at once and
  /// as many more as its list nears its end ([LazyTail]).
  int get _shown => math.max(_page, _drawn);
  int get _page => WindowValues.now(context)[WindowNumber.treeRows];
  int _drawn = 0;

  /// The rows down to [path] drawn, the next page with them.
  void _drawTo(List<TreeRow> rows, String path) {
    final index = [
      for (final row in rows)
        if (!row.isRoot) row.path,
    ].indexOf(path);
    if (index >= _shown) _drawn = index + _page;
  }

  late final TreeFiles _files = widget.files ?? const DiskTreeFiles();

  /// The name being typed in the tree, of a new file or folder or a new
  /// name of one: none while no field is open.
  _Naming? _naming;

  /// What the filter field holds: none while it is closed, and the tree
  /// as it is while it is empty.
  String? _query;

  /// Whether the field takes the keys as it is built: the magnifier opened
  /// it. Not once the block was folded over it: brought back by a press
  /// elsewhere, it would take them from whoever has them.
  bool _filterTakesKeys = false;

  /// Whether the block was drawn as its heading alone the last time.
  bool _wasShut = false;

  /// Every file of the root [_everyOf], looked through once the filter
  /// opens on it; none until it is listed.
  List<String>? _every;
  (String, int)? _everyOf;

  /// The rows chosen with Command and Shift, by their paths: what the
  /// Trash, a move and a console take together. The owner's word of
  /// 2026-11-29 stands: the tree has no keys, a plain press chooses
  /// nothing and lets them go.
  final _chosen = <String>{};

  /// Where a Shift-press reaches from: the row pressed last.
  String? _anchor;

  /// The rows as last drawn, in their order, for a Shift-press.
  List<TreeRow> _drawnRows = const [];

  /// The file found under the filter that Enter opens, moved by the up and
  /// down arrows: none for the first file left. The owner on 2026-11-30,
  /// «сделай стрелки вверх-вниз по найденному в фильтре».
  String? _picked;
  final _pickedKey = GlobalKey(debugLabel: 'files-picked');

  /// The file the filter found best, picked until the arrows move.
  String? _bestFound;

  /// The filter's last result, by what it was asked: a build of the same,
  /// an arrow's among them, does not score every name again.
  ({String root, List<String> every, String query, Filtered filtered})?
  _lastFilter;

  Filtered _filter(String root, List<String> every, String query) {
    final last = _lastFilter;
    if (last != null &&
        last.root == root &&
        identical(last.every, every) &&
        last.query == query) {
      return last.filtered;
    }
    final filtered = filteredRows(root, every, query);
    _lastFilter = (root: root, every: every, query: query, filtered: filtered);
    return filtered;
  }

  /// The last press on a file, for a double click.
  ({String path, DateTime at})? _lastPress;
  Duration _doubleClick = kDoubleTapTimeout;

  /// The file a tab shows that the tree was last opened down to.
  String? _revealed;

  /// Where each root's list stood scrolled, kept apart in the window's
  /// page storage: back at a root, its list stands where it was left. From
  /// the backlog's second round of the Explorer, taken up 2026-11-30.
  ///
  /// Put back once the root's open rows are all read, after the frame that
  /// lays them out: a list shorter than the place kept would cut it. Put
  /// back by a jump rather than by a scroll view's own memory, which reads
  /// it at a first layout whose window the side has not sized yet.
  final _settled = <String>{};
  final _scrolled = GlobalKey(debugLabel: 'files-scrolled');

  void _keepScroll(String root, double pixels) =>
      PageStorage.maybeOf(context)
          ?.writeState(context, pixels, identifier: ('files-scroll', root));

  void _scrollBack(String root) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_settled.contains(root)) return;
      final kept = PageStorage.maybeOf(context)
          ?.readState(context, identifier: ('files-scroll', root));
      final position = _scrollableUnder(_scrolled.currentContext)?.position;
      if (position == null || !position.hasContentDimensions) return;
      final to = ((kept as double?) ?? 0).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (position.pixels != to) position.jumpTo(to);
    });
  }

  /// The first scroll view under [context]: the block's list.
  static ScrollableState? _scrollableUnder(BuildContext? context) {
    ScrollableState? found;
    void visit(Element element) {
      if (found != null) return;
      if (element case StatefulElement(:final ScrollableState state)) {
        found = state;
        return;
      }
      element.visitChildElements(visit);
    }

    context?.visitChildElements(visit);
    return found;
  }

  /// Set while the block is built: what the tree says then is read anyway.
  var _building = false;

  static FileTree _diskTree(void Function(String, Set<String>) told) {
    final git = findGit();
    return FileTree(
      ignored: git == null ? null : gitIgnoredAsk(git),
      onOpenChanged: told,
    );
  }

  @override
  void initState() {
    super.initState();
    _git.addListener(_changed);
    widget.window.addListener(_followOpen);
    _tabs.value;
    unawaited(_askDoubleClick());
  }

  Future<void> _askDoubleClick() async {
    final asked =
        await (widget.doubleClick ??
            const NativeControl().doubleClickInterval)();
    if (asked != null && asked > Duration.zero) _doubleClick = asked;
  }

  void _told(String root, Set<String> open) =>
      widget.window.setExplorerOpen(root, open);

  /// The folders opened or closed in the block of the same root on the other
  /// side of the window (task 662).
  void _followOpen() {
    final root = _tree.roots.firstOrNull;
    final open = widget.window.layout.explorerOpen[root];
    // The root is open always: see [_follow].
    if (root != null && open != null) _tree.adoptOpen(root, {'', ...open});
  }

  void _changed() {
    if (_building || !mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    _tabs.removeListener(_changed);
    widget.window.removeListener(_followOpen);
    _git.removeListener(_changed);
    if (widget.shared == null) _git.dispose();
    _mainGit
      ?..removeListener(_changed)
      ..dispose();
    _tree
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.shown,
    builder: (context, _) {
      _building = true;
      try {
        _follow();
        return _block(context);
      } finally {
        _building = false;
      }
    },
  );

  /// The root, from the console's checkout: told while building, as the
  /// Git block is ([GitWatch.follow]).
  void _follow() {
    final root = _rootOf(
      gitFolderOf(widget.shown, widget.sessions, widget.home),
    );
    // A root left is read anew when it comes back: its scroll waits for
    // that reading again.
    _settled.removeWhere((settled) => settled != root);
    if (root == null) {
      _tree.setRoots(const []);
      return;
    }
    final memory = widget.window.layout.explorerOpen[root];
    _tree.setRoots(
      [root],
      // Open always: the block's heading folds it, and it has no row.
      open: {
        root: {
          root,
          for (final path in memory ?? const <String>{})
            path.isEmpty ? root : '$root/$path',
        },
      },
    );
  }

  /// The checkout of the session in [folder] the block shows, or the
  /// folder itself outside git; the main checkout, in the [FilesBlock.main]
  /// block, only beside a worktree.
  String? _rootOf(String? folder) {
    _git.follow(folder);
    final checkout = _git.checkout;
    if (!widget.main) {
      if (checkout != null) return checkout.path;
      return folder != null && _plainFolder(folder) ? _whole(folder) : null;
    }
    final beside = _git.mainBeside?.path;
    if (beside != null) {
      _mainGit ??= (widget.watch ?? GitWatch.new)()..addListener(_changed);
    }
    _mainGit?.follow(beside);
    return beside;
  }

  /// Whether [folder], outside git, is a project's: not the root, the home
  /// folder nor one above it, which hold far more than a project.
  bool _plainFolder(String folder) {
    final whole = _whole(folder);
    final home = widget.home;
    return whole != '/' && whole != home && !home.startsWith('$whole/');
  }

  static String _whole(String folder) =>
      folder.length > 1 && folder.endsWith('/')
      ? folder.substring(0, folder.length - 1)
      : folder;

  Widget _block(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final links = widget.links;
    final root = _tree.roots.firstOrNull;
    if (root == null) {
      // The main checkout's block goes while the session works in it.
      if (widget.main) return const SizedBox.shrink();
      return CompactBlock(
        title: words.blockFiles,
        empty: _git.folder == null ? words.blockNoConsole : words.filesNoFolder,
        rows: const [],
      );
    }
    final fold = BlockFold.take(context);
    final shut = fold?.folded ?? false;
    if (shut) _filterTakesKeys = false;
    final shownFile = links?.shownFile?.call();
    _reveal(shownFile);
    final query = _query;
    final filtering = query != null && query.isNotEmpty;
    if (query != null) _lookThrough(root);
    final every = _every;
    final filtered = filtering && every != null
        ? _filter(root, every, query)
        : null;
    _bestFound = filtered?.best;
    final rows = filtering
        ? filtered?.rows ?? const <TreeRow>[]
        : [
            for (final row in _tree.rows)
              if (!row.isRoot) row,
          ];
    final git = _shownGit;
    final marks = _GitMarks([
      if (git?.checkout case final checkout?) (checkout.path, git!.facts),
    ]);
    final quiet = quietIn(theme, theme.textTheme.bodySmall, null);
    final shown = _shown;
    final picked = filtering ? _pickedIn(rows) : null;
    _drawnRows = rows;
    _chosen.removeWhere((path) => !path.startsWith('$root/'));
    final branch = _branchRow(root, theme);
    // A new name's field stands first in its folder, as in VS Code.
    final naming = _naming?.renaming == null ? _naming : null;
    final drawn = [
      if (naming?.folder == root) _newRow(naming!, 0, theme),
      for (final row in rows.take(shown)) ...[
        _row(
          row,
          theme,
          quiet,
          marks,
          shownFile,
          root,
          picked: row.path == picked,
          letters: filtered?.letters[row.path],
        ),
        if (naming != null &&
            row.folder &&
            row.open &&
            row.path == naming.folder)
          _newRow(naming, row.depth, theme),
      ],
    ];
    final rooted = CompactBlock(
      title: _nameOf(root),
      empty: words.filesEmptyFolder,
      titleAction: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _filterButton(words, theme, fold),
          _collapseAll(words, theme),
        ],
      ),
      rows: [
        ?branch,
        if (query != null) _filterRow(theme, rows),
        if (filtering && every == null)
          _quietRow('files-looking', words.filesLooking)
        else if (filtering && rows.isEmpty)
          _quietRow('files-no-match', words.filesNoMatch(query)),
        ...drawn,
      ],
      tail: rows.length <= shown
          ? null
          : LazyTail(
              key: const ValueKey('files-tail'),
              length: drawn.length + (branch == null ? 0 : 1),
              onNear: () => setState(() => _drawn = shown + _page),
            ),
    );
    final settled = _tree.settled(root) && _settled.add(root);
    // Its rows shown again after the heading alone are a list built anew.
    if (settled || (_wasShut && !shut)) _scrollBack(root);
    _wasShut = shut;
    final block = NotificationListener<ScrollEndNotification>(
      onNotification: (end) {
        if (end.depth == 0 && end.metrics.axis == Axis.vertical) {
          _keepScroll(root, end.metrics.pixels);
        }
        return false;
      },
      child: KeyedSubtree(key: _scrolled, child: rooted),
    );
    return links == null
        ? block
        : ConsoleFileMenu(
            links: links,
            controller: _menu,
            more: (context, file) => _operations(context, file.path, root),
            child: block,
          );
  }

  /// The items of a row's menu that change the files: a new file or folder
  /// in the folder of the row, or in the one its file is in; a new name;
  /// the Trash. None for what is not under [root].
  List<Widget> _operations(BuildContext context, String path, String root) {
    if (!path.startsWith('$root/')) return const [];
    final words = AppLocalizations.of(context)!;
    final item = panelMenuItemStyle(Theme.of(context));
    final folder = _tree.rows.any((row) => row.path == path && row.folder);
    final into = folder ? path : folderOf(path)!;
    // A folder's name says nothing of a kind: «client.md» is a name.
    final kind = folder ? null : path;
    return [
      MenuItemButton(
        key: const ValueKey('files-new-file'),
        style: item,
        onPressed: acted(
          const Act(OwnerAction.fileChange, what: ActOf.newFile),
          () => _name(into),
        ),
        child: Text(words.filesNewFile),
      ),
      MenuItemButton(
        key: const ValueKey('files-new-folder'),
        style: item,
        onPressed: acted(
          const Act(OwnerAction.fileChange, what: ActOf.newFolder),
          () => _name(into, makesFolder: true),
        ),
        child: Text(words.filesNewFolder),
      ),
      MenuItemButton(
        key: const ValueKey('files-rename'),
        style: item,
        onPressed: acted(
          Act(OwnerAction.fileChange, what: ActOf.rename, file: kind),
          () => _name(folderOf(path)!, renaming: path),
        ),
        child: Text(words.filesRename),
      ),
      MenuItemButton(
        key: const ValueKey('files-delete'),
        style: item,
        onPressed: acted(
          Act(
            OwnerAction.fileChange,
            what: ActOf.delete,
            file: kind,
            count: _carried(path).length,
          ),
          () => unawaited(_deleteAll(_carried(path))),
        ),
        child: Text(words.filesDelete),
      ),
    ];
  }

  void _beep() => (widget.beep ?? systemBeep)();

  /// Opens the field for a name in [folder], opening the folder.
  void _name(String folder, {String? renaming, bool makesFolder = false}) {
    if (renaming == null) _tree.setOpen(folder, open: true);
    setState(() {
      _naming = (folder: folder, renaming: renaming, makesFolder: makesFolder);
    });
  }

  void _stopNaming() {
    if (mounted && _naming != null) setState(() => _naming = null);
  }

  /// Gives the name [typed]: false, with a beep, when it is no name or the
  /// name is taken there, and the field stays. Nothing typed, or the old
  /// name, closes the field. A new file opens in a tab, as in VS Code.
  Future<bool> _named(String typed) async {
    final naming = _naming;
    if (naming == null) return true;
    final name = typed.trim();
    final old = naming.renaming;
    if (name.isEmpty || old != null && name == _nameOf(old)) {
      _stopNaming();
      return true;
    }
    final to = '${naming.folder}/$name';
    if (!isTreeName(name, nested: old == null) || await _files.exists(to)) {
      _beep();
      return false;
    }
    try {
      if (old != null) {
        await _files.move(old, to);
      } else if (naming.makesFolder) {
        await _files.makeFolder(to);
      } else {
        await _files.makeFile(to);
      }
    } on Object {
      _beep();
      return false;
    }
    _tree.heard([naming.folder]);
    if (!identical(_naming, naming)) return true;
    _stopNaming();
    if (old == null && !naming.makesFolder) _openFile(to, keep: true);
    return true;
  }

  /// [paths] to the Trash, at once: they can be put back from there.
  Future<void> _deleteAll(List<String> paths) async {
    var refused = false;
    for (final path in paths) {
      try {
        await _files.trash(path);
      } on Object {
        refused = true;
        continue;
      }
      _tree.heard([path]);
    }
    if (mounted && _chosen.isNotEmpty) setState(_chosen.clear);
    if (refused) _beep();
  }

  /// What a row takes: files carried from the same [root] into [folder],
  /// the row's own folder or the one its file is in.
  ({bool Function(Object carried) takes, void Function(Object carried) take})
  _into(String folder, String root) => (
    takes: (carried) =>
        carried is DraggedFiles &&
        carried.paths.isNotEmpty &&
        carried.paths.every((path) => _movable(path, folder, root)),
    take: (carried) {
      final paths = (carried as DraggedFiles).paths;
      act(
        Act(
          OwnerAction.fileChange,
          by: ActBy.drag,
          what: ActOf.move,
          count: paths.length,
        ),
      );
      unawaited(_move(paths, folder));
    },
  );

  /// Whether [path] may move into [folder]: under [root], not there
  /// already, and not the folder or one it is in.
  static bool _movable(String path, String folder, String root) =>
      path.startsWith('$root/') &&
      folderOf(path) != folder &&
      folder != path &&
      !folder.startsWith('$path/');

  /// Moves [paths] into [folder], each that is not taken there; a beep for
  /// those that are.
  Future<void> _move(List<String> paths, String folder) async {
    var refused = false;
    for (final path in paths) {
      final to = '$folder/${_nameOf(path)}';
      try {
        if (await _files.exists(to)) {
          refused = true;
          continue;
        }
        await _files.move(path, to);
      } on Object {
        refused = true;
        continue;
      }
      _tree.heard([folderOf(path)!, folder]);
    }
    if (mounted && _chosen.isNotEmpty) setState(_chosen.clear);
    if (refused) _beep();
  }

  /// The row of the field for a new name, first in its folder, [depth] the
  /// folder's.
  CompactRow _newRow(_Naming naming, int depth, ThemeData theme) {
    final colour = theme.colorScheme.onSurfaceVariant;
    return CompactRow(
      key: const ValueKey('files-new'),
      label: '',
      nesting: depth,
      mark: const SizedBox.shrink(),
      secondMark: Icon(
        naming.makesFolder
            ? Icons.folder_outlined
            : Icons.insert_drive_file_outlined,
        size: 13,
        color: colour,
      ),
      labelField: (style) => _NameField(
        key: ValueKey(('files-name', naming)),
        initial: '',
        style: style,
        onDone: _named,
        onCancel: _stopNaming,
      ),
      onTap: () {},
    );
  }

  /// The magnifier that opens the filter over the tree, and closes it.
  /// Folded, the block shows no field: it opens, the words kept.
  Widget _filterButton(
    AppLocalizations words,
    ThemeData theme,
    BlockFold? fold,
  ) => IconButton(
    key: const ValueKey('files-filter'),
    tooltip: words.filesFilter,
    iconSize: 14,
    style: smallIconButtonStyle,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: BoxConstraints.tight(
      Size.square(WindowMeasure.of(context)(20)),
    ),
    color: _query != null
        ? theme.colorScheme.primary
        : quieted(theme, theme.textTheme.labelSmall)?.color,
    onPressed: acted(
      Act(
        OwnerAction.searchToggle,
        what: CompactBlockKind.files,
        on: _query == null || (fold?.folded ?? false),
      ),
      () => _query == null || (fold?.folded ?? false)
          ? _openFilter(fold)
          : _closeFilter(),
    ),
    icon: const Icon(Icons.search),
  );

  void _openFilter(BlockFold? fold) {
    fold?.bringIn();
    setState(() {
      _query ??= '';
      _filterTakesKeys = true;
    });
  }

  void _closeFilter() {
    if (!mounted || _query == null) return;
    setState(() {
      _query = null;
      _picked = null;
      // Opened again, the filter lists the root afresh.
      _every = null;
      _everyOf = null;
    });
  }

  /// Lists every file of [root] for the filter, once for each root and each
  /// limit of the search; under another limit the old list stands till then.
  void _lookThrough(String root) {
    final most = WindowValues.of(context)[WindowNumber.searchLimit];
    final asked = (root, most);
    if (_everyOf == asked) return;
    if (_everyOf?.$1 != root) _every = null;
    _everyOf = asked;
    final list =
        widget.everyFile ?? everyFileOnDisk(git: findGit(), most: most);
    unawaited(
      list(root).then((found) {
        if (!mounted || _everyOf != asked) return;
        setState(() => _every = found ?? const []);
      }),
    );
  }

  /// The file of [rows] picked under the filter: the one the arrows moved
  /// to while it is still found, the one found best otherwise.
  String? _pickedIn(List<TreeRow> rows) {
    final files = [
      for (final row in rows)
        if (!row.folder) row.path,
    ];
    if (files.contains(_picked)) return _picked;
    return files.contains(_bestFound) ? _bestFound : files.firstOrNull;
  }

  /// The arrows under the filter: the next file found down or up, brought
  /// into sight; at the ends it stays.
  void _pick(List<TreeRow> rows, int step) {
    final files = [
      for (final row in rows)
        if (!row.folder) row.path,
    ];
    if (files.isEmpty) return;
    final at = files.indexOf(_pickedIn(rows)!);
    final next = files[(at + step).clamp(0, files.length - 1)];
    if (next == _pickedIn(rows)) return;
    setState(() {
      _picked = next;
      _drawTo(rows, next);
    });
    final here = next == widget.links?.shownFile?.call();
    _bringIntoSight(here ? _hereKey : _pickedKey);
  }

  /// The row of the filter's field, over the tree. Enter opens the file
  /// picked, the one found best until the arrows move it.
  CompactRow _filterRow(ThemeData theme, List<TreeRow> rows) => CompactRow(
    key: const ValueKey('files-filter-row'),
    label: '',
    markColumn: false,
    inked: false,
    labelField: (style) => SearchField(
      name: 'files-filter',
      style: style,
      initial: _query ?? '',
      takesKeys: _filterTakesKeys,
      onChanged: (typed) {
        if (!mounted) return;
        setState(() {
          _query = typed;
          _picked = null;
        });
      },
      onEnter: () {
        final picked = _pickedIn(rows);
        if (picked == null) return;
        _tell(picked, by: ActBy.key);
        _openFile(picked, keep: false);
      },
      onMove: (step) => _pick(rows, step),
      onClose: _closeFilter,
    ),
    onTap: () {},
  );

  CompactRow _quietRow(String key, String label) => CompactRow(
    key: ValueKey(key),
    label: label,
    markColumn: false,
    dimmed: true,
  );

  Widget _collapseAll(AppLocalizations words, ThemeData theme) => IconButton(
    key: const ValueKey('files-collapse-all'),
    tooltip: words.filesCollapseAll,
    iconSize: 14,
    style: smallIconButtonStyle,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: BoxConstraints.tight(
      Size.square(WindowMeasure.of(context)(20)),
    ),
    color: quieted(theme, theme.textTheme.labelSmall)?.color,
    onPressed: acted(
      const Act(OwnerAction.blockFold, what: ActOf.allFolders, on: true),
      () {
        for (final root in _tree.roots) {
          _tree.collapseAll(root);
        }
      },
    ),
    icon: const Icon(Icons.unfold_less),
  );

  CompactRow _row(
    TreeRow row,
    ThemeData theme,
    TextStyle? quiet,
    _GitMarks marks,
    String? shownFile,
    String root, {
    bool picked = false,
    List<int>? letters,
  }) {
    final here = !row.folder && row.path == shownFile;
    final renamed = _naming?.renaming == row.path ? _naming : null;
    final sign = row.folder ? null : marks.signOf(row.path);
    final held = row.folder ? marks.heldIn(row.path) : null;
    final dot = held != null && !row.open;
    final colour = theme.colorScheme.onSurfaceVariant;
    return CompactRow(
      key: here
          ? _hereKey
          : picked
          ? _pickedKey
          : ValueKey('files:${row.path}'),
      label: row.name,
      // The name in its change's colour, a folder's in the strongest of
      // what it holds, as VS Code writes them: from the backlog's second
      // round of the Explorer, taken up 2026-11-30.
      labelColour: row.ignored ? null : (sign ?? held)?.colour(theme),
      labelLetters: letters,
      // From the root's children: the root has no row.
      nesting: row.depth - 1,
      mark: row.folder
          ? Icon(
              row.open ? Icons.expand_more : Icons.chevron_right,
              size: 14,
              color: colour,
            )
          : const SizedBox.shrink(),
      secondMark: Icon(_kindSign(row), size: 13, color: colour),
      trailing: sign != null
          ? Text(
              sign.letter,
              key: ValueKey('files-sign:${row.path}'),
              style: quiet?.copyWith(color: sign.colour(theme)),
            )
          : dot
          ? Text(
              '●',
              key: ValueKey('files-dot:${row.path}'),
              style: quiet?.copyWith(fontSize: 8, color: held.colour(theme)),
            )
          : null,
      dimmed: row.ignored,
      here: here,
      labelField: renamed == null
          ? null
          : (style) => _NameField(
              key: ValueKey(('files-name', renamed)),
              initial: row.name,
              style: style,
              onDone: _named,
              onCancel: _stopNaming,
            ),
      // Let go over a console, the path goes into its line; over a folder of
      // the tree, the file moves there.
      lit: picked || _chosen.contains(row.path),
      carries: renamed == null ? DraggedFiles(_carried(row.path)) : null,
      takes: _into(row.folder ? row.path : folderOf(row.path)!, root),
      onTap: renamed == null ? () => _press(row) : () {},
      onSecondaryTap: (position) => _menu.offer(row.path, position),
    );
  }

  /// The branch of [root]'s checkout, the block's first row, quiet, cut at
  /// its end with the whole name over it; none outside git or before git
  /// has said.
  CompactRow? _branchRow(String root, ThemeData theme) {
    final checkout = _shownGit?.checkout;
    final branch = checkout?.path == root ? checkout?.branch : null;
    if (branch == null) return null;
    return CompactRow(
      key: ValueKey('files-branch:$root'),
      label: branch,
      hint: branch,
      markColumn: false,
      secondMark: AgentMark(
        AgentSign.branch,
        size: 11,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      dimmed: true,
    );
  }

  /// The last folder of [root]: the block's heading.
  static String _nameOf(String root) =>
      root == '/' ? root : root.substring(root.lastIndexOf('/') + 1);

  /// Opens the folders down to the file a tab shows, once for each file
  /// shown, and brings its row into sight. After the frame: the folders
  /// opened are written to the window's layout, which other widgets of the
  /// window listen to, and they are built already.
  void _reveal(String? path) {
    if (path == _revealed) return;
    _revealed = path;
    if (path == null || _tree.rootOf(path) == null) return;
    // The main checkout holds the worktree's folder: a file of the
    // session's own checkout is its block's to show.
    final own = _git.checkout?.path;
    if (widget.main && own != null && path.startsWith('$own/')) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _revealed != path) return;
      unawaited(
        _tree.reveal(path).then((_) {
          if (!mounted) return;
          setState(() => _drawTo(_tree.rows, path));
          _bringIntoSight();
        }),
      );
    });
  }

  /// The row of the file shown into sight, or the row of [key].
  void _bringIntoSight([GlobalKey? key]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = (key ?? _hereKey).currentContext;
      if (!mounted || row == null) return;
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    });
  }

  /// A press: a folder opens or closes, with all in it under Option; a file
  /// opens in a fleeting tab, or a tab like any on a double click.
  /// What a drag of the row [path] carries: every row chosen, in the tree's
  /// order, when it is one of them; itself alone when not.
  List<String> _carried(String path) =>
      _chosen.length > 1 && _chosen.contains(path)
      ? [
          for (final row in _drawnRows)
            if (_chosen.contains(row.path)) row.path,
        ]
      : [path];

  /// A press with Command adds the row to those chosen or takes it out; with
  /// Shift, chooses the rows from the one pressed last down or up to it, as
  /// VS Code does. True when the press was one of these.
  bool _choose(TreeRow row) {
    final keys = HardwareKeyboard.instance;
    if (primaryHeld(keys)) {
      setState(() {
        if (!_chosen.remove(row.path)) _chosen.add(row.path);
        _anchor = row.path;
      });
      return true;
    }
    if (keys.isShiftPressed) {
      final paths = [for (final drawn in _drawnRows) drawn.path];
      final from = paths.indexOf(_anchor ?? row.path);
      final to = paths.indexOf(row.path);
      if (from < 0 || to < 0) return false;
      setState(() {
        _chosen
          ..clear()
          ..addAll(paths.sublist(math.min(from, to), math.max(from, to) + 1));
      });
      return true;
    }
    return false;
  }

  void _press(TreeRow row) {
    if (_choose(row)) return;
    _anchor = row.path;
    if (_chosen.isNotEmpty) setState(_chosen.clear);
    // Under the filter its folders stand open, and stay so.
    if (row.folder && (_query?.isNotEmpty ?? false)) return;
    if (row.folder) {
      _lastPress = null;
      act(Act(OwnerAction.blockFold, what: ActOf.folder, on: row.open));
      if (HardwareKeyboard.instance.isAltPressed) {
        _tree.setOpenDeep(row.path, open: !row.open);
      } else {
        _tree.setOpen(row.path, open: !row.open);
      }
      return;
    }
    final now = DateTime.now();
    final last = _lastPress;
    // A file pressed under the filter is the one picked from then on.
    if (_query?.isNotEmpty ?? false) setState(() => _picked = row.path);
    final double =
        last != null &&
        last.path == row.path &&
        now.difference(last.at) <= _doubleClick;
    _lastPress = double ? null : (path: row.path, at: now);
    // The second press of a double click keeps the tab the first one opened.
    if (!double) _tell(row.path);
    _openFile(row.path, keep: double);
  }

  static void _tell(String path, {ActBy? by}) => act(
    Act(
      OwnerAction.fileOpen,
      by: by,
      place: CompactBlockKind.files,
      file: path,
    ),
  );

  void _openFile(String path, {required bool keep}) {
    final links = widget.links;
    if (links == null) return;
    unawaited(links.openFromTree(path, keep: keep));
  }
}

/// The sign of what [row] is: a folder, open or not, a Markdown file, a
/// picture, code, or any other.
IconData _kindSign(TreeRow row) {
  if (row.folder) {
    return row.open ? Icons.folder_open_outlined : Icons.folder_outlined;
  }
  return fileKindSign(row.path);
}

/// The sign of what the file [path] is, in the tree and among the open
/// files: a Markdown file, a picture, code, or any other.
IconData fileKindSign(String path) {
  if (consoleLinkIsMarkdown(path)) return Icons.article_outlined;
  if (consoleLinkIsImage(path)) return Icons.image_outlined;
  if (consoleLinkIsCode(path)) return Icons.code;
  if (consoleLinkIsText(path)) return Icons.notes;
  return Icons.insert_drive_file_outlined;
}

/// What git says of a file, as the tree marks it: the letter VS Code puts
/// after its name, and its colour. A tab of a task's changes marks its files
/// so too.
enum GitSign {
  modified('M'),
  added('A'),
  untracked('U'),
  deleted('D'),
  renamed('R'),
  conflict('!');

  const GitSign(this.letter);

  final String letter;

  /// How strongly a folder holding this change is coloured by it, against
  /// another it holds: a conflict over a change, a change over a newcomer.
  int get _weight => switch (this) {
    conflict => 3,
    modified || renamed || deleted => 2,
    added || untracked => 1,
  };

  /// The colour of a folder that holds this change: a deleted file's
  /// folder is changed, and wears the change's colour.
  GitSign get _held => this == deleted ? modified : this;

  Color? colour(ThemeData theme) => switch (this) {
    conflict => theme.colorScheme.error,
    added || untracked =>
      theme.brightness == Brightness.dark
          ? const Color(0xFF73C991)
          : const Color(0xFF388A34),
    modified || renamed => flaggedColour(theme),
    deleted => null,
  };

  static GitSign of(StatusEntry entry) {
    if (entry.conflicted) return conflict;
    if (entry.untracked) return untracked;
    return switch (entry.sign) {
      'A' => added,
      'D' => deleted,
      'R' || 'C' => renamed,
      _ => modified,
    };
  }
}

/// The changes of the roots' checkouts, by whole path, and the folders that
/// hold one.
final class _GitMarks {
  _GitMarks(List<(String, GitFacts)> checkouts) {
    for (final (root, facts) in checkouts) {
      for (final entry in facts.status ?? const <StatusEntry>[]) {
        final relative = entry.path.endsWith('/')
            ? entry.path.substring(0, entry.path.length - 1)
            : entry.path;
        final path = '$root/$relative';
        final sign = GitSign.of(entry);
        _signs[path] = sign;
        if (entry.path.endsWith('/')) {
          _newFolders.add(path);
          _hold(path, sign);
        }
        var folder = path;
        while (true) {
          final cut = folder.lastIndexOf('/');
          if (cut <= root.length) break;
          folder = folder.substring(0, cut);
          _hold(folder, sign);
        }
      }
    }
  }

  final _signs = <String, GitSign>{};
  final _newFolders = <String>{};
  final _holding = <String, GitSign>{};

  void _hold(String folder, GitSign sign) {
    final held = sign._held;
    final had = _holding[folder];
    if (had == null || held._weight > had._weight) _holding[folder] = held;
  }

  /// The sign of the file [path]: its own, or untracked under a folder git
  /// does not track.
  GitSign? signOf(String path) {
    if (_signs[path] case final sign?) return sign;
    for (final folder in _newFolders) {
      if (path.startsWith('$folder/')) return GitSign.untracked;
    }
    return null;
  }

  /// The strongest change the folder [path] holds, or untracked when it is
  /// new to git or under a folder that is; none when it holds none.
  GitSign? heldIn(String path) {
    if (_holding[path] case final sign?) return sign;
    for (final folder in _newFolders) {
      if (path.startsWith('$folder/')) return GitSign.untracked;
    }
    return null;
  }
}

/// A name being typed in the tree: of a new file or, with [makesFolder], a
/// new folder in [folder], or with [renaming] the new name of what is
/// there, in its folder [folder].
typedef _Naming = ({String folder, String? renaming, bool makesFolder});

/// The field a name is typed into, in place of a row's name: Enter gives
/// it, Esc leaves it, and going elsewhere gives it too, as in VS Code. A
/// name refused keeps the field; going elsewhere then leaves it. Renaming,
/// the name before its extension is chosen.
class _NameField extends StatefulWidget {
  const _NameField({
    super.key,
    required this.initial,
    required this.style,
    required this.onDone,
    required this.onCancel,
  });

  final String initial;
  final TextStyle? style;
  final Future<bool> Function(String typed) onDone;
  final VoidCallback onCancel;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: _stemOf(widget.initial),
    );
  final _focus = FocusNode(debugLabel: 'files-name');
  var _done = false;

  /// Who had the keys before the field, the console mostly: given them
  /// back when the field closes with them, by Enter or Esc. Asked after
  /// the frame, once the menu that opened the field gave them back.
  FocusNode? _before;

  static int _stemOf(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? dot : name.length;
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_away);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _before = FocusManager.instance.primaryFocus;
      _focus.requestFocus();
    });
  }

  void _away() {
    if (!_focus.hasFocus) unawaited(_give(leaving: true));
  }

  Future<void> _give({required bool leaving}) async {
    if (_done) return;
    _done = true;
    final given = await widget.onDone(_text.text);
    if (given || !mounted) return;
    if (leaving) {
      widget.onCancel();
    } else {
      _done = false;
      _focus.requestFocus();
    }
  }

  void _leave() {
    _done = true;
    widget.onCancel();
  }

  @override
  void dispose() {
    giveKeysBack(_focus, _before);
    _focus
      ..removeListener(_away)
      ..dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _leave},
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.primary),
          borderRadius: BorderRadius.circular(2),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: TextField(
            key: const ValueKey('files-name-field'),
            controller: _text,
            focusNode: _focus,
            // The name before its extension stays chosen, as in VS Code:
            // a desktop field would choose all of it on focus.
            selectAllOnFocus: false,
            style: widget.style,
            maxLines: 1,
            decoration: const InputDecoration.collapsed(hintText: null),
            // Enter keeps the keys here: the field gives them back as it
            // closes, and keeps them when the name is refused.
            onEditingComplete: () {},
            onSubmitted: (_) => unawaited(_give(leaving: false)),
          ),
        ),
      ),
    );
  }
}
