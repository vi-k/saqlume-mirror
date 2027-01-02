import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart' show actionLog;
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeDarkTheme;
import 'package:saqlume/console/bottom_memory.dart';
import 'package:saqlume/console/bottom_terminal.dart';
import 'package:saqlume/console/chosen_ways.dart' show chosenWays;
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/console/console_font.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/console_pty.dart';
import 'package:saqlume/console/console_session.dart';
import 'package:saqlume/console/console_view.dart';
import 'package:saqlume/console/conversation_prompt.dart'
    show
        ConversationPrompt,
        conversationPromptDrafts,
        promptDraftKey,
        takeBackSends;
import 'package:saqlume/console/conversation_view.dart' show ConversationView;
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/drawer_menu.dart';
import 'package:saqlume/console/field_choice.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/history_list.dart';
import 'package:saqlume/console/history_slot.dart';
import 'package:saqlume/console/pasted_paths.dart';
import 'package:saqlume/console/picker_card.dart';
import 'package:saqlume/console/picker_drafts.dart';
import 'package:saqlume/console/project_history.dart';
import 'package:saqlume/console/prompt_drafts.dart'
    show PromptDraft, PromptDrafts;
import 'package:saqlume/console/prompt_pictures.dart' show promptPasteFolder;
import 'package:saqlume/console/sent_prompts.dart';
import 'package:saqlume/console/session_words.dart' show HeldTasks;
import 'package:saqlume/console/shell_place.dart';
import 'package:saqlume/console/shell_terminal.dart';
import 'package:saqlume/console/shell_view.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/conversation.dart'
    show ConversationEntry, ConversationEntryKind, conversationEntriesFromJson;
import 'package:saqlume/core/model/pending_picker.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart' show MdLook;
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_inline.dart' show MdInk;
import 'package:saqlume/panel/blocks/agent_marks.dart' show AgentMark;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/session_sections.dart';
import 'package:saqlume/panel/compact_block.dart' show headingBand;
import 'package:saqlume/tracker/tracker_answer.dart';
import 'package:saqlume/window/edit_menu.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:xterm2/xterm.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/action_log_heard.dart';
import '../support/claude_screens.dart';
import '../support/fake_bottom_store.dart';
import '../support/fake_console_pty.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
const _meta = LogicalKeyboardKey.metaLeft;

final class _Opener implements LinkOpener {
  final opened = <Uri>[];

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return true;
  }

  /// The files «Show in Finder» asked to be selected.
  final selected = <String>[];

  @override
  Future<bool> select(String path) async {
    selected.add(path);
    return true;
  }
}

/// A conductor on a fake world and the window's centre around its console.
final class _Rig {
  _Rig([FakeConsoleWorld? world, this.holds])
    : world = world ?? FakeConsoleWorld();

  final bool Function(ConsoleSession console)? holds;

  final FakeConsoleWorld world;
  final opener = _Opener();
  var beeps = 0;

  /// Presses on «Закрыть» under a failed launch: the centre's to answer.
  var closes = 0;

  /// Folders of the case's own on the disk, which the links find too.
  final folders = <String>{};

  /// The files of a project a name without its folders is looked for in.
  Future<List<String>> Function(String root, String tail) projectFiles = (
    _,
    _,
  ) async => const [];
  late final conductor = ConsoleConductor(
    runtime: world.runtime(),
    holds: holds,
  );
  late final bottoms = BottomMemory(store: FakeBottomStore());

  /// What the console tells the panel of its project.
  late final shownProject = ShownProject();

  late final window = WindowController(memory: ListMemory());
  var _windowTorn = false;

  late final links = ConsoleLinks(
    opener: opener,
    home: '/Users/owner',
    hostNames: const {'owner-mac'},
    note: world.journal.add,
    exists: (path) =>
        const {
          '/Users/owner/work/panel',
          '/Users/owner/work/panel/docs/handoff.md',
        }.contains(path) ||
        folders.contains(path),
    beep: () => beeps++,
    find: (root, tail) => projectFiles(root, tail),
  );

  /// The row of the console's job, as the centre finds it in the snapshot.
  AgentSession? session;

  /// What the window tells of the Agents block's sections, the centre
  /// standing under none when left out.
  SessionSections? sections;

  /// Whether the handles' menus stand, as the centre gives them
  /// ([DrawerColoursScope]) with the window's colours.
  var drawerMenus = false;

  /// History round the console, as the window's hands its page down
  /// ([HistorySlot]).
  var history = false;

  /// History's tab shown over the whole agent ([HistorySlot.full]), with
  /// [history] set.
  var historyFull = false;

  /// The tasks the session holds, as History hands them down with
  /// [history] set ([HistorySlot.held]).
  HeldTasks? held;

  /// How high their plates may stand, as the window keeps it, and those of
  /// its other sessions ([HistorySlot.headerLines]).
  final headerLines = ValueNotifier<int?>(null);
  var headersBeside = const <int>[];

  /// History's own prompt at its foot over the whole agent
  /// ([HistorySlot.prompt]), a stand-in that takes the keys by
  /// [promptKeys].
  var historyPrompt = false;
  late final promptKeys = FocusNode(debugLabel: 'fake-history-prompt');

  /// The fields that stand at History's foot, in place of the stand-in.
  Widget? historyFields;

  /// The bottoms of the window's other sessions, by their ids, as the
  /// centre gives them ([ConsoleView.beside]).
  var beside = const <String>[];

  /// History's page of words, which takes no keys and hands what it
  /// chooses to the console ([HistorySlot.chosen]); none, a stand-in.
  String? historyText;
  MdGridChosen? historyChosen;
  QuotePlace? historyQuote;

  /// The whole of History's page, in place of the stand-in.
  Widget? historyPage;

  /// A terminal codex runs in, shown in place of the conductor's console
  /// ([ShellView]).
  ShellTerminal? codex;

  /// The ground of History's page, standing in for the drawer's.
  static const historyGround = Color(0xFF123456);

  /// The line between History's page and the summary, standing in for the
  /// tasks' colour.
  static const historyRule = Color(0xFF00AA00);

  Future<void> pump(
    WidgetTester tester, {
    ThemeMode mode = ThemeMode.light,
    Size? size,
    String? font,
  }) async {
    addTearDown(world.cleanUp);
    // Once, for a case that pumps twice.
    if (!_windowTorn) {
      addTearDown(window.dispose);
      addTearDown(shownProject.dispose);
      addTearDown(promptKeys.dispose);
      addTearDown(headerLines.dispose);
    }
    _windowTorn = true;
    Widget centre = ListenableBuilder(
      listenable: Listenable.merge([conductor, window]),
      builder: (context, _) => switch (conductor.shown) {
        _ when codex != null => ShellView(
          key: ObjectKey(codex),
          terminal: codex!,
          links: links,
          codex: true,
          conductor: conductor,
          bottoms: bottoms,
          beside: beside,
          session: session,
        ),
        final console? => ConsoleView(
          key: ObjectKey(console),
          console: console,
          conductor: conductor,
          links: links,
          bottoms: bottoms,
          beside: beside,
          shownProject: shownProject,
          onCloseLaunch: () => closes++,
          session: session,
        ),
        null => const SizedBox.shrink(),
      },
    );
    if (drawerMenus) {
      final inner = centre;
      centre = ListenableBuilder(
        listenable: window,
        builder: (context, _) => DrawerColoursScope(
          chosen: window.layout.drawerColours,
          onChoose: window.setDrawerColour,
          child: inner,
        ),
      );
    }
    if (history) {
      final inner = centre;
      centre = ValueListenableBuilder(
        valueListenable: headerLines,
        builder: (context, lines, _) => HistorySlot(
          full: historyFull,
          held: held,
          headerLines: lines,
          onHeaderLines: (lines) => headerLines.value = lines,
          headersBeside: () => headersBeside,
          chosen: historyChosen,
          rule: historyRule,
          prompt: historyPrompt
              ? Focus(
                  focusNode: promptKeys,
                  child: const SizedBox(
                    key: Key('fake-history-prompt'),
                    height: 30,
                  ),
                )
              : historyFields,
          ground: historyGround,
          page: historyFull
              ? SizedBox.expand(
                  key: const Key('fake-history-page'),
                  child: switch (historyText) {
                    _ when historyPage != null => historyPage,
                    final text? => MdGridView(
                      text: text,
                      look: MdLook.text,
                      links: links,
                      chosen: historyChosen,
                      quoteTo: () => historyQuote,
                      findable: true,
                    ),
                    null => null,
                  },
                )
              : null,
          child: inner,
        ),
      );
    }
    centre = ConsoleFont(style: consoleTextStyleFor(font), child: centre);
    if (sections case final sections?) {
      centre = SessionSectionsScope(notifier: sections, child: centre);
    }
    if (size != null) {
      centre = Align(
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(size: size, child: centre),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        theme: ThemeData(brightness: Brightness.light),
        darkTheme: ThemeData(brightness: Brightness.dark),
        themeMode: mode,
        themeAnimationDuration: Duration.zero,
        home: Scaffold(body: centre),
      ),
    );
    await tester.pump();
  }

  /// [job] opened in the centre, its viewer started.
  Future<FakeConsolePty> open(WidgetTester tester, String job) async {
    conductor.open(job);
    await tester.pump();
    await tester.pump();
    return world.ptys.last;
  }

  /// A launch of `claude --bg` in the centre, its pty made.
  Future<FakeConsolePty> launch(WidgetTester tester) async {
    conductor.launch(_panel);
    await tester.pump();
    await tester.pump();
    return world.ptys.last;
  }

  /// The middle of [column] × [row] of the view.
  Offset cell(WidgetTester tester, int column, int row) {
    final size = consoleCell();
    return tester.getTopLeft(find.byType(TerminalView)) +
        Offset((column + 0.5) * size.width, (row + 0.5) * size.height);
  }

  /// With [command] held, or Control ([control]), Linux's Command-click.
  Future<void> click(
    WidgetTester tester,
    Offset at, {
    bool command = false,
    bool control = false,
  }) => _clicked(tester, at, command, control: control);
}

Future<void> _clicked(
  WidgetTester tester,
  Offset at,
  bool command, {
  bool control = false,
}) async {
  if (command) await tester.sendKeyDownEvent(_meta, platform: 'macos');
  if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.tapAt(at, kind: PointerDeviceKind.mouse);
  // Past the wait for a double click, so the tap is taken as one.
  await tester.pump(const Duration(milliseconds: 500));
  if (command) await tester.sendKeyUpEvent(_meta, platform: 'macos');
  if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

/// Shift's key typing «Group Next», as xkb's grp:alt_shift_toggle has it
/// after Alt, going [down] or up in the keyboard's state.
void _groupNext({required bool down}) {
  const physical = PhysicalKeyboardKey.shiftLeft;
  const logical = LogicalKeyboardKey.groupNext;
  HardwareKeyboard.instance.handleKeyEvent(
    down
        ? const KeyDownEvent(
            physicalKey: physical,
            logicalKey: logical,
            timeStamp: Duration.zero,
          )
        : const KeyUpEvent(
            physicalKey: physical,
            logicalKey: logical,
            timeStamp: Duration.zero,
          ),
  );
}

/// Claude Code's mouse on, SGR as it asks, on the alternate screen, and a
/// link in the top left corner the way Claude Code writes one.
const _claudeMouseAndLink =
    '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
    '\x1b]8;;https://example.com/TT-1\x07TT-1\x1b]8;;\x07';

const _panel = LaunchRequest(
  folder: '/Users/owner/work/panel',
  storage: '/Users/owner/.claude-auth-1',
);

/// The bar under a failed launch, by its buttons.
final _again = find.byKey(const Key('console-launch-again'));
final _close = find.byKey(const Key('console-launch-close'));

/// The bottom terminal's height for [share] of the room: its whole rows,
/// a hair over, the rest of the last row going to the agent over it
/// («можешь выравнить высоту терминала по высоте строк?», the owner,
/// 2026-11-09). Within a point of [share] before the rows, as the strip's
/// own sums run.
Matcher _wholeRowsOf(double share) {
  final row = consoleCell().height;
  return allOf(
    lessThanOrEqualTo(share + 1),
    greaterThan(share - row - 1),
    predicate<double>((height) => height % row < 0.02, 'whole rows of $row'),
  );
}

/// The folders of the tasks a session holds, and no tasks to draw.
final class _TaskFolders extends ChangeNotifier implements HeldTasks {
  _TaskFolders(this.folders);

  @override
  List<MdTaskFolder> folders;

  @override
  Future<void>? get foldersPending => pending;

  /// The snapshots of tasks held before still coming
  /// ([HeldTasks.foldersPending]).
  Future<void>? pending;

  @override
  Widget board(BuildContext context, {required EdgeInsets padding}) =>
      const SizedBox.shrink();

  @override
  String get said => '';
}

/// The plates of the tasks a session holds, stood in for by [said].
final class _Board extends ChangeNotifier implements HeldTasks {
  _Board(this.said);

  static const words = Key('held-board-words');

  @override
  final String said;

  @override
  List<MdTaskFolder> get folders => const [];

  @override
  Future<void>? get foldersPending => null;

  @override
  Widget board(BuildContext context, {required EdgeInsets padding}) => Padding(
    padding: padding,
    child: Text(said, key: words),
  );
}

/// Plates [height] points high, [presses] counting the presses on them.
final class _Plates extends ChangeNotifier implements HeldTasks {
  _Plates(this._height);

  double _height;
  var presses = 0;

  /// None at 0.
  set height(double height) {
    _height = height;
    notifyListeners();
  }

  @override
  String get said => _height == 0 ? '' : '#629 the header';

  @override
  List<MdTaskFolder> get folders => const [];

  @override
  Future<void>? get foldersPending => null;

  @override
  Widget board(BuildContext context, {required EdgeInsets padding}) =>
      GestureDetector(
        onTap: () => presses++,
        child: ListenableBuilder(
          listenable: this,
          builder: (context, _) =>
              Container(color: Colors.amber, height: _height),
        ),
      );
}

/// A picker that asks one question, with the owner's own answer under it.
final _ownPicker = PendingPicker(
  id: 'p1',
  sessionId: 's1',
  since: DateTime.utc(2026, 12, 4),
  questions: const [
    PickerQuestion(
      question: 'Какой цвет?',
      options: [PickerOption(label: 'Красный')],
    ),
  ],
);

/// The Conversation over a console, its page's words, the plates and the
/// fields at its foot: what is chosen in one, and what Command-C takes.
final class _CopyStand {
  _CopyStand(this.tester, {required this.codex}) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        _copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    addTearDown(chosen.dispose);
  }

  final WidgetTester tester;
  final bool codex;
  final chosen = MdGridChosen();
  final _copied = <String>[];
  late final _Rig rig;

  FakeConsolePty get pty => rig.world.ptys.last;
  Finder get _grid => find.byType(MdGridView);

  Future<void> show(Widget fields) async {
    rig = _Rig()
      ..session = AgentSession.fromJson({
        ...agentSessionJson(
          vendor: codex ? 'codex' : 'claude',
          name: 'panel',
          jobId: codex ? null : 'aaaaaaaa',
        ),
      })
      ..history = true
      ..historyFull = true
      ..historyText = 'слова беседы'
      ..held = _Board('writing the field test')
      ..historyChosen = chosen
      ..historyFields = fields;
    if (codex) rig.codex = rig.conductor.openTerminal('/tmp');
    await rig.pump(tester, size: const Size(800, 600));
    if (codex) {
      await tester.pump(const Duration(seconds: 1));
    } else {
      await rig.open(tester, 'aaaaaaaa');
    }
    await tester.pump();
    tester.state<MdGridViewState>(_grid).openFind();
    await tester.pump();
  }

  /// Another session's console in place of the one shown.
  Future<void> another() async {
    if (codex) {
      rig.codex = rig.conductor.openTerminal('/tmp');
      await rig.pump(tester, size: const Size(800, 600));
      await tester.pump(const Duration(seconds: 1));
    } else {
      await rig.open(tester, 'bbbbbbbb');
    }
    await tester.pump();
    tester.state<MdGridViewState>(_grid).openFind();
    await tester.pump();
  }

  /// A field whose draft is «мой ответ», chosen [whole] or with the cursor
  /// after it: the picker's own answer, shown as [show] says, or the
  /// [prompt], which till then is another conversation's.
  ({Widget fields, Finder input, ValueNotifier<bool> show}) comeBack({
    required bool whole,
    required bool prompt,
  }) {
    final show = ValueNotifier(false);
    addTearDown(show.dispose);
    const text = 'мой ответ';
    final base = whole ? 0 : text.length;
    if (prompt) {
      final keys = FocusNode();
      addTearDown(keys.dispose);
      addTearDown(conversationPromptDrafts.clear);
      AgentSession of(String key) => AgentSession.fromJson({
        ...agentSessionJson(id: key),
        'conversation': {'key': 'claude:$key', 'length': 1},
      });
      final back = of('back');
      conversationPromptDrafts.put(
        promptDraftKey(back),
        PromptDraft(text, base: base, extent: text.length),
      );
      return (
        fields: ValueListenableBuilder(
          valueListenable: show,
          builder: (_, shown, _) => ConversationPrompt(
            session: shown ? back : of('other'),
            focusNode: keys,
            chosen: chosen,
          ),
        ),
        input: input(const ValueKey('conversation-prompt-field')),
        show: show,
      );
    }
    final folder = Directory.systemTemp.createTempSync('picker-back');
    addTearDown(() => folder.deleteSync(recursive: true));
    final drafts = PickerDrafts(folder.path)
      ..keep(
        _ownPicker.sessionId,
        PickerDraft(
          questions: [_ownPicker.questions.single.question],
          picked: const [{}],
          own: const [text],
          focus: 0,
          selection: (base: base, extent: text.length),
          since: _ownPicker.since,
        ),
      );
    return (
      fields: ValueListenableBuilder(
        valueListenable: show,
        builder: (_, shown, _) => shown
            ? PickerCard(
                picker: _ownPicker,
                drafts: drafts,
                onAnswer: (_) async => true,
              )
            : const SizedBox.shrink(),
      ),
      input: input(const ValueKey('picker-own-0')),
      show: show,
    );
  }

  Finder input(Key field) => find.descendant(
    of: find.byKey(field),
    matching: find.byType(EditableText),
    matchRoot: true,
  );

  Future<void> _command(LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(_meta, platform: 'macos');
    await tester.sendKeyEvent(key, platform: 'macos');
    await tester.sendKeyUpEvent(_meta, platform: 'macos');
    await tester.pump();
  }

  /// What Command-C in [input] copies, after Command-A with [all].
  Future<List<String>> copied(Finder input, {bool all = true}) async {
    _copied.clear();
    tester.widget<EditableText>(input).focusNode.requestFocus();
    await tester.pump();
    if (all) await _command(LogicalKeyboardKey.keyA);
    await _command(LogicalKeyboardKey.keyC);
    final byKey = [..._copied];
    _copied.clear();
    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(_copied, byKey, reason: 'Edit → Copy');
    return byKey;
  }

  Future<void> _drag(Offset from, Offset to) async {
    // No double click with the press before.
    await tester.pump(const Duration(seconds: 1));
    final mouse = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await mouse.moveTo(to);
    await tester.pump();
    await mouse.up();
    await mouse.removePointer();
    await tester.pump();
  }

  Future<void> choosePlates() async {
    final line = tester.getRect(find.byKey(_Board.words));
    await _drag(
      line.centerLeft + const Offset(1, 0),
      line.centerRight - const Offset(1, 0),
    );
    expect(chosen.isChosen, isFalse);
  }

  /// The page's first word, under its find bar.
  Future<void> choosePage() async {
    final cell = mdGridUnder(tester, _grid).cellSize;
    final start =
        tester.getTopLeft(
          find.descendant(
            of: _grid,
            matching: find.byKey(const ValueKey('markdown-grid')),
          ),
        ) +
        Offset(RenderMdGrid.inset, cell.height / 2);
    await _drag(start, start + Offset(5 * cell.width, 0));
    expect(chosen.isChosen, isTrue);
  }

  /// The case's end: no key went to the program.
  Future<void> leave() async {
    expect(pty.written.join(), '', reason: 'the keys went to no program');
    if (!codex) return;
    for (final pty in rig.world.ptys) {
      pty.leave();
    }
    await tester.pump();
  }
}

