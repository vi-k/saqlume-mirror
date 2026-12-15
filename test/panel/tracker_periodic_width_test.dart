// The SF font is read from macOS's own fonts: a Linux runner has none.
@Tags(['macos'])
library;

import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/periodic_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/tracker_periodic_block.dart';
import 'package:saqlume/panel/compact_block.dart' show panelSidePadding;
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_periodic_words.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';
import '../support/todo_io.dart';

/// SF itself, the face the window sets its words in, under the names the
/// framework's macOS text asks for: whether a row's line fits the panel is a
/// matter of this face's widths.
final _sf = File('/System/Library/Fonts/SFNS.ttf');

const _families = [
  'FlutterTest',
  'Roboto',
  'CupertinoSystemText',
  'CupertinoSystemDisplay',
  '.SF Pro Text',
  '.SF Pro Display',
  '.AppleSystemUIFont',
];

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final bytes = _sf.readAsBytesSync();
    for (final family in _families) {
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  // What the run does now is the end of the line, and beside «when you're
  // away» an ellipsis took it first (review of the pause of task 152).
  for (final language in ['ru', 'en']) {
    testWidgets('what a run goes by is whole in a 260 point panel, $language', (
      tester,
    ) async {
      final root = Directory.systemTemp.createTempSync('periodic_width_test');
      addTearDown(() => root.deleteSync(recursive: true));
      final project = root.resolveSymbolicLinksSync();
      Directory('$project/.git').createSync();
      Directory('$project/.tracker').createSync();
      final helper = FakeHelper()
        ..reply('tracker_list', {
          'project': project,
          'exists': true,
          'revision': 1,
          'items': const <Object?>[],
          'aliases': <String, Object?>{},
          'notes': null,
        });
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        ticker: noTicker,
      );
      addTearDown(controller.dispose);
      final tracker = TrackerBook(controller);
      addTearDown(tracker.dispose);
      await tester.runAsync(() async {
        await controller.start();
        await pumpEventQueue();
      });
      final now = DateTime.utc(2026, 12, 15, 9);
      final tasks =
          [
            for (final rule in ['every 10m', 'daily 09:00'])
              for (final (lowered, by) in const [
                (true, null),
                (false, <LoadPauseBy>[]),
                (false, [LoadPauseBy.hot]),
                (false, [LoadPauseBy.onBattery]),
                (false, [LoadPauseBy.ownerBack]),
              ])
                (rule: rule, lowered: lowered, by: by),
          ].indexed.map((entry) {
            final (index, (:rule, :lowered, :by)) = entry;
            return PeriodicTaskSummary(
              project: project,
              number: index + 1,
              title: 'The full tier of the models while away',
              status: PeriodicStatus.open,
              runner: PeriodicRunner.command,
              rule: rule,
              when: 'away',
              phase: PeriodicPhase.command,
              run: '${index + 1}-1',
              lowered: lowered,
              paused: by == null ? null : PeriodicPause(by: by, since: now),
            );
          }).toList();
      final book = TodoBook(
        settle: const Duration(hours: 1),
        finder: findTodoAtOnce,
      );
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await closingTodoBook(tester, () => book, () async {
        book.showProject(project);
        await withClock(Clock.fixed(now), () async {
          await tester.pumpWidget(
            MaterialApp(
              theme: saqlumeTheme,
              locale: Locale(language),
              localizationsDelegates: localizationDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Material(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 260 - 2 * panelSidePadding,
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        TrackerPeriodicBlock(
                          book: book,
                          tasks: tasks,
                          tracker: tracker,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.runAsync(pumpEventQueue);
          await tester.pumpAndSettle();
        });
        final words = lookupAppLocalizations(Locale(language));
        for (final task in tasks) {
          final note = periodicRunNote(words, task)!;
          final line = find.descendant(
            of: find.byKey(ValueKey('tracker-periodic-${task.number}')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is RichText &&
                  widget.text.toPlainText().endsWith(note),
            ),
          );
          expect(line, findsOneWidget, reason: note);
          final drawn = tester.renderObject<RenderParagraph>(line);
          expect(
            drawn.didExceedMaxLines,
            isFalse,
            reason: drawn.text.toPlainText(),
          );
        }
      });
    });
  }
}
