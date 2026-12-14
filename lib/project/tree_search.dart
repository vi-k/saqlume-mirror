import 'dart:io';
import 'dart:typed_data';

import '../console/terminal_row.dart' show compareNatural;
import 'file_tree.dart';

/// Every file under a root, by its path from the root: what the tree's
/// filter looks through, not only the folders read. Null when the root
/// cannot be looked through.
typedef EveryFile = Future<List<String>?> Function(String root);

/// The most files looked through outside git, where nothing says what is
/// a project's: a folder of downloads may hold a million.
const treeSearchLimit = 50000;

/// [EveryFile] on the disk: in a git checkout what git keeps and what it
/// does not ignore (`git ls-files`), as VS Code's search goes; elsewhere
/// the folders read down to [treeSearchLimit] files, never into `.git`.
/// Either way without what the tree never shows ([isNeverShown]): the
/// Finder's `.DS_Store` and AppleDouble files are not found either.
EveryFile everyFileOnDisk({String? git}) => (root) async {
  final checkout =
      FileSystemEntity.typeSync('$root/.git') != FileSystemEntityType.notFound;
  if (git != null && checkout) {
    try {
      final listed = await Process.run(git, [
        'ls-files',
        '-z',
        '--cached',
        '--others',
        '--exclude-standard',
      ], workingDirectory: root);
      if (listed.exitCode == 0) {
        return {
          for (final path in (listed.stdout as String).split('\x00'))
            if (path.isNotEmpty && _shown(path)) path,
        }.toList();
      }
    } on ProcessException {
      // Read the folders instead.
    }
  }
  final found = <String>[];
  try {
    await for (final entity in Directory(
      root,
    ).list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final path = entity.path.substring(root.length + 1);
      if (!_shown(path)) continue;
      found.add(path);
      if (found.length >= treeSearchLimit) break;
    }
  } on FileSystemException {
    if (found.isEmpty) return null;
  }
  return found;
};

/// Whether the tree would show the file at [path], from its root: no
/// folder on the way and not the file's name one it never shows.
bool _shown(String path) {
  final parts = path.split('/');
  for (var at = 0; at < parts.length - 1; at++) {
    if (isNeverShown(parts[at], folder: true)) return false;
  }
  return !isNeverShown(parts.last, folder: false);
}

/// How the letters of a query fall in a file's name, VS Code's quick open
/// way: each of them in their order, anywhere after the one before, small
/// and capital letters alike, so that `capbook` finds `capture_book.dart`.
/// The owner on 2026-11-30: «введя capbook, я хочу найти файл capture_book.
/// так работает быстрый поиск файлов в vscode (Cmd-p)».
typedef NameMatch = ({int score, List<int> letters});

final _space = RegExp(r'\s');

const _none = -1 << 40;
var _best = Int64List(0);
var _run = Int32List(0);
var _from = Int32List(0);

/// [name] against [query], spaces in it left out: null when the letters do
/// not all fall in the name. Of the ways they fall, the one scored highest,
/// as VS Code scores them: letters in a row count more the longer the row,
/// and a letter at the name's start, after `_`, `-`, `.` or a space, or at
/// a capital inside a word counts more than one in a word's middle. [NameMatch.letters]
/// are the places in [name] of the letters matched.
NameMatch? matchName(String name, String query) =>
    _matchName(name, _asked(query));

/// The query as [_matchName] takes it: small letters, no spaces.
List<int> _asked(String query) =>
    query.replaceAll(_space, '').toLowerCase().codeUnits;

