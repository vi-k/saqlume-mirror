import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../shared/path_names.dart';
import 'worktree_facts.dart';

/// What git says of the task files the Backlog block shows: whether one is a
/// file git would offer to commit, neither tracked nor ignored — then the
/// block offers to keep it out with a line of `.gitignore` ([add]).
///
/// An answer is asked off the build — [offers] starts it, the listeners
/// hear it — and asked again once it is older than [fresh]: a file
/// committed or put in `.gitignore` by hand loses its offer at a build after
/// that.
final class GitIgnoreOffers extends ChangeNotifier {
  GitIgnoreOffers({
    this._findGit = _findGitOnThisMac,
    this._runner = gitRunner,
    this.fresh = const Duration(seconds: 30),
    this._now = DateTime.now,
  });

  /// One that asks git nothing and offers nothing, for a case about neither.
  GitIgnoreOffers.off() : this(findGit: _noGit);

  static String? _findGitOnThisMac() => findGit();

  static String? _noGit() => null;

  final String? Function() _findGit;
  final GitRunner Function(String git) _runner;
  final DateTime Function() _now;

  /// How long an answer of git stands before it is asked again.
  final Duration fresh;

  /// Git is looked for once, at the first question.
  late final GitRunner? _run = switch (_findGit()) {
    final git? => _runner(git),
    null => null,
  };

  final _answers = <String, ({bool untracked, DateTime at})>{};
  final _asking = <String>{};
  final _dismissed = <String>{};
  final _failed = <String>{};
  final _adding = <String>{};
  var _disposed = false;

  /// Whether the block offers to put the file at [path] in `.gitignore`:
  /// git neither tracks it nor ignores it, and the offer was not dismissed.
  bool offers(String path) => !_dismissed.contains(path) && untracked(path);

  /// Whether git neither tracks nor ignores the file at [path], as it said
  /// last; false until it has said. Asks it again when that is older than
  /// [fresh].
  bool untracked(String path) {
    final answer = _answers[path];
    if (!_asking.contains(path) &&
        (answer == null || _now().difference(answer.at) >= fresh)) {
      unawaited(_ask(path));
    }
    return answer?.untracked ?? false;
  }

  /// Whether the last [add] of [path] could not write `.gitignore`.
  bool failed(String path) => _failed.contains(path);

  /// Takes the offer of [path] away until the window is opened again.
  void dismiss(String path) {
    _dismissed.add(path);
    _failed.remove(path);
    notifyListeners();
  }

  /// Appends the line that ignores the file at [path] to the `.gitignore`
  /// at the top of its checkout, and says whether it was written. The offer
  /// goes at once; git is asked again, and brings it back if the line does
  /// not keep the file out after all.
  Future<bool> add(String path) async {
    final run = _run;
    if (run == null || !_adding.add(path)) return false;
    var written = false;
    try {
      final said = await _say(run, [
        'rev-parse',
        '--show-toplevel',
        '--show-prefix',
      ], pathParent(path));
      final lines = said?.split('\n');
      final line = lines == null || lines.length < 2
          ? null
          : gitIgnoreLineOf('${lines[1]}${pathBaseName(path)}');
      if (line != null) {
        await appendGitIgnoreLine(File('${lines![0]}/.gitignore'), line);
        written = true;
      }
    } on FileSystemException {
      written = false;
    } finally {
      _adding.remove(path);
    }
    if (_disposed) return written;
    if (written) {
      _failed.remove(path);
      _answers[path] = (untracked: false, at: _now());
      unawaited(_ask(path));
    } else {
      _failed.add(path);
    }
    notifyListeners();
    return written;
  }

  /// Takes the `.tracker` folder of the project at [folder] off the
  /// project's git, its files left as they are (`git rm -r --cached`), and
  /// puts `.tracker/` in the project's `.gitignore` unless a line says so
  /// already: the tracker keeps a history of its own, which the project's
  /// git must not hold. Says whether both went through.
  Future<bool> untrack(String folder) async {
    final run = _run;
    if (run == null) return false;
    final said = await _say(run, [
      'rm',
      '-r',
      '--cached',
      '-q',
      '.tracker',
    ], folder);
    if (said == null) return false;
    const line = '.tracker/';
    try {
      final file = File('$folder/.gitignore');
      final has =
          await file.exists() &&
          (await file.readAsLines()).any((each) => each.trim() == line);
      if (!has) await appendGitIgnoreLine(file, line);
    } on FileSystemException {
      return false;
    } on FormatException {
      // A .gitignore that is not UTF-8 is not written into.
      return false;
    }
    return true;
  }

  Future<void> _ask(String path) async {
    final run = _run;
    if (run == null) return;
    _asking.add(path);
    final said = await _say(run, [
      'status',
      '--porcelain=v1',
      '--ignored',
      '--',
      ':(literal)${pathBaseName(path)}',
    ], pathParent(path));
    _asking.remove(path);
    if (_disposed) return;
    final untracked =
        said != null &&
        const LineSplitter()
            .convert(said)
            .any((line) => line.startsWith('?? '));
    final before = _answers[path]?.untracked;
    _answers[path] = (untracked: untracked, at: _now());
    if (before != untracked) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// What git printed, or null when it did not finish well or could not be
/// started at all.
Future<String?> _say(
  GitRunner run,
  List<String> arguments,
  String folder,
) async {
  try {
    final result = await run(arguments, folder: folder);
    if (result.exitCode != 0) return null;
    return '${result.stdout}';
  } on ProcessException {
    return null;
  }
}

/// The line of `.gitignore` that ignores the one file at [relative], a path
/// from the top of the checkout: anchored by a leading `/`, its wildcards
/// and a trailing space escaped. Null for a name with a line break, which
/// no line holds.
@visibleForTesting
String? gitIgnoreLineOf(String relative) {
  if (relative.contains('\n') || relative.contains('\r')) return null;
  final escaped = relative.replaceAllMapped(
    RegExp(r'[\\*?\[]'),
    (match) => '\\${match[0]}',
  );
  // Git drops the spaces a line ends with, not its tabs.
  final bare = escaped.replaceFirst(RegExp(r' +$'), '');
  return '/$bare${r'\ ' * (escaped.length - bare.length)}';
}

/// Appends [line] to [file], made if it is not there: after a line break
/// when the file does not end with one, and with the file's own breaks,
/// `\r\n` where it has them.
@visibleForTesting
Future<void> appendGitIgnoreLine(File file, String line) async {
  List<int> bytes;
  try {
    bytes = await file.readAsBytes();
  } on PathNotFoundException {
    bytes = const [];
  }
  final crlf = _hasCrlf(bytes);
  final end = crlf ? '\r\n' : '\n';
  final lead = bytes.isEmpty || bytes.last == 0x0A ? '' : end;
  await file.writeAsBytes(
    utf8.encode('$lead$line$end'),
    mode: FileMode.append,
    flush: true,
  );
}

bool _hasCrlf(List<int> bytes) {
  for (var i = 1; i < bytes.length; i++) {
    if (bytes[i] == 0x0A && bytes[i - 1] == 0x0D) return true;
  }
  return false;
}
