import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_stage_card.dart';
import 'package:saqlume/tracker/tracker_stage_pills.dart';

const _cycle = [
  TrackerStageMark(id: 'requirements', name: 'Requirements', gate: true),
  TrackerStageMark(id: 'plan', name: 'Plan', optional: true),
  TrackerStageMark(id: 'build', name: 'Build'),
  TrackerStageMark(
    id: 'review',
    name: 'Review',
    rounds: 3,
    limit: Duration(hours: 4),
  ),
  TrackerStageMark(id: 'acceptance', name: 'Acceptance', gate: true),
];

const _epicCycle = [
  TrackerStageMark(id: 'plan', name: 'Plan', gate: true),
  TrackerStageMark(id: 'work', name: 'Work'),
  TrackerStageMark(id: 'summary', name: 'Summary', gate: true),
];

const _yellow = SectionPaint(hue: SectionHue.yellow, step: 0, byOwner: true);

TrackerItem _item({
  String stage = 'review',
  List<String> entered = const ['requirements', 'build'],
  List<String> skipped = const ['plan'],
  bool isEpic = false,
  String stamp = 'a',
}) => TrackerItem(
  number: 322,
  folder: '322-card',
  isEpic: isEpic,
  epic: null,
  title: 'the card',
  status: TrackerStatus.working,
  order: 0,
  created: null,
  closed: null,
  entries: 0,
  images: 0,
  headerBroken: false,
  duplicate: false,
  stage: stage,
  entered: entered,
  skipped: skipped,
  stamp: stamp,
);

DateTime _at(String time) => DateTime.parse('2026-12-14T${time}Z');

TrackerTask _task(
  TrackerItem item, {
  List<TrackerStageVisit> visits = const [],
  List<TrackerEpicTaskRow> epicTasks = const [],
  Map<String, String> reasons = const {},
}) => TrackerTask(
  item: item,
  folder: '',
  body: '',
  entries: const [],
  files: const [],
  visits: visits,
  epicTasks: epicTasks,
  skipReasons: reasons,
);

final _build = [
  TrackerStageVisit(
    stage: 'build',
    entered: _at('10:00:00'),
    left: _at('12:30:00'),
    outcomes: [(at: _at('12:30:00'), text: 'The fields and the feed.')],
    files: [
      (at: _at('11:00:00'), name: 'plan-notes.md'),
      (at: _at('11:10:00'), name: 'sheet.png'),
      (at: _at('11:20:00'), name: 'plan-notes.md'),
      (at: _at('11:30:00'), name: 'plan-notes.md'),
    ],
  ),
  TrackerStageVisit(
    stage: 'build',
    entered: _at('13:05:00'),
    left: _at('14:20:00'),
    cameBack: TrackerStageBack(
      at: _at('13:02:00'),
      from: 'review',
      byOwner: true,
      words: const ['the card blinks'],
    ),
    outcomes: [
      (at: _at('13:40:00'), text: 'First try.'),
      (at: _at('14:20:00'), text: 'The card under the pointer.'),
    ],
  ),
];

final _review = TrackerStageVisit(
  stage: 'review',
  entered: _at('14:20:00'),
  handovers: 1,
  rounds: [
    TrackerVisitRound(
      at: _at('14:40:00'),
      round: 1,
      reviewer: 'codex',
      models: const {
        'reviewer': 'gpt-6.2-sol',
        'effort': 'xhigh',
        'judge': 'opus',
      },
      findings: const [
        TrackerRoundFinding(
          title: 'the outcome is read as a question',
          verdict: TrackerFindingVerdict.defect,
          fate: 'fix',
          severity: TrackerFindingSeverity.p2,
        ),
        TrackerRoundFinding(
          title: 'an old one',
          verdict: TrackerFindingVerdict.defect,
          fate: 'task',
        ),
        TrackerRoundFinding(
          title: 'grey',
          verdict: TrackerFindingVerdict.notDefect,
          fate: 'none',
        ),
      ],
    ),
    TrackerVisitRound(
      at: _at('15:10:00'),
      round: 2,
      reviewer: 'codex',
      findings: const [
        TrackerRoundFinding(
          title: 'the table is too narrow',
          verdict: TrackerFindingVerdict.defect,
          fate: 'offer',
          severity: TrackerFindingSeverity.minor,
          fromFix: true,
        ),
      ],
    ),
    TrackerVisitRound(at: _at('15:20:00'), noRound: 'a small fix'),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Alignment alignment = Alignment.center,
}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: localizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Material(
      child: Align(alignment: alignment, child: child),
    ),
  ),
);

