// Task 265: nothing inside a tracker's coloured plate keeps the theme's
// grey. The same places — the Conversation's header in its three views,
// the heading of a tab of a task, an epic, a release and an archived task,
// the To Do panel with its cards — are drawn twice, each block in another
// colour, and every colour a widget there is given must move with the
// plate's ([expectTintFollows]); none may be a colour of the Agents block's
// own fractions in place of the tracker's ([trackerQuietLean]).
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/claude_theme.dart' show claudeTheme;
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart' show panelGround;
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/held_header.dart';
import 'package:saqlume/console/held_view.dart';
import 'package:saqlume/console/session_words.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/block_colour.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart' show AgentMark;
import 'package:saqlume/panel/blocks/agents_block.dart'
    show markCalling, markMoving;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart'
    show VendorMark, claudeColour;
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/hover_card.dart'
    show HoverCardButtons, SessionName, cardTheme;
import 'package:saqlume/tracker/tracker_bar.dart' show TrackerModeToggle;
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_filter.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerQuiet, trackerQuietLean, trackerTypeColour;
import 'package:saqlume/tracker/tracker_rows.dart';
import 'package:saqlume/tracker/tracker_sessions.dart';
import 'package:saqlume/tracker/tracker_stage_pills.dart' show TrackerStageNow;
import 'package:saqlume/tracker/tracker_task_view.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';

const _project = '/Users/owner/dev/saqlume';

// ---------------------------------------------------------------- data

final Map<String, Object?> _workflow = {
  'origin': 'standard',
  'problems': <Object?>[],
  'cycles': {
    'task': [
      {'id': 'requirements', 'name': 'Requirements'},
      {'id': 'design', 'name': 'Design', 'gate': true},
      {'id': 'build', 'name': 'Build'},
      {'id': 'review', 'name': 'Review'},
      {'id': 'check', 'name': 'Check'},
    ],
    'epic': [
      {'id': 'plan', 'name': 'Plan'},
      {'id': 'work', 'name': 'Work'},
      {'id': 'results', 'name': 'Results'},
    ],
    'release': <Object?>[
      {'id': 'gather', 'name': 'Gather'},
      {'id': 'ship', 'name': 'Ship', 'gate': true},
    ],
  },
  'releases': true,
};

Map<String, Object?> _item(
  int number,
  String slug,
  String title, {
  String? status = 'open',
  int? epic,
  bool isEpic = false,
  bool isRelease = false,
  String? type = 'feature',
  Map<String, Object?> more = const {},
}) => {
  'number': number,
  'folder': epic == null ? '$number-$slug' : '207-rework/$number-$slug',
  'is_epic': isEpic,
  'is_release': isRelease,
  'epic': epic,
  'title': title,
  'status': status,
  'order': number * 1024,
  'created': '2026-12-01T10:00:00+05:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'type': isEpic || isRelease ? null : type,
  ...more,
};

/// An epic led by a session, its tasks in every grey state and at work,
/// one held by codex, two loose tasks, a release gathering three of them.
final List<Map<String, Object?>> _items = [
  _item(
    10,
    'release',
    '0.10',
    isRelease: true,
    status: null,
    more: {
      'stage': 'gather',
      'entered': ['gather'],
    },
  ),
  _item(
    207,
    'rework',
    'Rework the conversation',
    isEpic: true,
    status: null,
    more: {
      'session': 'claude e1',
      'stage': 'work',
      'entered': ['plan', 'work'],
      'tags': ['ui'],
    },
  ),
  _item(
    261,
    'heading',
    'The heading of an epic',
    status: 'review',
    epic: 207,
    more: {
      'session': 'claude b',
      'stage': 'design',
      'entered': ['requirements', 'design'],
      'release': 10,
    },
  ),
  _item(
    262,
    'pickers',
    'Pickers in history',
    status: 'working',
    epic: 207,
    more: {
      'session': 'codex c',
      'stage': 'build',
      'entered': ['design', 'build'],
      'skipped': ['requirements'],
      'release': 10,
    },
  ),
  _item(263, 'closed-colour', 'The colour of closed tasks', epic: 207),
  _item(
    264,
    'stage-tips',
    'Tips of the stages',
    status: 'waiting',
    epic: 207,
    more: {
      'waits': [262],
      'stage': 'requirements',
      'entered': ['requirements'],
      'tags': ['l10n', 'tracker'],
      'release': 10,
    },
  ),
  _item(
    266,
    'weekends',
    'A summary of weekends',
    status: 'deferred',
    epic: 207,
  ),
  _item(209, 'a', 'A summary over the conversation', status: 'done', epic: 207),
  _item(258, 'd', 'A count of rounds', status: 'dropped', epic: 207),
  _item(270, 'dock', 'The tracker in the Dock'),
  _item(
    271,
    'font',
    'The feed on a narrow window',
    status: 'waiting',
    type: 'bug',
    more: {
      'waits': [270],
    },
  ),
];

