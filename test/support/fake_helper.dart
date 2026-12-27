import 'dart:async';
import 'dart:convert';

import 'package:saqlume/core/ipc/protocol_codec.dart';
import 'package:saqlume/core/ipc/unix_socket_transport.dart';

import 'snapshot_fixtures.dart';

/// Stands in for the helper on the other end of the socket.
///
/// It speaks the real protocol through the real client: the tests script route
/// answers and snapshot events, and everything between them — the envelope, the
/// handshake, the subscription — runs exactly as it does against the daemon.
final class FakeHelper implements HelperTransport {
  final List<RequestEnvelope> requests = [];

  /// The client asks for history as soon as it connects, so an empty page is
  /// the answer until a test says otherwise. A fake that stayed silent would
  /// make every test fail an error it never asked about.
  final Map<String, Map<String, Object?>> _payloads = {
    'query_history': historyPageJson(),
    'query_incidents': {'incidents': <Object?>[]},
    // Asked for by the settings page the moment it opens, the way the incidents
    // page asks for its own. A case that does not care about rules should not
    // have to know that.
    'describe_rules': {'rules': <Object?>[]},
    // Asked by the same page for the same reason: what stands in each vendor's
    // hook configuration. Nothing standing is the answer a case that does not
    // care about hooks should not have to give itself.
    'describe_hooks': {'hooks': <Object?>[]},
    // A setting pressed is taken, whatever it is.
    'change_setting': const {},
    'answer_setting_ask': const {},
    // Asked once a connection: a file that says nothing of the window's own.
    'settle_window_settings': const {'values': <String, Object?>{}},
    // Asked by the Backlog block for the project it stands in: no tracker
    // folder is the answer a case that does not care about it should not have
    // to give itself.
    'tracker_list': {
      'project': '',
      'exists': false,
      'revision': 0,
      'items': <Object?>[],
      'aliases': <String, Object?>{},
      'notes': null,
    },
    // Asked by the devices block the moment the panel opens, and the block is
    // on by default — so every case that opens a panel asks this. No server
    // and no phones is the answer one that does not care about phones should
    // not have to give itself.
    'describe_adb': {
      'server': {'live': false},
      'devices': <Object?>[],
      'remembered': <Object?>[],
    },
  };
  final Map<String, List<Map<String, Object?>>> _queued = {};
  final Map<String, _Answer> _answers = {};
  final Map<String, ProtocolErrorPayload> _failures = {};
  final List<_Refusal> _refusals = [];
  final Set<String> _departures = {};
  final Set<String> _held = {};
  final List<FakeHelperConnection> connections = [];
  final Map<String, Completer<Map<String, Object?>>> _windowCalls = {};
  var _callSequence = 0;

  FakeHelperConnection get connection => connections.last;
  var connectCount = 0;

  /// Whether the socket answers at all. A helper that went away refuses the
  /// reconnection too, which is what keeps the client in its retry loop.
  var acceptsConnections = true;

  Completer<void> _reconnectGate = Completer<void>();

  /// Stands in for the client's backoff. It is held closed by default: a test
  /// that let the client retry freely would spin the loop instead of observing
  /// the state it wanted to observe.
  Future<void> waitBeforeReconnect(Duration duration) => _reconnectGate.future;

  /// Releases one reconnection attempt.
  void allowReconnect() {
    if (!_reconnectGate.isCompleted) _reconnectGate.complete();
    _reconnectGate = Completer<void>();
  }

  /// Answers one route with this payload until told otherwise.
  void reply(String type, Map<String, Object?> payload) =>
      _payloads[type] = payload;

  /// Answers one route with these payloads in turn, once each, before falling
  /// back to [reply]. A stop asks the same route twice and must not get the
  /// same answer both times.
  void replyInTurn(String type, List<Map<String, Object?>> payloads) =>
      _queued[type] = [...payloads];

  /// Answers one route with what [answer] makes of each request's payload,
  /// before [replyInTurn] and [reply]: a route read by pages answers each
  /// page by its cursor.
  void replyBy(
    String type,
    Map<String, Object?> Function(Map<String, Object?> payload) answer,
  ) => _answers[type] = answer;

  /// Answers one route with a protocol error, the way the daemon refuses.
  void refuse(String type, {required String code, required String message}) =>
      _failures[type] = ProtocolErrorPayload(code: code, message: message);

  /// Refuses only the requests of this route whose payload [when] accepts,
  /// the way the daemon refuses one kind of change and takes the others.
  void refuseIf(
    String type,
    bool Function(Map<String, Object?> payload) when, {
    required String code,
    required String message,
  }) => _refusals.add((
    type: type,
    when: when,
    error: ProtocolErrorPayload(code: code, message: message),
  ));

  /// Answers the route [refuse] refused as it did before.
  void stopRefusing(String type) => _failures.remove(type);

  /// Goes away instead of answering this route — the way a helper that obeyed
  /// the shutdown and left before its answer reached the socket does.
  void leaveInsteadOfAnswering(String type) => _departures.add(type);

  /// Holds this route's answers until [letGo]. The fake answers in a microtask,
  /// which is faster than any hand: a case about what happens *while* the
  /// helper is thinking has to be able to keep it thinking.
  void hold(String type) => _held.add(type);

  /// Answers everything held on this route, in the order it arrived.
  void letGo(String type) {
    _held.remove(type);
    for (final connection in connections) {
      connection.answerHeld(type);
    }
  }

  /// Pushes a snapshot event, the same envelope the daemon publishes.
  void publish(Map<String, Object?> snapshot) => connection.emit(
    jsonEncode({
      'protocol_version': protocolVersion,
      'request_id': null,
      'type': 'snapshot',
      'payload': snapshot,
    }),
  );