Widget _card(
  String stage, {
  TrackerItem? item,
  TrackerTask? task,
  bool reading = false,
  List<TrackerStageMark> cycle = _cycle,
}) {
  final shown = item ?? _item();
  return TrackerStageCard(
    cycle: cycle,
    item: shown,
    stage: stage,
    task: task,
    reading: reading,
    reasons: task?.skipReasons ?? const {},
    now: _at('15:30:00'),
  );
}

Finder _says(String text) => find.textContaining(text, findRichText: true);

void main() {
  final words = lookupAppLocalizations(const Locale('en'));

  testWidgets('a stage passed twice says each stay, the last first', (
    tester,
  ) async {
    final item = _item();
    await _pump(tester, _card('build', task: _task(item, visits: _build)));
    expect(_says('Build  passed · entered 2 times'), findsOneWidget);
    expect(_says('The card under the pointer.'), findsOneWidget);
    // An earlier outcome of the stay is quieter, with its time.
    expect(_says('«First try.»'), findsOneWidget);
    expect(_says('you sent it back from “Review”:'), findsOneWidget);
    expect(_says('«the card blinks»'), findsOneWidget);
    expect(_says('took 1 h 15 min'), findsOneWidget);
    // A file put three times is named once, uncounted («почему на плашке
    // требования трижды один и тот же файл?», «не надо ×3», the owner on
    // the trial).
    expect(_says('files: plan-notes.md, sheet.png'), findsOneWidget);
    expect(
      tester.getTopLeft(_says('The card under the pointer.')).dy,
      lessThan(tester.getTopLeft(_says('The fields and the feed.')).dy),
    );
    expect(_says('STAY 2 · '), findsOneWidget);
  });

  testWidgets('the rounds of review in a framed table', (tester) async {
    final item = _item();
    await _pump(tester, _card('review', task: _task(item, visits: [_review])));
    expect(_says('Review  now · 2 rounds'), findsOneWidget);
    final table = find.byKey(const ValueKey('tracker-stage-rounds'));
    expect(table, findsOneWidget);
    // A defect written before severities has its column.
    expect(
      find.descendant(
        of: table,
        matching: find.text(words.trackerStageCardUnrated),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: table,
        matching: find.text('codex gpt-6.2-sol xhigh · judge opus'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: table, matching: find.text('no round: a small fix')),
      findsOneWidget,
    );
    final frame = tester.widget<Container>(table).decoration! as BoxDecoration;
    expect(frame.border, isNotNull);
    // Every head is whole: it breaks between its words, never cut short,
    // and the table stays within the card even in the wide font of tests
    // («обрезаны названия. непонятно», the owner on the trial).
    for (final head in [
      words.trackerStageCardUnrated,
      words.trackerStageCardBelowBar,
      words.trackerStageCardUnconfirmed,
      words.trackerStageCardFromFix,
      'Minor',
    ]) {
      final text = find.descendant(of: table, matching: find.text(head));
      expect(text, findsOneWidget, reason: head);
      final paragraph = tester.renderObject<RenderParagraph>(text);
      expect(paragraph.didExceedMaxLines, isFalse, reason: head);
    }
    expect(
      tester.getSize(table).width,
      lessThanOrEqualTo(
        tester
            .getSize(find.byKey(const ValueKey('tracker-stage-card-body')))
            .width,
      ),
    );
    // What a column counts is said over its head.
    expect(
      find.descendant(
        of: table,
        matching: find.byTooltip(words.trackerStageCardBelowBarTip),
      ),
      findsOneWidget,
    );
    // The defects under it, by what became of them.
    expect(_says('P2 · the outcome is read as a question'), findsOneWidget);
    expect(_says('an old one'), findsOneWidget);
    expect(_says('Minor · the table is too narrow'), findsOneWidget);
    expect(find.text(words.trackerStageCardFateOffer), findsOneWidget);
    expect(_says('grey'), findsNothing);
    // The stay now, its limits and the outcome to come.
    expect(_says(words.trackerStageCardOutcomeLater), findsOneWidget);
    expect(_says('since '), findsOneWidget);
  });

  testWidgets('skipped, ahead, gone, not read', (tester) async {
    final item = _item();
    await _pump(
      tester,
      _card('plan', task: _task(item, reasons: {'plan': 'one step'})),
    );
    expect(_says('Plan  skipped'), findsOneWidget);
    expect(_says('one step'), findsOneWidget);
    expect(_says('skipped by session'), findsNothing);
    await _pump(
      tester,
      _card(
        'plan',
        task: TrackerTask(
          item: item,
          folder: '',
          body: '',
          entries: const [],
          files: const [],
          skipReasons: const {'plan': 'one step'},
          skippers: {'plan': (by: 'sq-#322', at: _at('11:02:00'))},
        ),
      ),
    );
    expect(_says('skipped by session sq-#322 · '), findsOneWidget);

    await _pump(tester, _card('acceptance', task: _task(item)));
    expect(_says('Acceptance  ahead'), findsOneWidget);
    expect(_says(words.trackerStageCardGate), findsOneWidget);

    await _pump(tester, _card('old', item: _item(stage: 'old')));
    expect(_says(words.trackerStageGone('old')), findsOneWidget);

    // Passed, with nothing said of it: no summary; still reading.
    await _pump(tester, _card('requirements', task: _task(item)));
    expect(_says(words.trackerStageCardNoSummary), findsOneWidget);
    await _pump(tester, _card('requirements', reading: true));
    expect(_says(words.trackerStageCardReading), findsOneWidget);
  });

  testWidgets("an epic's work says its tasks in a framed table", (
    tester,
  ) async {
    final epic = _item(
      stage: 'summary',
      entered: const ['plan', 'work'],
      skipped: const [],
      isEpic: true,
    );
    await _pump(
      tester,
      _card(
        'work',
        item: epic,
        cycle: _epicCycle,
        task: _task(
          epic,
          epicTasks: [
            for (var n = 1; n <= 8; n++)
              TrackerEpicTaskRow(
                number: 300 + n,
                title: 'task $n',
                status: n < 3 ? 'done' : 'working',
                archived: n == 1,
                rounds: n,
                p2: n == 2 ? 1 : 0,
              ),
          ],
        ),
      ),
    );
    final table = find.byKey(const ValueKey('tracker-stage-epic-tasks'));
    expect(table, findsOneWidget);
    expect(_says('Work  passed · 8 tasks, 2 closed'), findsOneWidget);
    expect(
      find.descendant(of: table, matching: find.text('#302')),
      findsOneWidget,
    );
    // Past six rows the table scrolls within the card.
    expect(
      find.descendant(of: table, matching: find.byType(SingleChildScrollView)),
      findsOneWidget,
    );
    // Another stage of the epic has no table.
    await _pump(
      tester,
      _card('plan', item: epic, cycle: _epicCycle, task: _task(epic)),
    );
    expect(table, findsNothing);
  });

  // The Conversation's strip reads the task as the card opens, after the
  // wait; a neighbour's card comes at once; a stamp changed reads again
  // on the next opening, and an answer to a stamp gone by is dropped.
  testWidgets('the strip reads as the card opens and again on a new stamp', (
    tester,
  ) async {
    var reads = 0;
    final answers = <Completer<TrackerTask>>[];
    Future<TrackerTask> read() {
      reads++;
      final answer = Completer<TrackerTask>();
      answers.add(answer);
      return answer.future;
    }

    Future<void> strip(TrackerItem item) => _pump(
      tester,
      TrackerStageHover(
        cycle: _cycle,
        item: item,
        read: read,
        fresh: item.stamp,
        child: TrackerStagePills(
          cycle: _cycle,
          item: item,
          paint: _yellow,
          plate: Colors.black,
          keyPrefix: 's',
        ),
      ),
      // Room above for the card, as a tab's strip has.
      alignment: const Alignment(0, 0.9),
    );

    await strip(_item());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final card = find.byKey(const ValueKey('tracker-stage-card'));

    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('s-build'))));
    await tester.pump(const Duration(milliseconds: 200));
    expect(card, findsNothing);
    expect(reads, 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(card, findsOneWidget);
    expect(reads, 1);
    expect(_says(words.trackerStageCardReading), findsOneWidget);
    answers.last.complete(_task(_item(), visits: _build));
    await tester.pump();
    await tester.pump();
    expect(_says('The card under the pointer.'), findsOneWidget);

    // The neighbour at once, with no new read.
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('s-review'))),
    );
    await tester.pump();
    expect(_says('Review  now'), findsOneWidget);
    expect(reads, 1);

    // Off it; the stamp changes: the next opening reads again, and an
    // answer late for the old stamp is dropped.
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsNothing);
    await strip(_item(stamp: 'b'));
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('s-build'))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, 2);
    await strip(_item(stamp: 'c'));
    answers.last.complete(_task(_item(), visits: _build));
    await tester.pump();
    expect(_says('The card under the pointer.'), findsNothing);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 300));
  });
}
