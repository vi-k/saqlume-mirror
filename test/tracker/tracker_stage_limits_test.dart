import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agents_block.dart' show markCalling;
import 'package:saqlume/tracker/tracker_card.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_pill.dart' show trackerPillWords;
import 'package:saqlume/tracker/tracker_row_entries.dart'
    show trackerWaitsForOwner;
import 'package:saqlume/tracker/tracker_stage_actions.dart';
import 'package:saqlume/tracker/tracker_stage_strip.dart'
    show TrackerStageStrip, trackerItemLimitCounts, trackerLimitCounts;

// A stage's limits as the window sees them (task 72): the counts in a
// task's row, what the owner can press on a task stopped at a limit, and
// where the counts are said. See «Окно» of
// `docs/records/2026-12-07-stage-limits-design.md`.

const _review = TrackerStageMark(
  id: 'review',
  name: 'Review',
  rounds: 3,
  limit: Duration(hours: 2),
);

const _ref = TrackerWorkflowRef(
  origin: 'standard',
  cycles: (
    task: [
      TrackerStageMark(id: 'build', name: 'Build'),
      _review,
      TrackerStageMark(id: 'acceptance', name: 'Acceptance', gate: true),
    ],
    epic: [TrackerStageMark(id: 'plan', name: 'Plan', gate: true)],
  ),
);

