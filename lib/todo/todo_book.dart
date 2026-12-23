import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../project/folder_watcher.dart';
import 'todo_finder.dart';
import 'todo_ignore.dart';
import 'todo_merge.dart';
import 'todo_text.dart';

/// Where a [TodoDocument] stands with its file.
sealed class TodoState {
  const TodoState();
}

/// The file is being read for the first time.
final class TodoLoading extends TodoState {
  const TodoLoading();
}

/// The text is the file's, give or take the edits not yet written.
final class TodoReady extends TodoState {
  const TodoReady();
}

/// There is no file at the path, or it cannot be read.
final class TodoMissing extends TodoState {
  const TodoMissing();
}

/// The file is not UTF-8; it is neither shown nor written.
final class TodoNotUtf8 extends TodoState {
  const TodoNotUtf8();
}

/// The file was changed outside on the lines the owner is editing too.
///
/// Nothing is written until the owner chooses [TodoDocument.takeOutside] or
/// [TodoDocument.keepMine]; meanwhile the file keeps [outside] and the
/// document the owner's text.
final class TodoConflict extends TodoState {
  const TodoConflict(this.outside);

  /// The text of the file as changed outside.
  final String outside;
}

/// One task file, live: every view of the file shows the same document, so
/// what is typed in one is seen in the others before it is saved.
///
/// An edit is written [TodoBook]'s settle after the last one, or at once by
/// [flush]. The file is written in place, so that its inode, links and
/// permissions stay, and in the shape it was read: the byte order mark and the
/// line breaks it had.
///
/// The folder of the file is watched, since other editors save by renaming a
/// new file over the old one; for a file that is a link, the folder of the
/// file it leads to as well. A change from outside is read when nothing is
/// pending; when an edit is, the two are merged with the text last read or
/// written ([mergeTodo]), and if they touch the same lines the document turns
/// [TodoConflict]. The document's own writes are known by their bytes.
final class TodoDocument extends ChangeNotifier {
  TodoDocument._(this.path, this._settle, this._rewatch, this._watcher) {
    _name = todoBaseName(path);
    unawaited(_serially(_open));
  }

  /// A text of no file: as [path] says it is named, read already, never
  /// written nor followed. For a file as it once was, which a view draws as
  /// it draws one on the disk (task 452).
  TodoDocument.fixed(this.path, String text)
    : _settle = Duration.zero,
      _rewatch = Duration.zero,
      _watcher = FolderWatcher.shared {
    _name = todoBaseName(path);
    _text = text;
    _base = text;
    _state = const TodoReady();
    _closed = true;
  }

  /// The path of the file.
  final String path;

  final Duration _settle;

  /// The watcher of the document's folders.
  final FolderWatcher _watcher;

  /// How often a folder that is not watched is tried again.
  final Duration _rewatch;

  late final String _name;

  TodoState _state = const TodoLoading();

  /// Where the document stands with its file.
  TodoState get state => _state;

  String _text = '';

  /// The text being edited, without the byte order mark and, in a CRLF
  /// file, with `\n` line breaks.
  String get text => _text;

  /// The shape the file was last read in; it is written back in the same.
  TodoBytes _shape = const TodoBytes(bom: false, crlf: false, text: '');

  /// The text last read from the file or written to it: the common ancestor
  /// of an outside change and the owner's pending edit.
  String _base = '';

  /// The bytes last read from the file or written to it, or null if the file
  /// was not there. A change of the folder that leaves the file at these
  /// bytes is the document's own write, or no change at all.
  List<int>? _known;

  /// Whether [text] has an edit the file does not have yet.
  bool _dirty = false;

  String? _writeFailure;

  /// Whether the last write found the file's folder gone: the edit waits
  /// for it, and goes at the next event of the folder ([_reread]) or try
  /// at it ([_watchLater]).
  bool _folderWent = false;

  /// Why the last write did not go to a file that is there — read-only, a
  /// full disk — in the system's words; null once a write goes through. The
  /// document stays [TodoReady] meanwhile, and the edit waits in it.
  String? get writeFailure => _writeFailure;

  bool _closed = false;

  Timer? _timer;

  StreamSubscription<FolderEvent>? _watch;

  /// The file [path] leads to when it is a link, and the watch of its
  /// folder: a change made to that file by its own path is heard in its own
  /// folder only, never in the link's ([_followLink]).
  String? _target;
  StreamSubscription<FolderEvent>? _targetWatch;

  /// The next try at watching a folder that is gone.
  Timer? _rewatchTimer;

  /// Whether a re-read of the file is waiting its turn; folder events that
  /// come meanwhile are served by it.
  bool _rereadDue = false;

  /// How many reads of the file have been taken in, the first on open
  /// among them: a case that writes waits for the read its folder's event
  /// brings, instead of for a time it hopes is long enough.
  @visibleForTesting
  int get reads => _reads;
  int _reads = 0;

  /// The last of the reads and writes, which go one at a time: a read that
  /// came while a write was under way would see half of it.
  Future<void> _tail = Future.value();

  /// The text as [TodoBook.move] took it, and later as last handed on to
  /// [movedTo]; null unless the document has let go of its file for a move.
  String? _moved;

  TodoDocument? _successor;

  /// Whether a view follows the document: one [TodoBook] opened for a move
  /// alone stays the view's that took it while the move went on.
  bool get _followed => hasListeners;

  /// The document of the `TODO.md` this one's file was moved to, once it is
  /// written: what is still edited here goes there.
  TodoDocument? get movedTo => _successor;

  /// Sets the text to [text] and writes it after the settle.
  ///
  /// During a [TodoConflict] the text changes but nothing is written until
  /// the owner chooses. While the file is loading, missing or not UTF-8 there
  /// is nothing to edit, and the call is ignored.
  ///
  /// Once [TodoBook.move] has taken the file, an edit is handed on to
  /// [movedTo], as a change from the text moved, merged with what that
  /// document has; one made before it is there waits for it.
  void edit(String text) {
    if (_moved != null) return _editMoved(text);
    if (_closed) return;
    if (_state is! TodoReady && _state is! TodoConflict) return;
    if (text == _text) return;
    _done.add((before: _text, after: text));
    if (_done.length > _historyLength) _done.removeAt(0);
    _undone.clear();
    _put(text);
  }

