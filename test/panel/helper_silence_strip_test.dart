import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/panel/helper_silence_strip.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/panel_app.dart';
import '../support/snapshot_fixtures.dart';

/// The strip over the panel while the helper sends nothing: the owner's
/// choice of 2026-11-04, «Полоса + происшествие». The rows below keep what
/// they last showed; the strip says how long, and when the helper last spoke.
void main() {
  late FakeHelper helper;

  setUp(() => helper = FakeHelper());

  Future<({AppController controller, void Function(int) beats})> open(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(280, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var now = DateTime.parse(fixedCapturedAt);
    void Function()? beat;
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => now,
      speaksToHost: false,
      ticker: noTicker,
      silenceBeat: (every, tick) {
        beat = tick;
        return () => beat = null;
      },
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(PanelApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        settings: settingsJson(language: 'ru'),
        agents: [agentSessionJson(name: 'saqlume', tty: 'ttys001')],
      ),
    );
    await tester.pumpAndSettle();
    return (
      controller: controller,
      beats: (int count) {
        for (var i = 0; i < count; i++) {
          now = now.add(const Duration(seconds: 5));
          beat?.call();
        }
      },
    );
  }

  testWidgets('a helper silent for two minutes is said over the rows', (
    tester,
  ) async {
    final panel = await open(tester);
    expect(find.byType(HelperSilenceStrip), findsNothing);

    panel.beats(24);
    await tester.pump();

    expect(find.text('Helper отвечает медленно · 2 мин'), findsOneWidget);
    final heard = DateFormat.Hm('ru')
        .format(DateTime.parse(fixedCapturedAt).toLocal());
    expect(find.text('Последний ответ $heard'), findsOneWidget);
    // The rows stay, with what they last showed.
    expect(find.text('saqlume'), findsOneWidget);
    expect(
      tester.getRect(find.byType(HelperSilenceStrip)).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('saqlume')).top),
      reason: 'the strip stands over the rows, not on them',
    );
  });

  testWidgets('the next snapshot takes the strip down', (tester) async {
    final panel = await open(tester);
    panel.beats(24);
    await tester.pump();
    expect(find.byType(HelperSilenceStrip), findsOneWidget);

    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await tester.pumpAndSettle();

    expect(find.byType(HelperSilenceStrip), findsNothing);
  });

  /// A helper that cannot be reached at all is not slow, and the strip does
  /// not say it is.
  testWidgets('a helper gone from the socket is said not to answer', (
    tester,
  ) async {
    final panel = await open(tester);

    await helper.breakConnection();
    // Cancelling a subscription to a closed stream finishes on a real event
    // loop turn, which fake async does not provide on its own.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    panel.beats(12);
    await tester.pumpAndSettle();

    expect(find.text('Helper не отвечает · 1 мин'), findsOneWidget);
  });
}
