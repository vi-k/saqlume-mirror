import 'dart:async';
import 'dart:collection';

import '../model/snapshot.dart';
import 'app_call.dart';
import 'protocol_codec.dart';
import 'unix_socket_transport.dart';

enum HelperConnectionState { connected, reconnecting, incompatible }

/// Raised when the helper answers with a protocol version this build does not
/// speak. Reconnecting cannot resolve it, so the client stops and reports both
/// versions instead of looping in silence.
final class HelperIncompatibleException implements Exception {
  const HelperIncompatibleException({
    required this.expected,
    required this.actual,
  });

  final int expected;
  final int actual;

  @override
  String toString() =>
      'The saqlume helper speaks protocol version $actual, this build speaks '
      'version $expected. Restart saqlume after the update finishes.';
}

/// Why no helper answers, as far as the window knows when a request finds
/// the socket closed (task 429). Only the registration tells a helper the
/// owner took off from one that went: «повтори через несколько секунд»
/// helps the second and misleads the first.
enum HelperAbsence {
  /// The connection went, or nothing better is known.
  lost,

  /// The owner took the registration off: nothing brings the helper back but
  /// «Зарегистрировать helper» or a new start of the window.
  withdrawn,

  /// macOS holds the helper until the owner allows it in Login Items.
  awaitsApproval,

  /// The bundle carries no helper.
  missing,

  /// The registration could not be read.
  unreadable,
}

final class HelperDisconnectedException implements Exception {
  const HelperDisconnectedException({this.why = HelperAbsence.lost});

  /// Why: said to the owner by `helperAbsenceSaid`, so that a helper he took
  /// off is not called a connection that will be back in a few seconds.
  final HelperAbsence why;

  @override
  String toString() => switch (why) {
    HelperAbsence.lost => 'The saqlume helper disconnected',
    HelperAbsence.withdrawn => 'The saqlume helper is not registered',
    HelperAbsence.awaitsApproval =>
      'The saqlume helper waits to be allowed in Login Items',
    HelperAbsence.missing => 'The saqlume bundle has no helper',
    HelperAbsence.unreadable =>
      'The saqlume helper registration could not be read',
  };
}

final class HelperProtocolException implements Exception {
  const HelperProtocolException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}

typedef HelperDelay = Future<void> Function(Duration duration);

/// A line for the console's journal, as `console: … did not start` is.
typedef HelperNote = void Function(String line);

final class HelperClient {
  factory HelperClient({
    required HelperTransport transport,
    HelperDelay? delay,
    Duration requestTimeout = const Duration(seconds: 30),
    DateTime Function()? now,
    HelperNote? note,
  }) => HelperClient._(
    transport,
    delay ?? Future<void>.delayed,
    requestTimeout,
    now ?? DateTime.now,
    note ?? (_) {},
  );

  HelperClient._(
    this._transport,
    this._delay,
    this._requestTimeout,
    this._now,
    this._note,
  );

  final HelperTransport _transport;
  final HelperDelay _delay;

  /// Why the helper is not there, asked when a request finds no connection
  /// (task 429). The window that knows the registration sets it; without it
  /// the request says the connection went.
  HelperAbsence Function()? absence;
  final DateTime Function() _now;

  /// Says in the console's journal why a connection the window did not close
  /// itself went: the helper silent past [_requestTimeout], the helper
  /// closing its end, the socket failing, or a line that is not the
  /// protocol. The plaque «helper не отвечает» says only that it went; see
  /// `docs/records/2026-10-30-launch-mark-report.md`.
  final HelperNote _note;

  /// Why the window is closing the connection itself, said once the
  /// connection has ended. Null when the helper ended it.
  String? _closingBecause;

