import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

/// What a notice is for is being read and acted on. An error naming a method
/// channel or a protocol code is something the owner has to carry somewhere
/// else — a note, a message, a search — and a label he cannot select is a
/// sentence he has to retype off the screen by eye.
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  /// Raises a real operation error: the panel asks, the helper refuses, and the
  /// refusal lands in the notice strip the way any failed command does.
  Future<AppController> openWithError(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    helper.refuse(
      'check_for_updates',
      code: 'update_check_failed',
      message: 'No implementation found for method helperStatus on channel '
          'com.saqlume/native_control',
    );
    final controller = AppController(
      client: HelperClient(transport: helper, delay: helper.waitBeforeReconnect),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    await controller.checkForUpdates();
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('an error can be selected', (tester) async {
    final controller = await openWithError(tester);

    expect(controller.operationError, isNotNull);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            (widget.data ?? '').contains('com.saqlume/native_control'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an error can be copied whole', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final controller = await openWithError(tester);

    await tester.tap(find.byTooltip('Copy error'));
    await tester.pumpAndSettle();

    expect(copied, controller.operationError);
    expect(copied, contains('com.saqlume/native_control'));
  });

  testWidgets('nothing to copy when nothing has failed', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(transport: helper, delay: helper.waitBeforeReconnect),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();

    expect(controller.operationError, isNull);
    expect(find.byTooltip('Copy error'), findsNothing);
  });
}
