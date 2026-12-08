import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/ipc/helper_client.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

/// The two sections that read the history answer rather than the snapshot.
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<void> open(
    WidgetTester tester, {
    required DashboardSection section,
    required Map<String, Object?> snapshot,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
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
    controller.openSection(section);
    await tester.pumpAndSettle();
  }



  testWidgets('separates what is open now from what already recovered', (
    tester,
  ) async {
    helper.reply('query_incidents', {
      'incidents': [
        incidentJson(),
        incidentJson(
          id: 'incident-9',
          ruleId: 'host.swap_growth',
          status: 'recovered',
          message: 'Swap stopped growing.',
          openedAt: '2026-08-24T08:40:00.000Z',
        ),
      ],
    });

    await open(
      tester,
      section: DashboardSection.alerts,
      snapshot: snapshotJson(incidents: [incidentJson()]),
    );

    expect(find.text('Memory pressure is high.'), findsOneWidget);
    expect(find.text('Swap stopped growing.'), findsOneWidget);
    expect(find.text('Earlier'), findsOneWidget);
    // How long ago it opened belongs to an incident that is still open; on a
    // finished one the headline says how long the trouble lasted instead. The
    // rule is named the way the owner reads it, and this one — recorded under an
    // identifier no catalogue entry matches — is shown as it came.
    expect(
      find.text('Warning · host.swap_growth · recovered'),
      findsOneWidget,
    );
  });

  testWidgets('admits what an older helper cannot answer', (tester) async {
    helper.refuse(
      'query_incidents',
      code: 'unknown_request',
      message: 'Unknown saqlume request type',
    );

    await open(
      tester,
      section: DashboardSection.alerts,
      snapshot: snapshotJson(incidents: [incidentJson()]),
    );

    expect(find.text('Memory pressure is high.'), findsOneWidget);
    expect(
      find.textContaining('cannot answer for incidents that already recovered'),
      findsOneWidget,
    );
  });







  testWidgets('says so plainly when nothing is wrong', (tester) async {
    await open(
      tester,
      section: DashboardSection.alerts,
      snapshot: snapshotJson(),
    );

    expect(find.text('Nothing is wrong right now.'), findsOneWidget);
    expect(find.text('Earlier'), findsNothing);
  });
}