  /// How long a request may go unanswered before the helper counts as gone.
  /// Long enough for the slowest route there is — stopping a tree waits ten
  /// seconds on the helper's own clock — and short enough that a helper stuck
  /// on the disk or on its own await does not keep the window waiting for good:
  /// with the socket open, nothing else would ever say so.
  final Duration _requestTimeout;
  final StreamController<HelperConnectionState> _states =
      StreamController<HelperConnectionState>.broadcast(sync: true);
  final StreamController<Snapshot> _snapshots =
      StreamController<Snapshot>.broadcast(sync: true);
  final StreamController<AppCall> _appCalls =
      StreamController<AppCall>.broadcast(sync: true);
  final Map<String, Completer<ResponseEnvelope>> _pending = {};

  /// How many call ids are remembered to tell a repeat from a new call.
  static const _recentCallLimit = 256;

  /// The ids of the calls already delivered, oldest first. Bounded because ids
  /// are never reused: only a repeat close behind the original can come.
  final LinkedHashSet<String> _recentCalls = LinkedHashSet<String>();

  HelperTransportConnection? _connection;
  StreamSubscription<String>? _lineSubscription;
  Completer<void>? _connectionEnded;
  Completer<void>? _firstConnection;
  Completer<void>? _runCancellation;
  Future<void>? _runFuture;
  Future<void>? _teardownFuture;
  var _requestSequence = 0;
  var _generation = 0;
  var _running = false;
  var _connected = false;

  Stream<HelperConnectionState> get states => _states.stream;
  Stream<Snapshot> get snapshots => _snapshots.stream;

  /// What the helper asks the window to do on an agent's behalf, each call
  /// once.
  ///
  /// A call whose moment has passed is not here: its agent was told «timed out»
  /// and a window that acted on it now would be doing the work for nobody. One
  /// the helper repeats is not here a second time either, since a capture or a
  /// command run twice is not the same as run once. Answer each with
  /// [answerAppCall].
  Stream<AppCall> get appCalls => _appCalls.stream;

  /// When the helper on the other end of this connection was built, when it says
  /// so in the handshake.
  ///
  /// The helper is not raised by a rebuild but by a registration cycle the owner
  /// runs by hand, so it falls behind the code on disk regularly, and nothing in
  /// the window could say so. Read here rather than from the file in the bundle
  /// because that file is the helper he *would* get, not the one he has.
  DateTime? get helperBuiltAt => _helperBuiltAt;
  DateTime? _helperBuiltAt;

  /// Which release the running helper is, when it says so.
  ///
  /// The moment above answers the owner's question while he builds; this
  /// answers everyone else's — whether the helper answering is the one that
  /// shipped in this bundle. A reinstall leaves the old one registered against
  /// a bundle that is gone, and nothing else on the wire says so. Null from a
  /// helper too old to name itself, which is «cannot tell» and not «different».
  String? get helperVersion => _helperVersion;
  String? _helperVersion;

  Future<void> connect() async {
    final teardown = _teardownFuture;
    if (teardown != null) await teardown;
    if (_running) {
      if (_connected) return;
      return _firstConnection?.future;
    }
    _running = true;
    final firstConnection = Completer<void>();
    final cancellation = Completer<void>();
    _firstConnection = firstConnection;
    _runCancellation = cancellation;
    final generation = ++_generation;
    final runFuture = _run(generation, firstConnection, cancellation);
    _runFuture = runFuture;
    await firstConnection.future;
  }

  Future<void> disconnect() {
    final activeTeardown = _teardownFuture;
    if (activeTeardown != null) return activeTeardown;
    if (!_running && _connection == null && _runFuture == null) {
      return Future<void>.value();
    }

    late final Future<void> teardown;
    teardown = _performDisconnect().whenComplete(() {
      if (identical(_teardownFuture, teardown)) _teardownFuture = null;
    });
    _teardownFuture = teardown;
    return teardown;
  }

  Future<void> _performDisconnect() async {
    final connection = _connection;
    final lineSubscription = _lineSubscription;
    final connectionEnded = _connectionEnded;
    final runFuture = _runFuture;
    final runCancellation = _runCancellation;
    final firstConnection = _firstConnection;

    _running = false;
    _connected = false;
    _generation += 1;
    firstConnection?.completeErrorIfPending(
      const HelperDisconnectedException(),
    );
    runCancellation?.completeIfPending();
    _failPending();
    if (identical(_connection, connection)) _connection = null;
    connectionEnded?.completeIfPending();
    await connection?.close();
    await lineSubscription?.cancel();
    if (identical(_lineSubscription, lineSubscription)) {
      _lineSubscription = null;
    }
    await runFuture;
    if (identical(_runFuture, runFuture)) {
      _runFuture = null;
      _runCancellation = null;
      _firstConnection = null;
    }
  }

