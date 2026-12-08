import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/shared/charts/metric_chart.dart';
import 'package:saqlume/shared/charts/state_chart.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/panel_app.dart';
import '../support/snapshot_fixtures.dart';

void main() {
  final now = DateTime.utc(2026, 9, 10, 9);
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    helper.reply(
      'query_host_series',
      hostSeriesJson(
        bucketSeconds: 1200,
        buckets: [
          for (final minute in [0, 20, 40])
            {
              ...hostSeriesBucketJson(
                start: now
                    .subtract(Duration(minutes: 60 - minute))
                    .toIso8601String(),
                cpuPercentAverage: minute == 0 ? 10 : 50,
                cpuPercentPeak: minute == 0 ? 30 : 70,
                memoryUsedBytesAverage:
                    (minute == 0 ? 12 : 20) * 1024 * 1024 * 1024,
                memoryUsedBytesPeak:
                    (minute == 0 ? 16 : 24) * 1024 * 1024 * 1024,
                memoryCompressedBytesAverage:
                    (minute == 0 ? 3 : 5) * 1024 * 1024 * 1024,
                hasNameService: minute == 0,
              ),
              'thermal_state': minute == 0 ? 'nominal' : 'serious',
              'lid_closed': minute != 0,
            },
        ],
      ),
    );
  });

  Future<AppController> open(
    WidgetTester tester, {
    required bool panel,
    String language = 'en',
  }) async {
    tester.view.physicalSize = panel
        ? const Size(360, 1000)
        : const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      speaksToHost: !panel,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      panel
          ? PanelApp(controller: controller)
          : CentreApp(controller: controller),
    );
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        capturedAt: now.toIso8601String(),
        settings: settingsJson(language: language),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Offset atFraction(WidgetTester tester, Finder chart, double fraction) {
    final rect = tester.getRect(chart);
    final widget = tester.widget(chart);
    final inset = widget is MetricChart ? widget.leftInset : 0.0;
    return Offset(
      rect.left + inset + (rect.width - inset) * fraction,
      rect.top + 10,
    );
  }

  final cursors = find.byKey(const Key('chart-cursor-line'));
  final tooltip = find.byKey(const Key('chart-value-tooltip'));

  for (final panel in [false, true]) {
    testWidgets('one time across all ${panel ? 'panel' : 'dashboard'} charts', (
      tester,
    ) async {
      await open(tester, panel: panel);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final cpu = find.byType(MetricChart).first;
      await mouse.moveTo(atFraction(tester, cpu, 0.25));
      await tester.pump();
      expect(cursors, findsNWidgets(6));
      expect(tooltip, findsOneWidget);
      expect(find.text('Average: 40%'), findsOneWidget);
      expect(find.text('Peak: 60%'), findsOneWidget);
      for (final element in [
        ...find.byType(MetricChart).evaluate(),
        ...find.byType(StateChart).evaluate(),
      ]) {
        final chart = find.byWidget(element.widget);
        final line = find.descendant(of: chart, matching: cursors);
        expect(
          tester.getRect(line).center.dx,
          closeTo(atFraction(tester, chart, 0.25).dx, 1),
        );
      }
      final network = find.byKey(const Key('network-chart'));
      await mouse.moveTo(atFraction(tester, network, 0.5));
      await tester.pump();
      expect(cursors, findsNWidgets(6));
      expect(tooltip, findsOneWidget);
      expect(find.text('Network: unavailable'), findsOneWidget);
      expect(find.text('Average: 40%'), findsNothing);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(cursors, findsNothing);
      expect(tooltip, findsNothing);
    });
  }

  testWidgets('holding the pointer shows only the selected state tooltip', (
    tester,
  ) async {
    await open(tester, panel: true);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      atFraction(tester, find.byKey(const Key('network-chart')), 0.5),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Network: unavailable'), findsOneWidget);
    expect(
      find.text('DNS configuration: 0 absent in red; 1 available in green.'),
      findsNothing,
    );
  });

  testWidgets('memory tooltip describes both lines in bytes', (tester) async {
    await open(tester, panel: true);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(atFraction(tester, find.byType(MetricChart).last, 0.25));
    await tester.pump();
    expect(find.text('Average: 18 GB'), findsOneWidget);
    expect(find.text('Compressed: 4.5 GB'), findsOneWidget);
    final bounds = tester.getRect(tooltip);
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(bounds.right, lessThanOrEqualTo(360));
    expect(bounds.bottom, lessThanOrEqualTo(1000));
  });

  testWidgets('a missing interval has no interpolated readings or states', (
    tester,
  ) async {
    helper.reply(
      'query_host_series',
      hostSeriesJson(
        bucketSeconds: 60,
        buckets: [
          for (final minutes in [60, 5])
            hostSeriesBucketJson(
              start: now.subtract(Duration(minutes: minutes)).toIso8601String(),
            ),
        ],
      ),
    );
    await open(tester, panel: true);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    for (final chart in [
      find.byType(MetricChart).first,
      find.byKey(const Key('network-chart')),
    ]) {
      await mouse.moveTo(atFraction(tester, chart, 0.5));
      await tester.pump();
      expect(cursors, findsNWidgets(6));
      expect(find.text('No data'), findsOneWidget);
      expect(find.textContaining('Average:'), findsNothing);
      expect(find.textContaining('Network:'), findsNothing);
    }
  });

  for (final (language, lid, heat) in [
    ('ru', 'Крышка: откр', 'Нагрев: номинальный'),
  ]) {
    testWidgets('state values are localized in $language', (tester) async {
      await open(tester, panel: true, language: language);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      for (final (kind, value) in [('lid', lid), ('thermal', heat)]) {
        await mouse.moveTo(
          atFraction(tester, find.byKey(Key('$kind-chart')), 0.25),
        );
        await tester.pump();
        expect(find.text(value), findsOneWidget);
      }
    });
  }

  testWidgets('state values change at the transition, not the nearest sample', (
    tester,
  ) async {
    helper.reply('query_incidents', {
      'incidents': [
        incidentJson(
          ruleId: 'swap_growth',
          severity: 'critical',
          status: 'resolved',
          openedAt: now.subtract(const Duration(minutes: 45)).toIso8601String(),
          closedAt: now.subtract(const Duration(minutes: 25)).toIso8601String(),
        ),
      ],
    });
    await open(tester, panel: true);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    for (final (kind, fraction, value) in [
      ('network', 0.32, 'Network: available'),
      ('network', 1 / 3, 'Network: unavailable'),
      ('lid', 0.5, 'Lid: closed'),
      ('thermal', 0.5, 'Heat: serious'),
      ('swap', 0.2, 'Swap: no rapid growth'),
      ('swap', 0.25, 'Swap: critical'),
      ('swap', 35 / 60, 'Swap: no rapid growth'),
    ]) {
      await mouse.moveTo(
        atFraction(tester, find.byKey(Key('$kind-chart')), fraction),
      );
      await tester.pump();
      expect(find.text(value), findsOneWidget);
    }
  });

  testWidgets(
    'hiding the active chart clears the shared cursor on its neighbours',
    (tester) async {
      await open(tester, panel: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(
        atFraction(tester, find.byKey(const Key('thermal-chart')), 0.25),
      );
      await tester.pump();
      expect(cursors, findsNWidgets(6));
      helper.publish(
        snapshotJson(
          capturedAt: now.toIso8601String(),
          settings: settingsJson(
            compactBlocks: [
              compactBlockJson('charts3', shown: false),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MetricChart), findsNWidgets(2));
      expect(find.byType(StateChart), findsNWidgets(2));
      expect(cursors, findsNothing);
      expect(tooltip, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a hovered panel chart still opens its dashboard section on click',
    (tester) async {
      final controller = await open(tester, panel: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final point = atFraction(tester, find.byType(MetricChart).first, 0.25);
      await mouse.moveTo(point);
      await tester.pump();
      expect(tooltip, findsOneWidget);
      await mouse.down(point);
      await mouse.up();
      await tester.pump();
      expect(controller.section, DashboardSection.overview);
      expect(controller.anchor, DashboardAnchor.processor);
    },
  );

  testWidgets(
    'removing hovered charts removes the overlay without lifecycle errors',
    (tester) async {
      await open(tester, panel: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(
        atFraction(tester, find.byType(MetricChart).first, 0.25),
      );
      await tester.pump();
      expect(tooltip, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tooltip, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
