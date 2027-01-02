import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../console/terminal_row.dart' show compareNatural;

import 'folder_watcher.dart';
import 'worktree_watch.dart' show FolderWatch;

/// One file or folder of a folder the tree read.
typedef TreeEntry = ({String name, bool folder});

/// Reads the entries of a folder, by its whole path; null when it cannot be
/// read.
typedef FolderLister = Future<List<TreeEntry>?> Function(String folder);

/// The [names] of entries of [folder] that git ignores; none outside git.
typedef IgnoredAsk = Future<Set<String>> Function(
  String folder,
  List<String> names,
);

/// One row of the tree as it stands: a root, a folder or a file.
@immutable
final class TreeRow {
  const TreeRow({
    required this.root,
    required this.path,
    required this.name,
    required this.depth,
    required this.folder,
    this.open = false,
    this.ignored = false,
  });

  /// The root the row stands under, the row's own path for a root.
  final String root;

  /// The whole path of the file or folder.
  final String path;

  final String name;

  /// How deep under its root: zero for the root itself.
  final int depth;

  final bool folder;

  /// Whether a folder shows what is in it.
  final bool open;

  /// Whether git ignores it, or a folder above it.
  final bool ignored;

  bool get isRoot => depth == 0;

  @override
  bool operator ==(Object other) =>
      other is TreeRow &&
      other.root == root &&
      other.path == path &&
      other.name == name &&
      other.depth == depth &&
      other.folder == folder &&
      other.open == open &&
      other.ignored == ignored;

  @override
  int get hashCode =>
      Object.hash(root, path, name, depth, folder, open, ignored);

  @override
  String toString() =>
      'TreeRow(${'  ' * depth}$name${folder ? '/' : ''}'
      '${open ? ' open' : ''}${ignored ? ' ignored' : ''})';
}

/// Names the tree never shows: git's own folder, or a worktree's `.git`
/// file, and the Finder's notes on a folder. The design of 2026-11-29: what
/// agents keep in hidden folders is shown, `.claude` and `.saqlume` among
/// them.
const _neverShown = {'.git', '.DS_Store'};

/// Whether the tree never shows an entry by [name]: one of [_neverShown],
/// or a file whose name starts with `._`, the AppleDouble file macOS
/// writes beside each file on a volume without extended attributes
/// (exFAT, FAT, a share): `._main.dart` for `main.dart` (task 307, as the
/// tracker's history leaves them out in task 175). Only the start counts:
/// `.._x` and `a._b` are shown, and so is a folder by such a name, which
/// macOS does not write. The file stays on the disk.
bool isNeverShown(String name, {required bool folder}) =>
    _neverShown.contains(name) || (!folder && name.startsWith('._'));

/// The files and folders of one or more roots, as the Explorer panel shows
/// them: the folders the owner opened are read, the rest are not, and a
/// watch of each root reads again a folder in which something changed. See
/// `docs/records/2026-11-29-explorer-design.md`.
///
/// Folders come first, then files, each by name in the Finder's order: a
/// run of digits by its value, capitals as small letters ([compareNatural],
/// as the window's terminals are ordered).
class FileTree extends ChangeNotifier {
  FileTree({
    FolderLister? list,
    this._ignored,
    FolderWatch? watch,
    this.settle = const Duration(milliseconds: 150),
    this.onOpenChanged,
  }) : _list = list ?? listFolder,
       _watch = watch ?? FolderWatcher.shared.watchPaths;

  final FolderLister _list;
  final IgnoredAsk? _ignored;
  final FolderWatch _watch;

  /// How long changes heard are gathered before their folders are read
  /// again: an agent writes a dozen files at once.
  final Duration settle;

  /// The folders open under [root] changed by the owner's hand, or because
  /// one of them is gone: given as paths from the root, the root itself as
  /// the empty path. For the window's memory.
  final void Function(String root, Set<String> open)? onOpenChanged;

  var _roots = const <String>[];

  /// The open folders, the roots among them, by their whole paths.
  final _open = <String>{};

  /// What each folder read holds, by the folder's whole path.
  final _read = <String, List<TreeEntry>>{};

  /// The ignored names of each folder read.
  final _ignoredIn = <String, Set<String>>{};