  void _put(String text) {
    _text = text;
    _dirty = true;
    _schedule();
    notifyListeners();
  }

  /// The owner's edits ([edit]), the last one last, to be taken back
  /// ([undo]), and those taken back, to be put again ([redo]): the owner's
  /// word of 2026-10-30, «нужна отмена действий». Each is the text before it
  /// and after it.
  final _done = <({String before, String after})>[];
  final _undone = <({String before, String after})>[];

  static const _historyLength = 100;

  /// Whether there is an edit to take back now.
  bool get canUndo => _done.isNotEmpty && _state is TodoReady && _moved == null;

  /// Whether there is an edit taken back to put again now.
  bool get canRedo =>
      _undone.isNotEmpty && _state is TodoReady && _moved == null;

  /// Takes the last edit back. What changed in the file since, outside, it
  /// keeps: only the edit itself is taken back, merged with it
  /// ([mergeTodo]), by the owner's choice of 2026-10-30, «Отменить только
  /// моё». An edit whose lines were changed outside too cannot be taken back:
  /// it is forgotten, the text stays, and the answer is false.
  bool undo() {
    if (!canUndo) return false;
    final step = _done.removeLast();
    final back = _again(from: step.after, to: step.before);
    if (back == null) {
      notifyListeners();
      return false;
    }
    _undone.add(step);
    _put(back);
    return true;
  }

  /// Puts the last edit taken back ([undo]) again, as [undo] takes it back:
  /// merged with what changed outside since, and forgotten, with false for
  /// an answer, if its lines changed there too.
  bool redo() {
    if (!canRedo) return false;
    final step = _undone.removeLast();
    final again = _again(from: step.before, to: step.after);
    if (again == null) {
      notifyListeners();
      return false;
    }
    _done.add(step);
    _put(again);
    return true;
  }

  /// [text] with the change from [from] to [to] made in it; null if what
  /// changed since [from] meets it.
  String? _again({required String from, required String to}) =>
      _text == from ? to : mergeTodo(base: from, mine: to, theirs: _text);

  /// Ends a [TodoConflict] with the file's text: the owner's pending edit is
  /// dropped.
  void takeOutside() {
    if (_closed) return;
    if (_state case TodoConflict(:final outside)) {
      _timer?.cancel();
      _text = outside;
      _base = outside;
      _dirty = false;
      _state = const TodoReady();
      notifyListeners();
    }
  }

  /// Ends a [TodoConflict] with the owner's text, which is then written over
  /// the file's as an ordinary edit.
  void keepMine() {
    if (_closed) return;
    if (_state case TodoConflict(:final outside)) {
      _base = outside;
      _dirty = true;
      _state = const TodoReady();
      _schedule();
      notifyListeners();
    }
  }

  /// Writes the pending edit now, also over a file deleted since the edit.
  /// Writes nothing if there is none, in a [TodoConflict] or over a file that
  /// is not UTF-8.
  Future<void> flush() => _flush(last: false);

  /// Writes the pending edit and stops following the file.
  ///
  /// In a [TodoConflict] both sides are written, the conflicting lines
  /// between markers ([markTodoConflicts]): the owner can no longer choose,
  /// and neither side may be lost. The document stays as it is and takes no
  /// edits any more.
  Future<void> close() async {
    if (_closed) return;
    await _flush(last: true);
    _closed = true;
    _timer?.cancel();
    _rewatchTimer?.cancel();
    _unwatchTarget();
    final watch = _watch;
    _watch = null;
    await watch?.cancel();
  }

