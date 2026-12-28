import 'dart:convert';
import 'dart:io';

import '../core/model/window_values.dart';

import '../shared/fnv.dart';
import 'shell_place.dart';

/// Whether [command], typed in [folder], is a bare `cd` that takes the shell
/// out of it: `cd ..`, `cd ../..`, `cd ~`, `cd` alone, `cd -`, `cd /`.
///
/// Such a command says nothing about the folder it was typed in, and the
/// owner's word of 2026-10-22 keeps it out of the book: «команды `cd ..`,
/// `cd ../..`, т.е. всё то, что уводит из папки можно не сохранять
/// в историю. но команды: `cd .. && cmd` можно сохранять». A `cd` deeper in
/// is kept — `cd my` belongs to the folder it was typed in — and so is one
/// whose argument the shell would expand: quotes, `$`, globs.
bool leavesItsFolder(String command, String folder, {required String home}) {
  if (_leadingCd.firstMatch(command) case final match?
      when match[1] == '-' && match[3] == null) {
    return true;
  }
  final cd = leadingCd(command, folder, home: home);
  if (cd == null || cd.rest.isNotEmpty) return false;
  final here = _normal(folder);
  return !(cd.to == here || cd.to.startsWith(here == '/' ? '/' : '$here/'));
}

/// `cd`, its argument, and what follows after `&&` or `;`.
final _leadingCd = RegExp(
  r'^\s*cd(?:\s+([^\s;&|]+))?\s*(?:(&&|;)\s*(.*))?$',
  dotAll: true,
);

/// The `cd` [command] starts with, typed in [folder]: the folder it takes
/// the shell to, and what it runs there after `&&` or `;`, empty for a bare
/// one. Null for any other command, and for a `cd` whose argument the shell
/// would expand — quotes, `$`, globs, `~owner` — or `cd -`, which goes where
/// the shell was before.
({String to, String separator, String rest})? leadingCd(
  String command,
  String folder, {
  required String home,
}) {
  final match = _leadingCd.firstMatch(command);
  if (match == null) return null;
  final argument = match[1] ?? '~';
  if (argument == '-') return null;
  if (argument.contains(RegExp(r'''["'$`*?\[\]{}\\;&|<>()]'''))) return null;
  final String target;
  if (argument == '~') {
    target = home;
  } else if (argument.startsWith('~/')) {
    target = '$home${argument.substring(1)}';
  } else if (argument.startsWith('~')) {
    return null;
  } else {
    target = argument.startsWith('/') ? argument : '$folder/$argument';
  }
  return (
    to: _normal(target),
    separator: match[2] ?? '',
    rest: (match[3] ?? '').trim(),
  );
}

/// [entries] as a shell standing in [here] would give them, by the owner's
/// word of 2026-10-22: «автоматически её исправлять при выводе в истории,
/// чтобы она вела в нужную папку из любой подпапки? а там, где переход
/// не нужен (уже находимся в папке), то команду cd убираем. это касается
/// и составных команд, где cd идёт первой».
///
/// A command starting with a `cd` and knowing the folder it was given in
/// has its `cd` lead from [here] to where it led then; a bare one that would
/// go nowhere goes, and one with more to do loses its `cd`. The rest stand
/// as the book has them.
List<HistoryEntry> historyFrom(
  List<HistoryEntry> entries,
  String here, {
  required String home,
}) {
  final from = _normal(here);
  return [
    for (final entry in entries)
      if (_commandFrom(entry, from, home) case final command?)
        command == entry.command
            ? entry
            : HistoryEntry(command: command, at: entry.at, given: entry.given),
  ];
}

String? _commandFrom(HistoryEntry entry, String here, String home) {
  final given = entry.given;
  if (given == null) return entry.command;
  final cd = leadingCd(entry.command, given, home: home);
  if (cd == null) return entry.command;
  if (cd.to == here) return cd.rest.isEmpty ? null : cd.rest;
  final path = _pathFrom(here, cd.to, _normal(home));
  if (cd.rest.isEmpty) return 'cd $path';
  return cd.separator == ';'
      ? 'cd $path; ${cd.rest}'
      : 'cd $path && ${cd.rest}';
}