Map<String, Object?> _archived236() => {
  'number': 236,
  'kind': 'task',
  'status': 'done',
  'type': 'feature',
  'title': 'The tracker in the menu bar',
  'epic': null,
  'path': '236-menu-bar',
  'created': '2026-11-19T15:40:00+05:00',
  'closed': '2026-11-30T14:02:11+05:00',
  'commit': 'c0ffee12',
  'tags': ['menu-bar', 'ui'],
  'release': null,
  'stage': 'check',
  'entered': ['requirements', 'design', 'build', 'review', 'check'],
  'cycle': (_workflow['cycles']! as Map)['task'],
};

Map<String, Object?> _itemJson(int number) => number == 236
    ? _item(
        236,
        'menu-bar',
        'The tracker in the menu bar',
        status: 'done',
        more: {
          'tags': ['menu-bar', 'ui'],
          'stage': 'check',
          'entered': ['requirements', 'design', 'build', 'review', 'check'],
          'closed': '2026-11-30T14:02:11+05:00',
        },
      )
    : _items.firstWhere((i) => i['number'] == number);

/// The two palettes each place is drawn in: every block of the tracker
/// another colour in the second.
const _one = <CompactBlockKind, DrawerColour>{
  CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.teal),
  CompactBlockKind.todo: DrawerColour.hue(SectionHue.sky),
  CompactBlockKind.trackerReleases: DrawerColour.hue(SectionHue.violet),
  CompactBlockKind.trackerArchive: DrawerColour.hue(SectionHue.mutedGreen),
  CompactBlockKind.trackerDeferred: DrawerColour.hue(SectionHue.mutedOrange),
};
const _other = <CompactBlockKind, DrawerColour>{
  CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.violet),
  CompactBlockKind.todo: DrawerColour.hue(SectionHue.orange),
  CompactBlockKind.trackerReleases: DrawerColour.hue(SectionHue.teal),
  CompactBlockKind.trackerArchive: DrawerColour.hue(SectionHue.mutedSky),
  CompactBlockKind.trackerDeferred: DrawerColour.hue(SectionHue.mutedGreen),
};

ThemeData _theme(Brightness b) =>
    b == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme;

// ---------------------------------------------------------------- harness

final class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}

final _links = ConsoleLinks(
  opener: _Opener(),
  home: '/tmp',
  hostNames: const {},
  note: (_) {},
  beep: () {},
);

/// The cards the rows hand, each kept open beside its row.
class _Panel extends ChangeNotifier {
  String? id;
  final cards =
      <String, ({Rect row, WidgetBuilder card, RowCardActions? actions})>{};

  void hover(String? id, Rect row, WidgetBuilder? card, RowCardActions? a) {
    if (id == null || card == null) return;
    this.id = id;
    cards[id] = (row: row, card: card, actions: a);
    notifyListeners();
  }
}

typedef _Env = ({
  AppController controller,
  TrackerBook book,
  WindowController window,
  String scratch,
});

/// A window that shows the tasks of the epic 207, its groups folded at first
/// (task 525), so that their colours are looked at too.
WindowController _unfolded() {
  final window = WindowController(memory: ListMemory());
  for (final shelf in [TrackerShelf.backlog, TrackerShelf.working]) {
    for (final group in [TrackerEpicGroup.working, TrackerEpicGroup.pending]) {
      window.setTrackerGroupFolded(
        shelf.keyOf(_project),
        group,
        207,
        folded: false,
      );
    }
  }
  return window;
}