  /// Stops following the file at once and writes nothing; [close] writes the
  /// pending edit first. Its [TodoBook] closes and disposes it.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _closed = true;
    _timer?.cancel();
    _rewatchTimer?.cancel();
    _unwatchTarget();
    unawaited(_watch?.cancel());
    _watch = null;
    super.dispose();
  }

  bool _disposed = false;

  /// [flush], and with [last] a conflict too, as [close] writes it. A
  /// document moved away flushes the one it was moved to.
  Future<void> _flush({required bool last}) {
    if (_moved != null) {
      _handOn();
      return _successor?._flush(last: last) ?? Future.value();
    }
    _timer?.cancel();
    return _serially(() => _save(last: last));
  }

  void _schedule() {
    _timer?.cancel();
    if (_state is! TodoReady) return;
    _timer = Timer(_settle, () => unawaited(flush()));
  }

  /// Runs [step] after the reads and writes before it.
  Future<T> _serially<T>(Future<T> Function() step) {
    final done = _tail.then((_) => step());
    // The chain goes on past a failed step; the step's caller hears of it.
    _tail = done.then((_) {}, onError: (Object _, StackTrace _) {});
    return done;
  }

  /// Reads the file at once, and again once its folder's watch hears.
  ///
  /// The watch starts in the watcher's isolate, which asks `fseventsd` and
  /// waits for its answer, one watch after another: with `fseventsd` busy
  /// that took 0.1 to 5 s a folder and 15 s a project's tree on 2026-12-12,
  /// at a load of 140, and a file opened only after it showed nothing all
  /// that while. A change before the watch hears is not heard: the second
  /// read takes it, and takes in nothing when the file is as read.
  Future<void> _open() async {
    final watching = await _startWatch();
    await _reread();
    if (!watching) return;
    unawaited(_watcher.ready(todoParent(path)).then((_) => _rereadSoon()));
  }

  /// Watches the file's folder, or tries again in [_rewatch] if it is not
  /// there: on macOS a watch of a missing folder hears nothing ever, and
  /// says nothing of it either.
  Future<void> _watchFolder() async {
    if (!await _startWatch()) return;
    // The watch starts in the watcher's isolate: a change before that would
    // not be heard, and the read that follows would miss it.
    await _watcher.ready(todoParent(path));
  }

  /// Starts the watch of the file's folder, or tries again in [_rewatch] if
  /// it is not there; whether a watch was started now, which hears once
  /// [FolderWatcher.ready] says so.
  Future<bool> _startWatch() async {
    _rewatchTimer?.cancel();
    final folder = Directory(todoParent(path));
    if (!await folder.exists()) {
      _watchLater();
      return false;
    }
    if (_closed || _watch != null) return false;
    try {
      _watch = _watcher
          .watch(folder.path)
          .listen(
            _changed,
            onError: (Object _, StackTrace _) => _watchLost(),
            onDone: _watchLost,
          );
    } on FileSystemException {
      _watchLater();
      return false;
    }
    return true;
  }

  /// The watch ended: the folder went, which ends a watch on macOS, or the
  /// system stopped it. The file is read again, and the folder watched again
  /// once it is there.
  void _watchLost() {
    if (_closed) return;
    unawaited(_watch?.cancel());
    _watch = null;
    _rereadSoon();
    _watchLater();
  }

  /// Tries the folder again in [_rewatch]. Once it is watched, the file is
  /// read again for what changed meanwhile, and an edit that waited for the
  /// folder goes to it: [flush] reads the file first.
  void _watchLater() {
    if (_closed) return;
    _rewatchTimer?.cancel();
    _rewatchTimer = Timer(
      _rewatch,
      () => unawaited(
        _watchFolder().then((_) {
          if (_closed || _watch == null) return;
          if (!_dirty) return _rereadSoon();
          // An edit whose write found the folder gone waits for it without
          // a try that cannot go, which would show the document ready and
          // missing again at every one: a link's folder stands while the
          // folder it leads to is gone (codex review of task 210, round 3).
          if (_folderWent && !_placeThere()) return _watchLater();
          unawaited(flush());
        }),
      ),
    );
  }

  /// Whether the folder the file is written into is there: the folder of
  /// the file a link at [path] leads to, or [path]'s own.
  bool _placeThere() {
    var place = path;
    try {
      if (FileSystemEntity.isLinkSync(path)) {
        final target = Link(path).targetSync();
        place = target.startsWith('/') ? target : '${todoParent(path)}/$target';
      }
    } on FileSystemException {
      return false;
    }
    return Directory(todoParent(place)).existsSync();
  }

  /// Something changed in the folder.
  void _changed(FolderEvent event) {
    if (_closed) return;
    final destination = event.destination;
    final ours =
        todoBaseName(event.path) == _name ||
        (destination != null && todoBaseName(destination) == _name) ||
        (_target != null && (event.path == _target || destination == _target));
    if (ours) _rereadSoon();
  }

  /// Watches the folder of the file [path] leads to while it is a link, the
  /// new one's once it leads elsewhere; a link that leads nowhere is tried
  /// again in [_rewatch], as a folder that is not there.
  void _followLink() {
    if (_closed) return;
    String? target;
    try {
      if (FileSystemEntity.isLinkSync(path)) {
        target = File(path).resolveSymbolicLinksSync();
      }
    } on FileSystemException {
      _unwatchTarget();
      _watchLater();
      return;
    }
    if (target == _target) return;
    _unwatchTarget();
    if (target == null) return;
    _target = target;
    try {
      _targetWatch = _watcher
          .watch(todoParent(target))
          .listen(
            _changed,
            onError: (Object _, StackTrace _) => _targetLost(),
            onDone: _targetLost,
          );
    } on FileSystemException {
      _unwatchTarget();
      _watchLater();
    }
  }

  /// The watch of the linked file's folder ended: the file is read again,
  /// which follows the link anew.
  void _targetLost() {
    if (_closed) return;
    _unwatchTarget();
    _rereadSoon();
  }

  void _unwatchTarget() {
    unawaited(_targetWatch?.cancel());
    _targetWatch = null;
    _target = null;
  }

  /// Reads the file again in its turn, unless a re-read waits already.
  void _rereadSoon() {
    if (_closed || _rereadDue) return;
    _rereadDue = true;
    unawaited(
      _serially(() {
        _rereadDue = false;
        return _reread();
      }),
    );
  }

  /// Reads the file and takes in what changed in it.
  Future<void> _reread() async {
    _followLink();
    final bytes = await _read();
    if (_closed) return;
    // A long file's text, a log's, is decoded away from the window: 18 MB
    // held it half a second, and a log is read again as it grows.
    TodoBytes? read;
    var decoded = false;
    if (bytes != null &&
        bytes.length >= _decodeAwayFrom &&
        (_state is TodoLoading || !_sameBytes(bytes, _known))) {
      read = await Isolate.run(() => readTodoBytes(bytes));
      decoded = true;
      if (_closed) return;
    }
    final taken = _take(bytes, read: read, decoded: decoded);
    _reads++;
    // An edit the file has already waits for no folder.
    if (!_dirty) _folderWent = false;
    // A merge goes to the file at once: the file has the outside change, the
    // window both. So does an edit a write failed on: what changed in the
    // folder may be what let it through, a file made writable again, or the
    // folder made again. A folder deleted and made again between two looks
    // of the watcher's backstop does not end the watch, as an event of its
    // going would: the backstop tells the file gone from it, and the edit
    // goes then (codex review of task 210, round 1).
    if (taken ||
        ((_writeFailure != null || (_folderWent && _placeThere())) && _dirty)) {
      unawaited(flush());
    }
  }

  /// The bytes of the file, or null if there is none or it cannot be read.
  ///
  /// A file that had words and reads empty is read again a few times first:
  /// `>` in a shell and `File.writeAsString` cut a file to nothing before
  /// they write it, and taken at that moment it reads as every line deleted,
  /// in conflict with the pending edit. Emptied for good, it reads empty once
  /// [_emptyRereads] pauses have passed.
  ///
  /// So is a read whose bytes are not as many as the file holds once it is
  /// over. `File.readAsBytes` asks the length first and reads that many
  /// bytes: a file written over in between reads cut at the old length, and
  /// a re-read the folder told of late did so beside a write on 2026-11-15,
  /// `- [ ] theirs\n- [` taken as the outside side of a conflict.
  Future<List<int>?> _read() async {
    for (var tries = 0; ; tries++) {
      final List<int> bytes;
      final int size;
      try {
        bytes = await File(path).readAsBytes();
        await afterRead?.call();
        size = (await File(path).stat()).size;
      } on FileSystemException {
        return null;
      }
      final known = _known;
      final emptied = bytes.isEmpty && known != null && known.isNotEmpty;
      if (!emptied && bytes.length == size) return bytes;
      if (tries == _emptyRereads || _closed) return bytes;
      await Future<void>.delayed(_emptyPause);
    }
  }

  /// Called once a read has the file's bytes and before it checks them
  /// against the file: what a case does to the file in that moment.
  @visibleForTesting
  FutureOr<void> Function()? afterRead;

  static const _emptyRereads = 5;
  static const _emptyPause = Duration(milliseconds: 20);

  /// From how many bytes a file read again is decoded in an isolate.
  static const _decodeAwayFrom = 256 * 1024;

  /// Takes in the file's [bytes]: its own last read or write again is
  /// nothing; otherwise the outside text is read or merged with the pending
  /// edit. Returns whether it merged, so that the merge is to be written.
  /// With [decoded], [read] is [bytes] decoded already ([readTodoBytes]),
  /// null when they are not UTF-8.
  bool _take(List<int>? bytes, {TodoBytes? read, bool decoded = false}) {
    final wasLoading = _state is TodoLoading;
    if (!wasLoading && _sameBytes(bytes, _known)) return false;
    _known = bytes;
    if (bytes == null) {
      _set(const TodoMissing());
      return false;
    }
    if (!decoded) read = readTodoBytes(bytes);
    if (read == null) {
      _set(const TodoNotUtf8());
      return false;
    }
    _shape = read;
    if (!_dirty) {
      _text = read.text;
      _base = read.text;
      _state = const TodoReady();
      notifyListeners();
      return false;
    }
    final merged = mergeTodo(base: _base, mine: _text, theirs: read.text);
    if (merged == null) {
      _timer?.cancel();
      _set(TodoConflict(read.text));
      return false;
    }
    _text = merged;
    _base = read.text;
    _dirty = merged != read.text;
    _state = const TodoReady();
    notifyListeners();
    return _dirty;
  }

  /// Writes the pending edit if the file is still what the document last
  /// saw. If it is not, the change is taken in first, as if its folder event
  /// had already come, and a clean merge is written in the same step: when
  /// [flush] returns, the edit is on disk or the document is in a conflict.
  ///
  /// A file deleted while an edit was pending is written again with the
  /// edit: the owner's text outlives the file. Without an edit a deleted file
  /// stays deleted.
  ///
  /// With [last], a conflict is written too, both sides between markers, and
  /// the document then shows what it wrote.
  ///
  /// A known residual risk: there is no lock on the file, so an outside write
  /// that lands in the milliseconds between the last read and the in-place
  /// write is overwritten.
  Future<void> _save({required bool last}) async {
    if (_closed || !_dirty || !_writable(last)) return;
    // Until the file holds still between two reads, but not for ever: a file
    // something rewrites without a pause would hold every later read, write
    // and close of the document behind this one. Past the limit the edit
    // waits for another settle; on the [last] write it goes over what was
    // last read, which it has merged in.
    for (var reads = 0; ; reads++) {
      final now = await _read();
      if (_closed) return;
      if (_sameBytes(now, _known)) break;
      _take(now);
      if (!_dirty || !_writable(last)) return;
      if (reads + 1 < _stillReads) continue;
      if (last) break;
      _schedule();
      return;
    }
    switch (_state) {
      case TodoMissing():
        _set(const TodoReady());
      case TodoConflict(:final outside):
        _text = markTodoConflicts(
          base: _base,
          mine: _text,
          theirs: outside,
          mineLabel: 'Saqlume',
          theirsLabel: _name,
        );
        _set(const TodoReady());
      default:
    }
    final bytes = writeTodoBytes(_shape, _text);
    final base = _base;
    final known = _known;
    // Set before the write, so that an edit typed during it is pending again.
    _known = bytes;
    _base = _text;
    _dirty = false;
    try {
      await File(path).writeAsBytes(bytes, flush: true);
    } on FileSystemException catch (error) {
      // The edit is still pending.
      _base = base;
      _dirty = true;
      if (error.osError?.errorCode == _noSuchFile) {
        // The folder went away under the write.
        _known = null;
        _folderWent = true;
        if (!_closed) _set(const TodoMissing());
        // And again in [_rewatch]: the folder may come back before the
        // watcher's backstop looks, and its event may be lost (codex review
        // of task 210, round 2).
        _watchLater();
        return;
      }
      // The file is there and was not written: it is still what was last
      // known of it, and a write cut short shows as a change from outside.
      _known = known;
      if (!_closed) {
        _writeFailure = error.osError?.message ?? error.message;
        notifyListeners();
      }
      return;
    }
    _folderWent = false;
    if (_writeFailure != null) {
      _writeFailure = null;
      notifyListeners();
    }
  }

  /// ENOENT.
  static const _noSuchFile = 2;

  /// How many reads a write waits for the file to hold still.
  static const _stillReads = 50;

  /// Whether a pending edit may go to the file: the file is the one last
  /// seen, or it is gone and the edit is all that is left of it, or, on the
  /// [last] write, it conflicts with the edit.
  bool _writable(bool last) =>
      _state is TodoReady ||
      _state is TodoMissing ||
      (last && _state is TodoConflict);

  void _set(TodoState state) {
    _state = state;
    notifyListeners();
  }

  /// Lets go of the file for [TodoBook.move]: the pending edit written, and
  /// an outside change taken in and written with it, until the file holds
  /// still between a write and a read; then the document writes nothing
  /// more and no longer watches its folder.
  ///
  /// The text returned is the one in the bytes returned, the file's own as
  /// last read or written. An edit typed during the last write or read is
  /// not in it: it waits here, as every later edit does, and goes to the
  /// document the file is moved to ([_handOn]), or back to the file if the
  /// move fails ([_resume]).
  ///
  /// Null, and the document goes on as it was, if the file is not
  /// [TodoReady]: in a conflict, gone, not UTF-8, or the write failed.
  Future<({TodoBytes shape, String text, List<int> bytes})?> _letGo() =>
      _serially(() async {
        if (_closed) return null;
        // A file that never holds still is not moved.
        for (var rounds = 0; ; rounds++) {
          if (rounds == _stillReads) return null;
          await _save(last: false);
          // A write that failed leaves the edit pending: let go now, and it
          // would be lost.
          if (_closed || _state is! TodoReady || _writeFailure != null) {
            return null;
          }
          final now = await _read();
          if (_closed) return null;
          if (_sameBytes(now, _known)) break;
          _take(now);
        }
        final bytes = _known;
        if (_state is! TodoReady || bytes == null) return null;
        _closed = true;
        _moved = _base;
        _dirty = false;
        _timer?.cancel();
        _rewatchTimer?.cancel();
        _unwatchTarget();
        final watch = _watch;
        _watch = null;
        unawaited(watch?.cancel());
        return (shape: _shape, text: _base, bytes: bytes);
      });

  /// An edit after [_letGo]: shown here, and handed on.
  void _editMoved(String text) {
    if (_disposed || text == _text) return;
    _text = text;
    notifyListeners();
    _handOn();
  }

  /// Hands what changed here since the text moved on to [next], from now on
  /// [movedTo], or to [movedTo] already set: as a change of the moved text,
  /// its tasks filled as the move did, merged with what the
  /// other document has. Lines changed on both sides are written between
  /// conflict markers, so that neither side is lost.
  void _handOn([TodoDocument? next]) {
    if (next != null) _successor = next;
    final successor = _successor;
    final moved = _moved;
    if (successor == null || moved == null || _text == moved) return;
    // Not editable yet: the change waits here, for the next edit or flush.
    if (successor.state is! TodoReady && successor.state is! TodoConflict) {
      return;
    }
    final base = formatTodo(moved);
    final mine = formatTodo(_text);
    final theirs = successor.text;
    _moved = _text;
    successor.edit(
      mergeTodo(base: base, mine: mine, theirs: theirs) ??
          markTodoConflicts(
            base: base,
            mine: mine,
            theirs: theirs,
            mineLabel: 'Saqlume',
            theirsLabel: successor._name,
          ),
    );
  }

  /// A move that did not happen: the document follows its file again, and
  /// what was edited meanwhile is pending.
  void _resume() {
    final moved = _moved;
    if (moved == null || _disposed) return;
    _moved = null;
    _closed = false;
    _watchFolder();
    if (_text != moved) {
      _dirty = true;
      _schedule();
    }
    _rereadSoon();
    notifyListeners();
  }

  /// Tells the views that the document is no longer the book's, so that
  /// they open its path afresh.
  void _letBe() {
    if (!_disposed) notifyListeners();
  }
}

