import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/drawer_colour.dart' show DrawerColour;
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/agent_session.dart' show SessionEnding;
import 'package:saqlume/core/model/settings.dart' show SectionColourEntry;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/block_colour.dart' show BlockColoursScope;
import 'package:saqlume/panel/blocks/agent_marks.dart'
    show AgentMark, AgentSign;
import 'package:saqlume/panel/blocks/agents_block.dart'
    show markCalling, markMoving;
import 'package:saqlume/panel/blocks/section_colours.dart'
    show
        SectionHue,
        SectionPaint,
        defaultSectionPaint,
        paintSections,
        sectionHueColour;
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/compact_block.dart'
    show
        CardActions,
        BlockFoldMark,
        HereRowGround,
        RowAction,
        RowCardActions,
        hereFrame,
        loudIn,
        sectionInset,
        tintedGround,
        tintedOutline;
import 'package:saqlume/panel/hover_card.dart'
    show HoverCardButtons, HoverCardSurface;
import 'package:saqlume/panel/side_fit.dart';
import 'package:saqlume/tracker/task_send.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_card.dart' show TrackerTaskCard;
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_offers.dart' show trackerRefusalSaid;
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show
        TrackerNumbered,
        TrackerTags,
        trackerQuiet,
        trackerTypeColour,
        trackerTypeColumn;
import 'package:saqlume/tracker/tracker_rows.dart';
import 'package:saqlume/tracker/tracker_sessions.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/found_words.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';
import '../support/tracker_workflow_fixture.dart';

const _project = '/Users/owner/dev/app';

Map<String, Object?> _item(
  int number, {
  String? title,
  String? status = 'open',
  int? epic,
  bool isEpic = false,
  String? folder,
  int? order,
  String? closed,
  bool headerBroken = false,
  bool duplicate = false,
  String? session,
  String? mode,
  List<String>? tags,
  String? stage,
  List<String>? entered,
  List<String>? skipped,
  String? atGate,
  String? accepted,
  String? heard,
  bool? marked,
  int? waitSince,
  bool isRelease = false,
  bool? next,
  int? release,
  String? type,
  List<int>? waits,
  Map<String, String>? fields,
  String? sessionName,
}) => {
  'number': number,
  'session_name': ?sessionName,
  'folder':
      folder ??
      (isEpic
          ? '$number-epic'
          : isRelease
          ? '$number-release'
          : epic == null
          ? '$number-task'
          : '$epic-epic/$number-task'),
  'is_epic': isEpic,
  if (isRelease) 'is_release': true,
  'epic': epic,
  'title': title ?? (isEpic ? 'Epic $number' : 'Task $number'),
  'status': isEpic || isRelease ? null : status,
  'order': order ?? number * 1024,
  'created': '2026-11-19 10:00',
  'closed': closed,
  'entries': 0,
  'images': 0,
  'header_broken': headerBroken,
  'duplicate': duplicate,
  'session': ?session,
  'mode': ?mode,
  'tags': ?tags,
  'stage': ?stage,
  'entered': ?entered,
  'skipped': ?skipped,
  'at_gate': ?atGate,
  'accepted': ?accepted,
  'heard': ?heard,
  'marked': ?marked,
  'wait_since': ?waitSince,
  'next': ?next,
  'release': ?release,
  'type': ?type,
  'waits': ?waits,
  'fields': ?fields,
};

/// The workflow of the cases with releases, as the list says it: releases
/// accumulate unless [on] is false, and a release's acceptance is the gate
/// before its last stage.
Map<String, Object?> _releases({bool on = true, String changes = 'Changes'}) =>
    {
      'origin': 'standard',
      'problems': <Object?>[],
      'releases': on,
      'cycles': {
        ...(_workflow['cycles']! as Map<String, Object?>),
        'release': [
          {'id': 'changes', 'name': changes, 'gate': false},
          {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
          {'id': 'publish', 'name': 'Publishing', 'gate': false},
        ],
      },
    };

/// The workflow of the cases with stages, as the list says it.
const _workflow = <String, Object?>{
  'origin': 'standard',
  'problems': <Object?>[],
  'cycles': {
    'task': [
      {'id': 'design', 'name': 'Design', 'gate': true, 'optional': true},
      {'id': 'build', 'name': 'Build', 'gate': false, 'optional': false},
      {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
    ],
    'epic': [
      {'id': 'plan', 'name': 'Plan', 'gate': true},
      {'id': 'summary', 'name': 'Summary', 'gate': true},
    ],
  },
};

Map<String, Object?> _list(
  List<Map<String, Object?>> items, {
  int revision = 1,
  Map<String, Object?>? archive,
  Map<String, Object?>? workflow,
}) => {
  'project': _project,
  'exists': true,
  'revision': revision,
  'archive': ?archive,
  'workflow': ?workflow,
  'items': items,
  'aliases': <String, Object?>{},
  'notes': null,
};

/// A row of the archive's index as the helper answers it: a task done
/// unless [kind] says otherwise.
Map<String, Object?> _archived(
  int number, {
  String? title,
  String kind = 'task',
  int? epic,
  String? type = 'feature',
  List<String>? tags,
  bool once = false,
  Map<String, String>? fields,
}) => {
  'number': number,
  'kind': kind,
  'status': kind == 'task' ? 'done' : null,
  'title': title ?? 'Old $number',
  'epic': epic,
  'path': '$number-old',
  'created': '2026-11-01T10:00:00+05:00',
  'closed': '2026-11-30T14:02:11+05:00',
  'commit': 'abc1234',
  'type': ?type,
  'tags': ?tags,
  'once': ?(once ? true : null),
  'fields': ?fields,
};

/// The list's word of an archive read, with no epic counted.
const _archive = <String, Object?>{
  'version': 'v1',
  'writable': true,
  'epics': <String, Object?>{},
};

Finder _key(String key) => find.byKey(ValueKey(key));

/// «To the current session» of a session shown that takes every task: ▶
/// of a loose task opens its menu only with a session shown (task 157).
bool _sendsAll(String task, {required bool send, void Function()? onDropped}) =>
    true;

/// The panel as the rows see it: the card a row hands it on the pointer
/// ([TrackerRows.onHover]), gone as the pointer leaves the row unless a menu
/// of it keeps it ([RowCardActions.keepsOpen]; the panel's wait for the
/// pointer on its way to the card is the panel's to test), then gone once
/// let go ([letGo]); closed when the rows say so ([TrackerRows.onCloseCard]).
class _Panel extends ChangeNotifier {
  String? id;
  WidgetBuilder? card;
  RowCardActions? actions;

  /// Every id the rows handed, null for a row left.
  final hovers = <String?>[];

  /// The row's place each of [hovers] came with, as the card stands by it.
  final rects = <Rect>[];
  var changed = 0;
  var closed = 0;

  void hover(
    String? id,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  ) {
    hovers.add(id);
    rects.add(row);
    if (id == null && _kept) return;
    this.id = id;
    this.card = card;
    this.actions = actions;
    notifyListeners();
  }

  void refresh() {
    changed++;
    notifyListeners();
  }

  bool get _kept => actions?.keepsOpen?.call() ?? false;

  /// The pointer is neither on the row nor on the card: the card goes,
  /// unless a menu of it keeps it, as the panel's `_letGo`.
  void letGo() {
    if (id == null || _kept) return;
    id = card = actions = null;
    notifyListeners();
  }

  void close() {
    closed++;
    id = card = actions = null;
    notifyListeners();
  }
}

/// The card beside the rows, as the panel draws it.
Finder _card() => _key('panel-card');

/// The stage now a row names after its cells ([TrackerStageCells], task
/// 245), its counts with it.
String stageNow(WidgetTester tester, String key) =>
    tester.widget<Text>(_key('$key-now')).textSpan!.toPlainText();

/// The [row] of a task of the tracker's blocks, not lit, is words on the
/// ground it stands on: nothing as wide as the row in it has a ground or a
/// line of its own, which would read as the frame «here» (task 268). A
/// pill's line is the pill's.
void expectPlainRow(WidgetTester tester, Finder row) {
  final width = tester.getSize(row).width;
  final boxes = find.descendant(of: row, matching: find.byType(DecoratedBox));
  for (final element in boxes.evaluate()) {
    if (element.size!.width < width - 2) continue;
    final box = (element.widget as DecoratedBox).decoration as BoxDecoration;
    expect(box.border, isNull, reason: '$row: a line round it');
    expect(box.color, isNull, reason: '$row: a ground of its own');
  }
}

/// The colour of the title in [row], beside a pill or with none.
Color? titleIn(WidgetTester tester, Finder row) => switch (tester.widget(
  find
      .descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is TrackerFirstLineBeside || widget is TrackerLeadTitle,
        ),
      )
      .first,
)) {
  TrackerFirstLineBeside(:final style) ||
  TrackerLeadTitle(:final style) => style?.color,
  _ => null,
};

