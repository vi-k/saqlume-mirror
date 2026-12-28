import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../console/console_link.dart' show consoleLinkIsImage;
import '../core/model/window_values.dart';
import '../project/folder_watcher.dart';
import '../project/text_bytes.dart';
import '../project/watched_file.dart';
import '../project/worktree_facts.dart' show findGit;
import '../project/worktree_watch.dart' show FolderWatch;
import 'changes_stand.dart';
import 'picture_place.dart';
import 'task_changes.dart';

/// Reads the blob [id] where [where] says the texts are; null when git has
/// it not, or there is no git. [changesTextOfGit] in the window, a double
/// in the tests.
typedef ChangesTextReader = Future<List<int>?> Function(
  TaskChanges where,
  String id,
);

/// Asks the helper for the files between two boundaries, or for the
/// uncommitted ones, from the place [offset] in their list; of a session, in
/// what is kept of it under the name [record] ([TaskChanges.record]).
typedef ChangedFilesAsk = Future<Map<String, Object?>> Function({
  ({int from, int? to})? between,
  required int offset,
  String? record,
});

final String? _git = findGit();

/// [ChangesTextReader] of the window: git in the repository, its objects
/// read out of the helper's store beside the project's own.
Future<List<int>?> changesTextOfGit(TaskChanges where, String id) async {
  final git = _git;
  if (git == null || where.repository.isEmpty) return null;
  final others = where.alternates;
  final result = await Process.run(
    git,
    ['--no-optional-locks', 'cat-file', 'blob', id],
    workingDirectory: where.repository,
    environment: {
      'GIT_OPTIONAL_LOCKS': '0',
      'GIT_NO_LAZY_FETCH': '1',
      'LC_ALL': 'C',
      'GIT_OBJECT_DIRECTORY': where.objects,
      // The list is parted by colons: a path with one goes in quotes.
      'GIT_ALTERNATE_OBJECT_DIRECTORIES':
          others.contains(':') || others.startsWith('"')
          ? '"${others.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"'
          : others,
    },
    stdoutEncoding: null,
  );
  return result.exitCode == 0 ? result.stdout as List<int> : null;
}

/// The bytes of a picture before and after; null on the side it is not.
typedef ChangedPicture = ({Uint8List? old, Uint8List? now});

/// The file a tab of changes shows: its texts on both sides, or a picture's
/// bytes, or why there is nothing to compare.
@immutable
final class ShownChange {
  const ShownChange(
    this.file, {
    this.base,
    this.document,
    this.picture,
    this.gap,
  });

  final ChangedFile file;

  /// Its text before, empty for a new file.
  final String? base;

  /// Its text after, empty for a deleted one.
  final WatchedFile? document;

  /// A picture on both sides, in place of the texts.
  final ChangedPicture? picture;

  final ChangeGap? gap;
}

/// Why a file's lines are not shown.
enum ChangeGap {
  /// It has no lines: a program, an archive.
  binary,

  /// Too large.
  large,

  /// Git did not give its text.
  unread,
}

/// The changes of one task as its tab shows them (task 452), or of one
/// session (task 453): the stretches
/// of its work, the files of the part chosen, the texts of the file open.
/// Kept by the window while the tab is there, so that it comes back as it
/// was left; it asks only while a view attends to it ([attend]).
///
/// It asks again when the task's working copy changes, when the helper's
/// snapshot says the tracker or a task's boundaries moved ([mark]), and when
/// the helper comes back: no sooner than [settle] after the change and
/// [spacing] after the last asking, or four times what that one took. What
/// is chosen stays by what it is, not by its place in the list.
///
/// The first asking takes seconds where the task's copy moved since the last
/// one: what the helper knew then is shown meanwhile ([isKept]).
class TaskChangesBook extends ChangeNotifier {
  TaskChangesBook({
    required this.of,
    required Future<Map<String, Object?>> Function({bool renames}) summary,
    required ChangedFilesAsk files,
    Future<Map<String, Object?>> Function()? kept,
    required this._helper,
    required this._connected,
    required this._mark,
    ChangesTextReader text = changesTextOfGit,
    FolderWatch? watch,
    ChangesSpot spot = const ChangesSpot(),
    this._values,
    this.settle = const Duration(seconds: 1),
    this.spacing = const Duration(seconds: 2),
  }) : _askSummary = summary,
       _askKept = kept,
       _askFiles = files,
       _readText = text,
       _watchFolder = watch ?? FolderWatcher.shared.watchPaths,
       _choice = spot.choice,
       _file = spot.file,
       _place = spot.place {
    _largestText = largestText;
    _values?.addListener(_limitMoved);
  }