  /// Asks the window to do something the way the helper does: sends an
  /// `app_call` event, and completes when the matching `app_call_done` arrives.
  ///
  /// It completes with the `result` map when the window answers with one, and
  /// with `{'error': code}` when it answers with an error — so a result that
  /// itself has an `error` key cannot be told from a refusal here, which no
  /// result of the real calls has. The call expires five seconds from now, as
  /// the real one does.
  ///
  /// With no window connected it is answered `no_window` at once, as the
  /// helper does. One whose window leaves before answering is answered
  /// `app_timeout` when it leaves: the helper would say so at the end of its
  /// wait, and a test has no reason to sit through it.
  Future<Map<String, Object?>> callTheWindow(
    String name,
    Map<String, Object?> arguments,
  ) {
    if (connections.isEmpty || connection._closed) {
      return Future.value(const {'error': 'no_window'});
    }
    final callId = 'fake-call-${++_callSequence}';
    final answered = Completer<Map<String, Object?>>();
    _windowCalls[callId] = answered;
    connection._asked.add(callId);
    connection.emit(
      jsonEncode({
        'protocol_version': protocolVersion,
        'request_id': null,
        'type': 'app_call',
        'payload': {
          'call_id': callId,
          'name': name,
          'arguments': arguments,
          'expires_at': DateTime.now()
              .add(const Duration(seconds: 5))
              .millisecondsSinceEpoch,
        },
      }),
    );
    return answered.future;
  }

  /// Drops the connection from the helper's side and stops answering, the way a
  /// helper that stopped does.
  Future<void> breakConnection() async {
    acceptsConnections = false;
    await connection.breakFromServer();
  }

  @override
  Future<HelperTransportConnection> connect() async {
    connectCount += 1;
    if (!acceptsConnections) {
      throw const SocketRefused();
    }
    final connection = FakeHelperConnection(
      _payloads,
      _queued,
      _answers,
      _failures,
      _refusals,
      _departures,
      _held,
      requests,
      _windowCalls,
    );
    connections.add(connection);
    return connection;
  }
}

final class SocketRefused implements Exception {
  const SocketRefused();

  @override
  String toString() => 'Connection refused';
}

final class FakeHelperConnection implements HelperTransportConnection {
  FakeHelperConnection(
    this._payloads,
    this._queued,
    this._answers,
    this._failures,
    this._refusals,
    this._departures,
    this._held,
    this._requests,
    this._windowCalls,
  );

  final Map<String, Map<String, Object?>> _payloads;
  final Map<String, List<Map<String, Object?>>> _queued;
  final Map<String, _Answer> _answers;
  final Map<String, ProtocolErrorPayload> _failures;
  final List<_Refusal> _refusals;
  final Set<String> _departures;
  final Set<String> _held;
  final List<RequestEnvelope> _waiting = [];
  final List<RequestEnvelope> _requests;
  final Map<String, Completer<Map<String, Object?>>> _windowCalls;
  final StreamController<String> _lines = StreamController<String>();
  var _closed = false;

  /// Window calls sent down this connection, by id.
  final Set<String> _asked = {};

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<void> get done => _lines.done;

  @override
  void send(String line) {
    final request = ProtocolCodec.decodeRequest(line);
    _requests.add(request);
    if (request.type == 'app_call_done') _noteWindowAnswer(request);
    scheduleMicrotask(() => _answer(request));
  }

  void emit(String line) {
    if (!_closed) _lines.add(line);
  }

  void _noteWindowAnswer(RequestEnvelope request) {
    final answered = _windowCalls.remove(request.payload['call_id']);
    if (answered == null) return;
    final result = request.payload['result'];
    final error = request.payload['error'];
    answered.complete(
      result is Map<String, Object?> ? result : {'error': error},
    );
  }

  Future<void> breakFromServer() => close();

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final callId in _asked) {
      _windowCalls.remove(callId)?.complete(const {'error': 'app_timeout'});
    }
    await _lines.close();
  }

  Map<String, Object?> _next(RequestEnvelope request) {
    final type = request.type;
    if (_answers[type] case final answer?) return answer(request.payload);
    final queued = _queued[type];
    if (queued != null && queued.isNotEmpty) return queued.removeAt(0);
    return _payloads[type] ?? const <String, Object?>{};
  }

  void answerHeld(String type) {
    final ready = _waiting.where((request) => request.type == type).toList();
    _waiting.removeWhere((request) => request.type == type);
    ready.forEach(_answer);
  }

  void _answer(RequestEnvelope request) {
    if (_held.contains(request.type)) {
      _waiting.add(request);
      return;
    }
    if (_departures.contains(request.type)) {
      unawaited(close());
      return;
    }
    final failure =
        _failures[request.type] ??
        _refusals
            .where(
              (refusal) =>
                  refusal.type == request.type && refusal.when(request.payload),
            )
            .firstOrNull
            ?.error;
    if (failure != null) {
      emit(
        jsonEncode({
          'protocol_version': protocolVersion,
          'request_id': request.requestId,
          'type': request.type,
          'error': failure.toJson(),
        }),
      );
      return;
    }
    emit(
      jsonEncode({
        'protocol_version': protocolVersion,
        'request_id': request.requestId,
        'type': request.type,
        'payload': _next(request),
      }),
    );
  }
}

typedef _Answer = Map<String, Object?> Function(Map<String, Object?> payload);

typedef _Refusal = ({
  String type,
  bool Function(Map<String, Object?> payload) when,
  ProtocolErrorPayload error,
});