  Future<T> request<T>({required String type, Object? payload}) async {
    if (!_connected || _connection == null) {
      throw HelperDisconnectedException(
        why: absence?.call() ?? HelperAbsence.lost,
      );
    }
    final response = await _sendRequest(type: type, payload: payload);
    final error = response.error;
    if (error != null) {
      throw HelperProtocolException(error.code, error.message);
    }
    return response.payload as T;
  }

  /// The window's answer to [AppCall.callId], exactly one of [result] and
  /// [error] — the code of a failure, never a sentence.
  ///
  /// Both or neither is a mistake in the caller and throws. A connection that
  /// is down is not one: the helper stops waiting by itself and answers the
  /// agent «timed out», so an answer with nowhere to go is dropped instead of
  /// being raised out of the handler of the call.
  Future<void> answerAppCall(
    String callId, {
    Map<String, Object?>? result,
    String? error,
  }) {
    if ((result == null) == (error == null)) {
      throw ArgumentError(
        'An app call is answered with exactly one of result and error.',
      );
    }
    return _sendAppCallAnswer({
      'call_id': callId,
      // The key of the one not given is left out: the helper refuses an
      // explicit null as a second answer.
      'result': ?result,
      'error': ?error,
    });
  }

  Future<void> _sendAppCallAnswer(Map<String, Object?> payload) async {
    try {
      await request<Object?>(type: 'app_call_done', payload: payload);
    } on HelperDisconnectedException {
      return;
    }
  }

  Future<void> _run(
    int generation,
    Completer<void> firstConnection,
    Completer<void> cancellation,
  ) async {
    var backoffIndex = 0;
    var delayBeforeAttempt = false;
    var reconnectingAnnounced = false;
    while (_running && generation == _generation) {
      if (delayBeforeAttempt) {
        await Future.any<void>([
          _delay(_backoff(backoffIndex)),
          cancellation.future,
        ]);
        backoffIndex += 1;
        if (cancellation.isCompleted ||
            !_running ||
            generation != _generation) {
          return;
        }
      }

      HelperTransportConnection? connection;
      StreamSubscription<String>? lineSubscription;
      Completer<void>? ended;
      try {
        connection = await _connectOrCancel(cancellation);
        if (!_running || generation != _generation) {
          await connection.close();
          return;
        }
        _connection = connection;
        _closingBecause = null;
        final ownedEnded = Completer<void>();
        ended = ownedEnded;
        _connectionEnded = ownedEnded;
        lineSubscription = connection.lines.listen(
          _handleLine,
          onError: (Object error, _) {
            // The handshake itself waits on a pending request, so the cleanup in
            // `finally` cannot run until that request is settled here.
            _noteLoss(generation, 'helper: the connection failed: $error');
            _failPendingForGeneration(generation);
            ownedEnded.completeIfPending();
          },
          onDone: () {
            _noteLoss(
              generation,
              _closingBecause ?? 'helper: the helper closed the connection',
            );
            _failPendingForGeneration(generation);
            ownedEnded.completeIfPending();
          },
          cancelOnError: true,
        );
        _lineSubscription = lineSubscription;

        final hello = await _sendRequest(type: 'hello', payload: const {});
        if (hello.error != null) {
          throw HelperProtocolException(
            hello.error!.code,
            hello.error!.message,
          );
        }
        if (!_running || generation != _generation) return;
        // Read leniently, and that is not the mistake `closed_at` was: there,
        // absence meant «still open», so a value read as absence changed what the
        // card said. Here absence and a word this build cannot read are the same
        // outcome — nothing to show — so refusing the connection over a
        // convenience would cost the owner far more than the line is worth.
        _helperBuiltAt = switch (hello.payload?['built_at']) {
          final String written => DateTime.tryParse(written)?.toUtc(),
          _ => null,
        };
        _helperVersion = switch (hello.payload?['version']) {
          final String named when named.isNotEmpty => named,
          _ => null,
        };

        // Connected means the snapshots will come, not that the handshake
        // worked. The subscription used to be sent and forgotten: a helper too
        // old for the route answered `unknown_request` into a callback that
        // dropped it, and the panel sat there looking connected while nothing
        // ever appeared in it. It is also why the pause is reset here and not
        // above — a connection that cannot subscribe is not one that worked.
        final subscribed = await _sendRequest(
          type: 'subscribe_snapshots',
          payload: const {},
        );
        if (subscribed.error case final error?) {
          throw HelperProtocolException(error.code, error.message);
        }
        if (!_running || generation != _generation) return;

        backoffIndex = 0;
        delayBeforeAttempt = false;
        reconnectingAnnounced = false;
        _connected = true;
        _states.add(HelperConnectionState.connected);
        firstConnection.completeIfPending();

        await ownedEnded.future;
      } catch (error, stackTrace) {
        if (!firstConnection.isCompleted &&
            (error is HelperProtocolException ||
                error is HelperIncompatibleException)) {
          firstConnection.completeError(error, stackTrace);
          if (generation == _generation) _running = false;
        }
      } finally {
        if (generation == _generation) {
          _connected = false;
          _failPending();
        }
        if (identical(_connection, connection)) _connection = null;
        await connection?.close();
        await lineSubscription?.cancel();
        if (identical(_lineSubscription, lineSubscription)) {
          _lineSubscription = null;
        }
        if (identical(_connectionEnded, ended)) _connectionEnded = null;
      }

      if (_running && generation == _generation) {
        if (!reconnectingAnnounced) {
          reconnectingAnnounced = true;
          _states.add(HelperConnectionState.reconnecting);
        }
        delayBeforeAttempt = true;
      }
    }
  }

