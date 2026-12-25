import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/formatting.dart' show formatTimeNear;
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/agent_session.dart' show AgentVendor;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart'
    show AgentMark, AgentSign;
import 'package:saqlume/panel/blocks/agents_block.dart'
    show markCalling, markMoving;
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/hover_card.dart' show programMarkColour;
import 'package:saqlume/shared/whole_commands.dart';
import 'package:saqlume/tracker/tracker_card.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_page.dart' show trackerWhen;
import 'package:saqlume/tracker/tracker_pill.dart'
    show TrackerPill, trackerPillInk, trackerPillWords, trackerStatusClosed;
import 'package:saqlume/tracker/tracker_release_parts.dart';

import '../support/selected_words.dart';
import '../support/tracker_workflow_fixture.dart';

TrackerItem _task({
  TrackerStatus? status = TrackerStatus.review,
  String created = '2026-11-29 12:08',
  String? closed,
  TrackerMode mode = TrackerMode.interactive,
  TrackerTypeKey? type,
  List<int> waits = const [],
  List<String> tags = const [],
  Map<String, String> fields = const {},
}) => TrackerItem(
  number: 24,
  folder: '24-task',
  isEpic: false,
  epic: null,
  title: 'A badge of the unread in the feed of a task',
  status: status,
  order: 0,
  created: created,
  closed: closed,
  entries: 8,
  images: 2,
  headerBroken: false,
  duplicate: false,
  session: 'codex t1',
  mode: mode,
  type: type,
  waits: waits,
  tags: tags,
  fields: fields,
);

TrackerItem _epic({String? session = 'claude l1', String? closed}) =>
    TrackerItem(
      number: 20,
      folder: '20-mir-trass',
      isEpic: true,
      epic: null,
      title: 'A world of the lease model traces',
      status: null,
      order: 0,
      created: '2026-11-21 09:40',
      closed: closed,
      entries: 3,
      images: 0,
      headerBroken: false,
      duplicate: false,
      session: session,
      mode: TrackerMode.auto,
    );

/// The tasks of the epic of column Б of the fourth mock: three done, one at
/// work, one on review, two open, and a dropped one, which is not counted.
List<TrackerItem> _epicTasks() => [
  for (final (index, status) in const [
    TrackerStatus.done,
    TrackerStatus.done,
    TrackerStatus.done,
    TrackerStatus.working,
    TrackerStatus.review,
    TrackerStatus.open,
    TrackerStatus.open,
    TrackerStatus.dropped,
  ].indexed)
    TrackerItem(
      number: 30 + index,
      folder: '20-mir-trass/${30 + index}-task',
      isEpic: false,
      epic: 20,
      title: 'Task ${30 + index}',
      status: status,
      order: index,
      created: '2026-11-21 10:00',
      closed: trackerStatusClosed(status) ? '2026-11-22 10:00' : null,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      session: null,
      mode: TrackerMode.interactive,
    ),
];

Finder _key(String key) => find.byKey(ValueKey(key));

/// The state on the card is solid in its colour, its words in the ink that
/// reads on it, as in the tab of its task.
void _expectSolidState(WidgetTester tester) {
  final found = _key('tracker-card-pill');
  final pill = tester.widget<TrackerPill>(found);
  final box = tester.widget<Container>(
    find.descendant(of: found, matching: find.byType(Container)),
  );
  expect((box.decoration! as BoxDecoration).color, pill.colour);
  expect(pill.colour.a, 1.0);
  final said = find.descendant(of: found, matching: find.text(pill.words));
  expect(
    tester.widget<Text>(said).style!.color,
    trackerPillInk(Theme.of(tester.element(found)), pill.colour),
  );
}

