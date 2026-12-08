import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/shared/charts/metric_chart.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

/// The dashboard keeps the charts; process details belong to the compact panel.
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<void> open(WidgetTester tester, Map<String, Object?> snapshot) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshot);
    await tester.pumpAndSettle();
  }

  /// The scroll view puts up no boundary of its own and neither does the chart
  /// library, so both charts used to share one layer with the whole page: any
  /// dirty pixel — a turn of the wheel, the «updated N ago» line ticking over —
  /// redrew both of them whole, gradients, axes and all.
  testWidgets('each chart is drawn in a layer of its own', (tester) async {
    await open(tester, snapshotJson());

    expect(find.byType(MetricChart), findsNWidgets(2));
    for (final chart in find.byType(MetricChart).evaluate()) {
      // Inside the card, not somewhere far above it: a boundary the framework
      // happens to put around the whole route says nothing about whether the
      // page and the chart share a layer.
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.byWidget(chart.widget),
            matching: find.byType(Card),
          ),
          matching: find.ancestor(
            of: find.byWidget(chart.widget),
            matching: find.byType(RepaintBoundary),
          ),
        ),
        findsAtLeastNWidgets(1),
      );
    }
  });

  testWidgets('processes stay out of the dashboard overview', (tester) async {
    await open(
      tester,
      snapshotJson(
        topConsumers: [
          topConsumerJson(
            programName: 'WindowServer',
            cpuCores: 0.45,
            origin: 'system',
          ),
          topConsumerJson(programName: 'dart', cpuCores: 1.5),
        ],
      ),
    );

    expect(find.text('WindowServer'), findsNothing);
    expect(find.text('dart'), findsNothing);
    expect(find.text('yours'), findsNothing);
    expect(find.text('system'), findsNothing);
    expect(find.byType(MetricChart), findsNWidgets(2));
  });
}
