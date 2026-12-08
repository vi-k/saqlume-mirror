import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/native/native_control.dart' show StatusAppearance;

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

/// How long the helper has sent nothing, counted for the strip over the panel.
///
/// On 2026-11-04 the helper stood still for eleven minutes on a battery at
/// 3 %. Its socket still took connections and answered the handshake, so the
/// window reconnected each time a question timed out and sat «connected» over
/// rows that had stopped moving. A snapshot every cycle is what a working
/// helper does, and their absence is what this counts.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  /// A controller whose clock and beat are both in the case's hand.
  Future<
    ({
      AppController controller,
      void Function(Duration) wait,
      Duration? Function() beatEvery,
      DateTime Function() now,
    })
  >
  watched({Map<String, Object?>? snapshot}) async {
    var now = DateTime.parse(fixedCapturedAt);
    void Function()? beat;
    Duration? period;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      silenceBeat: (every, tick) {
        period = every;
        beat = tick;
        return () {
          beat = null;
          period = null;
        };
      },
    );
    addTearDown(controller.dispose);
    await controller.start();
    await pumpEventQueue();
    helper.publish(snapshot ?? snapshotJson());
    await pumpEventQueue();
    return (
      controller: controller,
      // Time passes a beat at a time, as the real one does; a beat that comes
      // late is a stretch the Mac spent asleep.
      wait: (Duration length) {
        now = now.add(length);
        beat?.call();
      },
      beatEvery: () => period,
      now: () => now,
    );
  }

  test('a helper that sends nothing for a minute is said to be slow', () async {
    final watch = await watched();
    final heard = watch.now();
    final step = watch.beatEvery()!;

    for (
      var waited = Duration.zero;
      waited + step < AppController.helperSlowAfter;
      waited += step
    ) {
      watch.wait(step);
    }
    expect(watch.controller.helperSilence, isNull, reason: 'not yet a minute');

    watch.wait(step);

    expect(watch.controller.helperSilence, AppController.helperSlowAfter);
    expect(watch.controller.helperLastHeard, heard);
    expect(
      watch.controller.isConnected,
      isTrue,
      reason: 'the socket is up all along, which is the whole trouble',
    );
  });

  /// The rows a silent helper left behind say nothing of the machine now,
  /// and a block wearing the machine's colour goes grey with the strip that
  /// says so, not green over a machine nobody measures (the review of task
  /// 54 by codex, 2026-12-03).
  test('a silent helper leaves the machine\'s colour unmeasured until it '
      'speaks again', () async {
    final watch = await watched();
    final step = watch.beatEvery()!;
    expect(watch.controller.machineAppearance, StatusAppearance.healthy);

    while (watch.controller.helperSilence == null) {
      watch.wait(step);
    }
    expect(watch.controller.machineAppearance, StatusAppearance.disconnected);

    helper.publish(snapshotJson(incidents: [incidentJson()]));
    await pumpEventQueue();
    expect(watch.controller.machineAppearance, StatusAppearance.warning);
  });

  test('the next snapshot takes the silence down', () async {
    final watch = await watched();
    final step = watch.beatEvery()!;
    for (var i = 0; i < 20; i++) {
      watch.wait(step);
    }
    expect(watch.controller.helperSilence, isNotNull);

    helper.publish(snapshotJson());
    await pumpEventQueue();

    expect(watch.controller.helperSilence, isNull);
    expect(watch.controller.helperLastHeard, watch.now());
  });

  /// A lid shut for an hour is not an hour of silence: the window's first
  /// look after it would say «slow, an hour» until the helper's next cycle.
  test('a sleep between two beats is not silence', () async {
    final watch = await watched();
    final step = watch.beatEvery()!;

    watch.wait(const Duration(hours: 1));
    expect(watch.controller.helperSilence, isNull);

    // The stretch across the sleep counted as a little, not as nothing: a
    // window whose own beat comes late under load still gets there.
    var beats = 0;
    while (watch.controller.helperSilence == null) {
      watch.wait(step);
      beats += 1;
    }
    expect(
      beats,
      lessThan(AppController.helperSlowAfter.inSeconds ~/ step.inSeconds),
    );
  });

  test('with watching off there is nothing to count', () async {
    final watch = await watched(
      snapshot: snapshotJson(settings: settingsJson(monitoringEnabled: false)),
    );

    expect(watch.beatEvery(), isNull, reason: 'no beat while nothing comes');
  });

  test(
    'the strip is redrawn when its minutes change, not every beat',
    () async {
      final watch = await watched();
      final step = watch.beatEvery()!;
      var told = 0;
      watch.controller.addListener(() => told += 1);

      for (var i = 0; i < 2 * 60 ~/ step.inSeconds; i++) {
        watch.wait(step);
      }

      // Up at one minute, and again at two.
      expect(told, 2);
    },
  );

  test('a helper gone from the socket is still counted', () async {
    final watch = await watched();
    final step = watch.beatEvery()!;

    await helper.breakConnection();
    await pumpEventQueue();
    for (var i = 0; i < 12; i++) {
      watch.wait(step);
    }

    expect(watch.controller.isConnected, isFalse);
    expect(watch.controller.helperSilence, AppController.helperSlowAfter);
  });
}