  Future<HelperTransportConnection> _connectOrCancel(
    Completer<void> cancellation,
  ) async {
    final connectionAttempt = _transport.connect();
    try {
      return await Future.any<HelperTransportConnection>([
        connectionAttempt,
        cancellation.future.then<HelperTransportConnection>((_) {
          throw const HelperDisconnectedException();
        }),
      ]);
    } on HelperDisconnectedException {
      unawaited(
        connectionAttempt.then<void>(
          (connection) => connection.close(),
          onError: (_) {},
        ),
      );
      rethrow;
    }
  }

  Future<ResponseEnvelope> _sendRequest({
    required String type,
    required Object? payload,
  }) {
    final connection = _connection;
    if (connection == null) {
      return Future<ResponseEnvelope>.error(
        const HelperDisconnectedException(),
      );
    }
    final requestID = 'ui-${++_requestSequence}';
    final request = RequestEnvelope(
      protocolVersion: protocolVersion,
      requestId: requestID,
      type: type,
      payload: payload == null ? const {} : objectMap(payload),
    );
    final completer = Completer<ResponseEnvelope>();
    _pending[requestID] = completer;
    connection.send(ProtocolCodec.encodeRequest(request));
    return completer.future.timeout(
      _requestTimeout,
      onTimeout: () {
        _pending.remove(requestID);
        // The helper is answering nobody, and it serves this socket one line at
        // a time: whatever is asked next would wait behind this one. Closing is
        // what makes the silence visible — the reconnection then says out loud
        // what the window has been sitting through.
        _closeBecause(
          'helper: no answer to $type in ${_spoken(_requestTimeout)}, '
          'the window closed the connection',
        );
        throw const HelperDisconnectedException();
      },
    );
  }