  final ChangesOf of;

  /// The number of the task they are of; null for a session's.
  int? get number => switch (of) {
    ChangesOfTask(:final number) => number,
    ChangesOfSession() => null,
  };

  final Future<Map<String, Object?>> Function({bool renames}) _askSummary;
  final Future<Map<String, Object?>> Function()? _askKept;
  final ChangedFilesAsk _askFiles;
  final Listenable _helper;
  final bool Function() _connected;
  final Object? Function() _mark;
  final ChangesTextReader _readText;
  final FolderWatch _watchFolder;

  final Duration settle, spacing;

  /// The window's numbers in force; the defaults where nobody hands them in.
  final ValueListenable<WindowValues>? _values;

  /// The largest text compared, in bytes.
  int get largestText =>
      (_values?.value ?? const WindowValues())[WindowNumber.textLimit] *
      1024 *
      1024;
  late int _largestText;

  /// The file open was too large and may not be now: it is read again where
  /// it stands. The owner saw the refusal, had the limit raised and waits.
  void _limitMoved() {
    final most = largestText;
    if (most == _largestText) return;
    _largestText = most;
    final shown = _shown;
    if (shown == null || shown.gap != ChangeGap.large) return;
    if (_fileOf(shown.file.key) case final file? when file.key == _file) {
      _open(file, anew: false, again: true);
    }
  }

  /// The largest picture shown, in bytes.
  static const largestPicture = 32 * 1024 * 1024;

  TaskChanges? _changes;
  ChangesChoice _choice;
  List<ChangedFile>? _files;
  String? _file;
  int? _place;
  ShownChange? _shown;
  bool _gone = false;
  Object? _problem;

  /// What the helper said last; null before it did.
  TaskChanges? get changes => _changes;

  /// Whether [changes] is what the helper knew before it was asked: the
  /// answer is on its way.
  bool get isKept => _isKept;
  bool _isKept = false;

  /// The part of the work shown.
  ChangesChoice get choice => _choice;

  /// The files of [choice], the task's documents first; null while they are
  /// asked.
  List<ChangedFile>? get files => _files;

  /// How much [files] changed together; null while they are asked. Several
  /// stretches have no count but this one: the sum of theirs counts a line
  /// changed twice for two.
  ChangeCount? get count => switch (_files) {
    final files? => ChangeCount.of(files),
    null => null,
  };

  /// The file open, once its texts are read; null with none.
  ShownChange? get shown => _shown;

  /// What is shown is of before: the helper works out the changes as they
  /// are.
  bool get isAwaiting => isKept && problem == null;

  /// How the reader left the list of the changes, and their keys.
  final list = ChangesStand();

  /// How the reader left the picture of [shown], if it is one: kept here, as
  /// the view of it is made anew where the tab folds.
  PictureStand get stand => _stand;
  var _stand = PictureStand();

  /// The [ChangedFile.key] of the file chosen, read already or not.
  String? get chosenFile => _file;

  /// Whether the file open is not among [files] any more: it changed no
  /// more in this part.
  bool get gone => _gone;

  /// Whether what the helper kept of the session went while the tab showed
  /// it.
  bool get wasForgotten => _wasForgotten && _changes?.record == null;
  bool _wasForgotten = false;

  /// Why the last asking failed; what was read before stays.
  Object? get problem => _problem;

  bool get connected => _connected();

  /// Where the tab is, for the window to keep.
  ChangesSpot get spot =>
      ChangesSpot(choice: _choice, file: _file, place: _place);

  /// The change of the open file to go to: see `MarkdownView.change`. None
  /// while the file it is of is being read, and none once the reader went
  /// from it: a view made again would go there instead of to their place.
  ({int index, int number})? get change => _reading ? null : _change;
  ({int index, int number})? _change;
  var _changeNumber = 0;