/// The shortest way to name [to] for a `cd` from [here]: relative, from
/// home, or whole; a tie goes to the first.
String _pathFrom(String here, String to, String home) {
  final from = here.split('/').where((part) => part.isNotEmpty).toList();
  final target = to.split('/').where((part) => part.isNotEmpty).toList();
  var common = 0;
  while (common < from.length &&
      common < target.length &&
      from[common] == target[common]) {
    common++;
  }
  final relative = [
    for (var i = common; i < from.length; i++) '..',
    ...target.skip(common),
  ].join('/');
  final ways = [
    relative,
    if (to == home)
      '~'
    else if (to.startsWith(home == '/' ? '/' : '$home/'))
      '~${to.substring(home == '/' ? 0 : home.length)}',
    to,
  ];
  return ways.reduce((a, b) => b.length < a.length ? b : a);
}

/// [path] with `.`, `..` and doubled slashes worked out.
String _normal(String path) {
  final kept = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (kept.isNotEmpty) kept.removeLast();
    } else {
      kept.add(part);
    }
  }
  return '/${kept.join('/')}';
}

/// The project [folder] belongs to: the main checkout of its git repository,
/// whichever worktree the folder is in, or the folder itself outside git.
///
/// Read from the files git leaves, without running git. The first `.git` on
/// the way up is either a directory, and the repository is there, or a
/// worktree's file `gitdir: <path>`, whose `commondir` names the shared
/// `.git`; the main checkout is that one's parent. A repository git finds
/// another way (`GIT_DIR`, a bare one) leaves the folder its own project.
String projectOf(String folder) {
  var directory = folder;
  while (true) {
    final dot = '$directory/.git';
    if (Directory(dot).existsSync()) return directory;
    final file = File(dot);
    if (file.existsSync()) return _mainOf(file, directory) ?? directory;
    final parent = Directory(directory).parent.path;
    if (parent == directory) return folder;
    directory = parent;
  }
}

/// The main checkout named by a worktree's `.git` [file] in [directory], or
/// null when the file names no shared `.git`: a submodule, say.
String? _mainOf(File file, String directory) {
  try {
    final line = file.readAsLinesSync().firstOrNull ?? '';
    if (!line.startsWith('gitdir:')) return null;
    final gitdir = _absolute(
      line.substring('gitdir:'.length).trim(),
      directory,
    );
    final common = _absolute(
      File('$gitdir/commondir').readAsStringSync().trim(),
      gitdir,
    );
    final parts = common.split('/');
    if (parts.length < 2 || parts.last != '.git') return null;
    final main = parts.sublist(0, parts.length - 1).join('/');
    return main.isEmpty ? '/' : main;
  } on FileSystemException {
    return null;
  }
}

/// The branch [folder]'s checkout stands on, from the `HEAD` git leaves:
/// `main` for `ref: refs/heads/main`, the first seven digits of the commit
/// for a detached one, and null outside git or for a `HEAD` that cannot be
/// read. Read without running git, as [projectOf] is: a worktree's `HEAD`
/// is in the directory its `.git` file names.
String? gitBranchOf(String folder) {
  var directory = folder;
  while (true) {
    final dot = '$directory/.git';
    if (Directory(dot).existsSync()) return _branchIn(dot);
    final file = File(dot);
    if (file.existsSync()) {
      try {
        final line = file.readAsLinesSync().firstOrNull ?? '';
        if (!line.startsWith('gitdir:')) return null;
        return _branchIn(
          _absolute(line.substring('gitdir:'.length).trim(), directory),
        );
      } on FileSystemException {
        return null;
      }
    }
    final parent = Directory(directory).parent.path;
    if (parent == directory) return null;
    directory = parent;
  }
}