/// [name] against [asked]; with [letters] false, only the score, letters
/// left empty: a filter scores every name and wants the letters of the
/// thousand it keeps.
NameMatch? _matchName(String name, List<int> asked, {bool letters = true}) {
  final m = asked.length;
  if (m == 0) return (score: 0, letters: const []);
  final n = name.length;
  if (m > n) return null;
  final lowered = name.toLowerCase();
  final small = lowered.length == n
      ? lowered.codeUnits
      : [
          for (var j = 0; j < n; j++)
            switch (name[j].toLowerCase()) {
              final one when one.length == 1 => one.codeUnitAt(0),
              _ => name.codeUnitAt(j),
            },
        ];
  // Cheap first: the letters in their order at all.
  var at = 0;
  for (var j = 0; j < n && at < m; j++) {
    if (small[j] == asked[at]) at++;
  }
  if (at < m) return null;

  // VS Code's weights (`computeCharScore`, its fuzzy scorer): one for a
  // letter, five times the run before it for a letter that goes on a run,
  // eight at the name's start, four after a separator, and two at a capital
  // inside a word that starts no run.
  int place(int j, {required bool onRun}) {
    if (j == 0) return 8;
    final before = name.codeUnitAt(j - 1);
    if (before == 0x5f || before == 0x2d || before == 0x2e || before == 0x20) {
      return 4;
    }
    if (onRun) return 0;
    final capital = small[j] != name.codeUnitAt(j);
    final smallBefore =
        small[j - 1] == before &&
        String.fromCharCode(before).toUpperCase() !=
            String.fromCharCode(before);
    return capital && smallBefore ? 2 : 0;
  }

  // At i * n + j, for the first i + 1 letters with the last at j: best, the
  // highest score; run, how many letters in a row end there on that way;
  // from, where the letter before stood. Kept between names: a new table a
  // name was most of the time one letter took over 47 000 names.
  if (_best.length < m * n) {
    _best = Int64List(m * n * 2);
    _run = Int32List(m * n * 2);
    _from = Int32List(m * n * 2);
  }
  final best = _best..fillRange(0, m * n, _none);
  final run = _run;
  final from = _from;
  for (var j = 0; j < n; j++) {
    if (small[j] == asked[0]) {
      best[j] = 1 + place(j, onRun: false);
      run[j] = 1;
      from[j] = -1;
    }
  }
  for (var i = 1; i < m; i++) {
    final row = i * n;
    final last = row - n;
    var farBest = _none;
    var farAt = -1;
    for (var j = 1; j < n; j++) {
      // Any place before the one just before: a gap between the letters.
      if (j >= 2 && best[last + j - 2] > farBest) {
        farBest = best[last + j - 2];
        farAt = j - 2;
      }
      if (small[j] != asked[i]) continue;
      final onRun = best[last + j - 1] == _none
          ? _none
          : best[last + j - 1] + 5 * run[last + j - 1] + place(j, onRun: true);
      final apart = farBest == _none ? _none : farBest + place(j, onRun: false);
      if (onRun == _none && apart == _none) continue;
      if (onRun >= apart) {
        best[row + j] = onRun + 1;
        run[row + j] = run[last + j - 1] + 1;
        from[row + j] = j - 1;
      } else {
        best[row + j] = apart + 1;
        run[row + j] = 1;
        from[row + j] = farAt;
      }
    }
  }
  final top = (m - 1) * n;
  var end = -1;
  for (var j = 0; j < n; j++) {
    if (best[top + j] != _none &&
        (end < 0 || best[top + j] > best[top + end])) {
      end = j;
    }
  }
  if (end < 0) return null;
  if (!letters) return (score: best[top + end], letters: const []);
  final places = List.filled(m, 0);
  for (var i = m - 1, j = end; i >= 0; j = from[i * n + j], i--) {
    places[i] = j;
  }
  return (score: best[top + end], letters: places);
}

/// What the filter leaves of a root: its [rows], the letters matched in
/// each file's name by the file's path, and the file found best, Enter's
/// before the arrows move.
typedef Filtered = ({
  List<TreeRow> rows,
  Map<String, List<int>> letters,
  String? best,
});

/// The rows of [root]'s tree that the filter [query] leaves: the files of
/// [every] whose names [matchName] finds it in, with the folders down to
/// them, open; at most [most] files, the best found kept. In the tree's
/// order: folders first, each by name as the Finder orders them.
Filtered filteredRows(
  String root,
  List<String> every,
  String query, {
  int most = 1000,
}) {
  final asked = _asked(query);
  // The higher score first, then the shorter name, then as [every] lists
  // them, in one whole number a file: a sort of records with a comparing
  // function took four seconds over 47 000 names found by one letter.
  final keys = <int>[];
  for (var at = 0; at < every.length; at++) {
    final path = every[at];
    final name = path.substring(path.lastIndexOf('/') + 1);
    final match = _matchName(name, asked, letters: false);
    if (match == null) continue;
    final short = name.length < 0x3ff ? 0x3ff - name.length : 0;
    keys.add(match.score << 40 | short << 30 | (0x3fffffff - at));
  }
  keys.sort((a, b) => b.compareTo(a));
  final kept = [
    for (final key in keys.take(most))
      if (0x3fffffff - (key & 0x3fffffff) case final at)
        if (every[at] case final path)
          (
            at: at,
            match: _matchName(
              path.substring(path.lastIndexOf('/') + 1),
              asked,
            )!,
          ),
  ];
  final under = <String, Set<String>>{};
  final folders = <String>{};
  final letters = <String, List<int>>{};
  for (final file in kept) {
    final path = every[file.at];
    letters['$root/$path'] = file.match.letters;
    final parts = path.split('/');
    for (var i = 0; i < parts.length; i++) {
      final folder = parts.take(i).join('/');
      final entry = parts.take(i + 1).join('/');
      (under[folder] ??= {}).add(entry);
      if (i < parts.length - 1) folders.add(entry);
    }
  }
  final rows = <TreeRow>[];
  void walk(String folder, int depth) {
    final entries = [...?under[folder]]
      ..sort((a, b) {
        final byKind = (folders.contains(a) ? 0 : 1).compareTo(
          folders.contains(b) ? 0 : 1,
        );
        if (byKind != 0) return byKind;
        return compareNatural(
          a.substring(a.lastIndexOf('/') + 1),
          b.substring(b.lastIndexOf('/') + 1),
        );
      });
    for (final entry in entries) {
      final folder = folders.contains(entry);
      rows.add(
        TreeRow(
          root: root,
          path: '$root/$entry',
          name: entry.substring(entry.lastIndexOf('/') + 1),
          depth: depth,
          folder: folder,
          open: folder,
        ),
      );
      if (folder) walk(entry, depth + 1);
    }
  }

  walk('', 1);
  return (
    rows: rows,
    letters: letters,
    best: kept.isEmpty ? null : '$root/${every[kept.first.at]}',
  );
}