/// The name of a project's own task file, in its root.
const todoFileName = 'TODO.md';

/// The path of [project]'s own task file, [todoFileName] in its root.
String todoFileOf(String project) => '$project/$todoFileName';

/// What [TodoBook.move] did.
enum TodoMoved {
  /// The text is in the project's `TODO.md`, and the old file is gone.
  moved,

  /// The text is in `TODO.md`, but the old file could not be deleted.
  keptBoth,

  /// Nothing moved: the old file is as it was.
  notMoved,
}

/// Why a move to `TODO.md` did not go all the way.
enum TodoMoveTrouble {
  /// `TODO.md` was written, but the old file was not deleted: it could not
  /// be, could not be read again, or `TODO.md` did not keep what was
  /// written.
  notDeleted,

  /// `TODO.md` has the text, but the old file changed meanwhile, and was
  /// kept.
  changed,

  /// A `TODO.md` stands in the project's root already: nothing moved.
  taken,

  /// Nothing moved: the file is not there any more, or the project's folder
  /// with it.
  gone,

  /// Nothing moved: the file could not be read as text, or `TODO.md`
  /// could not be written, or the file is not the project's to move.
  failed,
}

/// What the views say after a move of [from] that did not go all the way.
final class TodoMoveNote {
  const TodoMoveNote({required this.from, required this.trouble});

