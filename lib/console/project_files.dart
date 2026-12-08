import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

/// Folders a search for a file passes by besides the hidden ones, `.git`
/// and `.dart_tool` among those: what builds make and what they fetch.
const _passedBy = {'build', 'node_modules', 'Pods', 'DerivedData'};

/// How many entries a search looks at before it gives up: far more than a
/// project has, far fewer than a home folder does.
const _mostSeen = 200000;

/// The files under [root] whose path ends in `/[tail]`, the fewest folders
/// down first: a file written without its folders, as `md_view.dart` or
/// `markdown/md_view.dart`, looked for in its project when it is pressed.
/// The owner's question of 2026-11-11, «в файлах документации файлы часто
/// записаны без пути. мы может искать такие файлы в проекте и предлагать
/// открыть их?»; it runs apart from the window, as a big project takes a
/// while.
Future<List<String>> findInProject(String root, String tail) =>
    Isolate.run(() => findInProjectNow(root, tail));

/// [findInProject] on the caller's own thread; at most [most] files.
///
/// What builds make and fetch ([_passedBy]) is looked in only when the rest
/// of the project has none, level by level down, so that a big one does not
/// take the search before a near one: an agent builds files there and names
/// them, as `aver-sources/build/Авер_usfm.zip` was named (the owner on
/// 2026-11-16, «пусть ищет и в основной копии»).
///
/// Hidden folders are looked in last, when nothing else has the name, level
/// by level down and no deeper than the first level that has it: an agent
/// keeps its notes and answers there and names them without the folder, as
/// a conversation named `2026-11-21-app-scope-astra.md` of `.git/wip` (the
/// owner on 2026-11-21, «в сессии saqlume-chat не открывается
/// 2026-11-21-app-scope-astra.md»).
List<String> findInProjectNow(String root, String tail, {int most = 20}) {
  for (final reach in _Reach.values) {
    final found = _findNow(root, tail, most: most, reach: reach);
    if (found.isNotEmpty) return found;
  }
  return const [];
}

/// How far a pass of the search goes: past hidden folders and [_passedBy],
/// past hidden folders only, or into every folder.
enum _Reach { near, built, hidden }

/// The files under [root] whose path ends in `/[tail]`, in the folders
/// [reach] lets in; past [_Reach.near], level by level down.
///
/// Each folder asks the file system for `[tail]` in it instead of comparing
/// the names it lists: macOS keeps a name in the form it was written, and a
/// letter such as `ё` may lie on the disk as `е` with a mark after it while
/// the conversation writes it as one letter. The two are the same name to
/// the file system, as to a path the console opens straight
/// (`consoleLinkTarget`), and were two to `==`: the owner on 2026-11-21, «в
/// сессии hisbible не открывается файл настройки-низ-тёмная.png», while its
/// `-светлая` twin opened. The path found is spelled as [tail] is.
List<String> _findNow(
  String root,
  String tail, {
  required int most,
  required _Reach reach,
}) {
  final found = <String>[];
  final waiting = ListQueue<(Directory, int)>()..add((Directory(root), 0));
  int? foundLevel;
  var seen = 0;
  while (waiting.isNotEmpty && seen < _mostSeen) {
    final (folder, level) = reach == _Reach.near
        ? waiting.removeLast()
        : waiting.removeFirst();
    if (reach == _Reach.hidden && foundLevel != null && level > foundLevel) {
      break;
    }
    final List<FileSystemEntity> entries;
    try {
      entries = folder.listSync(followLinks: false);
    } on FileSystemException {
      continue;
    }
    // A checkout inside the project, such as a worktree under `.claude`, is
    // a project of its own.
    if (reach == _Reach.hidden &&
        level > 0 &&
        entries.any((entry) => entry.path.endsWith('/.git'))) {
      continue;
    }
    for (final entry in entries) {
      seen++;
      final path = entry.path;
      final base = path.substring(path.lastIndexOf('/') + 1);
      if (entry is Directory &&
          (reach == _Reach.hidden || !base.startsWith('.')) &&
          (reach == _Reach.built || !_passedBy.contains(base))) {
        waiting.add((entry, level + 1));
      }
    }
    final from = folder.path.endsWith('/') ? folder.path : '${folder.path}/';
    final path = '$from$tail';
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.file) {
      found.add(path);
      foundLevel ??= level;
    }
  }
  found.sort((a, b) {
    final byDepth = _depth(a).compareTo(_depth(b));
    return byDepth != 0 ? byDepth : a.compareTo(b);
  });
  return found.take(most).toList();
}

int _depth(String path) => '/'.allMatches(path).length;

/// The checkout [folder] is in: the nearest folder up from it with a `.git`,
/// a worktree's own one; null outside git.
String? checkoutOf(String folder, {required bool Function(String) exists}) {
  var directory = folder;
  while (true) {
    if (exists('$directory/.git')) return directory;
    final cut = directory.lastIndexOf('/');
    if (cut < 0 || directory == '/') return null;
    directory = cut == 0 ? '/' : directory.substring(0, cut);
  }
}
