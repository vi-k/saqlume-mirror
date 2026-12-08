import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/world_runner.dart';
import 'package:saqlume/world/world_store.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/grow_here.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart' show openWindow;

/// What the host tells the window on its own: the terminal the
/// owner is looking at, which this window relays to the helper, and whether
/// the window is in the owner's sight. The host speaks over `saqlume/window`,
/// and the test speaks as the host.
void main() {
  late FakeHelper helper;
  late FakeNativeHost native;

  setUp(() {
    helper = FakeHelper();
    native = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<void> hostSays(WidgetTester tester, MethodCall call) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'saqlume/window',
      const StandardMethodCodec().encodeMethodCall(call),
      (_) {},
    );
    await tester.pump();
  }

  List<Object?> reported() => helper.requests
      .where((request) => request.type == 'set_owner_terminal')
      .map((request) => request.payload['tty'])
      .toList();

  testWidgets('the terminal the host names reaches the helper', (tester) async {
    await openWindow(
      tester,
      helper,
      centreOnly: true,
      snapshot: snapshotJson(),
    );

    await hostSays(
      tester,
      const MethodCall('ownerTerminalChanged', {'tty': 'ttys041'}),
    );
    await hostSays(
      tester,
      const MethodCall('ownerTerminalChanged', {'tty': null}),
    );
    // Not a shape this build reads: no terminal rather than a crash.
    await hostSays(
      tester,
      const MethodCall('ownerTerminalChanged', {'tty': 7}),
    );
    await hostSays(tester, const MethodCall('ownerTerminalChanged', 'ttys041'));

    expect(reported(), ['ttys041', null, null]);
  });

  testWidgets('the World is shown only while the window is in sight', (
    tester,
  ) async {
    // Covered as the window starts: the host says so when asked.
    native.reply('windowInSight', false);
    final runner = WorldRunner(
      growWorld: growHere,
      store: MemoryWorldStore(),
      newSeed: () => 1,
    );
    addTearDown(runner.dispose);
    await openWindow(
      tester,
      helper,
      centreOnly: true,
      snapshot: snapshotJson(),
      worldRunner: runner,
    );
    await hostSays(
      tester,
      const MethodCall('openSection', {'section': 'world'}),
    );
    expect(runner.shown, isFalse);

    await hostSays(tester, const MethodCall('windowInSight', {'shown': true}));
    expect(runner.shown, isTrue);
    await hostSays(tester, const MethodCall('windowInSight', {'shown': false}));
    expect(runner.shown, isFalse);
    // Not a shape this build reads: nothing changes.
    await hostSays(tester, const MethodCall('windowInSight', {'shown': 'yes'}));
    await hostSays(tester, const MethodCall('windowInSight', true));
    expect(runner.shown, isFalse);
  });
}