  /// The file that was to be moved.
  final String from;

  final TodoMoveTrouble trouble;

  /// Whether `TODO.md` has the text, and [from] stays beside it.
  bool get written =>
      trouble == TodoMoveTrouble.notDeleted ||
      trouble == TodoMoveTrouble.changed;
}

/// Why [TodoBook] may not move a file.
enum _Refusal {
  /// Nothing to say: a move is under way, a conflict says it, or the file is
  /// `TODO.md` already.
  quietly,

  /// A `TODO.md` stands in the root as another file.
  taken,

  /// The file is not the project's alone, or not in it.
  elsewhere,

  /// The file is not there, nor perhaps its folder: nothing to move.
  gone,
}

/// What the disk says against moving [from] to [project]'s `TODO.md`: a
/// `TODO.md` in the root that is another file, a folder of [from] that
/// lies outside the project once its links are followed, or a folder on
/// the way from the project's root to [from] that is a git repository of
/// its own, a project of its own. Null when nothing.
_Refusal? _diskRefusal(String project, String from) {
  // Said as gone, not as a move that failed: the views say so of a file
  // that is not there.
  if (FileSystemEntity.typeSync(from, followLinks: false) ==
      FileSystemEntityType.notFound) {
    return _Refusal.gone;
  }
  // A linked folder would have the move delete a file outside; a linked
  // file is the project's, and only the link would go.
  try {
    final root = Directory(project).resolveSymbolicLinksSync();
    final folder = Directory(todoParent(from)).resolveSymbolicLinksSync();
    if (folder != root && !folder.startsWith('$root/')) {
      return _Refusal.elsewhere;
    }
  } on FileSystemException {
    return _Refusal.elsewhere;
  }
  for (
    var folder = todoParent(from);
    folder != project && folder.startsWith('$project/');
    folder = todoParent(folder)
  ) {
    if (FileSystemEntity.typeSync('$folder/.git', followLinks: false) !=
        FileSystemEntityType.notFound) {
      return _Refusal.elsewhere;
    }
  }
  final to = todoFileOf(project);
  if (_caseOnly(from, to)) return null;
  return FileSystemEntity.typeSync(to, followLinks: false) ==
          FileSystemEntityType.notFound
      ? null
      : _Refusal.taken;
}

