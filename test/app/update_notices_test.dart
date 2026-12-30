import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/console/bottom_memory.dart';
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';

import '../support/centre_app.dart';
import '../support/fake_bottom_store.dart';
import '../support/fake_console_pty.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_consoles.dart';

/// The two lines over the consoles about new releases (task 520): the question
/// asked once, and the release that is out.
void main() {
  late FakeHelper helper;
  late NoLinkOpener opener;

  setUp(() {
    helper = FakeHelper()
      ..reply('answer_update_checks', const {})
      ..reply('dismiss_release', const {});
    opener = NoLinkOpener();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<AppController> open(
    WidgetTester tester,
    Map<String, Object?> updates, {
    double width = 1400,
  }) async {
    tester.view.physicalSize = Size(width, 1000);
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
    final world = FakeConsoleWorld();
    final conductor = ConsoleConductor(runtime: world.runtime());
    addTearDown(conductor.dispose);
    addTearDown(world.cleanUp);
    await tester.pumpWidget(
      CentreApp(
        controller: controller,
        consoles: (
          world: world,
          conductor: conductor,
          links: ConsoleLinks(
            opener: opener,
            home: '/Users/owner',
            hostNames: const {},
            note: world.journal.add,
            exists: (_) => false,
            beep: () {},
          ),
          bottoms: BottomMemory(store: FakeBottomStore()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(updates: updates));
    await tester.pumpAndSettle();
    return controller;
  }

  final question = find.textContaining('Check once a day whether');
  final release = find.text('saqlume 0.6.1 is out, you have 0.6.0.');

  List<Map<String, Object?>> sent(String type) => [
    for (final request in helper.requests)
      if (request.type == type) request.payload,
  ];

  for (final (button, on) in [('Check', true), ('Not needed', false)]) {
    testWidgets('«$button» answers the question and takes it away at once', (
      tester,
    ) async {
      await open(tester, updatesJson(ask: true));
      expect(question, findsOneWidget);

      helper.hold('answer_update_checks');
      await tester.tap(find.text(button));
      await tester.pump();
      expect(question, findsNothing);
      helper.letGo('answer_update_checks');
      await tester.pumpAndSettle();

      expect(sent('answer_update_checks'), [
        {'on': on},
      ]);
      // A snapshot taken before the answer asks nothing again.
      helper.publish(snapshotJson(updates: updatesJson(ask: true)));
      await tester.pumpAndSettle();
      expect(question, findsNothing);
    });
  }

  testWidgets('an answer the helper refused brings the question back', (
    tester,
  ) async {
    final controller = await open(tester, updatesJson(ask: true));
    helper.refuse('answer_update_checks', code: 'failed', message: 'No room');
    await tester.tap(find.text('Not needed'));
    await tester.pumpAndSettle();

    expect(question, findsOneWidget);
    expect(controller.operationError, isNotNull);
  });

  testWidgets('the page of a new release opens, and its line stays', (
    tester,
  ) async {
    await open(tester, updatesJson(newer: '0.6.1'));
    expect(release, findsOneWidget);
    expect(question, findsNothing);

    await tester.tap(find.text('Open the release page'));
    await tester.pumpAndSettle();
    expect(opener.asked, [
      Uri.parse('https://github.com/vi-k/saqlume-mirror/releases/tag/v0.6.1'),
    ]);
    expect(release, findsOneWidget);
  });

  testWidgets('a release put away is told of no more, the next one is', (
    tester,
  ) async {
    await open(tester, updatesJson(newer: '0.6.1'));
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(release, findsNothing);
    expect(sent('dismiss_release'), [
      {'version': '0.6.1'},
    ]);

    helper.publish(snapshotJson(updates: updatesJson(newer: '0.6.2')));
    await tester.pumpAndSettle();
    expect(find.text('saqlume 0.6.2 is out, you have 0.6.0.'), findsOneWidget);
  });

  testWidgets('a release the helper could not put away comes back', (
    tester,
  ) async {
    await open(tester, updatesJson(newer: '0.6.1'));
    helper.refuse('dismiss_release', code: 'failed', message: 'No room');
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(release, findsOneWidget);
  });

  testWidgets('in a narrow window the buttons go under the words', (
    tester,
  ) async {
    await open(tester, updatesJson(ask: true), width: 480);
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('Not needed')).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(question).dy),
    );
  });

  testWidgets('between the panels of a laptop they stay beside the words', (
    tester,
  ) async {
    await open(tester, updatesJson(ask: true), width: 643);
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('Not needed')).dx,
      greaterThan(tester.getTopRight(question).dx),
    );
  });
}
