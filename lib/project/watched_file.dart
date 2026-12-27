import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../shared/path_names.dart';
import 'folder_watcher.dart';
import 'text_bytes.dart';

/// Where a [WatchedFile] stands with its file.
enum WatchedFileState {
  /// The file is being read for the first time.
  loading,

  /// The text is the file's.
  ready,

  /// There is no file at the path, or it cannot be read.
  missing,

  /// The file is not UTF-8, and is not shown.
  notUtf8,
}

/// The text of one file as it is on the disk, followed: every view of the
/// file shows the same one. It is never written.
///
/// The folder of the file is watched, since editors save by renaming a new
/// file over the old one; for a file that is a link, the folder of the file
/// it leads to as well.
final class WatchedFile extends ChangeNotifier {
  WatchedFile._(this.path, this._rewatch, this._watcher)
    : _name = pathBaseName(path) {
    unawaited(_serially(_open));
  }

  /// A text of no file: as [path] says it is named, read already, never
  /// followed. For a file as it once was, which a view draws as it draws
  /// one on the disk (task 452).
  WatchedFile.fixed(this.path, this._text)
    : _name = pathBaseName(path),
      _rewatch = Duration.zero,
      _watcher = FolderWatcher.shared,
      _state = WatchedFileState.ready,
      _closed = true;

  /// The path of the file.
  final String path;

  final String _name;

  /// The watcher of the file's folders.
  final FolderWatcher _watcher;

  /// How often a folder that is not watched is tried again.
  final Duration _rewatch;

  /// Where the text stands with the file.
  WatchedFileState get state => _state;
  WatchedFileState _state = WatchedFileState.loading;

  /// The text last read, without the byte order mark and, in a CRLF file,
  /// with `\n` line breaks. A file gone or not UTF-8 leaves it.
  String get text => _text;
  String _text = '';

  /// The bytes last read from the file, or null if the file was not there.
  /// A change of the folder that leaves the file at these is none.
  List<int>? _known;

  bool _closed = false;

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

  /// The last of the reads, which go one at a time.
  Future<void> _tail = Future.value();

  /// Stops following the file at once.
  @override
  void dispose() {
    _closed = true;
    _rewatchTimer?.cancel();
    _unwatchTarget();
    unawaited(_watch?.cancel());
    _watch = null;
    super.dispose();
  }

  /// Runs [step] after the reads before it.
  Future<void> _serially(Future<void> Function() step) {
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
    unawaited(_watcher.ready(pathParent(path)).then((_) => _rereadSoon()));
  }

  /// Watches the file's folder, or tries again in [_rewatch] if it is not
  /// there: on macOS a watch of a missing folder hears nothing ever, and
  /// says nothing of it either.
  Future<void> _watchFolder() async {
    if (!await _startWatch()) return;
    // The watch starts in the watcher's isolate: a change before that would
    // not be heard, and the read that follows would miss it.
    await _watcher.ready(pathParent(path));
  }

  /// Starts the watch of the file's folder, or tries again in [_rewatch] if
  /// it is not there; whether a watch was started now, which hears once
  /// [FolderWatcher.ready] says so.
  Future<bool> _startWatch() async {
    _rewatchTimer?.cancel();
    final folder = Directory(pathParent(path));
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
  /// read again for what changed meanwhile.
  void _watchLater() {
    if (_closed) return;
    _rewatchTimer?.cancel();
    _rewatchTimer = Timer(
      _rewatch,
      () => unawaited(
        _watchFolder().then((_) {
          if (_watch != null) _rereadSoon();
        }),
      ),
    );
  }

  /// Something changed in the folder.
  void _changed(FolderEvent event) {
    if (_closed) return;
    final destination = event.destination;
    final ours =
        pathBaseName(event.path) == _name ||
        (destination != null && pathBaseName(destination) == _name) ||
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
          .watch(pathParent(target))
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
    if (_state == WatchedFileState.loading || !_sameBytes(bytes, _known)) {
      // A long file's text, a log's, is decoded away from the window: 18 MB
      // held it half a second, and a log is read again as it grows.
      final read = bytes == null
          ? null
          : bytes.length >= _decodeAwayFrom
          ? await Isolate.run(() => readTextBytes(bytes))
          : readTextBytes(bytes);
      if (_closed) return;
      _known = bytes;
      if (read != null) _text = read.text;
      _state = bytes == null
          ? WatchedFileState.missing
          : read == null
          ? WatchedFileState.notUtf8
          : WatchedFileState.ready;
      notifyListeners();
    }
    _reads++;
  }

  /// The bytes of the file, or null if there is none or it cannot be read.
  ///
  /// A file that had words and reads empty is read again a few times first:
  /// `>` in a shell and `File.writeAsString` cut a file to nothing before
  /// they write it, and taken at that moment it reads as every line deleted.
  /// Emptied for good, it reads empty once [_emptyRereads] pauses have
  /// passed.
  ///
  /// So is a read whose bytes are not as many as the file holds once it is
  /// over. `File.readAsBytes` asks the length first and reads that many
  /// bytes: a file written over in between reads cut at the old length, and
  /// a re-read the folder told of late did so beside a write on 2026-11-15.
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

  /// From how many bytes a file is decoded in an isolate.
  static const _decodeAwayFrom = 256 * 1024;
}

/// The files the window's views follow, one [WatchedFile] per path.
final class WatchedFiles {
  /// [rewatch] is how often a file tries again at watching a folder that is
  /// gone. [watcher] watches the files' folders, the window's own by
  /// default.
  WatchedFiles({
    this._rewatch = const Duration(seconds: 2),
    FolderWatcher? watcher,
  }) : _watcher = watcher ?? FolderWatcher.shared;

  final Duration _rewatch;
  final FolderWatcher _watcher;

  final _files = <String, ({WatchedFile file, int holds})>{};
  var _disposed = false;

  /// The file at [path], the same one for every caller, for a view that lets
  /// go of it with [release]. Once the last hold is let go, the file is
  /// followed no more; a hold after that reads it anew.
  ///
  /// Throws a [StateError] once the files are disposed.
  WatchedFile hold(String path) {
    if (_disposed) throw StateError('WatchedFiles.hold after dispose: $path');
    final held = _files[path];
    final file = held?.file ?? WatchedFile._(path, _rewatch, _watcher);
    _files[path] = (file: file, holds: (held?.holds ?? 0) + 1);
    return file;
  }

  /// Lets go of a [hold] of [path].
  void release(String path) {
    final held = _files[path];
    if (held == null) return;
    if (held.holds > 1) {
      _files[path] = (file: held.file, holds: held.holds - 1);
    } else {
      _files.remove(path);
      held.file.dispose();
    }
  }

  /// Follows no file any more.
  void dispose() {
    _disposed = true;
    for (final (:file, holds: _) in _files.values) {
      file.dispose();
    }
    _files.clear();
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