String? _branchIn(String gitdir) {
  final String head;
  try {
    head = File('$gitdir/HEAD').readAsStringSync().trim();
  } on FileSystemException {
    return null;
  }
  if (head.startsWith('ref:')) {
    final ref = head.substring('ref:'.length).trim();
    return ref.startsWith('refs/heads/')
        ? ref.substring('refs/heads/'.length)
        : ref;
  }
  return RegExp(r'^[0-9a-f]{7,}$').hasMatch(head) ? head.substring(0, 7) : null;
}

/// [path] against [base] when it is relative, with `.` and `..` taken out
/// by the letter: resolving links would turn `/var` into `/private/var` and
/// part a worktree from its checkout.
String _absolute(String path, String base) {
  final parts = <String>[];
  for (final part in (path.startsWith('/') ? path : '$base/$path').split('/')) {
    switch (part) {
      case '' || '.':
        break;
      case '..':
        if (parts.isNotEmpty) parts.removeLast();
      default:
        parts.add(part);
    }
  }
  return '/${parts.join('/')}';
}

/// One command of a project's history, with the moment it was given; none
/// for one brought over from a history that kept no time.
final class HistoryEntry {
  const HistoryEntry({required this.command, this.at, this.given});

  final String command;
  final DateTime? at;

  /// The folder it was given in; none for one recorded before the book kept
  /// it, or brought over.
  final String? given;
}

/// The history every bottom terminal of a project adds to:
/// `<root>/history/<key>/commands.jsonl`, a line of JSON a command, with the
/// project's path in `path` for the eye. The key is FNV-1a of the project's
/// path, as for a shell's place.
///
/// Only the app writes it, from what the shells report, so two terminals of
/// one project never write into each other's line.
///
/// The first time a project is met, the histories its folders kept by
/// themselves before (`shells/<key>/` of every folder of the project, and
/// fish's under [fishData]) become the start of the book; they stay where
/// they are, and go with their folder.
final class HistoryBook {
  HistoryBook({
    required this.root,
    this.fishData,
    this.clock = DateTime.now,
    this._values = WindowValues.defaults,
  });

  /// The window's numbers in force, asked each time.
  final WindowValues Function() _values;

  /// The most commands a book keeps.
  int get limit => _values()[WindowNumber.historyCommands];

  /// A book is cut back to [limit] once it has grown past it by a fifth; not
  /// at every command, so a write is an append.
  static int _cutPast(int limit) => limit + limit ~/ 5;

  final String root;

  /// Where fish keeps its histories: `~/.local/share/fish`.
  final String? fishData;

  final DateTime Function() clock;