/// Whether the disk lets [from] be moved to [project]'s `TODO.md`: no other
/// `TODO.md` stands in the root and [from] is not in a repository of its
/// own inside the project. Reads the disk; [TodoBook.mayMove] does not.
bool todoMoveFree(String project, String from) =>
    _diskRefusal(project, from) == null;

/// What the offer of a project shows: the task files found in it
/// ([findTodoFiles]) and those of them the disk lets be moved to its
/// `TODO.md` ([todoMoveFree]).
typedef TodoFound = ({List<String> files, Set<String> free});

/// Looks for what the offer of a project shows ([TodoFound]).
typedef TodoFinder = Future<TodoFound> Function(String project);

/// [findTodoNow] on an isolate of its own: a project on a slow or network
/// disk holds up that isolate and not the window's.
Future<TodoFound> findTodoApart(String project) =>
    Isolate.run(() => findTodoNow(project));

/// What the offer of [project] shows, read from the disk here and now.
TodoFound findTodoNow(String project) {
  final files = findTodoFiles(project);
  return (
    files: files,
    free: {
      for (final path in files)
        if (todoMoveFree(project, path)) path,
    },
  );
}

/// Whether [from] is [to] on a disk that ignores case: in one folder, with
/// names that differ in case alone, and the same file.
bool _caseOnly(String from, String to) {
  if (todoParent(from).toLowerCase() != todoParent(to).toLowerCase() ||
      todoBaseName(from).toLowerCase() != todoBaseName(to).toLowerCase()) {
    return false;
  }
  try {
    return FileSystemEntity.identicalSync(from, to);
  } on FileSystemException {
    return false;
  }
}

/// Takes [task] to a session, saying whether it took it: a console takes
/// every task, a codex only with its composer on the screen. The row of a
/// task not taken wears no sign of a send (`TodoRows.onSend`). With [send]
/// Enter follows; without it the task is only put into the prompt, after
/// what was put there before: a Command-click on the row's ▶. A task taken
/// may still never go — the owner went to the list of conversations or
/// answered a dialog before it was typed: [onDropped] says so then, once.
typedef TodoSend = bool Function(
  String task, {
  required bool send,
  void Function()? onDropped,
});

/// The task files the window has open, one [TodoDocument] per path, and the
/// project of the session the centre shows.
final class TodoBook extends ChangeNotifier {
  /// [settle] is how long after the last edit a document writes it;
  /// [rewatch], how often a document tries again at watching a folder that
  /// is gone. [ignore] is the window's git of the files; by default one
  /// that asks nothing. [watcher] watches the files' folders, the window's
  /// own by default.
  TodoBook({
    this._settle = const Duration(milliseconds: 500),
    this._rewatch = const Duration(seconds: 2),
    TodoFinder finder = findTodoApart,
    TodoIgnore? ignore,
    FolderWatcher? watcher,
  }) : find = finder,
       ignore = ignore ?? TodoIgnore.off(),
       _watcher = watcher ?? FolderWatcher.shared;

  final Duration _settle;
  final Duration _rewatch;
  final FolderWatcher _watcher;

  /// Looks for the task files of a project, for its offer: off the window's
  /// isolate, as a project's folder can be on a network disk.
  final TodoFinder find;

  /// Whether a file is one git neither keeps nor ignores, for the offer to
  /// put it in `.gitignore`. The book disposes it.
  final TodoIgnore ignore;

  final _documents = <String, TodoDocument>{};

  String? _shown;
  String? _shownFolder;
  String? _shownJob;
  TodoSend? _send;

  /// The projects whose file is being moved to `TODO.md`.
  final _moving = <String>{};

  final _notes = <String, TodoMoveNote>{};

  /// The document of the file at [path]: the same one for every caller, and
  /// a new one once that was closed past the book. One that let go of its
  /// file for a move is still the one: it hands its edits on.
  ///
  /// Throws a [StateError] once the book is disposed.
  TodoDocument open(String path) {
    if (_disposed) throw StateError('TodoBook.open after dispose: $path');
    _kept.add(path);
    return _document(path);
  }

  /// The document of the file at [path] for a reader that lets go of it
  /// with [release]: the markdown view's. Once the last hold is let go, and
  /// no one [open]ed it, the book stops following the file; a hold after
  /// that has a new document.
  ///
  /// Throws a [StateError] once the book is disposed.
  TodoDocument hold(String path) {
    if (_disposed) throw StateError('TodoBook.hold after dispose: $path');
    _holds.update(path, (holds) => holds + 1, ifAbsent: () => 1);
    return _document(path);
  }

  /// Lets go of a [hold] of [path]. A document held only, never edited,
  /// has nothing to write: it is disposed.
  void release(String path) {
    final holds = _holds[path];
    if (holds == null) return;
    if (holds > 1) {
      _holds[path] = holds - 1;
      return;
    }
    _holds.remove(path);
    if (_disposed || _kept.contains(path)) return;
    _documents.remove(path)?.dispose();
  }

  /// The holds of each path, and the paths [open]ed: those are followed
  /// until the book is disposed.
  final _holds = <String, int>{};
  final _kept = <String>{};

  TodoDocument _document(String path) {
    final known = _documents[path];
    if (known != null && (!known._closed || known._moved != null)) {
      return known;
    }
    known?.dispose();
    return _documents[path] = TodoDocument._(path, _settle, _rewatch, _watcher);
  }