void main() {
  /// A console whose bottom terminal runs a command stays when its viewer
  /// ends: the others close (the conductor's cases).
  testWidgets('a held viewer that left by itself leaves the closed line and '
      'its button', (tester) async {
    final rig = _Rig(null, (_) => true);
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    final first = rig.conductor.shown!;

    pty.leave();
    await tester.pump();
    await tester.pump();

    expect(find.byType(TerminalView), findsNothing);
    expect(find.text('The conversation is closed'), findsOneWidget);
    await tester.tap(find.text('Connect again'));
    await tester.pump();
    await tester.pump();

    expect(rig.conductor.shown, isNot(same(first)));
    expect(rig.conductor.shown!.state, isA<ConsoleLive>());
    expect(rig.world.spawns, hasLength(2));
    expect(find.byType(TerminalView), findsOneWidget);
    expect(find.text('The conversation is closed'), findsNothing);
  });

  testWidgets('the failed line offers to try again', (tester) async {
    final rig = _Rig(FakeConsoleWorld(claude: null));
    await rig.pump(tester);
    rig.conductor.open('aaaaaaaa');
    await tester.pump();
    await tester.pump();

    expect(
      find.text(
        'Claude Code was not found: it is not in ~/.local/bin, and the '
        'login shell does not know it either',
      ),
      findsOneWidget,
    );
    rig.world
      ..claude = '/opt/homebrew/bin/claude'
      ..spawnThrows = true;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();

    expect(
      find.text('The console could not start Claude Code'),
      findsOneWidget,
    );
    rig.world.spawnThrows = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();

    expect(rig.conductor.shown!.state, isA<ConsoleLive>());
    expect(find.byType(TerminalView), findsOneWidget);
    expect(rig.conductor.consoles, hasLength(1));
  });

  testWidgets('a console on the fake pty draws its bytes at the size of its '
      'view', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');

    pty.say('saqlume console');
    await tester.pump();

    final console = rig.conductor.shown!;
    final grid = consoleGrid(tester.getSize(find.byType(TerminalView)));
    expect(console.terminal.buffer.lines[0].getText(), 'saqlume console');
    expect(pty.sizes.last, (columns: grid.columns, rows: grid.rows));
    expect(
      (console.terminal.viewWidth, console.terminal.viewHeight),
      (grid.columns, grid.rows),
    );
  });

  testWidgets('the console has no scroller and its room goes to the columns', (
    tester,
  ) async {
    final rig = _Rig();
    await rig.pump(tester);
    await rig.open(tester, 'aaaaaaaa');

    expect(
      find.byWidgetPredicate((widget) => widget is RawScrollbar),
      findsNothing,
    );
    expect(
      rig.conductor.shown!.terminal.viewWidth,
      consoleGrid(tester.getSize(find.byType(ConsoleView))).columns,
    );
  }, variant: _macOS);

  testWidgets('a Command-click opens the link and tells the program nothing', (
    tester,
  ) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(_claudeMouseAndLink);
    await tester.pump();
    pty.written.clear();

    await rig.click(tester, rig.cell(tester, 1, 0), command: true);

    expect(rig.opener.opened, [Uri.parse('https://example.com/TT-1')]);
    expect(pty.written.join(), '');
  }, variant: _macOS);

  testWidgets('Option-Command-R opens the conversation folder in the Finder '
      'and tells the agent nothing', (tester) async {
    final rig = _Rig(
      FakeConsoleWorld()..folders = {'aaaaaaaa': '/Users/owner/work/panel'},
    );
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    await tester.pump();
    pty.written.clear();

    await tester.sendKeyDownEvent(_meta, platform: 'macos');
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.altLeft,
      platform: 'macos',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR, platform: 'macos');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft, platform: 'macos');
    await tester.sendKeyUpEvent(_meta, platform: 'macos');
    await tester.pump();

    expect(rig.opener.opened, [Uri.directory('/Users/owner/work/panel')]);
    expect(pty.written.join(), '');
  }, variant: _macOS);

  testWidgets('on Linux a Control-click opens a path, as in Konsole, and '
      'Control-Alt-Shift-R the folder (task 111)', (tester) async {
    final rig = _Rig(
      FakeConsoleWorld()..folders = {'aaaaaaaa': '/Users/owner/work/panel'},
    );
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(
      '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
      '界 Read docs/handoff.md:12\r\n',
    );
    await tester.pump();
    pty.written.clear();

    await rig.click(tester, rig.cell(tester, 12, 0), command: true);
    expect(rig.opener.opened, isEmpty, reason: "Super is Plasma's");
    pty.written.clear();
    await rig.click(tester, rig.cell(tester, 12, 0), control: true);
    expect(rig.opener.opened, [
      Uri.file('/Users/owner/work/panel/docs/handoff.md'),
    ]);
    expect(pty.written.join(), '');

    for (final key in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.shiftLeft,
    ]) {
      await tester.sendKeyDownEvent(key);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    for (final key in [
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.controlLeft,
    ]) {
      await tester.sendKeyUpEvent(key);
    }
    await tester.pump();
    expect(rig.opener.opened.last, Uri.directory('/Users/owner/work/panel'));
    expect(pty.written.join(), '');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('on Linux Control-Alt-Shift-R opens the folder a terminal of '
      'the list stands in, with Shift typing «Group Next» as a layout '
      'switched by Alt+Shift has it (task 111)', (tester) async {
    final rig = _Rig()..folders.add('/Users/owner/work/panel');
    rig.codex = rig.conductor.openTerminal('/Users/owner/work/panel');
    await rig.pump(tester);
    await tester.pump(const Duration(seconds: 1));
    final shell = rig.world.ptys.last;
    shell.written.clear();

    // As the stand's Fedora sent it, xkb's grp:alt_shift_toggle: Shift
    // after Alt types ISO_Next_Group.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    // The test's simulator knows no Group Next on Linux: the keyboard holds
    // it straight, as the engine would tell it.
    _groupNext(down: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    _groupNext(down: false);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(rig.opener.opened, [Uri.directory('/Users/owner/work/panel')]);
    expect(shell.written.join(), '');
    shell.leave();
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a Command-click off the link tells the program nothing either', (
    tester,
  ) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(_claudeMouseAndLink);
    await tester.pump();
    pty.written.clear();

    await rig.click(tester, rig.cell(tester, 20, 0), command: true);

    expect(rig.opener.opened, isEmpty);
    expect(pty.written.join(), '');
  }, variant: _macOS);

  testWidgets('a plain click is the program press and release', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(_claudeMouseAndLink);
    await tester.pump();
    pty.written.clear();

    await rig.click(tester, rig.cell(tester, 0, 0));

    expect(rig.opener.opened, isEmpty);
    expect(pty.written.join(), '\x1b[<0;1;1M\x1b[<0;1;1m');
  }, variant: _macOS);

  testWidgets('a Command-click opens a path as the file in the conversation '
      'folder', (tester) async {
    final rig = _Rig(
      FakeConsoleWorld()..folders = {'aaaaaaaa': '/Users/owner/work/panel'},
    );
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    // A wide character first: the path's columns are not its indices.
    pty.say(
      '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
      '界 Read docs/handoff.md:12\r\n'
      'and docs/nowhere.md\r\n'
      '\x1b]8;;https://example.com/TT-1\x07TT-1\x1b]8;;\x07',
    );
    await tester.pump();
    pty.written.clear();

    await rig.click(tester, rig.cell(tester, 12, 0), command: true);
    await rig.click(tester, rig.cell(tester, 8, 1), command: true);
    await rig.click(tester, rig.cell(tester, 1, 2), command: true);

    expect(rig.opener.opened, [
      Uri.file('/Users/owner/work/panel/docs/handoff.md'),
      Uri.parse('https://example.com/TT-1'),
    ]);
    expect(rig.beeps, 1, reason: 'a path that names no file opens nothing');
    expect(
      rig.world.journal,
      containsAllInOrder([
        'console link: file',
        'console link: no file',
        'console link: address',
      ]),
    );
    expect(pty.written.join(), '');
  }, variant: _macOS);

  // Task 226: a session names a file `put_file` laid in its task by its
  // name alone, as History's page reads it (task 86): from the folders of
  // the tasks it holds before its own, a path with folders from its own
  // first. A Command-click in the console's terminal read it from the
  // session's folder alone, and the task's `requirements.md` did not open.
  group("a task's file named alone in the terminal", () {
    const task = '/Users/owner/work/tracker/226-task';
    const other = '/Users/owner/work/tracker/86-other';

    _Rig rigOf() =>
        _Rig(
            FakeConsoleWorld()
              ..folders = {'aaaaaaaa': '/Users/owner/work/panel'},
          )
          ..history = true
          ..held = _TaskFolders(const [
            (number: 226, folder: task),
            (number: 86, folder: other),
          ])
          ..folders.addAll(const {
            task,
            '$task/requirements.md',
            '$task/REVIEWREADME',
            '$task/review-1.md',
            '$task/docs/handoff.md',
            other,
            '$other/review-1.md',
          });

    testWidgets("a name alone opens the held task's file, a path with "
        "folders the session's", (tester) async {
      final rig = rigOf();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(
        '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
        'Wrote requirements.md\r\n'
        'see docs/handoff.md\r\n'
        'and nowhere.md\r\n'
        'code \x1b[34mREVIEWREADME\x1b[39m',
      );
      await tester.pump();

      await rig.click(tester, rig.cell(tester, 8, 0), command: true);
      await rig.click(tester, rig.cell(tester, 6, 1), command: true);
      await tester.pumpAndSettle();
      await rig.click(tester, rig.cell(tester, 6, 2), command: true);
      await tester.pumpAndSettle();
      await rig.click(tester, rig.cell(tester, 7, 3), command: true);
      await tester.pumpAndSettle();

      expect(rig.opener.opened, [
        Uri.file('$task/requirements.md'),
        Uri.file('/Users/owner/work/panel/docs/handoff.md'),
        Uri.file('$task/REVIEWREADME'),
      ]);
      expect(rig.beeps, 1, reason: 'a name in no task and not in the folder');
    }, variant: _macOS);

    // The review of task 226, round 1, finding 1: Claude Code writes a
    // Markdown link as OSC 8, its address the name alone, and the terminal
    // opened it from the session's folder.
    testWidgets("an OSC 8 link's name alone opens the held task's file", (
      tester,
    ) async {
      final rig = rigOf()
        ..folders.add('/Users/owner/work/panel/requirements.md');
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(
        '\x1b[?1049hWrote \x1b]8;;requirements.md\x1b\\plan\x1b]8;;\x1b\\ and '
        '\x1b]8;;https://example.com/TT-1\x07TT-1\x1b]8;;\x07',
      );
      await tester.pump();

      await rig.click(tester, rig.cell(tester, 7, 0), command: true);
      await tester.pumpAndSettle();
      await rig.click(tester, rig.cell(tester, 16, 0), command: true);
      await tester.pumpAndSettle();

      expect(rig.opener.opened, [
        Uri.file('$task/requirements.md'),
        Uri.parse('https://example.com/TT-1'),
      ]);
    }, variant: _macOS);

    // The same review, finding 3: a run of the terminal's colour with no
    // extension is a link only once a task's folder has it, as History's
    // page waits for words in backticks.
    testWidgets('a name with no extension waits for the snapshots', (
      tester,
    ) async {
      final gate = Completer<void>();
      final rig = rigOf();
      final held = rig.held! as _TaskFolders;
      final folders = held.folders;
      held
        ..folders = []
        ..pending = gate.future;
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say('\x1b[?1049hcode \x1b[34mREVIEWREADME\x1b[39m');
      await tester.pump();

      await rig.click(tester, rig.cell(tester, 7, 0), command: true);
      await tester.pump(const Duration(milliseconds: 250));
      held
        ..folders = folders
        ..pending = null;
      gate.complete();
      await tester.pumpAndSettle();

      expect(rig.opener.opened, [Uri.file('$task/REVIEWREADME')]);
    }, variant: _macOS);

    /// The snapshots of tasks held before still coming: no folders yet.
    Completer<void> coming(_TaskFolders held) {
      final gate = Completer<void>();
      held
        ..folders = []
        ..pending = gate.future;
      return gate;
    }

    void came(
      _TaskFolders held,
      Completer<void> gate,
      List<MdTaskFolder> folders,
    ) {
      held
        ..folders = folders
        ..pending = null;
      gate.complete();
    }

    String osc(String address, [String text = 'link']) =>
        '\x1b]8;;$address\x1b\\$text\x1b]8;;\x1b\\';

    // The review of task 226, round 2, finding 1: a file's name and its
    // line, `requirements.md:12`, is no scheme: the address was read from
    // the session's folder.
    testWidgets("an OSC 8 link's name and line opens the task's file there", (
      tester,
    ) async {
      final rig = rigOf()
        ..folders.add('/Users/owner/work/panel/requirements.md');
      final tabs = <(String, int?)>[];
      rig.links.tab = (path, {line, at, from}) {
        tabs.add((path, line));
        return true;
      };
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say('\x1b[?1049h${osc('requirements.md:12')}');
      await tester.pump();

      await rig.click(tester, rig.cell(tester, 1, 0), command: true);
      await tester.pumpAndSettle();

      expect(tabs, [('$task/requirements.md', 12)]);
      expect(rig.opener.opened, isEmpty);
    }, variant: _macOS);

    // The control of the same finding: what the tasks do not read opens
    // from the session's folder at once, while the snapshots are coming.
    testWidgets(
      'OSC 8 addresses outside the tasks open once from the session',
      (tester) async {
        const root = '/Users/owner/work/panel';
        const addresses = [
          'https://example.com/TT-1',
          'file://localhost$root/docs/handoff.md',
          '$root/docs/handoff.md',
          '~/work/panel/docs/handoff.md',
          'docs/handoff.md',
          'local.md',
        ];
        final rig = rigOf()..folders.add('$root/local.md');
        final held = rig.held! as _TaskFolders;
        final folders = held.folders;
        final gate = coming(held);
        await rig.pump(tester);
        final pty = await rig.open(tester, 'aaaaaaaa');
        pty.say('\x1b[?1049h${addresses.map(osc).join('\r\n')}');
        await tester.pump();
        for (var row = 0; row < addresses.length; row++) {
          await rig.click(tester, rig.cell(tester, 1, row), command: true);
        }
        final early = rig.opener.opened.toList();
        came(held, gate, folders);
        await tester.pumpAndSettle();

        expect(early, hasLength(5), reason: 'the name alone waits');
        expect(rig.opener.opened, [
          Uri.parse(addresses.first),
          for (var i = 0; i < 4; i++) Uri.file('$root/docs/handoff.md'),
          Uri.file('$root/local.md'),
        ]);
      },
      variant: _macOS,
    );

    // The same review, finding 2: in a table the console made out, a press
    // on a coloured name took the cell, and did not wait for the snapshots.
    testWidgets('a coloured name in a table waits for the snapshots', (
      tester,
    ) async {
      final rig = rigOf();
      final held = rig.held! as _TaskFolders;
      final folders = held.folders;
      final gate = coming(held);
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(
        '\x1b[?1049h'
        '┌──────┬──────────────┐\r\n'
        '│ file │ artifact     │\r\n'
        '├──────┼──────────────┤\r\n'
        '│ read │ \x1b[34mREVIEWREADME\x1b[39m │\r\n'
        '└──────┴──────────────┘',
      );
      await tester.pump();

      await rig.click(tester, rig.cell(tester, 11, 3), command: true);
      came(held, gate, folders);
      await tester.pumpAndSettle();

      expect(rig.opener.opened, [Uri.file('$task/REVIEWREADME')]);
    }, variant: _macOS);

    testWidgets('a name two held tasks have offers a menu of the tasks', (
      tester,
    ) async {
      final rig = rigOf();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say('\x1b[?1049h\x1b[?1002h\x1b[?1006hreview in review-1.md');
      await tester.pump();

      await rig.click(tester, rig.cell(tester, 12, 0), command: true);
      await tester.pumpAndSettle();
      expect(rig.opener.opened, isEmpty);
      expect(find.text('#226 review-1.md'), findsOneWidget);
      await tester.tap(find.text('#86 review-1.md'));
      await tester.pumpAndSettle();

      expect(rig.opener.opened, [Uri.file('$other/review-1.md')]);
    }, variant: _macOS);

    testWidgets("codex's terminal opens the held task's file too", (
      tester,
    ) async {
      final rig = rigOf();
      rig.codex = rig.conductor.openTerminal('/Users/owner/work/panel');
      await rig.pump(tester);
      await tester.pump(const Duration(seconds: 1));
      final shell = rig.world.ptys.last;
      // Over the shell's greeting, from the top left.
      shell.say('\x1b[2J\x1b[HWrote requirements.md');
      await tester.pump();

      await rig.click(tester, rig.cell(tester, 8, 0), command: true);
      await tester.pumpAndSettle();

      expect(rig.opener.opened, [Uri.file('$task/requirements.md')]);
      shell.leave();
      await tester.pump();
    }, variant: _macOS);

    testWidgets("codex's terminal opens an OSC 8 link's held task's file", (
      tester,
    ) async {
      final rig = rigOf()
        ..folders.add('/Users/owner/work/panel/requirements.md');
      rig.codex = rig.conductor.openTerminal('/Users/owner/work/panel');
      await rig.pump(tester);
      await tester.pump(const Duration(seconds: 1));
      final shell = rig.world.ptys.last;
      shell.say(
        '\x1b[2J\x1b[HWrote \x1b]8;;requirements.md\x1b\\plan\x1b]8;;\x1b\\',
      );
      await tester.pump();

      await rig.click(tester, rig.cell(tester, 7, 0), command: true);
      await tester.pumpAndSettle();

      expect(rig.opener.opened, [Uri.file('$task/requirements.md')]);
      shell.leave();
      await tester.pump();
    }, variant: _macOS);

    // Task 310: the right button reads a name as the Command-click does,
    // and as History's page offers it (task 86, proposal 3): the task's
    // file, a task each when two have the name. It offered the session's
    // file of the name, or the project's.
    Future<void> rightAt(WidgetTester tester, Offset at) async {
      await tester.tapAt(
        at,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String item) async {
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    testWidgets("the right button offers the held task's file", (tester) async {
      final rig = rigOf()
        ..folders.add('/Users/owner/work/panel/requirements.md');
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(
        '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
        'Wrote requirements.md\r\n'
        'code \x1b[34mREVIEWREADME\x1b[39m\r\n'
        'see ${osc('requirements.md', 'plan')}',
      );
      await tester.pump();
      pty.written.clear();

      await rightAt(tester, rig.cell(tester, 8, 0));
      await choose(tester, 'Open in Code Editor');
      await rightAt(tester, rig.cell(tester, 7, 1));
      await choose(tester, 'Open in Code Editor');
      await rightAt(tester, rig.cell(tester, 5, 2));
      await choose(tester, 'Open in Code Editor');

      expect(rig.opener.opened, [
        Uri.file('$task/requirements.md'),
        Uri.file('$task/REVIEWREADME'),
        Uri.file('$task/requirements.md'),
      ]);
      expect(pty.written.join(), '', reason: 'the program hears nothing');
    }, variant: _macOS);

    testWidgets('the right button on a name two held tasks have offers a '
        'task each', (tester) async {
      final rig = rigOf();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say('\x1b[?1049h\x1b[?1002h\x1b[?1006hreview in review-1.md');
      await tester.pump();

      await rightAt(tester, rig.cell(tester, 12, 0));
      final first = find.text('#226 review-1.md');
      final second = find.text('#86 review-1.md');
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      expect(tester.getRect(first).top, lessThan(tester.getRect(second).top));
      expect(find.text('Open in Code Editor'), findsNothing);
      await choose(tester, '#86 review-1.md');
      await choose(tester, 'Open in Code Editor');

      expect(rig.opener.opened, [Uri.file('$other/review-1.md')]);
    }, variant: _macOS);

    testWidgets("the right button's task let go, its file's item does "
        'nothing', (tester) async {
      final rig = rigOf();
      final held = rig.held! as _TaskFolders;
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say('\x1b[?1049h\x1b[?1002h\x1b[?1006hreview in review-1.md');
      await tester.pump();

      await rightAt(tester, rig.cell(tester, 12, 0));
      await choose(tester, '#86 review-1.md');
      held.folders = const [(number: 226, folder: task)];
      await choose(tester, 'Open in Code Editor');

      expect(rig.opener.opened, isEmpty);
      expect(rig.beeps, 1);
    }, variant: _macOS);

    testWidgets('the right button waits for the snapshots', (tester) async {
      final rig = rigOf();
      final held = rig.held! as _TaskFolders;
      final folders = held.folders;
      final gate = coming(held);
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(
        '\x1b[?1049h\x1b[?1002h\x1b[?1006hcode \x1b[34mREVIEWREADME\x1b[39m',
      );
      await tester.pump();
      pty.written.clear();

      await tester.tapAt(
        rig.cell(tester, 7, 0),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Open in Code Editor'), findsNothing);
      came(held, gate, folders);
      await tester.pumpAndSettle();
      await choose(tester, 'Open in Code Editor');

      expect(rig.opener.opened, [Uri.file('$task/REVIEWREADME')]);
      expect(pty.written.join(), '', reason: 'the program hears nothing');
    }, variant: _macOS);

    testWidgets("codex's terminal's right button offers the held task's file", (
      tester,
    ) async {
      final rig = rigOf();
      rig.codex = rig.conductor.openTerminal('/Users/owner/work/panel');
      await rig.pump(tester);
      await tester.pump(const Duration(seconds: 1));
      final shell = rig.world.ptys.last;
      shell.say('\x1b[2J\x1b[Hreview in review-1.md and requirements.md');
      await tester.pump();

      await rightAt(tester, rig.cell(tester, 28, 0));
      await choose(tester, 'Open in Code Editor');
      await rightAt(tester, rig.cell(tester, 12, 0));
      await choose(tester, '#86 review-1.md');
      await choose(tester, 'Open in Code Editor');

      expect(rig.opener.opened, [
        Uri.file('$task/requirements.md'),
        Uri.file('$other/review-1.md'),
      ]);
      shell.leave();
      await tester.pump();
    }, variant: _macOS);
  });

  // The owner's question of 2026-11-11, «можем сделать правой кнопкой на
  // файлах открывать меню: открыть во вкладке, открыть в редакторе, показать
  // в Finder? и в консоли, и в файлах?».
  testWidgets('a right press on a path opens its menu, not the program\'s', (
    tester,
  ) async {
    final rig = _Rig(
      FakeConsoleWorld()..folders = {'aaaaaaaa': '/Users/owner/work/panel'},
    );
    await rig.pump(tester);
    final tabs = <String>[];
    rig.links.tab = (path, {line, at, from}) {
      tabs.add(path);
      return true;
    };
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(
      '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
      'Read docs/handoff.md:12\r\n'
      '\x1b]8;;https://example.com/TT-1\x07TT-1\x1b]8;;\x07',
    );
    await tester.pump();
    pty.written.clear();

    Future<void> rightAt(Offset at) async {
      await tester.tapAt(
        at,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
    }

    await rightAt(rig.cell(tester, 9, 0));
    expect(pty.written.join(), '', reason: 'the program hears nothing');
    expect(find.text('Open in Code Editor'), findsOneWidget);
    await tester.tap(find.text('Open in Tab'));
    await tester.pumpAndSettle();
    expect(tabs, ['/Users/owner/work/panel/docs/handoff.md']);

    await rightAt(rig.cell(tester, 9, 0));
    await tester.tap(find.text('Show in Finder'));
    await tester.pumpAndSettle();
    expect(rig.opener.selected, ['/Users/owner/work/panel/docs/handoff.md']);
    expect(rig.opener.opened, isEmpty);

    // The owner's word of 2026-11-22: «для файлов нужна возможность
    // скопировать путь».
    final copied = <String?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String?);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await rightAt(rig.cell(tester, 9, 0));
    expect(
      find.text('Copy Relative Path'),
      findsNothing,
      reason: 'in no git checkout',
    );
    await tester.tap(find.text('Copy Path'));
    await tester.pumpAndSettle();
    expect(copied, ['/Users/owner/work/panel/docs/handoff.md']);
    expect(pty.written.join(), '', reason: 'the program hears nothing');

    // And its path from its checkout's root: «добавь ещё копирование
    // относительного пути» (the owner, 2026-11-22).
    rig.folders.add('/Users/owner/work/panel/.git');
    await rightAt(rig.cell(tester, 9, 0));
    await tester.tap(find.text('Copy Relative Path'));
    await tester.pumpAndSettle();
    expect(copied.last, 'docs/handoff.md');

    // The owner's word of 2026-11-11: «при нажатии в любом другом месте
    // закрывай меню».
    await rightAt(rig.cell(tester, 9, 0));
    expect(find.text('Show in Finder'), findsOneWidget);
    await rig.click(tester, rig.cell(tester, 1, 0));
    await tester.pumpAndSettle();
    expect(find.text('Show in Finder'), findsNothing, reason: 'closed');
    expect(rig.opener.opened, isEmpty);
    await rightAt(rig.cell(tester, 9, 0));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(find.text('Show in Finder'), findsNothing, reason: 'window away');
    pty.written.clear();

    await rightAt(rig.cell(tester, 1, 1));
    expect(find.text('Show in Finder'), findsNothing, reason: 'an address');
    expect(pty.written.join(), startsWith('\x1b[<2;2;2M'));
  }, variant: _macOS);

  // Linux has no Finder: the menu of a path says the file manager, as the
  // window's own menu does (task 421).
  testWidgets('on Linux the menu of a path shows it in the file manager', (
    tester,
  ) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    final rig = _Rig(
      FakeConsoleWorld()..folders = {'aaaaaaaa': '/Users/owner/work/panel'},
    );
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say('\x1b[?1049h\x1b[?1002h\x1b[?1006hRead docs/handoff.md:12\r\n');
    await tester.pump();

    await tester.tapAt(
      rig.cell(tester, 9, 0),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Show in Finder'), findsNothing);
    await tester.tap(find.text('Show in File Manager'));
    await tester.pumpAndSettle();
    expect(rig.opener.selected, ['/Users/owner/work/panel/docs/handoff.md']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  // The owner's question of 2026-11-11, «в файлах документации файлы часто
  // записаны без пути. мы может искать такие файлы в проекте и предлагать
  // открыть их?», and «надо и там, и там … искать только при нажатии.
  // соответственно, нужен какой-то индикатор на время поиска».
  testWidgets('a name without its folders is looked for in its project', (
    tester,
  ) async {
    const root = '/Users/owner/work/panel';
    const one = '$root/lib/markdown/md_view.dart';
    const two = '$root/test/md_view.dart';
    final rig = _Rig(FakeConsoleWorld()..folders = {'aaaaaaaa': root});
    rig.folders.addAll(['$root/.git', one, two]);
    var search = Completer<List<String>>();
    final asked = <String>[];
    rig.projectFiles = (root, tail) {
      asked.add('$root $tail');
      return search.future;
    };
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(
      '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
      'see md_view.dart:12 now\r\n',
    );
    await tester.pump();
    pty.written.clear();
    final looking = find.byKey(const Key('console-file-search'));

    // A Command-click: the name by the pointer while it is looked for, and
    // the one file found opens.
    await rig.click(tester, rig.cell(tester, 6, 0), command: true);
    expect(asked, ['$root md_view.dart']);
    expect(looking, findsOneWidget);
    expect(find.text('Looking for md_view.dart…'), findsOneWidget);
    search.complete([one]);
    await tester.pump();
    expect(looking, findsNothing);
    expect(rig.opener.opened, [Uri.file(one)]);

    // The right button: several found are offered by their paths.
    search = Completer();
    await tester.tapAt(
      rig.cell(tester, 6, 0),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    search.complete([one, two]);
    await tester.pumpAndSettle();
    expect(find.text('lib/markdown/md_view.dart'), findsOneWidget);
    await tester.tap(find.text('test/md_view.dart'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show in Finder'));
    await tester.pumpAndSettle();
    expect(rig.opener.selected, [two]);

    // A Command-click on several: the one chosen opens.
    search = Completer();
    await rig.click(tester, rig.cell(tester, 6, 0), command: true);
    search.complete([one, two]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('test/md_view.dart'));
    await tester.pumpAndSettle();
    expect(rig.opener.opened.last, Uri.file(two));

    // A press anywhere else drops a search under way.
    search = Completer();
    final opened = rig.opener.opened.length;
    await rig.click(tester, rig.cell(tester, 6, 0), command: true);
    expect(looking, findsOneWidget);
    await rig.click(tester, rig.cell(tester, 1, 0));
    expect(looking, findsNothing);
    search.complete([one]);
    await tester.pumpAndSettle();
    expect(rig.opener.opened, hasLength(opened));
    expect(pty.written.join(), isNot(contains('\x1b[<2;')));
  }, variant: _macOS);

  // The owner on 2026-11-30: «пусть меню ставит первым файл из папки,
  // упомянутой в ответе выше», and «добавь запись cmd-клика в журнал окна».
  testWidgets('the menu puts first a folder the lines above name, and the '
      'journal says what a Command-click did', (tester) async {
    const root = '/Users/owner/work/panel';
    const one = '$root/lib/markdown/md_view.dart';
    const two = '$root/test/md_view.dart';
    final rig = _Rig(FakeConsoleWorld()..folders = {'aaaaaaaa': root});
    rig.folders.addAll(['$root/.git', one, two]);
    rig.projectFiles = (root, tail) async => [one, two];
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(
      '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
      'all in test/:\r\n'
      'see md_view.dart now\r\n',
    );
    await tester.pump();
    rig.world.journal.clear();

    await rig.click(tester, rig.cell(tester, 6, 1), command: true);
    await tester.pumpAndSettle();
    final named = find.text('test/md_view.dart');
    final other = find.text('lib/markdown/md_view.dart');
    expect(tester.getTopLeft(named).dy, lessThan(tester.getTopLeft(other).dy));
    expect(rig.world.journal, [
      matches(
        RegExp(
          r'^cmd-click: a name, 2 found in \d+ ms, a menu, '
          r'the first by a folder above$',
        ),
      ),
    ]);
    await tester.tap(named);
    await tester.pumpAndSettle();
    expect(rig.opener.opened, [Uri.file(two)]);

    rig.world.journal.clear();
    await rig.click(tester, rig.cell(tester, 0, 1), command: true);
    await tester.pumpAndSettle();
    expect(rig.world.journal, ['cmd-click: no link']);
  }, variant: _macOS);

  testWidgets('an implicit link across wrapped rows is one link', (
    tester,
  ) async {
    const input = 'https://example.com/this/is/a/wrapped/link';
    final rig = _Rig();
    final cell = consoleCell();
    await rig.pump(tester, size: Size(cell.width * 10.5, cell.height * 8.5));
    final pty = await rig.open(tester, 'aaaaaaaa');
    expect(rig.conductor.shown!.terminal.viewWidth, 10);

    pty.say(input);
    await tester.pump();
    for (var row = 0; row < 3; row++) {
      await rig.click(tester, rig.cell(tester, 2, row), command: true);
    }

    expect(rig.opener.opened, List.filled(3, Uri.parse(input)));
  }, variant: _macOS);

  testWidgets('the console comes up in the app theme', (tester) async {
    final rig = _Rig();
    await rig.pump(tester, mode: ThemeMode.dark);
    await rig.open(tester, 'aaaaaaaa');

    final view = tester.widget<TerminalView>(find.byType(TerminalView));
    expect(view.theme, same(consoleTheme(Brightness.dark)));
    expect(view.textStyle, consoleTextStyle);
  });

  testWidgets('the console is drawn in the font chosen in Settings', (
    tester,
  ) async {
    final rig = _Rig();
    await rig.pump(tester, font: 'JetBrains Mono');
    await rig.open(tester, 'aaaaaaaa');

    final view = tester.widget<TerminalView>(find.byType(TerminalView));
    expect(view.textStyle, consoleTextStyleFor('JetBrains Mono'));
  });

  testWidgets('a theme changed while the console is up reaches it and the '
      'program hears of it once', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say('\x1b[?2031h');
    await tester.pump();
    pty.written.clear();

    rig.world.brightness = Brightness.dark;
    await rig.pump(tester, mode: ThemeMode.dark);
    await rig.pump(tester, mode: ThemeMode.dark);

    final view = tester.widget<TerminalView>(find.byType(TerminalView));
    expect(view.theme, same(consoleTheme(Brightness.dark)));
    expect(pty.written, ['\x1b[?997;1n']);
  });

  testWidgets('Shift-Return goes through the console keys', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.written.clear();

    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.shiftLeft,
      platform: 'macos',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.shiftLeft,
      platform: 'macos',
    );
    await tester.pump();

    expect(pty.written, ['\x1b\r']);
  }, variant: _macOS);

  /// The owner's word of 2026-10-22: «Cmd-v не работает в сессии.
  /// я вставлял картинки для тебя через Ctrl-v». A picture is no text, and
  /// xterm2's paste took nothing.
  group('Command-V in an agent\'s console', () {
    /// The clipboard holds [text] and [files], as the host reads them.
    void clipboard(
      WidgetTester tester,
      String? text, {
      List<String> files = const [],
      Future<Object?> Function(String folder)? picture,
    }) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData' && text != null
            ? <String, Object?>{'text': text}
            : null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel(NativeControl.channelName),
        (call) async => switch (call.method) {
          'clipboardFiles' => files,
          'clipboardImageToFile' => picture?.call(
            (call.arguments as Map)['folder'] as String,
          ),
          _ => null,
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(
          const MethodChannel(NativeControl.channelName),
          null,
        );
      });
    }

    Future<void> commandV(WidgetTester tester) async {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV, platform: 'macos');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('pastes the text, inside brackets', (tester) async {
      clipboard(tester, 'pasted');
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      await commandV(tester);

      expect(pty.written.join(), '\x1b[200~pasted\x1b[201~');
    }, variant: _macOS);

    testWidgets('on Linux is Control-Shift-V, the picture first, and Control-V '
        'stays the terminal\'s', (tester) async {
      debugKeysSystem = PlacesSystem.linux;
      addTearDown(() => debugKeysSystem = null);
      clipboard(tester, null, picture: (folder) async => '$folder/paste-1.png');
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump();
      // The picture, as Command-V on the Mac: xterm2's own paste of the
      // key puts text alone, and there is none.
      final folder = promptPasteFolder(rig.conductor.promptDrafts);
      expect(
        pty.written.join(),
        '\x1b[200~${pastedPaths(['$folder/paste-1.png'])}\x1b[201~',
      );

      pty.written.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pty.written.join(), '\x16');
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('is Control-V when the clipboard holds no text', (
      tester,
    ) async {
      clipboard(tester, null);
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.written.clear();

      await commandV(tester);
      expect(pty.written.join(), '\x16');

      // Claude Code under kitty's protocol hears the key the protocol's way.
      pty
        ..say('\x1b[>1u')
        ..written.clear();
      await tester.pump();
      await commandV(tester);
      expect(pty.written.join(), '\x1b[118;5u');
    }, variant: _macOS);

    /// «а что с размером?» (the owner, 2026-12-17, task 401): Claude Code
    /// keeps no density of a picture it reads from the clipboard itself, and
    /// a feed drew a Retina snapshot twice its size.
    testWidgets('pastes the clipboard\'s picture as the path of the window\'s '
        'own copy, beside History\'s', (tester) async {
      final folders = <String>[];
      clipboard(
        tester,
        null,
        picture: (folder) async {
          folders.add(folder);
          return '$folder/paste-1.png';
        },
      );
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      await commandV(tester);

      final folder = promptPasteFolder(rig.conductor.promptDrafts);
      expect(folders, [folder]);
      expect(
        pty.written.join(),
        '\x1b[200~${pastedPaths(['$folder/paste-1.png'])}\x1b[201~',
      );

      pty.written.clear();
      expect(editFromMenu('paste'), isTrue);
      await tester.pump();
      await tester.pump();
      expect(
        pty.written.join(),
        '\x1b[200~${pastedPaths(['$folder/paste-1.png'])}\x1b[201~',
        reason: 'Edit → Paste in the menu bar is the same paste',
      );
    }, variant: _macOS);

    testWidgets('leaves the picture to the agent where the window gives no '
        'copy Claude Code takes', (tester) async {
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();

      for (final code in [
        ClipboardImageTooLarge.code,
        ClipboardImageUnwritten.code,
      ]) {
        clipboard(
          tester,
          null,
          picture: (_) async => throw PlatformException(code: code),
        );
        pty.written.clear();
        await commandV(tester);
        expect(pty.written.join(), '\x16', reason: code);
      }

      // Claude Code takes no HEIC by its path: the words of one would go.
      clipboard(tester, null, picture: (folder) async => '$folder/a.heic');
      pty.written.clear();
      await commandV(tester);
      expect(pty.written.join(), '\x16', reason: 'HEIC');
    }, variant: _macOS);

    /// Codex's review of task 401, finding 2: an Enter pressed at once after
    /// Command-V sent the words while the picture was still being written,
    /// and its path went into the next message.
    testWidgets('holds the keys pressed while the picture is written, and '
        'sends them after its path', (tester) async {
      final written = Completer<Object?>();
      final folders = <String>[];
      clipboard(
        tester,
        null,
        picture: (folder) {
          folders.add(folder);
          return written.future;
        },
      );
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      await commandV(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
      await tester.pump();
      expect(pty.written, isEmpty, reason: 'the Enter waits for the path');
      pty.say('\x1b[6n');
      await tester.pump();
      expect(
        pty.written.join(),
        matches(RegExp(r'^\x1b\[\d+;\d+R$')),
        reason: "the terminal's own answer waits for nothing",
      );
      pty.written.clear();

      written.complete('${folders.single}/paste-1.png');
      await tester.pump();
      await tester.pump();
      expect(
        pty.written.join(),
        '\x1b[200~${pastedPaths(['${folders.single}/paste-1.png'])}'
        '\x1b[201~\r',
      );
    }, variant: _macOS);

    testWidgets('lets the held keys go when the picture takes too long, and '
        'pastes it when it comes', (tester) async {
      final written = Completer<Object?>();
      final folders = <String>[];
      clipboard(
        tester,
        null,
        picture: (folder) {
          folders.add(folder);
          return written.future;
        },
      );
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      await commandV(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
      await tester.pump(ConsoleSession.pasteHoldLimit);
      expect(pty.written.join(), '\r');

      pty
        ..say(claudePrompt)
        ..written.clear();
      await tester.pump();
      written.complete('${folders.single}/paste-1.png');
      await tester.pump();
      await tester.pump();
      expect(
        pty.written.join(),
        '\x1b[200~${pastedPaths(['${folders.single}/paste-1.png'])}'
        '\x1b[201~',
      );
    }, variant: _macOS);

    testWidgets('puts no path into a question that came in place of the '
        'prompt', (tester) async {
      final written = Completer<Object?>();
      final folders = <String>[];
      clipboard(
        tester,
        null,
        picture: (folder) {
          folders.add(folder);
          return written.future;
        },
      );
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      await commandV(tester);
      expect(folders, hasLength(1));
      pty.say('\x1b[2J\x1b[HDo you want to proceed?');
      await tester.pump();
      written.complete('${folders.single}/paste-1.png');
      await tester.pump();
      await tester.pump();
      expect(pty.written.join(), '\x16');

      // Asked already: no copy is made at all.
      pty.written.clear();
      await commandV(tester);
      expect(folders, hasLength(1));
      expect(pty.written.join(), '\x16');
      // The console says it asks once the question has stood a second
      // (`ConsoleSession.asking`, task 411).
      await tester.pump(const Duration(seconds: 1));
    }, variant: _macOS);

    /// «почему я не могу вставить картинку, скопированную из телеграма?»
    /// (the owner, 2026-11-16): Telegram copies a picture as its file, a
    /// file URL with no text, which Terminal pastes as its path.
    testWidgets('pastes the clipboard\'s files as their paths, before its '
        'text', (tester) async {
      clipboard(
        tester,
        'photo.jpg',
        files: ['/Users/me/Group Containers/photo (1).jpg', '/tmp/b.png'],
      );
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      await commandV(tester);

      expect(
        pty.written.join(),
        '\x1b[200~/Users/me/Group\\ Containers/photo\\ \\(1\\).jpg '
        '/tmp/b.png\x1b[201~',
      );
    }, variant: _macOS);

    /// «Edit → Paste» in the menu bar is the same paste: the owner asked for
    /// the menu to work in a console, where it did nothing.
    testWidgets('and so is Edit → Paste in the menu bar', (tester) async {
      clipboard(tester, 'pasted');
      final rig = _Rig();
      await rig.pump(tester);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.written.clear();

      expect(editFromMenu('paste'), isTrue);
      await tester.pump();
      await tester.pump();
      expect(pty.written.join(), 'pasted');

      clipboard(tester, null);
      pty.written.clear();
      expect(editFromMenu('paste'), isTrue);
      await tester.pump();
      await tester.pump();
      expect(pty.written.join(), '\x16', reason: 'a picture, as on Command-V');
    }, variant: _macOS);
  });

  /// «Edit → Select All» and «Edit → Copy» in a console do what Command-A
  /// and Command-C do there: xterm2's.
  testWidgets('Edit → Select All and Copy take the console\'s text', (
    tester,
  ) async {
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say('hello from the agent');
    await tester.pump();

    pty.written.clear();
    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(copied, isEmpty, reason: 'nothing is selected yet');
    // What the program chose by itself is its own to copy: it is told
    // Command-C, as by the key.
    expect(pty.written.join(), '\x1b[99;9u');

    expect(editFromMenu('selectAll'), isTrue);
    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(
      copied.map((data) => (data! as Map)['text'] as String).single,
      contains('hello from the agent'),
    );
  }, variant: _macOS);

  testWidgets('a cell of a drawn table is chosen and copied, the program '
      'told a click only', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(
      '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
      '┌──────┬───────┐\r\n'
      '│ Name │ Notes │\r\n'
      '├──────┼───────┤\r\n'
      '│ one  │ short │\r\n'
      '└──────┴───────┘',
    );
    await tester.pump();
    pty.written.clear();

    // The blank after «one»: the cell, and for the program a click, which
    // lets its own selection go.
    await rig.click(tester, rig.cell(tester, 6, 3));
    expect(pty.written.join(), '\x1b[<0;7;4M\x1b[<0;7;4m');
    pty.written.clear();
    expect(rig.conductor.shown!.controller.highlights, isNotEmpty);

    await tester.sendKeyDownEvent(_meta, platform: 'macos');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.shiftLeft,
      platform: 'macos',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.shiftLeft,
      platform: 'macos',
    );
    await tester.sendKeyUpEvent(_meta, platform: 'macos');
    await tester.pump();
    expect(copied, [
      '┌──────┐\n'
          '│ Name │\n'
          '├──────┤\n'
          '│ one  │\n'
          '└──────┘',
      'one',
    ]);
    expect(pty.written.join(), '', reason: 'the keys went to no program');

    // Task 488: «Edit → Copy» took nothing.
    copied.clear();
    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(copied.single, contains('│ one  │'));
    expect(pty.written.join(), '');

    // A click on words is the program's again, and lets the cell go.
    await rig.click(tester, rig.cell(tester, 3, 3));
    expect(pty.written.join(), isNotEmpty);
    expect(rig.conductor.shown!.controller.highlights, isEmpty);
  }, variant: _macOS);

  /// «сейчас беседа забирает на себя фокус. но в реальности он нужен только
  /// для того, чтобы скопировать текст. можем мы убрать фокус с беседы, но
  /// при этом оставить возможность выделять и копировать текст в беседе
  /// и сводке через Cmd+C? если нет выделения в беседе, то передавать Cmd+C
  /// в консоль?» (the owner, 2026-11-27).
  /// The page's and the plates' choice copied with the keys in History's
  /// own prompt over the whole agent: «можем мы убрать фокус с беседы, но
  /// при этом оставить возможность выделять и копировать текст в беседе
  /// и сводке через Cmd+C?» (the owner, 2026-11-27), on History's tab of
  /// the owner's task 74 (2026-12-03) too.
  testWidgets("on History's tab Command-C in its prompt copies what its page "
      'or the plates over it have chosen', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final chosen = MdGridChosen();
    addTearDown(chosen.dispose);
    final rig = _Rig()
      ..session = AgentSession.fromJson({
        ...agentSessionJson(vendor: 'claude', name: 'panel', jobId: 'aaaaaaaa'),
      })
      ..history = true
      ..historyFull = true
      ..historyPrompt = true
      ..historyText = 'слова беседы'
      ..held = _Board('writing the field test')
      ..historyChosen = chosen;
    await rig.pump(tester, size: const Size(800, 600));
    final pty = await rig.open(tester, 'aaaaaaaa');
    await tester.pump();
    rig.promptKeys.requestFocus();
    await tester.pump();
    final grid = find.byType(MdGridView);
    expect(grid, findsOneWidget);
    Future<void> drag(Offset from, Offset to) async {
      final mouse = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(to);
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();
    }

    Future<void> commandC() async {
      await tester.sendKeyDownEvent(_meta, platform: 'macos');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
      await tester.sendKeyUpEvent(_meta, platform: 'macos');
      await tester.pump();
    }

    final cell = mdGridUnder(tester, grid).cellSize;
    final start =
        tester.getTopLeft(grid) + Offset(RenderMdGrid.inset, cell.height / 2);
    await drag(start, start + Offset(5 * cell.width, 0));
    expect(chosen.isChosen, isTrue);
    expect(rig.promptKeys.hasPrimaryFocus, isTrue);
    pty.written.clear();
    await commandC();
    expect(copied, ['слова']);
    expect(pty.written.join(), '', reason: 'the keys went to no program');

    // The plates' words chosen: the page's go, and Command-C is theirs.
    final line = tester.getRect(find.byKey(_Board.words));
    await drag(
      line.centerLeft + const Offset(1, 0),
      line.centerRight - const Offset(1, 0),
    );
    expect(chosen.isChosen, isFalse);
    expect(rig.promptKeys.hasPrimaryFocus, isTrue);
    await commandC();
    expect(copied, ['слова', 'writing the field test']);
    copied.clear();
    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(copied, ['writing the field test'], reason: 'Edit → Copy');
    expect(pty.written.join(), '');
  }, variant: _macOS);

  /// What codex's terminal had not: «почини и то, что в бэклог ушло» (the
  /// owner, 2026-12-03), the page's choice copied as Claude Code's console
  /// copies it.
  testWidgets("over codex's terminal, on History's tab Command-C in its "
      'prompt copies what its page or the plates over it have chosen, one '
      'choice at a time', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final chosen = MdGridChosen();
    addTearDown(chosen.dispose);
    final rig = _Rig()
      ..session = AgentSession.fromJson({
        ...agentSessionJson(vendor: 'codex', name: 'panel'),
      })
      ..history = true
      ..historyFull = true
      ..historyPrompt = true
      ..historyText = 'слова беседы'
      ..held = _Board('writing the field test')
      ..historyChosen = chosen;
    rig.codex = rig.conductor.openTerminal('/tmp');
    await rig.pump(tester, size: const Size(800, 600));
    await tester.pump(const Duration(seconds: 1));
    final shell = rig.world.ptys.last;
    expect(find.byKey(const Key('shell-terminal')), findsOneWidget);
    rig.promptKeys.requestFocus();
    await tester.pump();

    Future<void> drag(Offset from, Offset to) async {
      final mouse = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(to);
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();
    }

    Future<void> commandC() async {
      await tester.sendKeyDownEvent(_meta, platform: 'macos');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
      await tester.sendKeyUpEvent(_meta, platform: 'macos');
      await tester.pump();
    }

    Future<void> choosePage() async {
      final grid = find.byType(MdGridView);
      final cell = mdGridUnder(tester, grid).cellSize;
      final start =
          tester.getTopLeft(grid) + Offset(RenderMdGrid.inset, cell.height / 2);
      await drag(start, start + Offset(5 * cell.width, 0));
    }

    await choosePage();
    expect(chosen.isChosen, isTrue);
    shell.written.clear();
    await commandC();
    expect(copied, ['слова']);
    copied.clear();
    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(copied, ['слова'], reason: 'Edit → Copy');
    expect(shell.written.join(), '', reason: 'the keys went to no program');

    // The plates' words chosen: the page's go, and Command-C is theirs.
    final line = tester.getRect(find.byKey(_Board.words));
    await drag(
      line.centerLeft + const Offset(1, 0),
      line.centerRight - const Offset(1, 0),
    );
    expect(chosen.isChosen, isFalse);
    await commandC();
    expect(copied, ['слова', 'writing the field test']);

    // Words chosen in the prompt itself let the page's go.
    await choosePage();
    expect(chosen.isChosen, isTrue);
    FieldChose(() {})
        .dispatch(tester.element(find.byKey(const Key('fake-history-prompt'))));
    await tester.pump();
    expect(chosen.isChosen, isFalse, reason: "the prompt's lets it go");
    shell.leave();
    await tester.pump();
  }, variant: _macOS);

  // Words chosen on the page went to the clipboard in place of those the
  // owner chose later in a field at History's foot: only its prompt said
  // that it chose (task 362).
  for (final codex in [false, true]) {
    final round = codex ? "codex's terminal" : 'the console';
    for (final (name, field) in const [
      ("the picker's own answer", ValueKey('picker-own-0')),
      ('the answer to an offered question', Key('stand-answer')),
      ("the page's find bar", ValueKey('markdown-find-field')),
      ("the Conversation's prompt", ValueKey('conversation-prompt-field')),
    ]) {
      testWidgets('over $round Command-C copies the words chosen in $name, '
          'not those chosen on the page or on the plates before', (
        tester,
      ) async {
        final typed = ValueNotifier('');
        addTearDown(typed.dispose);
        final promptKeys = FocusNode();
        addTearDown(promptKeys.dispose);
        addTearDown(conversationPromptDrafts.clear);
        final stand = _CopyStand(tester, codex: codex);
        await stand.show(
          Column(
            // As high as its fields, as the prompt the window puts there.
            mainAxisSize: MainAxisSize.min,
            children: [
              PickerCard(picker: _ownPicker, onAnswer: (_) async => true),
              TrackerAnswerField(
                key: const Key('stand-answer'),
                typed: TrackerAnswerTyped(
                  changes: typed,
                  read: () => typed.value,
                  keep: (text) => typed.value = text,
                ),
                onSend: (_) {},
              ),
              ConversationPrompt(
                session: AgentSession.fromJson(agentSessionJson()),
                focusNode: promptKeys,
                chosen: stand.chosen,
              ),
            ],
          ),
        );
        final input = stand.input(field);
        await tester.enterText(input, 'мой ответ');
        await tester.pump();
        stand.pty.written.clear();
        // After the first time what it had chosen before is chosen again.
        for (final (turn, choose) in [
          stand.choosePage,
          stand.choosePage,
          stand.choosePlates,
          stand.choosePage,
        ].indexed) {
          await choose();
          expect(await stand.copied(input), ['мой ответ'], reason: '$turn');
        }

        // Chosen later, the page's are the ones again.
        if (field != const ValueKey('markdown-find-field')) {
          await stand.choosePage();
          expect(await stand.copied(input, all: false), ['слова']);
        }
        await stand.leave();
      }, variant: _macOS);
    }

    // Task 646: as Command-C, whoever of the console and the prompt has the
    // keys.
    testWidgets("over $round Command-' quotes what is chosen on the page", (
      tester,
    ) async {
      final stand = _CopyStand(tester, codex: codex);
      final prompt = FocusNode();
      addTearDown(prompt.dispose);
      await stand.show(TextField(focusNode: prompt));
      final took = <String>[];
      stand.rig.historyQuote = QuotePlace(took.add);
      for (final (turn, field) in [false, true].indexed) {
        await stand.choosePage();
        final console = tester.widget<TerminalView>(
          find.byType(TerminalView).first,
        );
        (field ? prompt : console.focusNode!).requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(_meta, platform: 'macos');
        await tester.sendKeyEvent(
          LogicalKeyboardKey.quoteSingle,
          physicalKey: PhysicalKeyboardKey.quote,
        );
        await tester.sendKeyUpEvent(_meta, platform: 'macos');
        await tester.pump();
        expect(took, hasLength(turn + 1), reason: 'the field: $field');
        expect(stand.chosen.isChosen, isFalse);
      }
      expect(took.toSet(), {'> слова'});
      await stand.leave();
    }, variant: _macOS);

    // The choice there and one in the shell live side by side: the key was
    // the shell's, and the menu took the page's (the review of task 488).
    testWidgets('over $round Edit → Copy in the terminal under it copies what '
        'is chosen there, not on the page', (tester) async {
      final stand = _CopyStand(tester, codex: codex);
      await stand.show(const SizedBox.shrink());
      await tester.tap(_handle);
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump();
      }
      stand.pty.say('hello from the shell');
      await tester.pump();
      await stand.choosePage();
      final view = tester.widget<TerminalView>(_bottomView);
      view.focusNode!.requestFocus();
      await tester.pump();
      expect(editFromMenu('selectAll'), isTrue);
      await tester.pump();
      expect(stand.chosen.isChosen, isTrue, reason: 'both chosen');
      stand._copied.clear();
      expect(editFromMenu('copy'), isTrue);
      await tester.pump();
      expect(stand._copied, [contains('hello from the shell')]);

      // With nothing chosen there the page's are the ones, as by the key.
      view.controller!.clearSelection();
      stand._copied.clear();
      expect(editFromMenu('copy'), isTrue);
      await tester.pump();
      expect(stand._copied, ['слова']);
      final bottom = codex
          ? stand.rig.conductor.terminalBottomOf(stand.rig.codex!)
          : stand.rig.conductor.bottomOf(stand.rig.conductor.shown!);
      await bottom.release(quitting: true);
      stand.pty.written.clear();
      await stand.leave();
    }, variant: _macOS);

    // The field did not say what it came with: chosen again, it changed
    // nothing, and nothing was told (the review of task 362).
    for (final (name, whole, prompt, moved) in const [
      ("the picker's own answer, its cursor last", false, false, false),
      ("the picker's own answer, chosen whole", true, false, false),
      ("the Conversation's prompt, chosen whole", true, true, false),
      ('the prompt of the session shown next', true, true, true),
    ]) {
      for (final plates in [false, true]) {
        final where = plates ? 'on the plates' : 'on the page';
        testWidgets('over $round Command-C copies what came back in $name, '
            'not the words chosen $where before', (tester) async {
          final stand = _CopyStand(tester, codex: codex);
          final (:fields, :input, :show) = stand.comeBack(
            whole: whole,
            prompt: prompt,
          );
          await stand.show(fields);
          show.value = true;
          if (moved) await stand.another();
          await tester.pump();
          stand.pty.written.clear();
          await (plates ? stand.choosePlates() : stand.choosePage());
          expect(await stand.copied(input), ['мой ответ']);
          await stand.leave();
        }, variant: _macOS);

        if (!whole || moved) continue;
        testWidgets('over $round $name come back leaves the words chosen '
            '$where before', (tester) async {
          final stand = _CopyStand(tester, codex: codex);
          final (:fields, :input, :show) = stand.comeBack(
            whole: whole,
            prompt: prompt,
          );
          await stand.show(fields);
          await (plates ? stand.choosePlates() : stand.choosePage());
          show.value = true;
          await tester.pump();
          await tester.pump();
          stand.pty.written.clear();
          final own = plates ? 'writing the field test' : 'слова';
          expect(await stand.copied(input, all: false), [own]);
          expect(await stand.copied(input), ['мой ответ']);
          // Gone as it came, it tells nothing after.
          show.value = false;
          await tester.pump();
          show.value = true;
          await tester.pump();
          show.value = false;
          await tester.pump();
          await (plates ? stand.choosePlates() : stand.choosePage());
          await tester.pump(const Duration(seconds: 1));
          expect(stand.chosen.isChosen, !plates);
          await stand.leave();
        }, variant: _macOS);
      }
    }
  }

  // The review of task 282, finding 2: History's prompt pasted into codex's
  // composer and dropped before its Return came back to nowhere, its
  // pictures lost with it.
  testWidgets("History's prompt goes to codex with its pictures, and comes "
      'back to the field when codex drops it before its Return', (
    tester,
  ) async {
    final rig = _Rig()
      ..session = AgentSession.fromJson({
        ...agentSessionJson(vendor: 'codex', name: 'panel'),
      });
    addTearDown(() => sentPrompts.forget(sentKeyOf(rig.session!)));
    rig.codex = rig.conductor.openTerminal('/tmp');
    await rig.pump(tester, size: const Size(800, 600));
    await tester.pump(const Duration(seconds: 1));
    final shell = rig.world.ptys.last;
    shell.say('› Ask Codex to do anything\r\n  ? for shortcuts');
    await tester.pump(const Duration(milliseconds: 100));
    shell.written.clear();

    var dropped = 0;
    expect(
      chosenWays.sendPrompt(
        rig.session!.id,
        'look',
        images: ['/p/a.png'],
        onDropped: () => dropped++,
      ),
      isTrue,
    );
    expect(shell.written.first, '/p/a.png', reason: 'its picture first');

    // A list of codex's over the composer, gone not in ninety seconds.
    shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
    await tester.pump(const Duration(seconds: 1));
    expect(dropped, 0);
    await tester.pump(const Duration(seconds: 91));
    expect(shell.written.where((each) => each == '\r'), isEmpty);
    expect(dropped, 1);
    shell.leave();
    await tester.pump();
  }, variant: _macOS);

  // The review of task 518, finding 1: a prompt sent within half a second of
  // the answers to codex's question went as a part of them.
  testWidgets("a prompt sent right after the answers to codex's question goes "
      'after them, by itself', (tester) async {
    final rig = _Rig()
      ..session = AgentSession.fromJson({
        ...agentSessionJson(vendor: 'codex', name: 'panel'),
      });
    final key = sentKeyOf(rig.session!);
    addTearDown(() => sentPrompts.forget(key));
    rig.codex = rig.conductor.openTerminal('/tmp');
    await rig.pump(tester, size: const Size(800, 600));
    await tester.pump(const Duration(seconds: 1));
    final shell = rig.world.ptys.last;
    shell.say('› Ask Codex to do anything\r\n  ? for shortcuts');
    await tester.pump(const Duration(milliseconds: 100));
    shell.written.clear();

    expect(rig.codex!.sendTask('answer', stands: () => true), isTrue);
    var dropped = 0;
    expect(
      chosenWays.sendPrompt(
        rig.session!.id,
        'prompt',
        onDropped: () => dropped++,
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(shell.written, ['answer', '\r', 'prompt', '\r']);
    expect(sentPrompts.of(key).map((sent) => sent.text), ['prompt']);
    expect(dropped, 0);

    // The terminal goes before the answers did: back to the field.
    expect(rig.codex!.sendTask('answer', stands: () => true), isTrue);
    expect(
      chosenWays.sendPrompt(
        rig.session!.id,
        'prompt',
        onDropped: () => dropped++,
      ),
      isTrue,
    );
    rig.codex!.dropTask();
    expect(dropped, 1);
    shell.leave();
    await tester.pump();
  }, variant: _macOS);

  // «делай оптимистичный прогноз - ставь сразу, а потом уже проверяй» (the
  // owner's task 99), and the review of 2026-12-05: two sends, two pastes
  // and one Return, the book keeping two.
  testWidgets("a prompt sent to codex is in History's book at once, one "
      'sent before its Return with it as one', (tester) async {
    final rig = _Rig()
      ..session = AgentSession.fromJson({
        ...agentSessionJson(vendor: 'codex', name: 'panel'),
      });
    final key = sentKeyOf(rig.session!);
    addTearDown(() {
      for (final each in [
        key,
        'thread t',
        'thread u',
        'thread w',
        'thread v',
      ]) {
        sentPrompts.forget(each);
      }
    });
    rig.codex = rig.conductor.openTerminal('/tmp');
    await rig.pump(tester, size: const Size(800, 600));
    await tester.pump(const Duration(seconds: 1));
    final shell = rig.world.ptys.last;
    shell.say('› Ask Codex to do anything\r\n  ? for shortcuts');
    await tester.pump(const Duration(milliseconds: 100));
    shell.written.clear();

    final id = rig.session!.id;
    expect(chosenWays.sendPrompt(id, 'one', onDropped: () {}), isTrue);
    expect(sentPrompts.of(key).map((sent) => sent.text), ['one']);
    await tester.pump(const Duration(milliseconds: 100));
    expect(chosenWays.sendPrompt(id, 'two', onDropped: () {}), isTrue);
    expect(sentPrompts.of(key).map((sent) => sent.text), ['onetwo']);
    await tester.pump(const Duration(seconds: 1));
    expect(shell.written.where((each) => each == '\r'), hasLength(1));

    // Its Return gone, the next one is a prompt of its own.
    expect(chosenWays.sendPrompt(id, 'three', onDropped: () {}), isTrue);
    expect(sentPrompts.of(key).map((sent) => sent.text), ['onetwo', 'three']);
    await tester.pump(const Duration(seconds: 1));

    // The second review of 2026-12-05: the tracker's paste waits for its Return,
    // History's goes with it, and nothing of History's before.
    expect(rig.codex!.sendTask('four'), isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    expect(chosenWays.sendPrompt(id, 'five', onDropped: () {}), isTrue);
    expect(sentPrompts.of(key).map((sent) => sent.text), [
      'onetwo',
      'three',
      'fourfive',
    ]);
    await tester.pump(const Duration(seconds: 1));
    expect(shell.written.where((each) => each == '\r'), hasLength(3));

    // The third review of 2026-12-05: History's paste, the tracker's after it,
    // the book keeps both as one; the words as they went in, a new line a
    // space without bracketed paste.
    expect(chosenWays.sendPrompt(id, 'six\nsix', onDropped: () {}), isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    expect(rig.codex!.sendTask('seven'), isTrue);
    expect(sentPrompts.of(key).map((sent) => sent.text).last, 'six sixseven');
    await tester.pump(const Duration(seconds: 1));
    expect(shell.written.where((each) => each == '\r'), hasLength(4));

    // A list of codex's over the composer before the Return, gone not in
    // ninety seconds: not sent, not in the book.
    expect(chosenWays.sendPrompt(id, 'eight', onDropped: () {}), isTrue);
    expect(sentPrompts.of(key).map((sent) => sent.text).last, 'eight');
    shell.say('\r\n› 1. Yes, proceed\r\n  2. No');
    await tester.pump(const Duration(seconds: 1));
    expect(sentPrompts.of(key).map((sent) => sent.text).last, 'eight');
    await tester.pump(const Duration(seconds: 91));
    expect(shell.written.where((each) => each == '\r'), hasLength(4));
    expect(sentPrompts.of(key).map((sent) => sent.text), [
      'onetwo',
      'three',
      'fourfive',
      'six sixseven',
    ]);

    // Its thread known, what waits under the row goes to the thread's
    // place, whether or not History is open.
    rig.session = AgentSession.fromJson({
      ...agentSessionJson(vendor: 'codex', name: 'panel'),
      'thread_id': 't',
    });
    await rig.pump(tester, size: const Size(800, 600));
    expect(sentPrompts.of(key), isEmpty);
    expect(sentPrompts.of('thread t'), hasLength(4));

    // The third review of 2026-12-05, its finding 8: codex goes to another
    // thread before the Return; what waits goes with the next words to the
    // thread shown now, and nothing stays under the one left.
    shell.say('\r\n› Ask Codex to do anything');
    await tester.pump(const Duration(milliseconds: 100));
    expect(chosenWays.sendPrompt(id, 'nine', onDropped: () {}), isTrue);
    expect(sentPrompts.of('thread t').map((sent) => sent.text).last, 'nine');
    await tester.pump(const Duration(milliseconds: 100));
    rig.session = AgentSession.fromJson({
      ...agentSessionJson(vendor: 'codex', name: 'panel'),
      'thread_id': 'u',
    });
    await rig.pump(tester, size: const Size(800, 600));
    expect(chosenWays.sendPrompt(id, 'ten', onDropped: () {}), isTrue);
    expect(sentPrompts.of('thread t'), hasLength(4));
    expect(sentPrompts.of('thread u').map((sent) => sent.text), ['nineten']);
    await tester.pump(const Duration(seconds: 1));
    expect(shell.written.where((each) => each == '\r'), hasLength(5));
    expect(sentPrompts.of('thread u').map((sent) => sent.text), ['nineten']);

    // The fourth review of 2026-12-06, its finding 8: another thread before
    // the Return, and no next words: what the Return sends is the thread's
    // shown now.
    shell.say('\r\n› Ask Codex to do anything');
    await tester.pump(const Duration(milliseconds: 100));
    expect(chosenWays.sendPrompt(id, 'eleven', onDropped: () {}), isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    rig.session = AgentSession.fromJson({
      ...agentSessionJson(vendor: 'codex', name: 'panel'),
      'thread_id': 'w',
    });
    await rig.pump(tester, size: const Size(800, 600));
    expect(sentPrompts.of('thread u').map((sent) => sent.text), ['nineten']);
    expect(sentPrompts.of('thread w').map((sent) => sent.text), ['eleven']);
    await tester.pump(const Duration(seconds: 1));
    expect(shell.written.where((each) => each == '\r'), hasLength(6));
    expect(sentPrompts.of('thread w').map((sent) => sent.text), ['eleven']);

    // The fifth review of 2026-12-06, its finding 2: the row gives way to
    // another of the same codex, of another id, before the Return.
    shell.say('\r\n› Ask Codex to do anything');
    await tester.pump(const Duration(milliseconds: 100));
    expect(chosenWays.sendPrompt(id, 'twelve', onDropped: () {}), isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    rig.session = AgentSession.fromJson({
      ...agentSessionJson(id: 'session-2', vendor: 'codex', name: 'panel'),
      'thread_id': 'v',
    });
    await rig.pump(tester, size: const Size(800, 600));
    expect(sentPrompts.of('thread w').map((sent) => sent.text), ['eleven']);
    expect(sentPrompts.of('thread v').map((sent) => sent.text), ['twelve']);
    await tester.pump(const Duration(seconds: 1));
    expect(shell.written.where((each) => each == '\r'), hasLength(7));
    shell.leave();
    await tester.pump();
  }, variant: _macOS);

  // The reviews of 2026-12-05, mutations M11 and M8 and the third's main
  // gap: the window's own book, from a prompt sent by History's field to
  // its page, and its hook through the helper's JSON.
  testWidgets("a prompt sent to Claude Code's console is on its page at "
      'once, its hook bringing it in its place', (tester) async {
    AgentSession row(int length) => AgentSession.fromJson({
      ...agentSessionJson(vendor: 'claude', state: 'idleInferred'),
      'job_id': 'aaaaaaaa',
      'conversation': {'key': 'claude:sent', 'length': length},
    });
    final rig = _Rig(FakeConsoleWorld()..sent = null)..session = row(1);
    final key = sentKeyOf(rig.session!);
    expect(key, sentKeyOfJob('aaaaaaaa'));
    // The fourth review of 2026-12-06, its finding 9: what the book went
    // through goes too, for the case run again.
    addTearDown(() => sentPrompts.forget(key));
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(claudePrompt);
    await tester.pump(const Duration(seconds: 1));
    pty.written.clear();

    expect(
      chosenWays.sendPrompt(rig.session!.id, 'почини тесты', onDropped: () {}),
      isTrue,
    );
    expect(sentPrompts.of(key).map((sent) => sent.text), ['почини тесты']);
    await tester.pump(const Duration(seconds: 2));
    expect(pty.written, ['\x1b[200~почини тесты\x1b[201~', '\r']);

    // The page of its conversation, as the helper answers it.
    final at = sentPrompts.of(key).single.at.toUtc();
    final second = DateTime.utc(
      at.year,
      at.month,
      at.day,
      at.hour,
      at.minute,
      at.second,
    );
    final hello = {
      'kind': 'prompt',
      'text': 'привет',
      'at': second.subtract(const Duration(minutes: 1)).toIso8601String(),
    };
    var said = conversationEntriesFromJson({
      'key': 'claude:sent',
      'entries': [hello],
    });
    var asked = 0;
    Future<void> page(AgentSession of) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Material(
          child: ConversationView(
            session: of,
            read: (_) async {
              asked++;
              return said;
            },
            links: rig.links,
          ),
        ),
      ),
    );
    MdGridView grid() => tester.widget<MdGridView>(find.byType(MdGridView));
    await page(row(1));
    await tester.pump();
    expect(asked, greaterThan(0));
    expect('почини тесты'.allMatches(grid().text), hasLength(1));
    expect(grid().frames.last.ink, MdInk.said | MdInk.quiet);

    // Its hook: the prompt marked as a paste, the helper's own.
    said = conversationEntriesFromJson({
      'key': 'claude:sent',
      'entries': [
        hello,
        {
          'kind': 'prompt',
          'text':
              '<pasted_content id="1">\nпочини тесты\n'
              '</pasted_content id="1">',
          'at': second.toIso8601String(),
        },
      ],
    });
    await page(row(2));
    await tester.pump();
    await tester.pump();
    expect(sentPrompts.of(key), isEmpty);
    expect('почини тесты'.allMatches(grid().text), hasLength(1));
    expect(grid().frames.last.ink, MdInk.said);
    expect(said.last.text, 'почини тесты');
  }, variant: _macOS);

  /// «при Cmd+C будет копировать из сводки, если там есть выделенное. а при
  /// выделении в консоли будем снимать выделение в сводке, и наоборот» (the
  /// owner, 2026-11-12).
  testWidgets('Command-C copies the words chosen on the plates over '
      'the page, and a selection in either lets the other go', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final rig = _Rig()
      ..history = true
      ..historyFull = true
      ..held = _Board('writing the field test')
      ..session = AgentSession.fromJson({
        ...agentSessionJson(vendor: 'claude', name: 'panel', jobId: 'aaaaaaaa'),
      });
    await rig.pump(tester, size: const Size(800, 600));
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say('hello from the agent');
    await tester.pump();
    final controller = rig.conductor.shown!.controller;

    expect(editFromMenu('selectAll'), isTrue);
    await tester.pump();
    expect(controller.selection, isNotNull);

    final line = tester.getRect(find.byKey(_Board.words));
    final mouse = await tester.startGesture(
      line.centerLeft + const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await mouse.moveTo(line.centerRight - const Offset(1, 0));
    await tester.pump();
    await mouse.up();
    await tester.pump();
    await mouse.removePointer();
    expect(controller.selection, isNull, reason: "the console's let go");
    expect(copied, isEmpty, reason: 'nothing copied on the release');
    pty.written.clear();

    await tester.sendKeyDownEvent(_meta, platform: 'macos');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
    await tester.sendKeyUpEvent(_meta, platform: 'macos');
    await tester.pump();
    expect(copied, ['writing the field test']);
    copied.clear();
    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(copied, ['writing the field test'], reason: 'Edit → Copy');
    expect(pty.written.join(), '', reason: 'the keys went to no program');

    // The console's own chosen: the field's goes, and Command-C is the
    // console's again.
    expect(editFromMenu('selectAll'), isTrue);
    await tester.pump();
    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(copied, hasLength(2));
    expect(copied.last, contains('hello from the agent'));
    await tester.sendKeyDownEvent(_meta, platform: 'macos');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
    await tester.sendKeyUpEvent(_meta, platform: 'macos');
    await tester.pump();
    expect(
      copied.skip(2),
      isNot(contains('writing the field test')),
      reason: "the field's selection went",
    );
  }, variant: _macOS);

  // The owner's words of 2026-11-11: «сейчас выделение текста в ячейке
  // переходит на другую ячейку как текст».
  testWidgets('a selection of words dragged into another cell chooses cells, '
      'the program let go', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(
      '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
      '┌──────┬───────┐\r\n'
      '│ Name │ Notes │\r\n'
      '├──────┼───────┤\r\n'
      '│ one  │ short │\r\n'
      '└──────┴───────┘',
    );
    await tester.pump();
    pty.written.clear();

    final drag = await tester.startGesture(
      rig.cell(tester, 3, 3),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(pty.written.join(), '\x1b[<0;4;4M', reason: "the program's press");
    pty.written.clear();
    await drag.moveTo(rig.cell(tester, 5, 3));
    await drag.moveTo(rig.cell(tester, 10, 3));
    await tester.pump();
    expect(
      pty.written.join(),
      '\x1b[<32;6;4M\x1b[<0;11;4m\x1b[<0;11;4M\x1b[<0;11;4m',
      reason: 'dragged in its cell, let go in the next, and clicked there',
    );
    pty.written.clear();
    await drag.moveTo(rig.cell(tester, 10, 1));
    await drag.up();
    await tester.pump();
    expect(pty.written.join(), '', reason: 'the rest of the press is ours');
    expect(
      rig.conductor.shown!.controller.highlights,
      hasLength(5),
      reason: 'the four cells chosen: each line of the table one stretch',
    );
  }, variant: _macOS);

  // TODO.md, the owner's: «можем мы при попытке выделить внешний текст
  // вместе с таблицей сразу выделять всю таблицу?».
  testWidgets('a drag of words over a table has the program select it whole', (
    tester,
  ) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.say(
      '\x1b[?1049h\x1b[?1002h\x1b[?1006h'
      'words before\r\n'
      '┌──────┬───────┐\r\n'
      '│ Name │ Notes │\r\n'
      '├──────┼───────┤\r\n'
      '│ one  │ short │\r\n'
      '└──────┴───────┘\r\n'
      'and after',
    );
    await tester.pump();
    pty.written.clear();

    var drag = await tester.startGesture(
      rig.cell(tester, 1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await drag.moveTo(rig.cell(tester, 3, 4));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(
      pty.written.join(),
      '\x1b[<0;2;1M\x1b[<32;16;6M\x1b[<0;16;6m',
      reason: 'from the words before to the end of the table',
    );
    pty.written.clear();
    await tester.pump(const Duration(seconds: 1));

    drag = await tester.startGesture(
      rig.cell(tester, 2, 4),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await drag.moveTo(rig.cell(tester, 2, 6));
    await tester.pump();
    await drag.moveTo(rig.cell(tester, 3, 2));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(
      pty.written.join(),
      '\x1b[<0;3;5M\x1b[<0;1;2M\x1b[<32;3;7M\x1b[<32;16;6M\x1b[<0;16;6m',
      reason: 'words of a cell dragged out start over at the top',
    );
    expect(rig.conductor.shown!.controller.highlights, isEmpty);
  }, variant: _macOS);

  testWidgets('a program asking for the clipboard hears nothing', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, Object?>{'text': 'what the owner copied'}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');
    pty.written.clear();

    pty.say('\x1b]52;c;?\x07');
    await tester.pump();
    await tester.pump();

    expect(pty.written, isEmpty);
  });

  /// Decision 10: the reason is `claude`'s own words, so they stay on the
  /// screen, and the line under them says only how it ended.
  testWidgets('a failed launch keeps its output over the line with its code', (
    tester,
  ) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.launch(tester);

    pty.say('Error: the folder is not trusted');
    pty.leave(code: 1);
    await tester.pump();
    await tester.pump();

    final console = rig.conductor.shown!;
    expect(console.state, isA<ConsoleLaunchFailed>());
    expect(find.byType(TerminalView), findsOneWidget);
    expect(
      console.terminal.buffer.lines[0].getText(),
      'Error: the folder is not trusted',
    );
    expect(find.text('Launch failed (code 1)'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
    expect(
      tester.getRect(_again).top,
      greaterThanOrEqualTo(tester.getRect(find.byType(TerminalView)).bottom),
    );
  });

  testWidgets('a viewer that failed keeps its words over the line with its '
      'code', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.open(tester, 'aaaaaaaa');

    pty.say("Couldn't wake aaaaaaaa \u2014 Workspace not trusted.");
    pty.leave(code: 1);
    await tester.pump();
    await tester.pump();

    final console = rig.conductor.shown!;
    expect(console.state, isA<ConsoleAttachFailed>());
    expect(
      console.terminal.buffer.lines[0].getText(),
      "Couldn't wake aaaaaaaa \u2014 Workspace not trusted.",
    );
    expect(
      find.text("Couldn't open the conversation (code 1)"),
      findsOneWidget,
    );
    expect(
      tester.getRect(_again).top,
      greaterThanOrEqualTo(tester.getRect(find.byType(TerminalView)).bottom),
    );

    await tester.tap(_again);
    await tester.pump();
    await tester.pump();

    expect(rig.world.ptys, hasLength(2));
    expect(rig.conductor.shown!.state, isA<ConsoleLive>());

    rig.world.ptys.last.leave(code: 1);
    await tester.pump();
    await tester.pump();
    await tester.tap(_close);
    await tester.pump();

    expect(rig.conductor.consoles, isEmpty);
    expect(rig.conductor.takeShownLeft(), isTrue);
  });

  test('the line of a failed viewer names its code', () {
    expect(
      lookupAppLocalizations(const Locale('ru')).attachFailedCode(1),
      'Беседа не открылась (код 1)',
    );
  });

  testWidgets('a launch ended by a signal says the signal', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.launch(tester);

    pty.leave(signal: 9);
    await tester.pump();
    await tester.pump();

    expect(find.text('Launch failed (signal 9)'), findsOneWidget);
  });

  /// An exit nobody could read has no number to give: the line says the
  /// launch failed and nothing more.
  test('the line of a failed launch names its code, its signal or neither', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));

    expect(
      launchFailureLine(en, const ConsoleLaunchFailed(code: 0)),
      'Launch failed (code 0)',
    );
    expect(
      launchFailureLine(en, const ConsoleLaunchFailed(signal: 15)),
      'Launch failed (signal 15)',
    );
    expect(launchFailureLine(en, const ConsoleLaunchFailed()), 'Launch failed');
    expect(
      launchFailureLine(ru, const ConsoleLaunchFailed(code: 3)),
      'Запуск не удался (код 3)',
    );
    expect(
      launchFailureLine(ru, const ConsoleLaunchFailed(signal: 9)),
      'Запуск не удался (сигнал 9)',
    );
    expect(
      launchFailureLine(ru, const ConsoleLaunchFailed()),
      'Запуск не удался',
    );
  });

  testWidgets('try again launches the same folder again in the same place', (
    tester,
  ) async {
    final rig = _Rig();
    await rig.pump(tester);
    rig.conductor.open('aaaaaaaa');
    await tester.pump();
    final pty = await rig.launch(tester);
    final failed = rig.conductor.shown!;
    pty.leave(code: 1);
    await tester.pump();
    await tester.pump();

    await tester.tap(_again);
    await tester.pump();
    await tester.pump();

    final again = rig.conductor.shown!;
    expect(again, isNot(same(failed)));
    expect(again.launch, _panel);
    expect(again.state, isA<ConsoleLive>());
    expect(rig.conductor.consoles.indexOf(again), 1);
    expect(rig.world.spawns, hasLength(3));
    expect(rig.world.spawns.last.arguments, ['--bg']);
    expect(rig.world.spawns.last.workingDirectory, _panel.folder);
    expect(_again, findsNothing);
    expect(rig.closes, 0);
  });

  testWidgets('close is the centre\'s to answer', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    final pty = await rig.launch(tester);
    pty.leave(code: 2);
    await tester.pump();
    await tester.pump();

    await tester.tap(_close);
    await tester.pump();

    expect(rig.closes, 1);
    expect(rig.world.spawns, hasLength(1));
  });

  group('the bottom terminal', () {
    /// The test's screen: 582 under the strip.
    const centre = Size(800, 600);
    const below = 600 - 18;

    /// Lets the shell go, as Cmd-Q does: a live shell is asked what it runs
    /// on a timer, and a case must not end with one pending.
    Future<void> quit(_Rig rig) async => rig.conductor
        .existingBottomOf(rig.conductor.shown!)
        ?.release(quitting: true);

    /// The view the keys go to now.
    TerminalView? focused() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<TerminalView>();

    bool bottomFocused(WidgetTester tester) =>
        identical(focused(), tester.widget(_bottomView));

    /// A few frames: the press, the start after the frame, the shell live.
    Future<void> frames(WidgetTester tester) async {
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump();
      }
    }

    /// Control with the physical backquote key — left of 1 on an ANSI
    /// keyboard, by the left Shift on an ISO one — in the Russian layout.
    Future<void> controlBackquote(WidgetTester tester) async {
      await tester.sendKeyDownEvent(_control, platform: 'macos');
      await tester.sendKeyDownEvent(
        _yo,
        physicalKey: PhysicalKeyboardKey.backquote,
        platform: 'macos',
      );
      await tester.sendKeyUpEvent(
        _yo,
        physicalKey: PhysicalKeyboardKey.backquote,
        platform: 'macos',
      );
      await tester.sendKeyUpEvent(_control, platform: 'macos');
      await frames(tester);
    }

    /// «View → Terminal» or ⌘J: the host's word, through the conductor.
    Future<void> menuToggle(_Rig rig, WidgetTester tester) async {
      rig.conductor.bottomToggle!();
      await frames(tester);
    }

    /// The shells started, apart from the viewers.
    List<FakeConsolePty> shells(_Rig rig) => [
      for (final pty in rig.world.ptys)
        if (pty.spawn?.executable == '/bin/zsh') pty,
    ];

    /// The owner's word of 2026-11-12: «сделай то же самое с плашкой нижнего
    /// терминала; только ручка пусть будет слева. но здесь ручка пусть
    /// не наезжает сверху на консоль и сводку - выдели для неё пространство»,
    /// then «ручку терминала вправо».
    testWidgets('the strip is a line across the centre with a handle on the '
        'right that says Terminal, in room of its own', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      final strip = tester.getRect(_strip);
      // A row of the console's high, its handle and line at the bottom:
      // «все символы в истории и своде должны быть на своих местах
      // синхронно с консолью» (the owner, 2026-11-26).
      expect(strip.size, Size(800, consoleCell().height));
      expect(
        tester.getRect(find.byKey(const Key('bottom-stroke'))).bottom,
        strip.bottom,
      );
      final handle = tester.getRect(_handle);
      expect(
        find.descendant(of: _handle, matching: find.text('Terminal')),
        findsOneWidget,
      );
      // «добавь значок и клавиши в ручки» (the owner, 2026-11-12); the sign
      // went the next day, «убери значки из ручек» (2026-11-13), and the
      // keys too: «текст клавиш убери с обеих ручек» (2026-11-28).
      expect(
        find.descendant(of: _handle, matching: find.byType(AgentMark)),
        findsNothing,
      );
      expect(
        find.descendant(of: _handle, matching: find.text('⌘J')),
        findsNothing,
      );
      // «не показывай тултип» (the owner, 2026-11-12).
      expect(
        find.descendant(of: _strip, matching: find.byType(Tooltip)),
        findsNothing,
      );
      // «ручку терминала вправо» (the owner, 2026-11-12).
      expect(handle.right, 800 - DrawerLine.inset);
      expect(
        handle.top,
        strip.bottom - DrawerLine.height,
        reason: 'over the line, in its own room, at the bottom of the row',
      );
      expect(handle.bottom, strip.bottom - DrawerLine.thickness);
      expect(tester.getBottomLeft(_strip).dy, 600, reason: 'nothing under it');
      expect(_bottomView, findsNothing);
      expect(shells(rig), isEmpty, reason: 'nothing starts until it opens');
      expect(_shadow, findsNothing, reason: 'closed, it casts none');
    }, variant: _macOS);

    /// «терминалу и сводке добавь тень» (the owner's TODO.md, 2026-11-13):
    /// open, the terminal's shadow falls up from its line over what stands
    /// over it, under its handle, as History's falls down on the console.
    testWidgets('the open terminal casts a shadow up from its line', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      expect(_shadow, findsNothing);

      await tester.tap(_strip);
      await frames(tester);
      expect(_bottomView, findsOneWidget);
      final shadow = tester.getRect(_shadow);
      final stroke = tester.getRect(find.byKey(const Key('bottom-stroke')));
      expect(shadow.bottom, stroke.top, reason: 'right over the line');
      // Short and light, up: «тень сверху - лишь небольшим отголоском -
      // небольшая, лёгкая» (the owner, 2026-11-13).
      expect(shadow.height, DrawerLine.upShadowDepth);
      expect(shadow.width, stroke.width);
      final gradient =
          (tester
                          .widget<DecoratedBox>(
                            find.descendant(
                              of: _shadow,
                              matching: find.byType(DecoratedBox),
                            ),
                          )
                          .decoration
                      as BoxDecoration)
                  .gradient!
              as LinearGradient;
      expect(
        gradient.begin,
        Alignment.bottomCenter,
        reason: 'dark at the line',
      );
      expect(gradient.colors.first, DrawerLine.upShadowColour);
      expect(
        tester.getRect(_handle).top,
        lessThan(shadow.top),
        reason: 'the handle over it',
      );

      await tester.tap(_strip);
      await frames(tester);
      expect(_bottomView, findsNothing);
      expect(_shadow, findsNothing);
      await quit(rig);
    }, variant: _macOS);

    /// TODO.md, the owner's, 2026-11-11: «у заголовка нижнего терминала
    /// убери нижнюю темную полосу. цвет для всей плашки заголовка возьми
    /// из раздела терминалов», and then «верхнюю полосу плашки терминала
    /// сделай тоже цветом из палитры раздела» and «разделительную полосу
    /// сделай потемнее».
    testWidgets("the strip wears the Terminals section's colour", (
      tester,
    ) async {
      final rig = _Rig()..sections = SessionSections();
      addTearDown(rig.sections!.dispose);
      await rig.pump(tester, mode: ThemeMode.dark, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      Color handle() =>
          (tester
                      .widget<Container>(
                        find
                            .descendant(
                              of: _handle,
                              matching: find.byType(Container),
                            )
                            .first,
                      )
                      .decoration!
                  as BoxDecoration)
              .color!;
      Color? words() => tester
          .widget<Text>(
            find.descendant(of: _handle, matching: find.text('Terminal')),
          )
          .style
          ?.color;
      // The band of the section's heading as the panel draws it:
      // «а сейчас цвет фона ручки не такой как фон раздела терминалов?»
      // (the owner, 2026-11-13).
      Color band(SectionPaint paint) =>
          headingBand(saqlumeDarkTheme, paint.colour(Brightness.dark));
      // «сделай линии ярче. уровень ручки при этом под линией» (the
      // owner, 2026-11-12): the line the section's own colour, its handle
      // the heading's band.
      Finder line(SectionPaint paint) => find.descendant(
        of: _strip,
        matching: find.byWidgetPredicate(
          (w) =>
              w is ColoredBox &&
              w.key == const Key('bottom-stroke') &&
              w.color == paint.colour(Brightness.dark),
        ),
      );

      expect(
        handle(),
        band(defaultSectionPaint),
        reason: 'grey, as the section with no colour of the owner',
      );
      expect(line(defaultSectionPaint), findsOneWidget);
      expect(words(), defaultSectionPaint.words(Brightness.dark));

      const teal = SectionPaint(hue: SectionHue.teal, step: 0, byOwner: true);
      rig.sections!.paintTerminals(teal);
      await tester.pump();
      expect(handle(), band(teal), reason: 'the colour he chose');
      expect(line(teal), findsOneWidget);
      expect(words(), teal.words(Brightness.dark));
    }, variant: _macOS);

    /// The session's name and state left for the window's bar on 2026-11-11:
    /// «перенеси строку статуса вниз на всю ширину приложения». Of what the
    /// session says of its work nothing stands over the page since task 614:
    /// the page's own header has it.
    testWidgets("the plates of the tasks held stand at History's top, as wide "
        'as it, and nothing of the summary', (tester) async {
      final rig = _Rig()
        ..history = true
        ..historyFull = true
        ..held = _Board('#80 the header')
        ..session = AgentSession.fromJson({
          ...agentSessionJson(
            vendor: 'claude',
            name: 'panel',
            jobId: 'aaaaaaaa',
          ),
          'summary': {
            'overall': 'Fixing the agents panel',
            'now': 'writing the field test',
            'at': '2026-11-06T13:40:00.000Z',
          },
        });
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      final field = find.byKey(const ValueKey('session-words'));
      expect(find.byKey(const ValueKey('session-status-line')), findsNothing);
      expect(
        tester.getTopLeft(field).dy,
        tester.getTopLeft(find.byKey(const ValueKey('history-over'))).dy,
      );
      expect(tester.getSize(field).width, 800);
      expect(tester.getBottomLeft(_strip).dy, 600);
      expect(
        tester
            .widgetList<RichText>(
              find.descendant(of: field, matching: find.byType(RichText)),
            )
            .map((text) => text.text.toPlainText()),
        ['#80 the header'],
      );
      // On the side panels' ground: «фон у сводки верни как был» (the
      // owner, 2026-11-26).
      expect(
        tester.widget<ColoredBox>(field).color,
        panelGround(Theme.of(tester.element(field)).brightness),
      );
    }, variant: _macOS);

    /// «мы можем вычислить высоту консоли с полным кол-вом строк, чтобы
    /// избежать лишнего пробела между последней строкой и сводкой?» (the
    /// owner, 2026-11-09): the console is as high as its whole rows, its last
    /// one on the terminal's strip (on the field while the summary stood
    /// under it), and the part of a row left over stands over the first.
    testWidgets("the console is whole rows, its last on the terminal's strip", (
      tester,
    ) async {
      final rig = _Rig()
        ..session = AgentSession.fromJson({
          ...agentSessionJson(vendor: 'claude', jobId: 'aaaaaaaa'),
          'summary': {
            'overall': 'writing the field test',
            'at': '2026-11-06T13:40:00.000Z',
          },
        });
      final row = consoleCell().height;
      for (final height in [600.0, 600.0 + row / 3, 600.0 + row * 2 / 3]) {
        await rig.pump(tester, size: Size(centre.width, height));
        await rig.open(tester, 'aaaaaaaa');
        final view = find.byType(TerminalView);
        final rows = tester.getSize(view).height / row;
        expect(rows - rows.floor(), lessThan(0.01), reason: 'at $height');
        expect(
          tester.getBottomLeft(view).dy,
          tester.getTopLeft(_strip).dy,
          reason: 'at $height',
        );
        expect(
          rig.conductor.shown!.terminal.viewHeight,
          rows.floor(),
          reason: 'at $height',
        );
      }
    }, variant: _macOS);

    /// «сделать свои promptSuggestion через set_summary», «можно предложить
    /// несколько вариантов» (the owner, 2026-11-12). On the terminal's
    /// strip while History is closed, a box each, whole: the field keeps
    /// none since «убери подсказки» (the owner, 2026-11-26), History has
    /// them. A click
    /// sends one, a Command-click only puts it
    /// into the prompt: «подсказки при обычном нажатии отправляй сразу»,
    /// then «сделай в подсказках Cmd-click вместо долгого нажатия» (the
    /// owner's TODO.md, 2026-11-13); a long press put it in before.
    testWidgets('a click sends a suggestion, a Command-click puts it in', (
      tester,
    ) async {
      final pressed = actionsHeard();
      const ways = ['собери и покажи', 'прогони проверку'];
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(
            vendor: 'claude',
            name: 'panel',
            jobId: 'aaaaaaaa',
            // Waiting for the owner: at work, its ways are spent.
            state: 'idleInferred',
          ),
          'summary': {
            'now': 'жду',
            'overall': 'Чиню панель',
            'suggestions': ways,
            'at': '2026-11-12T17:40:00.000Z',
          },
        });
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      Finder box(int index) => find.byKey(ValueKey('strip-suggestion-$index'));
      await tester.tap(box(1));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));
      expect(pty.written, [
        '\x1b[200~прогони проверку\x1b[201~',
        '\r',
      ], reason: 'sent');

      pty.written.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(box(0));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 600));
      expect(pty.written, ['\x1b[200~собери и покажи\n\x1b[201~']);
      await tester.pump(const Duration(seconds: 11));
      expect(pty.written, [
        '\x1b[200~собери и покажи\n\x1b[201~',
      ], reason: 'no Enter: the owner finishes it, on a line of its own');
      // «заведи лог на нажатия на подсказки» (the owner, task 355).
      expect(
        [
          for (final each in pressed)
            (each['place'], each['how'], each['text']),
        ],
        [
          ('strip', 'sent', 'прогони проверку'),
          ('strip', 'inserted', 'собери и покажи'),
        ],
      );
      expect(pressed.first['session_name'], 'panel');
    }, variant: _macOS);

    /// «беседе нужно собственное поле для ввода промпта прям из Беседы»
    /// (the owner's task 74, 2026-12-03): what is written there goes to the
    /// session's console as the owner's prompt, and is sent.
    testWidgets("a prompt written in History's own field is sent in the "
        'console', (tester) async {
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson(
          agentSessionJson(vendor: 'claude', name: 'panel', jobId: 'aaaaaaaa'),
        );
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      var dropped = false;
      expect(
        chosenWays.sendPrompt(
          rig.session!.id,
          'почини\nтесты',
          onDropped: () => dropped = true,
        ),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));
      expect(pty.written, ['\x1b[200~почини\nтесты\x1b[201~', '\r']);
      await tester.pump(const Duration(seconds: 11));
      expect(dropped, isFalse);
    }, variant: _macOS);

    // «окно держит отправленный промпт ... около 3 секунд» (the owner's
    // task 258): a prompt held goes to the console of its session after
    // its view went with a change of session.
    testWidgets("a prompt bound to History's console goes to it after its "
        'view is gone', (tester) async {
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson(
          agentSessionJson(vendor: 'claude', name: 'panel', jobId: 'aaaaaaaa'),
        );
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();
      final send = chosenWays.bindPrompt(rig.session!.id)!;

      await tester.pumpWidget(const SizedBox());
      expect(chosenWays.takesPrompt(rig.session!.id), isFalse);
      var dropped = false;
      expect(
        send('почини', images: const [], onDropped: () => dropped = true),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));
      expect(pty.written, ['\x1b[200~почини\x1b[201~', '\r']);
      expect(dropped, isFalse);
    }, variant: _macOS);

    // Task 346: none of it goes into the question. Task 411: it waits for
    // the question, and goes once it went.
    testWidgets("a prompt from History's field goes to no question of Claude "
        'Code, waits for it to go and goes then', (tester) async {
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson(
          agentSessionJson(vendor: 'claude', name: 'panel', jobId: 'aaaaaaaa'),
        );
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump(const Duration(seconds: 2));
      pty.say(claudeAsks);
      await tester.pump(const Duration(seconds: 1));
      pty.written.clear();
      final id = rig.session!.id;
      final asks = chosenWays.bindAsks(id)!;

      final dropped = <bool>[];
      expect(
        chosenWays.sendPrompt(
          id,
          'почини',
          onDropped: () => dropped.add(asks()),
        ),
        isTrue,
      );
      await tester.pump(const Duration(seconds: 11));
      expect(asks(), isTrue);
      expect(dropped, isEmpty);
      expect(pty.written, isEmpty);
      pty.say(claudePrompt);
      await tester.pump();
      expect(asks(), isFalse);
      // A moment after the question went: a compaction chosen in it begins
      // then (codex review of task 411, round 1, finding 1).
      await tester.pump(const Duration(seconds: 5));
      expect(pty.written, isEmpty);
      await tester.pump(const Duration(seconds: 3));
      expect(pty.written, ['\x1b[200~почини\x1b[201~', '\r']);
      expect(dropped, isEmpty);
    }, variant: _macOS);

    // «Отклик на нажатие» in docs/conventions.md: a prompt from History's
    // field takes no other's place, and one never pasted says so.
    testWidgets("a prompt from History's field is refused while another "
        'waits, and one never pasted is dropped back', (tester) async {
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson(
          agentSessionJson(vendor: 'claude', name: 'panel', jobId: 'aaaaaaaa'),
        );
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      // No prompt up any more: the agent asks in the console, say.
      pty.say(claudePrompt);
      await tester.pump();
      pty.say('\x1b[?2004l\x1b[2J> ');
      await tester.pump();
      pty.written.clear();
      final id = rig.session!.id;
      final dropped = <String>[];

      expect(
        chosenWays.sendPrompt(id, 'почини', onDropped: () => dropped.add('a')),
        isTrue,
      );
      expect(
        chosenWays.sendPrompt(id, 'влей', onDropped: () => dropped.add('b')),
        isFalse,
        reason: 'it would take the place of the one waiting',
      );
      await tester.pump(const Duration(seconds: 11));
      expect(dropped, ['a']);
      expect(pty.written, isEmpty);
    }, variant: _macOS);

    // Task 572: three things sent a session still waking, each the way it
    // is sent; the strip took no press and a second prompt was refused.
    testWidgets('a session still waking takes prompts of its Conversation '
        'and ways of the strip, and types them in turn', (tester) async {
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(
            vendor: 'claude',
            name: 'panel',
            jobId: 'aaaaaaaa',
            state: 'idleInferred',
          ),
          'summary': {
            'now': 'жду',
            'overall': 'Чиню панель',
            'suggestions': ['собери и покажи', 'прогони проверку'],
            'at': '2026-11-12T17:40:00.000Z',
          },
        });
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      final id = rig.session!.id;
      final dropped = <String>[];
      expect(
        chosenWays.sendPrompt(id, 'почини', onDropped: () => dropped.add('a')),
        isTrue,
      );
      await tester.pump(const Duration(minutes: 1));
      expect(pty.written.where((bytes) => bytes.contains('\x1b[200~')), []);

      // The rest while the first is being typed.
      pty.written.clear();
      pty.say(claudePrompt);
      await tester.pump(const Duration(milliseconds: 100));
      expect(chosenWays.bindBusy(id)!(), isTrue);
      Finder box(int index) => find.byKey(ValueKey('strip-suggestion-$index'));
      await tester.tap(box(0));
      await tester.pump();
      expect(chosenWays.stripSending(id), isFalse, reason: 'takes the next');
      await tester.tap(box(1));
      expect(
        chosenWays.sendPrompt(id, 'влей', onDropped: () => dropped.add('b')),
        isTrue,
      );
      for (var turn = 0; turn < 24; turn++) {
        pty.say(claudePrompt);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(pty.written, [
        for (final text in [
          'почини',
          'собери и покажи',
          'прогони проверку',
          'влей',
        ]) ...['\x1b[200~$text\x1b[201~', '\r'],
      ]);
      expect(dropped, isEmpty);
    }, variant: _macOS);

    // The review of the task, round 1, findings 3 and 4: the field's prompt
    // is held three seconds, and the session comes up within them.
    for (final strip in [true, false]) {
      testWidgets(
        '${strip ? 'a way of the strip and ' : ''}a second prompt sent '
        'while the first counts down go after it, the session up '
        'meanwhile',
        (tester) async {
          addTearDown(conversationPromptDrafts.clear);
          addTearDown(heldSends.forget);
          final keys = FocusNode();
          addTearDown(keys.dispose);
          final rig = _Rig()
            ..history = true
            ..historyFull = true
            ..session = AgentSession.fromJson({
              ...agentSessionJson(
                vendor: 'claude',
                name: 'panel',
                jobId: 'aaaaaaaa',
                state: 'idleInferred',
              ),
              'summary': {
                'now': 'жду',
                'overall': 'Чиню панель',
                'suggestions': ['собери и покажи', 'прогони проверку'],
                'at': '2026-11-12T17:40:00.000Z',
              },
            });
          rig.historyFields = ConversationPrompt(
            session: rig.session!,
            focusNode: keys,
          );
          await rig.pump(tester, size: centre);
          final pty = await rig.open(tester, 'aaaaaaaa');
          final field = find.byKey(const ValueKey('conversation-prompt-field'));
          Future<void> send(String text) async {
            await tester.enterText(field, text);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pump();
          }

          await send('почини');
          if (strip) {
            // On the console's tab, and back.
            rig.historyFull = false;
            await rig.pump(tester, size: centre);
            await tester.tap(find.byKey(const ValueKey('strip-suggestion-0')));
            rig.historyFull = true;
            await rig.pump(tester, size: centre);
          }
          await tester.pump(const Duration(milliseconds: 700));
          await send('влей');
          expect(heldSends.of(rig.session!.id), hasLength(2));
          pty.written.clear();
          for (var turn = 0; turn < 24; turn++) {
            pty.say(claudePrompt);
            await tester.pump(const Duration(milliseconds: 500));
          }
          expect(pty.written.where((bytes) => bytes.contains('200~')), [
            for (final text in ['почини', if (strip) 'собери и покажи', 'влей'])
              '\x1b[200~$text\x1b[201~',
          ]);
          expect(
            conversationPromptDrafts[promptDraftKey(rig.session!)],
            isNull,
            reason: 'none refused',
          );
        },
        variant: _macOS,
      );
    }

    // The review of the task, round 2, findings 4 and 5: a way pressed
    // beside a prompt of the Conversation counting down.
    for (final putIn in [true, false]) {
      testWidgets(
        putIn
            ? 'a way only put in goes after the prompt sent after it, which '
                  'is not refused for it'
            : 'Escape puts a prompt counting down and the way pressed after '
                  'it back in the order pressed',
        (tester) async {
          addTearDown(conversationPromptDrafts.clear);
          addTearDown(heldSends.forget);
          final keys = FocusNode();
          addTearDown(keys.dispose);
          final rig = _Rig()
            ..history = true
            ..session = AgentSession.fromJson({
              ...agentSessionJson(
                vendor: 'claude',
                name: 'panel',
                jobId: 'aaaaaaaa',
                state: 'idleInferred',
              ),
              'summary': {
                'now': 'жду',
                'overall': 'Чиню панель',
                'suggestions': ['собери и покажи', 'прогони проверку'],
                'at': '2026-11-12T17:40:00.000Z',
              },
            });
          rig.historyFields = ConversationPrompt(
            session: rig.session!,
            focusNode: keys,
          );
          await rig.pump(tester, size: centre);
          final pty = await rig.open(tester, 'aaaaaaaa');
          Future<void> way() async {
            rig.historyFull = false;
            await rig.pump(tester, size: centre);
            if (putIn) await tester.sendKeyDownEvent(_meta);
            await tester.tap(find.byKey(const ValueKey('strip-suggestion-0')));
            if (putIn) await tester.sendKeyUpEvent(_meta);
            await tester.pump();
          }

          Future<void> prompt() async {
            rig.historyFull = true;
            await rig.pump(tester, size: centre);
            await tester.enterText(
              find.byKey(const ValueKey('conversation-prompt-field')),
              'почини',
            );
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pump();
          }

          final key = promptDraftKey(rig.session!);
          if (!putIn) {
            await prompt();
            await way();
            expect(heldSends.of(rig.session!.id), hasLength(1));
            expect(rig.conductor.shown!.heldWords, hasLength(1));
            expect(takeBackSends(rig.session!.id), isTrue);
            expect(
              conversationPromptDrafts[key]?.text,
              'почини\nсобери и покажи',
            );
            expect(takeBackSends(rig.session!.id), isFalse);
            return;
          }
          await way();
          await prompt();
          pty.written.clear();
          for (var turn = 0; turn < 24; turn++) {
            pty.say(claudePrompt);
            await tester.pump(const Duration(milliseconds: 500));
          }
          expect(pty.written.where((bytes) => bytes.contains('200~')), [
            for (final text in ['почини', 'собери и покажи\n'])
              '\x1b[200~$text\x1b[201~',
          ]);
          expect(conversationPromptDrafts[key], isNull, reason: 'none refused');
        },
        variant: _macOS,
      );
    }

    // The review of the task, round 1, finding 1.
    testWidgets('a way given back goes before the draft the last run of the '
        'window kept, which no field has read yet', (tester) async {
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(
            vendor: 'claude',
            name: 'panel',
            jobId: 'aaaaaaaa',
            state: 'idleInferred',
          ),
          'summary': {
            'now': 'жду',
            'overall': 'Чиню панель',
            'suggestions': ['собери и покажи'],
            'at': '2026-11-12T17:40:00.000Z',
          },
        });
      final folder = Directory.systemTemp.createTempSync('drafts-572');
      addTearDown(() => folder.deleteSync(recursive: true));
      final key = promptDraftKey(rig.session!);
      conversationPromptDrafts
        ..clear()
        ..disk = (PromptDrafts(folder.path)
          ..keep(key, PromptDraft.atEnd('с прошлого раза')));
      addTearDown(conversationPromptDrafts.clear);
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await tester.tap(find.byKey(const ValueKey('strip-suggestion-0')));
      await tester.pump(const Duration(seconds: 1));
      expect(chosenWays.takeBackPrompts(rig.session!.id), isTrue);
      expect(
        conversationPromptDrafts[key]?.text,
        'собери и покажи\nс прошлого раза',
      );
    }, variant: _macOS);

    testWidgets('a way pressed for a session that never came up is back in '
        "its Conversation's prompt, said not sent; one taken back, unsaid", (
      tester,
    ) async {
      addTearDown(conversationPromptDrafts.clear);
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(
            vendor: 'claude',
            name: 'panel',
            jobId: 'aaaaaaaa',
            state: 'idleInferred',
          ),
          'summary': {
            'now': 'жду',
            'overall': 'Чиню панель',
            'suggestions': ['собери и покажи', 'прогони проверку'],
            'at': '2026-11-12T17:40:00.000Z',
          },
        });
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      final session = rig.session!;
      Finder box(int index) => find.byKey(ValueKey('strip-suggestion-$index'));
      String? draft() =>
          conversationPromptDrafts[promptDraftKey(session)]?.text;

      await tester.tap(box(0));
      await tester.pump(const Duration(seconds: 20));
      expect(draft(), isNull);
      expect(chosenWays.takeBackPrompts(session.id), isTrue);
      expect(draft(), 'собери и покажи');
      expect(chosenWays.takeBackPrompts(session.id), isFalse);

      await tester.tap(box(1));
      await tester.pump(const Duration(seconds: 20));
      pty.leave(code: 1);
      await tester.pump();
      expect(draft(), 'прогони проверку\nсобери и покажи');
    }, variant: _macOS);

    /// «в подсказках при нажатии Cmd-click добавляй перевод строки, чтобы
    /// можно было за раз выбрать несколько вариантов» (the owner's TODO.md,
    /// 2026-11-13): ways Command-clicked one after another, faster than the
    /// console takes them, all go in, a line each, and a plain click on the
    /// last sends them together.
    testWidgets('suggestions Command-clicked in a row gather in the prompt', (
      tester,
    ) async {
      const ways = ['собери и покажи', 'прогони проверку', 'влей'];
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(
            vendor: 'claude',
            name: 'panel',
            jobId: 'aaaaaaaa',
            // Waiting for the owner: at work, its ways are spent.
            state: 'idleInferred',
          ),
          'summary': {
            'now': 'жду',
            'suggestions': ways,
            'at': '2026-11-12T17:40:00.000Z',
          },
        });
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      Finder box(int index) => find.byKey(ValueKey('strip-suggestion-$index'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(box(0));
      await tester.tap(box(1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(box(2));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));
      expect(pty.written, [
        '\x1b[200~собери и покажи\nпрогони проверку\nвлей\x1b[201~',
        '\r',
      ], reason: 'none lost, one message');

      pty.written.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(box(0));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(box(1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(seconds: 11));
      expect(pty.written, [
        '\x1b[200~собери и покажи\n\x1b[201~',
        '\x1b[200~прогони проверку\n\x1b[201~',
      ], reason: 'one taken already, the next goes after it');
    }, variant: _macOS);

    /// «в подсказках нужно сделать рекомендуемые. агент сам отмечает
    /// рекомендуемые. при показе их добавлять в начало звездочку. порядок
    /// показа подсказок важен, но пусть решение о порядке принимает агент»
    /// (the owner in TODO.md, 2026-11-13): the session's order, a star before
    /// the recommended, and a click sends the words without it.
    testWidgets(
      'a recommended suggestion wears a star and is sent without it',
      (tester) async {
        const ways = ['собери и покажи', 'прогони проверку', 'влей'];
        final rig = _Rig()
          ..history = true
          ..session = AgentSession.fromJson({
            ...agentSessionJson(
              vendor: 'claude',
              name: 'panel',
              jobId: 'aaaaaaaa',
              // Waiting for the owner: at work, its ways are spent.
              state: 'idleInferred',
            ),
            'summary': {
              'now': 'жду',
              'suggestions': ways,
              'recommended': ['прогони проверку'],
              'at': '2026-11-12T17:40:00.000Z',
            },
          });
        await rig.pump(tester, size: centre);
        final pty = await rig.open(tester, 'aaaaaaaa');
        pty.say(claudePrompt);
        await tester.pump();
        pty.written.clear();

        Finder box(int index) =>
            find.byKey(ValueKey('strip-suggestion-$index'));
        expect(
          find.descendant(of: box(0), matching: find.text('собери и покажи')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: box(1),
            matching: find.text('★ прогони проверку'),
          ),
          findsOneWidget,
          reason: 'where the session put it, with a star',
        );
        expect(
          find.descendant(of: box(2), matching: find.text('влей')),
          findsOneWidget,
        );

        await tester.tap(box(1));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(seconds: 1));
        expect(pty.written, ['\x1b[200~прогони проверку\x1b[201~', '\r']);
      },
      variant: _macOS,
    );

    /// «в подсказках добавь возможность агенту сообщить, что промпт требует
    /// исправления пользователем. такой промпт при нажатии не отправляется
    /// сразу, действует всегда как Cmd-click» (the owner in TODO.md,
    /// 2026-11-13): a draft wears a pencil, and a plain click only puts its
    /// words into the prompt; the other ways still go at a click.
    testWidgets(
      'a draft suggestion wears a pencil and a click only puts it in',
      (tester) async {
        const ways = ['влей в main', 'покажи ветку <имя>'];
        final rig = _Rig()
          ..history = true
          ..session = AgentSession.fromJson({
            ...agentSessionJson(
              vendor: 'claude',
              name: 'panel',
              jobId: 'aaaaaaaa',
              // Waiting for the owner: at work, its ways are spent.
              state: 'idleInferred',
            ),
            'summary': {
              'now': 'жду',
              'suggestions': ways,
              'recommended': ['покажи ветку <имя>'],
              'drafts': ['покажи ветку <имя>'],
              'at': '2026-11-12T17:40:00.000Z',
            },
          });
        await rig.pump(tester, size: centre);
        final pty = await rig.open(tester, 'aaaaaaaa');
        pty.say(claudePrompt);
        await tester.pump();
        pty.written.clear();

        Finder box(int index) =>
            find.byKey(ValueKey('strip-suggestion-$index'));
        expect(
          find.descendant(of: box(0), matching: find.text('влей в main')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: box(1),
            matching: find.text('★ ✎ покажи ветку <имя>'),
          ),
          findsOneWidget,
          reason: "a star and a pencil, the session's order kept",
        );

        await tester.tap(box(1));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(seconds: 11));
        expect(pty.written, [
          '\x1b[200~покажи ветку <имя>\n\x1b[201~',
        ], reason: 'no Enter: the owner corrects it first');

        pty.written.clear();
        await tester.tap(box(0));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(seconds: 1));
        expect(pty.written, [
          '\x1b[200~влей в main\x1b[201~',
          '\r',
        ], reason: 'a way that is not a draft still goes');
      },
      variant: _macOS,
    );

    /// «если сводка свернута, показывай подсказки на самой строке, где
    /// стоит ручка сводки. шрифт такой же как у ручки», then «подсказки на
    /// полосе сделай не жирными», «прижми к левому краю и не сокращай. если
    /// не вмещаются, сделай скролл» (the owner, 2026-11-13): with History
    /// closed, and its summary with it, the suggestions stand on the
    /// terminal's strip from its left, whole, in the handle's type but not
    /// bold, a wheel scrolling them sideways; a press there sends one as
    /// the field's does. On History's tab, they are its page's.
    testWidgets("with the console's tab the suggestions stand on the strip", (
      tester,
    ) async {
      final ways = [
        'собери и покажи',
        'прогони проверку',
        'длинная подсказка, которой не хватит места ' * 3,
      ];
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(
            vendor: 'claude',
            name: 'panel',
            jobId: 'aaaaaaaa',
            // Waiting for the owner: at work, its ways are spent.
            state: 'idleInferred',
          ),
          'summary': {
            'overall': 'Чиню панель',
            'suggestions': ways,
            'at': '2026-11-13T07:20:00.000Z',
          },
        });
      await rig.pump(tester, size: centre);
      final pty = await rig.open(tester, 'aaaaaaaa');
      pty.say(claudePrompt);
      await tester.pump();
      pty.written.clear();

      Finder box(int index) => find.byKey(ValueKey('strip-suggestion-$index'));
      final line = find.byKey(const ValueKey('strip-suggestions-line'));
      final strip = tester.getRect(_strip);
      expect(
        tester.getTopLeft(box(0)).dx,
        strip.left,
        reason:
            'right at the left edge: «прижми подсказки вплотную к краю, '
            'без отступа»',
      );
      for (final (index, way) in ways.indexed) {
        final rect = tester.getRect(box(index));
        expect(rect.top, greaterThanOrEqualTo(strip.top), reason: way);
        expect(rect.bottom, lessThanOrEqualTo(strip.bottom), reason: way);
        final text = tester.widget<Text>(
          find.descendant(of: box(index), matching: find.text(way)),
        );
        expect(text.overflow, isNot(TextOverflow.ellipsis), reason: 'whole');
        expect(text.style?.fontSize, DrawerLine.wordStyle.fontSize);
        expect(text.style?.fontWeight, FontWeight.w400, reason: 'not bold');
      }
      expect(
        tester.getTopLeft(box(0)).dx,
        lessThan(tester.getTopLeft(box(1)).dx),
        reason: 'in their order',
      );
      // The long one goes past the room: a wheel brings it in.
      expect(
        tester.getTopRight(box(2)).dx,
        greaterThan(tester.getTopRight(line).dx),
      );
      final first = tester.getTopLeft(box(0)).dx;
      final wheel = TestPointer(1, PointerDeviceKind.mouse);
      wheel.hover(tester.getCenter(box(1)));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 4000)));
      await tester.pump();
      expect(tester.getTopLeft(box(0)).dx, lessThan(first), reason: 'scrolled');
      expect(
        tester.getTopRight(box(2)).dx,
        moreOrLessEquals(tester.getTopRight(line).dx),
        reason: 'to its end, not past it',
      );
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, -4000)));
      await tester.pump();
      expect(tester.getTopLeft(box(0)).dx, first);
      // A trackpad's sideways swipe, which Flutter tells as a pan, not a
      // wheel.
      final pad = TestPointer(2, PointerDeviceKind.trackpad);
      final at = tester.getCenter(box(1));
      await tester.sendEventToBinding(pad.panZoomStart(at));
      await tester.sendEventToBinding(
        pad.panZoomUpdate(at, pan: const Offset(-120, 0)),
      );
      await tester.sendEventToBinding(pad.panZoomEnd());
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(box(0)).dx,
        lessThan(first),
        reason: 'a trackpad scrolls it',
      );

      await tester.tap(box(1));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));
      expect(pty.written, [
        '\x1b[200~прогони проверку\x1b[201~',
        '\r',
      ], reason: 'sent');

      rig.historyFull = true;
      await rig.pump(tester, size: centre);
      expect(box(0), findsNothing, reason: "History's tab, not on the strip");
      expect(
        find.byKey(const ValueKey('session-words-suggestion-0')),
        findsNothing,
        reason: 'nor in the field: «убери подсказки» (the owner, 2026-11-26)',
      );
    }, variant: _macOS);

    /// The summary is History's header, with no handle of its own:
    /// «сводку перемести внутрь истории как шапку - останется только одна
    /// вкладка "История"» (the owner, 2026-11-27). Under the console it
    /// stood with History's drawer, and the drawer's handle on the
    /// terminal's strip, till «убери Беседу из Консоли» (the owner,
    /// 2026-12-04): the console has its terminal's strip alone under it.
    testWidgets("with the console's tab, no summary and no History under "
        "it, the suggestions on the terminal's strip", (tester) async {
      final rig = _Rig()
        ..history = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
          'summary': {
            'now': 'жду',
            'overall': 'Чиню панель',
            'suggestions': ['дальше'],
            'at': '2026-11-13T06:40:00.000Z',
          },
        });
      await rig.pump(tester, size: const Size(800, 600));
      await rig.open(tester, 'aaaaaaaa');

      final strip = find.byKey(const ValueKey('bottom-strip-ground'));
      final main = find.byKey(const ValueKey('agent-main'));
      expect(find.byKey(const ValueKey('session-words')), findsNothing);
      expect(find.byKey(const Key('fake-history-page')), findsNothing);
      expect(find.byKey(const ValueKey('history-over')), findsNothing);
      expect(
        find.descendant(
          of: strip,
          matching: find.byKey(const ValueKey('strip-suggestions')),
        ),
        findsOneWidget,
      );
      expect(tester.getRect(strip).top, tester.getRect(main).bottom);
      expect(
        tester.widget<ColoredBox>(strip).color,
        consoleTheme(Brightness.light).background,
      );
      expect(tester.takeException(), isNull);
    });

    // The session's summary stood here, an empty one with a hint, till the
    // page took its own header back (task 614): with no task of the
    // tracker's held, the page starts at the top.
    testWidgets('a session with no task held has its page in History up to '
        'the top, no line over it', (tester) async {
      final rig = _Rig()
        ..history = true
        ..historyFull = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
          'summary': {
            'overall': 'Чиню панель',
            'at': '2026-11-12T17:40:00.000Z',
          },
        });
      await rig.pump(tester, size: const Size(800, 600));
      await rig.open(tester, 'aaaaaaaa');
      Rect rect(String key) => tester.getRect(find.byKey(ValueKey(key)));
      expect(rect('session-words').height, 0);
      expect(find.byKey(const ValueKey('history-summary-rule')), findsNothing);
      expect(
        tester.getRect(find.byKey(const Key('fake-history-page'))).top,
        rect('history-over').top,
      );
      expect(find.textContaining('Чиню панель'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    // «беседе нужно собственное поле для ввода промпта прям из Беседы»
    // (the owner's task 74, 2026-12-03).
    testWidgets("History's own prompt stands at its foot over the whole "
        "agent, over the terminal's strip", (tester) async {
      final rig = _Rig()
        ..history = true
        ..historyFull = true
        ..historyPrompt = true
        ..session = AgentSession.fromJson(
          agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
        );
      await rig.pump(tester, size: const Size(800, 600));
      await rig.open(tester, 'aaaaaaaa');
      Rect rect(Finder box) => tester.getRect(box);
      final prompt = find.byKey(const Key('fake-history-prompt'));
      final over = find.byKey(const ValueKey('history-over'));
      expect(find.descendant(of: over, matching: prompt), findsOneWidget);
      expect(rect(prompt).bottom, rect(over).bottom);
      expect(
        rect(find.byKey(const Key('fake-history-page'))).bottom,
        rect(prompt).top,
      );
      expect(
        rect(prompt).bottom,
        rect(find.byKey(const ValueKey('bottom-strip-ground'))).top,
      );

      rig.historyFull = false;
      await rig.pump(tester, size: const Size(800, 600));
      expect(prompt, findsNothing, reason: 'over the whole agent alone');
    });

    // «нужна возможность быстрого открытия истории на всю высоту - т.е.
    // закрывая консоль полностью. табы сводки и истории в этом случае
    // не нужны» (the owner, 2026-11-27).
    testWidgets('History over the whole agent hides the console, its '
        'height kept, the plates over its page, no tab of either', (
      tester,
    ) async {
      final rig = _Rig()
        ..history = true
        ..held = _Board('#80 the header')
        ..session = AgentSession.fromJson({
          ...agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
          'summary': {
            'now': 'жду',
            'overall': 'Чиню панель',
            'suggestions': ['дальше'],
            'at': '2026-11-13T06:40:00.000Z',
          },
        });
      await rig.pump(tester, size: const Size(800, 600));
      await rig.open(tester, 'aaaaaaaa');
      final main = find.byKey(const ValueKey('agent-main'));
      final closed = tester.getSize(main).height;

      rig.historyFull = true;
      await rig.pump(tester, size: const Size(800, 600));
      final over = find.byKey(const ValueKey('history-over'));
      final field = find.byKey(const ValueKey('session-words'));
      final page = find.byKey(const Key('fake-history-page'));
      final strip = find.byKey(const ValueKey('bottom-strip-ground'));
      Rect rect(Finder box) => tester.getRect(box);

      expect(find.byKey(const ValueKey('strip-suggestions')), findsNothing);
      // Over the console, which keeps its height under it.
      expect(tester.getSize(main).height, closed);
      expect(rect(over).top, rect(main).top);
      expect(rect(over).bottom, rect(strip).top);
      // The summary at the top, the page under it down to the strip:
      // «перенеси сводку на верх беседы» (the owner, 2026-11-28). It stood
      // at the bottom from 2026-11-27, the page over it cut at its top:
      // «доводи до конца, пусть верхняя строка будет обрезанной».
      expect(find.descendant(of: over, matching: field), findsOneWidget);
      // With no line along its top, the summary right under History's tab:
      // «у Беседы убери верхнюю разделительную линию» (the owner's task 74,
      // 2026-12-04). One stood there from «а раскрытой беседе показывай
      // верхнюю разделительную полосу. сейчас её не видно» (2026-11-28).
      expect(rect(field).top, rect(over).top);
      // The line between them under the summary, not on it, no row of
      // filters between: they hang from it over the page, «и убери
      // освободившуюся строку в шапке Беседы» (the owner's task 225,
      // 2026-12-08). Their row stood there from «вкладки Фильтров перенеси
      // в шапку отдельной строкой» (task 74, 2026-12-04).
      final rule = find.byKey(const ValueKey('history-summary-rule'));
      expect(
        find.byKey(const ValueKey('history-header-filters')),
        findsNothing,
      );
      expect(rect(field).bottom, rect(rule).top);
      expect(rect(rule).bottom, rect(page).top);
      expect(rect(page).bottom, rect(strip).top);
      expect(
        tester
            .widget<ColoredBox>(
              find
                  .descendant(of: over, matching: find.byType(ColoredBox))
                  .first,
            )
            .color,
        _Rig.historyGround,
      );
      expect(tester.takeException(), isNull);
    });

    /// «и убери освободившуюся строку в шапке Беседы» (the owner's task
    /// 225, 2026-12-08): History's filters hang over its page
    /// (`ConversationView.tabs`). In a row of their own in its header from
    /// «вкладки Фильтров перенеси в шапку отдельной строкой» (task 74,
    /// 2026-12-04); on the terminal's strip till then, «фильтры пусть
    /// появляются внизу на линии терминала слева от края» (2026-11-26).
    testWidgets("on History's tab its page comes up to the line under the "
        "plates, nothing on the terminal's strip, and the terminal opened "
        'under it takes from its page', (tester) async {
      final rig = _Rig()
        ..history = true
        ..held = _Board('#80 the header')
        ..historyFull = true
        ..session = AgentSession.fromJson({
          ...agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
          'summary': {
            'now': 'жду',
            'overall': 'Чиню панель',
            'suggestions': ['дальше'],
            'at': '2026-11-13T06:40:00.000Z',
          },
        });
      await rig.pump(tester, size: const Size(800, 600));
      await rig.open(tester, 'aaaaaaaa');

      final page = find.byKey(const Key('fake-history-page'));
      final suggestions = find.byKey(const ValueKey('strip-suggestions'));
      final strip = find.byKey(const ValueKey('bottom-strip-ground'));
      final terminal = find.byKey(const Key('bottom-handle'));
      Rect rect(Finder box) => tester.getRect(box);
      expect(suggestions, findsNothing, reason: 'the page has them');
      final field = find.byKey(const ValueKey('session-words'));
      final rule = find.byKey(const ValueKey('history-summary-rule'));
      expect(
        find.byKey(const ValueKey('history-header-filters')),
        findsNothing,
      );
      expect(rect(rule).top, rect(field).bottom);
      expect(rect(page).top, rect(rule).bottom);
      // The whole width, its filters [DrawerLine.inset] in from its right
      // as the terminal's handle from the strip's, the last filter's edge
      // over the handle's: «перенеси вправо. выровняй по Терминалу» (the
      // owner's task 129, 2026-12-05).
      expect(rect(page).right, rect(strip).right);
      expect(rect(terminal).right, rect(strip).right - DrawerLine.inset);
      // Nothing at the strip's left end now, the handles at its right.
      expect(rect(terminal).left, greaterThan(rect(strip).center.dx));

      // The terminal opened under it takes the page's height.
      final high = rect(page).height;
      rig.conductor.bottomToggle!();
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump();
      }
      final open = rect(find.byKey(const Key('bottom-terminal')));
      expect(open.height, greaterThan(0));
      expect(rect(page).height, moreOrLessEquals(high - open.height));
      expect(rect(page).bottom, rect(strip).top);
      // The open terminal's handle, its close on it, keeps its right edge,
      // and the filters theirs over it.
      expect(rect(terminal).right, rect(strip).right - DrawerLine.inset);
      await rig.conductor
          .existingBottomOf(rig.conductor.shown!)
          ?.release(quitting: true);
    });

    // «хочу, что бы можно было менять размер шапки в Беседе, как сейчас
    // у Терминала. и также с полосой-подсказкой» (the owner's task 629,
    // 2026-12-30).
    group('the line under the plates', () {
      final header = find.byKey(const ValueKey('session-words-scroll'));
      final rule = find.byKey(const ValueKey('history-summary-rule'));
      final grip = find.byKey(const ValueKey('history-header-grip'));
      final page = find.byKey(const Key('fake-history-page'));
      final over = find.byKey(const ValueKey('history-over'));
      final prompt = find.byKey(const Key('fake-history-prompt'));
      final guides = find.byWidgetPredicate(
        (widget) => widget is DrawerGuide && widget.name == 'header',
      );
      const size = Size(800, 600);

      Future<_Rig> rigOf(
        WidgetTester tester,
        _Plates plates, {
        int? lines,
        Size size = size,
      }) async {
        final rig = _Rig()
          ..history = true
          ..historyFull = true
          ..historyPrompt = true
          ..held = plates
          ..headerLines.value = lines
          ..session = AgentSession.fromJson(
            agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
          );
        addTearDown(plates.dispose);
        await rig.pump(tester, size: size);
        await rig.open(tester, 'aaaaaaaa');
        return rig;
      }

      double heightOf(WidgetTester tester) => tester.getSize(header).height;

      // Past the least time between two presses, whose timer else outlives
      // the case.
      Future<TestGesture> press(WidgetTester tester) async {
        final gesture = await tester.startGesture(
          tester.getCenter(rule),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
        return gesture;
      }

      Future<void> drag(WidgetTester tester, double by) async {
        final gesture = await press(tester);
        await gesture.moveBy(Offset(0, by.sign * 10));
        await gesture.moveBy(Offset(0, by - by.sign * 10));
        await tester.pump();
        await gesture.up();
        await tester.pump();
      }

      testWidgets('dragged, it moves at once, and the height is kept in rows '
          'of the console', (tester) async {
        final said = actionsHeard();
        final rig = await rigOf(tester, _Plates(1000));
        final row = consoleCell().height;
        final history = tester.getSize(over).height;
        expect(heightOf(tester), history / 2, reason: 'half, not dragged');

        final gesture = await press(tester);
        await gesture.moveBy(const Offset(0, -10));
        await gesture.moveBy(const Offset(0, -90));
        await tester.pump();
        final up = heightOf(tester);
        expect(up, moreOrLessEquals(history / 2 - 100, epsilon: row / 2));
        expect(rig.headerLines.value, isNull, reason: 'kept once let go');
        await gesture.up();
        await tester.pump();
        expect(heightOf(tester), moreOrLessEquals(up));
        expect(rig.headerLines.value, (up / row).round());

        await drag(tester, 160);
        final down = heightOf(tester);
        expect(down, moreOrLessEquals(up + 160, epsilon: row / 2));
        expect(down, greaterThan(history / 2), reason: 'past the half');
        expect(tester.getRect(page).top, tester.getRect(rule).bottom);

        await actionLog.flush();
        expect(
          [for (final line in said) (line['event'], line['what'], line['by'])],
          [
            ('panel_resize', 'tasks', 'drag'),
            ('panel_resize', 'tasks', 'drag'),
          ],
        );
      });

      testWidgets('it stops at one plate, and over the prompt and some rows '
          'of the page', (tester) async {
        final rig = await rigOf(tester, _Plates(1000));
        final row = consoleCell().height;
        await drag(tester, -2000);
        final least = heightOf(tester);
        expect(least, inInclusiveRange(34, 34 + row));

        await drag(tester, 2000);
        expect(tester.getSize(page).height, inInclusiveRange(5 * row, 6 * row));
        expect(tester.getRect(prompt).height, 30);
        expect(tester.takeException(), isNull);
        expect(rig.headerLines.value, isNotNull);
      });

      testWidgets('a lower window takes from the plates, not from the prompt, '
          'and gives back', (tester) async {
        final rig = await rigOf(tester, _Plates(1000), lines: 25);
        final row = consoleCell().height;
        expect(heightOf(tester), moreOrLessEquals(25 * row));
        await rig.pump(tester, size: const Size(800, 300));
        expect(tester.getRect(prompt).height, 30);
        expect(tester.getRect(prompt).bottom, tester.getRect(over).bottom);
        expect(tester.getSize(page).height, moreOrLessEquals(5 * row));
        // A drag that leaves the line where it is keeps the larger height.
        await drag(tester, 40);
        expect(rig.headerLines.value, 25);
        // Too low for all of it: one plate, and the page gives way.
        await rig.pump(tester, size: const Size(800, 140));
        expect(tester.takeException(), isNull);
        expect(heightOf(tester), moreOrLessEquals(34));
        expect(tester.getRect(prompt).height, 30);
        await rig.pump(tester, size: size);
        expect(heightOf(tester), moreOrLessEquals(25 * row));
      });

      testWidgets('fewer plates than the height kept leave no room under '
          'them, and a drag begins at the line in sight', (tester) async {
        final plates = _Plates(100);
        final rig = await rigOf(tester, plates, lines: 25);
        final row = consoleCell().height;
        expect(heightOf(tester), 100);
        await drag(tester, 60);
        expect(rig.headerLines.value, 25, reason: 'no lower than the last');
        expect(heightOf(tester), 100);

        plates.height = 1000;
        await tester.pump();
        expect(heightOf(tester), moreOrLessEquals(25 * row));
        plates.height = 100;
        await tester.pump();
        await drag(tester, -40);
        expect(heightOf(tester), moreOrLessEquals(60, epsilon: row / 2));
      });

      testWidgets('dragged down with the plates whole, it does not move, and '
          'the height kept stays', (tester) async {
        final plates = _Plates(100);
        final rig = await rigOf(tester, plates, lines: 8);
        final row = consoleCell().height;
        await drag(tester, 76);
        expect(heightOf(tester), 100);
        expect(rig.headerLines.value, 8);
        plates.height = 1000;
        await tester.pump();
        expect(heightOf(tester), moreOrLessEquals(8 * row));

        // Nor is one kept where none was.
        rig.headerLines.value = null;
        plates.height = 100;
        await tester.pump();
        await drag(tester, 300);
        expect(rig.headerLines.value, isNull);
      });

      // A row of a type of 32 points is a plate, of 13 half of one.
      testWidgets('a height kept in a larger type is one plate at least', (
        tester,
      ) async {
        final rig = await rigOf(tester, _Plates(1000), lines: 1);
        rig.headersBeside = [1];
        expect(consoleCell().height, lessThan(34));
        expect(heightOf(tester), 34);
        final gesture = await press(tester);
        await gesture.moveBy(const Offset(0, 10));
        await gesture.moveBy(const Offset(0, 90));
        await tester.pump();
        expect(
          tester.getRect(guides).top - tester.getRect(over).top,
          moreOrLessEquals(34),
        );
        await gesture.up();
        await tester.pump();
      });

      testWidgets('a press does nothing, and two give the plates the height '
          'they need', (tester) async {
        final rig = await rigOf(tester, _Plates(1000), lines: 8);
        final history = tester.getSize(over).height;
        await tester.tap(grip, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 500));
        expect(rig.headerLines.value, 8);

        await tester.tap(grip, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(grip, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 500));
        expect(rig.headerLines.value, isNull);
        expect(heightOf(tester), history / 2);
      });

      testWidgets('while it is dragged, a faint line stands where the owner '
          'left it in each other session', (tester) async {
        final rig = await rigOf(tester, _Plates(1000));
        final row = consoleCell().height;
        rig.headersBeside = [6, 12, 100];
        expect(guides, findsNothing);
        final gesture = await press(tester);
        await gesture.moveBy(const Offset(0, -10));
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump();
        final top = tester.getRect(over).top;
        final tops = [
          for (final each in guides.evaluate())
            tester.getRect(find.byWidget(each.widget)).top - top,
        ]..sort();
        expect(tops, hasLength(3));
        expect(tops[0], moreOrLessEquals(6 * row));
        expect(tops[1], moreOrLessEquals(12 * row));
        // One of a higher window: where the line can stand in this one.
        expect(tops[2], lessThan(tester.getRect(prompt).top - top - 5 * row));
        expect(
          tester.widget<DrawerGuide>(guides.first).colour,
          _Rig.historyRule,
        );
        await gesture.up();
        await tester.pump();
        expect(guides, findsNothing);
      });

      testWidgets('with no plates there is nothing to drag, and a drag they '
          'went under is over', (tester) async {
        final plates = _Plates(1000);
        final rig = await rigOf(tester, plates);
        rig.headersBeside = [6];
        final gesture = await press(tester);
        await gesture.moveBy(const Offset(0, -10));
        await gesture.moveBy(const Offset(0, -60));
        await tester.pump();
        expect(guides, findsOneWidget);
        plates.height = 0;
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(guides, findsNothing);
        expect(grip, findsNothing);
        expect(rule, findsNothing);
        expect(tester.getRect(page).top, tester.getRect(over).top);
        await gesture.up();
        plates.height = 1000;
        await tester.pump();
        expect(guides, findsNothing);
        expect(heightOf(tester), tester.getSize(over).height / 2);
        expect(rig.headerLines.value, isNull);

        // Pressed and not moved yet as they go.
        final still = await press(tester);
        plates.height = 0;
        await tester.pump();
        await still.up();
        expect(tester.takeException(), isNull);
      });

      testWidgets('the plates over it and the page under it keep their '
          'presses', (tester) async {
        final plates = _Plates(1000);
        final rig = await rigOf(tester, plates);
        final line = tester.getRect(rule);
        await tester.tapAt(
          Offset(400, line.top - 6),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(plates.presses, 1);
        expect(
          tester.getRect(grip).bottom,
          line.bottom,
          reason: 'nothing of the page is the line\'s',
        );
        // The trackpad's two fingers scroll the plates there.
        final pad = await tester.startGesture(
          line.center,
          kind: PointerDeviceKind.trackpad,
        );
        await pad.panZoomUpdate(line.center, pan: const Offset(0, -80));
        await tester.pump();
        await pad.panZoomEnd();
        await tester.pump();
        expect(rig.headerLines.value, isNull);
      });

      // «за любую из двух полос» (the owner, 2026-12-30).
      group('and the one under the summary', () {
        final below = find.byKey(const ValueKey('conversation-pins-rule'));
        final belowGrip = find.byKey(const ValueKey('conversation-pins-grip'));
        final pins = find.byKey(const ValueKey('conversation-pins'));
        final grid = find.byType(MdGridView);

        /// Prompts of many answers and of few by turns: at each height of
        /// the page another number of rows is stuck over it.
        final said = [
          for (var i = 0; i < 40; i++) ...[
            ConversationEntry(
              kind: ConversationEntryKind.prompt,
              text: 'промпт $i',
              at: DateTime.utc(2026, 12, 30, 8, i),
            ),
            if (i.isEven)
              ConversationEntry(
                kind: ConversationEntryKind.task,
                text: 'задача $i',
                at: DateTime.utc(2026, 12, 30, 8, i),
              ),
            for (var each = 0; each < i % 3 + 1; each++)
              ConversationEntry(
                kind: ConversationEntryKind.answer,
                text: 'ответ $i $each',
                at: DateTime.utc(2026, 12, 30, 8, i),
              ),
          ],
        ];

        Future<_Rig> talkOf(
          WidgetTester tester,
          _Plates plates, {
          int? lines,
        }) async {
          final rig = await rigOf(tester, plates, lines: lines);
          rig.historyPage = ConversationView(
            session: AgentSession.fromJson({
              ...agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
              'conversation': {'key': 'claude:header', 'length': said.length},
            }),
            read: (_) async => said,
            links: rig.links,
          );
          await rig.pump(tester, size: size);
          for (var i = 0; i < 6; i++) {
            await tester.pump(Duration.zero);
          }
          return rig;
        }

        Future<TestGesture> pressBelow(WidgetTester tester) async {
          final gesture = await tester.startGesture(
            tester.getCenter(below),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump(const Duration(milliseconds: 50));
          return gesture;
        }

        testWidgets('dragged, it goes with the plates\' line, the rows over '
            'it held till it is let go', (tester) async {
          final rig = await talkOf(tester, _Plates(1000), lines: 8);
          final row = consoleCell().height;
          final from = tester.getRect(rule).top;
          final tall = tester.getSize(pins).height;
          final gesture = await pressBelow(tester);
          await gesture.moveBy(const Offset(0, 4));
          final talls = <double>{};
          for (var moved = 4.0; moved < 200; moved += 7) {
            await gesture.moveBy(const Offset(0, 7));
            await tester.pump();
            await tester.pump();
            talls.add(tester.getSize(pins).height);
            expect(
              tester.getRect(below).top - tester.getRect(rule).top,
              moreOrLessEquals(tall, epsilon: 0.01),
              reason: 'as far under the plates as it was',
            );
          }
          expect(talls, {tall});
          final by = tester.getRect(rule).top - from;
          expect(by, moreOrLessEquals(200, epsilon: row));
          await gesture.up();
          for (var i = 0; i < 4; i++) {
            await tester.pump();
          }
          expect(rig.headerLines.value, (heightOf(tester) / row).round());
          expect(tester.getRect(rule).top - from, moreOrLessEquals(by));
          expect(tester.takeException(), isNull);
        });

        for (final finding in [false, true]) {
          testWidgets('brought to a faint line, it gives the plates the height '
              'they have in that session'
              '${finding ? ', the find bar open' : ''}', (tester) async {
            final rig = await talkOf(tester, _Plates(1000), lines: 8);
            if (finding) {
              tester.state<MdGridViewState>(grid).openFind();
              for (var i = 0; i < 4; i++) {
                await tester.pump();
              }
            }
            rig.headersBeside = [14];
            final gesture = await pressBelow(tester);
            await gesture.moveBy(const Offset(0, 10));
            await tester.pump();
            final guide = tester.getRect(guides).top;
            await gesture.moveBy(Offset(0, guide - tester.getRect(below).top));
            await tester.pump();
            await tester.pump();
            expect(tester.getRect(guides).top, moreOrLessEquals(guide));
            expect(
              tester.getRect(below).top,
              moreOrLessEquals(guide, epsilon: 0.01),
            );
            await gesture.up();
            await tester.pump();
            expect(rig.headerLines.value, 14);
          });
        }

        testWidgets('let go, the rows are those of the page under it', (
          tester,
        ) async {
          final rig = await talkOf(tester, _Plates(1000), lines: 8);
          final row = consoleCell().height;
          String rows() => [
            for (final text in tester.widgetList<Text>(
              find.descendant(of: pins, matching: find.byType(Text)),
            ))
              text.data ?? text.textSpan!.toPlainText(),
          ].join('|');
          final before = rows();
          final gesture = await pressBelow(tester);
          await gesture.moveBy(const Offset(0, 10));
          await gesture.moveBy(Offset(0, 9 * row - 10));
          await tester.pump();
          await tester.pump();
          expect(rows(), before);
          await gesture.up();
          for (var i = 0; i < 4; i++) {
            await tester.pump();
          }
          final after = rows();
          expect(after, isNot(before));
          // As a page never dragged has them at that height.
          rig.headerLines.value = 8;
          for (var i = 0; i < 4; i++) {
            await tester.pump();
          }
          expect(rows(), before);
        });

        testWidgets('two presses of it give the plates the height they need, '
            'and one brings no entry', (tester) async {
          final rig = await talkOf(tester, _Plates(1000), lines: 8);
          final at = tester.state<MdGridViewState>(grid).map(const [])!.top;
          await tester.tap(belowGrip, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(seconds: 1));
          expect(tester.state<MdGridViewState>(grid).map(const [])!.top, at);
          expect(rig.headerLines.value, 8);

          await tester.tap(belowGrip, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.tap(belowGrip, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(milliseconds: 500));
          expect(rig.headerLines.value, isNull);
        });

        testWidgets('it ends at the rule, and the row over it is pressed as '
            'before', (tester) async {
          await talkOf(tester, _Plates(1000), lines: 8);
          final line = tester.getRect(below);
          final held = tester.getRect(belowGrip);
          expect(held.bottom, line.bottom);
          expect(held.height, lessThan(consoleCell().height / 2));
          expect(held.width, line.width);
          // A wheel over it scrolls the page.
          final before = tester.state<MdGridViewState>(grid).map(const [])!.top;
          final mouse = TestPointer(1, PointerDeviceKind.mouse)
            ..hover(held.center);
          await tester.sendEventToBinding(mouse.scroll(const Offset(0, -60)));
          await tester.pump();
          expect(
            tester.state<MdGridViewState>(grid).map(const [])!.top,
            lessThan(before),
          );
        });

        testWidgets('with no plates it is not taken hold of, and a drag its '
            'page went under is over', (tester) async {
          final plates = _Plates(1000);
          final rig = await talkOf(tester, plates, lines: 8);
          rig.headersBeside = [6];
          final gesture = await pressBelow(tester);
          await gesture.moveBy(const Offset(0, 10));
          await gesture.moveBy(const Offset(0, 40));
          await tester.pump();
          expect(guides, findsOneWidget);
          final talk = rig.historyPage;
          rig.historyPage = null;
          await rig.pump(tester, size: size);
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(guides, findsNothing);
          expect(rig.headerLines.value, 8);
          await gesture.up();

          rig.historyPage = talk;
          await rig.pump(tester, size: size);
          for (var i = 0; i < 6; i++) {
            await tester.pump(Duration.zero);
          }
          expect(belowGrip, findsOneWidget);
          plates.height = 0;
          await tester.pump();
          await tester.pump();
          expect(below, findsOneWidget);
          expect(belowGrip, findsNothing);
        });

        testWidgets('the plates gone while it is dragged, its rows follow the '
            'page again', (tester) async {
          final plates = _Plates(1000);
          await talkOf(tester, plates, lines: 8);
          final gesture = await pressBelow(tester);
          await gesture.moveBy(const Offset(0, 10));
          await gesture.moveBy(const Offset(0, 40));
          await tester.pump();
          plates.height = 0;
          await tester.pump();
          await tester.pump();
          await gesture.up();
          expect(tester.takeException(), isNull);
          tester.state<MdGridViewState>(grid).scrollTo(0);
          for (var i = 0; i < 4; i++) {
            await tester.pump(Duration.zero);
          }
          expect(pins, findsNothing, reason: 'none at its start');
        });
      });
    });

    testWidgets('a session that says nothing has no field', (tester) async {
      final rig = _Rig()
        ..session = AgentSession.fromJson(
          agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
        );
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      expect(find.byKey(const ValueKey('session-words')), findsNothing);
      // Its name is the window bar's to say, not the console's.
      expect(find.byKey(const ValueKey('session-status')), findsNothing);
      expect(tester.getBottomLeft(_strip).dy, 600);
    }, variant: _macOS);

    /// The terminal is the centre's last, under the strip, and takes its
    /// share of what it leaves: «может, его стоит всё таки в самый низ?»
    /// (the owner, 2026-11-09).
    testWidgets('an open terminal stands under the strip', (tester) async {
      final rig = _Rig()
        ..session = AgentSession.fromJson(
          agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
        );
      rig.bottoms.remember('aaaaaaaa', open: false, share: 0.5);
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await tester.tap(_strip);
      await frames(tester);

      expect(
        tester.getTopLeft(_bottomView).dy,
        tester.getBottomLeft(_strip).dy,
      );
      expect(tester.getBottomLeft(_bottomView).dy, 600);
      expect(tester.getSize(_bottomView).height, _wholeRowsOf(below / 2));
      await quit(rig);
    }, variant: _macOS);

    /// «добавь пункты как рекомендуешь» (the owner, 2026-11-13): the
    /// terminal's handle's menu opens and closes it with ⌘J's word, shows
    /// its folder, and starts a new shell for the live one.
    testWidgets("the terminal's handle's menu opens it, shows its folder and "
        'restarts its shell', (tester) async {
      final rig = _Rig()
        ..drawerMenus = true
        ..world.leavesOnSignal = {ConsoleSignal.hangUp}
        ..world.folders['aaaaaaaa'] = '/Users/owner/work/panel'
        ..session = AgentSession.fromJson(
          agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
        );
      rig.bottoms.remember('aaaaaaaa', open: false, share: 0.5);
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      Future<void> menu() async {
        await tester.tap(_handle, buttons: kSecondaryMouseButton);
        await frames(tester);
      }

      final restart = find.byKey(const Key('terminal-menu-restart'));
      await menu();
      expect(find.text('Open the terminal'), findsOneWidget);
      expect(
        tester.widget<MenuItemButton>(restart).onPressed,
        isNull,
        reason: 'no shell to restart',
      );
      expect(shells(rig), isEmpty, reason: 'the menu opened nothing');
      await tester.tap(find.text('Open the terminal'));
      await frames(tester);
      expect(_bottomView, findsOneWidget);
      expect(shells(rig), hasLength(1));

      await menu();
      expect(find.text('Close the terminal'), findsOneWidget);
      await tester.tap(find.byKey(const Key('terminal-menu-reveal')));
      await frames(tester);
      expect(rig.opener.opened, [Uri.directory('/Users/owner/work/panel')]);

      await menu();
      await tester.tap(restart);
      await frames(tester);
      expect(shells(rig).first.signals, [ConsoleSignal.hangUp]);
      expect(shells(rig), hasLength(2), reason: 'a new shell');
      expect(_bottomView, findsOneWidget, reason: 'still open');
      await quit(rig);
    }, variant: _macOS);

    /// «при первой попытке терминал из меню не открывается. но если нажать
    /// как раньше, то открывается» (the owner, 2026-11-13). Two fingers on
    /// the trackpad touch it before they press: macOS tells Flutter of a
    /// scroll that may begin, a pan of the trackpad, ahead of the right
    /// button. The strip took the pan for a drag and kept its height at
    /// nought, and the terminal opened from the menu stood unseen.
    testWidgets('two fingers on the trackpad open the menu, and the terminal '
        'it opens is seen', (tester) async {
      final rig = _Rig()
        ..drawerMenus = true
        ..session = AgentSession.fromJson(
          agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
        );
      rig.bottoms.remember('aaaaaaaa', open: false, share: 0.5);
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final at = tester.getCenter(_handle);
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(at);
      await tester.pump();
      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      await mouse.up();
      await pad.panZoomEnd();
      await frames(tester);
      expect(_bottomView, findsNothing, reason: 'the menu alone');

      await tester.tap(find.text('Open the terminal'));
      await frames(tester);
      expect(rig.bottoms.of('aaaaaaaa').open, isTrue);
      expect(_bottomView, findsOneWidget, reason: 'open and seen');
      expect(shells(rig), hasLength(1));
      await quit(rig);
    }, variant: _macOS);

    /// «нижний терминал: а если он уже открыт в другой папке? можем мы
    /// сделать предупреждение, что работая папка сменилась?» (the owner,
    /// 2026-11-13): a line over the shell, «Go there» and ×.
    testWidgets('a session gone into a worktree says so over a shell left in '
        'the checkout', (tester) async {
      final room = Directory.systemTemp.createTempSync('saqlume-other-copy');
      addTearDown(() => room.deleteSync(recursive: true));
      final repo = '${room.path}/hisbible';
      final worktree = '$repo/.claude/worktrees/stage4-2';
      Directory('$repo/.git/worktrees/stage4-2').createSync(recursive: true);
      Directory(worktree).createSync(recursive: true);
      File('$worktree/.git')
          .writeAsStringSync('gitdir: $repo/.git/worktrees/stage4-2\n');
      final rig = _Rig()
        ..world.folders['aaaaaaaa'] = repo
        ..world.folders['bbbbbbbb'] = worktree
        ..session = AgentSession.fromJson(
          agentSessionJson(name: 'panel', jobId: 'aaaaaaaa'),
        );
      rig.bottoms.remember('aaaaaaaa', open: false, share: 0.5);
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final console = rig.conductor.shown!;
      await tester.tap(_strip);
      await frames(tester);
      final line = find.byKey(const Key('other-copy'));
      expect(line, findsNothing, reason: 'both in the checkout');

      // What the session's folder becomes when it goes into the worktree.
      console.follow('bbbbbbbb');
      await frames(tester);
      expect(line, findsOneWidget);
      expect(
        find.text(
          'The session works in worktree stage4-2, the terminal in the main '
          'checkout hisbible',
        ),
        findsOneWidget,
      );
      expect(tester.getTopLeft(_bottomView).dy, tester.getBottomLeft(line).dy);
      expect(tester.getBottomLeft(_bottomView).dy, 600);

      final shell = rig.conductor.bottomOf(console);
      final pty = rig.world.ptys.last;
      pty.say(_prompt);
      await frames(tester);
      await tester.tap(find.byKey(const Key('other-copy-go')));
      await frames(tester);
      expect(pty.written.last, "\x05\x15cd '$worktree'\r");
      expect(shell.state, isA<BottomLive>());

      await tester.tap(find.byKey(const Key('other-copy-hide')));
      await frames(tester);
      expect(line, findsNothing, reason: 'hidden');
      expect(
        tester.getTopLeft(_bottomView).dy,
        tester.getBottomLeft(_strip).dy,
      );

      console.follow('aaaaaaaa');
      await frames(tester);
      console.follow('bbbbbbbb');
      await frames(tester);
      expect(line, findsNothing, reason: 'the same two copies stay hidden');
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a console with no row has no field', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      expect(find.byKey(const ValueKey('session-words')), findsNothing);
      expect(tester.getBottomLeft(_strip).dy, 600);
    }, variant: _macOS);

    // «кнопка сворачивания пусть станет кнопкой закрытия - самай правой
    // кнопкой. добавь её терминалу тоже. в свернутом виде её не показывай»
    // (the owner, 2026-11-28).
    testWidgets('open, the terminal has a close at its handle\'s right end, '
        'closed none', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final close = find.byKey(const Key('bottom-button-close'));
      expect(close, findsNothing);

      rig.conductor.bottomToggle!();
      await frames(tester);
      expect(tester.getSize(_bottomView).height, greaterThan(0));
      expect(close, findsOneWidget);
      final handle = tester.getRect(_handle);
      expect(handle.right - tester.getRect(close).right, lessThanOrEqualTo(2));
      expect(
        tester
            .widget<Icon>(find.byKey(const Key('bottom-button-close-sign')))
            .icon,
        Icons.close,
      );
      expect(find.byTooltip('Close the terminal (⌘J)'), findsOneWidget);

      await tester.tap(close);
      await frames(tester);
      expect(close, findsNothing);
      expect(
        _bottomView.evaluate().isEmpty ||
            tester.getSize(_bottomView).height == 0,
        isTrue,
        reason: 'closed',
      );
      await quit(rig);
    }, variant: _macOS);

    testWidgets('the strip is taken as a thin divider, the line and its '
        'handle as one', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      // The line under the resizing arrows, the handle under the pointing
      // hand, since it only presses: «перетаскивать за ручку Беседы
      // и Терминала не надо. пусть работают только как кнопка.
      // соответственно, указатель становится пальцем» (the owner,
      // 2026-11-28).
      MouseCursor cursorOf(String key) =>
          tester.widget<MouseRegion>(find.byKey(Key(key))).cursor;
      expect(cursorOf('bottom-line'), SystemMouseCursors.resizeUpDown);
      expect(cursorOf('bottom-handle'), SystemMouseCursors.click);
      Color handle() =>
          (tester
                      .widget<Container>(
                        find
                            .descendant(
                              of: _handle,
                              matching: find.byType(Container),
                            )
                            .first,
                      )
                      .decoration!
                  as BoxDecoration)
              .color!;
      final resting = handle();

      final drag = await tester.startGesture(
        tester.getCenter(_strip),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await drag.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(handle(), isNot(resting), reason: 'held, it brightens');

      await drag.up();
      await drag.moveTo(const Offset(400, 100));
      await frames(tester);
      expect(handle(), resting);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a press on the closed strip opens it at the remembered '
        'share', (tester) async {
      final rig = _Rig();
      rig.bottoms.remember('aaaaaaaa', open: false, share: 0.5);
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final edge = find.byKey(const Key('bottom-edge'));
      expect(edge, findsNothing);

      await tester.tap(_strip);
      await frames(tester);
      // A second line along its far edge: «после раскрытии пусть будет
      // вторая линия, ограничивающая с обратной стороны» (the owner,
      // 2026-11-12).
      expect(tester.getRect(edge).bottom, tester.getRect(_bottomView).bottom);
      expect(tester.getSize(edge).height, DrawerLine.thickness);

      expect(shells(rig), hasLength(1));
      expect(
        rig.conductor.bottomOf(rig.conductor.shown!).state,
        isA<BottomLive>(),
      );
      expect(tester.getSize(_bottomView).height, _wholeRowsOf(below / 2));
      expect(bottomFocused(tester), isTrue);
      expect(rig.bottoms.of('aaaaaaaa').open, isTrue);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a shell with nothing of its own under a project with a book '
        'starts under the hint', (tester) async {
      final rig = _Rig()..world.folders['aaaaaaaa'] = _panelFolder;
      HistoryBook(root: rig.world.shellRoot).record(_panelFolder, 'git status');
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final console = rig.conductor.shown!;

      await tester.tap(_strip);
      await frames(tester);

      // Wider than the test's terminal: it wraps rather than being cut.
      final screen = rig.conductor.bottomOf(console).terminal.buffer;
      expect(
        screen.getText().trim(),
        "This session's history is empty · ⌘↑ for the project's history · "
        '⌥⌘R for Finder',
      );
      await quit(rig);
    }, variant: _macOS);

    testWidgets('on Linux the hint names Linux\'s keys and the file '
        'manager (task 111)', (tester) async {
      final rig = _Rig()..world.folders['aaaaaaaa'] = _panelFolder;
      HistoryBook(root: rig.world.shellRoot).record(_panelFolder, 'git status');
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final console = rig.conductor.shown!;

      await tester.tap(_strip);
      await frames(tester);

      final screen = rig.conductor.bottomOf(console).terminal.buffer;
      expect(
        screen.getText().trim(),
        "This session's history is empty · Ctrl+Shift+↑ for the project's "
        'history · Ctrl+Alt+Shift+R for the file manager',
      );
      await quit(rig);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a shell with a history of its own starts under the hint '
        'naming both', (tester) async {
      final rig = _Rig()..world.folders['aaaaaaaa'] = _panelFolder;
      HistoryBook(root: rig.world.shellRoot).record(_panelFolder, 'git status');
      File('${rig.world.shellRoot}/jobs/aaaaaaaa/.zsh_history')
        ..createSync(recursive: true)
        ..writeAsStringSync(': 1760000000:0;git status\n');
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final console = rig.conductor.shown!;

      await tester.tap(_strip);
      await frames(tester);

      final screen = rig.conductor.bottomOf(console).terminal.buffer;
      expect(
        screen.getText().trim(),
        "↑ for the session's history · ⌘↑ for the project's history · "
        '⌥⌘R for Finder',
      );
      await quit(rig);
    }, variant: _macOS);

    /// The owner's word of 2026-10-28: «я хочу после рестарта видеть то,
    /// что было в консоли».
    testWidgets('opened after a restart, it shows the screen its job kept '
        'under a line saying when', (tester) async {
      final rig = _Rig();
      File('${rig.world.shellRoot}/jobs/aaaaaaaa/screen.ans')
        ..createSync(recursive: true)
        ..writeAsStringSync('% make\r\nbuilt\r\n');
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final console = rig.conductor.shown!;

      await tester.tap(_strip);
      await frames(tester);

      final screen = rig.conductor.bottomOf(console).terminal.buffer;
      final lines = [
        for (var y = 0; y < 3; y++) screen.lines[y].getText().trimRight(),
      ];
      expect(lines.take(2), ['% make', 'built']);
      expect(lines[2], startsWith('── kept from the last run, '));
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a press on the open strip closes it', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await tester.tap(_strip);
      await frames(tester);
      expect(bottomFocused(tester), isTrue);

      await tester.tap(_strip);
      await frames(tester);

      expect(_bottomView, findsNothing);
      expect(rig.bottoms.of('aaaaaaaa').open, isFalse);
      expect(focused(), isNotNull, reason: 'the console has the keys back');
      await quit(rig);
    }, variant: _macOS);

    // «если я веду границу и отпускаю в том же месте, где она была, то
    // это работает как кнопка» (the owner, 2026-12-02).
    testWidgets('the strip dragged away and back where it was is no press', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await tester.tap(_strip);
      await frames(tester);
      final share = rig.bottoms.of('aaaaaaaa').share;
      final high = tester.getSize(_bottomView).height;

      final mouse = await tester.startGesture(
        tester.getCenter(_strip),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, -60));
      await tester.pump();
      await mouse.moveBy(const Offset(0, 60));
      await tester.pump();
      await mouse.up();
      await frames(tester);

      expect(rig.bottoms.of('aaaaaaaa').open, isTrue);
      expect(rig.bottoms.of('aaaaaaaa').share, share);
      expect(tester.getSize(_bottomView).height, high);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('the closed strip dragged up opens where it is let go', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      await tester.drag(
        _strip,
        const Offset(0, -200),
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester);

      expect(rig.bottoms.of('aaaaaaaa').open, isTrue);
      expect(rig.bottoms.of('aaaaaaaa').share, closeTo(200 / below, 0.01));
      expect(tester.getSize(_bottomView).height, _wholeRowsOf(200));
      expect(shells(rig), hasLength(1));
      expect(bottomFocused(tester), isTrue);
      await quit(rig);
    }, variant: _macOS);

    // «терминал тоже переведи на строки» (the owner, 2026-12-02).
    testWidgets('a dragged terminal keeps its rows, the window\'s height '
        'whatever', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      await tester.drag(
        _strip,
        const Offset(0, -200),
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester);
      final row = consoleCell().height;
      final lines = rig.bottoms.of('aaaaaaaa').lines!;
      final high = tester.getSize(_bottomView).height;
      expect(lines * row, closeTo(high, 0.02));

      await rig.pump(tester, size: const Size(800, 450));
      await frames(tester);
      expect(tester.getSize(_bottomView).height, closeTo(high, 0.02));
      await quit(rig);
    }, variant: _macOS);

    testWidgets('the open strip dragged below three rows closes and keeps '
        'its share', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await tester.tap(_strip);
      await frames(tester);
      final rows = consoleCell().height;

      await tester.drag(
        _strip,
        Offset(0, below / 3 - 2 * rows),
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester);

      expect(_bottomView, findsNothing);
      expect(rig.bottoms.of('aaaaaaaa').open, isFalse);
      expect(rig.bottoms.of('aaaaaaaa').share, closeTo(1 / 3, 0.001));
      await quit(rig);
    }, variant: _macOS);

    testWidgets('the closed strip dragged up less than three rows stays '
        'closed', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      await tester.drag(
        _strip,
        Offset(0, -2 * consoleCell().height),
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester);

      expect(_bottomView, findsNothing);
      expect(rig.bottoms.of('aaaaaaaa').open, isFalse);
      expect(rig.bottoms.of('aaaaaaaa').share, closeTo(1 / 3, 0.001));
    }, variant: _macOS);

    testWidgets('a two-point drag is a press', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      await tester.drag(
        _strip,
        const Offset(0, -2),
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester);

      expect(rig.bottoms.of('aaaaaaaa').open, isTrue);
      expect(tester.getSize(_bottomView).height, _wholeRowsOf(below / 3));
      await quit(rig);
    }, variant: _macOS);

    // «при изменении размера Беседы и Терминала, показывать полупрозрачные
    // линии, где в других сессиях стоит граница Беседы или Терминала» (the
    // owner's task 40, 2026-11-30).
    testWidgets('while the strip is dragged, a faint line stands where each '
        'other session\'s terminal stands or opens', (tester) async {
      final guides = find.byWidgetPredicate(
        (widget) => widget is DrawerGuide && widget.name == 'bottom',
      );
      // Its own among them, as the centre gives them: no line of its own.
      final rig = _Rig()..beside = ['bbbbbbbb', 'cccccccc', 'aaaaaaaa'];
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'bbbbbbbb');
      await rig.open(tester, 'cccccccc');
      await rig.open(tester, 'aaaaaaaa');
      rig.bottoms
        ..remember('bbbbbbbb', open: true, share: 0.5)
        // Closed: where it opens, «показывай линии и у закрытых: где они
        // откроются» (the owner, 2026-12-02).
        ..remember('cccccccc', share: 0.6)
        // Not among the sessions the centre gives.
        ..remember('dddddddd', open: true, share: 0.7);
      await frames(tester);
      expect(guides, findsNothing, reason: 'none before the drag');

      final gesture = await tester.startGesture(
        tester.getCenter(_strip),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, -20));
      await gesture.moveBy(const Offset(0, -0.5 * below + 20));
      await tester.pump();

      expect(guides, findsNWidgets(2));
      final rects = [
        for (final each in guides.evaluate())
          tester.getRect(find.byWidget(each.widget)),
      ]..sort((a, b) => b.top.compareTo(a.top));
      // The strip dragged to the first's share stands on it, the closed
      // one's over it.
      expect(
        rects.first,
        tester.getRect(find.byKey(const Key('bottom-stroke'))),
      );
      expect(rects.last.top, lessThan(rects.first.top));
      expect(
        tester.widget<DrawerGuide>(guides.first).colour,
        tester.widget<ColoredBox>(find.byKey(const Key('bottom-stroke'))).color,
      );

      await gesture.up();
      await frames(tester);
      expect(guides, findsNothing, reason: 'none once let go');
      await quit(rig);
    }, variant: _macOS);

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('the terminal is darker than the console (${mode.name})', (
        tester,
      ) async {
        final rig = _Rig();
        await rig.pump(tester, size: centre, mode: mode);
        await rig.open(tester, 'aaaaaaaa');
        await tester.tap(_strip);
        await frames(tester);
        final brightness = mode == ThemeMode.dark
            ? Brightness.dark
            : Brightness.light;

        expect(
          tester.widget<TerminalView>(_bottomView).theme,
          same(bottomTheme(brightness)),
        );
        expect(
          bottomTheme(brightness).background.computeLuminance(),
          lessThan(consoleTheme(brightness).background.computeLuminance()),
        );
        await quit(rig);
      }, variant: _macOS);
    }

    testWidgets("Control-backquote is the console program's", (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');

      await controlBackquote(tester);

      expect(_bottomView, findsNothing);
      expect(rig.bottoms.of('aaaaaaaa').open, isFalse);
      await quit(rig);
    }, variant: _macOS);

    testWidgets("the menu's toggle reaches the shown console", (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      expect(rig.conductor.bottomToggle, isNotNull);

      await menuToggle(rig, tester);
      expect(_bottomView, findsOneWidget);
      expect(bottomFocused(tester), isTrue);

      await menuToggle(rig, tester);
      expect(_bottomView, findsNothing);
      expect(rig.bottoms.of('aaaaaaaa').open, isFalse);
      expect(focused(), isNotNull, reason: 'the console has the keys back');

      await menuToggle(rig, tester);
      expect(_bottomView, findsOneWidget);
      expect(bottomFocused(tester), isTrue);
      expect(shells(rig), hasLength(1), reason: 'the same shell');
      await quit(rig);
    }, variant: _macOS);

    testWidgets("the menu's toggle from the console focuses an open shell", (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);
      final console = tester.widget<TerminalView>(
        find.byWidgetPredicate(
          (widget) =>
              widget is TerminalView &&
              widget.key != const Key('bottom-terminal'),
        ),
      );
      console.focusNode?.requestFocus();
      await tester.tap(find.byWidget(console), kind: PointerDeviceKind.mouse);
      await frames(tester);
      expect(bottomFocused(tester), isFalse);

      await menuToggle(rig, tester);

      expect(_bottomView, findsOneWidget);
      expect(bottomFocused(tester), isTrue);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a hidden shell lives on', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);
      final shell = shells(rig).single;

      await menuToggle(rig, tester);
      await tester.pump(const Duration(seconds: 5));

      expect(shell.signals, isEmpty);
      expect(shell.hasExited, isFalse);
      expect(
        rig.conductor.bottomOf(rig.conductor.shown!).state,
        isA<BottomLive>(),
      );
      await quit(rig);
    }, variant: _macOS);

    testWidgets('the divider is dragged and the share remembered', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);

      await tester.drag(
        _strip,
        const Offset(0, 100),
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester);

      final share = rig.bottoms.of('aaaaaaaa').share;
      expect(share, lessThan(1 / 3));
      expect(tester.getSize(_bottomView).height, _wholeRowsOf(share * below));

      await tester.drag(
        _strip,
        const Offset(0, -300),
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester);
      expect(rig.bottoms.of('aaaaaaaa').share, greaterThan(1 / 3));
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a console shown again opens its bottom terminal as '
        'remembered', (tester) async {
      final rig = _Rig();
      rig.bottoms.remember('aaaaaaaa', open: true, share: 0.5);
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await frames(tester);

      expect(shells(rig), hasLength(1));
      expect(tester.getSize(_bottomView).height, _wholeRowsOf(below / 2));
      expect(focused(), isNotNull);
      expect(bottomFocused(tester), isFalse, reason: 'the console has them');
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a terminal remembered open waits for its folder', (
      tester,
    ) async {
      final folder = Completer<void>();
      final rig = _Rig()
        ..world.folders['aaaaaaaa'] = '/Users/owner/work/panel'
        ..world.folderGate = folder.future;
      rig.bottoms.remember('aaaaaaaa', open: true);
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await frames(tester);
      expect(shells(rig), isEmpty, reason: 'the folder is not known yet');

      folder.complete();
      await frames(tester);

      expect(
        shells(rig).single.spawn!.environment['ZDOTDIR'],
        '${rig.world.shellRoot}/shells/${shellFolderKey('/Users/owner/work/panel')}',
      );
      await quit(rig);
    }, variant: _macOS);

    testWidgets('the shell leaving closes the area', (tester) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);

      shells(rig).single.leave();
      await frames(tester);

      expect(_bottomView, findsNothing);
      expect(rig.bottoms.of('aaaaaaaa').open, isFalse);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a shell that did not start shows why and tries again', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      rig.world.spawnThrows = true;

      await tester.tap(_strip);
      await frames(tester);

      expect(find.text('The shell /bin/zsh did not start'), findsOneWidget);
      rig.world.spawnThrows = false;
      await tester.tap(find.byKey(const Key('bottom-again')));
      await frames(tester);

      expect(_bottomView, findsOneWidget);
      expect(shells(rig), hasLength(1));
      await quit(rig);
    }, variant: _macOS);

    testWidgets('⌘J hides a shell that did not start, and tries it again', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      rig.world.spawnThrows = true;
      await menuToggle(rig, tester);
      expect(find.text('The shell /bin/zsh did not start'), findsOneWidget);

      await menuToggle(rig, tester);
      expect(find.text('The shell /bin/zsh did not start'), findsNothing);
      expect(rig.bottoms.of('aaaaaaaa').open, isFalse);

      rig.world.spawnThrows = false;
      await menuToggle(rig, tester);
      expect(_bottomView, findsOneWidget);
      expect(shells(rig), hasLength(1));
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a command-click in the shell opens a path from its folder', (
      tester,
    ) async {
      final rig = _Rig()..world.folders['aaaaaaaa'] = '/Users/owner/work/panel';
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);
      shells(rig).single.say('docs/handoff.md\r\n');
      await tester.pump();

      // Under the hint, which names ⌥⌘R even where there is no book.
      final size = consoleCell();
      await rig.click(
        tester,
        tester.getTopLeft(_bottomView) +
            Offset(2.5 * size.width, 1.5 * size.height),
        command: true,
      );

      expect(rig.opener.opened, [
        Uri.file('/Users/owner/work/panel/docs/handoff.md'),
      ]);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a right press in the shell on a path opens its menu', (
      tester,
    ) async {
      final rig = _Rig()..world.folders['aaaaaaaa'] = '/Users/owner/work/panel';
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);
      shells(rig).single.say('docs/handoff.md\r\n');
      await tester.pump();

      final size = consoleCell();
      await tester.tapAt(
        tester.getTopLeft(_bottomView) +
            Offset(2.5 * size.width, 1.5 * size.height),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show in Finder'));
      await tester.pumpAndSettle();

      expect(rig.opener.selected, ['/Users/owner/work/panel/docs/handoff.md']);
      expect(rig.opener.opened, isEmpty);
      await quit(rig);
    }, variant: _macOS);

    /// The job's folder, and three commands in its project's book, the
    /// oldest first.
    _Rig withHistory() {
      final rig = _Rig()..world.folders['aaaaaaaa'] = _panelFolder;
      final book = HistoryBook(root: rig.world.shellRoot);
      for (final command in ['git status', 'flutter test', 'git log']) {
        book.record(_panelFolder, command);
      }
      return rig;
    }

    /// The terminal open, its shell at the prompt with [typed] typed.
    Future<FakeConsolePty> atThePrompt(
      _Rig rig,
      WidgetTester tester, {
      String typed = '',
    }) async {
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);
      final shell = shells(rig).single;
      shell.say('$_prompt$typed');
      await frames(tester);
      return shell;
    }

    /// Command with ↑.
    Future<void> commandUp(WidgetTester tester) async {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp, platform: 'macos');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await frames(tester);
    }

    /// Control with R's key.
    Future<void> controlR(WidgetTester tester) async {
      await tester.sendKeyDownEvent(_control, platform: 'macos');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR, platform: 'macos');
      await tester.sendKeyUpEvent(_control, platform: 'macos');
      await frames(tester);
    }

    HistoryListState list(WidgetTester tester) =>
        tester.state(find.byType(HistoryList));

    Finder row(String command) => find.byKey(ValueKey('history:$command'));

    /// A shell busy with vim, as the host says at its next poll.
    Future<void> busy(
      _Rig rig,
      WidgetTester tester,
      FakeConsolePty shell,
    ) async {
      rig.world.children[shell.pid] = ['vim'];
      await tester.pump(const Duration(seconds: 2));
      await frames(tester);
    }

    testWidgets('Command-Up at the prompt opens the list with the input as '
        'its filter', (tester) async {
      final rig = withHistory();
      final shell = await atThePrompt(rig, tester, typed: 'git');
      shell.written.clear();

      await commandUp(tester);

      expect(find.byType(HistoryList), findsOneWidget);
      expect(find.byKey(const Key('history-field')), findsNothing);
      expect(row('git log'), findsOneWidget);
      expect(row('git status'), findsOneWidget);
      expect(row('flutter test'), findsNothing);
      expect(list(tester).selected, 'git log');
      expect(shell.written, isEmpty);
      expect(bottomFocused(tester), isTrue, reason: 'the keys stay the shell');
      await quit(rig);
    }, variant: _macOS);

    testWidgets('typing goes to the shell and narrows the list', (
      tester,
    ) async {
      final rig = withHistory();
      final shell = await atThePrompt(rig, tester);
      await commandUp(tester);
      expect(row('flutter test'), findsOneWidget);
      shell.written.clear();

      await tester.sendKeyEvent(
        LogicalKeyboardKey.keyL,
        platform: 'macos',
        character: 'l',
      );
      // xterm2 5.5.0 leaves the letter to the input method, which commits it.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'l',
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
      await tester.pump();
      expect(shell.written.join(), 'l', reason: 'the letter is the shell’s');

      shell.say('git l');
      await frames(tester);

      expect(row('git log'), findsOneWidget);
      expect(row('git status'), findsNothing);
      expect(row('flutter test'), findsNothing);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('Return replaces the input and runs nothing', (tester) async {
      final rig = withHistory();
      final shell = await atThePrompt(rig, tester, typed: 'git');
      await commandUp(tester);
      shell.written.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
      await frames(tester);

      expect(shell.written, ['\x05\x15git log']);
      expect(find.byType(HistoryList), findsNothing);
      expect(bottomFocused(tester), isTrue);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('Escape leaves the input as it was', (tester) async {
      final rig = withHistory();
      final shell = await atThePrompt(rig, tester, typed: 'git');
      await commandUp(tester);
      shell.written.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape, platform: 'macos');
      await frames(tester);

      expect(shell.written, isEmpty);
      expect(find.byType(HistoryList), findsNothing);
      expect(bottomFocused(tester), isTrue);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('Command-Up while a command runs opens nothing and sends '
        'nothing', (tester) async {
      final rig = withHistory();
      final shell = await atThePrompt(rig, tester);
      await busy(rig, tester, shell);
      shell.written.clear();

      await commandUp(tester);

      expect(find.byType(HistoryList), findsNothing);
      expect(shell.written, isEmpty);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('Command-Up again is ↑ in the list: the way it points', (
      tester,
    ) async {
      final rig = withHistory();
      final shell = await atThePrompt(rig, tester);
      await commandUp(tester);
      expect(list(tester).selected, 'git log');
      expect(list(tester).widget.upward, isTrue, reason: 'it grew up');
      shell.written.clear();

      await commandUp(tester);
      expect(list(tester).selected, 'flutter test', reason: 'up is older');
      await tester.sendKeyEvent(
        LogicalKeyboardKey.arrowDown,
        platform: 'macos',
      );
      await frames(tester);
      expect(list(tester).selected, 'git log', reason: 'down, fresher');

      expect(shell.written, isEmpty);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('Control-R at the prompt is the shell’s own search', (
      tester,
    ) async {
      final rig = withHistory();
      final shell = await atThePrompt(rig, tester);
      shell.written.clear();

      await controlR(tester);

      expect(find.byType(HistoryList), findsNothing);
      expect(shell.written.join(), '\x12');
      await quit(rig);
    }, variant: _macOS);

    testWidgets('Command-Up in another shell opens nothing, even at a marked '
        'prompt', (tester) async {
      final rig = _Rig(FakeConsoleWorld()..shell = '/bin/nu');
      rig.world.folders['aaaaaaaa'] = _panelFolder;
      HistoryBook(root: rig.world.shellRoot).record(_panelFolder, 'ls');
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);
      final shell = rig.world.ptys.singleWhere(
        (pty) => pty.spawn?.executable == '/bin/nu',
      );
      shell.say(_prompt);
      await frames(tester);
      shell.written.clear();

      await commandUp(tester);

      expect(find.byType(HistoryList), findsNothing);
      expect(shell.written, isEmpty);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('fish is asked for its line while the list follows it', (
      tester,
    ) async {
      const fish = '/opt/homebrew/bin/fish';
      final rig = _Rig(FakeConsoleWorld()..shell = fish);
      rig.world.folders['aaaaaaaa'] = _panelFolder;
      HistoryBook(root: rig.world.shellRoot)
        ..record(_panelFolder, 'git status')
        ..record(_panelFolder, 'git log');
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      await menuToggle(rig, tester);
      final shell = rig.world.ptys.singleWhere(
        (pty) => pty.spawn?.executable == fish,
      );
      // fish's suggestion after «git»: the screen says «git log».
      shell.say('${_prompt}git\x1b[90m log\x1b[0m\x1b[4D');
      await frames(tester);
      shell.written.clear();

      await commandUp(tester);
      expect(shell.written.join(), askLineKey);
      final token = shell.spawn!.environment['SAQLUME_TOKEN'];
      shell.say('\x1b]$inputOsc;$token;git\x07');
      await frames(tester);
      expect(row('git status'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape, platform: 'macos');
      await frames(tester);
      shell.written.clear();
      await tester.sendKeyEvent(
        LogicalKeyboardKey.keyL,
        platform: 'macos',
        character: 'l',
      );
      // xterm2 5.5.0 leaves the letter to the input method, which commits it.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'l',
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
      await tester.pump();
      expect(shell.written.join(), 'l', reason: 'closed, it follows nothing');
      await quit(rig);
    }, variant: _macOS);

    testWidgets('another console shown, the list’s shell is asked no more', (
      tester,
    ) async {
      const fish = '/opt/homebrew/bin/fish';
      final rig = _Rig(FakeConsoleWorld()..shell = fish);
      rig.world.folders['aaaaaaaa'] = _panelFolder;
      HistoryBook(root: rig.world.shellRoot).record(_panelFolder, 'ls');
      await rig.pump(tester, size: centre);
      await rig.open(tester, 'aaaaaaaa');
      final first = rig.conductor.shown!;
      await menuToggle(rig, tester);
      final shell = rig.world.ptys.singleWhere(
        (pty) => pty.spawn?.executable == fish,
      );
      shell.say(_prompt);
      await frames(tester);
      await commandUp(tester);
      expect(find.byType(HistoryList), findsOneWidget);

      await rig.open(tester, 'bbbbbbbb');
      shell.written.clear();
      final bottom = rig.conductor.bottomOf(first)..terminal.textInput('l');

      expect(shell.written.join(), 'l');
      await bottom.release(quitting: true);
    }, variant: _macOS);

    testWidgets('hiding the terminal closes the list', (tester) async {
      final rig = withHistory();
      await atThePrompt(rig, tester);
      await commandUp(tester);
      expect(find.byType(HistoryList), findsOneWidget);

      await menuToggle(rig, tester);

      expect(rig.bottoms.of('aaaaaaaa').open, isFalse);
      expect(find.byType(HistoryList), findsNothing);
      expect(find.byKey(const Key('history-outside')), findsNothing);
      await quit(rig);
    }, variant: _macOS);

    testWidgets('the list fits its text, off the terminal\'s edges', (
      tester,
    ) async {
      final rig = withHistory();
      await atThePrompt(rig, tester);
      await commandUp(tester);

      final list = tester.getRect(find.byType(HistoryList));
      final view = tester.getRect(find.byType(ConsoleView));
      expect(list.left - view.left, 8);
      expect(
        list.right,
        lessThan(view.right - 8),
        reason: 'a few short commands',
      );
      expect(list.top - view.top, greaterThanOrEqualTo(8));
      await quit(rig);
    }, variant: _macOS);

    testWidgets('a launch with no job yet has no bottom terminal', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pump(tester);
      await rig.launch(tester);
      rig.conductor.bottomToggle?.call();
      await tester.pump();

      expect(_strip, findsNothing);
      expect(_bottomView, findsNothing);
    }, variant: _macOS);
  });

  /// What the console tells the right panel beside it: its project, folder
  /// and job, and the way to put a task's words into its agent.
  group('the panel beside', () {
    const job = 'aaaaaaaa';
    late String project;

    setUp(() {
      final root = Directory.systemTemp.createTempSync('console_view_tasks');
      addTearDown(() => root.deleteSync(recursive: true));
      project = root.resolveSymbolicLinksSync();
    });

    /// The console of [job], at work in [project], in the centre.
    Future<_Rig> open(WidgetTester tester) async {
      final rig = _Rig();
      rig.world.folders[job] = project;
      rig.folders.add(project);
      await rig.pump(tester, size: const Size(800, 600));
      await rig.open(tester, job);
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump();
      }
      return rig;
    }

    testWidgets('is told the project, the folder and the job', (tester) async {
      final rig = await open(tester);

      expect(rig.shownProject.project, project);
      // The Git block's: the console's own folder and job.
      expect(rig.shownProject.folder, project);
      expect(rig.shownProject.job, job);
    }, variant: _macOS);

    testWidgets("a task's words are pasted into the console and sent, or "
        'only put in', (tester) async {
      final rig = await open(tester);
      final pty = rig.world.ptys.single;
      pty.say(claudePrompt);
      await tester.pump(const Duration(seconds: 1));
      pty.written.clear();
      Future<void> pasted() async {
        for (var turn = 0; turn < 3; turn++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      final send = rig.shownProject.send!;
      expect(send('from the panel', send: true), isTrue);
      await pasted();
      expect(pty.written, ['\x1b[200~from the panel\x1b[201~', '\r']);

      // A Command-click only puts a task in, and the next one joins it:
      // «без Enter, но с переводом строки, чтобы потом вставить следующую
      // задачу» (the owner, 2026-11-15).
      pty.written.clear();
      expect(send('first\n', send: false), isTrue);
      expect(send('second\n', send: false), isTrue);
      await pasted();
      expect(pty.written, ['\x1b[200~first\nsecond\n\x1b[201~']);
    }, variant: _macOS);
  });
}

final _bottomView = find.byKey(const Key('bottom-terminal'));
final _strip = find.byKey(const Key('bottom-strip'));
final _shadow = find.byKey(const Key('bottom-shadow'));
final _handle = find.byKey(const Key('bottom-handle'));

const _control = LogicalKeyboardKey.controlLeft;
const _yo = LogicalKeyboardKey(0x0451);
const _panelFolder = '/Users/owner/work/panel';

/// A prompt as the stubs mark it: its start, `% `, its end.
const _prompt = '\x1b]133;A\x07% \x1b]133;B\x07';
