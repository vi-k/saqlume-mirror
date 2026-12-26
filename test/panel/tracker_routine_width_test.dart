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
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/tracker_routine_block.dart';
import 'package:saqlume/panel/compact_block.dart' show panelSidePadding;
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_routine_words.dart';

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

  /// The block of [tasks] at [now] in a 260 point panel, and then [check].
  Future<void> inNarrowPanel(
    WidgetTester tester,
    String language,
    DateTime now,
    List<RoutineTaskSummary> Function(String project) tasksOf,
    void Function(List<RoutineTaskSummary> tasks) check,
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
    final tasks = tasksOf(project);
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
                      TrackerRoutineBlock(
                        kind: tasks.first.kind,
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
      check(tasks);
    });
  }

  /// The one line of task [number] whose words [has] takes.
  RenderParagraph lineOf(
    WidgetTester tester,
    String key,
    bool Function(String said) has,
  ) {
    final line = find.descendant(
      of: find.byKey(ValueKey('tracker-periodic-$key')),
      matching: find.byWidgetPredicate(
        (widget) => widget is RichText && has(widget.text.toPlainText()),
      ),
    );
    expect(line, findsOneWidget);
    return tester.renderObject<RenderParagraph>(line);
  }

  // What the run does now is the end of the line, and beside «when you're
  // away» an ellipsis took it first (review of the pause of task 152).
  for (final language in ['ru', 'en']) {
    testWidgets('what a run goes by is whole in a 260 point panel, $language', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 15, 9);
      final words = lookupAppLocalizations(Locale(language));
      await inNarrowPanel(
        tester,
        language,
        now,
        (project) =>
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
              return RoutineTaskSummary(
                project: project,
                key: 'r${index + 1}',
                title: 'The full tier of the models while away',
                status: RoutineStatus.open,
                runner: RoutineRunner.command,
                rule: rule,
                when: 'away',
                phase: RoutinePhase.command,
                run: '${index + 1}-1',
                lowered: lowered,
                paused: by == null ? null : RoutinePause(by: by, since: now),
              );
            }).toList(),
        (tasks) {
          for (final task in tasks) {
            final note = routineRunNote(words, task)!;
            final drawn = lineOf(
              tester,
              task.key,
              (said) => said.endsWith(note),
            );
            expect(
              drawn.didExceedMaxLines,
              isFalse,
              reason: drawn.text.toPlainText(),
            );
          }
        },
      );
    });

    // Task 426, choice B of question 8: the key is the first words of the
    // rule's line; one of 40 characters takes the rule's words behind «…»,
    // and what stands after them stays whole.
    testWidgets('a key of 40 characters opens the line, and why the run '
        'stands is whole in a 260 point panel, $language', (tester) async {
      final now = DateTime.utc(2026, 12, 15, 9);
      final words = lookupAppLocalizations(Locale(language));
      const key = 'the-full-tier-of-the-models-while-away-1';
      expect(key.length, 40);
      await inNarrowPanel(
        tester,
        language,
        now,
        (project) => [
          RoutineTaskSummary(
            project: project,
            key: key,
            title: 'The full tier of the models while away',
            status: RoutineStatus.open,
            runner: RoutineRunner.command,
            rule: 'every 10m',
            when: 'away',
            phase: RoutinePhase.command,
            run: '$key-1',
            paused: RoutinePause(by: const [LoadPauseBy.hot], since: now),
          ),
        ],
        (tasks) {
          final note = routineRunNote(words, tasks.single)!;
          final tail = lineOf(tester, key, (said) => said.endsWith(note));
          expect(
            tail.didExceedMaxLines,
            isFalse,
            reason: tail.text.toPlainText(),
          );
          final head = lineOf(tester, key, (said) => said.startsWith('@'));
          expect(head.text.toPlainText(), startsWith('@$key · '));
          expect(head.didExceedMaxLines, isTrue, reason: 'cut by «…»');
        },
      );
    });

    testWidgets('the day of the next run shows beside a rule once a month in a '
        '260 point panel, $language (task 335)', (tester) async {
      final next = DateTime(2027, 2, 28, 9);
      await inNarrowPanel(
        tester,
        language,
        DateTime(2027, 2, 15, 9),
        (project) => [
          RoutineTaskSummary(
            project: project,
            key: 'mail',
            title: 'Report',
            status: RoutineStatus.open,
            runner: RoutineRunner.command,
            rule: 'at 09:00 monthly 31',
            next: next,
          ),
        ],
        (_) {
          // The day stands whole after the rule, which «…» cuts first
          // (task 426: the key before the rule leaves it less room).
          final day = lineOf(tester, 'mail', (said) => said.contains('28'));
          expect(
            day.didExceedMaxLines,
            isFalse,
            reason: day.text.toPlainText(),
          );
          final head = lineOf(tester, 'mail', (said) => said.startsWith('@'));
          expect(head.text.toPlainText(), startsWith('@mail · '));
        },
      );
    });
  }
}