  bool _disposed = false;

  /// Records that the centre shows a console of an agent's job in
  /// [project], whose session [send] takes a task to; null when it shows no
  /// such console. The panel's block follows only the open session: the
  /// owner's word of 2026-10-30, «ToDo должен показывать только из открытой
  /// сессии».
  ///
  /// [folder] is the console's own, which may be a worktree of [project],
  /// and [job] its background job of Claude Code: the Git block follows the
  /// checkout the session is in. See
  /// `docs/records/2026-11-06-git-block-design.md`.
  void showProject(
    String? project, {
    String? folder,
    String? job,
    TodoSend? send,
  }) {
    if (project == null) {
      send = null;
      folder = null;
      job = null;
    }
    if (_shown == project &&
        _shownFolder == folder &&
        _shownJob == job &&
        _send == send) {
      return;
    }
    _shown = project;
    _shownFolder = folder;
    _shownJob = job;
    _send = send;
    notifyListeners();
  }

  /// The project of the console the centre shows.
  String? get shownProject => _shown;

  /// The folder of the console the centre shows, as the console read it:
  /// where the session started, or the folder of the conversation shown.
  String? get shownFolder => _shownFolder;

  /// The background job of Claude Code the console the centre shows
  /// attaches to; null for codex.
  String? get shownJob => _shownJob;

  /// Takes a task to the session of [shownProject], as `TodoRows.onSend`.
  TodoSend? get shownSend => _send;

  /// What the book has against moving [from] to [project]'s `TODO.md`,
  /// without reading the disk: a move of the project under way, a
  /// [TodoConflict] in [from]'s document, [from] being `TODO.md` already or
  /// outside the project, or [from] being kept by another project of
  /// [kept] (the window's `todoFiles`) or lying in one nested in [project].
  _Refusal? _refusal(String project, String from, Map<String, String?> kept) {
    if (_disposed || _moving.contains(project)) return _Refusal.quietly;
    if (_documents[from]?.state is TodoConflict) return _Refusal.quietly;
    if (from == todoFileOf(project)) return _Refusal.quietly;
    if (!from.startsWith('$project/')) return _Refusal.elsewhere;
    for (final MapEntry(key: other, value: file) in kept.entries) {
      if (other == project) continue;
      if (file == from) return _Refusal.elsewhere;
      if (other.startsWith('$project/') && from.startsWith('$other/')) {
        return _Refusal.elsewhere;
      }
    }
    return null;
  }

  /// Whether the book lets [from] be moved to [project]'s own task file
  /// ([todoFileOf]) now, without reading the disk ([todoMoveFree] does): no
  /// move of the project is under way, [from]'s document, if open, is not
  /// in a [TodoConflict], and [from] lies in [project], is not its
  /// `TODO.md` already, and is neither kept by another project of [kept] —
  /// the window's `todoFiles` — nor in one of them nested in [project].
  bool mayMove(
    String project,
    String from, {
    required Map<String, String?> kept,
  }) => _refusal(project, from, kept) == null;

  /// [mayMove] and [todoMoveFree].
  bool canMove(
    String project,
    String from, {
    required Map<String, String?> kept,
  }) => mayMove(project, from, kept: kept) && todoMoveFree(project, from);

  /// Moves the task file [from] to [project]'s own `TODO.md`, its tasks
  /// filled to [todoWidth] ([formatTodo]), in the shape it had: its byte
  /// order mark and line breaks.
  ///
  /// The pending edits go to [from] first, until the file holds still. Then
  /// `TODO.md` is written, its document read, and only then [onWritten] is
  /// told its path and [from] is deleted: no failure loses the text. A root
  /// `todo.md` that is `TODO.md` on a disk that ignores case is renamed, and
  /// its tasks filled afterwards, as an edit of the renamed file. A
  /// [from] changed from outside since it was taken, or that cannot be read
  /// again, is not deleted, nor is any [from] while `TODO.md` is not known to
  /// hold the text: its document not [TodoReady] once the edits handed on
  /// are written, or the file no longer the bytes it read or wrote.
  ///
  /// The document of [from] lets go of the file and writes nothing to it
  /// any more, so that the deletion does not bring the file back. What is
  /// edited in it meanwhile goes to `TODO.md`'s document
  /// ([TodoDocument.movedTo]); if nothing moves, it follows its file again
  /// with those edits pending. A `TODO.md` gone or not UTF-8 by the time its
  /// document reads it moves nothing either.
  ///
  /// Nothing moves while [canMove] says no, or once [from] turns out to be
  /// in a conflict, gone or not UTF-8. A move that did not go all the way,
  /// or was refused, leaves a [moveNote] for the project, unless a move is
  /// under way already or the views show why: a conflict.
  Future<TodoMoved> move({
    required String project,
    required String from,
    required Map<String, String?> kept,
    required ValueChanged<String> onWritten,
  }) async {
    final refusal =
        _refusal(project, from, kept) ?? _diskRefusal(project, from);
    if (refusal != null) {
      final trouble = switch (refusal) {
        _Refusal.quietly => null,
        _Refusal.taken => TodoMoveTrouble.taken,
        _Refusal.elsewhere => TodoMoveTrouble.failed,
        _Refusal.gone => TodoMoveTrouble.gone,
      };
      if (trouble != null) {
        _note(project, TodoMoveNote(from: from, trouble: trouble));
      }
      return TodoMoved.notMoved;
    }
    final to = todoFileOf(project);
    final caseOnly = _caseOnly(from, to);
    _moving.add(project);
    _notes.remove(project);
    notifyListeners();
    final run = _move(project, from, to, caseOnly, onWritten);
    final ended = run.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _moves.add(ended);
    try {
      return await run;
    } finally {
      _moves.remove(ended);
      _moving.remove(project);
      if (!_disposed) notifyListeners();
    }
  }