  /// The folders being read now, each with the turn it was asked on: an
  /// answer of an older turn is dropped.
  final _reading = <String, int>{};
  var _turn = 0;

  /// The reads under way, by folder: the last asked of each.
  final _pending = <String, Future<void>>{};

  final _subscriptions = <String, StreamSubscription<String>>{};
  final _heard = <String>{};
  Timer? _settling;
  var _disposed = false;

  List<TreeRow>? _rows;

  /// The roots, in their order.
  List<String> get roots => _roots;

  /// Shows [roots], in their order, with the folders of [open] open: whole
  /// paths, by root; a root missing from [open] is open when it is the
  /// last: the session's own checkout, the main one folded over it. The same
  /// roots again change nothing.
  void setRoots(
    List<String> roots, {
    Map<String, Set<String>> open = const {},
  }) {
    if (listEquals(roots, _roots)) return;
    final before = _roots.toSet();
    // Told by the roots as they stood: a root nested in one going stays.
    for (final root in before.difference(roots.toSet())) {
      unawaited(_subscriptions.remove(root)?.cancel());
      bool under(String path) => _owns(root, path);
      _open.removeWhere(under);
      _read.removeWhere((path, _) => under(path));
      _ignoredIn.removeWhere((path, _) => under(path));
    }
    _roots = List.unmodifiable(roots);
    for (final (index, root) in roots.indexed) {
      if (before.contains(root)) continue;
      final remembered = open[root];
      if (remembered == null) {
        if (index == roots.length - 1) _open.add(root);
      } else {
        _open.addAll(remembered);
      }
      try {
        _subscriptions[root] = _watch(root)
            .listen(_changed, onError: (Object _, StackTrace _) {});
      } on FileSystemException {
        // A root gone between the session's word and the watch: it reads
        // as empty, and the next roots are told anew.
      }
    }
    _changedRows();
    for (final folder in [..._open]) {
      if (_isShown(folder)) unawaited(_ensureRead(folder));
    }
  }

  /// Whether the folder [path] is open.
  bool isOpen(String path) => _open.contains(path);

  /// Whether [root] and the folders open under it are read, and none is
  /// being read: its rows stand as tall as they will.
  bool settled(String root) =>
      _read.containsKey(root) &&
      !_pending.keys.any((folder) => _owns(root, folder));

  /// The folders open under [root], as paths from it: what the window
  /// remembers.
  Set<String> openUnder(String root) => {
    for (final path in _open)
      if (path == root)
        ''
      else if (_owns(root, path))
        path.substring(root.length + 1),
  };

  /// Opens or closes the folder [path], by the owner's hand.
  void setOpen(String path, {required bool open}) {
    final changed = open ? _open.add(path) : _open.remove(path);
    if (!changed) return;
    if (open) unawaited(_ensureRead(path));
    _changedRows();
    _tell(path);
  }

  /// Opens and closes folders under [root] till those of [open] are, given as
  /// [openUnder] gives them, by another tree of the same root: nothing is told.
  void adoptOpen(String root, Iterable<String> open) {
    if (!_roots.contains(root)) return;
    final wanted = {
      for (final path in open) path.isEmpty ? root : '$root/$path',
    };
    final now = {
      for (final path in _open)
        if (_owns(root, path)) path,
    };
    if (setEquals(wanted, now)) return;
    _open
      ..removeAll(now.difference(wanted))
      ..addAll(wanted);
    for (final folder in wanted) {
      if (_isShown(folder)) unawaited(_ensureRead(folder));
    }
    _changedRows();
  }

  /// Opens or closes [path] and every folder in it that has been read: an
  /// Option-click on a folder.
  void setOpenDeep(String path, {required bool open}) {
    if (!open) {
      final root = rootOf(path);
      _open.removeWhere(
        (other) =>
            other == path ||
            other.startsWith('$path/') && rootOf(other) == root,
      );
    } else {
      void openIn(String folder) {
        _open.add(folder);
        unawaited(_ensureRead(folder));
        for (final entry in _read[folder] ?? const <TreeEntry>[]) {
          final inner = _join(folder, entry.name);
          if (entry.folder && !_roots.contains(inner)) openIn(inner);
        }
      }

      openIn(path);
    }
    _changedRows();
    _tell(path);
  }

