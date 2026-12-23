import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/prepare_preset_images.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

void main() {
  // Isolate replies need real async time, outside testWidgets' fake clock.
  setUpAll(preparePresetImages);
  late FakeHelper helper;
  late FakeNativeHost host;

  setUp(() {
    helper = FakeHelper();
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<AppController> open(
    WidgetTester tester, {
    DateTime? now,
    Map<String, Object?>? snapshot,
    Duration staleGrace = AppController.defaultStaleGrace,
  }) async {
    final opened = await openWindow(
      tester,
      helper,
      centreOnly: true,
      now: now,
      snapshot: snapshot,
      staleGrace: staleGrace,
    );
    return opened.controller;
  }

  /// A block of the panel names a place inside the section, because three of
  /// the blocks are drawn on one page and the one he clicked can be a screen
  /// down. The overview scrolls to it; a place this build cannot name leaves
  /// the page where it opened.
  testWidgets('the overview scrolls to the place the panel names', (
    tester,
  ) async {
    await open(tester, snapshot: snapshotJson());
    double offset() => tester
        .widget<Scrollable>(
          find
              .descendant(
                of: find.byKey(const Key('window-centre')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .controller!
        .offset;
    expect(offset(), 0);

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'saqlume/window',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('openSection', {
              'section': 'overview',
              'anchor': 'memory',
            }),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();

    expect(offset(), greaterThan(0), reason: 'the page stayed at the top');
    expect(find.textContaining('Memory in use,'), findsOneWidget);
  });

  /// The machine's states are the third card and the furthest down of the
  /// three, so the block that names them is the one whose address is worth
  /// nothing if it is not carried: without it a click on the panel's «Machine»
  /// left the owner at the top of the page, looking for a chart he had just
  /// been looking at.
  testWidgets('the overview scrolls to the machine states', (tester) async {
    await open(tester, snapshot: snapshotJson());
    double offset() => tester
        .widget<Scrollable>(
          find
              .descendant(
                of: find.byKey(const Key('window-centre')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .controller!
        .offset;
    expect(offset(), 0);

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'saqlume/window',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('openSection', {
              'section': 'overview',
              'anchor': 'machine',
            }),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();

    expect(offset(), greaterThan(0), reason: 'the page stayed at the top');
    expect(find.textContaining('Heat,'), findsOneWidget);
  });

  /// The same, asked for before the page has anything to draw.
  ///
  /// This is the case the owner met: the section opened and stayed at the top.
  /// A window that has not had its first snapshot yet shows a line of text
  /// instead of the page, and that page holds none of the places — so the
  /// address was read, marked as shown and thrown away a moment before the
  /// place it named existed.
  testWidgets('the overview scrolls to a place drawn after the address came', (
    tester,
  ) async {
    await open(tester);
    double offset() => tester
        .widget<Scrollable>(
          find
              .descendant(
                of: find.byKey(const Key('window-centre')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .controller!
        .offset;
    expect(offset(), 0);

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'saqlume/window',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('openSection', {
              'section': 'overview',
              'anchor': 'memory',
            }),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();

    expect(offset(), greaterThan(0), reason: 'the page stayed at the top');
    expect(find.textContaining('Memory in use,'), findsOneWidget);
  });

  testWidgets('a place this build cannot name leaves the page where it is', (
    tester,
  ) async {
    await open(tester, snapshot: snapshotJson());

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'saqlume/window',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('openSection', {
              'section': 'overview',
              'anchor': 'invented',
            }),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();

    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
  });

  /// «Новый ярлык…» on a session's row in the panel: the host carries the
  /// folder and the session along with the place, and the card of sections
  /// reads them off the controller.
  testWidgets('the panel\'s new section arrives with its folder and session', (
    tester,
  ) async {
    final controller = await open(tester, snapshot: snapshotJson());
    Future<void> say(Map<String, Object?> arguments) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'saqlume/window',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('openSection', arguments),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
    }

    await say({
      'section': 'settings',
      'anchor': 'agentSections',
      'folder': '~/d/tez',
      'session': 'a',
    });

    expect(controller.section, DashboardSection.settings);
    expect(controller.sectionAsk, (folder: '~/d/tez', session: 'a'));

    // Any other opening is about something else.
    await say({'section': 'overview'});
    expect(controller.sectionAsk, isNull);
  });

  /// A section a later host names is no section rather than a crash.
  testWidgets('a section this build cannot name is ignored', (tester) async {
    await open(tester, snapshot: snapshotJson());

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'saqlume/window',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('openSection', {'section': 'invented'}),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();

    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
  });

  testWidgets('opens every section in the centre', (tester) async {
    await open(tester, snapshot: snapshotJson());

    expect(find.byKey(DashboardSection.overview.key), findsOneWidget);
    for (final section in DashboardSection.values) {
      await hostSays(tester, 'openSection', {'section': section.name});
      expect(find.byKey(section.key), findsOneWidget, reason: section.name);
    }
  });

  /// «View → World» opens the world the way «View → Alerts» opens the
  /// alerts: by the section's name on the wire.
  testWidgets('openSection world shows the world page', (tester) async {
    await open(tester, snapshot: snapshotJson());

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'saqlume/window',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('openSection', {'section': 'world'}),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('section-world')), findsOneWidget);
    // No world yet: the page offers to create one.
    expect(find.text('Create'), findsOneWidget);
  });

  /// The menu's item for the world says it in the owner's language, with
  /// the rest of «View».
  testWidgets('the view menu is told the word for the world', (tester) async {
    await open(
      tester,
      snapshot: snapshotJson(settings: settingsJson(language: 'ru')),
    );

    final words =
        host.calls.lastWhere((call) => call.method == 'setMenuWords').arguments
            as Map<Object?, Object?>;
    expect(words['viewWorld'], 'Мир');
  });

  testWidgets('marks the data stale when the helper stops answering', (
    tester,
  ) async {
    await open(
      tester,
      now: DateTime.parse('2026-08-24T09:02:00.000Z'),
      snapshot: snapshotJson(),
      // The clock here stands still; the grace has its cases in
      // `app_controller_test.dart`.
      staleGrace: Duration.zero,
    );

    expect(find.textContaining('not answering'), findsNothing);

    await helper.breakConnection();
    // Cancelling a subscription to a closed stream finishes on a real event
    // loop turn, which fake async does not provide on its own.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'The data on screen was captured 2 minutes ago. '
        'The saqlume helper is not answering.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('asks about the registration again when the helper goes away', (
    tester,
  ) async {
    await open(tester, snapshot: snapshotJson());
    expect(find.text('Open Login Items'), findsNothing);

    // Turning the item off in Login Items looks exactly like a helper that
    // crashed: the socket stops answering either way, and only the registration
    // tells them apart. Asked once at start-up, it answered "enabled" for as
    // long as the window stayed open, and closing and reopening the panel
    // changed nothing — the panel is ordered out, not rebuilt.
    host.reply('helperStatus', 'requires_approval');
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.text('Open Login Items'), findsOneWidget);
  });

  testWidgets('drops the approval warning once the helper answers again', (
    tester,
  ) async {
    await open(tester, snapshot: snapshotJson());
    host.reply('helperStatus', 'requires_approval');
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('Open Login Items'), findsOneWidget);

    // The other half of the same question. Allowing the item again brings the
    // helper back, and a warning that outlives the condition is worse than one
    // that never appeared: it contradicts the live dashboard under it.
    host.reply('helperStatus', 'enabled');
    helper.acceptsConnections = true;
    helper.allowReconnect();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.text('Open Login Items'), findsNothing);
  });

  testWidgets('offers the approval action while macOS holds the helper', (
    tester,
  ) async {
    host.reply('helperStatus', 'requires_approval');

    await open(tester, snapshot: snapshotJson());

    expect(find.text('Open Login Items'), findsOneWidget);
    await tester.tap(find.text('Open Login Items'));
    await tester.pumpAndSettle();
    expect(
      host.calls.map((call) => call.method),
      contains('showLoginItemsSettings'),
    );
  });

  /// Taken off by the owner, and kept off: said as it is, with the press
  /// that brings it back, and not as a wait (task 430).
  testWidgets('says the helper is taken off, with the press that registers', (
    tester,
  ) async {
    host.reply('helperStatus', 'withdrawn');
    helper.acceptsConnections = false;

    await open(tester);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'The helper is unregistered: saqlume measures nothing and hears '
        'nothing from the agents.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Waiting for the saqlume helper to answer.'),
      findsNothing,
    );
    final press = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Register helper'),
    );
    expect(press.onPressed, isNotNull);
  });

  /// The ordinary wait is still said, once the registration says the helper
  /// is not taken off.
  testWidgets('waits for a helper that is registered', (tester) async {
    helper.acceptsConnections = false;

    await open(tester);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(
      find.text('Waiting for the saqlume helper to answer.'),
      findsOneWidget,
    );
  });

  testWidgets('the window draws the made-up day the host remembered', (
    tester,
  ) async {
    host.reply('madeUpCharts', true);
    final controller = await open(tester, snapshot: snapshotJson());

    expect(controller.madeUpCharts, isTrue);
  });

  testWidgets('keeps the dashboard when a command is refused', (tester) async {
    helper.refuse(
      'query_history',
      code: 'store_unavailable',
      message: 'The saqlume helper cannot read its database.',
    );
    final controller = await open(tester, snapshot: snapshotJson());

    await controller.refreshHistory();
    await tester.pumpAndSettle();

    expect(
      find.text('The saqlume helper cannot read its database.'),
      findsOneWidget,
    );
    expect(find.text('Processor'), findsOneWidget);
  });
}
