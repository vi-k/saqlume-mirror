import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show ChangeNotifier, Listenable, TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../app/action_log.dart';
import '../changes/changes_words.dart' show StageNames;
import '../changes/line_comments_book.dart';
import '../changes/task_changes.dart' show ChangesNear;
import '../changes/task_changes_book.dart';
import '../core/platform/host_commands.dart';
import '../highlight/code_tones.dart';
import '../tracker/tracker_model.dart' show TrackerNumber, TrackerRef;
import 'project_files.dart';

/// What a Cmd-click in the console came to, for the journal.
enum ConsoleLinkKind { file, address, noFile }

/// What a Cmd-click on [text] opens: an address with a scheme, a file of this
/// Mac, or nothing. Port of `ConsoleLink.url` (macos/Runner/AppConsole.swift).
///
/// An address with a scheme is opened as it is. A path, or a `file:` address
/// of this Mac — no host, `localhost`, or one of [hostNames] — is the file it
/// names, and nothing when it names none: an address Finder cannot open
/// answered «не удаётся открыть программу -50», the owner on 2026-10-16. A
/// path that is not from the root or from home is read from [folder], where
/// the conversation works, as Claude Code writes it. A line after the name —
/// `:12`, `:12:5`, `:12-20`, `#L12` — and a stop or a comma at its end are
/// let go when the file is found without them.
///
/// [folder] may be written from home, `~/…`, as the helper writes it. A
/// path not in a linked worktree is read from the same folder of its main
/// checkout, which [read] finds in the worktree's `.git` file: an agent
/// working in a worktree names files of the main one too (the owner on
/// 2026-11-12: «из истории сейчас не получилось открыть файл»).
Uri? consoleLinkTarget(
  String text, {
  String? folder,
  required String home,
  required Set<String> hostNames,
  required bool Function(String path) exists,
  String? Function(String path)? read,
}) {
  final link = text.replaceAll(_edgeSpaces, '');
  // A dot or a slash before the first colon is a path's: `main.dart:12` is a
  // file and its line.
  final scheme = _scheme.firstMatch(link)?.group(1)?.toLowerCase();
  if (scheme == null) {
    return _file(link, folder: folder, home: home, exists: exists, read: read);
  }
  if (scheme != 'file') return Uri.tryParse(link);
  final address = Uri.tryParse(link);
  if (address == null || !_isThisMac(address.host, hostNames)) return null;
  final path = _decoded(address.path) ?? address.path;
  return _file(path, folder: folder, home: home, exists: exists, read: read);
}

final _scheme = RegExp('^([A-Za-z][A-Za-z0-9+-]*):');

/// Whether [text] starts with an address's scheme, as [consoleLinkTarget]
/// reads one: a dot before the first colon is a path's, and
/// `requirements.md:12` is a file and its line.
bool consoleLinkHasScheme(String text) => _scheme.hasMatch(text);

// Spaces and tabs, as Foundation's `.whitespaces` has them, and no newline.
final _edgeSpaces = RegExp(r'^[\t\p{Zs}]+|[\t\p{Zs}]+$', unicode: true);

bool _isThisMac(String host, Set<String> names) {
  final name = host.toLowerCase();
  return name.isEmpty || name == 'localhost' || names.contains(name);
}

Uri? _file(
  String path, {
  required String? folder,
  required String home,
  required bool Function(String path) exists,
  required String? Function(String path)? read,
}) {
  // A name cut from its place or its line is decoded by itself too:
  // `a%23b.html#end` is `a#b.html` at `#end`, and decoded whole it would be
  // cut at the name's own `#` (the review of task 440).
  final written = _names(path);
  final names = [
    ...written,
    for (final name in written) ?_decoded(name),
    if (_decoded(path) case final decoded?) ..._names(decoded),
  ];
  final from = folder == null ? null : _fromHome(folder, home);
  final folders = [
    from,
    if (from != null && read != null)
      ?mainFolderOf(from, exists: exists, read: read),
  ];
  for (final folder in folders) {
    // A name whose place the path would fold goes after every other name
    // of every spelling: `?p=a/../b` is its own file's (the review of task
    // 406, rounds 1 and 2), unless no such file is there and a folder has
    // `#` in its name.
    final folded = <String>[];
    for (final name in names) {
      if (_folds(name)) {
        folded.add(name);
        continue;
      }
      final whole = _whole(name, folder: folder, home: home);
      if (whole != null && exists(whole)) return Uri.file(whole);
    }
    for (final name in folded) {
      final whole = _whole(name, folder: folder, home: home);
      if (whole != null && exists(whole)) return Uri.file(whole);
    }
  }
  return null;
}

/// Whether the path would fold [name]'s place, its `..`, `.` or `//` after
/// its `#` or `?`.
bool _folds(String name) {
  final mark = name.indexOf(_mark);
  return mark >= 0 && !_standardized('/$name').endsWith(name.substring(mark));
}

/// [folder] whole when it is written from home, `~/…`.
String _fromHome(String folder, String home) =>
    folder == '~' || folder.startsWith('~/')
    ? home + folder.substring(1)
    : folder;

/// The folder of the main checkout that [folder], in a linked worktree,
/// stands for: the worktree's `.git` file, which [read] gives, names
/// `<main>/.git/worktrees/<name>`. Null outside a linked worktree.
String? mainFolderOf(
  String folder, {
  required bool Function(String path) exists,
  required String? Function(String path) read,
}) {
  final checkout = checkoutOf(folder, exists: exists);
  if (checkout == null) return null;
  final text = read('$checkout/.git');
  if (text == null) return null;
  final gitdir = _gitdir.firstMatch(text)?.group(1);
  final cut = gitdir?.lastIndexOf('/.git/worktrees/') ?? -1;
  if (gitdir == null || cut <= 0) return null;
  return gitdir.substring(0, cut) + folder.substring(checkout.length);
}

final _gitdir = RegExp(r'^gitdir:\s*(.+?)\s*$', multiLine: true);