  /// How many changes the open file has and which stands at the top, 0 for
  /// the first and -1 before it, as its view told.
  ({int count, int index}) get at => _at;
  ({int count, int index}) _at = (count: 0, index: -1);

  var _views = 0;
  bool _disposed = false;
  Object? _heard;
  bool _wasConnected = false;
  Timer? _due;
  bool _asking = false, _again = false;

  /// The part chosen waits for the list: its file opens at its first change.
  bool _anew = false;
  DateTime? _askedAt;
  Duration _took = Duration.zero;

  /// The number of the last list of files and of the last file asked for:
  /// an answer to an older one is dropped.
  var _lists = 0, _opens = 0;

  /// The texts of the file chosen are being read: [shown] is what was open
  /// before.
  bool _reading = false;

  /// The lists read between two boundaries kept: those never change.
  final _kept = <({int from, int? to}), List<ChangedFile>>{};

  /// Texts by blob, the last few, each with the length of its bytes: a text
  /// read under a larger limit may be over the one in force.
  final _texts = <String, ({String? text, int bytes})>{};
  var _textsSize = 0;

  String? _watched;
  final _watches = <StreamSubscription<String>>[];

  /// A view shows the book: it asks now, and follows what changes till
  /// [leave].
  void attend() {
    if (_views++ > 0) return;
    _heard = _mark();
    _wasConnected = _connected();
    _helper.addListener(_helperMoved);
    _follow(_changes?.copy);
    _askSoon(now: true);
  }

  void leave() {
    if (--_views > 0) return;
    _helper.removeListener(_helperMoved);
    _due?.cancel();
    _due = null;
    _follow(null);
  }

  void _helperMoved() {
    final connected = _connected(), mark = _mark();
    final returned = connected && !_wasConnected;
    final moved = mark != _heard;
    if (connected != _wasConnected) _notify();
    _wasConnected = connected;
    _heard = mark;
    if (returned || moved) _askSoon(now: returned);
  }

  // The task's copy: its folder, and the git directory a worktree keeps
  // elsewhere, where a commit is told.
  void _follow(String? copy) {
    final folder = _views > 0 ? copy : null;
    if (folder == _watched) return;
    for (final watch in _watches) {
      unawaited(watch.cancel());
    }
    _watches.clear();
    _watched = folder;
    if (folder == null) return;
    for (final watched in {folder, ?_gitFolderOf(folder)}) {
      try {
        _watches.add(
          _watchFolder(watched).listen(
            (path) => _folderMoved(folder, path),
            onError: (Object _, StackTrace _) {},
          ),
        );
      } on FileSystemException {
        // Gone between the answer and the watch: the next answer says so.
      }
    }
  }

  static String? _gitFolderOf(String copy) {
    try {
      final said = File('$copy/.git').readAsStringSync().trim();
      return said.startsWith('gitdir: /') ? said.substring(8) : null;
    } on FileSystemException {
      return null;
    }
  }

  void _folderMoved(String copy, String path) {
    final git = '$copy/.git/';
    // Git's objects come with a ref that moves, a lock goes as it came, and
    // the other copies' own files are no business of this one's.
    if (path.endsWith('.lock') ||
        path.startsWith('${git}objects') ||
        path.startsWith('${git}worktrees') ||
        path.startsWith('$copy/.claude/worktrees/')) {
      return;
    }
    _askSoon();
  }

  /// Asks again, at once when [now], else once changes settle.
  void _askSoon({bool now = false}) {
    if (_disposed || _views == 0) return;
    if (_asking) {
      _again = true;
      return;
    }
    if (now) {
      _due?.cancel();
      _due = null;
      unawaited(_ask());
      return;
    }
    if (_due != null) return;
    var wait = settle;
    if (_askedAt case final last?) {
      final apart = _took * 4 > spacing ? _took * 4 : spacing;
      final allowed = last.add(apart).difference(clock.now());
      if (allowed > wait) wait = allowed;
    }
    _due = Timer(wait, () {
      _due = null;
      unawaited(_ask());
    });
  }

  /// The files' new names are wanted from now on ([TaskChanges.renames]):
  /// the task has comments, which follow their files.
  void wantRenames() {
    if (_wantsRenames) return;
    _wantsRenames = true;
    if (_changes?.takesComments ?? false) _askSoon(now: true);
  }

