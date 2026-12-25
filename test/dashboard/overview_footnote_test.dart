import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/dashboard/overview/overview_page.dart';
import 'package:saqlume/l10n/app_localizations.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

/// A footnote nobody can read is a line that lies by omission.
///
/// The tile is 160 wide, which leaves its footnote about sixteen Russian
/// characters per line — measured on the owner's screen 2026-09-19, where
/// «Наблюдение включено» arrived as «Наблюдение включ…» and the sentence about a
/// fragile lid hold showed only «Удержание крышки…», the half that says nothing
/// about what to do. `find.text` never noticed: it matches the string the widget
/// was given, whether or not the screen shows it.
///
/// Pixels cannot be asserted here. A widget test has no real fonts, so every
/// glyph is a square of the font size and a width measured in one would be a
/// fact about the test font rather than about the panel. What holds in both
/// worlds is the budget of characters and the number of lines the tile allows,
/// and those are what these cases guard — for the sleep tile, whose footnote is
/// the one the owner is meant to act on.
void main() {
  /// Two lines of about sixteen, minus the slack a word break takes.
  ///
  /// Measured outside the test, in the font the panel actually uses — the
  /// system font at 12 points with Flutter's 0.4 of letter spacing: the line is
  /// 136 points wide, «Наблюдение включено» is 143.6 and «Хрупко: команда не
  /// сработала» is 193.6. So a thirty-two character line is two lines of the
  /// three the tile gives, and never the fourth that would be cut.
  const budget = 32;

  for (final language in ['en', 'ru']) {
    test('every sleep footnote fits the tile in $language', () {
      final words = lookupAppLocalizations(Locale(language));
      final footnotes = <String, String>{
        'sleepLidFragileNoGrant': words.sleepLidFragileNoGrant,
        'sleepLidFragileFailed': words.sleepLidFragileFailed,
        'sleepLidTooHot': words.sleepLidTooHot,
        'sleepLidLowBattery': words.sleepLidLowBattery,
        'sleepLidUnsupported': words.sleepLidUnsupported,
        'sleepLidTimeSpent': words.sleepLidTimeSpent,
        'monitoringOn': words.monitoringOn,
        'monitoringOff': words.monitoringOff,
      };

      for (final footnote in footnotes.entries) {
        expect(
          footnote.value.length,
          lessThanOrEqualTo(budget),
          reason:
              '${footnote.key} in $language is ${footnote.value.length} '
              'characters: «${footnote.value}»',
        );
      }
    });
  }

  /// The agents tile used to name the agents themselves — vendor, a dot, the
  /// folder — and two of those never fit a 160-wide tile, so the owner read half
  /// a folder name and nothing else. What he asks the tile at a glance is how
  /// many of each are running, and a short line each answers it. A vendor
  /// nobody is running is not an answer to that question, so it keeps no line.
  group('the agents tile counts the vendors', () {
    late FakeHelper helper;

    MetricTile countedTile(WidgetTester tester) => tester.widget<MetricTile>(
      find.byWidgetPredicate((widget) => widget is MetricTile && widget.counts != null),
    );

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

    testWidgets('one line each, counted, in the owner\'s order', (tester) async {
      await open(
        tester,
        snapshotJson(
          agents: [
            agentSessionJson(id: 'a', vendor: 'claude'),
            agentSessionJson(id: 'b', vendor: 'claude'),
            agentSessionJson(id: 'c', vendor: 'agy'),
          ],
        ),
      );

      // Codex is not running, so Codex has nothing to say.
      expect(countedTile(tester).counts, [('Claude', 2), ('Antigravity', 1)]);
    });

    // Task 515: the number by the panel's chart is an average, and nothing
    // said why the two differ.
    testWidgets('the processor and memory tiles say theirs is the last '
        'reading', (tester) async {
      await open(tester, snapshotJson());
      final tips = {
        for (final tile in tester.widgetList<MetricTile>(
          find.byType(MetricTile),
        ))
          tile.title: ?tile.valueTooltip,
      };
      const tip = "The last reading.\nThe panel's chart shows an average.";
      expect(tips, {'Processor': tip, 'Memory': tip});
      expect(find.byTooltip(tip), findsNWidgets(2));
    });

    testWidgets('a quiet machine says it with the number alone', (tester) async {
      await open(tester, snapshotJson());

      expect(countedTile(tester).counts, isEmpty);
    });
  });

  /// A column of names with their numbers strung along behind them reads as
  /// prose; the eye wants the numbers under each other, at the edge.
  ///
  /// The names are one letter long on purpose. A test has no real fonts, so
  /// every glyph is a square of the font size and any true name overflows the
  /// row — which is the one case that looked right while the panel was wrong:
  /// on screen «Claude» left its number floating in the middle of the tile.
  testWidgets('a counted tile puts its numbers against the right edge', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: MetricTile.counted(
              title: 'A',
              value: '8',
              counts: [('A', 7), ('B', 1), ('C', 0)],
            ),
          ),
        ),
      ),
    );

    final tile = tester.getRect(find.byType(MetricTile));
    for (final number in ['7', '1', '0']) {
      expect(
        tester.getRect(find.text(number)).right,
        closeTo(tile.right - 12, 1),
        reason: 'the number $number should sit at the tile\'s right padding',
      );
    }
  });

  /// The room a name gets is whatever the number leaves, not half the tile:
  /// «Antigravity» arrived on screen as «Antigravi…» with space to spare.
  testWidgets('a name is given every point the number does not need', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: MetricTile.counted(
              title: 'A',
              value: '8',
              counts: [('A', 7)],
            ),
          ),
        ),
      ),
    );

    final tile = tester.getRect(find.byType(MetricTile));
    final name = tester.getRect(find.text('A').last);
    final number = tester.getRect(find.text('7'));
    // Everything between the left padding and the number is the name's.
    expect(name.left, closeTo(tile.left + 12, 1));
    expect(name.right, closeTo(number.left, 8.5));
  });

  testWidgets('the tile gives its footnote three lines', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MetricTile(
            title: 'Sleep',
            value: 'Held awake, lid included',
            footnote: 'Fragile: no grant',
          ),
        ),
      ),
    );

    final footnote = tester.widget<Text>(find.text('Fragile: no grant'));
    expect(footnote.maxLines, 3);
  });
}
