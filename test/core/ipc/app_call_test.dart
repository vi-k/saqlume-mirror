import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/ipc/app_call.dart';
import 'package:saqlume/core/ipc/helper_client.dart';

import '../../support/fake_helper.dart';

void main() {
  group('AppCall.fromJson', () {
    test('testAnAppCallEventBecomesAnAppCall', () {
      final event = jsonDecode(
        File('protocol/fixtures/app-call-event.jsonl').readAsStringSync(),
      );
      final call = AppCall.fromJson(
        (event as Map<String, Object?>)['payload']! as Map<String, Object?>,
      );

      expect(call.callId, '6F1C2A0E-1B7D-4C55-9E0B-3D2A9F1E7C44');
      expect(call.name, 'capture');
      expect(call.arguments, {'surface': 'window', 'scale': 2});
      expect(
        call.expiresAt,
        DateTime.fromMillisecondsSinceEpoch(1792411205000, isUtc: true),
      );
    });

    test('a call without an expiry is still a call', () {
      final call = AppCall.fromJson({
        'call_id': 'a',
        'name': 'describe_app',
        'arguments': <String, Object?>{},
      });

      expect(call.expiresAt, isNull);
    });

    test('an expiry written as a float is read as the same millisecond', () {
      final call = AppCall.fromJson({
        'call_id': 'a',
        'name': 'describe_app',
        'arguments': <String, Object?>{},
        'expires_at': 1792411205000.0,
      });

      expect(call.expiresAt?.millisecondsSinceEpoch, 1792411205000);
    });

    test('anything but a named call with object arguments is refused', () {
      const good = {
        'call_id': 'a',
        'name': 'capture',
        'arguments': <String, Object?>{},
      };
      final bad = <Map<String, Object?>>[
        {...good}..remove('call_id'),
        {...good, 'call_id': 7},
        {...good, 'call_id': ''},
        {...good}..remove('name'),
        {...good, 'name': 7},
        {...good, 'name': ''},
        {...good}..remove('arguments'),
        {...good, 'arguments': 'x'},
        {...good, 'arguments': <Object?>[]},
        {...good, 'expires_at': 'soon'},
      ];
      for (final payload in bad) {
        expect(
          () => AppCall.fromJson(payload),
          throwsFormatException,
          reason: '$payload',
        );
      }
    });
  });

  group('answering a call', () {
    late FakeHelper helper;
    late HelperClient client;

    setUp(() async {
      helper = FakeHelper();
      client = HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      );
      addTearDown(client.disconnect);
      await client.connect();
    });

    test('a result goes out alone, with no error key', () async {
      await client.answerAppCall('c-1', result: {'path': '/captures/1.png'});

      final sent = helper.requests.last;
      expect(sent.type, 'app_call_done');
      expect(sent.payload, {
        'call_id': 'c-1',
        'result': {'path': '/captures/1.png'},
      });
    });

    test('an empty result is still a result, not an absence', () async {
      await client.answerAppCall('c-1', result: const {});

      expect(helper.requests.last.payload, {
        'call_id': 'c-1',
        'result': <String, Object?>{},
      });
    });

    test('an error goes out alone, with no result key', () async {
      await client.answerAppCall('c-2', error: 'capture_failed');

      expect(helper.requests.last.payload, {
        'call_id': 'c-2',
        'error': 'capture_failed',
      });
    });

    test('both or neither is a programming error and sends nothing', () {
      final before = helper.requests.length;

      expect(
        () => client.answerAppCall('c-3', result: {}, error: 'x'),
        throwsArgumentError,
      );
      expect(() => client.answerAppCall('c-3'), throwsArgumentError);
      expect(helper.requests.length, before);
    });

    test('a window answer reaches the helper side of the fake', () async {
      final asked = helper.callTheWindow('describe_app', {'x': 1});
      final call = await client.appCalls.first;
      expect(call.name, 'describe_app');
      expect(call.arguments, {'x': 1});

      await client.answerAppCall(call.callId, result: {'pid': 42});

      expect(await asked, {'pid': 42});
    });

    test('a refusal reaches the helper side as an error map', () async {
      final asked = helper.callTheWindow('capture', {});
      final call = await client.appCalls.first;

      await client.answerAppCall(call.callId, error: 'capture_disabled');

      expect(await asked, {'error': 'capture_disabled'});
    });

    test('the fake answers no_window when no window is connected', () async {
      await client.disconnect();

      expect(await helper.callTheWindow('describe_app', {}), {
        'error': 'no_window',
      });
    });

    test('the fake answers app_timeout when the window leaves', () async {
      final asked = helper.callTheWindow('describe_app', {});
      await client.appCalls.first;

      await client.disconnect();

      expect(await asked, {'error': 'app_timeout'});
    });

    test('an answer with the connection down does not throw', () async {
      await client.disconnect();

      await client.answerAppCall('c-4', result: {'late': true});
      await client.answerAppCall('c-5', error: 'app_timeout');
    });
  });
}
