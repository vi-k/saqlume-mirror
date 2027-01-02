// The SF font is read from macOS's own fonts: a Linux runner has none.
@Tags(['macos'])
library;

import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/load_desk_presses.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeDarkTheme;
import 'package:saqlume/core/model/project_queue.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/queues_block.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/shared/window_measure.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';

/// The heading of a queue in the panel at its narrowest, in the window's own
/// face (task 598): a queue held with a row of commands waiting has more to
/// say than there is room for, and gives up its words and never its name.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final bytes = File('/System/Library/Fonts/SFNS.ttf').readAsBytesSync();
    for (final family in const [
      'FlutterTest',
      'Roboto',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
      '.SF Pro Text',
      '.SF Pro Display',
      '.AppleSystemUIFont',
    ]) {
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  Map<String, Object?> command(String token, int position) => {
    'token': token,
    'position': position,
    'cwd': '/p/app',
    'label': 'land.sh $token',
    'command': ['scripts/land.sh'],
    'since': fixedCapturedAt,
  };

  const name = 'the queue of landings with a long name';
  const sides = EdgeInsets.only(
    left: 5 - (panelSidePadding - agentsSectionReach),
    right: 6 - (panelSidePadding - agentsSectionReach),
  );

  Future<void> pump(
    WidgetTester tester, {
    required String language,
    required double width,
    required double scale,
    required bool held,
    int waiting = 12,
    int places = 1,
    bool free = false,
    bool asked = false,
  }) async {
    final shown = ShownProject()..show('/p/app');
    addTearDown(shown.dispose);
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    final queue = ProjectQueue.tryFromJson(
      queueJson(
        name: name,
        places: places,
        held: held,
        holders: [
          if (!free)
            {...command('t1', 1), 'place': 1, 'held_since': fixedCapturedAt},
        ],
        waiting: [for (var i = 1; i <= waiting; i++) command('w$i', i)],
      ),
    )!;
    await withClock(
      Clock.fixed(DateTime.parse(fixedCapturedAt)),
      () => tester.pumpWidget(
        MaterialApp(
          theme: saqlumeDarkTheme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale(language),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: scale,
            maxScaleFactor: scale,
            child: child!,
          ),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SingleChildScrollView(
                  child: QueuesBlock(
                    shown: shown,
                    window: window,
                    panel: PanelTab.queues,
                    sectionSides: sides,
                    queues: [queue],
                    proposals: [
                      if (asked)
                        QueueProposal.tryFromJson(queueProposalJson())!,
                    ],
                    onAnswer: (_, {required allow}) {},
                    presses: (queue) => LoadDeskPresses(
                      shown: () => queue.desk,
                      ask: (_, _) => Future.value(const {}),
                      changed: () {},
                      after: (limit, end) => () {},
                      words: () => lookupAppLocalizations(Locale(language)),
                      describe: (error) => '$error',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder heading() =>
      find.byKey(const ValueKey('section-heading-queue:/p/app\u0000$name'));
  Finder inHeading(Finder what) =>
      find.descendant(of: heading(), matching: what);

  for (final language in ['ru', 'en']) {
    for (final scale in [1.0, 1.3]) {
      for (final held in [true, false]) {
        testWidgets('the name is left at the narrowest, $language, scale '
            '$scale, held $held', (tester) async {
          const width = 260 - 2 * panelSidePadding;
          await pump(
            tester,
            language: language,
            width: width,
            scale: scale,
            held: held,
          );
          expect(tester.takeException(), isNull);
          final left = tester.getRect(inHeading(find.text(name)));
          expect(left.width, greaterThanOrEqualTo(48));
          // The button that holds is the last on the heading, and what the
          // block counts with is the room there is.
          final button = tester.getRect(
            find.byKey(const Key('queue:/p/app\u0000$name\u0000load-hold')),
          );
          expect(
            button.right - left.left,
            moreOrLessEquals(
              sectionHeadingRoom(width, sides, const WindowMeasure()),
              epsilon: 0.5,
            ),
          );
        });
      }

      // Review 1 of the task: a free queue had no shorter words to go to.
      testWidgets('the name of a free queue of many places is left, $language, '
          'scale $scale', (tester) async {
        for (final panel in [200.0, 260.0]) {
          await pump(
            tester,
            language: language,
            width: panel - 2 * panelSidePadding,
            scale: scale,
            held: false,
            free: true,
            waiting: 0,
            places: 16,
          );
          expect(tester.takeException(), isNull, reason: '$panel');
          expect(
            tester.getSize(inHeading(find.text(name))).width,
            greaterThanOrEqualTo(48),
            reason: '$panel',
          );
          expect(inHeading(find.textContaining('16')), findsOneWidget);
        }
      });

      testWidgets('both answers to what a session asks are whole, $language, '
          'scale $scale', (tester) async {
        for (final panel in [200.0, 260.0, 520.0]) {
          final width = panel - 2 * panelSidePadding;
          await pump(
            tester,
            language: language,
            width: width,
            scale: scale,
            held: false,
            asked: true,
          );
          expect(tester.takeException(), isNull, reason: '$panel');
          final decline = tester.getRect(
            find.byKey(const Key('queue-decline-ask-1')),
          );
          final allow = tester.getRect(
            find.byKey(const Key('queue-allow-ask-1')),
          );
          expect(allow.right, lessThanOrEqualTo(width), reason: '$panel');
          expect(decline.left, greaterThan(0), reason: '$panel');
          expect(allow.overlaps(decline), isFalse, reason: '$panel');
          if (panel == 520) expect(allow.top, decline.top);
          await tester.pump(const Duration(seconds: 1));
        }
      });

      testWidgets('all is said where there is room, $language, scale $scale', (
        tester,
      ) async {
        await pump(
          tester,
          language: language,
          width: 520,
          scale: scale,
          held: true,
          waiting: 2,
        );
        final words = lookupAppLocalizations(Locale(language));
        expect(tester.takeException(), isNull);
        expect(inHeading(find.text(words.loadDeskHeld)), findsOneWidget);
        expect(
          inHeading(
            find.text(words.loadDeskTaken(1, 1) + words.loadDeskWaiting(2)),
          ),
          findsOneWidget,
        );
      });
    }
  }
}
