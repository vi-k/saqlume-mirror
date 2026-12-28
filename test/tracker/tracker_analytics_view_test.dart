import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_analytics.dart';
import 'package:saqlume/tracker/tracker_analytics_view.dart';
import 'package:saqlume/tracker/tracker_model.dart' show TrackerWorkflowRef;
import 'package:saqlume/tracker/tracker_page.dart' show trackerWhen;

import '../support/tracker_workflow_fixture.dart';

// The project page's analytics of its tracker (task 269): the blocks of
// numbers, what a press opens, the period and its asking, the rules and
// the owner's words moved from «Как идут этапы» (tasks 103, 163, 165), and
// «Over time». See «Окно» of task 269's `design.md`.

final _words = lookupAppLocalizations(const Locale('en'));

Finder _key(String key) => find.byKey(Key(key));

Map<String, Object?> _count(int count, [List<int> items = const []]) => {
  'count': count,
  'items': items,
};

Map<String, Object?> _share(
  int hits,
  int cases, [
  List<int> items = const [],
]) => {'hits': hits, 'cases': cases, 'items': items};

const _stages = [
  {'stage': 'requirements', 'name': 'Requirements', 'gate': true},
  {'stage': 'build', 'name': 'Build', 'gate': false},
  {'stage': 'trial', 'name': 'Trial', 'gate': true},
  {'stage': 'review', 'name': 'Review', 'gate': false},
  {'stage': 'acceptance', 'name': 'Acceptance', 'gate': true},
];

/// The figures of a period with something in every block; [scale] makes
/// the period before's differ.
Map<String, Object?> _figures({int scale = 1}) => {
  'reviewed': _count(3 * scale, [12, 11, 10]),
  'by_rounds': {
    '1': _count(2 * scale, [12, 10]),
    '2': _count(scale, [11]),
  },
  'limited': _count(0),
  'defects_by_round': {
    '1': _count(4 * scale, [12, 11]),
    '2': _count(1, [11]),
  },
  'first_rounds': _count(2 * scale, [12, 11]),
  'verdicts': {
    'defect': _count(5, [12, 11]),
    'not_defect': _count(2, [12]),
  },
  'rules': {
    'Data loss': {'defect': 3},
    'Taste': {'not_defect': 2},
  },
  'silent': _count(2, [11]),
  'with_bar': 7,
  'findings_count': 7 + scale,
  'unused': ['Speed'],
  'gates': [
    {
      'stage': 'trial',
      'handed': _count(3, [12, 11, 10]),
      'first_time': _share(scale + 1, 3, [12, 10]),
      'reworks': _count(1, [11]),
      'returns': _count(0),
    },
    {
      'stage': 'acceptance',
      'handed': _count(2, [12, 10]),
      'first_time': _share(2, 2, [12, 10]),
      'reworks': _count(0),
      'returns': _count(0),
    },
  ],
  'offers': {
    'task': _count(1, [12]),
    'drop': _count(2, [11, 10]),
  },
  'advised': _share(2, 3, [12, 11]),
  'closed': {
    'feature': _count(2, [12, 10]),
    'bug': _count(1, [11]),
  },
  'closed_all': _count(3, [12, 11, 10]),
  'hours': 5.5,
  'wait_share': 0.25,
  'timed': _count(3, [12, 11, 10]),
};

Map<String, Object?> _full({Map<String, Object?> also = const {}}) => {
  'from': '2026-11-12T12:00:00Z',
  'to': '2026-12-12T12:00:00Z',
  'before': '2026-10-13T12:00:00Z',
  'step': 'week',
  'figures': _figures(),
  'previous': _figures(scale: 2),
  'open_offers': _count(1, [13]),
  'rows': [
    {
      'key': 'first_pass',
      'points': [
        {
          'start': '2026-11-14T00:00:00Z',
          'value': 0.5,
          'hits': 1,
          'cases': 2,
          'items': [10],
        },
        {'start': '2026-11-21T00:00:00Z', 'value': null},
        {
          'start': '2026-11-28T00:00:00Z',
          'value': 1.0,
          'hits': 4,
          'cases': 4,
          'items': [12, 11],
        },
      ],
    },
  ],
  'changes': [
    {
      'kind': 'reviewer',
      'at': '2026-11-25T10:00:00Z',
      'task': 11,
      'what': 'gpt-6.2-sol xhigh',
      'was': 'opus',
    },
    {
      'kind': 'rule',
      'at': '2026-11-27T10:00:00Z',
      'what': 'Ask the owner first.',
      'stage': 'build',
    },
  ],
  'reviewers': [
    {
      'model': 'opus',
      'rounds': 2,
      'first_rounds': 1,
      'first_defects': 3,
      'findings': 4,
      'defects': 3,
      'followed': 1,
      'found_more': 1,
      'items': [10],
    },
    {
      'model': 'gpt-6.2-sol xhigh',
      'rounds': 3,
      'first_rounds': 2,
      'first_defects': 1,
      'findings': 3,
      'defects': 2,
      'followed': 1,
      'found_more': 0,
      'items': [12, 11],
      'first_items': [12, 11],
      'finding_items': [12],
      'followed_items': [11],
    },
  ],
  'gates': ['trial', 'acceptance'],
  'stages': _stages,
  'bar_known': true,
  'rules': <Object?>[],
  'findings': [
    {
      'task': 12,
      'round': 1,
      'at': '2026-12-01T10:00:00Z',
      'title': 'The file is lost on a crash',
      'verdict': 'defect',
      'rule': 'Data loss',
      'fate': 'fix',
    },
    {
      'task': 12,
      'round': 1,
      'at': '2026-12-01T10:00:00Z',
      'title': 'The button is grey',
      'verdict': 'not_defect',
      'rule': 'Taste',
      'fate': 'none',
    },
  ],
  'findings_more': 0,
  'words': <Object?>[],
  'words_more': 0,
  'offers_decided': <Object?>[],
  'titles': [
    {'item': 12, 'title': 'Pay by card'},
    {'item': 11, 'title': 'Undo'},
    {'item': 10, 'title': 'Dark theme'},
  ],
  'unread': 0,
  'tasks': 3,
  ...also,
};