  /// Adds [command], given now in [folder], to its project's book, or to
  /// the book of [into]'s project.
  void record(String folder, String command, {String? into}) {
    final entry = HistoryEntry(command: command, at: clock(), given: folder);
    File('${_place(into ?? folder)}/commands.jsonl').writeAsStringSync(
      '${_line(entry)}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  /// The book of [folder]'s project, oldest first, at most [limit] commands.
  List<HistoryEntry> read(String folder) {
    final file = File('${_place(folder)}/commands.jsonl');
    final List<String> lines;
    try {
      lines = utf8
          .decode(file.readAsBytesSync(), allowMalformed: true)
          .split('\n')
          .where((line) => line.isNotEmpty)
          .toList();
    } on FileSystemException {
      return const [];
    }
    final limit = this.limit;
    final kept = lines.length > limit
        ? lines.sublist(lines.length - limit)
        : lines;
    if (lines.length > _cutPast(limit)) _rewrite(file, kept);
    return [for (final line in kept) ?_entryOf(line)];
  }

  /// How many commands the book of [folder]'s project holds, at most
  /// [limit]; null while it has none made. Unlike [read], it makes none and
  /// brings nothing over: a terminal's card asks it of every folder the
  /// terminal goes to.
  int? countOf(String folder) {
    final File file;
    try {
      file = File('$root/history/${fnv1a64(projectOf(folder))}/commands.jsonl');
      if (!file.existsSync()) return null;
      final lines = utf8
          .decode(file.readAsBytesSync(), allowMalformed: true)
          .split('\n')
          .where((line) => line.isNotEmpty)
          .length;
      final limit = this.limit;
      return lines > limit ? limit : lines;
    } on FileSystemException {
      return null;
    }
  }

  /// The directory of [folder]'s project, made, with the old histories
  /// brought over, if it is not there.
  String _place(String folder) {
    final project = projectOf(folder);
    final place = '$root/history/${fnv1a64(project)}';
    if (Directory(place).existsSync()) return place;
    // Made aside and moved in whole: a place that is there has its start.
    final aside = Directory('$place.new');
    if (aside.existsSync()) aside.deleteSync(recursive: true);
    aside.createSync(recursive: true);
    File('${aside.path}/path').writeAsStringSync('$project\n');
    final start = _broughtOver(project);
    File('${aside.path}/commands.jsonl').writeAsStringSync(
      [for (final entry in start) '${_line(entry)}\n'].join(),
      flush: true,
    );
    aside.renameSync(place);
    return place;
  }

  /// The histories the folders of [project] kept before, by time, the ones
  /// with none first; at most [limit].
  List<HistoryEntry> _broughtOver(String project) {
    final shells = Directory('$root/shells');
    if (!shells.existsSync()) return const [];
    final found = <HistoryEntry>[];
    for (final entry in shells.listSync(followLinks: false)) {
      if (entry is! Directory) continue;
      final folder = _readOrNull(File('${entry.path}/path'))?.trimRight();
      if (folder == null || folder.isEmpty || projectOf(folder) != project) {
        continue;
      }
      found
        ..addAll(_zshEntries(_bytesOrNull(File('${entry.path}/.zsh_history'))))
        ..addAll(
          _bashEntries(_readOrNull(File('${entry.path}/.bash_history'))),
        );
      if (fishData case final fish?) {
        final name = 'saqlume_${shellFolderKey(folder)}_history';
        found.addAll(_fishEntries(_readOrNull(File('$fish/$name'))));
      }
    }
    final order = [for (var i = 0; i < found.length; i++) i]
      ..sort((a, b) {
        final byTime = (found[a].at?.millisecondsSinceEpoch ?? -1).compareTo(
          found[b].at?.millisecondsSinceEpoch ?? -1,
        );
        return byTime != 0 ? byTime : a.compareTo(b);
      });
    final sorted = [for (final i in order) found[i]];
    final limit = this.limit;
    return sorted.length > limit
        ? sorted.sublist(sorted.length - limit)
        : sorted;
  }
}

String _line(HistoryEntry entry) => jsonEncode({
  if (entry.at case final at?) 'at': at.toUtc().toIso8601String(),
  'command': entry.command,
  'in': ?entry.given,
});

HistoryEntry? _entryOf(String line) {
  try {
    if (jsonDecode(line) case {'command': final String command} && final map) {
      final at = map['at'];
      final given = map['in'];
      return HistoryEntry(
        command: command,
        at: at is String ? DateTime.tryParse(at) : null,
        given: given is String && given.startsWith('/') ? given : null,
      );
    }
  } on FormatException {
    // A line cut short by a crash: the rest of the book still reads.
  }
  return null;
}

/// [lines] in place of [file]'s, through a file aside and a rename: a crash
/// halfway leaves the old book.
void _rewrite(File file, List<String> lines) {
  final aside = File('${file.path}.new');
  try {
    aside.writeAsStringSync(
      [for (final line in lines) '$line\n'].join(),
      flush: true,
    );
    aside.renameSync(file.path);
  } on FileSystemException {
    // Cut at the next read.
  }
}

String? _readOrNull(File file) {
  try {
    return utf8.decode(file.readAsBytesSync(), allowMalformed: true);
  } on FileSystemException {
    return null;
  }
}

List<int>? _bytesOrNull(File file) {
  try {
    return file.readAsBytesSync();
  } on FileSystemException {
    return null;
  }
}

DateTime _second(String seconds) =>
    DateTime.fromMillisecondsSinceEpoch(int.parse(seconds) * 1000, isUtc: true);

final _zshExtended = RegExp(r'^: (\d+):\d+;(.*)$', dotAll: true);

/// zsh's file: bytes zsh keeps metafied (`0x83`, then the byte `^ 0x20`),
/// a line ending in `\` going on in the next one, and `: <start>:<took>;`
/// before the command when `EXTENDED_HISTORY` is on.
List<HistoryEntry> _zshEntries(List<int>? bytes) {
  if (bytes == null) return const [];
  final plain = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    if (bytes[i] == 0x83 && i + 1 < bytes.length) {
      plain.add(bytes[++i] ^ 0x20);
    } else {
      plain.add(bytes[i]);
    }
  }
  final lines = utf8.decode(plain, allowMalformed: true).split('\n');
  final entries = <HistoryEntry>[];
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];
    while (line.endsWith(r'\') && i + 1 < lines.length) {
      line = '${line.substring(0, line.length - 1)}\n${lines[++i]}';
    }
    if (line.isEmpty) continue;
    entries.add(switch (_zshExtended.firstMatch(line)) {
      final match? => HistoryEntry(command: match[2]!, at: _second(match[1]!)),
      null => HistoryEntry(command: line),
    });
  }
  return entries;
}