Future<_Env> _setup(WidgetTester tester) async {
  const scratch = '/tmp/tracker-plate-tint';
  final helper = FakeHelper();
  helper.reply('tracker_list', {
    'project': _project,
    'exists': true,
    'revision': 1,
    'items': _items,
    'aliases': <String, String>{},
    'notes': null,
    'workflow': _workflow,
    'archive': {
      'version': 'v1',
      'writable': true,
      'epics': <String, Object?>{},
    },
  });
  helper.replyBy(
    'tracker_archive',
    (_) => {
      'version': 'v1',
      'rows': [_archived236()],
      'next': null,
    },
  );
  helper.replyBy('tracker_task', (payload) {
    final n = payload['number']! as int;
    return {
      'item': _itemJson(n),
      'folder': scratch,
      'body': '',
      'entries': <Object?>[],
      'files': <Object?>[],
      'skip_reasons': n == 262
          ? {'requirements': 'the bug reproduces'}
          : <String, Object?>{},
    };
  });
  helper.replyBy(
    'tracker_archived_task',
    (_) => {
      'archived': true,
      'row': _archived236(),
      'item': _itemJson(236),
      'folder': scratch,
      'body': '',
      'entries': <Object?>[],
    },
  );
  final controller = AppController(
    client: HelperClient(transport: helper, delay: helper.waitBeforeReconnect),
    clock: () => DateTime.parse(fixedCapturedAt),
    ticker: noTicker,
  );
  final book = TrackerBook(controller)
    ..sessions = TrackerSessions(
      console: (_) => null,
      live: (_) => true,
      name: (holder) => switch (holder) {
        'codex c' => 'pickers',
        'claude b' => 'heading',
        'claude e1' => 'epic-207',
        _ => null,
      },
      start: (_) {},
      missed: (_) {},
    );
  await tester.runAsync(() async {
    await controller.start();
    await book.watch(_project);
    await pumpEventQueue();
  });
  return (
    controller: controller,
    book: book,
    window: _unfolded(),
    scratch: scratch,
  );
}

/// The mouse that holds the cards open, taken away before the next place.
TestGesture? _pointer;

Future<void> _teardown(WidgetTester tester, _Env env) async {
  await _pointer?.removePointer();
  _pointer = null;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(pumpEventQueue);
  env.book.dispose();
  env.controller.dispose();
  env.window.dispose();
  await tester.runAsync(pumpEventQueue);
}

Widget _app(
  Brightness b,
  Map<CompactBlockKind, DrawerColour> blocks,
  Widget home,
) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: _theme(b),
  locale: const Locale('en'),
  localizationsDelegates: localizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Material(
    color: panelGround(b),
    child: BlockColoursScope(
      chosen: blocks,
      onChoose: (_, _) {},
      session: null,
      child: home,
    ),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
  }
}

// ---------------------------------------------------------------- places

HeldTask _held(TrackerBook book, int n) {
  final words = lookupAppLocalizations(const Locale('en'));
  final held = trackerTabHeld(
    words,
    book,
    trackerTabPath(_project, TrackerNumber(n)),
  )!;
  return (
    kind: held.kind,
    type: held.type,
    workflow: held.workflow,
    number: held.number,
    title: held.title,
    label: held.label,
    state: held.state,
    pill: held.pill,
    lineState: held.lineState,
    calling: held.calling,
    plainWork: held.plainWork,
    block: held.block,
    open: () {},
    turnType: null,
    routine: false,
    routineKind: RoutineKind.periodic,
    stages: held.stages,
    progress: held.progress,
    epic: held.kind == HeldKind.epic ? (project: _project, number: n) : null,
    within: held.within,
  );
}

