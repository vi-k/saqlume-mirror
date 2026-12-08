import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/native/native_control.dart';

/// Stands in for the AppKit side of `com.saqlume/native_control`.
final class FakeNativeHost {
  FakeNativeHost() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, _handle);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null),
    );
  }

  static const _channel = MethodChannel(NativeControl.channelName);

  final List<MethodCall> calls = [];
  final Map<String, Object?> _replies = {};
  final Map<String, Object> _failures = {};

  void reply(String method, Object? result) => _replies[method] = result;

  void fail(String method, Object failure) => _failures[method] = failure;

  /// Stops refusing this method. A case about trying again needs the second
  /// attempt to be able to succeed.
  void worksAgain(String method) => _failures.remove(method);

  /// Holds this method's answers until [letGo]. A case about what the window
  /// shows while macOS is thinking has to be able to keep it thinking.
  void hold(String method) => _held.add(method);

  /// Answers everything held on this method, in the order it arrived.
  void letGo(String method) {
    _held.remove(method);
    for (final waiting in _waiting.remove(method) ?? <Completer<void>>[]) {
      waiting.complete();
    }
  }

  final Set<String> _held = {};
  final Map<String, List<Completer<void>>> _waiting = {};

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    if (_held.contains(call.method)) {
      final waiting = Completer<void>();
      _waiting.putIfAbsent(call.method, () => []).add(waiting);
      await waiting.future;
    }
    final failure = _failures[call.method];
    if (failure != null) throw failure;
    return _replies[call.method];
  }
}
