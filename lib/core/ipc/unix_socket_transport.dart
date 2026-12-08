import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _maximumJsonlLineByteCount = 1_048_576;

final class JsonlLineTooLongException extends FormatException {
  const JsonlLineTooLongException()
    : super('saqlume JSONL line exceeds the 1 MiB limit');
}

final class BoundedJsonlDecoder
    extends StreamTransformerBase<List<int>, String> {
  const BoundedJsonlDecoder({
    this.maximumLineByteCount = _maximumJsonlLineByteCount,
  });

  final int maximumLineByteCount;

  @override
  Stream<String> bind(Stream<List<int>> stream) async* {
    var buffer = BytesBuilder(copy: false);
    var bufferedByteCount = 0;
    await for (final chunk in stream) {
      var segmentStart = 0;
      for (var index = 0; index < chunk.length; index += 1) {
        if (chunk[index] != 0x0A) continue;
        final segmentByteCount = index - segmentStart;
        _validateLength(bufferedByteCount + segmentByteCount);
        if (segmentByteCount > 0) {
          buffer.add(_slice(chunk, segmentStart, index));
        }
        yield utf8.decode(buffer.takeBytes(), allowMalformed: true);
        buffer = BytesBuilder(copy: false);
        bufferedByteCount = 0;
        segmentStart = index + 1;
      }

      final trailingByteCount = chunk.length - segmentStart;
      _validateLength(bufferedByteCount + trailingByteCount);
      if (trailingByteCount > 0) {
        buffer.add(_slice(chunk, segmentStart, chunk.length));
        bufferedByteCount += trailingByteCount;
      }
    }
    // A tail without its newline is an unfinished frame, not a message. The helper
    // side discards it too; yielding it here would hand the caller half a line.
  }

  void _validateLength(int byteCount) {
    if (byteCount > maximumLineByteCount) {
      throw const JsonlLineTooLongException();
    }
  }

  List<int> _slice(List<int> bytes, int start, int end) {
    if (bytes is Uint8List) {
      return Uint8List.sublistView(bytes, start, end);
    }
    return bytes.sublist(start, end);
  }
}

abstract interface class HelperTransport {
  Future<HelperTransportConnection> connect();
}

abstract interface class HelperTransportConnection {
  Stream<String> get lines;

  Future<void> get done;

  void send(String line);

  Future<void> close();
}

final class UnixSocketTransport implements HelperTransport {
  const UnixSocketTransport(this.path);

  final String path;

  @override
  Future<HelperTransportConnection> connect() async {
    final address = InternetAddress(path, type: InternetAddressType.unix);
    // The socket is handed over, not held: `_UnixSocketConnection` owns it from
    // here and closes it. The rule can only see one function at a time.
    // ignore: close_sinks
    final socket = await Socket.connect(address, 0);
    return _UnixSocketConnection(socket);
  }
}

final class _UnixSocketConnection implements HelperTransportConnection {
  _UnixSocketConnection(this._socket) {
    // A line written after the helper is gone fails with a broken pipe, and
    // dart:io tells that only to the socket's `done`. Unheard, it is an
    // uncaught error; the end itself is told by [lines] and [done].
    unawaited(
      _socket.done.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  final Socket _socket;
  final Completer<void> _done = Completer<void>();

  @override
  Future<void> get done => _done.future;

  @override
  Stream<String> get lines async* {
    // A `catch` around `yield*` never sees the inner stream's error: it goes
    // straight to the listener. So the socket is closed where the error passes.
    try {
      yield* _socket
          .cast<List<int>>()
          .transform(const BoundedJsonlDecoder())
          .handleError((Object error, StackTrace stackTrace) {
            _destroy();
            Error.throwWithStackTrace(error, stackTrace);
          }, test: (error) => error is FormatException);
    } finally {
      _completeDone();
    }
  }

  @override
  void send(String line) {
    _socket.write(line);
    _socket.write('\n');
  }

  @override
  Future<void> close() async {
    _destroy();
  }

  void _destroy() {
    _socket.destroy();
    _completeDone();
  }

  void _completeDone() {
    if (!_done.isCompleted) _done.complete();
  }
}
