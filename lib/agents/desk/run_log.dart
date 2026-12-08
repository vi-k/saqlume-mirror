import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The log of one run, with a ceiling: a command that prints for hours does
/// not fill the disk.
///
/// The first [head] bytes are written as they come. After them the file
/// keeps only the newest [tail] bytes: they wait in memory and are written
/// over the old tail each time another [tail] bytes have come, and at
/// [close]. What fell out between is said on a line of its own, so the file
/// never passes [head] + [tail] and a short marker. A reader in the middle
/// of a long run sees the start, the line, and a tail at most [tail] bytes
/// behind.
class RunLog {
  RunLog._(this._file, this.head, this.tail, this._note);

  /// Opens [path] empty for writing; whatever was there is gone.
  static Future<RunLog> open(
    String path, {
    int head = defaultHead,
    int tail = defaultTail,
    void Function(String line)? note,
  }) async {
    final file = await File(path).open(mode: FileMode.writeOnly);
    return RunLog._(file, head, tail, note ?? _quiet);
  }

  /// Enough for the whole output of a test run or a build.
  static const defaultHead = 8 << 20;

  /// Where a failure usually is: the last screens of a long output.
  static const defaultTail = 1 << 20;

  final RandomAccessFile _file;
  final int head;
  final int tail;
  final void Function(String line) _note;

  static void _quiet(String _) {}

  /// Writes go one after another in the order they were added.
  Future<void> _queue = Future.value();
  bool _broken = false;
  bool _closed = false;

  /// Bytes taken into the log so far, and of them in the head.
  int _through = 0;
  int _written = 0;

  /// Bytes past [head], newest last; never more than [tail] of them once
  /// trimmed.
  final List<List<int>> _chunks = [];
  int _chunked = 0;
  int _sinceTail = 0;

  /// The next bytes of output.
  void add(List<int> bytes) {
    if (_closed || bytes.isEmpty) return;
    _queue = _queue.then((_) => _write(bytes));
  }

  /// Done when what was added so far went where it goes: into the head, or
  /// into memory and, each [tail] bytes, the file. A reader looking at the
  /// file in the middle of a run waits for this, not for some turns of the
  /// event loop: a write ends on the I/O thread's time, not the loop's.
  Future<void> get written => _queue;

  /// What is still in memory goes into the file, and the file is closed.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _queue;
    if (_sinceTail > 0) await _guard(_writeTail);
    try {
      await _file.close();
    } on Object catch (error) {
      _note('agent runs: a log did not close: $error');
    }
  }

  Future<void> _write(List<int> bytes) async {
    _through += bytes.length;
    var rest = bytes;
    if (_written < head) {
      final room = head - _written;
      final now = rest.length <= room ? rest : rest.sublist(0, room);
      await _guard(() async {
        await _file.writeFrom(now);
        _written += now.length;
      });
      if (now.length == rest.length) return;
      rest = rest.sublist(room);
    }
    _chunks.add(rest);
    _chunked += rest.length;
    _sinceTail += rest.length;
    while (_chunks.isNotEmpty && _chunked - _chunks.first.length >= tail) {
      _chunked -= _chunks.removeAt(0).length;
    }
    if (_sinceTail >= tail) await _guard(_writeTail);
  }

  /// Puts the file back to its head and writes the line and the tail after
  /// it.
  Future<void> _writeTail() async {
    _sinceTail = 0;
    final kept = BytesBuilder(copy: false);
    for (final chunk in _chunks) {
      kept.add(chunk);
    }
    var bytes = kept.takeBytes();
    if (bytes.length > tail) {
      bytes = Uint8List.sublistView(bytes, bytes.length - tail);
    }
    final dropped = _through - _written - bytes.length;
    await _file.truncate(_written);
    await _file.setPosition(_written);
    if (dropped > 0) {
      await _file.writeFrom(
        utf8.encode('\n[saqlume: $dropped bytes of output left out]\n'),
      );
    }
    await _file.writeFrom(bytes);
  }

  /// A file that cannot be written is said once and written no more: the
  /// run goes on all the same.
  Future<void> _guard(Future<void> Function() write) async {
    if (_broken) return;
    try {
      await write();
    } on Object catch (error) {
      _broken = true;
      _note('agent runs: a log could not be written: $error');
    }
  }
}
