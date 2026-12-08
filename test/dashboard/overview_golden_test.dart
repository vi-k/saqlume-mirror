@Tags(['macos'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/golden_clock.dart';
import '../support/snapshot_fixtures.dart';

/// The overview in each of the four states the machine's light distinguishes.
///
/// The clock is fixed and so is every timestamp, so the images say something
/// about the layout and nothing about the day they were taken.
void main() {
  goldensNeedUTC();

  const now = fixedCapturedAt;

  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'enabled')
      ..reply('setMenuWords', null);
    helper.reply(
      'query_host_series',
      hostSeriesJson(bucketSeconds: 120, buckets: _dayOfBuckets),
    );
  });

  /// What the images are taken through. Named once because the case that checks
  /// a card fell inside the picture has to mean the same rectangle the picture
  /// was cut to.
  /// Tall enough to capture all three charts, which each take their own line.
  const frame = Size(1100, 2200);

  Future<void> capture(
    WidgetTester tester, {
    required Map<String, Object?> snapshot,
    required String name,
    Finder? mustFitInFrame,
  }) async {
    // The pictures judge the code, so they are taken in one light rather than in
    // whatever light the machine is set to. The theme is the owner's setting
    // now, and every snapshot below names it.
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.view.physicalSize = frame;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(now),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshot);
    await tester.pumpAndSettle();
    // A golden proves what is inside the frame and says nothing about what fell
    // out of it. The block below the chart was supplied with a real list for a
    // wave and never appeared in a single image, and nothing failed — the
    // picture simply ended above it.
    if (mustFitInFrame != null) {
      final rect = tester.getRect(mustFitInFrame);
      expect(
        rect.bottom,
        lessThanOrEqualTo(frame.height),
        reason: 'the picture ends above this, so the golden does not guard it',
      );
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../goldens/overview-$name.png'),
    );
  }

  testWidgets('quiet machine, nothing running', (tester) async {
    await capture(tester, snapshot: snapshotJson(), name: 'healthy');
  });

  testWidgets('two agents at work', (tester) async {
    await capture(
      tester,
      name: 'agents',
      // The final chart must remain inside the frame.
      mustFitInFrame: find.byKey(const Key('thermal-chart')),
      snapshot: snapshotJson(
        host: hostSampleJson(cpuPercent: 46.2, memoryPressure: 'normal'),
        agents: [
          agentSessionJson(),
          agentSessionJson(
            id: 'session-2',
            vendor: 'claude',
            state: 'idleInferred',
            cwdBasename: 'notes',
          ),
        ],
        // The tile says what is held rather than what was asked for, so one
        // image has to carry a Mac that is actually being held.
        settings: settingsJson(lidHoldEnabled: true),
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          isHoldingLid: true,
          lidRefusal: null,
        ),
        // Process data still travels in the snapshot but is shown only in the panel.
        topConsumers: [
          topConsumerJson(
            programName: 'WindowServer',
            cpuCores: 0.45,
            origin: 'system',
          ),
          topConsumerJson(programName: 'dart', cpuCores: 0.34),
          topConsumerJson(programName: 'node', cpuCores: 0.15),
        ],
      ),
    );
  });

  /// Russian words are longer, and length is what a picture catches: text that
  /// overflows its tile, a label clipped mid-word, a row that no longer fits.
  /// One image rather than four of them — the layout is the same in every state,
  /// and doubling the set would catch the same thing four times over.
  testWidgets('the same machine, read in Russian', (tester) async {
    await capture(
      tester,
      name: 'russian',
      snapshot: snapshotJson(
        settings: settingsJson(
          language: 'ru',
          theme: 'light',
          lidHoldEnabled: true,
        ),
        // The longest line the tile can carry, in the language whose words are
        // longest — which is the whole reason this image exists.
        sleep: sleepStateJson(
          isPreventingSystemSleep: true,
          lidRefusal: 'thermal',
        ),
        host: hostSampleJson(cpuPercent: 46.2, memoryPressure: 'warning'),
        agents: [agentSessionJson()],
        topConsumers: [
          topConsumerJson(
            programName: 'WindowServer',
            cpuCores: 0.45,
            origin: 'system',
          ),
          topConsumerJson(programName: 'dart', cpuCores: 0.34),
        ],
      ),
    );
  });

  testWidgets('a warning is waiting', (tester) async {
    await capture(
      tester,
      name: 'warning',
      snapshot: snapshotJson(
        host: hostSampleJson(cpuPercent: 71.4, memoryPressure: 'warning'),
        agents: [agentSessionJson()],
        incidents: [incidentJson()],
      ),
    );
  });

  testWidgets('a critical incident is open', (tester) async {
    await capture(
      tester,
      name: 'critical',
      snapshot: snapshotJson(
        host: hostSampleJson(
          cpuPercent: 96.8,
          memoryPressure: 'critical',
          thermalState: 'serious',
          diskFreeBytes: 3 * 1024 * 1024 * 1024,
          diskFreePercent: 2,
        ),
        agents: [agentSessionJson()],
        incidents: [
          incidentJson(),
          incidentJson(
            id: 'incident-2',
            ruleId: 'host.disk_free',
            severity: 'critical',
            message: 'Less than 3 GB of disk space is free.',
          ),
        ],
      ),
    );
  });
}

/// A day of two-minute buckets — what the helper answers for a day-wide window
/// — with a shape that makes a changed chart obvious in the image.
///
/// Three and a half hours of it are missing, because that is what a stopped
/// helper looks like and the chart has to show it as a break rather than as a
/// slope across the outage.
List<Map<String, Object?>> get _dayOfBuckets {
  final end = DateTime.parse(fixedCapturedAt);
  return [
    for (var index = 720; index > 0; index -= 1)
      if (index < 500 || index > 605)
        hostSeriesBucketJson(
          start: end.subtract(Duration(minutes: 2 * index)).toIso8601String(),
          lidDisplayState: index < 200
              ? 1
              : index < 300
              ? 2
              : index < 400
              ? 3
              : 1,
          cpuPercentAverage: 12 + (index % 60) * 0.96,
          cpuPercentPeak: 20 + (index % 60) * 1.24,
        ),
  ];
}