  bool _wantsRenames = false;

  /// Asks again on the owner's word, after a failure.
  void retry() => _askSoon(now: true);

  /// Shows what the helper knew last while it works out the first answer.
  /// Nothing is said of a failure: the answer tells its own.
  Future<void> _showKept() async {
    final ask = _askKept;
    // A part a button of the feed names is looked for in the new list only.
    if (ask == null || _choice is ChangesNear) return;
    try {
      final json = await ask();
      // Late: the answer came, or failed and said so.
      if (_disposed || !_asking || _changes != null) return;
      if (json['kept'] != true) return;
      final kept = TaskChanges.fromJson(json);
      // Nothing yet to tell, or not the part the tab was left at.
      if (kept.stretches.isEmpty && kept.total == null ||
          kept.settled(_choice) != _choice) {
        return;
      }
      _changes = kept;
      _isKept = true;
      _notify();
      await _list(fresh: true);
    } on Object {
      return;
    }
  }

  Future<void> _ask() async {
    if (!_connected()) return;
    _asking = true;
    final began = clock.now();
    if (_changes == null) unawaited(_showKept());
    try {
      // Asked of a helper that says it knows: an older one refuses a key it
      // does not.
      final renames = _wantsRenames && (_changes?.takesComments ?? false);
      final changes = TaskChanges.fromJson(await _askSummary(renames: renames));
      if (_disposed) return;
      if (_wantsRenames && !renames && changes.takesComments) _again = true;
      final first = _changes == null;
      _isKept = false;
      // Its copy named anew, the boundaries before are worked out again.
      if (_changes?.copy != changes.copy) _kept.clear();
      // Begun anew, a session's boundaries are numbered from the first again:
      // what was chosen is no part of it.
      if (_changes case TaskChanges(:final record?)
          when record != changes.record) {
        _wasForgotten = changes.record == null;
        _kept.clear();
        if (_choice is! ChangesNear) _choice = const ChangesWhole();
      }
      _changes = changes;
      _problem = null;
      _follow(changes.copy);
      final choice = changes.settled(_choice);
      final same = choice == _choice;
      _choice = choice;
      // The first answer shows its stretches before the files are read.
      if (first || !same) _notify();
      final anew = _anew;
      _anew = false;
      await _list(fresh: true, anew: anew);
    } on Object catch (error) {
      if (_disposed) return;
      _problem = error;
      _notify();
    } finally {
      _asking = false;
      _askedAt = clock.now();
      _took = _askedAt!.difference(began);
      if (_again) {
        _again = false;
        _askSoon();
      }
    }
  }

  /// Shows [choice] and the file open, if it is there too, at its first
  /// change.
  void choose(ChangesChoice choice) {
    // A boundary the owner names may be newer than the list: it is asked for.
    // An old list may have one alike, of before a return, in its place.
    if (choice is ChangesNear &&
        (!_isFresh || choice.of(_changes!.stretches) == null)) {
      _choice = choice;
      _files = null;
      _place = null;
      _anew = true;
      _askSoon(now: true);
      _notify();
      return;
    }
    final settled = _changes?.settled(choice) ?? choice;
    if (settled == _choice && _files != null) return;
    _choice = settled;
    if (_changes == null) return;
    _files = null;
    _place = null;
    unawaited(
      _list(fresh: false, anew: true).onError((error, _) {
        if (_disposed) return;
        _problem = error;
        _notify();
      }),
    );
    if (_files == null) _notify();
  }

  /// Whether nothing moved since the helper was asked last.
  bool get _isFresh =>
      _changes != null &&
      _views > 0 &&
      !_asking &&
      _due == null &&
      _mark() == _heard;

  /// Chooses the stretches from the one chosen to the one [from] begins.
  void chooseUpTo(int from) {
    final of = _changes?.stretches ?? const [];
    int placeOf(int id) => of.indexWhere((stretch) => stretch.from == id);
    final to = placeOf(from);
    if (to < 0) return;
    final (first, last) = switch (_choice) {
      ChangesStretches(:final first, :final last) => (
        placeOf(first),
        placeOf(last),
      ),
      _ => (to, to),
    };
    // Not over the place a session left one copy for another.
    if (first < 0 ||
        last < 0 ||
        !(_changes?.isUnbroken(math.min(first, to), math.max(last, to)) ??
            true)) {
      return choose(ChangesStretches(from, from));
    }
    choose(
      to < first
          ? ChangesStretches(from, of[last].from)
          : ChangesStretches(of[first].from, from),
    );
  }