/// [text] with its `%XX` turned back into what they stand for; null when it
/// has a `%` that stands for nothing, as `removingPercentEncoding` says.
String? _decoded(String text) {
  // Dart says a `%` without two hex digits after it with an ArgumentError,
  // and bytes that are not UTF-8 with a FormatException.
  try {
    return Uri.decodeComponent(text);
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

/// The name as written, then without what follows `#` or `?`, then without
/// the stops and commas at its end, then without a line after it.
///
/// Ghostty's pattern lets a path end in a stop, as an address cannot: a
/// sentence that ends right after a path in backticks, which the console
/// shows without them, did not open (the owner, 2026-10-20).
List<String> _names(String path) {
  final names = [path];
  final mark = path.indexOf(_mark);
  if (mark >= 0) names.add(path.substring(0, mark));
  final stops = _stopsTail.firstMatch(names.last);
  if (stops != null) names.add(names.last.substring(0, stops.start));
  final last = names.last;
  final line = _lineTail.firstMatch(last);
  if (line != null) names.add(last.substring(0, line.start));
  return names;
}

/// The line, and the column when there is one, that [text] names after the
/// file it opened as [path]: `:12`, `:12:5`, `:12-20`, `#L12`, `#L12C5`,
/// `#L12-L20`. Nothing when [text] names none, or when what looks like one
/// is part of the file's own name.
({int line, int? column})? consoleLinkLine(String text, String path) {
  final link = text.replaceAll(_edgeSpaces, '').replaceFirst(_stopsTail, '');
  final match = _place.firstMatch(link);
  if (match == null || path.endsWith(match[0]!)) return null;
  final line = int.tryParse(match[1] ?? match[3] ?? '');
  final column = int.tryParse(match[2] ?? match[4] ?? '');
  if (line == null || line < 1) return null;
  return (line: line, column: column != null && column > 0 ? column : null);
}

final _place = RegExp(
  r'(?::([0-9]+)(?:-[0-9]+)?(?::([0-9]+)(?:-[0-9]+)?)?'
  r'|#L([0-9]+)(?:C([0-9]+))?(?:-L?[0-9]+(?:C[0-9]+)?)?)$',
);

/// The place [text] names in the file it opened as [path]: what follows
/// the file's name, its parameters `?…` and its section `#…`, as written —
/// `details.html#errors`, `deck.html?lang=ru` (task 406). A `file:`
/// address's own query and fragment. Nothing when [text] names none, or
/// when what looks like one is part of the file's own name. A line,
/// `#L12`, is a place too: [consoleLinkLine] tells it apart.
String? consoleLinkPlace(String text, String path) {
  final link = text.replaceAll(_edgeSpaces, '');
  if (consoleLinkHasScheme(link)) {
    final address = Uri.tryParse(link);
    if (address == null || !address.isScheme('file')) return null;
    return addressPlace(address);
  }
  final bare = link.replaceFirst(_stopsTail, '');
  final mark = bare.indexOf(_mark);
  if (mark < 0) return null;
  final tail = bare.substring(mark);
  if (tail.length < 2 ||
      path.endsWith(tail) ||
      path.endsWith(_decoded(tail) ?? tail)) {
    return null;
  }
  return tail;
}

/// The place [address] names in its file: `?query#fragment`, either alone,
/// as the address writes them; nothing when it has neither.
String? addressPlace(Uri address) {
  final query = address.hasQuery && address.query.isNotEmpty
      ? '?${address.query}'
      : '';
  final fragment = address.hasFragment && address.fragment.isNotEmpty
      ? '#${address.fragment}'
      : '';
  final place = query + fragment;
  return place.isEmpty ? null : place;
}

final _mark = RegExp('[#?]');
final _stopsTail = RegExp(r'[.,]+$');
final _lineTail = RegExp(r'(:[0-9]+(-[0-9]+)?){1,2}$');

String? _whole(String name, {required String? folder, required String home}) {
  final String whole;
  if (name.startsWith('/')) {
    whole = name;
  } else if (name == '~' || name.startsWith('~/')) {
    whole = home + name.substring(1);
  } else if (folder != null && name.isNotEmpty) {
    whole = '$folder/$name';
  } else {
    return null;
  }
  return _standardized(whole);
}

/// [path] without `.`, doubled and trailing slashes, and with `..` of a path
/// from the root taken back a folder, as `standardizingPath` makes it. By the
/// letters only: the file is opened by the name the conversation wrote, and
/// links on the way are the opener's to follow.
String _standardized(String path) {
  final rooted = path.startsWith('/');
  final parts = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..' && rooted) {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(part);
  }
  final joined = parts.join('/');
  return rooted ? '/$joined' : joined;
}

/// The implicit link (a path in plain text) that covers [index] of [line] —
/// UTF-16 index, not a cell column; port of ghosttyImplicitLinkRegex.
///
/// SwiftTerm 1.18.0 (`Terminal.swift`) finds the matches of the line in turn
/// and takes the first that covers the cell, passing over one right after a
/// `$`: Ghostty says that with a lookbehind ICU lacks, and so does this.
({int start, int end, String text})? implicitLinkAt(String line, int index) {
  for (final match in _implicitLink.allMatches(line)) {
    if (match.start == match.end) continue;
    if (match.start > 0 && line[match.start - 1] == r'$') continue;
    if (index >= match.start && index < match.end) {
      return (start: match.start, end: match.end, text: match[0]!);
    }
  }
  return null;
}

/// [link] as found, then cut before each space past [index] of it, longest
/// first: what a Command-click at [index] may name.
///
/// A path with no dot in it takes the words after it on its line: in
/// `~/development/my here` the pattern finds `~/development/my here`, and
/// the folder did not open. A cut keeps the click in it, so a click on the
/// word after the path names nothing.
List<String> spaceCutsAt(String link, int index) {
  final cuts = [link];
  for (var at = link.length - 1; at > index; at--) {
    if (link[at] == ' ' && link[at - 1] != ' ') {
      cuts.add(link.substring(0, at));
    }
  }
  return cuts;
}

/// The word with a slash in it that covers [index] of [line]: a path the
/// pattern does not take for a link, the caller asks the disk.
///
/// The pattern takes a path from the conversation's folder only when it has
/// a dot, so that `and/or` is no link; `docs/` and `lib/console` are folders
/// of the project all the same, and the owner asked on 2026-11-09 for a
/// Command-click to open them in the Finder.
String? slashWordAt(String line, int index) {
  final word = pathWordAt(line, index);
  return word != null && word.contains('/') ? word : null;
}

/// The word of path characters that covers [index] of [line], as
/// `md_view.dart:12`: a file's name the pattern does not take for a link
/// without a slash in it, which [ConsoleLinks.searchable] may look for in
/// its project.
String? pathWordAt(String line, int index) {
  if (index < 0 || index >= line.length) return null;
  bool inWord(int at) => _wordChar.hasMatch(line[at]);
  if (!inWord(index)) return null;
  var start = index;
  while (start > 0 && inWord(start - 1)) {
    start--;
  }
  var end = index + 1;
  while (end < line.length && inWord(end)) {
    end++;
  }
  return line.substring(start, end);
}

/// A character of a path, as the pattern's own path characters have it.
final _wordChar = RegExp(_icuWords(r'[\w\-.~:/?#@!$&*+;=%]'), unicode: true);

/// The path with spaces in it that covers [index] of [line] and names a file
/// or a folder, the longest there is, with the line or the place after it;
/// null when there is none.
///
/// The pattern takes no space before a path's first dot, and none of the
/// marks a name may hold, `—` or a comma: `/Users/me/Downloads/Bible — how
/// to.jpg` in a code block, in a command's output or in plain words did not
/// open, while the same path in backticks did ([codeSpanAt]; the owner,
/// 2026-12-23). Only the disk can say where such a name ends, and it is
/// asked of the name as written: read as a link, `docs/a.md#L12,docs/b.md`
/// is `a.md`, wherever in it the click is.
String? spacedPathAt(
  ConsoleLinks links,
  String line,
  int index, {
  String? folder,
}) {
  if (index < 0 || index >= line.length) return null;
  // No path is longer than the system lets one be.
  final from = math.max(0, index - _longestPath);
  final text = line.substring(
    from,
    math.min(line.length, index + _longestPath),
  );
  if (!text.contains('/')) return null;
  final at = index - from;
  bool inWord(int at) => at >= 0 && _wordChar.hasMatch(text[at]);
  final there = links._asWritten(folder);
  for (var start = 0; start <= at; start++) {
    if (!inWord(start) || inWord(start - 1) && !_startsInWord(text, start)) {
      continue;
    }
    final reach = _pathReach(text, start, there);
    if (reach == start) continue;
    // A path of one word is the pattern's.
    var word = start;
    while (word < reach && inWord(word)) {
      word++;
    }
    for (var end = reach; end > word; end--) {
      if (text[end - 1] == ' ') continue;
      final after = _afterPath.matchAsPrefix(text, end);
      if (after == null || after.end <= at) continue;
      if (there(text.substring(start, end))) {
        return text.substring(start, after.end);
      }
    }
  }
  return null;
}

/// Whether a path may start at [at] of [text] inside a word: after `=`, as
/// in `output=/Users/me/a.jpg`, or whole after `:`; never in an address,
/// `https://a.b/?file=docs/a.md`.
bool _startsInWord(String text, int at) {
  final whole = text[at] == '/' || text[at] == '~';
  if (text[at - 1] != '=' && !(text[at - 1] == ':' && whole)) return false;
  if (text.startsWith('//', at)) return false;
  var word = at;
  while (word > 0 && _wordChar.hasMatch(text[word - 1])) {
    word--;
  }
  return !text.substring(word, at).contains('://');
}

/// How far in [text] a path from [start] may go: a slash is its own only
/// after a folder that is [there], and a name between slashes has its
/// limit. Without it a press in a long paragraph full of paths asked the
/// disk for seconds. [start] itself when no folder is there.
int _pathReach(String text, int start, bool Function(String name) there) {
  var name = start;
  while (true) {
    final reach = math.min(text.length, name + _longestName);
    // The slash after the longest name is one past it.
    final slash = text
        .substring(name, math.min(text.length, reach + 1))
        .indexOf('/');
    if (slash < 0) return name == start ? start : reach;
    final end = name + slash + 1;
    if (!there(text.substring(start, end))) {
      return name == start ? start : end - 1;
    }
    name = end;
  }
}

/// What may follow a path's name: its line, `:12` or `#L12`, or its place,
/// `#errors` or a page's `?tags=a,b`, whose comma is its own unless another
/// path follows it; then a colon, as `grep` writes one, or the end of the
/// word with the sentence's marks.
final _afterPath = RegExp(
  _icuWords(
    r'(?:(?::[0-9]+(?:-[0-9]+)?){1,2}'
    r'|#L[0-9]+(?:C[0-9]+)?(?:-L?[0-9]+(?:C[0-9]+)?)?(?=:)'
    r'|\?(?=\w)(?:[\w\-.~:/?#@!$&*+;=%]|,(?![^\s,]*\/))*[\w\-~/#@!$&*+=%]'
    r'|[#?][\w\-.~:/?#@!$&*+;=%]*[\w\-~/#@$&*+=%])?'
    r'(?=:|[;,.!?]*(?:[^\w\-.~:/?#@!$&*+;=%]|$))',
  ),
  unicode: true,
);

/// The longest path macOS takes, its `PATH_MAX`, and the longest name in
/// one, `NAME_MAX` of macOS and Linux.
const _longestPath = 1024;
const _longestName = 255;

/// What a Command-click at [index] of [line] opens, as text: the words of a
/// code span ([codeSpanAt]) or a path with spaces in it ([spacedPathAt])
/// that names something; else the link the pattern finds there, or the
/// longest of it cut at a space ([spaceCutsAt]), when it names something;
/// else a word with a slash that names something ([slashWordAt]); else the
/// link, for the no; else a file's name without its folders
/// ([bareNameWordAt]); nothing when there is no link at all. [folder] reads
/// a relative path.
String? lineLinkAt(
  ConsoleLinks links,
  String line,
  int index, {
  String? folder,
}) {
  final code = codeSpanAt(line, index);
  if (code != null && links.target(code, folder: folder) != null) return code;
  final spaced = spacedPathAt(links, line, index, folder: folder);
  if (spaced != null) return spaced;
  final found = implicitLinkAt(line, index);
  if (found != null) {
    for (final cut in spaceCutsAt(found.text, index - found.start)) {
      if (links.target(cut, folder: folder) != null) return cut;
    }
  }
  final word = slashWordAt(line, index);
  if (word != null && links.target(word, folder: folder) != null) return word;
  return found?.text ?? bareNameWordAt(links, line, index, folder: folder);
}

/// The words of the markdown code span that covers [index] of [line], its
/// backticks among it, as CommonMark reads one: a run of backticks closed by
/// the next run as long, the space at each end let go when there is one at
/// both. Nothing outside a span.
///
/// A path in backticks may hold spaces, as the pattern's may not before its
/// first dot: `deck/local/Нужны ли программисты, если есть ИИ.html` did not
/// open (the owner, 2026-11-24). The caller asks the disk.
String? codeSpanAt(String line, int index) {
  if (index < 0 || index >= line.length) return null;
  final runs = [
    for (final run in _backticks.allMatches(line)) (run.start, run.end),
  ];
  // A run with no run as long after it is backticks as written, and the
  // next run may open a span.
  for (var open = 0; open < runs.length; open++) {
    final (start, inner) = runs[open];
    final length = inner - start;
    for (var close = open + 1; close < runs.length; close++) {
      final (closeStart, end) = runs[close];
      if (end - closeStart != length) continue;
      if (index >= start && index < end) {
        var words = line.substring(inner, closeStart);
        if (words.length > 1 &&
            words.startsWith(' ') &&
            words.endsWith(' ') &&
            words.trim().isNotEmpty) {
          words = words.substring(1, words.length - 1);
        }
        return words.isEmpty ? null : words;
      }
      open = close;
      break;
    }
  }
  return null;
}

final _backticks = RegExp('`+');

/// [pathWordAt] when it is a file's name without its folders
/// ([ConsoleLinks.bareName]): one in [folder], or one to look for in its
/// project.
String? bareNameWordAt(
  ConsoleLinks links,
  String line,
  int index, {
  String? folder,
}) {
  final word = pathWordAt(line, index);
  return word != null && links.bareName(word, folder: folder) ? word : null;
}

/// The links a Command-click at [index] of `lines[row]` may name when the
/// program that wrote [lines] broke a long name over them itself, longest
/// first; [lines] are whole lines, each with the rows the terminal wrapped
/// onto it.
///
/// Codex wraps its text before the terminal does, at a space or after a
/// hyphen, and ends the line with a real line end: the terminal cannot tell
/// `.git/wip/2026-11-05-human-motion-` and `preview.html` under it from two
/// lines of their own, and neither half opened (the owner, 2026-11-05). Here
/// the lines up to [reach] above and below are joined — the spaces at each
/// break let go, the indent of a list item among them — and a link found in
/// the joined text is kept when it reaches past the line clicked. A blank
/// line ends a paragraph, and the search with it, and so does a line that
/// ends in `/`: codex does not break after one, and `docs/` over
/// `handoff.md` is a folder and a file of a listing, not one path.
///
/// What is kept may name nothing: the caller asks the disk.
List<String> hardWrappedLinksAt(
  List<String> lines,
  int row,
  int index, {
  int reach = 2,
}) {
  bool blank(String line) => line.trim().isEmpty;
  if (blank(lines[row])) return const [];
  var top = row;
  while (top > 0 && row - top < reach && !blank(lines[top - 1])) {
    top--;
  }
  var bottom = row;
  while (bottom + 1 < lines.length &&
      bottom - row < reach &&
      !blank(lines[bottom + 1])) {
    bottom++;
  }
  final found = <String>{};
  for (var from = row; from >= top; from--) {
    for (var to = row; to <= bottom; to++) {
      if (from == row && to == row) continue;
      final text = StringBuffer();
      var firstEnd = 0;
      var lastStart = 0;
      var afterFolder = false;
      int? at;
      for (var y = from; y <= to; y++) {
        var piece = lines[y];
        var cut = 0;
        if (y > from) {
          final kept = piece.trimLeft();
          cut = piece.length - kept.length;
          piece = kept;
        }
        if (y < to) {
          piece = piece.trimRight();
          afterFolder |= piece.endsWith('/');
        }
        if (y == row) {
          final local = index - cut;
          if (local >= 0 && local < piece.length) at = text.length + local;
        }
        lastStart = text.length;
        text.write(piece);
        if (y == from) firstEnd = text.length;
      }
      // A click on the spaces a break lets go of is on no link.
      if (at == null || afterFolder) continue;
      final link = implicitLinkAt(text.toString(), at);
      // The link starts in the first line joined and ends in the last, or
      // a line it does not reach was joined for nothing.
      if (link == null || link.start >= firstEnd || link.end <= lastStart) {
        continue;
      }
      found.add(link.text.replaceAll(_edgeSpaces, ''));
    }
  }
  return found.toList()..sort((a, b) => b.length.compareTo(a.length));
}

/// The web address a Command-click at [index] of `lineAt(0)` names when the
/// program that wrote it broke it over lines of its own, whole; null when
/// it is on one line. [lineAt] answers the line so many below, above with a
/// minus, padded to [width] columns; null at the end of the screen's text
/// and for a line the terminal wrapped: its program breaks none itself.
/// [onDisk] says whether a word names a file: such a word is itself.
///
/// Claude Code 2.1.358 breaks an address so in a block of code and in the
/// owner's message, with no OSC 8 link over it (task 487). No disk tells a
/// joined address from an address and the next line's word, so two things
/// must hold: the line runs to the edge, at most a column short of it, and
/// what is joined would not fit a line of its own — a program breaks no
/// word that would. An address that fills its line exactly passes both, and
/// its next line is then read for a word of a sentence ([_goesOn]).
///
/// Of an address inside another, as after `?url=`, the outer one is meant:
/// the search goes on above the first it finds.
String? brokenAddressAt(
  String? Function(int offset) lineAt,
  int index, {
  required int width,
  bool Function(String word)? onDisk,
}) {
  final here = lineAt(0);
  if (here == null || index >= here.length || here[index] == ' ') return null;
  String? found;
  var word = _wordAround(here, index);
  for (var first = 0; ; first--) {
    final line = lineAt(first)!;
    if (_webScheme.hasMatch(word.text)) {
      found =
          _joinedFrom(
            lineAt,
            first,
            word,
            index,
            width: width,
            onDisk: onDisk,
          ) ??
          found;
    }
    // The line above goes on in this one only from its first word.
    if (!_addressPart.hasMatch(word.text) ||
        line.substring(0, word.start).trim().isNotEmpty) {
      return found;
    }
    final above = lineAt(first - 1);
    final last = above == null ? null : _wordAtEdge(above);
    if (last == null) return found;
    word = last;
  }
}

/// The address that starts in [word] of `lineAt(first)`, joined with the
/// lines it goes on in down from there, when it goes on at all and the
/// character at [index] of `lineAt(0)` is in it.
String? _joinedFrom(
  String? Function(int offset) lineAt,
  int first,
  ({int start, String text}) word,
  int index, {
  required int width,
  required bool Function(String word)? onDisk,
}) {
  final scheme = _webScheme.firstMatch(word.text)!.start;
  final text = StringBuffer(word.text.substring(scheme));
  var at = first == 0 ? index - word.start - scheme : null;
  if (at != null && at < 0) return null;
  var line = lineAt(first)!;
  var joined = false;
  for (var y = first + 1; ; y++) {
    if (_wordAtEdge(line)?.start != word.start) break;
    final next = lineAt(y);
    if (next == null || next.trim().isEmpty) break;
    final indent = next.length - next.trimLeft().length;
    word = _wordAround(next, indent);
    final more = next.substring(indent + word.text.length).trim().isNotEmpty;
    if (text.length + word.text.length < width - indent ||
        !_goesOn('$text', word.text, more: more, joined: joined) ||
        (onDisk?.call(word.text) ?? false)) {
      break;
    }
    if (y == 0) {
      at = index < indent + word.text.length
          ? text.length + index - indent
          : null;
    }
    text.write(word.text);
    joined = true;
    line = next;
  }
  if (!joined || at == null) return null;
  final link = implicitLinkAt(text.toString(), at);
  return link != null && link.start == 0 ? link.text : null;
}

/// Whether [word], the first of its line, goes on the [address] that ran to
/// the edge above it. [more] is whether words follow it, and [joined]
/// whether the address has gone on over a line already.
///
/// A guess: `ort` alone under `…/rep` may be the end of the address or a
/// word of its own, and is taken for the end. With words after it, it is a
/// sentence's, unless the address was seen broken before.
bool _goesOn(
  String address,
  String word, {
  required bool more,
  required bool joined,
}) {
  if (!_addressPart.hasMatch(word) || _promptWord.hasMatch(word)) return false;
  if (!_plainWord.hasMatch(word)) return true;
  // A sentence starts so, and an address in Latin goes on in Latin.
  if (_capital.hasMatch(word) ||
      (_beyondAscii.hasMatch(word) && !_beyondAscii.hasMatch(address))) {
    return false;
  }
  return joined || !more;
}

({int start, String text}) _wordAround(String line, int index) {
  final start = line.lastIndexOf(' ', index) + 1;
  final end = line.indexOf(' ', index);
  return (start: start, text: line.substring(start, end < 0 ? null : end));
}

/// The last word of [line], padded to the console's width, when it ends at
/// its edge or a column short of it, as in a message of Claude Code's.
({int start, String text})? _wordAtEdge(String line) {
  final end = line.trimRight().length;
  if (end == 0 || line.length - end > 1) return null;
  return _wordAround(line, end - 1);
}

final _webScheme = RegExp('https?://');

/// A word that may go on an address: of letters, digits and ASCII's signs,
/// and no address itself, a `file:` one neither.
final _addressPart = RegExp(
  r'^(?!.{0,2}[A-Za-z][A-Za-z0-9+.\-]*:/)[!-~\p{L}\p{M}\p{N}]+$',
  unicode: true,
);

/// The start of a shell's line, as `%` alone or `user@Mac`.
final _promptWord = RegExp(r'^(?:[^\p{L}\p{N}]+|[^/@]+@.*)$', unicode: true);

/// A word of a sentence, `page-2` too.
final _plainWord = RegExp(
  r'^\p{P}*[\p{L}\p{M}]+(?:-[\p{L}\p{M}\p{N}]+)*[.,:;!?)]*$',
  unicode: true,
);

final _capital = RegExp(r'^\p{P}*\p{Lu}', unicode: true);
final _beyondAscii = RegExp(r'[^\x00-\x7F]');

/// SwiftTerm's pattern, its parts copied as they are, with ICU's `\w` spelled
/// out for Dart, whose `\w` is ASCII only: a path in Cyrillic is as much a
/// path as one in Latin.
///
/// One part is this app's own: a word in brackets with more of the path
/// after it, as in `2026-10-17[2]-report.md`, is the path's. SwiftTerm's
/// pattern stopped at the bracket, and a record of this project did not open
/// (the owner, 2026-10-17); brackets at a path's edges stay the text's.
final RegExp _implicitLink = () {
  const urlSchemes =
      r'https?://|mailto:|ftp://|file:|ssh:|git://|ssh://|tel:|magnet:|ipfs://|ipns://|gemini://|gopher://|news:';
  const ipv6UrlPattern = r'(?:\[[:0-9a-fA-F]+\](?::[0-9]+)?)';
  const schemeUrlChars = r'[\w\-.~:/?#@!$&*+,;=%]';
  const pathChars =
      r'(?:[\w\-.~:\/?#@!$&*+;=%]|\[\w*\](?=[\w\-.~:\/?#@!$&*+;=%]))';
  const noTrailingPunctuation = r'(?<![,.])';
  const noTrailingColon = r'(?<!:)';
  const trailingSpacesAtEol = r'(?: +(?= *$))?';
  const dottedPathLookahead = '(?=$pathChars*\\.)';
  const nonDottedPathLookahead = '(?!$pathChars*\\.)';
  const dottedPathSpaceSegments =
      r'(?:(?<!:) (?!\w+:\/\/)[\w\-.~:\/?#@!$&*+;=%]*[\/.])*';
  const anyPathSpaceSegments =
      r'(?:(?<!:) (?!\w+:\/\/)[\w\-.~:\/?#@!$&*+;=%]+)*';
  const bracketedWordSuffix = r'(?:[\(\[]\w*[\)\]])';
  const schemeUrlToken =
      '(?:$ipv6UrlPattern|$schemeUrlChars(?:$bracketedWordSuffix)?)';
  const schemeUrlBranch =
      '(?:$urlSchemes)$schemeUrlToken+$noTrailingPunctuation';
  const rootedOrRelativePathPrefix =
      r'(?:\.\.\/|\.\/|(?<!\w)~\/|(?:[\w][\w\-.]*\/)*(?<!\w)\$[A-Za-z_]\w*\/|\.[\w][\w\-.]*\/|(?<![\w~\/])\/(?!\/))';
  const rootedOrRelativePathBranch =
      '$rootedOrRelativePathPrefix(?:'
      '$dottedPathLookahead$pathChars+$dottedPathSpaceSegments'
      '$noTrailingColon$trailingSpacesAtEol'
      '|'
      '$nonDottedPathLookahead$pathChars+$anyPathSpaceSegments'
      '$noTrailingColon$trailingSpacesAtEol'
      ')';
  const bareRelativePathPrefix = r'(?<!\w)[\w][\w\-.]*\/';
  const bareRelativePathBranch =
      '$dottedPathLookahead$bareRelativePathPrefix$pathChars+'
      '$dottedPathSpaceSegments$noTrailingColon$trailingSpacesAtEol';
  return RegExp(
    _icuWords(
      '$schemeUrlBranch|$rootedOrRelativePathBranch|$bareRelativePathBranch',
    ),
    unicode: true,
  );
}();

/// [pattern] with each `\w` made ICU's word character: letters, marks,
/// decimal digits, connectors and the two joiners — inside a class as its
/// members, outside as a class of its own.
String _icuWords(String pattern) {
  const word = r'\p{Alphabetic}\p{M}\p{Nd}\p{Pc}\u200C\u200D';
  final out = StringBuffer();
  var inClass = false;
  for (var i = 0; i < pattern.length; i++) {
    final char = pattern[i];
    if (char == r'\' && i + 1 < pattern.length) {
      final next = pattern[++i];
      out.write(next == 'w' ? (inClass ? word : '[$word]') : '$char$next');
      continue;
    }
    if (char == '[') inClass = true;
    if (char == ']') inClass = false;
    out.write(char);
  }
  return out.toString();
}

/// Who opens what a link names.
abstract interface class LinkOpener {
  Future<bool> open(Uri target);

  /// The file at [path], absolute, selected in a window of the Finder over
  /// its folder; false when the system did not show it.
  Future<bool> select(String path);
}

/// The system's own opener, `/usr/bin/open`: a file with the program the
/// Finder would choose, an address with the browser; a file selected in
/// the Finder by [finder], the host's, when it is given.
final class SystemLinkOpener implements LinkOpener {
  const SystemLinkOpener({this.finder});

  /// Selects the file at an absolute path in the Finder and brings the
  /// Finder to the front, as the host's `selectInFinder` does it:
  /// whether it did; null when the host does not know how, and `open -R`
  /// does it then. `open -R`, run by the window, answered 0 and left the
  /// Finder behind it: the owner, 2026-12-13, «меню есть, жму «Показать
  /// в Finder» — ничего».
  final Future<bool?> Function(String path)? finder;

  @override
  Future<bool> open(Uri target) async {
    // A file goes by its path, which `open` takes as it is; an address goes
    // whole. Neither starts with `-`, so neither is read as an option.
    final name = target.isScheme('file') ? target.toFilePath() : '$target';
    try {
      final (program, arguments) = HostCommands.current.open(name);
      final result = await Process.run(program, arguments);
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  /// [finder], or `open -R` without it. The path is absolute, so it is not
  /// read as an option.
  @override
  Future<bool> select(String path) async {
    if (await finder?.call(path) case final selected?) return selected;
    try {
      final (program, arguments) = HostCommands.current.reveal(path);
      final result = await Process.run(program, arguments);
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }
}

/// Where a text file of a Cmd-click opens: the window's code editor. See
/// `docs/records/2026-10-24-open-in-editor-design.md`.
abstract interface class ConsoleFileEditor {
  /// Whether [path] goes to a code editor: the Mac has one, and the file is
  /// text.
  Future<bool> takes(String path);

  /// Opens [path] in the code editor, at [line] and [column] when given.
  Future<void> edit(String path, {int? line, int? column});

  /// For a text file outside the conversation's folder: true to open it in
  /// the code editor, false with the system, nothing to leave it.
  Future<bool?> askOutside(String path);
}

/// Opens what a Cmd-click names, beeps when there is nothing, and tells the
/// journal only the kind — never the text.
///
/// A page — `.html`, `.htm`, `.xhtml` — goes to a tab of the window on
/// macOS ([consoleLinkIsTabPage]): the owner on 2026-12-16, task 394, «html
/// во вкладке через WKWebView». Elsewhere, and when no tab takes it, it goes
/// to the browser ([consoleLinkIsPage]), and to the system when the browser
/// did not take it: a preview opened in the code editor, and the owner on
/// 2026-11-05 said «да, html и svg браузером». An SVG is the system's, as a
/// picture is:
/// «надо убрать для svg поиск браузера и открывать системой», the same day,
/// once the code editor that had claimed it was gone.
///
/// A folder goes to the system, which shows it in the Finder, and a package
/// such as an `.app` is opened as the Finder opens it: the owner on
/// 2026-11-09, «при нажатии в консоли на папку хочу Cmd-click, чтобы папка
/// открывалась в Finder». Neither the code editor nor the browser is asked.
///
/// A markdown file, a plain text file or a picture ([consoleLinkInTab])
/// goes to a tab of the window when [tab] takes it: the owner on
/// 2026-11-10, «я хочу, чтобы saqlume сам мог открывать md без сторонних
/// инструментов. только чтение», on 2026-11-18 of pictures, «Делай:
/// Cmd-клик открывает картинку во вкладке, без новых пакетов», on
/// 2026-11-21 of `.txt` and `.log`, and on 2026-11-22 of code files,
/// «1 по умолчанию у нас».
///
/// A text file goes to the code editor while there is [editor]: at the line
/// the link names, straight away inside the conversation's folder, and
/// outside it as the owner answers. The owner's word of 2026-10-24: «файлы
/// внутри папки сессии - в редакторе, внешние текстовые - спрашивать, через
/// что открывать. нетекстовые - системой».
/// A file or folder a link names, at its absolute [path]; [tab] when a
/// tab of the window can show it; [place] the line, and the column, the
/// link names after it ([consoleLinkLine]).
typedef ConsoleFile = ({
  String path,
  bool folder,
  bool tab,
  ({int line, int? column})? place,
});

/// A packet of the owner's comments on what a session changed (task 453):
/// its number, and the name the helper keeps those changes under.
typedef SessionPacket = ({String record, int number});

final class ConsoleLinks {
  ConsoleLinks({
    required this._opener,
    required this._home,
    required this._hostNames,
    required this._note,
    this._exists = pathExists,
    this._read = readTextOrNull,
    this._isFolder = pathIsFolder,
    this._beep = systemBeep,
    this._browse = _noBrowser,
    this._find = findInProject,
  });

  final LinkOpener _opener;
  final String _home;
  final Set<String> _hostNames;
  final void Function(String line) _note;
  final bool Function(String path) _exists;

  /// A small text file's words, a worktree's `.git`; null when it is not
  /// one.
  final String? Function(String path) _read;
  final bool Function(String path) _isFolder;
  final void Function() _beep;

  /// Opens a page, by its absolute path, in the browser, at the place `at`,
  /// `?…#…`, a link names in it; false when it did not.
  final Future<bool> Function(String path, {String? at}) _browse;

  /// The files of a project, by its folder, whose path ends in a tail.
  final Future<List<String>> Function(String root, String tail) _find;

  /// The window's code editor, set while the window is up: the links are
  /// made before it, and its dialogs need it.
  ConsoleFileEditor? editor;

  /// The window's tabs for a markdown file or a picture, set while the
  /// window is up: true when a tab took the file at the absolute path it is
  /// given, shown at [line] when the link names one, or at [at], the place
  /// a link names after the file's name, `?…#…` ([consoleLinkPlace]): an
  /// html page's parameters and section, a Markdown file's heading (task
  /// 406). Never both. [from] is the tab of the tracker's item whose page
  /// has the link ([askedFrom]), none for a link anywhere else.
  bool Function(String path, {int? line, String? at, String? from})? tab;

  /// These links as the page of a tracker's item has them, its tab being
  /// [item]: a file they open in a tab is opened from it (task 647), and a
  /// remark made there goes to its comment. All else is as here, as it is
  /// at the time.
  ConsoleLinks askedFrom(String item) => _LinksOfItem(this, item);

  /// The window's place for the tracker item [number] of [project], set while
  /// the window is up: its tab shown there at once (task 125): beside the
  /// console holding it, or on the page of its project (task 623). Its
  /// link `#N` in a feed or the Conversation goes so, «человек уже читает,
  /// и ему нужна сама задача» (task 238, requirements 10 and 11).
  void Function(String project, TrackerRef item)? trackerItem;

  /// Opens the tab of what task [number] of [project] changed beside what
  /// the centre shows (task 452), on the part [at] names or on the owner's
  /// comment [comment] ([LineComment.id], task 382). Set while the window is
  /// up.
  void Function(String project, int number, {ChangesNear? at, String? comment})?
  taskChanges;

  /// Opens the tab of what the session [key] (`AgentSession.changesKey`)
  /// changed beside what the centre shows (task 453), on the stretch the
  /// boundary [from] begins, if one is said, or on the first of the owner's
  /// comments of [packet]. Set while the window is up.
  void Function(String key, {int? from, SessionPacket? packet})? sessionChanges;

  /// After which of the owner's messages the session [key] changed
  /// something, and the boundary [sessionChanges] opens each by
  /// (`TaskChanges.afterMessages`); throws when the helper could not say.
  /// Set while the window is up.
  Future<Map<int, int>> Function(String key)? sessionChangedAfter;

  /// The session whose console the centre shows, by its
  /// `AgentSession.changesKey`; none on any other page, and for a session
  /// that has no changes of its own. Set while the window is up.
  String? Function()? centreSession;

  /// [trackerItem] of a task, an epic or a release by its [number]; none
  /// while the window is down.
  void Function(String project, int number)? get trackerNumber =>
      switch (trackerItem) {
        final open? => (project, number) => open(
          project,
          TrackerNumber(number),
        ),
        null => null,
      };

  /// A press on the tracker item [number] of [project]: its row in a block
  /// of the panel, its banner. Set while the window is up. Held by a session
  /// whose console is in the window, it shows that session's Conversation
  /// first, and the item's tab once the Conversation is shown; otherwise it
  /// goes as [trackerItem] does (task 238, requirements 1–4). [by] is how
  /// it was pressed, for the journal of the owner's actions: nothing for
  /// a row.
  void Function(String project, TrackerRef item, {ActBy? by})? pressItem;

  /// [pressItem] on a task, an epic or a release by its [number].
  void pressNumber(String project, int number, {ActBy? by}) =>
      pressItem?.call(project, TrackerNumber(number), by: by);

  /// The item's tab shown as by [trackerItem], but by the window itself: it
  /// follows an item a session took, and no press of the owner's is written
  /// down. Set while the window is up.
  void Function(String project, TrackerRef item)? followItem;

  /// The window's tabs for a file pressed in the Explorer, set while the
  /// window is up: true when a tab took the file at [path], fleeting in the
  /// place of a fleeting tab shown, or, with [keep], a tab like any; with
  /// [changes], shown as its changes ([openFromTree]).
  bool Function(String path, {required bool keep, bool changes})? preview;

  /// The file a tab shows over the console in the centre, none for the
  /// console itself; set while the window is up.
  String? Function()? shownFile;

  /// The files open in tabs beside the console in the centre, in the tabs'
  /// order, the one shown and those still fleeting; none while the centre
  /// shows no row's console. Set while the window is up: the Open Files
  /// block reads them.
  CentreFiles? Function()? openFiles;

  /// The changes the centre shows, for their list in the right panel (task
  /// 483): the very books the centre reads them from. Asked anew at each
  /// build, as a session's comments get another book once its changes are
  /// begun anew. None while the centre shows no changes; set while the
  /// window is up.
  ChangesShown? Function()? changesShown;

  /// A press on the open file [path] beside the console in the centre, as
  /// on its tab: shown, or, shown already, fleeting no more. Set while the
  /// window is up.
  void Function(String path)? showOpenFile;

  /// The open file [path] beside the console in the centre closed, as by
  /// its tab's close. Set while the window is up.
  void Function(String path)? closeOpenFile;

  /// Told when a tab beside the console stops being fleeting while no tab
  /// opens, closes or is shown: [openFiles] says more then than the
  /// window's layout does.
  Listenable get openFilesChanged => _openFilesChanged;
  final _openFilesChanged = _Told();

  /// Tells [openFilesChanged].
  void tellOpenFiles() => _openFilesChanged.tell();

  /// What [text] opens, read from [folder] when it is a relative path, as
  /// [open] finds it; nothing when it names nothing. It opens nothing.
  Uri? target(String text, {String? folder}) => consoleLinkTarget(
    text,
    folder: folder,
    home: _home,
    hostNames: _hostNames,
    exists: _exists,
    read: _read,
  );

  /// Whether a file or a folder is at a path as written, or with its `%XX`
  /// turned back, no place or line cut off it, read from [folder] and, in a
  /// linked worktree, from the same folder of its main checkout, as
  /// [target] reads it.
  bool Function(String name) _asWritten(String? folder) {
    final from = folder == null ? null : _fromHome(folder, _home);
    final folders = [
      from,
      if (from != null) ?mainFolderOf(from, exists: _exists, read: _read),
    ];
    bool at(String name) => folders.any((folder) {
      final whole = _whole(name, folder: folder, home: _home);
      return whole != null && _exists(whole);
    });
    return (name) {
      if (at(name)) return true;
      if (!name.contains('%')) return false;
      final decoded = _decoded(name);
      return decoded != null && at(decoded);
    };
  }

  /// The file or folder [text] names inside [folder], read from it as
  /// [target] reads it; nothing when it names nothing there, or names
  /// something out of [folder], as `../neighbor.md` or a whole path does.
  /// By the letters, as [target] makes a path whole: a link on the way is
  /// the opener's to follow. Where a session's task's file is looked for
  /// (task 86): a task's folder is no session's, and what lies beside it is
  /// not the task's.
  Uri? targetIn(String text, {required String folder}) {
    final target = this.target(text, folder: folder);
    if (target == null || !target.isScheme('file')) return null;
    final root = _standardized(_fromHome(folder, _home));
    final path = _standardized(target.toFilePath());
    return path.startsWith(root == '/' ? root : '$root/') ? target : null;
  }

  /// The file or folder [text] names, read from [folder] when it is a
  /// relative path, for the menu of the right button: the owner on
  /// 2026-11-11, «можем сделать правой кнопкой на файлах открывать меню:
  /// открыть во вкладке, открыть в редакторе, показать в Finder?». Nothing
  /// for an address or a path that is not there.
  ConsoleFile? fileAt(String text, {String? folder}) {
    final target = this.target(text, folder: folder);
    if (target == null || !target.isScheme('file')) return null;
    var path = target.toFilePath();
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    final isFolder = _isFolder(path);
    return (
      path: path,
      folder: isFolder,
      tab: !isFolder && consoleLinkInTab(path),
      place: isFolder ? null : consoleLinkLine(text, path),
    );
  }

  /// The path of the file or folder at [path] from its project's folder:
  /// the root of the git checkout it lies in, or, in a linked worktree, of
  /// the main checkout, when the worktree lies inside it. What «Copy
  /// Relative Path» copies; null outside a checkout, and for the root
  /// itself. The owner on 2026-11-22: «добавь ещё копирование
  /// относительного пути», and «относительно папки проекта, а не
  /// относительно worktree».
  String? relativePath(String path) {
    final checkout = checkoutOf(path, exists: _exists);
    if (checkout == null) return null;
    final main = mainFolderOf(checkout, exists: _exists, read: _read);
    final root = main != null && path.startsWith('$main/') ? main : checkout;
    if (root == path) return null;
    return path.substring(root == '/' ? 1 : root.length + 1);
  }

  /// The home folder the links read `~` as.
  String get home => _home;

  /// One line of the console's journal: kinds and counts, never what a
  /// conversation says (`ConsoleJournal` of the host).
  void journal(String line) => _note(line);

  /// The no of a press that has nothing to open after all: [line] in the
  /// journal, as [journal] writes it, and the beep a path that names
  /// nothing gives ([open]).
  void refuse(String line) {
    _note(line);
    _beep();
  }

  /// Whether [text], read from [folder], is a file's name, or the end of
  /// its path, without the folders before it, which names nothing there:
  /// what [search] looks for in the project [folder] is in. The owner on
  /// 2026-11-11, «в файлах документации файлы часто записаны без пути. мы
  /// может искать такие файлы в проекте и предлагать открыть их?».
  bool searchable(String text, {String? folder}) =>
      _searchOf(text, folder: folder) != null;

  /// Whether [text] is a file's name, or the end of its path, without the
  /// folders before it, that names a file in [folder] or is [searchable]:
  /// a word the pattern takes for no link that a Command-click opens all
  /// the same. The owner on 2026-11-12: `notes.md`, as a conversation wrote
  /// it, did not open, though it lay in the conversation's folder.
  bool bareName(String text, {String? folder}) {
    if (folder == null) return false;
    final link = text.replaceAll(_edgeSpaces, '');
    if (_scheme.hasMatch(link) || !_bareName.hasMatch(_names(link).last)) {
      return false;
    }
    return target(link, folder: folder) != null ||
        searchable(link, folder: folder);
  }

  /// What [search] looks for in [text]: the name, and the folders before it
  /// written with it, without the line after it; null as [searchable] says.
  String? searchedName(String text, {String? folder}) =>
      _searchOf(text, folder: folder)?.tail;

  /// The files of the project [folder] is in that [text] names without
  /// their folders ([searchable]); null when it is not such a name. Looked
  /// for only when it is pressed: «искать только при нажатии».
  ///
  /// In a linked worktree with none of them, they are looked for in its
  /// main checkout, as [target] reads a path there: what git leaves out of
  /// a worktree lies there alone. The owner on 2026-11-16: a session in a
  /// worktree named `Авер_usfm.zip`, built into an ignored folder of the
  /// main checkout, and it did not open; «да, пусть ищет и в основной
  /// копии».
  Future<ConsoleFound?> search(String text, {String? folder}) async {
    final of = _searchOf(text, folder: folder);
    if (of == null) return null;
    var root = of.root;
    var paths = await _find(root, of.tail);
    final main = paths.isEmpty
        ? mainFolderOf(root, exists: _exists, read: _read)
        : null;
    if (main != null) {
      root = main;
      paths = await _find(root, of.tail);
    }
    return ConsoleFound(
      root: root,
      rest: of.rest,
      files: [
        for (final path in paths)
          (
            path: path,
            folder: false,
            tab: consoleLinkInTab(path),
            place: consoleLinkLine(text, path),
          ),
      ],
    );
  }

  ({String root, String tail, String rest})? _searchOf(
    String text, {
    String? folder,
  }) {
    if (folder == null) return null;
    final link = text.replaceAll(_edgeSpaces, '');
    if (_scheme.hasMatch(link) || target(link, folder: folder) != null) {
      return null;
    }
    final tail = _names(link).last;
    if (!_bareName.hasMatch(tail)) return null;
    final from = _fromHome(folder, _home);
    final root = checkoutOf(from, exists: _exists) ?? _plainProject(from);
    if (root == null) return null;
    return (root: root, tail: tail, rest: link.substring(tail.length));
  }

  /// The project of [folder] outside git: the folder itself, unless it is
  /// the root, the home folder or one above it, which hold far more than a
  /// project. The owner on 2026-11-18: a session in a folder with no
  /// checkout named `post1-ru.png`, which lay in `channel/`, and the right
  /// button showed no menu at all.
  String? _plainProject(String folder) {
    final whole = folder.length > 1 && folder.endsWith('/')
        ? folder.substring(0, folder.length - 1)
        : folder;
    if (whole == '/' || whole == _home || _home.startsWith('$whole/')) {
      return null;
    }
    return whole;
  }

  /// An address a page in a tab went to away from itself — by a link, a
  /// form, a script — opened as a Command-click opens it (task 394, the
  /// owner's requirements of 2026-12-16): a file in a tab of the window when
  /// one shows it, a folder in the Finder, a page no tab takes in the
  /// browser, any other file in the code editor or by the system, the beep
  /// for a file that is gone; a site, mail, any other address by the system,
  /// a site in the browser.
  Future<void> openFromPage(Uri address) async {
    if (!address.isScheme('file')) {
      _note('page link: address');
      await _openOrSay(address, 'address');
      return;
    }
    _note('page link: file');
    // A file's place in it, `#…` or `?…`, says nothing of which file it is:
    // its tab is shown there (task 406).
    var path = address.replace(query: '', fragment: '').toFilePath();
    final place = addressPlace(address);
    if (_isFolder(path)) {
      await _openOrSay(Uri.directory(path), 'folder');
      return;
    }
    // A line of a file, `notes.md:12` or `notes.md#L12`, as a Command-click
    // reads it (task 406, offer 4, the owner: fix it here); a page's own
    // `#L12` is its section.
    final line = _pageLinkLine(path, place);
    if (line != null) path = line.path;
    // As a Command-click on a path that is nowhere: no tab of nothing.
    if (!_exists(path)) {
      _beep();
      return;
    }
    final at = line == null ? place : null;
    if (consoleLinkInTab(path) &&
        (tab?.call(path, line: line?.line, at: at) ?? false)) {
      return;
    }
    if (consoleLinkIsPage(path) && await _browse(path, at: at)) return;
    await editFile(path, line: line?.line, column: line?.column);
  }

  /// The line a page's link names in the file at [path] with [place] after
  /// it: `:12` or `:12:5` at the end of a name that is nowhere, whose file
  /// without them is; `#L12` after a file not a page. Null when none.
  ({String path, int line, int? column})? _pageLinkLine(
    String path,
    String? place,
  ) {
    if (!_exists(path)) {
      final bare = path.replaceFirst(_lineTail, '');
      if (bare == path || !_exists(bare)) return null;
      final line = consoleLinkLine(path, bare);
      return line == null
          ? null
          : (path: bare, line: line.line, column: line.column);
    }
    // `#L12` after the parameters too, `?view=1#L12`, as a Command-click
    // reads it.
    final section = place?.indexOf('#') ?? -1;
    if (section < 0 ||
        !place!.startsWith('#L', section) ||
        consoleLinkIsPage(path)) {
      return null;
    }
    final line = consoleLinkLine('$path$place', path);
    return line == null
        ? null
        : (path: path, line: line.line, column: line.column);
  }

  /// «Open in Tab» of the right button's menu: the file at [path] in a tab
  /// of the window; the beep when no tab takes it.
  void openInTab(String path, {int? line}) {
    if (tab?.call(path, line: line) ?? false) return;
    _beep();
  }

  /// A file pressed in the Explorer, opened as a Command-click opens it:
  /// in a tab of the window when one shows it ([preview]), a page in the
  /// browser, anything else in the code editor or by the system. The file
  /// is the project's, and the editor takes it without asking.
  ///
  /// With [changes], a press in the Changes block: a text file's tab shows
  /// its changes against its last commit, a picture's itself.
  Future<void> openFromTree(
    String path, {
    required bool keep,
    bool changes = false,
  }) async {
    if (consoleLinkInTab(path) &&
        (preview?.call(
              path,
              keep: keep,
              changes: changes && !consoleLinkIsImage(path),
            ) ??
            false)) {
      return;
    }
    if (consoleLinkIsPage(path) && _exists(path) && await _browse(path)) {
      return;
    }
    await editFile(path);
  }

  /// Opens [text], read from [folder] when it is a relative path, and says
  /// what kind of link it was.
  Future<ConsoleLinkKind> open(String text, {String? folder}) async {
    final target = this.target(text, folder: folder);
    final kind = switch (target) {
      null => ConsoleLinkKind.noFile,
      Uri file when file.isScheme('file') => ConsoleLinkKind.file,
      _ => ConsoleLinkKind.address,
    };
    _note('console link: ${_journalWord(kind)}');
    final folderLink =
        kind == ConsoleLinkKind.file && _isFolder(target!.toFilePath());
    act(
      Act(
        OwnerAction.linkOpen,
        what: kind,
        // A folder's name says nothing of a kind: «client.md» is a name.
        file: kind == ConsoleLinkKind.file && !folderLink
            ? target?.toFilePath()
            : null,
      ),
    );
    if (target == null) {
      _beep();
    } else if (folderLink) {
      await _opener.open(target);
    } else if (kind == ConsoleLinkKind.file &&
        consoleLinkInTab(target.toFilePath()) &&
        _tabAt(text, target.toFilePath())) {
      // A tab of the window shows it, at the line the link names: the
      // owner's question of 2026-11-17 (TODO.md), «мы умеем открывать ссылки
      // с номерами строк file.md:12 на нужной строке?»; or at the place it
      // names, an html page's section and parameters (task 406).
    } else if (kind == ConsoleLinkKind.file &&
        consoleLinkIsPage(target.toFilePath())) {
      // At the place the link names, `#L12` a section too, as a tab takes
      // it: on Linux without Qt WebEngine no tab does (task 440).
      final path = target.toFilePath();
      if (!await _browse(path, at: consoleLinkPlace(text, path))) {
        await _opener.open(target);
      }
    } else if (kind != ConsoleLinkKind.file ||
        !await _edited(text, target, folder)) {
      await _opener.open(target);
    }
    return kind;
  }

  /// [tab] with the line or the place [text] names after [path]. An html
  /// page's `?time=10:30` and `#L12` are its parameters and its section,
  /// not lines (task 406, the review of its design, finding 5): with a
  /// place it takes no line; without one, `page.html:12`, its source's
  /// line as before. Any other file's line first, a place else.
  bool _tabAt(String text, String path) {
    final tab = this.tab;
    if (tab == null) return false;
    final at = consoleLinkPlace(text, path);
    if (consoleLinkIsTabPage(path) && at != null) return tab(path, at: at);
    final line = consoleLinkLine(text, path)?.line;
    return line != null ? tab(path, line: line) : tab(path, at: at);
  }

  /// Whether the code editor took [file], or the owner left it: false when
  /// it is for the system to open.
  Future<bool> _edited(String text, Uri file, String? folder) async {
    final editor = this.editor;
    final path = file.toFilePath();
    if (editor == null || !await editor.takes(path)) return false;
    // The conversation's folder from the root, as `~` or `/` begins it.
    final root = folder == null
        ? null
        : _whole(folder, folder: null, home: _home);
    final inside = root != null && path.startsWith('$root/');
    // Outside it the owner says: the system's, or nothing when he put the
    // question aside.
    if (!inside) {
      switch (await editor.askOutside(path)) {
        case null:
          return true;
        case false:
          return false;
        case true:
      }
    }
    final place = consoleLinkLine(text, path);
    await editor.edit(path, line: place?.line, column: place?.column);
    return true;
  }

  /// Option-Command-R in a terminal: [folder], its shell's, in the Finder,
  /// and the beep when it is gone or not known, or the system did not open
  /// it.
  Future<void> reveal(String? folder) async {
    if (folder == null || !_exists(folder)) {
      _beep();
      return;
    }
    await _openOrSay(Uri.directory(folder), 'folder');
  }

  /// «Open in editor» of a file's tab: the file at [path] in the program the
  /// Finder would choose, never the window's code editor; the beep when it
  /// is gone, or the system did not open it.
  Future<void> openFile(String path) async {
    if (!_exists(path)) {
      _beep();
      return;
    }
    await _openOrSay(Uri.file(path), 'file');
  }

  /// A look at a file of the window's own, the workflow's: the file at
  /// [path] in a tab over the centre when the window takes it, true then;
  /// else in the program the Finder would choose, never the code editor;
  /// the beep when it is gone. Task 77, «почему открываем файлы настроек во
  /// внешнем редакторе, если можем открывать для просмотра у себя?» (the
  /// owner, 2026-12-03).
  Future<bool> viewFile(String path) async {
    if (!_exists(path)) {
      _beep();
      return false;
    }
    if (consoleLinkInTab(path) && (tab?.call(path) ?? false)) return true;
    await _openOrSay(Uri.file(path), 'file');
    return false;
  }

  /// «Open in editor» of a file tab: the file at [path] in the window's
  /// code editor when it takes the file, at [line] and [column] when they
  /// are known, else in the program the Finder would choose; the beep when
  /// it is gone, or the system did not open it.
  Future<void> editFile(String path, {int? line, int? column}) async {
    if (!_exists(path)) {
      _beep();
      return;
    }
    final editor = this.editor;
    if (editor != null && await editor.takes(path)) {
      await editor.edit(path, line: line, column: column);
      return;
    }
    await _openOrSay(Uri.file(path), 'file');
  }

  /// «Open in Browser» of an html file's tab: the page at [path] in the
  /// browser, to show slides full screen (task 394, requirement 6), and by
  /// the system when no browser took it; the beep when it is gone, or
  /// neither opened it. [at] is the place in it, `?…#…`, when known.
  Future<void> browseFile(String path, {String? at}) async {
    if (!_exists(path)) {
      _beep();
      return;
    }
    if (await _browse(path, at: at)) return;
    await _openOrSay(Uri.file(path), 'file');
  }

  /// «Show in Finder» of a file: the file at [path] selected in its
  /// folder; the beep when it is gone, or the system did not show it, and
  /// the journal then says so without the path.
  Future<void> revealFile(String path) async {
    if (!_exists(path)) {
      _beep();
      return;
    }
    if (await _opener.select(path)) return;
    _note('console link: the system did not show the file');
    _beep();
  }

  /// Opens [target], and when `open` says no — no program takes the file, or
  /// `open` itself is gone — gives the same no as for a path that is not
  /// there, and tells the journal the [kind], never the path.
  Future<void> _openOrSay(Uri target, String kind) async {
    if (await _opener.open(target)) return;
    _note('console link: the system did not open the $kind');
    _beep();
  }
}

/// The links of [_of] on the page of the tracker's item whose tab is [_item]:
/// see [ConsoleLinks.askedFrom]. What the window sets on [_of] is read there
/// each time.
final class _LinksOfItem extends ConsoleLinks {
  _LinksOfItem(this._of, this._item)
    : super(
        opener: _of._opener,
        home: _of._home,
        hostNames: _of._hostNames,
        note: _of._note,
        exists: _of._exists,
        read: _of._read,
        isFolder: _of._isFolder,
        beep: _of._beep,
        browse: _of._browse,
        find: _of._find,
      );

  final ConsoleLinks _of;
  final String _item;

  @override
  bool Function(String path, {int? line, String? at, String? from})? get tab =>
      switch (_of.tab) {
        final open? => (path, {line, at, from}) => open(
          path,
          line: line,
          at: at,
          from: from ?? _item,
        ),
        null => null,
      };

  @override
  ConsoleFileEditor? get editor => _of.editor;

  @override
  void Function(String project, TrackerRef item)? get trackerItem =>
      _of.trackerItem;

  @override
  void Function(String project, int number, {ChangesNear? at, String? comment})?
  get taskChanges => _of.taskChanges;

  @override
  void Function(String key, {int? from, SessionPacket? packet})?
  get sessionChanges => _of.sessionChanges;

  @override
  Future<Map<int, int>> Function(String key)? get sessionChangedAfter =>
      _of.sessionChangedAfter;

  @override
  String? Function()? get centreSession => _of.centreSession;

  @override
  void Function(String project, TrackerRef item, {ActBy? by})? get pressItem =>
      _of.pressItem;

  @override
  void Function(String project, TrackerRef item)? get followItem =>
      _of.followItem;

  @override
  bool Function(String path, {required bool keep, bool changes})? get preview =>
      _of.preview;

  @override
  String? Function()? get shownFile => _of.shownFile;

  @override
  CentreFiles? Function()? get openFiles => _of.openFiles;

  @override
  ChangesShown? Function()? get changesShown => _of.changesShown;

  @override
  void Function(String path)? get showOpenFile => _of.showOpenFile;

  @override
  void Function(String path)? get closeOpenFile => _of.closeOpenFile;

  @override
  Listenable get openFilesChanged => _of.openFilesChanged;

  @override
  void tellOpenFiles() => _of.tellOpenFiles();
}

Future<bool> _noBrowser(String path, {String? at}) async => false;

/// A file's name with an extension, and maybe some of the folders before
/// it, none of them hidden, `.` or `..`. A mark after a letter is the
/// letter's: `ls` writes `ё` of a name as the disk keeps it, `е` and a mark.
final _bareName = RegExp(
  r'^(?:[\p{L}\p{N}_@+-][\p{L}\p{M}\p{N}_.@+-]*/)*'
  r'[\p{L}\p{N}_@+-][\p{L}\p{M}\p{N}_.@+-]*\.[\p{L}\p{N}]{1,12}$',
  unicode: true,
);

/// The files a name without its folders names in its project
/// ([ConsoleLinks.search]).
final class ConsoleFound {
  const ConsoleFound({
    required this.root,
    required this.files,
    required this.rest,
  });

  /// The project's folder.
  final String root;

  /// The files found, the fewest folders down first.
  final List<ConsoleFile> files;

  /// What follows the name in the link: its line, a stop after it.
  final String rest;

  /// What [ConsoleLinks.open] is given for [file]: its path and the line.
  String opens(ConsoleFile file) => '${file.path}$rest';

  /// [file]'s path from the project's folder, as a menu names it.
  String named(ConsoleFile file) => file.path.startsWith('$root/')
      ? file.path.substring(root.length + 1)
      : file.path;
}

/// [files] with those whose folder [above] names first, the one named last
/// before the others; the rest as they came. [above] is the text before the
/// name pressed: a conversation writes the folder once and its files by
/// their names under it. The owner on 2026-11-30, of `linkedin.txt` under
/// `channel/posts/2026-12-01-verify-3/` with four more in other posts:
/// «пусть меню ставит первым файл из папки, упомянутой в ответе выше».
///
/// A folder is named by a word with a slash in it ([_pathWord]), whole, from
/// home (`~/`) or from any folder over it: `posts/2026-12-01-verify-3/`
/// names the same folder. A file named so names its folder too, as
/// `posts/2026-12-01-verify-3/linkedin.png` over `linkedin.txt`.
List<ConsoleFile> consoleFilesNamedAbove(
  List<ConsoleFile> files,
  String above, {
  required String home,
}) {
  if (files.length < 2 || !above.contains('/')) return files;
  final folders = [for (final file in files) _folderOf(file.path)];
  final named = List.filled(files.length, -1);
  for (final word in _pathWord.allMatches(above)) {
    var path = word[0]!.replaceFirst(_pathWordStops, '');
    // A folder written with its slash names itself alone; else the word
    // may be a file, whose folder it names.
    final folderOnly = path.endsWith('/');
    if (folderOnly) path = path.substring(0, path.length - 1);
    if (path.startsWith('~/')) path = '$home${path.substring(1)}';
    final parent = folderOnly ? '' : _folderOf(path);
    for (final (index, folder) in folders.indexed) {
      if (_folderNamed(folder, path) || _folderNamed(folder, parent)) {
        named[index] = word.start;
      }
    }
  }
  if (named.every((at) => at < 0)) return files;
  final order = [for (var i = 0; i < files.length; i++) i]
    ..sort((a, b) {
      final by = named[b].compareTo(named[a]);
      return by != 0 ? by : a.compareTo(b);
    });
  return [for (final index in order) files[index]];
}

/// Whether [folder], absolute, is [path] or ends in it after a slash.
bool _folderNamed(String folder, String path) =>
    path.isNotEmpty &&
    path != '/' &&
    (folder == path || !path.startsWith('/') && folder.endsWith('/$path'));

/// The folder of [path]; empty for a name with no folder.
String _folderOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash == 0 ? 1 : slash);
}

/// A word with a slash in it, a path as a conversation writes it, without
/// the quotes, backticks and brackets round it.
final _pathWord = RegExp(r'''[^\s`'"()<>\[\]{}|*]*/[^\s`'"()<>\[\]{}|*]*''');

/// The stops after a path word, which are not of it.
final _pathWordStops = RegExp(r'[:;,.!?]+$');

/// [path] with the [home] folder at its head written `~`, as a shell
/// writes it.
String homeAsTilde(String path, String home) {
  if (home.isEmpty || home == '/') return path;
  if (path == home) return '~';
  return path.startsWith('$home/') ? '~${path.substring(home.length)}' : path;
}

/// Whether [path] names a page a browser shows: HTML, by the extension,
/// in any case.
bool consoleLinkIsPage(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot > 0 && _pages.contains(name.substring(dot + 1));
}

const _pages = {'html', 'htm', 'xhtml'};

/// Whether [path] names a markdown file, by its name: `.md` or `.markdown`,
/// in any case.
bool consoleLinkIsMarkdown(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
  return name.endsWith('.md') || name.endsWith('.markdown');
}

/// Whether [path] names a picture a tab of the window shows, by its name:
/// the kinds Flutter's own codecs read, in any case.
bool consoleLinkIsImage(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot > 0 && _images.contains(name.substring(dot + 1));
}

const _images = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};

/// Whether [path] names a plain text file a tab of the window shows, by
/// its name: `.txt` or `.log`, in any case, and a log's older ones, as the
/// helper's `saqlume.log.1` to `.4`. The owner on 2026-11-21: «можем
/// текстовые файлы (txt) тоже открывать у себя?», and of the kinds, «txt и
/// log».
bool consoleLinkIsText(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot > 0 && _texts.contains(name.substring(dot + 1)) ||
      _olderLog.hasMatch(name);
}

const _texts = {'txt', 'log'};
final _olderLog = RegExp(r'.\.log\.\d+$');

/// Whether [path] names a code file a tab of the window shows, in its
/// language's colours: one whose language [codeLanguageOfPath] knows by its
/// name, a `.cfg` by its folder. The owner on 2026-11-22, of a code file's Command-click: «1 по
/// умолчанию у нас», a tab here, the editor from the right button's menu.
bool consoleLinkIsCode(String path) => codeLanguageOfPath(path) != null;

/// Whether a tab of the window draws the file at [path] as plain lines
/// ([consoleLinkIsText] or [consoleLinkIsCode]): one look, the source.
bool consoleLinkIsPlain(String path) =>
    consoleLinkIsText(path) || consoleLinkIsCode(path);

/// Whether a tab of the window shows the file at [path]: a markdown file,
/// a plain text file, a code file, a picture or a page.
bool consoleLinkInTab(String path) =>
    consoleLinkIsMarkdown(path) ||
    consoleLinkIsPlain(path) ||
    consoleLinkIsImage(path) ||
    consoleLinkIsTabPage(path);

/// Whether a tab of the window shows the page at [path] ([consoleLinkIsPage])
/// as a browser would: on macOS in the system's `WKWebView` (task 394), on
/// Linux in saqlume-page's Qt WebEngine while [linuxPagesInTabs] (task 410).
/// Elsewhere a page goes to the browser, as before.
bool consoleLinkIsTabPage(String path) =>
    switch (defaultTargetPlatform) {
      TargetPlatform.macOS => true,
      TargetPlatform.linux => linuxPagesInTabs(),
      _ => false,
    } &&
    consoleLinkIsPage(path);

/// Linux: whether the window's pages may be shown in a tab, as the window
/// knows of saqlume-page (task 410): until it said it cannot, they may, so a
/// tab restored at start stays while the program is asked. The window sets
/// it; a case sets its own.
bool Function() linuxPagesInTabs = () => false;

String _journalWord(ConsoleLinkKind kind) => switch (kind) {
  ConsoleLinkKind.file => 'file',
  ConsoleLinkKind.address => 'address',
  ConsoleLinkKind.noFile => 'no file',
};

/// Whether anything is at [path], through links, as Foundation's
/// `fileExists(atPath:)` answers.
bool pathExists(String path) =>
    FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

/// The text of the file at [path]; null when it is not a file that reads.
String? readTextOrNull(String path) {
  try {
    return File(path).readAsStringSync();
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

/// Whether [path] is a folder, through links.
bool pathIsFolder(String path) => FileSystemEntity.isDirectorySync(path);

/// The system's alert sound: the console's no for a link that names nothing.
void systemBeep() => unawaited(SystemSound.play(SystemSoundType.alert));

/// This Mac's names for a `file:` address, lowercased: its host name, and
/// the part of it before the first dot — `studio.local` and `studio`.
Set<String> thisMacNames() {
  final own = Platform.localHostname.toLowerCase();
  final short = own.split('.').where((part) => part.isNotEmpty).firstOrNull;
  return {own, ?short};
}

/// The files open beside the console in the centre: see
/// [ConsoleLinks.openFiles]. Each has its close, a tracker item's too (task
/// 238, requirement 6). [held] are the tracker items its session holds,
/// their tabs open or closed.
typedef CentreFiles = ({
  List<String> files,
  String? shown,
  Set<String> fleeting,
  List<String> held,
});

/// The changes the centre shows: see [ConsoleLinks.changesShown].
/// [stageName] names the stages of their task's workflow, and [onTask] opens
/// the changes of a task their session held.
typedef ChangesShown = ({
  TaskChangesBook book,
  LineCommentsBook? comments,
  StageNames stageName,
  ValueChanged<int> onTask,
});

final class _Told extends ChangeNotifier {
  void tell() => notifyListeners();
}
