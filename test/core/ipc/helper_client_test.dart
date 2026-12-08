import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/ipc/app_call.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/ipc/protocol_codec.dart';
import 'package:saqlume/core/ipc/unix_socket_transport.dart';

void main() {
  test(
    'reconnects when the helper closes the connection before answering hello',
    () async {
      final transport = FakeTransport();
      final silent = FakeConnection(autoRespondToHello: false);
      transport.enqueueConnection(silent);
      final delays = <Duration>[];
      final client = HelperClient(
        transport: transport,
        delay: (duration) async => delays.add(duration),
      );
      addTearDown(client.disconnect);

      final connected = client.connect();
      await silent.helloReceived.future;
      await silent.breakFromServer();

      await connected.timeout(const Duration(seconds: 2));
      expect(transport.connectCount, 2);
    },
  );

  test(
    'stops reconnecting and names both versions when the helper speaks another protocol',
    () async {
      final transport = FakeTransport();
      transport.enqueueConnection(FakeConnection(helloProtocolVersion: 7));
      final delays = <Duration>[];
      final client = HelperClient(
        transport: transport,
        delay: (duration) async => delays.add(duration),
      );
      addTearDown(client.disconnect);
      final states = <HelperConnectionState>[];
      final stateSubscription = client.states.listen(states.add);
      addTearDown(stateSubscription.cancel);

      await expectLater(
        client.connect(),
        throwsA(
          isA<HelperIncompatibleException>()
              .having((error) => error.expected, 'expected', protocolVersion)
              .having((error) => error.actual, 'actual', 7),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(states, [HelperConnectionState.incompatible]);
      expect(transport.connectCount, 1);
    },
  );

  test(
    'stops the same way when the version arrives on an event, not an answer',
    () async {
      final transport = FakeTransport();
      final client = HelperClient(
        transport: transport,
        delay: (duration) async {},
      );
      addTearDown(client.disconnect);
      final states = <HelperConnectionState>[];
      final stateSubscription = client.states.listen(states.add);
      addTearDown(stateSubscription.cancel);

      await client.connect();
      // An event is read by a different decoder than an answer, and that one
      // does apply the version gate. Handled nowhere, the refusal left the
      // stream callback as an uncaught error: the socket stayed open, the
      // window stayed on the word `connected`, and nothing said why the
      // snapshots had stopped arriving.
      transport.latest.emit(
        jsonEncode({
          'protocol_version': 7,
          'request_id': null,
          'type': 'snapshot',
          'payload': <String, Object?>{},
        }),
      );
      await Future<void>.delayed(Duration.zero);

      expect(states.last, HelperConnectionState.incompatible);
      expect(transport.connectCount, 1);
    },
  );

  test(
    'fails pending requests and reconnects after a transport break',
    () async {
      final transport = FakeTransport();
      final delays = <Duration>[];
      final client = HelperClient(
        transport: transport,
        delay: (duration) async => delays.add(duration),
      );
      addTearDown(client.disconnect);
      final states = <HelperConnectionState>[];
      final stateSubscription = client.states.listen(states.add);
      addTearDown(stateSubscription.cancel);

      await client.connect();
      final reconnected = client.states.firstWhere(
        (state) =>
            state == HelperConnectionState.connected && states.length >= 2,
      );
      final pending = client.request<Map<String, Object?>>(
        type: 'get_snapshot',
        payload: const {},
      );
      await transport.latest.breakFromServer();

      await expectLater(pending, throwsA(isA<HelperDisconnectedException>()));
      await reconnected;
      expect(states, [
        HelperConnectionState.connected,
        HelperConnectionState.reconnecting,
        HelperConnectionState.connected,
      ]);
      expect(delays, [const Duration(milliseconds: 250)]);
    },
  );

  test(
    'caps exponential reconnect backoff and resets it after hello',
    () async {
      final transport = FakeTransport();
      final delays = <Duration>[];
      final client = HelperClient(
        transport: transport,
        delay: (duration) async => delays.add(duration),
      );
      addTearDown(client.disconnect);

      await client.connect();
      transport.failNextConnections(5);
      final reconnected = client.states.firstWhere(
        (state) => state == HelperConnectionState.connected,
      );
      await transport.latest.breakFromServer();
      await reconnected;

      expect(delays, const [
        Duration(milliseconds: 250),
        Duration(milliseconds: 500),
        Duration(seconds: 1),
        Duration(seconds: 2),
        Duration(seconds: 4),
        Duration(seconds: 5),
      ]);

      final connectedAgain = client.states.firstWhere(
        (state) => state == HelperConnectionState.connected,
      );
      await transport.latest.breakFromServer();
      await connectedAgain;
      expect(delays.last, const Duration(milliseconds: 250));
    },
  );

  test(
    'publishes snapshots from event envelopes with null request ID',
    () async {
      final transport = FakeTransport();
      final client = HelperClient(transport: transport, delay: (_) async {});
      addTearDown(client.disconnect);
      await client.connect();

      final snapshot = client.snapshots.first;
      transport.latest.emit(
        '{"protocol_version":1,"request_id":null,"type":"snapshot",'
        '"payload":{"captured_at":"2026-08-20T00:00:00Z",'
        '"host":{"captured_at":"2026-08-20T00:00:00Z","cpu_percent":77.5,'
        '"memory_used_bytes":1,"memory_total_bytes":2,'
        '"memory_compressed_bytes":0,"memory_pressure":"normal",'
        '"swap_delta_bytes":0,"thermal_state":"nominal",'
        '"disk_free_bytes":0,"disk_free_percent":0,"user_process_count":0},'
        '"agents":[],"incidents":[],'
        '"settings":{"sleep_mode":"agents_only"}}}',
      );

      expect((await snapshot).host.cpuPercent, 77.5);
      expect(
        () => ProtocolCodec.decodeResponse(
          '{"protocol_version":1,"request_id":null,"type":"snapshot","payload":{}}',
        ),
        throwsFormatException,
      );
    },
  );

  group('calls to the window', () {
    final fixture = File('protocol/fixtures/app-call-event.jsonl')
        .readAsStringSync()
        .trim();
    final expiredAt = DateTime.fromMillisecondsSinceEpoch(
      1792411205000,
      isUtc: true,
    );

    Future<(FakeTransport, HelperClient, List<AppCall>)> connected({
      DateTime Function()? now,
    }) async {
      final transport = FakeTransport();
      final client = HelperClient(
        transport: transport,
        delay: (_) async {},
        now: now,
      );
      addTearDown(client.disconnect);
      final calls = <AppCall>[];
      final subscription = client.appCalls.listen(calls.add);
      addTearDown(subscription.cancel);
      await client.connect();
      return (transport, client, calls);
    }

    String eventLine(Map<String, Object?> payload) => jsonEncode({
      'protocol_version': 1,
      'request_id': null,
      'type': 'app_call',
      'payload': payload,
    });

    test('testAnAppCallEventBecomesAnAppCall', () async {
      final (transport, _, calls) = await connected(
        now: () => expiredAt.subtract(const Duration(seconds: 1)),
      );

      transport.latest.emit(fixture);
      await pumpEventQueue();

      expect(calls, hasLength(1));
      expect(calls.single.callId, '6F1C2A0E-1B7D-4C55-9E0B-3D2A9F1E7C44');
      expect(calls.single.name, 'capture');
      expect(calls.single.arguments, {'surface': 'window', 'scale': 2});
      expect(calls.single.expiresAt, expiredAt);
    });

    test('a call that has already expired is not delivered', () async {
      final (transport, _, calls) = await connected(
        now: () => expiredAt.add(const Duration(milliseconds: 1)),
      );
      final snapshot = transport.latest;

      snapshot.emit(fixture);
      await pumpEventQueue();

      expect(calls, isEmpty);
      expect(snapshot.isClosed, isFalse);
    });

    test('a call expiring this very moment is not yet late', () async {
      final (transport, _, calls) = await connected(now: () => expiredAt);

      transport.latest.emit(fixture);
      await pumpEventQueue();

      expect(calls, hasLength(1));
    });

    test(
      'a call without an expiry is delivered, for an older helper',
      () async {
        final (transport, _, calls) = await connected(
          now: () => expiredAt.add(const Duration(days: 1)),
        );

        transport.latest.emit(
          eventLine({
            'call_id': 'old',
            'name': 'describe_app',
            'arguments': <String, Object?>{},
          }),
        );
        await pumpEventQueue();

        expect(calls.map((call) => call.callId), ['old']);
        expect(calls.single.expiresAt, isNull);
      },
    );

    test('a call is delivered once per id', () async {
      final (transport, _, calls) = await connected(
        now: () => expiredAt.subtract(const Duration(seconds: 1)),
      );

      transport.latest
        ..emit(fixture)
        ..emit(fixture)
        ..emit(
          eventLine({
            'call_id': 'other',
            'name': 'describe_app',
            'arguments': <String, Object?>{},
          }),
        )
        ..emit(fixture);
      await pumpEventQueue();

      expect(calls.map((call) => call.callId), [
        '6F1C2A0E-1B7D-4C55-9E0B-3D2A9F1E7C44',
        'other',
      ]);
    });

    test('only the recent ids are remembered', () async {
      final (transport, _, calls) = await connected();
      void emitCall(int number) => transport.latest.emit(
        eventLine({
          'call_id': 'call-$number',
          'name': 'describe_app',
          'arguments': <String, Object?>{},
        }),
      );

      for (var number = 0; number < 300; number += 1) {
        emitCall(number);
      }
      emitCall(299);
      emitCall(0);
      await pumpEventQueue();

      expect(calls, hasLength(301));
      expect(calls.last.callId, 'call-0');
    });

    test('a malformed call is dropped and the connection stays', () async {
      final (transport, client, calls) = await connected();
      final connection = transport.latest;
      final states = <HelperConnectionState>[];
      final stateSubscription = client.states.listen(states.add);
      addTearDown(stateSubscription.cancel);
      final snapshot = client.snapshots.first;

      for (final payload in <Map<String, Object?>>[
        {'name': 'capture', 'arguments': <String, Object?>{}},
        {'call_id': 7, 'name': 'capture', 'arguments': <String, Object?>{}},
        {'call_id': 'a', 'arguments': <String, Object?>{}},
        {'call_id': 'a', 'name': 'capture', 'arguments': 'x'},
        {'call_id': 'a', 'name': 'capture'},
      ]) {
        connection.emit(eventLine(payload));
      }
      connection.emit(_snapshotLine(cpuPercent: 31));

      expect((await snapshot).host.cpuPercent, 31);
      expect(calls, isEmpty);
      expect(connection.isClosed, isFalse);
      expect(transport.connectCount, 1);
      expect(states, isEmpty);
    });
  });

  test(
    'a helper that will not send snapshots is not called connected',
    () async {
      final transport = FakeTransport();
      transport.enqueueConnection(FakeConnection(refusesSubscription: true));
      final client = HelperClient(transport: transport, delay: (_) async {});
      addTearDown(client.disconnect);
      final states = <HelperConnectionState>[];
      final stateSubscription = client.states.listen(states.add);
      addTearDown(stateSubscription.cancel);

      // The handshake worked, so the socket is fine and the panel would sit
      // there looking connected — and nothing would ever appear in it.
      await expectLater(
        client.connect(),
        throwsA(isA<HelperProtocolException>()),
      );

      expect(states, isNot(contains(HelperConnectionState.connected)));
    },
  );

  test(
    'gives up on a helper that took the request and never answered',
    () async {
      final transport = FakeTransport();
      final client = HelperClient(
        transport: transport,
        delay: (_) async {},
        requestTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(client.disconnect);
      await client.connect();

      // The socket is open and the helper is silent — stuck on the disk, on
      // its own await, on a database that will not answer. Nothing but the
      // waiting itself can say so.
      await expectLater(
        client.request<Map<String, Object?>>(type: 'query_history'),
        throwsA(isA<HelperDisconnectedException>()),
      );
    },
  );

  /// The plaque «helper не отвечает» says only that the helper went. The
  /// console's journal says why, as `console: … did not start` does:
  /// `docs/records/2026-10-30-launch-mark-report.md`.
  group('why the connection went', () {
    Future<(FakeTransport, HelperClient, List<String>)> connected({
      Duration requestTimeout = const Duration(seconds: 30),
    }) async {
      final transport = FakeTransport();
      final notes = <String>[];
      final client = HelperClient(
        transport: transport,
        delay: (_) => Completer<void>().future,
        requestTimeout: requestTimeout,
        note: notes.add,
      );
      addTearDown(client.disconnect);
      await client.connect();
      return (transport, client, notes);
    }

    test('a helper silent past the limit is named with the route', () async {
      final (_, client, notes) = await connected(
        requestTimeout: const Duration(milliseconds: 20),
      );

      await expectLater(
        client.request<Object?>(type: 'describe_hooks'),
        throwsA(isA<HelperDisconnectedException>()),
      );
      await pumpEventQueue();

      expect(notes, [
        'helper: no answer to describe_hooks in 20 ms, '
            'the window closed the connection',
      ]);
    });

    test('a helper closing its end says so', () async {
      final (transport, _, notes) = await connected();

      await transport.latest.breakFromServer();
      await pumpEventQueue();

      expect(notes, ['helper: the helper closed the connection']);
    });

    test('a failing socket names its error', () async {
      final (transport, _, notes) = await connected();

      transport.latest.fail(const SocketException('Connection reset'));
      await pumpEventQueue();

      expect(notes, [
        'helper: the connection failed: SocketException: Connection reset',
      ]);
    });

    test('a line that is not the protocol is named', () async {
      final (transport, _, notes) = await connected();

      transport.latest.emit('not json');
      await pumpEventQueue();

      expect(notes, [
        'helper: a line that is not the protocol, '
            'the window closed the connection',
      ]);
    });

    test('the window letting go notes nothing', () async {
      final (_, client, notes) = await connected();

      await client.disconnect();
      await pumpEventQueue();

      expect(notes, isEmpty);
    });
  });

  test(
    'a snapshot this build cannot read costs one snapshot, not the connection',
    () async {
      final transport = FakeTransport();
      final client = HelperClient(transport: transport, delay: (_) async {});
      addTearDown(client.disconnect);
      await client.connect();

      final snapshot = client.snapshots.first;
      final connection = transport.latest;
      // A helper newer than this build: the pressure it names is not in the
      // vocabulary this build was compiled with. Reconnecting would only fetch
      // the same word again, five seconds apart, forever.
      connection.emit(_snapshotLine(memoryPressure: 'squeezed'));
      await pumpEventQueue();

      expect(transport.connectCount, 1);
      connection.emit(_snapshotLine(cpuPercent: 77.5));
      expect((await snapshot).host.cpuPercent, 77.5);
    },
  );

  test(
    'disconnects during initial backoff and safely reconnects the same client',
    () async {
      final transport = FakeTransport()..failNextConnections(1);
      final backoffStarted = Completer<void>();
      final blockedBackoff = Completer<void>();
      final client = HelperClient(
        transport: transport,
        delay: (_) {
          backoffStarted.completeIfPending();
          return blockedBackoff.future;
        },
      );
      addTearDown(() async {
        blockedBackoff.completeIfPending();
        await client.disconnect();
      });

      final initialConnect = client.connect();
      final disconnected = expectLater(
        initialConnect,
        throwsA(isA<HelperDisconnectedException>()),
      );
      await backoffStarted.future;
      await client.disconnect();

      await disconnected;
      await client.connect();
    },
  );

  test('overlapping disconnects join the same teardown', () async {
    final closeGate = Completer<void>();
    final oldConnection = FakeConnection(
      autoRespondToHello: false,
      closeGate: closeGate.future,
    );
    final transport = FakeTransport()..enqueueConnection(oldConnection);
    final client = HelperClient(transport: transport, delay: (_) async {});
    addTearDown(() async {
      closeGate.completeIfPending();
      await client.disconnect();
    });

    final initialConnect = client.connect();
    final initialDisconnect = expectLater(
      initialConnect,
      throwsA(isA<HelperDisconnectedException>()),
    );
    await oldConnection.helloReceived.future;

    var firstCompleted = false;
    var secondCompleted = false;
    final firstDisconnect = client.disconnect().whenComplete(
      () => firstCompleted = true,
    );
    final secondDisconnect = client.disconnect().whenComplete(
      () => secondCompleted = true,
    );
    await oldConnection.closeStarted.future;
    await Future<void>.delayed(Duration.zero);

    expect(firstCompleted, isFalse);
    expect(secondCompleted, isFalse);

    closeGate.complete();
    await Future.wait([firstDisconnect, secondDisconnect]);
    await initialDisconnect;
  });

  test('connect waits for teardown and old cleanup cannot close its new generation', () async {
    final closeGate = Completer<void>();
    final oldConnection = FakeConnection(
      autoRespondToHello: false,
      closeGate: closeGate.future,
    );
    final newConnection = FakeConnection();
    final transport = FakeTransport()
      ..enqueueConnection(oldConnection)
      ..enqueueConnection(newConnection);
    final client = HelperClient(transport: transport, delay: (_) async {});
    addTearDown(() async {
      closeGate.completeIfPending();
      await client.disconnect();
    });
    final states = <HelperConnectionState>[];
    final stateSubscription = client.states.listen(states.add);
    addTearDown(stateSubscription.cancel);

    final initialConnect = client.connect();
    final initialDisconnect = expectLater(
      initialConnect,
      throwsA(isA<HelperDisconnectedException>()),
    );
    await oldConnection.helloReceived.future;

    final firstDisconnect = client.disconnect();
    final secondDisconnect = client.disconnect();
    await oldConnection.closeStarted.future;
    final reconnect = client.connect();

    expect(transport.connectCount, 1);

    closeGate.complete();
    await Future.wait([firstDisconnect, secondDisconnect]);
    await initialDisconnect;
    await reconnect;
    await Future<void>.delayed(Duration.zero);

    expect(oldConnection.isClosed, isTrue);
    expect(newConnection.isClosed, isFalse);
    expect(states.last, HelperConnectionState.connected);
  });

  test(
    'closes a late old connection without disturbing reconnection',
    () async {
      final lateAttempt = Completer<HelperTransportConnection>();
      final lateConnection = FakeConnection();
      final newConnection = FakeConnection();
      final transport = FakeTransport()
        ..enqueueConnectionAttempt(lateAttempt.future)
        ..enqueueConnection(newConnection);
      final client = HelperClient(transport: transport, delay: (_) async {});
      addTearDown(client.disconnect);
      final states = <HelperConnectionState>[];
      final stateSubscription = client.states.listen(states.add);
      addTearDown(stateSubscription.cancel);

      final initialConnect = client.connect();
      final initialDisconnect = expectLater(
        initialConnect,
        throwsA(isA<HelperDisconnectedException>()),
      );
      expect(transport.connectCount, 1);

      final firstDisconnect = client.disconnect();
      final secondDisconnect = client.disconnect();
      final reconnect = client.connect();
      await Future.wait([firstDisconnect, secondDisconnect]);
      await initialDisconnect;
      await reconnect;

      lateAttempt.complete(lateConnection);
      await lateConnection.closeStarted.future;
      await Future<void>.delayed(Duration.zero);

      expect(lateConnection.isClosed, isTrue);
      expect(newConnection.isClosed, isFalse);
      expect(states.last, HelperConnectionState.connected);
    },
  );
}

String _snapshotLine({
  String memoryPressure = 'normal',
  double cpuPercent = 1,
}) => jsonEncode({
  'protocol_version': 1,
  'request_id': null,
  'type': 'snapshot',
  'payload': {
    'captured_at': '2026-08-20T00:00:00Z',
    'host': {
      'captured_at': '2026-08-20T00:00:00Z',
      'cpu_percent': cpuPercent,
      'memory_used_bytes': 1,
      'memory_total_bytes': 2,
      'memory_compressed_bytes': 0,
      'memory_pressure': memoryPressure,
      'swap_delta_bytes': 0,
      'thermal_state': 'nominal',
      'disk_free_bytes': 0,
      'disk_free_percent': 0,
      'user_process_count': 0,
    },
    'agents': <Object?>[],
    'incidents': <Object?>[],
    'settings': {'sleep_mode': 'agents_only'},
  },
});

final class FakeTransport implements HelperTransport {
  final Queue<Object> _outcomes = Queue<Object>();
  final Queue<Future<HelperTransportConnection>> _connectionAttempts =
      Queue<Future<HelperTransportConnection>>();
  final Queue<FakeConnection> _preparedConnections = Queue<FakeConnection>();
  final List<FakeConnection> _connections = [];
  var connectCount = 0;

  FakeConnection get latest => _connections.last;

  void failNextConnections(int count) {
    for (var index = 0; index < count; index += 1) {
      _outcomes.add(StateError('connection failed'));
    }
  }

  void enqueueConnection(FakeConnection connection) {
    _preparedConnections.add(connection);
  }

  void enqueueConnectionAttempt(Future<HelperTransportConnection> attempt) {
    _connectionAttempts.add(attempt);
  }

  @override
  Future<HelperTransportConnection> connect() async {
    connectCount += 1;
    if (_outcomes.isNotEmpty) {
      throw _outcomes.removeFirst();
    }
    if (_connectionAttempts.isNotEmpty) {
      return _connectionAttempts.removeFirst();
    }
    final connection = _preparedConnections.isEmpty
        ? FakeConnection()
        : _preparedConnections.removeFirst();
    _connections.add(connection);
    return connection;
  }
}

final class FakeConnection implements HelperTransportConnection {
  FakeConnection({
    this.autoRespondToHello = true,
    this.closeGate,
    this.helloProtocolVersion = protocolVersion,
    this.refusesSubscription = false,
  });

  final bool autoRespondToHello;
  final int helloProtocolVersion;

  /// A helper too old for the route, or one that cannot open the stream. It
  /// answers the handshake and then never sends a thing.
  final bool refusesSubscription;
  final Future<void>? closeGate;
  final StreamController<String> _lines = StreamController<String>();
  final Completer<void> helloReceived = Completer<void>();
  final Completer<void> closeStarted = Completer<void>();
  Future<void>? _closeFuture;
  var _closed = false;

  bool get isClosed => _closed;

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<void> get done => _lines.done;

  @override
  void send(String line) {
    final request = ProtocolCodec.decodeRequest(line);
    if (request.type == 'hello') {
      helloReceived.completeIfPending();
      if (!autoRespondToHello) return;
      scheduleMicrotask(() {
        if (helloProtocolVersion != protocolVersion) {
          emit(
            jsonEncode({
              'protocol_version': helloProtocolVersion,
              'request_id': request.requestId,
              'type': 'hello',
              'error': {
                'code': 'unsupported_protocol_version',
                'message': 'The helper speaks protocol version '
                    '$helloProtocolVersion.',
              },
            }),
          );
          return;
        }
        emit(
          jsonEncode({
            'protocol_version': protocolVersion,
            'request_id': request.requestId,
            'type': 'hello',
            'payload': <String, Object?>{'protocol_version': protocolVersion},
          }),
        );
      });
    } else if (request.type == 'subscribe_snapshots') {
      scheduleMicrotask(() {
        emit(
          jsonEncode({
            'protocol_version': 1,
            'request_id': request.requestId,
            'type': 'subscribed',
            if (refusesSubscription)
              'error': {
                'code': 'unknown_request',
                'message': 'This helper does not know that route.',
              }
            else
              'payload': <String, Object?>{},
          }),
        );
      });
    }
  }

  void emit(String line) {
    if (!_closed) _lines.add(line);
  }

  Future<void> breakFromServer() => _close();

  /// The socket failing under the stream, as a reset connection does.
  void fail(Object error) {
    if (!_closed) _lines.addError(error);
  }

  @override
  Future<void> close() => _close();

  Future<void> _close() => _closeFuture ??= _performClose();

  Future<void> _performClose() async {
    if (_closed) return;
    closeStarted.completeIfPending();
    await closeGate;
    _closed = true;
    await _lines.close();
  }
}

extension on Completer<void> {
  void completeIfPending() {
    if (!isCompleted) complete();
  }
}