  /// Closes every folder under [root], the root itself left open.
  void collapseAll(String root) {
    _open.removeWhere((path) => path != root && _owns(root, path));
    _open.add(root);
    _changedRows();
    _tell(root);
  }

  /// Opens the folders down to [path], under the root that holds it, and
  /// completes once each has been read: the row of the file a tab shows.
  /// False when no root holds it.
  Future<bool> reveal(String path) async {
    final root = rootOf(path);
    if (root == null) return false;
    var changed = false;
    var folder = root;
    // The folders above [path] from the root down; not [path] itself.
    final above = path == root
        ? const <String>[]
        : (path.substring(root.length + 1).split('/')..removeLast());
    final reads = <Future<void>>[];
    for (final name in [null, ...above]) {
      if (name != null) folder = _join(folder, name);
      if (_open.add(folder)) changed = true;
      reads.add(_ensureRead(folder));
    }
    if (changed) {
      _changedRows();
      _tell(root);
    }
    await Future.wait(reads);
    return true;
  }

  /// The root that holds [path], the longest when roots nest: a worktree
  /// inside the main checkout.
  String? rootOf(String path) {
    String? found;
    for (final root in _roots) {
      if ((path == root || path.startsWith('$root/')) &&
          (found == null || root.length > found.length)) {
        found = root;
      }
    }
    return found;
  }

  /// Whether [path] is [root] or under it, and under no root nested in it.
  bool _owns(String root, String path) =>
      path == root || path.startsWith('$root/') && rootOf(path) == root;

  /// The rows the tree shows, top to bottom. A root nested in another, a
  /// worktree in its main checkout, is not shown again inside that one:
  /// it stands as a root of its own.
  List<TreeRow> get rows => _rows ??= List.unmodifiable(_build());

  List<TreeRow> _build() {
    final rows = <TreeRow>[];
    void walk(String root, String folder, int depth, bool ignored) {
      if (!_open.contains(folder)) return;
      final ignoredHere = _ignoredIn[folder] ?? const <String>{};
      for (final entry in _read[folder] ?? const <TreeEntry>[]) {
        final path = _join(folder, entry.name);
        if (entry.folder && _roots.contains(path)) continue;
        final quiet = ignored || ignoredHere.contains(entry.name);
        rows.add(
          TreeRow(
            root: root,
            path: path,
            name: entry.name,
            depth: depth,
            folder: entry.folder,
            open: entry.folder && _open.contains(path),
            ignored: quiet,
          ),
        );
        if (entry.folder) walk(root, path, depth + 1, quiet);
      }
    }

    for (final root in _roots) {
      rows.add(
        TreeRow(
          root: root,
          path: root,
          name: _nameOf(root),
          depth: 0,
          folder: true,
          open: _open.contains(root),
        ),
      );
      walk(root, root, 1, false);
    }
    return rows;
  }

  /// Whether [folder] is in sight: it and every folder above it under its
  /// root are open.
  bool _isShown(String folder) {
    final root = rootOf(folder);
    if (root == null) return false;
    var at = folder;
    while (true) {
      if (!_open.contains(at)) return false;
      if (at == root) return true;
      at = at.substring(0, at.lastIndexOf('/'));
    }
  }

  /// Reads [folder] anew, whatever was read of it before.
  Future<void> _readFolder(String folder) {
    final read = _readNow(folder);
    _pending[folder] = read;
    return read.whenComplete(() {
      if (identical(_pending[folder], read)) _pending.remove(folder);
    });
  }

  Future<void> _readNow(String folder) async {
    if (_disposed || rootOf(folder) == null) return;
    final turn = _reading[folder] = ++_turn;
    final entries = await _list(folder) ?? const <TreeEntry>[];
    final shown = [
      for (final entry in entries)
        if (!isNeverShown(entry.name, folder: entry.folder)) entry,
    ]..sort(_finderOrder);
    final ask = _ignored;
    final ignored = ask == null || shown.isEmpty
        ? const <String>{}
        : await ask(folder, [for (final entry in shown) entry.name]);
    if (_disposed || _reading[folder] != turn) return;
    _reading.remove(folder);
    if (rootOf(folder) == null) return;
    _read[folder] = List.unmodifiable(shown);
    _ignoredIn[folder] = ignored;
    _forgetGone(folder, shown);
    _changedRows();
    // A folder opened before, under one read only now, is read in its turn.
    for (final entry in shown) {
      final path = _join(folder, entry.name);
      if (entry.folder && _open.contains(path) && !_read.containsKey(path)) {
        unawaited(_ensureRead(path));
      }
    }
  }