  /// Reads the files of [choice]; [fresh] past those kept, [anew] with the
  /// file open shown from its first change.
  Future<void> _list({required bool fresh, bool anew = false}) async {
    final number = ++_lists;
    final changes = _changes!;
    final choice = _choice;
    final range = changes.rangeOf(choice);
    var files = <ChangedFile>[];
    // Git has nothing to tell the files of a lost stretch by.
    if ((range != null || choice is ChangesUncommitted) &&
        !changes.isLost(choice)) {
      final kept = range?.to == null ? null : _kept[range];
      if (kept != null) {
        files = kept;
      } else {
        int? offset = 0;
        while (offset != null) {
          final page = await _askFiles(
            between: range,
            offset: offset,
            record: changes.record,
          );
          if (_disposed || number != _lists) return;
          files.addAll([
            if (page['files'] case final List<Object?> rows)
              for (final row in rows) ?ChangedFile.tryFromJson(row),
          ]);
          offset = switch (page['next']) {
            final int next when next > offset => next,
            _ => null,
          };
        }
        files = List.unmodifiable([
          ...files.where((file) => file.document),
          ...files.where((file) => !file.document),
        ]);
        if (range != null && range.to != null) _kept[range] = files;
      }
    }
    _files = files;
    // Of before, they say nothing of an answer that failed.
    if (!_isKept) _problem = null;
    final open = _fileOf(_file);
    _gone = false;
    if (open != null) {
      _open(open, anew: anew);
    } else if (_shown != null && !anew) {
      // The file open went from the list as the owner read it.
      _gone = true;
    } else if (files.firstOrNull case final first?) {
      _open(first, anew: true);
    } else {
      _file = null;
      _shown = null;
      // A file still being read is of what was chosen before.
      _opens++;
      _reading = false;
    }
    _notify();
  }

  ChangedFile? _fileOf(String? key) =>
      _files?.where((file) => file.key == key).firstOrNull;

  /// Opens [file] at its first change, or at its last when [last].
  void open(ChangedFile file, {bool last = false}) {
    if (file.key == _file && _shown != null && !_gone) return;
    _gone = false;
    _open(file, anew: true, last: last);
    _notify();
  }

  void _open(
    ChangedFile file, {
    required bool anew,
    bool last = false,
    bool again = false,
  }) {
    final before = _shown;
    // A place kept over a restart is the file's till another is chosen.
    final aims = anew || (before == null && _place == null);
    if (file.key != _file) _place = null;
    _file = file.key;
    if (aims) {
      _change = (index: last ? -1 : 0, number: ++_changeNumber);
    }
    if (!again &&
        before != null &&
        before.file.key == file.key &&
        before.file.old == file.old &&
        before.file.now == file.now &&
        before.gap != ChangeGap.unread) {
      _opens++;
      _reading = false;
      _shown = ShownChange(
        file,
        base: before.base,
        document: before.document,
        picture: before.picture,
        gap: before.gap,
      );
      return;
    }
    if (before?.file.key != file.key) _at = (count: 0, index: -1);
    final number = ++_opens;
    _reading = true;
    unawaited(() async {
      final shown = await _read(file);
      if (_disposed || number != _opens) return;
      _reading = false;
      if (_shown?.file.key != file.key) _stand = PictureStand();
      _shown = shown;
      _notify();
    }());
  }

  Future<ShownChange> _read(ChangedFile file) async {
    if (file.large) return ShownChange(file, gap: ChangeGap.large);
    final where = _changes!;
    if (consoleLinkIsImage(file.path)) return _readPicture(where, file);
    if (file.binary) return ShownChange(file, gap: ChangeGap.binary);
    final (old, now) = await (
      _textOf(where, file.old),
      _textOf(where, file.now),
    ).wait;
    if (old.gap ?? now.gap case final gap?) return ShownChange(file, gap: gap);
    final project = switch (of) {
      ChangesOfTask(:final project) => project,
      ChangesOfSession() => where.repository,
    };
    // With no copy at work the code is the main one's of its repository,
    // which may not be the project's own.
    final main = where.repository.isEmpty ? project : where.repository;
    final folder = file.document ? project : where.copy ?? main;
    return ShownChange(
      file,
      base: old.text,
      document: WatchedFile.fixed('$folder/${file.path}', now.text!),
    );
  }

