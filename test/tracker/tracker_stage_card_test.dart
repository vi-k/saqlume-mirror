import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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
          severity: TrackerFindingSeverity.important,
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
  Locale? locale,
}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: localizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: locale,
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
    // The last outcome of the stay alone: an earlier one is written over
    // by it («очень большая карточка», the owner on the trial).
    expect(_says('First try.'), findsNothing);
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

  // The session stepped back: the card quotes the owner's last words
  // before it (codex review of task 322, finding 4), not calling them its
  // reason, for a question may come before a step of its own (round 2).
  testWidgets('a step back of the session quotes the owner\'s last words', (
    tester,
  ) async {
    final item = _item();
    await _pump(
      tester,
      _card(
        'build',
        task: _task(
          item,
          visits: [
            TrackerStageVisit(
              stage: 'build',
              entered: _at('13:05:00'),
              cameBack: TrackerStageBack(
                at: _at('13:02:00'),
                from: 'review',
                byOwner: false,
                words: const ['what is it?', 'go back and fix the card'],
              ),
            ),
          ],
        ),
      ),
    );
    expect(
      _says('the session went back from “Review”; before it you wrote:'),
      findsOneWidget,
    );
    expect(_says('«go back and fix the card»'), findsOneWidget);
    expect(_says('what is it?'), findsNothing);
  });

  // A task closed on a stage and reopened goes on with the stay: the time
  // closed is not the stage's (codex review of task 322, finding 10).
  testWidgets('a stay leaves out the time its task was closed', (tester) async {
    final item = _item();
    await _pump(
      tester,
      _card(
        'build',
        task: _task(
          item,
          visits: [
            TrackerStageVisit(
              stage: 'build',
              entered: _at('10:00:00'),
              left: _at('12:00:00'),
              away: const Duration(hours: 1),
            ),
          ],
        ),
      ),
    );
    expect(_says('took 1 h'), findsOneWidget);
    expect(_says('took 2 h'), findsNothing);
  });

  // A trial handed over five times and sent back for rework four (task
  // 322's own): the last outcome alone, and for each step back the owner's
  // last words before it, not the questions on the way («у пробы в #322
  // получилась очень большая карточка», the owner on the trial).
  testWidgets('a stay handed over many times says its last outcome', (
    tester,
  ) async {
    final item = _item();
    await _pump(
      tester,
      _card(
        'build',
        task: _task(
          item,
          visits: [
            TrackerStageVisit(
              stage: 'build',
              entered: _at('10:00:00'),
              handovers: 3,
              cameBack: TrackerStageBack(
                at: _at('09:58:00'),
                from: 'review',
                byOwner: true,
                words: const ['what is it?', 'send it back'],
              ),
              outcomes: [
                (at: _at('10:30:00'), text: 'Outcome one.'),
                (at: _at('11:00:00'), text: 'Outcome two.'),
                (at: _at('11:30:00'), text: 'Outcome three.'),
              ],
              reworks: [
                TrackerStageBack(
                  at: _at('10:40:00'),
                  from: 'build',
                  byOwner: false,
                  words: const ['why so?', 'show the answer', 'take the first'],
                ),
              ],
            ),
          ],
        ),
      ),
    );
    expect(_says('Outcome three.'), findsOneWidget);
    expect(_says('Outcome one.'), findsNothing);
    expect(_says('Outcome two.'), findsNothing);
    expect(_says('«take the first»'), findsOneWidget);
    expect(_says('why so?'), findsNothing);
    expect(_says('show the answer'), findsNothing);
    expect(_says('«send it back»'), findsOneWidget);
    expect(_says('what is it?'), findsNothing);
  });

  testWidgets('two stays of review with rounds have a table each', (
    tester,
  ) async {
    // Two tables under one key in one Column were the red screen the
    // owner saw over the plates of review, 2026-12-14.
    final earlier = TrackerStageVisit(
      stage: 'review',
      entered: _at('12:00:00'),
      left: _at('12:40:00'),
      rounds: [
        TrackerVisitRound(
          at: _at('12:30:00'),
          round: 1,
          reviewer: 'codex',
          findings: const [
            TrackerRoundFinding(
              title: 'the first stay',
              verdict: TrackerFindingVerdict.defect,
              fate: 'fix',
              severity: TrackerFindingSeverity.critical,
            ),
          ],
        ),
      ],
    );
    final item = _item();
    await _pump(
      tester,
      _card('review', task: _task(item, visits: [earlier, _review])),
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('tracker-stage-rounds-1')), findsOne);
    expect(find.byKey(const ValueKey('tracker-stage-rounds-2')), findsOne);
    // Taller than the window, the card scrolls rather than run past it.
    final scroll = find.byKey(const ValueKey('tracker-stage-card-scroll'));
    final body = find.byKey(const ValueKey('tracker-stage-card-body'));
    expect(
      tester.getSize(body).height,
      greaterThan(tester.getSize(scroll).height),
    );
  });

  testWidgets('the rounds of review in a framed table', (tester) async {
    final item = _item();
    await _pump(tester, _card('review', task: _task(item, visits: [_review])));
    expect(_says('Review  now · 2 rounds'), findsOneWidget);
    final table = find.byKey(const ValueKey('tracker-stage-rounds-1'));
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
      words.trackerStageCardCritical,
      words.trackerStageCardImportant,
      words.trackerStageCardMinor,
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
    expect(
      _says('important · the outcome is read as a question'),
      findsOneWidget,
    );
    expect(_says('an old one'), findsOneWidget);
    expect(_says('minor · the table is too narrow'), findsOneWidget);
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
                important: n == 2 ? 1 : 0,
                unrated: n == 3 ? 2 : 0,
              ),
          ],
        ),
      ),
    );
    final table = find.byKey(const ValueKey('tracker-stage-epic-tasks'));
    expect(table, findsOneWidget);
    // Defects of rounds before severities have their column, as in the
    // rounds table: three naughts would read as clean rounds.
    expect(
      find.descendant(
        of: table,
        matching: find.text(words.trackerStageCardUnrated),
      ),
      findsOneWidget,
    );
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

  // The name of the stage now and what follows it, cut, are whole in a
  // tooltip of their own (task 500): the card of a stage does not open
  // beside it, whichever cell the pointer came over (the review of 500).
  testWidgets('over the words cut after the cells is their tooltip alone', (
    tester,
  ) async {
    Future<void> strip(double width) => _pump(
      tester,
      SizedBox(
        width: width,
        child: TrackerStageHover(
          cycle: _cycle,
          item: _item(),
          task: _task(_item(), visits: _build),
          child: TrackerStageCells(
            cycle: _cycle,
            item: _item(),
            paint: _yellow,
            plate: Colors.black,
            keyPrefix: 's',
            said: (text: 'the review runs · codex', colour: null),
            tipped: true,
          ),
        ),
      ),
      alignment: const Alignment(0, 0.9),
    );

    await strip(160);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final card = find.byType(TrackerStageCard);
    final tail = find.byKey(const ValueKey('s-now'));
    // The words of the tooltip, not the line's own.
    final line = find.descendant(of: tail, matching: find.byType(RichText));
    final tip = find.byElementPredicate(
      (element) => switch (element.widget) {
        RichText(:final text) =>
          text.toPlainText() == 'Review · the review runs · codex' &&
              !line.evaluate().contains(element),
        _ => false,
      },
    );
    Offset cell(String id) => tester.getCenter(find.byKey(ValueKey('s-$id')));
    Future<void> rest() async {
      for (var step = 0; step < 6; step++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // Straight onto the words: the tooltip, no card.
    await mouse.moveTo(tester.getCenter(tail));
    await rest();
    expect(card, findsNothing);
    expect(tip, findsOneWidget);

    // Onto a cell: its card, and the tooltip goes.
    await mouse.moveTo(cell('acceptance'));
    await rest();
    expect(_says('Acceptance  ahead'), findsOneWidget);
    expect(tip, findsNothing);

    // Back over the words with that card open: the card goes at once, and
    // does not come back as the pointer leaves the strip.
    await mouse.moveTo(tester.getCenter(tail));
    await tester.pump();
    expect(card, findsNothing);
    await rest();
    expect(card, findsNothing);
    expect(tip, findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(card, findsNothing);
    await rest();
    expect(tip, findsNothing);

    // With room for the words they have no tooltip, and the card over them
    // is of the stage they name, not of the last cell crossed.
    await strip(700);
    await mouse.moveTo(cell('acceptance'));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(tail));
    await rest();
    expect(_says('Review  now'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await rest();
  });

  // «показывается карточка какого-то из этапов, хотя указатель не над ним»
  // (the owner, 2026-12-26, task 542): the strip is as wide as the plate it
  // stands on, and beside its pills no card opens.
  testWidgets('beside the stages no card opens, and one open goes', (
    tester,
  ) async {
    await _pump(
      tester,
      SizedBox(
        width: 700,
        child: TrackerStageHover(
          cycle: _cycle,
          item: _item(),
          task: _task(_item(), visits: _build),
          child: TrackerStagePills(
            cycle: _cycle,
            item: _item(),
            paint: _yellow,
            plate: Colors.black,
            keyPrefix: 's',
          ),
        ),
      ),
      alignment: const Alignment(0, 0.9),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final card = find.byType(TrackerStageCard);
    Rect pill(String id) => tester.getRect(find.byKey(ValueKey('s-$id')));
    final beside = pill('acceptance').centerRight + const Offset(40, 0);
    expect(
      tester.getRect(find.byType(TrackerStagePills)).contains(beside),
      isTrue,
      reason: 'the strip goes on past its last pill',
    );

    // Straight into the empty room.
    await mouse.moveTo(beside);
    await tester.pump(const Duration(milliseconds: 400));
    expect(card, findsNothing);

    // Between two pills.
    await mouse.moveTo(pill('build').centerRight + const Offset(2, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(card, findsNothing);

    // Over a pill its card; across the gap the neighbour's at once.
    await mouse.moveTo(pill('build').center);
    await tester.pump(const Duration(milliseconds: 400));
    expect(_says('The card under the pointer.'), findsOneWidget);
    await mouse.moveTo(pill('build').centerRight + const Offset(2, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await mouse.moveTo(pill('review').center);
    await tester.pump();
    expect(_says('Review  now'), findsOneWidget);

    // Off the pills, still over the strip and moving on it: the card goes.
    for (var step = 0; step < 4; step++) {
      await mouse.moveTo(beside + Offset(step * 3, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(card, findsNothing);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 300));
  });

  // An epic's band has the stage now alone where the full view has them all,
  // and a turn of the view keeps the strip: the card over the band is of the
  // stage it names, not of the last one crossed before the turn (task 542).
  testWidgets('the stage now alone has its own card after a turn', (
    tester,
  ) async {
    final strip = GlobalKey();
    Future<void> show(Widget child) => _pump(
      tester,
      TrackerStageHover(
        key: strip,
        cycle: _cycle,
        item: _item(),
        task: _task(_item(), visits: _build),
        child: child,
      ),
      alignment: const Alignment(0, 0.9),
    );

    await show(
      TrackerStagePills(
        cycle: _cycle,
        item: _item(),
        paint: _yellow,
        plate: Colors.black,
        keyPrefix: 's',
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('s-build'))));
    await tester.pump();
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 300));

    await show(
      TrackerStageNow(
        cycle: _cycle,
        item: _item(),
        paint: _yellow,
        plate: Colors.black,
      ),
    );
    await mouse.moveTo(tester.getCenter(find.byType(TrackerStageNow)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_says('Review  now'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 300));
  });

  // The stage changes while the pointer rests on its plate, which stays
  // where it was: the card is of the stage the plate names now.
  testWidgets('a stage that changes under the pointer changes the card', (
    tester,
  ) async {
    final strip = GlobalKey();
    Future<void> show(TrackerItem item) => _pump(
      tester,
      TrackerStageHover(
        key: strip,
        cycle: _cycle,
        item: item,
        task: _task(item, visits: _build),
        child: TrackerStageNow(
          cycle: _cycle,
          item: item,
          paint: _yellow,
          plate: Colors.black,
        ),
      ),
      alignment: const Alignment(0, 0.9),
    );
    await show(_item(stage: 'build', entered: const ['requirements']));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(TrackerStageNow)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(_says('The card under the pointer.'), findsOneWidget);

    await show(_item());
    await tester.pump();
    expect(_says('Review  now'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 300));
  });

  // The heads of the rounds table in the window's face, in Russian, the
  // severities in words: each breaks between its words only, never inside
  // one («кру г», «критичны е» on the sheet after «бери
  // critical/important/minor», the owner, 2026-12-14). Last in the file:
  // the face stays loaded for every case after these.
  group("in the window's face", () {
    final fonts =
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
        'material_fonts';
    final roboto = File('$fonts/Roboto-Regular.ttf');
    setUpAll(() async {
      if (!roboto.existsSync()) return;
      final loader = FontLoader('Roboto');
      for (final face in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']) {
        final bytes = File('$fonts/$face').readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    });
    final skip = roboto.existsSync() ? null : 'no Roboto in FLUTTER_ROOT';

    testWidgets('no head of the rounds table breaks inside a word', (
      tester,
    ) async {
      final ru = lookupAppLocalizations(const Locale('ru'));
      final item = _item();
      await _pump(
        tester,
        _card('review', task: _task(item, visits: [_review])),
        locale: const Locale('ru'),
      );
      final table = find.byKey(const ValueKey('tracker-stage-rounds-1'));
      for (final head in [
        ru.trackerStageCardRound,
        ru.trackerStageCardCritical,
        ru.trackerStageCardImportant,
        ru.trackerStageCardMinor,
        ru.trackerStageCardUnrated,
        ru.trackerStageCardBelowBar,
        ru.trackerStageCardUnconfirmed,
        ru.trackerStageCardFromFix,
      ]) {
        final text = find.descendant(of: table, matching: find.text(head));
        expect(text, findsOneWidget, reason: head);
        final paragraph = tester.renderObject<RenderParagraph>(text);
        final lines = {
          for (final box in paragraph.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: head.length),
          ))
            box.top.round(),
        };
        expect(
          lines.length,
          lessThanOrEqualTo(head.split(' ').length),
          reason: head,
        );
      }
    }, skip: skip != null);

    // The card widens for an epic's tasks too: a title as long as the
    // sheet's is whole beside the severities in words, not «не за…».
    testWidgets("an epic task's title is whole beside the severities", (
      tester,
    ) async {
      final epic = _item(
        stage: 'summary',
        entered: const ['plan', 'work'],
        skipped: const [],
        isEpic: true,
      );
      const title = 'не закрывать окно задачи';
      await _pump(
        tester,
        _card(
          'work',
          item: epic,
          cycle: _epicCycle,
          task: _task(
            epic,
            epicTasks: const [
              TrackerEpicTaskRow(
                number: 234,
                title: title,
                status: 'done',
                rounds: 2,
                important: 1,
                minor: 2,
              ),
            ],
          ),
        ),
        locale: const Locale('ru'),
      );
      final text = find.descendant(
        of: find.byKey(const ValueKey('tracker-stage-epic-tasks')),
        matching: find.text(title),
      );
      expect(
        tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
        isFalse,
      );
    }, skip: skip != null);
  });
}
