import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/native_window_memory.dart';

import '../support/fake_native_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reads and writes the layout through the host', () async {
    final host = FakeNativeHost()
      ..reply('windowLayout', '{"left":[]}')
      ..reply('rememberWindowLayout', null);
    const memory = NativeWindowMemory();

    expect(await memory.read(), '{"left":[]}');
    await memory.write('{"right":[]}');

    expect(host.calls.map((call) => call.method), [
      'windowLayout',
      'rememberWindowLayout',
    ]);
    expect(host.calls.last.arguments, {'layout': '{"right":[]}'});
  });

  test('a host that refuses lets the refusal reach the controller', () async {
    FakeNativeHost().fail('windowLayout', PlatformException(code: 'gone'));

    await expectLater(
      const NativeWindowMemory().read(),
      throwsA(isA<PlatformException>()),
    );
  });
}