/// Task 72 on [stage] with the counts [limits] its row carries.
TrackerItem _task({
  TrackerStatus status = TrackerStatus.working,
  String stage = 'review',
  int? waitSince = 5,
  Map<String, Object?>? limits,
}) => TrackerItem.fromJson({
  'number': 72,
  'folder': '72-limits',
  'title': 'Limits of a stage',
  'status': status.name,
  'stage': stage,
  'entered': ['build', 'review'],
  'marked': true,
  'session': 'claude a',
  'wait_since': ?waitSince,
  'limits': ?limits,
});

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  final words = lookupAppLocalizations(const Locale('en'));

  group('the row and the workflow', () {
    test('a row carries its counts; one with none, or from a helper from '
        'before them, carries none', () {
      final limits = _task(
        limits: {
          'stage': 'review',
          'round': 2,
          'worked': 2400,
          'extra_rounds': 1,
          'extra_seconds': 1800,
          'over': 'time',
        },
      ).limits!;
      expect(limits.stage, 'review');
      expect(limits.round, 2);
      expect(limits.worked, const Duration(minutes: 40));
      expect(limits.extraRounds, 1);
      expect(limits.extraTime, const Duration(minutes: 30));
      expect(limits.over, TrackerOverReason.time);

      expect(_task().limits, isNull);
      expect(_task(limits: {'round': 2}).limits, isNull, reason: 'no stage');
      expect(
        _task(limits: {'stage': 'review', 'over': 'later'}).limits?.over,
        isNull,
        reason: 'a reason this build does not know',
      );
    });

    test("a stage's marks carry its limits in seconds", () {
      final mark = TrackerStageMark.fromJson({
        'id': 'review',
        'name': 'Review',
        'rounds': 3,
        'limit': 7200,
      })!;
      expect(mark.rounds, 3);
      expect(mark.limit, const Duration(hours: 2));
      final plain = TrackerStageMark.fromJson({'id': 'build'})!;
      expect(plain.rounds, isNull);
      expect(plain.limit, isNull);
    });

    test("the owner's answer goes as `stage_limit` with its wait", () {
      for (final (action, wire) in const [
        (TrackerLimitAction.stop, 'stop'),
        (TrackerLimitAction.oneMore, 'one_more'),
        (TrackerLimitAction.anew, 'anew'),
      ]) {
        expect(
          TrackerStageLimitPress(
            number: 72,
            stage: 'review',
            since: 5,
            action: action,
          ).toJson(),
          {
            'kind': 'stage_limit',
            'number': 72,
            'stage': 'review',
            'since': 5,
            'action': wire,
          },
        );
      }
    });
  });

  group('a stop for time', () {
    final stopped = _task(
      limits: {'stage': 'review', 'round': 1, 'worked': 7200, 'over': 'time'},
    );

    test('calls the owner while at work: its pill says it waits for them', () {
      expect(stopped.timeRanOut, isTrue);
      expect(stopped.stoppedAtLimit, isTrue);
      expect(stopped.shownStatus, TrackerStatus.review);
      expect(trackerWaitsForOwner(stopped, _ref), isTrue);

      final going = _task(limits: {'stage': 'review', 'round': 1});
      expect(going.timeRanOut, isFalse);
      expect(going.shownStatus, TrackerStatus.working);
      expect(trackerWaitsForOwner(going, _ref), isFalse);
      expect(
        _task(
          waitSince: null,
          limits: {'stage': 'review', 'over': 'time'},
        ).timeRanOut,
        isFalse,
        reason: 'no wait: a helper from before it',
      );
    });

    test('offers stop, half an hour more, anew and return, not accept', () {
      final actions = trackerStageActions(stopped, _ref);
      expect(actions.over, TrackerOverReason.time);
      expect(actions.stop, isTrue);
      expect(actions.moreTimeOnly, isTrue);
      expect(actions.accept, isFalse);
      expect(actions.acceptStage, isFalse);
      expect(actions.returnTo, ['build', 'review']);
      expect(actions.limit, const Duration(hours: 2));
      expect(actions.limitPress(TrackerLimitAction.stop)?.toJson(), {
        'kind': 'stage_limit',
        'number': 72,
        'stage': 'review',
        'since': 5,
        'action': 'stop',
      });
      expect(
        trackerLimitLine(words, actions),
        words.trackerLimitTimeLine('Review', '2 h', '2 h'),
      );
    });

    test('once stopped, it waits on review: no second stop', () {
      final actions = trackerStageActions(
        _task(
          status: TrackerStatus.review,
          limits: {'stage': 'review', 'worked': 7200, 'over': 'time'},
        ),
        _ref,
      );
      expect(actions.over, TrackerOverReason.time);
      expect(actions.stop, isFalse);
    });
  });

  group('a stop for rounds and a call of the session', () {
    test('rounds: one more round, anew, with the rounds the owner added', () {
      final actions = trackerStageActions(
        _task(
          status: TrackerStatus.review,
          limits: {
            'stage': 'review',
            'round': 4,
            'extra_rounds': 1,
            'over': 'rounds',
          },
        ),
        _ref,
      );
      expect(actions.stop, isFalse);
      expect(actions.moreTimeOnly, isFalse);
      expect(actions.rounds, 4);
      expect(
        trackerLimitLine(words, actions),
        words.trackerLimitRoundsLine('Review', 4, 4),
      );
    });

    test('a stage with a time limit only adds time', () {
      const ref = TrackerWorkflowRef(
        origin: 'standard',
        cycles: (
          task: [
            TrackerStageMark(
              id: 'review',
              name: 'Review',
              limit: Duration(hours: 1),
            ),
          ],
          epic: [],
        ),
      );
      final actions = trackerStageActions(
        _task(
          status: TrackerStatus.review,
          limits: {'stage': 'review', 'over': 'stuck'},
        ),
        ref,
      );
      expect(actions.moreTimeOnly, isTrue);
    });

    test('a call of the session says so', () {
      final actions = trackerStageActions(
        _task(
          status: TrackerStatus.review,
          limits: {'stage': 'review', 'round': 2, 'over': 'stuck'},
        ),
        _ref,
      );
      expect(actions.over, TrackerOverReason.stuck);
      expect(
        trackerLimitLine(words, actions),
        words.trackerLimitStuckLine('Review'),
      );
    });

    test('a task on review with counts and no stop is accepted as ever', () {
      final actions = trackerStageActions(
        _task(
          status: TrackerStatus.review,
          limits: {'stage': 'review', 'round': 2},
        ),
        _ref,
      );
      expect(actions.over, isNull);
      expect(actions.acceptStage, isTrue);
      expect(trackerLimitLine(words, actions), isNull);
    });
  });

  group('the counts said', () {
    test('the round of the rounds and the time of the time allowed, with '
        'what the owner added', () {
      final item = _task(
        limits: {
          'stage': 'review',
          'round': 2,
          'worked': 2400,
          'extra_rounds': 1,
          'extra_seconds': 1800,
        },
      );
      expect(
        trackerLimitCounts(words, _review, item),
        '${words.trackerLimitRounds(2, 4)} · '
        '${words.trackerLimitTime('40 min', '2 h 30 min')}',
      );
      expect(
        trackerItemLimitCounts(words, item, _ref),
        trackerLimitCounts(words, _review, item),
      );
    });

    test('none on a stage without limits, without counts, or of another '
        'stage', () {
      const build = TrackerStageMark(id: 'build', name: 'Build');
      final onBuild = _task(stage: 'build', limits: {'stage': 'build'});
      expect(trackerLimitCounts(words, build, onBuild), isNull);
      expect(trackerLimitCounts(words, _review, _task()), isNull);
      expect(trackerLimitCounts(words, _review, onBuild), isNull);
    });
  });

  group('the card', () {
    Future<List<TrackerChange>> pump(
      WidgetTester tester,
      TrackerItem item,
    ) async {
      final changes = <TrackerChange>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 320,
                child: TrackerTaskCard(
                  item: item,
                  holderName: null,
                  holderVendor: null,
                  onStatus: (_) {},
                  workflow: _ref,
                  onChange: changes.add,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return changes;
    }

    testWidgets('a task whose time ran out: waits for the owner, says why, '
        'and stop and continue answer the stop', (tester) async {
      final changes = await pump(
        tester,
        _task(
          limits: {
            'stage': 'review',
            'round': 1,
            'worked': 7200,
            'over': 'time',
          },
        ),
      );
      expect(
        find.descendant(
          of: _key('tracker-card-pill'),
          matching: find.textContaining(
            trackerPillWords(words, TrackerStatus.review),
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(words.trackerLimitTimeLine('Review', '2 h', '2 h')),
        findsOneWidget,
      );
      expect(
        _key('tracker-card-stage-limits'),
        findsNothing,
        reason: 'the line over the buttons says the counts',
      );
      expect(_key('tracker-card-stage-accept-stage'), findsNothing);
      // The owner's word goes on too, and the window says it (task 170).
      expect(
        find.descendant(
          of: _key('tracker-card-stage-continue-by-word'),
          matching: find.text(words.trackerLimitContinueByWord),
        ),
        findsOneWidget,
      );
      expect(_key('tracker-card-stage-accept-by-word'), findsNothing);

      await tester.tap(_key('tracker-card-stage-stop'));
      await tester.pumpAndSettle();
      expect(changes.last.toJson(), {
        'kind': 'stage_limit',
        'number': 72,
        'stage': 'review',
        'since': 5,
        'action': 'stop',
      });

      await tester.tap(_key('tracker-card-stage-continue'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerLimitMoreTime), findsOneWidget);
      await tester.tap(_key('tracker-card-stage-continue-anew'));
      await tester.pumpAndSettle();
      expect(changes.last.toJson(), containsPair('action', 'anew'));
      expect(changes, hasLength(2));

      // Half an hour more is one more, not anew (the codex review of task
      // 72, finding 11).
      await tester.tap(_key('tracker-card-stage-continue'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-card-stage-continue-more'));
      await tester.pumpAndSettle();
      expect(changes.last.toJson(), {
        'kind': 'stage_limit',
        'number': 72,
        'stage': 'review',
        'since': 5,
        'action': 'one_more',
      });
      expect(changes, hasLength(3));
    });

    testWidgets('a stop for rounds offers one more round', (tester) async {
      final changes = await pump(
        tester,
        _task(
          status: TrackerStatus.review,
          limits: {'stage': 'review', 'round': 3, 'over': 'rounds'},
        ),
      );
      expect(_key('tracker-card-stage-stop'), findsNothing);
      expect(_key('tracker-card-stage-continue-by-word'), findsOneWidget);
      await tester.tap(_key('tracker-card-stage-continue'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerLimitOneMore), findsOneWidget);
      await tester.tap(_key('tracker-card-stage-continue-more'));
      await tester.pumpAndSettle();
      expect(changes.single.toJson(), containsPair('action', 'one_more'));
    });

    testWidgets('a call of the session: one continue, pressed at once', (
      tester,
    ) async {
      final changes = await pump(
        tester,
        _task(
          status: TrackerStatus.review,
          limits: {'stage': 'review', 'round': 2, 'over': 'stuck'},
        ),
      );
      expect(find.text(words.trackerLimitGoOn), findsOneWidget);
      expect(_key('tracker-card-stage-continue-by-word'), findsOneWidget);
      await tester.tap(_key('tracker-card-stage-continue'));
      await tester.pumpAndSettle();
      expect(changes.single.toJson(), containsPair('action', 'one_more'));
    });

    testWidgets('a task at work says its counts, and no buttons', (
      tester,
    ) async {
      await pump(
        tester,
        _task(limits: {'stage': 'review', 'round': 2, 'worked': 2400}),
      );
      expect(
        find.text(
          '${words.trackerLimitRounds(2, 3)} · '
          '${words.trackerLimitTime('40 min', '2 h')}',
        ),
        findsOneWidget,
      );
      expect(_key('tracker-card-stage-continue'), findsNothing);
    });
  });

  // Review of task 89, round 2: the counts beside a long current stage took
  // the line from its word and ran past its edge.
  group('the strip', () {
    Future<void> pump(
      WidgetTester tester,
      double width, {
      String name = 'Review of everything that was done in this task at last',
      Map<String, Object?> limits = const {
        'stage': 'review',
        'round': 2,
        'worked': 2400,
      },
    }) async {
      final long = TrackerStageMark(
        id: 'review',
        name: name,
        rounds: 3,
        limit: const Duration(hours: 2),
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: TrackerStageStrip(
                  cycle: [
                    const TrackerStageMark(id: 'build', name: 'Build'),
                    long,
                    const TrackerStageMark(
                      id: 'acceptance',
                      name: 'Acceptance',
                    ),
                  ],
                  item: _task(limits: limits),
                  reasons: const {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    // Review of task 89, round 3: the line as wide as it needs stands as it
    // stood, the counts right after the word, the next stage's arrow after
    // them, in the colour that calls when the stage stopped.
    for (final over in [false, true]) {
      testWidgets(
        'on a wide line the counts follow the word, the next '
        'stage\'s arrow after them${over ? ', calling when it stopped' : ''}',
        (tester) async {
          await pump(
            tester,
            900,
            name: 'Review',
            limits: {
              'stage': 'review',
              'round': 2,
              'worked': 2400,
              if (over) 'over': 'time',
            },
          );
          expect(tester.takeException(), isNull);
          final counts = tester.widget<Text>(
            _key('tracker-stage-limits-review'),
          );
          expect(
            counts.data,
            '· ${words.trackerLimitRounds(2, 3)} · '
            '${words.trackerLimitTime('40 min', '2 h')}',
          );
          final word = tester.getRect(_key('tracker-stage-review'));
          final at = tester.getRect(_key('tracker-stage-limits-review'));
          final arrow = tester.getRect(_key('tracker-stage-arrow-acceptance'));
          expect(at.top, word.top);
          expect(at.left, greaterThan(word.right));
          expect(arrow.top, word.top);
          expect(arrow.left, greaterThan(at.right));
          final brightness = Theme.of(
            tester.element(_key('tracker-task-stages')),
          ).brightness;
          expect(
            counts.style?.color == markCalling(brightness),
            over,
            reason: 'the counts call only when the stage stopped',
          );
        },
      );
    }

    for (final width in [360.0, 160.0]) {
      testWidgets('the counts go on below a long current stage, all in a '
          'line $width wide', (tester) async {
        await pump(tester, width);
        expect(tester.takeException(), isNull);
        final strip = tester.getRect(_key('tracker-task-stages'));
        final word = tester.getRect(_key('tracker-stage-review'));
        final counts = tester.getRect(_key('tracker-stage-limits-review'));
        for (final rect in [word, counts]) {
          expect(rect.right, lessThanOrEqualTo(strip.right + 0.01));
        }
        expect(word.width, greaterThan(0), reason: 'the word keeps its line');
        expect(counts.top, greaterThan(word.top), reason: 'on below');
        expect(
          tester.getTopLeft(_key('tracker-stage-arrow-review')).dy,
          word.top,
          reason: 'the arrow stays with its stage',
        );
        for (final key in [
          'tracker-stage-review',
          'tracker-stage-limits-review',
        ]) {
          expect(
            tester.widget<Text>(_key(key)).overflow,
            TextOverflow.ellipsis,
            reason: '$key is cut with an ellipsis',
          );
        }
      });
    }
  });
}