/// The Conversation's header in [view]: the epic with its tasks, two loose
/// tasks, two closed under the epic.
Future<void> _conversation(
  WidgetTester tester,
  _Env env,
  Brightness b,
  Map<CompactBlockKind, DrawerColour> blocks,
  HeldView view,
) async {
  final tasks = [
    for (final n in [207, 261, 262, 263, 264, 266, 270, 271])
      _held(env.book, n),
  ];
  final closed = <ClosedTask>[
    for (final (n, done, title) in [
      (209, true, 'A summary over the conversation'),
      (258, false, 'A count of rounds'),
    ])
      (
        project: _project,
        number: n,
        done: done,
        title: title,
        open: () {},
        epic: (project: _project, number: 207),
      ),
  ];
  tester.view.physicalSize = const Size(560, 1600);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    _app(
      b,
      blocks,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 540,
          child: Padding(
            padding: HeldHeader.inset,
            child: HeldHeader(
              tasks: tasks,
              closedUnder: {(project: _project, number: 207): closed},
              view: view,
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

/// The heading of the tab of [number]; [folder] and [tags] open their
/// fields.
Future<void> _tab(
  WidgetTester tester,
  _Env env,
  Brightness b,
  Map<CompactBlockKind, DrawerColour> blocks, {
  required int number,
  bool folder = false,
  bool tags = false,
}) async {
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    _app(
      b,
      blocks,
      TrackerHeldCards(
        book: env.book,
        project: _project,
        onAdd: (_, _) {},
        builder: (context, cards) => cards == null
            ? const SizedBox.shrink()
            : TrackerCardsScope(
                cards: cards,
                child: TrackerTaskView(
                  key: ValueKey('tab-$number-$folder-$tags'),
                  project: _project,
                  ref: TrackerNumber(number),
                  book: env.book,
                  links: _links,
                  pasteFolder: env.scratch,
                ),
              ),
      ),
    ),
  );
  await _settle(tester);
  if (folder) {
    await tester.tap(find.byKey(const ValueKey('tracker-task-folder-button')));
    await _settle(tester);
  }
  if (tags) {
    await tester.tap(find.byKey(const ValueKey('tracker-task-tags-edit')));
    await _settle(tester);
  }
}

const _workingBlocks = [
  (CompactBlockKind.trackerWorking, TrackerRowsView.working),
  (CompactBlockKind.todo, TrackerRowsView.backlog),
  (CompactBlockKind.trackerReleases, TrackerRowsView.releases),
];
const _restingBlocks = [
  (CompactBlockKind.trackerDeferred, TrackerRowsView.deferred),
  (CompactBlockKind.trackerArchive, TrackerRowsView.archive),
  (CompactBlockKind.trackerReleases, TrackerRowsView.releases),
];

/// The To Do panel: [shown] blocks, each on its ground in its colour, the
/// cards of the rows of [hovers] open beside them, keyed `card-<id>`.
Future<void> _todo(
  WidgetTester tester,
  _Env env,
  Brightness b,
  Map<CompactBlockKind, DrawerColour> blocks, {
  required List<(CompactBlockKind, TrackerRowsView)> shown,
  List<String> hovers = const [],
}) async {
  await _pointer?.removePointer();
  _pointer = null;
  const rows = 300.0;
  const cardWidth = 290.0;
  tester.view.physicalSize = const Size(rows + 8 + cardWidth + 8, 1400);
  tester.view.devicePixelRatio = 1;
  final panel = _Panel();
  Widget block(
    BuildContext context,
    CompactBlockKind kind,
    TrackerRowsView view,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: tintedGround(
          Theme.of(context),
          blockPaint(context, kind).colour(b),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: TrackerRows(
          project: _project,
          book: env.book,
          window: env.window,
          onOpen: (_) {},
          view: view,
          onAdd: (_) {},
          onHover: panel.hover,
          cardFor: panel.id,
          onCardChanged: () {},
          onCloseCard: () {},
        ),
      ),
    ),
  );

  Widget card(String id) {
    final (:row, :card, :actions) = panel.cards[id]!;
    return Positioned(
      left: 0,
      top: (row.top - 4).clamp(0, 2000).toDouble(),
      width: cardWidth,
      child: KeyedSubtree(
        key: ValueKey('card-$id'),
        child: HoverCardButtons(
          atLeft: true,
          buttons: Builder(
            builder: (context) => switch (actions?.build(context)) {
              final List<Widget> buttons when buttons.isNotEmpty => CardActions(
                children: buttons,
              ),
              _ => const SizedBox.shrink(),
            },
          ),
          child: Builder(builder: card),
        ),
      ),
    );
  }

  addTearDown(panel.dispose);
  await tester.pumpWidget(
    _app(
      b,
      blocks,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          height: 1000,
          child: ListenableBuilder(
            listenable: panel,
            builder: (context, _) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: rows,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (kind, view) in shown)
                        block(context, kind, view),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: cardWidth,
                  height: 990,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [for (final id in panel.cards.keys) card(id)],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  if (hovers.isEmpty) return;
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: Offset.zero);
  _pointer = gesture;
  for (final hover in hovers) {
    await gesture.moveTo(tester.getCenter(find.byKey(ValueKey(hover)).first));
    await _settle(tester);
  }
}

// ---------------------------------------------------------------- inks

/// What a colour is to its place, which may excuse it from following the
/// plate's ([_excused]).
enum _Role {
  /// Any colour on the plate.
  plain,

  /// Words or a sign on a solid fill — a pill on a plate, the stage now,
  /// the mode chosen — in the one of the theme's two inks further from the
  /// fill ([trackerPillInk]), as the contrast of task 237 chose it.
  onFill,

  /// Words in the theme's own colour of text: the loud words the design of
  /// task 265 leaves as they are — a card's title and its lines «Mode: …»,
  /// «Done 2 of 6», «No tasks» of an empty block. Not grey quiet words.
  loud,

  /// A session's name, in the colour of its row on the Agents block.
  session,

  /// The fill of the heading of a tab round its plate: the window's field.
  field,
}

typedef _Ink = ({String at, String what, Color colour, _Role role});

String _hex(Color c) {
  final argb = c.toARGB32();
  return '#${argb.toRadixString(16).padLeft(8, '0')}';
}

int _rgb(Color c) => c.toARGB32() & 0xFFFFFF;

/// Every colour a widget under [roots] is given, in [theme], in the order
/// of the tree, at the nearest string key above it: the words and the
/// strike of a text, a field's words, the colour of an icon or a sign, the
/// fill and the line of a box, a [ColoredBox], a [Material], a bar of
/// progress.
List<_Ink> _inks(ThemeData theme, Iterable<Element> roots) {
  final out = <_Ink>[];
  final inks = {
    _rgb(panelGround(theme.brightness)),
    _rgb(theme.colorScheme.onSurface),
  };
  final text = theme.textTheme;
  final loud = {
    _rgb(theme.colorScheme.onSurface),
    for (final style in [
      text.bodySmall,
      text.bodyMedium,
      text.bodyLarge,
      text.titleSmall,
      text.titleMedium,
      text.labelSmall,
      text.labelMedium,
    ])
      if (style?.color case final colour?) _rgb(colour),
  };
  void add(String at, String what, Color? c, _Role role) {
    if (c == null || c.a == 0) return;
    out.add((at: at, what: what, colour: c, role: role));
  }

  void visit(
    Element e,
    String at, {
    Color? fill,
    required bool solid,
    required bool name,
  }) {
    final w = e.widget;
    var here = at;
    if (w.key case ValueKey<String>(:final value)) {
      // The line under a tab's heading is the window's, under the plate.
      if (value == 'tracker-heading-rule') return;
      here = value;
    }
    final inName = name || w is SessionName;
    // A solid fill is a pill's on a plate, the stage now's, the mode
    // chosen's: not a plate's or a card's ground.
    final onSolid =
        solid ||
        w is TrackerPill && w.onPlate ||
        w is TrackerStageNow ||
        w is TrackerModeToggle ||
        here.endsWith('-line-stage');
    _Role ink(Color? colour, {bool words = false}) => switch ((colour, fill)) {
      (final colour?, final fill?)
          when onSolid &&
              inks.contains(_rgb(colour)) &&
              _rgb(trackerPillInk(theme, fill)) == _rgb(colour) =>
        _Role.onFill,
      _ when inName => _Role.session,
      (final colour?, _) when words && loud.contains(_rgb(colour)) =>
        _Role.loud,
      _ => _Role.plain,
    };
    final ground = here == 'tracker-heading' ? _Role.field : _Role.plain;
    Color? opaque(Color? colour) =>
        colour != null && colour.a == 1 ? colour : null;
    var under = fill;
    switch (w) {
      case RichText(:final text):
        void span(InlineSpan s) {
          if (s is! TextSpan) return;
          final t = s.text;
          if (t != null && t.trim().isNotEmpty) {
            final colour = s.style?.color;
            add(here, 'text "$t"', colour, ink(colour, words: true));
            if (s.style?.decoration case final line?
                when line != TextDecoration.none) {
              final strike = s.style?.decorationColor;
              add(here, 'strike "$t"', strike, ink(strike));
            }
          }
          for (final child in s.children ?? const <InlineSpan>[]) {
            span(child);
          }
        }
        span(text);
      case EditableText(:final style, :final controller):
        add(here, 'field "${controller.text}"', style.color, _Role.plain);
      case Icon(:final icon, :final color):
        final colour = color ?? IconTheme.of(e).color;
        add(here, 'icon ${icon?.codePoint}', colour, ink(colour));
      case AgentMark(:final sign, :final color):
        final colour = color ?? IconTheme.of(e).color;
        add(here, 'mark ${sign.name}', colour, ink(colour));
      case VendorMark(:final vendor, :final color):
        add(here, 'vendor ${vendor.name}', color, _Role.plain);
      case BlockFoldMark(:final color):
        final colour = color ?? IconTheme.of(e).color;
        add(here, 'fold', colour, ink(colour));
      case DecoratedBox(:final BoxDecoration decoration, :final position):
        add(here, 'box fill', decoration.color, ground);
        if (position == DecorationPosition.background) {
          under = opaque(decoration.color) ?? under;
        }
        if (decoration.border case final Border border) {
          for (final (side, line) in [
            ('top', border.top),
            ('right', border.right),
            ('bottom', border.bottom),
            ('left', border.left),
          ]) {
            if (line.style != BorderStyle.none) {
              add(here, 'box $side line', line.color, _Role.plain);
            }
          }
        }
      case ColoredBox(:final color):
        add(here, 'fill', color, ground);
        under = opaque(color) ?? under;
      case Material(:final color, :final type)
          when type != MaterialType.transparency:
        add(here, 'material', color, _Role.plain);
        under = opaque(color) ?? under;
      case LinearProgressIndicator(:final color, :final backgroundColor):
        add(here, 'progress', color, _Role.plain);
        add(here, 'progress ground', backgroundColor, _Role.plain);
      default:
    }
    e.visitChildren(
      (c) => visit(c, here, fill: under, solid: onSolid, name: inName),
    );
  }

  for (final root in roots) {
    visit(root, '', solid: false, name: false);
  }
  return out;
}

/// The colours that are not the plate's to give, from the code's own
/// sources: the colours of meaning — work, calling, error, the tick and the
/// cross of the stages, Claude's sign, a link, the kinds' signs, a tag the
/// filter ticks — and the Archive block's, round a closed task's chip.
/// Compared with no alpha: a contour draws its colour let through.
Set<int> _meaning(ThemeData theme, Map<CompactBlockKind, DrawerColour> blocks) {
  final b = theme.brightness;
  return {
    for (final colour in [
      markMoving(b),
      markCalling(b),
      theme.colorScheme.error,
      sectionHueColour(SectionHue.green, b),
      sectionHueColour(SectionHue.red, b),
      claudeColour,
      claudeTheme(b).link,
      for (final type in TrackerTypeKey.standard)
        trackerTypeColour(null, type, b),
      theme.colorScheme.primary,
      _paint(blocks[CompactBlockKind.trackerArchive]).colour(b),
    ])
      _rgb(colour),
  };
}

SectionPaint _paint(DrawerColour? colour) => switch (colour?.hue) {
  final hue? => SectionPaint(hue: hue, step: 0, byOwner: true),
  null => defaultSectionPaint,
};

/// The colours of the plates [blocks] paint — each block's, the grey of
/// one with none, a section inside them a step or two on.
List<Color> _plates(Brightness b, Map<CompactBlockKind, DrawerColour> blocks) {
  final paints = [
    defaultSectionPaint,
    for (final colour in blocks.values) _paint(colour),
  ];
  return [
    for (final paint in paints) ...[
      paint.colour(b),
      paint.nested.colour(b),
      paint.nested.nested.colour(b),
    ],
  ];
}

/// The colours of the Agents block's fractions on a plate in [blocks] —
/// its quiet words, the quieter ones, its card's quiet colour, the count on
/// a section's heading — but those the tracker's own fraction gives too:
/// at 0.1 the quiet words' are the tracker's ([trackerQuiet]). A colour of
/// these says the Agents block's fraction where the tracker's should be.
Set<int> _forbidden(
  ThemeData theme,
  Map<CompactBlockKind, DrawerColour> blocks,
) {
  final small = theme.textTheme.bodySmall;
  final osv = theme.colorScheme.onSurfaceVariant;
  final plates = _plates(theme.brightness, blocks);
  final allowed = {
    for (final tint in plates) ...[
      _rgb(trackerQuiet(theme, tint)),
      _rgb(trackerQuietState(theme, tint)),
    ],
  };
  return {
    for (final tint in plates)
      for (final colour in [
        quietIn(theme, small, tint)!.color!,
        quietIn(theme, small, tint, further: true)!.color!,
        cardTheme(theme, tint).colorScheme.onSurfaceVariant,
        Color.lerp(osv, tint, countTint)!,
      ])
        if (!allowed.contains(_rgb(colour))) _rgb(colour),
  };
}

/// Whether [one], drawn in [blocks], may stay as it is in the other
/// palette: a colour of meaning, the ink on a solid fill, the theme's loud
/// words, a session's name, the window's field round a tab's plate.
bool _excused(_Ink one, ThemeData theme, Set<int> meaning) {
  final rgb = _rgb(one.colour);
  if (meaning.contains(rgb)) return true;
  return switch (one.role) {
    _Role.onFill || _Role.loud || _Role.session => true,
    _Role.field => rgb == _rgb(panelGround(theme.brightness)),
    _Role.plain => false,
  };
}

/// Draws the place [pump] makes in [b] in the two palettes and checks the
/// colours under [roots]: each must move with the plate's, but those
/// [_excused]; none may be one of the Agents block's fractions
/// ([_forbidden]). Fails with the list of what stayed.
Future<void> expectTintFollows(
  WidgetTester tester,
  Brightness b,
  Future<void> Function(Map<CompactBlockKind, DrawerColour> blocks) pump,
  Finder roots, {
  required String place,
}) async {
  final theme = _theme(b);
  final drawn = <List<_Ink>>[];
  for (final blocks in [_one, _other]) {
    await tester.pumpWidget(const SizedBox.shrink());
    await pump(blocks);
    expect(roots, findsAtLeastNWidgets(1), reason: place);
    drawn.add(_inks(theme, roots.evaluate()));
  }
  final [one, other] = drawn;
  expect(
    [for (final ink in other) '${ink.at} ${ink.what}'],
    [for (final ink in one) '${ink.at} ${ink.what}'],
    reason: '$place: the same place in both palettes',
  );
  expect(one.length, greaterThan(10), reason: '$place: colours to check');
  final meaning = _meaning(theme, _one).union(_meaning(theme, _other));
  final stayed = [
    for (final (index, ink) in one.indexed)
      if (_rgb(ink.colour) == _rgb(other[index].colour) &&
          !_excused(ink, theme, meaning))
        '${ink.at} | ${ink.what} | ${_hex(ink.colour)}',
  ];
  expect(stayed, isEmpty, reason: '$place: colours that do not follow');
  final agents = [
    for (final (ink, blocks) in [
      for (final ink in one) (ink, _one),
      for (final ink in other) (ink, _other),
    ])
      if (_forbidden(theme, blocks).contains(_rgb(ink.colour)))
        '${ink.at} | ${ink.what} | ${_hex(ink.colour)}',
  ];
  expect(agents, isEmpty, reason: '$place: the Agents block\'s fractions');
}

Finder _keyed(RegExp pattern) => find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => pattern.hasMatch(value),
    _ => false,
  },
);

// ---------------------------------------------------------------- test

void main() {
  for (final b in Brightness.values) {
    group('everything on a plate follows its colour, ${b.name}', () {
      for (final view in HeldView.values) {
        testWidgets('the Conversation, ${view.name}', (tester) async {
          addTearDown(tester.view.reset);
          final env = await _setup(tester);
          await expectTintFollows(
            tester,
            b,
            (blocks) => _conversation(tester, env, b, blocks, view),
            _keyed(RegExp(r'^held-\d+-(plate|line-plate|section)$')),
            place: 'the Conversation, ${view.name}',
          );
          await _teardown(tester, env);
        });
      }

      for (final (name, number, folder, tags) in [
        ('a task in its epic', 264, false, false),
        ('a task, its folder edited', 264, true, false),
        ('a task, its tags edited', 264, false, true),
        ('a task at work, held by codex', 262, false, false),
        ('a loose task', 271, false, false),
        ('an archived task', 236, false, false),
        ('an epic', 207, false, false),
        ('a release', 10, false, false),
      ]) {
        testWidgets('the tab of $name', (tester) async {
          addTearDown(tester.view.reset);
          final env = await _setup(tester);
          await expectTintFollows(
            tester,
            b,
            (blocks) => _tab(
              tester,
              env,
              b,
              blocks,
              number: number,
              folder: folder,
              tags: tags,
            ),
            _keyed(RegExp(r'^(tracker-heading|tracker-archived-banner)$')),
            place: 'the tab of $name',
          );
          await _teardown(tester, env);
        });
      }

      for (final (name, shown) in [
        ('In progress, To Do, Releases', _workingBlocks),
        ('Deferred, Archive, Releases', _restingBlocks),
      ]) {
        testWidgets('To Do: $name', (tester) async {
          addTearDown(tester.view.reset);
          final env = await _setup(tester);
          await expectTintFollows(
            tester,
            b,
            (blocks) => _todo(tester, env, b, blocks, shown: shown),
            find.byType(TrackerRows),
            place: 'To Do: $name',
          );
          await _teardown(tester, env);
        });
      }

      testWidgets('To Do: the cards of a task, an epic and a release', (
        tester,
      ) async {
        addTearDown(tester.view.reset);
        final env = await _setup(tester);
        await expectTintFollows(
          tester,
          b,
          (blocks) => _todo(
            tester,
            env,
            b,
            blocks,
            shown: _workingBlocks,
            hovers: [
              'tracker-epic-head-207-rework',
              'tracker-row-207-rework/262-pickers',
              'tracker-row-270-dock',
              'tracker-release-head-10-release',
            ],
          ),
          _keyed(RegExp(r'^card-')),
          place: 'To Do: the cards',
        );
        await _teardown(tester, env);
      });
    });
  }

  // §5.4 of the design of task 265: a block with no colour chosen stays
  // grey — its grey is its colour.
  testWidgets('a block of no colour keeps its grey', (tester) async {
    addTearDown(tester.view.reset);
    final env = await _setup(tester);
    for (final b in Brightness.values) {
      await tester.pumpWidget(const SizedBox.shrink());
      await _todo(tester, env, b, const {}, shown: _workingBlocks);
      final theme = _theme(b);
      final grey = defaultSectionPaint.colour(b);
      final pill = tester.widget<TrackerPill>(
        find.byKey(const ValueKey('tracker-pill-271')),
      );
      expect(pill.colour, trackerQuietState(theme, grey), reason: b.name);
      expect(
        pill.colour,
        Color.lerp(theme.colorScheme.onSurfaceVariant, grey, trackerQuietLean),
        reason: b.name,
      );
      final section =
          tester
                  .widget<DecoratedBox>(
                    find.byKey(const ValueKey('tracker-release-10-release')),
                  )
                  .decoration
              as BoxDecoration;
      final inside = defaultSectionPaint.nested.colour(b);
      expect(section.color, tintedGround(theme, inside, depth: 1));
      expect(section.border, isNull);
    }
    await _teardown(tester, env);
  });
}