  Future<ShownChange> _readPicture(TaskChanges where, ChangedFile file) async {
    Future<Uint8List?> of(String? id) async {
      if (id == null) return null;
      final bytes = await _readText(where, id);
      if (bytes == null) throw const FileSystemException('git gave no picture');
      return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    }

    final Uint8List? old, now;
    try {
      old = await of(file.old);
      now = await of(file.now);
    } on Object {
      return ShownChange(file, gap: ChangeGap.unread);
    }
    if (math.max(old?.length ?? 0, now?.length ?? 0) > largestPicture) {
      return ShownChange(file, gap: ChangeGap.large);
    }
    return ShownChange(file, picture: (old: old, now: now));
  }

  Future<({String? text, ChangeGap? gap})> _textOf(
    TaskChanges where,
    String? id,
  ) async {
    if (id == null) return (text: '', gap: null);
    if (_texts.remove(id) case final known?) {
      _texts[id] = known;
      final (:text, :bytes) = known;
      if (bytes > largestText) return (text: null, gap: ChangeGap.large);
      return (text: text, gap: text == null ? ChangeGap.binary : null);
    }
    final List<int>? bytes;
    try {
      bytes = await _readText(where, id);
    } on Object {
      return (text: null, gap: ChangeGap.unread);
    }
    if (bytes == null) return (text: null, gap: ChangeGap.unread);
    if (bytes.length > largestText) return (text: null, gap: ChangeGap.large);
    final text = readTextBytes(bytes)?.text;
    if (!_texts.containsKey(id)) {
      _texts[id] = (text: text, bytes: bytes.length);
      _textsSize += text?.length ?? 0;
      while (_textsSize > largestText * 2 && _texts.length > 2) {
        _textsSize -= _texts.remove(_texts.keys.first)?.text?.length ?? 0;
      }
    }
    return (text: text, gap: text == null ? ChangeGap.binary : null);
  }

  /// The text of the blob [id] of the task's changes; null when it is gone,
  /// or is none. Throws nothing.
  Future<String?> textOf(String id) async => switch (_changes) {
    final where? => (await _textOf(where, id)).text,
    null => null,
  };

  /// The view of the open file told how many changes it has, and which one
  /// is at the top.
  void changesSeen(int count, int index) {
    if (_shown?.file.key != _file) return;
    final at = (count: count, index: index);
    if (_at == at) return;
    _at = at;
    _notify();
  }

  /// The view of the open file told the place at its top.
  void placed(int place) {
    if (_shown?.file.key != _file) return;
    _place = place;
    // Before its changes are found the text is not where they send it yet.
    if (!_reading && _at.count > 0) _change = null;
  }

  /// Whether there is a change after the one at the top, or before it, here
  /// or in another file.
  bool canStep({required bool forward}) =>
      _stepHere(forward: forward) != null || _fileBeside(forward) != null;

  int? _stepHere({required bool forward}) {
    final to = forward ? _at.index + 1 : _at.index - 1;
    return to < 0 || to >= _at.count ? null : to;
  }

  ChangedFile? _fileBeside(bool forward) {
    final files = _files ?? const [];
    final here = files.indexWhere((file) => file.key == _file);
    final to = here < 0 ? 0 : here + (forward ? 1 : -1);
    return to < 0 || to >= files.length ? null : files[to];
  }

  /// To the next change of the open file or the one before; past its last,
  /// to the next file's first, and before its first to the last of the file
  /// before.
  void step({required bool forward}) {
    if (_stepHere(forward: forward) case final to?) {
      _change = (index: to, number: ++_changeNumber);
      _notify();
      return;
    }
    if (_fileBeside(forward) case final file?) open(file, last: !forward);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_views > 0) {
      _views = 1;
      leave();
    }
    _disposed = true;
    _values?.removeListener(_limitMoved);
    list.dispose();
    super.dispose();
  }
}