  /// [folder] read, or being read: a folder read already is not read
  /// again, but one being read is waited for.
  Future<void> _ensureRead(String folder) {
    if (_read.containsKey(folder)) return Future.value();
    return _pending[folder] ?? _readFolder(folder);
  }

  /// Closes the folders open under [folder] that it no longer holds: of
  /// its own root only, a root nested in it being no folder of its.
  void _forgetGone(String folder, List<TreeEntry> held) {
    final names = {
      for (final entry in held)
        if (entry.folder) entry.name,
    };
    final root = rootOf(folder);
    final gone = [
      for (final path in _open)
        if (path.startsWith('$folder/') &&
            rootOf(path) == root &&
            !names.contains(path.substring(folder.length + 1).split('/').first))
          path,
    ];
    if (gone.isEmpty) return;
    for (final path in gone) {
      _open.remove(path);
      _read.remove(path);
      _ignoredIn.remove(path);
    }
    _tell(folder);
  }

  /// Reads again the folders of [paths], as when the watch hears them: the
  /// tree's own operations say what they changed, not waiting for it.
  void heard(Iterable<String> paths) => paths.forEach(_changed);

  void _changed(String path) {
    if (_disposed || path.contains('/.git/') || path.endsWith('/.git')) {
      return;
    }
    if (path.endsWith('/.gitignore')) {
      // What git ignores may change anywhere under it.
      _heard.addAll(_read.keys);
    } else {
      final slash = path.lastIndexOf('/');
      if (slash > 0) _heard.add(path.substring(0, slash));
      _heard.add(path);
    }
    _settling ??= Timer(settle, _settled);
  }

  void _settled() {
    _settling = null;
    final heard = {..._heard};
    _heard.clear();
    for (final folder in heard) {
      if (_read.containsKey(folder)) unawaited(_readFolder(folder));
    }
  }

  void _tell(String path) {
    final root = rootOf(path);
    if (root != null) onOpenChanged?.call(root, openUnder(root));
  }

  void _changedRows() {
    _rows = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _settling?.cancel();
    for (final subscription in _subscriptions.values) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    super.dispose();
  }
}

String _join(String folder, String name) =>
    folder == '/' ? '/$name' : '$folder/$name';

String _nameOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 || slash == path.length - 1
      ? path
      : path.substring(slash + 1);
}

int _finderOrder(TreeEntry a, TreeEntry b) {
  if (a.folder != b.folder) return a.folder ? -1 : 1;
  return compareNatural(a.name, b.name);
}

/// The entries of [folder], a link to a folder read as a folder; null when
/// the folder cannot be read.
Future<List<TreeEntry>?> listFolder(String folder) async {
  final entries = <TreeEntry>[];
  try {
    await for (final entry in Directory(folder).list(followLinks: false)) {
      entries.add((
        name: entry.path.substring(entry.path.lastIndexOf('/') + 1),
        folder:
            entry is Directory ||
            (entry is Link && await FileSystemEntity.isDirectory(entry.path)),
      ));
    }
  } on FileSystemException {
    return null;
  }
  return entries;
}

/// Asks the git at [git] which names of a folder it ignores, by
/// `git check-ignore`, the names given on its input as git reads them
/// whatever their letters; none outside a checkout, and none when git fails.
IgnoredAsk gitIgnoredAsk(String git) => (folder, names) async {
  try {
    final process = await Process.start(git, [
      'check-ignore',
      '-z',
      '--stdin',
    ], workingDirectory: folder);
    final out = process.stdout.transform(utf8.decoder).join();
    unawaited(process.stderr.drain<void>());
    process.stdin.add(utf8.encode(names.map((name) => '$name\x00').join()));
    await process.stdin.close();
    final said = await out;
    // One: none of them ignored; 128: no checkout here.
    if (await process.exitCode != 0) return const <String>{};
    return {
      for (final name in said.split('\x00'))
        if (name.isNotEmpty) name,
    };
  } on ProcessException {
    return const <String>{};
  } on IOException {
    // Git gone before it read what it was given.
    return const <String>{};
  }
};