  Future<TodoMoved> _move(
    String project,
    String from,
    String to,
    bool caseOnly,
    ValueChanged<String> onWritten,
  ) async {
    void note(TodoMoveTrouble trouble) =>
        _note(project, TodoMoveNote(from: from, trouble: trouble));
    final opened = _documents.containsKey(from);
    final document = open(from);
    final letGo = await document._letGo();
    if (letGo == null) {
      final conflict = document.state is TodoConflict;
      // Opened for the move alone, and no view took it meanwhile.
      if (!opened &&
          !document._followed &&
          identical(_documents[from], document)) {
        _documents.remove(from);
        document.dispose();
      }
      if (!conflict) {
        note(
          document.state is TodoMissing
              ? TodoMoveTrouble.gone
              : TodoMoveTrouble.failed,
        );
      }
      return TodoMoved.notMoved;
    }
    try {
      if (caseOnly) {
        // One step that cannot be half done; the tasks are made after it.
        await File(from).rename(to);
      } else {
        final bytes = writeTodoBytes(letGo.shape, formatTodo(letGo.text));
        // Exclusive: a TODO.md that came meanwhile is not written over.
        final file = await File(to).create(exclusive: true);
        try {
          await file.writeAsBytes(bytes, flush: true);
        } on FileSystemException {
          await file.delete().then<void>((_) {}, onError: (Object _) {});
          rethrow;
        }
      }
    } on FileSystemException {
      document._resume();
      note(TodoMoveTrouble.failed);
      return TodoMoved.notMoved;
    }
    await afterMoveWrite?.call();
    // The window is going away and would not remember the new path: what
    // is on the disk stays, the text in each file.
    if (_disposed) return TodoMoved.keptBoth;
    final openedTo = _documents.containsKey(to);
    final next = open(to).._rereadSoon();
    await next._serially(() async {});
    if (_disposed) return TodoMoved.keptBoth;
    // Gone or not UTF-8 the moment it was written: what was typed since the
    // file was taken has nowhere to go there. The old file still holds what
    // was taken, so the move is undone, and the edits go to it.
    if (next.state is! TodoReady && next.state is! TodoConflict) {
      if (!openedTo && !next._followed && identical(_documents[to], next)) {
        _documents.remove(to);
        next.dispose();
      }
      document._resume();
      note(TodoMoveTrouble.failed);
      return TodoMoved.notMoved;
    }
    if (caseOnly) next.edit(formatTodo(next.text));
    document._handOn(next);
    onWritten(to);
    _forget(from, document);
    await next.flush();
    if (caseOnly) return TodoMoved.moved;
    // The old file goes only once TODO.md is known to hold the text: its
    // document read it and wrote what was handed on, and the disk still
    // has those bytes. Gone or written over meanwhile, the old file is all
    // that is left.
    final held = await next._serially(
      () async =>
          next.state is TodoReady &&
          _sameBytes(await next._read(), next._known),
    );
    if (!held) {
      note(TodoMoveTrouble.notDeleted);
      return TodoMoved.keptBoth;
    }
    // An outside write since the file was taken would go unseen with it.
    final now = await File(from)
        .readAsBytes()
        .then<List<int>?>((bytes) => bytes, onError: (Object _) => null);
    if (now == null) {
      // Gone already, or there and unreadable: then it is kept.
      if (!File(from).existsSync()) return TodoMoved.moved;
      note(TodoMoveTrouble.notDeleted);
      return TodoMoved.keptBoth;
    }
    if (!_sameBytes(now, letGo.bytes)) {
      note(TodoMoveTrouble.changed);
      return TodoMoved.keptBoth;
    }
    try {
      await File(from).delete();
    } on FileSystemException {
      note(TodoMoveTrouble.notDeleted);
      return TodoMoved.keptBoth;
    }
    return TodoMoved.moved;
  }

  /// [document] of [from] is the book's no longer: whoever opens the path
  /// next gets a new one.
  ///
  /// It is not disposed: a view still on it until its next build hands an
  /// edit on through it ([TodoDocument._editMoved]). Having let go of the
  /// file, it has no watch or timer left, and nothing else keeps it.
  void _forget(String from, TodoDocument document) {
    if (identical(_documents[from], document)) _documents.remove(from);
    document._letBe();
  }

  void _note(String project, TodoMoveNote note) {
    if (_disposed) return;
    _notes[project] = note;
    notifyListeners();
  }

  /// What the last move of [project]'s file left to say, if it did not go
  /// all the way.
  TodoMoveNote? moveNote(String project) => _notes[project];

  /// The owner has seen [moveNote] of [project].
  void forgetMoveNote(String project) {
    if (_notes.remove(project) != null && !_disposed) notifyListeners();
  }

  /// Called once a move has written `TODO.md` and before its document reads
  /// it: what a case does to the file in that moment.
  @visibleForTesting
  FutureOr<void> Function()? afterMoveWrite;

  /// The moves under way ([move]), each ending once it ended either way.
  final _moves = <Future<void>>{};

  /// Writes the pending edits of every document, as the window quits.
  ///
  /// Unlike [TodoDocument.flush], a conflict is written too, both sides
  /// between markers as [TodoDocument.close] writes it; the document then
  /// shows the markers and is [TodoReady].
  ///
  /// A move under way is waited for: what was typed since it took the file
  /// waits in the old document until `TODO.md` is written and read, and goes
  /// there after it. The other documents are written first, so that a move
  /// slow to end costs them nothing.
  Future<void> flushAll() async {
    Future<void> flushDocuments() async {
      for (final document in [..._documents.values]) {
        await document._flush(last: true);
      }
    }

    await flushDocuments();
    if (_moves.isEmpty) return;
    await Future.wait([..._moves]);
    await flushDocuments();
  }

  /// Writes the pending edits and closes every document.
  @override
  Future<void> dispose() async {
    _disposed = true;
    final documents = [..._documents.values];
    _documents.clear();
    ignore.dispose();
    super.dispose();
    for (final document in documents) {
      await document.close();
      document.dispose();
    }
  }
}

bool _sameBytes(List<int>? a, List<int>? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
