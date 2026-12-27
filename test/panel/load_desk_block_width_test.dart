// The SF font is read from macOS's own fonts: a Linux runner has none.
@Tags(['macos'])
library;

import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/formatting.dart' show formatDuration;
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart'
    show saqlumeDarkTheme, saqlumeTheme;
import 'package:saqlume/core/model/load_desk.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/routine_task.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/load_desk_block.dart';
import 'package:saqlume/panel/blocks/load_desk_rows.dart';
import 'package:saqlume/panel/compact_block.dart' show panelSidePadding;
import 'package:saqlume/panel/hover_card.dart'
    show HoverCardButtons, LoadRunHoverCard;
import 'package:saqlume/shared/app_buttons.dart' show CardActions, RowAction;

/// SF itself, the face the window sets its words in, under the names the
/// framework's macOS text asks for: whether a reason's line fits the panel is
/// a matter of this face's widths, which the test font's squares would not
/// tell. The decision of task 150 (R2-8, R3-6) measured «outside the queue ·
/// helper did not answer» past the 260 points of the narrowest panel.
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

  LoadSessionRun run(String key, LoadRunWhy why, {String? name}) =>
      LoadSessionRun(
        runKey: key,
        sessionName: name ?? 'TT-2356 team_logger and its long tail of words',
        cwd: '/nowhere/saqlume',
        command: const ['flutter', 'test', '--concurrency=14', 'test/panel'],
        since: DateTime.utc(2026, 8, 20),
        noticedAt: DateTime.utc(2026, 8, 20, 0, 2),
        cores: 12.4,
        why: why,
      );

  final desk = LoadDesk(
    held: true,
    places: 4,
    share: const LoadShare(cpus: 3, memoryMb: 8192),
    holders: [
      LoadHolder(
        token: 't1',
        place: 1,
        sessionName: 'saqlume-150 the long name of a holder that goes on',
        cwd: '/nowhere/saqlume',
        label: 'check.sh --fast',
        command: const ['scripts/check.sh', '--fast'],
        since: DateTime.utc(2026, 8, 20),
        heldSince: DateTime.utc(2026, 8, 20),
        cores: 6.9,
      ),
    ],
    outside: [
      run('a', LoadRunWhy.noWrapper),
      run('b', LoadRunWhy.sandbox),
      run('c', LoadRunWhy.notQueued),
    ],
    cpus: 14,
  );

  // Task 152: at 260 the idle tag, a yielding run's words and the line of
  // the idle queue stand whole; the task's title is cut instead.
  for (final language in ['ru', 'en']) {
    testWidgets('the idle class stands whole in a 260 point panel, $language', (
      tester,
    ) async {
      const routine = LoadRunRoutine(
        project: '/nowhere/saqlume',
        key: 'models',
        title: 'Полный уровень моделей и ещё длинный хвост слов',
        run: 'models-19',
      );
      final idle = LoadDesk(
        held: false,
        places: 2,
        share: const LoadShare(cpus: 7, memoryMb: 16384),
        holders: [
          LoadHolder(
            token: 't1',
            place: 1,
            cwd: '/nowhere/saqlume',
            label: 'models full',
            command: const ['scripts/models_full.sh'],
            since: DateTime.utc(2026, 8, 20),
            heldSince: DateTime.utc(2026, 8, 20),
            stopping: true,
            stoppingBy: 'yield',
            idle: true,
            routine: routine,
          ),
          LoadHolder(
            token: 't2',
            place: 2,
            cwd: '/nowhere/saqlume',
            label: 'models full',
            command: const ['scripts/models_full.sh'],
            since: DateTime.utc(2026, 8, 20),
            heldSince: DateTime.utc(2026, 8, 20),
            idle: true,
            routine: routine,
            pausable: true,
            cores: 2.1,
          ),
        ],
        standing: [
          for (final by in [...LoadPauseBy.values, null])
            LoadStanding(
              token: 's${by?.name}',
              cwd: '/nowhere/saqlume',
              label: 'models full',
              command: const ['scripts/models_full.sh'],
              since: DateTime.utc(2026, 8, 19),
              stoodAt: DateTime.utc(2026, 8, 19, 23, 22),
              by: [?by],
              idle: true,
              routine: routine,
            ),
        ],
        waiting: [
          LoadWaiter(
            token: 'w1',
            position: 1,
            cwd: '/nowhere/saqlume',
            label: 'models full',
            command: const ['scripts/models_full.sh'],
            since: DateTime.utc(2026, 8, 20),
            idle: true,
            routine: routine,
          ),
        ],
      );
      await withClock(Clock.fixed(DateTime.utc(2026, 8, 20, 0, 9)), () async {
        await tester.pumpWidget(
          MaterialApp(
            theme: saqlumeDarkTheme,
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale(language),
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 260 - 2 * panelSidePadding,
                  child: LoadDeskBlock(
                    desk: idle,
                    onPause: (token, {required paused}) {},
                    onStop: (run, {required kill}) {},
                    tasks: const [
                      RoutineTaskSummary(
                        project: '/nowhere/saqlume',
                        key: 'models',
                        title: 'Полный уровень моделей',
                        status: RoutineStatus.open,
                        runner: RoutineRunner.command,
                        run: 'models-19',
                        lowered: true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      });
      expect(tester.takeException(), isNull);
      final words = lookupAppLocalizations(Locale(language));
      for (final said in [
        words.loadRunLoweredTag,
        words.loadRunYielding,
        words.loadDeskStandingGroup,
        for (final by in [...LoadPauseBy.values, null])
          words.loadRunStands(
            loadPauseWord(words, [?by]),
            formatDuration(words, const Duration(minutes: 47)),
          ),
        words.loadDeskIdleGroup,
      ]) {
        final found = find.text(said).evaluate();
        expect(found, isNotEmpty, reason: said);
        for (final element in found) {
          final paragraph = element.renderObject! as RenderParagraph;
          expect(paragraph.didExceedMaxLines, isFalse, reason: said);
          expect(
            paragraph.size.width,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
            ),
            reason: said,
          );
        }
      }
      // The routine's key is whole on every row, whatever stands after it.
      final names = find.textContaining('@models').evaluate();
      expect(names, hasLength(8));
      for (final element in names) {
        final paragraph = element.renderObject! as RenderParagraph;
        final at = paragraph.text.toPlainText().indexOf('@models');
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: at,
                extentOffset: at + '@models'.length,
              ),
            )
            .single;
        expect(box.right, lessThanOrEqualTo(paragraph.size.width));
      }
    });
  }

  // Task 570: at 260 the reason a free place is not given is read whole,
  // on as many lines as it takes, and the tag of a run beyond the places and
  // the heading's count of it are never cut: the session's name is.
  for (final language in ['ru', 'en']) {
    testWidgets('why a place is kept back, and a run beyond the places, stand '
        'whole in a 260 point panel, $language', (tester) async {
      LoadHolder holding(int place, {bool extra = false}) => LoadHolder(
        token: 't$place',
        place: place,
        sessionName: 'saqlume-150 the long name of a holder that goes on',
        cwd: '/nowhere/saqlume',
        label: 'check.sh --fast',
        command: const ['scripts/check.sh', '--fast'],
        since: DateTime.utc(2026, 8, 20),
        heldSince: DateTime.utc(2026, 8, 20),
        cores: 12.4,
        extra: extra,
      );
      final words = lookupAppLocalizations(Locale(language));
      for (final busy in <LoadBusy>[
        const LoadBusyCores(12, 14),
        const LoadBusyMemory(),
      ]) {
        await withClock(
          Clock.fixed(DateTime.utc(2026, 8, 20, 0, 59)),
          () async {
            await tester.pumpWidget(
              MaterialApp(
                theme: saqlumeDarkTheme,
                localizationsDelegates: localizationDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                locale: Locale(language),
                home: Material(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 260 - 2 * panelSidePadding,
                      child: LoadDeskBlock(
                        desk: LoadDesk(
                          held: false,
                          places: 2,
                          holders: [
                            holding(1),
                            holding(2),
                            holding(3, extra: true),
                          ],
                          waiting: [
                            LoadWaiter(
                              token: 'w1',
                              position: 1,
                              cwd: '/nowhere/saqlume',
                              label: 'tlc Queue',
                              command: const ['tlc', 'Queue'],
                              since: DateTime.utc(2026, 8, 20),
                            ),
                          ],
                          cpus: 14,
                          busy: busy,
                        ),
                        onHold: (_) {},
                        onStop: (_, {required kill}) {},
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
        expect(tester.takeException(), isNull);
        for (final said in [
          loadBusyWords(words, busy),
          words.loadRunExtraTag,
          words.loadDeskTakenExtra(3, 2, 1) + words.loadDeskWaiting(1),
        ]) {
          expect(find.text(said), findsOneWidget, reason: said);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(said),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: said);
          expect(
            paragraph.size.height,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicHeight(paragraph.size.width) - 0.5,
            ),
            reason: said,
          );
          expect(
            paragraph.size.width,
            greaterThanOrEqualTo(
              // The reason wraps between words; the other two are one line.
              (said == loadBusyWords(words, busy)
                      ? paragraph.getMinIntrinsicWidth(double.infinity)
                      : paragraph.getMaxIntrinsicWidth(double.infinity)) -
                  0.5,
            ),
            reason: said,
          );
        }
      }
    });
  }

  for (final (theme, shade) in [
    (saqlumeTheme, 'light'),
    (saqlumeDarkTheme, 'dark'),
  ]) {
    for (final language in ['ru', 'en']) {
      // At 260 a run of minutes, as the mock-up drew it; at 300 one of an
      // hour, which its row says in hours alone: see the case below.
      for (final (panel, now) in [
        (260.0, DateTime.utc(2026, 8, 20, 0, 59)),
        (300.0, DateTime.utc(2026, 8, 20, 1, 12)),
      ]) {
        testWidgets('each reason\'s line stands whole on one line, and a '
            'row\'s cores and time stay whole, in a $panel point panel, '
            '$language, $shade', (tester) async {
          await withClock(Clock.fixed(now), () async {
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                localizationsDelegates: localizationDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                locale: Locale(language),
                home: Material(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: panel - 2 * panelSidePadding,
                      child: LoadDeskBlock(desk: desk),
                    ),
                  ),
                ),
              ),
            );
          });
          expect(tester.takeException(), isNull);
          final words = lookupAppLocalizations(Locale(language));
          final lines = [
            for (final why in [
              words.loadRunWhyNoWrapper,
              words.loadRunWhySandbox,
              words.loadRunWhyNotQueued,
            ])
              words.loadRunGroup(why),
          ];
          for (final line in lines) {
            final paragraph = tester.renderObject<RenderParagraph>(
              find.text(line),
            );
            expect(
              paragraph.size.width,
              greaterThanOrEqualTo(
                paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
              ),
              reason: line,
            );
            expect(
              paragraph.size.height,
              lessThanOrEqualTo(
                paragraph.getMaxIntrinsicHeight(double.infinity) + 0.5,
              ),
              reason: line,
            );
          }
          // Beside a long name, the name is cut, never what the run uses.
          final hour = words.loadRunCores('1240%', _length(tester, now));
          final held = words.loadRunCores('690%', _length(tester, now));
          for (final said in [hour, held]) {
            for (final element in find.text(said).evaluate()) {
              final paragraph = element.renderObject! as RenderParagraph;
              expect(paragraph.didExceedMaxLines, isFalse, reason: said);
              expect(
                paragraph.size.width,
                greaterThanOrEqualTo(
                  paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
                ),
                reason: said,
              );
            }
          }
          expect(find.text(hour), findsNWidgets(3));
          expect(find.text(held), findsOneWidget);
        });
      }

      // At 260 a row of the desk says a time past an hour in its larger unit
      // alone, and a holder's stop stands outside half the row: what a run
      // uses and how long it runs stay whole beside its button too (task
      // 150, review 1, finding 7).
      testWidgets('past an hour a row\'s time is in its larger unit, and a '
          'holder\'s stop leaves its words their room, in a 260 point '
          'panel, $language, $shade', (tester) async {
        final now = DateTime.utc(2026, 8, 23, 1, 12);
        LoadHolder holding(int place, Duration length, double cores) =>
            LoadHolder(
              token: 't$place',
              place: place,
              sessionName: 'saqlume-150 the long name of a holder that goes on',
              cwd: '/nowhere/saqlume',
              label: 'check.sh --fast',
              command: const ['scripts/check.sh', '--fast'],
              since: now.subtract(length),
              heldSince: now.subtract(length),
              cores: cores,
            );
        final longDesk = LoadDesk(
          held: false,
          places: 4,
          share: const LoadShare(cpus: 3, memoryMb: 8192),
          holders: [
            holding(1, const Duration(hours: 1, minutes: 12), 6.9),
            holding(2, const Duration(days: 2, hours: 23), 6.9),
            holding(3, const Duration(minutes: 59), 12.4),
          ],
          outside: [
            LoadSessionRun(
              runKey: 'a',
              sessionName: 'TT-2356 team_logger and its long tail of words',
              cwd: '/nowhere/saqlume',
              command: const ['flutter', 'test', '--concurrency=14'],
              since: now.subtract(const Duration(hours: 1, minutes: 12)),
              noticedAt: now.subtract(const Duration(hours: 1, minutes: 10)),
              cores: 12.4,
              why: LoadRunWhy.noWrapper,
            ),
          ],
          cpus: 14,
        );
        await withClock(Clock.fixed(now), () async {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              localizationsDelegates: localizationDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: Locale(language),
              home: Material(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 260 - 2 * panelSidePadding,
                    child: LoadDeskBlock(
                      desk: longDesk,
                      onStop: (_, {required kill}) {},
                    ),
                  ),
                ),
              ),
            ),
          );
        });
        expect(tester.takeException(), isNull);
        final words = lookupAppLocalizations(Locale(language));
        for (final token in ['t1', 't2', 't3']) {
          expect(find.byKey(Key('load-stop-$token')), findsOneWidget);
        }
        for (final said in [
          words.loadRunCores('1240%', words.durationHours(1)),
          words.loadRunCores('690%', words.durationHours(1)),
          words.loadRunCores('690%', words.durationDays(2)),
          words.loadRunCores('1240%', words.durationMinutes(59)),
        ]) {
          expect(find.text(said), findsOneWidget, reason: said);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(said),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: said);
          expect(
            paragraph.size.width,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
            ),
            reason: said,
          );
        }
      });
    }
  }

  // A holder's share of its place on one line at the card's 300 points, as
  // the mock-up drew it: «16.0 ГБ» put its number on a line of its own
  // (task 150, review 1, P1).
  for (final (theme, shade) in [
    (saqlumeTheme, 'light'),
    (saqlumeDarkTheme, 'dark'),
  ]) {
    testWidgets('a holder\'s card says its share on one line, ru, $shade', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 8, 20, 0, 12);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ru'),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                // With its stop along the edge, as the panel draws it.
                child: HoverCardButtons(
                  atLeft: false,
                  buttons: CardActions(
                    children: [
                      RowAction.sign(
                        act: null,
                        sign: const AgentMark(AgentSign.power),
                        tooltip: 'stop',
                        onPressed: () {},
                      ),
                    ],
                  ),
                  child: LoadRunHoverCard(
                    row: LoadHolder(
                      token: 't1',
                      place: 1,
                      sessionName: 'saqlume-150',
                      cwd: '/nowhere/saqlume',
                      label: 'check.sh --fast',
                      command: const ['scripts/check.sh', '--fast'],
                      since: DateTime.utc(2026, 8, 20),
                      heldSince: DateTime.utc(2026, 8, 20),
                      cores: 6.9,
                      share: const LoadShare(cpus: 7, memoryMb: 16384),
                    ),
                    places: 2,
                    cpus: 14,
                    who: 'saqlume-150',
                    now: now,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      const said = 'Доля места: ядер — 7, памяти — 16\u00a0ГБ';
      final paragraph = tester.renderObject<RenderParagraph>(find.text(said));
      expect(
        paragraph.size.width,
        greaterThanOrEqualTo(
          paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
        ),
        reason: said,
      );
    });
  }
}

/// How long the runs started at midnight go at [now], as their rows say it.
String _length(WidgetTester tester, DateTime now) {
  final context = tester.element(find.byType(LoadDeskBlock));
  final words = AppLocalizations.of(context)!;
  return loadRowLength(words, now.difference(DateTime.utc(2026, 8, 20)));
}