/// Nothing counted yet: a project whose tasks are all older than results.
Map<String, Object?> _empty() => {
  'from': '2026-11-12T12:00:00Z',
  'to': '2026-12-12T12:00:00Z',
  'step': 'week',
  'figures': {
    'gates': [
      {'stage': 'trial'},
      {'stage': 'acceptance'},
    ],
  },
  'gates': ['trial', 'acceptance'],
  'stages': _stages,
};

/// The answers, the requests and the presses on notes of one page.
final class _Helper {
  _Helper(this.answer);

  Map<String, Object?> Function(TrackerAnalyticsAsk ask) answer;
  final asks = <TrackerAnalyticsAsk>[];
  final notes = <Map<String, Object?>>[];
  Completer<void>? held;
  Object? refuse;
  Object? refuseNote;

  Future<TrackerAnalytics> call(TrackerAnalyticsAsk ask) async {
    asks.add(ask);
    final hold = held;
    if (hold != null) await hold.future;
    if (refuse case final error?) throw error;
    return TrackerAnalytics.fromJson(answer(ask));
  }

  Future<void> note(
    String action, {
    required String stage,
    required int task,
    required String at,
    int nth = 1,
    String? text,
  }) async {
    notes.add({
      'action': action,
      'stage': stage,
      'task': task,
      'at': at,
      if (nth > 1) 'nth': nth,
      'text': ?text,
    });
    if (refuseNote case final error?) throw error;
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Helper helper, {
  double width = 1000,
  List<int>? opened,
  Listenable? changes,
  Object? Function()? mark,
  Locale locale = const Locale('en'),
  TrackerWorkflowRef? workflow,
  WindowValues values = const WindowValues(),
}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    WindowValuesScope(
      values: values,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: TrackerAnalyticsView(
                call: helper.call,
                note: helper.note,
                onOpenTask: opened?.add,
                changes: changes,
                mark: mark,
                workflow: workflow,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, String key) async {
  final button = _key(key);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('tracker.analytics_period: the tab opens with it', (
    tester,
  ) async {
    for (final (word, days) in [('7_days', 7), ('all', null)]) {
      final helper = _Helper((_) => _empty());
      await tester.pumpWidget(const SizedBox());
      await _pump(
        tester,
        helper,
        values: WindowValues.fromJson({'tracker.analytics_period': word})!,
      );
      expect(helper.asks.single.payload, {'days': days});
    }
  });

  testWidgets('with nothing counted yet, each block says so and the bar '
      'and the reviewers stay away', (tester) async {
    final helper = _Helper((_) => _empty());
    await _pump(tester, helper);

    expect(helper.asks, [const TrackerAnalyticsAsk.days(30)]);
    expect(find.text(_words.trackerAnalyticsReviewNone), findsOneWidget);
    expect(find.text(_words.trackerAnalyticsGatesNone), findsOneWidget);
    expect(find.text(_words.trackerAnalyticsOffersNone), findsOneWidget);
    expect(find.text(_words.trackerAnalyticsTimesNone), findsOneWidget);
    expect(_key('tracker-analytics-block-bar'), findsNothing);
    expect(_key('tracker-analytics-block-reviewers'), findsNothing);
    // No words and no rules: nothing of them.
    expect(_key('tracker-analytics-notes'), findsNothing);
  });

  // Task 424: the closed tasks are counted by the project's types, each by
  // its name, then those of a type it no longer offers, by key, so that the
  // bars add up to all closed.
  testWidgets("the closed tasks are counted by the project's types", (
    tester,
  ) async {
    Map<String, Object?> closed(int scale) => {
      ..._figures(scale: scale),
      'closed': {
        'post': _count(2 * scale, [12, 10]),
        'idea': _count(1, [11]),
      },
    };
    final helper = _Helper(
      (_) => _full(also: {'figures': closed(1), 'previous': closed(2)}),
    );
    await _pump(
      tester,
      helper,
      workflow: TrackerWorkflowRef.fromJson({
        'origin': 'project',
        'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
        'types': [
          trackerTypeJson('post', name: 'Post'),
          trackerTypeJson('feature', name: 'Feature'),
          trackerTypeJson('idea', name: 'Idea', offered: false, stages: null),
        ],
        'default_type': 'post',
      }),
    );
    String texts(String key) => [
      for (final text in tester.widgetList<RichText>(
        find.descendant(
          of: _key('tracker-analytics-fig-$key'),
          matching: find.byType(RichText),
        ),
      ))
        text.text.toPlainText(),
    ].join(' | ');
    expect(texts('closed:post'), 'Post | 2  was 4');
    expect(texts('closed:feature'), 'Feature | 0  was 0');
    expect(texts('closed:idea'), 'Idea | 1  was 1');
    for (final kind in ['bug', 'debt']) {
      expect(_key('tracker-analytics-fig-closed:$kind'), findsNothing);
    }
    final bars = [
      for (final key in ['post', 'feature', 'idea'])
        tester.getTopLeft(_key('tracker-analytics-fig-closed:$key')).dy,
    ];
    expect(bars, orderedEquals([...bars]..sort()), reason: 'in their order');
  });

  testWidgets('the numbers stand with the period before under them, in two '
      'columns on a wide page and one on a narrow', (tester) async {
    final helper = _Helper((_) => _full());
    await _pump(tester, helper);

    // A number's line as it reads: its name, then its value with the
    // period before's.
    String texts(String key) => [
      for (final text in tester.widgetList<RichText>(
        find.descendant(
          of: _key('tracker-analytics-fig-$key'),
          matching: find.byType(RichText),
        ),
      ))
        text.text.toPlainText(),
    ].join(' | ');
    // 2 of 3 passed at the first round, 4 of 6 before.
    expect(texts('rounds:1'), 'at the first | 2  was 4');
    expect(texts('rounds:2'), 'at the second | 1  was 2');
    expect(texts('first_pass'), 'From the first round: 67%  was 67%');
    expect(texts('defects:1'), 'first rounds | 4  was 8');
    expect(texts('first_defects'), 'Defects per first round: 2  was 2');
    expect(texts('verdict:defect'), 'Defects | 5  was 5');
    expect(texts('bar_silent'), 'The bar said nothing | 2  was 2');
    expect(texts('rule:defect:Data loss'), 'Data loss | 3  was 3');
    expect(texts('rule:not_defect:Taste'), 'Taste | 2  was 2');
    expect(texts('gate:trial:first_time'), 'Trial | 2 of 3  was 3 of 3');
    expect(texts('hours'), startsWith('A usual task takes 5 h 30 min'));
    expect(texts('open_offers'), 'Waiting for you now: 1');
    expect(
      tester.widget<Text>(_key('tracker-analytics-unused')).data,
      'Caught nothing in the period: Speed',
    );
    expect(_key('tracker-analytics-block-reviewers'), findsOneWidget);
    // The reviewers' table: a model a row, its numbers in the columns.
    expect(
      find.descendant(
        of: _key('tracker-analytics-block-reviewers'),
        matching: find.text('1 of 1'),
      ),
      findsOneWidget,
    );

    double top(String block) =>
        tester.getTopLeft(_key('tracker-analytics-block-$block')).dy;
    double left(String block) =>
        tester.getTopLeft(_key('tracker-analytics-block-$block')).dx;
    // The reviewers across the page over the two columns: review, offers
    // and times on the left, the bar and the gates on the right.
    expect(top('reviewers'), lessThan(top('review')));
    expect(top('bar'), top('review'));
    expect(left('bar'), greaterThan(left('review')));
    expect(left('gates'), left('bar'));
    expect(left('offers'), left('review'));
    expect(top('times'), greaterThan(top('offers')));

    await _pump(tester, helper, width: 600);
    expect(left('bar'), left('review'));
    expect(top('bar'), greaterThan(top('review')));
    expect(top('gates'), greaterThan(top('bar')));
    expect(top('offers'), greaterThan(top('gates')));
  });

  /// The owner's decision (`docs/conventions.md`): a point in any language.
  /// The page wrote the window's mark, «1,5» in Russian (task 341).
  testWidgets('a mean has a point in a Russian window too', (tester) async {
    final data = _full();
    (data['figures']! as Map<String, Object?>)['defects_by_round'] = {
      '1': _count(3, [12, 11]),
    };
    final helper = _Helper((_) => data);
    await _pump(tester, helper, locale: const Locale('ru'));

    final said = [
      for (final text in tester.widgetList<RichText>(
        find.descendant(
          of: _key('tracker-analytics-fig-first_defects'),
          matching: find.byType(RichText),
        ),
      ))
        text.text.toPlainText(),
    ].join(' | ');
    expect(said, contains('1.5'));
    expect(said, isNot(contains('1,5')));
  });

  testWidgets('a number pressed opens its tasks and findings under its '
      'line; a task opens; another period closes the list', (tester) async {
    final helper = _Helper((_) => _full());
    final opened = <int>[];
    await _pump(tester, helper, opened: opened);

    await _press(tester, 'tracker-analytics-fig-rounds:1');
    final list = _key('tracker-analytics-open-rounds:1');
    expect(list, findsOneWidget);
    expect(
      find.descendant(
        of: _key('tracker-analytics-task-rounds:1-12'),
        matching: find.text('#12  Pay by card', findRichText: true),
      ),
      findsOneWidget,
    );
    // Then the tasks of the period before, under their heading.
    expect(
      tester.widget<Text>(_key('tracker-analytics-before-rounds:1')).data,
      _words.trackerAnalyticsBeforeTasks,
    );
    expect(_key('tracker-analytics-task-rounds:1-was-12'), findsOneWidget);
    // Under its own line, over the next.
    expect(
      tester.getTopLeft(list).dy,
      lessThan(tester.getTopLeft(_key('tracker-analytics-fig-rounds:2')).dy),
    );
    await _press(tester, 'tracker-analytics-task-rounds:1-10');
    expect(opened, [10]);

    // The bar's numbers open their findings, under their tasks.
    await _press(tester, 'tracker-analytics-fig-verdict:defect');
    expect(list, findsNothing);
    final findings = _key('tracker-analytics-open-verdict:defect');
    expect(findings, findsOneWidget);
    expect(
      find.descendant(
        of: _key('tracker-analytics-task-verdict:defect-12'),
        matching: find.text('#12  Pay by card', findRichText: true),
      ),
      findsOneWidget,
    );
    // A task behind the number whose findings the answer had no room
    // for is still listed (review of task 269, finding 13).
    expect(_key('tracker-analytics-task-verdict:defect-11'), findsOneWidget);
    expect(
      find.text('round 1 · Data loss: The file is lost on a crash'),
      findsOneWidget,
    );
    expect(find.textContaining('The button is grey'), findsNothing);
    await _press(tester, 'tracker-analytics-fig-rule:not_defect:Taste');
    expect(find.textContaining('The button is grey'), findsOneWidget);

    // The tracker changed: the list stays open on the new numbers.
    await _press(tester, 'tracker-analytics-fig-rounds:1');
    await tester.tap(find.text(_words.trackerAnalyticsDays(7)));
    await tester.pumpAndSettle();
    expect(helper.asks.last, const TrackerAnalyticsAsk.days(7));
    expect(list, findsNothing);
  });

  testWidgets('a period is asked as chosen; a refusal stays as a line and '
      'leaves no numbers of another period', (tester) async {
    final helper = _Helper((_) => _full());
    await _pump(tester, helper);

    await tester.tap(find.text(_words.trackerAnalyticsAll));
    await tester.pumpAndSettle();
    expect(helper.asks.last, const TrackerAnalyticsAsk.all());
    expect(helper.asks.last.payload, {'days': null});

    helper.refuse = const HelperProtocolException('tracker_bad', 'no tracker');
    await tester.tap(find.text(_words.trackerAnalyticsDays(7)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(_key('tracker-analytics-line')).data,
      _words.trackerStagesUnread('no tracker'),
    );
    expect(_key('tracker-analytics-block-review'), findsNothing);

    // The helper gone, or an answer it cannot read: said in the owner's
    // words, not as the exception's English (the trial of task 269).
    helper.refuse = const HelperDisconnectedException();
    await tester.tap(find.text(_words.trackerAnalyticsDays(30)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(_key('tracker-analytics-line')).data,
      _words.trackerStagesUnread(_words.failureHelperDisconnected),
    );
    // Task 429: a helper the owner took off says how to bring it back.
    helper.refuse = const HelperDisconnectedException(
      why: HelperAbsence.withdrawn,
    );
    await tester.tap(find.text(_words.trackerAnalyticsDays(7)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(_key('tracker-analytics-line')).data,
      _words.trackerStagesUnread(_words.failureHelperWithdrawn),
    );
    helper.refuse = StateError('helper_unavailable');
    await tester.tap(find.text(_words.trackerAnalyticsAll));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(_key('tracker-analytics-line')).data,
      _words.trackerStagesUnread(_words.failureRequestFailed),
    );
  });

  testWidgets('a change of the tracker counts again, at most every five '
      'seconds', (tester) async {
    final helper = _Helper((_) => _full());
    final changes = ChangeNotifier();
    addTearDown(changes.dispose);
    var revision = 1;
    await _pump(tester, helper, changes: changes, mark: () => revision);
    expect(helper.asks, hasLength(1));

    // The mark did not move: nothing to count.
    changes.notifyListeners();
    await tester.pumpAndSettle();
    expect(helper.asks, hasLength(1));

    revision = 2;
    changes.notifyListeners();
    await tester.pump(const Duration(seconds: 1));
    expect(helper.asks, hasLength(1));
    revision = 3;
    changes.notifyListeners();
    await tester.pump(const Duration(seconds: 3));
    expect(helper.asks, hasLength(1));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(helper.asks, hasLength(2));

    // Long after the last asking, a change counts at once.
    await tester.pump(const Duration(seconds: 10));
    revision = 4;
    changes.notifyListeners();
    await tester.pumpAndSettle();
    expect(helper.asks, hasLength(3));
  });

  testWidgets('a number opens its first tasks, and «and N more» the rest', (
    tester,
  ) async {
    final helper = _Helper(
      (_) => _full(
        also: {
          'open_offers': _count(7, [1, 2, 3, 4, 5, 6, 7]),
        },
      ),
    );
    await _pump(tester, helper);

    await _press(tester, 'tracker-analytics-fig-open_offers');
    Finder task(int number) =>
        _key('tracker-analytics-task-open_offers-$number');
    expect(task(5), findsOneWidget);
    expect(task(6), findsNothing);
    expect(find.text('and 2 more'), findsOneWidget);
    await _press(tester, 'tracker-analytics-more-open_offers');
    expect(task(7), findsOneWidget);
    expect(find.text('and 2 more'), findsNothing);

    // Closed and opened again, the first few only.
    await _press(tester, 'tracker-analytics-fig-open_offers');
    await _press(tester, 'tracker-analytics-fig-open_offers');
    expect(task(6), findsNothing);
  });

  // Moved from the workflow dialog's «Как идут этапы» (task 103): the
  // rules of a stage with «Remove», the owner's words with «To a rule»
  // and «Not needed», a refusal said, the task of the words opened.
  testWidgets('the rules and the owner\'s words are pressed as before', (
    tester,
  ) async {
    final helper = _Helper(
      (_) => _full(
        also: {
          'words': [
            {
              'stage': 'build',
              'task': 131,
              'at': '2026-12-06 09:02',
              'from': 'trial',
              'rework': false,
              'words': 'Buttons go\n\non the right.',
            },
            {
              'stage': 'trial',
              'task': 132,
              'at': '2026-12-07 09:00',
              'rework': true,
              'words': 'Make it blue.',
            },
          ],
          'rules': [
            {
              'stage': 'build',
              'text': 'Ask the owner first.',
              'task': 125,
              'at': '2026-12-05 10:20',
              'added': '2026-12-05 11:00 +00:00',
              'returns_after': 1,
            },
          ],
        },
      ),
    );
    final opened = <int>[];
    await _pump(tester, helper, opened: opened);

    expect(find.text(_words.trackerAnalyticsRulesTitle), findsOneWidget);
    expect(find.text('Ask the owner first.'), findsOneWidget);
    // Times as the feed says them: this Mac's offset is no news (review
    // of task 163, finding 7). Each rule names its stage.
    expect(
      find.text(
        'Build · ${_words.trackerStagesRuleAdded(trackerWhen(_words, '2026-12-05 11:00 +00:00'), 1)}',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('+00:00'), findsNothing);
    // Each of the words names its stage, a change asked as such.
    expect(
      find.text(
        _words.trackerAnalyticsWordsReturn(
          trackerWhen(_words, '2026-12-06 09:02'),
          'Build',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        _words.trackerAnalyticsWordsRework(
          trackerWhen(_words, '2026-12-07 09:00'),
          'Trial',
        ),
      ),
      findsOneWidget,
    );

    // The rule written of the words: one line, sent with the return.
    await _press(tester, 'tracker-stages-to-rule-131-2026-12-06 09:02');
    final field = _key('tracker-stages-rule-field');
    expect(
      tester.widget<TextField>(field).controller!.text,
      'Buttons go on the right.',
    );
    await tester.enterText(field, 'Dialog buttons go on the right.');
    final before = helper.asks.length;
    await _press(tester, 'tracker-stages-rule-add');
    expect(helper.notes.last, {
      'action': 'add_stage_note',
      'stage': 'build',
      'task': 131,
      'at': '2026-12-06 09:02',
      'text': 'Dialog buttons go on the right.',
    });
    expect(helper.asks, hasLength(before + 1));
    expect(field, findsNothing);

    await _press(tester, 'tracker-stages-rule-drop-125-2026-12-05 10:20');
    expect(helper.notes.last, {
      'action': 'drop_stage_note',
      'stage': 'build',
      'task': 125,
      'at': '2026-12-05 10:20',
    });

    // A change asked at a gate is let go at its gate.
    await _press(tester, 'tracker-stages-dismiss-132-2026-12-07 09:00');
    expect(helper.notes.last, {
      'action': 'dismiss_return',
      'stage': 'trial',
      'task': 132,
      'at': '2026-12-07 09:00',
    });

    helper.refuseNote = const HelperProtocolException(
      'tracker_workflow_changed',
      'changed',
    );
    await _press(tester, 'tracker-stages-dismiss-131-2026-12-06 09:02');
    expect(helper.notes.last['action'], 'dismiss_return');
    expect(
      find.text(
        _words.trackerStagesNoteRefused(_words.trackerStagesWhyChanged),
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('#131'));
    await tester.tap(find.text('#131'));
    await tester.pumpAndSettle();
    expect(opened, [131]);
  });

  // Task 163: two returns of a task in one minute are two rows, and a
  // press on the second names it by its number; the first goes as before.
  testWidgets('two returns of a minute are pressed apart', (tester) async {
    final helper = _Helper(
      (_) => _full(
        also: {
          'words': [
            {
              'stage': 'build',
              'task': 131,
              'at': '2026-12-06 09:02',
              'nth': 2,
              'from': 'trial',
              'words': 'Again, no.',
            },
            {
              'stage': 'build',
              'task': 131,
              'at': '2026-12-06 09:02',
              'nth': 1,
              'from': 'trial',
              'words': 'No.',
            },
          ],
          'rules': [
            {
              'stage': 'build',
              'text': 'Ask the owner first.',
              'task': 131,
              'at': '2026-12-06 09:01',
              'nth': 3,
              'added': '2026-12-06 09:05',
              'returns_after': 0,
            },
          ],
        },
      ),
    );
    await _pump(tester, helper);
    expect(
      _key('tracker-stages-comment-131-2026-12-06 09:02/2'),
      findsOneWidget,
    );
    expect(_key('tracker-stages-comment-131-2026-12-06 09:02'), findsOneWidget);

    await _press(tester, 'tracker-stages-to-rule-131-2026-12-06 09:02/2');
    final field = _key('tracker-stages-rule-field');
    expect(tester.widget<TextField>(field).controller!.text, 'Again, no.');
    expect(_key('tracker-stages-to-rule-131-2026-12-06 09:02'), findsOneWidget);
    await _press(tester, 'tracker-stages-rule-add');
    expect(helper.notes.last, {
      'action': 'add_stage_note',
      'stage': 'build',
      'task': 131,
      'at': '2026-12-06 09:02',
      'nth': 2,
      'text': 'Again, no.',
    });

    await _press(tester, 'tracker-stages-dismiss-131-2026-12-06 09:02');
    expect(helper.notes.last, {
      'action': 'dismiss_return',
      'stage': 'build',
      'task': 131,
      'at': '2026-12-06 09:02',
    });

    await _press(tester, 'tracker-stages-rule-drop-131-2026-12-06 09:01/3');
    expect(helper.notes.last, {
      'action': 'drop_stage_note',
      'stage': 'build',
      'task': 131,
      'at': '2026-12-06 09:01',
      'nth': 3,
    });
  });

  // Review of task 103, finding 3: while the numbers are asked again,
  // nothing among the notes is pressed.
  testWidgets('a rule waits for the numbers asked again', (tester) async {
    final changes = ChangeNotifier();
    addTearDown(changes.dispose);
    var revision = 1;
    final helper = _Helper(
      (_) => _full(
        also: {
          'rules': [
            {
              'stage': 'build',
              'text': 'Ask the owner first.',
              'task': 125,
              'at': '2026-12-05 10:20',
              'added': '2026-12-05 11:00',
              'returns_after': 0,
            },
          ],
        },
      ),
    );
    await _pump(tester, helper, changes: changes, mark: () => revision);
    final drop = _key('tracker-stages-rule-drop-125-2026-12-05 10:20');
    // Past the calm after the first asking: the change counts at once.
    await tester.pump(const Duration(seconds: 6));
    helper.held = Completer<void>();
    revision = 2;
    changes.notifyListeners();
    await tester.pump();
    expect(helper.asks, hasLength(2));
    expect(tester.widget<TextButton>(drop).onPressed, isNull);
    helper.held!.complete();
    helper.held = null;
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(drop).onPressed, isNotNull);

    // Another period: the numbers of the one left are not shown under it
    // while its answer is coming (review of task 269, finding 11).
    helper.held = Completer<void>();
    await tester.tap(find.text(_words.trackerAnalyticsDays(7)));
    await tester.pump();
    expect(drop, findsNothing);
    expect(_key('tracker-analytics-block-review'), findsNothing);
    helper.held!.complete();
    helper.held = null;
    await tester.pumpAndSettle();
    expect(helper.asks.last, const TrackerAnalyticsAsk.days(7));
    expect(_key('tracker-analytics-block-review'), findsOneWidget);
  });

  // Review of task 269, finding 11: an answer for a period the owner has
  // left is not shown under the one they chose.
  testWidgets('a late answer of a period left stays out of sight', (
    tester,
  ) async {
    final helper = _Helper(
      (ask) => _full(
        also: {
          if (ask == const TrackerAnalyticsAsk.days(7))
            'figures': _figures(scale: 3),
        },
      ),
    );
    await _pump(tester, helper);
    String texts(String key) => [
      for (final text in tester.widgetList<RichText>(
        find.descendant(
          of: _key('tracker-analytics-fig-$key'),
          matching: find.byType(RichText),
        ),
      ))
        text.text.toPlainText(),
    ].join(' | ');
    final week = helper.held = Completer<void>();
    await tester.tap(find.text(_words.trackerAnalyticsDays(7)));
    await tester.pump();
    await tester.tap(find.text(_words.trackerAnalyticsAll));
    await tester.pump();
    // The week's answer comes while all time is chosen: not shown.
    final all = helper.held = Completer<void>();
    week.complete();
    await tester.pump();
    await tester.pump();
    expect(helper.asks.last, const TrackerAnalyticsAsk.all());
    expect(_key('tracker-analytics-fig-rounds:1'), findsNothing);
    all.complete();
    helper.held = null;
    await tester.pumpAndSettle();
    expect(texts('rounds:1'), 'at the first | 2  was 4');
  });

  // Review of task 269, finding 13: every number opens the tasks it came
  // of, now and before.
  testWidgets('every number opens the tasks it came of', (tester) async {
    final helper = _Helper((_) => _full());
    await _pump(tester, helper);
    for (final (key, now, before) in [
      ('first_pass', [12, 11, 10], [12, 11, 10]),
      ('first_defects', [12, 11], [12, 11]),
      ('defect_share', [12, 11], [12, 11]),
      ('hours', [12, 11, 10], [12, 11, 10]),
      ('wait_share', [12, 11, 10], [12, 11, 10]),
      ('rule:defect:Data loss', [12], <int>[]),
    ]) {
      await _press(tester, 'tracker-analytics-fig-$key');
      expect(_key('tracker-analytics-open-$key'), findsOneWidget, reason: key);
      for (final task in now) {
        expect(
          _key('tracker-analytics-task-$key-$task'),
          findsOneWidget,
          reason: '$key $task',
        );
      }
      for (final task in before) {
        expect(
          _key('tracker-analytics-task-$key-was-$task'),
          findsOneWidget,
          reason: '$key was $task',
        );
      }
    }
  });

  // Review of task 269, round 2: a number of a model opens the tasks it
  // came of (finding 8); a round's defects open only the tasks the number
  // counts, not a dropped one's (finding 4); defects of later rounds alone
  // still show the block of review (finding 9).
  testWidgets('a model\'s numbers open their tasks; a round opens only its '
      'own; later rounds alone show review', (tester) async {
    final helper = _Helper(
      (_) => _full(
        also: {
          'findings': [
            for (final task in [12, 9])
              {
                'task': task,
                'round': 1,
                'at': '2026-12-01T10:00:00Z',
                'title': 'Lost of $task',
                'verdict': 'defect',
                'rule': 'Data loss',
                'fate': 'fix',
              },
          ],
        },
      ),
    );
    await _pump(tester, helper);
    await _press(
      tester,
      'tracker-analytics-fig-reviewer:gpt-6.2-sol xhigh:share',
    );
    expect(
      _key('tracker-analytics-task-reviewer:gpt-6.2-sol xhigh:share-12'),
      findsOneWidget,
    );
    expect(
      _key('tracker-analytics-task-reviewer:gpt-6.2-sol xhigh:share-11'),
      findsNothing,
    );
    await _press(tester, 'tracker-analytics-fig-reviewer:opus:rounds');
    expect(
      _key('tracker-analytics-task-reviewer:opus:rounds-10'),
      findsOneWidget,
    );

    await _press(tester, 'tracker-analytics-fig-defects:1');
    expect(find.textContaining('Lost of 12'), findsOneWidget);
    expect(find.textContaining('Lost of 9'), findsNothing);

    final late = {
      'defects_by_round': {
        '2': _count(1, [11]),
      },
      'gates': [
        {'stage': 'trial'},
        {'stage': 'acceptance'},
      ],
    };
    helper.answer = (_) => _full(also: {'figures': late, 'previous': late});
    await tester.tap(find.text(_words.trackerAnalyticsDays(7)));
    await tester.pumpAndSettle();
    expect(find.text(_words.trackerAnalyticsReviewNone), findsNothing);
    expect(_key('tracker-analytics-fig-defects:2'), findsOneWidget);
  });

  // Review of task 269, round 3: a clean later round alone still shows
  // review (finding 3); with a model in each period the table shows both,
  // each number beside the period before's, opening its tasks (finding 4).
  testWidgets('a clean later round shows review; the models of both '
      'periods stand side by side', (tester) async {
    final clean = {
      'results': _count(1, [11]),
      'gates': [
        {'stage': 'trial'},
        {'stage': 'acceptance'},
      ],
    };
    final helper = _Helper(
      (_) => _full(
        also: {
          'figures': clean,
          'previous': clean,
          'reviewers': [
            {
              'model': 'new-model',
              'rounds': 3,
              'first_rounds': 3,
              'first_defects': 6,
              'findings': 3,
              'defects': 2,
              'items': [46],
              'first_items': [46],
              'finding_items': [46],
            },
          ],
          'previous_reviewers': [
            {
              'model': 'old-model',
              'rounds': 1,
              'first_rounds': 1,
              'first_defects': 1,
              'findings': 1,
              'defects': 1,
              'items': [45],
              'first_items': [45],
              'finding_items': [45],
            },
          ],
        },
      ),
    );
    await _pump(tester, helper);
    expect(find.text(_words.trackerAnalyticsReviewNone), findsNothing);
    expect(
      _key('tracker-analytics-fig-reviewer:new-model:share'),
      findsOneWidget,
    );
    expect(
      _key('tracker-analytics-fig-reviewer:old-model:share'),
      findsOneWidget,
    );
    expect(find.text(_words.trackerAnalyticsWas('100%')), findsOneWidget);
    await _press(tester, 'tracker-analytics-fig-reviewer:old-model:first');
    expect(
      _key('tracker-analytics-task-reviewer:old-model:first-was-45'),
      findsOneWidget,
    );
  });

  // Review of task 269, finding 14: a block empty now still shows the
  // period before, zero now; finding 15: tasks closed with no type have
  // their line; finding 9: the bar said nothing of findings of no point
  // from the first bar on, as the helper counts them.
  testWidgets('an empty period shows the one before; closed with no type '
      'and the bar\'s silence count as the helper does', (tester) async {
    final empty = {
      'gates': [
        {'stage': 'trial'},
        {'stage': 'acceptance'},
      ],
    };
    final previous = {
      ..._figures(scale: 2),
      'closed_all': _count(4, [12, 11, 10, 9]),
      'untyped': _count(1, [9]),
    };
    final helper = _Helper(
      (_) => _full(also: {'figures': empty, 'previous': previous}),
    );
    await _pump(tester, helper);
    String texts(String key) => [
      for (final text in tester.widgetList<RichText>(
        find.descendant(
          of: _key('tracker-analytics-fig-$key'),
          matching: find.byType(RichText),
        ),
      ))
        text.text.toPlainText(),
    ].join(' | ');
    expect(find.text(_words.trackerAnalyticsReviewNone), findsNothing);
    expect(texts('rounds:1'), 'at the first | 0  was 4');
    expect(find.text(_words.trackerAnalyticsBarNone), findsNothing);
    expect(texts('rule:defect:Data loss'), 'Data loss | 0  was 3');
    expect(find.text(_words.trackerAnalyticsGatesNone), findsNothing);
    expect(find.text(_words.trackerAnalyticsOffersNone), findsNothing);
    expect(find.text(_words.trackerAnalyticsTimesNone), findsNothing);
    expect(texts('closed:none'), 'none | 0  was 1');

    // The bar known from 1 Dec: of the two findings of no point, only the
    // later is the bar's silence.
    helper.answer = (_) => _full(
      also: {
        'bar_since': '2026-12-01T00:00:00Z',
        'findings': [
          {
            'task': 11,
            'round': 1,
            'at': '2026-11-20T10:00:00Z',
            'title': 'Before the bar',
            'verdict': 'defect',
            'fate': 'fix',
          },
          {
            'task': 12,
            'round': 1,
            'at': '2026-12-02T10:00:00Z',
            'title': 'After the bar',
            'verdict': 'defect',
            'fate': 'fix',
          },
        ],
      },
    );
    await tester.tap(find.text(_words.trackerAnalyticsDays(7)));
    await tester.pumpAndSettle();
    await _press(tester, 'tracker-analytics-fig-bar_silent');
    expect(find.textContaining('After the bar'), findsOneWidget);
    expect(find.textContaining('Before the bar'), findsNothing);
  });

  // Task 165: closed tasks the history lost are said beside the choice,
  // and the older words the answer left out under the ones it carries.
  testWidgets('it says what it could not read or carry', (tester) async {
    final helper = _Helper(
      (_) => _full(
        also: {
          'unread': 3,
          'words': [
            {
              'stage': 'build',
              'task': 141,
              'at': '2026-12-07 09:02',
              'from': 'trial',
              'words': 'Again.',
            },
          ],
          'words_more': 7,
        },
      ),
    );
    await _pump(tester, helper);
    final unread = _key('tracker-analytics-unread');
    expect(tester.widget<Text>(unread).data, ' Unread from the archive: 3');
    expect(
      tester
          .widget<Tooltip>(
            find.ancestor(of: unread, matching: find.byType(Tooltip)).first,
          )
          .message,
      _words.trackerStagesArchiveUnreadHint,
    );
    expect(find.text('Again.'), findsOneWidget);
    expect(
      tester.widget<Text>(_key('tracker-stages-comments-more')).data,
      'and 7 older returns with words',
    );

    // Codex review of task 165, finding 10: the Russian agrees at 1 and
    // 21.
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect([1, 2, 5, 21].map(ru.trackerStagesCommentsMore), [
      'и ещё 1 старое слово',
      'и ещё 2 старых слова',
      'и ещё 5 старых слов',
      'и ещё 21 старое слово',
    ]);
    expect([1, 7, 30].map(ru.trackerAnalyticsDays), [
      '1 день',
      '7 дней',
      '30 дней',
    ]);
  });

  group('over time', () {
    Future<void> overTime(WidgetTester tester, _Helper helper) async {
      await _pump(tester, helper);
      await tester.tap(find.text(_words.trackerAnalyticsOverTime));
      await tester.pumpAndSettle();
    }

    testWidgets('the changes are numbered, and «Before and after» counts '
        'the numbers from one, until its cross takes it away', (tester) async {
      final helper = _Helper((_) => _full());
      await overTime(tester, helper);

      final first = _key('tracker-analytics-change-1');
      expect(
        find.descendant(
          of: first,
          matching: find.textContaining('Reviewer: opus → gpt-6.2-sol xhigh'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('tracker-analytics-change-2'),
          matching: find.textContaining(
            'Rule of «Build»: Ask the owner first.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(_words.trackerAnalyticsRow('first_pass')),
        findsOneWidget,
      );
      // Its last value by its heading, each change's number over its line,
      // and the dates of the axis from its first day to its last.
      final chart = _key('tracker-analytics-chart-first_pass');
      expect(
        tester.widget<Text>(_key('tracker-analytics-now-first_pass')).data,
        'now 100',
      );
      expect(
        find.descendant(of: chart, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chart, matching: find.text('Nov 12')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chart, matching: find.text('Dec 12')),
        findsOneWidget,
      );

      await _press(tester, 'tracker-analytics-since-1');
      expect(
        helper.asks.last,
        TrackerAnalyticsAsk.since(DateTime.utc(2026, 11, 25, 10)),
      );
      expect(helper.asks.last.payload, {'since': '2026-11-25T10:00:00.000Z'});
      // Back to the numbers, from the change, named with it; no period
      // is chosen.
      expect(_key('tracker-analytics-block-review'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('tracker-analytics-since'),
          matching: find.textContaining(
            'Since November 25: Reviewer: opus → gpt-6.2-sol xhigh',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(
          of: _key('tracker-analytics-since'),
          matching: find.byTooltip(_words.trackerAnalyticsSinceClear),
        ),
      );
      await tester.pumpAndSettle();
      expect(helper.asks.last, const TrackerAnalyticsAsk.days(30));
      expect(_key('tracker-analytics-since'), findsNothing);

      // A period pressed takes «Before and after» away too.
      await tester.tap(find.text(_words.trackerAnalyticsOverTime));
      await tester.pumpAndSettle();
      await _press(tester, 'tracker-analytics-since-2');
      expect(_key('tracker-analytics-since'), findsOneWidget);
      await tester.tap(find.text(_words.trackerAnalyticsDays(7)));
      await tester.pumpAndSettle();
      expect(helper.asks.last, const TrackerAnalyticsAsk.days(7));
      expect(_key('tracker-analytics-since'), findsNothing);
    });

    testWidgets('a point under the pointer is read out, and a press on it '
        'opens its tasks', (tester) async {
      final helper = _Helper((_) => _full());
      final opened = <int>[];
      final changes = ChangeNotifier();
      addTearDown(changes.dispose);
      var revision = 1;
      await _pump(
        tester,
        helper,
        opened: opened,
        changes: changes,
        mark: () => revision,
      );
      await tester.tap(find.text(_words.trackerAnalyticsOverTime));
      await tester.pumpAndSettle();

      // The point of the last step, from 28 Nov to now: in the middle of
      // the step as counted, not of a week (review of task 269, round 2,
      // finding 2), on the axis from 12 Nov to 12 Dec, past the room of
      // the values on the left.
      final chart = tester.getRect(_key('tracker-analytics-chart-first_pass'));
      final from = DateTime.utc(2026, 11, 12, 12).millisecondsSinceEpoch;
      final to = DateTime.utc(2026, 12, 12, 12).millisecondsSinceEpoch;
      final middle =
          (DateTime.utc(2026, 11, 28).millisecondsSinceEpoch + to) / 2;
      const left = 32.0;
      final x =
          chart.left +
          left +
          (middle - from) / (to - from) * (chart.width - left);
      // 100 %: the top line, under the room for the changes' numbers.
      final at = Offset(x, chart.top + 16);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(x, chart.bottom + 200));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(at);
      await tester.pumpAndSettle();
      final point = _key('tracker-analytics-point-first_pass');
      expect(
        tester.widget<Text>(point).data,
        'Week from Nov 28: 100% — 4 of 4',
      );

      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final tasks = _key('tracker-analytics-point-tasks-first_pass');
      expect(
        find.descendant(of: tasks, matching: find.text('#11 Undo')),
        findsOneWidget,
      );
      await tester.tap(find.text('#11 Undo'));
      await tester.pumpAndSettle();
      expect(opened, [11]);

      // The pointer gone, the pressed point still reads out.
      await mouse.moveTo(Offset(x, chart.bottom + 200));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(point).data,
        'Week from Nov 28: 100% — 4 of 4',
      );

      // Counted again, the same thirty days from a few seconds on: the
      // point stays open (review of task 269, finding 12).
      helper.answer = (_) => _full(
        also: {'from': '2026-11-12T12:00:07Z', 'to': '2026-12-12T12:00:07Z'},
      );
      await tester.pump(const Duration(seconds: 6));
      revision = 2;
      changes.notifyListeners();
      await tester.pumpAndSettle();
      expect(helper.asks, hasLength(2));
      expect(tasks, findsOneWidget);
    });
  });
}