void main() {
  late FakeHelper helper;
  late WindowController window;
  TestGesture? pointer;
  final words = lookupAppLocalizations(const Locale('en'));

  /// What [pumpRows] draws: the releases' view in their group.
  var rowsView = TrackerRowsView.backlog;

  /// The block [pumpRows] draws once pumped, over [rowsView]: a case looks
  /// at another block of the same list (task 125).
  final shownView = ValueNotifier<TrackerRowsView?>(null);
  tearDown(() => shownView.value = null);

  setUp(() {
    rowsView = TrackerRowsView.backlog;
    helper = FakeHelper();
    window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
  });

  List<Map<String, Object?>> changes() => [
    for (final request in helper.requests)
      if (request.type == 'tracker_change')
        (request.payload['change']! as Map).cast<String, Object?>(),
  ];

  /// The rows of [_project] over a list of [items], the helper connected.
  Future<
    ({
      List<int> opened,
      List<int?> added,
      _Panel panel,
      TrackerBook book,
      TrackerCardsOf? Function() cards,
    })
  >
  pumpRows(
    WidgetTester tester,
    List<Map<String, Object?>> items, {
    TrackerSessions? sessions,
    TaskSend? onSend,
    double width = 300,
    ScrollController? scroll,
    ValueListenable<bool>? rowsShown,
    Map<String, Object?>? archive,
    List<Map<String, Object?>> archived = const [],
    Map<String, Object?>? workflow,
    bool held = false,
    ValueListenable<String?>? heldAt,
    double? side,
    List<TrackerRowsView> above = const [],
    Brightness? brightness,
    Map<CompactBlockKind, DrawerColour>? colours,
    bool foldedAtFirst = false,
    ValueChanged<Uri>? onAddress,
  }) async {
    // The groups of an epic are folded at first (task 525): those not closed
    // unfolded here in every block, unless a case says otherwise, for the
    // cases that are about their tasks.
    if (!foldedAtFirst) {
      for (final item in items) {
        if (item['is_epic'] != true) continue;
        for (final shelf in [TrackerShelf.backlog, TrackerShelf.working]) {
          for (final group in [
            TrackerEpicGroup.working,
            TrackerEpicGroup.pending,
          ]) {
            window.setTrackerGroupFolded(
              shelf.keyOf(_project),
              group,
              item['number']! as int,
              folded: false,
            );
          }
        }
      }
    }
    helper.reply(
      'tracker_list',
      _list(items, archive: archive, workflow: workflow),
    );
    helper.reply(
      'tracker_change',
      _list(items, revision: 2, archive: archive, workflow: workflow),
    );
    helper.reply('tracker_archive', {
      'version': archive?['version'],
      'rows': archived,
      'next': null,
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
    final book = TrackerBook(controller)..sessions = sessions;
    addTearDown(book.dispose);
    await tester.runAsync(() async {
      await controller.start();
      await pumpEventQueue();
    });
    if (held) {
      // No rows to watch the list: the summary's tasks are read already.
      await tester.runAsync(() async {
        await book.watch(_project);
        await pumpEventQueue();
      });
    }
    TrackerCardsOf? cards;
    final opened = <int>[];
    final added = <int?>[];
    final panel = _Panel();
    addTearDown(panel.dispose);
    Widget listed(List<Widget> children) =>
        ListView(controller: scroll, shrinkWrap: true, children: children);
    // In a side [side] tall, as the panel holds the tracker block: the rows
    // built as they show (task 82).
    final slot = FitSlot(FitRole.shared);
    Widget sided(List<Widget> children) => SizedBox(
      height: side,
      child: SideFit(
        slots: [slot],
        floorRows: 0,
        children: [
          BlockFit(
            slot: slot,
            child: FitRows.lazyScope(
              slot: slot,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: brightness == null ? null : ThemeData(brightness: brightness),
        // The blocks' colours the owner chose, as the panel hands them down.
        builder: colours == null
            ? null
            : (context, child) => BlockColoursScope(
                chosen: colours,
                onChoose: (_, _) {},
                session: null,
                child: child!,
              ),
        home: Material(
          child: ListenableBuilder(
            listenable: Listenable.merge([
              panel,
              shownView,
              ?rowsShown,
              ?heldAt,
            ]),
            builder: (context, _) => Stack(
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    // The app's own scroll behaviour, as the panel has it.
                    child: ScrollConfiguration(
                      behavior: const MaterialScrollBehavior(),
                      child: (side == null ? listed : sided)([
                        // The blocks over the main one, sharing its panel as
                        // the Tracker tab's In progress and Releases share it
                        // with the tracker block (task 82).
                        for (final view in above)
                          TrackerRows(
                            project: _project,
                            book: book,
                            window: window,
                            onOpen: opened.add,
                            view: view,
                            onHover: panel.hover,
                            cardFor: panel.id,
                            onCardChanged: panel.refresh,
                            onCloseCard: panel.close,
                          ),
                        if (!(rowsShown?.value ?? true))
                          const Text('No tracker here')
                        else if (held)
                          TrackerHeldCards(
                            book: book,
                            project: heldAt == null ? _project : heldAt.value,
                            onAdd: (project, epic) => added.add(epic),
                            onOpenItem: (project, number) => opened.add(number),
                            onSend: onSend,
                            builder: (context, given) {
                              cards = given;
                              return const Text('The summary');
                            },
                          )
                        else
                          TrackerRows(
                            key: ValueKey(shownView.value ?? rowsView),
                            project: _project,
                            book: book,
                            window: window,
                            onOpen: opened.add,
                            onAddress: onAddress,
                            view: shownView.value ?? rowsView,
                            onAdd: added.add,
                            onSend: onSend,
                            onHover: panel.hover,
                            cardFor: panel.id,
                            onCardChanged: panel.refresh,
                            onCloseCard: panel.close,
                          ),
                      ]),
                    ),
                  ),
                ),
                if (panel.card case final card?)
                  Positioned(
                    left: width + 8,
                    top: 0,
                    width: 260,
                    child: KeyedSubtree(
                      key: const ValueKey('panel-card'),
                      child: HoverCardButtons(
                        atLeft: true,
                        buttons: Builder(
                          builder: (context) =>
                              switch (panel.actions?.build(context)) {
                                final List<Widget> buttons
                                    when buttons.isNotEmpty =>
                                  CardActions(children: buttons),
                                _ => const SizedBox.shrink(),
                              },
                        ),
                        child: Builder(builder: card),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (
      opened: opened,
      added: added,
      panel: panel,
      book: book,
      cards: () => cards,
    );
  }

  /// The pointer off the rows and the card.
  Future<void> mouseAway(WidgetTester tester) async {
    await pointer!.moveTo(const Offset(790, 590));
    await tester.pumpAndSettle();
  }

  /// The button of the card whose tooltip is [tip].
  Finder button(String tip) =>
      find.descendant(of: _card(), matching: find.byTooltip(tip));

  /// The pencil of the card, the rename that no card of the tracker has
  /// since task 51 of the tracker.
  Finder pencil() => find.descendant(
    of: _card(),
    matching: find.byWidgetPredicate(
      (widget) => widget is AgentMark && widget.sign == AgentSign.pencil,
    ),
  );

  /// The pointer over [at], or over its first, the row's, when the card says
  /// it too; it leaves first, so that a row whose card was closed under it
  /// hands it again. One mouse for the whole case.
  Future<void> mouseOver(WidgetTester tester, Finder at) async {
    var mouse = pointer;
    if (mouse == null) {
      mouse = pointer = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(() async {
        await mouse!.removePointer();
        pointer = null;
      });
    }
    await mouse.moveTo(const Offset(790, 590));
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(at.first));
    await tester.pumpAndSettle();
  }

  // «показывай номера задач и эпиков в панели» (the owner, 2026-11-29).
  // «я рассчитывал, что это будет одна и та же карточка», «сделай кнопки
  // всегда» (the owner's task 74, 2026-12-04): the summary over a session's
  // Conversation makes the card of a task the session holds with the rows'
  // own code, the tracker's block in sight or not.
  testWidgets("the summary's cards are the rows' own, buttons and all, with "
      'no rows standing; a refusal says why under the card', (tester) async {
    final heldAt = ValueNotifier<String?>(_project);
    addTearDown(heldAt.dispose);
    final rows = await pumpRows(
      tester,
      [
        _item(1, isEpic: true, title: 'Storage'),
        _item(3, epic: 1, stage: 'design', entered: const ['design']),
        _item(5),
        _item(12, isRelease: true, next: true, title: 'release'),
      ],
      workflow: _releases(),
      held: true,
      heldAt: heldAt,
    );
    expect(find.byType(TrackerRows), findsNothing);
    final cards = rows.cards()!;
    expect(cards.partsOf('/Users/owner/dev/other', 3), isNull);
    expect(cards.partsOf(_project, 99), isNull);

    final card = find.byKey(const ValueKey('panel-card'));
    // No «open» in a card: a press on the row opens the item (the owner's
    // task 125).
    for (final (number, open) in [
      (3, 'tracker-card-open-3'),
      (1, 'tracker-card-epic-open-1-epic'),
      (12, 'tracker-card-release-open-12-release'),
    ]) {
      final parts = cards.partsOf(_project, number)!;
      rows.panel.hover('summary', Rect.zero, parts.card, parts.actions);
      await tester.pump();
      if (number == 3) {
        // The row's own: its presses in it, the stage's among them.
        final task = tester.widget<TrackerTaskCard>(
          find.descendant(of: card, matching: find.byType(TrackerTaskCard)),
        );
        expect(task.onChange, isNotNull);
        expect(task.onStatus, isNotNull);
        expect(task.readOnly, isFalse);
      }
      expect(card, findsOneWidget, reason: '#$number');
      expect(_key(open), findsNothing, reason: '#$number');
    }

    // A change the helper refuses says why under the card: there are no
    // rows to say it over.
    helper.refuse(
      'tracker_change',
      code: 'tracker_busy',
      message: 'The tracker is busy; try again.',
    );
    final parts = cards.partsOf(_project, 5)!;
    rows.panel.hover('summary', Rect.zero, parts.card, parts.actions);
    await tester.pump();
    final done = find.descendant(
      of: card,
      matching: _key('tracker-card-status-done'),
    );
    await tester.tap(done);
    await tester.pumpAndSettle();
    final refused = find.descendant(
      of: card,
      matching: _key('tracker-held-refused'),
    );
    expect(refused, findsOneWidget);
    expect(find.text(words.trackerRefused('tracker_busy')), findsOneWidget);

    // Said under the card it came from, and no other: neither another
    // task's, nor the same task's opened again.
    final other = cards.partsOf(_project, 3)!;
    rows.panel.hover('summary-3', Rect.zero, other.card, other.actions);
    await tester.pump();
    expect(refused, findsNothing, reason: "another task's card");
    final again = cards.partsOf(_project, 5)!;
    rows.panel.hover('summary', Rect.zero, again.card, again.actions);
    await tester.pump();
    expect(refused, findsNothing, reason: 'the card opened again');

    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(refused, findsOneWidget);
    helper.stopRefusing('tracker_change');
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(refused, findsNothing);
    expect(changes().last, containsPair('number', 5));

    // A refusal coming once the card is gone — it went as the pointer left
    // it for the dialog — is the project's problem, which the tracker's
    // block says over its rows.
    final sent = changes().length;
    rows.panel.hover('summary-3', Rect.zero, other.card, other.actions);
    await tester.pump();
    await tester.tap(
      find.descendant(of: card, matching: _key('tracker-card-status-done')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget, reason: 'off its last stage');
    rows.panel.close();
    await tester.pump();
    helper.refuse(
      'tracker_change',
      code: 'tracker_busy',
      message: 'The tracker is busy; try again.',
    );
    await tester.tap(find.text(words.trackerClose));
    await tester.pumpAndSettle();
    expect(changes(), hasLength(sent + 1));
    expect(refused, findsNothing);
    expect(
      trackerRefusalSaid(words, rows.book.problem(_project)!),
      words.trackerRefused('tracker_busy'),
    );
    helper.stopRefusing('tracker_change');

    // The session gone while the dialog stands: the card's press changes
    // nothing of a tracker it no longer is of.
    final third = cards.partsOf(_project, 3)!;
    rows.panel.hover('summary-3', Rect.zero, third.card, third.actions);
    await tester.pump();
    await tester.tap(
      find.descendant(of: card, matching: _key('tracker-card-status-done')),
    );
    await tester.pumpAndSettle();
    heldAt.value = null;
    await tester.pump();
    expect(rows.cards(), isNull);
    await tester.tap(find.text(words.trackerClose));
    await tester.pumpAndSettle();
    expect(changes(), hasLength(sent + 1), reason: 'nothing sent');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a task and an epic show their number before the title, '
      'quiet', (tester) async {
    await pumpRows(tester, [
      _item(1, isEpic: true, title: 'Storage'),
      _item(3, epic: 1),
      _item(5),
    ]);

    // The epic and its task 3 on the epic's section, inside the block's in
    // the grey a step on (task 268).
    for (final (number, title, paint) in [
      (1, 'Storage', defaultSectionPaint.nested),
      (3, 'Task 3', defaultSectionPaint.nested),
      (5, 'Task 5', defaultSectionPaint),
    ]) {
      final mark = _key('tracker-number-$number');
      final theme = Theme.of(tester.element(mark));
      expect(tester.widget<Text>(mark).data, '#$number ', reason: title);
      expect(
        tester.getTopRight(mark).dx,
        lessThanOrEqualTo(tester.getTopLeft(find.text(title)).dx),
        reason: title,
      );
      expect(
        tester.widget<Text>(mark).style?.color,
        trackerQuiet(theme, paint.colour(theme.brightness)),
        reason: title,
      );
    }
  });

  // The number is the title's first words: the second line starts under
  // it, not under the title's first word (task 245: «вторая строка
  // начинается под номером»).
  testWidgets("a title's second line starts under its number", (tester) async {
    await pumpRows(tester, [
      _item(4, title: 'A title long enough to take a second line in the panel'),
      _item(1, isEpic: true, title: 'An epic whose title is long as well'),
    ], width: 220);
    for (final (number, rest) in [(4, 'panel'), (1, 'well')]) {
      final lines = find.descendant(
        of: find
            .ancestor(
              of: _key('tracker-number-$number'),
              matching: find.byType(Column),
            )
            .first,
        matching: find.textContaining(rest),
      );
      expect(lines, findsOneWidget, reason: '#$number has a second line');
      expect(
        tester.getTopLeft(lines).dx,
        tester.getTopLeft(_key('tracker-number-$number')).dx,
        reason: '#$number',
      );
    }
  });

  testWidgets('an epic is a section with its tasks inside', (tester) async {
    await pumpRows(tester, [
      _item(1, isEpic: true, title: 'Storage'),
      _item(2, epic: 1),
      _item(3, epic: 1),
      _item(5),
    ]);

    final section = _key('tracker-epic-1-epic');
    for (final title in ['Storage', 'Task 2', 'Task 3']) {
      expect(
        find.descendant(of: section, matching: find.text(title)),
        findsOneWidget,
        reason: title,
      );
    }
    expect(
      find.descendant(of: section, matching: find.text('Task 5')),
      findsNothing,
      reason: 'a loose task is not in the epic',
    );
    // With no colour chosen for its block, in grey: a section inside the
    // block's, in the grey a step on (task 268).
    final theme = Theme.of(tester.element(section));
    final grey = defaultSectionPaint.nested.colour(theme.brightness);
    final box =
        tester.widget<DecoratedBox>(section).decoration as BoxDecoration;
    expect(box.color, tintedGround(theme, grey, depth: 1));
    expect(box.border, isNull);
    expect(box.borderRadius, BorderRadius.circular(6));
    expectPlainRow(tester, _key('tracker-row-1-epic/2-task'));
  });

  // Task 260: the words of a row are written as the Agents block writes a
  // row's in a section — its name toward the section's colour ([loudIn]),
  // its quiet words too, by the tracker's fraction since task 265
  // ([trackerQuiet]) — in the colour of the ground it stands on: the
  // block's own for a row of no section, its epic's in an epic's section, a
  // step on in a task's section inside it ([SectionPaint.nested]), the
  // block's for a release's, grey till task 265. «цвета текста нужно везде
  // поправить по тому же принципу, как в агентах», «везде! не только в
  // плашках задач» (the owner, 2026-12-10 17:00); «в панели трекера в
  // блоках сделай тоже самое. сейчас эпик там всегда серый» (18:02).
  group('the words on the ground of their block or section', () {
    const colours = {
      CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.violet),
      CompactBlockKind.trackerBacklog: DrawerColour.hue(SectionHue.teal),
      CompactBlockKind.trackerReleases: DrawerColour.hue(SectionHue.orange),
    };
    Color hue(SectionHue hue, Brightness brightness) =>
        SectionPaint(hue: hue, step: 0, byOwner: true).colour(brightness);
    Color nested(SectionHue hue, Brightness brightness) => SectionPaint(
      hue: hue,
      step: 0,
      byOwner: true,
    ).nested.colour(brightness);

    Color? textOf(WidgetTester tester, String key) =>
        tester.widget<Text>(_key(key)).style?.color;

    for (final brightness in Brightness.values) {
      testWidgets('In progress, ${brightness.name}', (tester) async {
        rowsView = TrackerRowsView.working;
        // Led, the epic stands in In progress with its tasks (task 168).
        await pumpRows(
          tester,
          [
            _item(1, isEpic: true, title: 'Storage', session: 'claude abc'),
            _item(
              2,
              epic: 1,
              status: 'working',
              stage: 'design',
              entered: const ['design'],
              tags: const ['ui'],
            ),
            _item(3, epic: 1, status: 'done', closed: '2026-11-20 10:00'),
            _item(
              5,
              status: 'working',
              stage: 'design',
              entered: const ['design'],
              tags: const ['ui'],
              mode: 'auto',
            ),
          ],
          sessions: fakeSessions(
            live: {'claude abc'},
            names: {'claude abc': 'saqlume-x'},
          ),
          brightness: brightness,
          colours: colours,
        );
        final theme = Theme.of(tester.element(_key('tracker-row-5-task')));
        expect(theme.brightness, brightness);
        final style = theme.textTheme.bodySmall;
        final violet = hue(SectionHue.violet, brightness);
        Color? loud(Color tint) => loudIn(theme, style, tint)?.color;
        Color quiet(Color tint) => trackerQuiet(theme, tint);

        // Of no epic, on the block's violet ground.
        expect(titleIn(tester, _key('tracker-row-5-task')), loud(violet));
        expect(textOf(tester, 'tracker-number-5'), quiet(violet));
        expect(textOf(tester, 'tracker-stage-5'), quiet(violet));
        expect(textOf(tester, 'tracker-task-mode-5'), quiet(violet));
        expect(
          tester.widget<TrackerTags>(
            find.descendant(
              of: _key('tracker-tags-5'),
              matching: find.byType(TrackerTags),
            ),
          ),
          isA<TrackerTags>().having(
            (tags) => tags.colour,
            'colour',
            quiet(violet),
          ),
        );
        // In its epic, on the epic's ground: the block's violet a step on.
        final inside = nested(SectionHue.violet, brightness);
        expect(
          titleIn(tester, _key('tracker-row-1-epic/2-task')),
          loud(inside),
        );
        expect(textOf(tester, 'tracker-number-2'), quiet(inside));
        expect(textOf(tester, 'tracker-stage-2'), quiet(inside));
        // The epic's heading and its closed fold, on the same ground.
        expect(titleIn(tester, _key('tracker-epic-head-1-epic')), loud(inside));
        expect(textOf(tester, 'tracker-number-1'), quiet(inside));
        expect(textOf(tester, 'tracker-epic-count-1-epic'), quiet(inside));
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: _key('tracker-closed-fold-1-epic'),
                  matching: find.byType(Text),
                ),
              )
              .style
              ?.color,
          quiet(inside),
        );
      });

      testWidgets('the Backlog, ${brightness.name}', (tester) async {
        await pumpRows(
          tester,
          [
            _item(1, isEpic: true, title: 'Storage'),
            _item(2, epic: 1),
            _item(5),
          ],
          brightness: brightness,
          colours: colours,
        );
        final theme = Theme.of(tester.element(_key('tracker-row-5-task')));
        final style = theme.textTheme.bodySmall;
        final teal = hue(SectionHue.teal, brightness);
        expect(
          titleIn(tester, _key('tracker-row-5-task')),
          loudIn(theme, style, teal)?.color,
        );
        expect(textOf(tester, 'tracker-number-5'), trackerQuiet(theme, teal));
        expect(
          titleIn(tester, _key('tracker-row-1-epic/2-task')),
          loudIn(theme, style, nested(SectionHue.teal, brightness))?.color,
        );
        expect(
          titleIn(tester, _key('tracker-epic-head-1-epic')),
          loudIn(theme, style, nested(SectionHue.teal, brightness))?.color,
        );
      });

      testWidgets('the Releases, ${brightness.name}', (tester) async {
        rowsView = TrackerRowsView.releases;
        await pumpRows(
          tester,
          [_item(7, isRelease: true)],
          workflow: _releases(),
          brightness: brightness,
          colours: colours,
        );
        final theme = Theme.of(
          tester.element(_key('tracker-release-head-7-release')),
        );
        final style = theme.textTheme.bodySmall;
        // The block's colour a step on, as an epic's section takes it
        // (tasks 265 and 268).
        final orange = nested(SectionHue.orange, brightness);
        final section =
            tester
                    .widget<DecoratedBox>(_key('tracker-release-7-release'))
                    .decoration
                as BoxDecoration;
        expect(section.color, tintedGround(theme, orange, depth: 1));
        expect(section.border, isNull);
        expect(
          titleIn(tester, _key('tracker-release-head-7-release')),
          loudIn(theme, style, orange)?.color,
        );
        expect(
          textOf(tester, 'tracker-release-count-7'),
          trackerQuiet(theme, orange),
        );
        expect(
          tester.widget<TrackerPill>(_key('tracker-release-pill-7')).colour,
          trackerQuietState(theme, orange),
        );
      });
    }
  });

  // Task 268: a block of the panel stands on the ground of a section at the
  // top of the Agents, and an epic in it as a section inside that one: the
  // colour of its block a step on ([SectionPaint.nested]), its ground a step
  // stronger ([tintedGround], depth 1), no line round it. Its tasks are rows
  // on that ground, as sessions in a section, with no ground or line of
  // their own: a line is the frame «here» alone. In a line of the epic's
  // colour till then (task 260), a task in a blue block read as the one the
  // owner stands at.
  group('an epic a section inside its block, its tasks rows on it', () {
    const colours = {
      CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.violet),
      CompactBlockKind.trackerBacklog: DrawerColour.hue(SectionHue.teal),
      CompactBlockKind.trackerArchive: DrawerColour.hue(SectionHue.orange),
    };

    /// The colour of a section with no colour of its own inside one in
    /// [hue], as the Agents block paints it ([paintSections]).
    Color nested(SectionHue hue, Brightness brightness) {
      final paints = paintSections(
        top: const ['epic'],
        parentOf: const {'task': 'epic'},
        stored: [SectionColourEntry(name: 'epic', colour: hue.name)],
      );
      return paints['task']!.colour(brightness);
    }

    BoxDecoration boxOf(WidgetTester tester, String key) =>
        tester.widget<DecoratedBox>(_key(key)).decoration as BoxDecoration;

    /// The epic's section [section] inside its block's, in [tint].
    void expectEpic(BoxDecoration section, ThemeData theme, Color tint) {
      expect(section.color, tintedGround(theme, tint, depth: 1));
      expect(section.border, isNull, reason: 'no line round it');
      expect(section.borderRadius, BorderRadius.circular(6));
    }

    for (final brightness in Brightness.values) {
      testWidgets('In progress, ${brightness.name}', (tester) async {
        rowsView = TrackerRowsView.working;
        await pumpRows(
          tester,
          [
            _item(1, isEpic: true, title: 'Storage', session: 'claude abc'),
            _item(2, epic: 1, status: 'working'),
            _item(3, epic: 1, status: 'working'),
            _item(5, status: 'working'),
          ],
          sessions: fakeSessions(
            live: {'claude abc'},
            names: {'claude abc': 'saqlume-x'},
          ),
          brightness: brightness,
          colours: colours,
        );
        final theme = Theme.of(tester.element(_key('tracker-row-5-task')));
        expect(theme.brightness, brightness);
        final inside = nested(SectionHue.violet, brightness);
        expectEpic(boxOf(tester, 'tracker-epic-1-epic'), theme, inside);
        for (final task in ['1-epic/2-task', '1-epic/3-task', '5-task']) {
          expectPlainRow(tester, _key('tracker-row-$task'));
        }
        expect(
          titleIn(tester, _key('tracker-row-1-epic/2-task')),
          loudIn(theme, theme.textTheme.bodySmall, inside)?.color,
        );
      });

      for (final lazy in [false, true]) {
        testWidgets(
          'the Backlog${lazy ? ' in a side' : ''}, ${brightness.name}',
          (tester) async {
            await pumpRows(
              tester,
              [
                _item(1, isEpic: true, title: 'Storage'),
                _item(2, epic: 1),
                _item(5),
              ],
              side: lazy ? 400 : null,
              brightness: brightness,
              colours: colours,
            );
            final theme = Theme.of(tester.element(_key('tracker-row-5-task')));
            expectEpic(
              lazy
                  ? tester
                            .widget<DecoratedSliver>(
                              _key('tracker-epic-1-epic'),
                            )
                            .decoration
                        as BoxDecoration
                  : boxOf(tester, 'tracker-epic-1-epic'),
              theme,
              nested(SectionHue.teal, brightness),
            );
            expectPlainRow(tester, _key('tracker-row-1-epic/2-task'));
          },
        );
      }

      testWidgets('the Archive, ${brightness.name}', (tester) async {
        rowsView = TrackerRowsView.archive;
        await pumpRows(
          tester,
          [_item(5)],
          archive: _archive,
          archived: [
            _archived(6, epic: 3),
            _archived(3, kind: 'epic', type: null),
            _archived(4),
          ],
          brightness: brightness,
          colours: colours,
        );
        final theme = Theme.of(tester.element(_key('tracker-archived-epic-3')));
        final inside = nested(SectionHue.orange, brightness);
        expectEpic(boxOf(tester, 'tracker-archived-epic-3'), theme, inside);
        expectPlainRow(tester, _key('tracker-archived-row-6'));
        expect(
          titleIn(tester, _key('tracker-archived-row-6')),
          loudIn(theme, theme.textTheme.bodySmall, inside)?.color,
        );
      });

      // An archived task names its releases under its title, every one of
      // them, open or closed; one in none, a release and releases off name
      // none (review 1 of 420, finding 3, the owner's answer to its
      // question 9).
      if (brightness == Brightness.light) {
        testWidgets('the Archive names the releases of its tasks', (
          tester,
        ) async {
          rowsView = TrackerRowsView.archive;
          final rows = [
            {
              ..._archived(6),
              'release': 8,
              'also_in': [9],
            },
            {..._archived(4), 'release': 8},
            _archived(3),
            {
              ..._archived(8, kind: 'release', type: null),
              'status': 'closed',
              'title': '0.5',
            },
          ];
          await pumpRows(
            tester,
            [_item(9, isRelease: true, title: '0.6', status: null)],
            archive: _archive,
            archived: rows,
            workflow: _releases(),
          );
          String said(int number) => tester
              .widget<Text>(
                find.descendant(
                  of: _key('tracker-archived-releases-$number'),
                  matching: find.byType(Text),
                ),
              )
              .data!;
          expect(said(6), words.trackerBarRelease('0.5, 0.6'));
          expect(said(4), words.trackerBarRelease('0.5'));
          expect(_key('tracker-archived-releases-3'), findsNothing);
          expect(_key('tracker-archived-releases-8'), findsNothing);

          await pumpRows(
            tester,
            const [],
            archive: _archive,
            archived: rows,
            workflow: _releases(on: false),
          );
          expect(_key('tracker-archived-releases-6'), findsNothing);
        });
      }

      testWidgets('no colour chosen, ${brightness.name}', (tester) async {
        await pumpRows(tester, [
          _item(1, isEpic: true, title: 'Storage'),
          _item(2, epic: 1),
        ], brightness: brightness);
        final theme = Theme.of(tester.element(_key('tracker-epic-1-epic')));
        expectEpic(
          boxOf(tester, 'tracker-epic-1-epic'),
          theme,
          nested(SectionHue.grey, brightness),
        );
        expectPlainRow(tester, _key('tracker-row-1-epic/2-task'));
      });
    }
  });

  // Task 268: a card stands on the ground of its row, as a session's card
  // beside the Agents: the block's for a row of no section, the section's
  // for the rest, a release's heading in In progress among the first.
  for (final brightness in Brightness.values) {
    testWidgets('a card stands on the ground of its row, ${brightness.name}', (
      tester,
    ) async {
      const colours = {
        CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.violet),
        CompactBlockKind.trackerReleases: DrawerColour.hue(SectionHue.orange),
      };
      Color tint(SectionHue hue) => sectionHueColour(hue, brightness);
      Color nested(SectionHue hue) => SectionPaint(
        hue: hue,
        step: 0,
        byOwner: true,
      ).nested.colour(brightness);
      Color? ground() => tester
          .widget<HoverCardSurface>(
            find.descendant(
              of: _card(),
              matching: find.byType(HoverCardSurface),
            ),
          )
          .ground;
      final sessions = fakeSessions(
        live: {'claude abc'},
        names: {'claude abc': 'saqlume-x'},
      );

      rowsView = TrackerRowsView.working;
      await pumpRows(
        tester,
        [
          _item(1, isEpic: true, title: 'Storage', session: 'claude abc'),
          _item(2, epic: 1, status: 'working'),
          _item(5, status: 'working'),
          // At its gate, so it waits for the owner in the block.
          _item(
            7,
            isRelease: true,
            title: 'v1.0',
            stage: 'acceptance',
            entered: const ['changes', 'acceptance'],
            atGate: 'acceptance',
            marked: true,
            waitSince: 4,
          ),
        ],
        sessions: sessions,
        workflow: _releases(),
        brightness: brightness,
        colours: colours,
      );
      final theme = Theme.of(tester.element(_key('tracker-row-5-task')));
      final block = tintedGround(theme, tint(SectionHue.violet));
      final epic = tintedGround(theme, nested(SectionHue.violet), depth: 1);
      for (final (row, of) in [
        ('tracker-row-5-task', block),
        ('tracker-release-head-7-release', block),
        ('tracker-epic-head-1-epic', epic),
        ('tracker-row-1-epic/2-task', epic),
      ]) {
        await mouseOver(tester, _key(row));
        expect(ground(), of, reason: row);
      }

      shownView.value = TrackerRowsView.releases;
      await tester.pumpAndSettle();
      await mouseOver(tester, _key('tracker-release-head-7-release'));
      expect(
        ground(),
        tintedGround(theme, nested(SectionHue.orange), depth: 1),
      );
    });
  }

  // Task 260, finding 2 of the first review: a row lit under the pointer, or
  // while its card is open, is lit as the Agents block lights its row — the
  // faint [ThemeData.hoverColor] over the row's own ground, no line round it
  // — so that a task in a coloured epic, the epic's heading and an archived
  // row keep the epic's colour. A grey ground with a grey line until then:
  // the row went grey.
  group('lit under the pointer as the Agents light a row', () {
    const colours = {
      CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.violet),
      CompactBlockKind.trackerArchive: DrawerColour.hue(SectionHue.orange),
    };

    /// The ground [row] is lit with: the first box under it with no key.
    BoxDecoration litOf(WidgetTester tester, Finder row) =>
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: row,
                        matching: find.byWidgetPredicate(
                          (widget) =>
                              widget is DecoratedBox && widget.key == null,
                        ),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;

    void expectLit(
      WidgetTester tester,
      Finder row,
      ThemeData theme,
      String of,
    ) {
      final lit = litOf(tester, row);
      expect(lit.color, theme.hoverColor, reason: of);
      expect(lit.color!.a, lessThan(1), reason: '$of: the ground shows');
      expect(lit.border, isNull, reason: '$of: no line of its own');
    }

    for (final brightness in Brightness.values) {
      testWidgets('In progress, ${brightness.name}', (tester) async {
        rowsView = TrackerRowsView.working;
        await pumpRows(
          tester,
          [
            _item(1, isEpic: true, title: 'Storage', session: 'claude abc'),
            _item(2, epic: 1, status: 'working'),
            _item(5, status: 'working'),
          ],
          sessions: fakeSessions(
            live: {'claude abc'},
            names: {'claude abc': 'saqlume-x'},
          ),
          brightness: brightness,
          colours: colours,
        );
        final theme = Theme.of(tester.element(_key('tracker-row-5-task')));
        expect(theme.brightness, brightness);
        final task = _key('tracker-row-1-epic/2-task');
        expect(litOf(tester, task).color, isNull, reason: 'not lit yet');

        await mouseOver(tester, find.text('Task 2'));
        expectLit(tester, task, theme, 'a task in its epic');

        await mouseOver(tester, find.text('Storage'));
        expectLit(
          tester,
          _key('tracker-epic-head-1-epic'),
          theme,
          'the epic\'s heading',
        );
        expect(litOf(tester, task).color, isNull, reason: 'the task let go');

        await mouseOver(tester, find.text('Task 5'));
        expectLit(
          tester,
          _key('tracker-row-5-task'),
          theme,
          'a task of no epic',
        );
      });

      testWidgets('the Archive, ${brightness.name}', (tester) async {
        rowsView = TrackerRowsView.archive;
        await pumpRows(
          tester,
          [_item(5)],
          archive: _archive,
          archived: [
            _archived(6, epic: 3),
            _archived(3, kind: 'epic', type: null),
          ],
          brightness: brightness,
          colours: colours,
        );
        final theme = Theme.of(tester.element(_key('tracker-archived-epic-3')));
        await mouseOver(tester, find.text('Old 6'));
        expectLit(
          tester,
          _key('tracker-archived-row-6'),
          theme,
          'an archived task in its epic',
        );
        await mouseOver(tester, find.text('Old 3'));
        expectLit(
          tester,
          _key('tracker-archived-epic-head-3'),
          theme,
          'an archived epic\'s heading',
        );
      });
    }
  });

  // Task 268: a task in its epic is a row of the epic's section, laid as the
  // rows of a section of the Agents block: one right under another, from the
  // epic's heading on; the last [sectionInset] over the bottom of the
  // section, as far as from its sides, so that its frame «here» stands clear
  // of the section's edge all round; its words [sectionInset] in from the
  // row's sides, clear of that frame.
  group('a task in its epic laid as a row of a section', () {
    /// The rects of [keys], top first.
    List<Rect> rectsOf(WidgetTester tester, Iterable<String> keys) =>
        [for (final key in keys) tester.getRect(_key(key))]
          ..sort((a, b) => a.top.compareTo(b.top));

    /// The epic 1 led with its tasks 2 and 3 in In progress; the panel the
    /// rows hand their cards.
    Future<_Panel> working(WidgetTester tester) async {
      rowsView = TrackerRowsView.working;
      final shown = await pumpRows(
        tester,
        [
          _item(1, isEpic: true, title: 'Storage', session: 'claude abc'),
          _item(2, epic: 1, status: 'working'),
          _item(3, epic: 1, status: 'working'),
        ],
        sessions: fakeSessions(
          live: {'claude abc'},
          names: {'claude abc': 'saqlume-x'},
        ),
      );
      return shown.panel;
    }

    /// The epic 1 with its tasks 2 and 3 in the Backlog, in a side's lazy
    /// window when [lazy]; the panel the rows hand their cards.
    Future<_Panel> backlog(WidgetTester tester, {required bool lazy}) async =>
        (await pumpRows(tester, [
          _item(1, isEpic: true, title: 'Storage'),
          _item(2, epic: 1),
          _item(3, epic: 1),
          _item(5),
        ], side: lazy ? 400 : null)).panel;

    /// The archived epic 3 with its archived tasks 6 and 7, of no kind, so
    /// that their numbers stand first in their rows.
    Future<void> archived(WidgetTester tester) {
      rowsView = TrackerRowsView.archive;
      return pumpRows(
        tester,
        [_item(5)],
        archive: _archive,
        archived: [
          _archived(6, epic: 3, type: null),
          _archived(7, epic: 3, type: null),
          _archived(3, kind: 'epic', type: null),
        ],
      );
    }

    /// [tasks], the rows of an epic's section keyed [section] under its
    /// heading keyed [head], its group's and its tasks' (task 245), stand
    /// right under it and one another;
    /// the last [sectionInset] over the section's bottom, unless the section
    /// is a sliver's, which has no box to measure.
    void expectRows(
      WidgetTester tester, {
      required String head,
      required List<String> tasks,
      String? section,
    }) {
      final rects = rectsOf(tester, tasks);
      expect(
        rects.first.top,
        tester.getRect(_key(head)).bottom,
        reason: 'from the heading',
      );
      for (var at = 1; at < rects.length; at++) {
        expect(
          rects[at].top,
          rects[at - 1].bottom,
          reason: 'task $at from the one before',
        );
      }
      if (section != null) {
        expect(
          tester.getRect(_key(section)).bottom - rects.last.bottom,
          sectionInset,
          reason: 'the last over the bottom of the epic\'s section',
        );
      }
    }

    /// The words keyed [words] stand [sectionInset] in from the sides of the
    /// row keyed [row].
    void expectInset(WidgetTester tester, String row, String words) {
      final outer = tester.getRect(_key(row));
      final inner = tester.getRect(_key(words));
      expect(inner.left - outer.left, sectionInset, reason: '$words: left');
      expect(outer.right - inner.right, sectionInset, reason: '$words: right');
    }

    testWidgets('one under another, In progress', (tester) async {
      await working(tester);
      expectRows(
        tester,
        head: 'tracker-epic-head-1-epic',
        tasks: [
          'tracker-group-fold-working-1-epic',
          'tracker-row-1-epic/2-task',
          'tracker-row-1-epic/3-task',
        ],
        section: 'tracker-epic-1-epic',
      );
    });

    testWidgets('inset, In progress', (tester) async {
      await working(tester);
      for (final n in [2, 3]) {
        expectInset(tester, 'tracker-row-1-epic/$n-task', 'tracker-words-$n');
      }
    });

    for (final lazy in [false, true]) {
      final where = lazy ? 'the Backlog in a side' : 'the Backlog';
      testWidgets('one under another, $where', (tester) async {
        await backlog(tester, lazy: lazy);
        expectRows(
          tester,
          head: 'tracker-epic-head-1-epic',
          tasks: [
            'tracker-group-fold-pending-1-epic',
            'tracker-row-1-epic/2-task',
            'tracker-row-1-epic/3-task',
          ],
          section: lazy ? null : 'tracker-epic-1-epic',
        );
      });

      testWidgets('inset, $where', (tester) async {
        await backlog(tester, lazy: lazy);
        expectInset(tester, 'tracker-row-1-epic/2-task', 'tracker-words-2');
      });
    }

    testWidgets('one under another, the Archive', (tester) async {
      await archived(tester);
      expectRows(
        tester,
        head: 'tracker-archived-epic-head-3',
        tasks: ['tracker-archived-row-6', 'tracker-archived-row-7'],
        section: 'tracker-archived-epic-3',
      );
    });

    // The pointer walking down the epic is on a row all the way: in a gap of
    // no row's hover the card went and came again a quarter of a second
    // later, at every task (the second review of task 260).
    Future<void> expectWalked(
      WidgetTester tester,
      _Panel panel,
      TrackerRowsView view,
    ) async {
      const tasks = ['1-epic/2-task', '1-epic/3-task'];
      final head = _key('tracker-epic-head-1-epic');
      await mouseOver(tester, head);
      final from = tester.getCenter(head);
      final to = tester.getCenter(_key('tracker-row-${tasks.last}'));
      // What the panel was last handed at each step, null for no row.
      final under = <double, String?>{};
      for (var y = from.dy; y <= to.dy; y++) {
        await pointer!.moveTo(Offset(from.dx, y));
        await tester.pump();
        under[y] = panel.hovers.last;
      }
      expect(
        [
          for (final MapEntry(key: y, :value) in under.entries)
            if (value == null) y,
        ],
        isEmpty,
        reason: 'the pointer on no row: ${under.values.toSet()}',
      );
      expect(under.values.toSet(), {
        TrackerRows.epicId('1-epic', view),
        for (final task in tasks) TrackerRows.rowId(task, view),
      });
      for (final task in tasks) {
        final at = panel.hovers.lastIndexOf(TrackerRows.rowId(task, view));
        expect(
          panel.rects[at].top,
          tester.getRect(_key('tracker-row-$task')).top,
          reason: '$task: the card by its row',
        );
      }
    }

    testWidgets('walked down, In progress', (tester) async {
      await expectWalked(
        tester,
        await working(tester),
        TrackerRowsView.working,
      );
    });

    for (final lazy in [false, true]) {
      testWidgets(
        'walked down, ${lazy ? 'the Backlog in a side' : 'the Backlog'}',
        (tester) async {
          await expectWalked(
            tester,
            await backlog(tester, lazy: lazy),
            TrackerRowsView.backlog,
          );
        },
      );
    }

    // The number first in the row after the column of signs, which the
    // epic's peak puts there (task 245), a section's inset in from its side.
    testWidgets('inset, the Archive', (tester) async {
      await archived(tester);
      for (final n in [6, 7]) {
        expect(
          tester.getRect(_key('tracker-number-$n')).left -
              tester.getRect(_key('tracker-archived-row-$n')).left,
          sectionInset + trackerTypeColumn,
          reason: 'task $n',
        );
      }
    });
  });

  testWidgets('an epic\'s heading: no lead, count by the bar, small', (
    tester,
  ) async {
    // Led, it stands in In progress (task 168).
    rowsView = TrackerRowsView.working;
    await pumpRows(
      tester,
      [
        _item(
          1,
          isEpic: true,
          title: 'Storage',
          session: 'claude abc',
          mode: 'auto',
        ),
        _item(2, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
        _item(3, epic: 1),
      ],
      sessions: fakeSessions(
        live: {'claude abc'},
        names: {'claude abc': 'saqlume-x'},
      ),
    );

    // Its lead is in its card alone; «on its own» under the title (task
    // 245).
    expect(_key('tracker-holder-1'), findsNothing);
    expect(find.text('saqlume-x'), findsNothing);
    expect(find.textContaining('lead'), findsNothing);
    final auto = find.text(words.trackerModeAutoMark);
    expect(auto, findsOneWidget);
    expect(
      tester.getTopLeft(auto).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('Storage')).dy),
      reason: 'it stands under the title',
    );

    final bar = _key('tracker-epic-bar-1-epic');
    final count = _key('tracker-epic-count-1-epic');
    expect(tester.widget<Text>(count).data, words.trackerEpicCount(1, 2));
    expect(
      tester.getTopLeft(count).dx,
      greaterThan(tester.getTopRight(bar).dx),
    );
    expect(tester.getCenter(count).dy, closeTo(tester.getCenter(bar).dy, 6));
    expect(
      tester.getTopLeft(bar).dy,
      greaterThan(tester.getBottomLeft(find.text('Storage')).dy),
      reason: 'not on the first line',
    );
    expect(tester.widget<Text>(count).style?.fontSize, 9);
  });

  testWidgets('an open epic on its own says so without a lead, a closed one '
      'says neither', (tester) async {
    // The closed one stands in the Archive (task 125), over the Backlog here.
    await pumpRows(
      above: [TrackerRowsView.archive],
      tester,
      [
        _item(1, isEpic: true, title: 'Storage', mode: 'auto'),
        _item(
          3,
          isEpic: true,
          title: 'Done one',
          mode: 'auto',
          session: 'claude abc',
          closed: '2026-11-19 09:00',
        ),
      ],
    );

    expect(_key('tracker-holder-1'), findsNothing);
    expect(_key('tracker-epic-mode-1-epic'), findsOneWidget);
    expect(find.text(words.trackerModeAutoMark), findsOneWidget);
    expect(find.text('Done one'), findsOneWidget, reason: 'in its place');
    expect(_key('tracker-epic-mode-3-epic'), findsNothing);
    expect(_key('tracker-holder-3'), findsNothing);
  });

  testWidgets(
    'an open epic of the Backlog wears no pill, a closed one CLOSED',
    (tester) async {
      // The closed one stands in the Archive (task 125), over the Backlog here.
      await pumpRows(
        above: [TrackerRowsView.archive],
        tester,
        [
          _item(1, isEpic: true, title: 'Storage'),
          _item(3, isEpic: true, title: 'Done one', closed: '2026-11-19 09:00'),
        ],
      );

      expect(_key('tracker-epic-pill-1'), findsNothing);
      expect(_key('tracker-holder-1'), findsNothing);
      expect(
        find.descendant(
          of: _key('tracker-epic-pill-3'),
          matching: find.text('CLOSED'),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<TrackerPill>(_key('tracker-epic-pill-3')).dim,
        isTrue,
      );
    },
  );

  testWidgets('an epic folds by its mark on the right and keeps only its '
      'heading and bar', (tester) async {
    await pumpRows(tester, [
      _item(1, isEpic: true, title: 'Storage'),
      _item(2, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
      _item(3, epic: 1),
      _item(4, epic: 1, status: 'dropped', closed: '2026-11-19 12:00'),
      _item(5),
    ]);

    expect(
      tester.widget<Text>(_key('tracker-epic-count-1-epic')).data,
      words.trackerEpicCount(1, 2),
      reason: 'one done of two, the dropped one not counted',
    );
    expect(
      tester.getTopLeft(find.text('Storage')).dy,
      lessThan(tester.getTopLeft(find.text('Task 5')).dy),
      reason: 'the epic among the tasks by number (task 125)',
    );
    expect(
      tester.getCenter(_key('tracker-fold-1-epic')).dx,
      greaterThan(tester.getCenter(find.text('Storage')).dx),
      reason: 'the mark is on the right',
    );

    await tester.tap(_key('tracker-fold-1-epic'));
    await tester.pumpAndSettle();

    expect(window.layout.trackerFolded, {
      _project: {1},
    });
    expect(find.text('Task 3'), findsNothing);
    expect(_key('tracker-epic-bar-1-epic'), findsOneWidget);
    expect(_key('tracker-epic-count-1-epic'), findsOneWidget);

    await tester.tap(_key('tracker-fold-1-epic'));
    await tester.pumpAndSettle();
    expect(window.layout.trackerFolded, isEmpty);
    expect(find.text('Task 3'), findsOneWidget);
  });

  // A closed task its archiving left stands with the archive, which the
  // usual filter leaves out (task 82).
  testWidgets('an epic whose tasks are all closed shows its heading and bar; '
      'the task its archiving left stands under it, folded with the closed '
      'ones', (tester) async {
    // «все задачи эпика, вне зависимости от состояния, идут за эпиком»;
    // «по умолчанию архивные свёрнуты» (the owner, task 168).
    await pumpRows(tester, [
      _item(1, isEpic: true, title: 'Storage'),
      _item(2, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
    ]);

    expect(find.text('Storage'), findsOneWidget);
    expect(find.text('Task 2'), findsNothing);
    expect(_key('tracker-epic-bar-1-epic'), findsOneWidget);
    expect(
      tester.widget<Text>(_key('tracker-epic-count-1-epic')).data,
      words.trackerEpicCount(1, 1),
    );
    final fold = _key('tracker-closed-fold-1-epic');
    expect(
      find.descendant(
        of: fold,
        matching: find.text(words.trackerClosedFold(1)),
      ),
      findsOneWidget,
    );

    await tester.tap(fold);
    await tester.pumpAndSettle();
    expect(find.text('Task 2'), findsOneWidget);
    await tester.tap(fold);
    await tester.pumpAndSettle();
    expect(find.text('Task 2'), findsNothing);

    shownView.value = TrackerRowsView.archive;
    await tester.pumpAndSettle();
    expect(
      find.text('Task 2'),
      findsOneWidget,
      reason: 'in the Archive too, alone (task 136)',
    );
    expect(find.text('Storage'), findsNothing, reason: 'its epic is open');
  });

  // «итого три раздела: В работе, В ожидании (или Ждут), Выполненные» and
  // «внутри эпика по умолчанию все разделы сделай свернутыми» (the owner,
  // task 525).
  testWidgets('the rows of an epic\'s groups show them, folded at first, '
      'what is shown kept by the window', (tester) async {
    await pumpRows(tester, foldedAtFirst: true, [
      _item(1, isEpic: true, title: 'Storage'),
      _item(2, epic: 1),
      _item(3, epic: 1, status: 'deferred'),
      _item(4, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
      _item(5, epic: 1, status: 'working'),
    ]);

    final working = _key('tracker-group-fold-working-1-epic');
    final pending = _key('tracker-group-fold-pending-1-epic');
    final closed = _key('tracker-closed-fold-1-epic');
    for (final (row, said) in [
      (working, words.trackerWorkingFold(1)),
      (pending, words.trackerPendingFold(2)),
      (closed, words.trackerClosedFold(1)),
    ]) {
      expect(
        find.descendant(of: row, matching: find.text(said)),
        findsOneWidget,
      );
    }
    final top = [
      for (final key in [working, pending, closed]) tester.getTopLeft(key).dy,
    ];
    expect(top, orderedEquals([...top]..sort()));
    for (final number in [2, 3, 4, 5]) {
      expect(find.text('Task $number'), findsNothing, reason: '$number folded');
    }

    await tester.tap(pending);
    await tester.pumpAndSettle();
    expect(find.text('Task 2'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Task 3')).dy,
      greaterThan(tester.getTopLeft(find.text('Task 2')).dy),
      reason: 'put off, after those that may be begun',
    );
    expect(find.text('Task 4'), findsNothing, reason: 'its own group alone');
    expect(find.text('Task 5'), findsNothing);
    await tester.tap(working);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Task 5')).dy,
      allOf(
        greaterThan(tester.getTopLeft(working).dy),
        lessThan(tester.getTopLeft(pending).dy),
      ),
    );
    expect(window.layout.trackerGroupsShown, {
      '$_project|pending': {1},
      '$_project|working': {1},
    });

    // Built anew from another block, what is shown stays.
    shownView.value = TrackerRowsView.archive;
    await tester.pumpAndSettle();
    shownView.value = TrackerRowsView.backlog;
    await tester.pumpAndSettle();
    expect(find.text('Task 2'), findsOneWidget);
    expect(find.text('Task 5'), findsOneWidget);

    await tester.tap(pending);
    await tester.pumpAndSettle();
    await tester.tap(working);
    await tester.pumpAndSettle();
    expect(find.text('Task 2'), findsNothing);
    expect(find.text('Task 5'), findsNothing);
    expect(window.layout.trackerGroupsShown, isEmpty);
  });

  // «если задача находится в отложенных, то нет смысла ставить ей плашку
  // "Отложена". тоже самое с бэклогом, и в работе» and «у эпиков тоже
  // убрать» (the owner, task 525): a pill says what the nearest heading, the
  // block's or the group's of the epic, does not.
  group('a pill does not repeat the heading over it', () {
    /// The words of the pills of the rows drawn, by the row's number.
    Map<int, String> pills(WidgetTester tester) => {
      for (final pill in tester.widgetList<TrackerPill>(
        find.byWidgetPredicate(
          (widget) =>
              widget is TrackerPill && '${widget.key}'.contains('pill-'),
        ),
      ))
        int.parse((pill.key! as ValueKey<String>).value.split('-').last):
            pill.words,
    };
    String said(String status) => words.trackerStatusPill(status);

    final items = [
      _item(1),
      _item(2, status: 'waiting', waits: const [1]),
      _item(3, status: 'deferred'),
      _item(4, status: 'working'),
      _item(5, status: 'review'),
      _item(6, status: 'returned'),
      _item(10, isEpic: true),
      _item(11, epic: 10),
      _item(12, epic: 10, status: 'waiting', waits: const [1]),
      _item(13, epic: 10, status: 'deferred'),
      _item(14, epic: 10, status: 'done', closed: '2026-11-19 11:00'),
      _item(15, epic: 10, status: 'dropped', closed: '2026-11-19 11:00'),
      _item(20, isEpic: true, session: 'claude abc'),
      _item(21, epic: 20, status: 'working'),
      _item(22, epic: 20, status: 'returned'),
      _item(23, epic: 20),
    ];

    testWidgets('the Backlog', (tester) async {
      window.setTrackerGroupFolded(
        _project,
        TrackerEpicGroup.closed,
        10,
        folded: false,
      );
      await pumpRows(tester, items);
      for (final number in [1, 11, 13, 14]) {
        expect(find.text('Task $number'), findsOneWidget);
      }
      expect(pills(tester), {
        2: words.trackerWaitsPill('#1'),
        12: words.trackerWaitsPill('#1'),
        13: said('deferred'),
        15: said('dropped'),
      });
    });

    testWidgets('In progress', (tester) async {
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, items);
      for (final number in [4, 21, 23]) {
        expect(find.text('Task $number'), findsOneWidget);
      }
      expect(pills(tester), {
        5: said('review'),
        6: said('returned'),
        22: said('returned'),
      });
    });

    testWidgets('the Deferred', (tester) async {
      rowsView = TrackerRowsView.deferred;
      await pumpRows(tester, items);
      expect(find.text('Task 3'), findsOneWidget);
      expect(pills(tester), isEmpty);
    });

    // Under a folded epic no row of a group stands over the task whose tab
    // is shown, and the block's heading does not say its state.
    testWidgets('a task alone under its folded epic keeps its pill', (
      tester,
    ) async {
      window.setTrackerFolded(_project, 10, folded: true);
      await pumpRows(tester, items);
      final tab = trackerTabPath(_project, TrackerNumber(11));
      window
        ..showTrackerHere({tab})
        ..showTrackerShown(tab);
      await tester.pumpAndSettle();
      expect(pills(tester)[11], said('open'));
    });
  });

  // «Свёртку каждой группы окно помнит отдельно для каждого эпика и блока»
  // (the requirements of task 245): an epic gone from the Backlog to In
  // progress finds its groups as In progress keeps them, not folded nor
  // unfolded by the Backlog; folded there, the Backlog's stay.
  testWidgets("each block keeps its own folds of an epic's groups", (
    tester,
  ) async {
    for (final group in TrackerEpicGroup.values) {
      window.setTrackerGroupFolded(_project, group, 1, folded: false);
    }
    rowsView = TrackerRowsView.working;
    await pumpRows(tester, foldedAtFirst: true, [
      _item(1, isEpic: true, title: 'Storage', session: 'claude b'),
      _item(2, epic: 1),
      _item(3, epic: 1, status: 'working'),
      _item(4, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
    ]);
    for (final number in [2, 3, 4]) {
      expect(find.text('Task $number'), findsNothing, reason: 'as at first');
    }

    for (final row in [
      'tracker-group-fold-pending-1-epic',
      'tracker-closed-fold-1-epic',
      'tracker-group-fold-working-1-epic',
    ]) {
      await tester.tap(_key(row));
      await tester.pumpAndSettle();
    }
    for (final number in [2, 3, 4]) {
      expect(find.text('Task $number'), findsOneWidget);
    }
    const working = '$_project@working';
    expect(window.layout.trackerGroupsShown, {
      _project: {1},
      '$_project|pending': {1},
      '$_project|working': {1},
      working: {1},
      '$working|pending': {1},
      '$working|working': {1},
    });
  });

  // «при открытии вкладки со свернутой задачей временно разворачивать,
  // чтобы выделить её … можно показывать не все задачи свернутого списка,
  // а только этот открытый» (the owner, task 245).
  for (final view in [TrackerRowsView.backlog, TrackerRowsView.working]) {
    testWidgets('a folded group or epic keeps the task whose tab is shown, '
        'framed, while it is, ${view.name}', (tester) async {
      rowsView = view;
      final working = view == TrackerRowsView.working;
      await pumpRows(tester, foldedAtFirst: true, [
        _item(
          1,
          isEpic: true,
          title: 'Storage',
          session: working ? 'claude abc' : null,
        ),
        _item(2, epic: 1),
        _item(3, epic: 1),
        _item(4, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
      ]);
      expect(find.text('Task 2'), findsNothing);

      final two = trackerTabPath(_project, TrackerNumber(2));
      // A console in the centre holds it, its tab not shown: it stays
      // folded (the design review, finding 1).
      window.showTrackerHere({two});
      await tester.pumpAndSettle();
      expect(find.text('Task 2'), findsNothing);

      window.showTrackerShown(two);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _key('tracker-here-2'),
          matching: find.text('Task 2'),
        ),
        findsOneWidget,
        reason: 'shown, in the frame',
      );
      expect(find.text('Task 3'), findsNothing, reason: 'the rest folded');
      final open = _key('tracker-group-fold-pending-1-epic');
      expect(
        tester.getTopLeft(find.text('Task 2')).dy,
        greaterThan(tester.getTopLeft(open).dy),
        reason: 'under its group',
      );

      // The closed one, its tab shown.
      final four = trackerTabPath(_project, TrackerNumber(4));
      window
        ..showTrackerHere({four})
        ..showTrackerShown(four);
      await tester.pumpAndSettle();
      expect(find.text('Task 2'), findsNothing, reason: 'its tab left');
      expect(find.text('Task 4'), findsOneWidget);

      // The epic folded: its heading and the task shown alone.
      window.setTrackerFolded(_project, 1, folded: true);
      await tester.pumpAndSettle();
      expect(find.text('Task 4'), findsOneWidget);
      expect(open, findsNothing, reason: 'no row of a group');

      window
        ..showTrackerHere(const {})
        ..showTrackerShown(null);
      await tester.pumpAndSettle();
      expect(find.text('Task 4'), findsNothing);
      expect(window.layout.trackerFolded[_project], {1});
      expect(
        window.layout.trackerGroupsShown,
        isEmpty,
        reason: 'the folds as they were',
      );
    });
  }

  // The review of task 525: a search of the Backlog left the epic's heading
  // and «Pending · 1», the task found folded away.
  testWidgets(
    'a search shows what it finds in a folded section, the fold kept',
    (tester) async {
      final (:book, opened: _, added: _, panel: _, cards: _) = await pumpRows(
        tester,
        foldedAtFirst: true,
        [
          _item(1, isEpic: true, title: 'Storage'),
          _item(2, epic: 1),
          _item(3, epic: 1),
        ],
      );
      final row = _key('tracker-group-fold-pending-1-epic');
      final mark = find.descendant(
        of: row,
        matching: find.byType(BlockFoldMark),
      );
      expect(find.text('Task 2'), findsNothing);
      expect(mark, findsOneWidget);

      book.setSearch(_project, 'Task 2', shelf: TrackerShelf.backlog);
      await tester.pumpAndSettle();
      expect(find.text('Task 2'), findsOneWidget);
      expect(find.text('Task 3'), findsNothing);
      expect(mark, findsNothing, reason: 'the row folds nothing now');
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Task 2'), findsOneWidget);
      expect(window.layout.trackerGroupsShown, isEmpty);

      book.setSearch(_project, '', shelf: TrackerShelf.backlog);
      await tester.pumpAndSettle();
      expect(find.text('Task 2'), findsNothing, reason: 'folded as before');
      expect(mark, findsOneWidget);
    },
  );

  // «Панель» of `docs/records/2026-11-30-tracker-archive-design.md`: the
  // count of an epic is of its tasks live and archived.
  testWidgets('epic count includes archived done', (tester) async {
    await pumpRows(
      tester,
      [
        _item(1, isEpic: true, title: 'Storage'),
        _item(2, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
        _item(3, epic: 1),
      ],
      archive: {
        'version': 'v1',
        'writable': true,
        'epics': {
          '1': {'done': 2, 'dropped': 1},
        },
      },
    );

    expect(
      tester.widget<Text>(_key('tracker-epic-count-1-epic')).data,
      words.trackerEpicCount(3, 4),
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(_key('tracker-epic-bar-1-epic'))
          .value,
      3 / 4,
    );
    await mouseOver(tester, _key('tracker-epic-head-1-epic'));
    expect(
      find.descendant(
        of: _card(),
        matching: find.text(words.trackerCardEpicDone(3, 4)),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(_key('tracker-card-epic-bar'))
          .value,
      3 / 4,
    );
  });

  // Task 245: an epic wears its peak where a task wears the sign of its
  // kind — on its row in the epic's tint, on its card, and on an archived
  // epic's row.
  testWidgets("an epic's row, its card and an archived epic wear the peak", (
    tester,
  ) async {
    await pumpRows(tester, [
      _item(1, isEpic: true, title: 'Storage'),
      _item(2, epic: 1, type: 'bug'),
    ]);
    final sign = find.descendant(
      of: _key('tracker-epic-head-1-epic'),
      matching: _key('tracker-epic-sign'),
    );
    expect(tester.widget<AgentMark>(sign).sign, AgentSign.peak);
    // In the column of the kinds' signs: before the number, as the bug's.
    final kind = find.descendant(
      of: _key('tracker-row-1-epic/2-task'),
      matching: find.byType(AgentMark),
    );
    expect(
      tester.getRect(sign).right,
      lessThanOrEqualTo(tester.getRect(_key('tracker-number-1')).left),
    );
    expect(tester.getRect(kind.first).width, tester.getRect(sign).width);
    await mouseOver(tester, _key('tracker-epic-head-1-epic'));
    final card = find.descendant(
      of: _card(),
      matching: _key('tracker-card-epic-sign'),
    );
    expect(tester.widget<AgentMark>(card).sign, AgentSign.peak);

    rowsView = TrackerRowsView.archive;
    await pumpRows(
      tester,
      [_item(5)],
      archive: _archive,
      archived: [
        _archived(6, epic: 3),
        _archived(3, kind: 'epic', type: null),
      ],
    );
    expect(
      tester
          .widget<AgentMark>(
            find.descendant(
              of: _key('tracker-archived-epic-head-3'),
              matching: _key('tracker-epic-sign'),
            ),
          )
          .sign,
      AgentSign.peak,
    );
    // In its section's colour, not the quiet words' (the review of task
    // 245, finding 6).
    final numbered = tester.widget<TrackerNumbered>(
      find.descendant(
        of: _key('tracker-archived-epic-head-3'),
        matching: find.byType(TrackerNumbered),
      ),
    );
    expect(numbered.epic, isNotNull);
    expect(numbered.epic, numbered.tint);
  });

  // Task 324: a closed periodic task wears its alarm clock in the column of
  // the kinds' signs, which it opens as an epic's peak does: in an archive
  // of no kinds, the numbers still stand in one column.
  testWidgets('a closed periodic task wears its alarm clock, the numbers in '
      'one column with no kind about', (tester) async {
    rowsView = TrackerRowsView.archive;
    await pumpRows(
      tester,
      [_item(9, type: null)],
      archive: _archive,
      archived: [
        _archived(6, type: null),
        _archived(5, kind: 'routine', type: null),
        _archived(4, kind: 'routine', type: null, once: true),
      ],
    );
    final mark = find.descendant(
      of: _key('tracker-archived-row-5'),
      matching: _key('tracker-periodic-mark'),
    );
    // A repeating one's arrows, one of one run's alarm clock (task 393).
    expect(tester.widget<AgentMark>(mark).sign, AgentSign.repeat);
    expect(
      tester
          .widget<AgentMark>(
            find.descendant(
              of: _key('tracker-archived-row-4'),
              matching: _key('tracker-periodic-mark'),
            ),
          )
          .sign,
      AgentSign.alarm,
    );
    expect(
      find.descendant(
        of: _key('tracker-archived-row-6'),
        matching: _key('tracker-periodic-mark'),
      ),
      findsNothing,
    );
    expect(
      tester.getTopLeft(_key('tracker-number-5')).dx,
      tester.getTopLeft(_key('tracker-number-6')).dx,
      reason:
          'the periodic task\'s number is not pushed past its '
          'neighbour\'s',
    );
    expect(
      tester.getRect(mark).right,
      lessThanOrEqualTo(tester.getRect(_key('tracker-number-5')).left),
    );
  });

  // Task 273: the part done of an epic's bar, in its row and its card, is in
  // the loud words of the plate it stands on, as the Conversation's band
  // draws it: the palette's green of work sank into a green plate.
  for (final b in Brightness.values) {
    testWidgets('an epic\'s bar is done in its plate\'s words, ${b.name}', (
      tester,
    ) async {
      await pumpRows(
        tester,
        [
          _item(1, isEpic: true, title: 'Storage'),
          _item(2, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
          _item(3, epic: 1),
        ],
        brightness: b,
        colours: const {
          CompactBlockKind.trackerBacklog: DrawerColour.hue(SectionHue.green),
        },
      );
      final head = _key('tracker-epic-head-1-epic');
      final theme = Theme.of(tester.element(head));
      final green = const SectionPaint(
        hue: SectionHue.green,
        step: 0,
        byOwner: true,
      ).nested.colour(b);
      final words = loudIn(theme, theme.textTheme.bodySmall, green)!.color;
      final row = tester.widget<LinearProgressIndicator>(
        _key('tracker-epic-bar-1-epic'),
      );
      expect(row.color, words);
      expect(row.backgroundColor, tintedOutline(green));
      await mouseOver(tester, head);
      await tester.pumpAndSettle();
      final card = tester.widget<LinearProgressIndicator>(
        _key('tracker-card-epic-bar'),
      );
      expect(card.color, words);
      expect(card.backgroundColor, tintedOutline(green));
    });
  }

  testWidgets('an epic with only dropped shows no count', (tester) async {
    await pumpRows(
      tester,
      [
        _item(1, isEpic: true, title: 'Storage'),
        _item(2, epic: 1, status: 'dropped', closed: '2026-11-19 11:00'),
        _item(3, isEpic: true, title: 'Empty'),
      ],
      archive: {
        'version': 'v1',
        'writable': true,
        'epics': {
          '1': {'done': 0, 'dropped': 2},
        },
      },
    );

    for (final folder in ['1-epic', '3-epic']) {
      expect(_key('tracker-epic-count-$folder'), findsNothing, reason: folder);
      expect(_key('tracker-epic-bar-$folder'), findsNothing, reason: folder);
    }
    await mouseOver(tester, _key('tracker-epic-head-1-epic'));
    expect(
      find.descendant(of: _card(), matching: find.text('Storage')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _card(),
        matching: find.text(words.trackerCardEpicDone(0, 0)),
      ),
      findsNothing,
    );
    expect(_key('tracker-card-epic-bar'), findsNothing);
  });

  // «Панель» of `docs/records/2026-11-30-tracker-archive-design.md`: a
  // closed task still live, its archiving stuck on its snapshot, is a row as
  // any other, only its pill dimmed. In no epic it stands in the Archive
  // (task 82); in an epic it stands under it, after its fold of the closed
  // ones (task 168).
  testWidgets('a closed task stands with its epic, with no pill, or in the '
      'archive, its pill dimmed', (tester) async {
    await pumpRows(tester, [
      _item(1, isEpic: true),
      _item(2, epic: 1),
      _item(3, epic: 1, status: 'done', closed: '2026-11-19 09:00'),
      _item(4, epic: 1),
      _item(5, status: 'dropped', closed: '2026-11-19 12:00'),
      _item(6),
    ]);
    expect(find.text('Task 3'), findsNothing, reason: 'folded');
    expect(find.text('Task 5'), findsNothing, reason: 'the Archive\'s');
    final open = tester.widget<Text>(find.text('Task 4')).style!;

    await tester.tap(_key('tracker-closed-fold-1-epic'));
    await tester.pumpAndSettle();
    double y(String title) => tester.getTopLeft(find.text(title)).dy;
    expect(
      find.descendant(
        of: _key('tracker-epic-1-epic'),
        matching: find.text('Task 3'),
      ),
      findsOneWidget,
    );
    expect(y('Task 4'), lessThan(y('Task 3')), reason: 'after those open');
    final shown = tester.widget<Text>(find.text('Task 3')).style!;
    expect(shown.color, open.color, reason: 'the title is not dimmed');
    expect(shown.decoration, open.decoration);
    expect(_key('tracker-pill-3'), findsNothing, reason: 'under «Done»');

    shownView.value = TrackerRowsView.archive;
    await tester.pumpAndSettle();
    expect(find.text('Task 4'), findsNothing, reason: 'the Archive');
    expect(
      find.text('Task 3'),
      findsOneWidget,
      reason: 'alone, its epic open (task 136)',
    );
    expect(tester.widget<TrackerPill>(_key('tracker-pill-3')).dim, isTrue);
    expect(find.text('Task 5'), findsOneWidget);
    expect(tester.widget<TrackerPill>(_key('tracker-pill-5')).dim, isTrue);
  });

  // A tint of the state's colour sank into the section it stood on, while
  // the task's tab drew the same pill solid (the owner's task 499).
  for (final brightness in Brightness.values) {
    testWidgets('every pill of a row is solid, as in the tab of its task, '
        'in the ${brightness.name} theme', (tester) async {
      final seen = <String>{};
      void solid() {
        final pills = find.byWidgetPredicate(
          (w) => w is TrackerPill && '${w.key}'.contains('pill-'),
        );
        for (final element in pills.evaluate()) {
          final pill = element.widget as TrackerPill;
          final box = tester.widget<Container>(
            find.descendant(
              of: find.byWidget(pill),
              matching: find.byType(Container),
            ),
          );
          final fill = (box.decoration! as BoxDecoration).color;
          expect(fill, pill.colour, reason: pill.words);
          expect(fill!.a, 1.0, reason: pill.words);
          final said = tester.widget<Text>(
            find.descendant(
              of: find.byWidget(pill),
              matching: find.byType(Text),
            ),
          );
          expect(
            said.style!.color,
            trackerPillInk(Theme.of(element), fill),
            reason: pill.words,
          );
          seen.add((pill.key! as ValueKey<String>).value);
        }
      }

      rowsView = TrackerRowsView.working;
      await pumpRows(
        tester,
        [
          _item(1, isEpic: true, session: 'claude lead'),
          _item(2, epic: 1, status: 'working', session: 'claude abc'),
          _item(3, status: 'review', session: 'claude abc'),
          _item(4),
          _item(5, status: 'returned'),
          _item(6, status: 'waiting', waits: const [4]),
          {..._item(7), 'woke': '2026-12-01 10:00'},
          _item(8, isEpic: true),
          _item(9, epic: 8, status: 'deferred'),
          _item(20, isRelease: true, next: true),
        ],
        sessions: fakeSessions(live: const {'claude abc', 'claude lead'}),
        workflow: _releases(),
        archive: _archive,
        archived: [
          _archived(10),
          _archived(11, epic: 12),
          _archived(12, kind: 'epic', type: null),
        ],
        brightness: brightness,
      );
      for (final view in TrackerRowsView.values) {
        shownView.value = view;
        await tester.pumpAndSettle();
        solid();
      }
      expect(
        seen,
        containsAll([
          for (final n in [3, 5, 6, 7, 9, 10]) 'tracker-pill-$n',
          'tracker-epic-pill-12',
          'tracker-release-pill-20',
        ]),
      );
    });
  }

  // «ЖДЁТ #10» links #10 in the list, as in the card and the tab (the
  // codex review of task 135, finding 5).
  testWidgets("a waiting row's pill opens the task it waits on, and its "
      'card each of them', (tester) async {
    final shown = await pumpRows(tester, [
      _item(5, status: 'waiting', waits: [6, 7]),
      _item(6),
      _item(7),
    ]);

    await tester.tap(_key('tracker-pill-open-5'));
    await tester.pumpAndSettle();
    expect(shown.opened, [6]);

    await tester.tap(find.text('Task 5'));
    await tester.pumpAndSettle();
    expect(shown.opened, [6, 5], reason: 'the rest of the row opens it');

    await mouseOver(tester, find.text('Task 5'));
    await tester.tap(_key('tracker-card-waits-7'));
    await tester.pumpAndSettle();
    expect(shown.opened, [6, 5, 7]);
    expect(shown.panel.closed, 1, reason: 'the card goes first');
  });

  // «убирай перенос, эпик — в карточке» (the owner, 2026-12-04): a row
  // is pressed, never carried.
  testWidgets('a dragged row moves nothing', (tester) async {
    final shown = await pumpRows(tester, [
      _item(1, isEpic: true),
      _item(2, epic: 1),
      _item(3, epic: 1),
      _item(4),
    ]);

    await tester.tap(find.text('Task 3'));
    await tester.tap(find.text('Epic 1'));
    await tester.pumpAndSettle();
    expect(shown.opened, [3, 1]);
    expect(
      find.byWidgetPredicate((widget) => widget is Draggable),
      findsNothing,
      reason: 'nothing to take a row by',
    );

    List<double> tops() => [
      // The row's title, not the card's beside it.
      for (final title in ['Task 4', 'Epic 1', 'Task 2', 'Task 3'])
        tester.getTopLeft(find.text(title).first).dy,
    ];
    final before = tops();
    for (final (from, by) in [('Task 2', 40.0), ('Epic 1', -40.0)]) {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final at = tester.getCenter(find.text(from));
      await mouse.addPointer(location: at);
      await tester.pumpAndSettle();
      await mouse.down(at);
      await tester.pump();
      for (var step = 0; step < 5; step++) {
        await mouse.moveBy(Offset(0, by / 5));
        await tester.pump();
      }
      expect(tops(), before, reason: '$from lifts nothing');
      await mouse.up();
      await tester.pumpAndSettle();
      await mouse.removePointer();
      await tester.pumpAndSettle();
    }
    expect(changes(), isEmpty, reason: 'no place is sent');
    expect(tops(), before);
    expect(shown.opened, [3, 1], reason: 'a drag opens nothing');
  });

  /// «задача становится выделенной в своём блоке» (the owner, task 125):
  /// the items the centre is at wear the frame «here», as a session's row
  /// at the Agents.
  testWidgets('the items the centre is at wear the frame «here»', (
    tester,
  ) async {
    await pumpRows(tester, [
      _item(1, isEpic: true),
      _item(2, epic: 1),
      _item(5),
    ]);
    Finder here(int number) => find.byKey(ValueKey('tracker-here-$number'));
    expect(find.byType(HereRowGround), findsNothing);

    window.showTrackerHere({trackerTabPath(_project, TrackerNumber(5))});
    await tester.pump();
    expect(find.byType(HereRowGround), findsOneWidget);
    expect(
      find.descendant(of: here(5), matching: find.text('Task 5')),
      findsOneWidget,
    );
    final frame = hereFrame(Theme.of(tester.element(here(5))));
    // The frame's blue under the row, fainter than the Agents block's 0.16:
    // «сделай 0.08» (the owner, task 301). The number
    // itself, so that the code's constant going back would fail it.
    Color tintUnder(int number) =>
        (tester
                    .widget<DecoratedBox>(
                      find.descendant(
                        of: here(number),
                        matching: find.byKey(const Key('here-tint')),
                      ),
                    )
                    .decoration
                as BoxDecoration)
            .color!;
    expect(tintUnder(5).a, closeTo(0.08, 0.002));
    expect(tintUnder(5).withValues(alpha: 1), frame);

    // An epic's page, its task shown on it.
    window.showTrackerHere({
      trackerTabPath(_project, TrackerNumber(1)),
      trackerTabPath(_project, TrackerNumber(2)),
    });
    await tester.pump();
    expect(here(5), findsNothing);
    expect(here(1), findsOneWidget);
    // The epic's whole section (task 268): its line round the section, no
    // frame of a row round its heading; its task, shown, in its own.
    expect(
      (tester
                  .widget<DecoratedBox>(
                    find.descendant(
                      of: here(1),
                      matching: _key('tracker-epic-1-epic'),
                    ),
                  )
                  .decoration
              as BoxDecoration)
          .border,
      Border.all(color: hereFrame(Theme.of(tester.element(here(1))))),
    );
    expect(
      find.ancestor(
        of: _key('tracker-epic-head-1-epic'),
        matching: find.byType(HereRowGround),
      ),
      findsNothing,
    );
    expect(
      find.descendant(of: here(2), matching: find.text('Task 2')),
      findsOneWidget,
    );
    expect(tintUnder(2).a, closeTo(0.08, 0.002));
    // The section's ground: the same faint blue over the epic's own ground
    // (task 301).
    Color sectionGround() =>
        (tester.widget<DecoratedBox>(_key('tracker-epic-1-epic')).decoration
                as BoxDecoration)
            .color!;
    final framedGround = sectionGround();

    window.showTrackerHere(const {});
    await tester.pump();
    expect(find.byType(HereRowGround), findsNothing);
    expect(
      framedGround,
      isSameColorAs(
        Color.alphaBlend(frame.withValues(alpha: 0.08), sectionGround()),
      ),
    );
  });

  // By number an epic's heading is a row of no section (task 136): it wears
  // the frame «here» itself while its tab is before the owner, as its
  // section did by the time closed (the review of task 136, finding 1).
  for (final archivedEpic in [false, true]) {
    for (final lazy in [false, true]) {
      testWidgets('by number an epic alone wears the frame «here», '
          '${archivedEpic ? 'archived' : 'live'}${lazy ? ', lazy' : ''}', (
        tester,
      ) async {
        rowsView = TrackerRowsView.archive;
        await pumpRows(
          tester,
          [
            if (!archivedEpic)
              _item(
                3,
                isEpic: true,
                title: 'Epic live',
                closed: '2026-12-02T10:00:00+05:00',
              ),
          ],
          archive: _archive,
          archived: [
            if (archivedEpic) _archived(3, kind: 'epic', type: null),
            _archived(6, epic: 3),
          ],
          side: lazy ? 400 : null,
        );
        final head = _key(
          archivedEpic
              ? 'tracker-archived-epic-head-3'
              : 'tracker-epic-head-3-epic',
        );
        final frame = _key('tracker-here-3');
        window.showTrackerHere({trackerTabPath(_project, TrackerNumber(3))});
        await tester.pumpAndSettle();
        expect(frame, findsOneWidget, reason: 'its section, by the time');
        expect(find.byType(HereRowGround), findsNothing, reason: 'no row');

        window.setTrackerArchiveByNumber(_project, true);
        await tester.pumpAndSettle();
        expect(head, findsOneWidget);
        expect(
          find.descendant(
            of: frame,
            matching: find.text(archivedEpic ? 'Old 3' : 'Epic live'),
          ),
          findsOneWidget,
          reason: 'round its heading',
        );
        expect(
          find.descendant(of: frame, matching: _key('tracker-archived-row-6')),
          findsNothing,
          reason: 'its task stands apart',
        );
      });
    }
  }

  group('archived rows (tasks 82 and 125)', () {
    setUp(() => rowsView = TrackerRowsView.archive);

    // Task 268: an archived task wears the frame «here» while its page is
    // open before the owner, and an archived epic's whole section does.
    testWidgets('an archived epic and its task wear the frame «here»', (
      tester,
    ) async {
      await pumpRows(
        tester,
        const [],
        archive: _archive,
        archived: [
          _archived(3, kind: 'epic', type: null),
          _archived(6, epic: 3),
        ],
      );
      Finder here(int number) => _key('tracker-here-$number');
      expect(find.byType(HereRowGround), findsNothing);

      window.showTrackerHere({trackerTabPath(_project, TrackerNumber(6))});
      await tester.pump();
      expect(find.byType(HereRowGround), findsOneWidget);
      expect(
        find.descendant(of: here(6), matching: find.text('Old 6')),
        findsOneWidget,
      );

      window.showTrackerHere({trackerTabPath(_project, TrackerNumber(3))});
      await tester.pump();
      expect(find.byType(HereRowGround), findsNothing, reason: 'no row');
      final section =
          tester
                  .widget<DecoratedBox>(
                    find.descendant(
                      of: here(3),
                      matching: _key('tracker-archived-epic-3'),
                    ),
                  )
                  .decoration
              as BoxDecoration;
      final theme = Theme.of(tester.element(here(3)));
      expect(section.border, Border.all(color: hereFrame(theme)));
      for (final number in [3, 6]) {
        expect(
          find.descendant(of: here(3), matching: find.text('Old $number')),
          findsOneWidget,
          reason: 'the whole section, its task with it',
        );
      }
    });

    testWidgets('an archived row has no card and opens its tab', (
      tester,
    ) async {
      final shown = await pumpRows(
        tester,
        [_item(1, isEpic: true), _item(2, epic: 1), _item(5)],
        archive: _archive,
        archived: [_archived(3, epic: 1), _archived(4)],
      );
      // The archived task of an epic not closed stands under it in its
      // block (task 168), and in the Archive alone (task 136).
      expect(find.text('Old 3'), findsOneWidget, reason: 'alone');
      expect(find.text('Epic 1'), findsNothing);
      expect(find.text('Task 2'), findsNothing, reason: 'the Backlog\'s');
      expect(find.text('Task 5'), findsNothing);
      expect(find.text('Old 4'), findsOneWidget);

      Color? ground() =>
          (tester
                      .widget<DecoratedBox>(
                        find
                            .descendant(
                              of: _key('tracker-archived-row-4'),
                              matching: find.byType(DecoratedBox),
                            )
                            .first,
                      )
                      .decoration
                  as BoxDecoration)
              .color;
      expect(ground(), isNull);
      await mouseOver(tester, find.text('Old 4'));
      // The pointer comes in over the first row, Old 4, from above.
      expect(shown.panel.hovers.lastOrNull, isNull, reason: 'no card');
      expect(_card(), findsNothing);
      expect(ground(), isNotNull, reason: 'lit under the pointer');
      await tester.tap(find.text('Old 4'));
      await tester.pumpAndSettle();
      expect(shown.opened, [4]);
      expect(changes(), isEmpty);

      shownView.value = TrackerRowsView.backlog;
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-closed-fold-1-epic'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _key('tracker-epic-1-epic'),
          matching: find.text('Old 3'),
        ),
        findsOneWidget,
        reason: 'in the section of its epic',
      );
      await tester.tap(find.text('Old 3'));
      await tester.pumpAndSettle();
      expect(shown.opened, [4, 3]);
      expect(find.text('Old 4'), findsNothing, reason: 'the Archive\'s');
    });

    // Only archived rows in the block, all hidden: the filter says so, not
    // «no tasks» (task 168's review).
    testWidgets('archived rows the filter hides all are said hidden', (
      tester,
    ) async {
      window.setTrackerTypeHidden(
        TrackerShelf.archive.keyOf(_project),
        TrackerTypeKey.bug,
        hidden: true,
      );
      await pumpRows(
        tester,
        [_item(5, title: 'Plain')],
        archive: _archive,
        archived: [_archived(4, type: 'bug')],
      );
      expect(find.text('Old 4'), findsNothing);
      expect(find.text(words.trackerAllHidden), findsOneWidget);
    });

    testWidgets('an archived row wears its kind and tags', (tester) async {
      final shown = await pumpRows(
        tester,
        [_item(5, title: 'Plain')],
        archive: _archive,
        archived: [
          _archived(4, type: 'bug', tags: ['ui', 'db']),
        ],
      );
      expect(
        tester
            .widgetList<AgentMark>(
              find.descendant(
                of: _key('tracker-type-4'),
                matching: find.byType(AgentMark),
              ),
            )
            .map((mark) => mark.sign),
        [AgentSign.bug],
      );
      expect(
        find.descendant(
          of: _key('tracker-archived-row-4'),
          matching: find.text('#db'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<TrackerPill>(_key('tracker-pill-4')).dim, isTrue);

      await tester.tap(_key('tracker-tag-4-ui'));
      await tester.pumpAndSettle();
      expect(shown.book.tags(_project, shelf: TrackerShelf.archive), {'ui'});
      expect(shown.book.tags(_project), isEmpty, reason: 'its block\'s own');
      expect(shown.opened, isEmpty, reason: 'the tag is not the row');
      expect(find.text('Plain'), findsNothing, reason: 'the tag narrows');
      expect(find.text('Old 4'), findsOneWidget);
    });

    testWidgets("an archived epic's head opens its tab", (tester) async {
      final shown = await pumpRows(
        tester,
        [_item(1, isEpic: true, title: 'Storage'), _item(2, epic: 1)],
        archive: _archive,
        archived: [
          _archived(7, epic: 1),
          _archived(6, epic: 3),
          _archived(3, kind: 'epic', type: null),
        ],
      );
      expect(
        find.text('Storage'),
        findsNothing,
        reason:
            'a live epic not closed stands in its block with its archived '
            'task (task 168)',
      );
      expect(
        find.text('Old 7'),
        findsOneWidget,
        reason: 'its archived task alone (task 136)',
      );
      expect(
        find.descendant(
          of: _key('tracker-archived-epic-3'),
          matching: find.text('Old 6'),
        ),
        findsOneWidget,
        reason: 'its archived tasks in its section',
      );
      expect(
        tester.widget<TrackerPill>(_key('tracker-epic-pill-3')).dim,
        isTrue,
      );
      expect(
        tester.widget<Text>(find.text('Old 3')).style!.color,
        isNot(
          Theme.of(tester.element(find.text('Old 3')))
              .textTheme
              .bodySmall!
              .color,
        ),
        reason: 'its heading quiet, a live epic\'s not',
      );

      await mouseOver(tester, find.text('Old 3'));
      expect(
        shown.panel.hovers.whereType<String>(),
        isEmpty,
        reason: 'no card',
      );
      await tester.tap(find.text('Old 3'));
      await tester.pumpAndSettle();
      expect(shown.opened, [3]);

      shownView.value = TrackerRowsView.backlog;
      await tester.pumpAndSettle();
      expect(find.text('Old 3'), findsNothing, reason: 'in the Archive only');
      expect(find.text('Old 6'), findsNothing);
    });
  });

  // The Deferred holds the deferred tasks in no epic (task 125), and its
  // heading says DEFERRED for them (task 525); a deferred task of an epic
  // stands with its epic, wearing DEFERRED there (task 168).
  testWidgets('a deferred row wears DEFERRED in its epic\'s section, not in '
      'the Deferred', (tester) async {
    rowsView = TrackerRowsView.deferred;
    await pumpRows(tester, [
      _item(3, title: 'Put off', status: 'deferred'),
      _item(5, title: 'Open one'),
      _item(1, isEpic: true, title: 'Storage'),
      _item(2, epic: 1, title: 'Epic put off', status: 'deferred'),
      _item(7, epic: 1, title: 'Epic open'),
    ]);
    expect(find.text('Open one'), findsNothing, reason: 'the Backlog\'s');
    expect(find.text('Epic open'), findsNothing);
    expect(find.text('Storage'), findsNothing);
    expect(find.text('Epic put off'), findsNothing, reason: 'with its epic');
    expect(find.text('Put off'), findsOneWidget);
    expect(_key('tracker-pill-3'), findsNothing);

    shownView.value = TrackerRowsView.backlog;
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: _key('tracker-epic-1-epic'),
        matching: _key('tracker-pill-2'),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<TrackerPill>(_key('tracker-pill-2')).words,
      words.trackerStatusPill('deferred'),
    );
    expect(find.text('Put off'), findsNothing, reason: 'the Deferred\'s');
  });

  testWidgets("an epic's count and strip ignore the filter", (tester) async {
    window.setTrackerTypeHidden(_project, TrackerTypeKey.bug, hidden: true);
    await pumpRows(tester, [
      _item(1, isEpic: true),
      _item(
        2,
        epic: 1,
        type: 'bug',
        status: 'done',
        closed: '2026-11-19 11:00',
      ),
      _item(3, epic: 1, type: 'bug'),
      _item(4, epic: 1, type: 'feature'),
    ]);
    expect(find.text('Task 3'), findsNothing);
    expect(find.text('Task 4'), findsOneWidget);
    expect(
      tester.widget<Text>(_key('tracker-epic-count-1-epic')).data,
      words.trackerEpicCount(1, 3),
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(_key('tracker-epic-bar-1-epic'))
          .value,
      1 / 3,
    );
  });

  // A closed epic stands in the Archive, the greater number first (task
  // 125); a live one there with a closed task of its own.
  testWidgets('a closed epic stands in its place among the epics', (
    tester,
  ) async {
    // An open epic stands in the Backlog, its closed task under it (task
    // 168): the Archive over it here.
    await pumpRows(
      above: [TrackerRowsView.archive],
      tester,
      [
        _item(1, isEpic: true, title: 'Closed one', closed: '2026-11-19 09:00'),
        _item(2, epic: 1, status: 'done', closed: '2026-11-19 08:00'),
        _item(3, isEpic: true, title: 'Open one'),
        _item(4, epic: 3, status: 'done', closed: '2026-11-19 08:30'),
        _item(5, isEpic: true, title: 'Later one', closed: '2026-11-19 10:00'),
      ],
    );

    expect(find.text('Open one'), findsOneWidget);
    expect(find.text('Closed one'), findsOneWidget);
    expect(_key('tracker-closed-epics'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Later one')).dy,
      lessThan(tester.getTopLeft(find.text('Closed one')).dy),
      reason: 'the greater number first',
    );
    expect(
      tester.getTopLeft(find.text('Closed one')).dy,
      lessThan(tester.getTopLeft(find.text('Open one')).dy),
      reason: 'the open one in the Backlog under the Archive',
    );
    expect(
      tester.widget<Text>(find.text('Closed one')).style!.color,
      tester.widget<Text>(find.text('Open one')).style!.color,
      reason: 'an ordinary row',
    );
    expect(tester.widget<TrackerPill>(_key('tracker-epic-pill-1')).dim, isTrue);
    expect(_key('tracker-epic-pill-3'), findsNothing);

    await mouseOver(tester, _key('tracker-epic-head-3-epic'));
    await tester.tap(button(words.trackerCloseEpic));
    await tester.pumpAndSettle();
    expect(changes().last, {
      'kind': 'set_status',
      'number': 3,
      'status': 'done',
      'delivered': false,
    });

    await mouseOver(tester, _key('tracker-epic-head-1-epic'));
    await tester.tap(button(words.trackerOpenEpic));
    await tester.pumpAndSettle();
    expect(changes().last, {
      'kind': 'set_status',
      'number': 1,
      'status': 'open',
      'delivered': false,
    });
  });

  testWidgets('a duplicate number is marked', (tester) async {
    final shown = await pumpRows(tester, [
      _item(7, folder: '7-one', title: 'One', duplicate: true),
      _item(7, folder: '7-two', title: 'Two', duplicate: true),
      _item(8, headerBroken: true, title: '8-broken'),
    ]);

    expect(find.text(words.trackerTwoFolders), findsNWidgets(2));
    expect(find.text(words.trackerHeaderBroken), findsOneWidget);

    await tester.tap(find.text('8-broken'));
    await tester.pumpAndSettle();
    expect(shown.opened, [8], reason: 'a task with a broken header opens');
  });

  testWidgets('a refused change says why over the rows', (tester) async {
    await pumpRows(tester, [_item(1)]);
    helper.refuse(
      'tracker_change',
      code: 'tracker_busy',
      message: 'The tracker is busy; try again.',
    );

    await mouseOver(tester, find.text('Task 1'));
    await tester.tap(_key('tracker-card-status-done'));
    await tester.pumpAndSettle();

    expect(find.text(words.trackerRefused('tracker_busy')), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(words.trackerRefused('tracker_busy'))).dy,
      lessThan(tester.getTopLeft(find.text('Task 1')).dy),
    );

    helper.stopRefusing('tracker_change');
    await mouseOver(tester, find.text('Task 1'));
    await tester.tap(_key('tracker-card-status-done'));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerRefused('tracker_busy')), findsNothing);
  });

  // «убирай перенос, эпик — в карточке» (the owner, 2026-12-04): the
  // card's «Epic ▾» sends the `place` the carrying sent, and the helper's
  // refusal is said as any other (task 82).
  testWidgets('a refused move is said over the rows', (tester) async {
    await pumpRows(tester, [_item(1, isEpic: true), _item(2)]);
    helper.refuse(
      'tracker_change',
      code: 'tracker_busy',
      message: 'The tracker is busy; try again.',
    );

    await mouseOver(tester, find.text('Task 2'));
    await tester.tap(_key('tracker-card-epic'));
    await tester.pumpAndSettle();
    expect(
      _card(),
      findsOneWidget,
      reason: 'the card stays while its menu is open',
    );
    await tester.tap(_key('tracker-card-epic-to-1'));
    await tester.pumpAndSettle();

    expect(changes().last, {'kind': 'place', 'number': 2, 'epic': 1});
    expect(find.text(words.trackerRefused('tracker_busy')), findsOneWidget);
  });

  // «Ленивые ряды» of `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`:
  // in the panel's side the tracker's rows are built as they show.
  group('lazy rows (task 82)', () {
    /// The rows standing in the tree now whose key starts [prefix].
    Set<String> standing(String prefix) => {
      for (final element
          in find
              .byWidgetPredicate(
                (widget) =>
                    widget.key is ValueKey<String> &&
                    (widget.key! as ValueKey<String>).value.startsWith(prefix),
              )
              .evaluate())
        (element.widget.key! as ValueKey<String>).value,
    };

    ScrollPosition rowsScroll(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(
            of: _key('tracker-rows-window'),
            matching: find.byType(Scrollable),
          ),
        )
        .position;

    // Review Focus 1 of `docs/records/2026-12-04-tracker-blocks-and-filters-plan.md`.
    testWidgets('a thousand archived tasks build only the rows in view, '
        'also after scrolling to the end', (tester) async {
      rowsView = TrackerRowsView.archive;
      final shown = await pumpRows(
        tester,
        [_item(1)],
        archive: _archive,
        archived: [
          for (var number = 2; number <= 1001; number++) _archived(number),
        ],
        side: 400,
      );
      shown.book.setSearch(_project, 'Old', shelf: TrackerShelf.archive);
      await tester.pumpAndSettle();

      final first = standing('tracker-archived-row-');
      expect(first, isNotEmpty);
      expect(first.length, lessThan(60), reason: 'not the thousand');
      expect(find.text('Task 1'), findsNothing, reason: 'the words searched');

      final scroll = rowsScroll(tester);
      for (var i = 0; i < 5; i++) {
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final last = standing('tracker-archived-row-');
      expect(last.length, lessThan(60), reason: 'at the end too');
      expect(last.intersection(first), isEmpty, reason: 'the first ones went');
    });

    testWidgets('a card of a row scrolled away closes', (tester) async {
      final shown = await pumpRows(tester, [
        for (var number = 1; number <= 200; number++) _item(number),
      ], side: 400);
      await mouseOver(tester, find.text('Task 1'));
      expect(_card(), findsOneWidget);
      // A menu of the card keeps it while the pointer walks onto it.
      await tester.tap(_key('tracker-card-epic'));
      await tester.pumpAndSettle();
      await pointer!.moveTo(tester.getCenter(_card()));
      await tester.pumpAndSettle();
      expect(_card(), findsOneWidget);

      final scroll = rowsScroll(tester);
      scroll.jumpTo(scroll.maxScrollExtent / 2);
      await tester.pumpAndSettle();

      expect(find.text('Task 1'), findsNothing, reason: 'scrolled away');
      expect(shown.panel.closed, 1);
      expect(_card(), findsNothing);
    });

    // An epic's card from the row of a group of its tasks stays while that
    // row stands built, its epic's heading scrolled away (the comparison of
    // reviewers, N7).
    testWidgets('an epic\'s card from its group\'s row stays with the '
        'heading scrolled away', (tester) async {
      final shown = await pumpRows(tester, [
        _item(1, isEpic: true, title: 'Storage'),
        for (var number = 2; number <= 200; number++)
          _item(number, epic: 1, status: 'working'),
        _item(201, epic: 1, status: 'deferred'),
      ], side: 400);
      final scroll = rowsScroll(tester);
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        standing('tracker-epic-head-'),
        isEmpty,
        reason: 'the heading scrolled away',
      );
      final fold = _key('tracker-group-fold-pending-1-epic');
      await mouseOver(tester, fold);
      expect(_card(), findsOneWidget);
      expect(shown.panel.id, contains('1-epic'));

      // A row more built or gone checks the card's row again.
      scroll.jumpTo(scroll.maxScrollExtent - 40);
      await tester.pumpAndSettle();
      expect(fold, findsOneWidget, reason: 'the group\'s row still built');
      expect(shown.panel.closed, 0);
      expect(_card(), findsOneWidget);
    });

    // Task 427: the side holds nothing under the pointer any more, and a
    // scroll is no change of size: «длинные ленивые списки трекера
    // уточняют свою длину по ходу прокрутки, и от этого блоки не прыгают».
    testWidgets('rows scrolled keep their order however many are built, '
        'their window its height', (tester) async {
      await pumpRows(tester, [
        for (var number = 1; number <= 200; number++) _item(number),
      ], side: 400);
      await tester.pumpAndSettle();
      final window = _key('tracker-rows-window');
      final height = tester.getSize(window).height;

      final scroll = rowsScroll(tester);
      for (var step = 0; step < 12; step++) {
        scroll.jumpTo(
          (scroll.pixels + 700).clamp(0, scroll.maxScrollExtent).toDouble(),
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(window).height, height, reason: 'stood');
        final numbers = [
          for (final key in standing('tracker-words-'))
            ?int.tryParse(key.substring('tracker-words-'.length)),
        ]..sort();
        double y(int number) =>
            tester.getTopLeft(_key('tracker-words-$number')).dy;
        for (final (at, number) in numbers.indexed.skip(1)) {
          expect(
            y(numbers[at - 1]),
            lessThan(y(number)),
            reason: 'Task ${numbers[at - 1]} over Task $number',
          );
        }
      }
    });
  });

  // «после заведения новой задачи скроллить на неё» (the owner,
  // 2026-12-04): «Новая задача на виду» of
  // `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`.
  group('a new task in view (task 82)', () {
    ScrollPosition rowsScroll(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(
            of: _key('tracker-rows-window'),
            matching: find.byType(Scrollable),
          ),
        )
        .position;

    /// Half the tasks outside the epics, then an epic with the other half:
    /// a task added outside them stands in the middle of a thousand rows.
    final many = [
      for (var number = 1; number <= 500; number++) _item(number),
      _item(501, isEpic: true),
      for (var number = 502; number <= 1000; number++) _item(number, epic: 501),
    ];

    /// The window adds [fresh] after [items], as its new task's tab does:
    /// the helper answers the list with it and its number.
    Future<void> addTask(
      WidgetTester tester,
      TrackerBook book,
      List<Map<String, Object?>> items,
      Map<String, Object?> fresh,
    ) async {
      helper.reply(
        'tracker_change',
        _list([...items, fresh], revision: 3)..['made'] = fresh['number'],
      );
      await tester.runAsync(
        () => book.add(
          _project,
          TrackerAddTask(
            title: fresh['title']! as String,
            epic: fresh['epic'] as int?,
            type: TrackerTypeKey.feature,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a new task scrolls into view', (tester) async {
      final shown = await pumpRows(tester, many, side: 400);
      expect(rowsScroll(tester).pixels, 0);
      expect(find.text('Task 1001'), findsNothing);

      await addTask(tester, shown.book, many, _item(1001));

      expect(find.text('Task 1001').hitTestable(), findsOneWidget);
      expect(rowsScroll(tester).pixels, greaterThan(0));
      expect(shown.book.justAdded(_project), isNull, reason: 'brought');
    });

    testWidgets('a new task in a folded epic unfolds it', (tester) async {
      final items = [
        for (var number = 1; number <= 200; number++) _item(number),
        _item(201, isEpic: true),
        _item(202, epic: 201),
      ];
      window.setTrackerFolded(_project, 201, folded: true);
      final shown = await pumpRows(tester, items, side: 400);
      expect(find.text('Task 202'), findsNothing);

      await addTask(tester, shown.book, items, _item(203, epic: 201));

      expect(
        window.layout.trackerFolded[_project] ?? const <int>{},
        isNot(contains(201)),
      );
      expect(find.text('Task 203').hitTestable(), findsOneWidget);
      expect(shown.book.justAdded(_project), isNull);
    });

    // The «+» of a led epic's card in In progress: the new task stands there
    // with its epic, not in the Backlog (task 168's review).
    testWidgets('a new task of a folded epic at work unfolds it in In '
        'progress', (tester) async {
      rowsView = TrackerRowsView.working;
      final items = [
        for (var number = 1; number <= 200; number++)
          _item(number, status: 'working'),
        _item(201, isEpic: true, session: 'claude abc'),
        _item(202, epic: 201),
      ];
      window.setTrackerFolded(_project, 201, folded: true);
      final shown = await pumpRows(tester, items, side: 400);
      expect(find.text('Task 202'), findsNothing);
      expect(rowsScroll(tester).pixels, 0);

      await addTask(tester, shown.book, items, _item(203, epic: 201));

      expect(
        window.layout.trackerFolded[_project] ?? const <int>{},
        isNot(contains(201)),
      );
      expect(find.text('Task 203').hitTestable(), findsOneWidget);
      expect(rowsScroll(tester).pixels, greaterThan(0));
      expect(shown.book.justAdded(_project), isNull, reason: 'brought');
    });

    // A new task stands among the pending ones of its epic, folded at first:
    // the group unfolds as a folded epic does (tasks 245 and 525).
    for (final view in [TrackerRowsView.backlog, TrackerRowsView.working]) {
      testWidgets('a new task in a folded group unfolds it, ${view.name}', (
        tester,
      ) async {
        rowsView = view;
        final working = view == TrackerRowsView.working;
        final items = [
          for (var number = 1; number <= 200; number++)
            _item(number, status: working ? 'working' : 'open'),
          _item(201, isEpic: true, session: working ? 'claude abc' : null),
          _item(202, epic: 201),
        ];
        final shown = await pumpRows(
          tester,
          items,
          side: 400,
          foldedAtFirst: true,
        );
        expect(find.text('Task 202'), findsNothing);

        await addTask(tester, shown.book, items, _item(203, epic: 201));

        // In progress keeps its groups' folds by a key of its own.
        expect(window.layout.trackerGroupsShown, {
          '$_project${working ? '@working' : ''}|pending': {201},
        });
        expect(find.text('Task 203').hitTestable(), findsOneWidget);
        expect(shown.book.justAdded(_project), isNull, reason: 'brought');
      });
    }

    // The review of task 245, finding 2: the window may show the new task's
    // tab before the rows are built anew, and the task stands alone under
    // the fold as the task of the tab shown; its group unfolds all the same.
    for (final view in [TrackerRowsView.backlog, TrackerRowsView.working]) {
      testWidgets('a new task whose tab is shown first unfolds its group, '
          '${view.name}', (tester) async {
        rowsView = view;
        final working = view == TrackerRowsView.working;
        final items = [
          _item(201, isEpic: true, session: working ? 'claude abc' : null),
          _item(202, epic: 201),
        ];
        final shown = await pumpRows(
          tester,
          items,
          side: 400,
          foldedAtFirst: true,
        );
        expect(find.text('Task 202'), findsNothing);

        final tab = trackerTabPath(_project, TrackerNumber(203));
        window
          ..showTrackerHere({tab})
          ..showTrackerShown(tab);
        await addTask(tester, shown.book, items, _item(203, epic: 201));

        // In progress keeps its groups' folds by a key of its own.
        expect(window.layout.trackerGroupsShown, {
          '$_project${working ? '@working' : ''}|pending': {201},
        });
        expect(find.text('Task 202'), findsOneWidget, reason: 'unfolded');
        expect(find.text('Task 203'), findsOneWidget);
        expect(shown.book.justAdded(_project), isNull, reason: 'brought');
      });
    }

    testWidgets("a session's new task does not scroll", (tester) async {
      final shown = await pumpRows(tester, many, side: 400);

      // The list that brings it comes as after any change, not from add.
      helper.reply(
        'tracker_change',
        _list([...many, _item(1001)], revision: 3),
      );
      await tester.runAsync(
        () => shown.book.change(
          _project,
          const TrackerSetStatus(number: 1, status: TrackerStatus.working),
        ),
      );
      await tester.pumpAndSettle();

      expect(shown.book.justAdded(_project), isNull);
      expect(rowsScroll(tester).pixels, 0);
      expect(find.text('Task 1001').hitTestable(), findsNothing);
    });
  });

  // «при наведении на задачу или эпик показывать карточку. все нужные
  // кнопки внутри карточки» (the owner, 2026-11-30 01:57).
  testWidgets('the pointer on a row hands the panel its card and buttons', (
    tester,
  ) async {
    final shown = await pumpRows(tester, [_item(1), _item(2)]);
    final panel = shown.panel;
    final theme = Theme.of(tester.element(_key('tracker-row-1-task')));
    Finder lit(String folder) => find.descendant(
      of: _key('tracker-row-$folder'),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            (widget.decoration as BoxDecoration).color == theme.hoverColor,
      ),
    );

    await mouseOver(tester, find.text('Task 1'));
    expect(panel.hovers.last, TrackerRows.rowId('1-task'));
    expect(TrackerRows.rowId('1-task'), 'tracker:1-task');
    expect(panel.card, isNotNull);
    expect(panel.actions, isNotNull);
    expect(
      find.descendant(of: _card(), matching: find.text('Task 1')),
      findsOneWidget,
    );
    expect(lit('1-task'), findsOneWidget, reason: 'the row of the card');
    expect(lit('2-task'), findsNothing);
    // No button stands on the row: they are all in the card.
    expect(
      find.descendant(
        of: _key('tracker-row-1-task'),
        matching: find.byType(IconButton),
      ),
      findsNothing,
    );
    expect(_key('tracker-more-1'), findsNothing);

    await mouseAway(tester);
    expect(panel.hovers.last, isNull, reason: 'the row left');

    panel.close();
    await tester.pumpAndSettle();
    expect(lit('1-task'), findsNothing, reason: 'no card, no light');
  });

  testWidgets('a status from the card is sent, asking first of one under way', (
    tester,
  ) async {
    // Those under way stand in In progress (task 125), over the Backlog
    // here.
    final shown = await pumpRows(
      tester,
      [
        _item(4, title: 'Login', status: 'working'),
        _item(5, title: 'Logout'),
        _item(6, title: 'Shipped', status: 'done', closed: '2026-11-19 11:00'),
        _item(7, title: 'Shown', status: 'review'),
      ],
      above: [TrackerRowsView.working],
    );

    await mouseOver(tester, find.text('Login'));
    await tester.tap(_key('tracker-card-status-done'));
    await tester.pumpAndSettle();
    expect(shown.panel.closed, 1, reason: 'the card goes before the dialog');
    expect(find.text(words.trackerCloseUnderWay), findsOneWidget);
    await tester.tap(find.text(words.stopCancel));
    await tester.pumpAndSettle();
    expect(changes(), isEmpty, reason: 'asked, not sent');

    await mouseOver(tester, find.text('Logout'));
    await mouseOver(tester, find.text('Login'));
    await tester.tap(_key('tracker-card-status-done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(words.trackerClose));
    await tester.pumpAndSettle();
    expect(changes().last, {
      'kind': 'set_status',
      'number': 4,
      'status': 'done',
      'delivered': false,
    });

    await mouseOver(tester, find.text('Logout'));
    await tester.tap(_key('tracker-card-status-dropped'));
    await tester.pumpAndSettle();
    expect(changes().last, {
      'kind': 'set_status',
      'number': 5,
      'status': 'dropped',
      'delivered': false,
    }, reason: 'an open task closes at once');

    // Task 37 of the tracker (2026-11-30): the owner closes a task that
    // waits to be shown once they have seen it, and no question stands in
    // the way of that.
    await mouseOver(tester, find.text('Shown'));
    await tester.tap(_key('tracker-card-status-done'));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerCloseUnderWay), findsNothing);
    expect(changes().last, {
      'kind': 'set_status',
      'number': 7,
      'status': 'done',
      'delivered': false,
    }, reason: 'a task on review closes at once');

    // A closed one stands in the Archive (tasks 82 and 125).
    expect(find.text('Shipped'), findsNothing);
    shownView.value = TrackerRowsView.archive;
    await tester.pumpAndSettle();
    await mouseOver(tester, find.text('Shipped'));
    expect(_key('tracker-card-status-done'), findsNothing);
    await tester.tap(_key('tracker-card-status-open'));
    await tester.pumpAndSettle();
    expect(changes().last, {
      'kind': 'set_status',
      'number': 6,
      'status': 'open',
      'delivered': false,
    }, reason: 'a done task opens at once');
  });

  testWidgets('the card follows the book and closes with the task, and as '
      'the task leaves the block', (tester) async {
    final shown = await pumpRows(tester, [_item(1), _item(2), _item(3)]);
    final panel = shown.panel;

    await mouseOver(tester, find.text('Task 1'));
    expect(panel.id, 'tracker:1-task');
    expect(
      find.descendant(of: _card(), matching: find.text('Renamed')),
      findsNothing,
    );

    // The task renamed elsewhere while its card is open.
    helper.reply(
      'tracker_change',
      _list([_item(1, title: 'Renamed'), _item(2), _item(3)], revision: 3),
    );
    await tester.runAsync(
      () => shown.book.change(
        _project,
        const TrackerSetMode(number: 2, mode: TrackerMode.auto),
      ),
    );
    await tester.pumpAndSettle();
    expect(panel.changed, greaterThan(0));
    expect(panel.closed, 0);
    expect(
      find.descendant(of: _card(), matching: find.text('Renamed')),
      findsOneWidget,
    );

    // The task deleted elsewhere: its card goes.
    helper.reply('tracker_change', _list([_item(2), _item(3)], revision: 4));
    await tester.runAsync(
      () => shown.book.change(
        _project,
        const TrackerSetMode(number: 2, mode: TrackerMode.interactive),
      ),
    );
    await tester.pumpAndSettle();
    expect(panel.closed, 1);
    // The row of task 2 slid under the pointer and hands its own.
    expect(
      find.descendant(of: _card(), matching: find.text('Renamed')),
      findsNothing,
    );

    // A session takes the task while its card is open: it leaves the
    // Backlog for In progress (task 125), and its card goes with its row.
    await mouseOver(tester, find.text('Task 3'));
    expect(panel.id, 'tracker:3-task');
    helper.reply(
      'tracker_change',
      _list([
        _item(2),
        _item(3, status: 'working', session: 'codex t3'),
      ], revision: 5),
    );
    await tester.runAsync(
      () => shown.book.change(
        _project,
        const TrackerSetMode(number: 2, mode: TrackerMode.auto),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Task 3'), findsNothing);
    expect(panel.closed, 2);
  });

  // Minor 2 of the final review of the redesign (2026-11-30): the rows go
  // while their card is open — the helper went, the project has no tracker
  // — and the card goes with them, not to light a row when they are back.
  testWidgets('the card goes with the rows', (tester) async {
    final rowsShown = ValueNotifier(true);
    addTearDown(rowsShown.dispose);
    final shown = await pumpRows(tester, [
      _item(1),
      _item(2),
    ], rowsShown: rowsShown);
    final panel = shown.panel;

    await mouseOver(tester, find.text('Task 1'));
    expect(panel.id, TrackerRows.rowId('1-task'));
    rowsShown.value = false;
    await tester.pumpAndSettle();
    expect(_key('tracker-row-1-task'), findsNothing);
    expect(panel.closed, 1);
    expect(panel.id, isNull);

    await mouseAway(tester);
    rowsShown.value = true;
    await tester.pumpAndSettle();
    final theme = Theme.of(tester.element(_key('tracker-row-1-task')));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).color == theme.hoverColor,
      ),
      findsNothing,
      reason: 'no row lit with the pointer away',
    );
  });

  // Minor 3 of the review of task 6, 2026-11-30: a card stays only beside
  // a row. A task closed stands in the Archive, and so does its card, until
  // it leaves the list for the archive (tasks 82 and 125).
  testWidgets('the card of a task closed stays with its row in the Archive, '
      'and goes as it is archived', (tester) async {
    rowsView = TrackerRowsView.archive;
    const closed = '2026-11-30 09:00';
    // The greater number first: Pay, the last, is first in the Archive, so
    // that no row comes under the pointer in its place.
    final shown = await pumpRows(tester, [
      _item(6, title: 'Pay', status: 'done', closed: closed),
      _item(5, status: 'done', closed: closed),
    ]);
    final panel = shown.panel;

    await mouseOver(tester, find.text('Pay'));
    expect(panel.id, 'tracker@archive:6-task');
    helper.reply(
      'tracker_change',
      _list([
        _item(5, status: 'done', closed: closed),
        _item(6, title: 'Pay', status: 'done', closed: closed),
      ], revision: 3),
    );
    await tester.runAsync(
      () => shown.book.change(
        _project,
        const TrackerSetMode(number: 5, mode: TrackerMode.auto),
      ),
    );
    await tester.pumpAndSettle();
    expect(panel.closed, 0);
    expect(panel.id, 'tracker@archive:6-task');

    helper.reply(
      'tracker_change',
      _list([_item(5, status: 'done', closed: closed)], revision: 4),
    );
    await tester.runAsync(
      () => shown.book.change(
        _project,
        const TrackerSetMode(number: 5, mode: TrackerMode.interactive),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pay'), findsNothing, reason: 'neither row nor card');
    expect(panel.closed, 1);
  });

  // The Backlog has no closed task (task 125): the row of a task closed
  // goes, and its card with it.
  testWidgets('the card of a task closed goes with its row from the Backlog', (
    tester,
  ) async {
    // The last, so that no row comes under the pointer in its place.
    final shown = await pumpRows(tester, [_item(5), _item(6, title: 'Pay')]);
    final panel = shown.panel;

    await mouseOver(tester, find.text('Pay'));
    expect(panel.id, 'tracker:6-task');
    helper.reply(
      'tracker_change',
      _list([
        _item(5),
        _item(6, title: 'Pay', status: 'done', closed: '2026-11-30 09:00'),
      ], revision: 3),
    );
    await tester.runAsync(
      () => shown.book.change(
        _project,
        const TrackerSetMode(number: 5, mode: TrackerMode.auto),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pay'), findsNothing);
    expect(panel.closed, 1);
    expect(_card(), findsNothing);
  });

  group("the card's buttons: ▶, delete", () {
    testWidgets('by their tooltips, ▶ only outside an epic', (tester) async {
      final shown = await pumpRows(tester, [
        _item(1, isEpic: true),
        _item(2, epic: 1),
        _item(3, title: 'Loose'),
      ], sessions: fakeSessions());

      await mouseOver(tester, find.text('Loose'));
      // ⋯ last, as on an epic's card (task 78).
      // No «open»: a press on the row opens it (the owner's task 125).
      final tips = [
        words.trackerStartTask,
        words.trackerDeleteTask,
        words.trackerMore,
      ];
      for (final tip in tips) {
        expect(button(tip), findsOneWidget, reason: tip);
      }
      final ys = [for (final tip in tips) tester.getCenter(button(tip)).dy];
      expect(ys, [...ys]..sort(), reason: 'one under another, in this order');
      // «убрать "Показать в Finder" и "Переименовать папку"» (the owner,
      // task 51 of the tracker).
      expect(button(words.rowActionRevealInFinder), findsNothing);
      expect(pencil(), findsNothing);

      // A task of an epic has none: its lead hands it out. No ⋯ either:
      // it works in its epic's mode.
      await mouseOver(tester, find.text('Task 2'));
      expect(shown.panel.id, 'tracker:1-epic/2-task');
      expect(button(words.trackerStartTask), findsNothing);
      expect(button(words.trackerDeleteTask), findsOneWidget);
      expect(button(words.trackerMore), findsNothing);
    });

    // Task 78 of the tracker: a loose task's mode is changed as an epic's,
    // in its card's ⋯.
    testWidgets("a loose task's ⋯ changes its mode and keeps the card open, "
        'its holder told; a closed task, a broken header and two folders '
        'have none', (tester) async {
      final holder = FakeSessionInput();
      // Paid, closed, stands in the Archive (task 125), over the Backlog
      // here.
      final shown = await pumpRows(
        tester,
        [
          _item(5, title: 'Pay', session: 'claude t5'),
          _item(6, title: 'Paid', status: 'done', closed: '2026-11-19 09:00'),
          _item(7, title: 'Broken', headerBroken: true),
          _item(8, title: 'Twice', folder: '8-a', duplicate: true),
          _item(8, title: 'Twice', folder: '8-b', duplicate: true),
        ],
        sessions: fakeSessions(inputs: {'claude t5': holder}),
        above: [TrackerRowsView.archive],
      );

      await mouseOver(tester, find.text('Pay'));
      final actions = shown.panel.actions!;
      expect(actions.keepsOpen!(), isFalse);
      await tester.tap(_key('tracker-task-more-5'));
      await tester.pumpAndSettle();
      expect(actions.keepsOpen!(), isTrue, reason: 'its menu is open');
      await mouseAway(tester);
      expect(_card(), findsOneWidget, reason: 'its menu keeps it');
      expect(find.text(words.trackerWorkWithMe), findsNothing);
      await tester.tap(_key('tracker-task-mode-item-5'));
      await tester.pumpAndSettle();
      expect(actions.keepsOpen!(), isFalse);
      expect(changes().last, {'kind': 'set_mode', 'number': 5, 'mode': 'auto'});
      expect(holder.sent, [
        '$trackerToldMark${words.trackerToldMode('task', 5, 'Pay', 'auto')}',
      ]);

      for (final (title, id) in [
        ('Paid', 'tracker@archive:6-task'),
        ('Broken', 'tracker:7-task'),
        ('Twice', 'tracker:8-'),
      ]) {
        await mouseOver(tester, find.text(title));
        // The card shown is this row's, or no ⋯ would say nothing (review
        // of task 78, finding 4).
        expect(shown.panel.id, startsWith(id), reason: title);
        expect(button(words.trackerMore), findsNothing, reason: title);
      }
    });

    testWidgets("a loose task's ⋯ on its own offers to work with you", (
      tester,
    ) async {
      await pumpRows(tester, [
        _item(5, title: 'Pay', mode: 'auto'),
      ], sessions: fakeSessions());

      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-task-more-5'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerWorkOnItsOwn), findsNothing);
      await tester.tap(find.text(words.trackerWorkWithMe));
      await tester.pumpAndSettle();
      // Nobody holds it, so no console types it: the helper is told so.
      expect(changes().last, {
        'kind': 'set_mode',
        'number': 5,
        'mode': 'interactive',
        'delivered': false,
      });
    });

    testWidgets('▶ opens the console of the holder\'s process, not another '
        'row of its conversation (task 179)', (tester) async {
      final resumed = FakeSessionInput();
      final own = FakeSessionInput();
      final item = _item(5, title: 'Pay', session: 'claude a1')
        ..['session_process'] = {'pid': 7, 'start_time': 1};

      await pumpRows(
        tester,
        [item],
        sessions: fakeSessions(
          inputs: {'claude a1': resumed},
          byProcess: {('claude a1', 7): own},
          byProcessOnly: true,
        ),
      );
      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();

      expect(own.opened, 1);
      expect(resumed.opened, 0);
    });

    testWidgets('▶ of a holder whose process has no row offers a new '
        'session, not the conversation\'s other row (task 179)', (
      tester,
    ) async {
      final resumed = FakeSessionInput();
      final item = _item(5, title: 'Pay', session: 'claude a1')
        ..['session_process'] = {'pid': 7, 'start_time': 1};

      await pumpRows(
        tester,
        [item],
        sessions: fakeSessions(
          inputs: {'claude a1': resumed},
          byProcessOnly: true,
        ),
        onSend: _sendsAll,
      );
      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();

      expect(resumed.opened, 0);
      expect(find.text(words.trackerToNewSession), findsOneWidget);
    });

    testWidgets('the menu of ▶ keeps the card open', (tester) async {
      final shown = await pumpRows(
        tester,
        [_item(5, title: 'Pay')],
        sessions: fakeSessions(),
        onSend: _sendsAll,
      );

      await mouseOver(tester, find.text('Pay'));
      final actions = shown.panel.actions!;
      expect(actions.keepsOpen!(), isFalse);
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerToNewSession), findsOneWidget);
      expect(actions.keepsOpen!(), isTrue, reason: 'its menu is open');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(actions.keepsOpen!(), isFalse);
    });

    // Review of task 6, 2026-11-30: a menu whose anchor goes as the book
    // changes is closed without its onClose.
    testWidgets('a menu whose button goes with a change keeps the card no '
        'more', (tester) async {
      final shown = await pumpRows(
        tester,
        [_item(5, title: 'Pay')],
        sessions: fakeSessions(),
        onSend: _sendsAll,
      );
      final panel = shown.panel;

      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      expect(panel.actions!.keepsOpen!(), isTrue);
      await mouseAway(tester);
      expect(_card(), findsOneWidget, reason: 'its menu keeps it');

      // Its header breaks under the menu: ▶ goes, the row stays.
      helper.reply(
        'tracker_change',
        _list([_item(5, title: 'Pay', headerBroken: true)], revision: 3),
      );
      await tester.runAsync(
        () => shown.book.change(
          _project,
          const TrackerSetMode(number: 5, mode: TrackerMode.auto),
        ),
      );
      await tester.pumpAndSettle();
      expect(_key('tracker-play-5'), findsNothing);
      expect(find.text(words.trackerToNewSession), findsNothing);
      expect(panel.actions!.keepsOpen!(), isFalse);
      panel.letGo();
      await tester.pumpAndSettle();
      expect(_card(), findsNothing);
    });

    testWidgets('the card turned to another task keeps no menu of the first', (
      tester,
    ) async {
      final started = <NewSessionStart>[];
      final shown = await pumpRows(
        tester,
        [_item(5, title: 'Pay'), _item(6, title: 'Ship')],
        sessions: fakeSessions(started: started),
        onSend: _sendsAll,
      );
      final panel = shown.panel;

      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      expect(_key('tracker-play-new-5'), findsOneWidget);

      await pointer!.moveTo(tester.getCenter(find.text('Ship').first));
      await tester.pumpAndSettle();
      expect(panel.id, 'tracker:6-task');
      expect(_key('tracker-play-new-5'), findsNothing, reason: 'closed');
      expect(_key('tracker-play-new-6'), findsNothing, reason: 'not reused');
      expect(panel.actions!.keepsOpen!(), isFalse);
      expect(started, isEmpty);
      await mouseAway(tester);
      expect(_card(), findsNothing);
    });

    testWidgets('of a loose task offers the current session and a new one', (
      tester,
    ) async {
      final started = <NewSessionStart>[];
      final sent = <(String, bool)>[];
      await pumpRows(
        tester,
        [_item(5, title: 'Pay', mode: 'auto')],
        sessions: fakeSessions(started: started),
        onSend: (task, {required send, onDropped}) {
          sent.add((task, send));
          return true;
        },
      );

      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerToCurrentSession), findsOneWidget);
      await tester.tap(find.text(words.trackerToCurrentSession));
      await tester.pumpAndSettle();
      expect(sent, [(words.trackerDoTaskPrompt(5, 'Pay'), true)]);

      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.trackerToNewSession));
      await tester.pumpAndSettle();
      final start = started.single as NewSessionForTracker;
      expect(start.folder, _project);
      expect(start.prompt, words.trackerDoTaskPrompt(5, 'Pay'));
      expect(start.mode, TrackerMode.auto);
      expect(start.kind, TrackerCycleKind.task);
    });

    testWidgets('a new session is called as the helper names the task '
        '(task 496)', (tester) async {
      final started = <NewSessionStart>[];
      await pumpRows(
        tester,
        [_item(5, title: 'Pay', sessionName: 'TT-3386')],
        sessions: fakeSessions(started: started),
        onSend: _sendsAll,
      );
      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.trackerToNewSession));
      await tester.pumpAndSettle();
      expect((started.single as NewSessionForTracker).name, 'TT-3386');
    });

    testWidgets('«To a new session» of a task a session was launched for is '
        'grey and says so', (tester) async {
      final started = <NewSessionStart>[];
      await pumpRows(
        tester,
        [_item(5, title: 'Pay')],
        sessions: fakeSessions(started: started),
        onSend: _sendsAll,
      );
      Future<void> openMenu() async {
        await mouseOver(tester, find.text('Pay'));
        await tester.tap(_key('tracker-play-5'));
        await tester.pumpAndSettle();
      }

      await openMenu();
      await tester.tap(find.text(words.trackerToNewSession));
      await tester.pumpAndSettle();
      (started.single as NewSessionForTracker).onLaunched!();
      await tester.pump();

      await openMenu();
      expect(
        tester.widget<MenuItemButton>(_key('tracker-play-new-5')).onPressed,
        isNull,
      );
      expect(
        find.byTooltip(words.trackerSessionStarting('task')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.pump(TrackerBook.startingFor);
      await openMenu();
      expect(
        tester.widget<MenuItemButton>(_key('tracker-play-new-5')).onPressed,
        isNotNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });

    // Task 513: a row was words with a tap to VoiceOver, not a button.
    testWidgets('every row that opens is a button to VoiceOver', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      void buttons(List<String> names) {
        for (final name in names) {
          expect(
            find.semantics.byLabel(RegExp(name)).evaluate().single,
            isSemantics(isButton: true, hasTapAction: true),
            reason: name,
          );
        }
      }

      await pumpRows(tester, [
        _item(3, title: 'The epic', isEpic: true),
        _item(5, title: 'Pay', epic: 3),
      ]);
      buttons(['The epic', 'Pay']);
      rowsView = TrackerRowsView.archive;
      await pumpRows(
        tester,
        [_item(5)],
        archive: _archive,
        archived: [
          _archived(6, epic: 3),
          _archived(3, kind: 'epic', type: null),
          _archived(4),
        ],
      );
      buttons(['Old 6', 'Old 3', 'Old 4']);
      semantics.dispose();
    });

    // «Пункт «В текущую сессию» здесь всегда был бы серым» — with no
    // session shown ▶ opens the new session's dialog at once, on the panel
    // as in a task's tab (task 157, requirement 2 and the design's question
    // 2, variant A).
    testWidgets('with no session shown, ▶ starts a new session at once, '
        'once until it takes the task', (tester) async {
      final started = <NewSessionStart>[];
      await pumpRows(tester, [
        _item(5, title: 'Pay', mode: 'auto'),
      ], sessions: fakeSessions(started: started));

      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerToCurrentSession), findsNothing);
      expect(find.text(words.trackerToNewSession), findsNothing);
      final start = started.single as NewSessionForTracker;
      expect(start.folder, _project);
      expect(start.prompt, words.trackerDoTaskPrompt(5, 'Pay'));
      expect(start.mode, TrackerMode.auto);
      expect(start.kind, TrackerCycleKind.task);

      // Launched, not taken yet: ▶ is grey, says so, and starts no second.
      start.onLaunched!();
      await tester.pump();
      await mouseOver(tester, find.text('Pay'));
      expect(
        tester.widget<AgentMark>(_key('tracker-play-5')).color,
        Theme.of(tester.element(_key('tracker-play-5'))).disabledColor,
      );
      expect(
        find.byTooltip(words.trackerSessionStarting('task')),
        findsOneWidget,
      );
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      expect(started, hasLength(1));

      await tester.pump(TrackerBook.startingFor);
      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      expect(started, hasLength(2));
    });

    // «▶ у отложенной пусть возвращает её в план и запускает» (the owner,
    // task 157): no session takes a deferred task, so ▶ puts it back in
    // the plan once a session is given it, and not when the dialog is
    // cancelled.
    testWidgets('of a deferred task puts it back in the plan once a new '
        'session is given it', (tester) async {
      final started = <NewSessionStart>[];
      rowsView = TrackerRowsView.deferred;
      await pumpRows(tester, [
        _item(5, title: 'Pay', status: 'deferred'),
      ], sessions: fakeSessions(started: started));

      await mouseOver(tester, find.text('Pay'));
      expect(find.byTooltip(words.trackerStartDeferredTask), findsOneWidget);
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      final start = started.single as NewSessionForTracker;
      expect(changes(), isEmpty, reason: 'the dialog may be cancelled');
      expect(await start.beforeLaunch!(), isTrue);
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'set_status',
        'number': 5,
        'status': 'open',
        'delivered': false,
      });
    });

    testWidgets('of a deferred task puts it back in the plan before the '
        'current session is given it', (tester) async {
      final sent = <String>[];
      rowsView = TrackerRowsView.deferred;
      await pumpRows(
        tester,
        [
          _item(5, title: 'Pay', status: 'deferred'),
          _item(6, title: 'Open one'),
        ],
        sessions: fakeSessions(),
        onSend: (task, {required send, onDropped}) {
          sent.add(task);
          return true;
        },
      );

      await mouseOver(tester, find.text('Pay'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.trackerToCurrentSession));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'set_status',
        'number': 5,
        'status': 'open',
        'delivered': false,
      });
      expect(sent, [words.trackerDoTaskPrompt(5, 'Pay')]);
    });

    testWidgets('of an open task asks nothing of the plan', (tester) async {
      final started = <NewSessionStart>[];
      await pumpRows(tester, [
        _item(5, title: 'Pay'),
      ], sessions: fakeSessions(started: started));

      await mouseOver(tester, find.text('Pay'));
      expect(find.byTooltip(words.trackerStartTask), findsOneWidget);
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();
      expect((started.single as NewSessionForTracker).beforeLaunch, isNull);
    });

    // «такая кнопка есть, когда задача уже в работе, но она делает не то,
    // что ожидаешь от значка - показывает сессию, но ничего не запускает»
    // (the owner's task 157): the holder's sign, not ▶, the working
    // agent's of the Agents block (the design's question 1, variant Б).
    testWidgets('of a task a live session holds wears the holder\'s sign, '
        'not ▶', (tester) async {
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        _item(5, status: 'working', session: 'codex t1'),
        _item(6, status: 'working', session: 'claude gone'),
      ], sessions: fakeSessions(inputs: {'codex t1': FakeSessionInput()}));

      await mouseOver(tester, find.text('Task 5'));
      expect(
        tester.widget<AgentMark>(_key('tracker-play-5')).sign,
        AgentSign.cup,
      );
      // Its holder gone, nobody holds it live: ▶ again.
      await mouseOver(tester, find.text('Task 6'));
      expect(
        tester.widget<AgentMark>(_key('tracker-play-6')).sign,
        AgentSign.play,
      );
    });

    testWidgets('of a task its session holds in the window opens it, with '
        'no menu', (tester) async {
      final codex = FakeSessionInput();
      // A task under way stands in In progress (task 125).
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        _item(5, status: 'working', session: 'codex t1'),
      ], sessions: fakeSessions(inputs: {'codex t1': codex}));

      await mouseOver(tester, find.text('Task 5'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();

      expect(codex.opened, 1);
      expect(find.text(words.trackerToNewSession), findsNothing);
    });

    // Nobody takes a waiting task (the codex review of task 135, finding
    // M2).
    testWidgets('a waiting task has none', (tester) async {
      final shown = await pumpRows(tester, [
        _item(5, status: 'waiting', waits: [6]),
        _item(6),
      ], sessions: fakeSessions());

      await mouseOver(tester, find.text('Task 5'));
      expect(shown.panel.id, 'tracker:5-task', reason: 'card shown');
      expect(_key('tracker-play-5'), findsNothing);
    });

    testWidgets('a task of an epic has none: its lead hands it out', (
      tester,
    ) async {
      final shown = await pumpRows(tester, [
        _item(1, isEpic: true),
        _item(2, epic: 1),
      ], sessions: fakeSessions());

      await mouseOver(tester, find.text('Task 2'));
      expect(shown.panel.id, 'tracker:1-epic/2-task', reason: 'card shown');
      expect(_key('tracker-play-2'), findsNothing);
    });

    testWidgets('a task is deleted once the dialog says so', (tester) async {
      final shown = await pumpRows(tester, [_item(4, title: 'Login')]);

      Future<void> ask() async {
        await mouseOver(tester, find.text('Login'));
        await tester.tap(button(words.trackerDeleteTask));
        await tester.pumpAndSettle();
      }

      await ask();
      expect(shown.panel.closed, 1, reason: 'the card goes before the dialog');
      expect(
        find.text(words.trackerDeleteTitle('task', 4, 'Login')),
        findsOneWidget,
      );
      // The tracker's own git keeps what goes.
      expect(find.text(words.trackerDeleteBody('yes')), findsOneWidget);
      await tester.tap(find.text(words.stopCancel));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);

      await mouseAway(tester);
      await ask();
      await tester.tap(_key('tracker-remove-confirm'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'remove',
        'number': 4,
        'delivered': false,
      });
    });

    testWidgets('two folders or a broken header: the card writes nothing', (
      tester,
    ) async {
      await pumpRows(tester, [
        _item(7, folder: '7-one', title: 'One', duplicate: true),
        _item(7, folder: '7-two', title: 'Two', duplicate: true),
        _item(8, headerBroken: true, title: '8-broken'),
      ], sessions: fakeSessions());

      for (final title in ['One', '8-broken']) {
        await mouseOver(tester, find.text(title));
        for (final tip in [
          words.trackerStartTask,
          words.rowActionRevealInFinder,
          words.trackerDeleteTask,
        ]) {
          expect(button(tip), findsNothing, reason: '$title: $tip');
        }
        expect(pencil(), findsNothing, reason: title);
        expect(find.text(words.trackerCardSetStatus), findsNothing);
      }
      expect(changes(), isEmpty);
    });
  });

  testWidgets('pressing the words opens the task', (tester) async {
    final shown = await pumpRows(tester, [_item(3)]);
    await tester.tap(find.text('Task 3'));
    expect(shown.opened, [3]);
  });
  testWidgets('an epic number two folders carry shows each folder once', (
    tester,
  ) async {
    final shown = await pumpRows(tester, [
      _item(7, isEpic: true, folder: '7-a', title: 'Epic A', duplicate: true),
      _item(8, epic: 7, folder: '7-a/8-x', title: 'Under A', duplicate: false),
      _item(7, isEpic: true, folder: '7-b', title: 'Epic B', duplicate: true),
      _item(9, epic: 7, folder: '7-b/9-y', title: 'Under B'),
      _item(
        4,
        isEpic: true,
        folder: '4-broken',
        title: 'Broken',
        headerBroken: true,
      ),
    ]);

    expect(tester.takeException(), isNull);
    expect(find.text('Under A'), findsOneWidget);
    expect(find.text('Under B'), findsOneWidget);
    final a = tester.getTopLeft(find.text('Epic A')).dy;
    final b = tester.getTopLeft(find.text('Epic B')).dy;
    expect(tester.getTopLeft(find.text('Under A')).dy, inExclusiveRange(a, b));
    expect(tester.getTopLeft(find.text('Under B')).dy, greaterThan(b));
    // The count goes by the epic's number, as the archive's does: both
    // folders of 7 say its tasks of both.
    for (final folder in ['7-a', '7-b']) {
      expect(
        tester.widget<Text>(_key('tracker-epic-count-$folder')).data,
        words.trackerEpicCount(0, 2),
      );
    }
    expect(_key('tracker-two-folders-7-a'), findsOneWidget);
    expect(_key('tracker-two-folders-7-b'), findsOneWidget);
    expect(_key('tracker-header-broken-4-broken'), findsOneWidget);

    // Two folders or a broken header: nothing the helper would write to
    // the epic; two folders take no new task either.
    await mouseOver(tester, _key('tracker-epic-head-7-a'));
    expect(button(words.trackerAddToEpic), findsNothing);
    for (final folder in ['7-a', '4-broken']) {
      await mouseOver(tester, _key('tracker-epic-head-$folder'));
      expect(shown.panel.id, 'tracker-epic:$folder');
      for (final tip in [
        words.rowActionRevealInFinder,
        words.trackerCloseEpic,
        words.trackerDeleteEpic,
        words.trackerMore,
      ]) {
        expect(button(tip), findsNothing, reason: '$folder: $tip');
      }
      expect(pencil(), findsNothing, reason: folder);
    }
    expect(changes(), isEmpty);
  });

  // The session that holds a task is named in its card alone, the row's
  // line under the title its stages (task 245: «и у эпиков, и у задач
  // убрать сессию (в карточке остаётся)»).
  testWidgets('a task under way says its holder in its card and not in its '
      'row', (tester) async {
    // A task under way stands in In progress (task 125).
    rowsView = TrackerRowsView.working;
    await pumpRows(
      tester,
      [_item(1, status: 'working', session: 'claude abc')],
      sessions: fakeSessions(
        live: {'claude abc'},
        names: {'claude abc': 'saqlume-x'},
      ),
    );

    expect(_key('tracker-holder-1'), findsNothing);
    expect(find.text('saqlume-x'), findsNothing, reason: 'not in the row');

    await mouseOver(tester, _key('tracker-number-1'));
    final name = find.descendant(of: _card(), matching: find.text('saqlume-x'));
    expect(name, findsOneWidget);
    final mark = find.descendant(
      of: _card(),
      matching: find.byType(VendorMark),
    );
    expect(mark, findsOneWidget);
    // Task 34: the sign in Claude's own colour, as everywhere a session is
    // named, not in the colour of the name.
    expect(tester.widget<VendorMark>(mark).color, claudeColour);
    expect(tester.widget<Text>(name).style?.color, isNot(claudeColour));
  });

  // The owner's word of 2026-11-30: «сделай имя держателя в задаче ссылкой
  // на сессию, как в карточках»; the name stands in the card alone now
  // (task 245).
  testWidgets("a live holder's name in a task's card is a link to its row", (
    tester,
  ) async {
    final rows = <String>[];
    // A task under way stands in In progress (task 125).
    rowsView = TrackerRowsView.working;
    final rowsOf = await pumpRows(
      tester,
      [
        _item(1, status: 'working', session: 'claude abc'),
        _item(2, status: 'working', session: 'claude gone'),
        _item(3, status: 'working', session: 'claude rowless'),
      ],
      sessions: fakeSessions(
        live: {'claude abc', 'claude rowless'},
        names: {'claude abc': 'live-one', 'claude gone': 'gone-one'},
        rows: {'claude abc': 'row-abc', 'claude gone': 'row-gone'},
        opened: rows,
      ),
    );

    final links = find.descendant(
      of: _card(),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.style?.decoration == TextDecoration.underline,
      ),
    );
    await mouseOver(tester, _key('tracker-number-2'));
    expect(links, findsNothing, reason: 'the session is not live');
    await tester.tap(
      find.descendant(of: _card(), matching: find.text('gone-one')),
    );
    await tester.pump();
    expect(rows, isEmpty);

    await mouseOver(tester, _key('tracker-number-3'));
    expect(links, findsNothing, reason: 'the panel has no row for it');

    await mouseOver(tester, _key('tracker-number-1'));
    expect(links, findsOneWidget);
    await tester.tap(
      find.descendant(of: _card(), matching: find.text('live-one')),
    );
    await tester.pump();
    expect(rows, ['row-abc']);
    expect(rowsOf.opened, isEmpty, reason: 'the task is not opened');
  });

  // The name of a holder another row of whose conversation runs in another
  // process opens the row of the holder's process, as its ▶ does (the
  // fifth review of task 179); in the task's card (task 245).
  testWidgets("a holder's name opens the row of its process", (tester) async {
    final rows = <String>[];
    rowsView = TrackerRowsView.working;
    await pumpRows(
      tester,
      [
        _item(1, status: 'working', session: 'claude abc')
          ..['session_process'] = {'pid': 8, 'start_time': 1},
      ],
      sessions: fakeSessions(
        byProcess: {('claude abc', 8): FakeSessionInput()},
        byProcessOnly: true,
        live: {'claude abc'},
        names: {'claude abc': 'live-one'},
        rows: {'claude abc': 'row-other'},
        processRows: {('claude abc', 8): 'row-own'},
        opened: rows,
      ),
    );

    await mouseOver(tester, _key('tracker-number-1'));
    await tester.tap(
      find.descendant(of: _card(), matching: find.text('live-one')),
    );
    await tester.pump();

    expect(rows, ['row-own']);
  });

  testWidgets('a narrow row puts the whole title under a wide pill', (
    tester,
  ) async {
    // A task under way stands in In progress (task 125).
    rowsView = TrackerRowsView.working;
    await pumpRows(tester, [
      _item(1, title: 'бейдж', status: 'review'),
    ], width: 120);

    expect(tester.takeException(), isNull);
    expect(_key('tracker-pill-1'), findsOneWidget);
    expect(find.text('бейдж'), findsOneWidget);
  });

  testWidgets('a duplicate or broken header is said under the title', (
    tester,
  ) async {
    await pumpRows(tester, [
      _item(7, folder: '7-one', title: 'One', duplicate: true),
      _item(8, headerBroken: true, title: '8-broken'),
    ]);

    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text(words.trackerTwoFolders)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('One')).dy),
    );
    expect(
      tester.getTopLeft(find.text(words.trackerHeaderBroken)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('8-broken')).dy),
    );
  });

  group("the epic card's buttons", () {
    // «при наведении на задачу или эпик показывать карточку. все нужные
    // кнопки внутри карточки» (the owner, 2026-11-30 01:57).
    testWidgets('the pointer on a heading hands the panel its card, every '
        'button in it and none on the heading', (tester) async {
      final shown = await pumpRows(tester, [
        _item(1, isEpic: true, folder: '1-storage', title: 'Storage'),
        _item(2, epic: 1, folder: '1-storage/2-task'),
        _item(3, isEpic: true, title: 'Other'),
      ], sessions: fakeSessions());
      final panel = shown.panel;
      final head = _key('tracker-epic-head-1-storage');
      final theme = Theme.of(tester.element(head));
      Finder lit(Finder head) => find.descendant(
        of: head,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              (widget.decoration as BoxDecoration).color == theme.hoverColor,
        ),
      );

      await mouseOver(tester, head);
      expect(TrackerRows.epicId('1-storage'), 'tracker-epic:1-storage');
      expect(panel.hovers.last, TrackerRows.epicId('1-storage'));
      expect(
        find.descendant(of: _card(), matching: find.text('Storage')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card(),
          matching: find.text(words.trackerCardEpicDone(0, 1)),
        ),
        findsOneWidget,
      );
      expect(lit(head), findsOneWidget, reason: 'the heading of the card');
      expect(lit(_key('tracker-epic-head-3-epic')), findsNothing);
      // Column Б of the fourth mock, in its order, without Finder and
      // rename: «убери эти кнопки и у эпика» (the owner, task 51 of the
      // tracker).
      final tips = [
        words.trackerStartEpic,
        words.trackerAddToEpic,
        // Its task is open: the close is grey and says why.
        words.trackerEpicCantClose(1),
        words.trackerDeleteEpic,
        words.trackerMore,
      ];
      for (final tip in tips) {
        expect(button(tip), findsOneWidget, reason: tip);
      }
      final ys = [for (final tip in tips) tester.getCenter(button(tip)).dy];
      expect(ys, [...ys]..sort(), reason: 'one under another, in this order');
      for (final tip in tips) {
        expect(
          find.descendant(of: head, matching: find.byTooltip(tip)),
          findsNothing,
          reason: 'no $tip on the heading',
        );
      }

      expect(button(words.rowActionRevealInFinder), findsNothing);
      expect(pencil(), findsNothing);

      await mouseAway(tester);
      expect(panel.hovers.last, isNull, reason: 'the heading left');
      expect(lit(head), findsNothing, reason: 'no card, no light');
    });

    // «Панель» of `docs/records/2026-11-30-tracker-archive-design.md`: the
    // «+» of an epic's card opens the tab of a new task in it.
    testWidgets('epic plus opens a new task tab in the epic', (tester) async {
      final shown = await pumpRows(tester, [
        _item(1, isEpic: true),
        _item(2, epic: 1),
      ]);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(button(words.trackerAddToEpic));
      await tester.pumpAndSettle();
      expect(shown.added, [1]);
      expect(shown.panel.closed, 1, reason: 'the card goes first');
      expect(_key('tracker-epic-new-1-epic'), findsNothing, reason: 'no field');
      expect(changes(), isEmpty);
    });

    // Reviewer focus 4 of the redesign plan (2026-11-30): the card lives
    // with the book.
    testWidgets('the card follows the book and goes as its heading does', (
      tester,
    ) async {
      // An epic with no lead stands in the Backlog, whatever its tasks
      // (task 168).
      final shown = await pumpRows(tester, [
        _item(1, isEpic: true, title: 'Storage'),
        _item(2, epic: 1, status: 'review'),
        _item(3, isEpic: true, title: 'Other'),
      ]);
      final panel = shown.panel;

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      expect(panel.id, 'tracker-epic:1-epic');
      expect(
        find.descendant(
          of: _card(),
          matching: find.text(words.trackerCardMode('interactive')),
        ),
        findsOneWidget,
      );

      // A session sets the mode while its card is open.
      helper.reply(
        'tracker_change',
        _list([
          _item(1, isEpic: true, title: 'Storage', mode: 'auto'),
          _item(2, epic: 1, status: 'review'),
          _item(3, isEpic: true, title: 'Other'),
        ], revision: 3),
      );
      await tester.runAsync(
        () => shown.book.change(
          _project,
          const TrackerSetMode(number: 1, mode: TrackerMode.auto),
        ),
      );
      await tester.pumpAndSettle();
      expect(panel.changed, greaterThan(0));
      expect(panel.closed, 0);
      expect(
        find.descendant(
          of: _card(),
          matching: find.text(words.trackerCardMode('auto')),
        ),
        findsOneWidget,
      );

      // Closed from its card: it leaves the Backlog for the Archive (task
      // 125), and its card goes with its heading.
      helper.reply(
        'tracker_change',
        _list([
          _item(
            1,
            isEpic: true,
            title: 'Storage',
            mode: 'auto',
            closed: '2026-11-30 09:00',
          ),
          _item(2, epic: 1, status: 'done', closed: '2026-11-30 09:00'),
          _item(3, isEpic: true, title: 'Other'),
        ], revision: 4),
      );
      await tester.tap(button(words.trackerCloseEpic));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'set_status',
        'number': 1,
        'status': 'done',
        'delivered': false,
      });
      expect(panel.closed, 1);
      expect(find.text('Storage'), findsNothing);

      // Closed, it opens again from its card in the Archive. Its rows, built
      // anew, read the list again.
      helper.reply(
        'tracker_list',
        _list([
          _item(
            1,
            isEpic: true,
            title: 'Storage',
            mode: 'auto',
            closed: '2026-11-30 09:00',
          ),
          _item(2, epic: 1, status: 'done', closed: '2026-11-30 09:00'),
          _item(3, isEpic: true, title: 'Other'),
        ], revision: 4),
      );
      shownView.value = TrackerRowsView.archive;
      await tester.pumpAndSettle();
      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      expect(panel.id, 'tracker-epic@archive:1-epic');
      expect(button(words.trackerCloseEpic), findsNothing);
      expect(button(words.trackerAddToEpic), findsNothing);
      expect(button(words.trackerStartEpic), findsNothing);
      await tester.tap(button(words.trackerOpenEpic));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'set_status',
        'number': 1,
        'status': 'open',
        'delivered': false,
      });

      // Deleted elsewhere: its card goes.
      shownView.value = TrackerRowsView.backlog;
      await tester.pumpAndSettle();
      await mouseOver(tester, _key('tracker-epic-head-3-epic'));
      expect(panel.id, 'tracker-epic:3-epic');
      final closed = panel.closed;
      helper.reply(
        'tracker_change',
        _list([_item(2, status: 'review')], revision: 5),
      );
      await tester.runAsync(
        () => shown.book.change(
          _project,
          const TrackerSetMode(number: 2, mode: TrackerMode.auto),
        ),
      );
      await tester.pumpAndSettle();
      expect(panel.closed, closed + 1);
      expect(find.text('Other'), findsNothing);
    });

    testWidgets('an epic closes with its tasks on review, not at work', (
      tester,
    ) async {
      // The owner's word of 2026-11-23: the tasks on review close with it.
      // An epic with no lead stands in the Backlog, whatever its tasks
      // (task 168).
      await pumpRows(tester, [
        _item(1, isEpic: true, title: 'Reviewed'),
        _item(2, epic: 1, status: 'review'),
        _item(3, epic: 1, status: 'done', closed: '2026-11-19 08:00'),
        _item(4, isEpic: true, title: 'At work'),
        _item(5, epic: 4, status: 'review'),
        _item(6, epic: 4, status: 'working'),
      ]);

      RowAction closeOf(String folder) =>
          tester.widget<RowAction>(_key('tracker-card-epic-tick-$folder'));
      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      expect(button(words.trackerCloseEpic), findsOneWidget);
      expect(closeOf('1-epic').onPressed, isNotNull);

      await mouseOver(tester, _key('tracker-epic-head-4-epic'));
      expect(closeOf('4-epic').onPressed, isNull, reason: 'one is at work');
      expect(changes(), isEmpty);
    });

    testWidgets('the disabled epic tick says why', (tester) async {
      await pumpRows(tester, [
        _item(1, isEpic: true),
        _item(2, epic: 1, status: 'working'),
        _item(3, epic: 1),
        _item(4, epic: 1, status: 'review'),
        _item(5, epic: 1, status: 'done', closed: '2026-11-19 08:00'),
        _item(6, epic: 1, status: 'dropped', closed: '2026-11-19 08:00'),
      ]);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      final tick = tester.widget<RowAction>(
        _key('tracker-card-epic-tick-1-epic'),
      );
      expect(tick.onPressed, isNull);
      expect(tick.tooltip, words.trackerEpicCantClose(2));
      expect(words.trackerEpicCantClose(2), "Can't close: 2 tasks in progress");
      expect(words.trackerEpicCantClose(1), "Can't close: 1 task in progress");
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(ru.trackerEpicCantClose(1), 'Нельзя закрыть: 1 задача в работе');
      expect(ru.trackerEpicCantClose(3), 'Нельзя закрыть: 3 задачи в работе');
      expect(ru.trackerEpicCantClose(5), 'Нельзя закрыть: 5 задач в работе');
    });

    testWidgets('an epic with tasks asks whether they go with it', (
      tester,
    ) async {
      final shown = await pumpRows(
        tester,
        [
          _item(1, isEpic: true),
          _item(2, epic: 1),
          _item(3, isEpic: true),
          _item(4, isEpic: true),
          _item(5, isEpic: true),
        ],
        // The list says how many tasks of each epic are archived; no row of
        // the archive is read.
        archive: {
          'version': 'v1',
          'writable': true,
          'epics': {
            '4': {'done': 1, 'dropped': 0},
            '5': {'done': 0, 'dropped': 1},
          },
        },
        archived: const [],
      );
      expect(shown.book.archive(_project)?.rows ?? const [], isEmpty);

      Future<void> ask(int epic) async {
        await mouseOver(tester, _key('tracker-epic-head-$epic-epic'));
        await tester.tap(button(words.trackerDeleteEpic));
        await tester.pumpAndSettle();
      }

      await ask(1);
      expect(shown.panel.closed, 1, reason: 'the card goes before the dialog');
      expect(
        find.text(words.trackerDeleteTitle('epic', 1, 'Epic 1')),
        findsOneWidget,
      );
      expect(find.text(words.trackerDeleteEpicBody('yes')), findsOneWidget);
      expect(_key('tracker-remove-confirm'), findsNothing);
      await tester.tap(_key('tracker-remove-epic-only'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'remove',
        'number': 1,
        'delivered': false,
      });

      await ask(1);
      await tester.tap(_key('tracker-remove-epic-all'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'remove',
        'number': 1,
        'with_tasks': true,
        'delivered': false,
      });

      // An empty epic is only asked about.
      await ask(3);
      expect(find.text(words.trackerDeleteBody('yes')), findsOneWidget);
      expect(_key('tracker-remove-epic-only'), findsNothing);
      await tester.tap(_key('tracker-remove-confirm'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'remove',
        'number': 3,
        'delivered': false,
      });

      // An epic whose tasks are all in the archive asks as one with tasks,
      // done or dropped, by the list's counts.
      for (final epic in [4, 5]) {
        await ask(epic);
        expect(find.text(words.trackerDeleteEpicBody('yes')), findsOneWidget);
        expect(_key('tracker-remove-epic-only'), findsOneWidget);
        await tester.tap(_key('tracker-remove-epic-all'));
        await tester.pumpAndSettle();
        expect(changes().last, {
          'kind': 'remove',
          'number': epic,
          'with_tasks': true,
          'delivered': false,
        });
      }
    });

    /// «▶ в окне» of `docs/records/2026-11-21-tracker-sessions-design.md`.
    group('▶', () {
      // A led epic stands in In progress (task 168).
      setUp(() => rowsView = TrackerRowsView.working);

      testWidgets('of an epic led in the window opens its console', (
        tester,
      ) async {
        final lead = FakeSessionInput();
        final started = <NewSessionStart>[];
        await pumpRows(
          tester,
          [_item(1, isEpic: true, session: 'claude l1')],
          sessions: fakeSessions(inputs: {'claude l1': lead}, started: started),
        );

        await mouseOver(tester, _key('tracker-epic-head-1-epic'));
        expect(find.byTooltip(words.trackerOpenLead('l1')), findsOneWidget);
        await tester.tap(_key('tracker-epic-play-1-epic'));
        await tester.pumpAndSettle();

        expect(lead.opened, 1);
        expect(started, isEmpty, reason: 'no second lead');
      });

      testWidgets('of an epic led outside the window is grey', (tester) async {
        final started = <NewSessionStart>[];
        await pumpRows(tester, [
          _item(1, isEpic: true, session: 'codex t1'),
        ], sessions: fakeSessions(live: {'codex t1'}, started: started));

        await mouseOver(tester, _key('tracker-epic-head-1-epic'));
        expect(find.byTooltip(words.trackerLeadOutside('t1')), findsOneWidget);
        await tester.tap(_key('tracker-epic-play-1-epic'));
        await tester.pumpAndSettle();

        expect(started, isEmpty);
      });

      // Task 277: a lead asleep, its conversation unloaded and Saqlume's,
      // is live and has no console: ▶ wears its sign in the usual colour,
      // names it by its grey row and presses that row, which brings it
      // back and shows it.
      testWidgets("of an epic led by a sleeping session opens the session's "
          'row', (tester) async {
        final opened = <String>[];
        final started = <NewSessionStart>[];
        await pumpRows(
          tester,
          [_item(1, isEpic: true, session: 'claude l1')],
          sessions: fakeSessions(
            asleep: {'claude l1'},
            names: {'claude l1': 'sleeper'},
            rows: {'claude l1': 'job-claude-501-bb0b8993'},
            opened: opened,
            started: started,
          ),
        );

        await mouseOver(tester, _key('tracker-epic-head-1-epic'));
        expect(
          find.byTooltip(words.trackerOpenLead('sleeper')),
          findsOneWidget,
        );
        final mark = tester.widget<AgentMark>(_key('tracker-epic-play-1-epic'));
        expect(mark.sign, trackerHolderSign);
        expect(
          mark.color,
          isNot(
            Theme.of(tester.element(_key('tracker-epic-play-1-epic')))
                .disabledColor,
          ),
        );
        await tester.tap(_key('tracker-epic-play-1-epic'));
        await tester.pumpAndSettle();

        expect(opened, ['job-claude-501-bb0b8993']);
        expect(started, isEmpty, reason: 'no second lead');
      });

      testWidgets("of a task a sleeping session holds opens the session's "
          'row', (tester) async {
        final opened = <String>[];
        await pumpRows(
          tester,
          [_item(5, status: 'working', session: 'codex t1')],
          sessions: fakeSessions(
            asleep: {'codex t1'},
            names: {'codex t1': 'sleeper'},
            rows: {'codex t1': 'thread-codex-501-t1'},
            opened: opened,
          ),
        );

        await mouseOver(tester, find.text('Task 5'));
        expect(
          find.byTooltip(words.trackerOpenHolder('sleeper')),
          findsOneWidget,
        );
        expect(
          tester.widget<AgentMark>(_key('tracker-play-5')).sign,
          trackerHolderSign,
        );
        await tester.tap(_key('tracker-play-5'));
        await tester.pumpAndSettle();
        expect(opened, ['thread-codex-501-t1']);
      });

      testWidgets('of an epic with no live lead starts a session in the '
          'project, and the mode chosen is written first', (tester) async {
        final started = <NewSessionStart>[];
        final shown = await pumpRows(tester, [
          _item(
            1,
            isEpic: true,
            title: 'Icons',
            session: 'claude gone',
            mode: 'auto',
          ),
        ], sessions: fakeSessions(started: started));

        await mouseOver(tester, _key('tracker-epic-head-1-epic'));
        expect(find.byTooltip(words.trackerStartEpic), findsOneWidget);
        await tester.tap(_key('tracker-epic-play-1-epic'));
        await tester.pumpAndSettle();
        expect(
          shown.panel.closed,
          1,
          reason: 'the card goes before the new session\'s dialog',
        );

        final start = started.single as NewSessionForTracker;
        expect(start.folder, _project);
        // «сессиям, работающим над задачей и эпиком давай название
        // имя_проекта#n» (the owner, 2026-11-29).
        expect(start.name, 'app#1');
        expect(start.title, 'Icons');
        expect(start.prompt, words.trackerLeadEpicPrompt(1, 'Icons'));
        expect(start.mode, TrackerMode.auto);
        expect(start.kind, TrackerCycleKind.epic);
        expect(changes(), isEmpty, reason: 'nothing written before the choice');

        final wrote = start.onChosen!(TrackerMode.interactive);
        await tester.pumpAndSettle();
        expect(await wrote, isTrue);
        // Its lead gone, no console types it: the helper is told so.
        expect(changes().single, {
          'kind': 'set_mode',
          'number': 1,
          'mode': 'interactive',
          'delivered': false,
        });
      });

      testWidgets('asks the sessions again when pressed: a lead come since the '
          'build is opened, not given a second', (tester) async {
        final inputs = <String, FakeSessionInput>{};
        final started = <NewSessionStart>[];
        // The open task stands in the Backlog, over In progress here.
        await pumpRows(
          above: [TrackerRowsView.backlog],
          tester,
          [
            _item(1, isEpic: true, session: 'claude l1'),
            _item(5, session: 'codex t5'),
          ],
          sessions: fakeSessions(inputs: inputs, started: started),
        );

        await mouseOver(tester, _key('tracker-epic-head-1-epic'));
        expect(find.byTooltip(words.trackerStartEpic), findsOneWidget);
        final lead = inputs['claude l1'] = FakeSessionInput();
        await tester.tap(_key('tracker-epic-play-1-epic'));
        await tester.pumpAndSettle();
        expect(lead.opened, 1);
        expect(started, isEmpty);

        await mouseOver(tester, find.text('Task 5'));
        final holder = inputs['codex t5'] = FakeSessionInput();
        await tester.tap(_key('tracker-play-5'));
        await tester.pumpAndSettle();
        expect(holder.opened, 1);
        expect(find.text(words.trackerToNewSession), findsNothing);
      });

      testWidgets('of an epic a session was launched for starts no second '
          'until the epic has a holder or a while has passed', (tester) async {
        final started = <NewSessionStart>[];
        // Led, it goes from the Backlog to In progress (task 168).
        await pumpRows(
          above: [TrackerRowsView.backlog],
          tester,
          [_item(1, isEpic: true, title: 'Icons')],
          sessions: fakeSessions(started: started),
        );
        Future<void> press() async {
          await mouseOver(tester, _key('tracker-epic-head-1-epic'));
          await tester.tap(_key('tracker-epic-play-1-epic'));
          await tester.pumpAndSettle();
        }

        await press();
        (started.single as NewSessionForTracker).onLaunched!();
        await mouseOver(tester, _key('tracker-epic-head-1-epic'));
        expect(
          find.byTooltip(words.trackerSessionStarting('epic')),
          findsOneWidget,
        );
        await press();
        expect(started, hasLength(1), reason: 'the first is on its way');

        await tester.pump(TrackerBook.startingFor);
        expect(find.byTooltip(words.trackerStartEpic), findsOneWidget);
        await press();
        expect(started, hasLength(2), reason: 'the first never came');

        // The second takes the epic, and dies: ▶ starts a third.
        final second = started.last as NewSessionForTracker;
        second.onLaunched!();
        await mouseOver(tester, _key('tracker-epic-head-1-epic'));
        expect(
          find.byTooltip(words.trackerSessionStarting('epic')),
          findsOneWidget,
        );
        helper.reply(
          'tracker_change',
          _list([
            _item(1, isEpic: true, title: 'Icons', session: 'claude gone'),
          ], revision: 3),
        );
        await tester.runAsync(() => second.onChosen!(TrackerMode.auto));
        await tester.pumpAndSettle();
        // Led now, the epic went to In progress and its card with the
        // Backlog's row (task 168): the pointer finds it there.
        await mouseOver(tester, _key('tracker-epic-head-1-epic'));
        expect(find.byTooltip(words.trackerStartEpic), findsOneWidget);
        await press();
        expect(started, hasLength(3));
      });
    });

    testWidgets('an epic on its own says so; its ⋯ changes the mode and '
        'releases the session, the lead told', (tester) async {
      final lead = FakeSessionInput();
      // The led one stands in In progress, over the Backlog (task 168).
      final shown = await pumpRows(
        above: [TrackerRowsView.working],
        tester,
        [
          _item(1, isEpic: true, mode: 'auto', session: 'claude l1'),
          _item(2, isEpic: true),
        ],
        sessions: fakeSessions(inputs: {'claude l1': lead}),
      );

      expect(_key('tracker-epic-mode-1-epic'), findsOneWidget);
      expect(
        _key('tracker-epic-mode-2-epic'),
        findsNothing,
        reason: 'the usual look stays',
      );

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      final actions = shown.panel.actions!;
      expect(actions.keepsOpen!(), isFalse);
      expect(button(words.trackerMore), findsOneWidget);
      await tester.tap(_key('tracker-epic-more-1-epic'));
      await tester.pumpAndSettle();
      expect(actions.keepsOpen!(), isTrue, reason: 'its menu is open');
      await mouseAway(tester);
      expect(_card(), findsOneWidget, reason: 'its menu keeps it');
      expect(find.text(words.trackerWorkOnItsOwn), findsNothing);
      await tester.tap(find.text(words.trackerWorkWithMe));
      await tester.pumpAndSettle();
      expect(actions.keepsOpen!(), isFalse);
      expect(changes().last, {
        'kind': 'set_mode',
        'number': 1,
        'mode': 'interactive',
      });

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(_key('tracker-epic-more-1-epic'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.trackerReleaseSession));
      await tester.pumpAndSettle();
      expect(changes().last, {'kind': 'release', 'epic': 1});
      expect(lead.sent, [
        '$trackerToldMark${words.trackerToldMode('epic', 1, 'Epic 1', 'interactive')}',
        '$trackerToldMark${words.trackerToldRelease(1, 'Epic 1')}',
      ]);

      await mouseOver(tester, _key('tracker-epic-head-2-epic'));
      await tester.tap(_key('tracker-epic-more-2-epic'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerWorkOnItsOwn), findsOneWidget);
      expect(
        find.text(words.trackerReleaseSession),
        findsNothing,
        reason: 'no session leads it',
      );
      expect(find.text(words.trackerEndSession), findsNothing);
    });

    testWidgets("an epic's ⋯ ends its lead, where the window can", (
      tester,
    ) async {
      // The owner's word of 2026-11-23: «сделай возможность закрыть сессию
      // из меню эпика».
      final lead = FakeSessionInput(atWork: true);
      final away = FakeSessionInput(canEnd: false);
      // Led, they stand in In progress (task 168).
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        _item(1, isEpic: true, session: 'claude l1'),
        _item(2, isEpic: true, session: 'codex t2'),
      ], sessions: fakeSessions(inputs: {'claude l1': lead, 'codex t2': away}));

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(_key('tracker-epic-more-1-epic'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.trackerEndSession));
      await tester.pumpAndSettle();
      // The helper marks it and tells it to wrap up (task 530).
      expect(lead.ended, 0);
      final asked = helper.requests.lastWhere(
        (request) => request.type == 'tracker_end_session',
      );
      expect(asked.payload['number'], 1);
      expect(asked.payload['action'], 'ask');
      lead.ending = SessionEnding(
        outcome: 'asked',
        at: DateTime(2026, 12, 26, 9),
        item: (
          project: asked.payload['project']! as String,
          kind: 'epic',
          number: 1,
          title: 'Epic 1',
        ),
      );

      // While it wraps up, ⋯ ends it at once.
      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(_key('tracker-epic-more-1-epic'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerEndSession), findsNothing);
      await tester.tap(find.text(words.trackerEndSessionNow));
      await tester.pumpAndSettle();
      expect(lead.ended, 1);

      await mouseOver(tester, _key('tracker-epic-head-2-epic'));
      await tester.tap(_key('tracker-epic-more-2-epic'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerReleaseSession), findsOneWidget);
      expect(
        find.text(words.trackerEndSession),
        findsNothing,
        reason: "a conversation of codex's server no terminal shows",
      );
    });
  });

  // «добавить задачам теги. при нажатии на тег, показывать все задачи по
  // этому тегу» (task 30 of the tracker, 2026-11-30).
  group('tags', () {
    final items = [
      _item(1, isEpic: true, title: 'Storage'),
      _item(2, epic: 1, tags: ['ui', 'db']),
      _item(3, epic: 1),
      _item(4, tags: ['UI']),
      _item(5, status: 'done', closed: '2026-11-20 10:00', tags: ['ui']),
      _item(6, tags: ['db']),
    ];

    testWidgets('a task shows its tags under its title', (tester) async {
      await pumpRows(tester, items);
      expect(_key('tracker-tags-2'), findsOneWidget);
      // Task 5 is closed: it stands in the Archive, not in the Backlog
      // (task 125).
      expect(find.text('#ui'), findsOneWidget);
      expect(find.text('#UI'), findsOneWidget);
      expect(find.text('#db'), findsNWidgets(2));
      expect(_key('tracker-tags-3'), findsNothing);
      expect(
        tester.getTopLeft(_key('tracker-tags-2')).dy,
        greaterThan(tester.getTopLeft(find.text('Task 2')).dy),
      );
    });

    // A deferred task of an epic stands with it in the Backlog (task 168):
    // its tag narrows the Backlog's filter, where it stands, not the
    // Deferred's its status would name.
    testWidgets("a tag narrows the filter of the block the row stands in", (
      tester,
    ) async {
      final shown = await pumpRows(tester, [
        _item(1, isEpic: true, title: 'Storage'),
        _item(2, epic: 1, status: 'deferred', tags: ['ui']),
        _item(3, epic: 1, tags: ['db']),
      ]);
      await tester.tap(_key('tracker-tag-2-ui'));
      await tester.pumpAndSettle();
      expect(shown.book.tags(_project), {'ui'});
      expect(shown.book.tags(_project, shelf: TrackerShelf.deferred), isEmpty);
      expect(find.text('Task 2'), findsOneWidget);
      expect(find.text('Task 3'), findsNothing, reason: 'narrowed');
    });

    // A closed task of an epic not closed stands in the Archive too
    // (task 136): its tag there narrows the Archive, not its epic's block.
    testWidgets('a tag in the Archive narrows the Archive, whoever holds the '
        'task besides', (tester) async {
      rowsView = TrackerRowsView.archive;
      final shown = await pumpRows(tester, [
        _item(1, isEpic: true, title: 'Storage'),
        _item(
          2,
          epic: 1,
          status: 'done',
          closed: '2026-12-02T10:00:00+05:00',
          tags: ['ui'],
        ),
        _item(3, status: 'done', closed: '2026-12-01T10:00:00+05:00'),
      ]);
      expect(find.text('Task 2'), findsOneWidget);
      await tester.tap(_key('tracker-tag-2-ui'));
      await tester.pumpAndSettle();
      expect(shown.book.tags(_project, shelf: TrackerShelf.archive), {'ui'});
      expect(shown.book.tags(_project), isEmpty, reason: 'not the Backlog\'s');
      expect(find.text('Task 3'), findsNothing, reason: 'narrowed');
    });

    // «по номеру: эпик отдельно, его задачи отдельно, ровно по своим
    // номерам» (the owner, task 136): by number a closed epic's heading is a
    // row of no section, with no fold.
    testWidgets('by number the Archive has no sections and nothing folds', (
      tester,
    ) async {
      rowsView = TrackerRowsView.archive;
      await pumpRows(tester, [
        _item(
          1,
          isEpic: true,
          title: 'Storage',
          closed: '2026-12-02T10:00:00+05:00',
        ),
        _item(2, epic: 1, status: 'done', closed: '2026-12-01T10:00:00+05:00'),
      ]);
      expect(_key('tracker-fold-1-epic'), findsOneWidget);
      expect(_key('tracker-epic-1-epic'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Storage')).dy,
        lessThan(tester.getTopLeft(find.text('Task 2')).dy),
        reason: 'by the time closed, a section',
      );

      window.setTrackerArchiveByNumber(_project, true);
      await tester.pumpAndSettle();
      expect(_key('tracker-fold-1-epic'), findsNothing);
      expect(_key('tracker-epic-1-epic'), findsNothing, reason: 'no section');
      expect(
        tester.getTopLeft(find.text('Task 2')).dy,
        lessThan(tester.getTopLeft(find.text('Storage')).dy),
        reason: 'the greater number first',
      );
    });

    // Task 82: a press on a tag ticks only it in the block's filter; the
    // rows that have it stay in their places.
    testWidgets('a press on a tag ticks only it, the rows keep their places', (
      tester,
    ) async {
      final shown = await pumpRows(tester, items);
      await tester.tap(_key('tracker-tag-2-ui'));
      await tester.pumpAndSettle();
      expect(shown.opened, isEmpty, reason: 'the tag is not the row');
      expect(shown.book.tags(_project), {'ui'});
      expect(find.text('Task 4'), findsOneWidget, reason: 'whatever the case');
      expect(
        find.descendant(
          of: _key('tracker-epic-1-epic'),
          matching: find.text('Task 2'),
        ),
        findsOneWidget,
        reason: 'in its section',
      );
      for (final hidden in ['Task 3', 'Task 6', 'Task 5']) {
        expect(find.text(hidden), findsNothing, reason: hidden);
      }
      expect(
        tester.getTopLeft(find.text('Storage')).dy,
        lessThan(tester.getTopLeft(find.text('Task 4')).dy),
        reason: 'by number (task 125)',
      );
      await tester.tap(find.text('Task 4'));
      await tester.pumpAndSettle();
      expect(shown.opened, [4]);

      await tester.tap(_key('tracker-tag-4-UI'));
      await tester.pumpAndSettle();
      expect(
        shown.book.tags(_project),
        isEmpty,
        reason: 'the only one ticked, whatever the case',
      );
      expect(find.text('Task 3'), findsOneWidget);
      expect(find.text('Task 6'), findsOneWidget);

      await tester.tap(_key('tracker-tag-2-db'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-tag-2-ui'));
      await tester.pumpAndSettle();
      expect(shown.book.tags(_project), {'ui'}, reason: 'only that one');
    });

    testWidgets('narrowed, an open task of its own keeps ▶ in its card', (
      tester,
    ) async {
      final shown = await pumpRows(tester, items, sessions: fakeSessions());
      shown.book.setTags(_project, {'db'});
      await tester.pumpAndSettle();
      await mouseOver(tester, find.text('Task 6'));
      expect(_key('tracker-play-6'), findsOneWidget);
    });

    testWidgets('many long tags stand in two lines, the card in reach', (
      tester,
    ) async {
      final many = [for (var i = 10; i < 30; i++) '${'a' * 38}$i'];
      await pumpRows(tester, [_item(6, tags: many), _item(7)]);
      final line = tester.getSize(find.text('#${many.first}')).height;
      expect(
        tester.getSize(_key('tracker-tags-6')).height,
        lessThanOrEqualTo(2 * line + 1.5),
      );
    });

    testWidgets("the card says the task's tags, a press narrows the rows", (
      tester,
    ) async {
      final shown = await pumpRows(tester, items);
      await mouseOver(tester, find.text('Task 6'));
      expect(_key('tracker-card-tags'), findsOneWidget);
      await tester.tap(_key('tracker-card-tag-db'));
      await tester.pumpAndSettle();
      expect(shown.book.tags(_project), {'db'});
      expect(find.text('Task 4'), findsNothing);
      expect(find.text('Task 6'), findsOneWidget);
    });
  });

  // The fields of a type (task 425): the values of the important
  // fields under the title, over the tags.
  group('fields', () {
    // Tuesday, 22 December 2026, the sheet's today.
    final today = DateTime(2026, 12, 22, 9);
    final workflow = <String, Object?>{
      ..._workflow,
      'types': [
        trackerTypeJson(
          'post',
          name: 'Post',
          stages: ['design', 'build', 'acceptance'],
          fields: [
            trackerFieldJson('day', 'date', name: 'Day out', important: true),
            trackerFieldJson('time', 'text', name: 'Hour'),
            trackerFieldJson(
              'channels',
              'choices',
              name: 'Channels',
              options: ['ru', 'en', 'linkedin'],
              names: {'linkedin': 'LinkedIn'},
              important: true,
            ),
          ],
        ),
        trackerTypeJson('feature', stages: ['design', 'build', 'acceptance']),
      ],
      'default_type': 'feature',
    };
    final post = {'day': '2026-12-23', 'channels': 'ru, en, linkedin'};
    String said(WidgetTester tester, String key) =>
        tester.widget<Text>(_key(key)).textSpan!.toPlainText();

    testWidgets('a post row shows day and channels under its title', (
      tester,
    ) async {
      await withClock(Clock.fixed(today), () async {
        await pumpRows(tester, [
          _item(2, type: 'post', fields: post),
          _item(3, type: 'post', fields: {'day': '2027-01-02'}),
          _item(4, type: 'post', fields: {'day': '23.12', 'channels': 'ru'}),
        ], workflow: workflow);
        expect(
          said(tester, 'tracker-fields-2'),
          'Wed 23.12 · ru, en, LinkedIn',
        );
        expect(said(tester, 'tracker-fields-3'), 'Sat 02.01.2027');
        expect(
          tester.getTopLeft(_key('tracker-fields-2')).dy,
          greaterThan(tester.getTopLeft(find.text('Task 2')).dy),
        );
        // A value that does not do: as written, after a warning.
        expect(said(tester, 'tracker-fields-4'), contains('23.12 · ru'));
        expect(
          find.descendant(
            of: _key('tracker-fields-4'),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is AgentMark && widget.sign == AgentSign.warning,
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('tracker-fields-2'),
            matching: find.byType(AgentMark),
          ),
          findsNothing,
        );
      });
    });

    // Task 492: a number of a row opens its page and not the task; the
    // words beside it are the row's. An epic has fields of its own.
    testWidgets('a number of a row opens its page, the rest the task', (
      tester,
    ) async {
      final linked = {
        ...workflow,
        'types': [
          trackerTypeJson(
            'feature',
            stages: ['design', 'build', 'acceptance'],
            fields: [
              trackerFieldJson(
                'mr',
                'text',
                important: true,
                links: {
                  '!{n}': 'https://git.example/app/{n}',
                  'api!{n}': 'https://git.example/api/{n}',
                },
              ),
            ],
          ),
        ],
        'epic_fields': [
          trackerFieldJson(
            'tickets',
            'text',
            important: true,
            links: {'TT-{n}': 'https://jira.example/TT-{n}'},
          ),
        ],
      };
      final pages = <Uri>[];
      final (:opened, book: _, added: _, panel: _, cards: _) = await pumpRows(
        tester,
        [
          _item(1, isEpic: true, fields: {'tickets': 'TT-3365'}),
          _item(2, epic: 1, fields: {'mr': '!2409, api!3362'}),
          // Task 638: an address a link of the field makes is its number.
          _item(
            3,
            epic: 1,
            fields: {'mr': 'https://git.example/app/2522 https://t.me/x/1'},
          ),
        ],
        workflow: linked,
        onAddress: pages.add,
      );
      expect(said(tester, 'tracker-fields-3'), '!2522 https://t.me/x/1');
      await tester.tapOnText(find.textRange.ofSubstring('!2522'));
      expect(pages, [Uri.parse('https://git.example/app/2522')]);
      pages.clear();
      expect(said(tester, 'tracker-fields-1'), 'TT-3365');
      expect(said(tester, 'tracker-fields-2'), '!2409, api!3362');
      await tester.tapOnText(find.textRange.ofSubstring('api!3362'));
      await tester.tapOnText(find.textRange.ofSubstring('TT-3365'));
      await tester.pumpAndSettle();
      expect(pages, [
        Uri.parse('https://git.example/api/3362'),
        Uri.parse('https://jira.example/TT-3365'),
      ]);
      expect(opened, isEmpty);
      await tester.tapOnText(find.textRange.ofSubstring(', '));
      await tester.pumpAndSettle();
      expect(opened, [2]);
      expect(pages, hasLength(2));
    });

    // Task 596: «можем ли мы подсвечивать найденный отрывок?».
    for (final (view, status) in [
      (TrackerRowsView.backlog, 'open'),
      (TrackerRowsView.deferred, 'deferred'),
      (TrackerRowsView.working, 'working'),
      (TrackerRowsView.archive, 'done'),
    ]) {
      testWidgets('the search of ${view.name} lights what it found', (
        tester,
      ) async {
        rowsView = view;
        final archive = view == TrackerRowsView.archive;
        final (:book, opened: _, added: _, :panel, cards: _) = await pumpRows(
          tester,
          [
            if (!archive) ...[
              _item(2, title: 'Courier 41', type: 'post', status: status),
              _item(
                41,
                title: 'Plain',
                type: 'post',
                status: status,
                fields: {'channels': 'linkedin', 'day': 'by courier'},
              ),
            ],
          ],
          workflow: workflow,
          archive: archive ? _archive : null,
          archived: [
            if (archive) ...[
              _archived(2, title: 'Courier 41', type: 'post'),
              _archived(
                41,
                title: 'Plain',
                type: 'post',
                fields: {'channels': 'linkedin', 'day': 'by courier'},
              ),
            ],
          ],
        );
        await tester.pumpAndSettle();
        expect(foundWords(tester), isEmpty);
        Future<List<String>> found(String typed) async {
          book.setSearch(_project, typed, shelf: view.shelf!);
          await tester.pumpAndSettle();
          return foundWords(tester)..sort();
        }

        expect(await found('courier'), ['Courier', 'courier']);
        expect(await found('41'), ['#41']);
        expect(await found('LINK'), hasLength(1), reason: 'a field');
        if (!archive) {
          await mouseOver(tester, find.textContaining('Plain').first);
          await tester.pumpAndSettle();
          expect(panel.card, isNotNull);
          expect(foundWords(tester), hasLength(1), reason: 'not on the card');
        }
        expect(await found(''), isEmpty);
      });
    }

    // Task 599: «сколько человек выбрал, столько пусть и видит».
    testWidgets('important fields past one line go on on the next', (
      tester,
    ) async {
      final names = [for (var i = 0; i < 6; i++) 'field$i'];
      await pumpRows(
        tester,
        [
          _item(2, fields: {'field0': 'a value long enough'}),
          _item(
            3,
            fields: {for (final name in names) name: 'a value long enough'},
          ),
        ],
        workflow: {
          ...workflow,
          'types': [
            trackerTypeJson(
              'feature',
              fields: [
                for (final name in names)
                  trackerFieldJson(name, 'text', important: true),
              ],
            ),
          ],
        },
      );
      final line = tester.getSize(_key('tracker-fields-2')).height;
      expect(
        tester.getSize(_key('tracker-fields-3')).height,
        greaterThanOrEqualTo(2 * line),
      );
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.descendant(
                of: _key('tracker-fields-3'),
                matching: find.byType(RichText),
              ),
            )
            .didExceedMaxLines,
        isFalse,
      );
    });

    testWidgets('the field line stands above the tags', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpRows(tester, [
          _item(2, type: 'post', fields: post, tags: ['ui']),
        ], workflow: workflow);
        expect(
          tester.getBottomLeft(_key('tracker-fields-2')).dy,
          lessThanOrEqualTo(tester.getTopLeft(_key('tracker-tags-2')).dy),
        );
      });
    });

    testWidgets('a field not important stays out of the row', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpRows(tester, [
          _item(
            2,
            type: 'post',
            fields: {'day': '2026-12-23', 'time': '10:00'},
          ),
          _item(3, type: 'post', fields: {'time': '10:00'}),
          // A value of a field its type has not stays unseen.
          _item(4, type: 'feature', fields: {'day': '2026-12-23'}),
        ], workflow: workflow);
        expect(said(tester, 'tracker-fields-2'), 'Wed 23.12');
        expect(find.textContaining('10:00'), findsNothing);
        expect(_key('tracker-fields-3'), findsNothing);
        expect(_key('tracker-fields-4'), findsNothing);
      });
    });

    testWidgets('a row without field values is as before', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpRows(tester, [
          _item(2, type: 'post'),
          _item(3, type: 'feature'),
          _item(4, type: 'post', fields: post),
        ], workflow: workflow);
        expect(_key('tracker-fields-2'), findsNothing);
        expect(
          tester.getSize(_key('tracker-row-2-task')).height,
          tester.getSize(_key('tracker-row-3-task')).height,
        );
        expect(
          tester.getSize(_key('tracker-row-4-task')).height,
          greaterThan(tester.getSize(_key('tracker-row-3-task')).height),
          reason: 'a line taller with values',
        );
      });
    });

    testWidgets('an archived row shows its fields', (tester) async {
      rowsView = TrackerRowsView.archive;
      await withClock(Clock.fixed(today), () async {
        await pumpRows(
          tester,
          const [],
          workflow: workflow,
          archive: _archive,
          archived: [
            _archived(6, type: 'post', tags: ['ui'], fields: post),
            _archived(7, type: 'post'),
          ],
        );
        expect(
          said(tester, 'tracker-fields-6'),
          'Wed 23.12 · ru, en, LinkedIn',
        );
        expect(
          tester.getBottomLeft(_key('tracker-fields-6')).dy,
          lessThanOrEqualTo(tester.getTopLeft(_key('tracker-tags-6')).dy),
        );
        expect(_key('tracker-fields-7'), findsNothing);
      });
    });

    // Task 599: on the next line, not cut, as many fields as are important.
    testWidgets('a narrow row wraps the fields', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpRows(
          tester,
          [_item(2, type: 'post', fields: post)],
          workflow: workflow,
          width: 120,
        );
        expect(tester.takeException(), isNull);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: _key('tracker-fields-2'),
            matching: find.byType(RichText),
          ),
        );
        expect(
          paragraph.didExceedMaxLines,
          isFalse,
          reason: 'wrapped, not cut',
        );
      });
    });
  });

  group('stages', () {
    Finder inPill(String key, String text) =>
        find.descendant(of: _key(key), matching: find.text(text));

    // The owner's word 2026-12-09: «убери полоску у ждущих задач, она без
    // толку». Task 135 gave a waiting row a bar of its stages; it went.
    testWidgets('a waiting task carries no bar of its stages', (tester) async {
      await pumpRows(tester, [
        _item(
          4,
          status: 'waiting',
          waits: [6],
          stage: 'build',
          entered: const ['design', 'build'],
        ),
        _item(6),
        _item(7, status: 'waiting', waits: [6], marked: true),
      ], workflow: _workflow);

      expect(_key('tracker-stage-4'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('1/3'), findsNothing);
      expect(find.text('0/3'), findsNothing);
    });

    // Task 390: the review the app runs says itself in a word under the
    // stages; nobody left to run it calls the owner, a written result says
    // nothing.
    testWidgets('a task says the review the app runs of it under its '
        'stages', (tester) async {
      rowsView = TrackerRowsView.working;
      Map<String, Object?> reviewing(int number, Map<String, Object?> run) => {
        ..._item(
          number,
          status: 'working',
          stage: 'review',
          entered: const ['design', 'build', 'review'],
        ),
        'review_run': {
          'id': 'r$number',
          'stage': 'review',
          'brief': 2,
          'since': '2026-12-17T15:40:00+05:00',
          ...run,
        },
      };
      await pumpRows(tester, [
        reviewing(4, {
          'phase': 'reviewer',
          'agent': {'vendor': 'codex'},
        }),
        reviewing(5, {
          'phase': 'waiting',
          'out': [
            {
              'agent': {'vendor': 'codex'},
              'why': 'login',
            },
          ],
        }),
        reviewing(6, {'phase': 'stopped'}),
        reviewing(7, {'phase': 'judged'}),
        reviewing(8, {'phase': 'judged', 'unheard': true}),
      ], workflow: _workflow);

      final words = lookupAppLocalizations(const Locale('en'));
      Text line(int number) =>
          tester.widget<Text>(_key('tracker-review-row-$number'));
      expect(line(4).data, words.trackerReviewRowGoes('codex'));
      expect(line(5).data, words.trackerReviewRowNobody);
      expect(line(6).data, words.trackerReviewRowStopped);
      expect(_key('tracker-review-row-7'), findsNothing);
      expect(line(8).data, words.trackerReviewRowUnheard);
      final error = Theme.of(tester.element(_key('tracker-review-row-5')))
          .colorScheme
          .error;
      expect(line(5).style?.color, error);
      expect(line(4).style?.color, isNot(error));
    });

    testWidgets('a task says its stage under its title, and its card accepts '
        'the stage the row says, with the wait the row says', (tester) async {
      // Tasks under way stand in In progress (task 125).
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        _item(
          4,
          title: 'Login',
          status: 'review',
          stage: 'design',
          entered: const ['design'],
          marked: true,
          waitSince: 5,
        ),
        _item(5, title: 'Old one', status: 'working'),
      ], workflow: _workflow);

      // The pill says the status alone, and the stage stands under the
      // title, alone while nobody holds the task: «строка статуса в панели
      // трекера иногда слишком длинная, не вмещается в строку» (the owner,
      // 2026-12-02).
      expect(
        find.descendant(
          of: _key('tracker-pill-4'),
          matching: find.textContaining(' · '),
        ),
        findsNothing,
      );
      expect(stageNow(tester, 'tracker-stage-4'), 'Design');
      expect(
        tester.getTopLeft(_key('tracker-stage-4')).dy,
        greaterThan(tester.getBottomLeft(find.text('Login')).dy - 0.5),
      );
      expect(
        _key('tracker-stage-5'),
        findsNothing,
        reason: 'a task from before the stages says no stage',
      );

      await mouseOver(tester, find.text('Login'));
      expect(_key('tracker-card-stage-accept'), findsNothing);
      await tester.tap(_key('tracker-card-stage-accept-stage'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'accept_stage',
        'number': 4,
        'stage': 'design',
        'since': 5,
      });

      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-stage-return'));
      await tester.pumpAndSettle();
      await mouseAway(tester);
      expect(_card(), findsOneWidget, reason: 'its menu keeps it');
      expect(find.text('Build'), findsNothing, reason: 'not yet entered');
      await tester.tap(find.text('Design').last);
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'return_to_stage',
        'number': 4,
        'stage': 'design',
      });

      await mouseOver(tester, find.text('Old one'));
      expect(_key('tracker-card-stage-return'), findsNothing);
    });

    testWidgets('closing a task off its last stage asks first', (tester) async {
      // Tasks under way stand in In progress (task 125).
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        _item(
          4,
          title: 'Login',
          status: 'review',
          stage: 'build',
          entered: const ['design', 'build'],
          marked: true,
          waitSince: 5,
        ),
        _item(
          6,
          title: 'Last',
          status: 'review',
          stage: 'acceptance',
          entered: const ['design', 'build', 'acceptance'],
          marked: true,
          waitSince: 2,
        ),
      ], workflow: _workflow);

      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-status-done'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerCloseAtStage('Build')), findsOneWidget);
      await tester.tap(find.text(words.stopCancel));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty, reason: 'asked, not sent');

      await mouseOver(tester, find.text('Last'));
      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-status-done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.trackerClose));
      await tester.pumpAndSettle();
      expect(changes().last['kind'], 'set_status');
      expect(changes().last['number'], 4);
      expect(changes().last['status'], 'done');

      await mouseOver(tester, find.text('Last'));
      await tester.tap(_key('tracker-card-status-done'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing, reason: 'at its last');
      expect(changes().last['number'], 6);
    });

    testWidgets('closing an epic names its tasks off their last stage and '
        'sends what it named', (tester) async {
      // An epic with no lead stands in the Backlog, whatever its tasks
      // (task 168).
      await pumpRows(tester, [
        _item(1, isEpic: true, title: 'Storage'),
        _item(
          2,
          epic: 1,
          title: 'Design it',
          status: 'review',
          stage: 'design',
          entered: const ['design'],
          marked: true,
          waitSince: 1,
        ),
        _item(
          3,
          epic: 1,
          title: 'Accept it',
          status: 'review',
          stage: 'acceptance',
          entered: const ['design', 'build', 'acceptance'],
          marked: true,
          waitSince: 1,
        ),
      ], workflow: _workflow);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(button(words.trackerCloseEpic));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerCloseEpicOffLast), findsOneWidget);
      expect(find.text('#2 Design it · Design'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.textContaining('Accept it'),
        ),
        findsNothing,
        reason: 'at its last stage',
      );
      await tester.tap(find.text(words.stopCancel));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(button(words.trackerCloseEpic));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.trackerClose));
      await tester.pumpAndSettle();
      final sent = changes().last;
      expect(sent['kind'], 'set_status');
      expect(sent['number'], 1);
      expect(sent['status'], 'done');
      // The desk holds the press to every task of the epic on review.
      expect(sent['seen'], [2, 3]);
    });

    // A task that reached a gate after the list was drawn must not close
    // with the epic unasked: the press says what the window saw, and the
    // desk compares it with what is on review now.
    testWidgets('an epic with every task at its last closes with no question, '
        'and still says the tasks on review it saw', (tester) async {
      // An epic with no lead stands in the Backlog, whatever its tasks
      // (task 168).
      await pumpRows(tester, [
        _item(1, isEpic: true, title: 'Storage'),
        _item(
          3,
          epic: 1,
          status: 'review',
          stage: 'acceptance',
          marked: true,
          waitSince: 1,
        ),
        _item(4, epic: 1, status: 'done', closed: '2026-12-01 10:00'),
        _item(6, isEpic: true, title: 'Empty'),
      ], workflow: _workflow);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(button(words.trackerCloseEpic));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(changes().last['status'], 'done');
      expect(changes().last['seen'], [3]);

      rowsView = TrackerRowsView.backlog;
      await pumpRows(tester, [
        _item(6, isEpic: true, title: 'Empty'),
      ], workflow: _workflow);
      await mouseOver(tester, _key('tracker-epic-head-6-epic'));
      await tester.tap(button(words.trackerCloseEpic));
      await tester.pumpAndSettle();
      expect(changes().last['number'], 6);
      expect(changes().last['seen'], isEmpty, reason: 'none, said so');
    });

    // A helper that says no workflow is from before `seen`, and its strict
    // route refuses a key it does not know.
    testWidgets('an epic of a list with no workflow closes with no seen', (
      tester,
    ) async {
      // An epic with no lead stands in the Backlog, whatever its tasks
      // (task 168).
      await pumpRows(tester, [
        _item(1, isEpic: true, title: 'Storage'),
        _item(3, epic: 1, status: 'review'),
      ]);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(button(words.trackerCloseEpic));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'set_status',
        'number': 1,
        'status': 'done',
        'delivered': false,
      });
    });

    testWidgets('closing a task at work off its last stage says both in one '
        'question', (tester) async {
      // Tasks under way stand in In progress (task 125).
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        _item(
          4,
          title: 'Login',
          status: 'working',
          stage: 'build',
          entered: const ['design', 'build'],
          marked: true,
        ),
      ], workflow: _workflow);

      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-status-done'));
      await tester.pumpAndSettle();
      expect(
        find.text(words.trackerCloseAtStageUnderWay('Build')),
        findsOneWidget,
      );
      expect(find.byType(Dialog), findsOneWidget, reason: 'one question');
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(
        ru.trackerCloseAtStageUnderWay('Сборка'),
        'Задача на этапе «Сборка», и над ней работает сессия. '
        'Всё равно закрыть?',
      );
      await tester.tap(find.text(words.trackerClose));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing, reason: 'asked once');
      expect(changes().last['status'], 'done');
    });

    testWidgets('a task accepted on its last stage while the session that '
        'heard it lives says accepted in the colour of work; with it gone it '
        'waits for the owner again', (tester) async {
      Map<String, Object?> accepted(
        int number,
        String session, {
        String? heard,
      }) => _item(
        number,
        title: 'Login $number',
        status: 'review',
        stage: 'acceptance',
        entered: const ['build', 'acceptance'],
        accepted: 'acceptance',
        marked: true,
        waitSince: 9,
        session: session,
        heard: heard,
      );
      // Tasks under way stand in In progress (task 125).
      rowsView = TrackerRowsView.working;
      await pumpRows(
        tester,
        [
          accepted(4, 'claude abc'),
          accepted(5, 'claude gone'),
          // The holder gone, the epic's live lead heard it (review of
          // N1/N2): accepted, where every press told the lead again.
          accepted(6, 'claude gone', heard: 'claude lead'),
          // The lead heard it and is gone too: the owner's turn again.
          accepted(7, 'claude abc', heard: 'claude gone'),
        ],
        sessions: fakeSessions(live: const {'claude abc', 'claude lead'}),
        workflow: _workflow,
      );
      final pill = _key('tracker-pill-4');
      final brightness = Theme.of(tester.element(pill)).brightness;
      final said = tester.widget<TrackerPill>(pill);
      expect(said.words, words.trackerAcceptedPill);
      expect(said.colour, markMoving(brightness));
      // The title gives way to the pill's own words, not to «review».
      expect(
        tester.getSize(pill).width,
        moreOrLessEquals(
          trackerPillWidth(tester.element(pill), words.trackerAcceptedPill),
          epsilon: 0.5,
        ),
      );
      final waits = tester.widget<TrackerPill>(_key('tracker-pill-5'));
      expect(waits.words, words.trackerStatusPill('review'));
      expect(waits.colour, markCalling(brightness));
      final heard = tester.widget<TrackerPill>(_key('tracker-pill-6'));
      expect(heard.words, words.trackerAcceptedPill);
      expect(heard.colour, markMoving(brightness));
      final again = tester.widget<TrackerPill>(_key('tracker-pill-7'));
      expect(again.words, words.trackerStatusPill('review'));
      expect(again.colour, markCalling(brightness));
    });

    testWidgets('the stages stand under the title with no holder, the pill '
        'leaves the title its line', (tester) async {
      const title = 'Stricter approval check: the task number and the quote';
      // The task under way stands in In progress (task 125), over the
      // Backlog, which has the epic.
      await pumpRows(
        tester,
        [
          _item(
            4,
            title: title,
            status: 'review',
            stage: 'build',
            entered: const ['build'],
            marked: true,
            session: 'claude abc',
          ),
          _item(
            1,
            isEpic: true,
            title: 'Storage',
            stage: 'plan',
            entered: const ['plan'],
            marked: true,
            session: 'claude lead',
            mode: 'auto',
          ),
        ],
        workflow: _workflow,
        above: [TrackerRowsView.working],
      );

      expect(stageNow(tester, 'tracker-stage-4'), 'Build');
      // The holder is in the card alone (task 245).
      expect(_key('tracker-holder-4'), findsNothing);
      // As wide as its status: the title's words have the rest of the line.
      final pill = _key('tracker-pill-4');
      expect(
        tester.getSize(pill).width,
        moreOrLessEquals(
          trackerPillWidth(
            tester.element(pill),
            words.trackerStatusPill('review'),
          ),
          epsilon: 0.5,
        ),
      );
      final first = find.textContaining('Stricter');
      expect(first, findsOneWidget);
      expect(
        tester.getTopLeft(first).dy,
        moreOrLessEquals(tester.getTopLeft(pill).dy - 1, epsilon: 2),
      );

      // An epic's stages, before «on its own»; its lead is in its card.
      expect(stageNow(tester, 'tracker-epic-stage-1'), 'Plan');
      expect(_key('tracker-holder-1'), findsNothing);
      expect(
        tester.getTopLeft(_key('tracker-epic-stage-1')).dx,
        lessThan(tester.getTopLeft(_key('tracker-epic-mode-1-epic')).dx),
      );
    });

    // «можно будет полностью разместить все этапы в сжатом виде как сейчас
    // в "Компактно"» (the owner, task 245): every stage of the cycle a cell;
    // why one was skipped is read once the pointer comes over the cells,
    // not for every row the list builds.
    testWidgets('a row says its stages as cells and reads why one was '
        'skipped once pointed at', (tester) async {
      helper.reply('tracker_task', {
        'item': _item(
          4,
          stage: 'build',
          entered: const ['build'],
          skipped: const ['design'],
          marked: true,
        ),
        'request': '',
        'conversation': <Object?>[],
        'skip_reasons': {'design': 'nothing to design'},
      });
      await pumpRows(tester, [
        _item(
          4,
          title: 'Login',
          stage: 'build',
          entered: const ['build'],
          skipped: const ['design'],
          marked: true,
        ),
      ], workflow: _workflow);
      int reads() => helper.requests
          .where((request) => request.type == 'tracker_task')
          .length;

      for (final stage in ['design', 'build', 'acceptance']) {
        expect(_key('tracker-stage-4-$stage'), findsOneWidget, reason: stage);
      }
      expect(stageNow(tester, 'tracker-stage-4'), 'Build');
      expect(
        tester.getTopLeft(_key('tracker-stage-4')).dy,
        greaterThan(tester.getBottomLeft(find.text('Login')).dy - 0.5),
        reason: 'under the title',
      );
      expect(reads(), 0, reason: 'not read before the pointer comes');

      await mouseOver(tester, _key('tracker-stage-4'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(reads(), 1);
      final tip = find.descendant(
        of: _key('tracker-stage-4'),
        matching: find.byTooltip(
          'Design · ${words.trackerStageSkippedTip('nothing to design')}',
        ),
      );
      expect(tip, findsOneWidget);

      await mouseOver(tester, _key('tracker-stage-4'));
      expect(reads(), 1, reason: 'read once');
    });

    // The review of task 245, finding 3: a stage gone from the cycle, as
    // when the workflow or the task's kind changed, has no cell; the row
    // names it as the tracker keeps it, not nothing.
    testWidgets('a row names a stage gone from its cycle', (tester) async {
      await pumpRows(tester, [
        _item(
          4,
          title: 'Login',
          stage: 'old-build',
          entered: const ['design', 'old-build'],
          marked: true,
        ),
      ], workflow: _workflow);
      expect(tester.widget<Text>(_key('tracker-stage-4')).data, 'old-build');
      expect(_key('tracker-stage-4-design'), findsNothing, reason: 'no cells');
    });

    // The review of task 245, finding 4: the cells measured without the
    // gap before the name overflowed the line by a few points just past
    // the width they fit. A long cycle on every width round there.
    testWidgets('the cells of a long cycle fit every width of the panel', (
      tester,
    ) async {
      final stages = [
        for (var at = 0; at < 18; at++)
          {'id': 's$at', 'name': 'Stage $at', 'gate': false},
      ];
      final workflow = {
        ..._workflow,
        'cycles': {
          ...(_workflow['cycles']! as Map<String, Object?>),
          'task': stages,
        },
      };
      for (var width = 200.0; width <= 260; width += 1) {
        await pumpRows(
          tester,
          [
            _item(
              4,
              title: 'Login',
              stage: 's9',
              entered: [for (var at = 0; at <= 9; at++) 's$at'],
              marked: true,
            ),
          ],
          workflow: workflow,
          width: width,
        );
        expect(tester.takeException(), isNull, reason: 'at $width');
      }
    });

    // A project's workflow names its stages as it likes: a long name is cut
    // after the cells, as it was on the pill, and never runs past the line.
    testWidgets('a long stage name keeps to its line', (tester) async {
      const long = 'Approval by the customer and the lawyers of both sides';
      final workflow = {
        ..._workflow,
        'cycles': {
          'task': [
            {'id': 'approval', 'name': long, 'gate': true},
          ],
          'epic': [
            {'id': 'approval', 'name': long, 'gate': true},
          ],
        },
      };
      // The led epic stands in In progress, over the Backlog (task 168).
      await pumpRows(
        above: [TrackerRowsView.working],
        tester,
        [
          _item(
            4,
            title: 'Login',
            stage: 'approval',
            entered: const ['approval'],
            marked: true,
            session: 'claude abc',
          ),
          _item(
            5,
            title: 'Logout',
            stage: 'approval',
            entered: const ['approval'],
            marked: true,
            mode: 'auto',
          ),
          _item(
            1,
            isEpic: true,
            title: 'Storage',
            stage: 'approval',
            entered: const ['approval'],
            marked: true,
            session: 'claude lead',
            mode: 'auto',
          ),
        ],
        workflow: workflow,
        width: 240,
      );

      expect(tester.takeException(), isNull);
      for (final key in [
        'tracker-stage-4',
        'tracker-stage-5',
        'tracker-task-mode-5',
        'tracker-epic-stage-1',
        'tracker-epic-mode-1-epic',
      ]) {
        expect(
          tester.getRect(_key(key)).right,
          lessThanOrEqualTo(240 + 0.5),
          reason: key,
        );
      }
      // The stage now is cut, the cells before it whole (task 245).
      expect(
        tester.widget<Text>(_key('tracker-stage-4-now')).overflow,
        TextOverflow.ellipsis,
      );
    });

    // Task 78's trial, 2026-12-04: on the panel «Провер… сама» stood cut with
    // room left after «сама»; the stage and the mark had half of the holder's
    // tail each, however short the mark.
    testWidgets('a stage beside «on its own» takes the room the mark leaves', (
      tester,
    ) async {
      const name = 'Verification of all';
      final workflow = {
        ..._workflow,
        'cycles': {
          'task': [
            {'id': 'verify', 'name': name},
          ],
          'epic': [
            {'id': 'verify', 'name': name},
          ],
        },
      };
      // The led epic stands in In progress, over the Backlog (task 168).
      await pumpRows(
        above: [TrackerRowsView.working],
        tester,
        [
          _item(
            4,
            title: 'Login',
            stage: 'verify',
            entered: const ['verify'],
            marked: true,
            session: 'claude abc',
            mode: 'auto',
          ),
          _item(
            1,
            isEpic: true,
            title: 'Storage',
            stage: 'verify',
            entered: const ['verify'],
            marked: true,
            session: 'claude lead',
            mode: 'auto',
          ),
        ],
        workflow: workflow,
        width: 800,
      );

      for (final (stage, mark) in [
        ('tracker-stage-4', 'tracker-task-mode-4'),
        ('tracker-epic-stage-1', 'tracker-epic-mode-1-epic'),
      ]) {
        expect(
          tester
              .renderObject<RenderParagraph>(_key('$stage-now'))
              .didExceedMaxLines,
          isFalse,
          reason: '$stage is cut',
        );
        expect(
          tester.renderObject<RenderParagraph>(_key(mark)).didExceedMaxLines,
          isFalse,
          reason: '$mark is cut',
        );
        expect(
          tester.getRect(_key(mark)).left - tester.getRect(_key(stage)).right,
          moreOrLessEquals(6, epsilon: 0.5),
          reason: '$mark right after $stage',
        );
      }
    });

    // Task 78 of the tracker: a loose task on its own says so as an epic
    // does; a task of an epic works in the epic's mode, which the epic's row
    // says.
    testWidgets('a loose task on its own says so after its stage; one of an '
        'epic, a closed one and one with you do not', (tester) async {
      // Task 7, closed, stands in the Archive (task 125), over the Backlog
      // here.
      await pumpRows(
        above: [TrackerRowsView.archive],
        tester,
        [
          _item(
            4,
            stage: 'build',
            entered: const ['build'],
            marked: true,
            session: 'claude abc',
            mode: 'auto',
          ),
          _item(
            5,
            stage: 'build',
            entered: const ['build'],
            marked: true,
            mode: 'auto',
          ),
          _item(1, isEpic: true, mode: 'auto'),
          _item(
            6,
            epic: 1,
            stage: 'build',
            entered: const ['build'],
            marked: true,
            mode: 'auto',
          ),
          _item(7, status: 'done', closed: '2026-11-19 09:00', mode: 'auto'),
          _item(8, stage: 'build', entered: const ['build'], marked: true),
        ],
        workflow: _workflow,
      );

      // After the stages, under the title, held or not: the holder is in
      // the card alone (task 245).
      final held = _key('tracker-task-mode-4');
      expect(_key('tracker-holder-4'), findsNothing);
      expect(tester.widget<Text>(held).data, words.trackerModeAutoMark);
      expect(
        tester.getTopLeft(_key('tracker-stage-4')).dx,
        lessThan(tester.getTopLeft(held).dx),
      );
      // Nobody holding it: after the stage, under the title.
      final loose = _key('tracker-task-mode-5');
      expect(
        tester.getTopLeft(_key('tracker-stage-5')).dx,
        lessThan(tester.getTopLeft(loose).dx),
      );
      expect(
        tester.getCenter(loose).dy,
        moreOrLessEquals(
          tester.getCenter(_key('tracker-stage-5')).dy,
          epsilon: 1,
        ),
      );
      // Tasks 4 and 5, and the epic.
      expect(find.byTooltip(words.trackerModeAutoTip), findsNWidgets(3));

      for (final number in [6, 7, 8]) {
        expect(find.text('Task $number'), findsOneWidget, reason: '$number');
        expect(
          _key('tracker-task-mode-$number'),
          findsNothing,
          reason: '$number',
        );
      }
    });

    // Task 78 of the tracker: the words of before the stages spoke of the
    // plan and the verdicts; the plan of a task is no gate, and the last
    // gate holds in either mode. No stage is named: a project's own
    // workflow may have none of them.
    test('the words of the modes say the gates, in both languages', () {
      final ru = lookupAppLocalizations(const Locale('ru'));
      // No gender on the row either: «сама» there read as the stage's
      // («План сама», «Ревью сама») or asked for «сам» of an agent, and the
      // owner chose «авто» (task 78's second trial, 2026-12-04).
      expect(ru.trackerModeAutoMark, 'авто');
      expect(
        words.trackerModeAutoTip,
        'Its session works on its own: it passes the gates in between and '
        'waits for you only at the last',
      );
      expect(
        ru.trackerModeAutoTip,
        'Сессия работает самостоятельно: промежуточные ворота проходит сама, '
        'ждёт тебя только у последних',
      );
      expect(
        words.trackerToldMode('task', 5, 'Pay', 'auto'),
        'The owner set task 5 “Pay” to auto mode: pass the gates in between '
        "on your own, wait for the owner's word at the last.",
      );
      expect(
        words.trackerToldMode('epic', 1, 'Icons', 'interactive'),
        'The owner set epic 1 “Icons” to interactive mode: wait for the '
        "owner's word at every gate you enter.",
      );
      expect(
        ru.trackerToldMode('task', 5, 'Pay', 'auto'),
        'Владелец перевёл задачу 5 «Pay» в режим auto: промежуточные ворота '
        // No gender: the words go to an agent's session, and «сама» asked
        // the owner why not «сам» (task 78's trial, 2026-12-04).
        'проходи самостоятельно, у последних жди его слова.',
      );
      expect(
        ru.trackerToldMode('epic', 1, 'Icons', 'interactive'),
        'Владелец перевёл эпик 1 «Icons» в режим interactive: у каждых ворот, '
        'на которые входишь, жди его слова.',
      );
    });

    testWidgets('an epic at a gate waits for the owner on its pill, and its '
        'card accepts the gate', (tester) async {
      // An epic at a gate stands in In progress (the owner, 2026-12-06).
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        _item(
          1,
          isEpic: true,
          title: 'Storage',
          stage: 'plan',
          entered: const ['plan'],
          atGate: 'plan',
          marked: true,
          waitSince: 3,
        ),
      ], workflow: _workflow);

      expect(
        inPill('tracker-epic-pill-1', words.trackerEpicWaitsPill),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('tracker-epic-pill-1'),
          matching: find.textContaining(' · '),
        ),
        findsNothing,
      );
      expect(stageNow(tester, 'tracker-epic-stage-1'), 'Plan');

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(_key('tracker-card-stage-accept-stage'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'accept_stage',
        'number': 1,
        'stage': 'plan',
        'since': 3,
      });
    });

    // Task 7's review: the dialog said the epic's mode of a task of an
    // epic and wrote the task's own, which does not hold.
    testWidgets('a new session for a task in an epic\'s folder says and '
        'writes the epic\'s mode', (tester) async {
      final started = <NewSessionStart>[];
      await pumpRows(tester, [
        _item(1, isEpic: true, mode: 'auto'),
        // Its own header says «with me»; the epic's holds.
        _item(5, folder: '1-epic/5-task', mode: 'interactive'),
      ], sessions: fakeSessions(started: started));

      // No session shown: ▶ starts one at once (task 157).
      await mouseOver(tester, find.text('Task 5'));
      await tester.tap(_key('tracker-play-5'));
      await tester.pumpAndSettle();

      final start = started.single as NewSessionForTracker;
      expect(start.mode, TrackerMode.auto);
      final wrote = start.onChosen!(TrackerMode.interactive);
      await tester.pumpAndSettle();
      expect(await wrote, isTrue);
      expect(changes().single['kind'], 'set_mode');
      expect(changes().single['number'], 1, reason: 'the mode that holds');
    });
  });

  // Critical 1 of the final review of task 82: the In progress, Releases
  // and tracker blocks of the Tracker tab share the panel and its card, and
  // each closed the card of a row it did not draw — the others' — a frame
  // after it opened.
  group('blocks sharing the panel', () {
    final items = [
      _item(1),
      _item(2, status: 'working'),
      _item(9, isRelease: true, title: '0.6', folder: '9-0-6'),
    ];

    /// The rows lit beside the card.
    int lit(WidgetTester tester) {
      final theme = Theme.of(tester.element(_key('tracker-row-1-task')));
      return find
          .byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).color == theme.hoverColor,
          )
          .evaluate()
          .length;
    }

    testWidgets('an open task\'s card stays beside In progress', (
      tester,
    ) async {
      final shown = await pumpRows(
        tester,
        items,
        workflow: _releases(),
        above: const [TrackerRowsView.working, TrackerRowsView.releases],
      );
      await mouseOver(tester, find.text('Task 1'));
      await tester.pumpAndSettle();
      expect(shown.panel.closed, 0);
      expect(shown.panel.id, TrackerRows.rowId('1-task'));
      expect(
        find.descendant(of: _card(), matching: find.text('Task 1')),
        findsOneWidget,
      );
    });

    testWidgets('a release\'s card stays beside the tracker block', (
      tester,
    ) async {
      final shown = await pumpRows(
        tester,
        items,
        workflow: _releases(),
        above: const [TrackerRowsView.working, TrackerRowsView.releases],
      );
      await mouseOver(tester, _key('tracker-release-head-9-0-6'));
      await tester.pumpAndSettle();
      expect(shown.panel.closed, 0);
      expect(shown.panel.id, isNotNull);
    });

    // A task stands in one block since task 125; a release at its gate
    // stands in two, In progress and the Releases.
    testWidgets('a release at its gate lights its heading in one block', (
      tester,
    ) async {
      final shown = await pumpRows(
        tester,
        [
          _item(1),
          _item(2, status: 'working'),
          _item(
            9,
            isRelease: true,
            title: '0.6',
            folder: '9-0-6',
            stage: 'acceptance',
            entered: const ['changes', 'acceptance'],
            atGate: 'acceptance',
            marked: true,
            waitSince: 4,
          ),
        ],
        workflow: _releases(),
        above: const [TrackerRowsView.working, TrackerRowsView.releases],
      );
      final head = _key('tracker-release-head-9-0-6');
      expect(head, findsNWidgets(2), reason: 'in both blocks');
      await mouseOver(tester, head.first);
      await tester.pumpAndSettle();
      expect(shown.panel.closed, 0);
      expect(shown.panel.id, isNotNull);
      expect(lit(tester), 1);
    });

    // The review of task 245, finding 5: beside a task wearing its kind in
    // In progress, a release's number stands in the tasks' column.
    testWidgets("a release's number in In progress stands in the tasks' "
        'column', (tester) async {
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        _item(2, status: 'working', type: 'bug'),
        _item(
          9,
          isRelease: true,
          title: '0.6',
          folder: '9-0-6',
          stage: 'acceptance',
          entered: const ['changes', 'acceptance'],
          atGate: 'acceptance',
          marked: true,
        ),
      ], workflow: _releases());
      expect(
        tester.getTopLeft(_key('tracker-number-9')).dx,
        tester.getTopLeft(_key('tracker-number-2')).dx,
      );
    });

    // Task 265: In progress draws a release's heading on the block's own
    // ground; the Releases in a section of the block's colour a step on,
    // a step stronger (task 268).
    for (final (at, depth, nested, block) in [
      (0, 0, false, 'In progress'),
      (1, 1, true, 'the Releases'),
    ]) {
      testWidgets('a release\'s card in $block is on its row\'s ground', (
        tester,
      ) async {
        await pumpRows(
          tester,
          [
            _item(
              9,
              isRelease: true,
              title: '0.6',
              folder: '9-0-6',
              stage: 'acceptance',
              entered: const ['changes', 'acceptance'],
              atGate: 'acceptance',
              marked: true,
              waitSince: 4,
            ),
          ],
          workflow: _releases(),
          above: const [TrackerRowsView.working, TrackerRowsView.releases],
          colours: const {
            CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.teal),
            CompactBlockKind.trackerReleases: DrawerColour.hue(SectionHue.teal),
          },
        );
        final head = _key('tracker-release-head-9-0-6').at(at);
        await mouseOver(tester, head);
        await tester.pumpAndSettle();
        final theme = Theme.of(tester.element(head));
        const block = SectionPaint(
          hue: SectionHue.teal,
          step: 0,
          byOwner: true,
        );
        final teal = (nested ? block.nested : block).colour(theme.brightness);
        expect(
          tester.widget<HoverCardSurface>(find.byType(HoverCardSurface)).ground,
          tintedGround(theme, teal, depth: depth),
        );
      });
    }
  });

  /// «Выпуск» of `docs/records/2026-11-30-tracker-stages-design.md`: the
  /// open releases stand as sections over the epics, with their count of
  /// tasks and their stage.
  group('releases', () {
    setUp(() => rowsView = TrackerRowsView.releases);

    Map<String, Object?> atAcceptance({
      int number = 9,
      String folder = '9-0-6',
    }) => _item(
      number,
      isRelease: true,
      title: '0.6',
      folder: folder,
      stage: 'acceptance',
      entered: const ['changes', 'acceptance'],
      atGate: 'acceptance',
      marked: true,
      waitSince: 4,
    );

    // Task 82: the releases have a block of their own, the releases' view
    // of the rows.
    testWidgets('releases are not in the tracker rows', (tester) async {
      final items = [
        _item(1, isEpic: true, title: 'Storage'),
        _item(2, epic: 1),
        _item(9, isRelease: true, title: '0.6', folder: '9-0-6'),
        _item(5, release: 9),
      ];
      rowsView = TrackerRowsView.backlog;
      await pumpRows(tester, items, workflow: _releases());
      expect(_key('tracker-release-9-0-6'), findsNothing);
      expect(find.text('Task 5'), findsOneWidget, reason: 'in its place');

      rowsView = TrackerRowsView.releases;
      await pumpRows(tester, items, workflow: _releases());
      await tester.pumpAndSettle();
      final release = _key('tracker-release-9-0-6');
      expect(release, findsOneWidget);
      expect(find.text('Task 5'), findsNothing, reason: 'a release gathers');
      expect(find.text('Storage'), findsNothing);
    });

    testWidgets('the next one is named so and says its count and its stage; '
        'one at a gate waits for the owner on its pill', (tester) async {
      await pumpRows(
        tester,
        [
          _item(
            9,
            isRelease: true,
            next: true,
            title: 'release',
            stage: 'changes',
            entered: const ['changes'],
            marked: true,
          ),
          _item(3, release: 9),
          _item(4, release: 9, status: 'dropped'),
          atAcceptance(number: 10, folder: '10-0-5'),
        ],
        workflow: _releases(),
        archive: {
          'version': 'v1',
          'releases': {'9': 2},
        },
      );

      expect(find.text(words.trackerReleaseNext), findsOneWidget);
      expect(find.text('release'), findsNothing);
      expect(
        tester.widget<Text>(_key('tracker-release-count-9')).data,
        '· ${words.trackerReleaseCount(3)}',
        reason: 'two archived and one live, the dropped one not',
      );
      // The stages as cells first, the count after them (task 245).
      expect(stageNow(tester, 'tracker-release-stage-9'), 'Changes');
      expect(
        tester.getTopLeft(_key('tracker-release-count-9')).dx,
        greaterThan(tester.getTopLeft(_key('tracker-release-stage-9')).dx),
      );
      expect(
        find.descendant(
          of: _key('tracker-release-pill-10'),
          matching: find.text(words.trackerEpicWaitsPill),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('tracker-release-pill-9'),
          matching: find.text(words.trackerEpicWaitsPill),
        ),
        findsNothing,
      );
    });

    testWidgets("▶ starts its lead with the prompt, as an epic's", (
      tester,
    ) async {
      final started = <NewSessionStart>[];
      await pumpRows(
        tester,
        [_item(9, isRelease: true, title: '0.6', folder: '9-0-6')],
        workflow: _releases(),
        sessions: fakeSessions(started: started),
      );

      await mouseOver(tester, _key('tracker-release-head-9-0-6'));
      await tester.tap(_key('tracker-release-play-9-0-6'));
      await tester.pumpAndSettle();

      final start = started.single as NewSessionForTracker;
      expect(start.prompt, words.trackerLeadReleasePrompt(9, '0.6'));
      expect(
        start.prompt,
        'Lead release 9 “0.6” of this project\'s tracker: read it '
        'with describe_tracker and take it with take_release.',
      );
      expect(
        lookupAppLocalizations(const Locale('ru'))
            .trackerLeadReleasePrompt(9, '0.6'),
        'Веди выпуск 9 «0.6» трекера этого проекта: прочти его '
        'describe_tracker и возьми take_release.',
      );
      expect(start.name, 'app#9');
      expect(start.title, '0.6');
      expect(start.kind, TrackerCycleKind.release);
    });

    testWidgets('▶ speaks of the release, not of an epic', (tester) async {
      final lead = FakeSessionInput();
      await pumpRows(
        tester,
        [
          _item(9, isRelease: true, title: '0.6', folder: '9-0-6'),
          _item(
            10,
            isRelease: true,
            title: '0.7',
            folder: '10-0-7',
            session: 'claude l1',
          ),
          _item(
            11,
            isRelease: true,
            title: '0.8',
            folder: '11-0-8',
            session: 'codex t1',
          ),
        ],
        workflow: _releases(),
        sessions: fakeSessions(inputs: {'claude l1': lead}, live: {'codex t1'}),
      );

      await mouseOver(tester, _key('tracker-release-head-9-0-6'));
      expect(find.byTooltip(words.trackerStartRelease), findsOneWidget);
      await mouseOver(tester, _key('tracker-release-head-10-0-7'));
      expect(
        find.byTooltip(words.trackerOpenReleaseLead('l1')),
        findsOneWidget,
      );
      await mouseOver(tester, _key('tracker-release-head-11-0-8'));
      expect(
        find.byTooltip(words.trackerReleaseLeadOutside('t1')),
        findsOneWidget,
      );
      expect(find.byTooltip(words.trackerStartEpic), findsNothing);
      expect(find.byTooltip(words.trackerOpenLead('l1')), findsNothing);
      expect(find.byTooltip(words.trackerLeadOutside('t1')), findsNothing);
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(
        ru.trackerStartRelease,
        'Запустить сессию, которая поведёт выпуск',
      );
      expect(
        ru.trackerOpenReleaseLead('l1'),
        'Открыть сессию, которая ведёт выпуск: l1',
      );
      expect(
        ru.trackerReleaseLeadOutside('t1'),
        'Выпуск ведёт сессия вне окна: t1',
      );
    });

    testWidgets('a started release with no version is named by its number, '
        'the new next one is the next release', (tester) async {
      final started = <NewSessionStart>[];
      await pumpRows(
        tester,
        [
          _item(
            9,
            isRelease: true,
            title: 'release',
            stage: 'changes',
            entered: const ['changes'],
          ),
          _item(12, isRelease: true, next: true, title: 'release'),
        ],
        workflow: _releases(),
        sessions: fakeSessions(started: started),
      );

      expect(find.text(words.trackerReleaseUntitled(9)), findsOneWidget);
      expect(find.text('Release 9'), findsOneWidget);
      expect(find.text(words.trackerReleaseNext), findsOneWidget);

      await mouseOver(tester, _key('tracker-release-head-9-release'));
      await tester.tap(_key('tracker-release-play-9-release'));
      await tester.pumpAndSettle();

      final start = started.single as NewSessionForTracker;
      expect(start.title, 'Release 9');
      expect(start.prompt, words.trackerLeadReleasePrompt(9, 'Release 9'));
    });

    testWidgets('accept stage at its acceptance sends the composition the '
        'card lists, live and archived', (tester) async {
      await pumpRows(
        tester,
        [
          atAcceptance(),
          _item(3, release: 9, status: 'done', closed: '2026-12-01 10:00'),
          _item(4, release: 8),
          _item(5),
        ],
        workflow: _releases(),
        archive: {
          'version': 'v1',
          'releases': {'9': 1},
        },
        archived: [
          {
            'number': 2,
            'kind': 'task',
            'status': 'done',
            'title': 'Old one',
            'epic': null,
            'release': 9,
            'path': '2-old-one',
            'created': null,
            'closed': null,
            'commit': 'abc1234',
          },
        ],
      );

      await mouseOver(tester, _key('tracker-release-head-9-0-6'));
      expect(
        find.descendant(of: _card(), matching: find.text('#2 Old one')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _card(), matching: find.text('#3 Task 3')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _card(), matching: find.text('#4 Task 4')),
        findsNothing,
      );
      await tester.tap(_key('tracker-card-stage-accept-stage'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'accept_stage',
        'number': 9,
        'stage': 'acceptance',
        'since': 4,
        'composition': [2, 3],
      });
    });

    testWidgets('a task not done hides accept stage; the move sends each to '
        'the next in number order and stops at a refusal', (tester) async {
      await pumpRows(tester, [
        atAcceptance(),
        _item(8, release: 9),
        _item(4, release: 9, status: 'working'),
        _item(6, release: 9, status: 'review'),
        _item(3, release: 9, status: 'done', closed: '2026-12-01 10:00'),
      ], workflow: _releases());
      helper.refuseIf(
        'tracker_change',
        (payload) => (payload['change']! as Map)['number'] == 6,
        code: 'tracker_busy',
        message: 'The tracker is busy; try again.',
      );

      await mouseOver(tester, _key('tracker-release-head-9-0-6'));
      expect(_key('tracker-card-stage-accept-stage'), findsNothing);
      await tester.tap(_key('tracker-card-release-move'));
      await tester.pumpAndSettle();

      expect(
        [
          for (final change in changes())
            if (change['kind'] == 'move_to_release')
              (change['number'], change['release']),
        ],
        [(4, 'next'), (6, 'next')],
        reason: 'the third is not sent after the refusal',
      );
      expect(find.text(words.trackerRefused('tracker_busy')), findsOneWidget);
    });

    testWidgets('releases off: the section says so, with no ▶ and no button '
        'in its card', (tester) async {
      final started = <NewSessionStart>[];
      await pumpRows(
        tester,
        [atAcceptance(), _item(8, release: 9)],
        workflow: _releases(on: false),
        sessions: fakeSessions(started: started),
      );

      expect(
        tester.widget<Text>(_key('tracker-release-off-9')).data,
        '· ${words.trackerReleasesOff}',
        reason: 'after the count, in place of the stage',
      );
      expect(
        find.descendant(
          of: _key('tracker-release-9-0-6'),
          matching: find.byKey(const ValueKey('tracker-release-stage-9')),
        ),
        findsNothing,
      );
      await mouseOver(tester, _key('tracker-release-head-9-0-6'));
      expect(_card(), findsOneWidget);
      expect(_key('tracker-release-play-9-0-6'), findsNothing);
      expect(
        find.descendant(of: _card(), matching: find.byType(RowAction)),
        findsNothing,
      );
      expect(
        find.descendant(of: _card(), matching: find.byType(TextButton)),
        findsNothing,
      );
    });

    // A release made by mistake (final review, finding 1): an open one
    // with no task, live or archived, goes as an empty epic does.
    testWidgets('an open release with no task is deleted from its card, '
        'asked first; one with a task, live or archived, is not', (
      tester,
    ) async {
      final shown = await pumpRows(
        tester,
        [
          _item(9, isRelease: true, title: '0.6', folder: '9-0-6'),
          _item(10, isRelease: true, title: '0.7', folder: '10-0-7'),
          _item(5, release: 10),
          _item(11, isRelease: true, title: '0.8', folder: '11-0-8'),
          _item(12, isRelease: true, next: true, title: 'release'),
        ],
        workflow: _releases(),
        archive: {
          'version': 'v1',
          'releases': {'11': 1},
        },
        archived: [
          {
            'number': 2,
            'kind': 'task',
            'status': 'done',
            'title': 'Old one',
            'epic': null,
            'release': 11,
            'path': '2-old-one',
            'created': null,
            'closed': null,
            'commit': 'abc1234',
          },
        ],
      );

      for (final folder in ['10-0-7', '11-0-8']) {
        await mouseOver(tester, _key('tracker-release-head-$folder'));
        expect(_card(), findsOneWidget, reason: folder);
        expect(
          _key('tracker-card-release-remove-$folder'),
          findsNothing,
          reason: folder,
        );
      }

      await mouseOver(tester, _key('tracker-release-head-9-0-6'));
      await tester.tap(_key('tracker-card-release-remove-9-0-6'));
      await tester.pumpAndSettle();
      expect(shown.panel.closed, 1, reason: 'the card goes before the dialog');
      expect(
        find.text(words.trackerDeleteTitle('release', 9, '0.6')),
        findsOneWidget,
      );
      expect(find.text(words.trackerDeleteBody('yes')), findsOneWidget);
      expect(_key('tracker-remove-epic-only'), findsNothing);
      await tester.tap(_key('tracker-remove-confirm'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'remove',
        'number': 9,
        'delivered': false,
      });

      // The next one, with no title, by its name.
      await mouseOver(tester, _key('tracker-release-head-12-release'));
      await tester.tap(_key('tracker-card-release-remove-12-release'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          words.trackerDeleteTitle('release', 12, words.trackerReleaseNext),
        ),
        findsOneWidget,
      );
      expect(
        lookupAppLocalizations(const Locale('ru'))
            .trackerDeleteTitle('release', 12, '0.6'),
        'Удалить выпуск 12 «0.6»?',
      );
    });

    testWidgets('no delete while the archive is not read: a task of the '
        'release may be there', (tester) async {
      helper.hold('tracker_archive');
      await pumpRows(
        tester,
        [_item(9, isRelease: true, title: '0.6', folder: '9-0-6')],
        workflow: _releases(),
        archive: {'version': 'v1'},
      );

      await mouseOver(tester, _key('tracker-release-head-9-0-6'));
      expect(_card(), findsOneWidget);
      expect(_key('tracker-card-release-remove-9-0-6'), findsNothing);

      // Read, the release is known empty: the card the book redraws
      // offers it.
      helper.letGo('tracker_archive');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(_key('tracker-card-release-remove-9-0-6'), findsOneWidget);
    });

    // The cells take their room, the count after them is cut first, then
    // the stage named after the cells (task 245).
    testWidgets('a narrow row cuts its count first, then its stage', (
      tester,
    ) async {
      const long = 'Changes gathered from every task done since the last one';
      await pumpRows(
        tester,
        [
          _item(
            9,
            isRelease: true,
            title: '0.6',
            folder: '9-0-6',
            stage: 'changes',
            entered: const ['changes'],
            marked: true,
            session: 'claude lead',
          ),
          _item(3, release: 9),
        ],
        workflow: _releases(changes: long),
        width: 240,
      );

      expect(tester.takeException(), isNull);
      final stage = _key('tracker-release-stage-9');
      expect(tester.getRect(stage).right, lessThanOrEqualTo(240 + 0.5));
      RenderParagraph paragraph(Finder of) => tester.renderObject(
        find.descendant(of: of, matching: find.byType(RichText)).first,
      );
      expect(
        tester
            .renderObject<RenderParagraph>(_key('tracker-release-stage-9-now'))
            .didExceedMaxLines,
        isTrue,
        reason: 'the stage cut',
      );
      expect(
        paragraph(_key('tracker-release-count-9')).didExceedMaxLines,
        isTrue,
        reason: 'the count cut',
      );
    });
  });

  // «есть ощущение, что рамка уже, чем надо. значок выходит за границы
  // рамки… и с боков, и снизу» (the owner, task 125).
  testWidgets('the frame of the row the centre is at stands on its edges, '
      'as its outline under the pointer, its sign inside', (tester) async {
    window.showTrackerHere({trackerTabPath(_project, TrackerNumber(3))});
    await pumpRows(tester, [
      _item(1, title: 'Plain'),
      _item(3, title: 'Shiny', type: 'feature'),
      _item(4, title: 'Under'),
    ], side: 400);

    final here = _key('tracker-here-3');
    final frame = tester.getRect(
      find.descendant(of: here, matching: find.byKey(const Key('here-tint'))),
    );
    final row = tester.getRect(here);
    final sign = tester.getRect(
      find.descendant(
        of: _key('tracker-type-3'),
        matching: find.byType(AgentMark),
      ),
    );
    expect(frame.left, lessThanOrEqualTo(sign.left), reason: 'the sign inside');
    // On the row's edges, where its outline under the pointer, the row's
    // own border, stands:
    // «почему не можешь сделать рамку выделения и рамку при наведении
    // одного размера?» (the owner, task 125).
    expect(frame.left, row.left);
    expect(frame.right, row.right);
    // Down to the row's bottom, not past it into the row under it, whose
    // ground lit under the pointer covered the line: «нижняя задача при
    // наведении теперь перекрывает верхнюю» (the owner, task 125).
    expect(frame.bottom, row.bottom);
    expect(
      frame.bottom,
      lessThanOrEqualTo(tester.getRect(_key('tracker-words-4')).top),
      reason: 'clear of the row under it',
    );
    expect(frame.top, row.top);
  });

  group('the task type and the deferred status (task 76)', () {
    testWidgets('a typed task wears its sign before its number, one of no '
        'kind an empty column as wide; the title gives up the column and '
        'no more', (tester) async {
      await pumpRows(tester, [
        _item(1, title: 'Crash'),
        _item(2, title: 'Plain'),
      ]);
      expect(
        _key('tracker-type-2'),
        findsNothing,
        reason: 'no task of the list has a kind: no column',
      );
      final bare = tester.getTopLeft(_key('tracker-number-2')).dx;

      await pumpRows(tester, [
        _item(1, title: 'Crash', type: 'bug'),
        _item(2, title: 'Plain'),
        _item(3, title: 'Shiny', type: 'feature'),
      ]);
      await tester.pumpAndSettle();

      AgentSign? signIn(int number) => tester
          .widgetList<AgentMark>(
            find.descendant(
              of: _key('tracker-type-$number'),
              matching: find.byType(AgentMark),
            ),
          )
          .map((mark) => mark.sign)
          .firstOrNull;
      expect(signIn(1), AgentSign.bug);
      expect(signIn(3), AgentSign.sparkles);
      expect(signIn(2), isNull, reason: 'the column of no kind is empty');
      Color? inkOf(int number) => tester
          .widget<AgentMark>(
            find.descendant(
              of: _key('tracker-type-$number'),
              matching: find.byType(AgentMark),
            ),
          )
          .color;
      final brightness = Theme.of(tester.element(_key('tracker-type-1')))
          .brightness;
      expect(
        inkOf(1),
        trackerTypeColour(null, TrackerTypeKey.bug, brightness),
        reason: 'each sign in its kind\'s colour (task 101)',
      );
      expect(
        inkOf(3),
        trackerTypeColour(null, TrackerTypeKey.feature, brightness),
      );
      expect(find.byTooltip(words.trackerTaskType('bug')), findsOneWidget);
      expect(find.byTooltip(words.trackerTaskType('feature')), findsOneWidget);
      expect(words.trackerTaskType('debt'), 'Tech debt');

      expect(tester.getTopLeft(_key('tracker-type-2')).dx, bare);
      for (final number in [1, 2, 3]) {
        expect(
          tester.getTopLeft(_key('tracker-number-$number')).dx,
          bare + trackerTypeColumn,
          reason:
              'the numbers stand in a column, the width of the sign '
              'after where they stood',
        );
      }
    });

    testWidgets('the kind column stands while a shown row has a kind', (
      tester,
    ) async {
      await pumpRows(tester, [
        _item(1, title: 'Plain'),
        _item(3, title: 'Plain too', status: 'deferred'),
        _item(2, title: 'Put off', status: 'deferred', type: 'bug'),
      ]);
      expect(find.text('Put off'), findsNothing, reason: 'the Deferred\'s');
      expect(_key('tracker-type-1'), findsNothing, reason: 'none shown has');

      shownView.value = TrackerRowsView.deferred;
      await tester.pumpAndSettle();
      expect(
        _key('tracker-type-3'),
        findsOneWidget,
        reason: 'a deferred row shows, its kind with it',
      );

      rowsView = TrackerRowsView.archive;
      shownView.value = null;
      await pumpRows(
        tester,
        [_item(1, title: 'Plain', status: 'done', closed: '2026-11-19 09:00')],
        archive: _archive,
        archived: [_archived(4, type: 'debt')],
      );
      expect(_key('tracker-type-1'), findsOneWidget, reason: 'an archived one');
      expect(_key('tracker-type-4'), findsOneWidget);
    });

    testWidgets('every task hidden by the filter is said so, not «no tasks»: '
        'the heading counts them', (tester) async {
      window.setTrackerTypeHidden(_project, TrackerTypeKey.bug, hidden: true);
      await pumpRows(tester, [
        _item(1, title: 'Crash', type: 'bug'),
        _item(2, title: 'Put off', status: 'deferred', type: 'bug'),
      ]);

      expect(find.text(words.trackerAllHidden), findsOneWidget);
      expect(find.text(words.trackerNoTasks), findsNothing);
      expect(
        lookupAppLocalizations(const Locale('ru')).trackerAllHidden,
        'Все задачи спрятаны фильтром',
      );
    });

    testWidgets('the filter hides the tasks of a kind, those of no kind stay, '
        'and a task put back in the plan stays hidden', (tester) async {
      window.setTrackerTypeHidden(_project, TrackerTypeKey.bug, hidden: true);
      final rest = [
        _item(2, title: 'Shiny', type: 'feature'),
        _item(3, title: 'Plain'),
        _item(4, isEpic: true, title: 'Storage'),
        _item(5, epic: 4, title: 'Leak', type: 'bug'),
      ];
      await pumpRows(tester, [
        _item(1, title: 'Crash', type: 'bug', status: 'deferred'),
        ...rest,
      ]);
      // Put back in the plan: open again, of a kind hidden.
      await pumpRows(tester, [_item(1, title: 'Crash', type: 'bug'), ...rest]);

      expect(find.text('Crash'), findsNothing);
      expect(find.text('Leak'), findsNothing);
      expect(find.text('Shiny'), findsOneWidget);
      expect(find.text('Plain'), findsOneWidget);

      window.setTrackerTypeHidden(_project, TrackerTypeKey.bug, hidden: false);
      await tester.pumpAndSettle();
      expect(find.text('Crash'), findsOneWidget, reason: 'the rows follow');
      expect(find.text('Leak'), findsOneWidget);
    });

    testWidgets('the tick of an epic with a deferred task is grey and says '
        'so', (tester) async {
      await pumpRows(tester, [
        _item(1, isEpic: true),
        _item(2, epic: 1, status: 'deferred'),
        _item(3, epic: 1, status: 'done', closed: '2026-11-19 11:00'),
      ]);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      final tick = tester.widget<RowAction>(
        _key('tracker-card-epic-tick-1-epic'),
      );
      expect(tick.onPressed, isNull);
      expect(tick.tooltip, words.trackerEpicCantCloseDeferred(1));
      expect(
        words.trackerEpicCantCloseDeferred(1),
        "Can't close: 1 task deferred",
      );
      expect(
        words.trackerEpicCantCloseDeferred(2),
        "Can't close: 2 tasks deferred",
      );
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(
        ru.trackerEpicCantCloseDeferred(1),
        'Нельзя закрыть: 1 задача отложена',
      );
      expect(
        ru.trackerEpicCantCloseDeferred(3),
        'Нельзя закрыть: 3 задачи отложены',
      );
      expect(
        ru.trackerEpicCantCloseDeferred(5),
        'Нельзя закрыть: 5 задач отложено',
      );
    });

    testWidgets('a task under way speaks for the tick before a deferred one', (
      tester,
    ) async {
      await pumpRows(tester, [
        _item(1, isEpic: true),
        _item(2, epic: 1, status: 'deferred'),
        _item(3, epic: 1),
      ]);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      final tick = tester.widget<RowAction>(
        _key('tracker-card-epic-tick-1-epic'),
      );
      expect(tick.onPressed, isNull);
      expect(tick.tooltip, words.trackerEpicCantClose(1));
    });
  });

  // The offers sessions make the owner (task 167), as the rows show them
  // and the closes they hold.
  group('offers', () {
    const open = [
      {'number': 1, 'state': 'open'},
    ];

    // The owner, 2026-12-07: «кнопки нашёл, но найти их самостоятельно
    // не просто». The pill on a row or a card opens the item at its first
    // open offer, its decisions under it.
    testWidgets('the offers pill of a row and of a card opens the task at '
        'its first open offer', (tester) async {
      final shown = await pumpRows(tester, [
        {..._item(4, title: 'Login'), 'offers': open},
      ]);
      final tab = trackerTabPath(_project, TrackerNumber(4));

      await tester.tap(_key('tracker-offers-pill-4'));
      await tester.pumpAndSettle();
      expect(shown.opened, [4]);
      expect(shown.book.offersAsked(tab), isTrue);
      shown.book.offersShown(tab);

      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-offers-pill'));
      await tester.pumpAndSettle();
      expect(shown.opened, [4, 4]);
      expect(shown.book.offersAsked(tab), isTrue);
    });

    // The review of task 167, round 3, P2-5: the epic's row and card, and a
    // held card, which opens through the window's place for items.
    testWidgets('the offers pill of an epic\'s row and card opens the epic at '
        'its first open offer', (tester) async {
      final shown = await pumpRows(tester, [
        {..._item(1, isEpic: true, title: 'Storage'), 'offers': open},
        _item(2, epic: 1),
      ]);
      final tab = trackerTabPath(_project, TrackerNumber(1));

      await tester.tap(_key('tracker-epic-offers-pill-1'));
      await tester.pumpAndSettle();
      expect(shown.opened, [1]);
      expect(shown.book.offersAsked(tab), isTrue);
      shown.book.offersShown(tab);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      await tester.tap(_key('tracker-card-offers-pill'));
      await tester.pumpAndSettle();
      expect(shown.opened, [1, 1]);
      expect(shown.book.offersAsked(tab), isTrue);
    });

    testWidgets('a card\'s «Answer first» asks the tab for the question it '
        'names (codex review of task 267, finding 5)', (tester) async {
      rowsView = TrackerRowsView.working;
      final shown = await pumpRows(tester, [
        {
          ..._item(
            4,
            title: 'Login',
            status: 'review',
            stage: 'design',
            entered: const ['design'],
            marked: true,
            waitSince: 5,
          ),
          'offers': const [
            {'number': 1, 'state': 'open'},
            {'number': 2, 'state': 'ask'},
          ],
        },
      ], workflow: _workflow);
      final tab = trackerTabPath(_project, TrackerNumber(4));
      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-stage-answer-first'));
      await tester.pumpAndSettle();
      expect(shown.opened, [4]);
      expect(shown.book.offersAsked(tab), isTrue);
      expect(shown.book.questionAsked(tab), 2);
    });

    testWidgets('the offers pill of a held card opens the task at its first '
        'open offer, asked of the main checkout\'s tab', (tester) async {
      final rows = await pumpRows(tester, [
        {..._item(4, title: 'Login'), 'offers': open},
      ], held: true);
      final parts = rows.cards()!.partsOf(_project, 4)!;
      rows.panel.hover('summary', Rect.zero, parts.card, parts.actions);
      await tester.pump();

      await tester.tap(_key('tracker-card-offers-pill'));
      await tester.pumpAndSettle();
      expect(rows.opened, [4]);
      expect(
        rows.book.offersAsked(trackerTabPath(_project, TrackerNumber(4))),
        isTrue,
      );
    });

    // P3-3 of codex's review: a lead offers on its epic, and the epic does
    // not close until the offer is decided.
    testWidgets('an epic with an open offer of its own says it on its row and '
        'its card; one with none decided says nothing', (tester) async {
      await pumpRows(tester, [
        {..._item(1, isEpic: true, title: 'Storage'), 'offers': open},
        _item(2, epic: 1),
        {
          ..._item(3, isEpic: true, title: 'Decided'),
          'offers': [
            {'number': 1, 'state': 'drop'},
          ],
        },
        _item(4, epic: 3),
      ]);
      expect(
        find.descendant(
          of: _key('tracker-epic-offers-pill-1'),
          matching: find.text('TO DECIDE · 1'),
        ),
        findsOneWidget,
      );
      expect(_key('tracker-epic-offers-pill-3'), findsNothing);

      await mouseOver(tester, _key('tracker-epic-head-1-epic'));
      expect(
        find.descendant(
          of: _card(),
          matching: find.descendant(
            of: _key('tracker-card-offers-pill'),
            matching: find.text('TO DECIDE · 1'),
          ),
        ),
        findsOneWidget,
      );
      await mouseOver(tester, _key('tracker-epic-head-3-epic'));
      expect(_key('tracker-card-offers-pill'), findsNothing);
    });

    // P2-2 of codex's review: a fix decided in the dialog of a close is a
    // fix in this task, which a close at once would lose.
    testWidgets('fix it here in the dialog of an accept keeps the task: no '
        'accept goes, and the rows say why', (tester) async {
      rowsView = TrackerRowsView.working;
      await pumpRows(tester, [
        {
          ..._item(
            4,
            title: 'Login',
            status: 'review',
            stage: 'acceptance',
            entered: const ['design', 'build', 'acceptance'],
            marked: true,
            waitSince: 5,
          ),
          'offers': open,
        },
      ], workflow: _workflow);
      // The offer, and the acceptance beside it (task 267).
      expect(
        find.descendant(
          of: _key('tracker-offers-pill-4'),
          matching: find.text('TO DECIDE · 2'),
        ),
        findsOneWidget,
      );

      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-stage-accept'));
      await tester.pumpAndSettle();
      expect(_key('tracker-offers-dialog'), findsOneWidget);
      await tester.tap(_key('tracker-offer-dialog-4-1-fix'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(_key('tracker-offers-dialog'), findsNothing);
      expect(changes(), [
        {
          'kind': 'decide_offer',
          'number': 4,
          'offer': 1,
          'decision': 'fix',
          'delivered': false,
        },
      ]);
      expect(
        tester.widget<Text>(_key('tracker-problem')).data,
        words.trackerOffersFixStays,
      );
    });

    // Task 382.
    testWidgets('comments on the changes not sent are asked about before the '
        'offers of an accept', (tester) async {
      rowsView = TrackerRowsView.working;
      final shown = await pumpRows(tester, [
        {
          ..._item(
            4,
            title: 'Login',
            status: 'review',
            stage: 'acceptance',
            entered: const ['design', 'build', 'acceptance'],
            marked: true,
            waitSince: 5,
          ),
          'offers': open,
        },
      ], workflow: _workflow);
      final drafts = shown.book.lineDrafts(_project, 4);
      final id = drafts.begin(comment: 1).id;
      drafts
        ..type(id, 'Why?')
        ..accept(id)
        ..save();

      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-stage-accept'));
      await tester.pumpAndSettle();
      expect(_key('comments-first-dialog'), findsOneWidget);
      expect(_card(), findsNothing);
      expect(_key('tracker-offers-dialog'), findsNothing);
      await tester.tap(_key('comments-first-without'));
      await tester.pumpAndSettle();
      expect(_key('tracker-offers-dialog'), findsOneWidget);
      expect(changes(), isEmpty);
    });

    // The review of task 167, round 2, P2-6: the dialog made the task and
    // opened nothing, where a press in the feed opens it.
    testWidgets('a task for later chosen in the dialog of an accept opens '
        'its tab, and the accept goes', (tester) async {
      rowsView = TrackerRowsView.working;
      final shown = await pumpRows(tester, [
        {
          ..._item(
            4,
            title: 'Login',
            status: 'review',
            stage: 'acceptance',
            entered: const ['design', 'build', 'acceptance'],
            marked: true,
            waitSince: 5,
          ),
          'offers': open,
        },
      ], workflow: _workflow);
      helper.reply('tracker_change', {
        ..._list([_item(4, title: 'Login')], revision: 4),
        'task': 21,
      });

      await mouseOver(tester, find.text('Login'));
      await tester.tap(_key('tracker-card-stage-accept'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-offer-dialog-4-1-task'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(_key('tracker-offers-dialog'), findsNothing);
      expect(changes().first['decision'], 'task');
      expect(shown.opened, [21]);
    });
  });
}