final _bashTime = RegExp(r'^#(\d+)$');

/// bash's file: a command a line, `#<seconds>` before it when
/// `HISTTIMEFORMAT` was set.
List<HistoryEntry> _bashEntries(String? text) {
  if (text == null) return const [];
  final entries = <HistoryEntry>[];
  DateTime? at;
  for (final line in text.split('\n')) {
    if (_bashTime.firstMatch(line) case final match?) {
      at = _second(match[1]!);
      continue;
    }
    if (line.isNotEmpty) entries.add(HistoryEntry(command: line, at: at));
    at = null;
  }
  return entries;
}

/// fish's file: `- cmd: <command>` with `\\` and `\n` escaped, then
/// `  when: <seconds>`.
List<HistoryEntry> _fishEntries(String? text) {
  if (text == null) return const [];
  final entries = <HistoryEntry>[];
  for (final line in text.split('\n')) {
    if (line.startsWith('- cmd: ')) {
      entries.add(HistoryEntry(command: _fishUnescaped(line.substring(7))));
    } else if (line.startsWith('  when: ') && entries.isNotEmpty) {
      final seconds = line.substring(8).trim();
      if (int.tryParse(seconds) == null) continue;
      entries.last = HistoryEntry(
        command: entries.last.command,
        at: _second(seconds),
      );
    }
  }
  return entries;
}

String _fishUnescaped(String text) {
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == r'\' && i + 1 < text.length) {
      switch (text[i + 1]) {
        case r'\':
          out.write(r'\');
          i++;
          continue;
        case 'n':
          out.write('\n');
          i++;
          continue;
      }
    }
    out.write(char);
  }
  return out.toString();
}

/// Every command of [entries] once, by its last time, the latest first; with
/// a [filter], only those holding it, whatever the case.
List<HistoryEntry> latestFirst(
  List<HistoryEntry> entries, {
  String filter = '',
}) {
  final needle = filter.toLowerCase();
  final seen = <String>{};
  return [
    for (final entry in entries.reversed)
      if (seen.add(entry.command) &&
          entry.command.toLowerCase().contains(needle))
        entry,
  ];
}

/// Takes away the book of every project whose `path` does not read or names
/// a folder no longer on the disk, and what a crash left aside: at the app's
/// start, before any shell. A project on a volume that is not mounted is not
/// gone.
void sweepHistories(String root) {
  final history = Directory('$root/history');
  if (!history.existsSync()) return;
  for (final entry in history.listSync(followLinks: false)) {
    if (entry is! Directory) continue;
    if (!entry.path.endsWith('.new')) {
      final project = _readOrNull(File('${entry.path}/path'))?.trimRight();
      if (project != null &&
          project.isNotEmpty &&
          (Directory(project).existsSync() || onAnAbsentVolume(project))) {
        continue;
      }
    }
    try {
      entry.deleteSync(recursive: true);
    } on FileSystemException {
      // Taken by something else meanwhile: the next start sweeps again.
    }
  }
}