  void _handleLine(String line) {
    try {
      final response = ProtocolCodec.decodeResponseIgnoringVersion(line);
      if (response.protocolVersion != protocolVersion) {
        _failIncompatible(response.protocolVersion);
        return;
      }
      _pending.remove(response.requestId)?.complete(response);
      return;
    } on FormatException {
      // Server events intentionally do not satisfy the response contract.
    }

    try {
      final event = ProtocolCodec.decodeEvent(line);
      if (event.type == 'snapshot') {
        try {
          _snapshots.add(Snapshot.fromJson(event.payload));
        } on FormatException {
          // A snapshot naming something this build has no word for costs one
          // snapshot, not the connection. Closing here would reconnect within
          // 250 ms, subscribe, and be handed the same word again — a helper
          // one release ahead would keep the machine busy doing nothing.
          return;
        }
      } else if (event.type == 'app_call') {
        _deliverAppCall(event.payload);
      }
    } on ProtocolVersionMismatch catch (mismatch) {
      // The event decoder applies the version gate the answer decoder above
      // deliberately does not, so a version this build cannot speak reaches
      // here as a refusal rather than as a field to read. It means exactly what
      // the same version in an answer means, and it ends the same way: caught
      // nowhere, it left this callback as an uncaught error, and the window sat
      // on the word `connected` while the snapshots quietly stopped.
      _failIncompatible(mismatch.actual);
    } on FormatException {
      // The envelope itself is unreadable: what arrives on this socket is not
      // the protocol, and nothing later on it can be trusted either.
      _closeBecause(
        'helper: a line that is not the protocol, '
        'the window closed the connection',
      );
    }
  }

  void _deliverAppCall(Map<String, Object?> payload) {
    final AppCall call;
    try {
      call = AppCall.fromJson(payload);
    } on FormatException {
      // Nothing to answer, so nothing to hand on; and the socket itself is
      // fine, which is the same reasoning as for a snapshot this build cannot
      // read. The helper's own wait ends the call.
      return;
    }
    final expiresAt = call.expiresAt;
    if (expiresAt != null && expiresAt.isBefore(_now())) return;
    if (!_recentCalls.add(call.callId)) return;
    if (_recentCalls.length > _recentCallLimit) {
      _recentCalls.remove(_recentCalls.first);
    }
    _appCalls.add(call);
  }

  void _failIncompatible(int actual) {
    final failure = HelperIncompatibleException(
      expected: protocolVersion,
      actual: actual,
    );
    _running = false;
    _connected = false;
    final pending = _pending.values.toList();
    _pending.clear();
    for (final completer in pending) {
      completer.completeError(failure);
    }
    _states.add(HelperConnectionState.incompatible);
    unawaited(_connection?.close());
  }

  /// Closes the connection on the window's side, and says [why] once it has
  /// ended. The first reason stands: a second is only its echo.
  void _closeBecause(String why) {
    final connection = _connection;
    if (connection == null) return;
    _closingBecause ??= why;
    unawaited(connection.close());
  }

  /// Notes a lost connection, unless the window let it go itself: it
  /// disconnected, or gave up on a helper of another protocol, which the
  /// plaque names already.
  void _noteLoss(int generation, String why) {
    if (!_running || generation != _generation) return;
    _note(why);
  }

  static String _spoken(Duration duration) =>
      duration.inMilliseconds % 1000 == 0
      ? '${duration.inSeconds} s'
      : '${duration.inMilliseconds} ms';

  void _failPendingForGeneration(int generation) {
    if (generation != _generation) return;
    _connected = false;
    _failPending();
  }

  void _failPending() {
    final pending = _pending.values.toList();
    _pending.clear();
    for (final completer in pending) {
      completer.completeError(const HelperDisconnectedException());
    }
  }

  Duration _backoff(int index) {
    const milliseconds = [250, 500, 1000, 2000, 4000, 5000];
    return Duration(
      milliseconds: milliseconds[index.clamp(0, milliseconds.length - 1)],
    );
  }
}

extension on Completer<void> {
  void completeIfPending() {
    if (!isCompleted) complete();
  }

  void completeErrorIfPending(Object error, [StackTrace? stackTrace]) {
    if (!isCompleted) completeError(error, stackTrace);
  }
}