void main() {
  final words = lookupAppLocalizations(const Locale('en'));

  Future<void> pumpCard(
    WidgetTester tester,
    TrackerItem item, {
    void Function(TrackerStatus status)? onStatus,
    VoidCallback? holderOpen,
    void Function(TrackerChange change)? onChange,
    Locale locale = const Locale('en'),
    ValueChanged<int>? onOpenTask,
    TrackerWorkflowRef? workflow,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 260,
            child: TrackerTaskCard(
              item: item,
              holderName: 'saqlume-tracker',
              holderVendor: AgentVendor.codex,
              holderOpen: holderOpen,
              onStatus: onStatus,
              onChange: onChange,
              onOpenTask: onOpenTask,
              workflow: workflow,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // The fields of a type (task 425): «Name · value» under the tags, a line
  // a field with a value.
  group('fields', () {
    final today = DateTime(2026, 12, 22, 9);
    final workflow = TrackerWorkflowRef.fromJson({
      'origin': 'project',
      'cycles': {'task': <Object?>[], 'epic': <Object?>[]},
      'types': [
        trackerTypeJson(
          'post',
          fields: [
            trackerFieldJson('day', 'date', name: 'Day out', row: true),
            trackerFieldJson('time', 'text', name: 'Hour'),
            trackerFieldJson('linkedin-day', 'date', name: 'LinkedIn day'),
            trackerFieldJson(
              'channels',
              'choices',
              name: 'Channels',
              options: ['ru', 'en', 'linkedin'],
              names: {'linkedin': 'LinkedIn'},
            ),
          ],
        ),
      ],
      'default_type': 'post',
    });
    final post = TrackerTypeKey.fromWire('post');
    String line(WidgetTester tester, String key) => tester
        .widget<Text>(_key('tracker-card-field-$key'))
        .textSpan!
        .toPlainText();

    testWidgets('the card lists every field with a value', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpCard(
          tester,
          _task(
            type: post,
            tags: ['ui'],
            fields: {
              'day': '2026-12-23',
              'time': '10:00',
              'channels': 'linkedin, ru',
              'gone': 'x',
            },
          ),
          workflow: workflow,
        );
        expect(_key('tracker-card-fields'), findsOneWidget);
        expect(line(tester, 'day'), 'Day out · Wed 23.12');
        expect(line(tester, 'time'), 'Hour · 10:00');
        expect(line(tester, 'channels'), 'Channels · ru, LinkedIn');
        expect(_key('tracker-card-field-linkedin-day'), findsNothing);
        expect(_key('tracker-card-field-gone'), findsNothing);
        expect(
          tester.getTopLeft(_key('tracker-card-field-day')).dy,
          lessThan(tester.getTopLeft(_key('tracker-card-field-time')).dy),
          reason: 'in the order the type declares them',
        );
        expect(
          tester.getTopLeft(_key('tracker-card-fields')).dy,
          greaterThanOrEqualTo(
            tester.getBottomLeft(_key('tracker-card-tags')).dy,
          ),
        );
      });

      await pumpCard(tester, _task(type: post), workflow: workflow);
      expect(_key('tracker-card-fields'), findsNothing);
    });

    testWidgets('a bad value wears a warning', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpCard(
          tester,
          _task(type: post, fields: {'day': '23.12', 'channels': 'telegram'}),
          workflow: workflow,
        );
        bool warns(String key) => find
            .descendant(
              of: _key('tracker-card-field-$key'),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is AgentMark && widget.sign == AgentSign.warning,
              ),
            )
            .evaluate()
            .isNotEmpty;
        expect(warns('day'), isTrue);
        expect(warns('channels'), isTrue);
        expect(line(tester, 'day'), contains('23.12'));
        expect(
          line(tester, 'day'),
          contains(words.trackerFieldProblem('not_a_date')),
        );
        expect(
          line(tester, 'channels'),
          contains(words.trackerFieldProblem('not_an_option')),
        );
      });
    });
  });

  // A task waiting on others (task 135).
  testWidgets('a waiting card links what it waits on, and a long list '
      'fits its pill', (tester) async {
    final opened = <int>[];
    final waits = [for (var number = 1; number <= 20; number++) number];
    await pumpCard(
      tester,
      _task(status: TrackerStatus.waiting, waits: waits),
      onOpenTask: opened.add,
    );
    expect(tester.takeException(), isNull, reason: 'no overflow');

    await tester.tap(_key('tracker-card-waits-12'));
    await tester.pumpAndSettle();

    expect(opened, [12]);
  });

  testWidgets("the holder's name is a link while it has a press", (
    tester,
  ) async {
    TextDecoration? underline() =>
        tester.widget<Text>(find.text('saqlume-tracker')).style?.decoration;
    await pumpCard(tester, _task());
    expect(underline(), isNot(TextDecoration.underline));

    var pressed = 0;
    await pumpCard(tester, _task(), holderOpen: () => pressed++);
    expect(underline(), TextDecoration.underline);
    await tester.tap(find.text('saqlume-tracker'));
    expect(pressed, 1);
  });

  testWidgets('a task says its state solid, as in its tab (task 499)', (
    tester,
  ) async {
    await pumpCard(tester, _task());
    _expectSolidState(tester);
  });

  // Column А of the fourth mock the owner approved (2026-11-30).
  testWidgets('a task card says what the panel knows', (tester) async {
    await pumpCard(tester, _task(), onStatus: (_) {});

    expect(
      find.text('A badge of the unread in the feed of a task'),
      findsOneWidget,
      reason: 'the whole title',
    );
    expect(find.text('#24 · 24-task'), findsOneWidget);
    expect(_key('tracker-card-pill'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('tracker-card-pill'),
        matching: find.text(words.trackerStatusPill('review')),
      ),
      findsOneWidget,
    );
    expect(find.text('saqlume-tracker'), findsOneWidget);
    expect(find.byType(VendorMark), findsOneWidget);
    // Task 34: OpenAI's knot as every card draws it, not in the colour of
    // the session's name.
    final theme = Theme.of(tester.element(find.byType(TrackerTaskCard)));
    expect(
      tester.widget<VendorMark>(find.byType(VendorMark)).color,
      programMarkColour(
        theme,
        AgentVendor.codex,
        text: theme.textTheme.bodySmall?.color,
      ),
    );
    expect(
      tester.widget<Text>(find.text('saqlume-tracker')).style?.color,
      isNot(tester.widget<VendorMark>(find.byType(VendorMark)).color),
    );
    expect(find.text(words.trackerCardMode('interactive')), findsOneWidget);
    expect(
      find.text(
        words.trackerCardCreated(
          'task',
          trackerWhen(words, '2026-11-29 12:08'),
        ),
      ),
      findsOneWidget,
    );
    expect(find.text(words.trackerCardFeed(8, 2)), findsOneWidget);
    expect(words.trackerCardFeed(8, 2), '8 entries in the feed, 2 files');
    expect(words.trackerCardFeed(1, 0), '1 entry in the feed');
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(ru.trackerCardFeed(8, 2), 'В ленте 8 записей, 2 файла');
    expect(ru.trackerCardCreated('task', 'вчера'), 'Заведена вчера');
    expect(ru.trackerCardCreated('epic', 'вчера'), 'Заведён вчера');
    expect(find.text(words.trackerCardSetStatus), findsOneWidget);
  });

  // Task 363: under the panel's own selection (`compact_panel.dart`) the
  // words ran on, «…in the feed of a task#24 · 24-taskREVIEWsaqlume-tracker».
  testWidgets('a task card is copied as it stands, row by row', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 520,
            child: SelectionArea(
              child: CopiedAsWritten(
                child: TrackerTaskCard(
                  item: _task(waits: const [7, 12]),
                  holderName: 'saqlume-tracker',
                  holderVendor: AgentVendor.codex,
                  onStatus: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      await copiedWhole(tester, find.byType(TrackerTaskCard)),
      'A badge of the unread in the feed of a task\n'
      '#24 · 24-task\n'
      'REVIEW saqlume-tracker\n'
      'Mode: with me\n'
      '${words.trackerCardCreated('task', trackerWhen(words, '2026-11-29 12:08'))}\n'
      '8 entries in the feed, 2 files\n'
      '${words.trackerCardSetStatus}',
    );
  });

  // «Панель» of `docs/records/2026-11-30-tracker-archive-design.md`.
  testWidgets('the card says the mode in feed words', (tester) async {
    await pumpCard(tester, _task(), onStatus: (_) {});
    expect(find.text('Mode: with me'), findsOneWidget);
    await pumpCard(tester, _task(mode: TrackerMode.auto), onStatus: (_) {});
    expect(find.text('Mode: on its own'), findsOneWidget);
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(ru.trackerCardMode('interactive'), 'Режим: со мной');
    expect(ru.trackerCardMode('auto'), 'Режим: самостоятельно');
  });

  // The helper writes the dates of an item as ISO 8601; the card says them
  // as the window says a moment, not the raw stamp. A closed task says no
  // date of its closing: the panel shows only open work.
  testWidgets('a task card says an ISO date as the window does', (
    tester,
  ) async {
    const created = '2026-11-29T12:08:00+00:00';
    await pumpCard(
      tester,
      _task(
        status: TrackerStatus.done,
        created: created,
        closed: '2026-11-30T09:40:00+00:00',
      ),
      onStatus: (_) {},
    );

    final when = trackerWhen(words, created);
    expect(when, isNot(created));
    expect(
      when,
      formatTimeNear(words, DateTime.parse(created), now: clock.now()),
    );
    expect(find.text(words.trackerCardCreated('task', when)), findsOneWidget);
    expect(find.textContaining('2026-11-'), findsNothing, reason: 'no stamp');
  });

  testWidgets('the card offers the statuses the owner sets, not the current', (
    tester,
  ) async {
    final set = <TrackerStatus>[];
    await pumpCard(tester, _task(), onStatus: set.add);

    Finder offered(TrackerStatus status) =>
        _key('tracker-card-status-${status.name}');
    for (final status in [
      TrackerStatus.open,
      TrackerStatus.returned,
      TrackerStatus.done,
      TrackerStatus.dropped,
    ]) {
      expect(offered(status), findsOneWidget, reason: status.name);
    }
    expect(offered(TrackerStatus.working), findsNothing);
    expect(offered(TrackerStatus.review), findsNothing);

    await tester.tap(offered(TrackerStatus.done));
    expect(set, [TrackerStatus.done]);

    await pumpCard(
      tester,
      _task(status: TrackerStatus.open),
      onStatus: set.add,
    );
    expect(offered(TrackerStatus.open), findsNothing, reason: 'the current');
    expect(offered(TrackerStatus.returned), findsOneWidget);
    expect(offered(TrackerStatus.working), findsNothing);
    expect(offered(TrackerStatus.review), findsNothing);

    // Two folders or a broken header: the helper writes to neither.
    await pumpCard(tester, _task());
    expect(find.text(words.trackerCardSetStatus), findsNothing);
    expect(offered(TrackerStatus.open), findsNothing);
  });

  Future<void> pumpEpicCard(
    WidgetTester tester,
    TrackerItem epic,
    List<TrackerItem> tasks, {
    required ({int done, int total}) count,
    Locale locale = const Locale('en'),
  }) async {
    final lead = epic.session != null;
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 260,
            child: TrackerEpicCard(
              epic: epic,
              tasks: tasks,
              count: count,
              leadName: lead ? 'saqlume-TLA+' : null,
              leadVendor: lead ? AgentVendor.claude : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an epic says its state solid, as in its tab (task 499)', (
    tester,
  ) async {
    await pumpEpicCard(
      tester,
      _epic(),
      _epicTasks(),
      count: (done: 3, total: 7),
    );
    _expectSolidState(tester);
  });

  // Column Б of the fourth mock the owner approved (2026-11-30).
  testWidgets('an epic card: lead, mode, done of all with the bar and the '
      'statuses', (tester) async {
    await pumpEpicCard(
      tester,
      _epic(),
      _epicTasks(),
      count: (done: 3, total: 7),
    );

    expect(find.text('A world of the lease model traces'), findsOneWidget);
    expect(find.text('#20 · 20-mir-trass'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('tracker-card-pill'),
        matching: find.text('IN PROGRESS'),
      ),
      findsOneWidget,
    );
    expect(find.text('saqlume-TLA+'), findsOneWidget);
    expect(find.byType(VendorMark), findsOneWidget);
    expect(find.text(words.trackerCardMode('auto')), findsOneWidget);
    expect(find.text(words.trackerCardEpicDone(3, 7)), findsOneWidget);
    expect(words.trackerCardEpicDone(3, 7), 'Done 3 of 7');
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(ru.trackerCardEpicDone(3, 7), 'Сделано 3 из 7');
    final bar = tester.widget<LinearProgressIndicator>(
      _key('tracker-card-epic-bar'),
    );
    expect(bar.value, 3 / 7);
    expect(
      tester.getTopLeft(_key('tracker-card-epic-bar')).dy,
      greaterThan(
        tester.getBottomLeft(find.text(words.trackerCardEpicDone(3, 7))).dy,
      ),
      reason: 'the bar under «Done 3 of 7»',
    );
    // The breakdown of the rest, in the words of the statuses, small
    // letters, no zero.
    final breakdown =
        '${words.todoTrackerStatus('working').toLowerCase()} 1 · '
        '${words.todoTrackerStatus('review').toLowerCase()} 1 · '
        '${words.todoTrackerStatus('open').toLowerCase()} 2';
    expect(find.text(breakdown), findsOneWidget);
    expect(
      find.text(
        words.trackerCardCreated(
          'epic',
          trackerWhen(words, '2026-11-21 09:40'),
        ),
      ),
      findsOneWidget,
    );

    await pumpEpicCard(
      tester,
      _epic(),
      _epicTasks(),
      count: (done: 3, total: 7),
      locale: const Locale('ru'),
    );
    expect(find.text('Сделано 3 из 7'), findsOneWidget);
    expect(find.text('в работе 1 · ждёт тебя 1 · открыта 2'), findsOneWidget);

    // A returned task stands between the review and the open, whatever its
    // place in the epic: first here.
    final returned = _epicTasks().first;
    await pumpEpicCard(
      tester,
      _epic(),
      count: (done: 3, total: 8),
      [
        TrackerItem(
          number: 40,
          folder: '20-mir-trass/40-task',
          isEpic: false,
          epic: 20,
          title: 'Task 40',
          status: TrackerStatus.returned,
          order: -1,
          created: returned.created,
          closed: null,
          entries: 0,
          images: 0,
          headerBroken: false,
          duplicate: false,
          session: null,
          mode: returned.mode,
        ),
        ..._epicTasks(),
      ],
    );
    expect(find.text(words.trackerCardEpicDone(3, 8)), findsOneWidget);
    expect(
      find.text(
        '${words.todoTrackerStatus('working').toLowerCase()} 1 · '
        '${words.todoTrackerStatus('review').toLowerCase()} 1 · '
        '${words.todoTrackerStatus('returned').toLowerCase()} 1 · '
        '${words.todoTrackerStatus('open').toLowerCase()} 2',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a closed epic says no lead and no date of its closing; one '
      'with no task counted says no count', (tester) async {
    await pumpEpicCard(
      tester,
      _epic(session: null, closed: '2026-11-30 09:40'),
      [
        for (final task in _epicTasks())
          if (trackerStatusClosed(task.status)) task,
      ],
      count: (done: 3, total: 3),
    );

    expect(
      find.descendant(
        of: _key('tracker-card-pill'),
        matching: find.text('CLOSED'),
      ),
      findsOneWidget,
    );
    expect(find.byType(VendorMark), findsNothing);
    expect(find.textContaining('Closed'), findsNothing);
    expect(find.text(words.trackerCardEpicDone(3, 3)), findsOneWidget);
    expect(_key('tracker-card-epic-breakdown'), findsNothing);

    await pumpEpicCard(
      tester,
      _epic(session: null),
      const [],
      count: (done: 0, total: 0),
    );
    expect(find.text(words.trackerCardEpicDone(0, 0)), findsNothing);
    expect(_key('tracker-card-epic-bar'), findsNothing);
    expect(_key('tracker-card-epic-breakdown'), findsNothing);
  });

  group('stages', () {
    const ref = TrackerWorkflowRef(
      origin: 'standard',
      cycles: (
        task: [
          TrackerStageMark(
            id: 'design',
            name: 'Design',
            gate: true,
            accept: 'accept design',
          ),
          TrackerStageMark(id: 'build', name: 'Build'),
          TrackerStageMark(
            id: 'acceptance',
            name: 'Acceptance',
            gate: true,
            accept: 'accept task',
          ),
        ],
        epic: [
          TrackerStageMark(
            id: 'plan',
            name: 'Plan',
            gate: true,
            accept: 'план принимаю',
          ),
          TrackerStageMark(
            id: 'summary',
            name: 'Summary',
            gate: true,
            accept: 'accept epic',
          ),
        ],
      ),
    );

    TrackerItem staged({
      String stage = 'design',
      TrackerStatus status = TrackerStatus.review,
      int? waitSince = 4,
      String? accepted,
      List<String> tags = const [],
      int openComments = 0,
    }) => TrackerItem(
      number: 24,
      folder: '24-task',
      isEpic: false,
      epic: null,
      title: 'Stages on the card',
      tags: tags,
      status: status,
      order: 0,
      created: null,
      closed: null,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      session: 'codex t1',
      stage: stage,
      entered: const ['design', 'build'],
      accepted: accepted,
      marked: true,
      waitSince: waitSince,
      openComments: openComments,
    );

    Future<List<TrackerChange>> pumpStaged(
      WidgetTester tester,
      TrackerItem item, {
      Locale locale = const Locale('en'),
      bool heardLive = true,
    }) async {
      final changes = <TrackerChange>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 260,
                child: item.isEpic
                    ? TrackerEpicCard(
                        epic: item,
                        tasks: const [],
                        count: (done: 0, total: 0),
                        leadName: null,
                        leadVendor: null,
                        workflow: ref,
                        onChange: changes.add,
                      )
                    : TrackerTaskCard(
                        item: item,
                        holderName: null,
                        holderVendor: null,
                        heardLive: heardLive,
                        onStatus: (_) {},
                        workflow: ref,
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

    testWidgets('a task at a gate: its stage on the pill, accept stage and '
        'return, each pressed with the stage and the wait of the item drawn', (
      tester,
    ) async {
      final changes = await pumpStaged(tester, staged());
      expect(
        find.descendant(
          of: _key('tracker-card-pill'),
          matching: find.text(' · Design'),
        ),
        findsOneWidget,
      );
      expect(find.text(words.trackerStageWaits('Design')), findsOneWidget);
      expect(_key('tracker-card-stage-accept'), findsNothing);

      await tester.tap(_key('tracker-card-stage-accept-stage'));
      await tester.pumpAndSettle();
      expect(changes.single.toJson(), {
        'kind': 'accept_stage',
        'number': 24,
        'stage': 'design',
        'since': 4,
      });

      await tester.tap(_key('tracker-card-stage-return'));
      await tester.pumpAndSettle();
      expect(find.text('Design'), findsOneWidget, reason: 'the current one');
      expect(find.text('Build'), findsNothing, reason: 'none after it');
      await tester.tap(find.text('Design'));
      await tester.pumpAndSettle();
      expect(changes.last.toJson(), {
        'kind': 'return_to_stage',
        'number': 24,
        'stage': 'design',
      });
    });

    testWidgets('the owner\'s comments still open are said by the acceptance '
        'and do not hold it', (tester) async {
      final open = _key('tracker-card-open-comments');
      final changes = await pumpStaged(tester, staged(openComments: 2));
      expect(tester.widget<Text>(open).data, words.lineCommentsOpenNear(2));
      await tester.tap(_key('tracker-card-stage-accept-stage'));
      await tester.pumpAndSettle();
      expect(changes, hasLength(1));
      await pumpStaged(tester, staged());
      expect(open, findsNothing);
      // At work nothing is accepted: its tab counts them.
      await pumpStaged(
        tester,
        staged(openComments: 2, status: TrackerStatus.working),
      );
      expect(open, findsNothing);
    });

    testWidgets('on its last stage the card says accept', (tester) async {
      final changes = await pumpStaged(
        tester,
        staged(stage: 'acceptance', waitSince: 9),
      );
      expect(_key('tracker-card-stage-accept-stage'), findsNothing);
      await tester.tap(_key('tracker-card-stage-accept'));
      await tester.pumpAndSettle();
      expect(changes.single.toJson(), {
        'kind': 'accept_stage',
        'number': 24,
        'stage': 'acceptance',
        'since': 9,
      });
    });

    testWidgets('accepted on its last stage, it says it waits for its '
        'session to close it, with no second accept', (tester) async {
      await pumpStaged(
        tester,
        staged(stage: 'acceptance', waitSince: 9, accepted: 'acceptance'),
      );
      expect(
        tester.widget<Text>(_key('tracker-card-stage-said')).data,
        words.trackerStageAcceptedLast,
      );
      expect(_key('tracker-card-stage-accept'), findsNothing);
      expect(_key('tracker-card-stage-return'), findsOneWidget);
      // It no longer waits for the owner: its pill does not call.
      final pill = _key('tracker-card-pill');
      final said = tester.widget<TrackerPill>(pill);
      expect(said.words, words.trackerAcceptedPill);
      expect(
        said.colour,
        markMoving(Theme.of(tester.element(pill)).brightness),
      );
    });

    testWidgets('accepted on its last stage with its holder gone, it offers '
        'accept again', (tester) async {
      final changes = await pumpStaged(
        tester,
        staged(stage: 'acceptance', waitSince: 9, accepted: 'acceptance'),
        heardLive: false,
      );
      expect(find.text(words.trackerStageAcceptedLast), findsNothing);
      final pill = _key('tracker-card-pill');
      final waits = tester.widget<TrackerPill>(pill);
      expect(waits.words, words.trackerStatusPill('review'));
      expect(
        waits.colour,
        markCalling(Theme.of(tester.element(pill)).brightness),
      );
      await tester.tap(_key('tracker-card-stage-accept'));
      await tester.pumpAndSettle();
      expect(changes.single.toJson(), {
        'kind': 'accept_stage',
        'number': 24,
        'stage': 'acceptance',
        'since': 9,
      });
    });

    testWidgets('at work, its stage on the pill and no buttons', (
      tester,
    ) async {
      await pumpStaged(
        tester,
        staged(stage: 'build', status: TrackerStatus.working, waitSince: null),
      );
      expect(find.text(' · Build'), findsOneWidget);
      expect(_key('tracker-card-stage-accept-stage'), findsNothing);
      expect(_key('tracker-card-stage-return'), findsNothing);
    });

    testWidgets('an epic at a gate waits for the owner, with the same two', (
      tester,
    ) async {
      final changes = await pumpStaged(
        tester,
        TrackerItem(
          number: 20,
          folder: '20-epic',
          isEpic: true,
          epic: null,
          title: 'An epic at its gate',
          status: null,
          order: 0,
          created: null,
          closed: null,
          entries: 0,
          images: 0,
          headerBroken: false,
          duplicate: false,
          stage: 'plan',
          entered: const ['plan'],
          atGate: 'plan',
          marked: true,
          waitSince: 1,
        ),
        locale: const Locale('ru'),
      );
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(ru.trackerEpicWaitsPill, 'ЖДЁТ ТЕБЯ');
      expect(
        find.descendant(
          of: _key('tracker-card-pill'),
          matching: find.text(ru.trackerEpicWaitsPill),
        ),
        findsOneWidget,
      );
      expect(find.text(' · Plan'), findsOneWidget);
      expect(find.text(ru.trackerStageAccept), findsOneWidget);
      expect(ru.trackerStageAccept, 'Принять');
      // Its gate before the last goes on on the owner's word too (task
      // 213).
      expect(
        find.descendant(
          of: _key('tracker-card-stage-accept-by-word'),
          matching: find.text('или напиши «план принимаю»'),
        ),
        findsOneWidget,
      );
      expect(ru.trackerStageAccept, 'Принять');
      expect(ru.trackerStageReturn, 'Вернуть ▾');
      await tester.tap(_key('tracker-card-stage-accept-stage'));
      await tester.pumpAndSettle();
      expect(changes.single.toJson(), {
        'kind': 'accept_stage',
        'number': 20,
        'stage': 'plan',
        'since': 1,
      });
    });

    // The owner's word on task 52 (2026-12-01): «текст на кнопках смены
    // статуса сейчас можно выделить. надо убрать, чтобы кнопки стали
    // кнопками». The panel draws every card in a [SelectionArea]
    // (`compact_panel.dart`): the card's words are selected, its buttons
    // are not. A tag is a link, as the holder's name: its word is selected,
    // with the hand over it — «теги в карточке тоже сделай с рукой» (the
    // owner, 2026-12-03).
    testWidgets("in the panel's selection a card's buttons are buttons: all "
        'its words selected take none of theirs, and the pointer over a '
        'status pill and a tag is the hand', (tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      MouseCursor? cursor() =>
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);

      Future<String> selected(Widget card) async {
        final area = GlobalKey<SelectionAreaState>();
        SelectedContent? content;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 260,
                  child: SelectionArea(
                    key: area,
                    onSelectionChanged: (selected) => content = selected,
                    child: card,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        area.currentState!.selectableRegion.selectAll();
        await tester.pump();
        return content?.plainText ?? '';
      }

      // Over its words, the hand the pill or the tag sets, not the text
      // cursor of a selected word. A [TextButton]'s words wore its own pointer before
      // too: its ink well hands it to them ([DefaultSelectionStyle]).
      Future<void> handOver(String key, String word) async {
        await mouse.moveTo(
          tester.getCenter(
            find.descendant(of: _key(key), matching: find.text(word)),
          ),
        );
        await tester.pump();
        expect(cursor(), SystemMouseCursors.click, reason: key);
      }

      final task = staged(tags: const ['ui']);
      final taskWords = await selected(
        TrackerTaskCard(
          item: task,
          holderName: null,
          holderVendor: null,
          onStatus: (_) {},
          workflow: ref,
          onChange: (_) {},
          onTag: (_) {},
        ),
      );
      expect(taskWords, contains(task.title), reason: 'the words still are');
      expect(taskWords, contains(words.trackerCardSetStatus));
      expect(taskWords, contains('#ui'), reason: 'a tag is a link');
      await handOver('tracker-card-tags', '#ui');
      for (final status in [
        TrackerStatus.open,
        TrackerStatus.returned,
        TrackerStatus.done,
        TrackerStatus.dropped,
      ]) {
        final word = trackerPillWords(words, status);
        expect(taskWords, isNot(contains(word)), reason: status.name);
        await handOver('tracker-card-status-${status.name}', word);
      }
      for (final (key, word) in [
        ('tracker-card-stage-accept-stage', words.trackerStageAccept),
        ('tracker-card-stage-return', words.trackerStageReturn),
      ]) {
        expect(taskWords, isNot(contains(word)), reason: key);
      }
      // A task at its gate: a quiet line says the owner's words accept it
      // too, the phrase naming the gate (tasks 170 and 256).
      expect(
        find.descendant(
          of: _key('tracker-card-stage-accept-by-word'),
          matching: find.text('or write “accept design”'),
        ),
        findsOneWidget,
      );
      // The «Return ▾» menu goes along: its items are built under its button.
      await tester.tap(_key('tracker-card-stage-return'));
      await tester.pumpAndSettle();
      final returnItem = find.descendant(
        of: _key('tracker-card-stage-return-design'),
        matching: find.byType(RichText),
      );
      expect(tester.widget<RichText>(returnItem).selectionRegistrar, isNull);

      final epic = TrackerItem(
        number: 20,
        folder: '20-epic',
        isEpic: true,
        epic: null,
        title: 'An epic at its gate',
        status: null,
        order: 0,
        created: null,
        closed: null,
        entries: 0,
        images: 0,
        headerBroken: false,
        duplicate: false,
        stage: 'plan',
        entered: const ['plan'],
        atGate: 'plan',
        marked: true,
        waitSince: 1,
      );
      final epicWords = await selected(
        TrackerEpicCard(
          epic: epic,
          tasks: const [],
          count: (done: 0, total: 0),
          leadName: null,
          leadVendor: null,
          workflow: ref,
          onChange: (_) {},
        ),
      );
      expect(epicWords, contains(epic.title));
      for (final (key, word) in [
        ('tracker-card-stage-accept-stage', words.trackerStageAccept),
        ('tracker-card-stage-return', words.trackerStageReturn),
      ]) {
        expect(epicWords, isNot(contains(word)), reason: 'epic $key');
      }
    });
  });

  group('a release', () {
    // A task with no title is `- #5`, which an editor trimming the ends of
    // lines leaves `- #5 ` as; the helper reads both (final review, minor 3).
    test('its composition reads a line with no title', () {
      expect(
        trackerShippedComposition(
          'What is new.\n\n## Composition\n\n'
          '- #5\n- #6 @abc1234\n- #7 @abc1234 Seven\n- #8 \n',
        ),
        [
          (number: 5, title: ''),
          (number: 6, title: ''),
          (number: 7, title: 'Seven'),
          (number: 8, title: ''),
        ],
      );
    });

    const ref = TrackerWorkflowRef(
      origin: 'standard',
      releaseCycle: [
        TrackerStageMark(id: 'changes', name: 'Changes'),
        TrackerStageMark(id: 'acceptance', name: 'Acceptance', gate: true),
        TrackerStageMark(id: 'publish', name: 'Publishing'),
      ],
      releasesOn: true,
    );
    const off = TrackerWorkflowRef(
      origin: 'standard',
      releaseCycle: [
        TrackerStageMark(id: 'changes', name: 'Changes'),
        TrackerStageMark(id: 'acceptance', name: 'Acceptance', gate: true),
        TrackerStageMark(id: 'publish', name: 'Publishing'),
      ],
    );

    TrackerItem release({
      String title = '0.6',
      String folder = '9-0-6',
      bool next = false,
    }) => TrackerItem(
      number: 9,
      folder: folder,
      isEpic: false,
      isRelease: true,
      epic: null,
      title: title,
      status: null,
      order: 0,
      created: '2026-12-01 10:00',
      closed: null,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      stage: 'acceptance',
      entered: const ['changes', 'acceptance'],
      atGate: 'acceptance',
      marked: true,
      waitSince: 5,
      next: next,
    );

    Future<({List<TrackerChange> changes, List<List<TrackerChange>> moves})>
    pumpRelease(
      WidgetTester tester,
      TrackerItem item, {
      TrackerWorkflowRef workflow = ref,
      List<({int number, String title})>? composition,
      List<int> unfinished = const [],
    }) async {
      final changes = <TrackerChange>[];
      final moves = <List<TrackerChange>>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 260,
                child: TrackerReleaseCard(
                  release: item,
                  count: (done: 2, total: 3),
                  leadName: null,
                  leadVendor: null,
                  workflow: workflow,
                  composition: composition,
                  unfinished: unfinished,
                  onChange: changes.add,
                  onMoves: moves.add,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (changes: changes, moves: moves);
    }

    // A command in its title stays whole where it wraps (review of task
    // 257, finding 4).
    testWidgets('its title keeps a command whole', (tester) async {
      await pumpRelease(tester, release(title: 'Ритуал /handoff-check'));
      expect(
        find.text(
          'Ритуал $breakBefore/${wordJoiner}handoff-${wordJoiner}check',
        ),
        findsOneWidget,
      );
    });

    testWidgets('its state is solid, as in its tab (task 499)', (tester) async {
      await pumpRelease(tester, release());
      _expectSolidState(tester);
    });

    testWidgets('at its acceptance it lists the composition the owner sees, '
        'and accept stage sends it', (tester) async {
      final pressed = await pumpRelease(
        tester,
        release(),
        composition: const [
          (number: 3, title: 'Login'),
          (number: 7, title: 'Logout'),
        ],
      );
      expect(find.text('0.6'), findsOneWidget);
      expect(find.text(words.trackerStageWaits('Acceptance')), findsOneWidget);
      expect(
        find.descendant(
          of: _key('tracker-card-pill'),
          matching: find.text(words.trackerEpicWaitsPill),
        ),
        findsOneWidget,
      );
      expect(find.text('#3 Login'), findsOneWidget);
      expect(find.text('#7 Logout'), findsOneWidget);
      expect(_key('tracker-card-release-move'), findsNothing);

      await tester.tap(_key('tracker-card-stage-accept-stage'));
      await tester.pumpAndSettle();
      expect(pressed.changes.single.toJson(), {
        'kind': 'accept_stage',
        'number': 9,
        'stage': 'acceptance',
        'since': 5,
        'composition': [3, 7],
      });
    });

    testWidgets('its composition unknown, it waits with no accept stage', (
      tester,
    ) async {
      await pumpRelease(tester, release());
      expect(find.text(words.trackerStageWaits('Acceptance')), findsOneWidget);
      expect(_key('tracker-card-stage-accept-stage'), findsNothing);
      expect(_key('tracker-card-stage-return'), findsOneWidget);
    });

    testWidgets('a task not done: the move in place of accept stage, one '
        'press for them all', (tester) async {
      final pressed = await pumpRelease(
        tester,
        release(),
        composition: const [
          (number: 3, title: 'Login'),
          (number: 7, title: 'Logout'),
        ],
        unfinished: const [7],
      );
      expect(_key('tracker-card-stage-accept-stage'), findsNothing);
      expect(find.text(words.trackerReleaseMoveUnfinished), findsOneWidget);

      await tester.tap(_key('tracker-card-release-move'));
      await tester.pumpAndSettle();
      expect(pressed.changes, isEmpty);
      expect(
        [for (final move in pressed.moves.single) move.toJson()],
        [
          {
            'kind': 'move_to_release',
            'number': 7,
            'release': 'next',
            'from': 9,
          },
        ],
      );
    });

    testWidgets('releases off: it says so and offers nothing', (tester) async {
      await pumpRelease(
        tester,
        release(),
        workflow: off,
        composition: const [(number: 3, title: 'Login')],
        unfinished: const [3],
      );
      expect(find.text(words.trackerReleasesOff), findsOneWidget);
      for (final key in [
        'tracker-card-stage-accept-stage',
        'tracker-card-stage-return',
        'tracker-card-release-move',
      ]) {
        expect(_key(key), findsNothing, reason: key);
      }
      expect(find.byType(TextButton), findsNothing);
    });

    testWidgets('one with no version yet is the next release', (tester) async {
      await pumpRelease(
        tester,
        release(title: 'release', folder: '9-release', next: true),
      );
      expect(find.text(words.trackerReleaseNext), findsOneWidget);
      expect(find.text('release'), findsNothing);
    });

    testWidgets('one with no version yet and no longer next is named by its '
        'number', (tester) async {
      await pumpRelease(tester, release(title: 'release', folder: '9-release'));
      expect(find.text(words.trackerReleaseUntitled(9)), findsOneWidget);
      expect(find.text('Release 9'), findsOneWidget);
      expect(find.text(words.trackerReleaseNext), findsNothing);
      expect(
        lookupAppLocalizations(const Locale('ru')).trackerReleaseUntitled(9),
        'Выпуск 9',
      );
    });
  });

  group("a task's release", () {
    const on = TrackerWorkflowRef(origin: 'standard', releasesOn: true);
    const off = TrackerWorkflowRef(origin: 'standard');

    TrackerItem release(
      int number,
      String title, {
      bool next = false,
      String? folder,
    }) => TrackerItem(
      number: number,
      folder: folder ?? '$number-${title.replaceAll('.', '-')}',
      isEpic: false,
      isRelease: true,
      epic: null,
      title: title,
      status: null,
      order: 0,
      created: '2026-12-01 10:00',
      closed: null,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      next: next,
    );

    TrackerArchiveRow row(
      int number,
      String title, {
      String kind = 'release',
      String closed = '2026-11-01T10:00:00+05:00',
    }) => TrackerArchiveRow.fromJson({
      'number': number,
      'kind': kind,
      'status': kind == 'task' ? 'done' : 'closed',
      'title': title,
      'epic': null,
      'release': null,
      'path': '$number-x',
      'created': null,
      'closed': closed,
      'commit': 'c0ffee12',
    });

    TrackerItem task({
      int? inRelease,
      List<int> alsoIn = const [],
      int? foundIn,
      TrackerStatus status = TrackerStatus.working,
    }) => TrackerItem(
      number: 24,
      folder: '24-task',
      isEpic: false,
      epic: null,
      title: 'A task with a release',
      status: status,
      order: 0,
      created: null,
      closed: null,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      release: inRelease,
      alsoIn: alsoIn,
      foundIn: foundIn,
    );

    /// The list with the next release 20, release 21 «0.7» open, and the
    /// index with releases 5 «0.5.1» and 8 «0.5» closed, 5 the later,
    /// release 6, closed before both with no name, a task and an epic.
    TrackerTaskReleases releases({TrackerWorkflowRef workflow = on}) =>
        TrackerTaskReleases.of(
          TrackerList(
            project: '/p',
            exists: true,
            revision: 1,
            items: [
              release(20, 'release', next: true, folder: '20-release'),
              release(21, '0.7'),
              task(),
            ],
            aliases: const {},
            notes: null,
            workflow: workflow,
          ),
          TrackerArchiveRows(
            version: 'v1',
            complete: true,
            rows: [
              row(5, '0.5.1', closed: '2026-11-25T10:00:00+05:00'),
              row(7, 'A task shipped', kind: 'task'),
              row(8, '0.5', closed: '2026-11-20T10:00:00+05:00'),
              row(6, '', closed: '2026-11-10T10:00:00+05:00'),
              row(9, 'An epic', kind: 'epic'),
            ],
          ),
        );

    Future<({List<TrackerChange> changes, List<int> asked})> pumpTask(
      WidgetTester tester,
      TrackerItem item, {
      TrackerTaskReleases? choices,
    }) async {
      final changes = <TrackerChange>[];
      final asked = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 260,
                child: TrackerTaskCard(
                  item: item,
                  holderName: null,
                  holderVendor: null,
                  onStatus: (_) {},
                  workflow: (choices ?? releases()).on ? on : off,
                  onChange: changes.add,
                  releases: choices ?? releases(),
                  onNewRelease: () => asked.add(item.number),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (changes: changes, asked: asked);
    }

    testWidgets('«Release ▾» lists the open releases and sends the number '
        'of the one chosen', (tester) async {
      final pressed = await pumpTask(tester, task());
      expect(find.text('Release: next ▾'), findsOneWidget);
      await tester.tap(_key('tracker-card-release'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _key('tracker-card-release-to-20'),
          matching: find.text(words.trackerReleaseNext),
        ),
        findsOneWidget,
      );
      expect(_key('tracker-card-release-to-21'), findsOneWidget);
      expect(_key('tracker-card-release-to-5'), findsNothing);
      expect(_key('tracker-card-release-to-8'), findsNothing);
      expect(find.text(words.trackerReleaseNew), findsOneWidget);
      // Not in a release: nothing to take it out of.
      expect(_key('tracker-card-release-take-out'), findsNothing);

      await tester.tap(_key('tracker-card-release-to-21'));
      await tester.pumpAndSettle();
      expect(pressed.changes.single.toJson(), {
        'kind': 'move_to_release',
        'number': 24,
        'release': 21,
      });
    });

    testWidgets('in a release it says its name and takes it out', (
      tester,
    ) async {
      final pressed = await pumpTask(tester, task(inRelease: 21));
      expect(find.text(words.trackerReleaseOfTask('0.7')), findsOneWidget);
      await tester.tap(_key('tracker-card-release'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerReleaseTakeOut), findsOneWidget);
      await tester.tap(_key('tracker-card-release-take-out'));
      await tester.pumpAndSettle();
      expect(pressed.changes.single.toJson(), {
        'kind': 'move_to_release',
        'number': 24,
        'release': null,
      });
    });

    // Task 420: in two releases, one of them closed, it names both on the
    // card and takes it out of the open one alone.
    testWidgets('in two releases it names both and takes it out of the open '
        'one', (tester) async {
      final pressed = await pumpTask(
        tester,
        task(inRelease: 8, alsoIn: const [21]),
      );
      expect(find.text(words.trackerReleaseOfTask('0.5, 0.7')), findsOneWidget);
      await tester.tap(_key('tracker-card-release'));
      await tester.pumpAndSettle();
      expect(_key('tracker-card-release-in-8'), findsOneWidget);
      expect(_key('tracker-card-release-in-21'), findsOneWidget);
      expect(_key('tracker-card-release-take-out-8'), findsNothing);
      await tester.tap(_key('tracker-card-release-take-out-21'));
      await tester.pumpAndSettle();
      expect(pressed.changes.single.toJson(), {
        'kind': 'move_to_release',
        'number': 24,
        'release': null,
        'from': 21,
      });
    });

    testWidgets('«New release…» is the owner\'s to name: the card hands it '
        'over', (tester) async {
      final pressed = await pumpTask(tester, task());
      await tester.tap(_key('tracker-card-release'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-card-release-new'));
      await tester.pumpAndSettle();
      expect(pressed.asked, [24]);
      expect(pressed.changes, isEmpty);
    });

    testWidgets('«Found in release ▾» lists the closed releases alone, the '
        'newest first, and sends the one chosen', (tester) async {
      final pressed = await pumpTask(tester, task());
      expect(find.text(words.trackerFoundIn), findsOneWidget);
      await tester.tap(_key('tracker-card-found-in'));
      await tester.pumpAndSettle();
      for (final number in [20, 21, 7, 9]) {
        expect(_key('tracker-card-found-in-$number'), findsNothing);
      }
      // Closed later, though its number is the smaller.
      expect(
        tester.getTopLeft(_key('tracker-card-found-in-5')).dy,
        lessThan(tester.getTopLeft(_key('tracker-card-found-in-8')).dy),
      );
      expect(
        find.descendant(
          of: _key('tracker-card-found-in-8'),
          matching: find.text('0.5'),
        ),
        findsOneWidget,
      );
      expect(_key('tracker-card-found-in-none'), findsNothing);

      await tester.tap(_key('tracker-card-found-in-8'));
      await tester.pumpAndSettle();
      expect(pressed.changes.single.toJson(), {
        'kind': 'set_found_in',
        'number': 24,
        'release': 8,
      });
    });

    testWidgets('found in a release the index has not, it says its number, '
        'and it can be cleared', (tester) async {
      final pressed = await pumpTask(tester, task(foundIn: 99));
      expect(find.text(words.trackerReleaseFoundInOf('#99')), findsOneWidget);
      await tester.tap(_key('tracker-card-found-in'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-card-found-in-none'));
      await tester.pumpAndSettle();
      expect(pressed.changes.single.toJson(), {
        'kind': 'set_found_in',
        'number': 24,
        'release': null,
      });
    });

    testWidgets('it names a release in plain words: the next one «next», '
        'none for a closed task in none, a release with no name its '
        'number', (tester) async {
      await pumpTask(tester, task(inRelease: 20));
      expect(find.text('Release: next ▾'), findsOneWidget);
      await pumpTask(tester, task(status: TrackerStatus.dropped));
      expect(find.text('Release: none ▾'), findsOneWidget);
      await pumpTask(tester, task(inRelease: 21, foundIn: 6));
      expect(find.text('Release: 0.7 ▾'), findsOneWidget);
      expect(find.text('Found in release 6 ▾'), findsOneWidget);
      await pumpTask(tester, task(foundIn: 8));
      expect(find.text('Found in release 0.5 ▾'), findsOneWidget);

      final ru = lookupAppLocalizations(const Locale('ru'));
      final choices = releases();
      expect(choices.releaseLabel(ru, task()), 'Выпуск: следующий ▾');
      expect(
        choices.releaseLabel(ru, task(inRelease: 20)),
        'Выпуск: следующий ▾',
      );
      expect(
        choices.releaseLabel(ru, task(status: TrackerStatus.dropped)),
        'Выпуск: нет ▾',
      );
      expect(choices.releaseLabel(ru, task(inRelease: 21)), 'Выпуск: 0.7 ▾');
      expect(choices.foundInLabel(ru, 6), 'Найдено в выпуске 6 ▾');
      expect(choices.foundInLabel(ru, 8), 'Найдено в выпуске 0.5 ▾');
      expect(choices.foundInLabel(ru, null), 'Найдено в выпуске ▾');
    });

    testWidgets('releases off: neither of them', (tester) async {
      await pumpTask(
        tester,
        task(inRelease: 21, foundIn: 8),
        choices: releases(workflow: off),
      );
      expect(_key('tracker-card-release'), findsNothing);
      expect(_key('tracker-card-found-in'), findsNothing);
      expect(find.textContaining('▾'), findsNothing);
    });
  });

  group('the kind of a task and deferring it (task 76)', () {
    Finder offered(TrackerStatus status) =>
        _key('tracker-card-status-${status.name}');

    testWidgets('an open task is deferred from its card; a deferred one goes '
        'back into the plan or closes, never returned', (tester) async {
      final set = <TrackerStatus>[];
      await pumpCard(
        tester,
        _task(status: TrackerStatus.open),
        onStatus: set.add,
      );
      await tester.tap(offered(TrackerStatus.deferred));
      expect(set, [TrackerStatus.deferred]);

      await pumpCard(
        tester,
        _task(status: TrackerStatus.deferred),
        onStatus: set.add,
      );
      expect(offered(TrackerStatus.deferred), findsNothing);
      expect(offered(TrackerStatus.returned), findsNothing);
      for (final status in [
        TrackerStatus.open,
        TrackerStatus.done,
        TrackerStatus.dropped,
      ]) {
        expect(offered(status), findsOneWidget, reason: status.name);
      }
      await tester.tap(offered(TrackerStatus.open));
      expect(set, [TrackerStatus.deferred, TrackerStatus.open]);
    });

    testWidgets('the card shows one kind sign before the title', (
      tester,
    ) async {
      await pumpCard(
        tester,
        _task(type: TrackerTypeKey.bug),
        onStatus: (_) {},
        onChange: (_) {},
      );
      expect(_key('tracker-card-type-bug'), findsOneWidget);
      for (final other in ['feature', 'debt', 'none']) {
        expect(_key('tracker-card-type-$other'), findsNothing, reason: other);
      }
      final sign = tester.getRect(_key('tracker-card-type-bug'));
      final title = tester.getRect(find.text(_task().title));
      expect(sign.right, lessThanOrEqualTo(title.left));
      expect(sign.center.dy, inInclusiveRange(title.top, title.bottom));
    });

    testWidgets('a press on the sign turns feature to bug, bug to tech debt '
        'and tech debt to feature', (tester) async {
      final changes = <TrackerChange>[];
      for (final type in TrackerTypeKey.standard) {
        await pumpCard(tester, _task(type: type), onChange: changes.add);
        await tester.tap(_key('tracker-card-type-${type.key}'));
      }
      expect(
        [for (final change in changes) change.toJson()],
        [
          {'kind': 'set_type', 'number': 24, 'type': 'bug'},
          {'kind': 'set_type', 'number': 24, 'type': 'debt'},
          {'kind': 'set_type', 'number': 24, 'type': 'feature'},
        ],
      );
    });

    // The next is said as «next type», not named (task 424).
    testWidgets("the sign's tip names this kind and that a press turns it", (
      tester,
    ) async {
      await pumpCard(
        tester,
        _task(type: TrackerTypeKey.feature),
        onChange: (_) {},
      );
      expect(find.byTooltip('Feature — press: next type'), findsOneWidget);
      await pumpCard(
        tester,
        _task(type: TrackerTypeKey.debt),
        onChange: (_) {},
        locale: const Locale('ru'),
      );
      expect(find.byTooltip('Техдолг — нажми: следующий тип'), findsOneWidget);
      // Not written to: the kind's name alone, and the sign takes no press.
      await pumpCard(tester, _task(type: TrackerTypeKey.bug));
      expect(find.byTooltip('Bug'), findsOneWidget);
      await tester.tap(_key('tracker-card-type-bug'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a task without a kind shows a dim feature sign and a press '
        'makes it a feature', (tester) async {
      final changes = <TrackerChange>[];
      await pumpCard(tester, _task(), onChange: changes.add);
      expect(_key('tracker-card-type-none'), findsOneWidget);
      expect(
        tester
            .widget<Opacity>(
              find.descendant(
                of: _key('tracker-card-type-none'),
                matching: find.byType(Opacity),
              ),
            )
            .opacity,
        lessThan(1),
      );
      expect(find.byTooltip('No kind — press: first type'), findsOneWidget);
      await tester.tap(_key('tracker-card-type-none'));
      expect(
        [for (final change in changes) change.toJson()],
        [
          {'kind': 'set_type', 'number': 24, 'type': 'feature'},
        ],
      );
    });

    testWidgets('the breakdown of an epic says its deferred tasks last', (
      tester,
    ) async {
      final tasks = [
        ..._epicTasks(),
        for (final number in [40, 41])
          TrackerItem(
            number: number,
            folder: '20-mir-trass/$number-task',
            isEpic: false,
            epic: 20,
            title: 'Task $number',
            status: TrackerStatus.deferred,
            order: number,
            created: '2026-11-21 10:00',
            closed: null,
            entries: 0,
            images: 0,
            headerBroken: false,
            duplicate: false,
            session: null,
            mode: TrackerMode.interactive,
          ),
      ];
      await pumpEpicCard(tester, _epic(), tasks, count: (done: 3, total: 9));
      final breakdown = tester
          .widget<Text>(_key('tracker-card-epic-breakdown'))
          .data!;
      expect(breakdown, endsWith(' · deferred 2'));

      await pumpEpicCard(
        tester,
        _epic(),
        tasks,
        count: (done: 3, total: 9),
        locale: const Locale('ru'),
      );
      expect(
        tester.widget<Text>(_key('tracker-card-epic-breakdown')).data,
        endsWith(' · отложена 2'),
      );
    });
  });

  // «Эпик задачи» of `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`:
  // «убирай перенос, эпик — в карточке» (the owner, 2026-12-04).
  group("a task's epic (task 82)", () {
    TrackerItem epic(int number, String title) => TrackerItem(
      number: number,
      folder: '$number-epic',
      isEpic: true,
      epic: null,
      title: title,
      status: null,
      order: 0,
      created: '2026-11-21 09:40',
      closed: null,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
    );
    final epics = [epic(20, 'A world'), epic(21, 'Feeds')];

    TrackerItem task({
      int? inEpic,
      TrackerStatus status = TrackerStatus.open,
    }) => TrackerItem(
      number: 24,
      folder: inEpic == null ? '24-task' : '$inEpic-epic/24-task',
      isEpic: false,
      epic: inEpic,
      title: 'A task of an epic',
      status: status,
      order: 0,
      created: '2026-11-29 12:08',
      closed: trackerStatusClosed(status) ? '2026-11-30 10:00' : null,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      type: TrackerTypeKey.feature,
    );

    Future<List<TrackerChange>> pumpTask(
      WidgetTester tester,
      TrackerItem item, {
      bool writes = true,
    }) async {
      final changes = <TrackerChange>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 260,
              child: TrackerTaskCard(
                item: item,
                holderName: null,
                holderVendor: null,
                onStatus: null,
                onChange: writes ? changes.add : null,
                epics: epics,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return changes;
    }

    Future<void> press(WidgetTester tester, String key) async {
      await tester.tap(_key(key));
      await tester.pumpAndSettle();
    }

    testWidgets("the card's epic row moves a task into an epic", (
      tester,
    ) async {
      final changes = await pumpTask(tester, task());
      expect(find.text(words.trackerEpicOfTaskNone), findsOneWidget);
      expect(words.trackerEpicOfTaskNone, 'Epic: outside epics ▾');
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(ru.trackerEpicOfTaskNone, 'Эпик: вне эпиков ▾');
      expect(ru.trackerEpicOfTask('#20 Мир'), 'Эпик: #20 Мир ▾');
      expect(
        (words.trackerEpicOutside, ru.trackerEpicOutside),
        ('Outside epics', 'Вне эпиков'),
      );

      await press(tester, 'tracker-card-epic');
      expect(find.text('#20 A world'), findsOneWidget);
      expect(find.text('#21 Feeds'), findsOneWidget);
      expect(
        tester.widget<MenuItemButton>(_key('tracker-card-epic-out')).onPressed,
        isNull,
        reason: 'it is out of epics already',
      );
      await press(tester, 'tracker-card-epic-to-21');
      expect(changes.single.toJson(), {
        'kind': 'place',
        'number': 24,
        'epic': 21,
      });
    });

    testWidgets("the card's epic row takes a task out of epics", (
      tester,
    ) async {
      final changes = await pumpTask(tester, task(inEpic: 20));
      expect(find.text(words.trackerEpicOfTask('#20 A world')), findsOneWidget);

      await press(tester, 'tracker-card-epic');
      expect(
        tester
            .widget<MenuItemButton>(_key('tracker-card-epic-to-20'))
            .onPressed,
        isNull,
        reason: 'the epic it is in',
      );
      await press(tester, 'tracker-card-epic-out');
      expect(changes.single.toJson(), {
        'kind': 'place',
        'number': 24,
        'epic': null,
      });
    });

    testWidgets("a deferred task's card has the epic row; a closed one's "
        'and one the helper does not write to have not', (tester) async {
      await pumpTask(tester, task(status: TrackerStatus.deferred));
      expect(_key('tracker-card-epic'), findsOneWidget);

      await pumpTask(tester, task(status: TrackerStatus.working));
      expect(_key('tracker-card-epic'), findsOneWidget);

      await pumpTask(tester, task(status: TrackerStatus.done));
      expect(_key('tracker-card-epic'), findsNothing);

      await pumpTask(tester, task(), writes: false);
      expect(_key('tracker-card-epic'), findsNothing);
    });

    testWidgets('an epic the list has not is named by its number', (
      tester,
    ) async {
      await pumpTask(tester, task(inEpic: 7));
      expect(find.text(words.trackerEpicOfTask('#7')), findsOneWidget);
    });
  });
}
